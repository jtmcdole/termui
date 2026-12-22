import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey, PhysicalKeyboardKey;
import 'package:flutter/widgets.dart'
    show AppLifecycleState, SizedBox, ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/file_drop_bridge.dart';
import 'package:fterm/src/fterm_app.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/ui/fterm_shortcut_dispatcher.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:termui/terminal/event.dart' as ev;
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_flutter/termui_flutter.dart';
import 'package:termui_pty/termui_pty.dart';

const String _validCustomGlsl = '''
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / max(iResolution.xy, vec2(1.0));
  fragColor = texture(iChannel0, uv);
}
''';

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> data = <String, String>{};

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) => data[key] = value;
}

final class _FakeShaderProfileStore implements ShaderProfileStore {
  final Map<String, String> shaders = <String, String>{
    'custom_bg.glsl': _validCustomGlsl,
    'custom_fg.glsl': _validCustomGlsl,
  };

  @override
  String? get shadersDirectoryPath => null;

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<List<String>> listShaderFiles() async => shaders.keys.toList()..sort();

  @override
  Future<String> loadShaderSource(String pathOrKey) async {
    final src = shaders[pathOrKey];
    if (src == null) {
      throw ShaderAssetException('Not found', pathOrKey: pathOrKey);
    }
    return src;
  }

  @override
  Future<void> saveShaderSource(String name, String glslSource) async {
    shaders[name] = glslSource;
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

final class _FakeHandle implements CompiledShaderHandle {
  @override
  final String id;

  @override
  final bool usesPrevFrame;

  bool disposed = false;

  _FakeHandle(this.id, {required this.usesPrevFrame});

  @override
  void dispose() => disposed = true;
}

final class _FakeGpuBackend implements TerminalShaderBackend {
  final List<String> compiledIds = <String>[];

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
    return _FakeHandle(id, usesPrevFrame: usesPrevFrame);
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

final class _StubPtyBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _out =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exit = Completer<int>();

  @override
  Stream<Uint8List> get output => _out.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exit.isCompleted) _exit.complete(0);
  }

  @override
  Future<void> dispose() async {
    kill();
    await _out.close();
  }
}

final class _FakeLocalPaneHost implements LocalPaneHost {
  @override
  final String id;

  final PtyRouterSession _session;

  @override
  final TerminalPort port;

  bool _disposed = false;

  _FakeLocalPaneHost(this.id, this._session, this.port);

  @override
  Future<int> get exitCode => _session.exitCode;

  @override
  LocalShareSnapshot get shareSnapshot => LocalShareSnapshot.unshared;

  @override
  Stream<LocalShareSnapshot> get shareUpdates =>
      const Stream<LocalShareSnapshot>.empty();

  @override
  bool isLiveRowWrapped(int row) => false;

  @override
  void setColorScheme(tui.TerminalBrightness brightness) {}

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
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await port.dispose();
    await _session.dispose();
  }
}

final class _FakeLocalHostDriver implements LocalHostDriver {
  final PtyRouter _router = PtyRouter();
  final List<_FakeLocalPaneHost> _hosts = <_FakeLocalPaneHost>[];
  int _counter = 0;

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    final session = _router.createSession(
      backend: _StubPtyBackend(),
      initialCols: 40,
      initialRows: 12,
    );
    final port = session.openPort(initialCols: 40, initialRows: 12);
    final host = _FakeLocalPaneHost('local-${++_counter}', session, port);
    _hosts.add(host);
    return host;
  }

  @override
  Future<void> dispose() async {
    for (final host in _hosts) {
      await host.dispose();
    }
    await _router.dispose();
  }
}

({FtermWorkspaceController workspace, _FakeGpuBackend backend})
_createWorkspace({Clock? clock}) {
  final storage = _MemorySettingsStorage();
  final store = _FakeShaderProfileStore();
  final backend = _FakeGpuBackend();
  final shaderController = TerminalShaderController(backend: backend);
  final transport = WsClientTransport(
    serverUri: CastLaunchConfig.defaultServerUri,
    token: '',
  );
  final repository = CastClientRepository(transport: transport);
  final workspace = FtermWorkspaceController(
    launchConfig: CastLaunchConfig(
      serverUri: CastLaunchConfig.defaultServerUri,
      token: '',
    ),
    repository: repository,
    localHostDriver: _FakeLocalHostDriver(),
    audioController: FtermAudioController(),
    storage: storage,
    clock: clock,
    shaderController: shaderController,
    shaderProfileStore: store,
  );
  return (workspace: workspace, backend: backend);
}

