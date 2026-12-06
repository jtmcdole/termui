@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:termui_cast_client_core/src/transport/ws_connector_stub.dart'
    as stub_connector;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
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

void main() {
  group('WsClientTransport tlsCaPath configuration', () {
    test('normalizes tlsCaPath and rejects non-wss URIs when non-empty', () {
      final trimmed = WsClientTransport(
        serverUri: Uri.parse('wss://127.0.0.1:8443/v1/client'),
        tlsCaPath: '  /certs/ca.pem  ',
      );
      check(trimmed.tlsCaPath).equals('/certs/ca.pem');

      final blankOnWss = WsClientTransport(
        serverUri: Uri.parse('wss://127.0.0.1:8443/v1/client'),
        tlsCaPath: '   \t ',
      );
      check(blankOnWss.tlsCaPath).isNull();

      final blankOnWs = WsClientTransport(
        serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
        tlsCaPath: '   ',
      );
      check(blankOnWs.tlsCaPath).isNull();

      check(
        () => WsClientTransport(
          serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
          tlsCaPath: '/certs/ca.pem',
        ),
      ).throws<FormatException>();
    });

    test(
      'copyWithEndpoint enforces replaceTlsCaPath, drops tlsCaPath on ws://, and replaces/clears when requested',
      () {
        final initial = WsClientTransport(
          serverUri: Uri.parse('wss://relay-a.local:8443/v1/client'),
          token: 't1',
          tlsCaPath: '/certs/ca-a.pem',
        );

        // Passing non-null tlsCaPath without replaceTlsCaPath: true throws ArgumentError.
        check(
          () => initial.copyWithEndpoint((
            serverUri: Uri.parse('wss://relay-a.local:8443/v1/client'),
            token: 't2',
          ), tlsCaPath: '/certs/ca-b.pem'),
        ).throws<ArgumentError>();

        // Inherited across wss:// endpoints when replaceTlsCaPath is false.
        final otherWss = initial.copyWithEndpoint((
          serverUri: Uri.parse('wss://relay-b.local:9443/v2/client'),
          token: 't2',
        ));
        check(otherWss.tlsCaPath).equals('/certs/ca-a.pem');

        // Dropped to null when switching to ws:// with replaceTlsCaPath: false.
        final switchedToWs = initial.copyWithEndpoint((
          serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
          token: 't3',
        ));
        check(switchedToWs.tlsCaPath).isNull();

        // Replaced and trimmed when replaceTlsCaPath: true on wss://.
        final replaced = switchedToWs.copyWithEndpoint(
          (
            serverUri: Uri.parse('wss://relay-a.local:8443/v1/client'),
            token: 't4',
          ),
          tlsCaPath: '  /certs/ca-b.pem  ',
          replaceTlsCaPath: true,
        );
        check(replaced.tlsCaPath).equals('/certs/ca-b.pem');

        // Cleared when replaceTlsCaPath: true and tlsCaPath is null or blank.
        final clearedNull = replaced.copyWithEndpoint(
          (
            serverUri: Uri.parse('wss://relay-a.local:8443/v1/client'),
            token: 't5',
          ),
          tlsCaPath: null,
          replaceTlsCaPath: true,
        );
        check(clearedNull.tlsCaPath).isNull();

        final clearedBlank = replaced.copyWithEndpoint(
          (
            serverUri: Uri.parse('wss://relay-a.local:8443/v1/client'),
            token: 't6',
          ),
          tlsCaPath: '   ',
          replaceTlsCaPath: true,
        );
        check(clearedBlank.tlsCaPath).isNull();

        // Rejects non-empty tlsCaPath when replaceTlsCaPath: true targets ws://.
        check(
          () => initial.copyWithEndpoint(
            (
              serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
              token: 't7',
            ),
            tlsCaPath: '/certs/ca-b.pem',
            replaceTlsCaPath: true,
          ),
        ).throws<FormatException>();
      },
    );

    test(
      'web stub connector throws UnsupportedError for non-empty tlsCaPath',
      () async {
        await check(
          stub_connector.openPlatformClientWebSocket(
            Uri.parse('wss://127.0.0.1:8443/v1/client'),
            tlsCaPath: '/certs/ca.pem',
          ),
        ).throws<UnsupportedError>();
      },
    );
  });

  group('Private-CA TLS WebSocket and CastClientRepository.reconnect', () {
    late Directory tempDir;
    late File caFile;
    late File otherCaFile;
    late File certFile;
    late File keyFile;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('termui_client_tls_');
      caFile = File.fromUri(tempDir.uri.resolve('ca.pem'));
      otherCaFile = File.fromUri(tempDir.uri.resolve('other-ca.pem'));
      certFile = File.fromUri(tempDir.uri.resolve('server.pem'));
      keyFile = File.fromUri(tempDir.uri.resolve('server.key'));
      await [
        caFile.writeAsString(_caCertPem),
        otherCaFile.writeAsString(_otherCaCertPem),
        certFile.writeAsString(_serverCertPem),
        keyFile.writeAsString(_serverKeyPem),
      ].wait;
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test(
      'connects to private-CA wss:// relay without HttpOverrides and fails on untrusted CA',
      () async {
        final serverCtx = await TlsServerConfig(
          certPath: certFile.path,
          keyPath: keyFile.path,
        ).buildSecurityContext();
        final server = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          serverCtx,
        );
        addTearDown(() => server.close(force: true));
        _serveCastAuthRelay(server, expectedViewerToken: 'viewer-secret');

        final wssUri = Uri.parse('wss://127.0.0.1:${server.port}/v1/client');

        // 1. Default system trust fails handshake without HttpOverrides.
        final noCaTransport = WsClientTransport(
          serverUri: wssUri,
          token: 'viewer-secret',
        );
        addTearDown(noCaTransport.close);
        await check(noCaTransport.connect()).throws<HandshakeException>();

        // 2. Untrusted CA fails handshake.
        final untrustedTransport = WsClientTransport(
          serverUri: wssUri,
          token: 'viewer-secret',
          tlsCaPath: otherCaFile.path,
        );
        addTearDown(untrustedTransport.close);
        await check(untrustedTransport.connect()).throws<HandshakeException>();

        // 3. Trusted private CA succeeds without HttpOverrides.
        final trustedTransport = WsClientTransport(
          serverUri: wssUri,
          token: 'viewer-secret',
          tlsCaPath: '  ${caFile.path}  ',
        );
        final repository = CastClientRepository(
          transport: trustedTransport,
          enableReconnect: false,
        );
        addTearDown(repository.dispose);

        final received = <CastMessage>[];
        clientMessageReceivedEvent.addListener(repository.bus, received.add);
        await repository.connect(retryOnFailure: false);
        await _waitFor(() => received.any((m) => m is AuthAcceptedFrame));
        check(repository.transport.isConnected).isTrue();
      },
    );

    test(
      'CastClientRepository.reconnect installs, inherits, drops on ws://, and clears tlsCaPath',
      () async {
        final serverCtx = await TlsServerConfig(
          certPath: certFile.path,
          keyPath: keyFile.path,
        ).buildSecurityContext();
        final wssServer = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          serverCtx,
        );
        addTearDown(() => wssServer.close(force: true));
        _serveCastAuthRelay(wssServer, expectedViewerToken: 'viewer-secret');

        final wsServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => wsServer.close(force: true));
        _serveCastAuthRelay(wsServer, expectedViewerToken: 'viewer-secret');

        final wssUri = Uri.parse('wss://127.0.0.1:${wssServer.port}/v1/client');
        final wsUri = Uri.parse('ws://127.0.0.1:${wsServer.port}/v1/client');

        final repository = CastClientRepository(
          transport: WsClientTransport(
            serverUri: wsUri,
            token: 'viewer-secret',
          ),
          enableReconnect: false,
        );
        addTearDown(repository.dispose);

        final received = <CastMessage>[];
        clientMessageReceivedEvent.addListener(repository.bus, received.add);

        // 1. Passing tlsCaPath without replaceTlsCaPath: true rejects early.
        await check(
          repository.reconnect(
            (serverUri: wssUri, token: 'viewer-secret'),
            retryOnFailure: false,
            tlsCaPath: caFile.path,
          ),
        ).throws<ArgumentError>();

        // 2. Install private CA when switching from ws:// to wss://.
        await repository.reconnect(
          (serverUri: wssUri, token: 'viewer-secret'),
          retryOnFailure: false,
          tlsCaPath: caFile.path,
          replaceTlsCaPath: true,
        );
        await _waitFor(() => received.any((m) => m is AuthAcceptedFrame));
        check(repository.transport.tlsCaPath).equals(caFile.path);
        check(repository.transport.isConnected).isTrue();

        // 3. Reject ws:// with explicit tlsCaPath without tearing down active transport.
        await check(
          repository.reconnect(
            (serverUri: wsUri, token: 'viewer-secret'),
            retryOnFailure: false,
            tlsCaPath: caFile.path,
            replaceTlsCaPath: true,
          ),
        ).throws<FormatException>();
        check(repository.transport.isConnected).isTrue();
        check(repository.transport.tlsCaPath).equals(caFile.path);

        // 4. Reconnect to wss:// with replaceTlsCaPath: false inherits tlsCaPath.
        received.clear();
        await repository.reconnect((
          serverUri: wssUri,
          token: 'viewer-secret',
        ), retryOnFailure: false);
        await _waitFor(() => received.any((m) => m is AuthAcceptedFrame));
        check(repository.transport.tlsCaPath).equals(caFile.path);

        // 5. Reconnect to ws:// with replaceTlsCaPath: false drops inherited tlsCaPath.
        received.clear();
        await repository.reconnect((
          serverUri: wsUri,
          token: 'viewer-secret',
        ), retryOnFailure: false);
        await _waitFor(() => received.any((m) => m is AuthAcceptedFrame));
        check(repository.transport.tlsCaPath).isNull();

        // 6. Install CA again, then clear it -> wss:// fails TLS handshake.
        received.clear();
        await repository.reconnect(
          (serverUri: wssUri, token: 'viewer-secret'),
          retryOnFailure: false,
          tlsCaPath: caFile.path,
          replaceTlsCaPath: true,
        );
        await _waitFor(() => received.any((m) => m is AuthAcceptedFrame));

        await check(
          repository.reconnect(
            (serverUri: wssUri, token: 'viewer-secret'),
            retryOnFailure: false,
            tlsCaPath: null,
            replaceTlsCaPath: true,
          ),
        ).throws<HandshakeException>();
        check(repository.transport.tlsCaPath).isNull();
      },
    );
  });
}

void _serveCastAuthRelay(
  HttpServer server, {
  required String expectedViewerToken,
}) {
  server.listen((req) async {
    final (:channel, :closeWithCode) = await upgradeCastWebSocket(req);
    late final StreamSubscription<Uint8List> sub;
    sub = channel.stream.listen((raw) async {
      final msg = BufferFrameCodec.decode(raw);
      if (msg is AuthFrame) {
        if (msg.token != expectedViewerToken) {
          channel.sink.add(
            BufferFrameCodec.encode(
              const ErrorFrame(
                code: 'auth_failed',
                message: 'Invalid viewer token',
              ),
            ),
          );
          await sub.cancel();
          await closeWithCode(4003, 'auth_failed');
          return;
        }
        channel.sink.add(
          BufferFrameCodec.encode(const AuthAcceptedFrame(role: .client)),
        );
      }
    });
  });
}

Future<void> _waitFor(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 4),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}
