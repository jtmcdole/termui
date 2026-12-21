import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'kitty_medium.dart';
import 'kitty_medium_posix.dart';
import 'kitty_shm_macos.dart';

export 'kitty_medium.dart';

final RegExp _pathSeparatorRegex = RegExp(r'[/\\]');

typedef _ResolvedKittyTarget = ({
  String? rootDir,
  List<String> relativeSegments,
  String? leafName,
  String? fullPath,
  bool notFound,
});

const _ResolvedKittyTarget _invalidTarget = (
  rootDir: null,
  relativeSegments: <String>[],
  leafName: null,
  fullPath: null,
  notFound: false,
);

const _ResolvedKittyTarget _notFoundTarget = (
  rootDir: null,
  relativeSegments: <String>[],
  leafName: null,
  fullPath: null,
  notFound: true,
);

/// Returns whether the current `dart:io` platform supports reading Kitty
/// transmission medium [medium] (`'t'` temp file, `'s'` POSIX shared memory,
/// or `'f'` local regular file).
bool platformSupportsKittyMedium(String medium) => switch (medium) {
  't' || 'f' => true,
  's' => Platform.isLinux || Platform.isMacOS,
  _ => false,
};

bool _hasParentTraversal(String path) =>
    path.split(_pathSeparatorRegex).contains('..');

String _normalizePrefix(String raw) {
  final sep = Platform.pathSeparator;
  final normalized = Platform.isWindows
      ? raw.replaceAll('/', sep).toLowerCase()
      : raw;
  return normalized.endsWith(sep) ? normalized : '$normalized$sep';
}

List<String> _canonicalAllowedTempPrefixes() {
  final candidates = <String>[
    Directory.systemTemp.path,
    if (!Platform.isWindows) '/tmp',
    if (!Platform.isWindows) '/var/tmp',
    if (Platform.isMacOS) '/private/tmp',
    if (Platform.isLinux) '/dev/shm',
  ];
  final prefixes = <String>[];
  for (final dirPath in candidates) {
    try {
      final resolved = Directory(dirPath).resolveSymbolicLinksSync();
      prefixes.add(_normalizePrefix(resolved));
    } on FileSystemException {
      // Skip non-existent temp roots on this platform.
    }
  }
  return prefixes;
}

String? _matchingAllowedTempPrefix(String path) {
  final normalized = _normalizePrefix(path);
  for (final prefix in _canonicalAllowedTempPrefixes()) {
    if (normalized.startsWith(prefix)) return prefix;
  }
  return null;
}

