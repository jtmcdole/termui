// ignore_for_file: public_member_api_docs

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pty2/src/pty_core.dart';
import 'package:pty2/src/pty_error.dart';
import 'package:pty2/src/util/unix_const.dart';
import 'package:pty2/src/util/unix_ffi.dart';

@Native<
  Int32 Function(
    Pointer<Utf8>,
    Pointer<Pointer<Utf8>>,
    Pointer<Pointer<Utf8>>,
    Pointer<Utf8>,
    Uint16,
    Uint16,
    Int32,
    Pointer<Int32>,
    Pointer<Int32>,
    Pointer<Int32>,
  )
>(symbol: 'pty2_spawn_unix')
external int _pty2SpawnUnix(
  Pointer<Utf8> executable,
  Pointer<Pointer<Utf8>> argv,
  Pointer<Pointer<Utf8>> envp,
  Pointer<Utf8> workingDir,
  int cols,
  int rows,
  int raw,
  Pointer<Int32> outPtm,
  Pointer<Int32> outStatusFd,
  Pointer<Int32> outShimPid,
);

@Native<Int32 Function(Int32)>(symbol: 'pty2_dup_cloexec')
external int _pty2DupCloexec(int fd);

@Native<IntPtr Function(Int32, Pointer<Void>, UintPtr)>(symbol: 'pty2_read')
external int _pty2Read(int fd, Pointer<Void> buf, int count);

@Native<IntPtr Function(Int32, Pointer<Void>, UintPtr)>(symbol: 'pty2_write')
external int _pty2Write(int fd, Pointer<Void> buf, int count);

@Native<Int32 Function(Pointer<Void>, UintPtr, Int32)>(symbol: 'pty2_poll')
external int _pty2Poll(Pointer<Void> fds, int nfds, int timeoutMs);

@Native<Int32 Function(Int32, Pointer<Int32>, Int32)>(symbol: 'pty2_waitpid')
external int _pty2Waitpid(int pid, Pointer<Int32> outStatus, int options);

@Native<Int32 Function(Int32, Uint16, Uint16, Uint16, Uint16)>(
  symbol: 'pty2_resize',
)
external int _pty2Resize(int fd, int cols, int rows, int xpixel, int ypixel);

@Native<Pointer<Void> Function(UintPtr, Int32, Int32, Int32, Int32)>(
  symbol: 'pty2_alloc_main_state',
)
external Pointer<Void> _pty2AllocMainState(
  int bufSize,
  int ptm,
  int statusFd,
  int shimPid,
  int shellPid,
);

@Native<Void Function(Pointer<Void>)>(symbol: 'pty2_dispose_main_state')
external void _pty2DisposeMainState(Pointer<Void> ptr);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'pty2_get_ptm', isLeaf: true)
external int _pty2GetPtm(Pointer<Void> ptr);

@Native<Void Function(Pointer<Void>)>(symbol: 'pty2_close_ptm')
external void _pty2ClosePtm(Pointer<Void> ptr);

@Native<Uint8 Function(Pointer<Void>)>(symbol: 'pty2_is_stopped', isLeaf: true)
external int _pty2IsStopped(Pointer<Void> ptr);

@Native<Int32 Function(Pointer<Void>, Int32, Pointer<Int32>)>(
  symbol: 'pty2_reap_status',
)
external int _pty2ReapStatus(
  Pointer<Void> mainState,
  int blocking,
  Pointer<Int32> outStatus,
);

@Native<Int32 Function(Pointer<Void>, Int32)>(symbol: 'pty2_kill_shell')
external int _pty2KillShell(Pointer<Void> mainState, int sig);

Map<String, String> _buildUnixEnvironment(
  Map<String, String>? customEnvironment,
) {
  const inheritedKeys = {
    'LOGNAME',
    'USER',
    'DISPLAY',
    'LC_CTYPE',
    'HOME',
    'PATH',
  };

  return {
    'TERM': 'xterm-256color',
    'LANG': 'en_US.UTF-8',
    for (final MapEntry(:key, :value) in Platform.environment.entries)
      if (inheritedKeys.contains(key)) key: value,
    ...?customEnvironment,
  };
}

