import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:termui/termui.dart';
import 'package:termui_pty/termui_pty.dart';
import 'package:termui_shared_examples/ktty_probe/ktty_probe.dart';
import 'package:test/test.dart';

KttyProbeActions _noopActions({void Function()? onCycleDeleteMode}) =>
    KttyProbeActions(
      onSelectTab: (_) {},
      onReprobe: () {},
      onCycleKittyKeyboard: () {},
      onToggleSgrPixels: () {},
      onToggleOcclusion: () {},
      onCycleDeleteMode: onCycleDeleteMode,
      onSendNotification: () {},
      onSendClipboard: () {},
      onCycleWindowTitle: () {},
      onEmitPromptMarker: () {},
      onQuit: () {},
    );

Buffer _renderDashboard(
  KttyProbeViewState state, {
  required int width,
  required int height,
  KttyProbeActions? actions,
}) {
  final widget = KttyProbeDashboard(
    state: state,
    actions: actions ?? _noopActions(),
  );
  final element = widget.createElement()
    ..mount(null)
    ..layout(BoxConstraints.tight(Size(width, height)));
  final buffer = Buffer(width, height);
  element.paint(buffer, Offset.zero);
  element.unmount();
  return buffer;
}

String _bufferToText(Buffer buf) {
  final sb = StringBuffer();
  for (var y = 0; y < buf.height; y++) {
    for (var x = 0; x < buf.width; x++) {
      sb.write(buf.getCharacter(x, y));
    }
    sb.writeln();
  }
  return sb.toString();
}

Map<int, int> _countPlaceholderCellsByImageId(Buffer buf) {
  final counts = <int, int>{};
  for (var y = 0; y < buf.height; y++) {
    for (var x = 0; x < buf.width; x++) {
      final idx = y * buf.width + x;
      if ((buf.attributes[idx * 3 + 2] & Modifier.kittyPlaceholder) == 0) {
        continue;
      }
      final id = extractKittyCellImageId(
        buf.getCharacter(x, y),
        buf.getForeground(x, y),
      );
      counts[id] = (counts[id] ?? 0) + 1;
    }
  }
  return counts;
}

