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

  group('Contrast fallback, Color.ansi, and compact mode (#458)', () {
    test(
      'dark-on-dark fallback uses Colors.white instead of fg == bg on CharmColors.charple',
      () {
        final btn = InkwellButton(
          text: 'OK',
          onPressed: () {},
          textStyle: const Style(foreground: Colors.black),
        );

        final tree = ElementWidget(btn);
        final buffer = Buffer.blank(8, 4);

        tree.layout(BoxConstraints.tight(const Size(8, 4)));
        tree.paint(buffer, Offset.zero);

        // bodyWidth = 7, textLen = 2 -> textX = 2, textY = 1.
        expect(buffer.getCharacter(2, 1), equals('O'));
        expect(buffer.getBackground(2, 1), equals(CharmColors.charple.argb));
        expect(buffer.getForeground(2, 1), equals(Colors.white.argb));
        expect(
          buffer.getForeground(2, 1),
          isNot(equals(buffer.getBackground(2, 1))),
        );
      },
    );

    test(
      'Color.ansi(15) and ANSI-256 indices classify luminance accurately for contrast and highlight',
      () {
        // 1) Bright ANSI foreground on dark background keeps Color.ansi(15).
        final ansiFgOnDark = InkwellButton(
          text: 'Hi',
          onPressed: () {},
          color1: Colors.black,
          textStyle: const Style(foreground: Color.ansi(15)),
        );
        final darkTree = ElementWidget(ansiFgOnDark);
        final darkBuffer = Buffer.blank(8, 4);
        darkTree.layout(BoxConstraints.tight(const Size(8, 4)));
        darkTree.paint(darkBuffer, Offset.zero);

        expect(darkBuffer.getCharacter(2, 1), equals('H'));
        expect(
          darkBuffer.getForeground(2, 1),
          equals(const Color.ansi(15).argb),
        );

        // 2) Bright ANSI foreground on white background falls back to black.
        final ansiFgOnLight = InkwellButton(
          text: 'Hi',
          onPressed: () {},
          color1: Colors.white,
          textStyle: const Style(foreground: Color.ansi(15)),
        );
        final lightTree = ElementWidget(ansiFgOnLight);
        final lightBuffer = Buffer.blank(8, 4);
        lightTree.layout(BoxConstraints.tight(const Size(8, 4)));
        lightTree.paint(lightBuffer, Offset.zero);

        expect(lightBuffer.getCharacter(2, 1), equals('H'));
        expect(lightBuffer.getForeground(2, 1), equals(Colors.black.argb));

        // 3) Bright ANSI background with white text falls back to black.
        final ansiBgWithWhiteFg = InkwellButton(
          text: 'Hi',
          onPressed: () {},
          color1: const Color.ansi(15),
          textStyle: const Style(foreground: Colors.white),
        );
        final ansiBgTree = ElementWidget(ansiBgWithWhiteFg);
        final ansiBgBuffer = Buffer.blank(8, 4);
        ansiBgTree.layout(BoxConstraints.tight(const Size(8, 4)));
        ansiBgTree.paint(ansiBgBuffer, Offset.zero);

        expect(ansiBgBuffer.getCharacter(2, 1), equals('H'));
        expect(
          ansiBgBuffer.getBackground(2, 1),
          equals(const Color.ansi(15).argb),
        );
        expect(ansiBgBuffer.getForeground(2, 1), equals(Colors.black.argb));

        // 4) Hover highlight on Color.ansi(15) darkens white rather than
        // lightening raw sentinel bytes (1, 0, 15).
        ansiBgWithWhiteFg.handleMouseEvent(
          const MouseEvent(
            x: 1,
            y: 1,
            button: MouseButton.none,
            type: MouseEventType.move,
          ),
          1,
          1,
        );
        ansiBgTree.layout(BoxConstraints.tight(const Size(8, 4)));
        ansiBgTree.paint(ansiBgBuffer, Offset.zero);

        expect(
          ansiBgBuffer.getBackground(0, 0),
          equals(const Color(215, 215, 215).argb),
        );

        // 5) ANSI-256 bright cube (231 = #FFFFFF) vs dark gray (232 = #080808).
        final ansi256LightOnLight = InkwellButton(
          text: 'Hi',
          onPressed: () {},
          color1: const Color.ansi(231),
          textStyle: const Style(foreground: Color.ansi(231)),
        );
        final ansi256Tree = ElementWidget(ansi256LightOnLight);
        final ansi256Buffer = Buffer.blank(8, 4);
        ansi256Tree.layout(BoxConstraints.tight(const Size(8, 4)));
        ansi256Tree.paint(ansi256Buffer, Offset.zero);
        expect(ansi256Buffer.getForeground(2, 1), equals(Colors.black.argb));

        final ansi256DarkOnDark = InkwellButton(
          text: 'Hi',
          onPressed: () {},
          color1: const Color.ansi(232),
          textStyle: const Style(foreground: Color.ansi(232)),
        );
        final ansi256DarkTree = ElementWidget(ansi256DarkOnDark);
        final ansi256DarkBuffer = Buffer.blank(8, 4);
        ansi256DarkTree.layout(BoxConstraints.tight(const Size(8, 4)));
        ansi256DarkTree.paint(ansi256DarkBuffer, Offset.zero);
        expect(
          ansi256DarkBuffer.getForeground(2, 1),
          equals(Colors.white.argb),
        );
      },
    );

    test('contrast evaluates against widget.textStyle.background override', () {
      // Dark button body, but textStyle overrides cell background to white.
      final whiteBgOverride = InkwellButton(
        text: 'Hi',
        onPressed: () {},
        color1: Colors.black,
        textStyle: const Style(
          foreground: Colors.white,
          background: Colors.white,
        ),
      );
      final whiteTree = ElementWidget(whiteBgOverride);
      final whiteBuffer = Buffer.blank(8, 4);
      whiteTree.layout(BoxConstraints.tight(const Size(8, 4)));
      whiteTree.paint(whiteBuffer, Offset.zero);

      expect(whiteBuffer.getCharacter(2, 1), equals('H'));
      expect(whiteBuffer.getBackground(2, 1), equals(Colors.white.argb));
      expect(whiteBuffer.getForeground(2, 1), equals(Colors.black.argb));

      // Light button body, but textStyle overrides cell background to black.
      final blackBgOverride = InkwellButton(
        text: 'Hi',
        onPressed: () {},
        color1: Colors.white,
        textStyle: const Style(
          foreground: Colors.white,
          background: Colors.black,
        ),
      );
      final blackTree = ElementWidget(blackBgOverride);
      final blackBuffer = Buffer.blank(8, 4);
      blackTree.layout(BoxConstraints.tight(const Size(8, 4)));
      blackTree.paint(blackBuffer, Offset.zero);

      expect(blackBuffer.getCharacter(2, 1), equals('H'));
      expect(blackBuffer.getBackground(2, 1), equals(Colors.black.argb));
      expect(blackBuffer.getForeground(2, 1), equals(Colors.white.argb));
    });

    test(
      'compact mode adjusts foreground contrast on light and dark backgrounds',
      () {
        // H == 1 light-on-light falls back to black.
        final lightCompact = InkwellButton(
          text: 'OK',
          onPressed: () {},
          color1: Colors.white,
          textStyle: const Style(foreground: Colors.white),
        );
        final lightTree = ElementWidget(lightCompact);
        final lightBuffer = Buffer.blank(6, 1);
        lightTree.layout(BoxConstraints.tight(const Size(6, 1)));
        lightTree.paint(lightBuffer, Offset.zero);

        expect(lightBuffer.getCharacter(2, 0), equals('O'));
        expect(lightBuffer.getBackground(2, 0), equals(Colors.white.argb));
        expect(lightBuffer.getForeground(2, 0), equals(Colors.black.argb));

        // W == 1 dark-on-dark falls back to white and skips overflowing wide glyph.
        final narrowCompact = InkwellButton(
          text: 'X',
          onPressed: () {},
          color1: CharmColors.charple,
          textStyle: const Style(foreground: Colors.black),
        );
        final narrowTree = ElementWidget(narrowCompact);
        final narrowBuffer = Buffer.blank(3, 3);
        narrowTree.layout(BoxConstraints.tight(const Size(1, 3)));
        narrowTree.paint(narrowBuffer, Offset.zero);

        expect(narrowBuffer.getCharacter(0, 1), equals('X'));
        expect(
          narrowBuffer.getBackground(0, 1),
          equals(CharmColors.charple.argb),
        );
        expect(narrowBuffer.getForeground(0, 1), equals(Colors.white.argb));
      },
    );

    test(
      'compact mode preserves per-cell ripple background and per-cell contrast',
      () {
        fakeAsync((async) {
          final rippleCompact = InkwellButton(
            text: 'ABCDEF',
            onPressed: () {},
            color1: Colors.black,
            color2: Colors.white,
            textStyle: const Style(foreground: Colors.white),
          );
          final rippleTree = ElementWidget(rippleCompact);
          final rippleBuffer = Buffer.blank(10, 1);

          rippleTree.layout(BoxConstraints.tight(const Size(10, 1)));
          rippleTree.paint(rippleBuffer, Offset.zero);

          rippleCompact.handleMouseEvent(
            const MouseEvent(
              x: 0,
              y: 0,
              button: MouseButton.left,
              type: MouseEventType.press,
            ),
            0,
            0,
          );

          async.elapse(const Duration(milliseconds: 100));

          rippleTree.layout(BoxConstraints.tight(const Size(10, 1)));
          rippleTree.paint(rippleBuffer, Offset.zero);

          // Label 'ABCDEF' spans x = 2..7; ripple wave at t=100ms covers x<=4.
          // Pressing also focuses the button, so baseline highlight bg is
          // Color(40, 40, 40) while cells inside the ripple blend toward white.
          const focusedBaseBg = Color(40, 40, 40);
          expect(rippleBuffer.getCharacter(2, 0), equals('A'));
          expect(
            rippleBuffer.getBackground(2, 0),
            isNot(equals(focusedBaseBg.argb)),
          );
          expect(rippleBuffer.getForeground(2, 0), equals(Colors.black.argb));

          expect(rippleBuffer.getCharacter(7, 0), equals('F'));
          expect(rippleBuffer.getBackground(7, 0), equals(focusedBaseBg.argb));
          expect(
            rippleBuffer.getBackground(7, 0),
            isNot(equals(rippleBuffer.getBackground(2, 0))),
          );
          expect(rippleBuffer.getForeground(7, 0), equals(Colors.white.argb));
        });
      },
    );
  });
}
