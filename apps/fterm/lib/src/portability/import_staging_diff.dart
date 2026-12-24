import 'dart:convert';
import 'dart:typed_data';

import 'package:diff_match_patch/diff_match_patch.dart';
import 'package:fs_shim/fs_memory.dart';

import '../safe_filename.dart';
import 'bundle_zip_codec.dart';
import 'portability_models.dart';

/// Pure-Dart in-memory settings-folder staging workspace backed by `fs_shim`
/// ([newFileSystemMemory]) and Google's `diff_match_patch`.
///
/// Loads strictly the settings-folder files affected by an import into
/// `/settings/current/` and the proposed bundle outputs into
/// `/settings/incoming/`, computing selectable line-aligned hunks with
/// surrounding context without touching the host filesystem until commit.
final class SettingsFolderStagingFs {
  final FileSystem _fs;

  /// Creates a fresh isolated `fs_shim` memory filesystem for one import
  /// preview session.
  SettingsFolderStagingFs() : _fs = newFileSystemMemory();

  /// Stores a current settings-folder file at `/settings/current/<relPath>`.
  Future<void> writeCurrentBytes(String relPath, Uint8List bytes) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/current/$safe');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
  }

  /// Stores an incoming bundle file at `/settings/incoming/<relPath>`.
  Future<void> writeIncomingBytes(String relPath, Uint8List bytes) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/incoming/$safe');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
  }

  /// Reads bytes from `/settings/current/<relPath>`, or `null` if absent.
  Future<Uint8List?> readCurrentBytes(String relPath) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/current/$safe');
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  /// Reads bytes from `/settings/incoming/<relPath>`, or `null` if absent.
  Future<Uint8List?> readIncomingBytes(String relPath) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/incoming/$safe');
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  /// Writes final resolved content into `/settings/staged/<relPath>` after
  /// applying the user's selected chunks, ready for commit.
  Future<void> writeStagedText(String relPath, String text) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/staged/$safe');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  /// Reads resolved UTF-8 text from `/settings/staged/<relPath>`, or `null`.
  Future<String?> readStagedText(String relPath) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/staged/$safe');
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  /// Builds a [StagedFileDiff] comparing `/settings/current/<relPath>` against
  /// `/settings/incoming/<relPath>` using line-mode `diff_match_patch`.
  Future<StagedFileDiff> buildFileDiff({
    required String relPath,
    required StagedFileCategory category,
    required bool isBinary,
    String? existingDiskName,
    String? suffixedCollisionName,
    bool isCollision = false,
  }) async {
    final currentBytes = await readCurrentBytes(relPath);
    final incomingBytes = await readIncomingBytes(relPath);
    if (incomingBytes == null) {
      throw StateError('Incoming staged file missing for "$relPath".');
    }

    final currentSha = currentBytes != null ? sha256HexOf(currentBytes) : null;
    final incomingSha = sha256HexOf(incomingBytes);
    final changeKind = _classifyChange(
      currentSha: currentSha,
      incomingSha: incomingSha,
      isCollision: isCollision,
    );
    final defaultRes = switch (changeKind) {
      .unchanged => FileConflictResolution.skip,
      .collision => FileConflictResolution.keepBoth,
      .added || .modified => FileConflictResolution.overwrite,
    };

    if (isBinary) {
      return StagedFileDiff(
        path: relPath,
        category: category,
        changeKind: changeKind,
        isBinary: true,
        existingDiskName: existingDiskName,
        suffixedCollisionName: suffixedCollisionName,
        currentSha256: currentSha,
        incomingSha256: incomingSha,
        defaultResolution: defaultRes,
      );
    }

    final currentText = currentBytes != null
        ? utf8.decode(currentBytes, allowMalformed: true)
        : null;
    final incomingText = utf8.decode(incomingBytes, allowMalformed: true);
    final chunks = changeKind == .unchanged
        ? const <StagedDiffChunk>[]
        : computeDiffChunks(currentText ?? '', incomingText);

    return StagedFileDiff(
      path: relPath,
      category: category,
      changeKind: changeKind,
      isBinary: false,
      existingDiskName: existingDiskName,
      suffixedCollisionName: suffixedCollisionName,
      currentSha256: currentSha,
      incomingSha256: incomingSha,
      currentText: currentText,
      incomingText: incomingText,
      chunks: chunks,
      defaultResolution: defaultRes,
    );
  }
}

