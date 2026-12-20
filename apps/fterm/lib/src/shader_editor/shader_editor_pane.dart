import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show ChangeNotifier, Listenable, ValueListenable, VoidCallback;
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:termui/syntax.dart';
import 'package:termui/terminal/event.dart' as ev;
import 'package:termui/termui.dart' as tui;
import 'package:termui_flutter/termui_flutter.dart';

import 'shader_editor_controller.dart';
import 'shader_editor_view.dart';

final class _EditorBufferNotifier extends ChangeNotifier
    implements TerminalBufferChangeSignal {
  int _cellContentRevision = 0;

  @override
  int get cellContentRevision => _cellContentRevision;

  void emitCellChange() {
    _cellContentRevision += 1;
    notifyListeners();
  }
}

final class _EditorBufferValueListenable
    implements ValueListenable<tui.Buffer>, TerminalBufferChangeSignal {
  final _EditorBufferNotifier _notifier;
  final tui.Buffer Function() _readBuffer;

  _EditorBufferValueListenable(this._notifier, this._readBuffer);

  @override
  int get cellContentRevision => _notifier.cellContentRevision;

  @override
  tui.Buffer get value => _readBuffer();

  @override
  void addListener(VoidCallback listener) => _notifier.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _notifier.removeListener(listener);
}

/// Hosts [ShaderEditorView] inside an in-process `termui` root [tui.Element]
/// and [tui.Buffer] with no PTY subprocess.
///
/// Exposes the buffer, cursor, viewport, input, and preview shader contracts
/// required by `TerminalSurface` and `fterm` workspace tabs.
final class ShaderEditorPane {
  /// Stable pane identifier within the workspace split/tab tree.
  final String paneId;

  /// Reactive shader editor state controller.
  final ShaderEditorController controller;

  /// Per-pane GPU frame watchdog protecting against slow or hanging drafts.
  final GpuFrameWatchdog gpuFrameWatchdog;

  final _EditorBufferNotifier _bufferNotifier = _EditorBufferNotifier();
  final bool _ownsWatchdog;
  late final ValueListenable<tui.Buffer> _bufferListenable;
  late final SyntaxTextHighlighter _highlighter;
  late final tui.BuildOwner _buildOwner;
  late final FutureOr<void> Function(String text)? _onCopyText;
  late final VoidCallback? _onCloseConfirmed;

  late tui.TerminalColorTheme _theme;
  tui.Element? _rootElement;
  tui.Buffer _buffer;
  int _cols;
  int _rows;
  bool _focused = true;
  bool _isRendering = false;
  bool _deferRender = false;
  bool _renderPending = false;
  bool _isSavingAndClosing = false;
  int _saveCloseGen = 0;
  ({tui.MouseEventConsumer consumer, tui.Offset offset})? _mouseCapture;
  bool _disposed = false;

  /// Creates an in-process [ShaderEditorPane] backed by [controller].
  ShaderEditorPane({
    required this.paneId,
    required this.controller,
    tui.TerminalColorTheme theme = tui.TerminalColorTheme.termuiDark,
    int initialCols = 80,
    int initialRows = 24,
    GpuFrameWatchdog? gpuFrameWatchdog,
    FutureOr<void> Function(String text)? onCopyText,
    VoidCallback? onCloseConfirmed,
  }) : _cols = math.max(1, initialCols),
       _rows = math.max(1, initialRows),
       _ownsWatchdog = gpuFrameWatchdog == null,
       gpuFrameWatchdog = gpuFrameWatchdog ?? GpuFrameWatchdog(),
       _buffer = tui.Buffer.blank(
         math.max(1, initialCols),
         math.max(1, initialRows),
       ) {
    _theme = theme;
    _onCopyText = onCopyText;
    _onCloseConfirmed = onCloseConfirmed;
    _highlighter = SyntaxTextHighlighter(
      language: kGlslLanguageId,
      theme: _theme,
    );
    _buildOwner = tui.BuildOwner(onNeedVisualUpdate: _renderIfReady);
    _bufferListenable = _EditorBufferValueListenable(
      _bufferNotifier,
      readDisplayBuffer,
    );
    controller.addListener(_handleControllerChanged);
    _mountAndRender(notify: false);
  }

