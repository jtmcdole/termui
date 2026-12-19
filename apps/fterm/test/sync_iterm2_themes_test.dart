import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/themes/ghostty_theme_parser.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:path/path.dart' as p;
import 'package:termui/termui.dart';
import 'package:yaml/yaml.dart';

import '../tool/sync_iterm2_themes.dart';
import '../tool/sync_iterm2_themes.dart' as sync_tool show main;

const String _sampleGhosttyDark = '''
# TokyoNight Storm sample
palette = 0=#1d202f
palette = 1=#f7768e
palette = 2=#9ece6a
palette = 3=#e0af68
palette = 4=#7aa2f7
palette = 5=#bb9af7
palette = 6=#7dcfff
palette = 7=#a9b1d6
palette = 8=#414868
palette = 9=#f7768e
palette = 10=#9ece6a
palette = 11=#e0af68
palette = 12=#7aa2f7
palette = 13=#bb9af7
palette = 14=#7dcfff
palette = 15=#c0caf5
background = #24283b
foreground = #c0caf5
cursor-color = #c0caf5
cursor-text = #1d202f
selection-background = #364a82
selection-foreground = #c0caf5
''';

const String _sampleGhosttyLight = '''
palette = 0=e9e9ed
palette = 1=f52a65
palette = 2=587539
palette = 3=8c6c3e
palette = 4=2e7de9
palette = 5=9854f1
palette = 6=007197
palette = 7=6172b0
palette = 8=a1a6c5
palette = 9=f52a65
palette = 10=587539
palette = 11=8c6c3e
palette = 12=2e7de9
palette = 13=9854f1
palette = 14=007197
palette = 15=3760bf
background = e1e2e7
foreground = 3760bf
cursor-color = cell-foreground
cursor-text = cell-background
selection-background = b7c1e3
selection-foreground = cell-foreground
''';

String _buildSampleItermColorsXml({required bool useP3}) {
  final colorSpaceEntry = useP3
      ? '<key>Color Space</key><string>P3</string>'
      : '<key>Color Space</key><string>sRGB</string>';
  String dict(double r, double g, double b) =>
      '''
<dict>
  $colorSpaceEntry
  <key>Red Component</key><real>$r</real>
  <key>Green Component</key><real>$g</real>
  <key>Blue Component</key><real>$b</real>
</dict>''';

  final ansiEntries = StringBuffer();
  for (var i = 0; i < 16; i++) {
    final c = (i / 15.0);
    ansiEntries.writeln('<key>Ansi $i Color</key>${dict(c, 0.2, 1.0 - c)}');
  }
  return '''
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  $ansiEntries
  <key>Background Color</key>${dict(0.1, 0.12, 0.18)}
  <key>Foreground Color</key>${dict(0.9, 0.92, 0.96)}
  <key>Cursor Color</key>${dict(0.95, 0.3, 0.2)}
  <key>Cursor Text Color</key>${dict(0.05, 0.05, 0.08)}
  <key>Selection Color</key>${dict(0.25, 0.35, 0.55)}
  <key>Selected Text Color</key>${dict(1.0, 1.0, 1.0)}
</dict>
</plist>
''';
}

