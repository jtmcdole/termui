@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:checks/checks.dart';
import 'package:test/test.dart';

import '../../../../tool/test_kernel_cache.dart';

String _resolveServerBinPath() {
  final candidates = <String>[
    Platform.script.resolve('../bin/termui_cast_server.dart').toFilePath(),
    '${Directory.current.path}/bin/termui_cast_server.dart',
    '${Directory.current.path}/apps/termui_cast/server/bin/termui_cast_server.dart',
  ];
  return candidates.firstWhere(
    (p) => File(p).existsSync(),
    orElse: () => candidates.first,
  );
}

Map<String, String> _sanitizedEnvironment() => <String, String>{
  for (final entry in Platform.environment.entries)
    if (!entry.key.startsWith('TERMUI_CAST_')) entry.key: entry.value,
};

bool _hasPkill() {
  try {
    final result = Process.runSync('pkill', const <String>['--version']);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  late String serverKernelPath;

  setUpAll(() async {
    serverKernelPath = await compileCachedTestKernel(_resolveServerBinPath());
  });

  test('termui_cast_server sets /proc/<pid>/comm on Linux', () async {
    final packageConfig = await Isolate.packageConfig;
    check(packageConfig).isNotNull();

    final proc = await Process.start(
      Platform.resolvedExecutable,
      <String>[
        '--packages=${packageConfig!.toFilePath()}',
        serverKernelPath,
        '--host',
        '127.0.0.1',
        '--port',
        '0',
        '--insecure-no-auth',
      ],
      environment: _sanitizedEnvironment(),
      includeParentEnvironment: false,
    );

    final listeningReady = Completer<void>();
    final stdoutLines = <String>[];
    final stderrLines = <String>[];
    final outSub = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          stdoutLines.add(line);
          if (line.contains('Listening on') && !listeningReady.isCompleted) {
            listeningReady.complete();
          }
        });
    final errSub = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(stderrLines.add);
    addTearDown(() async {
      proc.kill(ProcessSignal.sigterm);
      await proc.exitCode.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          proc.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      await outSub.cancel();
      await errSub.cancel();
    });

    unawaited(
      proc.exitCode.then((code) {
        if (!listeningReady.isCompleted) {
          listeningReady.completeError(
            StateError(
              'termui_cast_server exited early ($code).\n'
              'stdout: ${stdoutLines.join('\n')}\n'
              'stderr: ${stderrLines.join('\n')}',
            ),
          );
        }
      }),
    );

    await listeningReady.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        fail(
          'Timed out waiting for server startup.\n'
          'stdout: ${stdoutLines.join('\n')}\n'
          'stderr: ${stderrLines.join('\n')}',
        );
      },
    );

    final comm = File('/proc/${proc.pid}/comm').readAsStringSync().trim();
    check(comm).equals('termui_relay');
  });

  test(
    'pkill -HUP -x matches termui_relay and reloads tokens.yaml on Linux',
    () async {
      if (!_hasPkill()) {
        markTestSkipped('pkill is not installed in this environment');
        return;
      }

      final tempDir = Directory.systemTemp.createTempSync(
        'termui_server_pkill_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final tokensFile = File('${tempDir.path}/tokens.yaml')
        ..writeAsStringSync('''
casters:
  box: caster-secret-1
clients:
  viewer: client-secret-1
''');

      final packageConfig = await Isolate.packageConfig;
      check(packageConfig).isNotNull();

      final proc = await Process.start(
        Platform.resolvedExecutable,
        <String>[
          '--packages=${packageConfig!.toFilePath()}',
          serverKernelPath,
          '--host',
          '127.0.0.1',
          '--port',
          '0',
          '--tokens-file',
          tokensFile.path,
        ],
        environment: _sanitizedEnvironment(),
        includeParentEnvironment: false,
      );

      final listeningReady = Completer<void>();
      final reloaded = Completer<void>();
      reloaded.future.ignore();
      final stdoutLines = <String>[];
      final stderrLines = <String>[];
      final outSub = proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            stdoutLines.add(line);
            if (line.contains('Listening on') && !listeningReady.isCompleted) {
              listeningReady.complete();
            }
          });
      final errSub = proc.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            stderrLines.add(line);
            if (line.contains('Reloaded tokens file') &&
                !reloaded.isCompleted) {
              reloaded.complete();
            }
          });
      addTearDown(() async {
        proc.kill(ProcessSignal.sigterm);
        await proc.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () {
            proc.kill(ProcessSignal.sigkill);
            return -1;
          },
        );
        await outSub.cancel();
        await errSub.cancel();
      });

      unawaited(
        proc.exitCode.then((code) {
          final error = StateError(
            'termui_cast_server exited early ($code).\n'
            'stdout: ${stdoutLines.join('\n')}\n'
            'stderr: ${stderrLines.join('\n')}',
          );
          if (!listeningReady.isCompleted) {
            listeningReady.completeError(error);
          }
          if (!reloaded.isCompleted) {
            reloaded.completeError(error);
          }
        }),
      );

      await listeningReady.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          fail(
            'Timed out waiting for server startup.\n'
            'stdout: ${stdoutLines.join('\n')}\n'
            'stderr: ${stderrLines.join('\n')}',
          );
        },
      );

      // Scope pkill to direct children of this test runner (-P $pid) so it
      // can never signal an unrelated termui_cast_server on the host.
      final fullNameResult = await Process.run('pkill', <String>[
        '-HUP',
        '-P',
        '$pid',
        '-x',
        'termui_cast_server',
      ]);
      check(fullNameResult.exitCode).isGreaterThan(0);

      final relayNameResult = await Process.run('pkill', <String>[
        '-HUP',
        '-P',
        '$pid',
        '-x',
        'termui_relay',
      ]);
      check(relayNameResult.exitCode).equals(0);

      await reloaded.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          fail(
            'Timed out waiting for SIGHUP tokens reload.\n'
            'stderr: ${stderrLines.join('\n')}',
          );
        },
      );
    },
  );
}
