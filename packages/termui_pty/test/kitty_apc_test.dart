import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:termui/termui.dart';
import 'package:termui_pty/src/kitty_apc_handler.dart';
import 'package:termui_pty/src/kitty_medium_io.dart'
    hide shutdownKittyMediaWorker;
import 'package:termui_pty/src/kitty_shm_macos.dart';
import 'package:termui_pty/termui_pty.dart';
import 'package:test/test.dart';

final class _FakeRoutedBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exit = Completer<int>();
  final List<String> written = [];

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List bytes) => written.add(utf8.decode(bytes));

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exit.isCompleted) _exit.complete(0);
  }

  @override
  Future<void> dispose() async {
    kill();
    await _output.close();
  }
}

Uint8List _minimalPngBytes(int width, int height) {
  final header = BytesBuilder()
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add(const [0x00, 0x00, 0x00, 0x0D]) // IHDR length = 13
    ..add(const [0x49, 0x48, 0x44, 0x52]); // 'IHDR'
  final dims = ByteData(8)
    ..setUint32(0, width)
    ..setUint32(4, height);
  header
    ..add(dims.buffer.asUint8List())
    ..add(const [0x08, 0x06, 0x00, 0x00, 0x00]) // 8-bit RGBA
    ..add(const [0x00, 0x00, 0x00, 0x00]); // CRC placeholder
  return header.toBytes();
}

