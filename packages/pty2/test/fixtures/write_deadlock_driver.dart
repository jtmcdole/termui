import 'dart:async';
import 'dart:io';

import 'package:pty2/pty2.dart';

Future<void> _runBurstMode(String childPath) async {
  final pty = PseudoTerminal.start(
    Platform.resolvedExecutable,
    [childPath],
    ackProcessed: true,
    raw: true,
  );

  var wroteBurst = false;
  final output = StringBuffer();
  final done = Completer<void>();
  // 128 KiB payload exceeds both 4 KiB default and 64 KiB pipe buffers.
  final payload = '${'X' * (128 * 1024)}END_MARKER\n';

  final sub = pty.out.listen(
    (chunk) {
      output.write(chunk);
      if (!wroteBurst && output.toString().contains('BURST_START')) {
        wroteBurst = true;
        final sw = Stopwatch()..start();
        pty.write(payload);
        sw.stop();
        stdout.writeln('WRITE_MS:${sw.elapsedMilliseconds}');
      }
      Timer.run(pty.ackProcessed);
    },
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
  );

  await done.future;
  final code = await pty.exitCode;
  await sub.cancel();

  final text = output.toString();
  final match = RegExp(r'CHILD_DONE:(\d+)').firstMatch(text);
  stdout.writeln('EXIT:$code');
  stdout.writeln('MATCH:${match?.group(1) ?? "NONE"}');
  await stdout.flush();
}

Future<void> _runKillMode(String childPath) async {
  final pty = PseudoTerminal.start(
    Platform.resolvedExecutable,
    [childPath],
    ackProcessed: true,
    raw: true,
  );

  final output = StringBuffer();
  final sawSleeping = Completer<void>();
  final sub = pty.out.listen((chunk) {
    output.write(chunk);
    if (!sawSleeping.isCompleted && output.toString().contains('SLEEPING')) {
      sawSleeping.complete();
    }
    Timer.run(pty.ackProcessed);
  });

  await sawSleeping.future.timeout(const Duration(seconds: 15));

  // Flood input pipe while child is sleeping and never reads stdin.
  final sw = Stopwatch()..start();
  pty.write('Z' * (256 * 1024));
  sw.stop();
  stdout.writeln('WRITE_MS:${sw.elapsedMilliseconds}');

  // Give writer isolate a moment to enter blocking write syscall, then kill.
  await Future<void>.delayed(const Duration(milliseconds: 50));
  pty.kill(ProcessSignal.sigkill);
  await pty.exitCode.timeout(const Duration(seconds: 5));
  await sub.cancel();
  stdout.writeln('CLEAN_EXIT');
  await stdout.flush();
}

Future<void> main(List<String> args) async {
  stdout.writeln('DRIVER_READY');
  await stdout.flush();

  if (args.length != 2) {
    stderr.writeln(
      'Usage: write_deadlock_driver.dart <burst|kill> <childPath>',
    );
    exitCode = 64;
    return;
  }

  final [mode, childPath] = args;
  switch (mode) {
    case 'burst':
      await _runBurstMode(childPath);
    case 'kill':
      await _runKillMode(childPath);
    default:
      stderr.writeln('Unknown mode: $mode');
      exitCode = 64;
  }
}
