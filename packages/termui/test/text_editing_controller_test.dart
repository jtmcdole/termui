import 'package:termui/termui.dart';
import 'package:termui/ui/event.dart' as ev;
import 'package:test/test.dart';

void main() {
  group('TextEditingController Tests', () {
    test('Initializes with default empty values', () {
      final controller = TextEditingController();
      expect(controller.text, isEmpty);
      expect(controller.value.selection.baseOffset, equals(0));
      expect(controller.value.selection.extentOffset, equals(0));
      expect(controller.value.selection.cursorLine, equals(0));
      expect(controller.value.selection.cursorColumn, equals(0));
    });

    test('Initializes with text', () {
      final controller = TextEditingController(text: 'Hello\nWorld');
      expect(controller.text, equals('Hello\nWorld'));
      expect(controller.value.lines, equals(['Hello', 'World']));
      // Cursor should be at the end
      expect(controller.value.selection.cursorLine, equals(1));
      expect(controller.value.selection.cursorColumn, equals(5));
    });

    test('Notifies listeners on value change', () {
      final controller = TextEditingController();
      var count = 0;
      controller.addListener(() {
        count++;
      });

      controller.text = 'New Text';
      expect(count, equals(1));
      expect(controller.text, equals('New Text'));

      // Listener shouldn't notify if value hasn't changed
      controller.value = controller.value;
      expect(count, equals(1));
    });

    test('Undo and Redo stacks', () {
      final controller = TextEditingController(text: 'Initial');
      controller.saveStateToHistory();
      controller.text = 'Change 1';
      controller.saveStateToHistory();
      controller.text = 'Change 2';

      expect(controller.text, equals('Change 2'));

      // Undo 1
      controller.undo();
      expect(controller.text, equals('Change 1'));

      // Undo 2
      controller.undo();
      expect(controller.text, equals('Initial'));

      // Redo 1
      controller.redo();
      expect(controller.text, equals('Change 1'));

      // Redo 2
      controller.redo();
      expect(controller.text, equals('Change 2'));
    });

    test('clearHistory clears undo and redo stacks without notifying', () {
      final controller = TextEditingController(text: 'Initial');
      controller.saveStateToHistory();
      controller.text = 'Change 1';
      controller.saveStateToHistory();
      controller.text = 'Change 2';
      controller.undo();
      expect(controller.text, equals('Change 1'));

      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.clearHistory();
      expect(notifications, equals(0));
      expect(controller.text, equals('Change 1'));

      controller.undo();
      expect(controller.text, equals('Change 1'));

      controller.redo();
      expect(controller.text, equals('Change 1'));
      expect(notifications, equals(0));
    });
  });

  group('Issue #459: out-of-bounds TextEditingValue selection clamping', () {
    setUp(() {
      FocusManager.instance.setPrimaryFocus(null);
    });

    test(
      'clamps positive and negative out-of-bounds selection fields on value=',
      () {
        final controller = TextEditingController(text: 'hi');

        controller.value = const TextEditingValue(
          text: 'hi',
          selection: TextSelection(
            baseOffset: 10,
            extentOffset: 20,
            cursorLine: 5,
            cursorColumn: 10,
          ),
        );
        expect(controller.value.selection.cursorLine, equals(0));
        expect(controller.value.selection.cursorColumn, equals(2));
        expect(controller.value.selection.baseOffset, equals(2));
        expect(controller.value.selection.extentOffset, equals(2));

        controller.value = const TextEditingValue(
          text: 'hi',
          selection: TextSelection(
            baseOffset: -3,
            extentOffset: -1,
            cursorLine: -2,
            cursorColumn: -1,
          ),
        );
        expect(controller.value.selection.cursorLine, equals(0));
        expect(controller.value.selection.cursorColumn, equals(0));
        expect(controller.value.selection.baseOffset, equals(0));
        expect(controller.value.selection.extentOffset, equals(0));

        // Multiline and CRLF bounds ('a', '\r\n', 'b', 'c' -> 4 graphemes).
        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 99, line: 0, column: 10),
        );
        expect(controller.value.selection.cursorLine, equals(0));
        expect(controller.value.selection.cursorColumn, equals(1));
        expect(controller.value.selection.baseOffset, equals(4));
        expect(controller.value.selection.extentOffset, equals(4));

        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 99, line: 5, column: 10),
        );
        expect(controller.value.selection.cursorLine, equals(1));
        expect(controller.value.selection.cursorColumn, equals(2));
        expect(controller.value.selection.baseOffset, equals(4));
        expect(controller.value.selection.extentOffset, equals(4));

        // Reversed out-of-bounds selection preserves direction after clamping.
        controller.value = const TextEditingValue(
          text: 'hi',
          selection: TextSelection(
            baseOffset: 99,
            extentOffset: -5,
            cursorLine: 0,
            cursorColumn: 0,
          ),
        );
        expect(controller.value.selection.baseOffset, equals(2));
        expect(controller.value.selection.extentOffset, equals(0));

        // Empty text and ZWJ emoji grapheme bounds.
        controller.value = const TextEditingValue(
          text: '',
          selection: TextSelection(
            baseOffset: 3,
            extentOffset: 5,
            cursorLine: 2,
            cursorColumn: 4,
          ),
        );
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 0, line: 0, column: 0)),
        );

        controller.value = const TextEditingValue(
          text: '👨‍👩‍👧‍👦',
          selection: TextSelection(
            baseOffset: 10,
            extentOffset: 10,
            cursorLine: 1,
            cursorColumn: 10,
          ),
        );
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 1, line: 0, column: 1)),
        );
      },
    );

    test(
      'does not notify when out-of-bounds value clamps to current value',
      () {
        final controller = TextEditingController(text: 'hi');
        var notifications = 0;
        controller.addListener(() => notifications++);

        // Controller already starts at (line: 0, col: 2, offset: 2).
        controller.value = const TextEditingValue(
          text: 'hi',
          selection: TextSelection(
            baseOffset: 99,
            extentOffset: 99,
            cursorLine: 5,
            cursorColumn: 10,
          ),
        );
        expect(notifications, equals(0));

        // saveStateToHistory snapshots the clamped value rather than raw input.
        controller.saveStateToHistory();
        controller.text = 'changed';
        controller.undo();
        expect(controller.text, equals('hi'));
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 2, line: 0, column: 2)),
        );
      },
    );

    test(
      'vertical move pass-through does not consume boundary keys for out-of-bounds cursorLine',
      () {
        final controller = TextEditingController(text: 'hi');
        final field = TextField(controller: controller, multiline: true);

        controller.value = const TextEditingValue(
          text: 'hi',
          selection: TextSelection(
            baseOffset: 0,
            extentOffset: 0,
            cursorLine: 5,
            cursorColumn: 0,
          ),
        );
        expect(field.handleKeyEvent(const KeyEvent('', KeyType.up)), isFalse);

        controller.value = const TextEditingValue(
          text: 'hi',
          selection: TextSelection(
            baseOffset: 0,
            extentOffset: 0,
            cursorLine: -1,
            cursorColumn: 0,
          ),
        );
        expect(field.handleKeyEvent(const KeyEvent('', KeyType.down)), isFalse);
      },
    );

    test(
      'out-of-bounds selection offsets collapse cleanly without no-op undo snapshots',
      () {
        final controller = TextEditingController(text: 'hi');
        final field = TextField(controller: controller);

        controller.value = const TextEditingValue(
          text: 'hi',
          selection: TextSelection(
            baseOffset: 10,
            extentOffset: 20,
            cursorLine: 5,
            cursorColumn: 10,
          ),
        );

        // Both offsets clamp to 2, so there is no active selection to delete.
        expect(controller.deleteSelection(), isFalse);

        // Backspace deletes 'i' rather than treating (10, 20) as a selection.
        expect(
          field.handleKeyEvent(const KeyEvent('', KeyType.backspace)),
          isTrue,
        );
        expect(controller.text, equals('h'));

        // Undo restores the clamped prior state ('hi' at line 0, col 2).
        expect(
          field.handleKeyEvent(
            const KeyEvent(
              'z',
              KeyType.character,
              modifiers: {ev.Modifier.control},
            ),
          ),
          isTrue,
        );
        expect(controller.text, equals('hi'));
        expect(controller.value.selection.cursorLine, equals(0));
        expect(controller.value.selection.cursorColumn, equals(2));
      },
    );

    test(
      'focused TextField paints cursor at clamped cell for out-of-bounds cursorLine/cursorColumn',
      () {
        final controller = TextEditingController(text: 'hi');
        final field = TextField(
          controller: controller,
          multiline: true,
          focused: true,
          cursorStyle: const Style(modifiers: Modifier.reverse),
        );
        final element = field.createElement()
          ..mount(null)
          ..rebuild()
          ..layout(BoxConstraints.tight(const Size(10, 2)));

        // Out-of-bounds cursorLine should clamp to line 0, col 0.
        controller.value = const TextEditingValue(
          text: 'hi',
          selection: TextSelection(
            baseOffset: 0,
            extentOffset: 0,
            cursorLine: 5,
            cursorColumn: 0,
          ),
        );
        final bufHighLine = Buffer.blank(10, 2);
        element.paint(bufHighLine, Offset.zero);
        expect(
          Modifier.has(bufHighLine.getModifiers(0, 0), Modifier.reverse),
          isTrue,
        );

        // Negative cursorColumn should clamp to line 0, col 0.
        controller.value = const TextEditingValue(
          text: 'hi',
          selection: TextSelection(
            baseOffset: 0,
            extentOffset: 0,
            cursorLine: 0,
            cursorColumn: -1,
          ),
        );
        final bufNegCol = Buffer.blank(10, 2);
        element.paint(bufNegCol, Offset.zero);
        expect(
          Modifier.has(bufNegCol.getModifiers(0, 0), Modifier.reverse),
          isTrue,
        );
      },
    );
  });
}
