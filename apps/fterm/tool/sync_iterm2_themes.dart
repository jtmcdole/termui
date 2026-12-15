/// Offline theme compiler and license auditor for `fterm`.
///
/// Supports two modes:
///
/// 1. **Curated bundle sync (`--mode curated`)** — validates every entry in
///    `tool/curated_iterm2_themes.json` against upstream `licenses.yml`
///    (permissive SPDX allowlist only), verifies opposite-brightness pairing
///    and collision-free `iterm2:<slug>` IDs, parses `ghostty/<name>` palettes,
///    and writes minified `assets/themes/curated_themes.json` alongside
///    `assets/themes/LICENSE-iterm2-themes.txt`.
///
///    ```bash
///    git clone --depth 1 https://github.com/mbadolato/iTerm2-Color-Schemes.git /tmp/iterm2-color-schemes
///    cd apps/fterm
///    dart run tool/sync_iterm2_themes.dart \
///      --mode curated \
///      --source-dir /tmp/iterm2-color-schemes \
///      --upstream-commit "$(git -C /tmp/iterm2-color-schemes rev-parse HEAD)"
///    rm -rf /tmp/iterm2-color-schemes
///    ```
///
///    Update `upstreamCommit` (and `themes`) in `tool/curated_iterm2_themes.json`
///    when pinning a new upstream revision.
///
/// 2. **User bundle compiler (`--mode user`)** — compiles a local directory of
///    Ghostty theme files (`""`, `.ghostty`, `.theme`, `.conf`) and/or XML
///    `.itermcolors` plists (with Display P3 to sRGB conversion) into a single
///    `v1` JSON bundle that can be imported into `fterm` on Desktop or Web.
///
///    ```bash
///    cd apps/fterm
///    dart run tool/sync_iterm2_themes.dart \
///      --mode user \
///      --source-dir /path/to/my-themes \
///      --output ~/.config/fterm/themes/my_themes.json
///    ```
library;

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:fterm/src/themes/ghostty_theme_parser.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_user_store.dart'
    show ThemeStoreQuotaException, maxThemeBundleBytes, maxUserThemeEntries;
import 'package:path/path.dart' as p;
import 'package:termui/termui.dart';
import 'package:xml/xml.dart';
import 'package:yaml/yaml.dart';

import 'spdx_license_texts.dart';

/// Permissive SPDX license identifiers accepted for bundled `fterm` themes.
///
/// Explicitly excludes `unknown`, `nonfree`, copyleft (`GPL-*`, `LGPL-*`,
/// `CC-BY-SA-*`), and `CC-BY-4.0` (deferred for MVP).
const Set<String> permissiveSpdxLicenses = <String>{
  'MIT',
  'Apache-2.0',
  '0BSD',
  'BSD-2-Clause',
  'BSD-3-Clause',
  'ISC',
  'CC0-1.0',
  'Unlicense',
  'Zlib',
};

/// Metadata extracted for a single theme from upstream `licenses.yml`.
final class UpstreamThemeLicense {
  /// Raw SPDX license expression from `licenses.yml`.
  final String license;

  /// Optional upstream source URL from `licenses.yml`.
  final String? source;

  /// Creates an [UpstreamThemeLicense].
  const UpstreamThemeLicense({required this.license, this.source});
}

/// Single theme entry from `tool/curated_iterm2_themes.json`.
final class CuratedManifestEntry {
  /// Exact upstream theme display name matching `ghostty/<name>` and
  /// `licenses.yml`.
  final String name;

  /// Optional opposite-brightness counterpart name in the same manifest.
  final String? pairedWith;

  /// Creates a [CuratedManifestEntry].
  const CuratedManifestEntry({required this.name, this.pairedWith});
}

/// Parsed contents of `tool/curated_iterm2_themes.json`.
final class CuratedManifest {
  /// Pinned commit SHA of `mbadolato/iTerm2-Color-Schemes`.
  final String upstreamCommit;

  /// Ordered list of curated theme entries.
  final List<CuratedManifestEntry> themes;

  /// Creates a [CuratedManifest].
  CuratedManifest({
    required this.upstreamCommit,
    required List<CuratedManifestEntry> themes,
  }) : themes = List<CuratedManifestEntry>.unmodifiable(themes);
}

/// Compiled output of `--mode curated`.
final class CompiledCuratedBundle {
  /// Minified `curated_themes.json` payload.
  final String bundleJson;

