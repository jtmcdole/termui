import 'package:flutter/foundation.dart' show listEquals;
import 'package:termui/termui.dart' as tui;

import 'title_pattern_matcher.dart';

export 'title_pattern_matcher.dart'
    show TabAutoMatchMode, TabMatchKind, TitlePatternMatcher;

/// Pattern interpretation kind for a [TabAutoColorRule] matching tab titles.
typedef TabColorMatchKind = TabMatchKind;

/// Policy controlling when [TabAutoColorRules] evaluate against tab titles.
typedef TabAutoColorMode = TabAutoMatchMode;

/// One named color swatch in a user-customizable [TabColorPalette].
///
/// The [argb] channel supports full 8-bit alpha (`0xAARRGGBB`). When fully
/// opaque (`0xFF`), [hex] serializes compactly as `#RRGGBB`; when translucent,
/// it serializes as `#AARRGGBB`.
final class TabColorEntry {
  /// Maximum permitted character length for a palette swatch [name].
  static const int maxNameLength = 48;

  /// Human-readable swatch and group name (e.g. `Charple`, `Prod`, `Dev`).
  final String name;

  /// Packed 32-bit ARGB color (`0xAARRGGBB`).
  final int argb;

  /// Creates an immutable [TabColorEntry].
  const TabColorEntry({required this.name, required this.argb});

  /// Canonical uppercase hex representation (`#RRGGBB` when opaque, `#AARRGGBB`
  /// when translucent).
  String get hex => TabColorPalette.formatHexColor(argb);

  /// Formats this entry as a single `NAME=COLOR` mapping line.
  String toMappingLine() => '$name=$hex';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TabColorEntry && other.name == name && other.argb == argb;

  @override
  int get hashCode => Object.hash(name, argb);

  @override
  String toString() => 'TabColorEntry($name=$hex)';
}

/// Ordered, immutable collection of named tab color swatches (`NAME=COLOR`).
final class TabColorPalette {
  /// Maximum number of entries retained when constructing or decoding a palette.
  static const int maxEntries = 64;

  static final RegExp _hex3Pattern = RegExp(r'^[0-9a-fA-F]{3}$');
  static final RegExp _hex4Pattern = RegExp(r'^[0-9a-fA-F]{4}$');
  static final RegExp _hex6Pattern = RegExp(r'^[0-9a-fA-F]{6}$');
  static final RegExp _hex8Pattern = RegExp(r'^[0-9a-fA-F]{8}$');

  /// Default CharmTone starter swatches drawn from [tui.CharmColors].
  static const List<TabColorEntry> defaultEntries = <TabColorEntry>[
    TabColorEntry(name: 'Charple', argb: tui.CharmColors.charple),
    TabColorEntry(name: 'Dolly', argb: tui.CharmColors.dolly),
    TabColorEntry(name: 'Julep', argb: tui.CharmColors.julep),
    TabColorEntry(name: 'Zest', argb: tui.CharmColors.zest),
    TabColorEntry(name: 'Sriracha', argb: tui.CharmColors.sriracha),
    TabColorEntry(name: 'Tang', argb: tui.CharmColors.tang),
    TabColorEntry(name: 'Guac', argb: tui.CharmColors.guac),
    TabColorEntry(name: 'Turtle', argb: tui.CharmColors.turtle),
    TabColorEntry(name: 'Malibu', argb: tui.CharmColors.malibu),
    TabColorEntry(name: 'Cherry', argb: tui.CharmColors.cherry),
  ];

  /// Default starter [TabColorPalette].
  static final TabColorPalette defaults = TabColorPalette.fromEntries(
    defaultEntries,
  );

  /// Ordered unmodifiable palette entries.
  final List<TabColorEntry> entries;

  final Map<String, TabColorEntry> _byLowerName;

  TabColorPalette._(this.entries, this._byLowerName);

