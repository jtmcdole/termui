import 'package:checked_yaml/checked_yaml.dart';
import 'package:json_annotation/json_annotation.dart';

part 'sync_manifest_models.g.dart';

final RegExp _lineBreakPattern = RegExp(r'\r?\n');

/// Git commit SHA pattern matching `curated_iterm2_themes.schema.json`.
final RegExp upstreamCommitShaPattern = RegExp(r'^[0-9a-fA-F]{7,40}$');

/// Validates [value] against [upstreamCommitShaPattern] (7 to 40 hex chars).
String validateUpstreamCommitSha(
  String value, {
  String label = 'Curated manifest "upstreamCommit"',
}) {
  if (!upstreamCommitShaPattern.hasMatch(value)) {
    throw FormatException(
      '$label must be a 7-40 character hex SHA (got "$value")',
    );
  }
  return value;
}

String? _normalizeSourceUrl(Object? raw) {
  if (raw == null) return null;
  final lines = [
    for (final line in raw.toString().split(_lineBreakPattern))
      if (line.trim() case final trimmed when trimmed.isNotEmpty) trimmed,
  ];
  return lines.isEmpty ? null : lines.join(', ');
}

String _readLicenseString(Object? raw) => raw?.toString().trim() ?? '';

/// Metadata extracted for a single theme from upstream `licenses.yml`.
@JsonSerializable(anyMap: true, checked: true)
final class UpstreamThemeLicense {
  /// Raw SPDX license expression from `licenses.yml`.
  @JsonKey(fromJson: _readLicenseString)
  final String license;

  /// Optional upstream source URL from `licenses.yml`.
  @JsonKey(fromJson: _normalizeSourceUrl)
  final String? source;

  /// Creates an [UpstreamThemeLicense].
  const UpstreamThemeLicense({required this.license, this.source});

  /// Deserializes an [UpstreamThemeLicense] from a YAML/JSON map.
  // ignore: strict_raw_type
  factory UpstreamThemeLicense.fromJson(Map json) =>
      _$UpstreamThemeLicenseFromJson(json);

  /// Serializes this metadata to a JSON map.
  Map<String, Object?> toJson() => _$UpstreamThemeLicenseToJson(this);
}

/// Single theme entry from `tool/curated_iterm2_themes.yaml`.
@JsonSerializable(
  anyMap: true,
  checked: true,
  disallowUnrecognizedKeys: true,
  includeIfNull: false,
)
final class CuratedManifestEntry {
  /// Exact upstream theme display name matching `ghostty/<name>` and
  /// `licenses.yml`.
  final String name;

  /// Optional opposite-brightness counterpart name in the same manifest.
  final String? pairedWith;

  /// Creates and validates a [CuratedManifestEntry].
  CuratedManifestEntry({required String name, String? pairedWith})
    : name = _requireNonEmpty(name, 'name'),
      pairedWith = _validateOptionalNonEmpty(pairedWith, name);

  /// Deserializes a [CuratedManifestEntry] from a YAML/JSON map.
  // ignore: strict_raw_type
  factory CuratedManifestEntry.fromJson(Map json) =>
      _$CuratedManifestEntryFromJson(json);

  /// Serializes this entry to a JSON map.
  Map<String, Object?> toJson() => _$CuratedManifestEntryToJson(this);

  static String _requireNonEmpty(String value, String field) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw FormatException('Curated theme entry requires non-empty "$field"');
    }
    return trimmed;
  }

  static String? _validateOptionalNonEmpty(String? value, String themeName) {
    if (value == null) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw FormatException(
        'Invalid "pairedWith" value for curated theme "$themeName"',
      );
    }
    return trimmed;
  }
}

/// Parsed contents of `tool/curated_iterm2_themes.yaml`.
@JsonSerializable(
  anyMap: true,
  checked: true,
  disallowUnrecognizedKeys: true,
  explicitToJson: true,
)
final class CuratedManifest {
  /// Pinned commit SHA of `mbadolato/iTerm2-Color-Schemes`.
  final String upstreamCommit;

  /// Ordered list of curated theme entries.
  final List<CuratedManifestEntry> themes;

  /// Creates and validates a [CuratedManifest].
  CuratedManifest({
    required String upstreamCommit,
    required List<CuratedManifestEntry> themes,
  }) : upstreamCommit = _requireCommit(upstreamCommit),
       themes = _requireThemes(themes);

  /// Deserializes a [CuratedManifest] from a YAML/JSON map.
  // ignore: strict_raw_type
  factory CuratedManifest.fromJson(Map json) => _$CuratedManifestFromJson(json);

  /// Serializes this manifest to a JSON map.
  Map<String, Object?> toJson() => _$CuratedManifestToJson(this);

  static String _requireCommit(String value) =>
      validateUpstreamCommitSha(value);

  static List<CuratedManifestEntry> _requireThemes(
    List<CuratedManifestEntry> items,
  ) {
    if (items.isEmpty) {
      throw const FormatException(
        'Curated manifest requires non-empty "themes"',
      );
    }
    return List<CuratedManifestEntry>.unmodifiable(items);
  }
}

/// Parses `tool/curated_iterm2_themes.yaml` via `package:checked_yaml` into a
/// [CuratedManifest].
CuratedManifest parseCuratedManifest(String yamlContent, {Uri? sourceUrl}) {
  try {
    return checkedYamlDecode(yamlContent, (map) {
      if (map == null) {
        throw const FormatException('Curated manifest root must be a map');
      }
      return CuratedManifest.fromJson(map);
    }, sourceUrl: sourceUrl);
  } on ParsedYamlException catch (error) {
    throw FormatException(error.formattedMessage ?? error.message);
  }
}

/// Parses upstream `licenses.yml` via `package:checked_yaml` into a map keyed
/// by theme display name.
Map<String, UpstreamThemeLicense> parseLicensesYaml(
  String yamlContent, {
  Uri? sourceUrl,
}) {
  try {
    return checkedYamlDecode(yamlContent, (map) {
      if (map == null) {
        throw const FormatException('licenses.yml root must be a YAML map');
      }
      final result = <String, UpstreamThemeLicense>{};
      for (final entry in map.entries) {
        final name = entry.key?.toString();
        final Object? value = entry.value;
        // ignore: strict_raw_type
        if (name == null || value is! Map) continue;
        result[name] = UpstreamThemeLicense.fromJson(value);
      }
      return result;
    }, sourceUrl: sourceUrl);
  } on ParsedYamlException catch (error) {
    throw FormatException(error.formattedMessage ?? error.message);
  }
}
