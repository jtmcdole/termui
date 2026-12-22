import 'package:material_ui/material_ui.dart';

import '../../workspace/relay_connection_models.dart';
import '../fterm_overlays.dart';
import 'settings_primitives.dart';

/// Selected Cloud Run IAP authentication mode in the Connections editor.
enum ConnectionIapMode {
  /// No Cloud Run IAP header injection.
  none,

  /// Signs IAP tokens via `gcloud` impersonation of a service account email.
  serviceAccount,

  /// Signs IAP tokens locally from a service account JSON key file.
  keyFile,
}

/// Header row for the desktop connection detail editor showing profile title
/// and `Save as Profile`, `Connect`/`Disconnect`, and `Delete` actions.
final class ConnectionDetailHeader extends StatelessWidget {
  /// Selected connection snapshot, or `null` when creating a new connection.
  final RelayConnectionSnapshot? selected;

  /// Whether the editor is in add-new mode.
  final bool isAddingNew;

  /// Whether an async action is currently in flight.
  final bool busy;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Called when the user clicks `Save as Profile` on a runtime connection.
  final VoidCallback onPromoteToSaved;

  /// Called when the user clicks `Connect` or `Disconnect`.
  final VoidCallback onToggleConnect;

  /// Called when the user clicks `Delete`.
  final VoidCallback onDelete;

  /// Creates a [ConnectionDetailHeader].
  const ConnectionDetailHeader({
    super.key,
    required this.selected,
    required this.isAddingNew,
    required this.busy,
    required this.palette,
    required this.onPromoteToSaved,
    required this.onToggleConnect,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final title = isAddingNew || selected == null
        ? 'New Relay Connection'
        : selected!.profile.name;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: .spaceBetween,
      crossAxisAlignment: .center,
      children: [
        Text(
          title,
          style: TextStyle(
            color: p.foreground,
            fontSize: 13,
            fontWeight: .w600,
          ),
          overflow: .ellipsis,
        ),
        if (selected case final conn?)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (conn.source != .saved)
                BlenderButton(
                  buttonKey: const ValueKey('connections-promote-profile'),
                  label: 'Save as Profile',
                  icon: Icons.bookmark_add_outlined,
                  palette: p,
                  onPressed: busy ? null : onPromoteToSaved,
                ),
              BlenderButton(
                buttonKey: const ValueKey('connections-toggle-connect'),
                label: conn.connectionState == .unconnected
                    ? 'Connect'
                    : 'Disconnect',
                palette: p,
                onPressed: busy ? null : onToggleConnect,
              ),
              BlenderButton(
                buttonKey: const ValueKey('connections-delete-button'),
                label: 'Delete',
                variant: .danger,
                palette: p,
                onPressed: busy ? null : onDelete,
              ),
            ],
          ),
      ],
    );
  }
}

/// Custom TLS CA certificate path input paired with Clear and Browse buttons.
final class ConnectionTlsCaRow extends StatelessWidget {
  /// Controller for the TLS CA path input.
  final TextEditingController controller;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether the form is busy.
  final bool busy;

  /// Whether a native file picker is currently open.
  final bool pickingCa;

  /// Called when the user clicks `Browse`.
  final VoidCallback onBrowse;

  /// Creates a [ConnectionTlsCaRow].
  const ConnectionTlsCaRow({
    super.key,
    required this.controller,
    required this.palette,
    required this.busy,
    required this.pickingCa,
    required this.onBrowse,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Row(
      crossAxisAlignment: .end,
      children: [
        Expanded(
          child: ConnectionLabeledField(
            fieldKey: const ValueKey('connections-tls-ca-field'),
            label: 'Custom TLS CA Certificate (optional, wss://)',
            controller: controller,
            palette: p,
            enabled: !busy,
            hint: 'Select ca.pem...',
          ),
        ),
        const SizedBox(width: 6),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (_, value, _) {
            if (value.text.trim().isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const .only(right: 4),
              child: BlenderIconButton(
                buttonKey: const ValueKey('connections-tls-ca-clear'),
                icon: Icons.close,
                tooltip: 'Clear CA certificate path',
                variant: .ghost,
                palette: p,
                onPressed: busy ? null : controller.clear,
              ),
            );
          },
        ),
        BlenderButton(
          buttonKey: const ValueKey('connections-tls-ca-browse'),
          label: 'Browse',
          icon: Icons.folder_open,
          palette: p,
          onPressed: busy || pickingCa ? null : onBrowse,
        ),
      ],
    );
  }
}

/// Cloud Run IAP mode selector (`None` / `Service Account` / `JSON Key File`)
/// and its conditional `gcloud` / key-file inputs.
final class ConnectionIapSection extends StatelessWidget {
  /// Active IAP mode.
  final ConnectionIapMode mode;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether the form is busy.
  final bool busy;

  /// Auto-detected `gcloud` path on `PATH`, or `null` when unavailable.
  final String? probedGcloudPath;

  /// Controller for the GCP service account email input.
  final TextEditingController serviceAccountController;

  /// Controller for the custom `gcloud` path override input.
  final TextEditingController gcloudPathController;

  /// Controller for multi-line `gcloud` `KEY=VALUE` environment overrides.
  final TextEditingController gcloudEnvController;

  /// Controller for the service account JSON key file path input.
  final TextEditingController keyFileController;

  /// Called when the user switches [ConnectionIapMode].
  final ValueChanged<ConnectionIapMode> onModeChanged;

  /// Called when the custom `gcloud` path input changes so hints update live.
  final VoidCallback onGcloudPathChanged;

