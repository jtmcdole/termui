import 'dart:math';
import 'package:characters/characters.dart';
import 'package:termui/termui.dart';

enum _BreakKind { none, zwsp, softHyphen }

typedef _WordSegment = ({String text, int width, _BreakKind breakAfter});

typedef _WrappedLine = ({String text, bool endsWithSoftHyphen});

/// Text alignments for TUI rendering.
enum TextAlign {
  /// Align text to the left.
  left,

  /// Align text to the center.
  center,

  /// Align text to the right.
  right,

  /// Justify text to span the width.
  justify,
}

/// Measures the physical cell width of a string in a terminal,
/// correctly accounting for CJK and Emoji characters that occupy 2 cells.
int measureStringWidth(String text) {
  if (text.isEmpty) return 0;
  var width = 0;
  for (final char in text.characters) {
    width += graphemeWidth(char);
  }
  return width;
}

/// Pads or truncates a string to match the specified visual column width in a terminal,
/// correctly accounting for wide characters (CJK and Emoji) and utilizing a fast-path
/// for pure ASCII text.
String padOrTruncate(String text, int width) {
  if (width <= 0) return '';

  // 1. ASCII Fast-Path: bypass characters allocation for standard text
  var isAscii = true;
  final len = text.length;
  for (var i = 0; i < len; i++) {
    if (text.codeUnitAt(i) >= 128) {
      isAscii = false;
      break;
    }
  }

  if (isAscii) {
    if (len == width) return text;
    if (len > width) return text.substring(0, width);
    return text.padRight(width);
  }

  // 2. Slow-Path fallback for CJK and Emoji text
  final cellWidth = measureStringWidth(text);
  if (cellWidth == width) return text;
  if (cellWidth < width) return text + (' ' * (width - cellWidth));

  var currentWidth = 0;
  final sb = StringBuffer();
  for (final char in text.characters) {
    final charWidth = graphemeWidth(char);
    if (charWidth == 0) {
      sb.write(char);
      continue;
    }
    if (currentWidth + charWidth > width) break;
    sb.write(char);
    currentWidth += charWidth;
  }
  if (currentWidth < width) {
    sb.write(' ' * (width - currentWidth));
  }
  return sb.toString();
}

/// A widget that renders styled text with optional wrapping.
///
/// It supports standard formatting, custom maximum lines, and alignment.
/// In compliance with terminal standards, it correctly measures string
/// width using [measureStringWidth] which handles CJK (Chinese, Japanese, Korean)
/// and Emoji characters that occupy two visual columns (wide characters).
///
/// When [wrap] is `true`, lines may also break at Unicode zero-width space
/// (`U+200B`) and soft hyphen (`U+00AD`) opportunities. Breaking at `U+00AD`
/// renders a trailing `'-'` within the line's column budget while preserving
/// both marks for clipboard copy via [Buffer] copy metadata.
///
/// ### Example Usage
///
/// ```dart
/// Text(
///   'This is some multi-column CJK text: 漢字',
///   style: Style(foreground: Color(0xFFFFCC00)),
///   wrap: true,
///   textAlign: TextAlign.center,
/// );
/// ```
///
/// ### Properties and Settings
///
/// | Property | Type | Description |
/// | :--- | :--- | :--- |
/// | `data` | [String] | The text characters to render. |
/// | `style` | [Style] | Formatting attributes (bold, dim, underline, color). |
/// | `wrap` | [bool] | Wrap words to a new line when constraints are exceeded. |
/// | `textAlign` | [TextAlign] | Alignment option (left, center, right, justify). |
/// | `maxLines` | [int]? | Optional maximum height limits. |
class Text extends Widget {
  static final _lineBreakPattern = RegExp(r'\r?\n');

  /// The text characters to render.
  final String data;

  /// Formatting attributes (bold, dim, underline, color).
  final Style style;

  /// Wrap words to a new line when constraints are exceeded.
  final bool wrap;

  /// Alignment option (left, center, right, justify).
  final TextAlign textAlign;

  /// Optional maximum height limits.
  final int? maxLines;

  /// Creates a [Text] widget to render styled text.
  const Text(
    this.data, {
    super.key,
    this.style = Style.empty,
    this.wrap = true,
    this.textAlign = TextAlign.left,
    this.maxLines,
  });

