import 'package:termui/termui.dart'
    show Color, CustomPaletteOverrides, TerminalColorTheme, TerminalContrast;

import 'theme_catalog_models.dart' show blendSrgbColors;

/// Exception thrown when parsing a Ghostty key-value theme file fails.
final class ThemeParseException implements FormatException {
  @override
  final String message;

  @override
  final Object? source;

  @override
  final int? offset;

  /// Creates a [ThemeParseException].
  const ThemeParseException(this.message, {this.source, this.offset});

  @override
  String toString() => offset == null
      ? 'ThemeParseException: $message'
      : 'ThemeParseException (at offset $offset): $message';
}

/// Pure-Dart parser and formatter for Ghostty key-value terminal theme files.
abstract final class GhosttyThemeParser {
  /// Parses Ghostty key-value [content] into a [TerminalColorTheme].
  ///
  /// Requires `background`, `foreground`, and all 16 `palette = 0..15` colors.
  /// Supports `#RRGGBB` and bare `RRGGBB` values, ignores blank and `#` comment
  /// lines, and applies deterministic fallbacks for omitted or Ghostty keyword
  /// (`cell-foreground` / `cell-background`) cursor and selection fields.
  static TerminalColorTheme parse(
    String content, {
    required String id,
    required String name,
  }) {
    final fields = _parseLines(content);
    final bg = fields.background;
    final fg = fields.foreground;
    if (bg == null) {
      throw const ThemeParseException('Missing required "background" color.');
    }
    if (fg == null) {
      throw const ThemeParseException('Missing required "foreground" color.');
    }
    final ansi = <Color>[];
    for (var i = 0; i < 16; i++) {
      final color = fields.palette[i];
      if (color == null) {
        throw ThemeParseException('Missing required "palette = $i" color.');
      }
      ansi.add(color);
    }
    final cursorColor = _resolveKeywordOrHex(
      fields.rawCursorColor,
      fg: fg,
      bg: bg,
      fallback: fg,
      key: 'cursor-color',
    );
    final cursorTextColor = _resolveKeywordOrHex(
      fields.rawCursorText,
      fg: fg,
      bg: bg,
      fallback: bg,
      key: 'cursor-text',
    );
    final selectionBackground = _resolveKeywordOrHex(
      fields.rawSelectionBg,
      fg: fg,
      bg: bg,
      fallback: blendSrgbColors(bg, fg, 0.25),
      key: 'selection-background',
    );
    final selectionForeground = _resolveOptionalKeywordOrHex(
      fields.rawSelectionFg,
      bg: bg,
      key: 'selection-foreground',
    );
    return TerminalColorTheme(
      id: id,
      name: name,
      brightness: TerminalContrast.inferBrightness(bg),
      foreground: fg,
      background: bg,
      cursorColor: cursorColor,
      cursorTextColor: cursorTextColor,
      selectionBackground: selectionBackground,
      selectionForeground: selectionForeground,
      ansi: List<Color>.unmodifiable(ansi),
    );
  }

  /// Formats [theme] into a standard Ghostty key-value theme string.
  static String format(TerminalColorTheme theme) {
    final buf = StringBuffer();
    for (var i = 0; i < 16; i++) {
      final hex = CustomPaletteOverrides.formatHexRgb(theme.ansi[i]);
      buf.writeln('palette = $i=$hex');
    }
    buf.writeln(
      'background = ${CustomPaletteOverrides.formatHexRgb(theme.background)}',
    );
    buf.writeln(
      'foreground = ${CustomPaletteOverrides.formatHexRgb(theme.foreground)}',
    );
    buf.writeln(
      'cursor-color = ${CustomPaletteOverrides.formatHexRgb(theme.cursorColor)}',
    );
    buf.writeln(
      'cursor-text = ${CustomPaletteOverrides.formatHexRgb(theme.cursorTextColor)}',
    );
    buf.writeln(
      'selection-background = '
      '${CustomPaletteOverrides.formatHexRgb(theme.selectionBackground)}',
    );
    if (theme.selectionForeground case final selFg?) {
      buf.writeln(
        'selection-foreground = ${CustomPaletteOverrides.formatHexRgb(selFg)}',
      );
    }
    return buf.toString();
  }

