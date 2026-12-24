import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../portability/import_staging_diff.dart';
import '../../../portability/portability_models.dart';
import '../../fterm_overlays.dart';
import '../settings_primitives.dart';
import 'transfer_ui_primitives.dart';

const Color _kDiffAddedGreen = Color(0xFF3FB950);

/// Standalone side-by-side staged diff viewer for settings-folder files,
/// supporting per-file conflict resolutions, 1-based line numbers, surrounding
/// context lines, red/green line and character highlights, and chunk-by-chunk
/// selection.
final class StagedDiffViewer extends StatelessWidget {
  /// All staged file diffs computed in the in-memory staging filesystem.
  final List<StagedFileDiff> fileDiffs;

  /// Currently selected file diff, if any.
  final StagedFileDiff? activeFile;

  /// User-selected file resolutions keyed by relative settings-folder path.
  final Map<String, FileConflictResolution> fileResolutions;

  /// User-selected diff chunk indices keyed by relative file path.
  final Map<String, Set<int>> selectedChunksByFile;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Invoked when the user selects a file tab.
  final ValueChanged<String> onSelectFile;

  /// Invoked when the user changes a file's overwrite/keepBoth/skip action.
  final void Function(String path, FileConflictResolution resolution)
  onFileResolutionChanged;

  /// Invoked when the user toggles an individual diff chunk.
  final void Function(String path, int chunkIndex, bool selected) onToggleChunk;

  /// Creates a [StagedDiffViewer].
  const StagedDiffViewer({
    super.key,
    required this.fileDiffs,
    required this.activeFile,
    required this.fileResolutions,
    required this.selectedChunksByFile,
    required this.palette,
    required this.onSelectFile,
    required this.onFileResolutionChanged,
    required this.onToggleChunk,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('import-staged-diff-panel'),
    padding: const .all(10),
    decoration: BoxDecoration(
      color: palette.surfaceAlt,
      borderRadius: .circular(6),
      border: .all(color: palette.border),
    ),
    child: Column(
      crossAxisAlignment: .stretch,
      children: [
        Text(
          'Staged Settings-Folder Diff (${fileDiffs.length} files)',
          style: TextStyle(
            color: palette.foreground,
            fontSize: 12,
            fontWeight: .w600,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final file in fileDiffs)
              TransferChoiceChip(
                chipKey: ValueKey('diff-file-${file.path}'),
                label: '${file.path} [${_changeBadge(file.changeKind)}]',
                selected: activeFile?.path == file.path,
                palette: palette,
                onTap: () => onSelectFile(file.path),
              ),
          ],
        ),
        if (activeFile case final file?) ...[
          const SizedBox(height: 8),
          _ActiveFileDiffDetail(
            file: file,
            resolution: fileResolutions[file.path] ?? file.defaultResolution,
            selectedChunks: selectedChunksByFile[file.path] ?? const <int>{},
            palette: palette,
            onFileResolutionChanged: (res) =>
                onFileResolutionChanged(file.path, res),
            onToggleChunk: (index, selected) =>
                onToggleChunk(file.path, index, selected),
          ),
        ],
      ],
    ),
  );

  static String _changeBadge(StagedChangeKind kind) => switch (kind) {
    .added => 'NEW',
    .modified => 'MOD',
    .collision => 'CONFLICT',
    .unchanged => 'SAME',
  };
}

final class _ActiveFileDiffDetail extends StatelessWidget {
  final StagedFileDiff file;
  final FileConflictResolution resolution;
  final Set<int> selectedChunks;
  final FtermOverlayPalette palette;
  final ValueChanged<FileConflictResolution> onFileResolutionChanged;
  final void Function(int chunkIndex, bool selected) onToggleChunk;