bool _isUncOrDoubleSlash(String path) =>
    path.length >= 2 &&
    (path[0] == r'\' || path[0] == '/') &&
    (path[1] == r'\' || path[1] == '/');

_ResolvedKittyTarget _resolveTempTarget(String decoded) {
  if (_hasParentTraversal(decoded) ||
      _isUncOrDoubleSlash(decoded) ||
      !File(decoded).isAbsolute ||
      !decoded.contains('tty-graphics-protocol')) {
    return _invalidTarget;
  }
  final parent = File(decoded).parent;
  if (!parent.existsSync()) {
    return _matchingAllowedTempPrefix(parent.path) != null
        ? _notFoundTarget
        : _invalidTarget;
  }
  final String canonicalParent;
  try {
    canonicalParent = parent.resolveSymbolicLinksSync();
  } on FileSystemException {
    return _invalidTarget;
  }
  final matchedPrefix = _matchingAllowedTempPrefix(canonicalParent);
  if (matchedPrefix == null) {
    return _invalidTarget;
  }
  final leaf = decoded.split(_pathSeparatorRegex).last;
  if (leaf.isEmpty ||
      leaf == '.' ||
      leaf == '..' ||
      (Platform.isWindows && leaf.contains(':'))) {
    return _invalidTarget;
  }
  final sep = Platform.pathSeparator;
  final fullPath = canonicalParent.endsWith(sep)
      ? '$canonicalParent$leaf'
      : '$canonicalParent$sep$leaf';
  // Enforce the Kitty spec marker on the canonicalized path so a symlink
  // inside /tmp cannot smuggle an unrelated temp file past the check.
  if (!fullPath.contains('tty-graphics-protocol')) {
    return _invalidTarget;
  }
  final normalizedParent = _normalizePrefix(canonicalParent);
  final relativePart = normalizedParent.substring(matchedPrefix.length);
  final relativeSegments = relativePart
      .split(_pathSeparatorRegex)
      .where((segment) => segment.isNotEmpty)
      .toList();
  final rootDir = matchedPrefix.length > 1 && matchedPrefix.endsWith(sep)
      ? matchedPrefix.substring(0, matchedPrefix.length - 1)
      : matchedPrefix;
  return (
    rootDir: rootDir,
    relativeSegments: relativeSegments,
    leafName: leaf,
    fullPath: fullPath,
    notFound: false,
  );
}

_ResolvedKittyTarget _resolveShmTarget(String decoded) {
  if (!Platform.isLinux) return _invalidTarget;
  final clean = normalizeKittyShmLeafName(decoded);
  if (clean == null) return _invalidTarget;
  return (
    rootDir: '/dev/shm',
    relativeSegments: const <String>[],
    leafName: clean,
    fullPath: '/dev/shm/$clean',
    notFound: false,
  );
}

_ResolvedKittyTarget _resolveTarget(String medium, String decoded) =>
    switch (medium) {
      't' => _resolveTempTarget(decoded),
      's' => _resolveShmTarget(decoded),
      _ => _invalidTarget,
    };

KittyMediumReadResult _readFileSlice(
  File file, {
  required int maxBytes,
  required int offset,
  required int? size,
  bool checkTotalFileSize = false,
}) {
  final raf = file.openSync();
  try {
    final fileLen = raf.lengthSync();
    if (checkTotalFileSize && fileLen > maxBytes) {
      return const KittyMediumReadTooLarge();
    }
    if (offset > fileLen) return const KittyMediumReadInvalid();
    final available = fileLen - offset;
    final effectiveSize = (size != null && size > 0) ? size : available;
    final readLen = math.min(effectiveSize, available);
    if (readLen > maxBytes) return const KittyMediumReadTooLarge();
    if (readLen == 0) return KittyMediumReadOk(Uint8List(0));
    if (offset > 0) raf.setPositionSync(offset);
    return KittyMediumReadOk(raf.readSync(readLen));
  } finally {
    raf.closeSync();
  }
}

void _deleteBestEffort(File file) {
  try {
    file.deleteSync();
  } on FileSystemException {
    // Best-effort unlink per Kitty Graphics Protocol spec.
  }
}

KittyMediumReadResult _readWindowsKittyFile(
  String targetPath, {
  required int maxBytes,
  required int offset,
  required int? size,
  required bool unlink,
  required bool Function(Uint8List bytes)? shouldUnlink,
  bool checkTotalFileSize = false,
}) {
  final entityType = FileSystemEntity.typeSync(targetPath, followLinks: false);
  if (entityType == FileSystemEntityType.notFound) {
    return const KittyMediumReadNotFound();
  }
  if (entityType != FileSystemEntityType.file) {
    return const KittyMediumReadInvalid();
  }

  final file = File(targetPath);
  final KittyMediumReadResult result;
  try {
    result = _readFileSlice(
      file,
      maxBytes: maxBytes,
      offset: offset,
      size: size,
      checkTotalFileSize: checkTotalFileSize,
    );
  } on FileSystemException {
    return const KittyMediumReadInvalid();
  }
  if (unlink &&
      result is KittyMediumReadOk &&
      (shouldUnlink == null || shouldUnlink(result.bytes))) {
    _deleteBestEffort(file);
  }
  return result;
}

KittyMediumReadResult _readRegularFileMedium(
  String decoded, {
  required int maxBytes,
  required int offset,
  required int? size,
}) {
  if (_hasParentTraversal(decoded) ||
      _isUncOrDoubleSlash(decoded) ||
      !File(decoded).isAbsolute) {
    return const KittyMediumReadInvalid();
  }
  final leaf = decoded.split(_pathSeparatorRegex).last;
  if (leaf.isEmpty ||
      leaf == '.' ||
      leaf == '..' ||
      (Platform.isWindows && leaf.contains(':'))) {
    return const KittyMediumReadInvalid();
  }
  if (!Platform.isWindows) {
    return readRegularFileSafe(
      path: decoded,
      maxBytes: maxBytes,
      offset: offset,
      size: size,
    );
  }
  return _readWindowsKittyFile(
    decoded,
    maxBytes: maxBytes,
    offset: offset,
    size: size,
    unlink: false,
    shouldUnlink: null,
    checkTotalFileSize: true,
  );
}

/// Reads a Kitty Graphics Protocol temp file (`t=t`), Linux/macOS POSIX
/// shared-memory object (`t=s`), or local regular file (`t=f`), enforcing
/// [maxBytes] and safety checks.
///
/// When [unlink] is `true` and [medium] is `'t'` or `'s'`, the backing file or
/// shared-memory object is unlinked after a successful read (and after
/// [shouldUnlink], if provided, returns `true`). Regular files (`t=f`) are
/// never unlinked.
KittyMediumReadResult readPlatformKittyMedium(
  String medium,
  Uint8List encodedPathBytes, {
  required int maxBytes,
  int offset = 0,
  int? size,
  bool unlink = true,
  bool Function(Uint8List bytes)? shouldUnlink,
}) {
  if (!platformSupportsKittyMedium(medium)) {
    return const KittyMediumReadUnsupported();
  }
  if (offset < 0 || (size != null && size < 0)) {
    return const KittyMediumReadInvalid();
  }

  final String decoded;
  try {
    decoded = utf8.decode(encodedPathBytes);
  } on FormatException {
    return const KittyMediumReadInvalid();
  }
  if (decoded.isEmpty || decoded.contains('\x00')) {
    return const KittyMediumReadInvalid();
  }
  if (medium == 'f') {
    return _readRegularFileMedium(
      decoded,
      maxBytes: maxBytes,
      offset: offset,
      size: size,
    );
  }
  if (medium == 's' && Platform.isMacOS) {
    return readMacosPosixShm(
      decoded,
      maxBytes: maxBytes,
      offset: offset,
      size: size,
      unlink: unlink,
      shouldUnlink: shouldUnlink,
    );
  }

  final resolved = _resolveTarget(medium, decoded);
  if (resolved.notFound) return const KittyMediumReadNotFound();
  final targetPath = resolved.fullPath;
  if (targetPath == null) return const KittyMediumReadInvalid();

  if (!Platform.isWindows) {
    return readPosixKittyFile(
      rootDir: resolved.rootDir!,
      relativeSegments: resolved.relativeSegments,
      leafName: resolved.leafName!,
      maxBytes: maxBytes,
      offset: offset,
      size: size,
      unlink: unlink,
      shouldUnlink: shouldUnlink,
    );
  }

  return _readWindowsKittyFile(
    targetPath,
    maxBytes: maxBytes,
    offset: offset,
    size: size,
    unlink: unlink,
    shouldUnlink: shouldUnlink,
  );
}

const Duration _mediaWorkerIdleTimeout = Duration(milliseconds: 500);

typedef _MediaWorkerRequest = ({
  int id,
  String medium,
  Uint8List encodedPathBytes,
  int maxBytes,
  int offset,
  int? size,
  bool unlink,
  bool compressed,
  int format,
  int expectedWidth,
  int expectedHeight,
  int? preopenedFd,
});

typedef _MediaWorkerUnlinkItem = ({
  String medium,
  Uint8List encodedPathBytes,
  int offset,
  int? size,
  int minBytes,
  int maxBytes,
});

typedef _MediaWorkerBatch = ({
  _MediaWorkerRequest? request,
  List<_MediaWorkerUnlinkItem> unlinkBatch,
});

enum _WorkerStatus { ok, okNative, notFound, tooLarge, invalid, unsupported }

typedef _MediaWorkerResponse = ({
  int id,
  _WorkerStatus status,
  TransferableTypedData? data,
  int nativeAddress,
  int nativeLength,
});

int? _checkedPixelCount(int width, int height, int bpp, int maxBytes) {
  if (width <= 0 || height <= 0) return 0;
  if (maxBytes < 0 || width > (maxBytes ~/ bpp) ~/ height) return null;
  return width * height;
}

Uint8List? _normalizeWorkerPixels({
  required Uint8List rawBytes,
  required bool compressed,
  required int maxBytes,
  required int format,
  required int expectedWidth,
  required int expectedHeight,
}) {
  if (format != 24 && format != 32) return null;
  final bytes = compressed
      ? inflateKittyZlibBounded(
          rawBytes,
          maxBytes: maxBytes,
          decoder: zlib.decoder,
        )
      : rawBytes;
  if (bytes == null) return null;
  if (expectedWidth <= 0 || expectedHeight <= 0) {
    return format == 32 ? bytes : null;
  }
  final bpp = format == 24 ? 3 : 4;
  final pixelCount = _checkedPixelCount(
    expectedWidth,
    expectedHeight,
    bpp,
    maxBytes,
  );
  if (pixelCount == null) throw const KittyPayloadTooLargeException();
  final needed = pixelCount * bpp;
  if (bytes.length < needed) return null;
  return bytes.length == needed
      ? bytes
      : Uint8List.sublistView(bytes, 0, needed);
}

void _unlinkMediumBestEffort(_MediaWorkerUnlinkItem item) {
  if (item.medium != 't' && item.medium != 's') return;
  final String decoded;
  try {
    decoded = utf8.decode(item.encodedPathBytes);
  } on FormatException {
    return;
  }
  if (decoded.isEmpty || decoded.contains('\x00')) return;
  if (item.medium == 's' && Platform.isMacOS) {
    unlinkMacosPosixShm(
      decoded,
      offset: item.offset,
      size: item.size,
      minBytes: item.minBytes,
      maxBytes: item.maxBytes,
    );
    return;
  }
  final resolved = _resolveTarget(item.medium, decoded);
  final targetPath = resolved.fullPath;
  if (resolved.notFound || targetPath == null) return;
  if (!Platform.isWindows) {
    unlinkPosixKittyFile(
      rootDir: resolved.rootDir!,
      relativeSegments: resolved.relativeSegments,
      leafName: resolved.leafName!,
      offset: item.offset,
      size: item.size,
      minBytes: item.minBytes,
      maxBytes: item.maxBytes,
    );
    return;
  }
  final entityType = FileSystemEntity.typeSync(targetPath, followLinks: false);
  if (entityType == FileSystemEntityType.file) {
    final file = File(targetPath);
    final len = file.lengthSync();
    if (kittyMediumSliceFitsBounds(
      len,
      offset: item.offset,
      size: item.size,
      minBytes: item.minBytes,
      maxBytes: item.maxBytes,
    )) {
      _deleteBestEffort(file);
    }
  }
}

_MediaWorkerResponse _statusResponse(int id, _WorkerStatus status) =>
    (id: id, status: status, data: null, nativeAddress: 0, nativeLength: 0);

bool _supportsPosixNativeFastPath(_MediaWorkerRequest message) =>
    !Platform.isWindows &&
    !message.compressed &&
    (message.format == 32 ||
        (message.format == 24 &&
            message.expectedWidth > 0 &&
            message.expectedHeight > 0)) &&
    (message.medium == 't' || (message.medium == 's' && Platform.isLinux));

_MediaWorkerResponse _nativeReadErrorResponse(
  int id,
  KittyMediumReadResult? error,
) => switch (error) {
  KittyMediumReadNotFound() => _statusResponse(id, _WorkerStatus.notFound),
  KittyMediumReadTooLarge() => _statusResponse(id, _WorkerStatus.tooLarge),
  KittyMediumReadUnsupported() => _statusResponse(
    id,
    _WorkerStatus.unsupported,
  ),
  _ => _statusResponse(id, _WorkerStatus.invalid),
};

String? _decodePosixMediumPath(Uint8List encodedPathBytes) {
  try {
    final decoded = utf8.decode(encodedPathBytes);
    if (decoded.isEmpty || decoded.contains('\x00')) return null;
    return decoded;
  } on FormatException {
    return null;
  }
}

_MediaWorkerResponse? _tryExecutePosixNativeRequest(
  _MediaWorkerRequest message,
) {
  if (!_supportsPosixNativeFastPath(message)) return null;
  if (message.offset < 0 || (message.size != null && message.size! < 0)) {
    final fd = message.preopenedFd;
    if (fd != null) closePreopenedPlatformKittyShm(fd);
    return _statusResponse(message.id, _WorkerStatus.invalid);
  }
  final bpp = message.format == 24 ? 3 : 4;
  final pixelCount = _checkedPixelCount(
    message.expectedWidth,
    message.expectedHeight,
    bpp,
    message.maxBytes,
  );
  if (pixelCount == null) {
    final fd = message.preopenedFd;
    if (fd != null) closePreopenedPlatformKittyShm(fd);
    return _statusResponse(message.id, _WorkerStatus.tooLarge);
  }
  final preopenedFd = message.preopenedFd;
  if (preopenedFd != null) {
    final outcome = readPreopenedPosixFdToNative(
      fd: preopenedFd,
      maxBytes: message.maxBytes,
      offset: message.offset,
      size: message.size,
      minBytes: pixelCount * bpp,
    );
    final buf = outcome.buffer;
    if (buf == null) return _nativeReadErrorResponse(message.id, outcome.error);
    return (
      id: message.id,
      status: _WorkerStatus.okNative,
      data: null,
      nativeAddress: buf.address,
      nativeLength: buf.length,
    );
  }
  final decoded = _decodePosixMediumPath(message.encodedPathBytes);
  if (decoded == null) {
    return _statusResponse(message.id, _WorkerStatus.invalid);
  }
  final resolved = _resolveTarget(message.medium, decoded);
  if (resolved.notFound) {
    return _statusResponse(message.id, _WorkerStatus.notFound);
  }
  if (resolved.fullPath == null) {
    return _statusResponse(message.id, _WorkerStatus.invalid);
  }
  final outcome = readPosixKittyFileToNative(
    rootDir: resolved.rootDir!,
    relativeSegments: resolved.relativeSegments,
    leafName: resolved.leafName!,
    maxBytes: message.maxBytes,
    offset: message.offset,
    size: message.size,
    minBytes: pixelCount * bpp,
    unlink: message.unlink,
  );
  final buf = outcome.buffer;
  if (buf == null) return _nativeReadErrorResponse(message.id, outcome.error);
  return (
    id: message.id,
    status: _WorkerStatus.okNative,
    data: null,
    nativeAddress: buf.address,
    nativeLength: buf.length,
  );
}

_MediaWorkerResponse _executeWorkerRequest(_MediaWorkerRequest message) {
  final nativeRes = _tryExecutePosixNativeRequest(message);
  if (nativeRes != null) return nativeRes;

  Uint8List? validatedPixels;
  var normalizedTooLarge = false;
  var normalizedAttempted = false;

  bool validate(Uint8List rawBytes) {
    normalizedAttempted = true;
    try {
      validatedPixels = _normalizeWorkerPixels(
        rawBytes: rawBytes,
        compressed: message.compressed,
        maxBytes: message.maxBytes,
        format: message.format,
        expectedWidth: message.expectedWidth,
        expectedHeight: message.expectedHeight,
      );
    } on KittyPayloadTooLargeException {
      normalizedTooLarge = true;
      validatedPixels = null;
    }
    return validatedPixels != null;
  }

  final preopenedFd = message.preopenedFd;
  final result = preopenedFd != null
      ? readPreopenedPlatformKittyShm(
          preopenedFd,
          maxBytes: message.maxBytes,
          offset: message.offset,
          size: message.size,
        )
      : readPlatformKittyMedium(
          message.medium,
          message.encodedPathBytes,
          maxBytes: message.maxBytes,
          offset: message.offset,
          size: message.size,
          unlink: message.unlink,
          shouldUnlink: message.unlink ? validate : null,
        );
  if (result case KittyMediumReadOk(:final bytes)) {
    if (!normalizedAttempted) validate(bytes);
    return _finalizeOkWorkerResponse(
      message.id,
      validatedPixels,
      tooLarge: normalizedTooLarge,
    );
  }
  return switch (result) {
    KittyMediumReadOk() => _statusResponse(message.id, .invalid),
    KittyMediumReadNotFound() => _statusResponse(message.id, .notFound),
    KittyMediumReadTooLarge() => _statusResponse(message.id, .tooLarge),
    KittyMediumReadInvalid() => _statusResponse(message.id, .invalid),
    KittyMediumReadUnsupported() => _statusResponse(message.id, .unsupported),
    KittyMediumReadCancelled() => _statusResponse(message.id, .invalid),
  };
}

_MediaWorkerResponse _finalizeOkWorkerResponse(
  int id,
  Uint8List? normalized, {
  required bool tooLarge,
}) {
  if (normalized == null) {
    return _statusResponse(id, tooLarge ? .tooLarge : .invalid);
  }
  return (
    id: id,
    status: .ok,
    data: TransferableTypedData.fromList(<Uint8List>[normalized]),
    nativeAddress: 0,
    nativeLength: 0,
  );
}

void _handleWorkerBatch(SendPort replyPort, _MediaWorkerBatch batch) {
  // Run pending unlinks before sending the request reply so clients that reuse
  // temp or shm names immediately after OK never race with a delayed unlink.
  for (final item in batch.unlinkBatch) {
    try {
      _unlinkMediumBestEffort(item);
    } on Object {
      // Best-effort cleanup; never allow an unlink failure to crash the worker.
    }
  }
  final req = batch.request;
  if (req == null) {
    replyPort.send(_statusResponse(0, .ok));
    return;
  }
  try {
    replyPort.send(_executeWorkerRequest(req));
  } on Object {
    replyPort.send(_statusResponse(req.id, .invalid));
  }
}

void _kittyMediaWorkerEntry(SendPort replyPort) {
  final receivePort = ReceivePort();
  replyPort.send(receivePort.sendPort);
  receivePort.listen((Object? message) {
    if (message == null) {
      receivePort.close();
      return;
    }
    if (message is _MediaWorkerBatch) {
      _handleWorkerBatch(replyPort, message);
    }
  });
}

final class _QueuedMediaJob {
  final _MediaWorkerRequest request;
  final bool Function()? isStillNeeded;
  final bool Function()? isAllowed;
  final Object? claimKey;
  final Completer<KittyMediumReadResult> completer;

  _QueuedMediaJob(
    this.request,
    this.isStillNeeded,
    this.isAllowed,
    this.claimKey,
    this.completer,
  );
}

final class _KittyMediaWorkerClient {
  static const int _maxQueuedJobs = 64;
  static const int _maxPendingUnlinks = 128;
  static const int _maxEncodedPathBytes = 4096;

  ReceivePort? _receivePort;
  ReceivePort? _exitPort;
  SendPort? _workerPort;
  Future<SendPort?>? _startingFuture;
  Timer? _idleTimer;
  int _nextId = 1;
  bool _workerBusy = false;
  bool _pumpScheduled = false;
  bool _shutdownPending = false;
  final List<_QueuedMediaJob> _queued = <_QueuedMediaJob>[];
  final List<_MediaWorkerUnlinkItem> _pendingUnlinks =
      <_MediaWorkerUnlinkItem>[];
  final List<Completer<KittyMediumReadResult>> _pendingCancelled =
      <Completer<KittyMediumReadResult>>[];
  final List<Completer<KittyMediumReadResult>> _inFlightCancelled =
      <Completer<KittyMediumReadResult>>[];
  final Map<int, Completer<KittyMediumReadResult>> _pending =
      <int, Completer<KittyMediumReadResult>>{};

  Future<SendPort?> _ensureWorker() {
    final existing = _workerPort;
    if (existing != null) return Future<SendPort?>.value(existing);
    final inFlight = _startingFuture;
    if (inFlight != null) return inFlight;

    final handshake = Completer<SendPort?>();
    final port = ReceivePort();
    final exitPort = ReceivePort();
    _receivePort = port;
    _exitPort = exitPort;
    Zone.root.run(() {
      port.listen(
        (Object? message) => _handleWorkerMessage(handshake, message),
      );
      exitPort.listen((_) => _handleWorkerExit(handshake, port, exitPort));
    });

    final startFuture =
        Isolate.spawn(
          _kittyMediaWorkerEntry,
          port.sendPort,
          onExit: exitPort.sendPort,
          debugName: 'kitty_media_reader',
        ).then((_) => handshake.future).catchError((Object _) {
          _startingFuture = null;
          port.close();
          exitPort.close();
          if (identical(_receivePort, port)) _receivePort = null;
          if (identical(_exitPort, exitPort)) _exitPort = null;
          return null;
        });
    _startingFuture = startFuture;
    return startFuture;
  }

  void _completeCancelled(List<Completer<KittyMediumReadResult>> list) {
    if (list.isEmpty) return;
    final copy = [...list];
    list.clear();
    for (final completer in copy) {
      if (!completer.isCompleted) {
        completer.complete(const KittyMediumReadCancelled());
      }
    }
  }

  void _handleWorkerMessage(Completer<SendPort?> handshake, Object? message) {
    if (message is SendPort) {
      _workerPort = message;
      _startingFuture = null;
      if (!handshake.isCompleted) handshake.complete(message);
      if (_shutdownPending && _queued.isEmpty && _pendingUnlinks.isEmpty) {
        _shutdownPending = false;
        _shutdownIfIdle();
      }
      return;
    }
    if (message is! _MediaWorkerResponse) return;
    _workerBusy = false;
    _completeCancelled(_inFlightCancelled);
    if (message.id != 0) {
      final completer = _pending.remove(message.id);
      if (completer != null && !completer.isCompleted) {
        completer.complete(_decodeResponse(message));
      } else if (message.status == _WorkerStatus.okNative &&
          message.nativeAddress != 0) {
        freePosixNativeBuffer(message.nativeAddress);
      }
    }
    _pump();
  }

  void _handleWorkerExit(
    Completer<SendPort?> handshake,
    ReceivePort expectedPort,
    ReceivePort expectedExitPort,
  ) {
    if (!identical(_receivePort, expectedPort)) return;
    _idleTimer?.cancel();
    _idleTimer = null;
    _workerPort = null;
    _startingFuture = null;
    _workerBusy = false;
    _receivePort = null;
    _exitPort = null;
    expectedPort.close();
    expectedExitPort.close();
    final failedBeforeReady = !handshake.isCompleted;
    if (failedBeforeReady) handshake.complete(null);
    _completeCancelled(_inFlightCancelled);
    if (_pending.isNotEmpty) {
      final inFlight = [..._pending.values];
      _pending.clear();
      for (final completer in inFlight) {
        if (!completer.isCompleted) {
          completer.complete(const KittyMediumReadInvalid());
        }
      }
    }
    if (!failedBeforeReady &&
        (_queued.isNotEmpty || _pendingUnlinks.isNotEmpty)) {
      _schedulePump();
    }
  }

  KittyMediumReadResult _decodeResponse(_MediaWorkerResponse res) =>
      switch (res.status) {
        .ok => KittyMediumReadOk(res.data!.materialize().asUint8List()),
        .okNative => KittyMediumReadOk(
          adoptPosixNativeBuffer(res.nativeAddress, res.nativeLength),
        ),
        .notFound => const KittyMediumReadNotFound(),
        .tooLarge => const KittyMediumReadTooLarge(),
        .unsupported => const KittyMediumReadUnsupported(),
        .invalid => const KittyMediumReadInvalid(),
      };

  Future<KittyMediumReadResult> read(
    _MediaWorkerRequest req, {
    bool Function()? isStillNeeded,
    bool Function()? isAllowed,
    Object? claimKey,
  }) {
    _idleTimer?.cancel();
    _shutdownPending = false;
    if (req.encodedPathBytes.length > _maxEncodedPathBytes) {
      final fd = req.preopenedFd;
      if (fd != null) closePreopenedPlatformKittyShm(fd);
      return Future<KittyMediumReadResult>.value(
        const KittyMediumReadInvalid(),
      );
    }
    _pruneSupersededQueued();
    if (_queued.length >= _maxQueuedJobs) {
      final fd = req.preopenedFd;
      if (fd != null) closePreopenedPlatformKittyShm(fd);
      return Future<KittyMediumReadResult>.value(
        const KittyMediumReadTooLarge(),
      );
    }
    final completer = Completer<KittyMediumReadResult>();
    _queued.add(
      _QueuedMediaJob(req, isStillNeeded, isAllowed, claimKey, completer),
    );
    _schedulePump();
    return completer.future;
  }

  ({bool claimed, int? preopenedFd}) claimQueued(Object claimKey) {
    for (var i = 0; i < _queued.length; i++) {
      final job = _queued[i];
      if (!identical(job.claimKey, claimKey)) continue;
      _queued.removeAt(i);
      if (!job.completer.isCompleted) {
        job.completer.complete(const KittyMediumReadCancelled());
      }
      return (claimed: true, preopenedFd: job.request.preopenedFd);
    }
    return (claimed: false, preopenedFd: null);
  }

  void _schedulePump() {
    if (_workerBusy || _pumpScheduled) return;
    _pumpScheduled = true;
    scheduleMicrotask(() {
      _pumpScheduled = false;
      if (_workerBusy) return;
      _pruneSupersededQueued();
      if (_queued.isEmpty && _pendingUnlinks.isEmpty) {
        if (_workerPort != null && _pending.isEmpty) _resetIdleTimer();
        return;
      }
      if (_workerPort != null) {
        _pump();
        return;
      }
      unawaited(
        _ensureWorker().then((port) {
          if (port == null) {
            _failAllQueuedUnsupported();
            return;
          }
          _pump();
        }),
      );
    });
  }

  void _failAllQueuedUnsupported() {
    for (final job in _queued) {
      final fd = job.request.preopenedFd;
      if (fd != null) closePreopenedPlatformKittyShm(fd);
      if (!job.completer.isCompleted) {
        job.completer.complete(const KittyMediumReadUnsupported());
      }
    }
    _queued.clear();
    _pendingUnlinks.clear();
    _completeCancelled(_pendingCancelled);
  }

  static int _minBytesForRequest(_MediaWorkerRequest req) {
    if (req.expectedWidth <= 0 || req.expectedHeight <= 0) return 0;
    final bpp = req.format == 24 ? 3 : 4;
    return req.expectedWidth * req.expectedHeight * bpp;
  }

  void _pruneSupersededQueued() {
    if (_queued.isEmpty) return;
    var writeIdx = 0;
    for (var i = 0; i < _queued.length; i++) {
      final job = _queued[i];
      if (!(job.isAllowed?.call() ?? true)) {
        final fd = job.request.preopenedFd;
        if (fd != null) closePreopenedPlatformKittyShm(fd);
        if (!job.completer.isCompleted) {
          job.completer.complete(const KittyMediumReadUnsupported());
        }
        continue;
      }
      if (job.isStillNeeded?.call() ?? true) {
        _queued[writeIdx++] = job;
        continue;
      }
      final req = job.request;
      if (req.preopenedFd != null) {
        closePreopenedPlatformKittyShm(req.preopenedFd!);
        if (!job.completer.isCompleted) {
          job.completer.complete(const KittyMediumReadCancelled());
        }
      } else if (req.unlink &&
          !req.compressed &&
          _pendingUnlinks.length < _maxPendingUnlinks) {
        _pendingUnlinks.add((
          medium: req.medium,
          encodedPathBytes: req.encodedPathBytes,
          offset: req.offset,
          size: req.size,
          minBytes: _minBytesForRequest(req),
          maxBytes: req.maxBytes,
        ));
        _pendingCancelled.add(job.completer);
      } else if (!job.completer.isCompleted) {
        job.completer.complete(const KittyMediumReadCancelled());
      }
    }
    _queued.length = writeIdx;
  }

  void _pump() {
    if (_workerBusy) return;
    final port = _workerPort;
    if (port == null) return;
    _pruneSupersededQueued();
    if (_queued.isNotEmpty) {
      // Stale frames were already pruned above; FIFO dispatch preserves
      // fairness across sibling terminals sharing the worker.
      final next = _queued.removeAt(0);
      final unlinks = _takePendingUnlinks();
      _inFlightCancelled.addAll(_pendingCancelled);
      _pendingCancelled.clear();
      _workerBusy = true;
      _pending[next.request.id] = next.completer;
      port.send((request: next.request, unlinkBatch: unlinks));
      return;
    }
    if (_pendingUnlinks.isNotEmpty) {
      final unlinks = _takePendingUnlinks();
      _inFlightCancelled.addAll(_pendingCancelled);
      _pendingCancelled.clear();
      _workerBusy = true;
      port.send((request: null, unlinkBatch: unlinks));
      return;
    }
    if (_pending.isEmpty) _resetIdleTimer();
  }

  List<_MediaWorkerUnlinkItem> _takePendingUnlinks() {
    if (_pendingUnlinks.isEmpty) return const <_MediaWorkerUnlinkItem>[];
    final copy = [..._pendingUnlinks];
    _pendingUnlinks.clear();
    return copy;
  }

  void _resetIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = Zone.root.run(
      () => Timer(_mediaWorkerIdleTimeout, _shutdownIfIdle),
    );
  }

  void _shutdownIfIdle() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_workerBusy ||
        _pending.isNotEmpty ||
        _queued.isNotEmpty ||
        _pendingUnlinks.isNotEmpty) {
      return;
    }
    if (_startingFuture != null) {
      _shutdownPending = true;
      return;
    }
    _shutdownPending = false;
    final port = _workerPort;
    _workerPort = null;
    _receivePort?.close();
    _receivePort = null;
    _exitPort?.close();
    _exitPort = null;
    port?.send(null);
  }
}

