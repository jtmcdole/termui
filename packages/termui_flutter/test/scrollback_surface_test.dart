import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' hide Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:termui/termui.dart' as termui;
import 'package:termui_flutter/src/selection_gesture_machine.dart'
    show SelectionGestureState;
import 'package:termui_flutter/termui_flutter.dart';

Widget _testApp({required Widget home}) => WidgetsApp(
  color: const ui.Color(0xFF000000),
  pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
    settings: settings,
    pageBuilder: (context, _, _) => builder(context),
  ),
  home: home,
);

final class _FakeTerminalService implements TerminalService {
  String? clipboardText;
  final List<String> clipboardWrites = <String>[];
  String? openedUrl;

  @override
  Future<void> setClipboard(String text) async {
    clipboardText = text;
    clipboardWrites.add(text);
  }

  @override
  Future<String?> getClipboard() async => clipboardText;

  @override
  Future<bool> openUrl(String url) async {
    openedUrl = url;
    return true;
  }

  @override
  Future<String?> saveScreenshot(String basename, Uint8List bytes) async =>
      basename;
}

final class _VirtualScrollbackModel extends ChangeNotifier
    implements TerminalBufferChangeSignal {
  final int cols;
  final int liveRows;
  final Map<int, String> customLines;
  final Set<int> wrappedRows;

  int _maxScrollback;
  final int _totalLines;
  int _oldestLine;
  int _scrollOffset;
  int _clearSeq = 0;
  int _cellContentRevision = 0;
  late termui.Buffer _buffer;
  final List<int> lookedUpRows = <int>[];
  final List<int> autoScrollDeltas = <int>[];

  _VirtualScrollbackModel({
    required this.cols,
    required this.liveRows,
    required int maxScrollback,
    required int totalLines,
    int scrollOffset = 0,
    Map<int, String>? customLines,
    Set<int>? wrappedRows,
  }) : _maxScrollback = math.max(0, maxScrollback),
       _totalLines = math.max(0, totalLines),
       _oldestLine = math.max(
         0,
         math.max(0, totalLines) - math.max(0, maxScrollback),
       ),
       _scrollOffset = 0,
       customLines = customLines ?? <int, String>{},
       wrappedRows = wrappedRows ?? <int>{} {
    _scrollOffset = scrollOffset.clamp(0, retainedLines);
    _buffer = termui.Buffer.blank(cols, liveRows);
    _repaintViewportBuffer();
  }

  int get maxScrollback => _maxScrollback;
  int get totalLines => _totalLines;
  int get oldestLine => _oldestLine;
  int get retainedLines => math.max(0, _totalLines - _oldestLine);
  int get scrollOffset => _scrollOffset;
  int get topVirtualRow => math.max(_oldestLine, _totalLines - _scrollOffset);
  Object get selectionEpoch => Object.hash(_clearSeq, false);
  termui.Buffer get buffer => _buffer;

  @override
  int get cellContentRevision => _cellContentRevision;

  int readTopVirtualRow() => topVirtualRow;
  Object readSelectionEpoch() => selectionEpoch;
  termui.Buffer readBuffer() => _buffer;

  String lineText(int virtualRow) {
    final override = customLines[virtualRow];
    if (override != null) return override;
    if (virtualRow < _totalLines) {
      return 'SB_${virtualRow.toString().padLeft(6, '0')} hist';
    }
    final liveIndex = virtualRow - _totalLines;
    return 'LV_${liveIndex.toString().padLeft(2, '0')} live';
  }

  VirtualLineSlice? lookupVirtualLine(int virtualRow) {
    lookedUpRows.add(virtualRow);
    if (virtualRow < _oldestLine || virtualRow >= _totalLines + liveRows) {
      return null;
    }
    final text = lineText(virtualRow);
    final chars = List<String>.filled(cols, ' ');
    final limit = math.min(cols, text.length);
    for (var i = 0; i < limit; i++) {
      chars[i] = text[i];
    }
    return (
      isWrapped: wrappedRows.contains(virtualRow),
      characters: chars,
      uris: null,
    );
  }

  void scrollLines(int deltaLines) {
    autoScrollDeltas.add(deltaLines);
    final next = (_scrollOffset + deltaLines).clamp(0, retainedLines);
    if (next == _scrollOffset) return;
    _scrollOffset = next;
    _commitVisualChange();
  }

  void setScrollOffset(int offset) {
    final next = offset.clamp(0, retainedLines);
    if (next == _scrollOffset) return;
    _scrollOffset = next;
    _commitVisualChange();
  }

  void setMaxScrollback(int nextMaxLines, {bool bumpEpoch = false}) {
    final clamped = math.max(0, nextMaxLines);
    _maxScrollback = clamped;
    if (clamped == 0) {
      _oldestLine = _totalLines;
      _scrollOffset = 0;
    } else {
      final minOldest = math.max(0, _totalLines - clamped);
      if (minOldest > _oldestLine) {
        _oldestLine = minOldest;
      }
      _scrollOffset = _scrollOffset.clamp(0, retainedLines);
    }
    if (bumpEpoch) {
      _clearSeq++;
    }
    _commitVisualChange();
  }

  void _commitVisualChange() {
    _repaintViewportBuffer();
    _cellContentRevision++;
    notifyListeners();
  }

  void _repaintViewportBuffer() {
    _buffer = termui.Buffer.blank(cols, liveRows);
    final top = topVirtualRow;
    for (var y = 0; y < liveRows; y++) {
      final vRow = top + y;
      if (vRow < _oldestLine || vRow >= _totalLines + liveRows) continue;
      _buffer.writeString(0, y, lineText(vRow), const termui.Style());
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const selBg = (0x26, 0x4F, 0x78);
  const canvasBg = (0x00, 0x00, 0x00);

  group('TerminalSurface scrollback range and live shrink', () {
    late _FakeTerminalService service;
    late TerminalSelectionController selectionController;
    late GlyphAtlasController atlasCtrl;

    setUp(() {
      service = _FakeTerminalService();
      selectionController = TerminalSelectionController();
      atlasCtrl = GlyphAtlasController(
        fontSize: 14.0,
        fontFamily: 'Cascadia Mono',
      );
    });

    tearDown(() {
      selectionController.dispose();
      atlasCtrl.dispose();
    });

    Future<({GlyphAtlas atlas, Offset topLeft})> mountSurface(
      WidgetTester tester, {
      required _VirtualScrollbackModel model,
      bool copyOnSelect = true,
      bool Function()? copyOnSelectProvider,
      bool wireScrollbackCallbacks = true,
      TerminalSearchHighlightsProvider? searchHighlightsProvider,
      Listenable? searchHighlightsListenable,
    }) async {
      if (atlasCtrl.atlas == null) {
        await tester.runAsync(atlasCtrl.ensureInitialized);
      }
      final atlas = atlasCtrl.atlas!;
      await tester.pumpWidget(
        _testApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: (atlas.cellWidth * model.cols).ceilToDouble(),
              height: (atlas.cellHeight * model.liveRows).ceilToDouble(),
              child: TerminalSurface(
                atlasController: atlasCtrl,
                service: service,
                selectionController: selectionController,
                bufferProvider: model.readBuffer,
                bufferListenable: model,
                activePtySize: (model.cols, model.liveRows),
                topVirtualRowProvider: model.readTopVirtualRow,
                selectionEpochProvider: model.readSelectionEpoch,
                virtualLineLookup: wireScrollbackCallbacks
                    ? model.lookupVirtualLine
                    : null,
                onSelectionAutoScroll: wireScrollbackCallbacks
                    ? model.scrollLines
                    : null,
                copyOnSelect: copyOnSelect,
                copyOnSelectProvider: copyOnSelectProvider,
                searchHighlightsProvider: searchHighlightsProvider,
                searchHighlightsListenable: searchHighlightsListenable,
                alignment: Alignment.topLeft,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final paintFinder = find.descendant(
        of: find.byType(TerminalSurface),
        matching: find.byType(CustomPaint),
      );
      return (atlas: atlas, topLeft: tester.getTopLeft(paintFinder.first));
    }

    Future<(int, int, int)> sampleCellBgRgb(
      WidgetTester tester,
      GlyphAtlas atlas, {
      required int col,
      required int row,
    }) async {
      final surfaceFinder = find.byType(TerminalSurface);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find
            .descendant(
              of: surfaceFinder,
              matching: find.byType(RepaintBoundary),
            )
            .first,
      );
      final img = await tester.runAsync(
        () => boundary.toImage(pixelRatio: 1.0),
      );
      addTearDown(() => img?.dispose());
      final bytes = await tester.runAsync(
        () => img!.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      final sx = ((col + 0.5) * atlas.cellWidth).floor();
      final sy = ((row + 0.5) * atlas.cellHeight).floor();
      final idx = (sy * img!.width + sx) * 4;
      return (
        bytes!.getUint8(idx),
        bytes.getUint8(idx + 1),
        bytes.getUint8(idx + 2),
      );
    }

    Future<void> sendCtrlShiftC(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyC);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets(
      'renders, highlights, and extracts stream, soft-wrap, word, and block selections at topVirtualRow = 99980 (totalLines = 100000)',
      (tester) async {
        final model = _VirtualScrollbackModel(
          cols: 32,
          liveRows: 6,
          maxScrollback: 100000,
          totalLines: 100000,
          scrollOffset: 20,
          customLines: <int, String>{
            99980: '012345678901234567890123456789AB',
            99981: 'CD_WRAPPED_CONT',
          },
          wrappedRows: <int>{99981},
        );
        addTearDown(model.dispose);
        addTearDown(() async {
          if (HardwareKeyboard.instance.isAltPressed) {
            await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
          }
        });

        expect(model.topVirtualRow, equals(99980));

        final (:atlas, :topLeft) = await mountSurface(
          tester,
          model: model,
          searchHighlightsProvider: () => const <TerminalSearchHighlight>[
            TerminalSearchHighlight(
              virtualRow: 99984,
              startCol: 0,
              endCol: 8,
              isActive: true,
            ),
          ],
        );

        Offset cell(double col, double row) =>
            topLeft + Offset(atlas.cellWidth * col, atlas.cellHeight * row);

        // 1. Stream drag across rows 0..2 (virtual rows 99980..99982), joining soft-wrapped 99980+99981.
        model.lookedUpRows.clear();
        final streamDrag = await tester.startGesture(
          cell(28.5, 0.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await streamDrag.moveTo(cell(8.5, 2.5));
        await tester.pump();

        expect(selectionController.hasSelection, isTrue);
        expect(
          selectionController.anchor,
          equals(const termui.SelectionPoint(28, 99980)),
        );
        expect(
          selectionController.focus,
          equals(const termui.SelectionPoint(8, 99982)),
        );
        // Space cell at col 20 on screen row 1 (vRow 99981) must be painted with selection bg.
        expect(await sampleCellBgRgb(tester, atlas, col: 20, row: 1), selBg);

        await streamDrag.up();
        await tester.pump();

        expect(model.lookedUpRows, containsAll(<int>[99980, 99981, 99982]));
        expect(service.clipboardText, equals('89ABCD_WRAPPED_CONT\nSB_099982'));
        expect(selectionController.hasSelection, isFalse);
        expect(await sampleCellBgRgb(tester, atlas, col: 20, row: 1), canvasBg);

        // 2. Double-click word selection on screen row 3 (virtual row 99983).
        service.clipboardText = null;
        final wordPos = cell(4.5, 3.5);
        final tap1 = await tester.startGesture(
          wordPos,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 20));
        await tap1.up();
        await tester.pump(const Duration(milliseconds: 40));

        final tap2 = await tester.startGesture(
          wordPos,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 20));
        expect(selectionController.mode, equals(SelectionMode.word));
        expect(selectionController.anchor?.row, equals(99983));
        await tap2.up();
        await tester.pump();
        expect(service.clipboardText, equals('SB_099983'));

        // 3. Alt+drag rectangular block selection across virtual rows 99982..99984.
        service.clipboardText = null;
        await tester.pump(const Duration(milliseconds: 600));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.pump();
        final blockDrag = await tester.startGesture(
          cell(0.5, 2.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await blockDrag.moveTo(cell(8.5, 4.5));
        await tester.pump();
        expect(selectionController.mode, equals(SelectionMode.block));
        await blockDrag.up();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pump();
        expect(
          service.clipboardText,
          equals('SB_099982\nSB_099983\nSB_099984'),
        );

        // 4. Jump to live bottom (topVirtualRow = 100000) and select live row 0.
        service.clipboardText = null;
        model.setScrollOffset(0);
        await tester.pump();
        expect(model.topVirtualRow, equals(100000));

        final liveDrag = await tester.startGesture(
          cell(0.5, 0.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await liveDrag.moveTo(cell(9.5, 0.5));
        await tester.pump();
        expect(selectionController.anchor?.row, equals(100000));
        await liveDrag.up();
        await tester.pump();
        expect(service.clipboardText, equals('LV_00 live'));
      },
    );

    testWidgets(
      'onSelectionAutoScroll edge dragging at large virtual offsets scrolls and extracts across viewport boundaries',
      (tester) async {
        final model = _VirtualScrollbackModel(
          cols: 32,
          liveRows: 6,
          maxScrollback: 100000,
          totalLines: 100000,
          scrollOffset: 20,
        );
        addTearDown(model.dispose);

        final (:atlas, :topLeft) = await mountSurface(tester, model: model);
        Offset cell(double col, double row) =>
            topLeft + Offset(atlas.cellWidth * col, atlas.cellHeight * row);

        // 1. Drag above the top edge from vRow 99983 -> auto-scrolls up into older history.
        final upDrag = await tester.startGesture(
          cell(8.5, 3.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await upDrag.moveTo(cell(0.5, -2.5));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 55));
        }

        final scrolledTop = model.topVirtualRow;
        expect(model.autoScrollDeltas, isNotEmpty);
        expect(model.autoScrollDeltas.every((d) => d > 0), isTrue);
        expect(scrolledTop, lessThan(99976));
        expect(
          selectionController.anchor,
          equals(const termui.SelectionPoint(8, 99983)),
        );
        expect(selectionController.focus?.row, equals(scrolledTop));

        await upDrag.up();
        await tester.pump();

        final extractedUp = service.clipboardText!;
        final upLines = extractedUp.split('\n');
        expect(upLines.length, equals(99983 - scrolledTop + 1));
        expect(upLines.first, equals(model.lineText(scrolledTop)));
        expect(upLines.last, equals('SB_099983'));

        // 2. Drag below the bottom edge across the scrollback -> live boundary (99996 -> 100000).
        service.clipboardText = null;
        model.autoScrollDeltas.clear();
        model.setScrollOffset(4);
        await tester.pump();
        expect(model.topVirtualRow, equals(99996));

        final downDrag = await tester.startGesture(
          cell(0.5, 1.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await downDrag.moveTo(cell(9.5, 8.5));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 55));
        }

        expect(model.autoScrollDeltas, isNotEmpty);
        expect(model.autoScrollDeltas.every((d) => d < 0), isTrue);
        expect(model.topVirtualRow, equals(100000));
        expect(model.scrollOffset, equals(0));

        await downDrag.up();
        await tester.pump();

        final extractedDown = service.clipboardText!;
        final downLines = extractedDown.split('\n');
        expect(downLines.first, equals('SB_099997 hist'));
        expect(downLines, contains('SB_099999 hist'));
        expect(downLines, contains('LV_00 live'));
        expect(downLines.last, equals('LV_05 live'));
      },
    );

    testWidgets(
      'dynamic live shrink (partial and down to 0) with unchanged selectionEpoch handles evicted virtual rows without throwing',
      (tester) async {
        var copyOnSelect = false;
        final model = _VirtualScrollbackModel(
          cols: 32,
          liveRows: 6,
          maxScrollback: 1000,
          totalLines: 1000,
          scrollOffset: 500,
        );
        addTearDown(model.dispose);

        final (:atlas, :topLeft) = await mountSurface(
          tester,
          model: model,
          copyOnSelectProvider: () => copyOnSelect,
        );
        final surfaceState = tester.state<TerminalSurfaceState>(
          find.byType(TerminalSurface),
        );
        Offset cell(double col, double row) =>
            topLeft + Offset(atlas.cellWidth * col, atlas.cellHeight * row);

        // Part A: Partial shrink evicts rows 500..501 while retaining 502..504.
        final partialDrag = await tester.startGesture(
          cell(0.5, 0.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await partialDrag.moveTo(cell(8.5, 4.5));
        await tester.pump();
        await partialDrag.up();
        await tester.pump();

        expect(selectionController.hasSelection, isTrue);
        expect(surfaceState.debugGestureState, SelectionGestureState.selected);

        model.setMaxScrollback(498);
        await tester.pump();
        expect(model.oldestLine, equals(502));
        expect(model.topVirtualRow, equals(502));
        expect(model.lookupVirtualLine(500), isNull);
        expect(model.lookupVirtualLine(501), isNull);
        expect(model.lookupVirtualLine(502), isNotNull);

        // Remaining selected row 502 (now screen row 0) stays highlighted; unselected row 505 (row 3) is not.
        expect(await sampleCellBgRgb(tester, atlas, col: 20, row: 0), selBg);
        expect(await sampleCellBgRgb(tester, atlas, col: 20, row: 3), canvasBg);

        await sendCtrlShiftC(tester);
        expect(
          service.clipboardText,
          equals('SB_000502 hist\nSB_000503 hist\nSB_000504'),
        );
        expect(selectionController.hasSelection, isFalse);
        expect(surfaceState.debugGestureState, SelectionGestureState.idle);
        expect(await sampleCellBgRgb(tester, atlas, col: 20, row: 0), canvasBg);

        // Part B: Shrink all the way to 0 while a retained selection points only to evicted rows.
        service.clipboardText = null;
        final evictAllDrag = await tester.startGesture(
          cell(0.5, 0.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await evictAllDrag.moveTo(cell(8.5, 2.5));
        await tester.pump();
        await evictAllDrag.up();
        await tester.pump();
        expect(selectionController.anchor?.row, equals(502));
        expect(selectionController.focus?.row, equals(504));

        model.setMaxScrollback(0);
        await tester.pump();
        expect(model.maxScrollback, equals(0));
        expect(model.oldestLine, equals(1000));
        expect(model.topVirtualRow, equals(1000));
        expect(model.lookupVirtualLine(502), isNull);
        expect(model.lookupVirtualLine(504), isNull);

        // No stale highlight painted on live rows, and keyboard copy skips null lookups without writing clipboard.
        expect(
          selectionController.visibleRowSpans(
            model.buffer,
            topVirtualRow: model.topVirtualRow,
          ),
          isEmpty,
        );
        expect(await sampleCellBgRgb(tester, atlas, col: 20, row: 0), canvasBg);

        await sendCtrlShiftC(tester);
        expect(service.clipboardText, isNull);
        expect(selectionController.hasSelection, isFalse);
        expect(surfaceState.debugGestureState, SelectionGestureState.idle);
      },
    );

    testWidgets(
      'dynamic live shrink to 0 mid-active-drag and mid-edge-auto-scroll stays crash-free on repaint and release',
      (tester) async {
        final model = _VirtualScrollbackModel(
          cols: 32,
          liveRows: 6,
          maxScrollback: 50000,
          totalLines: 50000,
          scrollOffset: 49900,
        );
        addTearDown(model.dispose);

        final (:atlas, :topLeft) = await mountSurface(tester, model: model);
        final surfaceState = tester.state<TerminalSurfaceState>(
          find.byType(TerminalSurface),
        );
        Offset cell(double col, double row) =>
            topLeft + Offset(atlas.cellWidth * col, atlas.cellHeight * row);

        // 1. Mid-drag shrink to 0 across 50,000 rows without epoch change.
        expect(model.topVirtualRow, equals(100));
        final activeDrag = await tester.startGesture(
          cell(0.5, 0.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await activeDrag.moveTo(cell(9.5, 2.5));
        await tester.pump();
        expect(
          surfaceState.debugGestureState,
          SelectionGestureState.draggingStream,
        );

        model.setMaxScrollback(0);
        await tester.pump();
        expect(model.topVirtualRow, equals(50000));
        expect(model.oldestLine, equals(50000));
        expect(selectionController.focus?.row, equals(50002));

        await activeDrag.up();
        await tester.pump();

        expect(
          service.clipboardText,
          equals('LV_00 live\nLV_01 live\nLV_02 live'),
        );
        expect(selectionController.hasSelection, isFalse);
        expect(surfaceState.debugGestureState, SelectionGestureState.idle);

        // 2. Mid-edge-auto-scroll shrink to 0 stops smoothly when pointer releases.
        final autoModel = _VirtualScrollbackModel(
          cols: 32,
          liveRows: 6,
          maxScrollback: 200,
          totalLines: 200,
          scrollOffset: 100,
        );
        addTearDown(autoModel.dispose);
        service.clipboardText = null;

        final mounted2 = await mountSurface(tester, model: autoModel);
        final surfaceState2 = tester.state<TerminalSurfaceState>(
          find.byType(TerminalSurface),
        );
        Offset cell2(double col, double row) =>
            mounted2.topLeft +
            Offset(
              mounted2.atlas.cellWidth * col,
              mounted2.atlas.cellHeight * row,
            );

        final edgeDrag = await tester.startGesture(
          cell2(0.5, 2.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await edgeDrag.moveTo(cell2(4.5, -2.0));
        await tester.pump(const Duration(milliseconds: 55));
        expect(autoModel.autoScrollDeltas, isNotEmpty);

        autoModel.setMaxScrollback(0);
        await tester.pump(const Duration(milliseconds: 110));
        expect(autoModel.topVirtualRow, equals(200));

        await edgeDrag.up();
        await tester.pump();
        expect(selectionController.hasSelection, isFalse);
        expect(surfaceState2.debugGestureState, SelectionGestureState.idle);
        expect(service.clipboardText, equals('LV_00'));
      },
    );

    testWidgets(
      'dynamic shrink that bumps selectionEpochProvider immediately resets retained and active selections without copying on release',
      (tester) async {
        var copyOnSelect = false;
        final model = _VirtualScrollbackModel(
          cols: 32,
          liveRows: 6,
          maxScrollback: 1000,
          totalLines: 1000,
          scrollOffset: 500,
        );
        addTearDown(model.dispose);

        final (:atlas, :topLeft) = await mountSurface(
          tester,
          model: model,
          copyOnSelectProvider: () => copyOnSelect,
        );
        final surfaceState = tester.state<TerminalSurfaceState>(
          find.byType(TerminalSurface),
        );
        Offset cell(double col, double row) =>
            topLeft + Offset(atlas.cellWidth * col, atlas.cellHeight * row);

        // 1. Retained selection resets immediately when shrink bumps selectionEpoch.
        final retainedDrag = await tester.startGesture(
          cell(0.5, 0.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await retainedDrag.moveTo(cell(8.5, 2.5));
        await tester.pump();
        await retainedDrag.up();
        await tester.pump();
        expect(selectionController.hasSelection, isTrue);
        expect(await sampleCellBgRgb(tester, atlas, col: 20, row: 1), selBg);

        model.setMaxScrollback(200, bumpEpoch: true);
        await tester.pump();

        expect(selectionController.hasSelection, isFalse);
        expect(surfaceState.debugGestureState, SelectionGestureState.idle);
        expect(await sampleCellBgRgb(tester, atlas, col: 20, row: 1), canvasBg);

        // 2. Active drag resets immediately on shrink+epoch bump; subsequent release copies nothing.
        copyOnSelect = true;
        service.clipboardText = null;
        final activeDrag = await tester.startGesture(
          cell(0.5, 0.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await activeDrag.moveTo(cell(8.5, 2.5));
        await tester.pump();
        expect(
          surfaceState.debugGestureState,
          SelectionGestureState.draggingStream,
        );

        model.setMaxScrollback(0, bumpEpoch: true);
        await tester.pump();
        expect(selectionController.hasSelection, isFalse);
        expect(surfaceState.debugGestureState, SelectionGestureState.idle);

        await activeDrag.up();
        await tester.pump();
        expect(service.clipboardText, isNull);
        expect(selectionController.hasSelection, isFalse);
        expect(surfaceState.debugGestureState, SelectionGestureState.idle);

        // 3. Epoch change via widget rebuild (without bufferListenable) also resets selection cleanly.
        var widgetEpoch = 1;
        var widgetTopRow = 50;
        final staticBuf = termui.Buffer.blank(32, 6)
          ..writeString(0, 0, 'Static Row Zero', const termui.Style())
          ..writeString(0, 1, 'Static Row One', const termui.Style());
        Widget buildStaticSurface() => _testApp(
          home: SizedBox(
            width: 480,
            height: 240,
            child: TerminalSurface(
              atlasController: atlasCtrl,
              service: service,
              selectionController: selectionController,
              buffer: staticBuf,
              topVirtualRow: widgetTopRow,
              selectionEpochProvider: () => widgetEpoch,
              copyOnSelect: false,
              alignment: Alignment.topLeft,
            ),
          ),
        );

        await tester.pumpWidget(buildStaticSurface());
        await tester.pumpAndSettle();

        final staticTopLeft = tester.getTopLeft(
          find.descendant(
            of: find.byType(TerminalSurface),
            matching: find.byType(CustomPaint),
          ),
        );
        Offset staticCell(double col, double row) =>
            staticTopLeft +
            Offset(atlas.cellWidth * col, atlas.cellHeight * row);

        final staticDrag = await tester.startGesture(
          staticCell(0.5, 0.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await staticDrag.moveTo(staticCell(5.5, 0.5));
        await tester.pump();
        await staticDrag.up();
        await tester.pump();
        expect(selectionController.hasSelection, isTrue);

        widgetTopRow = 0;
        widgetEpoch = 2;
        await tester.pumpWidget(buildStaticSurface());
        await tester.pump();
        expect(selectionController.hasSelection, isFalse);
      },
    );

    testWidgets(
      'scrollback == 0 (disabled scrollback, topVirtualRow == 0, live rows only) supports selection and edge drags cleanly',
      (tester) async {
        final model = _VirtualScrollbackModel(
          cols: 32,
          liveRows: 6,
          maxScrollback: 0,
          totalLines: 0,
        );
        addTearDown(model.dispose);
        addTearDown(() async {
          if (HardwareKeyboard.instance.isAltPressed) {
            await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
          }
        });

        expect(model.maxScrollback, equals(0));
        expect(model.retainedLines, equals(0));
        expect(model.topVirtualRow, equals(0));
        expect(model.lookupVirtualLine(-1), isNull);
        expect(model.lookupVirtualLine(6), isNull);

        final (:atlas, :topLeft) = await mountSurface(tester, model: model);
        Offset cell(double col, double row) =>
            topLeft + Offset(atlas.cellWidth * col, atlas.cellHeight * row);

        // 1. Stream selection across live rows 0..2.
        final streamDrag = await tester.startGesture(
          cell(0.5, 0.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await streamDrag.moveTo(cell(9.5, 2.5));
        await tester.pump();
        expect(
          selectionController.anchor,
          equals(const termui.SelectionPoint(0, 0)),
        );
        expect(
          selectionController.focus,
          equals(const termui.SelectionPoint(9, 2)),
        );
        expect(await sampleCellBgRgb(tester, atlas, col: 20, row: 1), selBg);

        await streamDrag.up();
        await tester.pump();
        expect(
          service.clipboardText,
          equals('LV_00 live\nLV_01 live\nLV_02 live'),
        );
        expect(selectionController.hasSelection, isFalse);
        expect(await sampleCellBgRgb(tester, atlas, col: 20, row: 1), canvasBg);

        // 2. Double-click word selection on live row 3.
        service.clipboardText = null;
        final wordPos = cell(2.5, 3.5);
        final t1 = await tester.startGesture(
          wordPos,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 20));
        await t1.up();
        await tester.pump(const Duration(milliseconds: 40));
        final t2 = await tester.startGesture(
          wordPos,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 20));
        await t2.up();
        await tester.pump();
        expect(service.clipboardText, equals('LV_03'));

        // 3. Alt+drag block selection on live rows 1..3.
        service.clipboardText = null;
        await tester.pump(const Duration(milliseconds: 600));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.pump();
        final blockDrag = await tester.startGesture(
          cell(0.5, 1.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await blockDrag.moveTo(cell(4.5, 3.5));
        await tester.pump();
        await blockDrag.up();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pump();
        expect(service.clipboardText, equals('LV_01\nLV_02\nLV_03'));

        // 4. Edge dragging above top and below bottom keeps topVirtualRow == 0 without throwing.
        service.clipboardText = null;
        model.autoScrollDeltas.clear();
        final topEdgeDrag = await tester.startGesture(
          cell(4.5, 2.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await topEdgeDrag.moveTo(cell(0.5, -2.5));
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 55));
        }
        expect(model.autoScrollDeltas, isNotEmpty);
        expect(model.topVirtualRow, equals(0));
        await topEdgeDrag.up();
        await tester.pump();
        expect(service.clipboardText, equals('LV_00 live\nLV_01 live\nLV_02'));

        service.clipboardText = null;
        model.autoScrollDeltas.clear();
        final bottomEdgeDrag = await tester.startGesture(
          cell(0.5, 3.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await bottomEdgeDrag.moveTo(cell(9.5, 8.5));
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 55));
        }
        expect(model.autoScrollDeltas, isNotEmpty);
        expect(model.topVirtualRow, equals(0));
        await bottomEdgeDrag.up();
        await tester.pump();
        expect(
          service.clipboardText,
          equals('LV_03 live\nLV_04 live\nLV_05 live'),
        );

        // 5. Standalone scrollback-disabled configuration (virtualLineLookup: null, topVirtualRow: 0).
        service.clipboardText = null;
        final standalone = await mountSurface(
          tester,
          model: model,
          wireScrollbackCallbacks: false,
        );
        Offset sCell(double col, double row) =>
            standalone.topLeft +
            Offset(
              standalone.atlas.cellWidth * col,
              standalone.atlas.cellHeight * row,
            );
        final standaloneDrag = await tester.startGesture(
          sCell(0.5, 0.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await standaloneDrag.moveTo(sCell(9.5, 1.5));
        await tester.pump();
        await standaloneDrag.up();
        await tester.pump();
        expect(service.clipboardText, equals('LV_00 live\nLV_01 live'));
      },
    );
  });
}
