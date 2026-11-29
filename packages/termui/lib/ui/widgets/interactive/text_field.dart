import 'dart:async';
import 'dart:math';

import 'package:characters/characters.dart';
import 'package:clock/clock.dart';
import 'package:termui/termui.dart';
import 'package:termui/terminal/terminal.dart' as term;
import 'package:termui/ui/event.dart' as ev;

/// Builds a styled [TextSpan] tree representing [text] using [baseStyle].
typedef TextFieldSpanBuilder = TextSpan Function(String text, Style baseStyle);

/// Actions supported by the [TextField] widget.
enum TextFieldAction {
  /// Move cursor left.
  moveLeft,

  /// Move cursor right.
  moveRight,

  /// Move cursor up.
  moveUp,

  /// Move cursor down.
  moveDown,

  /// Move cursor up by one viewport page.
  pageUp,

  /// Move cursor down by one viewport page.
  pageDown,

  /// Move cursor one word to the left.
  moveWordLeft,

  /// Move cursor one word to the right.
  moveWordRight,

  /// Move cursor to the start of the line.
  moveToLineStart,

  /// Move cursor to the end of the line.
  moveToLineEnd,

  /// Extend selection left by one character.
  selectLeft,

  /// Extend selection right by one character.
  selectRight,

  /// Extend selection up by one line.
  selectUp,

  /// Extend selection down by one line.
  selectDown,

  /// Extend selection up by one viewport page.
  selectPageUp,

  /// Extend selection down by one viewport page.
  selectPageDown,

  /// Extend selection one word to the left.
  selectWordLeft,

  /// Extend selection one word to the right.
  selectWordRight,

  /// Extend selection to the start of the line.
  selectToLineStart,

  /// Extend selection to the end of the line.
  selectToLineEnd,

  /// Select the entire text buffer.
  selectAll,

  /// Delete character to the left.
  deleteLeft,

  /// Delete character to the right.
  deleteRight,

  /// Delete word to the left.
  deleteWordLeft,

  /// Delete word to the right.
  deleteWordRight,

  /// Delete to the start of the line.
  deleteToLineStart,

  /// Delete to the end of the line.
  deleteToLineEnd,

  /// Undo last change.
  undo,

  /// Redo last undone change.
  redo,
}

/// A keyboard shortcut representation for assigning to [TextFieldAction]s.
class TextFieldShortcut {
  /// The key type.
  final KeyType? type;

  /// The character key.
  final String? key;

  /// Required modifiers.
  final Set<ev.Modifier> modifiers;

  /// Creates a [TextFieldShortcut].
  const TextFieldShortcut({
    this.type,
    this.key,
    this.modifiers = const <ev.Modifier>{},
  });

  /// Returns true if this shortcut matches the given [KeyEvent].
  bool matches(KeyEvent event) {
    if (type != null && event.type != type) return false;
    if (key != null && event.key.toLowerCase() != key!.toLowerCase()) {
      return false;
    }
    if (event.modifiers.length != modifiers.length) return false;
    return event.modifiers.containsAll(modifiers);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TextFieldShortcut &&
        other.type == type &&
        other.key == key &&
        _setEquals(other.modifiers, modifiers);
  }

  @override
  int get hashCode => Object.hash(type, key, Object.hashAll(modifiers));

  bool _setEquals<T>(Set<T> a, Set<T> b) {
    if (a.length != b.length) return false;
    return a.containsAll(b);
  }
}

/// Represents the visual cursor selection offset in terminal cells.
class TextSelection {
  /// Base offset.
  final int baseOffset;

  /// Extent offset.
  final int extentOffset;

  /// Line index.
  final int cursorLine;

  /// Column index.
  final int cursorColumn;

  /// Creates a [TextSelection].
  const TextSelection({
    required this.baseOffset,
    required this.extentOffset,
    this.cursorLine = 0,
    this.cursorColumn = 0,
  });

  /// Creates a collapsed [TextSelection] at the given offset.
  const TextSelection.collapsed({
    required int offset,
    int line = 0,
    int column = 0,
  }) : baseOffset = offset,
       extentOffset = offset,
       cursorLine = line,
       cursorColumn = column;

  /// Whether the selection is collapsed.
  bool get isCollapsed => baseOffset == extentOffset;

  /// Normalized inclusive start grapheme offset (`min(baseOffset, extentOffset)`).
  int get start => min(baseOffset, extentOffset);

  /// Normalized exclusive end grapheme offset (`max(baseOffset, extentOffset)`).
  int get end => max(baseOffset, extentOffset);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TextSelection &&
          other.baseOffset == baseOffset &&
          other.extentOffset == extentOffset &&
          other.cursorLine == cursorLine &&
          other.cursorColumn == cursorColumn;

  @override
  int get hashCode =>
      Object.hash(baseOffset, extentOffset, cursorLine, cursorColumn);
}

/// Holds the configuration state of a TextField value.
class TextEditingValue {
  /// The text content.
  final String text;

  /// The current text selection state.
  final TextSelection selection;

  /// Creates a [TextEditingValue].
  const TextEditingValue({
    this.text = '',
    this.selection = const TextSelection.collapsed(offset: 0),
  });

  /// Text split into separate lines.
  List<String> get lines => text.split('\n');

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TextEditingValue &&
          other.text == text &&
          other.selection == selection;

  @override
  int get hashCode => Object.hash(text, selection);
}

/// A controller that notifies listeners when editing value or scroll state changes.
class TextEditingController {
  TextEditingValue _value;
  final List<void Function()> _listeners = [];
  final List<TextEditingValue> _undoStack = [];
  final List<TextEditingValue> _redoStack = [];

  /// Duration within which consecutive single-grapheme typing insertions
  /// coalesce into one undo history entry.
  ///
  /// Defaults to [Duration.zero] (disabled) so every keystroke creates its own
  /// undo step unless a caller opts into burst coalescing.
  final Duration undoCoalesceWindow;

  int _scrollOffset = 0;
  int _horizontalScrollOffset = 0;
  int _viewportHeight = 10;
  bool _manualScroll = false;
  bool _manualHorizontalScroll = false;
  DateTime? _lastBurstEditAt;
  bool _inInsertBurst = false;

  /// Creates a [TextEditingController].
  TextEditingController({String? text, this.undoCoalesceWindow = Duration.zero})
    : _value = TextEditingValue(
        text: text ?? '',
        selection: TextSelection.collapsed(
          offset: (text ?? '').characters.length,
          line: (text ?? '').split('\n').length - 1,
          column: (text ?? '').split('\n').last.characters.length,
        ),
      );

  /// Gets the current editing value.
  TextEditingValue get value => _value;

  /// Sets the editing value, clamping out-of-bounds [TextSelection] fields to
  /// the valid bounds of [newValue].
  ///
  /// For collapsed selections, `(cursorLine, cursorColumn)` and
  /// `(baseOffset, extentOffset)` are reconciled: when `cursorLine` or
  /// `cursorColumn` is non-zero, those coordinates are clamped and used to
  /// derive the grapheme offset; otherwise the offset is clamped and used to
  /// derive `(cursorLine, cursorColumn)`.
  ///
  /// Listeners are notified and manual-scroll locks are cleared only when the
  /// normalized value differs from the current [value].
  set value(TextEditingValue newValue) {
    if (_value == newValue) return;
    final normalized = _normalizeValue(newValue);
    if (_value == normalized) return;
    _value = normalized;
    _manualScroll = false;
    _manualHorizontalScroll = false;
    _notify();
  }

  static TextEditingValue _normalizeValue(TextEditingValue value) {
    final sel = value.selection;
    if (sel.isCollapsed && sel.cursorLine == 0 && sel.cursorColumn == 0) {
      if (sel.baseOffset == 0) return value;
      if (sel.baseOffset < 0) {
        return TextEditingValue(text: value.text);
      }
      final lines = value.lines;
      final clampedOffset = sel.baseOffset.clamp(
        0,
        value.text.characters.length,
      );
      final pos = _lineColumnFromLines(lines, clampedOffset);
      return TextEditingValue(
        text: value.text,
        selection: TextSelection.collapsed(
          offset: clampedOffset,
          line: pos.line,
          column: pos.col,
        ),
      );
    }
    final lines = value.lines;
    final clampedLine = sel.cursorLine.clamp(0, lines.length - 1);
    final clampedCol = sel.cursorColumn.clamp(
      0,
      _lineGraphemeCount(lines, clampedLine),
    );
    final int clampedBase;
    final int clampedExtent;
    if (sel.isCollapsed) {
      clampedBase = _offsetFromLines(lines, clampedLine, clampedCol);
      clampedExtent = clampedBase;
    } else {
      final totalChars = value.text.characters.length;
      clampedBase = sel.baseOffset.clamp(0, totalChars);
      clampedExtent = sel.extentOffset.clamp(0, totalChars);
    }
    if (clampedLine == sel.cursorLine &&
        clampedCol == sel.cursorColumn &&
        clampedBase == sel.baseOffset &&
        clampedExtent == sel.extentOffset) {
      return value;
    }
    return TextEditingValue(
      text: value.text,
      selection: TextSelection(
        baseOffset: clampedBase,
        extentOffset: clampedExtent,
        cursorLine: clampedLine,
        cursorColumn: clampedCol,
      ),
    );
  }

  /// Gets the current vertical scroll offset (0-based top visible line).
  int get scrollOffset => _scrollOffset;