  /// Combined attribution and license text for `LICENSE-iterm2-themes.txt`.
  final String licenseText;

  /// Compiled [ThemeCatalogEntry] records in deterministic order.
  final List<ThemeCatalogEntry> entries;

  /// Creates a [CompiledCuratedBundle].
  CompiledCuratedBundle({
    required this.bundleJson,
    required this.licenseText,
    required List<ThemeCatalogEntry> entries,
  }) : entries = List<ThemeCatalogEntry>.unmodifiable(entries);
}

final RegExp _spdxTokenPattern = RegExp(r'^[A-Za-z0-9.-]+\+?$');
final RegExp _lineBreakPattern = RegExp(r'\r?\n');
final RegExp _whitespacePattern = RegExp(r'\s+');
const int _maxUserSourceFileBytes = 256 * 1024;

/// Returns `true` when [expression] is syntactically valid and satisfied by at
/// least one permissive SPDX license option in [permissiveSpdxLicenses].
///
/// Evaluates `OR` disjuncts, `AND` conjuncts, and balanced parentheses with
/// proper nesting so copyleft requirements cannot be bypassed inside
/// parenthesized groups. Rejects `unknown`, `nonfree`, copyleft, `CC-BY-4.0`,
/// unbalanced parentheses, and malformed trailing `OR` disjuncts.
bool isPermissiveSpdxExpression(String expression) {
  final stripped = _stripBalancedOuterParens(expression.trim());
  if (stripped == null || stripped.isEmpty) return false;

  final orParts = _splitTopLevelOperator(stripped, 'OR');
  if (orParts == null) return false;
  if (orParts.length > 1) {
    if (!orParts.every(_isValidSpdxSyntax)) return false;
    return orParts.any(isPermissiveSpdxExpression);
  }

  final andParts = _splitTopLevelOperator(stripped, 'AND');
  if (andParts == null) return false;
  if (andParts.length > 1) {
    return andParts.every(isPermissiveSpdxExpression);
  }

  return permissiveSpdxLicenses.contains(stripped);
}

bool _isValidSpdxSyntax(String expression) {
  final stripped = _stripBalancedOuterParens(expression.trim());
  if (stripped == null || stripped.isEmpty) return false;

  final orParts = _splitTopLevelOperator(stripped, 'OR');
  if (orParts == null) return false;
  if (orParts.length > 1) {
    return orParts.every(_isValidSpdxSyntax);
  }

  final andParts = _splitTopLevelOperator(stripped, 'AND');
  if (andParts == null) return false;
  if (andParts.length > 1) {
    return andParts.every(_isValidSpdxSyntax);
  }

  final withParts = _splitTopLevelOperator(stripped, 'WITH');
  if (withParts == null) return false;
  if (withParts.length == 2) {
    return _isValidSpdxIdentifier(withParts[0]) &&
        _isValidSpdxIdentifier(withParts[1]);
  }
  if (withParts.length > 2) return false;

  return _isValidSpdxIdentifier(stripped);
}

bool _isValidSpdxIdentifier(String token) {
  if (token.isEmpty) return false;
  if (token == 'AND' || token == 'OR' || token == 'WITH') return false;
  return _spdxTokenPattern.hasMatch(token);
}

String? _stripBalancedOuterParens(String value) {
  var current = value;
  while (current.startsWith('(') && current.endsWith(')')) {
    final wrapsAll = _checkOuterParenWrap(current);
    if (wrapsAll == null) return null;
    if (!wrapsAll) break;
    current = current.substring(1, current.length - 1).trim();
  }
  return current;
}

bool? _checkOuterParenWrap(String value) {
  var depth = 0;
  for (var i = 0; i < value.length; i++) {
    final ch = value.codeUnitAt(i);
    if (ch == 0x28) {
      depth++;
      continue;
    }
    if (ch != 0x29) continue;
    depth--;
    if (depth < 0) return null;
    if (depth == 0 && i < value.length - 1) return false;
  }
  return depth == 0 ? true : null;
}

List<String>? _splitTopLevelOperator(String expr, String operator) {
  final parts = <String>[];
  var depth = 0;
  var start = 0;
  final opLen = operator.length;
  for (var i = 0; i < expr.length; i++) {
    final ch = expr.codeUnitAt(i);
    if (ch == 0x28) {
      depth++;
    } else if (ch == 0x29) {
      depth--;
      if (depth < 0) return null;
    } else if (depth == 0 && _matchesWordOperator(expr, i, operator)) {
      parts.add(expr.substring(start, i).trim());
      start = i + opLen;
      i += opLen - 1;
    }
  }
  if (depth != 0) return null;
  parts.add(expr.substring(start).trim());
  return parts;
}

