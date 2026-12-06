@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:checks/checks.dart';
import 'package:path/path.dart' as p;
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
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

const String _serverEncryptedKeyPem = '''
-----BEGIN ENCRYPTED PRIVATE KEY-----
MIH0MF8GCSqGSIb3DQEFDTBSMDEGCSqGSIb3DQEFDDAkBBDcYK27n+oE2PikSl66
jTVnAgIIADAMBggqhkiG9w0CCQUAMB0GCWCGSAFlAwQBKgQQ96Z7mehwaUJ7iirB
ZkvVdwSBkD90bnnTuAsrwzr+dn91K60JXQfSHmAisU9LRvYyGJmUwlrcphMek4YL
yFWFl0xkaJIsO1Wn21NDNvsvXbp7KAnVkZBJNV/VgJfaXA0FVv8JufDQF1WQ+v2v
EfRm65j4g0jqJjkzmAuHLYK7hF06V07j8+Ry4g1Vvq+LSLLrbCkbLzxgiNX6Ym/g
GK2QQAAQhg==
-----END ENCRYPTED PRIVATE KEY-----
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

const String _encryptedKeyPassword = 'test-key-pass';

Future<
  ({
    String certPath,
    String keyPath,
    String encKeyPath,
    String keyPassPath,
    String wrongPassPath,
    String caPath,
    String otherCaPath,
    String corruptPemPath,
  })
>
_writeTlsFixtures(Directory dir) async {
  final certPath = p.join(dir.path, 'server.pem');
  final keyPath = p.join(dir.path, 'server.key');
  final encKeyPath = p.join(dir.path, 'server-enc.key');
  final keyPassPath = p.join(dir.path, 'key.pass');
  final wrongPassPath = p.join(dir.path, 'wrong.pass');
  final caPath = p.join(dir.path, 'ca.pem');
  final otherCaPath = p.join(dir.path, 'other-ca.pem');
  final corruptPemPath = p.join(dir.path, 'corrupt.pem');

  await [
    File(certPath).writeAsString(_serverCertPem),
    File(keyPath).writeAsString(_serverKeyPem),
    File(encKeyPath).writeAsString(_serverEncryptedKeyPem),
    File(keyPassPath).writeAsString('$_encryptedKeyPassword\n'),
    File(wrongPassPath).writeAsString('wrong-password\n'),
    File(caPath).writeAsString(_caCertPem),
    File(otherCaPath).writeAsString(_otherCaCertPem),
    File(corruptPemPath).writeAsString('not-valid-pem-material'),
  ].wait;

  return (
    certPath: certPath,
    keyPath: keyPath,
    encKeyPath: encKeyPath,
    keyPassPath: keyPassPath,
    wrongPassPath: wrongPassPath,
    caPath: caPath,
    otherCaPath: otherCaPath,
    corruptPemPath: corruptPemPath,
  );
}

void main() {
  group('ServerConfig TLS flags and origin enforcement', () {
    test(
      'parses --tls-* CLI flags and TERMUI_CAST_TLS_* env vars with CLI precedence',
      () {
        final fromEnv = ServerConfig.fromArgs(
          const [],
          environment: const {
            'TERMUI_CAST_TLS_CERT': '/env/cert.pem',
            'TERMUI_CAST_TLS_KEY': '/env/key.pem',
            'TERMUI_CAST_TLS_KEY_PASSWORD_FILE': '/env/pass.txt',
          },
          currentDirectory: Directory.systemTemp,
        )!;
        check(fromEnv.isTlsEnabled).isTrue();
        check(fromEnv.tlsConfig).equals(
          TlsServerConfig(
            certPath: '/env/cert.pem',
            keyPath: '/env/key.pem',
            keyPasswordFilePath: '/env/pass.txt',
          ),
        );

        final overridden = ServerConfig.fromArgs(
          const [
            '--tls-cert=/cli/cert.pem',
            '--tls-key=/cli/key.pem',
            '--tls-key-password-file=/cli/pass.txt',
          ],
          environment: const {
            'TERMUI_CAST_TLS_CERT': '/env/cert.pem',
            'TERMUI_CAST_TLS_KEY': '/env/key.pem',
            'TERMUI_CAST_TLS_KEY_PASSWORD_FILE': '/env/pass.txt',
          },
          currentDirectory: Directory.systemTemp,
        )!;
        check(overridden.tlsConfig).equals(
          TlsServerConfig(
            certPath: '/cli/cert.pem',
            keyPath: '/cli/key.pem',
            keyPasswordFilePath: '/cli/pass.txt',
          ),
        );
      },
    );

    test('rejects unpaired or blank TLS flags and env vars', () {
      check(
        () => ServerConfig.fromArgs(
          const ['--tls-cert=/only/cert.pem'],
          environment: const {},
          currentDirectory: Directory.systemTemp,
        ),
      ).throws<FormatException>();

      check(
        () => ServerConfig.fromArgs(
          const ['--tls-key=/only/key.pem'],
          environment: const {},
          currentDirectory: Directory.systemTemp,
        ),
      ).throws<FormatException>();

      check(
        () => ServerConfig.fromArgs(
          const ['--tls-key-password-file=/only/pass.txt'],
          environment: const {},
          currentDirectory: Directory.systemTemp,
        ),
      ).throws<FormatException>();

      check(
        () => ServerConfig.fromArgs(
          const [],
          environment: const {'TERMUI_CAST_TLS_CERT': '/env/only.pem'},
          currentDirectory: Directory.systemTemp,
        ),
      ).throws<FormatException>();

      check(
        () => ServerConfig.fromArgs(
          const ['--tls-cert=', '--tls-key=/k.pem'],
          environment: const {},
          currentDirectory: Directory.systemTemp,
        ),
      ).throws<FormatException>();

      check(
        () => ServerConfig.fromArgs(
          const [
            '--tls-cert=/c.pem',
            '--tls-key=/k.pem',
            '--tls-key-password-file=  ',
          ],
          environment: const {},
          currentDirectory: Directory.systemTemp,
        ),
      ).throws<FormatException>();
    });

    test(
      'enforces https:// origin scheme on both loopback and non-loopback TLS binds',
      () {
        final loopbackTls = ServerConfig(
          tlsConfig: TlsServerConfig(certPath: '/c.pem', keyPath: '/k.pem'),
          allowedOrigins: const ['http://localhost:3000'],
        );
        check(
          loopbackTls.isOriginAllowed(const [
            'http://localhost:8420',
          ], requestHostHeader: 'localhost:8420'),
        ).isFalse();
        check(
          loopbackTls.isOriginAllowed(const [
            'http://127.0.0.1:8420',
          ], requestHostHeader: '127.0.0.1:8420'),
        ).isFalse();
        check(
          loopbackTls.isOriginAllowed(const [
            'https://localhost:8420',
          ], requestHostHeader: 'localhost:8420'),
        ).isTrue();
        check(
          loopbackTls.isOriginAllowed(const [
            'https://127.0.0.1:8420',
          ], requestHostHeader: '127.0.0.1:8420'),
        ).isTrue();
        // Explicit allowedOrigins override still works when falling through.
        check(
          loopbackTls.isOriginAllowed(const [
            'http://localhost:3000',
          ], requestHostHeader: 'localhost:8420'),
        ).isTrue();

        final lanTls = ServerConfig(
          host: InternetAddress.anyIPv4,
          port: 8420,
          casterToken: 'c-tok',
          clientToken: 'v-tok',
          tlsConfig: TlsServerConfig(certPath: '/c.pem', keyPath: '/k.pem'),
          allowedOrigins: const ['http://override.internal:8420'],
        );
        check(
          lanTls.isOriginAllowed(const [
            'http://cast.lan.example:8420',
          ], requestHostHeader: 'cast.lan.example:8420'),
        ).isFalse();
        check(
          lanTls.isOriginAllowed(const [
            'https://cast.lan.example:8420',
          ], requestHostHeader: 'cast.lan.example:8420'),
        ).isTrue();
        check(
          lanTls.isOriginAllowed(const [
            'http://override.internal:8420',
          ], requestHostHeader: 'cast.lan.example:8420'),
        ).isTrue();
      },
    );
  });

  group('CastServer and runServerCli TLS binding', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('cast_server_tls_test_');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test(
      'binds https:// and wss:// with encrypted key, relays frames, and enforces origin scheme',
      () async {
        final fixtures = await _writeTlsFixtures(tempDir);
        final server = await CastServer.bind(
          ServerConfig(
            port: 0,
            casterToken: 'caster-secret',
            clientToken: 'client-secret',
            revision: 'tls-rev-1',
            tlsConfig: TlsServerConfig(
              certPath: fixtures.certPath,
              keyPath: fixtures.encKeyPath,
              keyPasswordFilePath: fixtures.keyPassPath,
            ),
          ),
        );
        addTearDown(server.close);

        check(server.httpUri.scheme).equals('https');
        check(server.casterUri.scheme).equals('wss');
        check(server.clientUri.scheme).equals('wss');

        final trustedCa = await TlsClientConfig(
          caCertPath: fixtures.caPath,
        ).buildSecurityContext();
        final untrustedCa = await TlsClientConfig(
          caCertPath: fixtures.otherCaPath,
        ).buildSecurityContext();

        // 1. HTTPS /healthz probe succeeds with trusted CA.
        final httpClient = HttpClient(context: trustedCa);
        addTearDown(() => httpClient.close(force: true));
        final healthReq = await httpClient.getUrl(
          server.httpUri.resolve('healthz'),
        );
        final healthResp = await healthReq.close();
        await healthResp.drain<void>();
        check(healthResp.statusCode).equals(HttpStatus.ok);
        check(healthResp.headers.value(castRevisionHeader)).equals('tls-rev-1');

        // 2. HTTP http:// Origin on loopback TLS is rejected with 403 Forbidden.
        final badOriginReq = await httpClient.openUrl(
          'GET',
          server.httpUri.resolve('v1/client'),
        );
        badOriginReq.headers
          ..set(HttpHeaders.connectionHeader, 'Upgrade')
          ..set(HttpHeaders.upgradeHeader, 'websocket')
          ..set('Sec-WebSocket-Version', '13')
          ..set('Sec-WebSocket-Key', 'dGhlIHNhbXBsZSBub25jZQ==')
          ..set('Origin', 'http://127.0.0.1:${server.port}');
        final badOriginResp = await badOriginReq.close();
        await badOriginResp.drain<void>();
        check(badOriginResp.statusCode).equals(HttpStatus.forbidden);

        // 3. Untrusted CA fails TLS handshake.
        await check(
          connectCastWebSocket(server.casterUri, securityContext: untrustedCa),
        ).throws<HandshakeException>();

        // 4. Trusted CA connects caster + client over wss:// and relays frames.
        final casterChannel = await connectCastWebSocket(
          server.casterUri,
          securityContext: trustedCa,
        );
        addTearDown(() => casterChannel.sink.close());
        final clientChannel = await connectCastWebSocket(
          server.clientUri,
          securityContext: trustedCa,
        );
        addTearDown(() => clientChannel.sink.close());

        final casterInbox = StreamIterator(casterChannel.stream);
        final clientInbox = StreamIterator(clientChannel.stream);
        addTearDown(casterInbox.cancel);
        addTearDown(clientInbox.cancel);

        casterChannel.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: 'caster-secret'),
          ),
        );
        check(await casterInbox.moveNext()).isTrue();
        check(
          BufferFrameCodec.decode(casterInbox.current),
        ).isA<AuthAcceptedFrame>();

        clientChannel.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: 'client-secret'),
          ),
        );
        check(await clientInbox.moveNext()).isTrue();
        check(
          BufferFrameCodec.decode(clientInbox.current),
        ).isA<AuthAcceptedFrame>();
      },
    );

    test(
      'runServerCli suppresses plaintext warning on non-loopback TLS, prints HTTPS/WSS, and exits 78 on bad PEM',
      () async {
        final fixtures = await _writeTlsFixtures(tempDir);

        // 1. Corrupt PEM -> exit 78 without leaking key/socket.
        final badErr = StringBuffer();
        final badExit = await runServerCli(
          [
            '--host=127.0.0.1',
            '--port=0',
            '--tls-cert=${fixtures.corruptPemPath}',
            '--tls-key=${fixtures.keyPath}',
          ],
          err: badErr,
          environment: const {},
          currentDirectory: tempDir,
        );
        check(badExit).equals(78);
        check(badErr.toString()).contains('Error:');

        // 2. Missing cert file -> exit 78.
        final missingErr = StringBuffer();
        final missingExit = await runServerCli(
          [
            '--port=0',
            '--tls-cert=${p.join(tempDir.path, 'does-not-exist.pem')}',
            '--tls-key=${fixtures.keyPath}',
          ],
          err: missingErr,
          environment: const {},
          currentDirectory: tempDir,
        );
        check(missingExit).equals(78);

        // 3. Wrong key password -> exit 78.
        final wrongPassErr = StringBuffer();
        final wrongPassExit = await runServerCli(
          [
            '--port=0',
            '--tls-cert=${fixtures.certPath}',
            '--tls-key=${fixtures.encKeyPath}',
            '--tls-key-password-file=${fixtures.wrongPassPath}',
          ],
          err: wrongPassErr,
          environment: const {},
          currentDirectory: tempDir,
        );
        check(wrongPassExit).equals(78);

        // 4. Valid non-loopback TLS bind prints HTTPS/WSS and suppresses plaintext ws:// warning.
        final shutdown = StreamController<void>();
        final outReady = Completer<void>();
        final outBuf = StringBuffer();
        final errBuf = StringBuffer();
        final cliFuture = runServerCli(
          [
            '--host=0.0.0.0',
            '--port=0',
            '--caster-token=c-tok',
            '--client-token=v-tok',
            '--tls-cert=${fixtures.certPath}',
            '--tls-key=${fixtures.keyPath}',
            '--no-web',
          ],
          out: _CallbackSink(
            outBuf,
            onWrite: () {
              if (!outReady.isCompleted && outBuf.toString().contains('WSS:')) {
                outReady.complete();
              }
            },
          ),
          err: errBuf,
          shutdownSignal: shutdown.stream,
          environment: const {},
          currentDirectory: tempDir,
        );
        await outReady.future.timeout(const Duration(seconds: 3));
        shutdown.add(null);
        await shutdown.close();
        check(await cliFuture).equals(0);
        check(outBuf.toString()).contains('HTTPS: https://127.0.0.1:');
        check(outBuf.toString()).contains('WSS:   wss://127.0.0.1:');
        check(errBuf.toString()).not((it) => it.contains('plaintext ws://'));
      },
    );
  });
}

final class _CallbackSink implements StringSink {
  final StringBuffer _buffer;
  final void Function() onWrite;

  _CallbackSink(this._buffer, {required this.onWrite});

  @override
  void write(Object? object) {
    _buffer.write(object);
    onWrite();
  }

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {
    _buffer.writeAll(objects, separator);
    onWrite();
  }

  @override
  void writeCharCode(int charCode) {
    _buffer.writeCharCode(charCode);
    onWrite();
  }

  @override
  void writeln([Object? object = '']) {
    _buffer.writeln(object);
    onWrite();
  }
}