String _resolveExecutablePath(String executable, String? pathEnv) {
  if (executable.contains('/')) return executable;

  final searchPath = pathEnv ?? Platform.environment['PATH'] ?? '';
  for (final dir in searchPath.split(':')) {
    if (dir.isEmpty) continue;
    final candidate = '$dir/$executable';
    if (File(candidate).existsSync()) return candidate;
  }

  return executable;
}

Pointer<Pointer<Utf8>> _allocateNativeStringArray(
  Arena arena,
  Iterable<String> strings,
) {
  final list = strings.toList(growable: false);
  final array = arena<Pointer<Utf8>>(list.length + 1);
  array[list.length] = nullptr;

  for (var i = 0; i < list.length; i++) {
    array[i] = list[i].toNativeUtf8(allocator: arena);
  }

  return array;
}

int _decodeWaitStatus(int status) {
  if ((status & 0x7F) != 0) {
    return 128 + (status & 0x7F);
  }
  return (status & 0xFF00) >> 8;
}

int? _reapExitCode(Pointer<Void> mainState, {required bool blocking}) {
  if (mainState == nullptr) return null;
  return using((arena) {
    final statusPointer = arena<Int32>();
    final ret = _pty2ReapStatus(mainState, blocking ? 1 : 0, statusPointer);
    if (ret == 0) {
      return null;
    }
    if (ret < 0) {
      return -1;
    }
    return _decodeWaitStatus(statusPointer.value);
  });
}

void _cleanupSpawnFailure({
  required Arena arena,
  required int shellPid,
  required int shimPid,
  required int mainPtm,
  required int statusFd,
  int workerPtm = -1,
}) {
  if (workerPtm >= 0) unix.close(workerPtm);
  if (mainPtm >= 0) unix.close(mainPtm);
  if (statusFd >= 0) unix.close(statusFd);
  if (shellPid > 1) {
    unix.kill(-shellPid, consts.SIGKILL);
    unix.kill(shellPid, consts.SIGKILL);
  }
  if (shimPid > 0) _pty2Waitpid(shimPid, arena<Int32>(), 0);
}

