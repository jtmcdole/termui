import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:termui/termui.dart'
    show KittyAnimationPlayback, KittyImageData, KittyImageRegistry;
import 'package:termui_pty/src/kitty_apc_handler.dart' show KittyApcHandler;
import 'package:termui_pty/src/kitty_medium_io.dart'
    hide shutdownKittyMediaWorker;
import 'package:termui_pty/src/kitty_medium_posix.dart';
import 'package:termui_pty/src/kitty_shm_macos.dart';
import 'package:termui_pty/termui_pty.dart';
import 'package:test/test.dart';

void main() {
  group('Kitty async local media edge cases & worker bounds', () {
    tearDown(shutdownKittyMediaWorker);

    Future<void> warmMediaWorker() async {
      final warmFile = File(
        '${Directory.systemTemp.path}/tty-graphics-protocol-warm-$pid.rgba',
      )..writeAsBytesSync(const [1, 2, 3, 255]);
      addTearDown(() {
        if (warmFile.existsSync()) warmFile.deleteSync();
      });
      final warmDone = Completer<void>();
      final warmVt = VirtualTerminal(
        width: 10,
        height: 5,
        allowLocalKittyMedia: true,
        asyncLocalKittyMedia: true,
        onReply: (_) {
          if (!warmDone.isCompleted) warmDone.complete();
        },
      );
      addTearDown(warmVt.dispose);
      warmVt.writeString(
        '\x1b_Ga=t,f=32,s=1,v=1,i=1,t=t;'
        '${base64Encode(utf8.encode(warmFile.path))}\x1b\\',
      );
      await warmDone.future.timeout(const Duration(seconds: 15));
    }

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
        await nextErrCompleter.future.timeout(const Duration(seconds: 15));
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
      'holds CSI 6 n and CSI c fences until q=2 async t=f and t=t reads complete',
      () async {
        final previewFile = File(
          '${Directory.systemTemp.path}/kitty-reusable-preview-$pid.rgba',
        )..writeAsBytesSync(const [10, 20, 30, 255]);
        final tempFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-fence-$pid.rgba',
        )..writeAsBytesSync(const [40, 50, 60, 255]);
        addTearDown(() {
          if (previewFile.existsSync()) previewFile.deleteSync();
          if (tempFile.existsSync()) tempFile.deleteSync();
        });

        final cprReceived = Completer<String>();
        final da1Received = Completer<String>();
        Uint8List? pixelsAtCpr;
        bool? tempExistsAtDa1;
        Uint8List? tempPixelsAtDa1;

        late final VirtualTerminal vt;
        vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          allowLocalKittyFiles: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            if (reply.endsWith('R') && !cprReceived.isCompleted) {
              // Simulate a TUI previewer immediately overwriting its reusable
              // t=f buffer as soon as the CSI 6 n fence replies.
              pixelsAtCpr = Uint8List.fromList(
                vt.imageRegistry.lookupImage(801)?.rgbaPixels ?? const [],
              );
              previewFile.writeAsBytesSync(const [99, 88, 77, 255]);
              cprReceived.complete(reply);
            } else if (reply == '\x1b[?62;22c' && !da1Received.isCompleted) {
              tempExistsAtDa1 = tempFile.existsSync();
              tempPixelsAtDa1 = Uint8List.fromList(
                vt.imageRegistry.lookupImage(802)?.rgbaPixels ?? const [],
              );
              da1Received.complete(reply);
            }
          },
        );
        addTearDown(vt.dispose);

        vt.writeString(
          '\x1b_Ga=T,f=32,s=1,v=1,i=801,p=1,c=1,r=1,t=f,q=2;'
          '${base64Encode(utf8.encode(previewFile.path))}\x1b\\\x1b[6n',
        );
        await cprReceived.future.timeout(const Duration(seconds: 5));
        expect(pixelsAtCpr, equals(const [10, 20, 30, 255]));
        expect(
          vt.imageRegistry.lookupImage(801)?.rgbaPixels,
          equals(const [10, 20, 30, 255]),
        );

        vt.writeString(
          '\x1b_Ga=T,f=32,s=1,v=1,i=802,p=1,c=1,r=1,t=t,q=2;'
          '${base64Encode(utf8.encode(tempFile.path))}\x1b\\\x1b[c',
        );
        await da1Received.future.timeout(const Duration(seconds: 5));
        expect(tempExistsAtDa1, isFalse);
        expect(tempPixelsAtDa1, equals(const [40, 50, 60, 255]));
      },
    );

    test(
      'preserves strict FIFO reply ordering across async local uploads, sync Kitty queries, and DA1',
      () async {
        final f1 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-fifo-$pid.rgba',
        )..writeAsBytesSync(const [1, 2, 3, 255]);
        addTearDown(() {
          if (f1.existsSync()) f1.deleteSync();
        });

        final replies = <String>[];
        final allDone = Completer<void>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (replies.length == 3 && !allDone.isCompleted) {
              allDone.complete();
            }
          },
        );
        addTearDown(vt.dispose);

        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=810,t=t;'
          '${base64Encode(utf8.encode(f1.path))}\x1b\\'
          '\x1b_Ga=q,f=32,s=1,v=1,i=811;'
          '${base64Encode(const [4, 5, 6, 255])}\x1b\\'
          '\x1b[c',
        );

        await allDone.future.timeout(const Duration(seconds: 5));
        expect(
          replies,
          equals([
            '\x1b_Gi=810;OK\x1b\\',
            '\x1b_Gi=811;OK\x1b\\',
            '\x1b[?62;22c',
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

    test(
      'emits ordered OK/error replies for superseded or deleted q=0/q=1 async uploads and rejects a=p on failing async a=t',
      () async {
        final fDeleted = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-del-$pid.rgba',
        )..writeAsBytesSync(const [11, 22, 33, 255]);
        final fReplacement = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-rep-$pid.rgba',
        )..writeAsBytesSync(const [44, 55, 66, 255]);
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-missing-sup-$pid.rgba';
        addTearDown(() {
          if (fDeleted.existsSync()) fDeleted.deleteSync();
          if (fReplacement.existsSync()) fReplacement.deleteSync();
        });

        final replies = <String>[];
        var dsrCount = 0;
        var dsrDone = Completer<void>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply == '\x1b[0n') {
              dsrCount++;
              if (!dsrDone.isCompleted) dsrDone.complete();
            }
          },
        );
        addTearDown(vt.dispose);

        // 1. q=0 upload immediately deleted by a=d still emits OK and unlinks file,
        //    while leaving image 820 deleted.
        vt.writeString(
          '\x1b_Ga=T,f=32,s=1,v=1,i=820,p=1,c=1,r=1,t=t;'
          '${base64Encode(utf8.encode(fDeleted.path))}\x1b\\'
          '\x1b_Ga=d,d=I,i=820;\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(replies, equals(['\x1b_Gi=820,p=1;OK\x1b\\', '\x1b[0n']));
        expect(fDeleted.existsSync(), isFalse);
        expect(vt.imageRegistry.lookupImage(820), isNull);

        // 2. Failing q=1 upload immediately overwritten by valid q=0 upload emits
        //    ENOENT then OK in order and keeps the valid replacement pixels.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=821,t=t,q=1;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=821,t=t;'
          '${base64Encode(utf8.encode(fReplacement.path))}\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(
          replies,
          equals([
            '\x1b_Gi=821;ENOENT:file not found\x1b\\',
            '\x1b_Gi=821;OK\x1b\\',
            '\x1b[0n',
          ]),
        );
        expect(
          vt.imageRegistry.lookupImage(821)?.rgbaPixels,
          equals(const [44, 55, 66, 255]),
        );

        // 3. Pipelined a=p immediately following a failing async a=t must fail
        //    with ENOENT:image not found in order instead of returning OK on
        //    the optimistic placeholder.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=822,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\'
          '\x1b_Ga=p,i=822,p=1,c=1,r=1;\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(dsrCount, equals(3));
        expect(
          replies,
          equals([
            '\x1b_Gi=822;ENOENT:file not found\x1b\\',
            '\x1b_Gi=822,p=1;ENOENT:image not found\x1b\\',
            '\x1b[0n',
          ]),
        );
        expect(vt.imageRegistry.lookupPlacement(822, 1), isNull);
      },
    );

    test(
      'mid-flight root upload (after worker dispatch) queues dependent a=f, a=c, and a=a without EINVAL',
      () async {
        shutdownKittyMediaWorker();

        final rootPixels = Uint8List.fromList([
          10, 20, 30, 255, 40, 50, 60, 255, //
          70, 80, 90, 255, 100, 110, 120, 255,
        ]);
        final frame2Pixels = Uint8List.fromList(List.filled(16, 0x80));
        final rootFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-midflight-$pid.rgba',
        )..writeAsBytesSync(rootPixels);
        addTearDown(() {
          if (rootFile.existsSync()) rootFile.deleteSync();
        });

        final replies = <String>[];
        final playbackSnapshots = <KittyAnimationPlayback?>[];
        final dsrDone = Completer<void>();
        late final VirtualTerminal vt;
        vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply == '\x1b[0n' && !dsrDone.isCompleted) {
              dsrDone.complete();
            }
          },
        );
        addTearDown(vt.dispose);
        vt.addListener(() {
          playbackSnapshots.add(
            vt.imageRegistry.lookupAnimation(830)?.playback,
          );
        });

        // Warm worker first so port != null, then send root upload and yield one
        // microtask so _pump() dispatches it to the worker isolate before a=f arrives.
        await warmMediaWorker();

        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=830,t=t;'
          '${base64Encode(utf8.encode(rootFile.path))}\x1b\\',
        );
        // Yield a microtask: _schedulePump runs _pump(), removing the job from
        // _queued and sending it over SendPort (so claimQueued is now false,
        // while the worker response has not yet arrived on ReceivePort).
        await Future<void>.microtask(() {});

        vt.writeString(
          '\x1b_Ga=f,i=830,c=1,f=32,s=2,v=2;${base64Encode(frame2Pixels)}\x1b\\'
          '\x1b_Ga=c,i=830,r=1,c=2,w=2,h=2,C=1;\x1b\\'
          '\x1b_Ga=a,i=830,s=3;\x1b\\'
          '\x1b[5n',
        );

        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(
          replies,
          equals([
            '\x1b_Gi=830;OK\x1b\\',
            '\x1b_Gi=830,r=2;OK\x1b\\',
            '\x1b_Gi=830;OK\x1b\\',
            '\x1b_Gi=830;OK\x1b\\',
            '\x1b[0n',
          ]),
        );
        final anim = vt.imageRegistry.lookupAnimation(830)!;
        expect(anim.playback, equals(KittyAnimationPlayback.running));
        expect(anim.frames[1].imageData.rgbaPixels, equals(rootPixels));
        expect(playbackSnapshots.last, equals(KittyAnimationPlayback.running));
      },
    );

    test(
      'RIS reset during pending async Kitty upload discards stale replies without wedging subsequent terminal queries',
      () async {
        final f1 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-ris-$pid.rgba',
        )..writeAsBytesSync(const [7, 8, 9, 255]);
        final fBarrier = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-ris-barrier-$pid.rgba',
        )..writeAsBytesSync(const [1, 2, 3, 255]);
        addTearDown(() {
          if (f1.existsSync()) f1.deleteSync();
          if (fBarrier.existsSync()) fBarrier.deleteSync();
        });

        final replies = <String>[];
        final barrierDone = Completer<void>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply == '\x1b_Gi=841;OK\x1b\\' && !barrierDone.isCompleted) {
              barrierDone.complete();
            }
          },
        );
        addTearDown(vt.dispose);

        // Queue async upload + pipelined a=p + CSI 6 n, then immediately RIS (\x1bc),
        // followed by a fresh CSI 5 n query.
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=840,t=t;'
          '${base64Encode(utf8.encode(f1.path))}\x1b\\'
          '\x1b_Ga=p,i=840,p=1,c=1,r=1;\x1b\\'
          '\x1b[6n'
          '\x1bc'
          '\x1b[5n',
        );

        // Post-RIS CSI 5 n must reply immediately without waiting or wedging.
        expect(replies, equals(['\x1b[0n']));

        // Dispatching a post-RIS worker upload drains the FIFO worker queue
        // deterministically without sleep loops.
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=841,t=t;'
          '${base64Encode(utf8.encode(fBarrier.path))}\x1b\\',
        );
        await barrierDone.future.timeout(const Duration(seconds: 5));
        expect(f1.existsSync(), isFalse);
        expect(replies, equals(['\x1b[0n', '\x1b_Gi=841;OK\x1b\\']));
        expect(vt.imageRegistry.lookupImage(840), isNull);
      },
    );

    test(
      'overlapping async uploads preserve FIFO continuation order, forward committed rollback baselines, and guard re-entrant reset',
      () async {
        final fRoot1 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-ov1-$pid.rgba',
        )..writeAsBytesSync(List.filled(16, 0x11));
        final fRoot2 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-ov2-$pid.rgba',
        )..writeAsBytesSync(List.filled(16, 0x22));
        final fBase = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-ovbase-$pid.rgba',
        )..writeAsBytesSync(const [11, 22, 33, 255]);
        final fReent = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-ovreent-$pid.rgba',
        )..writeAsBytesSync(List.filled(16, 0x33));
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-ovmissing-$pid.rgba';
        addTearDown(() {
          for (final f in [fRoot1, fRoot2, fBase, fReent]) {
            if (f.existsSync()) f.deleteSync();
          }
        });

        await warmMediaWorker();

        // 1. H1a: root1 (in-flight) -> a=f -> async root2 -> CSI 5 n keeps a=f
        //    reply strictly before root2 and CSI 5 n.
        final replies = <String>[];
        var dsrDone = Completer<void>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply == '\x1b[0n' && !dsrDone.isCompleted) {
              dsrDone.complete();
            }
          },
        );
        addTearDown(vt.dispose);

        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=850,t=t;'
          '${base64Encode(utf8.encode(fRoot1.path))}\x1b\\',
        );
        await Future<void>.microtask(() {});
        vt.writeString(
          '\x1b_Ga=f,i=850,c=1,f=32,s=2,v=2;'
          '${base64Encode(List.filled(16, 0x44))}\x1b\\'
          '\x1b_Ga=T,f=32,s=2,v=2,i=850,p=9,c=2,r=1,t=t;'
          '${base64Encode(utf8.encode(fRoot2.path))}\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(
          replies,
          equals([
            '\x1b_Gi=850;OK\x1b\\',
            '\x1b_Gi=850,r=2;OK\x1b\\',
            '\x1b_Gi=850,p=9;OK\x1b\\',
            '\x1b[0n',
          ]),
        );

        // 2. H1b: valid async a=T,i=851,p=1 followed immediately by failing async
        //    a=T,i=851,p=2 keeps i=851's committed pixels and p=1 placement intact.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,f=32,s=1,v=1,i=851,p=1,c=1,r=1,t=t;'
          '${base64Encode(utf8.encode(fBase.path))}\x1b\\'
          '\x1b[2;1H\x1b_Ga=T,f=32,s=1,v=1,i=851,p=2,c=1,r=1,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(
          replies,
          equals([
            '\x1b_Gi=851,p=1;OK\x1b\\',
            '\x1b_Gi=851,p=2;ENOENT:file not found\x1b\\',
            '\x1b[0n',
          ]),
        );
        expect(
          vt.imageRegistry.lookupImage(851)?.rgbaPixels,
          equals(const [11, 22, 33, 255]),
        );
        expect(vt.imageRegistry.lookupPlacement(851, 1), isNotNull);
        expect(vt.imageRegistry.lookupPlacement(851, 2), isNull);

        // 3. M3b: re-entrant vt.reset() inside onReply aborts pending continuations
        //    so pre-reset a=f does not mutate post-reset images.
        final reentDone = Completer<void>();
        var didReset = false;
        late final VirtualTerminal reentVt;
        reentVt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            if (reply == '\x1b_Gi=852;OK\x1b\\' && !didReset) {
              didReset = true;
              reentVt.reset();
              reentVt.writeString(
                '\x1b_Ga=t,f=32,s=2,v=2,i=852;'
                '${base64Encode(List.filled(16, 0xAA))}\x1b\\',
              );
              if (!reentDone.isCompleted) reentDone.complete();
            }
          },
        );
        addTearDown(reentVt.dispose);

        reentVt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=852,t=t;'
          '${base64Encode(utf8.encode(fReent.path))}\x1b\\',
        );
        await Future<void>.microtask(() {});
        reentVt.writeString(
          '\x1b_Ga=f,i=852,c=1,f=32,s=2,v=2;'
          '${base64Encode(List.filled(16, 0xBB))}\x1b\\',
        );
        await reentDone.future.timeout(const Duration(seconds: 5));
        expect(reentVt.imageRegistry.lookupAnimation(852), isNull);
      },
    );

    test(
      'preserves post-a=T pipelined a=p, restores pipelined I= mappings on failure, honors q=2+a=p continuations, and orders a=d,d=f',
      () async {
        final fBusy = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-busy-$pid.rgba',
        )..writeAsBytesSync(const [1, 1, 1, 255]);
        final fQuietRoot = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-q2root-$pid.rgba',
        )..writeAsBytesSync(const [2, 2, 2, 255]);
        final fQuietCoalesce = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-q2coal-$pid.rgba',
        )..writeAsBytesSync(const [2, 2, 2, 255]);
        final fAnimRoot = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-dfroot-$pid.rgba',
        )..writeAsBytesSync(List.filled(16, 0x55));
        final fAnimRoot2 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-dfroot2-$pid.rgba',
        )..writeAsBytesSync(List.filled(16, 0x77));
        final missingPath =
            '${Directory.systemTemp.path}/tty-graphics-protocol-h23-missing-$pid.rgba';
        addTearDown(() {
          for (final f in [
            fBusy,
            fQuietRoot,
            fQuietCoalesce,
            fAnimRoot,
            fAnimRoot2,
          ]) {
            if (f.existsSync()) f.deleteSync();
          }
        });

        await warmMediaWorker();

        final replies = <String>[];
        var dsrDone = Completer<void>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply == '\x1b[0n' && !dsrDone.isCompleted) {
              dsrDone.complete();
            }
          },
        );
        addTearDown(vt.dispose);

        // 1. H2: existing i=860 -> failing async a=T,i=860,p=1 -> subsequent
        //    a=p,i=860,p=1 must preserve the newer a=p placement on rollback.
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=860;${base64Encode(const [9, 8, 7, 255])}\x1b\\'
          '\x1b[1;1H\x1b_Ga=T,f=32,s=1,v=1,i=860,p=1,c=1,r=1,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\'
          '\x1b[3;1H\x1b_Ga=p,i=860,p=1,c=1,r=1;\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(
          replies,
          equals([
            '\x1b_Gi=860;OK\x1b\\',
            '\x1b_Gi=860,p=1;ENOENT:file not found\x1b\\',
            '\x1b_Gi=860,p=1;OK\x1b\\',
            '\x1b[0n',
          ]),
        );
        expect(vt.imageRegistry.lookupPlacement(860, 1)?.gridRow, equals(2));

        // 2. H3: valid I=88 -> failing async I=88 -> pipelined a=p,I=88,p=5 in
        //    the same write burst places the restored first I=88 image.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,I=88;${base64Encode(const [6, 5, 4, 255])}\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,I=88,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\'
          '\x1b_Ga=p,I=88,p=5,c=1,r=1;\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(replies, hasLength(4));
        expect(replies[0], endsWith(',I=88;OK\x1b\\'));
        expect(replies[1], endsWith(',I=88;ENOENT:file not found\x1b\\'));
        expect(replies[2], equals(replies[0].replaceFirst(';OK', ',p=5;OK')));
        expect(replies[3], equals('\x1b[0n'));

        // Unseeded I=99 failing async upload + pipelined a=p,I=99,p=5 emits I=99
        // error prefix without leaking an aborted auto-allocated i=.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,I=99,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\'
          '\x1b_Ga=p,I=99,p=5,c=1,r=1;\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(
          replies[1],
          equals('\x1b_GI=99,p=5;ENOENT:image not found\x1b\\'),
        );

        // Seeded 2x2 I=89 + mid-flight failing I=89 + pipelined a=f,I=89 attaches
        // the animation frame to the restored I=89 image.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,I=89;'
          '${base64Encode(List.filled(16, 0x33))}\x1b\\'
          '\x1b_Ga=t,f=32,s=2,v=2,I=89,t=t;'
          '${base64Encode(utf8.encode(missingPath))}\x1b\\',
        );
        await Future<void>.microtask(() {});
        vt.writeString(
          '\x1b_Ga=f,I=89,c=1,f=32,s=2,v=2;'
          '${base64Encode(List.filled(16, 0x44))}\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(replies[2], endsWith(',I=89,r=2;OK\x1b\\'));

        // 3. M1: q=2 async root queued behind busy worker + q=0 a=p + sync
        //    overwrite still emits OK for the valid a=p instead of ENOENT, while
        //    superseded q=2 without continuations coalesces cleanly.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=861,t=t,q=2;'
          '${base64Encode(utf8.encode(fBusy.path))}\x1b\\',
        );
        await Future<void>.microtask(() {});
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=865,t=t,q=2;'
          '${base64Encode(utf8.encode(fQuietCoalesce.path))}\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=865,q=2;'
          '${base64Encode(const [4, 4, 4, 255])}\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=862,t=t,q=2;'
          '${base64Encode(utf8.encode(fQuietRoot.path))}\x1b\\'
          '\x1b_Ga=p,i=862,p=1,c=1,r=1;\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=862,q=2;'
          '${base64Encode(const [3, 3, 3, 255])}\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(replies, equals(['\x1b_Gi=862,p=1;OK\x1b\\', '\x1b[0n']));

        // 4. M2: mid-flight root -> a=f -> a=d,d=f deletes the deferred frame
        //    after a=f runs rather than leaving a resurrected animation.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=863,t=t;'
          '${base64Encode(utf8.encode(fAnimRoot.path))}\x1b\\',
        );
        await Future<void>.microtask(() {});
        vt.writeString(
          '\x1b_Ga=f,i=863,c=1,f=32,s=2,v=2;'
          '${base64Encode(List.filled(16, 0x66))}\x1b\\'
          '\x1b_Ga=d,d=f,i=863;\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(
          replies,
          equals([
            '\x1b_Gi=863;OK\x1b\\',
            '\x1b_Gi=863,r=2;OK\x1b\\',
            '\x1b[0n',
          ]),
        );
        expect(vt.imageRegistry.lookupAnimation(863), isNull);

        // Global a=d,d=f (without i= / I=) also clears deferred mid-flight frames.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=864,t=t;'
          '${base64Encode(utf8.encode(fAnimRoot2.path))}\x1b\\',
        );
        await Future<void>.microtask(() {});
        vt.writeString(
          '\x1b_Ga=f,i=864,c=1,f=32,s=2,v=2;'
          '${base64Encode(List.filled(16, 0x88))}\x1b\\'
          '\x1b_Ga=d,d=f;\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 5));
        expect(vt.imageRegistry.lookupAnimation(864), isNull);
      },
    );

    test(
      '3-way overlapping async uploads advance rollback baseline and preserve intervening sync commits',
      () async {
        await warmMediaWorker();
        final f1 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-3way-a-$pid.rgba',
        )..writeAsBytesSync(const [1, 2, 3, 255]);
        final f2 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-3way-b-$pid.rgba',
        )..writeAsBytesSync(const [4, 5, 6, 255]);
        final f3 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-3way-c-$pid.rgba',
        )..writeAsBytesSync(const [7, 8, 9, 255]);
        final missing =
            '${Directory.systemTemp.path}/tty-graphics-protocol-3way-missing-$pid.rgba';
        addTearDown(() {
          for (final f in [f1, f2, f3]) {
            if (f.existsSync()) f.deleteSync();
          }
        });

        final replies = <String>[];
        var dsrDone = Completer<void>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply == '\x1b[0n' && !dsrDone.isCompleted) {
              dsrDone.complete();
            }
          },
        );
        addTearDown(vt.dispose);

        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=870,t=t;'
          '${base64Encode(utf8.encode(f1.path))}\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=870,t=t;'
          '${base64Encode(utf8.encode(f2.path))}\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=870,t=t;'
          '${base64Encode(utf8.encode(missing))}\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 10));
        expect(
          vt.imageRegistry.lookupImage(870)?.rgbaPixels,
          equals(const [4, 5, 6, 255]),
        );

        // An older async completion must not overwrite an intervening sync a=t
        // rollback baseline on a subsequent failing async upload.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=871,t=t;'
          '${base64Encode(utf8.encode(f3.path))}\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=871;'
          '${base64Encode(const [99, 88, 77, 255])}\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=871,t=t;'
          '${base64Encode(utf8.encode(missing))}\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 10));
        expect(
          vt.imageRegistry.lookupImage(871)?.rgbaPixels,
          equals(const [99, 88, 77, 255]),
        );
      },
    );

    test(
      'failed pipelined a=p after sync overwrite clears optimistic placement and notifies listeners',
      () async {
        await warmMediaWorker();
        final missing =
            '${Directory.systemTemp.path}/tty-graphics-protocol-phantom-place-$pid.rgba';
        final replies = <String>[];
        final done = Completer<void>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply == '\x1b[0n' && !done.isCompleted) {
              done.complete();
            }
          },
        );
        addTearDown(vt.dispose);

        var listenerNotifications = 0;
        vt.addListener(() => listenerNotifications++);

        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=900,t=t;'
          '${base64Encode(utf8.encode(missing))}\x1b\\'
          '\x1b_Ga=p,i=900,p=1,c=1,r=1;\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=900;'
          '${base64Encode(const [9, 8, 7, 255])}\x1b\\'
          '\x1b[5n',
        );
        final notificationsAfterWrite = listenerNotifications;
        await done.future.timeout(const Duration(seconds: 10));

        expect(
          replies,
          equals([
            '\x1b_Gi=900;ENOENT:file not found\x1b\\',
            '\x1b_Gi=900,p=1;ENOENT:image not found\x1b\\',
            '\x1b_Gi=900;OK\x1b\\',
            '\x1b[0n',
          ]),
        );
        expect(
          vt.imageRegistry.lookupImage(900)?.rgbaPixels,
          equals(const [9, 8, 7, 255]),
        );
        expect(vt.imageRegistry.lookupPlacement(900, 1), isNull);
        expect(vt.buffer.getCharacter(0, 0), equals(' '));
        expect(listenerNotifications, greaterThan(notificationsAfterWrite));
      },
    );

    test(
      'superseded async animation continuations run isolated and global a=d,d=f preserves post-delete animations',
      () async {
        await warmMediaWorker();
        final oldFile1 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-iso1-$pid.rgba',
        )..writeAsBytesSync(List<int>.filled(16, 0x33));
        final oldFile2 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-iso2-$pid.rgba',
        )..writeAsBytesSync(List<int>.filled(16, 0x44));
        final oldFile3 = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-iso3-$pid.rgba',
        )..writeAsBytesSync(List<int>.filled(16, 0x55));
        final missing =
            '${Directory.systemTemp.path}/tty-graphics-protocol-iso-missing-$pid.rgba';
        addTearDown(() {
          for (final f in [oldFile1, oldFile2, oldFile3]) {
            if (f.existsSync()) f.deleteSync();
          }
        });

        final replies = <String>[];
        var dsrDone = Completer<void>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            replies.add(reply);
            if (reply == '\x1b[0n' && !dsrDone.isCompleted) {
              dsrDone.complete();
            }
          },
        );
        addTearDown(vt.dispose);

        // 1. H3a: superseded 2x2 a=f after a=d,d=I must not collide with 1x1 animation.
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=921,t=t;'
          '${base64Encode(utf8.encode(oldFile1.path))}\x1b\\',
        );
        await Future<void>.microtask(() {});
        vt.writeString(
          '\x1b_Ga=f,i=921,c=1,f=32,s=2,v=2;'
          '${base64Encode(List<int>.filled(16, 0x44))}\x1b\\'
          '\x1b_Ga=d,d=I,i=921;\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=921;'
          '${base64Encode(const [10, 20, 30, 255])}\x1b\\'
          '\x1b_Ga=f,i=921,c=1,f=32,s=1,v=1;'
          '${base64Encode(const [40, 50, 60, 255])}\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 10));
        expect(replies[1], equals('\x1b_Gi=921,r=2;OK\x1b\\'));
        expect(replies[3], equals('\x1b_Gi=921,r=2;OK\x1b\\'));
        expect(vt.imageRegistry.lookupAnimation(921)?.frames.length, equals(2));

        // 2. H3b: superseded 2x2 a=f after sync 1x1 + a=d,d=f must not resurrect 2x2 animation.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=920,t=t;'
          '${base64Encode(utf8.encode(oldFile2.path))}\x1b\\',
        );
        await Future<void>.microtask(() {});
        vt.writeString(
          '\x1b_Ga=f,i=920,c=1,f=32,s=2,v=2;'
          '${base64Encode(List<int>.filled(16, 0x77))}\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=920;'
          '${base64Encode(const [15, 25, 35, 255])}\x1b\\'
          '\x1b_Ga=d,d=f,i=920;\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 10));
        expect(vt.imageRegistry.lookupAnimation(920), isNull);
        expect(
          vt.imageRegistry.activeImageData(920)?.rgbaPixels,
          equals(const [15, 25, 35, 255]),
        );

        // 3. H4 (error + ok): global a=d,d=f deferred on failing or superseded root
        //    must not delete animations uploaded after a=d,d=f.
        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=1,v=1,i=931,t=t;'
          '${base64Encode(utf8.encode(missing))}\x1b\\',
        );
        await Future<void>.microtask(() {});
        vt.writeString(
          '\x1b_Ga=d,d=f;\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=931;'
          '${base64Encode(const [10, 20, 30, 255])}\x1b\\'
          '\x1b_Ga=f,i=931,c=1,f=32,s=1,v=1;'
          '${base64Encode(const [40, 50, 60, 255])}\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 10));
        expect(vt.imageRegistry.lookupAnimation(931)?.frames.length, equals(2));

        replies.clear();
        dsrDone = Completer<void>();
        vt.writeString(
          '\x1b_Ga=t,f=32,s=2,v=2,i=930,t=t;'
          '${base64Encode(utf8.encode(oldFile3.path))}\x1b\\',
        );
        await Future<void>.microtask(() {});
        vt.writeString(
          '\x1b_Ga=d,d=f;\x1b\\'
          '\x1b_Ga=t,f=32,s=1,v=1,i=930;'
          '${base64Encode(const [12, 22, 32, 255])}\x1b\\'
          '\x1b_Ga=f,i=930,c=1,f=32,s=1,v=1;'
          '${base64Encode(const [42, 52, 62, 255])}\x1b\\'
          '\x1b[5n',
        );
        await dsrDone.future.timeout(const Duration(seconds: 10));
        expect(vt.imageRegistry.lookupAnimation(930)?.frames.length, equals(2));
      },
    );

    test(
      're-entrant handler.reset() during continuation 1 completes remaining childSlots and clears scratch state',
      () async {
        await warmMediaWorker();
        final okFile = File(
          '${Directory.systemTemp.path}/tty-graphics-protocol-reent-reset-$pid.rgba',
        )..writeAsBytesSync(const [1, 2, 3, 255]);
        addTearDown(() {
          if (okFile.existsSync()) okFile.deleteSync();
        });

        final slots = <Completer<List<String>>>[];
        final slotCompleted = <bool>[];
        late KittyApcHandler handler;
        handler = KittyApcHandler(
          registry: KittyImageRegistry(),
          onReply: (_) {},
          onPlaceVirtual: (_, _, _, _, _) {},
          cellPixelSize: () => (8, 16),
          allowLocalMedia: true,
          asyncLocalMedia: true,
          reserveAsyncReplySlot: () {
            final idx = slotCompleted.length;
            slotCompleted.add(false);
            final c = Completer<List<String>>();
            slots.add(c);
            return (replies) {
              if (slotCompleted[idx]) return;
              slotCompleted[idx] = true;
              c.complete(replies);
              if (idx == 1) handler.reset();
            };
          },
        );
        addTearDown(handler.reset);

        handler.handleApc(
          'Ga=t,f=32,s=1,v=1,i=940,t=t;${base64Encode(utf8.encode(okFile.path))}',
        );
        handler.handleApc('Ga=p,i=940,p=1,c=1,r=1;');
        handler.handleApc('Ga=p,i=940,p=2,c=1,r=1;');

        await slots[1].future.timeout(const Duration(seconds: 10));
        expect(slotCompleted, equals([true, true, true]));
        expect(await slots[2].future, isEmpty);
      },
    );

    test(
      'mpv-style t=s rapid reuse unlinks synchronously and keeps final frame without ENOENT',
      () async {
        await warmMediaWorker();
        final shmName = '/mpv-kitty-reuse-$pid';
        final shmFile = File('/dev/shm$shmName');
        final shmB64 = base64Encode(utf8.encode(shmName));
        final frame1 = Uint8List.fromList(List<int>.filled(4 * 4 * 3, 0x11));
        final frame2 = Uint8List.fromList(List<int>.filled(4 * 4 * 3, 0x22));
        addTearDown(() {
          if (shmFile.existsSync()) shmFile.deleteSync();
        });

        final ready = Completer<void>();
        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: true,
          asyncLocalKittyMedia: true,
          onReply: replies.add,
        );
        addTearDown(vt.dispose);
        vt.addListener(() {
          final ids = vt.imageRegistry.registeredImageIds;
          if (ids.isNotEmpty) {
            final data = vt.imageRegistry.lookupImage(ids.first);
            if (data != null &&
                data.rgbaPixels.length == frame2.length &&
                data.rgbaPixels[0] == 0x22 &&
                !ready.isCompleted) {
              ready.complete();
            }
          }
        });

        // Write Frame 1 and send APC; /dev/shm entry must already be unlinked synchronously.
        shmFile.writeAsBytesSync(frame1);
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=s,f=24,s=4,v=4,C=1,q=2,m=1;$shmB64\x1b\\',
        );
        expect(shmFile.existsSync(), isFalse);

        // Immediately reuse the exact same /dev/shm path for Frame 2.
        shmFile.writeAsBytesSync(frame2);
        vt.writeString(
          '\x1b[1;1H\x1b_Ga=T,t=s,f=24,s=4,v=4,C=1,q=2,m=1;$shmB64\x1b\\',
        );
        expect(shmFile.existsSync(), isFalse);

        await ready.future.timeout(const Duration(seconds: 10));
        expect(replies, isEmpty);
        expect(vt.imageRegistry.registeredImageIds, hasLength(1));
        final id = vt.imageRegistry.registeredImageIds.first;
        expect(vt.imageRegistry.lookupImage(id)?.rgbaPixels, equals(frame2));
        expect(shmFile.existsSync(), isFalse);
      },
      skip: !Platform.isLinux || !Directory('/dev/shm').existsSync()
          ? 'Requires Linux /dev/shm'
          : false,
    );

    test(
      'compressed t=s (o=z) async upload unlinks synchronously and inflates cleanly',
      () async {
        await warmMediaWorker();
        final shmName = '/mpv-kitty-zlib-$pid';
        final shmFile = File('/dev/shm$shmName');
        final raw = Uint8List.fromList(List<int>.filled(4 * 4 * 3, 0x3A));
        shmFile.writeAsBytesSync(zlib.encode(raw));
        addTearDown(() {
          if (shmFile.existsSync()) shmFile.deleteSync();
        });

        final done = Completer<String>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: true,
          asyncLocalKittyMedia: true,
          onReply: (reply) {
            if (!done.isCompleted) done.complete(reply);
          },
        );
        addTearDown(vt.dispose);

        vt.writeString(
          '\x1b_Ga=t,t=s,f=24,s=4,v=4,i=601,o=z;'
          '${base64Encode(utf8.encode(shmName))}\x1b\\',
        );
        expect(shmFile.existsSync(), isFalse);

        expect(
          await done.future.timeout(const Duration(seconds: 10)),
          equals('\x1b_Gi=601;OK\x1b\\'),
        );
        expect(vt.imageRegistry.lookupImage(601)?.rgbaPixels, equals(raw));
      },
      skip: !Platform.isLinux || !Directory('/dev/shm').existsSync()
          ? 'Requires Linux /dev/shm'
          : false,
    );

    test(
      'synchronous materialization claims pre-opened t=s fd before worker runs',
      () async {
        final shmName = '/mpv-kitty-materialize-$pid';
        final shmFile = File('/dev/shm$shmName');
        final rootPixels = Uint8List.fromList(List<int>.filled(16, 0x55));
        final framePixels = Uint8List.fromList(List<int>.filled(16, 0x66));
        shmFile.writeAsBytesSync(rootPixels);
        addTearDown(() {
          if (shmFile.existsSync()) shmFile.deleteSync();
        });

        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: true,
          asyncLocalKittyMedia: true,
          onReply: replies.add,
        );
        addTearDown(vt.dispose);

        // Queue async t=s root upload, then immediately send a=f targeting it.
        vt.writeString(
          '\x1b_Ga=t,t=s,f=32,s=2,v=2,i=602;'
          '${base64Encode(utf8.encode(shmName))}\x1b\\',
        );
        expect(shmFile.existsSync(), isFalse);
        vt.writeString(
          '\x1b_Ga=f,t=d,f=32,s=2,v=2,i=602;${base64Encode(framePixels)}\x1b\\',
        );

        expect(
          replies,
          equals(['\x1b_Gi=602;OK\x1b\\', '\x1b_Gi=602,r=2;OK\x1b\\']),
        );
        expect(
          vt.imageRegistry.lookupImage(602)?.rgbaPixels,
          equals(rootPixels),
        );
        expect(vt.imageRegistry.lookupAnimation(602)?.frames, hasLength(2));
      },
      skip: !Platform.isLinux || !Directory('/dev/shm').existsSync()
          ? 'Requires Linux /dev/shm'
          : false,
    );

    test(
      '5 back-to-back anonymous t=s frames reusing one shm name leave only the final frame',
      () async {
        await warmMediaWorker();
        final shmName = '/mpv-kitty-burst-$pid';
        final shmFile = File('/dev/shm$shmName');
        final shmB64 = base64Encode(utf8.encode(shmName));
        addTearDown(() {
          if (shmFile.existsSync()) shmFile.deleteSync();
        });

        final finalReady = Completer<void>();
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: true,
          asyncLocalKittyMedia: true,
        );
        addTearDown(vt.dispose);
        vt.addListener(() {
          final ids = vt.imageRegistry.registeredImageIds;
          if (ids.length == 1) {
            final data = vt.imageRegistry.lookupImage(ids.first);
            if (data != null &&
                data.rgbaPixels.length == 4 * 4 * 3 &&
                data.rgbaPixels[0] == 5 &&
                !finalReady.isCompleted) {
              finalReady.complete();
            }
          }
        });

        for (var frame = 1; frame <= 5; frame++) {
          shmFile.writeAsBytesSync(
            Uint8List.fromList(List<int>.filled(4 * 4 * 3, frame)),
          );
          vt.writeString(
            '\x1b[1;1H\x1b_Ga=T,t=s,f=24,s=4,v=4,C=1,q=2,m=1;$shmB64\x1b\\',
          );
          expect(shmFile.existsSync(), isFalse);
        }

        await finalReady.future.timeout(const Duration(seconds: 10));
        expect(vt.imageRegistry.registeredImageIds, hasLength(1));
        expect(shmFile.existsSync(), isFalse);
      },
      skip: !Platform.isLinux || !Directory('/dev/shm').existsSync()
          ? 'Requires Linux /dev/shm'
          : false,
    );

    test(
      'synchronous materialization rejects revoked allowLocalKittyShm and closes claimed preopenedFd',
      () {
        final shmName = '/mpv-kitty-revoke-materialize-$pid';
        final shmFile = File('/dev/shm$shmName');
        final rootPixels = Uint8List.fromList(List<int>.filled(16, 0x55));
        final framePixels = Uint8List.fromList(List<int>.filled(16, 0x66));
        shmFile.writeAsBytesSync(rootPixels);
        addTearDown(() {
          if (shmFile.existsSync()) shmFile.deleteSync();
        });

        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: true,
          asyncLocalKittyMedia: true,
          onReply: replies.add,
        );
        addTearDown(vt.dispose);

        // Queue async t=s root while enabled (worker is cold, so job stays queued).
        vt.writeString(
          '\x1b_Ga=t,t=s,f=32,s=2,v=2,i=603;'
          '${base64Encode(utf8.encode(shmName))}\x1b\\',
        );
        expect(shmFile.existsSync(), isFalse);
        expect(replies, isEmpty);

        // Revoke t=s permission before pipelined a=f triggers synchronous materialization.
        vt.allowLocalKittyShm = false;
        vt.writeString(
          '\x1b_Ga=f,t=d,f=32,s=2,v=2,i=603;${base64Encode(framePixels)}\x1b\\',
        );

        expect(
          replies,
          equals([
            '\x1b_Gi=603;EINVAL:unsupported transmission medium\x1b\\',
            '\x1b_Gi=603;ENOENT:image not found\x1b\\',
          ]),
        );
        expect(vt.imageRegistry.lookupImage(603), isNull);
      },
      skip: !Platform.isLinux || !Directory('/dev/shm').existsSync()
          ? 'Requires Linux /dev/shm'
          : false,
    );

    test(
      'async t=s pre-open reports missing/error replies and closes fd on commitError, policy revocation, cancellation, and oversized path',
      () async {
        final replies = <String>[];
        final vt = VirtualTerminal(
          width: 20,
          height: 10,
          allowLocalKittyMedia: true,
          allowLocalKittyShm: true,
          asyncLocalKittyMedia: true,
          onReply: replies.add,
        );
        addTearDown(vt.dispose);

        // 1. Missing /dev/shm entry fails synchronously in _preopenShmIfNeeded.
        vt.writeString(
          '\x1b_Ga=t,t=s,f=32,s=2,v=2,i=604;'
          '${base64Encode(utf8.encode('/mpv-kitty-missing-$pid'))}\x1b\\',
        );
        expect(replies, equals(['\x1b_Gi=604;ENOENT:file not found\x1b\\']));

        // 2. commitError (missing relative parent P=999) closes preopenedFd in finally.
        final shmName = '/mpv-kitty-fd-close-$pid';
        final shmFile = File('/dev/shm$shmName');
        final pixels = Uint8List.fromList(List<int>.filled(16, 0x42));
        addTearDown(() {
          if (shmFile.existsSync()) shmFile.deleteSync();
        });
        shmFile.writeAsBytesSync(pixels);
        replies.clear();
        vt.writeString(
          '\x1b_Ga=T,t=s,f=32,s=2,v=2,i=605,P=999;'
          '${base64Encode(utf8.encode(shmName))}\x1b\\',
        );
        expect(
          replies,
          equals(['\x1b_Gi=605;ENOENT:parent placement not found\x1b\\']),
        );
        expect(vt.imageRegistry.lookupImage(605), isNull);

        // 3. Direct worker-client paths close preopenedFd on oversized path,
        //    isAllowed == false, and isStillNeeded == false.
        // Check /proc/self/fd/<fd> instead of calling readPreopenedPosixFd,
        // which would double-close a descriptor already closed by the worker.
        bool isFdOpen(int fd) =>
            FileSystemEntity.typeSync(
              '/proc/self/fd/$fd',
              followLinks: false,
            ) !=
            FileSystemEntityType.notFound;

        shmFile.writeAsBytesSync(pixels);
        final openedOversized = openAndUnlinkPlatformKittyShm(
          Uint8List.fromList(utf8.encode(shmName)),
          maxBytes: 64,
        );
        expect(openedOversized, isA<PreopenedKittyShmOk>());
        final fdOversized = (openedOversized as PreopenedKittyShmOk).fd;
        expect(isFdOpen(fdOversized), isTrue);
        final oversizedRes = await readPlatformKittyMediumAsync(
          's',
          Uint8List(5000),
          maxBytes: 64,
          preopenedFd: fdOversized,
        );
        expect(oversizedRes, isA<KittyMediumReadInvalid>());
        expect(isFdOpen(fdOversized), isFalse);

        shmFile.writeAsBytesSync(pixels);
        final openedRevoked = openAndUnlinkPlatformKittyShm(
          Uint8List.fromList(utf8.encode(shmName)),
          maxBytes: 64,
        );
        expect(openedRevoked, isA<PreopenedKittyShmOk>());
        final fdRevoked = (openedRevoked as PreopenedKittyShmOk).fd;
        expect(isFdOpen(fdRevoked), isTrue);
        final revokedRes = await readPlatformKittyMediumAsync(
          's',
          Uint8List.fromList(utf8.encode(shmName)),
          maxBytes: 64,
          isAllowed: () => false,
          preopenedFd: fdRevoked,
        );
        expect(revokedRes, isA<KittyMediumReadUnsupported>());
        expect(isFdOpen(fdRevoked), isFalse);

        shmFile.writeAsBytesSync(pixels);
        final openedCancelled = openAndUnlinkPlatformKittyShm(
          Uint8List.fromList(utf8.encode(shmName)),
          maxBytes: 64,
        );
        expect(openedCancelled, isA<PreopenedKittyShmOk>());
        final fdCancelled = (openedCancelled as PreopenedKittyShmOk).fd;
        expect(isFdOpen(fdCancelled), isTrue);
        final cancelledRes = await readPlatformKittyMediumAsync(
          's',
          Uint8List.fromList(utf8.encode(shmName)),
          maxBytes: 64,
          isStillNeeded: () => false,
          preopenedFd: fdCancelled,
        );
        expect(cancelledRes, isA<KittyMediumReadCancelled>());
        expect(isFdOpen(fdCancelled), isFalse);
      },
      skip: !Platform.isLinux || !Directory('/dev/shm').existsSync()
          ? 'Requires Linux /dev/shm'
          : false,
    );
  });
}
