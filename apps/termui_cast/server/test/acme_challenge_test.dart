@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:path/path.dart' as p;
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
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

Future<({int statusCode, Map<String, String> headers, String body})>
_sendRawHttpRequest({
  required String host,
  required int port,
  required String method,
  required String rawPath,
  Map<String, String> extraHeaders = const {},
}) async {
  final socket = await Socket.connect(host, port);
  try {
    final buf = StringBuffer()
      ..write('$method $rawPath HTTP/1.1\r\n')
      ..write('Host: $host:$port\r\n')
      ..write('Connection: close\r\n');
    for (final entry in extraHeaders.entries) {
      buf.write('${entry.key}: ${entry.value}\r\n');
    }
    buf.write('\r\n');
    socket.write(buf.toString());
    await socket.flush();

    final rawBytes = await socket.fold<List<int>>(
      <int>[],
      (acc, chunk) => acc..addAll(chunk),
    );
    final rawText = utf8.decode(rawBytes, allowMalformed: true);
    final splitIndex = rawText.indexOf('\r\n\r\n');
    final head = splitIndex == -1 ? rawText : rawText.substring(0, splitIndex);
    final body = splitIndex == -1 ? '' : rawText.substring(splitIndex + 4);
    final lines = head.split('\r\n');
    final statusParts = lines.first.split(' ');
    final statusCode = int.parse(statusParts[1]);
    final headers = <String, String>{};
    for (var i = 1; i < lines.length; i++) {
      final colon = lines[i].indexOf(':');
      if (colon <= 0) continue;
      final name = lines[i].substring(0, colon).trim().toLowerCase();
      final value = lines[i].substring(colon + 1).trim();
      headers[name] = value;
    }
    return (statusCode: statusCode, headers: headers, body: body);
  } finally {
    await socket.close();
  }
}

