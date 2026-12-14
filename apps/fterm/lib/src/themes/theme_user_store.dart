import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';

import 'theme_catalog_models.dart';
import 'theme_user_store_stub.dart'
    if (dart.library.js_interop) 'theme_user_store_web.dart'
    if (dart.library.io) 'theme_user_store_io.dart'
    as impl;

/// Maximum permitted byte size for a single loose Ghostty-format theme file
/// (`16 KiB`).
const int maxLooseThemeBytes = 16 * 1024;

/// Maximum number of loose Ghostty-format theme files loaded from the desktop
/// themes directory.
const int maxLooseThemeFiles = 256;

/// Maximum permitted byte size for a single user JSON theme bundle (`2 MiB`).
const int maxThemeBundleBytes = 2 * 1024 * 1024;

/// Maximum total number of user-supplied theme entries loaded across all loose
/// files and bundles.
const int maxUserThemeEntries = 2000;

/// Maximum UTF-8 byte budget for persisted Web `localStorage` user themes
/// (`256 KiB`).
const int maxWebUserThemesBytes = 256 * 1024;

/// Default debounce window used when coalescing rapid theme directory edits.
const Duration defaultThemeWatchDebounce = Duration(milliseconds: 150);

/// Web `localStorage` key used to persist user-imported themes.
const String userThemesWebStorageKey = 'fterm.user_themes.v1';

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

  /// Creates an immutable [ThemeUserLoadResult].
  ThemeUserLoadResult({
    required List<ThemeCatalogEntry> entries,
    List<String> warnings = const <String>[],
  }) : entries = List<ThemeCatalogEntry>.unmodifiable(entries),
       warnings = List<String>.unmodifiable(warnings);

  /// Creates an empty [ThemeUserLoadResult].
  const ThemeUserLoadResult.empty()
    : entries = const <ThemeCatalogEntry>[],
      warnings = const <String>[];
}

/// Platform seam for loading, importing, deleting, and watching user-supplied
/// terminal color themes.
abstract interface class ThemeUserStore {
  /// Absolute path to the desktop themes directory, or `null` on platforms
  /// without a local filesystem themes folder (such as Web or test no-ops).
  String? get themesDirectoryPath;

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

/// Inert [ThemeUserStore] implementation used in tests and unsupported
/// environments.
final class NoopThemeUserStore implements ThemeUserStore {
  /// Creates a [NoopThemeUserStore].
  const NoopThemeUserStore();

  @override
  String? get themesDirectoryPath => null;

  @override
  Future<ThemeUserLoadResult> loadUserThemes() async =>
      const ThemeUserLoadResult.empty();

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async => const <ThemeCatalogEntry>[];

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