final class PtyCoreUnix implements PtyCore, Finalizable {
  factory PtyCoreUnix.start(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool raw = false,
    int readBufferSize = PtyCoreUnixWorker.defaultBufferSize,
  }) {
    final effectiveEnv = _buildUnixEnvironment(environment);
    final resolvedExecutable = _resolveExecutablePath(
      executable,
      effectiveEnv['PATH'],
    );

    return using((Arena arena) {
      final nativeExecutable = resolvedExecutable.toNativeUtf8(
        allocator: arena,
      );
      final nativeWorkDir =
          workingDirectory?.toNativeUtf8(allocator: arena) ?? nullptr;

      final argv = _allocateNativeStringArray(arena, [
        executable,
        ...arguments,
      ]);
      final env = _allocateNativeStringArray(
        arena,
        effectiveEnv.entries.map((e) => '${e.key}=${e.value}'),
      );

      final pPtm = arena<Int32>();
      final pStatusFd = arena<Int32>();
      final pShimPid = arena<Int32>();
      final shellPid = _pty2SpawnUnix(
        nativeExecutable,
        argv,
        env,
        nativeWorkDir,
        80,
        20,
        raw ? 1 : 0,
        pPtm,
        pStatusFd,
        pShimPid,
      );

      if (shellPid == -2) {
        throw PtyException('openpty failed');
      }
      if (shellPid < 0) {
        throw PtyException('fork failed.');
      }

      final ptm = pPtm.value;
      final statusFd = pStatusFd.value;
      final shimPid = pShimPid.value;
      final workerPtm = _pty2DupCloexec(ptm);
      if (workerPtm < 0) {
        _cleanupSpawnFailure(
          arena: arena,
          shellPid: shellPid,
          shimPid: shimPid,
          mainPtm: ptm,
          statusFd: statusFd,
        );
        throw PtyException('dup failed');
      }

      return PtyCoreUnix._(
        shellPid: shellPid,
        shimPid: shimPid,
        mainPtm: ptm,
        workerPtm: workerPtm,
        statusFd: statusFd,
        readBufferSize: readBufferSize,
      );
    });
  }

  PtyCoreUnix._({
    required int shellPid,
    required int shimPid,
    required int mainPtm,
    required int workerPtm,
    required int statusFd,
    int readBufferSize = PtyCoreUnixWorker.defaultBufferSize,
  }) {
    final nativeMem = _pty2AllocMainState(
      0,
      mainPtm,
      statusFd,
      shimPid,
      shellPid,
    );
    if (nativeMem == nullptr) {
      using((arena) {
        _cleanupSpawnFailure(
          arena: arena,
          shellPid: shellPid,
          shimPid: shimPid,
          mainPtm: mainPtm,
          statusFd: statusFd,
          workerPtm: workerPtm,
        );
      });
      throw PtyException('alloc failed');
    }
    _nativeMem = nativeMem;
    _worker = PtyCoreUnixWorker(
      ptm: workerPtm,
      mainStateAddress: nativeMem.address,
      readBufferSize: readBufferSize,
    );

    _finalizer.attach(this, _nativeMem, detach: this);
  }

  late final Pointer<Void> _nativeMem;
  bool _writerTaken = false;
  static final _finalizer = NativeFinalizer(
    Native.addressOf<NativeFunction<Void Function(Pointer<Void>)>>(
      _pty2DisposeMainState,
    ),
  );

  late final PtyCoreUnixWorker _worker;

  @override
  PtyCoreUnixWorker get worker => _worker;

  @override
  PtyCoreWriter takeWriter() {
    if (_writerTaken) {
      throw StateError('PTY writer ownership has already been transferred.');
    }
    _writerTaken = true;
    final ptm = _pty2GetPtm(_nativeMem);
    if (ptm < 0 || _pty2IsStopped(_nativeMem) != 0) {
      return const ClosedPtyCoreWriter();
    }
    final writerPtm = _pty2DupCloexec(ptm);
    if (writerPtm < 0) {
      return const ClosedPtyCoreWriter();
    }
    return _PtyCoreUnixWriter(
      ptm: writerPtm,
      mainStateAddress: _nativeMem.address,
    );
  }

  @override
  Uint8List? read() => _worker.read();

  @override
  void onReaderClosed() {
    _pty2ClosePtm(_nativeMem);
  }

  @override
  int? exitCodeNonBlocking() => _reapExitCode(_nativeMem, blocking: false);

  @override
  int exitCodeBlocking() => _worker.exitCodeBlocking();

  bool _killed = false;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (_killed && signal != ProcessSignal.sigkill) {
      _pty2ClosePtm(_nativeMem);
      return false;
    }

    final sigNum = _mapSignal(signal);
    final delivered = _pty2KillShell(_nativeMem, sigNum) != 0;
    _killed = true;
    // Also send SIGHUP before closing ptm so interactive shells that ignore
    // SIGTERM exit immediately.
    if (delivered && sigNum != consts.SIGKILL && sigNum != consts.SIGHUP) {
      _pty2KillShell(_nativeMem, consts.SIGHUP);
    }
    _pty2ClosePtm(_nativeMem);
    return delivered;
  }

  int _mapSignal(ProcessSignal signal) => switch (signal) {
    ProcessSignal.sigterm => consts.SIGTERM,
    ProcessSignal.sigkill => consts.SIGKILL,
    ProcessSignal.sighup => consts.SIGHUP,
    ProcessSignal.sigint => consts.SIGINT,
    ProcessSignal.sigusr1 => consts.SIGUSR1,
    ProcessSignal.sigusr2 => consts.SIGUSR2,
    _ => consts.SIGTERM,
  };

  @override
  void resize(
    int width,
    int height, {
    int pixelWidth = 0,
    int pixelHeight = 0,
  }) {
    final ptm = _pty2GetPtm(_nativeMem);
    if (ptm < 0) return;
    _pty2Resize(
      ptm,
      width.clamp(0, 65535),
      height.clamp(0, 65535),
      pixelWidth.clamp(0, 65535),
      pixelHeight.clamp(0, 65535),
    );
  }

  @override
  void write(List<int> data) {
    if (_writerTaken) {
      throw StateError(
        'PTY writer ownership has already been transferred via takeWriter().',
      );
    }
    if (data.isEmpty || _pty2IsStopped(_nativeMem) != 0) return;
    final ptm = _pty2GetPtm(_nativeMem);
    if (ptm < 0) return;
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    using((arena) {
      final buf = arena<Uint8>(_PtyCoreUnixWriter._bufferSize);
      final pfd = arena<pollfd>();
      _PtyCoreUnixWriter._writeBytes(
        ptm: ptm,
        mainState: _nativeMem,
        buf: buf,
        pfd: pfd,
        data: bytes,
      );
    });
  }
}

