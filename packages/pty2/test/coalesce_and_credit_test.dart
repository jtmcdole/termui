import 'dart:async';
import 'dart:math' as math;

import 'package:pty2/pty2.dart';
import 'package:test/test.dart';

void main() {
  group('Unix PTY read coalescing and credit window', () {
    test(
      'preserves exact payload bytes across multi-hundred-KB burst with ackProcessed',
      () async {
        // Emit 512 KiB in 4 KiB chunks (matching Kitty t=d frame chunking).
        const chunkCount = 128;
        const chunkLen = 4096;
        final expectedTotal = chunkCount * chunkLen;
        final pty = PseudoTerminal.start('/bin/sh', [
          '-c',
          'python3 -c \'import sys; b = b"A"*$chunkLen; '
              'sys.stdout.buffer.write(b*$chunkCount); sys.stdout.buffer.flush()\'',
        ], ackProcessed: true);

        final received = StringBuffer();
        final done = Completer<void>();
        final sub = pty.out.listen(
          (chunk) {
            received.write(chunk);
            pty.ackProcessed();
          },
          onDone: done.complete,
          onError: done.completeError,
        );
        addTearDown(() async {
          await sub.cancel();
        });

        await done.future.timeout(const Duration(seconds: 15));
        final exitCode = await pty.exitCode.timeout(const Duration(seconds: 5));
        expect(exitCode, equals(0));
        expect(received.length, equals(expectedTotal));
      },
    );

    test(
      'coalesces multiple 4 KiB writes into larger chunks under burst output',
      () async {
        const chunkCount = 64;
        const chunkLen = 4096;
        final pty = PseudoTerminal.start('/bin/sh', [
          '-c',
          'python3 -c \'import sys; b = b"B"*$chunkLen; '
              'sys.stdout.buffer.write(b*$chunkCount); sys.stdout.buffer.flush()\'',
        ], ackProcessed: true);

        var maxChunkSize = 0;
        var totalChars = 0;
        final done = Completer<void>();
        final sub = pty.out.listen(
          (chunk) {
            maxChunkSize = math.max(maxChunkSize, chunk.length);
            totalChars += chunk.length;
            pty.ackProcessed();
          },
          onDone: done.complete,
          onError: done.completeError,
        );
        addTearDown(() async {
          await sub.cancel();
        });

        await done.future.timeout(const Duration(seconds: 15));
        await pty.exitCode.timeout(const Duration(seconds: 5));
        expect(totalChars, equals(chunkCount * chunkLen));
        // On Linux N_TTY canonical writes are capped at 4095 bytes per read(),
        // so exceeding 4096 proves the POLLIN drain loop coalesced reads.
        expect(maxChunkSize, greaterThan(4096));
      },
    );

    test(
      'bounds in-flight chunks when consumer stops acking and exits cleanly on cancel',
      () async {
        final pty = PseudoTerminal.start('/bin/sh', [
          '-c',
          'python3 -c \'import sys; b = b"C"*8192\n'
              'for _ in range(200): sys.stdout.buffer.write(b); sys.stdout.buffer.flush()\'',
        ], ackProcessed: true);

        var deliveredChunks = 0;
        final sub = pty.out.listen((_) {
          deliveredChunks++;
          // Intentionally do NOT call pty.ackProcessed().
        });

        // Give the reader isolate time to fill the credit window (maxInFlight = 4).
        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(deliveredChunks, greaterThan(0));
        expect(deliveredChunks, lessThanOrEqualTo(16));

        // Cancelling drains remaining output until EOF and cleans up isolates.
        pty.kill();
        await sub.cancel();
        await pty.exitCode.timeout(const Duration(seconds: 5));
      },
    );
  });
}
