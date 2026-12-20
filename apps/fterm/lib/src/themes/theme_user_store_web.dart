import 'package:web/web.dart' as web;

import 'theme_user_store.dart';
import 'theme_user_store_kv.dart';

/// Creates the Web `window.localStorage`-backed [ThemeUserStore].
///
/// Accesses `web.window.localStorage` lazily inside the read/write callbacks so
/// privacy-mode `SecurityError` exceptions are handled by
/// [KeyValueThemeUserStore] rather than throwing during startup.
ThemeUserStore createPlatformThemeUserStore({
  String storageKey = userThemesWebStorageKey,
  int maxBytes = maxWebUserThemesBytes,
}) => KeyValueThemeUserStore(
  read: (key) => web.window.localStorage.getItem(key),
  write: (key, value) => web.window.localStorage.setItem(key, value),
  storageKey: storageKey,
  maxBytes: maxBytes,
);