void main() {
  tearDown(KittyImageRegistry.clear);

  group('VirtualTerminal Kitty Graphics APC', () {
    test(
      'Capability query a=q obeys quiet modes q=0, q=1, q=2 and missing i',
      () {
        final replies = <String>[];
        final terminal = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: replies.add,
        );

        terminal.write(
          utf8.encode(KittyImageData.buildCapabilityQuery(queryId: 42)),
        );
        expect(replies, contains('\x1b_Gi=42;OK\x1b\\'));

        replies.clear();
        terminal.writeString('\x1b_Gi=42,s=1,v=1,a=q,f=24,q=1;AAAA\x1b\\');
        expect(replies, isEmpty);

        terminal.writeString('\x1b_Gi=42,s=1,v=1,a=q,f=24,q=2;AAAA\x1b\\');
        expect(replies, isEmpty);

        // Missing explicit i / I suppresses OK reply even when q=0.
        terminal.writeString('\x1b_Gs=1,v=1,a=q,f=24;AAAA\x1b\\');
        expect(replies, isEmpty);
      },
    );

    test(
      'Scopes images per VirtualTerminal.imageRegistry without touching global registry',
      () {
        final hostImg = KittyImageData(
          imageId: 1,
          pixelWidth: 1,
          pixelHeight: 1,
          rgbaPixels: Uint8List.fromList([9, 8, 7, 255]),
          gridCols: 1,
          gridRows: 1,
        );
        KittyImageRegistry.register(hostImg);

        final childA = VirtualTerminal(width: 6, height: 4);
        final childB = VirtualTerminal(width: 6, height: 4);
        final childPixels = Uint8List.fromList([1, 2, 3, 255]);
        final b64 = base64Encode(childPixels);

        childA.writeString('\x1b_Gi=1,s=1,v=1,a=T,f=32,c=2,r=2;$b64\x1b\\');
        expect(
          childA.imageRegistry.lookupImage(1)?.rgbaPixels,
          equals(childPixels),
        );
        expect(childB.imageRegistry.lookupImage(1), isNull);
        expect(
          KittyImageRegistry.lookup(1)?.rgbaPixels,
          equals(hostImg.rgbaPixels),
        );

        // renderBuffer() and TerminalView.performPaint register scoped imageRegistry on target Buffer.
        final rendered = childA.renderBuffer();
        expect(
          rendered.lookupKittyImage(0, 0, 1)?.rgbaPixels,
          equals(childPixels),
        );

        final hostCanvas = Buffer.blank(12, 8);
        final element =
            TerminalView(terminal: childA, autofocus: false).createElement()
              ..mount(null)
              ..layout(BoxConstraints.tight(const Size(6, 4)))
              ..paint(hostCanvas, const Offset(4, 2));
        addTearDown(element.unmount);

        // Inside TerminalView bounds (4..9, 2..5) resolves childA image; outside resolves host global!
        expect(
          hostCanvas.lookupKittyImage(4, 2, 1)?.rgbaPixels,
          equals(childPixels),
        );
        expect(
          hostCanvas.lookupKittyImage(0, 0, 1)?.rgbaPixels,
          equals(hostImg.rgbaPixels),
        );

        // Lowercase a=d,d=a clears placements on screen while preserving stored image data.
        final replies = <String>[];
        childA.onReply = replies.add;
        childA.writeString('\x1b_Ga=d,d=a,i=1\x1b\\');
        expect(replies, isEmpty);
        expect(childA.buffer.getCharacter(0, 0), equals(' '));
        expect(childA.imageRegistry.lookupImage(1), isNotNull);

        // Uppercase a=d,d=A frees scoped image data without touching host global registry.
        childA.writeString('\x1b_Ga=d,d=A\x1b\\');
        expect(replies, isEmpty);
        expect(childA.imageRegistry.lookupImage(1), isNull);
        expect(
          KittyImageRegistry.lookup(1)?.rgbaPixels,
          equals(hostImg.rgbaPixels),
        );

        // reset() and dispose() clear scoped imageRegistry.
        childB.writeString('\x1b_Gi=7,s=1,v=1,a=t,f=32;$b64\x1b\\');
        expect(childB.imageRegistry.lookupImage(7), isNotNull);
        childB.reset();
        expect(childB.imageRegistry.lookupImage(7), isNull);

        childB.writeString('\x1b_Gi=8,s=1,v=1,a=t,f=32;$b64\x1b\\');
        childB.dispose();
        expect(childB.imageRegistry.lookupImage(8), isNull);
      },
    );

    test(
      'Transmits RGB24 image normalized to format 32 and derives default c/r from pixel size',
      () {
        final replies = <String>[];
        final terminal = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: replies.add,
        );

        // 16x32 RGB24 image -> default gridCols=2, gridRows=2, normalized format=32
        final rgbBytes = Uint8List(16 * 32 * 3);
        rgbBytes.setRange(0, 6, const [255, 0, 0, 0, 255, 0]);
        final b64 = base64Encode(rgbBytes);

        terminal.write(
          utf8.encode('\x1b_Gi=101,s=16,v=32,a=t,f=24;$b64\x1b\\'),
        );
        expect(replies, contains('\x1b_Gi=101;OK\x1b\\'));

        final registered = terminal.imageRegistry.lookupImage(101);
        expect(registered, isNotNull);
        expect(registered!.format, equals(KittyImageData.formatRgb24));
        expect(registered.pixelWidth, equals(16));
        expect(registered.pixelHeight, equals(32));
        expect(registered.gridCols, equals(2));
        expect(registered.gridRows, equals(2));
        expect(
          registered.rgbaPixels.sublist(0, 6),
          equals([255, 0, 0, 0, 255, 0]),
        );
        expect(
          registered.toRgba32Bytes()!.sublist(0, 8),
          equals([255, 0, 0, 255, 0, 255, 0, 255]),
        );
      },
    );

    test(
      'Chunked KittyImageData.toApcSequence + U=1 updates registered 4x2 grid dimensions',
      () {
        final terminal = VirtualTerminal(width: 10, height: 6);
        final src = KittyImageData(
          imageId: 55,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: Uint8List.fromList(
            List<int>.generate(64, (i) => i & 0xFF),
          ),
          gridCols: 4,
          gridRows: 2,
        );

        final apcSeq = src.toApcSequence(chunkSize: 16, compress: true);
        terminal.writeString(apcSeq);

        final registered = terminal.imageRegistry.lookupImage(55);
        expect(registered, isNotNull);
        expect(registered!.gridCols, equals(4));
        expect(registered.gridRows, equals(2));
        expect(registered.rgbaPixels, equals(src.rgbaPixels));
      },
    );

    test(
      'Chunked a=T defers placement until m=0 and preserves first-chunk metadata',
      () {
        final replies = <String>[];
        final terminal = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: replies.add,
        );

        final rgba = Uint8List.fromList(List<int>.filled(4 * 4, 200));
        final b64 = base64Encode(rgba);
        final mid = b64.length ~/ 2;

        terminal.writeString(
          '\x1b_Ga=T,i=202,s=2,v=2,f=32,c=3,r=2,m=1;${b64.substring(0, mid)}\x1b\\',
        );
        // Must NOT place or reply on m=1!
        expect(terminal.buffer.getCharacter(0, 0), equals(' '));
        expect(terminal.cursorX, equals(0));
        expect(replies, isEmpty);

        terminal.writeString('\x1b_Gm=0;${b64.substring(mid)}\x1b\\');
        expect(replies, equals(['\x1b_Gi=202;OK\x1b\\']));
        expect(terminal.cursorX, equals(3));
        for (var r = 0; r < 2; r++) {
          for (var c = 0; c < 3; c++) {
            expect(
              terminal.buffer.getCharacter(c, r),
              equals(kittyPlaceholderCell(r, c)),
            );
          }
        }
      },
    );

    test(
      'Supports f=100 PNG IHDR dimension extraction and rejects invalid PNGs',
      () {
        final replies = <String>[];
        final terminal = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: replies.add,
        );

        final png = _minimalPngBytes(24, 32);
        final b64 = base64Encode(png);
        terminal.writeString('\x1b_Gi=301,a=t,f=100;$b64\x1b\\');

        final registered = terminal.imageRegistry.lookupImage(301);
        expect(registered, isNotNull);
        expect(registered!.format, equals(100));
        expect(registered.pixelWidth, equals(24));
        expect(registered.pixelHeight, equals(32));
        expect(registered.gridCols, equals(3));
        expect(registered.gridRows, equals(2));

        replies.clear();
        final badPng = base64Encode(Uint8List.fromList([1, 2, 3, 4]));
        terminal.writeString('\x1b_Gi=302,a=t,f=100,q=1;$badPng\x1b\\');
        expect(terminal.imageRegistry.lookupImage(302), isNull);
        expect(replies, equals(['\x1b_Gi=302;EINVAL:invalid payload\x1b\\']));

        // Reject PNG decompression bomb with oversized IHDR even if s=1,v=1 are small!
        replies.clear();
        final bombPng = base64Encode(_minimalPngBytes(20000, 20000));
        terminal.writeString(
          '\x1b_Gi=303,s=1,v=1,a=t,f=100,q=1;$bombPng\x1b\\',
        );
        expect(terminal.imageRegistry.lookupImage(303), isNull);
        expect(replies, equals(['\x1b_Gi=303;EINVAL:invalid payload\x1b\\']));

        // Reject explicit s=/v= that disagree with valid PNG IHDR dimensions!
        replies.clear();
        terminal.writeString('\x1b_Gi=304,s=8,v=8,a=t,f=100,q=1;$b64\x1b\\');
        expect(terminal.imageRegistry.lookupImage(304), isNull);
        expect(replies, equals(['\x1b_Gi=304;EINVAL:invalid payload\x1b\\']));
      },
    );

    test(
      'Ignores X/Y pixel offsets as cell coords and encodes 32-bit imageId MSB',
      () {
        final terminal = VirtualTerminal(width: 10, height: 5);
        final b64 = base64Encode(Uint8List.fromList([1, 2, 3, 255]));
        const id32 = 0x12345678;

        terminal.writeString('\x1b[2;3H'); // cursor at col=2, row=1
        terminal.writeString(
          '\x1b_Gi=$id32,s=1,v=1,a=T,f=32,c=2,r=1,X=7,Y=9;$b64\x1b\\',
        );

        // Must start at cursor (2, 1), NOT (7, 9), and encode MSB 0x12!
        expect(
          terminal.buffer.getCharacter(2, 1),
          equals(kittyPlaceholderCell(0, 0, imageIdMsb: 0x12)),
        );
        expect(terminal.buffer.getForeground(2, 1), equals(0xFF345678));
        expect(terminal.buffer.getCharacter(7, 4), equals(' '));

        // Direct placement without explicit i= (auto-assigned 0x80000001, MSB = 128)
        // must encode MSB = 128 without clamping and resolve in imageRegistry!
        terminal.writeString('\x1b[4;1H'); // cursor at col=0, row=3
        terminal.writeString('\x1b_Gs=1,v=1,a=T,f=32,c=1,r=1;$b64\x1b\\');
        final autoCell = terminal.buffer.getCharacter(0, 3);
        final parsed = parseKittyPlaceholderCell(autoCell);
        expect(parsed, equals((row: 0, col: 0, imageIdMsb: 0x80)));
        final low24 = terminal.buffer.getForeground(0, 3) & 0xFFFFFF;
        final fullId = ((parsed!.imageIdMsb! & 0xFF) << 24) | low24;
        expect(fullId, equals(0x80000001));
        expect(terminal.imageRegistry.lookupImage(fullId), isNotNull);
      },
    );

    test(
      'Enforces DoS bounds on dimensions, truncated buffers, pending uploads, and zlib bombs',
      () {
        final replies = <String>[];
        final terminal = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: replies.add,
        );

        // 1. Oversized dimensions (> 8192) rejected before allocation.
        final tiny = base64Encode(Uint8List(4));
        terminal.writeString('\x1b_Gi=401,s=9000,v=1,a=t,f=32;$tiny\x1b\\');
        expect(
          replies.last,
          equals('\x1b_Gi=401;EINVAL:invalid payload\x1b\\'),
        );

        // 2. Truncated RGBA32 payload rejected with EINVAL (unless q=2).
        terminal.writeString('\x1b_Gi=402,s=4,v=4,a=t,f=32;$tiny\x1b\\');
        expect(
          replies.last,
          equals('\x1b_Gi=402;EINVAL:invalid payload\x1b\\'),
        );

        replies.clear();
        terminal.writeString('\x1b_Gi=403,s=4,v=4,a=t,f=32,q=2;$tiny\x1b\\');
        expect(replies, isEmpty);

        // 3. Concurrent pending uploads capped at 16 (oldest evicted).
        final validBytes = base64Encode(Uint8List(4));
        for (var id = 500; id < 520; id++) {
          terminal.writeString(
            '\x1b_Gi=$id,s=1,v=1,a=t,f=32,m=1;${validBytes.substring(0, 4)}\x1b\\',
          );
        }
        // Upload 500 was evicted; upload 519 still completes cleanly.
        terminal.writeString(
          '\x1b_Gi=519,m=0;${validBytes.substring(4)}\x1b\\',
        );
        expect(terminal.imageRegistry.lookupImage(519), isNotNull);
        expect(terminal.imageRegistry.lookupImage(500), isNull);

        // 4. Zlib bomb exceeding 64 MiB inflated output aborts immediately with EFBIG.
        replies.clear();
        final bombCompressed = zlib.encode(Uint8List(64 * 1024 * 1024 + 64));
        final bombB64 = base64Encode(bombCompressed);
        terminal.writeString(
          '\x1b_Gi=600,s=2048,v=2048,a=t,f=32,o=z;$bombB64\x1b\\',
        );
        expect(terminal.imageRegistry.lookupImage(600), isNull);
        expect(replies, equals(['\x1b_Gi=600;EFBIG:payload too large\x1b\\']));
      },
    );

    test(
      'imageRegistryRevision increments on upload, overwrite, delete, and reset while bumping version on overwrite',
      () {
        final terminal = VirtualTerminal(width: 10, height: 5);
        expect(terminal.imageRegistryRevision, equals(0));

        // Query alone does not mutate registry revision.
        terminal.writeString('\x1b_Gi=1,s=1,v=1,a=q,f=32;AAAA\x1b\\');
        expect(terminal.imageRegistryRevision, equals(0));

        final px1 = base64Encode(Uint8List.fromList([255, 0, 0, 255]));
        terminal.writeString('\x1b_Gi=7,s=1,v=1,a=t,f=32;$px1\x1b\\');
        final revAfterUpload = terminal.imageRegistryRevision;
        expect(revAfterUpload, greaterThan(0));
        expect(terminal.imageRegistry.lookupImage(7)?.version, equals(0));

        // Overwriting same imageId bumps both imageRegistryRevision and image version.
        final px2 = base64Encode(Uint8List.fromList([0, 255, 0, 255]));
        terminal.writeString('\x1b_Gi=7,s=1,v=1,a=t,f=32;$px2\x1b\\');
        expect(terminal.imageRegistryRevision, greaterThan(revAfterUpload));
        expect(terminal.imageRegistry.lookupImage(7)?.version, equals(1));

        final revBeforeDelete = terminal.imageRegistryRevision;
        terminal.writeString('\x1b_Ga=d,d=I,i=7\x1b\\');
        expect(terminal.imageRegistryRevision, greaterThan(revBeforeDelete));
        expect(terminal.imageRegistry.lookupImage(7), isNull);

        final revBeforeReset = terminal.imageRegistryRevision;
        terminal.reset();
        expect(terminal.imageRegistryRevision, greaterThan(revBeforeReset));
      },
    );

    test(
      'Reassembles chunk-split U+10EEEE combining diacritics across write/writeString boundaries',
      () {
        final terminal = VirtualTerminal(width: 6, height: 3);

        // 1. Split after base U+10EEEE, after row diacritic, and after col diacritic (with 32-bit MSB 0x42 -> 0x065A).
        final full32 = kittyPlaceholderCell(2, 3, imageIdMsb: 0x42);
        final u10eeee = full32.substring(0, 2);
        final rowMark = full32.substring(2, 3);
        final colMark = full32.substring(3, 4);
        final msbMark = full32.substring(4, 5);

        terminal.write(utf8.encode(u10eeee));
        expect(terminal.cursorX, equals(1));
        expect(terminal.cursorY, equals(0));

        terminal.write(utf8.encode(rowMark));
        expect(terminal.cursorX, equals(1));

        terminal.writeString(colMark);
        expect(terminal.cursorX, equals(1));

        terminal.write(utf8.encode(msbMark));
        expect(terminal.cursorX, equals(1));
        expect(terminal.cursorY, equals(0));
        expect(terminal.buffer.getCharacter(0, 0), equals(full32));
        expect(
          Modifier.has(
            terminal.buffer.getModifiers(0, 0),
            Modifier.kittyPlaceholder,
          ),
          isTrue,
        );
        expect(
          parseKittyPlaceholderCell(terminal.buffer.getCharacter(0, 0)),
          equals((row: 2, col: 3, imageIdMsb: 0x42)),
        );

        // 2. CSI Ps b (REP) repeats the merged multi-chunk grapheme cluster.
        terminal.writeString('\x1b[2b');
        expect(terminal.cursorX, equals(3));
        expect(terminal.buffer.getCharacter(1, 0), equals(full32));
        expect(terminal.buffer.getCharacter(2, 0), equals(full32));

        // 3. Split at right margin (width - 1) on the bottom row must merge onto (width - 1, height - 1)
        //    without triggering premature line wrap or scroll.
        terminal.writeString('\x1b[3;6H'); // 1-based row=3, col=6 -> (5, 2)
        terminal.writeString(u10eeee);
        expect(terminal.cursorX, equals(6)); // pending wrap
        expect(terminal.cursorY, equals(2));
        terminal.writeString('$rowMark$colMark$msbMark');
        expect(terminal.cursorX, equals(6)); // still pending wrap, no scroll
        expect(terminal.cursorY, equals(2));
        expect(terminal.buffer.getCharacter(5, 2), equals(full32));
        expect(terminal.scrollback.totalLines, equals(0));

        // 4. Standalone combining mark after CSI cursor move is dropped without shifting columns.
        terminal.writeString('\x1b[2;2H'); // (1, 1)
        terminal.writeString(rowMark);
        expect(terminal.cursorX, equals(1));
        expect(terminal.cursorY, equals(1));
        expect(terminal.buffer.getCharacter(1, 1), equals(' '));

        // 5. Bounded DoS cap (<= 32 UTF-16 code units) drops excess combining marks cleanly.
        terminal.writeString('\x1b[2;1H'); // (0, 1)
        terminal.writeString('A');
        for (var i = 0; i < 40; i++) {
          terminal.writeString('\u{0305}');
        }
        expect(terminal.cursorX, equals(1));
        expect(terminal.buffer.getCharacter(0, 1).length, equals(32));

        // 6. All 297 Kitty placeholder diacritics report graphemeWidth == 0.
        for (final cp in kittyDiacritics) {
          expect(graphemeWidth(String.fromCharCode(cp)), equals(0));
        }

        // 7. Narrow-to-wide promotion when '\uFE0F' arrives in the next chunk.
        terminal.writeString('\x1b[3;1H'); // (0, 2)
        terminal.writeString('\u{2764}');
        expect(terminal.cursorX, equals(1));
        expect(terminal.buffer.getCharacter(0, 2), equals('\u{2764}'));
        terminal.writeString('\u{FE0F}');
        expect(terminal.cursorX, equals(2));
        expect(terminal.buffer.getCharacter(0, 2), equals('\u{2764}\u{FE0F}'));
        expect(terminal.buffer.getCharacter(1, 2), equals(''));

        // 8. Standalone U+00AD / U+FFF9 advance cursorX by 1 without merging.
        terminal.writeString('\x1b[2;1H'); // (0, 1)
        terminal.writeString('X');
        terminal.writeString('\u{00AD}');
        expect(terminal.cursorX, equals(2));
        expect(terminal.buffer.getCharacter(0, 1), equals('X'));
        expect(terminal.buffer.getCharacter(1, 1), equals('\u{00AD}'));
        terminal.writeString('\u{FFF9}');
        expect(terminal.cursorX, equals(3));
        expect(terminal.buffer.getCharacter(2, 1), equals('\u{FFF9}'));

        // 9. Single-chunk combining flood is capped at 32 UTF-16 code units.
        terminal.writeString('\x1b[1;1H');
        terminal.writeString('A${'\u{0305}' * 40}');
        expect(terminal.buffer.getCharacter(0, 0).length, equals(32));
      },
    );

    test(
      'Promotes chunk-split right-margin wide emoji cleanly under !DECAWM, DECAWM+IRM, and repeated resize()',
      () {
        // !DECAWM: blanks (width-1, y) including aux metadata and drops wide promotion.
        final noWrap = VirtualTerminal(width: 4, height: 2);
        noWrap.writeString('\x1b[?7l'); // disable auto-wrap
        noWrap.writeString(
          '\x1b[1;4H\x1b]8;;https://dart.dev\x07\x1b[58:2::1:2:3m\u{2764}',
        );
        noWrap.writeString('\u{FE0F}');
        noWrap.writeString('\x1b]8;;\x07');
        expect(noWrap.buffer.getCharacter(3, 0), equals(' '));
        expect(noWrap.buffer.getUri(3, 0), isNull);
        expect(noWrap.buffer.getUnderlineColor(3, 0), equals(0));
        expect(noWrap.cursorY, equals(0));

        // DECAWM + IRM: blanks (width-1, y), wraps, and inserts 2 cells on next row.
        final irm = VirtualTerminal(width: 4, height: 2);
        irm.writeString('\x1b[4h'); // enable IRM
        irm.writeString('\x1b[2;1HAB');
        irm.writeString(
          '\x1b[1;4H\x1b]8;;https://dart.dev\x07\x1b[58:2::1:2:3m\u{2764}',
        );
        irm.writeString('\u{FE0F}');
        expect(irm.buffer.getCharacter(3, 0), equals(' '));
        expect(irm.buffer.getUri(3, 0), isNull);
        expect(irm.buffer.getUnderlineColor(3, 0), equals(0));
        expect(irm.buffer.getCharacter(0, 1), equals('\u{2764}\u{FE0F}'));
        expect(irm.buffer.getCharacter(1, 1), equals(''));
        expect(irm.buffer.getCharacter(2, 1), equals('A'));
        expect(irm.buffer.getCharacter(3, 1), equals('B'));

        // Repeated terminal.resize() shrinks/grows preserve Kitty lookup and clip bounds.
        final b64 = base64Encode(Uint8List.fromList([1, 2, 3, 255]));
        irm.writeString(
          '\x1b[1;1H\x1b_Gi=77,s=1,v=1,a=T,f=32,c=1,r=1;$b64\x1b\\',
        );
        irm.resize(2, 1);
        irm.resize(6, 3);
        irm.resize(4, 2);
        expect(irm.buffer.lookupKittyImage(0, 0, 77), isNotNull);
        expect(
          identical(irm.buffer.lookupKittyRegistry(3, 1), irm.imageRegistry),
          isTrue,
        );
        expect(
          identical(
            irm.buffer.lookupKittyRegistry(5, 2),
            KittyImageRegistry.global,
          ),
          isTrue,
        );
      },
    );

    test(
      'Bare a=d / d=a and d=i clear placements without freeing image data for subsequent a=p, while d=A / d=I free data',
      () {
        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: replies.add,
          allowLocalKittyMedia: true,
        );
        final pxB64 = base64Encode(Uint8List.fromList([255, 0, 0, 255]));

        // Transmit image 1 and 2 (separate transmit + place flow).
        vt.writeString('\x1b_Gf=32,s=1,v=1,i=1;$pxB64\x1b\\');
        vt.writeString('\x1b_Gf=32,s=1,v=1,i=2;$pxB64\x1b\\');
        expect(vt.imageRegistry.lookupImage(1), isNotNull);
        expect(vt.imageRegistry.lookupImage(2), isNotNull);

        // Bare a=d (defaults to d=a) clears placements but MUST preserve stored data so a=p succeeds.
        replies.clear();
        vt.writeString('\x1b_Ga=d\x1b\\');
        vt.writeString('\x1b[1;1H\x1b_Ga=p,i=1,c=4,r=2,C=1\x1b\\');
        expect(replies, equals(['\x1b_Gi=1;OK\x1b\\']));
        expect(vt.imageRegistry.lookupImage(1)?.gridCols, equals(4));
        expect(vt.imageRegistry.lookupImage(1)?.gridRows, equals(2));
        expect(
          vt.buffer.getCharacter(0, 0),
          equals(kittyPlaceholderCell(0, 0)),
        );
        expect(
          vt.buffer.getCharacter(3, 1),
          equals(kittyPlaceholderCell(1, 3)),
        );

        // Place image 2 on row 3, then d=i,i=1 clears only image 1's cells and keeps image 1 in registry.
        vt.writeString('\x1b[4;1H\x1b_Ga=p,i=2,c=2,r=1,C=1\x1b\\');
        vt.writeString('\x1b_Ga=d,d=i,i=1\x1b\\');
        expect(vt.buffer.getCharacter(0, 0), equals(' '));
        expect(
          vt.buffer.getCharacter(0, 3),
          equals(kittyPlaceholderCell(0, 0)),
        );
        expect(vt.imageRegistry.lookupImage(1), isNotNull);

        // Uppercase d=I,i=2 clears image 2's cells AND frees its stored data.
        vt.writeString('\x1b_Ga=d,d=I,i=2\x1b\\');
        expect(vt.buffer.getCharacter(0, 3), equals(' '));
        expect(vt.imageRegistry.lookupImage(2), isNull);
        expect(vt.imageRegistry.lookupImage(1), isNotNull);

        // 32-bit imageId (> 0xFFFFFF) direct placement + bare U+10EEEE cells clear all columns on d=i.
        const id32 = 0x12000042;
        vt.writeString('\x1b_Gf=32,s=1,v=1,i=$id32,a=t;$pxB64\x1b\\');
        vt.writeString('\x1b[2;1H\x1b_Ga=p,i=$id32,c=3,r=1,C=1\x1b\\');
        vt.writeString('\x1b_Ga=d,d=i,i=$id32\x1b\\');
        expect(vt.buffer.getCharacter(0, 1), equals(' '));
        expect(vt.buffer.getCharacter(1, 1), equals(' '));
        expect(vt.buffer.getCharacter(2, 1), equals(' '));

        // d=A clears images without aborting unrelated in-flight m=1 uploads.
        final mid = pxB64.length ~/ 2;
        vt.writeString(
          '\x1b_Ga=t,i=90,f=32,s=1,v=1,m=1;${pxB64.substring(0, mid)}\x1b\\',
        );
        vt.writeString('\x1b_Ga=d,d=A\x1b\\');
        expect(vt.imageRegistry.lookupImage(1), isNull);
        vt.writeString('\x1b_Gm=0;${pxB64.substring(mid)}\x1b\\');
        expect(vt.imageRegistry.lookupImage(90), isNotNull);
      },
    );

    test(
      'Supports local temp file (t=t) and Linux POSIX shared memory (t=s) with O=/S= slicing, security checks, and unlink',
      () {
        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: replies.add,
          allowLocalKittyMedia: true,
        );
        final rgba = Uint8List.fromList([10, 20, 30, 255]);

        // 1. t=t temp file with S=0 (protocol default -> read to EOF) unlinks after read.
        final tmpPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-termui-test-$pid.rgba';
        final tmpFile = File(tmpPath)..writeAsBytesSync(rgba);
        addTearDown(() {
          if (tmpFile.existsSync()) tmpFile.deleteSync();
        });
        final tmpB64 = base64Encode(utf8.encode(tmpPath));
        vt.writeString(
          '\x1b_Ga=T,f=32,s=1,v=1,i=81,t=t,S=0,c=2,r=1;$tmpB64\x1b\\',
        );
        expect(replies, contains('\x1b_Gi=81;OK\x1b\\'));
        expect(vt.imageRegistry.lookupImage(81)?.rgbaPixels, equals(rgba));
        expect(tmpFile.existsSync(), isFalse);

        // 2. t=t with O= offset and S= size slices exact bytes.
        replies.clear();
        final padded = Uint8List.fromList([0, 0, ...rgba, 99]);
        final slicePath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-slice-$pid.rgba';
        final sliceFile = File(slicePath)..writeAsBytesSync(padded);
        addTearDown(() {
          if (sliceFile.existsSync()) sliceFile.deleteSync();
        });
        final sliceB64 = base64Encode(utf8.encode(slicePath));
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=83,t=t,O=2,S=4;$sliceB64\x1b\\',
        );
        expect(replies, contains('\x1b_Gi=83;OK\x1b\\'));
        expect(vt.imageRegistry.lookupImage(83)?.rgbaPixels, equals(rgba));
        expect(sliceFile.existsSync(), isFalse);

        // 3. Missing t=t file returns ENOENT; traversal and intermediate symlink return EINVAL.
        replies.clear();
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-missing-$pid.rgba';
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=84,t=t;${base64Encode(utf8.encode(missingPath))}\x1b\\',
        );
        expect(replies, contains(startsWith('\x1b_Gi=84;ENOENT:')));

        final traversalPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol/..\\../etc/passwd';
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=85,t=t;${base64Encode(utf8.encode(traversalPath))}\x1b\\',
        );
        expect(replies, contains(startsWith('\x1b_Gi=85;EINVAL:')));

        if (!Platform.isWindows) {
          final outsideDir = Directory.systemTemp.createTempSync(
            'termui_outside_',
          );
          final outsideSub = Directory('${outsideDir.path}/sub')..createSync();
          final outsideFile = File('${outsideSub.path}/secret.rgba')
            ..writeAsBytesSync(rgba);
          final linkPath =
              '${Directory.systemTemp.path}/tty-graphics-protocol-link-$pid';
          final link = Link(linkPath)..createSync('/etc');
          addTearDown(() {
            if (link.existsSync()) link.deleteSync();
            if (outsideDir.existsSync()) outsideDir.deleteSync(recursive: true);
          });
          // Intermediate symlink pointing outside allowed temp dir must be rejected and NOT deleted.
          final viaLink = '$linkPath/hosts';
          vt.writeString(
            '\x1b_Ga=t,f=32,s=1,v=1,i=86,t=t;${base64Encode(utf8.encode(viaLink))}\x1b\\',
          );
          expect(replies, contains(startsWith('\x1b_Gi=86;EINVAL:')));

          // Direct symlink leaf must also be rejected without deleting target.
          final leafLinkPath =
              '${Directory.systemTemp.path}/tty-graphics-protocol-leaf-$pid.rgba';
          final leafLink = Link(leafLinkPath)..createSync(outsideFile.path);
          addTearDown(() {
            if (leafLink.existsSync()) leafLink.deleteSync();
          });
          vt.writeString(
            '\x1b_Ga=t,f=32,s=1,v=1,i=87,t=t;${base64Encode(utf8.encode(leafLinkPath))}\x1b\\',
          );
          expect(replies, contains(startsWith('\x1b_Gi=87;EINVAL:')));
          expect(outsideFile.existsSync(), isTrue);
        }

        // 4. t=s POSIX shared memory on Linux (/dev/shm/<name>).
        if (Platform.isLinux && Directory('/dev/shm').existsSync()) {
          replies.clear();
          final shmName = '/termui-kitty-test-$pid';
          final shmFile = File('/dev/shm/termui-kitty-test-$pid')
            ..writeAsBytesSync(rgba);
          addTearDown(() {
            if (shmFile.existsSync()) shmFile.deleteSync();
          });
          final shmB64 = base64Encode(utf8.encode(shmName));
          vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=82,t=s;$shmB64\x1b\\');
          expect(replies, contains('\x1b_Gi=82;OK\x1b\\'));
          expect(vt.imageRegistry.lookupImage(82)?.rgbaPixels, equals(rgba));
          expect(shmFile.existsSync(), isFalse);
        }
      },
    );

    test(
      'Supports repeated metadata on m= continuation, p= placements, I= image numbers, d=r/R, single-axis c=, 4K PNGs, and unknown a= errors',
      () {
        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          cellPixelWidth: 8,
          cellPixelHeight: 16,
          onReply: replies.add,
        );
        final rgba = Uint8List.fromList([11, 22, 33, 255]);
        final b64 = base64Encode(rgba);
        final mid = b64.length ~/ 2;

        // 1. Continuation chunk repeating metadata (f=32,t=d,p=5) must NOT abort upload.
        vt.writeString(
          '\x1b_Ga=t,i=110,p=5,f=32,s=1,v=1,t=d,m=1;${b64.substring(0, mid)}\x1b\\',
        );
        vt.writeString(
          '\x1b_Gi=110,p=5,f=32,t=d,m=0;${b64.substring(mid)}\x1b\\',
        );
        expect(replies, contains('\x1b_Gi=110,p=5;OK\x1b\\'));
        expect(vt.imageRegistry.lookupImage(110)?.rgbaPixels, equals(rgba));

        // 2. Placement ID p= in a=p reply and selective d=I,i=,p= deletion.
        replies.clear();
        vt.writeString('\x1b_Ga=p,i=110,p=1,c=2,r=1,C=1\x1b\\');
        vt.writeString('\x1b_Ga=p,i=110,p=2,c=2,r=1,C=1\x1b\\');
        expect(replies, contains('\x1b_Gi=110,p=1;OK\x1b\\'));
        expect(replies, contains('\x1b_Gi=110,p=2;OK\x1b\\'));
        // Deleting only p=1 must keep image 110 because p=2 still exists.
        vt.writeString('\x1b_Ga=d,d=I,i=110,p=1\x1b\\');
        expect(vt.imageRegistry.lookupImage(110), isNotNull);
        // Deleting p=2 leaves 0 placements -> image 110 is freed.
        vt.writeString('\x1b_Ga=d,d=I,i=110,p=2\x1b\\');
        expect(vt.imageRegistry.lookupImage(110), isNull);

        // 3. I= image number: replies i=<auto>,I=7;OK, supports a=p,I=7 and d=N,I=7.
        replies.clear();
        vt.writeString('\x1b_Ga=t,I=7,f=32,s=1,v=1;$b64\x1b\\');
        expect(replies.single, matches(RegExp(r'^\x1b_Gi=\d+,I=7;OK\x1b\\$')));
        replies.clear();
        vt.writeString('\x1b_Ga=p,I=7,c=2,r=1,C=1\x1b\\');
        expect(replies.single, matches(RegExp(r'^\x1b_Gi=\d+,I=7;OK\x1b\\$')));
        vt.writeString('\x1b_Ga=d,d=N,I=7\x1b\\');
        replies.clear();
        vt.writeString('\x1b_Ga=p,I=7,c=2,r=1,C=1\x1b\\');
        expect(replies, contains('\x1b_GI=7;ENOENT:image not found\x1b\\'));

        // Specifying both i= and I= returns EINVAL.
        replies.clear();
        vt.writeString('\x1b_Ga=t,i=111,I=8,f=32,s=1,v=1;$b64\x1b\\');
        expect(
          replies,
          contains(startsWith('\x1b_Gi=111,I=8;EINVAL:cannot specify both')),
        );

        // 4. Single-axis c= preserves aspect ratio using cell pixel size (8x16).
        final png1000 = base64Encode(_minimalPngBytes(1000, 1000));
        vt.writeString('\x1b_Ga=t,i=120,f=100,c=20;$png1000\x1b\\');
        expect(vt.imageRegistry.lookupImage(120)?.gridCols, equals(20));
        expect(vt.imageRegistry.lookupImage(120)?.gridRows, equals(10));

        // 5. 4K PNG (3840x2160 = 8.3 MP) is accepted under raised 16 MP cap.
        final png4k = base64Encode(_minimalPngBytes(3840, 2160));
        vt.writeString('\x1b_Ga=t,i=121,f=100;$png4k\x1b\\');
        expect(vt.imageRegistry.lookupImage(121)?.pixelWidth, equals(3840));
        expect(vt.imageRegistry.lookupImage(121)?.pixelHeight, equals(2160));

        // 6. d=R range delete removes ids 120..121.
        vt.writeString('\x1b_Ga=d,d=R,x=120,y=121\x1b\\');
        expect(vt.imageRegistry.lookupImage(120), isNull);
        expect(vt.imageRegistry.lookupImage(121), isNull);

        // 7. d=a preserves U=1 virtual placements and their placeholder text cells.
        vt.writeString('\x1b_Ga=T,U=1,i=130,f=32,s=1,v=1,c=2,r=1;$b64\x1b\\');
        vt.writeString(
          '\x1b[1;1H\x1b[38;2;0;0;130m${kittyPlaceholderCell(0, 0)}$kittyPlaceholderChar\x1b[39m',
        );
        vt.writeString('\x1b_Ga=d,d=a\x1b\\');
        expect(vt.imageRegistry.lookupImage(130), isNotNull);
        expect(
          vt.buffer.getCharacter(0, 0),
          equals(kittyPlaceholderCell(0, 0)),
        );

        // 8. Unsupported action replies EINVAL:unsupported action.
        replies.clear();
        vt.writeString('\x1b_Ga=x,i=140;$b64\x1b\\');
        expect(
          replies,
          equals(['\x1b_Gi=140;EINVAL:unsupported action\x1b\\']),
        );
      },
    );

    test(
      'normalizeMacosShmName enforces leading slash, path safety, IPC blocklist, and 30-byte PSHMNAMLEN cap',
      () {
        expect(normalizeMacosShmName('/peng-123-1'), equals('/peng-123-1'));
        expect(normalizeMacosShmName('peng-123-1'), equals('/peng-123-1'));
        expect(normalizeMacosShmName('/icat-ABC123'), equals('/icat-ABC123'));
        expect(normalizeMacosShmName(''), isNull);
        expect(normalizeMacosShmName('/'), isNull);
        expect(normalizeMacosShmName('.'), isNull);
        expect(normalizeMacosShmName('..'), isNull);
        expect(normalizeMacosShmName('/.hidden-shm'), isNull);
        expect(normalizeMacosShmName('/sem.my-lock'), isNull);
        expect(normalizeMacosShmName('/org.chromium.Chromium.abc'), isNull);
        expect(normalizeMacosShmName('/pulse-shm-12345'), isNull);
        expect(normalizeMacosShmName('/org.mozilla.ipc.99'), isNull);
        expect(normalizeMacosShmName('/PostgreSQL.1234'), isNull);
        expect(normalizeMacosShmName('/foo/bar'), isNull);
        expect(normalizeMacosShmName(r'/foo\bar'), isNull);
        expect(normalizeMacosShmName('/foo\x00bar'), isNull);
        expect(normalizeMacosShmName('/${'a' * 29}'), equals('/${'a' * 29}'));
        expect(normalizeMacosShmName('/${'a' * 30}'), isNull);
      },
    );

    test(
      'Local media (t=t/t=s) is disabled by default and preserves files on a=q or read errors',
      () {
        final rgba = Uint8List.fromList([1, 2, 3, 255]);
        final tmpPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-keep-$pid.rgba';
        final tmpFile = File(tmpPath)..writeAsBytesSync(rgba);
        addTearDown(() {
          if (tmpFile.existsSync()) tmpFile.deleteSync();
        });
        final tmpB64 = base64Encode(utf8.encode(tmpPath));
        final shmB64 = base64Encode(utf8.encode('/termui-disabled-$pid'));

        // 1. Default VirtualTerminal rejects t=t and t=s without unlinking.
        final defaultReplies = <String>[];
        final defaultVt = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: defaultReplies.add,
        );
        defaultVt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=201,t=t;$tmpB64\x1b\\');
        defaultVt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=202,t=s;$shmB64\x1b\\');
        expect(
          defaultReplies,
          equals([
            '\x1b_Gi=201;EINVAL:unsupported transmission medium\x1b\\',
            '\x1b_Gi=202;EINVAL:unsupported transmission medium\x1b\\',
          ]),
        );
        expect(tmpFile.existsSync(), isTrue);

        // 2. With allowLocalKittyMedia: true, a=q probe and O= error do NOT unlink.
        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: replies.add,
          allowLocalKittyMedia: true,
        );
        vt.writeString('\x1b_Ga=q,f=32,s=1,v=1,i=203,t=t;$tmpB64\x1b\\');
        expect(replies.last, equals('\x1b_Gi=203;OK\x1b\\'));
        expect(tmpFile.existsSync(), isTrue);

        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=204,t=t,O=999999;$tmpB64\x1b\\',
        );
        expect(replies.last, startsWith('\x1b_Gi=204;EINVAL:'));
        expect(tmpFile.existsSync(), isTrue);

        // 3. UNC (including mixed-slash) and relative paths are rejected with EINVAL.
        for (final badPath in const [
          r'\\host\share\tty-graphics-protocol.rgba',
          '//host/share/tty-graphics-protocol.rgba',
          r'\/host/share/tty-graphics-protocol.rgba',
          r'/\host\share\tty-graphics-protocol.rgba',
          'tty-graphics-protocol-relative.rgba',
        ]) {
          replies.clear();
          final b64 = base64Encode(utf8.encode(badPath));
          vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=205,t=t;$b64\x1b\\');
          expect(
            replies.single,
            startsWith('\x1b_Gi=205;EINVAL:'),
            reason: 'Expected EINVAL for $badPath',
          );
        }
      },
    );

    test(
      'Resets stale m=1 uploads on conflicting metadata and preserves chunked I= continuations',
      () {
        final replies = <String>[];
        final vt = VirtualTerminal(width: 10, height: 5, onReply: replies.add);
        final rgba = Uint8List.fromList([7, 8, 9, 255]);
        final b64 = base64Encode(rgba);
        final mid = b64.length ~/ 2;

        // 1. Aborted 2x2 m=1 upload on i=50 is replaced cleanly by a new 1x1 m=1 upload.
        vt.writeString(
          '\x1b_Ga=t,i=50,f=32,s=2,v=2,m=1;${b64.substring(0, mid)}\x1b\\',
        );
        vt.writeString(
          '\x1b_Ga=t,i=50,f=32,s=1,v=1,m=1;${b64.substring(0, mid)}\x1b\\',
        );
        vt.writeString('\x1b_Gi=50,m=0;${b64.substring(mid)}\x1b\\');
        expect(replies, contains('\x1b_Gi=50;OK\x1b\\'));
        expect(vt.imageRegistry.lookupImage(50)?.pixelWidth, equals(1));
        expect(vt.imageRegistry.lookupImage(50)?.rgbaPixels, equals(rgba));

        // 2. Aborted a=q,m=1 on i=51 does NOT hijack a subsequent implicit a=t,m=0 upload.
        replies.clear();
        vt.writeString('\x1b_Ga=q,i=51,f=32,s=1,v=1,m=1;AAAA\x1b\\');
        vt.writeString('\x1b_Gi=51,f=32,s=1,v=1,m=0;$b64\x1b\\');
        expect(replies, contains('\x1b_Gi=51;OK\x1b\\'));
        expect(vt.imageRegistry.lookupImage(51)?.rgbaPixels, equals(rgba));

        // 3. Chunked I=7 upload repeating f=32,t=d on m=0 completes cleanly.
        replies.clear();
        vt.writeString(
          '\x1b_Ga=t,I=7,f=32,s=1,v=1,t=d,m=1;${b64.substring(0, mid)}\x1b\\',
        );
        vt.writeString('\x1b_GI=7,f=32,t=d,m=0;${b64.substring(mid)}\x1b\\');
        expect(replies.single, matches(RegExp(r'^\x1b_Gi=\d+,I=7;OK\x1b\\$')));
      },
    );

    test(
      'Tracks selective placementId clearing, multi-placement sizing, mixed U=1/direct d=a, and 32-bit continuation cells',
      () {
        final vt = VirtualTerminal(width: 10, height: 6);
        final b64 = base64Encode(Uint8List.fromList([50, 60, 70, 255]));

        // 1. Two placements (p=1 at row 0 with c=4,r=2; p=2 at row 3 with c=2,r=1).
        vt.writeString('\x1b_Ga=t,i=160,f=32,s=1,v=1,c=4,r=2;$b64\x1b\\');
        vt.writeString('\x1b[1;1H\x1b_Ga=p,i=160,p=1,c=4,r=2,C=1\x1b\\');
        vt.writeString('\x1b[4;1H\x1b_Ga=p,i=160,p=2,c=2,r=1,C=1\x1b\\');
        // Second placement must not shrink the stored image's gridCols/gridRows.
        expect(vt.imageRegistry.lookupImage(160)?.gridCols, equals(4));
        expect(vt.imageRegistry.lookupImage(160)?.gridRows, equals(2));

        // Deleting only p=1 clears row 0..1 while keeping p=2 on row 3.
        vt.writeString('\x1b_Ga=d,d=i,i=160,p=1\x1b\\');
        expect(vt.buffer.getCharacter(0, 0), equals(' '));
        expect(vt.buffer.getCharacter(3, 1), equals(' '));
        expect(
          vt.buffer.getCharacter(0, 3),
          equals(kittyPlaceholderCell(0, 0)),
        );
        expect(
          vt.buffer.getCharacter(1, 3),
          equals(kittyPlaceholderCell(0, 1)),
        );

        // 2. Mixed U=1 (p=1 with SGR 58) and direct (p=0 default + p=1) on the same imageId:
        // d=a clears both direct placements without wiping U=1 cells.
        vt.writeString(
          '\x1b_Ga=T,U=1,i=161,p=1,f=32,s=1,v=1,c=2,r=1;$b64\x1b\\',
        );
        vt.writeString(
          '\x1b[1;1H\x1b[38;2;0;0;161;58;2;0;0;1m'
          '${kittyPlaceholderCell(0, 0)}$kittyPlaceholderChar\x1b[39;59m',
        );
        vt.writeString('\x1b[2;1H\x1b_Ga=p,i=161,c=2,r=1,C=1\x1b\\');
        vt.writeString('\x1b[3;1H\x1b_Ga=p,i=161,p=1,c=2,r=1,C=1\x1b\\');
        vt.writeString('\x1b_Ga=d,d=a\x1b\\');
        expect(
          vt.buffer.getCharacter(0, 0),
          equals(kittyPlaceholderCell(0, 0)),
        );
        expect(vt.buffer.getCharacter(0, 1), equals(' '));
        expect(vt.buffer.getCharacter(1, 1), equals(' '));
        expect(vt.buffer.getCharacter(0, 2), equals(' '));
        expect(vt.buffer.getCharacter(1, 2), equals(' '));

        // 3. Direct 32-bit U+10EEEE row with 1-diacritic and bare continuations clears all 3 cols on d=i.
        const id32 = 0x120000A5;
        vt.writeString('\x1b_Ga=t,i=$id32,f=32,s=1,v=1;$b64\x1b\\');
        vt.writeString(
          '\x1b[5;1H\x1b[38;2;0;0;165m'
          '${kittyPlaceholderCell(0, 0, imageIdMsb: 0x12)}'
          '$kittyPlaceholderChar\u0305'
          '$kittyPlaceholderChar\x1b[39m',
        );
        vt.writeString('\x1b_Ga=d,d=i,i=$id32\x1b\\');
        expect(vt.buffer.getCharacter(0, 4), equals(' '));
        expect(vt.buffer.getCharacter(1, 4), equals(' '));
        expect(vt.buffer.getCharacter(2, 4), equals(' '));
      },
    );

    test(
      'Hardens POSIX local media: non-blocking FIFO rejection, nested openat walk, post-validation unlink, shm IPC blocklist, and allowLocalKittyShm opt-out',
      () {
        final rgba = Uint8List.fromList([11, 22, 33, 255]);
        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: replies.add,
          allowLocalKittyMedia: true,
        );

        // 1. Nested subdirectory inside systemTemp succeeds via openat walk & unlinks.
        final subDir = Directory.systemTemp.createTempSync('kitty-sub-$pid-');
        addTearDown(() {
          if (subDir.existsSync()) subDir.deleteSync(recursive: true);
        });
        final nestedFile = File(
          '${subDir.path}/tty-graphics-protocol-nested-$pid.rgba',
        )..writeAsBytesSync(rgba);
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=210,t=t;'
          '${base64Encode(utf8.encode(nestedFile.path))}\x1b\\',
        );
        expect(replies.last, equals('\x1b_Gi=210;OK\x1b\\'));
        expect(vt.imageRegistry.lookupImage(210)?.rgbaPixels, equals(rgba));
        expect(nestedFile.existsSync(), isFalse);

        // 2. Invalid payload (e.g. non-PNG bytes with f=100) must NOT unlink the file.
        final badPngFile = File(
          '${subDir.path}/tty-graphics-protocol-badpng-$pid.png',
        )..writeAsBytesSync(const [1, 2, 3, 4, 5, 6, 7, 8]);
        replies.clear();
        vt.writeString(
          '\x1b_Ga=t,f=100,i=211,t=t;'
          '${base64Encode(utf8.encode(badPngFile.path))}\x1b\\',
        );
        expect(replies.single, startsWith('\x1b_Gi=211;EINVAL:'));
        expect(badPngFile.existsSync(), isTrue);

        // 3. allowLocalKittyShm: false permits t=t while rejecting t=s.
        final tOnlyReplies = <String>[];
        final tOnlyVt = VirtualTerminal(
          width: 10,
          height: 5,
          onReply: tOnlyReplies.add,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: false,
        );
        final tOnlyFile = File(
          '${subDir.path}/tty-graphics-protocol-tonly-$pid.rgba',
        )..writeAsBytesSync(rgba);
        tOnlyVt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=212,t=t;'
          '${base64Encode(utf8.encode(tOnlyFile.path))}\x1b\\',
        );
        tOnlyVt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=213,t=s;'
          '${base64Encode(utf8.encode('/icat-blocked-$pid'))}\x1b\\',
        );
        expect(
          tOnlyReplies,
          equals([
            '\x1b_Gi=212;OK\x1b\\',
            '\x1b_Gi=213;EINVAL:unsupported transmission medium\x1b\\',
          ]),
        );

        // 4. POSIX FIFO (named pipe) inside temp root is rejected immediately (no hang) and preserved.
        if (Platform.isLinux || Platform.isMacOS) {
          final fifoPath =
              '${subDir.path}/tty-graphics-protocol-fifo-$pid.rgba';
          final mkfifo = Process.runSync('mkfifo', [fifoPath]);
          if (mkfifo.exitCode == 0) {
            replies.clear();
            vt.writeString(
              '\x1b_Ga=t,f=32,s=1,v=1,i=214,t=t;'
              '${base64Encode(utf8.encode(fifoPath))}\x1b\\',
            );
            expect(replies.single, startsWith('\x1b_Gi=214;EINVAL:'));
            expect(
              FileSystemEntity.typeSync(fifoPath, followLinks: false),
              isNot(FileSystemEntityType.notFound),
            );
          }
        }

        // 5. Linux /dev/shm blocks system/browser IPC objects without reading or unlinking them,
        // while still accepting legitimate Kitty clients like kitten icat (/icat-*).
        if (Platform.isLinux && Directory('/dev/shm').existsSync()) {
          final blockedShm = File('/dev/shm/pulse-shm-termui-test-$pid')
            ..writeAsBytesSync(rgba);
          final hiddenShm = File('/dev/shm/.org.chromium.termui-test-$pid')
            ..writeAsBytesSync(rgba);
          final icatShm = File('/dev/shm/icat-termui-test-$pid')
            ..writeAsBytesSync(rgba);
          addTearDown(() {
            for (final f in [blockedShm, hiddenShm, icatShm]) {
              if (f.existsSync()) f.deleteSync();
            }
          });

          replies.clear();
          vt.writeString(
            '\x1b_Ga=t,f=32,s=1,v=1,i=215,t=s;'
            '${base64Encode(utf8.encode('/pulse-shm-termui-test-$pid'))}\x1b\\',
          );
          vt.writeString(
            '\x1b_Ga=t,f=32,s=1,v=1,i=216,t=s;'
            '${base64Encode(utf8.encode('/.org.chromium.termui-test-$pid'))}\x1b\\',
          );
          vt.writeString(
            '\x1b_Ga=t,f=32,s=1,v=1,i=217,t=s;'
            '${base64Encode(utf8.encode('/icat-termui-test-$pid'))}\x1b\\',
          );
          expect(replies[0], startsWith('\x1b_Gi=215;EINVAL:'));
          expect(replies[1], startsWith('\x1b_Gi=216;EINVAL:'));
          expect(replies[2], equals('\x1b_Gi=217;OK\x1b\\'));
          expect(blockedShm.existsSync(), isTrue);
          expect(hiddenShm.existsSync(), isTrue);
          expect(icatShm.existsSync(), isFalse);
          expect(vt.imageRegistry.lookupImage(217)?.rgbaPixels, equals(rgba));
        }
      },
    );

    test(
      'Supports live runtime updates to allowLocalKittyMedia and allowLocalKittyShm on VirtualTerminal and PtyRouter',
      () async {
        final tempFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-live-toggle-$pid.rgba',
        )..writeAsBytesSync(const [1, 2, 3, 4]);
        addTearDown(() {
          if (tempFile.existsSync()) tempFile.deleteSync();
        });
        final tmpB64 = base64Encode(utf8.encode(tempFile.path));

        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 40,
          height: 10,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: false,
          onReply: replies.add,
        );
        expect(vt.allowLocalKittyMedia, isTrue);
        expect(vt.allowLocalKittyShm, isFalse);

        // Enabled -> a=q,t=t succeeds.
        vt.writeString('\x1b_Ga=q,f=32,s=1,v=1,i=301,t=t;$tmpB64\x1b\\');
        expect(replies, equals(['\x1b_Gi=301;OK\x1b\\']));

        // Live toggle off -> subsequent a=q,t=t is immediately rejected.
        replies.clear();
        vt.allowLocalKittyMedia = false;
        expect(vt.allowLocalKittyMedia, isFalse);
        vt.writeString('\x1b_Ga=q,f=32,s=1,v=1,i=302,t=t;$tmpB64\x1b\\');
        expect(
          replies,
          equals(['\x1b_Gi=302;EINVAL:unsupported transmission medium\x1b\\']),
        );

        // Live toggle back on -> succeeds again.
        replies.clear();
        vt.allowLocalKittyMedia = true;
        vt.allowLocalKittyShm = true;
        expect(vt.allowLocalKittyShm, isTrue);
        vt.writeString('\x1b_Ga=q,f=32,s=1,v=1,i=303,t=t;$tmpB64\x1b\\');
        expect(replies, equals(['\x1b_Gi=303;OK\x1b\\']));

        // PtyRouter forwards independent allowLocalKittyMedia and allowLocalKittyShm.
        final router = PtyRouter();
        addTearDown(router.dispose);
        final backend = _FakeRoutedBackend();
        addTearDown(backend.dispose);
        final session = router.createSession(
          backend: backend,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: false,
        );
        expect(session.terminal.allowLocalKittyMedia, isTrue);
        expect(session.terminal.allowLocalKittyShm, isFalse);
      },
    );

    test(
      'Chunked base64 decoder handles whitespace, split == padding, and rejects invalid or post-padding data',
      () {
        final replies = <String>[];
        final vt = VirtualTerminal(width: 10, height: 5, onReply: replies.add);

        // 1. Embedded whitespace + split '==' padding across chunks (1x1 RGB24 = 3 bytes -> 4 base64 chars;
        //    2x1 RGBA32 = 8 bytes -> 12 chars; 1x1 RGBA32 = 4 bytes -> 8 chars; use 1x1 RGB24 + 1 extra?
        //    Actually 1x1 RGBA32 = 4 bytes -> 'AQID/w==' (has '==' padding!)).
        final rgba = Uint8List.fromList([1, 2, 3, 255]);
        final b64 = base64Encode(rgba); // 'AQID/w=='
        expect(b64, equals('AQID/w=='));
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=350,m=1; A Q I \n\x1b\\');
        vt.writeString('\x1b_Gm=1;D / w =\x1b\\');
        vt.writeString('\x1b_Gm=0; = \t\r\n\x1b\\');
        expect(replies.last, equals('\x1b_Gi=350;OK\x1b\\'));
        expect(vt.imageRegistry.lookupImage(350)?.rgbaPixels, equals(rgba));

        // 2. Whitespace-only trailing chunk after '=' padding is accepted.
        replies.clear();
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=351,m=1;AQID/w==\x1b\\');
        vt.writeString('\x1b_Gm=0;  \r\n \x1b\\');
        expect(replies.single, equals('\x1b_Gi=351;OK\x1b\\'));
        expect(vt.imageRegistry.lookupImage(351)?.rgbaPixels, equals(rgba));

        // 3. Non-whitespace data after '=' in a subsequent chunk is rejected.
        replies.clear();
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=352,m=1;AQID/w==\x1b\\');
        vt.writeString('\x1b_Gm=0;AAAA\x1b\\');
        expect(replies.single, startsWith('\x1b_Gi=352;EINVAL:'));

        // 4. Invalid base64 character in a chunk is rejected.
        replies.clear();
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=353,m=1;AQID\x1b\\');
        vt.writeString('\x1b_Gm=0;!!!!\x1b\\');
        expect(replies.single, startsWith('\x1b_Gi=353;EINVAL:'));

        // 5. Length-1 dangling carry on final chunk is rejected.
        replies.clear();
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=354,m=1;AQID\x1b\\');
        vt.writeString('\x1b_Gm=0;A\x1b\\');
        expect(replies.single, startsWith('\x1b_Gi=354;EINVAL:'));

        // 6. Unpadded 2-char carry in finish() normalizes and decodes cleanly.
        replies.clear();
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=355,m=1;AQID\x1b\\');
        vt.writeString('\x1b_Gm=0;/w\x1b\\');
        expect(replies.single, equals('\x1b_Gi=355;OK\x1b\\'));
        expect(vt.imageRegistry.lookupImage(355)?.rgbaPixels, equals(rgba));

        // 7. Malformed 3-char carry with single '=' is rejected.
        replies.clear();
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=356,m=1;AQID\x1b\\');
        vt.writeString('\x1b_Gm=0;/w=\x1b\\');
        expect(replies.single, startsWith('\x1b_Gi=356;EINVAL:'));

        // 8. Same-chunk trailing data after '=' padding is rejected.
        replies.clear();
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=357,m=0;AQID/w==AA\x1b\\');
        expect(replies.single, startsWith('\x1b_Gi=357;EINVAL:'));

        // 9. Trailing data after percent-escaped '%3D%3D' padding is rejected.
        replies.clear();
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=358,m=1;AQID/w%3D%3D\x1b\\');
        vt.writeString('\x1b_Gm=0;AAAA\x1b\\');
        expect(replies.single, startsWith('\x1b_Gi=358;EINVAL:'));
      },
    );

    test(
      'asyncLocalKittyMedia reads t=t off-thread, preserves placements, unlinks file, and rolls back missing files',
      () async {
        final rgba = Uint8List.fromList([
          10, 20, 30, 255, // pixel 0
          40, 50, 60, 255, // pixel 1
        ]);
        final tempFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-async-$pid.rgba',
        )..writeAsBytesSync(rgba);
        addTearDown(() {
          if (tempFile.existsSync()) tempFile.deleteSync();
        });

        final okCompleter = Completer<String>();
        final missingCompleter = Completer<String>();
        var listenerCalls = 0;
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            if (reply.contains('i=401') && !okCompleter.isCompleted) {
              okCompleter.complete(reply);
            } else if (reply.contains('i=402') &&
                !missingCompleter.isCompleted) {
              missingCompleter.complete(reply);
            }
          },
        );
        vt.addListener(() => listenerCalls++);

        // 1. Valid t=t file: registers placeholder + placement synchronously,
        // then populates pixels and unlinks file asynchronously.
        final pathB64 = base64Encode(utf8.encode(tempFile.path));
        vt.writeString(
          '\x1b_Ga=T,f=32,s=2,v=1,c=2,r=1,i=401,t=t;$pathB64\x1b\\',
        );
        final placeholder = vt.imageRegistry.lookupImage(401);
        expect(placeholder, isNotNull);
        expect(placeholder!.pixelWidth, equals(2));
        expect(placeholder.pixelHeight, equals(1));
        expect(placeholder.rgbaPixels, isEmpty);
        expect(vt.imageRegistry.allPlacements, hasLength(1));

        final listenersBeforeReady = listenerCalls;
        final okReply = await okCompleter.future.timeout(
          const Duration(seconds: 5),
        );
        expect(okReply, equals('\x1b_Gi=401;OK\x1b\\'));
        expect(listenerCalls, greaterThan(listenersBeforeReady));
        final loaded = vt.imageRegistry.lookupImage(401);
        expect(loaded, isNotNull);
        expect(loaded!.rgbaPixels, equals(rgba));
        expect(tempFile.existsSync(), isFalse);

        // 2. Missing t=t file: rolls back placeholder and replies ENOENT.
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-missing-$pid.rgba';
        final missingB64 = base64Encode(utf8.encode(missingPath));
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,i=402,t=t;$missingB64\x1b\\');
        final missingReply = await missingCompleter.future.timeout(
          const Duration(seconds: 5),
        );
        expect(missingReply, startsWith('\x1b_Gi=402;ENOENT:'));
        expect(vt.imageRegistry.lookupImage(402), isNull);

        // 3. Burst of superseded t=t frames: freed frames skip reading but
        // still unlink their temp files, while the latest frame loads cleanly.
        final burstFiles = <File>[];
        final latestCompleter = Completer<String>();
        final burstVt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            if (reply.contains('i=415') && !latestCompleter.isCompleted) {
              latestCompleter.complete(reply);
            }
          },
        );
        for (var id = 410; id <= 415; id++) {
          final f = File(
            '${Directory.systemTemp.path}/tty-graphics-protocol-burst-$pid-$id.rgba',
          )..writeAsBytesSync(Uint8List.fromList([id & 0xFF, 2, 3, 255]));
          burstFiles.add(f);
          addTearDown(() {
            if (f.existsSync()) f.deleteSync();
          });
          final b64 = base64Encode(utf8.encode(f.path));
          burstVt.writeString(
            '\x1b_Ga=T,f=32,s=1,v=1,c=1,r=1,i=$id,t=t;$b64\x1b\\',
          );
          if (id > 410) {
            // Free the previous frame immediately (like double-buffered panning).
            burstVt.writeString('\x1b_Ga=d,d=I,i=${id - 1}\x1b\\');
          }
        }
        final latestReply = await latestCompleter.future.timeout(
          const Duration(seconds: 5),
        );
        expect(latestReply, equals('\x1b_Gi=415;OK\x1b\\'));
        expect(
          burstVt.imageRegistry.lookupImage(415)?.rgbaPixels,
          equals(Uint8List.fromList([415 & 0xFF, 2, 3, 255])),
        );
        // Wait briefly for the worker's trailing unlink batch to finish.
        for (var attempt = 0; attempt < 50; attempt++) {
          if (burstFiles.every((f) => !f.existsSync())) break;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        for (final f in burstFiles) {
          expect(f.existsSync(), isFalse);
        }
      },
    );

    test(
      'asyncLocalKittyMedia preserves two-step a=t+a=p sizing, rolls back a=T buffer cells, and supports o=z, f=24, t=f, and runtime toggling',
      () async {
        final imageIdPattern = RegExp(r'i=(\d+)');
        final replies = <int, Completer<String>>{};
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          allowLocalKittyFiles: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            final match = imageIdPattern.firstMatch(reply);
            if (match == null) return;
            final id = int.parse(match.group(1)!);
            final completer = replies[id];
            if (completer != null && !completer.isCompleted) {
              completer.complete(reply);
            }
          },
        );
        expect(vt.asyncLocalKittyMedia, isTrue);

        Future<String> waitReply(int id) =>
            replies[id]!.future.timeout(const Duration(seconds: 5));

        // 1. Two-step a=t followed immediately by a=p with explicit c=4,r=2
        //    must keep updated grid dimensions and populate pixels.
        final rgba = Uint8List.fromList([11, 22, 33, 255]);
        final twoStepFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-twostep-$pid.rgba',
        )..writeAsBytesSync(rgba);
        addTearDown(() {
          if (twoStepFile.existsSync()) twoStepFile.deleteSync();
        });
        replies[420] = Completer<String>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=420,t=t;'
          '${base64Encode(utf8.encode(twoStepFile.path))}\x1b\\',
        );
        vt.writeString('\x1b[1;1H\x1b_Ga=p,i=420,c=4,r=2,C=1,q=2\x1b\\');
        expect(await waitReply(420), equals('\x1b_Gi=420;OK\x1b\\'));
        final twoStepImg = vt.imageRegistry.lookupImage(420);
        expect(twoStepImg, isNotNull);
        expect(twoStepImg!.rgbaPixels, equals(rgba));
        expect(twoStepImg.gridCols, equals(4));
        expect(twoStepImg.gridRows, equals(2));
        expect(twoStepFile.existsSync(), isFalse);

        // 2. a=T failure (missing file) clears U+10EEEE buffer cells and unregisters image.
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-missing-display-$pid.rgba';
        replies[421] = Completer<String>();
        vt.writeString(
          '\x1b[4;1H\x1b_Ga=T,f=32,s=1,v=1,c=2,r=1,C=1,i=421,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\',
        );
        expect(
          vt.buffer.getCharacter(0, 3),
          equals(kittyPlaceholderCell(0, 0)),
        );
        expect(await waitReply(421), startsWith('\x1b_Gi=421;ENOENT:'));
        expect(vt.imageRegistry.lookupImage(421), isNull);
        expect(vt.buffer.getCharacter(0, 3), equals(' '));
        expect(vt.buffer.getCharacter(1, 3), equals(' '));

        // 3. Valid o=z compressed f=24 RGB24 expands to RGBA32 and unlinks file.
        final rgb24 = Uint8List.fromList([7, 8, 9, 10, 11, 12]);
        final zFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-zlib-$pid.rgb.z',
        )..writeAsBytesSync(zlib.encode(rgb24));
        addTearDown(() {
          if (zFile.existsSync()) zFile.deleteSync();
        });
        replies[422] = Completer<String>();
        vt.writeString(
          '\x1b_Ga=t,f=24,s=2,v=1,o=z,i=422,t=t;'
          '${base64Encode(utf8.encode(zFile.path))}\x1b\\',
        );
        expect(await waitReply(422), equals('\x1b_Gi=422;OK\x1b\\'));
        final img422 = vt.imageRegistry.lookupImage(422);
        expect(img422?.format, equals(KittyImageData.formatRgb24));
        expect(img422?.rgbaPixels, equals(rgb24));
        expect(
          img422?.toRgba32Bytes(),
          equals(Uint8List.fromList([7, 8, 9, 255, 10, 11, 12, 255])),
        );
        expect(zFile.existsSync(), isFalse);

        // 4. Truncated/invalid payload does NOT unlink the temp file.
        final truncatedFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-trunc-$pid.rgba',
        )..writeAsBytesSync(const [1, 2]);
        addTearDown(() {
          if (truncatedFile.existsSync()) truncatedFile.deleteSync();
        });
        replies[423] = Completer<String>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=423,t=t;'
          '${base64Encode(utf8.encode(truncatedFile.path))}\x1b\\',
        );
        expect(await waitReply(423), startsWith('\x1b_Gi=423;EINVAL:'));
        expect(vt.imageRegistry.lookupImage(423), isNull);
        expect(truncatedFile.existsSync(), isTrue);

        // 5. t=f regular file loads asynchronously without unlinking.
        final regFile = File(
          '${Directory.systemTemp.path}/kitty-async-regular-$pid.rgba',
        )..writeAsBytesSync(rgba);
        addTearDown(() {
          if (regFile.existsSync()) regFile.deleteSync();
        });
        replies[424] = Completer<String>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=424,t=f;'
          '${base64Encode(utf8.encode(regFile.path))}\x1b\\',
        );
        expect(await waitReply(424), equals('\x1b_Gi=424;OK\x1b\\'));
        expect(vt.imageRegistry.lookupImage(424)?.rgbaPixels, equals(rgba));
        expect(regFile.existsSync(), isTrue);

        // 6. Bounded zlib inflation returns TooLarge (EFBIG) and preserves file;
        //    unsupported format (100) returns Invalid and preserves file.
        final bigZFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-bigz-$pid.z',
        )..writeAsBytesSync(zlib.encode(Uint8List(64)));
        addTearDown(() {
          if (bigZFile.existsSync()) bigZFile.deleteSync();
        });
        final bigZRes = await readPlatformKittyMediumAsync(
          't',
          Uint8List.fromList(utf8.encode(bigZFile.path)),
          maxBytes: 16,
          compressed: true,
          format: 32,
          expectedWidth: 4,
          expectedHeight: 4,
        );
        expect(bigZRes, isA<KittyMediumReadTooLarge>());
        expect(bigZFile.existsSync(), isTrue);

        final badFmtRes = await readPlatformKittyMediumAsync(
          't',
          Uint8List.fromList(utf8.encode(bigZFile.path)),
          maxBytes: 1024,
          format: 100,
        );
        expect(badFmtRes, isA<KittyMediumReadInvalid>());
        expect(bigZFile.existsSync(), isTrue);

        // 7. Runtime toggle on VirtualTerminal and PtyRouter.createSession forwarding.
        vt.asyncLocalKittyMedia = false;
        expect(vt.asyncLocalKittyMedia, isFalse);
        final router = PtyRouter();
        addTearDown(router.dispose);
        final backend = _FakeRoutedBackend();
        addTearDown(backend.dispose);
        final session = router.createSession(
          backend: backend,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
        );
        expect(session.terminal.asyncLocalKittyMedia, isTrue);
        shutdownKittyMediaWorker();
      },
    );

    test(
      'asyncLocalKittyMedia overlapping upload rollback restores latest committed image and clears failed a=T placement',
      () async {
        final replies = <String>[];
        var failCompleter = Completer<String>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply.contains('ENOENT') && !failCompleter.isCompleted) {
              failCompleter.complete(reply);
            }
          },
        );
        addTearDown(vt.dispose);
        addTearDown(shutdownKittyMediaWorker);

        // Seed real image i=450 synchronously first.
        final origRgba = Uint8List.fromList([9, 8, 7, 255]);
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=450;${base64Encode(origRgba)}\x1b\\',
        );
        expect(vt.imageRegistry.lookupImage(450)?.rgbaPixels, equals(origRgba));

        // 1. Overlapping valid q=0 upload (f1) + failing a=T: f1 commits and
        //    emits OK first, then failing a=T rolls back to f1 and clears p=7.
        final f1 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-overlap1-$pid.rgba',
        )..writeAsBytesSync(const [1, 2, 3, 255]);
        addTearDown(() {
          if (f1.existsSync()) f1.deleteSync();
        });
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-overlap2-missing-$pid.rgba';
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=450,t=t;'
          '${base64Encode(utf8.encode(f1.path))}\x1b\\',
        );
        vt.writeString(
          '\x1b[2;1H\x1b_Ga=T,f=32,s=1,v=1,c=2,r=1,C=1,i=450,p=7,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\',
        );

        final errReply = await failCompleter.future.timeout(
          const Duration(seconds: 5),
        );
        expect(errReply, startsWith('\x1b_Gi=450,p=7;ENOENT:'));
        expect(
          replies,
          equals([
            '\x1b_Gi=450;OK\x1b\\',
            '\x1b_Gi=450;OK\x1b\\',
            '\x1b_Gi=450,p=7;ENOENT:file not found\x1b\\',
          ]),
        );
        expect(
          vt.imageRegistry.lookupImage(450)?.rgbaPixels,
          equals(const [1, 2, 3, 255]),
        );
        expect(vt.imageRegistry.lookupPlacement(450, 7), isNull);
        expect(vt.buffer.getCharacter(0, 1), equals(' '));

        // 2. Two overlapping failing async uploads preserve the prior committed
        //    image rather than leaking the first upload's 0-byte placeholder.
        replies.clear();
        var enoentCount = 0;
        failCompleter = Completer<String>();
        vt.onReply = (reply) {
          replies.add(reply);
          if (reply.contains('ENOENT')) {
            enoentCount++;
            if (enoentCount == 2 && !failCompleter.isCompleted) {
              failCompleter.complete(reply);
            }
          }
        };
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=450,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\'
          '\x1b[2;1H\x1b_Ga=T,f=32,s=1,v=1,c=2,r=1,C=1,i=450,p=8,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\',
        );
        await failCompleter.future.timeout(const Duration(seconds: 5));
        expect(
          vt.imageRegistry.lookupImage(450)?.rgbaPixels,
          equals(const [1, 2, 3, 255]),
        );
        expect(vt.imageRegistry.lookupPlacement(450, 8), isNull);
        expect(vt.buffer.getCharacter(0, 1), equals(' '));
      },
    );

    test(
      'asyncLocalKittyMedia suppresses stale replies after reset() and updates pipelined animation frame 1',
      () async {
        // 1. Mid-upload reset() suppresses stale async replies.
        final resetReplies = <String>[];
        final resetVt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: resetReplies.add,
        );
        final resetFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-reset-$pid.rgba',
        )..writeAsBytesSync(const [4, 5, 6, 255]);
        addTearDown(() {
          if (resetFile.existsSync()) resetFile.deleteSync();
          shutdownKittyMediaWorker();
        });
        resetVt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=460,t=t;'
          '${base64Encode(utf8.encode(resetFile.path))}\x1b\\',
        );
        resetVt.reset();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(resetReplies, isEmpty);

        // 2. Pipelined a=f after async root upload updates animation frame 1 when root completes.
        final rootDone = Completer<String>();
        final animVt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            if (reply.contains('i=461') &&
                !reply.contains('r=2') &&
                !rootDone.isCompleted) {
              rootDone.complete(reply);
            }
          },
        );
        final rootPixels = Uint8List.fromList([20, 30, 40, 255]);
        final animFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-anim-$pid.rgba',
        )..writeAsBytesSync(rootPixels);
        addTearDown(() {
          if (animFile.existsSync()) animFile.deleteSync();
        });
        animVt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=461,t=t;'
          '${base64Encode(utf8.encode(animFile.path))}\x1b\\',
        );
        // Pipeline frame 2 immediately while frame 1 is still reading off-thread.
        animVt.writeString(
          '\x1b_Ga=f,f=32,s=1,v=1,i=461,r=2;'
          '${base64Encode(const [99, 88, 77, 255])}\x1b\\',
        );
        expect(
          await rootDone.future.timeout(const Duration(seconds: 5)),
          equals('\x1b_Gi=461;OK\x1b\\'),
        );
        final anim = animVt.imageRegistry.lookupAnimation(461);
        expect(anim, isNotNull);
        expect(anim!.frames.first.frameNumber, equals(1));
        expect(anim.frames.first.imageData.rgbaPixels, equals(rootPixels));
      },
    );

    test(
      'asyncLocalKittyMedia enforces runtime policy revocation, format 24 dimension guard, and worker respawn',
      () async {
        final revokeCompleter = Completer<String>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            if (reply.contains('i=470') && !revokeCompleter.isCompleted) {
              revokeCompleter.complete(reply);
            }
          },
        );
        addTearDown(shutdownKittyMediaWorker);

        final f = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-revoke-$pid.rgba',
        )..writeAsBytesSync(const [1, 2, 3, 255]);
        addTearDown(() {
          if (f.existsSync()) f.deleteSync();
        });
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=470,t=t;'
          '${base64Encode(utf8.encode(f.path))}\x1b\\',
        );
        // Revoke local media permission immediately before the worker finishes.
        vt.allowLocalKittyMedia = false;
        final reply = await revokeCompleter.future.timeout(
          const Duration(seconds: 5),
        );
        expect(
          reply,
          equals('\x1b_Gi=470;EINVAL:unsupported transmission medium\x1b\\'),
        );
        expect(vt.imageRegistry.lookupImage(470), isNull);

        // format: 24 with default expectedWidth/Height == 0 returns Invalid.
        final badRgb = await readPlatformKittyMediumAsync(
          't',
          Uint8List.fromList(utf8.encode(f.path)),
          maxBytes: 1024,
          unlink: false,
          format: 24,
        );
        expect(badRgb, isA<KittyMediumReadInvalid>());

        // Explicit shutdown + transparent respawn on next read.
        shutdownKittyMediaWorker();
        final respawnRes = await readPlatformKittyMediumAsync(
          't',
          Uint8List.fromList(utf8.encode(f.path)),
          maxBytes: 1024,
          unlink: false,
          format: 32,
          expectedWidth: 1,
          expectedHeight: 1,
        );
        expect(respawnRes, isA<KittyMediumReadOk>());
        expect((respawnRes as KittyMediumReadOk).bytes, equals([1, 2, 3, 255]));
      },
    );

    test(
      'Native-backed async images survive copyWith resize, rollback, replacement, deletion, and reset()',
      () async {
        final imageIdPattern = RegExp(r'i=(\d+)');
        final replies = <int, List<Completer<String>>>{};
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            final match = imageIdPattern.firstMatch(reply);
            if (match == null) return;
            final id = int.parse(match.group(1)!);
            final list = replies[id];
            if (list == null || list.isEmpty) return;
            final next = list.removeAt(0);
            if (!next.isCompleted) next.complete(reply);
          },
        );

        Future<String> expectReply(int id) {
          final c = Completer<String>();
          (replies[id] ??= <Completer<String>>[]).add(c);
          return c.future.timeout(const Duration(seconds: 5));
        }

        // 1. Upload native-backed 2x2 RGBA image (i=430), retain both rgbaPixels
        //    and a sublistView (simulating Flutter GPU cache / termui_cast),
        //    then resize via a=p (triggers registerImage(data.copyWith(...))).
        final origPixels = Uint8List.fromList([
          1, 2, 3, 255, 4, 5, 6, 255, //
          7, 8, 9, 255, 10, 11, 12, 255,
        ]);
        final f1 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-native-a-$pid.rgba',
        )..writeAsBytesSync(origPixels);
        addTearDown(() {
          if (f1.existsSync()) f1.deleteSync();
        });
        final r1 = expectReply(430);
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=430,t=t;'
          '${base64Encode(utf8.encode(f1.path))}\x1b\\',
        );
        expect(await r1, equals('\x1b_Gi=430;OK\x1b\\'));

        final retainedPixels = vt.imageRegistry.lookupImage(430)!.rgbaPixels;
        final retainedSublist = Uint8List.sublistView(retainedPixels, 4, 12);

        // Place with explicit c=6,r=3 (copyWith) and immediately upload another
        // same-sized image (i=431).
        vt.writeString('\x1b[1;1H\x1b_Ga=p,i=430,c=6,r=3,C=1,q=2\x1b\\');
        final otherPixels = Uint8List.fromList(List<int>.filled(16, 0xEE));
        final f2 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-native-b-$pid.rgba',
        )..writeAsBytesSync(otherPixels);
        addTearDown(() {
          if (f2.existsSync()) f2.deleteSync();
        });
        final r2 = expectReply(431);
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=431,t=t;'
          '${base64Encode(utf8.encode(f2.path))}\x1b\\',
        );
        expect(await r2, equals('\x1b_Gi=431;OK\x1b\\'));
        expect(
          vt.imageRegistry.lookupImage(430)?.rgbaPixels,
          equals(origPixels),
        );

        // 2. Overwrite i=430 with a missing async file -> rolls back to previousImage;
        //    upload another same-sized image (i=432) and verify i=430 pixels remain intact.
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-native-missing-$pid.rgba';
        final rMiss = expectReply(430);
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=430,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\',
        );
        expect(await rMiss, startsWith('\x1b_Gi=430;ENOENT:'));

        final f3 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-native-c-$pid.rgba',
        )..writeAsBytesSync(Uint8List.fromList(List<int>.filled(16, 0xAA)));
        addTearDown(() {
          if (f3.existsSync()) f3.deleteSync();
        });
        final r3 = expectReply(432);
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=432,t=t;'
          '${base64Encode(utf8.encode(f3.path))}\x1b\\',
        );
        expect(await r3, equals('\x1b_Gi=432;OK\x1b\\'));
        expect(
          vt.imageRegistry.lookupImage(430)?.rgbaPixels,
          equals(origPixels),
        );

        // 3. Replace i=430 with a new same-sized upload, delete all via a=d,d=A,
        //    call vt.reset() directly, and upload another same-sized image;
        //    retained consumer references (rgbaPixels + sublistView) stay intact.
        final replacePixels = Uint8List.fromList(List<int>.filled(16, 0x55));
        final f4 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-native-d-$pid.rgba',
        )..writeAsBytesSync(replacePixels);
        addTearDown(() {
          if (f4.existsSync()) f4.deleteSync();
        });
        final r4 = expectReply(430);
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=430,t=t;'
          '${base64Encode(utf8.encode(f4.path))}\x1b\\',
        );
        expect(await r4, equals('\x1b_Gi=430;OK\x1b\\'));
        expect(retainedPixels, equals(origPixels));
        expect(retainedSublist, equals(origPixels.sublist(4, 12)));

        vt.writeString('\x1b_Ga=d,d=A\x1b\\');
        expect(vt.imageRegistry.lookupImage(430), isNull);
        expect(retainedPixels, equals(origPixels));
        expect(retainedSublist, equals(origPixels.sublist(4, 12)));

        vt.reset();

        final f5 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-native-e-$pid.rgba',
        )..writeAsBytesSync(Uint8List.fromList(List<int>.filled(16, 0x77)));
        addTearDown(() {
          if (f5.existsSync()) f5.deleteSync();
        });
        final r5 = expectReply(433);
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=433,t=t;'
          '${base64Encode(utf8.encode(f5.path))}\x1b\\',
        );
        expect(await r5, equals('\x1b_Gi=433;OK\x1b\\'));
        expect(retainedPixels, equals(origPixels));
        expect(retainedSublist, equals(origPixels.sublist(4, 12)));
        expect(
          vt.imageRegistry.lookupImage(433)?.rgbaPixels,
          equals(List<int>.filled(16, 0x77)),
        );
      },
    );
  });

  group('Non-direct media ignores m=1 chunking', () {
    test('a=T,t=t,f=24,m=1 finalizes immediately without m=0', () {
      final pixels = Uint8List.fromList([
        255,
        0,
        0,
        0,
        255,
        0,
        0,
        0,
        255,
        255,
        255,
        255,
      ]);
      final tempFile = File(
        '${Directory.systemTemp.path}/tty-graphics-protocol-tt-m1-$pid.rgb',
      )..writeAsBytesSync(pixels);
      addTearDown(() {
        if (tempFile.existsSync()) tempFile.deleteSync();
      });
      final pathB64 = base64Encode(utf8.encode(tempFile.path));
      final replies = <String>[];
      final vt = VirtualTerminal(
        width: 20,
        height: 10,
        allowLocalKittyMedia: true,
        onReply: replies.add,
      );
      addTearDown(vt.dispose);

      vt.writeString('\x1b_Ga=T,t=t,f=24,s=2,v=2,C=1,q=2,m=1;$pathB64\x1b\\');

      expect(replies, isEmpty);
      expect(vt.imageRegistry.registeredImageIds, hasLength(1));
      final id = vt.imageRegistry.registeredImageIds.first;
      expect(vt.imageRegistry.lookupImage(id)?.rgbaPixels, equals(pixels));
      expect(tempFile.existsSync(), isFalse);
    });

    test('a=q and a=f with t=t and m=1 finalize immediately without m=0', () {
      final rootPixels = Uint8List.fromList(List<int>.filled(16, 0x22));
      final framePixels = Uint8List.fromList(List<int>.filled(16, 0x44));
      final queryFile = File(
        '${Directory.systemTemp.path}/tty-graphics-protocol-q-m1-$pid.rgba',
      )..writeAsBytesSync(rootPixels);
      final frameFile = File(
        '${Directory.systemTemp.path}/tty-graphics-protocol-f-m1-$pid.rgba',
      )..writeAsBytesSync(framePixels);
      addTearDown(() {
        if (queryFile.existsSync()) queryFile.deleteSync();
        if (frameFile.existsSync()) frameFile.deleteSync();
      });

      final replies = <String>[];
      final vt = VirtualTerminal(
        width: 20,
        height: 10,
        allowLocalKittyMedia: true,
        onReply: replies.add,
      );
      addTearDown(vt.dispose);

      // Start an anonymous t=d chunked upload so we also guard _handleQuery's
      // fast path against evicting active uploads on non-direct m=1 queries.
      final directB64 = base64Encode(const [1, 2, 3, 255]);
      vt.writeString(
        '\x1b_Ga=t,t=d,f=32,s=1,v=1,m=1;${directB64.substring(0, 4)}\x1b\\',
      );

      // Query with m=1 executes immediately without disturbing active uploads.
      vt.writeString(
        '\x1b_Ga=q,t=t,f=32,s=2,v=2,i=51,m=1;'
        '${base64Encode(utf8.encode(queryFile.path))}\x1b\\',
      );
      expect(replies, equals(['\x1b_Gi=51;OK\x1b\\']));
      // Query action preserves temp files.
      expect(queryFile.existsSync(), isTrue);

      vt.writeString('\x1b_Gm=0;${directB64.substring(4)}\x1b\\');
      expect(vt.imageRegistry.registeredImageIds, hasLength(1));

      // Seed root image directly via t=d so we can test a=f with t=t,m=1.
      replies.clear();
      vt.writeString(
        '\x1b_Ga=t,t=d,f=32,s=2,v=2,i=52;${base64Encode(rootPixels)}\x1b\\',
      );
      expect(replies, equals(['\x1b_Gi=52;OK\x1b\\']));

      replies.clear();
      vt.writeString(
        '\x1b_Ga=f,t=t,f=32,s=2,v=2,i=52,m=1;'
        '${base64Encode(utf8.encode(frameFile.path))}\x1b\\',
      );
      expect(replies, equals(['\x1b_Gi=52,r=2;OK\x1b\\']));
      expect(frameFile.existsSync(), isFalse);
      final anim = vt.imageRegistry.lookupAnimation(52);
      expect(anim?.frames, hasLength(2));
      expect(anim?.frames.last.imageData.rgbaPixels, equals(framePixels));
    });

    test(
      'mpv-style a=T,t=s,f=24,m=1 finalizes immediately on Linux /dev/shm',
      () {
        final shmName = '/mpv-kitty-m1-test-$pid';
        final shmFile = File('/dev/shm$shmName');
        final pixels = Uint8List.fromList([
          10,
          20,
          30,
          40,
          50,
          60,
          70,
          80,
          90,
          100,
          110,
          120,
        ]);
        shmFile.writeAsBytesSync(pixels);
        addTearDown(() {
          if (shmFile.existsSync()) shmFile.deleteSync();
        });

        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: true,
          onReply: replies.add,
        );
        addTearDown(vt.dispose);

        vt.writeString(
          '\x1b_Ga=T,t=s,f=24,s=2,v=2,C=1,q=2,m=1;'
          '${base64Encode(utf8.encode(shmName))}\x1b\\',
        );

        expect(replies, isEmpty);
        expect(vt.imageRegistry.registeredImageIds, hasLength(1));
        final id = vt.imageRegistry.registeredImageIds.first;
        expect(vt.imageRegistry.lookupImage(id)?.rgbaPixels, equals(pixels));
        expect(shmFile.existsSync(), isFalse);
      },
      skip: !Platform.isLinux || !Directory('/dev/shm').existsSync()
          ? 'Requires Linux /dev/shm'
          : false,
    );

    test('direct t=d still buffers m=1 chunks until m=0', () {
      final pixels = Uint8List.fromList([1, 2, 3, 255]);
      final b64 = base64Encode(pixels);
      final chunk1 = b64.substring(0, 4);
      final chunk2 = b64.substring(4);
      final replies = <String>[];
      final vt = VirtualTerminal(onReply: replies.add);
      addTearDown(vt.dispose);

      vt.writeString('\x1b_Ga=t,t=d,f=32,s=1,v=1,i=99,m=1;$chunk1\x1b\\');
      expect(replies, isEmpty);
      expect(vt.imageRegistry.lookupImage(99), isNull);

      vt.writeString('\x1b_Gm=0;$chunk2\x1b\\');
      expect(replies, equals(['\x1b_Gi=99;OK\x1b\\']));
      expect(vt.imageRegistry.lookupImage(99)?.rgbaPixels, equals(pixels));
    });
  });

  group('KittyImageRegistry quota eviction integration', () {
    test(
      'prunes _imageNumberToId and batches direct-only cell clears for all evicted images',
      () {
        final replies = <String>[];
        final clearedBatches = <Set<int>>[];
        late final KittyApcHandler handler;
        final registry = KittyImageRegistry(
          maxImageBytes: 32,
          onImagesEvicted: (evictions) =>
              handler.handleRegistryImagesEvicted(evictions),
        );
        handler = KittyApcHandler(
          registry: registry,
          onReply: replies.add,
          onPlaceVirtual: (_, _, _, _, _) {},
          cellPixelSize: () => (8, 16),
          onClearDirectPlacementsForImages: clearedBatches.add,
        );

        final p16 = base64Encode(Uint8List.fromList(List<int>.filled(16, 1)));
        final p32 = base64Encode(Uint8List.fromList(List<int>.filled(32, 2)));

        // Upload unreferenced I=10 (16B) and virtual U=1 i=20 (16B).
        handler.handleApc('Ga=t,f=32,s=2,v=2,I=10;$p16');
        final num10Id = registry.registeredImageIds.first;
        handler.handleApc('Ga=T,U=1,f=32,s=2,v=2,i=20;$p16');
        expect(registry.totalImageBytes, equals(32));

        // Evict both unreferenced I=10 and virtual i=20 with a 32B direct upload.
        // All evicted IDs are passed in one batch so orphaned direct cells left
        // behind by earlier a=d,d=a or alt-screen a=d,d=i are still cleared.
        replies.clear();
        handler.handleApc('Ga=T,f=32,s=4,v=2,i=30,C=1;$p32');
        expect(
          clearedBatches,
          equals([
            {num10Id, 20},
          ]),
        );
        expect(registry.lookupImage(20), isNull);

        // I=10 must be pruned so a=p,I=10 replies without a leaked internal i=.
        replies.clear();
        handler.handleApc('Ga=p,I=10');
        expect(replies, equals(['\x1b_GI=10;ENOENT:image not found\x1b\\']));

        // Evict two placed 16B direct images in one 32B upload to verify batching.
        handler.handleApc('Ga=T,f=32,s=2,v=2,i=31,C=1;$p16');
        handler.handleApc('Ga=T,f=32,s=2,v=2,i=32,C=1;$p16');
        clearedBatches.clear();
        handler.handleApc('Ga=T,f=32,s=4,v=2,i=33,C=1;$p32');
        expect(
          clearedBatches,
          equals([
            {31, 32},
          ]),
        );
      },
    );

    test(
      'preserves in-flight async 0-byte placeholder across concurrent quota eviction',
      () async {
        shutdownKittyMediaWorker();
        addTearDown(shutdownKittyMediaWorker);

        final asyncPixels = Uint8List.fromList(List<int>.filled(16, 7));
        final tempFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-quota-async-$pid.rgba',
        )..writeAsBytesSync(asyncPixels);
        addTearDown(() {
          if (tempFile.existsSync()) tempFile.deleteSync();
        });

        final replies = <String>[];
        final asyncDone = Completer<String>();
        late final KittyApcHandler handler;
        final registry = KittyImageRegistry(
          maxImageBytes: 32,
          onImagesEvicted: (evictions) =>
              handler.handleRegistryImagesEvicted(evictions),
        );
        handler = KittyApcHandler(
          registry: registry,
          onReply: (reply) {
            replies.add(reply);
            if (reply.contains('i=500') && !asyncDone.isCompleted) {
              asyncDone.complete(reply);
            }
          },
          onPlaceVirtual: (_, _, _, _, _) {},
          cellPixelSize: () => (8, 16),
          allowLocalMedia: true,
          asyncLocalMedia: true,
        );

        final p16 = base64Encode(Uint8List.fromList(List<int>.filled(16, 3)));
        handler.handleApc('Ga=t,f=32,s=2,v=2,i=401;$p16');
        handler.handleApc('Ga=t,f=32,s=2,v=2,i=402;$p16');

        // Start async t=t upload (registers 0-byte placeholder i=500).
        handler.handleApc(
          'Ga=t,t=t,f=32,s=2,v=2,i=500;${base64Encode(utf8.encode(tempFile.path))}',
        );
        expect(registry.lookupImage(500), isNotNull);

        // Concurrent quota-triggering upload evicts i=401, NOT 0-byte i=500.
        handler.handleApc('Ga=t,f=32,s=2,v=2,i=403;$p16');
        expect(registry.lookupImage(401), isNull);
        expect(registry.lookupImage(500), isNotNull);

        expect(
          await asyncDone.future.timeout(const Duration(seconds: 5)),
          equals('\x1b_Gi=500;OK\x1b\\'),
        );
        expect(registry.lookupImage(500)?.rgbaPixels, equals(asyncPixels));
      },
    );

    test(
      'VirtualTerminal clears direct U+10EEEE cells across primary and alt buffers on quota eviction while preserving virtual U=1 cells',
      () {
        final replies = <String>[];
        final vt = VirtualTerminal(width: 10, height: 4, onReply: replies.add);
        addTearDown(vt.dispose);

        final p4 = base64Encode(const [255, 0, 0, 255]);
        // Direct image with I=10 on primary screen at (0, 0).
        vt.writeString('\x1b_Ga=T,f=32,s=1,v=1,c=1,r=1,I=10,C=1;$p4\x1b\\');
        final primaryDirectId = vt.imageRegistry.registeredImageIds.single;

        // Virtual U=1 cells for i=20 (excluded from directIds) and i=30
        // (included in directIds via hadDirectPlacement: true) at (2, 0) and (3, 0).
        vt.writeString('\x1b_Ga=T,U=1,f=32,s=1,v=1,c=1,r=1,i=20;$p4\x1b\\');
        vt.writeString(
          '\x1b[1;3H\x1b[38;2;0;0;20m$kittyPlaceholderChar'
          '\x1b[38;2;0;0;30m$kittyPlaceholderChar\x1b[0m',
        );

        // Direct image i=30 on alternate screen at (0, 0).
        vt.writeString('\x1b[?1049h');
        vt.writeString('\x1b_Ga=T,f=32,s=1,v=1,c=1,r=1,i=30,C=1;$p4\x1b\\');

        expect(
          Modifier.has(vt.buffer.attributes[2], Modifier.kittyPlaceholder),
          isTrue,
        );

        // Simulate quota eviction of all three images via VirtualTerminal's callback.
        vt.imageRegistry.unregisterImage(primaryDirectId);
        vt.imageRegistry.unregisterImage(20);
        vt.imageRegistry.unregisterImage(30);
        vt.imageRegistry.onImagesEvicted!([
          (imageId: primaryDirectId, hadDirectPlacement: true),
          (imageId: 20, hadDirectPlacement: false),
          (imageId: 30, hadDirectPlacement: true),
        ]);

        // Alt-screen direct cell at (0, 0) must be cleared.
        expect(
          Modifier.has(vt.buffer.attributes[2], Modifier.kittyPlaceholder),
          isFalse,
        );

        // Switch back to primary screen: direct cell at (0, 0) must be cleared,
        // while virtual U=1 cell at (2, 0) must remain intact.
        vt.writeString('\x1b[?1049l');
        expect(
          Modifier.has(vt.buffer.attributes[2], Modifier.kittyPlaceholder),
          isFalse,
        );
        expect(
          Modifier.has(
            vt.buffer.attributes[2 * 3 + 2],
            Modifier.kittyPlaceholder,
          ),
          isTrue,
        );
        // Virtual U+10EEEE cell for evicted direct ID i=30 must also survive
        // (guards directOnly: true against regression).
        expect(
          Modifier.has(
            vt.buffer.attributes[3 * 3 + 2],
            Modifier.kittyPlaceholder,
          ),
          isTrue,
        );

        // I=10 mapping must be pruned (no leaked internal i= in ENOENT reply).
        replies.clear();
        vt.writeString('\x1b_Ga=p,I=10\x1b\\');
        expect(replies, equals(['\x1b_GI=10;ENOENT:image not found\x1b\\']));
      },
    );

    test(
      'VirtualTerminal clears evicted direct U+10EEEE cells from scrollback so ID reuse cannot paint over history',
      () {
        final vt = VirtualTerminal(
          width: 10,
          height: 4,
          maxScrollbackLines: 20,
        );
        addTearDown(vt.dispose);

        final p4 = base64Encode(const [255, 0, 0, 255]);
        // Place direct image i=40 on row 0, then plain text on row 1, and scroll both into scrollback.
        vt.writeString('\x1b_Ga=T,f=32,s=1,v=1,c=2,r=1,i=40,C=1;$p4\x1b\\');
        vt.writeString('\r\nhello\r\n\r\n\r\n\r\n\r\n');
        expect(vt.scrollback.retainedLines, greaterThanOrEqualTo(2));

        // Scroll back to row 0 and confirm the direct placeholder is in scrollback.
        vt.scrollViewport(vt.scrollback.retainedLines);
        final before = vt.renderBuffer();
        expect(
          Modifier.has(before.attributes[2], Modifier.kittyPlaceholder),
          isTrue,
        );
        expect(before.getCharacter(0, 1), equals('h'));

        // Simulate quota eviction of i=40, then reuse i=40 with a new upload.
        vt.imageRegistry.unregisterImage(40);
        vt.imageRegistry.onImagesEvicted!([
          (imageId: 40, hadDirectPlacement: true),
        ]);

        final after = vt.renderBuffer();
        expect(
          Modifier.has(after.attributes[2], Modifier.kittyPlaceholder),
          isFalse,
        );
        expect(
          Modifier.has(after.attributes[3 + 2], Modifier.kittyPlaceholder),
          isFalse,
        );
        // Plain text scrollback row must remain untouched.
        expect(after.getCharacter(0, 1), equals('h'));
      },
    );

    test(
      'failed async I= upload does not resurrect a previousMappedId evicted while in flight',
      () async {
        shutdownKittyMediaWorker();
        addTearDown(shutdownKittyMediaWorker);

        final replies = <String>[];
        final failedDone = Completer<String>();
        late final KittyApcHandler handler;
        final registry = KittyImageRegistry(
          maxImageBytes: 32,
          onImagesEvicted: (evictions) =>
              handler.handleRegistryImagesEvicted(evictions),
        );
        handler = KittyApcHandler(
          registry: registry,
          onReply: (reply) {
            replies.add(reply);
            if (reply.contains('ENOENT') && !failedDone.isCompleted) {
              failedDone.complete(reply);
            }
          },
          onPlaceVirtual: (_, _, _, _, _) {},
          cellPixelSize: () => (8, 16),
          allowLocalMedia: true,
          asyncLocalMedia: true,
        );

        final p16 = base64Encode(Uint8List.fromList(List<int>.filled(16, 4)));
        final p32 = base64Encode(Uint8List.fromList(List<int>.filled(32, 5)));
        // Register initial I=10 image (16B) and capture its internal ID.
        handler.handleApc('Ga=t,f=32,s=2,v=2,I=10;$p16');
        expect(registry.registeredImageIds, hasLength(1));
        final oldMappedId = registry.registeredImageIds.single;

        // Start an async I=10 upload pointing to a missing file so it rolls back.
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-missing-$pid.rgba';
        handler.handleApc(
          'Ga=t,t=t,f=32,s=2,v=2,I=10;${base64Encode(utf8.encode(missingPath))}',
        );

        // Evict the prior I=10 image while the async upload is in flight, then
        // reuse its internal ID with an unrelated image before rollback runs.
        handler.handleApc('Ga=t,f=32,s=4,v=2,i=900;$p32');
        expect(registry.lookupImage(oldMappedId), isNull);
        handler.handleApc('Ga=t,f=32,s=2,v=2,i=$oldMappedId;$p16');
        expect(registry.lookupImage(oldMappedId), isNotNull);

        // Wait for the missing async upload to fail and run rollback.
        await failedDone.future.timeout(const Duration(seconds: 5));

        // I=10 must NOT resurrect the evicted (and now reused) previousMappedId.
        replies.clear();
        handler.handleApc('Ga=p,I=10');
        expect(replies, equals(['\x1b_GI=10;ENOENT:image not found\x1b\\']));
      },
    );

    test(
      'quota eviction clears orphaned direct cells left after alt-screen a=d,d=i',
      () {
        final vt = VirtualTerminal(
          width: 10,
          height: 4,
          maxScrollbackLines: 10,
          maxKittyImageBytes: 16,
        );
        addTearDown(vt.dispose);

        final p4 = base64Encode(const [255, 0, 0, 255]);
        final p16 = base64Encode(Uint8List.fromList(List<int>.filled(16, 7)));
        // Place direct image i=50 on primary screen at (0, 0).
        vt.writeString('\x1b_Ga=T,f=32,s=1,v=1,c=1,r=1,i=50,C=1;$p4\x1b\\');
        expect(
          Modifier.has(vt.buffer.attributes[2], Modifier.kittyPlaceholder),
          isTrue,
        );

        // Switch to alt screen and delete i=50's placement record without
        // clearing the primary buffer cells.
        vt.writeString('\x1b[?1049h');
        vt.writeString('\x1b_Ga=d,d=i,i=50\x1b\\');
        expect(vt.imageRegistry.lookupPlacement(50, 0), isNull);

        // Upload a 16B image to trigger real quota eviction of i=50.
        vt.writeString('\x1b_Ga=t,f=32,s=2,v=2,i=51;$p16\x1b\\');
        expect(vt.imageRegistry.lookupImage(50), isNull);

        // Returning to primary screen must show the orphaned cell cleared.
        vt.writeString('\x1b[?1049l');
        expect(
          Modifier.has(vt.buffer.attributes[2], Modifier.kittyPlaceholder),
          isFalse,
        );
      },
    );

    test(
      'superseded async I= upload failure does not clobber newer I= mapping',
      () async {
        shutdownKittyMediaWorker();
        addTearDown(shutdownKittyMediaWorker);

        final failedDone = Completer<String>();
        final registry = KittyImageRegistry();
        final handler = KittyApcHandler(
          registry: registry,
          onReply: (reply) {
            if (reply.contains('ENOENT') && !failedDone.isCompleted) {
              failedDone.complete(reply);
            }
          },
          onPlaceVirtual: (_, _, _, _, _) {},
          cellPixelSize: () => (8, 16),
          allowLocalMedia: true,
          asyncLocalMedia: true,
        );

        final p4 = base64Encode(const [0, 255, 0, 255]);
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-superseded-$pid.rgba';
        // Start an async I=10 upload that will fail.
        handler.handleApc(
          'Ga=t,t=t,f=32,s=1,v=1,I=10;${base64Encode(utf8.encode(missingPath))}',
        );
        // Supersede I=10 with a valid synchronous upload before failure arrives.
        handler.handleApc('Ga=t,f=32,s=1,v=1,I=10;$p4');
        final replacementId = registry.registeredImageIds.last;

        await failedDone.future.timeout(const Duration(seconds: 5));

        // I=10 must still resolve to the newer replacement image.
        expect(registry.lookupImage(replacementId), isNotNull);
        handler.handleApc('Ga=p,I=10,C=1,c=1,r=1');
        expect(
          registry.allPlacements.any((p) => p.imageId == replacementId),
          isTrue,
        );
      },
    );

    test(
      'explicit a=d,d=I deletion clears in-flight async previousMappedId',
      () async {
        shutdownKittyMediaWorker();
        addTearDown(shutdownKittyMediaWorker);

        final replies = <String>[];
        final failedDone = Completer<String>();
        final registry = KittyImageRegistry();
        final handler = KittyApcHandler(
          registry: registry,
          onReply: (reply) {
            replies.add(reply);
            if (reply.contains('ENOENT') && !failedDone.isCompleted) {
              failedDone.complete(reply);
            }
          },
          onPlaceVirtual: (_, _, _, _, _) {},
          cellPixelSize: () => (8, 16),
          allowLocalMedia: true,
          asyncLocalMedia: true,
        );

        final p4 = base64Encode(const [1, 2, 3, 255]);
        handler.handleApc('Ga=t,f=32,s=1,v=1,I=10;$p4');
        final oldMappedId = registry.registeredImageIds.single;

        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-del-$pid.rgba';
        handler.handleApc(
          'Ga=t,t=t,f=32,s=1,v=1,I=10;${base64Encode(utf8.encode(missingPath))}',
        );

        // Explicitly delete oldMappedId and reuse it with an unrelated image.
        handler.handleApc('Ga=d,d=I,i=$oldMappedId');
        expect(registry.lookupImage(oldMappedId), isNull);
        handler.handleApc('Ga=t,f=32,s=1,v=1,i=$oldMappedId;$p4');

        await failedDone.future.timeout(const Duration(seconds: 5));

        replies.clear();
        handler.handleApc('Ga=p,I=10');
        expect(replies, equals(['\x1b_GI=10;ENOENT:image not found\x1b\\']));
      },
    );

    test(
      'ScrollbackBuffer.mapRetainedLines tracks mutationRevision and trims cleared Kitty lines',
      () {
        final vt = VirtualTerminal(
          width: 10,
          height: 4,
          maxScrollbackLines: 20,
          maxKittyImageBytes: 16,
        );
        addTearDown(vt.dispose);

        final p4 = base64Encode(const [255, 0, 0, 255]);
        // Row 0: direct Kitty image only (becomes fully empty once cleared).
        vt.writeString('\x1b_Ga=T,f=32,s=1,v=1,c=2,r=1,i=60,C=1;$p4\x1b\\');
        // Row 1: SGR 58 colored underline text (no Kitty placeholders).
        vt.writeString('\r\n\x1b[4m\x1b[58;2;255;0;0mhi\x1b[0m');
        // Row 2: direct Kitty image plus OSC 8 hyperlink on same row.
        vt.writeString('\r\n');
        vt.writeString('\x1b_Ga=T,f=32,s=1,v=1,c=2,r=1,i=60,C=1;$p4\x1b\\');
        vt.writeString(
          '\x1b[3;4H\x1b]8;;https://example.com\x1b\\link\x1b]8;;\x1b\\',
        );
        vt.writeString('\r\n\r\n\r\n\r\n\r\n');

        expect(vt.scrollback[0]!.hasKittyPlaceholders, isTrue);
        expect(vt.scrollback[1]!.hasKittyPlaceholders, isFalse);
        expect(vt.scrollback[1]!.underlineColors, isNotNull);
        expect(vt.scrollback[2]!.hasKittyPlaceholders, isTrue);

        final clearSeqBefore = vt.scrollback.clearSeq;
        final revBefore = vt.scrollback.mutationRevision;

        // No-op mapRetainedLines returns 0 and leaves mutationRevision unchanged.
        expect(vt.scrollback.mapRetainedLines((line) => line), equals(0));
        expect(vt.scrollback.mutationRevision, equals(revBefore));

        // Real quota eviction clears i=60 from rows 0 and 2.
        final p16 = base64Encode(Uint8List.fromList(List<int>.filled(16, 9)));
        vt.writeString('\x1b_Ga=t,f=32,s=2,v=2,i=61;$p16\x1b\\');

        expect(vt.scrollback.clearSeq, equals(clearSeqBefore));
        expect(vt.scrollback.mutationRevision, equals(revBefore + 1));

        // Row 0 is trimmed completely empty with null auxiliary arrays.
        final row0 = vt.scrollback[0]!;
        expect(row0.characters, isEmpty);
        expect(row0.underlineColors, isNull);
        expect(row0.uris, isNull);
        expect(row0.textSizing, isNull);
        expect(row0.hasKittyPlaceholders, isFalse);

        // Row 2 clears Kitty cells, drops all-zero underlineColors, preserves OSC 8 URI.
        final row2 = vt.scrollback[2]!;
        expect(row2.hasKittyPlaceholders, isFalse);
        expect(row2.underlineColors, isNull);
        expect(row2.uris?[3], equals('https://example.com'));
      },
    );
  });

  group('Evict fully overwritten anonymous direct z=0 placements', () {
    test('100 consecutive anonymous a=T,C=1 frames retain only the latest', () {
      final vt = VirtualTerminal(width: 20, height: 10);
      addTearDown(vt.dispose);

      late Uint8List lastPixels;
      for (var i = 0; i < 100; i++) {
        final pixels = Uint8List.fromList([
          i,
          255 - i,
          (i * 2) & 0xFF,
          255,
          0,
          i,
          0,
          255,
          0,
          0,
          i,
          255,
          255,
          255,
          i,
          255,
        ]);
        lastPixels = pixels;
        final b64 = base64Encode(pixels);
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=2,v=2,c=4,r=2,C=1,q=2;$b64\x1b\\',
        );
      }

      expect(vt.imageRegistry.registeredImageIds, hasLength(1));
      expect(vt.imageRegistry.allPlacements, hasLength(1));
      final survivingId = vt.imageRegistry.registeredImageIds.single;
      expect(
        vt.imageRegistry.lookupImage(survivingId)?.rgbaPixels,
        equals(lastPixels),
      );
    });

    test('partial overwrite keeps the anonymous image alive', () {
      final vt = VirtualTerminal(width: 20, height: 10);
      addTearDown(vt.dispose);
      final b64 = base64Encode(Uint8List.fromList([1, 2, 3, 255]));

      // Frame 1 covers cols 0..3, rows 0..1.
      vt.writeString(
        '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=2,C=1,q=2;$b64\x1b\\',
      );
      final firstId = vt.imageRegistry.registeredImageIds.single;

      // Frame 2 covers only cols 0..1, rows 0..1 (left half).
      vt.writeString(
        '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=2,r=2,C=1,q=2;$b64\x1b\\',
      );
      expect(vt.imageRegistry.registeredImageIds, hasLength(2));
      expect(vt.imageRegistry.lookupImage(firstId), isNotNull);

      // Frame 3 covers the remaining cols 2..3, rows 0..1, evicting frame 1 via buffer scan.
      vt.writeString(
        '\x1b[1;3H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=2,r=2,C=1,q=2;$b64\x1b\\',
      );
      expect(vt.imageRegistry.lookupImage(firstId), isNull);
      expect(vt.imageRegistry.registeredImageIds, hasLength(2));
    });

    test(
      'C=0 vertical partial overwrite preserves surviving rows until fully covered',
      () {
        final vt = VirtualTerminal(width: 20, height: 10);
        addTearDown(vt.dispose);
        final b64 = base64Encode(Uint8List.fromList([9, 8, 7, 255]));

        // Frame 1 covers cols 0..3, rows 0..3 using C=0.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=4,q=2;$b64\x1b\\',
        );
        final firstId = vt.imageRegistry.registeredImageIds.single;

        // Overwrite only rows 0..1 with C=0; rows 2..3 must keep frame 1 alive.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=2,q=2;$b64\x1b\\',
        );
        expect(vt.imageRegistry.lookupImage(firstId), isNotNull);

        // Overwrite remaining rows 2..3 with C=0; frame 1 is now fully covered.
        vt.writeString(
          '\x1b[3;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=2,q=2;$b64\x1b\\',
        );
        expect(vt.imageRegistry.lookupImage(firstId), isNull);
      },
    );

    test(
      'tall anonymous image with rows in scrollback survives on-screen overwrite',
      () {
        final vt = VirtualTerminal(
          width: 20,
          height: 4,
          maxScrollbackLines: 20,
        );
        addTearDown(vt.dispose);
        final b64 = base64Encode(Uint8List.fromList([4, 5, 6, 255]));

        // Place a 4-row anonymous image at row 0, then push its top 2 rows into scrollback.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=4,C=1,q=2;$b64\x1b\\',
        );
        final firstId = vt.imageRegistry.registeredImageIds.single;
        vt.writeString('\x1b[4;1H\r\n\r\n');
        expect(vt.scrollback.retainedLines, equals(2));

        // Overwrite the visible bottom rows (rows 0..1 on screen).
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=2,C=1,q=2;$b64\x1b\\',
        );
        expect(vt.imageRegistry.lookupImage(firstId), isNotNull);
      },
    );

    test('_allocateAutoId skips in-flight chunked explicit high-ID upload', () {
      final replies = <String>[];
      final vt = VirtualTerminal(width: 20, height: 10, onReply: replies.add);
      addTearDown(vt.dispose);

      final pixels = Uint8List.fromList([11, 22, 33, 255]);
      final b64 = base64Encode(pixels);
      final chunk1 = b64.substring(0, 4);
      final chunk2 = b64.substring(4);

      // Start chunked explicit upload with the first auto-ID (0x80000001 = 2147483649).
      vt.writeString(
        '\x1b_Ga=t,t=d,f=32,s=1,v=1,i=2147483649,m=1;$chunk1\x1b\\',
      );
      // Interleaved anonymous upload must not clobber the pending high-ID upload.
      vt.writeString(
        '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=2,r=1,C=1,q=2;$b64\x1b\\',
      );
      // Complete the explicit chunked upload.
      vt.writeString('\x1b_Gi=2147483649,m=0;$chunk2\x1b\\');

      expect(replies, equals(['\x1b_Gi=2147483649;OK\x1b\\']));
      expect(
        vt.imageRegistry.lookupImage(2147483649)?.rgbaPixels,
        equals(pixels),
      );
    });

    test(
      'overwriting an anonymous parent with a relative child keeps parent and child alive',
      () {
        final vt = VirtualTerminal(width: 20, height: 10);
        addTearDown(vt.dispose);
        final b64 = base64Encode(Uint8List.fromList([7, 7, 7, 255]));

        // Anonymous parent image at (0, 0) with placementId p=1.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,p=1,c=4,r=2,C=1,q=2;$b64\x1b\\',
        );
        final parentId = vt.imageRegistry.registeredImageIds.single;

        // Child image i=50 placed relative to (parentId, 1).
        vt.writeString(
          '\x1b_Ga=T,t=d,f=32,s=1,v=1,i=50,p=2,P=$parentId,Q=1,c=1,r=1,q=2;$b64\x1b\\',
        );

        // Overwrite the parent's rect with another anonymous image.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=2,C=1,q=2;$b64\x1b\\',
        );
        expect(vt.imageRegistry.lookupImage(parentId), isNotNull);
        expect(vt.imageRegistry.lookupPlacement(50, 2), isNotNull);
      },
    );

    test(
      'overwriting an in-flight async anonymous t=t frame cancels it cleanly without resurrection',
      () async {
        shutdownKittyMediaWorker();
        addTearDown(shutdownKittyMediaWorker);

        final p1 = Uint8List.fromList([1, 1, 1, 255]);
        final p2 = Uint8List.fromList([2, 2, 2, 255]);
        final f1 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-anon-async-1-$pid.rgba',
        )..writeAsBytesSync(p1);
        final f2 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-anon-async-2-$pid.rgba',
        )..writeAsBytesSync(p2);
        addTearDown(() {
          if (f1.existsSync()) f1.deleteSync();
          if (f2.existsSync()) f2.deleteSync();
        });

        final ready = Completer<void>();
        late final VirtualTerminal vt;
        vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
        );
        addTearDown(vt.dispose);
        vt.addListener(() {
          if (vt.imageRegistry.registeredImageIds.length == 1) {
            final id = vt.imageRegistry.registeredImageIds.single;
            final data = vt.imageRegistry.lookupImage(id);
            if (data != null &&
                data.rgbaPixels.isNotEmpty &&
                !ready.isCompleted) {
              ready.complete();
            }
          }
        });

        // Queue async anonymous frame 1, then immediately overwrite with async frame 2.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=t,f=32,s=1,v=1,c=4,r=2,C=1,q=2;'
          '${base64Encode(utf8.encode(f1.path))}\x1b\\',
        );
        final firstId = vt.imageRegistry.registeredImageIds.single;
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=t,f=32,s=1,v=1,c=4,r=2,C=1,q=2;'
          '${base64Encode(utf8.encode(f2.path))}\x1b\\',
        );
        expect(vt.imageRegistry.lookupImage(firstId), isNull);

        await ready.future.timeout(const Duration(seconds: 5));
        expect(vt.imageRegistry.lookupImage(firstId), isNull);
        expect(vt.imageRegistry.registeredImageIds, hasLength(1));
        final survivingId = vt.imageRegistry.registeredImageIds.single;
        expect(
          vt.imageRegistry.lookupImage(survivingId)?.rgbaPixels,
          equals(p2),
        );
      },
    );

    test(
      'explicit high ID and image-numbered placements are never auto-evicted',
      () {
        final vt = VirtualTerminal(width: 20, height: 10);
        addTearDown(vt.dispose);
        final b64 = base64Encode(Uint8List.fromList([1, 2, 3, 255]));

        // Explicit ID >= 0x80000000.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,i=2147483649,c=4,r=2,C=1,q=2;$b64\x1b\\',
        );
        // Image number I=7.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,I=7,c=4,r=2,C=1,q=2;$b64\x1b\\',
        );
        // Overwrite with a new anonymous frame covering the exact same rect.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=2,C=1,q=2;$b64\x1b\\',
        );

        expect(vt.imageRegistry.lookupImage(2147483649), isNotNull);
        expect(vt.imageRegistry.registeredImageIds, hasLength(3));
      },
    );

    test('non-clear text erasure (EL) does not evict anonymous z=0 image', () {
      final vt = VirtualTerminal(width: 20, height: 10);
      addTearDown(vt.dispose);
      final b64 = base64Encode(Uint8List.fromList([1, 2, 3, 255]));

      vt.writeString(
        '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=1,C=1,q=2;$b64\x1b\\',
      );
      expect(vt.imageRegistry.registeredImageIds, hasLength(1));

      vt.writeString('\x1b[1;1H\x1b[2K');
      expect(vt.imageRegistry.registeredImageIds, hasLength(1));
    });

    test('alt-screen frames do not evict primary-screen anonymous images', () {
      final vt = VirtualTerminal(width: 20, height: 10);
      addTearDown(vt.dispose);
      final b64 = base64Encode(Uint8List.fromList([1, 2, 3, 255]));

      vt.writeString(
        '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=2,C=1,q=2;$b64\x1b\\',
      );
      expect(vt.imageRegistry.registeredImageIds, hasLength(1));

      // Switch to alt screen and write an anonymous frame at (0, 0).
      vt.writeString(
        '\x1b[?1049h\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=2,C=1,q=2;$b64\x1b\\',
      );
      expect(vt.imageRegistry.registeredImageIds, hasLength(2));
    });

    test(
      'overwriting stale placement rect after ICH shift keeps live anonymous cells',
      () {
        final vt = VirtualTerminal(width: 20, height: 6);
        addTearDown(vt.dispose);
        final p1 = base64Encode(Uint8List.fromList([1, 0, 0, 255]));
        final p2 = base64Encode(Uint8List.fromList([2, 0, 0, 255]));

        // Place anonymous 4x1 image at (0, 0).
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=1,C=1,q=2;$p1\x1b\\',
        );
        final idA = vt.imageRegistry.registeredImageIds.single;

        // Shift row 0 right by 2 cells via ICH so A now occupies cols 2..5.
        vt.writeString('\x1b[1;1H\x1b[2@');

        // Overwrite the original (stale) 4x1 rect at cols 0..3; cols 4..5 remain live.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=1,C=1,q=2;$p2\x1b\\',
        );
        expect(vt.imageRegistry.lookupImage(idA), isNotNull);
      },
    );

    test(
      '_allocateAutoId skips more than 64 occupied explicit high IDs without colliding',
      () {
        final vt = VirtualTerminal(width: 10, height: 4);
        addTearDown(vt.dispose);
        final p1 = base64Encode(Uint8List.fromList([1, 2, 3, 255]));

        // Occupy 65 sequential explicit high IDs: 0x80000001..0x80000041.
        for (var i = 1; i <= 65; i++) {
          final id = 0x80000000 + i;
          vt.writeString('\x1b_Ga=t,t=d,f=32,s=1,v=1,i=$id,q=2;$p1\x1b\\');
        }
        expect(vt.imageRegistry.registeredImageIds, hasLength(65));

        // Next anonymous upload must allocate a fresh 66th ID instead of colliding.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=2,r=1,C=1,q=2;$p1\x1b\\',
        );
        expect(vt.imageRegistry.registeredImageIds, hasLength(66));
      },
    );

    test(
      'placement-preservation guards keep anonymous images with virtual, non-zero z, or opposite-screen placements',
      () {
        final vt = VirtualTerminal(width: 20, height: 6);
        addTearDown(vt.dispose);
        final p1 = base64Encode(Uint8List.fromList([1, 0, 0, 255]));
        final p2 = base64Encode(Uint8List.fromList([2, 0, 0, 255]));

        // Anonymous direct z=0 image with an added virtual placement.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=2,r=1,C=1,q=2;$p1\x1b\\',
        );
        final idWithVirtual = vt.imageRegistry.registeredImageIds.single;
        vt.imageRegistry.registerPlacement(
          KittyPlacement(
            imageId: idWithVirtual,
            placementId: 2,
            isVirtual: true,
            cols: 1,
            rows: 1,
          ),
        );

        // Anonymous direct z=0 image with an added non-zero zIndex placement.
        vt.writeString(
          '\x1b[2;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=2,r=1,C=1,q=2;$p1\x1b\\',
        );
        final idWithOverlay = vt.imageRegistry.registeredImageIds.firstWhere(
          (id) => id != idWithVirtual,
        );
        vt.imageRegistry.registerPlacement(
          KittyPlacement(
            imageId: idWithOverlay,
            placementId: 2,
            zIndex: 5,
            cols: 1,
            rows: 1,
          ),
        );

        // Anonymous direct z=0 image with an added alt-screen placement.
        vt.writeString(
          '\x1b[3;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=2,r=1,C=1,q=2;$p1\x1b\\',
        );
        final idWithAlt = vt.imageRegistry.registeredImageIds.firstWhere(
          (id) => id != idWithVirtual && id != idWithOverlay,
        );
        vt.imageRegistry.registerPlacement(
          KittyPlacement(
            imageId: idWithAlt,
            placementId: 2,
            isAltScreen: true,
            cols: 1,
            rows: 1,
          ),
        );

        // Overwrite all three primary direct z=0 rects completely.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=2,r=3,C=1,q=2;$p2\x1b\\',
        );

        expect(vt.imageRegistry.lookupImage(idWithVirtual), isNotNull);
        expect(vt.imageRegistry.lookupImage(idWithOverlay), isNotNull);
        expect(vt.imageRegistry.lookupImage(idWithAlt), isNotNull);
      },
    );

    test(
      'tall C=0 frame overwriting all rows of anonymous image evicts it even after scroll',
      () {
        final vt = VirtualTerminal(
          width: 10,
          height: 4,
          maxScrollbackLines: 20,
        );
        addTearDown(vt.dispose);
        final p1 = base64Encode(Uint8List.fromList([1, 0, 0, 255]));
        final p2 = base64Encode(Uint8List.fromList([2, 0, 0, 255]));

        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=4,C=1,q=2;$p1\x1b\\',
        );
        final idA = vt.imageRegistry.registeredImageIds.single;

        // Overwrites all 4 rows of A before scrolling row 0 of B into scrollback.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=4,r=5,q=2;$p2\x1b\\',
        );

        expect(vt.imageRegistry.lookupImage(idA), isNull);
      },
    );

    test(
      'multi-placement anonymous image survives when only one placement is overwritten',
      () {
        final vt = VirtualTerminal(width: 20, height: 6);
        addTearDown(vt.dispose);
        final p1 = base64Encode(Uint8List.fromList([1, 0, 0, 255]));
        final p2 = base64Encode(Uint8List.fromList([2, 0, 0, 255]));

        // Place anonymous image at (0, 0) with p=1.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=2,r=1,p=1,C=1,q=2;$p1\x1b\\',
        );
        final idA = vt.imageRegistry.registeredImageIds.single;

        // Place a second placement p=2 of the same anonymous image at (10, 0).
        vt.writeString('\x1b[1;11H\x1b_Ga=p,i=$idA,c=2,r=1,p=2,C=1,q=2\x1b\\');

        // Overwrite only placement p=1 at (0, 0).
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=d,f=32,s=1,v=1,c=2,r=1,C=1,q=2;$p2\x1b\\',
        );

        expect(vt.imageRegistry.lookupImage(idA), isNotNull);
      },
    );
  });
}
