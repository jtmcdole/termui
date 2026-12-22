import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

import '../launch_config.dart';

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

  /// Optional Cloud Run IAP service account email (`gcloud` signing mode).
  final String iapServiceAccount;

  /// Optional Cloud Run IAP service account JSON key file path.
  final String iapKeyFilePath;

  /// Optional custom `gcloud` executable path override.
  final String gcloudPath;

  /// Optional extra environment variables forwarded to `gcloud`.
  final Map<String, String> gcloudEnvironment;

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
    this.iapServiceAccount = '',
    this.iapKeyFilePath = '',
    this.gcloudPath = '',
    this.gcloudEnvironment = const <String, String>{},
    this.tlsCaPath = '',
    this.autoConnect = false,
  });

  /// Returns `true` when [host] refers to the local loopback interface.
  static bool isLoopbackHost(String host) {
    final lower = host.trim().toLowerCase();
    return lower == '127.0.0.1' || lower == 'localhost' || lower == '::1';
  }

  /// Strips control characters and truncates [raw] to at most 1 grapheme
  /// cluster via `package:characters`, returning `null` when empty.
  static String? normalizeEmoji(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.replaceAll(_controlChars, '').trim();
    if (cleaned.isEmpty) return null;
    return cleaned.characters.first;
  }

  /// Strips control characters, trims, and caps [raw] at [maxNameLength]
  /// graphemes, falling back to [fallbackHost] or `'Relay'`.
  static String normalizeName(String raw, {required String fallbackHost}) {
    final cleaned = raw.replaceAll(_controlChars, '').trim();
    if (cleaned.isNotEmpty) {
      final chars = cleaned.characters;
      return chars.length <= maxNameLength
          ? cleaned
          : chars.take(maxNameLength).string.trim();
    }
    final fallback = fallbackHost.replaceAll(_controlChars, '').trim();
    return fallback.isNotEmpty ? fallback : 'Relay';
  }

  /// Parsed [serverUrl] URI, or `null` if malformed.
  Uri? get parsedServerUri => Uri.tryParse(serverUrl);

  /// Whether this connection can receive outbound local pane shares (`#708`
  /// loopback relays are share-capable without a caster token).
  bool get isShareCapable {
    if (casterToken.isNotEmpty) return true;
    final uri = parsedServerUri;
    return uri != null && isLoopbackHost(uri.host);
  }

  /// Returns a validated, normalized copy of this profile.
  ///
  /// Throws [FormatException] when [serverUrl] cannot be parsed as a relay URI.
  RelayConnectionProfile normalized() {
    final parsedUri = CastLaunchConfig.parseRelayUri(serverUrl);
    final trimmedKey = iapKeyFilePath.trim();
    final trimmedSa = trimmedKey.isNotEmpty ? '' : iapServiceAccount.trim();
    final validEnv = _sanitizeEnvironmentMap(gcloudEnvironment);
    return RelayConnectionProfile(
      id: id,
      name: normalizeName(name, fallbackHost: parsedUri.host),
      emoji: normalizeEmoji(emoji),
      serverUrl: '$parsedUri',
      clientToken: clientToken,
      casterToken: casterToken,
      iapServiceAccount: trimmedSa,
      iapKeyFilePath: trimmedKey,
      gcloudPath: gcloudPath.trim(),
      gcloudEnvironment: validEnv,
      tlsCaPath: tlsCaPath.trim(),
      autoConnect: autoConnect,
    );
  }

  /// Decodes a [RelayConnectionProfile] from untrusted JSON [raw], returning
  /// `null` when required fields (`id`, `serverUrl`) are missing or invalid.
  static RelayConnectionProfile? tryFromJson(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final rawId = _readTrimmedString(raw['id']);
    final rawUrl = _readTrimmedString(raw['serverUrl']);
    if (rawId.isEmpty || rawUrl.isEmpty) return null;
    final Uri parsedUri;
    try {
      parsedUri = CastLaunchConfig.parseRelayUri(rawUrl);
    } on FormatException {
      return null;
    }
    final keyPath = _readTrimmedString(raw['iapKeyFilePath']);
    final sa = keyPath.isNotEmpty
        ? ''
        : _readTrimmedString(raw['iapServiceAccount']);
    return RelayConnectionProfile(
      id: RelayConnectionId(rawId),
      name: normalizeName(
        _readRawString(raw['name']),
        fallbackHost: parsedUri.host,
      ),
      emoji: normalizeEmoji(_readNullableString(raw['emoji'])),
      serverUrl: '$parsedUri',
      clientToken: _readRawString(raw['clientToken']),
      casterToken: _readRawString(raw['casterToken']),
      iapServiceAccount: sa,
      iapKeyFilePath: keyPath,
      gcloudPath: _readTrimmedString(raw['gcloudPath']),
      gcloudEnvironment: _decodeEnvironmentMap(raw['gcloudEnvironment']),
      tlsCaPath: _readTrimmedString(raw['tlsCaPath']),
      autoConnect: raw['autoConnect'] == true,
    );
  }

  /// Serializes this profile as a JSON-compatible map.
  Map<String, Object?> toJson() {
    final validEnv = _sanitizeEnvironmentMap(gcloudEnvironment);
    return <String, Object?>{
      'id': id.value,
      'name': name,
      if (emoji case final value? when value.isNotEmpty) 'emoji': value,
      'serverUrl': serverUrl,
      'clientToken': clientToken,
      'casterToken': casterToken,
      if (iapServiceAccount.isNotEmpty) 'iapServiceAccount': iapServiceAccount,
      if (iapKeyFilePath.isNotEmpty) 'iapKeyFilePath': iapKeyFilePath,
      if (gcloudPath.isNotEmpty) 'gcloudPath': gcloudPath,
      if (validEnv.isNotEmpty) 'gcloudEnvironment': validEnv,
      if (tlsCaPath.isNotEmpty) 'tlsCaPath': tlsCaPath,
      if (autoConnect) 'autoConnect': true,
    };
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
    String? iapServiceAccount,
    String? iapKeyFilePath,
    String? gcloudPath,
    Map<String, String>? gcloudEnvironment,
    String? tlsCaPath,
    bool? autoConnect,
  }) => RelayConnectionProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    emoji: clearEmoji ? null : (emoji ?? this.emoji),
    serverUrl: serverUrl ?? this.serverUrl,
    clientToken: clientToken ?? this.clientToken,
    casterToken: casterToken ?? this.casterToken,
    iapServiceAccount: iapServiceAccount ?? this.iapServiceAccount,
    iapKeyFilePath: iapKeyFilePath ?? this.iapKeyFilePath,
    gcloudPath: gcloudPath ?? this.gcloudPath,
    gcloudEnvironment: gcloudEnvironment ?? this.gcloudEnvironment,
    tlsCaPath: tlsCaPath ?? this.tlsCaPath,
    autoConnect: autoConnect ?? this.autoConnect,
  );

  static String _readRawString(Object? raw) => raw is String ? raw : '';

  static String? _readNullableString(Object? raw) => raw is String ? raw : null;

  static String _readTrimmedString(Object? raw) =>
      raw is String ? raw.trim() : '';

  static Map<String, String> _decodeEnvironmentMap(Object? raw) {
    if (raw is! Map<Object?, Object?> || raw.isEmpty) {
      return const <String, String>{};
    }
    final parsed = <String, String>{};
    for (final MapEntry(:key, :value) in raw.entries) {
      if (key is! String || value is! String) continue;
      if (!EnvironmentOverrides.isValidName(key) ||
          !EnvironmentOverrides.isValidValue(value)) {
        continue;
      }
      parsed[key] = value;
    }
    return parsed.isEmpty
        ? const <String, String>{}
        : Map<String, String>.unmodifiable(parsed);
  }

  static Map<String, String> _sanitizeEnvironmentMap(
    Map<String, String> source,
  ) => _decodeEnvironmentMap(source);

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
          other.iapServiceAccount == iapServiceAccount &&
          other.iapKeyFilePath == iapKeyFilePath &&
          other.gcloudPath == gcloudPath &&
          _stringMapEquals(other.gcloudEnvironment, gcloudEnvironment) &&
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
    iapServiceAccount,
    iapKeyFilePath,
    gcloudPath,
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in gcloudEnvironment.entries)
        Object.hash(key, value),
    ]),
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

  /// Decodes a [RelayConnectionsStore] from JSON string [raw], skipping
  /// malformed entries individually, dropping duplicate IDs (keeping first),
  /// capping entries at [maxDecodedConnections], and normalizing
  /// [defaultShareConnectionId] to `null` when missing from surviving entries.
  factory RelayConnectionsStore.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return empty;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return empty;
    }
    if (decoded is! Map<Object?, Object?>) return empty;
    final version = _parseSchemaVersion(decoded['schemaVersion']);
    final parsed = _decodeProfiles(decoded['connections']);
    final survivingIds = <RelayConnectionId>{
      for (final profile in parsed) profile.id,
    };
    final defaultId = _parseDefaultShareId(
      decoded['defaultShareConnectionId'],
      survivingIds,
    );
    return RelayConnectionsStore(
      connections: List<RelayConnectionProfile>.unmodifiable(parsed),
      defaultShareConnectionId: defaultId,
      sourceSchemaVersion: version,
    );
  }

  static int _parseSchemaVersion(Object? raw) => switch (raw) {
    final num n when n.isFinite && n.toInt() >= 1 => n.toInt(),
    _ => schemaVersion,
  };

  static List<RelayConnectionProfile> _decodeProfiles(Object? raw) {
    if (raw is! List<Object?>) return const <RelayConnectionProfile>[];
    final seen = <RelayConnectionId>{};
    final parsed = <RelayConnectionProfile>[];
    for (final entry in raw) {
      if (parsed.length >= maxDecodedConnections) break;
      final profile = RelayConnectionProfile.tryFromJson(entry);
      if (profile == null || !seen.add(profile.id)) continue;
      parsed.add(profile);
    }
    return parsed;
  }

  static RelayConnectionId? _parseDefaultShareId(
    Object? raw,
    Set<RelayConnectionId> survivingIds,
  ) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final id = RelayConnectionId(trimmed);
    return survivingIds.contains(id) ? id : null;
  }

  /// Serializes this store as a `v2` JSON string.
  String toJsonString() => jsonEncode(<String, Object?>{
    'schemaVersion': schemaVersion,
    if (defaultShareConnectionId case final id?)
      'defaultShareConnectionId': id.value,
    'connections': [for (final profile in connections) profile.toJson()],
  });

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
