import 'package:material_ui/material_ui.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';

import '../../workspace/relay_connection_models.dart';
import '../fterm_overlays.dart';
import 'connection_editor_sections.dart';
import 'settings_primitives.dart';

/// Compact single-origin relay connection form rendered on Web hosts.
final class ConnectionWebOriginView extends StatelessWidget {
  /// Active Web connection snapshot, or `null` if not yet connected.
  final RelayConnectionSnapshot? current;

  /// Inline validation or transport error message, or `null`.
  final String? statusError;

  /// Controller for the relay WebSocket URL field.
  final TextEditingController urlController;

  /// Controller for the viewer bearer token field.
  final TextEditingController clientTokenController;

  /// Whether an async action is currently in flight.
  final bool busy;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Called when the user clicks `Connect`.
  final VoidCallback onConnect;

  /// Called when the user clicks `Disconnect`.
  final VoidCallback onDisconnect;

  /// Creates a [ConnectionWebOriginView].
  const ConnectionWebOriginView({
    super.key,
    required this.current,
    required this.statusError,
    required this.urlController,
    required this.clientTokenController,
    required this.busy,
    required this.palette,
    required this.onConnect,
    required this.onDisconnect,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final canDisconnect =
        current != null && current!.connectionState != .unconnected;
    return SingleChildScrollView(
      key: const ValueKey('connections-web-view'),
      child: SettingsSpacedColumn(
        children: [
          BlenderSettingsPanel(
            id: 'connections-web',
            title: 'Web Relay Connection',
            expanded: true,
            palette: p,
            child: SettingsSpacedColumn(
              spacing: 8,
              children: [
                if (statusError != null)
                  ConnectionErrorBanner(message: statusError!, palette: p),
                ConnectionLabeledField(
                  fieldKey: const ValueKey('connections-url-field'),
                  label: 'Relay Server URL',
                  controller: urlController,
                  palette: p,
                  enabled: !busy,
                  hint: defaultClientServerUrl,
                ),
                ConnectionLabeledField(
                  fieldKey: const ValueKey('connections-client-token-field'),
                  label: 'Viewer Token',
                  controller: clientTokenController,
                  palette: p,
                  enabled: !busy,
                  obscureText: true,
                ),
                Row(
                  children: [
                    BlenderButton(
                      buttonKey: const ValueKey(
                        'connections-save-connect-button',
                      ),
                      label: busy ? 'Connecting...' : 'Connect',
                      icon: Icons.power_settings_new,
                      variant: .primary,
                      palette: p,
                      onPressed: busy ? null : onConnect,
                    ),
                    if (canDisconnect) ...[
                      const SizedBox(width: 8),
                      BlenderButton(
                        buttonKey: const ValueKey(
                          'connections-disconnect-button',
                        ),
                        label: 'Disconnect',
                        palette: p,
                        onPressed: busy ? null : onDisconnect,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
