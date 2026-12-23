import 'package:characters/characters.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

import '../launch_config.dart';
import 'relay_connection_dto.dart';

/// Opaque, stable identifier for a configured or runtime relay connection.
extension type const RelayConnectionId(String value) {}

/// Stable identifier assigned when migrating a legacy `v1` relay configuration.
const RelayConnectionId migratedDefaultRelayConnectionId = RelayConnectionId(
  'migrated-default',
);

/// Composite key preventing [SessionId] collisions across simultaneous relays.
typedef RemoteSessionRef = ({
  RelayConnectionId connectionId,
  SessionId sessionId,
});

/// Directory session summary paired with its owning [RelayConnectionId].
typedef RemoteSessionEntry = ({
  RelayConnectionId connectionId,
  SessionSummary session,
});

/// Origin of a connection entry inside `RelayConnectionManager`.
enum RelayConnectionSource {
  /// User-managed profile persisted in `fterm.relay_connections.v2`.
  saved,

  /// Non-persisted connection created from `--server` / `TERMUI_CAST_SERVER_URL`.
  cliEphemeral,

  /// Reserved for `#708` auto-launched local loopback relay.
  managedLocal,
}

/// Result returned by `RelayConnectionManager.saveProfile` so callers sequence
/// stale pane teardown before reconnecting on URL changes.
enum ProfileUpdateEffect {
  /// Only non-transport metadata changed; no reconnect is needed.
  saved,

  /// Transport credentials, IAP, or TLS CA changed on an active connection.
  requiresReconnect,

  /// `serverUrl` changed; old transport is disconnected and stale panes must
  /// close before calling `connect`.
  serverUrlChanged,
}

/// Resolved target when broadcasting a local desktop pane (`Ctrl+\ b`).
sealed class ShareTargetResolution {
  /// Creates a share target resolution result.
  const ShareTargetResolution();
}

/// Unambiguous share target connection.
final class ShareTargetResolved extends ShareTargetResolution {
  /// Selected connection identifier.
  final RelayConnectionId connectionId;

  /// Creates a resolved share target.
  const ShareTargetResolved(this.connectionId);
}

/// Multiple share-capable connections exist with no default designated.
final class ShareTargetAmbiguous extends ShareTargetResolution {
  /// Ordered candidate connection identifiers.
  final List<RelayConnectionId> candidates;

  /// Creates an ambiguous share target list.
  ShareTargetAmbiguous(List<RelayConnectionId> candidates)
    : candidates = List<RelayConnectionId>.unmodifiable(candidates);
}

/// No configured connection is capable of receiving a local pane share.
final class ShareTargetUnavailable extends ShareTargetResolution {
  /// Creates an unavailable share target result.
  const ShareTargetUnavailable();
}

/// Resolved caster endpoint configuration for sharing a local pane to a relay.
typedef RelayShareConfig = ({
  Uri casterServerUri,
  String casterToken,
  IapTokenProvider? iapTokenProvider,
  String? tlsCaPath,
});

/// Pure-Dart persistence seam decoupling `RelayConnectionManager` from Flutter
/// storage implementations.
abstract interface class RelayConnectionsPersistence {
  /// Loads the persisted `v2` connection store (or migrates `v1` when absent).
  RelayConnectionsStore load();

  /// Persists [store] to `fterm.relay_connections.v2`.
  void save(RelayConnectionsStore store);

  /// Scrubs legacy `fterm.relay_credentials.v1` so rejected or deleted secrets
  /// cannot linger or resurrect.
  void clearLegacyCredentials();
}

final RegExp _controlChars = RegExp(
  r'[\x00-\x1F\x7F-\x9F\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]',
);

/// String helpers for relay host checks and single-grapheme tab emojis.
extension RelayConnectionStringX on String {
  /// Whether this host string refers to the local loopback interface.
  bool get isLoopbackHost {
    final lower = trim().toLowerCase();
    return lower == '127.0.0.1' || lower == 'localhost' || lower == '::1';
  }

