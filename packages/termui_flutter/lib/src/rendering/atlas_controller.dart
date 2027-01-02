import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';
import 'package:termui/perf/tracer.dart';
import 'package:termui/ui/buffer.dart';
import 'package:termui/ui/glyph_cell_list.dart';
import 'package:termui/ui/style.dart';
import 'package:termui/ui/terminal_palette.dart';
import 'package:termui/ui/widgets/display/kitty_image.dart';

import '../util/font_helper.dart';
import 'atlas.dart';
import 'atlas_quad_table.dart';
import 'painter.dart';

/// Shared GPU texture atlas and bounded fallback/ligature painter controller.
///
/// Multiple `TerminalSurface` panes can share a single [GlyphAtlasController]
/// so they rasterize from one shared [GlyphAtlas] GPU image. Superseded
/// [GlyphAtlas] instances and evicted [TextPainter] caches are disposed in a
/// post-frame callback after [notifyListeners] so sibling panes never paint a
/// disposed texture or painter mid-frame.
final class GlyphAtlasController extends ChangeNotifier {
  /// Maximum cached fallback [TextPainter] entries before LRU eviction.
  static const int maxFallbackPainters = 256;

  /// Maximum cached ligature [TextPainter] entries before LRU eviction.
  static const int maxLigaturePainters = 128;

  static final int _traceRecreateAtlasId = Tracer.registerString(
    'GlyphAtlasController:recreateAtlas',
  );
  static final int _traceTriggerAtlasUpdateId = Tracer.registerString(
    'GlyphAtlasController:triggerAtlasUpdate',
  );

  double _fontSize;
  double _lineHeight;
  String _fontFamily;
  List<String>? _fontFamilyFallback;
  Map<GlyphStyleVariant, String>? _fontFamilyByVariant;
  double _devicePixelRatio;

  GlyphAtlas? _atlas;
  int _generationId = 0;
  bool _isDisposed = false;
  bool _isUpdatingAtlas = false;
  bool _atlasUpdateScheduled = false;
  bool _webFontsWaitStarted = false;
  bool _postFrameDisposalScheduled = false;
  Future<void>? _initFuture;

  int _createdAtlasCount = 0;
  int _disposedAtlasCount = 0;
  int _ensureInitializedCalls = 0;
  int _setDevicePixelRatioCalls = 0;

  final Set<(String, GlyphStyleVariant)> _pendingGlyphs = {};
  final Set<(String, GlyphStyleVariant)> _processingGlyphs = {};
  final Map<(String, bool, bool, bool, Color), TextPainter> _fallbackPainters =
      {};
  final Map<(String, bool, bool, Color), TextPainter> _ligaturePainters = {};
  final Set<GlyphAtlas> _pendingAtlasDisposals = Set<GlyphAtlas>.identity();
  final List<TextPainter> _pendingPainterDisposals = [];

  /// Creates a shared [GlyphAtlasController] for the given font metrics.
  GlyphAtlasController({
    double fontSize = 13.0,
    double lineHeight = GlyphAtlas.defaultLineHeight,
    this._fontFamily = 'Cascadia Mono',
    List<String>? fontFamilyFallback,
    Map<GlyphStyleVariant, String>? fontFamilyByVariant,
    double devicePixelRatio = 1.0,
  }) : _fontSize = _sanitizePositive(fontSize, 13.0),
       _lineHeight = _sanitizeLineHeight(lineHeight),
       _fontFamilyFallback = _freezeFallback(fontFamilyFallback),
       _fontFamilyByVariant = _freezeVariants(fontFamilyByVariant),
       _devicePixelRatio = _sanitizePositive(devicePixelRatio, 1.0) {
    PaintingBinding.instance.systemFonts.addListener(_handleSystemFontsChange);
  }

  static double _sanitizeLineHeight(double value) =>
      (value.isFinite ? value : GlyphAtlas.defaultLineHeight).clamp(
        GlyphAtlas.minLineHeight,
        GlyphAtlas.maxLineHeight,
      );

