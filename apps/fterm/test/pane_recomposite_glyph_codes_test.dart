import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/workspace/fterm_pane_controller.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_pty/termui_pty.dart';

void main() {
  group('FtermPaneController GlyphCellList recomposition', () {
    test('incremental dirtySpans recomposition copies glyphCodes and resolves default, truecolor, and indexed cells', () async {
      final backend = _FakePtyBackend();
      final router = PtyRouter();
      final session = router.createSession(
        backend: backend,
        initialCols: 16,
        initialRows: 4,
        emitIndexedColors: true,
      );
      final port = session.openPort(initialCols: 16, initialRows: 4);
      final resolver = TerminalColorResolver(
        theme: tui.TerminalColorTheme.solarizedDark,
        settings: const TerminalThemeSettings(
          minimumContrast: 4.5,
          boldIsBright: true,
        ),
      );
      final pane = FtermPaneController(
        paneId: 'inc-pane',
        port: port,
        colorResolver: resolver,
      );

      // Write default ASCII, 24-bit RGB truecolor, and indexed ANSI cells.
      backend.emitUtf8(
        'plain\r\n'
        '\x1b[38;2;12;34;56;48;2;78;90;12mRGB\r\n'
        '\x1b[1;31;44mIDX\x1b[0m',
      );
      await Future<void>.delayed(Duration.zero);

      final buf = pane.displayBuffer;
      expect(buf.glyphCodes[0], equals('p'.codeUnitAt(0)));
      expect(buf.getCharacter(4, 0), equals('n'));

      // Truecolor row (row 1): RGB passes through untouched.
      final rgbCell = 1 * 16;
      expect(buf.glyphCodes[rgbCell], equals('R'.codeUnitAt(0)));
      expect(buf.attributes[rgbCell * 3], equals(0xFF0C2238));
      expect(buf.attributes[rgbCell * 3 + 1], equals(0xFF4E5A0C));

      // Indexed ANSI row (row 2): resolved via theme/contrast.
      final idxCell = 2 * 16;
      expect(buf.glyphCodes[idxCell], equals('I'.codeUnitAt(0)));
      expect(buf.attributes[idxCell * 3].isAnsiIndexed, isFalse);
      expect(buf.attributes[idxCell * 3 + 1].isAnsiIndexed, isFalse);

      // Incremental single-cell update on row 0 via dirtySpans.
      backend.emitUtf8('\x1b[1;3H\x1b[32mZ\x1b[0m');
      await Future<void>.delayed(Duration.zero);

      expect(buf.glyphCodes[2], equals('Z'.codeUnitAt(0)));
      expect(buf.glyphCodes[0], equals('p'.codeUnitAt(0)));
      expect(buf.attributes[2 * 3].isAnsiIndexed, isFalse);
      expect(buf.attributes[2 * 3], isNot(equals(0)));

      // lookupVirtualLine uses zero-copy rowCharactersView on live rows.
      final liveSlice = pane.lookupVirtualLine(0);
      expect(liveSlice, isNotNull);
      expect(liveSlice!.characters.take(5).join(), equals('plZin'));

      await pane.dispose(disposePort: false);
      await port.dispose();
      await router.dispose();
    });

    test('incremental cursor movement restores previous cursor cell glyph and attributes cleanly', () async {
      final backend = _FakePtyBackend();
      final router = PtyRouter();
      final session = router.createSession(
        backend: backend,
        initialCols: 12,
        initialRows: 3,
        emitIndexedColors: true,
      );
      final port = session.openPort(initialCols: 12, initialRows: 3);
      final resolver = TerminalColorResolver(
        theme: tui.TerminalColorTheme.termuiDark,
        settings: const TerminalThemeSettings(),
      );
      final pane = FtermPaneController(
        paneId: 'cursor-pane',
        port: port,
        colorResolver: resolver,
      )..setFocused(true);

      // Put a ZWJ emoji at col 0 and ASCII 'A' at col 2, cursor at (0, 0).
      backend.emitUtf8('👨‍👩‍👧‍👦A\x1b[1;1H');
      await Future<void>.delayed(Duration.zero);

      final buf = pane.displayBuffer;
      expect(buf.getCharacter(0, 0), equals('👨‍👩‍👧‍👦'));
      expect(
        buf.glyphCodes[0] & tui.GlyphCellList.clusterFlag,
        isNot(equals(0)),
      );
      expect(tui.Modifier.has(buf.attributes[2], tui.Modifier.reverse), isTrue);

      // Move cursor to (2, 0): col 0 must be restored with reverse cleared
      // and ZWJ grapheme intact, while col 2 receives reverse cursor.
      backend.emitUtf8('\x1b[1;3H');
      await Future<void>.delayed(Duration.zero);

      expect(buf.getCharacter(0, 0), equals('👨‍👩‍👧‍👦'));
      expect(
        tui.Modifier.has(buf.attributes[2], tui.Modifier.reverse),
        isFalse,
      );
      expect(buf.getCharacter(2, 0), equals('A'));
      expect(
        tui.Modifier.has(buf.attributes[2 * 3 + 2], tui.Modifier.reverse),
        isTrue,
      );

      await pane.dispose(disposePort: false);
      await port.dispose();
      await router.dispose();
    });

    test('default termui_dark cursor stays visible over single-cell SGR 7 zsh cursor highlight while punching out of multi-cell reversed runs', () async {
      final backend = _FakePtyBackend();
      final router = PtyRouter();
      final session = router.createSession(
        backend: backend,
        initialCols: 16,
        initialRows: 3,
        emitIndexedColors: true,
      );
      final port = session.openPort(initialCols: 16, initialRows: 3);
      final resolver = TerminalColorResolver(
        theme: tui.TerminalColorTheme.termuiDark,
        settings: const TerminalThemeSettings(),
      );
      final pane = FtermPaneController(
        paneId: 'zsh-cursor-pane',
        port: port,
        colorResolver: resolver,
      )..setFocused(true);

      // 1. End of line after typing "echo hello": cursor at col 10 (space).
      backend.emitUtf8('echo hello');
      await Future<void>.delayed(Duration.zero);
      var buf = pane.displayBuffer;
      expect(
        tui.Modifier.has(buf.getModifiers(10, 0), tui.Modifier.reverse),
        isTrue,
      );

      // 2. Left arrow in zsh with zle cursor standout (\x1b[7mo\x1b[27m):
      // single-cell SGR 7 must NOT cancel out the inverse cursor.
      backend.emitUtf8('\x08\x1b[7mo\x1b[27m\x08');
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(buf.getCharacter(9, 0), equals('o'));
      expect(
        tui.Modifier.has(buf.getModifiers(9, 0), tui.Modifier.reverse),
        isTrue,
        reason: 'Cursor on single-cell SGR 7 highlight must stay inverted.',
      );
      expect(
        tui.Modifier.has(buf.getModifiers(10, 0), tui.Modifier.reverse),
        isFalse,
      );

      // 3. Second left arrow onto 'l': 'l' is inverted and 'o' is restored.
      backend.emitUtf8('\x08\x1b[7ml\x1b[27m\x1b[27mo\x08\x08');
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(buf.getCharacter(8, 0), equals('l'));
      expect(
        tui.Modifier.has(buf.getModifiers(8, 0), tui.Modifier.reverse),
        isTrue,
      );
      expect(
        tui.Modifier.has(buf.getModifiers(9, 0), tui.Modifier.reverse),
        isFalse,
      );

      // 4. Multi-cell reversed run (e.g., vim visual selection / status bar):
      // cursor punches out at the start (right-neighbor only), middle, and end.
      backend.emitUtf8('\x1b[2;1H\x1b[7mSELECT\x1b[27m\x1b[2;1H');
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(buf.getCharacter(0, 1), equals('S'));
      expect(
        tui.Modifier.has(buf.getModifiers(0, 1), tui.Modifier.reverse),
        isFalse,
        reason:
            'Cursor at start of a multi-cell reversed run should invert back '
            'via the right-neighbor check.',
      );
      expect(
        tui.Modifier.has(buf.getModifiers(1, 1), tui.Modifier.reverse),
        isTrue,
      );

      backend.emitUtf8('\x1b[2;3H');
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(buf.getCharacter(2, 1), equals('L'));
      expect(
        tui.Modifier.has(buf.getModifiers(1, 1), tui.Modifier.reverse),
        isTrue,
      );
      expect(
        tui.Modifier.has(buf.getModifiers(2, 1), tui.Modifier.reverse),
        isFalse,
        reason:
            'Cursor inside a multi-cell reversed run should invert back '
            'so it contrasts with surrounding reversed cells.',
      );
      expect(
        tui.Modifier.has(buf.getModifiers(3, 1), tui.Modifier.reverse),
        isTrue,
      );

      backend.emitUtf8('\x1b[2;6H');
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(buf.getCharacter(5, 1), equals('T'));
      expect(
        tui.Modifier.has(buf.getModifiers(4, 1), tui.Modifier.reverse),
        isTrue,
      );
      expect(
        tui.Modifier.has(buf.getModifiers(5, 1), tui.Modifier.reverse),
        isFalse,
      );

      // 5. Single wide glyph (CJK) under SGR 7: its continuation cell at cx + 1
      // must not be treated as a reversed neighbor.
      backend.emitUtf8('\x1b[3;1Ha\x1b[7m漢\x1b[27mb\x1b[3;2H');
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(buf.getCharacter(1, 2), equals('漢'));
      expect(
        tui.Modifier.has(buf.getModifiers(1, 2), tui.Modifier.reverse),
        isTrue,
        reason:
            'Single wide glyph under SGR 7 must keep Modifier.reverse active.',
      );

      // 6. Wide glyph inside a multi-cell reversed run: punching out must clear
      // Modifier.reverse on both the lead cell and its continuation cell, and
      // moving the cursor away must restore both via incremental recomposition.
      backend.emitUtf8('\x1b[3;1H\x1b[2K\x1b[7m漢b\x1b[27m\x1b[3;1H');
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(buf.getCharacter(0, 2), equals('漢'));
      expect(
        buf.glyphCodes[2 * 16 + 1],
        equals(tui.GlyphCellList.wideContinuationCode),
      );
      expect(
        tui.Modifier.has(buf.getModifiers(0, 2), tui.Modifier.reverse),
        isFalse,
        reason:
            'Wide glyph inside a multi-cell reversed run should punch out '
            'via the cx + 2 right-neighbor check.',
      );
      expect(
        tui.Modifier.has(buf.getModifiers(1, 2), tui.Modifier.reverse),
        isFalse,
        reason:
            'Wide continuation cell at cx + 1 must also clear Modifier.reverse '
            'so the right half of the glyph does not stay inverted.',
      );
      expect(
        tui.Modifier.has(buf.getModifiers(2, 2), tui.Modifier.reverse),
        isTrue,
      );

      // Moving cursor onto 'b' restores both cells of '漢' and punches out 'b'.
      backend.emitUtf8('\x1b[3;3H');
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(
        tui.Modifier.has(buf.getModifiers(0, 2), tui.Modifier.reverse),
        isTrue,
      );
      expect(
        tui.Modifier.has(buf.getModifiers(1, 2), tui.Modifier.reverse),
        isTrue,
      );
      expect(
        tui.Modifier.has(buf.getModifiers(2, 2), tui.Modifier.reverse),
        isFalse,
      );

      // 7. Kitty placeholder neighbor carrying Modifier.reverse must be ignored
      // by _isVisuallyReversed so an adjacent single-cell SGR 7 cursor stays
      // inverted.
      final pxB64 = base64Encode(Uint8List.fromList([0, 255, 0, 255]));
      backend.emitUtf8(
        '\x1b[3;1H\x1b[2K'
        '\x1b_Ga=t,U=1,i=42,s=1,v=1,f=32,c=1,r=1;$pxB64\x1b\\'
        '\x1b[7m${tui.kittyPlaceholderCell(0, 0)}x\x1b[27m\x1b[3;2H',
      );
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(
        tui.Modifier.has(buf.getModifiers(0, 2), tui.Modifier.kittyPlaceholder),
        isTrue,
      );
      expect(
        tui.Modifier.has(buf.getModifiers(0, 2), tui.Modifier.reverse),
        isTrue,
      );
      expect(buf.getCharacter(1, 2), equals('x'));
      expect(
        tui.Modifier.has(buf.getModifiers(1, 2), tui.Modifier.reverse),
        isTrue,
        reason:
            'Reversed Kitty placeholder neighbor must not cancel out an '
            'adjacent single-cell SGR 7 cursor.',
      );

      // 8. Right-edge column boundaries: single-cell SGR 7 at cx == width - 1
      // and single wide glyph under SGR 7 at cx == width - 2 stay bounds-safe
      // and keep Modifier.reverse active.
      backend.emitUtf8('\x1b[3;1H\x1b[2K\x1b[3;16H\x1b[7mz\x1b[27m\x1b[3;16H');
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(buf.getCharacter(15, 2), equals('z'));
      expect(
        tui.Modifier.has(buf.getModifiers(15, 2), tui.Modifier.reverse),
        isTrue,
      );

      backend.emitUtf8('\x1b[3;1H\x1b[2K\x1b[3;15H\x1b[7m漢\x1b[27m\x1b[3;15H');
      await Future<void>.delayed(Duration.zero);
      buf = pane.displayBuffer;
      expect(buf.getCharacter(14, 2), equals('漢'));
      expect(
        buf.glyphCodes[2 * 16 + 15],
        equals(tui.GlyphCellList.wideContinuationCode),
      );
      expect(
        tui.Modifier.has(buf.getModifiers(14, 2), tui.Modifier.reverse),
        isTrue,
      );

      await pane.dispose(disposePort: false);
      await port.dispose();
      await router.dispose();
    });

    test('scrollback row blending copies ZWJ, CJK, underline colors, OSC 8 URIs, blank tails, cleared rows, and scrollbar thumb', () async {
      final backend = _FakePtyBackend();
      final router = PtyRouter();
      final session = router.createSession(
        backend: backend,
        initialCols: 16,
        initialRows: 4,
        emitIndexedColors: true,
      );
      final port = session.openPort(initialCols: 16, initialRows: 4);
      final resolver = TerminalColorResolver(
        theme: tui.TerminalColorTheme.solarizedDark,
        settings: const TerminalThemeSettings(),
      );
      final pane = FtermPaneController(
        paneId: 'sb-pane',
        port: port,
        colorResolver: resolver,
      );

      // Emit 7 lines into a 4-row terminal so 3 lines enter scrollback:
      // line 0: short ASCII + OSC 8 link + SGR 58 underline color
      // line 1: ZWJ emoji + wide CJK
      // line 2: empty blank line
      // lines 3..6: live rows
      backend.emitUtf8(
        '\x1b[58;2;255;128;0m\x1b]8;;https://dart.dev\x1b\\Hi\x1b]8;;\x1b\\\x1b[0m\r\n'
        '👩‍🚀漢\r\n'
        '\r\n'
        'LIVE3\r\n'
        'LIVE4\r\n'
        'LIVE5\r\n'
        'LIVE6',
      );
      await Future<void>.delayed(Duration.zero);

      pane.scrollLines(3);
      final buf = pane.displayBuffer;

      // Row 0: scrollback line 0 with link, underline color, and blank tail.
      expect(buf.getCharacter(0, 0), equals('H'));
      expect(buf.getCharacter(1, 0), equals('i'));
      expect(buf.getUri(0, 0), equals('https://dart.dev'));
      expect(buf.getUnderlineColor(0, 0), equals(0xFFFF8000));
      expect(buf.glyphCodes[2], equals(tui.GlyphCellList.spaceCode));

      // Row 1: scrollback line 1 with ZWJ cluster and wide CJK continuation.
      expect(buf.getCharacter(0, 1), equals('👩‍🚀'));
      expect(buf.glyphCodes[1 * 16 + 1], equals(0));
      expect(buf.getCharacter(2, 1), equals('漢'));
      expect(buf.glyphCodes[1 * 16 + 3], equals(0));

      // Row 2: empty scrollback line filled with spaceCode.
      expect(buf.glyphCodes[2 * 16], equals(tui.GlyphCellList.spaceCode));

      // Row 3: live row 0 ('LIVE3') blended below scrollback.
      expect(buf.getCharacter(0, 3), equals('L'));
      expect(buf.getCharacter(4, 3), equals('3'));

      // Rightmost column has scrollbar thumb (U+2590 '▐').
      var foundThumb = false;
      for (var y = 0; y < buf.height; y++) {
        if (buf.glyphCodes[y * buf.width + (buf.width - 1)] == 0x2590) {
          foundThumb = true;
        }
      }
      expect(foundThumb, isTrue);

      // Jump back to live bottom.
      pane.jumpToBottom();
      expect(pane.scrollOffsetLines, equals(0));
      expect(pane.displayBuffer.getCharacter(0, 0), equals('L'));
      expect(pane.displayBuffer.getCharacter(4, 0), equals('3'));

      await pane.dispose(disposePort: false);
      await port.dispose();
      await router.dispose();
    });

    test('remaps multi-codepoint ZWJ clusters safely across remote source and display buffers with differing cluster tables', () async {
      const cols = 12;
      const rows = 3;
      const sessionId = SessionId('zwj-remap');

      final toClient = StreamController<Uint8List>(sync: true);
      final fromClient = StreamController<Uint8List>(sync: true);
      final sub = fromClient.stream.listen((_) {});
      final transport = WsClientTransport(
        channelFactory: () async =>
            StreamChannel<Uint8List>(toClient.stream, fromClient.sink),
      );
      final repo = CastClientRepository(
        transport: transport,
        enableReconnect: false,
      );

      await repo.connect();
      toClient.add(
        BufferFrameCodec.encode(const AuthAcceptedFrame(role: .client)),
      );
      await Future<void>.delayed(Duration.zero);

      final port = repo.openTerminalPort(
        sessionId,
        initialCols: cols,
        initialRows: rows,
      );
      await Future<void>.delayed(Duration.zero);

      final resolver = TerminalColorResolver(
        theme: tui.TerminalColorTheme.termuiDark,
        settings: const TerminalThemeSettings(),
      );
      final pane = FtermPaneController(
        paneId: 'zwj-pane',
        port: port,
        colorResolver: resolver,
        remoteSessionRef: (
          connectionId: migratedDefaultRelayConnectionId,
          sessionId: sessionId,
        ),
      );

      // Seed displayBuffer with a different cluster ordering first.
      pane.displayBuffer.glyphCellList[0] = '🇺🇸';
      pane.displayBuffer.glyphCellList[2] = '👨‍💻';

      // Snapshot with a distinct cluster table in the source buffer.
      final snapBuf = tui.Buffer.blank(cols, rows);
      snapBuf.setCell(0, 0, '👨‍👩‍👧‍👦', 0, 0, 0);
      snapBuf.setCell(1, 0, '', 0, 0, 0);
      snapBuf.setCell(2, 0, '🏳️‍🌈', 0, 0, 0);
      snapBuf.setCell(3, 0, '', 0, 0, 0);
      snapBuf.setCell(0, 1, '👩‍🚀', const tui.Color.ansi(3).argb, 0, 0);
      snapBuf.setCell(1, 1, '', 0, 0, 0);

      toClient.add(
        BufferFrameCodec.encode(
          BufferSnapshotFrame(
            snapshot: BufferSnapshot.fromBuffer(
              sessionId: sessionId,
              seq: 1,
              buffer: snapBuf,
              cursor: const CursorState(x: 0, y: 0, visible: false),
              modes: TerminalModes.defaults,
              scrollback: const ScrollbackWindow(
                clearSeq: 0,
                oldestLine: 0,
                totalLines: 2,
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(pane.displayBuffer.getCharacter(0, 0), equals('👨‍👩‍👧‍👦'));
      expect(pane.displayBuffer.getCharacter(2, 0), equals('🏳️‍🌈'));
      expect(pane.displayBuffer.getCharacter(0, 1), equals('👩‍🚀'));

      // Incremental delta introducing another ZWJ cluster on row 2.
      final deltaAttrs = Uint32List(2 * 3);
      toClient.add(
        BufferFrameCodec.encode(
          BufferDeltaFrame(
            delta: BufferDelta(
              sessionId: sessionId,
              baseSeq: 1,
              seq: 2,
              cols: cols,
              rows: rows,
              cursor: const CursorState(x: 0, y: 2, visible: false),
              modes: TerminalModes.defaults,
              scrollback: const ScrollbackWindow(
                clearSeq: 0,
                oldestLine: 0,
                totalLines: 2,
              ),
              runs: [
                CellRun(
                  startIndex: 2 * cols,
                  characters: const ['🧑‍🔬', ''],
                  attributes: deltaAttrs,
                ),
              ],
            ),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(pane.displayBuffer.getCharacter(0, 2), equals('🧑‍🔬'));
      expect(pane.displayBuffer.glyphCodes[2 * cols + 1], equals(0));
      expect(pane.displayBuffer.getCharacter(0, 0), equals('👨‍👩‍👧‍👦'));

      // Scrolling into unhydrated remote scrollback invokes _clearScreenRow.
      pane.scrollLines(2);
      expect(
        pane.displayBuffer.glyphCodes[0],
        equals(tui.GlyphCellList.spaceCode),
      );
      expect(
        pane.displayBuffer.glyphCodes[cols],
        equals(tui.GlyphCellList.spaceCode),
      );

      await pane.dispose(disposePort: false);
      await port.dispose();
      await sub.cancel();
      await toClient.close();
      await fromClient.close();
      await repo.dispose();
    });

    test('WorkspaceBufferCompositor.rowCharactersView exposes zero-copy read-only row slice', () {
      final buf = tui.Buffer.blank(6, 2)
        ..writeString(0, 0, 'https:', const tui.Style())
        ..setCell(0, 1, '👨‍👩‍👧‍👦', 0, 0, 0)
        ..setCell(1, 1, '', 0, 0, 0)
        ..setCell(2, 1, 'X', 0, 0, 0);

      final row0 = WorkspaceBufferCompositor.rowCharactersView(buf, 0);
      final row1 = WorkspaceBufferCompositor.rowCharactersView(buf, 1);

      expect(row0.length, equals(6));
      expect(row0.join(), equals('https:'));
      expect(row1[0], equals('👨‍👩‍👧‍👦'));
      expect(row1[1], equals(''));
      expect(row1[2], equals('X'));
      expect(() => row0[0] = '!', throwsUnsupportedError);
      expect(() => row0.length = 1, throwsUnsupportedError);
      expect(() => row0[6], throwsRangeError);
      expect(
        () => WorkspaceBufferCompositor.rowCharactersView(buf, 2),
        throwsRangeError,
      );
    });
  });
}

final class _FakePtyBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCode = Completer<int>();

  void emitUtf8(String text) {
    if (!_output.isClosed) {
      _output.add(Uint8List.fromList(utf8.encode(text)));
    }
  }

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void write(Uint8List bytes) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exitCode.isCompleted) _exitCode.complete(0);
  }

  @override
  Future<void> dispose() async {
    if (!_output.isClosed) await _output.close();
    if (!_exitCode.isCompleted) _exitCode.complete(0);
  }
}
