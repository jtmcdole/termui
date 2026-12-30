import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/automation/automation_models.dart';
import 'package:fterm/src/automation/automation_router.dart';
import 'package:fterm/src/commands/fterm_capability_context.dart';
import 'package:fterm/src/commands/settings_descriptors.dart';
import 'package:fterm/src/desktop_launch_env.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/palette/palette_command_registry.dart';
import 'package:fterm/src/ui/settings/settings_catalog.dart';
import 'package:fterm/src/ui/settings/settings_sections.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver_io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_pty/termui_pty.dart';

final class _MemStorage implements SettingsStorage {
  final Map<String, String> data = <String, String>{};

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) => data[key] = value;
}

final class _FakePort implements TerminalPort {
  @override
  final String id;
  final tui.Buffer _buf = tui.Buffer.blank(80, 24);
  final Completer<int> _exit = Completer<int>();

  _FakePort(this.id);

  @override
  tui.Buffer get buffer => _buf;
  @override
  int get cols => _buf.width;
  @override
  int get rows => _buf.height;
  @override
  (int cols, int rows) get activePtySize => (_buf.width, _buf.height);
  @override
  CursorStateData get cursor => CursorStateData.origin;
  @override
  TerminalPortModes get modes => TerminalPortModes.defaults;
  @override
  ScrollbackWindowData get scrollbackWindow =>
      (clearSeq: 0, oldestLine: 0, totalLines: 0);
  @override
  int get renderRevision => 0;
  @override
  int get fullSyncRevision => 0;
  @override
  List<DirtyCellSpan> get dirtySpans => const <DirtyCellSpan>[];
  @override
  String get windowTitle => 'zsh';
  @override
  String? get workingDirectory => null;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  void addListener(void Function() listener) {}
  @override
  void removeListener(void Function() listener) {}
  @override
  void addTitleListener(void Function(String title) listener) {}
  @override
  void removeTitleListener(void Function(String title) listener) {}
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
    if (!_exit.isCompleted) _exit.complete(0);
  }
}

final class _FakeScrollbackPaneHost implements ScrollbackConfigurablePaneHost {
  @override
  final String id;
  @override
  final TerminalPort port;
  final List<int> appliedLimits = <int>[];
  final StreamController<LocalShareSnapshot> _share =
      StreamController<LocalShareSnapshot>.broadcast();

  _FakeScrollbackPaneHost(this.id, int initialMaxScrollback)
    : port = _FakePort('port-$id') {
    appliedLimits.add(initialMaxScrollback);
  }

  @override
  Future<int> get exitCode => port.exitCode;
  @override
  LocalShareSnapshot get shareSnapshot => LocalShareSnapshot.unshared;
  @override
  Stream<LocalShareSnapshot> get shareUpdates => _share.stream;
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
  void setColorScheme(tui.TerminalBrightness brightness) {}
  @override
  void setMaxScrollbackLines(int maxLines) => appliedLimits.add(maxLines);
  @override
  bool isLiveRowWrapped(int row) => false;
  @override
  Future<void> dispose() async {
    await port.dispose();
    await _share.close();
  }
}

final class _FakeLocalDriver implements LocalHostDriver {
  final List<LocalShellConfig> openedConfigs = <LocalShellConfig>[];
  final List<_FakeScrollbackPaneHost> hosts = <_FakeScrollbackPaneHost>[];
  final bool supported;

  _FakeLocalDriver({this.supported = true});

  @override
  bool get isSupported => supported;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    openedConfigs.add(config);
    final host = _FakeScrollbackPaneHost(
      'local-${hosts.length + 1}',
      config.maxScrollbackLines,
    );
    hosts.add(host);
    return host;
  }

  @override
  Future<void> dispose() async {
    for (final h in hosts) {
      await h.dispose();
    }
  }
}

