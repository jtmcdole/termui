@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:checks/checks.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
import 'package:test/test.dart';

import '../../../../tool/test_kernel_cache.dart';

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

Map<String, String> _sanitizedEnvironment() => <String, String>{
  for (final entry in Platform.environment.entries)
    if (!entry.key.startsWith('TERMUI_CAST_')) entry.key: entry.value,
};

void main() {
  late String casterKernelPath;

  setUpAll(() async {
    casterKernelPath = await compileCachedTestKernel(
      _resolveCasterBinPath(),
      includeNativeAssets: true,
    );
  });

  test('termui_cast sets /proc/<pid>/comm on Linux', () async {
    final server = await CastServer.bind(
      ServerConfig(
        host: InternetAddress.loopbackIPv4,
        port: 0,
        casterToken: 'proc-name-caster-tok',
        clientToken: 'proc-name-client-tok',
      ),
    );
    addTearDown(server.close);

    final packageConfig = await Isolate.packageConfig;
    check(packageConfig).isNotNull();

    final proc = await Process.start(
      Platform.resolvedExecutable,
      <String>[
        '--packages=${packageConfig!.toFilePath()}',
        casterKernelPath,
        '--server',
        '${server.casterUri}',
        '--token',
        'proc-name-caster-tok',
        '--session-id',
        'proc-name-e2e',
        '--',
        '/bin/sh',
        '-c',
        'printf "CASTER_READY\\n"; read line',
      ],
      environment: _sanitizedEnvironment(),
      includeParentEnvironment: false,
    );

    final registered = Completer<void>();
    final stderrLines = <String>[];
    final outSub = proc.stdout.listen((_) {});
    final errSub = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          stderrLines.add(line);
          if (line.contains('Registered session "proc-name-e2e"') &&
              !registered.isCompleted) {
            registered.complete();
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
        if (!registered.isCompleted) {
          registered.completeError(
            StateError(
              'termui_cast exited early ($code).\n'
              'stderr: ${stderrLines.join('\n')}',
            ),
          );
        }
      }),
    );

    await registered.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        fail(
          'Timed out waiting for caster registration. stderr:\n'
          '${stderrLines.join('\n')}',
        );
      },
    );

    final comm = File('/proc/${proc.pid}/comm').readAsStringSync().trim();
    check(comm).equals('termui_cast');
  });
}