  @override
  Element createElement() => TextElement(this);

  @override
  int getIntrinsicWidth(int height) {
    var maxWidth = 0;
    for (final line in data.split(_lineBreakPattern)) {
      final w = measureStringWidth(line);
      if (w > maxWidth) maxWidth = w;
    }
    return maxWidth;
  }

  @override
  int getIntrinsicHeight(int width) {
    if (!wrap) {
      return maxLines != null ? min(maxLines!, 1) : 1;
    }
    final lines = _wrapText(data, width);
    final count = lines.length;
    return maxLines != null ? min(maxLines!, count) : count;
  }

  String _truncateToWidth(String text, int maxWidth) {
    if (maxWidth <= 0) return '';
    final sb = StringBuffer();
    var currentWidth = 0;
    for (final char in text.characters) {
      final w = graphemeWidth(char);
      if (currentWidth + w > maxWidth) break;
      sb.write(char);
      currentWidth += w;
    }
    return sb.toString();
  }

  List<_WrappedLine> _wrapText(String text, int maxWidth) {
    if (maxWidth <= 0) return const [];
    final lines = <_WrappedLine>[];
    for (final paragraph in text.split(_lineBreakPattern)) {
      _wrapParagraph(paragraph, maxWidth, lines);
    }
    return lines;
  }

  void _wrapParagraph(
    String paragraph,
    int maxWidth,
    List<_WrappedLine> lines,
  ) {
    if (paragraph.isEmpty) {
      lines.add(const (text: '', endsWithSoftHyphen: false));
      return;
    }

    var currentLine = '';
    var currentLineLen = 0;

    for (final word in paragraph.split(' ')) {
      if (word.isEmpty) continue;
      if (_hasBreakOpportunity(word)) {
        (currentLine, currentLineLen) = _wrapWordWithBreaks(
          word,
          maxWidth,
          currentLine,
          currentLineLen,
          lines,
        );
        continue;
      }

      final wordWidth = measureStringWidth(word);
      if (currentLine.isNotEmpty) {
        if (currentLineLen + 1 + wordWidth <= maxWidth) {
          currentLine = '$currentLine $word';
          currentLineLen += 1 + wordWidth;
          continue;
        }
        lines.add((text: currentLine, endsWithSoftHyphen: false));
        currentLine = '';
        currentLineLen = 0;
      }

      if (wordWidth <= maxWidth) {
        currentLine = word;
        currentLineLen = wordWidth;
      } else {
        _appendOversizedWordChunks(word, maxWidth, lines);
      }
    }

    if (currentLine.isNotEmpty) {
      lines.add((text: currentLine, endsWithSoftHyphen: false));
    }
  }

  static bool _hasBreakOpportunity(String word) =>
      word.contains('\u200B') || word.contains('\u00AD');

  static List<_WordSegment> _splitBreakSegments(String word) {
    final segments = <_WordSegment>[];
    final buf = StringBuffer();
    var currentWidth = 0;

    for (final char in word.characters) {
      final kind = switch (char) {
        '\u200B' => _BreakKind.zwsp,
        '\u00AD' => _BreakKind.softHyphen,
        _ => _BreakKind.none,
      };
      if (kind == .none) {
        buf.write(char);
        currentWidth += graphemeWidth(char);
        continue;
      }
      if (currentWidth == 0) {
        if (segments.isEmpty) buf.write(char);
        continue;
      }
      segments.add((text: '$buf', width: currentWidth, breakAfter: kind));
      buf.clear();
      currentWidth = 0;
    }

    if (buf.isNotEmpty || segments.isEmpty) {
      segments.add((text: '$buf', width: currentWidth, breakAfter: .none));
    }
    return segments;
  }

  static int _segmentsWidth(List<_WordSegment> segments, int start) {
    var total = 0;
    for (var i = start; i < segments.length; i++) {
      total += segments[i].width;
    }
    return total;
  }

  static int? _findBestBreak(
    List<_WordSegment> segments,
    int start,
    int available,
  ) {
    var accWidth = 0;
    int? best;
    for (var i = start; i < segments.length - 1; i++) {
      accWidth += segments[i].width;
      if (accWidth > available) break;
      final hyphenCost = segments[i].breakAfter == .softHyphen ? 1 : 0;
      if (accWidth > 0 && accWidth + hyphenCost <= available) {
        best = i;
      }
    }
    return best;
  }

