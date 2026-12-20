import 'dart:ui' as ui;

import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../feedback/screenshot_annotations.dart';
import '../font_loader.dart';
import 'fterm_overlays.dart';
import 'settings/settings_primitives.dart'
    show BlenderButton, BlenderSegmentedControl, BlenderSegmentedOption;

/// Commit action chosen when closing [FtermScreenshotEditorDialog].
enum ScreenshotEditorAction {
  /// Persist the annotated screenshot as a PNG file.
  savePng,

  /// Copy the annotated screenshot image directly to the clipboard.
  copyToClipboard,
}

/// Result returned when the user commits edits in [FtermScreenshotEditorDialog].
final class ScreenshotEditorResult {
  /// Whether the user chose to save a PNG file or copy the image to clipboard.
  final ScreenshotEditorAction action;

  /// Committed annotations in draw order.
  final List<ScreenshotAnnotation> annotations;

  /// Creates a [ScreenshotEditorResult].
  const ScreenshotEditorResult({
    required this.action,
    required this.annotations,
  });
}

/// Opens the modal screenshot redaction & highlight editor for [image].
///
/// Returns a [ScreenshotEditorResult] when the user clicks **Save PNG** or
/// **Copy Image**, or `null` if dismissed/cancelled. Callers retain ownership
/// of [image]; the dialog clones its own handle so exit animations never paint
/// a disposed image.
Future<ScreenshotEditorResult?> showFtermScreenshotEditorDialog({
  required BuildContext context,
  required ui.Image image,
  required FtermOverlayPalette palette,
  List<ScreenshotAnnotation> initialAnnotations = const [],
}) => showDialog<ScreenshotEditorResult>(
  context: context,
  barrierColor: const Color(0xB8000000),
  builder: (_) => FtermScreenshotEditorDialog(
    image: image,
    palette: palette,
    initialAnnotations: initialAnnotations,
  ),
);

/// Interactive screenshot editor allowing users to drag blackout redaction
/// boxes and highlight callouts (including starting outside the image bounds)
/// before saving a feedback PNG.
final class FtermScreenshotEditorDialog extends StatefulWidget {
  /// Captured terminal pane image (caller retains ownership and disposal).
  final ui.Image image;

  /// Overlay theme palette matching the active terminal theme.
  final FtermOverlayPalette palette;

  /// Existing annotations to restore when re-editing a captured screenshot.
  final List<ScreenshotAnnotation> initialAnnotations;

  /// Creates the [FtermScreenshotEditorDialog].
  const FtermScreenshotEditorDialog({
    super.key,
    required this.image,
    required this.palette,
    this.initialAnnotations = const [],
  });

  @override
  State<FtermScreenshotEditorDialog> createState() =>
      _FtermScreenshotEditorDialogState();
}

