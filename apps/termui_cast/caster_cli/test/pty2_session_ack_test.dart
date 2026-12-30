import 'dart:async';

import 'package:pty2/pty2.dart';
import 'package:termui_caster_cli/src/pty_process_adapter.dart';
import 'package:test/test.dart';

final class _FakeAckPty implements PseudoTerminal {
  final StreamController<String> _out = StreamController(sync: true);
  Completer<void>? _ackCompleter;
  int _targetAckCount = 0;
  int ackCount = 0;
  void Function(int ackNumber)? onAck;

  bool get isOutPaused => _out.isPaused;

  Future<void> waitForAcks(int target) {
    if (ackCount >= target) return Future.value();
    _targetAckCount = target;
    return (_ackCompleter = Completer()).future.timeout(
      const Duration(seconds: 2),
    );
  }

  void emit(String chunk) => _out.add(chunk);

  Future<void> close() => _out.close();

  @override
  Stream<String> get out => _out.stream;

  @override
  Future<int> get exitCode => Future.value(0);

  @override
  void ackProcessed() {
    ackCount++;
    onAck?.call(ackCount);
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
  void resize(
    int width,
    int height, {
    int pixelWidth = 0,
    int pixelHeight = 0,
  }) {}

  @override
  void write(String input) {}
}

void main() {
  group('Pty2Session 1:1 ack accounting', () {
    test(
      'flushes one ackProcessed per chunk coalesced into a timer turn',
      () async {
        final fakePty = _FakeAckPty();
        final session = Pty2Session.wrap(fakePty);
        addTearDown(fakePty.close);

        final received = <String>[];
        final sub = session.textOutput.listen(received.add);
        addTearDown(sub.cancel);

        for (var i = 1; i <= 4; i++) {
          fakePty.emit('c$i');
        }
        expect(fakePty.ackCount, equals(0));

        await fakePty.waitForAcks(4);
        expect(received, equals(['c1', 'c2', 'c3', 'c4']));
        expect(fakePty.ackCount, equals(4));
      },
    );

    test('preserves pending ack count across pause and resume', () async {
      final fakePty = _FakeAckPty();
      final session = Pty2Session.wrap(fakePty);
      addTearDown(fakePty.close);

      final received = <String>[];
      late StreamSubscription<String> sub;
      sub = session.textOutput.listen((chunk) {
        received.add(chunk);
        if (chunk == 'p2') sub.pause();
      });
      addTearDown(sub.cancel);

      fakePty.emit('p1');
      fakePty.emit('p2');
      expect(fakePty.isOutPaused, isTrue);
      // Wait a timer turn while paused to prove acks are genuinely held.
      await Future<void>.delayed(.zero);
      expect(fakePty.ackCount, equals(0));

      sub.resume();
      await fakePty.waitForAcks(2);
      expect(fakePty.isOutPaused, isFalse);
      expect(received, equals(['p1', 'p2']));
      expect(fakePty.ackCount, equals(2));
    });

    test(
      'flushes multiple pending acks when listener cancels while paused',
      () async {
        final fakePty = _FakeAckPty();
        final session = Pty2Session.wrap(fakePty);
        addTearDown(fakePty.close);

        final sub = session.textOutput.listen((_) {});
        fakePty.emit('x1');
        fakePty.emit('x2');
        fakePty.emit('x3');
        sub.pause();
        // Wait a timer turn so _flushScheduledAck holds pending acks.
        await Future<void>.delayed(.zero);
        expect(fakePty.ackCount, equals(0));

        await sub.cancel();
        expect(fakePty.ackCount, equals(3));
        await Future<void>.delayed(.zero);
        expect(fakePty.ackCount, equals(3));
      },
    );

    test(
      'flushes all queued acks when cancelled before Timer.run fires',
      () async {
        final fakePty = _FakeAckPty();
        final session = Pty2Session.wrap(fakePty);
        addTearDown(fakePty.close);

        final sub = session.textOutput.listen((_) {});
        fakePty.emit('u1');
        fakePty.emit('u2');
        fakePty.emit('u3');
        expect(fakePty.ackCount, equals(0));

        await sub.cancel();
        await fakePty.waitForAcks(3);
        expect(fakePty.ackCount, equals(3));
      },
    );

    test('holds acks across pause-after-chunk before timer fires', () async {
      final fakePty = _FakeAckPty();
      final session = Pty2Session.wrap(fakePty);
      addTearDown(fakePty.close);

      final sub = session.textOutput.listen((_) {});
      addTearDown(sub.cancel);

      fakePty.emit('h1');
      fakePty.emit('h2');
      sub.pause();

      await Future<void>.delayed(.zero);
      expect(fakePty.ackCount, equals(0));

      sub.resume();
      await fakePty.waitForAcks(2);
      expect(fakePty.ackCount, equals(2));
    });

    test(
      'dual listeners emit 1 ack per chunk and hold while either is paused',
      () async {
        final fakePty = _FakeAckPty();
        final session = Pty2Session.wrap(fakePty);
        addTearDown(fakePty.close);

        final textReceived = <String>[];
        final byteReceived = <List<int>>[];
        final textSub = session.textOutput.listen(textReceived.add);
        final byteSub = session.output.listen(byteReceived.add);
        addTearDown(textSub.cancel);
        addTearDown(byteSub.cancel);

        fakePty.emit('d1');
        fakePty.emit('d2');
        expect(textReceived, equals(['d1', 'd2']));
        expect(byteReceived, hasLength(2));

        textSub.pause();
        expect(fakePty.isOutPaused, isTrue);
        await Future<void>.delayed(.zero);
        expect(fakePty.ackCount, equals(0));

        // Cancelling the paused listener releases the unpaused survivor.
        await textSub.cancel();
        await fakePty.waitForAcks(2);
        expect(fakePty.isOutPaused, isFalse);
        expect(fakePty.ackCount, equals(2));
      },
    );

    test(
      'does not double-pause upstream when both listeners pause simultaneously',
      () async {
        final fakePty = _FakeAckPty();
        final session = Pty2Session.wrap(fakePty);
        addTearDown(fakePty.close);

        final textSub = session.textOutput.listen((_) {});
        final byteSub = session.output.listen((_) {});
        addTearDown(textSub.cancel);
        addTearDown(byteSub.cancel);

        textSub.pause();
        byteSub.pause();
        expect(fakePty.isOutPaused, isTrue);

        textSub.resume();
        byteSub.resume();
        fakePty.emit('after-dual-resume');
        await fakePty.waitForAcks(1);
        expect(fakePty.isOutPaused, isFalse);
      },
    );

    test(
      'stops flushing pending acks if wrapped PTY closes mid-loop',
      () async {
        final fakePty = _FakeAckPty();
        final session = Pty2Session.wrap(fakePty);
        var doneReceived = false;

        final sub = session.textOutput.listen(
          (_) {},
          onDone: () => doneReceived = true,
        );
        addTearDown(sub.cancel);

        fakePty.onAck = (n) {
          if (n == 1) unawaited(fakePty.close());
        };

        fakePty.emit('r1');
        fakePty.emit('r2');
        fakePty.emit('r3');
        await Future<void>.delayed(.zero);
        expect(doneReceived, isTrue);
        expect(fakePty.ackCount, equals(1));
      },
    );

    test('still queues 1:1 acks when a synchronous listener throws', () async {
      final fakePty = _FakeAckPty();
      final session = Pty2Session.wrap(fakePty);
      addTearDown(fakePty.close);

      final errors = <Object>[];
      await runZonedGuarded(() async {
        final sub = session.textOutput.listen((chunk) {
          if (chunk == 'boom') throw StateError('listener failure');
        });
        addTearDown(sub.cancel);

        fakePty.emit('boom');
        fakePty.emit('ok');
        await fakePty.waitForAcks(2);
      }, (error, _) => errors.add(error));

      expect(errors, hasLength(1));
      expect(fakePty.ackCount, equals(2));
    });
  });
}
