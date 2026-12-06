@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:fake_async/fake_async.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:termui_caster_cli/termui_caster_cli.dart';
import 'package:test/test.dart';

const String _caCertPem = '''
-----BEGIN CERTIFICATE-----
MIIBdzCCAR6gAwIBAgIUXvxwKySGI5WuKDv2Zb4lTDE/7cEwCgYIKoZIzj0EAwIw
GTEXMBUGA1UEAwwOVGVybVVJIFRlc3QgQ0EwIBcNMjYxMjA2MDM1NDQzWhgPMjEy
NjExMTIwMzU0NDNaMBkxFzAVBgNVBAMMDlRlcm1VSSBUZXN0IENBMFkwEwYHKoZI
zj0CAQYIKoZIzj0DAQcDQgAEgAdRv1GTr9lnv3EB1zTfsFHZuZq5hMopZl2wR+gk
XjmGQC9Lx253JAlxzMCE8b+IOFNUeNoUkIW76Pt5y1oFXaNCMEAwHQYDVR0OBBYE
FMONhvbXcDXKz5EFWcYrhFl4zxgiMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/
BAQDAgEGMAoGCCqGSM49BAMCA0cAMEQCIH2edGB2NvNPgXqMe6tH/UCKAMH0a8Dm
tfgWMHaheuKmAiBqhKfDtZflWD63m4agv7lPMJWw69n0uLrYTHjNvr8Ifw==
-----END CERTIFICATE-----
''';

const String _serverCertPem = '''
-----BEGIN CERTIFICATE-----
MIIBfDCCASKgAwIBAgIUCBkRxPt41y9jlYIjlsyVUpDqaN0wCgYIKoZIzj0EAwIw
GTEXMBUGA1UEAwwOVGVybVVJIFRlc3QgQ0EwIBcNMjYxMjA2MDM1NDQzWhgPMjEy
NjExMTIwMzU0NDNaMBQxEjAQBgNVBAMMCTEyNy4wLjAuMTBZMBMGByqGSM49AgEG
CCqGSM49AwEHA0IABMlKoLV2+ZB333w9HLUejWhdr6R3iJ9vfORuQ0qdNN6KmByd
0b7xl5RmAGBVeqQe5thM20YZ70I3j/xSX5VBHMWjSzBJMBoGA1UdEQQTMBGHBH8A
AAGCCWxvY2FsaG9zdDAJBgNVHRMEAjAAMAsGA1UdDwQEAwIFoDATBgNVHSUEDDAK
BggrBgEFBQcDATAKBggqhkjOPQQDAgNIADBFAiBA3UU6lQ67DMCuL5f28xVYpART
eoFFgVG2C4e9ASlMVQIhAMrY3PNjzuqz5i2Yw5n0MtYRGn6dayEBznWm5AJ5UiYS
-----END CERTIFICATE-----
''';