void main() {
  group('ServerConfig ACME HTTP-01 flags and validation', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('acme_config_test_');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test(
      'parses --acme-webroot and --http-challenge-port from CLI and env with CLI precedence and ~/ expansion',
      () async {
        final envWebroot = Directory(p.join(tempDir.path, 'env-acme'));
        final cliWebroot = Directory(p.join(tempDir.path, 'cli-acme'));
        await [envWebroot.create(), cliWebroot.create()].wait;

        final fromEnv = ServerConfig.fromArgs(
          const [],
          environment: {
            'HOME': tempDir.path,
            'TERMUI_CAST_ACME_WEBROOT': '~/env-acme',
            'TERMUI_CAST_HTTP_CHALLENGE_PORT': '8080',
          },
          currentDirectory: tempDir,
        )!;
        check(fromEnv.acmeWebroot).equals(envWebroot.path);
        check(fromEnv.httpChallengePort).equals(8080);

        final overridden = ServerConfig.fromArgs(
          ['--acme-webroot=~/cli-acme', '--http-challenge-port=8081'],
          environment: {
            'HOME': tempDir.path,
            'TERMUI_CAST_ACME_WEBROOT': '~/env-acme',
            'TERMUI_CAST_HTTP_CHALLENGE_PORT': '8080',
          },
          currentDirectory: tempDir,
        )!;
        check(overridden.acmeWebroot).equals(cliWebroot.path);
        check(overridden.httpChallengePort).equals(8081);

        // Ephemeral port 0 is allowed for both --port and --http-challenge-port.
        final bothEphemeral = ServerConfig.fromArgs(
          [
            '--port=0',
            '--acme-webroot=${cliWebroot.path}',
            '--http-challenge-port=0',
          ],
          environment: const {},
          currentDirectory: tempDir,
        )!;
        check(bothEphemeral.port).equals(0);
        check(bothEphemeral.httpChallengePort).equals(0);

        // Empty environment must NEVER fall back to host Platform.environment['HOME'].
        check(
              () => ServerConfig.fromArgs(
                const ['--acme-webroot=~/'],
                environment: const {},
                currentDirectory: tempDir,
              ),
            )
            .throws<FormatException>()
            .has((e) => e.message, 'message')
            .contains('~/');

        check(
              () => ServerConfig(
                acmeWebroot: '~/missing-acme',
                environment: const {},
              ),
            )
            .throws<FormatException>()
            .has((e) => e.message, 'message')
            .contains('~/missing-acme');

        // runServerCli honors injected HOME for --acme-webroot=~/... and rejects missing HOME.
        final shutdown = StreamController<void>();
        final ready = Completer<void>();
        final outBuf = StringBuffer();
        final cliFuture = runServerCli(
          const ['--port=0', '--acme-webroot=~/env-acme', '--no-web'],
          out: _CallbackSink(
            outBuf,
            onWrite: () {
              if (!ready.isCompleted &&
                  outBuf.toString().contains('Listening on')) {
                ready.complete();
              }
            },
          ),
          err: StringBuffer(),
          shutdownSignal: shutdown.stream,
          environment: {'HOME': tempDir.path},
          currentDirectory: tempDir,
        );
        await ready.future.timeout(const Duration(seconds: 3));
        shutdown.add(null);
        await shutdown.close();
        check(await cliFuture).equals(0);

        final noHomeErr = StringBuffer();
        final noHomeExit = await runServerCli(
          const ['--port=0', '--acme-webroot=~/', '--no-web'],
          err: noHomeErr,
          environment: const {},
          currentDirectory: tempDir,
        );
        check(noHomeExit).equals(64);
        check(noHomeErr.toString()).contains('~/');
      },
    );

    test(
      'rejects invalid ACME webroot and httpChallengePort combinations',
      () async {
        final webroot = Directory(p.join(tempDir.path, 'acme'));
        await webroot.create();
        final regularFile = File(p.join(tempDir.path, 'not-a-dir'));
        await regularFile.writeAsString('file');

        // --http-challenge-port without --acme-webroot
        check(
          () => ServerConfig.fromArgs(
            const ['--http-challenge-port=8080'],
            environment: const {},
            currentDirectory: tempDir,
          ),
        ).throws<FormatException>();

        // Port collision when both are non-zero
        check(
              () => ServerConfig.fromArgs(
                [
                  '--port=8420',
                  '--acme-webroot=${webroot.path}',
                  '--http-challenge-port=8420',
                ],
                environment: const {},
                currentDirectory: tempDir,
              ),
            )
            .throws<FormatException>()
            .has((e) => e.message, 'message')
            .contains('--http-challenge-port cannot match --port');

        // Missing webroot directory
        check(
          () => ServerConfig.fromArgs(
            ['--acme-webroot=${p.join(tempDir.path, 'missing')}'],
            environment: const {},
            currentDirectory: tempDir,
          ),
        ).throws<FormatException>();

        // Regular file instead of directory
        check(
          () => ServerConfig.fromArgs(
            ['--acme-webroot=${regularFile.path}'],
            environment: const {},
            currentDirectory: tempDir,
          ),
        ).throws<FormatException>();

        // Empty CLI option values
        check(
          () => ServerConfig.fromArgs(
            const ['--acme-webroot='],
            environment: const {},
            currentDirectory: tempDir,
          ),
        ).throws<FormatException>();
        check(
          () => ServerConfig.fromArgs(
            ['--acme-webroot=${webroot.path}', '--http-challenge-port='],
            environment: const {},
            currentDirectory: tempDir,
          ),
        ).throws<FormatException>();

        // Out-of-range and non-integer ports
        for (final badPort in const ['-1', '65536', 'abc']) {
          check(
            () => ServerConfig.fromArgs(
              [
                '--acme-webroot=${webroot.path}',
                '--http-challenge-port=$badPort',
              ],
              environment: const {},
              currentDirectory: tempDir,
            ),
          ).throws<FormatException>();
        }

        // Direct ServerConfig constructor validation
        check(
          () => ServerConfig(httpChallengePort: 80),
        ).throws<FormatException>();
        check(
          () => ServerConfig(
            port: 9000,
            acmeWebroot: webroot.path,
            httpChallengePort: 9000,
          ),
        ).throws<FormatException>();
      },
    );
  });

  group('AcmeChallengeHandler and CastServer HTTP-01 serving', () {
    late Directory tempDir;
    late Directory acmeWebroot;
    late Directory challengeDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('acme_handler_test_');
      acmeWebroot = Directory(p.join(tempDir.path, 'acme-webroot'));
      challengeDir = Directory(
        p.join(acmeWebroot.path, '.well-known', 'acme-challenge'),
      );
      await acmeWebroot.create();
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test(
      'serves valid GET and HEAD tokens with strict headers on main listener (including --base-path and --no-web) and dedicated --http-challenge-port',
      () async {
        await challengeDir.create(recursive: true);
        const token = 'AbCdEf0123456789_-token';
        const keyAuth = '$token.thumbprint-value';
        await File(p.join(challengeDir.path, token)).writeAsString(keyAuth);

        // Max boundary: 4096 bytes succeeds, 4097 bytes returns 404.
        const exactMaxToken = 'exact_max_4096';
        await File(
          p.join(challengeDir.path, exactMaxToken),
        ).writeAsBytes(List<int>.filled(4096, 0x61));
        const oversizedToken = 'too_big_4097';
        await File(
          p.join(challengeDir.path, oversizedToken),
        ).writeAsBytes(List<int>.filled(4097, 0x61));

        final webDir = Directory(p.join(tempDir.path, 'web'));
        await webDir.create();
        await File(
          p.join(webDir.path, 'index.html'),
        ).writeAsString('<html>SPA</html>');

        final server = await CastServer.bind(
          ServerConfig(
            port: 0,
            webRoot: webDir.path,
            basePath: '/term',
            acmeWebroot: acmeWebroot.path,
            httpChallengePort: 0,
          ),
        );
        addTearDown(server.close);

        check(server.httpChallengePort).isNotNull().isGreaterThan(0);
        check(server.httpChallengeUri).equals(
          Uri.parse(
            'http://127.0.0.1:${server.httpChallengePort}/.well-known/acme-challenge/',
          ),
        );

        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        for (final targetPort in [server.port, server.httpChallengePort!]) {
          // GET valid token at root even though --base-path is /term.
          final getReq = await client.getUrl(
            Uri.parse(
              'http://127.0.0.1:$targetPort/.well-known/acme-challenge/$token',
            ),
          );
          final getResp = await getReq.close();
          final getBody = await utf8.decodeStream(getResp);
          check(getResp.statusCode).equals(HttpStatus.ok);
          check(
            getResp.headers.contentType?.toString(),
          ).equals('text/plain; charset=utf-8');
          check(
            getResp.headers.value(HttpHeaders.cacheControlHeader),
          ).equals('no-store');
          check(
            getResp.headers.value('x-content-type-options'),
          ).equals('nosniff');
          check(getResp.headers.contentLength).equals(keyAuth.length);
          check(getBody).equals(keyAuth);

          // HEAD valid token returns exact Content-Length with empty body.
          final headReq = await client.openUrl(
            'HEAD',
            Uri.parse(
              'http://127.0.0.1:$targetPort/.well-known/acme-challenge/$token',
            ),
          );
          final headResp = await headReq.close();
          final headBytes = await headResp.fold<List<int>>(
            <int>[],
            (acc, chunk) => acc..addAll(chunk),
          );
          check(headResp.statusCode).equals(HttpStatus.ok);
          check(headResp.headers.contentLength).equals(keyAuth.length);
          check(headBytes).isEmpty();

          // Exact 4096-byte boundary succeeds.
          final maxReq = await client.getUrl(
            Uri.parse(
              'http://127.0.0.1:$targetPort/.well-known/acme-challenge/$exactMaxToken',
            ),
          );
          final maxResp = await maxReq.close();
          await maxResp.drain<void>();
          check(maxResp.statusCode).equals(HttpStatus.ok);

          // 4097-byte file is rejected with 404.
          final bigReq = await client.getUrl(
            Uri.parse(
              'http://127.0.0.1:$targetPort/.well-known/acme-challenge/$oversizedToken',
            ),
          );
          final bigResp = await bigReq.close();
          await bigResp.drain<void>();
          check(bigResp.statusCode).equals(HttpStatus.notFound);

          // Missing token returns 404 (NEVER SPA fallback index.html).
          final missingReq = await client.getUrl(
            Uri.parse(
              'http://127.0.0.1:$targetPort/.well-known/acme-challenge/does-not-exist',
            ),
          );
          final missingResp = await missingReq.close();
          final missingBody = await utf8.decodeStream(missingResp);
          check(missingResp.statusCode).equals(HttpStatus.notFound);
          check(missingBody).not((it) => it.contains('SPA'));
        }

        // Boundary token lengths: 1 char and 128 chars succeed.
        for (final boundaryToken in ['x', 'b' * 128]) {
          await File(
            p.join(challengeDir.path, boundaryToken),
          ).writeAsString('ok-$boundaryToken');
          final req = await client.getUrl(
            Uri.parse(
              'http://127.0.0.1:${server.port}/.well-known/acme-challenge/$boundaryToken',
            ),
          );
          final resp = await req.close();
          check(resp.statusCode).equals(HttpStatus.ok);
          check(await utf8.decodeStream(resp)).equals('ok-$boundaryToken');
        }

        // POST on main listener challenge path returns 405 with Allow: GET, HEAD.
        final mainPostResp = await _sendRawHttpRequest(
          host: '127.0.0.1',
          port: server.port,
          method: 'POST',
          rawPath: '/.well-known/acme-challenge/$token',
        );
        check(mainPostResp.statusCode).equals(HttpStatus.methodNotAllowed);
        check(mainPostResp.headers['allow']).equals('GET, HEAD');

        // Verify --no-web main listener also serves ACME challenges.
        final noWebServer = await CastServer.bind(
          ServerConfig(port: 0, webRoot: null, acmeWebroot: acmeWebroot.path),
        );
        addTearDown(noWebServer.close);
        check(noWebServer.httpChallengePort).isNull();
        check(noWebServer.httpChallengeUri).isNull();

        final noWebReq = await client.getUrl(
          Uri.parse(
            'http://127.0.0.1:${noWebServer.port}/.well-known/acme-challenge/$token',
          ),
        );
        final noWebResp = await noWebReq.close();
        check(noWebResp.statusCode).equals(HttpStatus.ok);
        check(await utf8.decodeStream(noWebResp)).equals(keyAuth);
      },
    );

    test(
      'serves HTTPS on main listener alongside plain HTTP on --http-challenge-port',
      () async {
        await challengeDir.create(recursive: true);
        const token = 'tls-coexist-token';
        const keyAuth = 'tls-coexist-token.thumbprint';
        await File(p.join(challengeDir.path, token)).writeAsString(keyAuth);

        final certPath = p.join(tempDir.path, 'server.pem');
        final keyPath = p.join(tempDir.path, 'server.key');
        final caPath = p.join(tempDir.path, 'ca.pem');
        await [
          File(certPath).writeAsString(_serverCertPem),
          File(keyPath).writeAsString(_serverKeyPem),
          File(caPath).writeAsString(_caCertPem),
        ].wait;

        final server = await CastServer.bind(
          ServerConfig(
            port: 0,
            acmeWebroot: acmeWebroot.path,
            httpChallengePort: 0,
            tlsConfig: TlsServerConfig(certPath: certPath, keyPath: keyPath),
          ),
        );
        addTearDown(server.close);

        check(server.httpUri.scheme).equals('https');
        check(server.httpChallengeUri!.scheme).equals('http');

        // Plain HTTP client succeeds against dedicated challenge listener.
        final plainClient = HttpClient();
        addTearDown(() => plainClient.close(force: true));
        final plainReq = await plainClient.getUrl(
          server.httpChallengeUri!.resolve(token),
        );
        final plainResp = await plainReq.close();
        check(plainResp.statusCode).equals(HttpStatus.ok);
        check(await utf8.decodeStream(plainResp)).equals(keyAuth);

        // HTTPS client succeeds against main TLS listener.
        final trustedCa = await TlsClientConfig(
          caCertPath: caPath,
        ).buildSecurityContext();
        final tlsClient = HttpClient(context: trustedCa);
        addTearDown(() => tlsClient.close(force: true));
        final tlsReq = await tlsClient.getUrl(
          server.httpUri.resolve('.well-known/acme-challenge/$token'),
        );
        final tlsResp = await tlsReq.close();
        check(tlsResp.statusCode).equals(HttpStatus.ok);
        check(await utf8.decodeStream(tlsResp)).equals(keyAuth);
      },
    );

    test(
      'rejects traversal, invalid tokens, symlink escapes, non-GET/HEAD, missing subdir, and non-challenge routes on challenge port',
      () async {
        // 1. Before .well-known/acme-challenge exists -> graceful 404.
        final server = await CastServer.bind(
          ServerConfig(
            port: 0,
            acmeWebroot: acmeWebroot.path,
            httpChallengePort: 0,
          ),
        );
        addTearDown(server.close);

        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        final missingDirReq = await client.getUrl(
          server.httpChallengeUri!.resolve('valid-token'),
        );
        final missingDirResp = await missingDirReq.close();
        await missingDirResp.drain<void>();
        check(missingDirResp.statusCode).equals(HttpStatus.notFound);

        // Create challenge dir and test files.
        await challengeDir.create(recursive: true);
        final outsideSecret = File(p.join(tempDir.path, 'outside-secret.txt'));
        final webrootSecret = File(
          p.join(acmeWebroot.path, 'webroot-secret.txt'),
        );
        final insideTarget = File(p.join(challengeDir.path, 'inside-target'));
        await [
          outsideSecret.writeAsString('do-not-leak-outside'),
          webrootSecret.writeAsString('do-not-leak-webroot'),
          insideTarget.writeAsString('allowed-inside'),
        ].wait;

        await Link(
          p.join(challengeDir.path, 'escape-outside'),
        ).create(outsideSecret.path);
        await Link(
          p.join(challengeDir.path, 'escape-webroot'),
        ).create(webrootSecret.path);
        await Link(
          p.join(challengeDir.path, 'valid-symlink'),
        ).create(insideTarget.path);
        await Directory(p.join(challengeDir.path, 'subdir-token')).create();

        final challengePort = server.httpChallengePort!;

        // Symlink escapes -> 404; internal symlink -> 200; directory -> 404.
        for (final path in [
          '/.well-known/acme-challenge/escape-outside',
          '/.well-known/acme-challenge/escape-webroot',
          '/.well-known/acme-challenge/subdir-token',
        ]) {
          final resp = await _sendRawHttpRequest(
            host: '127.0.0.1',
            port: challengePort,
            method: 'GET',
            rawPath: path,
          );
          check(
            resp.statusCode,
            because: 'GET $path',
          ).equals(HttpStatus.notFound);
        }

        final validSymlinkResp = await _sendRawHttpRequest(
          host: '127.0.0.1',
          port: challengePort,
          method: 'GET',
          rawPath: '/.well-known/acme-challenge/valid-symlink',
        );
        check(validSymlinkResp.statusCode).equals(HttpStatus.ok);
        check(validSymlinkResp.body).equals('allowed-inside');

        // Traversal, nested slashes, invalid token chars, >128 chars, empty token -> 404.
        final tooLongToken = 'a' * 129;
        for (final badPath in [
          '/.well-known/acme-challenge/',
          '/.well-known/acme-challenge/.',
          '/.well-known/acme-challenge/..',
          '/.well-known/acme-challenge/%2e%2e',
          '/.well-known/acme-challenge/%2e%2e%2foutside-secret.txt',
          '/.well-known/acme-challenge/nested/slash',
          r'/.well-known/acme-challenge/back\slash',
          '/.well-known/acme-challenge/has.dot',
          '/.well-known/acme-challenge/has%20space',
          '/.well-known/acme-challenge/tok%00',
          '/.well-known/acme-challenge/$tooLongToken',
        ]) {
          final resp = await _sendRawHttpRequest(
            host: '127.0.0.1',
            port: challengePort,
            method: 'GET',
            rawPath: badPath,
          );
          check(
            resp.statusCode,
            because: 'GET $badPath',
          ).equals(HttpStatus.notFound);
        }

        // Non-GET/HEAD methods on challenge path -> 405 + Allow: GET, HEAD.
        for (final method in const ['POST', 'PUT', 'DELETE']) {
          final resp = await _sendRawHttpRequest(
            host: '127.0.0.1',
            port: challengePort,
            method: method,
            rawPath: '/.well-known/acme-challenge/inside-target',
          );
          check(
            resp.statusCode,
            because: '$method challenge',
          ).equals(HttpStatus.methodNotAllowed);
          check(resp.headers['allow']).equals('GET, HEAD');
        }

        // Non-challenge routes on dedicated challenge port -> strictly 404.
        for (final route in const [
          '/',
          '/healthz',
          '/v1/caster',
          '/v1/client',
          '/.well-known/other',
        ]) {
          final resp = await _sendRawHttpRequest(
            host: '127.0.0.1',
            port: challengePort,
            method: 'GET',
            rawPath: route,
            extraHeaders: const {
              'Connection': 'Upgrade',
              'Upgrade': 'websocket',
              'Sec-WebSocket-Version': '13',
              'Sec-WebSocket-Key': 'dGhlIHNhbXBsZSBub25jZQ==',
            },
          );
          check(
            resp.statusCode,
            because: 'GET $route on challenge port',
          ).equals(HttpStatus.notFound);
        }
      },
    );

    test(
      'AcmeChallengeHandler expands ~/ and rejects escaped .well-known/acme-challenge symlink',
      () async {
        final handler = AcmeChallengeHandler(
          '~/acme-webroot',
          environment: {'HOME': tempDir.path},
          operatingSystem: 'linux',
        );
        check(
          handler.isChallengePath('/.well-known/acme-challenge/abc'),
        ).isTrue();
        check(handler.isChallengePath('/.well-known/other/abc')).isFalse();

        // Point .well-known/acme-challenge itself outside webroot.
        final outsideDir = Directory(p.join(tempDir.path, 'outside-dir'));
        await outsideDir.create();
        await File(p.join(outsideDir.path, 'tok')).writeAsString('escaped');
        await Directory(p.join(acmeWebroot.path, '.well-known')).create();
        await Link(
          p.join(acmeWebroot.path, '.well-known', 'acme-challenge'),
        ).create(outsideDir.path);

        final probeServer = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => probeServer.close(force: true));
        final sub = probeServer.listen(handler.handle);
        addTearDown(sub.cancel);

        final resp = await _sendRawHttpRequest(
          host: '127.0.0.1',
          port: probeServer.port,
          method: 'GET',
          rawPath: '/.well-known/acme-challenge/tok',
        );
        check(resp.statusCode).equals(HttpStatus.notFound);
      },
    );

    test(
      'CastServer.bind closes both bound sockets when startup fails after binding',
      () async {
        final tokensPath = p.join(tempDir.path, 'tokens.yaml');
        await File(tokensPath).writeAsString('casters:\n  a: tok-a\n');

        final probe1 = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final probe2 = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final mainPort = probe1.port;
        final challengePort = probe2.port;
        await [probe1.close(), probe2.close()].wait;

        // Already-listened single-subscription stream forces reloadSignals.listen to throw
        // after both main httpServer and httpChallengeServer are bound.
        final singleSub = StreamController<void>();
        addTearDown(singleSub.close);
        final existingSub = singleSub.stream.listen((_) {});
        addTearDown(existingSub.cancel);

        await check(
          CastServer.bind(
            ServerConfig(
              host: InternetAddress.loopbackIPv4,
              port: mainPort,
              acmeWebroot: acmeWebroot.path,
              httpChallengePort: challengePort,
              tokensFilePath: tokensPath,
            ),
            tokenReloadSignals: singleSub.stream,
          ),
        ).throws<StateError>();

        // Both ports must be immediately re-bindable (neither leaked).
        final rebind1 = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          mainPort,
        );
        final rebind2 = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          challengePort,
        );
        await [rebind1.close(), rebind2.close()].wait;

        // If httpChallengePort bind itself fails (port in use), main httpServer is closed cleanly.
        final occupier = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          challengePort,
        );
        addTearDown(occupier.close);

        await check(
          CastServer.bind(
            ServerConfig(
              host: InternetAddress.loopbackIPv4,
              port: mainPort,
              acmeWebroot: acmeWebroot.path,
              httpChallengePort: challengePort,
              tokensFilePath: tokensPath,
            ),
          ),
        ).throws<SocketException>();

        final rebindMain = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          mainPort,
        );
        await rebindMain.close();
      },
    );

    test(
      'runServerCli prints ACME summary line when --http-challenge-port is active',
      () async {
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
            '--acme-webroot=${acmeWebroot.path}',
            '--http-challenge-port=0',
            '--no-web',
          ],
          out: _CallbackSink(
            outBuf,
            onWrite: () {
              if (!outReady.isCompleted &&
                  outBuf.toString().contains('Local ACME:')) {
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
        check(outBuf.toString()).contains('  Local ACME: http://127.0.0.1:');
        check(outBuf.toString()).contains('/.well-known/acme-challenge/');

        // Loopback bind uses non-prefixed "  ACME:" label.
        final loopbackShutdown = StreamController<void>();
        final loopbackReady = Completer<void>();
        final loopbackOut = StringBuffer();
        final loopbackFuture = runServerCli(
          [
            '--host=127.0.0.1',
            '--port=0',
            '--acme-webroot=${acmeWebroot.path}',
            '--http-challenge-port=0',
            '--no-web',
          ],
          out: _CallbackSink(
            loopbackOut,
            onWrite: () {
              if (!loopbackReady.isCompleted &&
                  loopbackOut.toString().contains('  ACME:')) {
                loopbackReady.complete();
              }
            },
          ),
          err: StringBuffer(),
          shutdownSignal: loopbackShutdown.stream,
          environment: const {},
          currentDirectory: tempDir,
        );
        await loopbackReady.future.timeout(const Duration(seconds: 3));
        loopbackShutdown.add(null);
        await loopbackShutdown.close();
        check(await loopbackFuture).equals(0);
        check(loopbackOut.toString()).contains('  ACME: http://127.0.0.1:');

        // Exit 78 when --http-challenge-port is already bound.
        final occupied = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(occupied.close);
        final bindErr = StringBuffer();
        final bindExit = await runServerCli(
          [
            '--host=127.0.0.1',
            '--port=0',
            '--acme-webroot=${acmeWebroot.path}',
            '--http-challenge-port=${occupied.port}',
            '--no-web',
          ],
          err: bindErr,
          environment: const {},
          currentDirectory: tempDir,
        );
        check(bindExit).equals(78);
        check(bindErr.toString()).contains('Failed to bind');
        check(bindErr.toString()).contains('${occupied.port}');
      },
    );

    test(
      'AcmeChallengeHandler._readChallengeBytes uses bounded openRead and stops past maxChallengeBytes + 1 on concurrent growth',
      () async {
        await challengeDir.create(recursive: true);
        final growingFile = File(p.join(challengeDir.path, 'growing-token'));
        await growingFile.writeAsString('init');
        final canonicalTargetPath = await growingFile.resolveSymbolicLinks();
        final rootZone = Zone.root;

        var readAsBytesCalled = false;
        final openReadCalls = <({int? start, int? end})>[];
        var emittedBytes = 0;

        await IOOverrides.runZoned(
          () async {
            final handler = AcmeChallengeHandler(acmeWebroot.path);
            final probeServer = await HttpServer.bind(
              InternetAddress.loopbackIPv4,
              0,
            );
            addTearDown(() => probeServer.close(force: true));
            final sub = probeServer.listen(handler.handle);
            addTearDown(sub.cancel);

            final resp = await _sendRawHttpRequest(
              host: '127.0.0.1',
              port: probeServer.port,
              method: 'GET',
              rawPath: '/.well-known/acme-challenge/growing-token',
            );
            check(resp.statusCode).equals(HttpStatus.notFound);
          },
          createFile: (path) {
            final realFile = rootZone.run(() => File(path));
            if (path == canonicalTargetPath) {
              return _GrowingFileProxy(
                realFile,
                onReadAsBytes: () => readAsBytesCalled = true,
                onOpenRead: (start, end) =>
                    openReadCalls.add((start: start, end: end)),
                onBytesEmitted: (count) => emittedBytes += count,
              );
            }
            return realFile;
          },
        );

        check(readAsBytesCalled).isFalse();
        check(openReadCalls).deepEquals([
          (start: 0, end: AcmeChallengeHandler.maxChallengeBytes + 1),
        ]);
        check(emittedBytes).equals(AcmeChallengeHandler.maxChallengeBytes + 1);
      },
    );
  });
}

