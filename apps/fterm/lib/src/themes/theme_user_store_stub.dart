import 'theme_user_store.dart';

/// Fallback stub factory returning [NoopThemeUserStore] when neither `dart:io`
/// nor `dart:js_interop` is available.
ThemeUserStore createPlatformThemeUserStore() => const NoopThemeUserStore();
