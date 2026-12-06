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
MIIBdTCCARygAwIBAgIUd20XIDGCYoaYndh7bBdAyofd3ZowCgYIKoZIzj0EAwIw
GTEXMBUGA1UEAwwOVGVybVVJIFRlc3QgQ0EwHhcNMjYxMjA2MDYzODM5WhcNMzYx
MjAzMDYzODM5WjAZMRcwFQYDVQQDDA5UZXJtVUkgVGVzdCBDQTBZMBMGByqGSM49
AgEGCCqGSM49AwEHA0IABCNCldQSKLrWljdZREUGNo8hppCgFrPo4rVPh1brBPGl
dO9rj+9HsSuiz9qB6qlNNHV5i9D1P5c9Ds19CluD6hKjQjBAMA8GA1UdEwEB/wQF
MAMBAf8wDgYDVR0PAQH/BAQDAgEGMB0GA1UdDgQWBBSYLlEvj4PJYiv2BTK4urSg
PxscVzAKBggqhkjOPQQDAgNHADBEAiA5fEVFjjzjxl2ttIBVbLaFxKDIf7hySBMA
gcIJA8iEowIgZ2DK70uGzF53Tn7ZvAgPiR59t9TBUS1b7NHGT7727i0=
-----END CERTIFICATE-----
''';

const String _serverCertPem = '''
-----BEGIN CERTIFICATE-----
MIIBwjCCAWigAwIBAgIUZh3UjVUnR7vwti6jowUm8A5wQEMwCgYIKoZIzj0EAwIw
GTEXMBUGA1UEAwwOVGVybVVJIFRlc3QgQ0EwHhcNMjYxMjA2MDYzODM5WhcNMjkw
MjEzMDYzODM5WjAUMRIwEAYDVQQDDAkxMjcuMC4wLjEwWTATBgcqhkjOPQIBBggq
hkjOPQMBBwNCAAQNZgi/FOMjbK7hUvsn3phdpeYO5BVuubBz9XbaA0QxnjjpNrIH
3Co5l6C+Rb6KgG/bdWSLEnKleElbguSNtSgfo4GSMIGPMAwGA1UdEwEB/wQCMAAw
DgYDVR0PAQH/BAQDAgeAMBMGA1UdJQQMMAoGCCsGAQUFBwMBMBoGA1UdEQQTMBGH
BH8AAAGCCWxvY2FsaG9zdDAdBgNVHQ4EFgQUPcckL7b4qAG40a+qWGFemXWKX1Qw
HwYDVR0jBBgwFoAUmC5RL4+DyWIr9gUyuLq0oD8bHFcwCgYIKoZIzj0EAwIDSAAw
RQIhANfs94bSLxyTGjXL0fXKW/Dz9oNZa5EFZnw0F9JW6DaDAiBFgD85foqPqKGz
PQ/TfiZUuMV6QHWDsP5TLV9XXRGB6w==
-----END CERTIFICATE-----
''';

const String _serverKeyPem = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg/2OnKaKGLzPBMwJD
6Yl0kVK9f7qIBLwm8wVOu+RljDOhRANCAAQNZgi/FOMjbK7hUvsn3phdpeYO5BVu
ubBz9XbaA0QxnjjpNrIH3Co5l6C+Rb6KgG/bdWSLEnKleElbguSNtSgf
-----END PRIVATE KEY-----
''';

