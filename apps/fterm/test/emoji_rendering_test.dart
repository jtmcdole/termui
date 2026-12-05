import 'dart:convert';
import 'dart:io' show File, Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fterm_app.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:termui/termui.dart' as tui;
// ignore: implementation_imports
import 'package:termui_flutter/src/rendering/painter.dart';
import 'package:termui_flutter/termui_flutter.dart';

import 'support/app_three_way_harness.dart';

const List<String> _fruitDropEmojis = <String>['🍉', '🍎', '🍇', '💥'];

TargetPlatform get _hostTargetPlatform {
  if (Platform.isWindows) return TargetPlatform.windows;
  if (Platform.isMacOS) return TargetPlatform.macOS;
  return TargetPlatform.linux;
}

/// Registers the host OS color emoji font file via [FontLoader] on Windows and
/// macOS.
///
/// Headless `flutter_tester` intentionally disables OS system font discovery
/// (`TestFontCollection` only knows fonts registered via `FontLoader` plus its
/// monochrome `Ahem` fallback). Because [loadCastFonts] skips the bundled
/// `NotoColorEmoji-COLRv1.ttf` on Windows and macOS, tests must explicitly
/// register the host OS emoji font file so `flutter_tester` can resolve and
/// rasterize `Segoe UI Emoji` / `Apple Color Emoji` instead of falling back to
/// monochrome `Ahem` squares.
Future<void> _loadHostNativeEmojiFontForFlutterTester() async {
  final String family;
  final String fontPath;
  if (Platform.isWindows) {
    final windirEnv = Platform.environment['WINDIR'];
    final windir = (windirEnv != null && windirEnv.isNotEmpty)
        ? windirEnv
        : r'C:\Windows';
    family = 'Segoe UI Emoji';
    fontPath = p.join(windir, 'Fonts', 'seguiemj.ttf');
  } else if (Platform.isMacOS) {
    family = 'Apple Color Emoji';
    fontPath = '/System/Library/Fonts/Apple Color Emoji.ttc';
  } else {
    return;
  }

  final file = File(fontPath);
  expect(
    file.existsSync(),
    isTrue,
    reason: 'Expected host OS color emoji font for $family at $fontPath',
  );
  final bytes = await file.readAsBytes();
  final loader = FontLoader(family)
    ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  await loader.load();
}

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> _values = <String, String>{};

  @override
  String? getItem(String key) => _values[key];

  @override
  void setItem(String key, String value) {
    _values[key] = value;
  }
}

({int nonZeroAlpha, int colored}) _countRgbaPixels(
  Uint8List rgba, {
  required int imageWidth,
  int x = 0,
  int y = 0,
  int? width,
  int? height,
}) {
  final endX = x + (width ?? imageWidth);
  final endY = y + (height ?? (rgba.length ~/ (imageWidth * 4)));
  var nonZeroAlpha = 0;
  var colored = 0;
  for (var py = y; py < endY; py++) {
    for (var px = x; px < endX; px++) {
      final offset = (py * imageWidth + px) * 4;
      final r = rgba[offset];
      final g = rgba[offset + 1];
      final b = rgba[offset + 2];
      final a = rgba[offset + 3];
      if (a == 0) continue;
      nonZeroAlpha++;
      if (r != g || g != b) {
        colored++;
      }
    }
  }
  return (nonZeroAlpha: nonZeroAlpha, colored: colored);
}

