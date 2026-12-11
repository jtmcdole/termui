@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
import 'package:test/test.dart';

String _sha256Hex(String secret) {
  final bytes = sha256.convert(utf8.encode(secret)).bytes;
  return [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();
}

String _fingerprint8(String secret) =>
    'sha256:${_sha256Hex(secret).substring(0, 8)}';

Future<void> _atomicWrite(String path, String contents) async {
  final tmp = File('$path.tmp');
  await tmp.writeAsString(contents, flush: true);
  await tmp.rename(path);
}

void main() {
  group('TokensFileParser and POSIX permission checks', () {
    test(
      'parses plaintext and sha256:<64-hex> tokens with labels and fails closed on empty maps',
      () {
        const aliceSecret = 'alice-secret-1';
        const bobSecret = 'bob-secret-2';
        const viewerSecret = 'viewer-secret-3';
        final bobDigestHex = _sha256Hex(bobSecret);

        final auth = TokensFileParser.parse('''
casters:
  alice-mac: $aliceSecret
  bob-linux: "sha256:$bobDigestHex"
clients:
  john-laptop: $viewerSecret
''', trustProxyClientAuth: false);

        final aliceMatch = auth.authenticate(.caster, aliceSecret);
        check(aliceMatch).isNotNull();
        check(aliceMatch!.label).equals('alice-mac');
        check(aliceMatch.fingerprint).equals(_fingerprint8(aliceSecret));

        final bobMatch = auth.authenticate(.caster, bobSecret);
        check(bobMatch).isNotNull();
        check(bobMatch!.label).equals('bob-linux');
        check(bobMatch.fingerprint).equals(_fingerprint8(bobSecret));

        check(auth.authenticate(.caster, viewerSecret)).isNull();
        check(
          auth.authenticate(.client, viewerSecret),
        ).isNotNull().has((m) => m.label, 'label').equals('john-laptop');

        // Explicit empty sections and omitted sections fail closed (DenyAllRolePolicy).
        final emptyMaps = TokensFileParser.parse('''
casters: {}
clients: {}
''', trustProxyClientAuth: false);
        check(emptyMaps.policyFor(.caster)).isA<DenyAllRolePolicy>();
        check(emptyMaps.policyFor(.client)).isA<DenyAllRolePolicy>();
        check(emptyMaps.authenticate(.caster, '')).isNull();
        check(emptyMaps.authenticate(.client, '')).isNull();

        final omittedSections = TokensFileParser.parse(
          '{}',
          trustProxyClientAuth: false,
        );
        check(omittedSections.policyFor(.caster)).isA<DenyAllRolePolicy>();
        check(omittedSections.policyFor(.client)).isA<DenyAllRolePolicy>();
      },
    );

    test(
      'treats bare empty casters/clients sections with comments as DenyAllRolePolicy while rejecting explicit null',
      () {
        final commentedOut = TokensFileParser.parse('''
casters:
  # alice: removed
clients:
  # bob: removed
''', trustProxyClientAuth: false);
        check(commentedOut.policyFor(.caster)).isA<DenyAllRolePolicy>();
        check(commentedOut.policyFor(.client)).isA<DenyAllRolePolicy>();

        final bareCasterWithClient = TokensFileParser.parse('''
casters:
clients:
  v1: viewer-secret
''', trustProxyClientAuth: false);
        check(bareCasterWithClient.policyFor(.caster)).isA<DenyAllRolePolicy>();
        check(
          bareCasterWithClient.policyFor(.client),
        ).isA<AllowDigestsRolePolicy>();
        check(
          bareCasterWithClient.authenticate(.client, 'viewer-secret'),
        ).isNotNull();

        final inlineComment = TokensFileParser.parse('''
casters: # inline comment
clients:
  # removed
''', trustProxyClientAuth: false);
        check(inlineComment.policyFor(.caster)).isA<DenyAllRolePolicy>();
        check(inlineComment.policyFor(.client)).isA<DenyAllRolePolicy>();

        for (final explicitNull in const [
          'casters: null\n',
          'clients: null\n',
        ]) {
          check(
            because: explicitNull,
            () => TokensFileParser.parse(
              explicitNull,
              trustProxyClientAuth: false,
            ),
          ).throws<FormatException>();
        }
      },
    );

    test(
      'supports trustProxyClientAuth by assigning UnrestrictedRolePolicy and forbidding clients section',
      () {
        final auth = TokensFileParser.parse('''
casters:
  box1: caster-tok
''', trustProxyClientAuth: true);
        check(auth.policyFor(.caster)).isA<AllowDigestsRolePolicy>();
        check(auth.policyFor(.client)).isA<UnrestrictedRolePolicy>();
        check(auth.authenticate(.client, '')).equals(AuthMatch.unrestricted);

        check(
          () => TokensFileParser.parse('''
casters:
  box1: caster-tok
clients: {}
''', trustProxyClientAuth: true),
        ).throws<FormatException>();
      },
    );

    test(
      'rejects malformed YAML, unknown top-level keys, non-map sections, and blank entries',
      () {
        const badInputs = <String>[
          '',
          '# comment only\n',
          '- list-root\n',
          'scalar-root',
          'casters:\n  a: tok\nextra:\n  b: tok\n',
          'casters: null\n',
          'casters: "not-a-map"\n',
          'clients:\n  - item\n',
          'casters:\n  "": secret\n',
          'casters:\n  123: secret\n',
          'casters:\n  [a, b]: secret\n',
          'casters:\n  alice: 12345\n',
          'casters:\n  alice: [a, b]\n',
          'casters:\n  alice: "   "\n',
          'casters:\n  alice: "sha256:not-hex"\n',
          'casters:\n  alice: tok1\n  alice: tok2\n',
          'casters:\n  alice: tok1\n  " alice ": tok2\n',
          'casters:\n  a: tok1\n" casters ": {}\n',
          'clients:\n  a: tok1\n" clients ": {}\n',
          'casters: [unclosed',
        ];
        for (final raw in badInputs) {
          check(
            because: 'input:\n$raw',
            () => TokensFileParser.parse(raw, trustProxyClientAuth: false),
          ).throws<FormatException>();
        }
      },
    );

    test(
      'scrubs raw secrets and !tag names from YamlException parse errors',
      () {
        const syntaxWithSecret = '''
casters:
  a: plaintext-secret-do-not-leak
  b: [unclosed
''';
        check(
            () => TokensFileParser.parse(
              syntaxWithSecret,
              trustProxyClientAuth: false,
            ),
          ).throws<FormatException>().has((e) => e.toString(), 'toString')
          ..contains('Invalid YAML syntax in tokens file at line 4')
          ..not((m) => m.contains('plaintext-secret-do-not-leak'))
          ..not((m) => m.contains('[unclosed'));

        const tagWithSecret = '''
casters:
  a: !!unquoted-secret-tag
''';
        check(
            () => TokensFileParser.parse(
              tagWithSecret,
              trustProxyClientAuth: false,
            ),
          ).throws<FormatException>().has((e) => e.toString(), 'toString')
          ..contains('Invalid YAML syntax in tokens file')
          ..not((m) => m.contains('unquoted-secret-tag'));

        const singleBangTag = '''
casters:
  a: !single-bang-secret
''';
        check(
              () => TokensFileParser.parse(
                singleBangTag,
                trustProxyClientAuth: false,
              ),
            )
            .throws<FormatException>()
            .has((e) => e.toString(), 'toString')
            .not((m) => m.contains('single-bang-secret'));

        const duplicateYamlKey = '''
casters:
  a: secret-one
  a: secret-two
''';
        check(
            () => TokensFileParser.parse(
              duplicateYamlKey,
              trustProxyClientAuth: false,
            ),
          ).throws<FormatException>().has((e) => e.toString(), 'toString')
          ..contains('Invalid YAML syntax in tokens file')
          ..not((m) => m.contains('secret-one'))
          ..not((m) => m.contains('secret-two'));
      },
    );

    test(
      'checkTokensFilePermissions warns on POSIX group/other bits and stays silent on 0600',
      () async {
        final dir = await Directory.systemTemp.createTemp('tokens_perm_');
        addTearDown(() => dir.delete(recursive: true));
        final file = File(p.join(dir.path, 'tokens.yaml'));
        await file.writeAsString('casters: {}\n');

        check(
          checkTokensFilePermissions(p.join(dir.path, 'missing.yaml')),
        ).isNull();

        final chmod644 = await Process.run('chmod', ['644', file.path]);
        check(chmod644.exitCode).equals(0);
        final warning = checkTokensFilePermissions(file.path);
        check(warning).isNotNull().contains('644');
        check(warning!).contains('chmod 600');

        final chmod610 = await Process.run('chmod', ['610', file.path]);
        check(chmod610.exitCode).equals(0);
        final warning610 = checkTokensFilePermissions(file.path);
        check(warning610).isNotNull().contains('610');

        final chmod700 = await Process.run('chmod', ['700', file.path]);
        check(chmod700.exitCode).equals(0);
        check(checkTokensFilePermissions(file.path)).isNull();

        final chmod600 = await Process.run('chmod', ['600', file.path]);
        check(chmod600.exitCode).equals(0);
        check(checkTokensFilePermissions(file.path)).isNull();
      },
      testOn: 'posix',
    );

    test(
      'TokensFileWatcher coalesces concurrent reloads, forwards signal errors, and awaits in-flight close',
      () async {
        final dir = await Directory.systemTemp.createTemp('tokens_coalesce_');
        addTearDown(() => dir.delete(recursive: true));
        final tokensPath = p.join(dir.path, 'tokens.yaml');
        await File(tokensPath).writeAsString('casters:\n  a: tok-a\n');

        final firstReadStarted = Completer<void>();
        final releaseFirstRead = Completer<void>();
        var readCount = 0;
        final reloaded = <TokenAuthenticator>[];
        final errors = <Object>[];
        final signals = StreamController<void>.broadcast();
        addTearDown(signals.close);

        final watcher = TokensFileWatcher(
          path: tokensPath,
          trustProxyClientAuth: false,
          reloadSignals: signals.stream,
          readFile: (path) async {
            readCount++;
            final contents = await File(path).readAsString();
            if (readCount == 1) {
              firstReadStarted.complete();
              await releaseFirstRead.future;
            }
            return contents;
          },
          onReload: reloaded.add,
          onError: (err, _) => errors.add(err),
        )..start();
        addTearDown(watcher.close);

        final first = watcher.reloadNow();
        await firstReadStarted.future;
        await File(tokensPath).writeAsString('casters:\n  b: tok-b\n');
        final second = watcher.reloadNow();
        releaseFirstRead.complete();
        check(await first).isTrue();
        check(await second).isTrue();
        check(reloaded.length).equals(2);
        check(reloaded.last.verify(.caster, 'tok-b')).isTrue();
        check(reloaded.last.verify(.caster, 'tok-a')).isFalse();

        signals.addError(StateError('signal failure'));
        await pumpEventQueue();
        check(errors).any((e) => e.isA<StateError>());

        // Calling close() while a reload is in flight waits for completion cleanly.
        final thirdStarted = Completer<void>();
        final releaseThird = Completer<void>();
        final watcher2 = TokensFileWatcher(
          path: tokensPath,
          trustProxyClientAuth: false,
          readFile: (path) async {
            thirdStarted.complete();
            await releaseThird.future;
            return 'casters:\n  b: tok-b\n';
          },
          onReload: reloaded.add,
        )..start();
        unawaited(watcher2.reloadNow());
        await thirdStarted.future;
        final closing = watcher2.close();
        releaseThird.complete();
        await closing;
        check(reloaded.length).equals(2);
        check(await watcher2.reloadNow()).isFalse();
      },
    );

    test(
      'TokensFileWatcher returns per-wave boolean results when concurrent queued reload fails',
      () async {
        final dir = await Directory.systemTemp.createTemp('tokens_per_wave_');
        addTearDown(() => dir.delete(recursive: true));
        final tokensPath = p.join(dir.path, 'tokens.yaml');
        await File(tokensPath).writeAsString('casters:\n  a: tok-a\n');

        final firstReadStarted = Completer<void>();
        final releaseFirstRead = Completer<void>();
        var readCount = 0;
        final reloaded = <TokenAuthenticator>[];
        final errors = <Object>[];

        final watcher = TokensFileWatcher(
          path: tokensPath,
          trustProxyClientAuth: false,
          readFile: (path) async {
            readCount++;
            final contents = await File(path).readAsString();
            if (readCount == 1) {
              firstReadStarted.complete();
              await releaseFirstRead.future;
            }
            return contents;
          },
          onReload: reloaded.add,
          onError: (err, _) => errors.add(err),
        )..start();
        addTearDown(watcher.close);

        final first = watcher.reloadNow();
        await firstReadStarted.future;

        // Corrupt file before queuing two concurrent callers onto wave 2.
        await File(tokensPath).writeAsString('casters: [unclosed');
        final second = watcher.reloadNow();
        final third = watcher.reloadNow();

        releaseFirstRead.complete();
        check(await first).isTrue();
        check(await second).isFalse();
        check(await third).isFalse();
        check(readCount).equals(2);
        check(reloaded.length).equals(1);
        check(errors.length).equals(1);
      },
    );

    test(
      'TokensFileWatcher does not drop reloadNow() queued on the microtask boundary',
      () async {
        for (var hops = 0; hops <= 5; hops++) {
          final dir = await Directory.systemTemp.createTemp(
            'tokens_microtask_',
          );
          addTearDown(() => dir.delete(recursive: true));
          final tokensPath = p.join(dir.path, 'tokens.yaml');
          await File(tokensPath).writeAsString('casters:\n  a: tok-a\n');

          var readCount = 0;
          final reloaded = <TokenAuthenticator>[];
          Future<bool>? queuedReload;
          late final TokensFileWatcher watcher;
          void scheduleHops(int remaining) {
            if (remaining == 0) {
              queuedReload = watcher.reloadNow();
              return;
            }
            scheduleMicrotask(() => scheduleHops(remaining - 1));
          }

          watcher = TokensFileWatcher(
            path: tokensPath,
            trustProxyClientAuth: false,
            readFile: (path) {
              readCount++;
              return File(path).readAsString();
            },
            onReload: (next) async {
              reloaded.add(next);
              if (reloaded.length == 1) {
                await File(tokensPath).writeAsString('casters:\n  b: tok-b\n');
                scheduleHops(hops);
              }
            },
          )..start();
          addTearDown(watcher.close);

          check(await watcher.reloadNow()).isTrue();
          await pumpEventQueue();
          check(because: 'hops=$hops', queuedReload).isNotNull();
          check(because: 'hops=$hops', await queuedReload!).isTrue();
          check(because: 'hops=$hops', readCount).equals(2);
          check(because: 'hops=$hops', reloaded.length).equals(2);
          check(
            because: 'hops=$hops',
            reloaded.last.verify(.caster, 'tok-b'),
          ).isTrue();
          check(
            because: 'hops=$hops',
            reloaded.last.verify(.caster, 'tok-a'),
          ).isFalse();
        }
      },
    );

    test(
      'TokensFileWatcher.start cancels directory watch and resets started state when reloadSignals.listen throws',
      () async {
        final dir = await Directory.systemTemp.createTemp('tokens_start_err_');
        addTearDown(() => dir.delete(recursive: true));
        final tokensPath = p.join(dir.path, 'tokens.yaml');
        await File(tokensPath).writeAsString('casters:\n  a: tok-a\n');

        final signalController = StreamController<void>.broadcast();
        addTearDown(signalController.close);
        final flakySignals = _ThrowOnceStream(signalController.stream);

        final reloaded = <TokenAuthenticator>[];
        final secondReloaded = Completer<void>();
        final watcher = TokensFileWatcher(
          path: tokensPath,
          trustProxyClientAuth: false,
          debounce: const Duration(milliseconds: 20),
          reloadSignals: flakySignals,
          onReload: (next) {
            reloaded.add(next);
            if (!secondReloaded.isCompleted) {
              secondReloaded.complete();
            }
          },
        );
        addTearDown(watcher.close);

        check(() => watcher.start()).throws<StateError>();
        await pumpEventQueue();

        // Directory watch must have been cancelled on failed start().
        await _atomicWrite(tokensPath, 'casters:\n  b: tok-b\n');
        await Future<void>.delayed(const Duration(milliseconds: 80));
        check(reloaded).isEmpty();

        // _started must have been reset so a retry succeeds.
        watcher.start();
        signalController.add(null);
        await secondReloaded.future.timeout(const Duration(seconds: 3));
        check(reloaded.length).equals(1);
        check(reloaded.single.verify(.caster, 'tok-b')).isTrue();
      },
    );

    test(
      'concurrent TokensFileWatcher.close() callers all wait for in-flight onReload',
      () async {
        final dir = await Directory.systemTemp.createTemp('tokens_conc_close_');
        addTearDown(() => dir.delete(recursive: true));
        final tokensPath = p.join(dir.path, 'tokens.yaml');
        await File(tokensPath).writeAsString('casters:\n  a: tok-a\n');

        final onReloadStarted = Completer<void>();
        final releaseOnReload = Completer<void>();
        final watcher = TokensFileWatcher(
          path: tokensPath,
          trustProxyClientAuth: false,
          onReload: (_) async {
            onReloadStarted.complete();
            await releaseOnReload.future;
          },
        )..start();

        unawaited(watcher.reloadNow());
        await onReloadStarted.future;

        var firstDone = false;
        var secondDone = false;
        final close1 = watcher.close().whenComplete(() => firstDone = true);
        final close2 = watcher.close().whenComplete(() => secondDone = true);

        await pumpEventQueue();
        check(firstDone).isFalse();
        check(secondDone).isFalse();

        releaseOnReload.complete();
        await Future.wait([close1, close2]);
        check(firstDone).isTrue();
        check(secondDone).isTrue();
      },
    );
  });

  group('ServerConfig --tokens-file validation', () {
    test(
      'skips auto-minting, allows non-loopback, and rejects mixed single-token or insecure flags',
      () {
        final loopback = ServerConfig.fromArgs(
          const ['--tokens-file=/etc/cast/tokens.yaml'],
          environment: const {},
          currentDirectory: Directory.systemTemp,
        )!;
        check(loopback.tokensFilePath).equals('/etc/cast/tokens.yaml');
        check(loopback.casterToken).isNull();
        check(loopback.clientToken).isNull();
        check(loopback.autoGeneratedCasterToken).isFalse();
        check(loopback.autoGeneratedClientToken).isFalse();

        final lan = ServerConfig.fromArgs(
          const ['--host=0.0.0.0'],
          environment: const {
            'TERMUI_CAST_TOKENS_FILE': '/etc/cast/tokens.yaml',
          },
          currentDirectory: Directory.systemTemp,
        )!;
        check(lan.host).equals(InternetAddress.anyIPv4);
        check(lan.tokensFilePath).equals('/etc/cast/tokens.yaml');

        final proxyCombined = ServerConfig.fromArgs(
          const [
            '--host=0.0.0.0',
            '--tokens-file=/etc/cast/tokens.yaml',
            '--trust-proxy-client-auth',
          ],
          environment: const {},
          currentDirectory: Directory.systemTemp,
        )!;
        check(proxyCombined.trustProxyClientAuth).isTrue();
        check(proxyCombined.tokensFilePath).equals('/etc/cast/tokens.yaml');

        // Conflicting CLI flags and env vars are rejected.
        for (final args in const <List<String>>[
          ['--tokens-file=/t.yaml', '--insecure-no-auth'],
          ['--tokens-file=/t.yaml', '--caster-token=abc'],
          ['--tokens-file=/t.yaml', '--caster-token-file=/c.tok'],
          ['--tokens-file=/t.yaml', '--client-token=xyz'],
          ['--tokens-file=/t.yaml', '--client-token-file=/v.tok'],
          ['--tokens-file='],
        ]) {
          check(
            because: 'args: $args',
            () => ServerConfig.fromArgs(
              args,
              environment: const {},
              currentDirectory: Directory.systemTemp,
            ),
          ).throws<FormatException>();
        }

        check(
          () => ServerConfig.fromArgs(
            const ['--tokens-file=/t.yaml'],
            environment: const {'TERMUI_CAST_CASTER_TOKEN': 'env-caster'},
            currentDirectory: Directory.systemTemp,
          ),
        ).throws<FormatException>();

        check(
          () => ServerConfig.fromArgs(
            const [],
            environment: const {
              'TERMUI_CAST_TOKENS_FILE': '/t.yaml',
              'TERMUI_CAST_CLIENT_TOKEN_FILE': '/v.tok',
            },
            currentDirectory: Directory.systemTemp,
          ),
        ).throws<FormatException>();

        // Programmatic ServerConfig rejects conflicting tokensFilePath + inline tokens.
        check(
          () => ServerConfig(tokensFilePath: '/t.yaml', casterToken: 'abc'),
        ).throws<FormatException>();
        check(
          () => ServerConfig(tokensFilePath: '/t.yaml', clientToken: 'xyz'),
        ).throws<FormatException>();
      },
    );

    test(
      'expands ~/ in --tokens-file using injected HOME without leaking Platform.environment',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'tokens_home_env_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final cfgDir = Directory(p.join(tempDir.path, 'cfg'));
        await cfgDir.create();
        final tokensFile = File(p.join(cfgDir.path, 'tokens.yaml'));
        await tokensFile.writeAsString('casters:\n  c1: home-secret\n');

        final fromCli = ServerConfig.fromArgs(
          const ['--tokens-file=~/cfg/tokens.yaml'],
          environment: {'HOME': tempDir.path},
          currentDirectory: tempDir,
        )!;
        check(p.equals(fromCli.tokensFilePath!, tokensFile.path)).isTrue();

        final fromEnv = ServerConfig.fromArgs(
          const [],
          environment: {
            'HOME': tempDir.path,
            'TERMUI_CAST_TOKENS_FILE': '~/cfg/tokens.yaml',
          },
          currentDirectory: tempDir,
        )!;
        check(p.equals(fromEnv.tokensFilePath!, tokensFile.path)).isTrue();

        final noHome = ServerConfig.fromArgs(
          const ['--tokens-file=~/cfg/tokens.yaml'],
          environment: const {},
          currentDirectory: tempDir,
        )!;
        check(noHome.tokensFilePath).equals('~/cfg/tokens.yaml');

        // runServerCli honors injected HOME and fails hermetically when HOME is absent.
        final shutdown = StreamController<void>();
        final ready = Completer<void>();
        final outBuf = StringBuffer();
        final cliFuture = runServerCli(
          const ['--port=0', '--tokens-file=~/cfg/tokens.yaml', '--no-web'],
          out: _WatchingSink(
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

        final requestedPaths = <String>[];
        final rootZone = Zone.root;
        final errNoHome = StringBuffer();
        final exitNoHome = await IOOverrides.runZoned(
          () => runServerCli(
            const ['--port=0', '--tokens-file=~/cfg/tokens.yaml', '--no-web'],
            err: errNoHome,
            environment: const {},
            currentDirectory: tempDir,
          ),
          createFile: (path) {
            requestedPaths.add(path);
            return rootZone.run(() => File(path));
          },
        );
        check(exitNoHome).equals(78);
        check(errNoHome.toString()).contains('Error:');
        check(requestedPaths).contains('~/cfg/tokens.yaml');
      },
    );
  });

  group('WsRelayHandler hash logging and updateAuthenticator eviction', () {
    test(
      'logs labeled/default/unrestricted peers without raw secrets, avoids double logging, and evicts revoked peers',
      () async {
        final logs = <String>[];
        const johnSecret = 'john-raw-secret-do-not-log';
        const casterSecret = 'caster-raw-secret-do-not-log';
        const defaultSecret = 'default-raw-secret-do-not-log';

        final registry = SessionRegistry();
        addTearDown(registry.close);

        final handler = WsRelayHandler(
          registry: registry,
          authenticator: TokenAuthenticator.fromPolicies(
            casterPolicy: AllowDigestsRolePolicy({
              'studio-box': TokenAuthenticator.parseDigestOrPlaintext(
                casterSecret,
              ),
            }),
            clientPolicy: AllowDigestsRolePolicy({
              'john-laptop': TokenAuthenticator.parseDigestOrPlaintext(
                johnSecret,
              ),
            }),
          ),
          onLog: logs.add,
        );
        addTearDown(handler.close);

        // 1. Unauthenticated peer failing auth should not emit Connected/Disconnected.
        final badPeer = StreamChannelController<Uint8List>();
        handler.attachClientChannel(badPeer.foreign);
        badPeer.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: 'wrong-secret'),
          ),
        );
        await pumpEventQueue();
        check(logs).isEmpty();

        // 2. Authenticated caster and client emit Connected with label + sha256:<8hex>.
        final casterCtrl = StreamChannelController<Uint8List>();
        addTearDown(casterCtrl.local.stream.listen((_) {}).cancel);
        int? casterCloseCode;
        String? casterCloseReason;
        handler.attachCasterChannel(
          casterCtrl.foreign,
          closeWithCode: (code, reason) async {
            casterCloseCode = code;
            casterCloseReason = reason;
            await casterCtrl.foreign.sink.close();
          },
        );
        casterCtrl.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: casterSecret),
          ),
        );

        final clientCtrl = StreamChannelController<Uint8List>();
        addTearDown(clientCtrl.local.stream.listen((_) {}).cancel);
        int? clientCloseCode;
        handler.attachClientChannel(
          clientCtrl.foreign,
          closeWithCode: (code, reason) async {
            clientCloseCode = code;
            await clientCtrl.foreign.sink.close();
          },
        );
        clientCtrl.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: johnSecret),
          ),
        );
        await pumpEventQueue();

        check(logs).any(
          (it) => it.equals(
            'Connected caster "studio-box" (${_fingerprint8(casterSecret)})',
          ),
        );
        check(logs).any(
          (it) => it.equals(
            'Connected client "john-laptop" (${_fingerprint8(johnSecret)})',
          ),
        );

        // 3. Register a session from caster so we verify immediate detachment on revocation.
        casterCtrl.local.sink.add(
          BufferFrameCodec.encode(
            RegisterSessionFrame(
              sessionId: SessionId('sess-1'),
              title: 'zsh',
              cols: 80,
              rows: 24,
            ),
          ),
        );
        await pumpEventQueue();
        check(registry.sessions).length.equals(1);

        // 4. Pending awaitingAuth peer uses live authenticator on updateAuthenticator.
        final pendingPeer = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(pendingPeer.foreign);

        // Rotate john-laptop, remove studio-box -> evicts both immediately, keeps nothing.
        const newJohnSecret = 'john-rotated-secret';
        final evictedCount = await handler.updateAuthenticator(
          TokenAuthenticator.fromPolicies(
            casterPolicy: const DenyAllRolePolicy(),
            clientPolicy: AllowDigestsRolePolicy({
              'john-laptop': TokenAuthenticator.parseDigestOrPlaintext(
                newJohnSecret,
              ),
            }),
          ),
        );
        check(evictedCount).equals(2);
        check(casterCloseCode).equals(1008);
        check(casterCloseReason).equals('Token revoked');
        check(clientCloseCode).equals(1008);
        // Session detached immediately with zero grace window.
        check(registry.sessions).isEmpty();

        // Pending peer authenticating with old secret now fails against live authenticator.
        pendingPeer.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: casterSecret),
          ),
        );
        await pumpEventQueue();

        // Trigger remote stream closure after revocation to verify no double-logging.
        await casterCtrl.local.sink.close();
        await clientCtrl.local.sink.close();
        await pumpEventQueue();

        check(logs).any(
          (it) => it.equals(
            'Revoked caster "studio-box" (${_fingerprint8(casterSecret)}): token removed or rotated',
          ),
        );
        check(logs).any(
          (it) => it.equals(
            'Revoked client "john-laptop" (${_fingerprint8(johnSecret)}): token removed or rotated',
          ),
        );
        check(logs.where((line) => line.startsWith('Disconnected '))).isEmpty();

        // 5. Single-token default label & unrestricted peer logging + normal disconnect log.
        final singleHandler = WsRelayHandler(
          registry: registry,
          authenticator: TokenAuthenticator(casterToken: defaultSecret),
          onLog: logs.add,
        );
        addTearDown(singleHandler.close);

        final defCaster = StreamChannelController<Uint8List>();
        singleHandler.attachCasterChannel(defCaster.foreign);
        defCaster.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: defaultSecret),
          ),
        );

        final unauthClient = StreamChannelController<Uint8List>();
        singleHandler.attachClientChannel(unauthClient.foreign);
        unauthClient.local.sink.add(
          BufferFrameCodec.encode(const AuthFrame(role: .client, token: '')),
        );
        await pumpEventQueue();

        check(logs).any(
          (it) =>
              it.equals('Connected caster (${_fingerprint8(defaultSecret)})'),
        );
        check(
          logs,
        ).any((it) => it.equals('Connected client (unauthenticated)'));

        await defCaster.local.sink.close();
        await unauthClient.local.sink.close();
        await pumpEventQueue();

        check(
          logs.where(
            (l) => l == 'Disconnected caster (${_fingerprint8(defaultSecret)})',
          ),
        ).length.equals(1);
        check(
          logs.where((l) => l == 'Disconnected client (unauthenticated)'),
        ).length.equals(1);

        // Raw secrets must never appear in any log line.
        for (final line in logs) {
          check(line).not((it) => it.contains(johnSecret));
          check(line).not((it) => it.contains(casterSecret));
          check(line).not((it) => it.contains(defaultSecret));
        }
      },
    );

    test(
      'WsRelayHandler.updateAuthenticator survives sync-throwing and async-rejecting closeWithCode and closes channel.sink',
      () async {
        final registry = SessionRegistry();
        addTearDown(registry.close);
        final handler = WsRelayHandler(
          registry: registry,
          authenticator: TokenAuthenticator.fromPolicies(
            casterPolicy: AllowDigestsRolePolicy({
              'sync-throw-caster': TokenAuthenticator.parseDigestOrPlaintext(
                'caster-sync-secret',
              ),
            }),
            clientPolicy: AllowDigestsRolePolicy({
              'async-throw-client': TokenAuthenticator.parseDigestOrPlaintext(
                'client-async-secret',
              ),
            }),
          ),
        );
        addTearDown(handler.close);

        final casterCtrl = StreamChannelController<Uint8List>();
        final casterSinkClosed = Completer<void>();
        final casterSub = casterCtrl.local.stream.listen(
          (_) {},
          onDone: casterSinkClosed.complete,
        );
        addTearDown(casterSub.cancel);
        handler.attachCasterChannel(
          casterCtrl.foreign,
          closeWithCode: (_, _) => throw StateError('sync closer boom'),
        );
        casterCtrl.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: 'caster-sync-secret'),
          ),
        );

        final clientCtrl = StreamChannelController<Uint8List>();
        final clientSinkClosed = Completer<void>();
        final clientSub = clientCtrl.local.stream.listen(
          (_) {},
          onDone: clientSinkClosed.complete,
        );
        addTearDown(clientSub.cancel);
        handler.attachClientChannel(
          clientCtrl.foreign,
          closeWithCode: (_, _) async => throw StateError('async closer boom'),
        );
        clientCtrl.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: 'client-async-secret'),
          ),
        );
        await pumpEventQueue();

        casterCtrl.local.sink.add(
          BufferFrameCodec.encode(
            RegisterSessionFrame(
              sessionId: SessionId('sess-sync-err'),
              title: 'zsh',
              cols: 80,
              rows: 24,
            ),
          ),
        );
        await pumpEventQueue();
        check(registry.sessions).length.equals(1);

        final evicted = await handler.updateAuthenticator(
          TokenAuthenticator.fromPolicies(
            casterPolicy: const DenyAllRolePolicy(),
            clientPolicy: const DenyAllRolePolicy(),
          ),
        );
        check(evicted).equals(2);
        check(registry.sessions).isEmpty();
        await Future.wait([
          casterSinkClosed.future,
          clientSinkClosed.future,
        ]).timeout(const Duration(seconds: 2));
      },
    );
  });

  group('CastServer live tokens.yaml reload and CLI startup guarantees', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('cast_tokens_reload_');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test(
      'malformed startup tokens.yaml exits 78 without leaking a bound socket',
      () async {
        final tokensPath = p.join(tempDir.path, 'tokens.yaml');
        await File(tokensPath).writeAsString('casters: "not-a-map"\n');

        // Find a free port, release it, then try starting CLI on that exact port.
        final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final freePort = probe.port;
        await probe.close();

        final err = StringBuffer();
        final code = await runServerCli(
          ['--port=$freePort', '--tokens-file=$tokensPath', '--no-web'],
          err: err,
          environment: const {},
          currentDirectory: tempDir,
        );
        check(code).equals(78);
        check(err.toString()).contains('Error:');

        // Verify the port was NOT leaked by binding it again immediately.
        final rebind = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          freePort,
        );
        await rebind.close();
      },
    );

    test(
      'supports atomic rename live reload, rotation eviction, fail-safe error retention, fail-closed empty map, and proxy-client preservation',
      () async {
        final tokensPath = p.join(tempDir.path, 'tokens.yaml');
        const caster1Secret = 'caster-one-secret';
        const caster2Secret = 'caster-two-secret';
        const client1Secret = 'client-one-secret';
        await File(tokensPath).writeAsString('''
casters:
  c1: $caster1Secret
  c2: $caster2Secret
clients:
  v1: $client1Secret
''');

        final logs = <String>[];
        final reloadTrigger = StreamController<void>.broadcast();
        addTearDown(reloadTrigger.close);

        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: 0,
            tokensFilePath: tokensPath,
          ),
          onLog: logs.add,
          tokenReloadSignals: reloadTrigger.stream,
        );
        addTearDown(server.close);

        // Connect c1, c2, and v1, waiting deterministically for AuthAcceptedFrame.
        final c1 = await connectCastWebSocket(server.casterUri);
        addTearDown(() => c1.sink.close());
        final c1Authed = Completer<void>();
        final c1Done = Completer<void>();
        final c1Sub = c1.stream.listen((b) {
          if (!c1Authed.isCompleted &&
              BufferFrameCodec.decode(b) is AuthAcceptedFrame) {
            c1Authed.complete();
          }
        }, onDone: c1Done.complete);
        addTearDown(c1Sub.cancel);
        c1.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: caster1Secret),
          ),
        );

        final c2 = await connectCastWebSocket(server.casterUri);
        addTearDown(() => c2.sink.close());
        final c2Inbox = <CastMessage>[];
        final c2Authed = Completer<void>();
        final c2Done = Completer<void>();
        final c2Sub = c2.stream.listen((b) {
          final msg = BufferFrameCodec.decode(b);
          c2Inbox.add(msg);
          if (!c2Authed.isCompleted && msg is AuthAcceptedFrame) {
            c2Authed.complete();
          }
        }, onDone: c2Done.complete);
        addTearDown(c2Sub.cancel);
        c2.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: caster2Secret),
          ),
        );

        final v1 = await connectCastWebSocket(server.clientUri);
        addTearDown(() => v1.sink.close());
        final v1Inbox = <CastMessage>[];
        final v1Authed = Completer<void>();
        final v1SessionRegistered = Completer<void>();
        final v1Done = Completer<void>();
        final v1Sub = v1.stream.listen((b) {
          final msg = BufferFrameCodec.decode(b);
          v1Inbox.add(msg);
          if (!v1Authed.isCompleted && msg is AuthAcceptedFrame) {
            v1Authed.complete();
          }
          if (!v1SessionRegistered.isCompleted &&
              msg is SessionDirectoryFrame &&
              msg.sessions.isNotEmpty) {
            v1SessionRegistered.complete();
          }
        }, onDone: v1Done.complete);
        addTearDown(v1Sub.cancel);
        v1.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: client1Secret),
          ),
        );

        await Future.wait([
          c1Authed.future,
          c2Authed.future,
          v1Authed.future,
        ]).timeout(const Duration(seconds: 3));
        check(c2Inbox).any((m) => m.isA<AuthAcceptedFrame>());
        check(v1Inbox).any((m) => m.isA<AuthAcceptedFrame>());

        // Register session on c1 so we observe immediate removal on eviction.
        c1.sink.add(
          BufferFrameCodec.encode(
            RegisterSessionFrame(
              sessionId: SessionId('c1-sess'),
              title: 'c1-shell',
              cols: 80,
              rows: 24,
            ),
          ),
        );
        await v1SessionRegistered.future.timeout(const Duration(seconds: 3));
        check(server.registry.sessions).length.equals(1);

        // 1. Atomic rename (tmp -> rename): remove c1, rotate c2 -> c2New, keep v1.
        const caster2Rotated = 'caster-two-rotated';
        await _atomicWrite(tokensPath, '''
casters:
  c2: $caster2Rotated
clients:
  v1: $client1Secret
''');
        // Wait for debounced file watcher (200ms) to reload automatically.
        await Future.wait([
          c1Done.future,
          c2Done.future,
        ]).timeout(const Duration(seconds: 3));
        await pumpEventQueue();
        check(v1Done.isCompleted).isFalse();
        check(server.registry.sessions).isEmpty();
        check(logs).any((l) => l.contains('Reloaded tokens file'));

        // Old c1 token is now rejected, new c2Rotated token succeeds.
        final oldC1 = await connectCastWebSocket(server.casterUri);
        addTearDown(() => oldC1.sink.close());
        final oldC1Frames = <CastMessage>[];
        final oldC1Done = Completer<void>();
        final oldC1Sub = oldC1.stream.listen(
          (b) => oldC1Frames.add(BufferFrameCodec.decode(b)),
          onDone: oldC1Done.complete,
        );
        addTearDown(oldC1Sub.cancel);
        oldC1.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: caster1Secret),
          ),
        );
        await oldC1Done.future.timeout(const Duration(seconds: 2));
        check(oldC1Frames).any(
          (m) => m
              .isA<ErrorFrame>()
              .has((e) => e.code, 'code')
              .equals('auth_failed'),
        );

        final newC2 = await connectCastWebSocket(server.casterUri);
        addTearDown(() => newC2.sink.close());
        final newC2Frames = <CastMessage>[];
        final newC2Authed = Completer<void>();
        final newC2Done = Completer<void>();
        final newC2Sub = newC2.stream.listen((b) {
          final msg = BufferFrameCodec.decode(b);
          newC2Frames.add(msg);
          if (!newC2Authed.isCompleted && msg is AuthAcceptedFrame) {
            newC2Authed.complete();
          }
        }, onDone: newC2Done.complete);
        addTearDown(newC2Sub.cancel);
        newC2.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: caster2Rotated),
          ),
        );
        await newC2Authed.future.timeout(const Duration(seconds: 3));
        check(newC2Frames).any((m) => m.isA<AuthAcceptedFrame>());

        // 2. Malformed edit keeps last-good authenticator active without kicking newC2 or v1.
        await _atomicWrite(tokensPath, 'casters: [bad');
        reloadTrigger.add(null);
        await pumpEventQueue();
        check(await server.reloadTokensFile()).isFalse();
        check(logs).any((l) => l.contains('keeping previous active tokens'));
        check(v1Done.isCompleted).isFalse();
        check(newC2Done.isCompleted).isFalse();

        // 3. Explicit empty casters: {} fails closed and evicts newC2, while v1 remains.
        await _atomicWrite(tokensPath, '''
casters: {}
clients:
  v1: $client1Secret
''');
        check(await server.reloadTokensFile()).isTrue();
        await newC2Done.future.timeout(const Duration(seconds: 3));
        check(
          server.handler.authenticator.policyFor(.caster),
        ).isA<DenyAllRolePolicy>();
        check(v1Done.isCompleted).isFalse();
      },
    );

    test(
      'runServerCli wires reloadSignal and logs POSIX permission warning for --tokens-file',
      () async {
        final tokensPath = p.join(tempDir.path, 'cli-tokens.yaml');
        await File(tokensPath).writeAsString('''
casters:
  c1: init-secret
clients:
  v1: client-secret
''');
        if (!Platform.isWindows) {
          await Process.run('chmod', ['644', tokensPath]);
        }

        final shutdown = StreamController<void>();
        final reloadSignal = StreamController<void>.broadcast();
        addTearDown(() async {
          await reloadSignal.close();
          if (!shutdown.isClosed) {
            shutdown.add(null);
            await shutdown.close();
          }
        });

        final outBuf = StringBuffer();
        final errBuf = StringBuffer();
        final outReady = Completer<void>();
        final reloaded = Completer<void>();
        final reloadFailed = Completer<void>();

        final cliFuture = runServerCli(
          ['--port=0', '--tokens-file=$tokensPath', '--no-web'],
          out: _WatchingSink(
            outBuf,
            onWrite: () {
              if (!outReady.isCompleted &&
                  outBuf.toString().contains('Listening on')) {
                outReady.complete();
              }
            },
          ),
          err: _WatchingSink(
            errBuf,
            onWrite: () {
              if (!reloaded.isCompleted &&
                  errBuf.toString().contains('Reloaded tokens file')) {
                reloaded.complete();
              }
              if (!reloadFailed.isCompleted &&
                  errBuf.toString().contains(
                    'keeping previous active tokens',
                  )) {
                reloadFailed.complete();
              }
            },
          ),
          shutdownSignal: shutdown.stream,
          reloadSignal: reloadSignal.stream,
          environment: const {},
          currentDirectory: tempDir,
        );

        await outReady.future.timeout(const Duration(seconds: 3));
        if (!Platform.isWindows) {
          check(errBuf.toString()).contains('permissive POSIX mode');
        }

        // Update file and trigger reload via injected SIGHUP seam.
        await _atomicWrite(tokensPath, '''
casters:
  c2: rotated-secret
clients:
  v1: client-secret
''');
        reloadSignal.add(null);
        await reloaded.future.timeout(const Duration(seconds: 3));

        // Delete file -> reload fails safely with warning and keeps server running.
        await File(tokensPath).delete();
        reloadSignal.add(null);
        await reloadFailed.future.timeout(const Duration(seconds: 3));
        check(errBuf.toString()).contains('keeping previous active tokens');

        shutdown.add(null);
        await shutdown.close();
        check(await cliFuture).equals(0);
      },
    );

    test(
      'keeps trustProxyClientAuth clients alive across reloads while evicting removed casters',
      () async {
        final tokensPath = p.join(tempDir.path, 'proxy-tokens.yaml');
        await File(tokensPath).writeAsString('''
casters:
  c1: caster-a
''');

        final reloadSignal = StreamController<void>.broadcast();
        addTearDown(reloadSignal.close);

        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: 0,
            tokensFilePath: tokensPath,
            trustProxyClientAuth: true,
          ),
          tokenReloadSignals: reloadSignal.stream,
        );
        addTearDown(server.close);

        final caster = await connectCastWebSocket(server.casterUri);
        addTearDown(() => caster.sink.close());
        final casterAuthed = Completer<void>();
        final casterDone = Completer<void>();
        final casterSub = caster.stream.listen((b) {
          if (!casterAuthed.isCompleted &&
              BufferFrameCodec.decode(b) is AuthAcceptedFrame) {
            casterAuthed.complete();
          }
        }, onDone: casterDone.complete);
        addTearDown(casterSub.cancel);
        caster.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: 'caster-a'),
          ),
        );

        final proxyClient = await connectCastWebSocket(server.clientUri);
        addTearDown(() => proxyClient.sink.close());
        final clientAuthed = Completer<void>();
        final clientDone = Completer<void>();
        final clientInbox = <CastMessage>[];
        final clientSub = proxyClient.stream.listen((b) {
          final msg = BufferFrameCodec.decode(b);
          clientInbox.add(msg);
          if (!clientAuthed.isCompleted && msg is AuthAcceptedFrame) {
            clientAuthed.complete();
          }
        }, onDone: clientDone.complete);
        addTearDown(clientSub.cancel);
        proxyClient.sink.add(
          BufferFrameCodec.encode(const AuthFrame(role: .client, token: '')),
        );
        await Future.wait([
          casterAuthed.future,
          clientAuthed.future,
        ]).timeout(const Duration(seconds: 3));
        check(clientInbox).any((m) => m.isA<AuthAcceptedFrame>());

        // Reload with a different caster token -> caster evicted, proxy client stays alive!
        await _atomicWrite(tokensPath, '''
casters:
  c2: caster-b
''');
        reloadSignal.add(null);
        await casterDone.future.timeout(const Duration(seconds: 2));
        await pumpEventQueue();
        check(clientDone.isCompleted).isFalse();
      },
    );

    test(
      'never leaks raw YAML secrets or !tags in startup errors or reload logs',
      () async {
        final tokensPath = p.join(tempDir.path, 'secret-leak.yaml');

        // 1. Startup syntax error with plaintext secret + unquoted !tag.
        await File(tokensPath).writeAsString('''
casters:
  a: startup-secret-plaintext
  b: [unclosed
''');
        final startupErr1 = StringBuffer();
        final exit1 = await runServerCli(
          ['--port=0', '--tokens-file=$tokensPath', '--no-web'],
          err: startupErr1,
          environment: const {},
          currentDirectory: tempDir,
        );
        check(exit1).equals(78);
        check(startupErr1.toString()).contains('Invalid YAML syntax');
        check(
          startupErr1.toString(),
        ).not((s) => s.contains('startup-secret-plaintext'));

        await File(tokensPath).writeAsString('''
casters:
  a: !!startup-secret-tag
''');
        final startupErr2 = StringBuffer();
        final exit2 = await runServerCli(
          ['--port=0', '--tokens-file=$tokensPath', '--no-web'],
          err: startupErr2,
          environment: const {},
          currentDirectory: tempDir,
        );
        check(exit2).equals(78);
        check(startupErr2.toString()).contains('Invalid YAML syntax');
        check(
          startupErr2.toString(),
        ).not((s) => s.contains('startup-secret-tag'));

        // 2. Live reload syntax error and !tag never appear in CastServer logs.
        await File(tokensPath).writeAsString('casters:\n  a: initial-secret\n');
        final logs = <String>[];
        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: 0,
            tokensFilePath: tokensPath,
          ),
          onLog: logs.add,
        );
        addTearDown(server.close);

        await File(tokensPath).writeAsString('''
casters:
  a: reload-secret-plaintext
  b: [unclosed
''');
        check(await server.reloadTokensFile()).isFalse();

        await File(tokensPath).writeAsString('''
casters:
  a: !!reload-secret-tag
''');
        check(await server.reloadTokensFile()).isFalse();

        await File(tokensPath).writeAsString('''
casters:
  a: !reload-single-bang-secret
''');
        check(await server.reloadTokensFile()).isFalse();

        check(logs).any((l) => l.contains('Failed to reload tokens file'));
        for (final line in logs) {
          check(line).not((l) => l.contains('reload-secret-plaintext'));
          check(line).not((l) => l.contains('reload-secret-tag'));
          check(line).not((l) => l.contains('reload-single-bang-secret'));
          check(line).not((l) => l.contains('[unclosed'));
        }
      },
    );

    test(
      'CastServer.bind closes bound HttpServer if watcher startup fails and CastServer.close() memoizes concurrent calls',
      () async {
        final tokensPath = p.join(tempDir.path, 'tokens.yaml');
        await File(tokensPath).writeAsString('casters:\n  a: tok-a\n');

        final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final freePort = probe.port;
        await probe.close();

        // Already-listened single-subscription stream forces reloadSignals.listen to throw.
        final singleSub = StreamController<void>();
        addTearDown(singleSub.close);
        final existingSub = singleSub.stream.listen((_) {});
        addTearDown(existingSub.cancel);

        await check(
          CastServer.bind(
            ServerConfig(
              host: InternetAddress.loopbackIPv4,
              port: freePort,
              tokensFilePath: tokensPath,
            ),
            tokenReloadSignals: singleSub.stream,
          ),
        ).throws<StateError>();

        // Bound port must be immediately re-bindable (not leaked).
        final rebind = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          freePort,
        );
        await rebind.close();

        // Concurrent CastServer.close() calls share the same shutdown future.
        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: freePort,
            tokensFilePath: tokensPath,
          ),
        );
        final closeFuture1 = server.close();
        final closeFuture2 = server.close();
        await Future.wait([closeFuture1, closeFuture2]);
        final rebindAfterClose = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          freePort,
        );
        await rebindAfterClose.close();
      },
    );

    test(
      'commenting out the last caster on live reload evicts it with 1008 and rejects reconnects',
      () async {
        final tokensPath = p.join(tempDir.path, 'tokens.yaml');
        const casterSecret = 'last-caster-secret';
        const clientSecret = 'keep-client-secret';
        await File(tokensPath).writeAsString('''
casters:
  c1: $casterSecret
clients:
  v1: $clientSecret
''');

        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: 0,
            tokensFilePath: tokensPath,
          ),
        );
        addTearDown(server.close);

        final casterWs = await WebSocket.connect('${server.casterUri}');
        addTearDown(casterWs.close);
        final casterAuthed = Completer<void>();
        final casterDone = Completer<void>();
        casterWs.listen((raw) {
          if (raw is List<int> &&
              !casterAuthed.isCompleted &&
              BufferFrameCodec.decode(Uint8List.fromList(raw))
                  is AuthAcceptedFrame) {
            casterAuthed.complete();
          }
        }, onDone: casterDone.complete);
        casterWs.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: casterSecret),
          ),
        );

        final clientWs = await connectCastWebSocket(server.clientUri);
        addTearDown(() => clientWs.sink.close());
        final clientAuthed = Completer<void>();
        final clientDone = Completer<void>();
        final clientSub = clientWs.stream.listen((b) {
          if (!clientAuthed.isCompleted &&
              BufferFrameCodec.decode(b) is AuthAcceptedFrame) {
            clientAuthed.complete();
          }
        }, onDone: clientDone.complete);
        addTearDown(clientSub.cancel);
        clientWs.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: clientSecret),
          ),
        );

        await Future.wait([
          casterAuthed.future,
          clientAuthed.future,
        ]).timeout(const Duration(seconds: 3));

        // Comment out the last caster (bare `casters:` followed by comment).
        await _atomicWrite(tokensPath, '''
casters:
  # c1: $casterSecret
clients:
  v1: $clientSecret
''');

        await casterDone.future.timeout(const Duration(seconds: 3));
        check(casterWs.closeCode).equals(1008);
        check(casterWs.closeReason).equals('Token revoked');
        check(clientDone.isCompleted).isFalse();
        check(
          server.handler.authenticator.policyFor(.caster),
        ).isA<DenyAllRolePolicy>();

        // Reconnect attempt with the commented-out caster token is rejected.
        final reconnect = await connectCastWebSocket(server.casterUri);
        addTearDown(() => reconnect.sink.close());
        final reconnectFrames = <CastMessage>[];
        final reconnectDone = Completer<void>();
        final reconnectSub = reconnect.stream.listen(
          (b) => reconnectFrames.add(BufferFrameCodec.decode(b)),
          onDone: reconnectDone.complete,
        );
        addTearDown(reconnectSub.cancel);
        reconnect.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: casterSecret),
          ),
        );
        await reconnectDone.future.timeout(const Duration(seconds: 2));
        check(reconnectFrames).any(
          (m) => m
              .isA<ErrorFrame>()
              .has((e) => e.code, 'code')
              .equals('auth_failed'),
        );
      },
    );

    test(
      'CastServer reloads and evicts peers with 1008 on Kubernetes-style ..data symlink swap',
      () async {
        final mountDir = Directory(p.join(tempDir.path, 'k8s-mount'));
        final v1Dir = Directory(p.join(mountDir.path, '..v1'));
        final v2Dir = Directory(p.join(mountDir.path, '..v2'));
        await [
          mountDir.create(),
          v1Dir.create(recursive: true),
          v2Dir.create(recursive: true),
        ].wait;

        await File(p.join(v1Dir.path, 'tokens.yaml')).writeAsString('''
casters:
  c1: k8s-secret-v1
''');
        await File(p.join(v2Dir.path, 'tokens.yaml')).writeAsString('''
casters:
  c2: k8s-secret-v2
''');

        final dataLink = Link(p.join(mountDir.path, '..data'));
        await dataLink.create('..v1');
        final tokensLink = Link(p.join(mountDir.path, 'tokens.yaml'));
        await tokensLink.create('..data/tokens.yaml');

        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: 0,
            tokensFilePath: tokensLink.path,
          ),
        );
        addTearDown(server.close);

        final v1Ws = await WebSocket.connect('${server.casterUri}');
        addTearDown(v1Ws.close);
        final v1Authed = Completer<void>();
        final v1Done = Completer<void>();
        v1Ws.listen((raw) {
          if (raw is List<int> &&
              !v1Authed.isCompleted &&
              BufferFrameCodec.decode(Uint8List.fromList(raw))
                  is AuthAcceptedFrame) {
            v1Authed.complete();
          }
        }, onDone: v1Done.complete);
        v1Ws.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: 'k8s-secret-v1'),
          ),
        );
        await v1Authed.future.timeout(const Duration(seconds: 3));

        // Atomic Kubernetes ..data_tmp -> ..data symlink swap.
        final tmpDataLink = Link(p.join(mountDir.path, '..data_tmp'));
        await tmpDataLink.create('..v2');
        await tmpDataLink.rename(dataLink.path);

        await v1Done.future.timeout(const Duration(seconds: 3));
        check(v1Ws.closeCode).equals(1008);

        // New v2 token works immediately after symlink swap.
        final v2Channel = await connectCastWebSocket(server.casterUri);
        addTearDown(() => v2Channel.sink.close());
        final v2Authed = Completer<void>();
        final v2Sub = v2Channel.stream.listen((b) {
          if (!v2Authed.isCompleted &&
              BufferFrameCodec.decode(b) is AuthAcceptedFrame) {
            v2Authed.complete();
          }
        });
        addTearDown(v2Sub.cancel);
        v2Channel.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: 'k8s-secret-v2'),
          ),
        );
        await v2Authed.future.timeout(const Duration(seconds: 3));
      },
      testOn: 'posix',
    );

    test(
      'CastServer reloads and evicts peers with 1008 when cross-directory symlink target is edited',
      () async {
        final linkDir = Directory(p.join(tempDir.path, 'link-dir'));
        final targetDir = Directory(p.join(tempDir.path, 'target-dir'));
        await [linkDir.create(), targetDir.create()].wait;

        final realTarget = File(p.join(targetDir.path, 'real_tokens.yaml'));
        await realTarget.writeAsString('''
casters:
  c1: cross-secret-v1
''');
        final linkPath = p.join(linkDir.path, 'tokens.yaml');
        await Link(linkPath).create(realTarget.path);

        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: 0,
            tokensFilePath: linkPath,
          ),
        );
        addTearDown(server.close);

        final v1Ws = await WebSocket.connect('${server.casterUri}');
        addTearDown(v1Ws.close);
        final v1Authed = Completer<void>();
        final v1Done = Completer<void>();
        v1Ws.listen((raw) {
          if (raw is List<int> &&
              !v1Authed.isCompleted &&
              BufferFrameCodec.decode(Uint8List.fromList(raw))
                  is AuthAcceptedFrame) {
            v1Authed.complete();
          }
        }, onDone: v1Done.complete);
        v1Ws.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: 'cross-secret-v1'),
          ),
        );
        await v1Authed.future.timeout(const Duration(seconds: 3));

        // Edit target in targetDir via atomic rename without touching linkDir.
        await _atomicWrite(realTarget.path, '''
casters:
  c2: cross-secret-v2
''');

        await v1Done.future.timeout(const Duration(seconds: 3));
        check(v1Ws.closeCode).equals(1008);

        final v2Channel = await connectCastWebSocket(server.casterUri);
        addTearDown(() => v2Channel.sink.close());
        final v2Authed = Completer<void>();
        final v2Sub = v2Channel.stream.listen((b) {
          if (!v2Authed.isCompleted &&
              BufferFrameCodec.decode(b) is AuthAcceptedFrame) {
            v2Authed.complete();
          }
        });
        addTearDown(v2Sub.cancel);
        v2Channel.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: 'cross-secret-v2'),
          ),
        );
        await v2Authed.future.timeout(const Duration(seconds: 3));
      },
      testOn: 'posix',
    );

    test(
      'CastServer.close() closes peers, registry, and both HTTP servers even when tokens watcher close throws',
      () async {
        final tokensPath = p.join(tempDir.path, 'teardown-tokens.yaml');
        await File(tokensPath).writeAsString('casters:\n  c1: tok-1\n');
        final acmeWebroot = Directory(p.join(tempDir.path, 'acme'));
        await acmeWebroot.create();

        final probe1 = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final probe2 = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final mainPort = probe1.port;
        final challengePort = probe2.port;
        await [probe1.close(), probe2.close()].wait;

        final failingSignalStream = _FailOnCancelStream(
          StreamController<void>.broadcast().stream,
        );
        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: mainPort,
            tokensFilePath: tokensPath,
            acmeWebroot: acmeWebroot.path,
            httpChallengePort: challengePort,
          ),
          tokenReloadSignals: failingSignalStream,
        );

        final caster = await connectCastWebSocket(server.casterUri);
        addTearDown(() => caster.sink.close());
        final casterAuthed = Completer<void>();
        final casterRegistered = Completer<void>();
        final casterDone = Completer<void>();
        final casterSub = caster.stream.listen((b) {
          final frame = BufferFrameCodec.decode(b);
          if (!casterAuthed.isCompleted && frame is AuthAcceptedFrame) {
            casterAuthed.complete();
          } else if (!casterRegistered.isCompleted &&
              frame is SubscriberCountFrame) {
            casterRegistered.complete();
          }
        }, onDone: casterDone.complete);
        addTearDown(casterSub.cancel);
        caster.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: 'tok-1'),
          ),
        );
        await casterAuthed.future.timeout(const Duration(seconds: 3));

        caster.sink.add(
          BufferFrameCodec.encode(
            RegisterSessionFrame(
              sessionId: SessionId('teardown-sess'),
              title: 'zsh',
              cols: 80,
              rows: 24,
            ),
          ),
        );
        await casterRegistered.future.timeout(const Duration(seconds: 2));
        check(server.registry.sessions).length.equals(1);

        // tokensWatcher.close() throws from failingSignalStream's cancel(),
        // yet handler, registry, and both HTTP servers must still be closed.
        await check(
          server.close(),
        ).throws<ParallelWaitError<List<void>, List<AsyncError?>>>();
        await casterDone.future.timeout(const Duration(seconds: 2));
        check(server.registry.sessions).isEmpty();

        final rebindMain = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          mainPort,
        );
        final rebindChallenge = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          challengePort,
        );
        await [rebindMain.close(), rebindChallenge.close()].wait;
      },
    );
  });
}

