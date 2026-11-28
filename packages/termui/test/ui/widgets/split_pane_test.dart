import 'package:termui/terminal/event.dart' as evt;
import 'package:termui/termui.dart';
import 'package:termui_test/termui_test.dart';
import 'package:test/test.dart';

void main() {
  group('SplitPane Tests', () {
    test('SplitPane handles resizing via mouse drag', () {
      final pane = SplitPane(
        direction: LayoutDirection.horizontal,
        constraint1: const PercentageConstraint(50),
        constraint2: const PercentageConstraint(50),
        child1: const Text('Left'),
        child2: const Text('Right'),
      );

      final element = pane.createElement() as SplitPaneElement;
      element.mount(null);
      element.layout(BoxConstraints.tight(const Size(20, 10)));
      final initialBuffer = Buffer.blank(20, 10);
      element.paint(initialBuffer, Offset.zero);

      expect(pane.dividerPosition, equals(10));
      expect(initialBuffer.getCharacter(10, 0), equals('│'));

      element.handleMouseEvent(
        const evt.MouseEvent(
          x: 10,
          y: 5,
          button: evt.MouseButton.left,
          type: evt.MouseEventType.press,
        ),
        10,
        5,
      );
      expect(pane.isDragging, isTrue);

      element.handleMouseEvent(
        const evt.MouseEvent(
          x: 15,
          y: 5,
          button: evt.MouseButton.left,
          type: evt.MouseEventType.drag,
        ),
        15,
        5,
      );

      element.handleMouseEvent(
        const evt.MouseEvent(
          x: 15,
          y: 5,
          button: evt.MouseButton.left,
          type: evt.MouseEventType.release,
        ),
        15,
        5,
      );

      expect(pane.isDragging, isFalse);
      expect(pane.dividerPosition, equals(15));
      expect((pane.constraint1 as PercentageConstraint).percentage, equals(75));
      expect((pane.constraint2 as PercentageConstraint).percentage, equals(25));
      expect(element.childElement1!.size, equals(const Size(15, 10)));
      expect(
        element.childElement2!.relativeOffset,
        equals(const Offset(16, 0)),
      );
      expect(element.childElement2!.size, equals(const Size(4, 10)));

      element.layout(BoxConstraints.tight(const Size(20, 10)));
      expect(pane.dividerPosition, equals(15));
    });

    test('SplitPane axis vertical mouse drag', () {
      final pane = SplitPane(
        direction: LayoutDirection.vertical,
        dividerChar: '─',
        constraint1: const PercentageConstraint(50),
        constraint2: const PercentageConstraint(50),
        child1: const Text('Top'),
        child2: const Text('Bottom'),
      );

      final element = pane.createElement() as SplitPaneElement;
      element.mount(null);
      element.layout(BoxConstraints.tight(const Size(10, 20)));
      final initialBuffer = Buffer.blank(10, 20);
      element.paint(initialBuffer, Offset.zero);

      expect(pane.dividerPosition, equals(10));
      expect(initialBuffer.getCharacter(0, 10), equals('─'));

      element.handleMouseEvent(
        const evt.MouseEvent(
          x: 5,
          y: 10,
          button: evt.MouseButton.left,
          type: evt.MouseEventType.press,
        ),
        5,
        10,
      );
      expect(pane.isDragging, isTrue);

      element.handleMouseEvent(
        const evt.MouseEvent(
          x: 5,
          y: 15,
          button: evt.MouseButton.left,
          type: evt.MouseEventType.drag,
        ),
        5,
        15,
      );

      element.handleMouseEvent(
        const evt.MouseEvent(
          x: 5,
          y: 15,
          button: evt.MouseButton.left,
          type: evt.MouseEventType.release,
        ),
        5,
        15,
      );

      expect(pane.isDragging, isFalse);
      expect(pane.dividerPosition, equals(15));
      expect((pane.constraint1 as PercentageConstraint).percentage, equals(75));
      expect((pane.constraint2 as PercentageConstraint).percentage, equals(25));
      expect(element.childElement1!.size, equals(const Size(10, 15)));
      expect(
        element.childElement2!.relativeOffset,
        equals(const Offset(0, 16)),
      );
      expect(element.childElement2!.size, equals(const Size(10, 4)));

      final repainted = Buffer.blank(10, 20);
      element.paint(repainted, Offset.zero);
      expect(repainted.getCharacter(0, 15), equals('─'));
      expect(repainted.getCharacter(0, 16), equals('B'));
    });

    test(
      'FlexConstraint drag does not drift by +1 on re-layout at the same size',
      () {
        final pane = SplitPane(
          direction: LayoutDirection.horizontal,
          constraint1: const FlexConstraint(1),
          constraint2: const FlexConstraint(1),
          child1: const Text('Left'),
          child2: const Text('Right'),
        );

        final element = pane.createElement() as SplitPaneElement;
        element.mount(null);
        element.layout(BoxConstraints.tight(const Size(20, 5)));
        element.paint(Buffer.blank(20, 5), Offset.zero);

        final initialPos = pane.dividerPosition;
        element.handleMouseEvent(
          evt.MouseEvent(
            x: initialPos,
            y: 2,
            button: evt.MouseButton.left,
            type: evt.MouseEventType.press,
          ),
          initialPos,
          2,
        );
        element.handleMouseEvent(
          const evt.MouseEvent(
            x: 15,
            y: 2,
            button: evt.MouseButton.left,
            type: evt.MouseEventType.drag,
          ),
          15,
          2,
        );
        element.handleMouseEvent(
          const evt.MouseEvent(
            x: 15,
            y: 2,
            button: evt.MouseButton.left,
            type: evt.MouseEventType.release,
          ),
          15,
          2,
        );

        element.layout(BoxConstraints.tight(const Size(20, 5)));
        expect(pane.dividerPosition, equals(15));
        expect(element.childElement1!.size, equals(const Size(15, 5)));
        expect(element.childElement2!.size, equals(const Size(4, 5)));
      },
    );

    test(
      'MinMaxConstraint drag with conflicting bounds never emits min > max',
      () {
        final pane = SplitPane(
          direction: LayoutDirection.horizontal,
          constraint1: const MinMaxConstraint(min: 2, max: 4),
          constraint2: const MinMaxConstraint(min: 2, max: 3),
          child1: const Text('A'),
          child2: const Text('B'),
        );

        final element = pane.createElement() as SplitPaneElement;
        element.mount(null);
        element.layout(BoxConstraints.tight(const Size(10, 5)));
        element.paint(Buffer.blank(10, 5), Offset.zero);

        final dividerPos = pane.dividerPosition;
        expect(dividerPos, equals(4));

        element.handleMouseEvent(
          evt.MouseEvent(
            x: dividerPos,
            y: 1,
            button: evt.MouseButton.left,
            type: evt.MouseEventType.press,
          ),
          dividerPos,
          1,
        );
        element.handleMouseEvent(
          const evt.MouseEvent(
            x: 6,
            y: 1,
            button: evt.MouseButton.left,
            type: evt.MouseEventType.drag,
          ),
          6,
          1,
        );

        final c1 = pane.constraint1 as MinMaxConstraint;
        final c2 = pane.constraint2 as MinMaxConstraint;
        expect(c1.min, lessThanOrEqualTo(c1.max));
        expect(c2.min, lessThanOrEqualTo(c2.max));
      },
    );

    test(
      'MinMaxConstraint second drag preserves BoxConstraints.infinity default max',
      () {
        final pane = SplitPane(
          direction: LayoutDirection.horizontal,
          constraint1: const MinMaxConstraint(min: 5, max: 15),
          constraint2: const LengthConstraint(14),
          child1: const Text('Left'),
          child2: const Text('Right'),
        );

        final element = pane.createElement() as SplitPaneElement;
        element.mount(null);
        element.layout(BoxConstraints.tight(const Size(20, 5)));
        element.paint(Buffer.blank(20, 5), Offset.zero);

        element.handleMouseEvent(
          const evt.MouseEvent(
            x: 5,
            y: 1,
            button: evt.MouseButton.left,
            type: evt.MouseEventType.press,
          ),
          5,
          1,
        );
        // Drag 1 converts constraint2 to MinMaxConstraint(min: 9, max: 999999).
        element.handleMouseEvent(
          const evt.MouseEvent(
            x: 10,
            y: 1,
            button: evt.MouseButton.left,
            type: evt.MouseEventType.drag,
          ),
          10,
          1,
        );
        expect(
          (pane.constraint2 as MinMaxConstraint).max,
          equals(BoxConstraints.infinity),
        );

        // Drag 2 must not shrink max to 99999.
        element.handleMouseEvent(
          const evt.MouseEvent(
            x: 12,
            y: 1,
            button: evt.MouseButton.left,
            type: evt.MouseEventType.drag,
          ),
          12,
          1,
        );
        expect(
          (pane.constraint2 as MinMaxConstraint).max,
          equals(BoxConstraints.infinity),
        );
      },
    );

    test(
      'handleMouseEvent ignores non-left presses and accepts X10 MouseButton.none release',
      () {
        final pane = SplitPane(
          direction: LayoutDirection.horizontal,
          constraint1: const LengthConstraint(10),
          constraint2: const LengthConstraint(9),
          child1: const Text('Left'),
          child2: const Text('Right'),
        );

        final element = pane.createElement() as SplitPaneElement;
        element.mount(null);
        element.layout(BoxConstraints.tight(const Size(20, 5)));
        element.paint(Buffer.blank(20, 5), Offset.zero);

        for (final button in const [
          evt.MouseButton.right,
          evt.MouseButton.middle,
          evt.MouseButton.wheelUp,
          evt.MouseButton.wheelDown,
          evt.MouseButton.none,
        ]) {
          element.handleMouseEvent(
            evt.MouseEvent(
              x: 10,
              y: 2,
              button: button,
              type: evt.MouseEventType.press,
            ),
            10,
            2,
          );
          expect(
            pane.isDragging,
            isFalse,
            reason: '$button press should not start dragging',
          );
          element.handleMouseEvent(
            evt.MouseEvent(
              x: 14,
              y: 2,
              button: button,
              type: evt.MouseEventType.drag,
            ),
            14,
            2,
          );
          expect(pane.dividerPosition, equals(10));
        }

        // Left press starts dragging, and X10 MouseButton.none release stops it.
        element.handleMouseEvent(
          const evt.MouseEvent(
            x: 10,
            y: 2,
            button: evt.MouseButton.left,
            type: evt.MouseEventType.press,
          ),
          10,
          2,
        );
        expect(pane.isDragging, isTrue);

        element.handleMouseEvent(
          const evt.MouseEvent(
            x: 14,
            y: 2,
            button: evt.MouseButton.left,
            type: evt.MouseEventType.drag,
          ),
          14,
          2,
        );
        expect(pane.dividerPosition, equals(14));

        element.handleMouseEvent(
          const evt.MouseEvent(
            x: 14,
            y: 2,
            button: evt.MouseButton.none,
            type: evt.MouseEventType.release,
          ),
          14,
          2,
        );
        expect(pane.isDragging, isFalse);
      },
    );

    test('handleMouseEvent drag re-layouts children before next paint', () {
      final pane = SplitPane(
        direction: LayoutDirection.horizontal,
        dividerChar: '|',
        constraint1: const LengthConstraint(10),
        constraint2: const LengthConstraint(9),
        child1: const Text('L'),
        child2: const Text('RRRRRRRRR'),
      );

      final element = pane.createElement() as SplitPaneElement;
      element.mount(null);
      element.layout(BoxConstraints.tight(const Size(20, 5)));
      element.paint(Buffer.blank(20, 5), Offset.zero);

      element.handleMouseEvent(
        const evt.MouseEvent(
          x: 10,
          y: 1,
          button: evt.MouseButton.left,
          type: evt.MouseEventType.press,
        ),
        10,
        1,
      );
      element.handleMouseEvent(
        const evt.MouseEvent(
          x: 15,
          y: 1,
          button: evt.MouseButton.left,
          type: evt.MouseEventType.drag,
        ),
        15,
        1,
      );

      // Paint immediately without an intervening layout() call.
      final buffer = Buffer.blank(20, 5);
      element.paint(buffer, Offset.zero);

      expect(element.childElement1!.size, equals(const Size(15, 5)));
      expect(
        element.childElement2!.relativeOffset,
        equals(const Offset(16, 0)),
      );
      expect(element.childElement2!.size, equals(const Size(4, 5)));
      expect(buffer.getCharacter(11, 0), equals(' '));
      expect(buffer.getCharacter(15, 0), equals('|'));
      expect(buffer.getCharacter(16, 0), equals('R'));
    });

    test('SplitPane renders correctly', () async {
      final tester = TerminalTester();
      await tester.pumpWidget(
        SplitPane(
          child1: const Text('A'),
          child2: const Text('B'),
          direction: LayoutDirection.horizontal,
          constraint1: const PercentageConstraint(50),
          constraint2: const PercentageConstraint(50),
        ),
      );

      expect(tester.buffer!.getCharacter(0, 0), 'A');
    });
  });
}
