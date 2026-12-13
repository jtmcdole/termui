import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:termui/termui.dart';
import 'package:termui_pty/termui_pty.dart';
import 'package:test/test.dart';

final class _MemoryPtyBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCode = Completer<int>();

  void emitText(String text) =>
      _output.add(Uint8List.fromList(utf8.encode(text)));

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void write(Uint8List bytes) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exitCode.isCompleted) _exitCode.complete(0);
  }

  @override
  Future<void> dispose() async {
    kill();
    await _output.close();
  }
}

ScrollbackLine _line(String label) => ScrollbackLine(
  width: 8,
  characters: label.split(''),
  attributes: Uint32List(label.length * 3),
);

String _lineText(ScrollbackLine line) {
  final out = StringBuffer();
  for (final ch in line.characters) {
    if (ch.isNotEmpty) out.write(ch);
  }
  return out.toString();
}

void main() {
  group('ScrollbackBuffer.setMaxLines', () {
    test('grows capacity preserving existing lines and order', () {
      final ring = ScrollbackBuffer(maxLines: 3);
      for (var i = 0; i < 5; i++) {
        ring.push(_line('L$i'));
      }
      expect(ring.retainedLines, equals(3));
      expect(ring.oldestLine, equals(2));

      ring.setMaxLines(6);
      expect(ring.maxLines, equals(6));
      expect(ring.clearSeq, equals(0));
      expect(ring.oldestLine, equals(2));
      expect(ring.totalLines, equals(5));
      expect(ring.retainedLines, equals(3));

      ring.push(_line('L5'));
      ring.push(_line('L6'));
      expect(ring.retainedLines, equals(5));
      expect([
        for (final l in ring.slice(2, 5)) _lineText(l),
      ], equals(['L2', 'L3', 'L4', 'L5', 'L6']));
    });

    test('shrinks capacity evicting oldest lines without bumping clearSeq', () {
      final ring = ScrollbackBuffer(maxLines: 10);
      for (var i = 0; i < 8; i++) {
        ring.push(_line('L$i'));
      }

      ring.setMaxLines(3);
      expect(ring.maxLines, equals(3));
      expect(ring.clearSeq, equals(0));
      expect(ring.totalLines, equals(8));
      expect(ring.oldestLine, equals(5));
      expect(ring.retainedLines, equals(3));
      expect(ring[4], isNull);
      expect([
        for (final l in ring.slice(5, 3)) _lineText(l),
      ], equals(['L5', 'L6', 'L7']));

      ring.push(_line('L8'));
      expect(ring.oldestLine, equals(6));
      expect(ring.retainedLines, equals(3));
      expect([
        for (final l in ring.slice(6, 3)) _lineText(l),
      ], equals(['L6', 'L7', 'L8']));
    });

    test('disables retention when shrunk to zero or negative', () {
      final ring = ScrollbackBuffer(maxLines: 5);
      for (var i = 0; i < 4; i++) {
        ring.push(_line('L$i'));
      }

      ring.setMaxLines(-10);
      expect(ring.maxLines, equals(0));
      expect(ring.clearSeq, equals(0));
      expect(ring.totalLines, equals(4));
      expect(ring.oldestLine, equals(4));
      expect(ring.retainedLines, equals(0));
      expect(ring.isEmpty, isTrue);

      ring.push(_line('L4'));
      expect(ring.totalLines, equals(5));
      expect(ring.oldestLine, equals(5));
      expect(ring.retainedLines, equals(0));
    });

    test('shrinks without compaction and pushes cleanly across wraparound', () {
      final ring = ScrollbackBuffer(maxLines: 10);
      for (var i = 0; i < 8; i++) {
        ring.push(_line('L$i'));
      }

      // 10 <= 6 * 2, so backing ring stays length 10 while maxLines becomes 6.
      ring.setMaxLines(6);
      expect(ring.maxLines, equals(6));
      expect(ring.oldestLine, equals(2));
      expect(ring.retainedLines, equals(6));
      expect([
        for (final l in ring.slice(2, 6)) _lineText(l),
      ], equals(['L2', 'L3', 'L4', 'L5', 'L6', 'L7']));

      // Push enough lines to wrap around the larger backing ring multiple times.
      for (var i = 8; i < 16; i++) {
        ring.push(_line('L$i'));
      }
      expect(ring.totalLines, equals(16));
      expect(ring.oldestLine, equals(10));
      expect(ring.retainedLines, equals(6));
      expect(ring[9], isNull);
      expect([
        for (final l in ring.slice(10, 6)) _lineText(l),
      ], equals(['L10', 'L11', 'L12', 'L13', 'L14', 'L15']));
    });

    test(
      'compacts wrapped ring cleanly when shrinking below half capacity',
      () {
        final ring = ScrollbackBuffer(maxLines: 10);
        for (var i = 0; i < 15; i++) {
          ring.push(_line('L$i'));
        }
        expect(ring.oldestLine, equals(5));

        ring.setMaxLines(3);
        expect(ring.maxLines, equals(3));
        expect(ring.oldestLine, equals(12));
        expect(ring.retainedLines, equals(3));
        expect([
          for (final l in ring.slice(12, 3)) _lineText(l),
        ], equals(['L12', 'L13', 'L14']));

        ring.push(_line('L15'));
        expect(ring.oldestLine, equals(13));
        expect([
          for (final l in ring.slice(13, 3)) _lineText(l),
        ], equals(['L13', 'L14', 'L15']));
      },
    );

    test('grows from zero capacity and ignores unchanged maxLines', () {
      final ring = ScrollbackBuffer(maxLines: 0);
      ring.push(_line('L0'));
      ring.push(_line('L1'));
      expect(ring.retainedLines, equals(0));
      expect(ring.oldestLine, equals(2));

      ring.setMaxLines(0);
      expect(ring.maxLines, equals(0));

      ring.setMaxLines(3);
      expect(ring.maxLines, equals(3));
      expect(ring.oldestLine, equals(2));
      expect(ring.totalLines, equals(2));
      expect(ring.retainedLines, equals(0));

      ring.push(_line('L2'));
      ring.push(_line('L3'));
      expect(ring.oldestLine, equals(2));
      expect(ring.totalLines, equals(4));
      expect([
        for (final l in ring.slice(2, 2)) _lineText(l),
      ], equals(['L2', 'L3']));
    });

    test(
      'handles large 64-bit maxLines sentinel without overflow or eager allocation',
      () {
        final buf = ScrollbackBuffer(maxLines: 4);
        buf.push(_line('A'));
        buf.push(_line('B'));

        buf.setMaxLines(0x7FFFFFFFFFFFFFFF);

        expect(buf.maxLines, equals(0x7FFFFFFFFFFFFFFF));
        expect(buf.retainedLines, equals(2));
        expect([
          for (var i = 0; i < buf.retainedLines; i++) _lineText(buf[i]!),
        ], equals(['A', 'B']));
      },
    );
  });

  group('VirtualTerminal.setMaxScrollbackLines', () {
    test(
      'clamps viewportOffset, prunes prompt lines, and evicts direct Kitty placements on shrink',
      () {
        final vt = VirtualTerminal(
          width: 20,
          height: 3,
          maxScrollbackLines: 20,
        );
        addTearDown(vt.dispose);

        var notifications = 0;
        vt.addListener(() => notifications++);

        // Record OSC 133;A prompts across scrolling rows.
        for (var i = 0; i < 10; i++) {
          vt.writeString('\x1b]133;A\x07line-$i\r\n');
        }
        // Place a direct Kitty image into scrollback at row -8 (1 row tall)
        // and another within the shrunk limit at row -2 (1 row tall).
        vt.imageRegistry.registerPlacement(
          const KittyPlacement(
            imageId: 1,
            placementId: 1,
            gridCol: 0,
            gridRow: -8,
            cols: 2,
            rows: 1,
          ),
        );
        vt.imageRegistry.registerPlacement(
          const KittyPlacement(
            imageId: 2,
            placementId: 1,
            gridCol: 0,
            gridRow: -2,
            cols: 2,
            rows: 1,
          ),
        );

        vt.viewportOffset = 8;
        expect(vt.viewportOffset, equals(8));
        expect(vt.scrollback.retainedLines, greaterThanOrEqualTo(8));
        notifications = 0;

        // No-op when unchanged.
        vt.setMaxScrollbackLines(20);
        expect(notifications, equals(0));

        vt.setMaxScrollbackLines(3);

        expect(vt.scrollback.maxLines, equals(3));
        expect(vt.scrollback.retainedLines, equals(3));
        expect(vt.viewportOffset, equals(3));
        expect(vt.imageRegistry.viewportScrollOffset, equals(3));
        expect(
          vt.promptLineIndices.every(
            (line) => line >= vt.scrollback.oldestLine,
          ),
          isTrue,
        );
        expect(
          vt.imageRegistry.allPlacements.map((p) => p.imageId),
          equals([2]),
        );
        expect(notifications, greaterThan(0));
      },
    );

    test(
      'shrink to 0 preserves straddling direct placements and advances discarded lines on subsequent output',
      () {
        final vt = VirtualTerminal(
          width: 20,
          height: 3,
          maxScrollbackLines: 10,
        );
        addTearDown(vt.dispose);

        for (var i = 0; i < 6; i++) {
          vt.writeString('\x1b]133;A\x07row-$i\r\n');
        }
        // Fully above active screen (gridRow + rows == 0 -> evicted at 0).
        vt.imageRegistry.registerPlacement(
          const KittyPlacement(
            imageId: 10,
            placementId: 1,
            gridCol: 0,
            gridRow: -1,
            cols: 2,
            rows: 1,
          ),
        );
        // Straddles top edge onto active row 0 (gridRow + rows == 1 -> kept).
        vt.imageRegistry.registerPlacement(
          const KittyPlacement(
            imageId: 11,
            placementId: 1,
            gridCol: 0,
            gridRow: -1,
            cols: 2,
            rows: 2,
          ),
        );

        vt.viewportOffset = 3;
        final clearSeqBefore = vt.scrollback.clearSeq;
        vt.setMaxScrollbackLines(0);

        expect(vt.scrollback.maxLines, equals(0));
        expect(vt.scrollback.retainedLines, equals(0));
        expect(vt.scrollback.clearSeq, equals(clearSeqBefore));
        expect(vt.scrollback.oldestLine, equals(vt.scrollback.totalLines));
        expect(vt.viewportOffset, equals(0));
        expect(vt.imageRegistry.viewportScrollOffset, equals(0));
        expect(
          vt.imageRegistry.allPlacements.map((p) => p.imageId),
          equals([11]),
        );

        final totalBefore = vt.scrollback.totalLines;
        vt.writeString('after-zero-1\r\nafter-zero-2\r\n');
        expect(vt.scrollback.retainedLines, equals(0));
        expect(vt.scrollback.totalLines, greaterThan(totalBefore));
        expect(vt.scrollback.oldestLine, equals(vt.scrollback.totalLines));
      },
    );

    test(
      'shrink while alternate screen is active preserves alt-screen placements and restores clamped viewport',
      () {
        final vt = VirtualTerminal(
          width: 20,
          height: 3,
          maxScrollbackLines: 20,
        );
        addTearDown(vt.dispose);

        for (var i = 0; i < 8; i++) {
          vt.writeString('prim-$i\r\n');
        }
        vt.imageRegistry.registerPlacement(
          const KittyPlacement(
            imageId: 20,
            placementId: 1,
            gridCol: 0,
            gridRow: -5,
            cols: 2,
            rows: 1,
          ),
        );

        // Enter alternate screen (?1049h) and register an alt-screen placement.
        vt.writeString('\x1b[?1049h');
        vt.imageRegistry.registerPlacement(
          const KittyPlacement(
            imageId: 21,
            placementId: 1,
            gridCol: 0,
            gridRow: 0,
            cols: 2,
            rows: 1,
            isAltScreen: true,
          ),
        );

        vt.setMaxScrollbackLines(2);

        expect(vt.scrollback.maxLines, equals(2));
        expect(vt.scrollback.retainedLines, equals(2));
        expect(vt.imageRegistry.viewportScrollOffset, equals(0));
        expect(
          vt.imageRegistry.allPlacements.map((p) => p.imageId),
          equals([21]),
        );

        // Exit alternate screen (?1049l): primary buffer retains 2 lines.
        vt.writeString('\x1b[?1049l');
        expect(vt.scrollback.retainedLines, equals(2));
        expect(vt.viewportOffset, equals(0));
      },
    );
  });

  group('PtyRouterSession.setMaxScrollbackLines', () {
    test('updates live routed session terminal scrollback capacity', () async {
      final router = PtyRouter();
      final backend = _MemoryPtyBackend();
      addTearDown(router.dispose);

      final session = router.createSession(
        backend: backend,
        initialCols: 20,
        initialRows: 2,
        maxScrollbackLines: 10,
      );
      final port = session.openPort();
      addTearDown(port.dispose);

      for (var i = 0; i < 8; i++) {
        backend.emitText('row-$i\r\n');
      }
      await pumpEventQueue();
      expect(
        port.scrollbackWindow.totalLines - port.scrollbackWindow.oldestLine,
        greaterThanOrEqualTo(6),
      );

      var portNotifications = 0;
      port.addListener(() => portNotifications++);

      session.setMaxScrollbackLines(2);
      expect(session.terminal.scrollback.maxLines, equals(2));
      expect(
        port.scrollbackWindow.totalLines - port.scrollbackWindow.oldestLine,
        equals(2),
      );
      expect(portNotifications, greaterThan(0));

      await session.dispose();
      // Safe no-op after disposal.
      session.setMaxScrollbackLines(100);
      expect(session.terminal.scrollback.maxLines, equals(2));
    });
  });
}
