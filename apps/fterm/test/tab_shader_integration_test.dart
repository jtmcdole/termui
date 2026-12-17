import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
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
        CompiledShaderHandle,
        GpuFrameWatchdog,
        ShaderBackendKind,
        ShaderPassInvocation,
        TerminalShaderBackend,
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

final class _SpyShaderHandle implements CompiledShaderHandle {
  @override
  final String id;

  @override
  final bool usesPrevFrame;

  final void Function(String id) onDispose;
  bool disposed = false;

  _SpyShaderHandle(
    this.id, {
    required this.usesPrevFrame,
    required this.onDispose,
  });

  @override
  void dispose() {
    if (disposed) return;
    disposed = true;
    onDispose(id);
  }
}

final class _SpyShaderBackend implements TerminalShaderBackend {
  final Map<String, int> compileCounts = <String, int>{};
  final List<String> disposedIds = <String>[];
  final Map<String, _SpyShaderHandle> latestHandles =
      <String, _SpyShaderHandle>{};

  @override
  ShaderBackendKind get kind => .flutterGpu;

  @override
  bool get supportsCustomGlsl => true;

  @override
  bool get supportsSyncBackground => true;

  @override
  Future<CompiledShaderHandle> compile(
    String id,
    String shadertoyGlsl, {
    bool usesPrevFrame = false,
  }) async {
    compileCounts[id] = (compileCounts[id] ?? 0) + 1;
    final handle = _SpyShaderHandle(
      id,
      usesPrevFrame: usesPrevFrame,
      onDispose: disposedIds.add,
    );
    latestHandles[id] = handle;
    return handle;
  }

  @override
  Future<void> reload(
    CompiledShaderHandle handle,
    String shadertoyGlsl,
  ) async {}

  @override
  ui.Image? renderBackgroundSync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) => null;

  @override
  Future<ui.Image?> renderPassesAsync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? inputImage,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) async => null;

  @override
  void dispose() {}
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

({
  FtermWorkspaceController ws,
  _FakeLocalHostDriver driver,
  _SpyShaderBackend backend,
  _MemStorage store,
})
_createWorkspace() {
  final store = _MemStorage();
  final driver = _FakeLocalHostDriver();
  final backend = _SpyShaderBackend();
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
    shaderController: TerminalShaderController(backend: backend),
  );
  return (ws: ws, driver: driver, backend: backend, store: store);
}

