import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:termui_flutter/termui_flutter.dart';

const String _animatedBgGlsl = '''
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = vec4(sin(iTime), 0.2, 0.4, 1.0);
}
''';

const String _animatedFgGlsl = '''
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec4 base = texture(iChannel0, fragCoord / iResolution.xy);
  fragColor = vec4(base.rgb + 0.05 * sin(iTime), 1.0);
}
''';

Future<ui.Image> _createSolidImage({
  int width = 8,
  int height = 8,
  Color color = const Color(0xFF204060),
}) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = picture.toImage(width, height);
  picture.dispose();
  return image;
}

GpuAtlasQuadBatch _createCleanDirectBatch({String paneKey = 'pane-1'}) =>
    GpuAtlasQuadBatch(
      instanceData: Float32List(GpuAtlasQuadBatch.floatsPerInstance),
      instanceCount: 1,
      bgEndInstanceIndex: 1,
      italicStartInstanceIndex: 1,
      kittyInsertInstanceIndex: 1,
      generation: 1,
      defaultBackgroundArgb: 0xFF0D1117,
      kittyQuads: const <GpuKittyQuad>[],
      hasCanvasOnlyContent: false,
      paneKey: paneKey,
    );

ui.FrameTiming _makeSlowFrameTiming(Duration rasterDuration) => ui.FrameTiming(
  vsyncStart: 0,
  buildStart: 0,
  buildFinish: 1000,
  rasterStart: 1000,
  rasterFinish: 1000 + rasterDuration.inMicroseconds,
  rasterFinishWallTime: 1000 + rasterDuration.inMicroseconds,
);

final class _FakeHandle implements CompiledShaderHandle {
  @override
  final String id;

  @override
  final bool usesPrevFrame;

  bool _disposed = false;

  _FakeHandle(this.id, {this.usesPrevFrame = false});

  bool get isDisposed => _disposed;

  @override
  void dispose() {
    _disposed = true;
  }
}

final class _RecordingDirectBackend
    implements DirectTerminalShaderBackend, DirectBackgroundSnapshotBackend {
  final ui.Image Function() outputFactory;
  final ui.Image Function()? bgSnapshotFactory;
  final Future<ui.Image?> Function(ui.Size physicalSize, ui.Image? inputImage)?
  asyncPassHandler;
  final List<ui.Size> directPhysicalSizes = <ui.Size>[];
  final List<ui.Size> syncBgPhysicalSizes = <ui.Size>[];
  final List<ui.Size> asyncPassPhysicalSizes = <ui.Size>[];
  final List<String> snapshotPaneKeys = <String>[];
  final bool supportsDirect;
  final bool supportsSyncBackgroundOverride;

  GpuFrameWatchdog? watchdog;

  _RecordingDirectBackend({
    required this.outputFactory,
    this.bgSnapshotFactory,
    this.asyncPassHandler,
    this.supportsDirect = true,
    this.supportsSyncBackgroundOverride = true,
  });

  @override
  ui.Image? takeDirectBackgroundSnapshot(String paneKey) {
    snapshotPaneKeys.add(paneKey);
    return bgSnapshotFactory?.call();
  }

  @override
  ShaderBackendKind get kind => ShaderBackendKind.flutterGpu;

  @override
  bool get supportsCustomGlsl => true;

  @override
  bool get supportsSyncBackground => supportsSyncBackgroundOverride;

  @override
  bool get supportsDirectTerminalRender => supportsDirect;

  @override
  Future<CompiledShaderHandle> compile(
    String id,
    String shadertoyGlsl, {
    bool usesPrevFrame = false,
  }) async => _FakeHandle(id, usesPrevFrame: usesPrevFrame);

  @override
  Future<void> reload(
    CompiledShaderHandle handle,
    String shadertoyGlsl,
  ) async {}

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
    directPhysicalSizes.add(physicalSize);
    return outputFactory();
  }

  @override
  ui.Image? renderBackgroundSync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) {
    syncBgPhysicalSizes.add(physicalSize);
    return outputFactory();
  }

  @override
  Future<ui.Image?> renderPassesAsync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? inputImage,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) async {
    asyncPassPhysicalSizes.add(physicalSize);
    final handler = asyncPassHandler;
    if (handler != null) {
      return handler(physicalSize, inputImage);
    }
    return outputFactory();
  }

  @override
  void dispose() {}
}

