// TODO(#657): Extract `_bundledLicenseAssets` and `ensureFtermLicensesRegistered`
// into a dedicated license registration module; this file has grown beyond
// fonts to also register `fterm` and `iTerm2-Color-Schemes` licenses.

import 'package:flutter/foundation.dart'
    show
        LicenseEntry,
        LicenseEntryWithLineBreaks,
        LicenseRegistry,
        TargetPlatform,
        defaultTargetPlatform,
        kIsWeb;
import 'package:flutter/services.dart';
import 'package:termui_flutter/termui_flutter.dart';

/// Primary monospace font family bundled with `fterm`.
const String castPrimaryFontFamily = 'Cascadia Mono';

const String _mesloFontFamily = 'MesloLGS NF';

/// Bundled monospace font families selectable as primary terminal fonts.
const List<String> bundledSelectableFontFamilies = <String>[
  castPrimaryFontFamily,
  _mesloFontFamily,
];

/// Returns the canonical bundled font family name matching [family]
/// case-insensitively, or `null` when [family] is not a bundled selectable font.
String? matchBundledFontFamily(String family) {
  final lower = family.toLowerCase();
  for (final bundled in bundledSelectableFontFamilies) {
    if (bundled.toLowerCase() == lower) return bundled;
  }
  return null;
}

const String _symbolsNerdFontFamily = 'Symbols Nerd Font Mono';
const String _notoColorEmojiFontFamily = 'Noto Color Emoji';
const String _segoeUiEmojiFontFamily = 'Segoe UI Emoji';
const String _appleColorEmojiFontFamily = 'Apple Color Emoji';

const List<String> _notoFallbackFontFamilies = <String>[
  _mesloFontFamily,
  _symbolsNerdFontFamily,
  _notoColorEmojiFontFamily,
];

const List<String> _windowsFallbackFontFamilies = <String>[
  _mesloFontFamily,
  _symbolsNerdFontFamily,
  _segoeUiEmojiFontFamily,
];

const List<String> _appleFallbackFontFamilies = <String>[
  _mesloFontFamily,
  _symbolsNerdFontFamily,
  _appleColorEmojiFontFamily,
];

const List<({String family, String assetPath})> _alwaysLoadedBundledFonts = [
  (family: castPrimaryFontFamily, assetPath: 'fonts/CascadiaMonoPL.ttf'),
  (family: _mesloFontFamily, assetPath: 'fonts/MesloLGS_NF_Regular.ttf'),
  (
    family: _symbolsNerdFontFamily,
    assetPath: 'fonts/SymbolsNerdFontMono-Regular.ttf',
  ),
];

const ({String family, String assetPath}) _bundledColorEmojiFont = (
  family: _notoColorEmojiFontFamily,
  assetPath: 'fonts/NotoColorEmoji-COLRv1.ttf',
);

const List<({List<String> packages, String assetPath})> _bundledLicenseAssets =
    [
      (packages: ['fterm'], assetPath: 'LICENSE'),
      (
        packages: [castPrimaryFontFamily],
        assetPath: 'fonts/OFL-CascadiaMonoPL.txt',
      ),
      (packages: [_mesloFontFamily], assetPath: 'fonts/LICENSE-MesloLGS.txt'),
      (
        packages: [_symbolsNerdFontFamily],
        assetPath: 'fonts/LICENSE-SymbolsNerdFont.txt',
      ),
      (
        packages: [_notoColorEmojiFontFamily],
        assetPath: 'fonts/OFL-NotoColorEmoji.txt',
      ),
      (
        packages: ['iTerm2-Color-Schemes'],
        assetPath: 'assets/themes/LICENSE-iterm2-themes.txt',
      ),
    ];

/// Returns whether the target runtime should load the bundled COLRv1
/// `Noto Color Emoji` asset instead of relying on an OS-native color emoji font.
///
/// Windows DirectWrite and Apple CoreText match emoji codepoints against
/// `NotoColorEmoji-COLRv1.ttf`'s `cmap` table (blocking native `Segoe UI Emoji`
/// / `Apple Color Emoji` fallback) and then fail to rasterize its COLRv1-only
/// paint graphs with 0-byte `glyf` outlines, producing blank glyphs.
bool shouldLoadBundledColorEmojiFont({TargetPlatform? platform, bool? isWeb}) =>
    resolveCastFallbackFontFamilies(
      platform: platform,
      isWeb: isWeb,
    ).contains(_notoColorEmojiFontFamily);

/// Resolves the ordered fallback font families for the given runtime platform.
///
/// Uses bundled `Noto Color Emoji` on Web and Linux/Android/Fuchsia, native
/// `Segoe UI Emoji` on Windows, and native `Apple Color Emoji` on macOS/iOS.
List<String> resolveCastFallbackFontFamilies({
  TargetPlatform? platform,
  bool? isWeb,
}) {
  if (isWeb ?? kIsWeb) return _notoFallbackFontFamilies;
  return switch (platform ?? defaultTargetPlatform) {
    TargetPlatform.windows => _windowsFallbackFontFamilies,
    TargetPlatform.macOS || TargetPlatform.iOS => _appleFallbackFontFamilies,
    TargetPlatform.linux ||
    TargetPlatform.android ||
    TargetPlatform.fuchsia => _notoFallbackFontFamilies,
  };
}

