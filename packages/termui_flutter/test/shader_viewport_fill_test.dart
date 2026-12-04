import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:termui/terminal/terminal.dart' as term;
import 'package:termui/ui/buffer.dart';
import 'package:termui/ui/color.dart' as tui;
import 'package:termui/ui/shader_region.dart';
import 'package:termui/ui/style.dart';
import 'package:termui/ui/terminal_palette.dart';
import 'package:termui/ui/widgets/core/geometry.dart' as tui_geo;
import 'package:termui/ui/widgets/display/kitty_image.dart';
// ignore: implementation_imports
import 'package:termui_flutter/src/rendering/gpu_atlas_batch.dart';
// ignore: implementation_imports
import 'package:termui_flutter/src/rendering/painter.dart';
// ignore: implementation_imports
import 'package:termui_flutter/src/rendering/staging_cache.dart';
import 'package:termui_flutter/termui_flutter.dart';

const String _simpleBgGlsl = '''
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = vec4(1.0, 0.0, 0.0, 1.0);
}
''';

const String _mouseBgGlsl = '''
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = vec4(iMouse.xy / max(iResolution.xy, vec2(1.0)), 0.0, 1.0);
}
''';

const String _simpleFgGlsl = '''
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / max(iResolution.xy, vec2(1.0));
  fragColor = texture(iChannel0, uv);
}
''';

Future<ui.Image> _createSolidImage({
  required int width,
  required int height,
  required Color color,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0.0, 0.0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

final class _RgbaSnapshot {
  final int width;
  final int height;
  final Uint8List bytes;

  const _RgbaSnapshot(this.width, this.height, this.bytes);

  static Future<_RgbaSnapshot> fromImage(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return _RgbaSnapshot(image.width, image.height, data!.buffer.asUint8List());
  }

  ({int r, int g, int b, int a}) pixelAt(int x, int y) {
    final offset = (y * width + x) * 4;
    return (
      r: bytes[offset],
      g: bytes[offset + 1],
      b: bytes[offset + 2],
      a: bytes[offset + 3],
    );
  }

  bool hasAnyAlphaInRect(int x0, int y0, int x1, int y1) {
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        if (bytes[(y * width + x) * 4 + 3] > 0) return true;
      }
    }
    return false;
  }

  bool hasPixelMatching(
    int x0,
    int y0,
    int x1,
    int y1,
    bool Function(({int r, int g, int b, int a}) px) test,
  ) {
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        if (test(pixelAt(x, y))) return true;
      }
    }
    return false;
  }
}

final class _RecordingHandle implements CompiledShaderHandle {
  @override
  final String id;

  @override
  final bool usesPrevFrame;

  _RecordingHandle(this.id, {this.usesPrevFrame = false});

  @override
  void dispose() {}
}

final class _RecordingCanvasBackend implements TerminalShaderBackend {
  final Color backgroundOutputColor;
  final ui.Image? syncBgImage;
  final Completer<void>? foregroundRendered;
  final List<Size> backgroundPhysicalSizes = <Size>[];
  final List<Size> foregroundPhysicalSizes = <Size>[];
  final List<Size> backgroundResolutions = <Size>[];
  final List<Size> foregroundResolutions = <Size>[];
  final List<Float32List> backgroundCurrentCursors = <Float32List>[];

  _RecordingCanvasBackend({
    required this.backgroundOutputColor,
    this.syncBgImage,
    this.foregroundRendered,
  });

  @override
  ShaderBackendKind get kind => ShaderBackendKind.flutterGpu;

  @override
  bool get supportsCustomGlsl => true;

  @override
  bool get supportsSyncBackground => syncBgImage != null;

  @override
  Future<CompiledShaderHandle> compile(
    String id,
    String shadertoyGlsl, {
    bool usesPrevFrame = false,
  }) async => _RecordingHandle(id, usesPrevFrame: usesPrevFrame);

  @override
  Future<void> reload(
    CompiledShaderHandle handle,
    String shadertoyGlsl,
  ) async {}

  @override
  ui.Image? renderBackgroundSync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) {
    backgroundPhysicalSizes.add(physicalSize);
    if (passes.isNotEmpty) {
      final u = passes.first.uniforms;
      backgroundResolutions.add(Size(u.width, u.height));
      backgroundCurrentCursors.add(Float32List.fromList(u.currentCursorXywh));
    }
    return syncBgImage?.clone();
  }

  @override
  Future<ui.Image?> renderPassesAsync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? inputImage,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) async {
    if (inputImage != null) {
      foregroundPhysicalSizes.add(physicalSize);
      if (passes.isNotEmpty) {
        final u = passes.first.uniforms;
        foregroundResolutions.add(Size(u.width, u.height));
      }
      final out = inputImage.clone();
      final completer = foregroundRendered;
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
      return out;
    }
    backgroundPhysicalSizes.add(physicalSize);
    if (passes.isNotEmpty) {
      final u = passes.first.uniforms;
      backgroundResolutions.add(Size(u.width, u.height));
      backgroundCurrentCursors.add(Float32List.fromList(u.currentCursorXywh));
    }
    return _createSolidImage(
      width: physicalSize.width.round().clamp(1, 4096),
      height: physicalSize.height.round().clamp(1, 4096),
      color: backgroundOutputColor,
    );
  }

  @override
  void dispose() {}
}

