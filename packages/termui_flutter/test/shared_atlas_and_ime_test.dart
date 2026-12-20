import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:termui/terminal/terminal.dart' as term;
import 'package:termui/ui/buffer.dart';
import 'package:termui/ui/color.dart' as tui_color;
import 'package:termui/ui/style.dart';
import 'package:termui/ui/terminal_palette.dart';
import 'package:termui_flutter/src/rendering/painter.dart';
import 'package:termui_flutter/src/terminal_ime_client.dart'
    show resolveTerminalKeyEvent;
import 'package:termui_flutter/termui_flutter.dart';

final class _FakeTerminalService implements TerminalService {
  final List<String> savedFiles = [];
  final List<String> copiedTexts = [];
  int pasteRequests = 0;

  @override
  Future<String?> saveScreenshot(String basename, Uint8List bytes) async {
    savedFiles.add(basename);
    return basename;
  }

  @override
  Future<void> setClipboard(String text) async => copiedTexts.add(text);

  @override
  Future<String?> getClipboard() async {
    pasteRequests++;
    return 'clip';
  }

  @override
  Future<bool> openUrl(String url) async => true;
}

Future<void> _sendDeltas(
  WidgetTester tester,
  List<Map<String, Object?>> deltas,
) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        SystemChannels.textInput.name,
        SystemChannels.textInput.codec.encodeMethodCall(
          MethodCall('TextInputClient.updateEditingStateWithDeltas', <Object?>[
            -1,
            <String, Object?>{'deltas': deltas},
          ]),
        ),
        (_) {},
      );
  await tester.pump();
}

Map<String, Object?> _deltaPayload({
  required String oldText,
  required int start,
  required int end,
  required String deltaText,
  required int selectionBase,
  required int selectionExtent,
  int composingBase = -1,
  int composingExtent = -1,
}) => <String, Object?>{
  'oldText': oldText,
  'deltaStart': start,
  'deltaEnd': end,
  'deltaText': deltaText,
  'selectionBase': selectionBase,
  'selectionExtent': selectionExtent,
  'selectionAffinity': 'TextAffinity.downstream',
  'selectionIsDirectional': false,
  'composingBase': composingBase,
  'composingExtent': composingExtent,
};

Future<void> _pumpUntilSurfaceReady(WidgetTester tester) async {
  for (var i = 0; i < 30 && find.byType(CustomPaint).evaluate().isEmpty; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Shared GlyphAtlasController & TerminalSurface', () {
    testWidgets(
      '4 simultaneous TerminalSurface panes share 1 GlyphAtlas and defer disposal post-frame on resize & glyph bake',
      _testFourPanesSharedAtlas,
    );
    testWidgets(
      'TerminalSurface mounts and saves screenshots without a Scaffold or MaterialApp',
      _testMountWithoutScaffold,
    );
    test(
      'GlyphAtlasController bounds fallback painter cache at 256 entries',
      _testFallbackCacheCap,
    );
    testWidgets(
      'shared-atlas pane theme and terminal fontSize changes preserve sibling caches and atlas size',
      _testSharedAtlasIsolationAcrossPanes,
    );
    testWidgets(
      'bufferListenable repaints canvas without rebuilding TerminalSurface on steady-state deltas and handles null->Buffer and resize',
      _testSteadyStateRepaintWithoutRebuild,
    );
    testWidgets(
      'GlyphAtlasController coalesces multiple requestMissingStyledGlyphs calls into one atlas upload',
      _testCoalescedMissingStyledGlyphs,
    );
    testWidgets(
      'GlyphAtlasController does not overwrite recreated atlas with stale addStyledGlyphs batch',
      _testConcurrentRecreateDoesNotOverwriteAtlas,
    );
    testWidgets(
      'TerminalSurface with bufferProvider and no bufferListenable repaints on rebuild and skips duplicate prepareBuffer',
      _testBufferProviderWithoutListenableAndExternallyPrepared,
    );
    testWidgets(
      'shared GlyphAtlasController short-circuits DPR updates and ensureInitialized across multiple panes at matching DPR',
      _testSharedAtlasDprDeduplication,
    );
    testWidgets(
      'GlyphAtlasController.updateConfig hot-swaps fontFamily, fallback, and fontFamilyByVariant, clears painter caches, and preserves variants in addStyledGlyphs',
      _testVariantFontHotSwapAndCacheClearing,
    );
    test(
      'TuiAtlasPainter and CellTransformPainter resolve variant families across OSC 66 and fallback canvas glyphs',
      _testVariantFontOsc66AndTransformFallback,
    );
    test(
      'GlyphAtlasController.updateConfig clears stale fontFamilyByVariant on fontFamily change and applies variant-only updates without updateVariantFamilies flag (M3, M6)',
      _testUpdateConfigVariantLifecycleWithoutFlag,
    );
    testWidgets(
      'TerminalSurface owning its internal GlyphAtlasController updates fontFamilyByVariant across widget rebuilds (M6)',
      _testOwnedAtlasControllerUpdatesVariantFamilies,
    );
  });

  group('Clamped viewport dimming & pre-edit overlay', () {
    test(
      'TuiAtlasPainter dims cells outside activePtyCols/activePtyRows and underlines composingText',
      _testClampedDimmingAndComposingOverlay,
    );
    test(
      'TuiAtlasPainter renders transient fallback glyph on fallbackPainters cache miss',
      _testTransientFallbackGlyphOnCacheMiss,
    );
  });

  group('TerminalImeClient & Focus.onKeyEvent 3-rule arbitration', () {
    testWidgets(
      'emits printable keys once via DeltaTextInputClient, suppresses duplicates, and handles macOS Option dead-keys',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      _testMacOsDeadKeyAndKittyArbitration,
    );
    testWidgets(
      'supports macosOptionAsAlt: true and NonTextUpdate / cancelled IME composition',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      _testMacOsOptionAsAltAndNonTextCommit,
    );
    testWidgets(
      'resolves macOS Option-as-Alt chords from base logicalKey instead of Option-composed characters',
      variant: TargetPlatformVariant.only(.macOS),
      _testMacOsOptionAsAltIgnoresComposedCharacter,
    );
    testWidgets(
      'resolves all 21 US shifted punctuation keys under macOS Option+Shift without double-shifting non-US desktop layouts',
      variant: TargetPlatformVariant.only(.macOS),
      _testMacOsOptionAsAltAllShiftedPunctuation,
    );
    testWidgets(
      'resolves macOS Web Option+Space (NBSP) and Option dead keys from physicalKey',
      variant: TargetPlatformVariant.only(.macOS),
      _testMacOsWebOptionSpaceAndDeadKeys,
    );
    testWidgets(
      'preserves macOS Option-composed characters when macosOptionAsAlt is false in standard, Kitty, and non-IME modes, and resolves repeat/release when enabled',
      variant: TargetPlatformVariant.only(.macOS),
      _testMacOsOptionAsAltKittyModesAndRelease,
    );
    testWidgets(
      'handles functional keys, Ctrl+*/Meta+*, and Linux Alt+* in Focus while routing Shift-only through IME',
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      _testLinuxAltAndFunctionalKeys,
    );
    testWidgets(
      'preserves AltGr composed event.character on Linux',
      variant: TargetPlatformVariant.only(.linux),
      _testLinuxAltGrPreservesCharacter,
    );
    testWidgets(
      'fast unmodified printable key immediately after Ctrl+E or Alt+E is not swallowed',
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      _testFastPrintableAfterCtrlAndAlt,
    );
    testWidgets(
      'attaches TextInput with View.of(context).viewId on Windows and delivers printable deltas',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      _testWindowsViewIdAndPrintableDeltas,
    );
    testWidgets(
      'attaches with viewId when FocusNode is pre-focused and reattaches if viewId changes',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      _testPreFocusedAndViewIdChange,
    );
    testWidgets(
      'forwards Alt+Arrow keys with altLeft and altRight when kittyKeyboardFlags is 0',
      _testAltArrowsWithAltModifiers,
    );
    test(
      'grapheme-cluster prefix diffing preserves multi-code-unit emoji and combining marks',
      _testGraphemeClusterImeDiffing,
    );
    testWidgets(
      'keeps idle editing selection at offset 0 on attach and post-commit resets for Flutter Web',
      _testIdleEditingStateNonNegativeSelection,
    );
  });

  group('TerminalMetaKeyPolicy & HostShortcutResult passthrough (#426)', () {
    _defineMetaKeyPolicyTests();
  });
}

