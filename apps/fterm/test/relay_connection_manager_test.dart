import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/desktop_launch_env.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/workspace/relay_connection_manager.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> items = <String, String>{};

  @override
  String? getItem(String key) => items[key];

  @override
  void setItem(String key, String value) => items[key] = value;
}

final class _FakeRelayPipe {
  final Uri endpointUri;
  final String token;
  final StreamChannelController<Uint8List> _controller =
      StreamChannelController<Uint8List>();
  final List<CastMessage> receivedFromClient = <CastMessage>[];
  late final StreamSubscription<Uint8List> _sub;

  _FakeRelayPipe({required this.endpointUri, required this.token}) {
    _sub = _controller.foreign.stream.listen((bytes) {
      receivedFromClient.add(BufferFrameCodec.decode(bytes));
    });
  }

  StreamChannel<Uint8List> get clientChannel => _controller.local;

  void sendToClient(CastMessage message) {
    _controller.foreign.sink.add(BufferFrameCodec.encode(message));
  }

  Future<void> dropFromServer() async {
    await _controller.foreign.sink.close();
  }

  Future<void> dispose() async {
    await _sub.cancel();
    await _controller.foreign.sink.close();
  }
}

final class _FakeRelayCluster {
  final Map<String, List<_FakeRelayPipe>> pipesByUrl =
      <String, List<_FakeRelayPipe>>{};
  final Set<String> failDialUrls = <String>{};

  RelayRepositoryFactory get factory =>
      ({
        required CastEndpoint endpoint,
        required IapTokenProvider? iapTokenProvider,
        required String? tlsCaPath,
        required void Function(Object error) onConnectError,
      }) {
        WsClientTransport buildTransport(CastEndpoint target) =>
            WsClientTransport(
              serverUri: target.serverUri,
              token: target.token,
              iapTokenProvider: iapTokenProvider,
              tlsCaPath: tlsCaPath,
              channelFactory: () async {
                final uri = target.serverUri;
                final key = '$uri';
                if (failDialUrls.contains(key)) {
                  throw StateError('Simulated dial failure for $key');
                }
                final pipe = _FakeRelayPipe(
                  endpointUri: uri,
                  token: target.token,
                );
                (pipesByUrl[key] ??= <_FakeRelayPipe>[]).add(pipe);
                return pipe.clientChannel;
              },
            );
        return CastClientRepository(
          transport: buildTransport(endpoint),
          transportFactory: buildTransport,
          enableReconnect: false,
          onConnectError: onConnectError,
        );
      };

  _FakeRelayPipe latestPipe(String url) => pipesByUrl[url]!.last;

  Future<void> disposeAll() async {
    for (final list in pipesByUrl.values) {
      for (final pipe in list) {
        await pipe.dispose();
      }
    }
  }
}

