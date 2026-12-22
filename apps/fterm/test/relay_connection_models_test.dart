import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/desktop_launch_env.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> items = <String, String>{};

  @override
  String? getItem(String key) => items[key];

  @override
  void setItem(String key, String value) => items[key] = value;
}

void main() {
  group('Pure-Dart import-boundary fitness test', () {
    test('relay_connection_models.dart and relay_connection_dto.dart have zero Flutter imports', () {
      for (final relPath in const <String>[
        'lib/src/workspace/relay_connection_models.dart',
        'lib/src/workspace/relay_connection_dto.dart',
      ]) {
        final source = File(relPath).readAsStringSync();
        expect(
          source,
          isNot(contains('package:flutter/')),
          reason: '$relPath must remain pure Dart',
        );
        expect(
          source,
          isNot(contains('package:material_ui/')),
          reason: '$relPath must remain pure Dart',
        );
      }
    });
  });

  group('RelayConnectionProfile and RelayConnectionsStore', () {
    test(
      'normalizes 1-grapheme emoji, name length, and IAP mutual exclusivity',
      () {
        const raw = RelayConnectionProfile(
          id: RelayConnectionId('p1'),
          name: '  \x07Prod\nGCP  ',
          emoji: ' \x00🧑‍🔬🎉 ',
          serverUrl: 'https://relay.example.com',
          iap: RelayIapConfig(
            serviceAccount: 'sa@project.iam.gserviceaccount.com',
            keyFilePath: '/tmp/key.json',
          ),
        );
        final normalized = raw.normalized();
        expect(normalized.name, equals('ProdGCP'));
        expect(normalized.emoji, equals('🧑‍🔬'));
        expect(
          normalized.serverUrl,
          equals('wss://relay.example.com/v1/client'),
        );
        expect(normalized.iap.keyFilePath, equals('/tmp/key.json'));
        expect(normalized.iap.serviceAccount, isEmpty);
        expect(' \x00\n '.normalizedRelayEmoji(), isNull);
        expect('127.0.0.1'.isLoopbackHost, isTrue);
        expect('::1'.isLoopbackHost, isTrue);

        final longProfile = RelayConnectionProfile(
          id: const RelayConnectionId('long'),
          name: 'a' * 80,
          serverUrl: 'wss://host.local/v1/client',
        ).normalized();
        expect(
          longProfile.name.length,
          equals(RelayConnectionProfile.maxNameLength),
        );
      },
    );

    test('treats tokenless loopback hosts as share-capable for #708', () {
      const loopback = RelayConnectionProfile(
        id: RelayConnectionId('local'),
        name: 'Local',
        serverUrl: 'ws://127.0.0.1:8420/v1/client',
      );
      const localhost = RelayConnectionProfile(
        id: RelayConnectionId('localhost'),
        name: 'Localhost',
        serverUrl: 'ws://localhost:8420/v1/client',
      );
      const ipv6Loopback = RelayConnectionProfile(
        id: RelayConnectionId('ipv6'),
        name: 'IPv6',
        serverUrl: 'ws://[::1]:8420/v1/client',
      );
      const remoteNoToken = RelayConnectionProfile(
        id: RelayConnectionId('remote'),
        name: 'Remote',
        serverUrl: 'wss://relay.example.com/v1/client',
      );
      const remoteWithToken = RelayConnectionProfile(
        id: RelayConnectionId('remote-cast'),
        name: 'Remote Cast',
        serverUrl: 'wss://relay.example.com/v1/client',
        casterToken: 'secret-caster',
      );

      expect(loopback.isShareCapable, isTrue);
      expect(localhost.isShareCapable, isTrue);
      expect(ipv6Loopback.isShareCapable, isTrue);
      expect(remoteNoToken.isShareCapable, isFalse);
      expect(remoteWithToken.isShareCapable, isTrue);
    });

    test('enforces 64-entry cap, duplicate-ID drop, default validation, and schemaVersion > 2', () {
      final rawEntries = <Map<String, Object?>>[
        {'id': '', 'serverUrl': 'wss://invalid-id.example/v1/client'},
        {'id': 'bad-url', 'serverUrl': 'ftp://bad.example/v1/client'},
        {
          'id': 'dup',
          'name': 'First',
          'serverUrl': 'wss://first.example/v1/client',
          'unknownField': true,
        },
        {
          'id': 'dup',
          'name': 'Second',
          'serverUrl': 'wss://second.example/v1/client',
        },
        for (var i = 0; i < 70; i++)
          {
            'id': 'c-$i',
            'name': 'Conn $i',
            'serverUrl': 'wss://c$i.example/v1/client',
          },
      ];
      final encoded = jsonEncode(<String, Object?>{
        'schemaVersion': 3,
        'defaultShareConnectionId': 'missing-id',
        'connections': rawEntries,
      });
      final store = RelayConnectionsStore.fromJsonString(encoded);
      expect(store.sourceSchemaVersion, equals(3));
      expect(store.isNewerSchema, isTrue);
      expect(
        store.connections.length,
        equals(RelayConnectionsStore.maxDecodedConnections),
      );
      expect(store.byId(const RelayConnectionId('dup'))?.name, equals('First'));
      expect(store.defaultShareConnectionId, isNull);
    });

    test(
      'migrates v1 only when v2 is absent and never falls back on corrupt v2',
      () {
        final storage = _MemorySettingsStorage();
        saveStoredRelayCredentials(
          storage,
          const RelayCredentials(
            serverUrl: 'wss://legacy.example/v1/client',
            clientToken: 'viewer-1',
            casterToken: 'caster-1',
            tlsCaPath: '/etc/ca.pem',
            disabled: true,
          ),
        );

        final migrated = loadStoredRelayConnections(storage);
        expect(migrated.connections.length, equals(1));
        final p = migrated.connections.first;
        expect(p.id, equals(migratedDefaultRelayConnectionId));
        expect(p.serverUrl, equals('wss://legacy.example/v1/client'));
        expect(p.clientToken, equals('viewer-1'));
        expect(p.casterToken, equals('caster-1'));
        expect(p.tlsCaPath, equals('/etc/ca.pem'));
        expect(p.autoConnect, isFalse);
        expect(migrated.defaultShareConnectionId, equals(p.id));

        // Corrupt v2 must NOT fall back to v1 secrets.
        storage.setItem(ftermRelayConnectionsStorageKey, '{corrupt json');
        final fromCorrupt = loadStoredRelayConnections(storage);
        expect(fromCorrupt.connections, isEmpty);

        // Explicit empty v2 must NOT fall back to v1 secrets.
        saveStoredRelayConnections(storage, RelayConnectionsStore.empty);
        final fromEmpty = loadStoredRelayConnections(storage);
        expect(fromEmpty.connections, isEmpty);
      },
    );

    test('value equality, hashCode, isEmpty, and displayName work across models and snapshots', () {
      expect(RelayConnectionsStore.empty.isEmpty, isTrue);
      const profileA = RelayConnectionProfile(
        id: RelayConnectionId('p1'),
        name: 'Prod',
        emoji: '🚀',
        serverUrl: 'wss://prod.example/v1/client',
        clientToken: 'tok',
        iap: RelayIapConfig(
          serviceAccount: 'sa@proj.iam.gserviceaccount.com',
          gcloudPath: '/usr/bin/gcloud',
          gcloudEnvironment: <String, String>{'K': 'V'},
        ),
      );
      const profileB = RelayConnectionProfile(
        id: RelayConnectionId('p1'),
        name: 'Prod',
        emoji: '🚀',
        serverUrl: 'wss://prod.example/v1/client',
        clientToken: 'tok',
        iap: RelayIapConfig(
          serviceAccount: 'sa@proj.iam.gserviceaccount.com',
          gcloudPath: '/usr/bin/gcloud',
          gcloudEnvironment: <String, String>{'K': 'V'},
        ),
      );
      expect(profileA, equals(profileB));
      expect(profileA.hashCode, equals(profileB.hashCode));

      // JSON round-trip preserves nested RelayIapConfig via @JsonSerializable DTOs.
      final roundTripped = RelayConnectionsStore.fromJsonString(
        const RelayConnectionsStore(
          connections: <RelayConnectionProfile>[profileA],
          defaultShareConnectionId: RelayConnectionId('p1'),
        ).toJsonString(),
      );
      expect(roundTripped.connections.single, equals(profileA));

      const storeA = RelayConnectionsStore(
        connections: <RelayConnectionProfile>[profileA],
        defaultShareConnectionId: RelayConnectionId('p1'),
      );
      const storeB = RelayConnectionsStore(
        connections: <RelayConnectionProfile>[profileB],
        defaultShareConnectionId: RelayConnectionId('p1'),
      );
      expect(storeA.isEmpty, isFalse);
      expect(storeA, equals(storeB));
      expect(storeA.hashCode, equals(storeB.hashCode));

      final withName = RelayConnectionSnapshot(
        id: const RelayConnectionId('p1'),
        source: .saved,
        profile: profileA,
        connectionState: .unconnected,
      );
      expect(withName.displayName, equals('Prod'));

      final emptyName = RelayConnectionSnapshot(
        id: const RelayConnectionId('p2'),
        source: .saved,
        profile: const RelayConnectionProfile(
          id: RelayConnectionId('p2'),
          name: '',
          serverUrl: 'wss://fallback.example/v1/client',
        ),
        connectionState: .unconnected,
      );
      expect(emptyName.displayName, equals('fallback.example'));
    });
  });

  group('CastLaunchConfig.hasExplicitServerUrl', () {
    test('preserves defineServerUrl when paired with extra desktop flags', () {
      final config = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm'),
        args: const <String>['--scrollback-lines', '10000'],
        environment: const <String, String>{},
        defineServerUrl: 'wss://define.example/v1/client',
        defineToken: 'tok',
      );
      expect(config.hasExplicitServerUrl, isTrue);
      expect(
        config.serverUri.toString(),
        equals('wss://define.example/v1/client'),
      );
      expect(config.scrollbackLines, equals(10000));
    });

    test('stays false when only --token is supplied without --server', () {
      final config = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm'),
        args: const <String>['--token', 'tok'],
        environment: const <String, String>{},
        onCliSecretWarning: (_) {},
      );
      expect(config.hasExplicitServerUrl, isFalse);
    });
  });
}
