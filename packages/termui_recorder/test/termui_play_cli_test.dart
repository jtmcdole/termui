import 'dart:io';
import 'dart:isolate';

import 'package:file/memory.dart';
import 'package:test/test.dart';

import '../bin/termui_play.dart';

String _resolveDartCliExecutable() {
  final binName = Platform.isWindows ? 'dart.exe' : 'dart';
  final resolved = Platform.resolvedExecutable;
  final sep = Platform.pathSeparator;
  final base = resolved.split(RegExp(r'[/\\]')).last.toLowerCase();
  if (base == binName) return resolved;

  var dir = File(resolved).parent;
  for (var i = 0; i < 8; i++) {
    final sibling = File('${dir.path}$sep$binName');
    if (sibling.existsSync()) return sibling.path;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return binName;
}

Future<String> _compileTermuiPlayKernel() async {
  final script = File('bin/termui_play.dart').absolute;
  final pkgConfig = (await Isolate.packageConfig)?.toFilePath();
  final sep = Platform.pathSeparator;
  final cacheDir = Directory(
    pkgConfig != null
        ? '${File(pkgConfig).parent.path}${sep}test_kernels'
        : '${Directory.current.path}$sep.dart_tool${sep}test_kernels',
  )..createSync(recursive: true);
  final dillFile = File('${cacheDir.path}${sep}termui_play.dill');
  final lockFile = File('${cacheDir.path}${sep}termui_play.lock');
  if (dillFile.existsSync() &&
      dillFile.lengthSync() > 0 &&
      !dillFile.lastModifiedSync().isBefore(script.lastModifiedSync())) {
    return dillFile.path;
  }
  final raf = lockFile.openSync(mode: FileMode.write);
  try {
    raf.lockSync(FileLock.exclusive);
    if (dillFile.existsSync() &&
        dillFile.lengthSync() > 0 &&
        !dillFile.lastModifiedSync().isBefore(script.lastModifiedSync())) {
      return dillFile.path;
    }
    final tmp = File(
      '${dillFile.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      final res = await Process.run(_resolveDartCliExecutable(), <String>[
        'compile',
        'kernel',
        '--no-link-platform',
        if (pkgConfig != null) '--packages=$pkgConfig',
        '-o',
        tmp.path,
        script.path,
      ]);
      if (res.exitCode != 0 || !tmp.existsSync()) {
        throw StateError('Failed to compile termui_play.dart: ${res.stderr}');
      }
      try {
        if (Platform.isWindows && dillFile.existsSync()) dillFile.deleteSync();
        tmp.renameSync(dillFile.path);
        return dillFile.path;
      } on FileSystemException {
        final fallback =
            '${dillFile.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.dill';
        tmp.renameSync(fallback);
        return fallback;
      }
    } finally {
      if (tmp.existsSync()) tmp.deleteSync();
    }
  } finally {
    try {
      raf.unlockSync();
    } on FileSystemException {
      // Best-effort unlock.
    }
    raf.closeSync();
  }
}

void main() {
  group('termui_play CLI validation', () {
    test(
      'exits with 64 and writes to stderr when input path is missing',
      () async {
        final out = StringBuffer();
        final err = StringBuffer();
        final code = await runTermuiPlayCli(
          const [],
          out: out,
          err: err,
          fs: MemoryFileSystem(),
        );
        expect(code, 64);
        expect(out.toString(), isEmpty);
        expect(err.toString(), contains('Missing input .cast file path'));
      },
    );

    test('exits with 64 and writes to stderr on unknown option', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runTermuiPlayCli(
        const ['--unknown-flag'],
        out: out,
        err: err,
        fs: MemoryFileSystem(),
      );
      expect(code, 64);
      expect(out.toString(), isEmpty);
      expect(err.toString(), contains('Error parsing arguments'));
    });

    test('exits with 64 and writes to stderr on invalid --speed', () async {
      for (final badSpeed in ['abc', '0', '-1.5', 'NaN', 'Infinity']) {
        final out = StringBuffer();
        final err = StringBuffer();
        final code = await runTermuiPlayCli(
          ['--speed', badSpeed, 'demo.cast'],
          out: out,
          err: err,
          fs: MemoryFileSystem(),
        );
        expect(code, 64, reason: 'Failed for speed=$badSpeed');
        expect(out.toString(), isEmpty);
        expect(err.toString(), contains('Invalid --speed'));
      }
    });

    test('exits with 66 and writes to stderr when file is missing', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runTermuiPlayCli(
        const ['non_existent_recording_12345.cast'],
        out: out,
        err: err,
        fs: MemoryFileSystem(),
      );
      expect(code, 66);
      expect(out.toString(), isEmpty);
      expect(err.toString(), contains('File does not exist'));
    });

    test('exits with 0 and writes usage to stdout on --help', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runTermuiPlayCli(
        const ['--help'],
        out: out,
        err: err,
        fs: MemoryFileSystem(),
      );
      expect(code, 0);
      expect(err.toString(), isEmpty);
      expect(out.toString(), contains('Usage: dart run termui_recorder'));
    });

    test(
      'process entrypoint propagates exitCode and stderr to OS process',
      () async {
        final pkgConfig = (await Isolate.packageConfig)?.toFilePath();
        final kernelPath = await _compileTermuiPlayKernel();
        final result = await Process.run(Platform.resolvedExecutable, [
          if (pkgConfig != null) '--packages=$pkgConfig',
          kernelPath,
          '--speed',
          '0',
          'demo.cast',
        ]);
        expect(result.exitCode, 64);
        expect(result.stderr.toString(), contains('Invalid --speed'));
      },
    );
  });
}
