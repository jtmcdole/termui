import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_editor/shader_editor_controller.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:fterm/src/workspace/split_tree_model.dart';
import 'package:fterm/src/workspace/tab_shader_rules.dart';
import 'package:fterm/src/workspace/title_pattern_matcher.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_flutter/termui_flutter.dart';
import 'package:termui_pty/termui_pty.dart';

const String _validCustomBgGlsl = '''
// @fterm-stage: bg
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = vec4(0.1, 0.2, 0.4, 1.0);
}
''';

const String _validCustomFgGlsl = '''
// @fterm-stage: fg
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / max(iResolution.xy, vec2(1.0));
  fragColor = texture(iChannel0, uv);
}
''';

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> values = <String, String>{};

  @override
  String? getItem(String key) => values[key];

  @override
  void setItem(String key, String value) => values[key] = value;
}

final class _FakeShaderHandle implements CompiledShaderHandle {
  @override
  final String id;

  @override
  final bool usesPrevFrame;

  bool disposed = false;

  _FakeShaderHandle(this.id, {this.usesPrevFrame = false});

  @override
  void dispose() {
    disposed = true;
  }
}

final class _FakeShaderBackend implements TerminalShaderBackend {
  final List<String> compiledIds = <String>[];
  final List<_FakeShaderHandle> createdHandles = <_FakeShaderHandle>[];
  final Map<String, _FakeShaderHandle> latestHandles =
      <String, _FakeShaderHandle>{};
  final Map<String, List<Completer<void>>> compileGates =
      <String, List<Completer<void>>>{};

  @override
  ShaderBackendKind get kind => ShaderBackendKind.flutterGpu;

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
    compiledIds.add(id);
    final gates = compileGates[id];
    if (gates != null && gates.isNotEmpty) {
      await gates.removeAt(0).future;
    }
    final handle = _FakeShaderHandle(id, usesPrevFrame: usesPrevFrame);
    createdHandles.add(handle);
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

final class _InMemoryShaderProfileStore implements ShaderProfileStore {
  final Map<String, String> shaders;
  final List<String> loadedPaths = <String>[];

  _InMemoryShaderProfileStore([Map<String, String>? initialShaders])
    : shaders = Map<String, String>.of(
        initialShaders ??
            <String, String>{
              'custom_bg.glsl': _validCustomBgGlsl,
              'custom_fg.glsl': _validCustomFgGlsl,
              'slow_tab.glsl': _validCustomFgGlsl,
            },
      );

  @override
  String? get shadersDirectoryPath => '/tmp/fterm/shaders';

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<List<String>> listShaderFiles() async =>
      List<String>.unmodifiable(shaders.keys.toList()..sort());

  @override
  Future<String> loadShaderSource(String path) async {
    loadedPaths.add(path);
    final source = shaders[path];
    if (source == null) {
      throw ShaderAssetException('Shader not found', pathOrKey: path);
    }
    return source;
  }

  @override
  Future<void> saveShaderSource(String name, String source) async {
    shaders[name] = source;
  }

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) async => Uint8List(0);

  @override
  Future<void> saveWallpaperBytes(String key, Uint8List bytes) async {}

  @override
  Stream<ShaderDirectoryChange> watchShaderDirectory() =>
      const Stream<ShaderDirectoryChange>.empty();

  @override
  void dispose() {}
}

final class _TestLocalPort implements TerminalPort {
  final VirtualTerminal vt;
  final Set<void Function()> _listeners = <void Function()>{};
  final Set<void Function(String)> _titleListeners = <void Function(String)>{};
  final Set<void Function()> _bellListeners = <void Function()>{};
  final Set<void Function(TerminalAudioEvent)> _audioListeners =
      <void Function(TerminalAudioEvent)>{};
  final Set<void Function(TerminalShaderApcEvent)> _shaderListeners =
      <void Function(TerminalShaderApcEvent)>{};
  final Set<void Function(String, String)> _clipboardListeners =
      <void Function(String, String)>{};
  final Completer<int> _exitCode = Completer<int>();
  String _title;
  final String? _cwd;
  int _renderRevision = 0;

  _TestLocalPort({
    String initialTitle = '',
    String? workingDirectory = '/tmp',
    int cols = 40,
    int rows = 12,
  }) : _title = initialTitle,
       _cwd = workingDirectory,
       vt = VirtualTerminal(width: cols, height: rows) {
    vt.onShaderEvent = (event) {
      for (final fn in [..._shaderListeners]) {
        fn(event);
      }
    };
  }

  void emitTitle(String title) {
    _title = title;
    for (final fn in [..._titleListeners]) {
      fn(title);
    }
  }

  void feed(String text) {
    vt.write(utf8.encode(text));
    _renderRevision += 1;
    for (final fn in [..._listeners]) {
      fn();
    }
  }

  @override
  String get id => 'test-vt-port';

  @override
  tui.Buffer get buffer => vt.buffer;

  @override
  int get cols => vt.width;

  @override
  int get rows => vt.height;

  @override
  (int cols, int rows) get activePtySize => (vt.width, vt.height);

  @override
  CursorStateData get cursor =>
      CursorStateData(x: vt.cursorX, y: vt.cursorY, visible: vt.cursorVisible);

  @override
  TerminalPortModes get modes =>
      TerminalPortModes(altScreen: vt.isUsingAlternateScreen);

  @override
  ScrollbackWindowData get scrollbackWindow =>
      const (clearSeq: 0, oldestLine: 0, totalLines: 0);

  @override
  int get renderRevision => _renderRevision;

  @override
  int get fullSyncRevision => 0;

  @override
  List<DirtyCellSpan> get dirtySpans => const <DirtyCellSpan>[];

  @override
  String get windowTitle => _title;

  @override
  String? get workingDirectory => _cwd;

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void addListener(void Function() listener) => _listeners.add(listener);

  @override
  void removeListener(void Function() listener) => _listeners.remove(listener);

  @override
  void addTitleListener(void Function(String title) listener) =>
      _titleListeners.add(listener);

  @override
  void removeTitleListener(void Function(String title) listener) =>
      _titleListeners.remove(listener);

  @override
  void addBellListener(void Function() listener) =>
      _bellListeners.add(listener);

  @override
  void removeBellListener(void Function() listener) =>
      _bellListeners.remove(listener);

  @override
  void addAudioListener(void Function(TerminalAudioEvent event) listener) =>
      _audioListeners.add(listener);

  @override
  void removeAudioListener(void Function(TerminalAudioEvent event) listener) =>
      _audioListeners.remove(listener);

  @override
  void addShaderListener(
    void Function(TerminalShaderApcEvent event) listener,
  ) => _shaderListeners.add(listener);

  @override
  void removeShaderListener(
    void Function(TerminalShaderApcEvent event) listener,
  ) => _shaderListeners.remove(listener);

  @override
  void setShaderCapabilities(TerminalShaderCapabilities capabilities) =>
      vt.setShaderCapabilities(capabilities);

  @override
  void addClipboardListener(
    void Function(String selection, String text) listener,
  ) => _clipboardListeners.add(listener);

  @override
  void removeClipboardListener(
    void Function(String selection, String text) listener,
  ) => _clipboardListeners.remove(listener);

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
  final _TestLocalPort port;

  final StreamController<LocalShareSnapshot> _shareCtrl =
      StreamController<LocalShareSnapshot>.broadcast();

  _FakeLocalPaneHost(this.id, this.port);

  @override
  Future<int> get exitCode => port.exitCode;

  @override
  LocalShareSnapshot get shareSnapshot => LocalShareSnapshot.unshared;

  @override
  Stream<LocalShareSnapshot> get shareUpdates => _shareCtrl.stream;

  @override
  void setColorScheme(tui.TerminalBrightness brightness) {}

  @override
  bool isLiveRowWrapped(int row) => false;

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
  Future<void> dispose() async {
    await port.dispose();
    await _shareCtrl.close();
  }
}

final class _FakeLocalHostDriver implements LocalHostDriver {
  @override
  final bool isSupported;

  final List<_TestLocalPort> ports = <_TestLocalPort>[];
  String nextInitialTitle = '';
  String? nextWorkingDirectory = '/tmp';
  int _counter = 0;

  _FakeLocalHostDriver({this.isSupported = true});

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    final port = _TestLocalPort(
      initialTitle: nextInitialTitle,
      workingDirectory: config.workingDirectory ?? nextWorkingDirectory,
    );
    ports.add(port);
    return _FakeLocalPaneHost('local-${++_counter}', port);
  }

  @override
  Future<void> dispose() async {}
}

final class _LoopbackRelayPair {
  final StreamChannelController<Uint8List> controller =
      StreamChannelController<Uint8List>();
  bool _opened = false;

  Future<StreamChannel<Uint8List>> openClientChannel() async {
    _opened = true;
    return controller.local;
  }

  void deliver(CastMessage message) {
    controller.foreign.sink.add(BufferFrameCodec.encode(message));
  }