final _KittyMediaWorkerClient _mediaWorkerClient = _KittyMediaWorkerClient();

/// Shuts down the shared background Kitty media worker immediately if idle,
/// canceling its idle timer and closing its receive ports.
void shutdownKittyMediaWorker() => _mediaWorkerClient._shutdownIfIdle();

/// Atomically claims and cancels a queued async read identified by [claimKey]
/// without scheduling a deferred unlink, returning whether the job was still
/// queued along with ownership of any pre-opened `t=s` descriptor.
({bool claimed, int? preopenedFd}) claimQueuedPlatformKittyMediumRead(
  Object claimKey,
) => _mediaWorkerClient.claimQueued(claimKey);

/// Synchronously opens, checks ownership of, and unlinks a POSIX `t=s`
/// shared-memory object on Linux or macOS, returning its open descriptor.
///
/// Returns [PreopenedKittyShmSkipped] on platforms without POSIX `t=s` pre-open
/// support (such as Windows).
PreopenedKittyShmResult openAndUnlinkPlatformKittyShm(
  Uint8List encodedPathBytes, {
  required int maxBytes,
  int offset = 0,
  int? size,
  int minBytes = 0,
}) {
  if (!Platform.isLinux && !Platform.isMacOS) {
    return const PreopenedKittyShmSkipped();
  }
  if (encodedPathBytes.length > _KittyMediaWorkerClient._maxEncodedPathBytes) {
    return const PreopenedKittyShmError(KittyMediumReadInvalid());
  }
  final decoded = _decodePosixMediumPath(encodedPathBytes);
  if (decoded == null) {
    return const PreopenedKittyShmError(KittyMediumReadInvalid());
  }
  if (Platform.isMacOS) {
    return openAndUnlinkMacosPosixShm(
      decoded,
      maxBytes: maxBytes,
      offset: offset,
      size: size,
      minBytes: minBytes,
    );
  }
  final leafName = _resolveShmTarget(decoded).leafName;
  if (leafName == null) {
    return const PreopenedKittyShmError(KittyMediumReadInvalid());
  }
  return openAndUnlinkPosixKittyShm(
    leafName: leafName,
    maxBytes: maxBytes,
    offset: offset,
    size: size,
    minBytes: minBytes,
  );
}