final class _RecordingDirectBackend extends _RecordingCanvasBackend
    implements DirectTerminalShaderBackend {
  final ui.Image Function() outputFactory;
  int directRenderCount = 0;
  Size? lastDirectPhysicalSize;
  Size? lastDirectBgResolution;
  Size? lastDirectFgResolution;
  Float32List? lastDirectBgCursor;
  Float32List? lastDirectBgMouse;
  GpuAtlasQuadBatch? lastDirectBatch;

  _RecordingDirectBackend({required this.outputFactory})
    : super(backgroundOutputColor: const Color(0xFFFF0000));

  @override
  bool get supportsDirectTerminalRender => true;

  @override
  Future<bool> prepareDirectResources({
    required ui.Image atlasImage,
    ui.Image? wallpaperImage,
    Iterable<ui.Image> kittyImages = const <ui.Image>[],
  }) async => true;

  @override
  ui.Image? renderTerminalFrameSync({
    required List<ShaderPassInvocation> backgroundPasses,
    required List<ShaderPassInvocation> foregroundPasses,
    required ui.Size physicalSize,
    required ui.Image atlasImage,
    required GpuAtlasQuadBatch batch,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) {
    directRenderCount++;
    lastDirectPhysicalSize = physicalSize;
    if (backgroundPasses.isNotEmpty) {
      final u = backgroundPasses.first.uniforms;
      lastDirectBgResolution = Size(u.width, u.height);
      lastDirectBgCursor = Float32List.fromList(u.currentCursorXywh);
      lastDirectBgMouse = Float32List.fromList(u.mouseXyzw);
    }
    if (foregroundPasses.isNotEmpty) {
      final u = foregroundPasses.first.uniforms;
      lastDirectFgResolution = Size(u.width, u.height);
    }
    lastDirectBatch = batch;
    return outputFactory();
  }
}

final class _TestFixture {
  final GlyphAtlasController atlasController;
  final GlyphAtlas atlas;

  const _TestFixture(this.atlasController, this.atlas);

  Size subCellViewport(int cols, int rows, {double fraction = 0.6}) {
    final extraW = (atlas.cellWidth * fraction).clamp(
      4.0,
      atlas.cellWidth - 1.0,
    );
    final extraH = (atlas.cellHeight * fraction).clamp(
      4.0,
      atlas.cellHeight - 1.0,
    );
    return Size(
      (cols * atlas.cellWidth + extraW).floorToDouble(),
      (rows * atlas.cellHeight + extraH).floorToDouble(),
    );
  }
}

Future<_TestFixture> _initFixture(
  WidgetTester tester, {
  double dpr = 1.0,
}) async {
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.resetDevicePixelRatio);
  final atlasController = GlyphAtlasController(
    fontSize: 14.0,
    fontFamily: 'Roboto Mono',
    devicePixelRatio: dpr,
  );
  addTearDown(atlasController.dispose);
  await tester.runAsync(atlasController.ensureInitialized);
  return _TestFixture(atlasController, atlasController.atlas!);
}

Widget _boundedSurfaceHost({
  required Size viewport,
  required Widget child,
  GlobalKey? boundaryKey,
  Color? parentColor,
}) {
  Widget body = SizedBox(
    width: viewport.width,
    height: viewport.height,
    child: child,
  );
  if (parentColor != null) {
    body = ColoredBox(color: parentColor, child: body);
  }
  if (boundaryKey != null) {
    body = RepaintBoundary(key: boundaryKey, child: body);
  }
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Align(alignment: Alignment.topLeft, child: body),
  );
}

Future<_RgbaSnapshot> _captureBoundary(
  WidgetTester tester,
  GlobalKey key,
) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1.0));
  addTearDown(() => image?.dispose());
  return (await tester.runAsync(() => _RgbaSnapshot.fromImage(image!)))!;
}

Future<_RgbaSnapshot> _paintToSnapshot(
  WidgetTester tester,
  Size size,
  void Function(Canvas canvas) paint,
) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final picture = recorder.endRecording();
  final image = await tester.runAsync(
    () => picture.toImage(size.width.round(), size.height.round()),
  );
  picture.dispose();
  addTearDown(() => image?.dispose());
  return (await tester.runAsync(() => _RgbaSnapshot.fromImage(image!)))!;
}

