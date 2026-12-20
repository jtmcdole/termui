import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/commands/fterm_descriptor_models.dart';
import 'package:fterm/src/commands/settings_descriptors.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_editor/shader_editor_controller.dart';
import 'package:fterm/src/shader_editor/shader_editor_pane.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/settings/settings_primitives.dart';
import 'package:fterm/src/ui/settings/settings_shader_panels.dart';
import 'package:fterm/src/workspace/cli_shader_state.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:fterm/src/workspace/tab_shader_rules.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_flutter/termui_flutter.dart';
import 'package:termui_pty/termui_pty.dart';

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> data = <String, String>{};

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) {
    data[key] = value;
  }
}

final class _FakeShaderProfileStore implements ShaderProfileStore {
  @override
  final String? shadersDirectoryPath = '/tmp/fterm/shaders';

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  final Map<String, String> shaders = <String, String>{};
  final StreamController<ShaderDirectoryChange> _changes =
      StreamController<ShaderDirectoryChange>.broadcast();

  @override
  Future<List<String>> listShaderFiles() async => [...shaders.keys]..sort();

  @override
  Future<String> loadShaderSource(String pathOrKey) async {
    final src = shaders[pathOrKey];
    if (src == null) {
      throw ShaderAssetException('Not found', pathOrKey: pathOrKey);
    }
    return src;
  }

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) async =>
      throw ShaderAssetException('No wallpaper', pathOrKey: pathOrKey);

  @override
  Future<void> saveShaderSource(String name, String glslSource) async {
    shaders[name] = glslSource;
  }

  @override
  Future<void> saveWallpaperBytes(String key, Uint8List bytes) async {}

  @override
  Stream<ShaderDirectoryChange> watchShaderDirectory() => _changes.stream;

  @override
  void dispose() {
    unawaited(_changes.close());
  }
}

final class _FakeHandle implements CompiledShaderHandle {
  @override
  final String id;

  @override
  final bool usesPrevFrame;

  _FakeHandle(this.id, {required this.usesPrevFrame});

  @override
  void dispose() {}
}

final class _FakeShaderBackend implements TerminalShaderBackend {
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
  }) async => _FakeHandle(id, usesPrevFrame: usesPrevFrame);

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

const String _simpleCustomGlsl = '''
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / max(iResolution.xy, vec2(1.0));
  fragColor = texture(iChannel0, uv);
}
''';

const String _directiveCustomGlsl = '''
// @fterm-frame-budget: 120ms
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / max(iResolution.xy, vec2(1.0));
  fragColor = texture(iChannel0, uv);
}
''';

({
  FtermWorkspaceController workspace,
  _MemorySettingsStorage storage,
  _FakeShaderProfileStore store,
})
_buildWorkspace({FtermPreferences? initialPreferences}) {
  final storage = _MemorySettingsStorage();
  if (initialPreferences != null) {
    saveStoredPreferences(storage, initialPreferences);
  }
  final store = _FakeShaderProfileStore();
  final shaderController = TerminalShaderController(
    backendFactory: (_) => _FakeShaderBackend(),
  );
  final transport = WsClientTransport(
    serverUri: CastLaunchConfig.defaultServerUri,
    token: '',
  );
  final repository = CastClientRepository(transport: transport);
  final workspace = FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: true),
    repository: repository,
    localHostDriver: _FakeLocalHostDriver(),
    audioController: FtermAudioController(),
    storage: storage,
    resizeDebounce: Duration.zero,
    shaderController: shaderController,
    shaderProfileStore: store,
  );
  return (workspace: workspace, storage: storage, store: store);
}

