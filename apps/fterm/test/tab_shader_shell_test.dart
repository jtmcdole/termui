import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_editor/shader_editor_controller.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/ui/settings/settings_primitives.dart'
    show BlenderFilterChip;
import 'package:fterm/src/ui/tab_shader_menu_entry.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:fterm/src/workspace/split_tree_model.dart';
import 'package:fterm/src/workspace/tab_shader_rules.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show CastClientRepository, WsClientTransport;
import 'package:termui_cast_protocol/termui_cast_protocol.dart'
    show IapTokenProvider, SessionId;
import 'package:termui_flutter/termui_flutter.dart'
    show
        DisabledShaderBackend,
        TerminalShaderConfig,
        TerminalShaderController,
        TerminalSurface;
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
  final List<String> customFiles;

  _StubShaderProfileStore({this.customFiles = const <String>[]});

  @override
  String? get shadersDirectoryPath => '/tmp/fterm/shaders';

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<List<String>> listShaderFiles() async => customFiles;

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
_createWorkspace({
  _MemStorage? storage,
  List<String> customFiles = const <String>[],
}) {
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
    shaderProfileStore: _StubShaderProfileStore(customFiles: customFiles),
    shaderController: TerminalShaderController(
      backendFactory: (_) => const DisabledShaderBackend(),
    ),
  );
  return (ws: ws, driver: driver, store: store);
}

TerminalSurface _surfaceForPane(WidgetTester tester, String paneId) =>
    tester.widget<TerminalSurface>(
      find.descendant(
        of: find.byKey(ValueKey('pane-leaf-$paneId')),
        matching: find.byType(TerminalSurface),
      ),
    );

TerminalShaderConfig _shaderConfigForPane(WidgetTester tester, String paneId) =>
    _surfaceForPane(tester, paneId).shaderConfig!;

Future<void> _openTabMenu(WidgetTester tester, String tabId) async {
  await tester.tap(
    find.byKey(ValueKey('fterm-tab-$tabId')),
    buttons: kSecondaryMouseButton,
  );
  await tester.pumpAndSettle();
}