bool _matchesWordOperator(String expr, int index, String operator) {
  final end = index + operator.length;
  if (end > expr.length || expr.substring(index, end) != operator) {
    return false;
  }
  final beforeOk =
      index > 0 && _isWhitespaceOrParen(expr.codeUnitAt(index - 1));
  final afterOk =
      end < expr.length && _isWhitespaceOrParen(expr.codeUnitAt(end));
  return beforeOk && afterOk;
}

bool _isWhitespaceOrParen(int codeUnit) =>
    codeUnit == 0x20 ||
    codeUnit == 0x09 ||
    codeUnit == 0x0A ||
    codeUnit == 0x0D ||
    codeUnit == 0x28 ||
    codeUnit == 0x29;

/// Parses upstream `licenses.yml` into a map keyed by theme display name.
Map<String, UpstreamThemeLicense> parseLicensesYaml(String yamlContent) {
  final Object? parsed = loadYaml(yamlContent);
  if (parsed is! YamlMap) {
    throw const FormatException('licenses.yml root must be a YAML map');
  }
  final result = <String, UpstreamThemeLicense>{};
  for (final entry in parsed.entries) {
    final name = entry.key?.toString();
    final value = entry.value;
    if (name == null || value is! YamlMap) continue;
    final license = value['license']?.toString().trim() ?? '';
    final normalizedSource = _normalizeSourceUrl(value['source']?.toString());
    result[name] = UpstreamThemeLicense(
      license: license,
      source: normalizedSource,
    );
  }
  return result;
}

String? _normalizeSourceUrl(String? raw) {
  if (raw == null) return null;
  final lines = [
    for (final line in raw.split(_lineBreakPattern))
      if (line.trim() case final trimmed when trimmed.isNotEmpty) trimmed,
  ];
  return lines.isEmpty ? null : lines.join(', ');
}

/// Parses `tool/curated_iterm2_themes.json` into a [CuratedManifest].
CuratedManifest parseCuratedManifest(String jsonContent) {
  final Object? decoded = jsonDecode(jsonContent);
  if (decoded is! Map<Object?, Object?>) {
    throw const FormatException('Curated manifest root must be a JSON object');
  }
  final commit = decoded['upstreamCommit'];
  final rawThemes = decoded['themes'];
  if (commit is! String || commit.trim().isEmpty) {
    throw const FormatException('Curated manifest requires "upstreamCommit"');
  }
  if (rawThemes is! List<Object?> || rawThemes.isEmpty) {
    throw const FormatException('Curated manifest requires non-empty "themes"');
  }
  final entries = [
    for (final item in rawThemes) _parseCuratedManifestEntry(item),
  ];
  return CuratedManifest(upstreamCommit: commit.trim(), themes: entries);
}

CuratedManifestEntry _parseCuratedManifestEntry(Object? item) {
  if (item is! Map<Object?, Object?>) {
    throw const FormatException('Each curated theme entry must be an object');
  }
  final name = item['name'];
  final pairedWith = item['pairedWith'];
  if (name is! String || name.trim().isEmpty) {
    throw const FormatException('Curated theme entry requires string "name"');
  }
  if (pairedWith != null &&
      (pairedWith is! String || pairedWith.trim().isEmpty)) {
    throw FormatException(
      'Invalid "pairedWith" value for curated theme "$name"',
    );
  }
  return CuratedManifestEntry(
    name: name.trim(),
    pairedWith: (pairedWith as String?)?.trim(),
  );
}

