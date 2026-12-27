import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:termui/termui.dart';

import 'kitty_medium_stub.dart' if (dart.library.io) 'kitty_medium_io.dart';
import 'zlib_decoder_stub.dart' if (dart.library.io) 'zlib_decoder_io.dart';

final class _PayloadTooLargeException implements Exception {
  const _PayloadTooLargeException();
}

final class _InvalidPayloadException implements Exception {
  const _InvalidPayloadException();
}

final class _MediumNotFoundException implements Exception {
  const _MediumNotFoundException();
}

final class _UnsupportedMediumException implements Exception {
  const _UnsupportedMediumException();
}

final class _CountingByteSink extends ByteConversionSinkBase {
  final int maxBytes;
  int _length = 0;

  _CountingByteSink(this.maxBytes);

  @override
  void add(List<int> chunk) {
    _length += chunk.length;
    if (_length > maxBytes) {
      throw const _PayloadTooLargeException();
    }
  }

  @override
  void close() {}
}

final class _PlacementParams {
  final int srcX;
  final int srcY;
  final int srcWidth;
  final int srcHeight;
  final int cellOffsetX;
  final int cellOffsetY;
  final int zIndex;
  final int parentImageId;
  final int parentPlacementId;
  final int relCols;
  final int relRows;

  const _PlacementParams({
    this.srcX = 0,
    this.srcY = 0,
    this.srcWidth = 0,
    this.srcHeight = 0,
    this.cellOffsetX = 0,
    this.cellOffsetY = 0,
    this.zIndex = 0,
    this.parentImageId = 0,
    this.parentPlacementId = 0,
    this.relCols = 0,
    this.relRows = 0,
  });
}

final class _FrameUploadParams {
  final int targetFrame;
  final int baseFrame;
  final int dstX;
  final int dstY;
  final bool replace;
  final int bgColor;
  final int? gapMs;

  const _FrameUploadParams({
    required this.targetFrame,
    required this.baseFrame,
    required this.dstX,
    required this.dstY,
    required this.replace,
    required this.bgColor,
    required this.gapMs,
  });
}

final class _ChunkedBase64Decoder {
  static final RegExp _whitespaceRegex = RegExp(r'\s+');

  final BytesBuilder _bytes = BytesBuilder(copy: false);
  String _carry = '';
  bool _sawPadding = false;
  bool _invalid = false;

  static bool _hasWhitespaceOrNonAscii(String s) {
    final len = s.length;
    for (var i = 0; i < len; i++) {
      final c = s.codeUnitAt(i);
      if (c <= 0x20 || c >= 0x7F) return true;
    }
    return false;
  }

  static String _stripWhitespaceFast(String s) =>
      _hasWhitespaceOrNonAscii(s) ? s.replaceAll(_whitespaceRegex, '') : s;

  void addChunk(String raw) {
    if (_invalid || raw.isEmpty) return;
    final cleaned = _stripWhitespaceFast(raw);
    if (cleaned.isEmpty) return;
    if (_sawPadding) {
      _invalid = true;
      return;
    }
    final input = _carry.isEmpty ? cleaned : '$_carry$cleaned';
    final fullLen = input.length & ~3;
    if (fullLen > 0) {
      final block = fullLen == input.length
          ? input
          : input.substring(0, fullLen);
      try {
        _bytes.add(base64.decode(block));
      } on FormatException {
        _invalid = true;
        return;
      }
      if (block.codeUnitAt(fullLen - 1) == 0x3D ||
          (fullLen >= 3 && block.codeUnitAt(fullLen - 3) == 0x25)) {
        _sawPadding = true;
      }
    }
    _carry = fullLen == input.length ? '' : input.substring(fullLen);
    if (_sawPadding && _carry.isNotEmpty) {
      _invalid = true;
    }
  }

  Uint8List finish() {
    if (_invalid) throw const _InvalidPayloadException();
    if (_carry.isNotEmpty) {
      if (_carry.length == 1) throw const _InvalidPayloadException();
      try {
        _bytes.add(base64.decode(base64.normalize(_carry)));
      } on FormatException {
        throw const _InvalidPayloadException();
      }
      _carry = '';
    }
    return _bytes.takeBytes();
  }

  void clear() {
    _bytes.clear();
    _carry = '';
    _sawPadding = false;
    _invalid = false;
  }
}

final class _PendingUpload {
  final int imageId;
  final int explicitNumber;
  final String action;
  final String medium;
  final int format;
  final int width;
  final int height;
  final int? cols;
  final int? rows;
  final int dataOffset;
  final int? dataSize;
  final bool compressed;
  final int quiet;
  final bool advanceCursor;
  final bool virtual;
  final int placementId;
  final bool hasAddressableId;
  final String? replyPrefix;
  final String? validationError;
  final _PlacementParams? placementParams;
  final _FrameUploadParams? frameParams;
  final _ChunkedBase64Decoder base64Decoder = _ChunkedBase64Decoder();
  int byteCount = 0;
  bool overflowed = false;

  _PendingUpload({
    required this.imageId,
    required this.explicitNumber,
    required this.action,
    required this.medium,
    required this.format,
    required this.width,
    required this.height,
    required this.cols,
    required this.rows,
    required this.dataOffset,
    required this.dataSize,
    required this.compressed,
    required this.quiet,
    required this.advanceCursor,
    required this.virtual,
    required this.placementId,
    required this.hasAddressableId,
    required this.replyPrefix,
    required this.validationError,
    this.placementParams,
    this.frameParams,
  });
}

/// Completes a FIFO terminal reply slot reserved when an asynchronous Kitty
/// Graphics operation begins.
typedef KittyAsyncReplyCompleter = void Function(List<String> replies);

final class _AsyncUploadEntry {
  final _PendingUpload pending;
  final Uint8List encodedPathBytes;
  final KittyImageData placeholder;
  final KittyPlacement? optimisticPlacement;
  final int token;
  final Object claimKey;
  KittyImageData? previousImage;
  int previousImageToken;
  final KittyPlacement? previousPlacement;
  int? previousMappedId;
  final int quiet;
  final KittyAsyncReplyCompleter completeReply;
  final List<void Function(bool rootSucceeded)> continuations = [];
  final List<KittyAsyncReplyCompleter> childSlots = [];
  bool deletedAfterStart = false;
  bool _aborted = false;

  bool get isAborted => _aborted;

  _AsyncUploadEntry({
    required this.pending,
    required this.encodedPathBytes,
    required this.placeholder,
    required this.optimisticPlacement,
    required this.token,
    required this.claimKey,
    required this.previousImage,
    required this.previousImageToken,
    required this.previousPlacement,
    required this.previousMappedId,
    required this.quiet,
    required this.completeReply,
  });

  void runContinuations(bool rootSucceeded) {
    if (_aborted || continuations.isEmpty) return;
    final copy = [...continuations];
    continuations.clear();
    try {
      for (final fn in copy) {
        if (_aborted) return;
        fn(rootSucceeded);
      }
    } finally {
      for (final slot in childSlots) {
        slot(const []);
      }
      childSlots.clear();
    }
  }

  void abortAllSlots() {
    _aborted = true;
    continuations.clear();
    completeReply(const []);
    for (final slot in childSlots) {
      slot(const []);
    }
    childSlots.clear();
  }
}

/// Handles Kitty Graphics `APC` commands (`ESC _ G ... ST`) for [VirtualTerminal].
final class KittyApcHandler {
  static const int _maxConcurrentUploads = 16;
  static const int _maxBase64PerUpload =
      ((KittyImageData.maxRgbaBytes + 2) ~/ 3) * 4;
  static const int _maxTotalPendingBase64 = _maxBase64PerUpload * 2;
  static const int _maxInflatedBytes = KittyImageData.maxRgbaBytes;
  static const int _maxDimension = KittyImageData.maxDimension;
  static const int _maxTotalPixels = KittyImageData.maxTotalPixels;
  static const int _maxRelativeChainDepth = 64;
  static const int _minInt32 = -0x80000000;
  static const int _maxInt32 = 0x7FFFFFFF;
  static const List<int> _pngSignature = [
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ];

  final KittyImageRegistry _primaryRegistry;
  KittyImageRegistry? _scratchRegistry;

  /// Scoped [KittyImageRegistry] owned by the enclosing [VirtualTerminal].
  KittyImageRegistry get registry => _scratchRegistry ?? _primaryRegistry;

  /// Callback invoked to send terminal escape sequence replies to the client.
  final void Function(String reply)? onReply;

  /// Callback invoked when a direct graphic placement writes cells at the cursor.
  final void Function(
    int cols,
    int rows,
    int imageId,
    bool advanceCursor,
    int placementId,
  )
  onPlaceVirtual;

  /// Callback invoked when `a=d` deletes visible placements on the active screen.
  /// When `imageId` is `null`, all Kitty placeholder cells are cleared;
  /// otherwise only placements matching `imageId` (and optional `placementId`)
  /// are cleared.
  final void Function(int? imageId, {int? placementId, bool directOnly})?
  onClearPlacements;

  /// Callback returning the live terminal cell dimensions in pixels `(width, height)`.
  final (int width, int height) Function() cellPixelSize;

  /// Optional callback returning the live terminal cursor coordinates `(col, row)`.
  final (int col, int row) Function()? cursorPosition;

  /// Optional callback returning the live terminal viewport size `(cols, rows)`.
  final (int cols, int rows) Function()? viewportSize;

  /// Optional callback returning whether the alternate screen buffer is active.
  final bool Function()? isAltScreen;

  /// Optional callback resolving pending right-margin wrap before reading
  /// [cursorPosition] for a direct placement that advances the cursor.
  final void Function()? resolvePendingWrap;

  /// Optional callback invoked when a layered (`z != 0`) or relative (`P > 0`)
  /// direct placement advances the cursor (`C=0`).
  final void Function(int cols, int rows)? onAdvanceCursor;

  /// Optional callback invoked when `a=d` deletes placeholder cells matching
  /// cursor/column/row/z-index filters.
  final void Function({int? col, int? row, int? zIndex})? onClearPlacementsAt;

  /// Optional callback invoked when [registry] evicts one or more images with
  /// direct placements to satisfy its byte quota, clearing matching direct
  /// `U+10EEEE` cells in a single batch.
  final void Function(Set<int> imageIds)? onClearDirectPlacementsForImages;

  /// Whether local filesystem (`t=t`) transmission media is enabled.
  /// Defaults to `false`.
  bool allowLocalMedia;

  /// Whether POSIX shared-memory (`t=s`) transmission media is enabled.
  /// Defaults to [allowLocalMedia].
  bool allowLocalShm;

  /// Whether local regular-file (`t=f`, non-unlinking) transmission media is enabled.
  /// Defaults to `false`.
  bool allowLocalFiles;

  /// Whether local file/shm (`t=t`/`t=s`/`t=f`) raw RGB/RGBA uploads should
  /// read and unlink files on a background worker isolate instead of blocking
  /// the UI isolate. Defaults to `false`.
  bool asyncLocalMedia;

  /// Optional callback invoked when an asynchronous local media read completes
  /// and updates [registry].
  final void Function()? onAsyncImageReady;

  /// Optional factory that reserves a FIFO terminal reply slot when an
  /// asynchronous local Kitty operation starts so subsequent terminal replies
  /// (`CSI 6 n`, `CSI c`, `APC G`, etc.) stay ordered behind it.
  final KittyAsyncReplyCompleter? Function()? reserveAsyncReplySlot;

  final Map<int, _PendingUpload> _pendingUploads = {};
  final Map<int, int> _imageNumberToId = {};
  final Set<int> _anonymousImageIds = {};
  final Map<int, _AsyncUploadEntry> _pendingAsyncUploads = {};
  final Set<_AsyncUploadEntry> _inFlightAsyncEntries = Set.identity();
  void Function(String reply)? _activeReplySink;
  int _resetEpoch = 0;
  int _nextAsyncUploadToken = 1;
  int _totalPendingBase64 = 0;
  int? _lastActiveUploadId;
  int _nextAutoId = 0x80000001;
  int _frameVersionCounter = 1;

  /// Creates a [KittyApcHandler] bound to a scoped [registry].
  KittyApcHandler({
    required KittyImageRegistry registry,
    required this.onReply,
    required this.onPlaceVirtual,
    required this.cellPixelSize,
    this.onClearPlacements,
    this.cursorPosition,
    this.viewportSize,
    this.isAltScreen,
    this.resolvePendingWrap,
    this.onAdvanceCursor,
    this.onClearPlacementsAt,
    this.onClearDirectPlacementsForImages,
    this.allowLocalMedia = false,
    bool? allowLocalShm,
    this.allowLocalFiles = false,
    this.asyncLocalMedia = false,
    this.onAsyncImageReady,
    this.reserveAsyncReplySlot,
  }) : _primaryRegistry = registry,
       allowLocalShm = allowLocalShm ?? allowLocalMedia;

  /// Clears all pending chunked uploads, placements, and wipes [registry].
  void reset() {
    _pendingUploads.clear();
    _imageNumberToId.clear();
    _anonymousImageIds.clear();
    for (final entry in _inFlightAsyncEntries) {
      entry.abortAllSlots();
    }
    _inFlightAsyncEntries.clear();
    _pendingAsyncUploads.clear();
    _scratchRegistry = null;
    _resetEpoch++;
    _totalPendingBase64 = 0;
    _lastActiveUploadId = null;
    _primaryRegistry.clearImages();
  }

  void _clearInFlightPreviousMappedIds(Set<int> evictedIds) {
    if (evictedIds.isEmpty) return;
    for (final entry in _inFlightAsyncEntries) {
      if (entry.previousMappedId case final prev?
          when evictedIds.contains(prev)) {
        entry.previousMappedId = null;
      }
    }
  }

  /// Prunes handler metadata and clears stale direct placement cells when
  /// [registry] evicts images to satisfy its byte quota.
  void handleRegistryImagesEvicted(List<KittyImageEviction> evictions) {
    if (evictions.isEmpty) return;
    final evictedIds = {
      for (final (:imageId, hadDirectPlacement: _) in evictions)
        imageId & 0xFFFFFFFF,
    };
    if (_imageNumberToId.isNotEmpty) {
      _imageNumberToId.removeWhere((_, mapped) => evictedIds.contains(mapped));
    }
    _clearInFlightPreviousMappedIds(evictedIds);
    if (_anonymousImageIds.isNotEmpty) {
      _anonymousImageIds.removeAll(evictedIds);
    }
    // Always clear direct cells for all evicted IDs because earlier deletes
    // (such as a=d,d=a or alt-screen a=d,d=i) can remove placement records
    // while leaving orphaned U+10EEEE cells in primary or scrollback buffers.
    onClearDirectPlacementsForImages?.call(evictedIds);
  }