  /// Stable pass identifier used when registering this pane's preview shader.
  String get previewPassId => 'editor:$paneId';

  /// Display filename or logical shader name.
  String get shaderName => controller.shaderName;

  /// Optional backing path or storage key.
  String? get sourcePath => controller.sourcePath;

  /// Current GLSL source text.
  String get source => controller.source;

  /// Whether the editor holds unsaved changes.
  bool get isDirty => controller.isDirty;

  /// Active preview background opacity (`0.75` in BG mode, `1.0` in OFF/FG).
  double get previewBackgroundOpacity => controller.previewBackgroundOpacity;

  /// Optional preview background color override for contrast inspection.
  tui.Color? get previewBackgroundColorOverride =>
      controller.previewBackgroundColorOverride;

  /// Active draft [ShaderPassSpec], or `null` when preview is off.
  ShaderPassSpec? get activePreviewPassSpec =>
      controller.buildPreviewPassSpec(previewPassId);

  /// Listenable notified whenever the rendered `termui` [tui.Buffer] updates.
  ValueListenable<tui.Buffer> get bufferListenable => _bufferListenable;

  /// Listenable notified whenever live preview settings or compiled draft
  /// shaders change.
  Listenable get previewConfigListenable => controller.previewListenable;

  /// Current rendered terminal buffer snapshot for `TerminalSurface`.
  tui.Buffer readDisplayBuffer() => _buffer;

  /// Current zero-based `(col, row)` cursor coordinates inside the viewport.
  ({int col, int row}) readCursorPosition() {
    final lines = controller.textController.value.lines;
    final sel = controller.textController.value.selection;
    final lineIdx = sel.cursorLine.clamp(0, lines.length - 1);
    final line = _lineContent(lines, lineIdx);
    final gutterW = ShaderEditorView.effectiveGutterWidth(lines.length, _cols);
    final topChrome = ShaderEditorView.topChromeRowsForViewport(_rows);
    final relRow = lineIdx - controller.textController.scrollOffset;
    final displayCol =
        _displayColumnAt(line, sel.cursorColumn) -
        controller.textController.horizontalScrollOffset;
    return (
      col: (gutterW + displayCol).clamp(0, math.max(0, _cols - 1)),
      row: (topChrome + relRow).clamp(0, math.max(0, _rows - 1)),
    );
  }

  /// Whether the editor cursor is currently visible within the code viewport.
  bool readCursorVisible() {
    if (!_focused || controller.confirmingClose || controller.promptingSaveAs) {
      return false;
    }
    final lines = controller.textController.value.lines;
    final sel = controller.textController.value.selection;
    final lineIdx = sel.cursorLine.clamp(0, lines.length - 1);
    final relRow = lineIdx - controller.textController.scrollOffset;
    final topChrome = ShaderEditorView.topChromeRowsForViewport(_rows);
    final footerRows = ShaderEditorView.footerHeightForDiagnostics(
      controller.diagnostics.length,
      viewportRows: _rows,
    );
    final bodyRows = math.max(0, _rows - topChrome - footerRows);
    if (relRow < 0 || relRow >= bodyRows) return false;

    final gutterW = ShaderEditorView.effectiveGutterWidth(lines.length, _cols);
    final bodyCols = math.max(0, _cols - gutterW);
    if (bodyCols <= 0) return false;
    final line = _lineContent(lines, lineIdx);
    final graphemes = line.characters;
    final cursorCol = sel.cursorColumn;
    final glyphWidth = cursorCol >= 0 && cursorCol < graphemes.length
        ? math.max(1, tui.graphemeWidth(graphemes.elementAt(cursorCol)))
        : 1;
    final displayCol =
        _displayColumnAt(line, cursorCol) -
        controller.textController.horizontalScrollOffset;
    return displayCol >= 0 && displayCol + glyphWidth <= bodyCols;
  }

