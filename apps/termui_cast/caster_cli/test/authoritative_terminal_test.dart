import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:termui/termui.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_caster_cli/termui_caster_cli.dart';
import 'package:termui_pty/termui_pty.dart';
import 'package:test/test.dart';

void main() {
  const sessionId = SessionId('sess-vt');

  group('AuthoritativeTerminal', () {
    test(
      'emits initial snapshot keyframe then minimal CellRun deltas matching Buffer',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 20,
          initialRows: 6,
        );
        addTearDown(auth.dispose);

        check(auth.cols).equals(20);
        check(auth.rows).equals(6);
        check(auth.seq).equals(0);
        check(auth.isDirty).isTrue();
        check(auth.cursor).equals(CursorState.origin);
        check(auth.modes).equals(TerminalModes.defaults);

        final first = auth.takeNextFrame();
        check(first).isA<BufferSnapshotFrame>();
        final snap = (first as BufferSnapshotFrame).snapshot;
        check(snap.seq).equals(1);
        check(snap.cols).equals(20);
        check(snap.rows).equals(6);
        check(auth.isDirty).isFalse();
        check(auth.takeNextFrame()).isNull();
        check(auth.seq).equals(1);

        final clientBuffer = snap.toBuffer();

        // Feed 24-bit foreground + bold, wide emoji, cursor jump, and SGR mouse mode.
        auth.writeOutput(
          utf8.encode(
            '\x1b[1;38;2;255;128;0mHi🚀\x1b[0m\x1b[3;5H\x1b[?1000;1006h',
          ),
        );
        check(auth.isDirty).isTrue();

        final second = auth.takeNextFrame();
        check(second).isA<BufferDeltaFrame>();
        final delta = (second as BufferDeltaFrame).delta;
        check(delta.seq).equals(2);
        check(delta.baseSeq).equals(1);
        check(delta.cursor).equals(const CursorState(x: 4, y: 2));
        check(
          delta.modes,
        ).equals(const TerminalModes(mouseTracking: true, sgrMouse: true));
        check(delta.runs.length).equals(1);
        check(delta.runs.single.startIndex).equals(0);
        check(delta.runs.single.characters).deepEquals(['H', 'i', '🚀', '']);

        final applied = BufferFrameCodec.applyDelta(
          buffer: clientBuffer,
          currentSeq: snap.seq,
          delta: delta,
        );
        check(applied).isTrue();
        check(clientBuffer.characters).deepEquals(auth.buffer.characters);
        check(clientBuffer.attributes).deepEquals(auth.buffer.attributes);
        check(
          clientBuffer.getModifiers(0, 0) & Modifier.bold,
        ).not((it) => it.equals(0));
      },
    );

    test('emits empty-run delta on cursor-only move and skips no-op writes', () {
      final auth = AuthoritativeTerminal(
        sessionId: sessionId,
        initialCols: 16,
        initialRows: 4,
      );
      addTearDown(auth.dispose);

      final initialSnap = auth.takeSnapshot();
      check(initialSnap.seq).equals(1);
      check(auth.isDirty).isFalse();

      // Move cursor to 1-indexed row 2, col 6 -> 0-indexed (5, 1).
      auth.writeOutput(utf8.encode('\x1b[2;6H'));
      final cursorDeltaMsg = auth.takeNextFrame();
      check(cursorDeltaMsg).isA<BufferDeltaFrame>();
      final cursorDelta = (cursorDeltaMsg as BufferDeltaFrame).delta;
      check(cursorDelta.seq).equals(2);
      check(cursorDelta.baseSeq).equals(1);
      check(cursorDelta.runs).isEmpty();
      check(cursorDelta.cursor).equals(const CursorState(x: 5, y: 1));

      // Repeat exact same cursor position: VirtualTerminal notifies, diff finds no change.
      auth.writeOutput(utf8.encode('\x1b[2;6H'));
      check(auth.takeNextFrame()).isNull();
      check(auth.seq).equals(2);
      check(auth.isDirty).isFalse();
    });

    test(
      'resize forces a full BufferSnapshotFrame keyframe before resuming deltas',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 12,
          initialRows: 4,
        );
        addTearDown(auth.dispose);

        auth.writeOutput(utf8.encode('Prompt> '));
        final first = auth.takeNextFrame() as BufferSnapshotFrame;
        check(first.snapshot.seq).equals(1);

        // Same dimensions are a no-op.
        check(auth.resize(12, 4)).isFalse();
        check(auth.isDirty).isFalse();

        // Resize to 24x8 forces a snapshot keyframe on next takeNextFrame().
        check(auth.resize(24, 8)).isTrue();
        check(auth.cols).equals(24);
        check(auth.rows).equals(8);
        check(auth.isDirty).isTrue();

        final resizedMsg = auth.takeNextFrame();
        check(resizedMsg).isA<BufferSnapshotFrame>();
        final resizedSnap = (resizedMsg as BufferSnapshotFrame).snapshot;
        check(resizedSnap.seq).equals(2);
        check(resizedSnap.cols).equals(24);
        check(resizedSnap.rows).equals(8);

        final clientBuffer = resizedSnap.toBuffer();

        // Next write produces an incremental delta against seq 2.
        auth.writeOutput(utf8.encode('ls'));
        final postResizeMsg = auth.takeNextFrame();
        check(postResizeMsg).isA<BufferDeltaFrame>();
        final postResizeDelta = (postResizeMsg as BufferDeltaFrame).delta;
        check(postResizeDelta.seq).equals(3);
        check(postResizeDelta.baseSeq).equals(2);
        check(
          BufferFrameCodec.applyDelta(
            buffer: clientBuffer,
            currentSeq: resizedSnap.seq,
            delta: postResizeDelta,
          ),
        ).isTrue();
        check(clientBuffer.characters).deepEquals(auth.buffer.characters);

        // Solicited snapshotCurrent() on a clean grid returns seq=3 without bumping seq.
        final solicited = auth.snapshotCurrent();
        check(solicited.seq).equals(3);
        check(auth.seq).equals(3);
        check(auth.isDirty).isFalse();
      },
    );

    test(
      'Utf8ChunkDecoder reassembles multi-byte UTF-8 graphemes split across frames',
      () {
        final decoded = <String>[];
        final decoder = Utf8ChunkDecoder(decoded.add);
        final rocketBytes = utf8.encode('🚀'); // 4 bytes: F0 9F 9A 80
        decoder.add(rocketBytes.sublist(0, 2));
        check(decoded).isEmpty();
        decoder.add(rocketBytes.sublist(2));
        decoder.close();
        check(decoded.join()).equals('🚀');
      },
    );

    test(
      'clears Oh My Zsh status-line backgrounds on SGR 39/49, clear (CSI 2J/3J), and reset (ESC c) for deltas and fresh snapshots',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 24,
          initialRows: 4,
        );
        addTearDown(auth.dispose);

        final clientBuffer = auth.takeSnapshot().toBuffer();
        var clientSeq = auth.seq;

        // 1. Simulate zsh PROMPT_SP + Oh My Zsh multi-segment colored status line + SGR 39/49 reset + CHA (\x1b[1G).
        auth.writeOutput(
          utf8.encode(
            '\x1b[48;5;24;37m ~/src \x1b[44;33m git:main \x1b[49;39m  \x1b[K\r\n'
            '\x1b[41mERR\x1b[0m\x1b[1G\$ ',
          ),
        );
        final omzFrame = auth.takeNextFrame() as BufferDeltaFrame;
        check(
          BufferFrameCodec.applyDelta(
            buffer: clientBuffer,
            currentSeq: clientSeq,
            delta: omzFrame.delta,
          ),
        ).isTrue();
        clientSeq = omzFrame.delta.seq;

        // SGR 49;39 trailing spaces at cols 17..18 and CSI K at 19..23 must have bg == 0, fg == 0.
        check(clientBuffer.getBackground(17, 0)).equals(0);
        check(clientBuffer.getForeground(17, 0)).equals(0);
        check(clientBuffer.getBackground(20, 0)).equals(0);
        // CHA (\x1b[1G) rewound row 1 to col 0 and overwrote 'ER' with '$ ' (unstyled bg == 0).
        check(clientBuffer.getCharacter(0, 1)).equals(r'$');
        check(clientBuffer.getCharacter(1, 1)).equals(' ');
        check(clientBuffer.getBackground(0, 1)).equals(0);
        check(clientBuffer.getBackground(1, 1)).equals(0);

        // 2. Run `clear` (\x1b[H\x1b[2J\x1b[3J): every cell on row 0 and row 1 must clear bg/fg/modifiers to 0.
        auth.writeOutput(utf8.encode('\x1b[H\x1b[2J\x1b[3J'));
        final clearFrame = auth.takeNextFrame() as BufferDeltaFrame;
        check(
          BufferFrameCodec.applyDelta(
            buffer: clientBuffer,
            currentSeq: clientSeq,
            delta: clearFrame.delta,
          ),
        ).isTrue();
        clientSeq = clearFrame.delta.seq;

        for (var y = 0; y < auth.rows; y++) {
          for (var x = 0; x < auth.cols; x++) {
            check(clientBuffer.getCharacter(x, y)).equals(' ');
            check(clientBuffer.getForeground(x, y)).equals(0);
            check(clientBuffer.getBackground(x, y)).equals(0);
            check(clientBuffer.getModifiers(x, y)).equals(0);
          }
        }

        // Brand-new client connecting after `clear` receives snapshotCurrent() with zero stale backgrounds.
        final reconnectAfterClear = auth.snapshotCurrent().toBuffer();
        for (var y = 0; y < auth.rows; y++) {
          for (var x = 0; x < auth.cols; x++) {
            check(reconnectAfterClear.getBackground(x, y)).equals(0);
            check(reconnectAfterClear.getModifiers(x, y)).equals(0);
          }
        }

        // 3. Paint colored status bar, enable mouse + hide cursor (?25l), then run `reset` (\x1bc\x1b[!p).
        auth.writeOutput(
          utf8.encode('\x1b[45;32mSTATUS_BAR\x1b[?1000;1006h\x1b[?25l'),
        );
        final statusDelta = (auth.takeNextFrame() as BufferDeltaFrame).delta;
        check(statusDelta.cursor.visible).isFalse();
        check(statusDelta.modes.mouseTracking).isTrue();
        check(
          BufferFrameCodec.applyDelta(
            buffer: clientBuffer,
            currentSeq: clientSeq,
            delta: statusDelta,
          ),
        ).isTrue();
        clientSeq = statusDelta.seq;

        auth.writeOutput(utf8.encode('\x1bc\x1b[!p\x1b[?3;4l\x1b[4l\x1b>'));
        final resetDelta = (auth.takeNextFrame() as BufferDeltaFrame).delta;
        check(resetDelta.cursor).equals(CursorState.origin);
        check(resetDelta.modes).equals(TerminalModes.defaults);
        check(
          BufferFrameCodec.applyDelta(
            buffer: clientBuffer,
            currentSeq: clientSeq,
            delta: resetDelta,
          ),
        ).isTrue();
        clientSeq = resetDelta.seq;

        for (var x = 0; x < 10; x++) {
          check(clientBuffer.getCharacter(x, 0)).equals(' ');
          check(clientBuffer.getBackground(x, 0)).equals(0);
          check(clientBuffer.getForeground(x, 0)).equals(0);
        }

        // 4. Scrolling and resizing keep new cells opaque (no Modifier.transparent leak).
        auth.writeOutput(utf8.encode('r0\r\nr1\r\nr2\r\nr3\r\nr4'));
        auth.takeNextFrame();
        check(auth.buffer.getModifiers(0, 3) & Modifier.transparent).equals(0);
        auth.resize(30, 6);
        check(auth.buffer.getModifiers(28, 5) & Modifier.transparent).equals(0);
      },
    );

    test(
      'handles BCE erases, wide-grapheme healing, alt screen (?1049), DECSTBM margins, ICH/DCH, and SGR palettes',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 10,
          initialRows: 5,
        );
        addTearDown(auth.dispose);
        auth.takeSnapshot();

        // 1. Wide grapheme wrap at rightmost col (col 9) + split healing on overwrite & erase.
        auth.writeOutput(utf8.encode('\x1b[1;10H🚀'));
        check(auth.buffer.getCharacter(9, 0)).equals(' ');
        check(auth.buffer.getCharacter(0, 1)).equals('🚀');
        check(auth.buffer.getCharacter(1, 1)).equals('');

        // Overwriting trailing half (col 1, row 1) heals leading half (col 0, row 1) to ' '.
        auth.writeOutput(utf8.encode('\x1b[2;2HX'));
        check(auth.buffer.getCharacter(0, 1)).equals(' ');
        check(auth.buffer.getCharacter(1, 1)).equals('X');

        // Overwriting leading half heals trailing half, and shrink-resize heals clipped wide char.
        auth.writeOutput(utf8.encode('\x1b[2;3H🚀\x1b[2;3HY\x1b[2;5H🚀'));
        check(auth.buffer.getCharacter(2, 1)).equals('Y');
        check(auth.buffer.getCharacter(3, 1)).equals(' ');
        check(auth.buffer.getCharacter(4, 1)).equals('🚀');
        auth.resize(
          5,
          5,
        ); // col 4 is rightmost; trailing half clipped -> healed to ' '.
        check(auth.buffer.getCharacter(4, 1)).equals(' ');
        auth.resize(10, 5);

        // 1-col terminal safely replaces wide grapheme with space.
        final narrow = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 1,
          initialRows: 2,
        );
        addTearDown(narrow.dispose);
        narrow.writeOutput(utf8.encode('🚀'));
        check(narrow.buffer.getCharacter(0, 0)).equals(' ');

        // 2. BCE on CSI K (0, 1, 2), CSI J (0, 1), and CSI X (ECH).
        final greenBg = const Color.ansi(2).argb;
        auth.writeOutput(utf8.encode('\x1b[42m\x1b[1;5H\x1b[1K'));
        check(auth.buffer.getBackground(0, 0)).equals(greenBg);
        check(auth.buffer.getBackground(4, 0)).equals(greenBg);
        auth.writeOutput(utf8.encode('\x1b[2;1H\x1b[2K\x1b[3;2H\x1b[3X'));
        check(auth.buffer.getBackground(9, 1)).equals(greenBg);
        check(auth.buffer.getBackground(3, 2)).equals(greenBg);
        auth.writeOutput(
          utf8.encode('\x1b[0m\x1b[2;2H\x1b[1J\x1b[4;2H\x1b[0J'),
        );
        check(auth.buffer.getBackground(0, 0)).equals(0);
        check(auth.buffer.getBackground(5, 4)).equals(0);

        // 3. ICH (@), DCH (P), DECSTBM (r), IL (L), DL (M), SU (S), SD (T), RI (ESC M), IND/NEL, DECSC/DECRC.
        auth.writeOutput(utf8.encode('\x1b[1;1HABCDEF\x1b[1;3H\x1b[2@12'));
        check(auth.buffer.getCharacter(2, 0)).equals('1');
        check(auth.buffer.getCharacter(3, 0)).equals('2');
        check(auth.buffer.getCharacter(4, 0)).equals('C');
        auth.writeOutput(utf8.encode('\x1b[1;3H\x1b[2P'));
        check(auth.buffer.getCharacter(2, 0)).equals('C');

        auth.writeOutput(
          utf8.encode(
            '\x1b[2;4r\x1b[2;1HR2\x1b[3;1HR3\x1b[4;1HR4'
            '\x1b[2;1H\x1bM\x1b[2;1H\x1b[L\x1b[M\x1b[S\x1b[T'
            '\x1b7\x1bD\x1bE\x1b8\x1b[1;1r',
          ),
        );
        check(auth.cursor.y).isGreaterOrEqual(0);

        // 4. Alternate screen (?1049h / ?1049l) preserves primary screen and cursor.
        auth.writeOutput(utf8.encode('\x1bcPRIMARY\x1b[?1049hALT_VIEW'));
        check(auth.buffer.getCharacter(0, 0)).equals('A');
        auth.writeOutput(utf8.encode('\x1b[?1049l'));
        check(auth.buffer.getCharacter(0, 0)).equals('P');
        check(auth.cursor.x).equals(7);

        // 5. Extended SGR modifiers (2..9, 22..29), bright/cube/grayscale colors, C0 controls, CNL/CPL/VPA/SCOSC.
        auth.writeOutput(
          utf8.encode(
            '\x1b[2;3;4;7;8;9;91;104mM\x1b[22;23;24;27;28;29;38;5;240;48;2;10;20;30mN'
            '\t\b\x1b[1E\x1b[1F\x1b[3d\x1b[s\x1b[2B\x1b[2D\x1b[2C\x1b[1A\x1b[u'
            '\x1b[?7lZZZZZZZZZZZZ\x1b[?7h\x1b]0;title\x07',
          ),
        );
        check(auth.cursor.y).equals(2);
      },
    );

    test(
      'tracks DECSET 2004 bracketedPaste mode and emits ClipboardFrame on OSC 52 writes and blocked reads',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 20,
          initialRows: 4,
        );
        addTearDown(auth.dispose);
        final clipboardFrames = <ClipboardFrame>[];
        auth.onClipboardFrame = clipboardFrames.add;

        auth.takeSnapshot();
        auth.writeOutput(utf8.encode('\x1b[?2004h'));
        final deltaMsg = auth.takeNextFrame() as BufferDeltaFrame;
        check(deltaMsg.delta.modes.bracketedPaste).isTrue();

        final encoded = base64.encode(utf8.encode('copied from nvim'));
        auth.writeOutput(utf8.encode('\x1b]52;c;$encoded\x07\x1b]52;c;?\x07'));
        check(clipboardFrames).length.equals(2);
        check(clipboardFrames[0].text).equals('copied from nvim');
        check(clipboardFrames[0].readBlocked).isFalse();
        check(clipboardFrames[1].readBlocked).isTrue();
      },
    );

    test(
      'ignores empty OSC 52 writes and non-clipboard targets while forwarding c, p, pc, and empty target',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 20,
          initialRows: 4,
        );
        addTearDown(auth.dispose);
        final clipboardFrames = <ClipboardFrame>[];
        auth.onClipboardFrame = clipboardFrames.add;

        String b64(String value) => base64.encode(utf8.encode(value));

        // Empty reset and cut-buffer / secondary targets ('0', 's') must be ignored.
        auth.writeOutput(
          utf8.encode(
            '\x1b]52;c;\x07'
            '\x1b]52;;\x07'
            '\x1b]52;0;${b64('cut0')}\x07'
            '\x1b]52;s;${b64('secondary')}\x07',
          ),
        );
        check(clipboardFrames).isEmpty();

        // Targets 'c', 'p', 'pc', and '' (normalized to 'c') must emit ClipboardFrame.
        auth.writeOutput(
          utf8.encode(
            '\x1b]52;c;${b64('clip-c')}\x07'
            '\x1b]52;p;${b64('clip-p')}\x07'
            '\x1b]52;pc;${b64('clip-pc')}\x07'
            '\x1b]52;;${b64('clip-default')}\x07',
          ),
        );
        check([
          for (final f in clipboardFrames) f.text,
        ]).deepEquals(['clip-c', 'clip-p', 'clip-pc', 'clip-default']);
      },
    );

    test(
      'tracks primary scrollback window, clearSeq deltas, modes, and sliceScrollback clamping',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 10,
          initialRows: 3,
          maxScrollbackLines: 4,
        );
        addTearDown(auth.dispose);
        auth.takeSnapshot();

        // Empty scrollback slice clamps to 0 with empty rows.
        final emptyChunk = auth.sliceScrollback(
          const RequestScrollbackFrame(
            sessionId: sessionId,
            requestId: 9,
            clearSeq: 0,
            startLine: 0,
            count: 10,
          ),
        );
        check(emptyChunk.requestId).equals(9);
        check(emptyChunk.clearSeq).equals(0);
        check(emptyChunk.startLine).equals(0);
        check(emptyChunk.rows).isEmpty();

        // Emit 7 lines on a 3-row terminal -> 4 evicted, 4 retained (lines 0..3? Wait: 7 lines = L0..L6; L0..L3 scrolled off).
        for (var i = 0; i < 6; i++) {
          auth.writeOutput(utf8.encode('L$i\r\n'));
        }
        final deltaMsg = auth.takeNextFrame() as BufferDeltaFrame;
        check(deltaMsg.delta.scrollback).equals(
          const ScrollbackWindow(clearSeq: 0, oldestLine: 0, totalLines: 4),
        );

        // Scroll 2 more lines -> ring evicts L0, L1; oldestLine = 2, totalLines = 6.
        auth.writeOutput(utf8.encode('L6\r\nL7\r\n'));
        final delta2 = auth.takeNextFrame() as BufferDeltaFrame;
        check(delta2.delta.scrollback).equals(
          const ScrollbackWindow(clearSeq: 0, oldestLine: 2, totalLines: 6),
        );

        // Request starting before oldestLine (startLine: 0) clamps to oldestLine (2).
        final chunk = auth.sliceScrollback(
          const RequestScrollbackFrame(
            sessionId: sessionId,
            requestId: 42,
            clearSeq: 0,
            startLine: 0,
            count: 2,
          ),
        );
        check(chunk.requestId).equals(42);
        check(chunk.startLine).equals(2);
        check(chunk.rows.length).equals(2);
        check(chunk.rows[0].characters).deepEquals(['L', '2']);
        check(chunk.rows[1].characters).deepEquals(['L', '3']);

        // Clear visible screen + cursor first so subsequent CSI 3 J changes ONLY scrollback clearSeq.
        auth.writeOutput(utf8.encode('\x1b[2J\x1b[H'));
        auth.takeNextFrame();

        auth.writeOutput(utf8.encode('\x1b[3J'));
        final clearDelta = auth.takeNextFrame() as BufferDeltaFrame;
        check(clearDelta.delta.runs).isEmpty();
        check(clearDelta.delta.scrollback).equals(
          const ScrollbackWindow(clearSeq: 1, oldestLine: 0, totalLines: 0),
        );

        // Toggle altScreen, appCursorKeys, and disable alternateScroll.
        auth.writeOutput(utf8.encode('\x1b[?1049h\x1b[?1h\x1b[?1007l'));
        final modeDelta = auth.takeNextFrame() as BufferDeltaFrame;
        check(modeDelta.delta.modes.altScreen).isTrue();
        check(modeDelta.delta.modes.appCursorKeys).isTrue();
        check(modeDelta.delta.modes.alternateScroll).isFalse();
      },
    );

    test(
      'preserves 120-col scrollback rows across 120->80 width shrink, rejects stale clearSeq, and clamps >400-col rows',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 120,
          initialRows: 3,
          maxScrollbackLines: 32,
        );
        addTearDown(auth.dispose);
        auth.takeSnapshot();

        final wideLine = List<String>.generate(
          120,
          (i) => String.fromCharCode(0x41 + (i % 26)),
        ).join();
        // Scroll the 120-char line (row 0) and a blank line (row 1) into scrollback.
        auth.writeOutput(
          utf8.encode('$wideLine\r\n\r\nlive0\r\nlive1\r\nlive2'),
        );
        auth.takeNextFrame();

        // Shrink terminal width from 120 -> 80.
        check(auth.resize(80, 3)).isTrue();
        final postShrinkSnap =
            (auth.takeNextFrame() as BufferSnapshotFrame).snapshot;
        check(postShrinkSnap.cols).equals(80);
        check(postShrinkSnap.scrollback.totalLines).equals(2);

        final chunk = auth.sliceScrollback(
          const RequestScrollbackFrame(
            sessionId: sessionId,
            requestId: 77,
            clearSeq: 0,
            startLine: 0,
            count: 4,
          ),
        );
        final roundTripped =
            BufferFrameCodec.decode(BufferFrameCodec.encode(chunk))
                as ScrollbackChunkFrame;
        check(roundTripped.requestId).equals(77);
        check(roundTripped.clearSeq).equals(0);
        check(roundTripped.startLine).equals(0);
        check(roundTripped.rows.length).equals(2);
        check(roundTripped.rows[0].characters.join()).equals(wideLine);
        check(roundTripped.rows[0].characters.length).equals(120);
        check(roundTripped.rows[1].characters).isEmpty();

        // Stale request.clearSeq immediately returns empty rows with current clearSeq & totalLines.
        final staleReply = auth.sliceScrollback(
          const RequestScrollbackFrame(
            sessionId: sessionId,
            requestId: 78,
            clearSeq: 99,
            startLine: 0,
            count: 4,
          ),
        );
        check(staleReply.requestId).equals(78);
        check(staleReply.clearSeq).equals(0);
        check(staleReply.startLine).equals(2);
        check(staleReply.rows).isEmpty();

        // >400-col scrollback row (including a wide emoji straddling col 399..400)
        // is clamped cleanly to 400 cells and round-trips through BufferFrameCodec.
        final ultraWide = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 410,
          initialRows: 2,
          maxScrollbackLines: 8,
        );
        addTearDown(ultraWide.dispose);
        final prefix399 = 'X' * 399;
        ultraWide.writeOutput(utf8.encode('$prefix399🚀TAIL\r\nnext\r\nlive'));
        final clampedChunk = ultraWide.sliceScrollback(
          const RequestScrollbackFrame(
            sessionId: sessionId,
            requestId: 79,
            clearSeq: 0,
            startLine: 0,
            count: 2,
          ),
        );
        final decodedClamped =
            BufferFrameCodec.decode(BufferFrameCodec.encode(clampedChunk))
                as ScrollbackChunkFrame;
        check(decodedClamped.rows.first.characters.length).equals(400);
        check(decodedClamped.rows.first.attributes.length).equals(1200);
        // Split wide emoji at col 399..400 is healed to ' ' at col 399.
        check(decodedClamped.rows.first.characters[398]).equals('X');
        check(decodedClamped.rows.first.characters[399]).equals(' ');
      },
    );

    test(
      'populates wrappedRows on snapshots and deltas and emits delta when CSI K clears wrap flag alone',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 10,
          initialRows: 4,
        );
        addTearDown(auth.dispose);

        final initial = auth.takeSnapshot();
        for (var r = 0; r < 4; r++) {
          check(initial.isRowWrapped(r)).isFalse();
        }

        // Soft-wrap 12 visible chars across row 0 -> row 1 (row 1 began via auto-wrap).
        auth.writeOutput(utf8.encode('0123456789AB'));
        final wrapDelta = (auth.takeNextFrame() as BufferDeltaFrame).delta;
        check(wrapDelta.isRowWrapped(0)).isFalse();
        check(wrapDelta.isRowWrapped(1)).isTrue();
        check(wrapDelta.isRowWrapped(2)).isFalse();

        // Solicited snapshotCurrent() also preserves wrappedRows.
        final solicited = auth.snapshotCurrent();
        check(solicited.isRowWrapped(0)).isFalse();
        check(solicited.isRowWrapped(1)).isTrue();

        // CSI K on row 0 clears both trailing cells and row 1's continuation wrap flag.
        auth.writeOutput(utf8.encode('\x1b[1;5H\x1b[K'));
        final clearWrapDelta = (auth.takeNextFrame() as BufferDeltaFrame).delta;
        check(clearWrapDelta.isRowWrapped(1)).isFalse();

        // Now test wrap-only mutation: reset, soft-wrap 11 spaces so all cells stay ' '
        // with default attributes while row 1 gets marked wrapped, return cursor to (0, 0),
        // takeSnapshot(), then issue CSI K so ONLY wrappedRows changes (runs.isEmpty).
        auth.writeOutput(utf8.encode('\x1bc           \x1b[1;1H'));
        final spaceWrappedSnap = auth.takeSnapshot();
        check(spaceWrappedSnap.isRowWrapped(1)).isTrue();
        check(spaceWrappedSnap.cursor).equals(CursorState.origin);

        auth.writeOutput(utf8.encode('\x1b[K'));
        final wrapOnlyMsg = auth.takeNextFrame();
        check(wrapOnlyMsg).isA<BufferDeltaFrame>();
        final wrapOnlyDelta = (wrapOnlyMsg as BufferDeltaFrame).delta;
        check(wrapOnlyDelta.runs).isEmpty();
        check(wrapOnlyDelta.cursor).equals(CursorState.origin);
        check(wrapOnlyDelta.isRowWrapped(1)).isFalse();
      },
    );

    test(
      'preserves truecolor gradient across SGR 58 underline colors and colon subparameters',
      () {
        const banner = "Love Jetski CLI? We're hiring SWEs!";
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 40,
          initialRows: 2,
        );
        addTearDown(auth.dispose);

        final initialSnap = auth.takeSnapshot();
        final clientBuffer = initialSnap.toBuffer();

        final payload = StringBuffer();
        final expectedFg = <int>[];
        for (var i = 0; i < banner.length; i++) {
          final r = (66 + (242 - 66) * i / (banner.length - 1)).round();
          final g = (133 + (82 - 133) * i / (banner.length - 1)).round();
          final b = (244 + (90 - 244) * i / (banner.length - 1)).round();
          expectedFg.add(Color(r, g, b).argb);
          payload.write('\x1b[4;38;2;$r;$g;$b;58;2;$r;$g;${b}m${banner[i]}');
        }
        payload.write('\x1b[0m');
        auth.writeOutput(utf8.encode('$payload'));

        final wire = BufferFrameCodec.encode(auth.takeNextFrame()!);
        final decoded = BufferFrameCodec.decode(wire) as BufferDeltaFrame;
        check(
          BufferFrameCodec.applyDelta(
            buffer: clientBuffer,
            currentSeq: initialSnap.seq,
            delta: decoded.delta,
          ),
        ).isTrue();

        for (var i = 0; i < banner.length; i++) {
          check(clientBuffer.getForeground(i, 0)).equals(expectedFg[i]);
          check(clientBuffer.getUnderlineColor(i, 0)).equals(expectedFg[i]);
          check(clientBuffer.getBackground(i, 0)).equals(0);
        }
        for (var i = 0; i < banner.length; i++) {
          check(
            clientBuffer.getModifiers(i, 0),
          ).equals(Modifier.underlineSingle);
        }
      },
    );

    test(
      'preserves prompt-box alignment across CBT (CSI Z), CHT (CSI I), and REP (CSI b) selection diffs',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 191,
          initialRows: 3,
        );
        addTearDown(auth.dispose);

        const promptLine =
            '> /tmp/termui_cast_uploads_AMSNOH/cast-1793982141855523/assign-rfc-number.yml ';
        final border = '─' * 191;

        auth.writeOutput(
          utf8.encode(
            '\x1b[1;1H$border'
            '\x1b[2;1H$promptLine'
            '\x1b[3;1H$border'
            '\x1b[1;73H\x1b[48;2;138;180;248m${'─' * 119}\x1b[0m'
            '\x1b[2;79H',
          ),
        );
        final snap = auth.takeSnapshot();
        final clientBuffer = snap.toBuffer();

        // Apply ultraviolet selection diff using RI + CBT (\x1bM\x1b[Z), \r\n, and CBT (\x1b[Z).
        auth.writeOutput(
          utf8.encode(
            '\x1bM\x1b[Z${'─' * 119}'
            '\r\n$promptLine'
            '\x1b[Z\x1b[48;2;138;180;248mr.ym\x1b[0ml\b\b\b\b\b',
          ),
        );
        final wire = BufferFrameCodec.encode(auth.takeNextFrame()!);
        final decoded = BufferFrameCodec.decode(wire) as BufferDeltaFrame;
        check(
          BufferFrameCodec.applyDelta(
            buffer: clientBuffer,
            currentSeq: snap.seq,
            delta: decoded.delta,
          ),
        ).isTrue();

        for (var x = 72; x < 78; x++) {
          check(clientBuffer.getCharacter(x, 0)).equals('─');
          check(clientBuffer.getBackground(x, 0)).equals(0);
        }
        check(
          [for (var x = 0; x < 5; x++) clientBuffer.getCharacter(x, 1)].join(),
        ).equals('> /tm');
        check(
          [
            for (var x = 72; x < 77; x++) clientBuffer.getCharacter(x, 1),
          ].join(),
        ).equals('r.yml');
        for (var x = 78; x <= 82; x++) {
          check(clientBuffer.getCharacter(x, 1)).equals(' ');
        }
        check(decoded.delta.cursor.x).equals(72);
        check(decoded.delta.cursor.y).equals(1);
        check(
          [for (var x = 0; x < 10; x++) clientBuffer.getCharacter(x, 2)].join(),
        ).equals('─' * 10);
      },
    );

    test(
      'forwards onTerminalReply for CPR and DECRQM queries and exposes synchronizedOutput (?2026)',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 40,
          initialRows: 10,
        );
        addTearDown(auth.dispose);
        final replies = <String>[];
        auth.onTerminalReply = replies.add;

        check(auth.synchronizedOutput).isFalse();
        auth.writeOutput(
          utf8.encode('\x1b[4;7H\x1b[6n\x1b[?2026\$p\x1b[?2026h\x1b[?2026\$p'),
        );
        check(auth.synchronizedOutput).isTrue();
        check(
          replies,
        ).deepEquals(['\x1b[4;7R', '\x1b[?2026;2\$y', '\x1b[?2026;1\$y']);

        auth.writeOutput(utf8.encode('\x1b[?2026l'));
        check(auth.synchronizedOutput).isFalse();

        auth.writeOutput(utf8.encode('\x1b[?2026h'));
        check(auth.synchronizedOutput).isTrue();
        auth.resetSynchronizedOutput();
        check(auth.synchronizedOutput).isFalse();
      },
    );

    test(
      'tracks DECSCUSR cursor shape (CSI Ps SP q) and DECSET 1004 focusReporting mode across deltas and resets',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: sessionId,
          initialCols: 20,
          initialRows: 4,
        );
        addTearDown(auth.dispose);

        final initial = auth.takeSnapshot();
        check(initial.cursor.shape).equals(CursorShape.defaultShape);
        check(initial.modes.focusReporting).isFalse();

        final shapeCases = <(String, CursorShape)>[
          ('\x1b[1 q', CursorShape.blinkingBlock),
          ('\x1b[2 q', CursorShape.steadyBlock),
          ('\x1b[3 q', CursorShape.blinkingUnderline),
          ('\x1b[4 q', CursorShape.steadyUnderline),
          ('\x1b[5 q', CursorShape.blinkingBar),
          ('\x1b[6 q', CursorShape.steadyBar),
          ('\x1b[0 q', CursorShape.defaultShape),
        ];

        for (final (seq, expectedShape) in shapeCases) {
          auth.writeOutput(utf8.encode(seq));
          final frame = auth.takeNextFrame();
          check(frame).isA<BufferDeltaFrame>();
          final delta = (frame! as BufferDeltaFrame).delta;
          check(delta.cursor.shape).equals(expectedShape);
        }

        // Enable DECSET 1004 focus reporting + steady bar cursor.
        auth.writeOutput(utf8.encode('\x1b[?1004h\x1b[6 q'));
        final enabledDelta = (auth.takeNextFrame()! as BufferDeltaFrame).delta;
        check(enabledDelta.modes.focusReporting).isTrue();
        check(enabledDelta.cursor.shape).equals(CursorShape.steadyBar);

        // Disable DECSET 1004 focus reporting.
        auth.writeOutput(utf8.encode('\x1b[?1004l'));
        final disabledDelta = (auth.takeNextFrame()! as BufferDeltaFrame).delta;
        check(disabledDelta.modes.focusReporting).isFalse();
        check(disabledDelta.cursor.shape).equals(CursorShape.steadyBar);
      },
    );

    _defineV5ProtocolAndKittyTests(sessionId);
  });

  _defineAuthoritativeTracerTests();
}