  static List<String>? _freezeFallback(List<String>? list) =>
      list == null ? null : List<String>.unmodifiable(list);

  static Map<GlyphStyleVariant, String>? _freezeVariants(
    Map<GlyphStyleVariant, String>? map,
  ) => map == null ? null : Map<GlyphStyleVariant, String>.unmodifiable(map);

  static double _sanitizePositive(double value, double fallback) =>
      (value.isFinite && value > 0.0) ? value : fallback;

  /// Currently active shared [GlyphAtlas], or `null` before initial bake completes.
  GlyphAtlas? get atlas => _atlas;

  /// Current point size used to rasterize glyphs.
  double get fontSize => _fontSize;

  /// Current line height multiplier applied to the measured font cell height.
  double get lineHeight => _lineHeight;

  /// Primary monospaced font family.
  String get fontFamily => _fontFamily;

  /// Unmodifiable fallback font families, if configured.
  List<String>? get fontFamilyFallback => _fontFamilyFallback;

  /// Unmodifiable per-variant font families, if configured.
  Map<GlyphStyleVariant, String>? get fontFamilyByVariant =>
      _fontFamilyByVariant;

  /// Device pixel ratio used when rasterizing the current atlas.
  double get devicePixelRatio => _devicePixelRatio;

  /// Whether [dispose] has been called on this controller.
  bool get isDisposed => _isDisposed;

  /// Monotonically incremented generation counter for atlas recreations.
  int get generationId => _generationId;

  /// Current rounded physical pixel dimensions `(width, height)` of a single cell.
  (int, int) get cellPixelSize {
    final (physW, physH) = exactCellPixelSize;
    return (physW.round().clamp(1, 1024), physH.round().clamp(1, 1024));
  }

  /// Current exact physical pixel dimensions `(width, height)` of a single cell.
  (double, double) get exactCellPixelSize {
    final active = _atlas;
    if (active == null) return (9.0, 18.0);
    final dpr = _sanitizePositive(active.devicePixelRatio, 1.0);
    return (active.cellWidth * dpr, active.cellHeight * dpr);
  }

  /// Bounded cache of fallback [TextPainter] instances shared with [TuiAtlasPainter].
  Map<(String, bool, bool, bool, Color), TextPainter> get fallbackPainters =>
      _fallbackPainters;

  /// Bounded cache of multi-cell ligature [TextPainter] instances shared with [TuiAtlasPainter].
  Map<(String, bool, bool, Color), TextPainter> get ligaturePainters =>
      _ligaturePainters;

  /// Total [GlyphAtlas] textures created by this controller (testing helper).
  @visibleForTesting
  int get debugCreatedAtlasCount => _createdAtlasCount;

  /// Total [GlyphAtlas] textures disposed by this controller (testing helper).
  @visibleForTesting
  int get debugDisposedAtlasCount => _disposedAtlasCount;

  /// Number of superseded [GlyphAtlas] instances awaiting post-frame disposal.
  @visibleForTesting
  int get debugPendingAtlasDisposalCount => _pendingAtlasDisposals.length;

  /// Number of [ensureInitialized] invocations (testing helper).
  @visibleForTesting
  int get debugEnsureInitializedCallCount => _ensureInitializedCalls;

  /// Number of [setDevicePixelRatio] invocations (testing helper).
  @visibleForTesting
  int get debugSetDevicePixelRatioCallCount => _setDevicePixelRatioCalls;

  void _handleSystemFontsChange() {
    if (_isDisposed) return;
    unawaited(recreateAtlas());
  }

  /// Starts initial [GlyphAtlas] generation once; concurrent callers await the same [Future].
  Future<void> ensureInitialized() {
    _ensureInitializedCalls++;
    if (_isDisposed) return Future<void>.value();
    return _initFuture ??= _initializeAsync();
  }

