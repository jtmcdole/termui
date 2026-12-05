import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:pty2/pty2.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
import 'package:termui_caster_cli/termui_caster_cli.dart';
import 'package:test/test.dart';

String _resolveCasterBinPath() {
  final candidates = <String>[
    Platform.script.resolve('../bin/termui_cast.dart').toFilePath(),
    '${Directory.current.path}/bin/termui_cast.dart',
    '${Directory.current.path}/apps/termui_cast/caster_cli/bin/termui_cast.dart',
  ];
  return candidates.firstWhere(
    (p) => File(p).existsSync(),
    orElse: () => candidates.first,
  );
}

Future<StreamChannel<Uint8List>> _openAcceptingChannel(
  Completer<void> registered,
) async {
  final ctrl = StreamChannelController<Uint8List>();
  ctrl.foreign.stream.listen((raw) {
    switch (BufferFrameCodec.decode(raw)) {
      case AuthFrame():
        ctrl.foreign.sink.add(
          BufferFrameCodec.encode(const AuthAcceptedFrame(role: .caster)),
        );
      case RegisterSessionFrame():
        if (!registered.isCompleted) registered.complete();
      default:
        break;
    }
  });
  return ctrl.local;
}

final class _BrokenIoSink implements IOSink {
  final Completer<void> _doneCompleter = Completer<void>();
  bool flushThrows = false;
  int writelnCalls = 0;

  @override
  Encoding encoding = utf8;

  void failDone(Object error) {
    if (!_doneCompleter.isCompleted) _doneCompleter.completeError(error);
  }

  @override
  Future<void> get done => _doneCompleter.future;

  @override
  Future<void> flush() async {
    if (flushThrows) {
      throw const FileSystemException('writeFrom failed', '');
    }
  }

  @override
  Future<void> close() async {}

