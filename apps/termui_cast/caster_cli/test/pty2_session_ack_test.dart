import 'dart:async';

import 'package:pty2/pty2.dart';
import 'package:termui_caster_cli/src/pty_process_adapter.dart';
import 'package:test/test.dart';

final class _FakeAckPty implements PseudoTerminal {
  final StreamController<String> _out = StreamController<String>(sync: true);
  Completer<void>? ackCompleter;
  int ackCount = 0;

  void emit(String chunk) => _out.add(chunk);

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

        fakePty.ackCompleter = Completer<void>();
        fakePty.emit('c1');
        fakePty.emit('c2');
        fakePty.emit('c3');
        fakePty.emit('c4');
        expect(fakePty.ackCount, equals(0));

        await fakePty.ackCompleter!.future.timeout(const Duration(seconds: 2));
        expect(received, equals(['c1', 'c2', 'c3', 'c4']));
        expect(fakePty.ackCount, equals(4));
      },
    );

    test('preserves pending ack count across pause and resume', () async {
      final fakePty = _FakeAckPty();
      final session = Pty2Session.wrap(fakePty);
      addTearDown(fakePty.close);

      final sub = session.textOutput.listen((_) {});
      addTearDown(sub.cancel);

      sub.pause();
      fakePty.emit('p1');
      fakePty.emit('p2');
      expect(fakePty.ackCount, equals(0));

      fakePty.ackCompleter = Completer<void>();
      sub.resume();
      await fakePty.ackCompleter!.future.timeout(const Duration(seconds: 2));
      expect(fakePty.ackCount, equals(2));
    });

    test('flushes pending ack when listener cancels while paused', () async {
      final fakePty = _FakeAckPty();
      final session = Pty2Session.wrap(fakePty);
      addTearDown(fakePty.close);

      final sub = session.textOutput.listen((_) {});
      sub.pause();
      fakePty.emit('x1');
      expect(fakePty.ackCount, equals(0));

      await sub.cancel();
      expect(fakePty.ackCount, equals(1));
    });
  });
}
