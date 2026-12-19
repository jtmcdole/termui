// GENERATED CODE - DO NOT MODIFY BY HAND

// ignore_for_file: strict_raw_type

part of 'theme_bundle_dto.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

TerminalColorThemeDto _$TerminalColorThemeDtoFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('TerminalColorThemeDto', json, ($checkedConvert) {
  final val = TerminalColorThemeDto(
    id: $checkedConvert('id', (v) => v as String),
    name: $checkedConvert('name', (v) => v as String),
    brightness: $checkedConvert(
      'brightness',
      (v) => $enumDecode(_$TerminalBrightnessEnumMap, v),
    ),
    foreground: $checkedConvert(
      'foreground',
      (v) => const HexColorConverter().fromJson(v as String),
    ),
    background: $checkedConvert(
      'background',
      (v) => const HexColorConverter().fromJson(v as String),
    ),
    cursorColor: $checkedConvert(
      'cursorColor',
      (v) => const HexColorConverter().fromJson(v as String),
    ),
    cursorTextColor: $checkedConvert(
      'cursorTextColor',
      (v) => const HexColorConverter().fromJson(v as String),
    ),
    selectionBackground: $checkedConvert(
      'selectionBackground',
      (v) => const HexColorConverter().fromJson(v as String),
    ),
    selectionForeground: $checkedConvert(
      'selectionForeground',
      (v) => _$JsonConverterFromJson<String, Color>(
        v,
        const HexColorConverter().fromJson,
      ),
    ),
    ansi: $checkedConvert(
      'ansi',
      (v) => (v as List<dynamic>)
          .map((e) => const HexColorConverter().fromJson(e as String))
          .toList(),
    ),
  );
  return val;
});

Map<String, dynamic> _$TerminalColorThemeDtoToJson(
  TerminalColorThemeDto instance,
) => <String, dynamic>{
  'id': instance.id,
  'name': instance.name,
  'brightness': _$TerminalBrightnessEnumMap[instance.brightness]!,
  'foreground': const HexColorConverter().toJson(instance.foreground),
  'background': const HexColorConverter().toJson(instance.background),
  'cursorColor': const HexColorConverter().toJson(instance.cursorColor),
  'cursorTextColor': const HexColorConverter().toJson(instance.cursorTextColor),
  'selectionBackground': const HexColorConverter().toJson(
    instance.selectionBackground,
  ),
  'selectionForeground': ?_$JsonConverterToJson<String, Color>(
    instance.selectionForeground,
    const HexColorConverter().toJson,
  ),
  'ansi': instance.ansi.map(const HexColorConverter().toJson).toList(),
};

const _$TerminalBrightnessEnumMap = {
  TerminalBrightness.dark: 'dark',
  TerminalBrightness.light: 'light',
};

Value? _$JsonConverterFromJson<Json, Value>(
  Object? json,
  Value? Function(Json json) fromJson,
) => json == null ? null : fromJson(json as Json);

Json? _$JsonConverterToJson<Json, Value>(
  Value? value,
  Json? Function(Value value) toJson,
) => value == null ? null : toJson(value);

ThemeBundleEntryDto _$ThemeBundleEntryDtoFromJson(Map<String, dynamic> json) =>
    $checkedCreate('ThemeBundleEntryDto', json, ($checkedConvert) {
      final val = ThemeBundleEntryDto(
        id: $checkedConvert('id', (v) => v as String?),
        name: $checkedConvert('name', (v) => v as String?),
        pairedThemeId: $checkedConvert('pairedThemeId', (v) => v as String?),
        visualGroup: $checkedConvert('visualGroup', (v) => v as String?),
        oklab: $checkedConvert(
          'oklab',
          (v) => ThemeOklabSignature.tryFromJsonList(v),
        ),
        license: $checkedConvert('license', (v) => v as String?),
        source: $checkedConvert('source', (v) => v as String?),
        theme: $checkedConvert(
          'theme',
          (v) => TerminalColorThemeDto.fromJson(v as Map<String, dynamic>),
        ),
      );
      return val;
    });

Map<String, dynamic> _$ThemeBundleEntryDtoToJson(
  ThemeBundleEntryDto instance,
) => <String, dynamic>{
  'id': ?instance.id,
  'name': ?instance.name,
  'pairedThemeId': ?instance.pairedThemeId,
  'visualGroup': ?instance.visualGroup,
  'oklab': ?_oklabToJson(instance.oklab),
  'license': ?instance.license,
  'source': ?instance.source,
  'theme': instance.theme.toJson(),
};

ThemeBundleDto _$ThemeBundleDtoFromJson(Map<String, dynamic> json) =>
    $checkedCreate('ThemeBundleDto', json, ($checkedConvert) {
      final val = ThemeBundleDto(
        schemaVersion: $checkedConvert(
          'schemaVersion',
          (v) => _parseSchemaVersion(v),
        ),
        upstreamCommit: $checkedConvert('upstreamCommit', (v) => v as String?),
        themes: $checkedConvert('themes', (v) => v as List<dynamic>),
      );
      return val;
    });

Map<String, dynamic> _$ThemeBundleDtoToJson(ThemeBundleDto instance) =>
    <String, dynamic>{
      'schemaVersion': instance.schemaVersion,
      'upstreamCommit': ?instance.upstreamCommit,
      'themes': instance.themes,
    };
