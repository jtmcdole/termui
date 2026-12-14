import 'dart:convert';
import 'dart:math' as math;

import 'package:termui/termui.dart'
    show Color, TerminalBrightness, TerminalColorTheme, TerminalContrast;

/// Origin of a [ThemeCatalogEntry] in `fterm`.
enum FtermThemeSource {
  /// Core preset defined in `packages/termui`.
  builtIn('built_in', 'Built-in'),

  /// Curated theme bundled from `iTerm2-Color-Schemes`.
  bundled('bundled', 'Curated'),

  /// User-supplied theme loaded from disk or browser storage.
  user('user', 'User');

  /// Canonical JSON and Automation API wire identifier.
  final String wireName;

  /// Human-readable UI label.
  final String displayLabel;

  const FtermThemeSource(this.wireName, this.displayLabel);

  /// Parses [raw] from its [wireName], returning [fallback] if unrecognized.
  static FtermThemeSource fromWireName(
    Object? raw, {
    FtermThemeSource fallback = FtermThemeSource.bundled,
  }) => switch (raw) {
    'built_in' || 'builtIn' => FtermThemeSource.builtIn,
    'bundled' => FtermThemeSource.bundled,
    'user' => FtermThemeSource.user,
    _ => fallback,
  };
}

/// Perceptual visual bucket assigned to a terminal color theme in OKLab.
enum ThemeVisualGroup {
  /// WCAG AAA high-contrast palettes (`fg/bg >= 12` and min ANSI `1..6 >= 7`).
  highContrast('high_contrast', 'High Contrast'),

  /// Low-chroma neutral gray, black, or white backgrounds.
  neutral('neutral', 'Neutral'),

  /// Blue and slate chromatic backgrounds.
  coolBlue('cool_blue', 'Cool Blue'),

  /// Purple, violet, and plum chromatic backgrounds.
  purpleViolet('purple_violet', 'Purple & Violet'),

  /// Green, forest, and teal chromatic backgrounds.
  greenTeal('green_teal', 'Green & Teal'),

  /// Warm sepia, brown, amber, and earthy backgrounds.
  warmEarth('warm_earth', 'Warm & Earth');

  /// Canonical JSON and Automation API wire identifier.
  final String wireName;

  /// Human-readable UI group label.
  final String displayLabel;

  const ThemeVisualGroup(this.wireName, this.displayLabel);

  /// Parses [raw] from its [wireName], returning `null` if unrecognized.
  static ThemeVisualGroup? tryFromWireName(Object? raw) => switch (raw) {
    'high_contrast' || 'highContrast' => ThemeVisualGroup.highContrast,
    'neutral' => ThemeVisualGroup.neutral,
    'cool_blue' || 'coolBlue' => ThemeVisualGroup.coolBlue,
    'purple_violet' || 'purpleViolet' => ThemeVisualGroup.purpleViolet,
    'green_teal' || 'greenTeal' => ThemeVisualGroup.greenTeal,
    'warm_earth' || 'warmEarth' => ThemeVisualGroup.warmEarth,
    _ => null,
  };
}

/// Sort order used in the `fterm` Settings theme picker.
enum ThemeSortMode {
  /// Group entries by [ThemeVisualGroup].
  visualGroups('visual_groups', 'Visual'),

  /// Sort entries by OKLab distance to the active theme.
  similar('similar', 'Similar'),

  /// Sort entries alphabetically by display name.
  alphabetical('alphabetical', 'A-Z');

  /// Canonical persistence wire identifier.
  final String wireName;

  /// Short UI chip label.
  final String displayLabel;

  const ThemeSortMode(this.wireName, this.displayLabel);

  /// Parses [raw] from its [wireName], falling back to [visualGroups].
  static ThemeSortMode fromWireName(Object? raw) => switch (raw) {
    'visual_groups' || 'visualGroups' => ThemeSortMode.visualGroups,
    'similar' => ThemeSortMode.similar,
    'alphabetical' => ThemeSortMode.alphabetical,
    _ => ThemeSortMode.visualGroups,
  };
}

/// Cartesian 5-float OKLab signature `(bgL, bgA, bgB, accentA, accentB)`.
final class ThemeOklabSignature {
  /// Background OKLab lightness (`0.0..1.0`).
  final double bgL;

  /// Background OKLab green-red axis (`a`).
  final double bgA;

  /// Background OKLab blue-yellow axis (`b`).
  final double bgB;

