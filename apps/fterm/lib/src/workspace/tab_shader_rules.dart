import 'package:flutter/foundation.dart' show listEquals;

import 'title_pattern_matcher.dart';

/// Resolution source of the effective user shader configuration for a tab or
/// pane.
enum TabShaderSource {
  /// No manual pin or matching auto-shader rule; inherits workspace globals.
  workspaceDefault,

  /// Matched an active [TabAutoShaderRule] for the tab or pane title.
  autoRule,

  /// Manually pinned non-empty [TabShaderSpec] on the tab.
  pinned,

  /// Manually pinned [TabShaderSpec.none] disabling both auto-rules and
  /// workspace global shaders for the tab.
  pinnedNone,

  /// User explicitly cleared an auto-matched tab to suppress auto-shaders
  /// until pinned, renamed, or matched by a newly saved rule.
  autoSuppressed,
}

/// Immutable per-tab or auto-rule shader chain specification.
///
/// An empty [backgroundChain] and empty [foregroundChain] (`[none]`) encodes
/// explicit **None**, which disables both auto-shader rules and workspace
/// global shaders for the target tab or pane.
final class TabShaderSpec {
  /// Maximum number of shader entries retained per stage (`backgroundChain` or
  /// `foregroundChain`).
  static const int maxPassesPerStage = 8;

  /// Canonical empty shader specification representing explicit **None**.
  static const TabShaderSpec none = TabShaderSpec._(
    backgroundChain: <String>[],
    foregroundChain: <String>[],
  );

  /// Ordered, normalized background shader preset names or file paths.
  final List<String> backgroundChain;

  /// Ordered, normalized foreground shader preset names or file paths.
  final List<String> foregroundChain;

  /// Optional per-tab/rule background opacity override clamped to `[0.0, 1.0]`.
  final double? backgroundOpacity;

  const TabShaderSpec._({
    required this.backgroundChain,
    required this.foregroundChain,
    this.backgroundOpacity,
  });

  /// Creates a normalized immutable [TabShaderSpec].
  ///
  /// Both chains trim entries, discard blank or control-character strings, and
  /// cap at [maxPassesPerStage] entries. Non-finite [backgroundOpacity] values
  /// normalize to `null`; finite values clamp to `[0.0, 1.0]`.
  factory TabShaderSpec({
    Iterable<String> backgroundChain = const <String>[],
    Iterable<String> foregroundChain = const <String>[],
    double? backgroundOpacity,
  }) {
    final normalizedBg = _normalizeChain(backgroundChain);
    final normalizedFg = _normalizeChain(foregroundChain);
    final normalizedOpacity = _normalizeOpacity(backgroundOpacity);
    if (normalizedBg.isEmpty &&
        normalizedFg.isEmpty &&
        normalizedOpacity == null) {
      return none;
    }
    return TabShaderSpec._(
      backgroundChain: normalizedBg,
      foregroundChain: normalizedFg,
      backgroundOpacity: normalizedOpacity,
    );
  }

  /// Whether both [backgroundChain] and [foregroundChain] are empty (explicit
  /// **None**).
  bool get isNone => backgroundChain.isEmpty && foregroundChain.isEmpty;

  /// Whether at least one background shader entry is configured.
  bool get hasBackground => backgroundChain.isNotEmpty;

  /// Whether at least one foreground shader entry is configured.
  bool get hasForeground => foregroundChain.isNotEmpty;

  /// Returns a normalized copy with selectively overridden fields.
  TabShaderSpec copyWith({
    Iterable<String>? backgroundChain,
    Iterable<String>? foregroundChain,
    double? backgroundOpacity,
    bool clearBackgroundOpacity = false,
  }) => TabShaderSpec(
    backgroundChain: backgroundChain ?? this.backgroundChain,
    foregroundChain: foregroundChain ?? this.foregroundChain,
    backgroundOpacity: clearBackgroundOpacity
        ? null
        : (backgroundOpacity ?? this.backgroundOpacity),
  );

  /// Serializes this specification as a JSON-compatible map.
  ///
  /// [TabShaderSpec.none] serializes compactly as `{}`.
  Map<String, Object?> toJsonMap() => <String, Object?>{
    if (backgroundChain.isNotEmpty) 'backgroundChain': backgroundChain,
    if (foregroundChain.isNotEmpty) 'foregroundChain': foregroundChain,
    'backgroundOpacity': ?backgroundOpacity,
  };

