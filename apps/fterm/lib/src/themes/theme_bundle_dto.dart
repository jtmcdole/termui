import 'dart:convert';

import 'package:json_annotation/json_annotation.dart';
import 'package:termui/termui.dart'
    show Color, CustomPaletteOverrides, TerminalBrightness, TerminalColorTheme;

import 'theme_catalog_models.dart';

part 'theme_bundle_dto.g.dart';

/// JSON converter between `#RRGGBB` hex strings and [Color] values.
final class HexColorConverter implements JsonConverter<Color, String> {
  /// Creates a [HexColorConverter].
  const HexColorConverter();

  @override
  Color fromJson(String json) {
    final parsed = CustomPaletteOverrides.parseHexRgb(json);
    if (parsed == null) {
      throw FormatException('Invalid #RRGGBB hex color: "$json"');
    }
    return parsed;
  }

  @override
  String toJson(Color object) => CustomPaletteOverrides.formatHexRgb(object);
}

/// Generated JSON DTO mirroring a 21/22-color [TerminalColorTheme].
@JsonSerializable(checked: true, includeIfNull: false)
final class TerminalColorThemeDto {
  /// Stable theme identifier.
  final String id;

  /// Human-readable display name.
  final String name;

  /// Theme polarity (`dark` or `light`).
  final TerminalBrightness brightness;

  /// Default foreground text color.
  @HexColorConverter()
  final Color foreground;

  /// Default terminal background color.
  @HexColorConverter()
  final Color background;

  /// Cursor fill color.
  @HexColorConverter()
  final Color cursorColor;

  /// Text color drawn inside a block cursor.
  @HexColorConverter()
  final Color cursorTextColor;

  /// Selection highlight background color.
  @HexColorConverter()
  final Color selectionBackground;

  /// Optional selection highlight foreground color.
  @HexColorConverter()
  final Color? selectionForeground;

  /// Exactly 16 ANSI palette colors (`0..15`).
  @HexColorConverter()
  final List<Color> ansi;

  /// Creates and validates a [TerminalColorThemeDto].
  TerminalColorThemeDto({
    required String id,
    required String name,
    required this.brightness,
    required this.foreground,
    required this.background,
    required this.cursorColor,
    required this.cursorTextColor,
    required this.selectionBackground,
    this.selectionForeground,
    required List<Color> ansi,
  }) : id = _requireNonEmpty(id, 'id'),
       name = _requireNonEmpty(name, 'name'),
       ansi = _requireAnsi16(ansi);

  /// Creates a [TerminalColorThemeDto] from a domain [TerminalColorTheme].
  factory TerminalColorThemeDto.fromDomain(TerminalColorTheme theme) =>
      TerminalColorThemeDto(
        id: theme.id,
        name: theme.name,
        brightness: theme.brightness,
        foreground: theme.foreground,
        background: theme.background,
        cursorColor: theme.cursorColor,
        cursorTextColor: theme.cursorTextColor,
        selectionBackground: theme.selectionBackground,
        selectionForeground: theme.selectionForeground,
        ansi: theme.ansi,
      );

  /// Deserializes a [TerminalColorThemeDto] from a JSON map.
  factory TerminalColorThemeDto.fromJson(Map<String, Object?> json) =>
      _$TerminalColorThemeDtoFromJson(json);

  /// Serializes this DTO to a JSON map.
  Map<String, Object?> toJson() => _$TerminalColorThemeDtoToJson(this);

  /// Converts this DTO into an immutable [TerminalColorTheme].
  TerminalColorTheme toDomain() => TerminalColorTheme(
    id: id,
    name: name,
    brightness: brightness,
    foreground: foreground,
    background: background,
    cursorColor: cursorColor,
    cursorTextColor: cursorTextColor,
    selectionBackground: selectionBackground,
    selectionForeground: selectionForeground,
    ansi: ansi,
  );

  static String _requireNonEmpty(String value, String field) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw FormatException('Theme "$field" must not be empty.');
    }
    return trimmed;
  }

  static List<Color> _requireAnsi16(List<Color> colors) {
    if (colors.length != 16) {
      throw FormatException(
        'Theme "ansi" must contain 16 colors (got ${colors.length}).',
      );
    }
    return List<Color>.unmodifiable(colors);
  }
}

/// Serializes [theme] into a JSON map using [TerminalColorThemeDto].
Map<String, Object?> encodeTerminalColorThemeJson(TerminalColorTheme theme) =>
    TerminalColorThemeDto.fromDomain(theme).toJson();

/// Attempts to decode [raw] into a [TerminalColorTheme], returning `null` if
/// invalid.
TerminalColorTheme? tryDecodeTerminalColorThemeJson(Object? raw) {
  if (raw is! Map<String, Object?>) return null;
  try {
    return TerminalColorThemeDto.fromJson(raw).toDomain();
  } on CheckedFromJsonException {
    return null;
  }
}

