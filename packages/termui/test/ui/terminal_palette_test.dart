import 'dart:math' as math;

import 'package:termui/termui.dart';
import 'package:test/test.dart';

void main() {
  _defineColorAnsiTests();
  _defineCompositorAndDimmerTests();
  _defineAnsiRoundTripTests();
  _definePaletteAndContrastTests();
}

void _defineColorAnsiTests() {
  group('Color.ansi', () {
    test('encodes 0..255 into 0x00010000..0x000100FF without transparency', () {
      for (var i = 0; i < 256; i++) {
        final c = Color.ansi(i);
        expect(c.isAnsiIndexed, isTrue);
        expect(c.ansiIndex, equals(i));
        expect(c.isTransparent, isFalse);
        expect(c.argb & 0xFFFFFF00, equals(0x00010000));
      }
      expect(Color.argb(0).isAnsiIndexed, isFalse);
      expect(Color.argb(0).isTransparent, isTrue);
      expect(const Color(0, 0, 170).isAnsiIndexed, isFalse);
      expect(const Color(0, 0, 170).isTransparent, isFalse);
    });

    test('withAlpha(0) never collides with Color.ansi sentinel range', () {
      for (var i = 0; i < 256; i++) {
        final fromRgb = Color(1, 0, i).argb.withAlpha(0);
        expect(fromRgb, equals(0));
        expect(fromRgb.isAnsiIndexed, isFalse);
        expect(fromRgb.isTransparent, isTrue);

        final fromAnsi = Color.ansi(i).argb.withAlpha(0);
        expect(fromAnsi, equals(0));
        expect(fromAnsi.isAnsiIndexed, isFalse);
        expect(fromAnsi.isTransparent, isTrue);
      }
      final translucent = const Color(1, 0, 4).argb.withAlpha(128);
      expect(translucent, equals(0x80010004));
      expect(translucent.isAnsiIndexed, isFalse);
      expect(translucent.a, equals(128));
    });

    test('emits palette SGR codes for foregroundCode and backgroundCode', () {
      expect(const Color.ansi(4).foregroundCode, equals('\x1b[34m'));
      expect(const Color.ansi(12).foregroundCode, equals('\x1b[94m'));
      expect(const Color.ansi(196).foregroundCode, equals('\x1b[38;5;196m'));
      expect(const Color.ansi(1).backgroundCode, equals('\x1b[41m'));
      expect(const Color.ansi(9).backgroundCode, equals('\x1b[101m'));
      expect(const Color.ansi(235).backgroundCode, equals('\x1b[48;5;235m'));
    });
  });
}

void _defineCompositorAndDimmerTests() {
  group('Compositor, blendColor, and DimmerEffect with Color.ansi', () {
    test('preserves Color.ansi across blendColor and Compositor', () {
      final blue = const Color.ansi(4).argb;
      final bg = const Color.ansi(0).argb;
      expect(blendColor(blue, 0), equals(blue));
      expect(blendColor(0, blue), equals(blue));
      expect(blendColor(blue, bg), equals(blue));

      final layer = Buffer.blank(4, 1)
        ..writeString(
          0,
          0,
          'dir ',
          const Style(foreground: Color.ansi(4), background: Color.ansi(0)),
        );
      final target = Buffer.blank(4, 1);
      Compositor().composite(
        target: target,
        layers: [LayeredBuffer(buffer: layer, x: 0, y: 0)],
      );
      expect(target.getForeground(0, 0), equals(blue));
      expect(target.getBackground(0, 0), equals(bg));
    });

    test('blends translucent overlay over Color.ansi via legacyVga', () {
      final translucentWhite = const Color.argb(0x80FFFFFF).argb;
      final ansiBlack = const Color.ansi(0).argb;
      final blended = blendColor(translucentWhite, ansiBlack);
      expect(blended.isAnsiIndexed, isFalse);
      expect(blended.a, equals(255));
      expect(blended.r, greaterThan(100));
    });

    test(
      'DimmerEffect resolves Color.ansi and supports light barrierColor',
      () {
        final buf = Buffer.blank(2, 1)
          ..writeString(
            0,
            0,
            'A',
            const Style(foreground: Color.ansi(4), background: Color.ansi(15)),
          );
        const DimmerEffect(
          scalar: 0.5,
        ).applyEffect(buf, const Rect(0, 0, 2, 1));
        expect(buf.getForeground(0, 0).isAnsiIndexed, isFalse);
        expect(buf.getForeground(0, 0).b, equals(85));
        expect(buf.getBackground(0, 0).r, equals(127));

        final lightBuf = Buffer.blank(1, 1);
        const DimmerEffect(
          scalar: 0.5,
          barrierColor: Color(0, 0, 0),
          defaultForeground: Color(0x65, 0x7B, 0x83),
          defaultBackground: Color(0xFD, 0xF6, 0xE3),
        ).applyEffect(lightBuf, const Rect(0, 0, 1, 1));
        expect(lightBuf.getBackground(0, 0).r, equals(127));
        expect(lightBuf.getForeground(0, 0).r, equals(51));
      },
    );
  });
}