/// Parses an XML `.itermcolors` plist into a [TerminalColorTheme].
///
/// Supports both `sRGB` (default) and Display `P3` (`Color Space` == `P3`)
/// component dictionaries, converting P3 colors into sRGB with `[0, 1]` gamut
/// clamping.
TerminalColorTheme parseItermColorsXml(
  String xmlContent, {
  required String id,
  required String name,
}) {
  final XmlDocument document;
  try {
    document = XmlDocument.parse(xmlContent);
  } on XmlException catch (error) {
    throw ThemeParseException('Malformed .itermcolors XML: $error');
  }
  final rootDict = document.rootElement.getElement('dict');
  if (rootDict == null) {
    throw const ThemeParseException('Missing root <dict> in .itermcolors');
  }
  final colorMap = _parsePlistColorDicts(rootDict);
  final foreground = colorMap['Foreground Color'];
  final background = colorMap['Background Color'];
  if (foreground == null || background == null) {
    throw const ThemeParseException(
      'Missing Foreground Color or Background Color in .itermcolors',
    );
  }
  final ansi = <Color>[];
  for (var i = 0; i < 16; i++) {
    final slot = colorMap['Ansi $i Color'];
    if (slot == null) {
      throw ThemeParseException('Missing Ansi $i Color in .itermcolors');
    }
    ansi.add(slot);
  }
  final cursorColor = colorMap['Cursor Color'] ?? foreground;
  final cursorTextColor = colorMap['Cursor Text Color'] ?? background;
  final selectionBackground =
      colorMap['Selection Color'] ??
      blendSrgbColors(background, foreground, 0.25);
  final selectionForeground = colorMap['Selected Text Color'];
  return TerminalColorTheme(
    id: id,
    name: name,
    brightness: TerminalContrast.inferBrightness(background),
    foreground: foreground,
    background: background,
    cursorColor: cursorColor,
    cursorTextColor: cursorTextColor,
    selectionBackground: selectionBackground,
    selectionForeground: selectionForeground,
    ansi: List<Color>.unmodifiable(ansi),
  );
}

Map<String, Color> _parsePlistColorDicts(XmlElement rootDict) {
  final children = [...rootDict.childElements];
  final colors = <String, Color>{};
  for (var i = 0; i + 1 < children.length; i += 2) {
    final keyEl = children[i];
    final valEl = children[i + 1];
    if (keyEl.localName != 'key' || valEl.localName != 'dict') continue;
    final parsed = _parsePlistColorEntry(valEl);
    if (parsed != null) {
      colors[keyEl.innerText.trim()] = parsed;
    }
  }
  return colors;
}

Color? _parsePlistColorEntry(XmlElement dictEl) {
  final children = [...dictEl.childElements];
  double? r;
  double? g;
  double? b;
  var colorSpace = 'sRGB';
  for (var i = 0; i + 1 < children.length; i += 2) {
    final key = children[i].innerText.trim();
    final valText = children[i + 1].innerText.trim();
    if (key == 'Red Component') {
      r = double.tryParse(valText);
    } else if (key == 'Green Component') {
      g = double.tryParse(valText);
    } else if (key == 'Blue Component') {
      b = double.tryParse(valText);
    } else if (key == 'Color Space') {
      colorSpace = valText;
    }
  }
  if (r == null || g == null || b == null) return null;
  if (!r.isFinite || !g.isFinite || !b.isFinite) return null;
  if (colorSpace.toLowerCase() == 'p3') {
    return _displayP3ToSrgbColor(r, g, b);
  }
  return Color(
    (r.clamp(0.0, 1.0) * 255).round(),
    (g.clamp(0.0, 1.0) * 255).round(),
    (b.clamp(0.0, 1.0) * 255).round(),
  );
}

Color _displayP3ToSrgbColor(double p3R, double p3G, double p3B) {
  final lr = TerminalContrast.srgbToLinear(p3R);
  final lg = TerminalContrast.srgbToLinear(p3G);
  final lb = TerminalContrast.srgbToLinear(p3B);
  // Exact linear Display P3 (D65) -> linear sRGB (D65) 3x3 matrix.
  final sr = 1.2249402 * lr - 0.2249402 * lg;
  final sg = -0.0420570 * lr + 1.0420570 * lg;
  final sb = -0.0196376 * lr - 0.0786360 * lg + 1.0982736 * lb;
  return Color(
    TerminalContrast.linearToSrgbByte(sr),
    TerminalContrast.linearToSrgbByte(sg),
    TerminalContrast.linearToSrgbByte(sb),
  );
}

