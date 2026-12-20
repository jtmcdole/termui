import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/ui/palette/palette_command_registry.dart';
import 'package:fterm/src/ui/settings/blender_color_picker.dart';
import 'package:fterm/src/ui/settings/fterm_settings_overlay.dart';
import 'package:fterm/src/ui/settings/settings_catalog.dart';
import 'package:fterm/src/ui/settings/settings_primitives.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:fterm/src/workspace/tab_color_palette.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show CastClientRepository, WsClientTransport;
import 'package:termui_cast_protocol/termui_cast_protocol.dart'
    show IapTokenProvider, SessionId;
import 'package:termui_flutter/termui_flutter.dart'
    show DisabledShaderBackend, TerminalShaderController;
import 'package:termui_pty/termui_pty.dart';

final class _MemStorage implements SettingsStorage {
  final Map<String, String> data = <String, String>{};

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) => data[key] = value;
}

final class _FakeLocalPort implements TerminalPort {
  final tui.Buffer _buffer = tui.Buffer.blank(80, 24);
  final Completer<int> _exitCode = Completer<int>();
  final Set<void Function(String)> _titleListeners = <void Function(String)>{};
  String _title = 'shell';

  void emitTitle(String title) {
    _title = title;
    for (final fn in [..._titleListeners]) {
      fn(title);
    }
  }

  @override
  String get id => 'mem-port';

  @override
  int get renderRevision => 0;

  @override
  int get fullSyncRevision => 0;

  @override
  List<DirtyCellSpan> get dirtySpans => const <DirtyCellSpan>[];

  @override
  tui.Buffer get buffer => _buffer;

  @override
  int get cols => _buffer.width;

  @override
  int get rows => _buffer.height;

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
  String get windowTitle => _title;

  @override
  String? get workingDirectory => '/tmp';

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void addListener(void Function() listener) {}

  @override
  void removeListener(void Function() listener) {}

  @override
  void addTitleListener(void Function(String title) listener) =>
      _titleListeners.add(listener);

  @override
  void removeTitleListener(void Function(String title) listener) =>
      _titleListeners.remove(listener);

  @override
  void addBellListener(void Function() listener) {}

  @override
  void removeBellListener(void Function() listener) {}

  @override
  void addAudioListener(void Function(TerminalAudioEvent event) listener) {}

  @override
  void removeAudioListener(void Function(TerminalAudioEvent event) listener) {}

  @override
  void addShaderListener(
    void Function(TerminalShaderApcEvent event) listener,
  ) {}

  @override
  void removeShaderListener(
    void Function(TerminalShaderApcEvent event) listener,
  ) {}

  @override
  void setShaderCapabilities(TerminalShaderCapabilities capabilities) {}

  @override
  void addClipboardListener(
    void Function(String selection, String text) listener,
  ) {}

  @override
  void removeClipboardListener(
    void Function(String selection, String text) listener,
  ) {}

  @override
  void sendInput(Uint8List utf8Bytes) {}

  @override
  void setViewportSize(
    int cols,
    int rows, {
    int cellPixelWidth = 0,
    int cellPixelHeight = 0,
  }) {}

  @override
  List<ScrollbackLine?> readScrollbackSlice(int startLine, int count) =>
      const <ScrollbackLine?>[];

  @override
  Future<void> dispose() async {
    if (!_exitCode.isCompleted) _exitCode.complete(0);
  }
}

final class _FakeLocalPaneHost implements LocalPaneHost {
  @override
  final String id;

  @override
  final _FakeLocalPort port = _FakeLocalPort();

  final Completer<int> _exitCode = Completer<int>();
  final StreamController<LocalShareSnapshot> _shareUpdates =
      StreamController<LocalShareSnapshot>.broadcast();

  _FakeLocalPaneHost(this.id);

  @override
  Future<int> get exitCode => _exitCode.future;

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
  }) => throw UnimplementedError();

  @override
  Future<void> stopShare() async {}

  @override
  void setColorScheme(tui.TerminalBrightness brightness) {}

  @override
  bool isLiveRowWrapped(int row) => false;

  @override
  Future<void> dispose() async {
    await port.dispose();
    if (!_exitCode.isCompleted) _exitCode.complete(0);
    await _shareUpdates.close();
  }
}

final class _FakeLocalHostDriver implements LocalHostDriver {
  final List<_FakeLocalPaneHost> hosts = <_FakeLocalPaneHost>[];
  int _counter = 0;

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    final host = _FakeLocalPaneHost('local-${++_counter}');
    hosts.add(host);
    return host;
  }

  @override
  Future<void> dispose() async {
    for (final host in [...hosts]) {
      await host.dispose();
    }
  }
}

final class _StubShaderProfileStore implements ShaderProfileStore {
  @override
  String? get shadersDirectoryPath => '/tmp/fterm/shaders';

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<List<String>> listShaderFiles() async => const <String>[];

  @override
  Future<String> loadShaderSource(String pathOrKey) =>
      throw ShaderAssetException('Not found', pathOrKey: pathOrKey);

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) =>
      throw ShaderAssetException('Not found', pathOrKey: pathOrKey);

  @override
  Future<void> saveShaderSource(String name, String glslSource) async {}

  @override
  Future<void> saveWallpaperBytes(String key, Uint8List bytes) async {}

  @override
  Stream<ShaderDirectoryChange> watchShaderDirectory() =>
      const Stream<ShaderDirectoryChange>.empty();

  @override
  void dispose() {}
}

