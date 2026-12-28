import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:termui/termui.dart' show KittyImageData;

/// Thrown when an inflated Kitty payload exceeds the configured byte limit.
final class KittyPayloadTooLargeException implements Exception {
  /// Creates a [KittyPayloadTooLargeException].
  const KittyPayloadTooLargeException();
}

/// Bounded [ByteConversionSinkBase] that accumulates inflated bytes up to
/// [maxBytes] and throws [KittyPayloadTooLargeException] on overflow.
final class KittyBoundedByteSink extends ByteConversionSinkBase {
  /// Maximum number of bytes accepted before throwing.
  final int maxBytes;
  final BytesBuilder _builder = BytesBuilder(copy: false);

  /// Creates a [KittyBoundedByteSink] capped at [maxBytes].
  KittyBoundedByteSink(this.maxBytes);

  @override
  void add(List<int> chunk) {
    if (_builder.length + chunk.length > maxBytes) {
      _builder.clear();
      throw const KittyPayloadTooLargeException();
    }
    _builder.add(chunk);
  }

  @override
  void close() {}

  /// Returns the accumulated bytes and resets the internal builder.
  Uint8List takeBytes() => _builder.takeBytes();
}

/// Inflates [compressed] using [decoder] while enforcing [maxBytes].
///
/// Rethrows [KittyPayloadTooLargeException] when output exceeds [maxBytes],
/// and returns `null` for malformed compressed input.
Uint8List? inflateKittyZlibBounded(
  Uint8List compressed, {
  required int maxBytes,
  required Converter<List<int>, List<int>> decoder,
}) {
  final sink = KittyBoundedByteSink(maxBytes);
  try {
    final chunked = decoder.startChunkedConversion(sink);
    chunked.add(compressed);
    chunked.close();
  } on KittyPayloadTooLargeException {
    rethrow;
  } on Object {
    return null;
  }
  return sink.takeBytes();
}

/// Expands [totalPixels] packed RGB24 pixels into RGBA32 with opaque alpha.
Uint8List convertKittyRgb24ToRgba32(Uint8List rgb, int totalPixels) =>
    KittyImageData.expandRgb24ToRgba32(rgb, totalPixels);

/// Returns whether a Kitty `t=t`/`t=s` slice of [fileSize] with [offset] and
/// optional [size] falls within `[minBytes, maxBytes]`.
bool kittyMediumSliceFitsBounds(
  int fileSize, {
  required int offset,
  required int? size,
  required int minBytes,
  required int maxBytes,
}) {
  if (fileSize < 0 || offset < 0 || offset > fileSize) return false;
  if (size != null && size < 0) return false;
  final available = fileSize - offset;
  final effectiveSize = (size != null && size > 0) ? size : available;
  final readLen = math.min(effectiveSize, available);
  return readLen >= minBytes && readLen <= maxBytes;
}

/// Result of synchronously opening and unlinking a POSIX `t=s` shared-memory
/// object before handing its descriptor to the background media worker.
sealed class PreopenedKittyShmResult {
  /// Creates a [PreopenedKittyShmResult].
  const PreopenedKittyShmResult();
}

/// Successfully opened and unlinked the shared-memory object at [fd].
///
/// The caller owns [fd] and must close it via `readPreopenedPlatformKittyShm`,
/// `readPreopenedPosixFdToNative`, or `closePreopenedPlatformKittyShm`.
final class PreopenedKittyShmOk extends PreopenedKittyShmResult {
  /// Open POSIX file descriptor referring to the unlinked shm inode.
  final int fd;

  /// Creates a successful pre-open result owning [fd].
  const PreopenedKittyShmOk(this.fd);
}

/// Opening or validating the shared-memory object failed with [error].
final class PreopenedKittyShmError extends PreopenedKittyShmResult {
  /// Failure reason returned by validation or POSIX open.
  final KittyMediumReadResult error;

  /// Creates a failed pre-open result carrying [error].
  const PreopenedKittyShmError(this.error);
}

/// The current platform does not perform synchronous POSIX `t=s` pre-opening.
final class PreopenedKittyShmSkipped extends PreopenedKittyShmResult {
  /// Creates a skipped pre-open result.
  const PreopenedKittyShmSkipped();
}

/// Result of reading a local Kitty Graphics Protocol medium (`t=t`, `t=s`, or `t=f`).
sealed class KittyMediumReadResult {
  /// Creates a [KittyMediumReadResult].
  const KittyMediumReadResult();
}

/// Successfully read payload bytes from the local medium.
final class KittyMediumReadOk extends KittyMediumReadResult {
  /// Raw bytes read from the temp file or shared-memory object.
  final Uint8List bytes;

  /// Creates a successful read result with [bytes].
  const KittyMediumReadOk(this.bytes);
}

/// The referenced file or shared-memory object does not exist.
final class KittyMediumReadNotFound extends KittyMediumReadResult {
  /// Creates a not-found read result.
  const KittyMediumReadNotFound();
}

/// The referenced payload exceeds the allowed size limit.
final class KittyMediumReadTooLarge extends KittyMediumReadResult {
  /// Creates a payload-too-large read result.
  const KittyMediumReadTooLarge();
}

/// The path/name is invalid, unsafe, or cannot be read.
final class KittyMediumReadInvalid extends KittyMediumReadResult {
  /// Creates an invalid-payload read result.
  const KittyMediumReadInvalid();
}

/// The transmission medium is unsupported on this platform.
final class KittyMediumReadUnsupported extends KittyMediumReadResult {
  /// Creates an unsupported-medium read result.
  const KittyMediumReadUnsupported();
}

/// The queued asynchronous read was cancelled (e.g. superseded or reset) before
/// the worker read the payload.
final class KittyMediumReadCancelled extends KittyMediumReadResult {
  /// Creates a cancelled read result.
  const KittyMediumReadCancelled();
}

const List<String> _blockedShmPrefixes = [
  'sem.',
  'org.chromium.',
  'org.mozilla.',
  'com.google.chrome.',
  'pulse-shm-',
  'pipewire-',
  'jack_',
  'postgresql.',
  'wayland-',
  'xshmfence-',
  'mesa_shader_cache',
  'snap.',
  'flatpak-',
];

/// Returns whether a decoded POSIX shared-memory object name (`t=s`) is safe
/// to open for Kitty Graphics Protocol transmission.
///
/// Rejects path separators, NUL bytes, hidden names (leading `.`), POSIX
/// semaphores (`sem.*`), and well-known browser/audio/display/database IPC
/// namespaces while remaining compatible with Kitty clients (`icat-*`,
/// `peng-*`, `kitty-*`, `tty-graphics-protocol*`, etc.).
bool isAllowedKittyShmName(String decoded) {
  final clean = decoded.startsWith('/') ? decoded.substring(1) : decoded;
  if (clean.isEmpty ||
      clean.startsWith('.') ||
      clean.contains('/') ||
      clean.contains(r'\') ||
      clean.contains('\x00') ||
      clean == '..') {
    return false;
  }
  final lower = clean.toLowerCase();
  for (final prefix in _blockedShmPrefixes) {
    if (lower.startsWith(prefix)) return false;
  }
  return true;
}

/// Validates [decoded] as a safe Kitty `t=s` shared-memory object name and
/// returns the normalized leaf name without a leading `/`, or `null` when
/// rejected.
String? normalizeKittyShmLeafName(String decoded) {
  if (!isAllowedKittyShmName(decoded)) return null;
  return decoded.startsWith('/') ? decoded.substring(1) : decoded;
}
