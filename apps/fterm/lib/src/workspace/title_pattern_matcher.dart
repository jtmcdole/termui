/// Pattern interpretation kind for tab-title auto-matching rules.
enum TabMatchKind {
  /// Exact case-insensitive title match (e.g. `Prod`, `zsh`).
  exact,

  /// Glob wildcard match (`*` and `?`, e.g. `prod-*`, `*pwsh.exe`).
  glob,

  /// Regular expression match (explicit `/pattern/` or regex syntax such as
  /// `.*/pwsh.exe`).
  regex,
}

/// Policy controlling when tab-title auto-match rules evaluate against titles.
enum TabAutoMatchMode {
  /// Disable automatic matching without deleting saved rules.
  off('off'),

  /// Latch the first matching rule when a tab or pane opens (or is pinned via
  /// Rename), ignoring subsequent live shell title changes.
  onOpen('onOpen'),

  /// Re-evaluate rules continuously as live shell titles change.
  live('live');

  /// Canonical JSON wire identifier stored in `fterm.preferences.v1`.
  final String wireName;

  const TabAutoMatchMode(this.wireName);

  /// Parses [raw] from its [wireName] (or snake_case alias), defaulting to
  /// [live].
  static TabAutoMatchMode fromWireName(Object? raw) => switch (raw) {
    'off' => .off,
    'onOpen' || 'on_open' => .onOpen,
    _ => .live,
  };
}

/// A pre-compiled tab-title pattern created by [TitlePatternMatcher.compile].
final class CompiledTitlePattern {
  /// Canonical trimmed source pattern.
  final String pattern;

  /// Interpreted matching mode for [pattern].
  final TabMatchKind kind;

  final String _lowerPattern;
  final RegExp? _regex;

  const CompiledTitlePattern._({
    required this.pattern,
    required this.kind,
    required this._lowerPattern,
    this._regex,
  });