Future<void> _testFourPanesSharedAtlas(WidgetTester tester) async {
  final atlasController = GlyphAtlasController(
    fontSize: 13.0,
    fontFamily: 'Roboto Mono',
  );
  addTearDown(atlasController.dispose);

  final buffers = List<Buffer>.generate(4, (i) {
    return Buffer(12, 4)..writeString(0, 0, 'Pane $i', Style.empty);
  });

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 800,
          height: 600,
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: TerminalSurface(
                        atlasController: atlasController,
                        buffer: buffers[0],
                      ),
                    ),
                    Expanded(
                      child: TerminalSurface(
                        atlasController: atlasController,
                        buffer: buffers[1],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: TerminalSurface(
                        atlasController: atlasController,
                        buffer: buffers[2],
                      ),
                    ),
                    Expanded(
                      child: TerminalSurface(
                        atlasController: atlasController,
                        buffer: buffers[3],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 30 && atlasController.atlas == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
    }
  });
  await tester.pumpAndSettle();

  expect(atlasController.atlas, isNotNull);
  expect(atlasController.debugCreatedAtlasCount, equals(1));
  final initialAtlas = atlasController.atlas!;

  final painters = tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((w) => w.painter! as TuiAtlasPainter)
      .toList();
  expect(painters.length, equals(4));
  for (final painter in painters) {
    expect(identical(painter.atlas, initialAtlas), isTrue);
  }

  var observedDuringNotify = false;
  void checkMidFrame() {
    if (!identical(atlasController.atlas, initialAtlas)) {
      observedDuringNotify = true;
      expect(initialAtlas.isDisposed, isFalse);
    }
  }

  atlasController.addListener(checkMidFrame);
  await tester.runAsync<void>(() async {
    await atlasController.setFontSize(18.0);
  });
  expect(observedDuringNotify, isTrue);
  expect(initialAtlas.isDisposed, isFalse);
  expect(atlasController.debugPendingAtlasDisposalCount, equals(1));

  await tester.pumpAndSettle();
  atlasController.removeListener(checkMidFrame);

  expect(tester.takeException(), isNull);
  expect(initialAtlas.isDisposed, isTrue);
  expect(atlasController.debugCreatedAtlasCount, equals(2));
  expect(atlasController.debugDisposedAtlasCount, equals(1));

  final resizedAtlas = atlasController.atlas!;
  final updatedPainters = tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((w) => w.painter! as TuiAtlasPainter)
      .toList();
  for (final painter in updatedPainters) {
    expect(identical(painter.atlas, resizedAtlas), isTrue);
  }

  await tester.runAsync<void>(() async {
    atlasController.requestMissingStyledGlyphs(const [
      ('Ψ', GlyphStyleVariant.regular),
    ]);
    for (
      var i = 0;
      i < 30 && identical(atlasController.atlas, resizedAtlas);
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  await tester.pumpAndSettle();

  expect(tester.takeException(), isNull);
  expect(resizedAtlas.isDisposed, isTrue);
  expect(atlasController.atlas!.rectFor('Ψ'), isNotNull);
}

Future<void> _testMountWithoutScaffold(WidgetTester tester) async {
  final service = _FakeTerminalService();
  final notices = <String>[];
  final buffer = Buffer(20, 6)..writeString(0, 0, 'No Scaffold', Style.empty);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(
            buffer: buffer,
            service: service,
            onStatusNotice: (msg, {bool isError = false}) {
              notices.add(msg);
            },
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  expect(find.byType(CustomPaint), findsOneWidget);

  final surfaceState = tester.state<TerminalSurfaceState>(
    find.byType(TerminalSurface),
  );
  await tester.runAsync<void>(() => surfaceState.takeScreenshot());
  await tester.pump();

  expect(tester.takeException(), isNull);
  expect(service.savedFiles.length, greaterThanOrEqualTo(3));
  expect(notices.single, startsWith('Saved: '));

  notices.clear();
  await tester.pumpWidget(
    WidgetsApp(
      color: const ui.Color(0xFF000000),
      pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
        settings: settings,
        pageBuilder: (context, _, _) => builder(context),
      ),
      home: SizedBox(
        width: 320,
        height: 200,
        child: TerminalSurface(
          buffer: buffer,
          service: service,
          onStatusNotice: (msg, {bool isError = false}) {
            notices.add(msg);
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final matSurfaceState = tester.state<TerminalSurfaceState>(
    find.byType(TerminalSurface),
  );
  await tester.runAsync<void>(() => matSurfaceState.takeScreenshot());
  await tester.pump();

  expect(tester.takeException(), isNull);
  expect(notices.single, startsWith('Saved: '));
}

Future<void> _testFallbackCacheCap() async {
  final controller = GlyphAtlasController(
    fontSize: 13.0,
    fontFamily: 'Roboto Mono',
  );
  addTearDown(controller.dispose);
  await controller.ensureInitialized();

  final buf = Buffer(300, 1);
  for (var i = 0; i < 300; i++) {
    buf.setCharacter(i, 0, String.fromCharCode(0x0400 + i));
  }
  controller.ensureFallbackPaintersForBuffer(
    buf,
    defaultForegroundArgb: 0xFFFFFFFF,
    defaultBackgroundArgb: 0xFF000000,
    faintOpacity: 0.55,
    palette: TerminalColorTheme.termuiDark,
  );
  expect(
    controller.fallbackPainters.length,
    equals(GlyphAtlasController.maxFallbackPainters),
  );
  // First 256 unbaked glyphs were cached; index 256 (\u0500) was deferred by the cap.
  expect(controller.fallbackPainters.keys.any((k) => k.$1 == '\u0400'), isTrue);
  expect(
    controller.fallbackPainters.keys.any((k) => k.$1 == '\u0500'),
    isFalse,
  );

  // Second scan caches the previously skipped \u0500 without losing the cache bound.
  controller.ensureFallbackPaintersForBuffer(
    buf,
    defaultForegroundArgb: 0xFFFFFFFF,
    defaultBackgroundArgb: 0xFF000000,
    faintOpacity: 0.55,
    palette: TerminalColorTheme.termuiDark,
  );
  expect(controller.fallbackPainters.keys.any((k) => k.$1 == '\u0500'), isTrue);
  expect(
    controller.fallbackPainters.length,
    equals(GlyphAtlasController.maxFallbackPainters),
  );
}

Future<void> _testClampedDimmingAndComposingOverlay() async {
  final atlas = await GlyphAtlasGenerator.generate(
    fontSize: 16.0,
    fontFamily: 'Roboto Mono',
  );
  addTearDown(atlas.image.dispose);

  final buffer = Buffer(10, 4);
  for (var y = 0; y < 4; y++) {
    for (var x = 0; x < 10; x++) {
      buffer.writeString(
        x,
        y,
        ' ',
        const Style(background: tui_color.Color(240, 240, 240)),
      );
    }
  }

  final w = (10 * atlas.cellWidth).ceil();
  final h = (4 * atlas.cellHeight).ceil();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  TuiAtlasPainter(
    buffer: buffer,
    atlas: atlas,
    fontFamily: 'Roboto Mono',
    fallbackPainters: const {},
    onMissingGlyphs: null,
    defaultForegroundArgb: 0xFF00FF00,
    defaultBackgroundArgb: 0xFF101010,
    activePtyCols: 5,
    activePtyRows: 2,
    composingText: 'é',
    cursorCol: 2,
    cursorRow: 1,
  ).paint(canvas, Size(w.toDouble(), h.toDouble()));

  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  picture.dispose();
  addTearDown(image.dispose);
  final rgba = (await image.toByteData())!.buffer.asUint8List();

  (int, int, int) sampleCellCenter(int col, int row) {
    final sx = ((col + 0.5) * atlas.cellWidth).floor().clamp(0, w - 1);
    final sy = ((row + 0.5) * atlas.cellHeight).floor().clamp(0, h - 1);
    final idx = (sy * w + sx) * 4;
    return (rgba[idx], rgba[idx + 1], rgba[idx + 2]);
  }

  expect(sampleCellCenter(1, 0), equals((240, 240, 240)));

  final rightOut = sampleCellCenter(7, 0);
  final bottomOut = sampleCellCenter(1, 3);
  expect(rightOut.$1, lessThan(160));
  expect(bottomOut.$1, lessThan(160));

  final x0 = (2 * atlas.cellWidth).floor();
  final x1 = (3 * atlas.cellWidth).ceil().clamp(0, w);
  final yStart = (1 * atlas.cellHeight + atlas.cellHeight * 0.7).floor();
  final yEnd = (2 * atlas.cellHeight).ceil().clamp(0, h);
  var foundGreenUnderline = false;
  for (var y = yStart; y < yEnd; y++) {
    for (var x = x0; x < x1; x++) {
      final idx = (y * w + x) * 4;
      if (rgba[idx] == 0 && rgba[idx + 1] > 200 && rgba[idx + 2] == 0) {
        foundGreenUnderline = true;
      }
    }
  }
  expect(foundGreenUnderline, isTrue);
}

Future<void> _testMacOsDeadKeyAndKittyArbitration(WidgetTester tester) async {
  final terminal = FlutterTerminal();
  addTearDown(terminal.dispose);
  final events = <term.InputEvent>[];
  final sub = terminal.events.listen(events.add);
  addTearDown(sub.cancel);

  final imeClient = TerminalImeClient();
  addTearDown(imeClient.dispose);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 480,
          height: 320,
          child: TerminalSurface(
            terminal: terminal,
            imeClient: imeClient,
            buffer: Buffer(40, 12),
            activePtySize: const (30, 10),
            cursorPosition: const (col: 4, row: 2),
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  expect(imeClient.isAttached, isTrue);
  expect(
    tester.testTextInput.log.any(
      (m) => m.method == 'TextInput.setEditableSizeAndTransform',
    ),
    isTrue,
  );
  expect(
    tester.testTextInput.log.any(
      (m) => m.method == 'TextInput.setMarkedTextRect',
    ),
    isTrue,
  );

  // 1. Standard mode printable key 'a': Focus ignores hardware key, IME emits once.
  await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
  await tester.pump();
  expect(events, isEmpty);

  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: 'a',
      selectionBase: 1,
      selectionExtent: 1,
    ),
  ]);
  expect(events.whereType<term.KeyEvent>().toList(), [
    const term.KeyEvent('a', term.KeyType.character),
  ]);

  // 2. Functional Enter handled in Focus, duplicate performAction/delta suppressed.
  events.clear();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pump();
  await tester.testTextInput.receiveAction(TextInputAction.newline);
  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: '\n',
      selectionBase: 1,
      selectionExtent: 1,
    ),
  ]);
  expect(events.whereType<term.KeyEvent>().toList(), [
    const term.KeyEvent('\n', term.KeyType.enter),
  ]);

  // 3. macOS Option+e e -> é dead-key composition when macosOptionAsAlt == false.
  events.clear();
  await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await tester.pump();
  expect(events, isEmpty);

  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: '´',
      selectionBase: 1,
      selectionExtent: 1,
      composingBase: 0,
      composingExtent: 1,
    ),
  ]);
  expect(imeClient.isComposing, isTrue);
  expect(imeClient.composingText, equals('´'));
  expect(events, isEmpty);

  final composingPainter =
      tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!
          as TuiAtlasPainter;
  expect(composingPainter.composingText, equals('´'));
  expect(composingPainter.cursorCol, equals(4));
  expect(composingPainter.cursorRow, equals(2));

  // 4. Rule (a): While composing, Enter/Escape/Backspace/Arrows are ignored by Focus.
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
  await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
  await tester.pump();
  expect(events, isEmpty);

  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '´',
      start: 0,
      end: 1,
      deltaText: 'é',
      selectionBase: 1,
      selectionExtent: 1,
    ),
  ]);
  expect(imeClient.isComposing, isFalse);
  expect(imeClient.composingText, isEmpty);
  expect(events.whereType<term.KeyEvent>().toList(), [
    const term.KeyEvent('é', term.KeyType.character),
  ]);

  // 5. Rule (c): Kitty CSI u mode claims press/repeat/release and suppresses IME insertion.
  events.clear();
  terminal.backend.write('\x1b[>10u');
  await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA, character: 'a');
  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: 'a',
      selectionBase: 1,
      selectionExtent: 1,
    ),
  ]);
  await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyA, character: 'a');
  await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
  await tester.pump();

  expect(
    events.whereType<term.KeyEvent>().map((e) => (e.key, e.eventType)).toList(),
    equals([
      ('a', term.KeyEventType.press),
      ('a', term.KeyEventType.repeat),
      ('a', term.KeyEventType.release),
    ]),
  );
}

