// GENERATED CODE - DO NOT MODIFY BY HAND

// ignore_for_file: strict_raw_type

part of 'relay_connection_dto.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RelayIapConfigDto _$RelayIapConfigDtoFromJson(Map<String, dynamic> json) =>
    $checkedCreate('RelayIapConfigDto', json, ($checkedConvert) {
      final val = RelayIapConfigDto(
        serviceAccount: $checkedConvert(
          'serviceAccount',
          (v) => v == null ? '' : _stringOrEmpty(v),
        ),
        keyFilePath: $checkedConvert(
          'keyFilePath',
          (v) => v == null ? '' : _stringOrEmpty(v),
        ),
        gcloudPath: $checkedConvert(
          'gcloudPath',
          (v) => v == null ? '' : _stringOrEmpty(v),
        ),
        gcloudEnvironment: $checkedConvert(
          'gcloudEnvironment',
          (v) => v == null ? const <String, String>{} : _envFromJson(v),
        ),
      );
      return val;
    });

Map<String, dynamic> _$RelayIapConfigDtoToJson(RelayIapConfigDto instance) =>
    <String, dynamic>{
      'serviceAccount': ?_nonEmptyStringToJson(instance.serviceAccount),
      'keyFilePath': ?_nonEmptyStringToJson(instance.keyFilePath),
      'gcloudPath': ?_nonEmptyStringToJson(instance.gcloudPath),
      'gcloudEnvironment': ?_envToJson(instance.gcloudEnvironment),
    };

RelayConnectionProfileDto _$RelayConnectionProfileDtoFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('RelayConnectionProfileDto', json, ($checkedConvert) {
  final val = RelayConnectionProfileDto(
    id: $checkedConvert('id', (v) => v == null ? '' : _stringOrEmpty(v)),
    name: $checkedConvert('name', (v) => v == null ? '' : _stringOrEmpty(v)),
    emoji: $checkedConvert('emoji', (v) => _stringOrNull(v)),
    serverUrl: $checkedConvert(
      'serverUrl',
      (v) => v == null ? '' : _stringOrEmpty(v),
    ),
    clientToken: $checkedConvert(
      'clientToken',
      (v) => v == null ? '' : _stringOrEmpty(v),
    ),
    casterToken: $checkedConvert(
      'casterToken',
      (v) => v == null ? '' : _stringOrEmpty(v),
    ),
    iap: $checkedConvert(
      'iap',
      (v) => v == null
          ? null
          : RelayIapConfigDto.fromJson(v as Map<String, dynamic>),
    ),
    tlsCaPath: $checkedConvert(
      'tlsCaPath',
      (v) => v == null ? '' : _stringOrEmpty(v),
    ),
    autoConnect: $checkedConvert(
      'autoConnect',
      (v) => v == null ? false : _boolOrFalse(v),
    ),
  );
  return val;
});

Map<String, dynamic> _$RelayConnectionProfileDtoToJson(
  RelayConnectionProfileDto instance,
) => <String, dynamic>{
  'id': instance.id,
  'name': instance.name,
  'emoji': ?instance.emoji,
  'serverUrl': instance.serverUrl,
  'clientToken': instance.clientToken,
  'casterToken': instance.casterToken,
  'iap': ?instance.iap?.toJson(),
  'tlsCaPath': ?_nonEmptyStringToJson(instance.tlsCaPath),
  'autoConnect': ?_trueOrNull(instance.autoConnect),
};

RelayConnectionsStoreDto _$RelayConnectionsStoreDtoFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('RelayConnectionsStoreDto', json, ($checkedConvert) {
  final val = RelayConnectionsStoreDto(
    schemaVersion: $checkedConvert(
      'schemaVersion',
      (v) => v == null
          ? RelayConnectionsStore.schemaVersion
          : _schemaVersionFromJson(v),
    ),
    defaultShareConnectionId: $checkedConvert(
      'defaultShareConnectionId',
      (v) => _stringOrNull(v),
    ),
    connections: $checkedConvert(
      'connections',
      (v) => v == null
          ? const <RelayConnectionProfileDto>[]
          : _connectionsFromJson(v),
    ),
  );
  return val;
});

Map<String, dynamic> _$RelayConnectionsStoreDtoToJson(
  RelayConnectionsStoreDto instance,
) => <String, dynamic>{
  'schemaVersion': instance.schemaVersion,
  'defaultShareConnectionId': ?instance.defaultShareConnectionId,
  'connections': instance.connections.map((e) => e.toJson()).toList(),
};
