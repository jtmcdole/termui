import 'package:material_ui/material_ui.dart';

import '../../../portability/portability_models.dart';
import '../../fterm_overlays.dart';
import '../settings_primitives.dart';
import 'transfer_ui_primitives.dart';

/// Standalone side-by-side staged diff viewer for settings-folder files,
/// supporting per-file conflict resolutions and chunk-by-chunk selection.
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

/// Standalone diff chunk card displaying a toggleable hunk with side-by-side
/// Local and Incoming text panes.
final class DiffChunkCard extends StatelessWidget {
  /// Relative file path owning [chunk].
  final String filePath;

  /// Diff chunk data.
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
    final removed = <String>[
      for (final seg in chunk.segments)
        if (seg.op == .delete) seg.text,
    ].join();
    final added = <String>[
      for (final seg in chunk.segments)
        if (seg.op == .insert) seg.text,
    ].join();
    return Container(
      margin: const .only(bottom: 6),
      padding: const .all(8),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: .circular(5),
        border: .all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          if (showCheckbox)
            BlenderCheckboxRow(
              label: 'Chunk ${chunk.index + 1}  ${chunk.header}',
              value: selected,
              controlKey: ValueKey('diff-chunk-$filePath-${chunk.index}'),
              palette: palette,
              onChanged: onToggle,
            )
          else
            Text(
              'New file  ${chunk.header}',
              style: TextStyle(
                color: palette.foreground,
                fontSize: 11,
                fontWeight: .w600,
              ),
            ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: .start,
            children: [
              Expanded(
                child: SideDiffPane(
                  title: 'Local',
                  text: removed.isEmpty ? '(none)' : removed,
                  accent: palette.danger,
                  palette: palette,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SideDiffPane(
                  title: 'Incoming',
                  text: added.isEmpty ? '(none)' : added,
                  accent: palette.accent,
                  palette: palette,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Standalone tinted monospace pane for one side (Local or Incoming) of a diff.
final class SideDiffPane extends StatelessWidget {
  /// Side header label (for example, `Local` or `Incoming`).
  final String title;

  /// Diff snippet displayed in monospace.
  final String text;

  /// Accent color for title, tint, and border.
  final Color accent;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Creates a [SideDiffPane].
  const SideDiffPane({
    super.key,
    required this.title,
    required this.text,
    required this.accent,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const .all(6),
    decoration: BoxDecoration(
      color: accent.withValues(alpha: 0.08),
      borderRadius: .circular(4),
      border: .all(color: accent.withValues(alpha: 0.35)),
    ),
    child: Column(
      crossAxisAlignment: .start,
      children: [
        Text(
          title,
          style: TextStyle(color: accent, fontSize: 10, fontWeight: .w600),
        ),
        const SizedBox(height: 2),
        Text(
          text,
          maxLines: 6,
          overflow: .ellipsis,
          style: TextStyle(
            color: palette.foreground,
            fontSize: 10.5,
            fontFamily: 'monospace',
          ),
        ),
      ],
    ),
  );
}