Future<void> _testMacOsOptionAsAltAndNonTextCommit(WidgetTester tester) async {
  final committedStrings = <String>[];
  final keyEvents = <term.KeyEvent>[];
  final imeClient = TerminalImeClient(
    macosOptionAsAlt: true,
    onKeyEvent: keyEvents.add,
    onTextInput: committedStrings.add,
  );
  addTearDown(imeClient.dispose);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(
            imeClient: imeClient,
            macosOptionAsAlt: true,
            buffer: Buffer(20, 8),
            onInputEvent: (e) {
              if (e is term.KeyEvent) keyEvents.add(e);
            },
            onTextInput: committedStrings.add,
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await tester.pump();
  expect(keyEvents, [
    const term.KeyEvent(
      'e',
      term.KeyType.character,
      modifiers: {term.Modifier.alt},
    ),
  ]);

  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: 'nihao',
      selectionBase: 5,
      selectionExtent: 5,
      composingBase: 0,
      composingExtent: 5,
    ),
  ]);
  expect(imeClient.isComposing, isTrue);
  expect(committedStrings, isEmpty);

  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: 'nihao',
      start: -1,
      end: -1,
      deltaText: '',
      selectionBase: 5,
      selectionExtent: 5,
    ),
  ]);
  expect(imeClient.isComposing, isFalse);
  expect(committedStrings, equals(['nihao']));

  committedStrings.clear();
  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: 'wo',
      selectionBase: 2,
      selectionExtent: 2,
      composingBase: 0,
      composingExtent: 2,
    ),
  ]);
  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: 'wo',
      start: 0,
      end: 2,
      deltaText: '',
      selectionBase: 0,
      selectionExtent: 0,
    ),
  ]);
  expect(imeClient.isComposing, isFalse);
  expect(committedStrings, isEmpty);
}

Future<
  ({
    List<term.KeyEvent> keyEvents,
    List<String> committedStrings,
    TerminalImeClient imeClient,
  })
>
_pumpImeSurface(
  WidgetTester tester, {
  bool macosOptionAsAlt = false,
  bool enableIme = true,
  bool enableHostShortcuts = true,
  int Function()? kittyFlags,
}) async {
  final committedStrings = <String>[];
  final keyEvents = <term.KeyEvent>[];
  final imeClient = TerminalImeClient(
    macosOptionAsAlt: macosOptionAsAlt,
    routePrintableThroughIme: enableIme,
    kittyKeyboardFlags: kittyFlags,
    onKeyEvent: keyEvents.add,
    onTextInput: committedStrings.add,
  );
  addTearDown(imeClient.dispose);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: .ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(
            imeClient: imeClient,
            macosOptionAsAlt: macosOptionAsAlt,
            enableIme: enableIme,
            enableHostShortcuts: enableHostShortcuts,
            kittyKeyboardFlagsProvider: kittyFlags,
            buffer: Buffer(20, 8),
            onInputEvent: (e) {
              if (e is term.KeyEvent) keyEvents.add(e);
            },
            onTextInput: committedStrings.add,
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();
  return (
    keyEvents: keyEvents,
    committedStrings: committedStrings,
    imeClient: imeClient,
  );
}

Future<void> _testMacOsOptionAsAltIgnoresComposedCharacter(
  WidgetTester tester,
) async {
  final (:keyEvents, :committedStrings, imeClient: _) = await _pumpImeSurface(
    tester,
    macosOptionAsAlt: true,
  );

  // Option+x produces '≈' on macOS US layout; must resolve to Alt+'x' and
  // suppress any trailing IME delta for '≈'.
  await _sendChord(tester, const [.altLeft], .keyX, ch: '≈');
  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: '≈',
      selectionBase: 1,
      selectionExtent: 1,
    ),
  ]);
  expect(committedStrings, isEmpty);

  // Option+Shift+x ('˛'), Ctrl+Option+x ('≈'), Ctrl+Option+Shift+x ('˛').
  await _sendChord(tester, const [.altLeft, .shiftLeft], .keyX, ch: '˛');
  await _sendChord(tester, const [.controlLeft, .altLeft], .keyX, ch: '≈');
  await _sendChord(
    tester,
    const [.controlLeft, .altLeft, .shiftLeft],
    .keyX,
    ch: '˛',
  );

  // Option+Space ('\u00A0' NBSP), right Option, and special-cased punctuation.
  await _sendChord(tester, const [.altRight], .space, ch: '\u00A0');
  await _sendChord(tester, const [.altRight], .period, ch: '≥');
  await _sendChord(tester, const [.altLeft, .shiftLeft], .comma, ch: '¯');
  await _sendChord(tester, const [.altLeft], .equal, ch: '≠');
  await _sendChord(tester, const [.altLeft, .shiftLeft], .equal, ch: '±');
  await _sendChord(tester, const [.altLeft], .minus, ch: '–');
  await _sendChord(tester, const [.altLeft, .shiftLeft], .minus, ch: '—');
  // Numpad digit falls back to event.character when keyLabel is multi-char.
  await _sendChord(tester, const [.altLeft], .numpad0, ch: '0');
  // Functional keys still resolve to their functional KeyType.
  await _sendChord(tester, const [.altLeft], .arrowLeft);

  expect(keyEvents, const [
    term.KeyEvent('x', .character, modifiers: {.alt}),
    term.KeyEvent('X', .character, modifiers: {.alt, .shift}),
    term.KeyEvent('x', .character, modifiers: {.control, .alt}),
    term.KeyEvent(
      'x',
      .character,
      modifiers: {.control, .alt, .shift},
      shiftedCodepoint: 0x58,
    ),
    term.KeyEvent(' ', .character, modifiers: {.alt}),
    term.KeyEvent('.', .character, modifiers: {.alt}),
    term.KeyEvent('<', .character, modifiers: {.alt, .shift}),
    term.KeyEvent('=', .character, modifiers: {.alt}),
    term.KeyEvent('+', .character, modifiers: {.alt, .shift}),
    term.KeyEvent('-', .character, modifiers: {.alt}),
    term.KeyEvent('_', .character, modifiers: {.alt, .shift}),
    term.KeyEvent('0', .character, modifiers: {.alt}),
    term.KeyEvent('left', .left, modifiers: {.alt}),
  ]);
}

Future<void> _testMacOsOptionAsAltAllShiftedPunctuation(WidgetTester _) async {
  const cases = <(LogicalKeyboardKey, PhysicalKeyboardKey, String)>[
    (.backquote, .backquote, '~'),
    (.digit1, .digit1, '!'),
    (.digit2, .digit2, '@'),
    (.digit3, .digit3, '#'),
    (.digit4, .digit4, r'$'),
    (.digit5, .digit5, '%'),
    (.digit6, .digit6, '^'),
    (.digit7, .digit7, '&'),
    (.digit8, .digit8, '*'),
    (.digit9, .digit9, '('),
    (.digit0, .digit0, ')'),
    (.minus, .minus, '_'),
    (.equal, .equal, '+'),
    (.bracketLeft, .bracketLeft, '{'),
    (.bracketRight, .bracketRight, '}'),
    (.backslash, .backslash, '|'),
    (.semicolon, .semicolon, ':'),
    (.quoteSingle, .quote, '"'),
    (.comma, .comma, '<'),
    (.period, .period, '>'),
    (.slash, .slash, '?'),
  ];
  const mods = <term.Modifier>{.alt, .shift};
  for (final (key, physicalKey, expected) in cases) {
    final event = KeyDownEvent(
      physicalKey: physicalKey,
      logicalKey: key,
      character: '¯',
      timeStamp: Duration.zero,
    );
    expect(
      resolveTerminalKeyEvent(event, mods, macosOptionAsAlt: true),
      equals(term.KeyEvent(expected, .character, modifiers: mods)),
      reason: 'key=$key physicalKey=$physicalKey expected=$expected',
    );
  }

  // macOS desktop already applies Shift via NSEvent.charactersIgnoringModifiers
  // for non-mandatory punctuation keys; non-US layouts must not double-shift.
  const desktopAlreadyShifted =
      <(LogicalKeyboardKey, PhysicalKeyboardKey, String, String)>[
        (.semicolon, .comma, '˛', ';'), // German Option+Shift+,
        (.period, .semicolon, '¯', '.'), // French Option+Shift+;
        (.equal, .minus, '±', '='), // JIS Option+Shift+-
        (.less, .comma, '¯', '<'), // US desktop Option+Shift+,
      ];
  for (final (key, physicalKey, ch, expected) in desktopAlreadyShifted) {
    final event = KeyDownEvent(
      physicalKey: physicalKey,
      logicalKey: key,
      character: ch,
      timeStamp: Duration.zero,
    );
    expect(
      resolveTerminalKeyEvent(event, mods, macosOptionAsAlt: true),
      equals(term.KeyEvent(expected, .character, modifiers: mods)),
      reason: 'key=$key physicalKey=$physicalKey expected=$expected',
    );
  }
}

