import 'system_font_models.dart';

/// Curated set of monospace font families available in Google Fonts.
///
/// Intersected against live `GoogleFontsLite.fontsMap.keys` so the
/// `Monospace only` picker view highlights fixed-pitch typefaces without excluding proportional
/// fonts when the toggle is unchecked.
const Set<String> googleMonospaceFontFamilies = <String>{
  'Anonymous Pro',
  'Atkinson Hyperlegible Mono',
  'Azeret Mono',
  'B612 Mono',
  'Cascadia Code',
  'Cascadia Mono',
  'Chivo Mono',
  'Courier Prime',
  'Cutive Mono',
  'DM Mono',
  'Fira Code',
  'Fira Mono',
  'Fragment Mono',
  'Geist Mono',
  'Google Sans Code',
  'IBM Plex Mono',
  'Inconsolata',
  'Intel One Mono',
  'Iosevka Charon Mono',
  'JetBrains Mono',
  'Kode Mono',
  'LXGW WenKai Mono TC',
  'Lekton',
  'Libertinus Mono',
  'Lilex',
  'M PLUS 1 Code',
  'M PLUS Code Latin',
  'Major Mono Display',
  'Martian Mono',
  'Nanum Gothic Coding',
  'Noto Sans Mono',
  'Nova Mono',
  'Overpass Mono',
  'Oxygen Mono',
  'PT Mono',
  'Recursive',
  'Red Hat Mono',
  'Reddit Mono',
  'Roboto Mono',
  'SUSE Mono',
  'Share Tech Mono',
  'Sometype Mono',
  'Source Code Pro',
  'Space Mono',
  'Spline Sans Mono',
  'Syne Mono',
  'Ubuntu Mono',
  'Ubuntu Sans Mono',
  'VT323',
  'Victor Mono',
  'Xanh Mono',
};

/// Builds deduplicated, case-insensitively sorted [FontCatalogEntry] items from
/// Google Fonts [availableKeys], tagging curated monospace families.
List<FontCatalogEntry> buildGoogleFontCatalogEntries(
  Iterable<String> availableKeys,
) {
  final byLower = <String, FontCatalogEntry>{};
  for (final rawKey in availableKeys) {
    final clean = sanitizeFontFamily(rawKey);
    if (clean == null) continue;
    final lower = clean.toLowerCase();
    final isMono = googleMonospaceFontFamilies.contains(clean);
    final existing = byLower[lower];
    if (existing == null || (!existing.isMonospace && isMono)) {
      byLower[lower] = FontCatalogEntry(
        family: clean,
        source: .google,
        isMonospace: isMono,
      );
    }
  }
  final sorted = [...byLower.entries]..sort((a, b) => a.key.compareTo(b.key));
  return List<FontCatalogEntry>.unmodifiable([
    for (final item in sorted) item.value,
  ]);
}
