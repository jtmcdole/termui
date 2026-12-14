import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'ghostty_theme_parser.dart';
import 'theme_catalog_models.dart';
import 'theme_user_store.dart';

/// Pure-Dart key-value [ThemeUserStore] backed by injectable `read`/`write`
/// callbacks (used by Web `localStorage` and Dart VM unit tests).
///
/// Persists all imported user themes as a single `v1` JSON bundle under
/// [storageKey] while enforcing [maxUserThemeEntries] and a UTF-8 byte cap of
/// [maxBytes] (defaulting to [maxWebUserThemesBytes], `256 KiB`).
final class KeyValueThemeUserStore implements ThemeUserStore {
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
  Future<ThemeUserLoadResult> loadUserThemes() async {
    final String? raw;
    try {
      raw = _read(storageKey);
    } on Object catch (error) {
      return ThemeUserLoadResult(
        entries: const <ThemeCatalogEntry>[],
        warnings: <String>['Failed to read persisted user themes: $error'],
      );
    }
    if (raw == null || raw.trim().isEmpty) {
      return const ThemeUserLoadResult.empty();
    }
    final ParsedThemeBundle parsed;
    try {
      parsed = parseThemeBundleJson(
        raw,
        source: FtermThemeSource.user,
        canDelete: true,
        maxEntries: maxUserThemeEntries + 1,
      );
    } on FormatException catch (error) {
      return ThemeUserLoadResult(
        entries: const <ThemeCatalogEntry>[],
        warnings: <String>[
          'Failed to parse persisted user themes: ${error.message}',
        ],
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

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async {
    final trimmedName = filename.trim();
    if (trimmedName.isEmpty) {
      throw const FormatException('Theme filename must not be empty.');
    }
    final imported = _parseImportedBytes(trimmedName, bytes);
    final existing = await _loadExistingEntriesForMutation();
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
    _persistEntries(merged.values.toList(growable: false));
    return List<ThemeCatalogEntry>.unmodifiable(imported);
  }

  @override
  Future<bool> deleteUserTheme(String id) async {
    final existing = await _loadExistingEntriesForMutation();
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

  Future<List<ThemeCatalogEntry>> _loadExistingEntriesForMutation() async {
    final loaded = await loadUserThemes();
    return loaded.entries;
  }

  List<ThemeCatalogEntry> _parseImportedBytes(
    String filename,
    Uint8List bytes,
  ) {
    final baseName = p.basename(filename);
    final isJson = p.extension(baseName).toLowerCase() == '.json';
    if (isJson) {
      if (bytes.length > maxThemeBundleBytes) {
        throw ThemeStoreQuotaException(
          'Theme bundle "$baseName" (${bytes.length} bytes) exceeds the '
          '$maxThemeBundleBytes-byte limit.',
          byteLength: bytes.length,
          maxBytes: maxThemeBundleBytes,
        );
      }
      final content = utf8.decode(bytes);
      final parsed = parseThemeBundleJson(
        content,
        source: FtermThemeSource.user,
        canDelete: true,
        maxEntries: maxUserThemeEntries + 1,
      );
      if (parsed.entries.isEmpty) {
        throw const ThemeParseException(
          'Theme bundle contains no valid themes.',
        );
      }
      return parsed.entries;
    }
    if (bytes.length > maxLooseThemeBytes) {
      throw ThemeStoreQuotaException(
        'Theme file "$baseName" (${bytes.length} bytes) exceeds the '
        '$maxLooseThemeBytes-byte limit.',
        byteLength: bytes.length,
        maxBytes: maxLooseThemeBytes,
      );
    }
    final content = utf8.decode(bytes);
    final stem = _stripLooseThemeExtension(baseName);
    final displayName = stem.isEmpty ? 'Custom Theme' : stem;
    final id = 'user:${normalizeThemeSlug(displayName)}';
    final theme = GhosttyThemeParser.parse(content, id: id, name: displayName);
    return <ThemeCatalogEntry>[
      ThemeCatalogEntry.fromTheme(
        theme: theme,
        source: FtermThemeSource.user,
        canDelete: true,
      ),
    ];
  }

  void _persistEntries(List<ThemeCatalogEntry> entries) {
    final payload = jsonEncode(<String, Object?>{
      'schemaVersion': 1,
      'themes': <Map<String, Object?>>[
        for (final entry in entries) entry.toBundleJson(),
      ],
    });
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

  static String _stripLooseThemeExtension(String baseName) {
    final ext = p.extension(baseName).toLowerCase();
    if (ext == '.ghostty' || ext == '.theme' || ext == '.conf') {
      return baseName.substring(0, baseName.length - ext.length).trim();
    }
    return baseName.trim();
  }

  static bool _isQuotaError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('quotaexceeded') ||
        lower.contains('quota_exceeded') ||
        lower.contains('quota exceeded') ||
        lower.contains('ns_error_dom_quota_reached');
  }
}
