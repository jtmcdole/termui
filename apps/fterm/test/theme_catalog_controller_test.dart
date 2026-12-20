import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/themes/theme_catalog_controller.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/themes/theme_user_store_io.dart';
import 'package:fterm/src/themes/theme_user_store_kv.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:path/path.dart' as p;
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart' show SessionId;
import 'package:termui_pty/termui_pty.dart';

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> values = <String, String>{};
  int writeCount = 0;

  @override
  String? getItem(String key) => values[key];

  @override
  void setItem(String key, String value) {
    writeCount++;
    values[key] = value;
  }
}

final class _FakeThemeUserStore implements ThemeUserStore {
  List<ThemeCatalogEntry> entries;
  List<String> warnings = const <String>[];
  Object? nextLoadError;
  int loadCalls = 0;
  int disposeCalls = 0;
  final StreamController<ThemeDirectoryChange> _changes =
      StreamController<ThemeDirectoryChange>.broadcast();

  _FakeThemeUserStore({this.entries = const <ThemeCatalogEntry>[]});

  void emitChange([List<String> paths = const <String>['custom.ghostty']]) {
    if (!_changes.isClosed) {
      _changes.add(ThemeDirectoryChange(paths: paths));
    }
  }

  void emitError(Object error) {
    if (!_changes.isClosed) {
      _changes.addError(error);
    }
  }

  @override
  String? get themesDirectoryPath => '/tmp/fterm-test-themes';

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<ThemeUserLoadResult> loadUserThemes() async {
    loadCalls++;
    if (nextLoadError case final error?) {
      throw error;
    }
    return ThemeUserLoadResult(entries: entries, warnings: warnings);
  }

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async {
    final slug = normalizeThemeSlug(filename);
    final imported = ThemeCatalogEntry.fromTheme(
      theme: tui.TerminalColorTheme.termuiDark.copyWith(
        id: 'user:$slug',
        name: 'Imported $slug',
      ),
      source: FtermThemeSource.user,
      canDelete: true,
    );
    entries = <ThemeCatalogEntry>[
      ...entries.where((e) => e.id != imported.id),
      imported,
    ];
    return <ThemeCatalogEntry>[imported];
  }

  @override
  Future<bool> deleteUserTheme(String id) async {
    final before = entries.length;
    entries = <ThemeCatalogEntry>[
      for (final entry in entries)
        if (entry.id != id) entry,
    ];
    return entries.length != before;
  }

  @override
  Stream<ThemeDirectoryChange> watchChanges() => _changes.stream;

  @override
  void dispose() {
    disposeCalls++;
    if (!_changes.isClosed) {
      unawaited(_changes.close());
    }
  }
}

final class _FakeTerminalPort implements TerminalPort {
  @override
  final String id;

  final tui.Buffer _buffer = tui.Buffer.blank(80, 24);
  final Completer<int> _exitCode = Completer<int>();

  _FakeTerminalPort(this.id);

  @override
  String? get workingDirectory => null;

  @override
  String get windowTitle => 'zsh';

  @override
  tui.Buffer get buffer => _buffer;

  @override
  int get cols => _buffer.width;

  @override
  int get rows => _buffer.height;

  @override
  int get renderRevision => 0;

  @override
  int get fullSyncRevision => 0;

  @override
  List<DirtyCellSpan> get dirtySpans => const <DirtyCellSpan>[];

  @override
  (int cols, int rows) get activePtySize => (_buffer.width, _buffer.height);

  @override
  CursorStateData get cursor => CursorStateData.origin;

  @override
  TerminalPortModes get modes => TerminalPortModes.defaults;

  @override
  ScrollbackWindowData get scrollbackWindow =>
      (clearSeq: 0, oldestLine: 0, totalLines: 0);

  @override
  List<ScrollbackLine> readScrollbackSlice(int startLine, int count) =>
      const <ScrollbackLine>[];

  @override
  void setViewportSize(
    int cols,
    int rows, {
    int cellPixelWidth = 0,
    int cellPixelHeight = 0,
  }) {}

  @override
  void sendInput(Uint8List data) {}

  @override
  void setShaderCapabilities(TerminalShaderCapabilities capabilities) {}

  @override
  void addListener(void Function() listener) {}

  @override
  void removeListener(void Function() listener) {}

  @override
  void addBellListener(void Function() listener) {}

  @override
  void removeBellListener(void Function() listener) {}

  @override
  void addTitleListener(void Function(String title) listener) {}

  @override
  void removeTitleListener(void Function(String title) listener) {}

  @override
  void addAudioListener(void Function(TerminalAudioEvent event) listener) {}

  @override
  void removeAudioListener(void Function(TerminalAudioEvent event) listener) {}

  @override
  void addClipboardListener(
    void Function(String selection, String text) listener,
  ) {}

  @override
  void removeClipboardListener(
    void Function(String selection, String text) listener,
  ) {}

  @override
  void addShaderListener(
    void Function(TerminalShaderApcEvent event) listener,
  ) {}

  @override
  void removeShaderListener(
    void Function(TerminalShaderApcEvent event) listener,
  ) {}

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  Future<void> dispose() async {
    if (!_exitCode.isCompleted) _exitCode.complete(0);
  }
}

final class _RecordingLocalPaneHost implements LocalPaneHost {
  @override
  final String id;

  @override
  final _FakeTerminalPort port;

  final List<tui.TerminalBrightness> colorSchemeUpdates =
      <tui.TerminalBrightness>[];
  final StreamController<LocalShareSnapshot> _shareUpdates =
      StreamController<LocalShareSnapshot>.broadcast();

  _RecordingLocalPaneHost(this.id) : port = _FakeTerminalPort('port-$id');

  @override
  Future<int> get exitCode => port.exitCode;

  @override
  LocalShareSnapshot get shareSnapshot => LocalShareSnapshot.unshared;

  @override
  Stream<LocalShareSnapshot> get shareUpdates => _shareUpdates.stream;

  @override
  Future<SessionId> startShare({
    required Uri serverUri,
    required String casterToken,
    required String title,
    String? uploadDirPath,
    IapTokenProvider? iapTokenProvider,
    CasterTransportOpener? channelOpener,
  }) async => SessionId('shared-$id');

  @override
  Future<void> stopShare() async {}

  @override
  void setColorScheme(tui.TerminalBrightness brightness) {
    colorSchemeUpdates.add(brightness);
  }

  @override
  bool isLiveRowWrapped(int row) => false;

  @override
  Future<void> dispose() async {
    await port.dispose();
    if (!_shareUpdates.isClosed) {
      await _shareUpdates.close();
    }
  }
}

final class _RecordingLocalHostDriver implements LocalHostDriver {
  final List<_RecordingLocalPaneHost> hosts = <_RecordingLocalPaneHost>[];
  int _counter = 0;

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    final host = _RecordingLocalPaneHost('local-${++_counter}');
    hosts.add(host);
    return host;
  }

  @override
  Future<void> dispose() async {
    for (final host in hosts) {
      await host.dispose();
    }
  }
}

