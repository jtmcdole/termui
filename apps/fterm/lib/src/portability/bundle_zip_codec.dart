import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../safe_filename.dart';
import '../shader_profile_store.dart';
import '../themes/theme_user_store.dart';
import 'bundle_manifest.dart';

/// Default total uncompressed byte budget for `.fterm.zip` decoding (`32 MiB`).
const int kDefaultMaxBundleUncompressedBytes = 32 * 1024 * 1024;

/// Default maximum entry count allowed inside a `.fterm.zip` archive.
const int kDefaultMaxBundleEntries = 512;

/// Maximum per-file byte size for `manifest.json` (`256 KiB`).
const int kMaxManifestJsonBytes = 256 * 1024;

/// Maximum per-file byte size for `settings.json` (`2 MiB`).
const int kMaxSettingsJsonBytes = 2 * 1024 * 1024;

/// Maximum per-file byte size for a bundled CA PEM certificate (`256 KiB`).
const int kMaxBundleCaCertBytes = 256 * 1024;

const Set<String> _allowedWallpaperExtensions = <String>{
  '.png',
  '.jpg',
  '.jpeg',
  '.webp',
};

/// Decoded and SHA-256-verified `.fterm.zip` archive payload.
final class DecodedBundleArchive {
  /// Validated `v1` manifest parsed from `manifest.json`.
  final BundleManifest manifest;

  /// Map of validated relative archive path -> raw uncompressed file bytes
  /// (excludes `manifest.json`).
  final Map<String, Uint8List> files;

  /// Creates a [DecodedBundleArchive].
  DecodedBundleArchive({
    required this.manifest,
    required Map<String, Uint8List> files,
  }) : files = Map<String, Uint8List>.unmodifiable(files);
}

/// Encodes [manifest] and [files] into a deterministic in-memory `.fterm.zip`
/// archive, verifying that every entry path conforms to the bundle allowlist.
///
/// Throws [FormatException] if any path violates the entry allowlist.
Uint8List encodeBundleZip({
  required BundleManifest manifest,
  required Map<String, Uint8List> files,
}) {
  final archive = Archive();
  final manifestBytes = Uint8List.fromList(
    utf8.encode(manifest.toPrettyJsonString()),
  );
  archive.addFile(ArchiveFile.bytes('manifest.json', manifestBytes));

  final sortedPaths = [...files.keys]..sort();
  for (final rawPath in sortedPaths) {
    final normalized = _validateAllowedBundleEntryPath(rawPath);
    if (normalized == 'manifest.json') {
      throw const FormatException(
        'files map must not include manifest.json directly.',
      );
    }
    archive.addFile(ArchiveFile.bytes(normalized, files[rawPath]!));
  }

  final encoded = ZipEncoder().encode(archive);
  return Uint8List.fromList(encoded);
}

/// Decodes and validates a `.fterm.zip` archive completely in memory across
/// Desktop and Web, enforcing:
/// - zero symlinks or hardlinks,
/// - strict relative entry allowlist (`manifest.json`, `settings.json`,
///   `shaders/<safe>`, `themes/user_themes.json`, `wallpaper/<safe>`,
///   `certs/<safe>.pem`),
/// - bounded streaming decompression (including `OutputMemoryStream.reserve()`
///   protection against spoofed ZIP headers) capped at [maxTotalBytes] and
///   per-category limits,
/// - strict `manifest.json` `version == 1` schema check,
/// - 1:1 SHA-256 and byte-length cross-check for every file.
///
/// Throws [FormatException] on any structural, path, budget, or digest error.
DecodedBundleArchive decodeBundleZip(
  Uint8List zipBytes, {
  int maxTotalBytes = kDefaultMaxBundleUncompressedBytes,
  int maxEntries = kDefaultMaxBundleEntries,
}) {
  if (zipBytes.isEmpty) {
    throw const FormatException('Bundle archive is empty.');
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeStream(
      InputMemoryStream(zipBytes),
      verify: true,
      throwOnError: true,
    );
  } on ArchiveException catch (error) {
    throw FormatException('Corrupt .fterm.zip archive: ${error.message}');
  } on Exception catch (error) {
    throw FormatException('Invalid .fterm.zip archive: $error');
  }

  final budget = _MemoryExtractionBudget(maxTotalBytes);
  final extracted = <String, Uint8List>{};
  final seenLowerPaths = <String>{};
  var entryCount = 0;

  for (final entry in archive) {
    entryCount += 1;
    if (entryCount > maxEntries) {
      throw FormatException(
        'Bundle archive exceeds maximum entry limit ($maxEntries).',
      );
    }
    _decodeSingleEntry(entry, budget, extracted, seenLowerPaths);
  }

  final rawManifestBytes = extracted.remove('manifest.json');
  if (rawManifestBytes == null) {
    throw const FormatException('Bundle archive is missing manifest.json.');
  }
  final String manifestText;
  try {
    manifestText = utf8.decode(rawManifestBytes, allowMalformed: false);
  } on FormatException catch (error) {
    throw FormatException('manifest.json is not valid UTF-8: ${error.message}');
  }
  final manifest = BundleManifest.decodeJsonString(manifestText);
  _verifyManifestEntries(manifest, extracted);
  return DecodedBundleArchive(manifest: manifest, files: extracted);
}