final class _GrowingFileProxy implements File {
  final File _inner;
  final void Function() onReadAsBytes;
  final void Function(int? start, int? end) onOpenRead;
  final void Function(int count) onBytesEmitted;

  _GrowingFileProxy(
    this._inner, {
    required this.onReadAsBytes,
    required this.onOpenRead,
    required this.onBytesEmitted,
  });

  @override
  Future<Uint8List> readAsBytes() {
    onReadAsBytes();
    return _inner.readAsBytes();
  }

  @override
  Uint8List readAsBytesSync() {
    onReadAsBytes();
    return _inner.readAsBytesSync();
  }

  @override
  Stream<List<int>> openRead([int? start, int? end]) async* {
    onOpenRead(start, end);
    final chunk1 = Uint8List(2048);
    onBytesEmitted(chunk1.length);
    yield chunk1;
    final chunk2 = Uint8List(2049);
    onBytesEmitted(chunk2.length);
    yield chunk2;
    // If consumer failed to abort above 4096 bytes, this oversized chunk would emit.
    final chunk3 = Uint8List(65536);
    onBytesEmitted(chunk3.length);
    yield chunk3;
  }

  @override
  File get absolute => _inner.absolute;

  @override
  Future<File> copy(String newPath) => _inner.copy(newPath);