void _defineAnsiRoundTripTests() {
  group('Buffer ANSI & Renderer round-trip with Color.ansi', () {
    test(
      'toAnsiString and fromAnsi preserve basic, bright, 256, and ul colors',
      () {
        final src = Buffer.blank(4, 1)
          ..writeString(
            0,
            0,
            'A',
            const Style(foreground: Color.ansi(4), background: Color.ansi(0)),
          )
          ..writeString(
            1,
            0,
            'B',
            const Style(
              foreground: Color.ansi(12),
              background: Color.ansi(9),
              underlineColor: Color.ansi(202),
              underlineStyle: .single,
            ),
          )
          ..writeString(
            2,
            0,
            'C',
            const Style(
              foreground: Color.ansi(220),
              background: Color.ansi(235),
            ),
          );

        final ansi = src.toAnsiString();
        expect(ansi, contains('\x1b[34;40m'));
        expect(ansi, contains('94'));
        expect(ansi, contains('101'));
        expect(ansi, contains('58:5:202m'));
        expect(ansi, contains('38;5;220;48;5;235m'));

        final parsed = BufferAnsiSerialization.fromAnsi(
          ansi,
          width: 4,
          height: 1,
        );
        expect(parsed.getForeground(0, 0), equals(const Color.ansi(4).argb));
        expect(parsed.getBackground(0, 0), equals(const Color.ansi(0).argb));
        expect(parsed.getForeground(1, 0), equals(const Color.ansi(12).argb));
        expect(parsed.getBackground(1, 0), equals(const Color.ansi(9).argb));
        expect(
          parsed.getUnderlineColor(1, 0),
          equals(const Color.ansi(202).argb),
        );
        expect(parsed.getForeground(2, 0), equals(const Color.ansi(220).argb));
        expect(parsed.getBackground(2, 0), equals(const Color.ansi(235).argb));
      },
    );

    test('Renderer emits compact ANSI palette SGR sequences', () {
      final renderer = Renderer(3, 1);
      final back = Buffer.blank(3, 1)
        ..writeString(
          0,
          0,
          'X',
          const Style(
            foreground: Color.ansi(4),
            background: Color.ansi(10),
            underlineColor: Color.ansi(196),
            underlineStyle: .single,
          ),
        );
      final out = StringBuffer();
      renderer.render(back, out);
      final emitted = out.toString();
      expect(emitted, contains('34;102'));
      expect(emitted, contains('\x1b[58:5:196m'));
    });

    test('fromAnsi ignores out-of-range 256-color indices without masking', () {
      final parsed = BufferAnsiSerialization.fromAnsi(
        '\x1b[38;5;300;48;5;-1;58:5:256;38:5:-5;1mA\x1b[0m',
        width: 2,
        height: 1,
      );
      expect(parsed.getForeground(0, 0), equals(0));
      expect(parsed.getBackground(0, 0), equals(0));
      expect(parsed.getUnderlineColor(0, 0), equals(0));
      expect(parsed.getModifiers(0, 0) & Modifier.bold, equals(Modifier.bold));
    });
  });
}

void _expectAnsiSlotsMeetRatio(
  TerminalColorTheme theme,
  double minRatio, {
  required int skipSlot,
}) {
  for (var i = 0; i < 16; i++) {
    if (i == skipSlot) continue;
    final ratio = TerminalContrast.contrastRatio(
      theme.resolveAnsi256(i),
      theme.background,
    );
    expect(ratio, greaterThanOrEqualTo(minRatio));
  }
}