  /// Highest-chroma ANSI `1..6` accent OKLab `a`.
  final double accentA;

  /// Highest-chroma ANSI `1..6` accent OKLab `b`.
  final double accentB;

  /// Creates an immutable [ThemeOklabSignature].
  const ThemeOklabSignature({
    required this.bgL,
    required this.bgA,
    required this.bgB,
    required this.accentA,
    required this.accentB,
  });

  /// Computes the OKLab signature for [theme].
  factory ThemeOklabSignature.fromTheme(TerminalColorTheme theme) {
    final bg = TerminalContrast.srgbToOklab(theme.background);
    var bestA = 0.0;
    var bestB = 0.0;
    var bestChromaSq = -1.0;
    for (var i = 1; i <= 6; i++) {
      final lab = TerminalContrast.srgbToOklab(theme.ansi[i]);
      final chromaSq = lab.a * lab.a + lab.b * lab.b;
      if (chromaSq > bestChromaSq) {
        bestChromaSq = chromaSq;
        bestA = lab.a;
        bestB = lab.b;
      }
    }
    return ThemeOklabSignature(
      bgL: bg.l,
      bgA: bg.a,
      bgB: bg.b,
      accentA: bestA,
      accentB: bestB,
    );
  }

  /// Background OKLab chroma `sqrt(bgA^2 + bgB^2)`.
  double get bgChroma => math.sqrt(bgA * bgA + bgB * bgB);

  /// Background OKLab hue angle in degrees `[0, 360)`.
  double get bgHueDegrees {
    final deg = math.atan2(bgB, bgA) * (180.0 / math.pi);
    final normalized = deg < 0 ? deg + 360.0 : deg;
    return normalized >= 360.0 ? 0.0 : normalized;
  }

  /// Serializes this signature as a 5-element JSON number list rounded to 4 decimals.
  List<double> toJsonList() => <double>[
    _round4(bgL),
    _round4(bgA),
    _round4(bgB),
    _round4(accentA),
    _round4(accentB),
  ];

  /// Parses a 5-element JSON number list, returning `null` if invalid.
  static ThemeOklabSignature? tryFromJsonList(Object? raw) {
    if (raw is! List<Object?> || raw.length != 5) return null;
    final vals = <double>[];
    for (final item in raw) {
      if (item is! num || !item.isFinite) return null;
      vals.add(item.toDouble());
    }
    if (vals[0] < -0.01 || vals[0] > 1.01) return null;
    for (var i = 1; i < 5; i++) {
      if (vals[i] < -1.0 || vals[i] > 1.0) return null;
    }
    return ThemeOklabSignature(
      bgL: vals[0],
      bgA: vals[1],
      bgB: vals[2],
      accentA: vals[3],
      accentB: vals[4],
    );
  }

  static double _round4(double v) => (v * 10000.0).round() / 10000.0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ThemeOklabSignature &&
          other.bgL == bgL &&
          other.bgA == bgA &&
          other.bgB == bgB &&
          other.accentA == accentA &&
          other.accentB == accentB;

  @override
  int get hashCode => Object.hash(bgL, bgA, bgB, accentA, accentB);
}

/// Default OKLab background chroma threshold below which non-high-contrast
/// themes classify as [ThemeVisualGroup.neutral].
///
/// Empirically tuned against the curated catalog so near-achromatic presets
/// (`termui_dark` at chroma `0.0167`, `termui_light` at `0.0034`) stay
/// `neutral` while tinted themes (`Nord`, `TokyoNight`, `Terafox`, `Iceberg`)
/// populate their respective chromatic groups.
const double defaultNeutralChromaCutoff = 0.018;

/// Computes dimensionless weighted Cartesian OKLab distance squared between [a]
/// and [b] for "Similar to active" and future "Match Wallpaper" ranking.
double oklabDistanceSquared(ThemeOklabSignature a, ThemeOklabSignature b) {
  final dL = a.bgL - b.bgL;
  final dA = a.bgA - b.bgA;
  final dB = a.bgB - b.bgB;
  final dAccA = a.accentA - b.accentA;
  final dAccB = a.accentB - b.accentB;
  return 2.5 * dL * dL +
      2.0 * (dA * dA + dB * dB) +
      0.5 * (dAccA * dAccA + dAccB * dAccB);
}