  /// Strips control characters and truncates this string to at most 1 grapheme
  /// cluster via `package:characters`, returning `null` when empty.
  String? normalizedRelayEmoji() {
    final cleaned = replaceAll(_controlChars, '').trim();
    if (cleaned.isEmpty) return null;
    return cleaned.characters.first;
  }
}

extension _RelayConnectionNameX on String {
  /// Strips control characters, trims, and caps this name at
  /// [RelayConnectionProfile.maxNameLength] graphemes, falling back to
  /// [fallbackHost] or `'Relay'`.
  String normalizedRelayName({required String fallbackHost}) {
    final cleaned = replaceAll(_controlChars, '').trim();
    if (cleaned.isNotEmpty) {
      final chars = cleaned.characters;
      return chars.length <= RelayConnectionProfile.maxNameLength
          ? cleaned
          : chars.take(RelayConnectionProfile.maxNameLength).string.trim();
    }
    final fallback = fallbackHost.replaceAll(_controlChars, '').trim();
    return fallback.isNotEmpty ? fallback : 'Relay';
  }
}

/// Immutable Cloud Run IAP and `gcloud` authentication configuration for a
/// desktop `wss://` relay connection.
final class RelayIapConfig {
  /// Empty IAP configuration with no overrides.
  static const RelayIapConfig empty = RelayIapConfig();

  /// Optional Cloud Run IAP service account email (`gcloud` signing mode).
  final String serviceAccount;

  /// Optional Cloud Run IAP service account JSON key file path.
  final String keyFilePath;

  /// Optional custom `gcloud` executable path override.
  final String gcloudPath;

  /// Optional extra environment variables forwarded to `gcloud`.
  final Map<String, String> gcloudEnvironment;

  /// Creates an immutable [RelayIapConfig].
  const RelayIapConfig({
    this.serviceAccount = '',
    this.keyFilePath = '',
    this.gcloudPath = '',
    this.gcloudEnvironment = const <String, String>{},
  });

  /// Whether all IAP and `gcloud` fields are empty.
  bool get isEmpty =>
      serviceAccount.isEmpty &&
      keyFilePath.isEmpty &&
      gcloudPath.isEmpty &&
      gcloudEnvironment.isEmpty;

  /// Whether any IAP or `gcloud` field is populated.
  bool get isNotEmpty => !isEmpty;

  /// Returns a normalized copy enforcing key-file precedence over service
  /// account and dropping invalid `gcloud` environment entries.
  RelayIapConfig normalized() {
    final trimmedKey = keyFilePath.trim();
    final trimmedSa = trimmedKey.isNotEmpty ? '' : serviceAccount.trim();
    return RelayIapConfig(
      serviceAccount: trimmedSa,
      keyFilePath: trimmedKey,
      gcloudPath: gcloudPath.trim(),
      gcloudEnvironment: sanitizeGcloudEnvironment(gcloudEnvironment),
    );
  }

  /// Returns a copy with specified fields replaced.
  RelayIapConfig copyWith({
    String? serviceAccount,
    String? keyFilePath,
    String? gcloudPath,
    Map<String, String>? gcloudEnvironment,
  }) => RelayIapConfig(
    serviceAccount: serviceAccount ?? this.serviceAccount,
    keyFilePath: keyFilePath ?? this.keyFilePath,
    gcloudPath: gcloudPath ?? this.gcloudPath,
    gcloudEnvironment: gcloudEnvironment ?? this.gcloudEnvironment,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RelayIapConfig &&
          other.serviceAccount == serviceAccount &&
          other.keyFilePath == keyFilePath &&
          other.gcloudPath == gcloudPath &&
          _stringMapEquals(other.gcloudEnvironment, gcloudEnvironment);

  @override
  int get hashCode => Object.hash(
    serviceAccount,
    keyFilePath,
    gcloudPath,
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in gcloudEnvironment.entries)
        Object.hash(key, value),
    ]),
  );
}

/// Immutable configuration for a single saved or runtime relay connection.
final class RelayConnectionProfile {
  /// Maximum grapheme length permitted for a connection [name].
  static const int maxNameLength = 64;

  /// Stable connection identifier.
  final RelayConnectionId id;