final class _FailOnCancelStream extends Stream<void> {
  final Stream<void> _delegate;

  _FailOnCancelStream(this._delegate);

  @override
  StreamSubscription<void> listen(
    void Function(void event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final inner = _delegate.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
    return _FailOnCancelSubscription(inner);
  }
}

final class _FailOnCancelSubscription implements StreamSubscription<void> {
  final StreamSubscription<void> _inner;

  _FailOnCancelSubscription(this._inner);

  @override
  Future<E> asFuture<E>([E? futureValue]) => _inner.asFuture<E>(futureValue);

  @override
  Future<void> cancel() async {
    await _inner.cancel();
    throw StateError('signal cancel failed');
  }

  @override
  bool get isPaused => _inner.isPaused;

  @override
  void onData(void Function(void data)? handleData) =>
      _inner.onData(handleData);

  @override
  void onDone(void Function()? handleDone) => _inner.onDone(handleDone);

  @override
  void onError(Function? handleError) => _inner.onError(handleError);

  @override
  void pause([Future<void>? resumeSignal]) => _inner.pause(resumeSignal);

  @override
  void resume() => _inner.resume();
}

final class _ThrowOnceStream extends Stream<void> {
  final Stream<void> _delegate;
  var _thrown = false;

  _ThrowOnceStream(this._delegate);

  @override
  StreamSubscription<void> listen(
    void Function(void event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    if (!_thrown) {
      _thrown = true;
      throw StateError('signal listen failed');
    }
    return _delegate.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

final class _WatchingSink implements StringSink {
  final StringBuffer _buffer;
  final void Function() onWrite;

  _WatchingSink(this._buffer, {required this.onWrite});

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
