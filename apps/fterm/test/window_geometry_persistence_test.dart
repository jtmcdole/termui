import 'dart:async';

import 'package:flutter/services.dart'
    show MethodCall, PlatformException, StandardMethodCodec;
import 'package:flutter/widgets.dart'
    show ListenableBuilder, SizedBox, ValueKey, WidgetsBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/automation/automation_models.dart';
import 'package:fterm/src/automation/window_channel_bridge.dart';
import 'package:fterm/src/file_drop_bridge.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fterm_app.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/ui/settings/settings_sections.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver_interface.dart';
import 'package:material_ui/material_ui.dart'
    show MaterialApp, Scaffold, SingleChildScrollView, Size;
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show CastClientRepository, WsClientTransport;

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('Issue #512: Window size and placement persistence', () {
    testWidgets(
      'persists desktop window bounds on move/resize completion and restores them on next launch',
      (tester) async {
        final storage = _MemorySettingsStorage();
        const savedLogical = WindowBoundsRect(
          x: 120,
          y: 80,
          width: 1440,
          height: 900,
        );
        const savedPhysical = WindowBoundsRect(
          x: 240,
          y: 160,
          width: 2880,
          height: 1800,
        );
        final firstBridge = _FakeWindowBridge(
          currentSnapshot: const WindowBoundsSnapshot(
            supported: true,
            physical: savedPhysical,
            logical: savedLogical,
            dpr: 2.0,
          ),
        );

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: false),
            settingsStorage: storage,
            localHostDriver: const _NoopLocalHostDriver(),
            fileDropBridgeFactory: ({
              required onDragHoverChanged,
              required onFilesDropped,
            }) => const _NoopFileDropBridge(),
            isWebOverride: false,
            automationWindowBridge: firstBridge,
          ),
        );
        await tester.pump();

        // Simulate the native desktop runner signaling the end of a user
        // resize/move interaction, followed by clean app exit.
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              MethodChannelWindowBridge.defaultChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                const MethodCall('windowSizeMoveChanged', false),
              ),
              (_) {},
            );
        await tester.pump();
        await WidgetsBinding.instance.handleRequestAppExit();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        expect(
          firstBridge.getBoundsCallCount,
          greaterThan(0),
          reason: 'Desktop session should query native window bounds to persist size and placement.',
        );
        expect(
          storage.entries,
          isNotEmpty,
          reason: 'Window geometry should be persisted to SettingsStorage before exit.',
        );

        // Second launch with the same SettingsStorage should restore the
        // previously saved size and placement via the window bridge.
        final secondBridge = _FakeWindowBridge(
          currentSnapshot: const WindowBoundsSnapshot(
            supported: true,
            physical: WindowBoundsRect(x: 10, y: 10, width: 1280, height: 720),
            logical: WindowBoundsRect(x: 10, y: 10, width: 1280, height: 720),
            dpr: 1.0,
          ),
        );

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: false),
            settingsStorage: storage,
            localHostDriver: const _NoopLocalHostDriver(),
            fileDropBridgeFactory: ({
              required onDragHoverChanged,
              required onFilesDropped,
            }) => const _NoopFileDropBridge(),
            isWebOverride: false,
            automationWindowBridge: secondBridge,
          ),
        );
        await tester.pump();

        expect(
          secondBridge.setBoundsCalls,
          isNotEmpty,
          reason: 'Second launch should restore remembered window size and placement.',
        );
        final restored = secondBridge.setBoundsCalls.first;
        expect(restored.x, equals(savedLogical.x));
        expect(restored.y, equals(savedLogical.y));
        expect(restored.width, equals(savedLogical.width));
        expect(restored.height, equals(savedLogical.height));
        expect(restored.units, equals(WindowBoundsUnits.logical));
      },
    );

    test('WindowStartupPolicy and WindowGeometry validate, round-trip, and stay backward compatible', () {
      expect(
        WindowStartupPolicy.fromWireName('rememberLast'),
        equals(WindowStartupPolicy.rememberLast),
      );
      expect(
        WindowStartupPolicy.fromWireName('custom_default'),
        equals(WindowStartupPolicy.customDefault),
      );
      expect(
        WindowStartupPolicy.fromWireName('customDefault'),
        equals(WindowStartupPolicy.customDefault),
      );
      expect(
        WindowStartupPolicy.fromWireName('system_default'),
        equals(WindowStartupPolicy.systemDefault),
      );
      expect(
        WindowStartupPolicy.fromWireName('systemDefault'),
        equals(WindowStartupPolicy.systemDefault),
      );
      expect(
        WindowStartupPolicy.fromWireName('unknown'),
        equals(WindowStartupPolicy.rememberLast),
      );

      // Legacy preferences JSON without window fields stays backward compatible.
      final legacy = FtermPreferences.fromJsonString('{"audioMuted": true}');
      expect(legacy.audioMuted, isTrue);
      expect(
        legacy.windowStartupPolicy,
        equals(WindowStartupPolicy.rememberLast),
      );
      expect(legacy.lastWindowGeometry, isNull);
      expect(legacy.customWindowGeometry, isNull);
      expect(legacy.toJsonString(), isNot(contains('windowStartupPolicy')));
      expect(legacy.toJsonString(), isNot(contains('lastWindowGeometry')));
      expect(legacy.toJsonString(), isNot(contains('customWindowGeometry')));

      // Rejects invalid / sub-minimum / non-finite values.
      expect(WindowGeometry.tryFromJson('not-a-map'), isNull);
      expect(
        WindowGeometry.tryFromJson(<String, Object?>{
          'width': 319,
          'height': 300,
        }),
        isNull,
      );
      expect(
        WindowGeometry.tryFromJson(<String, Object?>{
          'width': 500,
          'height': 199,
        }),
        isNull,
      );
      expect(
        WindowGeometry.tryFromJson(<String, Object?>{
          'x': 'bad',
          'width': 800,
          'height': 600,
        }),
        isNull,
      );
      expect(WindowGeometry.tryCreate(width: double.nan, height: 600), isNull);
      expect(WindowGeometry.tryCreate(width: 800, height: 600, dpr: 0), isNull);

      // Physical-only snapshot fallback and minimized/unsupported guards.
      expect(
        WindowGeometry.tryFromSnapshot(WindowBoundsSnapshot.unsupported),
        isNull,
      );
      expect(
        WindowGeometry.tryFromSnapshot(
          const WindowBoundsSnapshot(
            supported: true,
            logical: WindowBoundsRect(x: 0, y: 0, width: 1200, height: 800),
            minimized: true,
          ),
        ),
        isNull,
      );
      final fromPhysical = WindowGeometry.tryFromSnapshot(
        const WindowBoundsSnapshot(
          supported: true,
          physical: WindowBoundsRect(x: 200, y: 100, width: 2000, height: 1200),
          dpr: 2.0,
          maximized: true,
        ),
      );
      expect(
        fromPhysical,
        equals(
          const WindowGeometry(
            x: 100,
            y: 50,
            width: 1000,
            height: 600,
            maximized: true,
            dpr: 2.0,
          ),
        ),
      );
      expect(fromPhysical!.hasPosition, isTrue);
      expect(fromPhysical.toString(), contains('maximized: true'));
      expect(
        fromPhysical.copyWith(clearX: true, clearY: true, clearDpr: true),
        equals(const WindowGeometry(width: 1000, height: 600, maximized: true)),
      );

      // Full preferences round-trip and policy resolution.
      const custom = WindowGeometry(
        x: 50,
        y: 60,
        width: 1024,
        height: 768,
        maximized: false,
      );
      final prefs = FtermPreferences.defaults.copyWith(
        windowStartupPolicy: .customDefault,
        lastWindowGeometry: fromPhysical,
        customWindowGeometry: custom,
      );
      final decoded = FtermPreferences.fromJsonString(prefs.toJsonString());
      expect(decoded, equals(prefs));
      expect(decoded.hashCode, equals(prefs.hashCode));
      expect(decoded.resolveStartupWindowGeometry(), equals(custom));
      expect(
        decoded
            .copyWith(windowStartupPolicy: .rememberLast)
            .resolveStartupWindowGeometry(),
        equals(fromPhysical),
      );
      expect(
        decoded
            .copyWith(windowStartupPolicy: .systemDefault)
            .resolveStartupWindowGeometry(),
        isNull,
      );
      expect(
        decoded
            .copyWith(
              clearLastWindowGeometry: true,
              clearCustomWindowGeometry: true,
            )
            .lastWindowGeometry,
        isNull,
      );

      // WindowBoundsSnapshot & WindowBoundsRequest maximized/minimized round-trip.
      final snap = WindowBoundsSnapshot.fromChannelMap(<String, Object?>{
        'supported': true,
        'logical': <String, Object?>{
          'x': 10,
          'y': 20,
          'width': 800,
          'height': 600,
        },
        'dpr': 1.25,
        'maximized': true,
        'minimized': false,
      });
      expect(snap.maximized, isTrue);
      expect(snap.minimized, isFalse);
      expect(WindowBoundsSnapshot.fromChannelMap(snap.toJson()), equals(snap));
      expect(snap.toString(), contains('maximized: true'));

      final req = WindowBoundsRequest.fromJson(<String, Object?>{
        'width': 1024,
        'height': 768,
        'units': 'logical',
        'maximized': true,
        'clampToWorkArea': true,
      });
      expect(req.maximized, isTrue);
      expect(req.clampToWorkArea, isTrue);
      expect(req.isEmpty, isFalse);
      expect(WindowBoundsRequest.fromJson(req.toJson()), equals(req));
      expect(req.toString(), contains('maximized: true'));
      expect(req.toString(), contains('clampToWorkArea: true'));

      // WindowGeometry.toBoundsRequest sets clampToWorkArea while default requests omit it.
      expect(custom.toBoundsRequest().clampToWorkArea, isTrue);
      expect(
        const WindowBoundsRequest(width: 1920, height: 1080).toJson(),
        isNot(contains('clampToWorkArea')),
      );
    });

    testWidgets(
      'preserves stored normal restore rect across maximized relaunch and exit capture',
      (tester) async {
        final storage = _MemorySettingsStorage();
        const storedMaximized = WindowGeometry(
          x: 100,
          y: 90,
          width: 1200,
          height: 800,
          maximized: true,
          dpr: 1.5,
        );
        saveStoredPreferences(
          storage,
          FtermPreferences.defaults.copyWith(
            windowStartupPolicy: .rememberLast,
            lastWindowGeometry: storedMaximized,
          ),
        );
        final bridge = _FakeWindowBridge(
          currentSnapshot: const WindowBoundsSnapshot(
            supported: true,
            logical: WindowBoundsRect(x: 0, y: 0, width: 1920, height: 1040),
            dpr: 1.5,
            maximized: true,
          ),
        );
        FtermWorkspaceController? workspace;

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: false),
            settingsStorage: storage,
            localHostDriver: const _NoopLocalHostDriver(),
            fileDropBridgeFactory: ({
              required onDragHoverChanged,
              required onFilesDropped,
            }) => const _NoopFileDropBridge(),
            isWebOverride: false,
            automationWindowBridge: bridge,
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await tester.pump();

        expect(bridge.setBoundsCalls, hasLength(1));
        expect(bridge.setBoundsCalls.single.clampToWorkArea, isTrue);
        expect(bridge.setBoundsCalls.single.maximized, isTrue);

        // Capturing while still maximized preserves the stored normal rect
        // instead of overwriting it with the full 1920x1040 work area.
        expect(await workspace!.captureAndPersistWindowGeometry(), isTrue);
        expect(workspace!.lastWindowGeometry, equals(storedMaximized));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'defers shell start behind theme backdrop until setBounds completes and then reveals window',
      (tester) async {
        final storage = _MemorySettingsStorage();
        saveStoredPreferences(
          storage,
          FtermPreferences.defaults.copyWith(
            windowStartupPolicy: .rememberLast,
            lastWindowGeometry: const WindowGeometry(
              x: 40,
              y: 50,
              width: 1100,
              height: 700,
              maximized: true,
            ),
          ),
        );
        final setBoundsCompleter = Completer<WindowBoundsSnapshot>();
        final bridge = _FakeWindowBridge(
          currentSnapshot: const WindowBoundsSnapshot(
            supported: true,
            logical: WindowBoundsRect(x: 40, y: 50, width: 1100, height: 700),
            maximized: true,
          ),
          setBoundsCompleter: setBoundsCompleter,
        );
        final driver = _RecordingLocalHostDriver();

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: false),
            settingsStorage: storage,
            localHostDriver: driver,
            fileDropBridgeFactory: ({
              required onDragHoverChanged,
              required onFilesDropped,
            }) => const _NoopFileDropBridge(),
            isWebOverride: false,
            automationWindowBridge: bridge,
            deferStartupForWindowBoundsOverride: true,
          ),
        );
        await tester.pump();

        // Plain theme backdrop is mounted; terminal workspace & shell spawn are gated.
        expect(
          find.byKey(const ValueKey('fterm-startup-backdrop')),
          findsOneWidget,
        );
        expect(find.byType(FtermShellScaffold), findsNothing);
        expect(driver.openShellCount, equals(0));
        expect(bridge.setBoundsCalls, hasLength(1));
        expect(bridge.setBoundsCalls.single.maximized, isTrue);
        expect(bridge.revealWindowCallCount, equals(0));

        // Complete setBounds -> workspace mounts, spawns shell, and reveals post-frame.
        setBoundsCompleter.complete(bridge.currentSnapshot);
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const ValueKey('fterm-startup-backdrop')),
          findsNothing,
        );
        expect(find.byType(FtermShellScaffold), findsOneWidget);
        expect(driver.openShellCount, equals(1));
        expect(bridge.revealWindowCallCount, equals(1));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'preserves normal bounds when maximizing, skips minimized bounds, and honors customDefault / systemDefault policies',
      (tester) async {
        final storage = _MemorySettingsStorage();
        final bridge = _FakeWindowBridge(
          currentSnapshot: const WindowBoundsSnapshot(
            supported: true,
            logical: WindowBoundsRect(x: 100, y: 90, width: 1200, height: 800),
            dpr: 1.5,
          ),
        );
        FtermWorkspaceController? workspace;

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: false),
            settingsStorage: storage,
            localHostDriver: const _NoopLocalHostDriver(),
            fileDropBridgeFactory: ({
              required onDragHoverChanged,
              required onFilesDropped,
            }) => const _NoopFileDropBridge(),
            isWebOverride: false,
            automationWindowBridge: bridge,
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await tester.pump();

        // Capture normal bounds via debounced metrics change.
        await tester.binding.setSurfaceSize(const Size(1000, 700));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          workspace!.lastWindowGeometry,
          equals(
            const WindowGeometry(
              x: 100,
              y: 90,
              width: 1200,
              height: 800,
              maximized: false,
              dpr: 1.5,
            ),
          ),
        );

        // Maximize window: preserves normal rect (100, 90, 1200, 800) with maximized: true.
        bridge.currentSnapshot = const WindowBoundsSnapshot(
          supported: true,
          logical: WindowBoundsRect(x: 0, y: 0, width: 1920, height: 1040),
          dpr: 1.5,
          maximized: true,
        );
        expect(await workspace!.captureAndPersistWindowGeometry(), isTrue);
        expect(
          workspace!.lastWindowGeometry,
          equals(
            const WindowGeometry(
              x: 100,
              y: 90,
              width: 1200,
              height: 800,
              maximized: true,
              dpr: 1.5,
            ),
          ),
        );

        // Minimized window snapshot is ignored so saved bounds stay intact.
        bridge.currentSnapshot = const WindowBoundsSnapshot(
          supported: true,
          logical: WindowBoundsRect(
            x: -32000,
            y: -32000,
            width: 160,
            height: 28,
          ),
          minimized: true,
        );
        expect(await workspace!.captureAndPersistWindowGeometry(), isFalse);
        expect(workspace!.lastWindowGeometry!.width, equals(1200));

        // Switching to systemDefault skips capture and startup setBounds.
        workspace!.setWindowStartupPolicy(.systemDefault);
        bridge.currentSnapshot = const WindowBoundsSnapshot(
          supported: true,
          logical: WindowBoundsRect(x: 300, y: 300, width: 900, height: 600),
        );
        expect(await workspace!.captureAndPersistWindowGeometry(), isFalse);
        expect(await workspace!.applyStartupWindowGeometry(), isFalse);

        // Switching to customDefault applies customWindowGeometry on startup.
        const custom = WindowGeometry(
          x: 200,
          y: 150,
          width: 1366,
          height: 768,
          maximized: false,
        );
        workspace!.setWindowStartupPolicy(.customDefault);
        workspace!.setCustomWindowGeometry(custom);
        bridge.setBoundsCalls.clear();
        expect(await workspace!.applyStartupWindowGeometry(), isTrue);
        expect(bridge.setBoundsCalls, hasLength(1));
        expect(bridge.setBoundsCalls.single.width, equals(1366));
        expect(bridge.setBoundsCalls.single.height, equals(768));
        expect(bridge.setBoundsCalls.single.x, equals(200));
        expect(bridge.setBoundsCalls.single.y, equals(150));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'Settings > Interface Window panel supports Remember Last, Custom Default validation, Capture Current, Reset, and hides on Web',
      (tester) async {
        final storage = _MemorySettingsStorage();
        final bridge = _FakeWindowBridge(
          currentSnapshot: const WindowBoundsSnapshot(
            supported: true,
            logical: WindowBoundsRect(x: 64, y: 48, width: 1320, height: 840),
            dpr: 1.0,
          ),
        );
        final config = CastLaunchConfig(promptForConnection: false);
        final workspace = FtermWorkspaceController(
          launchConfig: config,
          repository: CastClientRepository(
            transport: WsClientTransport(serverUri: config.serverUri),
          ),
          localHostDriver: const _NoopLocalHostDriver(),
          audioController: FtermAudioController(),
          storage: storage,
          automationWindowBridge: bridge,
        );
        addTearDown(() => tester.runAsync(workspace.dispose));

        // Populate a remembered geometry first so Remember Last displays it.
        await workspace.captureAndPersistWindowGeometry();

        final palette = FtermOverlayPalette.fromTerminalTheme(
          workspace.activeTerminalTheme,
        );
        Future<void> pumpInterface({required bool isWeb}) async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: ListenableBuilder(
                    listenable: workspace.chromeNotifier,
                    builder: (_, _) => SettingsInterfaceSection(
                      workspace: workspace,
                      palette: palette,
                      isWeb: isWeb,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
        }

        // Hidden on Web.
        await pumpInterface(isWeb: true);
        expect(
          find.byKey(const ValueKey('settings-panel-interface-window')),
          findsNothing,
        );

        // Visible on Desktop with Remember Last summary and Reset.
        await pumpInterface(isWeb: false);
        expect(
          find.byKey(const ValueKey('settings-panel-interface-window')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings-window-remembered-value')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-window-remember-reset')),
        );
        await tester.pump();
        expect(workspace.lastWindowGeometry, isNull);

        // Switch to Custom Default and test validation errors.
        await tester.tap(
          find.byKey(const ValueKey('settings-window-policy-custom')),
        );
        await tester.pump();
        expect(
          workspace.windowStartupPolicy,
          equals(WindowStartupPolicy.customDefault),
        );

        // Width below minimum (320).
        await tester.enterText(
          find.byKey(const ValueKey('settings-window-custom-width')),
          '200',
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-window-custom-apply')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-window-custom-error')),
          findsOneWidget,
        );

        // Height below minimum (200).
        await tester.enterText(
          find.byKey(const ValueKey('settings-window-custom-width')),
          '1024',
        );
        await tester.enterText(
          find.byKey(const ValueKey('settings-window-custom-height')),
          '100',
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-window-custom-apply')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-window-custom-error')),
          findsOneWidget,
        );

        // Only X provided without Y.
        await tester.enterText(
          find.byKey(const ValueKey('settings-window-custom-height')),
          '700',
        );
        await tester.enterText(
          find.byKey(const ValueKey('settings-window-custom-x')),
          '150',
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-window-custom-apply')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-window-custom-error')),
          findsOneWidget,
        );

        // Valid custom bounds + Start Maximized.
        await tester.enterText(
          find.byKey(const ValueKey('settings-window-custom-y')),
          '90',
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-window-custom-maximized')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('settings-window-custom-apply')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-window-custom-error')),
          findsNothing,
        );
        expect(
          workspace.customWindowGeometry,
          equals(
            const WindowGeometry(
              x: 150,
              y: 90,
              width: 1024,
              height: 700,
              maximized: true,
            ),
          ),
        );

        // Capture Current Window populates fields and persists live bounds.
        await tester.tap(
          find.byKey(const ValueKey('settings-window-custom-capture')),
        );
        await tester.pump();
        expect(
          workspace.customWindowGeometry,
          equals(
            const WindowGeometry(
              x: 64,
              y: 48,
              width: 1320,
              height: 840,
              maximized: false,
              dpr: 1.0,
            ),
          ),
        );

        // Reset clears custom default geometry.
        await tester.tap(
          find.byKey(const ValueKey('settings-window-custom-reset')),
        );
        await tester.pump();
        expect(workspace.customWindowGeometry, isNull);

        // Switch to System Default updates policy.
        await tester.tap(
          find.byKey(const ValueKey('settings-window-policy-system')),
        );
        await tester.pump();
        expect(
          workspace.windowStartupPolicy,
          equals(WindowStartupPolicy.systemDefault),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'MethodChannelWindowBridge.revealWindow handles MissingPluginException and PlatformException',
      (tester) async {
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMessageHandler(
          MethodChannelWindowBridge.defaultChannel.name,
          (_) async => null,
        );
        addTearDown(
          () => messenger.setMockMessageHandler(
            MethodChannelWindowBridge.defaultChannel.name,
            null,
          ),
        );
        const bridge = MethodChannelWindowBridge();
        expect(await bridge.revealWindow(), isFalse);

        messenger.setMockMethodCallHandler(
          MethodChannelWindowBridge.defaultChannel,
          (MethodCall call) async {
            throw PlatformException(code: 'ERR', message: 'boom');
          },
        );
        expect(await bridge.revealWindow(), isFalse);
      },
    );

    testWidgets(
      'uses theme-colored startup backdrop (no splash) and invokes revealWindow after setBounds and first shell frame',
      (tester) async {
        final storage = _MemorySettingsStorage();
        saveStoredPreferences(
          storage,
          FtermPreferences.defaults.copyWith(
            windowStartupPolicy: .rememberLast,
            lastWindowGeometry: const WindowGeometry(
              x: 40,
              y: 50,
              width: 1100,
              height: 700,
              maximized: true,
            ),
          ),
        );
        final setBoundsCompleter = Completer<Map<String, Object?>>();
        final channelCalls = <String>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          MethodChannelWindowBridge.defaultChannel,
          (MethodCall call) async {
            if (call.method == 'setBounds') {
              channelCalls.add(call.method);
              return setBoundsCompleter.future;
            }
            if (call.method == 'revealWindow') {
              channelCalls.add(call.method);
              return true;
            }
            return <String, Object?>{'supported': false};
          },
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(
            MethodChannelWindowBridge.defaultChannel,
            null,
          ),
        );

        final driver = _RecordingLocalHostDriver();
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: false),
            settingsStorage: storage,
            localHostDriver: driver,
            fileDropBridgeFactory: ({
              required onDragHoverChanged,
              required onFilesDropped,
            }) => const _NoopFileDropBridge(),
            isWebOverride: false,
            automationWindowBridge: const MethodChannelWindowBridge(),
            deferStartupForWindowBoundsOverride: true,
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('fterm-startup-splash')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('fterm-startup-backdrop')),
          findsOneWidget,
        );
        expect(find.byType(FtermShellScaffold), findsNothing);
        expect(driver.openShellCount, equals(0));
        expect(channelCalls, equals(['setBounds']));

        setBoundsCompleter.complete(<String, Object?>{
          'supported': true,
          'logical': <String, Object?>{
            'x': 40.0,
            'y': 50.0,
            'width': 1100.0,
            'height': 700.0,
          },
          'dpr': 1.0,
          'maximized': true,
          'minimized': false,
        });
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const ValueKey('fterm-startup-backdrop')),
          findsNothing,
        );
        expect(find.byType(FtermShellScaffold), findsOneWidget);
        expect(driver.openShellCount, equals(1));
        expect(channelCalls, equals(['setBounds', 'revealWindow']));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'invokes revealWindow after first shell frame under systemDefault policy without setBounds',
      (tester) async {
        final storage = _MemorySettingsStorage();
        saveStoredPreferences(
          storage,
          FtermPreferences.defaults.copyWith(
            windowStartupPolicy: .systemDefault,
          ),
        );
        final channelCalls = <String>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          MethodChannelWindowBridge.defaultChannel,
          (MethodCall call) async {
            if (call.method == 'setBounds' || call.method == 'revealWindow') {
              channelCalls.add(call.method);
            }
            if (call.method == 'revealWindow') return true;
            return <String, Object?>{'supported': false};
          },
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(
            MethodChannelWindowBridge.defaultChannel,
            null,
          ),
        );

        final driver = _RecordingLocalHostDriver();
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: false),
            settingsStorage: storage,
            localHostDriver: driver,
            fileDropBridgeFactory: ({
              required onDragHoverChanged,
              required onFilesDropped,
            }) => const _NoopFileDropBridge(),
            isWebOverride: false,
            automationWindowBridge: const MethodChannelWindowBridge(),
            deferStartupForWindowBoundsOverride: true,
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.byType(FtermShellScaffold), findsOneWidget);
        expect(channelCalls, equals(['revealWindow']));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> entries = <String, String>{};

  @override
  String? getItem(String key) => entries[key];

  @override
  void setItem(String key, String value) {
    entries[key] = value;
  }
}