Future<({int nonZeroAlpha, int colored})> _paintEmojiViaTextPainter(
  String emoji, {
  required List<String> fontFamilyFallback,
}) async {
  const canvasSize = 64;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final painter = TextPainter(
    text: TextSpan(
      text: emoji,
      style: TextStyle(
        fontSize: 32.0,
        fontFamily: castPrimaryFontFamily,
        fontFamilyFallback: fontFamilyFallback,
        color: const Color(0xFFFFFFFF),
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  try {
    painter.paint(canvas, const Offset(8.0, 8.0));
  } finally {
    painter.dispose();
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(canvasSize, canvasSize);
  picture.dispose();
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(byteData, isNotNull);
    return _countRgbaPixels(
      byteData!.buffer.asUint8List(),
      imageWidth: canvasSize,
    );
  } finally {
    image.dispose();
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Under `flutter test`, `defaultTargetPlatform` defaults to `android`
    // regardless of the host OS. Override it to the actual host platform before
    // the memoized `loadCastFonts()` call so Windows and macOS runners exercise
    // the native OS emoji path without loading `NotoColorEmoji-COLRv1.ttf`.
    debugDefaultTargetPlatformOverride = _hostTargetPlatform;
    try {
      await loadCastFonts();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    await _loadHostNativeEmojiFontForFlutterTester();
  });

  group('Platform-aware emoji fallback and FontManifest invariants', () {
    test('castFallbackFontFamilies responds to debugDefaultTargetPlatformOverride across platforms', () {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(
        castFallbackFontFamilies,
        equals(<String>[
          'MesloLGS NF',
          'Symbols Nerd Font Mono',
          'Segoe UI Emoji',
        ]),
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(
        castFallbackFontFamilies,
        equals(<String>[
          'MesloLGS NF',
          'Symbols Nerd Font Mono',
          'Apple Color Emoji',
        ]),
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(
        castFallbackFontFamilies,
        equals(<String>[
          'MesloLGS NF',
          'Symbols Nerd Font Mono',
          'Apple Color Emoji',
        ]),
      );

      for (final notoPlatform in const <TargetPlatform>[
        TargetPlatform.linux,
        TargetPlatform.android,
        TargetPlatform.fuchsia,
      ]) {
        debugDefaultTargetPlatformOverride = notoPlatform;
        expect(
          castFallbackFontFamilies,
          equals(<String>[
            'MesloLGS NF',
            'Symbols Nerd Font Mono',
            'Noto Color Emoji',
          ]),
          reason: 'Expected Noto Color Emoji fallback on $notoPlatform',
        );
      }
    });

    test('resolveCastFallbackFontFamilies and resolveBundledFontsToLoad honor Web vs Desktop rules', () {
      // Web always uses bundled Noto Color Emoji regardless of host OS.
      for (final platform in TargetPlatform.values) {
        expect(
          shouldLoadBundledColorEmojiFont(platform: platform, isWeb: true),
          isTrue,
        );
        expect(
          resolveCastFallbackFontFamilies(platform: platform, isWeb: true),
          equals(<String>[
            'MesloLGS NF',
            'Symbols Nerd Font Mono',
            'Noto Color Emoji',
          ]),
        );
        expect(
          resolveBundledFontsToLoad(
            platform: platform,
            isWeb: true,
          ).map((f) => f.family),
          contains('Noto Color Emoji'),
        );
      }

      // Native Windows excludes Noto Color Emoji from both fallback and loader.
      expect(
        shouldLoadBundledColorEmojiFont(
          platform: TargetPlatform.windows,
          isWeb: false,
        ),
        isFalse,
      );
      expect(
        resolveCastFallbackFontFamilies(
          platform: TargetPlatform.windows,
          isWeb: false,
        ),
        equals(<String>[
          'MesloLGS NF',
          'Symbols Nerd Font Mono',
          'Segoe UI Emoji',
        ]),
      );
      expect(
        resolveBundledFontsToLoad(
          platform: TargetPlatform.windows,
          isWeb: false,
        ).map((f) => f.family),
        equals(<String>[
          'Cascadia Mono',
          'MesloLGS NF',
          'Symbols Nerd Font Mono',
        ]),
      );

      // Native macOS & iOS exclude Noto Color Emoji from both fallback and loader.
      for (final applePlatform in const <TargetPlatform>[
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      ]) {
        expect(
          shouldLoadBundledColorEmojiFont(
            platform: applePlatform,
            isWeb: false,
          ),
          isFalse,
        );
        expect(
          resolveCastFallbackFontFamilies(
            platform: applePlatform,
            isWeb: false,
          ),
          equals(<String>[
            'MesloLGS NF',
            'Symbols Nerd Font Mono',
            'Apple Color Emoji',
          ]),
        );
        expect(
          resolveBundledFontsToLoad(
            platform: applePlatform,
            isWeb: false,
          ).map((f) => f.family),
          isNot(contains('Noto Color Emoji')),
        );
      }

      // Native Linux, Android, and Fuchsia load NotoColorEmoji-COLRv1.ttf and
      // include Noto Color Emoji.
      for (final notoPlatform in const <TargetPlatform>[
        TargetPlatform.linux,
        TargetPlatform.android,
        TargetPlatform.fuchsia,
      ]) {
        expect(
          shouldLoadBundledColorEmojiFont(platform: notoPlatform, isWeb: false),
          isTrue,
        );
        expect(
          resolveBundledFontsToLoad(platform: notoPlatform, isWeb: false),
          contains((
            family: 'Noto Color Emoji',
            assetPath: 'fonts/NotoColorEmoji-COLRv1.ttf',
          )),
        );
      }
    });

    test('NotoColorEmoji-COLRv1.ttf is bundled as an asset and omitted from FontManifest.json', () async {
      final fontAsset = await rootBundle.load(
        'fonts/NotoColorEmoji-COLRv1.ttf',
      );
      expect(fontAsset.lengthInBytes, greaterThan(0));

      final manifestJson = await rootBundle.loadString('FontManifest.json');
      final decoded = jsonDecode(manifestJson) as List<Object?>;
      final families = <String>[
        for (final entry in decoded)
          if (entry case {'family': final String family}) family,
      ];
      expect(families, contains('Cascadia Mono'));
      expect(families, contains('MesloLGS NF'));
      expect(families, contains('Symbols Nerd Font Mono'));
      expect(families, isNot(contains('Noto Color Emoji')));
    });

    test('resolveRuntimeOnlyBundledFontsToLoad skips FontManifest fonts and loads Noto Color Emoji only where needed', () async {
      for (final nativeEmojiPlatform in const <TargetPlatform>[
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      ]) {
        expect(
          resolveRuntimeOnlyBundledFontsToLoad(
            platform: nativeEmojiPlatform,
            isWeb: false,
          ),
          isEmpty,
        );
      }

      for (final notoPlatform in const <TargetPlatform>[
        TargetPlatform.linux,
        TargetPlatform.android,
        TargetPlatform.fuchsia,
      ]) {
        expect(
          resolveRuntimeOnlyBundledFontsToLoad(
            platform: notoPlatform,
            isWeb: false,
          ),
          equals(const [
            (
              family: 'Noto Color Emoji',
              assetPath: 'fonts/NotoColorEmoji-COLRv1.ttf',
            ),
          ]),
        );
      }
      for (final platform in TargetPlatform.values) {
        expect(
          resolveRuntimeOnlyBundledFontsToLoad(platform: platform, isWeb: true),
          equals(const [
            (
              family: 'Noto Color Emoji',
              assetPath: 'fonts/NotoColorEmoji-COLRv1.ttf',
            ),
          ]),
        );
      }

      await loadRuntimeOnlyCastFonts();
      await loadRuntimeOnlyCastFonts(
        platform: TargetPlatform.windows,
        isWeb: false,
      );
    });

    testWidgets(
      'FtermApp wires platform-aware fontFamilyFallback into MaterialApp themes and TerminalSurface',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        for (final (:platform, :isWeb, :expectedEmoji) in const [
          (
            platform: TargetPlatform.windows,
            isWeb: false,
            expectedEmoji: 'Segoe UI Emoji',
          ),
          (
            platform: TargetPlatform.macOS,
            isWeb: false,
            expectedEmoji: 'Apple Color Emoji',
          ),
          (
            platform: TargetPlatform.windows,
            isWeb: true,
            expectedEmoji: 'Noto Color Emoji',
          ),
        ]) {
          final harness = AppThreeWayWsHarness();
          await tester.runAsync(
            () => harness.startCaster(id: 's1', title: 'emoji-shell'),
          );
          try {
            await tester.pumpWidget(
              FtermApp(
                config: CastLaunchConfig(token: harness.token),
                channelFactory: harness.openClientChannel,
                settingsStorage: _MemorySettingsStorage(),
                platformOverride: platform,
                isWebOverride: isWeb,
                resizeDebounce: Duration.zero,
              ),
            );
            await settleCastApp(tester);

            final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
            final expectedFallback = <String>[
              'MesloLGS NF',
              'Symbols Nerd Font Mono',
              expectedEmoji,
            ];
            expect(
              app.theme?.textTheme.bodyMedium?.fontFamilyFallback,
              equals(expectedFallback),
            );
            expect(
              app.darkTheme?.textTheme.bodyMedium?.fontFamilyFallback,
              equals(expectedFallback),
            );

            final surface = tester.widget<TerminalSurface>(
              find.byType(TerminalSurface).first,
            );
            expect(surface.fontFamilyFallback, equals(expectedFallback));
            expect(
              surface.atlasController?.fontFamilyFallback,
              equals(expectedFallback),
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
            await tester.runAsync(harness.dispose);
          }
        }
      },
    );
  });

  group('Cross-platform color emoji RGBA pixel assertions (#546)', () {
    test(
      'TextPainter renders non-empty colored pixels for Fruit Drop Game emojis',
      () async {
        final hostPlatform = _hostTargetPlatform;
        final fallbackFamilies = resolveCastFallbackFontFamilies(
          platform: hostPlatform,
          isWeb: false,
        );
        final emojiFamily = fallbackFamilies.last;

        for (final emoji in _fruitDropEmojis) {
          final stats = await _paintEmojiViaTextPainter(
            emoji,
            fontFamilyFallback: fallbackFamilies,
          );
          expect(
            stats.nonZeroAlpha,
            greaterThan(0),
            reason:
                'Expected non-zero alpha pixels for $emoji via TextPainter '
                '(host=$hostPlatform, emojiFamily=$emojiFamily)',
          );
          expect(
            stats.colored,
            greaterThan(0),
            reason:
                'Expected colored RGBA pixels for $emoji via TextPainter '
                '(host=$hostPlatform, emojiFamily=$emojiFamily)',
          );
        }
      },
    );

    test('GlyphAtlasGenerator.generate + addGlyphs + TuiAtlasPainter renders colored pixels for Fruit Drop Game emojis', () async {
      const fontSize = 16.0;
      final hostPlatform = _hostTargetPlatform;
      final fallbackFamilies = resolveCastFallbackFontFamilies(
        platform: hostPlatform,
        isWeb: false,
      );
      final emojiFamily = fallbackFamilies.last;

      final baseAtlas = await GlyphAtlasGenerator.generate(
        fontSize: fontSize,
        fontFamily: castPrimaryFontFamily,
        fontFamilyFallback: fallbackFamilies,
      );
      final atlas = await baseAtlas.addGlyphs(_fruitDropEmojis);
      if (!identical(atlas.image, baseAtlas.image)) {
        baseAtlas.dispose();
      }
      addTearDown(atlas.dispose);

      final atlasBytes = (await atlas.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!.buffer.asUint8List();

      for (final emoji in _fruitDropEmojis) {
        final rect = atlas.charRects[emoji];
        expect(
          rect,
          isNotNull,
          reason:
              'Expected $emoji to be present in GlyphAtlas.charRects '
              '(host=$hostPlatform, emojiFamily=$emojiFamily)',
        );
        final rectStats = _countRgbaPixels(
          atlasBytes,
          imageWidth: atlas.image.width,
          x: rect!.left.floor().clamp(0, atlas.image.width - 1),
          y: rect.top.floor().clamp(0, atlas.image.height - 1),
          width: rect.width.ceil().clamp(1, atlas.image.width),
          height: rect.height.ceil().clamp(1, atlas.image.height),
        );
        expect(
          rectStats.nonZeroAlpha,
          greaterThan(0),
          reason:
              'Expected non-zero alpha in GlyphAtlas cell for $emoji '
              '(host=$hostPlatform, emojiFamily=$emojiFamily)',
        );
        expect(
          rectStats.colored,
          greaterThan(0),
          reason:
              'Expected colored pixels in GlyphAtlas cell for $emoji '
              '(host=$hostPlatform, emojiFamily=$emojiFamily)',
        );
      }

      const cols = 12;
      const rows = 2;
      final buffer = tui.Buffer.blank(cols, rows)
        ..writeString(
          0,
          0,
          _fruitDropEmojis.join(),
          const tui.Style(
            foreground: tui.Color(255, 255, 255),
            background: tui.Color(0, 0, 0),
          ),
        );

      final widthPx = (cols * atlas.cellWidth).ceil();
      final heightPx = (rows * atlas.cellHeight).ceil();
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final fallbackPainters =
          <(String, bool, bool, bool, Color), TextPainter>{};
      final painter = TuiAtlasPainter(
        buffer: buffer,
        atlas: atlas,
        fontFamily: castPrimaryFontFamily,
        fontFamilyFallback: fallbackFamilies,
        fallbackPainters: fallbackPainters,
        onMissingGlyphs: (_) {},
      );
      painter.paint(canvas, Size(widthPx.toDouble(), heightPx.toDouble()));
      for (final tp in fallbackPainters.values) {
        tp.dispose();
      }

      final picture = recorder.endRecording();
      final rendered = await picture.toImage(widthPx, heightPx);
      picture.dispose();
      try {
        final rgba = (await rendered.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        final cellW = atlas.cellWidth;
        final cellH = atlas.cellHeight.ceil().clamp(1, heightPx);

        for (var i = 0; i < _fruitDropEmojis.length; i++) {
          final emoji = _fruitDropEmojis[i];
          final startX = (i * 2 * cellW).floor().clamp(0, widthPx - 1);
          final slotW = (2 * cellW).ceil().clamp(1, widthPx - startX);
          final slotStats = _countRgbaPixels(
            rgba,
            imageWidth: widthPx,
            x: startX,
            y: 0,
            width: slotW,
            height: cellH,
          );
          expect(
            slotStats.nonZeroAlpha,
            greaterThan(0),
            reason:
                'Expected non-zero alpha for $emoji via TuiAtlasPainter '
                '(host=$hostPlatform, emojiFamily=$emojiFamily)',
          );
          expect(
            slotStats.colored,
            greaterThan(0),
            reason:
                'Expected colored pixels for $emoji via TuiAtlasPainter '
                '(host=$hostPlatform, emojiFamily=$emojiFamily)',
          );
        }
      } finally {
        rendered.dispose();
      }
    });
  });
}
