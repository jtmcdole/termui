import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fonts/system_font_models.dart';
import 'package:fterm/src/fonts/system_font_service.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/themes/theme_catalog_controller.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/ui/settings/fterm_settings_overlay.dart';
import 'package:fterm/src/ui/settings/settings_catalog.dart';
import 'package:fterm/src/ui/settings/settings_primitives.dart';
import 'package:fterm/src/ui/settings/settings_sections.dart';
import 'package:fterm/src/update/update_service.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_flutter/termui_flutter.dart'
    show DisabledShaderBackend, TerminalShaderController;

import 'support/blender_button_test_helpers.dart';

final class _MemStorage implements SettingsStorage {
  final Map<String, String> _map = <String, String>{};
  @override
  String? getItem(String key) => _map[key];
  @override
  void setItem(String key, String value) => _map[key] = value;
}

final class _NoopHostDriver implements LocalHostDriver {
  @override
  bool get isSupported => true;
  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) =>
      throw UnimplementedError();
  @override
  Future<void> dispose() async {}
}

final class _FakeSystemFontService implements SystemFontService {
  int listCalls = 0;

  @override
  Future<({List<FontCatalogEntry> fonts, bool osDiscoverySupported})>
  listFonts() async {
    listCalls++;
    return (fonts: const <FontCatalogEntry>[], osDiscoverySupported: true);
  }
}

final class _FakeShaderProfileStore implements ShaderProfileStore {
  @override
  final String? shadersDirectoryPath = '/tmp/fterm/shaders';

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  final Map<String, String> shaders = <String, String>{};
  final Map<String, Uint8List> wallpapers = <String, Uint8List>{};

  @override
  Future<List<String>> listShaderFiles() async => [...shaders.keys]..sort();

  @override
  Future<String> loadShaderSource(String pathOrKey) async {
    final src = shaders[pathOrKey];
    if (src == null) {
      throw ShaderAssetException(
        'Shader file not found.',
        pathOrKey: pathOrKey,
      );
    }
    return src;
  }

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) async {
    final bytes = wallpapers[pathOrKey];
    if (bytes == null) {
      throw ShaderAssetException('Wallpaper not found.', pathOrKey: pathOrKey);
    }
    validateWallpaperBytes(bytes, pathOrKey: pathOrKey);
    return bytes;
  }

  @override
  Future<void> saveShaderSource(String name, String glslSource) async {
    shaders[name] = glslSource;
  }

  @override
  Future<void> saveWallpaperBytes(String key, Uint8List bytes) async {
    validateWallpaperBytes(bytes, pathOrKey: key);
    wallpapers[key] = bytes;
  }

  @override
  Stream<ShaderDirectoryChange> watchShaderDirectory() =>
      const Stream<ShaderDirectoryChange>.empty();

  @override
  void dispose() {}
}

final class _AvailableUpdateService implements UpdateService {
  @override
  final FtermSemVer currentVersion = FtermSemVer.parse('0.2.2');

  @override
  SelfUpdateCapability get capability => SelfUpdateCapability.supported;

  @override
  Future<UpdateCheckOutcome> checkForUpdates({
    required bool includePrereleases,
    String? lastEtag,
    List<String> cachedTags = const [],
  }) async => UpdateCheckOutcome(
    availableUpdate: AvailableUpdate(
      version: FtermSemVer.parse('9.9.9'),
      tagName: 'fterm-v9.9.9',
      notes: 'Test update',
      htmlUrl: Uri.parse('https://example.invalid/release'),
      asset: ReleaseAssetInfo(
        name: 'fterm.zip',
        browserDownloadUrl: Uri.parse('https://example.invalid/fterm.zip'),
        size: 1024,
        sha256Hex: '0' * 64,
      ),
    ),
    tagEtag: 'etag-1',
    cachedTags: const ['fterm-v9.9.9'],
    cacheTagState: true,
  );

  @override
  Future<Set<CompanionBinary>> detectInstalledCompanions() async => const {};

  @override
  Future<StagedUpdate> stageUpdate(
    AvailableUpdate update, {
    Set<CompanionBinary> companions = const {},
    void Function(DownloadProgress progress)? onProgress,
  }) => throw UnimplementedError();

  @override
  Future<void> installCompanion(
    CompanionBinary binary, {
    void Function(DownloadProgress progress)? onProgress,
  }) => throw UnimplementedError();

  @override
  bool hasSiblingInstances() => false;

  @override
  bool prepareExclusiveSwapLock() => true;

  @override
  void cancelExclusiveSwapLock() {}

  @override
  Future<void> applyStagedUpdateAndExit(
    StagedUpdate staged, {
    required bool relaunch,
    List<String> relaunchArgs = const [],
    Future<void> Function()? beforeExitTeardown,
  }) async {}

  @override
  Future<void> revealStagedInFinder(StagedUpdate staged) async {}

  @override
  Future<void> runStartupCleanup() async {}

  @override
  void dispose() {}
}

Future<Uint8List> _createValidPng() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 4, 4),
    Paint()..color = const Color(0xFF3399CC),
  );
  final picture = recorder.endRecording();
  final img = await picture.toImage(4, 4);
  picture.dispose();
  try {
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    img.dispose();
  }
}

FtermWorkspaceController _buildWorkspace({
  _MemStorage? storage,
  UpdateService? updateService,
  ShaderProfileStore? shaderProfileStore,
  SystemFontService? systemFontService,
  ThemeUserStore? themeUserStore,
  ThemeCatalogBundleLoader? themeCatalogLoader,
  Future<void> Function(String directoryPath)? openDirectoryHandler,
}) {
  final transport = WsClientTransport(
    serverUri: CastLaunchConfig.defaultServerUri,
    token: '',
  );
  return FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: false),
    repository: CastClientRepository(transport: transport),
    localHostDriver: _NoopHostDriver(),
    audioController: FtermAudioController(
      initialMuted: false,
      requireUserGesture: false,
    ),
    storage: storage ?? _MemStorage(),
    updateService: updateService,
    resizeDebounce: Duration.zero,
    shaderProfileStore: shaderProfileStore,
    openDirectoryHandler: openDirectoryHandler,
    systemFontService: systemFontService,
    themeUserStore: themeUserStore,
    themeCatalogLoader: themeCatalogLoader,
    shaderController: TerminalShaderController(
      backendFactory: (_) => const DisabledShaderBackend(),
    ),
  );
}

