import 'dart:async';

import 'package:flutter/foundation.dart'
    show ChangeNotifier, Listenable, debugPrint;
import 'package:flutter/painting.dart' show PaintingBinding;

import '../font_loader.dart';
import '../settings_storage.dart';
import 'google_font_service.dart';
import 'system_font_models.dart';
import 'system_font_service.dart';

/// Coordinates lazy OS font discovery, Google Fonts catalog indexing,
/// in-flight download deduplication, and generation-guarded active font state.
final class FontCatalogController extends ChangeNotifier {
  final SystemFontService _systemFontService;
  final GoogleFontService _googleFontService;
  final Listenable? _systemFontsListenable;
  final List<FontCatalogEntry> _bundledEntries;
  final Set<String> _bundledFamiliesLower;
  final Map<String, Future<ResolvedTerminalFont>> _inFlightGoogleLoads =
      <String, Future<ResolvedTerminalFont>>{};
  final Map<String, ResolvedTerminalFont> _resolvedGoogleFonts =
      <String, ResolvedTerminalFont>{};

  List<FontCatalogEntry>? _googleEntries;
  List<FontCatalogEntry> _systemEntries = const <FontCatalogEntry>[];
  List<FontCatalogEntry>? _entries;
  Set<String> _systemFamiliesLower = const <String>{};
  bool _isDiscoveringSystemFonts = false;
  bool _hasLoadedSystemFonts = false;
  bool _osDiscoverySupported = false;
  bool _needsTrailingRefresh = false;
  bool _disposed = false;
  int _selectionGeneration = 0;
  int _discoveryGeneration = 0;
  Future<void>? _inFlightDiscovery;

  FontLoadState _loadState = const .idle();
  ResolvedTerminalFont _resolvedTerminalFont = .defaultBundled;

  /// Creates a [FontCatalogController] backed by [_systemFontService] and
  /// [_googleFontService].
  FontCatalogController({
    required this._systemFontService,
    required this._googleFontService,
    Listenable? systemFontsListenable,
  }) : _systemFontsListenable =
           systemFontsListenable ?? _defaultSystemFontsListenable(),
       _bundledEntries = bundledFontCatalogEntries(),
       _bundledFamiliesLower = Set<String>.unmodifiable(<String>{
         for (final family in bundledSelectableFontFamilies)
           family.toLowerCase(),
       }) {
    _systemFontsListenable?.addListener(_handleSystemFontsChanged);
  }

  static Listenable? _defaultSystemFontsListenable() {
    try {
      return PaintingBinding.instance.systemFonts;
    } on Object {
      return null;
    }
  }

  /// Merged, deduplicated, and sorted font catalog entries.
  List<FontCatalogEntry> get entries {
    if (_entries case final cached?) return cached;
    final googleEntries = _ensureGoogleEntries();
    return _entries = List<FontCatalogEntry>.unmodifiable([
      ..._bundledEntries,
      ..._systemEntries,
      ...googleEntries,
    ]);
  }

  List<FontCatalogEntry> _ensureGoogleEntries() {
    if (_googleEntries case final cached?) return cached;
    final raw = _googleFontService.listAvailableFonts();
    return _googleEntries = _isSortedNormalized(raw, source: .google)
        ? List<FontCatalogEntry>.unmodifiable(raw)
        : normalizeFontCatalogEntries(raw, source: .google);
  }

  static bool _isSortedNormalized(
    List<FontCatalogEntry> entries, {
    required FtermFontSource source,
  }) {
    String? prevLower;
    for (final entry in entries) {
      if (entry.source != source) return false;
      final clean = sanitizeFontFamily(entry.family);
      if (clean == null || clean != entry.family) return false;
      final lower = clean.toLowerCase();
      if (prevLower != null && prevLower.compareTo(lower) >= 0) return false;
      prevLower = lower;
    }
    return true;
  }

  /// Whether OS font enumeration is currently running.
  bool get isDiscoveringSystemFonts => _isDiscoveringSystemFonts;

  /// Whether OS font enumeration has completed at least once since last reset.
  bool get hasLoadedSystemFonts => _hasLoadedSystemFonts;

  /// Whether the active host supports native OS font enumeration.
  bool get osDiscoverySupported => _osDiscoverySupported;

  /// Current asynchronous font download/hydration status.
  FontLoadState get loadState => _loadState;

