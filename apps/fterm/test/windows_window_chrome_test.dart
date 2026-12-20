import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/commands/settings_descriptors.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_perf_hud.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/ui/settings/settings_sections.dart';
import 'package:fterm/src/ui/windows_window_chrome.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_pty/termui_pty.dart';

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> data = <String, String>{};
  int writeCount = 0;

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) {
    data[key] = value;
    writeCount++;
  }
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

final class _WindowsChromeHarness {
  final FtermWorkspaceController workspace;
  final _MemorySettingsStorage storage;
  final List<MethodCall> calls;

  const _WindowsChromeHarness({
    required this.workspace,
    required this.storage,
    required this.calls,
  });
}

Future<_WindowsChromeHarness> _pumpWindowsScaffold(
  WidgetTester tester, {
  required Map<String, Object?> chromeState,
  Size surfaceSize = const Size(900, 560),
  FtermPreferences initialPreferences = FtermPreferences.defaults,
  Future<Object?> Function(MethodCall call)? onChannelCall,
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  const channel = MethodChannel('fterm/window');
  final calls = <MethodCall>[];
  var liveState = Map<String, Object?>.of(chromeState);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
    call,
  ) async {
    calls.add(call);
    if (onChannelCall != null) {
      return onChannelCall(call);
    }
    if (call.method == 'getWindowChromeState') {
      return liveState;
    }
    if (call.method == 'setWindowDecorationMode') {
      final args = call.arguments as Map<Object?, Object?>?;
      final mode = args?['mode'] as String?;
      final integrated = mode == 'integrated';
      liveState = <String, Object?>{
        ...liveState,
        'integratedChrome': integrated,
        'decorationMode': integrated ? 'integrated' : 'system',
      };
      return liveState;
    }
    return null;
  });
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    ),
  );

  final storage = _MemorySettingsStorage();
  if (initialPreferences != FtermPreferences.defaults) {
    storage.data[ftermPreferencesStorageKey] = initialPreferences
        .toJsonString();
  }
  final transport = WsClientTransport(
    serverUri: Uri.parse('ws://127.0.0.1:9/v1/client'),
  );
  final workspace = FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: false),
    repository: CastClientRepository(transport: transport),
    localHostDriver: _FakeLocalHostDriver(),
    audioController: FtermAudioController(),
    storage: storage,
    resizeDebounce: Duration.zero,
  );
  await tester.runAsync(workspace.start);
  addTearDown(() async {
    await tester.runAsync(workspace.dispose);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: castPrimaryFontFamily,
        fontFamilyFallback: castFallbackFontFamilies,
      ),
      home: FtermShellScaffold(
        workspace: workspace,
        onOpenUrl: (_) {},
        platformOverride: TargetPlatform.windows,
        isWebOverride: false,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return _WindowsChromeHarness(
    workspace: workspace,
    storage: storage,
    calls: calls,
  );
}

Future<void> _emitWindowStateChanged(
  WidgetTester tester, {
  bool? maximized,
  bool? fullscreen,
  bool? focused,
}) async {
  const codec = StandardMethodCodec();
  final data = codec.encodeMethodCall(
    MethodCall('windowStateChanged', <String, Object?>{
      'maximized': ?maximized,
      'fullscreen': ?fullscreen,
      'focused': ?focused,
    }),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'fterm/window',
    data,
    (_) {},
  );
  await tester.pump();
}

void main() {
  setUpAll(() {
    HttpOverrides.global = null;
  });

  group('WindowsWindowDecorationMode preferences and controller', () {
    test('round-trips FtermPreferences JSON and omits default integrated', () {
      expect(
        FtermPreferences.defaults.windowsWindowDecorationMode,
        WindowsWindowDecorationMode.integrated,
      );
      final defaultDecoded = jsonDecode(
        FtermPreferences.defaults.toJsonString(),
      ) as Map<String, Object?>;
      expect(
        defaultDecoded.containsKey('windowsWindowDecorationMode'),
        isFalse,
      );

      final systemPrefs = FtermPreferences.defaults.copyWith(
        windowsWindowDecorationMode: .system,
      );
      expect(systemPrefs, isNot(equals(FtermPreferences.defaults)));
      expect(
        systemPrefs.hashCode,
        isNot(equals(FtermPreferences.defaults.hashCode)),
      );

      final roundTripped = FtermPreferences.fromJsonString(
        systemPrefs.toJsonString(),
      );
      expect(
        roundTripped.windowsWindowDecorationMode,
        WindowsWindowDecorationMode.system,
      );

      expect(
        WindowsWindowDecorationMode.fromWireName('  SYSTEM '),
        WindowsWindowDecorationMode.system,
      );
      expect(
        WindowsWindowDecorationMode.fromWireName('native'),
        WindowsWindowDecorationMode.integrated,
      );
      expect(
        WindowsWindowDecorationMode.fromWireName(null),
        WindowsWindowDecorationMode.integrated,
      );
    });

    test('controller tracks active mode separately under env override and syncs on update/reload/reset', () async {
      final storage = _MemorySettingsStorage();
      final transport = WsClientTransport(
        serverUri: Uri.parse('ws://127.0.0.1:9/v1/client'),
      );
      final ws = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(promptForConnection: false),
        repository: CastClientRepository(transport: transport),
        localHostDriver: _FakeLocalHostDriver(),
        audioController: FtermAudioController(),
        storage: storage,
        resizeDebounce: Duration.zero,
      );
      await ws.start();

      var chromeNotifications = 0;
      ws.chromeNotifier.addListener(() => chromeNotifications++);

      // Native startup reports env override = system while persisted pref is integrated.
      final writesBeforeSync = storage.writeCount;
      ws.syncNativeWindowsWindowDecorationMode(.system);
      expect(
        ws.windowsWindowDecorationMode,
        WindowsWindowDecorationMode.integrated,
      );
      expect(
        ws.activeWindowsWindowDecorationMode,
        WindowsWindowDecorationMode.system,
      );
      expect(storage.writeCount, writesBeforeSync);
      expect(chromeNotifications, 1);

      // Unrelated preference update preserves env override active mode.
      ws.updatePreferences(ws.preferences.copyWith(showPerfHud: true));
      expect(
        ws.activeWindowsWindowDecorationMode,
        WindowsWindowDecorationMode.system,
      );

      // Selecting Integrated (matching persisted pref) updates active & notifies without extra write.
      final writesBeforeSwitch = storage.writeCount;
      final notifsBeforeSwitch = chromeNotifications;
      ws.setWindowsWindowDecorationMode(.integrated);
      expect(
        ws.activeWindowsWindowDecorationMode,
        WindowsWindowDecorationMode.integrated,
      );
      expect(
        ws.windowsWindowDecorationMode,
        WindowsWindowDecorationMode.integrated,
      );
      expect(storage.writeCount, writesBeforeSwitch);
      expect(chromeNotifications, greaterThan(notifsBeforeSwitch));

      // No-op when both persisted and active already match.
      final notifsAfterSwitch = chromeNotifications;
      ws.setWindowsWindowDecorationMode(.integrated);
      expect(chromeNotifications, notifsAfterSwitch);

      // Selecting System persists and updates active.
      ws.setWindowsWindowDecorationMode(.system);
      expect(
        ws.windowsWindowDecorationMode,
        WindowsWindowDecorationMode.system,
      );
      expect(
        ws.activeWindowsWindowDecorationMode,
        WindowsWindowDecorationMode.system,
      );

      // Reload with changed disk preference updates active.
      storage.data[ftermPreferencesStorageKey] = FtermPreferences.defaults
          .copyWith(windowsWindowDecorationMode: .integrated)
          .toJsonString();
      expect(ws.reloadSettingsFromStorage(), isTrue);
      expect(
        ws.windowsWindowDecorationMode,
        WindowsWindowDecorationMode.integrated,
      );
      expect(
        ws.activeWindowsWindowDecorationMode,
        WindowsWindowDecorationMode.integrated,
      );

      // Reset restores active to default even if env override was active.
      ws.syncNativeWindowsWindowDecorationMode(.system);
      ws.resetSettingsToDefaults();
      expect(
        ws.activeWindowsWindowDecorationMode,
        WindowsWindowDecorationMode.integrated,
      );

      await ws.dispose();
      // Post-dispose calls are no-ops.
      ws.syncNativeWindowsWindowDecorationMode(.system);
      ws.setWindowsWindowDecorationMode(.system);
    });
  });

  group('Windows integrated window chrome', () {
    testWidgets(
      'renders right-aligned 46x28 Fluent caption buttons, hover/focus visuals, semantics, and actions',
      (tester) async {
        final harness = await _pumpWindowsScaffold(
          tester,
          chromeState: const <String, Object?>{
            'integratedChrome': true,
            'nativeResizeBorders': true,
            'nativeTopBorder': true,
            'maximized': false,
            'fullscreen': false,
            'focused': true,
            'decorationMode': 'integrated',
          },
        );

        final iconFinder = find.byKey(const ValueKey('fterm-windows-app-icon'));
        final minFinder = find.byKey(
          const ValueKey('fterm-window-btn-minimize'),
        );
        final maxFinder = find.byKey(
          const ValueKey('fterm-window-btn-maximize'),
        );
        final closeFinder = find.byKey(
          const ValueKey('fterm-window-btn-close'),
        );
        expect(iconFinder, findsOneWidget);
        expect(minFinder, findsOneWidget);
        expect(maxFinder, findsOneWidget);
        expect(closeFinder, findsOneWidget);

        // App icon sits on far top-left (x=0) and opens system menu anchored below it.
        final iconRect = tester.getRect(iconFinder);
        expect(iconRect.left, closeTo(0.0, 0.5));
        expect(iconRect.top, closeTo(0.0, 0.5));
        expect(find.bySemanticsLabel('Window menu'), findsOneWidget);

        await tester.tap(iconFinder);
        await tester.pump();
        final iconMenuCalls = harness.calls
            .where((c) => c.method == 'showWindowMenu')
            .toList();
        expect(iconMenuCalls, hasLength(1));
        final iconMenuArgs =
            iconMenuCalls.single.arguments as Map<Object?, Object?>;
        expect(iconMenuArgs['x'], closeTo(0.0, 0.5));
        expect(iconMenuArgs['y'], closeTo(iconRect.bottom, 0.5));

        // Ordered min < max < close by x, 46px wide, flush to right edge (900px).
        final minRect = tester.getRect(minFinder);
        final maxRect = tester.getRect(maxFinder);
        final closeRect = tester.getRect(closeFinder);
        expect(minRect.width, WindowsCaptionButtons.buttonWidth);
        expect(maxRect.width, WindowsCaptionButtons.buttonWidth);
        expect(closeRect.width, WindowsCaptionButtons.buttonWidth);
        expect(minRect.left, lessThan(maxRect.left));
        expect(maxRect.left, lessThan(closeRect.left));
        expect(closeRect.right, closeTo(900.0, 0.5));

        // No Linux resize border overlays or Win10 top border when nativeTopBorder is true.
        expect(
          find.byKey(const ValueKey('fterm-resize-edge-top')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('fterm-windows-top-border')),
          findsNothing,
        );

        // Verify semantics labels.
        expect(find.bySemanticsLabel('Minimize'), findsOneWidget);
        expect(find.bySemanticsLabel('Maximize'), findsOneWidget);
        expect(find.bySemanticsLabel('Close'), findsOneWidget);

        // Hover close button -> #C42B1C fill and white glyph.
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(closeRect.center);
        await tester.pump();

        final closeColoredBox = tester.widget<ColoredBox>(
          find.descendant(of: closeFinder, matching: find.byType(ColoredBox)),
        );
        expect(closeColoredBox.color, WindowsCaptionButtons.closeHoverColor);
        await mouse.moveTo(Offset.zero);
        await tester.pump();

        // Tapping caption buttons invokes native channel methods.
        await tester.tap(minFinder);
        await tester.tap(maxFinder);
        await tester.tap(closeFinder);
        await tester.pump();
        expect(
          harness.calls.map((c) => c.method),
          containsAllInOrder(['minimizeWindow', 'zoomWindow', 'closeWindow']),
        );

        // Maximizing switches Maximize label to 'Restore Down'.
        await _emitWindowStateChanged(tester, maximized: true, focused: false);
        expect(find.bySemanticsLabel('Restore Down'), findsOneWidget);
        expect(find.bySemanticsLabel('Maximize'), findsNothing);
      },
    );

    testWidgets(
      'Win10 nativeTopBorder=false renders focus-aware 1px top hairline and hides it when maximized',
      (tester) async {
        await _pumpWindowsScaffold(
          tester,
          chromeState: const <String, Object?>{
            'integratedChrome': true,
            'nativeResizeBorders': true,
            'nativeTopBorder': false,
            'maximized': false,
            'fullscreen': false,
            'focused': true,
            'decorationMode': 'integrated',
          },
        );

        final borderFinder = find.byKey(
          const ValueKey('fterm-windows-top-border'),
        );
        expect(borderFinder, findsOneWidget);
        final focusedAlpha = tester.widget<ColoredBox>(borderFinder).color.a;

        await _emitWindowStateChanged(tester, focused: false);
        final unfocusedAlpha = tester.widget<ColoredBox>(borderFinder).color.a;
        expect(unfocusedAlpha, lessThan(focusedAlpha));

        await _emitWindowStateChanged(tester, maximized: true);
        expect(borderFinder, findsNothing);
      },
    );

    testWidgets(
      'drag strip triggers startDrag on pan, zoomWindow on double tap, and showWindowMenu on secondary tap-up only',
      (tester) async {
        final harness = await _pumpWindowsScaffold(
          tester,
          chromeState: const <String, Object?>{
            'integratedChrome': true,
            'nativeResizeBorders': true,
            'nativeTopBorder': true,
            'maximized': false,
            'fullscreen': false,
            'focused': true,
            'decorationMode': 'integrated',
          },
        );

        final stripFinder = find.byKey(
          const ValueKey('fterm-window-drag-strip'),
        );
        expect(stripFinder, findsOneWidget);
        final stripCenter = tester.getCenter(stripFinder);

        // Secondary press down MUST NOT invoke showWindowMenu; release up MUST invoke with x/y.
        final rightClick = await tester.startGesture(
          stripCenter,
          buttons: kSecondaryMouseButton,
        );
        await tester.pump();
        expect(
          harness.calls.where((c) => c.method == 'showWindowMenu'),
          isEmpty,
        );
        await rightClick.up();
        await tester.pump();
        final menuCalls = harness.calls
            .where((c) => c.method == 'showWindowMenu')
            .toList();
        expect(menuCalls, hasLength(1));
        final menuArgs = menuCalls.single.arguments as Map<Object?, Object?>;
        expect(menuArgs['x'], closeTo(stripCenter.dx, 1.0));
        expect(menuArgs['y'], closeTo(stripCenter.dy, 1.0));

        // Pan triggers startDrag.
        await tester.drag(stripFinder, const Offset(40, 0));
        await tester.pump();
        expect(harness.calls.any((c) => c.method == 'startDrag'), isTrue);

        // Double tap triggers zoomWindow.
        await tester.tapAt(stripCenter);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(stripCenter);
        await tester.pump(const Duration(milliseconds: 300));
        expect(harness.calls.any((c) => c.method == 'zoomWindow'), isTrue);
      },
    );

    testWidgets(
      'renders top titlebar strip for left dock and autoHideSingleTab, and offsets Perf HUD and automation pill',
      (tester) async {
        final harness = await _pumpWindowsScaffold(
          tester,
          chromeState: const <String, Object?>{
            'integratedChrome': true,
            'nativeResizeBorders': true,
            'nativeTopBorder': true,
            'maximized': false,
            'fullscreen': false,
            'focused': true,
            'decorationMode': 'integrated',
          },
        );

        // Left dock shows Windows titlebar strip with leading app icon and caption buttons.
        harness.workspace.setDockPosition(DockPosition.left);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('fterm-windows-titlebar-strip')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('fterm-windows-app-icon')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('fterm-window-btn-close')),
          findsOneWidget,
        );

        // Top dock + autoHideSingleTab with single tab also renders Windows titlebar strip.
        harness.workspace.setDockPosition(DockPosition.top);
        harness.workspace.updatePreferences(
          harness.workspace.preferences.copyWith(
            autoHideSingleTab: true,
            showPerfHud: true,
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('fterm-windows-titlebar-strip')),
          findsOneWidget,
        );

        // Perf HUD sits at top=36 below the 28px integrated strip.
        final perfHudPositioned = tester.widget<Positioned>(
          find.ancestor(
            of: find.byType(FtermPerfHud),
            matching: find.byType(Positioned),
          ),
        );
        expect(perfHudPositioned.top, equals(36.0));
      },
    );

    testWidgets(
      'narrow 320x200 window renders without RenderFlex overflow and keeps Close tappable',
      (tester) async {
        final harness = await _pumpWindowsScaffold(
          tester,
          surfaceSize: const Size(320, 200),
          chromeState: const <String, Object?>{
            'integratedChrome': true,
            'nativeResizeBorders': true,
            'nativeTopBorder': true,
            'maximized': false,
            'fullscreen': false,
            'focused': true,
            'decorationMode': 'integrated',
          },
        );

        expect(tester.takeException(), isNull);
        final dragStripFinder = find.byKey(
          const ValueKey('fterm-window-drag-strip'),
        );
        expect(dragStripFinder, findsOneWidget);
        expect(
          tester.getSize(dragStripFinder).width,
          greaterThanOrEqualTo(48.0),
        );
        final closeFinder = find.byKey(
          const ValueKey('fterm-window-btn-close'),
        );
        expect(closeFinder, findsOneWidget);
        await tester.tap(closeFinder);
        await tester.pump();
        expect(harness.calls.any((c) => c.method == 'closeWindow'), isTrue);
      },
    );

    testWidgets(
      'live-switches between integrated and system modes, handles env startup, reset, and MissingPluginException',
      (tester) async {
        final harness = await _pumpWindowsScaffold(
          tester,
          chromeState: const <String, Object?>{
            'integratedChrome': false,
            'nativeResizeBorders': true,
            'nativeTopBorder': true,
            'maximized': false,
            'fullscreen': false,
            'focused': true,
            'decorationMode': 'system',
          },
        );

        // Launched with env override 'system' while persisted pref is 'integrated':
        // no setWindowDecorationMode call on startup, no caption buttons rendered.
        expect(
          harness.calls.where((c) => c.method == 'setWindowDecorationMode'),
          isEmpty,
        );
        expect(
          find.byKey(const ValueKey('fterm-windows-app-icon')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('fterm-window-btn-close')),
          findsNothing,
        );

        // Switching to Integrated calls setWindowDecorationMode('integrated') live and renders buttons.
        harness.workspace.setWindowsWindowDecorationMode(.integrated);
        await tester.pump();
        await tester.pump();
        final modeCalls = harness.calls
            .where((c) => c.method == 'setWindowDecorationMode')
            .toList();
        expect(modeCalls, hasLength(1));
        expect(
          (modeCalls.single.arguments as Map<Object?, Object?>)['mode'],
          'integrated',
        );
        expect(
          find.byKey(const ValueKey('fterm-window-btn-close')),
          findsOneWidget,
        );

        // Switching to System calls setWindowDecorationMode('system') and hides buttons.
        harness.workspace.setWindowsWindowDecorationMode(.system);
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('fterm-windows-app-icon')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('fterm-window-btn-close')),
          findsNothing,
        );

        // resetSettingsToDefaults triggers live switch back to integrated.
        harness.workspace.resetSettingsToDefaults();
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('fterm-window-btn-close')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'MissingPluginException on setWindowDecorationMode disables further native calls',
      (tester) async {
        var setCalls = 0;
        final harness = await _pumpWindowsScaffold(
          tester,
          chromeState: const <String, Object?>{
            'integratedChrome': true,
            'nativeResizeBorders': true,
            'nativeTopBorder': true,
            'maximized': false,
            'fullscreen': false,
            'focused': true,
            'decorationMode': 'integrated',
          },
          onChannelCall: (call) async {
            if (call.method == 'getWindowChromeState') {
              return const <String, Object?>{
                'integratedChrome': true,
                'nativeResizeBorders': true,
                'nativeTopBorder': true,
                'maximized': false,
                'fullscreen': false,
                'focused': true,
                'decorationMode': 'integrated',
              };
            }
            if (call.method == 'setWindowDecorationMode') {
              setCalls++;
              throw MissingPluginException('unsupported');
            }
            return null;
          },
        );

        harness.workspace.setWindowsWindowDecorationMode(.system);
        await tester.pump();
        await tester.pump();
        expect(setCalls, 1);

        // Further toggles should not hammer the missing channel method.
        harness.workspace.setWindowsWindowDecorationMode(.integrated);
        await tester.pump();
        await tester.pump();
        expect(setCalls, 1);
      },
    );

    testWidgets(
      'PlatformException reconciles active mode and allows retry, and runner refusal avoids retry loops',
      (tester) async {
        var setCalls = 0;
        var failNext = true;
        var refuseNext = false;
        const integratedState = <String, Object?>{
          'integratedChrome': true,
          'nativeResizeBorders': true,
          'nativeTopBorder': true,
          'maximized': false,
          'fullscreen': false,
          'focused': true,
          'decorationMode': 'integrated',
        };
        const systemState = <String, Object?>{
          'integratedChrome': false,
          'nativeResizeBorders': true,
          'nativeTopBorder': true,
          'maximized': false,
          'fullscreen': false,
          'focused': true,
          'decorationMode': 'system',
        };
        final harness = await _pumpWindowsScaffold(
          tester,
          chromeState: integratedState,
          onChannelCall: (call) async {
            if (call.method == 'getWindowChromeState') return integratedState;
            if (call.method == 'setWindowDecorationMode') {
              setCalls++;
              if (failNext) {
                failNext = false;
                throw PlatformException(code: 'TRANSIENT', message: 'busy');
              }
              if (refuseNext) {
                refuseNext = false;
                return integratedState;
              }
              final mode = (call.arguments as Map<Object?, Object?>)['mode'];
              return mode == 'system' ? systemState : integratedState;
            }
            return null;
          },
        );

        // First toggle fails with PlatformException: reconciles back to
        // integrated without locking out retries.
        harness.workspace.setWindowsWindowDecorationMode(.system);
        await tester.pump();
        await tester.pump();
        expect(setCalls, 1);
        expect(
          harness.workspace.activeWindowsWindowDecorationMode,
          WindowsWindowDecorationMode.integrated,
        );

        // Runner refusal (returns integrated for requested system): reconciles
        // back to integrated without entering an infinite retry loop.
        refuseNext = true;
        harness.workspace.setWindowsWindowDecorationMode(.system);
        await tester.pump();
        await tester.pump();
        expect(setCalls, 2);
        expect(
          harness.workspace.activeWindowsWindowDecorationMode,
          WindowsWindowDecorationMode.integrated,
        );

        // Subsequent retry succeeds cleanly.
        harness.workspace.setWindowsWindowDecorationMode(.system);
        await tester.pump();
        await tester.pump();
        expect(setCalls, 3);
        expect(
          harness.workspace.activeWindowsWindowDecorationMode,
          WindowsWindowDecorationMode.system,
        );
      },
    );

    testWidgets(
      'back-to-back mode toggles coalesce while setWindowDecorationMode is in flight and startup race flushes early mode changes',
      (tester) async {
        final startupCompleter = Completer<Map<String, Object?>?>();
        final firstSetCompleter = Completer<Map<String, Object?>?>();
        final requestedModes = <String>[];
        const integratedState = <String, Object?>{
          'integratedChrome': true,
          'nativeResizeBorders': true,
          'nativeTopBorder': true,
          'maximized': false,
          'fullscreen': false,
          'focused': true,
          'decorationMode': 'integrated',
        };
        const systemState = <String, Object?>{
          'integratedChrome': false,
          'nativeResizeBorders': true,
          'nativeTopBorder': true,
          'maximized': false,
          'fullscreen': false,
          'focused': true,
          'decorationMode': 'system',
        };

        final harness = await _pumpWindowsScaffold(
          tester,
          chromeState: integratedState,
          onChannelCall: (call) async {
            if (call.method == 'getWindowChromeState') {
              return startupCompleter.future;
            }
            if (call.method == 'setWindowDecorationMode') {
              final mode =
                  (call.arguments as Map<Object?, Object?>)['mode']! as String;
              requestedModes.add(mode);
              if (requestedModes.length == 1) {
                return firstSetCompleter.future;
              }
              return mode == 'system' ? systemState : integratedState;
            }
            return null;
          },
        );

        // Mode changed before initial getWindowChromeState completes.
        harness.workspace.setWindowsWindowDecorationMode(.system);
        await tester.pump();
        expect(requestedModes, isEmpty);

        // Startup reply reports 'integrated': must NOT overwrite the early
        // 'system' selection and must immediately flush 'system' to native.
        startupCompleter.complete(integratedState);
        await tester.pump();
        await tester.pump();
        expect(requestedModes, <String>['system']);
        expect(
          harness.workspace.activeWindowsWindowDecorationMode,
          WindowsWindowDecorationMode.system,
        );

        // While the first 'system' request is still in flight, toggle back to
        // 'integrated': must queue until the first completes, then flush once.
        harness.workspace.setWindowsWindowDecorationMode(.integrated);
        await tester.pump();
        expect(requestedModes, <String>['system']);

        firstSetCompleter.complete(systemState);
        await tester.pump();
        await tester.pump();
        expect(requestedModes, <String>['system', 'integrated']);
        expect(
          harness.workspace.activeWindowsWindowDecorationMode,
          WindowsWindowDecorationMode.integrated,
        );
      },
    );

    testWidgets(
      'Settings Interface -> Window shows Windows Window Decorations only on Windows desktop with no restart UI',
      (tester) async {
        final storage = _MemorySettingsStorage();
        final transport = WsClientTransport(
          serverUri: Uri.parse('ws://127.0.0.1:9/v1/client'),
        );
        final workspace = FtermWorkspaceController(
          launchConfig: CastLaunchConfig(promptForConnection: false),
          repository: CastClientRepository(transport: transport),
          localHostDriver: _FakeLocalHostDriver(),
          audioController: FtermAudioController(),
          storage: storage,
          resizeDebounce: Duration.zero,
        );
        await tester.runAsync(workspace.start);
        addTearDown(() async {
          await tester.runAsync(workspace.dispose);
          await tester.pumpWidget(const SizedBox.shrink());
        });

        Widget buildSection(TargetPlatform platform, {bool isWeb = false}) =>
            MaterialApp(
              themeMode: ThemeMode.dark,
              darkTheme: ThemeData(brightness: Brightness.dark),
              home: Scaffold(
                body: ListenableBuilder(
                  listenable: workspace.chromeNotifier,
                  builder: (_, _) => SingleChildScrollView(
                    child: SettingsInterfaceSection(
                      workspace: workspace,
                      palette: FtermOverlayPalette.fromTerminalTheme(
                        workspace.activeTerminalTheme,
                      ),
                      isWeb: isWeb,
                      platformOverride: platform,
                    ),
                  ),
                ),
              ),
            );

        // Hidden on Linux, macOS, and Web.
        await tester.pumpWidget(buildSection(TargetPlatform.linux));
        expect(
          find.byKey(const ValueKey('settings-windows-decorations-integrated')),
          findsNothing,
        );
        await tester.pumpWidget(buildSection(TargetPlatform.macOS));
        expect(
          find.byKey(const ValueKey('settings-windows-decorations-integrated')),
          findsNothing,
        );
        await tester.pumpWidget(
          buildSection(TargetPlatform.windows, isWeb: true),
        );
        expect(
          find.byKey(const ValueKey('settings-windows-decorations-integrated')),
          findsNothing,
        );

        // Shown on Windows desktop with no restart UI.
        await tester.pumpWidget(buildSection(TargetPlatform.windows));
        await tester.pump();
        final integratedBtn = find.byKey(
          const ValueKey('settings-windows-decorations-integrated'),
        );
        final systemBtn = find.byKey(
          const ValueKey('settings-windows-decorations-system'),
        );
        expect(integratedBtn, findsOneWidget);
        expect(systemBtn, findsOneWidget);
        expect(
          find.byKey(const ValueKey('settings-linux-decorations-restart-now')),
          findsNothing,
        );

        await tester.ensureVisible(systemBtn);
        await tester.tap(systemBtn);
        await tester.pump();
        expect(
          workspace.windowsWindowDecorationMode,
          WindowsWindowDecorationMode.system,
        );
        expect(
          workspace.activeWindowsWindowDecorationMode,
          WindowsWindowDecorationMode.system,
        );
        expect(
          find.textContaining('Standard Windows title bar'),
          findsOneWidget,
        );
        expect(find.textContaining('Restart'), findsNothing);

        // Descriptor is registered in palette enum descriptors.
        expect(
          paletteSettingsEnumDescriptors.any(
            (d) => d.id == 'interface-windows-window-decorations',
          ),
          isTrue,
        );
      },
    );
  });
}