  /// Decodes a [TabShaderSpec] from untrusted JSON [raw], returning `null`
  /// when malformed or containing unrecognized structure.
  static TabShaderSpec? tryFromJson(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    if (raw.isEmpty) return none;
    final hasChainKey =
        raw.containsKey('backgroundChain') ||
        raw.containsKey('foregroundChain');
    final hasOpacityKey = raw.containsKey('backgroundOpacity');
    if (!hasChainKey && !hasOpacityKey) return null;

    final bg = _parseJsonChain(raw['backgroundChain']);
    final fg = _parseJsonChain(raw['foregroundChain']);
    if (bg == null || fg == null) return null;

    final rawOpacity = raw['backgroundOpacity'];
    if (rawOpacity != null && rawOpacity is! num) return null;
    final opacity = switch (rawOpacity) {
      final num value when value.isFinite => _normalizeOpacity(
        value.toDouble(),
      ),
      _ => null,
    };
    if (!hasChainKey && opacity == null) return null;

    return TabShaderSpec(
      backgroundChain: bg,
      foregroundChain: fg,
      backgroundOpacity: opacity,
    );
  }

  static List<String>? _parseJsonChain(Object? raw) {
    if (raw == null) return const <String>[];
    if (raw is! List<Object?>) return null;
    return <String>[
      for (final item in raw)
        if (item case final String value) value,
    ];
  }

  static List<String> _normalizeChain(Iterable<String> raw) {
    final seen = <String>{};
    final normalized = <String>[];
    for (final entry in raw) {
      if (normalized.length >= maxPassesPerStage) break;
      final clean = _normalizeEntry(entry);
      if (clean != null && seen.add(clean)) normalized.add(clean);
    }
    return normalized.isEmpty
        ? const <String>[]
        : List<String>.unmodifiable(normalized);
  }

  static String? _normalizeEntry(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    for (var i = 0; i < trimmed.length; i++) {
      final code = trimmed.codeUnitAt(i);
      if (code < 0x20 || code == 0x7F) return null;
    }
    return trimmed;
  }

  static double? _normalizeOpacity(double? value) =>
      value != null && value.isFinite ? value.clamp(0.0, 1.0).toDouble() : null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TabShaderSpec &&
          listEquals(other.backgroundChain, backgroundChain) &&
          listEquals(other.foregroundChain, foregroundChain) &&
          other.backgroundOpacity == backgroundOpacity;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(backgroundChain),
    Object.hashAll(foregroundChain),
    backgroundOpacity,
  );

  @override
  String toString() =>
      'TabShaderSpec(bg: $backgroundChain, fg: $foregroundChain, '
      'opacity: $backgroundOpacity)';
}

/// One tab-title auto-shader rule mapping an exact, glob, or regular
/// expression [pattern] to a [TabShaderSpec].
final class TabAutoShaderRule {
  /// Maximum permitted character length for [pattern].
  static const int maxPatternLength = TitlePatternMatcher.maxPatternLength;

  /// Exact title, glob (`prod-*`, `*pwsh.exe`), or regex (`.*/pwsh.exe`,
  /// `/^ssh\b/`).
  final String pattern;

  /// Shader chain and optional background opacity applied when [pattern]
  /// matches.
  final TabShaderSpec spec;

  /// Creates an immutable [TabAutoShaderRule].
  const TabAutoShaderRule({required this.pattern, required this.spec});

