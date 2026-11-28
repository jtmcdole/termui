import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';
import 'package:termui/termui.dart';
import 'package:termui_recorder/termui_recorder.dart';

void main() {
  setUp(() {
    FocusManager.instance.setPrimaryFocus(null);
  });

  group('InkwellButton Tests', () {
    test('Initialization with default values', () {
      final btn = InkwellButton(text: 'Test', onPressed: () {});

      expect(btn.text, equals('Test'));
      expect(btn.color1, equals(CharmColors.charple));
      expect(btn.color2, equals(CharmColors.hazy));
      expect(btn.textStyle.foreground, equals(Colors.white));
      expect(Modifier.has(btn.textStyle.modifiers, Modifier.bold), isTrue);
      expect(btn.width, isNull);
      expect(btn.height, isNull);
    });

    test('Normal State rendering (body stationary at 0, 0)', () {
      final btn = InkwellButton(
        text: 'Click',
        onPressed: () {},
        color1: Colors.red,
        color2: Colors.yellow,
      );

      final tree = ElementWidget(btn);
      final buffer = Buffer.blank(10, 4);

      tree.layout(BoxConstraints.tight(const Size(10, 4)));
      tree.paint(buffer, Offset.zero);

      expect(
        buffer,
        matchesAnsiGolden('test/goldens/inkwell_button_normal.ansi'),
      );
    });

    test('Hover State rendering with drop shadow', () {
      final btn = InkwellButton(
        text: 'Click',
        onPressed: () {},
        color1: Colors.red,
        color2: Colors.yellow,
      );

      final tree = ElementWidget(btn);
      final buffer = Buffer.blank(10, 4);

      // Render first to mount the element and state
      tree.layout(BoxConstraints.tight(const Size(10, 4)));
      tree.paint(buffer, Offset.zero);

      final state = tree.findState<InkwellButtonState>()!;
      expect(state.isHovered, isFalse);

      // Hover over the button body (x=2, y=1)
      btn.handleMouseEvent(
        const MouseEvent(
          x: 3,
          y: 2,
          button: MouseButton.none,
          type: MouseEventType.move,
        ),
        2,
        1,
      );

      expect(state.isHovered, isTrue);

      // Render again to reflect state
      tree.layout(BoxConstraints.tight(const Size(10, 4)));
      tree.paint(buffer, Offset.zero);

      expect(
        buffer,
        matchesAnsiGolden('test/goldens/inkwell_button_hover.ansi'),
      );
    });

    test(
      'Pressed State starts periodic animation, tracks ripple coordinates, and body remains stationary',
      () {
        fakeAsync((async) {
          bool clicked = false;
          final btn = InkwellButton(
            text: 'Click',
            onPressed: () {
              clicked = true;
            },
            color1: Colors.red,
            color2: Colors.yellow,
          );

          final tree = ElementWidget(btn);
          final buffer = Buffer.blank(10, 4);

          // Render first to mount
          tree.layout(BoxConstraints.tight(const Size(10, 4)));
          tree.paint(buffer, Offset.zero);

          final state = tree.findState<InkwellButtonState>()!;
          expect(state.isPressed, isFalse);

          // Press mouse down on the button body (x=3, y=1)
          btn.handleMouseEvent(
            const MouseEvent(
              x: 4,
              y: 2,
              button: MouseButton.left,
              type: MouseEventType.press,
            ),
            3,
            1,
          );

          expect(state.isPressed, isTrue);
          expect(state.isHovered, isFalse);
          expect(state.rippleCenterX, equals(3.0));
          expect(state.rippleCenterY, equals(1.0));
          expect(state.rippleProgress, greaterThanOrEqualTo(0.0));

          // Wait to verify timer triggers ticks and advances ripple progress
          async.elapse(const Duration(milliseconds: 100));
          expect(state.rippleProgress, greaterThan(0.0));

          // Render pressed state
          tree.layout(BoxConstraints.tight(const Size(10, 4)));
          tree.paint(buffer, Offset.zero);

          // Pressed body is at Rect(0, 0, 9, 3), same as normal
          // No shadow should be present
          expect(
            Modifier.has(buffer.getModifiers(9, 1), Modifier.transparent),
            isTrue,
          );

          // Now release mouse inside bounds
          btn.handleMouseEvent(
            const MouseEvent(
              x: 4,
              y: 2,
              button: MouseButton.left,
              type: MouseEventType.release,
            ),
            3,
            1,
          );

          expect(clicked, isTrue);
          expect(state.isPressed, isFalse);
          expect(state.isHovered, isTrue);

          // Wait for the reverse animation to finish
          async.elapse(const Duration(milliseconds: 100));

          expect(state.rippleProgress, equals(0.0));
        });
      },
    );

    test(
      'Release outside bounds resets state without triggering onPressed',
      () {
        fakeAsync((async) {
          bool clicked = false;
          final btn = InkwellButton(
            text: 'Click',
            onPressed: () {
              clicked = true;
            },
          );

          final tree = ElementWidget(btn);
          final buffer = Buffer.blank(10, 4);

          tree.layout(BoxConstraints.tight(const Size(10, 4)));
          tree.paint(buffer, Offset.zero);
          final state = tree.findState<InkwellButtonState>()!;

          // Press down inside
          btn.handleMouseEvent(
            const MouseEvent(
              x: 3,
              y: 2,
              button: MouseButton.left,
              type: MouseEventType.press,
            ),
            2,
            1,
          );
          expect(state.isPressed, isTrue);

          // Release outside (x=11, y=5)
          btn.handleMouseEvent(
            const MouseEvent(
              x: 12,
              y: 6,
              button: MouseButton.left,
              type: MouseEventType.release,
            ),
            11,
            5,
          );

          expect(clicked, isFalse);
          expect(state.isPressed, isFalse);
          expect(state.isHovered, isFalse);
          expect(state.rippleProgress, equals(0.0));
        });
      },
    );

    test('Custom width and height properties constraint rendering', () {
      final btn = InkwellButton(
        text: 'Custom',
        onPressed: () {},
        width: 8,
        height: 3,
        color1: Colors.blue,
      );

      final tree = ElementWidget(btn);
      final buffer = Buffer.blank(10, 4);

      // Render it. The parent area is 10x4, but the button should render constrained to 8x3.
      tree.layout(BoxConstraints.tight(const Size(10, 4)));
      tree.paint(buffer, Offset.zero);

      expect(
        buffer,
        matchesAnsiGolden('test/goldens/inkwell_button_custom_size.ansi'),
      );
    });
  });

  group('Wide CJK/emoji label rendering (#457)', () {
    test('wide emoji followed by ASCII does not erase preceding glyph', () {
      final btn = InkwellButton(
        text: '🚀A',
        onPressed: () {},
        color1: Colors.red,
        color2: Colors.yellow,
      );

      final tree = ElementWidget(btn);
      final buffer = Buffer.blank(10, 4);

      tree.layout(BoxConstraints.tight(const Size(10, 4)));
      tree.paint(buffer, Offset.zero);

      // bodyWidth = 9, displayWidth('🚀A') = 3 -> textX = (9 - 3) ~/ 2 = 3.
      expect(buffer.getCharacter(3, 1), equals('🚀'));
      expect(buffer.getForeground(3, 1), equals(Colors.white.argb));
      expect(buffer.getBackground(3, 1), equals(Colors.red.argb));
      expect(buffer.getCharacter(4, 1), equals(''));
      expect(buffer.getCharacter(5, 1), equals('A'));
      expect(buffer.getForeground(5, 1), equals(Colors.white.argb));
      expect(buffer.getBackground(5, 1), equals(Colors.red.argb));
    });

    test('wide CJK label centers by display width without erasing glyphs', () {
      final btn = InkwellButton(
        text: '漢字',
        onPressed: () {},
        color1: Colors.blue,
        color2: Colors.yellow,
      );

      final tree = ElementWidget(btn);
      final buffer = Buffer.blank(11, 4);

      tree.layout(BoxConstraints.tight(const Size(11, 4)));
      tree.paint(buffer, Offset.zero);

      // bodyWidth = 10, displayWidth('漢字') = 4 -> textX = (10 - 4) ~/ 2 = 3.
      expect(buffer.getCharacter(3, 1), equals('漢'));
      expect(buffer.getCharacter(4, 1), equals(''));
      expect(buffer.getCharacter(5, 1), equals('字'));
      expect(buffer.getCharacter(6, 1), equals(''));
    });

    test('wide glyph at body right edge does not bleed into hover shadow', () {
      final btn = InkwellButton(
        text: 'AA🚀',
        onPressed: () {},
        color1: Colors.red,
        color2: Colors.yellow,
      );

      final tree = ElementWidget(btn);
      final buffer = Buffer.blank(4, 4);

      tree.layout(BoxConstraints.tight(const Size(4, 4)));
      tree.paint(buffer, Offset.zero);

      btn.handleMouseEvent(
        const MouseEvent(
          x: 1,
          y: 1,
          button: MouseButton.none,
          type: MouseEventType.move,
        ),
        1,
        1,
      );

      tree.layout(BoxConstraints.tight(const Size(4, 4)));
      tree.paint(buffer, Offset.zero);

      // bodyWidth = 3: 'A' at 0, 'A' at 1, '🚀' at bx=2 overflows bodyWidth=3
      // and must be skipped so hover shadow '▐' at column 3 stays intact.
      expect(buffer.getCharacter(3, 1), equals('▐'));
      expect(buffer.getCharacter(0, 1), equals('A'));
      expect(buffer.getCharacter(1, 1), equals('A'));
      expect(buffer.getCharacter(2, 1), equals(' '));
    });

    test(
      'wide glyphs overflowing both edges and zero-width graphemes clip safely',
      () {
        final btn = InkwellButton(
          text: '🚀\u200BA🚀',
          onPressed: () {},
          color1: Colors.red,
          color2: Colors.yellow,
        );

        final tree = ElementWidget(btn);
        final buffer = Buffer.blank(4, 4);

        tree.layout(BoxConstraints.tight(const Size(4, 4)));
        tree.paint(buffer, Offset.zero);

        btn.handleMouseEvent(
          const MouseEvent(
            x: 1,
            y: 1,
            button: MouseButton.none,
            type: MouseEventType.move,
          ),
          1,
          1,
        );

        tree.layout(BoxConstraints.tight(const Size(4, 4)));
        tree.paint(buffer, Offset.zero);

        // bodyWidth = 3, displayWidth('🚀\u200BA🚀') = 5 -> textX = -1.
        // Leading '🚀' (-1..0) skipped, zero-width skipped, 'A' painted at 1,
        // trailing '🚀' (2..3) skipped so hover shadow at 3 stays intact.
        expect(buffer.getCharacter(0, 1), equals(' '));
        expect(buffer.getCharacter(1, 1), equals('A'));
        expect(buffer.getCharacter(2, 1), equals(' '));
        expect(buffer.getCharacter(3, 1), equals('▐'));
      },
    );

    test('compact mode centers wide CJK label by display cell width', () {
      final btn = InkwellButton(
        text: '漢字',
        onPressed: () {},
        color1: Colors.blue,
        color2: Colors.yellow,
      );

      final tree = ElementWidget(btn);
      final buffer = Buffer.blank(8, 1);

      tree.layout(BoxConstraints.tight(const Size(8, 1)));
      tree.paint(buffer, Offset.zero);

      // W = 8, displayWidth('漢字') = 4 -> startX = (8 - 4) ~/ 2 = 2.
      expect(buffer.getCharacter(1, 0), equals(' '));
      expect(buffer.getCharacter(2, 0), equals('漢'));
      expect(buffer.getCharacter(3, 0), equals(''));
      expect(buffer.getCharacter(4, 0), equals('字'));
      expect(buffer.getCharacter(5, 0), equals(''));
      expect(buffer.getCharacter(6, 0), equals(' '));
    });
  });
}