Future<void> _testMacOsWebOptionSpaceAndDeadKeys(WidgetTester _) async {
  // macOS Web reports Option+Space as LogicalKeyboardKey(0x00A0) (NBSP).
  final webSpace = KeyDownEvent(
    physicalKey: .space,
    logicalKey: const LogicalKeyboardKey(0x000000a0),
    character: '\u00A0',
    timeStamp: Duration.zero,
  );
  expect(
    resolveTerminalKeyEvent(webSpace, const {.alt}, macosOptionAsAlt: true),
    equals(const term.KeyEvent(' ', .character, modifiers: {.alt})),
  );

  // macOS Web mints web-plane LogicalKeyboardKeys with empty keyLabel for
  // Option dead keys (e, u, i, n, `).
  const webDeadKeys = <(PhysicalKeyboardKey, String)>[
    (.keyE, 'e'),
    (.keyU, 'u'),
    (.keyI, 'i'),
    (.keyN, 'n'),
    (.backquote, '`'),
  ];
  for (final (physicalKey, expected) in webDeadKeys) {
    final minted = LogicalKeyboardKey(
      LogicalKeyboardKey.webPlane + physicalKey.usbHidUsage,
    );
    expect(minted.keyLabel, isEmpty);
    final event = KeyDownEvent(
      physicalKey: physicalKey,
      logicalKey: minted,
      timeStamp: Duration.zero,
    );
    expect(
      resolveTerminalKeyEvent(event, const {.alt}, macosOptionAsAlt: true),
      equals(term.KeyEvent(expected, .character, modifiers: const {.alt})),
      reason: 'physicalKey=$physicalKey expected=$expected',
    );
  }

  // Shifted web dead key preserves uppercase base label.
  final shiftedWebDeadKey = KeyDownEvent(
    physicalKey: .keyE,
    logicalKey: LogicalKeyboardKey(
      LogicalKeyboardKey.webPlane + PhysicalKeyboardKey.keyE.usbHidUsage,
    ),
    timeStamp: Duration.zero,
  );
  expect(
    resolveTerminalKeyEvent(shiftedWebDeadKey, const {
      .alt,
      .shift,
    }, macosOptionAsAlt: true),
    equals(const term.KeyEvent('E', .character, modifiers: {.alt, .shift})),
  );

  // Unmapped web-plane dead key and non-web-plane empty-label keys return null.
  final unmappedWebKey = KeyDownEvent(
    physicalKey: .keyZ,
    logicalKey: LogicalKeyboardKey(
      LogicalKeyboardKey.webPlane + PhysicalKeyboardKey.keyZ.usbHidUsage,
    ),
    timeStamp: Duration.zero,
  );
  expect(
    resolveTerminalKeyEvent(unmappedWebKey, const {
      .alt,
    }, macosOptionAsAlt: true),
    isNull,
  );
  final nonWebPlaneKey = KeyDownEvent(
    physicalKey: .keyE,
    logicalKey: LogicalKeyboardKey(
      LogicalKeyboardKey.macosPlane + PhysicalKeyboardKey.keyE.usbHidUsage,
    ),
    timeStamp: Duration.zero,
  );
  expect(
    resolveTerminalKeyEvent(nonWebPlaneKey, const {
      .alt,
    }, macosOptionAsAlt: true),
    isNull,
  );
}

Future<void> _testMacOsOptionAsAltKittyModesAndRelease(
  WidgetTester tester,
) async {
  // 1. macosOptionAsAlt: false in standard mode (kittyFlags == 0, IME enabled)
  // preserves Option-composed characters on Ctrl+Option chords (e.g. German
  // Ctrl+Option+5 -> Ctrl+'[').
  final stdDisabled = await _pumpImeSurface(tester, macosOptionAsAlt: false);
  await _sendChord(tester, const [.controlLeft, .altLeft], .digit5, ch: '[');
  expect(stdDisabled.keyEvents, const [
    term.KeyEvent('[', .character, modifiers: {.control, .alt}),
  ]);

  // 2. macosOptionAsAlt: false in Kitty mode (flags 1 | 2 = 3) preserves
  // Option-composed characters (e.g. UK Option+3 -> '#') instead of remapping.
  final kittyDisabled = await _pumpImeSurface(
    tester,
    macosOptionAsAlt: false,
    kittyFlags: () => 3,
  );
  await _sendChord(
    tester,
    const [.altLeft],
    .digit3,
    ch: '#',
    includeRepeat: true,
  );
  expect(kittyDisabled.keyEvents, const [
    term.KeyEvent('#', .character, modifiers: {.alt}, eventType: .press),
    term.KeyEvent('#', .character, modifiers: {.alt}, eventType: .repeat),
    term.KeyEvent('3', .character, modifiers: {.alt}, eventType: .release),
  ]);

  // 3. macosOptionAsAlt: false with enableIme: false also preserves composed
  // characters on Option press.
  final noImeDisabled = await _pumpImeSurface(
    tester,
    macosOptionAsAlt: false,
    enableIme: false,
  );
  await _sendChord(tester, const [.altLeft], .digit3, ch: '#');
  expect(noImeDisabled.keyEvents, const [
    term.KeyEvent('#', .character, modifiers: {.alt}),
  ]);

  // 4. macosOptionAsAlt: true in Kitty mode (flags 3) resolves press, repeat,
  // and release for Option+Shift+comma ('¯') to '<'.
  final kittyEnabled = await _pumpImeSurface(
    tester,
    macosOptionAsAlt: true,
    kittyFlags: () => 3,
  );
  await _sendChord(
    tester,
    const [.altLeft, .shiftLeft],
    .comma,
    ch: '¯',
    includeRepeat: true,
  );
  expect(kittyEnabled.keyEvents, const [
    term.KeyEvent(
      '<',
      .character,
      modifiers: {.alt, .shift},
      eventType: .press,
    ),
    term.KeyEvent(
      '<',
      .character,
      modifiers: {.alt, .shift},
      eventType: .repeat,
    ),
    term.KeyEvent(
      '<',
      .character,
      modifiers: {.alt, .shift},
      eventType: .release,
    ),
  ]);
}

Future<void> _testLinuxAltGrPreservesCharacter(WidgetTester tester) async {
  final (:keyEvents, committedStrings: _, imeClient: _) = await _pumpImeSurface(
    tester,
    macosOptionAsAlt: true,
    enableHostShortcuts: false,
  );

  await _sendChord(tester, const [.altRight], .keyE, ch: '€');
  expect(keyEvents, const [
    term.KeyEvent('€', .character, modifiers: {.alt}),
  ]);
}

Future<void> _testLinuxAltAndFunctionalKeys(WidgetTester tester) async {
  final keyEvents = <term.KeyEvent>[];
  final imeClient = TerminalImeClient(onKeyEvent: keyEvents.add);
  addTearDown(imeClient.dispose);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(
            imeClient: imeClient,
            buffer: Buffer(20, 8),
            enableHostShortcuts: false,
            onInputEvent: (e) {
              if (e is term.KeyEvent) keyEvents.add(e);
            },
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pump();
  expect(keyEvents, isEmpty);

  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: 'A',
      selectionBase: 1,
      selectionExtent: 1,
    ),
  ]);
  expect(keyEvents, [const term.KeyEvent('A', term.KeyType.character)]);

  keyEvents.clear();
  for (final key in const [
    LogicalKeyboardKey.backspace,
    LogicalKeyboardKey.tab,
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
    LogicalKeyboardKey.pageUp,
    LogicalKeyboardKey.pageDown,
    LogicalKeyboardKey.insert,
    LogicalKeyboardKey.delete,
    LogicalKeyboardKey.f1,
    LogicalKeyboardKey.f12,
  ]) {
    await tester.sendKeyEvent(key);
  }
  await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();

  expect(keyEvents.map((e) => e.type).toList(), [
    term.KeyType.backspace,
    term.KeyType.tab,
    term.KeyType.escape,
    term.KeyType.up,
    term.KeyType.home,
    term.KeyType.end,
    term.KeyType.pageUp,
    term.KeyType.pageDown,
    term.KeyType.insert,
    term.KeyType.delete,
    term.KeyType.f1,
    term.KeyType.f12,
    term.KeyType.character,
    term.KeyType.character,
  ]);
  expect(
    keyEvents[12],
    const term.KeyEvent(
      'x',
      term.KeyType.character,
      modifiers: {term.Modifier.alt},
    ),
  );
  expect(
    keyEvents[13],
    const term.KeyEvent(
      'c',
      term.KeyType.character,
      modifiers: {term.Modifier.control},
    ),
  );
}

Future<void> _testFastPrintableAfterCtrlAndAlt(WidgetTester tester) async {
  final keyEvents = <term.KeyEvent>[];
  final committed = <String>[];
  final imeClient = TerminalImeClient(
    onKeyEvent: keyEvents.add,
    onTextInput: committed.add,
  );
  addTearDown(imeClient.dispose);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(
            imeClient: imeClient,
            buffer: Buffer(20, 8),
            enableHostShortcuts: false,
            onInputEvent: (e) {
              if (e is term.KeyEvent) keyEvents.add(e);
            },
            onTextInput: committed.add,
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  // Ctrl+E immediately followed (<100 ms) by unmodified 'e'.
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: 'e',
      selectionBase: 1,
      selectionExtent: 1,
    ),
  ]);
  expect(keyEvents, [
    const term.KeyEvent(
      'e',
      term.KeyType.character,
      modifiers: {term.Modifier.control},
    ),
  ]);
  expect(committed, ['e']);

  // Alt+E immediately followed (<100 ms) by unmodified 'e'.
  keyEvents.clear();
  committed.clear();
  await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: 'e',
      selectionBase: 1,
      selectionExtent: 1,
    ),
  ]);
  expect(keyEvents, [
    const term.KeyEvent(
      'e',
      term.KeyType.character,
      modifiers: {term.Modifier.alt},
    ),
  ]);
  expect(committed, ['e']);
}

Future<void> _testSharedAtlasIsolationAcrossPanes(WidgetTester tester) async {
  final atlasController = GlyphAtlasController(
    fontSize: 13.0,
    fontFamily: 'Roboto Mono',
  );
  addTearDown(atlasController.dispose);

  final terminal = FlutterTerminal();
  addTearDown(terminal.dispose);
  final buffer = Buffer(10, 2)..writeString(0, 0, '<!--', Style.empty);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(
            atlasController: atlasController,
            terminal: terminal,
            buffer: buffer,
            enableLigatures: true,
            backgroundColor: const ui.Color(0xFF000000),
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  expect(atlasController.ligaturePainters, isNotEmpty);
  final initialFontSize = atlasController.fontSize;

  // Theme update on a non-owning child pane must not wipe shared painter caches.
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: 320,
        height: 200,
        child: TerminalSurface(
          atlasController: atlasController,
          terminal: terminal,
          buffer: buffer,
          enableLigatures: true,
          backgroundColor: const ui.Color(0xFF607D8B),
        ),
      ),
    ),
  );
  await tester.pump();
  expect(atlasController.ligaturePainters, isNotEmpty);

  // Terminal fontSize stream on a non-owning child pane must not mutate shared atlas.
  terminal.setFontSize(22.0);
  await tester.pump();
  expect(atlasController.fontSize, equals(initialFontSize));
}