/// Compiles the curated theme bundle and attribution text from [sourceDir]
/// using [manifest].
CompiledCuratedBundle compileCuratedBundle({
  required Directory sourceDir,
  required CuratedManifest manifest,
  String? upstreamCommitOverride,
}) {
  final trimmedOverride = upstreamCommitOverride?.trim();
  if (upstreamCommitOverride != null &&
      (trimmedOverride == null || trimmedOverride.isEmpty)) {
    throw const FormatException('--upstream-commit must not be empty');
  }
  final canonicalSourceDir = _requireRegularDirectory(
    sourceDir.path,
    label: 'source directory',
  );
  final licensesFile = _requireContainedRegularFile(
    canonicalSourceDir,
    p.join(canonicalSourceDir, 'licenses.yml'),
    label: 'licenses.yml',
  );
  final ghosttyDirPath = p.join(canonicalSourceDir, 'ghostty');
  final canonicalGhosttyDir = _requireRegularDirectory(
    ghosttyDirPath,
    label: 'ghostty directory',
  );
  if (!p.isWithin(canonicalSourceDir, canonicalGhosttyDir)) {
    throw FormatException('ghostty directory escapes $canonicalSourceDir');
  }

  final licenses = parseLicensesYaml(licensesFile.readAsStringSync());
  final commit = trimmedOverride ?? manifest.upstreamCommit;
  final idByName = _buildUniqueCuratedIds(manifest.themes);
  final parsedByName = <String, _RawCuratedTheme>{};

  for (final item in manifest.themes) {
    parsedByName[item.name] = _loadValidatedCuratedTheme(
      canonicalGhosttyDir: canonicalGhosttyDir,
      item: item,
      id: idByName[item.name]!,
      licenses: licenses,
    );
  }

  final entries = _assembleCuratedEntries(manifest.themes, parsedByName);
  final payload = <String, Object?>{
    'schemaVersion': 1,
    'upstreamCommit': commit,
    'themes': [for (final entry in entries) entry.toBundleJson()],
  };
  final bundleJson = jsonEncode(payload);
  final licenseText = _buildLicenseAttributionText(
    canonicalSourceDir: canonicalSourceDir,
    commit: commit,
    entries: entries,
  );
  return CompiledCuratedBundle(
    bundleJson: bundleJson,
    licenseText: licenseText,
    entries: entries,
  );
}

String _requireRegularDirectory(String dirPath, {required String label}) {
  if (FileSystemEntity.typeSync(dirPath, followLinks: false) != .directory) {
    throw FormatException('Missing or non-regular $label: $dirPath');
  }
  return Directory(dirPath).resolveSymbolicLinksSync();
}

File _requireContainedRegularFile(
  String canonicalRootDir,
  String candidatePath, {
  required String label,
}) {
  if (FileSystemEntity.typeSync(candidatePath, followLinks: false) != .file) {
    throw FormatException('Missing or non-regular $label at $candidatePath');
  }
  final file = File(candidatePath);
  final resolved = file.resolveSymbolicLinksSync();
  if (!p.isWithin(canonicalRootDir, resolved)) {
    throw FormatException('$label escapes $canonicalRootDir: $candidatePath');
  }
  return file;
}

bool _isSafeSingleFilename(String name) =>
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !name.contains('/') &&
    !name.contains('\\') &&
    !name.contains('\u0000') &&
    !p.isAbsolute(name);

Map<String, String> _buildUniqueCuratedIds(List<CuratedManifestEntry> items) {
  final idByName = <String, String>{};
  final nameById = <String, String>{};
  for (final item in items) {
    if (idByName.containsKey(item.name)) {
      throw FormatException('Duplicate manifest entry "${item.name}"');
    }
    final id = 'iterm2:${normalizeThemeSlug(item.name)}';
    final existing = nameById[id];
    if (existing != null) {
      throw FormatException(
        'Slug collision: "${item.name}" and "$existing" both map to "$id"',
      );
    }
    idByName[item.name] = id;
    nameById[id] = item.name;
  }
  return idByName;
}

final class _RawCuratedTheme {
  final CuratedManifestEntry manifestEntry;
  final TerminalColorTheme theme;
  final UpstreamThemeLicense licenseInfo;

  const _RawCuratedTheme({
    required this.manifestEntry,
    required this.theme,
    required this.licenseInfo,
  });
}

_RawCuratedTheme _loadValidatedCuratedTheme({
  required String canonicalGhosttyDir,
  required CuratedManifestEntry item,
  required String id,
  required Map<String, UpstreamThemeLicense> licenses,
}) {
  if (!_isSafeSingleFilename(item.name)) {
    throw FormatException('Invalid theme filename "${item.name}"');
  }
  final licenseInfo = licenses[item.name];
  if (licenseInfo == null) {
    throw FormatException('Theme "${item.name}" missing from licenses.yml');
  }
  if (!isPermissiveSpdxExpression(licenseInfo.license)) {
    throw FormatException(
      'Theme "${item.name}" has disallowed license "${licenseInfo.license}"',
    );
  }
  final ghosttyFile = _requireContainedRegularFile(
    canonicalGhosttyDir,
    p.join(canonicalGhosttyDir, item.name),
    label: 'ghostty theme file for "${item.name}"',
  );
  final theme = GhosttyThemeParser.parse(
    ghosttyFile.readAsStringSync(),
    id: id,
    name: item.name,
  );
  return _RawCuratedTheme(
    manifestEntry: item,
    theme: theme,
    licenseInfo: licenseInfo,
  );
}