  /// Sets the vertical scroll offset, clamped to `>= 0`.
  ///
  /// Assigning a different offset locks manual scroll until [value] changes so
  /// layout does not snap the viewport back to the cursor.
  set scrollOffset(int newOffset) {
    final clamped = newOffset < 0 ? 0 : newOffset;
    if (_scrollOffset != clamped) {
      _manualScroll = true;
      _scrollOffset = clamped;
      _notify();
    }
  }

  /// Gets the current horizontal scroll offset (0-based leftmost visible column).
  int get horizontalScrollOffset => _horizontalScrollOffset;

  /// Sets the horizontal scroll offset, clamped to `>= 0`.
  ///
  /// Assigning a different offset locks manual horizontal scroll until [value]
  /// changes so layout does not snap the viewport back to the cursor.
  set horizontalScrollOffset(int newOffset) {
    final clamped = newOffset < 0 ? 0 : newOffset;
    if (_horizontalScrollOffset != clamped) {
      _manualHorizontalScroll = true;
      _horizontalScrollOffset = clamped;
      _notify();
    }
  }

  /// Copies scroll offsets, manual-scroll flags, and laid-out viewport height
  /// from [other] without forcing manual-scroll lock or notifying listeners.
  void syncScrollFrom(TextEditingController other) {
    _scrollOffset = other._scrollOffset;
    _horizontalScrollOffset = other._horizontalScrollOffset;
    _manualScroll = other._manualScroll;
    _manualHorizontalScroll = other._manualHorizontalScroll;
    _viewportHeight = other._viewportHeight;
  }

  void _setAutoScrollOffset(int newOffset, {bool notify = false}) {
    final clamped = newOffset < 0 ? 0 : newOffset;
    if (_scrollOffset != clamped) {
      _scrollOffset = clamped;
      if (notify) _notify();
    }
  }

  void _clampScrollOffset(int maxScroll, {bool notify = false}) {
    final upper = maxScroll < 0 ? 0 : maxScroll;
    if (_scrollOffset > upper) {
      _scrollOffset = upper;
      if (notify) _notify();
    }
  }

  void _setAutoHorizontalScrollOffset(int newOffset, {bool notify = false}) {
    final clamped = newOffset < 0 ? 0 : newOffset;
    if (_horizontalScrollOffset != clamped) {
      _horizontalScrollOffset = clamped;
      if (notify) _notify();
    }
  }

  /// Gets the current text string.
  String get text => _value.text;

  /// Sets the current text string.
  set text(String newText) {
    breakUndoBurst();
    final lines = newText.split('\n');
    value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        offset: newText.characters.length,
        line: lines.length - 1,
        column: lines.last.characters.length,
      ),
    );
  }

  /// Adds a listener.
  void addListener(void Function() listener) => _listeners.add(listener);

  /// Removes a listener.
  void removeListener(void Function() listener) => _listeners.remove(listener);
  void _notify() {
    for (final listener in List<void Function()>.from(_listeners)) {
      listener();
    }
  }

  /// Ends any active undo-coalescing typing burst so the next edit creates a
  /// distinct undo entry.
  void breakUndoBurst() {
    _inInsertBurst = false;
    _lastBurstEditAt = null;
  }

  /// Pushes current state to undo history.
  ///
  /// When [coalesce] is `true`, consecutive single-character typing edits
  /// occurring within [undoCoalesceWindow] share one undo entry until broken by
  /// a pause, newline, paste, deletion, cursor move, or an explicit
  /// `saveStateToHistory()` call.
  void saveStateToHistory({bool coalesce = false}) {
    final allowCoalesce = coalesce && undoCoalesceWindow > Duration.zero;
    final now = clock.now();
    final elapsed = _lastBurstEditAt == null
        ? null
        : now.difference(_lastBurstEditAt!);
    if (allowCoalesce &&
        _inInsertBurst &&
        elapsed != null &&
        elapsed >= Duration.zero &&
        elapsed <= undoCoalesceWindow &&
        _undoStack.isNotEmpty) {
      _lastBurstEditAt = now;
      _redoStack.clear();
      return;
    }
    _undoStack.add(_value);
    if (_undoStack.length > 100) _undoStack.removeAt(0);
    _redoStack.clear();
    _inInsertBurst = allowCoalesce;
    _lastBurstEditAt = allowCoalesce ? now : null;
  }

  /// Currently selected text slice, or an empty string when collapsed.
  String get selectedText {
    final sel = _value.selection;
    if (sel.isCollapsed) return '';
    final chars = _value.text.characters;
    final start = sel.start.clamp(0, chars.length);
    final end = sel.end.clamp(start, chars.length);
    return chars.getRange(start, end).string;
  }

  /// Deletes the active non-collapsed selection as one undoable edit, returning
  /// `true` when text was removed.
  bool deleteSelection() {
    if (_value.selection.isCollapsed) return false;
    saveStateToHistory();
    _replaceSelectionRange('');
    return true;
  }

  /// Inserts [inserted] at the current cursor position (or replaces any active
  /// selection), normalizing `\r\n` and `\r` line endings.
  ///
  /// When [multiline] is `false`, line breaks in [inserted] are stripped.
  /// Always starts a dedicated undo step so multi-character pastes undo cleanly.
  void insertText(String inserted, {bool multiline = true}) {
    if (inserted.isEmpty) return;
    final normalized = inserted.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final effective = multiline ? normalized : normalized.replaceAll('\n', '');
    if (effective.isEmpty) return;

    saveStateToHistory();
    _replaceSelectionRange(effective);
  }

  void _replaceSelectionRange(String replacement) {
    final chars = _value.text.characters;
    final sel = _value.selection;
    final int start;
    final int end;
    if (sel.isCollapsed) {
      final lines = _value.lines;
      final lineIdx = sel.cursorLine.clamp(0, lines.length - 1);
      final colIdx = sel.cursorColumn.clamp(
        0,
        _lineGraphemeCount(lines, lineIdx),
      );
      start = _offsetFromLines(lines, lineIdx, colIdx);
      end = start;
    } else {
      start = sel.start.clamp(0, chars.length);
      end = sel.end.clamp(start, chars.length);
    }
    final prefix = chars.take(start).string;
    final suffix = chars.skip(end).string;
    final mergedPrefix = '$prefix$replacement';
    final nextText = '$mergedPrefix$suffix';
    final nextOffset = min(
      mergedPrefix.characters.length,
      nextText.characters.length,
    );
    final pos = _lineColumnFromOffset(nextText, nextOffset);
    value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(
        offset: nextOffset,
        line: pos.line,
        column: pos.col,
      ),
    );
  }

  static String _lineContent(List<String> lines, int index) {
    final line = lines[index];
    if (index < lines.length - 1 && line.endsWith('\r')) {
      return line.substring(0, line.length - 1);
    }
    return line;
  }

  static int _lineGraphemeCount(List<String> lines, int index) =>
      _lineContent(lines, index).characters.length;

  static void _setLineContent(List<String> lines, int index, String content) {
    final hasCr = index < lines.length - 1 && lines[index].endsWith('\r');
    lines[index] = hasCr ? '$content\r' : content;
  }

  static int _offsetFromLines(List<String> lines, int line, int column) {
    var offset = 0;
    for (var i = 0; i < line; i++) {
      offset += _lineGraphemeCount(lines, i) + 1;
    }
    return offset + column.clamp(0, _lineGraphemeCount(lines, line));
  }

  static ({int line, int col}) _lineColumnFromOffset(String text, int offset) =>
      _lineColumnFromLines(text.split('\n'), offset);

  static ({int line, int col}) _lineColumnFromLines(
    List<String> lines,
    int offset,
  ) {
    var remaining = offset;
    for (var i = 0; i < lines.length - 1; i++) {
      final len = _lineGraphemeCount(lines, i);
      if (remaining <= len) {
        return (line: i, col: remaining.clamp(0, len));
      }
      remaining -= len + 1;
    }
    final lastIndex = lines.length - 1;
    return (
      line: lastIndex,
      col: remaining.clamp(0, _lineGraphemeCount(lines, lastIndex)),
    );
  }

  /// Undoes the last change.
  void undo() {
    breakUndoBurst();
    if (_undoStack.isNotEmpty) {
      _redoStack.add(_value);
      value = _undoStack.removeLast();
    }
  }

  /// Redoes the last undone change.
  void redo() {
    breakUndoBurst();
    if (_redoStack.isNotEmpty) {
      _undoStack.add(_value);
      value = _redoStack.removeLast();
    }
  }

  /// Clears the text.
  void clear() {
    breakUndoBurst();
    value = const TextEditingValue();
  }

  /// Clears the undo and redo history stacks without modifying [value].
  void clearHistory() {
    breakUndoBurst();
    _undoStack.clear();
    _redoStack.clear();
  }
}