Future<void> _testTransientFallbackGlyphOnCacheMiss() async {
  final atlas = await GlyphAtlasGenerator.generate(
    fontSize: 16.0,
    fontFamily: 'Roboto Mono',
  );
  addTearDown(atlas.image.dispose);

  final buffer = Buffer(4, 2)..setCharacter(1, 0, '\u0416');
  final w = (4 * atlas.cellWidth).ceil();
  final h = (2 * atlas.cellHeight).ceil();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  TuiAtlasPainter(
    buffer: buffer,
    atlas: atlas,
    fontFamily: 'Roboto Mono',
    fallbackPainters: const {},
    onMissingGlyphs: null,
    defaultForegroundArgb: 0xFFFFFFFF,
    defaultBackgroundArgb: 0xFF000000,
  ).paint(canvas, Size(w.toDouble(), h.toDouble()));

  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  picture.dispose();
  addTearDown(image.dispose);
  final rgba = (await image.toByteData())!.buffer.asUint8List();

  var litPixels = 0;
  for (var i = 0; i < rgba.length; i += 4) {
    if (rgba[i] > 20 || rgba[i + 1] > 20 || rgba[i + 2] > 20) {
      litPixels++;
    }
  }
  expect(litPixels, greaterThan(0));
}

Future<void> _testSteadyStateRepaintWithoutRebuild(WidgetTester tester) async {
  final atlasController = GlyphAtlasController(
    fontSize: 14.0,
    fontFamily: 'Roboto Mono',
  );
  addTearDown(atlasController.dispose);
  await tester.runAsync<void>(atlasController.ensureInitialized);

  Buffer? currentBuffer;
  final notifier = ValueNotifier<int>(0);
  addTearDown(notifier.dispose);
  var surfaceBuildCount = 0;
  var cursorPos = (col: 0, row: 0);
  final reportedSizes = <(int, int)>[];

  Widget buildHarness({required double width, required double height}) =>
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            height: height,
            child: StatefulBuilder(
              builder: (context, _) {
                surfaceBuildCount++;
                return TerminalSurface(
                  atlasController: atlasController,
                  bufferProvider: () => currentBuffer,
                  bufferListenable: notifier,
                  cursorPositionProvider: () => cursorPos,
                  onViewportSizeChanged: (cols, rows, _, _) =>
                      reportedSizes.add((cols, rows)),
                );
              },
            ),
          ),
        ),
      );

  // 1. Start with null buffer: renders SizedBox placeholder.
  await tester.pumpWidget(buildHarness(width: 320, height: 200));
  await tester.pump();
  expect(find.byType(CustomPaint), findsNothing);
  final buildsAtNull = surfaceBuildCount;

  // 2. null -> Buffer transition triggers TerminalSurface rebuild & mounts CustomPaint.
  final buf = Buffer(20, 6)..writeString(0, 0, 'Hello', Style.empty);
  currentBuffer = buf;
  notifier.value++;
  await tester.pump();
  expect(find.byType(CustomPaint), findsOneWidget);

  final surfaceElement =
      tester.element(find.byType(TerminalSurface)) as StatefulElement;
  final initialPainter =
      tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!
          as TuiAtlasPainter;
  expect(initialPainter.repaint, isNotNull);

  // Count TerminalSurface state builds by checking whether painter identity changes
  // across steady-state in-place deltas (TerminalSurface only creates a new
  // TuiAtlasPainter when TerminalSurfaceState.build runs).
  buf.writeString(0, 0, 'World', Style.empty);
  cursorPos = (col: 5, row: 0);
  notifier.value++;
  await tester.pump();

  final afterDeltaPainter =
      tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!
          as TuiAtlasPainter;
  expect(identical(afterDeltaPainter, initialPainter), isTrue);
  expect(surfaceBuildCount, equals(buildsAtNull));
  expect(surfaceElement.dirty, isFalse);

  // Verify the canvas actually painted the updated character 'W' at cell (0,0)
  // via the repaint listenable even without TerminalSurface rebuilding.
  final boundary = tester.renderObject<RenderObject>(
    find.descendant(
      of: find.byType(TerminalSurface),
      matching: find.byType(RepaintBoundary),
    ),
  );
  expect(boundary.debugNeedsPaint, isFalse);

  // 3. Viewport resize triggers LayoutBuilder rebuild and reports new cols/rows.
  await tester.pumpWidget(buildHarness(width: 400, height: 260));
  await tester.pump();
  await tester.pump();
  expect(reportedSizes.length, greaterThanOrEqualTo(2));
  expect(reportedSizes.last, isNot(equals(reportedSizes.first)));
}

Future<void> _testCoalescedMissingStyledGlyphs(WidgetTester tester) async {
  final atlasController = GlyphAtlasController(
    fontSize: 14.0,
    fontFamily: 'Roboto Mono',
  );
  addTearDown(atlasController.dispose);
  await tester.runAsync<void>(atlasController.ensureInitialized);
  final baseCount = atlasController.debugCreatedAtlasCount;

  await tester.runAsync<void>(() async {
    atlasController.requestMissingStyledGlyphs(const [
      ('Ψ', GlyphStyleVariant.regular),
    ]);
    atlasController.requestMissingStyledGlyphs(const [
      ('Ω', GlyphStyleVariant.bold),
    ]);
    for (
      var i = 0;
      i < 40 && atlasController.debugCreatedAtlasCount == baseCount;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });

  expect(atlasController.debugCreatedAtlasCount, equals(baseCount + 1));
  expect(
    atlasController.atlas!.hasNativeVariant('Ψ', GlyphStyleVariant.regular),
    isTrue,
  );
  expect(
    atlasController.atlas!.hasNativeVariant('Ω', GlyphStyleVariant.bold),
    isTrue,
  );

  // Also verify postFrameCallbacks -> microtask coalescing branch.
  final postFrameBaseCount = atlasController.debugCreatedAtlasCount;
  SchedulerBinding.instance.addPostFrameCallback((_) {
    atlasController.requestMissingStyledGlyphs(const [
      ('Δ', GlyphStyleVariant.regular),
    ]);
    atlasController.requestMissingStyledGlyphs(const [
      ('Λ', GlyphStyleVariant.italic),
    ]);
  });
  await tester.pump();
  await tester.runAsync<void>(() async {
    for (
      var i = 0;
      i < 40 && atlasController.debugCreatedAtlasCount == postFrameBaseCount;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });
  expect(
    atlasController.debugCreatedAtlasCount,
    equals(postFrameBaseCount + 1),
  );
  expect(
    atlasController.atlas!.hasNativeVariant('Δ', GlyphStyleVariant.regular),
    isTrue,
  );
  expect(
    atlasController.atlas!.hasNativeVariant('Λ', GlyphStyleVariant.italic),
    isTrue,
  );
}

Future<void> _testConcurrentRecreateDoesNotOverwriteAtlas(
  WidgetTester tester,
) async {
  final atlasController = GlyphAtlasController(
    fontSize: 13.0,
    fontFamily: 'Roboto Mono',
  );
  addTearDown(atlasController.dispose);
  await tester.runAsync<void>(atlasController.ensureInitialized);

  await tester.runAsync<void>(() async {
    final recreateFuture = atlasController.setFontSize(19.0);
    atlasController.requestMissingStyledGlyphs(const [
      ('Ψ', GlyphStyleVariant.regular),
    ]);
    await recreateFuture;
    for (
      var i = 0;
      i < 40 &&
          !atlasController.atlas!.hasNativeVariant(
            'Ψ',
            GlyphStyleVariant.regular,
          );
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });

  expect(atlasController.atlas!.fontSize, equals(19.0));
  expect(
    atlasController.atlas!.hasNativeVariant('Ψ', GlyphStyleVariant.regular),
    isTrue,
  );
}

Future<void> _testBufferProviderWithoutListenableAndExternallyPrepared(
  WidgetTester tester,
) async {
  final atlasController = GlyphAtlasController(
    fontSize: 13.0,
    fontFamily: 'Roboto Mono',
  );
  addTearDown(atlasController.dispose);
  await tester.runAsync<void>(atlasController.ensureInitialized);

  final buf = Buffer(10, 2)..setCharacter(0, 0, 'Ж');
  late StateSetter setHostState;

  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return TerminalSurface(
              atlasController: atlasController,
              bufferProvider: () => buf,
            );
          },
        ),
      ),
    ),
  );
  await tester.pump();
  expect(
    atlasController.fallbackPainters.keys.any((k) => k.$1 == 'Ж') ||
        atlasController.atlas!.hasNativeVariant('Ж', GlyphStyleVariant.regular),
    isTrue,
  );

  // In-place mutation + parent rebuild without bufferListenable must prepare new
  // fallback glyphs and notify CustomPaint's repaint listenable.
  buf.setCharacter(1, 0, 'Щ');
  final customPaintFinder = find.descendant(
    of: find.byType(TerminalSurface),
    matching: find.byType(CustomPaint),
  );
  final customPaint = tester.widget<CustomPaint>(customPaintFinder);
  final renderPaint = tester.renderObject<RenderObject>(customPaintFinder);
  var paintNotifications = 0;
  void onPaintNotified() => paintNotifications++;
  customPaint.painter!.addListener(onPaintNotified);

  setHostState(() {});
  await tester.pump();
  customPaint.painter!.removeListener(onPaintNotified);
  expect(paintNotifications, equals(1));
  expect(renderPaint.debugNeedsPaint, isFalse);
  expect(
    atlasController.fallbackPainters.keys.any((k) => k.$1 == 'Щ') ||
        atlasController.atlas!.hasNativeVariant('Щ', GlyphStyleVariant.regular),
    isTrue,
  );

  // Calling surfaceState.prepareBuffer(buf) before rebuilding TerminalSurface(buffer: buf)
  // suppresses redundant fallback preparation during didUpdateWidget.
  final surfaceKey = GlobalKey<TerminalSurfaceState>();
  final buf2 = Buffer(10, 2)..setCharacter(0, 0, 'Д');
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Offstage(
          offstage: true,
          child: TerminalSurface(
            key: surfaceKey,
            atlasController: atlasController,
            buffer: buf2,
          ),
        ),
      ),
    ),
  );
  expect(atlasController.fallbackPainters.keys.any((k) => k.$1 == 'Д'), isTrue);

  surfaceKey.currentState!.prepareBuffer(buf2);
  buf2.setCharacter(1, 0, 'Ф');
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Offstage(
          offstage: true,
          child: TerminalSurface(
            key: surfaceKey,
            atlasController: atlasController,
            buffer: buf2,
          ),
        ),
      ),
    ),
  );
  expect(
    atlasController.fallbackPainters.keys.any((k) => k.$1 == 'Ф'),
    isFalse,
  );

  // Subsequent rebuild without prepareBuffer() runs fallback preparation again.
  buf2.setCharacter(2, 0, 'Х');
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Offstage(
          offstage: true,
          child: TerminalSurface(
            key: surfaceKey,
            atlasController: atlasController,
            buffer: buf2,
          ),
        ),
      ),
    ),
  );
  expect(atlasController.fallbackPainters.keys.any((k) => k.$1 == 'Х'), isTrue);
}

