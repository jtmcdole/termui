import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/feedback/screenshot_annotations.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_screenshot_editor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;

import 'support/blender_button_test_helpers.dart';

Future<ui.Image> _createSolidImage(int width, int height, Color color) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
  );
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

Future<({int r, int g, int b, int a})> _readPngPixel(
  Uint8List pngBytes,
  int x,
  int y,
) async {
  final codec = await ui.instantiateImageCodec(pngBytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  try {
    final rgba = await image.toByteData(format: .rawRgba);
    final bytes = rgba!.buffer.asUint8List();
    final offset = (y * image.width + x) * 4;
    return (
      r: bytes[offset],
      g: bytes[offset + 1],
      b: bytes[offset + 2],
      a: bytes[offset + 3],
    );
  } finally {
    image.dispose();
    codec.dispose();
  }
}

Future<({Rect canvasRect, ScreenshotEditorResult? Function() readResult})>
_mountAndOpenEditor(
  WidgetTester tester, {
  required ui.Image image,
  bool disposeCallerImageOnClose = false,
}) async {
  await tester.binding.setSurfaceSize(const Size(1280, 820));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final palette = FtermOverlayPalette.fromTerminalTheme(
    tui.TerminalColorTheme.presets.first,
  );
  ScreenshotEditorResult? result;
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              key: const ValueKey('open-editor'),
              onPressed: () async {
                result = await showFtermScreenshotEditorDialog(
                  context: context,
                  image: image,
                  palette: palette,
                );
                if (disposeCallerImageOnClose && result == null) {
                  image.dispose();
                }
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-editor')));
  await tester.pumpAndSettle();
  final canvasRect = tester.getRect(
    find.byKey(const ValueKey('screenshot-editor-canvas')),
  );
  return (canvasRect: canvasRect, readResult: () => result);
}

CustomPainter _readEditorCanvasPainter(WidgetTester tester) {
  final paintFinder = find.descendant(
    of: find.byKey(const ValueKey('screenshot-editor-canvas')),
    matching: find.byType(CustomPaint),
  );
  return tester.widget<CustomPaint>(paintFinder).painter!;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('ScreenshotAnnotation geometry and summaries', () {
    test('normalizes reverse drags, clamps bounds, and projects rects', () {
      final a = ScreenshotAnnotation.fromNormalizedPoints(
        tool: .redact,
        start: const Offset(0.8, 1.4),
        end: const Offset(-0.2, 0.25),
      );
      expect(
        a.normalizedRect,
        equals(const Rect.fromLTRB(0.0, 0.25, 0.8, 1.0)),
      );
      expect(a.isEmpty, isFalse);

      final projected = a.toCanvasRect(const Rect.fromLTWH(10, 20, 100, 200));
      expect(projected, equals(const Rect.fromLTRB(10, 70, 90, 220)));

      final b = ScreenshotAnnotation.fromNormalizedPoints(
        tool: .redact,
        start: const Offset(0.0, 0.25),
        end: const Offset(0.8, 1.0),
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('computeFittedImageRect preserves aspect ratio, centers image, and clamps gutter padding', () {
      expect(
        computeFittedImageRect(const Size(400, 400), const Size(200, 100)),
        equals(const Rect.fromLTWH(0, 100, 400, 200)),
      );
      expect(
        computeFittedImageRect(const Size(400, 200), const Size(100, 200)),
        equals(const Rect.fromLTWH(150, 0, 100, 200)),
      );
      expect(
        computeFittedImageRect(
          const Size(232, 132),
          const Size(200, 100),
          padding: 16,
        ),
        equals(const Rect.fromLTWH(16, 16, 200, 100)),
      );
      // Negative padding behaves like 0.0; oversized padding clamps to 1/4 min side.
      expect(
        computeFittedImageRect(
          const Size(200, 100),
          const Size(200, 100),
          padding: -12,
        ),
        equals(const Rect.fromLTWH(0, 0, 200, 100)),
      );
      expect(
        computeFittedImageRect(
          const Size(100, 100),
          const Size(100, 100),
          padding: 80,
        ),
        equals(const Rect.fromLTWH(25, 25, 50, 50)),
      );
      expect(
        computeFittedImageRect(.zero, const Size(100, 100)),
        equals(Rect.zero),
      );
    });

    test('pointerToNormalizedImagePoint maps inside and outside points without clamping', () {
      const bounds = Rect.fromLTWH(20, 40, 200, 100);
      expect(
        pointerToNormalizedImagePoint(const Offset(120, 90), bounds),
        equals(const Offset(0.5, 0.5)),
      );
      expect(
        pointerToNormalizedImagePoint(const Offset(0, 20), bounds),
        equals(const Offset(-0.1, -0.2)),
      );
      expect(
        pointerToNormalizedImagePoint(const Offset(260, 160), bounds),
        equals(const Offset(1.2, 1.2)),
      );
      expect(
        pointerToNormalizedImagePoint(const Offset(10, 10), .zero),
        isNull,
      );
    });

    test('formatAnnotationSummary counts blackouts and highlights cleanly', () {
      expect(
        formatAnnotationSummary(const []),
        equals('No edits — raw pane capture'),
      );
      const r = Rect.fromLTRB(0.1, 0.1, 0.4, 0.4);
      expect(
        formatAnnotationSummary(const [
          ScreenshotAnnotation(tool: .redact, normalizedRect: r),
        ]),
        equals('1 blackout'),
      );
      expect(
        formatAnnotationSummary(const [
          ScreenshotAnnotation(tool: .redact, normalizedRect: r),
          ScreenshotAnnotation(tool: .redact, normalizedRect: r),
          ScreenshotAnnotation(tool: .highlight, normalizedRect: r),
        ]),
        equals('2 blackouts · 1 highlight'),
      );
    });
  });

  group('renderAnnotatedScreenshotPng pixel compositing', () {
    test('obliterates redacted pixels to opaque black, tints highlights, and leaves untouched pixels intact', () async {
      const bgColor = Color(0xFF00CCFF);
      final source = await _createSolidImage(120, 80, bgColor);
      addTearDown(source.dispose);

      final rawPng = await renderAnnotatedScreenshotPng(source, const []);
      expect(rawPng, isNotNull);
      final rawCenter = await _readPngPixel(rawPng!, 60, 40);
      expect(rawCenter, equals((r: 0, g: 0xCC, b: 0xFF, a: 255)));

      final annotatedPng = await renderAnnotatedScreenshotPng(source, const [
        ScreenshotAnnotation(
          tool: .redact,
          normalizedRect: Rect.fromLTRB(0.0, 0.0, 0.30, 1.0),
        ),
        ScreenshotAnnotation(
          tool: .highlight,
          normalizedRect: Rect.fromLTRB(0.70, 0.10, 0.95, 0.90),
        ),
      ]);
      expect(annotatedPng, isNotNull);

      expect(
        await _readPngPixel(annotatedPng!, 15, 40),
        equals((r: 0, g: 0, b: 0, a: 255)),
      );
      expect(
        await _readPngPixel(annotatedPng, 0, 0),
        equals((r: 0, g: 0, b: 0, a: 255)),
      );
      expect(
        await _readPngPixel(annotatedPng, 60, 40),
        equals((r: 0, g: 0xCC, b: 0xFF, a: 255)),
      );

      final hi = await _readPngPixel(annotatedPng, 98, 40);
      expect(hi.a, equals(255));
      expect(hi.r, greaterThan(40));
      expect(hi.g, greaterThan(180));
      expect(hi.b, lessThan(230));
    });
  });

  group('FtermScreenshotEditorDialog widget interaction', () {
    testWidgets(
      'supports Black Out & Highlight drag drawing, Undo/Redo/Clear, keyboard shortcuts, and Save/Cancel',
      (tester) async {
        final image = await tester.runAsync(
          () => _createSolidImage(320, 200, const Color(0xFF1E293B)),
        );
        addTearDown(() => image!.dispose());

        final (:canvasRect, :readResult) = await _mountAndOpenEditor(
          tester,
          image: image!,
        );
        expect(
          find.textContaining('No edits — raw pane capture'),
          findsOneWidget,
        );

        // 1. Accidental tiny click (< 4px) is ignored.
        await tester.dragFrom(canvasRect.center, const Offset(1, 1));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('No edits — raw pane capture'),
          findsOneWidget,
        );

        // 2. Default tool is Black Out: drag a redaction box.
        await tester.dragFrom(
          canvasRect.topLeft + const Offset(120, 80),
          const Offset(140, 60),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('1 blackout'), findsOneWidget);

        // 3. Press 'H' shortcut to switch to Highlight and drag a highlight box.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
        await tester.pumpAndSettle();
        await tester.dragFrom(
          canvasRect.topLeft + const Offset(300, 160),
          const Offset(150, 70),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('1 blackout · 1 highlight'), findsOneWidget);

        // 4. Undo removes highlight, Redo brings it back.
        await tester.tap(find.byKey(const ValueKey('screenshot-editor-undo')));
        await tester.pumpAndSettle();
        expect(find.textContaining('1 blackout · 320×200px'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('screenshot-editor-redo')));
        await tester.pumpAndSettle();
        expect(find.textContaining('1 blackout · 1 highlight'), findsOneWidget);

        // 5. Clear removes both, then Redo restores cleanly.
        await tester.tap(find.byKey(const ValueKey('screenshot-editor-clear')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('No edits — raw pane capture'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('screenshot-editor-redo')));
        await tester.tap(find.byKey(const ValueKey('screenshot-editor-redo')));
        await tester.pumpAndSettle();
        expect(find.textContaining('1 blackout · 1 highlight'), findsOneWidget);

        // 6. Save PNG pops dialog with both annotations in draw order.
        await tester.tap(find.byKey(const ValueKey('screenshot-editor-save')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('fterm-screenshot-editor')),
          findsNothing,
        );
        final saved = readResult();
        expect(saved, isNotNull);
        expect(saved!.action, equals(ScreenshotEditorAction.savePng));
        expect(saved.annotations, hasLength(2));
        expect(
          saved.annotations[0].tool,
          equals(ScreenshotAnnotationTool.redact),
        );
        expect(
          saved.annotations[1].tool,
          equals(ScreenshotAnnotationTool.highlight),
        );

        // 7. Re-open and cancel via Escape returns null.
        await tester.tap(find.byKey(const ValueKey('open-editor')));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(readResult(), isNull);
      },
    );

    testWidgets(
      'allows dragging from outside image bounds, crops on release, repaints mid-drag tool switch, and cancels mid-drag on Escape',
      (tester) async {
        final image = await tester.runAsync(
          () => _createSolidImage(100, 400, const Color(0xFF1E293B)),
        );
        addTearDown(() => image!.dispose());

        final (:canvasRect, :readResult) = await _mountAndOpenEditor(
          tester,
          image: image!,
        );

        // 1. Start far outside left edge, switch tool mid-drag via 'H' ->
        // shouldRepaint returns true and release crops left edge to 0.0.
        final outsideLeftStart = Offset(
          canvasRect.left + 8,
          canvasRect.top + 80,
        );
        final insideCenterEnd = Offset(
          canvasRect.center.dx,
          canvasRect.top + 220,
        );
        final gesture = await tester.startGesture(outsideLeftStart);
        await gesture.moveTo(insideCenterEnd);
        await tester.pump();
        final painterBefore = _readEditorCanvasPainter(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
        await tester.pump();
        final painterAfter = _readEditorCanvasPainter(tester);
        expect(painterAfter.shouldRepaint(painterBefore), isTrue);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.textContaining('1 highlight'), findsOneWidget);

        // 2. Mid-drag Escape cancels the active draft without closing dialog.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
        await tester.pump();
        final cancelGesture = await tester.startGesture(
          canvasRect.topLeft + const Offset(4, 4),
        );
        await cancelGesture.moveTo(canvasRect.center);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await cancelGesture.up();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('fterm-screenshot-editor')),
          findsOneWidget,
        );
        expect(find.textContaining('1 highlight · 100×400px'), findsOneWidget);

        // 3. Drag completely outside the image (left gutter only) is discarded.
        await tester.dragFrom(
          Offset(canvasRect.left + 8, canvasRect.top + 100),
          const Offset(30, 80),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('1 highlight · 100×400px'), findsOneWidget);

        // 4. Drag across both outer gutters crops cleanly to [0.0, 1.0].
        final fullSpan = await tester.startGesture(
          canvasRect.topLeft + const Offset(4, 4),
        );
        await fullSpan.moveTo(canvasRect.bottomRight - const Offset(4, 4));
        await tester.pump();
        await fullSpan.up();
        await tester.pumpAndSettle();
        expect(find.textContaining('1 blackout · 1 highlight'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('screenshot-editor-save')));
        await tester.pumpAndSettle();
        final saved = readResult();
        expect(saved, isNotNull);
        expect(saved!.action, equals(ScreenshotEditorAction.savePng));
        expect(saved.annotations, hasLength(2));
        expect(
          saved.annotations[0].tool,
          equals(ScreenshotAnnotationTool.highlight),
        );
        expect(saved.annotations[0].normalizedRect.left, equals(0.0));
        expect(saved.annotations[0].normalizedRect.right, greaterThan(0.3));
        expect(saved.annotations[0].normalizedRect.right, lessThan(0.7));
        expect(
          saved.annotations[1].tool,
          equals(ScreenshotAnnotationTool.redact),
        );
        expect(
          saved.annotations[1].normalizedRect,
          equals(const Rect.fromLTRB(0.0, 0.0, 1.0, 1.0)),
        );
      },
    );

    testWidgets(
      'clones ui.Image handle so caller disposing on Cancel never crashes dialog exit animation',
      (tester) async {
        final image = await tester.runAsync(
          () => _createSolidImage(200, 120, const Color(0xFF1E293B)),
        );
        await _mountAndOpenEditor(
          tester,
          image: image!,
          disposeCallerImageOnClose: true,
        );

        await tester.tap(
          find.byKey(const ValueKey('screenshot-editor-cancel')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('fterm-screenshot-editor')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Copy Image button in editor footer returns copyToClipboard action with annotations',
      (tester) async {
        final image = await tester.runAsync(
          () => _createSolidImage(320, 200, const Color(0xFF1E293B)),
        );
        addTearDown(() => image!.dispose());

        final (:canvasRect, :readResult) = await _mountAndOpenEditor(
          tester,
          image: image!,
        );
        expectNoMaterialControls(
          find.byKey(const ValueKey('fterm-screenshot-editor')),
          context: 'screenshot editor',
        );
        await tester.dragFrom(
          canvasRect.center - const Offset(50, 30),
          const Offset(100, 60),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('screenshot-editor-copy')));
        await tester.pumpAndSettle();
        final result = readResult();
        expect(result, isNotNull);
        expect(result!.action, equals(ScreenshotEditorAction.copyToClipboard));
        expect(result.annotations, hasLength(1));
      },
    );
  });
}
