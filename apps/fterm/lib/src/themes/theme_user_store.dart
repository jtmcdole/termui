import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:path/path.dart' as p;

import 'ghostty_theme_parser.dart';
import 'theme_catalog_models.dart';
import 'theme_user_store_stub.dart'
    if (dart.library.js_interop) 'theme_user_store_web.dart'
    if (dart.library.io) 'theme_user_store_io.dart'
    as impl;

export 'theme_catalog_models.dart' show maxUserThemeEntries;

/// Maximum permitted byte size for a single loose Ghostty-format theme file
/// (`16 KiB`).
const int maxLooseThemeBytes = 16 * 1024;

/// Maximum number of loose Ghostty-format theme files loaded from the desktop
/// themes directory.
const int maxLooseThemeFiles = 256;

/// Maximum permitted byte size for a single user JSON theme bundle (`2 MiB`).
const int maxThemeBundleBytes = 2 * 1024 * 1024;

/// Maximum UTF-8 byte budget for persisted Web `localStorage` user themes
/// (`256 KiB`).
const int maxWebUserThemesBytes = 256 * 1024;

/// Default debounce window used when coalescing rapid theme directory edits.
const Duration defaultThemeWatchDebounce = Duration(milliseconds: 150);

/// Web `localStorage` key used to persist user-imported themes.
const String userThemesWebStorageKey = 'fterm.user_themes.v1';

/// Recognized loose Ghostty-format theme filename extensions (lowercase, with
/// leading dot).
const Set<String> knownLooseThemeExtensions = <String>{
  '.ghostty',
  '.theme',
  '.conf',
};

/// Recognized user theme filename extensions (loose Ghostty files plus `v1`
/// JSON catalog bundles).
const Set<String> knownUserThemeExtensions = <String>{
  ...knownLooseThemeExtensions,
  '.json',
};

/// Matches a conventional alphanumeric file extension (such as `.txt`, `.md`,
/// `.png`, `.yaml`, `.7z`, or `.mp4`) containing at least one ASCII letter.
///
/// Dotted theme names like `Hopscotch.256`, `Rothko — No. 4`, or
/// `🇺🇸 U.S. Navy` have digits-only or whitespace-containing suffixes after
/// their last dot, so they remain eligible as extensionless Ghostty themes.
final RegExp _alphanumericFileExtensionPattern = RegExp(
  r'^\.(?=.*[a-z])[a-z0-9]+$',
);

/// Returns `true` when [baseName] is a non-dotfile theme filename whose suffix
/// after the last `.` is either empty, listed in [allowedExtensions], or not a
/// conventional alphanumeric file extension (allowing dotted theme names like
/// `Hopscotch.256` or `🇺🇸 U.S. Navy` while rejecting `.txt`, `.md`, `.png`,
/// and Windows-invalid trailing-dot names like `theme.`).
bool isSupportedThemeFilename(
  String baseName, {
  required Set<String> allowedExtensions,
}) {
  if (baseName.isEmpty || baseName.startsWith('.')) return false;
  final dotIndex = baseName.lastIndexOf('.');
  if (dotIndex <= 0) return true;
  final ext = baseName.substring(dotIndex).toLowerCase();
  if (allowedExtensions.contains(ext)) return true;
  return ext != '.' && !_alphanumericFileExtensionPattern.hasMatch(ext);
}

/// Strips a recognized extension in [knownExtensions] from [baseName], leaving
/// dotted theme names such as `Hopscotch.256` or `🇺🇸 U.S. Navy` intact.
String stripKnownThemeExtension(
  String baseName, {
  Set<String> knownExtensions = knownLooseThemeExtensions,
}) {
  final dotIndex = baseName.lastIndexOf('.');
  if (dotIndex > 0) {
    final ext = baseName.substring(dotIndex).toLowerCase();
    if (knownExtensions.contains(ext)) {
      return baseName.substring(0, dotIndex);
    }
  }
  return baseName;
}