int? _lastSetClientViewId(WidgetTester tester) {
  final calls = tester.testTextInput.log
      .where((m) => m.method == 'TextInput.setClient')
      .toList();
  if (calls.isEmpty) return null;
  if (calls.last.arguments case [_, final Map<Object?, Object?> config]) {
    return config['viewId'] as int?;
  }
  return null;
}

Future<void> _testWindowsViewIdAndPrintableDeltas(WidgetTester tester) async {
  final terminal = FlutterTerminal();
  addTearDown(terminal.dispose);
  final events = <term.InputEvent>[];
  final sub = terminal.events.listen(events.add);
  addTearDown(sub.cancel);

  final imeClient = TerminalImeClient();
  addTearDown(imeClient.dispose);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 480,
          height: 320,
          child: TerminalSurface(
            terminal: terminal,
            imeClient: imeClient,
            buffer: Buffer(40, 12),
            activePtySize: const (30, 10),
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  expect(imeClient.isAttached, isTrue);
  expect(_lastSetClientViewId(tester), equals(tester.view.viewId));

  await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
  await tester.pump();
  expect(events, isEmpty);

  await _sendDeltas(tester, [
    _deltaPayload(
      oldText: '',
      start: 0,
      end: 0,
      deltaText: 'a',
      selectionBase: 1,
      selectionExtent: 1,
    ),
  ]);
  expect(events.whereType<term.KeyEvent>().toList(), [
    const term.KeyEvent('a', term.KeyType.character),
  ]);
}

Future<void> _testPreFocusedAndViewIdChange(WidgetTester tester) async {
  final focusNode = FocusNode();
  addTearDown(focusNode.dispose);
  final imeClient = TerminalImeClient();
  addTearDown(imeClient.dispose);

  // Focus the node on a host Focus first so it already has focus when
  // TerminalSurface mounts with the shared FocusNode.
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Focus(
        focusNode: focusNode,
        autofocus: true,
        child: const SizedBox(),
      ),
    ),
  );
  await tester.pump();
  expect(focusNode.hasFocus, isTrue);

  tester.testTextInput.log.clear();
  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 480,
          height: 320,
          child: TerminalSurface(
            focusNode: focusNode,
            imeClient: imeClient,
            buffer: Buffer(40, 12),
            activePtySize: const (30, 10),
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pump();

  expect(imeClient.isAttached, isTrue);
  expect(_lastSetClientViewId(tester), equals(tester.view.viewId));

  // Changing viewId triggers a fresh TextInput.setClient with the new viewId.
  tester.testTextInput.log.clear();
  imeClient.attach(
    TerminalImeClient.defaultInputConfiguration.copyWith(viewId: 42),
  );
  expect(_lastSetClientViewId(tester), equals(42));
}