List<ThemeCatalogEntry> _assembleCuratedEntries(
  List<CuratedManifestEntry> manifestItems,
  Map<String, _RawCuratedTheme> parsedByName,
) {
  final sortedItems = [
    for (final item in manifestItems)
      (item: item, sortKey: item.name.toLowerCase()),
  ]..sort((a, b) => a.sortKey.compareTo(b.sortKey));
  final entries = <ThemeCatalogEntry>[];
  for (final (:item, sortKey: _) in sortedItems) {
    final current = parsedByName[item.name]!;
    String? pairedThemeId;
    if (item.pairedWith != null) {
      final paired = parsedByName[item.pairedWith!];
      if (paired == null) {
        throw FormatException(
          'Theme "${item.name}" pairs with unknown theme "${item.pairedWith}"',
        );
      }
      if (paired.theme.brightness == current.theme.brightness) {
        throw FormatException(
          'Theme "${item.name}" (${current.theme.brightness.name}) cannot pair '
          'with same-brightness "${paired.manifestEntry.name}"',
        );
      }
      pairedThemeId = paired.theme.id;
    }
    entries.add(
      ThemeCatalogEntry.fromTheme(
        theme: current.theme,
        source: .bundled,
        pairedThemeId: pairedThemeId,
        license: current.licenseInfo.license,
        sourceUrl: current.licenseInfo.source,
      ),
    );
  }
  return entries;
}

Set<String> _collectSpdxLicenseTokens(List<ThemeCatalogEntry> entries) {
  final tokens = <String>{};
  for (final entry in entries) {
    final expr = entry.license;
    if (expr == null || expr.isEmpty) continue;
    final cleaned = expr.replaceAll('(', ' ').replaceAll(')', ' ');
    for (final part in cleaned.split(_whitespacePattern)) {
      if (part.isNotEmpty && part != 'AND' && part != 'OR' && part != 'WITH') {
        tokens.add(part);
      }
    }
  }
  return tokens;
}

String _buildLicenseAttributionText({
  required String canonicalSourceDir,
  required String commit,
  required List<ThemeCatalogEntry> entries,
}) {
  final buffer = StringBuffer()
    ..writeln('iTerm2-Color-Schemes Bundled Themes Attribution & Licenses')
    ..writeln(
      'Upstream repository: https://github.com/mbadolato/iTerm2-Color-Schemes',
    )
    ..writeln('Pinned commit: $commit')
    ..writeln('Bundled themes: ${entries.length}')
    ..writeln()
    ..writeln(
      '========================================================================',
    )
    ..writeln('Collection License (MIT)')
    ..writeln(
      '========================================================================',
    )
    ..writeln();

  final repoLicensePath = p.join(canonicalSourceDir, 'LICENSE');
  final repoLicenseType = FileSystemEntity.typeSync(
    repoLicensePath,
    followLinks: false,
  );
  if (repoLicenseType == .notFound) {
    buffer.writeln(mitLicenseFallbackText.trimRight());
  } else {
    final repoLicense = _requireContainedRegularFile(
      canonicalSourceDir,
      repoLicensePath,
      label: 'upstream LICENSE',
    );
    buffer.writeln(repoLicense.readAsStringSync().trim());
  }

  final spdxTokens = _collectSpdxLicenseTokens(entries);
  for (final MapEntry(key: licenseId, value: template)
      in spdxLicenseTemplates.entries) {
    if (!spdxTokens.contains(licenseId)) continue;
    buffer
      ..writeln()
      ..writeln(
        '========================================================================',
      )
      ..writeln(template.title)
      ..writeln(
        '========================================================================',
      )
      ..writeln()
      ..writeln(template.text.trimRight());
  }

  buffer
    ..writeln()
    ..writeln(
      '========================================================================',
    )
    ..writeln('Per-Theme License & Source Attribution')
    ..writeln(
      '========================================================================',
    )
    ..writeln();
  for (final entry in entries) {
    final sourcePart = entry.sourceUrl == null ? '' : ' (${entry.sourceUrl})';
    buffer.writeln('- ${entry.name} [${entry.license ?? 'MIT'}]$sourcePart');
  }
  return '${buffer.toString().trimRight()}\n';
}