  /// Returns `true` when [title] matches this compiled pattern.
  ///
  /// Input titles are trimmed, capped at
  /// [TitlePatternMatcher.maxMatchedTitleLength] characters to bound regex
  /// matching work on untrusted OSC 0/2 titles, and also matched with Windows
  /// backslashes normalized to forward slashes.
  bool matches(String title) {
    final raw = title.trim();
    if (raw.isEmpty) return false;
    final trimmed = raw.length > TitlePatternMatcher.maxMatchedTitleLength
        ? raw.substring(0, TitlePatternMatcher.maxMatchedTitleLength)
        : raw;
    if (kind == .exact) {
      return trimmed.replaceAll(r'\', '/').toLowerCase() == _lowerPattern;
    }
    final regex = _regex;
    if (regex == null) return false;
    if (regex.hasMatch(trimmed)) return true;
    if (trimmed.contains(r'\')) {
      return regex.hasMatch(trimmed.replaceAll(r'\', '/'));
    }
    return false;
  }
}

/// Shared pure-Dart tab-title pattern validation, compilation, and rule-update
/// reconciliation helpers used by both Tab Colors and Tab Shaders.
abstract final class TitlePatternMatcher {
  /// Maximum permitted character length for a title match pattern.
  static const int maxPatternLength = 128;

  /// Maximum title length passed into regex/glob matching to cap worst-case
  /// backtracking on long untrusted OSC 0/2 terminal titles.
  static const int maxMatchedTitleLength = 512;

  static final RegExp _regexMetaPattern = RegExp(r'(\.\*|\.\+|\[|\(|\||\^|\$)');
  static final RegExp _globEscapePattern = RegExp(r'[.+^${}()|[\]\\]');

  /// Validates and trims a candidate match pattern.
  ///
  /// Returns `null` when empty, longer than [maxPatternLength], starting with
  /// `#`, containing `=`, or containing ASCII control characters.
  static String? normalizePattern(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > maxPatternLength) {
      return null;
    }
    if (trimmed.startsWith('#') || trimmed.contains('=')) return null;
    for (var i = 0; i < trimmed.length; i++) {
      final code = trimmed.codeUnitAt(i);
      if (code < 0x20 || code == 0x7F) return null;
    }
    return trimmed;
  }

  /// Classifies [pattern] into exact, glob, or regular expression matching.
  static TabMatchKind classifyPattern(String pattern) {
    final trimmed = pattern.trim();
    if (trimmed.length >= 2 &&
        trimmed.startsWith('/') &&
        trimmed.endsWith('/')) {
      return .regex;
    }
    if (_regexMetaPattern.hasMatch(trimmed)) return .regex;
    if (trimmed.contains('*') || trimmed.contains('?')) return .glob;
    return .exact;
  }

  /// Validates that any regex in [pattern] compiles cleanly and avoids
  /// catastrophic backtracking constructs, throwing [FormatException] if
  /// invalid.
  static void validatePattern(String pattern) {
    if (classifyPattern(pattern) != .regex) return;
    _compileValidatedRegex(pattern.trim());
  }

  /// Returns `true` when [pattern] passes [validatePattern].
  static bool isValidPattern(String pattern) {
    try {
      validatePattern(pattern);
      return true;
    } on FormatException {
      return false;
    }
  }

  /// Compiles [pattern] into a reusable [CompiledTitlePattern].
  ///
  /// Throws [FormatException] when [pattern] is an invalid or unsupported
  /// regular expression.
  static CompiledTitlePattern compile(String pattern) {
    final trimmed = pattern.trim();
    final kind = classifyPattern(trimmed);
    final lower = trimmed.replaceAll(r'\', '/').toLowerCase();
    return switch (kind) {
      .exact => CompiledTitlePattern._(
        pattern: trimmed,
        kind: .exact,
        lowerPattern: lower,
      ),
      .glob => CompiledTitlePattern._(
        pattern: trimmed,
        kind: .glob,
        lowerPattern: lower,
        regex: _compileGlob(trimmed),
      ),
      .regex => CompiledTitlePattern._(
        pattern: trimmed,
        kind: .regex,
        lowerPattern: lower,
        regex: _compileValidatedRegex(trimmed),
      ),
    };
  }

  /// Produces a safe initial rule pattern pre-filled from [title] so titles
  /// containing regex metacharacters (such as `Program Files (x86)`) match
  /// literally when saved.
  static String initialPatternForTitle(String title) {
    final trimmed = title.trim();
    if (classifyPattern(trimmed) != .regex) return trimmed;
    final escaped = RegExp.escape(trimmed.replaceAll(r'\', '/'));
    if (classifyPattern(escaped) != .regex ||
        (escaped.startsWith('/') && escaped.endsWith('/'))) {
      return '^$escaped\$';
    }
    return escaped;
  }

  /// Computes the lowercase pattern keys that were added or had their mapped
  /// value modified between [previous] and [next].
  static Set<String> addedOrChangedPatterns<T>({
    required Iterable<({String pattern, T value})> previous,
    required Iterable<({String pattern, T value})> next,
  }) {
    final prevByLower = <String, T>{
      for (final entry in previous) entry.pattern.toLowerCase(): entry.value,
    };
    final changed = <String>{};
    for (final entry in next) {
      final lower = entry.pattern.toLowerCase();
      if (!prevByLower.containsKey(lower) ||
          prevByLower[lower] != entry.value) {
        changed.add(lower);
      }
    }
    return changed;
  }

  /// Returns `true` when a tab or pane should release its manual pin or clear
  /// suppression to adopt the winning rule after a rule-list update.
  ///
  /// Captures the `#671` promotion invariant: promote when the winning pattern
  /// is in [changedPatterns], or when this is the originating promoted tab
  /// ([isPromotedTab]) whose winning pattern matches its prior unchanged rule.
  static bool shouldPromoteForRuleUpdate({
    required String winningPatternLower,
    required Set<String> changedPatterns,
    required bool isPromotedTab,
    required String? previousWinningPatternLower,
  }) {
    final isOriginRuleUnchanged =
        isPromotedTab && previousWinningPatternLower == winningPatternLower;
    return isOriginRuleUnchanged ||
        changedPatterns.contains(winningPatternLower);
  }

  static RegExp _compileValidatedRegex(String trimmed) {
    final source = _extractRegexSource(trimmed);
    if (source.isEmpty) {
      throw FormatException(
        'Invalid regex "$trimmed": pattern cannot be empty.',
      );
    }
    if (_hasNestedQuantifierOrBackref(source)) {
      throw FormatException(
        'Unsupported regex "$trimmed": nested quantifiers, quantified '
        'alternations, and backreferences are not allowed.',
      );
    }
    try {
      return RegExp(source, caseSensitive: false);
    } on FormatException catch (e) {
      throw FormatException('Invalid regex "$trimmed": ${e.message}');
    }
  }

  static bool _isQuantifierCode(int code) =>
      code == 0x2A /* * */ || code == 0x2B /* + */ || code == 0x7B /* { */;

  static bool _isBackrefEscape(int ch, {required bool inCharClass}) =>
      !inCharClass && ((ch >= 0x31 && ch <= 0x39) || ch == 0x6B /* k */ );

  static bool _isInnerGroupQuantifier(int ch, {required bool afterGroupOpen}) =>
      _isQuantifierCode(ch) ||
      ch == 0x7C /* | */ ||
      (ch == 0x3F /* ? */ && !afterGroupOpen);

  static bool _hasNestedQuantifierOrBackref(String source) {
    final groupHasQuantifier = <bool>[];
    var escaped = false;
    var inCharClass = false;
    var afterGroupOpen = false;
    for (var i = 0; i < source.length; i++) {
      final ch = source.codeUnitAt(i);
      if (escaped) {
        escaped = false;
        afterGroupOpen = false;
        if (_isBackrefEscape(ch, inCharClass: inCharClass)) return true;
        continue;
      }
      if (ch == 0x5C /* \ */ ) {
        escaped = true;
        afterGroupOpen = false;
        continue;
      }
      if (inCharClass) {
        inCharClass = ch != 0x5D /* ] */;
        afterGroupOpen = false;
        continue;
      }
      if (_stepGroupQuantifier(
        source,
        i,
        ch,
        groupHasQuantifier,
        afterGroupOpen: afterGroupOpen,
      )) {
        return true;
      }
      afterGroupOpen = ch == 0x28 /* ( */;
      if (ch == 0x5B /* [ */ ) inCharClass = true;
    }
    return false;
  }

  static bool _stepGroupQuantifier(
    String source,
    int index,
    int ch,
    List<bool> stack, {
    required bool afterGroupOpen,
  }) {
    if (ch == 0x28 /* ( */ ) {
      stack.add(false);
      return false;
    }
    if (ch == 0x29 /* ) */ ) {
      if (stack.isEmpty) return false;
      final innerQuantified = stack.removeLast();
      final nextIsQuantifier =
          index + 1 < source.length &&
          _isQuantifierCode(source.codeUnitAt(index + 1));
      if (innerQuantified && nextIsQuantifier) return true;
      if ((innerQuantified || nextIsQuantifier) && stack.isNotEmpty) {
        stack[stack.length - 1] = true;
      }
      return false;
    }
    if (_isInnerGroupQuantifier(ch, afterGroupOpen: afterGroupOpen) &&
        stack.isNotEmpty) {
      stack[stack.length - 1] = true;
    }
    return false;
  }

  static String _extractRegexSource(String trimmed) {
    if (trimmed.length >= 2 &&
        trimmed.startsWith('/') &&
        trimmed.endsWith('/')) {
      return trimmed.substring(1, trimmed.length - 1);
    }
    return '^(?:$trimmed)\$';
  }

  static RegExp _compileGlob(String glob) {
    final normalized = glob.replaceAll(r'\', '/');
    final buf = StringBuffer('^');
    var prevWasStar = false;
    for (var i = 0; i < normalized.length; i++) {
      final ch = normalized[i];
      if (ch == '*') {
        if (!prevWasStar) buf.write('.*');
        prevWasStar = true;
        continue;
      }
      prevWasStar = false;
      if (ch == '?') {
        buf.write('.');
      } else if (_globEscapePattern.hasMatch(ch)) {
        buf.write('\\$ch');
      } else {
        buf.write(ch);
      }
    }
    buf.write(r'$');
    return RegExp(buf.toString(), caseSensitive: false);
  }
}