const String _otherCaCertPem = '''
-----BEGIN CERTIFICATE-----
MIIBfjCCASSgAwIBAgIUHA7t/jXVq72kYuFdC50SVhoybFUwCgYIKoZIzj0EAwIw
HTEbMBkGA1UEAwwST3RoZXIgVW50cnVzdGVkIENBMB4XDTI2MTIwNjA2MzgzOVoX
DTM2MTIwMzA2MzgzOVowHTEbMBkGA1UEAwwST3RoZXIgVW50cnVzdGVkIENBMFkw
EwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEAPgfpMGgaZmvludVGxrFeqk0loMsczkn
YgcZkOOGbFzmxIfIVfzoM9mIsgQ+XXS03xfgMhnhsCHEh3hqkz7nUKNCMEAwDwYD
VR0TAQH/BAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwHQYDVR0OBBYEFKbcMOJbSH1i
UnnUkuM+ysdWq0K3MAoGCCqGSM49BAMCA0gAMEUCICRS3XP+VkvenXfMxVYsW3Ea
smEKwJthkKW0ohYwGRCoAiEAkfttDrIzBnmXeJR3EfjQzLVv4bjaXc7disu3IqCh
M0o=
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

    test(
      'expands leading ~/ in --tls-ca and TERMUI_CAST_TLS_CA using injected environment only',
      () {
        final expectedCaPath = expandHomePath(
          '~/ca.pem',
          environment: <String, String>{'HOME': tempDir.path},
        );

        final cliHomeCfg = CasterConfig.fromArgs(
          const <String>[
            '--server',
            'wss://relay.example.com/v1/caster',
            '--tls-ca=~/ca.pem',
            '--',
            'zsh',
          ],
          environment: <String, String>{'HOME': tempDir.path},
        )!;
        check(cliHomeCfg.tlsConfig).isNotNull();
        check(cliHomeCfg.tlsConfig!.caCertPath).equals(expectedCaPath);
        check(
          cliHomeCfg.tlsConfig!.caCertPath,
        ).not((it) => it.equals('~/ca.pem'));

        final envHomeCfg = CasterConfig.fromArgs(
          const <String>['--', 'zsh'],
          environment: <String, String>{
            'HOME': tempDir.path,
            'TERMUI_CAST_SERVER_URL': 'wss://relay.example.com/v1/caster',
            'TERMUI_CAST_TLS_CA': '~/ca.pem',
          },
        )!;
        check(envHomeCfg.tlsConfig).isNotNull();
        check(envHomeCfg.tlsConfig!.caCertPath).equals(expectedCaPath);

        final noHomeCliCfg = CasterConfig.fromArgs(const <String>[
          '--server',
          'wss://relay.example.com/v1/caster',
          '--tls-ca=~/ca.pem',
          '--',
          'zsh',
        ], environment: const <String, String>{})!;
        check(
          noHomeCliCfg.tlsConfig,
        ).equals(TlsClientConfig(caCertPath: '~/ca.pem'));

        final noHomeEnvCfg = CasterConfig.fromArgs(
          const <String>['--', 'zsh'],
          environment: const <String, String>{
            'TERMUI_CAST_SERVER_URL': 'wss://relay.example.com/v1/caster',
            'TERMUI_CAST_TLS_CA': '~/ca.pem',
          },
        )!;
        check(
          noHomeEnvCfg.tlsConfig,
        ).equals(TlsClientConfig(caCertPath: '~/ca.pem'));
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

  group('CasterService and CasterSupervisor private-CA TLS without HttpOverrides', () {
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
        check(await service.done.timeout(const Duration(seconds: 3))).equals(0);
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
        final primaryDeadline = DateTime.now().add(const Duration(seconds: 5));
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

    test(
      'preserves injected empty environment for ~/ca.pem in CasterService and CasterSupervisor without falling back to Platform.environment',
      () async {
        check(HttpOverrides.current).isNull();
        final hostExpandedPath = expandHomePath(
          '~/ca.pem',
          environment: Platform.environment,
        );
        final requestedPaths = <String>[];
        final rootZone = Zone.root;
        final pty = _FakePtySession();
        final failed = Completer<void>();

        final noHomeConfig = CasterConfig.fromArgs(const <String>[
          '--server',
          'wss://127.0.0.1:1/v1/caster',
          '--tls-ca=~/ca.pem',
          '--',
          'zsh',
        ], environment: const <String, String>{})!;
        check(noHomeConfig.environment).isNotNull().deepEquals(const {});
        check(
          () => noHomeConfig.environment!['HOME'] = '/tmp',
        ).throws<UnsupportedError>();

        await IOOverrides.runZoned(
          () async {
            final service = CasterService(
              config: noHomeConfig,
              pty: pty,
              baseReconnectDelay: const Duration(seconds: 30),
              onLog: (msg) {
                if (msg.contains('Connection attempt failed:') &&
                    !failed.isCompleted) {
                  failed.complete();
                }
              },
            );
            addTearDown(() => service.stop(killPty: true));
            await service.start();
            await failed.future.timeout(const Duration(seconds: 5));
            await service.stop(killPty: true);
            await service.done.timeout(const Duration(seconds: 3));
          },
          createFile: (path) {
            requestedPaths.add(path);
            return rootZone.run(() => File(path));
          },
        );

        check(requestedPaths).contains('~/ca.pem');
        if (hostExpandedPath != '~/ca.pem') {
          check(requestedPaths).not((it) => it.contains(hostExpandedPath));
        }

        // Also verify revision HTTP probe and CasterSupervisor child configs
        // forward primaryConfig.environment hermetically.
        final relay = await _startPrivateTlsRelay(
          certPath: certFile.path,
          keyPath: keyFile.path,
        );
        addTearDown(relay.close);

        final relayPaths = <String>[];
        final startedConfigs = <CasterConfig>[];
        final startedPtys = <_FakePtySession>[];
        final primaryConfig = CasterConfig.fromArgs(<String>[
          '--server',
          '${relay.wssUri}',
          '--token',
          'caster-secret',
          '--tls-ca=~/ca.pem',
          '--session-id',
          'tls-env-primary',
          '--',
          '/bin/zsh',
        ], environment: const <String, String>{})!;

        await IOOverrides.runZoned(
          () async {
            final supervisor = CasterSupervisor(
              primaryConfig: primaryConfig,
              environment: const <String, String>{'SHELL': '/bin/sh'},
              isWindows: false,
              random: Random(7),
              revisionPollInterval: const Duration(milliseconds: 60),
              ptyStarter: (cfg) async {
                startedConfigs.add(cfg);
                final spawnedPty = _FakePtySession();
                startedPtys.add(spawnedPty);
                return spawnedPty;
              },
            );
            addTearDown(() => supervisor.stop(killPty: true));

            check(await supervisor.start()).isTrue();
            final primaryDeadline = DateTime.now().add(
              const Duration(seconds: 5),
            );
            while (DateTime.now().isBefore(primaryDeadline)) {
              if (relay.registeredSessions.contains(primaryConfig.sessionId) &&
                  relay.headMethods.isNotEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 15));
            }
            check(relay.registeredSessions).contains(primaryConfig.sessionId);
            check(relay.headMethods).isNotEmpty();

            relay.sendSpawn(primaryConfig.sessionId);
            final spawnDeadline = DateTime.now().add(
              const Duration(seconds: 5),
            );
            while (DateTime.now().isBefore(spawnDeadline)) {
              if (relay.registeredSessions.length >= 2) break;
              await Future<void>.delayed(const Duration(milliseconds: 15));
            }

            check(startedConfigs.length).equals(2);
            final childConfig = startedConfigs[1];
            check(
              childConfig.environment,
            ).isNotNull().deepEquals(const <String, String>{});
            check(relay.registeredSessions).contains(childConfig.sessionId);

            for (final spawnedPty in startedPtys) {
              await spawnedPty.finish(0);
            }
            check(
              await supervisor.done.timeout(const Duration(seconds: 3)),
            ).equals(0);
          },
          createFile: (path) {
            relayPaths.add(path);
            final resolved = path == '~/ca.pem' ? caFile.path : path;
            return rootZone.run(() => File(resolved));
          },
        );

        // Primary WS connect + primary HEAD probe + child WS connect >= 3 reads.
        var literalCaReads = 0;
        for (final path in relayPaths) {
          if (path == '~/ca.pem') literalCaReads++;
        }
        check(literalCaReads).isGreaterOrEqual(3);
        if (hostExpandedPath != '~/ca.pem') {
          check(relayPaths).not((it) => it.contains(hostExpandedPath));
        }
      },
    );
  });
}