  const _ActiveFileDiffDetail({
    required this.file,
    required this.resolution,
    required this.selectedChunks,
    required this.palette,
    required this.onFileResolutionChanged,
    required this.onToggleChunk,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    children: [
      if (file.changeKind != .unchanged)
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            TransferChoiceChip(
              chipKey: ValueKey('file-res-${file.path}-overwrite'),
              label: file.changeKind == .added ? 'Add' : 'Overwrite',
              selected: resolution == .overwrite,
              palette: palette,
              onTap: () => onFileResolutionChanged(.overwrite),
            ),
            if (file.changeKind == .collision)
              TransferChoiceChip(
                chipKey: ValueKey('file-res-${file.path}-keepBoth'),
                label: 'Keep Both (${file.suffixedCollisionName ?? 'copy'})',
                selected: resolution == .keepBoth,
                palette: palette,
                onTap: () => onFileResolutionChanged(.keepBoth),
              ),
            TransferChoiceChip(
              chipKey: ValueKey('file-res-${file.path}-skip'),
              label: 'Skip',
              selected: resolution == .skip,
              palette: palette,
              onTap: () => onFileResolutionChanged(.skip),
            ),
          ],
        ),
      const SizedBox(height: 8),
      if (file.isBinary)
        Text(
          'Binary file (${file.incomingSha256.substring(0, 12)}…)',
          style: TextStyle(color: palette.muted, fontSize: 11),
        )
      else if (file.chunks.isEmpty)
        Text(
          'Identical to local settings folder.',
          style: TextStyle(color: palette.muted, fontSize: 11),
        )
      else
        for (final chunk in file.chunks)
          DiffChunkCard(
            filePath: file.path,
            chunk: chunk,
            selected: selectedChunks.contains(chunk.index),
            showCheckbox: file.changeKind != .added,
            palette: palette,
            onToggle: (v) => onToggleChunk(chunk.index, v),
          ),
    ],
  );
}

/// Standalone line-numbered side-by-side diff hunk card displaying surrounding
/// context lines, red backgrounds for removed lines, green backgrounds for
/// added lines, and inline character-level highlights on modified lines.
final class DiffChunkCard extends StatelessWidget {
  /// Relative file path owning [chunk].
  final String filePath;

  /// Line-aligned diff chunk data.
  final StagedDiffChunk chunk;

  /// Whether this chunk is selected for partial apply.
  final bool selected;

  /// Whether to render a per-chunk selection checkbox (hidden for newly added
  /// files that use the file-level Add / Skip resolution chips).
  final bool showCheckbox;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Invoked when the user checks or unchecks this chunk.
  final ValueChanged<bool> onToggle;

  /// Creates a [DiffChunkCard].
  const DiffChunkCard({
    super.key,
    required this.filePath,
    required this.chunk,
    required this.selected,
    this.showCheckbox = true,
    required this.palette,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final rows = _buildAlignedDiffRows(chunk);
    return Container(
      margin: const .only(bottom: 8),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: .circular(5),
        border: .all(color: palette.border),
      ),
      clipBehavior: .antiAlias,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          _ChunkHeaderBar(
            filePath: filePath,
            chunk: chunk,
            selected: selected,
            showCheckbox: showCheckbox,
            palette: palette,
            onToggle: onToggle,
          ),
          Divider(height: 1, color: palette.border),
          _SideDiffColumnHeaders(palette: palette),
          Divider(height: 1, color: palette.border),
          for (final row in rows)
            _AlignedDiffRowWidget(row: row, palette: palette),
        ],
      ),
    );
  }
}

final class _ChunkHeaderBar extends StatelessWidget {
  final String filePath;
  final StagedDiffChunk chunk;
  final bool selected;
  final bool showCheckbox;
  final FtermOverlayPalette palette;
  final ValueChanged<bool> onToggle;

