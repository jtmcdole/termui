@TestOn('browser')
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:termui_flutter/src/rendering/shader_backend_web.dart';

Future<ui.Image> _createRgbaImage(int rgba) async {
  final pixels = Uint8List.fromList(<int>[
    for (var i = 0; i < 4; i++) ...<int>[
      (rgba >> 24) & 0xFF,
      (rgba >> 16) & 0xFF,
      (rgba >> 8) & 0xFF,
      rgba & 0xFF,
    ],
  ]);
  final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: 2,
    height: 2,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await descriptor.instantiateCodec();
  final frame = await codec.getNextFrame();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  return frame.image;
}

void main() {
  testWidgets(
    'WebGl2ShaderBackend.prepareDirectResources preserves cached active-frame Kitty images at the LRU head during mixed hit/miss frames',
    (tester) async {
      await tester.runAsync(() async {
        final backend = WebGl2ShaderBackend.tryCreate();
        if (backend == null) {
          // Headless browser environment without WebGL2 support.
          return;
        }
        addTearDown(backend.dispose);

        backend.updateKittyTextureCacheLimits(
          maxImages: 2,
          maxBytes: 1024 * 1024,
        );

        final atlas = await _createRgbaImage(0xFFFFFFFF);
        final imgA = await _createRgbaImage(0xFF0000FF);
        final imgB = await _createRgbaImage(0x00FF00FF);
        final imgC = await _createRgbaImage(0x0000FFFF);
        addTearDown(() {
          atlas.dispose();
          imgA.dispose();
          imgB.dispose();
          imgC.dispose();
        });

        // Prime [imgA, imgB] so _kittyTextures holds [imgA, imgB] oldest-first.
        expect(
          await backend.prepareDirectResources(
            atlasImage: atlas,
            kittyImages: <ui.Image>[imgA, imgB],
          ),
          isTrue,
        );

        // Next frame displays [imgA, imgC]: imgA must be touched to MRU before
        // uploading imgC so inactive imgB is evicted instead of active imgA.
        expect(
          await backend.prepareDirectResources(
            atlasImage: atlas,
            kittyImages: <ui.Image>[imgA, imgC],
          ),
          isTrue,
        );
      });
    },
  );
}
