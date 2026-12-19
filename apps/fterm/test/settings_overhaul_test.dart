import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart' show XFile;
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
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/themes/theme_user_store_kv.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/ui/settings/fterm_settings_overlay.dart';
import 'package:fterm/src/ui/settings/settings_catalog.dart';
import 'package:fterm/src/ui/settings/settings_sections.dart';
import 'package:fterm/src/ui/settings/settings_theme_picker.dart';
import 'package:fterm/src/update/update_service.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_flutter/termui_flutter.dart'
    show DisabledShaderBackend, TerminalShaderController;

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
        expect(_k('settings-theme-row-solarized_light'), findsOneWidget);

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
  });

  group('Wave 3: SettingsThemePicker, ANSI specimen, pairing & custom import', () {
    String buildTestBundleJson() {
      final storm = tui.TerminalColorTheme(
        id: 'iterm2:tokyonight_storm',
        name: 'TokyoNight Storm',
        brightness: tui.TerminalBrightness.dark,
        foreground: const tui.Color(0xC0, 0xCA, 0xF5),
        background: const tui.Color(0x24, 0x28, 0x3B),
        cursorColor: const tui.Color(0xC0, 0xCA, 0xF5),
        cursorTextColor: const tui.Color(0x1D, 0x20, 0x2F),
        selectionBackground: const tui.Color(0x36, 0x4A, 0x82),
        selectionForeground: const tui.Color(0xC0, 0xCA, 0xF5),
        ansi: tui.TerminalColorTheme.termuiDark.ansi,
      );
      final day = tui.TerminalColorTheme(
        id: 'iterm2:tokyonight_day',
        name: 'TokyoNight Day',
        brightness: tui.TerminalBrightness.light,
        foreground: const tui.Color(0x37, 0x60, 0xBF),
        background: const tui.Color(0xE1, 0xE2, 0xE7),
        cursorColor: const tui.Color(0x37, 0x60, 0xBF),
        cursorTextColor: const tui.Color(0xE1, 0xE2, 0xE7),
        selectionBackground: const tui.Color(0xB7, 0xC1, 0xE3),
        ansi: tui.TerminalColorTheme.termuiLight.ansi,
      );
      final darkOnly = tui.TerminalColorTheme(
        id: 'iterm2:vesper',
        name: 'Vesper',
        brightness: tui.TerminalBrightness.dark,
        foreground: const tui.Color(0xFF, 0xFF, 0xFF),
        background: const tui.Color(0x10, 0x10, 0x10),
        cursorColor: const tui.Color(0xFF, 0xC7, 0x99),
        cursorTextColor: const tui.Color(0x10, 0x10, 0x10),
        selectionBackground: const tui.Color(0x33, 0x33, 0x33),
        ansi: tui.TerminalColorTheme.termuiDark.ansi,
      );
      return jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'upstreamCommit': 'test-sha',
        'themes': <Object?>[
          ThemeCatalogEntry.fromTheme(
            theme: storm,
            source: FtermThemeSource.bundled,
            pairedThemeId: day.id,
          ).toBundleJson(),
          ThemeCatalogEntry.fromTheme(
            theme: day,
            source: FtermThemeSource.bundled,
            pairedThemeId: storm.id,
          ).toBundleJson(),
          ThemeCatalogEntry.fromTheme(
            theme: darkOnly,
            source: FtermThemeSource.bundled,
          ).toBundleJson(),
        ],
      });
    }

    String buildGhosttySample() {
      final buf = StringBuffer();
      for (var i = 0; i < 16; i++) {
        final hex = (0x20 + i * 12).toRadixString(16).padLeft(2, '0');
        buf.writeln('palette = $i=#${hex}66aa');
      }
      buf.writeln('background = #1a1b26');
      buf.writeln('foreground = #c0caf5');
      return buf.toString();
    }

    testWidgets(
      'renders ANSI specimen, system dark/light slots, pairing chip, unlinked dark-only fallback, and OKLab groups in 820x620 and 520x480 viewports',
      (tester) async {
        final ws = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: KeyValueThemeUserStore(
            read: (_) => null,
            write: (_, _) {},
          ),
          themeCatalogLoader: () async => buildTestBundleJson(),
        );
        ws.openSettingsOverlay(initialSection: .themes);

        await _pumpSettings(tester, ws, surfaceSize: const Size(820, 620));
        await ws.themeCatalog.ensureLoaded();
        await tester.pumpAndSettle();

        // Specimen preview renders with fixed header bar, theme title + polarity,
        // paired status for default TermUI Dark/Light pair, and reverse-video cursor.
        expect(_k('settings-theme-specimen-preview'), findsOneWidget);
        expect(_k('settings-theme-specimen-header'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('settings-theme-specimen-header'),
            matching: find.text('TermUI Dark'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _k('settings-theme-specimen-header'),
            matching: find.text('Dark'),
          ),
          findsOneWidget,
        );
        expect(_k('settings-theme-pair-status'), findsOneWidget);
        expect(find.text('Paired: TermUI Light'), findsOneWidget);
        expect(_k('settings-theme-pair-chip'), findsNothing);
        final initialSpecimenHeight = tester
            .getSize(_k('settings-theme-specimen-preview'))
            .height;
        final initialSearchTop = tester
            .getTopLeft(_k('settings-theme-search-field'))
            .dy;
        final cursorBox = tester.widget<Container>(
          _k('settings-theme-specimen-cursor'),
        );
        expect(
          cursorBox.color,
          equals(Color(tui.TerminalColorTheme.termuiDark.foreground.argb)),
        );

        // System mode shows Dark Theme & Light Theme slots + Active badge on dark.
        expect(_k('settings-theme-slot-dark'), findsOneWidget);
        expect(_k('settings-theme-slot-light'), findsOneWidget);
        expect(_k('settings-theme-slot-active-dark'), findsOneWidget);

        // OKLab visual group headers render by default.
        expect(_k('settings-theme-group-neutral'), findsOneWidget);

        // Search and select TokyoNight Storm into the dark slot; pairing chip
        // appears inside the fixed specimen header with zero layout shift.
        await tester.enterText(_k('settings-theme-search-field'), 'tokyonight');
        await tester.pump();
        await tester.tap(_k('settings-theme-row-iterm2:tokyonight_storm'));
        await tester.pumpAndSettle();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('iterm2:tokyonight_storm'),
        );
        expect(
          ws.workspaceSettings.themeSettings.lightThemeId,
          equals('termui_light'),
        );
        expect(_k('settings-theme-pair-chip'), findsOneWidget);
        expect(find.text('Pair Light: TokyoNight Day'), findsOneWidget);
        expect(_k('settings-theme-pair-status'), findsNothing);
        final semantics = tester.ensureSemantics();
        try {
          expect(
            tester.getSemantics(_k('settings-theme-pair-chip')),
            matchesSemantics(
              label: 'Pair Light: TokyoNight Day',
              tooltip: 'Set Light Theme to TokyoNight Day',
              isButton: true,
              isEnabled: true,
              hasEnabledState: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
            ),
          );
        } finally {
          semantics.dispose();
        }
        expect(
          tester.getSize(_k('settings-theme-specimen-preview')).height,
          equals(initialSpecimenHeight),
        );
        expect(
          tester.getTopLeft(_k('settings-theme-search-field')).dy,
          equals(initialSearchTop),
        );

        // One-click pairing chip assigns TokyoNight Day to light slot and
        // transitions in-place to a paired badge with zero layout shift.
        await tester.tap(_k('settings-theme-pair-chip'));
        await tester.pumpAndSettle();
        expect(
          ws.workspaceSettings.themeSettings.lightThemeId,
          equals('iterm2:tokyonight_day'),
        );
        expect(_k('settings-theme-pair-chip'), findsNothing);
        expect(_k('settings-theme-pair-status'), findsOneWidget);
        expect(find.text('Paired: TokyoNight Day'), findsOneWidget);
        expect(
          tester.getSize(_k('settings-theme-specimen-preview')).height,
          equals(initialSpecimenHeight),
        );
        expect(
          tester.getTopLeft(_k('settings-theme-search-field')).dy,
          equals(initialSearchTop),
        );

        // Selecting an unlinked dark-only theme clears pairing controls while
        // keeping the specimen header height and picker position unchanged.
        await tester.enterText(_k('settings-theme-search-field'), 'vesper');
        await tester.pump();
        await tester.tap(_k('settings-theme-row-iterm2:vesper'));
        await tester.pumpAndSettle();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('iterm2:vesper'),
        );
        expect(
          ws.workspaceSettings.themeSettings.lightThemeId,
          equals('iterm2:tokyonight_day'),
        );
        expect(_k('settings-theme-pair-chip'), findsNothing);
        expect(_k('settings-theme-pair-status'), findsNothing);
        expect(
          tester.getSize(_k('settings-theme-specimen-preview')).height,
          equals(initialSpecimenHeight),
        );
        expect(
          tester.getTopLeft(_k('settings-theme-search-field')).dy,
          equals(initialSearchTop),
        );

        // Sort mode pills persist to preferences.
        await tester.tap(_k('settings-theme-sort-similar'));
        await tester.pump();
        expect(ws.preferences.themeSortMode, equals(ThemeSortMode.similar));
        await tester.tap(_k('settings-theme-sort-alphabetical'));
        await tester.pump();
        expect(
          ws.preferences.themeSortMode,
          equals(ThemeSortMode.alphabetical),
        );

        // Compact 520x480 viewport renders cleanly without overflow even with
        // the counterpart shortcut chip visible.
        await tester.enterText(_k('settings-theme-search-field'), 'tokyonight');
        await tester.pump();
        await tester.tap(_k('settings-theme-slot-light'));
        await tester.pump();
        await tester.tap(_k('settings-theme-row-iterm2:tokyonight_day'));
        await tester.pumpAndSettle();
        // Editing Light slot previews TokyoNight Day live even while OS is Dark,
        // including its non-inverse cursorColor and visible cursorTextColor glyph.
        final previewCard = tester.widget<Container>(
          _k('settings-theme-specimen-preview'),
        );
        expect(
          (previewCard.decoration! as BoxDecoration).color,
          equals(const Color(0xFFE1E2E7)),
        );
        final lightCursorBox = tester.widget<Container>(
          _k('settings-theme-specimen-cursor'),
        );
        expect(lightCursorBox.color, equals(const Color(0xFF3760BF)));
        expect(
          (lightCursorBox.child! as Text).style?.color,
          equals(const Color(0xFFE1E2E7)),
        );
        // Header shows Light polarity and counterpart chip offers Pair Dark.
        expect(
          find.descendant(
            of: _k('settings-theme-specimen-header'),
            matching: find.text('TokyoNight Day'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _k('settings-theme-specimen-header'),
            matching: find.text('Light'),
          ),
          findsOneWidget,
        );
        expect(_k('settings-theme-pair-chip'), findsOneWidget);
        expect(find.text('Pair Dark: TokyoNight Storm'), findsOneWidget);
        expect(
          find.byTooltip('Set Dark Theme to TokyoNight Storm'),
          findsOneWidget,
        );

        await tester.binding.setSurfaceSize(const Size(520, 480));
        await tester.pumpAndSettle();
        expect(_k('settings-theme-specimen-preview'), findsOneWidget);
        expect(_k('settings-theme-pair-chip'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2.0x text scaling expands the specimen header above 30px so chip and
        // title text never clip, while staying overflow-free.
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        final scaledHeaderSize = tester.getSize(
          _k('settings-theme-specimen-header'),
        );
        final scaledChipSize = tester.getSize(_k('settings-theme-pair-chip'));
        expect(scaledHeaderSize.height, greaterThan(30));
        expect(scaledChipSize.height, lessThan(scaledHeaderSize.height));
        expect(tester.takeException(), isNull);
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        await tester.pumpAndSettle();

        // Tapping Pair Dark applies TokyoNight Storm to dark slot and flips to
        // a paired badge in-place.
        await tester.tap(_k('settings-theme-pair-chip'));
        await tester.pumpAndSettle();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('iterm2:tokyonight_storm'),
        );
        expect(_k('settings-theme-pair-chip'), findsNothing);
        expect(_k('settings-theme-pair-status'), findsOneWidget);
        expect(find.text('Paired: TokyoNight Storm'), findsOneWidget);
        expect(
          find.byTooltip('Dark Theme is set to TokyoNight Storm'),
          findsOneWidget,
        );

        // Switching to explicit Light or Dark mode hides pairing controls since
        // only System mode uses both dark/light slots.
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: ThemeAppearanceMode.light,
          ),
        );
        await tester.pumpAndSettle();
        expect(_k('settings-theme-specimen-header'), findsOneWidget);
        expect(_k('settings-theme-pair-chip'), findsNothing);
        expect(_k('settings-theme-pair-status'), findsNothing);

        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: ThemeAppearanceMode.dark,
          ),
        );
        await tester.pumpAndSettle();
        expect(_k('settings-theme-specimen-header'), findsOneWidget);
        expect(_k('settings-theme-pair-chip'), findsNothing);
        expect(_k('settings-theme-pair-status'), findsNothing);

        // Return to System mode (editing Light slot) to verify cross-polarity guard.
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: ThemeAppearanceMode.system,
          ),
        );
        await tester.pumpAndSettle();

        // Cross-polarity selection (putting a dark theme into Light slot) must
        // NOT offer to overwrite the Dark slot with a light counterpart.
        await tester.ensureVisible(
          _k('settings-theme-row-iterm2:tokyonight_storm'),
        );
        await tester.pump();
        await tester.tap(_k('settings-theme-row-iterm2:tokyonight_storm'));
        await tester.pumpAndSettle();
        expect(_k('settings-theme-pair-chip'), findsNothing);
        expect(_k('settings-theme-pair-status'), findsNothing);

        await _disposeWs(tester, ws);
      },
    );

    Future<void> pumpThemesSection(
      WidgetTester tester,
      FtermWorkspaceController ws, {
      bool isWeb = false,
      ThemeImportFilePicker? pickThemeImportFile,
      bool ensureLoaded = true,
    }) async {
      await tester.binding.setSurfaceSize(const Size(820, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SettingsThemesSection(
                workspace: ws,
                palette: FtermOverlayPalette.fromTerminalTheme(
                  ws.activeTerminalTheme,
                ),
                isWeb: isWeb,
                pickThemeImportFile: pickThemeImportFile,
              ),
            ),
          ),
        ),
      );
      if (ensureLoaded) {
        await ws.themeCatalog.ensureLoaded();
      }
      await tester.pumpAndSettle();
    }

    testWidgets(
      'imports custom Ghostty theme via Import Theme... and deletes it cleanly',
      (tester) async {
        final kvBacking = <String, String>{};
        final userStore = KeyValueThemeUserStore(
          read: (k) => kvBacking[k],
          write: (k, v) => kvBacking[k] = v,
        );
        final ws = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: userStore,
          themeCatalogLoader: () async => buildTestBundleJson(),
        );

        await pumpThemesSection(
          tester,
          ws,
          pickThemeImportFile: () async => (
            filename: 'My Custom.ghostty',
            bytes: Uint8List.fromList(utf8.encode(buildGhosttySample())),
          ),
        );

        // Tap Import Theme... -> imports and selects user:my_custom.
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pumpAndSettle();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:my_custom'),
        );
        expect(_k('settings-theme-import-status'), findsOneWidget);

        // Filter to User source and delete user:my_custom.
        await tester.ensureVisible(_k('settings-theme-source-user'));
        await tester.tap(_k('settings-theme-source-user'));
        await tester.pumpAndSettle();
        expect(_k('settings-theme-row-user:my_custom'), findsOneWidget);
        await tester.tap(_k('settings-theme-delete-user:my_custom'));
        await tester.pumpAndSettle();

        expect(ws.themeCatalog.byId('user:my_custom'), isNull);
        expect(_k('settings-theme-row-user:my_custom'), findsNothing);

        // Delete error from store is caught and surfaced inline without throwing.
        final failingStore = _ConfigurableThemeUserStore(
          entries: <ThemeCatalogEntry>[
            ThemeCatalogEntry.fromTheme(
              theme: tui.TerminalColorTheme.termuiDark.copyWith(
                id: 'user:locked_theme',
                name: 'Locked Theme',
              ),
              source: FtermThemeSource.user,
              canDelete: true,
            ),
          ],
          onDelete: (_) async => throw StateError('permission denied'),
        );
        final errWs = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: failingStore,
          themeCatalogLoader: () async => buildTestBundleJson(),
        );
        await pumpThemesSection(tester, errWs);
        await tester.ensureVisible(_k('settings-theme-source-user'));
        await tester.tap(_k('settings-theme-source-user'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-theme-delete-user:locked_theme'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(_k('settings-theme-import-status')).data,
          contains('Delete failed'),
        );
        expect(tester.takeException(), isNull);

        await _disposeWs(tester, errWs);
        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'shows missing-theme notice, polarity/search-clear/empty filters, import error status, and Open Themes Folder',
      (tester) async {
        final openedDirs = <String>[];
        final ws = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: const _ConfigurableThemeUserStore(
            themesDirectoryPath: '/tmp/fterm/themes',
          ),
          themeCatalogLoader: () async => buildTestBundleJson(),
          openDirectoryHandler: (path) async => openedDirs.add(path),
        );
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'user:deleted_custom',
          ),
        );

        await pumpThemesSection(
          tester,
          ws,
          pickThemeImportFile: () async => (
            filename: 'broken.ghostty',
            bytes: Uint8List.fromList(utf8.encode('not valid theme')),
          ),
        );

        // Missing-theme notice renders once catalog loads cleanly.
        expect(_k('settings-theme-missing-notice'), findsOneWidget);

        // Polarity pills filter dark/light/all and search clear resets query.
        await tester.tap(_k('settings-theme-polarity-light'));
        await tester.pump();
        expect(_k('settings-theme-row-iterm2:tokyonight_day'), findsOneWidget);
        expect(_k('settings-theme-row-iterm2:tokyonight_storm'), findsNothing);

        await tester.tap(_k('settings-theme-polarity-dark'));
        await tester.pump();
        expect(
          _k('settings-theme-row-iterm2:tokyonight_storm'),
          findsOneWidget,
        );
        expect(_k('settings-theme-row-iterm2:tokyonight_day'), findsNothing);

        await tester.tap(_k('settings-theme-polarity-all'));
        await tester.tap(_k('settings-theme-source-all'));
        await tester.pump();

        await tester.enterText(_k('settings-theme-search-field'), 'zzzz_none');
        await tester.pump();
        expect(_k('settings-theme-empty-state'), findsOneWidget);
        await tester.tap(_k('settings-theme-search-clear'));
        await tester.pump();
        expect(_k('settings-theme-empty-state'), findsNothing);

        // Invalid import surfaces inline error without crashing.
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(_k('settings-theme-import-status')).data,
          contains('Import failed'),
        );

        // Open Themes Folder button invokes openDirectoryHandler with store path.
        await tester.ensureVisible(_k('settings-theme-open-folder-button'));
        await tester.tap(_k('settings-theme-open-folder-button'));
        await tester.pumpAndSettle();
        expect(openedDirs, equals(<String>['/tmp/fterm/themes']));

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'openThemesFolder catches handler errors, falls back to clipboard, and handles bundle folder action',
      (tester) async {
        final bundleEntry = ThemeCatalogEntry.fromTheme(
          theme: tui.TerminalColorTheme.termuiDark.copyWith(
            id: 'user:bundled_pack_item',
            name: 'Bundled Pack Item',
          ),
          source: FtermThemeSource.user,
          canDelete: false,
        );
        final openedDirs = <String>[];
        final ws = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: _ConfigurableThemeUserStore(
            themesDirectoryPath: '/tmp/fterm/themes',
            entries: <ThemeCatalogEntry>[bundleEntry],
          ),
          themeCatalogLoader: () async => buildTestBundleJson(),
          openDirectoryHandler: (path) async => openedDirs.add(path),
        );
        await pumpThemesSection(tester, ws);

        await tester.ensureVisible(_k('settings-theme-source-user'));
        await tester.tap(_k('settings-theme-source-user'));
        await tester.pumpAndSettle();
        await tester.tap(
          _k('settings-theme-bundle-folder-user:bundled_pack_item'),
        );
        await tester.pumpAndSettle();
        expect(openedDirs, equals(<String>['/tmp/fterm/themes']));

        // Throwing handler returns false, sets statusBanner, and never leaks.
        final failingWs = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: const _ConfigurableThemeUserStore(
            themesDirectoryPath: '/tmp/fterm/themes',
          ),
          themeCatalogLoader: () async => buildTestBundleJson(),
          openDirectoryHandler: (_) async => throw StateError('opener crashed'),
        );
        await pumpThemesSection(tester, failingWs);
        await tester.ensureVisible(_k('settings-theme-open-folder-button'));
        await tester.tap(_k('settings-theme-open-folder-button'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          failingWs.statusBanner,
          contains('Failed to open themes folder'),
        );
        expect(await failingWs.openThemesFolder(), isFalse);

        // Without custom handler under FLUTTER_TEST, falls back to clipboard copy.
        final fallbackWs = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: const _ConfigurableThemeUserStore(
            themesDirectoryPath: '/tmp/fterm/themes',
          ),
          themeCatalogLoader: () async => buildTestBundleJson(),
        );
        expect(await fallbackWs.openThemesFolder(), isTrue);
        expect(
          fallbackWs.statusBanner,
          equals('Themes folder copied: /tmp/fterm/themes'),
        );

        // Null themesDirectoryPath reports unavailable and returns false.
        final noopWs = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: const NoopThemeUserStore(),
          themeCatalogLoader: () async => buildTestBundleJson(),
        );
        expect(await noopWs.openThemesFolder(), isFalse);
        expect(noopWs.statusBanner, contains('unavailable'));

        await _disposeWs(tester, noopWs);
        await _disposeWs(tester, fallbackWs);
        await _disposeWs(tester, failingWs);
        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'inactive system slot specimen uses unloaded cached snapshot and falls back to slot polarity when missing',
      (tester) async {
        final dayTheme = tui.TerminalColorTheme(
          id: 'iterm2:tokyonight_day',
          name: 'TokyoNight Day',
          brightness: tui.TerminalBrightness.light,
          foreground: const tui.Color(0x37, 0x60, 0xBF),
          background: const tui.Color(0xE1, 0xE2, 0xE7),
          cursorColor: const tui.Color(0x37, 0x60, 0xBF),
          cursorTextColor: const tui.Color(0xE1, 0xE2, 0xE7),
          selectionBackground: const tui.Color(0xB7, 0xC1, 0xE3),
          ansi: tui.TerminalColorTheme.termuiLight.ansi,
        );
        final loaderCompleter = Completer<String>();
        const customCursor = tui.Color(0xFF, 0x55, 0x00);
        final storage = _MemStorage();
        saveStoredSettings(
          storage,
          const CastWorkspaceSettings(
            themeSettings: TerminalThemeSettings(
              appearanceMode: ThemeAppearanceMode.system,
              darkThemeId: 'termui_dark',
              lightThemeId: 'iterm2:tokyonight_day',
              customOverrides: tui.CustomPaletteOverrides(
                cursorColor: customCursor,
              ),
            ),
          ),
        );
        saveStoredPreferences(
          storage,
          FtermPreferences(cachedLightTheme: dayTheme),
        );
        final ws = _buildWorkspace(
          storage: storage,
          systemFontService: _FakeSystemFontService(),
          themeUserStore: const _ConfigurableThemeUserStore(),
          themeCatalogLoader: () => loaderCompleter.future,
        );
        expect(
          ws.preferences.cachedLightTheme?.id,
          equals('iterm2:tokyonight_day'),
        );

        await pumpThemesSection(tester, ws, ensureLoaded: false);
        await tester.tap(_k('settings-theme-slot-light'));
        await tester.pump();

        // While catalog is still loading, preview uses cachedLightTheme + overrides.
        final cachedPreview = tester.widget<Container>(
          _k('settings-theme-specimen-preview'),
        );
        expect(
          (cachedPreview.decoration! as BoxDecoration).color,
          equals(const Color(0xFFE1E2E7)),
        );
        final cachedCursor = tester.widget<Container>(
          _k('settings-theme-specimen-cursor'),
        );
        expect(cachedCursor.color, equals(Color(customCursor.argb)));

        // Finish loading catalog and point inactive light slot to a deleted user theme
        // with a stale cachedLightTheme to confirm fallback uses termuiLight, not dark.
        loaderCompleter.complete(buildTestBundleJson());
        await ws.themeCatalog.ensureLoaded();
        await tester.pumpAndSettle();

        final staleDeletedLight = dayTheme.copyWith(
          id: 'user:deleted_light',
          name: 'Deleted Light',
        );
        ws.updatePreferences(
          ws.preferences.copyWith(cachedLightTheme: staleDeletedLight),
        );
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: ThemeAppearanceMode.system,
            darkThemeId: 'termui_dark',
            lightThemeId: 'user:deleted_light',
            customOverrides: tui.CustomPaletteOverrides.empty,
          ),
        );
        await tester.pumpAndSettle();

        expect(_k('settings-theme-missing-notice'), findsOneWidget);
        final fallbackPreview = tester.widget<Container>(
          _k('settings-theme-specimen-preview'),
        );
        expect(
          (fallbackPreview.decoration! as BoxDecoration).color,
          equals(Color(tui.TerminalColorTheme.termuiLight.background.argb)),
        );

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'Similar sort re-ranks against the edited inactive system slot and standalone selectedThemeId',
      (tester) async {
        final ws = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: const _ConfigurableThemeUserStore(),
          themeCatalogLoader: () async => buildTestBundleJson(),
        );
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: ThemeAppearanceMode.system,
            darkThemeId: 'termui_dark',
            lightThemeId: 'iterm2:tokyonight_day',
          ),
        );
        await pumpThemesSection(tester, ws);

        await tester.tap(_k('settings-theme-sort-similar'));
        await tester.pumpAndSettle();

        // Editing Dark slot ranks termui_dark ahead of TokyoNight Day.
        expect(
          tester.getTopLeft(_k('settings-theme-row-termui_dark')).dy,
          lessThan(
            tester
                .getTopLeft(_k('settings-theme-row-iterm2:tokyonight_day'))
                .dy,
          ),
        );

        // Switching to inactive Light slot re-ranks TokyoNight Day ahead of termui_dark.
        await tester.tap(_k('settings-theme-slot-light'));
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(_k('settings-theme-row-iterm2:tokyonight_day')).dy,
          lessThan(tester.getTopLeft(_k('settings-theme-row-termui_dark')).dy),
        );

        // Picking solarized_light into the inactive slot re-sorts around solarized_light.
        await tester.tap(_k('settings-theme-row-solarized_light'));
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(_k('settings-theme-row-solarized_light')).dy,
          lessThan(
            tester
                .getTopLeft(_k('settings-theme-row-iterm2:tokyonight_day'))
                .dy,
          ),
        );

        // Standalone SettingsThemePicker without explicit referenceTheme also keys
        // Similar sort on selectedThemeId instead of activeTerminalTheme.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SettingsThemePicker(
                  workspace: ws,
                  palette: FtermOverlayPalette.fromTerminalTheme(
                    ws.activeTerminalTheme,
                  ),
                  isWeb: false,
                  selectedThemeId: 'iterm2:tokyonight_day',
                  onSelectEntry: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(_k('settings-theme-row-iterm2:tokyonight_day')).dy,
          lessThan(tester.getTopLeft(_k('settings-theme-row-termui_dark')).dy),
        );

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'readBoundedThemeImportFile rejects oversized files before readAsBytes and surfaces inline import error',
      (tester) async {
        final oversizedLoose = _SpyImportXFile(
          fileName: 'huge.ghostty',
          byteLength: maxLooseThemeBytes + 1,
        );
        await expectLater(
          () => readBoundedThemeImportFile(oversizedLoose),
          throwsA(isA<ThemeStoreQuotaException>()),
        );
        expect(oversizedLoose.readCalls, equals(0));

        final oversizedBundle = _SpyImportXFile(
          fileName: 'huge.json',
          byteLength: maxThemeBundleBytes + 1,
        );
        await expectLater(
          () => readBoundedThemeImportFile(oversizedBundle),
          throwsA(isA<ThemeStoreQuotaException>()),
        );
        expect(oversizedBundle.readCalls, equals(0));

        final validJsonBytes = Uint8List.fromList(
          utf8.encode(buildTestBundleJson()),
        );
        final allowedBundle = _SpyImportXFile(
          fileName: 'valid.json',
          byteLength: maxLooseThemeBytes + 64,
          bytes: validJsonBytes,
        );
        final readResult = await readBoundedThemeImportFile(allowedBundle);
        expect(allowedBundle.readCalls, equals(1));
        expect(readResult.filename, equals('valid.json'));
        expect(readResult.bytes, equals(validJsonBytes));

        // Wiring oversized file into picker surfaces inline error without reading bytes.
        final ws = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: const _ConfigurableThemeUserStore(),
          themeCatalogLoader: () async => buildTestBundleJson(),
        );
        await pumpThemesSection(
          tester,
          ws,
          pickThemeImportFile: () => readBoundedThemeImportFile(oversizedLoose),
        );
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pumpAndSettle();
        expect(oversizedLoose.readCalls, equals(0));
        expect(
          tester.widget<Text>(_k('settings-theme-import-status')).data,
          contains('Import failed'),
        );

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'empty theme import reports error and delete guards concurrent taps and false results',
      (tester) async {
        // NoopThemeUserStore returns [] -> must report error, never "Imported 0 themes".
        final noopWs = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: const NoopThemeUserStore(),
          themeCatalogLoader: () async => buildTestBundleJson(),
        );
        final noopPalette = FtermOverlayPalette.fromTerminalTheme(
          noopWs.activeTerminalTheme,
        );
        await pumpThemesSection(
          tester,
          noopWs,
          pickThemeImportFile: () async => (
            filename: 'Valid.ghostty',
            bytes: Uint8List.fromList(utf8.encode(buildGhosttySample())),
          ),
        );
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pumpAndSettle();
        final emptyStatus = tester.widget<Text>(
          _k('settings-theme-import-status'),
        );
        expect(
          emptyStatus.data,
          contains('Import failed: no themes were saved'),
        );
        expect(emptyStatus.data, isNot(contains('Imported 0')));
        expect(emptyStatus.style?.color, equals(noopPalette.danger));

        // Pending delete blocks second tap and reports error when store returns false.
        final pendingDelete = Completer<bool>();
        var deleteCalls = 0;
        final pendingStore = _ConfigurableThemeUserStore(
          entries: <ThemeCatalogEntry>[
            ThemeCatalogEntry.fromTheme(
              theme: tui.TerminalColorTheme.termuiDark.copyWith(
                id: 'user:pending_theme',
                name: 'Pending Theme',
              ),
              source: FtermThemeSource.user,
              canDelete: true,
            ),
          ],
          onDelete: (_) {
            deleteCalls++;
            return pendingDelete.future;
          },
        );
        final delWs = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: pendingStore,
          themeCatalogLoader: () async => buildTestBundleJson(),
        );
        final delPalette = FtermOverlayPalette.fromTerminalTheme(
          delWs.activeTerminalTheme,
        );
        await pumpThemesSection(tester, delWs);
        await tester.ensureVisible(_k('settings-theme-source-user'));
        await tester.tap(_k('settings-theme-source-user'));
        await tester.pumpAndSettle();

        final deleteFinder = _k('settings-theme-delete-user:pending_theme');
        await tester.tap(deleteFinder);
        await tester.pump();
        expect(tester.widget<InkWell>(deleteFinder).onTap, isNull);
        await tester.tap(deleteFinder, warnIfMissed: false);
        await tester.pump();
        expect(deleteCalls, equals(1));

        pendingDelete.complete(false);
        await tester.pumpAndSettle();
        final deleteStatus = tester.widget<Text>(
          _k('settings-theme-import-status'),
        );
        expect(deleteStatus.data, contains('Could not delete "Pending Theme"'));
        expect(deleteStatus.style?.color, equals(delPalette.danger));
        expect(tester.widget<InkWell>(deleteFinder).onTap, isNotNull);

        await _disposeWs(tester, delWs);
        await _disposeWs(tester, noopWs);
      },
    );

    testWidgets(
      'arrow keys, key repeat, page/home/end, search field arrows, and Similar-sort anchor scan themes with auto-scroll',
      (tester) async {
        final extraEntries = <ThemeCatalogEntry>[
          for (var i = 0; i < 18; i++)
            ThemeCatalogEntry.fromTheme(
              theme: tui.TerminalColorTheme.termuiDark.copyWith(
                id: 'user:scan_${i.toString().padLeft(2, '0')}',
                name: 'Scan ${i.toString().padLeft(2, '0')}',
                background: tui.Color(10 + i * 2, 16 + i, 24 + i * 2),
              ),
              source: .user,
              canDelete: true,
            ),
        ];
        final ws = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          themeUserStore: _ConfigurableThemeUserStore(entries: extraEntries),
          themeCatalogLoader: () async => buildTestBundleJson(),
        );
        await pumpThemesSection(tester, ws);

        // Switch to Alphabetical for predictable linear ordering across >260px.
        await tester.tap(_k('settings-theme-sort-alphabetical'));
        await tester.pumpAndSettle();

        // Click the first visible theme row to focus the theme list.
        await tester.tap(_k('settings-theme-row-user:scan_00'));
        await tester.pumpAndSettle();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_00'),
        );

        // ArrowDown + KeyRepeatEvent step cleanly through consecutive themes.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_01'),
        );
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_02'),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();

        // ArrowUp steps back one theme.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_01'),
        );

        // PageDown / End auto-scroll the theme list viewport down; PageUp / Home
        // jump and auto-scroll back to the top.
        final listView = tester.widget<ListView>(_k('settings-theme-list'));
        final scrollCtrl = listView.controller!;
        expect(scrollCtrl.offset, equals(0.0));

        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_09'),
        );
        expect(scrollCtrl.offset, greaterThan(0.0));

        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pump();
        final lastId = ws.workspaceSettings.themeSettings.darkThemeId;
        expect(scrollCtrl.offset, equals(scrollCtrl.position.maxScrollExtent));
        // Clamps cleanly at the bottom boundary.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(ws.workspaceSettings.themeSettings.darkThemeId, equals(lastId));

        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          isNot(equals(lastId)),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.pump();
        final firstId = ws.workspaceSettings.themeSettings.darkThemeId;
        expect(scrollCtrl.offset, equals(0.0));
        // Clamps cleanly at the top boundary.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(ws.workspaceSettings.themeSettings.darkThemeId, equals(firstId));

        // Modified arrow chord (Ctrl+Down) is ignored so overlay shortcuts work.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(ws.workspaceSettings.themeSettings.darkThemeId, equals(firstId));

        // Visual Groups mode: stepping skips group headers, End reaches the
        // exact bottom with the final row fully visible, and Home returns to 0.
        await tester.ensureVisible(_k('settings-theme-sort-visual_groups'));
        await tester.pump();
        await tester.tap(_k('settings-theme-sort-visual_groups'));
        await tester.pumpAndSettle();
        expect(
          ws.preferences.themeSortMode,
          equals(ThemeSortMode.visualGroups),
        );
        await tester.ensureVisible(_k('settings-theme-row-user:scan_00'));
        await tester.pump();
        await tester.tap(_k('settings-theme-row-user:scan_00'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pumpAndSettle();
        final visualLastId = ws.workspaceSettings.themeSettings.darkThemeId;
        expect(scrollCtrl.offset, equals(scrollCtrl.position.maxScrollExtent));
        final listRect = tester.getRect(_k('settings-theme-list'));
        final lastRowFinder = _k('settings-theme-row-$visualLastId');
        expect(lastRowFinder, findsOneWidget);
        expect(
          tester.getBottomLeft(lastRowFinder).dy,
          lessThanOrEqualTo(listRect.bottom + 0.5),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.pumpAndSettle();
        expect(scrollCtrl.offset, equals(0.0));

        // Similar sort: keyboard stepping pins the similarity order instead of
        // re-sorting the newly selected theme back to index 0; tapping the
        // active Similar pill re-ranks around the newly selected theme.
        await tester.ensureVisible(_k('settings-theme-sort-similar'));
        await tester.pump();
        await tester.tap(_k('settings-theme-sort-similar'));
        await tester.pumpAndSettle();
        expect(ws.preferences.themeSortMode, equals(ThemeSortMode.similar));
        await tester.ensureVisible(_k('settings-theme-row-user:scan_00'));
        await tester.pump();
        await tester.tap(_k('settings-theme-row-user:scan_00'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final secondSimilar = ws.workspaceSettings.themeSettings.darkThemeId;
        expect(secondSimilar, isNot(equals('user:scan_00')));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final thirdSimilar = ws.workspaceSettings.themeSettings.darkThemeId;
        expect(thirdSimilar, isNot(equals('user:scan_00')));
        expect(thirdSimilar, isNot(equals(secondSimilar)));

        // Re-clicking active Similar pill clears the pinned anchor and
        // immediately re-ranks so thirdSimilar becomes row 0.
        await tester.ensureVisible(_k('settings-theme-sort-similar'));
        await tester.pump();
        await tester.tap(_k('settings-theme-sort-similar'));
        await tester.pumpAndSettle();
        final listTopY = tester.getTopLeft(_k('settings-theme-list')).dy;
        expect(
          tester.getTopLeft(_k('settings-theme-row-$thirdSimilar')).dy,
          closeTo(listTopY, 2.0),
        );

        // Stepping in Similar sort then changing referenceTheme (via custom
        // override) or switching slots resets the Similar anchor via
        // didUpdateWidget.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final fourthSimilar = ws.workspaceSettings.themeSettings.darkThemeId;
        expect(fourthSimilar, isNot(equals(thirdSimilar)));
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            customOverrides: const tui.CustomPaletteOverrides(
              background: tui.Color(0xF8, 0xF8, 0xF8),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // Bright-white background override re-ranks light themes to the top
        // instead of keeping the stale dark anchor.
        expect(
          tester.getTopLeft(_k('settings-theme-row-termui_light')).dy,
          lessThan(listTopY + 90.0),
        );
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            customOverrides: tui.CustomPaletteOverrides.empty,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(_k('settings-theme-row-$fourthSimilar')).dy,
          closeTo(listTopY, 2.0),
        );

        // External slot switch resets pinned Similar anchor via didUpdateWidget.
        await tester.tap(_k('settings-theme-row-user:scan_00'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.ensureVisible(_k('settings-theme-slot-light'));
        await tester.pump();
        await tester.tap(_k('settings-theme-slot-light'));
        await tester.pumpAndSettle();
        final lightListTopY = tester.getTopLeft(_k('settings-theme-list')).dy;
        expect(
          tester.getTopLeft(_k('settings-theme-row-termui_light')).dy,
          closeTo(lightListTopY, 2.0),
        );
        await tester.ensureVisible(_k('settings-theme-slot-dark'));
        await tester.pump();
        await tester.tap(_k('settings-theme-slot-dark'));
        await tester.pumpAndSettle();

        // Switch back to Alphabetical for deterministic search match ordering.
        await tester.ensureVisible(_k('settings-theme-sort-alphabetical'));
        await tester.pump();
        await tester.tap(_k('settings-theme-sort-alphabetical'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-theme-row-user:scan_00'));
        await tester.pumpAndSettle();

        // Typing in the theme search box lets ArrowDown/ArrowUp scan matches
        // directly, including selecting last on ArrowUp and first on ArrowDown
        // when current selection is filtered out, while passing through Home,
        // End, Shift+Arrow, and active IME composition.
        await tester.tap(_k('settings-theme-search-field'));
        await tester.pump();
        await tester.enterText(_k('settings-theme-search-field'), 'Scan 1');
        await tester.pump();

        // Home, End, and Shift+ArrowDown stay in the text field without
        // mutating the active theme.
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_00'),
        );

        // Active IME composition ignores ArrowDown in search field.
        final searchField = tester.widget<TextField>(
          _k('settings-theme-search-field'),
        );
        final searchCtrl = searchField.controller!;
        searchCtrl.value = searchCtrl.value.copyWith(
          composing: const TextRange(start: 0, end: 4),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_00'),
        );
        searchCtrl.value = searchCtrl.value.copyWith(
          composing: TextRange.empty,
        );
        await tester.pump();

        // ArrowUp with filtered-out selection jumps to the last visible match.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_17'),
        );

        // Reset selection outside the filter, then ArrowDown picks first match.
        ws.selectThemeForSlot(
          slot: tui.TerminalBrightness.dark,
          themeId: 'user:scan_00',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_10'),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_11'),
        );

        // Empty filter result consumes ArrowDown safely without throwing.
        await tester.enterText(
          _k('settings-theme-search-field'),
          'no_such_theme_xyz',
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(tester.takeException(), isNull);

        await _disposeWs(tester, ws);
      },
    );

    test('SettingsCatalog.search matches built-in theme names and custom import keywords', () {
      for (final query in const <String>[
        'solarized',
        'high contrast',
        'import ghostty',
      ]) {
        final result = SettingsCatalog.search(
          query,
          isWeb: false,
          isDesktopHost: true,
          supportsUpdates: true,
          isWindows: false,
        );
        expect(
          result.panelMatches.expand((m) => m.matchedItemIds),
          contains('themes-preset'),
          reason: 'Expected "$query" to match themes-preset',
        );
      }
    });
  });
}

final class _SpyImportXFile extends XFile {
  final String fileName;
  final int byteLength;
  final Uint8List bytes;
  int readCalls = 0;

  _SpyImportXFile({
    required this.fileName,
    required this.byteLength,
    Uint8List? bytes,
  }) : bytes = bytes ?? Uint8List(0),
       super('');

  @override
  String get name => fileName;

  @override
  Future<int> length() async => byteLength;

  @override
  Future<Uint8List> readAsBytes() async {
    readCalls++;
    return bytes;
  }
}

final class _ConfigurableThemeUserStore implements ThemeUserStore {
  @override
  final String? themesDirectoryPath;

  final List<ThemeCatalogEntry> entries;
  final Future<bool> Function(String id)? onDelete;

  const _ConfigurableThemeUserStore({
    this.themesDirectoryPath,
    this.entries = const <ThemeCatalogEntry>[],
    this.onDelete,
  });

  @override
  Future<ThemeUserLoadResult> loadUserThemes() async =>
      ThemeUserLoadResult(entries: entries);

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async => const <ThemeCatalogEntry>[];

  @override
  Future<bool> deleteUserTheme(String id) async =>
      onDelete != null ? onDelete!(id) : false;

  @override
  Stream<ThemeDirectoryChange> watchChanges() =>
      const Stream<ThemeDirectoryChange>.empty();

  @override
  void dispose() {}
}
