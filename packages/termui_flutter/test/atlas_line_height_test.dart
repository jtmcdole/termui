import 'dart:io';
import 'dart:ui' as ui;

import 'package:characters/characters.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:termui/ui/buffer.dart';
import 'package:termui/ui/style.dart';
import 'package:termui/ui/terminal_palette.dart';
// ignore: implementation_imports
import 'package:termui_flutter/src/rendering/atlas.dart';
// ignore: implementation_imports
import 'package:termui_flutter/src/rendering/painter.dart';
import 'package:termui_flutter/termui_flutter.dart';

const String _primaryFont = 'Cascadia Mono';
const List<String> _fallbackFonts = <String>['MesloLGS NF'];

Future<File> _resolveFontFile(String fileName) async {
  const candidates = <String>[
    'example/fonts',
    'packages/termui_flutter/example/fonts',
  ];
  for (final dir in candidates) {
    final file = File('$dir/$fileName');
    if (await file.exists()) return file;
  }
  throw StateError('Unable to locate bundled test font: $fileName');
}

Future<void> _loadBundledFont(String family, String fileName) async {
  final bytes = await (await _resolveFontFile(fileName)).readAsBytes();
  final loader = FontLoader(family)
    ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  await loader.load();
}

void _writeRun(
  Buffer buf,
  int x,
  int y,
  String text, {
  int fg = 0xFFE6E6EE,
  int bg = 0xFF18181E,
  int modifiers = 0,
}) {
  var col = x;
  for (final ch in text.characters) {
    if (col >= buf.width) break;
    buf.setCell(col, y, ch, fg, bg, modifiers);
    col++;
  }
}

Buffer _buildShowcaseBuffer(double lineHeight) {
  const bg = 0xFF18181E;
  const fg = 0xFFE6E6EE;
  const purple = 0xFF9F7AEA;
  const white = 0xFFF2F2F7;
  const dark = 0xFF18181E;
  const accent = 0xFF7DD3FC;

  final buf = Buffer(44, 6);
  for (var y = 0; y < buf.height; y++) {
    for (var x = 0; x < buf.width; x++) {
      buf.setCell(x, y, ' ', fg, bg, 0);
    }
  }

  // Row 0: label + Powerline pills + triangles
  _writeRun(
    buf,
    1,
    0,
    '${lineHeight.toStringAsFixed(2)}x ',
    fg: accent,
    bg: bg,
    modifiers: Modifier.bold,
  );
  _writeRun(buf, 8, 0, '', fg: white, bg: bg);
  _writeRun(buf, 9, 0, ' term ', fg: dark, bg: white);
  _writeRun(buf, 15, 0, '', fg: white, bg: purple);
  _writeRun(buf, 16, 0, ' main ', fg: white, bg: purple);
  _writeRun(buf, 22, 0, '', fg: purple, bg: bg);
  _writeRun(buf, 24, 0, '', fg: accent, bg: bg);
  _writeRun(buf, 26, 0, '', fg: purple, bg: bg);
  _writeRun(buf, 27, 0, ' ok ', fg: white, bg: purple);
  _writeRun(buf, 31, 0, '', fg: purple, bg: bg);

  // Row 1-3: rounded, heavy, double boxes + blocks
  _writeRun(buf, 1, 1, '╭────────╮ ┏━━━━━━━━┓ ╔════════╗', fg: fg, bg: bg);
  _writeRun(buf, 1, 2, '│ Round  │ ┃ Heavy  ┃ ║ Double ║', fg: fg, bg: bg);
  _writeRun(buf, 1, 3, '╰────────╯ ┗━━━━━━━━┛ ╚════════╝', fg: fg, bg: bg);
  _writeRun(buf, 34, 2, '▁▂▃▄▅▆▇█', fg: accent, bg: bg);
  _writeRun(buf, 34, 3, '░▒▓▙▚▛▜▝', fg: purple, bg: bg);

  // Row 4: decorations anchored to text block + wide CJK
  _writeRun(
    buf,
    1,
    4,
    'Single',
    fg: fg,
    bg: bg,
    modifiers: Modifier.underlineSingle,
  );
  _writeRun(
    buf,
    8,
    4,
    'Double',
    fg: fg,
    bg: bg,
    modifiers: Modifier.underlineDouble,
  );
  _writeRun(
    buf,
    15,
    4,
    'Strike',
    fg: fg,
    bg: bg,
    modifiers: Modifier.crossedOut,
  );
  _writeRun(buf, 22, 4, 'Over', fg: fg, bg: bg, modifiers: Modifier.overline);
  _writeRun(buf, 27, 4, 'AaBb gyp ÁéÑ', fg: fg, bg: bg);

  return buf;
}