Future<void> _tapScrollable(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('FtermShellScaffold per-pane shader & opacity wiring', () {
    testWidgets(
      'two split panes in one tab receive distinct TerminalShaderConfig and backgroundOpacity on mounted TerminalSurface widgets',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        ws.updateTabAutoShaderRules(
          TabAutoShaderRules.empty
              .withRule(
                TabAutoShaderRule(
                  pattern: 'bg-auto-*',
                  spec: TabShaderSpec(
                    backgroundChain: const <String>['wallpaper_wave'],
                  ),
                ),
              )
              .withRule(
                TabAutoShaderRule(
                  pattern: 'custom-op-*',
                  spec: TabShaderSpec(
                    backgroundChain: const <String>['wallpaper_wave'],
                    foregroundChain: const <String>['retro_phosphor'],
                    backgroundOpacity: 0.72,
                  ),
                ),
              ),
        );

        await ws.openLocalShellTab();
        final pane0Id = ws.tabs.single.splitTree.paneIds.single;
        await ws.splitFocusedPane(SplitAxis.horizontal);
        final paneIds = ws.tabs.single.splitTree.paneIds;
        final pane1Id = paneIds.firstWhere((id) => id != pane0Id);

        driver.hosts[0].port.emitTitle('bg-auto-1');
        driver.hosts[1].port.emitTitle('custom-op-2');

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

        final surface0 = _surfaceForPane(tester, pane0Id);
        final surface1 = _surfaceForPane(tester, pane1Id);

        // Pane 0: BG shader auto-reveals at autoRevealBackgroundOpacity (0.5)
        // without mutating workspace global opacity (1.0).
        expect(
          surface0.shaderConfig!.backgroundPasses.map((p) => p.id),
          equals(<String>['background:wallpaper_wave']),
        );
        expect(surface0.shaderConfig!.foregroundPasses, isEmpty);
        expect(
          surface0.backgroundOpacity,
          closeTo(FtermWorkspaceController.autoRevealBackgroundOpacity, 1e-6),
        );

        // Pane 1: BG + FG shader with explicit 0.72 rule opacity.
        expect(
          surface1.shaderConfig!.backgroundPasses.map((p) => p.id),
          equals(<String>['background:wallpaper_wave']),
        );
        expect(
          surface1.shaderConfig!.foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:retro_phosphor']),
        );
        expect(surface1.backgroundOpacity, closeTo(0.72, 1e-6));

        // Global workspace baseline stayed untouched.
        expect(ws.backgroundOpacity, equals(1.0));
        expect(ws.activeShaderConfig.isEmpty, isTrue);

        // Tab right-click header reflects Mixed (Auto) for heterogeneous splits.
        await _openTabMenu(tester, ws.tabs.single.tabId);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data,
          equals('Mixed (Auto)'),
        );
      },
    );

    testWidgets(
      'live shell title changes rebuild matching pane TerminalSurface even when global activeShaderConfig is unchanged',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        ws.updateTabAutoShaderRules(
          TabAutoShaderRules.empty
              .withRule(
                TabAutoShaderRule(
                  pattern: 'prod-*',
                  spec: TabShaderSpec(
                    foregroundChain: const <String>['crt_lottes'],
                  ),
                ),
              )
              .withRule(
                TabAutoShaderRule(
                  pattern: 'wave-*',
                  spec: TabShaderSpec(
                    backgroundChain: const <String>['wallpaper_wave'],
                  ),
                ),
              ),
        );

        await ws.openLocalShellTab();
        final pane0Id = ws.tabs.single.splitTree.paneIds.single;
        await ws.splitFocusedPane(SplitAxis.horizontal);
        final pane1Id = ws.tabs.single.splitTree.paneIds.firstWhere(
          (id) => id != pane0Id,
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

        // Initially neither pane matches.
        expect(_shaderConfigForPane(tester, pane0Id).isEmpty, isTrue);
        expect(_shaderConfigForPane(tester, pane1Id).isEmpty, isTrue);
        expect(_surfaceForPane(tester, pane1Id).backgroundOpacity, equals(1.0));

        // Live title change on pane 0 triggers rebuild via _computeLayoutSignature.
        final baselineGlobal = ws.activeShaderConfig;
        driver.hosts[0].port.emitTitle('prod-api');
        await tester.pump();

        expect(ws.activeShaderConfig, equals(baselineGlobal));
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:crt_lottes']),
        );
        expect(_shaderConfigForPane(tester, pane1Id).isEmpty, isTrue);

        // Live title change on pane 1 reveals BG shader opacity on pane 1 only.
        driver.hosts[1].port.emitTitle('wave-console');
        await tester.pump();

        expect(
          _shaderConfigForPane(
            tester,
            pane1Id,
          ).backgroundPasses.map((p) => p.id),
          equals(<String>['background:wallpaper_wave']),
        );
        expect(
          _surfaceForPane(tester, pane1Id).backgroundOpacity,
          closeTo(FtermWorkspaceController.autoRevealBackgroundOpacity, 1e-6),
        );
        expect(_surfaceForPane(tester, pane0Id).backgroundOpacity, equals(1.0));

        // Clearing pane 0 title back to unmatched shell reverts pane 0 live.
        driver.hosts[0].port.emitTitle('zsh');
        await tester.pump();

        expect(_shaderConfigForPane(tester, pane0Id).isEmpty, isTrue);
        expect(
          _shaderConfigForPane(
            tester,
            pane1Id,
          ).backgroundPasses.map((p) => p.id),
          equals(<String>['background:wallpaper_wave']),
        );
      },
    );

    testWidgets(
      'ShaderEditorPane solo preview still renders when TabShaderSpec.none is pinned and blendWithWorkspace uses tab base shader',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, driver: _, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        // Configure a workspace global shader so tab override is observable.
        ws.updatePreferences(
          ws.preferences.copyWith(
            foregroundShaderPaths: const <String>['scanline_overlay'],
          ),
        );

        await ws.openShaderEditorTab();
        final editorTab = ws.tabs.single;
        final editorPane = ws.focusedEditorPane!;
        editorPane.controller
          ..setPreviewMode(ShaderEditorPreviewMode.background)
          ..setChainComposition(ShaderEditorChainComposition.solo);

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

        // Pin None on the editor tab: solo preview must remain enabled & active.
        ws.disableTabShader(tabIndex: 0);
        await tester.pump();

        final soloConfig = _shaderConfigForPane(tester, editorPane.paneId);
        expect(soloConfig.enabled, isTrue);
        expect(
          soloConfig.backgroundPasses.map((p) => p.id),
          equals(<String>[editorPane.previewPassId]),
        );
        expect(soloConfig.foregroundPasses, isEmpty);

        // Switch to blendWithWorkspace and pin crt_lottes on the tab: editor
        // blends against the tab's resolved shader, not global scanline_overlay.
        editorPane.controller.setChainComposition(
          ShaderEditorChainComposition.blendWithWorkspace,
        );
        ws.pinSingleTabShader(tabIndex: 0, entry: 'crt_lottes');
        await tester.pump();

        final blendConfig = _shaderConfigForPane(tester, editorPane.paneId);
        expect(blendConfig.enabled, isTrue);
        expect(
          blendConfig.backgroundPasses.map((p) => p.id),
          equals(<String>[editorPane.previewPassId]),
        );
        expect(
          blendConfig.foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:crt_lottes']),
        );
        expect(ws.resolveTabShaderLabel(editorTab), equals('crt_lottes'));
      },
    );
  });

  group('FtermShellScaffold tab context menu shader actions', () {
    testWidgets(
      'right-click menu searches/adds, reorders, removes shaders live in place, pins None, pins via Pin Custom Shader…, and performs two-step reset',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        ws.updatePreferences(
          ws.preferences.copyWith(
            foregroundShaderPaths: const <String>['scanline_overlay'],
          ),
        );
        ws.updateTabAutoShaderRules(
          TabAutoShaderRules.empty.withRule(
            TabAutoShaderRule(
              pattern: 'prod-*',
              spec: TabShaderSpec(
                foregroundChain: const <String>['retro_phosphor'],
              ),
            ),
          ),
        );

        await ws.openLocalShellTab();
        final tab0 = ws.tabs.single;
        final pane0Id = tab0.splitTree.paneIds.single;
        driver.hosts[0].port.emitTitle('prod-web');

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

        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:retro_phosphor']),
        );

        // 1. Search and add crt_lottes live in place (menu stays open),
        // reorder crt_lottes ahead of retro_phosphor, then remove retro_phosphor.
        await _openTabMenu(tester, tab0.tabId);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data,
          equals('retro_phosphor (Auto)'),
        );
        expect(
          find.byKey(const ValueKey('tab-menu-shader-pill-retro_phosphor')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('tab-menu-shader-more')),
          findsNothing,
        );

        final searchField = find.byKey(
          const ValueKey('tab-menu-shader-search'),
        );
        await tester.enterText(searchField, 'crt');
        await tester.pumpAndSettle();
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-option-crt_lottes')),
        );

        expect(ws.hasActiveManualTabShader(tab0), isTrue);
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>[
            'foreground:retro_phosphor',
            'foreground:crt_lottes',
          ]),
        );

        // Reorder live in place while menu remains open.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-move-up-crt_lottes')),
        );
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>[
            'foreground:crt_lottes',
            'foreground:retro_phosphor',
          ]),
        );

        // Remove retro_phosphor live in place via ×.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-remove-retro_phosphor')),
        );
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:crt_lottes']),
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data,
          equals('crt_lottes'),
        );

        // Removing the last manual shader via × reverts live to matching Auto rule,
        // and re-adding crt_lottes + removing retro_phosphor restores manual pin.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-remove-crt_lottes')),
        );
        expect(ws.hasActiveManualTabShader(tab0), isFalse);
        expect(ws.isTabAutoShaded(tab0), isTrue);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data,
          equals('retro_phosphor (Auto)'),
        );
        expect(
          find.byKey(const ValueKey('tab-menu-shader-pill-retro_phosphor')),
          findsOneWidget,
        );

        await tester.enterText(searchField, 'crt');
        await tester.pumpAndSettle();
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-option-crt_lottes')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-remove-retro_phosphor')),
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data,
          equals('crt_lottes'),
        );

        // 2. Tooltip updated live to Reset to Auto-Shader; pin None via menu chip.
        final clearTooltip = tester.widget<Tooltip>(
          find.ancestor(
            of: find.byKey(const ValueKey('tab-menu-shader-clear')),
            matching: find.byType(Tooltip),
          ),
        );
        expect(clearTooltip.message, equals('Reset to Auto-Shader'));
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-none')),
        );

        final noneConfig = _shaderConfigForPane(tester, pane0Id);
        expect(noneConfig.enabled, isTrue);
        expect(noneConfig.backgroundPasses, isEmpty);
        expect(noneConfig.foregroundPasses, isEmpty);

        // 3. Pin multi-pass chain + opacity override via Pin Custom Shader… row.
        await _openTabMenu(tester, tab0.tabId);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data,
          equals('None'),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-pin-custom-shader')),
        );
        expect(
          find.byKey(const ValueKey('pin-tab-shader-dialog')),
          findsOneWidget,
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-bg-wallpaper_wave')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-cursor_glow')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-opacity-toggle')),
        );
        tester
            .widget<Slider>(
              find.byKey(const ValueKey('tab-shader-opacity-slider')),
            )
            .onChanged!(0.65);
        await tester.pumpAndSettle();
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('pin-shader-dialog-save')),
        );

        final moreSurface = _surfaceForPane(tester, pane0Id);
        expect(
          moreSurface.shaderConfig!.backgroundPasses.map((p) => p.id),
          equals(<String>['background:wallpaper_wave']),
        );
        expect(
          moreSurface.shaderConfig!.foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:cursor_glow']),
        );
        expect(moreSurface.backgroundOpacity, closeTo(0.65, 1e-6));

        // 4. Edit pinned chain via Pin Custom Shader… menu row.
        await _openTabMenu(tester, tab0.tabId);
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-pin-custom-shader')),
        );
        expect(
          find.byKey(const ValueKey('pin-tab-shader-dialog')),
          findsOneWidget,
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-phosphor_glow')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('pin-shader-dialog-save')),
        );

        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>[
            'foreground:cursor_glow',
            'foreground:phosphor_glow',
          ]),
        );

        // 5. Two-step Reset: first clear removes manual pin -> falls back to Auto.
        await _openTabMenu(tester, tab0.tabId);
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-clear')),
        );
        expect(ws.hasActiveManualTabShader(tab0), isFalse);
        expect(ws.isTabAutoShaded(tab0), isTrue);
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:retro_phosphor']),
        );

        // 6. Second clear suppresses auto-shader -> falls back to workspace global.
        await _openTabMenu(tester, tab0.tabId);
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-clear')),
        );
        expect(ws.isTabAutoShaded(tab0), isFalse);
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:scanline_overlay']),
        );
      },
    );

    testWidgets(
      'Customize Tab Shaders… opens Settings to .shaders / shaders-tab-rules with clicked tab ID and title queued and stays overflow-free at 520x480',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(520, 480));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        await ws.openLocalShellTab();
        await ws.openLocalShellTab();
        driver.hosts[0].port.emitTitle('zsh');
        driver.hosts[1].port.emitTitle('prod-db');
        ws.selectTab(0);

        final tab1 = ws.tabs[1];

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

        FtermSettingsSection? queuedSection;
        String? queuedPanelId;
        String? queuedTitle;
        String? queuedTabId;
        void captureOverlayRequest() {
          if (ws.activeOverlay != FtermOverlay.settings) return;
          queuedSection ??= ws.consumeRequestedSettingsSection();
          queuedPanelId ??= ws.consumeRequestedSettingsPanelId();
          queuedTitle ??= ws.consumeRequestedAutoShaderTitle();
          queuedTabId ??= ws.consumeRequestedAutoShaderTabId();
        }

        ws.chromeNotifier.addListener(captureOverlayRequest);
        addTearDown(
          () => ws.chromeNotifier.removeListener(captureOverlayRequest),
        );

        // Right-click the inactive second tab and choose Customize Tab Shaders….
        await _openTabMenu(tester, tab1.tabId);
        expect(tester.takeException(), isNull);

        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-customize-shaders')),
        );

        expect(ws.activeOverlay, equals(FtermOverlay.settings));
        expect(ws.lastSettingsSection, equals(FtermSettingsSection.shaders));
        expect(queuedSection, equals(FtermSettingsSection.shaders));
        expect(queuedPanelId, equals('shaders-tab-rules'));
        expect(queuedTitle, equals('prod-db'));
        expect(queuedTabId, equals(tab1.tabId));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'unrelated background-tab or unmatched shell title updates in .live mode do not rebuild FtermShellScaffold',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        ws.updateTabAutoShaderRules(
          TabAutoShaderRules.empty.withRule(
            TabAutoShaderRule(
              pattern: 'prod-*',
              spec: TabShaderSpec(
                foregroundChain: const <String>['crt_lottes'],
              ),
            ),
          ),
        );

        await ws.openLocalShellTab();
        await ws.openLocalShellTab();
        ws.selectTab(0);
        final pane0Id = ws.tabs[0].splitTree.paneIds.single;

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

        final beforeScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        final beforeSurface = _surfaceForPane(tester, pane0Id);

        // Background tab title update matches auto-rule -> background tab
        // resolves crt_lottes, but active tab shader/opacity did not change.
        driver.hosts[1].port.emitTitle('prod-background');
        await tester.pump();

        expect(
          ws.resolveTabAutoShaderSpec(ws.tabs[1])?.foregroundChain,
          equals(<String>['crt_lottes']),
        );
        expect(
          identical(
            tester.widget<Scaffold>(find.byType(Scaffold)),
            beforeScaffold,
          ),
          isTrue,
          reason: 'Background tab auto-shader title change must not rebuild FtermShellScaffold',
        );
        expect(
          identical(_surfaceForPane(tester, pane0Id), beforeSurface),
          isTrue,
        );

        // Unmatched title change on active tab also leaves active shader &
        // opacity unchanged -> must not rebuild FtermShellScaffold.
        driver.hosts[0].port.emitTitle('bash');
        await tester.pump();

        expect(ws.resolveTabAutoShaderSpec(ws.tabs[0]), isNull);
        expect(
          identical(
            tester.widget<Scaffold>(find.byType(Scaffold)),
            beforeScaffold,
          ),
          isTrue,
          reason: 'Unmatched active-tab title change must not rebuild FtermShellScaffold',
        );
        expect(
          identical(_surfaceForPane(tester, pane0Id), beforeSurface),
          isTrue,
        );

        // Matching live title change on active tab MUST rebuild TerminalSurface.
        driver.hosts[0].port.emitTitle('prod-active');
        await tester.pump();

        expect(
          identical(_surfaceForPane(tester, pane0Id), beforeSurface),
          isFalse,
        );
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:crt_lottes']),
        );
      },
    );

    testWidgets(
      'editor-only tab under .onOpen mode preserves latched auto-shader in tab menu, Pin Custom Shader…, and Customize Tab Shaders… after title drift',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, driver: _, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        ws.setTabAutoShaderMode(.onOpen);
        ws.updateTabAutoShaderRules(
          TabAutoShaderRules.empty
              .withRule(
                TabAutoShaderRule(
                  pattern: 'shader_1.glsl',
                  spec: TabShaderSpec(
                    foregroundChain: const <String>['crt_lottes'],
                  ),
                ),
              )
              .withRule(
                TabAutoShaderRule(
                  pattern: 'drifted.glsl',
                  spec: TabShaderSpec(
                    foregroundChain: const <String>['retro_phosphor'],
                  ),
                ),
              ),
        );

        await ws.openShaderEditorTab();
        final editorTab = ws.tabs.single;
        final editorPane = ws.focusedEditorPane!;
        expect(editorPane.shaderName, equals('shader_1.glsl'));
        expect(
          ws.resolveTabAutoShaderSpec(editorTab)?.foregroundChain,
          equals(<String>['crt_lottes']),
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

        // Drift the editor title via Save As to another rule's pattern; the
        // .onOpen latch must remain crt_lottes.
        expect(await editorPane.controller.saveAs('drifted.glsl'), isTrue);
        await tester.pump();
        expect(
          editorTab.resolveTitle(ws.panes, editorPanes: ws.editorPanes),
          equals('drifted.glsl'),
        );

        // 1. Tab menu must highlight the latched auto-shader (crt_lottes),
        // not the live-matched drifted.glsl rule (retro_phosphor).
        await _openTabMenu(tester, editorTab.tabId);
        final menuEntry = tester.widget<TabShaderMenuEntry<Object>>(
          find.byWidgetPredicate((w) => w is TabShaderMenuEntry),
        );
        expect(
          menuEntry.initialState.activeSpec?.foregroundChain,
          equals(<String>['crt_lottes']),
          reason: 'Tab menu must read latched .onOpen auto-shader spec, not re-match drifted title',
        );
        expect(
          find.byKey(const ValueKey('tab-menu-shader-pill-crt_lottes')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('tab-menu-shader-pill-retro_phosphor')),
          findsNothing,
        );

        // 2. Pin Custom Shader… must pre-populate the latched crt_lottes spec.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-pin-custom-shader')),
        );
        expect(
          find.byKey(const ValueKey('pin-tab-shader-dialog')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<BlenderFilterChip>(
                find.byKey(const ValueKey('tab-shader-fg-crt_lottes')),
              )
              .selected,
          isTrue,
          reason:
              'Pin Custom Shader… must pre-populate latched editor auto-shader',
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('pin-shader-dialog-cancel')),
        );

        // 3. Drift to an unmatched name and open Customize Tab Shaders… ->
        // Add Auto-Shader Rule dialog must pre-populate the latched spec.
        expect(await editorPane.controller.saveAs('unmatched.glsl'), isTrue);
        await tester.pump();

        await _openTabMenu(tester, editorTab.tabId);
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-customize-shaders')),
        );
        expect(
          find.byKey(const ValueKey('auto-shader-rule-dialog')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<BlenderFilterChip>(
                find.byKey(const ValueKey('tab-shader-fg-crt_lottes')),
              )
              .selected,
          isTrue,
          reason: 'Customize Tab Shaders… must pre-populate latched editor auto-shader',
        );
      },
    );

    testWidgets(
      'mixed editor+terminal split keeps editor blended base shader independent of sibling terminal focus',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        ws.updateTabAutoShaderRules(
          TabAutoShaderRules.empty
              .withRule(
                TabAutoShaderRule(
                  pattern: 'shader_1.glsl',
                  spec: TabShaderSpec(
                    foregroundChain: const <String>['crt_lottes'],
                  ),
                ),
              )
              .withRule(
                TabAutoShaderRule(
                  pattern: 'prod-*',
                  spec: TabShaderSpec(
                    foregroundChain: const <String>['retro_phosphor'],
                  ),
                ),
              ),
        );

        await ws.openShaderEditorTab();
        final editorPane = ws.focusedEditorPane!;
        editorPane.controller
          ..setPreviewMode(ShaderEditorPreviewMode.background)
          ..setChainComposition(
            ShaderEditorChainComposition.blendWithWorkspace,
          );

        final terminalPaneId = (await ws.splitFocusedPane(
          SplitAxis.horizontal,
        ))!;
        driver.hosts.single.port.emitTitle('prod-shell');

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

        void expectIndependentConfigs() {
          final editorConfig = _shaderConfigForPane(tester, editorPane.paneId);
          expect(
            editorConfig.backgroundPasses.map((p) => p.id),
            equals(<String>[editorPane.previewPassId]),
          );
          expect(
            editorConfig.foregroundPasses.map((p) => p.id),
            equals(<String>['foreground:crt_lottes']),
          );
          expect(
            _shaderConfigForPane(
              tester,
              terminalPaneId,
            ).foregroundPasses.map((p) => p.id),
            equals(<String>['foreground:retro_phosphor']),
          );
        }

        // Terminal pane starts focused after splitFocusedPane.
        expect(ws.focusedPaneId, equals(terminalPaneId));
        expectIndependentConfigs();

        // Focus editor pane -> neither pane's shader chain changes.
        ws.focusPane(editorPane.paneId);
        await tester.pump();
        expectIndependentConfigs();

        // Focus terminal pane again -> editor pane keeps crt_lottes base.
        ws.focusPane(terminalPaneId);
        await tester.pump();
        expectIndependentConfigs();
      },
    );
  });
}