  /// Human-readable display name (defaults to parsed URI host).
  final String name;

  /// Optional single-grapheme emoji replacing the tab cloud icon when set.
  final String? emoji;

  /// Canonical `/v1/client` WebSocket URL string.
  final String serverUrl;

  /// Viewer bearer token.
  final String clientToken;

  /// Optional caster bearer token used when publishing local shells.
  final String casterToken;

  /// Optional Cloud Run IAP and `gcloud` authentication configuration.
  final RelayIapConfig iap;

  /// Optional custom PEM CA certificate path for `wss://` connections.
  final String tlsCaPath;

  /// Whether desktop startup should automatically connect this profile.
  final bool autoConnect;

  /// Creates an immutable [RelayConnectionProfile].
  const RelayConnectionProfile({
    required this.id,
    required this.name,
    this.emoji,
    required this.serverUrl,
    this.clientToken = '',
    this.casterToken = '',
    this.iap = RelayIapConfig.empty,
    this.tlsCaPath = '',
    this.autoConnect = false,
  });

  /// Parsed [serverUrl] URI, or `null` if malformed.
  Uri? get parsedServerUri => Uri.tryParse(serverUrl);

  /// Whether this connection can receive outbound local pane shares (`#708`
  /// loopback relays are share-capable without a caster token).
  bool get isShareCapable {
    if (casterToken.isNotEmpty) return true;
    final uri = parsedServerUri;
    return uri != null && uri.host.isLoopbackHost;
  }

  /// Returns a validated, normalized copy of this profile.
  ///
  /// Throws [FormatException] when [serverUrl] cannot be parsed as a relay URI.
  RelayConnectionProfile normalized() {
    final parsedUri = CastLaunchConfig.parseRelayUri(serverUrl);
    return RelayConnectionProfile(
      id: id,
      name: name.normalizedRelayName(fallbackHost: parsedUri.host),
      emoji: emoji?.normalizedRelayEmoji(),
      serverUrl: '$parsedUri',
      clientToken: clientToken,
      casterToken: casterToken,
      iap: iap.normalized(),
      tlsCaPath: tlsCaPath.trim(),
      autoConnect: autoConnect,
    );
  }

  /// Returns a copy with specified fields replaced.
  RelayConnectionProfile copyWith({
    RelayConnectionId? id,
    String? name,
    String? emoji,
    bool clearEmoji = false,
    String? serverUrl,
    String? clientToken,
    String? casterToken,
    RelayIapConfig? iap,
    String? tlsCaPath,
    bool? autoConnect,
  }) => RelayConnectionProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    emoji: clearEmoji ? null : (emoji ?? this.emoji),
    serverUrl: serverUrl ?? this.serverUrl,
    clientToken: clientToken ?? this.clientToken,
    casterToken: casterToken ?? this.casterToken,
    iap: iap ?? this.iap,
    tlsCaPath: tlsCaPath ?? this.tlsCaPath,
    autoConnect: autoConnect ?? this.autoConnect,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RelayConnectionProfile &&
          other.id == id &&
          other.name == name &&
          other.emoji == emoji &&
          other.serverUrl == serverUrl &&
          other.clientToken == clientToken &&
          other.casterToken == casterToken &&
          other.iap == iap &&
          other.tlsCaPath == tlsCaPath &&
          other.autoConnect == autoConnect;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    emoji,
    serverUrl,
    clientToken,
    casterToken,
    iap,
    tlsCaPath,
    autoConnect,
  );
}

/// Persisted `v2` collection of saved relay profiles and default share target.
final class RelayConnectionsStore {
  /// Current schema version written by [toJsonString].
  static const int schemaVersion = 2;

  /// Maximum number of profiles decoded from untrusted JSON.
  static const int maxDecodedConnections = 64;

  /// Empty `v2` store placeholder.
  static const RelayConnectionsStore empty = RelayConnectionsStore();

  /// Ordered, deduplicated saved connection profiles.
  final List<RelayConnectionProfile> connections;

  /// Single designated default share connection ID, or `null` when unset.
  final RelayConnectionId? defaultShareConnectionId;

