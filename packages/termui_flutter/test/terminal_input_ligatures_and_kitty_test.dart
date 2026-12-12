import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' hide Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:termui/terminal/terminal.dart' as term;
import 'package:termui/ui/buffer.dart';
import 'package:termui/ui/color.dart' as tui_color;
import 'package:termui/ui/style.dart';
import 'package:termui/ui/widgets/core/geometry.dart' as tui_geom;
import 'package:termui/ui/widgets/display/kitty_image.dart';
// ignore: implementation_imports
import 'package:termui_flutter/src/rendering/painter.dart';
// ignore: implementation_imports
import 'package:termui_flutter/src/terminal.dart';
import 'package:termui_flutter/termui_flutter.dart';

Widget _testApp({required Widget home}) => WidgetsApp(
  color: const ui.Color(0xFF000000),
  pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
    settings: settings,
    pageBuilder: (context, _, _) => builder(context),
  ),
  home: home,
);

final class _TestTerminalService implements TerminalService {
  int screenshotCount = 0;
  int getClipboardCount = 0;
  String? clipboardText = 'clip';

  @override
  Future<String?> saveScreenshot(String basename, Uint8List bytes) async {
    screenshotCount++;
    return basename;
  }

  @override
  Future<void> setClipboard(String text) async {
    clipboardText = text;
  }

  @override
  Future<String?> getClipboard() async {
    getClipboardCount++;
    return clipboardText;
  }

  @override
  Future<bool> openUrl(String url) async => true;
}

Future<Uint8List> _createSolidPngBytes(
  int width,
  int height,
  ui.Color color,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return byteData!.buffer.asUint8List();
}

