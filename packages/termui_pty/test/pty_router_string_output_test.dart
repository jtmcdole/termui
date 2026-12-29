import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pty2/pty2.dart';
import 'package:termui_pty/termui_pty.dart';
import 'package:test/test.dart';

final class _FakeAckPty implements PseudoTerminal {
  final StreamController<String> _out = StreamController(sync: true);
  Completer<void>? _ackCompleter;
  int _targetAckCount = 0;
  int ackCount = 0;

  Future<void> waitForAcks(int target) {
    if (ackCount >= target) return Future.value();
    _targetAckCount = target;
    return (_ackCompleter = Completer()).future.timeout(
      const Duration(seconds: 2),
    );
  }

  void emit(String text) => _out.add(text);

  void emitError(Object error) => _out.addError(error);

  Future<void> close() => _out.close();

  @override
  Stream<String> get out => _out.stream;

  @override
  Future<int> get exitCode => Future.value(0);

  @override
  void ackProcessed() {
    ackCount++;
    if (ackCount >= _targetAckCount) {
      if (_ackCompleter case final completer? when !completer.isCompleted) {
        completer.complete();
      }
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
    test(
      'acks synchronously under burst budget before any timer turn (real Stopwatch)',
      () async {
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrap(fakePty, ackProcessed: true);
        addTearDown(() async {
          await backend.dispose();
          await fakePty.close();
        });

        final seen = <String>[];
        final sub = backend.outputStrings.listen(seen.add);
        addTearDown(sub.cancel);

        fakePty.emit('hello');
        expect(seen, equals(['hello']));
        expect(fakePty.ackCount, equals(1));
      },
    );

    test(
      'single slow chunk (>= 8 ms listener work) still triggers deferred yield',
      () async {
        var nowUs = 0;
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrapForTesting(
          fakePty,
          ackProcessed: true,
          nowUs: () => nowUs,
        );
        addTearDown(() async {
          await backend.dispose();
          await fakePty.close();
        });

        final sub = backend.outputStrings.listen((_) {
          // Simulate listener taking 9 ms on a single chunk.
          nowUs += 9000;
        });
        addTearDown(sub.cancel);

        fakePty.emit('slow1');
        expect(fakePty.ackCount, equals(0));
        await fakePty.waitForAcks(1);

        // Even after a large idle gap, the next slow chunk still yields.
        nowUs += 50000;
        fakePty.emit('slow2');
        expect(fakePty.ackCount, equals(1));
        await fakePty.waitForAcks(2);
      },
    );

    test(
      'defers ack at 1 MiB byte budget and flushes cleanly via Timer.run',
      () async {
        var nowUs = 0;
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrapForTesting(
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

        fakePty.emit(chunk);
        expect(fakePty.ackCount, equals(1));

        await fakePty.waitForAcks(2);
        expect(fakePty.ackCount, equals(2));
      },
    );

    test(
      'defers ack at 8 ms continuous time budget, resets on flush and idle',
      () async {
        var nowUs = 0;
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrapForTesting(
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

        nowUs = 8000;
        fakePty.emit('c');
        expect(fakePty.ackCount, equals(2));
        await fakePty.waitForAcks(3);

        // Burst reset after flush -> next chunk acks synchronously.
        nowUs = 9000;
        fakePty.emit('d');
        expect(fakePty.ackCount, equals(4));

        // Idle gap >= 8 ms resets the window -> acks synchronously.
        nowUs = 50000;
        fakePty.emit('e');
        expect(fakePty.ackCount, equals(5));
      },
    );

    test(
      'dispose suppresses queued deferred ack callbacks and closes outputStrings',
      () async {
        var nowUs = 0;
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrapForTesting(
          fakePty,
          ackProcessed: true,
          nowUs: () => nowUs,
        );

        final strDone = Completer<void>();
        final sub = backend.outputStrings.listen(
          (_) => nowUs += 9000,
          onDone: strDone.complete,
        );

        fakePty.emit('queued');
        // Deferred ack is pending in Timer.run.
        expect(fakePty.ackCount, equals(0));

        await backend.dispose();
        await strDone.future.timeout(const Duration(seconds: 2));
        final acksAtDispose = fakePty.ackCount;

        // After the timer turn fires, no extra post-dispose ack runs.
        await Future<void>.delayed(.zero);
        expect(fakePty.ackCount, equals(acksAtDispose));

        await sub.cancel();
        await fakePty.close();
      },
    );

    test(
      'late subscribe to outputStrings works after output pauses/cancels and receives errors',
      () async {
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrap(fakePty, ackProcessed: true);

        final strSeen = <String>[];
        final strErrors = <Object>[];
        final strDone = Completer<void>();
        final byteSub = backend.output.listen((_) {});

        // Pause byte stream, cancel it, then subscribe to outputStrings (H2).
        byteSub.pause();
        await byteSub.cancel();

        final strSub = backend.outputStrings.listen(
          strSeen.add,
          onError: strErrors.add,
          onDone: strDone.complete,
        );
        fakePty.emit('after-cancel');
        expect(strSeen, equals(['after-cancel']));

        // Propagates errors to outputStrings.
        fakePty.emitError(StateError('boom'));
        expect(strErrors, hasLength(1));

        await backend.dispose();
        await strDone.future.timeout(const Duration(seconds: 2));
        await strSub.cancel();
        await fakePty.close();
      },
    );

    test(
      'late subscribe to output unpauses while sibling cancel re-pauses (H2/H3)',
      () async {
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrap(fakePty, ackProcessed: true);

        final strSeen = <String>[];
        final strDone = Completer<void>();
        final strSub = backend.outputStrings.listen(
          strSeen.add,
          onDone: strDone.complete,
        );

        // Pause outputStrings, subscribe to byte stream (H2: must unpause).
        strSub.pause();
        final byteSeen = <int>[];
        final byteSub = backend.output.listen(byteSeen.addAll);
        fakePty.emit('active-byte');
        expect(utf8.decode(byteSeen), equals('active-byte'));

        // Cancelling active byte stream while outputStrings is paused must
        // pause _outSub again (H3).
        await byteSub.cancel();
        fakePty.emit('held-while-paused');
        await Future<void>.delayed(.zero);
        expect(strSeen, isEmpty);

        // Resuming delivers buffered data and flushes deferred ack.
        strSub.resume();
        await Future<void>.delayed(.zero);
        expect(strSeen, equals(['active-byte', 'held-while-paused']));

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