  static String _breakMarkFor(_BreakKind kind) => switch (kind) {
    .zwsp => '\u200B',
    .softHyphen => '\u00AD',
    .none => '',
  };

  static String _joinSegments(
    List<_WordSegment> segments,
    int start,
    int end, {
    required bool breakAtEnd,
  }) {
    final out = StringBuffer();
    for (var i = start; i <= end; i++) {
      final seg = segments[i];
      out.write(seg.text);
      if (i < end) {
        out.write(_breakMarkFor(seg.breakAfter));
      } else if (breakAtEnd) {
        out.write(seg.breakAfter == .softHyphen ? '-' : '\u200B');
      } else {
        out.write(_breakMarkFor(seg.breakAfter));
      }
    }
    return '$out';
  }

  (String, int) _wrapWordWithBreaks(
    String word,
    int maxWidth,
    String currentLine,
    int currentLineLen,
    List<_WrappedLine> lines,
  ) {
    final segments = _splitBreakSegments(word);
    final totalWidth = _segmentsWidth(segments, 0);
    if (currentLine.isNotEmpty && currentLineLen + 1 + totalWidth <= maxWidth) {
      return ('$currentLine $word', currentLineLen + 1 + totalWidth);
    }

    var line = currentLine;
    var lineLen = currentLineLen;
    var start = 0;
    while (start < segments.length) {
      final remainingWidth = _segmentsWidth(segments, start);
      if (line.isEmpty && remainingWidth <= maxWidth) {
        return (
          _joinSegments(
            segments,
            start,
            segments.length - 1,
            breakAtEnd: false,
          ),
          remainingWidth,
        );
      }

      final nextStart = _tryEmitBreakPrefix(
        segments,
        start: start,
        maxWidth: maxWidth,
        currentLine: line,
        currentLineLen: lineLen,
        lines: lines,
      );
      if (nextStart != null) {
        line = '';
        lineLen = 0;
        start = nextStart;
        continue;
      }

      if (line.isNotEmpty) {
        lines.add((text: line, endsWithSoftHyphen: false));
        line = '';
        lineLen = 0;
        continue;
      }

      final tailSeg = _hardChunkSegment(segments[start], maxWidth, lines);
      if (tailSeg != null) {
        segments[start] = tailSeg;
      } else {
        start++;
      }
    }

    return (line, lineLen);
  }

  static int? _tryEmitBreakPrefix(
    List<_WordSegment> segments, {
    required int start,
    required int maxWidth,
    required String currentLine,
    required int currentLineLen,
    required List<_WrappedLine> lines,
  }) {
    final available = currentLine.isEmpty
        ? maxWidth
        : maxWidth - currentLineLen - 1;
    if (available <= 0) return null;
    final bestBreak = _findBestBreak(segments, start, available);
    if (bestBreak == null) return null;
    final prefix = _joinSegments(segments, start, bestBreak, breakAtEnd: true);
    final lineText = currentLine.isEmpty ? prefix : '$currentLine $prefix';
    lines.add((
      text: lineText,
      endsWithSoftHyphen: segments[bestBreak].breakAfter == .softHyphen,
    ));
    return bestBreak + 1;
  }

  _WordSegment? _hardChunkSegment(
    _WordSegment segment,
    int maxWidth,
    List<_WrappedLine> lines,
  ) {
    final chunk = StringBuffer();
    var takeWidth = 0;

    for (final char in segment.text.characters) {
      final w = graphemeWidth(char);
      if (w > 0 && takeWidth > 0 && takeWidth + w > maxWidth) {
        lines.add((text: '$chunk', endsWithSoftHyphen: false));
        chunk.clear();
        takeWidth = 0;
      }
      chunk.write(char);
      takeWidth += w;
    }

    if (chunk.isEmpty) return null;
    if (takeWidth >= maxWidth) {
      final trailingMark = _breakMarkFor(segment.breakAfter);
      lines.add((text: '$chunk$trailingMark', endsWithSoftHyphen: false));
      return null;
    }
    return (text: '$chunk', width: takeWidth, breakAfter: segment.breakAfter);
  }

