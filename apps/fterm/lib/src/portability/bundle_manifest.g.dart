// GENERATED CODE - DO NOT MODIFY BY HAND

// ignore_for_file: strict_raw_type

part of 'bundle_manifest.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

BundleManifestFlags _$BundleManifestFlagsFromJson(Map<String, dynamic> json) =>
    $checkedCreate('BundleManifestFlags', json, ($checkedConvert) {
      final val = BundleManifestFlags(
        includeUserThemes: $checkedConvert(
          'includeUserThemes',
          (v) => v as bool? ?? false,
        ),
        includeWallpaper: $checkedConvert(
          'includeWallpaper',
          (v) => v as bool? ?? false,
        ),
        includeMachineLocal: $checkedConvert(
          'includeMachineLocal',
          (v) => v as bool? ?? false,
        ),
        includeSecurityPosture: $checkedConvert(
          'includeSecurityPosture',
          (v) => v as bool? ?? false,
        ),
        includeRelayEndpoints: $checkedConvert(
          'includeRelayEndpoints',
          (v) => v as bool? ?? false,
        ),
        includeAuthTokens: $checkedConvert(
          'includeAuthTokens',
          (v) => v as bool? ?? false,
        ),
        includePrivateCaCerts: $checkedConvert(
          'includePrivateCaCerts',
          (v) => v as bool? ?? false,
        ),
      );
      return val;
    });

Map<String, dynamic> _$BundleManifestFlagsToJson(
  BundleManifestFlags instance,
) => <String, dynamic>{
  'includeUserThemes': instance.includeUserThemes,
  'includeWallpaper': instance.includeWallpaper,
  'includeMachineLocal': instance.includeMachineLocal,
  'includeSecurityPosture': instance.includeSecurityPosture,
  'includeRelayEndpoints': instance.includeRelayEndpoints,
  'includeAuthTokens': instance.includeAuthTokens,
  'includePrivateCaCerts': instance.includePrivateCaCerts,
};

BundleManifestEntry _$BundleManifestEntryFromJson(Map<String, dynamic> json) =>
    $checkedCreate('BundleManifestEntry', json, ($checkedConvert) {
      final val = BundleManifestEntry(
        sha256: $checkedConvert('sha256', (v) => v as String),
        bytes: $checkedConvert('bytes', (v) => (v as num).toInt()),
      );
      return val;
    });

Map<String, dynamic> _$BundleManifestEntryToJson(
  BundleManifestEntry instance,
) => <String, dynamic>{'sha256': instance.sha256, 'bytes': instance.bytes};

BundleManifestOmission _$BundleManifestOmissionFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('BundleManifestOmission', json, ($checkedConvert) {
  final val = BundleManifestOmission(
    key: $checkedConvert('key', (v) => v as String),
    reason: $checkedConvert('reason', (v) => v as String),
  );
  return val;
});

Map<String, dynamic> _$BundleManifestOmissionToJson(
  BundleManifestOmission instance,
) => <String, dynamic>{'key': instance.key, 'reason': instance.reason};

BundleManifest _$BundleManifestFromJson(Map<String, dynamic> json) =>
    $checkedCreate('BundleManifest', json, ($checkedConvert) {
      final val = BundleManifest(
        version: $checkedConvert(
          'version',
          (v) => (v as num?)?.toInt() ?? kCurrentBundleManifestVersion,
        ),
        appVersion: $checkedConvert('appVersion', (v) => v as String),
        exportedAtUtc: $checkedConvert('exportedAtUtc', (v) => v as String),
        sourcePlatform: $checkedConvert('sourcePlatform', (v) => v as String),
        flags: $checkedConvert(
          'flags',
          (v) => BundleManifestFlags.fromJson(v as Map<String, dynamic>),
        ),
        entries: $checkedConvert(
          'entries',
          (v) => (v as Map<String, dynamic>).map(
            (k, e) => MapEntry(
              k,
              BundleManifestEntry.fromJson(e as Map<String, dynamic>),
            ),
          ),
        ),
        omitted: $checkedConvert(
          'omitted',
          (v) =>
              (v as List<dynamic>?)
                  ?.map(
                    (e) => BundleManifestOmission.fromJson(
                      e as Map<String, dynamic>,
                    ),
                  )
                  .toList() ??
              const <BundleManifestOmission>[],
        ),
      );
      return val;
    });

Map<String, dynamic> _$BundleManifestToJson(BundleManifest instance) =>
    <String, dynamic>{
      'version': instance.version,
      'appVersion': instance.appVersion,
      'exportedAtUtc': instance.exportedAtUtc,
      'sourcePlatform': instance.sourcePlatform,
      'flags': instance.flags.toJson(),
      'entries': instance.entries.map((k, e) => MapEntry(k, e.toJson())),
      'omitted': instance.omitted.map((e) => e.toJson()).toList(),
    };
