import 'dart:io';

import 'package:flutter/painting.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:path/path.dart' as p;
import 'package:termui/termui.dart' as tui;

Directory _locateFtermRoot() {
  final cwd = Directory.current;
  if (File(p.join(cwd.path, 'pubspec.yaml')).existsSync() &&
      File(p.join(cwd.path, 'assets', 'themes', 'curated_themes.json'))
          .existsSync()) {
    return cwd;
  }
  final nested = Directory(p.join(cwd.path, 'apps', 'fterm'));
  if (File(p.join(nested.path, 'pubspec.yaml')).existsSync()) {
    return nested;
  }
  return cwd;
}

double _contrastRatio(Color a, Color b) => tui.TerminalContrast.contrastRatio(
  tui.Color.argb(a.toARGB32()),
  tui.Color.argb(b.toARGB32()),
);

tui.TerminalColorTheme _syntheticLowContrastDarkTheme() =>
    const tui.TerminalColorTheme(
      id: 'synthetic_low_contrast_dark',
      name: 'Synthetic Low Contrast Dark',
      brightness: .dark,
      foreground: tui.Color(0x45, 0x48, 0x52),
      background: tui.Color(0x1C, 0x1E, 0x24),
      cursorColor: tui.Color(0x38, 0x3C, 0x46),
      cursorTextColor: tui.Color(0x1C, 0x1E, 0x24),
      selectionBackground: tui.Color(0x28, 0x2C, 0x34),
      ansi: <tui.Color>[
        tui.Color(0x22, 0x24, 0x2A),
        tui.Color(0x48, 0x28, 0x2C), // low-contrast red (ANSI 1)
        tui.Color(0x26, 0x42, 0x30), // low-contrast green (ANSI 2)
        tui.Color(0x4A, 0x44, 0x28), // low-contrast yellow (ANSI 3)
        tui.Color(0x28, 0x34, 0x52), // low-contrast blue (ANSI 4)
        tui.Color(0x42, 0x2C, 0x4C),
        tui.Color(0x24, 0x40, 0x46), // low-contrast cyan (ANSI 6)
        tui.Color(0x4C, 0x50, 0x58),
        tui.Color(0x34, 0x38, 0x40),
        tui.Color(0x52, 0x32, 0x36),
        tui.Color(0x30, 0x4C, 0x3A),
        tui.Color(0x54, 0x4E, 0x32),
        tui.Color(0x32, 0x3E, 0x5C),
        tui.Color(0x4C, 0x36, 0x56),
        tui.Color(0x2E, 0x4A, 0x50),
        tui.Color(0x56, 0x5A, 0x62),
      ],
    );

