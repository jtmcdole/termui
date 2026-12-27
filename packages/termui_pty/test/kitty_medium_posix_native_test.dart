import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:termui_pty/src/kitty_medium_io.dart';
import 'package:termui_pty/src/kitty_medium_posix.dart';
import 'package:termui_pty/src/kitty_shm_macos.dart';
import 'package:test/test.dart';

typedef _MallocNative = Pointer<Uint8> Function(IntPtr size);
typedef _MallocDart = Pointer<Uint8> Function(int size);
typedef _FreeNative = Void Function(Pointer<Uint8> ptr);
typedef _FreeDart = void Function(Pointer<Uint8> ptr);

DynamicLibrary _openTestCLib() => Platform.isWindows
    ? DynamicLibrary.open('msvcrt.dll')
    : DynamicLibrary.process();

Pointer<Int32> _allocInt32Slot() {
  final malloc = _openTestCLib().lookupFunction<_MallocNative, _MallocDart>(
    'malloc',
  );
  final raw = malloc(sizeOf<Int32>());
  if (raw == nullptr) {
    throw StateError('Failed to allocate Int32 slot');
  }
  return raw.cast<Int32>()..value = 0;
}

void _freeInt32Slot(Pointer<Int32> slot) {
  final free = _openTestCLib().lookupFunction<_FreeNative, _FreeDart>('free');
  free(slot.cast<Uint8>());
}