/// Classifies [theme] into a [ThemeVisualGroup] using [signature].
ThemeVisualGroup classifyVisualGroup(
  TerminalColorTheme theme,
  ThemeOklabSignature signature, {
  double neutralChromaCutoff = defaultNeutralChromaCutoff,
}) {
  if (_isHighContrastTheme(theme)) return ThemeVisualGroup.highContrast;
  if (signature.bgChroma < neutralChromaCutoff) return ThemeVisualGroup.neutral;
  final hue = signature.bgHueDegrees;
  if (hue >= 120.0 && hue < 215.0) return ThemeVisualGroup.greenTeal;
  if (hue >= 215.0 && hue < 290.0) return ThemeVisualGroup.coolBlue;
  if (hue >= 290.0 && hue < 345.0) return ThemeVisualGroup.purpleViolet;
  return ThemeVisualGroup.warmEarth;
}

bool _isHighContrastTheme(TerminalColorTheme theme) {
  final fgRatio = TerminalContrast.contrastRatio(
    theme.foreground,
    theme.background,
  );
  if (fgRatio < 12.0) return false;
  for (var i = 1; i <= 6; i++) {
    if (TerminalContrast.contrastRatio(theme.ansi[i], theme.background) < 7.0) {
      return false;
    }
  }
  return true;
}

/// Legacy built-in IDs hidden from `fterm`'s picker and migrated to MIT upstream
/// equivalents in `curated_themes.json`.
const Map<String, String> legacyThemeIdAliases = <String, String>{
  'catppuccin_mocha': 'iterm2:catppuccin_mocha',
  'gruvbox_dark': 'iterm2:gruvbox_dark',
};

/// Resolves [rawId] through [legacyThemeIdAliases], returning the canonical ID.
String canonicalizeThemeId(String rawId) =>
    legacyThemeIdAliases[rawId] ?? rawId;

/// Core built-in presets retained in `fterm` (not pulled from `iTerm2-Color-Schemes`).
const List<TerminalColorTheme> coreFtermBuiltInThemes = <TerminalColorTheme>[
  TerminalColorTheme.termuiDark,
  TerminalColorTheme.termuiLight,
  TerminalColorTheme.highContrastDark,
  TerminalColorTheme.highContrastLight,
  TerminalColorTheme.solarizedDark,
  TerminalColorTheme.solarizedLight,
];

/// Paired counterpart IDs for [coreFtermBuiltInThemes].
const Map<String, String> coreBuiltInThemePairs = <String, String>{
  'termui_dark': 'termui_light',
  'termui_light': 'termui_dark',
  'high_contrast_dark': 'high_contrast_light',
  'high_contrast_light': 'high_contrast_dark',
  'solarized_dark': 'solarized_light',
  'solarized_light': 'solarized_dark',
};

/// Produces a deterministic, collision-safe slug from [rawName].
///
/// Maps `+` to `_plus` (preventing `Penumbra Dark`, `+`, `++` collisions),
/// removes unsupported punctuation (such as `:`), and lowercases to `[a-z0-9_]`.
String normalizeThemeSlug(String rawName) {
  final withPlus = rawName.trim().replaceAll('+', ' plus ');
  final buffer = StringBuffer();
  var prevUnderscore = true;
  for (var i = 0; i < withPlus.length; i++) {
    final unit = withPlus.codeUnitAt(i);
    final isLower = unit >= 0x61 && unit <= 0x7A;
    final isUpper = unit >= 0x41 && unit <= 0x5A;
    final isDigit = unit >= 0x30 && unit <= 0x39;
    if (isLower || isDigit) {
      buffer.writeCharCode(unit);
      prevUnderscore = false;
    } else if (isUpper) {
      buffer.writeCharCode(unit + 32);
      prevUnderscore = false;
    } else if (!prevUnderscore) {
      buffer.writeCharCode(0x5F);
      prevUnderscore = true;
    }
  }
  final slug = buffer.toString();
  final trimmed = slug.endsWith('_')
      ? slug.substring(0, slug.length - 1)
      : slug;
  return trimmed.isEmpty ? 'theme' : trimmed;
}

/// Rebuilds [theme] with [id] and optional [name] replaced (since
/// [TerminalColorTheme] has no `copyWith`).
TerminalColorTheme rebuildThemeIdentity(
  TerminalColorTheme theme, {
  required String id,
  String? name,
}) => TerminalColorTheme(
  id: id,
  name: name ?? theme.name,
  brightness: theme.brightness,
  foreground: theme.foreground,
  background: theme.background,
  cursorColor: theme.cursorColor,
  cursorTextColor: theme.cursorTextColor,
  selectionBackground: theme.selectionBackground,
  selectionForeground: theme.selectionForeground,
  ansi: theme.ansi,
);