final class _FtermScreenshotEditorDialogState
    extends State<FtermScreenshotEditorDialog> {
  static const double _minDragPixels = 4.0;
  static const double _canvasGutterPadding = 16.0;

  late ui.Image _image;
  late final List<ScreenshotAnnotation> _annotations;
  final List<ScreenshotAnnotation> _redoStack = [];
  ScreenshotAnnotationTool _tool = .redact;
  Offset? _dragStartNormalized;
  Offset? _dragCurrentNormalized;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _image = widget.image.clone();
    _annotations = List<ScreenshotAnnotation>.of(widget.initialAnnotations);
  }

  @override
  void didUpdateWidget(FtermScreenshotEditorDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.image, widget.image)) {
      _image.dispose();
      _image = widget.image.clone();
    }
  }

  @override
  void dispose() {
    _image.dispose();
    super.dispose();
  }

  Size get _imageSize =>
      Size(_image.width.toDouble(), _image.height.toDouble());

  void _selectTool(ScreenshotAnnotationTool tool) {
    if (_tool == tool) return;
    setState(() => _tool = tool);
  }

  void _undo() {
    if (_annotations.isEmpty) return;
    setState(() {
      _redoStack.add(_annotations.removeLast());
      _revision++;
    });
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    setState(() {
      _annotations.add(_redoStack.removeLast());
      _revision++;
    });
  }

  void _clearAll() {
    if (_annotations.isEmpty) return;
    setState(() {
      _redoStack
        ..clear()
        ..addAll(_annotations.reversed);
      _annotations.clear();
      _revision++;
    });
  }

  void _handlePanStart(DragStartDetails details, Rect imageBounds) {
    final start = pointerToNormalizedImagePoint(
      details.localPosition,
      imageBounds,
    );
    if (start == null) return;
    setState(() {
      _dragStartNormalized = start;
      _dragCurrentNormalized = start;
      _revision++;
    });
  }

  void _handlePanUpdate(DragUpdateDetails details, Rect imageBounds) {
    if (_dragStartNormalized == null) return;
    final current = pointerToNormalizedImagePoint(
      details.localPosition,
      imageBounds,
    );
    if (current == null) return;
    setState(() {
      _dragCurrentNormalized = current;
      _revision++;
    });
  }

  void _handlePanEnd(Rect imageBounds) {
    final start = _dragStartNormalized;
    final end = _dragCurrentNormalized;
    if (start == null || end == null) return;
    final cropped = ScreenshotAnnotation.fromNormalizedPoints(
      tool: _tool,
      start: start,
      end: end,
    );
    final pixelRect = cropped.toCanvasRect(imageBounds);
    final keep =
        !cropped.isEmpty &&
        pixelRect.width >= _minDragPixels &&
        pixelRect.height >= _minDragPixels;
    setState(() {
      if (keep) {
        _annotations.add(cropped);
        _redoStack.clear();
      }
      _dragStartNormalized = null;
      _dragCurrentNormalized = null;
      _revision++;
    });
  }

  void _handlePanCancel() {
    if (_dragStartNormalized == null && _dragCurrentNormalized == null) return;
    setState(() {
      _dragStartNormalized = null;
      _dragCurrentNormalized = null;
      _revision++;
    });
  }

  void _finish(ScreenshotEditorAction action) {
    Navigator.of(context).pop(
      ScreenshotEditorResult(
        action: action,
        annotations: List<ScreenshotAnnotation>.unmodifiable(_annotations),
      ),
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return .ignored;
    final kb = HardwareKeyboard.instance;
    final primaryMod = kb.isMetaPressed || kb.isControlPressed;
    final plainKey = !primaryMod && !kb.isAltPressed;

    switch ((event.logicalKey, primaryMod, kb.isShiftPressed, plainKey)) {
      case (LogicalKeyboardKey.escape, _, _, _):
        _dragStartNormalized != null
            ? _handlePanCancel()
            : Navigator.of(context).pop();
        return .handled;
      case (LogicalKeyboardKey.keyZ, true, false, _):
        _undo();
        return .handled;
      case (LogicalKeyboardKey.keyZ, true, true, _) ||
          (LogicalKeyboardKey.keyY, true, _, _):
        _redo();
        return .handled;
      case (LogicalKeyboardKey.keyB, _, _, true):
        _selectTool(.redact);
        return .handled;
      case (LogicalKeyboardKey.keyH, _, _, true):
        _selectTool(.highlight);
        return .handled;
      default:
        return .ignored;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Dialog(
      key: const ValueKey('fterm-screenshot-editor'),
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: p.surface,
      clipBehavior: .antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: p.border),
      ),
      child: Focus(
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: DefaultTextStyle(
          style: TextStyle(
            color: p.foreground,
            fontFamily: castPrimaryFontFamily,
            fontSize: 12,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120, maxHeight: 780),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: .stretch,
                children: [
                  buildFtermOverlayHeader(
                    title: 'Edit Screenshot',
                    palette: p,
                    onClose: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Drag across the image (or start outside the edges) to '
                    'black out private text or highlight an area; boxes crop '
                    'to the image on release.',
                    style: TextStyle(color: p.muted, fontSize: 11),
                  ),
                  const SizedBox(height: 10),
                  _ScreenshotEditorToolbar(
                    palette: p,
                    activeTool: _tool,
                    canUndo: _annotations.isNotEmpty,
                    canRedo: _redoStack.isNotEmpty,
                    onSelectTool: _selectTool,
                    onUndo: _undo,
                    onRedo: _redo,
                    onClear: _clearAll,
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A0C0F),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: p.border),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: LayoutBuilder(
                          builder: (_, constraints) {
                            final viewport = constraints.biggest;
                            final imageBounds = computeFittedImageRect(
                              viewport,
                              _imageSize,
                              padding: _canvasGutterPadding,
                            );
                            return MouseRegion(
                              cursor: SystemMouseCursors.precise,
                              child: GestureDetector(
                                key: const ValueKey('screenshot-editor-canvas'),
                                behavior: .opaque,
                                onPanStart: (d) =>
                                    _handlePanStart(d, imageBounds),
                                onPanUpdate: (d) =>
                                    _handlePanUpdate(d, imageBounds),
                                onPanEnd: (_) => _handlePanEnd(imageBounds),
                                onPanCancel: _handlePanCancel,
                                child: CustomPaint(
                                  size: viewport,
                                  painter: _ScreenshotEditorPainter(
                                    image: _image,
                                    imageBounds: imageBounds,
                                    annotations: _annotations,
                                    activeTool: _tool,
                                    dragStartNormalized: _dragStartNormalized,
                                    dragCurrentNormalized:
                                        _dragCurrentNormalized,
                                    revision: _revision,
                                    frameBorderColor: p.border,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ScreenshotEditorFooter(
                    palette: p,
                    summary: formatAnnotationSummary(_annotations),
                    dimensionsLabel: '${_image.width}×${_image.height}px',
                    onCancel: () => Navigator.of(context).pop(),
                    onCopyImage: () => _finish(.copyToClipboard),
                    onSave: () => _finish(.savePng),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _ScreenshotEditorToolbar extends StatelessWidget {
  final FtermOverlayPalette palette;
  final ScreenshotAnnotationTool activeTool;
  final bool canUndo;
  final bool canRedo;
  final ValueChanged<ScreenshotAnnotationTool> onSelectTool;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onClear;

  const _ScreenshotEditorToolbar({
    required this.palette,
    required this.activeTool,
    required this.canUndo,
    required this.canRedo,
    required this.onSelectTool,
    required this.onUndo,
    required this.onRedo,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: .center,
      children: [
        BlenderSegmentedControl<ScreenshotAnnotationTool>(
          palette: palette,
          value: activeTool,
          onChanged: onSelectTool,
          expand: false,
          options: const [
            BlenderSegmentedOption(
              value: .redact,
              label: 'Black Out (B)',
              icon: Icons.visibility_off_outlined,
              key: ValueKey('screenshot-tool-redact'),
            ),
            BlenderSegmentedOption(
              value: .highlight,
              label: 'Highlight (H)',
              icon: Icons.highlight_alt,
              key: ValueKey('screenshot-tool-highlight'),
            ),
          ],
        ),
        const SizedBox(width: 8),
        BlenderButton(
          buttonKey: const ValueKey('screenshot-editor-undo'),
          label: 'Undo',
          icon: Icons.undo,
          palette: palette,
          onPressed: canUndo ? onUndo : null,
        ),
        BlenderButton(
          buttonKey: const ValueKey('screenshot-editor-redo'),
          label: 'Redo',
          icon: Icons.redo,
          palette: palette,
          onPressed: canRedo ? onRedo : null,
        ),
        BlenderButton(
          buttonKey: const ValueKey('screenshot-editor-clear'),
          label: 'Clear',
          icon: Icons.layers_clear_outlined,
          palette: palette,
          onPressed: canUndo ? onClear : null,
        ),
      ],
    );
  }
}

final class _ScreenshotEditorFooter extends StatelessWidget {
  final FtermOverlayPalette palette;
  final String summary;
  final String dimensionsLabel;
  final VoidCallback onCancel;
  final VoidCallback onCopyImage;
  final VoidCallback onSave;

  const _ScreenshotEditorFooter({
    required this.palette,
    required this.summary,
    required this.dimensionsLabel,
    required this.onCancel,
    required this.onCopyImage,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: .spaceBetween,
      crossAxisAlignment: .center,
      spacing: 12,
      runSpacing: 8,
      children: [
        Text(
          '$summary · $dimensionsLabel',
          key: const ValueKey('screenshot-editor-summary'),
          style: TextStyle(color: palette.muted, fontSize: 11),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            BlenderButton(
              buttonKey: const ValueKey('screenshot-editor-cancel'),
              label: 'Cancel',
              variant: .ghost,
              palette: palette,
              onPressed: onCancel,
            ),
            BlenderButton(
              buttonKey: const ValueKey('screenshot-editor-copy'),
              label: 'Copy Image',
              icon: Icons.copy_outlined,
              palette: palette,
              onPressed: onCopyImage,
            ),
            BlenderButton(
              buttonKey: const ValueKey('screenshot-editor-save'),
              label: 'Save PNG',
              icon: Icons.save_alt_outlined,
              variant: .primary,
              palette: palette,
              onPressed: onSave,
            ),
          ],
        ),
      ],
    );
  }
}

final class _ScreenshotEditorPainter extends CustomPainter {
  final ui.Image image;
  final Rect imageBounds;
  final List<ScreenshotAnnotation> annotations;
  final ScreenshotAnnotationTool activeTool;
  final Offset? dragStartNormalized;
  final Offset? dragCurrentNormalized;
  final int revision;
  final Color frameBorderColor;

  const _ScreenshotEditorPainter({
    required this.image,
    required this.imageBounds,
    required this.annotations,
    required this.activeTool,
    required this.dragStartNormalized,
    required this.dragCurrentNormalized,
    required this.revision,
    required this.frameBorderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (imageBounds.isEmpty) return;
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    canvas
      ..drawImageRect(image, src, imageBounds, Paint()..filterQuality = .medium)
      ..drawRect(
        imageBounds,
        Paint()
          ..color = frameBorderColor
          ..style = .stroke
          ..strokeWidth = 1.0,
      );
    paintScreenshotAnnotations(
      canvas,
      imageBounds,
      annotations,
      showRedactOutline: true,
    );
    if ((dragStartNormalized, dragCurrentNormalized) case (
      final start?,
      final current?,
    )) {
      paintScreenshotDraftBox(
        canvas,
        imageBounds,
        tool: activeTool,
        startNormalized: start,
        endNormalized: current,
      );
    }
  }

  @override
  bool shouldRepaint(_ScreenshotEditorPainter oldDelegate) =>
      !identical(oldDelegate.image, image) ||
      oldDelegate.imageBounds != imageBounds ||
      oldDelegate.activeTool != activeTool ||
      oldDelegate.dragStartNormalized != dragStartNormalized ||
      oldDelegate.dragCurrentNormalized != dragCurrentNormalized ||
      oldDelegate.revision != revision ||
      oldDelegate.frameBorderColor != frameBorderColor;
}
