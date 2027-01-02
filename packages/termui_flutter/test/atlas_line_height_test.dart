import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:termui_flutter/src/rendering/atlas.dart';
import 'package:termui_flutter/termui_flutter.dart';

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
  });
}