  /// Builds a validated [TabColorPalette] from [entries], deduplicating by
  /// case-insensitive name (keeping the latest entry in original slot order).
  factory TabColorPalette.fromEntries(Iterable<TabColorEntry> entries) {
    final deduped = <TabColorEntry>[];
    final indexByLower = <String, int>{};
    for (final raw in entries) {
      final cleanName = normalizeName(raw.name);
      if (cleanName == null) continue;
      final normalized = TabColorEntry(
        name: cleanName,
        argb: raw.argb & 0xFFFFFFFF,
      );
      final lower = cleanName.toLowerCase();
      final existingIdx = indexByLower[lower];
      if (existingIdx != null) {
        deduped[existingIdx] = normalized;
      } else if (deduped.length < maxEntries) {
        indexByLower[lower] = deduped.length;
        deduped.add(normalized);
      }
    }
    final frozen = deduped.isEmpty
        ? const <TabColorEntry>[]
        : List<TabColorEntry>.unmodifiable(deduped);
    final lookup = Map<String, TabColorEntry>.unmodifiable(
      <String, TabColorEntry>{
        for (final entry in frozen) entry.name.toLowerCase(): entry,
      },
    );
    return TabColorPalette._(frozen, lookup);
  }

  /// Whether this palette contains no entries.
  bool get isEmpty => entries.isEmpty;

  /// Number of entries in this palette.
  int get length => entries.length;

  /// Looks up a palette entry by case-insensitive [name], or `null` if absent.
  TabColorEntry? findByName(String name) =>
      _byLowerName[name.trim().toLowerCase()];

  /// Returns a new palette with [entry] inserted or replacing an existing
  /// entry matching `entry.name` (case-insensitively).
  ///
  /// When [replaceName] is provided and differs from `entry.name`, the old
  /// entry with [replaceName] is renamed in-place to [entry].
  TabColorPalette withEntry(TabColorEntry entry, {String? replaceName}) {
    final cleanName = normalizeName(entry.name);
    if (cleanName == null) {
      throw FormatException('Invalid tab color name "${entry.name}".');
    }
    final normalized = TabColorEntry(
      name: cleanName,
      argb: entry.argb & 0xFFFFFFFF,
    );
    final targetLower = (replaceName ?? cleanName).trim().toLowerCase();
    final next = <TabColorEntry>[];
    var replaced = false;
    for (final existing in entries) {
      final lower = existing.name.toLowerCase();
      if (lower == targetLower) {
        if (!replaced) {
          next.add(normalized);
          replaced = true;
        }
        continue;
      }
      if (lower == cleanName.toLowerCase()) {
        continue;
      }
      next.add(existing);
    }
    if (!replaced) {
      if (next.length >= maxEntries) {
        throw const FormatException(
          'Tab color palette supports at most $maxEntries entries.',
        );
      }
      next.add(normalized);
    }
    return TabColorPalette.fromEntries(next);
  }

  /// Returns a new palette with any entry matching [name] (case-insensitively)
  /// removed.
  TabColorPalette withoutName(String name) {
    final targetLower = name.trim().toLowerCase();
    return TabColorPalette.fromEntries(<TabColorEntry>[
      for (final entry in entries)
        if (entry.name.toLowerCase() != targetLower) entry,
    ]);
  }

  /// Serializes this palette as an ordered `NAME -> #RRGGBB/#AARRGGBB` map for
  /// JSON persistence.
  Map<String, String> toJsonMap() => <String, String>{
    for (final entry in entries) entry.name: entry.hex,
  };

  /// Formats this palette as newline-delimited `NAME=COLOR` lines that
  /// round-trip losslessly through [parseText].
  String formatText() =>
      [for (final entry in entries) entry.toMappingLine()].join('\n');

  /// Decodes a [TabColorPalette] from persisted JSON ([raw]), supporting both
  /// `{"Name": "#RRGGBB"}` objects and `["Name=#RRGGBB"]` lists.
  ///
  /// Falls back to [defaults] when [raw] is `null`, malformed, or yields zero
  /// valid entries.
  static TabColorPalette fromJson(Object? raw) => switch (raw) {
    final Map<Object?, Object?> map => _fromJsonMap(map),
    final List<Object?> list => _fromJsonList(list),
    _ => defaults,
  };

  static TabColorPalette _fromJsonMap(Map<Object?, Object?> map) {
    final parsed = <TabColorEntry>[];
    for (final MapEntry(:key, :value) in map.entries) {
      if (key is! String || value is! String) continue;
      final cleanName = normalizeName(key);
      final argb = tryParseHexColor(value);
      if (cleanName == null || argb == null) continue;
      parsed.add(TabColorEntry(name: cleanName, argb: argb));
    }
    return parsed.isEmpty ? defaults : TabColorPalette.fromEntries(parsed);
  }