/// An interactive single-line or multi-line text input field.
///
/// It coordinates keyboard inputs to mutate text values, maintains cursor state
/// and scroll offsets, and supports undo/redo history.
///
/// ### Keyboard Hotkey Reference Table
///
/// | Keyboard Shortcut | Action | Description |
/// | :--- | :--- | :--- |
/// | `Ctrl + W` / `Alt + W` / `Alt + Backspace` | `deleteWordLeft` | Delete the word behind the cursor. |
/// | `Ctrl + D` / `Ctrl + Del` | `deleteWordRight`| Delete the word in front of the cursor. |
/// | `Ctrl + Z` / `Alt + Z` | `undo` | Revert the last text mutation. |
/// | `Ctrl + Shift + Z` / `Ctrl + Y` / `Alt + Y` | `redo` | Reapply a previously reverted mutation. |
/// | `Ctrl + Left` | `moveWordLeft` | Move cursor one word backward. |
/// | `Ctrl + Right` | `moveWordRight` | Move cursor one word forward. |
/// | `Home` / `Ctrl + Shift + Left` | `moveToLineStart`| Move cursor to the beginning of the line. |
/// | `End` / `Ctrl + Shift + Right` | `moveToLineEnd` | Move cursor to the end of the line. |
/// | `PageUp` / `PageDown` | `pageUp` / `pageDown` | Move cursor by one viewport page in multiline mode. |
/// | `Shift + Arrows` / `Shift + Home/End/PageUp/PageDown` | `select*` | Extend or shrink the active selection range. |
/// | `Ctrl + A` | `selectAll` | Select the entire text buffer. |
/// | `Escape` | collapse selection | Collapse an active selection at the cursor. |
///
/// ### Example Usage
///
/// ```dart
/// final controller = TextEditingController(text: 'Edit me');
/// TextField(
///   controller: controller,
///   multiline: false,
///   placeholder: 'Type here...',
///   focused: true,
/// );
/// ```
///
/// ### Properties and Settings
///
/// | Property | Type | Description |
/// | :--- | :--- | :--- |
/// | `controller` | [TextEditingController] | Holds the text value, selection, and scroll state. |
/// | `multiline` | [bool] | Enable multi-line input and wraps lines. |
/// | `style` | [Style] | Formatting attributes for the input text. |
/// | `cursorStyle` | [Style] | Highlighting style for the cursor cell. |
/// | `selectionStyle` | [Style] | Highlighting style applied to selected ranges. |
/// | `placeholder` | [String] | Ghost hint text displayed when field is empty. |
/// | `placeholderStyle`| [Style] | Style of the placeholder hint text. |
/// | `obscureText` | [bool] | Masks text characters for passwords/secrets. |
/// | `obscuringCharacter` | [String] | Single grapheme character used for masking. |
/// | `focused` | [bool] | Determines if cursor is drawn and keys are processed. |
/// | `customShortcuts` | [Map]? | Custom key mappings for input actions. |
/// | `spanBuilder` | [TextFieldSpanBuilder]? | Optional styled [TextSpan] builder (e.g. syntax highlighting). |
/// | `tabSize` | [int]? | Optional spaces inserted on unmodified `Tab`. |
class TextField extends StatefulWidget implements Focusable {
  /// The text editing controller.
  final TextEditingController controller;

  /// Whether the field supports multiple lines.
  final bool multiline;

  /// Whether to obscure text input (e.g. for passwords).
  final bool obscureText;

  /// Single grapheme cluster character used to obscure text.
  final String obscuringCharacter;

  /// Formatting attributes for the input text.
  Style style;

  /// Highlighting style for the cursor cell.
  Style cursorStyle;

  /// Highlighting style applied to selected text ranges.
  Style selectionStyle;

  /// Style of the placeholder hint text.
  Style placeholderStyle;

  /// Ghost hint text displayed when field is empty.
  final String placeholder;

  /// Determines if cursor is drawn and keys are processed.
  @override
  bool focused;

  /// Custom key mappings for input actions.
  final Map<TextFieldShortcut, TextFieldAction>? customShortcuts;

  /// Optional custom FocusNode to manage this text field's focus.
  final FocusNode? focusNode;

  /// Optional callback executed when focus status transitions.
  final void Function(bool hasFocus)? onFocusChange;

  /// Optional fallback callback invoked when [handleKeyEvent] does not consume a key.
  final bool Function(KeyEvent event)? onKeyEvent;

  /// Optional builder producing a styled [TextSpan] tree (reusing [RichText]'s
  /// `StyledChar` colors, modifiers, `UnderlineStyle.curly`, and SGR 58
  /// `Style.underlineColor`) for rendering non-obscured text.
  final TextFieldSpanBuilder? spanBuilder;

  /// Optional number of spaces inserted when `Tab` (without modifiers) is pressed.
  ///
  /// Defaults to `null`, preserving standard `Tab` focus traversal.
  final int? tabSize;

  int get _viewportHeight => controller._viewportHeight;
  set _viewportHeight(int value) => controller._viewportHeight = value;

  /// Vertical scroll offset, persisted on [controller].
  int get scrollOffset => controller.scrollOffset;
  set scrollOffset(int value) => controller.scrollOffset = value;

  /// Horizontal scroll offset, persisted on [controller].
  int get horizontalScrollOffset => controller.horizontalScrollOffset;
  set horizontalScrollOffset(int value) =>
      controller.horizontalScrollOffset = value;