Finder _k(String key) => find.byKey(ValueKey(key));

Future<void> _pumpSettings(
  WidgetTester tester,
  FtermWorkspaceController ws, {
  TargetPlatform platform = .linux,
  bool isWeb = false,
  Size surfaceSize = const Size(1000, 760),
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: platform),
      home: FtermShellScaffold(
        workspace: ws,
        onOpenUrl: (_) {},
        platformOverride: platform,
        isWebOverride: isWeb,
      ),
    ),
  );
  await tester.pump();
}

Future<void> _disposeWs(WidgetTester t, FtermWorkspaceController ws) async {
  await t.runAsync(ws.dispose);
  await t.pumpWidget(const SizedBox.shrink());
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('Blender-style Settings Overhaul', () {
    testWidgets(
      'renders 9 desktop sidebar tabs (6 on Web) and shows update badge dot',
      (tester) async {
        final ws = _buildWorkspace(updateService: _AvailableUpdateService());
        ws.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, ws);

        for (final section in FtermSettingsSection.values) {
          expect(_k('settings-tab-${section.name}'), findsOneWidget);
        }

        // Update dot appears on Updates tab once an actionable update exists.
        expect(_k('settings-tab-updates-dot'), findsNothing);
        await tester.runAsync(ws.updateViewModel.checkForUpdates);
        await tester.pump();
        expect(_k('settings-tab-updates-dot'), findsOneWidget);

        await _disposeWs(tester, ws);

        // Web mode hides Shell, Automation, and Updates.
        final webWs = _buildWorkspace();
        webWs.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, webWs, isWeb: true);
        for (final visible in const [
          FtermSettingsSection.interface,
          FtermSettingsSection.themes,
          FtermSettingsSection.typography,
          FtermSettingsSection.shaders,
          FtermSettingsSection.keyboard,
          FtermSettingsSection.connections,
          FtermSettingsSection.system,
        ]) {
          expect(_k('settings-tab-${visible.name}'), findsOneWidget);
        }
        for (final hidden in const [
          FtermSettingsSection.shell,
          FtermSettingsSection.automation,
          FtermSettingsSection.updates,
        ]) {
          expect(_k('settings-tab-${hidden.name}'), findsNothing);
        }
        await _disposeWs(tester, webWs);
      },
    );

    testWidgets(
      'remembers last visited section across reopen and honors deep-links',
      (tester) async {
        final ws = _buildWorkspace();
        ws.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, ws);

        // Defaults to Interface.
        expect(_k('settings-panel-interface-tab-bar'), findsOneWidget);

        // Switch to Themes, dismiss, and reopen via setOverlay -> restores Themes.
        await tester.tap(_k('settings-tab-themes'));
        await tester.pump();
        expect(_k('settings-panel-themes-appearance'), findsOneWidget);

        ws.dismissOverlay();
        await tester.pump();
        ws.setOverlay(FtermOverlay.settings);
        await tester.pump();
        expect(_k('settings-panel-themes-appearance'), findsOneWidget);

        // Deep-linking to Shaders overrides remembered section.
        ws.openSettingsOverlay(initialSection: .shaders);
        await tester.pump();
        expect(_k('settings-shaders-section'), findsOneWidget);

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'Typography tab fits specimen preview and expanded font picker inside 820x620 modal with zero vertical scroll',
      (tester) async {
        final ws = _buildWorkspace();
        ws.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, ws, surfaceSize: const Size(900, 700));

        await tester.tap(_k('settings-tab-typography'));
        await tester.pump();
        await tester.pump();

        final specimenFinder = _k('settings-font-specimen');
        final searchFinder = _k('settings-font-search');
        expect(specimenFinder, findsOneWidget);
        expect(searchFinder, findsOneWidget);

        final specimenRect = tester.getRect(specimenFinder);
        final searchRect = tester.getRect(searchFinder);
        expect(specimenRect.bottom, lessThanOrEqualTo(searchRect.top));

        final modalRect = tester.getRect(find.byType(FtermSettingsOverlay));
        final sectionRect = tester.getRect(
          find.byType(SettingsTypographySection),
        );
        expect(modalRect.width, lessThanOrEqualTo(820.0));
        expect(modalRect.height, lessThanOrEqualTo(620.0));
        expect(specimenRect.top, greaterThanOrEqualTo(modalRect.top));
        expect(searchRect.bottom, lessThanOrEqualTo(modalRect.bottom));
        expect(sectionRect.top, greaterThanOrEqualTo(modalRect.top));
        expect(sectionRect.bottom, lessThanOrEqualTo(modalRect.bottom));

        final scrollable = tester.state<ScrollableState>(
          find.ancestor(
            of: find.byType(SettingsTypographySection),
            matching: find.byType(Scrollable),
          ),
        );
        expect(scrollable.position.maxScrollExtent, equals(0.0));
        expect(tester.takeException(), isNull);

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'cross-category Settings search keeps font picker collapsed and skips OS font scan',
      (tester) async {
        final sys = _FakeSystemFontService();
        final ws = _buildWorkspace(systemFontService: sys);
        ws.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, ws);

        await tester.enterText(_k('settings-search-field'), 'font');
        await tester.pump();

        expect(_k('settings-panel-typography-font'), findsOneWidget);
        expect(_k('settings-font-family-button'), findsOneWidget);
        expect(_k('settings-font-search'), findsNothing);
        expect(sys.listCalls, equals(0));

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'collapses and expands panels and collapses CLI Shaders by default',
      (tester) async {
        final ws = _buildWorkspace();
        ws.openSettingsOverlay(initialSection: .shaders);
        await _pumpSettings(tester, ws);

        // CLI Shaders starts collapsed by default.
        expect(_k('settings-panel-header-shaders-cli'), findsOneWidget);
        expect(_k('settings-cli-shader-policy-section'), findsNothing);

        // Expanding reveals controls.
        await tester.ensureVisible(_k('settings-panel-header-shaders-cli'));
        await tester.tap(_k('settings-panel-header-shaders-cli'));
        await tester.pump();
        expect(_k('settings-cli-shader-policy-section'), findsOneWidget);

        // Collapsing hides controls again.
        await tester.tap(_k('settings-panel-header-shaders-cli'));
        await tester.pump();
        expect(_k('settings-cli-shader-policy-section'), findsNothing);

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'Themes dropdown, Appearance segmented toggle, Dock toggle, and System Sound controls mutate workspace',
      (tester) async {
        final ws = _buildWorkspace();
        ws.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, ws);

        // Interface -> Dock position segmented toggle.
        await tester.tap(_k('settings-dock-left'));
        await tester.pump();
        expect(ws.workspaceSettings.dockPosition, equals(DockPosition.left));

        // Themes -> Appearance mode + Theme preset dropdown.
        await tester.tap(_k('settings-tab-themes'));
        await tester.pump();
        await tester.tap(_k('settings-appearance-light'));
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.appearanceMode,
          equals(ThemeAppearanceMode.light),
        );

        await tester.ensureVisible(_k('settings-theme-row-solarized_light'));
        await tester.pump();
        await tester.tap(_k('settings-theme-row-solarized_light'));
        await tester.pumpAndSettle();
        expect(ws.activeTerminalTheme.id, equals('solarized_light'));

        // System -> Sound mute checkbox and volume slider.
        await tester.tap(_k('settings-tab-system'));
        await tester.pump();
        expect(_k('settings-panel-system-sound'), findsOneWidget);
        await tester.ensureVisible(_k('settings-audio-mute'));
        await tester.pump();
        await tester.tap(_k('settings-audio-mute'));
        await tester.pump();
        expect(ws.preferences.audioMuted, isTrue);

        final volSlider = tester.widget<Slider>(
          _k('settings-audio-volume-slider'),
        );
        volSlider.onChanged!(0.35);
        await tester.pump();
        expect(ws.preferences.audioVolume, closeTo(0.35, 0.001));
        expect(
          tester.widget<Text>(_k('settings-audio-volume-value')).data,
          equals('35%'),
        );

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'selecting an opposite-brightness Theme Preset switches appearanceMode and does not snap back',
      (tester) async {
        final ws = _buildWorkspace();
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(appearanceMode: .dark),
        );
        ws.openSettingsOverlay(initialSection: .themes);
        await _pumpSettings(tester, ws);

        expect(
          ws.workspaceSettings.themeSettings.appearanceMode,
          equals(ThemeAppearanceMode.dark),
        );

        await tester.ensureVisible(_k('settings-theme-row-solarized_light'));
        await tester.pump();
        await tester.tap(_k('settings-theme-row-solarized_light'));
        await tester.pumpAndSettle();

        expect(ws.activeTerminalTheme.id, equals('solarized_light'));
        expect(
          ws.workspaceSettings.themeSettings.appearanceMode,
          equals(ThemeAppearanceMode.light),
        );
        expect(
          find.descendant(
            of: _k('settings-theme-row-solarized_light'),
            matching: find.byIcon(Icons.check),
          ),
          findsOneWidget,
        );

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'Ctrl+F (Linux) and Cmd+F (macOS) focus the search field immediately on open before typing',
      (tester) async {
        final linuxWs = _buildWorkspace();
        linuxWs.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, linuxWs, platform: .linux);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          equals('fterm-settings-search'),
        );
        await _disposeWs(tester, linuxWs);

        final macWs = _buildWorkspace();
        macWs.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, macWs, platform: .macOS);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          equals('fterm-settings-search'),
        );
        await _disposeWs(tester, macWs);
      },
    );

    testWidgets(
      'live cross-category search filters panels, auto-expands collapsed panels, shows sidebar badges, and handles Esc',
      (tester) async {
        final ws = _buildWorkspace();
        ws.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, ws);

        // Ctrl+F focuses the search field immediately.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          equals('fterm-settings-search'),
        );

        // Searching "bell" surfaces System > Sound across categories.
        await tester.enterText(_k('settings-search-field'), 'bell');
        await tester.pump();
        expect(_k('settings-search-results'), findsOneWidget);
        expect(_k('settings-panel-system-sound'), findsOneWidget);
        expect(_k('settings-audio-mute'), findsOneWidget);
        expect(_k('settings-tab-count-system'), findsOneWidget);
        expect(_k('settings-panel-interface-tab-bar'), findsNothing);

        // Searching "sha256" auto-expands collapsed-by-default CLI Shaders panel.
        await tester.enterText(_k('settings-search-field'), 'sha256');
        await tester.pump();
        expect(_k('settings-panel-shaders-cli'), findsOneWidget);
        expect(_k('settings-reset-trusted-cli-hashes'), findsOneWidget);
        expect(_k('settings-tab-count-shaders'), findsOneWidget);

        // Clicking a sidebar tab during search clears query and navigates there.
        await tester.tap(_k('settings-tab-keyboard'));
        await tester.pump();
        expect(_k('settings-search-results'), findsNothing);
        expect(_k('settings-panel-keyboard-meta'), findsOneWidget);

        // Non-matching query displays empty state and Clear Search recovers.
        await tester.enterText(_k('settings-search-field'), 'zzznomatch999');
        await tester.pump();
        expect(_k('settings-search-empty'), findsOneWidget);
        await tester.tap(_k('settings-search-clear-empty'));
        await tester.pump();
        expect(_k('settings-search-empty'), findsNothing);
        expect(_k('settings-panel-keyboard-meta'), findsOneWidget);

        // First Escape clears an active search query WITHOUT closing Settings;
        // second Escape dismisses Settings.
        await tester.enterText(_k('settings-search-field'), 'crt');
        await tester.pump();
        expect(_k('settings-search-results'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.settings));
        expect(_k('settings-search-results'), findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.none));

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'Esc cancels the Reset All confirmation banner without closing Settings',
      (tester) async {
        final ws = _buildWorkspace();
        ws.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, ws);

        await tester.tap(_k('settings-prefs-menu'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-reset-defaults-menu-item'));
        await tester.pumpAndSettle();
        expect(_k('settings-reset-confirm-banner'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(_k('settings-reset-confirm-banner'), findsNothing);
        expect(ws.activeOverlay, equals(FtermOverlay.settings));

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'wallpaper editing survives background chromeNotifier ticks and surfaces invalid wallpaper errors inline on Themes',
      (tester) async {
        final store = _FakeShaderProfileStore();
        final ws = _buildWorkspace(shaderProfileStore: store);
        ws.openSettingsOverlay(initialSection: .themes);
        await _pumpSettings(tester, ws);

        await tester.ensureVisible(_k('settings-wallpaper-edit'));
        await tester.pump();
        await tester.tap(_k('settings-wallpaper-edit'));
        await tester.pump();

        final fieldFinder = _k('settings-wallpaper-path-field');
        await tester.ensureVisible(fieldFinder);
        await tester.pump();
        await tester.enterText(fieldFinder, '/unsaved/draft.png');
        await tester.pump();

        // Trigger an unrelated chromeNotifier update while editing wallpaper.
        ws.setCopyOnSelect(!ws.copyOnSelect);
        await tester.pump();
        expect(
          tester.widget<TextField>(fieldFinder).controller!.text,
          equals('/unsaved/draft.png'),
        );

        // Applying a missing wallpaper path displays the error inline on Themes.
        await tester.ensureVisible(_k('settings-wallpaper-apply'));
        await tester.pump();
        await tester.tap(_k('settings-wallpaper-apply'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(ws.lastWallpaperError, isNotNull);
        expect(_k('settings-wallpaper-error'), findsOneWidget);

        // Clearing wallpaper clears the inline error banner.
        await tester.tap(_k('settings-wallpaper-clear'));
        await tester.pump();
        expect(ws.lastWallpaperError, isNull);
        expect(_k('settings-wallpaper-error'), findsNothing);

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'resetSettingsToDefaults clears active wallpaper, custom shaders, and flushes storage so immediate reload keeps defaults',
      (tester) async {
        final storage = _MemStorage();
        final store = _FakeShaderProfileStore();
        final png = await tester.runAsync(_createValidPng);
        store.wallpapers['/tmp/wall.png'] = png!;
        store.shaders['fx.glsl'] =
            'void mainImage(out vec4 c, in vec2 u) { c = vec4(1.0); }';

        final ws = _buildWorkspace(storage: storage, shaderProfileStore: store);
        await tester.runAsync(() => ws.setBackgroundImagePath('/tmp/wall.png'));
        await tester.runAsync(
          () => ws.setForegroundShaderChain(const <String>['fx.glsl']),
        );
        ws.setFontSize(18.0);
        // Fire a throttled write right before reset to verify flush() wins.
        ws.updatePreferences(ws.preferences.copyWith(audioMuted: true));

        expect(ws.shaderController.wallpaperImage, isNotNull);
        expect(ws.foregroundShaderChain, equals(const <String>['fx.glsl']));
        expect(ws.effectiveFontSize, equals(18.0));

        ws.resetSettingsToDefaults();
        expect(ws.backgroundImagePath, isNull);
        expect(ws.shaderController.wallpaperImage, isNull);
        expect(ws.foregroundShaderChain, isEmpty);
        expect(ws.preferences.fontSize, isNull);
        expect(ws.preferences.audioMuted, isFalse);
        expect(ws.lastWallpaperError, isNull);
        expect(ws.lastShaderAssetError, isNull);

        // Immediate reload within the throttle cooldown must keep factory defaults.
        expect(ws.reloadSettingsFromStorage(), isTrue);
        expect(ws.backgroundImagePath, isNull);
        expect(ws.foregroundShaderChain, isEmpty);
        expect(ws.preferences.fontSize, isNull);
        expect(ws.preferences.audioMuted, isFalse);

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'bottom-left settings menu reloads from storage and resets all settings with confirmation',
      (tester) async {
        final storage = _MemStorage();
        final ws = _buildWorkspace(storage: storage);
        ws.setDockPosition(DockPosition.left);
        ws.updatePreferences(
          ws.preferences.copyWith(
            audioMuted: true,
            autoHideSingleTab: true,
            lastSeenWhatsNewVersion: '0.9.0',
          ),
        );
        ws.flushPendingSettings();

        ws.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, ws);

        // Mutate backing storage externally, then invoke Reload from Storage.
        saveStoredPreferences(
          storage,
          ws.preferences.copyWith(audioVolume: 0.25),
        );
        await tester.tap(_k('settings-prefs-menu'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-reload-storage'));
        await tester.pumpAndSettle();
        expect(ws.preferences.audioVolume, closeTo(0.25, 0.001));
        expect(
          tester.widget<Text>(_k('settings-status-feedback')).data,
          equals('Reloaded from storage'),
        );

        // Trigger Reset All to Defaults -> confirm banner appears; Cancel keeps state.
        await tester.tap(_k('settings-prefs-menu'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-reset-defaults-menu-item'));
        await tester.pumpAndSettle();
        expect(_k('settings-reset-confirm-banner'), findsOneWidget);

        await tester.tap(_k('settings-reset-cancel'));
        await tester.pump();
        expect(_k('settings-reset-confirm-banner'), findsNothing);
        expect(ws.preferences.audioMuted, isTrue);

        // Trigger Reset All again and confirm -> restores factory defaults while
        // preserving lastSeenWhatsNewVersion.
        await tester.tap(_k('settings-prefs-menu'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-reset-defaults-menu-item'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-reset-confirm'));
        await tester.pump();

        expect(_k('settings-reset-confirm-banner'), findsNothing);
        expect(ws.workspaceSettings.dockPosition, equals(DockPosition.top));
        expect(ws.preferences.audioMuted, isFalse);
        expect(ws.preferences.autoHideSingleTab, isFalse);
        expect(ws.preferences.lastSeenWhatsNewVersion, equals('0.9.0'));

        // Drain the status feedback timer cleanly.
        await tester.pump(const Duration(seconds: 3));

        // Verify Export and Import menu items open the transfer dialogs.
        await tester.tap(_k('settings-prefs-menu'));
        await tester.pumpAndSettle();
        expect(_k('settings-export-bundle'), findsOneWidget);
        expect(_k('settings-import-bundle'), findsOneWidget);
        await tester.tap(_k('settings-export-bundle'));
        await tester.pumpAndSettle();
        expect(_k('settings-export-dialog'), findsOneWidget);
        await tester.tap(_k('settings-transfer-close'));
        await tester.pumpAndSettle();

        await tester.tap(_k('settings-prefs-menu'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-import-bundle'));
        await tester.pumpAndSettle();
        expect(_k('settings-import-dialog'), findsOneWidget);
        await tester.tap(_k('settings-transfer-close'));
        await tester.pumpAndSettle();

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'renders cleanly on narrow viewports (520x480) including Updates, reset banner, search results, and expanded CLI Shaders',
      (tester) async {
        final ws = _buildWorkspace(updateService: _AvailableUpdateService());
        ws.setOverlay(FtermOverlay.settings);
        await _pumpSettings(
          tester,
          ws,
          platform: .windows,
          surfaceSize: const Size(520, 480),
        );

        await tester.runAsync(ws.updateViewModel.checkForUpdates);
        await tester.pump();

        for (final section in FtermSettingsSection.values) {
          final tab = _k('settings-tab-${section.name}');
          await tester.ensureVisible(tab);
          await tester.tap(tab);
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'section ${section.name} should not overflow at 520x480',
          );
        }

        // Expand CLI Shaders on Shaders page at narrow width.
        final shadersTab = _k('settings-tab-shaders');
        await tester.ensureVisible(shadersTab);
        await tester.tap(shadersTab);
        await tester.pump();
        await tester.ensureVisible(_k('settings-panel-header-shaders-cli'));
        await tester.tap(_k('settings-panel-header-shaders-cli'));
        await tester.pump();
        expect(_k('settings-cli-shader-policy-section'), findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'expanded CLI Shaders should not overflow at 520x480',
        );

        // Open Reset All confirmation banner at narrow width.
        await tester.tap(_k('settings-prefs-menu'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-reset-defaults-menu-item'));
        await tester.pumpAndSettle();
        expect(_k('settings-reset-confirm-banner'), findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'reset confirmation banner should not overflow at 520x480',
        );

        // Active cross-category search results at narrow width.
        await tester.enterText(_k('settings-search-field'), 'update');
        await tester.pump();
        expect(_k('settings-search-results'), findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'search results should not overflow at 520x480',
        );
        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'catalog drift guard: every visible SettingsSearchItem panelId renders its settings-panel widget when queried',
      (tester) async {
        final ws = _buildWorkspace(updateService: _AvailableUpdateService());
        ws.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, ws, platform: .windows);

        final testedDesktopPanels = <String>{};
        for (final item in SettingsCatalog.allSearchItems) {
          if (!testedDesktopPanels.add(item.panelId)) continue;
          await tester.enterText(_k('settings-search-field'), item.title);
          await tester.pump();
          expect(
            _k('settings-panel-${item.panelId}'),
            findsOneWidget,
            reason:
                'Desktop query "${item.title}" should render '
                'settings-panel-${item.panelId}',
          );
        }
        await _disposeWs(tester, ws);

        // Verify Web-visible catalog entries also match rendered panels.
        final webWs = _buildWorkspace();
        webWs.setOverlay(FtermOverlay.settings);
        await _pumpSettings(tester, webWs, isWeb: true);

        final testedWebPanels = <String>{};
        for (final item in SettingsCatalog.allSearchItems) {
          if (item.desktopOnly || item.windowsOnly) continue;
          if (!testedWebPanels.add(item.panelId)) continue;
          await tester.enterText(_k('settings-search-field'), item.title);
          await tester.pump();
          expect(
            _k('settings-panel-${item.panelId}'),
            findsOneWidget,
            reason:
                'Web query "${item.title}" should render '
                'settings-panel-${item.panelId}',
          );
        }
        await _disposeWs(tester, webWs);
      },
    );

    test('SettingsCatalog.search filters platform-specific items accurately and matches output volume & Web GLSL upload', () {
      final winResult = SettingsCatalog.search(
        'gpu adapter',
        isWeb: false,
        isDesktopHost: true,
        supportsUpdates: true,
        isWindows: true,
      );
      expect(winResult.totalMatches, equals(1));
      expect(
        winResult.panelMatches.single.matchedItemIds,
        contains('system-gpu-driver'),
      );

      final macResult = SettingsCatalog.search(
        'gpu adapter',
        isWeb: false,
        isDesktopHost: true,
        supportsUpdates: true,
        isWindows: false,
      );
      expect(macResult.totalMatches, equals(0));

      final webShellResult = SettingsCatalog.search(
        'zsh',
        isWeb: true,
        isDesktopHost: false,
        supportsUpdates: false,
        isWindows: false,
      );
      expect(webShellResult.totalMatches, equals(0));

      final outputResult = SettingsCatalog.search(
        'output',
        isWeb: false,
        isDesktopHost: true,
        supportsUpdates: true,
        isWindows: false,
      );
      expect(
        outputResult.panelMatches.expand((m) => m.matchedItemIds),
        contains('system-audio-volume'),
      );

      final webUploadResult = SettingsCatalog.search(
        'web glsl',
        isWeb: true,
        isDesktopHost: false,
        supportsUpdates: false,
        isWindows: false,
      );
      expect(webUploadResult.totalMatches, equals(1));
      expect(
        webUploadResult.panelMatches.single.panelId,
        equals('shaders-pipeline'),
      );
      expect(
        webUploadResult.panelMatches.single.matchedItemIds,
        contains('shaders-actions'),
      );
    });

    testWidgets(
      'every settings section uses BlenderButton/BlenderIconButton with no Material buttons',
      (tester) async {
        final ws = _buildWorkspace(updateService: _AvailableUpdateService());
        ws.setOverlay(.settings);
        await _pumpSettings(tester, ws, platform: .windows);
        final overlay = find.byType(FtermSettingsOverlay);
        expect(overlay, findsOneWidget);

        expect(
          find.descendant(of: overlay, matching: find.byType(BlenderButton)),
          findsWidgets,
        );
        expect(
          find.descendant(
            of: overlay,
            matching: find.byType(BlenderIconButton),
          ),
          findsWidgets,
        );

        var visitedSections = 0;
        for (final section in FtermSettingsSection.values) {
          final tabFinder = _k('settings-tab-${section.name}');
          if (tabFinder.evaluate().isEmpty) continue;
          visitedSections++;
          await tester.ensureVisible(tabFinder);
          await tester.tap(tabFinder);
          await tester.pump();

          expectNoMaterialControls(overlay, context: 'section ${section.name}');
        }
        expect(visitedSections, equals(FtermSettingsSection.values.length));

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'BlenderIconButton renders variants, disabled dimming, tooltip, and tap handling',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        final ws = _buildWorkspace();
        try {
          final palette = FtermOverlayPalette.fromTerminalTheme(
            ws.activeTerminalTheme,
          );
          var tapped = 0;

          expect(
            () => BlenderIconButton(
              icon: Icons.refresh,
              palette: palette,
              onPressed: null,
              size: 0,
            ),
            throwsAssertionError,
          );
          expect(
            () => BlenderIconButton(
              icon: Icons.refresh,
              palette: palette,
              onPressed: null,
              iconSize: 0,
            ),
            throwsAssertionError,
          );
          expect(
            () => BlenderIconButton(
              icon: Icons.refresh,
              palette: palette,
              onPressed: null,
              size: 16,
              iconSize: 20,
            ),
            throwsAssertionError,
          );

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Row(
                  children: [
                    BlenderIconButton(
                      buttonKey: const ValueKey('test-icon-secondary'),
                      icon: Icons.refresh,
                      tooltip: 'Refresh',
                      palette: palette,
                      onPressed: () => tapped++,
                    ),
                    BlenderIconButton(
                      buttonKey: const ValueKey('test-icon-disabled-ghost'),
                      icon: Icons.close,
                      variant: .ghost,
                      iconColor: palette.danger,
                      palette: palette,
                      onPressed: null,
                    ),
                    BlenderIconButton(
                      buttonKey: const ValueKey('test-icon-primary'),
                      icon: Icons.check,
                      variant: .primary,
                      palette: palette,
                      onPressed: () {},
                    ),
                    BlenderIconButton(
                      buttonKey: const ValueKey('test-icon-danger'),
                      icon: Icons.delete,
                      variant: .danger,
                      palette: palette,
                      onPressed: null,
                    ),
                  ],
                ),
              ),
            ),
          );

          await tester.tap(_k('test-icon-secondary'));
          await tester.pump();
          expect(tapped, equals(1));
          expect(find.byType(Tooltip), findsOneWidget);

          // Tooltip excludes itself from semantics so label is announced once.
          final refreshSemantics = tester.getSemantics(
            _k('test-icon-secondary'),
          );
          expect(refreshSemantics.label, equals('Refresh'));
          expect(refreshSemantics.tooltip, isEmpty);

          // Primary variant uses solid accent background and contrasting foreground.
          final primaryMaterial = tester.widget<Material>(
            find
                .ancestor(
                  of: _k('test-icon-primary'),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(primaryMaterial.color, equals(palette.accent));

          // Disabled danger variant dims background alpha by 0.45 and has null onTap.
          final dangerMaterial = tester.widget<Material>(
            find
                .ancestor(
                  of: _k('test-icon-danger'),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(
            dangerMaterial.color!.a,
            closeTo(palette.danger.a * 0.45, 0.02),
          );
          expect(tester.widget<InkWell>(_k('test-icon-danger')).onTap, isNull);

          // Disabled ghost stays fully transparent (not dimmed to black).
          final ghostMaterial = tester.widget<Material>(
            find
                .ancestor(
                  of: _k('test-icon-disabled-ghost'),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(ghostMaterial.color, equals(Colors.transparent));

          // Disabled ghost custom iconColor is dimmed.
          final ghostIcon = tester.widget<Icon>(
            find.descendant(
              of: _k('test-icon-disabled-ghost'),
              matching: find.byType(Icon),
            ),
          );
          expect(ghostIcon.color!.a, closeTo(palette.danger.a * 0.42, 0.02));
        } finally {
          semanticsHandle.dispose();
          await _disposeWs(tester, ws);
        }
      },
    );

    testWidgets(
      'buildFtermOverlayHeader renders ghost BlenderIconButton with optional closeButtonKey',
      (tester) async {
        final ws = _buildWorkspace();
        try {
          final palette = FtermOverlayPalette.fromTerminalTheme(
            ws.activeTerminalTheme,
          );
          var closeTaps = 0;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    buildFtermOverlayHeader(
                      title: 'Active Modal',
                      palette: palette,
                      onClose: () => closeTaps++,
                      closeButtonKey: const ValueKey('header-close-active'),
                    ),
                    buildFtermOverlayHeader(
                      title: 'Disabled Modal',
                      palette: palette,
                      onClose: null,
                      closeButtonKey: const ValueKey('header-close-disabled'),
                    ),
                  ],
                ),
              ),
            ),
          );

          expect(find.text('Active Modal'), findsOneWidget);
          expect(find.byType(BlenderIconButton), findsNWidgets(2));
          expectNoMaterialControls(find.byType(Scaffold));

          await tester.tap(_k('header-close-active'));
          await tester.pump();
          expect(closeTaps, equals(1));

          final activeButton = tester.widget<BlenderIconButton>(
            find.ancestor(
              of: _k('header-close-active'),
              matching: find.byType(BlenderIconButton),
            ),
          );
          expect(activeButton.tooltip, equals('Close (Esc)'));
          expect(activeButton.variant, equals(BlenderButtonVariant.ghost));

          final disabledIcon = tester.widget<Icon>(
            find.descendant(
              of: _k('header-close-disabled'),
              matching: find.byType(Icon),
            ),
          );
          expect(
            disabledIcon.color,
            equals(palette.muted.withValues(alpha: palette.muted.a * 0.42)),
          );
          expect(
            tester.widget<InkWell>(_k('header-close-disabled')).onTap,
            isNull,
          );
        } finally {
          await _disposeWs(tester, ws);
        }
      },
    );

    testWidgets(
      'BlenderButton foregroundColor overrides enabled/disabled colors and falls back to variant default',
      (tester) async {
        final ws = _buildWorkspace();
        try {
          final palette = FtermOverlayPalette.fromTerminalTheme(
            ws.activeTerminalTheme,
          );
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Row(
                  children: [
                    BlenderButton(
                      buttonKey: const ValueKey('test-btn-fg-default'),
                      label: 'Default Ghost',
                      icon: Icons.undo,
                      variant: .ghost,
                      palette: palette,
                      onPressed: () {},
                    ),
                    BlenderButton(
                      buttonKey: const ValueKey('test-btn-fg-enabled'),
                      label: 'Revert',
                      icon: Icons.undo,
                      variant: .ghost,
                      foregroundColor: palette.warning,
                      palette: palette,
                      onPressed: () {},
                    ),
                    BlenderButton(
                      buttonKey: const ValueKey('test-btn-fg-disabled'),
                      label: 'Revert Disabled',
                      icon: Icons.undo,
                      variant: .ghost,
                      foregroundColor: palette.warning,
                      palette: palette,
                      onPressed: null,
                    ),
                  ],
                ),
              ),
            ),
          );

          final expectedDefault = palette.foreground.withValues(alpha: 0.8);
          final defaultIcon = tester.widget<Icon>(
            find.descendant(
              of: _k('test-btn-fg-default'),
              matching: find.byType(Icon),
            ),
          );
          final defaultText = tester.widget<Text>(
            find.descendant(
              of: _k('test-btn-fg-default'),
              matching: find.byType(Text),
            ),
          );
          expect(defaultIcon.color, equals(expectedDefault));
          expect(defaultText.style?.color, equals(expectedDefault));

          final enabledIcon = tester.widget<Icon>(
            find.descendant(
              of: _k('test-btn-fg-enabled'),
              matching: find.byType(Icon),
            ),
          );
          final enabledText = tester.widget<Text>(
            find.descendant(
              of: _k('test-btn-fg-enabled'),
              matching: find.byType(Text),
            ),
          );
          expect(enabledIcon.color, equals(palette.warning));
          expect(enabledText.style?.color, equals(palette.warning));

          final expectedDisabled = palette.warning.withValues(
            alpha: palette.warning.a * 0.42,
          );
          final disabledIcon = tester.widget<Icon>(
            find.descendant(
              of: _k('test-btn-fg-disabled'),
              matching: find.byType(Icon),
            ),
          );
          final disabledText = tester.widget<Text>(
            find.descendant(
              of: _k('test-btn-fg-disabled'),
              matching: find.byType(Text),
            ),
          );
          expect(disabledIcon.color, equals(expectedDisabled));
          expect(disabledText.style?.color, equals(expectedDisabled));
        } finally {
          await _disposeWs(tester, ws);
        }
      },
    );

    testWidgets(
      'BlenderFilterChip, BlenderRemovableChip, and BlenderSegmentedOption.icon render, dim, and handle narrow widths',
      (tester) async {
        final ws = _buildWorkspace();
        try {
          final palette = FtermOverlayPalette.fromTerminalTheme(
            ws.activeTerminalTheme,
          );
          var selected = false;
          var deleted = false;
          var segment = 0;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (_, setState) => Column(
                    mainAxisSize: .min,
                    children: [
                      BlenderFilterChip(
                        key: const ValueKey('test-filter-chip'),
                        label: const Text('CRT'),
                        selected: selected,
                        palette: palette,
                        onToggle: () => setState(() => selected = !selected),
                      ),
                      BlenderFilterChip(
                        key: const ValueKey('test-filter-chip-disabled'),
                        label: const Text('Disabled'),
                        selected: true,
                        palette: palette,
                        onToggle: null,
                      ),
                      BlenderRemovableChip(
                        key: const ValueKey('test-removable-chip'),
                        label: 'Ctrl+Shift+I',
                        palette: palette,
                        onDeleted: () => setState(() => deleted = true),
                      ),
                      IntrinsicWidth(
                        child: BlenderSegmentedControl<int>(
                          palette: palette,
                          value: segment,
                          expand: false,
                          onChanged: (v) => setState(() => segment = v),
                          options: const [
                            BlenderSegmentedOption(value: 0, label: 'A'),
                            BlenderSegmentedOption(value: 1, label: 'B'),
                          ],
                        ),
                      ),
                      MediaQuery(
                        data: const MediaQueryData(
                          textScaler: TextScaler.linear(1.5),
                        ),
                        child: SizedBox(
                          width: 210,
                          child: Wrap(
                            children: [
                              BlenderSegmentedControl<int>(
                                palette: palette,
                                value: segment,
                                expand: false,
                                onChanged: (v) => setState(() => segment = v),
                                options: const [
                                  BlenderSegmentedOption(
                                    value: 0,
                                    label: 'Black Out (B)',
                                    icon: Icons.visibility_off_outlined,
                                    key: ValueKey('test-seg-0'),
                                  ),
                                  BlenderSegmentedOption(
                                    value: 1,
                                    label: 'Highlight (H)',
                                    icon: Icons.highlight_alt,
                                    key: ValueKey('test-seg-1'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );

          expect(tester.takeException(), isNull);
          expectNoMaterialControls(
            find.byType(Scaffold),
            context: 'Blender primitives',
          );
          expect(
            find.descendant(
              of: _k('test-filter-chip'),
              matching: find.byIcon(Icons.check),
            ),
            findsNothing,
          );
          await tester.tap(_k('test-filter-chip'));
          await tester.pump();
          expect(selected, isTrue);
          expect(
            find.descendant(
              of: _k('test-filter-chip'),
              matching: find.byIcon(Icons.check),
            ),
            findsOneWidget,
          );

          // Disabled BlenderFilterChip dims bg, border, and foreground and blocks taps.
          final disabledChip = _k('test-filter-chip-disabled');
          final disabledInkWell = tester.widget<InkWell>(
            find.descendant(of: disabledChip, matching: find.byType(InkWell)),
          );
          expect(disabledInkWell.onTap, isNull);
          final disabledMaterial = tester.widget<Material>(
            find.descendant(of: disabledChip, matching: find.byType(Material)),
          );
          expect(
            disabledMaterial.color,
            equals(palette.accent.withValues(alpha: palette.accent.a * 0.45)),
          );
          final disabledShape =
              disabledMaterial.shape! as RoundedRectangleBorder;
          expect(
            disabledShape.side.color,
            equals(palette.accent.withValues(alpha: palette.accent.a * 0.45)),
          );
          final onAccent = settingsContrastingOnColor(palette.accent);
          final disabledCheck = tester.widget<Icon>(
            find.descendant(
              of: disabledChip,
              matching: find.byIcon(Icons.check),
            ),
          );
          expect(
            disabledCheck.color,
            equals(onAccent.withValues(alpha: onAccent.a * 0.42)),
          );

          // BlenderRemovableChip exposes a >=24x24 delete target with tooltip and handles taps.
          final removeIcon = find.descendant(
            of: _k('test-removable-chip'),
            matching: find.byIcon(Icons.close),
          );
          final removeInkWell = find.ancestor(
            of: removeIcon,
            matching: find.byType(InkWell),
          );
          expect(tester.getSize(removeInkWell).width, greaterThanOrEqualTo(24));
          expect(
            tester.getSize(removeInkWell).height,
            greaterThanOrEqualTo(24),
          );
          expect(
            find.descendant(
              of: _k('test-removable-chip'),
              matching: find.byWidgetPredicate(
                (w) => w is Tooltip && w.message == 'Remove Ctrl+Shift+I',
              ),
            ),
            findsOneWidget,
          );
          await tester.tap(removeIcon);
          await tester.pump();
          expect(deleted, isTrue);

          expect(
            find.descendant(
              of: _k('test-seg-0'),
              matching: find.byIcon(Icons.visibility_off_outlined),
            ),
            findsOneWidget,
          );
          await tester.tap(_k('test-seg-1'));
          await tester.pump();
          expect(segment, equals(1));
        } finally {
          await _disposeWs(tester, ws);
        }
      },
    );

    testWidgets(
      'empty workspace and all non-settings overlays use Blender controls with no Material buttons or chips',
      (tester) async {
        final ws = _buildWorkspace();
        try {
          await _pumpSettings(tester, ws, platform: .windows);
          final scaffold = find.byType(FtermShellScaffold);

          // Empty workspace state (all terminals closed).
          expect(ws.tabs, isEmpty);
          expect(
            find.descendant(of: scaffold, matching: find.byType(BlenderButton)),
            findsWidgets,
          );
          expectNoMaterialControls(scaffold, context: 'empty workspace');

          for (final overlay in FtermOverlay.values) {
            if (overlay == .none || overlay == .settings) continue;
            ws.setOverlay(overlay);
            await tester.pump();
            final overlayFinder = find.byKey(
              ValueKey('fterm-overlay-${overlay.name}'),
            );
            expect(
              overlayFinder,
              findsOneWidget,
              reason: 'overlay ${overlay.name} should mount',
            );
            expectNoMaterialControls(
              overlayFinder,
              context: 'overlay ${overlay.name}',
            );
          }
        } finally {
          await _disposeWs(tester, ws);
        }
      },
    );

    testWidgets(
      'BlenderCheckbox renders unchecked/checked/disabled states, 24x24 hit target, label taps, and semantics',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        final ws = _buildWorkspace();
        try {
          final palette = FtermOverlayPalette.fromTerminalTheme(
            ws.activeTerminalTheme,
          );
          expect(
            () => BlenderCheckbox(
              value: false,
              onChanged: (_) {},
              palette: palette,
              size: 0,
            ),
            throwsAssertionError,
          );

          var standalone = false;
          var withLabel = true;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (_, setState) => Column(
                    mainAxisSize: .min,
                    crossAxisAlignment: .start,
                    children: [
                      BlenderCheckbox(
                        key: const ValueKey('test-cb-standalone'),
                        value: standalone,
                        onChanged: (v) => setState(() => standalone = v),
                        palette: palette,
                        semanticLabel: 'Standalone toggle',
                      ),
                      BlenderCheckbox(
                        key: const ValueKey('test-cb-labeled'),
                        value: withLabel,
                        onChanged: (v) => setState(() => withLabel = v),
                        palette: palette,
                        expandLabel: true,
                        label: const Text('Show Warning'),
                      ),
                      BlenderCheckbox(
                        key: const ValueKey('test-cb-disabled'),
                        value: true,
                        onChanged: null,
                        palette: palette,
                        label: const Text('Disabled Checked'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );

          expectNoMaterialControls(
            find.byType(Scaffold),
            context: 'BlenderCheckbox',
          );

          // Standalone unchecked: 24x24 tap target, surfaceAlt fill, no checkmark.
          final standaloneFinder = _k('test-cb-standalone');
          final standaloneSize = tester.getSize(standaloneFinder);
          expect(standaloneSize.width, greaterThanOrEqualTo(24));
          expect(standaloneSize.height, greaterThanOrEqualTo(24));
          expect(
            find.descendant(
              of: standaloneFinder,
              matching: find.byIcon(Icons.check),
            ),
            findsNothing,
          );
          final uncheckedBox = tester.widget<Container>(
            find.descendant(
              of: standaloneFinder,
              matching: find.byType(Container),
            ),
          );
          final uncheckedDeco = uncheckedBox.decoration! as BoxDecoration;
          expect(uncheckedDeco.color, equals(palette.surfaceAlt));

          // Tap standalone -> becomes checked with solid accent fill and check icon.
          await tester.tap(standaloneFinder);
          await tester.pump();
          expect(standalone, isTrue);
          expect(
            find.descendant(
              of: standaloneFinder,
              matching: find.byIcon(Icons.check),
            ),
            findsOneWidget,
          );
          final checkedBox = tester.widget<Container>(
            find.descendant(
              of: standaloneFinder,
              matching: find.byType(Container),
            ),
          );
          final checkedDeco = checkedBox.decoration! as BoxDecoration;
          expect(checkedDeco.color, equals(palette.accent));

          // Tapping the inline label toggles the checkbox.
          await tester.tap(find.text('Show Warning'));
          await tester.pump();
          expect(withLabel, isFalse);

          // Disabled checked dims fill, border, and checkmark and disables InkWell.
          final disabledFinder = _k('test-cb-disabled');
          final disabledInkWell = tester.widget<InkWell>(
            find.descendant(of: disabledFinder, matching: find.byType(InkWell)),
          );
          expect(disabledInkWell.onTap, isNull);
          final disabledBox = tester.widget<Container>(
            find.descendant(
              of: disabledFinder,
              matching: find.byType(Container),
            ),
          );
          final disabledDeco = disabledBox.decoration! as BoxDecoration;
          expect(
            disabledDeco.color,
            equals(palette.accent.withValues(alpha: palette.accent.a * 0.45)),
          );
          final onAccent = settingsContrastingOnColor(palette.accent);
          final disabledIcon = tester.widget<Icon>(
            find.descendant(
              of: disabledFinder,
              matching: find.byIcon(Icons.check),
            ),
          );
          expect(
            disabledIcon.color,
            equals(onAccent.withValues(alpha: onAccent.a * 0.42)),
          );
        } finally {
          semanticsHandle.dispose();
          await _disposeWs(tester, ws);
        }
      },
    );
  });
}
