import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pty2/pty2.dart';
import 'package:termui_pty/termui_pty.dart';
import 'package:test/test.dart';

final class _FakeAckPty implements PseudoTerminal {
  final StreamController<String> _out = StreamController<String>(sync: true);
  Completer<void>? ackCompleter;
  int ackCount = 0;

  void emit(String text) => _out.add(text);

  Future<void> close() => _out.close();

  @override
  Stream<String> get out => _out.stream;

  @override
  Future<int> get exitCode => Future<int>.value(0);

  @override
  void ackProcessed() {
    ackCount++;
    final completer = ackCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  @override
  void init() {}

  @override
  bool kill([Object? signal]) => true;

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void write(String input) {}
}

void main() {
  group('StringOutputPtyBackend and budgeted ack yielding', () {
    test('acks synchronously under burst budget before any timer turn', () async {
      var nowUs = 0;
      final fakePty = _FakeAckPty();
      final backend = Pty2RoutedBackend.wrap(
        fakePty,
        ackProcessed: true,
        nowUs: () => nowUs,
      );
      addTearDown(() async {
        await backend.dispose();
        await fakePty.close();
      });

      final seen = <String>[];
      final sub = backend.outputStrings.listen(seen.add);
      addTearDown(sub.cancel);

      // Because _out and _stringController are sync, _ackOrYield runs before emit() returns.
      fakePty.emit('hello');
      expect(seen, equals(['hello']));
      expect(fakePty.ackCount, equals(1));

      // After an idle gap >= 8 ms, the next single chunk still acks synchronously.
      nowUs = 50000;
      fakePty.emit('world');
      expect(seen, equals(['hello', 'world']));
      expect(fakePty.ackCount, equals(2));
    });

    test(
      'defers ack at 1 MiB byte budget and flushes cleanly via Timer.run',
      () async {
        var nowUs = 0;
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrap(
          fakePty,
          ackProcessed: true,
          nowUs: () => nowUs,
        );
        addTearDown(() async {
          await backend.dispose();
          await fakePty.close();
        });

        final chunk = 'A' * (600 * 1024);
        final sub = backend.outputStrings.listen((_) {});
        addTearDown(sub.cancel);

        fakePty.emit(chunk);
        expect(fakePty.ackCount, equals(1));

        fakePty.ackCompleter = Completer<void>();
        fakePty.emit(chunk);
        // Exceeded 1 MiB: deferred until Timer.run fires.
        expect(fakePty.ackCount, equals(1));

        await fakePty.ackCompleter!.future.timeout(const Duration(seconds: 2));
        expect(fakePty.ackCount, equals(2));
      },
    );

    test(
      'defers ack at 8 ms continuous time budget and resets burst after flush',
      () async {
        var nowUs = 0;
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrap(
          fakePty,
          ackProcessed: true,
          nowUs: () => nowUs,
        );
        addTearDown(() async {
          await backend.dispose();
          await fakePty.close();
        });

        final sub = backend.outputStrings.listen((_) {});
        addTearDown(sub.cancel);

        fakePty.emit('a');
        expect(fakePty.ackCount, equals(1));

        nowUs = 4000;
        fakePty.emit('b');
        expect(fakePty.ackCount, equals(2));

        // Still within continuous window (4 ms since last chunk), now 8 ms total.
        nowUs = 8000;
        fakePty.ackCompleter = Completer<void>();
        fakePty.emit('c');
        expect(fakePty.ackCount, equals(2));

        await fakePty.ackCompleter!.future.timeout(const Duration(seconds: 2));
        expect(fakePty.ackCount, equals(3));

        // Burst was reset on flush, so the next chunk acks synchronously again.
        nowUs = 9000;
        fakePty.emit('d');
        expect(fakePty.ackCount, equals(4));
      },
    );

    test(
      'dispose closes outputStrings and cancelling one stream preserves the other',
      () async {
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrap(fakePty, ackProcessed: true);

        final strSeen = <String>[];
        final strDone = Completer<void>();
        final strSub = backend.outputStrings.listen(
          strSeen.add,
          onDone: strDone.complete,
        );
        final byteSub = backend.output.listen((_) {});

        // Cancelling byte subscription must not cancel outputStrings.
        await byteSub.cancel();
        fakePty.emit('still-alive');
        expect(strSeen, equals(['still-alive']));

        await backend.dispose();
        await strDone.future.timeout(const Duration(seconds: 2));
        await strSub.cancel();
        await fakePty.close();
      },
    );

    test(
      'PtyRouter consumes outputStrings directly and forwards lazy UTF-8 to byte pipes and outputSinks',
      () async {
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrap(fakePty, ackProcessed: true);
        final router = PtyRouter();
        final session = router.createSession(
          id: 'test-str',
          backend: backend,
          initialCols: 40,
          initialRows: 10,
        );
        addTearDown(() async {
          await session.dispose();
          await fakePty.close();
        });

        // Non-tap path writes directly to terminal.
        fakePty.emit('plain');
        expect(session.terminal.buffer.characters.join(), contains('plain'));

        final pipe = session.openBytePipe(sync: true);
        final sinkController = StreamController<Uint8List>(sync: true);
        session.attachOutputSink(sinkController.sink);
        final pipeBytes = <int>[];
        final sinkBytes = <int>[];
        final pipeSub = pipe.stream.listen(pipeBytes.addAll);
        final sinkSub = sinkController.stream.listen(sinkBytes.addAll);
        addTearDown(() async {
          session.detachOutputSink(sinkController.sink);
          await pipeSub.cancel();
          await sinkSub.cancel();
          await sinkController.close();
        });

        fakePty.emit('tap-αβ');
        expect(utf8.decode(Uint8List.fromList(pipeBytes)), equals('tap-αβ'));
        expect(utf8.decode(Uint8List.fromList(sinkBytes)), equals('tap-αβ'));
      },
    );
  });
}
