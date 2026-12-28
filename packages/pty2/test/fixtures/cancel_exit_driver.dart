import 'dart:async';
import 'dart:io';

import 'package:pty2/pty2.dart';

/// Subprocess fixture for `echild_and_pixel_resize_test.dart` verifying that
/// cancelling `pty.out` before EOF lets the Dart VM exit cleanly.
Future<void> main() async {
  final pty = PseudoTerminal.start('/bin/sh', const [
    '-c',
    'trap "" TERM; printf "HELLO\\n"; sleep 30',
  ], ackProcessed: true);
  final sawHello = Completer<void>();
  late StreamSubscription<String> sub;
  sub = pty.out.listen((chunk) {
    if (chunk.contains('HELLO') && !sawHello.isCompleted) {
      sawHello.complete();
    }
    pty.ackProcessed();
  });
  await sawHello.future.timeout(const Duration(seconds: 5));
  await sub.cancel();
  pty.kill(ProcessSignal.sigkill);
  await pty.exitCode.timeout(const Duration(seconds: 5));
}
