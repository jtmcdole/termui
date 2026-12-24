import 'package:material_ui/material_ui.dart';

import '../../../portability/portability_models.dart';
import '../../fterm_overlays.dart';
import '../settings_primitives.dart';
import 'relay_conflict_resolver.dart';
import 'staged_diff_viewer.dart';
import 'transfer_ui_primitives.dart';
import 'unlimited_budget_approval_list.dart';

/// Standalone import workflow body composing the file picker, bundle preview,
/// category toggles, relay conflict resolver, unlimited budget checklist, and
/// staged diff viewer.
final class SettingsImportPanel extends StatelessWidget {
  /// Display filename of the picked `.fterm.zip`, or `null` if none picked.
  final String? pickedFilename;

  /// Whether an async pick, stage, or apply operation is in progress.
  final bool busy;

  /// Active import category switches.
  final ImportOptions options;

  /// Active staged import plan, or `null` before a bundle is picked.
  final StagedImportPlan? stagedPlan;

  /// Current per-file, per-chunk, relay, and budget selections.
  final ImportSelection selection;

  /// Currently selected file diff inside [StagedDiffViewer].
  final StagedFileDiff? selectedDiffFile;

  /// Result from the most recent completed import, if any.
  final ImportResult? lastImportResult;

  /// Current error message, if any.
  final String? errorMessage;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Invoked when the user clicks the bundle picker button.
  final VoidCallback onPickBundle;

  /// Invoked whenever an import option toggle changes.
  final ValueChanged<ImportOptions> onOptionsChanged;

  /// Invoked when the user changes a relay conflict resolution.
  final void Function(String profileId, RelayConflictResolution resolution)
  onRelayResolutionChanged;

  /// Invoked when the user toggles approval for an unlimited-budget shader.
  final void Function(String shaderName, bool approved)
  onUnlimitedShaderApprovedChanged;

  /// Invoked when the user selects a file tab in the staged diff viewer.
  final ValueChanged<String> onSelectDiffFile;

  /// Invoked when the user changes a file's conflict resolution.
  final void Function(String path, FileConflictResolution resolution)
  onFileResolutionChanged;

  /// Invoked when the user toggles a diff chunk.
  final void Function(String path, int chunkIndex, bool selected)
  onToggleDiffChunk;

  /// Creates a [SettingsImportPanel].
  const SettingsImportPanel({
    super.key,
    required this.pickedFilename,
    required this.busy,
    required this.options,
    required this.stagedPlan,
    required this.selection,
    required this.selectedDiffFile,
    required this.lastImportResult,
    required this.errorMessage,
    required this.palette,
    required this.onPickBundle,
    required this.onOptionsChanged,
    required this.onRelayResolutionChanged,
    required this.onUnlimitedShaderApprovedChanged,
    required this.onSelectDiffFile,
    required this.onFileResolutionChanged,
    required this.onToggleDiffChunk,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    children: [
      _ImportFilePickerRow(
        pickedFilename: pickedFilename,
        busy: busy,
        palette: palette,
        onPickBundle: onPickBundle,
      ),
      if (stagedPlan case final staged?) ...[
        const SizedBox(height: 10),
        _ImportPreviewSection(
          preview: staged.preview,
          options: options,
          palette: palette,
          onOptionsChanged: onOptionsChanged,
        ),
        if (staged.relayConflicts.isNotEmpty) ...[
          const SizedBox(height: 10),
          RelayConflictResolver(
            conflicts: staged.relayConflicts,
            resolutions: selection.relayResolutions,
            palette: palette,
            onResolutionChanged: onRelayResolutionChanged,
          ),
        ],
        if (staged.unlimitedBudgetApprovals.isNotEmpty) ...[
          const SizedBox(height: 10),
          UnlimitedBudgetApprovalList(
            approvals: staged.unlimitedBudgetApprovals,
            approvedShaders: selection.approvedUnlimitedShaders,
            palette: palette,
            onChanged: onUnlimitedShaderApprovedChanged,
          ),
        ],
        if (staged.fileDiffs.isNotEmpty) ...[
          const SizedBox(height: 10),
          StagedDiffViewer(
            fileDiffs: staged.fileDiffs,
            activeFile: selectedDiffFile,
            fileResolutions: selection.fileResolutions,
            selectedChunksByFile: selection.selectedChunksByFile,
            palette: palette,
            onSelectFile: onSelectDiffFile,
            onFileResolutionChanged: onFileResolutionChanged,
            onToggleChunk: onToggleDiffChunk,
          ),
        ],
      ],
      if (lastImportResult != null && lastImportResult!.restartRequired) ...[
        const SizedBox(height: 8),
        TransferNoticeBanner(
          bannerKey: const ValueKey('import-restart-required'),
          color: palette.accent,
          icon: Icons.restart_alt,
          message:
              'Settings imported. Restart fterm to apply native GPU, window '
              'decoration, or startup geometry changes.',
        ),
      ],
      if (errorMessage case final error?) ...[
        const SizedBox(height: 8),
        TransferNoticeBanner(
          bannerKey: const ValueKey('settings-transfer-error'),
          color: palette.danger,
          icon: Icons.error_outline,
          message: error,
        ),
      ],
    ],
  );
}

final class _ImportFilePickerRow extends StatelessWidget {
  final String? pickedFilename;
  final bool busy;
  final FtermOverlayPalette palette;
  final VoidCallback onPickBundle;