final class _FakeRoutedBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exit = Completer<int>();

  void emitOutput(String text) {
    if (!_output.isClosed) {
      _output.add(Uint8List.fromList(utf8.encode(text)));
    }
  }

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List bytes) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exit.isCompleted) _exit.complete(0);
  }

  @override
  Future<void> dispose() async {
    kill();
    await _output.close();
  }
}

FtermWorkspaceController _buildWorkspace({
  required _MemStorage storage,
  LocalHostDriver? driver,
  CastLaunchConfig? launchConfig,
  CastClientRepository? repository,
}) {
  final config =
      launchConfig ??
      CastLaunchConfig(
        serverUri: Uri.parse('wss://relay.example/v1/client'),
        token: 'secret',
      );
  final repo =
      repository ??
      CastClientRepository(
        transport: WsClientTransport(
          serverUri: config.serverUri,
          token: config.token,
        ),
        enableReconnect: false,
      );
  return FtermWorkspaceController(
    launchConfig: config,
    repository: repo,
    localHostDriver: driver ?? _FakeLocalDriver(),
    audioController: FtermAudioController(
      initialMuted: false,
      requireUserGesture: false,
    ),
    storage: storage,
    resizeDebounce: Duration.zero,
  );
}

void main() {
  group('FtermPreferences.scrollbackLines', () {
    test('defaults to 5000, clamps 0..100000, and persists in JSON', () {
      expect(FtermPreferences.defaultScrollbackLines, equals(5000));
      expect(FtermPreferences.minScrollbackLines, equals(0));
      expect(FtermPreferences.maxScrollbackLines, equals(100000));
      expect(FtermPreferences.defaults.scrollbackLines, equals(5000));
      expect(FtermPreferences.defaults.effectiveScrollbackLines, equals(5000));

      final clampedHigh = FtermPreferences.defaults.copyWith(
        scrollbackLines: 250000,
      );
      expect(clampedHigh.scrollbackLines, equals(100000));

      final clampedLow = FtermPreferences.defaults.copyWith(
        scrollbackLines: -50,
      );
      expect(clampedLow.scrollbackLines, equals(0));

      final custom = FtermPreferences.defaults.copyWith(scrollbackLines: 25000);
      final encoded = custom.toJsonString();
      expect(encoded, contains('"scrollbackLines":25000'));
      final roundTripped = FtermPreferences.fromJsonString(encoded);
      expect(roundTripped.scrollbackLines, equals(25000));
      expect(roundTripped, equals(custom));
      expect(roundTripped.hashCode, equals(custom.hashCode));

      // Zero is persisted explicitly so disabled scrollback survives reload.
      final zeroEncoded = clampedLow.toJsonString();
      expect(zeroEncoded, contains('"scrollbackLines":0'));
      expect(
        FtermPreferences.fromJsonString(zeroEncoded).scrollbackLines,
        equals(0),
      );

      // Malformed / out-of-range JSON values fall back or clamp cleanly.
      expect(
        FtermPreferences.fromJsonString('{"scrollbackLines":"not-a-number"}')
            .scrollbackLines,
        equals(5000),
      );
      expect(
        FtermPreferences.fromJsonString('{"scrollbackLines":999999}')
            .scrollbackLines,
        equals(100000),
      );
      expect(
        FtermPreferences.fromJsonString('{"scrollbackLines":-10}')
            .scrollbackLines,
        equals(0),
      );

      // Default 5000 is omitted from JSON cleanly.
      expect(
        FtermPreferences.defaults.toJsonString(),
        isNot(contains('scrollbackLines')),
      );
    });
  });

  group('DesktopLaunchOverrides --scrollback-lines', () {
    test('parses CLI flag and env fallback, validates range, and preserves in relaunchArgs', () {
      final fromCli = parseDesktopLaunchOverrides(
        args: const ['--scrollback-lines', '25000'],
        environment: const {'FTERM_SCROLLBACK_LINES': '1000'},
      );
      expect(fromCli.scrollbackLines, equals(25000));
      expect(fromCli.cliScrollbackLines, equals(25000));
      expect(
        fromCli.relaunchArgs,
        containsAllInOrder(['--scrollback-lines', '25000']),
      );

      final fromCliEquals = parseDesktopLaunchOverrides(
        args: const ['--scrollback-lines=0'],
      );
      expect(fromCliEquals.scrollbackLines, equals(0));
      expect(fromCliEquals.cliScrollbackLines, equals(0));
      expect(
        fromCliEquals.relaunchArgs,
        containsAllInOrder(['--scrollback-lines', '0']),
      );

      final fromFtermEnv = parseDesktopLaunchOverrides(
        environment: const {
          'FTERM_SCROLLBACK_LINES': '12000',
          'TERMUI_CAST_SCROLLBACK_LINES': '8000',
        },
      );
      expect(fromFtermEnv.scrollbackLines, equals(12000));
      expect(fromFtermEnv.cliScrollbackLines, isNull);
      expect(fromFtermEnv.relaunchArgs, isEmpty);

      final fromCastEnv = parseDesktopLaunchOverrides(
        environment: const {'TERMUI_CAST_SCROLLBACK_LINES': '8000'},
      );
      expect(fromCastEnv.scrollbackLines, equals(8000));
      expect(fromCastEnv.cliScrollbackLines, isNull);

      // resolveCastLaunchConfig preserves env-only scrollbackLines even when
      // no other desktop override is set.
      final resolved = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///fterm'),
        environment: const {'FTERM_SCROLLBACK_LINES': '18000'},
      );
      expect(resolved.scrollbackLines, equals(18000));

      for (final badArgs in const <List<String>>[
        ['--scrollback-lines', '-1'],
        ['--scrollback-lines', '100001'],
        ['--scrollback-lines', 'abc'],
        ['--scrollback-lines', '   '],
        ['--scrollback-lines='],
      ]) {
        expect(
          () => parseDesktopLaunchOverrides(args: badArgs),
          throwsFormatException,
          reason: 'Expected FormatException for $badArgs',
        );
      }
      expect(
        () => parseDesktopLaunchOverrides(
          environment: const {'FTERM_SCROLLBACK_LINES': '100001'},
        ),
        throwsFormatException,
      );
      expect(
        () => parseDesktopLaunchOverrides(
          environment: const {'TERMUI_CAST_SCROLLBACK_LINES': 'nope'},
        ),
        throwsFormatException,
      );
    });
  });

  group('FtermWorkspaceController unified scrollback wiring', () {
    test('passes scrollbackLines to new local shells, live-updates open panes and remote client cache, and registers setting descriptor', () async {
      final storage = _MemStorage();
      final driver = _FakeLocalDriver();
      final repo = CastClientRepository(
        transport: WsClientTransport(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
        ),
        enableReconnect: false,
      );
      final ws = _buildWorkspace(
        storage: storage,
        driver: driver,
        repository: repo,
      );
      addTearDown(() async {
        await ws.dispose();
        await driver.dispose();
      });

      // Open a local shell -> gets default 5000.
      expect(repo.maxScrollbackCachedRows, equals(5000));
      await ws.openLocalShellTab();
      expect(driver.openedConfigs.single.maxScrollbackLines, equals(5000));

      // Update preference -> persists, live-updates open local pane & remote client cache.
      ws.setScrollbackLines(30000);
      expect(ws.effectiveScrollbackLines, equals(30000));
      expect(driver.hosts.single.appliedLimits.last, equals(30000));
      expect(repo.maxScrollbackCachedRows, equals(30000));

      // New local shell picks up the updated preference.
      await ws.openLocalShellTab();
      expect(driver.openedConfigs.last.maxScrollbackLines, equals(30000));

      // Descriptor is registered for Settings Search & Command Palette.
      expect(settingDescriptorById('system-scrollback-lines'), isNotNull);
    });

    test('applies launchConfig.scrollbackLines session override until explicitly changed in settings', () async {
      final storage = _MemStorage();
      final driver = _FakeLocalDriver();
      final ws = _buildWorkspace(
        storage: storage,
        driver: driver,
        launchConfig: CastLaunchConfig(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
          scrollbackLines: 25000,
        ),
      );
      addTearDown(() async {
        await ws.dispose();
        await driver.dispose();
      });

      expect(ws.effectiveScrollbackLines, equals(25000));
      expect(ws.preferences.scrollbackLines, equals(5000));
      expect(ws.repository.maxScrollbackCachedRows, equals(25000));

      await ws.openLocalShellTab();
      expect(driver.openedConfigs.single.maxScrollbackLines, equals(25000));

      // Selecting 5000 (matching persisted default) still clears the launch
      // override and live-updates open panes + repository cache.
      ws.setScrollbackLines(5000);
      expect(ws.effectiveScrollbackLines, equals(5000));
      expect(driver.hosts.single.appliedLimits.last, equals(5000));
      expect(ws.repository.maxScrollbackCachedRows, equals(5000));

      // Verify updatePreferences preserves session override on unrelated edits,
      // clears it when scrollbackLines changes, and resetSettingsToDefaults
      // clears any active session override.
      final wsWithOverride = _buildWorkspace(
        storage: _MemStorage(),
        driver: _FakeLocalDriver(),
        launchConfig: CastLaunchConfig(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
          scrollbackLines: 25000,
        ),
      );
      addTearDown(wsWithOverride.dispose);
      wsWithOverride.updatePreferences(
        wsWithOverride.preferences.copyWith(audioMuted: true),
      );
      expect(wsWithOverride.effectiveScrollbackLines, equals(25000));
      wsWithOverride.updatePreferences(
        wsWithOverride.preferences.copyWith(scrollbackLines: 12000),
      );
      expect(wsWithOverride.effectiveScrollbackLines, equals(12000));
      expect(wsWithOverride.repository.maxScrollbackCachedRows, equals(12000));

      final wsForReset = _buildWorkspace(
        storage: _MemStorage(),
        driver: _FakeLocalDriver(),
        launchConfig: CastLaunchConfig(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
          scrollbackLines: 40000,
        ),
      );
      addTearDown(wsForReset.dispose);
      expect(wsForReset.effectiveScrollbackLines, equals(40000));
      wsForReset.resetSettingsToDefaults();
      expect(wsForReset.effectiveScrollbackLines, equals(5000));
      expect(wsForReset.repository.maxScrollbackCachedRows, equals(5000));
    });

    test('IoLocalHostDriver configures initial scrollback and live-resizes open PTY session', () async {
      final router = PtyRouter();
      final backends = <_FakeRoutedBackend>[];
      final driver = IoLocalHostDriver(
        router: router,
        backendFactory:
            ({
              required executable,
              required arguments,
              required initialCols,
              required initialRows,
              required pixelWidth,
              required pixelHeight,
              workingDirectory,
              environment,
              required readBufferSize,
            }) {
              final backend = _FakeRoutedBackend();
              backends.add(backend);
              return backend;
            },
        ensureConPtyReady: ({
          bool download = false,
          void Function(String)? onWarning,
        }) async => null,
      );
      final ws = _buildWorkspace(storage: _MemStorage(), driver: driver);
      addTearDown(() async {
        await ws.dispose();
        await driver.dispose();
      });

      ws.setScrollbackLines(100);
      await ws.openLocalShellTab();
      final host = ws.focusedPane!.localHost!;
      expect(host, isA<ScrollbackConfigurablePaneHost>());

      // Emit 50 lines into a 24-row terminal -> creates scrollback rows.
      final pane = ws.focusedPane!;
      final lines = <String>[for (var i = 0; i < 50; i++) 'line-$i\r\n'];
      backends.single.emitOutput(lines.join());
      await Future<void>.delayed(Duration.zero);
      expect(host.port.scrollbackWindow.totalLines, greaterThan(10));

      // Scroll back into history before shrinking to verify offset clamping.
      pane.scrollLines(10);
      expect(pane.scrollOffsetLines, equals(10));

      // Live-shrink scrollback to 5 -> retained lines and scrollOffset cap at 5.
      ws.setScrollbackLines(5);
      final windowAfterShrink = host.port.scrollbackWindow;
      expect(
        windowAfterShrink.totalLines - windowAfterShrink.oldestLine,
        lessThanOrEqualTo(5),
      );
      expect(pane.scrollOffsetLines, lessThanOrEqualTo(5));

      // Live-shrink to 0 -> scrollback disabled and scrollOffset clamps to 0.
      ws.setScrollbackLines(0);
      final windowZero = host.port.scrollbackWindow;
      expect(windowZero.totalLines - windowZero.oldestLine, equals(0));
      expect(pane.scrollOffsetLines, equals(0));

      // Sharing a local pane clamps out-of-range live session scrollback cleanly
      // into CasterConfig without throwing ArgumentError.
      router.sessions.values.single.setMaxScrollbackLines(250000);
      final ch = StreamChannelController<Uint8List>();
      final registered = Completer<RegisterSessionFrame>();
      final sub = ch.foreign.stream.listen((raw) {
        final msg = BufferFrameCodec.decode(raw);
        if (msg is AuthFrame) {
          ch.foreign.sink.add(
            BufferFrameCodec.encode(const AuthAcceptedFrame(role: .caster)),
          );
        } else if (msg is RegisterSessionFrame && !registered.isCompleted) {
          registered.complete(msg);
        }
      });
      addTearDown(() async {
        await host.stopShare();
        await sub.cancel();
        unawaited(ch.foreign.sink.close());
      });
      await host.startShare(
        serverUri: Uri.parse('ws://127.0.0.1:8420/v1/caster'),
        casterToken: 'caster-tok',
        title: 'shared-shell',
        channelOpener: () async => ch.local,
      );
      final reg = await registered.future.timeout(const Duration(seconds: 3));
      expect(reg.title, equals('shared-shell'));
    });

    test('reloadSettingsFromStorage clears session override only when stored scrollbackLines changes on disk', () async {
      final storage = _MemStorage();
      final ws = _buildWorkspace(
        storage: storage,
        driver: _FakeLocalDriver(),
        launchConfig: CastLaunchConfig(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
          scrollbackLines: 25000,
        ),
      );
      addTearDown(ws.dispose);
      expect(ws.effectiveScrollbackLines, equals(25000));

      // Disk edit to unrelated preference keeps session override active.
      saveStoredPreferences(
        storage,
        const FtermPreferences(audioMuted: true, scrollbackLines: 5000),
      );
      expect(ws.reloadSettingsFromStorage(), isTrue);
      expect(ws.effectiveScrollbackLines, equals(25000));

      // Disk edit to scrollbackLines clears session override and applies new value.
      saveStoredPreferences(
        storage,
        const FtermPreferences(audioMuted: true, scrollbackLines: 18000),
      );
      expect(ws.reloadSettingsFromStorage(), isTrue);
      expect(ws.effectiveScrollbackLines, equals(18000));
      expect(ws.repository.maxScrollbackCachedRows, equals(18000));
    });

    test('AutomationRouter POST /v1/tabs/spawn forwards effectiveScrollbackLines into LocalShellConfig', () async {
      final driver = _FakeLocalDriver();
      final ws = _buildWorkspace(storage: _MemStorage(), driver: driver);
      addTearDown(() async {
        await ws.dispose();
        await driver.dispose();
      });
      ws.setScrollbackLines(33000);

      final router = AutomationRouter(
        workspace: ws,
        windowBridge: const UnsupportedAutomationWindowBridge(),
        readPointerDispatcher: () => null,
        awaitFrameSettle: () async {},
      );
      final res = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/tabs/spawn',
          body: <String, Object?>{'cwd': '/tmp'},
        ),
      );
      expect(res.statusCode, equals(200));
      expect(driver.openedConfigs.single.maxScrollbackLines, equals(33000));
    });

    test('forwards effectiveScrollbackLines on wss:// remote spawn only when relay advertises allowScrollbackOverride', () async {
      Future<SpawnSessionFrame> captureSpawnFrame({
        required Uri serverUri,
        required bool relayAllowsOverride,
        required int configuredLines,
      }) async {
        final ch = StreamChannelController<Uint8List>();
        final clientSent = <CastMessage>[];
        final sub = ch.foreign.stream.listen((bytes) {
          final msg = BufferFrameCodec.decode(bytes);
          clientSent.add(msg);
          if (msg is AuthFrame) {
            ch.foreign.sink
              ..add(
                BufferFrameCodec.encode(
                  AuthAcceptedFrame(
                    role: .client,
                    allowScrollbackOverride: relayAllowsOverride,
                  ),
                ),
              )
              ..add(
                BufferFrameCodec.encode(
                  const SessionDirectoryFrame(
                    sessions: <SessionSummary>[
                      SessionSummary(
                        id: SessionId('remote-1'),
                        title: 'zsh',
                        cols: 80,
                        rows: 24,
                        allowSpawn: true,
                      ),
                    ],
                  ),
                ),
              );
          }
        });
        final repo = CastClientRepository(
          transport: WsClientTransport(
            serverUri: serverUri,
            token: 'secret-token',
            channelFactory: () async => ch.local,
          ),
          enableReconnect: false,
        );
        final ws = _buildWorkspace(
          storage: _MemStorage(),
          driver: _FakeLocalDriver(supported: false),
          launchConfig: CastLaunchConfig(
            serverUri: serverUri,
            token: 'secret-token',
          ),
          repository: repo,
        );
        try {
          ws.setScrollbackLines(configuredLines);
          await repo.connect();
          await Future<void>.delayed(Duration.zero);
          expect(
            ws.requestRemoteShellSpawn((
              connectionId: ws.relayManager.primaryConnectionId!,
              sessionId: const SessionId('remote-1'),
            )),
            isTrue,
          );
          await Future<void>.delayed(Duration.zero);
          return clientSent.whereType<SpawnSessionFrame>().single;
        } finally {
          await ws.dispose();
          await sub.cancel();
          unawaited(ch.foreign.sink.close());
        }
      }

      final allowedFrame = await captureSpawnFrame(
        serverUri: Uri.parse('wss://relay.example/v1/client'),
        relayAllowsOverride: true,
        configuredLines: 42000,
      );
      expect(allowedFrame.sessionId, equals(const SessionId('remote-1')));
      expect(allowedFrame.maxScrollbackLines, equals(42000));

      final deniedByRelay = await captureSpawnFrame(
        serverUri: Uri.parse('wss://relay.example/v1/client'),
        relayAllowsOverride: false,
        configuredLines: 42000,
      );
      expect(deniedByRelay.maxScrollbackLines, isNull);

      final deniedOverPlainWs = await captureSpawnFrame(
        serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
        relayAllowsOverride: true,
        configuredLines: 42000,
      );
      expect(deniedOverPlainWs.maxScrollbackLines, isNull);
    });
  });

  group('Settings UI, Search & Command Palette', () {
    Future<void> pumpSystemSection(
      WidgetTester tester, {
      required FtermWorkspaceController ws,
      required bool isWeb,
    }) async {
      final palette = FtermOverlayPalette.fromTerminalTheme(
        ws.activeTerminalTheme,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: .linux),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: ws.chromeNotifier,
                builder: (_, _) => SettingsSystemSection(
                  workspace: ws,
                  palette: palette,
                  isWeb: isWeb,
                  platformOverride: .linux,
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
      'renders scrollback slider and inline numeric input on Desktop, updates live, validates bounds, and persists across reload',
      (tester) async {
        final storage = _MemStorage();
        final driver = _FakeLocalDriver();
        final ws = _buildWorkspace(storage: storage, driver: driver);
        addTearDown(() async {
          await ws.dispose();
          await driver.dispose();
        });

        await ws.openLocalShellTab();
        await pumpSystemSection(tester, ws: ws, isWeb: false);

        // Slider, inline numeric input, and desktop-aware hint are visible.
        final sliderFinder = find.byKey(
          const ValueKey('settings-scrollback-lines-slider'),
        );
        final inputFinder = find.byKey(
          const ValueKey('settings-scrollback-lines-input'),
        );
        expect(sliderFinder, findsOneWidget);
        expect(inputFinder, findsOneWidget);
        expect(tester.widget<Slider>(sliderFinder).value, equals(5000));
        expect(tester.widget<TextField>(inputFinder).controller!.text, '5000');

        final hintText = tester
            .widget<Text>(
              find.byKey(const ValueKey('settings-scrollback-lines-hint')),
            )
            .data!;
        expect(hintText, contains('local shell retention'));
        expect(hintText, contains('termui_cast --scrollback-lines'));
        expect(hintText, contains('wss://'));

        // Slider drag preview updates text field without mutating live
        // scrollback until onChangeEnd fires.
        final slider = tester.widget<Slider>(sliderFinder);
        slider.onChanged!(10000);
        await tester.pump();
        expect(tester.widget<TextField>(inputFinder).controller!.text, '10000');
        expect(ws.effectiveScrollbackLines, equals(5000));

        slider.onChangeEnd!(10000);
        await tester.pump();
        expect(ws.effectiveScrollbackLines, equals(10000));
        expect(driver.hosts.single.appliedLimits.last, equals(10000));
        expect(ws.repository.maxScrollbackCachedRows, equals(10000));

        // Typing an intermediate valid digit previews on the slider without
        // evicting or mutating live scrollback until submitted or blurred.
        await tester.enterText(inputFinder, '2');
        await tester.pump();
        expect(ws.effectiveScrollbackLines, equals(10000));
        expect(driver.hosts.single.appliedLimits.last, equals(10000));
        expect(tester.widget<Slider>(sliderFinder).value, equals(2));
        expect(
          find.byKey(const ValueKey('settings-scrollback-lines-error')),
          findsNothing,
        );

        // Submitting valid custom numeric value applies live.
        await tester.enterText(inputFinder, '27500');
        await tester.testTextInput.receiveAction(.done);
        await tester.pump();
        expect(ws.effectiveScrollbackLines, equals(27500));
        expect(driver.hosts.single.appliedLimits.last, equals(27500));
        expect(ws.repository.maxScrollbackCachedRows, equals(27500));
        expect(tester.widget<Slider>(sliderFinder).value, equals(27500));
        expect(
          find.byKey(const ValueKey('settings-scrollback-lines-error')),
          findsNothing,
        );

        // Invalid values show validation error and do NOT mutate workspace state.
        await tester.enterText(inputFinder, '150000');
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-scrollback-lines-error')),
          findsOneWidget,
        );
        await tester.testTextInput.receiveAction(.done);
        await tester.pump();
        expect(ws.effectiveScrollbackLines, equals(27500));

        await tester.enterText(inputFinder, '-1');
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-scrollback-lines-error')),
          findsOneWidget,
        );
        expect(ws.effectiveScrollbackLines, equals(27500));

        // Sliding to 0 clears validation error and sets 0.
        final sliderAfterErr = tester.widget<Slider>(sliderFinder);
        sliderAfterErr.onChanged!(0);
        sliderAfterErr.onChangeEnd!(0);
        await tester.pump();
        expect(ws.effectiveScrollbackLines, equals(0));
        expect(tester.widget<TextField>(inputFinder).controller!.text, '0');
        expect(
          find.byKey(const ValueKey('settings-scrollback-lines-error')),
          findsNothing,
        );

        // Typing a custom value and blurring commits and persists across reload.
        await tester.enterText(inputFinder, '12345');
        await tester.pump();
        expect(ws.effectiveScrollbackLines, equals(0));
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        expect(ws.effectiveScrollbackLines, equals(12345));
        await tester.pump(const Duration(milliseconds: 500));

        final reloaded = _buildWorkspace(
          storage: storage,
          driver: _FakeLocalDriver(),
        );
        addTearDown(reloaded.dispose);
        expect(reloaded.effectiveScrollbackLines, equals(12345));
        expect(reloaded.repository.maxScrollbackCachedRows, equals(12345));
      },
    );

    testWidgets(
      'renders scrollback slider on Web with Web-specific hint and exposes Palette + Settings Search entries',
      (tester) async {
        final storage = _MemStorage();
        final ws = _buildWorkspace(
          storage: storage,
          driver: _FakeLocalDriver(supported: false),
        );
        addTearDown(ws.dispose);

        await pumpSystemSection(tester, ws: ws, isWeb: true);

        expect(
          find.byKey(const ValueKey('settings-scrollback-lines-slider')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings-scrollback-lines-input')),
          findsOneWidget,
        );
        final hintText = tester
            .widget<Text>(
              find.byKey(const ValueKey('settings-scrollback-lines-hint')),
            )
            .data!;
        expect(hintText, isNot(contains('local shell retention')));
        expect(hintText, contains('remote client scrollback cache'));
        expect(hintText, contains('termui_cast --scrollback-lines'));

        // Verify Settings Search finds the scrollback slider on Web and Desktop.
        const webCaps = FtermCapabilityContext(
          isWeb: true,
          platform: .linux,
          isDesktopHost: false,
          supportsUpdates: false,
        );
        final searchResult = SettingsCatalog.search(
          'scrollback',
          capabilities: webCaps,
        );
        final matchedIds = <String>{
          for (final panel in searchResult.panelMatches)
            ...panel.matchedItemIds,
        };
        expect(matchedIds, contains('system-scrollback-lines'));

        // Verify Command Palette exposes an inline slider command.
        final commands = buildPaletteCommands(
          PaletteContext(
            workspace: ws,
            isWeb: true,
            platform: .linux,
            isDesktopHost: false,
            supportsUpdates: false,
          ),
        );
        final sliderCmd = commands.firstWhere(
          (item) => item.id == 'system.scrollback_lines',
        );
        expect(sliderCmd.slider, isNotNull);
        sliderCmd.slider!.onChanged(50000);
        expect(ws.effectiveScrollbackLines, equals(50000));
        expect(ws.repository.maxScrollbackCachedRows, equals(50000));
      },
    );

    testWidgets(
      'pressing Enter persists an active CLI/env startup scrollback override into storage',
      (tester) async {
        final storage = _MemStorage();
        final ws = _buildWorkspace(
          storage: storage,
          driver: _FakeLocalDriver(),
          launchConfig: CastLaunchConfig(
            serverUri: Uri.parse('wss://relay.example/v1/client'),
            token: 'secret',
            scrollbackLines: 25000,
          ),
        );
        addTearDown(ws.dispose);
        expect(ws.effectiveScrollbackLines, equals(25000));
        expect(ws.preferences.scrollbackLines, equals(5000));

        await pumpSystemSection(tester, ws: ws, isWeb: false);
        final inputFinder = find.byKey(
          const ValueKey('settings-scrollback-lines-input'),
        );
        await tester.ensureVisible(inputFinder);
        await tester.tap(inputFinder);
        await tester.pump();
        await tester.testTextInput.receiveAction(.done);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(ws.preferences.scrollbackLines, equals(25000));
        final reloaded = _buildWorkspace(
          storage: storage,
          driver: _FakeLocalDriver(),
        );
        addTearDown(reloaded.dispose);
        expect(reloaded.effectiveScrollbackLines, equals(25000));
      },
    );
  });
}