/// Computes discrete, line-aligned [StagedDiffChunk] hunks with
/// [contextLines] unchanged lines around every change using Google's
/// `diff_match_patch` in line mode.
List<StagedDiffChunk> computeDiffChunks(
  String currentText,
  String incomingText, {
  int contextLines = 2,
}) {
  if (currentText == incomingText) return const <StagedDiffChunk>[];
  final oldLines = _splitLinesKeepingNewlines(currentText);
  final newLines = _splitLinesKeepingNewlines(incomingText);
  final ops = _computeLineOps(oldLines, newLines);
  final changeBlocks = _findChangedBlocks(ops);
  return <StagedDiffChunk>[
    for (var i = 0; i < changeBlocks.length; i++)
      _buildChunkFromBlock(
        i,
        ops,
        changeBlocks[i].start,
        changeBlocks[i].end,
        contextLines: contextLines,
      ),
  ];
}

/// Computes inline character-level highlights between a single modified
/// [oldLine] and [newLine] using `diff_match_patch` with semantic cleanup.
List<StagedDiffSegment> computeInlineLineDiffs(String oldLine, String newLine) {
  final raw = diff(oldLine, newLine);
  cleanupSemantic(raw);
  return <StagedDiffSegment>[
    for (final d in raw)
      if (d.text.isNotEmpty)
        StagedDiffSegment(
          op: switch (d.operation) {
            DIFF_DELETE => .delete,
            DIFF_INSERT => .insert,
            _ => .equal,
          },
          text: d.text,
        ),
  ];
}

/// Reconstructs the merged text after applying only the line-aligned chunks in
/// [chunks] whose index appears in [selectedIndices] onto [currentText].
///
/// - When [selectedIndices] is empty, returns [currentText] unchanged.
/// - When every chunk is selected, returns [incomingText] verbatim.
/// - Otherwise deterministically splices each selected line hunk in order.
String applySelectedDiffChunks({
  required String currentText,
  required String incomingText,
  required List<StagedDiffChunk> chunks,
  required Set<int> selectedIndices,
}) {
  if (chunks.isEmpty || selectedIndices.isEmpty) return currentText;
  if (selectedIndices.length >= chunks.length &&
      chunks.every((chunk) => selectedIndices.contains(chunk.index))) {
    return incomingText;
  }
  final oldLines = _splitLinesKeepingNewlines(currentText);
  final chosen = <StagedDiffChunk>[
    for (final chunk in chunks)
      if (selectedIndices.contains(chunk.index)) chunk,
  ]..sort((a, b) => a.oldStartLine.compareTo(b.oldStartLine));

  final out = StringBuffer();
  var cursor = 0;
  for (final chunk in chosen) {
    final startIdx = (chunk.changeOldStartLine - 1).clamp(
      cursor,
      oldLines.length,
    );
    out.writeAll(oldLines.getRange(cursor, startIdx));
    _writeIncomingChunkLines(out, chunk);
    cursor = (startIdx + chunk.changeOldLineCount).clamp(
      startIdx,
      oldLines.length,
    );
  }
  out.writeAll(oldLines.getRange(cursor, oldLines.length));
  return out.toString();
}

void _writeIncomingChunkLines(StringBuffer out, StagedDiffChunk chunk) {
  final start = chunk.leadingContextCount;
  final end = chunk.segments.length - chunk.trailingContextCount;
  for (var i = start; i < end; i++) {
    final seg = chunk.segments[i];
    if (seg.op != .delete) {
      out.write(seg.text);
    }
  }
}

typedef _LineOp = ({DiffOp op, int oldLine, int newLine, String text});