Future<void> _pumpEventQueue([int turns = 10]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  setUp(() {
    FocusManager.instance.setPrimaryFocus(null);
    KittyImageRegistry.clear();
  });

  tearDown(() {
    FocusManager.instance.setPrimaryFocus(null);
    KittyImageRegistry.clear();
  });

  group('KttyShorthandTileWidget', () {
    test(
      'paints 3-unit row-only col 0, 2-unit bare cols 1..N, 24-bit ID 0x004B04, and p=1/p=2 underlineColor',
      () {
        const cols = 12;
        const rows = 4;
        final tile = buildShorthandVisualTile(cols: cols, rows: rows);
        final element = KttyShorthandTileWidget(imageData: tile).createElement()
          ..layout(BoxConstraints.tight(const Size(cols, rows)));
        final buffer = Buffer(20, 10);
        element.paint(buffer, const Offset(2, 3));
        element.unmount();

        final expectedFg = 0xFF000000 | kttyVisualShorthandImageId;
        final expectedTopUl = const Color(0, 0, 1).argb;
        final expectedBottomUl = const Color(0, 0, 2).argb;

        expect(
          KittyImageRegistry.global.lookupImage(kttyVisualShorthandImageId),
          isNotNull,
        );
        expect(
          identical(
            buffer.lookupKittyRegistry(2, 3),
            KittyImageRegistry.global,
          ),
          isTrue,
        );

        for (var ry = 0; ry < rows; ry++) {
          final by = 3 + ry;
          final expectedUl = ry < rows ~/ 2 ? expectedTopUl : expectedBottomUl;
          for (var rx = 0; rx < cols; rx++) {
            final bx = 2 + rx;
            final char = buffer.getCharacter(bx, by);
            final fg = buffer.getForeground(bx, by);
            final mod = buffer.attributes[(by * buffer.width + bx) * 3 + 2];

            expect(mod & Modifier.kittyPlaceholder, isNonZero);
            expect(fg, equals(expectedFg));
            expect(
              extractKittyCellImageId(char, fg),
              equals(kttyVisualShorthandImageId),
            );
            expect(buffer.getUnderlineColor(bx, by), equals(expectedUl));

            if (rx == 0) {
              expect(char.length, equals(3));
              expect(
                char,
                equals(
                  '$kittyPlaceholderChar${String.fromCharCode(kittyDiacritics[ry])}',
                ),
              );
              expect(
                parseKittyPlaceholderCell(char),
                equals((row: ry, col: 0, imageIdMsb: null)),
              );
            } else {
              expect(char.length, equals(2));
              expect(char, equals(kittyPlaceholderChar));
            }
          }
        }
      },
    );

    test(
      'reports intrinsic size, normalizes zero imageId to 0x004B04, and caches resized copies',
      () {
        final zeroTile = buildShorthandVisualTile(
          cols: 12,
          rows: 4,
        ).copyWith(imageId: 0);
        final widget = KttyShorthandTileWidget(imageData: zeroTile);
        expect(widget.getIntrinsicWidth(4), equals(12));
        expect(widget.getIntrinsicHeight(12), equals(4));

        final element = widget.createElement()
          ..layout(BoxConstraints.tight(const Size(6, 2)));
        final buffer = Buffer(10, 6);
        element.paint(buffer, Offset.zero);
        // Repaint with same constraints to exercise cached sized data and row heads.
        element.paint(buffer, Offset.zero);
        element.unmount();

        final registered = KittyImageRegistry.global.lookupImage(
          kttyVisualShorthandImageId,
        );
        expect(registered, isNotNull);
        expect((registered!.gridCols, registered.gridRows), equals((6, 2)));
        expect(
          extractKittyCellImageId(
            buffer.getCharacter(0, 0),
            buffer.getForeground(0, 0),
          ),
          equals(kttyVisualShorthandImageId),
        );
      },
    );
  });

  group('KttyProbeDashboard layout and badges', () {
    test(
      'renders all 4 tiles including Shorthand on wide Tab 3 (width >= 60) without overflow',
      () {
        final report = KttyProbeReport()..resetForNewProbe();
        final buffer = _renderDashboard(
          KttyProbeViewState(
            report: report,
            activeTab: .graphicsAndSgr,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
          ),
          width: 60,
          height: 20,
        );

        final text = _bufferToText(buffer);
        expect(text, contains('Shorthand'));

        final counts = _countPlaceholderCellsByImageId(buffer);
        expect(counts[kttyVisualRgbaImageId], equals(48));
        expect(counts[kttyVisual32BitImageId], equals(48));
        expect(counts[kttyVisualPngImageId], equals(48));
        expect(counts[kttyVisualShorthandImageId], equals(48));
      },
    );

    test('keeps 3 tiles without clipping in narrow Overview (width = 88)', () {
      final report = KttyProbeReport()..resetForNewProbe();
      final buffer = _renderDashboard(
        KttyProbeViewState(
          report: report,
          activeTab: .overview,
          requestedKeyboardFlags: 11,
          sgrPixelsEnabled: true,
          showOcclusion: false,
          keyLog: const [],
          lastActionMessage: 'Ready',
        ),
        width: 88,
        height: 28,
      );

      final text = _bufferToText(buffer);
      expect(text, isNot(contains('Shorthand')));

      final counts = _countPlaceholderCellsByImageId(buffer);
      expect(counts[kttyVisualRgbaImageId], equals(48));
      expect(counts[kttyVisual32BitImageId], equals(48));
      expect(counts[kttyVisualPngImageId], equals(48));
      expect(counts[kttyVisualShorthandImageId], isNull);
    });

    test(
      'renders [OPT ] badge for optionalDisabled entries and [D:DelMode] action button',
      () {
        final report = KttyProbeReport()
          ..resetForNewProbe()
          ..recordDa1Sentinel('62;22');

        final matrixBuf = _renderDashboard(
          KttyProbeViewState(
            report: report,
            activeTab: .matrix,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
          ),
          width: 100,
          height: 36,
        );
        final matrixText = _bufferToText(matrixBuf);
        expect(matrixText, contains('[OPT ] Kitty Temp File Medium'));
        expect(matrixText, contains('[OPT ] Kitty Shared Memory'));

        final inputBuf = _renderDashboard(
          KttyProbeViewState(
            report: report,
            activeTab: .inputAndOsc,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
          ),
          width: 100,
          height: 16,
        );
        final inputText = _bufferToText(inputBuf);
        expect(inputText, contains('[D:DelMode]'));
        expect(inputText, contains('[E:Export]'));
        expect(inputText, contains('[P:Copy]'));

        final activeDelBuf = _renderDashboard(
          KttyProbeViewState(
            report: report,
            activeTab: .inputAndOsc,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
            deleteModeLabel: 'd=a',
          ),
          width: 100,
          height: 16,
        );
        expect(_bufferToText(activeDelBuf), contains('[D:d=a]'));
      },
    );

    test(
      'renders compact tmux warning banner only when multiplexerDiagnostics has hints',
      () {
        final reportWithHints = KttyProbeReport()
          ..resetForNewProbe()
          ..multiplexerDiagnostics = const KttyMultiplexerDiagnostics(
            multiplexer: 'tmux',
            allowPassthrough: 'off',
            hasTrueColor: false,
            hints: ['set -gp allow-passthrough on'],
          );

        final withBanner = _bufferToText(
          _renderDashboard(
            KttyProbeViewState(
              report: reportWithHints,
              activeTab: .matrix,
              requestedKeyboardFlags: 11,
              sgrPixelsEnabled: true,
              showOcclusion: false,
              keyLog: const [],
              lastActionMessage: 'Ready',
            ),
            width: 100,
            height: 20,
          ),
        );
        expect(withBanner, contains('[WARN] tmux:'));
        expect(withBanner, contains('set -gp allow-passthrough on'));

        final reportNoHints = KttyProbeReport()
          ..resetForNewProbe()
          ..multiplexerDiagnostics = const KttyMultiplexerDiagnostics(
            multiplexer: 'tmux',
            allowPassthrough: 'on',
            hasTrueColor: true,
          );
        final withoutBanner = _bufferToText(
          _renderDashboard(
            KttyProbeViewState(
              report: reportNoHints,
              activeTab: .matrix,
              requestedKeyboardFlags: 11,
              sgrPixelsEnabled: true,
              showOcclusion: false,
              keyLog: const [],
              lastActionMessage: 'Ready',
            ),
            width: 100,
            height: 20,
          ),
        );
        expect(withoutBanner, isNot(contains('[WARN] tmux:')));
      },
    );

    test(
      'renders OSC 66 2x scaled headline (incl. wide graphemes) and cleans up animated tile on unmount',
      () {
        final report = KttyProbeReport()..resetForNewProbe();
        final widget = KttyProbeDashboard(
          state: KttyProbeViewState(
            report: report,
            activeTab: .graphicsAndSgr,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
          ),
          actions: _noopActions(),
        );
        final element = widget.createElement()
          ..mount(null)
          ..layout(BoxConstraints.tight(const Size(84, 24)));
        final buffer = Buffer(84, 24);
        element.paint(buffer, Offset.zero);

        final text = _bufferToText(buffer);
        expect(text, contains('Anim 2-Fr'));
        expect(buffer.hasTextSizing, isTrue);

        var scaledAnchors = 0;
        for (var y = 0; y < buffer.height; y++) {
          for (var x = 0; x < buffer.width; x++) {
            final bits = buffer.getTextSizing(x, y);
            if (bits == KittyTextSizing.none) continue;
            final ts = KittyTextSizing(bits);
            if (!ts.isContinuation && ts.scale == 2) scaledAnchors++;
          }
        }
        expect(scaledAnchors, equals('OSC66 2x'.length));

        final counts = _countPlaceholderCellsByImageId(buffer);
        expect(counts[kttyVisualAnimatedImageId], equals(48));
        final anim = KittyImageRegistry.global.lookupAnimation(
          kttyVisualAnimatedImageId,
        );
        expect(anim, isNotNull);
        expect(anim!.frames, hasLength(2));
        expect(anim.playback, equals(KittyAnimationPlayback.running));
        expect(KittyImageRegistry.global.hasRunningAnimations, isTrue);

        // Unmounting must stop and unregister the animated tile cleanly.
        element.unmount();
        expect(KittyImageRegistry.global.hasRunningAnimations, isFalse);
        expect(
          KittyImageRegistry.global.lookupImage(kttyVisualAnimatedImageId),
          isNull,
        );

        // Wide grapheme headline accounts for graphemeWidth == 2 * scale.
        const wideHeadline = KttyOsc66HeadlineWidget(text: 'A🚀', scale: 2);
        expect(wideHeadline.getIntrinsicWidth(2), equals(6));
        final wideEl = wideHeadline.createElement()
          ..mount(null)
          ..layout(BoxConstraints.tight(const Size(6, 2)));
        final wideBuf = Buffer(6, 2);
        wideEl.paint(wideBuf, Offset.zero);
        wideEl.unmount();
        expect(wideBuf.getCharacter(0, 0), equals('A'));
        expect(wideBuf.getCharacter(2, 0), equals('🚀'));
        expect(KittyTextSizing(wideBuf.getTextSizing(2, 0)).explicitWidth, 2);
      },
    );

    test(
      'PR #504 L1: KttyAnimatedTileWidget updates frames on resize/rebuild and unregisters old imageId on ID change',
      () {
        KittyImageRegistry.global.clearImages();
        final framesA = buildAnimatedVisualTileFrames(
          cols: 8,
          rows: 4,
        ).map((f) => f.copyWith(imageId: 0x004B15)).toList();
        final framesB = buildAnimatedVisualTileFrames(
          cols: 12,
          rows: 6,
        ).map((f) => f.copyWith(imageId: 0x004B16)).toList();
        final w1 = KttyAnimatedTileWidget(frames: framesA, frameGapMs: 120);
        final el = w1.createElement()
          ..mount(null)
          ..layout(BoxConstraints.tight(const Size(8, 4)));
        el.paint(Buffer(16, 8), Offset.zero);
        expect(
          KittyImageRegistry.global
              .lookupAnimation(0x004B15)!
              .frames
              .first
              .gapMs,
          equals(120),
        );

        // Resize & change gapMs on same ID -> frames must update to new geometry & gap.
        el.update(KttyAnimatedTileWidget(frames: framesA, frameGapMs: 300));
        el.layout(BoxConstraints.tight(const Size(12, 6)));
        el.paint(Buffer(16, 8), Offset.zero);
        final resizedAnim = KittyImageRegistry.global.lookupAnimation(
          0x004B15,
        )!;
        expect(resizedAnim.frames[1].imageData.gridCols, equals(12));
        expect(resizedAnim.frames[1].gapMs, equals(300));

        // Change imageId -> old ID 0x004B15 must be unregistered so it doesn't leak.
        el.update(KttyAnimatedTileWidget(frames: framesB, frameGapMs: 200));
        el.layout(BoxConstraints.tight(const Size(12, 6)));
        el.paint(Buffer(16, 8), Offset.zero);
        expect(KittyImageRegistry.global.lookupAnimation(0x004B15), isNull);
        expect(KittyImageRegistry.global.lookupAnimation(0x004B16), isNotNull);

        el.unmount();
        expect(KittyImageRegistry.global.hasRunningAnimations, isFalse);
      },
    );

    test(
      'KttyOsc22CursorSwatch renders all 5 pointer shapes and triggers hover callbacks',
      () {
        final observed = <String?>[];
        final swatch = KttyOsc22CursorSwatch(onHoverShapeChanged: observed.add);
        final element = swatch.createElement() as StatefulElement
          ..mount(null)
          ..layout(BoxConstraints.tight(const Size(64, 1)));
        final buffer = Buffer(64, 1);
        element.paint(buffer, Offset.zero);
        final rendered = _bufferToText(buffer);
        for (final shape in kttyOsc22SwatchShapes) {
          expect(rendered, contains('[$shape]'));
        }

        final handler = element.state as MouseEventHandlerWithArea;
        const area = Rect(0, 0, 64, 1);
        // Hover over [pointer] (cols 7..15)
        handler.handleMouseEvent(
          MouseEvent(
            x: 9,
            y: 1,
            button: MouseButton.none,
            type: MouseEventType.move,
          ),
          8,
          0,
          area,
        );
        // Hover over [grab] (cols 24..29)
        handler.handleMouseEvent(
          MouseEvent(
            x: 26,
            y: 1,
            button: MouseButton.none,
            type: MouseEventType.move,
          ),
          25,
          0,
          area,
        );
        // Leave swatch vertically
        handler.handleMouseEvent(
          MouseEvent(
            x: 26,
            y: 2,
            button: MouseButton.none,
            type: MouseEventType.move,
          ),
          25,
          1,
          area,
        );
        element.unmount();

        expect(observed, equals(['pointer', 'grab', null]));
      },
    );

    test(
      'Capability Matrix renders scrollbar and range indicator when overflowing, clamps offset, and pins mux warning',
      () {
        final report = KttyProbeReport()
          ..resetForNewProbe()
          ..multiplexerDiagnostics = const KttyMultiplexerDiagnostics(
            multiplexer: 'tmux',
            allowPassthrough: 'off',
            hasTrueColor: false,
            hints: ['set -gp allow-passthrough on'],
          );
        final totalEntries = report.entries.length;
        expect(totalEntries, greaterThan(30));

        // 100x24 Overview: body height=21, minus border(2)=19, minus title(1)+banner(1)=17 visible rows.
        final topBuf = _renderDashboard(
          KttyProbeViewState(
            report: report,
            activeTab: .overview,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
          ),
          width: 100,
          height: 24,
        );
        final topText = _bufferToText(topBuf);
        expect(topText, contains('1-17/$totalEntries'));
        expect(topText, contains('[WARN] tmux:'));
        expect(topText, contains('Kitty Graphics Query'));
        expect(topText, isNot(contains('Primary DA Sentinel')));
        expect(topText, contains('█'));
        expect(topText, contains('░'));

        // Oversized scrollOffset clamps cleanly to the bottom while keeping tmux banner pinned.
        final bottomBuf = _renderDashboard(
          KttyProbeViewState(
            report: report,
            activeTab: .overview,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
            matrixScrollOffset: 999,
          ),
          width: 100,
          height: 24,
        );
        final bottomText = _bufferToText(bottomBuf);
        final expectedStart = totalEntries - 17 + 1;
        expect(
          bottomText,
          contains('$expectedStart-$totalEntries/$totalEntries'),
        );
        expect(bottomText, contains('[WARN] tmux:'));
        expect(bottomText, contains('Primary DA Sentinel'));
        expect(bottomText, isNot(contains('Kitty Graphics Query')));

        // Tall viewport fits all rows without scrollbar or range indicator.
        final tallBuf = _renderDashboard(
          KttyProbeViewState(
            report: report,
            activeTab: .overview,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
          ),
          width: 100,
          height: totalEntries + 10,
        );
        final tallText = _bufferToText(tallBuf);
        expect(tallText, contains('Kitty Graphics Query'));
        expect(tallText, contains('Primary DA Sentinel'));
        expect(tallText, isNot(contains('/$totalEntries')));
        expect(tallText, isNot(contains('░')));

        // Narrow width (inner width 6 <= range label length) omits range badge cleanly.
        final narrowBuf = _renderDashboard(
          KttyProbeViewState(
            report: report,
            activeTab: .matrix,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
          ),
          width: 10,
          height: 10,
        );
        expect(_bufferToText(narrowBuf), isNot(contains('/$totalEntries')));

        // 1-row matrix viewport (height=7 -> body=4, border=2, title=1 -> 1 row) renders thumb safely.
        final singleRowBuf = _renderDashboard(
          KttyProbeViewState(
            report: KttyProbeReport()..resetForNewProbe(),
            activeTab: .matrix,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
          ),
          width: 40,
          height: 7,
        );
        final singleRowText = _bufferToText(singleRowBuf);
        expect(singleRowText, contains('1-1/$totalEntries'));
        expect(singleRowText, contains('█'));

        // Negative matrixScrollOffset violates the non-negative contract assertion.
        expect(
          () => KttyProbeViewState(
            report: report,
            activeTab: .overview,
            requestedKeyboardFlags: 11,
            sgrPixelsEnabled: true,
            showOcclusion: false,
            keyLog: const [],
            lastActionMessage: 'Ready',
            matrixScrollOffset: -1,
          ),
          throwsA(isA<AssertionError>()),
        );
      },
    );
  });

  group('KttyProbeStatefulRoot wire interactions', () {
    test(
      '[D] cycles a=d,d=a,q=2 then a=d,d=A,q=2 and [K] cycles 11 -> 31 -> 15 -> 3 -> 1 -> 0 -> 11',
      () async {
        final wireInput = StreamController<List<int>>.broadcast();
        final wireOut = StringBuffer();
        final report = KttyProbeReport();
        final backend = KttyWireTerminalBackend(
          wireInput: wireInput.stream,
          onWriteWire: wireOut.write,
          report: report,
          initialSize: const Point<int>(100, 30),
        );
        final stopHandle = KttyProbeStopHandle();

        final runFuture = runKttyProbeOnWire(
          backend,
          probeTimeout: const Duration(milliseconds: 200),
          stopHandle: stopHandle,
        );

        await _pumpEventQueue();
        final startupWire = wireOut.toString();
        expect(startupWire, contains('\x1b[>11u'));

        // Switch to Tab 3 (Graphics&SGR) to render the shorthand tile;
        // verify p=1 and p=2 placements are emitted strictly AFTER Renderer uploads i=19204.
        wireInput.add(utf8.encode('3'));
        await _pumpEventQueue(16);
        final tab3Wire = wireOut.toString();
        final p1Plain =
            '\x1b_Ga=p,U=1,i=$kttyVisualShorthandImageId,p=1,c=12,r=4,q=2\x1b\\';
        final p2Plain =
            '\x1b_Ga=p,U=1,i=$kttyVisualShorthandImageId,p=2,c=12,r=4,q=2\x1b\\';
        final lastUploadIdx = tab3Wire.lastIndexOf(
          'a=p,U=1,i=$kttyVisualShorthandImageId,c=',
        );
        expect(lastUploadIdx, greaterThanOrEqualTo(0));
        expect(tab3Wire, contains(p1Plain));
        expect(tab3Wire, contains(p2Plain));
        expect(tab3Wire.indexOf(p1Plain), greaterThan(lastUploadIdx));
        expect(tab3Wire.indexOf(p2Plain), greaterThan(lastUploadIdx));

        // Press [D] three times: d=a -> d=A -> d=a.
        wireOut.clear();
        wireInput.add(utf8.encode('d'));
        await _pumpEventQueue();
        expect(wireOut.toString(), contains('\x1b_Ga=d,d=a,q=2\x1b\\'));

        wireOut.clear();
        wireInput.add(utf8.encode('d'));
        await _pumpEventQueue();
        expect(wireOut.toString(), contains('\x1b_Ga=d,d=A,q=2\x1b\\'));

        wireOut.clear();
        wireInput.add(utf8.encode('d'));
        await _pumpEventQueue();
        expect(wireOut.toString(), contains('\x1b_Ga=d,d=a,q=2\x1b\\'));

        // Press [K] six times: 11 -> 31 -> 15 -> 3 -> 1 -> 0 -> 11.
        for (final expectedFlags in const [31, 15, 3, 1, 0, 11]) {
          wireOut.clear();
          wireInput.add(utf8.encode('k'));
          await _pumpEventQueue();
          expect(wireOut.toString(), contains('\x1b[=$expectedFlags;1u'));
        }

        stopHandle.stop();
        await runFuture.timeout(const Duration(seconds: 3));
        backend.dispose();
        await wireInput.close();
      },
    );

    test(
      '[R] re-probe and [D] delete toggle do not blank live U=1 showcase tiles in VirtualTerminal',
      () async {
        final replies = StreamController<List<int>>.broadcast();
        final vt = VirtualTerminal(
          width: 90,
          height: 28,
          defaultForeground: const Color(220, 228, 240),
          defaultBackground: const Color(18, 22, 32),
          onReply: (reply) {
            final bytes = utf8.encode(reply);
            scheduleMicrotask(() {
              if (!replies.isClosed) replies.add(bytes);
            });
          },
        );
        final report = KttyProbeReport();
        final backend = KttyWireTerminalBackend(
          wireInput: replies.stream,
          onWriteWire: vt.writeString,
          report: report,
          initialSize: const Point<int>(90, 28),
        );
        final stopHandle = KttyProbeStopHandle();

        final runFuture = runKttyProbeOnWire(
          backend,
          probeTimeout: const Duration(milliseconds: 500),
          stopHandle: stopHandle,
        );

        await _pumpEventQueue(16);
        // Switch to Tab 3 (Graphics & SGR) and disable occlusion so all 4 tiles are fully visible.
        replies.add(utf8.encode('3o'));
        await _pumpEventQueue(16);

        const visualIds = [
          kttyVisualRgbaImageId,
          kttyVisual32BitImageId,
          kttyVisualPngImageId,
          kttyVisualShorthandImageId,
        ];

        final beforeCounts = _countPlaceholderCellsByImageId(vt.buffer);
        for (final id in visualIds) {
          expect(vt.imageRegistry.lookupImage(id), isNotNull);
          expect(beforeCounts[id], equals(48));
        }

        final beforeRuns = report.probeRunCount;
        // Trigger [R] re-probe and verify completion leaves all live U=1 tiles intact.
        replies.add(utf8.encode('r'));
        await _pumpEventQueue(20);
        expect(report.probeRunCount, equals(beforeRuns + 1));
        expect(report.isComplete, isTrue);

        final afterReprobeCounts = _countPlaceholderCellsByImageId(vt.buffer);
        for (final id in visualIds) {
          expect(vt.imageRegistry.lookupImage(id), isNotNull);
          expect(afterReprobeCounts[id], equals(48));
        }

        // Trigger [D] (d=a then d=A) and verify live U=1 virtual tiles survive both.
        replies.add(utf8.encode('dd'));
        await _pumpEventQueue(16);
        final afterDeleteCounts = _countPlaceholderCellsByImageId(vt.buffer);
        for (final id in visualIds) {
          expect(vt.imageRegistry.lookupImage(id), isNotNull);
          expect(afterDeleteCounts[id], equals(48));
        }

        stopHandle.stop();
        await runFuture.timeout(const Duration(seconds: 3));
        backend.dispose();
        await replies.close();
        vt.dispose();
      },
    );

    test(
      'runKttyBatchProbe and runKttyProbeOnWire forward KttyProbeOptions',
      () async {
        final wireInput = StreamController<List<int>>.broadcast();
        final emitted = StringBuffer();

        final future = runKttyBatchProbe(
          wireInput: wireInput.stream,
          onWriteWire: emitted.write,
          timeout: const Duration(milliseconds: 200),
          options: const KttyProbeOptions(wrapTmuxPassthrough: true),
        );
        wireInput.add(ascii.encode('\x1b[?62;22c'));
        final report = await future;

        expect(report.isComplete, isTrue);
        expect(emitted.toString(), contains('\x1bPtmux;'));

        final interactiveOut = StringBuffer();
        final interactiveBackend = KttyWireTerminalBackend(
          wireInput: wireInput.stream,
          onWriteWire: interactiveOut.write,
          report: KttyProbeReport(),
          initialSize: const Point<int>(100, 30),
        );
        final stopHandle = KttyProbeStopHandle();
        final interactiveFuture = runKttyProbeOnWire(
          interactiveBackend,
          probeTimeout: const Duration(milliseconds: 200),
          stopHandle: stopHandle,
          options: const KttyProbeOptions(wrapTmuxPassthrough: true),
        );
        await _pumpEventQueue();
        wireInput.add(utf8.encode('3'));
        await _pumpEventQueue(16);
        final outText = interactiveOut.toString();
        final uploadIdx = outText.lastIndexOf(
          'a=p,U=1,i=$kttyVisualShorthandImageId,c=',
        );
        expect(uploadIdx, greaterThanOrEqualTo(0));
        final p1Seq = wrapTmuxDcsPassthrough(
          '\x1b_Ga=p,U=1,i=$kttyVisualShorthandImageId,p=1,c=12,r=4,q=2\x1b\\',
        );
        final p2Seq = wrapTmuxDcsPassthrough(
          '\x1b_Ga=p,U=1,i=$kttyVisualShorthandImageId,p=2,c=12,r=4,q=2\x1b\\',
        );
        expect(outText, contains(p1Seq));
        expect(outText, contains(p2Seq));
        expect(outText.indexOf(p1Seq), greaterThan(uploadIdx));
        expect(outText.indexOf(p2Seq), greaterThan(uploadIdx));
        stopHandle.stop();
        await interactiveFuture.timeout(const Duration(seconds: 3));
        interactiveBackend.dispose();
        await wireInput.close();
      },
    );

    test(
      'subscribes to DECSET 2031 live theme updates, emits OSC 22 hover push/pop, and copies/exports report via [P]/[E]',
      () async {
        final wireInput = StreamController<List<int>>.broadcast();
        final wireOut = StringBuffer();
        final report = KttyProbeReport();
        final backend = KttyWireTerminalBackend(
          wireInput: wireInput.stream,
          onWriteWire: wireOut.write,
          report: report,
          initialSize: const Point<int>(100, 30),
        );
        final stopHandle = KttyProbeStopHandle();
        final exportedPayloads = <String>[];

        final runFuture = runKttyProbeOnWire(
          backend,
          probeTimeout: const Duration(milliseconds: 200),
          stopHandle: stopHandle,
          onExportReport: (json) {
            exportedPayloads.add(json);
            return 'memory://ktty_probe.json';
          },
        );

        await _pumpEventQueue(12);
        // 1. Subscribed to DECSET 2031 on startup.
        expect(wireOut.toString(), contains('\x1b[?2031h'));

        // Complete initial probe with dark scheme, then push live light scheme via DECSET 2031.
        wireInput.add(ascii.encode('\x1b[?997;1n\x1b[?62;22c'));
        await _pumpEventQueue(8);
        expect(report.colorScheme, equals('dark'));

        wireInput.add(ascii.encode('\x1b[?997;2n'));
        await _pumpEventQueue(8);
        expect(report.colorScheme, equals('light'));

        // 2. Switch to Tab 4 (Input&OSC) where OSC 22 swatch sits at row 6 (0-based y=5 -> 1-based y=6)
        //    Layout: row 0 header, row 1 toolbar, row 2 top border, row 3 panel title, row 4 buttons, row 5 OSC22 swatch.
        //    Col: col 0 left border, col 1 padding, cols 2..7 'OSC22:', col 8 ' ', cols 9..17 '[pointer]'.
        wireInput.add(utf8.encode('4'));
        await _pumpEventQueue(12);
        wireOut.clear();

        // Move mouse onto [pointer] at 1-based (x=12, y=6) using SGR cell coords (since ?1016 is not marked supported).
        wireInput.add(ascii.encode('\x1b[<35;12;6M'));
        await _pumpEventQueue(8);
        expect(wireOut.toString(), contains('\x1b]22;>pointer\x1b\\'));

        // Move mouse onto [grab] at 1-based (x=28, y=6) -> pops previous, pushes grab.
        wireOut.clear();
        wireInput.add(ascii.encode('\x1b[<35;28;6M'));
        await _pumpEventQueue(8);
        expect(wireOut.toString(), contains('\x1b]22;<\x1b\\'));
        expect(wireOut.toString(), contains('\x1b]22;>grab\x1b\\'));

        // Move mouse off swatch row -> pops grab.
        wireOut.clear();
        wireInput.add(ascii.encode('\x1b[<35;28;10M'));
        await _pumpEventQueue(8);
        expect(wireOut.toString(), contains('\x1b]22;<\x1b\\'));

        // 3. Press [P] to copy report JSON via OSC 52.
        wireOut.clear();
        wireInput.add(utf8.encode('p'));
        await _pumpEventQueue(8);
        final osc52Match = RegExp(
          r'\x1b\]52;c;([A-Za-z0-9+/=]+)\x1b\\',
        ).firstMatch(wireOut.toString());
        expect(osc52Match, isNotNull);
        final copiedJson = utf8.decode(base64Decode(osc52Match!.group(1)!));
        final parsedCopy = jsonDecode(copiedJson) as Map<String, Object?>;
        expect(parsedCopy['coreTotal'], equals(36));
        expect(parsedCopy['colorScheme'], equals('light'));

        // 4. Press [E] to invoke Web-safe export callback.
        wireInput.add(utf8.encode('e'));
        await _pumpEventQueue(8);
        expect(exportedPayloads, hasLength(1));
        final parsedExport =
            jsonDecode(exportedPayloads.single) as Map<String, Object?>;
        expect(parsedExport['coreTotal'], equals(36));

        // 5. Exit disables DECSET 2031 and deletes the animated showcase image cleanly.
        wireOut.clear();
        stopHandle.stop();
        await runFuture.timeout(const Duration(seconds: 3));
        expect(wireOut.toString(), contains('\x1b[?2031l'));
        expect(
          wireOut.toString(),
          contains('\x1b_Ga=d,d=I,i=$kttyVisualAnimatedImageId,q=2\x1b\\'),
        );

        backend.dispose();
        await wireInput.close();
      },
    );

    test(
      'catches synchronous exception in [E:Export] callback without crashing TUI',
      () async {
        final wireInput = StreamController<List<int>>.broadcast();
        final vt = VirtualTerminal(width: 100, height: 30);
        final report = KttyProbeReport();
        final backend = KttyWireTerminalBackend(
          wireInput: wireInput.stream,
          onWriteWire: vt.writeString,
          report: report,
          initialSize: const Point<int>(100, 30),
        );
        final stopHandle = KttyProbeStopHandle();

        final runFuture = runKttyProbeOnWire(
          backend,
          probeTimeout: const Duration(milliseconds: 200),
          stopHandle: stopHandle,
          onExportReport: (_) => throw StateError('read-only fs'),
        );

        await _pumpEventQueue(12);
        wireInput.add(utf8.encode('4e'));
        await _pumpEventQueue(12);
        expect(_bufferToText(vt.buffer), contains('Export failed:'));
        expect(_bufferToText(vt.buffer), contains('read-only fs'));

        // Interactive [R] re-probe restores top-left header cells without leaving a 2-cell hole.
        wireInput.add(utf8.encode('r'));
        await _pumpEventQueue(12);
        expect(_bufferToText(vt.buffer), contains('KTTY PROBE'));

        stopHandle.stop();
        await runFuture.timeout(const Duration(seconds: 3));
        backend.dispose();
        await wireInput.close();
        vt.dispose();
      },
    );

    test(
      'scrolls left Capability Matrix pane via keyboard, mouse wheel, and scrollbar click/drag',
      () async {
        final replies = StreamController<List<int>>.broadcast();
        final vt = VirtualTerminal(
          width: 100,
          height: 24,
          onReply: (reply) {
            final bytes = utf8.encode(reply);
            scheduleMicrotask(() {
              if (!replies.isClosed) replies.add(bytes);
            });
          },
        );
        final report = KttyProbeReport();
        final backend = KttyWireTerminalBackend(
          wireInput: replies.stream,
          onWriteWire: vt.writeString,
          report: report,
          initialSize: const Point<int>(100, 24),
        );
        final stopHandle = KttyProbeStopHandle();

        final runFuture = runKttyProbeOnWire(
          backend,
          probeTimeout: const Duration(milliseconds: 500),
          stopHandle: stopHandle,
        );

        await _pumpEventQueue(20);
        // Disable ?1016 pixels so SGR cell coordinates map 1:1 in test assertions.
        replies.add(utf8.encode('m'));
        await _pumpEventQueue(12);

        final totalEntries = report.entries.length;
        // 100x24 Overview: left pane width = floor((100 - 1) * 46 / 100) = 45,
        // body rows = 21, border = 2, title = 1 -> 18 visible matrix rows (rows 5..22 1-based).
        final initialText = _bufferToText(vt.buffer);
        expect(initialText, contains('1-18/$totalEntries'));
        expect(initialText, contains('Kitty Graphics Query'));
        expect(initialText, isNot(contains('Primary DA Sentinel')));

        // 1. Arrow Down scrolls by 1 row; Arrow Up scrolls back.
        replies.add(ascii.encode('\x1b[B'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('2-19/$totalEntries'));

        replies.add(ascii.encode('\x1b[A'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('1-18/$totalEntries'));

        // 2. PageDown, End, PageUp, Home navigate cleanly.
        replies.add(ascii.encode('\x1b[6~'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('18-35/$totalEntries'));

        replies.add(ascii.encode('\x1b[F'));
        await _pumpEventQueue(10);
        final endText = _bufferToText(vt.buffer);
        expect(
          endText,
          contains('${totalEntries - 18 + 1}-$totalEntries/$totalEntries'),
        );
        expect(endText, contains('Primary DA Sentinel'));

        replies.add(ascii.encode('\x1b[5~'));
        await _pumpEventQueue(10);
        final pageUpOffset = max(0, (totalEntries - 18) - 17);
        expect(
          _bufferToText(vt.buffer),
          contains('${pageUpOffset + 1}-${pageUpOffset + 18}/$totalEntries'),
        );

        replies.add(ascii.encode('\x1b[H'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('1-18/$totalEntries'));

        // 3. Mouse wheel down/up over left pane scrolls by 3 rows per notch.
        replies.add(ascii.encode('\x1b[<65;10;10M'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('4-21/$totalEntries'));

        replies.add(ascii.encode('\x1b[<64;10;10M'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('1-18/$totalEntries'));

        // 4. Hovering/moving mouse over the scrollbar does NOT scroll.
        //    Left pane cols 0..44 -> inner cols 2..42 -> scrollbar at 0-based x=42 (1-based col 43).
        //    Track rows: 0-based y=4..21 (1-based rows 5..22).
        replies.add(ascii.encode('\x1b[<35;43;22M'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('1-18/$totalEntries'));

        // 5. Left-click at bottom of scrollbar jumps to bottom; drag to top returns to top; release ends drag.
        replies.add(ascii.encode('\x1b[<0;43;22M'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('Primary DA Sentinel'));

        replies.add(ascii.encode('\x1b[<32;43;5M'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('1-18/$totalEntries'));

        replies.add(ascii.encode('\x1b[<0;43;5m'));
        await _pumpEventQueue(10);

        // 6. Tab 3 hides the matrix, so Down arrow does not scroll the hidden matrix.
        replies.add(utf8.encode('3'));
        await _pumpEventQueue(10);
        replies.add(ascii.encode('\x1b[B\x1b[B'));
        await _pumpEventQueue(10);
        replies.add(utf8.encode('2'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('1-18/$totalEntries'));

        // 7. On Tab 2 (Matrix), Down arrow scrolls the full-width matrix.
        replies.add(ascii.encode('\x1b[B'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('2-19/$totalEntries'));

        // 8. Modified navigation keys (Shift+Down, Alt+Up) do NOT scroll the matrix.
        replies.add(ascii.encode('\x1b[1;2B'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('2-19/$totalEntries'));
        replies.add(ascii.encode('\x1b[1;3A'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('2-19/$totalEntries'));

        // 9. Missed release during scrollbar drag recovers cleanly on move/wheel.
        //    Switch back to Tab 1 (Overview), start drag at bottom (col 43, row 22),
        //    send a move event without release, then wheel up -> must still scroll!
        replies.add(utf8.encode('1'));
        await _pumpEventQueue(10);
        replies.add(ascii.encode('\x1b[<0;43;22M'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('Primary DA Sentinel'));
        replies.add(ascii.encode('\x1b[<35;10;10M'));
        await _pumpEventQueue(8);
        replies.add(ascii.encode('\x1b[<64;10;10M'));
        await _pumpEventQueue(10);
        expect(
          _bufferToText(vt.buffer),
          isNot(contains('Primary DA Sentinel')),
        );

        // 10. Switching tabs mid-drag does not scroll the unmounted matrix on subsequent drag events.
        replies.add(ascii.encode('\x1b[H'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('1-18/$totalEntries'));
        replies.add(
          ascii.encode('\x1b[<0;43;5M'),
        ); // press at top of scrollbar (offset stays 0)
        await _pumpEventQueue(8);
        replies.add(utf8.encode('3')); // unmount matrix mid-drag
        await _pumpEventQueue(10);
        replies.add(
          ascii.encode('\x1b[<32;43;22M\x1b[<0;43;22m'),
        ); // drag to bottom & release
        await _pumpEventQueue(10);
        replies.add(utf8.encode('1'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('1-18/$totalEntries'));

        // 11. Growing viewport tall enough to fit all entries clamps offset so shrinking back stays at 0.
        replies.add(ascii.encode('\x1b[F'));
        await _pumpEventQueue(10);
        expect(_bufferToText(vt.buffer), contains('Primary DA Sentinel'));
        final tallHeight = totalEntries + 10;
        vt.resize(100, tallHeight);
        backend.updateSize(100, tallHeight);
        await _pumpEventQueue(12);
        vt.resize(100, 24);
        backend.updateSize(100, 24);
        await _pumpEventQueue(12);
        expect(_bufferToText(vt.buffer), contains('1-18/$totalEntries'));

        stopHandle.stop();
        await runFuture.timeout(const Duration(seconds: 3));
        backend.dispose();
        await replies.close();
        vt.dispose();
      },
    );
  });
}
