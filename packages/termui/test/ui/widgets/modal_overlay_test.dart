import 'package:termui/termui.dart';
import 'package:test/test.dart';

import '../../helpers/buffer_helpers.dart';

void main() {
  setUp(() {
    FocusManager.instance.setPrimaryFocus(null);
  });

  group('ModalOverlayElement paint and focus', () {
    test('performPaint handles compact dialogBounds Rect(2, 2, 1, 3)', () {
      final buffer = Buffer.blank(10, 8);
      const borderStyle = Style(
        foreground: Color(255, 255, 255),
        background: Color(10, 20, 30),
      );
      final modal = ModalOverlay(
        title: 'Compact',
        width: 10,
        height: 8,
        dialogBounds: const Rect(2, 2, 1, 3),
        borderStyle: borderStyle,
        modalFocusNodes: const [],
        child: const Text('Hidden'),
      );
      final el = modal.createElement()..mount(null);
      el.layout(BoxConstraints.tight(const Size(10, 8)));
      el.paint(buffer, Offset.zero);

      for (var y = 2; y < 5; y++) {
        expect(buffer.getCharacter(2, y), ' ');
        expect(buffer.getBackground(2, y), borderStyle.background?.argb);
        expect(buffer.getModifiers(2, y) & Modifier.dim, 0);
      }
      expect(buffer.getModifiers(0, 0) & Modifier.dim, isNonZero);
    });

    test(
      'performPaint focuses first unfocused node and preserves an already focused second node',
      () {
        final node1 = FocusNode(id: 'node1');
        final node2 = FocusNode(id: 'node2');
        addTearDown(() {
          node1.dispose();
          node2.dispose();
        });

        final modal = ModalOverlay(
          title: 'Focus',
          width: 20,
          height: 10,
          dialogBounds: const Rect(2, 2, 16, 6),
          modalFocusNodes: [node1, node2],
          child: const SizedBox.shrink(),
        );
        final el = modal.createElement()..mount(null);
        el.layout(BoxConstraints.tight(const Size(20, 10)));

        // Unfocus all modal nodes, then paint: first node should regain focus.
        FocusManager.instance.setPrimaryFocus(null);
        expect(node1.isFocused, isFalse);
        expect(node2.isFocused, isFalse);

        final buffer = Buffer.blank(20, 10);
        el.paint(buffer, Offset.zero);
        expect(node1.isFocused, isTrue);
        expect(node2.isFocused, isFalse);

        // Focus second node, then paint again: second node should keep focus.
        node2.requestFocus();
        expect(node2.isFocused, isTrue);
        el.paint(buffer, Offset.zero);
        expect(node2.isFocused, isTrue);
        expect(node1.isFocused, isFalse);
      },
    );

    test(
      'long title truncates with … at dw = 12 and is suppressed at dw = 5',
      () {
        const longTitle = 'Very Long Dialog Title';

        final truncatedBuffer = Buffer.blank(20, 8);
        final truncatedModal = ModalOverlay(
          title: longTitle,
          width: 20,
          height: 8,
          dialogBounds: const Rect(2, 1, 12, 5),
          modalFocusNodes: const [],
          child: const SizedBox.shrink(),
        );
        final truncatedEl = truncatedModal.createElement()..mount(null);
        truncatedEl.layout(BoxConstraints.tight(const Size(20, 8)));
        truncatedEl.paint(truncatedBuffer, Offset.zero);

        final truncatedRow = bufferRowText(truncatedBuffer, 1).substring(2, 14);
        expect(truncatedRow, '┌ Very Lo… ┐');
        expect(truncatedModal.isPositionOnTitle(3, 1), isTrue);
        expect(truncatedModal.isPositionOnTitle(12, 1), isTrue);
        expect(truncatedModal.isPositionOnTitle(2, 1), isFalse);
        expect(truncatedModal.isPositionOnTitle(13, 1), isFalse);
        expect(truncatedModal.isPositionOnTitle(5, 2), isFalse);

        final suppressedBuffer = Buffer.blank(20, 8);
        final suppressedModal = ModalOverlay(
          title: longTitle,
          width: 20,
          height: 8,
          dialogBounds: const Rect(2, 1, 5, 5),
          modalFocusNodes: const [],
          child: const SizedBox.shrink(),
        );
        final suppressedEl = suppressedModal.createElement()..mount(null);
        suppressedEl.layout(BoxConstraints.tight(const Size(20, 8)));
        suppressedEl.paint(suppressedBuffer, Offset.zero);

        final suppressedRow = bufferRowText(
          suppressedBuffer,
          1,
        ).substring(2, 7);
        expect(suppressedRow, '┌───┐');
        expect(suppressedModal.isPositionOnTitle(4, 1), isFalse);

        final compactModal = ModalOverlay(
          title: 'X',
          width: 20,
          height: 8,
          dialogBounds: const Rect(2, 1, 1, 5),
          modalFocusNodes: const [],
          child: const SizedBox.shrink(),
        );
        expect(compactModal.isPositionOnTitle(2, 1), isFalse);
      },
    );

    test(
      'wide CJK and emoji titles truncate and center by cell width without overrunning dialog border',
      () {
        final cjkBuffer = Buffer.blank(20, 8);
        final cjkModal = ModalOverlay(
          title: '漢字測試題',
          width: 20,
          height: 8,
          dialogBounds: const Rect(2, 1, 10, 5),
          modalFocusNodes: const [],
          child: const SizedBox.shrink(),
        );
        final cjkEl = cjkModal.createElement()..mount(null);
        cjkEl.layout(BoxConstraints.tight(const Size(20, 8)));
        cjkEl.paint(cjkBuffer, Offset.zero);

        final cjkTopRow = [
          for (var x = 2; x < 12; x++) cjkBuffer.getCharacter(x, 1),
        ].join();
        expect(cjkTopRow, '┌ 漢字… ─┐');
        expect(cjkBuffer.getCharacter(11, 1), '┐');
        expect(cjkBuffer.getCharacter(12, 1), ' ');
        expect(cjkModal.isPositionOnTitle(2, 1), isFalse);
        expect(cjkModal.isPositionOnTitle(3, 1), isTrue);
        expect(cjkModal.isPositionOnTitle(9, 1), isTrue);
        expect(cjkModal.isPositionOnTitle(10, 1), isFalse);
        expect(cjkModal.isPositionOnTitle(11, 1), isFalse);

        final fitBuffer = Buffer.blank(20, 8);
        final fitModal = ModalOverlay(
          title: '漢字',
          width: 20,
          height: 8,
          dialogBounds: const Rect(2, 1, 10, 5),
          modalFocusNodes: const [],
          child: const SizedBox.shrink(),
        );
        final fitEl = fitModal.createElement()..mount(null);
        fitEl.layout(BoxConstraints.tight(const Size(20, 8)));
        fitEl.paint(fitBuffer, Offset.zero);

        final fitTopRow = [
          for (var x = 2; x < 12; x++) fitBuffer.getCharacter(x, 1),
        ].join();
        expect(fitTopRow, '┌─ 漢字 ─┐');
        expect(fitModal.isPositionOnTitle(3, 1), isFalse);
        expect(fitModal.isPositionOnTitle(4, 1), isTrue);
        expect(fitModal.isPositionOnTitle(9, 1), isTrue);
        expect(fitModal.isPositionOnTitle(10, 1), isFalse);
      },
    );

    test(
      'performPaint at non-zero Offset dims all four sides adjacent to dialogBounds',
      () {
        final buffer = Buffer.blank(24, 12);
        final modal = ModalOverlay(
          title: 'Offset',
          width: 18,
          height: 9,
          dialogBounds: const Rect(3, 2, 10, 5),
          modalFocusNodes: const [],
          child: const SizedBox.shrink(),
        );
        final el = modal.createElement()..mount(null);
        el.layout(BoxConstraints.tight(const Size(18, 9)));
        // Paint modal at Offset(2, 1): dialog occupies buffer x=5..14, y=3..7.
        el.paint(buffer, const Offset(2, 1));

        // Directly adjacent cells on all four sides are dimmed.
        expect(buffer.getModifiers(4, 5) & Modifier.dim, isNonZero); // left
        expect(buffer.getModifiers(15, 5) & Modifier.dim, isNonZero); // right
        expect(buffer.getModifiers(9, 2) & Modifier.dim, isNonZero); // top
        expect(buffer.getModifiers(9, 8) & Modifier.dim, isNonZero); // bottom

        // Dialog corners and interior are not dimmed.
        expect(buffer.getModifiers(5, 3) & Modifier.dim, 0);
        expect(buffer.getModifiers(14, 7) & Modifier.dim, 0);
        expect(buffer.getModifiers(9, 5) & Modifier.dim, 0);
        expect(buffer.getCharacter(5, 3), '┌');
        expect(buffer.getCharacter(14, 7), '┘');
      },
    );

    test(
      'wheel, right, and middle presses outside dialogBounds do not dismiss while left press does',
      () {
        var dismissCount = 0;
        final modal = ModalOverlay(
          title: 'Dismiss',
          width: 20,
          height: 10,
          dialogBounds: const Rect(4, 2, 12, 6),
          modalFocusNodes: const [],
          onDismiss: () => dismissCount++,
          child: const SizedBox.shrink(),
        );
        final el = modal.createElement() as ModalOverlayElement..mount(null);
        el.layout(BoxConstraints.tight(const Size(20, 10)));

        // Non-left presses outside dialogBounds (at (1, 1)) must not dismiss.
        for (final button in [
          MouseButton.wheelUp,
          MouseButton.wheelDown,
          MouseButton.right,
          MouseButton.middle,
        ]) {
          el.handleMouseEvent(
            MouseEvent(x: 1, y: 1, button: button, type: .press),
            1,
            1,
          );
        }
        expect(dismissCount, 0);

        // Left press inside dialogBounds does not dismiss.
        el.handleMouseEvent(
          const MouseEvent(x: 6, y: 4, button: .left, type: .press),
          6,
          4,
        );
        expect(dismissCount, 0);

        // Left press outside dialogBounds dismisses.
        el.handleMouseEvent(
          const MouseEvent(x: 1, y: 1, button: .left, type: .press),
          1,
          1,
        );
        expect(dismissCount, 1);
      },
    );
  });
}