  Future<void> close() async {
    if (_opened) {
      await controller.foreign.sink.close();
    }
  }
}

({
  FtermWorkspaceController ws,
  _FakeLocalHostDriver driver,
  _MemorySettingsStorage storage,
  _FakeShaderBackend backend,
  _InMemoryShaderProfileStore store,
  _LoopbackRelayPair relay,
})
_createWorkspace({
  _MemorySettingsStorage? storage,
  bool isDesktop = true,
  Map<String, String>? customShaders,
}) {
  final memStorage = storage ?? _MemorySettingsStorage();
  final driver = _FakeLocalHostDriver(isSupported: isDesktop);
  final relay = _LoopbackRelayPair();
  final backend = _FakeShaderBackend();
  final store = _InMemoryShaderProfileStore(customShaders);
  final transport = WsClientTransport(
    serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
    token: 'test-token',
    channelFactory: relay.openClientChannel,
  );
  final repo = CastClientRepository(
    transport: transport,
    enableReconnect: false,
  );
  final ws = FtermWorkspaceController(
    launchConfig: CastLaunchConfig(
      serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
      token: 'test-token',
      promptForConnection: false,
    ),
    repository: repo,
    localHostDriver: driver,
    audioController: FtermAudioController(
      initialMuted: true,
      requireUserGesture: true,
    ),
    storage: memStorage,
    resizeDebounce: Duration.zero,
    shaderController: TerminalShaderController(
      backend: backend,
      backendFactory: (_) => backend,
    ),
    shaderProfileStore: store,
  );
  return (
    ws: ws,
    driver: driver,
    storage: memStorage,
    backend: backend,
    store: store,
    relay: relay,
  );
}

Future<void> _settleAsync() => pumpEventQueue();