  /// Resolves the effective [TerminalShaderConfig] for this editor pane.
  ///
  /// - When E-Stop is active (`!workspaceConfig.enabled`), disables all passes.
  /// - When [ShaderEditorPreviewMode.off] is selected, disables preview passes.
  /// - In [ShaderEditorChainComposition.solo] mode (default), overrides
  ///   workspace chains so only this draft shader renders.
  /// - In [ShaderEditorChainComposition.blendWithWorkspace] mode, appends this
  ///   draft pass onto the active workspace BG/FG chains.
  TerminalShaderConfig resolvePreviewShaderConfig(
    TerminalShaderConfig workspaceConfig, {
    ShaderFrameBudget? draftFrameBudget,
  }) {
    if (!workspaceConfig.enabled) {
      return workspaceConfig.copyWith(
        enabled: false,
        backgroundPasses: const <ShaderPassSpec>[],
        foregroundPasses: const <ShaderPassSpec>[],
      );
    }

    final draftPass = controller.buildPreviewPassSpec(
      previewPassId,
      frameBudget: draftFrameBudget,
    );
    if (draftPass == null) {
      return workspaceConfig.copyWith(
        enabled: false,
        backgroundPasses: const <ShaderPassSpec>[],
        foregroundPasses: const <ShaderPassSpec>[],
        backgroundOpacity: 1.0,
      );
    }

    final isBg = draftPass.stage == TerminalShaderStage.background;
    if (controller.chainComposition == ShaderEditorChainComposition.solo) {
      return workspaceConfig.copyWith(
        enabled: true,
        backgroundPasses: isBg ? <ShaderPassSpec>[draftPass] : const [],
        foregroundPasses: isBg ? const [] : <ShaderPassSpec>[draftPass],
        backgroundOpacity: controller.previewBackgroundOpacity,
      );
    }

    return workspaceConfig.copyWith(
      enabled: true,
      backgroundPasses: _mergeDraftPass(
        workspaceConfig.backgroundPasses,
        draftPass,
        append: isBg,
      ),
      foregroundPasses: _mergeDraftPass(
        workspaceConfig.foregroundPasses,
        draftPass,
        append: !isBg,
      ),
      backgroundOpacity: controller.previewBackgroundOpacity,
    );
  }

  static List<ShaderPassSpec> _mergeDraftPass(
    List<ShaderPassSpec> existing,
    ShaderPassSpec draftPass, {
    required bool append,
  }) => <ShaderPassSpec>[
    for (final pass in existing)
      if (pass.id != draftPass.id) pass,
    if (append) draftPass,
  ];

  /// Updates the viewport grid dimensions and re-renders the `termui` buffer.
  void updateViewportSize(
    int cols,
    int rows,
    double cellWidth,
    double cellHeight,
  ) {
    if (_disposed || cols <= 0 || rows <= 0) return;
    if (cols == _cols && rows == _rows) return;
    _cols = cols;
    _rows = rows;
    _mouseCapture = null;
    _render(notify: true);
  }

  /// Updates the active terminal color theme and refreshes syntax coloring.
  void setTheme(tui.TerminalColorTheme nextTheme) {
    if (_disposed || _theme == nextTheme) return;
    _theme = nextTheme;
    _highlighter.setTheme(nextTheme);
    _render(notify: true);
  }

  /// Updates whether this editor pane currently holds keyboard focus.
  void setFocused(bool focused) {
    if (_disposed || _focused == focused) return;
    _focused = focused;
    _render(notify: true);
  }

  tui.TextEditingController get _activeTextController =>
      controller.promptingSaveAs
      ? controller.saveAsTextController
      : controller.textController;

  /// Copies the current non-empty selection to the host clipboard.
  ///
  /// Returns `true` when selected text was dispatched to the clipboard writer,
  /// and `false` when the selection is collapsed, no writer is attached, the
  /// writer throws synchronously, or close confirmation is active.
  bool copySelection() {
    if (_disposed || controller.confirmingClose) return false;
    final selected = _activeTextController.selectedText;
    if (selected.isEmpty) return false;
    return _emitCopyText(selected);
  }

