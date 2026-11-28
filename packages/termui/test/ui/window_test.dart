import 'package:termui/src/window_title.dart';
import 'package:termui/termui.dart';
import 'package:test/test.dart';

import '../helpers/buffer_helpers.dart';

void main() {
  setUp(() {
    FocusManager.instance.setPrimaryFocus(null);
  });

  group('WindowElement drag, resize, and chrome', () {
    test('title press, drag (4, 3), release, then drag fires onPan once', () {
      final panEvents = <(int, int)>[];
      final win = Window(
        title: 'Demo',
        width: 20,
        height: 8,
        onPan: (dx, dy) => panEvents.add((dx, dy)),
        child: const SizedBox.shrink(),
      );
      final el = win.createElement() as WindowElement..mount(null);
      el.layout(BoxConstraints.tight(const Size(20, 8)));

      // Title ' Demo ' is centered at x = (20 - 6) ~/ 2 = 7..12 on y = 0.
      expect(win.isPositionOnTitle(8, 0), isTrue);

      el.handleMouseEvent(
        const MouseEvent(x: 8, y: 0, button: .left, type: .press),
        8,
        0,
      );
      el.handleMouseEvent(
        const MouseEvent(x: 12, y: 3, button: .left, type: .drag),
        12,
        3,
      );
      el.handleMouseEvent(
        const MouseEvent(x: 12, y: 3, button: .left, type: .release),
        12,
        3,
      );
      el.handleMouseEvent(
        const MouseEvent(x: 16, y: 6, button: .left, type: .drag),
        16,
        6,
      );

      expect(panEvents, [(4, 3)]);
    });

    test('bottom-right corner drag clamps onResize to (10, 5)', () {
      final resizeEvents = <(int, int)>[];
      final win = Window(
        title: 'Resize',
        width: 12,
        height: 6,
        onResize: (w, h) => resizeEvents.add((w, h)),
        child: const SizedBox.shrink(),
      );
      final el = win.createElement() as WindowElement..mount(null);
      el.layout(BoxConstraints.tight(const Size(12, 6)));

      // Press at bottom-right corner (11, 5), drag inward by (-5, -3).
      el.handleMouseEvent(
        const MouseEvent(x: 11, y: 5, button: .left, type: .press),
        11,
        5,
      );
      el.handleMouseEvent(
        const MouseEvent(x: 6, y: 2, button: .left, type: .drag),
        6,
        2,
      );

      expect(resizeEvents, [(10, 5)]);
    });

    test(
      'bottom-left corner drag clamps onResize to (10, 5) and fires onPan(actualDx, 0)',
      () {
        final panEvents = <(int, int)>[];
        final resizeEvents = <(int, int)>[];
        final win = Window(
          title: 'Resize',
          width: 12,
          height: 6,
          onPan: (dx, dy) => panEvents.add((dx, dy)),
          onResize: (w, h) => resizeEvents.add((w, h)),
          child: const SizedBox.shrink(),
        );
        final el = win.createElement() as WindowElement..mount(null);
        el.layout(BoxConstraints.tight(const Size(12, 6)));

        // Press at bottom-left corner (0, 5), drag right+up by (+5, -3).
        // newWidth = max(10, 12 - 5) = 10, actualDx = 12 - 10 = 2.
        el.handleMouseEvent(
          const MouseEvent(x: 0, y: 5, button: .left, type: .press),
          0,
          5,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 5, y: 2, button: .left, type: .drag),
          5,
          2,
        );

        expect(panEvents, [(2, 0)]);
        expect(resizeEvents, [(10, 5)]);
      },
    );

    test('showCloseButton paints [x] at offset.dx + w - 4', () {
      final buffer = Buffer.blank(25, 10);
      final win = Window(
        title: 'App',
        width: 16,
        height: 6,
        showCloseButton: true,
        child: const SizedBox.shrink(),
      );
      final el = win.createElement()..mount(null);
      el.layout(BoxConstraints.tight(const Size(16, 6)));
      el.paint(buffer, const Offset(3, 2));

      final topRow = bufferRowText(buffer, 2);
      // offset.dx (3) + w (16) - 4 = 15.
      expect(topRow.substring(15, 18), '[x]');
    });

    test('showCloseButton is suppressed when width is 5 (< 6)', () {
      final buffer = Buffer.blank(10, 6);
      final win = Window(
        title: 'A',
        width: 5,
        height: 4,
        showCloseButton: true,
        child: const SizedBox.shrink(),
      );
      final el = win.createElement()..mount(null);
      el.layout(BoxConstraints.tight(const Size(5, 4)));
      el.paint(buffer, Offset.zero);

      expect(bufferRowText(buffer, 0).substring(0, 5), '┌ A ┐');
    });

    test(
      'isPositionOnTitle handles empty, truncated, and suppressed titles',
      () {
        final emptyTitle = Window(
          title: '',
          width: 12,
          height: 5,
          child: const SizedBox.shrink(),
        );
        expect(emptyTitle.isPositionOnTitle(5, 0), isFalse);

        final suppressed = Window(
          title: 'Very Long Title',
          width: 5,
          height: 5,
          child: const SizedBox.shrink(),
        );
        expect(suppressed.isPositionOnTitle(2, 0), isFalse);

        final truncated = Window(
          title: 'Very Long Title',
          width: 12,
          height: 5,
          child: const SizedBox.shrink(),
        );
        // Displayed title: ' Very Lo… ' (10 cells), centered at titleX = 1..10.
        expect(truncated.isPositionOnTitle(1, 0), isTrue);
        expect(truncated.isPositionOnTitle(10, 0), isTrue);
        expect(truncated.isPositionOnTitle(0, 0), isFalse);
        expect(truncated.isPositionOnTitle(1, 1), isFalse);
      },
    );

    test('compact 1x3 window skips wide continuation cells', () {
      final buffer = Buffer.blank(5, 5);
      // Wide char at (1, 1) places a '' continuation cell at (2, 1).
      buffer.writeString(1, 1, '漢', Style.empty);
      expect(buffer.getCharacter(2, 1), '');

      const borderFg = Color(255, 0, 0);
      final win = Window(
        title: 'X',
        width: 1,
        height: 3,
        borderStyle: const Style(foreground: borderFg),
        child: const SizedBox.shrink(),
      );
      final el = win.createElement()..mount(null);
      el.layout(BoxConstraints.tight(const Size(1, 3)));
      el.paint(buffer, const Offset(2, 0));

      expect(buffer.getCharacter(2, 0), ' ');
      expect(buffer.getForeground(2, 0), borderFg.argb);
      expect(buffer.getCharacter(2, 1), '');
      expect(buffer.getForeground(2, 1), isNot(borderFg.argb));
      expect(buffer.getCharacter(2, 2), ' ');
      expect(buffer.getForeground(2, 2), borderFg.argb);
    });

    test(
      'onMouseEvent forwards all events, body clicks isolate drag, and globalX/globalY drive pan',
      () {
        final forwarded = <(MouseEventType, int, int)>[];
        final panEvents = <(int, int)>[];
        final resizeEvents = <(int, int)>[];
        final win = Window(
          title: 'Demo',
          width: 20,
          height: 8,
          onMouseEvent: (e, lx, ly) => forwarded.add((e.type, lx, ly)),
          onPan: (dx, dy) => panEvents.add((dx, dy)),
          onResize: (w, h) => resizeEvents.add((w, h)),
          child: const SizedBox.shrink(),
        );
        final el = win.createElement() as WindowElement..mount(null);
        el.layout(BoxConstraints.tight(const Size(20, 8)));

        // Body click + drag should not trigger pan or resize, but still forward.
        el.handleMouseEvent(
          const MouseEvent(x: 5, y: 3, button: .left, type: .press),
          5,
          3,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 10, y: 5, button: .left, type: .drag),
          10,
          5,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 10, y: 5, button: .none, type: .move),
          10,
          5,
        );
        expect(panEvents, isEmpty);
        expect(resizeEvents, isEmpty);

        // Title drag using globalX/globalY while local x/y stay fixed.
        el.handleMouseEvent(
          const MouseEvent(
            x: 8,
            y: 0,
            globalX: 100,
            globalY: 50,
            button: .left,
            type: .press,
          ),
          8,
          0,
        );
        el.handleMouseEvent(
          const MouseEvent(
            x: 8,
            y: 0,
            globalX: 107,
            globalY: 54,
            button: .left,
            type: .drag,
          ),
          8,
          0,
        );
        el.handleMouseEvent(
          const MouseEvent(
            x: 8,
            y: 0,
            globalX: 107,
            globalY: 54,
            button: .left,
            type: .release,
          ),
          8,
          0,
        );

        expect(panEvents, [(7, 4)]);
        expect(resizeEvents, isEmpty);
        expect(forwarded, [
          (MouseEventType.press, 5, 3),
          (MouseEventType.drag, 10, 5),
          (MouseEventType.move, 10, 5),
          (MouseEventType.press, 8, 0),
          (MouseEventType.drag, 8, 0),
          (MouseEventType.release, 8, 0),
        ]);
      },
    );

    test('formatWindowTitle boundary cases', () {
      expect(formatWindowTitle('Demo', 8), ' Demo ');
      expect(formatWindowTitle('ABCDE', 8), ' ABC… ');
      expect(formatWindowTitle('ABCDE', 6), ' A… ');
      expect(formatWindowTitle('ABCDE', 5), '');
      // Wide CJK: maxPrefixWidth = 1 at width 6 cannot fit a 2-cell grapheme.
      expect(formatWindowTitle('漢字世界', 6), '');
      expect(formatWindowTitle('漢字世界', 7), ' 漢… ');
      expect(formatWindowTitle('漢字測試題', 10), ' 漢字… ');
      // Pure zero-width titles are suppressed; leading zero-width is skipped.
      expect(formatWindowTitle('\u200B\u200D', 10), '');
      expect(formatWindowTitle('\u200B漢字測試題', 10), ' 漢字… ');
    });

    test(
      'wide CJK and emoji titles truncate and center by cell width without overrunning right border',
      () {
        // 5-grapheme CJK title (10 terminal cells) in width 10 window.
        final cjkBuffer = Buffer.blank(16, 6);
        final cjkWin = Window(
          title: '漢字測試題',
          width: 10,
          height: 5,
          child: const SizedBox.shrink(),
        );
        final cjkEl = cjkWin.createElement()..mount(null);
        cjkEl.layout(BoxConstraints.tight(const Size(10, 5)));
        cjkEl.paint(cjkBuffer, const Offset(1, 1));

        final cjkTopRow = [
          for (var x = 1; x < 11; x++) cjkBuffer.getCharacter(x, 1),
        ].join();
        expect(cjkTopRow, '┌ 漢字… ─┐');
        expect(cjkBuffer.getCharacter(10, 1), '┐');
        expect(cjkBuffer.getCharacter(11, 1), ' ');
        expect(cjkWin.isPositionOnTitle(0, 0), isFalse);
        expect(cjkWin.isPositionOnTitle(1, 0), isTrue);
        expect(cjkWin.isPositionOnTitle(3, 0), isTrue);
        expect(cjkWin.isPositionOnTitle(7, 0), isTrue);
        expect(cjkWin.isPositionOnTitle(8, 0), isFalse);
        expect(cjkWin.isPositionOnTitle(9, 0), isFalse);

        // 5-grapheme wide emoji title (10 terminal cells) in width 10 window.
        final emojiBuffer = Buffer.blank(16, 5);
        final emojiWin = Window(
          title: '🚀🔥🌟🎉🎯',
          width: 10,
          height: 5,
          child: const SizedBox.shrink(),
        );
        final emojiEl = emojiWin.createElement()..mount(null);
        emojiEl.layout(BoxConstraints.tight(const Size(10, 5)));
        emojiEl.paint(emojiBuffer, Offset.zero);

        final emojiTopRow = [
          for (var x = 0; x < 10; x++) emojiBuffer.getCharacter(x, 0),
        ].join();
        expect(emojiTopRow, '┌ 🚀🔥… ─┐');
        expect(emojiBuffer.getCharacter(9, 0), '┐');
        expect(emojiBuffer.getCharacter(10, 0), ' ');

        // Fitting wide title centers and hit-tests by terminal cell width.
        final fitBuffer = Buffer.blank(12, 5);
        final fitWin = Window(
          title: '漢字',
          width: 10,
          height: 5,
          child: const SizedBox.shrink(),
        );
        final fitEl = fitWin.createElement()..mount(null);
        fitEl.layout(BoxConstraints.tight(const Size(10, 5)));
        fitEl.paint(fitBuffer, Offset.zero);

        final fitTopRow = [
          for (var x = 0; x < 10; x++) fitBuffer.getCharacter(x, 0),
        ].join();
        expect(fitTopRow, '┌─ 漢字 ─┐');
        expect(fitWin.isPositionOnTitle(1, 0), isFalse);
        expect(fitWin.isPositionOnTitle(2, 0), isTrue);
        expect(fitWin.isPositionOnTitle(7, 0), isTrue);
        expect(fitWin.isPositionOnTitle(8, 0), isFalse);

        // Pure zero-width title is suppressed and does not paint blank gap.
        final zwBuffer = Buffer.blank(10, 5);
        final zwWin = Window(
          title: '\u200B',
          width: 10,
          height: 5,
          child: const SizedBox.shrink(),
        );
        final zwEl = zwWin.createElement()..mount(null);
        zwEl.layout(BoxConstraints.tight(const Size(10, 5)));
        zwEl.paint(zwBuffer, Offset.zero);
        expect(bufferRowText(zwBuffer, 0), '┌────────┐');
        expect(zwWin.isPositionOnTitle(4, 0), isFalse);
      },
    );

    test(
      'long title with showCloseButton preserves [x] and excludes [x] from title hit-test',
      () {
        final buffer = Buffer.blank(12, 6);
        final win = Window(
          title: 'Settings',
          width: 12,
          height: 6,
          showCloseButton: true,
          child: const SizedBox.shrink(),
        );
        final el = win.createElement()..mount(null);
        el.layout(BoxConstraints.tight(const Size(12, 6)));
        el.paint(buffer, Offset.zero);

        expect(bufferRowText(buffer, 0), '┌ Sett… [x]┐');
        expect(win.isPositionOnTitle(1, 0), isTrue);
        expect(win.isPositionOnTitle(7, 0), isTrue);
        expect(win.isPositionOnTitle(8, 0), isFalse);
        expect(win.isPositionOnTitle(9, 0), isFalse);
        expect(win.isPositionOnTitle(10, 0), isFalse);

        // Narrow window with showCloseButton suppresses title once effectiveWidth <= 5.
        final narrowBuffer = Buffer.blank(8, 5);
        final narrowWin = Window(
          title: 'Very Long Title',
          width: 8,
          height: 5,
          showCloseButton: true,
          child: const SizedBox.shrink(),
        );
        final narrowEl = narrowWin.createElement()..mount(null);
        narrowEl.layout(BoxConstraints.tight(const Size(8, 5)));
        narrowEl.paint(narrowBuffer, Offset.zero);

        expect(bufferRowText(narrowBuffer, 0), '┌───[x]┐');
        expect(narrowWin.isPositionOnTitle(4, 0), isFalse);
      },
    );

    test(
      'wide CJK and emoji titles with showCloseButton preserve [x] and right border',
      () {
        final cjkBuffer = Buffer.blank(16, 6);
        final cjkWin = Window(
          title: '漢字測試題',
          width: 13,
          height: 6,
          showCloseButton: true,
          child: const SizedBox.shrink(),
        );
        final cjkEl = cjkWin.createElement()..mount(null);
        cjkEl.layout(BoxConstraints.tight(const Size(13, 6)));
        cjkEl.paint(cjkBuffer, Offset.zero);

        final cjkTopRow = [
          for (var x = 0; x < 13; x++) cjkBuffer.getCharacter(x, 0),
        ].join();
        expect(cjkTopRow, '┌ 漢字… ─[x]┐');
        expect(cjkBuffer.getCharacter(9, 0), '[');
        expect(cjkBuffer.getCharacter(10, 0), 'x');
        expect(cjkBuffer.getCharacter(11, 0), ']');
        expect(cjkBuffer.getCharacter(12, 0), '┐');
        expect(cjkBuffer.getCharacter(13, 0), ' ');
        expect(cjkWin.isPositionOnTitle(7, 0), isTrue);
        expect(cjkWin.isPositionOnTitle(8, 0), isFalse);
        expect(cjkWin.isPositionOnTitle(9, 0), isFalse);

        final emojiBuffer = Buffer.blank(16, 6);
        final emojiWin = Window(
          title: '🚀🔥🌟🎉🎯',
          width: 13,
          height: 6,
          showCloseButton: true,
          child: const SizedBox.shrink(),
        );
        final emojiEl = emojiWin.createElement()..mount(null);
        emojiEl.layout(BoxConstraints.tight(const Size(13, 6)));
        emojiEl.paint(emojiBuffer, Offset.zero);

        final emojiTopRow = [
          for (var x = 0; x < 13; x++) emojiBuffer.getCharacter(x, 0),
        ].join();
        expect(emojiTopRow, '┌ 🚀🔥… ─[x]┐');
        expect(emojiBuffer.getCharacter(12, 0), '┐');
        expect(emojiWin.isPositionOnTitle(9, 0), isFalse);
      },
    );

    test(
      'showCloseButton hybrid centering uses effectiveWidth when slack <= 8 and full width when slack > 8',
      () {
        // ' App ' has displayWidth = 5.
        // slack = (width - 5) - 5 = width - 10.

        // width = 16 -> slack = 6 <= 8 -> Option A: offsetX = (13 - 5) ~/ 2 = 4.
        final w16Buf = Buffer.blank(16, 5);
        final w16 = Window(
          title: 'App',
          width: 16,
          height: 5,
          showCloseButton: true,
          child: const SizedBox.shrink(),
        );
        final w16El = w16.createElement()..mount(null);
        w16El.layout(BoxConstraints.tight(const Size(16, 5)));
        w16El.paint(w16Buf, Offset.zero);
        expect(bufferRowText(w16Buf, 0), '┌─── App ───[x]┐');
        expect(w16.isPositionOnTitle(4, 0), isTrue);
        expect(w16.isPositionOnTitle(8, 0), isTrue);
        expect(w16.isPositionOnTitle(9, 0), isFalse);

        // width = 18 -> slack = 8 <= 8 (exact threshold) -> Option A: offsetX = (15 - 5) ~/ 2 = 5.
        final w18Buf = Buffer.blank(18, 5);
        final w18 = Window(
          title: 'App',
          width: 18,
          height: 5,
          showCloseButton: true,
          child: const SizedBox.shrink(),
        );
        final w18El = w18.createElement()..mount(null);
        w18El.layout(BoxConstraints.tight(const Size(18, 5)));
        w18El.paint(w18Buf, Offset.zero);
        expect(bufferRowText(w18Buf, 0), '┌──── App ────[x]┐');
        expect(w18.isPositionOnTitle(4, 0), isFalse);
        expect(w18.isPositionOnTitle(5, 0), isTrue);
        expect(w18.isPositionOnTitle(9, 0), isTrue);
        expect(w18.isPositionOnTitle(10, 0), isFalse);

        // width = 19 -> slack = 9 > 8 (just above threshold) -> Option B: offsetX = (19 - 5) ~/ 2 = 7.
        final w19Buf = Buffer.blank(19, 5);
        final w19 = Window(
          title: 'App',
          width: 19,
          height: 5,
          showCloseButton: true,
          child: const SizedBox.shrink(),
        );
        final w19El = w19.createElement()..mount(null);
        w19El.layout(BoxConstraints.tight(const Size(19, 5)));
        w19El.paint(w19Buf, Offset.zero);
        expect(bufferRowText(w19Buf, 0), '┌────── App ───[x]┐');
        expect(w19.isPositionOnTitle(6, 0), isFalse);
        expect(w19.isPositionOnTitle(7, 0), isTrue);
        expect(w19.isPositionOnTitle(11, 0), isTrue);
        expect(w19.isPositionOnTitle(12, 0), isFalse);

        // width = 20 -> slack = 10 > 8 -> Option B: offsetX = (20 - 5) ~/ 2 = 7.
        final w20Buf = Buffer.blank(20, 5);
        final w20 = Window(
          title: 'App',
          width: 20,
          height: 5,
          showCloseButton: true,
          child: const SizedBox.shrink(),
        );
        final w20El = w20.createElement()..mount(null);
        w20El.layout(BoxConstraints.tight(const Size(20, 5)));
        w20El.paint(w20Buf, Offset.zero);
        expect(bufferRowText(w20Buf, 0), '┌────── App ────[x]┐');

        // width = 40 -> slack = 30 > 8 -> Option B: offsetX = (40 - 5) ~/ 2 = 17.
        final w40Layout = layoutWindowTitle('App', 40, showCloseButton: true);
        expect(w40Layout, (text: ' App ', offsetX: 17, width: 5));
      },
    );

    test(
      'wheel press on title bar or bottom corners does not latch drag or resize',
      () {
        final panEvents = <(int, int)>[];
        final resizeEvents = <(int, int)>[];
        final forwarded = <(MouseButton, MouseEventType)>[];
        final win = Window(
          title: 'Demo',
          width: 20,
          height: 8,
          onPan: (dx, dy) => panEvents.add((dx, dy)),
          onResize: (w, h) => resizeEvents.add((w, h)),
          onMouseEvent: (e, _, _) => forwarded.add((e.button, e.type)),
          child: const SizedBox.shrink(),
        );
        final el = win.createElement() as WindowElement..mount(null);
        el.layout(BoxConstraints.tight(const Size(20, 8)));

        // Wheel scroll on title bar (no matching release) must not latch pan.
        el.handleMouseEvent(
          const MouseEvent(x: 8, y: 0, button: .wheelUp, type: .press),
          8,
          0,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 12, y: 3, button: .left, type: .drag),
          12,
          3,
        );

        // Wheel scroll on bottom-right corner must not latch resize.
        el.handleMouseEvent(
          const MouseEvent(x: 19, y: 7, button: .wheelDown, type: .press),
          19,
          7,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 15, y: 5, button: .left, type: .drag),
          15,
          5,
        );

        // Wheel scroll on bottom-left corner must not latch resize/pan.
        el.handleMouseEvent(
          const MouseEvent(x: 0, y: 7, button: .wheelUp, type: .press),
          0,
          7,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 3, y: 5, button: .left, type: .drag),
          3,
          5,
        );

        expect(panEvents, isEmpty);
        expect(resizeEvents, isEmpty);
        expect(
          forwarded,
          containsAll([
            (MouseButton.wheelUp, MouseEventType.press),
            (MouseButton.wheelDown, MouseEventType.press),
          ]),
        );
      },
    );

    test(
      'right and middle presses on title bar or corners do not start pan or resize',
      () {
        final panEvents = <(int, int)>[];
        final resizeEvents = <(int, int)>[];
        final win = Window(
          title: 'Demo',
          width: 20,
          height: 8,
          onPan: (dx, dy) => panEvents.add((dx, dy)),
          onResize: (w, h) => resizeEvents.add((w, h)),
          child: const SizedBox.shrink(),
        );
        final el = win.createElement() as WindowElement..mount(null);
        el.layout(BoxConstraints.tight(const Size(20, 8)));

        el.handleMouseEvent(
          const MouseEvent(x: 8, y: 0, button: .right, type: .press),
          8,
          0,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 12, y: 3, button: .right, type: .drag),
          12,
          3,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 19, y: 7, button: .middle, type: .press),
          19,
          7,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 15, y: 5, button: .middle, type: .drag),
          15,
          5,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 0, y: 7, button: .right, type: .press),
          0,
          7,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 3, y: 5, button: .right, type: .drag),
          3,
          5,
        );

        expect(panEvents, isEmpty);
        expect(resizeEvents, isEmpty);
      },
    );

    test(
      'wheel or right press mid-drag does not cancel active left-button pan and X10 release ends it',
      () {
        final panEvents = <(int, int)>[];
        final win = Window(
          title: 'Demo',
          width: 20,
          height: 8,
          onPan: (dx, dy) => panEvents.add((dx, dy)),
          child: const SizedBox.shrink(),
        );
        final el = win.createElement() as WindowElement..mount(null);
        el.layout(BoxConstraints.tight(const Size(20, 8)));

        el.handleMouseEvent(
          const MouseEvent(x: 8, y: 0, button: .left, type: .press),
          8,
          0,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 10, y: 1, button: .left, type: .drag),
          10,
          1,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 10, y: 1, button: .wheelUp, type: .press),
          10,
          1,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 10, y: 1, button: .right, type: .press),
          10,
          1,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 13, y: 3, button: .left, type: .drag),
          13,
          3,
        );
        // X10 mouse release decodes with MouseButton.none and must still stop drag.
        el.handleMouseEvent(
          const MouseEvent(x: 13, y: 3, button: .none, type: .release),
          13,
          3,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 16, y: 5, button: .left, type: .drag),
          16,
          5,
        );

        expect(panEvents, [(2, 1), (3, 2)]);
      },
    );

    test(
      'consecutive drag events emit incremental deltas from updated _lastX/_lastY',
      () {
        final panEvents = <(int, int)>[];
        final win = Window(
          title: 'Demo',
          width: 20,
          height: 8,
          onPan: (dx, dy) => panEvents.add((dx, dy)),
          child: const SizedBox.shrink(),
        );
        final el = win.createElement() as WindowElement..mount(null);
        el.layout(BoxConstraints.tight(const Size(20, 8)));

        el.handleMouseEvent(
          const MouseEvent(x: 8, y: 0, button: .left, type: .press),
          8,
          0,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 11, y: 2, button: .left, type: .drag),
          11,
          2,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 13, y: 5, button: .left, type: .drag),
          13,
          5,
        );

        expect(panEvents, [(3, 2), (2, 3)]);
      },
    );

    test(
      'vertical 2-cell corner resize tolerance hits at y = height - 3 and misses above it, and release ends resize',
      () {
        final panEvents = <(int, int)>[];
        final resizeEvents = <(int, int)>[];
        final win = Window(
          title: 'Resize',
          width: 12,
          height: 6,
          onPan: (dx, dy) => panEvents.add((dx, dy)),
          onResize: (w, h) => resizeEvents.add((w, h)),
          child: const SizedBox.shrink(),
        );
        final el = win.createElement() as WindowElement..mount(null);
        el.layout(BoxConstraints.tight(const Size(12, 6)));

        // Left vertical edge miss at (0, 2) (< height - 3 = 3).
        el.handleMouseEvent(
          const MouseEvent(x: 0, y: 2, button: .left, type: .press),
          0,
          2,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 2, y: 4, button: .left, type: .drag),
          2,
          4,
        );
        expect(resizeEvents, isEmpty);

        // Right vertical edge miss at (11, 2) (< height - 3 = 3).
        el.handleMouseEvent(
          const MouseEvent(x: 11, y: 2, button: .left, type: .press),
          11,
          2,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 14, y: 4, button: .left, type: .drag),
          14,
          4,
        );
        expect(resizeEvents, isEmpty);

        // Left vertical edge hit at (0, 3) (== height - 3), then release + drag.
        el.handleMouseEvent(
          const MouseEvent(x: 0, y: 3, button: .left, type: .press),
          0,
          3,
        );
        el.handleMouseEvent(
          const MouseEvent(x: -2, y: 5, button: .left, type: .drag),
          -2,
          5,
        );
        el.handleMouseEvent(
          const MouseEvent(x: -2, y: 5, button: .left, type: .release),
          -2,
          5,
        );
        el.handleMouseEvent(
          const MouseEvent(x: -4, y: 7, button: .left, type: .drag),
          -4,
          7,
        );
        expect(panEvents, [(-2, 0)]);
        expect(resizeEvents, [(14, 8)]);

        // Right vertical edge hit at (11, 3) (== height - 3), then release + drag.
        el.handleMouseEvent(
          const MouseEvent(x: 11, y: 3, button: .left, type: .press),
          11,
          3,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 15, y: 6, button: .left, type: .drag),
          15,
          6,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 15, y: 6, button: .left, type: .release),
          15,
          6,
        );
        el.handleMouseEvent(
          const MouseEvent(x: 18, y: 9, button: .left, type: .drag),
          18,
          9,
        );
        expect(resizeEvents, [(14, 8), (16, 9)]);
      },
    );
  });
}