/// Compiles loose Ghostty files and `.itermcolors` XML plists in [sourceDir]
/// into a `v1` user JSON theme bundle.
String compileUserBundle({required Directory sourceDir}) {
  final canonicalSourceDir = _requireRegularDirectory(
    sourceDir.path,
    label: 'source directory',
  );
  final files = <({File file, String basename})>[
    for (final entity in Directory(
      canonicalSourceDir,
    ).listSync(followLinks: false))
      if (entity is File)
        if (p.basename(entity.path) case final basename
            when !basename.startsWith('.'))
          (file: entity, basename: basename),
  ]..sort((a, b) => a.basename.compareTo(b.basename));

  final seenIds = <String>{};
  final entries = <ThemeCatalogEntry>[];
  for (final (:file, :basename) in files) {
    if (entries.length >= maxUserThemeEntries) {
      stderr.writeln(
        'Reached maximum of $maxUserThemeEntries user theme entries; skipping remaining files.',
      );
      break;
    }
    final entry = _parseUserThemeFile(
      file,
      basename: basename,
      seenIds: seenIds,
    );
    if (entry != null) {
      entries.add(entry);
    }
  }
  final encoded = jsonEncode(<String, Object?>{
    'schemaVersion': 1,
    'themes': [for (final entry in entries) entry.toBundleJson()],
  });
  final byteLength = utf8.encode(encoded).length;
  if (byteLength > maxThemeBundleBytes) {
    throw ThemeStoreQuotaException(
      'Compiled user bundle exceeds $maxThemeBundleBytes bytes.',
      byteLength: byteLength,
      maxBytes: maxThemeBundleBytes,
    );
  }
  return encoded;
}

ThemeCatalogEntry? _parseUserThemeFile(
  File file, {
  required String basename,
  required Set<String> seenIds,
}) {
  final ext = p.extension(basename).toLowerCase();
  final isIterm = ext == '.itermcolors';
  const ghosttyExts = <String>{'', '.ghostty', '.theme', '.conf'};
  if (!isIterm && !ghosttyExts.contains(ext)) return null;

  final stat = file.statSync();
  if (stat.size > _maxUserSourceFileBytes) {
    stderr.writeln(
      'Skipping oversized theme file "$basename" (${stat.size} B).',
    );
    return null;
  }

  final String content;
  try {
    content = file.readAsStringSync();
  } on FileSystemException catch (error) {
    stderr.writeln('Skipping unreadable file "$basename": ${error.message}');
    return null;
  }

  final rawStem = ext.isEmpty
      ? basename
      : basename.substring(0, basename.length - ext.length);
  final slug = normalizeThemeSlug(rawStem);
  final rawName = rawStem.trim().isEmpty ? slug : rawStem.trim();
  final TerminalColorTheme parsedTheme;
  try {
    parsedTheme = isIterm
        ? parseItermColorsXml(content, id: 'user:$slug', name: rawName)
        : GhosttyThemeParser.parse(content, id: 'user:$slug', name: rawName);
  } on ThemeParseException catch (error) {
    stderr.writeln('Skipping non-theme file "$basename": ${error.message}');
    return null;
  }

  final id = _nextUniqueUserId(slug, seenIds);
  final theme = id == parsedTheme.id
      ? parsedTheme
      : parsedTheme.copyWith(id: id);
  return ThemeCatalogEntry.fromTheme(theme: theme, source: .user);
}

String _nextUniqueUserId(String slug, Set<String> seenIds) {
  var candidate = 'user:$slug';
  var suffix = 2;
  while (!seenIds.add(candidate)) {
    candidate = 'user:${slug}_$suffix';
    suffix++;
  }
  return candidate;
}