final class _FakeWindowBridge implements AutomationWindowBridge {
  WindowBoundsSnapshot currentSnapshot;
  final Completer<WindowBoundsSnapshot>? setBoundsCompleter;
  int getBoundsCallCount = 0;
  int revealWindowCallCount = 0;
  final List<WindowBoundsRequest> setBoundsCalls = <WindowBoundsRequest>[];

  _FakeWindowBridge({required this.currentSnapshot, this.setBoundsCompleter});

  @override
  Future<WindowBoundsSnapshot> getBounds() async {
    getBoundsCallCount++;
    return currentSnapshot;
  }

  @override
  Future<WindowBoundsSnapshot> setBounds(WindowBoundsRequest request) {
    setBoundsCalls.add(request);
    final completer = setBoundsCompleter;
    if (completer != null) return completer.future;
    return Future<WindowBoundsSnapshot>.value(currentSnapshot);
  }

  @override
  Future<bool> revealWindow() async {
    revealWindowCallCount++;
    return true;
  }
}

final class _NoopLocalHostDriver implements LocalHostDriver {
  const _NoopLocalHostDriver();

  @override
  bool get isSupported => false;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) =>
      Future.error(UnsupportedError('Noop test driver'));

  @override
  Future<void> dispose() async {}
}

final class _RecordingLocalHostDriver implements LocalHostDriver {
  int openShellCount = 0;

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) {
    openShellCount++;
    return Future.error(UnsupportedError('Recorded shell open'));
  }

  @override
  Future<void> dispose() async {}
}

final class _NoopFileDropBridge implements FileDropBridge {
  const _NoopFileDropBridge();

  @override
  void dispose() {}
}