final class _PtyCoreUnixWriter implements PtyCoreWriter {
  static const _bufferSize = 81920;

  final int _ptm;
  final int _mainStateAddress;

  bool _ptmClosed = false;
  Pointer<Uint8>? _writeBuffer;
  Pointer<pollfd>? _pPollFd;

  _PtyCoreUnixWriter({required int ptm, required int mainStateAddress})
    : _ptm = ptm,
      _mainStateAddress = mainStateAddress;

  Pointer<Void> get _mainState => Pointer<Void>.fromAddress(_mainStateAddress);

  bool get _isStopped =>
      _mainStateAddress == 0 || _pty2IsStopped(_mainState) != 0;

  void _closePtm() {
    if (!_ptmClosed && _ptm >= 0) {
      _ptmClosed = true;
      unix.close(_ptm);
    }
  }

  @override
  PtyWriteStatus write(Uint8List data) {
    if (_ptmClosed || _ptm < 0 || _isStopped) return PtyWriteStatus.closed;
    if (data.isEmpty) return PtyWriteStatus.written;
    final buf = _writeBuffer ??= calloc<Uint8>(_bufferSize);
    final pfd = _pPollFd ??= calloc<pollfd>();
    return _writeBytes(
      ptm: _ptm,
      mainState: _mainState,
      buf: buf,
      pfd: pfd,
      data: data,
    );
  }

  static PtyWriteStatus _writeBytes({
    required int ptm,
    required Pointer<Void> mainState,
    required Pointer<Uint8> buf,
    required Pointer<pollfd> pfd,
    required Uint8List data,
  }) {
    var offset = 0;
    while (offset < data.length) {
      if (_pty2IsStopped(mainState) != 0) return PtyWriteStatus.closed;
      final remaining = data.length - offset;
      final chunkLen = remaining > _bufferSize ? _bufferSize : remaining;
      buf.asTypedList(chunkLen).setRange(0, chunkLen, data, offset);
      if (!_writeChunk(ptm, mainState, buf, pfd, chunkLen)) {
        return PtyWriteStatus.closed;
      }
      offset += chunkLen;
    }
    return PtyWriteStatus.written;
  }

  static bool _writeChunk(
    int ptm,
    Pointer<Void> mainState,
    Pointer<Uint8> buf,
    Pointer<pollfd> pfd,
    int chunkLen,
  ) {
    var chunkOffset = 0;
    while (chunkOffset < chunkLen) {
      if (_pty2IsStopped(mainState) != 0) return false;
      final written = _pty2Write(
        ptm,
        (buf + chunkOffset).cast(),
        chunkLen - chunkOffset,
      );
      if (written > 0) {
        chunkOffset += written;
        continue;
      }
      if (written == -consts.EINTR) continue;
      if (written == -consts.EAGAIN) {
        if (!_waitForWritable(ptm, mainState, pfd)) return false;
        continue;
      }
      return false;
    }
    return true;
  }

  static bool _waitForWritable(
    int ptm,
    Pointer<Void> mainState,
    Pointer<pollfd> pfd,
  ) {
    final hangupMask = consts.POLLHUP | consts.POLLERR | consts.POLLNVAL;
    while (_pty2IsStopped(mainState) == 0) {
      pfd.ref
        ..fd = ptm
        ..events = consts.POLLOUT
        ..revents = 0;
      final ret = _pty2Poll(pfd.cast(), 1, 50);
      if (ret == -consts.EINTR || ret == 0) continue;
      if (ret < 0) return false;
      final revents = pfd.ref.revents;
      if ((revents & hangupMask) != 0) return false;
      if ((revents & consts.POLLOUT) != 0) return true;
    }
    return false;
  }

