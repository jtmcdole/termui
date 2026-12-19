import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/services.dart' show rootBundle;

import 'theme_catalog_models.dart';
import 'theme_user_store.dart';

/// Bundled Flutter asset path for the compiled curated `iTerm2-Color-Schemes`
/// `v1` JSON catalog.
const String curatedThemesAssetPath = 'assets/themes/curated_themes.json';

/// Loader callback returning the raw JSON text of the curated theme catalog.
typedef ThemeCatalogBundleLoader = Future<String> Function();

/// Discriminated lifecycle state of [ThemeCatalogController]'s lazy load.
sealed class ThemeCatalogLoadState {
  /// Base constructor for [ThemeCatalogLoadState] variants.
  const ThemeCatalogLoadState();
}

/// Curated and user theme sources have not yet been loaded (core built-ins
/// only).
final class ThemeCatalogUnloaded extends ThemeCatalogLoadState {
  /// Creates a [ThemeCatalogUnloaded] state.
  const ThemeCatalogUnloaded();
}

/// An [ThemeCatalogController.ensureLoaded] pass is currently in flight.
final class ThemeCatalogLoading extends ThemeCatalogLoadState {
  /// Creates a [ThemeCatalogLoading] state.
  const ThemeCatalogLoading();
}

/// Both curated and user theme sources completed a clean load.
final class ThemeCatalogLoaded extends ThemeCatalogLoadState {
  /// Creates a [ThemeCatalogLoaded] state.
  const ThemeCatalogLoaded();
}

/// One or both external theme sources failed to load; the catalog falls back
/// to core built-ins and whichever source succeeded.
final class ThemeCatalogDegraded extends ThemeCatalogLoadState {
  /// Whether loading the bundled curated catalog failed.
  final bool bundledFailed;

  /// Whether loading user-supplied themes failed.
  final bool userFailed;

  /// Creates a [ThemeCatalogDegraded] state.
  const ThemeCatalogDegraded({
    required this.bundledFailed,
    required this.userFailed,
  }) : assert(
         bundledFailed || userFailed,
         'Degraded state requires at least one failed source.',
       );
}

sealed class _UserThemesLoadOutcome {
  const _UserThemesLoadOutcome();
}

final class _UserThemesLoaded extends _UserThemesLoadOutcome {
  final List<ThemeCatalogEntry> entries;
  final List<String> warnings;

  const _UserThemesLoaded({required this.entries, required this.warnings});
}

final class _UserThemesFailed extends _UserThemesLoadOutcome {
  final List<String> warnings;

  const _UserThemesFailed(this.warnings);
}

/// Manages built-in, lazily loaded curated, and user-supplied terminal color
/// themes with `O(1)` ID and lowercase-name lookups.
///
/// The 6 core built-in presets are available synchronously upon construction.
/// Curated themes (`assets/themes/curated_themes.json`) and user themes
/// ([ThemeUserStore]) are loaded on demand via [ensureLoaded].
final class ThemeCatalogController extends ChangeNotifier {
  static const int _maxUserWarnings = 64;

  static final Set<String> _coreBuiltInIdSet = Set<String>.unmodifiable(
    <String>{for (final theme in coreFtermBuiltInThemes) theme.id},
  );

  /// Whether [id] (after canonicalizing legacy aliases) is one of the 6 core
  /// built-in `fterm` presets.
  static bool isCoreBuiltInId(String id) =>
      _coreBuiltInIdSet.contains(canonicalizeThemeId(id));

  final ThemeCatalogBundleLoader _bundleAssetLoader;
  final ThemeUserStore _userStore;
  final List<ThemeCatalogEntry> _builtInEntries;

  List<ThemeCatalogEntry> _bundledEntries = const <ThemeCatalogEntry>[];
  List<ThemeCatalogEntry> _userEntries = const <ThemeCatalogEntry>[];
  List<ThemeCatalogEntry> _entries = const <ThemeCatalogEntry>[];
  Map<String, ThemeCatalogEntry> _byId = const <String, ThemeCatalogEntry>{};
  Map<String, ThemeCatalogEntry> _byName = const <String, ThemeCatalogEntry>{};

  List<String> _bundledWarnings = const <String>[];
  List<String> _userWarnings = const <String>[];
  List<String> _warnings = const <String>[];

  Future<void>? _loadFuture;
  Future<void>? _activeUserReload;
  StreamSubscription<ThemeDirectoryChange>? _watchSubscription;
  int _userReloadSeq = 0;
  int _appliedUserReloadSeq = 0;
  bool _bundledLoaded = false;
  bool _lastUserLoadOk = false;
  ThemeCatalogLoadState _loadState = const ThemeCatalogUnloaded();
  bool _disposed = false;

  /// Creates a [ThemeCatalogController] pre-populated with the 6 core built-in
  /// presets and injectable [bundleAssetLoader] / [userStore] seams.
  ///
  /// The controller takes ownership of [userStore] and calls
  /// `userStore.dispose()` when [dispose] runs.
  ThemeCatalogController({
    ThemeCatalogBundleLoader? bundleAssetLoader,
    ThemeUserStore? userStore,
  }) : _bundleAssetLoader = bundleAssetLoader ?? _defaultBundleLoader,
       _userStore = userStore ?? createPlatformThemeUserStore(),
       _builtInEntries = buildCoreBuiltInCatalogEntries() {
    _rebuildIndex();
  }