  /// Copies the current non-empty selection to the host clipboard and removes
  /// it from the active text field as one undoable edit.
  ///
  /// Leaves the buffer untouched and returns `false` if the selection is
  /// collapsed, close confirmation is active, or dispatching to the clipboard
  /// writer fails synchronously.
  bool cutSelection() {
    if (_disposed || controller.confirmingClose) return false;
    final active = _activeTextController;
    final selected = active.selectedText;
    if (selected.isEmpty || !_emitCopyText(selected)) return false;
    _runDeferredEdit(active.deleteSelection);
    return true;
  }

  /// Selects the entire active text field (GLSL source or Save As filename).
  bool selectAll() {
    if (_disposed || controller.confirmingClose) return false;
    return handleInputEvent(
      const ev.KeyEvent(
        'a',
        ev.KeyType.character,
        modifiers: {ev.Modifier.control},
      ),
    );
  }

  /// Undoes the most recent edit in the active text field, returning `true`
  /// when the value changed.
  bool undo() {
    if (_disposed || controller.confirmingClose) return false;
    final active = _activeTextController;
    final before = active.value;
    _runDeferredEdit(active.undo);
    return active.value != before;
  }

  /// Redoes the most recently undone edit in the active text field, returning
  /// `true` when the value changed.
  bool redo() {
    if (_disposed || controller.confirmingClose) return false;
    final active = _activeTextController;
    final before = active.value;
    _runDeferredEdit(active.redo);
    return active.value != before;
  }

  /// Inserts clipboard [text] into the active editor or Save As prompt,
  /// returning `false` when disposed, empty, or blocked by close confirmation.
  bool pasteText(String text) {
    if (_disposed || controller.confirmingClose || text.isEmpty) return false;
    return handleInputEvent(ev.PasteEvent(text));
  }

  bool _emitCopyText(String text) {
    final writer = _onCopyText;
    if (writer == null) return false;
    try {
      final result = writer(text);
      if (result is Future<void>) {
        result.ignore();
      }
      return true;
    } on Object catch (_) {
      return false;
    }
  }

  void _runDeferredEdit(void Function() edit) {
    final alreadyDeferred = _deferRender;
    _deferRender = true;
    if (!alreadyDeferred) {
      _renderPending = false;
    }
    try {
      edit();
    } finally {
      _deferRender = alreadyDeferred;
    }
    if (!alreadyDeferred && _renderPending) {
      _renderPending = false;
      _render(notify: true);
    }
  }

  /// Routes a high-level `termui` [event] to the editor chrome or `TextField`.
  bool handleInputEvent(ev.InputEvent event) {
    if (_disposed) return false;
    _deferRender = true;
    _renderPending = false;
    var handled = false;
    try {
      handled = _dispatchInputEvent(event);
    } finally {
      _deferRender = false;
    }
    if (handled || _renderPending) {
      _renderPending = false;
      _render(notify: true);
    }
    return handled;
  }

  bool _dispatchInputEvent(ev.InputEvent event) => switch (event) {
    ev.FocusInEvent() => _onFocusEvent(true),
    ev.FocusOutEvent() => _onFocusEvent(false),
    ev.PasteEvent() => _handlePaste(event.text),
    ev.MouseEvent() => _handleMouse(event),
    ev.KeyEvent() => _handleKey(event),
    ev.CursorPositionReportEvent() ||
    ev.KittyGraphicsEvent() ||
    ev.KittyKeyboardEvent() ||
    ev.AudioApcReplyEvent() ||
    ev.ShaderCapabilitiesEvent() => false,
  };

  /// Inserts committed IME or printable UTF-8 text into the active editor.
  void handleCommittedText(String text) {
    if (_disposed || text.isEmpty) return;
    _deferRender = true;
    _renderPending = false;
    try {
      _applyCommittedText(text);
    } finally {
      _deferRender = false;
    }
    _renderPending = false;
    _render(notify: true);
  }

