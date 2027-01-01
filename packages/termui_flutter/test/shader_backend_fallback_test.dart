import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:termui_flutter/src/rendering/builtin_shaders.dart';
import 'package:termui_flutter/src/rendering/gpu_atlas_batch.dart';
import 'package:termui_flutter/src/rendering/gpu_frame_watchdog.dart';
import 'package:termui_flutter/src/rendering/impellerc_compiler_io.dart';
import 'package:termui_flutter/src/rendering/impellerc_compiler_stub.dart'
    if (dart.library.io) 'package:termui_flutter/src/rendering/impellerc_compiler_io.dart'
    as gpu_compiler;
import 'package:termui_flutter/src/rendering/shader_backend.dart';
import 'package:termui_flutter/src/rendering/shader_backend_disabled.dart';
import 'package:termui_flutter/src/rendering/shader_backend_factory.dart';
import 'package:termui_flutter/src/rendering/shader_backend_gpu.dart';
import 'package:termui_flutter/src/rendering/shader_controller.dart';
import 'package:termui_flutter/src/rendering/shader_host.dart';
import 'package:termui_flutter/src/rendering/shader_spec.dart';

final class _RecordingReleasableDirectBackend
    implements DirectTerminalShaderBackend, PaneReleasableShaderBackend {
  final List<({String paneKey, bool fallbackOnly})> releasedPanes =
      <({String paneKey, bool fallbackOnly})>[];
  bool disposed = false;
  ui.Image? syncImage;
  ui.Image? asyncImage;
  ui.Image? directImage;
  Completer<ui.Image?>? pendingAsyncCompleter;
  int directRenderCount = 0;

  @override
  ShaderBackendKind get kind => ShaderBackendKind.flutterGpu;

  @override
  bool get supportsCustomGlsl => true;

  @override
  bool get supportsSyncBackground => true;

  @override
  bool get supportsDirectTerminalRender => true;

  @override
  Future<CompiledShaderHandle> compile(
    String id,
    String shadertoyGlsl, {
    bool usesPrevFrame = false,
  }) async => _StubHandle(id: id, usesPrevFrame: usesPrevFrame);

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
    directRenderCount++;
    return directImage?.clone();
  }

  @override
  ui.Image? renderBackgroundSync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) => syncImage?.clone();

  @override
  Future<ui.Image?> renderPassesAsync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? inputImage,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) async {
    final pending = pendingAsyncCompleter;
    if (pending != null) {
      pendingAsyncCompleter = null;
      return pending.future;
    }
    return asyncImage?.clone();
  }

  @override
  void releasePane(String paneKey, {bool fallbackOnly = false}) {
    releasedPanes.add((paneKey: paneKey, fallbackOnly: fallbackOnly));
  }

  @override
  void dispose() {
    disposed = true;
    syncImage?.dispose();
    syncImage = null;
    asyncImage?.dispose();
    asyncImage = null;
    directImage?.dispose();
    directImage = null;
  }
}

final class _StubHandle implements CompiledShaderHandle {
  @override
  final String id;

  @override
  final bool usesPrevFrame;

  _StubHandle({required this.id, required this.usesPrevFrame});

  @override
  void dispose() {}
}

final class _FakeGpuBackend implements TerminalShaderBackend {
  bool disposed = false;

  @override
  ShaderBackendKind get kind => ShaderBackendKind.flutterGpu;

  @override
  bool get supportsCustomGlsl => true;

  @override
  bool get supportsSyncBackground => true;

  @override
  Future<CompiledShaderHandle> compile(
    String id,
    String shadertoyGlsl, {
    bool usesPrevFrame = false,
  }) => throw UnimplementedError();

  @override
  Future<void> reload(CompiledShaderHandle handle, String shadertoyGlsl) =>
      throw UnimplementedError();

  @override
  ui.Image? renderBackgroundSync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) => null;

  @override
  Future<ui.Image?> renderPassesAsync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? inputImage,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) => Future<ui.Image?>.value();

  @override
  void dispose() {
    disposed = true;
  }
}

