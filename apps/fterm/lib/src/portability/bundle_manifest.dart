import 'dart:convert';

import 'package:json_annotation/json_annotation.dart';

part 'bundle_manifest.g.dart';

/// Current supported `.fterm.zip` bundle manifest schema version (`1`).
const int kCurrentBundleManifestVersion = 1;

/// Feature flags recorded in `manifest.json` at export time.
@JsonSerializable(checked: true, includeIfNull: false)
final class BundleManifestFlags {
  /// Whether user themes were bundled.
  final bool includeUserThemes;

  /// Whether a wallpaper image was bundled.
  final bool includeWallpaper;

  /// Whether machine-local settings were exported.
  final bool includeMachineLocal;

  /// Whether security-posture settings were exported.
  final bool includeSecurityPosture;

  /// Whether relay connection profiles were exported.
  final bool includeRelayEndpoints;

  /// Whether relay bearer tokens were exported.
  final bool includeAuthTokens;

  /// Whether public CA PEM certificates were bundled.
  final bool includePrivateCaCerts;

  /// Creates [BundleManifestFlags].
  const BundleManifestFlags({
    this.includeUserThemes = false,
    this.includeWallpaper = false,
    this.includeMachineLocal = false,
    this.includeSecurityPosture = false,
    this.includeRelayEndpoints = false,
    this.includeAuthTokens = false,
    this.includePrivateCaCerts = false,
  });

  /// Deserializes [BundleManifestFlags] from JSON.
  factory BundleManifestFlags.fromJson(Map<String, Object?> json) =>
      _$BundleManifestFlagsFromJson(json);

  /// Serializes [BundleManifestFlags] to JSON.
  Map<String, Object?> toJson() => _$BundleManifestFlagsToJson(this);
}

/// Per-file integrity metadata inside `manifest.json`.
@JsonSerializable(checked: true, includeIfNull: false)
final class BundleManifestEntry {
  /// Lowercase hex SHA-256 digest of the uncompressed file bytes.
  final String sha256;

  /// Exact uncompressed byte length.
  final int bytes;

  /// Creates a [BundleManifestEntry].
  const BundleManifestEntry({required this.sha256, required this.bytes});

  /// Deserializes a [BundleManifestEntry] from JSON.
  factory BundleManifestEntry.fromJson(Map<String, Object?> json) =>
      _$BundleManifestEntryFromJson(json);

  /// Serializes this entry to JSON.
  Map<String, Object?> toJson() => _$BundleManifestEntryToJson(this);
}

/// Record of a field or asset omitted during export.
@JsonSerializable(checked: true, includeIfNull: false)
final class BundleManifestOmission {
  /// Omitted key or asset label (never contains raw host directory paths).
  final String key;

  /// Short reason for omission.
  final String reason;

  /// Creates a [BundleManifestOmission].
  const BundleManifestOmission({required this.key, required this.reason});

  /// Deserializes a [BundleManifestOmission] from JSON.
  factory BundleManifestOmission.fromJson(Map<String, Object?> json) =>
      _$BundleManifestOmissionFromJson(json);

  /// Serializes this omission to JSON.
  Map<String, Object?> toJson() => _$BundleManifestOmissionToJson(this);
}

/// Top-level `manifest.json` metadata schema for `.fterm.zip` bundles (`v1`).
@JsonSerializable(checked: true, explicitToJson: true, includeIfNull: false)
final class BundleManifest {
  /// Schema version (strictly `1`).
  final int version;

  /// `fterm` application version that produced this bundle.
  final String appVersion;

  /// ISO-8601 UTC export timestamp.
  final String exportedAtUtc;

  /// Host platform identifier (`windows`, `macos`, `linux`, or `web`).
  final String sourcePlatform;

  /// Export safety switches active when the bundle was generated.
  final BundleManifestFlags flags;

  /// Map of relative archive path -> integrity entry for every non-manifest file.
  final Map<String, BundleManifestEntry> entries;

  /// Fields or assets excluded during export.
  final List<BundleManifestOmission> omitted;

  /// Creates a [BundleManifest].
  const BundleManifest({
    this.version = kCurrentBundleManifestVersion,
    required this.appVersion,
    required this.exportedAtUtc,
    required this.sourcePlatform,
    required this.flags,
    required this.entries,
    this.omitted = const <BundleManifestOmission>[],
  });

  /// Deserializes a [BundleManifest] from JSON, enforcing `version == 1`.
  factory BundleManifest.fromJson(Map<String, Object?> json) {
    final manifest = _$BundleManifestFromJson(json);
    if (manifest.version != kCurrentBundleManifestVersion) {
      throw FormatException(
        'Unsupported bundle manifest version ${manifest.version}; '
        'expected $kCurrentBundleManifestVersion.',
      );
    }
    if (DateTime.tryParse(manifest.exportedAtUtc) == null) {
      throw FormatException(
        'Invalid manifest exportedAtUtc timestamp: "${manifest.exportedAtUtc}".',
      );
    }
    return manifest;
  }

  /// Parses [rawJson] into a validated `v1` [BundleManifest].
  static BundleManifest decodeJsonString(String rawJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (error) {
      throw FormatException('Malformed manifest.json: ${error.message}');
    }
    if (decoded is! Map<Object?, Object?>) {
      throw const FormatException('manifest.json root must be a JSON object.');
    }
    try {
      return BundleManifest.fromJson(Map<String, Object?>.from(decoded));
    } on CheckedFromJsonException catch (error) {
      throw FormatException('Invalid manifest.json schema: ${error.message}');
    }
  }

  /// Serializes this manifest to JSON.
  Map<String, Object?> toJson() => _$BundleManifestToJson(this);

  /// Encodes this manifest as formatted UTF-8 JSON text.
  String toPrettyJsonString() =>
      '${const JsonEncoder.withIndent('  ').convert(toJson())}\n';
}