  static Future<String> _defaultBundleLoader() =>
      rootBundle.loadString(curatedThemesAssetPath);

  /// All available catalog entries ordered by precedence (`builtIn`, `bundled`,
  /// `user`).
  List<ThemeCatalogEntry> get entries => _entries;

  /// Current discriminated lifecycle state of the catalog load.
  ThemeCatalogLoadState get loadState => _loadState;

  /// Whether both curated and user theme sources have completed a clean load.
  bool get isLoaded => _loadState is ThemeCatalogLoaded;

  /// Whether an [ensureLoaded] operation is currently in flight.
  bool get isLoading => _loadState is ThemeCatalogLoading;

  /// Whether the most recent curated or user theme load failed partially or
  /// completely.
  bool get isDegraded => _loadState is ThemeCatalogDegraded;

  /// Whether the authoritative theme source for [id] has completed a clean
  /// load.
  ///
  /// Core built-in IDs are always ready synchronously. `user:*` IDs reflect the
  /// most recent user-store load or reload, and all other IDs reflect whether
  /// the curated theme bundle loaded cleanly.
  bool isSourceLoadedFor(String id) {
    final canonicalId = canonicalizeThemeId(id);
    if (isCoreBuiltInId(canonicalId)) return true;
    if (canonicalId.startsWith('user:')) {
      return _appliedUserReloadSeq > 0 && _lastUserLoadOk;
    }
    return _bundledLoaded;
  }

  /// Non-fatal warnings collected while parsing curated or user theme sources.
  List<String> get warnings => _warnings;

  /// Platform [ThemeUserStore] backing custom user themes.
  ThemeUserStore get userStore => _userStore;

  /// Looks up a catalog entry by [id] in `O(1)` time, canonicalizing legacy
  /// theme aliases first.
  ThemeCatalogEntry? byId(String id) => _byId[canonicalizeThemeId(id)];

  /// Looks up a catalog entry by case-insensitive display [name] in `O(1)`
  /// time, applying precedence `builtIn` > `bundled` > `user`.
  ThemeCatalogEntry? byName(String name) => _byName[name.trim().toLowerCase()];

  /// Ensures curated and user themes are loaded, deduplicating concurrent calls
  /// behind a single in-flight future.
  ///
  /// Clears the in-flight future on completion or failure so subsequent calls
  /// retry when the catalog is degraded.
  Future<void> ensureLoaded() {
    if (_disposed || _loadState is ThemeCatalogLoaded) {
      return Future<void>.value();
    }
    final inFlight = _loadFuture;
    if (inFlight != null) return inFlight;

    _loadState = const ThemeCatalogLoading();
    final future = _runFullLoad();
    _loadFuture = future;
    notifyListeners();
    return future;
  }