  @override
  void add(List<int> data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  void write(Object? object) {}

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {}

  @override
  void writeCharCode(int charCode) {}

  @override
  void writeln([Object? object = '']) {
    writelnCalls++;
  }
}

final class _FakePty implements PtySession {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCode = Completer<int>();

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void writeBytes(Uint8List data) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  bool kill([ProcessSignal signal = .sigterm]) {
    if (!_exitCode.isCompleted) _exitCode.complete(0);
    unawaited(_output.close());
    return true;
  }
}

Future<void> _waitForSessionAndText(
  CastServer server,
  String clientToken,
  SessionId sessionId,
  String expectedText, {
  required String inputToExit,
}) async {
  final viewer = await connectCastWebSocket(server.clientUri);
  addTearDown(viewer.sink.close);

  final sessionRegistered = Completer<void>();
  final outputSeen = Completer<void>();
  final sessionClosed = Completer<void>();
  final textBuffer = StringBuffer();

  viewer.stream.listen((raw) {
    switch (BufferFrameCodec.decode(raw)) {
      case SessionDirectoryFrame(:final sessions):
        final hasTarget = sessions.any((s) => s.id == sessionId);
        if (hasTarget && !sessionRegistered.isCompleted) {
          sessionRegistered.complete();
        } else if (!hasTarget &&
            sessionRegistered.isCompleted &&
            !sessionClosed.isCompleted) {
          sessionClosed.complete();
        }
      case BufferSnapshotFrame(:final snapshot):
        textBuffer.write(snapshot.characters.join());
        if (!outputSeen.isCompleted && '$textBuffer'.contains(expectedText)) {
          outputSeen.complete();
        }
      case BufferDeltaFrame(:final delta):
        for (final run in delta.runs) {
          textBuffer.write(run.characters.join());
        }
        if (!outputSeen.isCompleted && '$textBuffer'.contains(expectedText)) {
          outputSeen.complete();
        }
      default:
        break;
    }
  });

  viewer.sink.add(
    BufferFrameCodec.encode(AuthFrame(role: .client, token: clientToken)),
  );

  await sessionRegistered.future.timeout(const Duration(seconds: 30));
  viewer.sink.add(
    BufferFrameCodec.encode(
      SubscribeSessionFrame(sessionId: sessionId, cols: 80, rows: 24),
    ),
  );
  await outputSeen.future.timeout(const Duration(seconds: 10));

  viewer.sink.add(
    BufferFrameCodec.encode(
      InputFrame(
        sessionId: sessionId,
        data: Uint8List.fromList(utf8.encode(inputToExit)),
      ),
    ),
  );
  await sessionClosed.future.timeout(const Duration(seconds: 15));
}

void main() {
  group('termui_cast --daemon config and silent child mode', () {
    test(
      'CasterConfig.fromArgs parses --daemon and defaults keepAliveOnHup on',
      () {
        final cfg = CasterConfig.fromArgs(<String>[
          '--daemon',
          '--',
          '/bin/sh',
        ]);
        check(cfg).isNotNull();
        check(cfg!.keepAliveOnHup).isTrue();

        final overridden = CasterConfig.fromArgs(<String>[
          '--daemon',
          '--no-keep-alive-on-hup',
          '--',
          '/bin/sh',
        ]);
        check(overridden).isNotNull();
        check(overridden!.daemon).isTrue();
        check(overridden.keepAliveOnHup).isFalse();

        final direct = CasterConfig(
          sessionId: const SessionId('direct-daemon'),
          title: 'shell',
          daemon: true,
          command: const <String>['/bin/sh'],
        );
        check(direct.daemon).isTrue();
        check(direct.keepAliveOnHup).isTrue();
      },
    );

    test(
      'resolveDaemonCommand handles compiled binaries, dart scripts, snapshots, and non-file URIs',
      () {
        final args = <String>[
          '--daemon',
          '--title',
          '--daemon',
          '--',
          '/bin/sh',
          '--daemon',
        ];

        final compiledPosix = resolveDaemonCommand(
          args,
          resolvedExecutable: '/opt/termui_cast/bin/termui_cast',
          script: Uri.file('/opt/termui_cast/bin/termui_cast', windows: false),
          isWindows: false,
        );
        check(
          compiledPosix.executable,
        ).equals('/opt/termui_cast/bin/termui_cast');
        check(compiledPosix.arguments).deepEquals(args);

        final compiledWindows = resolveDaemonCommand(
          args,
          resolvedExecutable: r'C:\Tools\termui_cast.exe',
          script: Uri.file(r'c:\tools\termui_cast.exe', windows: true),
          isWindows: true,
        );
        check(compiledWindows.executable).equals(r'C:\Tools\termui_cast.exe');
        check(compiledWindows.arguments).deepEquals(args);

        final dartScript = resolveDaemonCommand(
          args,
          resolvedExecutable: '/usr/local/bin/dart',
          script: Uri.file('/repo/bin/termui_cast.dart', windows: false),
          executableArguments: const <String>[],
          isWindows: false,
        );
        check(dartScript.executable).equals('/usr/local/bin/dart');
        check(
          dartScript.arguments,
        ).deepEquals(<String>['run', '/repo/bin/termui_cast.dart', ...args]);

        final dartWithPackages = resolveDaemonCommand(
          args,
          resolvedExecutable: '/usr/local/bin/dart',
          script: Uri.file('/repo/bin/termui_cast.dart', windows: false),
          executableArguments: const <String>['--packages=/repo/pkg.json'],
          isWindows: false,
        );
        check(dartWithPackages.executable).equals('/usr/local/bin/dart');
        check(dartWithPackages.arguments).deepEquals(<String>[
          '--packages=/repo/pkg.json',
          '/repo/bin/termui_cast.dart',
          ...args,
        ]);

        final snapshot = resolveDaemonCommand(
          args,
          resolvedExecutable: '/usr/local/bin/dart',
          script: Uri.file('/cache/termui_cast.snapshot', windows: false),
          executableArguments: const <String>['--enable-asserts'],
          isWindows: false,
        );
        check(snapshot.executable).equals('/usr/local/bin/dart');
        check(snapshot.arguments).deepEquals(<String>[
          '--enable-asserts',
          '/cache/termui_cast.snapshot',
          ...args,
        ]);

        final nonFile = resolveDaemonCommand(
          args,
          resolvedExecutable: '/opt/termui_cast/bin/termui_cast',
          script: Uri.parse(
            'data:application/dart;charset=utf-8,void main(){}',
          ),
          isWindows: false,
        );
        check(nonFile.executable).equals('/opt/termui_cast/bin/termui_cast');
        check(nonFile.arguments).deepEquals(args);
      },
    );

    test(
      'runCasterCli spawns detached child with verbatim args and env sentinel, and reports spawn errors',
      () async {
        final rawArgs = <String>[
          '--daemon',
          '--title',
          '--daemon',
          '--',
          '/bin/sh',
          '--daemon',
        ];
        String? capturedExec;
        List<String>? capturedArgs;
        Map<String, String>? capturedEnv;
        final outBuf = StringBuffer();
        final errBuf = StringBuffer();

        final code = await runCasterCli(
          rawArgs,
          out: outBuf,
          err: errBuf,
          environment: const <String, String>{
            'TERMUI_CAST_CASTER_TOKEN': 'tok-123',
          },
          daemonSpawner: (executable, arguments, {required environment}) async {
            capturedExec = executable;
            capturedArgs = arguments;
            capturedEnv = environment;
            return 4242;
          },
        );

        check(code).equals(0);
        check('$outBuf').isEmpty();
        check('$errBuf').isEmpty();
        check(capturedExec).isNotNull();
        check(capturedArgs).isNotNull();
        check(
          capturedArgs!.sublist(capturedArgs!.length - rawArgs.length),
        ).deepEquals(rawArgs);
        check(capturedEnv).isNotNull();
        check(capturedEnv![daemonChildEnvVar]).equals('1');
        check(capturedEnv!['TERMUI_CAST_CASTER_TOKEN']).equals('tok-123');

        final failErr = StringBuffer();
        final failCode = await runCasterCli(
          rawArgs,
          out: StringBuffer(),
          err: failErr,
          environment: const <String, String>{},
          daemonSpawner: (_, _, {required environment}) async {
            throw const ProcessException(
              'termui_cast',
              <String>[],
              'spawn boom',
            );
          },
        );
        check(failCode).equals(70);
        check('$failErr').contains('failed to start daemon');
      },
    );

    test(
      'runCasterCli validates --help and invalid args before daemonizing',
      () async {
        Future<int> failIfSpawned(
          String _,
          List<String> _, {
          required Map<String, String> environment,
        }) => throw StateError('daemonSpawner must not be called');

        final helpOut = StringBuffer();
        final helpErr = StringBuffer();
        final helpCode = await runCasterCli(
          <String>['--daemon', '--help'],
          out: helpOut,
          err: helpErr,
          daemonSpawner: failIfSpawned,
        );
        check(helpCode).equals(0);
        check('$helpOut').contains('--daemon');
        check('$helpErr').isEmpty();

        final badOut = StringBuffer();
        final badErr = StringBuffer();
        final badCode = await runCasterCli(
          <String>['--daemon', '--server', 'ftp://bad', '--', '/bin/sh'],
          out: badOut,
          err: badErr,
          daemonSpawner: failIfSpawned,
        );
        check(badCode).equals(64);
        check('$badErr').isNotEmpty();
      },
    );

    test(
      'daemon child suppresses all log output including warnings and IAP errors',
      () async {
        final outBuf = StringBuffer();
        final errBuf = StringBuffer();
        final registered = Completer<void>();
        final checkInCtrl = StreamController<void>.broadcast();
        final shutdownCtrl = StreamController<void>.broadcast();
        addTearDown(checkInCtrl.close);
        addTearDown(shutdownCtrl.close);

        final failingSigner = IapJwtSigner(
          serviceAccount: 'caster@proj.iam.gserviceaccount.com',
          targetAudienceUrl: 'https://relay.example.com/v1/caster',
          processRunner: (_, _) async => ProcessResult(1, 1, '', 'denied'),
        );

        final cliFuture = runCasterCli(
          <String>[
            '--daemon',
            '--server',
            'wss://relay.example.com/v1/caster',
            '--token',
            'cli-secret-warning-trigger',
            '--iap-service-account',
            'caster@proj.iam.gserviceaccount.com',
            '--session-id',
            'silent-daemon-child',
            '--',
            '/bin/sh',
          ],
          out: outBuf,
          err: errBuf,
          environment: const <String, String>{'TERMUI_CAST_DAEMONIZED': '1'},
          iapSigner: failingSigner,
          checkInSignal: checkInCtrl.stream,
          shutdownSignal: shutdownCtrl.stream,
          ptyStarter: (_) async => _FakePty(),
          channelOpener: () => _openAcceptingChannel(registered),
        );

        await registered.future.timeout(const Duration(seconds: 5));
        checkInCtrl.add(null);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        shutdownCtrl.add(null);
        final code = await cliFuture.timeout(const Duration(seconds: 5));

        check(code).equals(-1);
        check('$outBuf').isEmpty();
        check('$errBuf').isEmpty();

        // Contrast: non-daemon mode emits warnings, IAP errors, and PTY startup errors.
        final fgErr = StringBuffer();
        final fgCode = await runCasterCli(
          <String>[
            '--server',
            'wss://relay.example.com/v1/caster',
            '--token',
            'cli-secret-warning-trigger',
            '--iap-service-account',
            'caster@proj.iam.gserviceaccount.com',
            '--',
            '/bin/sh',
          ],
          out: StringBuffer(),
          err: fgErr,
          environment: const <String, String>{},
          iapSigner: failingSigner,
          checkInSignal: checkInCtrl.stream,
          shutdownSignal: shutdownCtrl.stream,
          ptyStarter: (_) async => throw StateError('pty boom'),
        );
        check(fgCode).equals(70);
        check('$fgErr').contains('warning:');
        check('$fgErr').contains('IAP token pre-warm failed');
        check('$fgErr').contains('pty boom');
      },
    );

    test(
      'runCasterCli absorbs async IOSink.done and flush errors without crashing',
      () async {
        final asyncBrokenOut = _BrokenIoSink()
          ..failDone(const FileSystemException('EIO', ''));
        final flushBrokenErr = _BrokenIoSink()..flushThrows = true;

        final code = await runCasterCli(
          <String>['--help'],
          out: asyncBrokenOut,
          err: flushBrokenErr,
        );
        check(code).equals(0);
      },
    );
  });

  group('termui_cast live POSIX daemon and revoked-stderr resilience', () {
    test(
      '--daemon detaches immediately with no output and survives closing the launching PTY',
      () async {
        final server = await CastServer.bind(
          ServerConfig(
            port: 0,
            casterToken: 'daemon-caster-tok',
            clientToken: 'daemon-client-tok',
          ),
        );
        addTearDown(server.close);

        final tempDir = Directory.systemTemp.createTempSync('termui_daemon_');
        final pidFile = File('${tempDir.path}/child.pid');
        addTearDown(() {
          if (pidFile.existsSync()) {
            final childPid = int.tryParse(pidFile.readAsStringSync().trim());
            if (childPid != null) Process.killPid(childPid, .sigkill);
          }
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final packageConfig = await Isolate.packageConfig;
        check(packageConfig).isNotNull();

        final ptyOutput = StringBuffer();
        final pty = PseudoTerminal.start(
          Platform.resolvedExecutable,
          <String>[
            '--packages=${packageConfig!.toFilePath()}',
            _resolveCasterBinPath(),
            '--daemon',
            '--server',
            '${server.casterUri}',
            '--token',
            'daemon-caster-tok',
            '--session-id',
            'daemon-live-e2e',
            '--',
            '/bin/sh',
            '-c',
            'printf "%d\\n" "\$\$" > "${pidFile.path}"; printf "DAEMON_ALIVE\\n"; read line',
          ],
          environment: <String, String>{
            ...Platform.environment,
            'TERMUI_CAST_SERVER_URL': '',
            'TERMUI_CAST_CASTER_TOKEN': '',
            'TERMUI_CAST_IAP_SERVICE_ACCOUNT': '',
            'TERMUI_CAST_IAP_KEY_FILE': '',
          },
        );
        final outSub = pty.out.listen(ptyOutput.write);
        addTearDown(outSub.cancel);

        // Parent must return immediately with exit code 0 and zero log output.
        final parentExit = await pty.exitCode.timeout(
          const Duration(seconds: 30),
        );
        // Simulate closing the terminal tab immediately after parent exits.
        pty.kill();

        check(parentExit, because: 'ptyOutput=$ptyOutput').equals(0);
        check('$ptyOutput'.trim()).isEmpty();

        // Detached daemon must still register, render output, and exit cleanly on input.
        await _waitForSessionAndText(
          server,
          'daemon-client-tok',
          const SessionId('daemon-live-e2e'),
          'DAEMON_ALIVE',
          inputToExit: 'DONE\n',
        );
      },
      testOn: 'posix',
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'non-daemon subprocess survives writing to a closed stderr pipe on SIGHUP',
      () async {
        final server = await CastServer.bind(
          ServerConfig(
            port: 0,
            casterToken: 'pipe-caster-tok',
            clientToken: 'pipe-client-tok',
          ),
        );
        addTearDown(server.close);

        final packageConfig = await Isolate.packageConfig;
        check(packageConfig).isNotNull();

        final proc = await Process.start(
          Platform.resolvedExecutable,
          <String>[
            '--packages=${packageConfig!.toFilePath()}',
            _resolveCasterBinPath(),
            '--server',
            '${server.casterUri}',
            '--keep-alive-on-hup',
            '--session-id',
            'closed-stderr-e2e',
            '--',
            '/bin/sh',
            '-c',
            'printf "PIPE_READY\\n"; read line',
          ],
          environment: const <String, String>{
            'TERMUI_CAST_SERVER_URL': '',
            'TERMUI_CAST_CASTER_TOKEN': 'pipe-caster-tok',
            'TERMUI_CAST_IAP_SERVICE_ACCOUNT': '',
            'TERMUI_CAST_IAP_KEY_FILE': '',
          },
        );
        addTearDown(proc.kill);
        unawaited(proc.stdout.drain<void>());

        // Wait until caster has registered session (SIGHUP handler is active), then close stderr pipe.
        final stderrLines = <String>[];
        final registeredSeen = Completer<void>();
        final stderrSub = proc.stderr
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              stderrLines.add(line);
              if (!registeredSeen.isCompleted &&
                  line.contains('Registered session ')) {
                registeredSeen.complete();
              }
            });
        unawaited(
          proc.exitCode.then((code) {
            if (!registeredSeen.isCompleted) {
              registeredSeen.completeError(
                StateError(
                  'termui_cast exited early ($code): ${stderrLines.join(' | ')}',
                ),
              );
            }
          }),
        );
        await registeredSeen.future.timeout(const Duration(seconds: 30));
        await stderrSub.cancel();

        // Trigger SIGHUP check-in, which logs to the now-broken stderr pipe.
        check(Process.killPid(proc.pid, .sighup)).isTrue();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        // Second SIGHUP ensures a write lands after pipe teardown.
        check(Process.killPid(proc.pid, .sighup)).isTrue();
        final earlyExit = await proc.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () => -999,
        );
        check(
          earlyExit,
          because:
              'termui_cast must not crash when writing to a broken stderr pipe',
        ).equals(-999);

        // Process must still be alive, stream output, and exit 0 on child completion.
        await _waitForSessionAndText(
          server,
          'pipe-client-tok',
          const SessionId('closed-stderr-e2e'),
          'PIPE_READY',
          inputToExit: 'EXIT\n',
        );
        final exitCode = await proc.exitCode.timeout(
          const Duration(seconds: 10),
        );
        check(exitCode).equals(0);
      },
      testOn: 'posix',
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });
}
