import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/automation/automation_models.dart';
import 'package:fterm/src/automation/automation_router.dart';
import 'package:fterm/src/commands/fterm_capability_context.dart';
import 'package:fterm/src/commands/settings_descriptors.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/settings/settings_catalog.dart';
import 'package:fterm/src/ui/settings/settings_sections.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver_io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_flutter/termui_flutter.dart'
    show DisabledShaderBackend, TerminalShaderController;
import 'package:termui_pty/termui_pty.dart';

final class _MemStorage implements SettingsStorage {
  final Map<String, String> _map = <String, String>{};

  @override
  String? getItem(String key) => _map[key];

  @override
  void setItem(String key, String value) => _map[key] = value;
}

final class _FakeRoutedBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exit = Completer<int>();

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

FtermWorkspaceController _createWorkspace({
  required _MemStorage storage,
  required IoLocalHostDriver driver,
}) {
  final transport = WsClientTransport(
    serverUri: CastLaunchConfig.defaultServerUri,
    token: '',
  );
  return FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: false),
    repository: CastClientRepository(transport: transport),
    localHostDriver: driver,
    audioController: FtermAudioController(
      initialMuted: false,
      requireUserGesture: false,
    ),
    storage: storage,
    resizeDebounce: Duration.zero,
    shaderController: TerminalShaderController(
      backendFactory: (_) => const DisabledShaderBackend(),
    ),
  );
}

IoLocalHostDriver _recordingDriver(List<int> recordedReadBufferSizes) =>
    IoLocalHostDriver(
      router: PtyRouter(),
      isWindows: false,
      downloadConPty: false,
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
            recordedReadBufferSizes.add(readBufferSize);
            return _FakeRoutedBackend();
          },
      ensureConPtyReady: ({
        bool download = false,
        void Function(String)? onWarning,
      }) async => null,
    );

