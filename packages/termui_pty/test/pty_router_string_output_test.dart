import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pty2/pty2.dart';
import 'package:termui_pty/termui_pty.dart';
import 'package:test/test.dart';

final class _FakeAckPty implements PseudoTerminal {
  final StreamController<String> _out = StreamController<String>();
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
      'Pty2RoutedBackend delivers outputStrings and acks synchronously under burst budget',
      () async {
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrap(fakePty, ackProcessed: true);
        addTearDown(() async {
          await backend.dispose();
          await fakePty.close();
        });

        final seen = <String>[];
        final first = Completer<void>();
        final sub = backend.outputStrings.listen((chunk) {
          seen.add(chunk);
          if (!first.isCompleted) {
            first.complete();
          }
        });
        addTearDown(sub.cancel);

        fakePty.emit('hello');
        await first.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(Duration.zero);

        expect(seen, equals(<String>['hello']));
        expect(fakePty.ackCount, equals(1));
      },
    );

    test(
      'Pty2RoutedBackend defers ack via Timer.run once 1 MiB burst budget is exceeded',
      () async {
        final fakePty = _FakeAckPty();
        final backend = Pty2RoutedBackend.wrap(fakePty, ackProcessed: true);
        addTearDown(() async {
          await backend.dispose();
          await fakePty.close();
        });

        final chunk = 'A' * (600 * 1024);
        final delivered = Completer<void>();
        var count = 0;
        final sub = backend.outputStrings.listen((_) {
          count++;
          if (count == 2 && !delivered.isCompleted) {
            delivered.complete();
          }
        });
        addTearDown(sub.cancel);

        fakePty.emit(chunk);
        fakePty.emit(chunk);
        await delivered.future.timeout(const Duration(seconds: 2));
        // First chunk acked synchronously; second exceeded 1 MiB and is deferred.
        expect(fakePty.ackCount, equals(1));

        // After a timer turn the deferred ack flushes.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(fakePty.ackCount, equals(2));
      },
    );

    test(
      'PtyRouter consumes outputStrings directly and forwards lazy UTF-8 to byte pipes',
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

        final pipe = session.openBytePipe();
        final pipeBytes = <int>[];
        final pipeGot = Completer<void>();
        final pipeSub = pipe.stream.listen((bytes) {
          pipeBytes.addAll(bytes);
          if (!pipeGot.isCompleted) pipeGot.complete();
        });
        addTearDown(pipeSub.cancel);

        fakePty.emit('direct-str');
        await pipeGot.future.timeout(const Duration(seconds: 2));

        expect(
          utf8.decode(Uint8List.fromList(pipeBytes)),
          equals('direct-str'),
        );
      },
    );
  });
}