bool _hasCellColor(
  Uint8List rgba,
  int imageWidth,
  int imageHeight,
  double cellWidth,
  double cellHeight,
  int col,
  int r,
  int g,
  int b,
) {
  final x0 = (col * cellWidth).floor().clamp(0, imageWidth);
  final x1 = ((col + 1) * cellWidth).ceil().clamp(0, imageWidth);
  final y1 = cellHeight.ceil().clamp(0, imageHeight);
  for (var y = 0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final idx = (y * imageWidth + x) * 4;
      if (rgba[idx + 3] > 0 &&
          rgba[idx] == r &&
          rgba[idx + 1] == g &&
          rgba[idx + 2] == b) {
        return true;
      }
    }
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('[H1] Key release gating & Kitty keyboard protocol', () {
    test('tracks Kitty keyboard CSI > / < / = u flags and explicit toggle', () {
      final terminal = FlutterTerminal();
      addTearDown(terminal.dispose);

      expect(terminal.reportKeyReleaseEvents, isFalse);

      // Push flags = 2 (report event types)
      terminal.backend.write('\x1b[>2u');
      expect(terminal.reportKeyReleaseEvents, isTrue);

      // Push flags = 1 (disambiguate only, bit 2 cleared)
      terminal.backend.write('\x1b[>1u');
      expect(terminal.reportKeyReleaseEvents, isFalse);

      // Pop 1 entry -> restores flags = 2
      terminal.backend.write('\x1b[<u');
      expect(terminal.reportKeyReleaseEvents, isTrue);

      // Modify mode 3 (clear bit 2): CSI = 2 ; 3 u
      terminal.backend.write('\x1b[=2;3u');
      expect(terminal.reportKeyReleaseEvents, isFalse);

      // Modify mode 2 (OR bit 2): CSI = 2 ; 2 u
      terminal.backend.write('\x1b[=2;2u');
      expect(terminal.reportKeyReleaseEvents, isTrue);

      // Set mode 1: CSI = 0 ; 1 u
      terminal.backend.write('\x1b[=0;1u');
      expect(terminal.reportKeyReleaseEvents, isFalse);

      // Mask to 5 bits (0x1F) and reset on RIS (\x1bc) and DECSTR (\x1b[!p)
      terminal.backend.write('\x1b[>63u');
      expect(terminal.kittyKeyboardFlags, equals(0x1F));
      terminal.backend.write('\x1bc');
      expect(terminal.kittyKeyboardFlags, equals(0));
      expect(terminal.reportKeyReleaseEvents, isFalse);

      terminal.backend.write('\x1b[=95;1u');
      expect(terminal.kittyKeyboardFlags, equals(0x1F));
      terminal.backend.write('\x1b[!p');
      expect(terminal.kittyKeyboardFlags, equals(0));

      // Explicit override
      terminal.setReportKeyReleaseEvents(true);
      expect(terminal.reportKeyReleaseEvents, isTrue);
      terminal.setReportKeyReleaseEvents(false);
      expect(terminal.reportKeyReleaseEvents, isFalse);
    });

    testWidgets(
      'ignores KeyUpEvent by default and emits release only when enabled without running host shortcuts',
      (tester) async {
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        final service = _TestTerminalService();
        final events = <term.InputEvent>[];
        final sub = terminal.events.listen(events.add);
        addTearDown(sub.cancel);

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 400,
              height: 300,
              child: Terminal(
                terminal: terminal,
                service: service,
                onRun: (_, _) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final focusFinder = find.descendant(
          of: find.byType(Terminal),
          matching: find.byType(Focus),
        );
        tester.widget<Focus>(focusFinder).focusNode?.requestFocus();
        await tester.pump();

        // Default: KeyDown + KeyUp produces ONLY a single press event.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.pump();
        expect(events.whereType<term.KeyEvent>().length, equals(1));
        expect(
          events.whereType<term.KeyEvent>().single.eventType,
          equals(term.KeyEventType.press),
        );

        // Enable Kitty key release reporting via CSI > 2 u
        events.clear();
        terminal.backend.write('\x1b[>2u');
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.pump();
        final keyEvents = events.whereType<term.KeyEvent>().toList();
        expect(keyEvents.length, equals(2));
        expect(keyEvents[0].eventType, equals(term.KeyEventType.press));
        expect(keyEvents[1].eventType, equals(term.KeyEventType.release));

        // Even with release events enabled, Shift+Insert only pastes ONCE (on down, NOT up).
        final beforePasteCount = service.getClipboardCount;
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.insert);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(service.getClipboardCount - beforePasteCount, equals(1));

        // Unshifted Control+O across C0 ('\x0f'), CapsLock ('O'), and lowercase ('o')
        // emits normalized KeyEvent('o', modifiers: {control}); Control+Shift+O populates shiftedCodepoint 79.
        terminal.backend.write('\x1b[=0;1u');
        for (final ch in const ['\x0f', 'O', 'o']) {
          events.clear();
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyO, character: ch);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
          expect(
            events.whereType<term.KeyEvent>().single,
            equals(
              const term.KeyEvent(
                'o',
                term.KeyType.character,
                modifiers: {term.Modifier.control},
              ),
            ),
          );
        }

        events.clear();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyO, character: '\x0f');
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(
          events.whereType<term.KeyEvent>().single,
          equals(
            const term.KeyEvent(
              'o',
              term.KeyType.character,
              modifiers: {term.Modifier.control, term.Modifier.shift},
              shiftedCodepoint: 79,
            ),
          ),
        );

        // AltGr (Control+Alt) composed characters must NOT be overwritten by keyLabel.
        for (final (key, composed) in const [
          (LogicalKeyboardKey.keyQ, '@'),
          (LogicalKeyboardKey.keyO, 'ó'),
        ]) {
          events.clear();
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.altRight);
          await tester.sendKeyEvent(key, character: composed);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.altRight);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
          expect(
            events.whereType<term.KeyEvent>().single,
            equals(
              term.KeyEvent(
                composed,
                term.KeyType.character,
                modifiers: const {term.Modifier.control, term.Modifier.alt},
              ),
            ),
          );
        }

        // Shift+<letter> release (KeyUpEvent has null character) keeps shiftedCodepoint.
        terminal.backend.write('\x1b[=2;1u');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyO, character: 'O');
        events.clear();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyO);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(
          events.whereType<term.KeyEvent>().single,
          equals(
            const term.KeyEvent(
              'o',
              term.KeyType.character,
              modifiers: {term.Modifier.shift},
              eventType: term.KeyEventType.release,
              shiftedCodepoint: 79,
            ),
          ),
        );
      },
    );
  });

  group('[L4] & Phase 4/5: Ligature controls & MouseEvent pixelX/pixelY', () {
    testWidgets(
      'toggleLigatures works, caller terminal is not mutated in initState, and widget enableLigatures is non-sticky',
      (tester) async {
        final callerTerminal = FlutterTerminal(enableLigatures: false);
        addTearDown(callerTerminal.dispose);

        var widgetEnableLigatures = true;
        late StateSetter rebuildHost;

        await tester.pumpWidget(
          _testApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                rebuildHost = setState;
                return SizedBox(
                  width: 400,
                  height: 300,
                  child: Terminal(
                    terminal: callerTerminal,
                    enableLigatures: widgetEnableLigatures,
                    onRun: (_, drawFrame) async {
                      drawFrame(Buffer(10, 2));
                    },
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Caller-supplied terminal must NOT have been mutated in initState!
        expect(callerTerminal.enableLigatures, isFalse);

        CustomPaint paintWidget() => tester.widget<CustomPaint>(
          find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          ),
        );

        expect(
          (paintWidget().painter! as TuiAtlasPainter).enableLigatures,
          isTrue,
        );

        // Rebuilding Terminal(enableLigatures: true -> false) must turn ligatures off!
        rebuildHost(() {
          widgetEnableLigatures = false;
        });
        await tester.pump();
        expect(
          (paintWidget().painter! as TuiAtlasPainter).enableLigatures,
          isFalse,
        );

        // Runtime toggleLigatures() flips ligatures dynamically.
        callerTerminal.toggleLigatures();
        await tester.pumpAndSettle();
        expect(callerTerminal.enableLigatures, isTrue);
        expect(
          (paintWidget().painter! as TuiAtlasPainter).enableLigatures,
          isTrue,
        );

        callerTerminal.toggleLigatures();
        await tester.pumpAndSettle();
        expect(callerTerminal.enableLigatures, isFalse);
        expect(
          (paintWidget().painter! as TuiAtlasPainter).enableLigatures,
          isFalse,
        );
      },
    );

    testWidgets('populates 1-based physical pixelX and pixelY on MouseEvent', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1.5;
      addTearDown(tester.view.resetDevicePixelRatio);

      final terminal = FlutterTerminal();
      addTearDown(terminal.dispose);
      final mouseEvents = <term.MouseEvent>[];
      final sub = terminal.events.listen((e) {
        if (e is term.MouseEvent) mouseEvents.add(e);
      });
      addTearDown(sub.cancel);

      await tester.pumpWidget(
        _testApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: 300,
              child: Terminal(
                terminal: terminal,
                onRun: (_, drawFrame) async {
                  drawFrame(Buffer(20, 10));
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final customPaintFinder = find.descendant(
        of: find.byType(PrivateTuiView),
        matching: find.byType(CustomPaint),
      );
      final painter =
          tester.widget<CustomPaint>(customPaintFinder).painter!
              as TuiAtlasPainter;
      final topLeft = tester.getTopLeft(customPaintFinder) + painter.gridOffset;
      final gesture = await tester.startGesture(
        topLeft + const Offset(23.7, 41.2),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      // Drag well past the right/bottom edge to verify physical pixel clamping.
      await gesture.moveTo(topLeft + const Offset(9999, 9999));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(mouseEvents, isNotEmpty);
      // 23.7 * 1.5 = 35.55 -> floor 35 + 1 = 36; 41.2 * 1.5 = 61.8 -> floor 61 + 1 = 62
      expect(mouseEvents.first.pixelX, equals(36));
      expect(mouseEvents.first.pixelY, equals(62));

      final (exactCellW, exactCellH) = terminal.exactCellPixelSize;
      final maxPhysX = (terminal.backend.size.x * exactCellW).round();
      final maxPhysY = (terminal.backend.size.y * exactCellH).round();
      final dragEvent = mouseEvents.firstWhere(
        (e) => e.type == term.MouseEventType.drag,
      );
      expect(dragEvent.pixelX, equals(maxPhysX));
      expect(dragEvent.pixelY, equals(maxPhysY));

      // Verify PointerScrollEvent also reports 1-based physical pixel coordinates.
      mouseEvents.clear();
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: topLeft + const Offset(23.7, 41.2),
          scrollDelta: const Offset(0, 60),
        ),
      );
      await tester.pump();
      final wheelEvent = mouseEvents.firstWhere(
        (e) => e.button == term.MouseButton.wheelDown,
      );
      expect(wheelEvent.pixelX, equals(36));
      expect(wheelEvent.pixelY, equals(62));
    });

    testWidgets(
      'onViewportSizeChanged and FlutterTerminal cellPixelSize report physical cell pixels and update on DPR change',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);

        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        final atlasController = GlyphAtlasController(
          fontSize: 14.0,
          devicePixelRatio: 1.0,
        );
        addTearDown(atlasController.dispose);
        final reports = <({int cols, int rows, double cellW, double cellH})>[];
        final buffer = Buffer(40, 20);

        await tester.pumpWidget(
          _testApp(
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 400,
                height: 300,
                child: TerminalSurface(
                  terminal: terminal,
                  atlasController: atlasController,
                  buffer: buffer,
                  onViewportSizeChanged: (cols, rows, cellW, cellH) =>
                      reports.add((
                        cols: cols,
                        rows: rows,
                        cellW: cellW,
                        cellH: cellH,
                      )),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(reports, isNotEmpty);
        final dpr1 = reports.last;
        expect(
          atlasController.exactCellPixelSize,
          equals((dpr1.cellW, dpr1.cellH)),
        );
        expect(
          atlasController.cellPixelSize,
          equals((dpr1.cellW.round(), dpr1.cellH.round())),
        );
        expect(terminal.exactCellPixelSize, equals((dpr1.cellW, dpr1.cellH)));
        expect(
          terminal.cellPixelSize,
          equals((dpr1.cellW.round(), dpr1.cellH.round())),
        );

        // Switching to 2.0x DPR without rebuilding the widget tree updates
        // onViewportSizeChanged, GlyphAtlasController, and FlutterTerminal physical cell metrics.
        tester.view.devicePixelRatio = 2.0;
        await tester.pumpAndSettle();
        final dpr2 = reports.last;

        expect(dpr2.cellW, closeTo(dpr1.cellW * 2.0, 2.0));
        expect(dpr2.cellH, closeTo(dpr1.cellH * 2.0, 2.0));
        expect(
          atlasController.exactCellPixelSize,
          equals((dpr2.cellW, dpr2.cellH)),
        );
        expect(
          atlasController.cellPixelSize,
          equals((dpr2.cellW.round(), dpr2.cellH.round())),
        );
        expect(terminal.exactCellPixelSize, equals((dpr2.cellW, dpr2.cellH)));
        expect(
          terminal.cellPixelSize,
          equals((dpr2.cellW.round(), dpr2.cellH.round())),
        );
      },
    );
  });

  group('[M7] & Phase 4: GlyphStyleVariant, pre-baked ligatures, lazy variants', () {
    test('GlyphAtlas pre-bakes 19 ligatures across 4 GlyphStyleVariants and addStyledGlyphs allocates lazily', () async {
      expect(
        GlyphStyleVariant.fromFlags(isBold: false, isItalic: false),
        equals(GlyphStyleVariant.regular),
      );
      expect(
        GlyphStyleVariant.fromFlags(isBold: true, isItalic: false),
        equals(GlyphStyleVariant.bold),
      );
      expect(
        GlyphStyleVariant.fromFlags(isBold: false, isItalic: true),
        equals(GlyphStyleVariant.italic),
      );
      expect(
        GlyphStyleVariant.fromFlags(isBold: true, isItalic: true),
        equals(GlyphStyleVariant.boldItalic),
      );

      final atlas = await GlyphAtlasGenerator.generate(
        fontSize: 14.0,
        fontFamily: 'Roboto Mono',
      );
      addTearDown(atlas.image.dispose);

      const expectedLigatures = [
        '->',
        '=>',
        '!=',
        '==',
        '<=',
        '>=',
        '===',
        '!==',
        '::',
        '|>',
        '&&',
        '||',
        '++',
        '--',
        '//',
        '??',
        '?.',
        '..',
        '...',
      ];
      for (final lig in expectedLigatures) {
        for (final variant in GlyphStyleVariant.values) {
          final rect = atlas.styledCharRects[(lig, variant)];
          expect(
            rect,
            isNotNull,
            reason: 'Missing pre-baked ligature $lig ($variant)',
          );
          expect(
            rect!.width,
            closeTo(
              lig.length * atlas.cellWidth * atlas.devicePixelRatio,
              0.01,
            ),
          );
          expect(
            atlas.rectFor(
              lig,
              isBold: variant.isBold,
              isItalic: variant.isItalic,
            ),
            equals(rect),
          );
        }
      }

      // Lazy dynamic CJK variant allocation: adding regular '漢' (wide = 2 cols)
      // advances nextGridIndex by at most 3 (2 + at most 1 wrap alignment), NOT 8!
      final beforeIdx = atlas.nextGridIndex;
      final cjkAtlas = await atlas.addStyledGlyphs(const [
        ('漢', GlyphStyleVariant.regular),
      ]);
      addTearDown(cjkAtlas.image.dispose);

      expect(cjkAtlas.nextGridIndex - beforeIdx, lessThanOrEqualTo(3));
      expect(
        cjkAtlas.styledCharRects.containsKey(('漢', GlyphStyleVariant.regular)),
        isTrue,
      );
      expect(
        cjkAtlas.styledCharRects.containsKey(('漢', GlyphStyleVariant.bold)),
        isFalse,
      );
    });
  });

  group(
    '[H7] & [MEDIUM-4]: Hidden ligatures, LRU cap, and font resize disposal',
    () {
      test('Modifier.hidden ligatures draw zero fg pixels when unselected and reveal when selected', () async {
        final atlas = await GlyphAtlasGenerator.generate(
          fontSize: 16.0,
          fontFamily: 'Roboto Mono',
        );
        addTearDown(atlas.image.dispose);

        final buffer = Buffer(12, 1)
          ..writeString(
            0,
            0,
            '==',
            const Style(
              foreground: tui_color.Color(255, 128, 0),
              modifiers: Modifier.hidden,
            ),
          )
          ..writeString(
            3,
            0,
            '->',
            const Style(
              foreground: tui_color.Color(255, 128, 0),
              modifiers: Modifier.hidden,
            ),
          )
          ..writeString(
            6,
            0,
            '<!--',
            const Style(
              foreground: tui_color.Color(255, 128, 0),
              modifiers: Modifier.hidden,
            ),
          );

        final w = (12 * atlas.cellWidth).ceil();
        final h = atlas.cellHeight.ceil();
        final ligaturePainters =
            <(String, bool, bool, ui.Color), TextPainter>{};

        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        TuiAtlasPainter(
          buffer: buffer,
          atlas: atlas,
          fontFamily: 'Roboto Mono',
          fallbackPainters: const {},
          ligaturePainters: ligaturePainters,
          enableLigatures: true,
          onMissingGlyphs: null,
        ).paint(canvas, Size(w.toDouble(), h.toDouble()));
        final pic = recorder.endRecording();
        final img = await pic.toImage(w, h);
        pic.dispose();
        addTearDown(img.dispose);
        final rgba = (await img.toByteData())!.buffer.asUint8List();

        expect(ligaturePainters, isEmpty);
        for (var col = 0; col < 10; col++) {
          expect(
            _hasCellColor(
              rgba,
              w,
              h,
              atlas.cellWidth,
              atlas.cellHeight,
              col,
              255,
              128,
              0,
            ),
            isFalse,
            reason: 'Hidden ligature col $col must not render foreground',
          );
        }

        // Now select cols 0..1 ('==') and verify white glyph pixels appear!
        final selRecorder = ui.PictureRecorder();
        final selCanvas = Canvas(selRecorder);
        TuiAtlasPainter(
          buffer: buffer,
          atlas: atlas,
          fontFamily: 'Roboto Mono',
          fallbackPainters: const {},
          ligaturePainters: ligaturePainters,
          enableLigatures: true,
          onMissingGlyphs: null,
          selectionStart: const math.Point(0, 0),
          selectionEnd: const math.Point(1, 0),
        ).paint(selCanvas, Size(w.toDouble(), h.toDouble()));
        final selPic = selRecorder.endRecording();
        final selImg = await selPic.toImage(w, h);
        selPic.dispose();
        addTearDown(selImg.dispose);
        final selRgba = (await selImg.toByteData())!.buffer.asUint8List();

        final revealed =
            _hasCellColor(
              selRgba,
              w,
              h,
              atlas.cellWidth,
              atlas.cellHeight,
              0,
              255,
              255,
              255,
            ) ||
            _hasCellColor(
              selRgba,
              w,
              h,
              atlas.cellWidth,
              atlas.cellHeight,
              1,
              255,
              255,
              255,
            );
        expect(revealed, isTrue);
      });

      test('fallback ligaturePainters caps at 128 entries and disposes on font-size change', () async {
        final emptyAtlas = await GlyphAtlasGenerator.generateEmpty(
          fontSize: 14.0,
          fontFamily: 'Roboto Mono',
        );
        addTearDown(emptyAtlas.image.dispose);

        final ligaturePainters =
            <(String, bool, bool, ui.Color), TextPainter>{};
        final buffer = Buffer(4, 1);
        for (var i = 0; i < 150; i++) {
          buffer.writeString(
            0,
            0,
            '<!--',
            Style(foreground: tui_color.Color(i, (i * 3) & 0xFF, 128)),
          );
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          TuiAtlasPainter(
            buffer: buffer,
            atlas: emptyAtlas,
            fontFamily: 'Roboto Mono',
            fallbackPainters: const {},
            ligaturePainters: ligaturePainters,
            enableLigatures: true,
            onMissingGlyphs: null,
          ).paint(
            canvas,
            Size(4 * emptyAtlas.cellWidth, emptyAtlas.cellHeight),
          );
          recorder.endRecording().dispose();
        }

        expect(ligaturePainters.length, equals(128));
        for (final p in ligaturePainters.values) {
          p.dispose();
        }
      });

      testWidgets(
        'PrivateTuiViewState disposes and clears fallback ligaturePainters on font resize',
        (tester) async {
          final terminal = FlutterTerminal(
            initialFontSize: 14.0,
            enableLigatures: true,
          );
          addTearDown(terminal.dispose);
          late void Function(Buffer) drawFrame;

          await tester.pumpWidget(
            _testApp(
              home: SizedBox(
                width: 400,
                height: 300,
                child: Terminal(
                  terminal: terminal,
                  enableLigatures: true,
                  onRun: (_, onDraw) async {
                    drawFrame = onDraw;
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // '<!--' is a 4-char ligature not in the 19 pre-baked ligatures -> uses _ligaturePainters
          final buf = Buffer(10, 2)
            ..writeString(
              0,
              0,
              '<!--',
              const Style(foreground: tui_color.Color(10, 200, 100)),
            );
          drawFrame(buf);
          await tester.pumpAndSettle();

          CustomPaint paintWidget() => tester.widget<CustomPaint>(
            find.descendant(
              of: find.byType(PrivateTuiView),
              matching: find.byType(CustomPaint),
            ),
          );

          final paintersBefore =
              (paintWidget().painter! as TuiAtlasPainter).ligaturePainters;
          expect(paintersBefore, isNotEmpty);
          final oldPainterRef = paintersBefore.values.first;

          // Change font size -> _recreateAtlas() must dispose & clear _ligaturePainters
          terminal.setFontSize(18.0);
          await tester.pumpAndSettle();

          // After font size change, oldPainterRef was disposed (debugAssertNotDisposed or replaced)
          final paintersAfter =
              (paintWidget().painter! as TuiAtlasPainter).ligaturePainters;
          expect(
            paintersAfter.values.any((p) => identical(p, oldPainterRef)),
            isFalse,
          );
        },
      );
    },
  );

  group('[HIGH-2 / L5], [MEDIUM-1], [H6]: Kitty PNG f=100, 32-bit IDs, scoped registries', () {
    test('TuiAtlasPainter resolves 32-bit imageIds and scoped Buffer.registerKittyRegistry without collision', () async {
      final atlas = await GlyphAtlasGenerator.generate(
        fontSize: 16.0,
        fontFamily: 'Roboto Mono',
      );
      addTearDown(atlas.image.dispose);

      // Test 1: 32-bit imageIds sharing low 24 bits (0x01000005 vs 0x02000005)
      final registry32 = KittyImageRegistry();
      final redData = KittyImageData(
        imageId: 0x01000005,
        pixelWidth: 1,
        pixelHeight: 1,
        rgbaPixels: Uint8List.fromList([255, 0, 0, 255]),
        gridCols: 1,
        gridRows: 1,
      );
      final greenData = KittyImageData(
        imageId: 0x02000005,
        pixelWidth: 1,
        pixelHeight: 1,
        rgbaPixels: Uint8List.fromList([0, 255, 0, 255]),
        gridCols: 1,
        gridRows: 1,
      );
      registry32.registerImage(redData);
      registry32.registerImage(greenData);

      // Test 2: Two scoped panes BOTH using imageId = 1 with distinct colors (blue vs yellow)
      final leftRegistry = KittyImageRegistry()
        ..registerImage(
          KittyImageData(
            imageId: 1,
            pixelWidth: 1,
            pixelHeight: 1,
            rgbaPixels: Uint8List.fromList([0, 0, 255, 255]),
            gridCols: 1,
            gridRows: 1,
          ),
        );
      final rightRegistry = KittyImageRegistry()
        ..registerImage(
          KittyImageData(
            imageId: 1,
            pixelWidth: 1,
            pixelHeight: 1,
            rgbaPixels: Uint8List.fromList([255, 255, 0, 255]),
            gridCols: 1,
            gridRows: 1,
          ),
        );

      final buffer = Buffer(4, 1)
        ..registerKittyRegistry(const tui_geom.Rect(0, 0, 2, 1), registry32)
        ..registerKittyRegistry(const tui_geom.Rect(2, 0, 1, 1), leftRegistry)
        ..registerKittyRegistry(const tui_geom.Rect(3, 0, 1, 1), rightRegistry);

      // Col 0: 0x01000005 (msb=1, low24=5 -> red)
      buffer.setAttributes(
        0,
        0,
        char: kittyPlaceholderCell(0, 0, imageIdMsb: 1),
        fg: 0xFF000005,
        bg: 0xFF000000,
        modifiers: Modifier.kittyPlaceholder,
      );
      // Col 1: 0x02000005 (msb=2, low24=5 -> green)
      buffer.setAttributes(
        1,
        0,
        char: kittyPlaceholderCell(0, 0, imageIdMsb: 2),
        fg: 0xFF000005,
        bg: 0xFF000000,
        modifiers: Modifier.kittyPlaceholder,
      );
      // Col 2: left pane imageId = 1 -> blue
      buffer.setAttributes(
        2,
        0,
        char: kittyPlaceholderCell(0, 0),
        fg: 0xFF000001,
        bg: 0xFF000000,
        modifiers: Modifier.kittyPlaceholder,
      );
      // Col 3: right pane imageId = 1 -> yellow
      buffer.setAttributes(
        3,
        0,
        char: kittyPlaceholderCell(0, 0),
        fg: 0xFF000001,
        bg: 0xFF000000,
        modifiers: Modifier.kittyPlaceholder,
      );

      final w = (4 * atlas.cellWidth).ceil();
      final h = atlas.cellHeight.ceil();
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      TuiAtlasPainter(
        buffer: buffer,
        atlas: atlas,
        fontFamily: 'Roboto Mono',
        fallbackPainters: const {},
        onMissingGlyphs: null,
      ).paint(canvas, Size(w.toDouble(), h.toDouble()));
      final pic = recorder.endRecording();
      final img = await pic.toImage(w, h);
      pic.dispose();
      addTearDown(img.dispose);
      final rgba = (await img.toByteData())!.buffer.asUint8List();

      expect(
        _hasCellColor(
          rgba,
          w,
          h,
          atlas.cellWidth,
          atlas.cellHeight,
          0,
          255,
          0,
          0,
        ),
        isTrue,
      );
      expect(
        _hasCellColor(
          rgba,
          w,
          h,
          atlas.cellWidth,
          atlas.cellHeight,
          1,
          0,
          255,
          0,
        ),
        isTrue,
      );
      expect(
        _hasCellColor(
          rgba,
          w,
          h,
          atlas.cellWidth,
          atlas.cellHeight,
          2,
          0,
          0,
          255,
        ),
        isTrue,
      );
      expect(
        _hasCellColor(
          rgba,
          w,
          h,
          atlas.cellWidth,
          atlas.cellHeight,
          3,
          255,
          255,
          0,
        ),
        isTrue,
      );
    });

    testWidgets(
      'decodes f=100 PNG KittyImageData via instantiateImageCodec and isolates scoped GPU images',
      (tester) async {
        late Uint8List pngCyan;
        late Uint8List pngMagenta;
        await tester.runAsync(() async {
          pngCyan = await _createSolidPngBytes(
            4,
            4,
            const ui.Color(0xFF00FFFF),
          );
          pngMagenta = await _createSolidPngBytes(
            4,
            4,
            const ui.Color(0xFFFF00FF),
          );
        });

        final paneA = KittyImageRegistry()
          ..registerImage(
            KittyImageData.fromPng(
              imageId: 1,
              pixelWidth: 4,
              pixelHeight: 4,
              pngBytes: pngCyan,
              gridCols: 1,
              gridRows: 1,
            ),
          );
        final paneB = KittyImageRegistry()
          ..registerImage(
            KittyImageData.fromPng(
              imageId: 1,
              pixelWidth: 4,
              pixelHeight: 4,
              pngBytes: pngMagenta,
              gridCols: 1,
              gridRows: 1,
            ),
          );

        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        late void Function(Buffer) drawFrame;

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: Terminal(
                terminal: terminal,
                onRun: (_, onDraw) async {
                  drawFrame = onDraw;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final buf = Buffer(4, 2)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 2, 2), paneA)
          ..registerKittyRegistry(const tui_geom.Rect(2, 0, 2, 2), paneB);
        buf.setAttributes(
          0,
          0,
          char: kittyPlaceholderCell(0, 0),
          fg: 0xFF000001,
          bg: 0xFF000000,
          modifiers: Modifier.kittyPlaceholder,
        );
        buf.setAttributes(
          2,
          0,
          char: kittyPlaceholderCell(0, 0),
          fg: 0xFF000001,
          bg: 0xFF000000,
          modifiers: Modifier.kittyPlaceholder,
        );

        drawFrame(buf);
        await tester.runAsync(() async {
          for (var i = 0; i < 30; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();

        final paintWidget = tester.widget<CustomPaint>(
          find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          ),
        );
        final activePainter = paintWidget.painter! as TuiAtlasPainter;
        final dataA = paneA.lookupImage(1)!;
        final dataB = paneB.lookupImage(1)!;

        // Both distinct PNG KittyImageData instances with imageId == 1 must be decoded and cached!
        expect(activePainter.kittyImages[dataA], isNotNull);
        expect(activePainter.kittyImages[dataB], isNotNull);
        expect(
          identical(
            activePainter.kittyImages[dataA],
            activePainter.kittyImages[dataB],
          ),
          isFalse,
        );

        // Verify painting with those decoded GPU PNG textures renders both cyan and magenta!
        final w = (4 * activePainter.atlas.cellWidth).ceil();
        final h = (2 * activePainter.atlas.cellHeight).ceil();
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        activePainter.paint(canvas, Size(w.toDouble(), h.toDouble()));
        final pic = recorder.endRecording();
        late Uint8List rgba;
        await tester.runAsync(() async {
          final img = await pic.toImage(w, h);
          pic.dispose();
          rgba = (await img.toByteData())!.buffer.asUint8List();
          img.dispose();
        });

        expect(
          _hasCellColor(
            rgba,
            w,
            h,
            activePainter.atlas.cellWidth,
            activePainter.atlas.cellHeight,
            0,
            0,
            255,
            255,
          ),
          isTrue,
        );
        expect(
          _hasCellColor(
            rgba,
            w,
            h,
            activePainter.atlas.cellWidth,
            activePainter.atlas.cellHeight,
            2,
            255,
            0,
            255,
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'skips CPU decodedRgbaPixels retention for f=100 PNGs on Linux while keeping it on Windows',
      (tester) async {
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        late Uint8List pngBytes;
        await tester.runAsync(() async {
          pngBytes = await _createSolidPngBytes(
            4,
            4,
            const ui.Color(0xFF33AA55),
          );
        });

        Future<TuiAtlasPainter> decodeOnPlatform(
          TargetPlatform platform,
          KittyImageData data,
        ) async {
          debugDefaultTargetPlatformOverride = platform;
          final registry = KittyImageRegistry()..registerImage(data);
          final terminal = FlutterTerminal();
          addTearDown(terminal.dispose);
          late void Function(Buffer) drawFrame;

          await tester.pumpWidget(
            _testApp(
              home: SizedBox(
                key: ValueKey<TargetPlatform>(platform),
                width: 300,
                height: 200,
                child: Terminal(
                  terminal: terminal,
                  onRun: (_, onDraw) async {
                    drawFrame = onDraw;
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final buf = Buffer(4, 2)
            ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 2), registry)
            ..setAttributes(
              0,
              0,
              char: kittyPlaceholderCell(0, 0),
              fg: 0xFF000000 | data.imageId,
              bg: 0xFF000000,
              modifiers: Modifier.kittyPlaceholder,
            );
          drawFrame(buf);
          final customPaintFinder = find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          );
          await tester.pump();
          for (var attempt = 0; attempt < 100; attempt++) {
            if (customPaintFinder.evaluate().isNotEmpty) {
              final paintWidget = tester.widget<CustomPaint>(customPaintFinder);
              final current = paintWidget.painter! as TuiAtlasPainter;
              if (current.kittyImages.containsKey(data)) break;
            }
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          await tester.pumpAndSettle();

          final paintWidget = tester.widget<CustomPaint>(
            find.descendant(
              of: find.byType(PrivateTuiView),
              matching: find.byType(CustomPaint),
            ),
          );
          return paintWidget.painter! as TuiAtlasPainter;
        }

        final linuxData = KittyImageData.fromPng(
          imageId: 11,
          pixelWidth: 4,
          pixelHeight: 4,
          pngBytes: pngBytes,
          gridCols: 1,
          gridRows: 1,
        );
        final linuxPainter = await decodeOnPlatform(
          TargetPlatform.linux,
          linuxData,
        );
        expect(linuxPainter.kittyImages[linuxData], isNotNull);
        expect(
          linuxPainter.kittyDecodedRgba,
          isEmpty,
          reason:
              'Linux uses zero-copy ui.Image wrapping and must not retain '
              'duplicate CPU RGBA buffers via decodeKittyPngToRgbaAsync.',
        );

        final windowsData = KittyImageData.fromPng(
          imageId: 12,
          pixelWidth: 4,
          pixelHeight: 4,
          pngBytes: pngBytes,
          gridCols: 1,
          gridRows: 1,
        );
        final windowsPainter = await decodeOnPlatform(
          TargetPlatform.windows,
          windowsData,
        );
        expect(windowsPainter.kittyImages[windowsData], isNotNull);
        expect(windowsPainter.kittyDecodedRgba[windowsData], hasLength(64));

        // Same platform policy applies to formatRgb24 raw decoding: Linux
        // skips retaining expandedRgba while Windows keeps it for host-visible
        // GPU texture uploads.
        final rgbBytes = Uint8List.fromList(
          List<int>.generate(4 * 4 * 3, (i) => (i * 17) & 0xFF),
        );
        final linuxRgb = KittyImageData(
          imageId: 21,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: rgbBytes,
          gridCols: 1,
          gridRows: 1,
          format: KittyImageData.formatRgb24,
        );
        final linuxRgbPainter = await decodeOnPlatform(
          TargetPlatform.linux,
          linuxRgb,
        );
        expect(linuxRgbPainter.kittyImages[linuxRgb], isNotNull);
        expect(linuxRgbPainter.kittyDecodedRgba, isEmpty);

        final windowsRgb = KittyImageData(
          imageId: 22,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: rgbBytes,
          gridCols: 1,
          gridRows: 1,
          format: KittyImageData.formatRgb24,
        );
        final windowsRgbPainter = await decodeOnPlatform(
          TargetPlatform.windows,
          windowsRgb,
        );
        expect(windowsRgbPainter.kittyImages[windowsRgb], isNotNull);
        expect(windowsRgbPainter.kittyDecodedRgba[windowsRgb], hasLength(64));
      },
    );

    testWidgets(
      'deduplicates intra-cell pointer motion unless ?1016 SGR-Pixels is active',
      (tester) async {
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        final mouseEvents = <term.MouseEvent>[];
        final sub = terminal.events.listen((e) {
          if (e is term.MouseEvent) mouseEvents.add(e);
        });
        addTearDown(sub.cancel);

        await tester.pumpWidget(
          _testApp(
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 400,
                height: 300,
                child: Terminal(
                  terminal: terminal,
                  onRun: (_, drawFrame) async {
                    drawFrame(Buffer(20, 10));
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final customPaintFinder = find.descendant(
          of: find.byType(PrivateTuiView),
          matching: find.byType(CustomPaint),
        );
        final painter =
            tester.widget<CustomPaint>(customPaintFinder).painter!
                as TuiAtlasPainter;
        final topLeft =
            tester.getTopLeft(customPaintFinder) + painter.gridOffset;

        // Default (?1016 off): intra-cell sub-pixel drags within cell (0,0) emit once on press + first drag, not per pixel!
        expect(terminal.reportPixelMouseEvents, isFalse);
        final gesture = await tester.startGesture(
          topLeft + const Offset(1.0, 2.0),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await gesture.moveTo(topLeft + const Offset(2.0, 2.0));
        await tester.pump();
        await gesture.moveTo(topLeft + const Offset(3.0, 2.0));
        await tester.pump();
        await gesture.up();
        await tester.pump();

        final dragCountDefault = mouseEvents
            .where((e) => e.type == term.MouseEventType.drag)
            .length;
        expect(dragCountDefault, lessThanOrEqualTo(1));

        // Enable ?1016 via DECSET sequence: every 1px drag emits a distinct MouseEvent.
        mouseEvents.clear();
        terminal.backend.write('\x1b[?1002;1016h');
        expect(terminal.reportPixelMouseEvents, isTrue);

        final gesturePx = await tester.startGesture(
          topLeft + const Offset(1.0, 2.0),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await gesturePx.moveTo(topLeft + const Offset(2.0, 2.0));
        await tester.pump();
        await gesturePx.moveTo(topLeft + const Offset(3.0, 2.0));
        await tester.pump();
        await gesturePx.up();
        await tester.pump();

        final dragEventsPx = mouseEvents
            .where((e) => e.type == term.MouseEventType.drag)
            .toList();
        final dpr = tester.view.devicePixelRatio;
        expect(dragEventsPx.length, equals(2));
        expect(dragEventsPx[0].pixelX, equals((2.0 * dpr).floor() + 1));
        expect(dragEventsPx[1].pixelX, equals((3.0 * dpr).floor() + 1));

        terminal.backend.write('\x1b[?1016l');
        expect(terminal.reportPixelMouseEvents, isFalse);
      },
    );

    testWidgets(
      'kittyImagesById retains previous GPU texture when KittyImageData version updates',
      (tester) async {
        late Uint8List pngCyan;
        late ui.Image gpuTex;
        late GlyphAtlas atlas;
        await tester.runAsync(() async {
          pngCyan = await _createSolidPngBytes(
            4,
            4,
            const ui.Color(0xFF00FFFF),
          );
          final codec = await ui.instantiateImageCodec(pngCyan);
          final frame = await codec.getNextFrame();
          gpuTex = frame.image;
          codec.dispose();
          atlas = await GlyphAtlasGenerator.generate(
            fontSize: 14.0,
            fontFamily: 'Roboto Mono',
          );
        });
        addTearDown(gpuTex.dispose);
        addTearDown(atlas.image.dispose);

        final registry = KittyImageRegistry()
          ..registerImage(
            KittyImageData.fromPng(
              imageId: 42,
              pixelWidth: 4,
              pixelHeight: 4,
              pngBytes: pngCyan,
              gridCols: 1,
              gridRows: 1,
            ),
          );
        final dataV1 = registry.lookupImage(42)!;
        final dataV2 = dataV1.copyWith(gridCols: 2, version: 2);
        registry.registerImage(dataV2);

        final buf = Buffer(4, 2)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 2), registry);
        buf.setAttributes(
          0,
          0,
          char: kittyPlaceholderCell(0, 0),
          fg: 0xFF00002A,
          bg: 0xFF000000,
          modifiers: Modifier.kittyPlaceholder,
        );
        buf.setAttributes(
          1,
          0,
          char: kittyPlaceholderCell(0, 1),
          fg: 0xFF00002A,
          bg: 0xFF000000,
          modifiers: Modifier.kittyPlaceholder,
        );

        // Simulate frame right after dataV2 was registered (before dataV2 is in kittyImages,
        // while kittyImagesById[(registry, 42)] still holds gpuTex).
        final painter = TuiAtlasPainter(
          buffer: buf,
          atlas: atlas,
          fontFamily: 'Roboto Mono',
          fallbackPainters: {},
          onMissingGlyphs: null,
          kittyImages: {dataV1: gpuTex},
          kittyImagesById: {(registry, 42): gpuTex},
        );
        final w = (4 * atlas.cellWidth).ceil();
        final h = (2 * atlas.cellHeight).ceil();
        final recorder = ui.PictureRecorder();
        painter.paint(Canvas(recorder), Size(w.toDouble(), h.toDouble()));
        final pic = recorder.endRecording();
        late Uint8List rgba;
        await tester.runAsync(() async {
          final img = await pic.toImage(w, h);
          pic.dispose();
          rgba = (await img.toByteData())!.buffer.asUint8List();
          img.dispose();
        });

        // PNG tile must render cyan from kittyImagesById[(global, 42)] instead of blanking!
        expect(
          _hasCellColor(
            rgba,
            w,
            h,
            atlas.cellWidth,
            atlas.cellHeight,
            0,
            0,
            255,
            255,
          ),
          isTrue,
        );

        // A separate pane registry with imageId 42 must NOT inherit global's texture!
        final otherPaneRegistry = KittyImageRegistry()..registerImage(dataV2);
        buf.registerKittyRegistry(
          const tui_geom.Rect(0, 0, 4, 2),
          otherPaneRegistry,
        );
        final isolatedRecorder = ui.PictureRecorder();
        painter.paint(
          Canvas(isolatedRecorder),
          Size(w.toDouble(), h.toDouble()),
        );
        final isolatedPic = isolatedRecorder.endRecording();
        late Uint8List isolatedRgba;
        await tester.runAsync(() async {
          final img = await isolatedPic.toImage(w, h);
          isolatedPic.dispose();
          isolatedRgba = (await img.toByteData())!.buffer.asUint8List();
          img.dispose();
        });
        expect(
          _hasCellColor(
            isolatedRgba,
            w,
            h,
            atlas.cellWidth,
            atlas.cellHeight,
            0,
            0,
            255,
            255,
          ),
          isFalse,
        );
      },
    );

    test('GlyphAtlas.addStyledGlyphs safely aborts without drawImage assertion if disposed mid-flight', () async {
      final atlas = await GlyphAtlasGenerator.generate(
        fontSize: 14.0,
        fontFamily: 'Roboto Mono',
      );
      final inFlight = atlas.addStyledGlyphs([
        ('A', GlyphStyleVariant.boldItalic),
      ]);
      atlas.dispose();
      final returned = await inFlight;
      expect(identical(returned, atlas), isTrue);
      expect(atlas.isDisposed, isTrue);
    });

    testWidgets(
      'TerminalSurface evicts superseded Kitty GPU images when imageId is replaced across versions',
      (tester) async {
        final registry = KittyImageRegistry();
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        late void Function(Buffer) drawFrame;

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: Terminal(
                terminal: terminal,
                onRun: (_, onDraw) async {
                  drawFrame = onDraw;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        TuiAtlasPainter? readPainter() {
          final finder = find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          );
          if (finder.evaluate().isEmpty) return null;
          return tester.widget<CustomPaint>(finder).painter! as TuiAtlasPainter;
        }

        for (var v = 1; v <= 6; v++) {
          final pixels = Uint8List(4 * 4 * 4);
          for (var i = 0; i < pixels.length; i += 4) {
            pixels[i] = (v * 40) & 0xFF;
            pixels[i + 1] = 128;
            pixels[i + 2] = 64;
            pixels[i + 3] = 255;
          }
          final data = KittyImageData(
            imageId: 1,
            pixelWidth: 4,
            pixelHeight: 4,
            rgbaPixels: pixels,
            gridCols: 2,
            gridRows: 1,
            version: v,
          );
          registry.registerImage(data);
          final buf = Buffer(4, 2)
            ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 2), registry);
          buf.setAttributes(
            0,
            0,
            char: kittyPlaceholderCell(0, 0),
            fg: 0xFF000001,
            bg: 0xFF000000,
            modifiers: Modifier.kittyPlaceholder,
          );
          drawFrame(buf);
          await tester.pump();
          for (var attempt = 0; attempt < 100; attempt++) {
            if (readPainter()?.kittyImages.containsKey(data) ?? false) break;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          expect(readPainter()?.kittyImages.containsKey(data), isTrue);
        }

        final activePainter = readPainter()!;
        expect(
          activePainter.kittyImages.length,
          equals(1),
          reason:
              'Superseded KittyImageData versions for the same (registry, imageId) '
              'must be evicted once the newer version has decoded.',
        );
      },
    );

    testWidgets(
      'TerminalSurface prunes unregistered Kitty GPU images immediately on registry revision change',
      (tester) async {
        final registry = KittyImageRegistry();
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        late void Function(Buffer) drawFrame;

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: Terminal(
                terminal: terminal,
                onRun: (_, onDraw) async {
                  drawFrame = onDraw;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        TuiAtlasPainter? readPainter() {
          final finder = find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          );
          if (finder.evaluate().isEmpty) return null;
          return tester.widget<CustomPaint>(finder).painter! as TuiAtlasPainter;
        }

        KittyImageData makeImg(int id) => KittyImageData(
          imageId: id,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: Uint8List(4 * 4 * 4)..fillRange(0, 4 * 4 * 4, 255),
          gridCols: 2,
          gridRows: 1,
        );

        Future<void> drawAndWait(KittyImageData data) async {
          final buf = Buffer(4, 2)
            ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 2), registry)
            ..setAttributes(
              0,
              0,
              char: kittyPlaceholderCell(0, 0),
              fg: 0xFF000000 | data.imageId,
              bg: 0xFF000000,
              modifiers: Modifier.kittyPlaceholder,
            );
          drawFrame(buf);
          await tester.pump();
          for (var attempt = 0; attempt < 100; attempt++) {
            if (readPainter()?.kittyImages.containsKey(data) ?? false) break;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
        }

        final img1 = makeImg(1);
        registry.registerImage(img1);
        await drawAndWait(img1);
        expect(readPainter()!.kittyImages, contains(img1));

        // Simulate zoom/pan deleting old imageId=1 and registering new imageId=2.
        registry.unregisterImage(1);
        final img2 = makeImg(2);
        registry.registerImage(img2);
        await drawAndWait(img2);

        final painter = readPainter()!;
        expect(painter.kittyImages, contains(img2));
        expect(
          painter.kittyImages,
          isNot(contains(img1)),
          reason:
              'Unregistered Kitty images must be pruned immediately rather than '
              'staying pinned in _KittyGpuImageCache until 64 entries accumulate.',
        );
        expect(painter.kittyImagesById, isNot(contains((registry, 1))));

        // Unregistering img2 while img3's decode is already in flight must still
        // prune img2 rather than masking the revision bump in _onImageDecoded.
        final img3 = makeImg(3);
        registry.registerImage(img3);
        final inFlightBuf = Buffer(4, 2)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 2), registry)
          ..setAttributes(
            0,
            0,
            char: kittyPlaceholderCell(0, 0),
            fg: 0xFF000000 | img3.imageId,
            bg: 0xFF000000,
            modifiers: Modifier.kittyPlaceholder,
          );
        drawFrame(inFlightBuf);
        await tester.pump();
        registry.unregisterImage(2);
        for (var attempt = 0; attempt < 100; attempt++) {
          if (readPainter()?.kittyImages.containsKey(img3) ?? false) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        drawFrame(inFlightBuf);
        await tester.pump();

        final afterInFlight = readPainter()!;
        expect(afterInFlight.kittyImages, contains(img3));
        expect(
          afterInFlight.kittyImages,
          isNot(contains(img2)),
          reason:
              'Unregistering img2 while img3 decodes in flight must not be '
              'hidden by _onImageDecoded overwriting _lastPrunedRevision.',
        );
      },
    );

    testWidgets(
      'TerminalSurface evicts oldest Kitty GPU images when total cached pixel bytes exceed 256 MiB',
      (tester) async {
        final registry = KittyImageRegistry();
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        late void Function(Buffer) drawFrame;

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: Terminal(
                terminal: terminal,
                onRun: (_, onDraw) async {
                  drawFrame = onDraw;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        TuiAtlasPainter? readPainter() {
          final finder = find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          );
          if (finder.evaluate().isEmpty) return null;
          return tester.widget<CustomPaint>(finder).painter! as TuiAtlasPainter;
        }

        // 5 distinct 4096x4096 RGBA images = 5 * 64 MiB = 320 MiB (> 256 MiB cap).
        const dim = 4096;
        final sharedPixels = Uint8List(dim * dim * 4);
        KittyImageData? firstData;
        for (var id = 1; id <= 5; id++) {
          final data = KittyImageData(
            imageId: id,
            pixelWidth: dim,
            pixelHeight: dim,
            rgbaPixels: sharedPixels,
            gridCols: 2,
            gridRows: 1,
          );
          firstData ??= data;
          registry.registerImage(data);
          final buf = Buffer(4, 2)
            ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 2), registry)
            ..setAttributes(
              0,
              0,
              char: kittyPlaceholderCell(0, 0),
              fg: 0xFF000000 | id,
              bg: 0xFF000000,
              modifiers: Modifier.kittyPlaceholder,
            );
          drawFrame(buf);
          await tester.pump();
          for (var attempt = 0; attempt < 200; attempt++) {
            if (readPainter()?.kittyImages.containsKey(data) ?? false) break;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          expect(readPainter()!.kittyImages, contains(data));
        }

        final painter = readPainter()!;
        expect(
          painter.kittyImages,
          hasLength(4),
          reason:
              'Total cached Kitty GPU textures must stay within the 256 MiB '
              'byte budget (at most 4 x 64 MiB images).',
        );
        expect(
          painter.kittyImages,
          isNot(contains(firstData)),
          reason: 'Byte-budget eviction must evict the oldest image (id=1).',
        );
      },
    );

    testWidgets(
      'TerminalSurface honors custom maxKittyGpuImages and maxKittyGpuBytes and evicts on dynamic shrink',
      (tester) async {
        final registry = KittyImageRegistry();
        final buf = Buffer(4, 2)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 2), registry);
        final list = ValueNotifier<int>(0);
        addTearDown(list.dispose);

        var maxImages = 3;
        var maxBytes = 1024 * 1024;
        late StateSetter setHostState;

        await tester.pumpWidget(
          _testApp(
            home: StatefulBuilder(
              builder: (_, setState) {
                setHostState = setState;
                return SizedBox(
                  width: 300,
                  height: 200,
                  child: TerminalSurface(
                    bufferProvider: () => buf,
                    bufferListenable: list,
                    maxKittyGpuImages: maxImages,
                    maxKittyGpuBytes: maxBytes,
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        TuiAtlasPainter readPainter() {
          final finder = find.descendant(
            of: find.byType(TerminalSurface),
            matching: find.byType(CustomPaint),
          );
          return tester.widget<CustomPaint>(finder).painter! as TuiAtlasPainter;
        }

        final sharedPixels = Uint8List(2 * 2 * 4);
        final entries = <KittyImageData>[];
        for (var id = 1; id <= 4; id++) {
          final data = KittyImageData(
            imageId: id,
            pixelWidth: 2,
            pixelHeight: 2,
            rgbaPixels: sharedPixels,
            gridCols: 1,
            gridRows: 1,
          );
          entries.add(data);
          registry.registerImage(data);
          buf.setAttributes(
            0,
            0,
            char: kittyPlaceholderCell(0, 0),
            fg: 0xFF000000 | id,
            bg: 0xFF000000,
            modifiers: Modifier.kittyPlaceholder,
          );
          list.value++;
          await tester.pump();
          for (var attempt = 0; attempt < 100; attempt++) {
            if (readPainter().kittyImages.containsKey(data)) break;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
        }

        // Custom maxKittyGpuImages = 3 keeps ids 2, 3, 4 and evicts id 1.
        expect(readPainter().kittyImages, hasLength(3));
        expect(readPainter().kittyImages, isNot(contains(entries[0])));

        // Shrinking maxKittyGpuImages to 2 dynamically evicts id 2 immediately.
        setHostState(() {
          maxImages = 2;
        });
        await tester.pump();
        expect(readPainter().kittyImages, hasLength(2));
        expect(readPainter().kittyImages, isNot(contains(entries[1])));

        // Shrinking maxKittyGpuBytes to 16 (one 2x2 RGBA image) evicts id 3.
        setHostState(() {
          maxBytes = 16;
        });
        await tester.pump();
        expect(readPainter().kittyImages, hasLength(1));
        expect(readPainter().kittyImages, contains(entries[3]));
      },
    );

    testWidgets(
      'TerminalShaderController forwards Kitty GPU cache limits on init, update, and backend swap',
      (tester) async {
        final backends = <_ConfigurableFakeShaderBackend>[];
        final controller = TerminalShaderController(
          backendFactory: (_) {
            final backend = _ConfigurableFakeShaderBackend();
            backends.add(backend);
            return backend;
          },
          maxKittyGpuImages: 32,
          maxKittyGpuBytes: 128 * 1024 * 1024,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _testApp(
            home: TerminalShaderHost(
              controller: controller,
              child: const SizedBox(width: 100, height: 100),
            ),
          ),
        );
        await tester.pump();

        expect(backends, hasLength(1));
        expect(
          backends.first.recordedLimits,
          equals(<(int, int)>[(32, 128 * 1024 * 1024)]),
        );

        // Invalid limits throw RangeError.
        expect(
          () => controller.setKittyTextureCacheLimits(
            maxImages: 0,
            maxBytes: 128 * 1024 * 1024,
          ),
          throwsRangeError,
        );
        expect(
          () =>
              controller.setKittyTextureCacheLimits(maxImages: 32, maxBytes: 0),
          throwsRangeError,
        );

        // Identical values are a no-op.
        controller.setKittyTextureCacheLimits(
          maxImages: 32,
          maxBytes: 128 * 1024 * 1024,
        );
        expect(backends.first.recordedLimits, hasLength(1));

        // Live update forwards new limits to the active backend.
        controller.setKittyTextureCacheLimits(
          maxImages: 96,
          maxBytes: 512 * 1024 * 1024,
        );
        await tester.pump();
        expect(
          backends.first.recordedLimits.last,
          equals((96, 512 * 1024 * 1024)),
        );

        // Runtime backend override swap applies current limits to new backend.
        await controller.setBackendOverride(ShaderBackendKind.flutterGpu);
        await tester.pump();
        expect(backends, hasLength(2));
        expect(
          backends.last.recordedLimits,
          equals(<(int, int)>[(96, 512 * 1024 * 1024)]),
        );
      },
    );

    test(
      'TerminalSurface asserts positive maxKittyGpuImages and maxKittyGpuBytes',
      () {
        final buf = Buffer(4, 2);
        expect(
          () => TerminalSurface(buffer: buf, maxKittyGpuImages: 0),
          throwsAssertionError,
        );
        expect(
          () => TerminalSurface(buffer: buf, maxKittyGpuImages: -1),
          throwsAssertionError,
        );
        expect(
          () => TerminalSurface(buffer: buf, maxKittyGpuBytes: 0),
          throwsAssertionError,
        );
        expect(
          () => TerminalSurface(buffer: buf, maxKittyGpuBytes: -1),
          throwsAssertionError,
        );
      },
    );

    testWidgets(
      'TerminalSurface invalidates direct GPU batch when Kitty cache limits shrink independently of shaderController',
      (tester) async {
        final atlasController = GlyphAtlasController(
          fontSize: 14.0,
          fontFamily: 'Roboto Mono',
          devicePixelRatio: 1.0,
        );
        addTearDown(atlasController.dispose);
        await tester.runAsync(atlasController.ensureInitialized);

        final seedImage = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder).drawRect(
            const ui.Rect.fromLTWH(0, 0, 4, 4),
            ui.Paint()..color = const ui.Color(0xFF336699),
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(4, 4);
          picture.dispose();
          return image;
        });
        addTearDown(() => seedImage?.dispose());

        final backend = _ConfigurableFakeDirectShaderBackend(
          outputFactory: () => seedImage!.clone(),
        );
        final controller = TerminalShaderController(
          backendFactory: (kind) => kind == ShaderBackendKind.disabled
              ? DisabledShaderBackend()
              : backend,
        );
        addTearDown(controller.dispose);

        final registry = KittyImageRegistry();
        final buf = Buffer(6, 2)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 6, 2), registry);
        final list = ValueNotifier<int>(0);
        addTearDown(list.dispose);

        final sharedPixels = Uint8List(2 * 2 * 4);
        for (var id = 1; id <= 2; id++) {
          registry.registerImage(
            KittyImageData(
              imageId: id,
              pixelWidth: 2,
              pixelHeight: 2,
              rgbaPixels: sharedPixels,
              gridCols: 1,
              gridRows: 1,
            ),
          );
          buf.setAttributes(
            id - 1,
            0,
            char: kittyPlaceholderCell(0, 0),
            fg: 0xFF000000 | id,
            bg: 0xFF000000,
            modifiers: Modifier.kittyPlaceholder,
          );
        }

        var maxImages = 2;
        late StateSetter setHostState;
        await tester.pumpWidget(
          _testApp(
            home: StatefulBuilder(
              builder: (_, setState) {
                setHostState = setState;
                return SizedBox(
                  width: 300,
                  height: 200,
                  child: TerminalSurface(
                    atlasController: atlasController,
                    bufferProvider: () => buf,
                    bufferListenable: list,
                    shaderController: controller,
                    shaderConfig: const TerminalShaderConfig(),
                    maxKittyGpuImages: maxImages,
                    maxKittyGpuBytes: 1024 * 1024,
                  ),
                );
              },
            ),
          ),
        );

        for (var i = 0; i < 100; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
          if ((backend.lastBatch?.kittyQuads.length ?? 0) == 2) break;
        }
        expect(backend.lastBatch?.kittyQuads, hasLength(2));

        // Shrink maxKittyGpuImages without notifying controller: direct batch
        // must rebuild so evicted ui.Image handles are never submitted disposed.
        setHostState(() => maxImages = 1);
        await tester.pump();
        await tester.pump();

        final batchAfterShrink = backend.lastBatch!;
        expect(
          batchAfterShrink.kittyQuads.where(
            (q) => q.image?.debugDisposed ?? false,
          ),
          isEmpty,
        );
        expect(batchAfterShrink.kittyQuads, hasLength(1));
      },
    );

    testWidgets(
      'TerminalSurface evicts oldest Kitty GPU images when distinct imageIds exceed 64',
      (tester) async {
        final registry = KittyImageRegistry();
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        late void Function(Buffer) drawFrame;

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: Terminal(
                terminal: terminal,
                onRun: (_, onDraw) async {
                  drawFrame = onDraw;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        TuiAtlasPainter? readPainter() {
          final finder = find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          );
          if (finder.evaluate().isEmpty) return null;
          return tester.widget<CustomPaint>(finder).painter! as TuiAtlasPainter;
        }

        KittyImageData? firstData;
        for (var id = 1; id <= 65; id++) {
          final pixels = Uint8List(2 * 2 * 4)..fillRange(0, 16, id & 0xFF);
          final data = KittyImageData(
            imageId: id,
            pixelWidth: 2,
            pixelHeight: 2,
            rgbaPixels: pixels,
            gridCols: 1,
            gridRows: 1,
          );
          firstData ??= data;
          registry.registerImage(data);
          final buf = Buffer(4, 2)
            ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 2), registry);
          buf.setAttributes(
            0,
            0,
            char: kittyPlaceholderCell(0, 0),
            fg: 0xFF000000 | id,
            bg: 0xFF000000,
            modifiers: Modifier.kittyPlaceholder,
          );
          drawFrame(buf);
          await tester.pump();
          for (var attempt = 0; attempt < 100; attempt++) {
            if (readPainter()?.kittyImages.containsKey(data) ?? false) break;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          expect(readPainter()?.kittyImages.containsKey(data), isTrue);
        }

        final activePainter = readPainter()!;
        expect(activePainter.kittyImages.length, equals(64));
        expect(activePainter.kittyImages.containsKey(firstData), isFalse);
      },
    );

    testWidgets(
      'TerminalSurface discards late decodes for deleted or superseded Kitty image versions',
      (tester) async {
        final registry = KittyImageRegistry();
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        late void Function(Buffer) drawFrame;

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: Terminal(
                terminal: terminal,
                onRun: (_, onDraw) async {
                  drawFrame = onDraw;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        TuiAtlasPainter? readPainter() {
          final finder = find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          );
          if (finder.evaluate().isEmpty) return null;
          return tester.widget<CustomPaint>(finder).painter! as TuiAtlasPainter;
        }

        Buffer buildKittyBuffer() {
          final buf = Buffer(4, 2)
            ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 2), registry);
          buf.setAttributes(
            0,
            0,
            char: kittyPlaceholderCell(0, 0),
            fg: 0xFF000001,
            bg: 0xFF000000,
            modifiers: Modifier.kittyPlaceholder,
          );
          return buf;
        }

        // Start decoding a large V1 image, then immediately delete it before
        // decode completes; the late decode must be discarded rather than cached.
        final deletedData = KittyImageData(
          imageId: 1,
          pixelWidth: 64,
          pixelHeight: 64,
          rgbaPixels: Uint8List(64 * 64 * 4)..fillRange(0, 64 * 64 * 4, 255),
          gridCols: 2,
          gridRows: 1,
          version: 1,
        );
        registry.registerImage(deletedData);
        drawFrame(buildKittyBuffer());
        await tester.pump();
        registry.clearImages();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(readPainter()?.kittyImages.containsKey(deletedData), isFalse);

        // Start decoding large V2, then immediately supersede with small V3;
        // even if V3 finishes before V2, V2 must not evict V3.
        final slowV2 = KittyImageData(
          imageId: 1,
          pixelWidth: 128,
          pixelHeight: 128,
          rgbaPixels: Uint8List(128 * 128 * 4)
            ..fillRange(0, 128 * 128 * 4, 180),
          gridCols: 2,
          gridRows: 1,
          version: 2,
        );
        final fastV3 = KittyImageData(
          imageId: 1,
          pixelWidth: 2,
          pixelHeight: 2,
          rgbaPixels: Uint8List(2 * 2 * 4)..fillRange(0, 16, 240),
          gridCols: 2,
          gridRows: 1,
          version: 3,
        );
        registry.registerImage(slowV2);
        drawFrame(buildKittyBuffer());
        await tester.pump();
        registry.registerImage(fastV3);
        drawFrame(buildKittyBuffer());
        await tester.pump();
        for (var attempt = 0; attempt < 100; attempt++) {
          if (readPainter()?.kittyImages.containsKey(fastV3) ?? false) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        // Give any still-in-flight V2 decode time to arrive and verify V3 stays.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        final activePainter = readPainter()!;
        expect(activePainter.kittyImages.length, equals(1));
        expect(activePainter.kittyImages.containsKey(fastV3), isTrue);
        expect(activePainter.kittyImages.containsKey(slowV2), isFalse);
      },
    );

    testWidgets(
      'TerminalSurface decodes all 3+ simultaneously visible raw RGBA Kitty images in one registry',
      (tester) async {
        final registry = KittyImageRegistry();
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        late void Function(Buffer) drawFrame;

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 400,
              height: 200,
              child: Terminal(
                terminal: terminal,
                onRun: (_, onDraw) async {
                  drawFrame = onDraw;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final imagesData = <KittyImageData>[
          for (var id = 1; id <= 3; id++)
            KittyImageData(
              imageId: id,
              pixelWidth: 4,
              pixelHeight: 4,
              rgbaPixels: Uint8List(4 * 4 * 4)..fillRange(0, 64, id * 60),
              gridCols: 2,
              gridRows: 1,
            ),
        ];
        final buf = Buffer(12, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 12, 4), registry);
        for (var i = 0; i < imagesData.length; i++) {
          final data = imagesData[i];
          registry.registerImage(data);
          buf.setAttributes(
            i * 3,
            0,
            char: kittyPlaceholderCell(0, 0),
            fg: 0xFF000000 | data.imageId,
            bg: 0xFF000000,
            modifiers: Modifier.kittyPlaceholder,
          );
        }
        drawFrame(buf);
        await tester.pump();

        TuiAtlasPainter? readPainter() {
          final finder = find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          );
          if (finder.evaluate().isEmpty) return null;
          return tester.widget<CustomPaint>(finder).painter as TuiAtlasPainter?;
        }

        for (var attempt = 0; attempt < 150; attempt++) {
          final painter = readPainter();
          if (painter != null &&
              imagesData.every(painter.kittyImages.containsKey)) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        final painter = readPainter()!;
        for (final data in imagesData) {
          expect(painter.kittyImages.containsKey(data), isTrue);
        }
        expect(painter.kittyFallbackImages, isEmpty);
      },
    );

    testWidgets(
      'TerminalSurface coalesces rapid pan bursts LIFO, clears fallback on settle, and recovers from invalid raw buffers',
      (tester) async {
        final registry = KittyImageRegistry();
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        late void Function(Buffer) drawFrame;

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 400,
              height: 200,
              child: Terminal(
                terminal: terminal,
                onRun: (_, onDraw) async {
                  drawFrame = onDraw;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        TuiAtlasPainter? readPainter() {
          final finder = find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          );
          if (finder.evaluate().isEmpty) return null;
          return tester.widget<CustomPaint>(finder).painter as TuiAtlasPainter?;
        }

        Buffer frameWith(KittyImageRegistry reg) =>
            Buffer(12, 4)
              ..registerKittyRegistry(const tui_geom.Rect(0, 0, 12, 4), reg);

        // 1. Truncated raw RGBA buffer must NOT deadlock the registry queue;
        //    a subsequent valid raw image in the same registry still decodes.
        final truncated = KittyImageData(
          imageId: 10,
          pixelWidth: 8,
          pixelHeight: 8,
          rgbaPixels: Uint8List(4),
          gridCols: 2,
          gridRows: 1,
        );
        registry
          ..registerImage(truncated)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 10,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        drawFrame(frameWith(registry));
        await tester.pump();

        // 2. Rapid burst of single-viewport pan frames (id=11..14) replacing
        //    each other: intermediate superseded frames are dropped LIFO and
        //    the final live frame (id=14) decodes and clears fallback on settle.
        KittyImageData? finalFrame;
        for (var id = 11; id <= 14; id++) {
          registry.unregisterImage(id - 1);
          final img = KittyImageData(
            imageId: id,
            pixelWidth: 8,
            pixelHeight: 8,
            rgbaPixels: Uint8List(8 * 8 * 4)..fillRange(0, 256, id * 15),
            gridCols: 2,
            gridRows: 1,
          );
          finalFrame = img;
          registry
            ..registerImage(img)
            ..registerPlacement(
              KittyPlacement(
                imageId: id,
                placementId: 1,
                gridCol: 0,
                gridRow: 0,
                cols: 2,
                rows: 1,
                zIndex: 1,
              ),
            );
          drawFrame(frameWith(registry));
        }
        await tester.pump();

        for (var attempt = 0; attempt < 150; attempt++) {
          final p = readPainter();
          if (p != null &&
              p.kittyImages.containsKey(finalFrame) &&
              p.kittyFallbackImages.isEmpty) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        final settled = readPainter()!;
        expect(settled.kittyImages.containsKey(finalFrame), isTrue);
        expect(settled.kittyImages.containsKey(truncated), isFalse);
        expect(settled.kittyFallbackImages, isEmpty);
        expect(settled.kittyFallbackRgba, isEmpty);
      },
    );

    testWidgets(
      'Async placeholder publishes latest ready fallback and clears it once registry empties',
      (tester) async {
        final registry = KittyImageRegistry();
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        late void Function(Buffer) drawFrame;
        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 400,
              height: 200,
              child: Terminal(
                terminal: terminal,
                onRun: (_, onDraw) async {
                  drawFrame = onDraw;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        TuiAtlasPainter? readPainter() {
          final finder = find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          );
          if (finder.evaluate().isEmpty) return null;
          return tester.widget<CustomPaint>(finder).painter as TuiAtlasPainter?;
        }

        // 1. Decode initial image A (id=1).
        final imageA = KittyImageData(
          imageId: 1,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: Uint8List(4 * 4 * 4)..fillRange(0, 64, 0xCC),
          gridCols: 2,
          gridRows: 1,
        );
        registry
          ..registerImage(imageA)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 1,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        final buf1 = Buffer(12, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 12, 4), registry);
        drawFrame(buf1);
        await tester.pump();
        for (var attempt = 0; attempt < 150; attempt++) {
          final p = readPainter();
          if (p != null && p.kittyImages.containsKey(imageA)) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(readPainter()!.kittyImages.containsKey(imageA), isTrue);

        // 2. Add empty-pixel async placeholder B (id=2) at the same bounds ->
        //    live cached image A is cloned as fallback.
        final placeholderB = KittyImageData(
          imageId: 2,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: Uint8List(0),
          gridCols: 2,
          gridRows: 1,
        );
        registry
          ..registerImage(placeholderB)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 2,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        final buf2 = Buffer(12, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 12, 4), registry);
        drawFrame(buf2);
        await tester.pump();
        expect(readPainter()!.kittyFallbackImages, contains(registry));

        // 3. Roll back placeholder B while A stays registered -> fallback must
        //    be cleared immediately rather than leaked.
        registry.unregisterImage(2);
        final bufRollback = Buffer(12, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 12, 4), registry);
        drawFrame(bufRollback);
        await tester.pump();
        expect(readPainter()!.kittyImages, contains(imageA));
        expect(readPainter()!.kittyFallbackImages, isEmpty);

        // 4. Same-ID overwrite of A (id=1) with an empty-pixel async
        //    placeholder promotes A's cached texture before pruning A.
        final sameIdPlaceholder = KittyImageData(
          imageId: 1,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: Uint8List(0),
          gridCols: 2,
          gridRows: 1,
          version: 2,
        );
        registry.registerImage(sameIdPlaceholder);
        final buf3 = Buffer(12, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 12, 4), registry);
        drawFrame(buf3);
        await tester.pump();
        expect(readPainter()!.kittyImages, isNot(contains(imageA)));
        expect(readPainter()!.kittyFallbackImages, contains(registry));

        // 5. Unregister id=1 (a=d / rollback -> registry.hasImages == false) ->
        //    fallback must be cleared rather than leaked.
        registry.unregisterImage(1);
        final buf4 = Buffer(12, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 12, 4), registry);
        drawFrame(buf4);
        await tester.pump();
        expect(readPainter()!.kittyFallbackImages, isEmpty);
      },
    );

    testWidgets(
      'TerminalSurface prefers live cached frame over retired stale frame during double-buffered pan updates',
      (tester) async {
        final registry = KittyImageRegistry();
        final terminal = FlutterTerminal();
        addTearDown(terminal.dispose);
        late void Function(Buffer) drawFrame;

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: Terminal(
                terminal: terminal,
                onRun: (_, onDraw) async {
                  drawFrame = onDraw;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        TuiAtlasPainter? readPainter() {
          final finder = find.descendant(
            of: find.byType(PrivateTuiView),
            matching: find.byType(CustomPaint),
          );
          if (finder.evaluate().isEmpty) return null;
          return tester.widget<CustomPaint>(finder).painter! as TuiAtlasPainter;
        }

        Future<void> waitForDecoded(KittyImageData data) async {
          final buf = Buffer(12, 4)
            ..registerKittyRegistry(const tui_geom.Rect(0, 0, 12, 4), registry);
          drawFrame(buf);
          await tester.pump();
          for (var attempt = 0; attempt < 150; attempt++) {
            final p = readPainter();
            if (p != null && p.kittyImages.containsKey(data)) break;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          expect(readPainter()!.kittyImages, contains(data));
        }

        // Frame 1 (id=1, byte 11) and Frame 2 (id=2, byte 22) both decoded at same bounds.
        final frame1 = KittyImageData(
          imageId: 1,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: Uint8List(4 * 4 * 4)..fillRange(0, 4 * 4 * 4, 11),
          gridCols: 2,
          gridRows: 1,
        );
        final frame2 = KittyImageData(
          imageId: 2,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: Uint8List(4 * 4 * 4)..fillRange(0, 4 * 4 * 4, 22),
          gridCols: 2,
          gridRows: 1,
        );
        registry
          ..registerImage(frame1)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 1,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          )
          ..registerImage(frame2)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 2,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        await waitForDecoded(frame1);
        await waitForDecoded(frame2);

        // Retire frame 1 while frame 2 stays live and frame 3 placeholder arrives.
        final frame3Placeholder = KittyImageData(
          imageId: 3,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: Uint8List(0),
          gridCols: 2,
          gridRows: 1,
        );
        registry
          ..unregisterImage(1)
          ..registerImage(frame3Placeholder)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 3,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        final bufNext = Buffer(12, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 12, 4), registry);
        drawFrame(bufNext);
        await tester.pump();

        final painter = readPainter()!;
        expect(painter.kittyFallbackImages, contains(registry));
        expect(
          painter.kittyFallbackRgba[registry]?.first,
          equals(22),
          reason: 'Must promote live frame 2 instead of flashing backward to retired frame 1.',
        );
      },
    );

    testWidgets(
      'Direct GPU RGB24 holds settled frame during async placeholder and prunes both direct and U=1 slots on deletion',
      (tester) async {
        final atlasController = GlyphAtlasController(
          fontFamily: 'monospace',
          fontSize: 14.0,
        );
        addTearDown(atlasController.dispose);
        final seedImage = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder).drawRect(
            const ui.Rect.fromLTWH(0, 0, 4, 4),
            ui.Paint()..color = const ui.Color(0xFF336699),
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(4, 4);
          picture.dispose();
          return image;
        });
        addTearDown(() => seedImage?.dispose());

        final backend = _ConfigurableFakeDirectShaderBackend(
          outputFactory: () => seedImage!.clone(),
        );
        final controller = TerminalShaderController(
          backendFactory: (kind) => kind == ShaderBackendKind.disabled
              ? DisabledShaderBackend()
              : backend,
        );
        addTearDown(controller.dispose);

        final registry = KittyImageRegistry();
        var buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), registry);
        final list = ValueNotifier<int>(0);
        addTearDown(list.dispose);

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: TerminalSurface(
                atlasController: atlasController,
                bufferProvider: () => buf,
                bufferListenable: list,
                shaderController: controller,
                shaderConfig: const TerminalShaderConfig(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final surfaceState = tester.state<TerminalSurfaceState>(
          find.byType(TerminalSurface),
        );

        // 1. Direct-placement RGB24 frame 1 settles on FlutterGpu without ui.Image decode.
        final rgb1 = Uint8List(4 * 4 * 3)..fillRange(0, 4 * 4 * 3, 17);
        final frame1 = KittyImageData(
          imageId: 1,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: rgb1,
          gridCols: 2,
          gridRows: 1,
          format: KittyImageData.formatRgb24,
        );
        registry
          ..registerImage(frame1)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 1,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        list.value++;
        await tester.pump();

        expect(backend.lastBatch?.kittyQuads, hasLength(1));
        final q1 = backend.lastBatch!.kittyQuads.single;
        expect(q1.image, isNull);
        expect(q1.rawPixelFormat, equals(KittyImageData.formatRgb24));
        expect(identical(q1.rawRgbaPixels, rgb1), isTrue);
        expect(identical(q1.textureCacheKey, frame1), isFalse);
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));
        expect(surfaceState.debugKittyFallbackRawRgb24Count, equals(0));

        // 2. Rotating-id replacement: delete frame 1 and register frame 2 pending
        //    async placeholder. Previous settled RGB24 frame 1 must be held (no blanking).
        final frame2Placeholder = KittyImageData(
          imageId: 2,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: Uint8List(0),
          gridCols: 2,
          gridRows: 1,
          format: KittyImageData.formatRgb24,
        );
        registry
          ..unregisterImage(1)
          ..registerImage(frame2Placeholder)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 2,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        list.value++;
        await tester.pump();

        expect(backend.lastBatch?.kittyQuads, hasLength(1));
        expect(
          identical(backend.lastBatch!.kittyQuads.single.rawRgbaPixels, rgb1),
          isTrue,
          reason: 'Settled RGB24 frame must be promoted to fallback during pending async load.',
        );
        expect(surfaceState.debugKittyFallbackRawRgb24Count, equals(1));

        // 3. Frame 2 payload arrives: switches to rgb2 and clears fallback.
        final rgb2 = Uint8List(4 * 4 * 3)..fillRange(0, 4 * 4 * 3, 42);
        registry.registerImage(
          KittyImageData(
            imageId: 2,
            pixelWidth: 4,
            pixelHeight: 4,
            rgbaPixels: rgb2,
            gridCols: 2,
            gridRows: 1,
            format: KittyImageData.formatRgb24,
          ),
        );
        list.value++;
        await tester.pump();

        expect(backend.lastBatch?.kittyQuads, hasLength(1));
        expect(
          identical(backend.lastBatch!.kittyQuads.single.rawRgbaPixels, rgb2),
          isTrue,
        );
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));
        expect(surfaceState.debugKittyFallbackRawRgb24Count, equals(0));

        // 3b. Retire frame 2 while frame 3 stays live and frame 4 placeholder
        //     arrives: _promoteLiveRawRgb24Fallback must promote live frame 3.
        final rgb3 = Uint8List(4 * 4 * 3)..fillRange(0, 4 * 4 * 3, 73);
        registry
          ..registerImage(
            KittyImageData(
              imageId: 3,
              pixelWidth: 4,
              pixelHeight: 4,
              rgbaPixels: rgb3,
              gridCols: 2,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 3,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        list.value++;
        await tester.pump();
        registry
          ..unregisterImage(2)
          ..registerImage(
            KittyImageData(
              imageId: 4,
              pixelWidth: 4,
              pixelHeight: 4,
              rgbaPixels: Uint8List(0),
              gridCols: 2,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 4,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        list.value++;
        await tester.pump();
        expect(surfaceState.debugKittyFallbackRawRgb24Count, equals(1));
        expect(
          identical(backend.lastBatch!.kittyQuads.last.rawRgbaPixels, rgb3),
          isTrue,
        );

        // 4. Deleting all images (a=d) prunes rawRgb24ById and fallback immediately.
        registry.clearImages();
        list.value++;
        await tester.pump();

        expect(backend.lastBatch?.kittyQuads, isEmpty);
        expect(surfaceState.debugKittyRawRgb24Count, equals(0));
        expect(surfaceState.debugKittyFallbackRawRgb24Count, equals(0));

        // 5. U=1 virtual placeholder RGB24 (no direct placements): renders, holds
        //    previous frame during in-place async placeholder, and prunes on unregister.
        final u1Rgb = Uint8List(4 * 4 * 3)..fillRange(0, 4 * 4 * 3, 99);
        registry.registerImage(
          KittyImageData(
            imageId: 7,
            pixelWidth: 4,
            pixelHeight: 4,
            rgbaPixels: u1Rgb,
            gridCols: 1,
            gridRows: 1,
            format: KittyImageData.formatRgb24,
          ),
        );
        buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), registry)
          ..setAttributes(
            0,
            0,
            char: kittyPlaceholderCell(0, 0),
            fg: 0xFF000007,
            bg: 0xFF000000,
            modifiers: Modifier.kittyPlaceholder,
          );
        list.value++;
        await tester.pump();

        expect(backend.lastBatch?.kittyQuads, hasLength(1));
        expect(
          identical(backend.lastBatch!.kittyQuads.single.rawRgbaPixels, u1Rgb),
          isTrue,
        );
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));

        // Replace U=1 image id=7 with pending async placeholder -> holds u1Rgb.
        registry.registerImage(
          KittyImageData(
            imageId: 7,
            pixelWidth: 4,
            pixelHeight: 4,
            rgbaPixels: Uint8List(0),
            gridCols: 1,
            gridRows: 1,
            format: KittyImageData.formatRgb24,
          ),
        );
        list.value++;
        await tester.pump();

        expect(backend.lastBatch?.kittyQuads, hasLength(1));
        expect(
          identical(backend.lastBatch!.kittyQuads.single.rawRgbaPixels, u1Rgb),
          isTrue,
        );

        // Unregister U=1 image -> prunes rawRgb24ById cleanly (no native leak).
        registry.unregisterImage(7);
        buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), registry);
        list.value++;
        await tester.pump();

        expect(backend.lastBatch?.kittyQuads, isEmpty);
        expect(surfaceState.debugKittyRawRgb24Count, equals(0));
        expect(surfaceState.debugKittyFallbackRawRgb24Count, equals(0));

        // 6. Attached-registry RGB24 entries enforce the maxKittyGpuImages LRU cap
        //    and prune _lastPrunedRevision when a peer registry loses its last slot.
        final evictedPeerReg = KittyImageRegistry()
          ..registerImage(
            KittyImageData(
              imageId: 99,
              pixelWidth: 2,
              pixelHeight: 2,
              rgbaPixels: Uint8List(2 * 2 * 3)..fillRange(0, 12, 0xAA),
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 99,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          );
        buf = Buffer(8, 4)
          ..registerKittyRegistry(
            const tui_geom.Rect(0, 0, 4, 4),
            evictedPeerReg,
          );
        list.value++;
        await tester.pump();
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(1));

        final attachedLruReg = KittyImageRegistry();
        for (var i = 0; i < kittyGpuCacheMaxImages; i++) {
          attachedLruReg
            ..registerImage(
              KittyImageData(
                imageId: 100 + i,
                pixelWidth: 2,
                pixelHeight: 2,
                rgbaPixels: Uint8List(2 * 2 * 3)..fillRange(0, 12, i & 0xFF),
                gridCols: 1,
                gridRows: 1,
                format: KittyImageData.formatRgb24,
              ),
            )
            ..registerPlacement(
              KittyPlacement(
                imageId: 100 + i,
                placementId: 1,
                gridCol: 0,
                gridRow: 0,
                cols: 1,
                rows: 1,
                zIndex: 1,
              ),
            );
        }
        buf = Buffer(8, 4)
          ..registerKittyRegistry(
            const tui_geom.Rect(0, 0, 4, 4),
            evictedPeerReg,
          )
          ..registerKittyRegistry(
            const tui_geom.Rect(4, 0, 4, 4),
            attachedLruReg,
          );
        list.value++;
        await tester.pump();
        expect(
          surfaceState.debugKittyRawRgb24Count,
          equals(kittyGpuCacheMaxImages),
        );
        // evictedPeerReg's sole slot was LRU-evicted, so only attachedLruReg remains tracked.
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(1));

        // 7. Proactively pruning detached registries drops rawRgb24ById,
        //    fallbackRawRgb24ByRegistry, and orphaned _lastPrunedRevision entries
        //    immediately on buffer switch, while keeping KittyImageRegistry.global
        //    and allowing zero-decode re-attachment.
        final splitRegA = KittyImageRegistry();
        final splitRgbA = Uint8List(4 * 4 * 3)..fillRange(0, 4 * 4 * 3, 55);
        splitRegA
          ..registerImage(
            KittyImageData(
              imageId: 201,
              pixelWidth: 4,
              pixelHeight: 4,
              rgbaPixels: splitRgbA,
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 201,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          );
        final splitRegB = KittyImageRegistry();
        final splitRgbB = Uint8List(4 * 4 * 3)..fillRange(0, 4 * 4 * 3, 66);
        splitRegB
          ..registerImage(
            KittyImageData(
              imageId: 202,
              pixelWidth: 4,
              pixelHeight: 4,
              rgbaPixels: splitRgbB,
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 202,
              placementId: 1,
              gridCol: 2,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          );
        buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 4), splitRegA)
          ..registerKittyRegistry(const tui_geom.Rect(4, 0, 4, 4), splitRegB);
        list.value++;
        await tester.pump();
        // attachedLruReg was detached and pruned; only splitRegA and splitRegB remain.
        expect(surfaceState.debugKittyRawRgb24Count, equals(2));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(2));

        // Promote a transient raw RGB24 fallback on splitRegB, then close split B.
        splitRegB
          ..unregisterImage(202)
          ..registerImage(
            KittyImageData(
              imageId: 203,
              pixelWidth: 4,
              pixelHeight: 4,
              rgbaPixels: Uint8List(0),
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 203,
              placementId: 1,
              gridCol: 2,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          );
        list.value++;
        await tester.pump();
        expect(surfaceState.debugKittyFallbackRawRgb24Count, equals(1));

        // Close split B -> splitRegB's fallback and revision entry prune immediately.
        buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), splitRegA);
        list.value++;
        await tester.pump();
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));
        expect(surfaceState.debugKittyFallbackRawRgb24Count, equals(0));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(1));

        // Switch to empty buffer -> splitRegA prunes immediately too.
        buf = Buffer(8, 4);
        list.value++;
        await tester.pump();
        expect(surfaceState.debugKittyRawRgb24Count, equals(0));
        expect(surfaceState.debugKittyFallbackRawRgb24Count, equals(0));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(0));

        // Re-attaching splitRegA restores direct GPU RGB24 rendering with zero decode.
        buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), splitRegA);
        list.value++;
        await tester.pump();
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));
        expect(
          identical(
            backend.lastBatch!.kittyQuads.single.rawRgbaPixels,
            splitRgbA,
          ),
          isTrue,
        );

        // 8. KittyImageRegistry.global is excluded from detached-registry pruning,
        //    and switching backend off flutterGpu on an empty buffer clears
        //    rawRgb24ById, fallbackRawRgb24ByRegistry, and orphaned _lastPrunedRevision.
        addTearDown(KittyImageRegistry.global.clearImages);
        final globalRgb = Uint8List(4 * 4 * 3)..fillRange(0, 4 * 4 * 3, 88);
        KittyImageRegistry.global
          ..registerImage(
            KittyImageData(
              imageId: 301,
              pixelWidth: 4,
              pixelHeight: 4,
              rgbaPixels: globalRgb,
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 301,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          );
        buf = Buffer(8, 4);
        list.value++;
        await tester.pump();
        // splitRegA was detached and pruned, while global remains tracked.
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(1));

        // Clear global images without bumping list so buf.hasKittyImages is false,
        // then switch backend off flutterGpu -> setSkipRawRgb24Decode(false) clears
        // rawRgb24ById and orphaned _lastPrunedRevision entries immediately.
        KittyImageRegistry.global.clearImages();
        await controller.setBackendOverride(ShaderBackendKind.disabled);
        await tester.pump();
        expect(surfaceState.debugKittyRawRgb24Count, equals(0));
        expect(surfaceState.debugKittyFallbackRawRgb24Count, equals(0));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(0));
      },
    );

    testWidgets(
      'formatRgb24 decodes ui.Image when shaderConfig.enabled is false even with flutterGpu controller',
      (tester) async {
        final atlas = GlyphAtlasController(
          fontFamily: 'monospace',
          fontSize: 14.0,
        );
        addTearDown(atlas.dispose);
        final seedImage = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder).drawRect(
            const ui.Rect.fromLTWH(0, 0, 4, 4),
            ui.Paint()..color = const ui.Color(0xFF336699),
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(4, 4);
          picture.dispose();
          return image;
        });
        addTearDown(() => seedImage?.dispose());
        final backend = _ConfigurableFakeDirectShaderBackend(
          outputFactory: () => seedImage!.clone(),
        );
        final ctrl = TerminalShaderController(backendFactory: (_) => backend);
        addTearDown(ctrl.dispose);

        final rgb = Uint8List(4 * 4 * 3)..fillRange(0, 4 * 4 * 3, 42);
        final frame = KittyImageData(
          imageId: 1,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: rgb,
          gridCols: 2,
          gridRows: 1,
          format: KittyImageData.formatRgb24,
        );
        final registry = KittyImageRegistry()
          ..registerImage(frame)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 1,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        final buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), registry);
        final list = ValueNotifier<int>(0);
        addTearDown(list.dispose);

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: TerminalSurface(
                bufferProvider: () => buf,
                bufferListenable: list,
                atlasController: atlas,
                shaderController: ctrl,
                shaderConfig: const TerminalShaderConfig(enabled: false),
              ),
            ),
          ),
        );
        await tester.pump();
        final surfaceState = tester.state<TerminalSurfaceState>(
          find.byType(TerminalSurface),
        );
        final customPaintFinder = find.descendant(
          of: find.byType(TerminalSurface),
          matching: find.byType(CustomPaint),
        );
        for (var i = 0; i < 60; i++) {
          if (customPaintFinder.evaluate().isNotEmpty) {
            final p = tester
                .widget<CustomPaint>(customPaintFinder.first)
                .painter;
            if (p is TuiAtlasPainter && p.kittyImages.containsKey(frame)) {
              break;
            }
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        final painter =
            tester.widget<CustomPaint>(customPaintFinder.first).painter
                as TuiAtlasPainter;
        expect(painter.kittyImages[frame], isNotNull);
        expect(surfaceState.debugKittyRawRgb24Count, equals(0));
      },
    );

    testWidgets(
      'formatRgb24 decodes ui.Image on dynamic Canvas fallback via OSC 66 and resumes direct GPU on recovery',
      (tester) async {
        final atlas = GlyphAtlasController(
          fontFamily: 'monospace',
          fontSize: 14.0,
        );
        addTearDown(atlas.dispose);
        final seedImage = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder).drawRect(
            const ui.Rect.fromLTWH(0, 0, 4, 4),
            ui.Paint()..color = const ui.Color(0xFF336699),
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(4, 4);
          picture.dispose();
          return image;
        });
        addTearDown(() => seedImage?.dispose());
        final backend = _ConfigurableFakeDirectShaderBackend(
          outputFactory: () => seedImage!.clone(),
        );
        final ctrl = TerminalShaderController(backendFactory: (_) => backend);
        addTearDown(ctrl.dispose);

        final rgb1 = Uint8List(4 * 4 * 3)..fillRange(0, 4 * 4 * 3, 33);
        final frame1 = KittyImageData(
          imageId: 1,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: rgb1,
          gridCols: 2,
          gridRows: 1,
          format: KittyImageData.formatRgb24,
        );
        final registry = KittyImageRegistry()
          ..registerImage(frame1)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 1,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        var buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), registry);
        final list = ValueNotifier<int>(0);
        addTearDown(list.dispose);

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: TerminalSurface(
                bufferProvider: () => buf,
                bufferListenable: list,
                atlasController: atlas,
                shaderController: ctrl,
                shaderConfig: const TerminalShaderConfig(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final surfaceState = tester.state<TerminalSurfaceState>(
          find.byType(TerminalSurface),
        );
        final hostState = tester.state<TerminalShaderHostState>(
          find.byType(TerminalShaderHost),
        );

        // 1. Direct GPU mode active: formatRgb24 bypasses ui.Image decode.
        expect(hostState.debugIsDirectModeActive, isTrue);
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));
        expect(backend.lastBatch?.kittyQuads, hasLength(1));
        expect(backend.lastBatch!.kittyQuads.single.image, isNull);
        expect(
          backend.lastBatch!.kittyQuads.single.rawPixelFormat,
          equals(KittyImageData.formatRgb24),
        );

        // 2. Introduce OSC 66 scaled text -> triggers dynamic Canvas fallback
        //    via TerminalShaderHost.onDirectFallbackChanged(true), clearing
        //    rawRgb24ById and decoding frame1 to a ui.Image for TuiAtlasPainter.
        buf
          ..setAttributes(0, 2, char: 'H')
          ..setTextSizing(0, 2, KittyTextSizing.pack(scale: 2).bits);
        list.value++;
        await tester.pump();
        await tester.pump();

        expect(hostState.debugIsDirectModeActive, isFalse);

        final customPaintFinder = find.descendant(
          of: find.byType(TerminalSurface),
          matching: find.byType(CustomPaint),
        );
        TuiAtlasPainter? resolvedPainter;
        for (var i = 0; i < 60; i++) {
          for (final element in customPaintFinder.evaluate()) {
            final p = (element.widget as CustomPaint).painter;
            if (p is TuiAtlasPainter && p.kittyImages.containsKey(frame1)) {
              resolvedPainter = p;
              break;
            }
          }
          if (resolvedPainter != null) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(resolvedPainter, isNotNull);
        expect(resolvedPainter!.kittyImages[frame1], isNotNull);
        expect(surfaceState.debugKittyRawRgb24Count, equals(0));

        // 3. Remove OSC 66 text -> recovers direct GPU mode via
        //    onDirectFallbackChanged(false) and handles new RGB24 frames directly.
        buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), registry);
        list.value++;
        await tester.pump();
        await tester.pump();
        expect(hostState.debugIsDirectModeActive, isTrue);

        final rgb2 = Uint8List(4 * 4 * 3)..fillRange(0, 4 * 4 * 3, 77);
        final frame2 = KittyImageData(
          imageId: 2,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: rgb2,
          gridCols: 2,
          gridRows: 1,
          format: KittyImageData.formatRgb24,
        );
        registry
          ..unregisterImage(1)
          ..registerImage(frame2)
          ..registerPlacement(
            const KittyPlacement(
              imageId: 2,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 2,
              rows: 1,
              zIndex: 1,
            ),
          );
        list.value++;
        await tester.pump();

        expect(surfaceState.debugKittyRawRgb24Count, equals(1));
        expect(backend.lastBatch?.kittyQuads, hasLength(1));
        expect(backend.lastBatch!.kittyQuads.single.image, isNull);
        expect(
          backend.lastBatch!.kittyQuads.single.rawPixelFormat,
          equals(KittyImageData.formatRgb24),
        );
        expect(
          identical(backend.lastBatch!.kittyQuads.single.rawRgbaPixels, rgb2),
          isTrue,
        );
      },
    );

    testWidgets(
      'detaching a registry with both decoded ui.Image and raw RGB24 keeps revision tracking for the decoded image',
      (tester) async {
        final atlas = GlyphAtlasController(
          fontFamily: 'monospace',
          fontSize: 14.0,
        );
        addTearDown(atlas.dispose);
        final seedImage = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder).drawRect(
            const ui.Rect.fromLTWH(0, 0, 4, 4),
            ui.Paint()..color = const ui.Color(0xFF336699),
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(4, 4);
          picture.dispose();
          return image;
        });
        addTearDown(() => seedImage?.dispose());
        final backend = _ConfigurableFakeDirectShaderBackend(
          outputFactory: () => seedImage!.clone(),
        );
        final ctrl = TerminalShaderController(backendFactory: (_) => backend);
        addTearDown(ctrl.dispose);

        final mixedReg = KittyImageRegistry()
          ..registerImage(
            KittyImageData(
              imageId: 1,
              pixelWidth: 2,
              pixelHeight: 2,
              rgbaPixels: Uint8List(2 * 2 * 4)..fillRange(0, 16, 200),
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgba32,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 1,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          )
          ..registerImage(
            KittyImageData(
              imageId: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              rgbaPixels: Uint8List(2 * 2 * 3)..fillRange(0, 12, 120),
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 2,
              placementId: 1,
              gridCol: 2,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          );
        var buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), mixedReg);
        final list = ValueNotifier<int>(0);
        addTearDown(list.dispose);

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: TerminalSurface(
                bufferProvider: () => buf,
                bufferListenable: list,
                atlasController: atlas,
                shaderController: ctrl,
                shaderConfig: const TerminalShaderConfig(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final surfaceState = tester.state<TerminalSurfaceState>(
          find.byType(TerminalSurface),
        );

        // Wait for the RGBA32 image to finish decoding so mixedReg is in _registryByData.
        for (var i = 0; i < 60; i++) {
          if (backend.lastBatch?.kittyQuads.length == 2) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(1));

        // Detach mixedReg: rawRgb24ById is pruned, but _lastPrunedRevision
        // remains tracked because mixedReg still owns a decoded ui.Image.
        buf = Buffer(8, 4);
        list.value++;
        await tester.pump();
        expect(surfaceState.debugKittyRawRgb24Count, equals(0));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(1));

        // Unregistering the decoded image on mixedReg then prunes it on the next buffer update.
        mixedReg.clearImages();
        list.value++;
        await tester.pump();
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(0));
      },
    );

    testWidgets(
      'setSkipRawRgb24Decode(false) prunes RGB24-only registries while preserving revision tracking for decoded ui.Image registries',
      (tester) async {
        final atlas = GlyphAtlasController(
          fontFamily: 'monospace',
          fontSize: 14.0,
        );
        addTearDown(atlas.dispose);
        final seedImage = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder).drawRect(
            const ui.Rect.fromLTWH(0, 0, 4, 4),
            ui.Paint()..color = const ui.Color(0xFF336699),
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(4, 4);
          picture.dispose();
          return image;
        });
        addTearDown(() => seedImage?.dispose());
        final backend = _ConfigurableFakeDirectShaderBackend(
          outputFactory: () => seedImage!.clone(),
        );
        final ctrl = TerminalShaderController(
          backendFactory: (kind) => kind == ShaderBackendKind.disabled
              ? DisabledShaderBackend()
              : backend,
        );
        addTearDown(ctrl.dispose);

        final decodedReg = KittyImageRegistry()
          ..registerImage(
            KittyImageData(
              imageId: 1,
              pixelWidth: 2,
              pixelHeight: 2,
              rgbaPixels: Uint8List(2 * 2 * 4)..fillRange(0, 16, 180),
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgba32,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 1,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          );
        final rgbOnlyReg = KittyImageRegistry()
          ..registerImage(
            KittyImageData(
              imageId: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              rgbaPixels: Uint8List(2 * 2 * 3)..fillRange(0, 12, 90),
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 2,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          );
        final buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 4, 4), decodedReg)
          ..registerKittyRegistry(const tui_geom.Rect(4, 0, 4, 4), rgbOnlyReg);
        final list = ValueNotifier<int>(0);
        addTearDown(list.dispose);

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: TerminalSurface(
                bufferProvider: () => buf,
                bufferListenable: list,
                atlasController: atlas,
                shaderController: ctrl,
                shaderConfig: const TerminalShaderConfig(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final surfaceState = tester.state<TerminalSurfaceState>(
          find.byType(TerminalSurface),
        );

        // Wait for decodedReg's RGBA32 image to settle in _registryByData.
        for (var i = 0; i < 60; i++) {
          if (backend.lastBatch?.kittyQuads.length == 2) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(2));

        // Clear both registries without pumping so buf.hasKittyImages is false,
        // then switch backend off flutterGpu: setSkipRawRgb24Decode(false) must
        // prune rgbOnlyReg while keeping decodedReg tracked until its next prune.
        decodedReg.clearImages();
        rgbOnlyReg.clearImages();
        await ctrl.setBackendOverride(ShaderBackendKind.disabled);
        await tester.pump();
        expect(surfaceState.debugKittyRawRgb24Count, equals(0));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(1));

        // Next buffer update prunes decodedReg's cleared ui.Image via _lastPrunedRevision.
        list.value++;
        await tester.pump();
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(0));
      },
    );

    testWidgets(
      'detaching a raw RGB24 registry releases maxKittyGpuBytes budget for subsequent registries',
      (tester) async {
        final atlas = GlyphAtlasController(
          fontFamily: 'monospace',
          fontSize: 14.0,
        );
        addTearDown(atlas.dispose);
        final seedImage = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder).drawRect(
            const ui.Rect.fromLTWH(0, 0, 4, 4),
            ui.Paint()..color = const ui.Color(0xFF336699),
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(4, 4);
          picture.dispose();
          return image;
        });
        addTearDown(() => seedImage?.dispose());
        final backend = _ConfigurableFakeDirectShaderBackend(
          outputFactory: () => seedImage!.clone(),
        );
        final ctrl = TerminalShaderController(backendFactory: (_) => backend);
        addTearDown(ctrl.dispose);

        // 4x4 RGB24 = 48 bytes; budget is 60 bytes.
        final regA = KittyImageRegistry()
          ..registerImage(
            KittyImageData(
              imageId: 1,
              pixelWidth: 4,
              pixelHeight: 4,
              rgbaPixels: Uint8List(4 * 4 * 3)..fillRange(0, 48, 11),
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 1,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          );
        var buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), regA);
        final list = ValueNotifier<int>(0);
        addTearDown(list.dispose);

        await tester.pumpWidget(
          _testApp(
            home: SizedBox(
              width: 300,
              height: 200,
              child: TerminalSurface(
                bufferProvider: () => buf,
                bufferListenable: list,
                atlasController: atlas,
                shaderController: ctrl,
                shaderConfig: const TerminalShaderConfig(),
                maxKittyGpuBytes: 60,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final surfaceState = tester.state<TerminalSurfaceState>(
          find.byType(TerminalSurface),
        );
        expect(surfaceState.debugKittyRawRgb24Count, equals(1));

        // Detach regA (releasing its 48 bytes) and attach regB with two 24-byte
        // RGB24 images (48 bytes total <= 60). Both must fit without eviction.
        final regB = KittyImageRegistry()
          ..registerImage(
            KittyImageData(
              imageId: 2,
              pixelWidth: 4,
              pixelHeight: 2,
              rgbaPixels: Uint8List(4 * 2 * 3)..fillRange(0, 24, 22),
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 2,
              placementId: 1,
              gridCol: 0,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          )
          ..registerImage(
            KittyImageData(
              imageId: 3,
              pixelWidth: 4,
              pixelHeight: 2,
              rgbaPixels: Uint8List(4 * 2 * 3)..fillRange(0, 24, 33),
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          )
          ..registerPlacement(
            const KittyPlacement(
              imageId: 3,
              placementId: 1,
              gridCol: 2,
              gridRow: 0,
              cols: 1,
              rows: 1,
              zIndex: 1,
            ),
          );
        buf = Buffer(8, 4)
          ..registerKittyRegistry(const tui_geom.Rect(0, 0, 8, 4), regB);
        list.value++;
        await tester.pump();
        expect(surfaceState.debugKittyRawRgb24Count, equals(2));
        expect(surfaceState.debugKittyTrackedRegistryCount, equals(1));
      },
    );
  });
}

final class _ConfigurableFakeShaderBackend
    implements TerminalShaderBackend, KittyTextureCacheConfigurableBackend {
  final List<(int, int)> recordedLimits = <(int, int)>[];

  @override
  ShaderBackendKind get kind => ShaderBackendKind.flutterGpu;

  @override
  bool get supportsCustomGlsl => true;

  @override
  bool get supportsSyncBackground => false;

  @override
  void updateKittyTextureCacheLimits({
    required int maxImages,
    required int maxBytes,
  }) {
    recordedLimits.add((maxImages, maxBytes));
  }

  @override
  Future<CompiledShaderHandle> compile(
    String id,
    String shadertoyGlsl, {
    bool usesPrevFrame = false,
  }) => throw UnimplementedError();

  @override
  Future<void> reload(CompiledShaderHandle handle, String shadertoyGlsl) =>
      throw UnimplementedError();

  @override
  ui.Image? renderBackgroundSync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) => null;

  @override
  Future<ui.Image?> renderPassesAsync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? inputImage,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) => Future<ui.Image?>.value();

  @override
  void dispose() {}
}

final class _ConfigurableFakeDirectShaderBackend
    extends _ConfigurableFakeShaderBackend
    implements DirectTerminalShaderBackend {
  final ui.Image Function() outputFactory;
  GpuAtlasQuadBatch? lastBatch;

  _ConfigurableFakeDirectShaderBackend({required this.outputFactory});

  @override
  bool get supportsDirectTerminalRender => true;

  @override
  Future<bool> prepareDirectResources({
    required ui.Image atlasImage,
    ui.Image? wallpaperImage,
    Iterable<ui.Image> kittyImages = const <ui.Image>[],
  }) async => true;

  @override
  ui.Image? renderTerminalFrameSync({
    required List<ShaderPassInvocation> backgroundPasses,
    required List<ShaderPassInvocation> foregroundPasses,
    required ui.Size physicalSize,
    required ui.Image atlasImage,
    required GpuAtlasQuadBatch batch,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) {
    lastBatch = batch;
    return outputFactory();
  }
}