/// Computes lowercase hex SHA-256 digest of [bytes].
String sha256HexOf(Uint8List bytes) => '${sha256.convert(bytes)}'.toLowerCase();

void _decodeSingleEntry(
  ArchiveFile entry,
  _MemoryExtractionBudget budget,
  Map<String, Uint8List> extracted,
  Set<String> seenLowerPaths,
) {
  if (_isZipSymlink(entry) || entry.isHardLink) {
    throw FormatException(
      'Bundle archive contains forbidden link entry "${entry.name}".',
    );
  }
  if (!entry.isFile) {
    // Allow explicit directory entries only when their path is safe.
    final trimmed = entry.name.trim();
    if (trimmed.isNotEmpty && trimmed != '.' && trimmed != './') {
      normalizeSafeBundlePath(
        trimmed.startsWith('./') ? trimmed.substring(2) : trimmed,
      );
    }
    return;
  }
  final normalized = _validateAllowedBundleEntryPath(entry.name);
  if (!seenLowerPaths.add(normalized.toLowerCase())) {
    throw FormatException('Duplicate archive entry "$normalized".');
  }
  if (entry.size < 0) {
    throw FormatException('Negative archive entry size for "$normalized".');
  }
  final entryCap = _maxBytesForEntry(normalized);
  if (entry.size > entryCap) {
    throw FormatException(
      'Archive entry "$normalized" exceeds category cap ($entryCap bytes).',
    );
  }
  budget.checkRemaining(entry.size, normalized);

  final out = _BoundedMemoryOutputStream(
    budget: budget,
    entryMaxBytes: entryCap,
    label: normalized,
  );
  try {
    entry.writeContent(out, freeMemory: true);
  } on FormatException {
    rethrow;
  } on Exception catch (error) {
    throw FormatException('Failed decompressing "$normalized": $error');
  }
  extracted[normalized] = out.getBytes();
}

void _verifyManifestEntries(
  BundleManifest manifest,
  Map<String, Uint8List> extracted,
) {
  if (!extracted.containsKey('settings.json')) {
    throw const FormatException('Bundle archive is missing settings.json.');
  }
  for (final MapEntry(key: rawPath, value: spec) in manifest.entries.entries) {
    final path = _validateAllowedBundleEntryPath(rawPath);
    if (path != rawPath || path == 'manifest.json') {
      throw FormatException('Invalid manifest entry path "$rawPath".');
    }
    final bytes = extracted[path];
    if (bytes == null) {
      throw FormatException('Manifest entry "$path" is missing from archive.');
    }
    if (bytes.length != spec.bytes) {
      throw FormatException(
        'Byte length mismatch for "$path": manifest=${spec.bytes}, '
        'actual=${bytes.length}.',
      );
    }
    final actualSha = sha256HexOf(bytes);
    if (actualSha != spec.sha256.toLowerCase()) {
      throw FormatException('SHA-256 mismatch for "$path".');
    }
  }
  for (final path in extracted.keys) {
    if (!manifest.entries.containsKey(path)) {
      throw FormatException('Unmanifested archive entry "$path".');
    }
  }
}