void main() {
  group('TerminalShaderHost resize bypass and watchdog suspension (#728)', () {
    testWidgets(
      'direct mode bypasses shader passes during resize drag, renders plain child, suspends watchdog, and resumes once at final size',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);

        final atlasImg = await tester.runAsync(_createSolidImage);
        final outputImg = await tester.runAsync(
          () => _createSolidImage(color: const Color(0xFF102030)),
        );
        addTearDown(() {
          atlasImg?.dispose();
          outputImg?.dispose();
        });

        final backend = _RecordingDirectBackend(
          outputFactory: () => outputImg!.clone(),
        );
        final controller = TerminalShaderController(backend: backend);
        final quarantined = <String>[];
        final watchdog = GpuFrameWatchdog(
          warmupFrameCount: 4,
          onShaderQuarantined: (id, _) => quarantined.add(id),
        );
        addTearDown(() {
          watchdog.dispose();
          controller.dispose();
        });

        final config = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:singularity.glsl',
              stage: TerminalShaderStage.background,
              inlineGlsl: _animatedBgGlsl,
            ),
          ],
          foregroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'fg:cursor_glow_custom.glsl',
              stage: TerminalShaderStage.foreground,
              inlineGlsl: _animatedFgGlsl,
            ),
          ],
          animationMode: ShaderAnimationMode.always,
        );
        await tester.runAsync(() => controller.syncConfig(config));

        const childMarkerKey = ValueKey<String>('plain-terminal-surface');
        final batch = _createCleanDirectBatch();

        Widget buildHost(Size logicalSize) => Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: TerminalShaderHost(
              controller: controller,
              config: config,
              paneKey: 'pane-1',
              watchdog: watchdog,
              atlasImage: atlasImg,
              atlasDevicePixelRatio: 1.0,
              directLogicalSize: logicalSize,
              directTerminalBatchProvider: (_, _) => batch,
              child: SizedBox.fromSize(
                size: logicalSize,
                child: const SizedBox(key: childMarkerKey),
              ),
            ),
          ),
        );

        // Initial layout must render shaders immediately (no resize bypass).
        await tester.pumpWidget(buildHost(const Size(120, 60)));
        final hostState = tester.state<TerminalShaderHostState>(
          find.byType(TerminalShaderHost),
        );
        expect(backend.directPhysicalSizes, equals(const [Size(120, 60)]));
        expect(hostState.debugIsTickerActive, isTrue);
        expect(watchdog.isSuspended, isFalse);

        // Exhaust warmup frames so the watchdog is live before resizing.
        for (var i = 0; i < 4; i++) {
          watchdog.handleFrameTimings(<ui.FrameTiming>[
            _makeSlowFrameTiming(const Duration(milliseconds: 5)),
          ]);
        }
        expect(watchdog.warmupFramesRemainingFor('bg:singularity.glsl'), 0);

        // Simulate rapid window/split drag across 4 intermediate sizes.
        const dragSizes = <Size>[
          Size(140, 60),
          Size(160, 70),
          Size(180, 80),
          Size(200, 90),
        ];
        final rendersBeforeDrag = backend.directPhysicalSizes.length;
        for (final size in dragSizes) {
          await tester.pumpWidget(buildHost(size));
          await tester.pump(const Duration(milliseconds: 25));

          // Plain terminal child is mounted for crisp text during resize.
          expect(find.byKey(childMarkerKey), findsOneWidget);
          // Zero intermediate shader passes or backing texture reallocations.
          expect(backend.directPhysicalSizes.length, equals(rendersBeforeDrag));
          // Ambient ticker paused while resizing.
          expect(hostState.debugIsTickerActive, isFalse);
          // Watchdog suspended so slow resize raster frames cannot trip e-stop.
          expect(watchdog.isSuspended, isTrue);
          watchdog.handleFrameTimings(<ui.FrameTiming>[
            _makeSlowFrameTiming(const Duration(milliseconds: 80)),
          ]);
        }
        expect(quarantined, isEmpty);
        expect(watchdog.quarantinedShaderIds, isEmpty);

        // After debounce settles (150ms+), shaders resume ONCE at final size.
        await tester.pump(const Duration(milliseconds: 160));
        expect(
          backend.directPhysicalSizes.sublist(rendersBeforeDrag),
          equals(const [Size(200, 90)]),
        );
        expect(watchdog.isSuspended, isFalse);
        expect(
          watchdog.warmupFramesRemainingFor('bg:singularity.glsl'),
          equals(4),
        );
        expect(hostState.debugIsTickerActive, isTrue);
      },
    );

    testWidgets(
      'Canvas fallback mode skips background/foreground shader passes during resize drag and resumes once settled',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);

        final outputImg = await tester.runAsync(
          () => _createSolidImage(color: const Color(0xFF102030)),
        );
        addTearDown(() => outputImg?.dispose());

        final backend = _RecordingDirectBackend(
          outputFactory: () => outputImg!.clone(),
          supportsDirect: false,
        );
        final controller = TerminalShaderController(backend: backend);
        final watchdog = GpuFrameWatchdog(warmupFrameCount: 3);
        addTearDown(() {
          watchdog.dispose();
          controller.dispose();
        });

        final config = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:singularity.glsl',
              stage: TerminalShaderStage.background,
              inlineGlsl: _animatedBgGlsl,
            ),
          ],
          foregroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'fg:cursor_glow_custom.glsl',
              stage: TerminalShaderStage.foreground,
              inlineGlsl: _animatedFgGlsl,
            ),
          ],
          animationMode: ShaderAnimationMode.staticOnly,
        );
        await tester.runAsync(() => controller.syncConfig(config));

        Widget buildHost(Size logicalSize) => Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(
              size: logicalSize,
              child: TerminalShaderHost(
                controller: controller,
                config: config,
                paneKey: 'pane-fallback',
                watchdog: watchdog,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );

        await tester.pumpWidget(buildHost(const Size(100, 50)));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        final bgCountBeforeDrag = backend.syncBgPhysicalSizes.length;
        final fgCountBeforeDrag = backend.asyncPassPhysicalSizes.length;
        expect(bgCountBeforeDrag, greaterThanOrEqualTo(1));
        expect(fgCountBeforeDrag, greaterThanOrEqualTo(1));

        for (final size in const <Size>[Size(130, 60), Size(160, 75)]) {
          await tester.pumpWidget(buildHost(size));
          await tester.pump(const Duration(milliseconds: 30));
          expect(backend.syncBgPhysicalSizes.length, equals(bgCountBeforeDrag));
          expect(
            backend.asyncPassPhysicalSizes.length,
            equals(fgCountBeforeDrag),
          );
          expect(watchdog.isSuspended, isTrue);
        }

        await tester.pump(const Duration(milliseconds: 160));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();

        expect(backend.syncBgPhysicalSizes.last, equals(const Size(160, 75)));
        expect(
          backend.asyncPassPhysicalSizes.last,
          equals(const Size(160, 75)),
        );
        expect(watchdog.isSuspended, isFalse);
      },
    );

    testWidgets(
      'keeps resize bypass active while controller.ambientTicksPaused is true and resumes immediately on release',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);

        final atlasImg = await tester.runAsync(_createSolidImage);
        final outputImg = await tester.runAsync(_createSolidImage);
        addTearDown(() {
          atlasImg?.dispose();
          outputImg?.dispose();
        });

        final backend = _RecordingDirectBackend(
          outputFactory: () => outputImg!.clone(),
        );
        final controller = TerminalShaderController(backend: backend);
        final watchdog = GpuFrameWatchdog(warmupFrameCount: 2);
        addTearDown(() {
          watchdog.dispose();
          controller.dispose();
        });

        final config = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:singularity.glsl',
              stage: TerminalShaderStage.background,
              inlineGlsl: _animatedBgGlsl,
            ),
          ],
          animationMode: ShaderAnimationMode.always,
        );
        await tester.runAsync(() => controller.syncConfig(config));
        final batch = _createCleanDirectBatch();

        Widget buildHost(Size logicalSize) => Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: TerminalShaderHost(
              controller: controller,
              config: config,
              paneKey: 'pane-1',
              watchdog: watchdog,
              atlasImage: atlasImg,
              atlasDevicePixelRatio: 1.0,
              directLogicalSize: logicalSize,
              directTerminalBatchProvider: (_, _) => batch,
              child: SizedBox.fromSize(size: logicalSize),
            ),
          ),
        );

        await tester.pumpWidget(buildHost(const Size(120, 60)));
        final rendersBeforeDrag = backend.directPhysicalSizes.length;

        // Native OS live-resize begins (WM_ENTERSIZEMOVE / willStartLiveResize).
        controller.setAmbientTicksPaused(true);
        await tester.pumpWidget(buildHost(const Size(180, 90)));

        // Even if the user pauses mid-drag longer than the 150ms debounce,
        // shaders stay bypassed while native live-resize is still active.
        await tester.pump(const Duration(milliseconds: 300));
        expect(backend.directPhysicalSizes.length, equals(rendersBeforeDrag));
        expect(watchdog.isSuspended, isTrue);

        // Native live-resize ends (WM_EXITSIZEMOVE / didEndLiveResize): resumes.
        controller.setAmbientTicksPaused(false);
        await tester.pump();
        expect(
          backend.directPhysicalSizes.sublist(rendersBeforeDrag),
          equals(const [Size(180, 90)]),
        );
        expect(watchdog.isSuspended, isFalse);
      },
    );

    testWidgets(
      'direct mode scales last background shader snapshot behind crisp translucent child during resize and disposes snapshot on settle',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);

        final atlasImg = await tester.runAsync(_createSolidImage);
        final directImg = await tester.runAsync(
          () => _createSolidImage(color: const Color(0xFF102030)),
        );
        // Distinctive magenta background shader snapshot.
        final bgSnapImg = await tester.runAsync(
          () => _createSolidImage(
            width: 16,
            height: 16,
            color: const Color(0xFFD81B60),
          ),
        );
        addTearDown(() {
          atlasImg?.dispose();
          directImg?.dispose();
          bgSnapImg?.dispose();
        });

        final backend = _RecordingDirectBackend(
          outputFactory: () => directImg!.clone(),
          bgSnapshotFactory: () => bgSnapImg!.clone(),
        );
        final controller = TerminalShaderController(backend: backend);
        final watchdog = GpuFrameWatchdog();
        addTearDown(() {
          watchdog.dispose();
          controller.dispose();
        });

        final config = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:singularity.glsl',
              stage: TerminalShaderStage.background,
              inlineGlsl: _animatedBgGlsl,
            ),
          ],
          foregroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'fg:cursor_glow_custom.glsl',
              stage: TerminalShaderStage.foreground,
              inlineGlsl: _animatedFgGlsl,
            ),
          ],
          animationMode: ShaderAnimationMode.staticOnly,
        );
        await tester.runAsync(() => controller.syncConfig(config));

        final boundaryKey = GlobalKey();
        final batch = _createCleanDirectBatch(paneKey: 'pane-bg-snap');

        Widget buildHost(Size logicalSize) => Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: boundaryKey,
              child: TerminalShaderHost(
                controller: controller,
                config: config,
                paneKey: 'pane-bg-snap',
                watchdog: watchdog,
                atlasImage: atlasImg,
                atlasDevicePixelRatio: 1.0,
                directLogicalSize: logicalSize,
                directTerminalBatchProvider: (_, _) => batch,
                // Transparent child simulates backgroundOpacity < 1.0 so the
                // scaled background shader snapshot must remain visible behind.
                child: SizedBox.fromSize(size: logicalSize),
              ),
            ),
          ),
        );

        await tester.pumpWidget(buildHost(const Size(60, 40)));
        final hostState = tester.state<TerminalShaderHostState>(
          find.byType(TerminalShaderHost),
        );
        expect(hostState.debugIsResizeBypassActive, isFalse);
        expect(backend.snapshotPaneKeys, isEmpty);

        // Resize across two steps: snapshot is taken ONCE on entry and scaled.
        await tester.pumpWidget(buildHost(const Size(120, 80)));
        await tester.pumpWidget(buildHost(const Size(160, 100)));
        expect(hostState.debugIsResizeBypassActive, isTrue);
        expect(backend.snapshotPaneKeys, equals(const ['pane-bg-snap']));
        expect(hostState.debugResizeBackgroundImage, isNotNull);

        // Pixel proof: expanded bottom-right corner renders the scaled magenta
        // background snapshot (not transparent or flat solid backgroundArgb).
        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final captured = await tester.runAsync(
          () => boundary.toImage(pixelRatio: 1.0),
        );
        final byteData = await tester.runAsync(
          () => captured!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        captured?.dispose();
        final bytes = byteData!.buffer.asUint8List();
        // Sample near (140, 80) — well outside the original 60x40 bounds.
        final pixelOffset = (80 * 160 + 140) * 4;
        expect(bytes[pixelOffset], closeTo(0xD8, 4));
        expect(bytes[pixelOffset + 1], closeTo(0x1B, 4));
        expect(bytes[pixelOffset + 2], closeTo(0x60, 4));
        expect(bytes[pixelOffset + 3], equals(0xFF));

        // After debounce settles, snapshot is cleared and direct mode resumes.
        await tester.pump(const Duration(milliseconds: 160));
        expect(hostState.debugIsResizeBypassActive, isFalse);
        expect(hostState.debugResizeBackgroundImage, isNull);
        expect(backend.directPhysicalSizes.last, equals(const Size(160, 100)));
      },
    );

    testWidgets(
      'handles DPR changes, Duration.zero opt-out, mid-resize watchdog swap, config disable, activity/mouse suppression, and dispose cleanup',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);

        final atlasImg = await tester.runAsync(_createSolidImage);
        final outputImg = await tester.runAsync(_createSolidImage);
        addTearDown(() {
          atlasImg?.dispose();
          outputImg?.dispose();
        });

        final backend = _RecordingDirectBackend(
          outputFactory: () => outputImg!.clone(),
          bgSnapshotFactory: () => outputImg!.clone(),
        );
        final controller = TerminalShaderController(backend: backend);
        final watchdogA = GpuFrameWatchdog();
        final watchdogB = GpuFrameWatchdog();
        final activity = _TestNotifier();
        final mouse = ValueNotifier<Float32List>(Float32List(4));
        addTearDown(() {
          watchdogA.dispose();
          watchdogB.dispose();
          controller.dispose();
          activity.dispose();
          mouse.dispose();
        });

        const mouseGlsl = '''
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = vec4(iMouse.xy / iResolution.xy, 0.2, 1.0);
}
''';
        final config = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:mouse.glsl',
              stage: TerminalShaderStage.background,
              inlineGlsl: mouseGlsl,
            ),
          ],
          animationMode: ShaderAnimationMode.staticOnly,
        );
        await tester.runAsync(() => controller.syncConfig(config));
        final batch = _createCleanDirectBatch();

        Widget buildHost({
          required Size logicalSize,
          required GpuFrameWatchdog watchdog,
          TerminalShaderConfig? activeConfig,
          Duration resizeDebounce = TerminalShaderHost.defaultResizeDebounce,
          double dpr = 1.0,
        }) => MediaQuery(
          data: MediaQueryData(devicePixelRatio: dpr),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: TerminalShaderHost(
                controller: controller,
                config: activeConfig ?? config,
                paneKey: 'pane-1',
                watchdog: watchdog,
                activityListenable: activity,
                mouseLogicalListenable: mouse,
                atlasImage: atlasImg,
                atlasDevicePixelRatio: dpr,
                directLogicalSize: logicalSize,
                directTerminalBatchProvider: (_, _) => batch,
                resizeDebounce: resizeDebounce,
                child: SizedBox.fromSize(size: logicalSize),
              ),
            ),
          ),
        );

        // Initial render at DPR 1.0.
        await tester.pumpWidget(
          buildHost(logicalSize: const Size(100, 50), watchdog: watchdogA),
        );
        final initialRenders = backend.directPhysicalSizes.length;
        expect(initialRenders, equals(1));

        // DPR change triggers resize bypass even when logical size is unchanged.
        await tester.pumpWidget(
          buildHost(
            logicalSize: const Size(100, 50),
            watchdog: watchdogA,
            dpr: 2.0,
          ),
        );
        expect(watchdogA.isSuspended, isTrue);
        expect(backend.directPhysicalSizes.length, equals(initialRenders));

        // External activity and mouse updates during bypass do not render.
        activity.fire();
        mouse.value = Float32List.fromList(const <double>[10, 10, 10, 10]);
        await tester.pump(const Duration(milliseconds: 20));
        expect(backend.directPhysicalSizes.length, equals(initialRenders));

        // Swapping watchdog mid-resize transfers suspension cleanly.
        await tester.pumpWidget(
          buildHost(
            logicalSize: const Size(110, 55),
            watchdog: watchdogB,
            dpr: 2.0,
          ),
        );
        expect(watchdogA.isSuspended, isFalse);
        expect(watchdogB.isSuspended, isTrue);

        // Disabling shaders mid-resize exits bypass and unsuspends watchdogB.
        await tester.pumpWidget(
          buildHost(
            logicalSize: const Size(110, 55),
            watchdog: watchdogB,
            activeConfig: TerminalShaderConfig.empty,
            dpr: 2.0,
          ),
        );
        expect(watchdogB.isSuspended, isFalse);

        // Re-enable with Duration.zero: resizes render immediately without bypass.
        await tester.pumpWidget(
          buildHost(
            logicalSize: const Size(110, 55),
            watchdog: watchdogB,
            resizeDebounce: Duration.zero,
            dpr: 2.0,
          ),
        );
        final countBeforeZeroResize = backend.directPhysicalSizes.length;
        await tester.pumpWidget(
          buildHost(
            logicalSize: const Size(130, 65),
            watchdog: watchdogB,
            resizeDebounce: Duration.zero,
            dpr: 2.0,
          ),
        );
        expect(watchdogB.isSuspended, isFalse);
        expect(
          backend.directPhysicalSizes.length,
          greaterThan(countBeforeZeroResize),
        );

        // Enter resize bypass then dispose mid-resize: must unsuspend watchdogB.
        await tester.pumpWidget(
          buildHost(
            logicalSize: const Size(150, 75),
            watchdog: watchdogB,
            dpr: 2.0,
          ),
        );
        expect(watchdogB.isSuspended, isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(watchdogB.isSuspended, isFalse);
      },
    );

    testWidgets(
      'in-flight async background completion during resize bypass does not paint a disposed image, and foreground-only Canvas fallback observes drag resizes',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);

        final firstBgImg = await tester.runAsync(
          () => _createSolidImage(color: const Color(0xFF104080)),
        );
        final secondBgImg = await tester.runAsync(
          () => _createSolidImage(color: const Color(0xFF804010)),
        );
        addTearDown(() {
          firstBgImg?.dispose();
          secondBgImg?.dispose();
        });

        Completer<ui.Image?>? pendingAsyncBg;
        var asyncCallIndex = 0;
        final backend = _RecordingDirectBackend(
          outputFactory: () => firstBgImg!.clone(),
          supportsDirect: false,
          supportsSyncBackgroundOverride: false,
          asyncPassHandler: (_, _) {
            asyncCallIndex++;
            if (asyncCallIndex == 1) {
              return Future<ui.Image?>.value(firstBgImg!.clone());
            }
            if (asyncCallIndex == 2) {
              pendingAsyncBg = Completer<ui.Image?>();
              return pendingAsyncBg!.future;
            }
            return Future<ui.Image?>.value(secondBgImg!.clone());
          },
        );
        final controller = TerminalShaderController(backend: backend);
        final activity = _TestNotifier();
        final watchdog = GpuFrameWatchdog();
        addTearDown(() {
          watchdog.dispose();
          controller.dispose();
          activity.dispose();
        });

        final bgConfig = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:async.glsl',
              stage: TerminalShaderStage.background,
              inlineGlsl: _animatedBgGlsl,
            ),
          ],
          animationMode: ShaderAnimationMode.staticOnly,
        );
        await tester.runAsync(() => controller.syncConfig(bgConfig));

        // Hoist TerminalShaderHost so resizing SizedBox repaints the existing
        // _BackgroundShaderPainter directly without rebuilding it first.
        final asyncBgHost = TerminalShaderHost(
          controller: controller,
          config: bgConfig,
          paneKey: 'pane-async-bg',
          watchdog: watchdog,
          activityListenable: activity,
          child: const SizedBox.expand(),
        );
        Widget buildAsyncBgHost(Size logicalSize) => Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(size: logicalSize, child: asyncBgHost),
          ),
        );

        // Initial render completes with firstBgImg.
        await tester.pumpWidget(buildAsyncBgHost(const Size(100, 50)));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(asyncCallIndex, equals(1));

        // Start a second async background pass, then enter resize bypass before
        // it completes.
        activity.fire();
        await tester.pump();
        expect(pendingAsyncBg, isNotNull);

        await tester.pumpWidget(buildAsyncBgHost(const Size(130, 65)));
        await tester.pump();

        // Complete the in-flight async background pass mid-bypass: replaces and
        // disposes the first image without rebuilding the widget.
        pendingAsyncBg!.complete(secondBgImg!.clone());
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        // Flush pending disposal of the replaced first image, then force
        // another resize repaint: must read the live image with zero errors.
        await tester.pumpWidget(buildAsyncBgHost(const Size(150, 75)));
        await tester.pump();
        expect(tester.takeException(), isNull);

        await tester.pump(const Duration(milliseconds: 160));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(watchdog.isSuspended, isFalse);

        // Foreground-only Canvas fallback with directLogicalSize == null:
        // verifies frame-0 bypass, continued drag debounce, and stale fg clear
        // on settle before the post-resize async foreground pass completes.
        Completer<ui.Image?>? pendingPostResizeFg;
        final fgBackend = _RecordingDirectBackend(
          outputFactory: () => secondBgImg.clone(),
          supportsDirect: false,
          asyncPassHandler: (physicalSize, _) {
            if (physicalSize == const Size(140, 70)) {
              pendingPostResizeFg = Completer<ui.Image?>();
              return pendingPostResizeFg!.future;
            }
            return Future<ui.Image?>.value(secondBgImg.clone());
          },
        );
        final fgController = TerminalShaderController(backend: fgBackend);
        addTearDown(fgController.dispose);
        final fgConfig = TerminalShaderConfig(
          foregroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'fg:only.glsl',
              stage: TerminalShaderStage.foreground,
              inlineGlsl: _animatedFgGlsl,
            ),
          ],
          animationMode: ShaderAnimationMode.staticOnly,
        );
        await tester.runAsync(() => fgController.syncConfig(fgConfig));

        Widget buildFgOnlyHost(Size logicalSize) => Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(
              size: logicalSize,
              child: TerminalShaderHost(
                key: const ValueKey<String>('fg-only-host'),
                controller: fgController,
                config: fgConfig,
                paneKey: 'pane-fg-only',
                watchdog: watchdog,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );

        await tester.pumpWidget(buildFgOnlyHost(const Size(100, 50)));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        final fgState = tester.state<TerminalShaderHostState>(
          find.byType(TerminalShaderHost),
        );
        final fgBeforeDrag = fgBackend.asyncPassPhysicalSizes.length;
        expect(fgBeforeDrag, greaterThanOrEqualTo(1));
        expect(fgState.debugForegroundOutputImage, isNotNull);

        // Drag step 1 enters bypass; drag step 2 at +100ms extends debounce.
        await tester.pumpWidget(buildFgOnlyHost(const Size(120, 60)));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpWidget(buildFgOnlyHost(const Size(140, 70)));
        await tester.pump(const Duration(milliseconds: 100));
        // Still within 150ms of drag step 2 -> still bypassed!
        expect(fgState.debugIsResizeBypassActive, isTrue);
        expect(fgBackend.asyncPassPhysicalSizes.length, equals(fgBeforeDrag));

        // After settling, stale pre-resize foreground image is cleared while
        // the new async foreground render is still in flight.
        await tester.pump(const Duration(milliseconds: 60));
        expect(fgState.debugIsResizeBypassActive, isFalse);
        expect(fgState.debugForegroundOutputImage, isNull);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(pendingPostResizeFg, isNotNull);
        expect(fgState.debugForegroundOutputImage, isNull);
        pendingPostResizeFg!.complete(secondBgImg.clone());
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(fgState.debugForegroundOutputImage, isNotNull);
        expect(
          fgBackend.asyncPassPhysicalSizes.last,
          equals(const Size(140, 70)),
        );
      },
    );

    testWidgets(
      'swapping controller after deferred debounce expiry exits bypass and unsuspends watchdog',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);

        final atlasImg = await tester.runAsync(_createSolidImage);
        final outputImg = await tester.runAsync(_createSolidImage);
        addTearDown(() {
          atlasImg?.dispose();
          outputImg?.dispose();
        });

        final backendA = _RecordingDirectBackend(
          outputFactory: () => outputImg!.clone(),
        );
        final backendB = _RecordingDirectBackend(
          outputFactory: () => outputImg!.clone(),
        );
        final controllerA = TerminalShaderController(backend: backendA);
        final controllerB = TerminalShaderController(backend: backendB);
        final watchdog = GpuFrameWatchdog();
        addTearDown(() {
          watchdog.dispose();
          controllerA.dispose();
          controllerB.dispose();
        });

        final config = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:swap.glsl',
              stage: TerminalShaderStage.background,
              inlineGlsl: _animatedBgGlsl,
            ),
          ],
          animationMode: ShaderAnimationMode.always,
        );
        await tester.runAsync(() => controllerA.syncConfig(config));
        await tester.runAsync(() => controllerB.syncConfig(config));
        final batch = _createCleanDirectBatch();

        Widget buildHost(TerminalShaderController ctrl, Size logicalSize) =>
            Directionality(
              textDirection: TextDirection.ltr,
              child: Align(
                alignment: Alignment.topLeft,
                child: TerminalShaderHost(
                  controller: ctrl,
                  config: config,
                  paneKey: 'pane-1',
                  watchdog: watchdog,
                  atlasImage: atlasImg,
                  atlasDevicePixelRatio: 1.0,
                  directLogicalSize: logicalSize,
                  directTerminalBatchProvider: (_, _) => batch,
                  child: SizedBox.fromSize(size: logicalSize),
                ),
              ),
            );

        await tester.pumpWidget(buildHost(controllerA, const Size(120, 60)));
        controllerA.setAmbientTicksPaused(true);
        await tester.pumpWidget(buildHost(controllerA, const Size(160, 80)));

        // Debounce expires while controllerA is still paused.
        await tester.pump(const Duration(milliseconds: 200));
        expect(watchdog.isSuspended, isTrue);

        // Swapping to unpaused controllerB must exit bypass and unsuspend.
        await tester.pumpWidget(buildHost(controllerB, const Size(160, 80)));
        final hostState = tester.state<TerminalShaderHostState>(
          find.byType(TerminalShaderHost),
        );
        expect(hostState.debugIsResizeBypassActive, isFalse);
        expect(watchdog.isSuspended, isFalse);
        expect(backendB.directPhysicalSizes, equals(const [Size(160, 80)]));
      },
    );

    testWidgets(
      'external activity during resize bypass in canvasOnly fallback does not trigger recovery probe or clear scaled background image',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);

        final atlasImg = await tester.runAsync(_createSolidImage);
        final bgImg = await tester.runAsync(
          () => _createSolidImage(color: const Color(0xFF408020)),
        );
        addTearDown(() {
          atlasImg?.dispose();
          bgImg?.dispose();
        });

        final backend = _RecordingDirectBackend(
          outputFactory: () => bgImg!.clone(),
        );
        final controller = TerminalShaderController(backend: backend);
        final activity = _TestNotifier();
        final watchdog = GpuFrameWatchdog();
        addTearDown(() {
          watchdog.dispose();
          controller.dispose();
          activity.dispose();
        });

        final config = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'bg:canvas-only.glsl',
              stage: TerminalShaderStage.background,
              inlineGlsl: _animatedBgGlsl,
            ),
          ],
          animationMode: ShaderAnimationMode.staticOnly,
        );
        await tester.runAsync(() => controller.syncConfig(config));

        var canvasOnly = true;
        GpuAtlasQuadBatch batchProvider(Size _, double _) => GpuAtlasQuadBatch(
          instanceData: Float32List(GpuAtlasQuadBatch.floatsPerInstance),
          instanceCount: 1,
          bgEndInstanceIndex: 1,
          italicStartInstanceIndex: 1,
          kittyInsertInstanceIndex: 1,
          generation: 1,
          defaultBackgroundArgb: 0xFF0D1117,
          kittyQuads: const <GpuKittyQuad>[],
          hasCanvasOnlyContent: canvasOnly,
          paneKey: 'pane-canvas-only',
        );

        Widget buildHost(Size logicalSize) => Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: TerminalShaderHost(
              controller: controller,
              config: config,
              paneKey: 'pane-canvas-only',
              watchdog: watchdog,
              activityListenable: activity,
              atlasImage: atlasImg,
              atlasDevicePixelRatio: 1.0,
              directLogicalSize: logicalSize,
              directTerminalBatchProvider: batchProvider,
              child: SizedBox.fromSize(size: logicalSize),
            ),
          ),
        );

        // Initial render enters canvasOnly fallback and paints background image.
        await tester.pumpWidget(buildHost(const Size(120, 60)));
        await tester.pump();
        final hostState = tester.state<TerminalShaderHostState>(
          find.byType(TerminalShaderHost),
        );
        expect(hostState.debugIsDirectModeActive, isFalse);
        expect(hostState.debugResizeBackgroundImage, isNotNull);

        // Enter resize bypass, flip batch back to direct-eligible, and fire
        // external activity mid-drag: bypass guard must block recovery probe so
        // the scaled fallback background image is preserved throughout the drag.
        await tester.pumpWidget(buildHost(const Size(160, 80)));
        canvasOnly = false;
        activity.fire();
        await tester.pump(const Duration(milliseconds: 30));
        expect(hostState.debugIsResizeBypassActive, isTrue);
        expect(hostState.debugIsDirectModeActive, isFalse);
        expect(hostState.debugResizeBackgroundImage, isNotNull);

        // Settle cleanly.
        await tester.pump(const Duration(milliseconds: 160));
        expect(hostState.debugIsResizeBypassActive, isFalse);
      },
    );
  });
}

final class _TestNotifier extends ChangeNotifier {
  void fire() => notifyListeners();
}