/// CLI entrypoint for `tool/sync_iterm2_themes.dart`.
Future<void> main(List<String> args) async {
  final parser = _buildArgParser();
  final ArgResults results;
  try {
    results = parser.parse(args);
  } on ArgParserException catch (error) {
    stderr.writeln(error.message);
    _printUsage(parser);
    exitCode = 2;
    return;
  }

  if (results.flag('help')) {
    _printUsage(parser, sink: stdout);
    return;
  }
  if (results.rest.isNotEmpty) {
    stderr.writeln(
      'Unexpected positional arguments: ${results.rest.join(' ')}',
    );
    _printUsage(parser);
    exitCode = 2;
    return;
  }

  final mode = results.option('mode')!;
  final sourceDirPath = results.option('source-dir');
  if (sourceDirPath == null || sourceDirPath.isEmpty) {
    _printUsage(parser);
    exitCode = 2;
    return;
  }

  final upstreamCommit = results.option('upstream-commit');
  if (upstreamCommit != null && upstreamCommit.startsWith('-')) {
    stderr.writeln('Invalid --upstream-commit value "$upstreamCommit"');
    _printUsage(parser);
    exitCode = 2;
    return;
  }

  if (mode == 'curated') {
    _runCuratedMode(results, Directory(sourceDirPath));
    return;
  }
  final outputPath = results.option('output');
  if (outputPath == null || outputPath.isEmpty) {
    stderr.writeln('--output <file> is required in --mode user');
    exitCode = 2;
    return;
  }
  final jsonText = compileUserBundle(sourceDir: Directory(sourceDirPath));
  final outFile = File(outputPath)..parent.createSync(recursive: true);
  outFile.writeAsStringSync('$jsonText\n');
  stdout.writeln('Wrote user theme bundle to ${outFile.path}');
}

ArgParser _buildArgParser() => ArgParser()
  ..addOption(
    'mode',
    allowed: const ['curated', 'user'],
    defaultsTo: 'curated',
    help: 'Compilation mode (curated or user).',
  )
  ..addOption(
    'source-dir',
    valueHelp: 'dir',
    help: 'Source directory containing upstream repo or user themes.',
  )
  ..addOption('output', valueHelp: 'file', help: 'Output JSON file path.')
  ..addOption(
    'manifest',
    valueHelp: 'file',
    help: 'Curated manifest JSON path (--mode curated).',
  )
  ..addOption(
    'license-output',
    valueHelp: 'file',
    help: 'Output license attribution path (--mode curated).',
  )
  ..addOption(
    'upstream-commit',
    valueHelp: 'sha',
    help: 'Override upstream commit SHA (--mode curated).',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show CLI usage.');

void _printUsage(ArgParser parser, {IOSink? sink}) {
  final out = sink ?? stderr;
  out
    ..writeln(
      'Usage: dart run tool/sync_iterm2_themes.dart '
      '--mode <curated|user> --source-dir <dir> [--output <file>] '
      '[--manifest <file>] [--license-output <file>] '
      '[--upstream-commit <sha>]',
    )
    ..writeln(parser.usage);
}

void _runCuratedMode(ArgResults results, Directory sourceDir) {
  final manifestPath =
      results.option('manifest') ??
      p.join('tool', 'curated_iterm2_themes.json');
  final outputPath =
      results.option('output') ??
      p.join('assets', 'themes', 'curated_themes.json');
  final licenseOutputPath =
      results.option('license-output') ??
      p.join('assets', 'themes', 'LICENSE-iterm2-themes.txt');

  final manifest = parseCuratedManifest(File(manifestPath).readAsStringSync());
  final compiled = compileCuratedBundle(
    sourceDir: sourceDir,
    manifest: manifest,
    upstreamCommitOverride: results.option('upstream-commit'),
  );

  final outFile = File(outputPath)..parent.createSync(recursive: true);
  outFile.writeAsStringSync('${compiled.bundleJson}\n');
  final licFile = File(licenseOutputPath)..parent.createSync(recursive: true);
  licFile.writeAsStringSync(compiled.licenseText);

  final gzipBytes = gzip.encode(utf8.encode(compiled.bundleJson)).length;
  stdout.writeln(
    'Compiled ${compiled.entries.length} curated themes -> ${outFile.path} '
    '(${compiled.bundleJson.length} B raw, $gzipBytes B gzip)',
  );
  _printBucketSummary(compiled.entries);
}

void _printBucketSummary(List<ThemeCatalogEntry> entries) {
  final counts = <ThemeVisualGroup, int>{
    for (final group in ThemeVisualGroup.values) group: 0,
  };
  var darkCount = 0;
  var lightCount = 0;
  for (final entry in entries) {
    counts[entry.visualGroup] = (counts[entry.visualGroup] ?? 0) + 1;
    if (entry.theme.brightness == .dark) {
      darkCount++;
    } else {
      lightCount++;
    }
  }
  stdout.writeln('Polarity: $darkCount dark, $lightCount light');
  for (final group in ThemeVisualGroup.values) {
    stdout.writeln('  ${group.wireName}: ${counts[group]}');
  }
}