bool _isZipSymlink(ArchiveFile entry) =>
    entry.isSymbolicLink || (entry.mode & 0xF000) == 0xA000;

String _validateAllowedBundleEntryPath(String rawName) {
  final stripped = rawName.trim().startsWith('./')
      ? rawName.trim().substring(2)
      : rawName.trim();
  final normalized = normalizeSafeBundlePath(stripped);
  if (normalized == 'manifest.json' ||
      normalized == 'settings.json' ||
      normalized == 'themes/user_themes.json') {
    return normalized;
  }
  final segments = normalized.split('/');
  if (segments.length != 2) {
    throw FormatException('Disallowed archive entry path "$rawName".');
  }
  final dir = segments[0];
  final child = validateSafeChildFilename(segments[1]);
  final ext = p.posix.extension(child).toLowerCase();
  final allowed = switch (dir) {
    'shaders' => isSupportedShaderFilename(child),
    'wallpaper' => _allowedWallpaperExtensions.contains(ext),
    'certs' => ext == '.pem',
    _ => false,
  };
  if (!allowed) {
    throw FormatException('Disallowed archive entry "$rawName".');
  }
  return '$dir/$child';
}

int _maxBytesForEntry(String normalized) {
  if (normalized == 'manifest.json') return kMaxManifestJsonBytes;
  if (normalized == 'settings.json') return kMaxSettingsJsonBytes;
  if (normalized == 'themes/user_themes.json') return maxThemeBundleBytes;
  if (normalized.startsWith('shaders/')) return maxShaderSourceBytes;
  if (normalized.startsWith('wallpaper/')) return maxWallpaperBytes;
  if (normalized.startsWith('certs/')) return kMaxBundleCaCertBytes;
  throw FormatException('Unknown archive entry category for "$normalized".');
}

final class _MemoryExtractionBudget {
  final int maxTotalBytes;
  int _usedBytes = 0;

  _MemoryExtractionBudget(this.maxTotalBytes);

  int get remaining => maxTotalBytes - _usedBytes;

  void checkRemaining(int requestedBytes, String label) {
    if (requestedBytes < 0 || _usedBytes + requestedBytes > maxTotalBytes) {
      throw FormatException(
        'Archive exceeds total uncompressed cap ($maxTotalBytes bytes) '
        'at "$label".',
      );
    }
  }

  void addWritten(int delta, String label) {
    _usedBytes += delta;
    if (_usedBytes > maxTotalBytes) {
      throw FormatException(
        'Archive decompression exceeded $maxTotalBytes bytes at "$label".',
      );
    }
  }
}

final class _BoundedMemoryOutputStream extends OutputMemoryStream {
  final _MemoryExtractionBudget budget;
  final int entryMaxBytes;
  final String label;
  int _entryWritten = 0;

  _BoundedMemoryOutputStream({
    required this.budget,
    required this.entryMaxBytes,
    required this.label,
  });

  @override
  void reserve(int size) {
    if (size < 0 || size > entryMaxBytes || size > budget.remaining) {
      throw FormatException(
        'Refusing spoofed ZIP allocation of $size bytes for "$label".',
      );
    }
    super.reserve(size);
  }

  @override
  void writeByte(int value) {
    _account(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final count = length ?? bytes.length;
    if (count <= 0) return;
    _account(count);
    super.writeBytes(bytes, length: count);
  }

  @override
  void writeStream(InputStream stream) {
    final count = stream.length;
    if (count > 0) _account(count);
    super.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    if (count > 0) _account(count);
    super.writeBackReference(distance, count);
  }

  void _account(int count) {
    _entryWritten += count;
    if (_entryWritten > entryMaxBytes) {
      throw FormatException(
        'Archive entry "$label" exceeded $entryMaxBytes bytes.',
      );
    }
    budget.addWritten(count, label);
  }
}