  /// Handles an APC payload starting with `G` or `_G`.
  void handleApc(String payload) {
    if (!payload.startsWith('G') && !payload.startsWith('_G')) return;
    final clean = payload.startsWith('_G') ? payload.substring(1) : payload;
    final semiIdx = clean.indexOf(';');
    final controlPart = semiIdx >= 0
        ? clean.substring(1, semiIdx)
        : clean.substring(1);
    final dataPart = semiIdx >= 0 ? clean.substring(semiIdx + 1) : '';

    final control = _parseControlPart(controlPart);
    final explicitId = _parsePositiveId(control['i']);
    final explicitNumber = _parsePositiveId(control['I']);
    final candidate = !control.containsKey('a')
        ? _resolveActiveContinuation(control)
        : null;
    final pendingContinuation =
        candidate != null &&
            _canContinueWithoutAction(
              candidate,
              control,
              explicitId,
              explicitNumber,
            )
        ? candidate
        : null;
    final action = pendingContinuation?.action ?? (control['a'] ?? 't');
    final quiet = int.tryParse(control['q'] ?? '0') ?? 0;

    switch (action) {
      case 'q':
        _handleQuery(control, dataPart, quiet, pendingContinuation);
      case 't' || 'T':
        _handleTransmit(action, control, dataPart, quiet);
      case 'p':
        _handlePlace(control, quiet);
      case 'd':
        _handleDelete(control);
      case 'f':
        _handleAnimationFrame(control, dataPart, quiet);
      case 'a':
        _handleAnimationControl(control, quiet);
      case 'c':
        _handleAnimationCompose(control, quiet);
      default:
        final prefix = _resolveReplyPrefix(
          explicitId,
          _parsePositiveId(control['I']),
          placementId: _parsePositiveId(control['p']),
          isQuery: true,
        );
        _replyError(prefix, quiet, 'EINVAL:unsupported action');
    }
  }

  _PendingUpload? _resolveActiveContinuation(Map<String, String> control) {
    final explicitId = _parsePositiveId(control['i']);
    if (explicitId > 0) return _pendingUploads[explicitId];
    final lastId = _lastActiveUploadId;
    return lastId != null ? _pendingUploads[lastId] : null;
  }

  static Map<String, String> _parseControlPart(String control) {
    final map = <String, String>{};
    if (control.isEmpty) return map;
    for (final pair in control.split(',')) {
      final eq = pair.indexOf('=');
      if (eq > 0) {
        map[pair.substring(0, eq).trim()] = pair.substring(eq + 1).trim();
      }
    }
    return map;
  }

  static int? _parseOptionalPositiveInt(String? raw) {
    final parsed = int.tryParse(raw ?? '');
    return (parsed != null && parsed > 0) ? parsed : null;
  }

  static int _parsePositiveId(String? raw) {
    final parsed = int.tryParse(raw ?? '');
    if (parsed == null || parsed <= 0 || parsed > 0xFFFFFFFF) return 0;
    return parsed;
  }

  static bool _isOutOfRangeUint32(String? raw) {
    if (raw == null) return false;
    final parsed = int.tryParse(raw);
    return parsed == null || parsed < 0 || parsed > 0xFFFFFFFF;
  }

  static int _parseSignedInt32(String? raw) {
    if (raw == null) return 0;
    final parsed = int.tryParse(raw);
    if (parsed == null) return 0;
    return parsed.clamp(_minInt32, _maxInt32);
  }