  static TabColorPalette _fromJsonList(List<Object?> list) {
    final parsed = <TabColorEntry>[];
    for (final item in list) {
      if (item is! String) continue;
      final entry = _tryParseMappingLine(item);
      if (entry != null) parsed.add(entry);
    }
    return parsed.isEmpty ? defaults : TabColorPalette.fromEntries(parsed);
  }

  /// Parses newline-delimited `NAME=COLOR` palette swatch entries.
  ///
  /// Blank lines and `#` comment lines are ignored. Throws [FormatException] on
  /// malformed lines, invalid names, invalid hex colors, or duplicate
  /// case-insensitive names.
  static TabColorPalette parseText(String raw) {
    final parsed = <TabColorEntry>[];
    final seenNames = <String>{};
    final lines = raw.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final trimmed = lines[i].trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final entry = _parseMappingLineStrict(trimmed, lineNumber: i + 1);
      final lower = entry.name.toLowerCase();
      if (!seenNames.add(lower)) {
        throw FormatException(
          'Line ${i + 1}: duplicate tab color name "${entry.name}".',
        );
      }
      parsed.add(entry);
    }
    if (parsed.isEmpty) {
      throw const FormatException(
        'Enter at least one NAME=#RRGGBB (or NAME=#AARRGGBB) entry.',
      );
    }
    if (parsed.length > maxEntries) {
      throw const FormatException(
        'Tab color palette supports at most $maxEntries entries.',
      );
    }
    return TabColorPalette.fromEntries(parsed);
  }

  static TabColorEntry _parseMappingLineStrict(
    String trimmed, {
    required int lineNumber,
  }) {
    final eq = trimmed.lastIndexOf('=');
    if (eq <= 0) {
      throw FormatException(
        'Line $lineNumber: expected NAME=COLOR (for example Prod=#EB4268).',
      );
    }
    final rawName = trimmed.substring(0, eq).trim();
    final rawColor = trimmed.substring(eq + 1).trim();
    final cleanName = normalizeName(rawName);
    if (cleanName == null) {
      throw FormatException('Line $lineNumber: invalid color name "$rawName".');
    }
    final argb = tryParseHexColor(rawColor);
    if (argb == null) {
      throw FormatException(
        'Line $lineNumber: invalid hex color "$rawColor" '
        '(use #RGB, #ARGB, #RRGGBB, or #AARRGGBB).',
      );
    }
    return TabColorEntry(name: cleanName, argb: argb);
  }

  static TabColorEntry? _tryParseMappingLine(String rawLine) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) return null;
    final eq = trimmed.lastIndexOf('=');
    if (eq <= 0) return null;
    final cleanName = normalizeName(trimmed.substring(0, eq));
    final argb = tryParseHexColor(trimmed.substring(eq + 1));
    if (cleanName == null || argb == null) return null;
    return TabColorEntry(name: cleanName, argb: argb);
  }

  /// Validates and trims a candidate swatch name, returning `null` if empty,
  /// starting with `#`, containing `=` or control characters, or exceeding
  /// [TabColorEntry.maxNameLength].
  static String? normalizeName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > TabColorEntry.maxNameLength) {
      return null;
    }
    if (trimmed.startsWith('#') || trimmed.contains('=')) return null;
    for (var i = 0; i < trimmed.length; i++) {
      final code = trimmed.codeUnitAt(i);
      if (code < 0x20 || code == 0x7F) return null;
    }
    return trimmed;
  }

  /// Parses `#RGB`, `#ARGB`, `#RRGGBB`, or `#AARRGGBB` (leading `#` optional)
  /// into a packed 32-bit `0xAARRGGBB` integer, or returns `null` if invalid.
  static int? tryParseHexColor(String raw) {
    final trimmed = raw.trim();
    final digits = trimmed.startsWith('#') ? trimmed.substring(1) : trimmed;
    if (_hex6Pattern.hasMatch(digits)) {
      return 0xFF000000 | int.parse(digits, radix: 16);
    }
    if (_hex8Pattern.hasMatch(digits)) {
      return int.parse(digits, radix: 16) & 0xFFFFFFFF;
    }
    if (_hex3Pattern.hasMatch(digits)) {
      final r = _expandNibble(digits[0]);
      final g = _expandNibble(digits[1]);
      final b = _expandNibble(digits[2]);
      return 0xFF000000 | (r << 16) | (g << 8) | b;
    }
    if (_hex4Pattern.hasMatch(digits)) {
      final a = _expandNibble(digits[0]);
      final r = _expandNibble(digits[1]);
      final g = _expandNibble(digits[2]);
      final b = _expandNibble(digits[3]);
      return (a << 24) | (r << 16) | (g << 8) | b;
    }
    return null;
  }

  static int _expandNibble(String hexDigit) {
    final nibble = int.parse(hexDigit, radix: 16);
    return (nibble << 4) | nibble;
  }

  /// Formats [argb] as `#RRGGBB` when fully opaque (`0xFF` alpha), or
  /// `#AARRGGBB` when translucent.
  static String formatHexColor(int argb) {
    final packed = argb & 0xFFFFFFFF;
    final alpha = (packed >>> 24) & 0xFF;
    if (alpha == 0xFF) {
      final rgb = packed & 0x00FFFFFF;
      return '#${rgb.toRadixString(16).toUpperCase().padLeft(6, '0')}';
    }
    return '#${packed.toRadixString(16).toUpperCase().padLeft(8, '0')}';
  }

  /// Scales [argb]'s alpha channel by [opacityMultiplier] in `[0.0, 1.0]`.
  static int applyOpacity(int argb, double opacityMultiplier) {
    final clamped = opacityMultiplier.isFinite
        ? opacityMultiplier.clamp(0.0, 1.0).toDouble()
        : 1.0;
    final baseAlpha = (argb >>> 24) & 0xFF;
    final scaledAlpha = (baseAlpha * clamped).round().clamp(0, 255);
    return (scaledAlpha << 24) | (argb & 0x00FFFFFF);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TabColorPalette && listEquals(other.entries, entries);

  @override
  int get hashCode => Object.hashAll(entries);
}