tui.TerminalColorTheme _makeTheme({
  required String id,
  required String name,
  tui.TerminalBrightness brightness = tui.TerminalBrightness.dark,
  tui.Color background = const tui.Color(0x24, 0x28, 0x3B),
  tui.Color foreground = const tui.Color(0xC0, 0xCA, 0xF5),
}) {
  final base = brightness == tui.TerminalBrightness.dark
      ? tui.TerminalColorTheme.termuiDark
      : tui.TerminalColorTheme.termuiLight;
  return tui.TerminalColorTheme(
    id: id,
    name: name,
    brightness: brightness,
    foreground: foreground,
    background: background,
    cursorColor: base.cursorColor,
    cursorTextColor: base.cursorTextColor,
    selectionBackground: base.selectionBackground,
    selectionForeground: base.selectionForeground,
    ansi: base.ansi,
  );
}

String _encodeBundle(
  List<ThemeCatalogEntry> entries, {
  String upstreamCommit = 'abc1234',
}) => jsonEncode(<String, Object?>{
  'schemaVersion': 1,
  'upstreamCommit': upstreamCommit,
  'themes': <Object?>[for (final entry in entries) entry.toBundleJson()],
});

FtermWorkspaceController _createWorkspace({
  required _MemorySettingsStorage storage,
  LocalHostDriver? localHostDriver,
  ThemeUserStore? themeUserStore,
  ThemeCatalogBundleLoader? themeCatalogLoader,
  Future<void> Function(String directoryPath)? openDirectoryHandler,
  tui.TerminalBrightness initialBrightness = tui.TerminalBrightness.dark,
}) {
  final channelController = StreamChannelController<Uint8List>();
  final transport = WsClientTransport(
    serverUri: CastLaunchConfig.defaultServerUri,
    token: 'test-token',
    channelFactory: () async => channelController.foreign,
  );
  final repository = CastClientRepository(transport: transport);
  return FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: false),
    repository: repository,
    localHostDriver: localHostDriver ?? _RecordingLocalHostDriver(),
    audioController: FtermAudioController(),
    storage: storage,
    initialBrightness: initialBrightness,
    resizeDebounce: Duration.zero,
    themeUserStore: themeUserStore ?? const NoopThemeUserStore(),
    themeCatalogLoader: themeCatalogLoader,
    openDirectoryHandler: openDirectoryHandler,
  );
}