  Future<void> _runFullLoad() async {
    try {
      final userSeq = ++_userReloadSeq;
      final (bundledOk, userOutcome) = await (
        _loadBundledThemes(),
        _loadUserThemesInternal(),
      ).wait;
      if (_disposed) return;

      await _awaitPendingUserReload(userSeq);
      if (_disposed) return;

      final bool userOk;
      if (userSeq == _userReloadSeq) {
        userOk = _applyUserThemesOutcome(userOutcome, userSeq);
      } else {
        userOk = _appliedUserReloadSeq == _userReloadSeq && _lastUserLoadOk;
      }

      _loadState = bundledOk && userOk
          ? const ThemeCatalogLoaded()
          : ThemeCatalogDegraded(
              bundledFailed: !bundledOk,
              userFailed: !userOk,
            );
      _rebuildIndex();
      _rebuildWarnings();
      _ensureWatchingUserStore();
    } finally {
      _loadFuture = null;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<void> _awaitPendingUserReload(int loadSeq) async {
    while (!_disposed &&
        loadSeq != _userReloadSeq &&
        _appliedUserReloadSeq < _userReloadSeq) {
      final pending = _activeUserReload;
      if (pending == null) break;
      await pending;
    }
  }

  Future<bool> _loadBundledThemes() async {
    try {
      final rawJson = await _bundleAssetLoader();
      if (_disposed) return false;
      final parsed = parseThemeBundleJson(rawJson, source: .bundled);
      _bundledEntries = parsed.entries;
      _bundledWarnings = parsed.warnings;
      _bundledLoaded = true;
      return true;
    } on Object catch (error) {
      if (_disposed) return false;
      _bundledLoaded = false;
      _bundledWarnings = List<String>.unmodifiable(<String>[
        'Failed to load curated themes: $error',
      ]);
      return false;
    }
  }

  Future<_UserThemesLoadOutcome> _loadUserThemesInternal() async {
    try {
      final result = await _userStore.loadUserThemes();
      if (result.degraded) {
        return _UserThemesFailed(
          result.warnings.isEmpty
              ? const <String>['Failed to load user themes.']
              : result.warnings,
        );
      }
      return _UserThemesLoaded(
        entries: result.entries,
        warnings: result.warnings,
      );
    } on Object catch (error) {
      return _UserThemesFailed(
        List<String>.unmodifiable(<String>[
          'Failed to load user themes: $error',
        ]),
      );
    }
  }

  bool _applyUserThemesOutcome(_UserThemesLoadOutcome outcome, int seq) {
    final bool ok;
    switch (outcome) {
      case _UserThemesLoaded(:final entries, :final warnings):
        _userEntries = entries;
        _userWarnings = warnings;
        ok = true;
      case _UserThemesFailed(:final warnings):
        _userWarnings = warnings;
        ok = false;
    }
    _appliedUserReloadSeq = seq;
    _lastUserLoadOk = ok;
    return ok;
  }

  void _ensureWatchingUserStore() {
    if (_disposed || _watchSubscription != null) return;
    late final StreamSubscription<ThemeDirectoryChange> sub;
    sub = _userStore.watchChanges().listen(
      (_) {
        if (!_disposed) {
          unawaited(reloadUserThemes());
        }
      },
      onError: (Object error) {
        if (_disposed || _userWarnings.length >= _maxUserWarnings) return;
        _userWarnings = List<String>.unmodifiable(<String>[
          ..._userWarnings,
          'User theme watcher error: $error',
        ]);
        _rebuildWarnings();
        notifyListeners();
      },
      onDone: () {
        if (identical(_watchSubscription, sub)) {
          _watchSubscription = null;
        }
      },
    );
    _watchSubscription = sub;
  }

  /// Reloads user-supplied themes from [userStore] and notifies listeners.
  Future<void> reloadUserThemes() {
    if (_disposed) return Future<void>.value();
    final seq = ++_userReloadSeq;
    final future = _runUserThemesReload(seq);
    _activeUserReload = future;
    return future;
  }

  Future<void> _runUserThemesReload(int seq) async {
    try {
      final outcome = await _loadUserThemesInternal();
      if (_disposed || seq != _userReloadSeq) return;
      final userOk = _applyUserThemesOutcome(outcome, seq);
      _loadState = switch (_loadState) {
        ThemeCatalogLoaded() when !userOk => const ThemeCatalogDegraded(
          bundledFailed: false,
          userFailed: true,
        ),
        ThemeCatalogDegraded(:final bundledFailed)
            when !bundledFailed && userOk =>
          const ThemeCatalogLoaded(),
        ThemeCatalogDegraded(:final bundledFailed) => ThemeCatalogDegraded(
          bundledFailed: bundledFailed,
          userFailed: !userOk,
        ),
        final other => other,
      };
      _rebuildIndex();
      _rebuildWarnings();
      notifyListeners();
    } finally {
      if (_userReloadSeq == seq) {
        _activeUserReload = null;
      }
    }
  }

  /// Imports raw UTF-8 theme bytes from [filename] into [userStore], reloads
  /// user themes, and returns the imported entries.
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async {
    if (_disposed) return const <ThemeCatalogEntry>[];
    final imported = await _userStore.importThemeBytes(filename, bytes);
    if (_disposed) return imported;
    await reloadUserThemes();
    return imported;
  }

  /// Deletes the user theme with canonical [id] from [userStore] and reloads
  /// user themes when removal succeeds.
  Future<bool> deleteUserTheme(String id) async {
    if (_disposed) return false;
    final canonical = canonicalizeThemeId(id);
    final deleted = await _userStore.deleteUserTheme(canonical);
    if (_disposed) return deleted;
    if (deleted) {
      await reloadUserThemes();
    }
    return deleted;
  }

  void _rebuildIndex() {
    final merged = <ThemeCatalogEntry>[];
    final nextById = <String, ThemeCatalogEntry>{};
    final nextByName = <String, ThemeCatalogEntry>{};

    void addGroup(List<ThemeCatalogEntry> group) {
      for (final entry in group) {
        if (nextById.containsKey(entry.id)) continue;
        nextById[entry.id] = entry;
        final lowerName = entry.name.trim().toLowerCase();
        if (lowerName.isNotEmpty) {
          nextByName[lowerName] ??= entry;
        }
        merged.add(entry);
      }
    }

    addGroup(_builtInEntries);
    addGroup(_bundledEntries);
    addGroup(_userEntries);

    _entries = List<ThemeCatalogEntry>.unmodifiable(merged);
    _byId = Map<String, ThemeCatalogEntry>.unmodifiable(nextById);
    _byName = Map<String, ThemeCatalogEntry>.unmodifiable(nextByName);
  }

  void _rebuildWarnings() {
    if (_bundledWarnings.isEmpty && _userWarnings.isEmpty) {
      _warnings = const <String>[];
      return;
    }
    _warnings = List<String>.unmodifiable(<String>[
      ..._bundledWarnings,
      ..._userWarnings,
    ]);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final sub = _watchSubscription;
    _watchSubscription = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    _userStore.dispose();
    super.dispose();
  }
}