void main() {
  group('Issue #599: Shaders fill the full terminal viewport', () {
    testWidgets(
      'Canvas path fills bottom and right sub-cell gaps with bg/fg shaders and seamless tint',
      (tester) async {
        final fx = await _initFixture(tester);
        const cols = 6;
        const rows = 3;
        final viewport = fx.subCellViewport(cols, rows);

        final redBg = await tester.runAsync(
          () => _createSolidImage(
            width: viewport.width.round(),
            height: viewport.height.round(),
            color: const Color(0xFFFF0000),
          ),
        );
        addTearDown(() => redBg?.dispose());

        final fgDone = Completer<void>();
        final backend = _RecordingCanvasBackend(
          backgroundOutputColor: const Color(0xFFFF0000),
          syncBgImage: redBg,
          foregroundRendered: fgDone,
        );
        final shaderController = TerminalShaderController(backend: backend);
        addTearDown(shaderController.dispose);

        final shaderConfig = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:fill',
              stage: TerminalShaderStage.background,
              inlineGlsl: _simpleBgGlsl,
            ),
          ],
          foregroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'fg:fill',
              stage: TerminalShaderStage.foreground,
              inlineGlsl: _simpleFgGlsl,
            ),
          ],
          backgroundOpacity: 0.5,
          animationMode: ShaderAnimationMode.staticOnly,
        );
        await tester.runAsync(() => shaderController.syncConfig(shaderConfig));

        final buffer = Buffer(cols, rows)..writeString(0, 0, 'Hi', Style.empty);
        final boundaryKey = GlobalKey();

        await tester.pumpWidget(
          _boundedSurfaceHost(
            viewport: viewport,
            boundaryKey: boundaryKey,
            child: TerminalSurface(
              atlasController: fx.atlasController,
              buffer: buffer,
              cursorPosition: const (col: 2, row: 1),
              activePtySize: const (cols, rows),
              outOfBoundsDimColor: const Color(0x88000000),
              backgroundColor: const Color(0xFF0000FF),
              foregroundColor: const Color(0xFFFFFFFF),
              backgroundOpacity: 0.5,
              shaderController: shaderController,
              shaderConfig: shaderConfig,
              alignment: Alignment.topLeft,
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(() => fgDone.future);
        await tester.pump();

        expect(tester.getSize(find.byType(TerminalShaderHost)), viewport);
        expect(backend.backgroundPhysicalSizes.last, viewport);
        expect(backend.foregroundPhysicalSizes.last, viewport);
        expect(backend.backgroundResolutions.last, viewport);
        expect(backend.foregroundResolutions.last, viewport);
        expect(
          backend.backgroundCurrentCursors.last[0],
          closeTo(2 * fx.atlas.cellWidth, 0.5),
        );

        final snap = await _captureBoundary(tester, boundaryKey);
        final insideCell = snap.pixelAt(
          (fx.atlas.cellWidth * 3.5).floor(),
          (fx.atlas.cellHeight * 1.5).floor(),
        );
        expect(insideCell.r, inInclusiveRange(100, 155));
        expect(insideCell.b, inInclusiveRange(100, 155));
        expect(
          snap.pixelAt(
            viewport.width.round() - 2,
            (fx.atlas.cellHeight * 1.5).floor(),
          ),
          insideCell,
        );
        expect(
          snap.pixelAt(
            (fx.atlas.cellWidth * 3.5).floor(),
            viewport.height.round() - 2,
          ),
          insideCell,
        );
        expect(
          snap.pixelAt(viewport.width.round() - 2, viewport.height.round() - 2),
          insideCell,
        );
      },
    );

    testWidgets(
      'Direct GPU path fills viewport, omits unclamped margin dimming, and preserves clamped remote relay dimming',
      (tester) async {
        final fx = await _initFixture(tester, dpr: 2.0);
        const cols = 6;
        const rows = 3;
        final viewport = fx.subCellViewport(cols, rows);
        final expectedPhys = Size(viewport.width * 2.0, viewport.height * 2.0);

        final directOut = await tester.runAsync(
          () => _createSolidImage(
            width: expectedPhys.width.round(),
            height: expectedPhys.height.round(),
            color: const Color(0xFF800080),
          ),
        );
        addTearDown(() => directOut?.dispose());

        final backend = _RecordingDirectBackend(
          outputFactory: () => directOut!.clone(),
        );
        final shaderController = TerminalShaderController(backend: backend);
        addTearDown(shaderController.dispose);

        final shaderConfig = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:direct',
              stage: TerminalShaderStage.background,
              inlineGlsl: _simpleBgGlsl,
            ),
          ],
          foregroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'fg:direct',
              stage: TerminalShaderStage.foreground,
              inlineGlsl: _simpleFgGlsl,
            ),
          ],
          backgroundOpacity: 0.5,
          animationMode: ShaderAnimationMode.staticOnly,
        );
        await tester.runAsync(() => shaderController.syncConfig(shaderConfig));

        await tester.pumpWidget(
          _boundedSurfaceHost(
            viewport: viewport,
            child: TerminalSurface(
              atlasController: fx.atlasController,
              buffer: Buffer(cols, rows),
              activePtySize: const (cols, rows),
              outOfBoundsDimColor: const Color(0x88000000),
              backgroundColor: const Color(0xFF0000FF),
              foregroundColor: const Color(0xFFFFFFFF),
              backgroundOpacity: 0.5,
              shaderController: shaderController,
              shaderConfig: shaderConfig,
              alignment: Alignment.topLeft,
            ),
          ),
        );
        await tester.pump();

        expect(tester.getSize(find.byType(TerminalShaderHost)), viewport);
        expect(backend.lastDirectPhysicalSize, expectedPhys);
        expect(backend.lastDirectBgResolution, expectedPhys);
        expect(backend.lastDirectFgResolution, expectedPhys);

        // Unclamped PTY: only the full-viewport backdrop solid quad (no dim scrim).
        final batch = backend.lastDirectBatch!;
        expect(batch.instanceCount, 1);
        expect(batch.instanceData[0], closeTo(0.0, 1e-3));
        expect(batch.instanceData[1], closeTo(0.0, 1e-3));
        expect(batch.instanceData[2], closeTo(expectedPhys.width, 0.5));
        expect(batch.instanceData[3], closeTo(expectedPhys.height, 0.5));
        expect(batch.instanceData[14], GpuAtlasQuadBatch.modeSolid);

        // Clamped remote relay PTY: buffer == activePtySize (4x2) inside 8x4 viewport + gap.
        final relayViewport = fx.subCellViewport(8, 4);
        final relayBuffer = Buffer(4, 2);
        final relayPainter = TuiAtlasPainter(
          buffer: relayBuffer,
          atlas: fx.atlas,
          fontFamily: 'Roboto Mono',
          fallbackPainters: const {},
          onMissingGlyphs: null,
          defaultBackgroundArgb: 0xFF0000FF,
          activePtyCols: 4,
          activePtyRows: 2,
          outOfBoundsDimColor: const Color(0x80000000),
        );
        final relayBatch = relayPainter.stageForGpu(
          relayViewport,
          2.0,
          GpuAtlasBatchBuilder(),
        );
        // 1 backdrop + 2 scrims + 2 borders = 5 solid quads.
        expect(relayBatch.instanceCount, 5);
        // Bottom scrim covers full physical width through sub-cell margin.
        final bottomScrimOffset = 2 * GpuAtlasQuadBatch.floatsPerInstance;
        expect(
          relayBatch.instanceData[bottomScrimOffset + 2],
          closeTo(relayViewport.width * 2.0, 0.5),
        );
        expect(
          relayBatch.instanceData[bottomScrimOffset + 1] +
              relayBatch.instanceData[bottomScrimOffset + 3],
          closeTo(relayViewport.height * 2.0, 0.5),
        );

        // Same remote relay case on Canvas dims out-of-bounds cell (6, 3) and bottom-right gap.
        final relaySnap = await _paintToSnapshot(
          tester,
          relayViewport,
          (canvas) => relayPainter.paint(canvas, relayViewport),
        );
        expect(
          relaySnap
              .pixelAt(
                (fx.atlas.cellWidth * 1.5).floor(),
                (fx.atlas.cellHeight * 0.5).floor(),
              )
              .b,
          255,
        );
        expect(
          relaySnap
              .pixelAt(
                (fx.atlas.cellWidth * 6.5).floor(),
                (fx.atlas.cellHeight * 3.5).floor(),
              )
              .b,
          lessThan(180),
        );
        expect(
          relaySnap
              .pixelAt(
                relayViewport.width.round() - 2,
                relayViewport.height.round() - 2,
              )
              .b,
          lessThan(180),
        );

        // Edge fallbacks on shared pure helpers.
        expect(
          resolveDefaultBackgroundLogicalSize(
            viewportSize: Size.zero,
            gridOffset: const Offset(4, 4),
            gridCols: 4,
            gridRows: 2,
            cellWidth: 10.0,
            cellHeight: 20.0,
          ),
          const Size(40.0, 40.0),
        );
        expect(
          resolveOutOfBoundsDimBounds(
            viewportSize: Size.infinite,
            gridOffset: Offset.zero,
            gridCols: 4,
            gridRows: 2,
            cellWidth: 10.0,
            cellHeight: 20.0,
            activePtyCols: 4,
            activePtyRows: 2,
          ),
          isNull,
        );
      },
    );

    testWidgets(
      'Translucent surface without shader blends once (no outer ColoredBox double-blend)',
      (tester) async {
        final fx = await _initFixture(tester);
        const cols = 5;
        const rows = 3;
        final viewport = fx.subCellViewport(cols, rows);
        final boundaryKey = GlobalKey();

        await tester.pumpWidget(
          _boundedSurfaceHost(
            viewport: viewport,
            boundaryKey: boundaryKey,
            parentColor: const Color(0xFFFF0000),
            child: TerminalSurface(
              atlasController: fx.atlasController,
              buffer: Buffer(cols, rows),
              backgroundColor: const Color(0xFF0000FF),
              backgroundOpacity: 0.5,
              alignment: Alignment.topLeft,
            ),
          ),
        );
        await tester.pump();

        final snap = await _captureBoundary(tester, boundaryKey);
        final cellPx = snap.pixelAt(
          (fx.atlas.cellWidth * 1.5).floor(),
          (fx.atlas.cellHeight * 0.5).floor(),
        );
        final marginPx = snap.pixelAt(
          viewport.width.round() - 2,
          viewport.height.round() - 2,
        );
        // Single 50% blend over solid red -> ~127 R, ~127 B (not 64 R, 192 B).
        expect(cellPx.r, inInclusiveRange(115, 140));
        expect(cellPx.b, inInclusiveRange(115, 140));
        expect(marginPx, cellPx);
      },
    );

    testWidgets(
      'Alignment toggle with bufferListenable, italic/Kitty Option-C offsets, margin iMouse + wheel + unbounded shrink',
      (tester) async {
        final fx = await _initFixture(tester);
        const cols = 6;
        const rows = 3;
        final gridW = cols * fx.atlas.cellWidth;
        final gridH = rows * fx.atlas.cellHeight;
        final viewport = fx.subCellViewport(cols, rows, fraction: 0.8);
        final centerOffset = Offset(
          (viewport.width - gridW) * 0.5,
          (viewport.height - gridH) * 0.5,
        );

        final directOut = await tester.runAsync(
          () => _createSolidImage(
            width: viewport.width.round(),
            height: viewport.height.round(),
            color: const Color(0xFF402060),
          ),
        );
        addTearDown(() => directOut?.dispose());

        final backend = _RecordingDirectBackend(
          outputFactory: () => directOut!.clone(),
        );
        final shaderController = TerminalShaderController(backend: backend);
        addTearDown(shaderController.dispose);

        final shaderConfig = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:mouse',
              stage: TerminalShaderStage.background,
              inlineGlsl: _mouseBgGlsl,
            ),
          ],
          backgroundOpacity: 0.5,
          animationMode: ShaderAnimationMode.staticOnly,
        );
        await tester.runAsync(() => shaderController.syncConfig(shaderConfig));

        final buffer = Buffer(cols, rows)
          ..writeString(1, 1, 'X', Style.empty)
          ..writeString(2, 1, 'I', const Style(modifiers: Modifier.italic));

        final bufferNotifier = ValueNotifier<int>(0);
        addTearDown(bufferNotifier.dispose);
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);
        final inputEvents = <term.InputEvent>[];
        var alignment = Alignment.topLeft;

        Widget buildWidget() => _boundedSurfaceHost(
          viewport: viewport,
          child: TerminalSurface(
            atlasController: fx.atlasController,
            bufferProvider: () => buffer,
            bufferListenable: bufferNotifier,
            cursorPosition: const (col: 1, row: 1),
            focusNode: focusNode,
            autofocus: false,
            mouseTracking: true,
            onInputEvent: inputEvents.add,
            backgroundColor: const Color(0xFF0000FF),
            foregroundColor: const Color(0xFFFFFFFF),
            backgroundOpacity: 0.5,
            shaderController: shaderController,
            shaderConfig: shaderConfig,
            alignment: alignment,
          ),
        );

        await tester.pumpWidget(buildWidget());
        await tester.pump();
        final rendersBefore = backend.directRenderCount;
        expect(
          backend.lastDirectBgCursor?[0],
          closeTo(fx.atlas.cellWidth, 0.5),
        );

        // Live alignment toggle (with bufferListenable != null) must repaint Direct GPU.
        alignment = Alignment.center;
        await tester.pumpWidget(buildWidget());
        await tester.pump();
        expect(backend.directRenderCount, greaterThan(rendersBefore));
        expect(
          backend.lastDirectBgCursor?[0],
          closeTo(centerOffset.dx + fx.atlas.cellWidth, 0.5),
        );

        // Check regular glyph 'X' (instance 1) shifted by centerOffset.
        final batch = backend.lastDirectBatch!;
        expect(
          batch.instanceData[16],
          closeTo(centerOffset.dx + fx.atlas.cellWidth, 1.5),
        );
        expect(
          batch.instanceData[17],
          closeTo(centerOffset.dy + fx.atlas.cellHeight, 1.5),
        );

        // Verify synthetic italic quad dstX/dstY/shearOriginY shift via Option C post-pass.
        final stagedItalic = StagingBufferSet()
          ..addItalicCell(
            0.0,
            0.0,
            20.0,
            40.0,
            10.0,
            20.0,
            0xFFFF0000,
            isBold: false,
          );
        final italicBatch = GpuAtlasBatchBuilder().build(
          staged: stagedItalic,
          buffer: Buffer(6, 3),
          logicalSize: viewport,
          devicePixelRatio: 2.0,
          cellWidth: 10.0,
          cellHeight: 20.0,
          atlasPhysWidth: 200.0,
          atlasPhysHeight: 200.0,
          fgScaleBlock: 0.5,
          overhangFgPhysical: 0.0,
          overhangFgLogical: 0.0,
          defaultBackgroundArgb: 0xFF0000FF,
          stagingGeneration: 1,
          kittyImages: const <KittyImageData, ui.Image>{},
          kittyImagesById: const <(KittyImageRegistry, int), ui.Image>{},
          gridOffset: centerOffset,
        );
        final italicBase =
            italicBatch.italicStartInstanceIndex *
            GpuAtlasQuadBatch.floatsPerInstance;
        expect(
          italicBatch.instanceData[italicBase],
          closeTo((10.0 + 10.0 * 0.14 + centerOffset.dx) * 2.0, 0.5),
        );
        expect(
          italicBatch.instanceData[italicBase + 1],
          closeTo((20.0 + centerOffset.dy) * 2.0, 0.5),
        );
        expect(
          italicBatch.instanceData[italicBase + 13],
          closeTo((20.0 + centerOffset.dy) * 2.0, 0.5),
        );

        // Verify Kitty quad offset directly through GpuAtlasBatchBuilder with decoded image.
        final kittyRgba = Uint8List(4 * 4 * 4)..fillRange(0, 4 * 4 * 4, 255);
        final kittyImg = await tester.runAsync(
          () => _createSolidImage(
            width: 4,
            height: 4,
            color: const Color(0xFF00FF00),
          ),
        );
        addTearDown(() => kittyImg?.dispose());
        final registry = KittyImageRegistry();
        final kittyData = KittyImageData(
          imageId: 7,
          pixelWidth: 4,
          pixelHeight: 4,
          rgbaPixels: kittyRgba,
          gridCols: 1,
          gridRows: 1,
        );
        registry.registerImage(kittyData);
        registry.registerPlacement(
          const KittyPlacement(
            imageId: 7,
            placementId: 1,
            gridCol: 3,
            gridRow: 0,
            cols: 1,
            rows: 1,
            zIndex: 1,
          ),
        );
        final kittyBuffer = Buffer(cols, rows)
          ..registerKittyRegistry(
            const tui_geo.Rect(0, 0, cols, rows),
            registry,
          );
        final directBatchWithKitty = TuiAtlasPainter(
          buffer: kittyBuffer,
          atlas: fx.atlas,
          fontFamily: 'Roboto Mono',
          fallbackPainters: const {},
          onMissingGlyphs: null,
          defaultBackgroundArgb: 0xFF0000FF,
          kittyImages: <KittyImageData, ui.Image>{kittyData: kittyImg!},
          gridOffset: centerOffset,
        ).stageForGpu(viewport, 1.0, GpuAtlasBatchBuilder());
        expect(directBatchWithKitty.kittyQuads, isNotEmpty);
        expect(
          directBatchWithKitty.kittyQuads.first.dstX,
          closeTo(centerOffset.dx + 3 * fx.atlas.cellWidth, 0.5),
        );
        expect(
          directBatchWithKitty.kittyQuads.first.dstY,
          closeTo(centerOffset.dy, 0.5),
        );

        // Click in bottom-right margin: focuses pane, updates iMouse in viewport coords, clamps PTY cell.
        final marginPos = Offset(viewport.width - 1.5, viewport.height - 1.5);
        final gesture = await tester.startGesture(
          marginPos,
          kind: ui.PointerDeviceKind.mouse,
        );
        await tester.pump();
        await gesture.up();
        await tester.pump();

        expect(focusNode.hasFocus, isTrue);
        expect(backend.lastDirectBgMouse?[0], closeTo(marginPos.dx, 0.5));
        expect(
          backend.lastDirectBgMouse?[1],
          closeTo(viewport.height - marginPos.dy, 0.5),
        );
        final presses = [
          for (final e in inputEvents)
            if (e is term.MouseEvent && e.type == term.MouseEventType.press) e,
        ];
        expect(presses, isNotEmpty);
        expect(presses.last.x, cols);
        expect(presses.last.y, rows);

        // Wheel scroll under Alignment.center subtracts gridOffset cleanly.
        inputEvents.clear();
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position:
                centerOffset +
                Offset(fx.atlas.cellWidth * 2.5, fx.atlas.cellHeight * 1.5),
            scrollDelta: const Offset(0, 60),
          ),
        );
        await tester.pump();
        final wheels = [
          for (final e in inputEvents)
            if (e is term.MouseEvent && e.button == term.MouseButton.wheelDown)
              e,
        ];
        expect(wheels, isNotEmpty);
        expect(wheels.first.x, 3);
        expect(wheels.first.y, 2);

        // Unbounded constraints shrink cleanly to quantized gridSize.
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(size: viewport),
              child: UnconstrainedBox(
                child: TerminalSurface(
                  atlasController: fx.atlasController,
                  buffer: buffer,
                  alignment: Alignment.center,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final unconstrained = tester.getSize(find.byType(TerminalSurface));
        expect(unconstrained.width, closeTo(gridW, 1e-3));
        expect(unconstrained.height, closeTo(gridH, 1e-3));
      },
    );

    testWidgets(
      'Centered Canvas fills all 4 margins, preserves left-margin transform/region bleed, clips right edge, and keeps inline composing above dim scrim',
      (tester) async {
        final fx = await _initFixture(tester);
        const cols = 6;
        const rows = 3;
        final gridW = cols * fx.atlas.cellWidth;
        final gridH = rows * fx.atlas.cellHeight;
        final viewport = Size(gridW + 20.0, gridH + 20.0);
        const gridOffset = Offset(10.0, 10.0);

        final buffer = Buffer(cols, rows)
          ..writeString(
            0,
            0,
            '█',
            const Style(foreground: tui.Color(255, 0, 0)),
          )
          ..writeString(
            5,
            0,
            '█',
            const Style(foreground: tui.Color(0, 255, 0)),
          );

        // 1. Canvas fill in all 4 margins + CellTransform left bleed & right clip + composing z-order/clip.
        final transformed = <EvaluatedCellEntry>[
          (
            cellIndex: 0,
            col: 0,
            row: 0,
            pose: const EvaluatedCellTransform(dx: -0.75),
          ),
          (
            cellIndex: 5,
            col: 5,
            row: 0,
            pose: const EvaluatedCellTransform(dx: 2.5),
          ),
        ];
        final painter = TuiAtlasPainter(
          buffer: buffer,
          atlas: fx.atlas,
          fontFamily: 'Roboto Mono',
          fallbackPainters: const {},
          onMissingGlyphs: null,
          defaultForegroundArgb: 0xFFFFFFFF,
          defaultBackgroundArgb: 0xFF0000FF,
          activePtyCols: 2,
          activePtyRows: 2,
          outOfBoundsDimColor: const Color(0xCC000000),
          transformedCellsProvider: () => transformed,
          composingText: 'WWWWWWWWWWWWWWWW',
          cursorCol: 3,
          cursorRow: 1,
          gridOffset: gridOffset,
        );
        expect(
          painter.shouldRepaint(
            TuiAtlasPainter(
              buffer: buffer,
              atlas: fx.atlas,
              fontFamily: 'Roboto Mono',
              fallbackPainters: const {},
              onMissingGlyphs: null,
              gridOffset: Offset.zero,
            ),
          ),
          isTrue,
        );

        // Paint into an oversized canvas so any clip leak past viewport.width is detectable.
        final probeSize = Size(viewport.width + 20.0, viewport.height);
        final snap = await _paintToSnapshot(
          tester,
          probeSize,
          (canvas) => painter.paint(canvas, viewport),
        );

        // Top & left margins painted blue (not blank transparent).
        expect(snap.pixelAt(1, 1).b, 255);
        expect(
          snap.pixelAt(1, (gridOffset.dy + fx.atlas.cellHeight + 4).floor()).b,
          255,
        );
        // Right & bottom margins dimmed by clamped PTY scrim.
        expect(snap.pixelAt(viewport.width.round() - 2, 1).b, lessThan(120));
        expect(snap.pixelAt(1, viewport.height.round() - 2).b, lessThan(120));
        // Red cell shifted left into the left margin is visible (not clipped at grid x=0).
        expect(
          snap.hasPixelMatching(
            0,
            gridOffset.dy.floor(),
            gridOffset.dx.floor(),
            (gridOffset.dy + fx.atlas.cellHeight).ceil(),
            (px) => px.r > 180,
          ),
          isTrue,
        );
        // Green cell shifted past viewport.width is clipped (zero leak into x >= viewport.width).
        expect(
          snap.hasAnyAlphaInRect(
            viewport.width.ceil() + 1,
            0,
            probeSize.width.floor(),
            probeSize.height.floor(),
          ),
          isFalse,
        );
        // Composing text at col 3 (past activePtyCols=2) stays bright white (above dim scrim).
        expect(
          snap.hasPixelMatching(
            (gridOffset.dx + 3 * fx.atlas.cellWidth).floor(),
            (gridOffset.dy + fx.atlas.cellHeight).floor(),
            viewport.width.floor(),
            (gridOffset.dy + 2 * fx.atlas.cellHeight).ceil(),
            (px) => px.r > 200 && px.g > 200 && px.b > 200,
          ),
          isTrue,
        );

        // 2. ShaderRegionGpuStager + ShaderRegionCanvasStager left-margin bleed & mask pixels.
        final region = ShaderRegion(
          id: 'left_bleed',
          shaderId: 'fire',
          sourceRects: const <tui_geo.Rect>[tui_geo.Rect(0, 0, 1, 1)],
          padding: const CellPadding(left: 1, top: 0, right: 0, bottom: 0),
        );
        final activeTransforms = <int, EvaluatedCellTransform>{
          0: const EvaluatedCellTransform(dx: -0.75),
        };
        final regionStager = ShaderRegionGpuStager();
        final masks = regionStager.stageRegionMasks(
          buffer: buffer,
          atlas: fx.atlas,
          regions: <ShaderRegion>[region],
          paneLogicalSize: viewport,
          devicePixelRatio: 1.0,
          defaultForegroundArgb: 0xFFFFFFFF,
          defaultBackgroundArgb: 0xFF000000,
          faintOpacity: 0.5,
          palette: TerminalColorTheme.termuiDark,
          gridOffset: gridOffset,
          activeTransforms: activeTransforms,
        );
        expect(masks.count, greaterThan(0));
        expect(masks.layouts.single.outputRectLogical.left, 0.0);
        // Mask glyph instance x shifted left of gridOffset into [0, gridOffset.dx).
        expect(masks.data[0], lessThan(gridOffset.dx));

        // Canvas fallback mask preserves left-margin pixels (inputImage cloned by backend).
        final canvasBackend = _RecordingCanvasBackend(
          backgroundOutputColor: const Color(0xFFFF4400),
        );
        final handle = await tester.runAsync(
          () => canvasBackend.compile('fire', _simpleBgGlsl),
        );
        addTearDown(() => handle?.dispose());
        final renderedRegions = await tester.runAsync(
          () => ShaderRegionCanvasStager().renderRegionsFallbackAsync(
            backend: canvasBackend,
            buffer: buffer,
            atlas: fx.atlas,
            layouts: masks.layouts,
            passes: <ShaderRegionPassInvocation>[
              ShaderRegionPassInvocation(
                regionId: masks.layouts.single.layoutId,
                shaderId: 'fire',
                stage: ShaderRegionStage.overGlyphs,
                zIndex: 0,
                prevFrameKey: 'region:left_bleed',
                handle: handle!,
                uniforms: TerminalShaderUniforms(
                  width: masks.layouts.single.physicalWidth.toDouble(),
                  height: masks.layouts.single.physicalHeight.toDouble(),
                ),
                outputRectPhysical: masks.layouts.single.outputRectPhysical,
              ),
            ],
            devicePixelRatio: 1.0,
            defaultForegroundArgb: 0xFFFFFFFF,
            defaultBackgroundArgb: 0xFF000000,
            faintOpacity: 0.5,
            palette: TerminalColorTheme.termuiDark,
            fontFamily: 'Roboto Mono',
            fontFamilyFallback: null,
            fallbackPainters: const {},
            gridOffset: gridOffset,
            activeTransforms: activeTransforms,
          ),
        );
        expect(renderedRegions, hasLength(1));
        final maskImg = renderedRegions!.single.image;
        addTearDown(maskImg.dispose);
        final maskSnap = (await tester.runAsync(
          () => _RgbaSnapshot.fromImage(maskImg),
        ))!;
        expect(
          maskSnap.hasAnyAlphaInRect(
            0,
            0,
            gridOffset.dx.floor(),
            maskSnap.height,
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'Sub-cell resize updates IME caret rect without re-firing onViewportSizeChanged, and composing/search overlays position at gridOffset',
      (tester) async {
        final fx = await _initFixture(tester);
        const cols = 6;
        const rows = 3;
        final gridW = cols * fx.atlas.cellWidth;
        final gridH = rows * fx.atlas.cellHeight;
        final wideViewport = Size(gridW + 6.0, gridH + 6.0);
        final narrowViewport = Size(gridW + 2.0, gridH + 2.0);

        final imeClient = TerminalImeClient();
        final viewportCallbacks = <(int, int)>[];
        final surfaceKey = GlobalKey<TerminalSurfaceState>();
        final shaderController = TerminalShaderController(
          backend: _RecordingCanvasBackend(
            backgroundOutputColor: const Color(0xFF101010),
          ),
        );
        addTearDown(shaderController.dispose);

        final buffer = Buffer(cols, rows)
          ..writeString(0, 0, 'match', Style.empty);

        List<double> readCaretRectXs() => <double>[
          for (final call in tester.testTextInput.log)
            if (call.method == 'TextInput.setCaretRect')
              ((call.arguments as Map<Object?, Object?>)['x']! as num)
                  .toDouble(),
        ];

        Widget buildHarness(Size viewport) => _boundedSurfaceHost(
          viewport: viewport,
          child: TerminalSurface(
            key: surfaceKey,
            atlasController: fx.atlasController,
            buffer: buffer,
            cursorPosition: const (col: 1, row: 1),
            imeClient: imeClient,
            autofocus: true,
            shaderController: shaderController,
            shaderConfig: TerminalShaderConfig.empty,
            searchHighlightsProvider: () => const <TerminalSearchHighlight>[
              TerminalSearchHighlight(
                virtualRow: 0,
                startCol: 0,
                endCol: 4,
                isActive: true,
              ),
            ],
            onViewportSizeChanged: (c, r, _, _) =>
                viewportCallbacks.add((c, r)),
            alignment: Alignment.center,
          ),
        );

        await tester.pumpWidget(buildHarness(wideViewport));
        await tester.pump();

        // Trigger IME composing state to exercise _buildComposingOverlay at gridOffset.
        imeClient.updateEditingValue(
          const TextEditingValue(
            text: 'あ',
            composing: TextRange(start: 0, end: 1),
          ),
        );
        await tester.pump();

        final positionedOverlays = [
          ...tester.widgetList<Positioned>(
            find.descendant(
              of: find.byType(TerminalSurface),
              matching: find.byType(Positioned),
            ),
          ),
        ];
        expect(positionedOverlays.length, greaterThanOrEqualTo(2));
        for (final pos in positionedOverlays) {
          expect(pos.left, closeTo(3.0, 0.5));
          expect(pos.top, closeTo(3.0, 0.5));
          expect(pos.width, closeTo(gridW, 0.5));
          expect(pos.height, closeTo(gridH, 0.5));
        }

        final initialReports = viewportCallbacks.length;
        final initialCaretXs = readCaretRectXs();
        expect(initialCaretXs, isNotEmpty);
        expect(initialCaretXs.last, closeTo(3.0 + fx.atlas.cellWidth, 0.5));

        // Sub-cell resize: same (cols, rows), gridOffset shifts from (3, 3) to (1, 1).
        await tester.pumpWidget(buildHarness(narrowViewport));
        await tester.pump();

        expect(viewportCallbacks.length, initialReports);
        final updatedCaretXs = readCaretRectXs();
        expect(updatedCaretXs.length, greaterThan(initialCaretXs.length));
        expect(updatedCaretXs.last, closeTo(1.0 + fx.atlas.cellWidth, 0.5));
      },
    );
  });
}