List<String> _splitLinesKeepingNewlines(String text) {
  if (text.isEmpty) return const <String>[];
  final lines = <String>[];
  var start = 0;
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == 0x0A) {
      lines.add(text.substring(start, i + 1));
      start = i + 1;
    }
  }
  if (start < text.length) {
    lines.add(text.substring(start));
  }
  return lines;
}

String _encodeLinesToChars(
  List<String> lines,
  Map<String, int> lineToCode,
  List<String> codeToLine,
) {
  final buf = StringBuffer();
  for (final line in lines) {
    var code = lineToCode[line];
    if (code == null) {
      code = codeToLine.length + 1;
      lineToCode[line] = code;
      codeToLine.add(line);
    }
    buf.writeCharCode(code);
  }
  return buf.toString();
}

List<_LineOp> _computeLineOps(List<String> oldLines, List<String> newLines) {
  final lineToCode = <String, int>{};
  final codeToLine = <String>[];
  final encodedOld = _encodeLinesToChars(oldLines, lineToCode, codeToLine);
  final encodedNew = _encodeLinesToChars(newLines, lineToCode, codeToLine);
  final rawDiffs = diff(encodedOld, encodedNew);
  final ops = <_LineOp>[];
  var oldLineNum = 1;
  var newLineNum = 1;
  for (final d in rawDiffs) {
    final op = switch (d.operation) {
      DIFF_DELETE => DiffOp.delete,
      DIFF_INSERT => DiffOp.insert,
      _ => DiffOp.equal,
    };
    for (var i = 0; i < d.text.length; i++) {
      final line = codeToLine[d.text.codeUnitAt(i) - 1];
      ops.add((op: op, oldLine: oldLineNum, newLine: newLineNum, text: line));
      if (op != .insert) oldLineNum += 1;
      if (op != .delete) newLineNum += 1;
    }
  }
  return ops;
}

List<({int start, int end})> _findChangedBlocks(List<_LineOp> ops) {
  final blocks = <({int start, int end})>[];
  var i = 0;
  while (i < ops.length) {
    if (ops[i].op == .equal) {
      i += 1;
      continue;
    }
    final changeStart = i;
    while (i < ops.length && ops[i].op != .equal) {
      i += 1;
    }
    blocks.add((start: changeStart, end: i));
  }
  return blocks;
}

StagedDiffChunk _buildChunkFromBlock(
  int index,
  List<_LineOp> ops,
  int changeStart,
  int changeEnd, {
  required int contextLines,
}) {
  var displayStart = changeStart;
  while (displayStart > 0 &&
      changeStart - displayStart < contextLines &&
      ops[displayStart - 1].op == .equal) {
    displayStart -= 1;
  }
  var displayEnd = changeEnd;
  while (displayEnd < ops.length &&
      displayEnd - changeEnd < contextLines &&
      ops[displayEnd].op == .equal) {
    displayEnd += 1;
  }

  final slice = ops.sublist(displayStart, displayEnd);
  final oldStart = slice.first.oldLine;
  final newStart = slice.first.newLine;
  var oldCount = 0;
  var newCount = 0;
  final segments = <StagedDiffSegment>[];
  for (final item in slice) {
    if (item.op != .insert) oldCount += 1;
    if (item.op != .delete) newCount += 1;
    segments.add(StagedDiffSegment(op: item.op, text: item.text));
  }
  final header = '@@ -$oldStart,$oldCount +$newStart,$newCount @@';
  return StagedDiffChunk(
    index: index,
    oldStartLine: oldStart,
    oldLineCount: oldCount,
    newStartLine: newStart,
    newLineCount: newCount,
    leadingContextCount: changeStart - displayStart,
    trailingContextCount: displayEnd - changeEnd,
    header: header,
    segments: segments,
  );
}

StagedChangeKind _classifyChange({
  required String? currentSha,
  required String incomingSha,
  required bool isCollision,
}) {
  if (currentSha == null) return .added;
  if (currentSha == incomingSha) return .unchanged;
  return isCollision ? .collision : .modified;
}
