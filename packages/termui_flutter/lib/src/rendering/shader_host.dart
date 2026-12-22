import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:termui/ui/shader_region.dart';

import 'gpu_atlas_batch.dart';
import 'gpu_frame_watchdog.dart';
import 'perf_trace.dart';
import 'shader_backend.dart';
import 'shader_controller.dart';
import 'shader_region_painter.dart';
import 'shader_spec.dart';

/// Asynchronous fallback renderer producing tight `uGlyphMask` region images
/// when Canvas fallback is active (e.g. alongside ligatures or unbaked glyphs).
typedef RegionFallbackRenderer =
    Future<List<RenderedShaderRegionImage>> Function(
      TerminalShaderBackend backend,
      List<ShaderRegionPassInvocation> passes,
      List<ComputedShaderRegionLayout> layouts,
      double devicePixelRatio,
      ui.Image? wallpaperImage,
    );

/// Leaf host wrapping a terminal canvas with optional background wallpaper /
/// shader passes and foreground `iChannel0` post-processing passes.
///
/// When [config] is empty (disabled, or no background/foreground passes and no
/// wallpaper image), [build] returns [child] directly with zero extra widgets,
/// zero `RepaintBoundary` overhead, and zero `Ticker` registrations.
///
/// Time-varying animations route `iTime`, `iTimeDelta`, and `iFrame` ticks
/// exclusively through a leaf [ChangeNotifier] attached to the shader painters
/// so `TerminalSurface` and `TuiAtlasPainter` never rebuild or repaint on
/// `iTime` updates.
final class TerminalShaderHost extends StatefulWidget {
  /// Controller providing the active [TerminalShaderBackend], compiled shader
  /// handles, and optional managed wallpaper [ui.Image].
  final TerminalShaderController? controller;

  /// Active shader pass chains, animation policy, and optional wallpaper image.
  final TerminalShaderConfig config;

  /// Optional stable pane identifier prefixing per-pass `prevFrameKey` values
  /// so split panes isolate `iPrevFrame` ping-pong buffers.
  final String? paneKey;

  /// Current cursor bounding box in Y-down logical pixels relative to this
  /// host when [cursorRectLogicalProvider] is omitted.
  final Rect? cursorRectLogical;

  /// Optional live getter returning the cursor bounding box in Y-down logical
  /// pixels without requiring widget rebuilds.
  final Rect? Function()? cursorRectLogicalProvider;

  /// Current cursor ARGB fill color when [cursorColorArgbProvider] is omitted.
  final int cursorColorArgb;

  /// Optional live getter returning the cursor ARGB fill color.
  final int Function()? cursorColorArgbProvider;

  /// Active Ghostty cursor style constant (`0..3`, e.g.
  /// [TerminalShaderUniforms.cursorStyleBlock]).
  final int cursorStyle;

  /// Optional live getter returning the Ghostty cursor style constant.
  final int Function()? cursorStyleProvider;

  /// Whether the terminal cursor is currently visible.
  final bool cursorVisible;

  /// Optional live getter returning whether the cursor is visible.
  final bool Function()? cursorVisibleProvider;

  /// Whether this terminal pane currently holds keyboard focus (`iFocus`).
  final bool isFocused;

  /// Default terminal foreground ARGB color (`iForegroundColor`).
  final int foregroundArgb;

  /// Default terminal background ARGB color (`iBackgroundColor`).
  final int backgroundArgb;

  /// Full 256-color terminal ANSI palette in `0xAARRGGBB` format
  /// (`iPalette[256]`).
  final Uint32List? palette256Argb;

  /// Logical terminal cell width and height (`iCellSize` after DPR scaling).
  final Size cellSizeLogical;

  /// Optional listenable signalling terminal buffer or selection repaints
  /// (used to invalidate cached `iChannel0` captures and drive
  /// [ShaderAnimationMode.onActivity]).
  final Listenable? activityListenable;

  /// Monotonic integer activity counter driving
  /// [ShaderAnimationMode.onActivity] when updated across rebuilds.
  final int activitySignal;

  /// Idle timeout after which [ShaderAnimationMode.onActivity] stops ticking.
  final Duration activityTimeout;

  /// Optional callback staging the active terminal grid into a
  /// [GpuAtlasQuadBatch] for direct GPU-to-GPU rendering when the active
  /// backend implements [DirectTerminalShaderBackend].
  final GpuAtlasQuadBatch? Function(Size logicalSize, double devicePixelRatio)?
  directTerminalBatchProvider;

  /// Active glyph atlas image bound during direct GPU terminal rendering.
  final ui.Image? atlasImage;

  /// Device pixel ratio of [atlasImage] used to detect transient DPR rebuild
  /// mismatches and fall back cleanly until the atlas catches up.
  final double? atlasDevicePixelRatio;

  /// Explicit logical viewport size for direct GPU terminal rendering so
  /// pointer hit-testing and `F12` screenshots preserve exact cell geometry.
  final Size? directLogicalSize;

  /// Logical top-left offset of the cell grid inside this host's viewport,
  /// used to invalidate cached direct/shader frames when alignment or
  /// sub-cell centering shifts without changing [directLogicalSize].
  final Offset gridOffset;

  /// Optional registry holding compiled built-in region presets and CLI custom
  /// GLSL shaders for scoped [ShaderRegion] passes.
  final CliShaderRegistry? cliShaderRegistry;

  /// Optional per-pane GPU frame watchdog hooked into backend submissions.
  final GpuFrameWatchdog? watchdog;

  /// Optional live provider returning tight [ComputedShaderRegionLayout]s for
  /// active [ShaderRegion]s on the current terminal buffer.
  final List<ComputedShaderRegionLayout> Function(
    Size logicalSize,
    double devicePixelRatio,
  )?
  regionLayoutsProvider;

  /// Optional Canvas-fallback region pass runner invoked when direct GPU mode
  /// falls back to `TuiAtlasPainter` (e.g. alongside ligatures).
  final RegionFallbackRenderer? regionFallbackRenderer;

  /// Optional callback invoked post-frame whenever the host enters or exits
  /// dynamic Canvas fallback from direct GPU terminal rendering.
  final ValueChanged<bool>? onDirectFallbackChanged;

  /// Default maximum ambient shader animation frame rate (`null` = uncapped
  /// display vsync rate so 120–240+ Hz panels lock cleanly without half-skipped
  /// beat-frequency frames). Slow presets remain automatically throttled by
  /// [GpuFrameWatchdog].
  static const double? defaultMaxAmbientFps = null;

  /// Default debounce duration after the last physical size change before
  /// shader passes resume and backing textures reallocate at the final size.
  static const Duration defaultResizeDebounce = Duration(milliseconds: 150);

  /// Optional live logical-pixel pointer state `(x, y, signedClickX,
  /// signedClickY)` in Y-down coordinates relative to this host (`z > 0` while
  /// primary button is held, `z < 0` after release, `0` before first click).
  ///
  /// Converted to Shadertoy Y-up physical pixels (`iMouse`) without rebuilding
  /// this widget, and only schedules repaints when at least one active shader
  /// references `iMouse`.
  final ValueListenable<Float32List>? mouseLogicalListenable;

  /// Optional maximum ambient shader tick rate in frames per second.
  ///
  /// Defaults to [defaultMaxAmbientFps] (`null`, uncapped display vsync). Set
  /// to a positive value (e.g. `120.0`) to decimate ambient shader ticks.
  final double? maxAmbientFps;

  /// Debounce duration after the last physical size change before resuming
  /// shader passes.
  ///
  /// While resizing, shader passes are bypassed and [watchdog] is suspended so
  /// resize stalls cannot trigger false Emergency Stops. Backends implementing
  /// [DirectBackgroundSnapshotBackend] (and Canvas-fallback mode) scale the
  /// last rendered background shader behind crisp [child] text; direct
  /// backends without snapshot support (such as `WebGl2ShaderBackend`) fall
  /// back to wallpaper or [backgroundArgb] until the debounce settles. Direct
  /// bypass intentionally avoids toggling `onDirectFallbackChanged` so raw
  /// RGB24 Kitty images stay on subpixel fallback instead of triggering CPU
  /// decodes mid-drag. Set to [Duration.zero] to disable resize bypass.
  final Duration resizeDebounce;

  /// Wrapped terminal canvas widget.
  final Widget child;

  /// Creates a [TerminalShaderHost].
  const TerminalShaderHost({
    super.key,
    this.controller,
    this.config = TerminalShaderConfig.empty,
    this.paneKey,
    this.cursorRectLogical,
    this.cursorRectLogicalProvider,
    this.cursorColorArgb = 0xFFFFFFFF,
    this.cursorColorArgbProvider,
    this.cursorStyle = TerminalShaderUniforms.cursorStyleBlock,
    this.cursorStyleProvider,
    this.cursorVisible = true,
    this.cursorVisibleProvider,
    this.isFocused = true,
    this.foregroundArgb = 0xFFE6EDF3,
    this.backgroundArgb = 0xFF0D1117,
    this.palette256Argb,
    this.cellSizeLogical = const Size(8.0, 16.0),
    this.activityListenable,
    this.activitySignal = 0,
    this.activityTimeout = const Duration(seconds: 2),
    this.directTerminalBatchProvider,
    this.atlasImage,
    this.atlasDevicePixelRatio,
    this.directLogicalSize,
    this.gridOffset = Offset.zero,
    this.cliShaderRegistry,
    this.watchdog,
    this.regionLayoutsProvider,
    this.regionFallbackRenderer,
    this.onDirectFallbackChanged,
    this.mouseLogicalListenable,
    this.maxAmbientFps = defaultMaxAmbientFps,
    this.resizeDebounce = defaultResizeDebounce,
    required this.child,
  });

  @override
  State<TerminalShaderHost> createState() => TerminalShaderHostState();
}

