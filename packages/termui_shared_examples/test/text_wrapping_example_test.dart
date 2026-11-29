import 'package:termui/termui.dart';
import 'package:termui/ui/event.dart' as ui;
import 'package:termui_shared_examples/widget_book/text_wrapping.dart';
import 'package:test/test.dart';

String _bufferSnapshot(Buffer buffer) {
  final lines = <String>[];
  for (var y = 0; y < buffer.height; y++) {
    final row = [
      for (var x = 0; x < buffer.width; x++) buffer.getCharacter(x, y),
    ].join();
    lines.add(row.trimRight());
  }
  return lines.join('\n');
}

void main() {
  group('TextWrappingExample Widget Book page', () {
    test('renders U+200B URL and U+00AD soft-hyphenated prose cards', () {
      final example = TextWrappingExample()..init();
      final widget = example.build(focusDemoPane: true, width: 60, height: 30);
      final element = widget.createElement()..mount(null);
      element.layout(const BoxConstraints(maxWidth: 60, maxHeight: 30));
      final buffer = Buffer.blank(60, 30);
      element.paint(buffer, Offset.zero);

      final rendered = _bufferSnapshot(buffer);
      expect(rendered, contains('Text Wrapping: U+200B (ZWSP) & U+00AD'));
      expect(rendered, contains('Inner width: 16 cols'));
      expect(rendered, contains('https://'));
      expect(rendered, contains('github.com/'));
      expect(
        buffer.getUri(1, 6),
        equals('https://github.com/jtmcdole/termui/issues/556'),
      );
      expect(
        buffer.getUri(1, 7),
        equals('https://github.com/jtmcdole/termui/issues/556'),
      );
      expect(rendered, contains('Supercalifragil-'));
      expect(rendered, contains('istic interna-'));
      expect(rendered, contains('tionalization'));
      expect(rendered, contains('日本語テキスト-'));
    });

    test('adjusts wrap box width via keyboard bindings and clamps bounds', () {
      final example = TextWrappingExample();
      expect(example.boxWidth, equals(TextWrappingExample.defaultBoxWidth));
      expect(example.helpBindings, containsPair('- / [', isNotEmpty));

      expect(
        example.handleKeyEvent(ui.KeyEvent('-', ui.KeyType.character)),
        isTrue,
      );
      expect(example.boxWidth, equals(TextWrappingExample.defaultBoxWidth - 1));

      expect(
        example.handleKeyEvent(ui.KeyEvent('+', ui.KeyType.character)),
        isTrue,
      );
      expect(example.boxWidth, equals(TextWrappingExample.defaultBoxWidth));

      // Shrink down to minBoxWidth floor.
      for (var i = 0; i < 30; i++) {
        example.handleKeyEvent(ui.KeyEvent('[', ui.KeyType.character));
      }
      expect(example.boxWidth, equals(TextWrappingExample.minBoxWidth));

      // Grow up to maxBoxWidth ceiling.
      for (var i = 0; i < 60; i++) {
        example.handleKeyEvent(ui.KeyEvent(']', ui.KeyType.character));
      }
      expect(example.boxWidth, equals(TextWrappingExample.maxBoxWidth));

      // Reset back to default.
      expect(
        example.handleKeyEvent(ui.KeyEvent('r', ui.KeyType.character)),
        isTrue,
      );
      expect(example.boxWidth, equals(TextWrappingExample.defaultBoxWidth));

      // Unhandled keys (including 'h' reserved for WidgetBookApp help) return false.
      expect(
        example.handleKeyEvent(ui.KeyEvent('h', ui.KeyType.character)),
        isFalse,
      );
      expect(
        example.handleKeyEvent(ui.KeyEvent('x', ui.KeyType.character)),
        isFalse,
      );
    });

    test('scrolls preview cards with arrow/page keys and mouse wheel', () {
      final example = TextWrappingExample()..init();
      // Layout inside a short viewport so cards exceed visible height.
      final widget = example.build(focusDemoPane: true, width: 50, height: 18);
      final element = widget.createElement()..mount(null);
      element.layout(const BoxConstraints(maxWidth: 50, maxHeight: 18));
      element.paint(Buffer.blank(50, 18), Offset.zero);

      expect(example.scrollOffset, equals(0));
      expect(example.handleKeyEvent(ui.KeyEvent('', ui.KeyType.down)), isTrue);
      expect(example.scrollOffset, equals(1));
      expect(
        example.handleKeyEvent(ui.KeyEvent('', ui.KeyType.pageDown)),
        isTrue,
      );
      expect(example.scrollOffset, equals(6));
      expect(example.handleKeyEvent(ui.KeyEvent('', ui.KeyType.up)), isTrue);
      expect(example.scrollOffset, equals(5));
      expect(
        example.handleKeyEvent(ui.KeyEvent('', ui.KeyType.pageUp)),
        isTrue,
      );
      expect(example.scrollOffset, equals(0));

      example.handleMouseEvent(
        const ui.MouseEvent(
          x: 0,
          y: 0,
          button: ui.MouseButton.wheelDown,
          type: ui.MouseEventType.press,
        ),
        5,
        5,
        50,
        18,
      );
      expect(example.scrollOffset, equals(3));
      example.handleMouseEvent(
        const ui.MouseEvent(
          x: 0,
          y: 0,
          button: ui.MouseButton.wheelUp,
          type: ui.MouseEventType.press,
        ),
        5,
        5,
        50,
        18,
      );
      expect(example.scrollOffset, equals(0));
    });
  });
}
