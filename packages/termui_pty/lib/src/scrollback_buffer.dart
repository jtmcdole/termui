import 'dart:math' as math;
import 'dart:typed_data';

import 'package:termui/termui.dart';

/// An immutable snapshot of a single primary-screen row evicted into scrollback.
final class ScrollbackLine {
  static final GlyphCellList _emptyGlyphCells = GlyphCellList.filled(0);
  static final Uint32List _emptyAttributes = Uint32List(0);

  /// The terminal column width when this line was evicted.
  final int width;

  final GlyphCellList _glyphCells;

  /// Backing [GlyphCellList] storage for zero-allocation block copies.
  GlyphCellList get glyphCellList => _glyphCells;

  /// Read-only view of the packed UTF-32 / cluster codes backing [characters].
  Uint32List get glyphCodes => _glyphCells.codesView;

  /// Cell graphemes, trimmed of trailing default-styled blank spaces.
  List<String> get characters => _glyphCells;

  /// Packed `[fg, bg, modifiers]` attributes (`length == characters.length * 3`).
  final Uint32List attributes;

  /// Optional per-cell SGR 58 underline colors (`null` when all `0`).
  final Uint32List? underlineColors;

  /// Optional per-cell OSC 8 hyperlink URIs (`null` when all `null`).
  final List<String?>? uris;

  /// Optional per-cell `OSC 66` packed text sizing metadata (`null` when all `0`).
  final Uint32List? textSizing;

  /// Whether this row began via right-margin auto-wrap from the preceding row.
  final bool isWrapped;

  /// Whether at least one retained cell carries [Modifier.kittyPlaceholder].
  final bool hasKittyPlaceholders;

  /// Creates an immutable [ScrollbackLine] from a list of cell [characters].
  ScrollbackLine({
    required this.width,
    required List<String> characters,
    required this.attributes,
    this.underlineColors,
    this.uris,
    this.textSizing,
    this.isWrapped = false,
    this.hasKittyPlaceholders = false,
  }) : _glyphCells = _wrapCharacters(characters),
       assert(attributes.length == characters.length * 3);

  ScrollbackLine._({
    required this.width,
    required GlyphCellList glyphCells,
    required this.attributes,
    this.underlineColors,
    this.uris,
    this.textSizing,
    this.isWrapped = false,
    this.hasKittyPlaceholders = false,
  }) : _glyphCells = glyphCells,
       assert(attributes.length == glyphCells.length * 3);

  /// Creates an immutable [ScrollbackLine] directly backed by [glyphCells]
  /// without allocating intermediate `String` lists.
  factory ScrollbackLine.fromGlyphCells({
    required int width,
    required GlyphCellList glyphCells,
    required Uint32List attributes,
    Uint32List? underlineColors,
    List<String?>? uris,
    Uint32List? textSizing,
    bool isWrapped = false,
    bool hasKittyPlaceholders = false,
  }) => ScrollbackLine._(
    width: width,
    glyphCells: glyphCells,
    attributes: attributes,
    underlineColors: underlineColors,
    uris: uris,
    textSizing: textSizing,
    isWrapped: isWrapped,
    hasKittyPlaceholders: hasKittyPlaceholders,
  );

  static GlyphCellList _wrapCharacters(List<String> characters) {
    if (characters.isEmpty) return _emptyGlyphCells;
    if (characters is GlyphCellList) return characters;
    final cells = GlyphCellList.filled(characters.length);
    cells.setRange(0, characters.length, characters);
    return cells;
  }