final class _NoopFileDropBridge implements FileDropBridge {
  @override
  void dispose() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FtermWorkspaceController shader Emergency Stop', () {
    test('disables activeShaderConfig while preserving chains and opacity, then restores pruned handles on resume', () async {
      final env = _createWorkspace();
      final ws = env.workspace;
      addTearDown(ws.dispose);

      await ws.openLocalShellTab();
      await ws.setBackgroundShaderChain(const <String>['custom_bg.glsl']);
      await ws.setForegroundShaderChain(const <String>['custom_fg.glsl']);
      ws.setBackgroundOpacity(0.65);

      expect(ws.shadersEmergencyStopped, isFalse);
      expect(ws.shaderEmergencyStopReason, isNull);
      expect(ws.activeShaderConfig.enabled, isTrue);
      expect(
        ws.shaderController.handleForPass('background:custom_bg.glsl'),
        isNotNull,
      );
      expect(
        ws.shaderController.handleForPass('foreground:custom_fg.glsl'),
        isNotNull,
      );

      ws.triggerShaderEmergencyStop();
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.shaderEmergencyStopReason, isNull);
      expect(ws.activeShaderConfig.enabled, isFalse);
      expect(ws.backgroundShaderChain, equals(const ['custom_bg.glsl']));
      expect(ws.foregroundShaderChain, equals(const ['custom_fg.glsl']));
      expect(ws.backgroundOpacity, closeTo(0.65, 1e-6));
      expect(ws.statusBanner, contains('Shaders stopped'));

      // Calling trigger again without a new reason is a no-op.
      var notifyCount = 0;
      ws.chromeNotifier.addListener(() => notifyCount++);
      ws.triggerShaderEmergencyStop();
      expect(notifyCount, equals(0));

      // Simulate shader sync while stopped pruning compiled handles, plus a
      // pane watchdog quarantine.
      await ws.reloadShaders();
      expect(ws.activeShaderConfig.enabled, isFalse);
      expect(
        ws.shaderController.handleForPass('background:custom_bg.glsl'),
        isNull,
      );
      expect(
        ws.shaderController.handleForPass('foreground:custom_fg.glsl'),
        isNull,
      );

      final pane = ws.focusedPane!;
      pane.gpuFrameWatchdog.quarantineShader(
        'foreground:custom_fg.glsl',
        'slow frame',
      );
      expect(
        pane.gpuFrameWatchdog.isQuarantined('foreground:custom_fg.glsl'),
        isTrue,
      );

      await ws.resumeShadersFromEmergencyStop();
      expect(ws.shadersEmergencyStopped, isFalse);
      expect(ws.shaderEmergencyStopReason, isNull);
      expect(ws.statusBanner, isNull);
      expect(ws.activeShaderConfig.enabled, isTrue);
      expect(
        pane.gpuFrameWatchdog.isQuarantined('foreground:custom_fg.glsl'),
        isFalse,
      );
      expect(
        ws.shaderController.handleForPass('background:custom_bg.glsl'),
        isNotNull,
      );
      expect(
        ws.shaderController.handleForPass('foreground:custom_fg.glsl'),
        isNotNull,
      );
      expect(ws.backgroundShaderChain, equals(const ['custom_bg.glsl']));
      expect(ws.foregroundShaderChain, equals(const ['custom_fg.glsl']));
      expect(ws.backgroundOpacity, closeTo(0.65, 1e-6));

      // Resuming when not stopped is a clean no-op.
      await ws.resumeShadersFromEmergencyStop();
      expect(ws.shadersEmergencyStopped, isFalse);
    });

    test('escalates user and draft watchdog quarantines to E-Stop with reason while keeping CLI-only quarantines scoped', () async {
      final env = _createWorkspace();
      final ws = env.workspace;
      addTearDown(ws.dispose);

      await ws.openLocalShellTab();
      final pane = ws.focusedPane!;
      final watchdog = pane.gpuFrameWatchdog;

      // CLI shader quarantine stays scoped and does NOT trigger global E-Stop.
      watchdog.setActiveCustomShaders(const ['cli_only_fx'], source: 'cli');
      final cliFrames = watchdog.warmupFramesRemainingFor('cli_only_fx') + 3;
      for (var i = 0; i < cliFrames; i++) {
        watchdog.recordShaderFrameDuration(
          'cli_only_fx',
          const Duration(milliseconds: 50),
        );
      }
      expect(ws.shadersEmergencyStopped, isFalse);
      expect(ws.statusBanner, contains('Quarantined CLI shader'));

      // User foreground shader quarantine escalates to global E-Stop.
      await ws.setForegroundShaderChain(const <String>['custom_fg.glsl']);
      watchdog.setActiveCustomShaders(const [
        'foreground:custom_fg.glsl',
      ], source: 'host');
      final fgFrames =
          watchdog.warmupFramesRemainingFor('foreground:custom_fg.glsl') + 3;
      for (var i = 0; i < fgFrames; i++) {
        watchdog.recordShaderFrameDuration(
          'foreground:custom_fg.glsl',
          const Duration(milliseconds: 55),
        );
      }
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.activeShaderConfig.enabled, isFalse);
      expect(
        ws.shaderEmergencyStopReason,
        contains('foreground:custom_fg.glsl'),
      );
      expect(ws.statusBanner, contains('Shaders stopped:'));
      expect(ws.statusBanner, contains('foreground:custom_fg.glsl'));

      // Resume lifts quarantine and clears reason.
      await ws.resumeShadersFromEmergencyStop();
      expect(ws.shadersEmergencyStopped, isFalse);
      expect(ws.shaderEmergencyStopReason, isNull);
      expect(watchdog.isQuarantined('foreground:custom_fg.glsl'), isFalse);

      // Editor draft shader quarantine also escalates to E-Stop.
      await ws.openShaderEditorTab();
      final editorPane = ws.focusedEditorPane!;
      final draftId = editorPane.previewPassId;
      editorPane.gpuFrameWatchdog.setActiveCustomShaders(<String>[
        draftId,
      ], source: 'host');
      final draftFrames =
          editorPane.gpuFrameWatchdog.warmupFramesRemainingFor(draftId) + 3;
      for (var i = 0; i < draftFrames; i++) {
        editorPane.gpuFrameWatchdog.recordShaderFrameDuration(
          draftId,
          const Duration(milliseconds: 60),
        );
      }
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.shaderEmergencyStopReason, contains(draftId));
    });

    test('M4: CLI shader using background:/foreground:/editor:/draft: prefixes stays pane-quarantined instead of tripping global E-Stop', () async {
      final env = _createWorkspace();
      final ws = env.workspace;
      addTearDown(ws.dispose);

      ws.setLocalCliShaderPolicy(CliShaderPolicy.allowLocalCustomGlsl);
      await ws.openLocalShellTab();
      final pane = ws.focusedPane!;
      for (final spoofedId in const <String>[
        'background:spoofed_cli',
        'foreground:spoofed_cli',
        'editor:spoofed_cli',
        'draft:spoofed_cli',
      ]) {
        pane.cliShaderState.handleShaderEvent(
          TerminalShaderDefineEvent(
            id: spoofedId,
            glslSource: _validCustomGlsl,
          ),
        );
        pane.gpuFrameWatchdog.setActiveCustomShaders(<String>[
          spoofedId,
        ], source: 'cli');
        final frames =
            pane.gpuFrameWatchdog.warmupFramesRemainingFor(spoofedId) + 3;
        for (var i = 0; i < frames; i++) {
          pane.gpuFrameWatchdog.recordShaderFrameDuration(
            spoofedId,
            const Duration(milliseconds: 50),
          );
        }
        expect(
          ws.shadersEmergencyStopped,
          isFalse,
          reason: 'CLI shader "$spoofedId" must not trip global E-Stop',
        );
        expect(pane.gpuFrameWatchdog.isQuarantined(spoofedId), isTrue);
      }
    });

    test(
      'toggleShaderEmergencyStop flips between stopped and resumed',
      () async {
        final env = _createWorkspace();
        final ws = env.workspace;
        addTearDown(ws.dispose);

        await ws.openLocalShellTab();
        await ws.setForegroundShaderChain(const <String>['custom_fg.glsl']);

        ws.toggleShaderEmergencyStop();
        expect(ws.shadersEmergencyStopped, isTrue);
        expect(ws.activeShaderConfig.enabled, isFalse);

        ws.toggleShaderEmergencyStop();
        expect(ws.shadersEmergencyStopped, isFalse);
        expect(ws.activeShaderConfig.enabled, isTrue);
        await Future<void>.delayed(Duration.zero);
        expect(
          ws.shaderController.handleForPass('foreground:custom_fg.glsl'),
          isNotNull,
        );
      },
    );
  });

  group('FtermShortcutDispatcher shader Emergency Stop hotkeys', () {
    const ctrlShift = <ev.Modifier>{ev.Modifier.control, ev.Modifier.shift};
    const ctrlOnly = <ev.Modifier>{ev.Modifier.control};

    const f6Down = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.f6,
      logicalKey: LogicalKeyboardKey.f6,
      timeStamp: Duration.zero,
    );
    const f6Repeat = KeyRepeatEvent(
      physicalKey: PhysicalKeyboardKey.f6,
      logicalKey: LogicalKeyboardKey.f6,
      timeStamp: Duration.zero,
    );
    const leaderDown = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.backslash,
      logicalKey: LogicalKeyboardKey.backslash,
      timeStamp: Duration.zero,
    );
    const zeroDown = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.digit0,
      logicalKey: LogicalKeyboardKey.digit0,
      character: '0',
      timeStamp: Duration.zero,
    );
    const numpadZeroDown = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.numpad0,
      logicalKey: LogicalKeyboardKey.numpad0,
      character: '0',
      timeStamp: Duration.zero,
    );

    test('Ctrl+Shift+F6 toggles E-Stop across Desktop and Web and even while an overlay is open', () async {
      final env = _createWorkspace();
      final ws = env.workspace;
      addTearDown(ws.dispose);

      await ws.openLocalShellTab();
      await ws.setForegroundShaderChain(const <String>['custom_fg.glsl']);

      for (final target in const <(TargetPlatform, bool)>[
        (TargetPlatform.linux, false),
        (TargetPlatform.windows, false),
        (TargetPlatform.macOS, false),
        (TargetPlatform.linux, true),
      ]) {
        final dispatcher = FtermShortcutDispatcher(
          workspace: ws,
          platformOverride: target.$1,
          isWebOverride: target.$2,
        );
        ws.setOverlay(FtermOverlay.settings);

        expect(
          dispatcher.handleHostShortcut(f6Down, ctrlShift),
          equals(HostShortcutResult.handled),
        );
        expect(ws.shadersEmergencyStopped, isTrue);
        expect(ws.activeShaderConfig.enabled, isFalse);
        expect(ws.activeOverlay, equals(FtermOverlay.settings));

        // Key repeats are consumed without flipping state back.
        expect(
          dispatcher.handleHostShortcut(f6Repeat, ctrlShift),
          equals(HostShortcutResult.handled),
        );
        expect(ws.shadersEmergencyStopped, isTrue);

        // Second press resumes shaders.
        expect(
          dispatcher.handleHostShortcut(f6Down, ctrlShift),
          equals(HostShortcutResult.handled),
        );
        expect(ws.shadersEmergencyStopped, isFalse);
        expect(ws.activeShaderConfig.enabled, isTrue);
        await Future<void>.delayed(Duration.zero);
      }
    });

    test(r'Ctrl+\ 0 toggles E-Stop in normal workspace and while an overlay is open', () async {
      final env = _createWorkspace();
      final ws = env.workspace;
      addTearDown(ws.dispose);

      await ws.openLocalShellTab();
      final dispatcher = FtermShortcutDispatcher(
        workspace: ws,
        platformOverride: TargetPlatform.linux,
        isWebOverride: false,
      );

      // Normal workspace: Ctrl+\ 0 stops, Ctrl+\ numpad0 resumes.
      expect(
        dispatcher.handleHostShortcut(leaderDown, ctrlOnly),
        equals(HostShortcutResult.handled),
      );
      expect(ws.isLeaderArmed, isTrue);
      expect(
        dispatcher.handleHostShortcut(zeroDown, const <ev.Modifier>{}),
        equals(HostShortcutResult.handled),
      );
      expect(ws.isLeaderArmed, isFalse);
      expect(ws.shadersEmergencyStopped, isTrue);

      expect(
        dispatcher.handleHostShortcut(leaderDown, ctrlOnly),
        equals(HostShortcutResult.handled),
      );
      expect(
        dispatcher.handleHostShortcut(numpadZeroDown, const <ev.Modifier>{}),
        equals(HostShortcutResult.handled),
      );
      expect(ws.shadersEmergencyStopped, isFalse);

      // With an overlay open: Ctrl+\ 0 still triggers E-Stop.
      ws.setOverlay(FtermOverlay.settings);
      expect(
        dispatcher.handleHostShortcut(leaderDown, ctrlOnly),
        equals(HostShortcutResult.handled),
      );
      expect(ws.isLeaderArmed, isTrue);

      // Bare modifier press while chord armed keeps leader armed.
      const shiftDown = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.shiftLeft,
        logicalKey: LogicalKeyboardKey.shiftLeft,
        timeStamp: Duration.zero,
      );
      expect(
        dispatcher.handleHostShortcut(shiftDown, const <ev.Modifier>{
          ev.Modifier.shift,
        }),
        equals(HostShortcutResult.handled),
      );
      expect(ws.isLeaderArmed, isTrue);

      expect(
        dispatcher.handleHostShortcut(zeroDown, const <ev.Modifier>{}),
        equals(HostShortcutResult.handled),
      );
      expect(ws.isLeaderArmed, isFalse);
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.activeOverlay, equals(FtermOverlay.settings));

      // Non-zero chord while overlay open disarms leader without changing E-Stop.
      expect(
        dispatcher.handleHostShortcut(leaderDown, ctrlOnly),
        equals(HostShortcutResult.handled),
      );
      const keyXDown = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyX,
        logicalKey: LogicalKeyboardKey.keyX,
        timeStamp: Duration.zero,
      );
      expect(
        dispatcher.handleHostShortcut(keyXDown, const <ev.Modifier>{}),
        equals(HostShortcutResult.handled),
      );
      expect(ws.isLeaderArmed, isFalse);
      expect(ws.shadersEmergencyStopped, isTrue);

      // Ctrl+Shift+F6 while leader is armed disarms leader and resumes.
      expect(
        dispatcher.handleHostShortcut(leaderDown, ctrlOnly),
        equals(HostShortcutResult.handled),
      );
      expect(
        dispatcher.handleHostShortcut(f6Down, ctrlShift),
        equals(HostShortcutResult.handled),
      );
      expect(ws.isLeaderArmed, isFalse);
      expect(ws.shadersEmergencyStopped, isFalse);
    });

    test(
      r'M5: Ctrl+\ key repeat inside overlay keeps leader armed for 0',
      () async {
        final env = _createWorkspace();
        final ws = env.workspace;
        addTearDown(ws.dispose);

        await ws.openLocalShellTab();
        ws.setOverlay(FtermOverlay.settings);
        final dispatcher = FtermShortcutDispatcher(
          workspace: ws,
          platformOverride: TargetPlatform.linux,
          isWebOverride: false,
        );

        const leaderRepeat = KeyRepeatEvent(
          physicalKey: PhysicalKeyboardKey.backslash,
          logicalKey: LogicalKeyboardKey.backslash,
          timeStamp: Duration(milliseconds: 400),
        );
        expect(
          dispatcher.handleHostShortcut(leaderDown, ctrlOnly),
          equals(HostShortcutResult.handled),
        );
        expect(
          dispatcher.handleHostShortcut(leaderRepeat, ctrlOnly),
          equals(HostShortcutResult.handled),
        );
        expect(ws.isLeaderArmed, isTrue);

        expect(
          dispatcher.handleHostShortcut(zeroDown, const <ev.Modifier>{}),
          equals(HostShortcutResult.handled),
        );
        expect(ws.isLeaderArmed, isFalse);
        expect(ws.shadersEmergencyStopped, isTrue);
      },
    );

    test('M8: macOS Cmd+S saves focused shader editor and Cmd+Shift+S opens Save As', () async {
      final env = _createWorkspace();
      final ws = env.workspace;
      addTearDown(ws.dispose);

      await ws.openLocalShellTab();
      final dispatcher = FtermShortcutDispatcher(
        workspace: ws,
        platformOverride: TargetPlatform.macOS,
        isWebOverride: false,
      );
      const keySDown = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyS,
        logicalKey: LogicalKeyboardKey.keyS,
        timeStamp: Duration.zero,
      );
      const cmdOnly = <ev.Modifier>{ev.Modifier.meta};
      const cmdShift = <ev.Modifier>{ev.Modifier.meta, ev.Modifier.shift};

      // On non-editor pane, Cmd+S is unhandled.
      expect(
        dispatcher.handleHostShortcut(keySDown, cmdOnly),
        equals(HostShortcutResult.unhandled),
      );

      // On focused shader editor pane, Cmd+S saves and Cmd+Shift+S opens Save As.
      await ws.openShaderEditorTab();
      final editor = ws.focusedEditorPane!;
      editor.controller.textController.text = _validCustomGlsl;
      expect(editor.isDirty, isTrue);

      expect(
        dispatcher.handleHostShortcut(keySDown, cmdOnly),
        equals(HostShortcutResult.handled),
      );
      await Future<void>.delayed(Duration.zero);
      expect(editor.isDirty, isFalse);

      expect(
        dispatcher.handleHostShortcut(keySDown, cmdShift),
        equals(HostShortcutResult.handled),
      );
      expect(editor.controller.promptingSaveAs, isTrue);
    });
  });

  group('Issue #516: watchdog suspension and bounded auto-recovery', () {
    void tripPaneForegroundWatchdog(FtermWorkspaceController ws) {
      final pane = ws.panes.values.first;
      final watchdog = pane.gpuFrameWatchdog;
      const passId = 'foreground:custom_fg.glsl';
      watchdog.setActiveCustomShaders(const <String>[passId], source: 'host');
      final frames = watchdog.warmupFramesRemainingFor(passId) + 3;
      for (var i = 0; i < frames; i++) {
        watchdog.recordShaderFrameDuration(
          passId,
          const Duration(milliseconds: 55),
        );
      }
    }

    test('setWorkspaceVisible suspends and resumes all pane and editor watchdogs and initializes newly created panes suspended while hidden', () async {
      final env = _createWorkspace();
      final ws = env.workspace;
      addTearDown(ws.dispose);

      await ws.openLocalShellTab();
      await ws.setForegroundShaderChain(const <String>['custom_fg.glsl']);
      await ws.openShaderEditorTab();
      final pane1 = ws.panes.values.first;
      final editor1 = ws.editorPanes.values.first;

      expect(pane1.gpuFrameWatchdog.isSuspended, isFalse);
      expect(editor1.gpuFrameWatchdog.isSuspended, isFalse);

      // Drain warmup so we can confirm resume refreshes it.
      const passId = 'foreground:custom_fg.glsl';
      pane1.gpuFrameWatchdog.setActiveCustomShaders(const <String>[
        passId,
      ], source: 'host');
      final initialWarmup = pane1.gpuFrameWatchdog.warmupFramesRemainingFor(
        passId,
      );
      expect(initialWarmup, greaterThan(0));
      for (var i = 0; i < initialWarmup; i++) {
        pane1.gpuFrameWatchdog.recordShaderFrameDuration(
          passId,
          const Duration(milliseconds: 8),
        );
      }
      expect(pane1.gpuFrameWatchdog.warmupFramesRemainingFor(passId), 0);

      // Hide workspace -> all watchdogs suspend; slow frames cannot trip E-Stop.
      ws.setWorkspaceVisible(false);
      expect(pane1.gpuFrameWatchdog.isSuspended, isTrue);
      expect(editor1.gpuFrameWatchdog.isSuspended, isTrue);

      // Newly opened panes and editors while hidden also start suspended.
      await ws.openLocalShellTab();
      await ws.openShaderEditorTab();
      for (final pane in ws.panes.values) {
        expect(pane.gpuFrameWatchdog.isSuspended, isTrue);
      }
      for (final editor in ws.editorPanes.values) {
        expect(editor.gpuFrameWatchdog.isSuspended, isTrue);
      }

      for (var i = 0; i < 10; i++) {
        pane1.gpuFrameWatchdog.recordShaderFrameDuration(
          passId,
          const Duration(milliseconds: 90),
        );
      }
      expect(ws.shadersEmergencyStopped, isFalse);

      // Show workspace -> all watchdogs unsuspend with refreshed warmup.
      ws.setWorkspaceVisible(true);
      for (final pane in ws.panes.values) {
        expect(pane.gpuFrameWatchdog.isSuspended, isFalse);
      }
      for (final editor in ws.editorPanes.values) {
        expect(editor.gpuFrameWatchdog.isSuspended, isFalse);
      }
      expect(
        pane1.gpuFrameWatchdog.warmupFramesRemainingFor(passId),
        equals(initialWarmup),
      );
    });

    test('auto-recovers watchdog-triggered E-Stop on visibility and focus resume while never auto-resuming manual stops', () async {
      var now = DateTime.utc(2026, 11, 28, 12);
      final env = _createWorkspace(clock: Clock(() => now));
      final ws = env.workspace;
      addTearDown(ws.dispose);

      await ws.openLocalShellTab();
      await ws.setForegroundShaderChain(const <String>['custom_fg.glsl']);

      // Watchdog trips E-Stop -> autoRecoverable is true.
      tripPaneForegroundWatchdog(ws);
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.isShaderEmergencyStopAutoRecoverable, isTrue);
      expect(ws.activeShaderConfig.enabled, isFalse);

      // Returning from hidden -> visible auto-recovers shaders.
      ws.setWorkspaceVisible(false);
      expect(ws.shadersEmergencyStopped, isTrue);
      ws.setWorkspaceVisible(true);
      expect(ws.shadersEmergencyStopped, isFalse);
      expect(ws.isShaderEmergencyStopAutoRecoverable, isFalse);
      expect(ws.activeShaderConfig.enabled, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(
        ws.shaderController.handleForPass('foreground:custom_fg.glsl'),
        isNotNull,
      );

      // Watchdog trips while unfocused -> regaining focus auto-recovers.
      now = now.add(const Duration(seconds: 5));
      ws.setWindowFocused(false);
      tripPaneForegroundWatchdog(ws);
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.isShaderEmergencyStopAutoRecoverable, isTrue);

      ws.setWindowFocused(true);
      expect(ws.shadersEmergencyStopped, isFalse);
      expect(ws.activeShaderConfig.enabled, isTrue);
      await Future<void>.delayed(Duration.zero);

      // Shader editor watchdog E-Stop is also auto-recoverable.
      now = now.add(const Duration(seconds: 5));
      await ws.openShaderEditorTab();
      final editorPane = ws.focusedEditorPane!;
      final draftId = editorPane.previewPassId;
      editorPane.gpuFrameWatchdog.setActiveCustomShaders(<String>[
        draftId,
      ], source: 'host');
      final draftFrames =
          editorPane.gpuFrameWatchdog.warmupFramesRemainingFor(draftId) + 3;
      ws.setWindowFocused(false);
      for (var i = 0; i < draftFrames; i++) {
        editorPane.gpuFrameWatchdog.recordShaderFrameDuration(
          draftId,
          const Duration(milliseconds: 70),
        );
      }
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.isShaderEmergencyStopAutoRecoverable, isTrue);
      ws.setWindowFocused(true);
      expect(ws.shadersEmergencyStopped, isFalse);
      await Future<void>.delayed(Duration.zero);

      // Manual E-Stop MUST NEVER auto-resume on visibility or focus changes.
      ws.triggerShaderEmergencyStop();
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.isShaderEmergencyStopAutoRecoverable, isFalse);

      // A late watchdog trigger while manually stopped cannot upgrade it.
      ws.triggerShaderEmergencyStop(
        reason: 'late watchdog',
        autoRecoverable: true,
      );
      expect(ws.isShaderEmergencyStopAutoRecoverable, isFalse);

      ws.setWorkspaceVisible(false);
      ws.setWorkspaceVisible(true);
      ws.setWindowFocused(false);
      ws.setWindowFocused(true);
      expect(ws.tryAutoResumeShaders(), isFalse);
      expect(ws.shadersEmergencyStopped, isTrue);

      // Manual resume works cleanly.
      await ws.resumeShadersFromEmergencyStop();
      expect(ws.shadersEmergencyStopped, isFalse);

      // Manual trigger downgrades an active auto-recoverable stop to manual.
      tripPaneForegroundWatchdog(ws);
      expect(ws.isShaderEmergencyStopAutoRecoverable, isTrue);
      ws.triggerShaderEmergencyStop();
      expect(ws.isShaderEmergencyStopAutoRecoverable, isFalse);
      ws.setWindowFocused(false);
      ws.setWindowFocused(true);
      expect(ws.shadersEmergencyStopped, isTrue);
    });

    test('enforces max 3 auto-recoveries within 60 seconds, latches permanent stop on exhaustion, and clears history on manual resume', () async {
      var now = DateTime.utc(2026, 11, 28, 12);
      final env = _createWorkspace(clock: Clock(() => now));
      final ws = env.workspace;
      addTearDown(ws.dispose);

      await ws.openLocalShellTab();
      await ws.setForegroundShaderChain(const <String>['custom_fg.glsl']);

      // 3 auto-recoveries within 60s all succeed.
      for (var attempt = 1; attempt <= 3; attempt++) {
        ws.setWindowFocused(false);
        tripPaneForegroundWatchdog(ws);
        expect(ws.shadersEmergencyStopped, isTrue);
        expect(ws.isShaderEmergencyStopAutoRecoverable, isTrue);

        ws.setWindowFocused(true);
        expect(
          ws.shadersEmergencyStopped,
          isFalse,
          reason: 'Auto-recovery attempt $attempt within budget must succeed',
        );
        await Future<void>.delayed(Duration.zero);
        now = now.add(const Duration(seconds: 15));
      }

      // 4th failure within 60s (at t=45s) exhausts budget and latches permanent E-Stop.
      ws.setWindowFocused(false);
      tripPaneForegroundWatchdog(ws);
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.isShaderEmergencyStopAutoRecoverable, isTrue);

      ws.setWindowFocused(true);
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.isShaderEmergencyStopAutoRecoverable, isFalse);

      // Even after waiting > 60s, a permanently latched stop stays stopped
      // until manually resumed.
      now = now.add(const Duration(seconds: 120));
      ws.setWorkspaceVisible(false);
      ws.setWorkspaceVisible(true);
      expect(ws.shadersEmergencyStopped, isTrue);
      expect(ws.isShaderEmergencyStopAutoRecoverable, isFalse);

      // Manual resume clears the auto-recovery history so future recoveries work.
      await ws.resumeShadersFromEmergencyStop();
      expect(ws.shadersEmergencyStopped, isFalse);

      ws.setWindowFocused(false);
      tripPaneForegroundWatchdog(ws);
      ws.setWindowFocused(true);
      expect(ws.shadersEmergencyStopped, isFalse);
      await Future<void>.delayed(Duration.zero);

      // Sliding window expiry: 2 more recoveries (total 3 in window), then
      // advancing 60s expires the oldest entry so a 4th recovery succeeds.
      now = now.add(const Duration(seconds: 10));
      ws.setWindowFocused(false);
      tripPaneForegroundWatchdog(ws);
      ws.setWindowFocused(true);
      expect(ws.shadersEmergencyStopped, isFalse);
      await Future<void>.delayed(Duration.zero);

      now = now.add(const Duration(seconds: 10));
      ws.setWindowFocused(false);
      tripPaneForegroundWatchdog(ws);
      ws.setWindowFocused(true);
      expect(ws.shadersEmergencyStopped, isFalse);
      await Future<void>.delayed(Duration.zero);

      // Advance past 60s from the first of those 3 retries (t+60s).
      now = now.add(const Duration(seconds: 40));
      ws.setWindowFocused(false);
      tripPaneForegroundWatchdog(ws);
      ws.setWindowFocused(true);
      expect(ws.shadersEmergencyStopped, isFalse);
    });

    test('setWindowSizeMoveActive and setWorkspaceVisible isolate suspension across existing and newly opened terminal and editor panes', () async {
      final env = _createWorkspace();
      final ws = env.workspace;
      addTearDown(ws.dispose);
      await ws.openLocalShellTab();

      final pane1 = ws.focusedPane!;
      await ws.openShaderEditorTab();
      final editor1 = ws.focusedEditorPane!;
      expect(pane1.gpuFrameWatchdog.isSuspended, isFalse);
      expect(editor1.gpuFrameWatchdog.isSuspended, isFalse);

      // Size/move suspends existing terminal + editor watchdogs and any new ones.
      ws.setWindowSizeMoveActive(true);
      expect(pane1.gpuFrameWatchdog.isSuspended, isTrue);
      expect(editor1.gpuFrameWatchdog.isSuspended, isTrue);

      await ws.openLocalShellTab();
      final pane2 = ws.focusedPane!;
      await ws.openShaderEditorTab();
      final editor2 = ws.focusedEditorPane!;
      expect(pane2.gpuFrameWatchdog.isSuspended, isTrue);
      expect(editor2.gpuFrameWatchdog.isSuspended, isTrue);

      // Hiding workspace while in size/move keeps watchdogs suspended on both
      // sources, including newly spawned panes/editors.
      ws.setWorkspaceVisible(false);
      ws.setWindowSizeMoveActive(false);
      expect(pane1.gpuFrameWatchdog.isSuspended, isTrue);
      expect(pane2.gpuFrameWatchdog.isSuspended, isTrue);
      expect(editor1.gpuFrameWatchdog.isSuspended, isTrue);
      expect(editor2.gpuFrameWatchdog.isSuspended, isTrue);

      await ws.openLocalShellTab();
      final pane3 = ws.focusedPane!;
      await ws.openShaderEditorTab();
      final editor3 = ws.focusedEditorPane!;
      expect(pane3.gpuFrameWatchdog.isSuspended, isTrue);
      expect(editor3.gpuFrameWatchdog.isSuspended, isTrue);

      // Returning to visibility resumes all watchdogs.
      ws.setWorkspaceVisible(true);
      expect(pane1.gpuFrameWatchdog.isSuspended, isFalse);
      expect(pane2.gpuFrameWatchdog.isSuspended, isFalse);
      expect(pane3.gpuFrameWatchdog.isSuspended, isFalse);
      expect(editor1.gpuFrameWatchdog.isSuspended, isFalse);
      expect(editor2.gpuFrameWatchdog.isSuspended, isFalse);
      expect(editor3.gpuFrameWatchdog.isSuspended, isFalse);
    });

    testWidgets(
      'FtermApp lifecycle suspends watchdogs on hidden, auto-dismisses E-Stop pill on resumed, and keeps pill visible on manual stop or budget exhaustion',
      (tester) async {
        await tester.binding.setSurfaceSize(const ui.Size(900, 560));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        var now = DateTime.utc(2026, 11, 28, 12);
        FtermWorkspaceController? workspace;
        final driver = _FakeLocalHostDriver();
        addTearDown(driver.dispose);

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: true),
            localHostDriver: driver,
            settingsStorage: _MemorySettingsStorage(),
            clock: Clock(() => now),
            resizeDebounce: Duration.zero,
            deferStartupForWindowBoundsOverride: false,
            fileDropBridgeFactory: ({
              required onDragHoverChanged,
              required onFilesDropped,
            }) => _NoopFileDropBridge(),
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final ws = workspace!;
        expect(ws.panes, isNotEmpty);
        final pane = ws.panes.values.first;
        const pillKey = ValueKey('fterm-shader-estop-resume');

        // Hidden suspends pane watchdog; resumed unsuspends it.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        expect(pane.gpuFrameWatchdog.isSuspended, isTrue);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(pane.gpuFrameWatchdog.isSuspended, isFalse);

        // Watchdog-triggered E-Stop while inactive shows pill, then resumed auto-clears it.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        ws.triggerShaderEmergencyStop(
          reason: 'GPU command buffer timed out',
          autoRecoverable: true,
        );
        await tester.pump();
        expect(find.byKey(pillKey), findsOneWidget);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(ws.shadersEmergencyStopped, isFalse);
        expect(find.byKey(pillKey), findsNothing);

        // Manual E-Stop keeps pill visible across hidden -> resumed.
        ws.triggerShaderEmergencyStop();
        await tester.pump();
        expect(find.byKey(pillKey), findsOneWidget);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(ws.shadersEmergencyStopped, isTrue);
        expect(find.byKey(pillKey), findsOneWidget);

        // Tapping Resume pill manually resumes and resets budget.
        await tester.tap(find.byKey(pillKey));
        await tester.pump();
        expect(ws.shadersEmergencyStopped, isFalse);
        expect(find.byKey(pillKey), findsNothing);

        // Exhaust 3-in-60s budget via AppLifecycleState.resumed -> 4th latches pill.
        for (var i = 0; i < 3; i++) {
          ws.triggerShaderEmergencyStop(
            reason: 'shader hang #$i',
            autoRecoverable: true,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          expect(ws.shadersEmergencyStopped, isFalse);
          now = now.add(const Duration(seconds: 10));
        }

        ws.triggerShaderEmergencyStop(
          reason: 'shader hang #4',
          autoRecoverable: true,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(ws.shadersEmergencyStopped, isTrue);
        expect(ws.isShaderEmergencyStopAutoRecoverable, isFalse);
        expect(find.byKey(pillKey), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 2));
      },
    );
  });
}
