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
/// [FontLoader] for the given runtime platform.
List<({String family, String assetPath})> resolveBundledFontsToLoad({
  TargetPlatform? platform,
  bool? isWeb,
}) => [
  ..._alwaysLoadedBundledFonts,
  if (shouldLoadBundledColorEmojiFont(platform: platform, isWeb: isWeb))
    _bundledColorEmojiFont,
];

/// Fallback monospace, symbol, and color emoji font families for the active
/// platform.
List<String> get castFallbackFontFamilies => resolveCastFallbackFontFamilies();

Future<void>? _loadFontsFuture;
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

Future<void> _registerBundledFonts() async {
  await [
    for (final (:family, :assetPath) in resolveBundledFontsToLoad())
      _loadSingleFont(family, assetPath),
  ].wait;
}

/// Registers bundled monospace `.ttf` assets once and awaits platform font readiness.
Future<void> loadCastFonts() async {
  ensureFtermLicensesRegistered();
  await (_loadFontsFuture ??= _registerBundledFonts());
  await waitForFontsToLoad();
}
