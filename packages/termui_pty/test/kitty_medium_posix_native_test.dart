import 'dart:io';
import 'dart:typed_data';

import 'package:termui_pty/src/kitty_medium.dart';
import 'package:termui_pty/src/kitty_medium_posix.dart';
import 'package:test/test.dart';

void main() {
  group('POSIX native buffer adoption', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('kitty-native-test-$pid-');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test(
      'reads and adopts native buffers, caps allocation to minBytes, and handles errors and empty files',
      () {
        // 1. Read 16-byte file into native buffer, adopt with VM finalizer, and verify unlink.
        final data1 = Uint8List.fromList(List<int>.generate(16, (i) => i));
        final f1 = File('${tempDir.path}/tty-graphics-protocol-1.rgba')
          ..writeAsBytesSync(data1);
        final out1 = readPosixKittyFileToNative(
          rootDir: tempDir.path,
          relativeSegments: const <String>[],
          leafName: 'tty-graphics-protocol-1.rgba',
          maxBytes: 1024,
          minBytes: 16,
        );
        expect(out1.error, isNull);
        final buf1 = out1.buffer!;
        expect(buf1.address, isNonZero);
        expect(buf1.length, equals(16));
        final adopted1 = adoptPosixNativeBuffer(buf1.address, buf1.length);
        final view1 = Uint8List.sublistView(adopted1, 4, 12);
        expect(adopted1, equals(data1));
        expect(view1, equals(data1.sublist(4, 12)));
        expect(f1.existsSync(), isFalse);

        // 2. When minBytes > 0 and file has trailing bytes within maxBytes,
        //    allocation and read are capped to minBytes.
        final padded = Uint8List.fromList(
          List<int>.generate(40, (i) => i + 10),
        );
        final f2 = File('${tempDir.path}/tty-graphics-protocol-2.rgba')
          ..writeAsBytesSync(padded);
        final out2 = readPosixKittyFileToNative(
          rootDir: tempDir.path,
          relativeSegments: const <String>[],
          leafName: 'tty-graphics-protocol-2.rgba',
          maxBytes: 1024,
          minBytes: 16,
        );
        expect(out2.error, isNull);
        final buf2 = out2.buffer!;
        expect(buf2.length, equals(16));
        expect(
          adoptPosixNativeBuffer(buf2.address, buf2.length),
          equals(padded.sublist(0, 16)),
        );
        expect(f2.existsSync(), isFalse);

        // 3. Short file (< minBytes) returns Invalid and preserves file.
        final shortFile = File(
          '${tempDir.path}/tty-graphics-protocol-short.rgba',
        )..writeAsBytesSync(const <int>[1, 2, 3, 4]);
        final shortOut = readPosixKittyFileToNative(
          rootDir: tempDir.path,
          relativeSegments: const <String>[],
          leafName: 'tty-graphics-protocol-short.rgba',
          maxBytes: 1024,
          minBytes: 16,
        );
        expect(shortOut.buffer, isNull);
        expect(shortOut.error, isA<KittyMediumReadInvalid>());
        expect(shortFile.existsSync(), isTrue);

        // 4. Oversized file (> maxBytes) returns TooLarge and preserves file.
        final bigFile = File('${tempDir.path}/tty-graphics-protocol-big.rgba')
          ..writeAsBytesSync(Uint8List(64));
        final bigOut = readPosixKittyFileToNative(
          rootDir: tempDir.path,
          relativeSegments: const <String>[],
          leafName: 'tty-graphics-protocol-big.rgba',
          maxBytes: 32,
          minBytes: 16,
        );
        expect(bigOut.buffer, isNull);
        expect(bigOut.error, isA<KittyMediumReadTooLarge>());
        expect(bigFile.existsSync(), isTrue);

        // 5. Empty file (readLen == 0, minBytes == 0) succeeds without allocating.
        final emptyFile = File(
          '${tempDir.path}/tty-graphics-protocol-empty.rgba',
        )..writeAsBytesSync(const <int>[]);
        final emptyOut = readPosixKittyFileToNative(
          rootDir: tempDir.path,
          relativeSegments: const <String>[],
          leafName: 'tty-graphics-protocol-empty.rgba',
          maxBytes: 1024,
        );
        expect(emptyOut.error, isNull);
        expect(emptyOut.buffer!.address, equals(0));
        expect(emptyOut.buffer!.length, equals(0));
        expect(adoptPosixNativeBuffer(0, 0), isEmpty);
        expect(emptyFile.existsSync(), isFalse);

        // 6. Adopting a non-zero address with length <= 0 frees it safely.
        final f3 = File('${tempDir.path}/tty-graphics-protocol-zero.rgba')
          ..writeAsBytesSync(const <int>[9, 8, 7, 6]);
        final out3 = readPosixKittyFileToNative(
          rootDir: tempDir.path,
          relativeSegments: const <String>[],
          leafName: 'tty-graphics-protocol-zero.rgba',
          maxBytes: 1024,
        );
        expect(out3.error, isNull);
        expect(adoptPosixNativeBuffer(out3.buffer!.address, 0), isEmpty);
        expect(f3.existsSync(), isFalse);

        // 7. Negative minBytes or maxBytes returns Invalid and preserves file.
        final f4 = File('${tempDir.path}/tty-graphics-protocol-neg.rgba')
          ..writeAsBytesSync(const <int>[1, 2, 3, 4]);
        final negMinOut = readPosixKittyFileToNative(
          rootDir: tempDir.path,
          relativeSegments: const <String>[],
          leafName: 'tty-graphics-protocol-neg.rgba',
          maxBytes: 1024,
          minBytes: -1,
        );
        expect(negMinOut.buffer, isNull);
        expect(negMinOut.error, isA<KittyMediumReadInvalid>());
        final negMaxOut = readPosixKittyFileToNative(
          rootDir: tempDir.path,
          relativeSegments: const <String>[],
          leafName: 'tty-graphics-protocol-neg.rgba',
          maxBytes: -1,
        );
        expect(negMaxOut.buffer, isNull);
        expect(negMaxOut.error, isA<KittyMediumReadInvalid>());
        expect(f4.existsSync(), isTrue);
      },
    );
  }, skip: Platform.isWindows ? 'POSIX-only native buffer adoption' : null);
}