Future<ui.Image> _createSoftwareImage({int width = 4, int height = 4}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

void main() {
  group('createTerminalShaderBackend fallback and override selection', () {
    test('selects DisabledShaderBackend under flutter test software rendering '
        'with zero exceptions', () {
      final backend = createTerminalShaderBackend();
      expect(backend, isA<DisabledShaderBackend>());
      expect(backend.kind, ShaderBackendKind.disabled);
      expect(backend.supportsCustomGlsl, isFalse);
      expect(backend.supportsSyncBackground, isFalse);
      backend.dispose();
    });

    test('honors disabled and webGl2 overrides on native VM without invoking '
        'desktopGpuFactory', () {
      var desktopCalled = false;
      var webCalled = false;

      final disabled = createTerminalShaderBackend(
        override: ShaderBackendKind.disabled,
        desktopGpuFactory: () {
          desktopCalled = true;
          return _FakeGpuBackend();
        },
        webGl2Factory: () {
          webCalled = true;
          return _FakeGpuBackend();
        },
      );
      expect(disabled, isA<DisabledShaderBackend>());
      expect(disabled.kind, ShaderBackendKind.disabled);
      expect(desktopCalled, isFalse);
      expect(webCalled, isFalse);

      final webOnVm = createTerminalShaderBackend(
        override: ShaderBackendKind.webGl2,
        desktopGpuFactory: () {
          desktopCalled = true;
          return _FakeGpuBackend();
        },
      );
      expect(webOnVm, isA<DisabledShaderBackend>());
      expect(webOnVm.kind, ShaderBackendKind.disabled);
      expect(desktopCalled, isFalse);
    });

    test('returns desktop GPU backend when desktopGpuFactory succeeds for null '
        'and flutterGpu overrides', () {
      final defaultSelected = createTerminalShaderBackend(
        desktopGpuFactory: _FakeGpuBackend.new,
      );
      expect(defaultSelected, isA<_FakeGpuBackend>());
      expect(defaultSelected.kind, ShaderBackendKind.flutterGpu);
      defaultSelected.dispose();

      final forcedGpu = createTerminalShaderBackend(
        override: ShaderBackendKind.flutterGpu,
        desktopGpuFactory: _FakeGpuBackend.new,
      );
      expect(forcedGpu, isA<_FakeGpuBackend>());
      expect(forcedGpu.kind, ShaderBackendKind.flutterGpu);
      forcedGpu.dispose();
    });

    test('falls back cleanly to DisabledShaderBackend when desktopGpuFactory '
        'returns null or throws', () {
      final nullFallback = createTerminalShaderBackend(
        desktopGpuFactory: () => null,
      );
      expect(nullFallback, isA<DisabledShaderBackend>());

      final nullForcedFallback = createTerminalShaderBackend(
        override: ShaderBackendKind.flutterGpu,
        desktopGpuFactory: () => null,
      );
      expect(nullForcedFallback, isA<DisabledShaderBackend>());

      final unsupportedFallback = createTerminalShaderBackend(
        desktopGpuFactory: () => throw UnsupportedError('Skia desktop'),
      );
      expect(unsupportedFallback, isA<DisabledShaderBackend>());

      final stateErrorFallback = createTerminalShaderBackend(
        override: ShaderBackendKind.flutterGpu,
        desktopGpuFactory: () => throw StateError('No Impeller context'),
      );
      expect(stateErrorFallback, isA<DisabledShaderBackend>());
    });
  });

  group('DisabledShaderBackend lifecycle and disposal safety', () {
    test(
      'compiles lightweight handles, treats reload as no-op, and returns null '
      'from sync and async render paths without touching ImageFilter.shader',
      () async {
        const backend = DisabledShaderBackend();
        expect(backend.kind, ShaderBackendKind.disabled);
        expect(backend.supportsCustomGlsl, isFalse);
        expect(backend.supportsSyncBackground, isFalse);

        final bgHandle = await backend.compile(
          'bg_wave',
          BuiltinShaders.wallpaperWaveGlsl,
        );
        expect(bgHandle.id, 'bg_wave');
        expect(bgHandle.usesPrevFrame, isFalse);

        final fgHandle = await backend.compile(
          'fg_phosphor',
          BuiltinShaders.phosphorGlowGlsl,
          usesPrevFrame: true,
        );
        expect(fgHandle.id, 'fg_phosphor');
        expect(fgHandle.usesPrevFrame, isTrue);

        // Reload is a safe no-op even if given broken GLSL.
        await expectLater(
          backend.reload(bgHandle, 'not valid glsl {{{'),
          completes,
        );

        final uniforms = TerminalShaderUniforms(width: 640, height: 480);
        final inputImage = await _createSoftwareImage();
        final wallpaperImage = await _createSoftwareImage();
        try {
          final syncResult = backend.renderBackgroundSync(
            passes: <ShaderPassInvocation>[
              (handle: bgHandle, uniforms: uniforms, prevFrameKey: null),
            ],
            physicalSize: const ui.Size(640, 480),
            wallpaperImage: wallpaperImage,
          );
          expect(syncResult, isNull);

          final asyncResult = await backend.renderPassesAsync(
            passes: <ShaderPassInvocation>[
              (
                handle: fgHandle,
                uniforms: uniforms,
                prevFrameKey: 'pane_0:fg_phosphor',
              ),
            ],
            physicalSize: const ui.Size(640, 480),
            inputImage: inputImage,
            wallpaperImage: wallpaperImage,
          );
          expect(asyncResult, isNull);
        } finally {
          inputImage.dispose();
          wallpaperImage.dispose();
        }

        bgHandle.dispose();
        fgHandle.dispose();
        backend.dispose();
      },
    );

    test(
      'dispose is idempotent on both backend and compiled handles',
      () async {
        const backend = DisabledShaderBackend();
        final handle = await backend.compile(
          'scanline',
          BuiltinShaders.scanlineOverlayGlsl,
        );

        handle.dispose();
        handle.dispose();
        backend.dispose();
        backend.dispose();

        // Operations after repeated disposal remain safe no-ops.
        final postDisposeHandle = await backend.compile(
          'after_dispose',
          BuiltinShaders.crtLottesGlsl,
          usesPrevFrame: true,
        );
        expect(postDisposeHandle.id, 'after_dispose');
        expect(postDisposeHandle.usesPrevFrame, isTrue);
        await backend.reload(postDisposeHandle, BuiltinShaders.cursorGlowGlsl);
        expect(
          backend.renderBackgroundSync(
            passes: <ShaderPassInvocation>[
              (
                handle: postDisposeHandle,
                uniforms: TerminalShaderUniforms(width: 320, height: 240),
                prevFrameKey: null,
              ),
            ],
            physicalSize: const ui.Size(320, 240),
          ),
          isNull,
        );
        expect(
          await backend.renderPassesAsync(
            passes: <ShaderPassInvocation>[
              (
                handle: postDisposeHandle,
                uniforms: TerminalShaderUniforms(width: 320, height: 240),
                prevFrameKey: null,
              ),
            ],
            physicalSize: const ui.Size(320, 240),
          ),
          isNull,
        );
        postDisposeHandle.dispose();
      },
    );
  });

  group('ImpellercCompiler path memoization and resetCache', () {
    test(
      'memoizes resolved hit until resetCache is called after file removal',
      () {
        final tempDir = Directory.systemTemp.createTempSync(
          'termui_impellerc_memo_hit_',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final fakeBin = File(
          '${tempDir.path}${Platform.pathSeparator}impellerc_fake',
        )..writeAsStringSync('stub');

        final compiler = ImpellercCompiler(
          impellercPathOverride: fakeBin.path,
          environment: const <String, String>{},
          resolvedExecutablePath: '',
          fallbackSdkRoots: const <String>[],
        );

        expect(compiler.resolveImpellercPath(), fakeBin.path);
        expect(compiler.isAvailable, isTrue);

        // Removing the file on disk does not invalidate the memoized hit.
        fakeBin.deleteSync();
        expect(compiler.resolveImpellercPath(), fakeBin.path);
        expect(compiler.isAvailable, isTrue);

        // Resetting the cache forces a fresh probe and observes the removal.
        compiler.resetCache();
        expect(compiler.resolveImpellercPath(), isNull);
        expect(compiler.isAvailable, isFalse);
      },
    );

    test('memoizes miss until resetCache is called after file creation', () {
      final tempDir = Directory.systemTemp.createTempSync(
        'termui_impellerc_memo_miss_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final fakeBin = File(
        '${tempDir.path}${Platform.pathSeparator}impellerc_late',
      );

      final compiler = ImpellercCompiler(
        impellercPathOverride: fakeBin.path,
        environment: const <String, String>{},
        resolvedExecutablePath: '',
        fallbackSdkRoots: const <String>[],
      );

      expect(compiler.resolveImpellercPath(), isNull);
      expect(compiler.isAvailable, isFalse);

      // Creating the binary on disk does not invalidate the memoized miss.
      fakeBin.writeAsStringSync('stub');
      expect(compiler.resolveImpellercPath(), isNull);
      expect(compiler.isAvailable, isFalse);

      // Resetting the cache allows the new binary to be discovered.
      compiler.resetCache();
      expect(compiler.resolveImpellercPath(), fakeBin.path);
      expect(compiler.isAvailable, isTrue);
    });
  });

  group('GpuPaneSurfacePool', () {
    test('keeps 1 surface across 50 resize steps and invokes onResize', () {
      var createCalls = 0;
      final resizes = <(String, int, int)>[];
      final pool = GpuPaneSurfacePool<String>(
        maxEntries: 8,
        onResize: (surface, w, h) => resizes.add((surface, w, h)),
      );

      final initial = pool.obtain(
        'pane_0',
        800,
        600,
        (w, h) => 'surface_${++createCalls}',
      );
      expect(initial, 'surface_1');
      expect(pool.surfaceCount, 1);
      expect(resizes, isEmpty);

      // Re-obtaining unchanged dimensions does not trigger resize.
      expect(
        pool.obtain('pane_0', 800, 600, (w, h) => 'surface_${++createCalls}'),
        initial,
      );
      expect(resizes, isEmpty);

      // 50 consecutive drag-resize steps reuse the single surface in place.
      for (var step = 1; step <= 50; step++) {
        final s = pool.obtain(
          'pane_0',
          800 + step * 4,
          600 + step * 2,
          (w, h) => 'surface_${++createCalls}',
        );
        expect(s, initial);
      }
      expect(createCalls, 1);
      expect(pool.surfaceCount, 1);
      expect(resizes, hasLength(50));
      expect(resizes.last, ('surface_1', 1000, 700));
    });

    test('retains 4 split panes simultaneously and LRU-evicts past cap', () {
      final evicted = <String>[];
      final resizes = <(String, int, int)>[];
      var createCalls = 0;
      final pool = GpuPaneSurfacePool<String>(
        maxEntries: 4,
        onResize: (s, w, h) => resizes.add((s, w, h)),
        onEvict: evicted.add,
      );

      final s0 = pool.obtain('p0', 400, 300, (w, h) => 's${++createCalls}');
      final s1 = pool.obtain('p1', 400, 300, (w, h) => 's${++createCalls}');
      final s2 = pool.obtain('p2', 500, 400, (w, h) => 's${++createCalls}');
      final s3 = pool.obtain('p3', 600, 400, (w, h) => 's${++createCalls}');
      expect(pool.surfaceCount, 4);
      expect(pool.surfaces.toList(), <String>[s0, s1, s2, s3]);
      expect(evicted, isEmpty);

      // Resizing p2 touches only p2 and refreshes its LRU position.
      expect(pool.obtain('p2', 520, 420, (w, h) => 's${++createCalls}'), s2);
      expect(resizes, <(String, int, int)>[(s2, 520, 420)]);

      // Touch p0 so p1 becomes the least-recently-used pane.
      expect(pool.obtain('p0', 400, 300, (w, h) => 's${++createCalls}'), s0);

      // Adding a 5th pane evicts p1 (the LRU entry).
      final s4 = pool.obtain('p4', 800, 600, (w, h) => 's${++createCalls}');
      expect(pool.surfaceCount, 4);
      expect(evicted, <String>[s1]);
      expect(pool.surfaces, contains(s4));

      pool.remove('p4');
      expect(evicted, <String>[s1, s4]);
      expect(pool.surfaceCount, 3);

      pool.clear();
      expect(pool.surfaceCount, 0);
      expect(evicted, hasLength(5));
    });
  });

  group('GpuPaneTextureRingPool', () {
    test('cycles 3-slot ring round-robin and replaces on resize', () {
      final evicted = <String>[];
      var allocId = 0;
      String create(int w, int h) => 'tex_${++allocId}_${w}x$h';
      final pool = GpuPaneTextureRingPool<String>(
        maxEntries: 8,
        ringLength: 3,
        onEvict: evicted.add,
      );

      final t0 = pool.acquireNext('pane_a', 800, 600, create);
      final t1 = pool.acquireNext('pane_a', 800, 600, create);
      final t2 = pool.acquireNext('pane_a', 800, 600, create);
      expect(pool.paneCount, 1);
      expect(pool.totalTextureCount, 3);
      expect(allocId, 3);
      expect(<String>{t0, t1, t2}, hasLength(3));

      // Second cycle reuses the exact same 3 textures in round-robin order.
      expect(pool.acquireNext('pane_a', 800, 600, create), t0);
      expect(pool.acquireNext('pane_a', 800, 600, create), t1);
      expect(pool.acquireNext('pane_a', 800, 600, create), t2);
      expect(allocId, 3);
      expect(evicted, isEmpty);

      // Resizing evicts all 3 prior textures and allocates 3 fresh ones.
      final r0 = pool.acquireNext('pane_a', 1024, 768, create);
      expect(evicted, <String>[t0, t1, t2]);
      expect(pool.paneCount, 1);
      expect(pool.totalTextureCount, 3);
      expect(allocId, 6);
      expect(r0, 'tex_4_1024x768');
    });

    test(
      'isolates multiple panes, LRU-evicts past cap, and validates ringLength',
      () {
        expect(
          () => GpuPaneTextureRingPool<String>(ringLength: 0),
          throwsRangeError,
        );

        final evicted = <String>[];
        var allocId = 0;
        String create(int w, int h) => 'ring_${++allocId}';
        final pool = GpuPaneTextureRingPool<String>(
          maxEntries: 2,
          ringLength: 3,
          onEvict: evicted.add,
        );

        pool.acquireNext('p0', 300, 200, create);
        pool.acquireNext('p1', 400, 300, create);
        expect(pool.paneCount, 2);
        expect(pool.totalTextureCount, 6);

        // Touch p0 so p1 is evicted when p2 is inserted.
        pool.acquireNext('p0', 300, 200, create);
        pool.acquireNext('p2', 500, 400, create);
        expect(pool.paneCount, 2);
        expect(pool.totalTextureCount, 6);
        expect(evicted, <String>['ring_4', 'ring_5', 'ring_6']);

        pool.remove('p2');
        expect(pool.paneCount, 1);
        expect(pool.totalTextureCount, 3);

        pool.clear();
        expect(pool.paneCount, 0);
        expect(pool.totalTextureCount, 0);
        expect(evicted, hasLength(9));
      },
    );
  });

  group('GpuPaneTexturePool', () {
    test('retains 1 texture per pane across resizes and LRU-evicts', () {
      final evicted = <String>[];
      var allocId = 0;
      String create(int w, int h) => 'ptex_${++allocId}_${w}x$h';
      final pool = GpuPaneTexturePool<String>(
        maxEntries: 2,
        onEvict: evicted.add,
      );

      final a1 = pool.obtain('p0', 640, 480, create);
      expect(pool.obtain('p0', 640, 480, create), a1);
      expect(pool.textureCount, 1);
      expect(allocId, 1);

      // Resizing replaces p0's texture and evicts the old one.
      final a2 = pool.obtain('p0', 800, 600, create);
      expect(a2, isNot(a1));
      expect(pool.textureCount, 1);
      expect(evicted, <String>[a1]);

      final b1 = pool.obtain('p1', 320, 240, create);
      expect(pool.textureCount, 2);
      // Touch p0 so p1 is LRU and gets evicted when p2 is added.
      expect(pool.obtain('p0', 800, 600, create), a2);
      final c1 = pool.obtain('p2', 500, 500, create);
      expect(pool.textureCount, 2);
      expect(evicted, <String>[a1, b1]);
      expect(c1, 'ptex_4_500x500');

      pool.remove('p2');
      expect(pool.textureCount, 1);
      // take() detaches without firing onEvict.
      expect(pool.take('missing'), isNull);
      expect(pool.take('p0'), a2);
      expect(pool.textureCount, 0);
      expect(evicted, <String>[a1, b1, c1]);
      pool.clear();
      expect(pool.textureCount, 0);
      expect(evicted, <String>[a1, b1, c1]);
    });
  });

  group('GpuInFlightFrameGate', () {
    test(
      'enforces per-pane backpressure, priming bypass, multi-pane isolation, '
      'token-safe stale-frame expiry, and reset',
      () {
        var nowUs = 0;
        final gate = GpuInFlightFrameGate(
          maxFramesInFlight: 2,
          staleTimeout: const Duration(seconds: 1),
          nowUs: () => nowUs,
        );

        // First two frames on paneA acquire monotonic tokens.
        final t1 = gate.tryAcquire('paneA', bypassForPriming: false);
        expect(t1, isNotNull);
        nowUs = 100_000;
        final t2 = gate.tryAcquire('paneA', bypassForPriming: false);
        expect(t2, isNotNull);
        expect(t2, greaterThan(t1!));
        expect(gate.totalInFlight, 2);
        expect(gate.inFlightFor('paneA'), 2);
        expect(gate.totalSkips, 0);

        // Third non-priming frame on paneA is backpressure-skipped.
        expect(gate.tryAcquire('paneA', bypassForPriming: false), isNull);
        expect(gate.totalSkips, 1);
        expect(gate.totalInFlight, 2);

        // Priming bypass always succeeds without incrementing totalSkips.
        final t3 = gate.tryAcquire('paneA', bypassForPriming: true);
        expect(t3, isNotNull);
        expect(gate.totalSkips, 1);
        expect(gate.inFlightFor('paneA'), 3);

        // Multi-pane isolation: saturating paneA does not block paneB.
        final tb1 = gate.tryAcquire('paneB', bypassForPriming: false);
        expect(tb1, isNotNull);
        expect(gate.inFlightFor('paneB'), 1);
        expect(gate.totalInFlight, 4);

        // Recording completion releases the exact token and updates latency.
        gate.recordCompletion('paneA', t1, 420);
        expect(gate.lastCompletionUs, 420);
        expect(gate.inFlightFor('paneA'), 2);

        // Duplicate completion for an already-completed token is a safe no-op.
        gate.recordCompletion('paneA', t1, 999);
        expect(gate.lastCompletionUs, 420);
        expect(gate.inFlightFor('paneA'), 2);

        // release() frees a slot without altering lastCompletionUs.
        expect(gate.release('paneA', t2!), isTrue);
        expect(gate.lastCompletionUs, 420);
        expect(gate.inFlightFor('paneA'), 1);

        // Now paneA has headroom (< 2) and can acquire again.
        nowUs = 200_000;
        final t4 = gate.tryAcquire('paneA', bypassForPriming: false);
        expect(t4, isNotNull);
        expect(gate.inFlightFor('paneA'), 2);

        // Stale-frame expiry: at t = 1_100_000 (1s after t = 100_000), t3
        // expires while t4 (at t = 200_000) stays active.
        nowUs = 1_100_000;
        expect(gate.inFlightFor('paneA'), 1);
        final t5 = gate.tryAcquire('paneA', bypassForPriming: false);
        expect(t5, isNotNull);
        expect(gate.inFlightFor('paneA'), 2);

        // A late GPU completion callback for expired token t3 must NOT evict
        // active tokens t4 or t5.
        gate.recordCompletion('paneA', t3!, 777);
        expect(gate.inFlightFor('paneA'), 2);
        expect(gate.lastCompletionUs, 420);

        // removePane() clears remaining slots for a disposed/evicted pane.
        gate.removePane('paneB');
        expect(gate.inFlightFor('paneB'), 0);

        // Advancing past all timestamps expires every stale frame.
        nowUs = 3_000_000;
        expect(gate.totalInFlight, 0);

        // reset() clears skips, completion latency, and active counts.
        gate.tryAcquire('paneA', bypassForPriming: false);
        gate.reset();
        expect(gate.totalInFlight, 0);
        expect(gate.totalSkips, 0);
        expect(gate.lastCompletionUs, 0);
      },
    );
  });

  group('GpuFrameBumpAllocator oversized block trimming', () {
    test('keeps oversized allocations isolated from same-frame normal allocations and trims on wrap', () {
      var createdNormal = 0;
      var createdOversized = 0;
      final allocator = GpuFrameBumpAllocator<String>(
        framesInFlight: 3,
        blockSizeBytes: 1024,
      );

      String createBlock(int cap) {
        if (cap > 1024) {
          return 'oversized_${++createdOversized}_$cap';
        }
        return 'normal_${++createdNormal}_$cap';
      }

      // Case (a): Oversized allocation first on an empty bucket must NOT be
      // reused by the subsequent normal allocation in the same frame.
      final oversizedFirst = allocator.allocate(
        byteLength: 4096,
        alignment: 64,
        createBlock: createBlock,
      );
      final normalAfterOversized = allocator.allocate(
        byteLength: 256,
        alignment: 64,
        createBlock: createBlock,
      );
      expect(oversizedFirst.buffer, 'oversized_1_4096');
      expect(normalAfterOversized.buffer, 'normal_1_1024');
      expect(normalAfterOversized.buffer, isNot(oversizedFirst.buffer));
      expect(allocator.totalBlockCount, 2);

      // Case (b): Overflowing normal_1 after an oversized allocation must
      // allocate normal_2 instead of stepping onto oversized_1.
      final oversizedSecond = allocator.allocate(
        byteLength: 8192,
        alignment: 64,
        createBlock: createBlock,
      );
      final normalOverflow = allocator.allocate(
        byteLength: 900,
        alignment: 64,
        createBlock: createBlock,
      );
      expect(oversizedSecond.buffer, 'oversized_2_8192');
      expect(normalOverflow.buffer, 'normal_2_1024');
      expect(allocator.totalBlockCount, 4);

      // Advancing to buckets 1 and 2 keeps bucket 0's oversized blocks alive
      // while bucket 0 is still potentially in flight on the GPU.
      allocator.advanceFrame(); // bucket 1
      expect(allocator.totalBlockCount, 4);
      allocator.advanceFrame(); // bucket 2
      expect(allocator.totalBlockCount, 4);

      // Wrapping back to bucket 0 trims both oversized blocks and keeps normal_1 & normal_2.
      allocator.advanceFrame(); // bucket 0 wrap
      expect(allocator.frameCursor, 0);
      expect(allocator.totalBlockCount, 2);

      // Next normal allocation reuses normal_1 without allocating a new block.
      final reused = allocator.allocate(
        byteLength: 256,
        alignment: 64,
        createBlock: createBlock,
      );
      expect(reused.buffer, 'normal_1_1024');
      expect(createdNormal, 2);
      expect(createdOversized, 2);
    });
  });

  group('H5 proof: ui.Image disposal during async toByteData readback', () {
    test('disposing wallpaperImage during first await causes uncloned second toByteData to throw while upfront clone() succeeds', () async {
      // Exact sequence in WebGl2ShaderBackend.renderPassesAsync:
      // 1. await _readImageRgba(inputImage)
      // 2. (caller disposes wallpaperImage while first await is in flight)
      // 3. await _readImageRgba(wallpaperImage)
      final inputImg = await _createSoftwareImage(width: 8, height: 6);
      final wallpaperImg = await _createSoftwareImage(width: 8, height: 6);
      addTearDown(inputImg.dispose);

      final firstRead = inputImg.toByteData(format: ui.ImageByteFormat.rawRgba);
      // Simulate caller disposing wallpaperImage while first readback is in flight.
      wallpaperImg.dispose();
      await firstRead;

      Object? secondReadError;
      try {
        await wallpaperImg.toByteData(format: ui.ImageByteFormat.rawRgba);
      } on Object catch (error) {
        secondReadError = error;
      }
      expect(
        secondReadError,
        isNotNull,
        reason:
            'Uncloned wallpaperImage disposed during first await must throw '
            'when toByteData() is called on it afterwards.',
      );
      // Verify exact error is from disposed ui.Image.
      expect(secondReadError, isA<AssertionError>());

      // With readImageRgbaSafely started synchronously before any await,
      // both images are cloned upfront so caller disposal mid-readback
      // cannot break pixel readback or post-await width/height lookup.
      final srcInput = await _createSoftwareImage(width: 8, height: 6);
      final srcWallpaper = await _createSoftwareImage(width: 8, height: 6);
      final f1 = readImageRgbaSafely(srcInput);
      final f2 = readImageRgbaSafely(srcWallpaper);
      srcInput.dispose();
      srcWallpaper.dispose();
      final p1 = await f1;
      final p2 = await f2;
      expect(p1, isNotNull);
      expect(p2, isNotNull);
      expect(p1!.width, 8);
      expect(p1.height, 6);
      expect(p1.bytes.lengthInBytes, 8 * 6 * 4);
      expect(p2!.width, 8);
      expect(p2.height, 6);
      expect(p2.bytes.lengthInBytes, 8 * 6 * 4);

      // Already-disposed ui.Image returns null cleanly instead of throwing.
      final alreadyDisposed = await _createSoftwareImage(width: 4, height: 4);
      alreadyDisposed.dispose();
      expect(await readImageRgbaSafely(alreadyDisposed), isNull);
      expect(await readImageRgbaSafely(null), isNull);
    });
  });

  group('FlutterGpuShaderBackend post-await disposal guards', () {
    test('M3a: FlutterGpuShaderBackend.compile throws StateError if backend is disposed while compiling', () async {
      final tempCache = Directory.systemTemp.createTempSync(
        'termui_m3_compile_cache_',
      );
      addTearDown(() => tempCache.deleteSync(recursive: true));

      final compiler = gpu_compiler.ImpellercCompiler(
        cacheDirectoryPath: tempCache.path,
      );
      final backend = FlutterGpuShaderBackend.tryCreate(compiler: compiler);
      if (backend == null || !compiler.isAvailable) {
        // Software flutter_tester without --enable-impeller --enable-flutter-gpu.
        return;
      }
      addTearDown(backend.dispose);

      final compileFuture = backend.compile(
        'm3_disposed_compile',
        BuiltinShaders.scanlineOverlayGlsl,
      );
      // Dispose backend while _compiler.compile(...) subprocess is in flight.
      backend.dispose();

      await expectLater(
        compileFuture,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('disposed'),
          ),
        ),
      );
    });

    test('M3b: FlutterGpuShaderBackend.reload throws StateError if handle or backend is disposed while compiling', () async {
      final tempCache = Directory.systemTemp.createTempSync(
        'termui_m3_reload_cache_',
      );
      addTearDown(() => tempCache.deleteSync(recursive: true));

      final compiler = gpu_compiler.ImpellercCompiler(
        cacheDirectoryPath: tempCache.path,
      );
      final backend = FlutterGpuShaderBackend.tryCreate(compiler: compiler);
      if (backend == null || !compiler.isAvailable) {
        return;
      }
      addTearDown(backend.dispose);

      final handle1 = await backend.compile(
        'm3_reload_handle',
        BuiltinShaders.scanlineOverlayGlsl,
      );
      final reloadDisposedHandle = backend.reload(
        handle1,
        BuiltinShaders.crtLottesGlsl,
      );
      // Dispose handle while reload's _compiler.compile(...) is in flight.
      handle1.dispose();

      await expectLater(
        reloadDisposedHandle,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('disposed'),
          ),
        ),
      );

      final handle2 = await backend.compile(
        'm3_reload_backend',
        BuiltinShaders.scanlineOverlayGlsl,
      );
      final reloadDisposedBackend = backend.reload(
        handle2,
        BuiltinShaders.wallpaperWaveGlsl,
      );
      // Dispose backend while reload's _compiler.compile(...) is in flight.
      backend.dispose();

      await expectLater(
        reloadDisposedBackend,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('disposed'),
          ),
        ),
      );
    });
  });

  group('FlutterGpuShaderBackend texture ring bounds', () {
    test('defaultUseTextureRingSurface defaults to true', () {
      expect(FlutterGpuShaderBackend.defaultUseTextureRingSurface, isTrue);
    });

    test('defaultUsePixelUploadForImages enables pixel upload on Windows and Linux', () {
      for (final platform in TargetPlatform.values) {
        final expected =
            platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux;
        expect(
          defaultUsePixelUploadForPlatform(platform),
          expected,
          reason: 'defaultUsePixelUploadForPlatform($platform)',
        );
        expect(
          FlutterGpuShaderBackend.defaultUsePixelUploadForImages(platform),
          expected,
          reason: 'defaultUsePixelUploadForImages($platform)',
        );
      }
    });

    test('default FlutterGpuShaderBackend enforces pixel-upload priming on Windows and Linux', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final tempCache = Directory.systemTemp.createTempSync(
        'termui_gpu_pixel_upload_default_',
      );
      addTearDown(() => tempCache.deleteSync(recursive: true));

      final compiler = gpu_compiler.ImpellercCompiler(
        cacheDirectoryPath: tempCache.path,
      );
      if (!compiler.isAvailable) {
        markTestSkipped('impellerc is unavailable');
        return;
      }
      final probe = FlutterGpuShaderBackend.tryCreate(compiler: compiler);
      if (probe == null) {
        markTestSkipped('Requires --enable-impeller --enable-flutter-gpu');
        return;
      }
      probe.dispose();

      final atlas1 = await _createSoftwareImage(width: 16, height: 16);
      final atlas2 = await _createSoftwareImage(width: 16, height: 16);
      addTearDown(atlas1.dispose);
      addTearDown(atlas2.dispose);

      final instanceData = Float32List.fromList(<double>[
        0.0, 0.0, 32.0, 32.0, // dstRect
        0.0, 0.0, 1.0, 1.0, // uvRect
        0.2, 0.6, 0.4, 1.0, // color (RGBA)
        0.0, 0.0, GpuAtlasQuadBatch.modeSolid, 0.0, // extra
      ]);
      final batch = GpuAtlasQuadBatch(
        instanceData: instanceData,
        instanceCount: 1,
        bgEndInstanceIndex: 1,
        italicStartInstanceIndex: 1,
        kittyInsertInstanceIndex: 1,
        generation: 1,
        defaultBackgroundArgb: 0xFF339966,
        kittyQuads: const <GpuKittyQuad>[],
        hasCanvasOnlyContent: false,
        paneKey: 'pane-pixel-upload-default',
      );

      final hostPlatform = defaultTargetPlatform;
      final platformsToTest = <TargetPlatform>[
        TargetPlatform.linux,
        TargetPlatform.windows,
        if (hostPlatform != TargetPlatform.linux &&
            hostPlatform != TargetPlatform.windows)
          hostPlatform,
      ];

      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      try {
        for (final platform in platformsToTest) {
          debugDefaultTargetPlatformOverride = platform;
          final backend = FlutterGpuShaderBackend.tryCreate(compiler: compiler);
          expect(backend, isNotNull, reason: 'tryCreate($platform)');
          addTearDown(backend!.dispose);

          expect(
            await backend.prepareDirectResources(atlasImage: atlas1),
            isTrue,
            reason: 'prepareDirectResources(atlas1) on $platform',
          );

          final unprimedFrame = backend.renderTerminalFrameSync(
            backgroundPasses: const <ShaderPassInvocation>[],
            foregroundPasses: const <ShaderPassInvocation>[],
            physicalSize: const ui.Size(32, 32),
            atlasImage: atlas2,
            batch: batch,
          );
          addTearDown(() => unprimedFrame?.dispose());

          final expectPixelUpload =
              platform == TargetPlatform.windows ||
              platform == TargetPlatform.linux;
          if (expectPixelUpload) {
            expect(
              unprimedFrame,
              isNull,
              reason:
                  'When pixel upload is active by default on $platform, '
                  'unprimed atlases must not fall back to '
                  'gpu.Texture.fromImage.',
            );
            expect(
              await backend.prepareDirectResources(atlasImage: atlas2),
              isTrue,
              reason: 'prepareDirectResources(atlas2) on $platform',
            );
            final primedFrame = backend.renderTerminalFrameSync(
              backgroundPasses: const <ShaderPassInvocation>[],
              foregroundPasses: const <ShaderPassInvocation>[],
              physicalSize: const ui.Size(32, 32),
              atlasImage: atlas2,
              batch: batch,
            );
            addTearDown(() => primedFrame?.dispose());
            expect(
              primedFrame,
              isNotNull,
              reason: 'primed renderTerminalFrameSync on $platform',
            );
          } else {
            expect(
              unprimedFrame,
              isNotNull,
              reason: 'unprimed renderTerminalFrameSync on $platform',
            );
          }
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('default FlutterGpuShaderBackend uses texture ring and bounds backing textures across repeated frames', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final tempCache = Directory.systemTemp.createTempSync(
        'termui_gpu_ring_leak_cache_',
      );
      addTearDown(() => tempCache.deleteSync(recursive: true));

      final compiler = gpu_compiler.ImpellercCompiler(
        cacheDirectoryPath: tempCache.path,
      );
      if (!compiler.isAvailable) {
        markTestSkipped('impellerc is unavailable');
        return;
      }
      final backend = FlutterGpuShaderBackend.tryCreate(compiler: compiler);
      if (backend == null) {
        markTestSkipped('Requires --enable-impeller --enable-flutter-gpu');
        return;
      }
      addTearDown(backend.dispose);

      final handle = await backend.compile(
        'ring_leak_regression',
        BuiltinShaders.wallpaperWaveGlsl,
      );
      addTearDown(handle.dispose);

      ui.Image? lastImage;
      try {
        for (var i = 0; i < 40; i++) {
          final image = await backend.renderPassesAsync(
            passes: <ShaderPassInvocation>[
              (
                handle: handle,
                uniforms: TerminalShaderUniforms(
                  width: 64,
                  height: 64,
                  timeSeconds: i * 0.016,
                  frameIndex: i,
                ),
                prevFrameKey: 'pane-1:bg',
              ),
            ],
            physicalSize: const ui.Size(64, 64),
          );
          expect(image, isNotNull);
          lastImage?.dispose();
          lastImage = image;
        }

        final pixels = await lastImage!.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        expect(pixels, isNotNull);
        expect(pixels!.lengthInBytes, 64 * 64 * 4);
        // Verify rendered output is non-empty (has opaque pixels).
        final bytes = pixels.buffer.asUint8List();
        var hasOpaquePixel = false;
        for (var i = 3; i < bytes.length; i += 4) {
          if (bytes[i] > 0) {
            hasOpaquePixel = true;
            break;
          }
        }
        expect(hasOpaquePixel, isTrue);
      } finally {
        lastImage?.dispose();
      }

      final diag = backend.readDiagnostics();
      expect(diag.surfaceCount, 1);
      expect(diag.backingTextureCount, 3);
    });

    test('direct terminal sync render bounds backing textures to 3 across repeated frames', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final tempCache = Directory.systemTemp.createTempSync(
        'termui_gpu_direct_ring_cache_',
      );
      addTearDown(() => tempCache.deleteSync(recursive: true));

      final compiler = gpu_compiler.ImpellercCompiler(
        cacheDirectoryPath: tempCache.path,
      );
      if (!compiler.isAvailable) {
        markTestSkipped('impellerc is unavailable');
        return;
      }
      final backend = FlutterGpuShaderBackend.tryCreate(compiler: compiler);
      if (backend == null) {
        markTestSkipped('Requires --enable-impeller --enable-flutter-gpu');
        return;
      }
      addTearDown(backend.dispose);

      final atlasImage = await _createSoftwareImage(width: 16, height: 16);
      addTearDown(atlasImage.dispose);
      final ready = await backend.prepareDirectResources(
        atlasImage: atlasImage,
      );
      expect(ready, isTrue);

      // One solid background quad filling the 64x64 viewport.
      final instanceData = Float32List.fromList(<double>[
        0.0, 0.0, 64.0, 64.0, // dstRect
        0.0, 0.0, 1.0, 1.0, // uvRect
        0.2, 0.4, 0.8, 1.0, // color (RGBA)
        0.0, 0.0, GpuAtlasQuadBatch.modeSolid, 0.0, // extra
      ]);
      final batch = GpuAtlasQuadBatch(
        instanceData: instanceData,
        instanceCount: 1,
        bgEndInstanceIndex: 1,
        italicStartInstanceIndex: 1,
        kittyInsertInstanceIndex: 1,
        generation: 1,
        defaultBackgroundArgb: 0xFF3366CC,
        kittyQuads: const <GpuKittyQuad>[],
        hasCanvasOnlyContent: false,
        paneKey: 'pane-direct',
      );

      ui.Image? lastImage;
      var renderedFrames = 0;
      final deadline = Stopwatch()..start();
      try {
        for (var i = 0; i < 40; i++) {
          deadline.reset();
          while (backend.readDiagnostics().inFlightFrames >= 2 &&
              deadline.elapsed < const Duration(seconds: 5)) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
          expect(
            backend.readDiagnostics().inFlightFrames,
            lessThan(2),
            reason: 'Timed out waiting for GPU completion before frame $i',
          );
          final image = backend.renderTerminalFrameSync(
            backgroundPasses: const <ShaderPassInvocation>[],
            foregroundPasses: const <ShaderPassInvocation>[],
            physicalSize: const ui.Size(64, 64),
            atlasImage: atlasImage,
            batch: batch,
          );
          expect(image, isNotNull);
          renderedFrames++;
          lastImage?.dispose();
          lastImage = image;
        }

        expect(renderedFrames, 40);
        expect(lastImage, isNotNull);
        final pixels = await lastImage!.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        expect(pixels, isNotNull);
        expect(pixels!.lengthInBytes, 64 * 64 * 4);
        // Verify rendered solid quad matches premultiplied RGBA (0.2, 0.4, 0.8, 1.0).
        expect(pixels.getUint8(0), closeTo(51, 2));
        expect(pixels.getUint8(1), closeTo(102, 2));
        expect(pixels.getUint8(2), closeTo(204, 2));
        expect(pixels.getUint8(3), 255);
      } finally {
        lastImage?.dispose();
      }

      final diag = backend.readDiagnostics();
      expect(diag.surfaceCount, 1);
      expect(diag.backingTextureCount, 3);
    });

    test('direct terminal sync render composites background shader cleanly and '
        'takeDirectBackgroundSnapshot detaches pure background texture', () async {
      final tempCache = Directory.systemTemp.createTempSync(
        'termui_gpu_direct_bg_snap_',
      );
      addTearDown(() => tempCache.deleteSync(recursive: true));

      final compiler = gpu_compiler.ImpellercCompiler(
        cacheDirectoryPath: tempCache.path,
      );
      if (!compiler.isAvailable) {
        markTestSkipped('impellerc is unavailable');
        return;
      }
      final backend = FlutterGpuShaderBackend.tryCreate(compiler: compiler);
      if (backend == null) {
        markTestSkipped('Requires --enable-impeller --enable-flutter-gpu');
        return;
      }
      addTearDown(backend.dispose);

      final atlasImage = await _createSoftwareImage(width: 16, height: 16);
      addTearDown(atlasImage.dispose);
      expect(
        await backend.prepareDirectResources(atlasImage: atlasImage),
        isTrue,
      );

      const magentaBgGlsl = '''
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = vec4(0.85, 0.1, 0.4, 1.0);
}
''';
      final bgHandle = await backend.compile('bg:magenta', magentaBgGlsl);
      addTearDown(bgHandle.dispose);

      // Translucent solid terminal quad (premultiplied RGBA 0.0, 0.2, 0.4, 0.5)
      // over the magenta background shader.
      final instanceData = Float32List(GpuAtlasQuadBatch.floatsPerInstance)
        ..[0] = 0.0
        ..[1] = 0.0
        ..[2] = 64.0
        ..[3] = 64.0
        ..[8] = 0.0
        ..[9] = 0.2
        ..[10] = 0.4
        ..[11] = 0.5
        ..[14] = GpuAtlasQuadBatch.modeSolid;
      final batch = GpuAtlasQuadBatch(
        instanceData: instanceData,
        instanceCount: 1,
        bgEndInstanceIndex: 1,
        italicStartInstanceIndex: 1,
        kittyInsertInstanceIndex: 1,
        generation: 1,
        defaultBackgroundArgb: 0x800066CC,
        kittyQuads: const <GpuKittyQuad>[],
        hasCanvasOnlyContent: false,
        paneKey: 'direct-bg-snap',
      );
      final bgPass = (
        handle: bgHandle,
        uniforms: TerminalShaderUniforms.raw(
          width: 64.0,
          height: 64.0,
          timeSeconds: 0.0,
          deltaSeconds: 0.0,
          frameIndex: 0,
          frameRate: 60.0,
          currentCursorXywh: Float32List(4),
          previousCursorXywh: Float32List(4),
          currentCursorArgb: 0xFFFFFFFF,
          previousCursorArgb: 0xFFFFFFFF,
          currentCursorStyle: 0,
          timeCursorChange: 0.0,
          cursorVisible: true,
          isFocused: true,
          timeFocusChange: 0.0,
          foregroundArgb: 0xFFFFFFFF,
          backgroundArgb: 0xFF000000,
          palette256Argb: null,
          regionRect: const ui.Rect.fromLTWH(0, 0, 64, 64),
          cellSize: const ui.Size(8, 16),
          params: Float32List(4),
          mouseXyzw: Float32List(4),
          dateYmdSec: Float32List(4),
          channelResolutions: Float32List(12),
        ),
        prevFrameKey: 'direct-bg-snap:bg:magenta',
      );

      final directImg = backend.renderTerminalFrameSync(
        backgroundPasses: <ShaderPassInvocation>[bgPass],
        foregroundPasses: const <ShaderPassInvocation>[],
        physicalSize: const ui.Size(64, 64),
        atlasImage: atlasImage,
        batch: batch,
      );
      expect(directImg, isNotNull);
      addTearDown(directImg!.dispose);

      // Composited direct output blends translucent blue over magenta:
      // R = 0.0 + 0.85 * 0.5 = 0.425 (~108), G = 0.2 + 0.1 * 0.5 = 0.25 (~64),
      // B = 0.4 + 0.4 * 0.5 = 0.6 (~153).
      final directPixels = await directImg.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      expect(directPixels, isNotNull);
      expect(directPixels!.getUint8(0), closeTo(108, 4));
      expect(directPixels.getUint8(1), closeTo(64, 4));
      expect(directPixels.getUint8(2), closeTo(153, 4));

      // takeDirectBackgroundSnapshot returns ONLY the pure magenta background shader.
      final bgSnap = backend.takeDirectBackgroundSnapshot('direct-bg-snap');
      expect(bgSnap, isNotNull);
      addTearDown(bgSnap!.dispose);
      expect(bgSnap.width, equals(64));
      expect(bgSnap.height, equals(64));
      final snapPixels = await bgSnap.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      expect(snapPixels, isNotNull);
      expect(snapPixels!.getUint8(0), closeTo(217, 4));
      expect(snapPixels.getUint8(1), closeTo(26, 4));
      expect(snapPixels.getUint8(2), closeTo(102, 4));
      expect(snapPixels.getUint8(3), equals(255));

      // Second snapshot returns null because ownership was detached.
      expect(backend.takeDirectBackgroundSnapshot('direct-bg-snap'), isNull);

      // Rendering again without background passes leaves no stale bg texture.
      final deadline = Stopwatch()..start();
      while (backend.readDiagnostics().inFlightFrames > 0 &&
          deadline.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      final plainImg = backend.renderTerminalFrameSync(
        backgroundPasses: const <ShaderPassInvocation>[],
        foregroundPasses: const <ShaderPassInvocation>[],
        physicalSize: const ui.Size(64, 64),
        atlasImage: atlasImage,
        batch: batch,
      );
      expect(plainImg, isNotNull);
      addTearDown(plainImg!.dispose);
      expect(backend.takeDirectBackgroundSnapshot('direct-bg-snap'), isNull);
    });

    Future<
      ({
        FlutterGpuShaderBackend backend,
        TerminalShaderController controller,
        ui.Image atlasImage,
        TerminalShaderConfig config,
        Widget Function(
          String paneKey, {
          required bool canvasOnly,
          int activitySignal,
        })
        buildPane,
        Future<void> Function(
          bool Function(ShaderBackendDiagnostics diag) condition, {
          required String description,
        })
        waitUntil,
      })?
    >
    createGpuHostHarness(WidgetTester tester, String prefix) async {
      final tempCache = Directory.systemTemp.createTempSync(prefix);
      addTearDown(() => tempCache.deleteSync(recursive: true));

      final compiler = gpu_compiler.ImpellercCompiler(
        cacheDirectoryPath: tempCache.path,
      );
      if (!compiler.isAvailable) {
        markTestSkipped('impellerc is unavailable');
        return null;
      }
      final backend = FlutterGpuShaderBackend.tryCreate(compiler: compiler);
      if (backend == null) {
        markTestSkipped('Requires --enable-impeller --enable-flutter-gpu');
        return null;
      }
      final controller = TerminalShaderController(backend: backend);
      addTearDown(controller.dispose);

      final atlasImage = await tester.runAsync(
        () => _createSoftwareImage(width: 16, height: 16),
      );
      expect(atlasImage, isNotNull);
      addTearDown(atlasImage!.dispose);

      final config = TerminalShaderConfig(
        enabled: true,
        animationMode: ShaderAnimationMode.staticOnly,
        backgroundPasses: <ShaderPassSpec>[
          ShaderPassSpec(
            id: 'bg:0:wave',
            preset: TerminalShaderPreset.wallpaperWave,
            stage: TerminalShaderStage.background,
          ),
        ],
        foregroundPasses: <ShaderPassSpec>[
          ShaderPassSpec(
            id: 'fg:0:glow',
            preset: TerminalShaderPreset.cursorGlow,
            stage: TerminalShaderStage.foreground,
          ),
        ],
      );

      await tester.runAsync(() async {
        await controller.syncConfig(config);
        final ready = await backend.prepareDirectResources(
          atlasImage: atlasImage,
        );
        expect(ready, isTrue);
      });

      final instanceData = Float32List.fromList(<double>[
        0.0,
        0.0,
        64.0,
        64.0,
        0.0,
        0.0,
        1.0,
        1.0,
        0.2,
        0.4,
        0.8,
        1.0,
        0.0,
        0.0,
        GpuAtlasQuadBatch.modeSolid,
        0.0,
      ]);

      Widget buildPane(
        String paneKey, {
        required bool canvasOnly,
        int activitySignal = 0,
      }) => Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 64,
            height: 64,
            child: TerminalShaderHost(
              key: ValueKey<String>(paneKey),
              controller: controller,
              config: config,
              paneKey: paneKey,
              activitySignal: activitySignal,
              atlasImage: atlasImage,
              atlasDevicePixelRatio: tester.view.devicePixelRatio,
              directLogicalSize: const Size(64, 64),
              directTerminalBatchProvider: (_, _) => GpuAtlasQuadBatch(
                instanceData: instanceData,
                instanceCount: 1,
                bgEndInstanceIndex: 1,
                italicStartInstanceIndex: 1,
                kittyInsertInstanceIndex: 1,
                generation: 1,
                defaultBackgroundArgb: 0xFF3366CC,
                kittyQuads: const <GpuKittyQuad>[],
                hasCanvasOnlyContent: canvasOnly,
                paneKey: paneKey,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );

      Future<void> waitUntil(
        bool Function(ShaderBackendDiagnostics diag) condition, {
        required String description,
      }) async {
        final deadline = Stopwatch()..start();
        while (!condition(backend.readDiagnostics()) &&
            deadline.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 1)),
          );
          await tester.pump();
        }
        expect(
          condition(backend.readDiagnostics()),
          isTrue,
          reason: 'Timed out waiting for $description',
        );
      }

      return (
        backend: backend,
        controller: controller,
        atlasImage: atlasImage,
        config: config,
        buildPane: buildPane,
        waitUntil: waitUntil,
      );
    }

    testWidgets(
      'recovering from Canvas fallback releases fallback bg/fg GPU rings '
      'even when paneKey and pass IDs contain colons',
      (tester) async {
        final harness = await createGpuHostHarness(
          tester,
          'termui_gpu_pane_release_cache_',
        );
        if (harness == null) return;

        const colonPaneKey = "[<'ssh:prod'>]";
        await tester.pumpWidget(
          harness.buildPane(colonPaneKey, canvasOnly: true, activitySignal: 1),
        );
        await tester.pump();
        await harness.waitUntil(
          (d) => d.surfaceCount >= 2 && d.inFlightFrames == 0,
          description: 'fallback bg/fg GPU rings to render',
        );

        await tester.pumpWidget(
          harness.buildPane(colonPaneKey, canvasOnly: false, activitySignal: 2),
        );
        await tester.pump();
        await harness.waitUntil(
          (d) => d.surfaceCount == 1 && d.inFlightFrames == 0,
          description: 'direct GPU ring to render after fallback recovery',
        );

        final afterRecovery = harness.backend.readDiagnostics();
        expect(
          afterRecovery.surfaceCount,
          1,
          reason:
              'Returning to direct mode must release fallback bg/fg rings '
              '(got ${afterRecovery.surfaceCount} surfaces, '
              '${afterRecovery.backingTextureCount} backing textures)',
        );
        expect(afterRecovery.backingTextureCount, 3);

        // Region fallback pass whose region id matches its shader handle id
        // (`<paneKey>:region:glow` with handle.id == 'glow') must still map
        // to `fg:<paneKey>` so releasePane clears it cleanly.
        final regionHandle = await tester.runAsync(
          () => harness.backend.compile('glow', BuiltinShaders.cursorGlowGlsl),
        );
        expect(regionHandle, isNotNull);
        addTearDown(regionHandle!.dispose);
        final regionImage = await tester.runAsync(
          () => harness.backend.renderPassesAsync(
            passes: <ShaderPassInvocation>[
              (
                handle: regionHandle,
                uniforms: TerminalShaderUniforms(
                  width: 32,
                  height: 32,
                  timeSeconds: 0.0,
                  frameIndex: 0,
                ),
                prevFrameKey: '$colonPaneKey:region:glow',
              ),
            ],
            physicalSize: const ui.Size(32, 32),
            inputImage: harness.atlasImage,
          ),
        );
        expect(regionImage, isNotNull);
        regionImage!.dispose();
        expect(harness.backend.readDiagnostics().surfaceCount, 2);

        harness.backend.releasePane(colonPaneKey, fallbackOnly: true);
        expect(harness.backend.readDiagnostics().surfaceCount, 1);
        expect(harness.backend.readDiagnostics().backingTextureCount, 3);
      },
    );

    testWidgets(
      'unmounting sequential TerminalShaderHost panes releases all GPU rings',
      (tester) async {
        final harness = await createGpuHostHarness(
          tester,
          'termui_gpu_pane_unmount_cache_',
        );
        if (harness == null) return;

        for (final key in const <String>['pane-1', 'pane-2', 'pane-3']) {
          await tester.pumpWidget(harness.buildPane(key, canvasOnly: false));
          await tester.pump();
          await harness.waitUntil(
            (d) => d.surfaceCount == 1 && d.inFlightFrames == 0,
            description: 'direct GPU ring for $key to settle',
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        final afterUnmount = harness.backend.readDiagnostics();
        expect(
          afterUnmount.surfaceCount,
          0,
          reason:
              'Unmounted panes must release all GPU surfaces '
              '(leaked ${afterUnmount.surfaceCount} surfaces, '
              '${afterUnmount.backingTextureCount} backing textures)',
        );
        expect(afterUnmount.backingTextureCount, 0);
      },
    );
  });

  group('PaneReleasableShaderBackend lifecycle', () {
    test('TerminalShaderController forwards releasePane and ignores empty or '
        'disposed calls', () {
      final backend = _RecordingReleasableDirectBackend();
      final controller = TerminalShaderController(backend: backend);

      controller.releasePane('');
      expect(backend.releasedPanes, isEmpty);

      controller.releasePane('pane-a', fallbackOnly: true);
      controller.releasePane('pane-a');
      expect(backend.releasedPanes, <({String paneKey, bool fallbackOnly})>[
        (paneKey: 'pane-a', fallbackOnly: true),
        (paneKey: 'pane-a', fallbackOnly: false),
      ]);

      controller.dispose();
      controller.releasePane('pane-b');
      expect(backend.releasedPanes, hasLength(2));
    });

    testWidgets('TerminalShaderHost releases pane on fallback recovery, paneKey/controller '
        'rebind, and unmount', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetDevicePixelRatio);

      final backendA = _RecordingReleasableDirectBackend();
      final backendB = _RecordingReleasableDirectBackend();
      final controllerA = TerminalShaderController(backend: backendA);
      final controllerB = TerminalShaderController(backend: backendB);
      addTearDown(controllerA.dispose);
      addTearDown(controllerB.dispose);

      final atlasImage = await tester.runAsync(
        () => _createSoftwareImage(width: 8, height: 8),
      );
      final syncImg = await tester.runAsync(
        () => _createSoftwareImage(width: 8, height: 8),
      );
      final asyncImg = await tester.runAsync(
        () => _createSoftwareImage(width: 8, height: 8),
      );
      final directImg = await tester.runAsync(
        () => _createSoftwareImage(width: 8, height: 8),
      );
      addTearDown(atlasImage!.dispose);
      backendA
        ..syncImage = syncImg
        ..asyncImage = asyncImg
        ..directImage = directImg;
      backendB
        ..syncImage = syncImg?.clone()
        ..asyncImage = asyncImg?.clone()
        ..directImage = directImg?.clone();

      final config = TerminalShaderConfig(
        enabled: true,
        animationMode: ShaderAnimationMode.staticOnly,
        backgroundPasses: <ShaderPassSpec>[
          ShaderPassSpec(
            id: 'bg:0:wave',
            preset: TerminalShaderPreset.wallpaperWave,
            stage: TerminalShaderStage.background,
          ),
        ],
        foregroundPasses: <ShaderPassSpec>[
          ShaderPassSpec(
            id: 'fg:0:glow',
            preset: TerminalShaderPreset.cursorGlow,
            stage: TerminalShaderStage.foreground,
          ),
        ],
      );
      await controllerA.syncConfig(config);
      await controllerB.syncConfig(config);

      final instanceData = Float32List(GpuAtlasQuadBatch.floatsPerInstance);
      Widget buildHost({
        required TerminalShaderController controller,
        required String? paneKey,
        required bool canvasOnly,
        int activitySignal = 0,
      }) => Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 64,
            height: 64,
            child: TerminalShaderHost(
              controller: controller,
              config: config,
              paneKey: paneKey,
              activitySignal: activitySignal,
              atlasImage: atlasImage,
              atlasDevicePixelRatio: 1.0,
              directLogicalSize: const Size(64, 64),
              directTerminalBatchProvider: (_, _) => GpuAtlasQuadBatch(
                instanceData: instanceData,
                instanceCount: 1,
                bgEndInstanceIndex: 1,
                italicStartInstanceIndex: 1,
                kittyInsertInstanceIndex: 1,
                generation: 1,
                defaultBackgroundArgb: 0xFF000000,
                kittyQuads: const <GpuKittyQuad>[],
                hasCanvasOnlyContent: canvasOnly,
                paneKey: paneKey ?? '',
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );

      // Enter Canvas fallback on pane-1, then recover to direct mode.
      await tester.pumpWidget(
        buildHost(
          controller: controllerA,
          paneKey: 'pane-1',
          canvasOnly: true,
          activitySignal: 1,
        ),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      await tester.pumpWidget(
        buildHost(
          controller: controllerA,
          paneKey: 'pane-1',
          canvasOnly: false,
          activitySignal: 2,
        ),
      );
      await tester.pump();

      expect(
        backendA.releasedPanes,
        contains((paneKey: 'pane-1', fallbackOnly: true)),
      );

      // Rebinding paneKey in place (same controller, same activitySignal)
      // releases oldPaneKey and triggers a fresh direct render for the new key.
      backendA.releasedPanes.clear();
      final rendersBeforeKeyChange = backendA.directRenderCount;
      await tester.pumpWidget(
        buildHost(
          controller: controllerA,
          paneKey: 'pane-1b',
          canvasOnly: false,
          activitySignal: 2,
        ),
      );
      await tester.pump();

      expect(backendA.releasedPanes, <({String paneKey, bool fallbackOnly})>[
        (paneKey: 'pane-1', fallbackOnly: false),
      ]);
      expect(backendA.directRenderCount, greaterThan(rendersBeforeKeyChange));

      // Rebinding to a new paneKey + controller releases the old pane on
      // the old controller.
      backendA.releasedPanes.clear();
      await tester.pumpWidget(
        buildHost(
          controller: controllerB,
          paneKey: 'pane-2',
          canvasOnly: false,
          activitySignal: 3,
        ),
      );
      await tester.pump();

      expect(backendA.releasedPanes, <({String paneKey, bool fallbackOnly})>[
        (paneKey: 'pane-1b', fallbackOnly: false),
      ]);

      // In-flight async fallback completion after direct-mode recovery
      // disposes the stale output and re-releases the fallback ring.
      final pendingFg = Completer<ui.Image?>();
      backendB.pendingAsyncCompleter = pendingFg;
      await tester.pumpWidget(
        buildHost(
          controller: controllerB,
          paneKey: 'pane-2',
          canvasOnly: true,
          activitySignal: 4,
        ),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      // Recover to direct mode while foreground async pass is still in flight.
      await tester.pumpWidget(
        buildHost(
          controller: controllerB,
          paneKey: 'pane-2',
          canvasOnly: false,
          activitySignal: 5,
        ),
      );
      await tester.pump();
      backendB.releasedPanes.clear();

      final lateImage = asyncImg!.clone();
      pendingFg.complete(lateImage);
      await tester.pump();

      expect(backendB.releasedPanes, <({String paneKey, bool fallbackOnly})>[
        (paneKey: 'pane-2', fallbackOnly: true),
      ]);

      // In-flight async fallback completion after an in-place paneKey rebind
      // while remaining in Canvas fallback discards stale output and releases
      // the old pane's fallback ring with fallbackOnly: true.
      final pendingRebindFg = Completer<ui.Image?>();
      backendB.pendingAsyncCompleter = pendingRebindFg;
      await tester.pumpWidget(
        buildHost(
          controller: controllerB,
          paneKey: 'pane-2',
          canvasOnly: true,
          activitySignal: 6,
        ),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      await tester.pumpWidget(
        buildHost(
          controller: controllerB,
          paneKey: 'pane-3',
          canvasOnly: true,
          activitySignal: 7,
        ),
      );
      await tester.pump();
      backendB.releasedPanes.clear();

      pendingRebindFg.complete(asyncImg.clone());
      await tester.pump();
      expect(backendB.releasedPanes, <({String paneKey, bool fallbackOnly})>[
        (paneKey: 'pane-2', fallbackOnly: true),
      ]);

      // Late async fallback completion after unmount uses fallbackOnly: true
      // so a rapidly remounted host reusing the same paneKey is not evicted.
      final pendingUnmountFg = Completer<ui.Image?>();
      backendB.pendingAsyncCompleter = pendingUnmountFg;
      await tester.pumpWidget(
        buildHost(
          controller: controllerB,
          paneKey: 'pane-3',
          canvasOnly: true,
          activitySignal: 8,
        ),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      backendB.releasedPanes.clear();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(backendB.releasedPanes, <({String paneKey, bool fallbackOnly})>[
        (paneKey: 'pane-3', fallbackOnly: false),
      ]);

      backendB.releasedPanes.clear();
      pendingUnmountFg.complete(asyncImg.clone());
      await tester.pump();
      expect(backendB.releasedPanes, <({String paneKey, bool fallbackOnly})>[
        (paneKey: 'pane-3', fallbackOnly: true),
      ]);

      // Null paneKey never invokes releasePane on unmount.
      backendB.releasedPanes.clear();
      await tester.pumpWidget(
        buildHost(controller: controllerB, paneKey: null, canvasOnly: false),
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(backendB.releasedPanes, isEmpty);
    });
  });
}