  /// Schema version observed when decoding from disk. Read-only hydration
  /// never auto-rewrites the stored payload; explicit user profile mutations
  /// serialize using [schemaVersion].
  final int sourceSchemaVersion;

  /// Creates an immutable [RelayConnectionsStore].
  const RelayConnectionsStore({
    this.connections = const <RelayConnectionProfile>[],
    this.defaultShareConnectionId,
    this.sourceSchemaVersion = schemaVersion,
  });

  /// Whether the loaded payload came from a newer schema version (`> 2`).
  bool get isNewerSchema => sourceSchemaVersion > schemaVersion;

  /// Whether no saved profiles are stored.
  bool get isEmpty => connections.isEmpty;

  /// Looks up a profile by [id], or returns `null`.
  RelayConnectionProfile? byId(RelayConnectionId id) {
    for (final profile in connections) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  /// Decodes a [RelayConnectionsStore] from JSON string [raw] via
  /// [RelayConnectionsStoreDto].
  factory RelayConnectionsStore.fromJsonString(String? raw) =>
      RelayConnectionsStoreDto.decodeJsonString(raw);

  /// Serializes this store as a `v2` JSON string via
  /// [RelayConnectionsStoreDto].
  String toJsonString() =>
      RelayConnectionsStoreDto.fromDomain(this).toJsonString();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RelayConnectionsStore &&
          other.defaultShareConnectionId == defaultShareConnectionId &&
          other.sourceSchemaVersion == sourceSchemaVersion &&
          _profileListEquals(other.connections, connections);

  @override
  int get hashCode => Object.hash(
    defaultShareConnectionId,
    sourceSchemaVersion,
    Object.hashAll(connections),
  );
}

/// Immutable live snapshot of one managed relay connection.
final class RelayConnectionSnapshot {
  /// Stable connection identifier.
  final RelayConnectionId id;

  /// Origin (`saved`, `cliEphemeral`, or `managedLocal`).
  final RelayConnectionSource source;

  /// Current profile configuration.
  final RelayConnectionProfile profile;

  /// Live WebSocket/authentication lifecycle state.
  final ClientConnectionState connectionState;

  /// UTC timestamp when authentication succeeded, or `null` when disconnected.
  final DateTime? connectedAtUtc;

  /// Latest fatal authentication error message, if in `authFailed`.
  final String? authErrorMessage;

  /// Latest transport dial error summary, if connecting/reconnecting failed.
  final String? lastConnectError;

  /// Latest directory session summaries advertised by this relay.
  final List<SessionSummary> directorySessions;

  /// Active file upload progress on this connection, or `null` when idle.
  final FileUploadProgress? uploadProgress;

  /// Cumulative inbound wire bytes across transport epochs.
  final int totalRxBytes;

  /// Cumulative outbound wire bytes across transport epochs.
  final int totalTxBytes;

  /// Creates an immutable [RelayConnectionSnapshot].
  RelayConnectionSnapshot({
    required this.id,
    required this.source,
    required this.profile,
    required this.connectionState,
    this.connectedAtUtc,
    this.authErrorMessage,
    this.lastConnectError,
    List<SessionSummary> directorySessions = const <SessionSummary>[],
    this.uploadProgress,
    this.totalRxBytes = 0,
    this.totalTxBytes = 0,
  }) : directorySessions = directorySessions.isEmpty
           ? const <SessionSummary>[]
           : List<SessionSummary>.unmodifiable(directorySessions);

  /// Display label for UI headers, tabs, and tooltips.
  String get displayName {
    if (profile.name.isNotEmpty) return profile.name;
    final host = profile.parsedServerUri?.host ?? '';
    return host.isNotEmpty ? host : profile.serverUrl;
  }
}

bool _stringMapEquals(Map<String, String> a, Map<String, String> b) {
  if (a.length != b.length) return false;
  for (final MapEntry(:key, :value) in a.entries) {
    if (!b.containsKey(key) || b[key] != value) return false;
  }
  return true;
}

bool _profileListEquals(
  List<RelayConnectionProfile> a,
  List<RelayConnectionProfile> b,
) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