/// One tab-title auto-coloring rule mapping an exact, glob, or regular
/// expression [pattern] to a palette color name or hex color [colorRef].
final class TabAutoColorRule {
  /// Maximum permitted character length for [pattern].
  static const int maxPatternLength = TitlePatternMatcher.maxPatternLength;

  /// Exact title, glob (`prod-*`, `*pwsh.exe`), or regex (`.*/pwsh.exe`,
  /// `/^ssh\b/`).
  final String pattern;

  /// Referenced palette color name (e.g. `Malibu`) or hex color (`#8000A4FF`).
  final String colorRef;

  /// Creates an immutable [TabAutoColorRule].
  const TabAutoColorRule({required this.pattern, required this.colorRef});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TabAutoColorRule &&
          other.pattern == pattern &&
          other.colorRef == colorRef;

  @override
  int get hashCode => Object.hash(pattern, colorRef);

  @override
  String toString() => 'TabAutoColorRule($pattern=$colorRef)';
}

final class _CompiledAutoColorRule {
  final TabAutoColorRule rule;
  final CompiledTitlePattern compiledPattern;
  final int? directHexArgb;

  const _CompiledAutoColorRule({
    required this.rule,
    required this.compiledPattern,
    this.directHexArgb,
  });

  bool matches(String title) => compiledPattern.matches(title);
}

/// Ordered, immutable collection of tab-title auto-coloring rules
/// (`PATTERN=COLOR_OR_NAME`) with patterns pre-compiled once at construction.
final class TabAutoColorRules {
  /// Maximum number of auto-color rules retained when constructing or decoding.
  static const int maxRules = 64;

  /// Empty rule set (no automatic tab coloring).
  static final TabAutoColorRules empty = TabAutoColorRules.fromRules(
    const <TabAutoColorRule>[],
  );

  /// Ordered unmodifiable auto-color rules.
  final List<TabAutoColorRule> rules;

  final List<_CompiledAutoColorRule> _compiled;

  TabAutoColorRules._(this.rules, this._compiled);