  /// Serializes this rule as a JSON-compatible map.
  Map<String, Object?> toJsonMap() => <String, Object?>{
    'pattern': pattern,
    'spec': spec.toJsonMap(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TabAutoShaderRule &&
          other.pattern == pattern &&
          other.spec == spec;

  @override
  int get hashCode => Object.hash(pattern, spec);

  @override
  String toString() => 'TabAutoShaderRule($pattern -> $spec)';
}

final class _CompiledAutoShaderRule {
  final TabAutoShaderRule rule;
  final CompiledTitlePattern compiledPattern;

  const _CompiledAutoShaderRule({
    required this.rule,
    required this.compiledPattern,
  });

  bool matches(String title) => compiledPattern.matches(title);
}

/// Ordered, immutable collection of tab-title auto-shader rules with patterns
/// pre-compiled once at construction via [TitlePatternMatcher].
final class TabAutoShaderRules {
  /// Maximum number of auto-shader rules retained when constructing or
  /// decoding.
  static const int maxRules = 64;

  /// Empty rule set (no automatic tab shaders).
  static final TabAutoShaderRules empty = TabAutoShaderRules.fromRules(
    const <TabAutoShaderRule>[],
  );

  /// Ordered unmodifiable auto-shader rules.
  final List<TabAutoShaderRule> rules;

  final List<_CompiledAutoShaderRule> _compiled;

  TabAutoShaderRules._(this.rules, this._compiled);

  /// Builds a validated [TabAutoShaderRules] from [rules], deduplicating by
  /// case-insensitive pattern, dropping invalid regexes, capping at [maxRules],
  /// and pre-compiling all patterns once.
  factory TabAutoShaderRules.fromRules(Iterable<TabAutoShaderRule> rules) {
    final deduped = <TabAutoShaderRule>[];
    final indexByLower = <String, int>{};
    for (final raw in rules) {
      final cleanPattern = TitlePatternMatcher.normalizePattern(raw.pattern);
      if (cleanPattern == null ||
          !TitlePatternMatcher.isValidPattern(cleanPattern)) {
        continue;
      }
      final normalized = TabAutoShaderRule(
        pattern: cleanPattern,
        spec: raw.spec,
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
        ? const <TabAutoShaderRule>[]
        : List<TabAutoShaderRule>.unmodifiable(deduped);
    final compiled = List<_CompiledAutoShaderRule>.unmodifiable(
      <_CompiledAutoShaderRule>[
        for (final rule in frozen)
          _CompiledAutoShaderRule(
            rule: rule,
            compiledPattern: TitlePatternMatcher.compile(rule.pattern),
          ),
      ],
    );
    return TabAutoShaderRules._(frozen, compiled);
  }

  /// Whether zero rules are configured.
  bool get isEmpty => rules.isEmpty;

  /// Whether at least one rule is configured.
  bool get isNotEmpty => rules.isNotEmpty;

  /// Number of configured rules.
  int get length => rules.length;

  /// Returns a new rule list with [rule] inserted or replacing an existing
  /// rule matching [replacePattern] (or `rule.pattern`, case-insensitively).
  ///
  /// Throws [FormatException] when `rule.pattern` is invalid or adding a new
  /// rule would exceed [maxRules].
  TabAutoShaderRules withRule(
    TabAutoShaderRule rule, {
    String? replacePattern,
  }) {
    final cleanPattern = TitlePatternMatcher.normalizePattern(rule.pattern);
    if (cleanPattern == null) {
      throw FormatException('Invalid rule pattern "${rule.pattern}".');
    }
    TitlePatternMatcher.validatePattern(cleanPattern);
    final normalized = TabAutoShaderRule(
      pattern: cleanPattern,
      spec: rule.spec,
    );
    final targetLower = (replacePattern ?? cleanPattern).trim().toLowerCase();
    final next = <TabAutoShaderRule>[];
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
          'Auto-shader rules support at most $maxRules entries.',
        );
      }
      next.add(normalized);
    }
    return TabAutoShaderRules.fromRules(next);
  }

  /// Returns a new rule list with any rule matching [pattern]
  /// (case-insensitively) removed.
  TabAutoShaderRules withoutPattern(String pattern) {
    final targetLower = pattern.trim().toLowerCase();
    return TabAutoShaderRules.fromRules(<TabAutoShaderRule>[
      for (final rule in rules)
        if (rule.pattern.toLowerCase() != targetLower) rule,
    ]);
  }

  /// Returns the first [TabAutoShaderRule] whose pattern matches [title], or
  /// `null` if none match.
  TabAutoShaderRule? findMatchingRule(String title) {
    for (final compiled in _compiled) {
      if (compiled.matches(title)) return compiled.rule;
    }
    return null;
  }

  /// Matches [title] against rules in order and returns the winning
  /// [TabShaderSpec], or `null` when no rule matches.
  TabShaderSpec? match(String title) => findMatchingRule(title)?.spec;

  /// Serializes rules as an ordered JSON list of `{pattern, spec}` maps.
  List<Map<String, Object?>> toJsonList() => <Map<String, Object?>>[
    for (final rule in rules) rule.toJsonMap(),
  ];

  /// Decodes [TabAutoShaderRules] from persisted JSON ([raw]), ignoring
  /// malformed entries and returning [empty] when no valid rules remain.
  static TabAutoShaderRules fromJson(Object? raw) {
    if (raw is! List<Object?>) return empty;
    final parsed = <TabAutoShaderRule>[];
    for (final item in raw) {
      final rule = _tryParseJsonRule(item);
      if (rule != null) parsed.add(rule);
    }
    return parsed.isEmpty ? empty : TabAutoShaderRules.fromRules(parsed);
  }

  static TabAutoShaderRule? _tryParseJsonRule(Object? item) {
    if (item is! Map<Object?, Object?>) return null;
    final rawPattern = item['pattern'];
    if (rawPattern is! String) return null;
    final cleanPattern = TitlePatternMatcher.normalizePattern(rawPattern);
    if (cleanPattern == null ||
        !TitlePatternMatcher.isValidPattern(cleanPattern)) {
      return null;
    }
    final spec = TabShaderSpec.tryFromJson(item['spec']);
    if (spec == null) return null;
    return TabAutoShaderRule(pattern: cleanPattern, spec: spec);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TabAutoShaderRules && listEquals(other.rules, rules);

  @override
  int get hashCode => Object.hashAll(rules);
}
