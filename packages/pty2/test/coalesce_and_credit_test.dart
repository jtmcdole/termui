import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pty2/pty2.dart';
import 'package:pty2/src/pty_core.dart';
import 'package:test/test.dart';

final class _NoopWriter implements PtyCoreWriter {
  @override
  PtyWriteStatus write(Uint8List data) => PtyWriteStatus.written;

  @override
  void free() {}
}

final class _FakeWorker implements PtyCoreWorker {
  final SendPort readIndexPort;
  final int totalChunks;
  int _next = 0;

  _FakeWorker({required this.readIndexPort, required this.totalChunks});

  @override
  Uint8List? read() {
    if (_next >= totalChunks) return null;
    final idx = _next++;
    readIndexPort.send(idx);
    return Uint8List.fromList(utf8.encode('chunk-$idx;'));
  }

  @override
  int exitCodeBlocking() => 0;

  @override
  void free() {}
}

final class _FakeCore implements PtyCore {
  final SendPort readIndexPort;
  final int totalChunks;

  _FakeCore({required this.readIndexPort, required this.totalChunks});

  @override
  PtyCoreWorker get worker =>
      _FakeWorker(readIndexPort: readIndexPort, totalChunks: totalChunks);

  @override
  PtyCoreWriter takeWriter() => _NoopWriter();

  @override
  int? exitCodeNonBlocking() => 0;

  @override
  bool kill([Object? signal]) => true;

  @override
  void resize(
    int width,
    int height, {
    int pixelWidth = 0,
    int pixelHeight = 0,
  }) {}

  @override
  void write(List<int> data) {}

  @override
  Uint8List? read() => null;

  @override
  int exitCodeBlocking() => 0;

  @override
  void onReaderClosed() {}
}

void main() {
  group('Credit window (deterministic fake worker)', () {
    test(
      'stalls at exactly 4 in-flight chunks, resumes on ack, and clamps underflow',
      () async {
        const totalChunks = 6;
        final readPort = ReceivePort();
        final reads = <int>[];
        final fourthRead = Completer<void>();
        final fifthRead = Completer<void>();
        final readSub = readPort.listen((msg) {
          final idx = msg as int;
          reads.add(idx);
          if (idx == 3 && !fourthRead.isCompleted) fourthRead.complete();
          if (idx == 4 && !fifthRead.isCompleted) fifthRead.complete();
        });
        addTearDown(() async {
          await readSub.cancel();
          readPort.close();
        });

        final pty = BlockingPseudoTerminal(
          _FakeCore(readIndexPort: readPort.sendPort, totalChunks: totalChunks),
          true,
        );
        pty.init();

        final received = <String>[];
        final done = Completer<void>();
        final sub = pty.out.listen(
          received.add,
          onDone: done.complete,
          onError: done.completeError,
        );
        addTearDown(sub.cancel);

        // Wait until the reader fills the 4-chunk credit window.
        await fourthRead.future.timeout(const Duration(seconds: 5));
        // Allow any erroneously unblocked 5th read to surface.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(reads, equals(<int>[0, 1, 2, 3]));
        expect(fifthRead.isCompleted, isFalse);

        // Ack 1 chunk -> exactly chunk 4 is released.
        pty.ackProcessed();
        await fifthRead.future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(reads, equals(<int>[0, 1, 2, 3, 4]));

        // Extra acks must not underflow inFlight or break EOF completion.
        for (var i = 0; i < 10; i++) {
          pty.ackProcessed();
        }
        await done.future.timeout(const Duration(seconds: 5));
        await pty.exitCode.timeout(const Duration(seconds: 5));
        expect(reads, equals(<int>[0, 1, 2, 3, 4, 5]));
        expect(
          received.join(),
          equals('chunk-0;chunk-1;chunk-2;chunk-3;chunk-4;chunk-5;'),
        );
      },
    );
  });

  group('Unix PTY read coalescing', () {
    test(
      'preserves patterned multi-byte UTF-8 payload across a large burst',
      () async {
        const repeatCount = 4096;
        final unit = 'row-αβγ-0123456789ABCDEF|';
        final expected = unit * repeatCount;
        final pty = PseudoTerminal.start('/bin/sh', [
          '-c',
          'python3 -c \'import sys; '
              'sys.stdout.buffer.write(("$unit" * $repeatCount).encode("utf-8")); '
              'sys.stdout.buffer.flush()\'',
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
        addTearDown(sub.cancel);

        await done.future.timeout(const Duration(seconds: 15));
        final exitCode = await pty.exitCode.timeout(const Duration(seconds: 5));
        expect(exitCode, equals(0));
        expect(received.toString(), equals(expected));
      },
    );

    test('drains a single 256 KiB write into chunks larger than 4 KiB', () async {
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
      addTearDown(sub.cancel);

      await done.future.timeout(const Duration(seconds: 15));
      await pty.exitCode.timeout(const Duration(seconds: 5));
      expect(totalChars, equals(chunkCount * chunkLen));
      // On Linux N_TTY canonical writes are capped at 4095 bytes per read(),
      // so exceeding 4096 confirms the non-blocking drain loop coalesced reads.
      expect(maxChunkSize, greaterThan(4096));
    });
  }, testOn: 'posix');
}