  /// Builds a validated [TabAutoColorRules] from [rules], deduplicating by
  /// case-insensitive pattern, dropping invalid regexes, and pre-compiling all
  /// glob/regex patterns once.
  factory TabAutoColorRules.fromRules(Iterable<TabAutoColorRule> rules) {
    final deduped = <TabAutoColorRule>[];
    final indexByLower = <String, int>{};
    for (final raw in rules) {
      final cleanPattern = normalizePattern(raw.pattern);
      final cleanColor = _normalizeColorRef(raw.colorRef);
      if (cleanPattern == null ||
          cleanColor == null ||
          !_isValidPattern(cleanPattern)) {
        continue;
      }
      final normalized = TabAutoColorRule(
        pattern: cleanPattern,
        colorRef: cleanColor,
      );
      final lower = cleanPattern.toLowerCase();
      final existingIdx = indexByLower[lower];
      if (existingIdx != null) {
        deduped[existingIdx] = normalized;
      } else if (deduped.length < maxRules) {
        indexByLower[lower] = deduped.length;
        deduped.add(normalized);
      }
    }
    final frozen = deduped.isEmpty
        ? const <TabAutoColorRule>[]
        : List<TabAutoColorRule>.unmodifiable(deduped);
    final compiled = List<_CompiledAutoColorRule>.unmodifiable(
      <_CompiledAutoColorRule>[for (final rule in frozen) _compileRule(rule)],
    );
    return TabAutoColorRules._(frozen, compiled);
  }

  /// Whether zero rules are configured.
  bool get isEmpty => rules.isEmpty;

  /// Number of configured rules.
  int get length => rules.length;

  /// Returns a new rule list with [rule] inserted or replacing an existing
  /// rule matching [replacePattern] (or `rule.pattern`, case-insensitively).
  TabAutoColorRules withRule(TabAutoColorRule rule, {String? replacePattern}) {
    final cleanPattern = normalizePattern(rule.pattern);
    if (cleanPattern == null) {
      throw FormatException('Invalid rule pattern "${rule.pattern}".');
    }
    validatePattern(cleanPattern);
    final cleanColor = _normalizeColorRef(rule.colorRef);
    if (cleanColor == null) {
      throw FormatException('Invalid color reference "${rule.colorRef}".');
    }
    final normalized = TabAutoColorRule(
      pattern: cleanPattern,
      colorRef: cleanColor,
    );
    final targetLower = (replacePattern ?? cleanPattern).trim().toLowerCase();
    final next = <TabAutoColorRule>[];
    var replaced = false;
    for (final existing in rules) {
      final lower = existing.pattern.toLowerCase();
      if (lower == targetLower) {
        if (!replaced) {
          next.add(normalized);
          replaced = true;
        }
        continue;
      }
      if (lower == cleanPattern.toLowerCase()) continue;
      next.add(existing);
    }
    if (!replaced) {
      if (next.length >= maxRules) {
        throw const FormatException(
          'Auto-color rules support at most $maxRules entries.',
        );
      }
      next.add(normalized);
    }
    return TabAutoColorRules.fromRules(next);
  }

  /// Returns a new rule list with any rule matching [pattern]
  /// (case-insensitively) removed.
  TabAutoColorRules withoutPattern(String pattern) {
    final targetLower = pattern.trim().toLowerCase();
    return TabAutoColorRules.fromRules(<TabAutoColorRule>[
      for (final rule in rules)
        if (rule.pattern.toLowerCase() != targetLower) rule,
    ]);
  }

  /// Returns the first [TabAutoColorRule] whose pattern matches [title], or
  /// `null` if none match.
  TabAutoColorRule? findMatchingRule(String title) {
    for (final compiled in _compiled) {
      if (compiled.matches(title)) return compiled.rule;
    }
    return null;
  }

  /// Returns the first [TabAutoColorRule] whose pattern matches [title] and
  /// resolves to a valid color against [palette] (or direct hex), or `null` if
  /// none resolve.
  TabAutoColorRule? matchRule(
    String title, {
    required TabColorPalette palette,
  }) {
    for (final compiled in _compiled) {
      if (!compiled.matches(title)) continue;
      if (palette.findByName(compiled.rule.colorRef) != null ||
          compiled.directHexArgb != null) {
        return compiled.rule;
      }
    }
    return null;
  }