  /// Creates a [ConnectionIapSection].
  const ConnectionIapSection({
    super.key,
    required this.mode,
    required this.palette,
    required this.busy,
    required this.probedGcloudPath,
    required this.serviceAccountController,
    required this.gcloudPathController,
    required this.gcloudEnvController,
    required this.keyFileController,
    required this.onModeChanged,
    required this.onGcloudPathChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final gcloudHint = gcloudPathController.text.trim().isNotEmpty
        ? 'Using custom gcloud path'
        : switch (probedGcloudPath) {
            final found? => 'Auto-detected: $found',
            null =>
              'gcloud not found on PATH — enter full path '
                  '(e.g. /Users/.../google-cloud-sdk/bin/gcloud)',
          };
    return SettingsSpacedColumn(
      spacing: 8,
      children: [
        Text(
          'Cloud Run IAP Authentication (wss://)',
          style: TextStyle(color: p.muted, fontSize: 11, fontWeight: .w600),
        ),
        BlenderSegmentedControl<ConnectionIapMode>(
          palette: p,
          value: mode,
          onChanged: busy ? null : onModeChanged,
          options: const <BlenderSegmentedOption<ConnectionIapMode>>[
            BlenderSegmentedOption(
              value: .none,
              label: 'None',
              key: ValueKey('connections-iap-mode-none'),
            ),
            BlenderSegmentedOption(
              value: .serviceAccount,
              label: 'Service Account',
              key: ValueKey('connections-iap-mode-sa'),
            ),
            BlenderSegmentedOption(
              value: .keyFile,
              label: 'JSON Key File',
              key: ValueKey('connections-iap-mode-key'),
            ),
          ],
        ),
        if (mode == .serviceAccount) ...[
          ConnectionLabeledField(
            fieldKey: const ValueKey('connections-iap-sa-field'),
            label: 'GCP Service Account Email',
            controller: serviceAccountController,
            palette: p,
            enabled: !busy,
            hint: 'viewer@project.iam.gserviceaccount.com',
          ),
          ConnectionLabeledField(
            fieldKey: const ValueKey('connections-gcloud-path-field'),
            label: 'gcloud Path Override (optional)',
            controller: gcloudPathController,
            palette: p,
            enabled: !busy,
            onChanged: (_) => onGcloudPathChanged(),
          ),
          Text(
            gcloudHint,
            key: const ValueKey('connections-gcloud-probe-hint'),
            style: TextStyle(color: p.muted, fontSize: 10.5),
          ),
          ConnectionLabeledField(
            fieldKey: const ValueKey('connections-gcloud-env-field'),
            label: 'gcloud Environment Overrides (KEY=VALUE per line)',
            controller: gcloudEnvController,
            palette: p,
            enabled: !busy,
            maxLines: 3,
          ),
        ],
        if (mode == .keyFile)
          ConnectionLabeledField(
            fieldKey: const ValueKey('connections-iap-key-field'),
            label: 'Service Account JSON Key File Path',
            controller: keyFileController,
            palette: p,
            enabled: !busy,
            hint: '/path/to/service-account.json',
          ),
      ],
    );
  }
}

/// Compact Blender-styled labeled [TextField] used in connection forms.
final class ConnectionLabeledField extends StatelessWidget {
  /// Stable test key assigned to the inner [TextField].
  final Key fieldKey;

  /// Field label rendered above the input.
  final String label;

  /// Text controller backing the input.
  final TextEditingController controller;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether input editing is enabled.
  final bool enabled;

  /// Whether to obscure text (for tokens).
  final bool obscureText;

  /// Optional placeholder hint text.
  final String? hint;

  /// Maximum visible lines (ignored when [obscureText] is `true`).
  final int maxLines;

  /// Optional change callback.
  final ValueChanged<String>? onChanged;

  /// Optional tap callback (e.g. opening the inline emoji picker).
  final VoidCallback? onTap;

  /// Creates a [ConnectionLabeledField].
  const ConnectionLabeledField({
    super.key,
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.palette,
    required this.enabled,
    this.obscureText = false,
    this.hint,
    this.maxLines = 1,
    this.onChanged,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Column(
      crossAxisAlignment: .start,
      mainAxisSize: .min,
      children: [
        Text(label, style: TextStyle(color: p.muted, fontSize: 11)),
        const SizedBox(height: 4),
        TextField(
          key: fieldKey,
          controller: controller,
          enabled: enabled,
          obscureText: obscureText,
          maxLines: obscureText ? 1 : maxLines,
          onChanged: onChanged,
          onTap: onTap,
          style: TextStyle(color: p.foreground, fontSize: 12),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            hintStyle: TextStyle(
              color: p.muted.withValues(alpha: 0.6),
              fontSize: 11.5,
            ),
            filled: true,
            fillColor: p.surface,
            contentPadding: const .symmetric(horizontal: 8, vertical: 7),
            border: OutlineInputBorder(
              borderRadius: .circular(5),
              borderSide: BorderSide(color: p.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: .circular(5),
              borderSide: BorderSide(color: p.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: .circular(5),
              borderSide: BorderSide(color: p.accent),
            ),
          ),
        ),
      ],
    );
  }
}

/// Inline danger-tinted error banner displayed in the Connections form.
final class ConnectionErrorBanner extends StatelessWidget {
  /// Error message to display.
  final String message;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Creates a [ConnectionErrorBanner].
  const ConnectionErrorBanner({
    super.key,
    required this.message,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('connections-error-banner'),
    padding: const .all(8),
    decoration: BoxDecoration(
      color: palette.danger.withValues(alpha: 0.14),
      borderRadius: .circular(5),
      border: .all(color: palette.danger.withValues(alpha: 0.6)),
    ),
    child: Text(
      message,
      style: TextStyle(color: palette.danger, fontSize: 11.5),
    ),
  );
}
