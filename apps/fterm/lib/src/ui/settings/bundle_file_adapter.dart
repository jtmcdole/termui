import 'dart:typed_data';

import 'bundle_file_adapter_stub.dart'
    if (dart.library.js_interop) 'bundle_file_adapter_web.dart'
    if (dart.library.io) 'bundle_file_adapter_io.dart'
    as impl;

/// Default maximum compressed `.fterm.zip` file size read from a file picker
/// (`32 MiB`).
const int kMaxPickedBundleBytes = 32 * 1024 * 1024;

/// Picked bundle file payload returned by [BundleFileAdapter.pickBundleBytes].
final class PickedBundleFile {
  /// Leaf filename chosen by the user.
  final String filename;

  /// Raw `.fterm.zip` bytes read within the size budget.
  final Uint8List bytes;

  /// Creates a [PickedBundleFile].
  const PickedBundleFile({required this.filename, required this.bytes});
}

/// Platform adapter for saving and picking `.fterm.zip` bundle files across
/// Desktop (`file_selector` + atomic private IO) and Web (Blob download +
/// `file_selector`).
abstract interface class BundleFileAdapter {
  /// Saves [bytes] as a `.fterm.zip` archive.
  ///
  /// Returns the destination path or filename, or `null` if the user canceled.
  /// When [restrictPermissions] is `true`, Desktop applies POSIX `0600` or
  /// Windows file-only ACLs without altering parent directory ACLs.
  Future<String?> saveBundleBytes({
    required String suggestedFilename,
    required Uint8List bytes,
    required bool restrictPermissions,
  });

  /// Prompts the user to select a `.fterm.zip` archive, streaming up to
  /// [maxBytes], or returns `null` if canceled.
  Future<PickedBundleFile?> pickBundleBytes({
    int maxBytes = kMaxPickedBundleBytes,
  });
}

/// Reads chunks from [openRead] up to [maxBytes], throwing [FormatException]
/// if the reported or actual byte count exceeds [maxBytes].
Future<Uint8List> readBoundedBundleStream({
  required String filename,
  required int? reportedLength,
  required Stream<Uint8List> Function() openRead,
  int maxBytes = kMaxPickedBundleBytes,
}) async {
  if (reportedLength != null && reportedLength > maxBytes) {
    throw FormatException(
      'Selected bundle "$filename" ($reportedLength bytes) exceeds the '
      '$maxBytes-byte limit.',
    );
  }
  final builder = BytesBuilder(copy: false);
  var total = 0;
  await for (final chunk in openRead()) {
    total += chunk.length;
    if (total > maxBytes) {
      throw FormatException(
        'Selected bundle "$filename" exceeds the $maxBytes-byte limit.',
      );
    }
    builder.add(chunk);
  }
  return builder.takeBytes();
}

/// Creates the platform [BundleFileAdapter] for the active runtime.
BundleFileAdapter createPlatformBundleFileAdapter() =>
    impl.createPlatformBundleFileAdapter();