  static _ParsedGhosttyFields _parseLines(String content) {
    final fields = _ParsedGhosttyFields();
    final lines = content.split('\n');
    for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      final line = lines[lineIndex].trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final eq = line.indexOf('=');
      if (eq <= 0) {
        throw ThemeParseException(
          'Malformed line ${lineIndex + 1}: expected "key = value".',
        );
      }
      final key = line.substring(0, eq).trim().toLowerCase();
      final value = _unquote(line.substring(eq + 1).trim());
      _applyKeyValue(fields, key, value, lineNumber: lineIndex + 1);
    }
    return fields;
  }

  static void _applyKeyValue(
    _ParsedGhosttyFields fields,
    String key,
    String value, {
    required int lineNumber,
  }) {
    switch (key) {
      case 'palette':
        _parsePaletteEntry(fields.palette, value, lineNumber: lineNumber);
      case 'background':
        fields.background = value.isEmpty
            ? null
            : _requireHex(value, key, lineNumber);
      case 'foreground':
        fields.foreground = value.isEmpty
            ? null
            : _requireHex(value, key, lineNumber);
      case 'cursor-color':
        fields.rawCursorColor = value;
      case 'cursor-text':
        fields.rawCursorText = value;
      case 'selection-background':
        fields.rawSelectionBg = value;
      case 'selection-foreground':
        fields.rawSelectionFg = value;
      default:
        break;
    }
  }

  static void _parsePaletteEntry(
    Map<int, Color> palette,
    String value, {
    required int lineNumber,
  }) {
    if (value.isEmpty) {
      palette.clear();
      return;
    }
    final eq = value.indexOf('=');
    if (eq <= 0) {
      throw ThemeParseException(
        'Malformed palette entry on line $lineNumber: "$value".',
      );
    }
    final index = int.tryParse(value.substring(0, eq).trim());
    if (index == null || index < 0 || index > 255) {
      throw ThemeParseException(
        'Invalid palette index on line $lineNumber: "$value".',
      );
    }
    final color = _requireHex(
      _unquote(value.substring(eq + 1).trim()),
      'palette[$index]',
      lineNumber,
    );
    if (index < 16) {
      palette[index] = color;
    }
  }

  static String _unquote(String raw) {
    if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
      return raw.substring(1, raw.length - 1).trim();
    }
    return raw;
  }

  static Color _requireHex(String raw, String key, int lineNumber) {
    final color = CustomPaletteOverrides.parseHexRgb(raw);
    if (color == null) {
      throw ThemeParseException(
        'Invalid hex color for "$key" on line $lineNumber: "$raw".',
      );
    }
    return color;
  }

  static Color _resolveKeywordOrHex(
    String? raw, {
    required Color fg,
    required Color bg,
    required Color fallback,
    required String key,
  }) {
    if (raw == null || raw.isEmpty) return fallback;
    final lower = raw.toLowerCase();
    if (lower == 'cell-foreground') return fg;
    if (lower == 'cell-background') return bg;
    final color = CustomPaletteOverrides.parseHexRgb(raw);
    if (color == null) {
      throw ThemeParseException('Invalid color value for "$key": "$raw".');
    }
    return color;
  }

  static Color? _resolveOptionalKeywordOrHex(
    String? raw, {
    required Color bg,
    required String key,
  }) {
    if (raw == null || raw.isEmpty) return null;
    final lower = raw.toLowerCase();
    if (lower == 'cell-foreground') return null;
    if (lower == 'cell-background') return bg;
    final color = CustomPaletteOverrides.parseHexRgb(raw);
    if (color == null) {
      throw ThemeParseException('Invalid color value for "$key": "$raw".');
    }
    return color;
  }
}

final class _ParsedGhosttyFields {
  final Map<int, Color> palette = <int, Color>{};
  Color? background;
  Color? foreground;
  String? rawCursorColor;
  String? rawCursorText;
  String? rawSelectionBg;
  String? rawSelectionFg;
}