  void _appendOversizedWordChunks(
    String word,
    int maxWidth,
    List<_WrappedLine> lines,
  ) {
    final chunk = StringBuffer();
    var takeWidth = 0;

    for (final char in word.characters) {
      final w = graphemeWidth(char);
      if (w > 0 && takeWidth > 0 && takeWidth + w > maxWidth) {
        lines.add((text: '$chunk', endsWithSoftHyphen: false));
        chunk.clear();
        takeWidth = 0;
      }
      chunk.write(char);
      takeWidth += w;
    }

    if (chunk.isNotEmpty) {
      lines.add((text: '$chunk', endsWithSoftHyphen: false));
    }
  }
}

class _RenderLine {
  final String visibleChars;
  final int startX;
  final int visibleWidth;
  final bool endsWithSoftHyphen;

  _RenderLine(
    this.visibleChars,
    this.startX,
    this.visibleWidth, {
    required this.endsWithSoftHyphen,
  });
}

/// An element that represents a [Text] widget.
class TextElement extends Element {
  List<_RenderLine> _cachedLines = [];

  /// Creates a text element for a [Text] widget.
  TextElement(Text super.widget);

  @override
  Map<String, String>? get paintTraceMetadata {
    final textWidget = widget as Text;
    return {
      'text': textWidget.data.length > 40
          ? '${textWidget.data.substring(0, 40)}...'
          : textWidget.data,
    };
  }

  @override
  Size performLayout(BoxConstraints constraints) {
    final textWidget = widget as Text;
    final width = constraints.maxWidth == BoxConstraints.infinity
        ? 999999
        : constraints.maxWidth;

    List<_WrappedLine> textLines;
    if (!textWidget.wrap) {
      textLines = [(text: textWidget.data, endsWithSoftHyphen: false)];
    } else {
      textLines = textWidget._wrapText(textWidget.data, width);
    }

    final limit = textWidget.maxLines != null
        ? min(textWidget.maxLines!, textLines.length)
        : textLines.length;

    var measuredWidth = 0;
    final lineMeasurements = <int>[];
    for (var i = 0; i < limit; i++) {
      final lineW = measureStringWidth(textLines[i].text);
      lineMeasurements.add(lineW);
      if (lineW > measuredWidth) {
        measuredWidth = lineW;
      }
    }

    final height = limit;
    final resolvedSize = constraints.constrain(Size(measuredWidth, height));

    // Now that final size is known, precompute render lines
    _cachedLines = [];
    final areaWidth = resolvedSize.width;
    for (var i = 0; i < limit; i++) {
      final line = textLines[i];
      final lineWidth = lineMeasurements[i];

      final startX = switch (textWidget.textAlign) {
        TextAlign.left || TextAlign.justify => 0,
        TextAlign.right => max(0, areaWidth - lineWidth),
        TextAlign.center => max(0, (areaWidth - lineWidth) ~/ 2),
      };

      final availableWidth = areaWidth - startX;
      final isTruncated = lineWidth > availableWidth;
      final visibleChars = isTruncated
          ? textWidget._truncateToWidth(line.text, availableWidth)
          : line.text;
      final visibleWidth = isTruncated
          ? measureStringWidth(visibleChars)
          : lineWidth;
      _cachedLines.add(
        _RenderLine(
          visibleChars,
          startX,
          visibleWidth,
          endsWithSoftHyphen: line.endsWithSoftHyphen && !isTruncated,
        ),
      );
    }

    return resolvedSize;
  }

  @override
  void performPaint(Buffer buffer, Offset offset) {
    final textWidget = widget as Text;
    final area = Rect(offset.dx, offset.dy, size.width, size.height);

    final limit = textWidget.maxLines != null
        ? min(textWidget.maxLines!, area.height)
        : area.height;

    for (var i = 0; i < _cachedLines.length; i++) {
      if (i >= limit) break;
      final line = _cachedLines[i];

      buffer.writeString(
        area.x + line.startX,
        area.y + i,
        line.visibleChars,
        textWidget.style,
      );
      if (line.endsWithSoftHyphen && line.visibleWidth > 0) {
        buffer.setSoftHyphenCell(
          area.x + line.startX + line.visibleWidth - 1,
          area.y + i,
          true,
        );
      }
    }
  }
}
