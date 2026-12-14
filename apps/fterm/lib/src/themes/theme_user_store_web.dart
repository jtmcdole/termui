import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'theme_catalog_models.dart';
import 'theme_user_store.dart';
import 'theme_user_store_kv.dart';

/// Creates the Web `window.localStorage`-backed [ThemeUserStore].
ThemeUserStore createPlatformThemeUserStore() => WebThemeUserStore();

/// Browser `window.localStorage`-backed [ThemeUserStore] wrapping
/// [KeyValueThemeUserStore].
///
/// Translates `QuotaExceededError` writes into [ThemeStoreQuotaException] and
/// degrades gracefully when privacy-mode `SecurityError` blocks storage access.
final class WebThemeUserStore implements ThemeUserStore {
  late final KeyValueThemeUserStore _delegate;

  /// Creates a [WebThemeUserStore] persisting under [storageKey] with a UTF-8
  /// byte budget of [maxBytes].
  WebThemeUserStore({
    String storageKey = userThemesWebStorageKey,
    int maxBytes = maxWebUserThemesBytes,
  }) {
    _delegate = KeyValueThemeUserStore(
      read: _safeGetItem,
      write: (key, value) => _safeSetItem(key, value, maxBytes: maxBytes),
      storageKey: storageKey,
      maxBytes: maxBytes,
    );
  }

  @override
  String? get themesDirectoryPath => _delegate.themesDirectoryPath;

  @override
  Future<ThemeUserLoadResult> loadUserThemes() => _delegate.loadUserThemes();

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) => _delegate.importThemeBytes(filename, bytes);

  @override
  Future<bool> deleteUserTheme(String id) => _delegate.deleteUserTheme(id);

  @override
  Stream<ThemeDirectoryChange> watchChanges() => _delegate.watchChanges();

  @override
  void dispose() => _delegate.dispose();

  static String? _safeGetItem(String key) {
    try {
      return web.window.localStorage.getItem(key);
    } on Object {
      // Gracefully degrade on browser privacy-mode SecurityError or disabled
      // storage.
      return null;
    }
  }

  static void _safeSetItem(String key, String value, {required int maxBytes}) {
    try {
      web.window.localStorage.setItem(key, value);
    } on Object catch (error) {
      if (_isQuotaExceededError(error)) {
        throw ThemeStoreQuotaException(
          'Browser localStorage quota exceeded while saving user themes.',
          maxBytes: maxBytes,
        );
      }
      if (_isSecurityError(error)) {
        // Gracefully degrade in restricted browser privacy modes.
        return;
      }
      rethrow;
    }
  }

  static bool _isQuotaExceededError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('quotaexceeded') ||
        lower.contains('quota_exceeded') ||
        lower.contains('quota exceeded') ||
        lower.contains('ns_error_dom_quota_reached');
  }

  static bool _isSecurityError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('securityerror') ||
        lower.contains('security_err') ||
        lower.contains('access is denied');
  }
}
