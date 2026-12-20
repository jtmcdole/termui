import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/automation/automation_models.dart';
import 'package:fterm/src/automation/automation_router.dart';
import 'package:fterm/src/fonts/google_font_service.dart';
import 'package:fterm/src/fonts/system_font_models.dart';
import 'package:fterm/src/fterm_app.dart' show CastLaunchConfig;
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart' show SessionId;
import 'package:termui_flutter/termui_flutter.dart'
    show DisabledShaderBackend, TerminalShaderController;
import 'package:termui_pty/termui_pty.dart';

void main() {
  late String curatedJson;

  setUpAll(() {
    curatedJson = File('assets/themes/curated_themes.json').readAsStringSync();
  });

  ({
    FtermWorkspaceController workspace,
    AutomationRouter router,
    _MemorySettingsStorage storage,
  })
  createHarness({
    Future<String> Function()? themeCatalogLoader,
    List<ThemeCatalogEntry> userThemes = const <ThemeCatalogEntry>[],
    LocalHostDriver? localHostDriver,
    GoogleFontService? googleFontService,
    Future<void> Function()? awaitFrameSettle,
  }) {
    final storage = _MemorySettingsStorage();
    final repo = CastClientRepository(
      transport: WsClientTransport(
        serverUri: CastLaunchConfig.defaultServerUri,
        token: '',
      ),
    );
    final ws = FtermWorkspaceController(
      launchConfig: CastLaunchConfig(
        serverUri: Uri.parse('ws://127.0.0.1:9999/ws'),
        promptForConnection: false,
      ),
      repository: repo,
      localHostDriver: localHostDriver ?? _NoOpLocalHostDriver(),
      audioController: FtermAudioController(
        initialMuted: false,
        requireUserGesture: false,
      ),
      storage: storage,
      resizeDebounce: Duration.zero,
      shaderController: TerminalShaderController(
        backendFactory: (_) => const DisabledShaderBackend(),
      ),
      themeCatalogLoader: themeCatalogLoader ?? () async => curatedJson,
      themeUserStore: _FakeThemeUserStore(userThemes),
      googleFontService: googleFontService,
    );
    addTearDown(ws.dispose);
    final router = AutomationRouter(
      workspace: ws,
      windowBridge: const UnsupportedAutomationWindowBridge(),
      readPointerDispatcher: () => null,
      awaitFrameSettle: awaitFrameSettle ?? () async {},
    );
    return (workspace: ws, router: router, storage: storage);
  }

  group('GET /v1/themes', () {
    test(
      'returns active slot IDs and built-in, curated, and user theme summaries',
      () async {
        final userOcean = ThemeCatalogEntry.fromTheme(
          theme: tui.TerminalColorTheme.solarizedDark.copyWith(
            id: 'user:custom_ocean',
            name: 'Custom Ocean',
          ),
          source: .user,
        );
        final h = createHarness(userThemes: <ThemeCatalogEntry>[userOcean]);

        final res = await h.router.handleRequest(
          const AutomationHttpRequest(method: 'GET', path: '/v1/themes'),
        );
        expect(res.statusCode, equals(200));
        final result = _resultMap(res);
        expect(result['theme'], equals(h.workspace.activeTerminalTheme.id));
        expect(result['appearanceMode'], equals('system'));
        expect(result['darkThemeId'], equals('termui_dark'));
        expect(result['lightThemeId'], equals('termui_light'));

        final summaries = (result['themes']! as List<Object?>)
            .cast<Map<String, Object?>>();
        final ids = <String>{
          for (final item in summaries) item['id']! as String,
        };
        expect(
          ids,
          containsAll(<String>[
            'termui_dark',
            'termui_light',
            'iterm2:tokyonight_storm',
            'iterm2:tokyonight_day',
            'iterm2:catppuccin_mocha',
            'user:custom_ocean',
          ]),
        );
      },
    );

    test('rejects non-GET methods with 405 method_not_allowed', () async {
      final h = createHarness();
      final res = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/themes',
          body: <String, Object?>{},
        ),
      );
      expect(res.statusCode, equals(405));
      expect(_errorCode(res), equals('method_not_allowed'));
    });
  });

  group('GET /v1/themes/{themeId}', () {
    test('resolves encoded curated ID, legacy alias, display name, multi-URL source, built-in, and user themes', () async {
      final userOcean = ThemeCatalogEntry.fromTheme(
        theme: tui.TerminalColorTheme.solarizedDark.copyWith(
          id: 'user:custom_ocean',
          name: 'Custom Ocean',
        ),
        source: .user,
      );
      final h = createHarness(userThemes: <ThemeCatalogEntry>[userOcean]);

      final stormRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'GET',
          path: '/v1/themes/iterm2%3Atokyonight_storm',
        ),
      );
      expect(stormRes.statusCode, equals(200));
      final storm = _resultMap(stormRes);
      expect(storm['id'], equals('iterm2:tokyonight_storm'));
      expect(storm['name'], equals('TokyoNight Storm'));
      expect(storm['brightness'], equals('dark'));
      expect(storm['source'], equals('bundled'));
      expect(storm['pairedThemeId'], equals('iterm2:tokyonight_day'));
      expect(storm['visualGroup'], equals('cool_blue'));
      expect(storm['license'], equals('Apache-2.0'));
      expect(
        storm['sourceUrl'],
        equals('https://github.com/folke/tokyonight.nvim'),
      );
      final stormColors = storm['colors']! as Map<String, Object?>;
      expect(stormColors['foreground'], equals('#C0CAF5'));
      expect(stormColors['background'], equals('#24283B'));
      expect(stormColors['selectionForeground'], equals('#C0CAF5'));
      expect(stormColors['ansi']! as List<Object?>, hasLength(16));

      final aliasRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'GET',
          path: '/v1/themes/catppuccin_mocha',
        ),
      );
      expect(aliasRes.statusCode, equals(200));
      expect(_resultMap(aliasRes)['id'], equals('iterm2:catppuccin_mocha'));

      final nameRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'GET',
          path: '/v1/themes/TokyoNight%20Storm',
        ),
      );
      expect(nameRes.statusCode, equals(200));
      expect(_resultMap(nameRes)['id'], equals('iterm2:tokyonight_storm'));

      final alabasterRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'GET',
          path: '/v1/themes/iterm2%3Aalabaster',
        ),
      );
      expect(alabasterRes.statusCode, equals(200));
      expect(
        _resultMap(alabasterRes)['sourceUrl'],
        contains('iterm2-theme-alabaster'),
      );

      final builtInRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'GET',
          path: '/v1/themes/termui_dark',
        ),
      );
      expect(builtInRes.statusCode, equals(200));
      final builtInColors =
          _resultMap(builtInRes)['colors']! as Map<String, Object?>;
      expect(builtInColors.containsKey('selectionForeground'), isFalse);
      expect(builtInColors['ansi']! as List<Object?>, hasLength(16));

      final userRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'GET',
          path: '/v1/themes/user%3Acustom_ocean',
        ),
      );
      expect(userRes.statusCode, equals(200));
      final userDetail = _resultMap(userRes);
      expect(userDetail['id'], equals('user:custom_ocean'));
      expect(userDetail['name'], equals('Custom Ocean'));
      expect(userDetail['source'], equals('user'));
      expect(userDetail.containsKey('license'), isFalse);
      expect(userDetail.containsKey('sourceUrl'), isFalse);
      expect(
        (userDetail['colors']! as Map<String, Object?>)['ansi']!
            as List<Object?>,
        hasLength(16),
      );
    });

    test('returns structured error codes for invalid encoding, unknown themes, malformed paths, and methods', () async {
      final h = createHarness();

      final invalidUtf8 = await h.router.handleRequest(
        const AutomationHttpRequest(method: 'GET', path: '/v1/themes/%FF'),
      );
      expect(invalidUtf8.statusCode, equals(400));
      expect(_errorCode(invalidUtf8), equals('bad_request'));

      final invalidPercent = await h.router.handleRequest(
        const AutomationHttpRequest(method: 'GET', path: '/v1/themes/%ZZ'),
      );
      expect(invalidPercent.statusCode, equals(400));
      expect(_errorCode(invalidPercent), equals('bad_request'));

      final missingTheme = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'GET',
          path: '/v1/themes/nonexistent',
        ),
      );
      expect(missingTheme.statusCode, equals(404));
      expect(_errorCode(missingTheme), equals('theme_not_found'));

      final encodedSlash = await h.router.handleRequest(
        const AutomationHttpRequest(method: 'GET', path: '/v1/themes/a%2Fb'),
      );
      expect(encodedSlash.statusCode, equals(404));
      expect(_errorCode(encodedSlash), equals('theme_not_found'));

      final nestedPath = await h.router.handleRequest(
        const AutomationHttpRequest(method: 'GET', path: '/v1/themes/a/b'),
      );
      expect(nestedPath.statusCode, equals(404));
      expect(_errorCode(nestedPath), equals('not_found'));

      final emptyTrailing = await h.router.handleRequest(
        const AutomationHttpRequest(method: 'GET', path: '/v1/themes/'),
      );
      expect(emptyTrailing.statusCode, equals(404));
      expect(_errorCode(emptyTrailing), equals('not_found'));

      final wrongMethod = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/themes/termui_dark',
          body: <String, Object?>{},
        ),
      );
      expect(wrongMethod.statusCode, equals(405));
      expect(_errorCode(wrongMethod), equals('method_not_allowed'));
    });
  });

  group('POST /v1/ui theme and overlay updates', () {
    test('rejects conflicting fields, unknown appearanceMode, and unknown theme/slot IDs with bad_request', () async {
      final h = createHarness();
      final invalidPayloads = <Map<String, Object?>>[
        const <String, Object?>{
          'theme': 'iterm2:tokyonight_storm',
          'darkThemeId': 'termui_dark',
        },
        const <String, Object?>{
          'theme': 'iterm2:tokyonight_storm',
          'lightThemeId': 'termui_light',
        },
        const <String, Object?>{'appearanceMode': 'twilight'},
        const <String, Object?>{'theme': 'nonexistent_theme_xyz'},
        const <String, Object?>{'darkThemeId': 'nonexistent_dark_xyz'},
        const <String, Object?>{'lightThemeId': 'nonexistent_light_xyz'},
      ];

      for (final payload in invalidPayloads) {
        final res = await h.router.handleRequest(
          AutomationHttpRequest(method: 'POST', path: '/v1/ui', body: payload),
        );
        expect(res.statusCode, equals(400), reason: 'payload=$payload');
        expect(
          _errorCode(res),
          equals('bad_request'),
          reason: 'payload=$payload',
        );
      }
    });

    test('supports implicit polarity, explicit appearanceMode override, single-slot, and dual-slot updates', () async {
      final h = createHarness();

      final lightRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'theme': 'termui_light'},
        ),
      );
      expect(lightRes.statusCode, equals(200));
      expect(_resultMap(lightRes)['appearanceMode'], equals('light'));

      final systemThemeRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{
            'appearanceMode': 'system',
            'theme': 'TokyoNight Storm',
          },
        ),
      );
      expect(systemThemeRes.statusCode, equals(200));
      final systemUi = _resultMap(systemThemeRes);
      expect(systemUi['appearanceMode'], equals('system'));
      expect(systemUi['darkThemeId'], equals('iterm2:tokyonight_storm'));
      expect(systemUi['lightThemeId'], equals('termui_light'));
      expect(
        h.workspace.preferences.cachedDarkTheme?.id,
        equals('iterm2:tokyonight_storm'),
      );

      final dualRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{
            'darkThemeId': 'catppuccin_mocha',
            'lightThemeId': 'TokyoNight Day',
            'appearanceMode': 'light',
          },
        ),
      );
      expect(dualRes.statusCode, equals(200));
      final dualUi = _resultMap(dualRes);
      expect(dualUi['appearanceMode'], equals('light'));
      expect(dualUi['theme'], equals('iterm2:tokyonight_day'));
      expect(dualUi['darkThemeId'], equals('iterm2:catppuccin_mocha'));
      expect(dualUi['lightThemeId'], equals('iterm2:tokyonight_day'));
      final availableThemes = (dualUi['availableThemes']! as List<Object?>)
          .cast<String>();
      expect(availableThemes.first, equals('iterm2:tokyonight_day'));
      expect(availableThemes, hasLength(7));

      final lightOnlyRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'lightThemeId': 'solarized_light'},
        ),
      );
      expect(lightOnlyRes.statusCode, equals(200));
      expect(
        _resultMap(lightOnlyRes)['lightThemeId'],
        equals('solarized_light'),
      );

      final darkOnlyRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'darkThemeId': 'iterm2:tokyonight_storm'},
        ),
      );
      expect(darkOnlyRes.statusCode, equals(200));
      expect(
        _resultMap(darkOnlyRes)['darkThemeId'],
        equals('iterm2:tokyonight_storm'),
      );

      final modeOnlyRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'appearanceMode': 'dark'},
        ),
      );
      expect(modeOnlyRes.statusCode, equals(200));
      expect(_resultMap(modeOnlyRes)['appearanceMode'], equals('dark'));
      expect(
        _resultMap(modeOnlyRes)['theme'],
        equals('iterm2:tokyonight_storm'),
      );
    });

    test('no-op appearanceMode and no-op dual-slot updates roll back stale theme previews', () async {
      final h = createHarness();
      final ws = h.workspace;
      await ws.themeCatalog.ensureLoaded();
      ws.setThemeSettings(
        ws.workspaceSettings.themeSettings.copyWith(
          appearanceMode: .dark,
          darkThemeId: 'iterm2:tokyonight_storm',
          lightThemeId: 'solarized_light',
        ),
      );

      ws.previewTheme(tui.TerminalColorTheme.highContrastLight);
      expect(ws.activeTerminalTheme.id, equals('high_contrast_light'));
      final modeNoOp = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'appearanceMode': 'dark'},
        ),
      );
      expect(modeNoOp.statusCode, equals(200));
      expect(_resultMap(modeNoOp)['theme'], equals('iterm2:tokyonight_storm'));
      expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));

      ws.previewTheme(tui.TerminalColorTheme.highContrastLight);
      expect(ws.activeTerminalTheme.id, equals('high_contrast_light'));
      final dualNoOp = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{
            'darkThemeId': 'iterm2:tokyonight_storm',
            'lightThemeId': 'solarized_light',
          },
        ),
      );
      expect(dualNoOp.statusCode, equals(200));
      expect(_resultMap(dualNoOp)['theme'], equals('iterm2:tokyonight_storm'));
      expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
    });

    test('opens thanks and commandPalette overlays via POST /v1/ui', () async {
      final h = createHarness();

      final thanksRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'overlay': 'thanks'},
        ),
      );
      expect(thanksRes.statusCode, equals(200));
      expect(_resultMap(thanksRes)['overlay'], equals('thanks'));
      expect(h.workspace.activeOverlay, equals(FtermOverlay.thanks));

      final paletteRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'overlay': 'commandPalette'},
        ),
      );
      expect(paletteRes.statusCode, equals(200));
      expect(_resultMap(paletteRes)['overlay'], equals('commandPalette'));
      expect(h.workspace.activeOverlay, equals(FtermOverlay.commandPalette));

      final noneRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'overlay': 'none'},
        ),
      );
      expect(noneRes.statusCode, equals(200));
      expect(_resultMap(noneRes)['overlay'], equals('none'));
      expect(h.workspace.activeOverlay, equals(FtermOverlay.none));
    });
  });

  group('Workspace disposal during catalog load', () {
    test('in-flight GET /v1/themes, GET /v1/themes/<id>, and POST /v1/ui return 503 server_stopped after dispose', () async {
      final gate = Completer<String>();
      final h = createHarness(themeCatalogLoader: () => gate.future);

      final listFuture = h.router.handleRequest(
        const AutomationHttpRequest(method: 'GET', path: '/v1/themes'),
      );
      final detailFuture = h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'GET',
          path: '/v1/themes/iterm2%3Atokyonight_storm',
        ),
      );
      final postFuture = h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'theme': 'TokyoNight Storm'},
        ),
      );

      await Future<void>.delayed(Duration.zero);
      await h.workspace.dispose();
      gate.complete(curatedJson);

      final responses = await [listFuture, detailFuture, postFuture].wait;
      for (final res in responses) {
        expect(res.statusCode, equals(503));
        expect(_errorCode(res), equals('server_stopped'));
      }

      // Subsequent calls on the already-disposed workspace also return 503.
      final afterDisposeList = await h.router.handleRequest(
        const AutomationHttpRequest(method: 'GET', path: '/v1/themes'),
      );
      expect(afterDisposeList.statusCode, equals(503));
      expect(_errorCode(afterDisposeList), equals('server_stopped'));

      final afterDisposeDetail = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'GET',
          path: '/v1/themes/termui_dark',
        ),
      );
      expect(afterDisposeDetail.statusCode, equals(503));
      expect(_errorCode(afterDisposeDetail), equals('server_stopped'));

      final afterDisposePost = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'appearanceMode': 'dark'},
        ),
      );
      expect(afterDisposePost.statusCode, equals(503));
      expect(_errorCode(afterDisposePost), equals('server_stopped'));
    });

    test(
      'POST /v1/ui rejects blank theme fields without loading a cold catalog',
      () async {
        var loadCalls = 0;
        final h = createHarness(
          themeCatalogLoader: () async {
            loadCalls++;
            return curatedJson;
          },
        );

        for (final field in const <String>[
          'theme',
          'darkThemeId',
          'lightThemeId',
        ]) {
          final res = await h.router.handleRequest(
            AutomationHttpRequest(
              method: 'POST',
              path: '/v1/ui',
              body: <String, Object?>{field: '   '},
            ),
          );
          expect(res.statusCode, equals(400));
          expect(_errorCode(res), equals('bad_request'));
        }
        expect(loadCalls, equals(0));
      },
    );

    test('no-op single-slot POST /v1/ui emits 0 DEC 2031 notifications and rolls back active previews', () async {
      final driver = _RecordingLocalHostDriver();
      final h = createHarness(localHostDriver: driver);
      await h.workspace.openLocalShellTab();

      // Switch dark slot to TokyoNight Storm.
      final firstRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'darkThemeId': 'iterm2:tokyonight_storm'},
        ),
      );
      expect(firstRes.statusCode, equals(200));
      driver.hosts.single.colorSchemeUpdates.clear();

      // No-op single-slot update must emit 0 DEC 2031 notifications.
      final noOpRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'darkThemeId': 'iterm2:tokyonight_storm'},
        ),
      );
      expect(noOpRes.statusCode, equals(200));
      expect(driver.hosts.single.colorSchemeUpdates, isEmpty);

      // No-op single-slot update while a transient preview is active rolls back
      // the preview without emitting spurious DEC 2031 notifications.
      h.workspace.previewTheme(tui.TerminalColorTheme.solarizedLight);
      expect(h.workspace.activeTerminalTheme.id, equals('solarized_light'));
      driver.hosts.single.colorSchemeUpdates.clear();

      final rollbackRes = await h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'darkThemeId': 'iterm2:tokyonight_storm'},
        ),
      );
      expect(rollbackRes.statusCode, equals(200));
      expect(
        h.workspace.activeTerminalTheme.id,
        equals('iterm2:tokyonight_storm'),
      );
      expect(driver.hosts.single.colorSchemeUpdates, isEmpty);
    });

    test('POST /v1/ui returns 503 immediately without awaiting frame settle when disposed during selectFont', () async {
      final fontLoadStarted = Completer<void>();
      final fontLoadGate = Completer<ResolvedTerminalFont>();
      var frameSettleCalls = 0;
      final h = createHarness(
        googleFontService: _GatedGoogleFontService(
          onLoad: (_) {
            if (!fontLoadStarted.isCompleted) fontLoadStarted.complete();
            return fontLoadGate.future;
          },
        ),
        awaitFrameSettle: () async {
          frameSettleCalls++;
        },
      );

      final postFuture = h.router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{
            'fontFamily': 'JetBrains Mono',
            'fontSource': 'google',
            'appearanceMode': 'light',
          },
        ),
      );

      await fontLoadStarted.future.timeout(const Duration(seconds: 2));
      await h.workspace.dispose();
      fontLoadGate.complete(ResolvedTerminalFont.defaultBundled);

      final res = await postFuture;
      expect(res.statusCode, equals(503));
      expect(_errorCode(res), equals('server_stopped'));
      expect(frameSettleCalls, equals(0));
    });
  });
}