Uint8List _encodeTestRgbaPng(int width, int height, Uint8List rgba) {
  final table = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[i] = c;
  }
  int crc32(List<int> typeBytes, Uint8List data) {
    var crc = 0xFFFFFFFF;
    for (final b in typeBytes) {
      crc = table[(crc ^ b) & 0xFF] ^ (crc >>> 8);
    }
    for (final b in data) {
      crc = table[(crc ^ b) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  final stride = width * 4;
  final scanlines = Uint8List((stride + 1) * height);
  for (var y = 0; y < height; y++) {
    scanlines.setRange(
      y * (stride + 1) + 1,
      (y + 1) * (stride + 1),
      rgba,
      y * stride,
    );
  }
  final len = scanlines.length;
  final nlen = (~len) & 0xFFFF;
  var s1 = 1;
  var s2 = 0;
  for (final b in scanlines) {
    s1 = (s1 + b) % 65521;
    s2 = (s2 + s1) % 65521;
  }
  final adler = ((s2 << 16) | s1) & 0xFFFFFFFF;
  final idat = BytesBuilder(copy: false)
    ..add([0x78, 0x01, 0x01, len & 0xFF, (len >>> 8) & 0xFF])
    ..add([nlen & 0xFF, (nlen >>> 8) & 0xFF])
    ..add(scanlines)
    ..add([
      (adler >>> 24) & 0xFF,
      (adler >>> 16) & 0xFF,
      (adler >>> 8) & 0xFF,
      adler & 0xFF,
    ]);
  final ihdr = Uint8List(13);
  ByteData.sublistView(ihdr)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 6);

  final out = BytesBuilder(copy: false)
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  for (final (type, chunkData) in [
    ('IHDR', ihdr),
    ('IDAT', idat.takeBytes()),
    ('IEND', Uint8List(0)),
  ]) {
    final typeBytes = ascii.encode(type);
    final header = ByteData(4)..setUint32(0, chunkData.length);
    final footer = ByteData(4)..setUint32(0, crc32(typeBytes, chunkData));
    out
      ..add(header.buffer.asUint8List())
      ..add(typeBytes)
      ..add(chunkData)
      ..add(footer.buffer.asUint8List());
  }
  return out.takeBytes();
}

void _defineV5ProtocolAndKittyTests(SessionId sessionId) {
  test(
    'diffs OSC 8 URIs, SGR 4:3 + SGR 58 underlines, KTTY modes, and >400-col scrollback aux channels',
    () {
      final auth = AuthoritativeTerminal(
        sessionId: sessionId,
        initialCols: 24,
        initialRows: 4,
      );
      addTearDown(auth.dispose);

      final clientBuffer = auth.takeSnapshot().toBuffer();
      var seq = auth.seq;

      // Enable SGR-Pixels mouse (?1016h) and Kitty keyboard flags (CSI > 3 u),
      // and write an OSC 8 hyperlink with SGR 4:3 curly underline + SGR 58 color.
      auth.writeOutput(
        utf8.encode(
          '\x1b[?1000;1016h\x1b[>3u'
          '\x1b]8;;https://dart.dev\x1b\\'
          '\x1b[4:3;58:2::10:200:90mDart\x1b[0m'
          '\x1b]8;;\x1b\\',
        ),
      );
      final delta1 =
          (BufferFrameCodec.decode(
                    BufferFrameCodec.encode(auth.takeNextFrame()!),
                  )
                  as BufferDeltaFrame)
              .delta;
      check(delta1.modes.sgrPixelsMouse).isTrue();
      check(delta1.modes.kittyKeyboardFlags).equals(3);
      check(
        BufferFrameCodec.applyDelta(
          buffer: clientBuffer,
          currentSeq: seq,
          delta: delta1,
        ),
      ).isTrue();
      seq = delta1.seq;

      final expectedUl = const Color(10, 200, 90).argb;
      for (var x = 0; x < 4; x++) {
        check(clientBuffer.getUri(x, 0)).equals('https://dart.dev');
        check(clientBuffer.getUnderlineColor(x, 0)).equals(expectedUl);
        check(
          clientBuffer.getModifiers(x, 0) & Modifier.underlineStyleMask,
        ).equals(Modifier.underlineCurly & Modifier.underlineStyleMask);
      }

      // Overwriting the same text 'Dart' with a DIFFERENT OSC 8 URI and no SGR 58
      // emits a CellRun even though characters match.
      auth.writeOutput(
        utf8.encode(
          '\x1b[1;1H\x1b]8;;https://flutter.dev\x1b\\Dart\x1b]8;;\x1b\\',
        ),
      );
      final delta2 = (auth.takeNextFrame()! as BufferDeltaFrame).delta;
      check(delta2.runs).isNotEmpty();
      check(
        BufferFrameCodec.applyDelta(
          buffer: clientBuffer,
          currentSeq: seq,
          delta: delta2,
        ),
      ).isTrue();
      seq = delta2.seq;
      check(clientBuffer.getUri(0, 0)).equals('https://flutter.dev');
      check(clientBuffer.getUnderlineColor(0, 0)).equals(0);

      // Erasing with CHA + EL (\x1b[1G\x1b[K) clears stale URI metadata on the client.
      auth.writeOutput(utf8.encode('\x1b[1G\x1b[K\x1b[<u\x1b[?1016l'));
      final delta3 = (auth.takeNextFrame()! as BufferDeltaFrame).delta;
      check(delta3.modes.kittyKeyboardFlags).equals(0);
      check(delta3.modes.sgrPixelsMouse).isFalse();
      check(
        BufferFrameCodec.applyDelta(
          buffer: clientBuffer,
          currentSeq: seq,
          delta: delta3,
        ),
      ).isTrue();
      check(clientBuffer.getUri(0, 0)).isNull();

      // >400-col scrollback row clamps OSC 8 URI runs and SGR 58 underline colors cleanly.
      final ultraWide = AuthoritativeTerminal(
        sessionId: sessionId,
        initialCols: 410,
        initialRows: 2,
        maxScrollbackLines: 8,
      );
      addTearDown(ultraWide.dispose);
      ultraWide.writeOutput(
        utf8.encode(
          '\x1b]8;;https://dart.dev/wide\x1b\\'
          '\x1b[4;58;2;200;100;50m${'W' * 399}🚀TAIL\x1b[0m'
          '\x1b]8;;\x1b\\\r\nnext\r\nlive',
        ),
      );
      final chunk = ultraWide.sliceScrollback(
        RequestScrollbackFrame(
          sessionId: sessionId,
          requestId: 101,
          clearSeq: 0,
          startLine: 0,
          count: 2,
        ),
      );
      final decodedChunk =
          BufferFrameCodec.decode(BufferFrameCodec.encode(chunk))
              as ScrollbackChunkFrame;
      final firstRow = decodedChunk.rows.first;
      check(firstRow.characters.length).equals(400);
      check(firstRow.uriRuns).isNotNull();
      check(
        firstRow.uriRuns!.single,
      ).equals((start: 0, length: 399, uri: 'https://dart.dev/wide'));
      check(firstRow.underlineColors).isNotNull();
      check(firstRow.underlineColors!.containsKey(398)).isTrue();
      check(firstRow.underlineColors!.containsKey(399)).isFalse();
    },
  );

  test(
    'syncs APC G Kitty images across deltas, snapshotCurrent(), >4 MiB batch deferral, and oversized skip',
    () {
      final logs = <String>[];
      final auth = AuthoritativeTerminal(
        sessionId: sessionId,
        initialCols: 20,
        initialRows: 4,
        onLog: logs.add,
      );
      addTearDown(auth.dispose);

      auth.takeSnapshot();

      final rgba2x2 = Uint8List.fromList(List<int>.filled(16, 0xCC));
      final png2x2 = _encodeTestRgbaPng(2, 2, rgba2x2);
      auth.writeOutput(
        utf8.encode(
          '\x1b_Gi=10,s=2,v=2,a=t,t=d,f=32,q=2;${base64Encode(rgba2x2)}\x1b\\'
          '\x1b_Gi=11,a=t,t=d,f=100,q=2;${base64Encode(png2x2)}\x1b\\',
        ),
      );

      final upsertWire = BufferFrameCodec.encode(auth.takeNextFrame()!);
      final upsertDelta =
          (BufferFrameCodec.decode(upsertWire) as BufferDeltaFrame).delta;
      check(upsertDelta.kittyUpserts).isNotNull();
      check([
        for (final p in upsertDelta.kittyUpserts!) p.imageId,
      ]).deepEquals([10, 11]);
      check(auth.isDirty).isFalse();

      // Late-joining subscriber calling snapshotCurrent() receives active Kitty images without bumping seq.
      final seqBefore = auth.seq;
      final lateSnapWire = BufferFrameCodec.encode(
        BufferSnapshotFrame(snapshot: auth.snapshotCurrent()),
      );
      final lateSnap =
          (BufferFrameCodec.decode(lateSnapWire) as BufferSnapshotFrame)
              .snapshot;
      check(lateSnap.seq).equals(seqBefore);
      check(auth.isDirty).isFalse();
      check(lateSnap.kittyImages).isNotNull();
      check([
        for (final p in lateSnap.kittyImages!) p.imageId,
      ]).deepEquals([10, 11]);

      // Delete image 10 -> emits kittyRemovals: [10].
      auth.writeOutput(utf8.encode('\x1b_Ga=d,d=I,i=10,q=2\x1b\\'));
      final removeDelta = (auth.takeNextFrame()! as BufferDeltaFrame).delta;
      check(removeDelta.kittyRemovals).isNotNull();
      check(removeDelta.kittyRemovals!).deepEquals([10]);

      // Delete all images (d=A) -> emits clearKittyImages: true.
      auth.writeOutput(utf8.encode('\x1b_Ga=d,d=A,q=2\x1b\\'));
      final clearDelta = (auth.takeNextFrame()! as BufferDeltaFrame).delta;
      check(clearDelta.clearKittyImages).isTrue();

      // Multi-image batch exceeding 4 MiB uncompressed tail defers second texture to next delta.
      final bytes2p5MiB = Uint8List(800 * 800 * 4); // 2,560,000 bytes each
      final b64ZlibBig = base64Encode(zlib.encode(bytes2p5MiB));
      auth.writeOutput(
        utf8.encode(
          '\x1b_Gi=21,s=800,v=800,a=t,t=d,f=32,o=z,q=2;$b64ZlibBig\x1b\\'
          '\x1b_Gi=22,s=800,v=800,a=t,t=d,f=32,o=z,q=2;$b64ZlibBig\x1b\\',
        ),
      );
      final batch1Msg = auth.takeNextFrame()!;
      check(
        BufferFrameCodec.encode(batch1Msg).length,
      ).isLessOrEqual(BufferFrameCodec.maxFrameBytes);
      final batch1 = (batch1Msg as BufferDeltaFrame).delta;
      check([for (final p in batch1.kittyUpserts!) p.imageId]).deepEquals([21]);
      check(auth.isDirty).isTrue();

      final batch2Msg = auth.takeNextFrame()!;
      check(
        BufferFrameCodec.encode(batch2Msg).length,
      ).isLessOrEqual(BufferFrameCodec.maxFrameBytes);
      final batch2 = (batch2Msg as BufferDeltaFrame).delta;
      check([for (final p in batch2.kittyUpserts!) p.imageId]).deepEquals([22]);
      check(auth.isDirty).isFalse();

      // Calling snapshotCurrent() when clean while >4 MiB of active textures exist
      // marks omitted textures deferred so the next takeNextFrame() delivers id=22!
      final lateJoinSnap = auth.snapshotCurrent();
      check([
        for (final p in lateJoinSnap.kittyImages!) p.imageId,
      ]).deepEquals([21]);
      check(auth.isDirty).isTrue();
      final lateJoinFollowUp =
          (auth.takeNextFrame()! as BufferDeltaFrame).delta;
      check([
        for (final p in lateJoinFollowUp.kittyUpserts!) p.imageId,
      ]).deepEquals([22]);
      check(auth.isDirty).isFalse();

      // ABA regression: deleting i=21 (version 0) via a=d and re-uploading new pixels
      // at i=21 (also version 0) in a single coalesce window emits an upsert!
      final pxCyan = base64Encode(Uint8List.fromList([0, 255, 255, 255]));
      auth.writeOutput(
        utf8.encode(
          '\x1b_Ga=d,d=I,i=21,q=2\x1b\\'
          '\x1b_Gi=21,s=1,v=1,a=t,t=d,f=32,q=2;$pxCyan\x1b\\',
        ),
      );
      final abaDelta = (auth.takeNextFrame()! as BufferDeltaFrame).delta;
      check(abaDelta.kittyUpserts).isNotNull().length.equals(1);
      check(abaDelta.kittyUpserts!.single.imageId).equals(21);
      check(abaDelta.kittyUpserts!.single.bytes).deepEquals([0, 255, 255, 255]);

      // Large valid texture exceeding 4 MiB (1025x1024 RGBA) stages via KittyImageChunkFrame
      // instead of skipping, supports snapshotCurrent() replay without advancing seq, and cancels on a=d!
      final largeRgba = Uint8List(1025 * 1024 * 4); // 4,198,400 bytes
      for (var i = 0; i < largeRgba.length; i += 4) {
        largeRgba[i] = 0x42;
      }
      final b64ZlibLarge = base64Encode(zlib.encode(largeRgba));
      auth.writeOutput(
        utf8.encode(
          '\x1b_Gi=99,s=1025,v=1024,a=t,t=d,f=32,o=z,q=2;$b64ZlibLarge\x1b\\',
        ),
      );
      check(auth.takeNextFrame()).isNull();
      check(auth.isDirty).isFalse();
      check(auth.hasPendingKittyChunks).isTrue();
      check(
        logs.any((line) => line.contains('Skipping Kitty image id=99')),
      ).isFalse();

      final chunkFrames = <KittyImageChunkFrame>[];
      var callIdx = 0;
      while (auth.hasPendingKittyChunks) {
        final limit = callIdx.isEven ? 4096 : 8192;
        chunkFrames.add(auth.takeNextKittyChunkFrame(maxChunkBytes: limit)!);
        callIdx++;
      }
      check(chunkFrames).isNotEmpty();
      check(chunkFrames.first.imageId).equals(99);
      check(chunkFrames.first.encoding).equals(KittyChunkEncoding.deflateRaw);
      final expectedCount = chunkFrames.first.chunkCount;
      check(chunkFrames.length).equals(expectedCount);
      final assembled = BytesBuilder(copy: false);
      for (var i = 0; i < chunkFrames.length; i++) {
        check(chunkFrames[i].chunkIndex).equals(i);
        check(chunkFrames[i].chunkCount).equals(expectedCount);
        assembled.add(chunkFrames[i].data);
      }
      check(
        BufferFrameCodec.inflateKittyBytes(
          assembled.takeBytes(),
          expectedBytes: chunkFrames.first.totalDecodedBytes,
        ),
      ).deepEquals(largeRgba);

      // ABA delete + re-upload of >4 MiB image with same dims/version=0 in one coalesce window
      // emits id=99 in kittyRemovals AND re-stages chunks for the replacement payload.
      final largeRgbaB = Uint8List.fromList(largeRgba)..[0] = 0x99;
      final b64ZlibLargeB = base64Encode(zlib.encode(largeRgbaB));
      auth.writeOutput(
        utf8.encode(
          '\x1b_Ga=d,d=I,i=99,q=2\x1b\\'
          '\x1b_Gi=99,s=1025,v=1024,a=t,t=d,f=32,o=z,q=2;$b64ZlibLargeB\x1b\\',
        ),
      );
      final abaChunkDelta = (auth.takeNextFrame()! as BufferDeltaFrame).delta;
      check(abaChunkDelta.kittyRemovals).isNotNull().deepEquals([99]);
      check(auth.hasPendingKittyChunks).isTrue();
      final replacementWire = BytesBuilder(copy: false);
      while (auth.hasPendingKittyChunks) {
        replacementWire.add(
          auth.takeNextKittyChunkFrame(maxChunkBytes: 4096)!.data,
        );
      }
      check(
        BufferFrameCodec.inflateKittyBytes(
          replacementWire.takeBytes(),
          expectedBytes: largeRgbaB.length,
        ),
      ).deepEquals(largeRgbaB);

      // snapshotCurrent() re-stages large active image from chunk 0 without bumping seq.
      final snapSeqBefore = auth.seq;
      final snapWithLarge = auth.snapshotCurrent();
      check(snapWithLarge.seq).equals(snapSeqBefore);
      check(
        snapWithLarge.kittyImages?.map((p) => p.imageId),
      ).isNotNull().not((it) => it.contains(99));
      check(auth.hasPendingKittyChunks).isTrue();
      final replayedFirst = auth.takeNextKittyChunkFrame()!;
      check(replayedFirst.chunkIndex).equals(0);
      check(replayedFirst.imageId).equals(99);

      // Deleting id=99 via a=d cancels any remaining pending chunks and emits removal.
      auth.writeOutput(utf8.encode('\x1b_Ga=d,d=I,i=99,q=2\x1b\\'));
      final removeLarge = (auth.takeNextFrame()! as BufferDeltaFrame).delta;
      check(removeLarge.kittyRemovals).isNotNull().deepEquals([99]);
      check(auth.hasPendingKittyChunks).isFalse();
      check(auth.takeNextKittyChunkFrame()).isNull();

      // forceKeyframe() clears staged chunk transfers until takeSnapshot() re-stages active textures.
      auth.writeOutput(
        utf8.encode(
          '\x1b_Gi=98,s=1025,v=1024,a=t,t=d,f=32,o=z,q=2;$b64ZlibLarge\x1b\\',
        ),
      );
      auth.takeNextFrame();
      check(auth.hasPendingKittyChunks).isTrue();
      auth.forceKeyframe();
      check(auth.hasPendingKittyChunks).isFalse();
      auth.takeSnapshot();
      check(auth.hasPendingKittyChunks).isTrue();
      auth.writeOutput(utf8.encode('\x1b_Ga=d,d=I,i=98,q=2\x1b\\'));
      auth.takeNextFrame();

      // Truly invalid / >16 MiB textures registered directly log once, skip cleanly, and recover.
      final rawVt = VirtualTerminal(width: 10, height: 4);
      final rawLogs = <String>[];
      final wrapped = AuthoritativeTerminal.wrapping(
        rawVt,
        sessionId: const SessionId('wrap-skip'),
        onLog: rawLogs.add,
      );
      addTearDown(() {
        wrapped.dispose();
        rawVt.dispose();
      });
      wrapped.takeSnapshot();
      rawVt.imageRegistry.registerImage(
        KittyImageData(
          imageId: 99,
          pixelWidth: 4097,
          pixelHeight: 4096,
          rgbaPixels: Uint8List(16),
          gridCols: 1,
          gridRows: 1,
        ),
      );
      rawVt.writeString('x');
      wrapped.takeNextFrame();
      check(rawLogs).any((line) => line.contains('Skipping Kitty image id=99'));
      check(wrapped.hasPendingKittyChunks).isFalse();

      rawVt.imageRegistry.registerImage(
        KittyImageData(
          imageId: 99,
          pixelWidth: 1,
          pixelHeight: 1,
          rgbaPixels: Uint8List.fromList([0, 255, 255, 255]),
          gridCols: 1,
          gridRows: 1,
        ),
      );
      rawVt.writeString('y');
      final recovered99 = (wrapped.takeNextFrame()! as BufferDeltaFrame).delta;
      check(recovered99.kittyUpserts).isNotNull().length.equals(1);
      check(recovered99.kittyUpserts!.single.imageId).equals(99);
    },
  );
}

void _defineAuthoritativeTracerTests() {
  test(
    'AuthoritativeTerminal.takeNextFrame records Tracer begin and end events when enabled',
    () async {
      await Tracer.initialize();
      final auth = AuthoritativeTerminal(
        sessionId: const SessionId('trace-term'),
        initialCols: 20,
        initialRows: 4,
      );
      addTearDown(() {
        Tracer.isEnabled = false;
        auth.dispose();
      });

      auth.takeSnapshot();
      auth.writeOutput(utf8.encode('trace-me'));

      Tracer.isEnabled = true;
      final frame = auth.takeNextFrame();
      Tracer.isEnabled = false;

      check(frame).isA<BufferDeltaFrame>();
      check(
        Tracer.registerString('AuthoritativeTerminal.takeNextFrame'),
      ).isGreaterThan(0);
    },
  );

  test(
    'AuthoritativeTerminal.wrapping preserves external VirtualTerminal lifecycle, onReply, multi-listener hooks, and external resizes',
    () {
      final replies = <String>[];
      final existingTitles = <String>[];
      var existingBells = 0;
      final existingAudio = <TerminalAudioEvent>[];
      final vt = VirtualTerminal(
        width: 20,
        height: 5,
        onReply: replies.add,
        onBell: () => existingBells++,
        onAudioEvent: existingAudio.add,
      )..onTitleChanged = existingTitles.add;
      addTearDown(vt.dispose);

      final wrapped = AuthoritativeTerminal.wrapping(
        vt,
        sessionId: const SessionId('wrapped-vt'),
      );
      final wrappedTitles = <String>[];
      var wrappedBells = 0;
      final wrappedAudio = <TerminalAudioEvent>[];
      wrapped
        ..addTitleListener(wrappedTitles.add)
        ..addBellListener(() => wrappedBells++)
        ..addAudioListener(wrappedAudio.add);

      // Queries still route exclusively through external VirtualTerminal.onReply.
      vt.write(
        utf8.encode(
          '\x1b[c\x07\x1b]2;wrapped-sh\x07\x1b_Aa=tone,w=sine,f=440,d=50;\x1b\\',
        ),
      );
      check(replies).deepEquals(['\x1b[?62;22c']);
      check(existingBells).equals(1);
      check(wrappedBells).equals(1);
      check(existingTitles).deepEquals(['wrapped-sh']);
      check(wrappedTitles).deepEquals(['wrapped-sh']);
      check(existingAudio).length.equals(1);
      check(wrappedAudio).length.equals(1);

      // Initial snapshot captures existing contents; external vt.resize triggers keyframe resync!
      final snap1 = wrapped.takeSnapshot();
      check((snap1.cols, snap1.rows)).equals((20, 5));
      vt.resize(12, 4);
      check(wrapped.needsKeyframe).isTrue();
      final nextFrame = wrapped.takeNextFrame();
      check(nextFrame).isA<BufferSnapshotFrame>();
      final snap2 = (nextFrame! as BufferSnapshotFrame).snapshot;
      check((snap2.cols, snap2.rows)).equals((12, 4));

      // Disposing wrapped restores prior hooks and does NOT dispose external vt or clear onReply.
      wrapped.dispose();
      vt.write(utf8.encode('\x1b[c\x07\x1b]2;after-dispose\x07'));
      check(replies).length.equals(2);
      check(existingBells).equals(2);
      check(existingTitles).deepEquals(['wrapped-sh', 'after-dispose']);
      check(wrappedBells).equals(1);
      check(wrappedTitles).deepEquals(['wrapped-sh']);
    },
  );

  test(
    'standalone AuthoritativeTerminal advertises cast shader capabilities by default, updates via setShaderCapabilities, and wrapping preserves host capabilities',
    () {
      final replies = <String>[];
      final auth = AuthoritativeTerminal(
        sessionId: const SessionId('standalone-caps'),
        initialCols: 40,
        initialRows: 12,
      )..onTerminalReply = replies.add;
      addTearDown(auth.dispose);

      // Default standalone caster responds to a=query with cast capabilities.
      auth.writeOutput(utf8.encode(ShaderApcEncoder.encodeQuery()));
      check(replies).length.equals(1);
      check(replies.single).contains(
        'backend=cast,glsl=1,xform=1,region=1,max_slots=16,max_regions=8',
      );

      // Disabling capabilities (e.g. relay without shaderFrames support) replies disabled.
      auth.setShaderCapabilities(
        AuthoritativeTerminal.disabledShaderCapabilities,
      );
      auth.writeOutput(utf8.encode(ShaderApcEncoder.encodeQuery()));
      check(replies).length.equals(2);
      check(replies.last).contains(
        'backend=disabled,glsl=0,xform=0,region=0,max_slots=0,max_regions=0',
      );

      // AuthoritativeTerminal.wrapping leaves external VirtualTerminal capabilities untouched.
      final hostReplies = <String>[];
      final hostVt = VirtualTerminal(
        width: 40,
        height: 12,
        onReply: hostReplies.add,
        shaderCapabilitiesProvider: () => (
          backend: 'flutter_gpu',
          glsl: true,
          xform: true,
          region: true,
          maxSlots: 16,
          maxRegions: 8,
        ),
      );
      addTearDown(hostVt.dispose);

      final wrapped = AuthoritativeTerminal.wrapping(
        hostVt,
        sessionId: const SessionId('wrapped-caps'),
      );
      addTearDown(wrapped.dispose);

      wrapped.setShaderCapabilities(defaultDisabledShaderCapabilities);
      hostVt.write(utf8.encode(ShaderApcEncoder.encodeQuery()));
      check(hostReplies).length.equals(1);
      check(hostReplies.single).contains('backend=flutter_gpu,glsl=1');
    },
  );

  test(
    'H4a: exiting alt-screen preserves primary shaders/regions in replay and restores them in pending frames',
    () {
      final auth = AuthoritativeTerminal(
        sessionId: const SessionId('h4-alt-screen'),
        initialCols: 40,
        initialRows: 12,
      );
      addTearDown(auth.dispose);

      // Define a primary-screen GLSL shader and region, then drain pending frames.
      auth.writeOutput(
        utf8.encode(
          ShaderApcEncoder.encodeDefine(
            id: 'glow',
            glslSource: 'void mainImage(out vec4 o, in vec2 c) {}',
          ).join(),
        ),
      );
      auth.writeOutput(
        utf8.encode(
          ShaderApcEncoder.encodeRegion(
            ShaderRegion(
              id: 'primary_r',
              shaderId: 'glow',
              sourceRects: const [Rect(1, 2, 10, 3)],
            ),
          ),
        ),
      );
      auth.takePendingShaderFrames();

      // Enter alt-screen, define an alt-screen region, and drain.
      auth.writeOutput(utf8.encode('\x1b[?1049h'));
      auth.writeOutput(
        utf8.encode(
          ShaderApcEncoder.encodeRegion(
            ShaderRegion(
              id: 'alt_r',
              shaderId: 'glow',
              sourceRects: const [Rect(0, 0, 5, 2)],
            ),
          ),
        ),
      );
      auth.takePendingShaderFrames();

      // Exit alt-screen: VirtualTerminal restores primary buffer's shader regions
      // and emits TerminalResetShaderEvent(target: .all, altScreenExit: true).
      auth.writeOutput(utf8.encode('\x1b[?1049l'));

      final pendingAfterExit = auth.takePendingShaderFrames();
      check(
        pendingAfterExit.any((f) => f.payload is CastResetShaderPayload),
      ).isTrue();
      check(
        pendingAfterExit.any(
          (f) =>
              f.payload is CastDefineShaderPayload &&
              (f.payload as CastDefineShaderPayload).id == 'glow',
        ),
      ).isTrue();
      check(
        pendingAfterExit.any(
          (f) =>
              f.payload is CastRegionShaderPayload &&
              (f.payload as CastRegionShaderPayload).id == 'primary_r' &&
              !(f.payload as CastRegionShaderPayload).remove,
        ),
      ).isTrue();

      final replay = auth.buildShaderReplayFrames();
      check(
        replay.any(
          (f) =>
              f.payload is CastDefineShaderPayload &&
              (f.payload as CastDefineShaderPayload).id == 'glow',
        ),
      ).isTrue();
      check(
        replay.any(
          (f) =>
              f.payload is CastRegionShaderPayload &&
              (f.payload as CastRegionShaderPayload).id == 'primary_r' &&
              !(f.payload as CastRegionShaderPayload).remove,
        ),
      ).isTrue();
      check(
        replay.any(
          (f) =>
              f.payload is CastRegionShaderPayload &&
              (f.payload as CastRegionShaderPayload).id == 'alt_r',
        ),
      ).isFalse();
    },
  );

  test(
    'H4b: scrolling shifts region and cell transform coordinates in buildShaderReplayFrames to match VirtualTerminal.buffer',
    () {
      final auth = AuthoritativeTerminal(
        sessionId: const SessionId('h4-scroll'),
        initialCols: 20,
        initialRows: 10,
      );
      addTearDown(auth.dispose);

      // Attach region at row 5 and cell transform at (2, 5).
      auth.writeOutput(
        utf8.encode(
          ShaderApcEncoder.encodeRegion(
            ShaderRegion(
              id: 'banner',
              shaderId: 'pulse',
              sourceRects: const [Rect(1, 5, 8, 2)],
            ),
          ),
        ),
      );
      auth.writeOutput(
        utf8.encode(
          ShaderApcEncoder.encodeTransform(
            col: 2,
            row: 5,
            transform: const CellTransform(dx: 0.25, dy: -0.5),
          ),
        ),
      );
      auth.takePendingShaderFrames();

      // Scroll terminal up 2 rows (CSI 2 S) -> VirtualTerminal shifts row 5 -> row 3.
      auth.writeOutput(utf8.encode('\x1b[2S'));
      check(auth.buffer.shaderRegions.single.sourceRects.single.y).equals(3);
      check(auth.buffer.getCellTransform(2, 3)).isNotNull();
      check(auth.buffer.getCellTransform(2, 5)).isNull();

      // Replay frames must report shifted row 3, NOT stale row 5.
      final replay = auth.buildShaderReplayFrames();
      final regionPayload = replay
          .map((f) => f.payload)
          .whereType<CastRegionShaderPayload>()
          .single;
      check(regionPayload.region!.sourceRects.single.y).equals(3);

      final xformPayload = replay
          .map((f) => f.payload)
          .whereType<CastTransformsShaderPayload>()
          .single;
      check(xformPayload.entries.single.col).equals(2);
      check(xformPayload.entries.single.row).equals(3);
    },
  );

  group('Track 2B: Kitty local media flags & 0x1E state sync', () {
    List<KittyStateFrame> drainKittyState(
      AuthoritativeTerminal auth, {
      int maxChunkBytes = BufferFrameCodec.maxKittyChunkBytes,
    }) {
      final out = <KittyStateFrame>[];
      while (auth.hasPendingKittyStateFrames) {
        final frame = auth.takeNextKittyStateFrame(
          maxChunkBytes: maxChunkBytes,
        );
        if (frame == null) break;
        // Verify every emitted frame round-trips cleanly through v10 codec.
        final encoded = BufferFrameCodec.encode(frame);
        final decoded = BufferFrameCodec.decode(encoded);
        check(decoded).isA<KittyStateFrame>();
        out.add(decoded as KittyStateFrame);
      }
      return out;
    }

    String encodeRgba(int r, int g, int b, int a, {int count = 4}) {
      final bytes = Uint8List(count * 4);
      for (var i = 0; i < count; i++) {
        bytes[i * 4] = r;
        bytes[i * 4 + 1] = g;
        bytes[i * 4 + 2] = b;
        bytes[i * 4 + 3] = a;
      }
      return base64Encode(bytes);
    }

    test(
      'forwards allowLocalKittyMedia/Shm/Files to owned VirtualTerminal and leaves wrapping untouched',
      () {
        final tempDir = Directory.systemTemp.createTempSync(
          'tty-graphics-protocol-track2b-',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        File createPayloadFile(String name) {
          final file = File('${tempDir.path}/$name')
            ..writeAsBytesSync(const [255, 0, 0, 255]);
          return file;
        }

        final tempFile1 = createPayloadFile('tty-graphics-protocol-1.rgba');
        final tempFile2 = createPayloadFile('tty-graphics-protocol-2.rgba');
        final regFile = createPayloadFile('regular.rgba');
        final b64Temp1 = base64Encode(utf8.encode(tempFile1.path));
        final b64Temp2 = base64Encode(utf8.encode(tempFile2.path));
        final b64Reg = base64Encode(utf8.encode(regFile.path));
        final b64Shm = base64Encode(utf8.encode('/tty-graphics-protocol-shm'));

        // Default AuthoritativeTerminal keeps all local Kitty media disabled.
        final defaultReplies = <String>[];
        final defaultAuth = AuthoritativeTerminal(
          sessionId: const SessionId('kitty-media-default'),
          initialCols: 20,
          initialRows: 6,
        )..onTerminalReply = defaultReplies.add;
        addTearDown(defaultAuth.dispose);

        defaultAuth.writeOutput(
          utf8.encode(
            '\x1b_Ga=q,t=t,i=1,f=32,s=1,v=1;$b64Temp1\x1b\\'
            '\x1b_Ga=q,t=s,i=2,f=32,s=1,v=1;$b64Shm\x1b\\'
            '\x1b_Ga=q,t=f,i=3,f=32,s=1,v=1;$b64Reg\x1b\\',
          ),
        );
        check(defaultReplies).length.equals(3);
        for (final reply in defaultReplies) {
          check(reply).contains('EINVAL:unsupported transmission medium');
        }

        // Selective forwarding: temp-file enabled, shm disabled, regular file enabled.
        final selectiveReplies = <String>[];
        final selectiveAuth = AuthoritativeTerminal(
          sessionId: const SessionId('kitty-media-selective'),
          initialCols: 20,
          initialRows: 6,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: false,
          allowLocalKittyFiles: true,
        )..onTerminalReply = selectiveReplies.add;
        addTearDown(selectiveAuth.dispose);

        selectiveAuth.writeOutput(
          utf8.encode(
            '\x1b_Ga=q,t=t,i=1,f=32,s=1,v=1;$b64Temp2\x1b\\'
            '\x1b_Ga=q,t=s,i=2,f=32,s=1,v=1;$b64Shm\x1b\\'
            '\x1b_Ga=q,t=f,i=3,f=32,s=1,v=1;$b64Reg\x1b\\',
          ),
        );
        check(selectiveReplies).length.equals(3);
        check(selectiveReplies[0]).contains(';OK');
        check(
          selectiveReplies[1],
        ).contains('EINVAL:unsupported transmission medium');
        check(selectiveReplies[2]).contains(';OK');

        // AuthoritativeTerminal.wrapping preserves host VirtualTerminal flags untouched.
        final hostReplies = <String>[];
        final hostVt = VirtualTerminal(
          width: 20,
          height: 6,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: true,
          allowLocalKittyFiles: true,
          onReply: hostReplies.add,
        );
        addTearDown(hostVt.dispose);

        final wrapped = AuthoritativeTerminal.wrapping(
          hostVt,
          sessionId: const SessionId('kitty-media-wrap'),
        );
        addTearDown(wrapped.dispose);

        check(hostVt.allowLocalKittyMedia).isTrue();
        check(hostVt.allowLocalKittyShm).isTrue();
        check(hostVt.allowLocalKittyFiles).isTrue();
        hostVt.write(
          utf8.encode('\x1b_Ga=q,t=f,i=9,f=32,s=1,v=1;$b64Reg\x1b\\'),
        );
        check(hostReplies.single).contains(';OK');
      },
    );

    test(
      'AuthoritativeTerminal.wrapping captures pre-existing animations and placements independently of _lastImageRegistryRevision',
      () {
        final hostVt = VirtualTerminal(width: 20, height: 6);
        addTearDown(hostVt.dispose);

        final redB64 = encodeRgba(255, 0, 0, 255);
        final greenB64 = encodeRgba(0, 255, 0, 255);
        hostVt.write(
          utf8.encode(
            '\x1b_Ga=T,i=7,p=3,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b_Ga=f,i=7,r=2,f=32,s=2,v=2,z=80,q=2;$greenB64\x1b\\'
            '\x1b_Ga=a,i=7,s=3,v=1,q=2;\x1b\\',
          ),
        );

        final wrapped = AuthoritativeTerminal.wrapping(
          hostVt,
          sessionId: const SessionId('wrap-preexisting'),
        );
        addTearDown(wrapped.dispose);

        // Even before takeSnapshot(), _KittyStateSync starts at revision -1
        // and captures pre-existing placements and animations.
        check(wrapped.hasPendingKittyStateFrames).isTrue();
        final frames = drainKittyState(wrapped);
        final payloads = [for (final f in frames) f.payload];

        final upserts = [
          for (final p in payloads)
            if (p is CastKittyPlacementUpsert) ...p.placements,
        ];
        check(upserts).length.equals(1);
        check(upserts.single.imageId).equals(7);
        check(upserts.single.placementId).equals(3);

        final animChunks = [
          for (final p in payloads)
            if (p is CastKittyAnimationFrameChunk) p,
        ];
        check(animChunks).length.equals(1);
        check(animChunks.single.imageId).equals(7);
        check(animChunks.single.frameNumber).equals(2);
        check(animChunks.single.gapMs).equals(80);

        final playbacks = [
          for (final p in payloads)
            if (p is CastKittyAnimationPlayback) p,
        ];
        check(playbacks).length.equals(1);
        check(playbacks.single.imageId).equals(7);
        check(playbacks.single.playback).equals(KittyAnimationPlayback.running);
        check(playbacks.single.isReplay).isFalse();
        check(wrapped.hasPendingKittyStateFrames).isFalse();
      },
    );

    test(
      'diffs a=f uploads, a=a playback/gap updates, a=c frame-1 composition divergence, and a=d clears',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: const SessionId('kitty-anim-diff'),
          initialCols: 20,
          initialRows: 6,
        );
        addTearDown(auth.dispose);
        auth.takeSnapshot();
        drainKittyState(auth);

        final redB64 = encodeRgba(255, 0, 0, 255);
        final blueB64 = encodeRgba(0, 0, 255, 255);

        // Upload root image i=10 (a=t, no placement) and frame 2 (a=f, z=50).
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=t,i=10,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b_Ga=f,i=10,r=2,f=32,s=2,v=2,z=50,q=2;$blueB64\x1b\\',
          ),
        );
        auth.takeNextFrame();
        final step1 = [for (final f in drainKittyState(auth)) f.payload];
        final frame2Chunk = step1
            .whereType<CastKittyAnimationFrameChunk>()
            .single;
        check(frame2Chunk.imageId).equals(10);
        check(frame2Chunk.frameNumber).equals(2);
        check(frame2Chunk.gapMs).equals(50);
        final initPlayback = step1
            .whereType<CastKittyAnimationPlayback>()
            .single;
        check(initPlayback.playback).equals(KittyAnimationPlayback.stopped);
        check(initPlayback.frame1GapMs).equals(0);

        // Start playback with loopCount=2 (v=3 -> loopCount=2) and update frame 1 gap to 90ms.
        auth.writeOutput(
          utf8.encode('\x1b_Ga=a,i=10,s=3,v=3,r=1,z=90,q=2;\x1b\\'),
        );
        final step2 = [for (final f in drainKittyState(auth)) f.payload];
        check(step2.whereType<CastKittyAnimationFrameChunk>()).isEmpty();
        final startedPlayback = step2
            .whereType<CastKittyAnimationPlayback>()
            .single;
        check(startedPlayback.playback).equals(KittyAnimationPlayback.running);
        check(startedPlayback.loopCount).equals(2);
        check(startedPlayback.frame1GapMs).equals(90);

        // Update frame 2 gap only (a=a,r=2,z=140) -> re-emits frame 2 chunk with gapMs=140.
        auth.writeOutput(utf8.encode('\x1b_Ga=a,i=10,r=2,z=140,q=2;\x1b\\'));
        final step3 = [for (final f in drainKittyState(auth)) f.payload];
        final gapUpdateChunk = step3
            .whereType<CastKittyAnimationFrameChunk>()
            .single;
        check(gapUpdateChunk.frameNumber).equals(2);
        check(gapUpdateChunk.gapMs).equals(140);

        // Compose frame 2 onto frame 1 (a=c,r=2,c=1,C=1) -> frame 1 diverges from root
        // and must be emitted as a frame-1 CastKittyAnimationFrameChunk.
        auth.writeOutput(utf8.encode('\x1b_Ga=c,i=10,r=2,c=1,C=1,q=2;\x1b\\'));
        final step4 = [for (final f in drainKittyState(auth)) f.payload];
        final frame1Chunk = step4
            .whereType<CastKittyAnimationFrameChunk>()
            .single;
        check(frame1Chunk.imageId).equals(10);
        check(frame1Chunk.frameNumber).equals(1);
        final decodedPixels = frame1Chunk.encoding == .deflateRaw
            ? BufferFrameCodec.inflateKittyBytes(
                frame1Chunk.data,
                expectedBytes: frame1Chunk.totalDecodedBytes,
              )
            : frame1Chunk.data;
        // Frame 1 now holds blue pixels copied from frame 2.
        check(decodedPixels[0]).equals(0);
        check(decodedPixels[2]).equals(255);

        // Delete animation frames for i=10 (a=d,d=f,i=10) -> CastKittyAnimationClear(imageId: 10).
        auth.writeOutput(utf8.encode('\x1b_Ga=d,d=f,i=10,q=2;\x1b\\'));
        final step5 = [for (final f in drainKittyState(auth)) f.payload];
        final cleared = step5.whereType<CastKittyAnimationClear>().single;
        check(cleared.imageId).equals(10);

        // Multiple animations cleared simultaneously -> CastKittyAnimationClear(imageId: 0).
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=t,i=11,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b_Ga=f,i=11,r=2,f=32,s=2,v=2,q=2;$blueB64\x1b\\'
            '\x1b_Ga=t,i=12,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b_Ga=f,i=12,r=2,f=32,s=2,v=2,q=2;$blueB64\x1b\\',
          ),
        );
        drainKittyState(auth);
        auth.writeOutput(utf8.encode('\x1b_Ga=d,d=A,q=2;\x1b\\'));
        final step6 = [for (final f in drainKittyState(auth)) f.payload];
        final clearAll = step6.whereType<CastKittyAnimationClear>().single;
        check(clearAll.imageId).equals(0);
      },
    );

    test(
      'chunks large animation frames with deflateRaw compression and respects maxChunkBytes',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: const SessionId('kitty-anim-chunk'),
          initialCols: 20,
          initialRows: 6,
        );
        addTearDown(auth.dispose);
        auth.takeSnapshot();
        drainKittyState(auth);

        // Build a compressible 64x64 RGBA repeating-band pattern whose
        // deflateRaw output is smaller than raw bytes yet > 512 bytes.
        final rgba = Uint8List(64 * 64 * 4);
        for (var y = 0; y < 64; y++) {
          for (var x = 0; x < 64; x++) {
            final off = (y * 64 + x) * 4;
            final band = x & 7;
            rgba[off] = ((y * 19 + band * 29) ^ (y >> 1)) & 0xFF;
            rgba[off + 1] = ((y * 37 + band * 13 + (x >> 3) * 7) ^ y) & 0xFF;
            rgba[off + 2] = ((y * 53 + band * 41) + (x >> 4) * 11) & 0xFF;
            rgba[off + 3] = 255;
          }
        }
        final rootB64 = base64Encode(Uint8List(64 * 64 * 4));
        final frameB64 = base64Encode(rgba);
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=t,i=20,f=32,s=64,v=64,c=4,r=2,q=2;$rootB64\x1b\\'
            '\x1b_Ga=f,i=20,r=2,X=1,f=32,s=64,v=64,z=33,q=2;$frameB64\x1b\\',
          ),
        );

        final frames = drainKittyState(auth, maxChunkBytes: 512);
        final chunks = [
          for (final f in frames)
            if (f.payload is CastKittyAnimationFrameChunk)
              f.payload as CastKittyAnimationFrameChunk,
        ];
        check(chunks.length).isGreaterThan(1);
        check(chunks.first.encoding).equals(KittyChunkEncoding.deflateRaw);
        check(chunks.first.totalWireBytes).isLessThan(rgba.length);
        final reassembled = BytesBuilder(copy: false);
        for (var i = 0; i < chunks.length; i++) {
          check(chunks[i].encoding).equals(KittyChunkEncoding.deflateRaw);
          check(chunks[i].chunkIndex).equals(i);
          check(chunks[i].chunkCount).equals(chunks.length);
          check(chunks[i].data.length).isLessOrEqual(512);
          reassembled.add(chunks[i].data);
        }
        final wire = reassembled.takeBytes();
        check(wire.length).equals(chunks.first.totalWireBytes);
        final decoded = BufferFrameCodec.inflateKittyBytes(
          wire,
          expectedBytes: chunks.first.totalDecodedBytes,
        );
        check(decoded).deepEquals(rgba);
      },
    );

    test(
      'syncs KittyPlacement add, scroll-shift (negative rows), individual removal, and clearAll',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: const SessionId('kitty-placements'),
          initialCols: 20,
          initialRows: 6,
        );
        addTearDown(auth.dispose);
        auth.takeSnapshot();
        drainKittyState(auth);

        final redB64 = encodeRgba(255, 0, 0, 255);
        // Upload image i=30 and create two placements: p=1 at row 0, p=2 at row 2 with crop & zIndex.
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=t,i=30,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b[1;1H\x1b_Ga=p,i=30,p=1,c=2,r=1,q=2;\x1b\\'
            '\x1b[3;2H\x1b_Ga=p,i=30,p=2,c=2,r=2,x=1,y=0,w=1,h=2,z=-5,q=2;\x1b\\',
          ),
        );
        final added = [for (final f in drainKittyState(auth)) f.payload];
        final upserted = added.whereType<CastKittyPlacementUpsert>().single;
        check(upserted.placements).length.equals(2);
        final p2 = upserted.placements.firstWhere((p) => p.placementId == 2);
        check(p2.gridRow).equals(2);
        check(p2.gridCol).equals(1);
        check(p2.srcX).equals(1);
        check(p2.srcWidth).equals(1);
        check(p2.zIndex).equals(-5);

        // Scroll up by 1 row (CSI 1 S): p=1 shifts to negative row -1, p=2 shifts to row 1.
        auth.writeOutput(utf8.encode('\x1b[1S'));
        final shifted = [for (final f in drainKittyState(auth)) f.payload];
        final shiftedUpsert = shifted
            .whereType<CastKittyPlacementUpsert>()
            .single;
        final shiftedP1 = shiftedUpsert.placements.firstWhere(
          (p) => p.placementId == 1,
        );
        final shiftedP2 = shiftedUpsert.placements.firstWhere(
          (p) => p.placementId == 2,
        );
        check(shiftedP1.gridRow).equals(-1);
        check(shiftedP2.gridRow).equals(1);

        // Delete placement p=2 only -> explicit removal (imageId: 30, placementId: 2).
        auth.writeOutput(utf8.encode('\x1b_Ga=d,d=i,i=30,p=2,q=2;\x1b\\'));
        final removedOne = [for (final f in drainKittyState(auth)) f.payload];
        final removePayload = removedOne
            .whereType<CastKittyPlacementRemove>()
            .single;
        check(removePayload.clearAll).isFalse();
        check(
          removePayload.removals,
        ).deepEquals([(imageId: 30, placementId: 2)]);

        // Delete remaining placement -> clearAll: true.
        auth.writeOutput(utf8.encode('\x1b_Ga=d,d=a,q=2;\x1b\\'));
        final clearedAll = [for (final f in drainKittyState(auth)) f.payload];
        final clearPayload = clearedAll
            .whereType<CastKittyPlacementRemove>()
            .single;
        check(clearPayload.clearAll).isTrue();
      },
    );

    test(
      'stages full Kitty state replay in _buildSnapshot for takeSnapshot (isReplay: false) and snapshotCurrent (isReplay: true)',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: const SessionId('kitty-replay'),
          initialCols: 20,
          initialRows: 6,
        );
        addTearDown(auth.dispose);

        final redB64 = encodeRgba(255, 0, 0, 255);
        final greenB64 = encodeRgba(0, 255, 0, 255);
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=T,i=40,p=1,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b_Ga=f,i=40,r=2,f=32,s=2,v=2,z=60,q=2;$greenB64\x1b\\'
            '\x1b_Ga=a,i=40,s=3,v=1,q=2;\x1b\\',
          ),
        );

        // takeSnapshot() stages replay with isReplay: false.
        auth.takeSnapshot();
        final snap1 = [for (final f in drainKittyState(auth)) f.payload];
        check(snap1.whereType<CastKittyPlacementUpsert>()).length.equals(1);
        check(snap1.whereType<CastKittyAnimationFrameChunk>()).length.equals(1);
        final pb1 = snap1.whereType<CastKittyAnimationPlayback>().single;
        check(pb1.isReplay).isFalse();
        check(pb1.playback).equals(KittyAnimationPlayback.running);

        // snapshotCurrent() on clean terminal stages replay with isReplay: true.
        check(auth.isDirty).isFalse();
        auth.snapshotCurrent();
        final snap2 = [for (final f in drainKittyState(auth)) f.payload];
        check(snap2.whereType<CastKittyPlacementUpsert>()).length.equals(1);
        check(snap2.whereType<CastKittyAnimationFrameChunk>()).length.equals(1);
        final pb2 = snap2.whereType<CastKittyAnimationPlayback>().single;
        check(pb2.isReplay).isTrue();
        check(pb2.playback).equals(KittyAnimationPlayback.running);

        // forceKeyframe() clears pending Kitty state frames until next takeSnapshot().
        auth.snapshotCurrent();
        check(auth.hasPendingKittyStateFrames).isTrue();
        auth.forceKeyframe();
        check(auth.hasPendingKittyStateFrames).isFalse();
      },
    );

    test(
      'H1: snapshotCurrent preserves pending removals, clears, and non-replay playback seeks without duplicating diffs',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: const SessionId('kitty-h1'),
          initialCols: 20,
          initialRows: 6,
        );
        addTearDown(auth.dispose);

        final redB64 = encodeRgba(255, 0, 0, 255);
        final greenB64 = encodeRgba(0, 255, 0, 255);
        final blueB64 = encodeRgba(0, 0, 255, 255);
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=T,i=50,p=1,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b_Ga=f,i=50,r=2,f=32,s=2,v=2,z=50,q=2;$greenB64\x1b\\'
            '\x1b_Ga=a,i=50,s=3,v=1,q=2;\x1b\\'
            '\x1b_Ga=T,i=51,p=1,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b_Ga=f,i=51,r=2,f=32,s=2,v=2,z=50,q=2;$blueB64\x1b\\'
            '\x1b_Ga=a,i=51,s=3,v=1,q=2;\x1b\\'
            '\x1b_Ga=T,i=52,p=1,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b_Ga=f,i=52,r=2,f=32,s=2,v=2,z=50,q=2;$greenB64\x1b\\'
            '\x1b_Ga=a,i=52,s=3,v=1,q=2;\x1b\\',
          ),
        );
        auth.takeSnapshot();
        drainKittyState(auth);

        // Case A: unsynced diffs exist when takeNextFrame() clears isDirty
        // immediately before snapshotCurrent() (late-joiner keyframe).
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=d,d=i,i=51,p=1,q=2;\x1b\\'
            '\x1b_Ga=d,d=f,i=51,q=2;\x1b\\'
            '\x1b_Ga=a,i=50,c=2,q=2;\x1b\\',
          ),
        );
        auth.takeNextFrame();
        check(auth.isDirty).isFalse();
        auth.snapshotCurrent();

        final payloadsA = [for (final f in drainKittyState(auth)) f.payload];
        final removeIdx = payloadsA.indexWhere(
          (p) => p is CastKittyPlacementRemove,
        );
        final clearIdx = payloadsA.indexWhere(
          (p) => p is CastKittyAnimationClear,
        );
        final upsertIdx = payloadsA.indexWhere(
          (p) => p is CastKittyPlacementUpsert,
        );
        check(removeIdx).isGreaterOrEqual(0);
        check(clearIdx).isGreaterOrEqual(0);
        check(upsertIdx).isGreaterThan(removeIdx);
        check(upsertIdx).isGreaterThan(clearIdx);

        final removeA = payloadsA[removeIdx] as CastKittyPlacementRemove;
        check(removeA.clearAll).isFalse();
        check(removeA.removals).deepEquals([(imageId: 51, placementId: 1)]);
        final clearA = payloadsA[clearIdx] as CastKittyAnimationClear;
        check(clearA.imageId).equals(51);

        final playbacksA = [
          for (final p in payloadsA)
            if (p is CastKittyAnimationPlayback) p,
        ];
        final pb50A = playbacksA.singleWhere((p) => p.imageId == 50);
        final pb52A = playbacksA.singleWhere((p) => p.imageId == 52);
        check(pb50A.isReplay).isFalse();
        check(pb50A.currentFrameNumber).equals(2);
        check(pb52A.isReplay).isTrue();

        // No duplicate animation frame chunks appended after replay.
        final chunks50 = [
          for (final p in payloadsA)
            if (p is CastKittyAnimationFrameChunk && p.imageId == 50) p,
        ];
        check(chunks50).length.equals(1);
        check(auth.hasPendingKittyStateFrames).isFalse();

        // Case B: syncIfNeeded already ran before snapshotCurrent(), so
        // removals/clears/non-replay playback ops are already queued in _pending.
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=d,d=i,i=52,p=1,q=2;\x1b\\'
            '\x1b_Ga=d,d=f,i=52,q=2;\x1b\\'
            '\x1b_Ga=a,i=50,c=1,q=2;\x1b\\',
          ),
        );
        auth.takeNextFrame();
        check(auth.hasPendingKittyStateFrames).isTrue();
        auth.snapshotCurrent();

        final payloadsB = [for (final f in drainKittyState(auth)) f.payload];
        final removeB = payloadsB.whereType<CastKittyPlacementRemove>().single;
        check(removeB.removals).deepEquals([(imageId: 52, placementId: 1)]);
        final clearB = payloadsB.whereType<CastKittyAnimationClear>().single;
        check(clearB.imageId).equals(52);
        final pb50B = payloadsB.whereType<CastKittyAnimationPlayback>().single;
        check(pb50B.imageId).equals(50);
        check(pb50B.currentFrameNumber).equals(1);
        check(pb50B.isReplay).isFalse();
      },
    );

    test(
      'H2: prunes stale in-flight animation frame chunks on delete, replacement, or gapMs change',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: const SessionId('kitty-h2'),
          initialCols: 20,
          initialRows: 6,
        );
        addTearDown(auth.dispose);
        auth.takeSnapshot();
        drainKittyState(auth);

        String makeLargeFrameB64(int salt) {
          final rgba = Uint8List(64 * 64 * 4);
          for (var y = 0; y < 64; y++) {
            for (var x = 0; x < 64; x++) {
              final off = (y * 64 + x) * 4;
              final band = x & 7;
              rgba[off] = ((y * 19 + band * 29 + salt) ^ (y >> 1)) & 0xFF;
              rgba[off + 1] = ((y * 37 + band * 13 + (x >> 3) * 7) ^ y) & 0xFF;
              rgba[off + 2] = ((y * 53 + band * 41) + (x >> 4) * 11) & 0xFF;
              rgba[off + 3] = 255;
            }
          }
          return base64Encode(rgba);
        }

        final rootB64 = base64Encode(Uint8List(64 * 64 * 4));
        final frameA = makeLargeFrameB64(1);
        final frameB = makeLargeFrameB64(77);

        // 1) Delete animation mid-transfer.
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=t,i=60,f=32,s=64,v=64,c=4,r=2,q=2;$rootB64\x1b\\'
            '\x1b_Ga=f,i=60,r=2,X=1,f=32,s=64,v=64,z=40,q=2;$frameA\x1b\\',
          ),
        );
        final first60 =
            auth.takeNextKittyStateFrame(maxChunkBytes: 512)!.payload
                as CastKittyAnimationFrameChunk;
        check(first60.chunkIndex).equals(0);
        check(first60.chunkCount).isGreaterThan(1);

        auth.writeOutput(utf8.encode('\x1b_Ga=d,d=f,i=60,q=2;\x1b\\'));
        final afterDelete = [
          for (final f in drainKittyState(auth, maxChunkBytes: 512)) f.payload,
        ];
        check(afterDelete.whereType<CastKittyAnimationFrameChunk>()).isEmpty();
        final clear60 = afterDelete.whereType<CastKittyAnimationClear>().single;
        check(clear60.imageId).equals(60);

        // 2) Replace frame pixels mid-transfer.
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=t,i=61,f=32,s=64,v=64,c=4,r=2,q=2;$rootB64\x1b\\'
            '\x1b_Ga=f,i=61,r=2,X=1,f=32,s=64,v=64,z=40,q=2;$frameA\x1b\\',
          ),
        );
        final first61 =
            auth.takeNextKittyStateFrame(maxChunkBytes: 512)!.payload
                as CastKittyAnimationFrameChunk;
        check(first61.chunkIndex).equals(0);
        check(first61.chunkCount).isGreaterThan(1);

        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=f,i=61,r=2,X=1,f=32,s=64,v=64,z=40,q=2;$frameB\x1b\\',
          ),
        );
        final afterReplace = [
          for (final f in drainKittyState(auth, maxChunkBytes: 512))
            if (f.payload is CastKittyAnimationFrameChunk)
              f.payload as CastKittyAnimationFrameChunk,
        ];
        check(afterReplace).isNotEmpty();
        check(afterReplace.first.chunkIndex).equals(0);
        for (var i = 0; i < afterReplace.length; i++) {
          check(afterReplace[i].chunkIndex).equals(i);
        }

        // 3) Change frame gapMs mid-transfer.
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=t,i=62,f=32,s=64,v=64,c=4,r=2,q=2;$rootB64\x1b\\'
            '\x1b_Ga=f,i=62,r=2,X=1,f=32,s=64,v=64,z=40,q=2;$frameA\x1b\\',
          ),
        );
        final first62 =
            auth.takeNextKittyStateFrame(maxChunkBytes: 512)!.payload
                as CastKittyAnimationFrameChunk;
        check(first62.chunkIndex).equals(0);
        check(first62.gapMs).equals(40);
        check(first62.chunkCount).isGreaterThan(1);

        auth.writeOutput(utf8.encode('\x1b_Ga=a,i=62,r=2,z=120,q=2;\x1b\\'));
        final afterGapChange = [
          for (final f in drainKittyState(auth, maxChunkBytes: 512))
            if (f.payload is CastKittyAnimationFrameChunk)
              f.payload as CastKittyAnimationFrameChunk,
        ];
        check(afterGapChange).isNotEmpty();
        check(afterGapChange.first.chunkIndex).equals(0);
        for (var i = 0; i < afterGapChange.length; i++) {
          check(afterGapChange[i].chunkIndex).equals(i);
          check(afterGapChange[i].gapMs).equals(120);
        }
      },
    );

    test(
      'H3: validates and clamps imageId, loopCount, frame1GapMs, and currentFrameNumber for wire encoding',
      () {
        final vt = VirtualTerminal(width: 20, height: 6);
        addTearDown(vt.dispose);
        final auth = AuthoritativeTerminal.wrapping(
          vt,
          sessionId: const SessionId('kitty-h3'),
        );
        addTearDown(auth.dispose);
        auth.takeSnapshot();
        drainKittyState(auth);

        final redB64 = encodeRgba(255, 0, 0, 255);
        final blueB64 = encodeRgba(0, 0, 255, 255);

        // Register an invalid imageId=0 animation directly in the registry;
        // it must be skipped in both diff and replay paths.
        final dummyImg = KittyImageData(
          imageId: 0,
          rgbaPixels: Uint8List(16),
          pixelWidth: 2,
          pixelHeight: 2,
          gridCols: 2,
          gridRows: 1,
        );
        vt.imageRegistry.registerImage(dummyImg);
        vt.imageRegistry.registerAnimationFrame(
          0,
          KittyAnimationFrame(frameNumber: 2, imageData: dummyImg, gapMs: 50),
        );

        // Send valid PTY sequences with out-of-range loopCount (v=5000000000)
        // and frameNumber > 64 (r=100, c=100), plus huge frame1 gapMs.
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=t,i=70,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b_Ga=f,i=70,r=100,f=32,s=2,v=2,z=50,q=2;$blueB64\x1b\\'
            '\x1b_Ga=a,i=70,v=5000000000,c=100,s=3,q=2;\x1b\\',
          ),
        );
        vt.imageRegistry.setAnimationPlayback(
          70,
          frameGapNumber: 1,
          frameGapMs: 0x100000000,
        );

        void verifyFrames(List<KittyStateFrame> frames) {
          for (final frame in frames) {
            final encoded = BufferFrameCodec.encode(frame);
            final decoded = BufferFrameCodec.decode(encoded);
            check(decoded).isA<KittyStateFrame>();
          }
          final playbacks = [
            for (final f in frames)
              if (f.payload is CastKittyAnimationPlayback)
                f.payload as CastKittyAnimationPlayback,
          ];
          check(playbacks.where((p) => p.imageId == 0)).isEmpty();
          final pb70 = playbacks.singleWhere((p) => p.imageId == 70);
          check(pb70.loopCount).equals(0xFFFFFFFF);
          check(pb70.currentFrameNumber).equals(1);
          check(pb70.frame1GapMs).equals(0x7FFFFFFF);
        }

        // Diff path.
        verifyFrames(drainKittyState(auth));

        // Replay path (snapshotCurrent & takeSnapshot).
        auth.takeNextFrame();
        auth.snapshotCurrent();
        verifyFrames(drainKittyState(auth));

        auth.takeSnapshot();
        verifyFrames(drainKittyState(auth));
      },
    );

    test(
      'M1: wrapped advanceAnimations ticks do not emit spurious playback resets while explicit seeks and stops do',
      () {
        final vt = VirtualTerminal(width: 20, height: 6);
        addTearDown(vt.dispose);
        final auth = AuthoritativeTerminal.wrapping(
          vt,
          sessionId: const SessionId('kitty-m1'),
        );
        addTearDown(auth.dispose);

        final redB64 = encodeRgba(255, 0, 0, 255);
        final greenB64 = encodeRgba(0, 255, 0, 255);
        final blueB64 = encodeRgba(0, 0, 255, 255);
        auth.writeOutput(
          utf8.encode(
            '\x1b_Ga=T,i=80,p=1,f=32,s=2,v=2,c=2,r=1,q=2;$redB64\x1b\\'
            '\x1b_Ga=f,i=80,r=2,f=32,s=2,v=2,z=50,q=2;$greenB64\x1b\\'
            '\x1b_Ga=f,i=80,r=3,f=32,s=2,v=2,z=50,q=2;$blueB64\x1b\\'
            '\x1b_Ga=a,i=80,r=1,z=50,q=2;\x1b\\'
            '\x1b_Ga=a,i=80,s=3,v=3,q=2;\x1b\\',
          ),
        );
        auth.takeSnapshot();
        drainKittyState(auth);

        // Seed clock and advance from frame 1 -> 2 -> 3 on the shared registry.
        vt.imageRegistry.advanceAnimations(1000);
        check(vt.imageRegistry.advanceAnimations(1060)).isTrue();
        final anim = vt.imageRegistry.lookupAnimation(80)!;
        check(anim.currentFrameNumber).equals(2);
        check(anim.lastStepMs).isNotNull();
        check(auth.hasPendingKittyStateFrames).isFalse();
        check(drainKittyState(auth)).isEmpty();

        check(vt.imageRegistry.advanceAnimations(1120)).isTrue();
        check(anim.currentFrameNumber).equals(3);
        check(auth.hasPendingKittyStateFrames).isFalse();
        check(drainKittyState(auth)).isEmpty();

        // Explicit seek (a=a,c=1) clears lastStepMs and must emit playback.
        auth.writeOutput(utf8.encode('\x1b_Ga=a,i=80,c=1,q=2;\x1b\\'));
        final afterSeek = [for (final f in drainKittyState(auth)) f.payload];
        final seekPb = afterSeek.whereType<CastKittyAnimationPlayback>().single;
        check(seekPb.imageId).equals(80);
        check(seekPb.currentFrameNumber).equals(1);
        check(seekPb.isReplay).isFalse();

        // Stopping playback and seeking while stopped must emit playback.
        auth.writeOutput(utf8.encode('\x1b_Ga=a,i=80,s=1,q=2;\x1b\\'));
        drainKittyState(auth);
        auth.writeOutput(utf8.encode('\x1b_Ga=a,i=80,c=2,q=2;\x1b\\'));
        final stoppedSeek = [for (final f in drainKittyState(auth)) f.payload];
        final stoppedPb = stoppedSeek
            .whereType<CastKittyAnimationPlayback>()
            .single;
        check(stoppedPb.playback).equals(KittyAnimationPlayback.stopped);
        check(stoppedPb.currentFrameNumber).equals(2);
        check(stoppedPb.isReplay).isFalse();
      },
    );

    test(
      'syncs relative KittyPlacement with negative signed int32 gridCol',
      () {
        final auth = AuthoritativeTerminal(
          sessionId: const SessionId('neg-gridcol'),
          initialCols: 20,
          initialRows: 6,
        );
        final rgba = Uint8List.fromList(const [
          255, 0, 0, 255, 0, 255, 0, 255, //
          0, 0, 255, 255, 255, 255, 0, 255,
        ]);
        final b64 = base64Encode(rgba);
        // Parent at col 1, row 1; relative child with H=-5 -> gridCol == -4.
        auth.writeOutput(
          utf8.encode(
            '\x1b[2;2H\x1b_Ga=T,f=32,s=2,v=2,i=90,p=1,c=2,r=1,q=2;$b64\x1b\\'
            '\x1b_Ga=p,i=90,p=2,P=90,Q=1,H=-5,V=0,c=2,r=1,q=2;\x1b\\',
          ),
        );
        auth.takeNextFrame();
        final upserts = [
          for (final f in drainKittyState(auth))
            if (f.payload case final CastKittyPlacementUpsert u)
              ...u.placements,
        ];
        final child = upserts.singleWhere(
          (p) => p.imageId == 90 && p.placementId == 2,
        );
        check(child.gridCol).equals(-4);
        check(child.relCols).equals(-5);

        // Also round-trips cleanly through BufferFrameCodec.
        final wire = BufferFrameCodec.encode(
          KittyStateFrame(
            sessionId: const SessionId('neg-gridcol'),
            payload: CastKittyPlacementUpsert(placements: [child]),
          ),
        );
        final decoded = BufferFrameCodec.decode(wire) as KittyStateFrame;
        final decodedChild =
            (decoded.payload as CastKittyPlacementUpsert).placements.single;
        check(decodedChild).equals(child);
      },
    );

    test(
      'skips 0-byte async placeholders silently, syncs on completion, and re-stages rolled-back chunked uploads',
      () {
        final rawVt = VirtualTerminal(width: 20, height: 6);
        final logs = <String>[];
        final auth = AuthoritativeTerminal.wrapping(
          rawVt,
          sessionId: const SessionId('async-placeholder-cast'),
          onLog: logs.add,
        );
        addTearDown(() {
          auth.dispose();
          rawVt.dispose();
        });
        auth.takeSnapshot();
        final registry = rawVt.imageRegistry;

        // 1. Register a 0-byte async placeholder -> skipped quietly with no warning or upsert.
        final placeholder = KittyImageData(
          imageId: 91,
          pixelWidth: 2,
          pixelHeight: 2,
          rgbaPixels: Uint8List(0),
          gridCols: 2,
          gridRows: 1,
        );
        registry.registerImage(placeholder);
        rawVt.writeString('a');
        final frame1 = auth.takeNextFrame()! as BufferDeltaFrame;
        check(frame1.delta.kittyUpserts).isNull();
        check(auth.hasPendingKittyChunks).isFalse();
        check(logs).isEmpty();

        // 2. Replace with populated pixels -> emits inline upsert cleanly.
        final completed = KittyImageData(
          imageId: 91,
          pixelWidth: 2,
          pixelHeight: 2,
          rgbaPixels: Uint8List.fromList(List<int>.filled(16, 0xAB)),
          gridCols: 2,
          gridRows: 1,
          version: 2,
        );
        registry.registerImage(completed);
        rawVt.writeString('b');
        final frame2 = auth.takeNextFrame()! as BufferDeltaFrame;
        check(frame2.delta.kittyUpserts).isNotNull().length.equals(1);
        check(frame2.delta.kittyUpserts!.single.imageId).equals(91);
        check(
          frame2.delta.kittyUpserts!.single.toImageData().rgbaPixels,
        ).deepEquals(completed.rgbaPixels);

        // 3. Stage a large chunked image (exceeding inline budget), drain only
        //    the first chunk so _pendingKittyChunks[92] is still incomplete,
        //    interrupt with a 0-byte placeholder, then roll back to dataA ->
        //    dataA must be re-staged rather than skipped as already synced.
        final dataA = KittyImageData(
          imageId: 92,
          pixelWidth: 1100,
          pixelHeight: 1000,
          rgbaPixels: Uint8List(1100 * 1000 * 4)
            ..fillRange(0, 1100 * 1000 * 4, 7),
          gridCols: 4,
          gridRows: 2,
        );
        registry.registerImage(dataA);
        rawVt.writeString('c');
        auth.takeNextFrame();
        check(auth.hasPendingKittyChunks).isTrue();
        final firstChunk = auth.takeNextKittyChunkFrame(maxChunkBytes: 4096);
        check(firstChunk).isNotNull();
        check(firstChunk!.imageId).equals(92);
        check(auth.hasPendingKittyChunks).isTrue();

        final interruptingPlaceholder = KittyImageData(
          imageId: 92,
          pixelWidth: 200,
          pixelHeight: 200,
          rgbaPixels: Uint8List(0),
          gridCols: 4,
          gridRows: 2,
          version: 2,
        );
        registry.registerImage(interruptingPlaceholder);
        rawVt.writeString('d');
        auth.takeNextFrame();
        check(auth.hasPendingKittyChunks).isFalse();

        // Roll back to dataA -> must re-stage chunk frames for id=92.
        registry.registerImage(dataA);
        rawVt.writeString('e');
        auth.takeNextFrame();
        check(auth.hasPendingKittyChunks).isTrue();
        final reStaged = auth.takeNextKittyChunkFrame(maxChunkBytes: 4096);
        check(reStaged).isNotNull();
        check(reStaged!.imageId).equals(92);

        // 4. Same rollback when takeNextKittyChunkFrame prunes the head
        //    transfer before takeNextFrame runs.
        registry.registerImage(interruptingPlaceholder);
        check(auth.takeNextKittyChunkFrame(maxChunkBytes: 4096)).isNull();
        check(auth.hasPendingKittyChunks).isFalse();
        registry.registerImage(dataA);
        rawVt.writeString('f');
        auth.takeNextFrame();
        check(auth.hasPendingKittyChunks).isTrue();
      },
    );

    test(
      'normalizes format=24 RGB24 Kitty images to v10-compatible format=32 RGBA32 on inline and chunked wire frames',
      () {
        final rawVt = VirtualTerminal(width: 20, height: 10);
        final auth = AuthoritativeTerminal.wrapping(
          rawVt,
          sessionId: const SessionId('kitty-rgb24-wire-compat'),
        );
        addTearDown(() {
          auth.dispose();
          rawVt.dispose();
        });
        final registry = rawVt.imageRegistry;

        // 1. Small inline RGB24 image -> normalized to format=32 RGBA32 in
        //    snapshot and accepted by v9/v10 codec.
        final smallRgb24 = Uint8List.fromList(const <int>[
          10, 20, 30, // px 0
          40, 50, 60, // px 1
        ]);
        final smallData = KittyImageData(
          imageId: 501,
          pixelWidth: 2,
          pixelHeight: 1,
          rgbaPixels: smallRgb24,
          gridCols: 1,
          gridRows: 1,
          format: KittyImageData.formatRgb24,
        );
        registry.registerImage(smallData);
        final snapshot = auth.takeSnapshot();
        final inlineImage = snapshot.kittyImages!.single.toImageData();
        check(inlineImage.format).equals(KittyImageData.formatRgba32);
        check(
          inlineImage.rgbaPixels,
        ).deepEquals(const <int>[10, 20, 30, 255, 40, 50, 60, 255]);
        // Encodes cleanly on both v10 and legacy v9 wire versions.
        check(
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: snapshot),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        ).isNotEmpty();

        // 2. Large chunked RGB24 image -> normalized to format=32 RGBA32 on
        //    KittyImageChunkFrame (1400x1000x3 = 4.2 MiB > inline cap).
        const largeW = 1400;
        const largeH = 1000;
        final largeRgb24 = Uint8List(largeW * largeH * 3)
          ..fillRange(0, largeW * largeH * 3, 42);
        registry.registerImage(
          KittyImageData(
            imageId: 502,
            pixelWidth: largeW,
            pixelHeight: largeH,
            rgbaPixels: largeRgb24,
            gridCols: 4,
            gridRows: 2,
            format: KittyImageData.formatRgb24,
          ),
        );
        rawVt.writeString('x');
        auth.takeNextFrame();
        check(auth.hasPendingKittyChunks).isTrue();
        final chunk = auth.takeNextKittyChunkFrame(maxChunkBytes: 4096);
        check(chunk).isNotNull();
        check(chunk!.format).equals(KittyImageData.formatRgba32);
        check(chunk.totalDecodedBytes).equals(largeW * largeH * 4);
        check(
          BufferFrameCodec.encode(
            chunk,
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        ).isNotEmpty();

        // 3. When allowRgb24Kitty is enabled (all subscribers on protocol v11+),
        //    both inline snapshots and chunked frames emit native format=24.
        auth.setAllowRgb24Kitty(true);
        check(auth.allowRgb24Kitty).isTrue();
        final v11Snap = auth.takeSnapshot();
        final v11Inline = v11Snap.kittyImages!
            .firstWhere((p) => p.imageId == 501)
            .toImageData();
        check(v11Inline.format).equals(KittyImageData.formatRgb24);
        check(v11Inline.rgbaPixels).deepEquals(smallRgb24);
        check(
          BufferFrameCodec.encode(BufferSnapshotFrame(snapshot: v11Snap)),
        ).isNotEmpty();

        check(auth.hasPendingKittyChunks).isTrue();
        final v11Chunk = auth.takeNextKittyChunkFrame(maxChunkBytes: 4096);
        check(v11Chunk).isNotNull();
        check(v11Chunk!.format).equals(KittyImageData.formatRgb24);
        check(v11Chunk.totalDecodedBytes).equals(largeW * largeH * 3);
        check(BufferFrameCodec.encode(v11Chunk)).isNotEmpty();

        // 4. format=24 animation frames emit normalized format=32 chunks when
        //    allowRgb24Kitty is false (never pruned as stale) and re-encode
        //    in-flight chunks cleanly across allowRgb24Kitty toggles, including
        //    4.8 MP (14.4 MiB RGB24 > 16 MiB RGBA32) images.
        auth.setAllowRgb24Kitty(false);
        // Aborted v11Chunk above is re-staged automatically on the next delta pass.
        auth.takeNextFrame();
        check(auth.hasPendingKittyChunks).isTrue();
        final restagedV10Chunk = auth.takeNextKittyChunkFrame(
          maxChunkBytes: 4096,
        );
        check(restagedV10Chunk).isNotNull();
        check(restagedV10Chunk!.format).equals(KittyImageData.formatRgba32);

        final animRgb = Uint8List.fromList(List<int>.filled(16 * 16 * 3, 77));
        registry.registerAnimationFrame(
          501,
          KittyAnimationFrame(
            frameNumber: 2,
            gapMs: 40,
            imageData: KittyImageData(
              imageId: 501,
              pixelWidth: 16,
              pixelHeight: 16,
              rgbaPixels: animRgb,
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          ),
        );
        final v10AnimFrame = auth.takeNextKittyStateFrame(maxChunkBytes: 256);
        check(v10AnimFrame).isNotNull();
        final v10AnimChunk =
            v10AnimFrame!.payload as CastKittyAnimationFrameChunk;
        check(v10AnimChunk.format).equals(KittyImageData.formatRgba32);

        // Register a 4.8 MP (2400x2000) RGB24 image: 14.4 MiB as RGB24 (fits v11
        // 16 MiB cap) vs 19.2 MiB as RGBA32 (skipped on v10).
        final highMpRgb = Uint8List(2400 * 2000 * 3)..fillRange(0, 128, 91);
        registry.registerImage(
          KittyImageData(
            imageId: 503,
            pixelWidth: 2400,
            pixelHeight: 2000,
            rgbaPixels: highMpRgb,
            gridCols: 4,
            gridRows: 2,
            format: KittyImageData.formatRgb24,
          ),
        );
        while (auth.takeNextKittyChunkFrame() != null) {}
        while (auth.takeNextKittyStateFrame() != null) {}
        auth.takeNextFrame();
        // Under allowRgb24Kitty == false, 503 was skipped (>16 MiB RGBA32).
        check(auth.hasPendingKittyChunks).isFalse();

        // Flipping allowRgb24Kitty -> true marks deferred sync dirty and stages
        // 503 natively as format=24 without needing a keyframe or PTY write.
        auth.setAllowRgb24Kitty(true);
        check(auth.isDirty).isTrue();
        auth.takeNextFrame();
        check(auth.hasPendingKittyChunks).isTrue();
        final highMpChunk = auth.takeNextKittyChunkFrame(maxChunkBytes: 4096);
        check(highMpChunk).isNotNull();
        check(highMpChunk!.imageId).equals(503);
        check(highMpChunk.format).equals(KittyImageData.formatRgb24);

        // Start a multi-chunk format=24 animation frame under v11, then flip
        // allowRgb24Kitty -> false mid-stream: remaining format=24 chunks are
        // aborted and re-encoded as format=32.
        final noisyAnimRgb = Uint8List(32 * 32 * 3);
        var animSeed = 0x2468ACE1;
        for (var i = 0; i < noisyAnimRgb.length; i++) {
          animSeed = (animSeed * 1664525 + 1013904223) & 0xFFFFFFFF;
          noisyAnimRgb[i] = (animSeed >> 16) & 0xFF;
        }
        registry.registerAnimationFrame(
          501,
          KittyAnimationFrame(
            frameNumber: 3,
            gapMs: 40,
            imageData: KittyImageData(
              imageId: 501,
              pixelWidth: 32,
              pixelHeight: 32,
              rgbaPixels: noisyAnimRgb,
              gridCols: 1,
              gridRows: 1,
              format: KittyImageData.formatRgb24,
            ),
          ),
        );
        CastKittyAnimationFrameChunk? firstV11Anim;
        while (true) {
          final next = auth.takeNextKittyStateFrame(maxChunkBytes: 512);
          check(next).isNotNull();
          if (next!.payload case final CastKittyAnimationFrameChunk c
              when c.frameNumber == 3) {
            firstV11Anim = c;
            break;
          }
        }
        check(firstV11Anim.format).equals(KittyImageData.formatRgb24);
        check(firstV11Anim.chunkCount).isGreaterThan(1);

        auth.setAllowRgb24Kitty(false);
        CastKittyAnimationFrameChunk? reencodedV10Anim;
        while (true) {
          final next = auth.takeNextKittyStateFrame(maxChunkBytes: 512);
          check(next).isNotNull();
          if (next!.payload case final CastKittyAnimationFrameChunk c
              when c.frameNumber == 3) {
            reencodedV10Anim = c;
            break;
          }
        }
        check(reencodedV10Anim.chunkIndex).equals(0);
        check(reencodedV10Anim.format).equals(KittyImageData.formatRgba32);
      },
    );
  });
}