  void _applyCommittedText(String text) {
    if (controller.confirmingClose) {
      _handleConfirmCloseChar(text);
      return;
    }
    if (text.characters.length == 1 && text != '\n' && text != '\r') {
      _dispatchKeyToTextField(ev.KeyEvent(text, ev.KeyType.character));
      return;
    }
    if (controller.promptingSaveAs) {
      controller.appendSaveAsText(text);
      return;
    }
    controller.textController.insertText(text, multiline: true);
  }

  bool _onFocusEvent(bool focused) {
    _focused = focused;
    return true;
  }

  bool _handlePaste(String text) {
    if (controller.confirmingClose) return true;
    if (controller.promptingSaveAs) {
      controller.appendSaveAsText(text);
      return true;
    }
    controller.textController.insertText(text, multiline: true);
    return true;
  }

  void _sanitizeMouseCapture() {
    final capture = _mouseCapture;
    if (capture == null) return;
    if (capture.consumer case final tui.Element element when !element.mounted) {
      _mouseCapture = null;
      return;
    }
    if (controller.promptingSaveAs && capture.offset.dy > 0) {
      _mouseCapture = null;
      capture.consumer.handleMouseEvent(
        const ev.MouseEvent(
          x: 1,
          y: 1,
          button: ev.MouseButton.left,
          type: ev.MouseEventType.release,
        ),
        0,
        0,
      );
    }
  }

  bool _handleMouse(ev.MouseEvent event) {
    final sx = event.x - 1;
    final sy = event.y - 1;
    _sanitizeMouseCapture();
    if (event.type == ev.MouseEventType.release && _mouseCapture != null) {
      final capture = _mouseCapture!;
      _mouseCapture = null;
      capture.consumer.handleMouseEvent(
        event,
        sx - capture.offset.dx,
        sy - capture.offset.dy,
      );
      return true;
    }
    if (event.type == ev.MouseEventType.drag && _mouseCapture != null) {
      final capture = _mouseCapture!;
      return capture.consumer.handleMouseEvent(
        event,
        sx - capture.offset.dx,
        sy - capture.offset.dy,
      );
    }
    if (controller.promptingSaveAs && sy > 0) {
      return true;
    }
    final root = _rootElement;
    if (root == null) return false;
    final hit = _routeMouseEvent(root, event, tui.Offset.zero);
    if (hit == null) return false;
    final isButtonPress =
        event.type == ev.MouseEventType.press &&
        event.button != ev.MouseButton.wheelUp &&
        event.button != ev.MouseButton.wheelDown;
    if (isButtonPress) {
      _mouseCapture = hit;
    }
    return true;
  }

  bool _handleKey(ev.KeyEvent event) {
    if (event.eventType == ev.KeyEventType.release) return false;
    if (controller.confirmingClose) {
      return _handleConfirmCloseKey(event);
    }
    if (controller.promptingSaveAs) {
      return _handleSaveAsKey(event);
    }
    if (_handleEditorShortcut(event)) return true;
    return _dispatchKeyToTextField(event);
  }

  static bool _hasCommandModifier(Set<ev.Modifier> modifiers) =>
      modifiers.contains(ev.Modifier.control) ||
      modifiers.contains(ev.Modifier.alt) ||
      modifiers.contains(ev.Modifier.meta);

  bool _handleSaveAsKey(ev.KeyEvent event) {
    if (event.type == ev.KeyType.escape) {
      controller.cancelSaveAs();
      return true;
    }
    if (event.type == ev.KeyType.enter) {
      unawaited(controller.confirmSaveAs());
      return true;
    }
    if (_handleClipboardKey(event)) return true;
    _dispatchKeyToTextField(event);
    return true;
  }

