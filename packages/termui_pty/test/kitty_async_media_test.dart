import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:termui/termui.dart' show KittyImageData;
import 'package:termui_pty/src/kitty_medium_io.dart'
    hide shutdownKittyMediaWorker;
import 'package:termui_pty/src/kitty_medium_posix.dart';
import 'package:termui_pty/src/kitty_shm_macos.dart';
import 'package:termui_pty/termui_pty.dart';
import 'package:test/test.dart';

void main() {
  group('Kitty async local media edge cases & worker bounds', () {
    tearDown(shutdownKittyMediaWorker);

    test(
      'H1: rolls back I= mapping, a=t,U=1 virtual placement, and a=T,p=0 without erasing sibling placements',
      () async {
        final replies = <String>[];
        var nextErrCompleter = Completer<String>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply.contains('ENOENT') && !nextErrCompleter.isCompleted) {
              nextErrCompleter.complete(reply);
            }
          },
        );
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-h1-missing-$pid.rgba';
        final missingB64 = base64Encode(utf8.encode(missingPath));

        // H1a: valid I=77 followed by failing async I=77 restores I=77 mapping.
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,I=77;${base64Encode(const [9, 8, 7, 255])}\x1b\\',
        );
        vt.writeString('\x1b_Ga=t,f=32,s=1,v=1,I=77,t=t;$missingB64\x1b\\');
        await nextErrCompleter.future.timeout(const Duration(seconds: 5));
        vt.writeString('\x1b_Ga=p,I=77,p=5,c=1,r=1;\x1b\\');
        expect(replies.last, contains(';OK'));

        // H1b: failing async a=t,U=1,i=501,p=9 removes leaked virtual placement.
        nextErrCompleter = Completer<String>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=501;${base64Encode(const [1, 2, 3, 255])}\x1b\\',
        );
        vt.writeString(
          '\x1b_Ga=t,U=1,f=32,s=1,v=1,i=501,p=9,c=1,r=1,t=t;$missingB64\x1b\\',
        );
        await nextErrCompleter.future.timeout(const Duration(seconds: 5));
        expect(vt.imageRegistry.lookupPlacement(501, 9), isNull);

        // H1c: failing async a=T,p=0 on row 2 preserves sibling placement p=1 on row 1.
        nextErrCompleter = Completer<String>();
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,f=32,s=1,v=1,i=502,p=1,c=1,r=1;'
          '${base64Encode(const [4, 5, 6, 255])}\x1b\\',
        );
        final row1Before = vt.buffer.getCharacter(0, 0);
        vt.writeString(
          '\x1b[2;1H\x1b_Ga=T,f=32,s=1,v=1,i=502,p=0,c=1,r=1,t=t;$missingB64\x1b\\',
        );
        await nextErrCompleter.future.timeout(const Duration(seconds: 5));
        expect(vt.imageRegistry.lookupPlacement(502, 1), isNotNull);
        expect(vt.buffer.getCharacter(0, 0), equals(row1Before));
        expect(vt.buffer.getCharacter(0, 1), equals(' '));
      },
    );

    test(
      'H2: pipelined a=f,c=1 and a=c materialize async root on demand without EINVAL or double-charging maxAnimationBytes',
      () async {
        final rootPixels = Uint8List.fromList([
          10, 20, 30, 255, 40, 50, 60, 255, //
          70, 80, 90, 255, 100, 110, 120, 255,
        ]);
        final frame2Pixels = Uint8List.fromList(List<int>.filled(16, 0x80));
        final asyncFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-h2-async-$pid.rgba',
        )..writeAsBytesSync(rootPixels);
        final syncFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-h2-sync-$pid.rgba',
        )..writeAsBytesSync(rootPixels);
        addTearDown(() {
          if (asyncFile.existsSync()) asyncFile.deleteSync();
          if (syncFile.existsSync()) syncFile.deleteSync();
        });

        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: replies.add,
        );
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=510,t=t;'
          '${base64Encode(utf8.encode(asyncFile.path))}\x1b\\',
        );
        vt.writeString(
          '\x1b_Ga=f,i=510,c=1,f=32,s=2,v=2;${base64Encode(frame2Pixels)}\x1b\\',
        );
        vt.writeString('\x1b_Ga=c,i=510,r=1,c=2,w=2,h=2;\x1b\\');

        expect(replies.where((r) => r.contains('EINVAL')), isEmpty);
        expect(replies.where((r) => r.contains('ENOENT')), isEmpty);
        expect(replies.where((r) => r.contains(';OK')).length, equals(3));

        // Compare totalAnimationBytes against an identical synchronous terminal.
        final syncVt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: false,
        );
        syncVt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=510,t=t;'
          '${base64Encode(utf8.encode(syncFile.path))}\x1b\\',
        );
        syncVt.writeString(
          '\x1b_Ga=f,i=510,c=1,f=32,s=2,v=2;${base64Encode(frame2Pixels)}\x1b\\',
        );
        syncVt.writeString('\x1b_Ga=c,i=510,r=1,c=2,w=2,h=2;\x1b\\');

        expect(
          vt.imageRegistry.totalAnimationBytes,
          equals(syncVt.imageRegistry.totalAnimationBytes),
        );
      },
    );

    test(
      'M1 & M2: enforces kittyMediumSliceFitsBounds, queue cap (64), FIFO ordering, and policy revocation',
      () async {
        // 1. Pure-Dart bounds helper checks offset, size, minBytes, maxBytes.
        expect(
          kittyMediumSliceFitsBounds(
            4,
            offset: 0,
            size: 2,
            minBytes: 4,
            maxBytes: 1024,
          ),
          isFalse,
        );
        expect(
          kittyMediumSliceFitsBounds(
            4,
            offset: 0,
            size: 4,
            minBytes: 4,
            maxBytes: 1024,
          ),
          isTrue,
        );

        final f1 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-q1-$pid.rgba',
        )..writeAsBytesSync(const [1, 2, 3, 255]);
        final f2 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-q2-$pid.rgba',
        )..writeAsBytesSync(const [4, 5, 6, 255]);
        final badSizeFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-badsize-$pid.rgba',
        )..writeAsBytesSync(const [7, 8, 9, 255]);
        addTearDown(() {
          for (final f in [f1, f2, badSizeFile]) {
            if (f.existsSync()) f.deleteSync();
          }
        });

        // 2. Superseded job with size: 2 < minBytes: 4 must preserve badSizeFile.
        var badNeeded = true;
        final j1 = readPlatformKittyMediumAsync(
          't',
          Uint8List.fromList(utf8.encode(f1.path)),
          maxBytes: 1024,
          unlink: false,
          format: 32,
          expectedWidth: 1,
          expectedHeight: 1,
        );
        final j2 = readPlatformKittyMediumAsync(
          't',
          Uint8List.fromList(utf8.encode(badSizeFile.path)),
          maxBytes: 1024,
          offset: 0,
          size: 2,
          unlink: true,
          format: 32,
          expectedWidth: 1,
          expectedHeight: 1,
          isStillNeeded: () => badNeeded,
        );
        badNeeded = false;
        final j3 = readPlatformKittyMediumAsync(
          't',
          Uint8List.fromList(utf8.encode(f2.path)),
          maxBytes: 1024,
          unlink: false,
          format: 32,
          expectedWidth: 1,
          expectedHeight: 1,
        );
        final res = await Future.wait([j1, j2, j3]);
        expect(res[1], isA<KittyMediumReadCancelled>());
        expect(badSizeFile.existsSync(), isTrue);

        // 3. FIFO ordering across queued jobs and 64-job queue cap.
        final completionOrder = <int>[];
        final jobs = <Future<KittyMediumReadResult>>[];
        for (var i = 0; i < 66; i++) {
          final idx = i;
          final fut = readPlatformKittyMediumAsync(
            't',
            Uint8List.fromList(utf8.encode(f1.path)),
            maxBytes: 1024,
            unlink: false,
            format: 32,
            expectedWidth: 1,
            expectedHeight: 1,
          );
          unawaited(fut.then((_) => completionOrder.add(idx)));
          jobs.add(fut);
        }
        final cappedResults = await Future.wait(jobs);
        expect(cappedResults.last, isA<KittyMediumReadTooLarge>());
        // First 3 queued jobs must complete in FIFO order (0 < 1 < 2).
        expect(
          completionOrder.indexOf(0),
          lessThan(completionOrder.indexOf(1)),
        );
        expect(
          completionOrder.indexOf(1),
          lessThan(completionOrder.indexOf(2)),
        );

        // 4. Runtime revocation of allowLocalKittyFiles / allowLocalKittyShm.
        var allowed = true;
        final blocker = readPlatformKittyMediumAsync(
          't',
          Uint8List.fromList(utf8.encode(f1.path)),
          maxBytes: 1024,
          unlink: false,
          format: 32,
          expectedWidth: 1,
          expectedHeight: 1,
        );
        final revoked = readPlatformKittyMediumAsync(
          'f',
          Uint8List.fromList(utf8.encode(f2.path)),
          maxBytes: 1024,
          unlink: false,
          format: 32,
          expectedWidth: 1,
          expectedHeight: 1,
          isAllowed: () => allowed,
        );
        allowed = false;
        final revokedResults = await Future.wait([blocker, revoked]);
        expect(revokedResults[1], isA<KittyMediumReadUnsupported>());
      },
    );

    test(
      'M2: unlinkPosixKittyFile enforces symlink and size-bounds guards',
      () {
        final dir = Directory.systemTemp.createTempSync('kitty-unlink-$pid-');
        addTearDown(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });
        final target = File('${dir.path}/tty-graphics-protocol-real.rgba')
          ..writeAsBytesSync(const [1, 2, 3, 4]);
        final link = Link('${dir.path}/tty-graphics-protocol-link.rgba')
          ..createSync(target.path);

        // Symlink must be rejected and target preserved.
        expect(
          unlinkPosixKittyFile(
            rootDir: dir.path,
            relativeSegments: const <String>[],
            leafName: 'tty-graphics-protocol-link.rgba',
            minBytes: 4,
            maxBytes: 1024,
          ),
          isFalse,
        );
        expect(link.existsSync(), isTrue);
        expect(target.existsSync(), isTrue);

        // Size-bound mismatch (size: 2 < minBytes: 4) preserves target.
        expect(
          unlinkPosixKittyFile(
            rootDir: dir.path,
            relativeSegments: const <String>[],
            leafName: 'tty-graphics-protocol-real.rgba',
            size: 2,
            minBytes: 4,
            maxBytes: 1024,
          ),
          isFalse,
        );
        expect(target.existsSync(), isTrue);

        // Valid regular file matching bounds is unlinked.
        expect(
          unlinkPosixKittyFile(
            rootDir: dir.path,
            relativeSegments: const <String>[],
            leafName: 'tty-graphics-protocol-real.rgba',
            minBytes: 4,
            maxBytes: 1024,
          ),
          isTrue,
        );
        expect(target.existsSync(), isFalse);
      },
      skip: Platform.isWindows ? 'POSIX-only unlinkPosixKittyFile' : null,
    );

    test(
      'materialized t=t path recreated after ;OK is not deleted by delayed worker unlink',
      () async {
        final rootPixels = Uint8List.fromList(List<int>.filled(16, 0xAA));
        final frame2Pixels = Uint8List.fromList(List<int>.filled(16, 0x80));
        final reusedFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-h2-reuse-$pid.rgba',
        )..writeAsBytesSync(rootPixels);
        final triggerFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-h2-trig-$pid.rgba',
        )..writeAsBytesSync(rootPixels);
        addTearDown(() {
          if (reusedFile.existsSync()) reusedFile.deleteSync();
          if (triggerFile.existsSync()) triggerFile.deleteSync();
        });

        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: replies.add,
        );

        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=600,t=t;'
          '${base64Encode(utf8.encode(reusedFile.path))}\x1b\\',
        );
        vt.writeString(
          '\x1b_Ga=f,i=600,c=1,f=32,s=2,v=2;${base64Encode(frame2Pixels)}\x1b\\',
        );

        expect(replies.where((r) => r.contains(';OK')).length, equals(2));
        expect(reusedFile.existsSync(), isFalse);

        // Client immediately reuses the temp filename after receiving ;OK.
        reusedFile.writeAsBytesSync(rootPixels);
        expect(reusedFile.existsSync(), isTrue);

        // Pump the worker to verify no delayed unlink deletes the reused path.
        final triggerDone = Completer<void>();
        final vt2 = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            if (reply.contains('i=601') && !triggerDone.isCompleted) {
              triggerDone.complete();
            }
          },
        );
        vt2.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=601,t=t;'
          '${base64Encode(utf8.encode(triggerFile.path))}\x1b\\',
        );
        await triggerDone.future.timeout(const Duration(seconds: 5));

        expect(
          reusedFile.existsSync(),
          isTrue,
          reason:
              'Delayed worker unlink must not delete a path reused after ;OK',
        );
      },
    );

    test(
      'failing second overlapping async a=T does not leak first uncommitted placement',
      () async {
        final errCompleter = Completer<String>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            if (reply.contains('ENOENT') && !errCompleter.isCompleted) {
              errCompleter.complete(reply);
            }
          },
        );
        final goodFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-overlap-good-$pid.rgba',
        )..writeAsBytesSync(const [1, 2, 3, 255]);
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-overlap-missing-$pid.rgba';
        addTearDown(() {
          if (goodFile.existsSync()) goodFile.deleteSync();
        });

        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=603;${base64Encode(const [9, 9, 9, 255])}\x1b\\',
        );
        expect(vt.imageRegistry.lookupPlacement(603, 1), isNull);

        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,f=32,s=1,v=1,i=603,p=1,c=1,r=1,t=t;'
          '${base64Encode(utf8.encode(goodFile.path))}\x1b\\',
        );
        vt.writeString(
          '\x1b[2;1H\x1b_Ga=T,f=32,s=1,v=1,i=603,p=1,c=1,r=1,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\',
        );
        await errCompleter.future.timeout(const Duration(seconds: 5));

        expect(vt.imageRegistry.lookupPlacement(603, 1), isNull);
      },
    );

    test(
      'unlinkMacosPosixShm rejects negative bounds and invalid shm names',
      () {
        expect(
          unlinkMacosPosixShm('/tty-graphics-protocol-test', offset: -1),
          isFalse,
        );
        expect(
          unlinkMacosPosixShm('/tty-graphics-protocol-test', size: -1),
          isFalse,
        );
        expect(unlinkMacosPosixShm(''), isFalse);
        expect(unlinkMacosPosixShm('/nested/path'), isFalse);
      },
    );

    test(
      '4K RGBA32 (>16 MiB, <=64 MiB) local t=t uploads succeed in async and sync modes without rollback while >64 MiB still returns EFBIG',
      () async {
        const previewW = 1920;
        const previewH = 1080;
        const fullW = 3840;
        const fullH = 2160;
        const fullBytes = fullW * fullH * 4; // 33,177,600 bytes (~31.6 MiB)

        File createSparseRgba(String name, int byteLength) {
          final file = File(
            '${Directory.systemTemp.path}/tty-graphics-protocol-$name-$pid.rgba',
          );
          final raf = file.openSync(mode: FileMode.write);
          try {
            raf.truncateSync(byteLength);
          } finally {
            raf.closeSync();
          }
          addTearDown(() {
            if (file.existsSync()) file.deleteSync();
          });
          return file;
        }

        final previewFile = createSparseRgba(
          '4k-preview',
          previewW * previewH * 4,
        );
        final fullAsyncFile = createSparseRgba('4k-full-async', fullBytes);
        final fullSyncFile = createSparseRgba('4k-full-sync', fullBytes);
        final tooBigFile = createSparseRgba('over-64m', 64 * 1024 * 1024 + 64);

        // 1. Async mode: mirrors peng-tui upgrading from a half-res 1080p frame
        // (i=700) to a full-res 4K frame (i=701) and freeing i=700.
        final replies = <String>[];
        final previewReply = Completer<String>();
        final fullReply = Completer<String>();
        final tooBigReply = Completer<String>();
        final vt = VirtualTerminal(
          width: 40,
          height: 20,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply.contains('i=700,') && !previewReply.isCompleted) {
              previewReply.complete(reply);
            } else if (reply.contains('i=701,') && !fullReply.isCompleted) {
              fullReply.complete(reply);
            } else if (reply.contains('i=703;') && !tooBigReply.isCompleted) {
              tooBigReply.complete(reply);
            }
          },
        );

        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,f=32,s=$previewW,v=$previewH,i=700,p=1,c=20,r=10,t=t;'
          '${base64Encode(utf8.encode(previewFile.path))}\x1b\\',
        );
        expect(
          await previewReply.future.timeout(const Duration(seconds: 5)),
          equals('\x1b_Gi=700,p=1;OK\x1b\\'),
        );

        // Replace with full 4K frame and delete the old half-res image.
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,f=32,s=$fullW,v=$fullH,i=701,p=1,c=20,r=10,t=t;'
          '${base64Encode(utf8.encode(fullAsyncFile.path))}\x1b\\',
        );
        vt.writeString('\x1b_Ga=d,d=I,i=700;\x1b\\');

        expect(
          await fullReply.future.timeout(const Duration(seconds: 5)),
          equals('\x1b_Gi=701,p=1;OK\x1b\\'),
        );
        final fullImg = vt.imageRegistry.lookupImage(701);
        expect(fullImg, isNotNull);
        expect(fullImg!.pixelWidth, equals(fullW));
        expect(fullImg.pixelHeight, equals(fullH));
        expect(fullImg.rgbaPixels.length, equals(fullBytes));
        expect(vt.imageRegistry.lookupPlacement(701, 1), isNotNull);
        expect(vt.imageRegistry.lookupImage(700), isNull);
        expect(vt.imageRegistry.lookupPlacement(700, 1), isNull);
        expect(previewFile.existsSync(), isFalse);
        expect(fullAsyncFile.existsSync(), isFalse);

        // 2. Oversized (> 64 MiB) upload still fails with EFBIG and preserves file.
        vt.writeString(
          '\x1b_Ga=t,f=32,s=4096,v=4096,i=703,t=t;'
          '${base64Encode(utf8.encode(tooBigFile.path))}\x1b\\',
        );
        expect(
          await tooBigReply.future.timeout(const Duration(seconds: 5)),
          equals('\x1b_Gi=703;EFBIG:payload too large\x1b\\'),
        );
        expect(vt.imageRegistry.lookupImage(703), isNull);
        expect(tooBigFile.existsSync(), isTrue);
        expect(
          replies,
          equals(<String>[
            '\x1b_Gi=700,p=1;OK\x1b\\',
            '\x1b_Gi=701,p=1;OK\x1b\\',
            '\x1b_Gi=703;EFBIG:payload too large\x1b\\',
          ]),
        );

        // 3. Synchronous mode: 4K RGBA32 t=t upload succeeds directly.
        final syncReplies = <String>[];
        final syncVt = VirtualTerminal(
          width: 40,
          height: 20,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: false,
          onReply: syncReplies.add,
        );
        syncVt.writeString(
          '\x1b_Ga=t,f=32,s=$fullW,v=$fullH,i=702,t=t;'
          '${base64Encode(utf8.encode(fullSyncFile.path))}\x1b\\',
        );
        expect(syncReplies, equals(['\x1b_Gi=702;OK\x1b\\']));
        final syncImg = syncVt.imageRegistry.lookupImage(702);
        expect(syncImg, isNotNull);
        expect(syncImg!.rgbaPixels.length, equals(fullBytes));
        expect(fullSyncFile.existsSync(), isFalse);
      },
    );

    test(
      'async local t=t RGB24 (f=24) upload expands in-place to RGBA32 and unlinks temp file',
      () async {
        const width = 5;
        const height = 3; // 15 pixels (tests 4-pixel aligned + 3-pixel tail)
        final rgb = Uint8List.fromList(
          List<int>.generate(width * height * 3, (i) => (i * 29 + 7) & 0xFF),
        );
        final expectedRgba = Uint8List(width * height * 4);
        for (var i = 0; i < width * height; i++) {
          expectedRgba[i * 4] = rgb[i * 3];
          expectedRgba[i * 4 + 1] = rgb[i * 3 + 1];
          expectedRgba[i * 4 + 2] = rgb[i * 3 + 2];
          expectedRgba[i * 4 + 3] = 255;
        }
        final rgbFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-async-rgb24-$pid.rgb',
        )..writeAsBytesSync(rgb);
        addTearDown(() {
          if (rgbFile.existsSync()) rgbFile.deleteSync();
        });

        final replies = <String>[];
        final done = Completer<void>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (!done.isCompleted) done.complete();
          },
        );

        vt.writeString(
          '\x1b_Ga=T,f=24,s=$width,v=$height,i=710,p=1,c=2,r=2,t=t;'
          '${base64Encode(utf8.encode(rgbFile.path))}\x1b\\',
        );
        await done.future.timeout(const Duration(seconds: 5));

        expect(replies, equals(<String>['\x1b_Gi=710,p=1;OK\x1b\\']));
        final img = vt.imageRegistry.lookupImage(710);
        expect(img, isNotNull);
        expect(img!.format, equals(KittyImageData.formatRgb24));
        expect(img.rgbaPixels, equals(rgb));
        expect(img.toRgba32Bytes(), equals(expectedRgba));
        expect(rgbFile.existsSync(), isFalse);
      },
    );

    test(
      'convertKittyRgb24ToRgba32 handles aligned, tail, and unaligned sublistView inputs',
      () {
        for (final pixelCount in const <int>[0, 1, 2, 3, 4, 5, 7, 8, 257]) {
          final raw = Uint8List.fromList(
            List<int>.generate(pixelCount * 3 + 3, (i) => (i * 41 + 19) & 0xFF),
          );
          final alignedView = Uint8List.sublistView(raw, 0, pixelCount * 3);
          final unalignedView = Uint8List.sublistView(
            raw,
            1,
            1 + pixelCount * 3,
          );

          final alignedOut = convertKittyRgb24ToRgba32(alignedView, pixelCount);
          final unalignedOut = convertKittyRgb24ToRgba32(
            unalignedView,
            pixelCount,
          );

          expect(alignedOut.length, equals(pixelCount * 4));
          expect(unalignedOut.length, equals(pixelCount * 4));
          for (var i = 0; i < pixelCount; i++) {
            expect(alignedOut[i * 4], equals(alignedView[i * 3]));
            expect(alignedOut[i * 4 + 1], equals(alignedView[i * 3 + 1]));
            expect(alignedOut[i * 4 + 2], equals(alignedView[i * 3 + 2]));
            expect(alignedOut[i * 4 + 3], equals(255));

            expect(unalignedOut[i * 4], equals(unalignedView[i * 3]));
            expect(unalignedOut[i * 4 + 1], equals(unalignedView[i * 3 + 1]));
            expect(unalignedOut[i * 4 + 2], equals(unalignedView[i * 3 + 2]));
            expect(unalignedOut[i * 4 + 3], equals(255));
          }
        }

        // Short sublistView backed by a larger ByteBuffer must throw RangeError
        // on both aligned and unaligned views (never read past rgb.length).
        final backing = Uint8List(64);
        final shortAligned = Uint8List.sublistView(backing, 0, 11);
        final shortUnaligned = Uint8List.sublistView(backing, 1, 12);
        expect(
          () => convertKittyRgb24ToRgba32(shortAligned, 4),
          throwsRangeError,
        );
        expect(
          () => convertKittyRgb24ToRgba32(shortUnaligned, 4),
          throwsRangeError,
        );
        expect(() => convertKittyRgb24ToRgba32(backing, -1), throwsRangeError);
      },
    );

    test(
      'async local t=t RGB24 (f=24) rolls back on short (EINVAL) and oversized (EFBIG) files and preserves files',
      () async {
        final replies = <String>[];
        final shortReply = Completer<String>();
        final bigReply = Completer<String>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply.contains('i=711,p=1;') && !shortReply.isCompleted) {
              shortReply.complete(reply);
            } else if (reply.contains('i=712;') && !bigReply.isCompleted) {
              bigReply.complete(reply);
            }
          },
        );

        // Seed existing image i=711 so we can verify rollback restores it.
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=711;${base64Encode(const [9, 8, 7, 255])}\x1b\\',
        );
        final origBytes = Uint8List.fromList(
          vt.imageRegistry.lookupImage(711)!.rgbaPixels,
        );

        final shortFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-rgb24-short-$pid.rgb',
        )..writeAsBytesSync(const <int>[1, 2, 3, 4, 5]); // needs 12 bytes for 2x2
        final tooBigFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-rgb24-big-$pid.rgb',
        );
        final raf = tooBigFile.openSync(mode: FileMode.write);
        try {
          raf.truncateSync(64 * 1024 * 1024 + 1);
        } finally {
          raf.closeSync();
        }
        addTearDown(() {
          if (shortFile.existsSync()) shortFile.deleteSync();
          if (tooBigFile.existsSync()) tooBigFile.deleteSync();
        });

        // 1. Short RGB24 file rolls back i=711 to origBytes and preserves file.
        vt.writeString(
          '\x1b_Ga=T,f=24,s=2,v=2,i=711,p=1,c=1,r=1,t=t;'
          '${base64Encode(utf8.encode(shortFile.path))}\x1b\\',
        );
        expect(
          await shortReply.future.timeout(const Duration(seconds: 5)),
          contains('EINVAL'),
        );
        expect(
          vt.imageRegistry.lookupImage(711)!.rgbaPixels,
          equals(origBytes),
        );
        expect(vt.imageRegistry.lookupPlacement(711, 1), isNull);
        expect(shortFile.existsSync(), isTrue);

        // 2. Oversized RGB24 file (> 64 MiB) returns EFBIG and preserves file.
        vt.writeString(
          '\x1b_Ga=t,f=24,s=4096,v=4096,i=712,t=t;'
          '${base64Encode(utf8.encode(tooBigFile.path))}\x1b\\',
        );
        expect(
          await bigReply.future.timeout(const Duration(seconds: 5)),
          equals('\x1b_Gi=712;EFBIG:payload too large\x1b\\'),
        );
        expect(vt.imageRegistry.lookupImage(712), isNull);
        expect(tooBigFile.existsSync(), isTrue);
        expect(
          replies,
          equals(<String>[
            '\x1b_Gi=711;OK\x1b\\',
            '\x1b_Gi=711,p=1;EINVAL:invalid payload\x1b\\',
            '\x1b_Gi=712;EFBIG:payload too large\x1b\\',
          ]),
        );
      },
    );

    test(
      'readPlatformKittyMediumAsync accepts valid format=24 RGB24 payload up to maxBytes',
      () async {
        final rgb24 = Uint8List.fromList(const <int>[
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
        final file = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-rgb24-exact-$pid.rgb',
        )..writeAsBytesSync(rgb24);
        addTearDown(() {
          if (file.existsSync()) file.deleteSync();
        });

        final res = await readPlatformKittyMediumAsync(
          't',
          Uint8List.fromList(utf8.encode(file.path)),
          maxBytes: 12,
          unlink: false,
          format: 24,
          expectedWidth: 2,
          expectedHeight: 2,
        );
        expect(res, isA<KittyMediumReadOk>());
        expect((res as KittyMediumReadOk).bytes, equals(rgb24));
      },
    );
  });
}