void main() {
  group('Pure-Dart import-boundary fitness test', () {
    test('relay_connection_models.dart and relay_connection_manager.dart have zero Flutter imports', () {
      for (final relPath in const <String>[
        'lib/src/workspace/relay_connection_models.dart',
        'lib/src/workspace/relay_connection_manager.dart',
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
          iapServiceAccount: 'sa@project.iam.gserviceaccount.com',
          iapKeyFilePath: '/tmp/key.json',
        );
        final normalized = raw.normalized();
        expect(normalized.name, equals('ProdGCP'));
        expect(normalized.emoji, equals('🧑‍🔬'));
        expect(
          normalized.serverUrl,
          equals('wss://relay.example.com/v1/client'),
        );
        expect(normalized.iapKeyFilePath, equals('/tmp/key.json'));
        expect(normalized.iapServiceAccount, isEmpty);
        expect(RelayConnectionProfile.normalizeEmoji(' \x00\n '), isNull);

        final longName = RelayConnectionProfile.normalizeName(
          'a' * 80,
          fallbackHost: 'host.local',
        );
        expect(longName.length, equals(RelayConnectionProfile.maxNameLength));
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

  group('RelayConnectionManager', () {
    late _MemorySettingsStorage storage;
    late _FakeRelayCluster cluster;
    late DateTime nowUtc;
    late Clock fakeClock;

    setUp(() {
      storage = _MemorySettingsStorage();
      cluster = _FakeRelayCluster();
      nowUtc = DateTime.utc(2026, 12, 22, 18, 0, 0);
      fakeClock = Clock(() => nowUtc);
    });

    tearDown(() async {
      await cluster.disposeAll();
    });

    test(
      'isolates simultaneous relays emitting identical SessionId(shell-1)',
      () async {
        final manager = RelayConnectionManager(
          persistence: SettingsStorageRelayPersistence(storage),
          repositoryFactory: cluster.factory,
          isDesktopHost: true,
          clock: fakeClock,
        );
        addTearDown(manager.dispose);

        final idA = await manager.addProfile(
          const RelayConnectionProfile(
            id: RelayConnectionId('prod'),
            name: 'Prod GCP',
            emoji: '☁️',
            serverUrl: 'wss://prod.example/v1/client',
            clientToken: 'tok-a',
            casterToken: 'cast-a',
          ),
        );
        final idB = await manager.addProfile(
          const RelayConnectionProfile(
            id: RelayConnectionId('home'),
            name: 'Home Mac',
            emoji: '🏠',
            serverUrl: 'wss://home.example/v1/client',
            clientToken: 'tok-b',
          ),
        );

        final pipeA = cluster.latestPipe('wss://prod.example/v1/client');
        final pipeB = cluster.latestPipe('wss://home.example/v1/client');
        pipeA.sendToClient(const AuthAcceptedFrame(role: .client));
        pipeB.sendToClient(const AuthAcceptedFrame(role: .client));
        pipeA.sendToClient(
          SessionDirectoryFrame(
            sessions: const <SessionSummary>[
              SessionSummary(
                id: SessionId('shell-1'),
                title: 'prod-zsh',
                cols: 100,
                rows: 30,
                subscriberCount: 3,
                allowSpawn: true,
              ),
            ],
          ),
        );
        pipeB.sendToClient(
          SessionDirectoryFrame(
            sessions: const <SessionSummary>[
              SessionSummary(
                id: SessionId('shell-1'),
                title: 'home-bash',
                cols: 80,
                rows: 24,
                subscriberCount: 1,
                allowSpawn: false,
              ),
            ],
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final refA = (connectionId: idA, sessionId: const SessionId('shell-1'));
        final refB = (connectionId: idB, sessionId: const SessionId('shell-1'));

        expect(manager.availableRemoteSessions.length, equals(2));
        expect(manager.subscriberCountFor(refA), equals(3));
        expect(manager.subscriberCountFor(refB), equals(1));
        expect(manager.canSpawnRemoteSession(refA), isTrue);
        expect(manager.canSpawnRemoteSession(refB), isFalse);
        expect(manager.connectionById(idA)?.connectedAtUtc, equals(nowUtc));
        expect(manager.connectionById(idB)?.connectedAtUtc, equals(nowUtc));

        // Self-cast filtering on relay A hides only relay A's shell-1.
        manager.setOwnedShareSessions(idA, const <SessionId>{
          SessionId('shell-1'),
        });
        expect(manager.availableRemoteSessions.length, equals(1));
        expect(manager.availableRemoteSessions.first.connectionId, equals(idB));

        // Opening ports routes input/spawn independently.
        final portA = manager.openTerminalPort(refA);
        final portB = manager.openTerminalPort(refB);
        addTearDown(() async {
          await portA.dispose();
          await portB.dispose();
        });
        expect(manager.requestSpawnSession(refA), isTrue);
        expect(manager.requestSpawnSession(refB), isFalse);
        await Future<void>.delayed(Duration.zero);
        expect(
          pipeA.receivedFromClient.whereType<SpawnSessionFrame>().length,
          equals(1),
        );
        expect(
          pipeB.receivedFromClient.whereType<SpawnSessionFrame>(),
          isEmpty,
        );
      },
    );

    test('saveProfile disconnects, bumps disconnectEpoch, and aborts uploads before returning serverUrlChanged', () async {
      final uploadErrors = <(RelayConnectionId, String)>[];
      final manager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(storage),
        repositoryFactory: cluster.factory,
        isDesktopHost: true,
        clock: fakeClock,
        onError: (id, msg) => uploadErrors.add((id, msg)),
      );
      addTearDown(manager.dispose);

      final id = await manager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('c1'),
          name: 'Relay 1',
          serverUrl: 'wss://one.example/v1/client',
          clientToken: 'tok',
        ),
      );
      final pipe1 = cluster.latestPipe('wss://one.example/v1/client');
      pipe1.sendToClient(const AuthAcceptedFrame(role: .client));
      await Future<void>.delayed(Duration.zero);

      final epochBefore = manager.disconnectEpochFor(id);
      final uploadFuture = manager.uploadFiles(
        (connectionId: id, sessionId: const SessionId('s1')),
        <DroppedFileSource>[
          MemoryDroppedFileSource(
            name: 'note.txt',
            bytes: Uint8List.fromList(utf8.encode('hello')),
          ),
        ],
      );
      await Future<void>.delayed(Duration.zero);
      expect(manager.connectionById(id)?.uploadProgress, isNotNull);

      // Metadata-only edit returns saved without disconnecting.
      final metaEffect = await manager.saveProfile(
        manager.connectionById(id)!.profile.copyWith(name: 'Renamed'),
      );
      expect(metaEffect, equals(ProfileUpdateEffect.saved));
      expect(
        manager.connectionById(id)?.connectionState,
        equals(ClientConnectionState.authenticated),
      );

      // serverUrl change disconnects BEFORE returning serverUrlChanged.
      final urlEffect = await manager.saveProfile(
        manager
            .connectionById(id)!
            .profile
            .copyWith(serverUrl: 'wss://two.example/v1/client'),
      );
      expect(urlEffect, equals(ProfileUpdateEffect.serverUrlChanged));
      expect(manager.disconnectEpochFor(id), greaterThan(epochBefore));
      expect(
        manager.connectionById(id)?.connectionState,
        equals(ClientConnectionState.unconnected),
      );
      expect(manager.connectionById(id)?.connectedAtUtc, isNull);
      expect(await uploadFuture, isFalse);
      expect(cluster.pipesByUrl['wss://two.example/v1/client'], isNull);

      // Caller can now close stale panes and call connect().
      await manager.connect(id);
      expect(cluster.pipesByUrl['wss://two.example/v1/client'], hasLength(1));
    });

    test('unexpected disconnect aborts active upload and resets connectedAtUtc while sibling stays live', () async {
      final errors = <(RelayConnectionId, String)>[];
      final manager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(storage),
        repositoryFactory: cluster.factory,
        isDesktopHost: true,
        clock: fakeClock,
        onError: (id, msg) => errors.add((id, msg)),
      );
      addTearDown(manager.dispose);

      final idA = await manager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('a'),
          name: 'A',
          serverUrl: 'wss://a.example/v1/client',
        ),
      );
      final idB = await manager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('b'),
          name: 'B',
          serverUrl: 'wss://b.example/v1/client',
        ),
      );
      final pipeA = cluster.latestPipe('wss://a.example/v1/client');
      final pipeB = cluster.latestPipe('wss://b.example/v1/client');
      pipeA.sendToClient(const AuthAcceptedFrame(role: .client));
      pipeB.sendToClient(const AuthAcceptedFrame(role: .client));
      await Future<void>.delayed(Duration.zero);

      final uploadFuture = manager.uploadFiles(
        (connectionId: idA, sessionId: const SessionId('s1')),
        <DroppedFileSource>[
          MemoryDroppedFileSource(
            name: 'f.bin',
            bytes: Uint8List.fromList(<int>[1, 2, 3]),
          ),
        ],
      );
      await Future<void>.delayed(Duration.zero);

      await pipeA.dropFromServer();
      await Future<void>.delayed(Duration.zero);

      expect(await uploadFuture, isFalse);
      expect(manager.connectionById(idA)?.connectedAtUtc, isNull);
      expect(
        manager.connectionById(idA)?.connectionState,
        equals(ClientConnectionState.reconnecting),
      );
      expect(
        manager.connectionById(idB)?.connectionState,
        equals(ClientConnectionState.authenticated),
      );
      expect(
        manager.aggregateConnectionState,
        equals(ClientConnectionState.reconnecting),
      );
      expect(errors.any((e) => e.$1 == idA), isTrue);

      // Auth failure on B outranks reconnecting on A.
      pipeB.sendToClient(
        const ErrorFrame(code: 'auth_failed', message: 'bad token'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        manager.aggregateConnectionState,
        equals(ClientConnectionState.authFailed),
      );
    });

    test('resolveShareTarget handles unavailable, sole loopback, default, and ambiguous cases', () async {
      final manager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(storage),
        repositoryFactory: cluster.factory,
        isDesktopHost: true,
      );
      addTearDown(manager.dispose);

      expect(manager.resolveShareTarget(), isA<ShareTargetUnavailable>());

      final localId = await manager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('local'),
          name: 'Local',
          serverUrl: 'ws://127.0.0.1:8420/v1/client',
        ),
        connectNow: false,
      );
      expect(
        manager.resolveShareTarget(),
        isA<ShareTargetResolved>().having(
          (r) => r.connectionId,
          'connectionId',
          localId,
        ),
      );

      final prodId = await manager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('prod'),
          name: 'Prod',
          serverUrl: 'wss://prod.example/v1/client',
          casterToken: 'caster-secret',
        ),
        connectNow: false,
      );
      expect(
        manager.resolveShareTarget(),
        isA<ShareTargetAmbiguous>().having(
          (r) => r.candidates,
          'candidates',
          equals(<RelayConnectionId>[localId, prodId]),
        ),
      );

      await manager.saveProfile(
        manager.connectionById(prodId)!.profile,
        setDefaultShare: true,
      );
      expect(
        manager.resolveShareTarget(),
        isA<ShareTargetResolved>().having(
          (r) => r.connectionId,
          'connectionId',
          prodId,
        ),
      );
    });

    test('startAutoConnections registers cliEphemeral, reuses matching saved profile, and promotes to saved', () async {
      saveStoredRelayConnections(
        storage,
        const RelayConnectionsStore(
          connections: <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('saved-1'),
              name: 'Saved One',
              serverUrl: 'wss://saved.example/v1/client',
              clientToken: 'saved-tok',
              autoConnect: true,
            ),
          ],
        ),
      );
      final manager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(storage),
        repositoryFactory: cluster.factory,
        isDesktopHost: true,
      );
      addTearDown(manager.dispose);

      await manager.startAutoConnections(
        CastLaunchConfig(
          serverUri: Uri.parse('wss://cli.example/v1/client'),
          hasExplicitServerUrl: true,
          token: 'cli-tok',
        ),
      );
      expect(manager.connections.length, equals(2));
      final cliSnap = manager.connections.last;
      expect(cliSnap.source, equals(RelayConnectionSource.cliEphemeral));
      expect(cluster.pipesByUrl['wss://saved.example/v1/client'], hasLength(1));
      expect(cluster.pipesByUrl['wss://cli.example/v1/client'], hasLength(1));

      // Promote cliEphemeral to saved persists it to v2 storage.
      await manager.promoteRuntimeConnectionToSaved(cliSnap.id);
      expect(
        manager.connectionById(cliSnap.id)?.source,
        equals(RelayConnectionSource.saved),
      );
      final persisted = loadStoredRelayConnections(storage);
      expect(persisted.connections.length, equals(2));
    });

    test('removeProfile scrubs legacy v1 and writes empty v2 when deleting migrated profile', () async {
      saveStoredRelayCredentials(
        storage,
        const RelayCredentials(
          serverUrl: 'wss://legacy.example/v1/client',
          clientToken: 'secret-v1',
        ),
      );
      final manager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(storage),
        repositoryFactory: cluster.factory,
        isDesktopHost: true,
      );
      addTearDown(manager.dispose);

      expect(manager.connections.length, equals(1));
      await manager.removeProfile(migratedDefaultRelayConnectionId);
      expect(manager.connections, isEmpty);
      expect(loadStoredRelayConnections(storage).connections, isEmpty);
      expect(loadStoredRelayCredentials(storage).isEmpty, isTrue);
    });

    test('Web single-origin enforces URL-matched hydration, persist-on-auth, and unconditional authFailed scrub', () async {
      saveStoredRelayCredentials(
        storage,
        const RelayCredentials(
          serverUrl: 'wss://web.example/v1/client',
          clientToken: 'web-v1-token',
        ),
      );
      final authFailures = <(RelayConnectionId, String)>[];
      final manager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(storage),
        repositoryFactory: cluster.factory,
        isDesktopHost: false,
        onAuthFailed: (id, msg) => authFailures.add((id, msg)),
      );
      addTearDown(manager.dispose);

      await manager.startAutoConnections(
        CastLaunchConfig(
          serverUri: Uri.parse('wss://web.example/v1/client'),
          promptForConnection: true,
        ),
      );
      expect(manager.connections.length, equals(1));
      final pipe = cluster.latestPipe('wss://web.example/v1/client');
      expect(pipe.token, equals('web-v1-token'));

      // AuthAccepted persists v2 on Web.
      pipe.sendToClient(const AuthAcceptedFrame(role: .client));
      await Future<void>.delayed(Duration.zero);
      expect(
        loadStoredRelayConnections(storage).connections.single.clientToken,
        equals('web-v1-token'),
      );

      // Fatal auth error unconditionally scrubs both v2 and v1.
      pipe.sendToClient(
        const ErrorFrame(code: 'auth_failed', message: 'expired'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(authFailures, hasLength(1));
      expect(loadStoredRelayConnections(storage).connections, isEmpty);
      expect(loadStoredRelayCredentials(storage).isEmpty, isTrue);
    });

    test('propagates maxScrollbackCachedRows, prepareForUpdateSwap, disconnectAll, and dispose StateError', () async {
      final manager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(storage),
        repositoryFactory: cluster.factory,
        isDesktopHost: true,
        maxScrollbackCachedRows: 2000,
      );
      final id = await manager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('s'),
          name: 'Scroll',
          serverUrl: 'wss://scroll.example/v1/client',
        ),
        connectNow: false,
      );
      expect(manager.repositoryFor(id)?.maxScrollbackCachedRows, equals(2000));

      manager.setMaxScrollbackCachedRows(8000);
      expect(manager.repositoryFor(id)?.maxScrollbackCachedRows, equals(8000));

      final id2 = await manager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('s2'),
          name: 'Scroll 2',
          serverUrl: 'wss://scroll2.example/v1/client',
        ),
        connectNow: false,
      );
      expect(manager.repositoryFor(id2)?.maxScrollbackCachedRows, equals(8000));

      final epochBeforeSwap = manager.disconnectEpochFor(id);
      manager.prepareForUpdateSwap();
      expect(manager.disconnectEpochFor(id), greaterThan(epochBeforeSwap));

      final errors = await manager.disconnectAll();
      expect(errors, isEmpty);

      await manager.dispose();
      expect(manager.isDisposed, isTrue);
      expect(() => manager.disconnect(id), throwsA(isA<StateError>()));
    });

    test('RelayConnectionProfile, RelayConnectionsStore, and RelayConnectionSnapshot value equality, hashCode, isEmpty, and displayName', () {
      expect(RelayConnectionsStore.empty.isEmpty, isTrue);
      const profileA = RelayConnectionProfile(
        id: RelayConnectionId('p1'),
        name: 'Prod',
        emoji: '🚀',
        serverUrl: 'wss://prod.example/v1/client',
        clientToken: 'tok',
        gcloudEnvironment: <String, String>{'K': 'V'},
      );
      const profileB = RelayConnectionProfile(
        id: RelayConnectionId('p1'),
        name: 'Prod',
        emoji: '🚀',
        serverUrl: 'wss://prod.example/v1/client',
        clientToken: 'tok',
        gcloudEnvironment: <String, String>{'K': 'V'},
      );
      expect(profileA, equals(profileB));
      expect(profileA.hashCode, equals(profileB.hashCode));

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

    test('Pass 1 regressions: initial dial schedules reconnect backoff, removed disconnectEpoch is -1, IAP FileSystemException surfaces, and non-share-capable default clears', () async {
      // 1. Initial dial failure with enableReconnect: true schedules reconnect without throwing.
      var dialAttempts = 0;
      final retryManager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(_MemorySettingsStorage()),
        repositoryFactory:
            ({
              required endpoint,
              required iapTokenProvider,
              required tlsCaPath,
              required onConnectError,
            }) => CastClientRepository(
              transport: WsClientTransport(
                serverUri: endpoint.serverUri,
                token: endpoint.token,
                channelFactory: () async {
                  dialAttempts += 1;
                  throw StateError('connection refused');
                },
              ),
              enableReconnect: true,
              baseReconnectDelay: const Duration(seconds: 30),
              onConnectError: onConnectError,
            ),
        isDesktopHost: true,
      );
      addTearDown(retryManager.dispose);

      final retryId = await retryManager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('retry-1'),
          name: 'Retry Relay',
          serverUrl: 'wss://retry.example/v1/client',
          casterToken: 'caster-secret',
        ),
        setDefaultShare: true,
        connectNow: true,
      );
      expect(dialAttempts, equals(1));
      expect(
        retryManager.connectionById(retryId)?.connectionState,
        equals(ClientConnectionState.reconnecting),
      );
      expect(retryManager.defaultShareConnectionId, equals(retryId));

      // 2. Clearing casterToken on non-loopback wss:// clears defaultShareConnectionId in memory & storage.
      await retryManager.saveProfile(
        retryManager.connectionById(retryId)!.profile.copyWith(casterToken: ''),
      );
      expect(retryManager.defaultShareConnectionId, isNull);

      // 3. Removing a profile makes disconnectEpochFor return -1 (never matching captured epoch 0).
      final capturedEpoch = retryManager.disconnectEpochFor(retryId);
      expect(capturedEpoch, greaterThanOrEqualTo(0));
      await retryManager.removeProfile(retryId);
      expect(retryManager.disconnectEpochFor(retryId), equals(-1));
      expect(
        retryManager.disconnectEpochFor(retryId),
        isNot(equals(capturedEpoch)),
      );

      // 4. Pre-dial FileSystemException from IAP builder surfaces via onError during startAutoConnections.
      final fsStorage = _MemorySettingsStorage();
      saveStoredRelayConnections(
        fsStorage,
        const RelayConnectionsStore(
          connections: <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('iap-fs'),
              name: 'Unreadable Key',
              serverUrl: 'wss://iap.example/v1/client',
              iapKeyFilePath: '/unreadable/sa.json',
              autoConnect: true,
            ),
          ],
        ),
      );
      final reportedErrors = <String>[];
      final fsManager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(fsStorage),
        repositoryFactory: cluster.factory,
        isDesktopHost: true,
        iapProviderBuilder: ({
          required serverUri,
          serviceAccount,
          keyFilePath,
          gcloudPath,
          gcloudEnvironment,
        }) => throw const FileSystemException('Permission denied'),
        onError: (_, msg) => reportedErrors.add(msg),
      );
      addTearDown(fsManager.dispose);

      await fsManager.startAutoConnections(
        CastLaunchConfig(promptForConnection: true),
      );
      expect(
        reportedErrors,
        contains(contains('Saved Cloud Run IAP config invalid')),
      );
    });

    test('Fresh-review regressions: Web saveProfile waits for AuthAccepted before persisting transport edits, startup IAP factory does not leak to non-IAP profiles, and _formatError is grapheme-safe', () async {
      // 1. M1: Web saveProfile must not persist unauthenticated URL/token changes before AuthAccepted.
      final webStorage = _MemorySettingsStorage();
      final webManager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(webStorage),
        repositoryFactory: cluster.factory,
        isDesktopHost: false,
      );
      addTearDown(webManager.dispose);

      await webManager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionManager.webPrimaryConnectionId,
          name: 'relay-a.test',
          serverUrl: 'wss://relay-a.test/v1/client',
          clientToken: 'good-tok-a',
          autoConnect: true,
        ),
        connectNow: true,
      );
      cluster
          .latestPipe('wss://relay-a.test/v1/client')
          .sendToClient(const AuthAcceptedFrame(role: .client));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        loadStoredRelayConnections(webStorage).connections.single.clientToken,
        equals('good-tok-a'),
      );

      final effect = await webManager.saveProfile(
        const RelayConnectionProfile(
          id: RelayConnectionManager.webPrimaryConnectionId,
          name: 'relay-b.test',
          serverUrl: 'wss://relay-b.test/v1/client',
          clientToken: 'unverified-tok-b',
          autoConnect: true,
        ),
      );
      expect(effect, equals(ProfileUpdateEffect.serverUrlChanged));
      // Storage must STILL hold the previously authenticated Relay A credentials until AuthAccepted.
      expect(
        loadStoredRelayConnections(webStorage).connections.single.clientToken,
        equals('good-tok-a'),
      );

      // 2. M2: Startup launchConfig IAP factory must NOT attach to unrelated non-IAP wss profiles.
      final seenIapProviders = <String, IapTokenProvider?>{};
      var factoryCalls = 0;
      final iapManager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(_MemorySettingsStorage()),
        repositoryFactory:
            ({
              required endpoint,
              required iapTokenProvider,
              required tlsCaPath,
              required onConnectError,
            }) {
              seenIapProviders[endpoint.serverUri.host] = iapTokenProvider;
              return cluster.factory(
                endpoint: endpoint,
                iapTokenProvider: iapTokenProvider,
                tlsCaPath: tlsCaPath,
                onConnectError: onConnectError,
              );
            },
        isDesktopHost: true,
        initialLaunchConfig: CastLaunchConfig(
          serverUri: Uri.parse('wss://corp.example.com/v1/client'),
          iapKeyFilePath: '/corp/sa.json',
          iapTokenProviderFactory: (uri) {
            factoryCalls += 1;
            throw const FileSystemException('startup key deleted');
          },
        ),
      );
      addTearDown(iapManager.dispose);

      final personalId = await iapManager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('personal'),
          name: 'Personal',
          serverUrl: 'wss://personal.example.com/v1/client',
          clientToken: 'personal-tok',
        ),
        connectNow: false,
      );
      expect(factoryCalls, equals(0));
      expect(seenIapProviders['personal.example.com'], isNull);

      // 3. L2: Long emoji connect error truncates at grapheme boundary (no broken UTF-16 surrogate).
      final emojiMsg = '${'a' * 239}🔥tail';
      iapManager.recordConnectError(emojiMsg, connectionId: personalId);
      final recorded = iapManager.connectionById(personalId)!.lastConnectError!;
      expect(recorded.endsWith('🔥'), isTrue);
      expect(recorded.contains('tail'), isFalse);
    });
  });
}