  Future<void> _initializeAsync() async {
    await recreateAtlas();
    if (kIsWeb && !_isDisposed && !_webFontsWaitStarted) {
      _webFontsWaitStarted = true;
      unawaited(
        waitForFontsToLoad().then((_) {
          if (!_isDisposed) {
            return recreateAtlas();
          }
        }),
      );
    }
  }

  /// Updates font configuration or device pixel ratio and regenerates the atlas if changed.
  Future<void> updateConfig({
    double? fontSize,
    double? lineHeight,
    String? fontFamily,
    List<String>? fontFamilyFallback,
    bool updateFallbackList = false,
    Map<GlyphStyleVariant, String>? fontFamilyByVariant,
    bool updateVariantFamilies = false,
    double? devicePixelRatio,
  }) async {
    if (_isDisposed) return;
    final nextSize = fontSize == null
        ? _fontSize
        : _sanitizePositive(fontSize, _fontSize);
    final nextLineHeight = lineHeight == null
        ? _lineHeight
        : _sanitizeLineHeight(lineHeight);
    final nextFamily = fontFamily ?? _fontFamily;
    final nextDpr = devicePixelRatio == null
        ? _devicePixelRatio
        : _sanitizePositive(devicePixelRatio, _devicePixelRatio);
    final fallbackChanged =
        updateFallbackList &&
        !listEquals(_fontFamilyFallback, fontFamilyFallback);
    final familyChanged = _fontFamily != nextFamily;
    final shouldUpdateVariants =
        updateVariantFamilies || fontFamilyByVariant != null || familyChanged;
    final nextVariants = shouldUpdateVariants
        ? fontFamilyByVariant
        : _fontFamilyByVariant;
    final variantsChanged =
        shouldUpdateVariants && !mapEquals(_fontFamilyByVariant, nextVariants);
    final changed =
        _fontSize != nextSize ||
        _lineHeight != nextLineHeight ||
        familyChanged ||
        fallbackChanged ||
        variantsChanged ||
        _devicePixelRatio != nextDpr;
    if (!changed) return;

    _fontSize = nextSize;
    _lineHeight = nextLineHeight;
    _fontFamily = nextFamily;
    if (fallbackChanged) {
      _fontFamilyFallback = _freezeFallback(fontFamilyFallback);
    }
    if (variantsChanged) {
      _fontFamilyByVariant = _freezeVariants(nextVariants);
    }
    _devicePixelRatio = nextDpr;
    await recreateAtlas();
  }

  /// Updates [fontSize] and recreates the shared atlas if changed.
  Future<void> setFontSize(double fontSize) => updateConfig(fontSize: fontSize);

  /// Updates [devicePixelRatio] and recreates the shared atlas if changed.
  Future<void> setDevicePixelRatio(double devicePixelRatio) {
    _setDevicePixelRatioCalls++;
    return updateConfig(devicePixelRatio: devicePixelRatio);
  }

  /// Regenerates the shared [GlyphAtlas] and defers disposal of the superseded texture.
  Future<void> recreateAtlas() async {
    if (_isDisposed) return;
    final genId = ++_generationId;
    Tracer.record(_traceRecreateAtlasId, Phase.begin, TraceCategory.paint);
    clearPainterCaches();
    _pendingGlyphs.clear();
    _processingGlyphs.clear();
    _isUpdatingAtlas = false;

    final newAtlas = await GlyphAtlasGenerator.generate(
      fontSize: _fontSize,
      lineHeight: _lineHeight,
      fontFamily: _fontFamily,
      fontFamilyFallback: _fontFamilyFallback,
      fontFamilyByVariant: _fontFamilyByVariant,
      devicePixelRatio: _devicePixelRatio,
    );

    if (_isDisposed || genId != _generationId) {
      newAtlas.dispose();
      Tracer.record(_traceRecreateAtlasId, Phase.end, TraceCategory.paint);
      return;
    }

    _createdAtlasCount++;
    _swapAtlas(newAtlas);
    Tracer.record(_traceRecreateAtlasId, Phase.end, TraceCategory.paint);
  }