  /// Matches [title] against rules in order and resolves the winning color
  /// against [palette] (or direct hex).
  ///
  /// Returns `null` when no rule matches or a referenced palette name does not
  /// exist.
  ({String? colorName, int argb})? match(
    String title, {
    required TabColorPalette palette,
  }) {
    for (final compiled in _compiled) {
      if (!compiled.matches(title)) continue;
      if (palette.findByName(compiled.rule.colorRef) case final entry?) {
        return (colorName: entry.name, argb: entry.argb);
      }
      if (compiled.directHexArgb case final argb?) {
        return (colorName: null, argb: argb);
      }
    }
    return null;
  }

  /// Serializes rules as an ordered `PATTERN -> COLOR_OR_NAME` map for JSON.
  Map<String, String> toJsonMap() => <String, String>{
    for (final rule in rules) rule.pattern: rule.colorRef,
  };

  /// Decodes [TabAutoColorRules] from persisted JSON ([raw]), supporting both
  /// `{"pattern": "color"}` objects and `["pattern=color"]` lists.
  static TabAutoColorRules fromJson(Object? raw) => switch (raw) {
    final Map<Object?, Object?> map => _fromJsonMap(map),
    final List<Object?> list => _fromJsonList(list),
    _ => empty,
  };

  static TabAutoColorRules _fromJsonMap(Map<Object?, Object?> map) {
    final parsed = <TabAutoColorRule>[];
    for (final MapEntry(:key, :value) in map.entries) {
      if (key is! String || value is! String) continue;
      final cleanPattern = normalizePattern(key);
      final cleanColor = _normalizeColorRef(value);
      if (cleanPattern == null ||
          cleanColor == null ||
          !_isValidPattern(cleanPattern)) {
        continue;
      }
      parsed.add(TabAutoColorRule(pattern: cleanPattern, colorRef: cleanColor));
    }
    return parsed.isEmpty ? empty : TabAutoColorRules.fromRules(parsed);
  }

  static TabAutoColorRules _fromJsonList(List<Object?> list) {
    final parsed = <TabAutoColorRule>[];
    for (final item in list) {
      final rule = _tryParseJsonRuleLine(item);
      if (rule != null) parsed.add(rule);
    }
    return parsed.isEmpty ? empty : TabAutoColorRules.fromRules(parsed);
  }

  static TabAutoColorRule? _tryParseJsonRuleLine(Object? item) {
    if (item is! String) return null;
    final trimmed = item.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) return null;
    final eq = trimmed.lastIndexOf('=');
    if (eq <= 0) return null;
    final cleanPattern = normalizePattern(trimmed.substring(0, eq));
    final cleanColor = _normalizeColorRef(trimmed.substring(eq + 1));
    if (cleanPattern == null ||
        cleanColor == null ||
        !_isValidPattern(cleanPattern)) {
      return null;
    }
    return TabAutoColorRule(pattern: cleanPattern, colorRef: cleanColor);
  }

  static String? _normalizeColorRef(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('#')) {
      final argb = TabColorPalette.tryParseHexColor(trimmed);
      return argb == null ? null : TabColorPalette.formatHexColor(argb);
    }
    return TabColorPalette.normalizeName(trimmed);
  }

  /// Validates and trims a candidate match pattern.
  static String? normalizePattern(String raw) =>
      TitlePatternMatcher.normalizePattern(raw);

  /// Classifies [pattern] into exact, glob, or regular expression matching.
  static TabColorMatchKind classifyPattern(String pattern) =>
      TitlePatternMatcher.classifyPattern(pattern);

  /// Validates that any regex in [pattern] compiles cleanly and avoids
  /// catastrophic backtracking constructs, throwing [FormatException] if invalid.
  static void validatePattern(String pattern) =>
      TitlePatternMatcher.validatePattern(pattern);

  static bool _isValidPattern(String pattern) =>
      TitlePatternMatcher.isValidPattern(pattern);

  static _CompiledAutoColorRule _compileRule(TabAutoColorRule rule) {
    final directHex = rule.colorRef.startsWith('#')
        ? TabColorPalette.tryParseHexColor(rule.colorRef)
        : null;
    return _CompiledAutoColorRule(
      rule: rule,
      compiledPattern: TitlePatternMatcher.compile(rule.pattern),
      directHexArgb: directHex,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TabAutoColorRules && listEquals(other.rules, rules);

  @override
  int get hashCode => Object.hashAll(rules);
}