  /// Active terminal font resolved for `GlyphAtlasController`.
  ResolvedTerminalFont get resolvedTerminalFont => _resolvedTerminalFont;

  /// Returns `true` when [source] is `.system`, OS discovery succeeded, and
  /// [family] is absent from the enumerated OS font list and bundled fonts.
  bool isPersistedSystemFontMissing(String? family, FtermFontSource source) {
    if (source != .system || !_hasLoadedSystemFonts || !_osDiscoverySupported) {
      return false;
    }
    final clean = sanitizeFontFamily(family);
    if (clean == null) return false;
    final lower = clean.toLowerCase();
    return !_systemFamiliesLower.contains(lower) &&
        !_bundledFamiliesLower.contains(lower);
  }

  /// Lazily enumerates OS fonts on first call, deduplicating concurrent calls.
  Future<void> ensureLoaded() {
    if (_disposed || _hasLoadedSystemFonts) {
      return Future<void>.value();
    }
    return _inFlightDiscovery ?? refreshSystemFonts();
  }

  /// Forces an OS font enumeration pass, coalescing concurrent refreshes.
  Future<void> refreshSystemFonts() {
    if (_disposed) return Future<void>.value();
    if (_inFlightDiscovery case final existing?) {
      return existing;
    }
    final gen = ++_discoveryGeneration;
    _isDiscoveringSystemFonts = true;
    final future = _runSystemDiscovery(gen);
    if (_isDiscoveringSystemFonts && gen == _discoveryGeneration) {
      _inFlightDiscovery = future;
      notifyListeners();
    }
    return future;
  }

  Future<void> _runSystemDiscovery(int gen) async {
    try {
      final result = await _systemFontService.listFonts();
      if (_disposed || gen != _discoveryGeneration) return;
      final normalizedSystem = normalizeFontCatalogEntries(
        <FontCatalogEntry>[
          for (final entry in result.fonts)
            if (entry.source == .system) entry,
        ],
        source: .system,
        excludedLower: _bundledFamiliesLower,
      );
      _systemFamiliesLower = Set<String>.unmodifiable(<String>{
        for (final entry in normalizedSystem) entry.family.toLowerCase(),
      });
      _systemEntries = normalizedSystem;
      _osDiscoverySupported = result.osDiscoverySupported;
      _hasLoadedSystemFonts = true;
      _entries = null;
    } on Object catch (error) {
      debugPrint('FontCatalogController: OS font discovery failed: $error');
    } finally {
      if (gen == _discoveryGeneration) {
        _inFlightDiscovery = null;
        _isDiscoveringSystemFonts = false;
        if (!_disposed) {
          if (_needsTrailingRefresh) {
            _needsTrailingRefresh = false;
            unawaited(refreshSystemFonts());
          } else {
            notifyListeners();
          }
        }
      }
    }
  }

  void _handleSystemFontsChanged() {
    if (_disposed ||
        _inFlightGoogleLoads.isNotEmpty ||
        (_hasLoadedSystemFonts && !_osDiscoverySupported)) {
      return;
    }
    if (_inFlightDiscovery != null) {
      _needsTrailingRefresh = true;
      return;
    }
    if (_hasLoadedSystemFonts) {
      unawaited(refreshSystemFonts());
    }
  }

  /// Dismisses any active [FontLoadError] banner state, returning to idle.
  void clearLoadError() {
    if (_disposed || _loadState is! FontLoadError) return;
    _loadState = const .idle();
    notifyListeners();
  }

