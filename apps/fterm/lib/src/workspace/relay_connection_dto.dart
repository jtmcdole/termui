import 'dart:convert';

import 'package:json_annotation/json_annotation.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

import 'relay_connection_models.dart';

part 'relay_connection_dto.g.dart';

/// Filters [source] down to valid `gcloud` environment key/value pairs.
Map<String, String> sanitizeGcloudEnvironment(Map<Object?, Object?>? source) {
  if (source == null || source.isEmpty) return const <String, String>{};
  final parsed = <String, String>{};
  for (final MapEntry(:key, :value) in source.entries) {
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

Map<String, String> _envFromJson(Object? raw) =>
    raw is Map<Object?, Object?> ? sanitizeGcloudEnvironment(raw) : const {};

Map<String, String>? _envToJson(Map<String, String> env) {
  final sanitized = sanitizeGcloudEnvironment(env);
  return sanitized.isEmpty ? null : sanitized;
}

String _stringOrEmpty(Object? raw) => raw is String ? raw : '';

String? _stringOrNull(Object? raw) => raw is String ? raw : null;

String? _nonEmptyStringToJson(String value) => value.isEmpty ? null : value;

bool _boolOrFalse(Object? raw) => raw == true;

bool? _trueOrNull(bool value) => value ? true : null;

int _schemaVersionFromJson(Object? raw) => switch (raw) {
  final num n when n.isFinite && n.toInt() >= 1 => n.toInt(),
  _ => RelayConnectionsStore.schemaVersion,
};

List<RelayConnectionProfileDto> _connectionsFromJson(Object? raw) {
  if (raw is! List<Object?>) return const <RelayConnectionProfileDto>[];
  final parsed = <RelayConnectionProfileDto>[];
  for (final entry in raw) {
    if (entry is! Map<Object?, Object?>) continue;
    try {
      parsed.add(
        RelayConnectionProfileDto.fromJson(Map<String, Object?>.from(entry)),
      );
    } on Object {
      continue;
    }
  }
  return parsed;
}

/// Generated JSON DTO for [RelayIapConfig].
@JsonSerializable(checked: true, includeIfNull: false)
final class RelayIapConfigDto {
  /// Optional Cloud Run IAP service account email.
  @JsonKey(fromJson: _stringOrEmpty, toJson: _nonEmptyStringToJson)
  final String serviceAccount;

  /// Optional Cloud Run IAP service account JSON key file path.
  @JsonKey(fromJson: _stringOrEmpty, toJson: _nonEmptyStringToJson)
  final String keyFilePath;

  /// Optional custom `gcloud` executable path override.
  @JsonKey(fromJson: _stringOrEmpty, toJson: _nonEmptyStringToJson)
  final String gcloudPath;

  /// Optional extra environment variables forwarded to `gcloud`.
  @JsonKey(fromJson: _envFromJson, toJson: _envToJson)
  final Map<String, String> gcloudEnvironment;

  /// Creates a [RelayIapConfigDto].
  const RelayIapConfigDto({
    this.serviceAccount = '',
    this.keyFilePath = '',
    this.gcloudPath = '',
    this.gcloudEnvironment = const <String, String>{},
  });

  /// Creates a DTO from domain [config].
  factory RelayIapConfigDto.fromDomain(RelayIapConfig config) {
    final normalized = config.normalized();
    return RelayIapConfigDto(
      serviceAccount: normalized.serviceAccount,
      keyFilePath: normalized.keyFilePath,
      gcloudPath: normalized.gcloudPath,
      gcloudEnvironment: normalized.gcloudEnvironment,
    );
  }

  /// Deserializes a [RelayIapConfigDto] from JSON.
  factory RelayIapConfigDto.fromJson(Map<String, Object?> json) =>
      _$RelayIapConfigDtoFromJson(json);

  /// Serializes this DTO to JSON.
  Map<String, Object?> toJson() => _$RelayIapConfigDtoToJson(this);

  /// Converts this DTO into a normalized domain [RelayIapConfig].
  RelayIapConfig toDomain() => RelayIapConfig(
    serviceAccount: serviceAccount,
    keyFilePath: keyFilePath,
    gcloudPath: gcloudPath,
    gcloudEnvironment: gcloudEnvironment,
  ).normalized();
}

/// Generated JSON DTO for [RelayConnectionProfile].
@JsonSerializable(checked: true, explicitToJson: true, includeIfNull: false)
final class RelayConnectionProfileDto {
  /// Stable connection identifier string.
  @JsonKey(fromJson: _stringOrEmpty)
  final String id;

  /// Human-readable display name.
  @JsonKey(fromJson: _stringOrEmpty)
  final String name;

  /// Optional single-grapheme emoji string.
  @JsonKey(fromJson: _stringOrNull)
  final String? emoji;

  /// Relay WebSocket URL string.
  @JsonKey(fromJson: _stringOrEmpty)
  final String serverUrl;

  /// Viewer bearer token.
  @JsonKey(fromJson: _stringOrEmpty)
  final String clientToken;

  /// Optional caster bearer token.
  @JsonKey(fromJson: _stringOrEmpty)
  final String casterToken;

  /// Optional nested Cloud Run IAP and `gcloud` configuration.
  final RelayIapConfigDto? iap;

  /// Optional custom PEM CA certificate path.
  @JsonKey(fromJson: _stringOrEmpty, toJson: _nonEmptyStringToJson)
  final String tlsCaPath;

  /// Whether desktop startup should automatically connect this profile.
  @JsonKey(fromJson: _boolOrFalse, toJson: _trueOrNull)
  final bool autoConnect;

  /// Creates a [RelayConnectionProfileDto].
  const RelayConnectionProfileDto({
    this.id = '',
    this.name = '',
    this.emoji,
    this.serverUrl = '',
    this.clientToken = '',
    this.casterToken = '',
    this.iap,
    this.tlsCaPath = '',
    this.autoConnect = false,
  });

  /// Creates a DTO from domain [profile].
  factory RelayConnectionProfileDto.fromDomain(RelayConnectionProfile profile) {
    final normalizedIap = profile.iap.normalized();
    return RelayConnectionProfileDto(
      id: profile.id.value,
      name: profile.name,
      emoji: (profile.emoji?.isNotEmpty ?? false) ? profile.emoji : null,
      serverUrl: profile.serverUrl,
      clientToken: profile.clientToken,
      casterToken: profile.casterToken,
      iap: normalizedIap.isEmpty
          ? null
          : RelayIapConfigDto.fromDomain(normalizedIap),
      tlsCaPath: profile.tlsCaPath,
      autoConnect: profile.autoConnect,
    );
  }

  /// Deserializes a [RelayConnectionProfileDto] from JSON.
  factory RelayConnectionProfileDto.fromJson(Map<String, Object?> json) =>
      _$RelayConnectionProfileDtoFromJson(json);

  /// Serializes this DTO to JSON.
  Map<String, Object?> toJson() => _$RelayConnectionProfileDtoToJson(this);

  /// Converts this DTO into a normalized domain [RelayConnectionProfile], or
  /// returns `null` when required `id` or `serverUrl` values are invalid.
  RelayConnectionProfile? toDomainOrNull() {
    final trimmedId = id.trim();
    final trimmedUrl = serverUrl.trim();
    if (trimmedId.isEmpty || trimmedUrl.isEmpty) return null;
    try {
      return RelayConnectionProfile(
        id: RelayConnectionId(trimmedId),
        name: name,
        emoji: emoji,
        serverUrl: trimmedUrl,
        clientToken: clientToken,
        casterToken: casterToken,
        iap: iap?.toDomain() ?? RelayIapConfig.empty,
        tlsCaPath: tlsCaPath,
        autoConnect: autoConnect,
      ).normalized();
    } on FormatException {
      return null;
    }
  }
}

/// Generated JSON DTO for [RelayConnectionsStore].
@JsonSerializable(checked: true, explicitToJson: true, includeIfNull: false)
final class RelayConnectionsStoreDto {
  /// Schema version written to disk (`2`).
  @JsonKey(fromJson: _schemaVersionFromJson)
  final int schemaVersion;

  /// Optional default share connection identifier string.
  @JsonKey(fromJson: _stringOrNull)
  final String? defaultShareConnectionId;

  /// Persisted connection profile entries.
  @JsonKey(fromJson: _connectionsFromJson)
  final List<RelayConnectionProfileDto> connections;

  /// Creates a [RelayConnectionsStoreDto].
  const RelayConnectionsStoreDto({
    this.schemaVersion = RelayConnectionsStore.schemaVersion,
    this.defaultShareConnectionId,
    this.connections = const <RelayConnectionProfileDto>[],
  });

  /// Creates a DTO from domain [store].
  factory RelayConnectionsStoreDto.fromDomain(RelayConnectionsStore store) =>
      RelayConnectionsStoreDto(
        schemaVersion: RelayConnectionsStore.schemaVersion,
        defaultShareConnectionId: store.defaultShareConnectionId?.value,
        connections: <RelayConnectionProfileDto>[
          for (final profile in store.connections)
            RelayConnectionProfileDto.fromDomain(profile),
        ],
      );

  /// Deserializes a [RelayConnectionsStoreDto] from JSON.
  factory RelayConnectionsStoreDto.fromJson(Map<String, Object?> json) =>
      _$RelayConnectionsStoreDtoFromJson(json);

  /// Serializes this DTO to JSON.
  Map<String, Object?> toJson() => _$RelayConnectionsStoreDtoToJson(this);

  /// Serializes this DTO as a JSON string.
  String toJsonString() => jsonEncode(toJson());

  /// Decodes a JSON string into a domain [RelayConnectionsStore], returning
  /// [RelayConnectionsStore.empty] on malformed JSON.
  static RelayConnectionsStore decodeJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return RelayConnectionsStore.empty;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return RelayConnectionsStore.empty;
    }
    if (decoded is! Map<Object?, Object?>) return RelayConnectionsStore.empty;
    try {
      return RelayConnectionsStoreDto.fromJson(
        Map<String, Object?>.from(decoded),
      ).toDomain();
    } on Object {
      return RelayConnectionsStore.empty;
    }
  }

  /// Converts this DTO into an immutable [RelayConnectionsStore], skipping
  /// malformed entries, deduplicating IDs (keeping first), capping entries at
  /// [RelayConnectionsStore.maxDecodedConnections], and clearing missing
  /// default share IDs.
  RelayConnectionsStore toDomain() {
    final seen = <RelayConnectionId>{};
    final parsed = <RelayConnectionProfile>[];
    for (final dto in connections) {
      if (parsed.length >= RelayConnectionsStore.maxDecodedConnections) break;
      final profile = dto.toDomainOrNull();
      if (profile == null || !seen.add(profile.id)) continue;
      parsed.add(profile);
    }
    final rawDefault = defaultShareConnectionId?.trim() ?? '';
    final candidateDefault = rawDefault.isEmpty
        ? null
        : RelayConnectionId(rawDefault);
    final validDefault =
        candidateDefault != null && seen.contains(candidateDefault)
        ? candidateDefault
        : null;
    return RelayConnectionsStore(
      connections: List<RelayConnectionProfile>.unmodifiable(parsed),
      defaultShareConnectionId: validDefault,
      sourceSchemaVersion: schemaVersion,
    );
  }
}
