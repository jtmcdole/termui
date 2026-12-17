// GENERATED CODE - DO NOT MODIFY BY HAND

// ignore_for_file: strict_raw_type

part of 'sync_manifest_models.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

UpstreamThemeLicense _$UpstreamThemeLicenseFromJson(Map json) =>
    $checkedCreate('UpstreamThemeLicense', json, ($checkedConvert) {
      final val = UpstreamThemeLicense(
        license: $checkedConvert('license', (v) => _readLicenseString(v)),
        source: $checkedConvert('source', (v) => _normalizeSourceUrl(v)),
      );
      return val;
    });

Map<String, dynamic> _$UpstreamThemeLicenseToJson(
  UpstreamThemeLicense instance,
) => <String, dynamic>{'license': instance.license, 'source': instance.source};

CuratedManifestEntry _$CuratedManifestEntryFromJson(Map json) =>
    $checkedCreate('CuratedManifestEntry', json, ($checkedConvert) {
      $checkKeys(json, allowedKeys: const ['name', 'pairedWith']);
      final val = CuratedManifestEntry(
        name: $checkedConvert('name', (v) => v as String),
        pairedWith: $checkedConvert('pairedWith', (v) => v as String?),
      );
      return val;
    });

Map<String, dynamic> _$CuratedManifestEntryToJson(
  CuratedManifestEntry instance,
) => <String, dynamic>{
  'name': instance.name,
  'pairedWith': ?instance.pairedWith,
};

CuratedManifest _$CuratedManifestFromJson(Map json) =>
    $checkedCreate('CuratedManifest', json, ($checkedConvert) {
      $checkKeys(json, allowedKeys: const ['upstreamCommit', 'themes']);
      final val = CuratedManifest(
        upstreamCommit: $checkedConvert('upstreamCommit', (v) => v as String),
        themes: $checkedConvert(
          'themes',
          (v) => (v as List<dynamic>)
              .map((e) => CuratedManifestEntry.fromJson(e as Map))
              .toList(),
        ),
      );
      return val;
    });

Map<String, dynamic> _$CuratedManifestToJson(CuratedManifest instance) =>
    <String, dynamic>{
      'upstreamCommit': instance.upstreamCommit,
      'themes': instance.themes.map((e) => e.toJson()).toList(),
    };