List<double>? _oklabToJson(ThemeOklabSignature? sig) => sig?.toJsonList();

/// Generated JSON DTO mirroring one entry in a `v1` catalog bundle.
@JsonSerializable(checked: true, explicitToJson: true, includeIfNull: false)
final class ThemeBundleEntryDto {
  /// Optional outer theme identifier (defaults to `theme.id`).
  final String? id;

  /// Optional outer display name (defaults to `theme.name`).
  final String? name;

  /// Optional counterpart theme ID of opposite polarity.
  final String? pairedThemeId;

  /// Optional wire name for [ThemeVisualGroup].
  final String? visualGroup;

  /// Optional precomputed 5-float OKLab signature.
  @JsonKey(fromJson: ThemeOklabSignature.tryFromJsonList, toJson: _oklabToJson)
  final ThemeOklabSignature? oklab;

  /// Optional SPDX license identifier.
  final String? license;

  /// Optional upstream source URL.
  final String? source;

  /// Nested 21/22-color terminal palette payload.
  final TerminalColorThemeDto theme;

  /// Creates a [ThemeBundleEntryDto].
  const ThemeBundleEntryDto({
    this.id,
    this.name,
    this.pairedThemeId,
    this.visualGroup,
    this.oklab,
    this.license,
    this.source,
    required this.theme,
  });

  /// Creates a [ThemeBundleEntryDto] from a domain [ThemeCatalogEntry].
  factory ThemeBundleEntryDto.fromEntry(ThemeCatalogEntry entry) =>
      ThemeBundleEntryDto(
        id: entry.id,
        name: entry.name,
        pairedThemeId: entry.pairedThemeId,
        visualGroup: entry.visualGroup.wireName,
        oklab: entry.oklab,
        license: entry.license,
        source: entry.sourceUrl,
        theme: TerminalColorThemeDto.fromDomain(entry.theme),
      );

  /// Deserializes a [ThemeBundleEntryDto] from a JSON map.
  factory ThemeBundleEntryDto.fromJson(Map<String, Object?> json) =>
      _$ThemeBundleEntryDtoFromJson(json);

  /// Serializes this DTO to a JSON map.
  Map<String, Object?> toJson() => _$ThemeBundleEntryDtoToJson(this);
}

int _parseSchemaVersion(Object? raw) {
  if (raw is int) return raw;
  throw FormatException(
    'Theme bundle "schemaVersion" must be an integer (got $raw).',
  );
}

/// Generated JSON DTO mirroring the root envelope of a `v1` catalog bundle.
@JsonSerializable(checked: true, explicitToJson: true, includeIfNull: false)
final class ThemeBundleDto {
  /// Bundle format version (currently `1`).
  @JsonKey(fromJson: _parseSchemaVersion)
  final int schemaVersion;

  /// Optional pinned upstream commit SHA.
  final String? upstreamCommit;

  /// Raw list of theme entry payloads so individual malformed entries can be
  /// skipped with non-fatal warnings.
  final List<Object?> themes;

  /// Creates a [ThemeBundleDto].
  const ThemeBundleDto({
    required this.schemaVersion,
    this.upstreamCommit,
    required this.themes,
  });

  /// Deserializes a [ThemeBundleDto] from a JSON map.
  factory ThemeBundleDto.fromJson(Map<String, Object?> json) =>
      _$ThemeBundleDtoFromJson(json);

  /// Serializes this DTO to a JSON map.
  Map<String, Object?> toJson() => _$ThemeBundleDtoToJson(this);
}

/// Encodes [entries] into a `v1` JSON catalog bundle string.
///
/// When [pretty] is `true`, emits 2-space indented JSON with recursively
/// alphabetized object keys for deterministic, human-readable Git diffs.
String encodeThemeBundleJson({
  required Iterable<ThemeCatalogEntry> entries,
  String? upstreamCommit,
  bool pretty = false,
}) {
  final dto = ThemeBundleDto(
    schemaVersion: 1,
    upstreamCommit: upstreamCommit,
    themes: [
      for (final entry in entries)
        ThemeBundleEntryDto.fromEntry(entry).toJson(),
    ],
  );
  final payload = pretty
      ? _sortJsonKeysRecursively(dto.toJson())
      : dto.toJson();
  return pretty
      ? const JsonEncoder.withIndent('  ').convert(payload)
      : jsonEncode(payload);
}

Object? _sortJsonKeysRecursively(Object? value) {
  if (value is Map<Object?, Object?>) {
    final entries = [
      for (final entry in value.entries)
        (key: entry.key.toString(), value: entry.value),
    ]..sort((a, b) => a.key.compareTo(b.key));
    return <String, Object?>{
      for (final (:key, :value) in entries)
        key: _sortJsonKeysRecursively(value),
    };
  }
  if (value is List<Object?>) {
    return <Object?>[for (final item in value) _sortJsonKeysRecursively(item)];
  }
  return value;
}