  const _ChunkHeaderBar({
    required this.filePath,
    required this.chunk,
    required this.selected,
    required this.showCheckbox,
    required this.palette,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final rangeText = _formatLineRange(chunk);
    final headerLabel = Row(
      mainAxisSize: .min,
      children: [
        Text(
          showCheckbox ? 'Chunk ${chunk.index + 1}' : 'New file',
          style: TextStyle(
            color: palette.foreground,
            fontSize: 11.5,
            fontWeight: .w600,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          rangeText,
          style: TextStyle(
            color: palette.muted,
            fontSize: 10.5,
            fontFamily: 'monospace',
          ),
        ),
      ],
    );
    return Container(
      color: palette.surfaceAlt,
      padding: const .symmetric(horizontal: 8, vertical: 5),
      child: Row(
        children: [
          if (showCheckbox)
            BlenderCheckbox(
              key: ValueKey('diff-chunk-$filePath-${chunk.index}'),
              value: selected,
              palette: palette,
              onChanged: onToggle,
              label: headerLabel,
            )
          else
            headerLabel,
        ],
      ),
    );
  }

  static String _formatLineRange(StagedDiffChunk chunk) {
    final oldEnd = chunk.oldStartLine + math.max(chunk.oldLineCount - 1, 0);
    final newEnd = chunk.newStartLine + math.max(chunk.newLineCount - 1, 0);
    final oldSpan = chunk.oldLineCount <= 1
        ? '${chunk.oldStartLine}'
        : '${chunk.oldStartLine}–$oldEnd';
    final newSpan = chunk.newLineCount <= 1
        ? '${chunk.newStartLine}'
        : '${chunk.newStartLine}–$newEnd';
    return 'Lines $oldSpan → $newSpan  (${chunk.header})';
  }
}

final class _SideDiffColumnHeaders extends StatelessWidget {
  final FtermOverlayPalette palette;

  const _SideDiffColumnHeaders({required this.palette});

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: .stretch,
      children: [
        Expanded(
          child: Container(
            padding: const .symmetric(horizontal: 8, vertical: 3),
            color: palette.danger.withValues(alpha: 0.08),
            child: Text(
              'Local (Removed)',
              style: TextStyle(
                color: palette.danger,
                fontSize: 10,
                fontWeight: .w600,
              ),
            ),
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: palette.border),
        Expanded(
          child: Container(
            padding: const .symmetric(horizontal: 8, vertical: 3),
            color: _kDiffAddedGreen.withValues(alpha: 0.08),
            child: const Text(
              'Incoming (Added)',
              style: TextStyle(
                color: _kDiffAddedGreen,
                fontSize: 10,
                fontWeight: .w600,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Standalone side-by-side line cell showing a 1-based line-number gutter,
/// optional `-`/`+` marker, and monospace text with optional inline highlights.
final class SideDiffPane extends StatelessWidget {
  /// One-based line number, or `null` for an aligned filler cell.
  final int? lineNumber;

  /// Visual operation kind (`equal`, `delete`, `insert`, or `null` for filler).
  final DiffOp? op;

  /// Raw line text (without trailing newline).
  final String text;

  /// Optional inline character spans highlighting modified substrings.
  final List<StagedDiffSegment>? inlineSpans;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Creates a [SideDiffPane].
  const SideDiffPane({
    super.key,
    required this.lineNumber,
    required this.op,
    required this.text,
    this.inlineSpans,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final rowBg = switch (op) {
      .delete => palette.danger.withValues(alpha: 0.16),
      .insert => _kDiffAddedGreen.withValues(alpha: 0.16),
      .equal => Colors.transparent,
      null => palette.surfaceAlt.withValues(alpha: 0.45),
    };
    final gutterBg = switch (op) {
      .delete => palette.danger.withValues(alpha: 0.24),
      .insert => _kDiffAddedGreen.withValues(alpha: 0.24),
      _ => palette.surfaceAlt.withValues(alpha: 0.5),
    };
    final marker = switch (op) {
      .delete => '-',
      .insert => '+',
      _ => ' ',
    };
    final markerColor = switch (op) {
      .delete => palette.danger,
      .insert => _kDiffAddedGreen,
      _ => palette.muted,
    };

    return Container(
      color: rowBg,
      child: Row(
        crossAxisAlignment: .start,
        children: [
          Container(
            width: 36,
            padding: const .symmetric(horizontal: 5, vertical: 2),
            color: gutterBg,
            alignment: .centerRight,
            child: Text(
              lineNumber == null ? '' : '$lineNumber',
              style: TextStyle(
                color: palette.muted,
                fontSize: 10,
                fontFamily: 'monospace',
                height: 1.35,
              ),
            ),
          ),
          Padding(
            padding: const .only(left: 5, right: 4, top: 2, bottom: 2),
            child: Text(
              marker,
              style: TextStyle(
                color: markerColor,
                fontSize: 10.5,
                fontFamily: 'monospace',
                fontWeight: .w700,
                height: 1.35,
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const .only(right: 6, top: 2, bottom: 2),
              child: _buildCodeText(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCodeText() {
    final baseStyle = TextStyle(
      color: op == .equal
          ? palette.foreground.withValues(alpha: 0.8)
          : palette.foreground,
      fontSize: 10.5,
      fontFamily: 'monospace',
      height: 1.35,
    );
    final spans = inlineSpans;
    if (spans == null || spans.isEmpty) {
      return Text(text, style: baseStyle, softWrap: true);
    }
    final highlightBg = op == .delete
        ? palette.danger.withValues(alpha: 0.40)
        : _kDiffAddedGreen.withValues(alpha: 0.40);
    final targetOp = op;
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: <InlineSpan>[
          for (final seg in spans)
            if (seg.op == .equal || seg.op == targetOp)
              TextSpan(
                text: seg.text,
                style: seg.op == targetOp
                    ? TextStyle(backgroundColor: highlightBg, fontWeight: .w600)
                    : null,
              ),
        ],
      ),
      softWrap: true,
    );
  }
}

final class _AlignedDiffRowWidget extends StatelessWidget {
  final _AlignedDiffRow row;
  final FtermOverlayPalette palette;

  const _AlignedDiffRowWidget({required this.row, required this.palette});

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: .stretch,
      children: [
        Expanded(
          child: SideDiffPane(
            lineNumber: row.leftLine,
            op: row.leftOp,
            text: row.leftText,
            inlineSpans: row.inlineSpans,
            palette: palette,
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: palette.border),
        Expanded(
          child: SideDiffPane(
            lineNumber: row.rightLine,
            op: row.rightOp,
            text: row.rightText,
            inlineSpans: row.inlineSpans,
            palette: palette,
          ),
        ),
      ],
    ),
  );
}

final class _AlignedDiffRow {
  final int? leftLine;
  final DiffOp? leftOp;
  final String leftText;
  final int? rightLine;
  final DiffOp? rightOp;
  final String rightText;
  final List<StagedDiffSegment>? inlineSpans;

  const _AlignedDiffRow({
    required this.leftLine,
    required this.leftOp,
    required this.leftText,
    required this.rightLine,
    required this.rightOp,
    required this.rightText,
    this.inlineSpans,
  });
}

List<_AlignedDiffRow> _buildAlignedDiffRows(StagedDiffChunk chunk) {
  final rows = <_AlignedDiffRow>[];
  var oldLine = chunk.oldStartLine;
  var newLine = chunk.newStartLine;
  final segs = chunk.segments;
  var i = 0;

  while (i < segs.length) {
    if (segs[i].op == .equal) {
      final clean = _stripLineEnding(segs[i].text);
      rows.add(
        _AlignedDiffRow(
          leftLine: oldLine++,
          leftOp: .equal,
          leftText: clean,
          rightLine: newLine++,
          rightOp: .equal,
          rightText: clean,
        ),
      );
      i += 1;
      continue;
    }

    final deletes = <({int line, String text})>[];
    while (i < segs.length && segs[i].op == .delete) {
      deletes.add((line: oldLine++, text: _stripLineEnding(segs[i].text)));
      i += 1;
    }
    final inserts = <({int line, String text})>[];
    while (i < segs.length && segs[i].op == .insert) {
      inserts.add((line: newLine++, text: _stripLineEnding(segs[i].text)));
      i += 1;
    }
    _appendPairedChangeRows(rows, deletes, inserts);
  }
  return rows;
}

void _appendPairedChangeRows(
  List<_AlignedDiffRow> rows,
  List<({int line, String text})> deletes,
  List<({int line, String text})> inserts,
) {
  final count = math.max(deletes.length, inserts.length);
  for (var idx = 0; idx < count; idx++) {
    final left = idx < deletes.length ? deletes[idx] : null;
    final right = idx < inserts.length ? inserts[idx] : null;
    final inline = left != null && right != null
        ? computeInlineLineDiffs(left.text, right.text)
        : null;
    rows.add(
      _AlignedDiffRow(
        leftLine: left?.line,
        leftOp: left != null ? .delete : null,
        leftText: left?.text ?? '',
        rightLine: right?.line,
        rightOp: right != null ? .insert : null,
        rightText: right?.text ?? '',
        inlineSpans: inline,
      ),
    );
  }
}

String _stripLineEnding(String line) {
  if (line.endsWith('\r\n')) return line.substring(0, line.length - 2);
  if (line.endsWith('\n')) return line.substring(0, line.length - 1);
  return line;
}
