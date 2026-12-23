import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

import '../../launch_config.dart';
import '../../workspace/relay_connection_models.dart';
import 'connection_editor_sections.dart';

/// Value snapshot of all editable inputs in [ConnectionFormFields] for
/// unsaved-change comparison.
typedef ConnectionFormSnapshot = ({
  String name,
  String emoji,
  String url,
  String clientToken,
  String casterToken,
  String tlsCa,
  String iapSa,
  String iapKey,
  String gcloudPath,
  String gcloudEnv,
  bool autoConnect,
  bool defaultShare,
  ConnectionIapMode iapMode,
});

/// Owns the editable text controllers, toggle flags, profile hydration, and
/// draft validation logic for `FtermConnectionsSettingsTab`.
final class ConnectionFormFields {
  /// Connection display name controller.
  final TextEditingController name = TextEditingController();

  /// Optional 1-grapheme tab emoji controller.
  final TextEditingController emoji = TextEditingController();

  /// Relay WebSocket URL controller.
  final TextEditingController url = TextEditingController();

  /// Viewer bearer token controller.
  final TextEditingController clientToken = TextEditingController();

  /// Optional caster bearer token controller.
  final TextEditingController casterToken = TextEditingController();

  /// Optional custom TLS CA PEM path controller.
  final TextEditingController tlsCa = TextEditingController();

  /// Cloud Run IAP GCP service account email controller.
  final TextEditingController iapServiceAccount = TextEditingController();

  /// Cloud Run IAP JSON key file path controller.
  final TextEditingController iapKeyFile = TextEditingController();

  /// Optional custom `gcloud` executable override controller.
  final TextEditingController gcloudPath = TextEditingController();

  /// Multi-line `KEY=VALUE` `gcloud` environment overrides controller.
  final TextEditingController gcloudEnv = TextEditingController();

  /// Whether desktop launch auto-connects this profile.
  bool autoConnect = true;

  /// Whether this profile is the designated default share target.
  bool defaultShare = false;

  /// Selected Cloud Run IAP authentication mode.
  ConnectionIapMode iapMode = .none;

  List<TextEditingController> get _controllers => <TextEditingController>[
    name,
    emoji,
    url,
    clientToken,
    casterToken,
    tlsCa,
    iapServiceAccount,
    iapKeyFile,
    gcloudPath,
    gcloudEnv,
  ];

  /// Registers [listener] on every text controller owned by this form.
  void addInputListener(VoidCallback listener) {
    for (final ctrl in _controllers) {
      ctrl.addListener(listener);
    }
  }

  /// Removes [listener] from every text controller owned by this form.
  void removeInputListener(VoidCallback listener) {
    for (final ctrl in _controllers) {
      ctrl.removeListener(listener);
    }
  }

  /// Captures an immutable [ConnectionFormSnapshot] of the current editor state.
  ConnectionFormSnapshot captureSnapshot() => (
    name: name.text,
    emoji: emoji.text,
    url: url.text,
    clientToken: clientToken.text,
    casterToken: casterToken.text,
    tlsCa: tlsCa.text,
    iapSa: iapServiceAccount.text,
    iapKey: iapKeyFile.text,
    gcloudPath: gcloudPath.text,
    gcloudEnv: gcloudEnv.text,
    autoConnect: autoConnect,
    defaultShare: defaultShare,
    iapMode: iapMode,
  );

  /// Clears all controllers and resets toggle flags to defaults.
  void clearAll() {
    for (final ctrl in _controllers) {
      ctrl.clear();
    }
    autoConnect = true;
    defaultShare = false;
    iapMode = .none;
  }

  /// Resets the form for adding a brand-new desktop connection profile.
  void resetForNew() {
    clearAll();
    url.text = defaultClientServerUrl;
  }

  /// Hydrates Web single-origin fields from [conn] or [launchConfig].
  void loadWeb(RelayConnectionSnapshot? conn, CastLaunchConfig launchConfig) {
    url.text = conn?.profile.serverUrl ?? '${launchConfig.serverUri}';
    clientToken.text = conn?.profile.clientToken ?? launchConfig.token;
  }

  /// Hydrates desktop editor fields from [profile] and [isDefaultShare].
  void loadProfile(
    RelayConnectionProfile profile, {
    required bool isDefaultShare,
  }) {
    name.text = profile.name;
    emoji.text = profile.emoji ?? '';
    url.text = profile.serverUrl;
    clientToken.text = profile.clientToken;
    casterToken.text = profile.casterToken;
    tlsCa.text = profile.tlsCaPath;
    iapServiceAccount.text = profile.iap.serviceAccount;
    iapKeyFile.text = profile.iap.keyFilePath;
    gcloudPath.text = profile.iap.gcloudPath;
    gcloudEnv.text = EnvironmentOverrides.formatText(
      profile.iap.gcloudEnvironment,
    );
    autoConnect = profile.autoConnect;
    defaultShare = isDefaultShare;
    iapMode = resolveIapMode(profile);
  }