Future<void> _pumpTransition(WidgetTester tester) async {
  // Bounded frame pumping instead of pumpAndSettle so time-animated shaders
  // (e.g. wallpaper_wave using iTime) can tick live without timing out tests.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _mountShell(
  WidgetTester tester,
  FtermWorkspaceController ws,
) async {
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
  await _pumpTransition(tester);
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

Future<void> _selectTabByTap(WidgetTester tester, String tabId) async {
  await tester.tap(
    find
        .descendant(
          of: find.byKey(ValueKey('fterm-tab-$tabId')),
          matching: find.byType(Text),
        )
        .first,
  );
  await _pumpTransition(tester);
}

Future<void> _openTabMenu(WidgetTester tester, String tabId) async {
  await tester.tap(
    find.byKey(ValueKey('fterm-tab-$tabId')),
    buttons: kSecondaryMouseButton,
  );
  await _pumpTransition(tester);
}

Future<void> _tapScrollable(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await _pumpTransition(tester);
  await tester.tap(finder);
  await _pumpTransition(tester);
}

Future<void> _runPaletteCommand(
  WidgetTester tester,
  FtermWorkspaceController ws, {
  required String query,
  required String itemId,
}) async {
  ws.openCommandPalette(initialInput: '>');
  await _pumpTransition(tester);
  await tester.enterText(
    find.byKey(const ValueKey('palette-input')),
    '>$query',
  );
  await _pumpTransition(tester);
  final itemFinder = find.byKey(ValueKey('palette-item-$itemId'));
  expect(itemFinder, findsOneWidget);
  await _tapScrollable(tester, itemFinder);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('Tab shaders end-to-end integration', () {
    testWidgets(
      'right-click Customize Tab Shaders opens Settings > Shaders > Tab Shaders, saves wallpaper_wave rule, promotes clicked tab, and auto-reveals 0.5 opacity without lowering sibling or global opacity',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, backend: _, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        await ws.openLocalShellTab();
        await ws.openLocalShellTab();
        driver.hosts[0].port.emitTitle('prod-api');
        driver.hosts[1].port.emitTitle('docs');
        ws.selectTab(0);

        final tab0 = ws.tabs[0];
        final tab1 = ws.tabs[1];
        final pane0Id = tab0.splitTree.paneIds.single;
        final pane1Id = tab1.splitTree.paneIds.single;

        // Start with Tab 0 manually pinned to crt_lottes so we verify
        // immediate promotion to Auto when saving the new rule.
        ws.pinSingleTabShader(tabIndex: 0, entry: 'crt_lottes');
        expect(ws.backgroundOpacity, equals(1.0));

        await _mountShell(tester, ws);

        // Right-click Tab 0 -> Customize Tab Shaders…
        await _openTabMenu(tester, tab0.tabId);
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-customize-shaders')),
        );

        // Settings opened to .shaders, scrolled shaders-tab-rules into view,
        // and auto-opened the pre-filled Auto-Shader Rule dialog.
        expect(ws.activeOverlay, equals(FtermOverlay.settings));
        expect(ws.lastSettingsSection, equals(FtermSettingsSection.shaders));
        final addRuleButton = find.byKey(
          const ValueKey('settings-tab-shader-rules-add'),
        );
        expect(addRuleButton, findsOneWidget);
        final addRuleRect = tester.getRect(addRuleButton);
        expect(addRuleRect.top, greaterThanOrEqualTo(0.0));
        expect(addRuleRect.bottom, lessThanOrEqualTo(720.0));
        expect(
          find.byKey(const ValueKey('auto-shader-rule-dialog')),
          findsOneWidget,
        );
        final patternField = tester.widget<TextField>(
          find.byKey(const ValueKey('auto-shader-pattern-field')),
        );
        expect(patternField.controller!.text, equals('prod-api'));

        // Deselect pre-filled crt_lottes, select BG wallpaper_wave, and Save.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-crt_lottes')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-bg-wallpaper_wave')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('auto-shader-dialog-save')),
        );

        // Dialog closed, rule added in Settings, and Tab 0 promoted to Auto.
        expect(
          find.byKey(const ValueKey('auto-shader-rule-dialog')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('settings-tab-shader-rule-row-prod-api')),
          findsOneWidget,
        );
        expect(ws.hasActiveManualTabShader(tab0), isFalse);
        expect(ws.isTabAutoShaded(tab0), isTrue);

        // Dismiss Settings overlay and inspect live mounted TerminalSurface.
        ws.dismissOverlay();
        await _pumpTransition(tester);

        final surface0 = _surfaceForPane(tester, pane0Id);
        expect(
          surface0.shaderConfig!.backgroundPasses.map((p) => p.id),
          equals(<String>['background:wallpaper_wave']),
        );
        expect(surface0.shaderConfig!.foregroundPasses, isEmpty);
        expect(
          surface0.backgroundOpacity,
          closeTo(FtermWorkspaceController.autoRevealBackgroundOpacity, 1e-6),
        );
        expect(ws.backgroundOpacity, equals(1.0));

        // Sibling tab retains 1.0 opacity and empty shaders.
        await _selectTabByTap(tester, tab1.tabId);

        final surface1 = _surfaceForPane(tester, pane1Id);
        expect(surface1.shaderConfig!.isEmpty, isTrue);
        expect(surface1.backgroundOpacity, equals(1.0));
        expect(ws.backgroundOpacity, equals(1.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Customize Tab Shaders saving an unchanged rule promotes only the clicked tab via promoteTabId when duplicate tab titles exist',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, backend: _, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        ws.updateTabAutoShaderRules(
          TabAutoShaderRules.empty.withRule(
            TabAutoShaderRule(
              pattern: 'zsh',
              spec: TabShaderSpec(
                backgroundChain: const <String>['wallpaper_wave'],
              ),
            ),
          ),
        );

        await ws.openLocalShellTab();
        await ws.openLocalShellTab();
        driver.hosts[0].port.emitTitle('zsh');
        driver.hosts[1].port.emitTitle('zsh');
        ws.selectTab(0);

        final tab0 = ws.tabs[0];
        final tab1 = ws.tabs[1];
        final pane0Id = tab0.splitTree.paneIds.single;
        final pane1Id = tab1.splitTree.paneIds.single;

        // Both duplicate-title tabs are manually pinned to different shaders.
        ws.pinSingleTabShader(tabIndex: 0, entry: 'crt_lottes');
        ws.pinSingleTabShader(tabIndex: 1, entry: 'retro_phosphor');

        await _mountShell(tester, ws);

        // Right-click Tab 0 -> Customize Tab Shaders… -> Save unchanged rule.
        await _openTabMenu(tester, tab0.tabId);
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-customize-shaders')),
        );
        expect(
          find.byKey(const ValueKey('auto-shader-rule-dialog')),
          findsOneWidget,
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('auto-shader-dialog-save')),
        );

        ws.dismissOverlay();
        await _pumpTransition(tester);

        // Only clicked Tab 0 was promoted via promoteTabId to wallpaper_wave.
        expect(ws.hasActiveManualTabShader(tab0), isFalse);
        expect(ws.isTabAutoShaded(tab0), isTrue);
        final surface0 = _surfaceForPane(tester, pane0Id);
        expect(
          surface0.shaderConfig!.backgroundPasses.map((p) => p.id),
          equals(<String>['background:wallpaper_wave']),
        );
        expect(
          surface0.backgroundOpacity,
          closeTo(FtermWorkspaceController.autoRevealBackgroundOpacity, 1e-6),
        );

        // Duplicate-title sibling Tab 1 keeps its manual pin and 1.0 opacity.
        expect(ws.hasActiveManualTabShader(tab1), isTrue);
        await _selectTabByTap(tester, tab1.tabId);

        final surface1 = _surfaceForPane(tester, pane1Id);
        expect(
          surface1.shaderConfig!.foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:retro_phosphor']),
        );
        expect(surface1.shaderConfig!.backgroundPasses, isEmpty);
        expect(surface1.backgroundOpacity, equals(1.0));
        expect(ws.backgroundOpacity, equals(1.0));
      },
    );

    testWidgets(
      'Command Palette actions pin preset, disable shaders, perform two-step clear, and open Customize Tab Shaders cleanly on the live mounted pane',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, backend: _, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        ws.updatePreferences(
          ws.preferences.copyWith(
            foregroundShaderPaths: const <String>['scanline_overlay'],
          ),
        );
        ws.updateTabAutoShaderRules(
          TabAutoShaderRules.empty.withRule(
            TabAutoShaderRule(
              pattern: 'dev-*',
              spec: TabShaderSpec(
                foregroundChain: const <String>['retro_phosphor'],
              ),
            ),
          ),
        );

        await ws.openLocalShellTab();
        driver.hosts[0].port.emitTitle('dev-shell');
        final pane0Id = ws.tabs.single.splitTree.paneIds.single;

        await _mountShell(tester, ws);

        // Initially auto-matched to retro_phosphor.
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:retro_phosphor']),
        );

        // 1. Pin wallpaper_wave via Command Palette -> live pane updates + 0.5 opacity.
        await _runPaletteCommand(
          tester,
          ws,
          query: 'Pin Tab Shader wallpaper_wave',
          itemId: 'tab.shader.pin.preset.wallpaper_wave',
        );
        final waveSurface = _surfaceForPane(tester, pane0Id);
        expect(
          waveSurface.shaderConfig!.backgroundPasses.map((p) => p.id),
          equals(<String>['background:wallpaper_wave']),
        );
        expect(waveSurface.shaderConfig!.foregroundPasses, isEmpty);
        expect(
          waveSurface.backgroundOpacity,
          closeTo(FtermWorkspaceController.autoRevealBackgroundOpacity, 1e-6),
        );

        // 2. Disable Shaders on Active Tab via Command Palette -> explicit None.
        await _runPaletteCommand(
          tester,
          ws,
          query: 'Disable Shaders on Active Tab',
          itemId: 'tab.shader.none',
        );
        final noneSurface = _surfaceForPane(tester, pane0Id);
        expect(noneSurface.shaderConfig!.enabled, isTrue);
        expect(noneSurface.shaderConfig!.isEmpty, isTrue);
        expect(noneSurface.backgroundOpacity, equals(1.0));

        // 3. Reset Active Tab Shader (step 1) -> reverts manual None to Auto.
        await _runPaletteCommand(
          tester,
          ws,
          query: 'Reset Active Tab Shader',
          itemId: 'tab.shader.clear',
        );
        expect(ws.hasActiveManualTabShader(ws.tabs.single), isFalse);
        expect(ws.isTabAutoShaded(ws.tabs.single), isTrue);
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:retro_phosphor']),
        );

        // 4. Reset Active Tab Shader (step 2) -> suppresses auto back to workspace global.
        await _runPaletteCommand(
          tester,
          ws,
          query: 'Reset Active Tab Shader',
          itemId: 'tab.shader.clear',
        );
        expect(ws.tabs.single.shaderExplicitlyCleared, isTrue);
        expect(ws.isTabAutoShaded(ws.tabs.single), isFalse);
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:scanline_overlay']),
        );

        // 5. Customize Tab Shaders via Command Palette -> opens Settings + dialog.
        await _runPaletteCommand(
          tester,
          ws,
          query: 'Customize Tab Shaders',
          itemId: 'tab.shader.customize',
        );
        expect(ws.activeOverlay, equals(FtermOverlay.settings));
        expect(ws.lastSettingsSection, equals(FtermSettingsSection.shaders));
        expect(
          find.byKey(const ValueKey('auto-shader-rule-dialog')),
          findsOneWidget,
        );
        final patternField = tester.widget<TextField>(
          find.byKey(const ValueKey('auto-shader-pattern-field')),
        );
        expect(patternField.controller!.text, equals('dev-*'));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'two-step clear via tab context menu reverts manual pin to Auto then suppresses auto-shader to Workspace Default',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, backend: _, store: _) = _createWorkspace();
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
        driver.hosts[0].port.emitTitle('prod-db');
        final tab = ws.tabs.single;
        final paneId = tab.splitTree.paneIds.single;

        await _mountShell(tester, ws);

        // Manually pin crt_lottes from the tab context menu via live search + ×.
        await _openTabMenu(tester, tab.tabId);
        await tester.enterText(
          find.byKey(const ValueKey('tab-menu-shader-search')),
          'crt_lottes',
        );
        await _pumpTransition(tester);
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-option-crt_lottes')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-remove-retro_phosphor')),
        );
        expect(ws.hasActiveManualTabShader(tab), isTrue);
        expect(
          _shaderConfigForPane(
            tester,
            paneId,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:crt_lottes']),
        );

        // First clear: tooltip already updated live to Reset to Auto-Shader;
        // clicking Default reverts to Auto.
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data,
          equals('crt_lottes'),
        );
        final firstTooltip = tester.widget<Tooltip>(
          find.ancestor(
            of: find.byKey(const ValueKey('tab-menu-shader-clear')),
            matching: find.byType(Tooltip),
          ),
        );
        expect(firstTooltip.message, equals('Reset to Auto-Shader'));
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-clear')),
        );

        expect(ws.hasActiveManualTabShader(tab), isFalse);
        expect(ws.isTabAutoShaded(tab), isTrue);
        expect(tab.shaderExplicitlyCleared, isFalse);
        expect(
          _shaderConfigForPane(
            tester,
            paneId,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:retro_phosphor']),
        );

        // Second clear: suppresses auto-shader back to Workspace Default.
        await _openTabMenu(tester, tab.tabId);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data,
          equals('retro_phosphor (Auto)'),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-clear')),
        );

        expect(ws.isTabAutoShaded(tab), isFalse);
        expect(tab.shaderExplicitlyCleared, isTrue);
        expect(
          _shaderConfigForPane(
            tester,
            paneId,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:scanline_overlay']),
        );

        await _openTabMenu(tester, tab.tabId);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data,
          equals('Workspace Default'),
        );
      },
    );

    testWidgets(
      'switching tabs preserves compiled shader handles across open tabs without recompile or prune churn, while unmatched rules do not compile at startup',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, :backend, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        ws.updateTabAutoShaderRules(
          TabAutoShaderRules.empty
              .withRule(
                TabAutoShaderRule(
                  pattern: 'alpha-*',
                  spec: TabShaderSpec(
                    foregroundChain: const <String>['crt_lottes'],
                  ),
                ),
              )
              .withRule(
                TabAutoShaderRule(
                  pattern: 'never-matches-*',
                  spec: TabShaderSpec(
                    foregroundChain: const <String>['phosphor_glow'],
                  ),
                ),
              ),
        );

        await ws.openLocalShellTab();
        await ws.openLocalShellTab();
        driver.hosts[0].port.emitTitle('alpha-1');
        driver.hosts[1].port.emitTitle('beta-1');
        ws.selectTab(0);

        final tab0 = ws.tabs[0];
        final tab1 = ws.tabs[1];
        final pane0Id = tab0.splitTree.paneIds.single;
        final pane1Id = tab1.splitTree.paneIds.single;

        await _mountShell(tester, ws);

        // Matched open tab compiled crt_lottes once; unmatched rule never compiled.
        final initialCrtHandle = ws.shaderController.handleForPass(
          'foreground:crt_lottes',
        );
        expect(initialCrtHandle, isNotNull);
        expect(backend.compileCounts['foreground:crt_lottes'], equals(1));
        expect(backend.compileCounts['foreground:phosphor_glow'], isNull);
        expect(
          ws.shaderController.handleForPass('foreground:phosphor_glow'),
          isNull,
        );
        expect(backend.disposedIds, isEmpty);

        // Switch Tab 0 -> Tab 1 -> Tab 0 via cycleTab and tab clicks.
        ws.cycleTab();
        await _pumpTransition(tester);
        expect(ws.activeTabIndex, equals(1));
        expect(_shaderConfigForPane(tester, pane1Id).isEmpty, isTrue);
        expect(
          identical(
            ws.shaderController.handleForPass('foreground:crt_lottes'),
            initialCrtHandle,
          ),
          isTrue,
        );
        expect(backend.compileCounts['foreground:crt_lottes'], equals(1));
        expect(backend.disposedIds, isEmpty);

        ws.cycleTab();
        await _pumpTransition(tester);
        expect(ws.activeTabIndex, equals(0));
        expect(
          _shaderConfigForPane(
            tester,
            pane0Id,
          ).foregroundPasses.map((p) => p.id),
          equals(<String>['foreground:crt_lottes']),
        );
        expect(
          identical(
            ws.shaderController.handleForPass('foreground:crt_lottes'),
            initialCrtHandle,
          ),
          isTrue,
        );
        expect(backend.compileCounts['foreground:crt_lottes'], equals(1));
        expect(backend.disposedIds, isEmpty);

        // Pin wallpaper_wave on Tab 1 and cycle tabs: both handles stay warm.
        ws.pinSingleTabShader(tabIndex: 1, entry: 'wallpaper_wave');
        await _pumpTransition(tester);
        final waveHandle = ws.shaderController.handleForPass(
          'background:wallpaper_wave',
        );
        expect(waveHandle, isNotNull);
        expect(backend.compileCounts['background:wallpaper_wave'], equals(1));

        await _selectTabByTap(tester, tab1.tabId);
        await _selectTabByTap(tester, tab0.tabId);

        expect(
          identical(
            ws.shaderController.handleForPass('foreground:crt_lottes'),
            initialCrtHandle,
          ),
          isTrue,
        );
        expect(
          identical(
            ws.shaderController.handleForPass('background:wallpaper_wave'),
            waveHandle,
          ),
          isTrue,
        );
        expect(backend.compileCounts['foreground:crt_lottes'], equals(1));
        expect(backend.compileCounts['background:wallpaper_wave'], equals(1));
        expect(backend.compileCounts['foreground:phosphor_glow'], isNull);
        expect(backend.disposedIds, isEmpty);
      },
    );

    testWidgets(
      'hybrid split-pane auto-matching renders distinct TerminalShaderConfigs simultaneously without full-tab flicker or handle churn on focus changes',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final (:ws, :driver, :backend, store: _) = _createWorkspace();
        addTearDown(ws.dispose);

        ws.updateTabAutoShaderRules(
          TabAutoShaderRules.empty
              .withRule(
                TabAutoShaderRule(
                  pattern: 'left-*',
                  spec: TabShaderSpec(
                    backgroundChain: const <String>['wallpaper_wave'],
                  ),
                ),
              )
              .withRule(
                TabAutoShaderRule(
                  pattern: 'right-*',
                  spec: TabShaderSpec(
                    foregroundChain: const <String>['retro_phosphor'],
                    backgroundOpacity: 0.82,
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

        driver.hosts[0].port.emitTitle('left-db');
        driver.hosts[1].port.emitTitle('right-app');

        await _mountShell(tester, ws);

        final initialRevision = ws.tabShaderRevision;
        final pane0Element = tester.element(
          find.descendant(
            of: find.byKey(ValueKey('pane-leaf-$pane0Id')),
            matching: find.byType(TerminalSurface),
          ),
        );
        final pane1Element = tester.element(
          find.descendant(
            of: find.byKey(ValueKey('pane-leaf-$pane1Id')),
            matching: find.byType(TerminalSurface),
          ),
        );
        final waveHandle = ws.shaderController.handleForPass(
          'background:wallpaper_wave',
        );
        final phosphorHandle = ws.shaderController.handleForPass(
          'foreground:retro_phosphor',
        );
        expect(waveHandle, isNotNull);
        expect(phosphorHandle, isNotNull);

        void expectDistinctSplitConfigs() {
          final surface0 = _surfaceForPane(tester, pane0Id);
          final surface1 = _surfaceForPane(tester, pane1Id);
          expect(
            surface0.shaderConfig!.backgroundPasses.map((p) => p.id),
            equals(<String>['background:wallpaper_wave']),
          );
          expect(surface0.shaderConfig!.foregroundPasses, isEmpty);
          expect(
            surface0.backgroundOpacity,
            closeTo(FtermWorkspaceController.autoRevealBackgroundOpacity, 1e-6),
          );

          expect(surface1.shaderConfig!.backgroundPasses, isEmpty);
          expect(
            surface1.shaderConfig!.foregroundPasses.map((p) => p.id),
            equals(<String>['foreground:retro_phosphor']),
          );
          expect(surface1.backgroundOpacity, closeTo(0.82, 1e-6));
        }

        expectDistinctSplitConfigs();

        // Switch focus back and forth between the two split panes.
        ws.focusPane(pane0Id);
        await tester.pump();
        expect(ws.focusedPaneId, equals(pane0Id));
        expectDistinctSplitConfigs();

        ws.focusPane(pane1Id);
        await tester.pump();
        expect(ws.focusedPaneId, equals(pane1Id));
        expectDistinctSplitConfigs();

        ws.focusPane(pane0Id);
        await tester.pump();
        expect(ws.focusedPaneId, equals(pane0Id));
        expectDistinctSplitConfigs();

        // Focus changes neither remounted TerminalSurface elements nor churned
        // tabShaderRevision or compiled shader handles.
        expect(ws.tabShaderRevision, equals(initialRevision));
        expect(
          identical(
            tester.element(
              find.descendant(
                of: find.byKey(ValueKey('pane-leaf-$pane0Id')),
                matching: find.byType(TerminalSurface),
              ),
            ),
            pane0Element,
          ),
          isTrue,
        );
        expect(
          identical(
            tester.element(
              find.descendant(
                of: find.byKey(ValueKey('pane-leaf-$pane1Id')),
                matching: find.byType(TerminalSurface),
              ),
            ),
            pane1Element,
          ),
          isTrue,
        );
        expect(
          identical(
            ws.shaderController.handleForPass('background:wallpaper_wave'),
            waveHandle,
          ),
          isTrue,
        );
        expect(
          identical(
            ws.shaderController.handleForPass('foreground:retro_phosphor'),
            phosphorHandle,
          ),
          isTrue,
        );
        expect(backend.compileCounts['background:wallpaper_wave'], equals(1));
        expect(backend.compileCounts['foreground:retro_phosphor'], equals(1));
        expect(backend.disposedIds, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