/// Returns `true` when [filename] has a `.json` extension under POSIX filename
/// semantics (rejecting dotfiles like `".json"` or `".hidden.json"` while
/// handling colons and Windows fake paths consistently on Web and desktop).
bool isJsonThemeImportFilename(String filename) {
  final baseName = p.posix.basename(filename.trim().replaceAll(r'\', '/'));
  if (baseName.startsWith('.')) return false;
  return p.posix.extension(baseName).toLowerCase() == '.json';
}

/// Validates and parses raw UTF-8 user theme bytes imported from [filename].
///
/// Enforces [isSupportedThemeFilename] across [knownUserThemeExtensions],
/// per-format size limits ([maxThemeBundleBytes] for `.json` bundles and
/// [maxLooseThemeBytes] for loose Ghostty themes), UTF-8 decoding, and format
/// parsing.
List<ThemeCatalogEntry> parseImportedUserThemeBytes(
  String filename,
  Uint8List bytes, {
  required bool jsonBundleCanDelete,
  int? maxJsonEntries,
}) {
  final trimmed = filename.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Theme filename must not be empty.');
  }
  final baseName = p.posix.basename(trimmed.replaceAll(r'\', '/'));
  if (!isSupportedThemeFilename(
    baseName,
    allowedExtensions: knownUserThemeExtensions,
  )) {
    throw FormatException('Unsupported theme filename extension: "$filename".');
  }
  final isJson = isJsonThemeImportFilename(baseName);
  final maxBytes = isJson ? maxThemeBundleBytes : maxLooseThemeBytes;
  if (bytes.length > maxBytes) {
    throw ThemeStoreQuotaException(
      isJson
          ? 'Theme bundle "$baseName" (${bytes.length} bytes) exceeds the '
                '$maxBytes-byte limit.'
          : 'Theme file "$baseName" (${bytes.length} bytes) exceeds the '
                '$maxBytes-byte limit.',
      byteLength: bytes.length,
      maxBytes: maxBytes,
    );
  }
  final content = utf8.decode(bytes);
  if (isJson) {
    final parsed = parseThemeBundleJson(
      content,
      source: .user,
      canDelete: jsonBundleCanDelete,
      maxEntries: maxJsonEntries,
    );
    if (parsed.entries.isEmpty) {
      throw const ThemeParseException('Theme bundle contains no valid themes.');
    }
    return parsed.entries;
  }
  final stem = stripKnownThemeExtension(
    baseName,
    knownExtensions: knownUserThemeExtensions,
  ).trim();
  final displayName = stem.isEmpty ? 'Custom Theme' : stem;
  final id = 'user:${normalizeThemeSlug(displayName)}';
  final theme = GhosttyThemeParser.parse(content, id: id, name: displayName);
  return <ThemeCatalogEntry>[
    ThemeCatalogEntry.fromTheme(theme: theme, source: .user, canDelete: true),
  ];
}

/// Debounced notification emitted when one or more custom theme files in the
/// user's themes directory change.
final class ThemeDirectoryChange {
  /// Sorted, deduplicated paths or keys of affected theme files.
  final List<String> paths;

  /// UTC timestamp when this debounced change batch was emitted.
  final DateTime timestamp;

  /// Creates an immutable [ThemeDirectoryChange] event.
  ThemeDirectoryChange({required List<String> paths, DateTime? timestamp})
    : paths = List<String>.unmodifiable(paths),
      timestamp = (timestamp ?? clock.now()).toUtc();
}

/// Typed error thrown when persisting a user theme exceeds the configured
/// storage or file-size quota.
final class ThemeStoreQuotaException implements Exception {
  /// Human-readable description of the quota violation.
  final String message;

  /// Actual payload size in bytes, when known.
  final int? byteLength;

  /// Maximum permitted payload size in bytes, when known.
  final int? maxBytes;

  /// Creates a [ThemeStoreQuotaException].
  const ThemeStoreQuotaException(
    this.message, {
    this.byteLength,
    this.maxBytes,
  });

  @override
  String toString() => 'ThemeStoreQuotaException: $message';
}

/// Result returned when scanning or loading user-supplied themes.
final class ThemeUserLoadResult {
  /// Validated user theme entries ready for insertion into the catalog.
  final List<ThemeCatalogEntry> entries;

  /// Non-fatal warnings describing skipped, malformed, or capped files.
  final List<String> warnings;

  /// Whether the backing user theme storage could not be read cleanly (for
  /// example a browser `SecurityError`, corrupt KV payload, or invalid root
  /// directory) and the catalog should enter `ThemeCatalogDegraded`.
  final bool degraded;

  /// Creates an immutable [ThemeUserLoadResult].
  ThemeUserLoadResult({
    required List<ThemeCatalogEntry> entries,
    List<String> warnings = const <String>[],
    this.degraded = false,
  }) : entries = List<ThemeCatalogEntry>.unmodifiable(entries),
       warnings = List<String>.unmodifiable(warnings);

  /// Creates an empty [ThemeUserLoadResult].
  const ThemeUserLoadResult.empty()
    : entries = const <ThemeCatalogEntry>[],
      warnings = const <String>[],
      degraded = false;
}

/// Platform seam for loading, importing, deleting, and watching user-supplied
/// terminal color themes.
abstract interface class ThemeUserStore {
  /// Absolute path to the desktop themes directory, or `null` on platforms
  /// without a local filesystem themes folder (such as Web or test no-ops).
  String? get themesDirectoryPath;

  /// Ensures the backing themes directory exists and passes safety validation
  /// (for example rejecting symlinks or non-directory paths on desktop).
  ///
  /// No-op on platforms without a local filesystem themes folder.
  Future<void> ensureDirectory();

  /// Loads all valid user themes from persistent storage.
  Future<ThemeUserLoadResult> loadUserThemes();

  /// Imports raw UTF-8 bytes from a Ghostty theme file or `v1` JSON bundle and
  /// returns the newly persisted [ThemeCatalogEntry] records.
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  );

  /// Deletes the user theme with canonical [id], returning `true` when an
  /// entry or backing file was removed.
  Future<bool> deleteUserTheme(String id);

  /// Lazily watches persistent user theme storage for external modifications.
  Stream<ThemeDirectoryChange> watchChanges();

  /// Releases any active file-system watcher, timer, or stream resources.
  void dispose();
}

/// Optional extension interface implemented by [ThemeUserStore] backends that
/// support non-destructive store-aware merging of user theme bundle entries
/// without duplicating unrelated loose theme files.
abstract interface class MergeableThemeUserStore implements ThemeUserStore {
  /// Merges [entries] non-destructively into persisted user theme storage
  /// without duplicating unrelated loose theme files, returning the count of
  /// merged entries.
  Future<int> mergeUserThemes(List<ThemeCatalogEntry> entries);
}

/// Inert [ThemeUserStore] implementation used in tests and unsupported
/// environments.
final class NoopThemeUserStore implements MergeableThemeUserStore {
  /// Creates a [NoopThemeUserStore].
  const NoopThemeUserStore();

  @override
  String? get themesDirectoryPath => null;

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<ThemeUserLoadResult> loadUserThemes() async =>
      const ThemeUserLoadResult.empty();

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async => const <ThemeCatalogEntry>[];

  @override
  Future<int> mergeUserThemes(List<ThemeCatalogEntry> entries) async => 0;

  @override
  Future<bool> deleteUserTheme(String id) async => false;

  @override
  Stream<ThemeDirectoryChange> watchChanges() =>
      const Stream<ThemeDirectoryChange>.empty();

  @override
  void dispose() {}
}

/// Creates the platform-appropriate [ThemeUserStore] for the active runtime.
ThemeUserStore createPlatformThemeUserStore() =>
    impl.createPlatformThemeUserStore();