  static int _parseNonNegativeInt(String? raw) {
    if (raw == null) return 0;
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < 0) return 0;
    return parsed;
  }

  static int _parseUint32(String? raw) {
    if (raw == null) return 0;
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < 0) return 0;
    return parsed > 0xFFFFFFFF ? 0xFFFFFFFF : parsed;
  }

  static int _parseOneBasedCoord(String? raw) {
    final parsed = int.tryParse(raw ?? '1') ?? 1;
    return math.max(1, parsed) - 1;
  }

  static _PlacementParams _parsePlacementParams(Map<String, String> control) =>
      _PlacementParams(
        srcX: _parseNonNegativeInt(control['x']),
        srcY: _parseNonNegativeInt(control['y']),
        srcWidth: _parseNonNegativeInt(control['w']),
        srcHeight: _parseNonNegativeInt(control['h']),
        cellOffsetX: _parseNonNegativeInt(control['X']),
        cellOffsetY: _parseNonNegativeInt(control['Y']),
        zIndex: _parseSignedInt32(control['z']),
        parentImageId: _parsePositiveId(control['P']),
        parentPlacementId: _parsePositiveId(control['Q']),
        relCols: _parseSignedInt32(control['H']),
        relRows: _parseSignedInt32(control['V']),
      );

  static _FrameUploadParams _parseFrameUploadParams(
    Map<String, String> control,
  ) => _FrameUploadParams(
    targetFrame: _parsePositiveId(control['r']),
    baseFrame: _parsePositiveId(control['c']),
    dstX: _parseNonNegativeInt(control['x']),
    dstY: _parseNonNegativeInt(control['y']),
    replace: (int.tryParse(control['X'] ?? '0') ?? 0) == 1,
    bgColor: _parseUint32(control['Y']),
    gapMs: control.containsKey('z') ? _parseSignedInt32(control['z']) : null,
  );

  static String? _resolveReplyPrefix(
    int imageId,
    int explicitNumber, {
    int placementId = 0,
    bool isQuery = false,
  }) {
    final String? base;
    if (explicitNumber > 0) {
      base = isQuery
          ? 'I=$explicitNumber'
          : (imageId > 0
                ? 'i=$imageId,I=$explicitNumber'
                : 'I=$explicitNumber');
    } else if (imageId > 0) {
      base = 'i=$imageId';
    } else {
      return null;
    }
    return placementId > 0 ? '$base,p=$placementId' : base;
  }

  int _nextHighBitId() {
    final id = _nextAutoId & 0xFFFFFFFF;
    _nextAutoId = ((_nextAutoId + 1) & 0x7FFFFFFF) | 0x80000000;
    return id;
  }

  int _allocateAutoId() {
    // Bit 31 is always set (0x80000000..0xFFFFFFFF), so IDs are never 0.
    // Probe past every occupied active/pending ID instead of stopping at 64.
    const maxProbes = 0x80000000;
    for (var i = 0; i < maxProbes; i++) {
      final id = _nextHighBitId();
      if (registry.activeImageData(id) == null &&
          !_pendingUploads.containsKey(id) &&
          !_pendingAsyncUploads.containsKey(id)) {
        return id;
      }
    }
    return _nextHighBitId();
  }

  void _emitApcReply(String reply) {
    final sink = _activeReplySink ?? onReply;
    sink?.call(reply);
  }

  KittyAsyncReplyCompleter _reserveReplySlot() {
    final reserved = reserveAsyncReplySlot?.call();
    var completed = false;
    return (replies) {
      if (completed) return;
      completed = true;
      final savedScratch = _scratchRegistry;
      _scratchRegistry = null;
      try {
        if (reserved != null) {
          reserved(replies);
          return;
        }
        for (final reply in replies) {
          onReply?.call(reply);
        }
      } finally {
        _scratchRegistry = savedScratch;
      }
    };
  }

  void _runWithReplySlot(
    KittyAsyncReplyCompleter slot,
    void Function() action,
  ) {
    final collected = <String>[];
    final prevSink = _activeReplySink;
    _activeReplySink = collected.add;
    try {
      action();
    } finally {
      _activeReplySink = prevSink;
      slot(collected);
    }
  }

  static List<String> _formatOkReplies(String? replyPrefix, int quiet) =>
      (quiet == 0 && replyPrefix != null)
      ? ['\x1b_G$replyPrefix;OK\x1b\\']
      : const [];

  static List<String> _formatErrorReplies(
    String? replyPrefix,
    int quiet,
    String errorMessage,
  ) => (quiet < 2 && replyPrefix != null)
      ? ['\x1b_G$replyPrefix;$errorMessage\x1b\\']
      : const [];

  void _replyOk(String? replyPrefix, int quiet) {
    if (quiet == 0 && replyPrefix != null) {
      _emitApcReply('\x1b_G$replyPrefix;OK\x1b\\');
    }
  }

  void _replyError(String? replyPrefix, int quiet, String errorMessage) {
    if (quiet < 2 && replyPrefix != null) {
      _emitApcReply('\x1b_G$replyPrefix;$errorMessage\x1b\\');
    }
  }

  static String _parseMedium(Map<String, String> control) =>
      control['t'] ?? 'd';

  static bool _isMoreDirectChunk(
    Map<String, String> control, {
    String? medium,
  }) =>
      (medium ?? _parseMedium(control)) == 'd' &&
      (int.tryParse(control['m'] ?? '0') ?? 0) == 1;

  bool _isSupportedMedium(Map<String, String> control) =>
      _isMediumAllowed(_parseMedium(control));

  bool _isMediumAllowed(String medium) => switch (medium) {
    'd' => true,
    't' => allowLocalMedia && platformSupportsKittyMedium('t'),
    's' => allowLocalShm && platformSupportsKittyMedium('s'),
    'f' => allowLocalFiles && platformSupportsKittyMedium('f'),
    _ => false,
  };

  /// Returns whether [format] is a supported Kitty Graphics `f=` transmission code:
  /// [KittyImageData.formatRgb24] (`24`), [KittyImageData.formatRgba32] (`32`),
  /// or [KittyImageData.formatPng] (`100`).
  static bool _isSupportedFormat(int format) => switch (format) {
    KittyImageData.formatRgb24 ||
    KittyImageData.formatRgba32 ||
    KittyImageData.formatPng => true,
    _ => false,
  };

  static bool _isSupportedCompression(String? compression) =>
      compression == null ||
      (compression == 'z' && platformZlibDecoder != null);

  static int _parseFormat(Map<String, String> control) {
    final raw = control['f'];
    if (raw == null) return KittyImageData.formatRgba32;
    return int.tryParse(raw) ?? -1;
  }

  String? _resolveValidationError(
    Map<String, String> control,
    int format, {
    String action = 't',
  }) {
    if (_isOutOfRangeUint32(control['i']) ||
        _isOutOfRangeUint32(control['I'])) {
      return 'EINVAL:invalid id';
    }
    if (_parsePositiveId(control['i']) > 0 &&
        _parsePositiveId(control['I']) > 0) {
      return 'EINVAL:cannot specify both i and I';
    }
    if (!_isSupportedMedium(control)) {
      return 'EINVAL:unsupported transmission medium';
    }
    if (!_isSupportedFormat(format)) {
      return 'EINVAL:unsupported format';
    }
    if (!_isSupportedCompression(control['o'])) {
      return 'EINVAL:unsupported compression';
    }
    if (action == 'T' &&
        (_isOutOfRangeUint32(control['P']) ||
            _isOutOfRangeUint32(control['Q']))) {
      return 'EINVAL:invalid parent id';
    }
    if (action == 'f') {
      return _resolveFrameValidationError(control);
    }
    return null;
  }

  static String? _resolveFrameValidationError(Map<String, String> control) {
    final compRaw = control['X'];
    if (compRaw != null && compRaw != '0' && compRaw != '1') {
      return 'EINVAL:invalid composition mode';
    }
    if (_isNegativeInt(control['x']) || _isNegativeInt(control['y'])) {
      return 'EINVAL:invalid frame geometry';
    }
    if (_isOutOfRangeUint32(control['r']) ||
        _isOutOfRangeUint32(control['c'])) {
      return 'EINVAL:invalid frame number';
    }
    return null;
  }

  static bool _isNegativeInt(String? raw) {
    if (raw == null) return false;
    final parsed = int.tryParse(raw);
    return parsed == null || parsed < 0;
  }

  static bool _hasNewUploadMetadata(Map<String, String> control) =>
      control.containsKey('s') ||
      control.containsKey('v') ||
      control.containsKey('f') ||
      control.containsKey('t') ||
      control.containsKey('o') ||
      control.containsKey('O') ||
      control.containsKey('S') ||
      control.containsKey('c') ||
      control.containsKey('r') ||
      control.containsKey('U') ||
      control.containsKey('p') ||
      control.containsKey('x') ||
      control.containsKey('y') ||
      control.containsKey('w') ||
      control.containsKey('h') ||
      control.containsKey('X') ||
      control.containsKey('Y') ||
      control.containsKey('z') ||
      control.containsKey('P') ||
      control.containsKey('Q') ||
      control.containsKey('H') ||
      control.containsKey('V');

  static int? _parseDataSize(String? raw) {
    if (raw == null) return null;
    final parsed = int.tryParse(raw);
    if (parsed == null) return -1;
    // Per Kitty spec, S=0 means read the entire payload (same as omitted).
    return parsed == 0 ? null : parsed;
  }

  static int _parseDataOffset(String? raw) {
    if (raw == null) return 0;
    return int.tryParse(raw) ?? -1;
  }

  static Uint8List _decodeBase64Payload(String raw) {
    final cleaned = _ChunkedBase64Decoder._stripWhitespaceFast(raw);
    if (cleaned.isEmpty) return Uint8List(0);
    if (cleaned.length % 4 == 1) throw const _InvalidPayloadException();
    return base64.decode(base64.normalize(cleaned));
  }

  static Uint8List _inflateZlibBytes(Uint8List compressed) {
    final decoder = platformZlibDecoder;
    if (decoder == null) throw const _InvalidPayloadException();
    try {
      final bytes = inflateKittyZlibBounded(
        compressed,
        maxBytes: _maxInflatedBytes,
        decoder: decoder,
      );
      if (bytes == null) throw const _InvalidPayloadException();
      return bytes;
    } on KittyPayloadTooLargeException {
      throw const _PayloadTooLargeException();
    }
  }

  static void _validateZlibBytes(Uint8List compressed) {
    final decoder = platformZlibDecoder;
    if (decoder == null) throw const _InvalidPayloadException();
    final outSink = _CountingByteSink(_maxInflatedBytes);
    decoder.startChunkedConversion(outSink)
      ..add(compressed)
      ..close();
  }

  void _handleQuery(
    Map<String, String> control,
    String dataPart,
    int quiet,
    _PendingUpload? pendingContinuation,
  ) {
    final isMore = _isMoreDirectChunk(control);
    final explicitId = _parsePositiveId(control['i']);
    final explicitNumber = _parsePositiveId(control['I']);
    final existing = pendingContinuation ?? _resolveActiveContinuation(control);
    final canContinue = _canContinueExisting(
      existing,
      'q',
      control,
      explicitId,
    );

    if (!isMore && !canContinue) {
      final replyPrefix = _resolveReplyPrefix(
        explicitId,
        explicitNumber,
        placementId: _parsePositiveId(control['p']),
        isQuery: true,
      );
      final format = _parseFormat(control);
      final validationError = _resolveValidationError(control, format);
      if (validationError != null) {
        _replyError(replyPrefix, quiet, validationError);
        return;
      }
      final dataSize = _parseDataSize(control['S']);
      final dataOffset = _parseDataOffset(control['O']);
      _verifyQueryBytes(
        replyPrefix,
        quiet,
        () => _decodeBase64Payload(dataPart),
        medium: _parseMedium(control),
        compressed: control['o'] == 'z',
        dataOffset: dataOffset,
        dataSize: dataSize,
      );
      return;
    }

    final pending = _obtainPendingUpload('q', control, quiet);
    final chunk = _bufferUploadChunk(pending, control, dataPart, quiet);
    if (chunk.isMore) return;

    _finalizeQuery(pending, chunk.effectiveQuiet);
  }

  void _finalizeQuery(_PendingUpload pending, int quiet) {
    if (pending.validationError != null) {
      _replyError(pending.replyPrefix, quiet, pending.validationError!);
      return;
    }
    if (pending.overflowed) {
      _replyError(pending.replyPrefix, quiet, 'EFBIG:payload too large');
      return;
    }
    _verifyQueryBytes(
      pending.replyPrefix,
      quiet,
      pending.base64Decoder.finish,
      medium: pending.medium,
      compressed: pending.compressed,
      dataOffset: pending.dataOffset,
      dataSize: pending.dataSize,
    );
  }

  Uint8List _readMediumBytes(
    String medium,
    Uint8List decoded, {
    required int dataOffset,
    required int? dataSize,
    required bool unlink,
    bool Function(Uint8List bytes)? shouldUnlink,
  }) {
    if (medium == 'd') return decoded;
    if (!_isMediumAllowed(medium)) {
      throw const _UnsupportedMediumException();
    }
    return switch (readPlatformKittyMedium(
      medium,
      decoded,
      maxBytes: _maxInflatedBytes,
      offset: dataOffset,
      size: dataSize,
      unlink: unlink,
      shouldUnlink: shouldUnlink,
    )) {
      KittyMediumReadOk(:final bytes) => bytes,
      KittyMediumReadNotFound() => throw const _MediumNotFoundException(),
      KittyMediumReadTooLarge() => throw const _PayloadTooLargeException(),
      KittyMediumReadInvalid() => throw const _InvalidPayloadException(),
      KittyMediumReadUnsupported() => throw const _UnsupportedMediumException(),
      KittyMediumReadCancelled() => throw const _InvalidPayloadException(),
    };
  }

  static String _payloadErrorMessage(Object error) => switch (error) {
    _MediumNotFoundException() => 'ENOENT:file not found',
    _UnsupportedMediumException() => 'EINVAL:unsupported transmission medium',
    _PayloadTooLargeException() => 'EFBIG:payload too large',
    _ => 'EINVAL:invalid payload',
  };

  void _replyPayloadError(String? replyPrefix, int quiet, Object error) {
    _replyError(replyPrefix, quiet, _payloadErrorMessage(error));
  }

  void _verifyQueryBytes(
    String? replyPrefix,
    int quiet,
    Uint8List Function() decode, {
    required String medium,
    required bool compressed,
    required int dataOffset,
    required int? dataSize,
  }) {
    try {
      final decoded = decode();
      final payloadBytes = _readMediumBytes(
        medium,
        decoded,
        dataOffset: dataOffset,
        dataSize: dataSize,
        unlink: false,
      );
      if (compressed && payloadBytes.isNotEmpty) {
        _validateZlibBytes(payloadBytes);
      }
      _replyOk(replyPrefix, quiet);
    } on Exception catch (e) {
      _replyPayloadError(replyPrefix, quiet, e);
    }
  }

  bool _hasRemainingPlacements(int imageId) {
    final masked = imageId & 0xFFFFFFFF;
    for (final p in registry.allPlacements) {
      if ((p.imageId & 0xFFFFFFFF) == masked) return true;
    }
    return false;
  }

  bool _hasOtherPlacement(int imageId, int placementId, bool isVirtual) {
    final maskedImg = imageId & 0xFFFFFFFF;
    final maskedPlc = placementId & 0xFFFFFFFF;
    for (final p in registry.allPlacements) {
      if ((p.imageId & 0xFFFFFFFF) != maskedImg) continue;
      if ((p.placementId & 0xFFFFFFFF) != maskedPlc ||
          p.isVirtual != isVirtual) {
        return true;
      }
    }
    return false;
  }

  Set<int> _cascadeRemoveRelativePlacements(Set<(int, int)> initialRemoved) {
    final affectedImages = <int>{for (final key in initialRemoved) key.$1};
    var frontier = initialRemoved;
    while (frontier.isNotEmpty) {
      final children = <KittyPlacement>[
        for (final p in registry.allPlacements)
          if (p.isRelative &&
              frontier.contains((
                p.parentImageId & 0xFFFFFFFF,
                p.parentPlacementId & 0xFFFFFFFF,
              )))
            p,
      ];
      if (children.isEmpty) break;
      final nextFrontier = <(int, int)>{};
      for (final child in children) {
        registry.removePlacement(child.imageId, child.placementId);
        final key = (
          child.imageId & 0xFFFFFFFF,
          child.placementId & 0xFFFFFFFF,
        );
        nextFrontier.add(key);
        affectedImages.add(key.$1);
      }
      frontier = nextFrontier;
    }
    return affectedImages;
  }

  void _markAsyncUploadDeleted(int imageId) {
    final entry = _pendingAsyncUploads.remove(imageId);
    entry?.deletedAfterStart = true;
  }

  void _evictImagesWithoutPlacements(Iterable<int> imageIds) {
    Set<int>? evictedIds;
    for (final id in imageIds) {
      if (_hasRemainingPlacements(id)) continue;
      registry.unregisterImage(id);
      _removePendingUpload(id);
      _markAsyncUploadDeleted(id);
      _imageNumberToId.removeWhere((_, mapped) => mapped == id);
      _anonymousImageIds.remove(id & 0xFFFFFFFF);
      (evictedIds ??= {}).add(id);
    }
    if (evictedIds != null) {
      _clearInFlightPreviousMappedIds(evictedIds);
    }
  }

  void _deleteImagePlacements(
    int imageId, {
    required int placementId,
    required bool freeData,
  }) {
    final maskedImg = imageId & 0xFFFFFFFF;
    final maskedPlc = placementId & 0xFFFFFFFF;
    var clearedDirect = false;
    final removedKeys = <(int, int)>{};
    for (final p in registry.allPlacements) {
      if ((p.imageId & 0xFFFFFFFF) != maskedImg) continue;
      if (placementId > 0 && (p.placementId & 0xFFFFFFFF) != maskedPlc) {
        continue;
      }
      removedKeys.add((p.imageId & 0xFFFFFFFF, p.placementId & 0xFFFFFFFF));
      if (!p.isVirtual) clearedDirect = true;
    }
    registry.removePlacement(imageId, placementId > 0 ? placementId : null);
    final affected = _cascadeRemoveRelativePlacements(removedKeys)
      ..add(maskedImg);
    final clearLegacyUntracked =
        placementId == 0 &&
        removedKeys.isEmpty &&
        !_hasRemainingPlacements(imageId);
    if (clearedDirect || clearLegacyUntracked) {
      onClearPlacements?.call(
        imageId,
        placementId: placementId > 0 ? placementId : null,
      );
    }
    if (freeData) {
      _evictImagesWithoutPlacements(affected);
    }
  }

  void _evictUnreferencedImages({required bool hasVirtual}) {
    if (!hasVirtual && !registry.hasPlacements) {
      registry.clearImages();
      for (final entry in _pendingAsyncUploads.values) {
        entry.deletedAfterStart = true;
      }
      for (final entry in _inFlightAsyncEntries) {
        entry.previousMappedId = null;
      }
      _pendingAsyncUploads.clear();
      _imageNumberToId.clear();
      _anonymousImageIds.clear();
      return;
    }
    final toEvict = {
      for (final id in registry.registeredImageIds)
        if (!_hasRemainingPlacements(id)) id,
    };
    for (final id in toEvict) {
      registry.unregisterImage(id);
      _markAsyncUploadDeleted(id);
      _imageNumberToId.removeWhere((_, mapped) => mapped == id);
      _anonymousImageIds.remove(id & 0xFFFFFFFF);
    }
    _clearInFlightPreviousMappedIds(toEvict);
  }

  void _deleteAllDirectPlacements({required bool freeData}) {
    final activeAlt = isAltScreen?.call() ?? false;
    var hasVirtual = false;
    final removedKeys = <(int, int)>{};
    for (final p in registry.allPlacements) {
      if (p.isVirtual) {
        hasVirtual = true;
      } else if (p.isAltScreen == activeAlt) {
        removedKeys.add((p.imageId & 0xFFFFFFFF, p.placementId & 0xFFFFFFFF));
      }
    }
    registry.removePlacementsWhere(
      (p) => !p.isVirtual && p.isAltScreen == activeAlt,
    );
    _cascadeRemoveRelativePlacements(removedKeys);
    onClearPlacements?.call(null, directOnly: true);
    if (freeData) {
      _evictUnreferencedImages(hasVirtual: hasVirtual);
    }
  }

  void _deleteImageRange(int minId, int maxId, {required bool freeData}) {
    if (minId <= 0 || maxId < minId) return;
    final targets = [
      for (final id in registry.registeredImageIds)
        if (id >= minId && id <= maxId) id,
    ];
    for (final id in targets) {
      _deleteImagePlacements(id, placementId: 0, freeData: freeData);
    }
  }

  (int col, int row)? _resolvePlacementOrigin(KittyPlacement placement) {
    var col = placement.isRelative ? placement.relCols : placement.gridCol;
    var row = placement.isRelative ? placement.relRows : placement.gridRow;
    var current = placement;
    for (
      var depth = 0;
      depth < _maxRelativeChainDepth && current.isRelative;
      depth++
    ) {
      final parent = registry.lookupPlacement(
        current.parentImageId,
        current.parentPlacementId,
      );
      if (parent == null) return null;
      col += parent.isRelative ? parent.relCols : parent.gridCol;
      row += parent.isRelative ? parent.relRows : parent.gridRow;
      current = parent;
    }
    return current.isRelative ? null : (col, row);
  }

  bool _placementContainsPoint(KittyPlacement placement, int col, int row) {
    final origin = _resolvePlacementOrigin(placement);
    if (origin == null) return false;
    return col >= origin.$1 &&
        col < origin.$1 + placement.cols &&
        row >= origin.$2 &&
        row < origin.$2 + placement.rows;
  }

  bool _placementContainsCol(KittyPlacement placement, int col) {
    final origin = _resolvePlacementOrigin(placement);
    if (origin == null) return false;
    return col >= origin.$1 && col < origin.$1 + placement.cols;
  }

  bool _placementContainsRow(KittyPlacement placement, int row) {
    final origin = _resolvePlacementOrigin(placement);
    if (origin == null) return false;
    return row >= origin.$2 && row < origin.$2 + placement.rows;
  }

  void _deleteByFilter(
    bool Function(KittyPlacement placement) predicate, {
    required bool freeData,
    int? clearCol,
    int? clearRow,
    int? clearZIndex,
  }) {
    final activeAlt = isAltScreen?.call() ?? false;
    final matched = [
      for (final p in registry.allPlacements)
        if (!p.isVirtual && p.isAltScreen == activeAlt && predicate(p)) p,
    ];
    final removedKeys = <(int, int)>{};
    for (final p in matched) {
      registry.removePlacement(p.imageId, p.placementId);
      removedKeys.add((p.imageId & 0xFFFFFFFF, p.placementId & 0xFFFFFFFF));
      if (p.zIndex == 0 && !p.isRelative) {
        onClearPlacements?.call(
          p.imageId,
          placementId: p.placementId,
          directOnly: true,
        );
      }
    }
    final affected = _cascadeRemoveRelativePlacements(removedKeys);
    onClearPlacementsAt?.call(
      col: clearCol,
      row: clearRow,
      zIndex: clearZIndex,
    );
    if (freeData && affected.isNotEmpty) {
      _evictImagesWithoutPlacements(affected);
    }
  }

  void _deleteAnimationFrames(
    Map<String, String> control, {
    bool allowDefer = true,
  }) {
    final explicitId = _parsePositiveId(control['i']);
    final explicitNumber = _parsePositiveId(control['I']);
    if (!control.containsKey('i') && !control.containsKey('I')) {
      if (allowDefer) {
        for (final entry in [..._inFlightAsyncEntries]) {
          final id = entry.pending.imageId;
          _materializePendingAsyncRoot(id);
          if (_inFlightAsyncEntries.contains(entry)) {
            entry.continuations.add((rootSucceeded) {
              if (rootSucceeded) {
                registry.removeAnimationFrames(id);
              }
            });
          }
        }
      }
      registry.clearAnimations();
      return;
    }
    final targetId = _resolveTargetImageId(explicitId, explicitNumber);
    if (targetId <= 0) return;
    if (_materializeOrDeferRoot(
      targetId,
      allowDefer: allowDefer,
      retry: () => _deleteAnimationFrames(control, allowDefer: false),
    )) {
      return;
    }
    registry.removeAnimationFrames(targetId);
  }

  void _handleDelete(Map<String, String> control) {
    final target = control['d'] ?? 'a';
    final freeData = target == target.toUpperCase();
    final imageId = _parsePositiveId(control['i']);
    final placementId = _parsePositiveId(control['p']);
    switch (target) {
      case 'a' || 'A':
        _deleteAllDirectPlacements(freeData: freeData);
      case 'i' || 'I':
        if (imageId > 0) {
          _deleteImagePlacements(
            imageId,
            placementId: placementId,
            freeData: freeData,
          );
        }
      case 'n' || 'N':
        final number = _parsePositiveId(control['I']);
        final mappedId = number > 0 ? _imageNumberToId[number] : null;
        if (mappedId != null) {
          _deleteImagePlacements(
            mappedId,
            placementId: placementId,
            freeData: freeData,
          );
        }
      case 'r' || 'R':
        _deleteImageRange(
          _parsePositiveId(control['x']),
          _parsePositiveId(control['y']),
          freeData: freeData,
        );
      case 'c' || 'C':
        final (col, row) = cursorPosition?.call() ?? (0, 0);
        _deleteByFilter(
          (p) => _placementContainsPoint(p, col, row),
          freeData: freeData,
          clearCol: col,
          clearRow: row,
        );
      case 'p' || 'P':
        final col = _parseOneBasedCoord(control['x']);
        final row = _parseOneBasedCoord(control['y']);
        _deleteByFilter(
          (p) => _placementContainsPoint(p, col, row),
          freeData: freeData,
          clearCol: col,
          clearRow: row,
        );
      case 'q' || 'Q':
        final col = _parseOneBasedCoord(control['x']);
        final row = _parseOneBasedCoord(control['y']);
        final z = _parseSignedInt32(control['z']);
        _deleteByFilter(
          (p) => p.zIndex == z && _placementContainsPoint(p, col, row),
          freeData: freeData,
          clearCol: col,
          clearRow: row,
          clearZIndex: z,
        );
      case 'x' || 'X':
        final col = _parseOneBasedCoord(control['x']);
        _deleteByFilter(
          (p) => _placementContainsCol(p, col),
          freeData: freeData,
          clearCol: col,
        );
      case 'y' || 'Y':
        final row = _parseOneBasedCoord(control['y']);
        _deleteByFilter(
          (p) => _placementContainsRow(p, row),
          freeData: freeData,
          clearRow: row,
        );
      case 'z' || 'Z':
        final z = _parseSignedInt32(control['z']);
        _deleteByFilter(
          (p) => p.zIndex == z,
          freeData: freeData,
          clearZIndex: z,
        );
      case 'f' || 'F':
        _deleteAnimationFrames(control);
      default:
        break;
    }
  }

  _PendingUpload? _removePendingUpload(int imageId) {
    if (_lastActiveUploadId == imageId) {
      _lastActiveUploadId = null;
    }
    final removed = _pendingUploads.remove(imageId);
    if (removed != null) {
      _totalPendingBase64 -= removed.byteCount;
    }
    return removed;
  }

  void _evictOldestUploadIfNeeded() {
    while (_pendingUploads.length >= _maxConcurrentUploads) {
      final oldestKey = _pendingUploads.keys.first;
      _removePendingUpload(oldestKey);
    }
  }

  void _evictUnreachableAnonymousUploads() {
    final staleIds = [
      for (final entry in _pendingUploads.entries)
        if (!entry.value.hasAddressableId) entry.key,
    ];
    for (final id in staleIds) {
      _removePendingUpload(id);
    }
  }

  static bool _hasConflictingUploadMetadata(
    _PendingUpload existing,
    Map<String, String> control,
  ) {
    if (control.containsKey('f') && _parseFormat(control) != existing.format) {
      return true;
    }
    if (control.containsKey('t') && _parseMedium(control) != existing.medium) {
      return true;
    }
    if (control.containsKey('s') &&
        (int.tryParse(control['s'] ?? '') ?? -1) != existing.width) {
      return true;
    }
    if (control.containsKey('v') &&
        (int.tryParse(control['v'] ?? '') ?? -1) != existing.height) {
      return true;
    }
    if (control.containsKey('o') &&
        (control['o'] == 'z') != existing.compressed) {
      return true;
    }
    if (existing.action == 'f' &&
        control.containsKey('r') &&
        _parsePositiveId(control['r']) !=
            (existing.frameParams?.targetFrame ?? 0)) {
      return true;
    }
    return false;
  }

  static bool _canContinueWithoutAction(
    _PendingUpload candidate,
    Map<String, String> control,
    int explicitId,
    int explicitNumber,
  ) {
    if (!_hasNewUploadMetadata(control)) return true;
    if (!control.containsKey('m') || candidate.action == 'q') return false;
    final matchesId =
        explicitId > 0 &&
        candidate.hasAddressableId &&
        explicitId == candidate.imageId;
    final matchesNumber =
        explicitNumber > 0 && explicitNumber == candidate.explicitNumber;
    if (!matchesId && !matchesNumber) return false;
    return !_hasConflictingUploadMetadata(candidate, control);
  }

  static bool _matchesContinuationMetadata(
    _PendingUpload existing,
    Map<String, String> control,
  ) => control.containsKey('m')
      ? !_hasConflictingUploadMetadata(existing, control)
      : !_hasNewUploadMetadata(control);

  static bool _canContinueExisting(
    _PendingUpload? existing,
    String action,
    Map<String, String> control,
    int explicitId,
  ) {
    if (existing == null || existing.action != action) return false;
    if (explicitId > 0) {
      if (explicitId != existing.imageId || !existing.hasAddressableId) {
        return false;
      }
      return _matchesContinuationMetadata(existing, control);
    }
    final explicitNumber = _parsePositiveId(control['I']);
    if (explicitNumber > 0) {
      return existing.explicitNumber == explicitNumber &&
          _matchesContinuationMetadata(existing, control);
    }
    return !_hasNewUploadMetadata(control);
  }

  _PendingUpload _obtainPendingUpload(
    String action,
    Map<String, String> control,
    int quiet,
  ) {
    final existing = _resolveActiveContinuation(control);
    final explicitId = _parsePositiveId(control['i']);
    if (_canContinueExisting(existing, action, control, explicitId)) {
      return existing!;
    }
    _evictUnreachableAnonymousUploads();

    final explicitNumber = _parsePositiveId(control['I']);
    final placementId = _parsePositiveId(control['p']);
    final mappedFrameId = action == 'f' && explicitId == 0 && explicitNumber > 0
        ? (_imageNumberToId[explicitNumber] ?? 0)
        : 0;
    final hasAddressableId = explicitId > 0;
    final imageId = hasAddressableId
        ? explicitId
        : (mappedFrameId > 0 ? mappedFrameId : _allocateAutoId());
    _removePendingUpload(imageId);
    _evictOldestUploadIfNeeded();

    final format = _parseFormat(control);
    var validationError = _resolveValidationError(
      control,
      format,
      action: action,
    );
    if (action == 'f' &&
        validationError == null &&
        explicitId == 0 &&
        explicitNumber > 0 &&
        mappedFrameId == 0) {
      validationError = 'ENOENT:image not found';
    }
    final created = _PendingUpload(
      imageId: imageId,
      explicitNumber: explicitNumber,
      action: action,
      medium: _parseMedium(control),
      format: format,
      width: int.tryParse(control['s'] ?? '0') ?? 0,
      height: int.tryParse(control['v'] ?? '0') ?? 0,
      cols: _parseOptionalPositiveInt(control['c']),
      rows: _parseOptionalPositiveInt(control['r']),
      dataOffset: _parseDataOffset(control['O']),
      dataSize: _parseDataSize(control['S']),
      compressed: control['o'] == 'z',
      quiet: quiet,
      advanceCursor: (int.tryParse(control['C'] ?? '0') ?? 0) != 1,
      virtual: (int.tryParse(control['U'] ?? '0') ?? 0) == 1,
      placementId: placementId,
      hasAddressableId: hasAddressableId,
      replyPrefix: _resolveReplyPrefix(
        hasAddressableId ||
                explicitNumber > 0 && (action != 'f' || mappedFrameId > 0)
            ? imageId
            : 0,
        explicitNumber,
        placementId: action == 'f' ? 0 : placementId,
        isQuery: action == 'q',
      ),
      validationError: validationError,
      placementParams: action == 'T' ? _parsePlacementParams(control) : null,
      frameParams: action == 'f' ? _parseFrameUploadParams(control) : null,
    );
    _pendingUploads[imageId] = created;
    return created;
  }

  void _appendChunk(_PendingUpload pending, String dataPart) {
    if (pending.validationError != null ||
        pending.overflowed ||
        dataPart.isEmpty) {
      return;
    }
    final nextUploadBytes = pending.byteCount + dataPart.length;
    final nextTotalBytes = _totalPendingBase64 + dataPart.length;
    if (nextUploadBytes > _maxBase64PerUpload ||
        nextTotalBytes > _maxTotalPendingBase64) {
      _totalPendingBase64 -= pending.byteCount;
      pending.byteCount = 0;
      pending.base64Decoder.clear();
      pending.overflowed = true;
      return;
    }
    pending.base64Decoder.addChunk(dataPart);
    pending.byteCount = nextUploadBytes;
    _totalPendingBase64 = nextTotalBytes;
  }

  ({bool isMore, int effectiveQuiet}) _bufferUploadChunk(
    _PendingUpload pending,
    Map<String, String> control,
    String dataPart,
    int quiet,
  ) {
    final isMore = _isMoreDirectChunk(control, medium: pending.medium);
    if (isMore) {
      _lastActiveUploadId = pending.imageId;
    }
    _appendChunk(pending, dataPart);
    if (!isMore) {
      _removePendingUpload(pending.imageId);
    }
    return (
      isMore: isMore,
      effectiveQuiet: control.containsKey('q') ? quiet : pending.quiet,
    );
  }

  void _handleTransmit(
    String action,
    Map<String, String> control,
    String dataPart,
    int quiet,
  ) {
    final pending = _obtainPendingUpload(action, control, quiet);
    final chunk = _bufferUploadChunk(pending, control, dataPart, quiet);
    if (chunk.isMore) return;

    _finalizeUpload(pending, chunk.effectiveQuiet);
  }

  void _recordAnonymousFlag(_PendingUpload pending) {
    final key = pending.imageId & 0xFFFFFFFF;
    if (!pending.hasAddressableId && pending.explicitNumber == 0) {
      _anonymousImageIds.add(key);
    } else {
      _anonymousImageIds.remove(key);
    }
  }

  /// Whether [imageId] was allocated anonymously (no explicit `i=` or `I=`).
  bool isAnonymousImage(int imageId) =>
      _anonymousImageIds.contains(imageId & 0xFFFFFFFF);

  /// Returns anonymous (auto-ID) candidates from [candidateIds] eligible for
  /// eviction because all of their placements are direct `z=0` placements on
  /// the active screen with no relative children.
  ///
  /// When [hasRetainedScrollback] is `true` on the primary screen, candidates
  /// with any placement having `gridRow < 0` are also returned in
  /// `scrolledCandidates` so the caller can check whether their cells actually
  /// survive in scrollback.
  ({Set<int> eligible, Set<int> scrolledCandidates})
  filterEvictableAnonymousImages(
    Set<int> candidateIds, {
    required bool hasRetainedScrollback,
  }) {
    if (candidateIds.isEmpty || _anonymousImageIds.isEmpty) {
      return (eligible: const {}, scrolledCandidates: const {});
    }
    final activeAlt = isAltScreen?.call() ?? false;
    final checkScrollback = !activeAlt && hasRetainedScrollback;
    final eligible = <int>{
      for (final id in candidateIds)
        if (_anonymousImageIds.contains(id & 0xFFFFFFFF)) id & 0xFFFFFFFF,
    };
    if (eligible.isEmpty) {
      return (eligible: const {}, scrolledCandidates: const {});
    }
    Set<int>? scrolledCandidates;
    for (final p in registry.allPlacements) {
      if (p.isRelative) {
        final parentId = p.parentImageId & 0xFFFFFFFF;
        eligible.remove(parentId);
        scrolledCandidates?.remove(parentId);
      }
      final pId = p.imageId & 0xFFFFFFFF;
      if (!eligible.contains(pId)) continue;
      if (p.isVirtual ||
          p.isRelative ||
          p.zIndex != 0 ||
          p.isAltScreen != activeAlt) {
        eligible.remove(pId);
        scrolledCandidates?.remove(pId);
        continue;
      }
      if (checkScrollback && p.gridRow < 0) {
        (scrolledCandidates ??= {}).add(pId);
      }
    }
    return (
      eligible: eligible,
      scrolledCandidates: scrolledCandidates ?? const {},
    );
  }

  /// Evicts anonymous (auto-ID) images already verified to have no surviving
  /// direct placement cells on screen or in scrollback.
  void evictAnonymousImages(Iterable<int> imageIds) {
    for (final imageId in imageIds) {
      final key = imageId & 0xFFFFFFFF;
      if (!_anonymousImageIds.remove(key)) continue;
      _markAsyncUploadDeleted(key);
      registry.unregisterImage(key);
    }
  }

  String? _commitUploadedImage(
    _PendingUpload pending,
    KittyImageData imageData,
  ) {
    if (pending.action == 'T') {
      final built = _validateAndBuildPlacement(
        data: imageData,
        placementId: pending.placementId,
        isVirtual: pending.virtual,
        advanceCursor: pending.advanceCursor,
        reqCols: pending.cols,
        reqRows: pending.rows,
        params: pending.placementParams ?? const _PlacementParams(),
      );
      if (built.error != null) return built.error;
      final placement = built.placement!;
      final finalImage =
          (placement.cols != imageData.gridCols ||
              placement.rows != imageData.gridRows)
          ? imageData.copyWith(
              gridCols: placement.cols,
              gridRows: placement.rows,
            )
          : imageData;
      registry.registerImage(finalImage);
      _recordAnonymousFlag(pending);
      if (pending.explicitNumber > 0) {
        _imageNumberToId[pending.explicitNumber] = pending.imageId;
      }
      _applyPlacement(placement, advanceCursor: pending.advanceCursor);
      return null;
    }

    registry.registerImage(imageData);
    _recordAnonymousFlag(pending);
    if (pending.explicitNumber > 0) {
      _imageNumberToId[pending.explicitNumber] = pending.imageId;
    }
    if (pending.virtual) {
      _applyPlacement(
        KittyPlacement(
          imageId: pending.imageId,
          placementId: pending.placementId,
          isVirtual: true,
          isAltScreen: isAltScreen?.call() ?? false,
          cols: imageData.gridCols,
          rows: imageData.gridRows,
        ),
        advanceCursor: false,
      );
    }
    return null;
  }

  void _finalizeUpload(_PendingUpload pending, int quiet) {
    if (pending.validationError != null) {
      _replyError(pending.replyPrefix, quiet, pending.validationError!);
      return;
    }
    if (pending.overflowed) {
      _replyError(pending.replyPrefix, quiet, 'EFBIG:payload too large');
      return;
    }

    if (_canStartAsyncLocalUpload(pending)) {
      _startAsyncLocalUpload(pending, quiet);
      return;
    }

    try {
      final rawData = _decodeAndBuildImageData(pending);
      final existing = registry.lookupImage(pending.imageId);
      final imageData = existing != null
          ? rawData.copyWith(version: existing.version + 1)
          : rawData;
      final commitError = _commitUploadedImage(pending, imageData);
      if (commitError != null) {
        _replyError(pending.replyPrefix, quiet, commitError);
        return;
      }
      _pendingAsyncUploads.remove(pending.imageId);
      _replyOk(pending.replyPrefix, quiet);
    } on Exception catch (e) {
      _replyPayloadError(pending.replyPrefix, quiet, e);
    }
  }

  bool _canStartAsyncLocalUpload(_PendingUpload pending) =>
      asyncLocalMedia &&
      pending.medium != 'd' &&
      pending.dataOffset >= 0 &&
      (pending.dataSize == null || pending.dataSize! >= 0) &&
      _isMediumAllowed(pending.medium) &&
      platformSupportsKittyMedium(pending.medium) &&
      (pending.format == KittyImageData.formatRgba32 ||
          pending.format == KittyImageData.formatRgb24) &&
      _isValidDimensions(pending.width, pending.height);

  int? _preopenShmIfNeeded(_PendingUpload pending, Uint8List encodedPathBytes) {
    if (pending.medium != 's') return null;
    final bpp = pending.format == KittyImageData.formatRgb24 ? 3 : 4;
    if (!pending.compressed &&
        (pending.width <= 0 ||
            pending.height <= 0 ||
            pending.width > (_maxInflatedBytes ~/ bpp) ~/ pending.height)) {
      throw const _PayloadTooLargeException();
    }
    final minBytes = pending.compressed
        ? 0
        : pending.width * pending.height * bpp;
    return switch (openAndUnlinkPlatformKittyShm(
      encodedPathBytes,
      maxBytes: _maxInflatedBytes,
      offset: pending.dataOffset,
      size: pending.dataSize,
      minBytes: minBytes,
    )) {
      PreopenedKittyShmOk(:final fd) => fd,
      PreopenedKittyShmSkipped() => null,
      PreopenedKittyShmError(:final error) => throw switch (error) {
        KittyMediumReadNotFound() => const _MediumNotFoundException(),
        KittyMediumReadTooLarge() => const _PayloadTooLargeException(),
        KittyMediumReadUnsupported() => const _UnsupportedMediumException(),
        KittyMediumReadInvalid() ||
        KittyMediumReadCancelled() ||
        KittyMediumReadOk() => const _InvalidPayloadException(),
      },
    };
  }

  void _startAsyncLocalUpload(_PendingUpload pending, int quiet) {
    final Uint8List encodedPathBytes;
    final int? preopenedFd;
    try {
      encodedPathBytes = pending.base64Decoder.finish();
      preopenedFd = _preopenShmIfNeeded(pending, encodedPathBytes);
    } on Exception catch (e) {
      _replyPayloadError(pending.replyPrefix, quiet, e);
      return;
    }

    var fdTransferred = false;
    try {
      final (cols, rows) = _resolvePlacementGrid(
        pending.cols,
        pending.rows,
        pending.width,
        pending.height,
      );
      final existing = registry.lookupImage(pending.imageId);
      final priorEntry = _pendingAsyncUploads[pending.imageId];
      final hasActivePlaceholder =
          priorEntry != null && existing != null && existing.rgbaPixels.isEmpty;
      final rollbackImage = hasActivePlaceholder
          ? priorEntry.previousImage
          : existing;
      final samePendingPlacement =
          hasActivePlaceholder &&
          (priorEntry.pending.action == 'T' || priorEntry.pending.virtual) &&
          priorEntry.pending.placementId == pending.placementId;
      final previousPlacement = (pending.action == 'T' || pending.virtual)
          ? (samePendingPlacement
                ? priorEntry.previousPlacement
                : registry.lookupPlacement(
                    pending.imageId,
                    pending.placementId,
                  ))
          : null;
      final previousMappedId = pending.explicitNumber > 0
          ? _imageNumberToId[pending.explicitNumber]
          : null;
      final placeholder = KittyImageData(
        imageId: pending.imageId,
        pixelWidth: pending.width,
        pixelHeight: pending.height,
        rgbaPixels: Uint8List(0),
        gridCols: cols,
        gridRows: rows,
        format: pending.format,
        version: existing != null ? existing.version + 1 : 1,
      );
      final commitError = _commitUploadedImage(pending, placeholder);
      if (commitError != null) {
        _replyError(pending.replyPrefix, quiet, commitError);
        return;
      }

      if (registry.lookupImage(pending.imageId) == null) {
        _replyOk(pending.replyPrefix, quiet);
        return;
      }
      final token = _nextAsyncUploadToken++;
      final previousImageToken = hasActivePlaceholder
          ? priorEntry.previousImageToken
          : token - 1;
      final claimKey = Object();
      final entry = _AsyncUploadEntry(
        pending: pending,
        encodedPathBytes: encodedPathBytes,
        placeholder: placeholder,
        optimisticPlacement: _lookupOptimisticPlacement(pending),
        token: token,
        claimKey: claimKey,
        previousImage: rollbackImage,
        previousImageToken: previousImageToken,
        previousPlacement: previousPlacement,
        previousMappedId: previousMappedId,
        quiet: quiet,
        completeReply: _reserveReplySlot(),
      );
      _pendingAsyncUploads[pending.imageId] = entry;
      _inFlightAsyncEntries.add(entry);
      fdTransferred = true;
      unawaited(_completeAsyncLocalUpload(entry, preopenedFd: preopenedFd));
    } finally {
      if (!fdTransferred && preopenedFd != null) {
        closePreopenedPlatformKittyShm(preopenedFd);
      }
    }
  }

  KittyPlacement? _lookupOptimisticPlacement(_PendingUpload pending) =>
      (pending.action == 'T' || pending.virtual)
      ? registry.lookupPlacement(pending.imageId, pending.placementId)
      : null;

  _AsyncUploadEntry? _activeAsyncEntry(int imageId) {
    if (_pendingAsyncUploads[imageId] case final entry?) {
      if (_isAsyncUploadActive(imageId, entry.token)) return entry;
      _clearAsyncTokenIfMatches(imageId, entry.token);
    }
    return null;
  }

  bool _deferBehindInFlightRoot(int imageId, void Function() op) {
    if (_activeAsyncEntry(imageId) case final entry?) {
      final slot = _reserveReplySlot();
      entry.childSlots.add(slot);
      entry.continuations.add((_) => _runWithReplySlot(slot, op));
      return true;
    }
    return false;
  }

  bool _materializeOrDeferRoot(
    int imageId, {
    required bool allowDefer,
    required void Function() retry,
  }) {
    if (!allowDefer || imageId <= 0) return false;
    _materializePendingAsyncRoot(imageId);
    return _deferBehindInFlightRoot(imageId, retry);
  }

  bool _isAsyncUploadActive(int imageId, int token) {
    if (_pendingAsyncUploads[imageId]?.token != token) return false;
    final current = registry.lookupImage(imageId);
    return current != null && current.rgbaPixels.isEmpty;
  }

  void _clearAsyncTokenIfMatches(int imageId, int token) {
    if (_pendingAsyncUploads[imageId]?.token == token) {
      _pendingAsyncUploads.remove(imageId);
    }
  }

  void _materializePendingAsyncRoot(int imageId) {
    final meta = _activeAsyncEntry(imageId);
    if (meta == null) return;
    final (:claimed, :preopenedFd) = claimQueuedPlatformKittyMediumRead(
      meta.claimKey,
    );
    if (!claimed) return;
    try {
      final KittyImageData built;
      if (preopenedFd != null) {
        if (!_isMediumAllowed(meta.pending.medium)) {
          closePreopenedPlatformKittyShm(preopenedFd);
          throw const _UnsupportedMediumException();
        }
        final read = readPreopenedPlatformKittyShm(
          preopenedFd,
          maxBytes: _maxInflatedBytes,
          offset: meta.pending.dataOffset,
          size: meta.pending.dataSize,
        );
        final payloadBytes = switch (read) {
          KittyMediumReadOk(:final bytes) => bytes,
          KittyMediumReadNotFound() => throw const _MediumNotFoundException(),
          KittyMediumReadTooLarge() => throw const _PayloadTooLargeException(),
          KittyMediumReadUnsupported() =>
            throw const _UnsupportedMediumException(),
          KittyMediumReadInvalid() ||
          KittyMediumReadCancelled() => throw const _InvalidPayloadException(),
        };
        final rawBytes = meta.pending.compressed
            ? _inflateZlibBytes(payloadBytes)
            : payloadBytes;
        built = _buildImageData(meta.pending, rawBytes);
      } else {
        built = _decodeAndBuildImageDataWithBytes(
          meta.pending,
          meta.encodedPathBytes,
        );
      }
      _finishAsyncUploadOk(meta, built.rgbaPixels, format: built.format);
    } on Exception catch (e) {
      _finishAsyncUploadError(meta, e);
    } finally {
      _inFlightAsyncEntries.remove(meta);
    }
  }

  Future<void> _completeAsyncLocalUpload(
    _AsyncUploadEntry entry, {
    int? preopenedFd,
  }) async {
    final pending = entry.pending;
    final resetEpoch = _resetEpoch;
    final result = await readPlatformKittyMediumAsync(
      pending.medium,
      entry.encodedPathBytes,
      maxBytes: _maxInflatedBytes,
      offset: pending.dataOffset,
      size: pending.dataSize,
      unlink: pending.medium != 'f',
      compressed: pending.compressed,
      format: pending.format,
      expectedWidth: pending.width,
      expectedHeight: pending.height,
      isStillNeeded: entry.quiet >= 2
          ? () =>
                entry.continuations.isNotEmpty ||
                _isAsyncUploadActive(pending.imageId, entry.token)
          : null,
      isAllowed: () => _isMediumAllowed(pending.medium),
      claimKey: entry.claimKey,
      preopenedFd: preopenedFd,
    );
    if (resetEpoch != _resetEpoch || !_inFlightAsyncEntries.contains(entry)) {
      return;
    }
    try {
      switch (result) {
        case KittyMediumReadCancelled():
          _clearAsyncTokenIfMatches(pending.imageId, entry.token);
          entry.completeReply(const []);
          entry.runContinuations(false);
        case KittyMediumReadOk(:final bytes):
          if (!_isMediumAllowed(pending.medium)) {
            _finishAsyncUploadError(entry, const _UnsupportedMediumException());
            return;
          }
          _finishAsyncUploadOk(entry, bytes);
        case KittyMediumReadNotFound() ||
            KittyMediumReadTooLarge() ||
            KittyMediumReadUnsupported() ||
            KittyMediumReadInvalid():
          _finishAsyncUploadError(entry, switch (result) {
            KittyMediumReadNotFound() => const _MediumNotFoundException(),
            KittyMediumReadTooLarge() => const _PayloadTooLargeException(),
            KittyMediumReadUnsupported() => const _UnsupportedMediumException(),
            _ => const _InvalidPayloadException(),
          });
      }
    } finally {
      _inFlightAsyncEntries.remove(entry);
    }
  }

  void _finishAsyncUploadOk(
    _AsyncUploadEntry entry,
    Uint8List bytes, {
    int? format,
  }) {
    final imageId = entry.pending.imageId;
    final active = _isAsyncUploadActive(imageId, entry.token);
    _clearAsyncTokenIfMatches(imageId, entry.token);
    if (active) {
      final current = registry.lookupImage(imageId)!;
      registry.registerImage(
        current.copyWith(
          rgbaPixels: bytes,
          format: format,
          version: current.version + 1,
        ),
      );
      onAsyncImageReady?.call();
      entry.completeReply(
        _formatOkReplies(entry.pending.replyPrefix, entry.quiet),
      );
      final revBefore = registry.revision;
      entry.runContinuations(true);
      if (!entry.isAborted && registry.revision != revBefore) {
        onAsyncImageReady?.call();
      }
      return;
    }
    if (!entry.deletedAfterStart) {
      if (_pendingAsyncUploads[imageId] case final nextEntry?
          when entry.token < nextEntry.token &&
              entry.token > nextEntry.previousImageToken) {
        nextEntry.previousImage = entry.placeholder.copyWith(rgbaPixels: bytes);
        nextEntry.previousImageToken = entry.token;
      }
    }
    entry.completeReply(
      _formatOkReplies(entry.pending.replyPrefix, entry.quiet),
    );
    _runInactiveAsyncContinuations(entry, bytes);
  }

  void _runInactiveAsyncContinuations(
    _AsyncUploadEntry entry,
    Uint8List bytes,
  ) {
    if (entry.continuations.isEmpty) return;
    final scratch = KittyImageRegistry()
      ..registerImage(entry.placeholder.copyWith(rgbaPixels: bytes));
    final previousScratch = _scratchRegistry;
    _scratchRegistry = scratch;
    try {
      entry.runContinuations(true);
    } finally {
      _scratchRegistry = previousScratch;
    }
  }

  void _finishAsyncUploadError(_AsyncUploadEntry entry, Exception error) {
    _rollbackAsyncPlaceholder(
      entry.pending,
      entry.token,
      optimisticPlacement: entry.optimisticPlacement,
      previousImage: entry.previousImage,
      previousPlacement: entry.previousPlacement,
      previousMappedId: entry.previousMappedId,
    );
    entry.completeReply(
      _formatErrorReplies(
        entry.pending.replyPrefix,
        entry.quiet,
        _payloadErrorMessage(error),
      ),
    );
    final revBefore = registry.revision;
    entry.runContinuations(false);
    if (!entry.isAborted && registry.revision != revBefore) {
      onAsyncImageReady?.call();
    }
  }

  bool _rollbackAsyncPlaceholder(
    _PendingUpload pending,
    int token, {
    required KittyPlacement? optimisticPlacement,
    required KittyImageData? previousImage,
    required KittyPlacement? previousPlacement,
    required int? previousMappedId,
  }) {
    final imageId = pending.imageId;
    final active = _isAsyncUploadActive(imageId, token);
    _clearAsyncTokenIfMatches(imageId, token);
    if (!active) return false;
    final explicitNum = pending.explicitNumber;
    final ownsNumberMapping =
        explicitNum > 0 && _imageNumberToId[explicitNum] == imageId;
    if (previousImage == null) {
      onClearPlacements?.call(imageId);
      registry.unregisterImage(imageId);
      _imageNumberToId.removeWhere((_, mapped) => mapped == imageId);
      _anonymousImageIds.remove(imageId & 0xFFFFFFFF);
      if (ownsNumberMapping) {
        _restoreImageNumberMapping(pending, previousMappedId);
      }
      onAsyncImageReady?.call();
      return true;
    }
    registry.registerImage(previousImage);
    if (pending.action == 'T' || pending.virtual) {
      _restorePreviousPlacement(
        pending,
        optimisticPlacement: optimisticPlacement,
        previousPlacement: previousPlacement,
      );
    }
    if (ownsNumberMapping) {
      _restoreImageNumberMapping(pending, previousMappedId);
    }
    onAsyncImageReady?.call();
    return true;
  }

  void _restorePreviousPlacement(
    _PendingUpload pending, {
    required KittyPlacement? optimisticPlacement,
    required KittyPlacement? previousPlacement,
  }) {
    final imageId = pending.imageId;
    final current = registry.lookupPlacement(imageId, pending.placementId);
    if (!identical(current, optimisticPlacement)) return;
    registry.removePlacement(imageId, pending.placementId);
    if (pending.action == 'T' && !pending.virtual) {
      onClearPlacements?.call(
        imageId,
        placementId: pending.placementId,
        directOnly: true,
      );
    }
    if (previousPlacement != null) {
      registry.registerPlacement(previousPlacement);
    }
  }

  void _restoreImageNumberMapping(
    _PendingUpload pending,
    int? previousMappedId,
  ) {
    final explicitNum = pending.explicitNumber;
    if (explicitNum <= 0) return;
    if (previousMappedId != null &&
        registry.lookupImage(previousMappedId) != null) {
      _imageNumberToId[explicitNum] = previousMappedId;
    } else {
      _imageNumberToId.remove(explicitNum);
    }
  }

  KittyImageData _decodeAndBuildImageData(_PendingUpload pending) =>
      _decodeAndBuildImageDataWithBytes(
        pending,
        pending.base64Decoder.finish(),
      );

  KittyImageData _decodeAndBuildImageDataWithBytes(
    _PendingUpload pending,
    Uint8List decoded,
  ) {
    if (pending.medium == 'd') {
      final rawBytes = pending.compressed
          ? _inflateZlibBytes(decoded)
          : decoded;
      return _buildImageData(pending, rawBytes);
    }
    if (pending.medium == 'f') {
      final payloadBytes = _readMediumBytes(
        pending.medium,
        decoded,
        dataOffset: pending.dataOffset,
        dataSize: pending.dataSize,
        unlink: false,
      );
      final rawBytes = pending.compressed
          ? _inflateZlibBytes(payloadBytes)
          : payloadBytes;
      return _buildImageData(pending, rawBytes);
    }
    late final KittyImageData built;
    _readMediumBytes(
      pending.medium,
      decoded,
      dataOffset: pending.dataOffset,
      dataSize: pending.dataSize,
      unlink: true,
      shouldUnlink: (payloadBytes) {
        final rawBytes = pending.compressed
            ? _inflateZlibBytes(payloadBytes)
            : payloadBytes;
        built = _buildImageData(pending, rawBytes);
        return true;
      },
    );
    return built;
  }

  KittyImageData _buildImageData(_PendingUpload pending, Uint8List rawBytes) =>
      switch (pending.format) {
        KittyImageData.formatPng => _buildPngImageData(pending, rawBytes),
        KittyImageData.formatRgb24 => _buildRgb24ImageData(pending, rawBytes),
        KittyImageData.formatRgba32 => _buildRgba32ImageData(pending, rawBytes),
        _ => throw const _InvalidPayloadException(),
      };

  static bool _isValidDimensions(int width, int height) =>
      width > 0 &&
      height > 0 &&
      width <= _maxDimension &&
      height <= _maxDimension &&
      width * height <= _maxTotalPixels;

  (int cols, int rows) _resolvePlacementGrid(
    int? reqCols,
    int? reqRows,
    int pixelWidth,
    int pixelHeight,
  ) {
    final (rawCellW, rawCellH) = cellPixelSize();
    final cellW = math.max(1, rawCellW);
    final cellH = math.max(1, rawCellH);
    final maxSpan = kittyDiacritics.length;
    if (reqCols != null && reqRows != null) {
      return (reqCols.clamp(1, maxSpan), reqRows.clamp(1, maxSpan));
    }
    if (reqCols != null) {
      final cols = reqCols.clamp(1, maxSpan);
      final rows = ((cols * cellW * pixelHeight) / (pixelWidth * cellH))
          .round()
          .clamp(1, maxSpan);
      return (cols, rows);
    }
    if (reqRows != null) {
      final rows = reqRows.clamp(1, maxSpan);
      final cols = ((rows * cellH * pixelWidth) / (pixelHeight * cellW))
          .round()
          .clamp(1, maxSpan);
      return (cols, rows);
    }
    return (
      ((pixelWidth + cellW - 1) ~/ cellW).clamp(1, maxSpan),
      ((pixelHeight + cellH - 1) ~/ cellH).clamp(1, maxSpan),
    );
  }

  (int cols, int rows) _resolveUploadGrid(
    _PendingUpload pending,
    int pixelWidth,
    int pixelHeight,
  ) => _resolvePlacementGrid(
    pending.cols,
    pending.rows,
    pixelWidth,
    pixelHeight,
  );

  KittyImageData _buildPngImageData(
    _PendingUpload pending,
    Uint8List rawBytes,
  ) {
    final (ihdrWidth, ihdrHeight) = _extractPngDimensions(rawBytes);
    if (!_isValidDimensions(ihdrWidth, ihdrHeight)) {
      throw const _InvalidPayloadException();
    }
    if ((pending.width > 0 && pending.width != ihdrWidth) ||
        (pending.height > 0 && pending.height != ihdrHeight)) {
      throw const _InvalidPayloadException();
    }
    final (cols, rows) = _resolveUploadGrid(pending, ihdrWidth, ihdrHeight);
    return KittyImageData.fromPng(
      imageId: pending.imageId,
      pixelWidth: ihdrWidth,
      pixelHeight: ihdrHeight,
      pngBytes: rawBytes,
      gridCols: cols,
      gridRows: rows,
    );
  }

  static (int width, int height) _extractPngDimensions(Uint8List bytes) {
    if (bytes.length < 24 || !_hasValidPngIhdrMagic(bytes)) {
      throw const _InvalidPayloadException();
    }
    final view = ByteData.sublistView(bytes);
    if (view.getUint32(8) != 13) {
      throw const _InvalidPayloadException();
    }
    return (view.getUint32(16), view.getUint32(20));
  }

  static bool _hasValidPngIhdrMagic(Uint8List bytes) {
    for (var i = 0; i < _pngSignature.length; i++) {
      if (bytes[i] != _pngSignature[i]) return false;
    }
    return bytes[12] == 0x49 &&
        bytes[13] == 0x48 &&
        bytes[14] == 0x44 &&
        bytes[15] == 0x52;
  }

  KittyImageData _buildRgb24ImageData(
    _PendingUpload pending,
    Uint8List rawBytes,
  ) {
    if (!_isValidDimensions(pending.width, pending.height)) {
      throw const _InvalidPayloadException();
    }
    final expectedBytes = pending.width * pending.height * 3;
    if (rawBytes.length < expectedBytes) {
      throw const _InvalidPayloadException();
    }
    final pixels = rawBytes.length == expectedBytes
        ? rawBytes
        : Uint8List.sublistView(rawBytes, 0, expectedBytes);
    final (cols, rows) = _resolveUploadGrid(
      pending,
      pending.width,
      pending.height,
    );
    return KittyImageData(
      imageId: pending.imageId,
      pixelWidth: pending.width,
      pixelHeight: pending.height,
      rgbaPixels: pixels,
      gridCols: cols,
      gridRows: rows,
      format: KittyImageData.formatRgb24,
    );
  }

  KittyImageData _buildRgba32ImageData(
    _PendingUpload pending,
    Uint8List rawBytes,
  ) {
    if (!_isValidDimensions(pending.width, pending.height)) {
      throw const _InvalidPayloadException();
    }
    final expectedBytes = pending.width * pending.height * 4;
    if (rawBytes.length < expectedBytes) {
      throw const _InvalidPayloadException();
    }
    final pixels = rawBytes.length == expectedBytes
        ? rawBytes
        : Uint8List.sublistView(rawBytes, 0, expectedBytes);
    final (cols, rows) = _resolveUploadGrid(
      pending,
      pending.width,
      pending.height,
    );
    return KittyImageData(
      imageId: pending.imageId,
      pixelWidth: pending.width,
      pixelHeight: pending.height,
      rgbaPixels: pixels,
      gridCols: cols,
      gridRows: rows,
      format: KittyImageData.formatRgba32,
    );
  }

  int _resolveTargetImageId(int explicitId, int explicitNumber) {
    if (explicitId > 0) return explicitId;
    if (explicitNumber > 0) return _imageNumberToId[explicitNumber] ?? 0;
    return 0;
  }

  bool _createsRelativeCycle(
    int imageId,
    int placementId,
    int parentImageId,
    int parentPlacementId,
  ) {
    final visited = <(int, int)>{
      (imageId & 0xFFFFFFFF, placementId & 0xFFFFFFFF),
    };
    var curImage = parentImageId & 0xFFFFFFFF;
    var curPlacement = parentPlacementId & 0xFFFFFFFF;
    for (var depth = 0; depth < _maxRelativeChainDepth; depth++) {
      final curKey = (curImage, curPlacement);
      if (visited.contains(curKey)) return true;
      visited.add(curKey);
      final parent = registry.lookupPlacement(curImage, curPlacement);
      if (parent == null || !parent.isRelative) return false;
      curImage = parent.parentImageId & 0xFFFFFFFF;
      curPlacement = parent.parentPlacementId & 0xFFFFFFFF;
    }
    return true;
  }

  ({int col, int row, String? error}) _resolveRelativeAnchor({
    required int imageId,
    required int placementId,
    required _PlacementParams params,
    required bool currentAlt,
  }) {
    if (_createsRelativeCycle(
      imageId,
      placementId,
      params.parentImageId,
      params.parentPlacementId,
    )) {
      return (col: 0, row: 0, error: 'EINVAL:relative placement cycle');
    }
    final parent = registry.lookupPlacement(
      params.parentImageId,
      params.parentPlacementId,
    );
    if (parent == null || parent.isAltScreen != currentAlt) {
      return (col: 0, row: 0, error: 'ENOENT:parent placement not found');
    }
    if (parent.isVirtual) {
      return (
        col: 0,
        row: 0,
        error: 'EINVAL:cannot place relative to virtual placement',
      );
    }
    final origin = _resolvePlacementOrigin(parent);
    return (
      col: (origin?.$1 ?? parent.gridCol) + params.relCols,
      row: (origin?.$2 ?? parent.gridRow) + params.relRows,
      error: null,
    );
  }

  (int col, int row) _resolveDirectAnchor({required bool advanceCursor}) {
    if (advanceCursor && resolvePendingWrap != null) {
      resolvePendingWrap!();
    }
    final (curCol, curRow) = cursorPosition?.call() ?? (0, 0);
    final vpCols = viewportSize?.call().$1;
    if (vpCols != null && vpCols > 0 && curCol >= vpCols) {
      if (resolvePendingWrap != null || !advanceCursor) {
        return (vpCols - 1, curRow);
      }
      return (0, curRow + 1);
    }
    return (curCol, curRow);
  }

  ({KittyPlacement? placement, String? error}) _validateAndBuildPlacement({
    required KittyImageData data,
    required int placementId,
    required bool isVirtual,
    required bool advanceCursor,
    required int? reqCols,
    required int? reqRows,
    required _PlacementParams params,
  }) {
    final currentAlt = isAltScreen?.call() ?? false;
    var gridCol = 0;
    var gridRow = 0;
    if (params.parentImageId > 0) {
      final anchor = _resolveRelativeAnchor(
        imageId: data.imageId,
        placementId: placementId,
        params: params,
        currentAlt: currentAlt,
      );
      if (anchor.error != null) {
        return (placement: null, error: anchor.error);
      }
      gridCol = anchor.col;
      gridRow = anchor.row;
    } else if (!isVirtual) {
      (gridCol, gridRow) = _resolveDirectAnchor(advanceCursor: advanceCursor);
    }

    final srcX = params.srcX.clamp(0, data.pixelWidth);
    final srcY = params.srcY.clamp(0, data.pixelHeight);
    final remW = math.max(0, data.pixelWidth - srcX);
    final remH = math.max(0, data.pixelHeight - srcY);
    final srcWidth = params.srcWidth > 0 ? math.min(params.srcWidth, remW) : 0;
    final srcHeight = params.srcHeight > 0
        ? math.min(params.srcHeight, remH)
        : 0;

    final (rawCellW, rawCellH) = cellPixelSize();
    final cellW = math.max(1, rawCellW);
    final cellH = math.max(1, rawCellH);
    final cellOffsetX = params.cellOffsetX.clamp(0, cellW - 1);
    final cellOffsetY = params.cellOffsetY.clamp(0, cellH - 1);

    final effW = srcWidth > 0 ? srcWidth : math.max(1, remW);
    final effH = srcHeight > 0 ? srcHeight : math.max(1, remH);
    final hasCrop = srcX > 0 || srcY > 0 || srcWidth > 0 || srcHeight > 0;
    final (cols, rows) = (reqCols != null || reqRows != null || hasCrop)
        ? _resolvePlacementGrid(reqCols, reqRows, effW, effH)
        : (data.gridCols, data.gridRows);

    return (
      placement: KittyPlacement(
        imageId: data.imageId,
        placementId: placementId,
        isVirtual: isVirtual,
        isAltScreen: currentAlt,
        gridCol: gridCol,
        gridRow: gridRow,
        cols: cols,
        rows: rows,
        srcX: srcX,
        srcY: srcY,
        srcWidth: srcWidth,
        srcHeight: srcHeight,
        cellOffsetX: cellOffsetX,
        cellOffsetY: cellOffsetY,
        zIndex: params.zIndex,
        parentImageId: params.parentImageId,
        parentPlacementId: params.parentPlacementId,
        relCols: params.relCols,
        relRows: params.relRows,
      ),
      error: null,
    );
  }

  void _applyPlacement(
    KittyPlacement placement, {
    required bool advanceCursor,
  }) {
    final existing = registry.lookupPlacement(
      placement.imageId,
      placement.placementId,
    );
    final hadDirectPlaceholder =
        existing != null &&
        !existing.isVirtual &&
        !existing.isRelative &&
        existing.zIndex == 0;
    final becomesNonPlaceholder =
        placement.isVirtual || placement.isRelative || placement.zIndex != 0;
    if (hadDirectPlaceholder && becomesNonPlaceholder) {
      onClearPlacements?.call(
        existing.imageId,
        placementId: existing.placementId,
        directOnly: true,
      );
    }
    registry.registerPlacement(placement);
    if (placement.isVirtual) return;
    if (placement.zIndex != 0 || placement.isRelative) {
      if (advanceCursor) {
        onAdvanceCursor?.call(placement.cols, placement.rows);
      }
      return;
    }
    onPlaceVirtual(
      placement.cols,
      placement.rows,
      placement.imageId,
      advanceCursor,
      placement.placementId,
    );
  }

  void _handlePlace(Map<String, String> control, int quiet) {
    final explicitId = _parsePositiveId(control['i']);
    final explicitNumber = _parsePositiveId(control['I']);
    final placementId = _parsePositiveId(control['p']);
    if (explicitId > 0 && explicitNumber > 0) {
      final errPrefix = _resolveReplyPrefix(
        explicitId,
        0,
        placementId: placementId,
      );
      _replyError(errPrefix, quiet, 'EINVAL:cannot specify both i and I');
      return;
    }
    final imageId = _resolveTargetImageId(explicitId, explicitNumber);
    final replyPrefix = _resolveReplyPrefix(
      imageId,
      explicitNumber,
      placementId: placementId,
    );
    if (_isOutOfRangeUint32(control['P']) ||
        _isOutOfRangeUint32(control['Q'])) {
      _replyError(replyPrefix, quiet, 'EINVAL:invalid parent id');
      return;
    }
    final data = imageId > 0 ? registry.lookupImage(imageId) : null;
    if (data == null) {
      _replyError(replyPrefix, quiet, 'ENOENT:image not found');
      return;
    }

    final isVirtual = (int.tryParse(control['U'] ?? '0') ?? 0) == 1;
    final advanceCursor = (int.tryParse(control['C'] ?? '0') ?? 0) != 1;
    final built = _validateAndBuildPlacement(
      data: data,
      placementId: placementId,
      isVirtual: isVirtual,
      advanceCursor: advanceCursor,
      reqCols: _parseOptionalPositiveInt(control['c']),
      reqRows: _parseOptionalPositiveInt(control['r']),
      params: _parsePlacementParams(control),
    );
    if (built.error != null) {
      _replyError(replyPrefix, quiet, built.error!);
      return;
    }
    final placement = built.placement!;
    if ((placement.cols != data.gridCols || placement.rows != data.gridRows) &&
        !_hasOtherPlacement(imageId, placementId, isVirtual)) {
      registry.registerImage(
        data.copyWith(gridCols: placement.cols, gridRows: placement.rows),
      );
    }
    _applyPlacement(placement, advanceCursor: advanceCursor);
    _completePlaceReply(
      control: control,
      imageId: imageId,
      explicitNumber: explicitNumber,
      placementId: placementId,
      optimisticPlacement: placement,
      replyPrefix: replyPrefix,
      quiet: quiet,
    );
  }

  void _completePlaceReply({
    required Map<String, String> control,
    required int imageId,
    required int explicitNumber,
    required int placementId,
    required KittyPlacement optimisticPlacement,
    required String? replyPrefix,
    required int quiet,
  }) {
    final asyncEntry = _activeAsyncEntry(imageId);
    if (asyncEntry == null) {
      _replyOk(replyPrefix, quiet);
      return;
    }
    final placeSlot = _reserveReplySlot();
    asyncEntry.childSlots.add(placeSlot);
    asyncEntry.continuations.add(
      (rootSucceeded) => _resolveDeferredPlaceReply(
        placeSlot: placeSlot,
        asyncEntry: asyncEntry,
        control: control,
        explicitNumber: explicitNumber,
        placementId: placementId,
        optimisticPlacement: optimisticPlacement,
        replyPrefix: replyPrefix,
        quiet: quiet,
        rootSucceeded: rootSucceeded,
      ),
    );
  }

  void _resolveDeferredPlaceReply({
    required KittyAsyncReplyCompleter placeSlot,
    required _AsyncUploadEntry asyncEntry,
    required Map<String, String> control,
    required int explicitNumber,
    required int placementId,
    required KittyPlacement optimisticPlacement,
    required String? replyPrefix,
    required int quiet,
    required bool rootSucceeded,
  }) {
    if (rootSucceeded || asyncEntry.previousImage != null) {
      placeSlot(_formatOkReplies(replyPrefix, quiet));
      return;
    }
    final imageId = asyncEntry.pending.imageId;
    if (identical(
      registry.lookupPlacement(imageId, placementId),
      optimisticPlacement,
    )) {
      registry.removePlacement(imageId, placementId);
      if (!optimisticPlacement.isVirtual &&
          !optimisticPlacement.isRelative &&
          optimisticPlacement.zIndex == 0) {
        onClearPlacements?.call(
          imageId,
          placementId: placementId,
          directOnly: true,
        );
      }
    }
    if (explicitNumber > 0) {
      final restoredId = _imageNumberToId[explicitNumber];
      if (restoredId != null && registry.lookupImage(restoredId) != null) {
        _runWithReplySlot(placeSlot, () => _handlePlace(control, quiet));
        return;
      }
      final errPrefix = _resolveReplyPrefix(
        0,
        explicitNumber,
        placementId: placementId,
      );
      placeSlot(
        _formatErrorReplies(errPrefix, quiet, 'ENOENT:image not found'),
      );
      return;
    }
    placeSlot(
      _formatErrorReplies(replyPrefix, quiet, 'ENOENT:image not found'),
    );
  }

  KittyAnimationFrame? _lookupAnimationFrame(int imageId, int frameNumber) {
    final anim = registry.lookupAnimation(imageId);
    if (anim != null) {
      final idx = anim.indexOfFrame(frameNumber);
      return idx >= 0 ? anim.frames[idx] : null;
    }
    if (frameNumber == 1) {
      final root = registry.lookupImage(imageId);
      if (root != null) {
        return KittyAnimationFrame(frameNumber: 1, imageData: root);
      }
    }
    return null;
  }

  int _resolveNextFrameNumber(int imageId) {
    final anim = registry.lookupAnimation(imageId);
    if (anim == null || anim.frames.isEmpty) return 2;
    return anim.frames.last.frameNumber + 1;
  }

  void _handleAnimationFrame(
    Map<String, String> control,
    String dataPart,
    int quiet,
  ) {
    final pending = _obtainPendingUpload('f', control, quiet);
    final chunk = _bufferUploadChunk(pending, control, dataPart, quiet);
    if (chunk.isMore) return;
    _finalizeAnimationFrame(pending, chunk.effectiveQuiet);
  }

  bool _exceedsAnimationBudget({
    required int imageId,
    required int targetNum,
    required int projectedBytes,
    required KittyAnimationFrame? existingTarget,
  }) {
    final anim = registry.lookupAnimation(imageId);
    if (existingTarget == null) {
      final currentFrames = anim != null ? anim.frames.length : 1;
      if (currentFrames >= KittyImageRegistry.maxFramesPerImage) {
        return true;
      }
    }
    final existingBytes = existingTarget == null
        ? 0
        : existingTarget.imageData.rgbaPixels.length;
    final byteDelta = projectedBytes - existingBytes;
    if (byteDelta > 0 &&
        registry.totalAnimationBytes + byteDelta >
            KittyImageRegistry.maxAnimationBytes) {
      return true;
    }
    return false;
  }

  KittyImageData? _decodeAndBuildAnimationFrame({
    required KittyImageData root,
    required KittyAnimationFrame? existingTarget,
    required KittyAnimationFrame? baseFrame,
    required _PendingUpload pending,
    required _FrameUploadParams params,
    required int targetNum,
  }) {
    final decoded = pending.base64Decoder.finish();
    if (pending.medium == 'd') {
      final raw = pending.compressed ? _inflateZlibBytes(decoded) : decoded;
      return _buildAnimationFrameData(
        root: root,
        existingTarget: existingTarget,
        baseFrame: baseFrame,
        pending: pending,
        params: params,
        rawBytes: raw,
      );
    }
    if (pending.medium == 'f') {
      final payloadBytes = _readMediumBytes(
        pending.medium,
        decoded,
        dataOffset: pending.dataOffset,
        dataSize: pending.dataSize,
        unlink: false,
      );
      final raw = pending.compressed
          ? _inflateZlibBytes(payloadBytes)
          : payloadBytes;
      return _buildAnimationFrameData(
        root: root,
        existingTarget: existingTarget,
        baseFrame: baseFrame,
        pending: pending,
        params: params,
        rawBytes: raw,
      );
    }
    KittyImageData? built;
    _readMediumBytes(
      pending.medium,
      decoded,
      dataOffset: pending.dataOffset,
      dataSize: pending.dataSize,
      unlink: true,
      shouldUnlink: (payloadBytes) {
        final raw = pending.compressed
            ? _inflateZlibBytes(payloadBytes)
            : payloadBytes;
        final candidate = _buildAnimationFrameData(
          root: root,
          existingTarget: existingTarget,
          baseFrame: baseFrame,
          pending: pending,
          params: params,
          rawBytes: raw,
        );
        if (_exceedsAnimationBudget(
          imageId: pending.imageId,
          targetNum: targetNum,
          projectedBytes: candidate.rgbaPixels.length,
          existingTarget: existingTarget,
        )) {
          return false;
        }
        built = candidate;
        return true;
      },
    );
    return built;
  }

  static Uint8List _initFrameCanvas(
    KittyImageData root,
    KittyAnimationFrame? existingTarget,
    KittyAnimationFrame? baseFrame,
    int bgColor,
  ) {
    final template = baseFrame ?? existingTarget;
    if (template != null) {
      final rgba = template.imageData.toRgba32Bytes();
      final needed = root.pixelWidth * root.pixelHeight * 4;
      if (rgba == null || rgba.length < needed) {
        throw const _InvalidPayloadException();
      }
      return Uint8List.fromList(rgba.sublist(0, needed));
    }
    final canvas = Uint8List(root.pixelWidth * root.pixelHeight * 4);
    if (bgColor != 0) {
      final r = (bgColor >>> 24) & 0xFF;
      final g = (bgColor >>> 16) & 0xFF;
      final b = (bgColor >>> 8) & 0xFF;
      final a = bgColor & 0xFF;
      for (var i = 0; i < canvas.length; i += 4) {
        canvas[i] = r;
        canvas[i + 1] = g;
        canvas[i + 2] = b;
        canvas[i + 3] = a;
      }
    }
    return canvas;
  }

  static void _alphaBlendPixel(
    Uint8List src,
    int sOff,
    Uint8List dst,
    int dOff,
  ) {
    final sA = src[sOff + 3];
    if (sA == 0) return;
    if (sA == 255) {
      dst[dOff] = src[sOff];
      dst[dOff + 1] = src[sOff + 1];
      dst[dOff + 2] = src[sOff + 2];
      dst[dOff + 3] = 255;
      return;
    }
    final invA = 255 - sA;
    final effDstA = (dst[dOff + 3] * invA) ~/ 255;
    final outA = sA + effDstA;
    if (outA == 0) return;
    dst[dOff] = (src[sOff] * sA + dst[dOff] * effDstA) ~/ outA;
    dst[dOff + 1] = (src[sOff + 1] * sA + dst[dOff + 1] * effDstA) ~/ outA;
    dst[dOff + 2] = (src[sOff + 2] * sA + dst[dOff + 2] * effDstA) ~/ outA;
    dst[dOff + 3] = outA;
  }

  static void _blitFramePatch({
    required Uint8List canvas,
    required int canvasW,
    required int canvasH,
    required Uint8List patchRgba,
    required int patchW,
    required int patchH,
    required int dstX,
    required int dstY,
    required bool replace,
  }) {
    if (dstX < 0 || dstY < 0 || dstX >= canvasW || dstY >= canvasH) {
      throw const _InvalidPayloadException();
    }
    final copyW = math.min(patchW, canvasW - dstX);
    final copyH = math.min(patchH, canvasH - dstY);
    for (var row = 0; row < copyH; row++) {
      var sOff = row * patchW * 4;
      var dOff = ((dstY + row) * canvasW + dstX) * 4;
      for (var col = 0; col < copyW; col++, sOff += 4, dOff += 4) {
        if (replace) {
          canvas[dOff] = patchRgba[sOff];
          canvas[dOff + 1] = patchRgba[sOff + 1];
          canvas[dOff + 2] = patchRgba[sOff + 2];
          canvas[dOff + 3] = patchRgba[sOff + 3];
        } else {
          _alphaBlendPixel(patchRgba, sOff, canvas, dOff);
        }
      }
    }
  }

  KittyImageData _buildPngAnimationFrame(
    KittyImageData root,
    _PendingUpload pending,
    Uint8List rawBytes,
  ) {
    final (ihdrW, ihdrH) = _extractPngDimensions(rawBytes);
    if (!_isValidDimensions(ihdrW, ihdrH) ||
        ihdrW != root.pixelWidth ||
        ihdrH != root.pixelHeight) {
      throw const _InvalidPayloadException();
    }
    if ((pending.width > 0 && pending.width != ihdrW) ||
        (pending.height > 0 && pending.height != ihdrH)) {
      throw const _InvalidPayloadException();
    }
    return KittyImageData.fromPng(
      imageId: root.imageId,
      pixelWidth: ihdrW,
      pixelHeight: ihdrH,
      pngBytes: rawBytes,
      gridCols: root.gridCols,
      gridRows: root.gridRows,
      version: ++_frameVersionCounter,
    );
  }

  static Uint8List _decodeFramePatchRgba(
    int format,
    Uint8List rawBytes,
    int patchW,
    int patchH,
  ) {
    if (!_isValidDimensions(patchW, patchH)) {
      throw const _InvalidPayloadException();
    }
    if (format == KittyImageData.formatRgb24) {
      if (rawBytes.length < patchW * patchH * 3) {
        throw const _InvalidPayloadException();
      }
      return convertKittyRgb24ToRgba32(rawBytes, patchW * patchH);
    }
    if (format == KittyImageData.formatRgba32) {
      if (rawBytes.length < patchW * patchH * 4) {
        throw const _InvalidPayloadException();
      }
      return rawBytes;
    }
    throw const _InvalidPayloadException();
  }

  KittyImageData _buildAnimationFrameData({
    required KittyImageData root,
    required KittyAnimationFrame? existingTarget,
    required KittyAnimationFrame? baseFrame,
    required _PendingUpload pending,
    required _FrameUploadParams params,
    required Uint8List rawBytes,
  }) {
    final isFullPngFrame =
        pending.format == KittyImageData.formatPng &&
        rawBytes.isNotEmpty &&
        baseFrame == null &&
        (existingTarget == null || params.replace) &&
        params.dstX == 0 &&
        params.dstY == 0;
    if (isFullPngFrame) {
      return _buildPngAnimationFrame(root, pending, rawBytes);
    }

    final canvas = _initFrameCanvas(
      root,
      existingTarget,
      baseFrame,
      params.bgColor,
    );
    if (rawBytes.isNotEmpty) {
      final patchW = pending.width > 0 ? pending.width : root.pixelWidth;
      final patchH = pending.height > 0 ? pending.height : root.pixelHeight;
      final patchRgba = _decodeFramePatchRgba(
        pending.format,
        rawBytes,
        patchW,
        patchH,
      );
      _blitFramePatch(
        canvas: canvas,
        canvasW: root.pixelWidth,
        canvasH: root.pixelHeight,
        patchRgba: patchRgba,
        patchW: patchW,
        patchH: patchH,
        dstX: params.dstX,
        dstY: params.dstY,
        replace: params.replace,
      );
    }
    return KittyImageData(
      imageId: root.imageId,
      pixelWidth: root.pixelWidth,
      pixelHeight: root.pixelHeight,
      rgbaPixels: canvas,
      gridCols: root.gridCols,
      gridRows: root.gridRows,
      version: ++_frameVersionCounter,
      format: KittyImageData.formatRgba32,
    );
  }

  (int imageId, String? replyPrefix) _resolveAnimationFrameTarget(
    _PendingUpload pending,
  ) {
    if (registry.lookupImage(pending.imageId) != null ||
        pending.explicitNumber <= 0) {
      return (pending.imageId, pending.replyPrefix);
    }
    final mapped = _imageNumberToId[pending.explicitNumber] ?? 0;
    return (mapped, _resolveReplyPrefix(mapped, pending.explicitNumber));
  }

  void _finalizeAnimationFrame(
    _PendingUpload pending,
    int quiet, {
    bool allowDefer = true,
  }) {
    if (pending.validationError != null) {
      _replyError(pending.replyPrefix, quiet, pending.validationError!);
      return;
    }
    if (pending.overflowed) {
      _replyError(pending.replyPrefix, quiet, 'EFBIG:payload too large');
      return;
    }
    if (_materializeOrDeferRoot(
      pending.imageId,
      allowDefer: allowDefer,
      retry: () => _finalizeAnimationFrame(pending, quiet, allowDefer: false),
    )) {
      return;
    }
    final (targetImageId, replyPrefix) = _resolveAnimationFrameTarget(pending);
    final root = targetImageId > 0 ? registry.lookupImage(targetImageId) : null;
    if (root == null) {
      _replyError(replyPrefix, quiet, 'ENOENT:image not found');
      return;
    }
    final params =
        pending.frameParams ??
        const _FrameUploadParams(
          targetFrame: 0,
          baseFrame: 0,
          dstX: 0,
          dstY: 0,
          replace: false,
          bgColor: 0,
          gapMs: null,
        );
    final baseFrame = params.baseFrame > 0
        ? _lookupAnimationFrame(targetImageId, params.baseFrame)
        : null;
    if (params.baseFrame > 0 && baseFrame == null) {
      _replyError(replyPrefix, quiet, 'ENOENT:base frame not found');
      return;
    }
    final targetNum = params.targetFrame > 0
        ? params.targetFrame
        : _resolveNextFrameNumber(targetImageId);
    final existingTarget = _lookupAnimationFrame(targetImageId, targetNum);
    final precheckBytes = pending.format == 100
        ? 0
        : root.pixelWidth * root.pixelHeight * 4;
    if (_exceedsAnimationBudget(
      imageId: targetImageId,
      targetNum: targetNum,
      projectedBytes: precheckBytes,
      existingTarget: existingTarget,
    )) {
      _replyError(replyPrefix, quiet, 'EFBIG:animation frame limit exceeded');
      return;
    }

    try {
      final frameData = _decodeAndBuildAnimationFrame(
        root: root,
        existingTarget: existingTarget,
        baseFrame: baseFrame,
        pending: pending,
        params: params,
        targetNum: targetNum,
      );
      if (frameData == null) {
        _replyError(replyPrefix, quiet, 'EFBIG:animation frame limit exceeded');
        return;
      }
      final frame = KittyAnimationFrame(
        frameNumber: targetNum,
        imageData: frameData,
        gapMs: params.gapMs ?? existingTarget?.gapMs ?? 0,
      );
      if (!registry.registerAnimationFrame(targetImageId, frame)) {
        _replyError(replyPrefix, quiet, 'EFBIG:animation frame limit exceeded');
        return;
      }
      final okPrefix = replyPrefix != null ? '$replyPrefix,r=$targetNum' : null;
      _replyOk(okPrefix, quiet);
    } on Exception catch (e) {
      _replyPayloadError(replyPrefix, quiet, e);
    }
  }

  static ({KittyAnimationPlayback? playback, String? error})
  _parseAnimationState(String? raw) => switch (raw) {
    null || '0' => (playback: null, error: null),
    '1' => (playback: KittyAnimationPlayback.stopped, error: null),
    '2' => (playback: KittyAnimationPlayback.loading, error: null),
    '3' => (playback: KittyAnimationPlayback.running, error: null),
    _ => (playback: null, error: 'EINVAL:invalid animation state'),
  };

  static ({int? loopCount, String? error}) _parseAnimationLoops(String? raw) {
    if (raw == null) return (loopCount: null, error: null);
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < 0) {
      return (loopCount: null, error: 'EINVAL:invalid loop count');
    }
    if (parsed == 0) return (loopCount: null, error: null);
    return (loopCount: parsed - 1, error: null);
  }

  String? _validateControlFrameRefs(
    int imageId,
    int? currentFrameNumber,
    int? frameGapNumber,
  ) {
    if (currentFrameNumber != null &&
        _lookupAnimationFrame(imageId, currentFrameNumber) == null) {
      return 'ENOENT:frame not found';
    }
    if (frameGapNumber != null &&
        _lookupAnimationFrame(imageId, frameGapNumber) == null) {
      return 'ENOENT:frame not found';
    }
    return null;
  }

  void _handleAnimationControl(
    Map<String, String> control,
    int quiet, {
    bool allowDefer = true,
  }) {
    final explicitId = _parsePositiveId(control['i']);
    final explicitNumber = _parsePositiveId(control['I']);
    if (explicitId > 0 && explicitNumber > 0) {
      _replyError(
        _resolveReplyPrefix(explicitId, 0),
        quiet,
        'EINVAL:cannot specify both i and I',
      );
      return;
    }
    final imageId = _resolveTargetImageId(explicitId, explicitNumber);
    final replyPrefix = _resolveReplyPrefix(imageId, explicitNumber);
    if (_materializeOrDeferRoot(
      imageId,
      allowDefer: allowDefer,
      retry: () => _handleAnimationControl(control, quiet, allowDefer: false),
    )) {
      return;
    }
    if (imageId <= 0 || registry.lookupImage(imageId) == null) {
      _replyError(replyPrefix, quiet, 'ENOENT:image not found');
      return;
    }
    final stateResult = _parseAnimationState(control['s']);
    if (stateResult.error != null) {
      _replyError(replyPrefix, quiet, stateResult.error!);
      return;
    }
    final loopResult = _parseAnimationLoops(control['v']);
    if (loopResult.error != null) {
      _replyError(replyPrefix, quiet, loopResult.error!);
      return;
    }
    final frameGapMs = control.containsKey('z')
        ? _parseSignedInt32(control['z'])
        : null;
    final frameGapNumber =
        _parseOptionalPositiveInt(control['r']) ??
        (frameGapMs != null ? 1 : null);
    final currentFrameNumber = _parseOptionalPositiveInt(control['c']);
    final frameErr = _validateControlFrameRefs(
      imageId,
      currentFrameNumber,
      frameGapNumber,
    );
    if (frameErr != null) {
      _replyError(replyPrefix, quiet, frameErr);
      return;
    }
    registry.setAnimationPlayback(
      imageId,
      playback: stateResult.playback,
      loopCount: loopResult.loopCount,
      currentFrameNumber: currentFrameNumber,
      frameGapNumber: frameGapNumber,
      frameGapMs: frameGapMs,
    );
    _replyOk(replyPrefix, quiet);
  }

  static bool _isValidRgbaFrameData(KittyImageData data) {
    if (data.pixelWidth <= 0 || data.pixelHeight <= 0) return false;
    if (data.format == KittyImageData.formatRgba32) {
      return data.pixelWidth <=
          (data.rgbaPixels.length ~/ 4) ~/ data.pixelHeight;
    }
    if (data.format == KittyImageData.formatRgb24) {
      return data.pixelWidth <=
          (data.rgbaPixels.length ~/ 3) ~/ data.pixelHeight;
    }
    return false;
  }

  static ({
    int srcX,
    int srcY,
    int dstX,
    int dstY,
    int? width,
    int? height,
    bool replace,
    String? error,
  })
  _validateComposeParams(
    Map<String, String> control,
    KittyImageData srcData,
    KittyImageData dstData,
  ) {
    final compRaw = control['C'];
    if (compRaw != null && compRaw != '0' && compRaw != '1') {
      return (
        srcX: 0,
        srcY: 0,
        dstX: 0,
        dstY: 0,
        width: null,
        height: null,
        replace: false,
        error: 'EINVAL:invalid composition mode',
      );
    }
    if (_isNegativeInt(control['x']) ||
        _isNegativeInt(control['y']) ||
        _isNegativeInt(control['X']) ||
        _isNegativeInt(control['Y']) ||
        _isNegativeInt(control['w']) ||
        _isNegativeInt(control['h'])) {
      return (
        srcX: 0,
        srcY: 0,
        dstX: 0,
        dstY: 0,
        width: null,
        height: null,
        replace: false,
        error: 'EINVAL:invalid composition geometry',
      );
    }
    final srcX = _parseNonNegativeInt(control['X']);
    final srcY = _parseNonNegativeInt(control['Y']);
    final dstX = _parseNonNegativeInt(control['x']);
    final dstY = _parseNonNegativeInt(control['y']);
    final width = _parseOptionalPositiveInt(control['w']);
    final height = _parseOptionalPositiveInt(control['h']);
    final copyW = math.min(
      width ?? srcData.pixelWidth,
      math.min(srcData.pixelWidth - srcX, dstData.pixelWidth - dstX),
    );
    final copyH = math.min(
      height ?? srcData.pixelHeight,
      math.min(srcData.pixelHeight - srcY, dstData.pixelHeight - dstY),
    );
    if (!_isValidRgbaFrameData(srcData) ||
        !_isValidRgbaFrameData(dstData) ||
        copyW <= 0 ||
        copyH <= 0) {
      return (
        srcX: 0,
        srcY: 0,
        dstX: 0,
        dstY: 0,
        width: null,
        height: null,
        replace: false,
        error: 'EINVAL:invalid composition geometry',
      );
    }
    return (
      srcX: srcX,
      srcY: srcY,
      dstX: dstX,
      dstY: dstY,
      width: width,
      height: height,
      replace: compRaw == '1',
      error: null,
    );
  }

  void _handleAnimationCompose(
    Map<String, String> control,
    int quiet, {
    bool allowDefer = true,
  }) {
    final explicitId = _parsePositiveId(control['i']);
    final explicitNumber = _parsePositiveId(control['I']);
    if (explicitId > 0 && explicitNumber > 0) {
      _replyError(
        _resolveReplyPrefix(explicitId, 0),
        quiet,
        'EINVAL:cannot specify both i and I',
      );
      return;
    }
    final imageId = _resolveTargetImageId(explicitId, explicitNumber);
    final replyPrefix = _resolveReplyPrefix(imageId, explicitNumber);
    if (_materializeOrDeferRoot(
      imageId,
      allowDefer: allowDefer,
      retry: () => _handleAnimationCompose(control, quiet, allowDefer: false),
    )) {
      return;
    }
    if (imageId <= 0 || registry.lookupImage(imageId) == null) {
      _replyError(replyPrefix, quiet, 'ENOENT:image not found');
      return;
    }
    final srcFrameNum = _parsePositiveId(control['r']);
    final dstFrameNum = _parsePositiveId(control['c']);
    if (srcFrameNum == 0 || dstFrameNum == 0) {
      _replyError(replyPrefix, quiet, 'EINVAL:invalid frame number');
      return;
    }
    final srcFrame = _lookupAnimationFrame(imageId, srcFrameNum);
    final dstFrame = _lookupAnimationFrame(imageId, dstFrameNum);
    if (srcFrame == null || dstFrame == null) {
      _replyError(replyPrefix, quiet, 'ENOENT:frame not found');
      return;
    }
    final validated = _validateComposeParams(
      control,
      srcFrame.imageData,
      dstFrame.imageData,
    );
    if (validated.error != null) {
      _replyError(replyPrefix, quiet, validated.error!);
      return;
    }
    final ok = registry.composeAnimationFrame(
      imageId,
      sourceFrameNumber: srcFrameNum,
      destFrameNumber: dstFrameNum,
      srcX: validated.srcX,
      srcY: validated.srcY,
      dstX: validated.dstX,
      dstY: validated.dstY,
      width: validated.width,
      height: validated.height,
      replace: validated.replace,
    );
    if (!ok) {
      _replyError(replyPrefix, quiet, 'EFBIG:animation frame limit exceeded');
      return;
    }
    _replyOk(replyPrefix, quiet);
  }
}