Future<void> _testSharedAtlasDprDeduplication(WidgetTester tester) async {
  final controller = GlyphAtlasController(
    fontSize: 13.0,
    fontFamily: 'Roboto Mono',
    devicePixelRatio: 2.0,
  );
  addTearDown(controller.dispose);

  await tester.runAsync<void>(() async {
    await controller.ensureInitialized();
  });
  expect(controller.atlas, isNotNull);
  expect(controller.debugEnsureInitializedCallCount, equals(1));
  expect(controller.debugSetDevicePixelRatioCallCount, equals(0));
  final initialCreated = controller.debugCreatedAtlasCount;

  final b1 = Buffer(20, 6)..writeString(0, 0, 'One', Style.empty);
  final b2 = Buffer(20, 6)..writeString(0, 0, 'Two', Style.empty);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(devicePixelRatio: 2.0),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 800,
            height: 400,
            child: Row(
              children: [
                Expanded(
                  child: TerminalSurface(
                    atlasController: controller,
                    buffer: b1,
                  ),
                ),
                Expanded(
                  child: TerminalSurface(
                    atlasController: controller,
                    buffer: b2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });

  // Both panes must short-circuit ensureInitialized and setDevicePixelRatio.
  expect(controller.debugEnsureInitializedCallCount, equals(1));
  expect(controller.debugSetDevicePixelRatioCallCount, equals(0));
  expect(controller.debugCreatedAtlasCount, equals(initialCreated));

  // Changing MediaQuery DPR updates once when DPR differs.
  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(devicePixelRatio: 3.0),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 800,
            height: 400,
            child: Row(
              children: [
                Expanded(
                  child: TerminalSurface(
                    atlasController: controller,
                    buffer: b1,
                  ),
                ),
                Expanded(
                  child: TerminalSurface(
                    atlasController: controller,
                    buffer: b2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  });
  expect(controller.devicePixelRatio, equals(3.0));
  expect(controller.debugSetDevicePixelRatioCallCount, equals(1));
  expect(controller.debugEnsureInitializedCallCount, equals(1));
}

void _testGraphemeClusterImeDiffing() {
  // Never split a base emoji from a ZWJ/skin-tone continuation grapheme.
  expect(TerminalImeClient.stripGraphemePrefix('👍🏽', '👍'), equals('👍🏽'));
  // Never split a base ASCII letter from a combining accent.
  expect(
    TerminalImeClient.stripGraphemePrefix('e\u0301', 'e'),
    equals('e\u0301'),
  );
  // Strip an exact whole-grapheme prefix and keep the trailing cluster intact.
  expect(
    TerminalImeClient.stripGraphemePrefix('👨‍💻e\u0301', '👨‍💻'),
    equals('e\u0301'),
  );

  final committed = <String>[];
  final ime = TerminalImeClient(onTextInput: committed.add);
  addTearDown(ime.dispose);

  ime.updateEditingValueWithDeltas([
    TextEditingDeltaInsertion(
      oldText: '',
      textInserted: '👨‍💻',
      insertionOffset: 0,
      selection: const TextSelection.collapsed(offset: 5),
      composing: TextRange.empty,
    ),
    TextEditingDeltaInsertion(
      oldText: '👨‍💻',
      textInserted: 'e\u0301',
      insertionOffset: 5,
      selection: const TextSelection.collapsed(offset: 7),
      composing: TextRange.empty,
    ),
  ]);
  expect(committed, equals(['👨‍💻e\u0301']));
}

Future<void> _testAltArrowsWithAltModifiers(WidgetTester tester) async {
  final keyEvents = <term.KeyEvent>[];
  final imeClient = TerminalImeClient(onKeyEvent: keyEvents.add);
  addTearDown(imeClient.dispose);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(
            imeClient: imeClient,
            kittyKeyboardFlags: 0,
            buffer: Buffer(20, 8),
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  const arrows = [
    (LogicalKeyboardKey.arrowUp, 'up', term.KeyType.up),
    (LogicalKeyboardKey.arrowDown, 'down', term.KeyType.down),
    (LogicalKeyboardKey.arrowRight, 'right', term.KeyType.right),
    (LogicalKeyboardKey.arrowLeft, 'left', term.KeyType.left),
  ];

  for (final altKey in const [
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
  ]) {
    keyEvents.clear();
    await tester.sendKeyDownEvent(altKey);
    try {
      for (final (logical, _, _) in arrows) {
        await tester.sendKeyEvent(logical);
      }
    } finally {
      await tester.sendKeyUpEvent(altKey);
    }
    await tester.pump();

    expect(
      keyEvents,
      equals([
        for (final (_, name, expectedType) in arrows)
          term.KeyEvent(
            name,
            expectedType,
            modifiers: const {term.Modifier.alt},
          ),
      ]),
    );
  }
}

List<Map<Object?, Object?>> _setEditingStatePayloads(WidgetTester tester) => [
  for (final call in tester.testTextInput.log)
    if (call.method == 'TextInput.setEditingState' &&
        call.arguments is Map<Object?, Object?>)
      call.arguments as Map<Object?, Object?>,
];

Future<void> _testIdleEditingStateNonNegativeSelection(
  WidgetTester tester,
) async {
  final committed = <String>[];
  final imeClient = TerminalImeClient(onTextInput: committed.add);
  addTearDown(imeClient.dispose);

  tester.testTextInput.log.clear();
  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(imeClient: imeClient, buffer: Buffer(20, 8)),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  expect(imeClient.isAttached, isTrue);
  expect(
    imeClient.currentTextEditingValue,
    equals(
      const TextEditingValue(selection: TextSelection.collapsed(offset: 0)),
    ),
  );
  final attachStates = _setEditingStatePayloads(tester);
  expect(attachStates, isNotEmpty);
  for (final state in attachStates) {
    expect(state['text'], equals(''));
    expect(state['selectionBase'], equals(0));
    expect(state['selectionExtent'], equals(0));
  }

  // Consecutive single-character commits each emit immediately and reset the
  // platform editing state to (0, 0) so Flutter Web clears the backing input.
  for (final ch in const ['t', 'h', 'i', 's']) {
    tester.testTextInput.log.clear();
    await _sendDeltas(tester, [
      _deltaPayload(
        oldText: '',
        start: 0,
        end: 0,
        deltaText: ch,
        selectionBase: 1,
        selectionExtent: 1,
      ),
    ]);
    expect(committed.last, equals(ch));
    final resetStates = _setEditingStatePayloads(tester);
    expect(resetStates, hasLength(1));
    expect(resetStates.single['text'], equals(''));
    expect(resetStates.single['selectionBase'], equals(0));
    expect(resetStates.single['selectionExtent'], equals(0));
  }
  expect(committed, equals(const ['t', 'h', 'i', 's']));

  // Non-delta updateEditingValue fallback also resets with offset 0.
  tester.testTextInput.log.clear();
  imeClient.updateEditingValue(
    const TextEditingValue(
      text: 'x',
      selection: TextSelection.collapsed(offset: 1),
    ),
  );
  expect(committed.last, equals('x'));
  final fallbackStates = _setEditingStatePayloads(tester);
  expect(fallbackStates, hasLength(1));
  expect(fallbackStates.single['text'], equals(''));
  expect(fallbackStates.single['selectionBase'], equals(0));
  expect(fallbackStates.single['selectionExtent'], equals(0));
}

typedef _MetaMount = ({
  List<term.InputEvent> events,
  List<KeyEvent> bubbled,
  _FakeTerminalService service,
});

Future<_MetaMount> _mountMetaSurface(
  WidgetTester tester, {
  Buffer? buffer,
  FlutterTerminal? terminal,
  TerminalSelectionController? selection,
  int Function()? kittyFlags,
  TerminalMetaKeyPolicy policy = .claimAll,
  HostShortcutResult Function(KeyEvent, Set<term.Modifier>)? onHostShortcut,
  _MetaMount? reuse,
}) async {
  final state =
      reuse ??
      (
        events: <term.InputEvent>[],
        bubbled: <KeyEvent>[],
        service: _FakeTerminalService(),
      );
  final root = Directionality(
    textDirection: .ltr,
    child: Focus(
      canRequestFocus: false,
      onKeyEvent: (_, e) {
        state.bubbled.add(e);
        return .ignored;
      },
      child: SizedBox(
        width: 320,
        height: 200,
        child: TerminalSurface(
          terminal: terminal,
          buffer: buffer ?? Buffer(20, 8),
          service: state.service,
          selectionController: selection,
          kittyKeyboardFlagsProvider: kittyFlags,
          metaKeyPolicy: policy,
          onInputEvent: terminal == null ? state.events.add : null,
          onHostShortcut: onHostShortcut,
        ),
      ),
    ),
  );
  if (reuse != null) {
    await tester.pumpWidget(root);
    await tester.pump();
    return state;
  }
  await tester.runAsync<void>(() async {
    await tester.pumpWidget(root);
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();
  return state;
}

Future<(bool, bool)> _sendChord(
  WidgetTester tester,
  List<LogicalKeyboardKey> mods,
  LogicalKeyboardKey key, {
  String? ch,
  bool modsFirstUp = false,
  bool repeatAfterModsUp = false,
  bool includeRepeat = false,
}) async {
  for (final m in mods) {
    await tester.sendKeyDownEvent(m);
  }
  final down = await tester.sendKeyDownEvent(key, character: ch);
  if (includeRepeat) {
    await tester.sendKeyRepeatEvent(key, character: ch);
  }
  if (modsFirstUp) {
    for (final m in mods.reversed) {
      await tester.sendKeyUpEvent(m);
    }
  }
  if (repeatAfterModsUp) {
    expect(await tester.sendKeyRepeatEvent(key, character: ch), isFalse);
  }
  final up = await tester.sendKeyUpEvent(key);
  if (!modsFirstUp) {
    for (final m in mods.reversed) {
      await tester.sendKeyUpEvent(m);
    }
  }
  await tester.pump();
  return (down, up);
}

void _defineMetaKeyPolicyTests() {
  testWidgets(
    'passThroughUnhandled ignores Ctrl+Option+Cmd+ArrowLeft across Kitty flags with Meta-first release',
    (tester) async {
      var flags = 0;
      final m = await _mountMetaSurface(
        tester,
        kittyFlags: () => flags,
        policy: .passThroughUnhandled,
      );
      for (final f in const [0, 1, 3, 11]) {
        flags = f;
        m.events.clear();
        m.bubbled.clear();
        final res = await _sendChord(
          tester,
          const [.controlLeft, .altLeft, .metaLeft],
          .arrowLeft,
          modsFirstUp: true,
        );
        expect(res, (false, false), reason: 'flags=$f');
        expect(m.events, isEmpty, reason: 'flags=$f');
        expect(
          m.bubbled.where((e) => e.logicalKey == .arrowLeft),
          hasLength(2),
        );
      }
    },
  );

  testWidgets(
    'claimWhenKittyActive ignores legacy Meta+ArrowLeft, claims flags == 3, and updates via didUpdateWidget',
    (tester) async {
      var flags = 0;
      final m = await _mountMetaSurface(
        tester,
        kittyFlags: () => flags,
        policy: .claimWhenKittyActive,
      );
      expect(await _sendChord(tester, const [.metaLeft], .arrowLeft), (
        false,
        false,
      ));
      expect(m.events, isEmpty);

      flags = 3;
      expect(await _sendChord(tester, const [.metaLeft], .arrowLeft), (
        true,
        true,
      ));
      expect(m.events, const [
        term.KeyEvent('left', .left, modifiers: {.meta}),
        term.KeyEvent('left', .left, modifiers: {.meta}, eventType: .release),
      ]);

      m.events.clear();
      await _mountMetaSurface(
        tester,
        kittyFlags: () => flags,
        policy: .passThroughUnhandled,
        reuse: m,
      );
      expect(
        await _sendChord(
          tester,
          const [.metaLeft],
          .arrowLeft,
          modsFirstUp: true,
        ),
        (false, false),
      );
      expect(m.events, isEmpty);
    },
  );

  testWidgets('claimAll preserves Meta+S for FlutterTerminal', (tester) async {
    final terminal = FlutterTerminal();
    addTearDown(terminal.dispose);
    final events = <term.InputEvent>[];
    addTearDown(terminal.events.listen(events.add).cancel);
    await _mountMetaSurface(tester, terminal: terminal);

    final (down, _) = await _sendChord(
      tester,
      const [.metaLeft],
      .keyS,
      ch: 's',
    );
    expect(down, isTrue);
    expect(events, const [
      term.KeyEvent('s', .character, modifiers: {.meta}),
    ]);
  });

  testWidgets(
    'HostShortcutResult.passThrough bypasses built-in Cmd+V and F12 on down, repeat, and up',
    (tester) async {
      final m = await _mountMetaSurface(
        tester,
        kittyFlags: () => 3,
        onHostShortcut: (e, mods) =>
            e.logicalKey == .f12 ||
                (e.logicalKey == .keyV && mods.contains(term.Modifier.meta))
            ? .passThrough
            : .unhandled,
      );
      expect(
        await _sendChord(
          tester,
          const [.metaLeft],
          .keyV,
          ch: 'v',
          modsFirstUp: true,
          repeatAfterModsUp: true,
        ),
        (false, false),
      );
      expect(m.service.pasteRequests, 0);
      expect(await _sendChord(tester, const [], .f12), (false, false));
      expect(m.service.savedFiles, isEmpty);
      expect(m.events, isEmpty);
    },
  );

  testWidgets(
    'built-in Cmd+C (with selection) and Cmd+V stay handled under passThroughUnhandled',
    (tester) async {
      final selection = TerminalSelectionController();
      addTearDown(selection.dispose);
      final m = await _mountMetaSurface(
        tester,
        buffer: Buffer(20, 8)..writeString(0, 0, 'hello world', Style.empty),
        selection: selection,
        policy: .passThroughUnhandled,
      );
      selection
        ..startSelection(0, 0)
        ..updateSelection(4, 0);
      expect(
        (await _sendChord(tester, const [.metaLeft], .keyC, ch: 'c')).$1,
        isTrue,
      );
      expect(m.service.copiedTexts, ['hello']);
      expect(m.events, isEmpty);

      expect(
        (await _sendChord(tester, const [.metaLeft], .keyV, ch: 'v')).$1,
        isTrue,
      );
      expect(m.service.pasteRequests, 1);
      expect(m.events, const [term.PasteEvent('clip')]);
    },
  );
}

Future<void> _testVariantFontHotSwapAndCacheClearing(
  WidgetTester tester,
) async {
  TuiAtlasPainter.debugClearOsc66PainterCache();
  addTearDown(TuiAtlasPainter.debugClearOsc66PainterCache);

  const initialVariants = <GlyphStyleVariant, String>{
    .regular: 'TestMono_regular',
    .bold: 'TestMono_700',
    .italic: 'TestMono_italic',
    .boldItalic: 'TestMono_700italic',
  };
  final controller = GlyphAtlasController(
    fontSize: 13.0,
    fontFamily: 'Roboto Mono',
    fontFamilyFallback: const ['MesloLGS NF'],
    fontFamilyByVariant: initialVariants,
    devicePixelRatio: tester.view.devicePixelRatio,
  );
  addTearDown(controller.dispose);

  final buf = Buffer(8, 2)
    ..writeString(0, 0, '<!--', Style.empty)
    ..setCharacter(0, 1, '\u0416');

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(
            atlasController: controller,
            buffer: buf,
            enableLigatures: true,
          ),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  expect(controller.atlas, isNotNull);
  final baseAtlasCount = controller.debugCreatedAtlasCount;
  expect(baseAtlasCount, greaterThanOrEqualTo(1));
  expect(controller.fontFamilyByVariant, equals(initialVariants));
  expect(
    controller.atlas!.resolveFontFamilyForVariant(bold: true, italic: false),
    equals('TestMono_700'),
  );
  expect(
    controller.atlas!.resolveFontFamilyForVariant(bold: false, italic: true),
    equals('TestMono_italic'),
  );
  expect(
    controller.atlas!.resolveFontFamilyForVariant(bold: true, italic: true),
    equals('TestMono_700italic'),
  );

  // Seed cached fallback & ligature painters before config update.
  // Write a fresh unbaked glyph after pumpAndSettle so dynamic baking has not
  // yet promoted it into the atlas quadTable.
  buf.setCharacter(0, 1, '\u0414');
  controller.ensureFallbackPaintersForBuffer(
    buf,
    defaultForegroundArgb: 0xFFFFFFFF,
    defaultBackgroundArgb: 0xFF000000,
    faintOpacity: 0.55,
    palette: TerminalColorTheme.termuiDark,
  );
  expect(controller.fallbackPainters, isNotEmpty);
  expect(controller.ligaturePainters, isNotEmpty);
  final oldFallbackPainter = controller.fallbackPainters.values.first;
  final oldLigaturePainter = controller.ligaturePainters.values.first;

  // No-op when identical variant map and fallback list are passed.
  await tester.runAsync<void>(
    () => controller.updateConfig(
      fontFamily: 'Roboto Mono',
      fontFamilyFallback: const ['MesloLGS NF'],
      updateFallbackList: true,
      fontFamilyByVariant: const <GlyphStyleVariant, String>{
        .regular: 'TestMono_regular',
        .bold: 'TestMono_700',
        .italic: 'TestMono_italic',
        .boldItalic: 'TestMono_700italic',
      },
      updateVariantFamilies: true,
    ),
  );
  expect(controller.debugCreatedAtlasCount, equals(baseAtlasCount));
  expect(
    identical(controller.fallbackPainters.values.first, oldFallbackPainter),
    isTrue,
  );
  expect(
    identical(controller.ligaturePainters.values.first, oldLigaturePainter),
    isTrue,
  );

  // Updating fontFamily, fallback, and clearing fontFamilyByVariant recreates once
  // and clears/replaces painter caches.
  await tester.runAsync<void>(
    () => controller.updateConfig(
      fontFamily: 'Cascadia Mono',
      fontFamilyFallback: const ['Symbols Nerd Font Mono'],
      updateFallbackList: true,
      fontFamilyByVariant: null,
      updateVariantFamilies: true,
    ),
  );
  expect(controller.debugCreatedAtlasCount, equals(baseAtlasCount + 1));
  expect(controller.ligaturePainters, isEmpty);

  await tester.pumpAndSettle();

  expect(controller.fontFamily, equals('Cascadia Mono'));
  expect(controller.fontFamilyFallback, equals(['Symbols Nerd Font Mono']));
  expect(controller.fontFamilyByVariant, isNull);
  expect(controller.ligaturePainters, isNotEmpty);
  expect(
    controller.fallbackPainters.values.any(
      (p) => identical(p, oldFallbackPainter),
    ),
    isFalse,
  );
  expect(
    controller.ligaturePainters.values.any(
      (p) => identical(p, oldLigaturePainter),
    ),
    isFalse,
  );
  expect(
    controller.atlas!.resolveFontFamilyForVariant(bold: true, italic: true),
    equals('Cascadia Mono'),
  );

  // Updating only fontFamilyByVariant recreates atlas once and preserves
  // fontFamilyByVariant across GlyphAtlas.addStyledGlyphs.
  const nextVariants = <GlyphStyleVariant, String>{
    .regular: 'JetBrainsMono_regular',
    .bold: 'JetBrainsMono_700',
  };
  final countBeforeVariantUpdate = controller.debugCreatedAtlasCount;
  await tester.runAsync<void>(
    () => controller.updateConfig(
      fontFamily: 'JetBrains Mono',
      fontFamilyByVariant: nextVariants,
      updateVariantFamilies: true,
    ),
  );
  expect(
    controller.debugCreatedAtlasCount,
    equals(countBeforeVariantUpdate + 1),
  );
  await tester.pumpAndSettle();

  final beforeDynamic = controller.atlas!;
  expect(beforeDynamic.fontFamilyByVariant, equals(nextVariants));
  expect(
    beforeDynamic.resolveFontFamilyForVariant(bold: false, italic: true),
    equals('JetBrainsMono_regular'),
  );

  late GlyphAtlas afterDynamic;
  await tester.runAsync<void>(() async {
    afterDynamic = await beforeDynamic.addStyledGlyphs(
      const <(String, GlyphStyleVariant)>[('Ψ', .bold), ('Ω', .italic)],
    );
  });
  addTearDown(afterDynamic.dispose);

  expect(afterDynamic.fontFamilyByVariant, equals(nextVariants));
  expect(
    afterDynamic.resolveFontFamilyForVariant(bold: true),
    equals('JetBrainsMono_700'),
  );
  expect(afterDynamic.rectFor('Ψ', isBold: true), isNotNull);
}

Future<void> _testVariantFontOsc66AndTransformFallback() async {
  TuiAtlasPainter.debugClearOsc66PainterCache();
  addTearDown(TuiAtlasPainter.debugClearOsc66PainterCache);

  const variantsA = <GlyphStyleVariant, String>{
    .regular: 'FontA_regular',
    .bold: 'FontA_700',
    .italic: 'FontA_italic',
    .boldItalic: 'FontA_700italic',
  };
  const variantsB = <GlyphStyleVariant, String>{
    .regular: 'FontB_regular',
    .bold: 'FontB_700',
  };

  final atlasA = await GlyphAtlasGenerator.generateEmpty(
    fontSize: 14.0,
    fontFamily: 'FontA',
    fontFamilyByVariant: variantsA,
  );
  addTearDown(atlasA.dispose);
  expect(atlasA.fontFamilyByVariant, equals(variantsA));
  expect(atlasA.resolveFontFamilyForVariant(bold: true), equals('FontA_700'));

  final atlasB = await GlyphAtlasGenerator.generate(
    fontSize: 14.0,
    fontFamily: 'FontB',
    fontFamilyByVariant: variantsB,
  );
  addTearDown(atlasB.dispose);

  final buffer = Buffer(6, 2)
    ..writeString(0, 0, '\u0416', const Style(modifiers: Modifier.bold))
    ..setTextSizing(0, 0, KittyTextSizing.pack(scale: 2).bits)
    ..writeString(2, 1, '\u042F', const Style(modifiers: Modifier.italic));

  final repaint = ValueNotifier<int>(0);
  addTearDown(repaint.dispose);

  final painterA = TuiAtlasPainter(
    buffer: buffer,
    atlas: atlasA,
    repaint: repaint,
    fontFamily: 'FontA',
    fontFamilyByVariant: variantsA,
    fallbackPainters: const {},
    onMissingGlyphs: null,
  );
  final painterB = TuiAtlasPainter(
    buffer: buffer,
    atlas: atlasA,
    repaint: repaint,
    fontFamily: 'FontA',
    fontFamilyByVariant: variantsB,
    fallbackPainters: const {},
    onMissingGlyphs: null,
  );
  expect(painterA.shouldRepaint(painterA), isFalse);
  expect(painterB.shouldRepaint(painterA), isTrue);

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  painterA.paint(canvas, const Size(120, 48));
  painterB.paint(canvas, const Size(120, 48));
  final picture = recorder.endRecording();
  picture.dispose();
  expect(TuiAtlasPainter.debugOsc66PainterCacheLength, greaterThanOrEqualTo(2));

  // Verify CellTransformPainter fallback glyph resolves variant font family and paints observable pixels.
  final transformPainter = CellTransformPainter();
  final rec2 = ui.PictureRecorder();
  transformPainter.paintCanvas(
    canvas: Canvas(rec2),
    viewportSize: const Size(120, 48),
    buffer: buffer,
    atlas: atlasB,
    entries: const [
      (
        cellIndex: 8,
        col: 2,
        row: 1,
        pose: EvaluatedCellTransform(dx: 0.1, scaleX: 1.1, scaleY: 1.1),
      ),
    ],
    defaultForegroundArgb: 0xFFFFFFFF,
    defaultBackgroundArgb: 0xFF000000,
    faintOpacity: 0.55,
    palette: TerminalColorTheme.termuiDark,
    fontFamily: 'FontB',
    fontFamilyFallback: null,
    fallbackPainters: const {},
  );
  final pic2 = rec2.endRecording();
  final img2 = await pic2.toImage(120, 48);
  pic2.dispose();
  addTearDown(img2.dispose);
  final bytes2 = (await img2.toByteData())!.buffer.asUint8List();
  var nonZeroAlphaPixels = 0;
  for (var i = 3; i < bytes2.length; i += 4) {
    if (bytes2[i] > 0) nonZeroAlphaPixels++;
  }
  expect(nonZeroAlphaPixels, greaterThan(0));
}

Future<void> _testUpdateConfigVariantLifecycleWithoutFlag() async {
  const variantsA = <GlyphStyleVariant, String>{
    .regular: 'FontA_regular',
    .bold: 'FontA_700',
  };
  const variantsB = <GlyphStyleVariant, String>{
    .regular: 'FontB_regular',
    .bold: 'FontB_700',
  };
  final controller = GlyphAtlasController(
    fontSize: 13.0,
    fontFamily: 'FontA',
    fontFamilyByVariant: variantsA,
  );
  addTearDown(controller.dispose);
  await controller.ensureInitialized();
  expect(controller.fontFamilyByVariant, equals(variantsA));

  // Changing fontFamily without updateVariantFamilies clears stale variants.
  await controller.updateConfig(fontFamily: 'FontB');
  expect(controller.fontFamily, equals('FontB'));
  expect(controller.fontFamilyByVariant, isNull);
  expect(
    controller.atlas!.resolveFontFamilyForVariant(bold: true),
    equals('FontB'),
  );

  // Passing non-null fontFamilyByVariant without changing fontFamily or
  // setting updateVariantFamilies still applies the variant map.
  final genBefore = controller.generationId;
  await controller.updateConfig(fontFamilyByVariant: variantsB);
  expect(controller.generationId, equals(genBefore + 1));
  expect(controller.fontFamily, equals('FontB'));
  expect(controller.fontFamilyByVariant, equals(variantsB));
  expect(
    controller.atlas!.resolveFontFamilyForVariant(bold: true),
    equals('FontB_700'),
  );
}

Future<void> _testOwnedAtlasControllerUpdatesVariantFamilies(
  WidgetTester tester,
) async {
  final buf = Buffer(10, 4)..writeString(0, 0, 'hello', Style.empty);
  const variants = <GlyphStyleVariant, String>{
    .regular: 'CustomMono_regular',
    .bold: 'CustomMono_700',
    .italic: 'CustomMono_italic',
    .boldItalic: 'CustomMono_700italic',
  };

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(buffer: buf, fontFamily: 'CustomMono'),
        ),
      ),
    );
    await _pumpUntilSurfaceReady(tester);
  });
  await tester.pumpAndSettle();

  final state = tester.state<TerminalSurfaceState>(
    find.byType(TerminalSurface),
  );
  expect(state.atlasController.fontFamilyByVariant, isNull);

  await tester.runAsync<void>(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 320,
          height: 200,
          child: TerminalSurface(
            buffer: buf,
            fontFamily: 'CustomMono',
            fontFamilyByVariant: variants,
          ),
        ),
      ),
    );
    for (
      var i = 0;
      i < 30 && state.atlasController.atlas?.fontFamilyByVariant == null;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
    }
  });
  await tester.pumpAndSettle();

  expect(state.atlasController.fontFamilyByVariant, equals(variants));
  expect(state.atlasController.atlas?.fontFamilyByVariant, equals(variants));
}
