import 'package:path/path.dart' as p;

// matches windows-invalid filename characters and ascii control bytes
final RegExp _invalidFilenameChars = RegExp(r'[<>:"|?*\x00-\x1F\x7F]');

// matches ascii control bytes or colons (drive prefixes / NTFS ADS)
final RegExp _controlOrColonChars = RegExp(r'[:\x00-\x1F\x7F]');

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

/// Normalizes a relative bundle archive path to POSIX `/` separators using
/// `package:path` and verifies it stays strictly within the bundle root.
///
/// Rejects empty paths, absolute or drive/UNC-prefixed paths, ASCII control
/// bytes, colons, root references (`.`), and any path that escapes the root
/// via `..`.
///
/// Returns the normalized relative POSIX path or throws [FormatException].
String normalizeSafeBundlePath(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      p.windows.rootPrefix(trimmed).isNotEmpty ||
      _controlOrColonChars.hasMatch(trimmed)) {
    throw FormatException('Unsafe bundle path: "$raw".');
  }
  final normalized = p.posix.normalize(
    p.posix.joinAll(p.windows.split(trimmed)),
  );
  if (!p.posix.isWithin('root', p.posix.join('root', normalized))) {
    throw FormatException('Bundle path escapes root: "$raw".');
  }
  return normalized;
}