  /// Resolves the active [ConnectionIapMode] for [profile].
  static ConnectionIapMode resolveIapMode(RelayConnectionProfile profile) {
    if (profile.iap.keyFilePath.isNotEmpty) return .keyFile;
    if (profile.iap.serviceAccount.isNotEmpty) return .serviceAccount;
    return .none;
  }

  /// Validates all fields and builds a normalized [RelayConnectionProfile].
  ///
  /// Throws [FormatException] when the URL, TLS CA scheme, IAP mode/email/key,
  /// or `gcloud` environment syntax is invalid.
  RelayConnectionProfile buildDraftProfile({
    required RelayConnectionId id,
    required Map<String, String> preservedGcloudEnvironment,
  }) {
    final uri = CastLaunchConfig.parseRelayUri(url.text.trim());
    final trimmedTlsCa = tlsCa.text.trim();
    if (trimmedTlsCa.isNotEmpty && uri.scheme != 'wss') {
      throw const FormatException(
        'Custom TLS CA certificate requires a wss:// relay URL.',
      );
    }
    return RelayConnectionProfile(
      id: id,
      name: name.text,
      emoji: emoji.text.normalizedRelayEmoji(),
      serverUrl: '$uri',
      clientToken: clientToken.text.trim(),
      casterToken: casterToken.text.trim(),
      iap: _parseIapInputs(
        uri,
        preservedGcloudEnvironment: preservedGcloudEnvironment,
      ),
      tlsCaPath: trimmedTlsCa,
      autoConnect: autoConnect,
    ).normalized();
  }

  RelayIapConfig _parseIapInputs(
    Uri uri, {
    required Map<String, String> preservedGcloudEnvironment,
  }) {
    final trimmedGcloud = gcloudPath.text.trim();
    switch (iapMode) {
      case .none:
        return RelayIapConfig(
          gcloudPath: trimmedGcloud,
          gcloudEnvironment: preservedGcloudEnvironment,
        );
      case .serviceAccount:
        if (uri.scheme != 'wss') {
          throw const FormatException(
            'Cloud Run IAP authentication requires a wss:// relay URL.',
          );
        }
        final sa = iapServiceAccount.text.trim();
        if (sa.isEmpty || !TokenAuthenticator.isValidServiceAccountEmail(sa)) {
          throw const FormatException(
            'Enter a valid GCP service account email.',
          );
        }
        return RelayIapConfig(
          serviceAccount: sa,
          gcloudPath: trimmedGcloud,
          gcloudEnvironment: EnvironmentOverrides.parseText(gcloudEnv.text),
        );
      case .keyFile:
        if (uri.scheme != 'wss') {
          throw const FormatException(
            'Cloud Run IAP authentication requires a wss:// relay URL.',
          );
        }
        final keyPath = iapKeyFile.text.trim();
        if (keyPath.isEmpty) {
          throw const FormatException(
            'Enter a Cloud Run IAP JSON key file path or select None.',
          );
        }
        return RelayIapConfig(keyFilePath: keyPath, gcloudPath: trimmedGcloud);
    }
  }

  /// Whether the current unsaved URL/caster-token inputs are share-capable.
  bool get previewShareCapable {
    if (casterToken.text.trim().isNotEmpty) return true;
    try {
      final parsed = CastLaunchConfig.parseRelayUri(url.text.trim());
      return parsed.host.isLoopbackHost;
    } on FormatException {
      return false;
    }
  }

  /// Returns the parent directory of [rawPath] for initializing the native TLS
  /// CA file picker, or `null` for blank or `~`-relative paths.
  static String? initialTlsCaPickerDirectory(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty ||
        trimmed == '~' ||
        trimmed.startsWith('~/') ||
        trimmed.startsWith(r'~\')) {
      return null;
    }
    final isWindowsPath =
        trimmed.contains(r'\') || (trimmed.length >= 2 && trimmed[1] == ':');
    final dir = isWindowsPath
        ? p.windows.dirname(trimmed)
        : p.posix.dirname(trimmed);
    return dir.isEmpty || dir == '.' ? null : dir;
  }

  /// Disposes all owned text controllers.
  void dispose() {
    for (final ctrl in _controllers) {
      ctrl.dispose();
    }
  }
}