/// Full catalog record combining a [TerminalColorTheme] with catalog metadata.
final class ThemeCatalogEntry {
  /// Origin of this entry (`builtIn`, `bundled`, or `user`).
  final FtermThemeSource source;

  /// Underlying 21/22-color terminal palette.
  final TerminalColorTheme theme;

  /// Optional counterpart theme ID of opposite polarity.
  final String? pairedThemeId;

  /// Perceptual visual bucket in OKLab.
  final ThemeVisualGroup visualGroup;

  /// Precomputed Cartesian 5-float OKLab signature.
  final ThemeOklabSignature oklab;

  /// Optional SPDX license identifier (for bundled curated themes).
  final String? license;

  /// Optional upstream source URL.
  final String? sourceUrl;

  /// Whether this entry can be deleted individually from the Settings UI.
  final bool canDelete;

  /// Creates an immutable [ThemeCatalogEntry].
  const ThemeCatalogEntry({
    required this.source,
    required this.theme,
    this.pairedThemeId,
    required this.visualGroup,
    required this.oklab,
    this.license,
    this.sourceUrl,
    this.canDelete = false,
  });

  /// Stable unique identifier (`termui_dark`, `iterm2:<slug>`, or `user:<slug>`).
  String get id => theme.id;

  /// Human-readable display name.
  String get name => theme.name;

  /// Polarity of [theme] (`dark` or `light`).
  TerminalBrightness get brightness => theme.brightness;

  /// Builds a [ThemeCatalogEntry] from [theme], computing OKLab signature and
  /// [ThemeVisualGroup] automatically.
  factory ThemeCatalogEntry.fromTheme({
    required TerminalColorTheme theme,
    required FtermThemeSource source,
    String? pairedThemeId,
    String? license,
    String? sourceUrl,
    bool canDelete = false,
  }) {
    final sig = ThemeOklabSignature.fromTheme(theme);
    return ThemeCatalogEntry(
      source: source,
      theme: theme,
      pairedThemeId: pairedThemeId,
      visualGroup: classifyVisualGroup(theme, sig),
      oklab: sig,
      license: license,
      sourceUrl: sourceUrl,
      canDelete: canDelete,
    );
  }

  /// Serializes this entry into the `v1` catalog bundle JSON format.
  Map<String, Object?> toBundleJson() => <String, Object?>{
    'id': id,
    'name': name,
    'pairedThemeId': ?pairedThemeId,
    'visualGroup': visualGroup.wireName,
    'oklab': oklab.toJsonList(),
    'license': ?license,
    'source': ?sourceUrl,
    'theme': theme.toJson(),
  };
}

/// Builds catalog entries for all 6 [coreFtermBuiltInThemes].
List<ThemeCatalogEntry> buildCoreBuiltInCatalogEntries() =>
    List<ThemeCatalogEntry>.unmodifiable(<ThemeCatalogEntry>[
      for (final theme in coreFtermBuiltInThemes)
        ThemeCatalogEntry.fromTheme(
          theme: theme,
          source: FtermThemeSource.builtIn,
          pairedThemeId: coreBuiltInThemePairs[theme.id],
        ),
    ]);

/// Parsed `v1` JSON catalog bundle with non-fatal entry warnings.
final class ParsedThemeBundle {
  /// Optional upstream Git commit recorded by `sync_iterm2_themes.dart`.
  final String? upstreamCommit;

  /// Validated theme entries loaded from the bundle.
  final List<ThemeCatalogEntry> entries;

  /// Non-fatal warnings for skipped malformed entries.
  final List<String> warnings;

  /// Creates a [ParsedThemeBundle].
  const ParsedThemeBundle({
    this.upstreamCommit,
    required this.entries,
    this.warnings = const <String>[],
  });
}

const int _defaultMaxUserBundleEntries = 2000;
final RegExp _slugCharPattern = RegExp(r'[A-Za-z0-9+]');

