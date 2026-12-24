import 'package:material_ui/material_ui.dart';

import '../../../portability/portability_models.dart';
import '../../fterm_overlays.dart';
import '../settings_primitives.dart';
import 'transfer_ui_primitives.dart';

/// Standalone export configuration body showing bundle switches, sensitive
/// credential confirmation, dry-run summary, warnings, and errors.
final class SettingsExportPanel extends StatelessWidget {
  /// Current export option switches.
  final ExportOptions options;

  /// Latest dry-run export plan, or `null` while loading / after an error.
  final ExportPlan? plan;

  /// Whether the user confirmed exporting sensitive relay credentials/certs.
  final bool sensitiveExportConfirmed;

  /// Current error message, if any.
  final String? errorMessage;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Invoked whenever an export option switch changes.
  final ValueChanged<ExportOptions> onOptionsChanged;

  /// Invoked when the user toggles the sensitive export confirmation checkbox.
  final ValueChanged<bool> onSensitiveConfirmedChanged;

  /// Creates a [SettingsExportPanel].
  const SettingsExportPanel({
    super.key,
    required this.options,
    required this.plan,
    required this.sensitiveExportConfirmed,
    required this.errorMessage,
    required this.palette,
    required this.onOptionsChanged,
    required this.onSensitiveConfirmedChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    children: [
      BlenderCheckboxRow(
        label: 'User Themes',
        caption: 'Bundle custom themes so user:* theme IDs resolve',
        value: options.includeUserThemes,
        controlKey: const ValueKey('export-toggle-themes'),
        palette: palette,
        onChanged: (v) =>
            onOptionsChanged(options.copyWith(includeUserThemes: v)),
      ),
      BlenderCheckboxRow(
        label: 'Wallpaper Image',
        caption: 'Include configured background image (up to 16 MiB)',
        value: options.includeWallpaper,
        controlKey: const ValueKey('export-toggle-wallpaper'),
        palette: palette,
        onChanged: (v) =>
            onOptionsChanged(options.copyWith(includeWallpaper: v)),
      ),
      BlenderCheckboxRow(
        label: 'Machine-Local Settings',
        caption: 'Shell path, GPU adapter, window geometry & decorations',
        value: options.includeMachineLocal,
        controlKey: const ValueKey('export-toggle-machine-local'),
        palette: palette,
        onChanged: (v) =>
            onOptionsChanged(options.copyWith(includeMachineLocal: v)),
      ),
      BlenderCheckboxRow(
        label: 'Security Posture',
        caption: 'CLI shader policies, clipboard/OSC 52, Kitty local media',
        value: options.includeSecurityPosture,
        controlKey: const ValueKey('export-toggle-security-posture'),
        palette: palette,
        onChanged: (v) =>
            onOptionsChanged(options.copyWith(includeSecurityPosture: v)),
      ),
      BlenderCheckboxRow(
        label: 'Relay Profiles',
        caption: 'Include saved relay endpoints (URLs scrubbed of tokens)',
        value: options.includeRelayEndpoints,
        controlKey: const ValueKey('export-toggle-relay-endpoints'),
        palette: palette,
        onChanged: (v) =>
            onOptionsChanged(options.copyWith(includeRelayEndpoints: v)),
      ),
      BlenderCheckboxRow(
        label: 'Relay Bearer Tokens',
        caption: 'Include clientToken / casterToken (requires Relay Profiles)',
        value: options.includeAuthTokens,
        controlKey: const ValueKey('export-toggle-auth-tokens'),
        palette: palette,
        onChanged: options.includeRelayEndpoints
            ? (v) => onOptionsChanged(options.copyWith(includeAuthTokens: v))
            : null,
      ),
      BlenderCheckboxRow(
        label: 'Private CA Certs (PEM)',
        caption:
            'Bundle public CERTIFICATE-only PEM files (never private keys)',
        value: options.includePrivateCaCerts,
        controlKey: const ValueKey('export-toggle-ca-certs'),
        palette: palette,
        onChanged: options.includeRelayEndpoints
            ? (v) =>
                  onOptionsChanged(options.copyWith(includePrivateCaCerts: v))
            : null,
      ),
      if (options.requiresRestrictedPermissions) ...[
        const SizedBox(height: 8),
        TransferNoticeBanner(
          bannerKey: const ValueKey('export-sensitive-warning'),
          color: palette.danger,
          icon: Icons.warning_amber_rounded,
          message:
              'This archive will contain relay credentials or private CA '
              'certificates in plaintext (.fterm.zip). Files are saved with '
              'private permissions (0600 / user ACL), but permissions do not '
              'follow cloud sync or USB copies.',
        ),
        const SizedBox(height: 6),
        BlenderCheckboxRow(
          label: 'Confirm Export',
          caption: 'I understand this archive contains sensitive relay data',
          value: sensitiveExportConfirmed,
          controlKey: const ValueKey('export-confirm-sensitive'),
          palette: palette,
          onChanged: onSensitiveConfirmedChanged,
        ),
      ],
      if (plan case final currentPlan?) ...[
        const SizedBox(height: 10),
        TransferSummaryBox(
          summaryKey: const ValueKey('export-plan-summary'),
          palette: palette,
          lines: <String>[
            'Preferences: ${currentPlan.preferenceKeyCount} keys, '
                'Workspace: ${currentPlan.workspaceSettingKeyCount} keys',
            'Shaders: ${currentPlan.shaderNames.length}, '
                'Themes: ${currentPlan.userThemeCount}, '
                'Wallpaper: ${currentPlan.includesWallpaper ? 'yes' : 'no'}',
            'Relay profiles: ${currentPlan.relayProfileCount} '
                '(tokens: ${currentPlan.exportedAuthTokenProfileCount}, '
                'CA certs: ${currentPlan.caCertNames.length})',
            'Omitted keys/assets: ${currentPlan.omitted.length}',
          ],
        ),
        for (final warning in currentPlan.warnings) ...[
          const SizedBox(height: 6),
          TransferNoticeBanner(
            bannerKey: ValueKey('export-warning-${warning.code}'),
            color: warning.severity == .caution
                ? palette.warning
                : palette.accent,
            icon: Icons.info_outline,
            message: warning.message,
          ),
        ],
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