void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  group('Hybrid split-pane shader resolution, pinnedTitle, and manual pins', () {
    test('split panes match distinct auto-shader rules independently and report Mixed (Auto), while pinnedTitle overrides across splits', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;

      final prodSpec = TabShaderSpec(foregroundChain: ['retro_phosphor']);
      final stageSpec = TabShaderSpec(
        backgroundChain: ['wallpaper_wave'],
        backgroundOpacity: 0.7,
      );
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty
            .withRule(TabAutoShaderRule(pattern: 'prod-*', spec: prodSpec))
            .withRule(TabAutoShaderRule(pattern: 'staging-*', spec: stageSpec)),
      );

      await ws.openLocalShellTab();
      final tab = ws.tabs.single;
      final leftPaneId = tab.splitTree.focusedPaneId;
      final rightPaneId = (await ws.splitFocusedPane(SplitAxis.horizontal))!;
      final leftPane = ws.paneById(leftPaneId)!;
      final rightPane = ws.paneById(rightPaneId)!;
      final leftPort = env.driver.ports[0];
      final rightPort = env.driver.ports[1];

      // Initially unmatched -> workspace default.
      expect(
        ws.resolvePaneShaderState(tab, leftPane).source,
        TabShaderSource.workspaceDefault,
      );
      expect(ws.resolveTabShaderLabel(tab), isNull);
      expect(ws.isTabAutoShaded(tab), isFalse);
      expect(ws.hasMatchingAutoShaderRule(tab), isFalse);

      leftPort.emitTitle('prod-db');
      await _settleAsync();

      // Left pane matches prod-*, right pane remains workspace default -> Mixed (Auto).
      final leftState = ws.resolvePaneShaderState(tab, leftPane);
      expect(leftState.source, TabShaderSource.autoRule);
      expect(leftState.spec, equals(prodSpec));
      expect(leftState.matchedPattern, equals('prod-*'));
      expect(
        ws.resolvePaneShaderState(tab, rightPane).source,
        TabShaderSource.workspaceDefault,
      );
      expect(ws.isTabAutoShaded(tab), isTrue);
      expect(ws.hasMatchingAutoShaderRule(tab), isTrue);
      expect(ws.resolveTabShaderLabel(tab), equals('Mixed (Auto)'));

      // Right pane matches staging-* -> distinct shaders & opacities per split.
      rightPort.emitTitle('staging-api');
      await _settleAsync();
      final leftConfig = ws.resolvePaneUserShaderConfig(tab, leftPane);
      final rightConfig = ws.resolvePaneUserShaderConfig(tab, rightPane);
      expect(
        leftConfig.foregroundPasses.map((p) => p.preset),
        equals([TerminalShaderPreset.retroPhosphor]),
      );
      expect(leftConfig.backgroundPasses, isEmpty);
      expect(
        rightConfig.backgroundPasses.map((p) => p.preset),
        equals([TerminalShaderPreset.wallpaperWave]),
      );
      expect(
        ws.resolvePaneUserShaderConfig(tab, leftPane).backgroundOpacity,
        equals(1.0),
      );
      expect(
        ws.resolvePaneUserShaderConfig(tab, rightPane).backgroundOpacity,
        closeTo(0.7, 1e-6),
      );
      expect(ws.resolveTabShaderLabel(tab), equals('Mixed (Auto)'));

      // Both panes matching the same rule -> uniform `<name> (Auto)` label.
      rightPort.emitTitle('prod-api');
      expect(ws.resolveTabShaderLabel(tab), equals('retro_phosphor (Auto)'));

      // Setting tab.pinnedTitle overrides per-pane auto-matching across all splits.
      rightPort.emitTitle('unrelated');
      ws.renameTab(tabIndex: 0, title: 'staging-cluster');
      expect(ws.resolvePaneShaderState(tab, leftPane).spec, equals(stageSpec));
      expect(ws.resolvePaneShaderState(tab, rightPane).spec, equals(stageSpec));
      expect(ws.resolveTabShaderLabel(tab), equals('wallpaper_wave (Auto)'));

      // Clearing pinnedTitle restores per-pane evaluation.
      ws.renameTab(tabIndex: 0, title: '', clearPin: true);
      expect(ws.resolvePaneShaderState(tab, leftPane).spec, equals(prodSpec));
      expect(
        ws.resolvePaneShaderState(tab, rightPane).source,
        TabShaderSource.workspaceDefault,
      );
      expect(ws.resolveTabShaderLabel(tab), equals('Mixed (Auto)'));
    });

    test('manual tab pins override splits & global chains, pinSingleTabShader routes via shaderStageHint, and explicit None preserves enabled for ShaderEditorPane solo preview', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      await ws.refreshCustomShaders();
      await ws.setForegroundShaderChain(['crt_lottes']);
      await ws.openLocalShellTab();
      final tab = ws.tabs.single;
      final pane0 = ws.focusedPane!;
      final pane1Id = (await ws.splitFocusedPane(SplitAxis.horizontal))!;
      final pane1 = ws.paneById(pane1Id)!;

      // pinSingleTabShader routes wallpaper_wave to BG and custom_bg.glsl via @fterm-stage: bg.
      ws.pinSingleTabShader(tabIndex: 0, entry: 'wallpaper_wave');
      expect(ws.hasActiveManualTabShader(tab), isTrue);
      expect(ws.isTabAutoShaded(tab), isFalse);
      expect(ws.resolveTabShaderLabel(tab), equals('wallpaper_wave'));
      expect(
        ws
            .resolvePaneUserShaderConfig(tab, pane0)
            .backgroundPasses
            .single
            .preset,
        equals(TerminalShaderPreset.wallpaperWave),
      );
      expect(
        ws.resolvePaneUserShaderConfig(tab, pane0).foregroundPasses,
        isEmpty,
      );
      expect(
        ws
            .resolvePaneUserShaderConfig(tab, pane1)
            .backgroundPasses
            .single
            .preset,
        equals(TerminalShaderPreset.wallpaperWave),
      );

      ws.pinSingleTabShader(tabIndex: 0, entry: 'custom_bg.glsl');
      expect(tab.pinnedShader?.backgroundChain, equals(['custom_bg.glsl']));
      expect(tab.pinnedShader?.foregroundChain, isEmpty);
      expect(ws.resolveTabShaderLabel(tab), equals('custom_bg.glsl'));

      ws.pinSingleTabShader(tabIndex: 0, entry: 'custom_fg.glsl');
      expect(tab.pinnedShader?.backgroundChain, isEmpty);
      expect(tab.pinnedShader?.foregroundChain, equals(['custom_fg.glsl']));

      // Multi-pass pin label shows `+N`.
      ws.setTabShader(
        tabIndex: 0,
        spec: TabShaderSpec(
          backgroundChain: ['wallpaper_wave'],
          foregroundChain: ['crt_lottes', 'scanline_overlay'],
        ),
      );
      expect(ws.resolveTabShaderLabel(tab), equals('wallpaper_wave +2'));

      // pinSingleTabShader('none') delegates cleanly to disableTabShader.
      ws.pinSingleTabShader(tabIndex: 0, entry: 'none');
      expect(
        ws.resolvePaneShaderState(tab, pane0).source,
        TabShaderSource.pinnedNone,
      );
      expect(ws.resolveTabShaderLabel(tab), equals('None'));

      // Explicit None disables global chains while keeping enabled: true.
      ws.disableTabShader(tabIndex: 0);
      final noneState = ws.resolvePaneShaderState(tab, pane0);
      expect(noneState.source, TabShaderSource.pinnedNone);
      expect(noneState.spec, equals(TabShaderSpec.none));
      expect(ws.resolveTabShaderLabel(tab), equals('None'));
      final paneNoneConfig = ws.resolvePaneUserShaderConfig(tab, pane0);
      expect(paneNoneConfig.enabled, isTrue);
      expect(paneNoneConfig.backgroundPasses, isEmpty);
      expect(paneNoneConfig.foregroundPasses, isEmpty);

      // Open a ShaderEditorPane tab, pin None on it, and verify solo preview still works!
      await ws.openShaderEditorTab();
      final editorTab = ws.tabs[1];
      final editorPane = ws.focusedEditorPane!;
      editorPane.controller.setPreviewMode(ShaderEditorPreviewMode.foreground);
      ws.disableTabShader(tabIndex: 1);

      final tabBase = ws.resolveTabBaseShaderConfig(editorTab);
      expect(tabBase.enabled, isTrue);
      expect(tabBase.backgroundPasses, isEmpty);
      expect(tabBase.foregroundPasses, isEmpty);

      final soloPreview = editorPane.resolvePreviewShaderConfig(tabBase);
      expect(soloPreview.enabled, isTrue);
      expect(soloPreview.foregroundPasses.length, equals(1));
      expect(
        soloPreview.foregroundPasses.single.id,
        equals(editorPane.previewPassId),
      );

      // blendWithWorkspace blends cleanly against empty passes when pinned None.
      editorPane.controller.setChainComposition(
        ShaderEditorChainComposition.blendWithWorkspace,
      );
      final blendPreview = editorPane.resolvePreviewShaderConfig(tabBase);
      expect(blendPreview.enabled, isTrue);
      expect(blendPreview.foregroundPasses.length, equals(1));

      // Editor-only tab auto-shader rule evaluation & #671 promotion (Live & On Open).
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(
            pattern: 'shader_*.glsl',
            spec: TabShaderSpec(foregroundChain: ['retro_phosphor']),
          ),
        ),
      );
      expect(ws.hasMatchingAutoShaderRule(editorTab), isTrue);
      // Newly added matching rule promoted editorTab out of pinned None automatically.
      expect(editorTab.pinnedShader, isNull);
      expect(ws.isTabAutoShaded(editorTab), isTrue);
      expect(
        ws.resolveTabShaderLabel(editorTab),
        equals('retro_phosphor (Auto)'),
      );
      expect(
        ws.resolveTabBaseShaderConfig(editorTab).foregroundPasses.single.preset,
        equals(TerminalShaderPreset.retroPhosphor),
      );

      ws.setTabAutoShaderMode(.onOpen);
      await ws.openShaderEditorTab();
      final editorTab2 = ws.tabs[2];
      expect(ws.isTabAutoShaded(editorTab2), isTrue);
      expect(
        ws.resolveTabShaderLabel(editorTab2),
        equals('retro_phosphor (Auto)'),
      );

      // Auto-shader rule targeting TabShaderSpec.none labels as 'None (Auto)'.
      ws.setTabAutoShaderMode(.live);
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          const TabAutoShaderRule(
            pattern: 'shader_*.glsl',
            spec: TabShaderSpec.none,
          ),
        ),
      );
      expect(ws.resolveTabShaderLabel(editorTab), equals('None (Auto)'));
    });
  });

  group('Two-step clearTabShader & #671 reconciliation invariants', () {
    test('clearTabShader unpins manual pin (including pinned None) back to matching rule, suppresses auto on second clear, and is silent no-op on third', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      await ws.setForegroundShaderChain(['crt_lottes']);
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(
            pattern: 'cocoon-*',
            spec: TabShaderSpec(foregroundChain: ['retro_phosphor']),
          ),
        ),
      );

      await ws.openLocalShellTab();
      final tab = ws.tabs.single;
      final pane = ws.focusedPane!;
      final port = env.driver.ports.single;

      // 1. Clear manual pin when NO rule matches -> does NOT suppress future rules.
      ws.pinSingleTabShader(tabIndex: 0, entry: 'scanline_overlay');
      ws.clearTabShader(tabIndex: 0);
      expect(tab.pinnedShader, isNull);
      expect(tab.shaderExplicitlyCleared, isFalse);

      // Title later matches cocoon-* -> adopts retro_phosphor.
      port.emitTitle('cocoon-1');
      expect(
        ws.resolvePaneShaderState(tab, pane).source,
        TabShaderSource.autoRule,
      );
      expect(
        ws
            .resolvePaneUserShaderConfig(tab, pane)
            .foregroundPasses
            .single
            .preset,
        equals(TerminalShaderPreset.retroPhosphor),
      );

      // 2. Manual pin (explicit None) on matching tab -> first clear falls back to auto-rule!
      ws.disableTabShader(tabIndex: 0);
      expect(
        ws.resolvePaneShaderState(tab, pane).source,
        TabShaderSource.pinnedNone,
      );
      ws.clearTabShader(tabIndex: 0);
      expect(tab.pinnedShader, isNull);
      expect(tab.shaderExplicitlyCleared, isFalse);
      expect(
        ws.resolvePaneShaderState(tab, pane).source,
        TabShaderSource.autoRule,
      );
      expect(
        ws
            .resolvePaneUserShaderConfig(tab, pane)
            .foregroundPasses
            .single
            .preset,
        equals(TerminalShaderPreset.retroPhosphor),
      );

      // 3. Second clear suppresses auto-rule and falls back to workspace global (crt_lottes).
      var chromeEvents = 0;
      void onChrome() => chromeEvents += 1;
      ws.chromeNotifier.addListener(onChrome);
      addTearDown(() => ws.chromeNotifier.removeListener(onChrome));

      ws.clearTabShader(tabIndex: 0);
      expect(tab.shaderExplicitlyCleared, isTrue);
      expect(
        ws.resolvePaneShaderState(tab, pane).source,
        TabShaderSource.autoSuppressed,
      );
      expect(ws.resolveTabShaderLabel(tab), isNull);
      expect(
        ws
            .resolvePaneUserShaderConfig(tab, pane)
            .foregroundPasses
            .single
            .preset,
        equals(TerminalShaderPreset.crtLottes),
      );
      final eventsAfterSecondClear = chromeEvents;

      // 4. Third clear is a strict silent no-op.
      ws.clearTabShader(tabIndex: 0);
      expect(chromeEvents, equals(eventsAfterSecondClear));
      expect(tab.shaderExplicitlyCleared, isTrue);

      // 5. Renaming resets suppression and re-evaluates rules.
      ws.renameTab(tabIndex: 0, title: 'cocoon-renamed');
      expect(tab.shaderExplicitlyCleared, isFalse);
      expect(
        ws.resolvePaneShaderState(tab, pane).source,
        TabShaderSource.autoRule,
      );
    });

    test('renameTab adopts matching rule on pinned tab while keeping pin on non-matching rename (Live & On Open)', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();

      final ruleSpec = TabShaderSpec(foregroundChain: ['retro_phosphor']);
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(pattern: 'cocoon-*', spec: ruleSpec),
        ),
      );

      // Live mode.
      ws.pinSingleTabShader(tabIndex: 0, entry: 'crt_lottes');
      ws.renameTab(tabIndex: 0, title: 'notes');
      expect(ws.tabs[0].pinnedShader, isNotNull);
      expect(ws.resolveTabShaderLabel(ws.tabs[0]), equals('crt_lottes'));

      ws.renameTab(tabIndex: 0, title: 'cocoon-1');
      expect(ws.tabs[0].pinnedShader, isNull);
      expect(
        ws.resolveTabShaderLabel(ws.tabs[0]),
        equals('retro_phosphor (Auto)'),
      );

      // On Open mode.
      ws.setTabAutoShaderMode(.onOpen);
      ws.pinSingleTabShader(tabIndex: 1, entry: 'crt_lottes');
      ws.renameTab(tabIndex: 1, title: 'cocoon-2');
      expect(ws.tabs[1].pinnedShader, isNull);
      expect(
        ws
            .resolvePaneShaderState(
              ws.tabs[1],
              ws.paneById(ws.tabs[1].splitTree.focusedPaneId)!,
            )
            .spec,
        equals(ruleSpec),
      );
    });

    test('updateTabAutoShaderRules enforces #671 invariants: promoteTabId duplicate-title scoping, higher-priority unchanged protection, retarget safety, and drifted onOpen latch preservation', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();
      await ws.openLocalShellTab();

      final prodSpec = TabShaderSpec(foregroundChain: ['retro_phosphor']);
      final fallbackSpec = TabShaderSpec(foregroundChain: ['scanline_overlay']);
      final cocoonSpec = TabShaderSpec(foregroundChain: ['cursor_glow']);
      final pinSpec = TabShaderSpec(foregroundChain: ['crt_lottes']);

      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty
            .withRule(TabAutoShaderRule(pattern: 'prod-*', spec: prodSpec))
            .withRule(TabAutoShaderRule(pattern: 'cocoon-*', spec: cocoonSpec)),
      );

      // Tab 0 & Tab 1 share identical title 'prod-web' and are both manually pinned.
      env.driver.ports[0].emitTitle('prod-web');
      env.driver.ports[1].emitTitle('prod-web');
      ws.setTabShader(tabIndex: 0, spec: pinSpec);
      ws.setTabShader(tabIndex: 1, spec: pinSpec);

      // Appending lower-priority fallback `*` must NOT unpin Tab 0 or Tab 1.
      ws.updateTabAutoShaderRules(
        ws.tabAutoShaderRules.withRule(
          TabAutoShaderRule(pattern: '*', spec: fallbackSpec),
        ),
      );
      expect(ws.tabs[0].pinnedShader, equals(pinSpec));
      expect(ws.tabs[1].pinnedShader, equals(pinSpec));

      // Saving unchanged rules with promoteTabId = Tab 1 promotes ONLY Tab 1!
      ws.updateTabAutoShaderRules(
        ws.tabAutoShaderRules,
        promoteTabId: ws.tabs[1].tabId,
      );
      expect(ws.tabs[0].pinnedShader, equals(pinSpec));
      expect(ws.tabs[1].pinnedShader, isNull);
      expect(
        ws.resolveTabShaderLabel(ws.tabs[1]),
        equals('retro_phosphor (Auto)'),
      );

      // Retargeting prod-* -> staging-* with promoteTabId = Tab 0 must NOT
      // unpin Tab 0 into the untouched `*` fallback rule!
      ws.updateTabAutoShaderRules(
        ws.tabAutoShaderRules.withRule(
          TabAutoShaderRule(pattern: 'staging-*', spec: prodSpec),
          replacePattern: 'prod-*',
        ),
        promoteTabId: ws.tabs[0].tabId,
      );
      expect(ws.tabs[0].pinnedShader, equals(pinSpec));

      // Drifted onOpen latch on Tab 2 stays intact when promoting Tab 0 via unchanged rule.
      env.driver.ports[2].emitTitle('cocoon-1');
      ws.setTabAutoShaderMode(.onOpen);
      final pane2 = ws.paneById(ws.tabs[2].splitTree.focusedPaneId)!;
      expect(
        ws.resolvePaneShaderState(ws.tabs[2], pane2).spec,
        equals(cocoonSpec),
      );
      // Live title drifts to unrelated 'vim' -> latch holds cocoonSpec.
      env.driver.ports[2].emitTitle('vim');
      expect(
        ws.resolvePaneShaderState(ws.tabs[2], pane2).spec,
        equals(cocoonSpec),
      );

      // Now save unchanged rules with promoteTabId = Tab 0 (whose governing rule is now `*`).
      ws.updateTabAutoShaderRules(
        ws.tabAutoShaderRules,
        promoteTabId: ws.tabs[0].tabId,
      );
      expect(ws.tabs[0].pinnedShader, isNull);
      expect(
        ws
            .resolvePaneShaderState(
              ws.tabs[0],
              ws.paneById(ws.tabs[0].splitTree.focusedPaneId)!,
            )
            .spec,
        equals(fallbackSpec),
      );
      // Tab 2's drifted onOpen latch is preserved!
      expect(
        ws.resolvePaneShaderState(ws.tabs[2], pane2).spec,
        equals(cocoonSpec),
      );

      // Two-step clearTabShader in onOpen mode: manual pin -> latched rule -> suppressed -> no-op.
      ws.setTabShader(tabIndex: 0, spec: pinSpec);
      ws.clearTabShader(tabIndex: 0);
      expect(ws.tabs[0].pinnedShader, isNull);
      expect(ws.tabs[0].shaderExplicitlyCleared, isFalse);
      expect(
        ws
            .resolvePaneShaderState(
              ws.tabs[0],
              ws.paneById(ws.tabs[0].splitTree.focusedPaneId)!,
            )
            .spec,
        equals(fallbackSpec),
      );
      ws.clearTabShader(tabIndex: 0);
      expect(ws.tabs[0].shaderExplicitlyCleared, isTrue);
      expect(
        ws
            .resolvePaneShaderState(
              ws.tabs[0],
              ws.paneById(ws.tabs[0].splitTree.focusedPaneId)!,
            )
            .source,
        TabShaderSource.autoSuppressed,
      );
    });
  });

  group('Per-pane background opacity & autoRevealBackgroundOpacity fallback', () {
    test('auto-reveals 0.5 opacity only on BG-shaded panes when global opacity is 1.0, honors explicit override, and respects global < 1.0', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      expect(ws.backgroundOpacity, equals(1.0));

      await ws.openLocalShellTab();
      await ws.openLocalShellTab();
      final tab0 = ws.tabs[0];
      final tab1 = ws.tabs[1];
      final pane0 = ws.paneById(tab0.splitTree.focusedPaneId)!;
      final pane1 = ws.paneById(tab1.splitTree.focusedPaneId)!;

      // Pin wallpaper_wave without explicit opacity on Tab 0.
      ws.pinSingleTabShader(tabIndex: 0, entry: 'wallpaper_wave');
      expect(
        ws.resolvePaneUserShaderConfig(tab0, pane0).backgroundOpacity,
        closeTo(FtermWorkspaceController.autoRevealBackgroundOpacity, 1e-6),
      );
      expect(
        ws.resolvePaneUserShaderConfig(tab0, pane0).backgroundOpacity,
        closeTo(0.5, 1e-6),
      );
      // Global preference & sibling Tab 1 remain 1.0!
      expect(ws.backgroundOpacity, equals(1.0));
      expect(
        ws.resolvePaneUserShaderConfig(tab1, pane1).backgroundOpacity,
        equals(1.0),
      );

      // Explicit spec backgroundOpacity overrides autoRevealBackgroundOpacity.
      ws.setTabShader(
        tabIndex: 0,
        spec: TabShaderSpec(
          backgroundChain: ['wallpaper_wave'],
          backgroundOpacity: 0.82,
        ),
      );
      expect(
        ws.resolvePaneUserShaderConfig(tab0, pane0).backgroundOpacity,
        closeTo(0.82, 1e-6),
      );

      // FG-only pin keeps global 1.0.
      ws.pinSingleTabShader(tabIndex: 0, entry: 'crt_lottes');
      expect(
        ws.resolvePaneUserShaderConfig(tab0, pane0).backgroundOpacity,
        equals(1.0),
      );

      // When global backgroundOpacity < 1.0 and spec omits opacity, use global.
      ws.setBackgroundOpacity(0.72);
      ws.pinSingleTabShader(tabIndex: 0, entry: 'wallpaper_wave');
      expect(
        ws.resolvePaneUserShaderConfig(tab0, pane0).backgroundOpacity,
        closeTo(0.72, 1e-6),
      );

      // Unpinned pane inheriting global BG shader respects explicit global
      // backgroundOpacity == 1.0 without snapping back down to 0.5.
      await ws.setBackgroundShaderChain(['wallpaper_wave']);
      ws.setBackgroundOpacity(1.0);
      expect(
        ws.resolvePaneUserShaderConfig(tab1, pane1).backgroundOpacity,
        equals(1.0),
      );
    });
  });

  group('Shader sync deduplication, unmatched-rule laziness, watchdog quarantine & CLI policy refresh', () {
    test('does not compile unmatched rules at startup, deduplicates shared pass IDs across global & open tabs, retains handles across tab switches, and prunes on tab close', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;

      // Add unmatched rule: must NOT trigger shader compilation!
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(
            pattern: 'never-matches-*',
            spec: TabShaderSpec(foregroundChain: ['retro_phosphor']),
          ),
        ),
      );
      await ws.openLocalShellTab();
      await _settleAsync();
      expect(env.backend.compiledIds, isEmpty);

      // Pin crt_lottes on Tab 0 -> compiles foreground:crt_lottes once.
      ws.pinSingleTabShader(tabIndex: 0, entry: 'crt_lottes');
      await _settleAsync();
      expect(
        env.backend.compiledIds
            .where((id) => id == 'foreground:crt_lottes')
            .length,
        equals(1),
      );
      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        equals(['foreground:crt_lottes']),
      );

      // Open Tab 1 (no shader) and switch to it -> handle stays warm & not disposed.
      await ws.openLocalShellTab();
      ws.selectTab(1);
      await _settleAsync();
      expect(env.backend.createdHandles.length, equals(1));
      expect(env.backend.createdHandles.single.disposed, isFalse);
      expect(
        env.backend.latestHandles['foreground:crt_lottes']?.disposed,
        isFalse,
      );

      // Pin crt_lottes on Tab 1 AND globally -> deduplicated to a single pass!
      ws.pinSingleTabShader(tabIndex: 1, entry: 'crt_lottes');
      await ws.setForegroundShaderChain(['crt_lottes']);
      await _settleAsync();
      expect(
        ws.shaderController.activeConfig.foregroundPasses
            .where((p) => p.id == 'foreground:crt_lottes')
            .length,
        equals(1),
      );
      expect(
        env.backend.compiledIds
            .where((id) => id == 'foreground:crt_lottes')
            .length,
        equals(1),
      );

      // Clear global chain and close both tabs -> handle pruned & disposed!
      await ws.setForegroundShaderChain(const <String>[]);
      await ws.closeTab(1);
      await ws.closeTab(0);
      await _settleAsync();
      expect(ws.shaderController.activeConfig.foregroundPasses, isEmpty);
      expect(
        env.backend.latestHandles['foreground:crt_lottes']?.disposed,
        isTrue,
      );
    });

    test('GPU watchdog quarantine on a tab custom shader triggers Emergency Stop, while CLI custom shaders isolate per-pane', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      ws.setLocalCliShaderPolicy(CliShaderPolicy.allowLocalCustomGlsl);
      await ws.openLocalShellTab();
      final pane = ws.focusedPane!;
      final port = env.driver.ports.single;

      // Global shaders are empty; pin custom slow_tab.glsl on Tab 0.
      ws.pinSingleTabShader(tabIndex: 0, entry: 'slow_tab.glsl');
      await _settleAsync();
      expect(ws.shadersEmergencyStopped, isFalse);

      // Trip pane watchdog on the tab's custom shader pass ID (matching how
      // TerminalShaderHost registers active user custom passes on the watchdog).
      const tabPassId = 'foreground:slow_tab.glsl';
      pane.gpuFrameWatchdog.setActiveCustomShaders(const <String>{tabPassId});
      final slowFrames =
          pane.gpuFrameWatchdog.warmupFramesRemainingFor(tabPassId) + 3;
      for (var i = 0; i < slowFrames; i++) {
        pane.gpuFrameWatchdog.recordShaderFrameDuration(
          tabPassId,
          const Duration(milliseconds: 50),
        );
      }
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.isShaderEmergencyStopAutoRecoverable, isTrue);

      // Emergency Stop disables resolved pane and tab base configs without mutating pin.
      expect(
        ws.resolvePaneUserShaderConfig(ws.tabs.single, pane).enabled,
        isFalse,
      );
      expect(ws.resolveTabBaseShaderConfig(ws.tabs.single).enabled, isFalse);
      expect(
        ws.tabs.single.pinnedShader?.foregroundChain,
        equals(['slow_tab.glsl']),
      );

      // Resume restores enabled: true.
      await ws.resumeShadersFromEmergencyStop();
      expect(ws.shadersEmergencyStopped, isFalse);
      expect(
        ws.resolvePaneUserShaderConfig(ws.tabs.single, pane).enabled,
        isTrue,
      );

      // Auto-matched custom shader also triggers Emergency Stop on quarantine.
      ws.clearTabShader(tabIndex: 0);
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(
            pattern: 'gpu-heavy-*',
            spec: TabShaderSpec(foregroundChain: ['slow_tab.glsl']),
          ),
        ),
      );
      port.emitTitle('gpu-heavy-job');
      await _settleAsync();
      pane.gpuFrameWatchdog.setActiveCustomShaders(const <String>{tabPassId});
      final autoSlowFrames =
          pane.gpuFrameWatchdog.warmupFramesRemainingFor(tabPassId) + 3;
      for (var i = 0; i < autoSlowFrames; i++) {
        pane.gpuFrameWatchdog.recordShaderFrameDuration(
          tabPassId,
          const Duration(milliseconds: 50),
        );
      }
      expect(ws.shadersEmergencyStopped, isTrue);
      await ws.resumeShadersFromEmergencyStop();
      ws.updateTabAutoShaderRules(TabAutoShaderRules.empty);

      // Now define a CLI custom shader and trip watchdog on it -> must NOT trigger E-Stop.
      for (final frame in tui.ShaderApcEncoder.encodeDefine(
        id: 'cli_slow',
        glslSource: _validCustomFgGlsl,
      )) {
        port.feed(frame);
      }
      await _settleAsync();
      final cliSlowFrames =
          pane.gpuFrameWatchdog.warmupFramesRemainingFor('cli_slow') + 3;
      for (var i = 0; i < cliSlowFrames; i++) {
        pane.gpuFrameWatchdog.recordShaderFrameDuration(
          'cli_slow',
          const Duration(milliseconds: 50),
        );
      }
      expect(ws.shadersEmergencyStopped, isFalse);
      expect(pane.cliShaderRegistry.isQuarantined('cli_slow'), isTrue);
    });

    test('per-pane CLI askOnConflict refreshes immediately when userHasFullPaneShaders flips via pinned None or live auto-shader rule', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      ws.setCliFullPaneShaderMode(CliFullPaneShaderMode.askOnConflict);

      // Case A: global shader active -> CLI a=set triggers conflict -> pinning None clears it!
      await ws.setForegroundShaderChain(['crt_lottes']);
      await ws.openLocalShellTab();
      final port0 = env.driver.ports[0];
      port0.feed('\x1b_Sa=set,stage=post,preset=scanline_overlay\x1b\\');
      expect(ws.activeCliFullPaneConflict, isNotNull);

      ws.disableTabShader(tabIndex: 0);
      expect(ws.activeCliFullPaneConflict, isNull);

      // Splitting a pinnedNone tab initializes the new pane with userHasFullPaneShaders == false.
      final splitPaneId = (await ws.splitFocusedPane(SplitAxis.horizontal))!;
      expect(
        ws.paneById(splitPaneId)!.cliShaderState.userHasFullPaneShaders,
        isFalse,
      );

      // Clearing None restores global crt_lottes -> conflict re-appears!
      ws.clearTabShader(tabIndex: 0);
      expect(ws.activeCliFullPaneConflict, isNotNull);

      // Case B: global shaders empty -> CLI a=set has NO conflict -> live auto-rule triggers conflict!
      await ws.setForegroundShaderChain(const <String>[]);
      expect(ws.activeCliFullPaneConflict, isNull);

      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(
            pattern: 'prod-*',
            spec: TabShaderSpec(foregroundChain: ['retro_phosphor']),
          ),
        ),
      );
      port0.emitTitle('prod-box');
      expect(ws.activeCliFullPaneConflict, isNotNull);

      // Title drifts away from prod-* -> conflict clears again!
      port0.emitTitle('shell');
      expect(ws.activeCliFullPaneConflict, isNull);
    });
  });

  group('Settings reload/reset, onOpen re-latch, overlay deep-link, and Web resume round-trip', () {
    test('reloadSettingsFromStorage re-latches onOpen auto-shaders and resetSettingsToDefaults restores clean defaults', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      await ws.openLocalShellTab();
      final tab = ws.tabs.single;
      final pane = ws.focusedPane!;
      env.driver.ports.single.emitTitle('prod-worker');

      // Write updated onOpen preferences directly to storage and reload.
      final reloadedSpec = TabShaderSpec(
        backgroundChain: ['wallpaper_wave'],
        backgroundOpacity: 0.65,
      );
      final updatedPrefs = FtermPreferences.defaults.copyWith(
        tabAutoShaderMode: .onOpen,
        tabAutoShaderRules: TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(pattern: 'prod-*', spec: reloadedSpec),
        ),
      );
      saveStoredPreferences(env.storage, updatedPrefs);

      expect(ws.reloadSettingsFromStorage(), isTrue);
      expect(ws.tabAutoShaderMode, equals(TabAutoMatchMode.onOpen));
      expect(ws.resolvePaneShaderState(tab, pane).spec, equals(reloadedSpec));
      expect(
        ws.resolvePaneUserShaderConfig(tab, pane).backgroundOpacity,
        closeTo(0.65, 1e-6),
      );

      // Live title drift after onOpen reload preserves the re-latched spec.
      env.driver.ports.single.emitTitle('vim');
      expect(ws.resolvePaneShaderState(tab, pane).spec, equals(reloadedSpec));

      // Off mode pauses auto-shaders while keeping manual pins.
      ws.setTabAutoShaderMode(.off);
      expect(
        ws.resolvePaneShaderState(tab, pane).source,
        TabShaderSource.workspaceDefault,
      );

      // Reset restores defaults.
      ws.resetSettingsToDefaults();
      expect(ws.tabAutoShaderMode, equals(TabAutoMatchMode.live));
      expect(ws.tabAutoShaderRules.isEmpty, isTrue);
    });

    test('openSettingsOverlay forwards and consumes initialAutoShaderTitle and initialAutoShaderTabId once', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      await ws.openLocalShellTab();
      final tabId = ws.tabs.single.tabId;

      ws.openSettingsOverlay(
        initialSection: .shaders,
        initialPanelId: 'shaders-tab-rules',
        initialAutoShaderTitle: 'prod-api',
        initialAutoShaderTabId: tabId,
      );
      expect(
        ws.consumeRequestedSettingsSection(),
        equals(FtermSettingsSection.shaders),
      );
      expect(ws.consumeRequestedSettingsPanelId(), equals('shaders-tab-rules'));
      expect(ws.consumeRequestedAutoShaderTitle(), equals('prod-api'));
      expect(ws.consumeRequestedAutoShaderTabId(), equals(tabId));
      expect(ws.consumeRequestedAutoShaderTitle(), isNull);
      expect(ws.consumeRequestedAutoShaderTabId(), isNull);
    });

    test('WebTabResumeState captures and materializes pinnedShader and shaderExplicitlyCleared across Web reloads', () async {
      final sharedStorage = _MemorySettingsStorage();
      final env1 = _createWorkspace(storage: sharedStorage, isDesktop: false);
      addTearDown(() async {
        await env1.ws.dispose();
        await env1.relay.close();
      });
      final ws1 = env1.ws;

      const sessA = SessionId('sess-a');
      const sessB = SessionId('sess-b');
      await ws1.repository.connect(retryOnFailure: false);
      env1.relay.deliver(const AuthAcceptedFrame(role: .client));
      env1.relay.deliver(
        const SessionDirectoryFrame(
          sessions: [
            SessionSummary(id: sessA, title: 'prod-a', cols: 40, rows: 12),
            SessionSummary(id: sessB, title: 'prod-b', cols: 40, rows: 12),
          ],
        ),
      );
      await _settleAsync();

      ws1.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(
            pattern: 'prod-*',
            spec: TabShaderSpec(foregroundChain: ['retro_phosphor']),
          ),
        ),
      );
      final pinnedSpec = TabShaderSpec(
        backgroundChain: ['wallpaper_wave'],
        foregroundChain: ['crt_lottes'],
        backgroundOpacity: 0.6,
      );
      ws1.setTabShader(tabIndex: 0, spec: pinnedSpec);
      ws1.clearTabShader(tabIndex: 1);
      expect(ws1.tabs[1].shaderExplicitlyCleared, isTrue);
      ws1.flushPendingSettings();

      // Reconnect with a fresh Web workspace backed by the same storage.
      final env2 = _createWorkspace(storage: sharedStorage, isDesktop: false);
      addTearDown(() async {
        await env2.ws.dispose();
        await env2.relay.close();
      });
      final ws2 = env2.ws;
      await ws2.repository.connect(retryOnFailure: false);
      env2.relay.deliver(const AuthAcceptedFrame(role: .client));
      env2.relay.deliver(
        const SessionDirectoryFrame(
          sessions: [
            SessionSummary(id: sessA, title: 'prod-a', cols: 40, rows: 12),
            SessionSummary(id: sessB, title: 'prod-b', cols: 40, rows: 12),
          ],
        ),
      );
      await _settleAsync();

      expect(ws2.tabs.length, equals(2));
      expect(ws2.tabs[0].pinnedShader, equals(pinnedSpec));
      expect(ws2.tabs[0].shaderExplicitlyCleared, isFalse);
      expect(ws2.tabs[1].pinnedShader, isNull);
      expect(ws2.tabs[1].shaderExplicitlyCleared, isTrue);
      expect(
        ws2
            .resolvePaneShaderState(
              ws2.tabs[1],
              ws2.paneById(ws2.tabs[1].splitTree.focusedPaneId)!,
            )
            .source,
        equals(TabShaderSource.autoSuppressed),
      );
    });
  });

  group('Review regression tests (H2, M1, M2, M5, M7)', () {
    test('H2: mixed editor+terminal split preserves editor auto-shader compilation, onOpen re-latch, and watchdog Emergency Stop', () async {
      final env = _createWorkspace(
        customShaders: <String, String>{
          'foo.glsl': _validCustomFgGlsl,
          'slow_tab.glsl': _validCustomFgGlsl,
        },
      );
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;

      await ws.openShaderEditorTab(pathOrKey: 'foo.glsl');
      final tab = ws.tabs.single;
      final editorPaneId = tab.splitTree.focusedPaneId;

      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(
            pattern: '*foo.glsl*',
            spec: TabShaderSpec(foregroundChain: ['crt_lottes']),
          ),
        ),
      );
      await _settleAsync();
      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        contains('foreground:crt_lottes'),
      );
      expect(env.backend.createdHandles.length, equals(1));
      expect(env.backend.createdHandles.single.disposed, isFalse);
      expect(
        env.backend.latestHandles['foreground:crt_lottes']?.disposed,
        isFalse,
      );

      // Split editor tab with a non-matching local terminal pane, then focus editor.
      final terminalPaneId = (await ws.splitFocusedPane(SplitAxis.horizontal))!;
      final terminalPane = ws.paneById(terminalPaneId)!;
      ws.focusPane(editorPaneId);
      await _settleAsync();

      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        contains('foreground:crt_lottes'),
      );
      expect(env.backend.createdHandles.length, equals(1));
      expect(env.backend.createdHandles.single.disposed, isFalse);
      expect(
        env.backend.latestHandles['foreground:crt_lottes']?.disposed,
        isFalse,
      );

      // Switching to onOpen re-latches the editor pane even with a sibling terminal pane.
      ws.setTabAutoShaderMode(.onOpen);
      await _settleAsync();
      expect(
        ws
            .resolveTabBaseShaderConfig(tab)
            .foregroundPasses
            .map((p) => p.preset),
        equals([TerminalShaderPreset.crtLottes]),
      );

      // Also re-latches the editor pane when the sibling terminal pane is focused.
      ws.focusPane(terminalPaneId);
      ws.setTabAutoShaderMode(.live);
      ws.setTabAutoShaderMode(.onOpen);
      ws.focusPane(editorPaneId);
      await _settleAsync();
      expect(
        ws
            .resolveTabBaseShaderConfig(tab)
            .foregroundPasses
            .map((p) => p.preset),
        equals([TerminalShaderPreset.crtLottes]),
      );

      // Watchdog quarantine of a custom auto-matched editor shader triggers E-Stop.
      ws.setTabAutoShaderMode(.live);
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(
            pattern: '*foo.glsl*',
            spec: TabShaderSpec(foregroundChain: ['slow_tab.glsl']),
          ),
        ),
      );
      await _settleAsync();
      const customPassId = 'foreground:slow_tab.glsl';
      terminalPane.gpuFrameWatchdog.setActiveCustomShaders(const <String>{
        customPassId,
      });
      final slowFrames =
          terminalPane.gpuFrameWatchdog.warmupFramesRemainingFor(customPassId) +
          3;
      for (var i = 0; i < slowFrames; i++) {
        terminalPane.gpuFrameWatchdog.recordShaderFrameDuration(
          customPassId,
          const Duration(milliseconds: 50),
        );
      }
      expect(ws.shadersEmergencyStopped, isTrue);
    });

    test('M1: rapid A -> B -> A shader transitions during in-flight syncConfig(A) coalesce without pruning handle A', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      await ws.openLocalShellTab();

      final gateA = Completer<void>();
      env.backend.compileGates['foreground:crt_lottes'] = <Completer<void>>[
        gateA,
      ];

      // Trigger A (in flight, blocked on gateA).
      ws.pinSingleTabShader(tabIndex: 0, entry: 'crt_lottes');
      await pumpEventQueue();
      expect(env.backend.compiledIds, equals(['foreground:crt_lottes']));

      // Rapidly transition B -> A while syncConfig(A) is still compiling.
      ws.pinSingleTabShader(tabIndex: 0, entry: 'retro_phosphor');
      ws.pinSingleTabShader(tabIndex: 0, entry: 'crt_lottes');

      gateA.complete();
      await pumpEventQueue();

      expect(env.backend.createdHandles.length, equals(1));
      expect(env.backend.createdHandles.single.disposed, isFalse);
      expect(
        env.backend.latestHandles['foreground:crt_lottes']?.disposed,
        isFalse,
      );
      expect(
        env.backend.compiledIds
            .where((id) => id == 'foreground:crt_lottes')
            .length,
        equals(1),
      );
      expect(
        env.backend.compiledIds,
        isNot(contains('foreground:retro_phosphor')),
      );
      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        equals(['foreground:crt_lottes']),
      );
    });

    test('M2: reloadSettingsFromStorage with stricter CliShaderPolicy.disabled emits no spurious compile error or ShaderAssetException', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      ws.setLocalCliShaderPolicy(CliShaderPolicy.allowLocalCustomGlsl);
      ws.setCliFullPaneShaderMode(CliFullPaneShaderMode.cliBeforeUser);

      await ws.openLocalShellTab();
      final port = env.driver.ports.single;
      for (final frame in tui.ShaderApcEncoder.encodeDefine(
        id: 'cli_full',
        glslSource: _validCustomFgGlsl,
      )) {
        port.feed(frame);
      }
      port.feed('\x1b_Sa=set,stage=post,s=cli_full\x1b\\');
      await _settleAsync();

      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        anyElement(endsWith(':cli_full')),
      );
      expect(ws.shaderController.lastCompileError, isNull);

      final observedErrors = <ShaderCompileException>[];
      void onShaderControllerChanged() {
        if (ws.shaderController.lastCompileError case final err?) {
          observedErrors.add(err);
        }
      }

      ws.shaderController.addListener(onShaderControllerChanged);
      addTearDown(
        () => ws.shaderController.removeListener(onShaderControllerChanged),
      );
      env.store.loadedPaths.clear();

      saveStoredPreferences(
        env.storage,
        FtermPreferences.defaults.copyWith(
          localCliShaderPolicy: CliShaderPolicy.disabled,
        ),
      );
      expect(ws.reloadSettingsFromStorage(), isTrue);
      await _settleAsync();

      expect(observedErrors, isEmpty);
      expect(ws.shaderController.lastCompileError, isNull);
      expect(
        env.store.loadedPaths.where((path) => path.startsWith('cli:')),
        isEmpty,
      );
      expect(ws.shaderController.activeConfig.foregroundPasses, isEmpty);
    });

    test('M5: openShaderEditorTab compiles matching auto-shader rule immediately in default .live mode', () async {
      final env = _createWorkspace(
        customShaders: <String, String>{'custom.glsl': _validCustomFgGlsl},
      );
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      expect(ws.tabAutoShaderMode, equals(TabAutoMatchMode.live));

      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(
            pattern: '*custom.glsl*',
            spec: TabShaderSpec(foregroundChain: ['retro_phosphor']),
          ),
        ),
      );
      await _settleAsync();

      await ws.openShaderEditorTab(pathOrKey: 'custom.glsl');
      await _settleAsync();

      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        contains('foreground:retro_phosphor'),
      );
      expect(env.backend.compiledIds, contains('foreground:retro_phosphor'));
    });

    test('M7: updateTabAutoShaderRules with promoteTabId preserves manual pin when only unfocused pane matches untouched rule', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;

      final ruleA = TabAutoShaderRule(
        pattern: 'prod-*',
        spec: TabShaderSpec(foregroundChain: ['retro_phosphor']),
      );
      ws.updateTabAutoShaderRules(TabAutoShaderRules.empty.withRule(ruleA));

      await ws.openLocalShellTab();
      final tab = ws.tabs.single;
      env.driver.ports[0].emitTitle('prod-db');

      final paneBId = (await ws.splitFocusedPane(SplitAxis.horizontal))!;
      expect(tab.splitTree.focusedPaneId, equals(paneBId));
      env.driver.ports[1].emitTitle('shell');

      final pinSpec = TabShaderSpec(foregroundChain: ['crt_lottes']);
      ws.setTabShader(tabIndex: 0, spec: pinSpec);

      // Adding an unrelated ruleC with promoteTabId must NOT clear the manual pin.
      final ruleC = TabAutoShaderRule(
        pattern: 'staging-*',
        spec: TabShaderSpec(foregroundChain: ['scanline_overlay']),
      );
      ws.updateTabAutoShaderRules(
        ws.tabAutoShaderRules.withRule(ruleC),
        promoteTabId: tab.tabId,
      );
      expect(tab.pinnedShader, equals(pinSpec));

      // Positive check: when the focused pane matches an untouched rule,
      // saving with promoteTabId still promotes the tab out of its manual pin.
      env.driver.ports[1].emitTitle('prod-api');
      ws.updateTabAutoShaderRules(
        ws.tabAutoShaderRules,
        promoteTabId: tab.tabId,
      );
      expect(tab.pinnedShader, isNull);
    });

    test('L3: resolveTabAutoShaderSpec resolves focused terminal and editor auto-shaders including onOpen latches', () async {
      final env = _createWorkspace(
        customShaders: <String, String>{
          'editor_match.glsl': _validCustomFgGlsl,
        },
      );
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      final editorSpec = TabShaderSpec(foregroundChain: ['crt_lottes']);
      final prodSpec = TabShaderSpec(foregroundChain: ['retro_phosphor']);
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty
            .withRule(
              TabAutoShaderRule(pattern: 'editor_match.glsl', spec: editorSpec),
            )
            .withRule(TabAutoShaderRule(pattern: 'prod-*', spec: prodSpec)),
      );

      // Editor tab in .live mode.
      await ws.openShaderEditorTab(pathOrKey: 'editor_match.glsl');
      final editorTab = ws.tabs[0];
      final editorPane = ws.focusedEditorPane!;
      expect(ws.resolveTabAutoShaderSpec(editorTab), equals(editorSpec));

      // Switch to .onOpen mode, then drift editor title via unsaved edit (dirty `*`).
      ws.setTabAutoShaderMode(.onOpen);
      editorPane.controller.textController.text =
          '$_validCustomFgGlsl\n// dirty';
      expect(editorPane.isDirty, isTrue);
      // Raw live match against 'editor_match.glsl*' fails, but latched spec holds!
      expect(
        ws.tabAutoShaderRules.match(
          editorTab.resolveTitle(ws.panes, editorPanes: ws.editorPanes),
        ),
        isNull,
      );
      expect(ws.resolveTabAutoShaderSpec(editorTab), equals(editorSpec));

      // Manual pin and explicit clear suppress resolveTabAutoShaderSpec.
      editorPane.controller.textController.text = _validCustomFgGlsl;
      ws.pinSingleTabShader(tabIndex: 0, entry: 'scanline_overlay');
      expect(ws.resolveTabAutoShaderSpec(editorTab), isNull);
      ws.clearTabShader(tabIndex: 0);
      expect(ws.resolveTabAutoShaderSpec(editorTab), equals(editorSpec));
      ws.clearTabShader(tabIndex: 0);
      expect(editorTab.shaderExplicitlyCleared, isTrue);
      expect(ws.resolveTabAutoShaderSpec(editorTab), isNull);

      // Terminal tab in .live mode and .off mode.
      ws.setTabAutoShaderMode(.live);
      await ws.openLocalShellTab();
      final termTab = ws.tabs[1];
      expect(ws.resolveTabAutoShaderSpec(termTab), isNull);
      env.driver.ports.single.emitTitle('prod-box');
      expect(ws.resolveTabAutoShaderSpec(termTab), equals(prodSpec));
      ws.setTabAutoShaderMode(.off);
      expect(ws.resolveTabAutoShaderSpec(termTab), isNull);
    });

    test('H1: mixed editor+terminal split evaluates editor panes in isTabAutoShaded, hasMatchingAutoShaderRule, resolveTabShaderLabel, clearTabShader, and rule promotion', () async {
      final env = _createWorkspace(
        customShaders: <String, String>{'fx_editor.glsl': _validCustomFgGlsl},
      );
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      final editorSpec = TabShaderSpec(foregroundChain: ['crt_lottes']);
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(pattern: 'fx_editor.glsl', spec: editorSpec),
        ),
      );

      await ws.openShaderEditorTab(pathOrKey: 'fx_editor.glsl');
      final tab = ws.tabs.single;
      final editorPaneId = tab.splitTree.focusedPaneId;
      final terminalPaneId = (await ws.splitFocusedPane(SplitAxis.horizontal))!;
      env.driver.ports.single.emitTitle('plain-shell');
      await _settleAsync();

      // Editor pane matches fx_editor.glsl while sibling terminal pane is
      // unmatched -> Mixed (Auto), auto-shaded, and clearable.
      expect(ws.isTabAutoShaded(tab), isTrue);
      expect(ws.hasMatchingAutoShaderRule(tab), isTrue);
      expect(ws.resolveTabShaderLabel(tab), equals('Mixed (Auto)'));
      expect(
        ws.resolveTabAutoShaderSpec(tab, paneId: editorPaneId),
        equals(editorSpec),
      );
      expect(ws.resolveTabAutoShaderSpec(tab, paneId: terminalPaneId), isNull);

      // clearTabShader suppresses auto-shader on the mixed split tab.
      ws.clearTabShader(tabIndex: 0);
      expect(tab.shaderExplicitlyCleared, isTrue);
      expect(ws.isTabAutoShaded(tab), isFalse);
      expect(ws.resolveTabShaderLabel(tab), isNull);

      // Saving an updated rule matching the editor pane promotes the tab out
      // of clear suppression and manual pins.
      final updatedSpec = TabShaderSpec(foregroundChain: ['retro_phosphor']);
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(pattern: 'fx_editor.glsl', spec: updatedSpec),
        ),
      );
      expect(tab.shaderExplicitlyCleared, isFalse);
      expect(ws.isTabAutoShaded(tab), isTrue);
      expect(ws.resolveTabShaderLabel(tab), equals('Mixed (Auto)'));

      // Manual pin is also released when a changed rule matches the editor pane.
      ws.pinSingleTabShader(tabIndex: 0, entry: 'scanline_overlay');
      expect(tab.pinnedShader, isNotNull);
      final promotedSpec = TabShaderSpec(foregroundChain: ['cursor_glow']);
      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(pattern: 'fx_editor.glsl', spec: promotedSpec),
        ),
      );
      expect(tab.pinnedShader, isNull);
      expect(ws.isTabAutoShaded(tab), isTrue);
      expect(
        ws.resolveTabAutoShaderSpec(tab, paneId: editorPaneId),
        equals(promotedSpec),
      );
    });

    test('M1: reloadSettingsFromStorage changing both shaderBackendOverride and localCliShaderPolicy clears stale CLI passes before backend switch', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      ws.setLocalCliShaderPolicy(CliShaderPolicy.allowLocalCustomGlsl);
      ws.setCliFullPaneShaderMode(CliFullPaneShaderMode.cliBeforeUser);

      await ws.openLocalShellTab();
      final port = env.driver.ports.single;
      for (final frame in tui.ShaderApcEncoder.encodeDefine(
        id: 'cli_reload',
        glslSource: _validCustomFgGlsl,
      )) {
        port.feed(frame);
      }
      port.feed('\x1b_Sa=set,stage=post,s=cli_reload\x1b\\');
      await _settleAsync();

      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        anyElement(endsWith(':cli_reload')),
      );

      final observedErrors = <ShaderCompileException>[];
      void onShaderChanged() {
        if (ws.shaderController.lastCompileError case final err?) {
          observedErrors.add(err);
        }
      }

      ws.shaderController.addListener(onShaderChanged);
      addTearDown(() => ws.shaderController.removeListener(onShaderChanged));
      env.store.loadedPaths.clear();
      env.backend.compiledIds.clear();

      saveStoredPreferences(
        env.storage,
        FtermPreferences.defaults.copyWith(
          shaderBackendOverride: ShaderBackendKind.flutterGpu,
          localCliShaderPolicy: CliShaderPolicy.disabled,
        ),
      );
      expect(ws.reloadSettingsFromStorage(), isTrue);
      await _settleAsync();

      expect(observedErrors, isEmpty);
      expect(ws.shaderController.lastCompileError, isNull);
      expect(
        env.store.loadedPaths.where((path) => path.startsWith('cli:')),
        isEmpty,
      );
      expect(
        env.backend.compiledIds.where((id) => id.contains('cli_reload')),
        isEmpty,
      );
      expect(ws.shaderController.activeConfig.foregroundPasses, isEmpty);
      expect(
        ws.shaderController.backendOverride,
        equals(ShaderBackendKind.flutterGpu),
      );
    });

    test('M2: _drainShaderSyncQueue drains >4 rapid transitions and re-entrant chrome listener mutations', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      await ws.openLocalShellTab();

      // Hold each of 5 consecutive distinct shader compilations behind gates
      // so the drain loop must execute >4 iterations without dropping the 6th.
      final stages = <String>[
        'crt_lottes',
        'retro_phosphor',
        'scanline_overlay',
        'cursor_glow',
        'phosphor_glow',
        'custom_fg.glsl',
      ];
      final gates = <Completer<void>>[
        for (var i = 0; i < 5; i++) Completer<void>(),
      ];
      for (var i = 0; i < 5; i++) {
        env.backend.compileGates['foreground:${stages[i]}'] = <Completer<void>>[
          gates[i],
        ];
      }

      // Kick off stage 0, then mutate synchronously while each previous sync is
      // suspended so every single attempt observes a fresh pass set.
      ws.pinSingleTabShader(tabIndex: 0, entry: stages[0]);
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 5; i++) {
        ws.pinSingleTabShader(tabIndex: 0, entry: stages[i + 1]);
        gates[i].complete();
        await Future<void>.delayed(Duration.zero);
      }
      await _settleAsync();

      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        equals(<String>['foreground:custom_fg.glsl']),
      );
      expect(
        ws.shaderController.handleForPass('foreground:custom_fg.glsl'),
        isNotNull,
      );

      // Re-entrant listener mutation during _notifyChromeChanged() at the end
      // of a sync must start a fresh drain rather than awaiting the exiting run.
      var triggeredReentrant = false;
      void onChrome() {
        if (!triggeredReentrant &&
            ws.shaderController.handleForPass('foreground:crt_lottes') !=
                null) {
          triggeredReentrant = true;
          ws.pinSingleTabShader(tabIndex: 0, entry: 'retro_phosphor');
        }
      }

      ws.chromeNotifier.addListener(onChrome);
      addTearDown(() => ws.chromeNotifier.removeListener(onChrome));

      ws.pinSingleTabShader(tabIndex: 0, entry: 'crt_lottes');
      await _settleAsync();

      expect(triggeredReentrant, isTrue);
      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        equals(<String>['foreground:retro_phosphor']),
      );
      expect(
        ws.shaderController.handleForPass('foreground:retro_phosphor'),
        isNotNull,
      );
    });

    test('L2: pinSingleTabShader ignores control-character entries without pinning None', () async {
      final env = _createWorkspace();
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      await ws.setForegroundShaderChain(const <String>['crt_lottes']);
      await ws.openLocalShellTab();
      final tab = ws.tabs.single;
      final pane = ws.focusedPane!;

      ws.pinSingleTabShader(tabIndex: 0, entry: 'bad\nshader');
      ws.pinSingleTabShader(tabIndex: 0, entry: 'bad\x7Fshader');

      expect(tab.pinnedShader, isNull);
      expect(
        ws.resolvePaneShaderState(tab, pane).source,
        TabShaderSource.workspaceDefault,
      );
      expect(
        ws.resolvePaneUserShaderConfig(tab, pane).foregroundPasses.single.id,
        equals('foreground:crt_lottes'),
      );
    });

    test('M1: ShaderEditorPane Save As and dirty-state title transitions compile and prune matching auto-shader passes', () async {
      final env = _createWorkspace(
        customShaders: <String, String>{'draft.glsl': _validCustomFgGlsl},
      );
      addTearDown(() async {
        await env.ws.dispose();
        await env.relay.close();
      });
      final ws = env.ws;
      expect(ws.tabAutoShaderMode, equals(TabAutoMatchMode.live));

      ws.updateTabAutoShaderRules(
        TabAutoShaderRules.empty
            .withRule(
              TabAutoShaderRule(
                pattern: r'/^draft\.glsl\*$/',
                spec: TabShaderSpec(foregroundChain: ['crt_lottes']),
              ),
            )
            .withRule(
              TabAutoShaderRule(
                pattern: 'prod_fx.glsl',
                spec: TabShaderSpec(foregroundChain: ['retro_phosphor']),
              ),
            ),
      );
      await _settleAsync();

      await ws.openShaderEditorTab(pathOrKey: 'draft.glsl');
      final editor = ws.focusedEditorPane!;
      await _settleAsync();

      // Initially clean ('draft.glsl'): matches neither rule.
      expect(ws.shaderController.activeConfig.foregroundPasses, isEmpty);
      expect(env.backend.compiledIds, isEmpty);

      // Dirty transition ('draft.glsl' -> 'draft.glsl*'): compiles crt_lottes.
      editor.controller.textController.text = '$_validCustomFgGlsl\n// dirty';
      await _settleAsync();
      expect(editor.isDirty, isTrue);
      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        equals(<String>['foreground:crt_lottes']),
      );
      final dirtyHandle = env.backend.latestHandles['foreground:crt_lottes'];
      expect(dirtyHandle, isNotNull);
      expect(dirtyHandle!.disposed, isFalse);

      // Reverting to saved text ('draft.glsl*' -> 'draft.glsl'): prunes pass.
      editor.controller.textController.text = _validCustomFgGlsl;
      await _settleAsync();
      expect(editor.isDirty, isFalse);
      expect(ws.shaderController.activeConfig.foregroundPasses, isEmpty);
      expect(dirtyHandle.disposed, isTrue);

      // Save As to a matching name ('draft.glsl' -> 'prod_fx.glsl'): compiles.
      expect(await editor.controller.saveAs('prod_fx.glsl'), isTrue);
      await _settleAsync();
      expect(
        ws.shaderController.activeConfig.foregroundPasses.map((p) => p.id),
        equals(<String>['foreground:retro_phosphor']),
      );
      final savedHandle =
          env.backend.latestHandles['foreground:retro_phosphor'];
      expect(savedHandle, isNotNull);
      expect(savedHandle!.disposed, isFalse);

      // Save As to an unmatched name ('prod_fx.glsl' -> 'other_fx.glsl'): prunes.
      expect(await editor.controller.saveAs('other_fx.glsl'), isTrue);
      await _settleAsync();
      expect(ws.shaderController.activeConfig.foregroundPasses, isEmpty);
      expect(savedHandle.disposed, isTrue);
    });
  });
}