  /// Captures row [row] from [buffer], trimming trailing default blank cells.
  factory ScrollbackLine.fromBufferRow(
    Buffer buffer,
    int row, {
    required bool isWrapped,
  }) {
    final rowWidth = buffer.width;
    final rowStart = row * rowWidth;
    final trimmedLen = _findTrimmedLength(buffer, rowStart, rowWidth);
    if (trimmedLen == 0) {
      return ScrollbackLine.fromGlyphCells(
        width: rowWidth,
        glyphCells: _emptyGlyphCells,
        attributes: _emptyAttributes,
        isWrapped: isWrapped,
      );
    }

    final glyphCells = GlyphCellList.filled(trimmedLen)
      ..copyCellsFrom(buffer.glyphCellList, 0, rowStart, trimmedLen);
    final attrs = buffer.attributes.sublist(
      rowStart * 3,
      (rowStart + trimmedLen) * 3,
    );
    final rowEnd = rowStart + trimmedLen;
    final underlineColors = buffer.sliceUnderlineColors(rowStart, rowEnd);
    final hasKitty =
        underlineColors != null && _hasKittyPlaceholderModifier(attrs);
    return ScrollbackLine.fromGlyphCells(
      width: rowWidth,
      glyphCells: glyphCells,
      attributes: attrs,
      underlineColors: underlineColors,
      uris: buffer.sliceUris(rowStart, rowEnd),
      textSizing: buffer.sliceTextSizing(rowStart, rowEnd),
      isWrapped: isWrapped,
      hasKittyPlaceholders: hasKitty,
    );
  }

  static bool _hasKittyPlaceholderModifier(Uint32List attrs) {
    for (var i = 2; i < attrs.length; i += 3) {
      if (Modifier.has(attrs[i], Modifier.kittyPlaceholder)) return true;
    }
    return false;
  }

  static int _findTrimmedLength(Buffer buffer, int rowStart, int width) {
    for (var col = width - 1; col >= 0; col--) {
      if (!_isDefaultBlankCell(buffer, rowStart + col)) {
        return col + 1;
      }
    }
    return 0;
  }

  static bool _isDefaultBlankCell(Buffer buffer, int cellIdx) {
    if (buffer.glyphCodes[cellIdx] != GlyphCellList.spaceCode) return false;
    if (buffer.getUnderlineColorAt(cellIdx) != 0 ||
        buffer.getUriAt(cellIdx) != null ||
        buffer.getTextSizingAt(cellIdx) != KittyTextSizing.none) {
      return false;
    }
    final attrIdx = cellIdx * 3;
    final mod = buffer.attributes[attrIdx + 2];
    return buffer.attributes[attrIdx] == 0 &&
        buffer.attributes[attrIdx + 1] == 0 &&
        (mod == Modifier.none || mod == Modifier.transparent);
  }
}

/// Resizable O(1) ring buffer of evicted primary-screen [ScrollbackLine]s.
final class ScrollbackBuffer {
  int _maxLines;

  /// Maximum number of retained scrollback lines (`0` disables retention).
  int get maxLines => _maxLines;

  List<ScrollbackLine?> _ring = const [];
  int _head = 0;
  int _count = 0;
  int _clearSeq = 0;
  int _mutationRevision = 0;
  int _oldestLine = 0;
  int _totalLines = 0;

  /// Creates a scrollback ring buffer retaining up to [maxLines] lines.
  ScrollbackBuffer({required int maxLines}) : _maxLines = math.max(0, maxLines);

  /// Updates the maximum retained scrollback line count.
  ///
  /// Negative values are clamped to `0`. Shrinking below [retainedLines] evicts
  /// the oldest lines without incrementing [clearSeq], and backing storage is
  /// compacted when its capacity exceeds twice the new limit.
  void setMaxLines(int nextMaxLines) {
    final target = math.max(0, nextMaxLines);
    if (target == _maxLines) return;
    if (target == 0) {
      _ring = const [];
      _head = 0;
      _count = 0;
      _oldestLine = _totalLines;
      _maxLines = 0;
      return;
    }
    final shouldCompact =
        _ring.length > target && _ring.length - target > target;
    if (target < _count) {
      final excess = _count - target;
      if (!shouldCompact) {
        for (var i = 0; i < excess; i++) {
          _ring[(_head + i) % _ring.length] = null;
        }
      }
      _head = (_head + excess) % _ring.length;
      _oldestLine += excess;
      _count = target;
    }
    if (shouldCompact) {
      final compacted = List<ScrollbackLine?>.filled(target, null);
      for (var i = 0; i < _count; i++) {
        compacted[i] = _ring[(_head + i) % _ring.length];
      }
      _ring = compacted;
      _head = 0;
    }
    _maxLines = target;
  }

  /// Monotonic counter incremented whenever [clear] wipes the ring buffer.
  int get clearSeq => _clearSeq;

