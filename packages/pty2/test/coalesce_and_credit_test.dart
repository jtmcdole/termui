import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pty2/pty2.dart';
import 'package:pty2/src/impl/unix.dart';
import 'package:pty2/src/impl/windows.dart';
import 'package:pty2/src/pty_core.dart';
import 'package:test/test.dart';
import 'package:win32/win32.dart' as win32;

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

Future<void> main() async {
  final bytes = Uint8List($totalBytes)..fillRange(0, $totalBytes, 0x43);
  stdout.add(bytes);
  await stdout.flush();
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

  group('Windows reader buffer and pipe coalescing', () {
    test(
      'shares readBufferSize bounds and clamping across Unix and Windows workers',
      () {
        expect(PseudoTerminal.defaultReadBufferSize, equals(128 * 1024));
        expect(PseudoTerminal.minReadBufferSize, equals(64 * 1024));
        expect(PseudoTerminal.maxReadBufferSize, equals(1024 * 1024));

        expect(
          PtyCoreWindowsWorker.defaultBufferSize,
          equals(PseudoTerminal.defaultReadBufferSize),
        );
        expect(
          PtyCoreWindowsWorker.minBufferSize,
          equals(PseudoTerminal.minReadBufferSize),
        );
        expect(
          PtyCoreWindowsWorker.maxBufferSize,
          equals(PseudoTerminal.maxReadBufferSize),
        );
        expect(
          PtyCoreUnixWorker.defaultBufferSize,
          equals(PseudoTerminal.defaultReadBufferSize),
        );

        PtyCoreWindowsWorker makeWinWorker(
          int requested, {
          bool failed = false,
          Pointer<IntPtr>? pOutputReadSide,
        }) => PtyCoreWindowsWorker(
          pLock: nullptr,
          pPtyLock: nullptr,
          pOutputReadSide: pOutputReadSide,
          pHProcess: null,
          pHPty: null,
          pStopEvent: null,
          closePtyPtr: null,
          readBufferSize: requested,
          failed: failed,
        );

        expect(makeWinWorker(1).bufferSize, equals(64 * 1024));
        expect(makeWinWorker(256 * 1024).bufferSize, equals(256 * 1024));
        expect(makeWinWorker(8 * 1024 * 1024).bufferSize, equals(1024 * 1024));

        final failedWorker = makeWinWorker(256 * 1024, failed: true);
        expect(failedWorker.bufferSize, equals(0));
        expect(failedWorker.read(), isNull);
        failedWorker.free();
        failedWorker.free();

        // Calling read() after free() returns null before touching locks or
        // lazily allocating native buffers, even with a non-null output slot.
        final dummyOutput = calloc<IntPtr>()..value = 1;
        addTearDown(() => calloc.free(dummyOutput));
        final freedWorker = makeWinWorker(
          256 * 1024,
          pOutputReadSide: dummyOutput,
        );
        freedWorker.free();
        expect(freedWorker.read(), isNull);
      },
    );

    test(
      'coalesceWindowsPipeReads returns immediately when no trailing bytes are queued',
      () {
        final buf = calloc<Uint8>(32);
        addTearDown(() => calloc.free(buf));

        var readCalls = 0;
        var followUpCalls = 0;
        final chunk = coalesceWindowsPipeReads(
          buffer: buf,
          bufferSize: 32,
          currentHandle: () => 42,
          readInto: (handle, dst, maxBytes) {
            readCalls++;
            expect(handle, equals(42));
            expect(maxBytes, equals(32));
            dst[0] = 0x61; // 'a'
            return (ok: true, error: 0, bytesRead: 1);
          },
          readAvailable: (dst, maxBytes) {
            followUpCalls++;
            expect(maxBytes, equals(31));
            return null;
          },
        );

        expect(chunk, equals(Uint8List.fromList([0x61])));
        expect(readCalls, equals(1));
        expect(followUpCalls, equals(1));
      },
    );

    test(
      'coalesceWindowsPipeReads merges queued pipe chunks up to bufferSize',
      () {
        final buf = calloc<Uint8>(10);
        addTearDown(() => calloc.free(buf));

        final queued = <List<int>>[
          [1, 2, 3, 4],
          [5, 6, 7],
          [8, 9, 10, 11, 12],
        ];
        final requestedMaxBytes = <int>[];
        var readIdx = 0;
        var followUpCalls = 0;

        final chunk = coalesceWindowsPipeReads(
          buffer: buf,
          bufferSize: 10,
          currentHandle: () => 7,
          readInto: (handle, dst, maxBytes) {
            requestedMaxBytes.add(maxBytes);
            final src = queued[readIdx++];
            final count = math.min(src.length, maxBytes);
            dst.asTypedList(count).setAll(0, src.take(count));
            return (ok: true, error: 0, bytesRead: count);
          },
          readAvailable: (dst, maxBytes) {
            followUpCalls++;
            requestedMaxBytes.add(maxBytes);
            if (readIdx >= queued.length) return null;
            final src = queued[readIdx++];
            final count = math.min(src.length, maxBytes);
            dst.asTypedList(count).setAll(0, src.take(count));
            return (ok: true, error: 0, bytesRead: count);
          },
        );

        // Mutate the native buffer before asserting to verify chunk is an
        // independent copy rather than an aliased view over native memory.
        buf.asTypedList(10).fillRange(0, 10, 0xFF);
        expect(
          chunk,
          equals(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])),
        );
        // First read asks for full capacity (10), second asks for remaining (6)
        // and reads 3, third asks for remaining (3) and caps 5 bytes to 3.
        expect(requestedMaxBytes, equals([10, 6, 3]));
        // Stops once total == bufferSize without an extra follow-up drain.
        expect(followUpCalls, equals(2));
      },
    );

    test(
      'coalesceWindowsPipeReads preserves initial bytes on mid-drain EOF or kill',
      () {
        final buf = calloc<Uint8>(16);
        addTearDown(() => calloc.free(buf));

        // Case 1: follow-up read hits ERROR_BROKEN_PIPE -> keeps first 5 bytes.
        var followUpEofCalls = 0;
        final beforeEof = coalesceWindowsPipeReads(
          buffer: buf,
          bufferSize: 16,
          currentHandle: () => 9,
          readInto: (handle, dst, maxBytes) {
            dst.asTypedList(5).setAll(0, [10, 20, 30, 40, 50]);
            return (ok: false, error: win32.ERROR_MORE_DATA, bytesRead: 5);
          },
          readAvailable: (_, _) {
            followUpEofCalls++;
            return (ok: false, error: win32.ERROR_BROKEN_PIPE, bytesRead: 0);
          },
        );
        expect(beforeEof, equals(Uint8List.fromList([10, 20, 30, 40, 50])));
        expect(followUpEofCalls, equals(1));

        // Next read observes EOF cleanly.
        final atEof = coalesceWindowsPipeReads(
          buffer: buf,
          bufferSize: 16,
          currentHandle: () => 9,
          readInto: (_, _, _) =>
              (ok: false, error: win32.ERROR_BROKEN_PIPE, bytesRead: 0),
          readAvailable: (_, _) => null,
        );
        expect(atEof, isNull);

        // Zero-byte ok/ERROR_MORE_DATA initial reads treat as EOF (null), and
        // zero-byte follow-up reads break instead of looping forever.
        expect(
          coalesceWindowsPipeReads(
            buffer: buf,
            bufferSize: 16,
            currentHandle: () => 9,
            readInto: (_, _, _) => (ok: true, error: 0, bytesRead: 0),
            readAvailable: (_, _) => (ok: true, error: 0, bytesRead: 4),
          ),
          isNull,
        );
        expect(
          coalesceWindowsPipeReads(
            buffer: buf,
            bufferSize: 16,
            currentHandle: () => 9,
            readInto: (_, _, _) =>
                (ok: false, error: win32.ERROR_MORE_DATA, bytesRead: 0),
            readAvailable: (_, _) => (ok: true, error: 0, bytesRead: 4),
          ),
          isNull,
        );
        var zeroFollowUpCalls = 0;
        final afterZeroFollowUp = coalesceWindowsPipeReads(
          buffer: buf,
          bufferSize: 16,
          currentHandle: () => 9,
          readInto: (_, dst, _) {
            dst.asTypedList(2).setAll(0, [1, 2]);
            return (ok: true, error: 0, bytesRead: 2);
          },
          readAvailable: (_, _) {
            zeroFollowUpCalls++;
            return (ok: true, error: 0, bytesRead: 0);
          },
        );
        expect(afterZeroFollowUp, equals(Uint8List.fromList([1, 2])));
        expect(zeroFollowUpCalls, equals(1));

        var zeroMoreDataFollowUpCalls = 0;
        final afterZeroMoreDataFollowUp = coalesceWindowsPipeReads(
          buffer: buf,
          bufferSize: 16,
          currentHandle: () => 9,
          readInto: (_, dst, _) {
            dst.asTypedList(2).setAll(0, [3, 4]);
            return (ok: true, error: 0, bytesRead: 2);
          },
          readAvailable: (_, _) {
            zeroMoreDataFollowUpCalls++;
            return (ok: false, error: win32.ERROR_MORE_DATA, bytesRead: 0);
          },
        );
        expect(afterZeroMoreDataFollowUp, equals(Uint8List.fromList([3, 4])));
        expect(zeroMoreDataFollowUpCalls, equals(1));

        // Case 2: handle closes (kill) before follow-up read -> readAvailable
        // observes handle == 0 under lock and returns null; keeps first 3 bytes.
        var handleCalls = 0;
        var followUpOnKillCalls = 0;
        final beforeKill = coalesceWindowsPipeReads(
          buffer: buf,
          bufferSize: 16,
          currentHandle: () {
            handleCalls++;
            return 9;
          },
          readInto: (_, dst, _) {
            dst.asTypedList(3).setAll(0, [7, 8, 9]);
            return (ok: true, error: 0, bytesRead: 3);
          },
          readAvailable: (_, _) {
            followUpOnKillCalls++;
            return null;
          },
        );
        expect(beforeKill, equals(Uint8List.fromList([7, 8, 9])));
        expect(handleCalls, equals(1));
        expect(followUpOnKillCalls, equals(1));

        // Case 3: zero handle or non-positive bufferSize returns null without reading.
        var unexpectedReads = 0;
        expect(
          coalesceWindowsPipeReads(
            buffer: buf,
            bufferSize: 0,
            currentHandle: () => 9,
            readInto: (_, _, _) {
              unexpectedReads++;
              return (ok: true, error: 0, bytesRead: 1);
            },
            readAvailable: (_, _) {
              unexpectedReads++;
              return null;
            },
          ),
          isNull,
        );
        expect(
          coalesceWindowsPipeReads(
            buffer: buf,
            bufferSize: 16,
            currentHandle: () => 0,
            readInto: (_, _, _) {
              unexpectedReads++;
              return (ok: true, error: 0, bytesRead: 1);
            },
            readAvailable: (_, _) {
              unexpectedReads++;
              return null;
            },
          ),
          isNull,
        );
        expect(unexpectedReads, equals(0));
      },
    );
  });

  group('Windows PTY readBufferSize integration', () {
    test(
      'legacy pipe drains a 256 KiB burst with chunks larger than 4 KiB',
      () async {
        PtyCoreWindows.forceLegacyForTesting = true;
        addTearDown(() => PtyCoreWindows.forceLegacyForTesting = false);

        const totalBytes = 64 * 4096;
        final scriptPath = await _writeBurstScript('''
import 'dart:io';
import 'dart:typed_data';

Future<void> main() async {
  final bytes = Uint8List($totalBytes)..fillRange(0, $totalBytes, 0x43);
  stdout.add(bytes);
  await stdout.flush();
}
''');
        final pty = PseudoTerminal.start(
          Platform.executable,
          [scriptPath],
          ackProcessed: true,
          readBufferSize: 256 * 1024,
        );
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
        expect(
          await pty.exitCode.timeout(const Duration(seconds: 5)),
          equals(0),
        );
        expect(totalChars, equals(totalBytes));
        expect(maxChunkSize, greaterThan(4096));
      },
    );

    test(
      'ConPTY starts cleanly and streams burst output with custom readBufferSize',
      () async {
        final scriptPath = await _writeBurstScript('''
import 'dart:io';

Future<void> main() async {
  stdout.writeln('HAS_TERMINAL=\${stdout.hasTerminal}');
  stdout.writeln('WIN-BUF-START:');
  stdout.write('X' * 16384);
  stdout.writeln();
  stdout.writeln(':WIN-BUF-END');
  await stdout.flush();
}
''');
        final pty = PseudoTerminal.start(
          Platform.executable,
          [scriptPath],
          ackProcessed: true,
          readBufferSize: 256 * 1024,
        );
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
        expect(
          await pty.exitCode.timeout(const Duration(seconds: 5)),
          equals(0),
        );
        final text = received.toString();
        expect(text, contains('HAS_TERMINAL=true'));
        expect(text, contains('WIN-BUF-START:'));
        expect(text, contains(':WIN-BUF-END'));
      },
    );

    test(
      'ConPTY exits cleanly without deadlock when a 512 KiB burst exceeds a 64 KiB readBufferSize',
      () async {
        final scriptPath = await _writeBurstScript('''
import 'dart:io';

Future<void> main() async {
  stdout.writeln('HAS_TERMINAL=\${stdout.hasTerminal}');
  stdout.write('Y' * (512 * 1024));
  stdout.writeln();
  stdout.writeln('BURST-EXIT-DONE');
  await stdout.flush();
}
''');
        final pty = PseudoTerminal.start(
          Platform.executable,
          [scriptPath],
          ackProcessed: true,
          readBufferSize: 64 * 1024,
        );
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
        expect(
          await pty.exitCode.timeout(const Duration(seconds: 5)),
          equals(0),
        );
        final text = received.toString();
        expect(text, contains('HAS_TERMINAL=true'));
        expect(text, contains('BURST-EXIT-DONE'));
      },
    );

    test(
      'ConPTY kill() completes without deadlock when ackProcessed stalls on a full output pipe',
      () async {
        final scriptPath = await _writeBurstScript('''
import 'dart:io';

Future<void> main() async {
  stdout.write('Z' * (512 * 1024));
  await stdout.flush();
  await Future<void>.delayed(const Duration(seconds: 30));
}
''');
        final pty = PseudoTerminal.start(
          Platform.executable,
          [scriptPath],
          ackProcessed: true,
          readBufferSize: 64 * 1024,
        );
        addTearDown(() {
          pty.kill(ProcessSignal.sigkill);
          pty.ackProcessed();
        });

        var chunksReceived = 0;
        final stalled = Completer<void>();
        final done = Completer<void>();
        final sub = pty.out.listen(
          (_) {
            // Deliberately do not call pty.ackProcessed() so the 4-chunk
            // credit window stalls the reader isolate while the child fills
            // the 64 KiB output pipe.
            chunksReceived++;
            if (chunksReceived >= 4 && !stalled.isCompleted) {
              stalled.complete();
            }
          },
          onDone: done.complete,
          onError: done.completeError,
        );
        addTearDown(sub.cancel);

        await stalled.future.timeout(const Duration(seconds: 15));
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(pty.kill(), isTrue);
        await pty.exitCode.timeout(const Duration(seconds: 10));

        // Release one credit so the stalled reader isolate observes EOF and
        // exits cleanly after kill() closes the output read handle.
        pty.ackProcessed();
        await done.future.timeout(const Duration(seconds: 5));
      },
    );
  }, testOn: 'windows');
}
