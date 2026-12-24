// matches windows-invalid filename characters and ascii control bytes
final RegExp _invalidFilenameChars = RegExp(r'[<>:"|?*\x00-\x1F\x7F]');

// matches windows reserved dos device names regardless of extension
final RegExp _windowsReservedStem = RegExp(
  r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$',
  caseSensitive: false,
);

/// Validates that [raw] is a safe single-segment child filename across POSIX
/// and Windows filesystems.
///
/// Rejects empty strings, `.` / `..`, leading or trailing dots, path
/// separators (`/` or `\`), control characters, NTFS/Windows forbidden
/// characters (`< > : " | ? *`), and Windows reserved device stems
/// (`CON`, `PRN`, `AUX`, `NUL`, `COM1`..`COM9`, `LPT1`..`LPT9`).
///
/// Returns the trimmed filename or throws [FormatException].
String validateSafeChildFilename(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed == '.' ||
      trimmed == '..' ||
      trimmed.startsWith('.') ||
      trimmed.endsWith('.') ||
      trimmed.contains('/') ||
      trimmed.contains(r'\') ||
      _invalidFilenameChars.hasMatch(trimmed)) {
    throw FormatException('Invalid filename: "$raw".');
  }
  final firstSegment = trimmed.split('.').first.trim();
  if (_windowsReservedStem.hasMatch(firstSegment)) {
    throw FormatException('Reserved filename stem: "$raw".');
  }
  return trimmed;
}

/// Validates and normalizes a relative bundle archive path to `/` separators
/// with no leading `/`, `\`, drive/colon prefix, control bytes, or `.`/`..`
/// traversal segments.
///
/// Returns the normalized relative path or throws [FormatException].
String normalizeSafeBundlePath(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.startsWith('/') || trimmed.startsWith(r'\')) {
    throw FormatException('Unsafe bundle path: "$raw".');
  }
  for (var i = 0; i < trimmed.length; i++) {
    final unit = trimmed.codeUnitAt(i);
    if (unit < 0x20 || unit == 0x3A /* ':' */ || unit == 0x7F) {
      throw FormatException('Bundle path contains invalid character: "$raw".');
    }
  }
  var normalized = trimmed.replaceAll(r'\', '/');
  while (normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  if (normalized.isEmpty) {
    throw FormatException('Bundle path resolves to root: "$raw".');
  }
  final segments = normalized.split('/');
  for (final seg in segments) {
    if (seg.isEmpty || seg == '.' || seg == '..') {
      throw FormatException('Unsafe bundle path segment in "$raw".');
    }
  }
  return segments.join('/');
}
