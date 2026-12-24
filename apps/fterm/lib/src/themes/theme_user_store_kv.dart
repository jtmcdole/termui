import 'dart:convert';
import 'dart:typed_data';

import 'theme_catalog_models.dart';
import 'theme_user_store.dart';

/// Pure-Dart key-value [ThemeUserStore] backed by injectable `read`/`write`
/// callbacks (used by Web `localStorage` and Dart VM unit tests).
///
/// Persists all imported user themes as a single `v1` JSON bundle under
/// [storageKey] while enforcing [maxUserThemeEntries] and a UTF-8 byte cap of
/// [maxBytes] (defaulting to [maxWebUserThemesBytes], `256 KiB`).
final class KeyValueThemeUserStore implements MergeableThemeUserStore {
  final String? Function(String key) _read;
  final void Function(String key, String value) _write;

  /// Storage key used when reading and writing the serialized JSON bundle.
  final String storageKey;

  /// Maximum permitted UTF-8 byte length for the serialized JSON bundle.
  final int maxBytes;

  /// Creates a [KeyValueThemeUserStore] backed by `read` and `write`.
  KeyValueThemeUserStore({
    required this._read,
    required this._write,
    this.storageKey = userThemesWebStorageKey,
    this.maxBytes = maxWebUserThemesBytes,
  }) : assert(maxBytes > 0, 'maxBytes must be positive.');

  @override
  String? get themesDirectoryPath => null;

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<ThemeUserLoadResult> loadUserThemes() async => _loadUserThemesSync();

  ThemeUserLoadResult _loadUserThemesSync() {
    final String? raw;
    try {
      raw = _read(storageKey);
    } on Object catch (error) {
      return ThemeUserLoadResult(
        entries: const <ThemeCatalogEntry>[],
        warnings: <String>['Failed to read persisted user themes: $error'],
        degraded: true,
      );
    }
    if (raw == null || raw.trim().isEmpty) {
      return const ThemeUserLoadResult.empty();
    }
    final ParsedThemeBundle parsed;
    try {
      parsed = parseThemeBundleJson(
        raw,
        source: .user,
        canDelete: true,
        maxEntries: maxUserThemeEntries + 1,
      );
    } on FormatException catch (error) {
      return ThemeUserLoadResult(
        entries: const <ThemeCatalogEntry>[],
        warnings: <String>[
          'Failed to parse persisted user themes: ${error.message}',
        ],
        degraded: true,
      );
    }
    if (parsed.entries.length <= maxUserThemeEntries) {
      return ThemeUserLoadResult(
        entries: parsed.entries,
        warnings: parsed.warnings,
      );
    }
    return ThemeUserLoadResult(
      entries: parsed.entries.sublist(0, maxUserThemeEntries),
      warnings: <String>[
        ...parsed.warnings,
        'Truncated persisted user themes to $maxUserThemeEntries entries.',
      ],
    );
  }

  List<ThemeCatalogEntry> _readExistingEntriesForMutation() {
    final raw = _read(storageKey);
    if (raw == null || raw.trim().isEmpty) {
      return const <ThemeCatalogEntry>[];
    }
    final ParsedThemeBundle parsed;
    try {
      parsed = parseThemeBundleJson(
        raw,
        source: .user,
        canDelete: true,
        maxEntries: maxUserThemeEntries + 1,
      );
    } on FormatException catch (error) {
      throw FormatException(
        'Persisted user themes in "$storageKey" are corrupted '
        '(${error.message}); clear or repair "$storageKey" before modifying '
        'user themes.',
      );
    }
    return parsed.entries.length <= maxUserThemeEntries
        ? parsed.entries
        : parsed.entries.sublist(0, maxUserThemeEntries);
  }

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async {
    final imported = parseImportedUserThemeBytes(
      filename,
      bytes,
      jsonBundleCanDelete: true,
      maxJsonEntries: maxUserThemeEntries + 1,
    );
    final existing = _readExistingEntriesForMutation();
    final merged = <String, ThemeCatalogEntry>{
      for (final entry in existing) entry.id: entry,
      for (final entry in imported) entry.id: entry,
    };
    if (merged.length > maxUserThemeEntries) {
      throw ThemeStoreQuotaException(
        'User theme count (${merged.length}) exceeds the '
        '$maxUserThemeEntries-theme limit.',
      );
    }
    _persistEntries(merged.values);
    return List<ThemeCatalogEntry>.unmodifiable(imported);
  }

  @override
  Future<int> mergeUserThemes(List<ThemeCatalogEntry> entries) async {
    if (entries.isEmpty) return 0;
    final existing = _readExistingEntriesForMutation();
    final merged = <String, ThemeCatalogEntry>{
      for (final entry in existing) entry.id: entry,
      for (final entry in entries) entry.id: entry,
    };
    if (merged.length > maxUserThemeEntries) {
      throw ThemeStoreQuotaException(
        'User theme count (${merged.length}) exceeds the '
        '$maxUserThemeEntries-theme limit.',
      );
    }
    _persistEntries(merged.values);
    return entries.length;
  }

  @override
  Future<bool> deleteUserTheme(String id) async {
    final existing = _readExistingEntriesForMutation();
    final remaining = <ThemeCatalogEntry>[
      for (final entry in existing)
        if (entry.id != id) entry,
    ];
    if (remaining.length == existing.length) {
      return false;
    }
    _persistEntries(remaining);
    return true;
  }

  @override
  Stream<ThemeDirectoryChange> watchChanges() =>
      const Stream<ThemeDirectoryChange>.empty();

  @override
  void dispose() {}

  void _persistEntries(Iterable<ThemeCatalogEntry> entries) {
    final payload = encodeThemeBundleJson(entries: entries);
    final byteLength = utf8.encode(payload).length;
    if (byteLength > maxBytes) {
      throw ThemeStoreQuotaException(
        'Persisted user themes exceed the $maxBytes-byte storage quota '
        '($byteLength bytes).',
        byteLength: byteLength,
        maxBytes: maxBytes,
      );
    }
    try {
      _write(storageKey, payload);
    } on ThemeStoreQuotaException {
      rethrow;
    } on Object catch (error) {
      if (_isQuotaError(error)) {
        throw ThemeStoreQuotaException(
          'Storage quota exceeded while saving user themes.',
          byteLength: byteLength,
          maxBytes: maxBytes,
        );
      }
      rethrow;
    }
  }

  static bool _isQuotaError(Object error) {
    final lower = '$error'.toLowerCase();
    return lower.contains('quotaexceeded') ||
        lower.contains('quota_exceeded') ||
        lower.contains('quota exceeded') ||
        lower.contains('ns_error_dom_quota_reached');
  }
}