  void _swapAtlas(GlyphAtlas newAtlas) {
    final oldAtlas = _atlas;
    _atlas = newAtlas;
    notifyListeners();
    if (oldAtlas != null && !identical(oldAtlas.image, newAtlas.image)) {
      _scheduleAtlasDisposal(oldAtlas);
    }
  }

  void _scheduleAtlasDisposal(GlyphAtlas oldAtlas) {
    if (oldAtlas.isDisposed) return;
    _pendingAtlasDisposals.add(oldAtlas);
    _schedulePostFrameFlush();
  }

  void _schedulePostFrameFlush() {
    if (_postFrameDisposalScheduled || _isDisposed) return;
    _postFrameDisposalScheduled = true;
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) => _flushPendingDisposals());
    if (scheduler.schedulerPhase == SchedulerPhase.idle) {
      scheduler.ensureVisualUpdate();
    }
  }

  void _flushPendingDisposals() {
    _postFrameDisposalScheduled = false;
    if (_pendingAtlasDisposals.isNotEmpty) {
      for (final atlas in _pendingAtlasDisposals.toList(growable: false)) {
        if (!atlas.isDisposed) {
          atlas.dispose();
          _disposedAtlasCount++;
        }
      }
      _pendingAtlasDisposals.clear();
    }
    if (_pendingPainterDisposals.isNotEmpty) {
      for (final painter in _pendingPainterDisposals) {
        painter.dispose();
      }
      _pendingPainterDisposals.clear();
    }
  }

  /// Clears fallback and ligature [TextPainter] caches, deferring painter disposal post-frame.
  void clearPainterCaches() {
    if (_fallbackPainters.isEmpty && _ligaturePainters.isEmpty) return;
    _pendingPainterDisposals.addAll(_fallbackPainters.values);
    _fallbackPainters.clear();
    _pendingPainterDisposals.addAll(_ligaturePainters.values);
    _ligaturePainters.clear();
    _schedulePostFrameFlush();
  }

  void _clearPainterCachesImmediate() {
    for (final painter in _fallbackPainters.values) {
      painter.dispose();
    }
    _fallbackPainters.clear();
    for (final painter in _ligaturePainters.values) {
      painter.dispose();
    }
    _ligaturePainters.clear();
    for (final painter in _pendingPainterDisposals) {
      painter.dispose();
    }
    _pendingPainterDisposals.clear();
  }

  /// Queues unbaked `(char, GlyphStyleVariant)` pairs for asynchronous atlas rasterization.
  void requestMissingStyledGlyphs(List<(String, GlyphStyleVariant)> glyphs) {
    final currentAtlas = _atlas;
    if (_isDisposed || currentAtlas == null) return;
    var needsUpdate = false;
    for (final entry in glyphs) {
      if (!currentAtlas.hasNativeVariant(entry.$1, entry.$2) &&
          !_pendingGlyphs.contains(entry) &&
          !_processingGlyphs.contains(entry)) {
        _pendingGlyphs.add(entry);
        needsUpdate = true;
      }
    }
    if (needsUpdate) {
      _scheduleAtlasUpdate();
    }
  }

  void _scheduleAtlasUpdate() {
    if (_isDisposed || _isUpdatingAtlas || _atlasUpdateScheduled) return;
    _atlasUpdateScheduled = true;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase != SchedulerPhase.idle &&
        phase != SchedulerPhase.postFrameCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _atlasUpdateScheduled = false;
        unawaited(_triggerAtlasUpdate());
      });
      return;
    }
    scheduleMicrotask(() {
      _atlasUpdateScheduled = false;
      unawaited(_triggerAtlasUpdate());
    });
  }

  Future<void> _triggerAtlasUpdate() async {
    if (_isDisposed ||
        _isUpdatingAtlas ||
        _pendingGlyphs.isEmpty ||
        _atlas == null) {
      return;
    }
    _isUpdatingAtlas = true;
    final genId = _generationId;
    Tracer.record(_traceTriggerAtlasUpdateId, Phase.begin, TraceCategory.paint);

    final batch = _pendingGlyphs.toList();
    _pendingGlyphs.removeAll(batch);
    _processingGlyphs.addAll(batch);

    try {
      await Future<void>.microtask(() {});
      final baseAtlas = _atlas;
      if (_isDisposed || genId != _generationId || baseAtlas == null) return;

      final newAtlas = await baseAtlas.addStyledGlyphs(batch);
      if (_isDisposed ||
          genId != _generationId ||
          !identical(_atlas, baseAtlas) ||
          newAtlas.isDisposed) {
        if (!identical(baseAtlas.image, newAtlas.image) &&
            !newAtlas.isDisposed) {
          newAtlas.dispose();
        }
        if (!_isDisposed) {
          _requeueUnbakedGlyphs(batch);
        }
        return;
      }
      if (!identical(baseAtlas.image, newAtlas.image)) {
        _createdAtlasCount++;
      }
      _evictBakedFallbackPainters(batch);
      _swapAtlas(newAtlas);
    } finally {
      _processingGlyphs.removeAll(batch);
      if (genId == _generationId) {
        _isUpdatingAtlas = false;
      }
      Tracer.record(_traceTriggerAtlasUpdateId, Phase.end, TraceCategory.paint);
      if (!_isDisposed && _pendingGlyphs.isNotEmpty && !_isUpdatingAtlas) {
        _scheduleAtlasUpdate();
      }
    }
  }

  void _requeueUnbakedGlyphs(List<(String, GlyphStyleVariant)> batch) {
    final current = _atlas;
    if (current == null) return;
    for (final entry in batch) {
      if (!current.hasNativeVariant(entry.$1, entry.$2) &&
          !_pendingGlyphs.contains(entry)) {
        _pendingGlyphs.add(entry);
      }
    }
  }

  void _evictBakedFallbackPainters(List<(String, GlyphStyleVariant)> baked) {
    if (_fallbackPainters.isEmpty) return;
    final bakedSet = <(String, bool, bool)>{
      for (final (char, variant) in baked)
        (char, variant.isBold, variant.isItalic),
    };
    final toRemove = <(String, bool, bool, bool, Color)>[];
    for (final key in _fallbackPainters.keys) {
      if (bakedSet.contains((key.$1, key.$2, key.$3))) {
        toRemove.add(key);
      }
    }
    for (final key in toRemove) {
      final removed = _fallbackPainters.remove(key);
      if (removed != null) {
        _pendingPainterDisposals.add(removed);
      }
    }
    if (toRemove.isNotEmpty) {
      _schedulePostFrameFlush();
    }
  }

  /// Ensures bounded fallback [TextPainter] entries exist for unbaked glyphs in [buffer].
  void ensureFallbackPaintersForBuffer(
    Buffer buffer, {
    required int defaultForegroundArgb,
    required int defaultBackgroundArgb,
    required double faintOpacity,
    required TerminalColorTheme palette,
  }) {
    final activeAtlas = _atlas;
    if (_isDisposed || activeAtlas == null) return;

    final width = buffer.width;
    final codes = buffer.glyphCodes;
    final glyphCells = buffer.glyphCellList;
    final attrs = buffer.attributes;
    final quadTable = activeAtlas.quadTable;
    final total = width * buffer.height;
    var missLayouts = 0;
    for (var i = 0; i < total && missLayouts < maxFallbackPainters; i++) {
      final mods = attrs[i * 3 + 2];
      final char = _resolveMissingFallbackChar(
        activeAtlas,
        quadTable,
        glyphCells,
        codes[i],
        mods,
      );
      if (char == null) continue;
      final created = _ensureSingleFallbackPainter(
        buffer,
        x: i % width,
        y: i ~/ width,
        char: char,
        mods: mods,
        isBold: Modifier.has(mods, Modifier.bold),
        isItalic: Modifier.has(mods, Modifier.italic),
        defaultForegroundArgb: defaultForegroundArgb,
        defaultBackgroundArgb: defaultBackgroundArgb,
        faintOpacity: faintOpacity,
        palette: palette,
      );
      if (created) missLayouts++;
    }
  }

  static String? _resolveMissingFallbackChar(
    GlyphAtlas atlas,
    AtlasQuadTable quadTable,
    GlyphCellList glyphCells,
    int code,
    int mods,
  ) {
    if (code == GlyphCellList.wideContinuationCode ||
        code == GlyphCellList.spaceCode ||
        code == kittyPlaceholderCodePoint ||
        Modifier.has(mods, Modifier.kittyPlaceholder)) {
      return null;
    }
    final isBold = Modifier.has(mods, Modifier.bold);
    final isItalic = Modifier.has(mods, Modifier.italic);
    if ((code & GlyphCellList.clusterFlag) == 0) {
      final variantBits = (isBold ? 1 : 0) | (isItalic ? 2 : 0);
      if (quadTable.quadOffsetForCode(code, variantBits: variantBits) >= 0) {
        return null;
      }
      return glyphCells.decodeCode(code);
    }
    final char = glyphCells.decodeCode(code);
    if (char.startsWith(kittyPlaceholderChar)) return null;
    return atlas.rectFor(char, isBold: isBold, isItalic: isItalic) == null
        ? char
        : null;
  }

  bool _ensureSingleFallbackPainter(
    Buffer buffer, {
    required int x,
    required int y,
    required String char,
    required int mods,
    required bool isBold,
    required bool isItalic,
    required int defaultForegroundArgb,
    required int defaultBackgroundArgb,
    required double faintOpacity,
    required TerminalColorTheme palette,
  }) {
    final isReverse = Modifier.has(mods, Modifier.reverse);
    final isDim = Modifier.has(mods, Modifier.dim);
    final color = Color(
      TuiAtlasPainter.resolveCellForegroundArgb(
        buffer.getForeground(x, y),
        buffer.getBackground(x, y),
        modifiers: mods,
        isReverse: isReverse,
        defaultForegroundArgb: defaultForegroundArgb,
        defaultBackgroundArgb: defaultBackgroundArgb,
        faintOpacity: faintOpacity,
        palette: palette,
      ),
    );
    final key = (char, isBold, isItalic, isDim, color);
    final existing = _fallbackPainters.remove(key);
    if (existing != null) {
      _fallbackPainters[key] = existing;
      return false;
    }
    while (_fallbackPainters.length >= maxFallbackPainters) {
      final oldest = _fallbackPainters.keys.first;
      final evicted = _fallbackPainters.remove(oldest);
      if (evicted != null) {
        _pendingPainterDisposals.add(evicted);
        _schedulePostFrameFlush();
      }
    }
    _fallbackPainters[key] = TextPainter(
      text: TextSpan(
        text: char,
        style: TextStyle(
          fontFamily: resolveAtlasFontFamilyForVariant(
            _fontFamily,
            _fontFamilyByVariant,
            bold: isBold,
            italic: isItalic,
          ),
          fontFamilyFallback: _fontFamilyFallback,
          fontSize: _fontSize,
          color: color,
          fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
          fontStyle: isItalic ? FontStyle.italic : FontStyle.normal,
          letterSpacing: 0.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return true;
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _generationId++;
    PaintingBinding.instance.systemFonts.removeListener(
      _handleSystemFontsChange,
    );
    _clearPainterCachesImmediate();
    final current = _atlas;
    _atlas = null;
    if (current != null && !current.isDisposed) {
      current.dispose();
      _disposedAtlasCount++;
    }
    for (final pending in _pendingAtlasDisposals) {
      if (!pending.isDisposed) {
        pending.dispose();
        _disposedAtlasCount++;
      }
    }
    _pendingAtlasDisposals.clear();
    super.dispose();
  }
}
