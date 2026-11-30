/// Pure-Dart validation, parsing, and formatting for subprocess `KEY=VALUE`
/// environment overrides.
abstract final class EnvironmentOverrides {
  // Matches a POSIX/Windows-safe environment variable identifier.
  static final RegExp _namePattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

  // Matches an optional shell `export ` prefix at the start of an env line.
  static final RegExp _exportPrefixPattern = RegExp(r'^export\s+');

  /// Whether [name] is a valid environment variable identifier
  /// (`[A-Za-z_][A-Za-z0-9_]*`).
  static bool isValidName(String name) => _namePattern.hasMatch(name);

  /// Whether [value] is safe for single-line `KEY=VALUE` formatting and
  /// subprocess environment injection (contains no NUL bytes or line breaks).
  static bool isValidValue(String value) =>
      !value.contains('\x00') && !value.contains('\n') && !value.contains('\r');

  /// Validates every entry in [environment] and returns an unmodifiable copy.
  ///
  /// Throws [ArgumentError] when any key fails [isValidName] or any value fails
  /// [isValidValue].
  static Map<String, String> validate(
    Map<String, String> environment, {
    String argumentName = 'environment',
  }) {
    if (environment.isEmpty) return const <String, String>{};
    for (final MapEntry(:key, :value) in environment.entries) {
      if (!isValidName(key)) {
        throw ArgumentError.value(
          key,
          argumentName,
          'Invalid environment variable name.',
        );
      }
      if (!isValidValue(value)) {
        throw ArgumentError.value(
          key,
          argumentName,
          'Environment variable value must not contain NUL bytes or line breaks.',
        );
      }
    }
    return Map<String, String>.unmodifiable(environment);
  }

  /// Merges [overrides] on top of [base], replacing matching keys
  /// case-insensitively when [caseInsensitive] is `true` (Windows).
  static Map<String, String> merge(
    Map<String, String> base,
    Map<String, String> overrides, {
    bool caseInsensitive = false,
  }) {
    if (overrides.isEmpty) return Map<String, String>.unmodifiable(base);
    if (!caseInsensitive) {
      return Map<String, String>.unmodifiable(<String, String>{
        ...base,
        ...overrides,
      });
    }
    final dedupedOverrides = <String, String>{};
    final keyByLower = <String, String>{};
    for (final MapEntry(:key, :value) in overrides.entries) {
      final lower = key.toLowerCase();
      final previous = keyByLower[lower];
      if (previous != null) dedupedOverrides.remove(previous);
      keyByLower[lower] = key;
      dedupedOverrides[key] = value;
    }
    return Map<String, String>.unmodifiable(<String, String>{
      for (final MapEntry(:key, :value) in base.entries)
        if (!keyByLower.containsKey(key.toLowerCase())) key: value,
      ...dedupedOverrides,
    });
  }

  /// Parses newline-delimited `KEY=VALUE` environment overrides.
  ///
  /// Blank lines and `#` comments are ignored. An optional leading `export `
  /// prefix is stripped, and matching outer single or double quotes around
  /// values are unwrapped without performing shell expansion. Throws
  /// [FormatException] on malformed lines, invalid variable names, or invalid
  /// values.
  static Map<String, String> parseText(String raw) {
    final out = <String, String>{};
    for (final rawLine in raw.split('\n')) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final entry = trimmed.replaceFirst(_exportPrefixPattern, '');
      final eq = entry.indexOf('=');
      if (eq <= 0) {
        throw FormatException(
          'Invalid environment entry "$trimmed": expected KEY=VALUE.',
        );
      }
      final key = entry.substring(0, eq).trim();
      if (!isValidName(key)) {
        throw FormatException('Invalid environment variable name "$key".');
      }
      final value = _unquoteValue(entry.substring(eq + 1).trim());
      if (!isValidValue(value)) {
        throw FormatException(
          'Environment variable "$key" must not contain NUL bytes or line breaks.',
        );
      }
      out[key] = value;
    }
    return Map<String, String>.unmodifiable(out);
  }

  /// Formats validated [environment] entries as newline-delimited `KEY=VALUE`
  /// lines that round-trip losslessly through [parseText].
  ///
  /// Throws [ArgumentError] if any entry fails [validate].
  static String formatText(Map<String, String> environment) {
    final validated = validate(environment);
    if (validated.isEmpty) return '';
    final lines = <String>[
      for (final MapEntry(:key, :value) in validated.entries)
        '$key=${_quoteValueIfNeeded(value)}',
    ];
    return lines.join('\n');
  }

  static String _unquoteValue(String raw) {
    if (raw.length < 2) return raw;
    final first = raw.codeUnitAt(0);
    final last = raw.codeUnitAt(raw.length - 1);
    if ((first == 0x22 && last == 0x22) || (first == 0x27 && last == 0x27)) {
      return raw.substring(1, raw.length - 1);
    }
    return raw;
  }

  static String _quoteValueIfNeeded(String value) {
    if (value.isEmpty) return '';
    final hasOuterSpace = value.trim() != value;
    final hasOuterQuotes =
        value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")));
    if (!hasOuterSpace && !hasOuterQuotes) return value;
    if (!value.startsWith("'") && !value.endsWith("'")) return "'$value'";
    return '"$value"';
  }
}