void main() {
  group('FtermPreferences.shaderFrameBudgets', () {
    test('omits empty map from JSON and round-trips valid entries', () {
      const defaults = FtermPreferences();
      final defaultMap =
          jsonDecode(defaults.toJsonString()) as Map<String, Object?>;
      expect(defaultMap.containsKey('shaderFrameBudgets'), isFalse);

      final configured = defaults.copyWith(
        shaderFrameBudgets: <String, ShaderFrameBudget>{
          '/shaders/heavy.glsl': ShaderFrameBudget.limit(
            const Duration(milliseconds: 100),
          ),
          '  /shaders/raymarch.glsl  ': const ShaderFrameBudget.unlimited(),
        },
      );
      final encoded = configured.toJsonString();
      final decodedMap = jsonDecode(encoded) as Map<String, Object?>;
      expect(decodedMap['shaderFrameBudgets'], <String, String>{
        '/shaders/heavy.glsl': '100ms',
        '/shaders/raymarch.glsl': 'unlimited',
      });

      final roundTripped = FtermPreferences.fromJsonString(encoded);
      expect(roundTripped, equals(configured));
      expect(roundTripped.hashCode, equals(configured.hashCode));
      expect(
        roundTripped.shaderFrameBudgets['/shaders/heavy.glsl'],
        ShaderFrameBudget.limit(const Duration(milliseconds: 100)),
      );
      expect(
        roundTripped.shaderFrameBudgets['/shaders/raymarch.glsl'],
        const ShaderFrameBudget.unlimited(),
      );
    });

    test('drops invalid, blank, and out-of-range persisted entries', () {
      final rawJson = jsonEncode(<String, Object?>{
        'shaderFrameBudgets': <String, Object?>{
          '': '100ms',
          '   ': 'unlimited',
          '/shaders/ok.glsl': '150ms',
          '/shaders/off.glsl': 'off',
          '/shaders/zero.glsl': '0ms',
          '/shaders/too-big.glsl': '9999ms',
          '/shaders/bad.glsl': 'fast',
          '/shaders/number.glsl': 100,
        },
      });
      final decoded = FtermPreferences.fromJsonString(rawJson);
      expect(decoded.shaderFrameBudgets, <String, ShaderFrameBudget>{
        '/shaders/ok.glsl': ShaderFrameBudget.limit(
          const Duration(milliseconds: 150),
        ),
        '/shaders/off.glsl': const ShaderFrameBudget.unlimited(),
      });
    });

    test('equality and hashCode are order-independent on budget keys', () {
      final a = const FtermPreferences().copyWith(
        shaderFrameBudgets: <String, ShaderFrameBudget>{
          '/a.glsl': ShaderFrameBudget.limit(const Duration(milliseconds: 66)),
          '/b.glsl': const ShaderFrameBudget.unlimited(),
        },
      );
      final b = const FtermPreferences().copyWith(
        shaderFrameBudgets: <String, ShaderFrameBudget>{
          '/b.glsl': const ShaderFrameBudget.unlimited(),
          '/a.glsl': ShaderFrameBudget.limit(const Duration(milliseconds: 66)),
        },
      );
      final c = a.copyWith(
        shaderFrameBudgets: <String, ShaderFrameBudget>{
          '/a.glsl': ShaderFrameBudget.limit(const Duration(milliseconds: 100)),
          '/b.glsl': const ShaderFrameBudget.unlimited(),
        },
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });

  group('FtermWorkspaceController shader frame budgets', () {
    test('populates ShaderPassSpec, persists, and clears cleanly', () async {
      final env = _buildWorkspace();
      addTearDown(env.workspace.dispose);
      env.store.shaders['/shaders/heavy.glsl'] = _simpleCustomGlsl;

      await env.workspace.setForegroundShaderChain(<String>[
        TerminalShaderPreset.crtLottes.wireName,
        '/shaders/heavy.glsl',
      ]);

      final initialPasses = env.workspace.activeShaderConfig.foregroundPasses;
      expect(initialPasses, hasLength(2));
      expect(initialPasses[0].preset, TerminalShaderPreset.crtLottes);
      expect(initialPasses[0].frameBudget, isNull);
      expect(initialPasses[0].honorSourceFrameBudget, isFalse);

      expect(initialPasses[1].customSourcePath, '/shaders/heavy.glsl');
      expect(initialPasses[1].frameBudget, isNull);
      expect(initialPasses[1].honorSourceFrameBudget, isTrue);

      env.workspace.setShaderFrameBudget(
        '/shaders/heavy.glsl',
        ShaderFrameBudget.limit(const Duration(milliseconds: 100)),
      );
      expect(
        env.workspace.shaderFrameBudgetFor('/shaders/heavy.glsl'),
        ShaderFrameBudget.limit(const Duration(milliseconds: 100)),
      );
      expect(
        env.workspace.activeShaderConfig.foregroundPasses[1].frameBudget,
        ShaderFrameBudget.limit(const Duration(milliseconds: 100)),
      );

      env.workspace.flushPendingSettings();
      final persisted = loadStoredPreferences(env.storage);
      expect(
        persisted.shaderFrameBudgets['/shaders/heavy.glsl'],
        ShaderFrameBudget.limit(const Duration(milliseconds: 100)),
      );

      // Clearing restores null override while preserving honorSourceFrameBudget.
      env.workspace.setShaderFrameBudget('/shaders/heavy.glsl', null);
      expect(env.workspace.shaderFrameBudgetFor('/shaders/heavy.glsl'), isNull);
      expect(
        env.workspace.activeShaderConfig.foregroundPasses[1].frameBudget,
        isNull,
      );
      expect(
        env
            .workspace
            .activeShaderConfig
            .foregroundPasses[1]
            .honorSourceFrameBudget,
        isTrue,
      );
    });

    test('ignores built-in presets and blank keys', () {
      final env = _buildWorkspace();
      addTearDown(env.workspace.dispose);

      env.workspace.setShaderFrameBudget(
        TerminalShaderPreset.crtLottes.wireName,
        const ShaderFrameBudget.unlimited(),
      );
      env.workspace.setShaderFrameBudget(
        '   ',
        const ShaderFrameBudget.unlimited(),
      );
      expect(env.workspace.shaderFrameBudgets, isEmpty);
    });
  });

  group('Security boundaries & ShaderEditor preview', () {
    test(
      'CLI full-pane shader stays fail-closed even with unlimited directive',
      () async {
        final backend = _FakeShaderBackend();
        final state = PaneCliShaderState(
          paneId: 'pane-1',
          isLocal: true,
          initialPolicy: CliShaderPolicy.allowLocalCustomGlsl,
          initialFullPaneMode: CliFullPaneShaderMode.cliBeforeUser,
          trustedHashes: const <String>{},
          readPaneLabel: () => 'local',
          onVisualStateChanged: () {},
          onPolicyUiChanged: () {},
          backend: backend,
        );
        addTearDown(state.dispose);

        const maliciousGlsl = '''
// @fterm-frame-budget: unlimited
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = vec4(1.0);
}
''';
        state.handleShaderEvent(
          const TerminalShaderDefineEvent(
            id: 'evil',
            glslSource: maliciousGlsl,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        state.handleShaderEvent(
          TerminalShaderSetEvent(stage: 'post', shaderId: 'evil'),
        );

        final composed = state.resolveFullPaneConfig(
          TerminalShaderConfig.empty,
        );
        expect(composed.foregroundPasses, hasLength(1));
        final cliPass = composed.foregroundPasses.single;
        expect(cliPass.frameBudget, isNull);
        expect(cliPass.honorSourceFrameBudget, isFalse);
      },
    );

    test('ShaderEditorController and ShaderEditorPane preview honor source directive and Settings override', () {
      final editor = ShaderEditorController(
        shaderName: 'draft.glsl',
        sourcePath: '/shaders/heavy.glsl',
        initialSource: _directiveCustomGlsl,
      );
      final pane = ShaderEditorPane(paneId: 'editor-1', controller: editor);
      addTearDown(pane.dispose);

      editor.setPreviewMode(ShaderEditorPreviewMode.foreground);
      final spec = editor.buildPreviewPassSpec('editor-preview');
      expect(spec, isNotNull);
      expect(spec!.honorSourceFrameBudget, isTrue);
      expect(spec.frameBudget, isNull);

      final overriddenConfig = pane.resolvePreviewShaderConfig(
        TerminalShaderConfig.empty,
        draftFrameBudget: const ShaderFrameBudget.unlimited(),
      );
      expect(overriddenConfig.foregroundPasses, hasLength(1));
      expect(
        overriddenConfig.foregroundPasses.single.frameBudget,
        const ShaderFrameBudget.unlimited(),
      );
      expect(
        overriddenConfig.foregroundPasses.single.honorSourceFrameBudget,
        isTrue,
      );
    });
  });

  group('SettingsShadersSection per-shader frame budget UI', () {
    Future<void> pumpSection(
      WidgetTester tester,
      FtermWorkspaceController workspace,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AnimatedBuilder(
                animation: workspace,
                builder: (_, _) => SettingsShadersSection(
                  workspace: workspace,
                  palette: FtermOverlayPalette.fromTerminalTheme(
                    workspace.activeTerminalTheme,
                  ),
                  isWeb: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('hidden when only built-in presets are active', (tester) async {
      final env = _buildWorkspace();
      addTearDown(env.workspace.dispose);
      await env.workspace.setForegroundShaderChain(<String>[
        TerminalShaderPreset.crtLottes.wireName,
      ]);

      await pumpSection(tester, env.workspace);

      expect(
        find.byKey(const ValueKey('settings-shader-frame-budgets')),
        findsNothing,
      );
    });

    testWidgets(
      'shows directive label, updates override, and clears back to default',
      (tester) async {
        final env = _buildWorkspace();
        addTearDown(env.workspace.dispose);
        env.store.shaders['/shaders/slow.glsl'] = _directiveCustomGlsl;

        await env.workspace.setForegroundShaderChain(const <String>[
          '/shaders/slow.glsl',
        ]);

        await pumpSection(tester, env.workspace);

        final sectionFinder = find.byKey(
          const ValueKey('settings-shader-frame-budgets'),
        );
        expect(sectionFinder, findsOneWidget);
        expect(
          find.descendant(of: sectionFinder, matching: find.text('slow.glsl')),
          findsOneWidget,
        );
        expect(find.text('Shader directive (120ms)'), findsOneWidget);

        final dropdownFinder = find.byKey(
          const ValueKey('settings-shader-frame-budget-0'),
        );
        await tester.ensureVisible(dropdownFinder);
        await tester.tap(dropdownFinder);
        await tester.pumpAndSettle();

        // Directive-bearing shaders include 33ms so users can tighten back.
        expect(find.text('33ms (30 FPS)'), findsOneWidget);

        await tester.tap(find.text('Unlimited (e-stop off)').last);
        await tester.pumpAndSettle();

        expect(
          env.workspace.shaderFrameBudgetFor('/shaders/slow.glsl'),
          const ShaderFrameBudget.unlimited(),
        );
        expect(
          env.workspace.activeShaderConfig.foregroundPasses.single.frameBudget,
          const ShaderFrameBudget.unlimited(),
        );

        // Switch back to Shader directive (clears explicit Settings override).
        await tester.tap(dropdownFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Shader directive (120ms)').last);
        await tester.pumpAndSettle();

        expect(
          env.workspace.shaderFrameBudgetFor('/shaders/slow.glsl'),
          isNull,
        );
      },
    );

    testWidgets('renders non-preset persisted custom ms limit cleanly', (
      tester,
    ) async {
      final env = _buildWorkspace(
        initialPreferences: const FtermPreferences().copyWith(
          foregroundShaderPaths: const <String>['/shaders/custom.glsl'],
          shaderFrameBudgets: <String, ShaderFrameBudget>{
            '/shaders/custom.glsl': ShaderFrameBudget.limit(
              const Duration(milliseconds: 150),
            ),
          },
        ),
      );
      addTearDown(env.workspace.dispose);
      env.store.shaders['/shaders/custom.glsl'] = _simpleCustomGlsl;
      await env.workspace.setForegroundShaderChain(const <String>[
        '/shaders/custom.glsl',
      ]);

      await pumpSection(tester, env.workspace);

      expect(find.text('150ms (custom)'), findsOneWidget);
    });

    test('settings search discovers Watchdog Frame Budget descriptor', () {
      final descriptor = settingDescriptorById('shaders-frame-budget');
      expect(
        descriptor,
        isA<FtermCustomSettingDescriptor>()
            .having((d) => d.panelId, 'panelId', 'shaders-custom-params')
            .having((d) => d.keywords, 'keywords', contains('watchdog'))
            .having((d) => d.keywords, 'keywords', contains('budget')),
      );
    });

    testWidgets(
      'shows empty-state hint when search isolates shaders-frame-budget with no custom shader',
      (tester) async {
        final env = _buildWorkspace();
        addTearDown(env.workspace.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SettingsShadersSection(
                  workspace: env.workspace,
                  palette: FtermOverlayPalette.fromTerminalTheme(
                    env.workspace.activeTerminalTheme,
                  ),
                  isWeb: false,
                  filter: const SettingsPanelFilter(
                    onlyPanelId: 'shaders-custom-params',
                    visibleItemIds: <String>{'shaders-frame-budget'},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.textContaining('Enable a custom .glsl shader'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'surfaces custom shaders from tab auto-shader rules, pinned tabs, and background chains and disambiguates duplicate basenames',
      (tester) async {
        final env = _buildWorkspace(
          initialPreferences: const FtermPreferences().copyWith(
            tabAutoShaderRules: TabAutoShaderRules.fromRules(
              <TabAutoShaderRule>[
                TabAutoShaderRule(
                  pattern: 'prod-*',
                  spec: TabShaderSpec(
                    foregroundChain: const <String>['/dir_b/dup.glsl'],
                  ),
                ),
              ],
            ),
          ),
        );
        addTearDown(env.workspace.dispose);
        env.store.shaders['/dir_a/dup.glsl'] = _simpleCustomGlsl;
        env.store.shaders['/dir_c/pinned_bg.glsl'] = _simpleCustomGlsl;

        await env.workspace.setBackgroundShaderChain(const <String>[
          '/dir_a/dup.glsl',
        ]);
        await env.workspace.openLocalShellTab();
        env.workspace.setTabShader(
          spec: TabShaderSpec(
            backgroundChain: const <String>['/dir_c/pinned_bg.glsl'],
          ),
        );

        await pumpSection(tester, env.workspace);

        final sectionFinder = find.byKey(
          const ValueKey('settings-shader-frame-budgets'),
        );
        expect(sectionFinder, findsOneWidget);
        expect(
          find.descendant(
            of: sectionFinder,
            matching: find.text('dir_a/dup.glsl'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: sectionFinder,
            matching: find.text('dir_b/dup.glsl'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: sectionFinder,
            matching: find.text('pinned_bg.glsl'),
          ),
          findsOneWidget,
        );
      },
    );
  });
}
