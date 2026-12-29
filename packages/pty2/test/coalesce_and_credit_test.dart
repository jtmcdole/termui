import 'dart:async';
import 'dart:convert';
import 'dart:io';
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
  final List<List<int>> chunks;
  int _next = 0;

  _FakeWorker({required this.readIndexPort, required this.chunks});

  @override
  Uint8List? read() {
    if (_next >= chunks.length) return null;
    final idx = _next++;
    readIndexPort.send(idx);
    return Uint8List.fromList(chunks[idx]);
  }

  @override
  int exitCodeBlocking() => 0;

  @override
  void free() {}
}

final class _FakeCore implements PtyCore {
  final SendPort readIndexPort;
  final List<List<int>> chunks;

  _FakeCore({required this.readIndexPort, required this.chunks});

  @override
  PtyCoreWorker get worker =>
      _FakeWorker(readIndexPort: readIndexPort, chunks: chunks);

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

Future<String> _writeBurstScript(String contents) async {
  final dir = await Directory.systemTemp.createTemp('pty2_coalesce_');
  addTearDown(() => dir.delete(recursive: true));
  final script = File('${dir.path}/emit.dart');
  await script.writeAsString(contents);
  return script.path;
}

void main() {
  group('Credit window (deterministic fake worker)', () {
    test(
      'stalls at exactly 4 in-flight chunks and resumes 1:1 on ack',
      () async {
        final chunks = [for (var i = 0; i < 12; i++) utf8.encode('chunk-$i;')];
        final readPort = ReceivePort();
        final reads = <int>[];
        final readWaiters = <int, Completer<void>>{};
        final readSub = readPort.listen((msg) {
          final idx = msg as int;
          reads.add(idx);
          final waiter = readWaiters.remove(idx);
          if (waiter != null && !waiter.isCompleted) waiter.complete();
        });
        addTearDown(() async {
          await readSub.cancel();
          readPort.close();
        });

        Completer<void> waitForRead(int idx) {
          final c = Completer<void>();
          if (reads.contains(idx)) {
            c.complete();
          } else {
            readWaiters[idx] = c;
          }
          return c;
        }

        final pty = BlockingPseudoTerminal(
          _FakeCore(readIndexPort: readPort.sendPort, chunks: chunks),
          true,
        )..init();

        final received = StringBuffer();
        final done = Completer<void>();
        final sub = pty.out.listen(
          received.write,
          onDone: done.complete,
          onError: done.completeError,
        );
        addTearDown(sub.cancel);

        // Window fills at 4 chunks (indices 0..3).
        await waitForRead(3).future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(reads, equals([0, 1, 2, 3]));

        // Ack 1 chunk -> releases exactly chunk 4.
        pty.ackProcessed();
        await waitForRead(4).future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(reads, equals([0, 1, 2, 3, 4]));

        // Ack 4 more chunks to release indices 5..8.
        for (var i = 0; i < 4; i++) {
          pty.ackProcessed();
        }
        await waitForRead(8).future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(reads, equals([0, 1, 2, 3, 4, 5, 6, 7, 8]));

        // Drain the rest cleanly.
        for (var i = 0; i < 4; i++) {
          pty.ackProcessed();
        }
        await done.future.timeout(const Duration(seconds: 5));
        await pty.exitCode.timeout(const Duration(seconds: 5));
        expect(
          received.toString(),
          equals([for (var i = 0; i < 12; i++) 'chunk-$i;'].join()),
        );
      },
    );

    test('split UTF-8 reads do not leak credits or deadlock', () async {
      final chunks = <List<int>>[
        for (var i = 0; i < 5; i++) ...[
          const [0xF0, 0x9F],
          const [0x8E, 0xAF],
        ],
      ];
      final readPort = ReceivePort();
      final readSub = readPort.listen((_) {});
      addTearDown(() async {
        await readSub.cancel();
        readPort.close();
      });

      final pty = BlockingPseudoTerminal(
        _FakeCore(readIndexPort: readPort.sendPort, chunks: chunks),
        true,
      )..init();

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

      await done.future.timeout(const Duration(seconds: 5));
      await pty.exitCode.timeout(const Duration(seconds: 5));
      expect(received.toString(), equals('🎯' * 5));
    });

    test(
      'zero-emission incomplete UTF-8 prefix does not consume a credit',
      () async {
        final chunks = <List<int>>[
          const [0xF0, 0x9F],
          const [0x8E, 0xAF],
          for (var i = 0; i < 10; i++) utf8.encode('c$i;'),
        ];
        final readPort = ReceivePort();
        final reads = <int>[];
        final fourthRead = Completer<void>();
        final readSub = readPort.listen((msg) {
          final idx = msg as int;
          reads.add(idx);
          if (idx == 4 && !fourthRead.isCompleted) {
            fourthRead.complete();
          }
        });
        addTearDown(() async {
          await readSub.cancel();
          readPort.close();
        });

        final pty = BlockingPseudoTerminal(
          _FakeCore(readIndexPort: readPort.sendPort, chunks: chunks),
          true,
        )..init();

        final done = Completer<void>();
        final sub = pty.out.listen((_) {}, onDone: done.complete);
        addTearDown(sub.cancel);

        // Chunk 0 emits nothing, so 4 emitted chunks = reads 0, 1, 2, 3, 4.
        await fourthRead.future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(reads, equals([0, 1, 2, 3, 4]));

        for (var i = 0; i < 12; i++) {
          pty.ackProcessed();
        }
        await done.future.timeout(const Duration(seconds: 5));
        await pty.exitCode.timeout(const Duration(seconds: 5));
      },
    );
  });

  group('Unix PTY read coalescing', () {
    test(
      'preserves patterned multi-byte UTF-8 payload across a large burst',
      () async {
        const repeatCount = 4096;
        const unit = 'row-αβγ-0123456789ABCDEF|';
        final expected = unit * repeatCount;
        final scriptPath = await _writeBurstScript('''
import 'dart:convert';
import 'dart:io';

void main() {
  final bytes = utf8.encode('$unit' * $repeatCount);
  stdout.add(bytes);
  stdout.flush();
}
''');
        final pty = PseudoTerminal.start(Platform.executable, [
          scriptPath,
        ], ackProcessed: true);
        addTearDown(() => pty.kill(ProcessSignal.sigkill));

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
      const totalBytes = 64 * 4096;
      final scriptPath = await _writeBurstScript('''
import 'dart:io';
import 'dart:typed_data';

void main() {
  final bytes = Uint8List($totalBytes)..fillRange(0, $totalBytes, 0x42);
  stdout.add(bytes);
  stdout.flush();
}
''');
      final pty = PseudoTerminal.start(Platform.executable, [
        scriptPath,
      ], ackProcessed: true);
      addTearDown(() => pty.kill(ProcessSignal.sigkill));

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
      final exitCode = await pty.exitCode.timeout(const Duration(seconds: 5));
      expect(exitCode, equals(0));
      expect(totalChars, equals(totalBytes));
      // On Linux N_TTY canonical writes are capped at 4095 bytes per read(),
      // so exceeding 4096 confirms the non-blocking drain loop coalesced reads.
      expect(maxChunkSize, greaterThan(4096));
    }, testOn: 'linux');

    test(
      'accepts configurable readBufferSize and defaults to 128 KiB',
      () async {
        expect(PseudoTerminal.defaultReadBufferSize, equals(128 * 1024));
        const totalBytes = 64 * 4096;
        final scriptPath = await _writeBurstScript('''
import 'dart:io';
import 'dart:typed_data';

void main() {
  final bytes = Uint8List($totalBytes)..fillRange(0, $totalBytes, 0x43);
  stdout.add(bytes);
  stdout.flush();
}
''');
        final pty = PseudoTerminal.start(
          Platform.executable,
          [scriptPath],
          ackProcessed: true,
          readBufferSize: 256 * 1024,
        );
        addTearDown(() => pty.kill(ProcessSignal.sigkill));

        var totalChars = 0;
        final done = Completer<void>();
        final sub = pty.out.listen(
          (chunk) {
            totalChars += chunk.length;
            pty.ackProcessed();
          },
          onDone: done.complete,
          onError: done.completeError,
        );
        addTearDown(sub.cancel);

        await done.future.timeout(const Duration(seconds: 15));
        expect(
          await pty.exitCode.timeout(const Duration(seconds: 5)),
          equals(0),
        );
        expect(totalChars, equals(totalBytes));
      },
    );
  }, testOn: 'posix');
}