/// Parses a `v1` JSON catalog bundle string into [ParsedThemeBundle].
///
/// Enforces `entry.id == entry.theme.id`, `entry.name == entry.theme.name`,
/// and valid opposite-brightness `pairedThemeId` links. When [source] is
/// [FtermThemeSource.user], rewrites every entry ID (and its inner
/// [TerminalColorTheme.id]) to `user:<slug>`, recomputes `oklab` and
/// `visualGroup` from the palette, restricts `sourceUrl` to `http`/`https`,
/// strips `license`, and enforces [maxEntries] (defaulting to `2000`).
ParsedThemeBundle parseThemeBundleJson(
  String rawJson, {
  required FtermThemeSource source,
  bool canDelete = false,
  int? maxEntries,
  int maxWarnings = 64,
}) {
  final decoded = _decodeBundleRoot(rawJson);
  final rawThemes = decoded['themes'];
  if (rawThemes is! List<Object?>) {
    throw const FormatException('Theme bundle is missing "themes" array.');
  }
  final enforceUserNamespace = source == FtermThemeSource.user;
  final entryLimit =
      maxEntries ??
      (enforceUserNamespace ? _defaultMaxUserBundleEntries : null);
  final warnings = _WarningCollector(maxWarnings < 0 ? 0 : maxWarnings);
  final parsed = <ThemeCatalogEntry>[];
  final rawIdToCanonical = <String, String>{};
  final innerIdToCanonical = <String, String>{};
  final seenIds = <String>{};

  for (var i = 0; i < rawThemes.length; i++) {
    if (entryLimit != null && parsed.length >= entryLimit) {
      warnings.add(
        'Theme bundle exceeded maximum of $entryLimit entries; remaining entries skipped.',
      );
      break;
    }
    final parsedItem = _parseBundleEntry(
      rawThemes[i],
      index: i,
      source: source,
      enforceUserNamespace: enforceUserNamespace,
      canDelete: canDelete,
      warnings: warnings,
    );
    if (parsedItem == null) continue;
    if (!seenIds.add(parsedItem.entry.id)) {
      warnings.add(
        'Duplicate theme id "${parsedItem.entry.id}" skipped at index $i.',
      );
      continue;
    }
    rawIdToCanonical[parsedItem.rawId] ??= parsedItem.entry.id;
    rawIdToCanonical[parsedItem.entry.id] ??= parsedItem.entry.id;
    innerIdToCanonical[parsedItem.innerId] ??= parsedItem.entry.id;
    parsed.add(parsedItem.entry);
  }

  final normalized = _resolveBundlePairs(
    parsed,
    rawIdToCanonical: rawIdToCanonical,
    innerIdToCanonical: innerIdToCanonical,
    enforceUserNamespace: enforceUserNamespace,
  );
  final commit = decoded['upstreamCommit'];

  return ParsedThemeBundle(
    upstreamCommit: commit is String && commit.trim().isNotEmpty
        ? commit.trim()
        : null,
    entries: List<ThemeCatalogEntry>.unmodifiable(normalized),
    warnings: warnings.build(),
  );
}

Map<Object?, Object?> _decodeBundleRoot(String rawJson) {
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } on FormatException catch (error) {
    throw FormatException('Invalid theme bundle JSON: ${error.message}');
  }
  if (decoded is! Map<Object?, Object?>) {
    throw const FormatException('Theme bundle root must be a JSON object.');
  }
  final schemaVersion = decoded['schemaVersion'];
  if (schemaVersion != 1) {
    throw FormatException('Unsupported theme bundle schema: $schemaVersion.');
  }
  return decoded;
}

final class _WarningCollector {
  final int _maxWarnings;
  final List<String> _messages = <String>[];
  bool _truncated = false;

  _WarningCollector(this._maxWarnings);

  void add(String message) {
    if (_maxWarnings == 0) return;
    if (_messages.length < _maxWarnings) {
      _messages.add(message);
    } else {
      _truncated = true;
    }
  }

  List<String> build() => List<String>.unmodifiable(<String>[
    ..._messages,
    if (_truncated) 'Additional theme bundle warnings omitted.',
  ]);
}

