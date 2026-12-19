import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/ui/linux_window_chrome.dart';
import 'package:fterm/src/ui/settings/settings_sections.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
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

final class _LinuxChromeHarness {
  final FtermWorkspaceController workspace;
  final List<MethodCall> calls;

  const _LinuxChromeHarness({required this.workspace, required this.calls});
}

Future<_LinuxChromeHarness> _pumpLinuxScaffold(
  WidgetTester tester, {
  required Map<String, Object?> chromeState,
}) async {
  await tester.binding.setSurfaceSize(const Size(900, 560));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  const channel = MethodChannel('fterm/window');
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
    call,
  ) async {
    calls.add(call);
    if (call.method == 'getWindowChromeState') {
      return chromeState;
    }
    return null;
  });
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    ),
  );

  final transport = WsClientTransport(
    serverUri: Uri.parse('ws://127.0.0.1:9/v1/client'),
  );
  final workspace = FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: false),
    repository: CastClientRepository(transport: transport),
    localHostDriver: _FakeLocalHostDriver(),
    audioController: FtermAudioController(),
    storage: _MemorySettingsStorage(),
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
        platformOverride: TargetPlatform.linux,
        isWebOverride: false,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return _LinuxChromeHarness(workspace: workspace, calls: calls);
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
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('LinuxDecorationLayout.parse', () {
    test('parses KDE, GNOME, left-aligned, empty, and duplicate layouts', () {
      expect(
        LinuxDecorationLayout.parse(null),
        equals(LinuxDecorationLayout.defaultLayout),
      );
      expect(
        LinuxDecorationLayout.parse('icon:minimize,maximize,close'),
        equals(
          const LinuxDecorationLayout(
            leading: <LinuxWindowButton>[],
            trailing: <LinuxWindowButton>[
              LinuxWindowButton.minimize,
              LinuxWindowButton.maximize,
              LinuxWindowButton.close,
            ],
          ),
        ),
      );
      expect(
        LinuxDecorationLayout.parse('close,minimize,maximize:'),
        equals(
          const LinuxDecorationLayout(
            leading: <LinuxWindowButton>[
              LinuxWindowButton.close,
              LinuxWindowButton.minimize,
              LinuxWindowButton.maximize,
            ],
            trailing: <LinuxWindowButton>[],
          ),
        ),
      );
      expect(
        LinuxDecorationLayout.parse(':close'),
        equals(
          const LinuxDecorationLayout(
            leading: <LinuxWindowButton>[],
            trailing: <LinuxWindowButton>[LinuxWindowButton.close],
          ),
        ),
      );
      expect(
        LinuxDecorationLayout.parse(':'),
        equals(
          const LinuxDecorationLayout(
            leading: <LinuxWindowButton>[],
            trailing: <LinuxWindowButton>[],
          ),
        ),
      );
      expect(
        LinuxDecorationLayout.parse(''),
        equals(
          const LinuxDecorationLayout(
            leading: <LinuxWindowButton>[],
            trailing: <LinuxWindowButton>[],
          ),
        ),
      );
      expect(
        LinuxDecorationLayout.parse('close,minimize'),
        equals(
          const LinuxDecorationLayout(
            leading: <LinuxWindowButton>[
              LinuxWindowButton.close,
              LinuxWindowButton.minimize,
            ],
            trailing: <LinuxWindowButton>[],
          ),
        ),
      );
      expect(
        LinuxDecorationLayout.parse(
          'appmenu,close,close:minimize,spacer,maximize,close',
        ),
        equals(
          const LinuxDecorationLayout(
            leading: <LinuxWindowButton>[LinuxWindowButton.close],
            trailing: <LinuxWindowButton>[
              LinuxWindowButton.minimize,
              LinuxWindowButton.maximize,
            ],
          ),
        ),
      );
    });
  });

  group('Linux integrated window chrome', () {
    testWidgets(
      'renders caption controls, drag/menu strip, edge resize handles, and updates on maximize state changes across dock modes',
      (tester) async {
        final harness = await _pumpLinuxScaffold(
          tester,
          chromeState: <String, Object?>{
            'integratedChrome': true,
            'maximized': false,
            'decorationLayout': 'icon:minimize,maximize,close',
          },
        );

        final minBtn = find.byKey(const ValueKey('fterm-window-btn-minimize'));
        final maxBtn = find.byKey(const ValueKey('fterm-window-btn-maximize'));
        final closeBtn = find.byKey(const ValueKey('fterm-window-btn-close'));
        expect(minBtn, findsOneWidget);
        expect(maxBtn, findsOneWidget);
        expect(closeBtn, findsOneWidget);
        expect(
          find.byKey(const ValueKey('fterm-linux-window-border')),
          findsOneWidget,
        );
        for (final edge in const ['n', 's', 'e', 'w', 'ne', 'nw', 'se', 'sw']) {
          expect(
            find.byKey(ValueKey('fterm-resize-edge-$edge')),
            findsOneWidget,
          );
        }

        // Hover and tap caption controls, verifying button semantics & hover bg.
        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pump();
          final closeSemantics = tester.getSemantics(closeBtn);
          expect(closeSemantics.flagsCollection.isButton, isTrue);
          expect(closeSemantics.label, equals('Close'));
          expect(tester.getSemantics(minBtn).flagsCollection.isButton, isTrue);
          expect(tester.getSemantics(maxBtn).flagsCollection.isButton, isTrue);
        } finally {
          semanticsHandle.dispose();
        }

        final closeColoredBoxFinder = find.descendant(
          of: closeBtn,
          matching: find.byType(ColoredBox),
        );
        expect(
          tester.widget<ColoredBox>(closeColoredBoxFinder).color,
          equals(Colors.transparent),
        );
        final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await hover.addPointer(location: Offset.zero);
        await hover.moveTo(tester.getCenter(closeBtn));
        await tester.pump();
        expect(
          tester.widget<ColoredBox>(closeColoredBoxFinder).color,
          equals(
            Color(harness.workspace.activeTerminalTheme.resolveAnsi256(1).argb),
          ),
        );
        await hover.removePointer();
        await tester.pump();

        harness.calls.clear();
        await tester.tap(minBtn);
        await tester.tap(maxBtn);
        await tester.tap(closeBtn);
        await tester.pump();
        expect(
          harness.calls.map((c) => c.method),
          containsAllInOrder(['minimizeWindow', 'zoomWindow', 'closeWindow']),
        );

        // Drag strip: secondary click opens native menu without starting drag;
        // double-tap toggles maximize; primary drag starts move.
        final dragStrip = find.byKey(const ValueKey('fterm-window-drag-strip'));
        final dragCenter = tester.getCenter(dragStrip);
        harness.calls.clear();
        final secondary = await tester.startGesture(
          dragCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await secondary.up();
        await tester.pump();
        expect(harness.calls.map((c) => c.method), contains('showWindowMenu'));
        expect(
          harness.calls.map((c) => c.method),
          isNot(contains('startDrag')),
        );

        harness.calls.clear();
        await tester.tapAt(dragCenter);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(dragCenter);
        await tester.pump(kDoubleTapTimeout);
        expect(harness.calls.map((c) => c.method), contains('zoomWindow'));

        harness.calls.clear();
        await tester.drag(dragStrip, const Offset(40, 0));
        await tester.pump(kDoubleTapTimeout);
        expect(harness.calls.map((c) => c.method), contains('startDrag'));

        // Edge resize handles: primary press triggers startResize; secondary ignored.
        harness.calls.clear();
        final seCenter = tester.getCenter(
          find.byKey(const ValueKey('fterm-resize-edge-se')),
        );
        final seSecondary = await tester.startGesture(
          seCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await seSecondary.up();
        await tester.pump();
        expect(
          harness.calls.map((c) => c.method),
          isNot(contains('startResize')),
        );

        final sePrimary = await tester.startGesture(
          seCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await sePrimary.up();
        await tester.pump();
        final resizeCall = harness.calls.firstWhere(
          (c) => c.method == 'startResize',
        );
        expect(resizeCall.arguments, equals(<String, Object?>{'edge': 'se'}));

        // Maximizing switches Maximize -> Restore and hides border & resize handles.
        expect(
          tester
              .widget<Tooltip>(
                find.descendant(of: maxBtn, matching: find.byType(Tooltip)),
              )
              .message,
          equals('Maximize'),
        );
        await _emitWindowStateChanged(tester, maximized: true);
        expect(
          tester
              .widget<Tooltip>(
                find.descendant(of: maxBtn, matching: find.byType(Tooltip)),
              )
              .message,
          equals('Restore'),
        );
        expect(
          find.byKey(const ValueKey('fterm-linux-window-border')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('fterm-resize-edge-se')),
          findsNothing,
        );
        await _emitWindowStateChanged(tester, maximized: false);
        expect(
          find.byKey(const ValueKey('fterm-resize-edge-se')),
          findsOneWidget,
        );

        // Fullscreen hides border & resize handles too, restoring on exit.
        await _emitWindowStateChanged(tester, fullscreen: true);
        expect(
          find.byKey(const ValueKey('fterm-linux-window-border')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('fterm-resize-edge-se')),
          findsNothing,
        );
        await _emitWindowStateChanged(tester, fullscreen: false);
        expect(
          find.byKey(const ValueKey('fterm-linux-window-border')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('fterm-resize-edge-se')),
          findsOneWidget,
        );

        // Left dock, hidden dock, and autoHideSingleTab keep a top titlebar strip.
        harness.workspace.setDockPosition(DockPosition.left);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('fterm-linux-titlebar-strip')),
          findsOneWidget,
        );
        expect(closeBtn, findsOneWidget);
        expect(
          tester.getRect(find.byType(TerminalSurface)).top,
          greaterThanOrEqualTo(28.0),
        );

        harness.workspace.setDockPosition(DockPosition.hidden);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('fterm-linux-titlebar-strip')),
          findsOneWidget,
        );
        expect(
          tester.getRect(find.byType(TerminalSurface)).top,
          greaterThanOrEqualTo(28.0),
        );

        harness.workspace.setDockPosition(DockPosition.top);
        harness.workspace.updatePreferences(
          harness.workspace.preferences.copyWith(autoHideSingleTab: true),
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('fterm-tab-bar-top')), findsNothing);
        expect(
          find.byKey(const ValueKey('fterm-linux-titlebar-strip')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'places leading window controls on left when gtk-decoration-layout puts them on the left',
      (tester) async {
        await _pumpLinuxScaffold(
          tester,
          chromeState: <String, Object?>{
            'integratedChrome': true,
            'maximized': false,
            'decorationLayout': 'close,minimize,maximize:',
          },
        );

        final closeRect = tester.getRect(
          find.byKey(const ValueKey('fterm-window-btn-close')),
        );
        final dragRect = tester.getRect(
          find.byKey(const ValueKey('fterm-window-drag-strip')),
        );
        expect(closeRect.left, lessThan(dragRect.left));
      },
    );

    testWidgets(
      'hides all caption controls for empty tiling layout while keeping frame',
      (tester) async {
        await _pumpLinuxScaffold(
          tester,
          chromeState: <String, Object?>{
            'integratedChrome': true,
            'maximized': false,
            'decorationLayout': ':',
          },
        );
        expect(
          find.byKey(const ValueKey('fterm-window-btn-close')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('fterm-linux-window-border')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'disables integrated Linux chrome when native runner reports integratedChrome false and syncs initial startup mode',
      (tester) async {
        final harness = await _pumpLinuxScaffold(
          tester,
          chromeState: <String, Object?>{
            'integratedChrome': false,
            'maximized': false,
            'decorationLayout': 'icon:minimize,maximize,close',
          },
        );
        expect(
          find.byKey(const ValueKey('fterm-window-btn-close')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('fterm-linux-window-border')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('fterm-resize-edge-n')), findsNothing);
        // Persisted default is integrated, while runner booted in system mode
        // (e.g. via FTERM_LINUX_DECORATIONS=system).
        expect(
          harness.workspace.initialLinuxWindowDecorationMode,
          equals(LinuxWindowDecorationMode.system),
        );
        expect(harness.workspace.linuxWindowDecorationRestartRequired, isTrue);
        harness.workspace.setLinuxWindowDecorationMode(.system);
        expect(harness.workspace.linuxWindowDecorationRestartRequired, isFalse);
      },
    );

    testWidgets(
      'offsets _AutomationCornerPill below integrated titlebar strip when tab bar is hidden',
      (tester) async {
        final harness = await _pumpLinuxScaffold(
          tester,
          chromeState: <String, Object?>{
            'integratedChrome': true,
            'maximized': false,
            'decorationLayout': 'icon:minimize,maximize,close',
          },
        );
        final port = await tester.runAsync(() async {
          final sock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
          final p = sock.port;
          await sock.close();
          return p;
        });
        harness.workspace.automationDriver.setPort(port!);
        await tester.runAsync(
          () => harness.workspace.automationDriver.setEnabled(true),
        );
        harness.workspace.setDockPosition(DockPosition.hidden);
        await tester.pump();
        final closeRect = tester.getRect(
          find.byKey(const ValueKey('fterm-window-btn-close')),
        );
        final pillRect = tester.getRect(
          find.byKey(const ValueKey('fterm-automation-corner-pill')),
        );
        expect(pillRect.top, greaterThanOrEqualTo(closeRect.bottom));
      },
    );

    test('closeHoverForegroundFor chooses contrasting glyph color for light and dark reds', () {
      expect(
        LinuxWindowControlButtons.closeHoverForegroundFor(
          const Color(0xFFF38BA8),
        ),
        equals(const Color(0xFF111111)),
      );
      expect(
        LinuxWindowControlButtons.closeHoverForegroundFor(
          const Color(0xFFC42B1C),
        ),
        equals(Colors.white),
      );
    });

    testWidgets(
      'skips inner Flutter resize handles when nativeResizeBorders is true and dims border on focus loss',
      (tester) async {
        await _pumpLinuxScaffold(
          tester,
          chromeState: <String, Object?>{
            'integratedChrome': true,
            'nativeResizeBorders': true,
            'maximized': false,
            'focused': true,
            'decorationLayout': 'icon:minimize,maximize,close',
          },
        );
        expect(
          find.byKey(const ValueKey('fterm-window-btn-close')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('fterm-resize-edge-n')), findsNothing);

        double borderAlpha() {
          final box = tester.widget<DecoratedBox>(
            find.byKey(const ValueKey('fterm-linux-window-border')),
          );
          final deco = box.decoration as BoxDecoration;
          return deco.border!.top.color.a;
        }

        final focusedAlpha = borderAlpha();
        await _emitWindowStateChanged(tester, focused: false);
        final unfocusedAlpha = borderAlpha();
        expect(unfocusedAlpha, lessThan(focusedAlpha));
      },
    );
  });

  group('LinuxWindowDecorationMode persistence & Settings UI', () {
    test('round-trips LinuxWindowDecorationMode in FtermPreferences JSON', () {
      expect(
        LinuxWindowDecorationMode.fromWireName(null),
        equals(LinuxWindowDecorationMode.integrated),
      );
      expect(
        LinuxWindowDecorationMode.fromWireName('system'),
        equals(LinuxWindowDecorationMode.system),
      );
      expect(
        LinuxWindowDecorationMode.fromWireName('  SYSTEM  '),
        equals(LinuxWindowDecorationMode.system),
      );
      expect(
        LinuxWindowDecorationMode.fromWireName('unknown'),
        equals(LinuxWindowDecorationMode.integrated),
      );

      const defaults = FtermPreferences();
      expect(
        defaults.toJsonString(),
        isNot(contains('linuxWindowDecorationMode')),
      );

      final systemPrefs = defaults.copyWith(
        linuxWindowDecorationMode: LinuxWindowDecorationMode.system,
      );
      expect(systemPrefs, isNot(equals(defaults)));
      expect(systemPrefs.hashCode, isNot(equals(defaults.hashCode)));
      final encoded = systemPrefs.toJsonString();
      expect(encoded, contains('"linuxWindowDecorationMode":"system"'));
      final decoded = FtermPreferences.fromJsonString(encoded);
      expect(
        decoded.linuxWindowDecorationMode,
        equals(LinuxWindowDecorationMode.system),
      );
    });

    testWidgets(
      'Settings Interface -> Window shows Linux Window Decorations on Linux only, persists selection, and triggers confirmed restart',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final storage = _MemorySettingsStorage();
        var relaunchCalls = 0;
        var exitCalls = 0;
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
          onRelaunchApp: (_) async {
            relaunchCalls += 1;
            return true;
          },
          onRequestExit: () async {
            exitCalls += 1;
          },
        );
        await tester.runAsync(workspace.start);
        addTearDown(() async {
          await tester.runAsync(workspace.dispose);
          await tester.pumpWidget(const SizedBox.shrink());
        });

        Widget buildSection(TargetPlatform platform, {bool isWeb = false}) =>
            MaterialApp(
              debugShowCheckedModeBanner: false,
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

        // Hidden on macOS, Windows, and Web.
        await tester.pumpWidget(buildSection(TargetPlatform.macOS));
        expect(
          find.byKey(const ValueKey('settings-linux-decorations-integrated')),
          findsNothing,
        );
        await tester.pumpWidget(buildSection(TargetPlatform.windows));
        expect(
          find.byKey(const ValueKey('settings-linux-decorations-integrated')),
          findsNothing,
        );
        await tester.pumpWidget(
          buildSection(TargetPlatform.linux, isWeb: true),
        );
        expect(
          find.byKey(const ValueKey('settings-linux-decorations-integrated')),
          findsNothing,
        );

        // Shown on Linux desktop; selecting System shows restart hint + button.
        await tester.pumpWidget(buildSection(TargetPlatform.linux));
        await tester.pump();
        final systemBtn = find.byKey(
          const ValueKey('settings-linux-decorations-system'),
        );
        final integratedBtn = find.byKey(
          const ValueKey('settings-linux-decorations-integrated'),
        );
        expect(integratedBtn, findsOneWidget);
        expect(systemBtn, findsOneWidget);
        expect(workspace.linuxWindowDecorationRestartRequired, isFalse);
        expect(
          find.byKey(const ValueKey('settings-linux-decorations-restart-now')),
          findsNothing,
        );

        await tester.ensureVisible(systemBtn);
        await tester.tap(systemBtn);
        await tester.pump();
        expect(
          workspace.linuxWindowDecorationMode,
          equals(LinuxWindowDecorationMode.system),
        );
        expect(workspace.linuxWindowDecorationRestartRequired, isTrue);
        expect(
          find.byKey(const ValueKey('settings-linux-decorations-restart-hint')),
          findsOneWidget,
        );

        // Selecting Integrated again clears the pending restart banner.
        await tester.tap(integratedBtn);
        await tester.pump();
        expect(workspace.linuxWindowDecorationRestartRequired, isFalse);
        expect(
          find.byKey(const ValueKey('settings-linux-decorations-restart-now')),
          findsNothing,
        );

        // Switch back to System and test Cancel Restart + external clear hygiene.
        await tester.tap(systemBtn);
        await tester.pump();
        final restartBtn = find.byKey(
          const ValueKey('settings-linux-decorations-restart-now'),
        );
        await tester.ensureVisible(restartBtn);
        await tester.tap(restartBtn);
        await tester.pump();
        final confirmBtn = find.byKey(
          const ValueKey('settings-linux-decorations-confirm-restart'),
        );
        final cancelBtn = find.byKey(
          const ValueKey('settings-linux-decorations-cancel-restart'),
        );
        expect(confirmBtn, findsOneWidget);
        expect(cancelBtn, findsOneWidget);
        expect(relaunchCalls, equals(0));

        // Cancel dismisses confirmation without relaunching.
        await tester.tap(cancelBtn);
        await tester.pump();
        expect(confirmBtn, findsNothing);
        expect(restartBtn, findsOneWidget);
        expect(relaunchCalls, equals(0));

        // Arm confirmation, then reset settings externally (reload/reset);
        // re-triggering restart-required should not re-open confirmation.
        await tester.tap(restartBtn);
        await tester.pump();
        expect(confirmBtn, findsOneWidget);
        workspace.resetSettingsToDefaults();
        await tester.pump();
        expect(workspace.linuxWindowDecorationRestartRequired, isFalse);
        await tester.tap(systemBtn);
        await tester.pump();
        expect(workspace.linuxWindowDecorationRestartRequired, isTrue);
        expect(confirmBtn, findsNothing);
        expect(restartBtn, findsOneWidget);

        // Reloading storage with integrated clears restart-required again.
        storage.setItem(
          ftermPreferencesStorageKey,
          const FtermPreferences().toJsonString(),
        );
        workspace.reloadSettingsFromStorage();
        await tester.pump();
        expect(workspace.linuxWindowDecorationRestartRequired, isFalse);

        // Confirm restart flow with active local shell.
        await tester.tap(systemBtn);
        await tester.pump();
        await tester.ensureVisible(restartBtn);
        await tester.tap(restartBtn);
        await tester.pump();
        expect(confirmBtn, findsOneWidget);
        expect(relaunchCalls, equals(0));

        await tester.tap(confirmBtn);
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        expect(relaunchCalls, equals(1));
        expect(exitCalls, equals(1));
        expect(
          storage.data[ftermPreferencesStorageKey],
          contains('"linuxWindowDecorationMode":"system"'),
        );
      },
    );

    testWidgets(
      'Restart Now relaunches immediately when no local shells or shares are active',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        var relaunchCalls = 0;
        var exitCalls = 0;
        final transport = WsClientTransport(
          serverUri: Uri.parse('ws://127.0.0.1:9/v1/client'),
        );
        final workspace = FtermWorkspaceController(
          launchConfig: CastLaunchConfig(promptForConnection: false),
          repository: CastClientRepository(transport: transport),
          localHostDriver: _FakeLocalHostDriver(),
          audioController: FtermAudioController(),
          storage: _MemorySettingsStorage(),
          resizeDebounce: Duration.zero,
          onRelaunchApp: (_) async {
            relaunchCalls += 1;
            return true;
          },
          onRequestExit: () async {
            exitCalls += 1;
          },
        );
        addTearDown(() async {
          await tester.runAsync(workspace.dispose);
          await tester.pumpWidget(const SizedBox.shrink());
        });

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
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
                    isWeb: false,
                    platformOverride: TargetPlatform.linux,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final systemBtn = find.byKey(
          const ValueKey('settings-linux-decorations-system'),
        );
        await tester.ensureVisible(systemBtn);
        await tester.tap(systemBtn);
        await tester.pump();
        final restartBtn = find.byKey(
          const ValueKey('settings-linux-decorations-restart-now'),
        );
        await tester.ensureVisible(restartBtn);
        await tester.tap(restartBtn);
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        expect(
          find.byKey(
            const ValueKey('settings-linux-decorations-confirm-restart'),
          ),
          findsNothing,
        );
        expect(relaunchCalls, equals(1));
        expect(exitCalls, equals(1));
      },
    );
  });
}