void _definePaletteAndContrastTests() {
  group('TerminalColorTheme & TerminalContrast', () {
    test('all 8 presets have 16 ANSI colors and lookup by id works', () {
      expect(TerminalColorTheme.presets.length, equals(8));
      for (final preset in TerminalColorTheme.presets) {
        expect(preset.ansi.length, equals(16));
        expect(TerminalColorTheme.byId(preset.id), equals(preset));
      }
      expect(TerminalColorTheme.byId('unknown_id'), isNull);
    });

    test(
      'default termuiDark ANSI 4 blue has >= 4.5:1 contrast on background',
      () {
        const dark = TerminalColorTheme.termuiDark;
        final ratio = TerminalContrast.contrastRatio(
          dark.resolveAnsi256(4),
          dark.background,
        );
        expect(ratio, greaterThanOrEqualTo(4.5));
      },
    );

    test(
      'highContrast presets meet WCAG AAA (>= 7.0) on all fg ANSI slots',
      () {
        _expectAnsiSlotsMeetRatio(
          TerminalColorTheme.highContrastDark,
          7.0,
          skipSlot: 0,
        );
        _expectAnsiSlotsMeetRatio(
          TerminalColorTheme.highContrastLight,
          7.0,
          skipSlot: 15,
        );
      },
    );

    test(
      'enforceMinimumContrast reaches AA (4.5) and AAA (7.0) while preserving hue',
      () {
        const darkBg = Color(0x14, 0x17, 0x1F);
        const darkBlue = Color(0x00, 0x00, 0x87); // 256-color index 18
        final aa = TerminalContrast.enforceMinimumContrast(
          darkBlue,
          darkBg,
          minRatio: 4.5,
        );
        expect(
          TerminalContrast.contrastRatio(aa, darkBg),
          greaterThanOrEqualTo(4.5),
        );
        expect(aa.b, greaterThan(aa.r));

        const lightBg = Color(0xFD, 0xF6, 0xE3);
        const brightYellow = Color(0xFF, 0xFF, 0x55);
        final aaa = TerminalContrast.enforceMinimumContrast(
          brightYellow,
          lightBg,
          minRatio: 7.0,
        );
        expect(
          TerminalContrast.contrastRatio(aaa, lightBg),
          greaterThanOrEqualTo(7.0),
        );
      },
    );

    test(
      'enforceMinimumContrast adjusts theme-bg collisions unless hasExplicitBackground is true',
      () {
        const gruvbox = TerminalColorTheme.gruvboxDark;
        expect(gruvbox.ansi[0], equals(gruvbox.background));

        // Implicit default background: colliding ANSI slot 0 IS adjusted.
        final adjusted = TerminalContrast.enforceMinimumContrast(
          gruvbox.ansi[0],
          gruvbox.background,
          minRatio: 4.5,
        );
        expect(
          TerminalContrast.contrastRatio(adjusted, gruvbox.background),
          greaterThanOrEqualTo(4.5),
        );

        // Explicit background: intentional fg == bg spoiler text is preserved.
        final preserved = TerminalContrast.enforceMinimumContrast(
          gruvbox.ansi[0],
          gruvbox.background,
          minRatio: 4.5,
          hasExplicitBackground: true,
        );
        expect(preserved, equals(gruvbox.ansi[0]));
      },
    );

    test('CustomPaletteOverrides round-trips JSON and applies to themes', () {
      expect(CustomPaletteOverrides.parseHexRgb('+112233'), isNull);
      expect(CustomPaletteOverrides.parseHexRgb('-112233'), isNull);
      expect(CustomPaletteOverrides.parseHexRgb('#+12345'), isNull);
      expect(CustomPaletteOverrides.parseHexRgb('#-12345'), isNull);

      final overrides = const CustomPaletteOverrides()
          .withAnsiSlot(4, const Color(0x66, 0xAA, 0xFF))
          .copyWith(background: const Color(0x10, 0x12, 0x18));
      final roundTripped = CustomPaletteOverrides.fromJson(overrides.toJson());
      expect(roundTripped, equals(overrides));

      final customized = TerminalColorTheme.termuiDark.withOverrides(overrides);
      expect(customized.background, equals(const Color(0x10, 0x12, 0x18)));
      expect(
        customized.resolveAnsi256(4),
        equals(const Color(0x66, 0xAA, 0xFF)),
      );
      expect(() => customized.ansi[0] = Colors.red, throwsUnsupportedError);
    });

    test(
      'TerminalContrast.srgbToOklab and inferBrightness classify colors accurately',
      () {
        final black = TerminalContrast.srgbToOklab(const Color(0, 0, 0));
        expect(black.l, closeTo(0.0, 1e-4));
        expect(black.a, closeTo(0.0, 1e-4));
        expect(black.b, closeTo(0.0, 1e-4));

        final white = TerminalContrast.srgbToOklab(const Color(255, 255, 255));
        expect(white.l, closeTo(1.0, 1e-4));
        expect(white.a, closeTo(0.0, 1e-4));
        expect(white.b, closeTo(0.0, 1e-4));

        // TokyoNight Storm background #24283B -> L ~ 0.2819, a ~ 0.0029, b ~ -0.0354.
        final stormBg = TerminalContrast.srgbToOklab(
          const Color(0x24, 0x28, 0x3B),
        );
        expect(stormBg.l, closeTo(0.2819, 1e-3));
        expect(stormBg.a, closeTo(0.0029, 1e-3));
        expect(stormBg.b, closeTo(-0.0354, 1e-3));

        expect(
          TerminalContrast.inferBrightness(
            TerminalColorTheme.termuiDark.background,
          ),
          equals(TerminalBrightness.dark),
        );
        expect(
          TerminalContrast.inferBrightness(
            TerminalColorTheme.termuiLight.background,
          ),
          equals(TerminalBrightness.light),
        );
        expect(
          TerminalContrast.inferBrightness(const Color(0x24, 0x28, 0x3B)),
          equals(TerminalBrightness.dark),
        );
        expect(
          TerminalContrast.inferBrightness(const Color(0xFD, 0xF6, 0xE3)),
          equals(TerminalBrightness.light),
        );
      },
    );

    test(
      'TerminalColorTheme.toJson and tryFromJson round-trip with and without selectionForeground',
      () {
        for (final theme in TerminalColorTheme.presets) {
          final json = theme.toJson();
          final parsed = TerminalColorTheme.tryFromJson(json);
          expect(parsed, isNotNull, reason: 'Failed to round-trip ${theme.id}');
          expect(parsed!.id, equals(theme.id));
          expect(parsed.name, equals(theme.name));
          expect(parsed.brightness, equals(theme.brightness));
          expect(parsed.foreground, equals(theme.foreground));
          expect(parsed.background, equals(theme.background));
          expect(parsed.cursorColor, equals(theme.cursorColor));
          expect(parsed.cursorTextColor, equals(theme.cursorTextColor));
          expect(parsed.selectionBackground, equals(theme.selectionBackground));
          expect(parsed.selectionForeground, equals(theme.selectionForeground));
          expect(parsed.ansi, equals(theme.ansi));
        }

        // termuiDark omits selectionForeground (21 colors); gruvboxDark includes it (22 colors).
        expect(
          TerminalColorTheme.termuiDark.toJson(),
          isNot(contains('selectionForeground')),
        );
        final withSelectionFg = TerminalColorTheme(
          id: 'custom_sel',
          name: 'Custom Selection',
          brightness: .dark,
          foreground: const Color(0xC0, 0xCA, 0xF5),
          background: const Color(0x24, 0x28, 0x3B),
          cursorColor: const Color(0xC0, 0xCA, 0xF5),
          cursorTextColor: const Color(0x1D, 0x20, 0x2F),
          selectionBackground: const Color(0x36, 0x4A, 0x82),
          selectionForeground: const Color(0xFF, 0xFF, 0xFF),
          ansi: TerminalColorTheme.termuiDark.ansi,
        );
        final reparsed = TerminalColorTheme.tryFromJson(
          withSelectionFg.toJson(),
        );
        expect(reparsed, isNotNull);
        expect(
          reparsed!.selectionForeground,
          equals(const Color(0xFF, 0xFF, 0xFF)),
        );

        // Reject malformed inputs strictly.
        expect(TerminalColorTheme.tryFromJson(null), isNull);
        expect(TerminalColorTheme.tryFromJson('not a map'), isNull);
        final badAnsi = Map<String, Object?>.of(
          TerminalColorTheme.termuiDark.toJson(),
        )..['ansi'] = const <String>['#000000'];
        expect(TerminalColorTheme.tryFromJson(badAnsi), isNull);
        final badBrightness = Map<String, Object?>.of(
          TerminalColorTheme.termuiDark.toJson(),
        )..['brightness'] = 'twilight';
        expect(TerminalColorTheme.tryFromJson(badBrightness), isNull);
        final badSelectionFg = Map<String, Object?>.of(
          TerminalColorTheme.termuiDark.toJson(),
        )..['selectionForeground'] = 'not-a-hex';
        expect(TerminalColorTheme.tryFromJson(badSelectionFg), isNull);
      },
    );

    test(
      'property: TerminalColorTheme JSON round-trip and srgbToOklab bounds (fixed seed)',
      () {
        const seed = 0x7E430001;
        final rng = math.Random(seed);
        Color randomColor() =>
            Color(rng.nextInt(256), rng.nextInt(256), rng.nextInt(256));

        for (var trial = 0; trial < 50; trial++) {
          final bg = randomColor();
          final lab = TerminalContrast.srgbToOklab(bg);
          final reason = 'Failed at seed=$seed trial=$trial';
          expect(lab.l.isFinite, isTrue, reason: reason);
          expect(lab.a.isFinite, isTrue, reason: reason);
          expect(lab.b.isFinite, isTrue, reason: reason);
          expect(lab.l, inInclusiveRange(-1e-6, 1.0 + 1e-6), reason: reason);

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
          final parsed = TerminalColorTheme.tryFromJson(theme.toJson());
          expect(parsed, isNotNull, reason: reason);
          expect(parsed!.id, equals(theme.id), reason: reason);
          expect(parsed.name, equals(theme.name), reason: reason);
          expect(parsed.brightness, equals(theme.brightness), reason: reason);
          expect(parsed.foreground, equals(theme.foreground), reason: reason);
          expect(parsed.background, equals(theme.background), reason: reason);
          expect(parsed.cursorColor, equals(theme.cursorColor), reason: reason);
          expect(
            parsed.cursorTextColor,
            equals(theme.cursorTextColor),
            reason: reason,
          );
          expect(
            parsed.selectionBackground,
            equals(theme.selectionBackground),
            reason: reason,
          );
          expect(
            parsed.selectionForeground,
            equals(theme.selectionForeground),
            reason: reason,
          );
          expect(parsed.ansi, equals(theme.ansi), reason: reason);
        }
      },
    );

    test('TerminalColorTheme.copyWith preserves and updates fields safely', () {
      final original = TerminalColorTheme.gruvboxDark;
      final identicalCopy = original.copyWith();
      expect(identicalCopy, equals(original));

      final customAnsi = [
        for (var i = 0; i < 16; i++) Color(i * 10, i * 11, i * 12),
      ];
      final updated = original.copyWith(
        id: 'custom_id',
        name: 'Custom Name',
        brightness: .light,
        foreground: const Color(1, 2, 3),
        background: const Color(4, 5, 6),
        cursorColor: const Color(7, 8, 9),
        cursorTextColor: const Color(10, 11, 12),
        selectionBackground: const Color(13, 14, 15),
        selectionForeground: const Color(16, 17, 18),
        ansi: customAnsi,
      );
      expect(updated.id, equals('custom_id'));
      expect(updated.name, equals('Custom Name'));
      expect(updated.brightness, equals(TerminalBrightness.light));
      expect(updated.foreground, equals(const Color(1, 2, 3)));
      expect(updated.background, equals(const Color(4, 5, 6)));
      expect(updated.cursorColor, equals(const Color(7, 8, 9)));
      expect(updated.cursorTextColor, equals(const Color(10, 11, 12)));
      expect(updated.selectionBackground, equals(const Color(13, 14, 15)));
      expect(updated.selectionForeground, equals(const Color(16, 17, 18)));
      expect(updated.ansi, equals(customAnsi));
      expect(() => updated.ansi[0] = Colors.black, throwsUnsupportedError);

      final cleared = updated.copyWith(clearSelectionForeground: true);
      expect(cleared.selectionForeground, isNull);

      expect(
        () => original.copyWith(ansi: const [Colors.black]),
        throwsRangeError,
      );
    });

    test(
      'TerminalContrast.srgbToLinear and linearToSrgbByte round-trip 0..255',
      () {
        for (var v = 0; v < 256; v++) {
          final linear = TerminalContrast.srgbToLinear(v / 255.0);
          expect(
            TerminalContrast.relativeLuminance(Color(v, v, v)),
            closeTo(linear, 1e-12),
          );
          expect(TerminalContrast.linearToSrgbByte(linear), equals(v));
        }
        expect(TerminalContrast.srgbToLinear(-0.5), equals(0.0));
        expect(TerminalContrast.srgbToLinear(1.5), equals(1.0));
        expect(TerminalContrast.linearToSrgbByte(-0.5), equals(0));
        expect(TerminalContrast.linearToSrgbByte(1.5), equals(255));
      },
    );
  });
}
