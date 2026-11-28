import 'package:termui/termui.dart';
import 'package:test/test.dart';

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
}