  bool _handleEditorShortcut(ev.KeyEvent event) {
    if (event.type == ev.KeyType.f2 && event.modifiers.isEmpty) {
      controller.cycleStageAnnotation();
      return true;
    }
    if (event.type == ev.KeyType.f4 && event.modifiers.isEmpty) {
      controller.jumpToNextDiagnostic();
      return true;
    }
    if (_handleClipboardKey(event)) return true;
    if (event.type != ev.KeyType.character || event.key.toLowerCase() != 's') {
      return false;
    }
    final primaryCount =
        (event.modifiers.contains(ev.Modifier.alt) ? 1 : 0) +
        (event.modifiers.contains(ev.Modifier.control) ? 1 : 0) +
        (event.modifiers.contains(ev.Modifier.meta) ? 1 : 0);
    if (primaryCount != 1) return false;
    if (event.modifiers.length == 1) {
      unawaited(controller.save());
      return true;
    }
    if (event.modifiers.length == 2 &&
        event.modifiers.contains(ev.Modifier.shift)) {
      controller.beginSaveAs();
      return true;
    }
    return false;
  }

  bool _handleClipboardKey(ev.KeyEvent event) {
    final mods = event.modifiers;
    if (_isCopyKey(event, mods)) {
      if (event.eventType == ev.KeyEventType.press) copySelection();
      return true;
    }
    if (_isCutKey(event, mods)) {
      if (event.eventType == ev.KeyEventType.press) cutSelection();
      return true;
    }
    return false;
  }

  static bool _modsEqual(Set<ev.Modifier> actual, Set<ev.Modifier> expected) =>
      actual.length == expected.length && actual.containsAll(expected);

  static bool _isCopyKey(ev.KeyEvent event, Set<ev.Modifier> mods) {
    if (event.type == ev.KeyType.insert) {
      return _modsEqual(mods, const {ev.Modifier.control});
    }
    if (event.type != ev.KeyType.character || event.key.toLowerCase() != 'c') {
      return false;
    }
    return _modsEqual(mods, const {ev.Modifier.control}) ||
        _modsEqual(mods, const {ev.Modifier.control, ev.Modifier.shift}) ||
        _modsEqual(mods, const {ev.Modifier.meta});
  }

  static bool _isCutKey(ev.KeyEvent event, Set<ev.Modifier> mods) {
    if (event.type != ev.KeyType.character || event.key.toLowerCase() != 'x') {
      return false;
    }
    return _modsEqual(mods, const {ev.Modifier.control}) ||
        _modsEqual(mods, const {ev.Modifier.control, ev.Modifier.shift}) ||
        _modsEqual(mods, const {ev.Modifier.meta});
  }

  bool _handleConfirmCloseKey(ev.KeyEvent event) {
    if (event.type == ev.KeyType.escape) {
      _cancelConfirmClose();
      return true;
    }
    if (event.type == ev.KeyType.character &&
        !_hasCommandModifier(event.modifiers)) {
      _handleConfirmCloseChar(event.key);
    }
    return true;
  }

  void _handleConfirmCloseChar(String raw) {
    final lower = raw.toLowerCase();
    if (lower == 'y') {
      unawaited(_saveAndConfirmClose());
    } else if (lower == 'n') {
      _discardAndConfirmClose();
    }
  }

  void _cancelConfirmClose() {
    _saveCloseGen++;
    controller.cancelCloseConfirmation();
  }

  void _discardAndConfirmClose() {
    _saveCloseGen++;
    controller.cancelCloseConfirmation();
    _onCloseConfirmed?.call();
  }

  Future<void> _saveAndConfirmClose() async {
    if (_isSavingAndClosing || _disposed) return;
    _isSavingAndClosing = true;
    final gen = ++_saveCloseGen;
    try {
      final saved = await controller.save();
      if (saved && !_disposed && gen == _saveCloseGen) {
        _onCloseConfirmed?.call();
      }
    } finally {
      _isSavingAndClosing = false;
    }
  }

  bool _dispatchKeyToTextField(ev.KeyEvent event) {
    final root = _rootElement;
    if (root == null) return false;
    final field = _findTextField(root, _activeTextController);
    if (field == null) return false;
    return field.handleKeyEvent(event);
  }