Map<String, Object?> _resultMap(AutomationHttpResponse res) =>
    res.body['result']! as Map<String, Object?>;

String? _errorCode(AutomationHttpResponse res) {
  final error = res.body['error'] as Map<String, Object?>?;
  return error?['code'] as String?;
}

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> _values = <String, String>{};

  @override
  String? getItem(String key) => _values[key];

  @override
  void setItem(String key, String value) {
    _values[key] = value;
  }
}

final class _NoOpLocalHostDriver implements LocalHostDriver {
  @override
  bool get isSupported => false;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) =>
      throw UnimplementedError();

  @override
  Future<void> dispose() async {}
}

final class _FakeThemeUserStore implements ThemeUserStore {
  final List<ThemeCatalogEntry> _entries;

  _FakeThemeUserStore(this._entries);

  @override
  String? get themesDirectoryPath => '/tmp/fterm-test-themes';

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<ThemeUserLoadResult> loadUserThemes() async =>
      ThemeUserLoadResult(entries: List<ThemeCatalogEntry>.of(_entries));

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) => throw UnimplementedError();

  @override
  Future<bool> deleteUserTheme(String id) async => false;

  @override
  Stream<ThemeDirectoryChange> watchChanges() =>
      const Stream<ThemeDirectoryChange>.empty();

  @override
  void dispose() {}
}

final class _GatedGoogleFontService implements GoogleFontService {
  final Future<ResolvedTerminalFont> Function(String family) onLoad;

  _GatedGoogleFontService({required this.onLoad});

  @override
  List<FontCatalogEntry> listAvailableFonts() => const <FontCatalogEntry>[
    FontCatalogEntry(
      family: 'JetBrains Mono',
      source: .google,
      isMonospace: true,
    ),
  ];

  @override
  Future<ResolvedTerminalFont> loadFamily(String family) => onLoad(family);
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
