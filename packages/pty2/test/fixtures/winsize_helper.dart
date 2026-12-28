import 'dart:ffi';
import 'dart:io';

final class _Winsize extends Struct {
  @Uint16()
  external int wsRow;
  @Uint16()
  external int wsCol;
  @Uint16()
  external int wsXpixel;
  @Uint16()
  external int wsYpixel;
}

typedef _IoctlNative =
    Int32 Function(Int32 fd, Uint64 request, VarArgs<(Pointer<Void>,)>);
typedef _IoctlDart = int Function(int fd, int request, Pointer<Void> arg);
typedef _CallocNative = Pointer<Void> Function(Size count, Size size);
typedef _CallocDart = Pointer<Void> Function(int count, int size);
typedef _FreeNative = Void Function(Pointer<Void> ptr);
typedef _FreeDart = void Function(Pointer<Void> ptr);

Future<void> main(List<String> args) async {
  final targetCols = int.parse(args[0]);
  final targetRows = int.parse(args[1]);
  final libc = DynamicLibrary.process();
  final ioctl = libc.lookupFunction<_IoctlNative, _IoctlDart>('ioctl');
  final calloc = libc.lookupFunction<_CallocNative, _CallocDart>('calloc');
  final free = libc.lookupFunction<_FreeNative, _FreeDart>('free');
  final tiocgwinsz = Platform.isMacOS ? 0x40087468 : 0x5413;
  print('READY');

  final sw = Stopwatch()..start();
  final wsPtr = calloc(1, sizeOf<_Winsize>()).cast<_Winsize>();
  try {
    while (sw.elapsedMilliseconds < 5000) {
      wsPtr.ref
        ..wsRow = 0
        ..wsCol = 0
        ..wsXpixel = 0
        ..wsYpixel = 0;
      if (ioctl(1, tiocgwinsz, wsPtr.cast()) == 0 &&
          wsPtr.ref.wsCol == targetCols &&
          wsPtr.ref.wsRow == targetRows) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    print(
      'WINSIZE:${wsPtr.ref.wsCol}x${wsPtr.ref.wsRow}:'
      '${wsPtr.ref.wsXpixel}x${wsPtr.ref.wsYpixel}',
    );
  } finally {
    free(wsPtr.cast());
  }
}