({FtermWorkspaceController ws, _FakeLocalHostDriver driver, _MemStorage store})
_createWorkspace({_MemStorage? storage}) {
  final store = storage ?? _MemStorage();
  final driver = _FakeLocalHostDriver();
  final transport = WsClientTransport(
    serverUri: CastLaunchConfig.defaultServerUri,
    token: '',
  );
  final ws = FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: false),
    repository: CastClientRepository(transport: transport),
    localHostDriver: driver,
    audioController: FtermAudioController(
      initialMuted: true,
      requireUserGesture: true,
    ),
    storage: store,
    resizeDebounce: Duration.zero,
    shaderProfileStore: _StubShaderProfileStore(),
    shaderController: TerminalShaderController(
      backendFactory: (_) => const DisabledShaderBackend(),
    ),
  );
  return (ws: ws, driver: driver, store: store);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('TabColorPalette & TabAutoColorRules pure-Dart models', () {
    test('ships with CharmTone starter palette from package:termui', () {
      final defaults = TabColorPalette.defaults;
      expect(
        defaults.findByName('Charple')?.argb,
        equals(tui.CharmColors.charple),
      );
      expect(defaults.findByName('Dolly')?.argb, equals(tui.CharmColors.dolly));
      expect(defaults.findByName('Julep')?.argb, equals(tui.CharmColors.julep));
      expect(defaults.findByName('Zest')?.argb, equals(tui.CharmColors.zest));
      expect(
        defaults.findByName('Sriracha')?.argb,
        equals(tui.CharmColors.sriracha),
      );
      expect(
        defaults.findByName('Malibu')?.argb,
        equals(tui.CharmColors.malibu),
      );
    });

    test(
      'parses #RGB, #ARGB, #RRGGBB, #AARRGGBB and omits opaque alpha on format',
      () {
        expect(TabColorPalette.tryParseHexColor('#eb4268'), equals(0xFFEB4268));
        expect(TabColorPalette.tryParseHexColor('00A4FF'), equals(0xFF00A4FF));
        expect(TabColorPalette.tryParseHexColor('#f0a'), equals(0xFFFF00AA));
        expect(TabColorPalette.tryParseHexColor('#8f0a'), equals(0x88FF00AA));
        expect(
          TabColorPalette.tryParseHexColor('#806B50FF'),
          equals(0x806B50FF),
        );

        expect(TabColorPalette.formatHexColor(0xFF6B50FF), equals('#6B50FF'));
        expect(TabColorPalette.formatHexColor(0x806B50FF), equals('#806B50FF'));

        expect(
          TabColorPalette.applyOpacity(0xFF6B50FF, 0.5),
          equals(0x806B50FF),
        );
        expect(
          TabColorPalette.applyOpacity(0x806B50FF, 0.5),
          equals(0x406B50FF),
        );

        expect(TabColorPalette.tryParseHexColor('not-a-color'), isNull);
        expect(TabColorPalette.tryParseHexColor('#12345'), isNull);
        expect(TabColorPalette.tryParseHexColor('#GGGGGG'), isNull);
      },
    );

    test('TabAutoColorRules supports withRule, withoutPattern, findMatchingRule, and regex/glob matching', () {
      final palette = TabColorPalette.defaults;
      var rules = TabAutoColorRules.empty
          .withRule(
            const TabAutoColorRule(pattern: 'Prod', colorRef: 'Sriracha'),
          )
          .withRule(
            const TabAutoColorRule(pattern: '.*/pwsh.exe', colorRef: 'Malibu'),
          )
          .withRule(
            const TabAutoColorRule(pattern: 'staging-*', colorRef: 'Tang'),
          )
          .withRule(
            const TabAutoColorRule(pattern: r'/^ssh\b/', colorRef: '#806B50FF'),
          );
      expect(rules.length, equals(4));

      expect(
        rules.match('prod', palette: palette)?.colorName,
        equals('Sriracha'),
      );
      expect(rules.match('production', palette: palette), isNull);
      expect(
        rules
            .match(r'C:\Program Files\PowerShell\7\pwsh.exe', palette: palette)
            ?.colorName,
        equals('Malibu'),
      );
      expect(
        rules.findMatchingRule('/usr/bin/pwsh.exe')?.pattern,
        equals('.*/pwsh.exe'),
      );
      expect(
        rules.match('staging-us-west', palette: palette)?.colorName,
        equals('Tang'),
      );
      final sshMatch = rules.match('ssh prod-box', palette: palette);
      expect(sshMatch?.colorName, isNull);
      expect(sshMatch?.argb, equals(0x806B50FF));

      // Rename/replace in place and delete.
      rules = rules.withRule(
        const TabAutoColorRule(pattern: 'stage-*', colorRef: 'Guac'),
        replacePattern: 'staging-*',
      );
      expect(rules.findMatchingRule('stage-1')?.colorRef, equals('Guac'));
      expect(rules.findMatchingRule('staging-1'), isNull);

      rules = rules.withoutPattern('stage-*');
      expect(rules.length, equals(3));
    });

    test('TabAutoColorMode parses wire names cleanly', () {
      expect(
        TabAutoColorMode.fromWireName('off'),
        equals(TabAutoColorMode.off),
      );
      expect(
        TabAutoColorMode.fromWireName('onOpen'),
        equals(TabAutoColorMode.onOpen),
      );
      expect(
        TabAutoColorMode.fromWireName('on_open'),
        equals(TabAutoColorMode.onOpen),
      );
      expect(
        TabAutoColorMode.fromWireName('live'),
        equals(TabAutoColorMode.live),
      );
      expect(
        TabAutoColorMode.fromWireName('unknown'),
        equals(TabAutoColorMode.live),
      );
    });
  });

  group('FtermPreferences & WebTabResumeState persistence', () {
    test('omits defaults from JSON and round-trips custom palette, opacity, rules, and mode', () {
      final defaultDecoded = jsonDecode(
        FtermPreferences.defaults.toJsonString(),
      ) as Map<String, Object?>;
      expect(defaultDecoded.containsKey('tabColorPalette'), isFalse);
      expect(defaultDecoded.containsKey('tabColorOpacity'), isFalse);
      expect(defaultDecoded.containsKey('tabAutoColorRules'), isFalse);
      expect(defaultDecoded.containsKey('tabAutoColorMode'), isFalse);

      final customPalette = TabColorPalette.parseText(
        'Prod=#EB4268\nShell=#8000A4FF',
      );
      final customRules = TabAutoColorRules.empty
          .withRule(
            const TabAutoColorRule(pattern: '.*/pwsh.exe', colorRef: 'Shell'),
          )
          .withRule(
            const TabAutoColorRule(pattern: 'prod-*', colorRef: 'Prod'),
          );
      final prefs = FtermPreferences.defaults.copyWith(
        tabColorPalette: customPalette,
        tabColorOpacity: 0.75,
        tabAutoColorRules: customRules,
        tabAutoColorMode: .onOpen,
      );
      final encoded = prefs.toJsonString();
      final decodedMap = jsonDecode(encoded) as Map<String, Object?>;
      expect(decodedMap['tabAutoColorMode'], equals('onOpen'));
      expect(decodedMap['tabColorOpacity'], equals(0.75));
      expect(
        decodedMap['tabAutoColorRules'],
        equals(<String, String>{'.*/pwsh.exe': 'Shell', 'prod-*': 'Prod'}),
      );

      final roundTripped = FtermPreferences.fromJsonString(encoded);
      expect(roundTripped, equals(prefs));
      expect(roundTripped.tabAutoColorMode, equals(TabAutoColorMode.onOpen));
    });

    test(
      'WebTabResumeState round-trips colorName and optional ARGB customColor',
      () {
        const state = WebTabResumeState(
          root: WebResumePaneLeaf('sess-1'),
          pinnedTitle: 'Prod',
          colorName: 'Prod',
          customColorArgb: 0x80EB4268,
        );
        final map = state.toJsonMap();
        expect(map['customColor'], equals('#80EB4268'));
        expect(WebTabResumeState.tryFromJson(map), equals(state));
      },
    );
  });

  group('FtermWorkspaceController Off | On Open | Live auto-color modes & grouping', () {
    test('Live follows live OSC titles, On Open latches first match, Off pauses, and Clear overrides', () async {
      final (:ws, :driver, :store) = _createWorkspace();
      addTearDown(ws.dispose);

      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty
            .withRule(
              const TabAutoColorRule(
                pattern: '.*/pwsh.exe',
                colorRef: 'Malibu',
              ),
            )
            .withRule(
              const TabAutoColorRule(pattern: 'prod-*', colorRef: 'Sriracha'),
            ),
      );
      await ws.openLocalShellTab();
      final tab0 = ws.tabs[0];
      final port0 = driver.hosts[0].port;

      // 1. Live mode (default): tracks live OSC title changes dynamically.
      port0.emitTitle(r'C:\Program Files\PowerShell\7\pwsh.exe');
      expect(ws.resolveTabColorName(tab0), equals('Malibu'));
      port0.emitTitle('prod-db');
      expect(ws.resolveTabColorName(tab0), equals('Sriracha'));
      port0.emitTitle('zsh');
      expect(ws.resolveTabColor(tab0), isNull);

      // 2. On Open mode: latches first match and ignores later OSC title churn.
      ws.setTabAutoColorMode(.onOpen);
      await ws.openLocalShellTab();
      final tab1 = ws.tabs[1];
      final port1 = driver.hosts[1].port;
      port1.emitTitle(r'C:\Program Files\PowerShell\7\pwsh.exe');
      expect(ws.resolveTabColorName(tab1), equals('Malibu'));

      // Subsequent title change does NOT override latched onOpen color!
      port1.emitTitle('prod-db');
      expect(ws.resolveTabColorName(tab1), equals('Malibu'));
      port1.emitTitle('vim');
      expect(ws.resolveTabColorName(tab1), equals('Malibu'));

      // 3. Off mode: disables auto-color rules while keeping manual colors.
      ws.setTabColor(tabIndex: 0, colorName: 'Charple');
      ws.setTabAutoColorMode(.off);
      expect(ws.resolveTabColorName(tab0), equals('Charple'));
      expect(ws.resolveTabColor(tab1), isNull);

      // 4. First Clear removes manual pin (falling back to prod-* -> Sriracha);
      //    second Clear on the auto-colored tab suppresses auto-color.
      ws.setTabAutoColorMode(.live);
      port0.emitTitle('prod-web');
      ws.clearTabColor(tabIndex: 0);
      expect(ws.resolveTabColorName(tab0), equals('Sriracha'));
      ws.clearTabColor(tabIndex: 0);
      expect(ws.resolveTabColor(tab0), isNull);

      // Persist check.
      ws.flushPendingSettings();
      expect(
        loadStoredPreferences(store).tabAutoColorMode,
        equals(TabAutoColorMode.live),
      );

      // Reset settings restores defaults.
      ws.resetSettingsToDefaults();
      expect(ws.tabColorPalette, equals(TabColorPalette.defaults));
      expect(ws.tabAutoColorRules.isEmpty, isTrue);
      expect(ws.tabAutoColorMode, equals(TabAutoColorMode.live));
    });

    test('groupTabsByColor stably clusters matching colors and preserves active tab', () async {
      final (:ws, driver: _, store: _) = _createWorkspace();
      addTearDown(ws.dispose);

      for (var i = 0; i < 5; i++) {
        await ws.openLocalShellTab();
      }
      final ids = [for (final t in ws.tabs) t.tabId];
      ws.setTabColor(tabIndex: 0, colorName: 'Charple');
      ws.setTabColor(tabIndex: 2, colorName: 'Malibu');
      ws.setTabColor(tabIndex: 3, colorName: 'Charple');
      ws.setTabColor(tabIndex: 4, colorName: 'Malibu');
      ws.selectTab(3);

      ws.groupTabsByColor();
      expect([
        for (final t in ws.tabs) t.tabId,
      ], equals([ids[0], ids[3], ids[2], ids[4], ids[1]]));
      expect(ws.activeTab?.tabId, equals(ids[3]));
      expect(ws.activeTabIndex, equals(1));
    });
  });

  group('UI integration: right-click -> pre-filled Rule Dialog, structured Rules List, & Mode Selector', () {
    testWidgets(
      'right-clicking Customize Tab Colors opens Settings scrolled to Tab Colors and pre-fills Rule Dialog with current title',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, store: _) = _createWorkspace();
        addTearDown(ws.dispose);
        await ws.openLocalShellTab();
        driver.hosts[0].port.emitTitle(
          r'C:\Program Files\PowerShell\7\pwsh.exe',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: FtermShellScaffold(
              workspace: ws,
              onOpenUrl: (_) async => true,
              platformOverride: .linux,
              isWebOverride: false,
            ),
          ),
        );
        await tester.pump();

        final tab0Id = ws.tabs[0].tabId;

        // Right-click tab 0 and click Customize Tab Colors…
        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab0Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();

        // Verify compact 34px menu item matching Settings menu.
        final renameItem = tester.widget<PopupMenuItem<Object?>>(
          find.byKey(const ValueKey('tab-menu-rename')),
        );
        expect(renameItem.height, equals(34.0));

        await tester.tap(
          find.byKey(const ValueKey('tab-menu-customize-colors')),
        );
        await tester.pumpAndSettle();

        // Settings opened to Interface AND auto-opened the Auto-Color Rule modal
        // pre-populated with the tab's current title!
        expect(ws.activeOverlay, equals(FtermOverlay.settings));
        expect(
          find.byKey(const ValueKey('auto-color-rule-dialog')),
          findsOneWidget,
        );
        final patternField = tester.widget<TextField>(
          find.byKey(const ValueKey('auto-rule-pattern-field')),
        );
        expect(
          patternField.controller!.text,
          equals(r'C:\Program Files\PowerShell\7\pwsh.exe'),
        );

        // Edit pattern to regex .*/pwsh.exe, pick Malibu from palette, and save!
        await tester.enterText(
          find.byKey(const ValueKey('auto-rule-pattern-field')),
          '.*/pwsh.exe',
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('auto-rule-kind-Regex')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('auto-rule-palette-Malibu')),
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('auto-rule-dialog-save')));
        await tester.pumpAndSettle();

        // Dialog closed, rule added to structured list, and tab0 immediately colored Malibu!
        expect(
          find.byKey(const ValueKey('auto-color-rule-dialog')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('settings-tab-rule-row-.*/pwsh.exe')),
          findsOneWidget,
        );
        expect(ws.resolveTabColorName(ws.tabs[0]), equals('Malibu'));
      },
    );

    testWidgets(
      'Settings Tab Colors structured rules list supports Add, Edit, Remove, and Off/On Open/Live mode selector',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, :store) = _createWorkspace();
        addTearDown(ws.dispose);
        ws.openSettingsOverlay(
          initialSection: .interface,
          initialPanelId: 'interface-tab-colors',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FtermSettingsOverlay(
                workspace: ws,
                palette: FtermOverlayPalette.fromTerminalTheme(
                  ws.activeTerminalTheme,
                ),
                onOpenUrl: (_) async => true,
                isWeb: false,
                platformOverride: .linux,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Footer uses compact BlenderButton instead of Material pill buttons.
        expect(find.byType(BlenderButton), findsWidgets);
        expect(find.byType(FilledButton), findsNothing);
        expect(find.byType(OutlinedButton), findsNothing);

        // Switch Auto-Color Mode segmented toggle: On Open -> Off -> Live.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-auto-mode-onOpen')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-auto-mode-onOpen')),
        );
        await tester.pumpAndSettle();
        expect(ws.tabAutoColorMode, equals(TabAutoColorMode.onOpen));

        await tester.tap(
          find.byKey(const ValueKey('settings-tab-auto-mode-off')),
        );
        await tester.pumpAndSettle();
        expect(ws.tabAutoColorMode, equals(TabAutoColorMode.off));

        await tester.tap(
          find.byKey(const ValueKey('settings-tab-auto-mode-live')),
        );
        await tester.pumpAndSettle();
        expect(ws.tabAutoColorMode, equals(TabAutoColorMode.live));

        // Add Rule via structured Add Rule button -> modal window with palette + wheel.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-rules-add')),
        );
        await tester.tap(find.byKey(const ValueKey('settings-tab-rules-add')));
        await tester.pumpAndSettle();

        // Validate invalid regex shows inline error.
        await tester.enterText(
          find.byKey(const ValueKey('auto-rule-pattern-field')),
          '[unclosed',
        );
        await tester.tap(find.byKey(const ValueKey('auto-rule-dialog-save')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('auto-rule-dialog-error')),
          findsOneWidget,
        );

        // Enter valid glob pattern and select Sriracha from palette.
        await tester.enterText(
          find.byKey(const ValueKey('auto-rule-pattern-field')),
          'prod-*',
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('auto-rule-kind-Glob')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('auto-rule-palette-Sriracha')),
        );
        await tester.tap(find.byKey(const ValueKey('auto-rule-dialog-save')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('settings-tab-rule-row-prod-*')),
          findsOneWidget,
        );

        // Edit rule via its Edit icon button -> switch to custom translucent ARGB via wheel hex.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-rule-edit-prod-*')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-rule-edit-prod-*')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('blender-picker-hex-field')),
          '#80EB4268',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('auto-rule-dialog-save')));
        await tester.pumpAndSettle();
        ws.flushPendingSettings();

        expect(ws.tabAutoColorRules.rules.single.colorRef, equals('#80EB4268'));
        expect(
          loadStoredPreferences(store).tabAutoColorRules,
          equals(ws.tabAutoColorRules),
        );

        // Remove rule via its Remove button.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-rule-delete-prod-*')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-rule-delete-prod-*')),
        );
        await tester.pumpAndSettle();
        expect(ws.tabAutoColorRules.isEmpty, isTrue);
        expect(
          find.byKey(const ValueKey('settings-tab-rules-empty')),
          findsOneWidget,
        );
      },
    );

    test('Settings search and Command Palette expose tab colors, opacity, auto-color modes, and grouping', () async {
      final (:ws, driver: _, store: _) = _createWorkspace();
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();
      ws.updateTabColorPalette(
        TabColorPalette.defaults
            .withEntry(const TabColorEntry(name: 'Prod_12', argb: 0xFF123456))
            .withEntry(const TabColorEntry(name: 'Prod', argb: 0xFFEB4268))
            .withEntry(const TabColorEntry(name: 'Prod!', argb: 0xFF00A4FF)),
      );
      ws.setTabColor(tabIndex: 0, colorName: 'Malibu');

      final search = SettingsCatalog.search('on open');
      expect([
        for (final m in search.panelMatches) m.panelId,
      ], contains('interface-tab-colors'));

      final ctx = PaletteContext(
        workspace: ws,
        isWeb: false,
        platform: .linux,
        isDesktopHost: true,
        supportsUpdates: false,
      );
      final commands = buildPaletteCommands(ctx);
      final byId = {for (final c in commands) c.id: c};
      expect(byId.length, equals(commands.length));
      expect(byId.keys, contains('tab.group_by_color'));
      expect(byId.keys, contains('tab.color.clear'));
      expect(byId.keys, contains('tab.color.prod_12'));
      expect(byId.keys, contains('tab.color.prod'));
      expect(byId.keys, contains('tab.color.prod_13'));
      expect(byId.keys, contains('interface.tab_color_opacity'));
      expect(byId.keys, contains('interface.tab_auto_color_mode.off'));
      expect(byId.keys, contains('interface.tab_auto_color_mode.onOpen'));
      expect(byId.keys, contains('interface.tab_auto_color_mode.live'));

      // Execute Set Tab Color and Group Tabs by Color directly from Palette.
      await byId['tab.color.prod']!.onExecute!();
      expect(ws.activeTab?.colorName, equals('Prod'));
      await byId['tab.group_by_color']!.onExecute!();

      // Quick Switch includes the resolved tab color name in subtitle & keywords.
      final quickItems = buildQuickSwitchItems(ctx);
      expect(
        quickItems.any(
          (item) =>
              (item.subtitle?.contains('Malibu') ?? false) &&
              item.keywords.contains('Malibu'),
        ),
        isTrue,
      );
    });

    test('TabColorPalette & TabAutoColorRules cover Windows paths, ReDoS bounds, hex-like names, and JSON limits', () {
      final base = TabColorPalette.defaults;
      final added = base.withEntry(
        const TabColorEntry(name: 'Prod', argb: 0x80EB4268),
      );
      expect(added.length, equals(base.length + 1));
      expect(added.findByName('prod')?.argb, equals(0x80EB4268));
      expect(added.findByName('missing'), isNull);

      final renamed = added.withEntry(
        const TabColorEntry(name: 'Production', argb: 0xFFEB4268),
        replaceName: 'Prod',
      );
      expect(renamed.findByName('Prod'), isNull);
      expect(renamed.findByName('Production')?.argb, equals(0xFFEB4268));
      expect(
        () =>
            renamed.withEntry(const TabColorEntry(name: '', argb: 0xFF000000)),
        throwsFormatException,
      );

      final removed = renamed.withoutName('Production');
      expect(removed, equals(base));
      expect(removed.hashCode, equals(base.hashCode));
      expect(
        removed.findByName('Charple')?.hashCode,
        equals(base.entries.first.hashCode),
      );

      // Bulk NAME=COLOR round-trip, list JSON decoding, and error handling.
      final text = added.formatText();
      final parsed = TabColorPalette.parseText(text);
      expect(parsed, equals(added));
      expect(
        TabColorPalette.fromJson(const <Object?>['Prod=#EB4268', 'bad', 42])
            .findByName('Prod')
            ?.argb,
        equals(0xFFEB4268),
      );
      expect(
        TabColorPalette.fromJson(const <Object?>['not-a-map']),
        equals(base),
      );
      expect(
        () => TabColorPalette.parseText('# comment\n\nBadLine'),
        throwsFormatException,
      );
      expect(
        () => TabColorPalette.parseText('= #FF0000'),
        throwsFormatException,
      );
      expect(
        () => TabColorPalette.parseText('Foo=notacolor'),
        throwsFormatException,
      );
      expect(
        () => TabColorPalette.parseText('Foo=#112233\nfoo=#445566'),
        throwsFormatException,
      );
      expect(
        () => TabColorPalette.parseText('   \n# only comment'),
        throwsFormatException,
      );

      // Windows backslash paths classify as exact/glob (not regex) and match
      // across slash styles.
      const winPath = r'C:\Program Files\PowerShell\7\pwsh.exe';
      expect(
        TabAutoColorRules.classifyPattern(winPath),
        equals(TabColorMatchKind.exact),
      );
      expect(
        TabAutoColorRules.classifyPattern(r'*\pwsh.exe'),
        equals(TabColorMatchKind.glob),
      );
      final winRules = TabAutoColorRules.empty
          .withRule(
            const TabAutoColorRule(pattern: winPath, colorRef: 'Malibu'),
          )
          .withRule(
            const TabAutoColorRule(pattern: 'C:/Users/dev', colorRef: 'Julep'),
          )
          .withRule(
            const TabAutoColorRule(pattern: r'*\cmd.exe', colorRef: 'Tang'),
          )
          .withRule(
            const TabAutoColorRule(pattern: '**/node.exe', colorRef: 'Zest'),
          );
      expect(
        winRules.match(winPath, palette: base)?.colorName,
        equals('Malibu'),
      );
      expect(
        winRules.match(r'C:\Users\dev', palette: base)?.colorName,
        equals('Julep'),
      );
      expect(
        winRules
            .match(r'C:\Windows\System32\cmd.exe', palette: base)
            ?.colorName,
        equals('Tang'),
      );
      expect(
        winRules.match('/usr/local/bin/node.exe', palette: base)?.colorName,
        equals('Zest'),
      );

      // ReDoS protection: nested quantifiers & backreferences rejected;
      // invalid regexes dropped by fromJson; long titles truncated cleanly.
      expect(
        () => TabAutoColorRules.validatePattern('/(a+)+b/'),
        throwsFormatException,
      );
      expect(
        () => TabAutoColorRules.validatePattern('/(a{1,2})+/'),
        throwsFormatException,
      );
      expect(
        () => TabAutoColorRules.validatePattern('/((a+))+/'),
        throwsFormatException,
      );
      expect(
        () => TabAutoColorRules.validatePattern(r'/(a)\1/'),
        throwsFormatException,
      );
      expect(
        () => TabAutoColorRules.validatePattern('//'),
        throwsFormatException,
      );
      // Non-nested grouping and escaped backslash before digit stay allowed.
      expect(
        () => TabAutoColorRules.validatePattern('(prod|stage)-.*'),
        returnsNormally,
      );
      expect(
        () => TabAutoColorRules.validatePattern(r'/C:\\1_prod\\app/'),
        returnsNormally,
      );
      final decodedRules = TabAutoColorRules.fromJson(const <String, Object?>{
        '[unclosed': 'Sriracha',
        '/(a+)+b/': 'Malibu',
        'prod-*': 'Sriracha',
      });
      expect(decodedRules.rules.length, equals(1));
      expect(decodedRules.rules.single.pattern, equals('prod-*'));

      // Max entry/rule caps truncate untrusted JSON cleanly, while strict
      // mutation/text APIs throw FormatException at capacity.
      final hugePalette = TabColorPalette.fromEntries(<TabColorEntry>[
        for (var i = 0; i < 100; i++)
          TabColorEntry(name: 'Color$i', argb: 0xFF000000 | i),
      ]);
      expect(hugePalette.length, equals(TabColorPalette.maxEntries));
      expect(
        () => hugePalette.withEntry(
          const TabColorEntry(name: 'Overflow', argb: 0xFF112233),
        ),
        throwsFormatException,
      );
      final tooManyLines = [
        for (var i = 0; i < TabColorPalette.maxEntries + 1; i++) 'C$i=#112233',
      ].join('\n');
      expect(
        () => TabColorPalette.parseText(tooManyLines),
        throwsFormatException,
      );

      final hugeRules = TabAutoColorRules.fromRules(<TabAutoColorRule>[
        for (var i = 0; i < 100; i++)
          TabAutoColorRule(pattern: 'tab-$i', colorRef: 'Malibu'),
      ]);
      expect(hugeRules.length, equals(TabAutoColorRules.maxRules));
      expect(
        () => hugeRules.withRule(
          const TabAutoColorRule(pattern: 'overflow-*', colorRef: 'Malibu'),
        ),
        throwsFormatException,
      );

      // Bare hex-like swatch names (CAFE, BAD) do NOT collide with hex colors
      // when missing from palette; only #-prefixed refs parse as direct hex.
      final hexLikeRules = TabAutoColorRules.fromRules(const <TabAutoColorRule>[
        TabAutoColorRule(pattern: 'cafe-tab', colorRef: 'CAFE'),
        TabAutoColorRule(pattern: 'hex-tab', colorRef: '#8000A4FF'),
      ]);
      expect(hexLikeRules.match('cafe-tab', palette: base), isNull);
      final withCafe = base.withEntry(
        const TabColorEntry(name: 'CAFE', argb: 0xFF112233),
      );
      expect(
        hexLikeRules.match('cafe-tab', palette: withCafe)?.argb,
        equals(0xFF112233),
      );
      expect(
        hexLikeRules.match('hex-tab', palette: base)?.argb,
        equals(0x8000A4FF),
      );

      // List JSON decoding and equality/hashCode.
      final rulesFromList = TabAutoColorRules.fromJson(const <Object?>[
        'prod-*=Sriracha',
        '# comment',
        '[unclosed=Malibu',
        'invalid',
        123,
      ]);
      expect(rulesFromList.rules.length, equals(1));
      expect(rulesFromList.hashCode, equals(decodedRules.hashCode));
      expect(
        rulesFromList.rules.first.hashCode,
        equals(decodedRules.rules.first.hashCode),
      );
      expect(
        TabAutoColorRules.fromJson(const <Object?>['not-a-rule']).isEmpty,
        isTrue,
      );
      expect(TabColorPalette.tryParseHexColor(''), isNull);
    });

    test('Palette rename/delete reconciliation, onOpen latch invalidation, unscaled base color, and Web clear resume', () async {
      final (:ws, :driver, store: _) = _createWorkspace();
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();

      // 1. Palette rename reconciles auto-color rules and open tab colorName;
      //    palette delete bakes hex into rules and preserves open tab color.
      ws.updateTabColorPalette(
        TabColorPalette.defaults.withEntry(
          const TabColorEntry(name: 'Prod', argb: 0xFFEB4268),
        ),
      );
      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty.withRule(
          const TabAutoColorRule(pattern: 'api-*', colorRef: 'Prod'),
        ),
      );
      ws.setTabColor(tabIndex: 0, colorName: 'Prod');
      driver.hosts[1].port.emitTitle('api-v1');
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Prod'));

      ws.updateTabColorPalette(
        ws.tabColorPalette.withEntry(
          const TabColorEntry(name: 'Production', argb: 0xFFDD2255),
          replaceName: 'Prod',
        ),
        renamedFrom: 'Prod',
        renamedTo: 'Production',
      );
      expect(ws.tabAutoColorRules.rules.single.colorRef, equals('Production'));
      expect(ws.tabs[0].colorName, equals('Production'));
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Production'));

      // Bulk-editing a swatch in-place without rename and then deleting it
      // preserves the latest edited ARGB on open tabs (not the old pre-edit ARGB).
      ws.updateTabColorPalette(
        ws.tabColorPalette.withEntry(
          const TabColorEntry(name: 'Production', argb: 0xFF11AA88),
        ),
      );
      expect(ws.tabs[0].customColorArgb, equals(0xFF11AA88));

      ws.updateTabColorPalette(ws.tabColorPalette.withoutName('Production'));
      expect(ws.tabAutoColorRules.rules.single.colorRef, equals('#11AA88'));
      expect(ws.tabs[0].colorName, isNull);
      expect(ws.tabs[0].customColorArgb, equals(0xFF11AA88));
      expect(ws.resolveBaseTabColor(ws.tabs[1]), equals(0xFF11AA88));

      // 2. setTabColor rejects unknown swatch names with no fallback ARGB,
      //    and orphaned tab colorName resolves to null.
      ws.clearTabColor(tabIndex: 0);
      ws.setTabColor(tabIndex: 0, colorName: 'UnknownSwatch');
      expect(ws.tabs[0].colorName, isNull);
      expect(ws.tabs[0].customColorArgb, isNull);
      expect(ws.tabs[0].colorExplicitlyCleared, isFalse);

      ws.tabs[0]
        ..colorName = 'GhostSwatch'
        ..customColorArgb = null
        ..colorExplicitlyCleared = false;
      expect(ws.resolveTabColor(ws.tabs[0]), isNull);
      expect(ws.resolveTabColorName(ws.tabs[0]), isNull);

      // 3. resolveBaseTabColor returns unscaled ARGB even when opacity < 1.0.
      ws.setTabColor(tabIndex: 0, customColorArgb: 0xFF00A4FF);
      ws.setTabColorOpacity(0.5);
      expect(ws.resolveBaseTabColor(ws.tabs[0]), equals(0xFF00A4FF));
      expect(ws.resolveTabColor(ws.tabs[0]), equals(0x8000A4FF));
      ws.setTabColorOpacity(1.0);

      // 4. Stale latchedAutoColor* clears on rule delete/edit, mode switch,
      //    and renameTab (including unpinning) in onOpen mode.
      ws.setTabAutoColorMode(.onOpen);
      expect(ws.resolveBaseTabColor(ws.tabs[1]), equals(0xFF11AA88));
      ws.updateTabAutoColorRules(TabAutoColorRules.empty);
      expect(ws.resolveBaseTabColor(ws.tabs[1]), isNull);

      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty.withRule(
          const TabAutoColorRule(pattern: 'api-*', colorRef: 'Malibu'),
        ),
      );
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Malibu'));
      // Rename tab to non-matching title clears latch under onOpen.
      ws.renameTab(tabIndex: 1, title: 'notes');
      expect(ws.resolveTabColorName(ws.tabs[1]), isNull);
      // Clearing pin re-evaluates against live shell title ('api-v1').
      ws.renameTab(tabIndex: 1, title: '', clearPin: true);
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Malibu'));

      // Editing an unrelated palette swatch preserves onOpen-latched color even
      // after the live shell title has changed; empty palette is ignored.
      driver.hosts[1].port.emitTitle('unrelated-shell');
      ws.updateTabColorPalette(
        ws.tabColorPalette.withEntry(
          const TabColorEntry(name: 'Extra', argb: 0xFF224466),
        ),
      );
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Malibu'));
      ws.updateTabColorPalette(TabColorPalette.fromEntries(const []));
      expect(ws.tabAutoColorRules.rules.single.colorRef, equals('Malibu'));

      // 5. WebTabResumeState persists colorExplicitlyCleared cleanly.
      const resume = WebTabResumeState(
        root: WebResumePaneLeaf('s-clear'),
        colorExplicitlyCleared: true,
      );
      final decodedResume = WebTabResumeState.tryFromJson(resume.toJsonMap());
      expect(decodedResume, equals(resume));
      expect(decodedResume?.colorExplicitlyCleared, isTrue);
    });

    testWidgets(
      'BlenderColorPicker verifies wheel/bar/slider mutations, focused external hex sync, error text, and disabled ghost BlenderButton',
      (tester) async {
        var currentArgb = 0xFF6B50FF;
        final (:ws, driver: _, store: _) = _createWorkspace();
        addTearDown(ws.dispose);
        final palette = FtermOverlayPalette.fromTerminalTheme(
          ws.activeTerminalTheme,
        );
        late StateSetter outerSetState;

        Future<void> pumpPicker({required double width}) async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: width,
                    child: StatefulBuilder(
                      builder: (_, setState) {
                        outerSetState = setState;
                        return Column(
                          mainAxisSize: .min,
                          children: [
                            BlenderColorPicker(
                              argb: currentArgb,
                              palette: palette,
                              onChanged: (next) =>
                                  setState(() => currentArgb = next),
                            ),
                            BlenderButton(
                              buttonKey: const ValueKey('disabled-ghost-btn'),
                              onPressed: null,
                              label: 'Disabled Ghost',
                              variant: .ghost,
                              palette: palette,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
        }

        // Wide layout (>= 390): side-by-side wheel + sliders.
        await pumpPicker(width: 460);

        // Disabled ghost BlenderButton stays fully transparent (not 45% black).
        final ghostMaterial = tester.widget<Material>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('disabled-ghost-btn')),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(ghostMaterial.color, equals(Colors.transparent));

        var prev = currentArgb;
        await tester.drag(
          find.byKey(const ValueKey('blender-picker-wheel')),
          const Offset(30, -20),
        );
        await tester.pump();
        expect(currentArgb, isNot(equals(prev)));

        prev = currentArgb;
        await tester.drag(
          find.byKey(const ValueKey('blender-picker-value-bar')),
          const Offset(0, 45),
        );
        await tester.pump();
        expect(currentArgb, isNot(equals(prev)));

        // Drag HSV sliders and assert ARGB mutates.
        for (final key in const [
          'blender-slider-hue',
          'blender-slider-saturation',
          'blender-slider-value',
          'blender-slider-alpha',
        ]) {
          prev = currentArgb;
          await tester.drag(find.byKey(ValueKey(key)), const Offset(-45, 0));
          await tester.pump();
          expect(currentArgb, isNot(equals(prev)), reason: 'slider $key');
        }

        // Switch to RGB mode and drag R/G/B/Alpha sliders.
        await tester.tap(find.byKey(const ValueKey('blender-picker-mode-rgb')));
        await tester.pump();
        for (final key in const [
          'blender-slider-red',
          'blender-slider-green',
          'blender-slider-blue',
          'blender-slider-alpha',
        ]) {
          prev = currentArgb;
          await tester.drag(find.byKey(ValueKey(key)), const Offset(55, 0));
          await tester.pump();
          expect(currentArgb, isNot(equals(prev)), reason: 'slider $key');
        }

        // Invalid hex surfaces exact validation message; external ARGB update
        // while hex field still holds focus updates hex text and clears error.
        await tester.enterText(
          find.byKey(const ValueKey('blender-picker-hex-field')),
          '#ZZZZ',
        );
        await tester.pump();
        expect(find.text('Use #RRGGBB or #AARRGGBB'), findsOneWidget);

        outerSetState(() => currentArgb = 0xFF00A4FF);
        await tester.pump();
        expect(find.text('Use #RRGGBB or #AARRGGBB'), findsNothing);
        final hexField = tester.widget<TextField>(
          find.byKey(const ValueKey('blender-picker-hex-field')),
        );
        expect(hexField.controller?.text, equals('#00A4FF'));

        // Valid translucent hex input updates ARGB cleanly.
        await tester.enterText(
          find.byKey(const ValueKey('blender-picker-hex-field')),
          '#8012C78F',
        );
        await tester.pump();
        expect(currentArgb, equals(0x8012C78F));
        expect(find.text('Use #RRGGBB or #AARRGGBB'), findsNothing);

        // Narrow layout (< 390): stacked wheel above controls.
        await pumpPicker(width: 300);
        expect(
          find.byKey(const ValueKey('blender-picker-wheel')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Settings Tab Colors palette CRUD, bulk text editor, and right-click swatch/clear',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, :store) = _createWorkspace();
        addTearDown(ws.dispose);
        await ws.openLocalShellTab();

        await tester.pumpWidget(
          MaterialApp(
            home: FtermShellScaffold(
              workspace: ws,
              onOpenUrl: (_) async => true,
              platformOverride: .linux,
              isWebOverride: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tab0Id = ws.tabs[0].tabId;

        // Right-click tab and pick a swatch directly from TabColorMenuEntry.
        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab0Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tab-menu-color-Malibu')));
        await tester.pumpAndSettle();
        expect(ws.tabs.first.colorName, equals('Malibu'));

        // Right-click again and tap Clear Color.
        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab0Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tab-menu-color-clear')));
        await tester.pumpAndSettle();
        expect(ws.tabs.first.colorName, isNull);
        expect(ws.tabs.first.customColorArgb, isNull);
        expect(ws.tabs.first.colorExplicitlyCleared, isFalse);

        // Open Settings -> Interface -> Tab Colors (without auto-opening rule dialog).
        ws.openSettingsOverlay(
          initialSection: .interface,
          initialPanelId: 'interface-tab-colors',
        );
        await tester.pumpAndSettle();

        // Add Color via inline editor (test empty name validation first).
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-colors-add')),
        );
        await tester.tap(find.byKey(const ValueKey('settings-tab-colors-add')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-color-editor-save')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-color-editor-save')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-tab-colors-error')),
          findsOneWidget,
        );

        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-color-name-field')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('settings-tab-color-name-field')),
          'Staging',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-color-editor-save')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-color-editor-save')),
        );
        await tester.pumpAndSettle();
        expect(ws.tabColorPalette.findByName('Staging'), isNotNull);

        // Edit existing swatch and cancel.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-color-edit-Staging')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-color-edit-Staging')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-color-editor-cancel')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-color-editor-cancel')),
        );
        await tester.pumpAndSettle();

        // Delete Staging swatch.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-color-delete-Staging')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-color-delete-Staging')),
        );
        await tester.pumpAndSettle();
        expect(ws.tabColorPalette.findByName('Staging'), isNull);

        // Toggle Edit as Text bulk editor, trigger error, then apply valid palette.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-colors-text-mode')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-colors-text-mode')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-colors-text-field')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('settings-tab-colors-text-field')),
          'InvalidLine',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-colors-text-apply')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-colors-text-apply')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-tab-colors-error')),
          findsOneWidget,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-colors-text-field')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('settings-tab-colors-text-field')),
          'Prod=#EB4268\nDev=#8012C78F',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-colors-text-apply')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-colors-text-apply')),
        );
        await tester.pumpAndSettle();
        expect(ws.tabColorPalette.entries.length, equals(2));

        // Reset palette back to CharmTone defaults.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-tab-colors-reset')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-colors-reset')),
        );
        await tester.pumpAndSettle();
        expect(ws.tabColorPalette, equals(TabColorPalette.defaults));
        ws.flushPendingSettings();
        expect(
          loadStoredPreferences(store).tabColorPalette,
          equals(TabColorPalette.defaults),
        );

        // Pre-filling a title containing regex metacharacters (Program Files (x86))
        // escapes it so saving the rule matches the clicked tab immediately.
        await ws.openLocalShellTab();
        const x86Title = r'C:\Program Files (x86)\Git\bin\bash.exe';
        driver.hosts[1].port.emitTitle(x86Title);
        ws.openSettingsOverlay(
          initialSection: .interface,
          initialPanelId: 'interface-tab-colors',
          initialAutoColorTitle: x86Title,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('auto-rule-palette-Julep')));
        await tester.tap(find.byKey(const ValueKey('auto-rule-dialog-save')));
        await tester.pumpAndSettle();
        expect(ws.resolveTabColorName(ws.tabs[1]), equals('Julep'));
      },
    );
  });

  group('Regression (#671): pinned & cleared tabs adopting auto-color rules on rename and rule save', () {
    test('renameTab adopts matching auto-color rule on previously pinned tab (Live & On Open) while keeping pin on non-matching rename', () async {
      final (:ws, driver: _, store: _) = _createWorkspace();
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();

      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty.withRule(
          const TabAutoColorRule(pattern: 'cocoon-*', colorRef: 'Julep'),
        ),
      );

      // Live mode: pinned tab keeps pin on non-matching rename, adopts rule on matching rename.
      ws.setTabColor(tabIndex: 0, colorName: 'Charple');
      ws.renameTab(tabIndex: 0, title: 'notes');
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Charple'));

      ws.renameTab(tabIndex: 0, title: 'cocoon-1');
      expect(ws.tabs[0].colorName, isNull);
      expect(ws.tabs[0].customColorArgb, isNull);
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));

      // On Open mode: pinned tab adopts and latches matching rule on rename.
      ws.setTabAutoColorMode(.onOpen);
      ws.setTabColor(tabIndex: 1, colorName: 'Charple');
      ws.renameTab(tabIndex: 1, title: 'cocoon-2');
      expect(ws.tabs[1].colorName, isNull);
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Julep'));
    });

    test('updateTabAutoColorRules promotes matching pinned tabs for added/edited rules without disturbing unrelated pins', () async {
      final (:ws, :driver, store: _) = _createWorkspace();
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();

      // Existing rule prod-* -> Sriracha; tab 2 deliberately overrides it with Charple.
      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty.withRule(
          const TabAutoColorRule(pattern: 'prod-*', colorRef: 'Sriracha'),
        ),
      );
      driver.hosts[2].port.emitTitle('prod-web');
      ws.setTabColor(tabIndex: 2, colorName: 'Charple');

      // Tab 0 was previously pinned to Malibu, then renamed to cocoon-1.
      // Tab 1 is pinned to Dolly with an unrelated title.
      ws.setTabColor(tabIndex: 0, colorName: 'Malibu');
      ws.renameTab(tabIndex: 0, title: 'cocoon-1');
      ws.setTabColor(tabIndex: 1, colorName: 'Dolly');
      ws.renameTab(tabIndex: 1, title: 'scratch');

      // Adding cocoon-* -> Julep promotes tab 0, leaves tab 1 and tab 2 intact.
      ws.updateTabAutoColorRules(
        ws.tabAutoColorRules.withRule(
          const TabAutoColorRule(pattern: 'cocoon-*', colorRef: 'Julep'),
        ),
      );
      expect(ws.tabs[0].colorName, isNull);
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Dolly'));
      expect(ws.resolveTabColorName(ws.tabs[2]), equals('Charple'));

      // Subsequent edits and renames continue tracking the rule.
      ws.updateTabAutoColorRules(
        ws.tabAutoColorRules.withRule(
          const TabAutoColorRule(pattern: 'cocoon-*', colorRef: 'Tang'),
          replacePattern: 'cocoon-*',
        ),
      );
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Tang'));
      ws.renameTab(tabIndex: 0, title: 'other');
      expect(ws.resolveTabColor(ws.tabs[0]), isNull);
    });

    test('clearTabColor unpins manual color back to matching auto-color rule, does not blacklist manual-only tabs, and renameTab resets suppression', () async {
      final (:ws, :driver, store: _) = _createWorkspace();
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();

      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty.withRule(
          const TabAutoColorRule(pattern: 'cocoon-*', colorRef: 'Julep'),
        ),
      );

      // 1. Clear a manual pin when NO auto-color rule matches -> does not suppress future rules.
      ws.setTabColor(tabIndex: 0, colorName: 'Charple');
      ws.clearTabColor(tabIndex: 0);
      expect(ws.resolveTabColor(ws.tabs[0]), isNull);
      expect(ws.tabs[0].colorExplicitlyCleared, isFalse);

      // Live shell title later matches cocoon-* -> picks up Julep.
      driver.hosts[0].port.emitTitle('cocoon-live');
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));

      // 2. Manual pin on a matching tab: first Clear unpins back to matching rule (Julep);
      //    second Clear (now on auto-colored tab) suppresses auto-color.
      ws.setTabColor(tabIndex: 0, colorName: 'Charple');
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Charple'));
      ws.clearTabColor(tabIndex: 0);
      expect(ws.tabs[0].colorName, isNull);
      expect(ws.tabs[0].colorExplicitlyCleared, isFalse);
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));

      ws.clearTabColor(tabIndex: 0);
      expect(ws.resolveTabColor(ws.tabs[0]), isNull);
      expect(ws.tabs[0].colorExplicitlyCleared, isTrue);

      // 3. Renaming the tab resets suppression and re-evaluates rules.
      ws.renameTab(tabIndex: 0, title: 'cocoon-renamed');
      expect(ws.tabs[0].colorExplicitlyCleared, isFalse);
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));
    });

    testWidgets(
      'UI flow: pinned tab renamed then Customize Tab Colors saved as cocoon-* immediately adopts rule (even when rule unchanged)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, driver: _, store: _) = _createWorkspace();
        addTearDown(ws.dispose);
        await ws.openLocalShellTab();

        await tester.pumpWidget(
          MaterialApp(
            home: FtermShellScaffold(
              workspace: ws,
              onOpenUrl: (_) async => true,
              platformOverride: .macOS,
              isWebOverride: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tab0Id = ws.tabs[0].tabId;

        // 1. Manually pin tab 0 to Charple via right-click menu.
        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab0Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tab-menu-color-Charple')));
        await tester.pumpAndSettle();
        expect(ws.tabs[0].colorName, equals('Charple'));

        // 2. Rename tab 0 to cocoon-1 via right-click -> Rename Tab.
        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab0Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tab-menu-rename')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('rename-title-field')),
          'cocoon-1',
        );
        await tester.tap(find.byKey(const ValueKey('rename-submit')));
        await tester.pumpAndSettle();

        // 3. Right-click -> Customize Tab Colors… -> set cocoon-* = Julep -> Add Rule.
        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab0Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('tab-menu-customize-colors')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('auto-rule-pattern-field')),
          'cocoon-*',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('auto-rule-palette-Julep')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('auto-rule-dialog-save')));
        await tester.pumpAndSettle();

        // Tab 0 immediately adopts Julep from the rule (manual Charple pin released).
        expect(ws.tabs[0].colorName, isNull);
        expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));

        // 4. Close settings, pin tab 0 back to Charple, then right-click Customize Tab Colors…
        //    and click Update Rule without changing the existing cocoon-* rule -> still unpins tab 0!
        ws.dismissOverlay();
        await tester.pumpAndSettle();
        ws.setTabColor(tabIndex: 0, colorName: 'Charple');
        await tester.pumpAndSettle();
        expect(ws.resolveTabColorName(ws.tabs[0]), equals('Charple'));

        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab0Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('tab-menu-customize-colors')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('auto-rule-dialog-save')));
        await tester.pumpAndSettle();

        expect(ws.tabs[0].colorName, isNull);
        expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));

        // 5. Right-click auto-colored tab shows "Julep (Auto)" label; pinning
        //    Charple shows "Reset to Auto-Color" tooltip on Clear, and tapping
        //    Clear returns tab 0 to Julep.
        ws.dismissOverlay();
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab0Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Julep (Auto)'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('tab-menu-color-Charple')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab0Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Reset to Auto-Color'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('tab-menu-color-clear')));
        await tester.pumpAndSettle();
        expect(ws.tabs[0].colorName, isNull);
        expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));

        // Direct-hex auto-color rule displays "Auto" status label in context menu.
        ws.updateTabAutoColorRules(
          TabAutoColorRules.empty.withRule(
            const TabAutoColorRule(pattern: 'cocoon-*', colorRef: '#8000A4FF'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab0Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Auto'), findsOneWidget);
      },
    );

    test('H1: lower-priority fallback rules do not unpin tabs governed by higher-priority unchanged rules, while unresolved swatches fall through', () async {
      final (:ws, :driver, store: _) = _createWorkspace();
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();

      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty.withRule(
          const TabAutoColorRule(pattern: 'prod-*', colorRef: 'Sriracha'),
        ),
      );
      driver.hosts[0].port.emitTitle('prod-web');
      driver.hosts[1].port.emitTitle('prod-api');
      ws.setTabColor(tabIndex: 0, colorName: 'Charple');
      ws.clearTabColor(tabIndex: 1);
      expect(ws.tabs[1].colorExplicitlyCleared, isTrue);

      // Appending broader lower-priority rules must NOT strip manual pin or
      // clear suppression on tabs whose winning rule is still prod-*.
      ws.updateTabAutoColorRules(
        ws.tabAutoColorRules
            .withRule(
              const TabAutoColorRule(pattern: '*-web', colorRef: 'Malibu'),
            )
            .withRule(const TabAutoColorRule(pattern: '*', colorRef: 'Tang')),
      );
      expect(ws.tabs[0].colorName, equals('Charple'));
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Charple'));
      expect(ws.tabs[1].colorExplicitlyCleared, isTrue);
      expect(ws.resolveTabColor(ws.tabs[1]), isNull);

      // Unresolved higher-priority swatch falls through in matchRule so a
      // newly added lower-priority resolvable rule wins and promotes tab 2.
      driver.hosts[2].port.emitTitle('ghost-app');
      ws.updateTabAutoColorRules(
        TabAutoColorRules.fromRules(const <TabAutoColorRule>[
          TabAutoColorRule(pattern: 'ghost-*', colorRef: 'MissingSwatch'),
        ]),
      );
      ws.setTabColor(tabIndex: 2, colorName: 'Dolly');
      ws.updateTabAutoColorRules(
        ws.tabAutoColorRules.withRule(
          const TabAutoColorRule(pattern: '*-app', colorRef: 'Julep'),
        ),
      );
      expect(ws.tabs[2].colorName, isNull);
      expect(ws.resolveTabColorName(ws.tabs[2]), equals('Julep'));
    });

    test('M1 & M2: unchanged-rule promoteTabId preserves drifted onOpen latches on other tabs, and covers onOpen two-step clear & cleared-tab promotion', () async {
      final (:ws, :driver, store: _) = _createWorkspace();
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();

      ws.setTabAutoColorMode(.onOpen);
      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty.withRule(
          const TabAutoColorRule(pattern: 'cocoon-*', colorRef: 'Julep'),
        ),
      );

      // Tab 0 latches Julep on cocoon-1, then live shell title drifts to vim.
      driver.hosts[0].port.emitTitle('cocoon-1');
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));
      driver.hosts[0].port.emitTitle('vim');
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));

      // Tab 1 (cocoon-2) is manually pinned to Charple.
      driver.hosts[1].port.emitTitle('cocoon-2');
      ws.setTabColor(tabIndex: 1, colorName: 'Charple');

      // Promoting Tab 1 via unchanged rule latches Tab 1 to Julep without
      // wiping Tab 0's drifted onOpen latch.
      ws.updateTabAutoColorRules(
        ws.tabAutoColorRules,
        promoteTabId: ws.tabs[1].tabId,
      );
      expect(ws.tabs[1].colorName, isNull);
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Julep'));
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));

      // Two-step clearTabColor in onOpen mode: manual pin -> latched rule ->
      // suppressed -> no-op clear when already uncolored.
      ws.setTabColor(tabIndex: 1, colorName: 'Charple');
      ws.clearTabColor(tabIndex: 1);
      expect(ws.tabs[1].colorName, isNull);
      expect(ws.tabs[1].colorExplicitlyCleared, isFalse);
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Julep'));

      ws.clearTabColor(tabIndex: 1);
      expect(ws.tabs[1].colorExplicitlyCleared, isTrue);
      expect(ws.resolveTabColor(ws.tabs[1]), isNull);

      // Calling clearTabColor again on an already-uncolored tab is a no-op.
      ws.clearTabColor(tabIndex: 1);
      expect(ws.resolveTabColor(ws.tabs[1]), isNull);

      // Saving a modified matching rule releases colorExplicitlyCleared.
      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty.withRule(
          const TabAutoColorRule(pattern: 'cocoon-*', colorRef: 'Malibu'),
        ),
      );
      expect(ws.tabs[1].colorExplicitlyCleared, isFalse);
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Malibu'));

      // Suppress again and promote via unchanged rule + promoteTabId.
      ws.clearTabColor(tabIndex: 1);
      expect(ws.tabs[1].colorExplicitlyCleared, isTrue);
      ws.updateTabAutoColorRules(
        ws.tabAutoColorRules,
        promoteTabId: ws.tabs[1].tabId,
      );
      expect(ws.tabs[1].colorExplicitlyCleared, isFalse);
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Malibu'));
    });

    test('L2: orphaned colorName without fallback ARGB agrees across hasActiveManualTabColor, isTabAutoColored, onOpen latch, and single-step clearTabColor', () async {
      final (:ws, :driver, store: _) = _createWorkspace();
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();

      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty.withRule(
          const TabAutoColorRule(pattern: 'cocoon-*', colorRef: 'Julep'),
        ),
      );
      driver.hosts[0].port.emitTitle('cocoon-orphan');
      ws.tabs[0]
        ..colorName = 'GhostSwatch'
        ..customColorArgb = null
        ..colorExplicitlyCleared = false;

      expect(ws.hasActiveManualTabColor(ws.tabs[0]), isFalse);
      expect(ws.isTabAutoColored(ws.tabs[0]), isTrue);
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));

      // Single clear suppresses auto-color directly and cleans up stale colorName.
      ws.clearTabColor(tabIndex: 0);
      expect(ws.tabs[0].colorName, isNull);
      expect(ws.tabs[0].colorExplicitlyCleared, isTrue);
      expect(ws.resolveTabColor(ws.tabs[0]), isNull);

      // Under onOpen mode, an orphaned colorName does not block latching.
      ws.setTabAutoColorMode(.onOpen);
      ws.tabs[1]
        ..colorName = 'GhostSwatch'
        ..customColorArgb = null
        ..colorExplicitlyCleared = false;
      driver.hosts[1].port.emitTitle('cocoon-onopen');
      expect(ws.isTabAutoColored(ws.tabs[1]), isTrue);
      expect(ws.resolveTabColorName(ws.tabs[1]), equals('Julep'));
    });

    testWidgets(
      'H2 & L1: right-clicking second duplicate-title tab promotes only that tab (including on title drift) and long (Auto) header stays single-line with spacing',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, store: _) = _createWorkspace();
        addTearDown(ws.dispose);
        await ws.openLocalShellTab();
        await ws.openLocalShellTab();

        // Both tabs share the exact same title; Tab 0 is active and pinned to
        // Malibu, Tab 1 is inactive and pinned to Charple.
        driver.hosts[0].port.emitTitle('cocoon-1');
        driver.hosts[1].port.emitTitle('cocoon-1');
        ws.updateTabAutoColorRules(
          TabAutoColorRules.empty.withRule(
            const TabAutoColorRule(pattern: 'cocoon-*', colorRef: 'Julep'),
          ),
        );
        ws.setTabColor(tabIndex: 0, colorName: 'Malibu');
        ws.setTabColor(tabIndex: 1, colorName: 'Charple');
        ws.selectTab(0);

        await tester.pumpWidget(
          MaterialApp(
            home: FtermShellScaffold(
              workspace: ws,
              onOpenUrl: (_) async => true,
              platformOverride: .macOS,
              isWebOverride: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tab1Id = ws.tabs[1].tabId;

        // Right-click Tab 1 (without selecting it) -> Customize Tab Colors… ->
        // save existing unchanged rule -> ONLY Tab 1 is promoted, Tab 0 stays Malibu.
        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab1Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('tab-menu-customize-colors')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('auto-rule-dialog-save')));
        await tester.pumpAndSettle();

        expect(ws.tabs[0].colorName, equals('Malibu'));
        expect(ws.resolveTabColorName(ws.tabs[0]), equals('Malibu'));
        expect(ws.tabs[1].colorName, isNull);
        expect(ws.resolveTabColorName(ws.tabs[1]), equals('Julep'));

        // Re-pin Tab 1, open Customize Tab Colors… on Tab 1, drift Tab 1's
        // live title before saving -> does NOT fall back to activeTab (Tab 0).
        ws.dismissOverlay();
        await tester.pumpAndSettle();
        ws.setTabColor(tabIndex: 1, colorName: 'Charple');
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab1Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('tab-menu-customize-colors')),
        );
        await tester.pumpAndSettle();
        driver.hosts[1].port.emitTitle('unrelated-live');
        await tester.tap(find.byKey(const ValueKey('auto-rule-dialog-save')));
        await tester.pumpAndSettle();

        expect(ws.tabs[0].colorName, equals('Malibu'));
        expect(ws.tabs[1].colorName, equals('Charple'));

        // L1: Long 48-char swatch name + " (Auto)" renders single-line with
        // ellipsis and an 8px gap from "Tab Color" without overflow.
        ws.dismissOverlay();
        await tester.pumpAndSettle();
        final longName = 'VeryLongCustomTabPaletteSwatchNameFortyEightChar';
        expect(longName.length, equals(TabColorEntry.maxNameLength));
        ws.updateTabColorPalette(
          ws.tabColorPalette.withEntry(
            TabColorEntry(name: longName, argb: 0xFF00FFB2),
          ),
        );
        driver.hosts[1].port.emitTitle('cocoon-long');
        ws.updateTabAutoColorRules(
          TabAutoColorRules.empty.withRule(
            TabAutoColorRule(pattern: 'cocoon-*', colorRef: longName),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(ValueKey('fterm-tab-$tab1Id')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();

        final statusText = tester.widget<Text>(
          find.byKey(const ValueKey('tab-menu-color-status')),
        );
        expect(statusText.data, equals('$longName (Auto)'));
        expect(statusText.maxLines, equals(1));
        expect(statusText.overflow, equals(TextOverflow.ellipsis));

        final headerRect = tester.getRect(find.text('Tab Color'));
        final statusRect = tester.getRect(
          find.byKey(const ValueKey('tab-menu-color-status')),
        );
        expect(statusRect.left - headerRect.right, greaterThanOrEqualTo(8.0));
      },
    );

    test('M1 (Round 2): retargeting a rule away via promoteTabId does not unpin the originating tab into an untouched fallback rule', () async {
      final (:ws, :driver, store: _) = _createWorkspace();
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();

      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty
            .withRule(
              const TabAutoColorRule(pattern: 'prod-*', colorRef: 'Sriracha'),
            )
            .withRule(const TabAutoColorRule(pattern: '*', colorRef: 'Tang')),
      );
      driver.hosts[0].port.emitTitle('prod-web');
      ws.setTabColor(tabIndex: 0, colorName: 'Charple');

      // Retarget prod-* -> staging-* with promoteTabId = tab 0: winning rule
      // for prod-web falls through to untouched fallback `* -> Tang`, so tab 0
      // MUST keep its manual Charple pin.
      ws.updateTabAutoColorRules(
        ws.tabAutoColorRules.withRule(
          const TabAutoColorRule(pattern: 'staging-*', colorRef: 'Sriracha'),
          replacePattern: 'prod-*',
        ),
        promoteTabId: ws.tabs[0].tabId,
      );
      expect(ws.tabs[0].colorName, equals('Charple'));
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Charple'));

      // Saving the now-unchanged governing rule (`* -> Tang`) with
      // promoteTabId still promotes tab 0 cleanly.
      ws.updateTabAutoColorRules(
        ws.tabAutoColorRules,
        promoteTabId: ws.tabs[0].tabId,
      );
      expect(ws.tabs[0].colorName, isNull);
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Tang'));
    });

    test('L1 (Round 2): repeat live-mode clearTabColor is a silent no-op and clears stale orphaned colorName when no rule matches', () async {
      final (:ws, :driver, store: _) = _createWorkspace();
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();

      ws.updateTabAutoColorRules(
        TabAutoColorRules.empty.withRule(
          const TabAutoColorRule(pattern: 'cocoon-*', colorRef: 'Julep'),
        ),
      );
      driver.hosts[0].port.emitTitle('cocoon-live');
      expect(ws.resolveTabColorName(ws.tabs[0]), equals('Julep'));

      var chromeNotifications = 0;
      void onChrome() => chromeNotifications += 1;
      ws.chromeNotifier.addListener(onChrome);
      addTearDown(() => ws.chromeNotifier.removeListener(onChrome));

      // First clear suppresses live auto-color and emits 1 chrome notification.
      ws.clearTabColor(tabIndex: 0);
      expect(ws.tabs[0].colorExplicitlyCleared, isTrue);
      expect(ws.resolveTabColor(ws.tabs[0]), isNull);
      expect(chromeNotifications, equals(1));

      // Repeat clear on an already-cleared live auto-matching tab is a silent no-op.
      ws.clearTabColor(tabIndex: 0);
      expect(chromeNotifications, equals(1));

      // Tab 1 has an orphaned colorName with no matching rule: clear removes
      // the stale colorName so recreating that swatch later does not resurrect it.
      driver.hosts[1].port.emitTitle('unrelated');
      ws.tabs[1]
        ..colorName = 'GhostSwatch'
        ..customColorArgb = null
        ..colorExplicitlyCleared = false;
      chromeNotifications = 0;

      ws.clearTabColor(tabIndex: 1);
      expect(ws.tabs[1].colorName, isNull);
      expect(ws.tabs[1].colorExplicitlyCleared, isFalse);
      expect(chromeNotifications, equals(1));

      ws.updateTabColorPalette(
        ws.tabColorPalette.withEntry(
          const TabColorEntry(name: 'GhostSwatch', argb: 0xFF123456),
        ),
      );
      expect(ws.resolveTabColor(ws.tabs[1]), isNull);
    });
  });
}