  @override
  File copySync(String newPath) => _inner.copySync(newPath);

  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) =>
      _inner.create(recursive: recursive, exclusive: exclusive);

  @override
  void createSync({bool recursive = false, bool exclusive = false}) =>
      _inner.createSync(recursive: recursive, exclusive: exclusive);

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      _inner.delete(recursive: recursive);

  @override
  void deleteSync({bool recursive = false}) =>
      _inner.deleteSync(recursive: recursive);

  @override
  Future<bool> exists() => _inner.exists();

  @override
  bool existsSync() => _inner.existsSync();

  @override
  bool get isAbsolute => _inner.isAbsolute;

  @override
  Future<DateTime> lastAccessed() => _inner.lastAccessed();

  @override
  DateTime lastAccessedSync() => _inner.lastAccessedSync();

  @override
  Future<DateTime> lastModified() => _inner.lastModified();

  @override
  DateTime lastModifiedSync() => _inner.lastModifiedSync();

  @override
  Future<int> length() => _inner.length();

  @override
  int lengthSync() => _inner.lengthSync();

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      _inner.open(mode: mode);

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) =>
      _inner.openSync(mode: mode);

  @override
  IOSink openWrite({
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
  }) => _inner.openWrite(mode: mode, encoding: encoding);

  @override
  Directory get parent => _inner.parent;

  @override
  String get path => _inner.path;

  @override
  Future<List<String>> readAsLines({Encoding encoding = utf8}) =>
      _inner.readAsLines(encoding: encoding);

  @override
  List<String> readAsLinesSync({Encoding encoding = utf8}) =>
      _inner.readAsLinesSync(encoding: encoding);

  @override
  Future<String> readAsString({Encoding encoding = utf8}) =>
      _inner.readAsString(encoding: encoding);

  @override
  String readAsStringSync({Encoding encoding = utf8}) =>
      _inner.readAsStringSync(encoding: encoding);

  @override
  Future<File> rename(String newPath) => _inner.rename(newPath);

  @override
  File renameSync(String newPath) => _inner.renameSync(newPath);

  @override
  Future<String> resolveSymbolicLinks() => _inner.resolveSymbolicLinks();

  @override
  String resolveSymbolicLinksSync() => _inner.resolveSymbolicLinksSync();

  @override
  Future<void> setLastAccessed(DateTime time) => _inner.setLastAccessed(time);

  @override
  void setLastAccessedSync(DateTime time) => _inner.setLastAccessedSync(time);

  @override
  Future<void> setLastModified(DateTime time) => _inner.setLastModified(time);

  @override
  void setLastModifiedSync(DateTime time) => _inner.setLastModifiedSync(time);

  @override
  Future<FileStat> stat() => _inner.stat();

  @override
  FileStat statSync() => _inner.statSync();

  @override
  Uri get uri => _inner.uri;

  @override
  Stream<FileSystemEvent> watch({
    int events = FileSystemEvent.all,
    bool recursive = false,
  }) => _inner.watch(events: events, recursive: recursive);

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => _inner.writeAsBytes(bytes, mode: mode, flush: flush);

  @override
  void writeAsBytesSync(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => _inner.writeAsBytesSync(bytes, mode: mode, flush: flush);

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => _inner.writeAsString(
    contents,
    mode: mode,
    encoding: encoding,
    flush: flush,
  );

  @override
  void writeAsStringSync(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => _inner.writeAsStringSync(
    contents,
    mode: mode,
    encoding: encoding,
    flush: flush,
  );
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