  /// Resolves [family] from [source], downloading via [GoogleFontService] when
  /// [source] is [FtermFontSource.google].
  ///
  /// Returns `null` if superseded by a newer selection or disposed before
  /// completion. Rethrows download errors after recording [FontLoadError] and
  /// preserving the previous [resolvedTerminalFont].
  Future<ResolvedTerminalFont?> selectFont(
    String family, {
    required FtermFontSource source,
  }) async {
    if (_disposed) return null;
    final clean = sanitizeFontFamily(family);
    if (clean == null) {
      _selectionGeneration++;
      _loadState = const .idle();
      _resolvedTerminalFont = .defaultBundled;
      notifyListeners();
      return _resolvedTerminalFont;
    }
    final gen = ++_selectionGeneration;
    if (source != .google) {
      _loadState = const .idle();
      _resolvedTerminalFont = ResolvedTerminalFont(
        displayFamily: clean,
        source: source,
        primaryFontFamily: clean,
      );
      notifyListeners();
      return _resolvedTerminalFont;
    }

    final cacheKey = clean.toLowerCase();
    if (_resolvedGoogleFonts[cacheKey] case final cached?) {
      _resolvedTerminalFont = cached;
      _loadState = const .idle();
      notifyListeners();
      return cached;
    }

    _loadState = FontLoadState.loading(family: clean);
    notifyListeners();
    try {
      final resolved = await _loadGoogleFontDeduplicated(clean);
      if (_disposed) return null;
      _resolvedGoogleFonts[cacheKey] = resolved;
      if (gen != _selectionGeneration) return null;
      _resolvedTerminalFont = resolved;
      _loadState = const .idle();
      notifyListeners();
      return resolved;
    } on Object catch (error) {
      if (!_disposed && gen == _selectionGeneration) {
        _loadState = _errorStateFor(clean, error);
        notifyListeners();
      }
      rethrow;
    }
  }

  /// Reconciles active font state against persisted [preferences], cancelling
  /// any in-flight Google Font download and starting non-blocking hydration
  /// when `preferences.fontSource` is [FtermFontSource.google].
  void syncFromPreferences(FtermPreferences preferences) {
    if (_disposed) return;
    final family = preferences.effectiveFontFamily;
    final source = preferences.fontSource;
    final gen = ++_selectionGeneration;

    if (source != .google) {
      final prevFont = _resolvedTerminalFont;
      final prevLoadState = _loadState;
      _loadState = const .idle();
      final next = ResolvedTerminalFont(
        displayFamily: family,
        source: source,
        primaryFontFamily: family,
      );
      if (_resolvedTerminalFont != next) {
        _resolvedTerminalFont = next;
      }
      if (prevFont != _resolvedTerminalFont || prevLoadState != _loadState) {
        notifyListeners();
      }
      return;
    }

    if (_resolvedTerminalFont.source == .google &&
        _resolvedTerminalFont.displayFamily == family &&
        _resolvedTerminalFont.fontFamilyByVariant != null) {
      if (_loadState != const FontLoadState.idle()) {
        _loadState = const .idle();
        notifyListeners();
      }
      return;
    }

    if (_resolvedGoogleFonts[family.toLowerCase()] case final cached?) {
      _resolvedTerminalFont = cached;
      _loadState = const .idle();
      notifyListeners();
      return;
    }

    _resolvedTerminalFont = ResolvedTerminalFont(
      displayFamily: family,
      source: .google,
      primaryFontFamily: castPrimaryFontFamily,
    );
    _loadState = FontLoadState.loading(family: family);
    notifyListeners();
    unawaited(_hydrateGoogleFont(family, gen));
  }

  Future<void> _hydrateGoogleFont(String family, int gen) async {
    try {
      final resolved = await _loadGoogleFontDeduplicated(family);
      if (_disposed) return;
      _resolvedGoogleFonts[family.toLowerCase()] = resolved;
      if (gen != _selectionGeneration) return;
      _resolvedTerminalFont = resolved;
      _loadState = const .idle();
      notifyListeners();
    } on Object catch (error) {
      if (_disposed || gen != _selectionGeneration) return;
      _loadState = _errorStateFor(family, error);
      notifyListeners();
    }
  }

  Future<ResolvedTerminalFont> _loadGoogleFontDeduplicated(String family) {
    final key = family.toLowerCase();
    if (_inFlightGoogleLoads[key] case final existing?) {
      return existing;
    }
    final future = _googleFontService.loadFamily(family).whenComplete(() {
      _inFlightGoogleLoads.remove(key);
    });
    _inFlightGoogleLoads[key] = future;
    return future;
  }

  static FontLoadError _errorStateFor(String family, Object error) {
    if (error case final GoogleFontLoadException loadError) {
      return FontLoadError(
        family: family,
        message: loadError.message,
        isRetryable: loadError.isRetryable,
      );
    }
    return FontLoadError(family: family, message: '$error', isRetryable: true);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _needsTrailingRefresh = false;
    _selectionGeneration++;
    _discoveryGeneration++;
    _systemFontsListenable?.removeListener(_handleSystemFontsChanged);
    _inFlightGoogleLoads.clear();
    _resolvedGoogleFonts.clear();
    super.dispose();
  }
}