Future<Uint8List> _renderLineHeightShowcasePng() async {
  const scales = <double>[1.0, 1.25, 1.5];
  const gap = 8.0;
  const pad = 10.0;

  final strips = <({ui.Image image, double height})>[];
  try {
    for (final scale in scales) {
      final atlas = await GlyphAtlasGenerator.generate(
        fontSize: 13.0,
        lineHeight: scale,
        fontFamily: _primaryFont,
        fontFamilyFallback: _fallbackFonts,
        devicePixelRatio: 1.0,
      );
      final buf = _buildShowcaseBuffer(scale);
      final logicalW = buf.width * atlas.cellWidth;
      final logicalH = buf.height * atlas.cellHeight;
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec);
      TuiAtlasPainter(
        buffer: buf,
        atlas: atlas,
        fontFamily: _primaryFont,
        fontFamilyFallback: _fallbackFonts,
        fallbackPainters: {},
        onMissingGlyphs: null,
        enableBleed: false,
        defaultBackgroundArgb: 0xFF18181E,
        defaultForegroundArgb: 0xFFE6E6EE,
        palette: TerminalColorTheme.termuiDark,
      ).paint(canvas, Size(logicalW, logicalH));
      final pic = rec.endRecording();
      final img = await pic.toImage(logicalW.ceil(), logicalH.ceil());
      pic.dispose();
      atlas.dispose();
      strips.add((image: img, height: logicalH));
    }

    final totalW = strips
        .map((s) => s.image.width.toDouble())
        .fold<double>(0, (a, b) => a > b ? a : b);
    final totalH =
        pad * 2 +
        strips.fold<double>(0, (sum, s) => sum + s.height) +
        gap * (strips.length - 1);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, totalW + pad * 2, totalH),
      Paint()..color = const ui.Color(0xFF0E0E12),
    );
    var y = pad;
    for (final strip in strips) {
      canvas.drawImage(strip.image, Offset(pad, y), Paint());
      y += strip.height + gap;
    }
    final pic = recorder.endRecording();
    final board = await pic.toImage((totalW + pad * 2).ceil(), totalH.ceil());
    pic.dispose();
    final bytes = await board.toByteData(format: ui.ImageByteFormat.png);
    board.dispose();
    return bytes!.buffer.asUint8List();
  } finally {
    for (final s in strips) {
      s.image.dispose();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GlyphAtlas lineHeight and procedural glyphs', () {
    test(
      'scales cellHeight and centers standardBaseline symmetrically',
      () async {
        final base = await GlyphAtlasGenerator.generateEmpty(
          fontSize: 13.0,
          lineHeight: 1.0,
          fontFamily: 'monospace',
          devicePixelRatio: 1.0,
        );
        final taller = await GlyphAtlasGenerator.generateEmpty(
          fontSize: 13.0,
          lineHeight: 1.5,
          fontFamily: 'monospace',
          devicePixelRatio: 1.0,
        );
        addTearDown(() {
          base.dispose();
          taller.dispose();
        });

        expect(taller.lineHeight, equals(1.5));
        expect(taller.cellWidth, equals(base.cellWidth));
        expect(taller.cellHeight, greaterThan(base.cellHeight));

        final extra = taller.cellHeight - base.cellHeight;
        final baselineDelta = taller.standardBaseline - base.standardBaseline;
        expect(baselineDelta, closeTo((extra / 2).floorToDouble(), 0.01));
      },
    );

    test('clamps invalid and out-of-range lineHeight values', () async {
      final low = await GlyphAtlasGenerator.generateEmpty(
        fontSize: 13.0,
        lineHeight: 0.5,
        fontFamily: 'monospace',
      );
      final high = await GlyphAtlasGenerator.generateEmpty(
        fontSize: 13.0,
        lineHeight: 4.0,
        fontFamily: 'monospace',
      );
      final maxExpected = await GlyphAtlasGenerator.generateEmpty(
        fontSize: 13.0,
        lineHeight: GlyphAtlas.maxLineHeight,
        fontFamily: 'monospace',
      );
      final nanAtlas = await GlyphAtlasGenerator.generateEmpty(
        fontSize: 13.0,
        lineHeight: double.nan,
        fontFamily: 'monospace',
      );
      addTearDown(() {
        low.dispose();
        high.dispose();
        maxExpected.dispose();
        nanAtlas.dispose();
      });

      expect(low.lineHeight, equals(GlyphAtlas.minLineHeight));
      expect(high.lineHeight, equals(GlyphAtlas.maxLineHeight));
      expect(nanAtlas.lineHeight, equals(GlyphAtlas.defaultLineHeight));
      expect(low.cellHeight, equals(nanAtlas.cellHeight));
      expect(high.cellHeight, equals(maxExpected.cellHeight));
    });

    test('preserves lineHeight in addStyledGlyphs', () async {
      final atlas = await GlyphAtlasGenerator.generate(
        fontSize: 13.0,
        lineHeight: 1.25,
        fontFamily: 'monospace',
      );
      final updated = await atlas.addStyledGlyphs([
        ('あ', GlyphStyleVariant.regular),
      ]);
      addTearDown(() {
        if (!identical(updated, atlas)) updated.dispose();
        atlas.dispose();
      });

      expect(updated.lineHeight, equals(1.25));
      expect(updated.cellHeight, equals(atlas.cellHeight));
      expect(updated.standardBaseline, equals(atlas.standardBaseline));
    });

    test(
      'draws rounded corners, heavy box, blocks, and Powerline procedurally',
      () {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        final paint = ui.Paint()..color = const ui.Color(0xFFFFFFFF);
        const samples = [
          '╭', // U+256D
          '╮', // U+256E
          '╯', // U+256F
          '╰', // U+2570
          '━', // U+2501
          '┃', // U+2503
          '╬', // U+256C
          '▁', // U+2581
          '▔', // U+2594
          '▙', // U+2599
          '', // U+E0B0
          '', // U+E0B1
          '', // U+E0B2
          '', // U+E0B3
          '', // U+E0B4
          '', // U+E0B5
          '', // U+E0B6
          '', // U+E0B7
        ];
        for (final ch in samples) {
          expect(isProceduralAtlasCharacter(ch), isTrue, reason: ch);
          expect(
            drawProceduralCharacter(canvas, 0, 0, 10, 24, 1, ch, paint),
            isTrue,
            reason: ch,
          );
        }
        recorder.endRecording().dispose();
      },
    );

    test(
      'GlyphAtlasController updates atlas when lineHeight changes',
      () async {
        final controller = GlyphAtlasController(
          fontSize: 13.0,
          lineHeight: 1.0,
          fontFamily: 'monospace',
        );
        addTearDown(controller.dispose);

        await controller.ensureInitialized();
        final initialHeight = controller.atlas!.cellHeight;

        await controller.updateConfig(lineHeight: 1.5);
        expect(controller.lineHeight, equals(1.5));
        expect(controller.atlas!.lineHeight, equals(1.5));
        expect(controller.atlas!.cellHeight, greaterThan(initialHeight));
      },
    );

    test(
      'matches visual golden across 1.00x, 1.25x, and 1.50x',
      skip: !Platform.isLinux
          ? 'Flutter pixel goldens run on Linux only (see apps/fterm/README.md).'
          : null,
      () async {
        await [
          _loadBundledFont(_primaryFont, 'CascadiaMonoPL.ttf'),
          _loadBundledFont('MesloLGS NF', 'MesloLGS_NF_Regular.ttf'),
        ].wait;
        final pngBytes = await _renderLineHeightShowcasePng();
        await expectLater(
          pngBytes,
          matchesGoldenFile(
            'goldens/line_height_procedural_and_decorations.png',
          ),
        );
      },
    );
  });
}