T _withFakePosixBindings<T>(
  T Function(PosixFileBindings bindings, Pointer<Int32> fakeErrno) body, {
  int Function(
    Pointer<Int32> fakeErrno,
    Pointer<Uint8> path,
    int oflag,
    int mode,
  )?
  open,
  int Function(
    Pointer<Int32> fakeErrno,
    int dirFd,
    Pointer<Uint8> path,
    int oflag,
    int mode,
  )?
  openat,
  int Function(Pointer<Int32> fakeErrno, int fd)? close,
  Pointer<Uint8> Function(
    Pointer<Int32> fakeErrno,
    Pointer<Uint8> Function(int) alloc,
    int size,
  )?
  malloc,
  void Function(Pointer<Int32> fakeErrno, Pointer<Uint8> ptr)? free,
}) {
  final base = PosixFileBindings.loadSystem()!;
  final rawErrno = base.malloc(4);
  if (rawErrno == nullptr) {
    throw StateError('Failed to allocate fakeErrno');
  }
  final fakeErrno = rawErrno.cast<Int32>()..value = 0;
  final realErrno = base.errnoPtr();
  final bindings = base.copyWith(
    open: open == null
        ? (p, f, m) {
            final fd = base.open(p, f, m);
            if (fd < 0) fakeErrno.value = realErrno.value;
            return fd;
          }
        : (p, f, m) => open(fakeErrno, p, f, m),
    openat: openat == null
        ? (d, p, f, m) {
            final fd = base.openat(d, p, f, m);
            if (fd < 0) fakeErrno.value = realErrno.value;
            return fd;
          }
        : (d, p, f, m) => openat(fakeErrno, d, p, f, m),
    close: close == null
        ? (fd) {
            final rc = base.close(fd);
            if (rc < 0) fakeErrno.value = realErrno.value;
            return rc;
          }
        : (fd) => close(fakeErrno, fd),
    malloc: malloc == null
        ? (size) {
            final ptr = base.malloc(size);
            if (ptr == nullptr) fakeErrno.value = realErrno.value;
            return ptr;
          }
        : (size) => malloc(fakeErrno, base.malloc, size),
    free: (ptr) {
      base.free(ptr);
      free?.call(fakeErrno, ptr);
    },
    errnoPtr: () => fakeErrno,
  );
  try {
    return body(bindings, fakeErrno);
  } finally {
    base.free(rawErrno);
  }
}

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

        // 6. Adopting a non-zero address with length <= 0 or freeing via
        //    freePosixNativeBuffer releases it safely.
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

        // 8. freePosixNativeBuffer skips address 0 and delegates non-zero
        //    buffers to bindings.free.
        final f5 = File('${tempDir.path}/tty-graphics-protocol-free.rgba')
          ..writeAsBytesSync(const <int>[1, 3, 5, 7]);
        final freedAddresses = <int>[];
        late int allocatedAddress;
        _withFakePosixBindings<void>(
          (bindings, _) {
            final out4 = readPosixKittyFileToNative(
              rootDir: tempDir.path,
              relativeSegments: const <String>[],
              leafName: 'tty-graphics-protocol-free.rgba',
              maxBytes: 1024,
              bindings: bindings,
            );
            expect(out4.error, isNull);
            allocatedAddress = out4.buffer!.address;
            freePosixNativeBuffer(0, bindings: bindings);
            expect(freedAddresses, isNot(contains(0)));
            freePosixNativeBuffer(allocatedAddress, bindings: bindings);
          },
          free: (_, ptr) {
            freedAddresses.add(ptr.address);
          },
        );
        expect(freedAddresses, contains(allocatedAddress));
        expect(f5.existsSync(), isFalse);
      },
    );

    test(
      'readRegularFileSafe captures ENOENT before free clobbers errno across real and injected opens',
      () {
        final systemBindings = PosixFileBindings.loadSystem()!;
        final unchangedCopy = systemBindings.copyWith();
        expect(identical(unchangedCopy.open, systemBindings.open), isTrue);
        expect(identical(unchangedCopy.openat, systemBindings.openat), isTrue);
        expect(identical(unchangedCopy.close, systemBindings.close), isTrue);

        final existingReg = File('${tempDir.path}/existing_reg.rgba')
          ..writeAsBytesSync(const <int>[10, 20, 30, 40]);
        final regOk = _withFakePosixBindings<KittyMediumReadResult>(
          (bindings, _) => readRegularFileSafe(
            path: existingReg.path,
            maxBytes: 1024,
            bindings: bindings,
          ),
        );
        expect(regOk, isA<KittyMediumReadOk>());
        expect(
          (regOk as KittyMediumReadOk).bytes,
          equals(const <int>[10, 20, 30, 40]),
        );

        // 1. Unmocked real OS open() on missing file + clobbering free().
        final realNotFound = _withFakePosixBindings<KittyMediumReadResult>(
          (bindings, _) => readRegularFileSafe(
            path: '${tempDir.path}/missing_real.rgba',
            maxBytes: 1024,
            bindings: bindings,
          ),
          free: (errno, _) {
            errno.value = 22; // EINVAL simulated clobber after real ENOENT
          },
        );
        expect(realNotFound, isA<KittyMediumReadNotFound>());

        // 2. Non-ENOENT open errors map to Invalid without retrying, even if free clobbers with ENOENT.
        var deniedCalls = 0;
        final permissionDenied = _withFakePosixBindings<KittyMediumReadResult>(
          (bindings, _) => readRegularFileSafe(
            path: '${tempDir.path}/denied.rgba',
            maxBytes: 1024,
            bindings: bindings,
          ),
          open: (errno, _, _, _) {
            deniedCalls++;
            errno.value = 13; // EACCES
            return -1;
          },
          free: (errno, _) {
            errno.value = 2; // Must not read clobbered ENOENT either.
          },
        );
        expect(permissionDenied, isA<KittyMediumReadInvalid>());
        expect(deniedCalls, equals(1));

        // 3. Transient Dart VM JIT/GC safepoint clobbers (EINVAL / EAGAIN) retry and recover ENOENT,
        //    while persistent EINVAL caps at 3 attempts and maps to Invalid.
        var transientCalls = 0;
        final recovered = _withFakePosixBindings<KittyMediumReadResult>(
          (bindings, _) => readRegularFileSafe(
            path: '${tempDir.path}/transient.rgba',
            maxBytes: 1024,
            bindings: bindings,
          ),
          open: (errno, _, _, _) {
            errno.value = ++transientCalls == 1
                ? 22 // EINVAL from cold JIT mprotect / GC madvise
                : 2; // ENOENT on warm retry
            return -1;
          },
        );
        expect(recovered, isA<KittyMediumReadNotFound>());
        expect(transientCalls, equals(2));

        var persistentCalls = 0;
        final persistentInvalid = _withFakePosixBindings<KittyMediumReadResult>(
          (bindings, _) => readRegularFileSafe(
            path: '${tempDir.path}/persistent_einval.rgba',
            maxBytes: 1024,
            bindings: bindings,
          ),
          open: (errno, _, _, _) {
            persistentCalls++;
            errno.value = 22;
            return -1;
          },
        );
        expect(persistentInvalid, isA<KittyMediumReadInvalid>());
        expect(persistentCalls, equals(3));
      },
    );

    test(
      '_openDirectoryWalk captures ENOENT before free and close clobber errno and rejects malloc failures',
      () {
        // 1. Unmocked real OS open/openat on missing root and nested segment + clobbering free.
        final rootMissing = _withFakePosixBindings<KittyMediumReadResult>(
          (bindings, _) => readPosixKittyFile(
            rootDir: '${tempDir.path}/missing-root',
            relativeSegments: const <String>['sub'],
            leafName: 'tty-graphics-protocol-a.rgba',
            maxBytes: 1024,
            bindings: bindings,
          ),
          free: (errno, _) {
            errno.value = 22; // EINVAL
          },
        );
        expect(rootMissing, isA<KittyMediumReadNotFound>());

        final nativeSubMissing = _withFakePosixBindings<PosixNativeReadOutcome>(
          (bindings, _) => readPosixKittyFileToNative(
            rootDir: tempDir.path,
            relativeSegments: const <String>['missing-real-sub'],
            leafName: 'tty-graphics-protocol-native.rgba',
            maxBytes: 1024,
            bindings: bindings,
          ),
          free: (errno, _) {
            errno.value = 22;
          },
        );
        expect(nativeSubMissing.buffer, isNull);
        expect(nativeSubMissing.error, isA<KittyMediumReadNotFound>());

        // 2. Multi-segment openat fails with ENOENT while both free and close overwrite errno.
        final closedFds = <int>[];
        var openAtCount = 0;
        final segmentMissing = _withFakePosixBindings<KittyMediumReadResult>(
          (bindings, _) => readPosixKittyFile(
            rootDir: tempDir.path,
            relativeSegments: const <String>['existing-sub', 'missing-sub'],
            leafName: 'tty-graphics-protocol-b.rgba',
            maxBytes: 1024,
            bindings: bindings,
          ),
          open: (_, _, _, _) => 100,
          openat: (errno, _, _, _, _) {
            if (++openAtCount == 1) return 102;
            errno.value = 2; // ENOENT
            return -1;
          },
          free: (errno, _) {
            errno.value = 12; // ENOMEM
          },
          close: (errno, fd) {
            closedFds.add(fd);
            errno.value = 9; // EBADF
            return 0;
          },
        );
        expect(segmentMissing, isA<KittyMediumReadNotFound>());
        expect(closedFds, equals(const <int>[100, 102]));

        // 3. malloc failure must not spoof stale ENOENT on root, segment, or unlinkPosixKittyFile.
        final mallocRootFail = _withFakePosixBindings<KittyMediumReadResult>((
          bindings,
          errno,
        ) {
          errno.value = 2; // Stale ENOENT from prior operation
          return readPosixKittyFile(
            rootDir: tempDir.path,
            relativeSegments: const <String>['sub'],
            leafName: 'tty-graphics-protocol-c.rgba',
            maxBytes: 1024,
            bindings: bindings,
          );
        }, malloc: (_, _, _) => nullptr);
        expect(mallocRootFail, isA<KittyMediumReadInvalid>());

        final baseBindings = PosixFileBindings.loadSystem()!;
        final realErrno = baseBindings.errnoPtr();
        final unlinkTarget = File(
          '${tempDir.path}/tty-graphics-protocol-u.rgba',
        )..writeAsBytesSync(const <int>[1, 2, 3, 4]);
        var unlinkOpens = 0;
        final unlinked = _withFakePosixBindings<bool>(
          (bindings, _) => unlinkPosixKittyFile(
            rootDir: tempDir.path,
            relativeSegments: const <String>[],
            leafName: 'tty-graphics-protocol-u.rgba',
            minBytes: 4,
            bindings: bindings,
          ),
          open: (errno, path, flags, mode) {
            if (++unlinkOpens == 1) {
              errno.value = Platform.isMacOS
                  ? 35
                  : 11; // EAGAIN transient clobber on attempt 1
              return -1;
            }
            final fd = baseBindings.open(path, flags, mode);
            if (fd < 0) errno.value = realErrno.value;
            return fd;
          },
          free: (errno, _) {
            errno.value = 22;
          },
        );
        expect(unlinked, isTrue);
        expect(unlinkOpens, equals(2));
        expect(unlinkTarget.existsSync(), isFalse);

        var allocCount = 0;
        final segClosed = <int>[];
        final mallocSegFail = _withFakePosixBindings<KittyMediumReadResult>(
          (bindings, _) => readPosixKittyFile(
            rootDir: tempDir.path,
            relativeSegments: const <String>['sub'],
            leafName: 'tty-graphics-protocol-d.rgba',
            maxBytes: 1024,
            bindings: bindings,
          ),
          open: (_, _, _, _) => 101,
          free: (errno, _) {
            errno.value = 2; // Keep stale ENOENT live after rootPtr free
          },
          malloc: (_, alloc, size) => ++allocCount == 1 ? alloc(size) : nullptr,
          close: (errno, fd) {
            segClosed.add(fd);
            errno.value = 2;
            return 0;
          },
        );
        expect(mallocSegFail, isA<KittyMediumReadInvalid>());
        expect(segClosed, equals(const <int>[101]));

        var leafAttempts = 0;
        final leafMissing = _withFakePosixBindings<KittyMediumReadResult>(
          (bindings, _) => readPosixKittyFile(
            rootDir: tempDir.path,
            relativeSegments: const <String>[],
            leafName: 'tty-graphics-protocol-leaf-missing.rgba',
            maxBytes: 1024,
            bindings: bindings,
          ),
          openat: (errno, _, _, _, _) => switch (++leafAttempts) {
            1 => -1, // Pre-zeroed errno == 0 retries even after free sets 13
            2 => () {
              errno.value = 4; // EINTR retries
              return -1;
            }(),
            _ => () {
              errno.value = 2; // ENOENT captured before free/close cleanup
              return -1;
            }(),
          },
          free: (errno, _) {
            errno.value = 13; // Non-transient EACCES clobber during cleanup
          },
        );
        expect(leafMissing, isA<KittyMediumReadNotFound>());
        expect(leafAttempts, equals(3));
      },
    );
  }, skip: Platform.isWindows ? 'POSIX-only native buffer adoption' : null);

  group('runPosixOpenWithErrno', () {
    test('retries host-OS EAGAIN and recovers on subsequent attempt', () {
      final slot = _allocInt32Slot();
      addTearDown(() => _freeInt32Slot(slot));

      final hostEagain = Platform.isMacOS ? 35 : 11;
      var attempts = 0;
      final res = runPosixOpenWithErrno(() => slot, () {
        if (++attempts == 1) {
          slot.value = hostEagain;
          return -1;
        }
        slot.value = 2; // ENOENT
        return -1;
      });

      expect(res.fd, equals(-1));
      expect(res.errno, equals(2));
      expect(attempts, equals(2));
    });

    test('does not retry foreign-OS EAGAIN (EDEADLK) constant', () {
      final slot = _allocInt32Slot();
      addTearDown(() => _freeInt32Slot(slot));

      final foreignEagain = Platform.isMacOS ? 11 : 35;
      var attempts = 0;
      final res = runPosixOpenWithErrno(() => slot, () {
        attempts++;
        slot.value = foreignEagain;
        return -1;
      });

      expect(res.fd, equals(-1));
      expect(res.errno, equals(foreignEagain));
      expect(attempts, equals(1));
    });
  });

  group('openAndUnlinkPosixKittyShm and pre-opened fd readers', () {
    final skipLinuxShm =
        !Platform.isLinux || !Directory('/dev/shm').existsSync()
        ? 'Requires Linux /dev/shm'
        : false;

    test('rejects negative bounds and invalid names across helpers', () {
      void expectPreopenError<T extends KittyMediumReadResult>(
        PreopenedKittyShmResult res,
      ) {
        expect(res, isA<PreopenedKittyShmError>());
        expect((res as PreopenedKittyShmError).error, isA<T>());
      }

      expectPreopenError<KittyMediumReadInvalid>(
        openAndUnlinkPosixKittyShm(
          leafName: 'mpv-kitty-neg',
          maxBytes: 64,
          offset: -1,
        ),
      );
      expectPreopenError<KittyMediumReadInvalid>(
        openAndUnlinkPosixKittyShm(
          leafName: 'mpv-kitty-neg',
          maxBytes: 64,
          size: -1,
        ),
      );
      expectPreopenError<KittyMediumReadInvalid>(
        openAndUnlinkMacosPosixShm('/mpv-kitty-neg', maxBytes: -1),
      );
      expectPreopenError<KittyMediumReadInvalid>(
        openAndUnlinkMacosPosixShm('/mpv-kitty-neg', maxBytes: 64, offset: -1),
      );
      if (Platform.isMacOS) {
        expectPreopenError<KittyMediumReadInvalid>(
          openAndUnlinkMacosPosixShm('/../escape', maxBytes: 64),
        );
      } else {
        expectPreopenError<KittyMediumReadUnsupported>(
          openAndUnlinkMacosPosixShm('/mpv-kitty-nonmacos', maxBytes: 64),
        );
        expect(
          readPreopenedMacosShmFd(-1, maxBytes: 64),
          isA<KittyMediumReadUnsupported>(),
        );
      }
      // Negative fd closers must be safe no-ops on every OS.
      closePosixFd(-1);
      closeMacosShmFd(-1);
      closePreopenedPlatformKittyShm(-1);

      if (Platform.isLinux || Platform.isMacOS) {
        // Invalid UTF-8 bytes and blocked IPC shm names fail validation cleanly.
        expectPreopenError<KittyMediumReadInvalid>(
          openAndUnlinkPlatformKittyShm(
            Uint8List.fromList(const [0xFF, 0xFE]),
            maxBytes: 64,
          ),
        );
        expectPreopenError<KittyMediumReadInvalid>(
          openAndUnlinkPlatformKittyShm(
            Uint8List.fromList(utf8.encode('/pulse-shm-blocked')),
            maxBytes: 64,
          ),
        );
      } else {
        expect(
          openAndUnlinkPlatformKittyShm(
            Uint8List.fromList(utf8.encode('/mpv-kitty-win')),
            maxBytes: 64,
          ),
          isA<PreopenedKittyShmSkipped>(),
        );
        expect(
          readPreopenedPlatformKittyShm(-1, maxBytes: 64),
          isA<KittyMediumReadUnsupported>(),
        );
      }
    });

    test('maps ENOENT to NotFound and EACCES to Invalid', () {
      final missing = _withFakePosixBindings(
        (bindings, _) => openAndUnlinkPosixKittyShm(
          leafName: 'mpv-kitty-missing',
          maxBytes: 64,
          bindings: bindings,
        ),
        open: (_, _, _, _) => 100,
        close: (_, _) => 0,
        openat: (errno, dirFd, path, oflag, mode) {
          errno.value = 2; // ENOENT
          return -1;
        },
      );
      expect(missing, isA<PreopenedKittyShmError>());
      expect(
        (missing as PreopenedKittyShmError).error,
        isA<KittyMediumReadNotFound>(),
      );

      final denied = _withFakePosixBindings(
        (bindings, _) => openAndUnlinkPosixKittyShm(
          leafName: 'mpv-kitty-denied',
          maxBytes: 64,
          bindings: bindings,
        ),
        open: (_, _, _, _) => 100,
        close: (_, _) => 0,
        openat: (errno, dirFd, path, oflag, mode) {
          errno.value = 13; // EACCES
          return -1;
        },
      );
      expect(denied, isA<PreopenedKittyShmError>());
      expect(
        (denied as PreopenedKittyShmError).error,
        isA<KittyMediumReadInvalid>(),
      );
    }, skip: Platform.isWindows ? 'POSIX-only' : null);

    test(
      'returns TooLarge when malloc fails during pre-opened native read',
      () {
        final shmName = 'mpv-kitty-malloc-fail-$pid';
        final shmFile = File('/dev/shm/$shmName')
          ..writeAsBytesSync(Uint8List.fromList([1, 2, 3, 4]));
        addTearDown(() {
          if (shmFile.existsSync()) shmFile.deleteSync();
        });

        final opened = openAndUnlinkPosixKittyShm(
          leafName: shmName,
          maxBytes: 64,
        );
        expect(opened, isA<PreopenedKittyShmOk>());
        final fd = (opened as PreopenedKittyShmOk).fd;
        expect(shmFile.existsSync(), isFalse);

        var mallocCalls = 0;
        final outcome = _withFakePosixBindings(
          (bindings, _) => readPreopenedPosixFdToNative(
            fd: fd,
            maxBytes: 64,
            bindings: bindings,
          ),
          malloc: (_, alloc, size) =>
              ++mallocCalls == 1 ? alloc(size) : nullptr,
        );
        expect(outcome.buffer, isNull);
        expect(outcome.error, isA<KittyMediumReadTooLarge>());
      },
      skip: skipLinuxShm,
    );

    test(
      'preserves /dev/shm entry on bounds errors and rejects symlinks without unlinking',
      () {
        final shmName = 'mpv-kitty-bounds-$pid';
        final shmFile = File('/dev/shm/$shmName')
          ..writeAsBytesSync(Uint8List.fromList([1, 2, 3, 4, 5, 6]));
        final linkName = 'mpv-kitty-link-$pid';
        final shmLink = Link('/dev/shm/$linkName')..createSync(shmFile.path);
        addTearDown(() {
          if (shmLink.existsSync()) shmLink.deleteSync();
          if (shmFile.existsSync()) shmFile.deleteSync();
        });

        // Exceeding maxBytes returns TooLarge and preserves the shm entry.
        final tooLarge = openAndUnlinkPosixKittyShm(
          leafName: shmName,
          maxBytes: 4,
        );
        expect(tooLarge, isA<PreopenedKittyShmError>());
        expect(
          (tooLarge as PreopenedKittyShmError).error,
          isA<KittyMediumReadTooLarge>(),
        );
        expect(shmFile.existsSync(), isTrue);

        // Short payload (< minBytes) returns Invalid and preserves the shm entry.
        final tooShort = openAndUnlinkPosixKittyShm(
          leafName: shmName,
          maxBytes: 64,
          minBytes: 10,
        );
        expect(tooShort, isA<PreopenedKittyShmError>());
        expect(
          (tooShort as PreopenedKittyShmError).error,
          isA<KittyMediumReadInvalid>(),
        );
        expect(shmFile.existsSync(), isTrue);

        // Out-of-range offset returns Invalid and preserves the shm entry.
        final badOffset = openAndUnlinkPosixKittyShm(
          leafName: shmName,
          maxBytes: 64,
          offset: 10,
        );
        expect(badOffset, isA<PreopenedKittyShmError>());
        expect(
          (badOffset as PreopenedKittyShmError).error,
          isA<KittyMediumReadInvalid>(),
        );
        expect(shmFile.existsSync(), isTrue);

        // Symlink under /dev/shm is rejected by O_NOFOLLOW and preserved.
        final linkRes = openAndUnlinkPosixKittyShm(
          leafName: linkName,
          maxBytes: 64,
        );
        expect(linkRes, isA<PreopenedKittyShmError>());
        expect(
          (linkRes as PreopenedKittyShmError).error,
          isA<KittyMediumReadInvalid>(),
        );
        expect(shmLink.existsSync(), isTrue);

        // Unsafe leaf names (leading slash, traversal, blocked IPC) are rejected.
        for (final badLeaf in [
          '/$shmName',
          '../etc/passwd',
          'sem.mpv-kitty-$pid',
          'org.chromium.$pid',
        ]) {
          final res = openAndUnlinkPosixKittyShm(
            leafName: badLeaf,
            maxBytes: 64,
          );
          expect(res, isA<PreopenedKittyShmError>());
          expect(
            (res as PreopenedKittyShmError).error,
            isA<KittyMediumReadInvalid>(),
          );
        }

        // Oversized encodedPathBytes are rejected before decoding/allocating.
        final oversized = openAndUnlinkPlatformKittyShm(
          Uint8List(4097),
          maxBytes: 64,
        );
        expect(oversized, isA<PreopenedKittyShmError>());
        expect(
          (oversized as PreopenedKittyShmError).error,
          isA<KittyMediumReadInvalid>(),
        );

        // Non-regular directory under /dev/shm fails S_ISREG check, closes both
        // descriptors, and preserves the directory.
        final dirName = 'mpv-kitty-dir-$pid';
        final shmDir = Directory('/dev/shm/$dirName')..createSync();
        addTearDown(() {
          if (shmDir.existsSync()) shmDir.deleteSync();
        });
        final base = PosixFileBindings.loadSystem()!;
        final closedFds = <int>[];
        final spy = base.copyWith(
          close: (fd) {
            closedFds.add(fd);
            return base.close(fd);
          },
        );
        final dirRes = openAndUnlinkPosixKittyShm(
          leafName: dirName,
          maxBytes: 64,
          bindings: spy,
        );
        expect(dirRes, isA<PreopenedKittyShmError>());
        expect(
          (dirRes as PreopenedKittyShmError).error,
          isA<KittyMediumReadInvalid>(),
        );
        expect(closedFds, hasLength(2));
        expect(shmDir.existsSync(), isTrue);
      },
      skip: skipLinuxShm,
    );

    test(
      'preserves Frame 1 bytes after unlinking and reusing the same /dev/shm path',
      () {
        final shmName = 'mpv-kitty-test-$pid';
        final shmFile = File('/dev/shm/$shmName');
        final frame1 = Uint8List.fromList([10, 20, 30, 40, 50, 60]);
        final frame2 = Uint8List.fromList([99, 88, 77, 66, 55, 44]);
        shmFile.writeAsBytesSync(frame1);
        addTearDown(() {
          if (shmFile.existsSync()) shmFile.deleteSync();
        });

        final opened = openAndUnlinkPosixKittyShm(
          leafName: shmName,
          maxBytes: 64,
          minBytes: frame1.length,
        );
        expect(opened, isA<PreopenedKittyShmOk>());
        final fd = (opened as PreopenedKittyShmOk).fd;
        expect(shmFile.existsSync(), isFalse);

        // Immediately recreate the exact same path with Frame 2 bytes.
        shmFile.writeAsBytesSync(frame2);

        final base = PosixFileBindings.loadSystem()!;
        final closedFds = <int>[];
        final spy = base.copyWith(
          close: (closedFd) {
            closedFds.add(closedFd);
            return base.close(closedFd);
          },
        );
        final native = readPreopenedPosixFdToNative(
          fd: fd,
          maxBytes: 64,
          minBytes: frame1.length,
          bindings: spy,
        );
        expect(native.error, isNull);
        expect(native.buffer, isNotNull);
        expect(closedFds, equals([fd]));
        final readFrame1 = adoptPosixNativeBuffer(
          native.buffer!.address,
          native.buffer!.length,
        );
        expect(readFrame1, equals(frame1));
        expect(shmFile.existsSync(), isTrue);
        expect(shmFile.readAsBytesSync(), equals(frame2));
      },
      skip: skipLinuxShm,
    );

    test(
      'readPreopenedPosixFd validates negative args while closing fd once and handles zero-length native reads',
      () {
        final shmName = 'mpv-kitty-pread-close-$pid';
        final shmFile = File('/dev/shm/$shmName');
        final payload = Uint8List.fromList([1, 3, 5, 7]);
        shmFile.writeAsBytesSync(payload);
        addTearDown(() {
          if (shmFile.existsSync()) shmFile.deleteSync();
        });

        final base = PosixFileBindings.loadSystem()!;
        final closedFds = <int>[];
        final spy = base.copyWith(
          close: (fd) {
            closedFds.add(fd);
            return base.close(fd);
          },
        );

        // Platform dispatch round-trip via openAndUnlinkPlatformKittyShm + readPreopenedPlatformKittyShm.
        final opened1 = openAndUnlinkPlatformKittyShm(
          Uint8List.fromList(utf8.encode('/$shmName')),
          maxBytes: 64,
        );
        expect(opened1, isA<PreopenedKittyShmOk>());
        final fd1 = (opened1 as PreopenedKittyShmOk).fd;
        expect(shmFile.existsSync(), isFalse);
        final res = readPreopenedPlatformKittyShm(fd1, maxBytes: 64);
        expect(res, isA<KittyMediumReadOk>());
        expect((res as KittyMediumReadOk).bytes, equals(payload));

        // Negative size fails with Invalid AND closes fd exactly once.
        shmFile.writeAsBytesSync(payload);
        final openedNeg = openAndUnlinkPosixKittyShm(
          leafName: shmName,
          maxBytes: 64,
        );
        expect(openedNeg, isA<PreopenedKittyShmOk>());
        final fdNeg = (openedNeg as PreopenedKittyShmOk).fd;
        closedFds.clear();
        expect(
          readPreopenedPosixFd(
            fd: fdNeg,
            maxBytes: 64,
            size: -1,
            bindings: spy,
          ),
          isA<KittyMediumReadInvalid>(),
        );
        expect(closedFds, equals([fdNeg]));

        // Zero-length slice (offset == fileLen) succeeds with empty buffer and closes fd once.
        shmFile.writeAsBytesSync(payload);
        final openedZero = openAndUnlinkPosixKittyShm(
          leafName: shmName,
          maxBytes: 64,
          offset: payload.length,
        );
        expect(openedZero, isA<PreopenedKittyShmOk>());
        final fdZero = (openedZero as PreopenedKittyShmOk).fd;
        closedFds.clear();
        final zeroOut = readPreopenedPosixFdToNative(
          fd: fdZero,
          maxBytes: 64,
          offset: payload.length,
          bindings: spy,
        );
        expect(zeroOut.error, isNull);
        expect(zeroOut.buffer, equals((address: 0, length: 0)));
        expect(closedFds, equals([fdZero]));

        // Verify closePreopenedPlatformKittyShm cleanly closes an unused descriptor.
        shmFile.writeAsBytesSync(payload);
        final opened2 = openAndUnlinkPlatformKittyShm(
          Uint8List.fromList(utf8.encode('/$shmName')),
          maxBytes: 64,
        );
        expect(opened2, isA<PreopenedKittyShmOk>());
        closePreopenedPlatformKittyShm((opened2 as PreopenedKittyShmOk).fd);
      },
      skip: skipLinuxShm,
    );

    test(
      'macOS openAndUnlinkMacosPosixShm unlinks before reuse, preserves on bounds errors, and closes fd',
      () {
        final libc = DynamicLibrary.process();
        final shmOpen = libc
            .lookupFunction<
              Int32 Function(Pointer<Uint8>, Int32, VarArgs<(Uint32,)>),
              int Function(Pointer<Uint8>, int, int)
            >('shm_open', isLeaf: true);
        final shmUnlink = libc
            .lookupFunction<
              Int32 Function(Pointer<Uint8>),
              int Function(Pointer<Uint8>)
            >('shm_unlink', isLeaf: true);
        final ftruncate = libc
            .lookupFunction<
              Int32 Function(Int32, Int64),
              int Function(int, int)
            >('ftruncate', isLeaf: true);
        final mmapFn = libc
            .lookupFunction<
              Pointer<Uint8> Function(
                Pointer<Uint8>,
                Size,
                Int32,
                Int32,
                Int32,
                Int64,
              ),
              Pointer<Uint8> Function(Pointer<Uint8>, int, int, int, int, int)
            >('mmap', isLeaf: true);
        final munmapFn = libc
            .lookupFunction<
              Int32 Function(Pointer<Uint8>, Size),
              int Function(Pointer<Uint8>, int)
            >('munmap', isLeaf: true);
        final posixClose = libc
            .lookupFunction<Int32 Function(Int32), int Function(int)>(
              'close',
              isLeaf: true,
            );
        final mallocFn = libc
            .lookupFunction<
              Pointer<Uint8> Function(Size),
              Pointer<Uint8> Function(int)
            >('malloc', isLeaf: true);
        final freeFn = libc
            .lookupFunction<
              Void Function(Pointer<Uint8>),
              void Function(Pointer<Uint8>)
            >('free', isLeaf: true);

        const darwinOrdwrCreatTrunc = 0x0002 | 0x0200 | 0x0400;
        const protReadWrite = 0x01 | 0x02;
        const mapShared = 0x01;
        const mode0600 = 0x180;
        final shmName = '/termui-m-$pid';
        final nameBytes = utf8.encode(shmName);
        final namePtr = mallocFn(nameBytes.length + 1);
        namePtr.asTypedList(nameBytes.length).setAll(0, nameBytes);
        namePtr[nameBytes.length] = 0;

        // XNU's DTYPE_PSXSHM rejects write(2) with ENOTSUP, so populate via mmap.
        void writeShm(Uint8List bytes) {
          final fd = shmOpen(namePtr, darwinOrdwrCreatTrunc, mode0600);
          expect(fd, greaterThanOrEqualTo(0));
          try {
            expect(ftruncate(fd, bytes.length), equals(0));
            final mapped = mmapFn(
              nullptr,
              bytes.length,
              protReadWrite,
              mapShared,
              fd,
              0,
            );
            expect(mapped.address, isNot(equals(-1)));
            try {
              mapped.asTypedList(bytes.length).setAll(0, bytes);
            } finally {
              munmapFn(mapped, bytes.length);
            }
          } finally {
            posixClose(fd);
          }
        }

        addTearDown(() {
          shmUnlink(namePtr);
          freeFn(namePtr);
        });

        final frame1 = Uint8List.fromList([10, 20, 30, 40, 50, 60]);
        final frame2 = Uint8List.fromList([99, 88, 77, 66, 55, 44]);
        writeShm(frame1);

        // XNU rounds POSIX shm st_size up to the page size (16 KiB on arm64),
        // so pass explicit `size` matching real Kitty `S=` slicing.
        // Bounds error must fail without unlinking the shm object.
        final tooLarge = openAndUnlinkMacosPosixShm(
          shmName,
          maxBytes: 4,
          size: frame1.length,
        );
        expect(tooLarge, isA<PreopenedKittyShmError>());
        expect(
          (tooLarge as PreopenedKittyShmError).error,
          isA<KittyMediumReadTooLarge>(),
        );

        // Pre-open and unlink Frame 1, then immediately reuse the same name for Frame 2.
        final opened1 = openAndUnlinkPlatformKittyShm(
          Uint8List.fromList(utf8.encode(shmName)),
          maxBytes: 64,
          size: frame1.length,
          minBytes: frame1.length,
        );
        expect(
          opened1,
          isA<PreopenedKittyShmOk>(),
          reason: opened1 is PreopenedKittyShmError
              ? 'unexpected error: ${opened1.error}'
              : null,
        );
        final fd1 = (opened1 as PreopenedKittyShmOk).fd;

        writeShm(frame2);

        final res1 = readPreopenedPlatformKittyShm(
          fd1,
          maxBytes: 64,
          size: frame1.length,
        );
        expect(res1, isA<KittyMediumReadOk>());
        expect((res1 as KittyMediumReadOk).bytes, equals(frame1));

        // Frame 2 must still be intact and readable on the reused name.
        final opened2 = openAndUnlinkMacosPosixShm(
          shmName,
          maxBytes: 64,
          size: frame2.length,
        );
        expect(
          opened2,
          isA<PreopenedKittyShmOk>(),
          reason: opened2 is PreopenedKittyShmError
              ? 'unexpected error: ${opened2.error}'
              : null,
        );
        final res2 = readPreopenedMacosShmFd(
          (opened2 as PreopenedKittyShmOk).fd,
          maxBytes: 64,
          size: frame2.length,
        );
        expect(res2, isA<KittyMediumReadOk>());
        expect((res2 as KittyMediumReadOk).bytes, equals(frame2));
      },
      skip: !Platform.isMacOS ? 'Requires macOS shm_open' : false,
    );
  });
}