  const _ImportFilePickerRow({
    required this.pickedFilename,
    required this.busy,
    required this.palette,
    required this.onPickBundle,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      BlenderButton(
        buttonKey: const ValueKey('import-pick-bundle'),
        label: pickedFilename == null
            ? 'Choose .fterm.zip…'
            : 'Choose Different Bundle…',
        icon: Icons.folder_open,
        palette: palette,
        onPressed: busy ? null : onPickBundle,
      ),
      const SizedBox(width: 10),
      if (pickedFilename case final name?)
        Expanded(
          child: Text(
            name,
            overflow: .ellipsis,
            style: TextStyle(color: palette.foreground, fontSize: 12),
          ),
        ),
    ],
  );
}

final class _ImportPreviewSection extends StatelessWidget {
  final ImportPreview preview;
  final ImportOptions options;
  final FtermOverlayPalette palette;
  final ValueChanged<ImportOptions> onOptionsChanged;

  const _ImportPreviewSection({
    required this.preview,
    required this.options,
    required this.palette,
    required this.onOptionsChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    children: [
      TransferSummaryBox(
        summaryKey: const ValueKey('import-preview-summary'),
        palette: palette,
        lines: <String>[
          'Source: fterm ${preview.sourceAppVersion} '
              '(${preview.sourcePlatform})',
          'Shaders: ${preview.shaderNames.length} '
              '(collisions: ${preview.collidingShaderNames.length})',
          'Themes: ${preview.userThemeCount}, '
              'Wallpaper: ${preview.hasWallpaper ? 'yes' : 'no'}',
          'Relay profiles: ${preview.relayProfileCount} '
              '(tokens: ${preview.hasAuthTokens ? 'present' : 'none'}, '
              'CA certs: ${preview.caCertNames.length})',
        ],
      ),
      const SizedBox(height: 8),
      BlenderCheckboxRow(
        label: 'Apply Shaders',
        value: options.applyShaders,
        controlKey: const ValueKey('import-toggle-shaders'),
        palette: palette,
        onChanged: (v) => onOptionsChanged(options.copyWith(applyShaders: v)),
      ),
      BlenderCheckboxRow(
        label: 'Merge User Themes',
        value: options.applyUserThemes,
        controlKey: const ValueKey('import-toggle-themes'),
        palette: palette,
        onChanged: (v) =>
            onOptionsChanged(options.copyWith(applyUserThemes: v)),
      ),
      if (preview.hasWallpaper)
        BlenderCheckboxRow(
          label: 'Apply Wallpaper',
          value: options.applyWallpaper,
          controlKey: const ValueKey('import-toggle-wallpaper'),
          palette: palette,
          onChanged: (v) =>
              onOptionsChanged(options.copyWith(applyWallpaper: v)),
        ),
      if (preview.machineLocalKeys.isNotEmpty)
        BlenderCheckboxRow(
          label: 'Apply Machine-Local',
          caption:
              'Shell, GPU, window geometry (${preview.machineLocalKeys.length} keys)',
          value: options.applyMachineLocal,
          controlKey: const ValueKey('import-toggle-machine-local'),
          palette: palette,
          onChanged: (v) =>
              onOptionsChanged(options.copyWith(applyMachineLocal: v)),
        ),
      if (preview.securityPostureKeys.isNotEmpty)
        BlenderCheckboxRow(
          label: 'Apply Security Posture',
          caption:
              'CLI shaders, clipboard/OSC 52 (${preview.securityPostureKeys.length} keys)',
          value: options.applySecurityPosture,
          controlKey: const ValueKey('import-toggle-security-posture'),
          palette: palette,
          onChanged: (v) =>
              onOptionsChanged(options.copyWith(applySecurityPosture: v)),
        ),
      if (preview.relayProfileCount > 0)
        _ImportRelayToggles(
          preview: preview,
          options: options,
          palette: palette,
          onOptionsChanged: onOptionsChanged,
        ),
      for (final warning in preview.warnings) ...[
        const SizedBox(height: 6),
        TransferNoticeBanner(
          bannerKey: ValueKey('import-warning-${warning.code}'),
          color: warning.severity == .caution
              ? palette.warning
              : palette.accent,
          icon: Icons.warning_amber_rounded,
          message: warning.message,
        ),
      ],
    ],
  );
}

final class _ImportRelayToggles extends StatelessWidget {
  final ImportPreview preview;
  final ImportOptions options;
  final FtermOverlayPalette palette;
  final ValueChanged<ImportOptions> onOptionsChanged;

  const _ImportRelayToggles({
    required this.preview,
    required this.options,
    required this.palette,
    required this.onOptionsChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    children: [
      BlenderCheckboxRow(
        label: 'Merge Relay Profiles',
        value: options.applyRelayConnections,
        controlKey: const ValueKey('import-toggle-relay-connections'),
        palette: palette,
        onChanged: (v) =>
            onOptionsChanged(options.copyWith(applyRelayConnections: v)),
      ),
      if (preview.hasAuthTokens)
        BlenderCheckboxRow(
          label: 'Import Bearer Tokens',
          value: options.applyAuthTokens,
          controlKey: const ValueKey('import-toggle-auth-tokens'),
          palette: palette,
          onChanged: options.applyRelayConnections
              ? (v) => onOptionsChanged(options.copyWith(applyAuthTokens: v))
              : null,
        ),
      if (preview.caCertNames.isNotEmpty)
        BlenderCheckboxRow(
          label: 'Install CA Certs (PEM)',
          value: options.applyPrivateCaCerts,
          controlKey: const ValueKey('import-toggle-ca-certs'),
          palette: palette,
          onChanged: options.applyRelayConnections
              ? (v) =>
                    onOptionsChanged(options.copyWith(applyPrivateCaCerts: v))
              : null,
        ),
    ],
  );
}