  /// Creates a [TextField].
  ///
  /// When [cursorPosition] is provided and [controller] is omitted, the initial
  /// collapsed cursor is placed at that absolute grapheme offset (clamped to
  /// the text bounds and reconciled to `(cursorLine, cursorColumn)`). The
  /// [cursorPosition] getter returns [cursorColumn] on the current line.
  TextField({
    super.key,
    String initialText = '',
    String? value,
    int? cursorPosition,
    TextEditingController? controller,
    this.multiline = false,
    this.obscureText = false,
    this.obscuringCharacter = '*',
    this.style = Style.empty,
    this.cursorStyle = const Style(modifiers: Modifier.underline),
    this.selectionStyle = const Style(modifiers: Modifier.reverse),
    this.placeholder = '',
    this.placeholderStyle = const Style(foreground: Color(128, 128, 128)),
    this.focused = true,
    this.customShortcuts,
    this.focusNode,
    this.onFocusChange,
    this.onKeyEvent,
    this.spanBuilder,
    this.tabSize,
  }) : controller =
           controller ?? TextEditingController(text: value ?? initialText) {
    if (tabSize != null && tabSize! <= 0) {
      throw ArgumentError.value(tabSize, 'tabSize', 'Must be positive.');
    }
    if (obscureText && multiline) {
      throw ArgumentError(
        'obscureText cannot be enabled on a multiline TextField.',
      );
    }
    _validateObscuredText(this.controller.text);
    if (obscuringCharacter.characters.length != 1) {
      throw ArgumentError(
        'obscuringCharacter must be a single grapheme cluster.',
      );
    }
    if (obscuringCharacter.contains('\n') ||
        obscuringCharacter.contains('\r')) {
      throw ArgumentError(
        'obscuringCharacter cannot be a newline or carriage return.',
      );
    }
    if (graphemeWidth(obscuringCharacter) != 1) {
      throw ArgumentError(
        'obscuringCharacter must have a terminal column display width of exactly 1.',
      );
    }
    if (cursorPosition != null && controller == null) {
      final text = value ?? initialText;
      this.controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: cursorPosition),
      );
    }
  }

  /// The default key bindings mapping shortcuts to actions.
  static final Map<TextFieldShortcut, TextFieldAction> defaultShortcuts = {
    // Navigation
    const TextFieldShortcut(type: KeyType.left): TextFieldAction.moveLeft,
    const TextFieldShortcut(type: KeyType.right): TextFieldAction.moveRight,
    const TextFieldShortcut(type: KeyType.up): TextFieldAction.moveUp,
    const TextFieldShortcut(type: KeyType.down): TextFieldAction.moveDown,
    const TextFieldShortcut(type: KeyType.pageUp): TextFieldAction.pageUp,
    const TextFieldShortcut(type: KeyType.pageDown): TextFieldAction.pageDown,
    const TextFieldShortcut(
      type: KeyType.left,
      modifiers: {ev.Modifier.control},
    ): TextFieldAction.moveWordLeft,
    const TextFieldShortcut(
      type: KeyType.right,
      modifiers: {ev.Modifier.control},
    ): TextFieldAction.moveWordRight,
    const TextFieldShortcut(
      type: KeyType.left,
      modifiers: {ev.Modifier.control, ev.Modifier.shift},
    ): TextFieldAction.moveToLineStart,
    const TextFieldShortcut(
      type: KeyType.right,
      modifiers: {ev.Modifier.control, ev.Modifier.shift},
    ): TextFieldAction.moveToLineEnd,
    const TextFieldShortcut(type: KeyType.home):
        TextFieldAction.moveToLineStart,
    const TextFieldShortcut(type: KeyType.end): TextFieldAction.moveToLineEnd,

    // Selection
    const TextFieldShortcut(type: KeyType.left, modifiers: {ev.Modifier.shift}):
        TextFieldAction.selectLeft,
    const TextFieldShortcut(
      type: KeyType.right,
      modifiers: {ev.Modifier.shift},
    ): TextFieldAction.selectRight,
    const TextFieldShortcut(type: KeyType.up, modifiers: {ev.Modifier.shift}):
        TextFieldAction.selectUp,
    const TextFieldShortcut(type: KeyType.down, modifiers: {ev.Modifier.shift}):
        TextFieldAction.selectDown,
    const TextFieldShortcut(
      type: KeyType.pageUp,
      modifiers: {ev.Modifier.shift},
    ): TextFieldAction.selectPageUp,
    const TextFieldShortcut(
      type: KeyType.pageDown,
      modifiers: {ev.Modifier.shift},
    ): TextFieldAction.selectPageDown,
    const TextFieldShortcut(type: KeyType.home, modifiers: {ev.Modifier.shift}):
        TextFieldAction.selectToLineStart,
    const TextFieldShortcut(type: KeyType.end, modifiers: {ev.Modifier.shift}):
        TextFieldAction.selectToLineEnd,
    const TextFieldShortcut(
      type: KeyType.character,
      key: 'a',
      modifiers: {ev.Modifier.control},
    ): TextFieldAction.selectAll,

    // Deletion
    const TextFieldShortcut(type: KeyType.backspace):
        TextFieldAction.deleteLeft,
    const TextFieldShortcut(type: KeyType.delete): TextFieldAction.deleteRight,
    const TextFieldShortcut(
      type: KeyType.character,
      key: 'w',
      modifiers: {ev.Modifier.control},
    ): TextFieldAction.deleteWordLeft,
    const TextFieldShortcut(
      type: KeyType.character,
      key: 'w',
      modifiers: {ev.Modifier.alt},
    ): TextFieldAction.deleteWordLeft,
    const TextFieldShortcut(
      type: KeyType.backspace,
      modifiers: {ev.Modifier.alt},
    ): TextFieldAction.deleteWordLeft,
    const TextFieldShortcut(
      type: KeyType.character,
      key: 'd',
      modifiers: {ev.Modifier.control},
    ): TextFieldAction.deleteWordRight,
    const TextFieldShortcut(
      type: KeyType.delete,
      modifiers: {ev.Modifier.control},
    ): TextFieldAction.deleteWordRight,
    const TextFieldShortcut(
      type: KeyType.backspace,
      modifiers: {ev.Modifier.control},
    ): TextFieldAction.deleteToLineStart,
    const TextFieldShortcut(
      type: KeyType.character,
      key: 'k',
      modifiers: {ev.Modifier.control},
    ): TextFieldAction.deleteToLineEnd,

    // Undo / Redo
    const TextFieldShortcut(
      type: KeyType.character,
      key: 'z',
      modifiers: {ev.Modifier.control},
    ): TextFieldAction.undo,
    const TextFieldShortcut(
      type: KeyType.character,
      key: 'z',
      modifiers: {ev.Modifier.alt},
    ): TextFieldAction.undo,
    const TextFieldShortcut(
      type: KeyType.character,
      key: 'z',
      modifiers: {ev.Modifier.control, ev.Modifier.shift},
    ): TextFieldAction.redo,
    const TextFieldShortcut(
      type: KeyType.character,
      key: 'y',
      modifiers: {ev.Modifier.control},
    ): TextFieldAction.redo,
    const TextFieldShortcut(
      type: KeyType.character,
      key: 'y',
      modifiers: {ev.Modifier.alt},
    ): TextFieldAction.redo,
  };

  /// Gets the complete value of the text field.
  String get value => controller.text;

  /// Sets the complete value of the text field.
  set value(String text) {
    _validateObscuredText(text);
    controller.text = text;
  }

  void _validateObscuredText(String text) {
    if (obscureText && (text.contains('\n') || text.contains('\r'))) {
      throw ArgumentError(
        'obscureText TextField cannot contain newline or carriage return characters.',
      );
    }
  }

  /// Gets the cursor column.
  int get cursorPosition => cursorColumn;

  /// Sets the cursor column.
  set cursorPosition(int val) => cursorColumn = val;

  /// Gets the cursor column.
  int get cursorColumn => controller.value.selection.cursorColumn;

  /// Sets the cursor column.
  set cursorColumn(int val) {
    final text = controller.value.text;
    final lines = controller.value.lines;
    final currentLine = cursorLine.clamp(0, lines.length - 1);
    final clampedCol = val.clamp(
      0,
      TextEditingController._lineGraphemeCount(lines, currentLine),
    );
    final nextOffset = _getOffsetFromLineColumn(text, currentLine, clampedCol);
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: nextOffset,
        extentOffset: nextOffset,
        cursorLine: currentLine,
        cursorColumn: clampedCol,
      ),
    );
  }

  /// Gets the cursor line.
  int get cursorLine => controller.value.selection.cursorLine;

  /// Sets the cursor line.
  set cursorLine(int val) {
    final text = controller.value.text;
    final lines = controller.value.lines;
    final nextLine = val.clamp(0, lines.length - 1);
    final clampedCol = cursorColumn.clamp(
      0,
      TextEditingController._lineGraphemeCount(lines, nextLine),
    );
    final nextOffset = _getOffsetFromLineColumn(text, nextLine, clampedCol);
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: nextOffset,
        extentOffset: nextOffset,
        cursorLine: nextLine,
        cursorColumn: clampedCol,
      ),
    );
  }

  int _findWordBoundaryBackward(String line, int colIdx) {
    if (obscureText) return 0;
    final charsList = line.characters.toList();
    int i = colIdx - 1;
    while (i >= 0 && charsList[i] == ' ') {
      i--;
    }
    while (i >= 0 && charsList[i] != ' ') {
      i--;
    }
    return i + 1;
  }

  int _findWordBoundaryForward(String line, int colIdx) {
    if (obscureText) return line.characters.length;
    final charsList = line.characters.toList();
    int i = colIdx;
    while (i < charsList.length && charsList[i] == ' ') {
      i++;
    }
    while (i < charsList.length && charsList[i] != ' ') {
      i++;
    }
    return i;
  }

  int _getOffsetFromLineColumn(String text, int line, int column) {
    final lines = text.split('\n');
    if (line < 0) return 0;
    if (line >= lines.length) return text.characters.length;
    return TextEditingController._offsetFromLines(lines, line, column);
  }

  TextFieldAction? _matchShortcutAction(KeyEvent event) {
    final shortcuts = customShortcuts ?? defaultShortcuts;
    for (final entry in shortcuts.entries) {
      if (entry.key.matches(event)) return entry.value;
    }
    return null;
  }

  bool _canExecuteVerticalMove(TextFieldAction action) => switch (action) {
    TextFieldAction.moveUp =>
      multiline && (cursorLine > 0 || !controller.value.selection.isCollapsed),
    TextFieldAction.moveDown =>
      multiline &&
          (cursorLine < controller.value.lines.length - 1 ||
              !controller.value.selection.isCollapsed),
    TextFieldAction.selectUp ||
    TextFieldAction.selectDown ||
    TextFieldAction.pageUp ||
    TextFieldAction.pageDown ||
    TextFieldAction.selectPageUp ||
    TextFieldAction.selectPageDown => multiline,
    _ => true,
  };

  void _insertNewline() {
    controller.insertText('\n', multiline: true);
  }

  void _insertCharacterKey(String key) {
    if (key.contains('\n') || key.contains('\r') || key.characters.length > 1) {
      controller.insertText(key, multiline: multiline);
      return;
    }
    if (key.isEmpty) return;

    if (!controller.value.selection.isCollapsed) {
      controller.insertText(key, multiline: multiline);
      return;
    }

    controller.saveStateToHistory(coalesce: true);
    if (key.trim().isEmpty) {
      controller.breakUndoBurst();
    }
    final lines = controller.value.lines;
    final lineIdx = cursorLine.clamp(0, lines.length - 1);
    final content = TextEditingController._lineContent(lines, lineIdx);
    final current = content.characters;
    final colIdx = cursorColumn.clamp(0, current.length);
    final prefix = current.take(colIdx).string;
    final mergedPrefix = '$prefix$key';
    final nextContent = '$mergedPrefix${current.skip(colIdx).string}';
    TextEditingController._setLineContent(lines, lineIdx, nextContent);

    final nextCol = min(
      mergedPrefix.characters.length,
      nextContent.characters.length,
    );
    final nextText = lines.join('\n');
    final nextOffset = _getOffsetFromLineColumn(nextText, lineIdx, nextCol);

    controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection(
        baseOffset: nextOffset,
        extentOffset: nextOffset,
        cursorLine: lineIdx,
        cursorColumn: nextCol,
      ),
    );
  }

  /// Handles key events to update the text area value and cursor position.
  bool handleKeyEvent(KeyEvent event) {
    if (event.type == KeyType.escape &&
        event.modifiers.isEmpty &&
        !controller.value.selection.isCollapsed) {
      _collapseSelectionAtCursor();
      return true;
    }

    if (event.type == KeyType.tab) {
      final spaces = tabSize;
      if (spaces == null || event.modifiers.isNotEmpty) return false;
      controller.insertText(' ' * spaces, multiline: multiline);
      return true;
    }

    if (_matchShortcutAction(event) case final action?) {
      if (!_canExecuteVerticalMove(action)) return false;
      _executeAction(action);
      return true;
    }

    if (event.type == KeyType.enter) {
      if (!multiline) return false;
      _insertNewline();
      return true;
    }

    final hasControlOrAltOrMeta =
        event.modifiers.contains(ev.Modifier.control) ||
        event.modifiers.contains(ev.Modifier.alt) ||
        event.modifiers.contains(ev.Modifier.meta);
    if (event.type != KeyType.character || hasControlOrAltOrMeta) {
      return false;
    }

    _insertCharacterKey(event.key);
    return true;
  }

  void _collapseSelectionAtCursor() {
    final text = controller.value.text;
    final sel = controller.value.selection;
    final maxOffset = text.characters.length;
    final safeOffset = sel.extentOffset.clamp(0, maxOffset);
    final pos = TextEditingController._lineColumnFromOffset(text, safeOffset);
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: safeOffset,
        line: pos.line,
        column: pos.col,
      ),
    );
  }

  void _executeAction(TextFieldAction action) {
    if (action == TextFieldAction.undo) {
      controller.undo();
      return;
    }
    if (action == TextFieldAction.redo) {
      controller.redo();
      return;
    }
    if (action == TextFieldAction.selectAll) {
      _selectAll();
      return;
    }

    final sel = controller.value.selection;
    final lines = controller.value.lines;
    final safeLine = cursorLine.clamp(0, lines.length - 1);
    final safeCol = cursorColumn.clamp(
      0,
      TextEditingController._lineGraphemeCount(lines, safeLine),
    );
    if (_selectionMoveTarget(action) case final moveAction?) {
      final pos = _executeNavigationAction(
        moveAction,
        lines,
        safeLine,
        safeCol,
      );
      final text = controller.value.text;
      final maxOffset = text.characters.length;
      final nextOffset = _getOffsetFromLineColumn(text, pos.line, pos.col);
      controller.value = TextEditingValue(
        text: text,
        selection: TextSelection(
          baseOffset: sel.baseOffset.clamp(0, maxOffset),
          extentOffset: nextOffset,
          cursorLine: pos.line,
          cursorColumn: pos.col,
        ),
      );
      return;
    }

    if (!sel.isCollapsed && _collapsesSelectionDirectly(action)) {
      final text = controller.value.text;
      final maxOffset = text.characters.length;
      final targetOffset =
          (action == TextFieldAction.moveLeft ? sel.start : sel.end).clamp(
            0,
            maxOffset,
          );
      final pos = TextEditingController._lineColumnFromOffset(
        text,
        targetOffset,
      );
      controller.breakUndoBurst();
      controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(
          offset: targetOffset,
          line: pos.line,
          column: pos.col,
        ),
      );
      return;
    }

    if (!sel.isCollapsed && _deletesSelectionBlock(action)) {
      controller.deleteSelection();
      return;
    }

    final pos = _isNavigationAction(action)
        ? _executeNavigationAction(action, lines, safeLine, safeCol)
        : _executeDeletionAction(action, lines, safeLine, safeCol);

    final nextText = lines.join('\n');
    final nextOffset = _getOffsetFromLineColumn(nextText, pos.line, pos.col);
    controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection(
        baseOffset: nextOffset,
        extentOffset: nextOffset,
        cursorLine: pos.line,
        cursorColumn: pos.col,
      ),
    );
  }

  void _selectAll() {
    controller.breakUndoBurst();
    final text = controller.value.text;
    final lines = controller.value.lines;
    final total = text.characters.length;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: total,
        cursorLine: lines.length - 1,
        cursorColumn: TextEditingController._lineGraphemeCount(
          lines,
          lines.length - 1,
        ),
      ),
    );
  }

  static bool _collapsesSelectionDirectly(TextFieldAction action) =>
      action == TextFieldAction.moveLeft || action == TextFieldAction.moveRight;

  static bool _deletesSelectionBlock(TextFieldAction action) =>
      switch (action) {
        TextFieldAction.deleteLeft ||
        TextFieldAction.deleteRight ||
        TextFieldAction.deleteWordLeft ||
        TextFieldAction.deleteWordRight ||
        TextFieldAction.deleteToLineStart ||
        TextFieldAction.deleteToLineEnd => true,
        _ => false,
      };

  static TextFieldAction? _selectionMoveTarget(TextFieldAction action) =>
      switch (action) {
        TextFieldAction.selectLeft => TextFieldAction.moveLeft,
        TextFieldAction.selectRight => TextFieldAction.moveRight,
        TextFieldAction.selectUp => TextFieldAction.moveUp,
        TextFieldAction.selectDown => TextFieldAction.moveDown,
        TextFieldAction.selectPageUp => TextFieldAction.pageUp,
        TextFieldAction.selectPageDown => TextFieldAction.pageDown,
        TextFieldAction.selectWordLeft => TextFieldAction.moveWordLeft,
        TextFieldAction.selectWordRight => TextFieldAction.moveWordRight,
        TextFieldAction.selectToLineStart => TextFieldAction.moveToLineStart,
        TextFieldAction.selectToLineEnd => TextFieldAction.moveToLineEnd,
        _ => null,
      };

  static bool _isNavigationAction(TextFieldAction action) => switch (action) {
    TextFieldAction.moveLeft ||
    TextFieldAction.moveRight ||
    TextFieldAction.moveUp ||
    TextFieldAction.moveDown ||
    TextFieldAction.pageUp ||
    TextFieldAction.pageDown ||
    TextFieldAction.moveWordLeft ||
    TextFieldAction.moveWordRight ||
    TextFieldAction.moveToLineStart ||
    TextFieldAction.moveToLineEnd => true,
    _ => false,
  };

  ({int line, int col}) _executeNavigationAction(
    TextFieldAction action,
    List<String> lines,
    int lineIdx,
    int colIdx,
  ) {
    controller.breakUndoBurst();
    return switch (action) {
      TextFieldAction.moveLeft => _moveHorizontal(lines, lineIdx, colIdx, -1),
      TextFieldAction.moveRight => _moveHorizontal(lines, lineIdx, colIdx, 1),
      TextFieldAction.moveUp => _moveVertical(lines, lineIdx, colIdx, -1),
      TextFieldAction.moveDown => _moveVertical(lines, lineIdx, colIdx, 1),
      TextFieldAction.pageUp => _moveByPage(lines, lineIdx, colIdx, -1),
      TextFieldAction.pageDown => _moveByPage(lines, lineIdx, colIdx, 1),
      TextFieldAction.moveWordLeft => _moveWordLeft(lines, lineIdx, colIdx),
      TextFieldAction.moveWordRight => _moveWordRight(lines, lineIdx, colIdx),
      TextFieldAction.moveToLineStart => (line: lineIdx, col: 0),
      TextFieldAction.moveToLineEnd => (
        line: lineIdx,
        col: TextEditingController._lineGraphemeCount(lines, lineIdx),
      ),
      _ => (line: lineIdx, col: colIdx),
    };
  }

  ({int line, int col}) _moveHorizontal(
    List<String> lines,
    int lineIdx,
    int colIdx,
    int delta,
  ) {
    if (delta < 0) {
      if (colIdx > 0) return (line: lineIdx, col: colIdx - 1);
      if (lineIdx > 0 && multiline) {
        return (
          line: lineIdx - 1,
          col: TextEditingController._lineGraphemeCount(lines, lineIdx - 1),
        );
      }
      return (line: lineIdx, col: colIdx);
    }
    if (colIdx < TextEditingController._lineGraphemeCount(lines, lineIdx)) {
      return (line: lineIdx, col: colIdx + 1);
    }
    if (lineIdx < lines.length - 1 && multiline) {
      return (line: lineIdx + 1, col: 0);
    }
    return (line: lineIdx, col: colIdx);
  }

  ({int line, int col}) _moveVertical(
    List<String> lines,
    int lineIdx,
    int colIdx,
    int delta,
  ) {
    if (!multiline) return (line: lineIdx, col: colIdx);
    final nextLine = (lineIdx + delta).clamp(0, lines.length - 1);
    final nextCol = min(
      colIdx,
      TextEditingController._lineGraphemeCount(lines, nextLine),
    );
    return (line: nextLine, col: nextCol);
  }

  ({int line, int col}) _moveByPage(
    List<String> lines,
    int lineIdx,
    int colIdx,
    int direction,
  ) {
    final step = max(1, _viewportHeight > 1 ? _viewportHeight - 1 : 1);
    final nextLine = (lineIdx + direction * step).clamp(0, lines.length - 1);
    final nextCol = min(
      colIdx,
      TextEditingController._lineGraphemeCount(lines, nextLine),
    );
    if (nextLine == lineIdx && nextCol == colIdx) {
      final viewport = max<int>(1, _viewportHeight);
      final maxScroll = max<int>(0, lines.length - viewport);
      controller._setAutoScrollOffset(
        min<int>(maxScroll, max<int>(0, scrollOffset + direction * step)),
        notify: true,
      );
    }
    return (line: nextLine, col: nextCol);
  }

  ({int line, int col}) _moveWordLeft(
    List<String> lines,
    int lineIdx,
    int colIdx,
  ) {
    if (colIdx > 0) {
      return (
        line: lineIdx,
        col: _findWordBoundaryBackward(
          TextEditingController._lineContent(lines, lineIdx),
          colIdx,
        ),
      );
    }
    if (lineIdx > 0 && multiline) {
      return (
        line: lineIdx - 1,
        col: TextEditingController._lineGraphemeCount(lines, lineIdx - 1),
      );
    }
    return (line: lineIdx, col: colIdx);
  }

  ({int line, int col}) _moveWordRight(
    List<String> lines,
    int lineIdx,
    int colIdx,
  ) {
    final content = TextEditingController._lineContent(lines, lineIdx);
    if (colIdx < content.characters.length) {
      return (line: lineIdx, col: _findWordBoundaryForward(content, colIdx));
    }
    if (lineIdx < lines.length - 1 && multiline) {
      return (line: lineIdx + 1, col: 0);
    }
    return (line: lineIdx, col: colIdx);
  }

  ({int line, int col}) _executeDeletionAction(
    TextFieldAction action,
    List<String> lines,
    int lineIdx,
    int colIdx,
  ) => switch (action) {
    TextFieldAction.deleteLeft => _deleteLeft(lines, lineIdx, colIdx),
    TextFieldAction.deleteRight => _deleteRight(lines, lineIdx, colIdx),
    TextFieldAction.deleteWordLeft => _deleteWordLeft(lines, lineIdx, colIdx),
    TextFieldAction.deleteWordRight => _deleteWordRight(lines, lineIdx, colIdx),
    TextFieldAction.deleteToLineStart => _deleteToLineStart(
      lines,
      lineIdx,
      colIdx,
    ),
    TextFieldAction.deleteToLineEnd => _deleteToLineEnd(lines, lineIdx, colIdx),
    _ => (line: lineIdx, col: colIdx),
  };

  ({int line, int col}) _deleteLeft(
    List<String> lines,
    int lineIdx,
    int colIdx,
  ) {
    final chars = TextEditingController._lineContent(lines, lineIdx).characters;
    if (colIdx > 0) {
      controller.saveStateToHistory();
      TextEditingController._setLineContent(
        lines,
        lineIdx,
        '${chars.take(colIdx - 1).string}${chars.skip(colIdx).string}',
      );
      return (line: lineIdx, col: colIdx - 1);
    }
    if (lineIdx > 0 && multiline) {
      return _mergeWithPreviousLine(lines, lineIdx);
    }
    return (line: lineIdx, col: colIdx);
  }

  ({int line, int col}) _deleteRight(
    List<String> lines,
    int lineIdx,
    int colIdx,
  ) {
    final chars = TextEditingController._lineContent(lines, lineIdx).characters;
    if (colIdx < chars.length) {
      controller.saveStateToHistory();
      TextEditingController._setLineContent(
        lines,
        lineIdx,
        '${chars.take(colIdx).string}${chars.skip(colIdx + 1).string}',
      );
    } else if (lineIdx < lines.length - 1 && multiline) {
      _mergeWithNextLine(lines, lineIdx);
    }
    return (line: lineIdx, col: colIdx);
  }

  ({int line, int col}) _deleteWordLeft(
    List<String> lines,
    int lineIdx,
    int colIdx,
  ) {
    final content = TextEditingController._lineContent(lines, lineIdx);
    final chars = content.characters;
    if (colIdx > 0) {
      final start = _findWordBoundaryBackward(content, colIdx);
      if (start < colIdx) {
        controller.saveStateToHistory();
        TextEditingController._setLineContent(
          lines,
          lineIdx,
          '${chars.take(start).string}${chars.skip(colIdx).string}',
        );
        return (line: lineIdx, col: start);
      }
      return (line: lineIdx, col: colIdx);
    }
    if (lineIdx > 0 && multiline) {
      return _mergeWithPreviousLine(lines, lineIdx);
    }
    return (line: lineIdx, col: colIdx);
  }

  ({int line, int col}) _deleteWordRight(
    List<String> lines,
    int lineIdx,
    int colIdx,
  ) {
    final content = TextEditingController._lineContent(lines, lineIdx);
    final chars = content.characters;
    if (colIdx < chars.length) {
      final end = _findWordBoundaryForward(content, colIdx);
      if (end > colIdx) {
        controller.saveStateToHistory();
        TextEditingController._setLineContent(
          lines,
          lineIdx,
          '${chars.take(colIdx).string}${chars.skip(end).string}',
        );
      }
    } else if (lineIdx < lines.length - 1 && multiline) {
      _mergeWithNextLine(lines, lineIdx);
    }
    return (line: lineIdx, col: colIdx);
  }

  ({int line, int col}) _deleteToLineStart(
    List<String> lines,
    int lineIdx,
    int colIdx,
  ) {
    if (colIdx <= 0) return (line: lineIdx, col: colIdx);
    controller.saveStateToHistory();
    final content = TextEditingController._lineContent(lines, lineIdx);
    TextEditingController._setLineContent(
      lines,
      lineIdx,
      content.characters.skip(colIdx).string,
    );
    return (line: lineIdx, col: 0);
  }

  ({int line, int col}) _deleteToLineEnd(
    List<String> lines,
    int lineIdx,
    int colIdx,
  ) {
    final chars = TextEditingController._lineContent(lines, lineIdx).characters;
    if (colIdx < chars.length) {
      controller.saveStateToHistory();
      TextEditingController._setLineContent(
        lines,
        lineIdx,
        chars.take(colIdx).string,
      );
    } else if (lineIdx < lines.length - 1 && multiline) {
      _mergeWithNextLine(lines, lineIdx);
    }
    return (line: lineIdx, col: colIdx);
  }

  ({int line, int col}) _mergeWithPreviousLine(
    List<String> lines,
    int lineIdx,
  ) {
    controller.saveStateToHistory();
    final prevLine = TextEditingController._lineContent(lines, lineIdx - 1);
    lines[lineIdx - 1] = prevLine + lines[lineIdx];
    lines.removeAt(lineIdx);
    return (line: lineIdx - 1, col: prevLine.characters.length);
  }

  void _mergeWithNextLine(List<String> lines, int lineIdx) {
    controller.saveStateToHistory();
    lines[lineIdx] =
        TextEditingController._lineContent(lines, lineIdx) + lines[lineIdx + 1];
    lines.removeAt(lineIdx + 1);
  }

  /// Adjusts the vertical scroll offset based on [viewportHeight] so the cursor
  /// line stays visible.
  void adjustScroll(int viewportHeight) {
    final lines = controller.value.lines;
    if (lines.isEmpty || viewportHeight <= 0) return;
    final currentCursorLine = cursorLine.clamp(0, lines.length - 1);
    final maxScroll = max(0, lines.length - viewportHeight);
    var nextScroll = scrollOffset.clamp(0, maxScroll);
    if (currentCursorLine < nextScroll) {
      nextScroll = currentCursorLine;
    } else if (currentCursorLine >= nextScroll + viewportHeight) {
      nextScroll = currentCursorLine - viewportHeight + 1;
    }
    controller._setAutoScrollOffset(nextScroll);
  }

  /// Adjusts the horizontal scroll offset based on [viewportWidth] so the
  /// cursor column stays visible.
  void adjustHorizontalScroll(int viewportWidth) {
    final lines = controller.value.lines;
    if (lines.isEmpty || viewportWidth <= 0) return;
    final lineIdx = cursorLine.clamp(0, lines.length - 1);
    final metrics = _displayMetricsAt(
      TextEditingController._lineContent(lines, lineIdx),
      cursorColumn,
      obscureText: obscureText,
    );
    var nextHorizontal = horizontalScrollOffset;
    if (metrics.col < nextHorizontal) {
      nextHorizontal = metrics.col;
    } else if (metrics.col + metrics.width > nextHorizontal + viewportWidth) {
      nextHorizontal = min(
        metrics.col,
        metrics.col + metrics.width - viewportWidth,
      );
    }
    controller._setAutoHorizontalScrollOffset(nextHorizontal);
  }

  static ({int col, int width}) _displayMetricsAt(
    String line,
    int graphemeCol, {
    required bool obscureText,
  }) {
    var col = 0;
    var idx = 0;
    for (final ch in line.characters) {
      final step = obscureText ? 1 : max(1, graphemeWidth(ch));
      if (idx >= graphemeCol) return (col: col, width: step);
      col += step;
      idx++;
    }
    return (col: col, width: 1);
  }

  @override
  State createState() => TextFieldState();

  @override
  int getIntrinsicHeight(int width) {
    if (!multiline) return 1;
    final lines = value.split('\n');
    return max(1, lines.length);
  }
}