  @override
  void free() {
    _closePtm();
    if (_writeBuffer != null && _writeBuffer != nullptr) {
      calloc.free(_writeBuffer!);
      _writeBuffer = null;
    }
    if (_pPollFd != null && _pPollFd != nullptr) {
      calloc.free(_pPollFd!);
      _pPollFd = null;
    }
  }
}

final class PtyCoreUnixWorker implements PtyCoreWorker {
  final int ptm;
  final int mainStateAddress;

  /// Default Unix reader buffer size in bytes (`128 KiB`).
  static const int defaultBufferSize = defaultPtyReadBufferSize;

  /// Minimum clamped Unix reader buffer size in bytes (`64 KiB`).
  static const int minBufferSize = minPtyReadBufferSize;

  /// Maximum clamped Unix reader buffer size in bytes (`1024 KiB`).
  static const int maxBufferSize = maxPtyReadBufferSize;

  /// Effective clamped native reader buffer capacity in bytes.
  final int bufferSize;

  bool _ptmClosed = false;
  Pointer<Uint8>? _buffer;
  Pointer<pollfd>? _pPollFd;

  PtyCoreUnixWorker({
    required this.ptm,
    required this.mainStateAddress,
    int readBufferSize = defaultBufferSize,
  }) : bufferSize = clampPtyReadBufferSize(readBufferSize);

  Pointer<Void> get _mainState => Pointer<Void>.fromAddress(mainStateAddress);

  bool get _isStopped =>
      mainStateAddress == 0 || _pty2IsStopped(_mainState) != 0;

  bool get _isShellReaped =>
      mainStateAddress == 0 || _pty2ReapStatus(_mainState, 0, nullptr) != 0;

  void _closePtm() {
    if (!_ptmClosed && ptm >= 0) {
      _ptmClosed = true;
      unix.close(ptm);
    }
  }

  @override
  Uint8List? read() {
    if (_ptmClosed || ptm < 0 || _isStopped) return null;
    final buf = _buffer ??= calloc<Uint8>(bufferSize);
    final pfd = _pPollFd ??= calloc<pollfd>();
    while (!_isStopped) {
      if (!_waitForReadable(pfd)) return null;

      final readlen = _pty2Read(ptm, buf.cast(), bufferSize);
      if (readlen == -consts.EAGAIN) continue;
      if (readlen <= 0) return null;

      var total = readlen;
      while (total < bufferSize && !_isStopped) {
        final more = _pty2Read(ptm, (buf + total).cast(), bufferSize - total);
        if (more <= 0) break;
        total += more;
      }
      return Uint8List.fromList(buf.asTypedList(total));
    }
    return null;
  }

  bool _hasTrailingInput(Pointer<pollfd> pfd) {
    pfd.ref
      ..fd = ptm
      ..events = consts.POLLIN
      ..revents = 0;
    final drainRet = _pty2Poll(pfd.cast(), 1, 0);
    return drainRet > 0 && (pfd.ref.revents & consts.POLLIN) != 0;
  }

  bool _waitForReadable(Pointer<pollfd> pfd) {
    final hangupMask = consts.POLLHUP | consts.POLLERR | consts.POLLNVAL;
    while (!_isStopped) {
      pfd.ref
        ..fd = ptm
        ..events = consts.POLLIN
        ..revents = 0;

      final ret = _pty2Poll(pfd.cast(), 1, 50);
      if (ret == -consts.EINTR) continue;
      if (ret < 0) return false;
      if (ret == 0) {
        if (!_isShellReaped) continue;
        return _hasTrailingInput(pfd);
      }

      final revents = pfd.ref.revents;
      if ((revents & consts.POLLIN) != 0) return true;
      if ((revents & hangupMask) != 0) return false;
    }
    return false;
  }

  @override
  int exitCodeBlocking() => _reapExitCode(_mainState, blocking: true) ?? -1;

  @override
  void free() {
    _closePtm();
    if (_buffer != null && _buffer != nullptr) {
      calloc.free(_buffer!);
      _buffer = null;
    }
    if (_pPollFd != null && _pPollFd != nullptr) {
      calloc.free(_pPollFd!);
      _pPollFd = null;
    }
  }
}