void main() {
  late List<ThemeCatalogEntry> curatedEntries;
  late List<tui.TerminalColorTheme> allThemes;

  setUpAll(() {
    final bundleFile = File(
      p.join(
        _locateFtermRoot().path,
        'assets',
        'themes',
        'curated_themes.json',
      ),
    );
    expect(bundleFile.existsSync(), isTrue);
    final parsed = parseThemeBundleJson(
      bundleFile.readAsStringSync(),
      source: FtermThemeSource.bundled,
    );
    expect(parsed.warnings, isEmpty);
    expect(parsed.entries, isNotEmpty);
    curatedEntries = parsed.entries;
    allThemes = <tui.TerminalColorTheme>[
      ...coreFtermBuiltInThemes,
      for (final entry in curatedEntries) entry.theme,
    ];
  });

  group('FtermOverlayPalette contrast guardrails', () {
    test('100% of curated themes and 6 core built-ins satisfy WCAG contrast against surface and surfaceAlt', () {
      expect(coreFtermBuiltInThemes.length, equals(6));
      for (final theme in allThemes) {
        final palette = FtermOverlayPalette.fromTerminalTheme(theme);

        for (final (label, color) in <(String, Color)>[
          ('foreground', palette.foreground),
          ('accent', palette.accent),
          ('danger', palette.danger),
          ('warning', palette.warning),
        ]) {
          expect(
            (color.toARGB32() >>> 24),
            equals(0xFF),
            reason: '${theme.id} $label must be opaque',
          );
          expect(
            _contrastRatio(color, palette.surface),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} $label vs surface',
          );
          expect(
            _contrastRatio(color, palette.surfaceAlt),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} $label vs surfaceAlt',
          );
        }

        expect(
          (palette.muted.toARGB32() >>> 24),
          equals(0xFF),
          reason: '${theme.id} muted must be opaque (never translucent)',
        );
        expect(palette.muted.a, equals(1.0));
        expect(
          _contrastRatio(palette.muted, palette.surface),
          greaterThanOrEqualTo(3.0),
          reason: '${theme.id} muted vs surface',
        );
        expect(
          _contrastRatio(palette.muted, palette.surfaceAlt),
          greaterThanOrEqualTo(3.0),
          reason: '${theme.id} muted vs surfaceAlt',
        );
      }
    });

    test('muted uses opaque lerp over surfaceAlt (mutation-resistant alpha guard) and clamps low-contrast palettes', () {
      final themesToCheck = <tui.TerminalColorTheme>[
        tui.TerminalColorTheme.termuiDark,
        tui.TerminalColorTheme.termuiLight,
        _syntheticLowContrastDarkTheme(),
      ];

      for (final theme in themesToCheck) {
        final palette = FtermOverlayPalette.fromTerminalTheme(theme);
        final legacyAlphaMuted = Color(theme.foreground.argb)
            .withValues(alpha: 0.65);

        expect(
          (palette.muted.toARGB32() >>> 24),
          equals(0xFF),
          reason: '${theme.id} muted alpha byte must be 0xFF',
        );
        expect(palette.muted.a, equals(1.0));
        expect(palette.muted, isNot(equals(legacyAlphaMuted)));
        expect(
          _contrastRatio(palette.muted, palette.surface),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          _contrastRatio(palette.muted, palette.surfaceAlt),
          greaterThanOrEqualTo(3.0),
        );
      }
    });

    test(
      'falls back cleanly to highest-contrast polarity on mid-luminance themes',
      () {
        for (final (id, brightness, bg, fg)
            in <(String, tui.TerminalBrightness, tui.Color, tui.Color)>[
              (
                'mid_gray_dark',
                .dark,
                const tui.Color(0x6E, 0x6E, 0x6E),
                const tui.Color(0x70, 0x70, 0x70),
              ),
              (
                'mid_gray_split_dark',
                .dark,
                const tui.Color(0x69, 0x69, 0x69),
                const tui.Color(0x70, 0x70, 0x70),
              ),
              (
                'mid_gray_light',
                .light,
                const tui.Color(0x84, 0x84, 0x84),
                const tui.Color(0x80, 0x80, 0x80),
              ),
            ]) {
          final theme = tui.TerminalColorTheme.termuiDark.copyWith(
            id: id,
            name: id,
            brightness: brightness,
            background: bg,
            foreground: fg,
            ansi: List<tui.Color>.filled(16, fg),
          );
          final palette = FtermOverlayPalette.fromTerminalTheme(theme);
          for (final color in <Color>[
            palette.foreground,
            palette.accent,
            palette.danger,
            palette.warning,
          ]) {
            expect(
              _contrastRatio(color, palette.surface),
              greaterThanOrEqualTo(4.0),
              reason: '$id $color vs surface',
            );
            expect(
              _contrastRatio(color, palette.surfaceAlt),
              greaterThanOrEqualTo(4.0),
              reason: '$id $color vs surfaceAlt',
            );
          }
          expect(
            _contrastRatio(palette.muted, palette.surface),
            greaterThanOrEqualTo(3.0),
          );
          expect(
            _contrastRatio(palette.muted, palette.surfaceAlt),
            greaterThanOrEqualTo(3.0),
          );
        }
      },
    );
  });

  group('Shell chrome & badge contrast guardrails', () {
    test('search highlights, solid badges, and alpha-blended NEW pill meet WCAG floors across all themes', () {
      for (final theme in allThemes) {
        final bg = Color(theme.background.argb);
        final chromeBg = resolveShellChromeBackground(theme);

        final search = resolveShellSearchHighlightColors(theme);
        expect(
          _contrastRatio(search.match, bg),
          greaterThanOrEqualTo(3.0),
          reason: '${theme.id} searchMatchColor vs background',
        );
        expect(
          _contrastRatio(search.activeMatch, bg),
          greaterThanOrEqualTo(3.0),
          reason: '${theme.id} activeSearchMatchColor vs background',
        );

        final pill = resolveWhatsNewPillColors(theme);
        final pillEffectiveBg = Color.alphaBlend(pill.fill, chromeBg);
        expect(
          (pillEffectiveBg.toARGB32() >>> 24),
          equals(0xFF),
          reason: '${theme.id} blended NEW pill background must be opaque',
        );
        expect(
          _contrastRatio(pill.foreground, pillEffectiveBg),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.id} NEW pill foreground vs blended fill',
        );

        for (final ansiSlot in const <int>[2, 3, 4]) {
          final badge = resolveShellSolidBadgeColors(
            rawFill: Color(theme.resolveAnsi256(ansiSlot).argb),
            preferredText: bg,
            surfaceBackground: chromeBg,
          );
          expect(
            _contrastRatio(badge.fill, chromeBg),
            greaterThanOrEqualTo(3.0),
            reason: '${theme.id} ANSI $ansiSlot badge fill vs chromeBg',
          );
          expect(
            _contrastRatio(badge.text, badge.fill),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} ANSI $ansiSlot badge text vs badge fill',
          );
        }
      }
    });

    test('low-contrast themes (Penumbra Dark and synthetic palette) clamp badge text, NEW pill, and dirty tinted tabs', () {
      final penumbra = curatedEntries
          .firstWhere((e) => e.id == 'iterm2:penumbra_dark')
          .theme;
      final synthetic = _syntheticLowContrastDarkTheme();

      for (final theme in <tui.TerminalColorTheme>[penumbra, synthetic]) {
        final chromeBg = resolveShellChromeBackground(theme);
        final bg = Color(theme.background.argb);

        final leaderBadge = resolveShellSolidBadgeColors(
          rawFill: Color(theme.resolveAnsi256(4).argb),
          preferredText: bg,
          surfaceBackground: chromeBg,
        );
        expect(
          _contrastRatio(leaderBadge.fill, chromeBg),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          _contrastRatio(leaderBadge.text, leaderBadge.fill),
          greaterThanOrEqualTo(4.5),
        );

        final pill = resolveWhatsNewPillColors(theme);
        expect(
          _contrastRatio(
            pill.foreground,
            Color.alphaBlend(pill.fill, chromeBg),
          ),
          greaterThanOrEqualTo(4.5),
        );

        // Dirty-editor warning text over bright amber/yellow tinted tabs (#641).
        final warning = Color(theme.resolveAnsi256(3).argb);
        for (final tintedBg in const <Color>[
          Color(0xFFE5C07B),
          Color(0xFFFFD88A),
          Color(0xFF4A4428),
        ]) {
          final dirtyFg = clampShellColorContrast(
            warning,
            tintedBg,
            minRatio: 4.5,
          );
          expect(
            _contrastRatio(dirtyFg, tintedBg),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} dirty text over tinted tab $tintedBg',
          );
        }
      }
    });

    test('termui_dark and termui_light keep 3.0:1 status dots and icons intact over chrome background', () {
      for (final theme in const <tui.TerminalColorTheme>[
        tui.TerminalColorTheme.termuiDark,
        tui.TerminalColorTheme.termuiLight,
      ]) {
        final chromeBg = resolveShellChromeBackground(theme);
        for (final ansiSlot in const <int>[1, 2, 3, 4, 6]) {
          final raw = Color(theme.resolveAnsi256(ansiSlot).argb);
          final clamped = clampShellColorContrast(raw, chromeBg, minRatio: 3.0);
          expect(
            clamped,
            equals(raw),
            reason:
                '${theme.id} ANSI $ansiSlot should remain unchanged at 3.0:1',
          );
        }
      }
    });
  });
}