({ThemeCatalogEntry entry, String rawId, String innerId})? _parseBundleEntry(
  Object? raw, {
  required int index,
  required FtermThemeSource source,
  required bool enforceUserNamespace,
  required bool canDelete,
  required _WarningCollector warnings,
}) {
  if (raw is! Map<Object?, Object?>) {
    warnings.add('Theme entry at index $index is not a JSON object.');
    return null;
  }
  final innerTheme = TerminalColorTheme.tryFromJson(raw['theme']);
  if (innerTheme == null) {
    warnings.add('Theme entry at index $index has an invalid "theme" object.');
    return null;
  }
  final rawId = _readTrimmedString(raw['id']) ?? innerTheme.id;
  final rawName = _readTrimmedString(raw['name']) ?? innerTheme.name;
  final canonicalId = enforceUserNamespace
      ? _enforceUserId(rawId, rawName)
      : rawId;

  final alignedTheme =
      innerTheme.id == canonicalId && innerTheme.name == rawName
      ? innerTheme
      : rebuildThemeIdentity(innerTheme, id: canonicalId, name: rawName);

  final sig = enforceUserNamespace
      ? ThemeOklabSignature.fromTheme(alignedTheme)
      : ThemeOklabSignature.tryFromJsonList(raw['oklab']) ??
            ThemeOklabSignature.fromTheme(alignedTheme);
  final group = enforceUserNamespace
      ? classifyVisualGroup(alignedTheme, sig)
      : ThemeVisualGroup.tryFromWireName(raw['visualGroup']) ??
            classifyVisualGroup(alignedTheme, sig);

  final entry = ThemeCatalogEntry(
    source: source,
    theme: alignedTheme,
    pairedThemeId: _readTrimmedString(raw['pairedThemeId']),
    visualGroup: group,
    oklab: sig,
    license: enforceUserNamespace ? null : _readTrimmedString(raw['license']),
    sourceUrl: _readSafeSourceUrl(
      raw['source'],
      restrictSchemes: enforceUserNamespace,
    ),
    canDelete: canDelete,
  );
  return (entry: entry, rawId: rawId, innerId: innerTheme.id);
}

String _enforceUserId(String rawId, String rawName) {
  final stripped = rawId.contains(':')
      ? rawId.substring(rawId.indexOf(':') + 1)
      : rawId;
  final hasSlugChars = _slugCharPattern.hasMatch(stripped);
  final slug = normalizeThemeSlug(hasSlugChars ? stripped : rawName);
  return 'user:$slug';
}

List<ThemeCatalogEntry> _resolveBundlePairs(
  List<ThemeCatalogEntry> entries, {
  required Map<String, String> rawIdToCanonical,
  required Map<String, String> innerIdToCanonical,
  required bool enforceUserNamespace,
}) {
  final byId = <String, ThemeCatalogEntry>{
    for (final entry in entries) entry.id: entry,
  };
  return <ThemeCatalogEntry>[
    for (final entry in entries)
      ThemeCatalogEntry(
        source: entry.source,
        theme: entry.theme,
        pairedThemeId: _resolvePairId(
          entry,
          rawIdToCanonical: rawIdToCanonical,
          innerIdToCanonical: innerIdToCanonical,
          byId: byId,
          enforceUserNamespace: enforceUserNamespace,
        ),
        visualGroup: entry.visualGroup,
        oklab: entry.oklab,
        license: entry.license,
        sourceUrl: entry.sourceUrl,
        canDelete: entry.canDelete,
      ),
  ];
}

String? _resolvePairId(
  ThemeCatalogEntry entry, {
  required Map<String, String> rawIdToCanonical,
  required Map<String, String> innerIdToCanonical,
  required Map<String, ThemeCatalogEntry> byId,
  required bool enforceUserNamespace,
}) {
  final rawPair = entry.pairedThemeId;
  if (rawPair == null) return null;
  final mapped = enforceUserNamespace
      ? rawIdToCanonical[rawPair] ?? innerIdToCanonical[rawPair]
      : canonicalizeThemeId(rawPair);
  final target = mapped == null ? null : byId[mapped];
  if (target != null &&
      target.id != entry.id &&
      target.brightness != entry.brightness) {
    return target.id;
  }
  return null;
}

String? _readSafeSourceUrl(Object? raw, {required bool restrictSchemes}) {
  final trimmed = _readTrimmedString(raw);
  if (trimmed == null || !restrictSchemes) return trimmed;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty) return null;
  final scheme = uri.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https' ? trimmed : null;
}

String? _readTrimmedString(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Blends [fg] over [bg] at [t] (`0.0..1.0`) in sRGB for fallback selection fills.
Color blendSrgbColors(Color bg, Color fg, double t) {
  final clamped = t.isNaN ? 0.0 : t.clamp(0.0, 1.0);
  final inv = 1.0 - clamped;
  return Color(
    (bg.r * inv + fg.r * clamped).round().clamp(0, 255),
    (bg.g * inv + fg.g * clamped).round().clamp(0, 255),
    (bg.b * inv + fg.b * clamped).round().clamp(0, 255),
  );
}