void main() {
  final tokyoDark = _makeTheme(
    id: 'iterm2:tokyonight_storm',
    name: 'TokyoNight Storm',
    background: const tui.Color(0x24, 0x28, 0x3B),
  );
  final tokyoLight = _makeTheme(
    id: 'iterm2:tokyonight_day',
    name: 'TokyoNight Day',
    brightness: tui.TerminalBrightness.light,
    background: const tui.Color(0xE1, 0xE2, 0xE7),
    foreground: const tui.Color(0x37, 0x60, 0xBF),
  );
  final catppuccinUpstream = _makeTheme(
    id: 'iterm2:catppuccin_mocha',
    name: 'Catppuccin Mocha',
    background: const tui.Color(0x1E, 0x1E, 0x2E),
  );
  final defaultBundleJson = _encodeBundle(<ThemeCatalogEntry>[
    ThemeCatalogEntry.fromTheme(
      theme: tokyoDark,
      source: FtermThemeSource.bundled,
      pairedThemeId: tokyoLight.id,
      license: 'Apache-2.0',
    ),
    ThemeCatalogEntry.fromTheme(
      theme: tokyoLight,
      source: FtermThemeSource.bundled,
      pairedThemeId: tokyoDark.id,
      license: 'Apache-2.0',
    ),
    ThemeCatalogEntry.fromTheme(
      theme: catppuccinUpstream,
      source: FtermThemeSource.bundled,
      license: 'MIT',
    ),
  ]);

  group('ThemeCatalogController', () {
    test('exposes 6 core built-ins immediately before ensureLoaded()', () {
      var assetLoads = 0;
      final catalog = ThemeCatalogController(
        bundleAssetLoader: () async {
          assetLoads++;
          return defaultBundleJson;
        },
        userStore: const NoopThemeUserStore(),
      );
      addTearDown(catalog.dispose);

      expect(assetLoads, equals(0));
      expect(catalog.loadState, isA<ThemeCatalogUnloaded>());
      expect(catalog.isLoaded, isFalse);
      expect(catalog.isLoading, isFalse);
      expect(catalog.entries, hasLength(6));
      expect(
        catalog.byId('termui_dark')?.theme,
        tui.TerminalColorTheme.termuiDark,
      );
      expect(catalog.byName('solarized light')?.id, equals('solarized_light'));
      expect(catalog.byId('iterm2:tokyonight_storm'), isNull);
    });

    test('ignores stale out-of-order reloadUserThemes() completions without overwriting newer entries', () async {
      final firstCompleter = Completer<ThemeUserLoadResult>();
      final secondCompleter = Completer<ThemeUserLoadResult>();
      var call = 0;
      final store = _ManualQueueThemeUserStore(() {
        call++;
        return call == 1 ? firstCompleter.future : secondCompleter.future;
      });
      final catalog = ThemeCatalogController(
        bundleAssetLoader: () async => defaultBundleJson,
        userStore: store,
      );
      addTearDown(catalog.dispose);

      final firstReload = catalog.reloadUserThemes();
      final secondReload = catalog.reloadUserThemes();

      final freshEntry = ThemeCatalogEntry.fromTheme(
        theme: _makeTheme(id: 'user:fresh', name: 'Fresh'),
        source: FtermThemeSource.user,
      );
      final staleEntry = ThemeCatalogEntry.fromTheme(
        theme: _makeTheme(id: 'user:stale', name: 'Stale'),
        source: FtermThemeSource.user,
      );

      // Complete the newer reload first, then the stale reload second.
      secondCompleter.complete(
        ThemeUserLoadResult(entries: <ThemeCatalogEntry>[freshEntry]),
      );
      await secondReload;
      expect(catalog.byId('user:fresh'), isNotNull);

      firstCompleter.complete(
        ThemeUserLoadResult(entries: <ThemeCatalogEntry>[staleEntry]),
      );
      await firstReload;

      // Stale completion must NOT overwrite _userEntries or resurrect on next rebuild.
      expect(catalog.byId('user:fresh'), isNotNull);
      expect(catalog.byId('user:stale'), isNull);
    });

    test('handles mid-flight dispose, degraded user-store recovery, and watcher errors', () async {
      // 1. Mid-flight dispose while ensureLoaded() is suspended does not throw.
      final gate = Completer<String>();
      final disposingCatalog = ThemeCatalogController(
        bundleAssetLoader: () => gate.future,
        userStore: const NoopThemeUserStore(),
      );
      var listenerCalls = 0;
      disposingCatalog.addListener(() => listenerCalls++);
      final inFlight = disposingCatalog.ensureLoaded();
      expect(listenerCalls, equals(1));
      disposingCatalog.dispose();
      gate.complete(defaultBundleJson);
      await inFlight;
      expect(listenerCalls, equals(1));

      // 2. Partial degraded (bundled OK, user failed) recovers via reloadUserThemes().
      final store = _FakeThemeUserStore()
        ..nextLoadError = StateError('disk permission denied');
      final catalog = ThemeCatalogController(
        bundleAssetLoader: () async => defaultBundleJson,
        userStore: store,
      );
      addTearDown(catalog.dispose);

      await catalog.ensureLoaded();
      expect(
        catalog.loadState,
        isA<ThemeCatalogDegraded>()
            .having((s) => s.bundledFailed, 'bundledFailed', isFalse)
            .having((s) => s.userFailed, 'userFailed', isTrue),
      );
      expect(catalog.warnings.join(' '), contains('disk permission denied'));

      store.nextLoadError = null;
      await catalog.reloadUserThemes();
      expect(catalog.loadState, isA<ThemeCatalogLoaded>());
      expect(catalog.isDegraded, isFalse);

      // 3. Watcher stream error appends to warnings without crashing.
      store.emitError(StateError('inotify limit'));
      await Future<void>.delayed(Duration.zero);
      expect(catalog.warnings.join(' '), contains('inotify limit'));
    });

    test(
      'deduplicates concurrent ensureLoaded() calls and retries after failure',
      () async {
        var assetLoads = 0;
        final gate = Completer<String>();
        var shouldFail = true;
        final catalog = ThemeCatalogController(
          bundleAssetLoader: () {
            assetLoads++;
            if (shouldFail) {
              return gate.future;
            }
            return Future<String>.value(defaultBundleJson);
          },
          userStore: const NoopThemeUserStore(),
        );
        addTearDown(catalog.dispose);

        final first = catalog.ensureLoaded();
        final second = catalog.ensureLoaded();
        expect(catalog.loadState, isA<ThemeCatalogLoading>());
        expect(catalog.isLoading, isTrue);
        expect(assetLoads, equals(1));

        gate.completeError(StateError('bundle read failed'));
        await Future.wait<void>(<Future<void>>[first, second]);

        expect(
          catalog.loadState,
          isA<ThemeCatalogDegraded>()
              .having((s) => s.bundledFailed, 'bundledFailed', isTrue)
              .having((s) => s.userFailed, 'userFailed', isFalse),
        );
        expect(catalog.isLoading, isFalse);
        expect(catalog.isLoaded, isFalse);
        expect(catalog.isDegraded, isTrue);
        expect(catalog.warnings, isNotEmpty);

        // Retry succeeds once error clears.
        shouldFail = false;
        await catalog.ensureLoaded();
        expect(assetLoads, equals(2));
        expect(catalog.loadState, isA<ThemeCatalogLoaded>());
        expect(catalog.isLoaded, isTrue);
        expect(catalog.isDegraded, isFalse);
        expect(
          catalog.byId('catppuccin_mocha')?.id,
          equals('iterm2:catppuccin_mocha'),
        );
        expect(
          catalog.byName('TOKYONIGHT STORM')?.id,
          equals('iterm2:tokyonight_storm'),
        );
      },
    );

    test(
      'enforces built-in > curated > user precedence for byName and byId',
      () async {
        final userTokyo = ThemeCatalogEntry.fromTheme(
          theme: _makeTheme(
            id: 'user:tokyo_clone',
            name: 'TokyoNight Storm',
            background: const tui.Color(0x10, 0x10, 0x10),
          ),
          source: FtermThemeSource.user,
          canDelete: true,
        );
        final userBuiltInName = ThemeCatalogEntry.fromTheme(
          theme: _makeTheme(
            id: 'user:termui_clone',
            name: 'TermUI Dark',
            background: const tui.Color(0x11, 0x11, 0x11),
          ),
          source: FtermThemeSource.user,
          canDelete: true,
        );
        final store = _FakeThemeUserStore(
          entries: <ThemeCatalogEntry>[userTokyo, userBuiltInName],
        );
        final catalog = ThemeCatalogController(
          bundleAssetLoader: () async => defaultBundleJson,
          userStore: store,
        );
        addTearDown(catalog.dispose);

        await catalog.ensureLoaded();

        expect(catalog.byName('termui dark')?.id, equals('termui_dark'));
        expect(
          catalog.byName('tokyonight storm')?.id,
          equals('iterm2:tokyonight_storm'),
        );
        expect(
          catalog.byId('user:tokyo_clone')?.id,
          equals('user:tokyo_clone'),
        );
      },
    );

    test(
      'handles import, delete, watchChanges reloads, and dispose cleanup',
      () async {
        final store = _FakeThemeUserStore();
        final catalog = ThemeCatalogController(
          bundleAssetLoader: () async => defaultBundleJson,
          userStore: store,
        );

        await catalog.ensureLoaded();
        expect(store.loadCalls, equals(1));

        final imported = await catalog.importThemeBytes(
          'Nord Custom.ghostty',
          Uint8List.fromList(utf8.encode('background = #2e3440\n')),
        );
        expect(imported, hasLength(1));
        expect(catalog.byId('user:nord_custom_ghostty'), isNotNull);

        // External directory edit triggers reload via watchChanges().
        final edited = ThemeCatalogEntry.fromTheme(
          theme: _makeTheme(
            id: 'user:nord_custom_ghostty',
            name: 'Edited Nord',
            background: const tui.Color(0x01, 0x02, 0x03),
          ),
          source: FtermThemeSource.user,
          canDelete: true,
        );
        store.entries = <ThemeCatalogEntry>[edited];
        final reloaded = Completer<void>();
        void onCatalogChange() {
          if (catalog.byId('user:nord_custom_ghostty')?.name == 'Edited Nord' &&
              !reloaded.isCompleted) {
            reloaded.complete();
          }
        }

        catalog.addListener(onCatalogChange);
        store.emitChange();
        await reloaded.future;
        catalog.removeListener(onCatalogChange);
        expect(
          catalog.byId('user:nord_custom_ghostty')?.theme.background,
          equals(const tui.Color(0x01, 0x02, 0x03)),
        );

        final deleted = await catalog.deleteUserTheme(
          'user:nord_custom_ghostty',
        );
        expect(deleted, isTrue);
        expect(catalog.byId('user:nord_custom_ghostty'), isNull);

        catalog.dispose();
        expect(store.disposeCalls, equals(1));
      },
    );

    test('keeps degraded state when concurrent reloadUserThemes fails during ensureLoaded and awaits in-flight reload', () async {
      final load1 = Completer<ThemeUserLoadResult>();
      final load2 = Completer<ThemeUserLoadResult>();
      final load3 = Completer<ThemeUserLoadResult>();
      final load4 = Completer<ThemeUserLoadResult>();
      final load5 = Completer<ThemeUserLoadResult>();
      var call = 0;
      final store = _ManualQueueThemeUserStore(() {
        call++;
        return switch (call) {
          1 => load1.future,
          2 => load2.future,
          3 => load3.future,
          4 => load4.future,
          _ => load5.future,
        };
      });
      final catalog = ThemeCatalogController(
        bundleAssetLoader: () async => defaultBundleJson,
        userStore: store,
      );
      addTearDown(catalog.dispose);

      // Case 1: Concurrent reloadUserThemes fails before ensureLoaded's user load finishes.
      final ensure1 = catalog.ensureLoaded();
      await Future<void>.delayed(Duration.zero);
      final reload1 = catalog.reloadUserThemes();
      load2.completeError(StateError('disk read failed'));
      await reload1;
      load1.complete(const ThemeUserLoadResult.empty());
      await ensure1;

      expect(
        catalog.loadState,
        isA<ThemeCatalogDegraded>()
            .having((s) => s.bundledFailed, 'bundledFailed', isFalse)
            .having((s) => s.userFailed, 'userFailed', isTrue),
      );
      expect(catalog.isLoaded, isFalse);
      expect(catalog.isSourceLoadedFor('user:any'), isFalse);
      expect(catalog.isSourceLoadedFor('iterm2:tokyonight_storm'), isTrue);

      // Case 2: Retry ensureLoaded while a newer reloadUserThemes stays in flight
      // past ensureLoaded's own user load; ensureLoaded awaits the newer reload.
      final freshEntry = ThemeCatalogEntry.fromTheme(
        theme: _makeTheme(
          id: 'user:fresh_after_retry',
          name: 'Fresh After Retry',
          background: const tui.Color(0x18, 0x18, 0x24),
        ),
        source: FtermThemeSource.user,
        canDelete: true,
      );
      final ensure2 = catalog.ensureLoaded();
      await Future<void>.delayed(Duration.zero);
      final reload2 = catalog.reloadUserThemes();
      load3.complete(const ThemeUserLoadResult.empty());
      await Future<void>.delayed(Duration.zero);
      load4.complete(
        ThemeUserLoadResult(entries: <ThemeCatalogEntry>[freshEntry]),
      );
      await Future.wait(<Future<void>>[ensure2, reload2]);

      expect(catalog.loadState, isA<ThemeCatalogLoaded>());
      expect(catalog.byId('user:fresh_after_retry'), isNotNull);
      expect(catalog.isSourceLoadedFor('user:fresh_after_retry'), isTrue);
    });

    test('caps repeated user watcher errors at 64 warnings', () async {
      final store = _FakeThemeUserStore();
      final catalog = ThemeCatalogController(
        bundleAssetLoader: () async => defaultBundleJson,
        userStore: store,
      );
      addTearDown(catalog.dispose);

      await catalog.ensureLoaded();
      for (var i = 0; i < 80; i++) {
        store.emitError(StateError('watcher error #$i'));
      }
      await Future<void>.delayed(Duration.zero);
      expect(catalog.warnings, hasLength(64));
      expect(catalog.warnings.first, contains('watcher error #0'));
      expect(catalog.warnings.last, contains('watcher error #63'));
    });
  });

  group('FtermPreferences theme caching & sort mode', () {
    test(
      'round-trips cachedDarkTheme, cachedLightTheme, and themeSortMode',
      () {
        final prefs = FtermPreferences(
          cachedDarkTheme: tokyoDark,
          cachedLightTheme: tokyoLight,
          themeSortMode: ThemeSortMode.similar,
        );
        final encoded = prefs.toJsonString();
        final decoded = FtermPreferences.fromJsonString(encoded);

        expect(decoded, equals(prefs));
        expect(decoded.hashCode, equals(prefs.hashCode));
        expect(decoded.cachedDarkTheme, equals(tokyoDark));
        expect(decoded.cachedLightTheme, equals(tokyoLight));
        expect(decoded.themeSortMode, equals(ThemeSortMode.similar));

        final cleared = decoded.copyWith(
          clearCachedDarkTheme: true,
          clearCachedLightTheme: true,
          themeSortMode: ThemeSortMode.alphabetical,
        );
        expect(cleared.cachedDarkTheme, isNull);
        expect(cleared.cachedLightTheme, isNull);
        expect(cleared.themeSortMode, equals(ThemeSortMode.alphabetical));
      },
    );
  });

  group('FtermWorkspaceController theme catalog & snapshot sync', () {
    test('cold start with cached iterm2:* snapshots performs 0 asset loads', () async {
      final storage = _MemorySettingsStorage();
      saveStoredSettings(
        storage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.system,
            darkThemeId: 'iterm2:tokyonight_storm',
            lightThemeId: 'iterm2:tokyonight_day',
          ),
        ),
      );
      saveStoredPreferences(
        storage,
        FtermPreferences(
          cachedDarkTheme: tokyoDark,
          cachedLightTheme: tokyoLight,
        ),
      );

      var assetLoads = 0;
      final ws = _createWorkspace(
        storage: storage,
        themeCatalogLoader: () async {
          assetLoads++;
          return defaultBundleJson;
        },
      );
      addTearDown(ws.dispose);

      expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
      expect(ws.activeTerminalTheme.background, equals(tokyoDark.background));
      expect(ws.platformBrightness, equals(tui.TerminalBrightness.dark));
      expect(ws.isPersistedThemeMissing('iterm2:tokyonight_storm'), isFalse);

      // Switching OS polarity uses cached light snapshot with zero asset loads.
      ws.setPlatformBrightness(tui.TerminalBrightness.light);
      expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));
      await Future<void>.delayed(Duration.zero);
      expect(assetLoads, equals(0));
      expect(ws.themeCatalog.isLoaded, isFalse);
    });

    test('schedules post-Frame-1 refresh for active user:* and uncached iterm2:* slots', () async {
      // 1. Active user:* slot with stale cached colors refreshes post-Frame-1.
      final userV1 = _makeTheme(
        id: 'user:my_theme',
        name: 'My Theme',
        background: const tui.Color(0x10, 0x10, 0x10),
      );
      final userV2 = _makeTheme(
        id: 'user:my_theme',
        name: 'My Theme',
        background: const tui.Color(0x20, 0x30, 0x40),
      );
      final storage = _MemorySettingsStorage();
      saveStoredSettings(
        storage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'user:my_theme',
          ),
        ),
      );
      saveStoredPreferences(storage, FtermPreferences(cachedDarkTheme: userV1));

      final userStore = _FakeThemeUserStore(
        entries: <ThemeCatalogEntry>[
          ThemeCatalogEntry.fromTheme(
            theme: userV2,
            source: FtermThemeSource.user,
            canDelete: true,
          ),
        ],
      );
      var assetLoads = 0;
      final ws = _createWorkspace(
        storage: storage,
        themeUserStore: userStore,
        themeCatalogLoader: () async {
          assetLoads++;
          return defaultBundleJson;
        },
      );
      addTearDown(ws.dispose);

      // Frame 1 renders cached v1 synchronously.
      expect(ws.activeTerminalTheme.id, equals('user:my_theme'));
      expect(ws.activeTerminalTheme.background, equals(userV1.background));

      // Post-Frame-1 refresh started automatically and updates to v2 + persists cache.
      expect(ws.themeCatalog.isLoading, isTrue);
      expect(assetLoads, equals(1));
      await ws.themeCatalog.ensureLoaded();
      expect(assetLoads, equals(1));
      expect(ws.activeTerminalTheme.background, equals(userV2.background));
      expect(
        ws.preferences.cachedDarkTheme?.background,
        equals(userV2.background),
      );

      // 2. Uncached iterm2:* slot triggers background load and resolves.
      final storage2 = _MemorySettingsStorage();
      saveStoredSettings(
        storage2,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'iterm2:tokyonight_storm',
          ),
        ),
      );
      var assetLoads2 = 0;
      final ws2 = _createWorkspace(
        storage: storage2,
        themeCatalogLoader: () async {
          assetLoads2++;
          return defaultBundleJson;
        },
      );
      addTearDown(ws2.dispose);
      expect(ws2.themeCatalog.isLoading, isTrue);
      expect(assetLoads2, equals(1));
      await ws2.themeCatalog.ensureLoaded();
      expect(assetLoads2, equals(1));
      expect(ws2.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
      expect(
        ws2.preferences.cachedDarkTheme?.id,
        equals('iterm2:tokyonight_storm'),
      );
    });

    test(
      'enforces cached.id == canonicalId guard and rejects stale snapshots',
      () {
        final storage = _MemorySettingsStorage();
        saveStoredSettings(
          storage,
          const CastWorkspaceSettings(
            themeSettings: TerminalThemeSettings(
              appearanceMode: ThemeAppearanceMode.dark,
              darkThemeId: 'iterm2:tokyonight_storm',
            ),
          ),
        );
        // Stale cached snapshot belongs to a different ID.
        final wrongCached = _makeTheme(
          id: 'iterm2:some_other_theme',
          name: 'Other',
          background: const tui.Color(0x99, 0x00, 0x00),
        );
        saveStoredPreferences(
          storage,
          FtermPreferences(cachedDarkTheme: wrongCached),
        );

        final gate = Completer<String>();
        final ws = _createWorkspace(
          storage: storage,
          themeCatalogLoader: () => gate.future,
        );
        addTearDown(() async {
          if (!gate.isCompleted) gate.complete(defaultBundleJson);
          await ws.dispose();
        });

        // Must fall back to termui_dark rather than rendering the wrong cached theme.
        expect(ws.activeTerminalTheme.id, equals('termui_dark'));
        expect(ws.preferences.cachedDarkTheme, isNull);
      },
    );

    test('migrates legacy alias catppuccin_mocha synchronously then caches MIT upstream', () async {
      final storage = _MemorySettingsStorage();
      saveStoredSettings(
        storage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'catppuccin_mocha',
          ),
        ),
      );

      final gate = Completer<String>();
      final ws = _createWorkspace(
        storage: storage,
        themeCatalogLoader: () => gate.future,
      );
      addTearDown(ws.dispose);

      // Frame 1 renders synchronous legacy fallback with canonical ID.
      expect(ws.activeTerminalTheme.id, equals('iterm2:catppuccin_mocha'));
      expect(
        ws.activeTerminalTheme.background,
        equals(tui.TerminalColorTheme.catppuccinMocha.background),
      );
      expect(ws.isPersistedThemeMissing('catppuccin_mocha'), isFalse);

      // Once catalog loads, resolves MIT upstream and caches snapshot.
      gate.complete(defaultBundleJson);
      await ws.themeCatalog.ensureLoaded();
      expect(ws.activeTerminalTheme.id, equals('iterm2:catppuccin_mocha'));
      expect(
        ws.preferences.cachedDarkTheme?.id,
        equals('iterm2:catppuccin_mocha'),
      );
      expect(ws.isPersistedThemeMissing('catppuccin_mocha'), isFalse);
    });

    test('falls back on deleted user theme without resurrecting cache and preserves saved ID', () async {
      final userTheme = _makeTheme(
        id: 'user:ephemeral',
        name: 'Ephemeral',
        background: const tui.Color(0x33, 0x22, 0x44),
      );
      final storage = _MemorySettingsStorage();
      saveStoredSettings(
        storage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'user:ephemeral',
          ),
        ),
      );
      saveStoredPreferences(
        storage,
        FtermPreferences(cachedDarkTheme: userTheme),
      );

      final userStore = _FakeThemeUserStore(
        entries: <ThemeCatalogEntry>[
          ThemeCatalogEntry.fromTheme(
            theme: userTheme,
            source: FtermThemeSource.user,
            canDelete: true,
          ),
        ],
      );
      final ws = _createWorkspace(
        storage: storage,
        themeUserStore: userStore,
        themeCatalogLoader: () async => defaultBundleJson,
      );
      addTearDown(ws.dispose);

      await ws.themeCatalog.ensureLoaded();
      expect(ws.activeTerminalTheme.id, equals('user:ephemeral'));
      expect(ws.isPersistedThemeMissing('user:ephemeral'), isFalse);

      // Delete the active user theme.
      final deleted = await ws.themeCatalog.deleteUserTheme('user:ephemeral');
      expect(deleted, isTrue);

      // Falls back to termui_dark, clears cache, preserves persisted ID, flags missing.
      expect(ws.activeTerminalTheme.id, equals('termui_dark'));
      expect(ws.preferences.cachedDarkTheme, isNull);
      expect(
        ws.workspaceSettings.themeSettings.darkThemeId,
        equals('user:ephemeral'),
      );
      expect(ws.isPersistedThemeMissing('user:ephemeral'), isTrue);
    });

    test('syncs cached snapshots on selectThemeForSlot, reload, and resetSettingsToDefaults', () async {
      final storage = _MemorySettingsStorage();
      final ws = _createWorkspace(
        storage: storage,
        themeCatalogLoader: () async => defaultBundleJson,
      );
      addTearDown(ws.dispose);

      await ws.themeCatalog.ensureLoaded();
      ws.selectThemeForSlot(
        slot: tui.TerminalBrightness.dark,
        themeId: tokyoDark.id,
        theme: tokyoDark,
        appearanceMode: ThemeAppearanceMode.dark,
      );
      ws.setThemeSortMode(ThemeSortMode.similar);
      ws.flushPendingSettings();

      expect(ws.activeTerminalTheme.id, equals(tokyoDark.id));
      expect(ws.preferences.cachedDarkTheme?.id, equals(tokyoDark.id));
      expect(ws.preferences.themeSortMode, equals(ThemeSortMode.similar));

      // Switching back to a core built-in clears the cached slot.
      ws.selectThemeForSlot(
        slot: tui.TerminalBrightness.dark,
        themeId: 'termui_dark',
      );
      expect(ws.preferences.cachedDarkTheme, isNull);

      // Re-select TokyoNight, then resetSettingsToDefaults() clears everything.
      ws.selectThemeForSlot(
        slot: tui.TerminalBrightness.dark,
        themeId: tokyoDark.id,
        theme: tokyoDark,
      );
      expect(ws.preferences.cachedDarkTheme?.id, equals(tokyoDark.id));

      ws.resetSettingsToDefaults();
      expect(ws.preferences.cachedDarkTheme, isNull);
      expect(ws.preferences.cachedLightTheme, isNull);
      expect(ws.preferences.themeSortMode, equals(ThemeSortMode.visualGroups));
      expect(ws.activeTerminalTheme.id, equals('termui_dark'));

      // External reload from storage synchronizes cached themes and sort mode.
      saveStoredSettings(
        storage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.light,
            lightThemeId: 'iterm2:tokyonight_day',
          ),
        ),
      );
      saveStoredPreferences(
        storage,
        FtermPreferences(
          cachedLightTheme: tokyoLight,
          themeSortMode: ThemeSortMode.alphabetical,
        ),
      );
      expect(ws.reloadSettingsFromStorage(), isTrue);
      expect(ws.activeTerminalTheme.id, equals(tokyoLight.id));
      expect(ws.preferences.cachedLightTheme?.id, equals(tokyoLight.id));
      expect(ws.preferences.themeSortMode, equals(ThemeSortMode.alphabetical));
    });

    test('previewTheme and rollback suppress DEC 2031, apply customOverrides, and write 0 storage entries', () async {
      final storage = _MemorySettingsStorage();
      const customFg = tui.Color(0xFE, 0xDC, 0xBA);
      saveStoredSettings(
        storage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'termui_dark',
            customOverrides: tui.CustomPaletteOverrides(foreground: customFg),
          ),
        ),
      );
      final driver = _RecordingLocalHostDriver();
      final ws = _createWorkspace(
        storage: storage,
        localHostDriver: driver,
        themeCatalogLoader: () async => defaultBundleJson,
      );
      addTearDown(ws.dispose);

      await ws.openLocalShellTab();
      expect(driver.hosts, hasLength(1));
      final host = driver.hosts.single;
      host.colorSchemeUpdates.clear();
      storage.writeCount = 0;

      // Rollback when no preview is active is a no-op.
      var chromeNotifications = 0;
      ws.chromeNotifier.addListener(() => chromeNotifications++);
      ws.rollbackThemePreview();
      expect(chromeNotifications, equals(0));
      expect(host.colorSchemeUpdates, isEmpty);

      // Previewing a light theme updates active theme with customOverrides
      // without writing storage or emitting DEC 2031 host notifications.
      ws.previewTheme(tokyoLight);
      expect(ws.activeTerminalTheme.id, equals(tokyoLight.id));
      expect(ws.activeTerminalTheme.foreground, equals(customFg));
      expect(chromeNotifications, equals(1));
      expect(host.colorSchemeUpdates, isEmpty);
      expect(storage.writeCount, equals(0));

      // OS brightness change during an active preview must not clobber it.
      ws.setPlatformBrightness(tui.TerminalBrightness.light);
      expect(ws.activeTerminalTheme.id, equals(tokyoLight.id));
      expect(host.colorSchemeUpdates, isEmpty);

      // Rollback via command palette rollback restores persisted theme with 0
      // DEC 2031 emissions and 0 storage writes.
      ws.rollbackCommandPalettePreview();
      expect(ws.activeTerminalTheme.id, equals('termui_dark'));
      expect(ws.activeTerminalTheme.foreground, equals(customFg));
      expect(chromeNotifications, equals(3));
      expect(host.colorSchemeUpdates, isEmpty);
      expect(storage.writeCount, equals(0));

      // Committing a real theme change DOES emit DEC 2031 to local host.
      ws.selectThemeForSlot(
        slot: tui.TerminalBrightness.light,
        themeId: tokyoLight.id,
        theme: tokyoLight,
        appearanceMode: ThemeAppearanceMode.light,
      );
      expect(host.colorSchemeUpdates, equals(<tui.TerminalBrightness>[.light]));
    });

    test('evicts deleted user theme under bundled degradation and schedules load on updatePreferences cache clear', () async {
      final userTheme = _makeTheme(
        id: 'user:ephemeral_partial',
        name: 'Ephemeral Partial',
        background: const tui.Color(0x28, 0x20, 0x38),
      );
      final userStore = _FakeThemeUserStore(
        entries: <ThemeCatalogEntry>[
          ThemeCatalogEntry.fromTheme(
            theme: userTheme,
            source: FtermThemeSource.user,
            canDelete: true,
          ),
        ],
      );
      final storage = _MemorySettingsStorage();
      saveStoredSettings(
        storage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'user:ephemeral_partial',
          ),
        ),
      );
      saveStoredPreferences(
        storage,
        FtermPreferences(cachedDarkTheme: userTheme),
      );
      final ws = _createWorkspace(
        storage: storage,
        themeUserStore: userStore,
        themeCatalogLoader: () async =>
            throw StateError('bundled asset missing'),
      );
      addTearDown(ws.dispose);

      await ws.themeCatalog.ensureLoaded();
      expect(ws.themeCatalog.isDegraded, isTrue);
      expect(ws.activeTerminalTheme.id, equals('user:ephemeral_partial'));
      expect(ws.isPersistedThemeMissing('iterm2:tokyonight_storm'), isFalse);

      // Deleting user theme while bundled catalog is degraded must evict cache.
      expect(
        await ws.themeCatalog.deleteUserTheme('user:ephemeral_partial'),
        isTrue,
      );
      expect(ws.activeTerminalTheme.id, equals('termui_dark'));
      expect(ws.preferences.cachedDarkTheme, isNull);
      expect(ws.isPersistedThemeMissing('user:ephemeral_partial'), isTrue);

      // Clearing a cached iterm2 snapshot via updatePreferences schedules catalog load.
      final storage2 = _MemorySettingsStorage();
      saveStoredSettings(
        storage2,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'iterm2:tokyonight_storm',
          ),
        ),
      );
      saveStoredPreferences(
        storage2,
        FtermPreferences(cachedDarkTheme: tokyoDark),
      );
      var assetLoads = 0;
      final ws2 = _createWorkspace(
        storage: storage2,
        themeCatalogLoader: () async {
          assetLoads++;
          return defaultBundleJson;
        },
      );
      addTearDown(ws2.dispose);
      expect(assetLoads, equals(0));

      ws2.updatePreferences(
        ws2.preferences.copyWith(clearCachedDarkTheme: true),
      );
      expect(ws2.themeCatalog.isLoading, isTrue);
      expect(assetLoads, equals(1));
      await ws2.themeCatalog.ensureLoaded();
      expect(assetLoads, equals(1));
      expect(ws2.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
      expect(
        ws2.preferences.cachedDarkTheme?.id,
        equals('iterm2:tokyonight_storm'),
      );
    });

    test('rollbackThemePreview emits DEC 2031 when OS brightness flipped during preview in system mode', () async {
      final storage = _MemorySettingsStorage();
      saveStoredSettings(
        storage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.system,
            darkThemeId: 'termui_dark',
            lightThemeId: 'termui_light',
          ),
        ),
      );
      final driver = _RecordingLocalHostDriver();
      final ws = _createWorkspace(
        storage: storage,
        localHostDriver: driver,
        themeCatalogLoader: () async => defaultBundleJson,
      );
      addTearDown(ws.dispose);

      await ws.openLocalShellTab();
      final host = driver.hosts.single;
      host.colorSchemeUpdates.clear();

      ws.previewTheme(tokyoLight);
      expect(host.colorSchemeUpdates, isEmpty);

      // OS brightness changes from dark -> light while preview is active.
      ws.setPlatformBrightness(tui.TerminalBrightness.light);
      expect(host.colorSchemeUpdates, isEmpty);

      // Rollback restores persisted light theme and notifies DEC 2031 clients.
      ws.rollbackThemePreview();
      expect(ws.activeTerminalTheme.id, equals('termui_light'));
      expect(host.colorSchemeUpdates, equals(<tui.TerminalBrightness>[.light]));
    });

    test(
      'commitCommandPalettePreview restores unpersisted previewTheme',
      () async {
        final storage = _MemorySettingsStorage();
        final driver = _RecordingLocalHostDriver();
        final ws = _createWorkspace(
          storage: storage,
          localHostDriver: driver,
          themeCatalogLoader: () async => defaultBundleJson,
        );
        addTearDown(ws.dispose);

        await ws.openLocalShellTab();
        driver.hosts.single.colorSchemeUpdates.clear();

        ws.previewTheme(tui.TerminalColorTheme.solarizedLight);
        expect(ws.activeTerminalTheme.id, equals('solarized_light'));

        ws.commitCommandPalettePreview();
        expect(ws.activeTerminalTheme.id, equals('termui_dark'));
        expect(driver.hosts.single.colorSchemeUpdates, isEmpty);
      },
    );

    test(
      'ensureLoaded does not emit DEC 2031 when active theme is unchanged',
      () async {
        final storage = _MemorySettingsStorage();
        final driver = _RecordingLocalHostDriver();
        final ws = _createWorkspace(
          storage: storage,
          localHostDriver: driver,
          themeCatalogLoader: () async => defaultBundleJson,
        );
        addTearDown(ws.dispose);

        await ws.openLocalShellTab();
        driver.hosts.single.colorSchemeUpdates.clear();

        await ws.themeCatalog.ensureLoaded();
        expect(driver.hosts.single.colorSchemeUpdates, isEmpty);
      },
    );

    test('cold-start ensureLoaded emits DEC 2031 only when resolved brightness changes', () async {
      // 1. Same-brightness hydration: dark fallback -> dark curated theme (0 updates).
      final darkStorage = _MemorySettingsStorage();
      saveStoredSettings(
        darkStorage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'iterm2:tokyonight_storm',
            lightThemeId: 'termui_light',
          ),
        ),
      );
      final darkDriver = _RecordingLocalHostDriver();
      final darkGate = Completer<String>();
      final darkWs = _createWorkspace(
        storage: darkStorage,
        localHostDriver: darkDriver,
        themeCatalogLoader: () => darkGate.future,
      );
      addTearDown(darkWs.dispose);

      await darkWs.openLocalShellTab();
      expect(darkWs.activeTerminalTheme.id, equals('termui_dark'));
      darkDriver.hosts.single.colorSchemeUpdates.clear();

      darkGate.complete(defaultBundleJson);
      await darkWs.themeCatalog.ensureLoaded();
      expect(darkWs.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
      expect(darkDriver.hosts.single.colorSchemeUpdates, isEmpty);

      // 2. Cross-brightness hydration: dark fallback -> light curated theme (1 light update).
      final crossStorage = _MemorySettingsStorage();
      saveStoredSettings(
        crossStorage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'iterm2:tokyonight_day',
            lightThemeId: 'termui_light',
          ),
        ),
      );
      final crossDriver = _RecordingLocalHostDriver();
      final crossGate = Completer<String>();
      final crossWs = _createWorkspace(
        storage: crossStorage,
        localHostDriver: crossDriver,
        themeCatalogLoader: () => crossGate.future,
      );
      addTearDown(crossWs.dispose);

      await crossWs.openLocalShellTab();
      expect(crossWs.activeTerminalTheme.id, equals('termui_dark'));
      crossDriver.hosts.single.colorSchemeUpdates.clear();

      crossGate.complete(defaultBundleJson);
      await crossWs.themeCatalog.ensureLoaded();
      expect(crossWs.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));
      expect(
        crossDriver.hosts.single.colorSchemeUpdates,
        equals(<tui.TerminalBrightness>[tui.TerminalBrightness.light]),
      );
    });

    test('KV SecurityError, corrupt JSON, and non-dir IO store enter ThemeCatalogDegraded and preserve cached snapshots', () async {
      final myTheme = tui.TerminalColorTheme.termuiDark.copyWith(
        id: 'user:my_theme',
        name: 'My Theme',
        background: const tui.Color(0x12, 0x23, 0x34),
      );

      // 1. KeyValueThemeUserStore SecurityError.
      final kvStorage = _MemorySettingsStorage();
      saveStoredSettings(
        kvStorage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'user:my_theme',
          ),
        ),
      );
      saveStoredPreferences(
        kvStorage,
        FtermPreferences(cachedDarkTheme: myTheme),
      );
      final kvBlocked = KeyValueThemeUserStore(
        read: (_) => throw StateError('SecurityError: storage denied'),
        write: (_, _) {},
      );
      final wsKv = _createWorkspace(
        storage: kvStorage,
        themeUserStore: kvBlocked,
        themeCatalogLoader: () async => defaultBundleJson,
      );
      addTearDown(wsKv.dispose);
      await wsKv.themeCatalog.ensureLoaded();
      expect(wsKv.themeCatalog.isDegraded, isTrue);
      expect(wsKv.isPersistedThemeMissing('user:my_theme'), isFalse);
      expect(wsKv.preferences.cachedDarkTheme, equals(myTheme));

      // 2. KeyValueThemeUserStore corrupt JSON.
      final kvCorruptStorage = _MemorySettingsStorage();
      saveStoredSettings(
        kvCorruptStorage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'user:my_theme',
          ),
        ),
      );
      saveStoredPreferences(
        kvCorruptStorage,
        FtermPreferences(cachedDarkTheme: myTheme),
      );
      final kvCorrupt = KeyValueThemeUserStore(
        read: (_) => '{not-valid-json',
        write: (_, _) {},
      );
      final wsCorrupt = _createWorkspace(
        storage: kvCorruptStorage,
        themeUserStore: kvCorrupt,
        themeCatalogLoader: () async => defaultBundleJson,
      );
      addTearDown(wsCorrupt.dispose);
      await wsCorrupt.themeCatalog.ensureLoaded();
      expect(wsCorrupt.themeCatalog.isDegraded, isTrue);
      expect(wsCorrupt.isPersistedThemeMissing('user:my_theme'), isFalse);
      expect(wsCorrupt.preferences.cachedDarkTheme, equals(myTheme));

      // 3. IoThemeUserStore non-directory root.
      final tempRoot = await Directory.systemTemp.createTemp(
        'fterm_catalog_nondir_',
      );
      addTearDown(() => tempRoot.delete(recursive: true));
      final blockingFile = File(p.join(tempRoot.path, 'themes'));
      await blockingFile.writeAsString('not a directory');
      final ioStorage = _MemorySettingsStorage();
      saveStoredSettings(
        ioStorage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'user:my_theme',
          ),
        ),
      );
      saveStoredPreferences(
        ioStorage,
        FtermPreferences(cachedDarkTheme: myTheme),
      );
      final wsIo = _createWorkspace(
        storage: ioStorage,
        themeUserStore: IoThemeUserStore(
          directory: Directory(blockingFile.path),
        ),
        themeCatalogLoader: () async => defaultBundleJson,
      );
      addTearDown(wsIo.dispose);
      await wsIo.themeCatalog.ensureLoaded();
      expect(wsIo.themeCatalog.isDegraded, isTrue);
      expect(wsIo.isPersistedThemeMissing('user:my_theme'), isFalse);
      expect(wsIo.preferences.cachedDarkTheme, equals(myTheme));
    });

    test('ensureLoaded loads bundled and user themes concurrently', () async {
      final bundleCompleter = Completer<String>();
      final userCompleter = Completer<ThemeUserLoadResult>();
      var userLoads = 0;
      final store = _ManualQueueThemeUserStore(() {
        userLoads++;
        return userCompleter.future;
      });
      final catalog = ThemeCatalogController(
        bundleAssetLoader: () => bundleCompleter.future,
        userStore: store,
      );
      addTearDown(catalog.dispose);

      final future = catalog.ensureLoaded();
      // User theme load started immediately without waiting for bundle asset.
      expect(userLoads, equals(1));

      userCompleter.complete(const ThemeUserLoadResult.empty());
      bundleCompleter.complete(defaultBundleJson);
      await future;
      expect(catalog.isLoaded, isTrue);
    });

    test(
      'watcher re-subscribes on retry after stream closes with onDone',
      () async {
        var watchCalls = 0;
        var failFirstLoad = true;
        late StreamController<ThemeDirectoryChange> firstController;
        final secondController =
            StreamController<ThemeDirectoryChange>.broadcast();
        addTearDown(secondController.close);

        final store = _WatchRetryThemeUserStore(
          onLoad: () async {
            if (failFirstLoad) {
              failFirstLoad = false;
              return ThemeUserLoadResult(
                entries: const <ThemeCatalogEntry>[],
                warnings: const <String>['temporary error'],
                degraded: true,
              );
            }
            return const ThemeUserLoadResult.empty();
          },
          onWatch: () {
            watchCalls++;
            if (watchCalls == 1) {
              firstController = StreamController<ThemeDirectoryChange>();
              return firstController.stream;
            }
            return secondController.stream;
          },
        );
        final catalog = ThemeCatalogController(
          bundleAssetLoader: () async => defaultBundleJson,
          userStore: store,
        );
        addTearDown(catalog.dispose);

        await catalog.ensureLoaded();
        expect(catalog.isDegraded, isTrue);
        expect(watchCalls, equals(1));

        // Simulate watcher stream closing on error/done.
        await firstController.close();
        await Future<void>.delayed(Duration.zero);

        // Retrying ensureLoaded re-attaches the watcher.
        await catalog.ensureLoaded();
        expect(catalog.isLoaded, isTrue);
        expect(watchCalls, equals(2));
      },
    );

    test('resolveThemeForSlot resolves catalog, cached snapshot, overrides, and polarity fallback', () async {
      final storage = _MemorySettingsStorage();
      saveStoredSettings(
        storage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: ThemeAppearanceMode.system,
            darkThemeId: 'iterm2:tokyonight_storm',
            lightThemeId: 'iterm2:missing_light',
            customOverrides: tui.CustomPaletteOverrides(
              cursorColor: tui.Color(0xFF, 0x00, 0xFF),
            ),
          ),
        ),
      );
      saveStoredPreferences(
        storage,
        FtermPreferences(cachedDarkTheme: tokyoDark),
      );
      final ws = _createWorkspace(
        storage: storage,
        themeCatalogLoader: () async => defaultBundleJson,
      );
      addTearDown(ws.dispose);

      final resolvedDark = ws.resolveThemeForSlot(.dark);
      expect(resolvedDark.id, equals('iterm2:tokyonight_storm'));
      expect(
        resolvedDark.cursorColor,
        equals(const tui.Color(0xFF, 0x00, 0xFF)),
      );

      // Before ensureLoaded, missing light theme falls back to polarity default.
      final resolvedMissingLight = ws.resolveThemeForSlot(.light);
      expect(resolvedMissingLight.id, equals('termui_light'));
      expect(
        resolvedMissingLight.cursorColor,
        equals(const tui.Color(0xFF, 0x00, 0xFF)),
      );

      // Load catalog and verify resolveThemeForSlot resolves a curated entry
      // from defaultBundleJson (with no prior cachedLightTheme in storage).
      await ws.themeCatalog.ensureLoaded();
      ws.updateWorkspaceSettings(
        ws.workspaceSettings.copyWith(
          themeSettings: ws.workspaceSettings.themeSettings.copyWith(
            lightThemeId: 'iterm2:tokyonight_day',
          ),
        ),
      );
      final resolvedLoadedLight = ws.resolveThemeForSlot(.light);
      expect(resolvedLoadedLight.id, equals('iterm2:tokyonight_day'));
      expect(
        resolvedLoadedLight.cursorColor,
        equals(const tui.Color(0xFF, 0x00, 0xFF)),
      );
    });

    test('openThemesFolder ensures directory exists, rejects invalid directory, and surfaces clipboard errors', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final tempRoot = await Directory.systemTemp.createTemp(
        'fterm_open_themes_folder_',
      );
      addTearDown(() => tempRoot.delete(recursive: true));

      // 1. Creates missing directory before invoking handler.
      final themesDir = Directory(p.join(tempRoot.path, 'themes'));
      expect(await themesDir.exists(), isFalse);
      final openedPaths = <String>[];
      final ws = _createWorkspace(
        storage: _MemorySettingsStorage(),
        themeUserStore: IoThemeUserStore(directory: themesDir),
        themeCatalogLoader: () async => defaultBundleJson,
        openDirectoryHandler: (path) async => openedPaths.add(path),
      );
      addTearDown(ws.dispose);

      expect(await ws.openThemesFolder(), isTrue);
      expect(await themesDir.exists(), isTrue);
      expect(openedPaths, equals(<String>[themesDir.path]));

      // 2. Rejects non-directory path without invoking handler.
      final blockingFile = File(p.join(tempRoot.path, 'not_a_dir'));
      await blockingFile.writeAsString('file');
      final badOpened = <String>[];
      final badWs = _createWorkspace(
        storage: _MemorySettingsStorage(),
        themeUserStore: IoThemeUserStore(
          directory: Directory(blockingFile.path),
        ),
        themeCatalogLoader: () async => defaultBundleJson,
        openDirectoryHandler: (path) async => badOpened.add(path),
      );
      addTearDown(badWs.dispose);

      expect(await badWs.openThemesFolder(), isFalse);
      expect(badOpened, isEmpty);
      expect(badWs.statusBanner, contains('Failed to open themes folder'));

      // 3. Surfaces Clipboard.setData failure instead of falsely claiming copied.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              throw PlatformException(
                code: 'clipboard_error',
                message: 'denied',
              );
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final clipWs = _createWorkspace(
        storage: _MemorySettingsStorage(),
        themeUserStore: IoThemeUserStore(directory: themesDir),
        themeCatalogLoader: () async => defaultBundleJson,
      );
      addTearDown(clipWs.dispose);

      expect(await clipWs.openThemesFolder(), isFalse);
      expect(
        clipWs.statusBanner,
        contains('Failed to copy themes folder path'),
      );
    });
  });
}

final class _WatchRetryThemeUserStore implements ThemeUserStore {
  final Future<ThemeUserLoadResult> Function() onLoad;
  final Stream<ThemeDirectoryChange> Function() onWatch;

  _WatchRetryThemeUserStore({required this.onLoad, required this.onWatch});

  @override
  String? get themesDirectoryPath => null;

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<ThemeUserLoadResult> loadUserThemes() => onLoad();

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async => const <ThemeCatalogEntry>[];

  @override
  Future<bool> deleteUserTheme(String id) async => false;

  @override
  Stream<ThemeDirectoryChange> watchChanges() => onWatch();

  @override
  void dispose() {}
}

final class _ManualQueueThemeUserStore implements ThemeUserStore {
  final Future<ThemeUserLoadResult> Function() _onLoad;

  _ManualQueueThemeUserStore(this._onLoad);

  @override
  String? get themesDirectoryPath => null;

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<ThemeUserLoadResult> loadUserThemes() => _onLoad();

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async => const <ThemeCatalogEntry>[];

  @override
  Future<bool> deleteUserTheme(String id) async => false;

  @override
  Stream<ThemeDirectoryChange> watchChanges() =>
      const Stream<ThemeDirectoryChange>.empty();

  @override
  void dispose() {}
}
