@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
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

void main() {
  group('TlsServerConfig and TlsClientConfig validation', () {
    test('rejects empty or whitespace-only paths', () {
      check(
        () => TlsServerConfig(certPath: '', keyPath: '/tmp/key.pem'),
      ).throws<ArgumentError>();
      check(
        () => TlsServerConfig(certPath: '   ', keyPath: '/tmp/key.pem'),
      ).throws<ArgumentError>();
      check(
        () => TlsServerConfig(certPath: '/tmp/cert.pem', keyPath: ''),
      ).throws<ArgumentError>();
      check(
        () => TlsServerConfig(
          certPath: '/tmp/cert.pem',
          keyPath: '/tmp/key.pem',
          keyPasswordFilePath: '  ',
        ),
      ).throws<ArgumentError>();
      check(() => TlsClientConfig(caCertPath: '')).throws<ArgumentError>();
      check(() => TlsClientConfig(caCertPath: '  \t ')).throws<ArgumentError>();
    });

    test('supports trimming, equality, hashCode, and safe toString', () {
      final serverA = TlsServerConfig(
        certPath: ' /certs/srv.pem ',
        keyPath: ' /certs/srv.key ',
        keyPasswordFilePath: ' /certs/pass.txt ',
      );
      final serverB = TlsServerConfig(
        certPath: '/certs/srv.pem',
        keyPath: '/certs/srv.key',
        keyPasswordFilePath: '/certs/pass.txt',
      );
      final serverC = TlsServerConfig(
        certPath: '/certs/srv.pem',
        keyPath: '/certs/srv.key',
      );
      check(serverA).equals(serverB);
      check(serverA.hashCode).equals(serverB.hashCode);
      check(serverA).not((it) => it.equals(serverC));
      check(serverA.toString()).contains('/certs/srv.pem');

      final clientA = TlsClientConfig(caCertPath: ' /certs/ca.pem ');
      final clientB = TlsClientConfig(caCertPath: '/certs/ca.pem');
      final clientC = TlsClientConfig(
        caCertPath: '/certs/ca.pem',
        includeSystemRoots: true,
      );
      check(clientA.includeSystemRoots).isFalse();
      check(clientA).equals(clientB);
      check(clientA.hashCode).equals(clientB.hashCode);
      check(clientA).not((it) => it.equals(clientC));
      check(clientA.toString()).contains('/certs/ca.pem');
    });
  });

  group('Async PEM loading via FileBytesReader and home expansion', () {
    test(
      'expands leading ~/ paths and loads cert, encrypted key, and CA bytes asynchronously',
      () async {
        final requestedPaths = <String>[];
        final files = <String, Uint8List>{
          '/home/alice/.config/cast/server.pem': Uint8List.fromList(
            utf8.encode(_serverCertPem),
          ),
          '/home/alice/.config/cast/server.key': Uint8List.fromList(
            utf8.encode(_serverEncryptedKeyPem),
          ),
          '/home/alice/.config/cast/key.pass': Uint8List.fromList(
            utf8.encode('$_encryptedKeyPassword\r\n'),
          ),
          '/home/alice/.config/cast/ca.pem': Uint8List.fromList(
            utf8.encode(_caCertPem),
          ),
        };

        Future<Uint8List> fakeReader(String path) async {
          requestedPaths.add(path);
          final bytes = files[path];
          if (bytes == null) {
            throw FileSystemException('No such file', path);
          }
          return bytes;
        }

        final serverConfig = TlsServerConfig(
          certPath: '~/.config/cast/server.pem',
          keyPath: '~/.config/cast/server.key',
          keyPasswordFilePath: '~/.config/cast/key.pass',
        );
        final serverCtx = await serverConfig.buildSecurityContext(
          readFileBytes: fakeReader,
          environment: const <String, String>{'HOME': '/home/alice'},
          operatingSystem: 'linux',
        );
        check(serverCtx).isA<SecurityContext>();

        final clientConfig = TlsClientConfig(
          caCertPath: '~/.config/cast/ca.pem',
        );
        final clientCtx = await clientConfig.buildSecurityContext(
          readFileBytes: fakeReader,
          environment: const <String, String>{'HOME': '/home/alice'},
          operatingSystem: 'linux',
        );
        check(clientCtx).isA<SecurityContext>();

        check(requestedPaths).deepEquals(<String>[
          '/home/alice/.config/cast/server.pem',
          '/home/alice/.config/cast/server.key',
          '/home/alice/.config/cast/key.pass',
          '/home/alice/.config/cast/ca.pem',
        ]);
      },
    );

    test(
      'reports clear errors on missing, empty, invalid UTF-8, or corrupt PEM files without leaking key material',
      () async {
        const secretKeySnippet = '0gDHSKubFlmazUuC';
        final files = <String, Uint8List>{
          '/tls/cert.pem': Uint8List.fromList(utf8.encode(_serverCertPem)),
          '/tls/empty.pem': Uint8List(0),
          '/tls/bad.pem': Uint8List.fromList(
            utf8.encode('not-a-valid-pem-$secretKeySnippet'),
          ),
          '/tls/enc.key': Uint8List.fromList(
            utf8.encode(_serverEncryptedKeyPem),
          ),
          '/tls/wrong.pass': Uint8List.fromList(utf8.encode('wrong-secret\n')),
          '/tls/blank.pass': Uint8List.fromList(utf8.encode('\r\n')),
          '/tls/bad-utf8.pass': Uint8List.fromList(<int>[0xff, 0xfe, 0xfd]),
        };

        Future<Uint8List> fakeReader(String path) async {
          final bytes = files[path];
          if (bytes == null) {
            throw FileSystemException('No such file', path);
          }
          return bytes;
        }

        // Missing file surfaces FileSystemException with clear role label.
        await check(
          TlsServerConfig(
            certPath: '/tls/missing.pem',
            keyPath: '/tls/enc.key',
          ).buildSecurityContext(readFileBytes: fakeReader),
        ).throws<FileSystemException>();

        // Empty file surfaces FormatException.
        await check(
          TlsClientConfig(
            caCertPath: '/tls/empty.pem',
          ).buildSecurityContext(readFileBytes: fakeReader),
        ).throws<FormatException>();

        // Blank password file surfaces FormatException without leaking content.
        await check(
          TlsServerConfig(
            certPath: '/tls/cert.pem',
            keyPath: '/tls/enc.key',
            keyPasswordFilePath: '/tls/blank.pass',
          ).buildSecurityContext(readFileBytes: fakeReader),
        ).throws<FormatException>();

        // Invalid UTF-8 password file surfaces FormatException.
        await check(
          TlsServerConfig(
            certPath: '/tls/cert.pem',
            keyPath: '/tls/enc.key',
            keyPasswordFilePath: '/tls/bad-utf8.pass',
          ).buildSecurityContext(readFileBytes: fakeReader),
        ).throws<FormatException>();

        // Invalid cert PEM surfaces TlsException without leaking bytes.
        try {
          await TlsServerConfig(
            certPath: '/tls/bad.pem',
            keyPath: '/tls/enc.key',
            keyPasswordFilePath: '/tls/wrong.pass',
          ).buildSecurityContext(readFileBytes: fakeReader);
          fail('Expected TlsException for invalid cert PEM');
        } on TlsException catch (e) {
          check(e.message).contains('/tls/bad.pem');
          check(e.message).not((it) => it.contains(secretKeySnippet));
        }

        // Invalid key PEM / wrong password surfaces TlsException without leaking key or password.
        try {
          await TlsServerConfig(
            certPath: '/tls/cert.pem',
            keyPath: '/tls/bad.pem',
          ).buildSecurityContext(readFileBytes: fakeReader);
          fail('Expected TlsException for invalid key PEM');
        } on TlsException catch (e) {
          check(e.message).contains('/tls/bad.pem');
          check(e.message).not((it) => it.contains(secretKeySnippet));
        }

        try {
          await TlsServerConfig(
            certPath: '/tls/cert.pem',
            keyPath: '/tls/enc.key',
            keyPasswordFilePath: '/tls/wrong.pass',
          ).buildSecurityContext(readFileBytes: fakeReader);
          fail('Expected TlsException for wrong key password');
        } on TlsException catch (e) {
          check(e.message).contains('/tls/enc.key');
          check(e.message).not((it) => it.contains('wrong-secret'));
        }

        // Invalid CA PEM surfaces TlsException.
        await check(
          TlsClientConfig(
            caCertPath: '/tls/bad.pem',
          ).buildSecurityContext(readFileBytes: fakeReader),
        ).throws<TlsException>();
      },
    );
  });

  group('End-to-end TLS WebSocket with connectCastWebSocket', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('termui_tls_test_');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test(
      'connects over wss:// with trusted CA and rejects untrusted or default system CA',
      () async {
        final certFile = File.fromUri(tempDir.uri.resolve('server.pem'));
        final keyFile = File.fromUri(tempDir.uri.resolve('server.key'));
        final encKeyFile = File.fromUri(tempDir.uri.resolve('server-enc.key'));
        final passFile = File.fromUri(tempDir.uri.resolve('key.pass'));
        final caFile = File.fromUri(tempDir.uri.resolve('ca.pem'));
        final otherCaFile = File.fromUri(tempDir.uri.resolve('other-ca.pem'));

        await [
          certFile.writeAsString(_serverCertPem),
          keyFile.writeAsString(_serverKeyPem),
          encKeyFile.writeAsString(_serverEncryptedKeyPem),
          passFile.writeAsString('$_encryptedKeyPassword\n'),
          caFile.writeAsString(_caCertPem),
          otherCaFile.writeAsString(_otherCaCertPem),
        ].wait;

        // Build server SecurityContext from real files on disk (encrypted key).
        final serverContext = await TlsServerConfig(
          certPath: certFile.path,
          keyPath: encKeyFile.path,
          keyPasswordFilePath: passFile.path,
        ).buildSecurityContext();

        final server = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          serverContext,
        );
        addTearDown(() => server.close(force: true));

        server.listen((req) async {
          final (:channel, closeWithCode: _) = await upgradeCastWebSocket(req);
          channel.stream.listen(channel.sink.add, onError: (Object _) {});
        });

        final wssUri = Uri.parse('wss://127.0.0.1:${server.port}/v1/caster');

        // 1. Default client context (no custom CA) fails TLS handshake.
        await check(connectCastWebSocket(wssUri)).throws<HandshakeException>();

        // 2. Untrusted CA context fails TLS handshake.
        final untrustedContext = await TlsClientConfig(
          caCertPath: otherCaFile.path,
        ).buildSecurityContext();
        await check(
          connectCastWebSocket(wssUri, securityContext: untrustedContext),
        ).throws<HandshakeException>();

        // 3. Trusted custom CA context connects and round-trips binary frames.
        final trustedContext = await TlsClientConfig(
          caCertPath: caFile.path,
        ).buildSecurityContext();
        final channel = await connectCastWebSocket(
          wssUri,
          securityContext: trustedContext,
        );
        addTearDown(() => channel.sink.close());

        final payload = BufferFrameCodec.encode(
          const AuthFrame(role: .caster, token: 'tls-ok'),
        );
        channel.sink.add(payload);
        final echoed = await channel.stream.first.timeout(
          const Duration(seconds: 3),
        );
        check(BufferFrameCodec.decode(echoed)).isA<AuthFrame>();

        // 4. Unencrypted server key file also loads cleanly.
        final unencryptedContext = await TlsServerConfig(
          certPath: certFile.path,
          keyPath: keyFile.path,
        ).buildSecurityContext();
        check(unencryptedContext).isA<SecurityContext>();
      },
    );

    test(
      'rejects non-null securityContext when URI scheme is not wss://',
      () async {
        final context = SecurityContext();
        await check(
          connectCastWebSocket(
            Uri.parse('ws://127.0.0.1:1/v1/caster'),
            securityContext: context,
          ),
        ).throws<FormatException>(
          (e) => e
              .has((it) => it.message, 'message')
              .equals(
                'Custom TLS securityContext requires a wss:// server URI.',
              ),
        );
      },
    );
  });
}