const String _serverKeyPem = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg0gDHSKubFlmazUuC
ntKK26YfxvzdzKTecuijJPuksOWhRANCAATJSqC1dvmQd998PRy1Ho1oXa+kd4if
b3zkbkNKnTTeipgcndG+8ZeUZgBgVXqkHubYTNtGGe9CN4/8Ul+VQRzF
-----END PRIVATE KEY-----
''';

const String _otherCaCertPem = '''
-----BEGIN CERTIFICATE-----
MIIBgTCCASagAwIBAgIUbmQaxxYJ6qDIjqGs4Miz8TVP96IwCgYIKoZIzj0EAwIw
HTEbMBkGA1UEAwwST3RoZXIgVW50cnVzdGVkIENBMCAXDTI2MTIwNjAzNTQ0M1oY
DzIxMjYxMTEyMDM1NDQzWjAdMRswGQYDVQQDDBJPdGhlciBVbnRydXN0ZWQgQ0Ew
WTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAATplgp7ABGQUL58Q4iXSFGf9ocAGVEV
tUAogFnkn/mFCYS1CsNBUAHIQ380AHl6iyLMtERVxTE74rnbO9IcdUPPo0IwQDAd
BgNVHQ4EFgQUxokPQknF2SIewWV87jzJ1h3nPmEwDwYDVR0TAQH/BAUwAwEB/zAO
BgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSQAwRgIhAOHU7VAjdq5jJjEV6g+c
Y66TkBUUIp0L5F0m88cggmjiAiEA6Duebxl5DRa/YsKoeemHUS0WTwQhYfIr9tcD
6+vr6nI=
-----END CERTIFICATE-----
''';

final class _FakePtySession implements PtySession {
  final StreamController<Uint8List> _outputController =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCompleter = Completer<int>();
  bool killed = false;

  @override
  Stream<Uint8List> get output => _outputController.stream;

  @override
  Future<int> get exitCode => _exitCompleter.future;

  Future<void> finish(int code) async {
    if (!_exitCompleter.isCompleted) {
      _exitCompleter.complete(code);
    }
    if (!_outputController.isClosed) {
      await _outputController.close();
    }
  }

  @override
  void writeBytes(Uint8List data) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  bool kill([ProcessSignal signal = .sigterm]) {
    killed = true;
    unawaited(finish(-1));
    return true;
  }
}

final class _CloseTrackingHttpClient implements HttpClient {
  final HttpClient _inner = HttpClient();
  bool closeCalled = false;
  bool forceClosed = false;
  bool openUrlCalled = false;

  @override
  void close({bool force = false}) {
    closeCalled = true;
    if (force) forceClosed = true;
    _inner.close(force: force);
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    openUrlCalled = true;
    return _inner.openUrl(method, url);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

Future<
  ({
    HttpServer server,
    Uri wssUri,
    List<SessionId> registeredSessions,
    List<String> headMethods,
    void Function(String revision) setRevision,
    void Function(SessionId sessionId) sendSpawn,
    Future<void> Function() close,
  })
>
_startPrivateTlsRelay({
  required String certPath,
  required String keyPath,
  String initialRevision = 'rev-1',
  String expectedToken = 'caster-secret',
}) async {
  final serverContext = await TlsServerConfig(
    certPath: certPath,
    keyPath: keyPath,
  ).buildSecurityContext();
  final server = await HttpServer.bindSecure(
    InternetAddress.loopbackIPv4,
    0,
    serverContext,
  );
  var revision = initialRevision;
  final registeredSessions = <SessionId>[];
  final headMethods = <String>[];
  final activeChannels =
      <
        SessionId,
        ({
          Future<void> Function(int, String) close,
          void Function(CastMessage) send,
        })
      >{};

  final sub = server.listen((req) async {
    if (req.method == 'HEAD') {
      headMethods.add(req.method);
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.set(castRevisionHeader, revision);
      await req.response.close();
      return;
    }
    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      req.response.statusCode = HttpStatus.badRequest;
      await req.response.close();
      return;
    }
    final (:channel, :closeWithCode) = await upgradeCastWebSocket(req);
    SessionId? registeredId;
    channel.stream.listen(
      (raw) {
        final msg = BufferFrameCodec.decode(raw);
        if (msg is AuthFrame) {
          if (msg.token != expectedToken) {
            unawaited(closeWithCode(1008, 'Unauthorized'));
            return;
          }
          channel.sink.add(
            BufferFrameCodec.encode(const AuthAcceptedFrame(role: .caster)),
          );
        } else if (msg is RegisterSessionFrame) {
          registeredId = msg.sessionId;
          registeredSessions.add(msg.sessionId);
          activeChannels[msg.sessionId] = (
            close: closeWithCode,
            send: (frame) => channel.sink.add(BufferFrameCodec.encode(frame)),
          );
          channel.sink.add(
            BufferFrameCodec.encode(
              SubscriberCountFrame(
                sessionId: msg.sessionId,
                subscriberCount: 1,
              ),
            ),
          );
        }
      },
      onDone: () {
        if (registeredId != null) {
          activeChannels.remove(registeredId);
        }
      },
      onError: (Object _) {},
    );
  });

  return (
    server: server,
    wssUri: Uri.parse('wss://127.0.0.1:${server.port}/v1/caster'),
    registeredSessions: registeredSessions,
    headMethods: headMethods,
    setRevision: (String next) => revision = next,
    sendSpawn: (SessionId sessionId) {
      activeChannels[sessionId]?.send(SpawnSessionFrame(sessionId: sessionId));
    },
    close: () async {
      await sub.cancel();
      await server.close(force: true);
    },
  );
}

void main() {
  late Directory tempDir;
  late File certFile;
  late File keyFile;
  late File caFile;
  late File otherCaFile;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('caster_tls_test_');
    certFile = File.fromUri(tempDir.uri.resolve('server.pem'));
    keyFile = File.fromUri(tempDir.uri.resolve('server.key'));
    caFile = File.fromUri(tempDir.uri.resolve('ca.pem'));
    otherCaFile = File.fromUri(tempDir.uri.resolve('other-ca.pem'));
    await [
      certFile.writeAsString(_serverCertPem),
      keyFile.writeAsString(_serverKeyPem),
      caFile.writeAsString(_caCertPem),
      otherCaFile.writeAsString(_otherCaCertPem),
    ].wait;
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  group('CasterConfig --tls-ca and TERMUI_CAST_TLS_CA validation', () {
    test('rejects explicit --tls-ca and programmatic tlsConfig on ws://', () {
      check(
        () => CasterConfig.fromArgs(<String>[
          '--server',
          'ws://127.0.0.1:8420/v1/caster',
          '--tls-ca',
          caFile.path,
          '--',
          'sh',
        ]),
      ).throws<FormatException>();

      check(
        () => CasterConfig.fromArgs(<String>[
          '--tls-ca',
          caFile.path,
          '--',
          'sh',
        ]),
      ).throws<FormatException>();

      check(
        () => CasterConfig(
          serverUri: Uri.parse('ws://127.0.0.1:8420/v1/caster'),
          sessionId: const SessionId('ws-with-tls'),
          title: 'sh',
          tlsConfig: TlsClientConfig(caCertPath: caFile.path),
          command: const <String>['sh'],
        ),
      ).throws<FormatException>();
    });

    test(
      'ignores ambient TERMUI_CAST_TLS_CA on ws:// and honors CLI/env on wss://',
      () {
        final defaultWsCfg = CasterConfig.fromArgs(
          const <String>['--', 'zsh'],
          environment: <String, String>{'TERMUI_CAST_TLS_CA': caFile.path},
        )!;
        check(defaultWsCfg.tlsConfig).isNull();

        final explicitWsCfg = CasterConfig.fromArgs(
          const <String>[
            '--server',
            'ws://127.0.0.1:8420/v1/caster',
            '--',
            'zsh',
          ],
          environment: <String, String>{'TERMUI_CAST_TLS_CA': caFile.path},
        )!;
        check(explicitWsCfg.tlsConfig).isNull();

        final envWssCfg = CasterConfig.fromArgs(
          const <String>['--', 'zsh'],
          environment: <String, String>{
            'TERMUI_CAST_SERVER_URL': 'wss://relay.example.com/v1/caster',
            'TERMUI_CAST_TLS_CA': '  ${caFile.path}  ',
          },
        )!;
        check(
          envWssCfg.tlsConfig,
        ).equals(TlsClientConfig(caCertPath: caFile.path));

        final cliOverrideCfg = CasterConfig.fromArgs(
          <String>[
            '--server',
            'wss://relay.example.com/v1/caster',
            '--tls-ca',
            otherCaFile.path,
            '--',
            'zsh',
          ],
          environment: <String, String>{'TERMUI_CAST_TLS_CA': caFile.path},
        )!;
        check(
          cliOverrideCfg.tlsConfig,
        ).equals(TlsClientConfig(caCertPath: otherCaFile.path));

        final cliClearedCfg = CasterConfig.fromArgs(
          const <String>[
            '--server',
            'wss://relay.example.com/v1/caster',
            '--tls-ca',
            '',
            '--',
            'zsh',
          ],
          environment: <String, String>{'TERMUI_CAST_TLS_CA': caFile.path},
        )!;
        check(cliClearedCfg.tlsConfig).isNull();
      },
    );
  });

  group('CasterConnectionMachine async httpClientFactory', () {
    test(
      'closes HttpClient with force if probe aborts while async factory is pending',
      () async {
        final factoryStarted = Completer<void>();
        final allowFactoryResolve = Completer<void>();
        final spyClient = _CloseTrackingHttpClient();

        final machine = CasterConnectionMachine(
          random: Random(0),
          revisionPollInterval: const Duration(seconds: 60),
          revisionProbeUri: Uri.parse('https://127.0.0.1:1/v1/caster'),
          httpClientFactory: () async {
            if (!factoryStarted.isCompleted) factoryStarted.complete();
            await allowFactoryResolve.future;
            return spyClient;
          },
        );
        addTearDown(machine.dispose);

        check(await machine.dispatch(.start)).isTrue();
        check(await machine.dispatch(.connected)).isTrue();
        await factoryStarted.future.timeout(const Duration(seconds: 2));

        // Abort probe while async httpClientFactory is still awaiting.
        check(await machine.dispatch(.beginShutdown)).isTrue();
        check(machine.isRevisionProbeInFlight).isFalse();

        // Resolving factory afterward must immediately close(force: true) without issuing HEAD.
        allowFactoryResolve.complete();
        await pumpEventQueue();
        check(spyClient.openUrlCalled).isFalse();
        check(spyClient.forceClosed).isTrue();
      },
    );

    test(
      'times out stalled async httpClientFactory and force-closes late HttpClient',
      () {
        fakeAsync((async) {
          final allowFactoryResolve = Completer<void>();
          final spyClient = _CloseTrackingHttpClient();
          var factoryCalls = 0;

          final machine = CasterConnectionMachine(
            random: Random(0),
            revisionPollInterval: const Duration(seconds: 60),
            revisionProbeUri: Uri.parse('https://127.0.0.1:1/v1/caster'),
            httpClientFactory: () async {
              factoryCalls++;
              await allowFactoryResolve.future;
              return spyClient;
            },
          );

          unawaited(machine.dispatch(.start));
          async.flushMicrotasks();
          unawaited(machine.dispatch(.connected));
          async.flushMicrotasks();
          check(factoryCalls).equals(1);
          check(machine.isRevisionProbeInFlight).isTrue();

          // Stalled factory must time out cleanly at _httpProbeTimeout (5s).
          async.elapse(const Duration(seconds: 5));
          async.flushMicrotasks();
          check(machine.isRevisionProbeInFlight).isFalse();
          check(spyClient.openUrlCalled).isFalse();
          check(spyClient.forceClosed).isFalse();

          // Late resolution must immediately close(force: true) without issuing HEAD.
          allowFactoryResolve.complete();
          async.flushMicrotasks();
          check(spyClient.openUrlCalled).isFalse();
          check(spyClient.forceClosed).isTrue();

          // Late error after timeout is swallowed without unhandled async failures.
          final failingFactoryCompleter = Completer<HttpClient>();
          final failingMachine = CasterConnectionMachine(
            random: Random(0),
            revisionPollInterval: const Duration(seconds: 60),
            revisionProbeUri: Uri.parse('https://127.0.0.1:1/v1/caster'),
            httpClientFactory: () => failingFactoryCompleter.future,
          );
          unawaited(failingMachine.dispatch(.start));
          async.flushMicrotasks();
          unawaited(failingMachine.dispatch(.connected));
          async.flushMicrotasks();
          async.elapse(const Duration(seconds: 5));
          async.flushMicrotasks();
          check(failingMachine.isRevisionProbeInFlight).isFalse();
          failingFactoryCompleter.completeError(
            StateError('late factory error'),
          );
          async.flushMicrotasks();

          failingMachine.dispose();
          machine.dispose();
          async.flushMicrotasks();
        });
      },
    );
  });

  group(
    'CasterService and CasterSupervisor private-CA TLS without HttpOverrides',
    () {
      test(
        'connects over wss:// with trusted CA, succeeds on async HEAD probe, and reconnects on revision bump',
        () async {
          check(HttpOverrides.current).isNull();
          final relay = await _startPrivateTlsRelay(
            certPath: certFile.path,
            keyPath: keyFile.path,
            initialRevision: 'rev-1',
          );
          addTearDown(relay.close);

          final pty = _FakePtySession();
          final logs = <String>[];
          final service = CasterService(
            config: CasterConfig(
              serverUri: relay.wssUri,
              token: 'caster-secret',
              sessionId: const SessionId('tls-probe-1'),
              title: 'zsh',
              tlsConfig: TlsClientConfig(caCertPath: caFile.path),
              command: const <String>['zsh'],
            ),
            pty: pty,
            revisionPollInterval: const Duration(milliseconds: 60),
            onLog: logs.add,
          );
          addTearDown(() => service.stop(killPty: true));

          await service.start();
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (DateTime.now().isBefore(deadline)) {
            if (service.stateMachine.isRegistered &&
                service.stateMachine.connectedRevision == 'rev-1') {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }

          check(service.stateMachine.isRegistered).isTrue();
          check(service.stateMachine.connectedRevision).equals('rev-1');
          check(relay.registeredSessions.length).equals(1);
          check(relay.headMethods).isNotEmpty();

          // Bump server revision and verify periodic async HEAD probe triggers reconnect.
          relay.setRevision('rev-2');
          final reconnectDeadline = DateTime.now().add(
            const Duration(seconds: 5),
          );
          while (DateTime.now().isBefore(reconnectDeadline)) {
            if (relay.registeredSessions.length >= 2 &&
                service.stateMachine.connectedRevision == 'rev-2') {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          check(relay.registeredSessions.length).isGreaterOrEqual(2);
          check(service.stateMachine.connectedRevision).equals('rev-2');

          await pty.finish(0);
          check(
            await service.done.timeout(const Duration(seconds: 3)),
          ).equals(0);
        },
      );

      test(
        'rejects untrusted CA on wss:// handshake without HttpOverrides',
        () async {
          check(HttpOverrides.current).isNull();
          final relay = await _startPrivateTlsRelay(
            certPath: certFile.path,
            keyPath: keyFile.path,
          );
          addTearDown(relay.close);

          final pty = _FakePtySession();
          final logs = <String>[];
          final failed = Completer<void>();
          final service = CasterService(
            config: CasterConfig(
              serverUri: relay.wssUri,
              token: 'caster-secret',
              sessionId: const SessionId('tls-untrusted-1'),
              title: 'zsh',
              tlsConfig: TlsClientConfig(caCertPath: otherCaFile.path),
              command: const <String>['zsh'],
            ),
            pty: pty,
            baseReconnectDelay: const Duration(seconds: 30),
            onLog: (msg) {
              logs.add(msg);
              if (msg.contains('Connection attempt failed:') &&
                  !failed.isCompleted) {
                failed.complete();
              }
            },
          );
          addTearDown(() => service.stop(killPty: true));

          await service.start();
          await failed.future.timeout(const Duration(seconds: 5));
          check(relay.registeredSessions).isEmpty();
          check(logs.any((m) => m.contains('HandshakeException'))).isTrue();

          await service.stop(killPty: true);
          await service.done.timeout(const Duration(seconds: 3));
        },
      );

      test(
        'CasterSupervisor propagates tlsConfig to remotely spawned child shells',
        () async {
          check(HttpOverrides.current).isNull();
          final relay = await _startPrivateTlsRelay(
            certPath: certFile.path,
            keyPath: keyFile.path,
          );
          addTearDown(relay.close);

          final startedConfigs = <CasterConfig>[];
          final startedPtys = <_FakePtySession>[];
          final primaryConfig = CasterConfig(
            serverUri: relay.wssUri,
            token: 'caster-secret',
            sessionId: const SessionId('tls-sup-primary'),
            title: 'zsh',
            tlsConfig: TlsClientConfig(caCertPath: caFile.path),
            command: const <String>['/bin/zsh'],
          );

          final supervisor = CasterSupervisor(
            primaryConfig: primaryConfig,
            environment: const <String, String>{'SHELL': '/bin/sh'},
            isWindows: false,
            random: Random(42),
            ptyStarter: (cfg) async {
              startedConfigs.add(cfg);
              final pty = _FakePtySession();
              startedPtys.add(pty);
              return pty;
            },
          );
          addTearDown(() => supervisor.stop(killPty: true));

          check(await supervisor.start()).isTrue();
          final primaryDeadline = DateTime.now().add(
            const Duration(seconds: 5),
          );
          while (DateTime.now().isBefore(primaryDeadline)) {
            if (relay.registeredSessions.contains(primaryConfig.sessionId)) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
          check(relay.registeredSessions).contains(primaryConfig.sessionId);

          relay.sendSpawn(primaryConfig.sessionId);
          final spawnDeadline = DateTime.now().add(const Duration(seconds: 5));
          while (DateTime.now().isBefore(spawnDeadline)) {
            if (relay.registeredSessions.length >= 2) break;
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }

          check(startedConfigs.length).equals(2);
          final childConfig = startedConfigs[1];
          check(childConfig.tlsConfig).equals(primaryConfig.tlsConfig);
          check(relay.registeredSessions).contains(childConfig.sessionId);

          for (final pty in startedPtys) {
            await pty.finish(0);
          }
          check(
            await supervisor.done.timeout(const Duration(seconds: 3)),
          ).equals(0);
        },
      );
    },
  );
}
