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
/// Delegates read error degradation (such as privacy-mode `SecurityError`) and
/// `QuotaExceededError` translation (including `byteLength` and `maxBytes`) to
/// [KeyValueThemeUserStore], while propagating write errors rather than
/// silently discarding failed imports or deletes.
final class WebThemeUserStore implements ThemeUserStore {
  late final KeyValueThemeUserStore _delegate;

  /// Creates a [WebThemeUserStore] persisting under [storageKey] with a UTF-8
  /// byte budget of [maxBytes].
  WebThemeUserStore({
    String storageKey = userThemesWebStorageKey,
    int maxBytes = maxWebUserThemesBytes,
  }) {
    _delegate = KeyValueThemeUserStore(
      read: (key) => web.window.localStorage.getItem(key),
      write: (key, value) => web.window.localStorage.setItem(key, value),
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
}