/// Reads bytes from a pre-opened POSIX `t=s` descriptor [fd] and closes it.
KittyMediumReadResult readPreopenedPlatformKittyShm(
  int fd, {
  required int maxBytes,
  int offset = 0,
  int? size,
}) {
  if (Platform.isMacOS) {
    return readPreopenedMacosShmFd(
      fd,
      maxBytes: maxBytes,
      offset: offset,
      size: size,
    );
  }
  if (Platform.isLinux) {
    return readPreopenedPosixFd(
      fd: fd,
      maxBytes: maxBytes,
      offset: offset,
      size: size,
    );
  }
  return const KittyMediumReadUnsupported();
}

/// Closes an unused pre-opened POSIX `t=s` descriptor [fd].
void closePreopenedPlatformKittyShm(int fd) {
  if (fd < 0) return;
  if (Platform.isMacOS) {
    closeMacosShmFd(fd);
    return;
  }
  if (Platform.isLinux) {
    closePosixFd(fd);
  }
}

/// Asynchronously reads, validates, unlinks (when [unlink] is true), and
/// optionally inflates/normalizes a local Kitty medium payload on a persistent
/// background worker isolate, returning bytes via zero-copy
/// [TransferableTypedData].
///
/// [format] must be `24` (RGB24, expanded to RGBA32) or `32` (RGBA32); other
/// values fail with [KittyMediumReadInvalid]. When [isAllowed] returns `false`
/// before dispatch, the request completes with [KittyMediumReadUnsupported]
/// without unlinking. When [isStillNeeded] returns `false` before dispatch, the
/// worker skips reading and completes with [KittyMediumReadCancelled] after
/// running any eligible unlink.
Future<KittyMediumReadResult> readPlatformKittyMediumAsync(
  String medium,
  Uint8List encodedPathBytes, {
  required int maxBytes,
  int offset = 0,
  int? size,
  bool unlink = true,
  bool compressed = false,
  int format = 32,
  int expectedWidth = 0,
  int expectedHeight = 0,
  bool Function()? isStillNeeded,
  bool Function()? isAllowed,
  Object? claimKey,
  int? preopenedFd,
}) => _mediaWorkerClient.read(
  (
    id: _mediaWorkerClient._nextId++,
    medium: medium,
    encodedPathBytes: encodedPathBytes,
    maxBytes: maxBytes,
    offset: offset,
    size: size,
    unlink: unlink,
    compressed: compressed,
    format: format,
    expectedWidth: expectedWidth,
    expectedHeight: expectedHeight,
    preopenedFd: preopenedFd,
  ),
  isStillNeeded: isStillNeeded,
  isAllowed: isAllowed,
  claimKey: claimKey,
);
