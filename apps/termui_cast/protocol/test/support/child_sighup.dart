import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';

/// Child-process fixture for `io_websocket_channel_test.dart` verifying
/// `watchPosixHangupSignals()` across two subscribe/cancel cycles.
Future<void> main() async {
  final signals = watchPosixHangupSignals();
  final stdinLines = StreamIterator(
    stdin.transform(utf8.decoder).transform(const LineSplitter()),
  );
  for (var cycle = 1; cycle <= 2; cycle++) {
    final seen = Completer<ProcessSignal>();
    final sub = signals.listen((sig) {
      if (!seen.isCompleted) seen.complete(sig);
    });
    stdout.writeln('LISTENING_$cycle');
    final sig = await seen.future.timeout(const Duration(seconds: 5));
    if (sig != ProcessSignal.sighup) exit(2);
    await sub.cancel();
    stdout.writeln('CANCELED_$cycle');
    if (cycle == 1) {
      if (!await stdinLines.moveNext()) exit(3);
      await stdinLines.cancel();
    }
  }
}