void main() {
  group('PTY read buffer setting wiring', () {
    test('FtermWorkspaceController and IoLocalHostDriver forward default and updated readBufferSize to backendFactory', () async {
      final recordedSizes = <int>[];
      final driver = _recordingDriver(recordedSizes);
      final ws = _createWorkspace(storage: _MemStorage(), driver: driver);
      addTearDown(() async {
        await ws.dispose();
        await driver.dispose();
      });

      await ws.openLocalShellTab();
      expect(recordedSizes, equals([128 * 1024]));

      ws.updatePreferences(ws.preferences.copyWith(ptyReadBufferKiB: 512));
      await ws.openLocalShellTab();
      expect(recordedSizes, equals([128 * 1024, 512 * 1024]));

      ws.updatePreferences(ws.preferences.copyWith(ptyReadBufferKiB: 9999));
      await ws.openLocalShellTab();
      expect(recordedSizes, equals([128 * 1024, 512 * 1024, 1024 * 1024]));
    });

    test('AutomationRouter POST /v1/tabs/spawn forwards effectivePtyReadBufferBytes to IoLocalHostDriver backendFactory', () async {
      final recordedSizes = <int>[];
      final driver = _recordingDriver(recordedSizes);
      final ws = _createWorkspace(storage: _MemStorage(), driver: driver);
      addTearDown(() async {
        await ws.dispose();
        await driver.dispose();
      });

      ws.updatePreferences(ws.preferences.copyWith(ptyReadBufferKiB: 384));

      final router = AutomationRouter(
        workspace: ws,
        windowBridge: const UnsupportedAutomationWindowBridge(),
        readPointerDispatcher: () => null,
        awaitFrameSettle: () async {},
      );
      final response = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/tabs/spawn',
          body: <String, Object?>{'cwd': '/tmp'},
        ),
      );
      expect(response.statusCode, equals(200));
      expect(recordedSizes, equals([384 * 1024]));
    });

    testWidgets(
      'SettingsSystemSection renders PTY read buffer slider and updates preferences',
      (tester) async {
        final recordedSizes = <int>[];
        final driver = _recordingDriver(recordedSizes);
        final ws = _createWorkspace(storage: _MemStorage(), driver: driver);
        addTearDown(() async {
          await ws.dispose();
          await driver.dispose();
        });

        expect(settingDescriptorById('system-pty-read-buffer-kib'), isNotNull);

        final palette = FtermOverlayPalette.fromTerminalTheme(
          ws.activeTerminalTheme,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: .linux),
            home: Scaffold(
              body: SingleChildScrollView(
                child: ListenableBuilder(
                  listenable: ws,
                  builder: (_, _) => SettingsSystemSection(
                    workspace: ws,
                    palette: palette,
                    isWeb: false,
                    platformOverride: .linux,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final sliderFinder = find.byKey(
          const ValueKey('settings-pty-read-buffer-kib-slider'),
        );
        final valueFinder = find.byKey(
          const ValueKey('settings-pty-read-buffer-kib-value'),
        );
        expect(sliderFinder, findsOneWidget);
        expect(valueFinder, findsOneWidget);
        expect(find.text('128 KiB'), findsOneWidget);

        final slider = tester.widget<Slider>(sliderFinder);
        expect(slider.min, equals(64.0));
        expect(slider.max, equals(1024.0));
        expect(slider.divisions, equals(15));
        slider.onChanged!(512.0);
        await tester.pump();

        expect(ws.preferences.ptyReadBufferKiB, equals(512));
        expect(find.text('512 KiB'), findsOneWidget);
      },
    );

    test('system-pty-read-buffer-kib descriptor and SettingsCatalog gate visibility to localDesktopShell', () {
      final descriptor = settingDescriptorById('system-pty-read-buffer-kib');
      expect(descriptor, isNotNull);

      const linuxDesktop = FtermCapabilityContext(
        isWeb: false,
        platform: .linux,
        isDesktopHost: true,
        supportsUpdates: true,
      );
      const macDesktop = FtermCapabilityContext(
        isWeb: false,
        platform: .macOS,
        isDesktopHost: true,
        supportsUpdates: true,
      );
      const windowsDesktop = FtermCapabilityContext(
        isWeb: false,
        platform: .windows,
        isDesktopHost: true,
        supportsUpdates: true,
      );
      const webContext = FtermCapabilityContext(
        isWeb: true,
        platform: .linux,
        isDesktopHost: false,
        supportsUpdates: false,
      );
      const desktopWithoutLocalShell = FtermCapabilityContext(
        isWeb: false,
        platform: .linux,
        isDesktopHost: false,
        supportsUpdates: false,
      );

      Set<String> searchIds(FtermCapabilityContext ctx) => <String>{
        for (final panel in SettingsCatalog.search(
          'pty read buffer',
          capabilities: ctx,
        ).panelMatches)
          ...panel.matchedItemIds,
      };

      for (final ctx in [linuxDesktop, macDesktop, windowsDesktop]) {
        expect(descriptor!.isVisibleFor(ctx), isTrue);
        expect(searchIds(ctx), contains('system-pty-read-buffer-kib'));
      }

      for (final ctx in [webContext, desktopWithoutLocalShell]) {
        expect(descriptor!.isVisibleFor(ctx), isFalse);
        expect(searchIds(ctx), isNot(contains('system-pty-read-buffer-kib')));
      }
    });

    testWidgets(
      'SettingsSystemSection hides PTY read buffer slider and caption on Web',
      (tester) async {
        final driver = _recordingDriver(<int>[]);
        final ws = _createWorkspace(storage: _MemStorage(), driver: driver);
        addTearDown(() async {
          await ws.dispose();
          await driver.dispose();
        });

        final palette = FtermOverlayPalette.fromTerminalTheme(
          ws.activeTerminalTheme,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: .linux),
            home: Scaffold(
              body: SingleChildScrollView(
                child: SettingsSystemSection(
                  workspace: ws,
                  palette: palette,
                  isWeb: true,
                  platformOverride: .linux,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('settings-pty-read-buffer-kib-slider')),
          findsNothing,
        );
        expect(
          find.textContaining('PTY reader buffer size per pane'),
          findsNothing,
        );
      },
    );
  });
}
