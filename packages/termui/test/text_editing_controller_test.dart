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
        // Issue #523: collapsed non-zero (line, col) reconciles offset to (0, 1) -> 1.
        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 99, line: 0, column: 10),
        );
        expect(controller.value.selection.cursorLine, equals(0));
        expect(controller.value.selection.cursorColumn, equals(1));
        expect(controller.value.selection.baseOffset, equals(1));
        expect(controller.value.selection.extentOffset, equals(1));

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

  group('Issue #523: collapsed TextSelection reconciliation', () {
    setUp(() {
      FocusManager.instance.setPrimaryFocus(null);
    });

    test(
      'reconciles CRLF out-of-bounds collapsed selection from clamped (line, column)',
      () {
        final controller = TextEditingController(text: 'a\r\nbc');
        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 99, line: 0, column: 10),
        );
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 1, line: 0, column: 1)),
        );
      },
    );

    test(
      'derives (cursorLine, cursorColumn) from clamped offset when line and column are 0',
      () {
        final controller = TextEditingController();

        // Single-line offset-only collapsed selection.
        controller.value = const TextEditingValue(
          text: 'hello world',
          selection: TextSelection.collapsed(offset: 5),
        );
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 5, line: 0, column: 5)),
        );

        // LF multiline offset across newline boundary ('ab' + '\n' + 'cde').
        controller.value = const TextEditingValue(
          text: 'ab\ncde',
          selection: TextSelection.collapsed(offset: 5),
        );
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 5, line: 1, column: 2)),
        );

        // CRLF multiline offsets: 'a'(0), '\r\n'(1), 'b'(2), 'c'(3), EOF(4).
        for (final expected in const [
          (offset: 0, line: 0, col: 0),
          (offset: 1, line: 0, col: 1),
          (offset: 2, line: 1, col: 0),
          (offset: 3, line: 1, col: 1),
          (offset: 4, line: 1, col: 2),
        ]) {
          controller.value = TextEditingValue(
            text: 'a\r\nbc',
            selection: TextSelection.collapsed(offset: expected.offset),
          );
          expect(
            controller.value.selection,
            equals(
              TextSelection.collapsed(
                offset: expected.offset,
                line: expected.line,
                column: expected.col,
              ),
            ),
          );
        }

        // Offset past EOF clamps to totalChars and derives EOF (line, column).
        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 50),
        );
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 4, line: 1, column: 2)),
        );

        // Positive offset on empty text clamps to offset 0 at (0, 0).
        controller.value = const TextEditingValue(
          text: '',
          selection: TextSelection.collapsed(offset: 5),
        );
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 0, line: 0, column: 0)),
        );
      },
    );

    test(
      'derives offset from clamped (cursorLine, cursorColumn) when offset is 0',
      () {
        final controller = TextEditingController();

        controller.value = const TextEditingValue(
          text: 'ab\ncde',
          selection: TextSelection.collapsed(offset: 0, line: 1, column: 2),
        );
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 5, line: 1, column: 2)),
        );

        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 0, line: 1, column: 2),
        );
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 4, line: 1, column: 2)),
        );

        // Out-of-bounds line/column with offset 0 clamps and reconciles offset.
        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 0, line: 1, column: 99),
        );
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 4, line: 1, column: 2)),
        );
      },
    );

    test('handles negative line, column, and offset combinations', () {
      final controller = TextEditingController();

      // Negative offset with default (0, 0) clamps to 0 at (0, 0).
      controller.value = const TextEditingValue(
        text: 'a\r\nbc',
        selection: TextSelection.collapsed(offset: -5),
      );
      expect(
        controller.value.selection,
        equals(const TextSelection.collapsed(offset: 0, line: 0, column: 0)),
      );

      // Negative line or column takes (line, col) path and clamps to 0.
      controller.value = const TextEditingValue(
        text: 'hello',
        selection: TextSelection.collapsed(offset: 3, line: -1, column: 0),
      );
      expect(
        controller.value.selection,
        equals(const TextSelection.collapsed(offset: 0, line: 0, column: 0)),
      );

      controller.value = const TextEditingValue(
        text: 'hello',
        selection: TextSelection.collapsed(offset: 3, line: 0, column: -2),
      );
      expect(
        controller.value.selection,
        equals(const TextSelection.collapsed(offset: 0, line: 0, column: 0)),
      );

      // Valid line with negative column clamps column to 0 on that line.
      controller.value = const TextEditingValue(
        text: 'a\r\nbc',
        selection: TextSelection.collapsed(offset: 0, line: 1, column: -3),
      );
      expect(
        controller.value.selection,
        equals(const TextSelection.collapsed(offset: 2, line: 1, column: 0)),
      );

      // Negative offset with valid non-zero (line, col) reconciles to line/col offset.
      controller.value = const TextEditingValue(
        text: 'a\r\nbc',
        selection: TextSelection.collapsed(offset: -5, line: 1, column: 2),
      );
      expect(
        controller.value.selection,
        equals(const TextSelection.collapsed(offset: 4, line: 1, column: 2)),
      );
    });

    test('uses grapheme cluster counts for ZWJ emoji and combining marks', () {
      // Graphemes: [0]='👨‍👩‍👧‍👦', [1]='a', [2]='\r\n', [3]='e\u0301', [4]='🔥' (total 5).
      const text = '👨‍👩‍👧‍👦a\r\ne\u0301🔥';
      final controller = TextEditingController(text: text);

      // Offset-only path derives grapheme-based (line, column).
      controller.value = const TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: 4),
      );
      expect(
        controller.value.selection,
        equals(const TextSelection.collapsed(offset: 4, line: 1, column: 1)),
      );

      // (line, column) path derives grapheme-based offset.
      controller.value = const TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: 0, line: 1, column: 2),
      );
      expect(
        controller.value.selection,
        equals(const TextSelection.collapsed(offset: 5, line: 1, column: 2)),
      );

      // Clamped column on line 0 reconciles offset to end of line 0 (2, not 5).
      controller.value = const TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: 99, line: 0, column: 10),
      );
      expect(
        controller.value.selection,
        equals(const TextSelection.collapsed(offset: 2, line: 0, column: 2)),
      );
    });

    test(
      'does not notify or unlock manual scroll when reconciled selection is unchanged',
      () {
        final controller = TextEditingController(text: 'a\r\nbc');
        controller.scrollOffset = 1;
        var notifications = 0;
        controller.addListener(() => notifications++);

        // Controller starts at EOF: offset 4, line 1, col 2.
        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 4),
        );
        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 0, line: 1, column: 2),
        );
        expect(notifications, equals(0));
        expect(controller.scrollOffset, equals(1));
      },
    );

    test(
      'keeps TextField typing and Shift selection synchronized after collapsed reconciliation',
      () {
        final controller = TextEditingController(text: 'a\r\nbc');
        final field = TextField(controller: controller, multiline: true);

        // Assign offset-only collapsed selection (offset 3 -> line 1, col 1) and type.
        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 3),
        );
        expect(
          field.handleKeyEvent(const KeyEvent('X', KeyType.character)),
          isTrue,
        );
        expect(controller.text, equals('a\r\nbXc'));
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 4, line: 1, column: 2)),
        );

        // Assign (line, col)-only collapsed selection with offset 0 and Shift+Right.
        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 0, line: 1, column: 1),
        );
        expect(
          field.handleKeyEvent(
            const KeyEvent('', KeyType.right, modifiers: {ev.Modifier.shift}),
          ),
          isTrue,
        );
        expect(controller.selectedText, equals('c'));
        expect(
          controller.value.selection,
          equals(
            const TextSelection(
              baseOffset: 3,
              extentOffset: 4,
              cursorLine: 1,
              cursorColumn: 2,
            ),
          ),
        );

        // insertText after offset-only reconciliation inserts at reconciled offset.
        controller.value = const TextEditingValue(
          text: 'a\r\nbc',
          selection: TextSelection.collapsed(offset: 2),
        );
        controller.insertText('Z');
        expect(controller.text, equals('a\r\nZbc'));
        expect(
          controller.value.selection,
          equals(const TextSelection.collapsed(offset: 3, line: 1, column: 1)),
        );
      },
    );

    test(
      'TextField(cursorPosition:) reconciles multi-line absolute grapheme offset',
      () {
        final lfField = TextField(
          initialText: 'ab\ncd',
          multiline: true,
          cursorPosition: 4,
        );
        expect(
          lfField.controller.value.selection,
          equals(const TextSelection.collapsed(offset: 4, line: 1, column: 1)),
        );
        expect(lfField.cursorLine, equals(1));
        expect(lfField.cursorColumn, equals(1));

        final crlfField = TextField(
          initialText: 'a\r\nbc',
          multiline: true,
          cursorPosition: 3,
        );
        expect(
          crlfField.controller.value.selection,
          equals(const TextSelection.collapsed(offset: 3, line: 1, column: 1)),
        );

        final clampedField = TextField(
          initialText: 'ab\ncd',
          multiline: true,
          cursorPosition: 99,
        );
        expect(
          clampedField.controller.value.selection,
          equals(const TextSelection.collapsed(offset: 5, line: 1, column: 2)),
        );
      },
    );

    test('preserves independent clamping for non-collapsed selections', () {
      final controller = TextEditingController(text: 'a\r\nbc');
      controller.value = const TextEditingValue(
        text: 'a\r\nbc',
        selection: TextSelection(
          baseOffset: 0,
          extentOffset: 99,
          cursorLine: 0,
          cursorColumn: 10,
        ),
      );
      expect(
        controller.value.selection,
        equals(
          const TextSelection(
            baseOffset: 0,
            extentOffset: 4,
            cursorLine: 0,
            cursorColumn: 1,
          ),
        ),
      );
    });
  });
}