  static tui.TextField? _findTextField(
    tui.Element element,
    tui.TextEditingController target,
  ) {
    if (element.widget case final tui.TextField field
        when identical(field.controller, target)) {
      return field;
    }
    tui.TextField? found;
    element.visitChildren((child) {
      found ??= _findTextField(child, target);
    });
    return found;
  }

  static ({tui.MouseEventConsumer consumer, tui.Offset offset})?
  _routeMouseEvent(
    tui.Element element,
    ev.MouseEvent event,
    tui.Offset absoluteOffset,
  ) {
    final sx = event.x - 1;
    final sy = event.y - 1;
    final ox = absoluteOffset.dx;
    final oy = absoluteOffset.dy;
    if (sx < ox ||
        sx >= ox + element.size.width ||
        sy < oy ||
        sy >= oy + element.size.height) {
      return null;
    }

    final children = <tui.Element>[];
    element.visitChildren(children.add);
    for (var i = children.length - 1; i >= 0; i--) {
      final child = children[i];
      final hit = _routeMouseEvent(
        child,
        event,
        absoluteOffset + child.relativeOffset,
      );
      if (hit != null) return hit;
    }

    final localX = sx - ox;
    final localY = sy - oy;
    if (element case final tui.MouseEventConsumer consumer) {
      if (consumer.handleMouseEvent(event, localX, localY)) {
        return (consumer: consumer, offset: absoluteOffset);
      }
    }
    return null;
  }

  ShaderEditorView _buildRootWidget() => ShaderEditorView(
    controller: controller,
    highlighter: _highlighter,
    theme: _theme,
    focused: _focused,
    viewportCols: _cols,
    viewportRows: _rows,
    onConfirmSaveAndClose: () => unawaited(_saveAndConfirmClose()),
    onConfirmDiscardAndClose: _discardAndConfirmClose,
    onCancelCloseConfirmation: _cancelConfirmClose,
  );

  void _mountAndRender({required bool notify}) {
    final root = _buildRootWidget().createElement();
    root.owner = _buildOwner;
    root.mount(null);
    _rootElement = root;
    _render(notify: notify);
  }

  void _requestRender() {
    if (_disposed || _rootElement == null) return;
    if (_deferRender) {
      _renderPending = true;
      return;
    }
    _render(notify: true);
  }

  void _handleControllerChanged() => _requestRender();

  void _renderIfReady() => _requestRender();

  void _render({required bool notify}) {
    if (_disposed || _isRendering) return;
    final root = _rootElement;
    if (root == null) return;
    _isRendering = true;
    try {
      root.update(_buildRootWidget());
      _buildOwner.buildScope();
      root.layout(tui.BoxConstraints.tight(tui.Size(_cols, _rows)));
      final nextBuffer = tui.Buffer.blank(_cols, _rows);
      root.paint(nextBuffer, tui.Offset.zero);
      _buffer = nextBuffer;
    } finally {
      _isRendering = false;
    }
    if (notify) {
      _bufferNotifier.emitCellChange();
    }
  }

  static String _lineContent(List<String> lines, int index) {
    final line = lines[index];
    return index < lines.length - 1 && line.endsWith('\r')
        ? line.substring(0, line.length - 1)
        : line;
  }

  static int _displayColumnAt(String line, int graphemeCol) {
    var col = 0;
    var idx = 0;
    for (final ch in line.characters) {
      if (idx >= graphemeCol) break;
      col += math.max(1, tui.graphemeWidth(ch));
      idx++;
    }
    return col;
  }

  /// Releases the mounted `termui` element tree, controller listeners, and
  /// any internally created GPU frame watchdog.
  ///
  /// Caller-supplied [controller] and [gpuFrameWatchdog] instances are not
  /// disposed by this method.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _saveCloseGen++;
    _mouseCapture = null;
    controller.removeListener(_handleControllerChanged);
    _rootElement?.unmount();
    _rootElement = null;
    if (_ownsWatchdog) {
      gpuFrameWatchdog.dispose();
    }
    _bufferNotifier.dispose();
  }
}
