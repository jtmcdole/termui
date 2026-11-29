import 'package:termui/termui.dart';
import 'package:test/test.dart';

typedef _WriteCall = ({int x, int y, String text});

class _RecordingBuffer extends Buffer {
  final List<_WriteCall> writes = [];

  _RecordingBuffer(super.width, super.height) : super.blank();

  @override
  void writeString(int x, int y, String text, Style style) {
    writes.add((x: x, y: y, text: text));
    super.writeString(x, y, text, style);
  }
}

void main() {
  test(
    'DecoratedBox calculates correct intrinsic height under unbounded constraints',
    () {
      final menuBarRow = Row([
        Text(' File ', style: const Style(foreground: Color(255, 255, 255))),
      ]);

      final w = Column([
        DecoratedBox(
          decoration: const BoxDecoration(border: Border.single),
          child: menuBarRow,
        ),
      ]);

      final rootElement = w.createElement();
      rootElement.rebuild();
      rootElement.layout(
        BoxConstraints(
          minWidth: 0,
          maxWidth: 80,
          minHeight: 0,
          maxHeight: BoxConstraints.infinity,
        ),
      );

      // The text is 1 high, + top border + bottom border = 3
      expect(rootElement.size.height, greaterThanOrEqualTo(3));
    },
  );

  test(
    'DecoratedBox calculates correct intrinsic width under unbounded constraints',
    () {
      final menuCol = Column([
        Text('File', style: const Style(foreground: Color(255, 255, 255))),
      ]);

      final w = Row([
        DecoratedBox(
          decoration: const BoxDecoration(border: Border.single),
          child: menuCol,
        ),
      ]);

      final rootElement = w.createElement();
      rootElement.rebuild();
      rootElement.layout(
        BoxConstraints(
          minWidth: 0,
          maxWidth: BoxConstraints.infinity,
          minHeight: 0,
          maxHeight: 24,
        ),
      );

      // The text is "File" (width 4).
      // + left border (width 1) + right border (width 1) = 6
      expect(rootElement.size.width, greaterThanOrEqualTo(6));
    },
  );

  group('Issue #443: horizontal border gradient with zero-width characters', () {
    const startColor = Color(0, 240, 200);
    const endColor = Color(180, 40, 250);

    test(
      'DecoratedBox horizontal gradient does not throw RangeError on zero-width right border and corners',
      () {
        final widget = DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(
              topChar: '─',
              bottomChar: '─',
              leftChar: '│',
              rightChar: '\u200B',
              topLeftChar: '┌',
              topRightChar: '\u200B',
              bottomLeftChar: '└',
              bottomRightChar: '\u200B',
            ),
            borderStartColor: startColor,
            borderEndColor: endColor,
            borderGradientAngle: 0.0,
          ),
          child: const Text('Hi'),
        );

        final element = widget.createElement() as DecoratedBoxElement;
        element.mount(null);
        element.layout(BoxConstraints.tight(const Size(10, 4)));

        final buffer = Buffer.blank(10, 4);
        expect(() => element.paint(buffer, Offset.zero), returnsNormally);

        expect(buffer.getCharacter(0, 0), '┌');
        expect(buffer.getCharacter(1, 0), '─');
        expect(buffer.getCharacter(9, 0), '─');
        expect(buffer.getCharacter(0, 1), '│');
        expect(buffer.getCharacter(0, 3), '└');
        expect(buffer.getCharacter(9, 3), '─');
        expect(buffer.getForeground(0, 0), startColor.argb);
        expect(buffer.getForeground(9, 0), endColor.argb);
      },
    );

    test(
      'DecoratedBox horizontal gradient handles zero-width topRightChar and bottomRightChar with visible rightChar',
      () {
        final widget = DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(
              topChar: '─',
              bottomChar: '─',
              leftChar: '│',
              rightChar: '│',
              topLeftChar: '┌',
              topRightChar: '\u200B',
              bottomLeftChar: '└',
              bottomRightChar: '\u200B',
            ),
            borderStartColor: startColor,
            borderEndColor: endColor,
            borderGradientAngle: 0.0,
          ),
          child: const Text('Hi'),
        );

        final element = widget.createElement() as DecoratedBoxElement;
        element.mount(null);
        element.layout(BoxConstraints.tight(const Size(10, 4)));

        final buffer = Buffer.blank(10, 4);
        expect(() => element.paint(buffer, Offset.zero), returnsNormally);

        expect(buffer.getCharacter(0, 0), '┌');
        expect(buffer.getCharacter(9, 1), '│');
        expect(buffer.getForeground(9, 1), endColor.argb);
      },
    );

    test(
      'DecoratedBox horizontal gradient handles zero-width and single-column bounds safely',
      () {
        const zeroWidthBorder = Border(
          topChar: '─',
          bottomChar: '─',
          leftChar: '\u200B',
          rightChar: '\u200B',
          topLeftChar: '\u200B',
          topRightChar: '\u200B',
          bottomLeftChar: '\u200B',
          bottomRightChar: '\u200B',
        );

        for (final size in const [Size(0, 4), Size(1, 4)]) {
          final widget = DecoratedBox(
            decoration: const BoxDecoration(
              border: zeroWidthBorder,
              borderStartColor: startColor,
              borderEndColor: endColor,
              borderGradientAngle: 0.0,
            ),
            child: const Text(''),
          );

          final element = widget.createElement() as DecoratedBoxElement;
          element.mount(null);
          element.layout(BoxConstraints.tight(size));

          final buffer = Buffer.blank(4, 4);
          expect(() => element.paint(buffer, Offset.zero), returnsNormally);

          if (size.width == 1) {
            expect(buffer.getCharacter(0, 0), '─');
            expect(buffer.getForeground(0, 0), startColor.argb);
          }
        }
      },
    );

    test(
      'DecoratedBox angled gradient handles 1x1 degenerate bounds and backgroundColor merge',
      () {
        final widget = DecoratedBox(
          decoration: const BoxDecoration(
            backgroundColor: Colors.blue,
            border: Border.single,
            borderStartColor: startColor,
            borderEndColor: endColor,
            borderGradientAngle: 0.785,
          ),
          child: const Text(''),
        );

        final element = widget.createElement() as DecoratedBoxElement;
        element.mount(null);
        element.layout(BoxConstraints.tight(const Size(1, 1)));

        final buffer = Buffer.blank(1, 1);
        expect(() => element.paint(buffer, Offset.zero), returnsNormally);
        expect(buffer.getCharacter(0, 0), '┌');
        expect(buffer.getForeground(0, 0), startColor.argb);
        expect(buffer.getBackground(0, 0), Colors.blue.argb);
      },
    );
  });

  group('Issue #519: skip zero-width border and corner writeString calls', () {
    const startColor = Color(0, 240, 200);
    const endColor = Color(180, 40, 250);

    void expectStrictlyWithinBounds(
      List<_WriteCall> writes,
      Rect area, {
      String forbiddenText = '\u200B',
    }) {
      for (final call in writes) {
        expect(
          call.text,
          isNot(forbiddenText),
          reason:
              'Expected zero-width grapheme not to be passed to writeString at (${call.x}, ${call.y})',
        );
        expect(
          call.x,
          inInclusiveRange(area.x, area.x + area.width - 1),
          reason:
              'writeString("${call.text}") at x=${call.x} fell outside [${area.x}, ${area.x + area.width - 1}]',
        );
        expect(
          call.y,
          inInclusiveRange(area.y, area.y + area.height - 1),
          reason:
              'writeString("${call.text}") at y=${call.y} fell outside [${area.y}, ${area.y + area.height - 1}]',
        );
      }
    }

    test(
      'skips writeString for zero-width right edge and right corners (non-gradient and gradient)',
      () {
        const border = Border(
          topChar: '─',
          bottomChar: '─',
          leftChar: '│',
          rightChar: '\u200B',
          topLeftChar: '┌',
          topRightChar: '\u200B',
          bottomLeftChar: '└',
          bottomRightChar: '\u200B',
        );

        final decorations = [
          const BoxDecoration(border: border),
          const BoxDecoration(
            border: border,
            borderStartColor: startColor,
            borderEndColor: endColor,
            borderGradientAngle: 0.0,
          ),
          const BoxDecoration(
            border: border,
            borderStartColor: startColor,
            borderEndColor: endColor,
            borderGradientAngle: 0.785,
          ),
        ];

        const offset = Offset(2, 1);
        const boxSize = Size(8, 4);
        final area = Rect(offset.dx, offset.dy, boxSize.width, boxSize.height);

        for (final decoration in decorations) {
          final widget = DecoratedBox(
            decoration: decoration,
            child: const Text('Hi'),
          );

          final element = widget.createElement() as DecoratedBoxElement;
          element.mount(null);
          element.layout(BoxConstraints.tight(boxSize));

          final buffer = _RecordingBuffer(16, 8);
          element.paint(buffer, offset);

          expectStrictlyWithinBounds(buffer.writes, area);
          expect(buffer.getCharacter(offset.dx, offset.dy), '┌');
          expect(
            buffer.getCharacter(offset.dx + boxSize.width - 1, offset.dy),
            '─',
          );
          expect(buffer.getCharacter(offset.dx, offset.dy + 1), '│');
          expect(
            buffer.getCharacter(offset.dx, offset.dy + boxSize.height - 1),
            '└',
          );
          expect(
            buffer.getCharacter(offset.dx + boxSize.width, offset.dy),
            ' ',
          );
        }
      },
    );

    test(
      'skips writeString for zero-width rightChar even when right corners have non-zero width, and vice versa',
      () {
        const offset = Offset(1, 1);
        const boxSize = Size(8, 4);
        final area = Rect(offset.dx, offset.dy, boxSize.width, boxSize.height);

        const borders = [
          // Visible right corners, zero-width rightChar
          Border(
            topChar: '─',
            bottomChar: '─',
            leftChar: '│',
            rightChar: '\u200B',
            topLeftChar: '┌',
            topRightChar: '┐',
            bottomLeftChar: '└',
            bottomRightChar: '┘',
          ),
          // Visible rightChar, zero-width right corners
          Border(
            topChar: '─',
            bottomChar: '─',
            leftChar: '│',
            rightChar: '│',
            topLeftChar: '┌',
            topRightChar: '\u200B',
            bottomLeftChar: '└',
            bottomRightChar: '\u200B',
          ),
        ];

        for (final border in borders) {
          final widget = DecoratedBox(
            decoration: BoxDecoration(border: border),
            child: const Text('Hi'),
          );

          final element = widget.createElement() as DecoratedBoxElement;
          element.mount(null);
          element.layout(BoxConstraints.tight(boxSize));

          final buffer = _RecordingBuffer(12, 6);
          element.paint(buffer, offset);

          expectStrictlyWithinBounds(buffer.writes, area);
        }
      },
    );

    test(
      'skips writeString for all zero-width horizontal, vertical, and corner border characters',
      () {
        const zeroWidthBorder = Border(
          topChar: '\u200B',
          bottomChar: '\u200B',
          leftChar: '\u200B',
          rightChar: '\u200B',
          topLeftChar: '\u200B',
          topRightChar: '\u200B',
          bottomLeftChar: '\u200B',
          bottomRightChar: '\u200B',
        );

        final widget = DecoratedBox(
          decoration: const BoxDecoration(border: zeroWidthBorder),
          child: const SizedBox(),
        );

        final element = widget.createElement() as DecoratedBoxElement;
        element.mount(null);
        element.layout(BoxConstraints.tight(const Size(6, 4)));

        final buffer = _RecordingBuffer(10, 6);
        element.paint(buffer, const Offset(1, 1));

        expect(buffer.writes, isEmpty);
      },
    );

    test(
      'refreshes cached border widths when updated to zero-width border before paint without relayout',
      () {
        final initialWidget = DecoratedBox(
          decoration: const BoxDecoration(border: Border.single),
          child: const SizedBox(),
        );
        final updatedWidget = DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(
              topChar: '\u200B',
              bottomChar: '\u200B',
              leftChar: '\u200B',
              rightChar: '\u200B',
              topLeftChar: '\u200B',
              topRightChar: '\u200B',
              bottomLeftChar: '\u200B',
              bottomRightChar: '\u200B',
            ),
          ),
          child: const SizedBox(),
        );

        final element = initialWidget.createElement() as DecoratedBoxElement;
        element.mount(null);
        element.layout(BoxConstraints.tight(const Size(6, 4)));
        element.update(updatedWidget);

        final buffer = _RecordingBuffer(10, 6);
        element.paint(buffer, const Offset(1, 1));

        expect(buffer.writes, isEmpty);
      },
    );
  });
}