/// State backing [TerminalShaderHost], exposed for diagnostics and tests.
final class TerminalShaderHostState extends State<TerminalShaderHost>
    with SingleTickerProviderStateMixin {
  final GlobalKey _captureBoundaryKey = GlobalKey();
  final _ShaderFrameNotifier _frameNotifier = _ShaderFrameNotifier();
  final List<ui.Image> _pendingImageDisposals = <ui.Image>[];

  final Float32List _currentCursorXywh = Float32List(4);
  final Float32List _previousCursorXywh = Float32List(4);
  final Float32List _dateScratch = Float32List(4);
  final Float32List _paneMouseXyzw = Float32List(4);
  final List<Float32List> _channelResScratchPool = <Float32List>[];
  final List<Float32List> _regionFloat4ScratchPool = <Float32List>[];
  int _channelResScratchCursor = 0;
  int _regionFloat4ScratchCursor = 0;
  Uint32List? _lastRawPaletteInput;
  Uint32List? _cachedPalette256Argb;

  Ticker? _ticker;
  Timer? _activityTimer;
  Timer? _resizeDebounceTimer;
  Duration? _lastTickElapsed;
  late final String _resizeWatchdogSource =
      'host_resize:${identityHashCode(this)}';

  bool _tickerModeEnabled = true;
  bool _hasRecentActivity = false;
  bool _resizeBypassActive = false;
  bool _resizeBypassRebuildScheduled = false;
  bool _cursorInitialized = false;
  bool _isFocused = true;
  bool _cursorVisible = true;
  bool _postFrameDisposalScheduled = false;
  bool _childCaptureDirty = true;
  bool _foregroundInFlight = false;
  bool _foregroundPending = false;
  bool _foregroundPostFrameScheduled = false;
  bool _backgroundInFlight = false;
  bool _backgroundPending = false;
  bool _backgroundPostFrameScheduled = false;
  bool _backgroundDirty = true;
  bool _directFallbackActive = false;
  bool _lastReportedDirectFallback = false;

  void _notifyDirectFallbackIfChanged() {
    final active = _directFallbackActive;
    if (_lastReportedDirectFallback == active) return;
    _lastReportedDirectFallback = active;
    final cb = widget.onDirectFallbackChanged;
    if (cb == null) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) cb(_directFallbackActive);
    });
  }

  bool _directFallbackScheduled = false;
  bool _canvasOnlyRecoveryProbeScheduled = false;
  bool _directPrepareInFlight = false;
  bool _directPrimingSucceededWithoutFrame = false;
  int _directPrepareGeneration = 0;
  DirectTerminalShaderBackend? _lastDirectBackend;
  ui.Image? _lastPrimedAtlas;
  ui.Image? _lastPrimedWallpaper;
  Set<ui.Image> _lastPrimedKittyImages = Set<ui.Image>.identity();
  final Map<String, int> _lastWatchdogPassGenerations = <String, int>{};
  _DirectFallbackReason _directFallbackReason = _DirectFallbackReason.none;

  double _devicePixelRatio = 1.0;
  double _timeSeconds = 0.0;
  double _deltaSeconds = 0.0;
  double _frameRate = 60.0;
  double _timeCursorChange = 0.0;
  double _timeFocusChange = 0.0;

  int _frameIndex = 0;
  int _currentCursorArgb = 0xFFFFFFFF;
  int _previousCursorArgb = 0xFFFFFFFF;
  int _currentCursorStyle = TerminalShaderUniforms.cursorStyleBlock;

  Size _lastLogicalSize = Size.zero;
  Size _lastPhysicalSize = Size.zero;
  Size _cachedChildPhysicalSize = Size.zero;
  Size _pendingAsyncBgPhysicalSize = Size.zero;
  Size _directOutputLogicalSize = Size.zero;

  ui.Image? _backgroundOutputImage;
  ui.Image? _foregroundOutputImage;
  ui.Image? _cachedChildCapture;
  ui.Image? _directOutputImage;
  ui.Image? _resizeBackgroundSnapshot;
  List<RenderedShaderRegionImage> _fallbackRegionImages =
      const <RenderedShaderRegionImage>[];
  bool _regionFallbackInFlight = false;
  bool _regionFallbackPending = false;
  bool _regionFallbackPostFrameScheduled = false;
  bool _regionFallbackDirty = true;

  /// Number of superseded output images queued for post-frame disposal.
  @visibleForTesting
  int get debugPendingImageDisposalCount => _pendingImageDisposals.length;

  /// Whether the internal animation [Ticker] is currently active.
  @visibleForTesting
  bool get debugIsTickerActive => _ticker?.isActive ?? false;

  /// Current rendered foreground output image, if any.
  @visibleForTesting
  ui.Image? get debugForegroundOutputImage => _foregroundOutputImage;

  /// Whether unified direct GPU-to-GPU terminal rendering is currently active.
  @visibleForTesting
  bool get debugIsDirectModeActive => _isDirectModeActive;

  /// Current rendered direct GPU terminal frame image, if any.
  @visibleForTesting
  ui.Image? get debugDirectOutputImage => _directOutputImage;

  /// Whether shader passes are currently bypassed during an active resize.
  @visibleForTesting
  bool get debugIsResizeBypassActive => _resizeBypassActive;

  ui.Image? get _currentResizeBackgroundImage => _hasCompiledBackgroundPasses
      ? (_resizeBackgroundSnapshot ?? _backgroundOutputImage)
      : null;

  /// Cached background shader image scaled during resize bypass, if any.
  @visibleForTesting
  ui.Image? get debugResizeBackgroundImage => _currentResizeBackgroundImage;

  /// Current rendered Canvas-fallback region images, if any.
  @visibleForTesting
  List<RenderedShaderRegionImage> get debugFallbackRegionImages =>
      _fallbackRegionImages;

  ui.Image? get _effectiveWallpaper =>
      widget.config.backgroundImage ?? widget.controller?.wallpaperImage;

  DirectTerminalShaderBackend? get _directBackend {
    if (!widget.config.enabled || !_isBackendActive) return null;
    final backend = widget.controller!.backend;
    return backend is DirectTerminalShaderBackend &&
            backend.supportsDirectTerminalRender
        ? backend
        : null;
  }

  bool get _canUseDirectTerminalRender =>
      _directBackend != null &&
      widget.directTerminalBatchProvider != null &&
      widget.atlasImage != null &&
      widget.directLogicalSize != null &&
      !widget.directLogicalSize!.isEmpty;

  bool get _isDirectModeActive =>
      _canUseDirectTerminalRender && !_directFallbackActive;

  bool get _hasActiveRegionSupport =>
      _isBackendActive &&
      widget.cliShaderRegistry != null &&
      widget.regionLayoutsProvider != null &&
      widget.cliShaderRegistry!.compiledShaderIds.isNotEmpty;

  bool get _isInactive =>
      !widget.config.enabled ||
      (widget.config.backgroundPasses.isEmpty &&
          widget.config.foregroundPasses.isEmpty &&
          _effectiveWallpaper == null &&
          !_hasActiveRegionSupport);

  bool get _isBackendActive =>
      widget.controller != null &&
      widget.controller!.backendKind != ShaderBackendKind.disabled;

  bool get _hasCompiledBackgroundPasses =>
      _isBackendActive && _hasAnyCompiledPass(widget.config.backgroundPasses);

  bool get _hasCompiledForegroundPasses =>
      _isBackendActive && _hasAnyCompiledPass(widget.config.foregroundPasses);

  static bool _isCustomHostPass(ShaderPassSpec spec) {
    final hasInline = spec.inlineGlsl != null && spec.inlineGlsl!.isNotEmpty;
    final hasPath =
        spec.customSourcePath != null &&
        spec.customSourcePath!.trim().isNotEmpty;
    if (hasInline || hasPath) return true;
    return spec.preset == null || spec.preset == TerminalShaderPreset.none;
  }

  static bool _isCompiledCustomHostPass(
    TerminalShaderController ctrl,
    ShaderPassSpec spec,
  ) =>
      _isCustomHostPass(spec) &&
      spec.id.isNotEmpty &&
      ctrl.handleForPass(spec.id) != null;

  bool _isPassQuarantined(ShaderPassSpec spec) =>
      _isCustomHostPass(spec) &&
      (widget.watchdog?.isQuarantined(spec.id) ?? false);

  bool _isPassElided(ShaderPassSpec spec) =>
      _isPassQuarantined(spec) ||
      (spec.preset == TerminalShaderPreset.cursorGlow && !_cursorVisible);

  bool get _hasAnyActiveTimePass {
    final ctrl = widget.controller;
    if (ctrl == null) return false;
    return _specsHaveActiveTimePass(ctrl, widget.config.backgroundPasses) ||
        _specsHaveActiveTimePass(ctrl, widget.config.foregroundPasses);
  }

  bool _specsHaveActiveTimePass(
    TerminalShaderController ctrl,
    List<ShaderPassSpec> specs,
  ) {
    for (final spec in specs) {
      if (_isPassElided(spec)) continue;
      if (ctrl.analysisForPass(spec.id)?.usesTime ?? false) {
        return true;
      }
    }
    return false;
  }

  bool get _hasAnyActiveMousePass {
    final ctrl = widget.controller;
    if (ctrl != null &&
        (_specsHaveActiveMousePass(ctrl, widget.config.backgroundPasses) ||
            _specsHaveActiveMousePass(ctrl, widget.config.foregroundPasses))) {
      return true;
    }
    return widget.cliShaderRegistry?.anyShaderUsesMouse ?? false;
  }

  bool _specsHaveActiveMousePass(
    TerminalShaderController ctrl,
    List<ShaderPassSpec> specs,
  ) {
    for (final spec in specs) {
      if (_isPassElided(spec)) continue;
      if (ctrl.analysisForPass(spec.id)?.usesMouse ?? false) {
        return true;
      }
    }
    return false;
  }

  bool get _shouldAnimate {
    if (_isInactive ||
        _resizeBypassActive ||
        !_tickerModeEnabled ||
        !_isBackendActive ||
        _directPrepareInFlight) {
      return false;
    }
    final ctrl = widget.controller;
    if (ctrl == null || ctrl.ambientTicksPaused) return false;
    final regionUsesTime = widget.cliShaderRegistry?.anyShaderUsesTime ?? false;
    if (!_hasAnyActiveTimePass && !regionUsesTime) {
      return false;
    }
    return switch (widget.config.animationMode) {
      ShaderAnimationMode.always => true,
      ShaderAnimationMode.focused => _isFocused,
      ShaderAnimationMode.onActivity => _hasRecentActivity,
      ShaderAnimationMode.staticOnly => false,
    };
  }

  bool _hasAnyCompiledPass(List<ShaderPassSpec> specs) {
    final ctrl = widget.controller;
    if (ctrl == null || specs.isEmpty) return false;
    for (final spec in specs) {
      if (_isPassQuarantined(spec)) continue;
      if (ctrl.handleForPass(spec.id) != null) return true;
    }
    return false;
  }

  void _syncWatchdogCustomShaders({bool forceResetWarmup = false}) {
    final watchdog = widget.watchdog;
    if (watchdog == null) {
      _lastWatchdogPassGenerations.clear();
      return;
    }
    if (!widget.config.enabled || !_isBackendActive) {
      _lastWatchdogPassGenerations.clear();
      watchdog.setActiveCustomShaders(const <String>[], source: 'host');
      return;
    }
    final ctrl = widget.controller!;
    final activeIds = _collectActiveCustomHostPassIds(ctrl);
    final frameBudgets = _collectActiveCustomHostFrameBudgets(ctrl);
    watchdog.setActiveCustomShaders(
      activeIds,
      source: 'host',
      frameBudgets: frameBudgets,
    );
    final activeSet = {...activeIds};
    _lastWatchdogPassGenerations.removeWhere(
      (id, _) => !activeSet.contains(id),
    );
    for (final id in activeIds) {
      final generation = ctrl.passGenerationFor(id);
      final previous = _lastWatchdogPassGenerations[id];
      _lastWatchdogPassGenerations[id] = generation;
      if (forceResetWarmup || (previous != null && previous != generation)) {
        watchdog.resetWarmup(id);
      }
    }
  }

  List<String> _collectActiveCustomHostPassIds(TerminalShaderController ctrl) =>
      <String>[
        for (final spec in widget.config.backgroundPasses)
          if (_isCompiledCustomHostPass(ctrl, spec)) spec.id,
        for (final spec in widget.config.foregroundPasses)
          if (_isCompiledCustomHostPass(ctrl, spec)) spec.id,
      ];

  Map<String, ShaderFrameBudget> _collectActiveCustomHostFrameBudgets(
    TerminalShaderController ctrl,
  ) {
    final defaultThreshold =
        widget.watchdog?.slowFrameThreshold ??
        GpuFrameWatchdog.defaultSlowFrameThreshold;
    final seen = <String>{};
    final budgets = <String, ShaderFrameBudget>{};
    void visit(ShaderPassSpec spec) {
      if (!_isCompiledCustomHostPass(ctrl, spec)) return;
      final candidate = _resolveHostPassFrameBudget(ctrl, spec);
      if (seen.add(spec.id)) {
        if (candidate != null) budgets[spec.id] = candidate;
        return;
      }
      final strictest = ShaderFrameBudget.stricter(
        budgets[spec.id],
        candidate,
        defaultThreshold: defaultThreshold,
      );
      if (strictest == null) {
        budgets.remove(spec.id);
      } else {
        budgets[spec.id] = strictest;
      }
    }

    for (final spec in widget.config.backgroundPasses) {
      visit(spec);
    }
    for (final spec in widget.config.foregroundPasses) {
      visit(spec);
    }
    return budgets;
  }

  ShaderFrameBudget? _resolveHostPassFrameBudget(
    TerminalShaderController ctrl,
    ShaderPassSpec spec,
  ) =>
      spec.frameBudget ??
      (spec.honorSourceFrameBudget
          ? ctrl.analysisForPass(spec.id)?.frameBudget
          : null);

  @override
  void initState() {
    super.initState();
    _isFocused = widget.isFocused;
    _currentCursorArgb =
        widget.cursorColorArgbProvider?.call() ?? widget.cursorColorArgb;
    _previousCursorArgb = _currentCursorArgb;
    _currentCursorStyle =
        widget.cursorStyleProvider?.call() ?? widget.cursorStyle;
    _cursorVisible =
        widget.cursorVisibleProvider?.call() ?? widget.cursorVisible;
    widget.controller?.addListener(_onControllerChanged);
    widget.cliShaderRegistry?.addListener(_onControllerChanged);
    widget.activityListenable?.addListener(_onExternalActivity);
    widget.mouseLogicalListenable?.addListener(_onMouseChanged);
    _lastDirectBackend = _directBackend;
    _lastKittyCacheLimitsGeneration =
        widget.controller?.kittyCacheLimitsGeneration ?? 0;
    _syncWatchdogCustomShaders();
  }

  int _lastKittyCacheLimitsGeneration = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextTickerMode = TickerMode.valuesOf(context).enabled;
    final nextDpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final dprChanged =
        nextDpr.isFinite && nextDpr > 0.0 && nextDpr != _devicePixelRatio;
    if (dprChanged) {
      _devicePixelRatio = nextDpr;
      _childCaptureDirty = true;
      _backgroundDirty = true;
      if (_directFallbackActive &&
          _directFallbackReason == _DirectFallbackReason.dprMismatch &&
          _isAtlasDprMatched) {
        _exitDirectFallback();
      }
      final currentLogical = widget.directLogicalSize ?? _lastLogicalSize;
      if (!currentLogical.isEmpty) {
        _observePhysicalSize(currentLogical, duringPaint: false);
      }
    } else if (_lastPhysicalSize.isEmpty && widget.directLogicalSize != null) {
      _observePhysicalSize(widget.directLogicalSize!, duringPaint: false);
    }
    _tickerModeEnabled = nextTickerMode;
    _syncTicker();
  }

  bool get _isAtlasDprMatched {
    final atlasDpr = widget.atlasDevicePixelRatio;
    return atlasDpr == null || (atlasDpr - _devicePixelRatio).abs() <= 1e-3;
  }

  @override
  void didUpdateWidget(TerminalShaderHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    _handlePaneKeyOrControllerRebind(oldWidget);
    _rebindListeners(oldWidget);
    if (!identical(oldWidget.watchdog, widget.watchdog)) {
      oldWidget.watchdog?.setActiveCustomShaders(
        const <String>[],
        source: 'host',
      );
      if (_resizeBypassActive) {
        oldWidget.watchdog?.setSuspended(false, source: _resizeWatchdogSource);
        widget.watchdog?.setSuspended(true, source: _resizeWatchdogSource);
      }
      _lastWatchdogPassGenerations.clear();
    }
    _syncWatchdogCustomShaders(
      forceResetWarmup: !identical(oldWidget.controller, widget.controller),
    );
    _syncFocusTransition(oldWidget);
    _syncActivityAndDirtyFlags(oldWidget);
    _maybeRecoverDirectModeOnUpdate(oldWidget);
    _syncResizeBypassOnUpdate();
    _syncTicker();
    if (!_hasCompiledForegroundPasses && _foregroundOutputImage != null) {
      _replaceForegroundOutputImage(null);
    }
    if (!_hasCompiledBackgroundPasses) {
      _clearResizeBackgroundSnapshot();
      if (_backgroundOutputImage != null) {
        _replaceBackgroundOutputImage(null);
      }
    }
    if (!_canUseDirectTerminalRender && _directOutputImage != null) {
      _replaceDirectOutputImage(null);
    }
    if (!_resizeBypassActive &&
        !_isDirectModeActive &&
        _hasCompiledForegroundPasses &&
        _childCaptureDirty) {
      _scheduleForegroundRender();
    }
  }

  void _syncResizeBypassOnUpdate() {
    if (_isInactive || widget.resizeDebounce <= Duration.zero) {
      _exitResizeBypass(callSetState: false);
      if (widget.directLogicalSize case final logical?) {
        _lastPhysicalSize = _computePhysicalSize(logical);
      }
      return;
    }
    if (widget.directLogicalSize case final nextLogical?) {
      _observePhysicalSize(nextLogical, duringPaint: false);
    }
    _maybeExitDeferredResizeBypass(callSetState: false);
  }

  Size _computePhysicalSize(Size logicalSize) => logicalSize.isEmpty
      ? Size.zero
      : Size(
          logicalSize.width * _devicePixelRatio,
          logicalSize.height * _devicePixelRatio,
        );

  void _observePhysicalSize(Size logicalSize, {required bool duringPaint}) {
    if (logicalSize.isEmpty) return;
    final nextPhysical = _computePhysicalSize(logicalSize);
    if (nextPhysical.isEmpty) return;
    final previousPhysical = _lastPhysicalSize;
    _lastPhysicalSize = nextPhysical;
    if (previousPhysical.isEmpty || previousPhysical == nextPhysical) return;
    if (_isInactive || widget.resizeDebounce <= Duration.zero) return;
    _enterOrExtendResizeBypass(duringPaint: duringPaint);
  }

  void _enterOrExtendResizeBypass({required bool duringPaint}) {
    if (!_resizeBypassActive) {
      _resizeBypassActive = true;
      _captureResizeBackgroundSnapshot();
      widget.watchdog?.setSuspended(true, source: _resizeWatchdogSource);
      _syncTicker();
      if (duringPaint) {
        _scheduleResizeBypassRebuild();
      }
    }
    _resizeDebounceTimer?.cancel();
    _resizeDebounceTimer = Timer(widget.resizeDebounce, _onResizeDebounceFired);
  }

  void _scheduleResizeBypassRebuild() {
    if (_resizeBypassRebuildScheduled || !mounted) return;
    _resizeBypassRebuildScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _resizeBypassRebuildScheduled = false;
      if (mounted && _resizeBypassActive) {
        setState(() {});
      }
    });
  }

  void _captureResizeBackgroundSnapshot() {
    if (!_hasCompiledBackgroundPasses || _resizeBackgroundSnapshot != null) {
      return;
    }
    if (!_isDirectModeActive) return;
    if (_directBackend case final DirectBackgroundSnapshotBackend snapBackend) {
      _resizeBackgroundSnapshot = snapBackend.takeDirectBackgroundSnapshot(
        widget.paneKey ?? '',
      );
    }
  }

  void _clearResizeBackgroundSnapshot() {
    final snapshot = _resizeBackgroundSnapshot;
    if (snapshot == null) return;
    _resizeBackgroundSnapshot = null;
    _scheduleImageDisposal(snapshot);
  }

  bool get _isResizeReleaseDeferred =>
      widget.controller?.ambientTicksPaused ?? false;

  void _maybeExitDeferredResizeBypass({required bool callSetState}) {
    if (!_resizeBypassActive ||
        _resizeDebounceTimer != null ||
        _isResizeReleaseDeferred) {
      return;
    }
    _exitResizeBypass(callSetState: callSetState);
  }

  void _onResizeDebounceFired() {
    _resizeDebounceTimer = null;
    if (!mounted) return;
    _maybeExitDeferredResizeBypass(callSetState: true);
  }

  void _exitResizeBypass({required bool callSetState}) {
    _resizeDebounceTimer?.cancel();
    _resizeDebounceTimer = null;
    if (!_resizeBypassActive) return;
    _resizeBypassActive = false;
    _clearResizeBackgroundSnapshot();
    if (!_isDirectModeActive) {
      if (_foregroundOutputImage != null) {
        _replaceForegroundOutputImage(null, notify: false);
      }
      if (_fallbackRegionImages.isNotEmpty) {
        _replaceFallbackRegionImages(
          const <RenderedShaderRegionImage>[],
          notify: false,
        );
      }
    }
    widget.watchdog?.setSuspended(false, source: _resizeWatchdogSource);
    _backgroundDirty = true;
    _childCaptureDirty = true;
    _regionFallbackDirty = true;
    _syncTicker();
    if (callSetState && mounted) {
      setState(() {});
    }
    _frameNotifier.notify();
    if (!_isDirectModeActive) {
      if (_hasActiveRegionSupport) {
        _scheduleRegionFallbackRender();
      }
      if (_hasCompiledForegroundPasses) {
        _scheduleForegroundRender();
      }
    }
  }

  void _invalidateDirectPriming({
    required bool clearAtlas,
    required bool clearExternalInputs,
  }) {
    _directPrimingSucceededWithoutFrame = false;
    _directPrepareGeneration++;
    _directPrepareInFlight = false;
    if (clearAtlas) {
      _lastPrimedAtlas = null;
    }
    if (clearExternalInputs) {
      _lastPrimedWallpaper = null;
      _lastPrimedKittyImages = Set<ui.Image>.identity();
    }
  }

  bool _shouldClearDirectFallbackOnUpdate({
    required bool controllerChanged,
    required bool backendChanged,
    required bool atlasChanged,
    required bool configChanged,
    required bool dprChanged,
  }) {
    if (controllerChanged || backendChanged) return true;
    return switch (_directFallbackReason) {
      _DirectFallbackReason.priming => atlasChanged || configChanged,
      _DirectFallbackReason.runtimeError => configChanged,
      _DirectFallbackReason.dprMismatch =>
        (dprChanged || atlasChanged) && _isAtlasDprMatched,
      _DirectFallbackReason.none || _DirectFallbackReason.canvasOnly => false,
    };
  }

  void _maybeRecoverDirectModeOnUpdate(TerminalShaderHost oldWidget) {
    final atlasChanged = !identical(oldWidget.atlasImage, widget.atlasImage);
    final controllerChanged = !identical(
      oldWidget.controller,
      widget.controller,
    );
    final configChanged = oldWidget.config != widget.config;
    final nextDirectBackend = _directBackend;
    final backendChanged = !identical(_lastDirectBackend, nextDirectBackend);
    _lastDirectBackend = nextDirectBackend;
    if (controllerChanged || backendChanged || atlasChanged || configChanged) {
      _invalidateDirectPriming(
        clearAtlas: controllerChanged || backendChanged || atlasChanged,
        clearExternalInputs: controllerChanged || backendChanged,
      );
    }
    if (!_directFallbackActive ||
        !_canUseDirectTerminalRender ||
        _directPrepareInFlight) {
      return;
    }
    if (_shouldClearDirectFallbackOnUpdate(
      controllerChanged: controllerChanged,
      backendChanged: backendChanged,
      atlasChanged: atlasChanged,
      configChanged: configChanged,
      dprChanged:
          oldWidget.atlasDevicePixelRatio != widget.atlasDevicePixelRatio,
    )) {
      _exitDirectFallback();
      return;
    }
    if (_directFallbackReason == _DirectFallbackReason.canvasOnly &&
        (atlasChanged || oldWidget.activitySignal != widget.activitySignal)) {
      _probeCanvasOnlyRecovery(callSetState: false);
    }
  }

  void _rebindListeners(TerminalShaderHost oldWidget) {
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller?.removeListener(_onControllerChanged);
      widget.controller?.addListener(_onControllerChanged);
      _lastKittyCacheLimitsGeneration =
          widget.controller?.kittyCacheLimitsGeneration ?? 0;
      _backgroundDirty = true;
      _childCaptureDirty = true;
      _frameNotifier.notify();
    }
    if (!identical(oldWidget.cliShaderRegistry, widget.cliShaderRegistry)) {
      oldWidget.cliShaderRegistry?.removeListener(_onControllerChanged);
      widget.cliShaderRegistry?.addListener(_onControllerChanged);
      _regionFallbackDirty = true;
      _childCaptureDirty = true;
      _frameNotifier.notify();
    }
    if (!identical(oldWidget.activityListenable, widget.activityListenable)) {
      oldWidget.activityListenable?.removeListener(_onExternalActivity);
      widget.activityListenable?.addListener(_onExternalActivity);
    }
    if (!identical(
      oldWidget.mouseLogicalListenable,
      widget.mouseLogicalListenable,
    )) {
      oldWidget.mouseLogicalListenable?.removeListener(_onMouseChanged);
      widget.mouseLogicalListenable?.addListener(_onMouseChanged);
    }
  }

  void _syncFocusTransition(TerminalShaderHost oldWidget) {
    if (oldWidget.isFocused == widget.isFocused) return;
    _isFocused = widget.isFocused;
    _timeFocusChange = _timeSeconds;
    _backgroundDirty = true;
    _childCaptureDirty = true;
    if (widget.config.animationMode == ShaderAnimationMode.onActivity) {
      _recordActivityBurst();
    }
    _frameNotifier.notify();
  }

  void _syncActivityAndDirtyFlags(TerminalShaderHost oldWidget) {
    final activityChanged = oldWidget.activitySignal != widget.activitySignal;
    final cursorChanged =
        oldWidget.cursorRectLogical != widget.cursorRectLogical ||
        oldWidget.cursorColorArgb != widget.cursorColorArgb ||
        oldWidget.cursorStyle != widget.cursorStyle ||
        oldWidget.cursorVisible != widget.cursorVisible;
    final configChanged =
        oldWidget.config != widget.config ||
        oldWidget.foregroundArgb != widget.foregroundArgb ||
        oldWidget.backgroundArgb != widget.backgroundArgb ||
        oldWidget.cellSizeLogical != widget.cellSizeLogical ||
        !identical(oldWidget.atlasImage, widget.atlasImage) ||
        oldWidget.atlasDevicePixelRatio != widget.atlasDevicePixelRatio ||
        oldWidget.directLogicalSize != widget.directLogicalSize ||
        oldWidget.gridOffset != widget.gridOffset;

    if (activityChanged || cursorChanged) {
      _recordActivityBurst();
    }
    if (activityChanged || cursorChanged || configChanged) {
      _childCaptureDirty = true;
      _backgroundDirty = true;
      _regionFallbackDirty = true;
      // Only update _cursorVisible here for ticker gating; defer cursor
      // position transitions to actual frame render so multiple updates before
      // VSync never shift an unrendered intermediate position into
      // _previousCursorXywh.
      _cursorVisible =
          widget.cursorVisibleProvider?.call() ?? widget.cursorVisible;
      _frameNotifier.notify();
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _backgroundDirty = true;
    _childCaptureDirty = true;
    _regionFallbackDirty = true;
    final nextDirectBackend = _directBackend;
    final backendChanged = !identical(_lastDirectBackend, nextDirectBackend);
    final nextLimitsGen = widget.controller?.kittyCacheLimitsGeneration ?? 0;
    final limitsChanged = nextLimitsGen != _lastKittyCacheLimitsGeneration;
    if (limitsChanged) {
      _lastKittyCacheLimitsGeneration = nextLimitsGen;
    }
    if (backendChanged) {
      _lastDirectBackend = nextDirectBackend;
      _clearResizeBackgroundSnapshot();
      _invalidateDirectPriming(clearAtlas: true, clearExternalInputs: true);
    } else if (limitsChanged) {
      _invalidateDirectPriming(clearAtlas: false, clearExternalInputs: false);
    }
    _maybeExitDeferredResizeBypass(callSetState: false);
    if (_directFallbackActive &&
        _canUseDirectTerminalRender &&
        !_directPrepareInFlight &&
        (backendChanged ||
            (_directFallbackReason != _DirectFallbackReason.canvasOnly &&
                _directFallbackReason != _DirectFallbackReason.runtimeError))) {
      _exitDirectFallback();
    }
    _syncWatchdogCustomShaders();
    _syncTicker();
    setState(() {});
    _frameNotifier.notify();
    if (!_resizeBypassActive &&
        !_isDirectModeActive &&
        _hasActiveRegionSupport) {
      _scheduleRegionFallbackRender();
    }
    if (!_resizeBypassActive &&
        !_isDirectModeActive &&
        _hasCompiledForegroundPasses) {
      _scheduleForegroundRender();
    }
  }

  void _onExternalActivity() {
    if (!mounted || (_isInactive && !_canUseDirectTerminalRender)) return;
    _backgroundDirty = true;
    _childCaptureDirty = true;
    _regionFallbackDirty = true;
    final prevVisible = _cursorVisible;
    // Sync visibility for ticker pause/resume, but do NOT shift cursor
    // coordinates here: rapid multi-chunk PTY writes within the same frame
    // (such as zsh/Powerlevel10k writing RPROMPT then moving back to the left
    // prompt) would otherwise record an unrendered cursor position as
    // iPreviousCursor before paint() even runs.
    _cursorVisible =
        widget.cursorVisibleProvider?.call() ?? widget.cursorVisible;
    if (prevVisible != _cursorVisible) {
      _syncTicker();
    }
    _recordActivityBurst();
    if (_resizeBypassActive) return;
    if (_isDirectModeActive) {
      _frameNotifier.notify();
      return;
    }
    if (_directFallbackActive &&
        _canUseDirectTerminalRender &&
        !_directPrepareInFlight &&
        _directFallbackReason == _DirectFallbackReason.canvasOnly) {
      _scheduleCanvasOnlyRecoveryProbe();
    }
    _frameNotifier.notify();
    if (_hasActiveRegionSupport) {
      _scheduleRegionFallbackRender();
    }
    if (!_hasCompiledForegroundPasses && _foregroundOutputImage != null) {
      _replaceForegroundOutputImage(null);
      setState(() {});
    }
    if (_hasCompiledForegroundPasses) {
      _scheduleForegroundRender();
    }
  }

  void _onMouseChanged() {
    if (!mounted || (_isInactive && !_canUseDirectTerminalRender)) return;
    if (!_hasAnyActiveMousePass) return;
    if (_lastLogicalSize.width > 0 && _lastLogicalSize.height > 0) {
      _syncMouseState(_lastLogicalSize);
    }
    _recordActivityBurst();
    if (_resizeBypassActive) return;
    if (_isDirectModeActive) {
      _frameNotifier.notify();
      return;
    }
    _dispatchFallbackMouseRepaint();
  }

  void _dispatchFallbackMouseRepaint() {
    final ctrl = widget.controller;
    final bgUsesMouse =
        ctrl != null &&
        _hasCompiledBackgroundPasses &&
        _specsHaveActiveMousePass(ctrl, widget.config.backgroundPasses);
    if (bgUsesMouse) {
      _backgroundDirty = true;
      _frameNotifier.notify();
    }
    final regionUsesMouse =
        _hasActiveRegionSupport &&
        (widget.cliShaderRegistry?.anyShaderUsesMouse ?? false);
    if (regionUsesMouse) {
      _regionFallbackDirty = true;
      _scheduleRegionFallbackRender();
    }
    if (!_hasCompiledForegroundPasses) return;
    final fgUsesMouse =
        ctrl != null &&
        _specsHaveActiveMousePass(ctrl, widget.config.foregroundPasses);
    if (bgUsesMouse || regionUsesMouse) {
      _childCaptureDirty = true;
    }
    if (fgUsesMouse || bgUsesMouse || regionUsesMouse) {
      _scheduleForegroundRender();
    }
  }

  void _syncMouseState(Size logicalSize) {
    final raw = widget.mouseLogicalListenable?.value;
    if (raw == null || raw.length < 4 || logicalSize.isEmpty) {
      _writeXywh(_paneMouseXyzw, 0.0, 0.0, 0.0, 0.0);
      return;
    }
    final lx = raw[0];
    final ly = raw[1];
    final rawZ = raw[2];
    final rawW = raw[3];
    if (!lx.isFinite ||
        !ly.isFinite ||
        (lx == 0.0 && ly == 0.0 && rawZ == 0.0 && rawW == 0.0)) {
      _writeXywh(_paneMouseXyzw, 0.0, 0.0, 0.0, 0.0);
      return;
    }
    final dpr = _devicePixelRatio;
    final physH = logicalSize.height * dpr;
    final mx = lx * dpr;
    final my = physH - ly * dpr;
    if (rawZ == 0.0 && rawW == 0.0) {
      _writeXywh(_paneMouseXyzw, mx, my, 0.0, 0.0);
      return;
    }
    final clickSign = (rawZ > 0.0 || rawW > 0.0) ? 1.0 : -1.0;
    final clickX = rawZ.abs() * dpr;
    final clickY = physH - rawW.abs() * dpr;
    _writeXywh(
      _paneMouseXyzw,
      mx,
      my,
      clickSign * (clickX > 0.0 ? clickX : 1e-3),
      clickSign * (clickY > 0.0 ? clickY : 1e-3),
    );
  }

  void _recordActivityBurst() {
    if (widget.config.animationMode != ShaderAnimationMode.onActivity) return;
    _hasRecentActivity = true;
    _activityTimer?.cancel();
    _activityTimer = Timer(widget.activityTimeout, _onActivityIdle);
    _syncTicker();
  }

  void _onActivityIdle() {
    _activityTimer = null;
    if (!mounted) return;
    _hasRecentActivity = false;
    _syncTicker();
  }

  void _syncTicker() {
    if (_shouldAnimate) {
      final ticker = _ticker ??= createTicker(_onTick);
      if (!ticker.isActive) {
        _lastTickElapsed = null;
        ticker.start();
      }
      return;
    }
    if (_ticker != null && _ticker!.isActive) {
      _ticker!.stop();
      _lastTickElapsed = null;
    }
  }

  double? _resolveEffectiveAmbientMaxFps() {
    final configured = widget.maxAmbientFps;
    final hasConfigured = configured != null && configured > 0.0;
    final throttled = widget.watchdog?.throttledPresetMaxFps;
    final hasThrottled = throttled != null && throttled > 0.0;
    if (hasConfigured && hasThrottled) {
      return configured < throttled ? configured : throttled;
    }
    if (hasConfigured) return configured;
    if (hasThrottled) return throttled;
    return null;
  }

  bool _shouldSkipThrottledTick(Duration elapsed, Duration? lastElapsed) {
    final maxFps = _resolveEffectiveAmbientMaxFps();
    if (lastElapsed == null || maxFps == null || maxFps <= 0.0) return false;
    // Allow a 10% vsync jitter tolerance so a 120 Hz display stays locked at
    // 120 FPS while a 240 Hz display smoothly decimates to 120 FPS.
    final minIntervalUs = (1e6 / maxFps * 0.90).round();
    final deltaUs = (elapsed - lastElapsed).inMicroseconds;
    return deltaUs >= 0 && deltaUs < minIntervalUs;
  }

  void _onTick(Duration elapsed) {
    if (!mounted || !_shouldAnimate) {
      _syncTicker();
      return;
    }
    final lastElapsed = _lastTickElapsed;
    if (_shouldSkipThrottledTick(elapsed, lastElapsed)) return;

    final deltaUs = lastElapsed == null
        ? elapsed.inMicroseconds
        : (elapsed - lastElapsed).inMicroseconds;
    final dt = (deltaUs / 1e6).clamp(0.0, 0.25);
    _lastTickElapsed = elapsed;
    _deltaSeconds = dt;
    _timeSeconds += dt;
    _frameIndex++;
    if (dt > 0.0) {
      _frameRate = (1.0 / dt).clamp(1.0, 240.0);
    }
    _dispatchTickFrame();
  }

  void _dispatchTickFrame() {
    if (_isDirectModeActive) {
      if (_hasCompiledBackgroundPasses ||
          _hasCompiledForegroundPasses ||
          _hasActiveRegionSupport) {
        _frameNotifier.notify();
      }
      return;
    }
    if (_hasCompiledBackgroundPasses) {
      _backgroundDirty = true;
      _frameNotifier.notify();
    }
    if (_hasActiveRegionSupport) {
      _regionFallbackDirty = true;
      _scheduleRegionFallbackRender();
    }
    if (!_hasCompiledForegroundPasses && _foregroundOutputImage != null) {
      _replaceForegroundOutputImage(null);
      setState(() {});
    }
    if (_hasCompiledForegroundPasses) {
      if (_hasCompiledBackgroundPasses || _hasActiveRegionSupport) {
        _childCaptureDirty = true;
      }
      _scheduleForegroundRender();
    }
  }

  void _syncCursorState(Size logicalSize) {
    final rect =
        widget.cursorRectLogicalProvider?.call() ?? widget.cursorRectLogical;
    final color =
        widget.cursorColorArgbProvider?.call() ?? widget.cursorColorArgb;
    final style = widget.cursorStyleProvider?.call() ?? widget.cursorStyle;
    final visible =
        widget.cursorVisibleProvider?.call() ?? widget.cursorVisible;
    if (!visible) {
      // Ignore hidden cursor jumps (e.g. shells hiding DECTCEM while painting
      // right prompts or status bars) so iPreviousCursor stays on the last
      // visible cursor position.
      _cursorVisible = false;
      return;
    }

    final dpr = _devicePixelRatio;
    final double left = rect == null ? 0.0 : rect.left * dpr;
    final double width = rect == null ? 0.0 : rect.width * dpr;
    final double height = rect == null ? 0.0 : rect.height * dpr;
    final double bottomY = rect == null
        ? 0.0
        : (logicalSize.height - rect.bottom) * dpr;

    if (!_cursorInitialized) {
      _writeXywh(_currentCursorXywh, left, bottomY, width, height);
      _writeXywh(_previousCursorXywh, left, bottomY, width, height);
      _currentCursorArgb = color;
      _previousCursorArgb = color;
      _currentCursorStyle = style;
      _cursorVisible = visible;
      _cursorInitialized = true;
      return;
    }

    final changed =
        _currentCursorXywh[0] != left ||
        _currentCursorXywh[1] != bottomY ||
        _currentCursorXywh[2] != width ||
        _currentCursorXywh[3] != height ||
        _currentCursorStyle != style ||
        _currentCursorArgb != color;
    if (changed) {
      _copyXywh(_currentCursorXywh, _previousCursorXywh);
      _previousCursorArgb = _currentCursorArgb;
      _writeXywh(_currentCursorXywh, left, bottomY, width, height);
      _currentCursorArgb = color;
      _currentCursorStyle = style;
      _timeCursorChange = _timeSeconds;
    }
    _cursorVisible = visible;
  }

  static void _writeXywh(
    Float32List dst,
    double x,
    double y,
    double w,
    double h,
  ) {
    dst[0] = x;
    dst[1] = y;
    dst[2] = w;
    dst[3] = h;
  }

  static void _copyXywh(Float32List src, Float32List dst) {
    dst[0] = src[0];
    dst[1] = src[1];
    dst[2] = src[2];
    dst[3] = src[3];
  }

  List<ShaderPassInvocation> _buildPassInvocations(
    List<ShaderPassSpec> specs,
    Size physicalSize,
  ) {
    final ctrl = widget.controller;
    if (ctrl == null || specs.isEmpty) return const <ShaderPassInvocation>[];
    final prefix = widget.paneKey == null ? '' : '${widget.paneKey}:';
    final invocations = <ShaderPassInvocation>[];
    for (final spec in specs) {
      if (_isPassElided(spec)) continue;
      final handle = ctrl.handleForPass(spec.id);
      if (handle == null) continue;
      invocations.add((
        handle: handle,
        uniforms: _buildUniforms(physicalSize, spec.params),
        prevFrameKey: '$prefix${spec.id}',
      ));
    }
    return invocations;
  }

  List<ShaderRegionPassInvocation> _buildRegionPassInvocations(
    List<ComputedShaderRegionLayout> layouts,
    double panePhysicalHeight,
  ) {
    final registry = widget.cliShaderRegistry;
    if (registry == null || layouts.isEmpty) {
      return const <ShaderRegionPassInvocation>[];
    }
    final prefix = widget.paneKey == null ? '' : '${widget.paneKey}:';
    final passes = <ShaderRegionPassInvocation>[];
    for (final layout in layouts) {
      final region = layout.region;
      final handle = registry.handleForShader(region.shaderId);
      if (handle == null) continue;
      final regionSize = Size(
        layout.physicalWidth.toDouble(),
        layout.physicalHeight.toDouble(),
      );
      final regionMouse = _acquireRegionFloat4Scratch();
      layout.writeRegionMouseXyzw(
        paneMouseXyzw: _paneMouseXyzw,
        panePhysicalHeight: panePhysicalHeight,
        out: regionMouse,
      );
      final regionCurCursor = _acquireRegionFloat4Scratch();
      layout.writeRegionCursorXywh(
        paneCursorXywh: _currentCursorXywh,
        panePhysicalHeight: panePhysicalHeight,
        out: regionCurCursor,
      );
      final regionPrevCursor = _acquireRegionFloat4Scratch();
      layout.writeRegionCursorXywh(
        paneCursorXywh: _previousCursorXywh,
        panePhysicalHeight: panePhysicalHeight,
        out: regionPrevCursor,
      );
      passes.add(
        ShaderRegionPassInvocation(
          regionId: layout.layoutId,
          shaderId: region.shaderId,
          handle: handle,
          uniforms: _buildUniforms(
            regionSize,
            region.params,
            regionRectOverride: layout.outputRectPhysical,
            mouseXyzwOverride: regionMouse,
            currentCursorOverride: regionCurCursor,
            previousCursorOverride: regionPrevCursor,
          ),
          stage: region.stage,
          zIndex: region.zIndex,
          prevFrameKey: '${prefix}region:${layout.layoutId}',
          outputRectPhysical: layout.outputRectPhysical,
        ),
      );
      if (passes.length >= ShaderRegion.maxRegionsPerPane) break;
    }
    return passes;
  }

  void _beginFrameUniformScratch() {
    _channelResScratchCursor = 0;
    _regionFloat4ScratchCursor = 0;
    final now = clock.now();
    _dateScratch[0] = now.year.toDouble();
    _dateScratch[1] = now.month.toDouble();
    _dateScratch[2] = now.day.toDouble();
    _dateScratch[3] =
        now.hour * 3600.0 +
        now.minute * 60.0 +
        now.second +
        now.millisecond / 1000.0;
  }

  Float32List _acquireRegionFloat4Scratch() {
    final idx = _regionFloat4ScratchCursor++;
    if (idx < _regionFloat4ScratchPool.length) {
      return _regionFloat4ScratchPool[idx];
    }
    final buf = Float32List(4);
    _regionFloat4ScratchPool.add(buf);
    return buf;
  }

  Float32List _acquireChannelResScratch(
    Size physicalSize,
    ui.Image? wallpaper,
  ) {
    final idx = _channelResScratchCursor++;
    final Float32List buf;
    if (idx < _channelResScratchPool.length) {
      buf = _channelResScratchPool[idx];
    } else {
      buf = Float32List(12);
      _channelResScratchPool.add(buf);
    }
    buf[0] = physicalSize.width;
    buf[1] = physicalSize.height;
    buf[2] = 1.0;
    buf[3] = wallpaper?.width.toDouble() ?? 0.0;
    buf[4] = wallpaper?.height.toDouble() ?? 0.0;
    buf[5] = wallpaper != null ? 1.0 : 0.0;
    return buf;
  }

  Uint32List? _resolveStablePalette256() {
    final input = widget.palette256Argb;
    if (identical(input, _lastRawPaletteInput) &&
        _cachedPalette256Argb != null) {
      return _cachedPalette256Argb;
    }
    _lastRawPaletteInput = input;
    if (input == null) {
      _cachedPalette256Argb = null;
      return null;
    }
    if (input.length == TerminalShaderUniforms.paletteLength) {
      _cachedPalette256Argb = input;
      return input;
    }
    final normalized = Uint32List(TerminalShaderUniforms.paletteLength);
    final count = input.length < normalized.length
        ? input.length
        : normalized.length;
    for (var i = 0; i < count; i++) {
      normalized[i] = input[i];
    }
    _cachedPalette256Argb = normalized;
    return normalized;
  }

  TerminalShaderUniforms _buildUniforms(
    Size physicalSize,
    Float32List params, {
    Rect? regionRectOverride,
    Float32List? mouseXyzwOverride,
    Float32List? currentCursorOverride,
    Float32List? previousCursorOverride,
  }) {
    final channels = _acquireChannelResScratch(
      physicalSize,
      _effectiveWallpaper,
    );

    return TerminalShaderUniforms.raw(
      width: physicalSize.width,
      height: physicalSize.height,
      timeSeconds: _timeSeconds,
      deltaSeconds: _deltaSeconds,
      frameIndex: _frameIndex,
      frameRate: _frameRate,
      currentCursorXywh: currentCursorOverride ?? _currentCursorXywh,
      previousCursorXywh: previousCursorOverride ?? _previousCursorXywh,
      currentCursorArgb: _currentCursorArgb,
      previousCursorArgb: _previousCursorArgb,
      currentCursorStyle: _currentCursorStyle,
      timeCursorChange: _timeCursorChange,
      cursorVisible: _cursorVisible,
      isFocused: _isFocused,
      timeFocusChange: _timeFocusChange,
      foregroundArgb: widget.foregroundArgb,
      backgroundArgb: widget.backgroundArgb,
      palette256Argb: _resolveStablePalette256(),
      regionRect:
          regionRectOverride ??
          Rect.fromLTWH(0.0, 0.0, physicalSize.width, physicalSize.height),
      cellSize: Size(
        widget.cellSizeLogical.width * _devicePixelRatio,
        widget.cellSizeLogical.height * _devicePixelRatio,
      ),
      params: params,
      mouseXyzw: mouseXyzwOverride ?? _paneMouseXyzw,
      dateYmdSec: _dateScratch,
      channelResolutions: channels,
    );
  }

  ui.Image? _renderBackgroundForPaint(Size logicalSize) {
    final tracing = ShaderPerfTrace.isEnabled;
    final spanStart = tracing
        ? ShaderPerfTrace.beginSpan('TerminalShaderHost.renderBackground')
        : 0;
    try {
      return _renderBackgroundForPaintImpl(logicalSize);
    } finally {
      if (tracing) {
        ShaderPerfTrace.endSpan(
          'TerminalShaderHost.renderBackground',
          spanStart,
        );
      }
    }
  }

  ui.Image? _renderBackgroundForPaintImpl(Size logicalSize) {
    _recordLogicalSize(logicalSize);
    if (!_hasCompiledBackgroundPasses) {
      return null;
    }
    if (_resizeBypassActive) {
      return _resizeBackgroundSnapshot ?? _backgroundOutputImage;
    }
    // Avoid submitting concurrent background GPU frames while direct resource
    // priming (which may invoke IO-thread ui.Image.toByteData on Windows) is
    // still in flight, preventing ANGLE/D3D11 Present-vs-readback deadlocks.
    if (_directPrepareInFlight) {
      return _backgroundOutputImage;
    }
    final physicalSize = Size(
      logicalSize.width * _devicePixelRatio,
      logicalSize.height * _devicePixelRatio,
    );
    if (physicalSize.width <= 0.0 || physicalSize.height <= 0.0) {
      return null;
    }
    final backend = widget.controller!.backend;
    if (backend.supportsSyncBackground) {
      _beginFrameUniformScratch();
      final invocations = _buildPassInvocations(
        widget.config.backgroundPasses,
        physicalSize,
      );
      if (invocations.isEmpty) {
        _backgroundDirty = false;
        _replaceBackgroundOutputImage(null, notify: false);
        return null;
      }
      final result = _tryRenderBackgroundSync(
        backend,
        invocations,
        physicalSize,
      );
      if (result.image != null) {
        _backgroundDirty = false;
        _replaceBackgroundOutputImage(result.image, notify: false);
        return result.image;
      }
      if (result.failed || _wasLastSyncFrameSkipped(backend)) {
        return _backgroundOutputImage;
      }
    }
    if (_backgroundDirty || _backgroundOutputImage == null) {
      _backgroundDirty = false;
      _scheduleAsyncBackgroundRender(physicalSize);
    }
    return _backgroundOutputImage;
  }

  ({ui.Image? image, bool failed}) _tryRenderBackgroundSync(
    TerminalShaderBackend backend,
    List<ShaderPassInvocation> invocations,
    Size physicalSize,
  ) {
    try {
      return (
        image: backend.renderBackgroundSync(
          passes: invocations,
          physicalSize: physicalSize,
          wallpaperImage: _effectiveWallpaper,
          watchdog: widget.watchdog,
        ),
        failed: false,
      );
    } on ShaderCompileException catch (error) {
      widget.controller?.reportRuntimeError(error);
      return (image: null, failed: true);
    } on Object catch (error) {
      widget.controller?.reportRuntimeError(
        ShaderCompileException(
          shaderId: invocations.first.handle.id,
          message: 'Background shader render failed: $error',
        ),
      );
      return (image: null, failed: true);
    }
  }

  void _recordLogicalSize(Size logicalSize) {
    final sizeChanged = logicalSize != _lastLogicalSize;
    _lastLogicalSize = logicalSize;
    _syncCursorState(logicalSize);
    _syncMouseState(logicalSize);
    _observePhysicalSize(logicalSize, duringPaint: true);
    if (sizeChanged) {
      _childCaptureDirty = true;
      _backgroundDirty = true;
    }
  }

  void _scheduleAsyncBackgroundRender(Size physicalSize) {
    _pendingAsyncBgPhysicalSize = physicalSize;
    if (_backgroundInFlight) {
      _backgroundPending = true;
      return;
    }
    if (_backgroundPostFrameScheduled) return;
    _backgroundPostFrameScheduled = true;
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.idle) {
      scheduleMicrotask(() {
        _backgroundPostFrameScheduled = false;
        unawaited(_runAsyncBackgroundPipeline());
      });
      return;
    }
    scheduler.addPostFrameCallback((_) {
      _backgroundPostFrameScheduled = false;
      unawaited(_runAsyncBackgroundPipeline());
    });
  }

  Future<void> _runAsyncBackgroundPipeline() async {
    if (!mounted ||
        _resizeBypassActive ||
        !_hasCompiledBackgroundPasses ||
        _isDirectModeActive ||
        _backgroundInFlight) {
      return;
    }
    final physicalSize = _pendingAsyncBgPhysicalSize;
    if (physicalSize.width <= 0.0 || physicalSize.height <= 0.0) return;

    _beginFrameUniformScratch();
    final invocations = _buildPassInvocations(
      widget.config.backgroundPasses,
      physicalSize,
    );
    if (invocations.isEmpty) {
      _replaceBackgroundOutputImage(null);
      return;
    }

    final controller = widget.controller;
    final paneKey = widget.paneKey;
    _backgroundInFlight = true;
    _backgroundPending = false;
    try {
      final nextImage = await controller!.backend.renderPassesAsync(
        passes: invocations,
        physicalSize: physicalSize,
        inputImage: null,
        wallpaperImage: _effectiveWallpaper,
        watchdog: widget.watchdog,
      );
      if (_discardStaleAsyncFallback(
        controller,
        paneKey,
        hasActivePasses: _hasCompiledBackgroundPasses,
      )) {
        nextImage?.dispose();
        return;
      }
      if (nextImage != null) {
        _replaceBackgroundOutputImage(nextImage);
      }
    } on ShaderCompileException catch (error) {
      widget.controller?.reportRuntimeError(error);
    } on Object catch (error) {
      widget.controller?.reportRuntimeError(
        ShaderCompileException(
          shaderId: invocations.first.handle.id,
          message: 'Background shader render failed: $error',
        ),
      );
    } finally {
      _backgroundInFlight = false;
      if (mounted &&
          _backgroundPending &&
          _hasCompiledBackgroundPasses &&
          !_isDirectModeActive) {
        _backgroundPending = false;
        _scheduleAsyncBackgroundRender(_pendingAsyncBgPhysicalSize);
      }
    }
  }

  void _onForegroundPaint(Size logicalSize) {
    _recordLogicalSize(logicalSize);
    if (_resizeBypassActive || !_hasCompiledForegroundPasses) return;
    if (_foregroundOutputImage == null || _childCaptureDirty) {
      _scheduleForegroundRender();
    }
  }

  void _scheduleForegroundRender() {
    if (!mounted || _resizeBypassActive || !_hasCompiledForegroundPasses) {
      return;
    }
    if (_foregroundInFlight) {
      _foregroundPending = true;
      return;
    }
    if (_foregroundPostFrameScheduled) return;
    _foregroundPostFrameScheduled = true;
    final scheduler = SchedulerBinding.instance;
    // Never capture in a microtask while _childCaptureDirty is true:
    // activityListenable notifies parent listeners before descendant
    // CustomPaint.markNeedsPaint runs, so debugNeedsPaint may still be false
    // until after the current synchronous notifyListeners() loop completes.
    if (scheduler.schedulerPhase == SchedulerPhase.idle &&
        !_childCaptureDirty &&
        _isCaptureBoundaryReady()) {
      scheduleMicrotask(() {
        _foregroundPostFrameScheduled = false;
        unawaited(_runForegroundPipeline());
      });
      return;
    }
    scheduler.addPostFrameCallback((_) {
      _foregroundPostFrameScheduled = false;
      unawaited(_runForegroundPipeline());
    });
    if (scheduler.schedulerPhase == SchedulerPhase.idle) {
      scheduler.ensureVisualUpdate();
    }
  }

  RenderRepaintBoundary? _readyCaptureBoundary() {
    final boundary =
        _captureBoundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null ||
        !boundary.attached ||
        !boundary.hasSize ||
        boundary.debugNeedsPaint) {
      return null;
    }
    return boundary;
  }

  bool _isCaptureBoundaryReady() => _readyCaptureBoundary() != null;

  Future<void> _runForegroundPipeline() async {
    if (!mounted ||
        _resizeBypassActive ||
        !_hasCompiledForegroundPasses ||
        _isDirectModeActive ||
        _foregroundInFlight) {
      return;
    }
    final boundary = _readyCaptureBoundary();
    if (boundary == null) return;

    final logicalSize = boundary.size;
    final physicalSize = Size(
      logicalSize.width * _devicePixelRatio,
      logicalSize.height * _devicePixelRatio,
    );
    if (physicalSize.width <= 0.0 || physicalSize.height <= 0.0) return;

    final sw = ShaderPerfTrace.isEnabled ? (Stopwatch()..start()) : null;
    _foregroundInFlight = true;
    _foregroundPending = false;
    try {
      await _executeForegroundPass(boundary, logicalSize, physicalSize);
    } on ShaderCompileException catch (error) {
      widget.controller?.reportRuntimeError(error);
    } on Object catch (error) {
      widget.controller?.reportRuntimeError(
        ShaderCompileException(
          shaderId: widget.config.foregroundPasses.first.id,
          message: 'Foreground shader render failed: $error',
        ),
      );
    } finally {
      _foregroundInFlight = false;
      if (sw != null) {
        sw.stop();
        ShaderPerfTrace.recordDurationUs(
          'TerminalShaderHost.foregroundPipeline',
          sw.elapsedMicroseconds,
        );
      }
      if (mounted &&
          _foregroundPending &&
          _hasCompiledForegroundPasses &&
          !_isDirectModeActive) {
        _foregroundPending = false;
        _scheduleForegroundRender();
      }
    }
  }

  Future<void> _executeForegroundPass(
    RenderRepaintBoundary boundary,
    Size logicalSize,
    Size physicalSize,
  ) async {
    await _ensureChildCapture(boundary, physicalSize);
    if (!mounted ||
        _resizeBypassActive ||
        !_hasCompiledForegroundPasses ||
        _isDirectModeActive) {
      return;
    }

    _lastLogicalSize = logicalSize;
    _syncCursorState(logicalSize);
    _syncMouseState(logicalSize);
    _beginFrameUniformScratch();
    final invocations = _buildPassInvocations(
      widget.config.foregroundPasses,
      physicalSize,
    );
    if (invocations.isEmpty) {
      _replaceForegroundOutputImage(null);
      return;
    }

    final controller = widget.controller;
    final paneKey = widget.paneKey;
    final nextImage = await controller!.backend.renderPassesAsync(
      passes: invocations,
      physicalSize: physicalSize,
      inputImage: _cachedChildCapture,
      wallpaperImage: _effectiveWallpaper,
      watchdog: widget.watchdog,
    );
    if (_discardStaleAsyncFallback(
      controller,
      paneKey,
      hasActivePasses: _hasCompiledForegroundPasses,
    )) {
      nextImage?.dispose();
      return;
    }
    if (nextImage != null) {
      _replaceForegroundOutputImage(nextImage);
    }
  }

  Future<void> _ensureChildCapture(
    RenderRepaintBoundary boundary,
    Size physicalSize,
  ) async {
    final needsCapture =
        _childCaptureDirty ||
        _cachedChildCapture == null ||
        _cachedChildPhysicalSize != physicalSize;
    if (!needsCapture) return;

    _childCaptureDirty = false;
    final captured = await boundary.toImage(pixelRatio: _devicePixelRatio);
    if (!mounted ||
        _resizeBypassActive ||
        !_hasCompiledForegroundPasses ||
        _isDirectModeActive) {
      captured.dispose();
      return;
    }
    final previous = _cachedChildCapture;
    _cachedChildCapture = captured;
    _cachedChildPhysicalSize = physicalSize;
    if (previous != null && !identical(previous, captured)) {
      _scheduleImageDisposal(previous);
    }
  }

  void _replaceBackgroundOutputImage(ui.Image? next, {bool notify = true}) {
    if (identical(_backgroundOutputImage, next)) return;
    final previous = _backgroundOutputImage;
    _backgroundOutputImage = next;
    if (notify) {
      _frameNotifier.notify();
    }
    if (previous != null) {
      _scheduleImageDisposal(previous);
    }
  }

  void _replaceForegroundOutputImage(ui.Image? next, {bool notify = true}) {
    if (identical(_foregroundOutputImage, next)) return;
    final previous = _foregroundOutputImage;
    _foregroundOutputImage = next;
    if (notify) {
      _frameNotifier.notify();
    }
    if (previous != null) {
      _scheduleImageDisposal(previous);
    }
  }

  void _scheduleImageDisposal(ui.Image image) {
    if (!mounted) {
      image.dispose();
      return;
    }
    _pendingImageDisposals.add(image);
    if (_postFrameDisposalScheduled) return;
    _postFrameDisposalScheduled = true;
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) => _flushPendingImageDisposals());
    if (scheduler.schedulerPhase == SchedulerPhase.idle) {
      scheduler.ensureVisualUpdate();
    }
  }

  void _flushPendingImageDisposals() {
    _postFrameDisposalScheduled = false;
    if (_pendingImageDisposals.isEmpty) return;
    for (final image in _pendingImageDisposals) {
      image.dispose();
    }
    _pendingImageDisposals.clear();
  }

  @override
  void dispose() {
    _activityTimer?.cancel();
    _activityTimer = null;
    _resizeDebounceTimer?.cancel();
    _resizeDebounceTimer = null;
    if (_resizeBypassActive) {
      _resizeBypassActive = false;
      widget.watchdog?.setSuspended(false, source: _resizeWatchdogSource);
    }
    _ticker?.dispose();
    _ticker = null;
    widget.controller?.removeListener(_onControllerChanged);
    widget.cliShaderRegistry?.removeListener(_onControllerChanged);
    widget.activityListenable?.removeListener(_onExternalActivity);
    widget.mouseLogicalListenable?.removeListener(_onMouseChanged);
    widget.watchdog?.setActiveCustomShaders(const <String>[], source: 'host');
    _releaseBackendPane(widget.controller, widget.paneKey);
    _directPrepareGeneration++;
    _directPrepareInFlight = false;
    _lastDirectBackend = null;
    _lastPrimedAtlas = null;
    _lastPrimedWallpaper = null;
    _lastPrimedKittyImages.clear();
    _lastWatchdogPassGenerations.clear();
    _backgroundOutputImage?.dispose();
    _backgroundOutputImage = null;
    _foregroundOutputImage?.dispose();
    _foregroundOutputImage = null;
    _directOutputImage?.dispose();
    _directOutputImage = null;
    _resizeBackgroundSnapshot?.dispose();
    _resizeBackgroundSnapshot = null;
    for (final region in _fallbackRegionImages) {
      region.image.dispose();
    }
    _fallbackRegionImages = const <RenderedShaderRegionImage>[];
    _cachedChildCapture?.dispose();
    _cachedChildCapture = null;
    _flushPendingImageDisposals();
    _frameNotifier.dispose();
    super.dispose();
  }

  ui.Image? _renderDirectForPaint(Size logicalSize) {
    final tracing = ShaderPerfTrace.isEnabled;
    final spanStart = tracing
        ? ShaderPerfTrace.beginSpan('TerminalShaderHost.renderDirect')
        : 0;
    try {
      return _renderDirectForPaintImpl(logicalSize);
    } finally {
      if (tracing) {
        ShaderPerfTrace.endSpan('TerminalShaderHost.renderDirect', spanStart);
      }
    }
  }

  ui.Image? _renderDirectForPaintImpl(Size logicalSize) {
    if (logicalSize.isEmpty) return null;
    _recordLogicalSize(logicalSize);
    if (_resizeBypassActive) return null;

    final backend = _directBackend;
    final atlasImage = widget.atlasImage;
    final provider = widget.directTerminalBatchProvider;
    if (backend == null || atlasImage == null || provider == null) {
      _enterDirectFallbackPostFrame(_DirectFallbackReason.priming);
      return _directBridgeImageFor(logicalSize);
    }
    if (!_isAtlasDprMatched) {
      _enterDirectFallbackPostFrame(_DirectFallbackReason.dprMismatch);
      return _directBridgeImageFor(logicalSize);
    }

    final physicalSize = Size(
      logicalSize.width * _devicePixelRatio,
      logicalSize.height * _devicePixelRatio,
    );
    if (physicalSize.isEmpty) return null;

    final batch = provider(logicalSize, _devicePixelRatio);
    if (batch == null || batch.hasCanvasOnlyContent) {
      _directPrimingSucceededWithoutFrame = false;
      _enterDirectFallbackPostFrame(_DirectFallbackReason.canvasOnly);
      return _directBridgeImageFor(logicalSize);
    }
    if (batch.hasPendingKittyDecode) {
      final bridge = _directBridgeImageFor(logicalSize);
      if (bridge != null) return bridge;
    }

    _beginFrameUniformScratch();
    final layouts =
        widget.regionLayoutsProvider?.call(logicalSize, _devicePixelRatio) ??
        const <ComputedShaderRegionLayout>[];
    final regionPasses = _buildRegionPassInvocations(
      layouts,
      physicalSize.height,
    );
    final paneKey = widget.paneKey ?? '';
    final effectiveBatch = regionPasses.isEmpty && batch.paneKey == paneKey
        ? batch
        : batch.withDynamicSlices(regionPasses: regionPasses, paneKey: paneKey);

    final bgInvocations = _hasCompiledBackgroundPasses
        ? _buildPassInvocations(widget.config.backgroundPasses, physicalSize)
        : const <ShaderPassInvocation>[];
    final fgInvocations = _hasCompiledForegroundPasses
        ? _buildPassInvocations(widget.config.foregroundPasses, physicalSize)
        : const <ShaderPassInvocation>[];

    final result = _tryRenderDirectSync(
      backend: backend,
      backgroundPasses: bgInvocations,
      foregroundPasses: fgInvocations,
      physicalSize: physicalSize,
      atlasImage: atlasImage,
      batch: effectiveBatch,
    );
    return _handleDirectSyncOutcome(
      result: result,
      backend: backend,
      atlasImage: atlasImage,
      batch: batch,
      logicalSize: logicalSize,
    );
  }

  ui.Image? _handleDirectSyncOutcome({
    required ({ui.Image? image, bool failed}) result,
    required DirectTerminalShaderBackend backend,
    required ui.Image atlasImage,
    required GpuAtlasQuadBatch batch,
    required Size logicalSize,
  }) {
    if (result.image != null) {
      _directPrimingSucceededWithoutFrame = false;
      _directOutputLogicalSize = logicalSize;
      _replaceDirectOutputImage(result.image);
      return result.image;
    }
    if (result.failed) {
      _directPrimingSucceededWithoutFrame = false;
      _enterDirectFallbackPostFrame(_DirectFallbackReason.runtimeError);
      return _directBridgeImageFor(logicalSize);
    }
    if (_wasLastSyncFrameSkipped(backend)) {
      return _directBridgeImageFor(logicalSize);
    }
    if (_directPrepareInFlight) {
      _enterDirectFallbackPostFrame(_DirectFallbackReason.priming);
      return _directBridgeImageFor(logicalSize);
    }
    final hasUnprimedInput =
        !identical(atlasImage, _lastPrimedAtlas) ||
        !identical(_effectiveWallpaper, _lastPrimedWallpaper) ||
        _hasUnprimedKittyImages(batch);
    if (_directPrimingSucceededWithoutFrame && !hasUnprimedInput) {
      _directPrimingSucceededWithoutFrame = false;
      _enterDirectFallbackPostFrame(_DirectFallbackReason.runtimeError);
      return _directBridgeImageFor(logicalSize);
    }
    _prepareDirectResourcesAsync(backend, atlasImage, batch);
    _enterDirectFallbackPostFrame(_DirectFallbackReason.priming);
    return _directBridgeImageFor(logicalSize);
  }

  static bool _wasLastSyncFrameSkipped(TerminalShaderBackend backend) =>
      switch (backend) {
        final DiagnosableShaderBackend diagnosable =>
          diagnosable.readDiagnostics().lastSyncFrameSkipped,
        _ => false,
      };

  ({ui.Image? image, bool failed}) _tryRenderDirectSync({
    required DirectTerminalShaderBackend backend,
    required List<ShaderPassInvocation> backgroundPasses,
    required List<ShaderPassInvocation> foregroundPasses,
    required Size physicalSize,
    required ui.Image atlasImage,
    required GpuAtlasQuadBatch batch,
  }) {
    try {
      return (
        image: backend.renderTerminalFrameSync(
          backgroundPasses: backgroundPasses,
          foregroundPasses: foregroundPasses,
          physicalSize: physicalSize,
          atlasImage: atlasImage,
          batch: batch,
          wallpaperImage: _effectiveWallpaper,
          watchdog: widget.watchdog,
        ),
        failed: false,
      );
    } on ShaderCompileException catch (error) {
      widget.controller?.reportRuntimeError(error);
      return (image: null, failed: true);
    } on Object catch (error) {
      final firstId = foregroundPasses.isNotEmpty
          ? foregroundPasses.first.handle.id
          : (backgroundPasses.isNotEmpty
                ? backgroundPasses.first.handle.id
                : 'direct_gpu_atlas');
      widget.controller?.reportRuntimeError(
        ShaderCompileException(
          shaderId: firstId,
          message: 'Direct GPU terminal render failed: $error',
        ),
      );
      return (image: null, failed: true);
    }
  }

  bool _hasUnprimedKittyImages(GpuAtlasQuadBatch batch) =>
      batch.underBgKittyQuads.any(
        (q) => q.image != null && !_lastPrimedKittyImages.contains(q.image),
      ) ||
      batch.bgKittyQuads.any(
        (q) => q.image != null && !_lastPrimedKittyImages.contains(q.image),
      ) ||
      batch.kittyQuads.any(
        (q) => q.image != null && !_lastPrimedKittyImages.contains(q.image),
      );

  void _prepareDirectResourcesAsync(
    DirectTerminalShaderBackend backend,
    ui.Image atlasImage,
    GpuAtlasQuadBatch batch,
  ) {
    if (_directPrepareInFlight) return;
    _directPrepareInFlight = true;
    _syncTicker();
    final generation = ++_directPrepareGeneration;
    final wallpaper = _effectiveWallpaper;
    final kittyImages = <ui.Image>[
      for (final quad in batch.underBgKittyQuads) ?quad.image,
      for (final quad in batch.bgKittyQuads) ?quad.image,
      for (final quad in batch.kittyQuads) ?quad.image,
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _directPrepareGeneration) return;
      if (!identical(_directBackend, backend)) {
        _directPrepareInFlight = false;
        _syncTicker();
        return;
      }
      unawaited(
        backend
            .prepareDirectResources(
              atlasImage: atlasImage,
              wallpaperImage: wallpaper,
              kittyImages: kittyImages,
            )
            .then(
              (ready) => _handleDirectPrepareComplete(
                backend: backend,
                generation: generation,
                ready: ready,
                atlasImage: atlasImage,
                wallpaper: wallpaper,
                kittyImages: kittyImages,
              ),
            )
            .catchError((Object _) => _handleDirectPrepareError(generation)),
      );
    });
  }

  void _handleDirectPrepareComplete({
    required DirectTerminalShaderBackend backend,
    required int generation,
    required bool ready,
    required ui.Image atlasImage,
    required ui.Image? wallpaper,
    required List<ui.Image> kittyImages,
  }) {
    if (!mounted || generation != _directPrepareGeneration) {
      return;
    }
    _directPrepareInFlight = false;
    _syncTicker();
    if (!identical(_directBackend, backend)) {
      if (_directFallbackReason == _DirectFallbackReason.priming) {
        _directFallbackReason = _DirectFallbackReason.none;
      }
      setState(() {});
      _frameNotifier.notify();
      return;
    }
    if (!ready) {
      if (_directFallbackActive) {
        _frameNotifier.notify();
      }
      return;
    }
    _lastPrimedAtlas = atlasImage;
    _lastPrimedWallpaper = wallpaper;
    _lastPrimedKittyImages = Set<ui.Image>.identity()..addAll(kittyImages);
    _directPrimingSucceededWithoutFrame = true;
    if (_directFallbackReason == _DirectFallbackReason.priming) {
      _directFallbackReason = _DirectFallbackReason.none;
      if (_directFallbackActive) {
        setState(_exitDirectFallback);
        _notifyDirectFallbackIfChanged();
      }
    }
    _frameNotifier.notify();
  }

  void _handleDirectPrepareError(int generation) {
    if (!mounted || generation != _directPrepareGeneration) return;
    _directPrepareInFlight = false;
    _syncTicker();
    if (_directFallbackActive) {
      _frameNotifier.notify();
    }
  }

  void _enterDirectFallbackPostFrame(_DirectFallbackReason reason) {
    _directFallbackReason = reason;
    if (_directFallbackActive || _directFallbackScheduled) return;
    _directFallbackScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _directFallbackScheduled = false;
      if (!mounted ||
          _directFallbackActive ||
          _directFallbackReason == _DirectFallbackReason.none) {
        return;
      }
      if (!_canUseDirectTerminalRender) return;
      setState(() {
        _directFallbackActive = true;
      });
      _replaceDirectOutputImage(null);
      _notifyDirectFallbackIfChanged();
      if (_hasActiveRegionSupport) {
        _regionFallbackDirty = true;
        _scheduleRegionFallbackRender();
      }
      if (_hasCompiledForegroundPasses) {
        _childCaptureDirty = true;
        _scheduleForegroundRender();
      }
    });
  }

  void _onRegionFallbackPaint(Size logicalSize) {
    _recordLogicalSize(logicalSize);
    if (_resizeBypassActive || !_hasActiveRegionSupport) return;
    if (_regionFallbackDirty || _fallbackRegionImages.isEmpty) {
      _scheduleRegionFallbackRender();
    }
  }

  void _scheduleRegionFallbackRender() {
    if (!mounted ||
        _resizeBypassActive ||
        !_hasActiveRegionSupport ||
        _isDirectModeActive) {
      return;
    }
    if (_regionFallbackInFlight) {
      _regionFallbackPending = true;
      return;
    }
    if (_regionFallbackPostFrameScheduled) return;
    _regionFallbackPostFrameScheduled = true;
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.idle) {
      scheduleMicrotask(() {
        _regionFallbackPostFrameScheduled = false;
        unawaited(_runRegionFallbackPipeline());
      });
      return;
    }
    scheduler.addPostFrameCallback((_) {
      _regionFallbackPostFrameScheduled = false;
      unawaited(_runRegionFallbackPipeline());
    });
  }

  Future<void> _runRegionFallbackPipeline() async {
    if (!mounted ||
        _resizeBypassActive ||
        !_hasActiveRegionSupport ||
        _isDirectModeActive ||
        _regionFallbackInFlight) {
      return;
    }
    final renderer = widget.regionFallbackRenderer;
    final layoutProvider = widget.regionLayoutsProvider;
    final logicalSize = _lastLogicalSize.isEmpty
        ? (widget.directLogicalSize ?? Size.zero)
        : _lastLogicalSize;
    if (renderer == null || layoutProvider == null || logicalSize.isEmpty) {
      return;
    }
    _syncCursorState(logicalSize);
    _syncMouseState(logicalSize);
    _beginFrameUniformScratch();
    final layouts = layoutProvider(logicalSize, _devicePixelRatio);
    final passes = _buildRegionPassInvocations(
      layouts,
      logicalSize.height * _devicePixelRatio,
    );
    if (passes.isEmpty) {
      _replaceFallbackRegionImages(const <RenderedShaderRegionImage>[]);
      return;
    }

    final controller = widget.controller;
    final paneKey = widget.paneKey;
    _regionFallbackInFlight = true;
    _regionFallbackPending = false;
    _regionFallbackDirty = false;
    try {
      final backend = controller!.backend;
      final rendered = await renderer(
        backend,
        passes,
        layouts,
        _devicePixelRatio,
        _effectiveWallpaper,
      );
      if (_discardStaleAsyncFallback(
        controller,
        paneKey,
        hasActivePasses: true,
      )) {
        for (final item in rendered) {
          item.image.dispose();
        }
        return;
      }
      _replaceFallbackRegionImages(rendered);
      if (_hasCompiledForegroundPasses) {
        _childCaptureDirty = true;
        _scheduleForegroundRender();
      }
    } on Object catch (error) {
      widget.controller?.reportRuntimeError(
        ShaderCompileException(
          shaderId: passes.first.shaderId,
          message: 'Region fallback shader render failed: $error',
        ),
      );
    } finally {
      _regionFallbackInFlight = false;
      if (mounted && _regionFallbackPending && _hasActiveRegionSupport) {
        _regionFallbackPending = false;
        _scheduleRegionFallbackRender();
      }
    }
  }

  void _replaceFallbackRegionImages(
    List<RenderedShaderRegionImage> next, {
    bool notify = true,
  }) {
    final previous = _fallbackRegionImages;
    _fallbackRegionImages = next;
    if (notify) {
      _frameNotifier.notify();
    }
    for (final old in previous) {
      _scheduleImageDisposal(old.image);
    }
  }

  void _scheduleCanvasOnlyRecoveryProbe() {
    if (_canvasOnlyRecoveryProbeScheduled) return;
    _canvasOnlyRecoveryProbeScheduled = true;
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) {
      _canvasOnlyRecoveryProbeScheduled = false;
      if (!mounted ||
          !_directFallbackActive ||
          !_canUseDirectTerminalRender ||
          _directPrepareInFlight ||
          _directFallbackReason != _DirectFallbackReason.canvasOnly) {
        return;
      }
      _probeCanvasOnlyRecovery(callSetState: true);
    });
    if (scheduler.schedulerPhase == SchedulerPhase.idle ||
        scheduler.schedulerPhase == SchedulerPhase.postFrameCallbacks) {
      scheduler.ensureVisualUpdate();
    }
  }

  void _handlePaneKeyOrControllerRebind(TerminalShaderHost oldWidget) {
    final oldPaneKey = oldWidget.paneKey;
    final paneKeyChanged = oldPaneKey != widget.paneKey;
    final controllerChanged = !identical(
      oldWidget.controller,
      widget.controller,
    );
    if (paneKeyChanged || controllerChanged) {
      _clearResizeBackgroundSnapshot();
      _releaseBackendPane(oldWidget.controller, oldPaneKey);
    }
    if (!paneKeyChanged) return;
    _replaceDirectOutputImage(null);
    _releaseFallbackImages();
    _backgroundDirty = true;
    _childCaptureDirty = true;
    _regionFallbackDirty = true;
    _frameNotifier.notify();
  }

  void _exitDirectFallback() {
    _directFallbackActive = false;
    _directFallbackReason = _DirectFallbackReason.none;
    _releaseFallbackResources();
  }

  void _releaseFallbackImages() {
    _replaceBackgroundOutputImage(null, notify: false);
    _replaceForegroundOutputImage(null, notify: false);
    if (_fallbackRegionImages.isNotEmpty) {
      _replaceFallbackRegionImages(
        const <RenderedShaderRegionImage>[],
        notify: false,
      );
    }
    final capture = _cachedChildCapture;
    if (capture != null) {
      _cachedChildCapture = null;
      _cachedChildPhysicalSize = Size.zero;
      _scheduleImageDisposal(capture);
    }
  }

  void _releaseFallbackResources() {
    _releaseFallbackImages();
    _releaseBackendPane(widget.controller, widget.paneKey, fallbackOnly: true);
  }

  bool _discardStaleAsyncFallback(
    TerminalShaderController? controller,
    String? paneKey, {
    required bool hasActivePasses,
  }) {
    final rebound =
        !mounted ||
        !identical(widget.controller, controller) ||
        widget.paneKey != paneKey;
    if (rebound || _isDirectModeActive) {
      _releaseBackendPane(controller, paneKey, fallbackOnly: true);
      return true;
    }
    return !hasActivePasses;
  }

  static void _releaseBackendPane(
    TerminalShaderController? controller,
    String? paneKey, {
    bool fallbackOnly = false,
  }) {
    if (paneKey == null || paneKey.isEmpty) return;
    controller?.releasePane(paneKey, fallbackOnly: fallbackOnly);
  }

  bool _probeCanvasOnlyRecovery({required bool callSetState}) {
    final provider = widget.directTerminalBatchProvider;
    final size = widget.directLogicalSize;
    if (provider == null || size == null || size.isEmpty) return false;
    final probe = provider(size, _devicePixelRatio);
    if (probe == null || probe.hasCanvasOnlyContent) return false;
    if (callSetState) {
      setState(_exitDirectFallback);
    } else {
      _exitDirectFallback();
    }
    _notifyDirectFallbackIfChanged();
    _frameNotifier.notify();
    return true;
  }

  ui.Image? _directBridgeImageFor(Size logicalSize) =>
      _directOutputLogicalSize == logicalSize ? _directOutputImage : null;

  void _replaceDirectOutputImage(ui.Image? next) {
    final previous = _directOutputImage;
    if (identical(previous, next)) return;
    _directOutputImage = next;
    if (previous != null) {
      _scheduleImageDisposal(previous);
    }
  }

  List<RenderedShaderRegionImage> _visibleRegionImages() => _resizeBypassActive
      ? const <RenderedShaderRegionImage>[]
      : _fallbackRegionImages;

  ui.Image? _visibleForegroundImage() =>
      !_resizeBypassActive && _hasCompiledForegroundPasses
      ? _foregroundOutputImage
      : null;

  ui.Image? _renderResizeBypassBackground(Size size) {
    _recordLogicalSize(size);
    return _currentResizeBackgroundImage;
  }

  Widget _buildResizeBypassWidget() {
    final wallpaper = _effectiveWallpaper;
    final fallbackBgColor = wallpaper == null && _hasCompiledBackgroundPasses
        ? Color(widget.backgroundArgb)
        : null;
    final needsBgPainter =
        _currentResizeBackgroundImage != null ||
        wallpaper != null ||
        fallbackBgColor != null ||
        widget.directLogicalSize == null;
    final Widget content = needsBgPainter
        ? Stack(
            fit: StackFit.passthrough,
            children: <Widget>[
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _BackgroundShaderPainter(
                      repaint: _frameNotifier,
                      wallpaper: wallpaper,
                      fallbackBackgroundColor: fallbackBgColor,
                      renderBackground: _renderResizeBypassBackground,
                    ),
                  ),
                ),
              ),
              widget.child,
            ],
          )
        : widget.child;
    final logicalSize = widget.directLogicalSize;
    return logicalSize != null && !logicalSize.isEmpty
        ? SizedBox.fromSize(size: logicalSize, child: content)
        : content;
  }

  @override
  Widget build(BuildContext context) {
    _notifyDirectFallbackIfChanged();
    if (_resizeBypassActive) {
      return _buildResizeBypassWidget();
    }
    if (_isDirectModeActive) {
      final logicalSize = widget.directLogicalSize!;
      return SizedBox.fromSize(
        size: logicalSize,
        child: RepaintBoundary(
          child: CustomPaint(
            size: logicalSize,
            painter: _DirectTerminalPainter(
              repaint: _frameNotifier,
              renderDirect: _renderDirectForPaint,
              backgroundColor: Color(widget.backgroundArgb | 0xFF000000),
            ),
          ),
        ),
      );
    }
    if (_isInactive) {
      return widget.child;
    }

    final hasBackground =
        _effectiveWallpaper != null || _hasCompiledBackgroundPasses;
    final hasRegions = _hasActiveRegionSupport;
    final Widget baseLayer = (hasBackground || hasRegions)
        ? Stack(
            fit: StackFit.passthrough,
            children: <Widget>[
              if (hasBackground)
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _BackgroundShaderPainter(
                        repaint: _frameNotifier,
                        wallpaper: _effectiveWallpaper,
                        renderBackground: _renderBackgroundForPaint,
                      ),
                    ),
                  ),
                ),
              if (hasRegions)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _RegionFallbackOverlayPainter(
                        repaint: _frameNotifier,
                        imagesProvider: _visibleRegionImages,
                        underGlyphsOnly: true,
                        onPaintSize: _onRegionFallbackPaint,
                      ),
                    ),
                  ),
                ),
              widget.child,
              if (hasRegions)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _RegionFallbackOverlayPainter(
                        repaint: _frameNotifier,
                        imagesProvider: _visibleRegionImages,
                        underGlyphsOnly: false,
                        onPaintSize: _onRegionFallbackPaint,
                      ),
                    ),
                  ),
                ),
            ],
          )
        : widget.child;

    if (!_hasCompiledForegroundPasses) {
      return baseLayer;
    }

    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        RepaintBoundary(key: _captureBoundaryKey, child: baseLayer),
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _ForegroundShaderPainter(
                  repaint: _frameNotifier,
                  imageProvider: _visibleForegroundImage,
                  backgroundColor: Color(widget.backgroundArgb | 0xFF000000),
                  onPaintSize: _onForegroundPaint,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

final class _ShaderFrameNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

enum _DirectFallbackReason {
  none,
  priming,
  canvasOnly,
  dprMismatch,
  runtimeError,
}

final class _DirectTerminalPainter extends CustomPainter {
  final ui.Image? Function(Size logicalSize) renderDirect;
  final Color backgroundColor;

  static final Paint _imagePaint = Paint()..filterQuality = FilterQuality.none;

  _DirectTerminalPainter({
    required Listenable repaint,
    required this.renderDirect,
    required this.backgroundColor,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final image = renderDirect(size);
    if (image == null) {
      canvas.drawRect(Offset.zero & size, Paint()..color = backgroundColor);
      return;
    }
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0.0, 0.0, image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      _imagePaint,
    );
  }

  @override
  bool? hitTest(Offset position) => true;

  @override
  bool shouldRepaint(covariant _DirectTerminalPainter oldDelegate) =>
      oldDelegate.backgroundColor != backgroundColor;
}

final class _BackgroundShaderPainter extends CustomPainter {
  final ui.Image? wallpaper;
  final Color? fallbackBackgroundColor;
  final ui.Image? Function(Size logicalSize) renderBackground;

  static final Paint _imagePaint = Paint()..filterQuality = FilterQuality.low;

  _BackgroundShaderPainter({
    required Listenable repaint,
    required this.wallpaper,
    this.fallbackBackgroundColor,
    required this.renderBackground,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rendered = renderBackground(size);
    if (rendered != null) {
      canvas.drawImageRect(
        rendered,
        Rect.fromLTWH(
          0.0,
          0.0,
          rendered.width.toDouble(),
          rendered.height.toDouble(),
        ),
        Offset.zero & size,
        _imagePaint,
      );
      return;
    }
    final fallbackWallpaper = wallpaper;
    if (fallbackWallpaper != null) {
      _paintCoverImage(canvas, fallbackWallpaper, size);
      return;
    }
    final bgColor = fallbackBackgroundColor;
    if (bgColor != null) {
      canvas.drawRect(Offset.zero & size, Paint()..color = bgColor);
    }
  }

  static void _paintCoverImage(Canvas canvas, ui.Image image, Size targetSize) {
    final imageSize = Size(image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(BoxFit.cover, imageSize, targetSize);
    final srcRect = Alignment.center.inscribe(
      fitted.source,
      Offset.zero & imageSize,
    );
    final dstRect = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & targetSize,
    );
    canvas.drawImageRect(image, srcRect, dstRect, _imagePaint);
  }

  @override
  bool shouldRepaint(covariant _BackgroundShaderPainter oldDelegate) =>
      !identical(oldDelegate.wallpaper, wallpaper) ||
      oldDelegate.fallbackBackgroundColor != fallbackBackgroundColor;
}

final class _ForegroundShaderPainter extends CustomPainter {
  final ui.Image? Function() imageProvider;
  final Color backgroundColor;
  final void Function(Size logicalSize) onPaintSize;

  static final Paint _imagePaint = Paint()..filterQuality = FilterQuality.low;

  _ForegroundShaderPainter({
    required Listenable repaint,
    required this.imageProvider,
    required this.backgroundColor,
    required this.onPaintSize,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    onPaintSize(size);
    final image = imageProvider();
    if (image == null) return;
    // Occlude the live un-shaded baseLayer underneath so translucent foreground
    // outputs (e.g. scanline with backgroundOpacity < 1.0) or distorted passes
    // (e.g. crt_lottes) never let a stale/raw cursor bleed through.
    canvas.drawRect(Offset.zero & size, Paint()..color = backgroundColor);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0.0, 0.0, image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      _imagePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ForegroundShaderPainter oldDelegate) =>
      oldDelegate.backgroundColor != backgroundColor;
}

final class _RegionFallbackOverlayPainter extends CustomPainter {
  final List<RenderedShaderRegionImage> Function() imagesProvider;
  final bool underGlyphsOnly;
  final void Function(Size logicalSize) onPaintSize;

  static final Paint _imagePaint = Paint()..filterQuality = FilterQuality.low;

  _RegionFallbackOverlayPainter({
    required Listenable repaint,
    required this.imagesProvider,
    required this.underGlyphsOnly,
    required this.onPaintSize,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    onPaintSize(size);
    final images = imagesProvider();
    if (images.isEmpty) return;
    canvas.save();
    try {
      canvas.clipRect(Offset.zero & size);
      for (final item in images) {
        final isUnder = item.stage == ShaderRegionStage.underGlyphs;
        if (isUnder != underGlyphsOnly) continue;
        final img = item.image;
        canvas.drawImageRect(
          img,
          Rect.fromLTWH(0.0, 0.0, img.width.toDouble(), img.height.toDouble()),
          item.outputRectLogical,
          _imagePaint,
        );
      }
    } finally {
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _RegionFallbackOverlayPainter oldDelegate) =>
      oldDelegate.underGlyphsOnly != underGlyphsOnly;
}