  /// Monotonic counter incremented whenever [mapRetainedLines] replaces one or
  /// more retained lines in place.
  ///
  /// Kept separate from [clearSeq] so consumers can invalidate per-line caches
  /// without resetting scrollback viewport offsets or selections.
  int get mutationRevision => _mutationRevision;

  /// Virtual line index of the oldest retained line (`oldestLine <= totalLines`).
  int get oldestLine => _oldestLine;

  /// Total number of lines evicted since creation or the last [clear].
  int get totalLines => _totalLines;

  /// Number of lines currently retained in the ring (`totalLines - oldestLine`).
  int get retainedLines => _count;

  /// Alias for [retainedLines] matching standard Dart collection length.
  int get length => _count;

  /// Whether no lines are currently retained.
  bool get isEmpty => _count == 0;

  /// Advances line counters by [count] discarded rows when `maxLines == 0`.
  void advanceDiscarded(int count) {
    if (count <= 0) return;
    _totalLines += count;
    if (_maxLines == 0) {
      _oldestLine = _totalLines;
    }
  }

  /// Appends [line] to the ring, evicting the oldest line when full.
  void push(ScrollbackLine line) {
    _totalLines++;
    if (_maxLines == 0) {
      _oldestLine = _totalLines;
      return;
    }
    if (_count < _maxLines) {
      _ensureCapacity(_count + 1);
      _ring[(_head + _count) % _ring.length] = line;
      _count++;
      return;
    }
    if (_ring.length == _count) {
      _ring[_head] = line;
    } else {
      _ring[(_head + _count) % _ring.length] = line;
      _ring[_head] = null;
    }
    _head = (_head + 1) % _ring.length;
    _oldestLine++;
  }

  void _ensureCapacity(int needed) {
    if (_ring.length >= needed) return;
    final doubled = _ring.isEmpty ? math.min(_maxLines, 64) : _ring.length * 2;
    final nextCap = math.min(_maxLines, math.max(needed, doubled));
    final nextRing = List<ScrollbackLine?>.filled(nextCap, null);
    for (var i = 0; i < _count; i++) {
      nextRing[i] = _ring[(_head + i) % _ring.length];
    }
    _ring = nextRing;
    _head = 0;
  }

  /// Returns the line at virtual index [lineIndex], or `null` if evicted/out of range.
  ScrollbackLine? operator [](int lineIndex) {
    if (lineIndex < _oldestLine || lineIndex >= _totalLines) return null;
    return _ring[(_head + (lineIndex - _oldestLine)) % _ring.length];
  }

  /// Returns up to [count] retained lines starting at virtual index [startLine].
  List<ScrollbackLine> slice(int startLine, int count) {
    if (count <= 0 || _count == 0 || startLine >= _totalLines) return const [];
    if (startLine <= _oldestLine - count) return const [];
    final clampedStart = math.max(startLine, _oldestLine);
    final take = math.min(
      count - (clampedStart - startLine),
      _totalLines - clampedStart,
    );
    if (take <= 0) return const [];
    return [for (var i = 0; i < take; i++) this[clampedStart + i]!];
  }

  /// Replaces each retained line with the result of [transform] when the
  /// returned instance is not [identical] to the existing line.
  ///
  /// Returns the number of retained lines replaced and increments
  /// [mutationRevision] when at least one line changed.
  int mapRetainedLines(ScrollbackLine Function(ScrollbackLine line) transform) {
    if (_count == 0) return 0;
    final len = _ring.length;
    var modified = 0;
    for (var i = 0; i < _count; i++) {
      final slot = (_head + i) % len;
      final line = _ring[slot];
      if (line == null) continue;
      final updated = transform(line);
      if (!identical(updated, line)) {
        _ring[slot] = updated;
        modified++;
      }
    }
    if (modified > 0) {
      _mutationRevision++;
    }
    return modified;
  }

  /// Wipes all retained lines, resets line counters to `0`, and increments [clearSeq].
  void clear() {
    _clearSeq++;
    _ring = const [];
    _head = 0;
    _count = 0;
    _oldestLine = 0;
    _totalLines = 0;
  }
}
