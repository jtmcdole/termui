import 'dart:io';

/// Multi-mode lock probe fixture for `apps/fterm/test/update_engine_test.dart`.
Future<void> main(List<String> args) async {
  if (args.length < 2) exit(64);
  switch (args.first) {
    case 'hold-shared':
      final raf = File(args[1]).openSync(mode: FileMode.append);
      raf.lockSync(FileLock.shared);
      stdout.writeln('LOCKED');
      await stdin.first;
      raf.closeSync();
    case 'probe-exclusive':
      final raf = File(args[1]).openSync(mode: FileMode.append);
      try {
        raf.lockSync(FileLock.exclusive);
        exit(1);
      } on FileSystemException {
        exit(0);
      } finally {
        raf.closeSync();
      }
    default:
      exit(64);
  }
}