/// The state for a [TextField] widget.
class TextFieldState extends State<TextField> implements KeyEventHandler {
  @override
  bool handleKeyEvent(term.KeyEvent event) {
    return widget.handleKeyEvent(event);
  }

  TextEditingController? _listenedController;
  late FocusNode _focusNode;
  bool _needsInitialFocusSync = false;

  void _onControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _updateListener() {
    if (_listenedController != widget.controller) {
      _listenedController?.removeListener(_onControllerChanged);
      _listenedController = widget.controller;
      _listenedController?.addListener(_onControllerChanged);
    }
  }

  @override
  void initState() {
    super.initState();
    _focusNode =
        widget.focusNode ?? FocusNode(id: 'textfield_${widget.hashCode}');
    _updateListener();
    _needsInitialFocusSync = widget.focused;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_needsInitialFocusSync ||
        Zone.current[#isMeasuringIntrinsics] == true) {
      return;
    }
    _needsInitialFocusSync = false;
    _focusNode.seedInitialFocus(
      Focus.of(context),
      isMounted: () => mounted,
      onDeferredUnfocus: () {
        widget.focused = false;
        widget.onFocusChange?.call(false);
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void didUpdateWidget(TextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateListener();
    if (widget.focusNode != oldWidget.focusNode) {
      if (oldWidget.focusNode == null) {
        _focusNode.dispose();
      }
      _focusNode =
          widget.focusNode ?? FocusNode(id: 'textfield_${widget.hashCode}');
    }
    if (widget.focused != oldWidget.focused) {
      if (widget.focused) {
        _focusNode.requestFocus();
      } else {
        _focusNode.unfocus();
      }
    }
  }

  @override
  void dispose() {
    _listenedController?.removeListener(_onControllerChanged);
    if (widget.focusNode == null) {
      _focusNode.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _updateListener();
    return Focus(
      focusNode: _focusNode,
      onFocusChange: (hasFocus) {
        widget.focused = hasFocus;
        widget.onFocusChange?.call(hasFocus);
        if (mounted) {
          setState(() {}); // Redraw cursor highlight
        }
      },
      onKeyEvent: (event) =>
          widget.handleKeyEvent(event) ||
          (widget.onKeyEvent?.call(event) ?? false),
      child: _TextFieldRenderWidget(widget, _focusNode),
    );
  }
}

class _TextFieldRenderWidget extends Widget {
  /// The parent TextField widget configuration.
  final TextField textFieldWidget;

  /// The focus node associated with this text field.
  final FocusNode focusNode;

  /// Creates a render proxy for a TextField.
  const _TextFieldRenderWidget(this.textFieldWidget, this.focusNode);

  @override
  Element createElement() => _TextFieldRenderWidgetElement(this);
}

/// Element that performs layout and paint for [_TextFieldRenderWidget].
class _TextFieldRenderWidgetElement extends Element
    implements ev.MouseEventConsumer {
  /// Instantiates the rendering element for the given [_TextFieldRenderWidget].
  _TextFieldRenderWidgetElement(_TextFieldRenderWidget super.widget);

  Style? _cachedMergedStyle;
  TextField? _cachedTextField;
  TextSpan? _cachedRootSpan;
  Style? _cachedStyledBaseStyle;
  List<List<StyledChar>>? _cachedStyledLines;
  String? _cachedText;
  List<String>? _cachedLines;
  List<int>? _cachedLineStarts;
  bool _isDragging = false;

  Style _getMergedStyle(TextField textField) {
    if (_cachedTextField != textField) {
      _cachedMergedStyle = textField.style.merge(textField.cursorStyle);
      _cachedTextField = textField;
    }
    return _cachedMergedStyle!;
  }

  ({List<String> lines, List<int> lineStarts}) _ensureLineCache(String text) {
    if (identical(_cachedText, text) &&
        _cachedLines != null &&
        _cachedLineStarts != null) {
      return (lines: _cachedLines!, lineStarts: _cachedLineStarts!);
    }
    final lines = text.split('\n');
    final starts = List<int>.filled(lines.length + 1, 0);
    var offset = 0;
    for (var i = 0; i < lines.length; i++) {
      starts[i] = offset;
      offset += TextEditingController._lineGraphemeCount(lines, i) + 1;
    }
    starts[lines.length] = offset;
    _cachedText = text;
    _cachedLines = lines;
    _cachedLineStarts = starts;
    return (lines: lines, lineStarts: starts);
  }

  List<List<StyledChar>> _getStyledLines(TextSpan rootSpan, Style baseStyle) {
    if (identical(_cachedRootSpan, rootSpan) &&
        _cachedStyledBaseStyle == baseStyle &&
        _cachedStyledLines != null) {
      return _cachedStyledLines!;
    }
    final built = _buildStyledLines(rootSpan, baseStyle);
    _cachedRootSpan = rootSpan;
    _cachedStyledBaseStyle = baseStyle;
    _cachedStyledLines = built;
    return built;
  }

  @override
  Map<String, String>? get paintTraceMetadata {
    final renderWidget = widget as _TextFieldRenderWidget;
    final textField = renderWidget.textFieldWidget;
    if (textField.obscureText) {
      return null;
    }
    return {'length': '${textField.value.characters.length}'};
  }

  @override
  Size performLayout(BoxConstraints constraints) {
    final renderWidget = widget as _TextFieldRenderWidget;
    final textField = renderWidget.textFieldWidget;
    final width = constraints.hasBoundedWidth ? constraints.maxWidth : 80;
    final lines = textField.controller.value.lines;
    final height = constraints.hasBoundedHeight
        ? constraints.maxHeight
        : lines.length;

    textField._viewportHeight = max(1, height);
    if (!textField.controller._manualScroll) {
      textField.adjustScroll(height);
    } else if (height > 0) {
      textField.controller._clampScrollOffset(max(0, lines.length - height));
    }
    if (!textField.controller._manualHorizontalScroll) {
      if (textField.focused) {
        textField.adjustHorizontalScroll(width);
      } else {
        textField.controller._setAutoHorizontalScrollOffset(0);
      }
    }

    return constraints.constrain(Size(width, height));
  }

  @override
  void performPaint(Buffer buffer, Offset offset) {
    final renderWidget = widget as _TextFieldRenderWidget;
    final textField = renderWidget.textFieldWidget;
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final text = textField.controller.value.text;
    if (text.isEmpty && textField.placeholder.isNotEmpty) {
      _paintPlaceholder(buffer, offset, textField);
      return;
    }

    final cache = _ensureLineCache(text);
    final mergedCursorStyle = textField.focused
        ? _getMergedStyle(textField)
        : textField.style;
    final spanBuilder = textField.spanBuilder;
    if (spanBuilder != null && !textField.obscureText) {
      final rootSpan = spanBuilder(text, textField.style);
      final styledLines = _getStyledLines(rootSpan, textField.style);
      _paintVisibleStyledLines(
        buffer,
        offset,
        w,
        h,
        cache.lines.length,
        cache.lineStarts,
        styledLines,
        textField,
        mergedCursorStyle,
      );
      return;
    }
    _paintVisiblePlainLines(
      buffer,
      offset,
      w,
      h,
      cache.lines,
      cache.lineStarts,
      textField,
      mergedCursorStyle,
    );
  }

  void _paintVisibleStyledLines(
    Buffer buffer,
    Offset offset,
    int width,
    int height,
    int lineCount,
    List<int> lineStarts,
    List<List<StyledChar>> styledLines,
    TextField textField,
    Style mergedCursorStyle,
  ) {
    final cursorLine = textField.cursorLine;
    for (var y = 0; y < height; y++) {
      final lineIdx = textField.scrollOffset + y;
      if (lineIdx >= lineCount) break;
      final styledLine = lineIdx < styledLines.length
          ? styledLines[lineIdx]
          : const <StyledChar>[];
      _paintStyledLine(
        buffer,
        Offset(offset.dx, offset.dy + y),
        width,
        styledLine,
        textField,
        mergedCursorStyle,
        lineStartOffset: lineStarts[lineIdx],
        isCursorLine: textField.focused && lineIdx == cursorLine,
      );
    }
  }

  void _paintVisiblePlainLines(
    Buffer buffer,
    Offset offset,
    int width,
    int height,
    List<String> lines,
    List<int> lineStarts,
    TextField textField,
    Style mergedCursorStyle,
  ) {
    final cursorLine = textField.cursorLine;
    for (var y = 0; y < height; y++) {
      final lineIdx = textField.scrollOffset + y;
      if (lineIdx >= lines.length) break;
      _paintLine(
        buffer,
        Offset(offset.dx, offset.dy + y),
        width,
        TextEditingController._lineContent(lines, lineIdx),
        textField,
        mergedCursorStyle,
        lineStartOffset: lineStarts[lineIdx],
        isCursorLine: textField.focused && lineIdx == cursorLine,
      );
    }
  }

  void _paintPlaceholder(Buffer buffer, Offset offset, TextField textField) {
    buffer.writeString(
      offset.dx,
      offset.dy,
      textField.placeholder,
      textField.placeholderStyle,
    );
    if (textField.focused) {
      buffer.setAttributes(
        offset.dx,
        offset.dy,
        fg: textField.cursorStyle.foreground?.argb ?? 0,
        bg: textField.cursorStyle.background?.argb ?? 0,
        modifiers: textField.cursorStyle.modifiers,
        underlineColor: 0,
      );
    }
  }

  static List<List<StyledChar>> _buildStyledLines(
    TextSpan rootSpan,
    Style baseStyle,
  ) {
    final allChars = <StyledChar>[];
    rootSpan.buildStyledChars(allChars, baseStyle);
    final lines = <List<StyledChar>>[];
    var current = <StyledChar>[];
    for (final sc in allChars) {
      if (sc.char == '\n' || sc.char == '\r\n') {
        lines.add(current);
        current = <StyledChar>[];
      } else {
        current.add(sc);
      }
    }
    lines.add(current);
    return lines;
  }

  bool _isWithinBounds(int localX, int localY) =>
      localX >= 0 && localX < size.width && localY >= 0 && localY < size.height;

  @override
  bool handleMouseEvent(term.MouseEvent event, int localX, int localY) {
    if (event.type == .release && event.button == .left) {
      _isDragging = false;
      return false;
    }
    if (!_isWithinBounds(localX, localY)) return false;

    final isPress = event.type == .press;
    final isDrag = event.type == .drag;
    if (!isPress && !isDrag) return false;

    final renderWidget = widget as _TextFieldRenderWidget;
    final textField = renderWidget.textFieldWidget;
    if (isPress && (event.button == .wheelUp || event.button == .wheelDown)) {
      return _handleMouseWheel(textField, event.button);
    }
    if (event.button != .left) return false;
    if (isDrag && !_isDragging) return false;
    if (isPress) _isDragging = true;

    _applyPointerSelection(
      renderWidget,
      textField,
      localX,
      localY,
      extendSelection: isDrag || event.modifiers.contains(ev.Modifier.shift),
    );
    return true;
  }

  void _applyPointerSelection(
    _TextFieldRenderWidget renderWidget,
    TextField textField,
    int localX,
    int localY, {
    required bool extendSelection,
  }) {
    renderWidget.focusNode.requestFocus();
    textField.controller.breakUndoBurst();
    final text = textField.controller.value.text;
    final lines = textField.controller.value.lines;
    final targetLine = (textField.scrollOffset + localY).clamp(
      0,
      lines.length - 1,
    );
    final targetCol = _resolveClickedColumn(
      TextEditingController._lineContent(lines, targetLine),
      localX + textField.horizontalScrollOffset,
      obscureText: textField.obscureText,
    );
    final nextOffset = textField._getOffsetFromLineColumn(
      text,
      targetLine,
      targetCol,
    );
    final baseOffset = extendSelection
        ? textField.controller.value.selection.baseOffset.clamp(
            0,
            text.characters.length,
          )
        : nextOffset;
    textField.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: baseOffset,
        extentOffset: nextOffset,
        cursorLine: targetLine,
        cursorColumn: targetCol,
      ),
    );
  }

  bool _handleMouseWheel(TextField textField, term.MouseButton button) {
    if (!textField.multiline) return false;
    final lines = textField.controller.value.lines;
    final maxScroll = max(0, lines.length - size.height);
    const wheelStep = 3;
    final delta = button == .wheelUp ? -wheelStep : wheelStep;
    textField.scrollOffset = min(
      maxScroll,
      max(0, textField.scrollOffset + delta),
    );
    return true;
  }

  static int _resolveClickedColumn(
    String line,
    int localX, {
    required bool obscureText,
  }) {
    if (localX <= 0) return 0;
    var col = 0;
    var idx = 0;
    for (final ch in line.characters) {
      final w = obscureText ? 1 : max(1, graphemeWidth(ch));
      if (localX < col + w) return idx;
      col += w;
      idx++;
    }
    return idx;
  }

  void _paintLine(
    Buffer buffer,
    Offset rowOffset,
    int width,
    String line,
    TextField textField,
    Style mergedCursorStyle, {
    required int lineStartOffset,
    required bool isCursorLine,
  }) {
    final result = _paintLineGraphemes(
      buffer,
      rowOffset,
      width,
      line,
      textField,
      mergedCursorStyle,
      lineStartOffset: lineStartOffset,
      isCursorLine: isCursorLine,
    );
    _paintTrailingAndEolCursor(
      buffer,
      rowOffset,
      width,
      result,
      textField,
      mergedCursorStyle,
      lineStartOffset: lineStartOffset,
      isCursorLine: isCursorLine,
    );
  }

  void _paintStyledLine(
    Buffer buffer,
    Offset rowOffset,
    int width,
    List<StyledChar> styledLine,
    TextField textField,
    Style mergedCursorStyle, {
    required int lineStartOffset,
    required bool isCursorLine,
  }) {
    final result = _paintStyledLineGraphemes(
      buffer,
      rowOffset,
      width,
      styledLine,
      textField,
      lineStartOffset: lineStartOffset,
      isCursorLine: isCursorLine,
    );
    _paintTrailingAndEolCursor(
      buffer,
      rowOffset,
      width,
      result,
      textField,
      mergedCursorStyle,
      lineStartOffset: lineStartOffset,
      isCursorLine: isCursorLine,
    );
  }

  static bool _isOffsetSelected(TextSelection sel, int offset) =>
      !sel.isCollapsed && offset >= sel.start && offset < sel.end;

  void _paintTrailingAndEolCursor(
    Buffer buffer,
    Offset rowOffset,
    int width,
    ({int graphemeCount, int displayEnd, int eolScreenX, bool reachedLineEnd})
    painted,
    TextField textField,
    Style mergedCursorStyle, {
    required int lineStartOffset,
    required bool isCursorLine,
  }) {
    for (var x = painted.displayEnd; x < width; x++) {
      buffer.setAttributes(
        rowOffset.dx + x,
        rowOffset.dy,
        char: ' ',
        fg: textField.style.foreground?.argb ?? 0,
        bg: textField.style.background?.argb ?? 0,
        modifiers: textField.style.modifiers,
        underlineColor: 0,
      );
    }
    final sel = textField.controller.value.selection;
    final eolSelected = _isOffsetSelected(
      sel,
      lineStartOffset + painted.graphemeCount,
    );
    if (eolSelected &&
        painted.reachedLineEnd &&
        painted.eolScreenX >= 0 &&
        painted.eolScreenX < width) {
      final selStyle = textField.style.merge(textField.selectionStyle);
      buffer.setAttributes(
        rowOffset.dx + painted.eolScreenX,
        rowOffset.dy,
        char: ' ',
        fg: selStyle.foreground?.argb ?? 0,
        bg: selStyle.background?.argb ?? 0,
        modifiers: selStyle.modifiers,
        underlineColor: 0,
      );
    }
    if (isCursorLine &&
        painted.reachedLineEnd &&
        textField.cursorColumn >= painted.graphemeCount &&
        painted.eolScreenX >= 0 &&
        painted.eolScreenX < width) {
      buffer.setAttributes(
        rowOffset.dx + painted.eolScreenX,
        rowOffset.dy,
        fg: mergedCursorStyle.foreground?.argb ?? 0,
        bg: mergedCursorStyle.background?.argb ?? 0,
        modifiers: mergedCursorStyle.modifiers,
        underlineColor: 0,
      );
    }
  }

  ({int graphemeCount, int displayEnd, int eolScreenX, bool reachedLineEnd})
  _paintLineGraphemes(
    Buffer buffer,
    Offset rowOffset,
    int width,
    String line,
    TextField textField,
    Style mergedCursorStyle, {
    required int lineStartOffset,
    required bool isCursorLine,
  }) {
    final hScroll = textField.horizontalScrollOffset;
    final sel = textField.controller.value.selection;
    final selectedStyle = textField.style.merge(textField.selectionStyle);
    var displayCol = 0;
    var displayEnd = 0;
    var graphemeIdx = 0;
    for (final rawChar in line.characters) {
      final char = textField.obscureText
          ? textField.obscuringCharacter
          : rawChar;
      final step = textField.obscureText ? 1 : max(1, graphemeWidth(char));
      final Style cellStyle;
      if (isCursorLine && graphemeIdx == textField.cursorColumn) {
        cellStyle = mergedCursorStyle;
      } else if (_isOffsetSelected(sel, lineStartOffset + graphemeIdx)) {
        cellStyle = selectedStyle;
      } else {
        cellStyle = textField.style;
      }
      final placed = _placeVisibleCell(
        buffer,
        rowOffset,
        width,
        hScroll,
        displayCol,
        step,
        char,
        cellStyle,
      );
      if (placed == null) {
        return (
          graphemeCount: graphemeIdx,
          displayEnd: displayEnd,
          eolScreenX: displayCol - hScroll,
          reachedLineEnd: false,
        );
      }
      displayEnd = max(displayEnd, placed);
      displayCol += step;
      graphemeIdx++;
    }
    return (
      graphemeCount: graphemeIdx,
      displayEnd: displayEnd,
      eolScreenX: displayCol - hScroll,
      reachedLineEnd: true,
    );
  }

  ({int graphemeCount, int displayEnd, int eolScreenX, bool reachedLineEnd})
  _paintStyledLineGraphemes(
    Buffer buffer,
    Offset rowOffset,
    int width,
    List<StyledChar> styledLine,
    TextField textField, {
    required int lineStartOffset,
    required bool isCursorLine,
  }) {
    final hScroll = textField.horizontalScrollOffset;
    final sel = textField.controller.value.selection;
    var displayCol = 0;
    var displayEnd = 0;
    var graphemeIdx = 0;
    for (final sc in styledLine) {
      final step = max(1, graphemeWidth(sc.char));
      final Style cellStyle;
      if (isCursorLine && graphemeIdx == textField.cursorColumn) {
        cellStyle = sc.style.merge(textField.cursorStyle);
      } else if (_isOffsetSelected(sel, lineStartOffset + graphemeIdx)) {
        cellStyle = sc.style.merge(textField.selectionStyle);
      } else {
        cellStyle = sc.style;
      }
      final placed = _placeVisibleCell(
        buffer,
        rowOffset,
        width,
        hScroll,
        displayCol,
        step,
        sc.char,
        cellStyle,
      );
      if (placed == null) {
        return (
          graphemeCount: graphemeIdx,
          displayEnd: displayEnd,
          eolScreenX: displayCol - hScroll,
          reachedLineEnd: false,
        );
      }
      displayEnd = max(displayEnd, placed);
      displayCol += step;
      graphemeIdx++;
    }
    return (
      graphemeCount: graphemeIdx,
      displayEnd: displayEnd,
      eolScreenX: displayCol - hScroll,
      reachedLineEnd: true,
    );
  }

  int? _placeVisibleCell(
    Buffer buffer,
    Offset rowOffset,
    int width,
    int hScroll,
    int displayCol,
    int step,
    String char,
    Style cellStyle,
  ) {
    if (displayCol + step <= hScroll) return 0;
    final screenX = displayCol - hScroll;
    if (screenX < 0) {
      buffer.setAttributes(
        rowOffset.dx,
        rowOffset.dy,
        char: ' ',
        fg: cellStyle.foreground?.argb ?? 0,
        bg: cellStyle.background?.argb ?? 0,
        modifiers: cellStyle.modifiers,
        underlineColor: cellStyle.underlineColor?.argb ?? 0,
        uri: cellStyle.uri,
      );
      return displayCol + step - hScroll;
    }
    if (screenX + step > width) return null;
    buffer.setAttributes(
      rowOffset.dx + screenX,
      rowOffset.dy,
      char: char,
      fg: cellStyle.foreground?.argb ?? 0,
      bg: cellStyle.background?.argb ?? 0,
      modifiers: cellStyle.modifiers,
      underlineColor: cellStyle.underlineColor?.argb ?? 0,
      uri: cellStyle.uri,
    );
    return screenX + step;
  }
}