void main() {
  group('SPDX license validation', () {
    test('accepts permissive single and OR expressions', () {
      expect(isPermissiveSpdxExpression('MIT'), isTrue);
      expect(isPermissiveSpdxExpression('Apache-2.0'), isTrue);
      expect(isPermissiveSpdxExpression('MIT OR Apache-2.0'), isTrue);
      expect(
        isPermissiveSpdxExpression(
          'MIT OR GPL-3.0-only WITH Classpath-exception-2.0',
        ),
        isTrue,
      );
      expect(isPermissiveSpdxExpression('(MIT OR Apache-2.0)'), isTrue);
      expect(isPermissiveSpdxExpression('GPL-3.0 OR MIT'), isTrue);
      expect(isPermissiveSpdxExpression('(MIT AND ISC)'), isTrue);
      expect(isPermissiveSpdxExpression('0BSD'), isTrue);
      expect(isPermissiveSpdxExpression('BSD-3-Clause'), isTrue);
      expect(isPermissiveSpdxExpression('ISC'), isTrue);
      expect(isPermissiveSpdxExpression('CC0-1.0'), isTrue);
      expect(isPermissiveSpdxExpression('Unlicense'), isTrue);
      expect(isPermissiveSpdxExpression('Zlib'), isTrue);
    });

    test('rejects unknown, nonfree, copyleft, and CC-BY-4.0', () {
      expect(isPermissiveSpdxExpression(''), isFalse);
      expect(isPermissiveSpdxExpression('unknown'), isFalse);
      expect(isPermissiveSpdxExpression('nonfree'), isFalse);
      expect(isPermissiveSpdxExpression('GPL-2.0-or-later'), isFalse);
      expect(isPermissiveSpdxExpression('GPL-3.0-only'), isFalse);
      expect(isPermissiveSpdxExpression('LGPL-3.0-only'), isFalse);
      expect(isPermissiveSpdxExpression('CC-BY-4.0'), isFalse);
      expect(isPermissiveSpdxExpression('CC-BY-SA-4.0'), isFalse);
      expect(isPermissiveSpdxExpression('MIT AND GPL-3.0-only'), isFalse);
      expect(
        isPermissiveSpdxExpression(
          'GPL-3.0-only AND (BSD-3-Clause OR MIT OR Apache-2.0)',
        ),
        isFalse,
      );
      expect(isPermissiveSpdxExpression('(MIT OR Apache-2.0'), isFalse);
      expect(isPermissiveSpdxExpression('MIT)'), isFalse);
      expect(isPermissiveSpdxExpression('MIT OR ()'), isFalse);
      expect(isPermissiveSpdxExpression('MIT OR AND GPL-3.0'), isFalse);
      expect(isPermissiveSpdxExpression('MIT OR (needs review)'), isFalse);
      expect(isPermissiveSpdxExpression('MIT OR '), isFalse);
      expect(isPermissiveSpdxExpression('MIT OR unknown'), isFalse);
      expect(isPermissiveSpdxExpression('MIT OR nonfree'), isFalse);
      expect(isPermissiveSpdxExpression('MIT OR UNKNOWN'), isFalse);
      expect(isPermissiveSpdxExpression('MIT OR ---'), isFalse);
      expect(isPermissiveSpdxExpression('MIT OR .bad'), isFalse);
      expect(isPermissiveSpdxExpression('MIT\nOR\nApache-2.0'), isFalse);
      expect(isPermissiveSpdxExpression('(\nMIT\n)'), isFalse);
      expect(isPermissiveSpdxExpression('MIT\r\nOR Apache-2.0'), isFalse);
    });
  });

  group('GhosttyThemeParser', () {
    test('parses # and bare hex, comments, and cell-foreground/background keywords', () {
      final dark = GhosttyThemeParser.parse(
        _sampleGhosttyDark,
        id: 'iterm2:tokyonight_storm',
        name: 'TokyoNight Storm',
      );
      expect(dark.brightness, equals(TerminalBrightness.dark));
      expect(dark.background, equals(const Color(0x24, 0x28, 0x3B)));
      expect(dark.foreground, equals(const Color(0xC0, 0xCA, 0xF5)));
      expect(dark.selectionForeground, equals(const Color(0xC0, 0xCA, 0xF5)));
      expect(dark.ansi[1], equals(const Color(0xF7, 0x76, 0x8E)));

      final light = GhosttyThemeParser.parse(
        _sampleGhosttyLight,
        id: 'iterm2:tokyonight_day',
        name: 'TokyoNight Day',
      );
      expect(light.brightness, equals(TerminalBrightness.light));
      expect(light.cursorColor, equals(light.foreground));
      expect(light.cursorTextColor, equals(light.background));
      expect(light.selectionForeground, isNull);
    });

    test('round-trips via format() and throws ThemeParseException on missing slots', () {
      final formatted = GhosttyThemeParser.format(
        TerminalColorTheme.termuiDark,
      );
      final reparsed = GhosttyThemeParser.parse(
        formatted,
        id: TerminalColorTheme.termuiDark.id,
        name: TerminalColorTheme.termuiDark.name,
      );
      expect(
        reparsed.foreground,
        equals(TerminalColorTheme.termuiDark.foreground),
      );
      expect(
        reparsed.background,
        equals(TerminalColorTheme.termuiDark.background),
      );
      expect(reparsed.ansi, equals(TerminalColorTheme.termuiDark.ansi));

      expect(
        () => GhosttyThemeParser.parse(
          'background = #000000\nforeground = #ffffff\n',
          id: 'bad',
          name: 'Bad',
        ),
        throwsA(isA<ThemeParseException>()),
      );

      expect(
        const ThemeParseException('bad token', offset: 12).toString(),
        equals('ThemeParseException (at offset 12): bad token'),
      );
      expect(
        const ThemeParseException('bad token').toString(),
        equals('ThemeParseException: bad token'),
      );
    });

    test('parses double-quoted values, empty reset directives, and omitted selection fallback', () {
      final quotedAndReset = StringBuffer()
        ..writeln('background = #ff0000')
        ..writeln('background =')
        ..writeln('background = "#24283b"')
        ..writeln('foreground = #00ff00')
        ..writeln('foreground =')
        ..writeln('foreground = "#c0caf5"')
        ..writeln('palette = 0=#000000')
        ..writeln('palette =')
        ..writeln('palette = "0=#1d202f"')
        ..writeln('palette = 1="#f7768e"');
      for (var i = 2; i < 16; i++) {
        quotedAndReset.writeln('palette = $i=#a9b1d6');
      }

      final parsed = GhosttyThemeParser.parse(
        quotedAndReset.toString(),
        id: 'user:quoted',
        name: 'Quoted',
      );
      expect(parsed.background, equals(const Color(0x24, 0x28, 0x3B)));
      expect(parsed.foreground, equals(const Color(0xC0, 0xCA, 0xF5)));
      expect(parsed.ansi[0], equals(const Color(0x1D, 0x20, 0x2F)));
      expect(parsed.ansi[1], equals(const Color(0xF7, 0x76, 0x8E)));
      expect(
        parsed.selectionBackground,
        equals(blendSrgbColors(parsed.background, parsed.foreground, 0.25)),
      );
      expect(parsed.selectionForeground, isNull);
    });

    test('parses keys and palette slots in arbitrary jumbled order', () {
      const jumbled = '''
selection-background = #364a82
foreground = #c0caf5
palette = 15=#c0caf5
# Mid-file comment and unknown Ghostty option
window-padding-x = 8
palette = 7=#a9b1d6
background = #24283b
palette = 0=#1d202f
palette = 14=#7dcfff
palette = 1=#f7768e
cursor-text = #1d202f
palette = 13=#bb9af7
palette = 2=#9ece6a
palette = 12=#7aa2f7
palette = 3=#e0af68
selection-foreground = #c0caf5
palette = 11=#e0af68
palette = 4=#7aa2f7
palette = 10=#9ece6a
palette = 5=#bb9af7
cursor-color = #c0caf5
palette = 9=#f7768e
palette = 6=#7dcfff
palette = 8=#414868
''';
      final ordered = GhosttyThemeParser.parse(
        _sampleGhosttyDark,
        id: 'iterm2:tokyonight_storm',
        name: 'TokyoNight Storm',
      );
      final parsed = GhosttyThemeParser.parse(
        jumbled,
        id: 'iterm2:tokyonight_storm',
        name: 'TokyoNight Storm',
      );
      expect(parsed.foreground, equals(ordered.foreground));
      expect(parsed.background, equals(ordered.background));
      expect(parsed.cursorColor, equals(ordered.cursorColor));
      expect(parsed.cursorTextColor, equals(ordered.cursorTextColor));
      expect(parsed.selectionBackground, equals(ordered.selectionBackground));
      expect(parsed.selectionForeground, equals(ordered.selectionForeground));
      expect(parsed.ansi, equals(ordered.ansi));
    });

    test('property: format/parse round-trips across random themes and line permutations (fixed seed)', () {
      const seed = 0x5EED1234;
      final rng = math.Random(seed);
      Color randomColor() =>
          Color(rng.nextInt(256), rng.nextInt(256), rng.nextInt(256));

      for (var trial = 0; trial < 50; trial++) {
        final bg = randomColor();
        final theme = TerminalColorTheme(
          id: 'user:prop_$trial',
          name: 'Prop $trial',
          brightness: TerminalContrast.inferBrightness(bg),
          foreground: randomColor(),
          background: bg,
          cursorColor: randomColor(),
          cursorTextColor: randomColor(),
          selectionBackground: randomColor(),
          selectionForeground: rng.nextBool() ? randomColor() : null,
          ansi: [for (var i = 0; i < 16; i++) randomColor()],
        );

        final lines = GhosttyThemeParser.format(theme).trimRight().split('\n')
          ..shuffle(rng);
        final reparsed = GhosttyThemeParser.parse(
          lines.join('\n'),
          id: theme.id,
          name: theme.name,
        );
        final reason = 'Failed at seed=$seed trial=$trial';
        expect(reparsed.brightness, equals(theme.brightness), reason: reason);
        expect(reparsed.foreground, equals(theme.foreground), reason: reason);
        expect(reparsed.background, equals(theme.background), reason: reason);
        expect(reparsed.cursorColor, equals(theme.cursorColor), reason: reason);
        expect(
          reparsed.cursorTextColor,
          equals(theme.cursorTextColor),
          reason: reason,
        );
        expect(
          reparsed.selectionBackground,
          equals(theme.selectionBackground),
          reason: reason,
        );
        expect(
          reparsed.selectionForeground,
          equals(theme.selectionForeground),
          reason: reason,
        );
        expect(reparsed.ansi, equals(theme.ansi), reason: reason);
      }
    });
  });

  group('Slug normalization, OKLab classification, and bundle parsing', () {
    test('preserves + suffixes to avoid Penumbra Dark / + / ++ collisions', () {
      expect(normalizeThemeSlug('Penumbra Dark'), equals('penumbra_dark'));
      expect(
        normalizeThemeSlug('Penumbra Dark+'),
        equals('penumbra_dark_plus'),
      );
      expect(
        normalizeThemeSlug('Penumbra Dark++'),
        equals('penumbra_dark_plus_plus'),
      );
    });

    test('classifies termui_dark as neutral and ranks OKLab similarity', () {
      final darkSig = ThemeOklabSignature.fromTheme(
        TerminalColorTheme.termuiDark,
      );
      expect(
        classifyVisualGroup(TerminalColorTheme.termuiDark, darkSig),
        equals(ThemeVisualGroup.neutral),
      );
      final lightSig = ThemeOklabSignature.fromTheme(
        TerminalColorTheme.termuiLight,
      );
      expect(oklabDistanceSquared(darkSig, darkSig), equals(0.0));
      expect(oklabDistanceSquared(darkSig, lightSig), greaterThan(0.5));
    });

    test('property: oklabDistanceSquared is non-negative, symmetric, and zero on identity (fixed seed)', () {
      const seed = 0x0C1AB001;
      final rng = math.Random(seed);
      ThemeOklabSignature randomSig() => ThemeOklabSignature(
        bgL: rng.nextDouble(),
        bgA: (rng.nextDouble() - 0.5) * 0.6,
        bgB: (rng.nextDouble() - 0.5) * 0.6,
        accentA: (rng.nextDouble() - 0.5) * 0.6,
        accentB: (rng.nextDouble() - 0.5) * 0.6,
      );

      for (var trial = 0; trial < 100; trial++) {
        final a = randomSig();
        final b = randomSig();
        final reason = 'Failed at seed=$seed trial=$trial';
        expect(oklabDistanceSquared(a, a), equals(0.0), reason: reason);
        final ab = oklabDistanceSquared(a, b);
        final ba = oklabDistanceSquared(b, a);
        expect(ab, greaterThanOrEqualTo(0.0), reason: reason);
        expect(ab, closeTo(ba, 1e-12), reason: reason);
        if (a != b) {
          expect(ab, greaterThan(0.0), reason: reason);
        }
      }
    });

    test('property: normalizeThemeSlug emits safe idempotent ASCII slugs (fixed seed)', () {
      const seed = 0x51065106;
      final rng = math.Random(seed);
      const alphabet =
          'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'
          ' +-_./:!@#()é日本語';
      final validSlug = RegExp(r'^[a-z0-9]+(?:_[a-z0-9]+)*$');

      for (var trial = 0; trial < 100; trial++) {
        final length = rng.nextInt(32);
        final input = String.fromCharCodes([
          for (var i = 0; i < length; i++)
            alphabet.codeUnitAt(rng.nextInt(alphabet.length)),
        ]);
        final slug = normalizeThemeSlug(input);
        final reason = 'Failed at seed=$seed trial=$trial input="$input"';
        expect(slug, matches(validSlug), reason: reason);
        expect(normalizeThemeSlug(slug), equals(slug), reason: reason);
      }
    });

    test(
      'parseThemeBundleJson enforces user:<slug> on outer and inner theme IDs',
      () {
        final storm = GhosttyThemeParser.parse(
          _sampleGhosttyDark,
          id: 'iterm2:tokyonight_storm',
          name: 'TokyoNight Storm',
        );
        final day = GhosttyThemeParser.parse(
          _sampleGhosttyLight,
          id: 'iterm2:tokyonight_day',
          name: 'TokyoNight Day',
        );
        final rawBundle =
            '''
{
  "schemaVersion": 1,
  "themes": [
    {
      "id": "iterm2:tokyonight_storm",
      "name": "TokyoNight Storm",
      "pairedThemeId": "iterm2:tokyonight_day",
      "theme": ${jsonEncode(encodeTerminalColorThemeJson(storm))}
    },
    {
      "id": "iterm2:tokyonight_day",
      "name": "TokyoNight Day",
      "pairedThemeId": "iterm2:nonexistent",
      "theme": ${jsonEncode(encodeTerminalColorThemeJson(day))}
    }
  ]
}''';
        final parsed = parseThemeBundleJson(rawBundle, source: .user);
        expect(parsed.entries, hasLength(2));
        expect(parsed.entries[0].id, equals('user:tokyonight_storm'));
        expect(parsed.entries[0].theme.id, equals('user:tokyonight_storm'));
        expect(parsed.entries[0].pairedThemeId, equals('user:tokyonight_day'));
        expect(parsed.entries[1].id, equals('user:tokyonight_day'));
        expect(parsed.entries[1].pairedThemeId, isNull);
      },
    );

    test('parseThemeBundleJson skips duplicate IDs without corrupting pairedThemeId mapping', () {
      final storm = GhosttyThemeParser.parse(
        _sampleGhosttyDark,
        id: 'iterm2:tokyonight_storm',
        name: 'TokyoNight Storm',
      );
      final day = GhosttyThemeParser.parse(
        _sampleGhosttyLight,
        id: 'iterm2:tokyonight_day',
        name: 'TokyoNight Day',
      );
      // Second "tokyonight_storm" entry carries inner theme.id = "iterm2:tokyonight_day".
      // Because it is a skipped duplicate, it must NOT overwrite the valid mapping
      // for "iterm2:tokyonight_day" -> "user:tokyonight_day".
      final rawBundle = jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'themes': <Object?>[
          <String, Object?>{
            'id': 'iterm2:tokyonight_storm',
            'name': 'TokyoNight Storm',
            'pairedThemeId': 'iterm2:tokyonight_day',
            'theme': encodeTerminalColorThemeJson(storm),
          },
          <String, Object?>{
            'id': 'iterm2:tokyonight_day',
            'name': 'TokyoNight Day',
            'theme': encodeTerminalColorThemeJson(day),
          },
          <String, Object?>{
            'id': 'iterm2:tokyonight_storm',
            'name': 'TokyoNight Storm Duplicate',
            'theme': encodeTerminalColorThemeJson(day),
          },
        ],
      });
      final parsed = parseThemeBundleJson(rawBundle, source: .user);
      expect(parsed.entries, hasLength(2));
      expect(parsed.warnings, hasLength(1));
      expect(parsed.entries[0].pairedThemeId, equals('user:tokyonight_day'));
    });

    test('parseThemeBundleJson hardens user fields, caps entries/warnings, and validates pairs', () {
      final storm = GhosttyThemeParser.parse(
        _sampleGhosttyDark,
        id: 'iterm2:tokyonight_storm',
        name: 'TokyoNight Storm',
      );
      final day = GhosttyThemeParser.parse(
        _sampleGhosttyLight,
        id: 'iterm2:tokyonight_day',
        name: 'TokyoNight Day',
      );
      final rawUserBundle = jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'themes': <Object?>[
          <String, Object?>{
            'id': 'custom:東京',
            'name': 'Tokyo',
            'pairedThemeId': 'custom:day',
            'oklab': <double>[1e305, 0.0, 0.0, 0.0, 0.0],
            'visualGroup': 'high_contrast',
            'license': 'MIT',
            'source': 'javascript:alert(1)',
            'theme': encodeTerminalColorThemeJson(storm),
          },
          <String, Object?>{
            'id': 'iterm2:day',
            'name': 'Day',
            'pairedThemeId': 'custom:東京',
            'source': 'https://example.com/day',
            'theme': encodeTerminalColorThemeJson(day),
          },
          // Skipped duplicate whose prefix differs from iterm2:day.
          <String, Object?>{
            'id': 'custom:day',
            'name': 'Day Dup',
            'theme': encodeTerminalColorThemeJson(day),
          },
          // Same-brightness pair must be dropped.
          <String, Object?>{
            'id': 'custom:storm2',
            'name': 'Storm Two',
            'pairedThemeId': 'custom:東京',
            'theme': encodeTerminalColorThemeJson(storm),
          },
        ],
      });

      final parsedUser = parseThemeBundleJson(rawUserBundle, source: .user);
      expect(parsedUser.entries, hasLength(3));
      final tokyo = parsedUser.entries[0];
      expect(tokyo.id, equals('user:tokyo'));
      expect(tokyo.theme.id, equals('user:tokyo'));
      expect(tokyo.pairedThemeId, isNull);
      expect(tokyo.visualGroup, isNot(equals(ThemeVisualGroup.highContrast)));
      expect(tokyo.license, isNull);
      expect(tokyo.sourceUrl, isNull);
      expect(() => tokyo.toBundleJson(), returnsNormally);
      expect(parsedUser.entries[1].pairedThemeId, equals('user:tokyo'));
      expect(
        parsedUser.entries[1].sourceUrl,
        equals('https://example.com/day'),
      );
      expect(parsedUser.entries[2].pairedThemeId, isNull);

      // Untrusted user sourceUrl rejects control chars and userInfo, and normalizes via Uri.
      final urlSanitizationBundle = jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'themes': <Object?>[
          <String, Object?>{
            'id': 'u:crlf',
            'name': 'CRLF',
            'source': 'https://example.com/a\r\n\u001b[31m',
            'theme': encodeTerminalColorThemeJson(storm),
          },
          <String, Object?>{
            'id': 'u:nul',
            'name': 'NUL',
            'source': 'https://example.com/a\u0000b',
            'theme': encodeTerminalColorThemeJson(storm),
          },
          <String, Object?>{
            'id': 'u:userinfo',
            'name': 'UserInfo',
            'source': 'https://trusted.com@evil.com/x',
            'theme': encodeTerminalColorThemeJson(storm),
          },
          <String, Object?>{
            'id': 'u:backslash',
            'name': 'Backslash',
            'source': r'https://example.com/a\b',
            'theme': encodeTerminalColorThemeJson(storm),
          },
        ],
      });
      final sanitized = parseThemeBundleJson(
        urlSanitizationBundle,
        source: .user,
      );
      expect(sanitized.entries[0].sourceUrl, isNull);
      expect(sanitized.entries[1].sourceUrl, isNull);
      expect(sanitized.entries[2].sourceUrl, isNull);
      expect(sanitized.entries[3].sourceUrl, equals('https://example.com/a/b'));

      // Bundled mode also drops self-pairs, missing targets, and same-brightness pairs.
      final rawBundled = jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'themes': <Object?>[
          <String, Object?>{
            'id': 'iterm2:dark_a',
            'name': 'Dark A',
            'pairedThemeId': 'iterm2:dark_b',
            'theme': encodeTerminalColorThemeJson(
              storm.copyWith(id: 'iterm2:dark_a'),
            ),
          },
          <String, Object?>{
            'id': 'iterm2:dark_b',
            'name': 'Dark B',
            'pairedThemeId': 'iterm2:dark_b',
            'theme': encodeTerminalColorThemeJson(
              storm.copyWith(id: 'iterm2:dark_b'),
            ),
          },
        ],
      });
      final parsedBundled = parseThemeBundleJson(rawBundled, source: .bundled);
      expect(parsedBundled.entries[0].pairedThemeId, isNull);
      expect(parsedBundled.entries[1].pairedThemeId, isNull);

      // Cap entries and warnings on malformed oversized arrays.
      final noisyBundle = jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'themes': <Object?>[
          for (var i = 0; i < 10; i++) 'bad_$i',
          <String, Object?>{
            'id': 'a',
            'name': 'A',
            'theme': encodeTerminalColorThemeJson(storm),
          },
          <String, Object?>{
            'id': 'b',
            'name': 'B',
            'theme': encodeTerminalColorThemeJson(day),
          },
        ],
      });
      final capped = parseThemeBundleJson(
        noisyBundle,
        source: .user,
        maxEntries: 1,
        maxWarnings: 3,
      );
      expect(capped.entries, hasLength(1));
      expect(capped.warnings, hasLength(4));
      expect(capped.warnings.last, contains('omitted'));
    });

    test('ThemeOklabSignature.tryFromJsonList and blendSrgbColors handle bounds and NaN', () {
      final valid = ThemeOklabSignature.tryFromJsonList(<num>[
        0.2819,
        0.0029,
        -0.0354,
        0.12,
        -0.15,
      ]);
      expect(valid, isNotNull);
      expect(valid!.bgL, closeTo(0.2819, 1e-6));

      expect(ThemeOklabSignature.tryFromJsonList(<num>[0.1, 0.2]), isNull);
      expect(
        ThemeOklabSignature.tryFromJsonList(<Object?>[0.1, 'bad', 0, 0, 0]),
        isNull,
      );
      expect(
        ThemeOklabSignature.tryFromJsonList(<double>[
          double.nan,
          0.0,
          0.0,
          0.0,
          0.0,
        ]),
        isNull,
      );
      expect(
        ThemeOklabSignature.tryFromJsonList(<double>[
          1e305,
          0.0,
          0.0,
          0.0,
          0.0,
        ]),
        isNull,
      );
      expect(
        ThemeOklabSignature.tryFromJsonList(<double>[0.5, 2.0, 0.0, 0.0, 0.0]),
        isNull,
      );

      const bg = Color(0x10, 0x20, 0x30);
      const fg = Color(0x90, 0xA0, 0xB0);
      expect(blendSrgbColors(bg, fg, 0.0), equals(bg));
      expect(blendSrgbColors(bg, fg, 1.0), equals(fg));
      expect(
        blendSrgbColors(bg, fg, 0.25),
        equals(const Color(0x30, 0x40, 0x50)),
      );
      expect(blendSrgbColors(bg, fg, double.nan), equals(bg));
    });

    test('ThemeOklabSignature.bgHueDegrees stays strictly in [0, 360) for tiny negative bgB', () {
      const tinyNeg = ThemeOklabSignature(
        bgL: 0.5,
        bgA: 0.1,
        bgB: -1e-18,
        accentA: 0.0,
        accentB: 0.0,
      );
      expect(tinyNeg.bgHueDegrees, equals(0.0));
      expect(tinyNeg.bgHueDegrees, lessThan(360.0));
    });

    test('wire parsers, legacy aliases, built-in catalog entries, and invalid bundle roots', () {
      expect(
        FtermThemeSource.fromWireName('built_in'),
        equals(FtermThemeSource.builtIn),
      );
      expect(
        FtermThemeSource.fromWireName('builtIn'),
        equals(FtermThemeSource.builtIn),
      );
      expect(
        FtermThemeSource.fromWireName('bundled'),
        equals(FtermThemeSource.bundled),
      );
      expect(
        FtermThemeSource.fromWireName('user'),
        equals(FtermThemeSource.user),
      );
      expect(
        FtermThemeSource.fromWireName('unknown'),
        equals(FtermThemeSource.bundled),
      );
      expect(
        FtermThemeSource.fromWireName('unknown', fallback: .user),
        equals(FtermThemeSource.user),
      );

      expect(
        ThemeVisualGroup.tryFromWireName('high_contrast'),
        equals(ThemeVisualGroup.highContrast),
      );
      expect(
        ThemeVisualGroup.tryFromWireName('coolBlue'),
        equals(ThemeVisualGroup.coolBlue),
      );
      expect(
        ThemeVisualGroup.tryFromWireName('purple_violet'),
        equals(ThemeVisualGroup.purpleViolet),
      );
      expect(
        ThemeVisualGroup.tryFromWireName('greenTeal'),
        equals(ThemeVisualGroup.greenTeal),
      );
      expect(
        ThemeVisualGroup.tryFromWireName('warm_earth'),
        equals(ThemeVisualGroup.warmEarth),
      );
      expect(ThemeVisualGroup.tryFromWireName('unknown'), isNull);

      expect(
        ThemeSortMode.fromWireName('visual_groups'),
        equals(ThemeSortMode.visualGroups),
      );
      expect(
        ThemeSortMode.fromWireName('visualGroups'),
        equals(ThemeSortMode.visualGroups),
      );
      expect(
        ThemeSortMode.fromWireName('similar'),
        equals(ThemeSortMode.similar),
      );
      expect(
        ThemeSortMode.fromWireName('alphabetical'),
        equals(ThemeSortMode.alphabetical),
      );
      expect(
        ThemeSortMode.fromWireName('other'),
        equals(ThemeSortMode.visualGroups),
      );

      expect(
        canonicalizeThemeId('catppuccin_mocha'),
        equals('iterm2:catppuccin_mocha'),
      );
      expect(
        canonicalizeThemeId('gruvbox_dark'),
        equals('iterm2:gruvbox_dark'),
      );
      expect(canonicalizeThemeId('termui_dark'), equals('termui_dark'));

      final sigA = ThemeOklabSignature.fromTheme(TerminalColorTheme.termuiDark);
      final sigB = ThemeOklabSignature.fromTheme(TerminalColorTheme.termuiDark);
      expect(sigA, equals(sigB));
      expect(sigA.hashCode, equals(sigB.hashCode));

      final builtIns = buildCoreBuiltInCatalogEntries();
      expect(builtIns, hasLength(6));
      expect(builtIns.first.source, equals(FtermThemeSource.builtIn));
      expect(builtIns.first.pairedThemeId, equals('termui_light'));

      expect(
        () => parseThemeBundleJson('{invalid', source: .bundled),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Invalid theme bundle JSON'),
          ),
        ),
      );
      expect(
        () => parseThemeBundleJson('[]', source: .bundled),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('must be a JSON object'),
          ),
        ),
      );
      expect(
        () => parseThemeBundleJson(
          '{"schemaVersion":2,"themes":[]}',
          source: .bundled,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Unsupported theme bundle schema'),
          ),
        ),
      );
      expect(
        () => parseThemeBundleJson(
          '{"schemaVersion":1.5,"themes":[]}',
          source: .bundled,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Invalid theme bundle'),
          ),
        ),
      );
      expect(
        () => parseThemeBundleJson('{"schemaVersion":1}', source: .bundled),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Invalid theme bundle'),
          ),
        ),
      );

      final badThemeEntry = parseThemeBundleJson(
        jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'themes': <Object?>[
            <String, Object?>{'id': 'bad', 'theme': 'not-a-theme'},
          ],
        }),
        source: .bundled,
      );
      expect(badThemeEntry.entries, isEmpty);
      expect(badThemeEntry.warnings, hasLength(1));
      expect(badThemeEntry.warnings.single, contains('invalid "theme" field'));
    });

    test('TerminalColorThemeDto round-trips JSON with and without selectionForeground', () {
      for (final theme in TerminalColorTheme.presets) {
        final json = encodeTerminalColorThemeJson(theme);
        final parsed = tryDecodeTerminalColorThemeJson(json);
        expect(parsed, isNotNull, reason: 'Failed to round-trip ${theme.id}');
        expect(parsed, equals(theme));
      }

      // termuiDark omits selectionForeground (21 colors); custom includes it (22 colors).
      expect(
        encodeTerminalColorThemeJson(TerminalColorTheme.termuiDark),
        isNot(contains('selectionForeground')),
      );
      final withSelectionFg = TerminalColorTheme.termuiDark.copyWith(
        id: 'custom_sel',
        name: 'Custom Selection',
        selectionForeground: const Color(0xFF, 0xFF, 0xFF),
      );
      final reparsed = tryDecodeTerminalColorThemeJson(
        encodeTerminalColorThemeJson(withSelectionFg),
      );
      expect(reparsed, equals(withSelectionFg));

      // Reject malformed inputs strictly.
      expect(tryDecodeTerminalColorThemeJson(null), isNull);
      expect(tryDecodeTerminalColorThemeJson('not a map'), isNull);
      final badAnsi = Map<String, Object?>.of(
        encodeTerminalColorThemeJson(TerminalColorTheme.termuiDark),
      )..['ansi'] = const <String>['#000000'];
      expect(tryDecodeTerminalColorThemeJson(badAnsi), isNull);
      final nonStringAnsi = Map<String, Object?>.of(
        encodeTerminalColorThemeJson(TerminalColorTheme.termuiDark),
      )..['ansi'] = <Object?>[for (var i = 0; i < 15; i++) '#000000', 12345];
      expect(tryDecodeTerminalColorThemeJson(nonStringAnsi), isNull);
      final badBrightness = Map<String, Object?>.of(
        encodeTerminalColorThemeJson(TerminalColorTheme.termuiDark),
      )..['brightness'] = 'twilight';
      expect(tryDecodeTerminalColorThemeJson(badBrightness), isNull);
      final badSelectionFg = Map<String, Object?>.of(
        encodeTerminalColorThemeJson(TerminalColorTheme.termuiDark),
      )..['selectionForeground'] = 'not-a-hex';
      expect(tryDecodeTerminalColorThemeJson(badSelectionFg), isNull);
      final emptyId = Map<String, Object?>.of(
        encodeTerminalColorThemeJson(TerminalColorTheme.termuiDark),
      )..['id'] = '   ';
      expect(tryDecodeTerminalColorThemeJson(emptyId), isNull);
    });

    test('property: TerminalColorThemeDto JSON round-trip preserves all fields (fixed seed)', () {
      const seed = 0x7E430001;
      final rng = math.Random(seed);
      Color randomColor() =>
          Color(rng.nextInt(256), rng.nextInt(256), rng.nextInt(256));

      for (var trial = 0; trial < 50; trial++) {
        final bg = randomColor();
        final reason = 'Failed at seed=$seed trial=$trial';
        final theme = TerminalColorTheme(
          id: 'prop_$trial',
          name: 'Prop $trial',
          brightness: TerminalContrast.inferBrightness(bg),
          foreground: randomColor(),
          background: bg,
          cursorColor: randomColor(),
          cursorTextColor: randomColor(),
          selectionBackground: randomColor(),
          selectionForeground: rng.nextBool() ? randomColor() : null,
          ansi: [for (var i = 0; i < 16; i++) randomColor()],
        );
        final parsed = tryDecodeTerminalColorThemeJson(
          encodeTerminalColorThemeJson(theme),
        );
        expect(parsed, equals(theme), reason: reason);
      }
    });

    test('ThemeUserStore contract and NoopThemeUserStore basics', () async {
      final fixedUtc = DateTime.utc(2026, 4, 1, 12);
      final change = withClock(
        Clock.fixed(fixedUtc),
        () => ThemeDirectoryChange(paths: ['a.ghostty']),
      );
      expect(change.timestamp, equals(fixedUtc));
      expect(() => change.paths.add('b'), throwsUnsupportedError);

      const quota = ThemeStoreQuotaException(
        'too big',
        byteLength: 20,
        maxBytes: 10,
      );
      expect(quota.byteLength, equals(20));
      expect(quota.maxBytes, equals(10));
      expect(quota.toString(), equals('ThemeStoreQuotaException: too big'));

      final loadResult = ThemeUserLoadResult(
        entries: buildCoreBuiltInCatalogEntries(),
        warnings: ['warn'],
      );
      expect(loadResult.entries, hasLength(6));
      expect(loadResult.warnings, equals(['warn']));
      expect(() => loadResult.warnings.add('more'), throwsUnsupportedError);

      expect(maxUserThemeEntries, equals(2000));

      final store = createPlatformThemeUserStore();
      expect(store, isA<NoopThemeUserStore>());
      expect(store.themesDirectoryPath, isNull);
      expect((await store.loadUserThemes()).entries, isEmpty);
      expect(await store.importThemeBytes('a.ghostty', Uint8List(0)), isEmpty);
      expect(await store.deleteUserTheme('user:x'), isFalse);
      expect(await store.watchChanges().isEmpty, isTrue);
      store.dispose();
    });
  });

  group('sync_iterm2_themes tool', () {
    test('curated compile is idempotent and rejects non-permissive licenses and same-brightness pairs', () {
      final tempDir = Directory.systemTemp.createTempSync('sync_themes_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      Directory(p.join(tempDir.path, 'ghostty')).createSync(recursive: true);
      File(p.join(tempDir.path, 'ghostty', 'Storm'))
          .writeAsStringSync(_sampleGhosttyDark);
      File(p.join(tempDir.path, 'ghostty', 'Day'))
          .writeAsStringSync(_sampleGhosttyLight);
      File(p.join(tempDir.path, 'ghostty', 'BadLic'))
          .writeAsStringSync(_sampleGhosttyDark);
      File(p.join(tempDir.path, 'licenses.yml')).writeAsStringSync('''
Storm:
  license: MIT OR Apache-2.0
  source: https://example.com/storm
Day:
  license: MIT
  source: https://example.com/day
BadLic:
  license: CC-BY-4.0
  source: https://example.com/ccby
''');

      final manifest = CuratedManifest(
        upstreamCommit: 'a1b2c3d',
        themes: [
          CuratedManifestEntry(name: 'Storm', pairedWith: 'Day'),
          CuratedManifestEntry(name: 'Day', pairedWith: 'Storm'),
        ],
      );
      final run1 = compileCuratedBundle(sourceDir: tempDir, manifest: manifest);
      final run2 = compileCuratedBundle(sourceDir: tempDir, manifest: manifest);
      expect(run1.bundleJson, equals(run2.bundleJson));
      expect(run1.licenseText, equals(run2.licenseText));
      expect(run1.licenseText, contains('Apache License, Version 2.0'));
      expect(
        run1.licenseText,
        contains(
          'TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION',
        ),
      );
      expect(run1.licenseText, contains('END OF TERMS AND CONDITIONS'));

      // Pretty-printed JSON sorts keys alphabetically at root, entry, and nested theme levels.
      final decodedBundle = jsonDecode(run1.bundleJson) as Map<String, Object?>;
      expect(
        decodedBundle.keys.toList(),
        equals(<String>['schemaVersion', 'themes', 'upstreamCommit']),
      );
      final firstEntryMap =
          (decodedBundle['themes'] as List<Object?>).first
              as Map<String, Object?>;
      final sortedEntryKeys = firstEntryMap.keys.toList()..sort();
      expect(firstEntryMap.keys.toList(), equals(sortedEntryKeys));
      final nestedThemeMap = firstEntryMap['theme'] as Map<String, Object?>;
      final sortedThemeKeys = nestedThemeMap.keys.toList()..sort();
      expect(nestedThemeMap.keys.toList(), equals(sortedThemeKeys));

      // Invalid --upstream-commit override throws rather than writing bad provenance.
      for (final badSha in const <String>[
        '   ',
        'abc123',
        'main',
        ' a1b2c3d ',
      ]) {
        expect(
          () => compileCuratedBundle(
            sourceDir: tempDir,
            manifest: manifest,
            upstreamCommitOverride: badSha,
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('7-40 character hex SHA'),
            ),
          ),
        );
      }

      // Path traversal names and slug collisions are rejected before license lookup.
      expect(
        () => compileCuratedBundle(
          sourceDir: tempDir,
          manifest: CuratedManifest(
            upstreamCommit: 'a1b2c3d',
            themes: [CuratedManifestEntry(name: '../escape')],
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Invalid theme filename'),
          ),
        ),
      );
      expect(
        () => compileCuratedBundle(
          sourceDir: tempDir,
          manifest: CuratedManifest(
            upstreamCommit: 'a1b2c3d',
            themes: [
              CuratedManifestEntry(name: 'Storm-A'),
              CuratedManifestEntry(name: 'Storm_A'),
            ],
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Slug collision'),
          ),
        ),
      );

      // Supplementary BSD/ISC/Zlib/0BSD/CC0/Unlicense texts are emitted when referenced.
      for (final name in [
        'Bsd2',
        'Bsd3',
        'IscTheme',
        'ZlibTheme',
        'ZeroBsdTheme',
        'Cc0Theme',
        'UnlicenseTheme',
      ]) {
        File(p.join(tempDir.path, 'ghostty', name))
            .writeAsStringSync(_sampleGhosttyDark);
      }
      File(p.join(tempDir.path, 'licenses.yml')).writeAsStringSync('''
Storm:
  license: MIT OR Apache-2.0
  source: https://example.com/storm
Day:
  license: MIT
  source: https://example.com/day
BadLic:
  license: CC-BY-4.0
  source: https://example.com/ccby
Bsd2:
  license: BSD-2-Clause
Bsd3:
  license: BSD-3-Clause
IscTheme:
  license: ISC
ZlibTheme:
  license: Zlib
ZeroBsdTheme:
  license: 0BSD
Cc0Theme:
  license: CC0-1.0
UnlicenseTheme:
  license: Unlicense
''');
      final multiLic = compileCuratedBundle(
        sourceDir: tempDir,
        manifest: CuratedManifest(
          upstreamCommit: 'a1b2c3d',
          themes: [
            CuratedManifestEntry(name: 'Bsd2'),
            CuratedManifestEntry(name: 'Bsd3'),
            CuratedManifestEntry(name: 'IscTheme'),
            CuratedManifestEntry(name: 'ZlibTheme'),
            CuratedManifestEntry(name: 'ZeroBsdTheme'),
            CuratedManifestEntry(name: 'Cc0Theme'),
            CuratedManifestEntry(name: 'UnlicenseTheme'),
          ],
        ),
      );
      expect(multiLic.licenseText, contains('BSD Zero Clause License'));
      expect(multiLic.licenseText, contains('BSD 2-Clause License'));
      expect(multiLic.licenseText, contains('BSD 3-Clause License'));
      expect(multiLic.licenseText, isNot(contains('Google LLC')));
      expect(multiLic.licenseText, contains('the copyright holder'));
      expect(multiLic.licenseText, contains('ISC License'));
      expect(multiLic.licenseText, contains('zlib License'));
      expect(multiLic.licenseText, contains('CC0 1.0 Universal'));
      expect(multiLic.licenseText, contains('The Unlicense'));

      // Multi-line source URLs normalize onto a single comma-separated line,
      // non-map entries are skipped, and invalid roots throw FormatException.
      final multiLineLicenses = parseLicensesYaml('''
MultiSource:
  license: MIT
  source: |
    https://example.com/one
    https://example.com/two
SkippedScalar: not-a-map
''');
      expect(
        multiLineLicenses['MultiSource']?.source,
        equals('https://example.com/one, https://example.com/two'),
      );
      expect(multiLineLicenses, isNot(contains('SkippedScalar')));
      expect(() => parseLicensesYaml('- not-a-map\n'), throwsFormatException);
      expect(() => parseLicensesYaml(':\n  - [bad'), throwsFormatException);

      // Disallowed license throws.
      expect(
        () => compileCuratedBundle(
          sourceDir: tempDir,
          manifest: CuratedManifest(
            upstreamCommit: 'a1b2c3d',
            themes: [CuratedManifestEntry(name: 'BadLic')],
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('disallowed license'),
          ),
        ),
      );

      // Same-brightness pair throws.
      File(p.join(tempDir.path, 'ghostty', 'Storm2'))
          .writeAsStringSync(_sampleGhosttyDark);
      File(p.join(tempDir.path, 'licenses.yml')).writeAsStringSync('''
Storm:
  license: MIT
Storm2:
  license: MIT
''');
      expect(
        () => compileCuratedBundle(
          sourceDir: tempDir,
          manifest: CuratedManifest(
            upstreamCommit: 'a1b2c3d',
            themes: [
              CuratedManifestEntry(name: 'Storm', pairedWith: 'Storm2'),
              CuratedManifestEntry(name: 'Storm2'),
            ],
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('cannot pair with same-brightness'),
          ),
        ),
      );
    });

    test('curated compile rejects symlinked upstream LICENSE', () {
      final tempDir = Directory.systemTemp.createTempSync('sync_symlink_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      Directory(p.join(tempDir.path, 'ghostty')).createSync(recursive: true);
      File(p.join(tempDir.path, 'ghostty', 'Storm'))
          .writeAsStringSync(_sampleGhosttyDark);
      File(p.join(tempDir.path, 'licenses.yml')).writeAsStringSync('''
Storm:
  license: MIT
''');
      final secretFile = File(p.join(tempDir.path, 'secret.txt'))
        ..writeAsStringSync('SECRET');
      try {
        Link(p.join(tempDir.path, 'LICENSE')).createSync(secretFile.path);
      } on FileSystemException catch (error) {
        if (Platform.isWindows) {
          markTestSkipped(
            'Symlink creation requires elevated privileges on Windows: $error',
          );
          return;
        }
        rethrow;
      }

      expect(
        () => compileCuratedBundle(
          sourceDir: tempDir,
          manifest: CuratedManifest(
            upstreamCommit: 'a1b2c3d',
            themes: [CuratedManifestEntry(name: 'Storm')],
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('non-regular upstream LICENSE'),
          ),
        ),
      );

      // Trailing slash on a symlinked source directory must not bypass followLinks: false.
      final realDir = Directory(p.join(tempDir.path, 'real_src'))..createSync();
      final linkPath = p.join(tempDir.path, 'link_src');
      Link(linkPath).createSync(realDir.path);
      final trailingSlashLink = Directory('$linkPath${Platform.pathSeparator}');
      expect(
        () => compileUserBundle(sourceDir: trailingSlashLink),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('non-regular source directory'),
          ),
        ),
      );
      expect(
        () => compileUserBundle(sourceDir: Directory('')),
        throwsFormatException,
      );
    });

    test('compileUserBundle skips non-regular FIFO files safely', () {
      if (Platform.isWindows) {
        markTestSkipped('POSIX mkfifo is not available on Windows.');
        return;
      }
      final tempDir = Directory.systemTemp.createTempSync('user_fifo_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      File(p.join(tempDir.path, 'Storm.ghostty'))
          .writeAsStringSync(_sampleGhosttyDark);
      final fifoPath = p.join(tempDir.path, 'Trap.ghostty');
      final mkfifo = Process.runSync('mkfifo', [fifoPath]);
      if (mkfifo.exitCode != 0) {
        markTestSkipped('mkfifo unavailable: ${mkfifo.stderr}');
        return;
      }

      final bundleJson = compileUserBundle(sourceDir: tempDir);
      final parsed = parseThemeBundleJson(bundleJson, source: .user);
      expect(parsed.entries, hasLength(1));
      expect(parsed.entries.single.id, equals('user:storm'));
    });

    test('parses sRGB and Display P3 .itermcolors XML and compiles --mode user bundle', () {
      final srgbTheme = parseItermColorsXml(
        _buildSampleItermColorsXml(useP3: false),
        id: 'user:srgb_sample',
        name: 'sRGB Sample',
      );
      final p3Theme = parseItermColorsXml(
        _buildSampleItermColorsXml(useP3: true),
        id: 'user:p3_sample',
        name: 'P3 Sample',
      );
      expect(srgbTheme.brightness, equals(TerminalBrightness.dark));
      expect(p3Theme.brightness, equals(TerminalBrightness.dark));
      // Saturated red cursor (0.95, 0.3, 0.2) converts to higher sRGB red in P3.
      expect(srgbTheme.cursorColor, equals(const Color(242, 77, 51)));
      expect(p3Theme.cursorColor, equals(const Color(255, 56, 30)));
      expect(() => p3Theme.ansi[0] = Colors.red, throwsUnsupportedError);

      // Omitted Selection Color falls back to blendSrgbColors(bg, fg, 0.25).
      final noSelectionXml = _buildSampleItermColorsXml(useP3: false)
          .replaceFirst(
            RegExp(r'<key>Selection Color</key><dict>[\s\S]*?</dict>'),
            '',
          );
      final noSelTheme = parseItermColorsXml(
        noSelectionXml,
        id: 'user:no_sel',
        name: 'No Sel',
      );
      expect(
        noSelTheme.selectionBackground,
        equals(
          blendSrgbColors(noSelTheme.background, noSelTheme.foreground, 0.25),
        ),
      );

      // Non-finite NaN component throws ThemeParseException (never UnsupportedError).
      final nanXml = _buildSampleItermColorsXml(useP3: false)
          .replaceFirst('<real>0.1</real>', '<real>NaN</real>');
      expect(
        () => parseItermColorsXml(nanXml, id: 'user:nan', name: 'NaN'),
        throwsA(isA<ThemeParseException>()),
      );

      // Odd child count or misaligned <key>/value pairs throw ThemeParseException.
      final oddRootXml = _buildSampleItermColorsXml(useP3: false).replaceFirst(
        '<key>Foreground Color</key>',
        '<string>stray</string><key>Foreground Color</key>',
      );
      expect(
        () => parseItermColorsXml(oddRootXml, id: 'user:odd', name: 'Odd'),
        throwsA(isA<ThemeParseException>()),
      );
      final doubleKeyXml = _buildSampleItermColorsXml(useP3: false)
          .replaceFirst(
            '<key>Foreground Color</key>',
            '<key>Extra</key><key>Foreground Color</key>',
          );
      expect(
        () => parseItermColorsXml(doubleKeyXml, id: 'user:dk', name: 'DK'),
        throwsA(isA<ThemeParseException>()),
      );
      final oddColorDictXml = _buildSampleItermColorsXml(useP3: false)
          .replaceFirst(
            '<key>Red Component</key>',
            '<string>stray</string><key>Red Component</key>',
          );
      expect(
        () => parseItermColorsXml(oddColorDictXml, id: 'user:oc', name: 'OC'),
        throwsA(isA<ThemeParseException>()),
      );
      final badColorPairXml = _buildSampleItermColorsXml(useP3: false)
          .replaceFirst(
            '<key>Red Component</key><real>0.1</real>',
            '<string>Red Component</string><real>0.1</real>',
          );
      expect(
        () => parseItermColorsXml(badColorPairXml, id: 'user:bp', name: 'BP'),
        throwsA(isA<ThemeParseException>()),
      );

      final tempDir = Directory.systemTemp.createTempSync('user_bundle_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      File(p.join(tempDir.path, 'Storm.ghostty'))
          .writeAsStringSync(_sampleGhosttyDark);
      File(p.join(tempDir.path, 'Custom.itermcolors'))
          .writeAsStringSync(_buildSampleItermColorsXml(useP3: true));
      // Extensionless non-theme files (README/LICENSE) and oversized files are skipped safely.
      File(p.join(tempDir.path, 'README')).writeAsStringSync('Not a theme');
      File(p.join(tempDir.path, 'Huge.ghostty'))
          .writeAsStringSync('a' * (300 * 1024));

      final userJson = compileUserBundle(sourceDir: tempDir);
      final parsed = parseThemeBundleJson(userJson, source: .user);
      expect({
        for (final e in parsed.entries) e.id,
      }, equals({'user:storm', 'user:custom'}));
    });

    test('compileUserBundle preserves dotted theme names and skips non-theme extensions', () {
      final tempDir = Directory.systemTemp.createTempSync('user_dotted_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      File(p.join(tempDir.path, 'Hopscotch.256'))
          .writeAsStringSync(_sampleGhosttyDark);
      File(p.join(tempDir.path, 'Rothko — No. 4'))
          .writeAsStringSync(_sampleGhosttyLight);
      File(p.join(tempDir.path, '🇺🇸 U.S. Navy'))
          .writeAsStringSync(_sampleGhosttyDark);
      // Conventional non-theme extensions and trailing-dot names are skipped.
      File(p.join(tempDir.path, 'notes.txt'))
          .writeAsStringSync(_sampleGhosttyDark);
      File(p.join(tempDir.path, 'existing_bundle.json'))
          .writeAsStringSync(_sampleGhosttyDark);
      if (!Platform.isWindows) {
        File(p.join(tempDir.path, 'trailing.'))
            .writeAsStringSync(_sampleGhosttyDark);
      }

      final bundleJson = compileUserBundle(sourceDir: tempDir);
      final parsed = parseThemeBundleJson(bundleJson, source: .user);
      expect(parsed.warnings, isEmpty);
      expect(
        {for (final e in parsed.entries) e.id: e.name},
        equals(<String, String>{
          'user:hopscotch_256': 'Hopscotch.256',
          'user:rothko_no_4': 'Rothko — No. 4',
          'user:u_s_navy': '🇺🇸 U.S. Navy',
        }),
      );

      expect(
        isSupportedThemeFilename(
          'trailing.',
          allowedExtensions: knownLooseThemeExtensions,
        ),
        isFalse,
      );
      expect(
        isSupportedThemeFilename(
          '.hidden',
          allowedExtensions: knownLooseThemeExtensions,
        ),
        isFalse,
      );
      expect(
        isSupportedThemeFilename(
          '',
          allowedExtensions: knownLooseThemeExtensions,
        ),
        isFalse,
      );
      expect(
        stripKnownThemeExtension('Hopscotch.256'),
        equals('Hopscotch.256'),
      );
      expect(
        stripKnownThemeExtension('Hopscotch.256.ghostty'),
        equals('Hopscotch.256'),
      );
    });

    test(
      'compileUserBundle trims whitespace-only and padded filename stems',
      () {
        final tempDir = Directory.systemTemp.createTempSync('user_ws_stem_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        File(p.join(tempDir.path, ' .ghostty'))
            .writeAsStringSync(_sampleGhosttyDark);
        File(p.join(tempDir.path, '  My Theme  .ghostty'))
            .writeAsStringSync(_sampleGhosttyLight);

        final bundleJson = compileUserBundle(sourceDir: tempDir);
        final parsed = parseThemeBundleJson(bundleJson, source: .user);
        expect(parsed.warnings, isEmpty);
        expect(parsed.entries, hasLength(2));
        expect(
          {for (final e in parsed.entries) e.id: e.name},
          equals(<String, String>{
            'user:theme': 'theme',
            'user:my_theme': 'My Theme',
          }),
        );
      },
    );

    test('CLI validates flags, rejects unknown or positional args, and compiles bundles', () async {
      final prevExitCode = exitCode;
      addTearDown(() => exitCode = prevExitCode);

      final tempDir = Directory.systemTemp.createTempSync('sync_cli_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      Directory(p.join(tempDir.path, 'ghostty')).createSync(recursive: true);
      File(p.join(tempDir.path, 'ghostty', 'Storm'))
          .writeAsStringSync(_sampleGhosttyDark);
      File(p.join(tempDir.path, 'licenses.yml')).writeAsStringSync('''
Storm:
  license: MIT
''');
      final manifestPath = p.join(tempDir.path, 'manifest.yaml');
      File(manifestPath).writeAsStringSync('''
upstreamCommit: 1234567a
themes:
  - name: Storm
''');
      final outPath = p.join(tempDir.path, 'out', 'curated.json');
      final licPath = p.join(tempDir.path, 'out', 'LICENSE.txt');

      // Unknown flags and stray positional args exit 2 without writing files.
      exitCode = 0;
      await sync_tool.main([
        '--mode',
        'curated',
        '--source-dir',
        tempDir.path,
        '--manifest',
        manifestPath,
        '--output',
        outPath,
        '--license-output',
        licPath,
        '--totally-unknown-flag',
        'ignored',
      ]);
      expect(exitCode, equals(2));
      expect(File(outPath).existsSync(), isFalse);

      // Dangling --upstream-commit followed by another flag or positional arg exits 2.
      exitCode = 0;
      await sync_tool.main([
        '--mode',
        'curated',
        '--source-dir',
        tempDir.path,
        '--manifest',
        manifestPath,
        '--output',
        outPath,
        '--license-output',
        licPath,
        '--upstream-commit',
        '--help',
      ]);
      expect(exitCode, equals(2));
      expect(File(outPath).existsSync(), isFalse);

      // Stray positional argument exits 2.
      exitCode = 0;
      await sync_tool.main([
        '--mode',
        'curated',
        '--source-dir',
        tempDir.path,
        '--manifest',
        manifestPath,
        '--output',
        outPath,
        '--license-output',
        licPath,
        'stray-positional',
      ]);
      expect(exitCode, equals(2));
      expect(File(outPath).existsSync(), isFalse);

      // Help exits 0.
      exitCode = 0;
      await sync_tool.main(['--help']);
      expect(exitCode, equals(0));

      // Valid curated CLI run writes bundle with --upstream-commit override.
      exitCode = 0;
      await sync_tool.main([
        '--mode',
        'curated',
        '--source-dir',
        tempDir.path,
        '--manifest',
        manifestPath,
        '--output',
        outPath,
        '--license-output',
        licPath,
        '--upstream-commit',
        'deadbeef',
      ]);
      expect(exitCode, equals(0));
      final parsed = parseThemeBundleJson(
        File(outPath).readAsStringSync(),
        source: .bundled,
      );
      expect(parsed.upstreamCommit, equals('deadbeef'));
      expect(parsed.entries, hasLength(1));
      expect(File(licPath).existsSync(), isTrue);

      // --mode user requires --output and writes user bundle when provided.
      final userDir = Directory(p.join(tempDir.path, 'user_themes'))
        ..createSync();
      File(p.join(userDir.path, 'Storm.ghostty'))
          .writeAsStringSync(_sampleGhosttyDark);

      exitCode = 0;
      await sync_tool.main(['--mode', 'user', '--source-dir', userDir.path]);
      expect(exitCode, equals(2));

      final userOutPath = p.join(tempDir.path, 'out', 'user.json');
      exitCode = 0;
      await sync_tool.main([
        '--mode',
        'user',
        '--source-dir',
        userDir.path,
        '--output',
        userOutPath,
      ]);
      expect(exitCode, equals(0));
      final parsedUser = parseThemeBundleJson(
        File(userOutPath).readAsStringSync(),
        source: .user,
      );
      expect(parsedUser.entries, hasLength(1));
    });

    test('bundled assets/themes/curated_themes.json matches manifest and full license text', () {
      final ftermRoot = _locateFtermRoot();
      final manifestFile = File(
        p.join(ftermRoot, 'tool', 'curated_iterm2_themes.yaml'),
      );
      final schemaFile = File(
        p.join(ftermRoot, 'tool', 'curated_iterm2_themes.schema.json'),
      );
      final bundleFile = File(
        p.join(ftermRoot, 'assets', 'themes', 'curated_themes.json'),
      );
      final licenseFile = File(
        p.join(ftermRoot, 'assets', 'themes', 'LICENSE-iterm2-themes.txt'),
      );
      expect(manifestFile.existsSync(), isTrue);
      expect(schemaFile.existsSync(), isTrue);
      expect(bundleFile.existsSync(), isTrue);
      expect(licenseFile.existsSync(), isTrue);

      final schemaJson =
          jsonDecode(schemaFile.readAsStringSync()) as Map<String, Object?>;
      final schemaProps = schemaJson['properties'] as Map<String, Object?>;
      final commitSchema =
          schemaProps['upstreamCommit'] as Map<String, Object?>;
      final commitPattern = RegExp(commitSchema['pattern'] as String);
      final themesSchema = schemaProps['themes'] as Map<String, Object?>;
      expect(themesSchema['uniqueItems'], isTrue);
      final itemSchema = themesSchema['items'] as Map<String, Object?>;
      final itemProps = itemSchema['properties'] as Map<String, Object?>;
      final nameSchema = itemProps['name'] as Map<String, Object?>;
      final namePattern = RegExp(nameSchema['pattern'] as String);
      final disallowedNames = <String>{
        for (final item
            in (nameSchema['not'] as Map<String, Object?>)['enum']
                as List<Object?>)
          item as String,
      };

      // Verify raw curated_iterm2_themes.yaml conforms to curated_iterm2_themes.schema.json.
      final rawManifestYaml =
          loadYaml(manifestFile.readAsStringSync()) as YamlMap;
      expect({
        for (final k in rawManifestYaml.keys) k as String,
      }, equals(const <String>{'upstreamCommit', 'themes'}));
      expect(
        rawManifestYaml['upstreamCommit'] as String,
        matches(commitPattern),
      );
      final rawThemeItems = rawManifestYaml['themes'] as YamlList;
      final seenRawNames = <String>{};
      for (final rawItem in rawThemeItems) {
        final itemMap = rawItem as YamlMap;
        expect({
          for (final k in itemMap.keys) k as String,
        }, everyElement(anyOf('name', 'pairedWith')));
        final name = itemMap['name'] as String;
        expect(seenRawNames.add(name), isTrue, reason: 'Duplicate name $name');
        expect(disallowedNames, isNot(contains(name)));
        expect(name, matches(namePattern));
        if (itemMap['pairedWith'] case final String pairedWith) {
          expect(disallowedNames, isNot(contains(pairedWith)));
          expect(pairedWith, matches(namePattern));
        }
      }

      final manifest = parseCuratedManifest(
        manifestFile.readAsStringSync(),
        sourceUrl: manifestFile.uri,
      );
      expect(manifest.themes, hasLength(77));
      expect(
        () => parseCuratedManifest('upstreamCommit: ""\nthemes: []\n'),
        throwsFormatException,
      );
      expect(
        () => parseCuratedManifest(
          'upstreamCommit: abc123\nthemes:\n  - name: Storm\n',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('7-40 character hex SHA'),
          ),
        ),
      );
      expect(
        () => parseCuratedManifest(
          'upstreamCommit: a1b2c3d\nunknownKey: true\nthemes:\n  - name: Storm\n',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('unknownKey'),
          ),
        ),
      );
      expect(
        () => parseCuratedManifest(
          'upstreamCommit: a1b2c3d\nthemes:\n  - name: "   "\n',
        ),
        throwsFormatException,
      );
      expect(
        () => parseCuratedManifest(
          'upstreamCommit: a1b2c3d\nthemes:\n  - name: Storm\n    pairedWith: "   "\n',
        ),
        throwsFormatException,
      );
      expect(
        () => parseCuratedManifest(
          'upstreamCommit: a1b2c3d\nthemes:\n  - not-a-map\n',
        ),
        throwsFormatException,
      );
      final nullablePairManifest = parseCuratedManifest(
        'upstreamCommit: a1b2c3d\nthemes:\n  - name: Storm\n    pairedWith: null\n',
      );
      expect(nullablePairManifest.themes.single.pairedWith, isNull);
      expect(
        () => parseCuratedManifest('- not-a-map\n'),
        throwsFormatException,
      );

      final rawJson = bundleFile.readAsStringSync();
      expect(rawJson.length, lessThanOrEqualTo(100 * 1024));
      expect(
        gzip.encode(utf8.encode(rawJson)).length,
        lessThanOrEqualTo(16 * 1024),
      );
      final parsed = parseThemeBundleJson(rawJson, source: .bundled);
      expect(parsed.upstreamCommit, equals(manifest.upstreamCommit));
      expect(parsed.entries.length, equals(manifest.themes.length));
      expect(parsed.warnings, isEmpty);
      final normalizedJson = rawJson.replaceAll('\r\n', '\n');
      expect(
        '${encodeThemeBundleJson(entries: parsed.entries, upstreamCommit: parsed.upstreamCommit, pretty: true)}\n',
        equals(normalizedJson),
      );

      final licenseText = licenseFile.readAsStringSync();
      expect(
        licenseText,
        contains(
          'TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION',
        ),
      );
      expect(licenseText, contains('END OF TERMS AND CONDITIONS'));

      final ids = {for (final e in parsed.entries) e.id};
      expect(ids, contains('iterm2:catppuccin_mocha'));
      expect(ids, contains('iterm2:gruvbox_dark'));
      expect(ids, contains('iterm2:tokyonight_storm'));
      expect(ids, contains('iterm2:penumbra_dark'));
      expect(ids, contains('iterm2:penumbra_dark_plus'));
      expect(ids, contains('iterm2:penumbra_dark_plus_plus'));
    });
  });
}

String _locateFtermRoot() {
  for (final candidate in [
    File('pubspec.yaml'),
    File(p.join('apps', 'fterm', 'pubspec.yaml')),
  ]) {
    if (candidate.existsSync() &&
        candidate.readAsStringSync().contains('name: fterm')) {
      return candidate.parent.path;
    }
  }
  throw StateError('Unable to locate apps/fterm/pubspec.yaml');
}