/// Returns the bundled `(family, assetPath)` font assets to register via
/// [FontLoader] for the given runtime platform (including manifest fonts,
/// needed under headless `flutter_tester`).
List<({String family, String assetPath})> resolveBundledFontsToLoad({
  TargetPlatform? platform,
  bool? isWeb,
}) => [
  ..._alwaysLoadedBundledFonts,
  ...resolveRuntimeOnlyBundledFontsToLoad(platform: platform, isWeb: isWeb),
];

/// Returns bundled `(family, assetPath)` font assets omitted from
/// `FontManifest.json` that must be registered at runtime via [FontLoader].
///
/// The primary monospace and Nerd Font families (`Cascadia Mono`, `MesloLGS NF`,
/// `Symbols Nerd Font Mono`) are declared in `pubspec.yaml` and loaded on
/// demand by Flutter's engine from `FontManifest.json`, so production desktop
/// and web launches only need to load `NotoColorEmoji-COLRv1.ttf` on platforms
/// that lack native COLR/CBDT emoji fallback (Linux, Android, Fuchsia, Web).
List<({String family, String assetPath})> resolveRuntimeOnlyBundledFontsToLoad({
  TargetPlatform? platform,
  bool? isWeb,
}) => [
  if (shouldLoadBundledColorEmojiFont(platform: platform, isWeb: isWeb))
    _bundledColorEmojiFont,
];

/// Fallback monospace, symbol, and color emoji font families for the active
/// platform.
List<String> get castFallbackFontFamilies => resolveCastFallbackFontFamilies();

/// Resolves the fallback font chain for a terminal pane using [primaryFamily],
/// placing [castPrimaryFontFamily] ahead of Nerd Font and emoji fallbacks when
/// [primaryFamily] differs from [castPrimaryFontFamily] and deduplicating
/// [primaryFamily].
List<String> resolveCastFontFallbackChain(
  String primaryFamily, {
  TargetPlatform? platform,
  bool? isWeb,
}) {
  final baseFallback = resolveCastFallbackFontFamilies(
    platform: platform,
    isWeb: isWeb,
  );
  final normalizedPrimary = primaryFamily.trim();
  return List<String>.unmodifiable(<String>[
    if (normalizedPrimary.isNotEmpty &&
        normalizedPrimary != castPrimaryFontFamily)
      castPrimaryFontFamily,
    for (final family in baseFallback)
      if (family != normalizedPrimary) family,
  ]);
}

final Map<String, Future<void>> _loadedFontFutures = <String, Future<void>>{};
bool _bundledLicensesRegistered = false;

Future<String?> _tryLoadAssetText(String assetPath) async {
  try {
    return await rootBundle.loadString(assetPath);
  } on Object {
    return null;
  }
}

Stream<LicenseEntry> _loadBundledLicenseEntries() async* {
  for (final (:packages, :assetPath) in _bundledLicenseAssets) {
    final text = await _tryLoadAssetText(assetPath);
    if (text == null || text.trim().isEmpty) continue;
    yield LicenseEntryWithLineBreaks(packages, text);
  }
}

/// Registers first-party (`fterm`) and bundled font licenses once in [LicenseRegistry].
void ensureFtermLicensesRegistered() {
  if (_bundledLicensesRegistered) return;
  _bundledLicensesRegistered = true;
  LicenseRegistry.addLicense(_loadBundledLicenseEntries);
}

Future<void> _loadSingleFont(String family, String assetPath) async {
  final loader = FontLoader(family)..addFont(rootBundle.load(assetPath));
  await loader.load();
}

Future<void> _loadSingleFontOnce(String family, String assetPath) {
  final key = '$family|$assetPath';
  return _loadedFontFutures.putIfAbsent(key, () async {
    try {
      await _loadSingleFont(family, assetPath);
    } on Object {
      final _ = _loadedFontFutures.remove(key);
      rethrow;
    }
  });
}

Future<void> _registerFonts(
  List<({String family, String assetPath})> fonts,
) async {
  if (fonts.isEmpty) return;
  await [
    for (final (:family, :assetPath) in fonts)
      _loadSingleFontOnce(family, assetPath),
  ].wait;
}

/// Registers all bundled `.ttf` assets once per isolate (for `flutter_tester`
/// runs that do not auto-load `FontManifest.json`) and awaits platform font
/// readiness.
///
/// Memoizes per `(family, assetPath)` so bundled widget shards never re-parse
/// the 5.7 MB TTF set while still loading optional platform-conditional fonts
/// (such as `NotoColorEmoji-COLRv1.ttf`) if requested later in the same isolate.
Future<void> loadCastFonts() async {
  ensureFtermLicensesRegistered();
  await _registerFonts(resolveBundledFontsToLoad());
  await waitForFontsToLoad();
}

/// Registers only runtime-only font assets omitted from `FontManifest.json`
/// (`NotoColorEmoji-COLRv1.ttf` on Linux/Web/Android) without re-reading the
/// 5.9 MB of manifest-declared monospace and Nerd Font `.ttf` files on startup.
Future<void> loadRuntimeOnlyCastFonts({
  TargetPlatform? platform,
  bool? isWeb,
}) async {
  ensureFtermLicensesRegistered();
  final fonts = resolveRuntimeOnlyBundledFontsToLoad(
    platform: platform,
    isWeb: isWeb,
  );
  await _registerFonts(fonts);
  await waitForFontsToLoad();
}
