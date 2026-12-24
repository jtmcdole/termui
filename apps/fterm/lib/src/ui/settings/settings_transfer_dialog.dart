import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../workspace/workspace_overlay_types.dart';
import '../fterm_overlays.dart';
import 'settings_primitives.dart';
import 'settings_transfer_view_model.dart';
import 'transfer/settings_export_panel.dart';
import 'transfer/settings_import_panel.dart';

/// Opens the Export or Import Settings & Shaders modal dialog over Settings.
Future<String?> showSettingsTransferDialog({
  required BuildContext context,
  required SettingsTransferMode mode,
  required SettingsTransferViewModel viewModel,
  required FtermOverlayPalette palette,
}) {
  if (mode == .exportBundle) {
    unawaited(viewModel.refreshExportPlan());
  }
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => SettingsTransferDialog(
      mode: mode,
      viewModel: viewModel,
      palette: palette,
      onClose: (feedback) => Navigator.of(dialogContext).pop(feedback),
    ),
  );
}

/// Blender-styled modal shell for exporting or importing `.fterm.zip`
/// settings and shader bundles, delegating body rendering to standalone
/// [SettingsExportPanel] and [SettingsImportPanel] widgets.
final class SettingsTransferDialog extends StatelessWidget {
  /// Whether this dialog runs in export or import mode.
  final SettingsTransferMode mode;

  /// Backing MVVM ViewModel.
  final SettingsTransferViewModel viewModel;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Invoked when the user closes the modal, with optional status feedback.
  final void Function(String? feedback) onClose;

  /// Creates a [SettingsTransferDialog].
  const SettingsTransferDialog({
    super.key,
    required this.mode,
    required this.viewModel,
    required this.palette,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final title = mode == .exportBundle
        ? 'Export Settings & Shaders'
        : 'Import Settings & Shaders';
    return Dialog(
      key: ValueKey(
        mode == .exportBundle
            ? 'settings-export-dialog'
            : 'settings-import-dialog',
      ),
      backgroundColor: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: .circular(8),
        side: BorderSide(color: palette.border),
      ),
      child: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          final isWideDiff =
              mode == .importBundle && viewModel.stagedPlan != null;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isWideDiff ? 860 : 540,
              maxHeight: isWideDiff ? 720 : 640,
            ),
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .stretch,
              children: [
                _DialogHeader(
                  title: title,
                  palette: palette,
                  onClose: viewModel.canDismiss
                      ? () {
                          viewModel.abortImport();
                          onClose(null);
                        }
                      : null,
                ),
                Divider(height: 1, color: palette.border),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const .all(14),
                    child: mode == .exportBundle
                        ? _buildExportPanel()
                        : _buildImportPanel(),
                  ),
                ),
                Divider(height: 1, color: palette.border),
                _DialogFooter(
                  mode: mode,
                  viewModel: viewModel,
                  palette: palette,
                  onClose: onClose,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildExportPanel() => SettingsExportPanel(
    options: viewModel.exportOptions,
    plan: viewModel.exportPlan,
    sensitiveExportConfirmed: viewModel.sensitiveExportConfirmed,
    errorMessage: viewModel.errorMessage,
    palette: palette,
    onOptionsChanged: (next) => unawaited(viewModel.updateExportOptions(next)),
    onSensitiveConfirmedChanged: viewModel.setSensitiveExportConfirmed,
  );

  Widget _buildImportPanel() => SettingsImportPanel(
    pickedFilename: viewModel.pickedFilename,
    busy: viewModel.busy,
    options: viewModel.importOptions,
    stagedPlan: viewModel.stagedPlan,
    selection: viewModel.selection,
    selectedDiffFile: viewModel.selectedFileDiff,
    lastImportResult: viewModel.lastImportResult,
    errorMessage: viewModel.errorMessage,
    palette: palette,
    onPickBundle: () => unawaited(viewModel.pickAndInspectBundle()),
    onOptionsChanged: (next) => unawaited(viewModel.updateImportOptions(next)),
    onRelayResolutionChanged: viewModel.setRelayConflictResolution,
    onUnlimitedShaderApprovedChanged: viewModel.setUnlimitedShaderApproved,
    onSelectDiffFile: viewModel.selectDiffFile,
    onFileResolutionChanged: viewModel.setFileResolution,
    onToggleDiffChunk: viewModel.toggleDiffChunk,
  );
}

final class _DialogHeader extends StatelessWidget {
  final String title;
  final FtermOverlayPalette palette;
  final VoidCallback? onClose;

  const _DialogHeader({
    required this.title,
    required this.palette,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const .symmetric(horizontal: 14, vertical: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: palette.foreground,
              fontSize: 14,
              fontWeight: .w600,
            ),
          ),
        ),
        BlenderIconButton(
          buttonKey: const ValueKey('settings-transfer-close'),
          icon: Icons.close,
          iconSize: 15,
          palette: palette,
          tooltip: 'Close',
          onPressed: onClose,
        ),
      ],
    ),
  );
}

final class _DialogFooter extends StatelessWidget {
  final SettingsTransferMode mode;
  final SettingsTransferViewModel viewModel;
  final FtermOverlayPalette palette;
  final void Function(String? feedback) onClose;

  const _DialogFooter({
    required this.mode,
    required this.viewModel,
    required this.palette,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final cancelLabel = mode == .importBundle && viewModel.stagedPlan != null
        ? 'Abort'
        : 'Close';
    return Padding(
      padding: const .symmetric(horizontal: 14, vertical: 10),
      child: Row(
        mainAxisAlignment: .end,
        children: [
          BlenderButton(
            buttonKey: const ValueKey('settings-transfer-cancel'),
            label: cancelLabel,
            palette: palette,
            onPressed: viewModel.canDismiss ? _handleCancel : null,
          ),
          const SizedBox(width: 8),
          ..._buildSubmitButtons(),
        ],
      ),
    );
  }

  List<Widget> _buildSubmitButtons() {
    if (mode == .exportBundle) {
      return <Widget>[
        BlenderButton(
          buttonKey: const ValueKey('settings-transfer-export-submit'),
          label: viewModel.busy ? 'Exporting…' : 'Export .fterm.zip',
          variant: .primary,
          palette: palette,
          onPressed: viewModel.canExport ? _handleExport : null,
        ),
      ];
    }
    return <Widget>[
      BlenderButton(
        buttonKey: const ValueKey('settings-transfer-import-submit'),
        label: viewModel.busy ? 'Importing…' : 'Accept Selected',
        palette: palette,
        onPressed: viewModel.canApplyImport ? _handleAcceptSelected : null,
      ),
      const SizedBox(width: 8),
      BlenderButton(
        buttonKey: const ValueKey('settings-transfer-import-accept-all'),
        label: viewModel.busy ? 'Importing…' : 'Accept All',
        variant: .primary,
        palette: palette,
        onPressed: viewModel.canApplyImport ? _handleAcceptAll : null,
      ),
    ];
  }

  void _handleCancel() {
    viewModel.abortImport();
    onClose(null);
  }

  Future<void> _handleExport() async {
    final saved = await viewModel.runExport();
    if (saved != null) {
      onClose('Exported settings bundle to $saved');
    }
  }

  Future<void> _handleAcceptSelected() async {
    final result = await viewModel.acceptSelectedImport();
    if (result != null && !result.restartRequired) {
      onClose('Imported selected settings bundle changes');
    }
  }

  Future<void> _handleAcceptAll() async {
    final result = await viewModel.acceptAllImport();
    if (result != null && !result.restartRequired) {
      onClose('Imported settings bundle');
    }
  }
}
