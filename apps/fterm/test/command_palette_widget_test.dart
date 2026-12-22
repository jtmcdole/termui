import 'dart:async';
import 'dart:convert' show jsonEncode;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/automation/automation_models.dart';
import 'package:fterm/src/automation/automation_router.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/themes/theme_catalog_controller.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/ui/fterm_shortcut_dispatcher.dart';
import 'package:fterm/src/ui/palette/fterm_command_palette_overlay.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/terminal/event.dart' as ev;
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_flutter/src/rendering/search_highlight.dart';
import 'package:termui_flutter/termui_flutter.dart';
import 'package:termui_pty/termui_pty.dart';

final class _MemStorage implements SettingsStorage {
  final Map<String, String> data = <String, String>{};
  int writeCount = 0;

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) {
    writeCount++;
    data[key] = value;
  }
}

final class _FakeScrollbackPort implements TerminalPort {
  @override
  final String id;

  @override
  final String windowTitle;

  final tui.Buffer _buffer;
  final List<ScrollbackLine> scrollbackRows = <ScrollbackLine>[];
  final List<Uint8List> sentInputs = <Uint8List>[];
  final Set<void Function()> _listeners = <void Function()>{};
  final Completer<int> _exitCode = Completer<int>();

  int oldestLine = 0;

  _FakeScrollbackPort({
    required this.id,
    int cols = 60,
    int rows = 10,
    this.windowTitle = 'zsh',
  }) : _buffer = tui.Buffer.blank(cols, rows);

  void writeLiveRow(int row, String text) {
    if (row < 0 || row >= _buffer.height) return;
    _buffer.writeString(0, row, text, const tui.Style());
  }

  void appendScrollbackLine(String text) {
    final width = _buffer.width;
    final chars = List<String>.filled(width, ' ');
    var col = 0;
    for (final ch in text.characters) {
      if (col >= width) break;
      chars[col++] = ch;
    }
    scrollbackRows.add(
      ScrollbackLine(
        width: width,
        characters: chars,
        attributes: Uint32List(width * 3),
        isWrapped: false,
      ),
    );
  }

  @override
  tui.Buffer get buffer => _buffer;

  @override
  int get cols => _buffer.width;

  @override
  int get rows => _buffer.height;

  @override
  int get renderRevision => 0;

  @override
  int get fullSyncRevision => 0;

  @override
  List<DirtyCellSpan> get dirtySpans => const <DirtyCellSpan>[];

  @override
  (int cols, int rows) get activePtySize => (_buffer.width, _buffer.height);

  @override
  CursorStateData get cursor => CursorStateData.origin;

  @override
  TerminalPortModes get modes => TerminalPortModes.defaults;

  @override
  ScrollbackWindowData get scrollbackWindow => (
    clearSeq: 0,
    oldestLine: oldestLine,
    totalLines: oldestLine + scrollbackRows.length,
  );

  @override
  List<ScrollbackLine> readScrollbackSlice(int startLine, int count) {
    final result = <ScrollbackLine>[];
    for (var i = 0; i < count; i++) {
      final idx = startLine + i - oldestLine;
      if (idx >= 0 && idx < scrollbackRows.length) {
        result.add(scrollbackRows[idx]);
      }
    }
    return result;
  }

  @override
  void setViewportSize(
    int cols,
    int rows, {
    int cellPixelWidth = 0,
    int cellPixelHeight = 0,
  }) {}

  @override
  void sendInput(Uint8List data) => sentInputs.add(Uint8List.fromList(data));

  @override
  void setShaderCapabilities(TerminalShaderCapabilities capabilities) {}

  @override
  void addListener(void Function() listener) => _listeners.add(listener);

  @override
  void removeListener(void Function() listener) => _listeners.remove(listener);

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
  void addTitleListener(void Function(String title) listener) {}

  @override
  void removeTitleListener(void Function(String title) listener) {}

  @override
  void addClipboardListener(
    void Function(String selection, String text) listener,
  ) {}

  @override
  void removeClipboardListener(
    void Function(String selection, String text) listener,
  ) {}

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  String? get workingDirectory => '/workspace/project';

  @override
  Future<void> dispose() async {
    if (!_exitCode.isCompleted) _exitCode.complete(0);
  }
}

final class _FakePromptLocalHost implements PromptIndexedPaneHost {
  @override
  final String id;

  final _FakeScrollbackPort fakePort;

  @override
  final List<int> promptLines;

  final StreamController<LocalShareSnapshot> _shareUpdates =
      StreamController<LocalShareSnapshot>.broadcast();

  _FakePromptLocalHost({
    required this.id,
    required this.fakePort,
    this.promptLines = const <int>[],
  });

  @override
  TerminalPort get port => fakePort;

  @override
  Future<int> get exitCode => fakePort.exitCode;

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
  }) => Future<SessionId>.error(UnsupportedError('unused'));

  @override
  Future<void> stopShare() async {}

  final List<tui.TerminalBrightness> colorSchemeNotifications =
      <tui.TerminalBrightness>[];

  @override
  void setColorScheme(tui.TerminalBrightness brightness) {
    colorSchemeNotifications.add(brightness);
  }

  @override
  bool isLiveRowWrapped(int row) => false;

  @override
  Future<void> dispose() async {
    await _shareUpdates.close();
    await fakePort.dispose();
  }
}

final class _FakeLocalDriver implements LocalHostDriver {
  final List<_FakePromptLocalHost> hosts = <_FakePromptLocalHost>[];
  final void Function(_FakeScrollbackPort port, List<int> prompts)?
  onPopulatePort;
  int _counter = 0;

  @override
  final bool isSupported;

  _FakeLocalDriver({this.isSupported = true, this.onPopulatePort});

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    _counter++;
    final port = _FakeScrollbackPort(
      id: 'local-$_counter',
      windowTitle: 'shell-$_counter',
    );
    final prompts = <int>[];
    onPopulatePort?.call(port, prompts);
    final host = _FakePromptLocalHost(
      id: 'host-$_counter',
      fakePort: port,
      promptLines: prompts,
    );
    hosts.add(host);
    return host;
  }

  @override
  Future<void> dispose() async {
    for (final host in hosts) {
      await host.dispose();
    }
  }
}

final class _FakeShaderProfileStore implements ShaderProfileStore {
  @override
  String? get shadersDirectoryPath => '/tmp/fterm/shaders';

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  final Map<String, String> _shaders = <String, String>{};

  @override
  Future<List<String>> listShaderFiles() async => [..._shaders.keys]..sort();

  @override
  Future<String> loadShaderSource(String pathOrKey) async =>
      _shaders[pathOrKey] ??
      (throw ShaderAssetException('Not found', pathOrKey: pathOrKey));

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) =>
      throw ShaderAssetException('Not found', pathOrKey: pathOrKey);

  @override
  Future<void> saveShaderSource(String name, String glslSource) async {
    _shaders[name] = glslSource;
  }

  @override
  Future<void> saveWallpaperBytes(String key, Uint8List bytes) async {}

  @override
  Stream<ShaderDirectoryChange> watchShaderDirectory() =>
      const Stream<ShaderDirectoryChange>.empty();

  @override
  void dispose() {}
}

final class _FakeThemeUserStore implements ThemeUserStore {
  List<ThemeCatalogEntry> entries;

  _FakeThemeUserStore(this.entries);

  @override
  String? get themesDirectoryPath => null;

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<ThemeUserLoadResult> loadUserThemes() async =>
      ThemeUserLoadResult(entries: entries);

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async => const <ThemeCatalogEntry>[];

  @override
  Future<bool> deleteUserTheme(String id) async => false;

  @override
  Stream<ThemeDirectoryChange> watchChanges() =>
      const Stream<ThemeDirectoryChange>.empty();

  @override
  void dispose() {}
}

Future<
  ({
    FtermWorkspaceController workspace,
    _FakeLocalDriver driver,
    ShaderProfileStore profileStore,
    _MemStorage storage,
  })
>
_mountShell(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.linux,
  bool isWeb = false,
  Size surfaceSize = const Size(960, 720),
  void Function(_FakeScrollbackPort port, List<int> prompts)? onPopulatePort,
  ThemeCatalogBundleLoader? themeCatalogLoader,
  ThemeUserStore? themeUserStore,
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final storage = _MemStorage();
  final driver = _FakeLocalDriver(
    isSupported: !isWeb,
    onPopulatePort: onPopulatePort,
  );
  final repo = CastClientRepository(
    transport: WsClientTransport(
      serverUri: CastLaunchConfig.defaultServerUri,
      token: '',
    ),
  );
  final audio = FtermAudioController(
    initialMuted: false,
    requireUserGesture: false,
  );
  final shaderController = TerminalShaderController(
    backendFactory: (_) => const DisabledShaderBackend(),
  );
  final profileStore = _FakeShaderProfileStore();
  final workspace = FtermWorkspaceController(
    launchConfig: CastLaunchConfig(
      serverUri: Uri.parse('ws://127.0.0.1:9999/ws'),
      promptForConnection: false,
    ),
    repository: repo,
    localHostDriver: driver,
    audioController: audio,
    storage: storage,
    resizeDebounce: Duration.zero,
    shaderController: shaderController,
    shaderProfileStore: profileStore,
    themeCatalogLoader: themeCatalogLoader,
    themeUserStore: themeUserStore,
  );

  if (!isWeb) {
    await workspace.openLocalShellTab();
  }

  addTearDown(() async {
    await tester.runAsync(workspace.dispose);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: FtermShellScaffold(
          workspace: workspace,
          onOpenUrl: (_) async => true,
          isWebOverride: isWeb,
          platformOverride: platform,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  return (
    workspace: workspace,
    driver: driver,
    profileStore: profileStore,
    storage: storage,
  );
}

String _buildTestCuratedBundleJson({int leadingFillerCount = 0}) {
  final themes = <Map<String, Object?>>[
    for (var i = 0; i < leadingFillerCount; i++)
      ThemeCatalogEntry.fromTheme(
        theme: tui.TerminalColorTheme.termuiDark.copyWith(
          id: 'iterm2:filler_${i.toString().padLeft(2, '0')}',
          name: 'Filler Theme ${i.toString().padLeft(2, '0')}',
        ),
        source: .bundled,
      ).toBundleJson(),
  ];
  final storm = ThemeCatalogEntry.fromTheme(
    theme: tui.TerminalColorTheme.solarizedDark.copyWith(
      id: 'iterm2:tokyonight_storm',
      name: 'TokyoNight Storm',
    ),
    source: .bundled,
    pairedThemeId: 'iterm2:tokyonight_day',
  );
  final day = ThemeCatalogEntry.fromTheme(
    theme: tui.TerminalColorTheme.solarizedLight.copyWith(
      id: 'iterm2:tokyonight_day',
      name: 'TokyoNight Day',
    ),
    source: .bundled,
    pairedThemeId: 'iterm2:tokyonight_storm',
  );
  themes
    ..add(storm.toBundleJson())
    ..add(day.toBundleJson());
  return jsonEncode(<String, Object?>{'schemaVersion': 1, 'themes': themes});
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('Command Palette entry hotkeys, toolbar button & PTY safety', () {
    testWidgets(
      'opens via Ctrl+Shift+P on Linux/Win, toggles off on re-press, keeps Ctrl+P bound to PTY, and works via top bar & left rail buttons',
      (tester) async {
        final env = await _mountShell(tester, platform: TargetPlatform.linux);
        final ws = env.workspace;
        final port = env.driver.hosts.first.fakePort;

        // Plain Ctrl+P must pass straight through to the PTY (0x10).
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(ws.activeOverlay, FtermOverlay.none);
        expect(port.sentInputs.any((bytes) => bytes.contains(0x10)), isTrue);

        // Ctrl+Shift+P opens Command Palette in '>' mode.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(ws.activeOverlay, FtermOverlay.commandPalette);
        final inputField = tester.widget<TextField>(
          find.byKey(const ValueKey('palette-input')),
        );
        expect(inputField.controller?.text, '>');

        // Re-pressing Ctrl+Shift+P toggles/dismisses the palette cleanly.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.none);

        // Toolbar button in top bar opens palette.
        await tester.tap(
          find.byKey(const ValueKey('fterm-command-palette-button')),
        );
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.commandPalette);
        ws.dismissOverlay();
        await tester.pumpAndSettle();

        // Toolbar button also exists in left tab rail.
        ws.setDockPosition(DockPosition.left);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('fterm-command-palette-button')),
        );
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.commandPalette);
      },
    );

    testWidgets(
      'opens via Cmd+Shift+P on macOS desktop and toggles off cleanly while leaving Cmd+P unbound',
      (tester) async {
        final env = await _mountShell(tester, platform: TargetPlatform.macOS);
        final ws = env.workspace;
        final dispatcher = FtermShortcutDispatcher(
          workspace: ws,
          platformOverride: TargetPlatform.macOS,
          isWebOverride: false,
        );

        // Plain Cmd+P must NOT open command palette.
        final plainCmdP = dispatcher.handleHostShortcut(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.keyP,
            logicalKey: LogicalKeyboardKey.keyP,
            timeStamp: Duration.zero,
          ),
          const {ev.Modifier.meta},
        );
        expect(plainCmdP, HostShortcutResult.unhandled);
        expect(ws.activeOverlay, FtermOverlay.none);

        // Cmd+Shift+P opens palette.
        final cmdShiftP = dispatcher.handleHostShortcut(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.keyP,
            logicalKey: LogicalKeyboardKey.keyP,
            timeStamp: Duration.zero,
          ),
          const {ev.Modifier.meta, ev.Modifier.shift},
        );
        expect(cmdShiftP, HostShortcutResult.handled);
        expect(ws.activeOverlay, FtermOverlay.commandPalette);

        // Re-pressing Cmd+Shift+P toggles off.
        final toggleOff = dispatcher.handleHostShortcut(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.keyP,
            logicalKey: LogicalKeyboardKey.keyP,
            timeStamp: Duration.zero,
          ),
          const {ev.Modifier.meta, ev.Modifier.shift},
        );
        expect(toggleOff, HostShortcutResult.handled);
        expect(ws.activeOverlay, FtermOverlay.none);
      },
    );

    testWidgets(
      'Ctrl+\\ Shift+P opens palette on Web & desktop while lowercase Ctrl+\\ p cycles previous tab (CapsLock-safe)',
      (tester) async {
        final env = await _mountShell(tester, platform: TargetPlatform.linux);
        final ws = env.workspace;
        await ws.openLocalShellTab();
        await tester.pumpAndSettle();
        expect(ws.activeTabIndex, 1);

        final webDispatcher = FtermShortcutDispatcher(
          workspace: ws,
          platformOverride: TargetPlatform.linux,
          isWebOverride: true,
        );

        // Arm leader, then press lowercase 'p' (even with uppercase character
        // as if CapsLock were on, without shift modifier): must cycle tab!
        webDispatcher.handleHostShortcut(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.backslash,
            logicalKey: LogicalKeyboardKey.backslash,
            timeStamp: Duration.zero,
          ),
          const {ev.Modifier.control},
        );
        webDispatcher.handleHostShortcut(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.keyP,
            logicalKey: LogicalKeyboardKey.keyP,
            character: 'P',
            timeStamp: Duration.zero,
          ),
          const <ev.Modifier>{},
        );
        expect(ws.activeOverlay, FtermOverlay.none);
        expect(ws.activeTabIndex, 0);

        // Arm leader, then press Shift+P: opens Command Palette on Web!
        webDispatcher.handleHostShortcut(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.backslash,
            logicalKey: LogicalKeyboardKey.backslash,
            timeStamp: Duration.zero,
          ),
          const {ev.Modifier.control},
        );
        webDispatcher.handleHostShortcut(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.keyP,
            logicalKey: LogicalKeyboardKey.keyP,
            character: 'P',
            timeStamp: Duration.zero,
          ),
          const {ev.Modifier.shift},
        );
        expect(ws.activeOverlay, FtermOverlay.commandPalette);

        // Re-arming leader and pressing Shift+P toggles the palette off on Web.
        webDispatcher.handleHostShortcut(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.backslash,
            logicalKey: LogicalKeyboardKey.backslash,
            timeStamp: Duration.zero,
          ),
          const {ev.Modifier.control},
        );
        webDispatcher.handleHostShortcut(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.keyP,
            logicalKey: LogicalKeyboardKey.keyP,
            character: 'P',
            timeStamp: Duration.zero,
          ),
          const {ev.Modifier.shift},
        );
        expect(ws.activeOverlay, FtermOverlay.none);

        // Same toggle symmetry on desktop via leader chord.
        final desktopDispatcher = FtermShortcutDispatcher(
          workspace: ws,
          platformOverride: TargetPlatform.linux,
          isWebOverride: false,
        );
        for (final expected in const <FtermOverlay>[
          FtermOverlay.commandPalette,
          FtermOverlay.none,
        ]) {
          desktopDispatcher.handleHostShortcut(
            const KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.backslash,
              logicalKey: LogicalKeyboardKey.backslash,
              timeStamp: Duration.zero,
            ),
            const {ev.Modifier.control},
          );
          desktopDispatcher.handleHostShortcut(
            const KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.keyP,
              logicalKey: LogicalKeyboardKey.keyP,
              character: 'P',
              timeStamp: Duration.zero,
            ),
            const {ev.Modifier.shift},
          );
          expect(ws.activeOverlay, expected);
        }
      },
    );

    testWidgets(
      'Help overlay lists Command Palette shortcuts and AutomationRouter parses commandPalette overlay',
      (tester) async {
        final env = await _mountShell(tester, platform: TargetPlatform.linux);
        final ws = env.workspace;

        ws.setOverlay(FtermOverlay.help);
        await tester.pumpAndSettle();
        expect(find.text('Ctrl+Shift+P / Cmd+Shift+P'), findsOneWidget);
        expect(find.text(r'Ctrl+\ then Shift+P'), findsOneWidget);

        final router = AutomationRouter(
          workspace: ws,
          windowBridge: const UnsupportedAutomationWindowBridge(),
          readPointerDispatcher: () => null,
          awaitFrameSettle: () async {},
        );
        final res = await router.handleRequest(
          const AutomationHttpRequest(
            method: 'POST',
            path: '/v1/ui',
            body: <String, Object?>{'overlay': 'commandPalette'},
          ),
        );
        expect(res.statusCode, 200);
        expect(ws.activeOverlay, FtermOverlay.commandPalette);
      },
    );
  });

  group('Top-anchored layout, transparent scrim, modes, commands & MRU', () {
    testWidgets(
      'renders top-anchored with transparent click-to-dismiss scrim that rolls back uncommitted scroll preview safely',
      (tester) async {
        final env = await _mountShell(
          tester,
          onPopulatePort: (port, prompts) {
            for (var i = 0; i < 60; i++) {
              port.appendScrollbackLine('history line $i');
            }
          },
        );
        final ws = env.workspace;
        final pane = ws.focusedPane!;
        expect(pane.scrollOffsetLines, 0);

        ws.openCommandPalette(initialInput: ':');
        await tester.pumpAndSettle();

        // Top-anchored near y=36 (well above vertical midpoint 360).
        final paletteRect = tester.getRect(
          find.byKey(const ValueKey('fterm-overlay-commandPalette')),
        );
        expect(paletteRect.top, lessThan(80.0));

        // Scrim is transparent so terminal scrollback remains visible behind it.
        final scrimBox = tester.widget<ColoredBox>(
          find.descendant(
            of: find.byKey(const ValueKey('fterm-overlay-scrim')),
            matching: find.byType(ColoredBox),
          ),
        );
        expect(scrimBox.color, Colors.transparent);

        // Live preview scroll to :50%.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          ':50%',
        );
        await tester.pumpAndSettle();
        expect(pane.scrollOffsetLines, greaterThan(0));

        // Clicking scrim outside palette rolls back scroll without tree-lock error.
        await tester.tapAt(const Offset(40, 680));
        await tester.pumpAndSettle();

        expect(ws.activeOverlay, FtermOverlay.none);
        expect(pane.scrollOffsetLines, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switches modes live, highlights fuzzy characters, navigates with Arrow/Ctrl+N/Ctrl+P, executes flat commands, and pins MRU',
      (tester) async {
        final env = await _mountShell(tester, platform: TargetPlatform.linux);
        final ws = env.workspace;

        ws.openCommandPalette(initialInput: '>');
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('palette-mode-badge')),
            matching: find.text('Commands'),
          ),
          findsOneWidget,
        );

        // Empty input enters Quick Switcher.
        await tester.enterText(find.byKey(const ValueKey('palette-input')), '');
        await tester.pumpAndSettle();
        expect(find.text('Quick Switch'), findsOneWidget);
        expect(find.text('OPEN TABS'), findsOneWidget);

        // ':' enters Go to Line, '%' enters Search, '>' returns to Commands.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          ':',
        );
        await tester.pumpAndSettle();
        expect(find.text('Go to Line'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '%',
        );
        await tester.pumpAndSettle();
        expect(find.text('Search'), findsOneWidget);

        // Execute flat Theme command (opposite brightness light theme).
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '> sollight',
        );
        await tester.pumpAndSettle();

        // Verify fuzzy matched bold accent span exists inside Text.rich/RichText.
        final richTexts = tester.widgetList<RichText>(find.byType(RichText));
        final hasBoldAccentSpan = richTexts.any((rt) {
          bool containsBold(InlineSpan span) {
            if (span is! TextSpan) return false;
            if (span.style?.fontWeight == FontWeight.w700 &&
                (span.text?.isNotEmpty ?? false)) {
              return true;
            }
            return span.children?.any(containsBold) ?? false;
          }

          return containsBold(rt.text);
        });
        expect(hasBoldAccentSpan, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(ws.activeOverlay, FtermOverlay.none);
        expect(ws.activeTerminalTheme.id, 'solarized_light');
        expect(
          ws.workspaceSettings.themeSettings.appearanceMode,
          ThemeAppearanceMode.light,
        );

        // Reopen '>' -> Solarized Light is pinned under RECENTLY USED.
        ws.openCommandPalette(initialInput: '>');
        await tester.pumpAndSettle();
        expect(find.text('RECENTLY USED'), findsOneWidget);
        expect(ws.recentCommandIds.first, 'theme.preset.solarized_light');

        // Navigate with ArrowDown / ArrowUp / Ctrl+N / Ctrl+P without losing focus.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();

        // Toggle Perf HUD via flat command.
        final perfBefore = ws.showPerfHud;
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '> Toggle Performance HUD',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.showPerfHud, !perfBefore);

        // Toggle Mute Audio via flat command.
        final muteBefore = ws.preferences.audioMuted;
        ws.openCommandPalette(initialInput: '> Toggle Mute Audio');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.preferences.audioMuted, !muteBefore);

        // Toggle a shader preset via flat command.
        ws.openCommandPalette(initialInput: '> Shader: CRT');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.foregroundShaderChain, isNotEmpty);

        // Open Settings deep-link (Shaders section).
        ws.openCommandPalette(initialInput: '> Open Shaders');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.settings);
        expect(ws.lastSettingsSection, FtermSettingsSection.shaders);
        ws.dismissOverlay();
        await tester.pumpAndSettle();

        // Open New Local Shell tab via flat command.
        final tabsBefore = ws.tabs.length;
        ws.openCommandPalette(initialInput: '> New Local Shell');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.tabs.length, tabsBefore + 1);
      },
    );

    testWidgets('hides desktop-only commands in Web mode', (tester) async {
      final env = await _mountShell(
        tester,
        platform: TargetPlatform.linux,
        isWeb: true,
      );
      final ws = env.workspace;

      ws.openCommandPalette(initialInput: '> New Local Shell');
      await tester.pumpAndSettle();
      expect(find.text('No matching commands.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('palette-input')),
        '> Open Shaders Folder',
      );
      await tester.pumpAndSettle();
      expect(find.text('No matching commands.'), findsOneWidget);
    });
  });

  group('Scrollback Jump (:) & Text Search (%) live preview and highlights', () {
    testWidgets(
      ': previews scrollback, lists OSC 133 prompts, reverts on Esc, and commits on Enter',
      (tester) async {
        final env = await _mountShell(
          tester,
          onPopulatePort: (port, prompts) {
            for (var i = 0; i < 60; i++) {
              if (i == 10) {
                port.appendScrollbackLine(r'$ git status');
                prompts.add(i);
              } else if (i == 40) {
                port.appendScrollbackLine(r'$ flutter test');
                prompts.add(i);
              } else {
                port.appendScrollbackLine('log line $i');
              }
            }
          },
        );
        final ws = env.workspace;
        final pane = ws.focusedPane!;

        // Open ':' -> shows landmarks and OSC 133 prompts.
        ws.openCommandPalette(initialInput: ':');
        await tester.pumpAndSettle();
        expect(find.textContaining('git status'), findsOneWidget);
        expect(find.textContaining('flutter test'), findsOneWidget);

        // Filter to 'git status' -> live preview scrolls pane to prompt row 10.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          ':git',
        );
        await tester.pumpAndSettle();
        expect(pane.scrollOffsetLines, greaterThan(0));

        // Esc reverts scrollback position to 0.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.none);
        expect(pane.scrollOffsetLines, 0);

        // Reopen ':10' and press Enter -> commits scrolled position.
        ws.openCommandPalette(initialInput: ':10');
        await tester.pumpAndSettle();
        final committedOffset = pane.scrollOffsetLines;
        expect(committedOffset, greaterThan(0));

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.none);
        expect(pane.scrollOffsetLines, committedOffset);
      },
    );

    testWidgets(
      '% mounts canvas highlights on TerminalSurface, supports Aa & .* toggles, invalid regex errors, Enter commit & Esc revert',
      (tester) async {
        final env = await _mountShell(
          tester,
          onPopulatePort: (port, prompts) {
            for (var i = 0; i < 40; i++) {
              if (i == 5) {
                port.appendScrollbackLine('Alpha needle first');
              } else if (i == 25) {
                port.appendScrollbackLine('Beta NEEDLE second');
              } else {
                port.appendScrollbackLine('line $i filler');
              }
            }
            port.writeLiveRow(0, 'live needle third');
          },
        );
        final ws = env.workspace;
        final pane = ws.focusedPane!;

        Finder searchHighlightOverlayFinder() => find.byWidgetPredicate(
          (w) =>
              w is CustomPaint && w.painter is TerminalSearchHighlightPainter,
        );

        // Idle: zero search highlight overlay mounted.
        expect(searchHighlightOverlayFinder(), findsNothing);

        // Type '% needle' -> 3 matches, mounts TerminalSearchHighlightPainter.
        ws.openCommandPalette(initialInput: '%');
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '% needle',
        );
        await tester.pumpAndSettle();

        expect(find.text('1 of 3 matches'), findsOneWidget);
        expect(pane.readSearchHighlights(), hasLength(3));
        expect(pane.readSearchHighlights()[0].isActive, isTrue);
        expect(searchHighlightOverlayFinder(), findsOneWidget);

        // ArrowDown advances active highlight to match 2.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(find.text('2 of 3 matches'), findsOneWidget);
        expect(pane.readSearchHighlights()[1].isActive, isTrue);

        // Toggle Aa (case sensitive) -> drops 'NEEDLE', leaving 2 matches.
        await tester.tap(
          find.byKey(const ValueKey('palette-search-case-toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.text('1 of 2 matches'), findsOneWidget);

        // Toggle .* (regex) and enter invalid regex '% [' -> error shown, no crash.
        await tester.tap(
          find.byKey(const ValueKey('palette-search-regex-toggle')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '% [',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('palette-error-message')),
          findsOneWidget,
        );
        expect(pane.readSearchHighlights(), isEmpty);

        // Enter valid regex '% (Alpha|Beta)' and press Esc -> reverts scroll & clears highlights.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '% (Alpha|Beta)',
        );
        await tester.pumpAndSettle();
        expect(find.text('1 of 2 matches'), findsOneWidget);
        expect(pane.scrollOffsetLines, greaterThan(0));

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.none);
        expect(pane.scrollOffsetLines, 0);
        expect(pane.readSearchHighlights(), isEmpty);
        expect(searchHighlightOverlayFinder(), findsNothing);

        // Reopen '% Alpha' and press Enter -> keeps scrolled position & clears highlights.
        ws.openCommandPalette(initialInput: '% Alpha');
        await tester.pumpAndSettle();
        final matchScroll = pane.scrollOffsetLines;
        expect(matchScroll, greaterThan(0));
        expect(searchHighlightOverlayFinder(), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.none);
        expect(pane.scrollOffsetLines, matchScroll);
        expect(pane.readSearchHighlights(), isEmpty);
        expect(searchHighlightOverlayFinder(), findsNothing);
      },
    );

    testWidgets(
      'supports :line jump and % search in Shader Editor tab with full selection + scrollOffset rollback on Esc',
      (tester) async {
        final env = await _mountShell(tester, platform: TargetPlatform.linux);
        final ws = env.workspace;

        await ws.openShaderEditorTab();
        await tester.pumpAndSettle();
        final editor = ws.focusedEditorPane!;
        final ctrl = editor.controller;

        // Populate a 30-line GLSL buffer and set initial cursor & scrollOffset.
        final sourceLines = <String>[
          for (var i = 1; i <= 30; i++)
            i == 20
                ? 'void mainImage(out vec4 fragColor, in vec2 fragCoord) {'
                : '// glsl line $i',
        ];
        ctrl.textController.value = tui.TextEditingValue(
          text: sourceLines.join('\n'),
          selection: const tui.TextSelection.collapsed(
            offset: 0,
            line: 0,
            column: 0,
          ),
        );
        ctrl.textController.scrollOffset = 3;
        await tester.pumpAndSettle();

        final initialSelection = ctrl.textController.value.selection;
        final initialScroll = ctrl.textController.scrollOffset;

        // Open ':20' -> previews jump to line 20 (0-based 19), Esc restores both!
        ws.openCommandPalette(initialInput: ':20');
        await tester.pumpAndSettle();
        expect(ctrl.textController.value.selection.cursorLine, 19);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(ctrl.textController.value.selection, initialSelection);
        expect(ctrl.textController.scrollOffset, initialScroll);

        // Open '% mainImage' -> previews & selects 'mainImage' on line 20; Enter commits.
        ws.openCommandPalette(initialInput: '% mainImage');
        await tester.pumpAndSettle();
        expect(find.text('1 of 1 matches'), findsOneWidget);
        expect(ctrl.textController.value.selection.cursorLine, 19);
        expect(ctrl.textController.value.selection.isCollapsed, isFalse);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.none);
        expect(ctrl.textController.value.selection.cursorLine, 19);
        expect(ctrl.textController.value.selection.isCollapsed, isFalse);
      },
    );

    testWidgets(
      'renders cleanly in narrow 520x480 viewport across all four modes with zero RenderFlex overflow',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          surfaceSize: const Size(520, 480),
          onPopulatePort: (port, prompts) {
            port.appendScrollbackLine(
              'very long scrollback line with searchable token repeated across the width of the narrow viewport',
            );
            prompts.add(0);
          },
        );
        final ws = env.workspace;

        ws.openCommandPalette(initialInput: '>');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        for (final input in const <String>['', ':', '% token', '> theme']) {
          await tester.enterText(
            find.byKey(const ValueKey('palette-input')),
            input,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'executing a > command after previewing : or % rolls back abandoned scroll and editor jumps',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          onPopulatePort: (port, prompts) {
            for (var i = 0; i < 60; i++) {
              port.appendScrollbackLine(
                i == 5 ? 'needle target row' : 'history line $i',
              );
            }
          },
        );
        final ws = env.workspace;
        final pane = ws.focusedPane!;
        expect(pane.scrollOffsetLines, 0);

        // Preview ':' jump, switch to '>' command, execute -> must roll back scroll.
        ws.openCommandPalette(initialInput: ':50%');
        await tester.pumpAndSettle();
        expect(pane.scrollOffsetLines, greaterThan(0));

        final muteBefore = ws.preferences.audioMuted;
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '> Toggle Mute Audio',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(ws.activeOverlay, FtermOverlay.none);
        expect(ws.preferences.audioMuted, !muteBefore);
        expect(pane.scrollOffsetLines, 0);
        expect(pane.readSearchHighlights(), isEmpty);

        // Preview '%' search, switch to '>' command, execute -> must roll back scroll & clear highlights.
        ws.openCommandPalette(initialInput: '% needle');
        await tester.pumpAndSettle();
        expect(pane.scrollOffsetLines, greaterThan(0));
        expect(pane.readSearchHighlights(), isNotEmpty);

        final perfBefore = ws.showPerfHud;
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '> Toggle Performance HUD',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(ws.showPerfHud, !perfBefore);
        expect(pane.scrollOffsetLines, 0);
        expect(pane.readSearchHighlights(), isEmpty);

        // Same rollback for Shader Editor when switching from ':' to '>'.
        await ws.openShaderEditorTab();
        await tester.pumpAndSettle();
        final ctrl = ws.focusedEditorPane!.controller;
        ctrl.textController.value = tui.TextEditingValue(
          text: [for (var i = 1; i <= 30; i++) '// line $i'].join('\n'),
          selection: const tui.TextSelection.collapsed(
            offset: 0,
            line: 0,
            column: 0,
          ),
        );
        ctrl.textController.scrollOffset = 2;
        await tester.pumpAndSettle();
        final initialSelection = ctrl.textController.value.selection;
        final initialScroll = ctrl.textController.scrollOffset;

        ws.openCommandPalette(initialInput: ':20');
        await tester.pumpAndSettle();
        expect(ctrl.textController.value.selection.cursorLine, 19);

        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '> Toggle Performance HUD',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(ctrl.textController.value.selection, initialSelection);
        expect(ctrl.textController.scrollOffset, initialScroll);
      },
    );

    testWidgets(
      'dismissing palette before initState post-frame callback prevents stale highlights and scroll',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          onPopulatePort: (port, prompts) {
            for (var i = 0; i < 60; i++) {
              port.appendScrollbackLine(
                i == 5 ? 'early dismiss needle' : 'filler line $i',
              );
            }
          },
        );
        final ws = env.workspace;
        final pane = ws.focusedPane!;
        expect(pane.scrollOffsetLines, 0);

        // Schedule dismissOverlay() before the overlay's own initState post-frame
        // callback so activeOverlay leaves commandPalette while mounted is still true.
        ws.openCommandPalette(initialInput: '% early dismiss needle');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ws.dismissOverlay();
        });
        await tester.pump();
        await tester.pumpAndSettle();

        expect(ws.activeOverlay, FtermOverlay.none);
        expect(pane.scrollOffsetLines, 0);
        expect(pane.readSearchHighlights(), isEmpty);
      },
    );

    testWidgets(
      'direct overlay transitions (tab open & fatal auth error) roll back command palette previews and highlights',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          onPopulatePort: (port, prompts) {
            for (var i = 0; i < 60; i++) {
              port.appendScrollbackLine(
                i == 5 ? 'transition needle' : 'line $i',
              );
            }
          },
        );
        final ws = env.workspace;
        final firstPane = ws.focusedPane!;

        ws.openCommandPalette(initialInput: '% transition needle');
        await tester.pumpAndSettle();
        expect(firstPane.scrollOffsetLines, greaterThan(0));
        expect(firstPane.readSearchHighlights(), isNotEmpty);

        // In-flight local tab open completes while commandPalette is open.
        await ws.openLocalShellTab();
        await tester.pumpAndSettle();

        expect(ws.activeOverlay, FtermOverlay.none);
        expect(firstPane.scrollOffsetLines, 0);
        expect(firstPane.readSearchHighlights(), isEmpty);

        // Snapshot capture does not overwrite an existing active preview snapshot.
        ws.selectTab(0);
        await tester.pumpAndSettle();
        ws.captureCommandPalettePreviewSnapshot();
        firstPane.setScrollOffsetLines(15);
        ws.captureCommandPalettePreviewSnapshot();
        ws.rollbackCommandPalettePreview();
        expect(firstPane.scrollOffsetLines, 0);
      },
    );

    testWidgets(
      'fatal auth error on Web rolls back command palette preview and clears highlights',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          isWeb: true,
        );
        final ws = env.workspace;
        const sessionId = SessionId('web-session-1');
        ws.openRemoteSessionTab((
          connectionId: ws.relayManager.primaryConnectionId!,
          sessionId: sessionId,
        ));
        await tester.pumpAndSettle();

        final pane = ws.focusedPane!;
        ws.openCommandPalette(initialInput: '%');
        await tester.pumpAndSettle();
        pane.setSearchHighlights(const <TerminalSearchHighlight>[
          TerminalSearchHighlight(
            virtualRow: 0,
            startCol: 0,
            endCol: 4,
            isActive: true,
          ),
        ]);
        expect(pane.readSearchHighlights(), isNotEmpty);

        clientMessageReceivedEvent.post(
          ws.repository.bus,
          const ErrorFrame(
            code: 'auth_failed',
            message: 'Session token expired',
          ),
        );
        await tester.pumpAndSettle();

        expect(ws.activeOverlay, FtermOverlay.settings);
        expect(ws.lastSettingsSection, FtermSettingsSection.connections);
        expect(pane.readSearchHighlights(), isEmpty);
      },
    );

    testWidgets(
      'keyboard navigation keeps selected row inside viewport across mixed-height headers and subtitle tiles',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          surfaceSize: const Size(640, 460),
        );
        final ws = env.workspace;
        // Record MRU entries so both RECENTLY USED and ALL COMMANDS headers render
        // above mixed title-only and subtitle shader/theme command tiles.
        ws
          ..recordRecentCommand('overlay.about')
          ..recordRecentCommand('shader.preset.crt_lottes');

        ws.openCommandPalette(initialInput: '>');
        await tester.pumpAndSettle();

        final listFinder = find.byKey(const ValueKey('palette-results-list'));
        final listRect = tester.getRect(listFinder);
        final listView = tester.widget<ListView>(listFinder);
        final scrollCtrl = listView.controller!;

        // Navigate down 24 rows past headers, title-only items, and subtitle items.
        for (var i = 0; i < 24; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
        }
        expect(scrollCtrl.offset, greaterThan(0));

        // Find the selected tile (marked by the non-transparent accent tint)
        // and verify it is visibly inside the ListView viewport.
        final selectedTileFinder = find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.color != null &&
              w.color != Colors.transparent &&
              w.padding ==
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        );
        expect(selectedTileFinder, findsOneWidget);
        final selectedRect = tester.getRect(selectedTileFinder);
        expect(selectedRect.top, greaterThanOrEqualTo(listRect.top - 2.0));
        expect(selectedRect.bottom, lessThanOrEqualTo(listRect.bottom + 2.0));

        // Navigate back up to the top and verify the first item is visible again.
        for (var i = 0; i < 24; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pump();
        }
        final topSelectedRect = tester.getRect(selectedTileFinder);
        expect(topSelectedRect.top, greaterThanOrEqualTo(listRect.top - 2.0));
        expect(
          topSelectedRect.bottom,
          lessThanOrEqualTo(listRect.bottom + 2.0),
        );
      },
    );

    testWidgets(
      'inline sliders adjust opacity, volume, and active shader params live without closing or overflowing',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          surfaceSize: const Size(360, 520),
        );
        final ws = env.workspace;
        await ws.toggleForegroundShader('crt_lottes');

        ws.openCommandPalette(initialInput: '> opacity');
        await tester.pumpAndSettle();

        // Opacity slider renders inline with live readout and stepper buttons.
        final sliderFinder = find.byKey(
          const ValueKey('palette-slider-appearance.background_opacity'),
        );
        final valueFinder = find.byKey(
          const ValueKey('palette-slider-value-appearance.background_opacity'),
        );
        final decFinder = find.byKey(
          const ValueKey('palette-slider-dec-appearance.background_opacity'),
        );
        expect(sliderFinder, findsOneWidget);
        expect(tester.widget<Text>(valueFinder).data, equals('100%'));

        // Clicking decrement steps opacity live without closing palette.
        await tester.tap(decFinder);
        await tester.pump();
        expect(ws.activeOverlay, FtermOverlay.commandPalette);
        expect(ws.backgroundOpacity, closeTo(0.95, 1e-6));
        expect(tester.widget<Text>(valueFinder).data, equals('95%'));

        // Alt+ArrowLeft also steps the selected slider via keyboard.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pump();
        expect(ws.backgroundOpacity, closeTo(0.90, 1e-6));
        expect(tester.widget<Text>(valueFinder).data, equals('90%'));

        // Switching query to shader param renders uParams0.x slider and updates live.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '> crt_lottes uParams0.x',
        );
        await tester.pump();
        final paramIncFinder = find.byKey(
          const ValueKey('palette-slider-inc-shader.param.crt_lottes.x'),
        );
        expect(paramIncFinder, findsOneWidget);
        final beforeParam = ws.shaderParamsFor('crt_lottes')[0];
        await tester.tap(paramIncFinder);
        await tester.pump();
        expect(
          ws.shaderParamsFor('crt_lottes')[0],
          closeTo(beforeParam + 0.05, 1e-5),
        );
        expect(ws.activeOverlay, FtermOverlay.commandPalette);

        // Pressing Enter on the selected slider closes the palette cleanly.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.none);
        expect(ws.recentCommandIds, contains('appearance.background_opacity'));
        expect(ws.recentCommandIds, contains('shader.param.crt_lottes.x'));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Inline theme picker & live preview', () {
    testWidgets(
      'activating theme.choose keeps overlay open, previews live with 0 DEC 2031 / 0 storage writes, and Esc rolls back cleanly',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          themeCatalogLoader: () async => _buildTestCuratedBundleJson(),
        );
        final ws = env.workspace;
        final host = env.driver.hosts.first;
        final initialThemeId = ws.activeTerminalTheme.id;

        ws.openCommandPalette(initialInput: '> Choose Color Theme');
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('palette-item-theme.choose')),
          findsOneWidget,
        );

        // Activating theme.choose keeps overlay open and enters inline picker.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(ws.activeOverlay, FtermOverlay.commandPalette);
        expect(ws.themeCatalog.isLoaded, isTrue);
        expect(find.text('Themes'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('palette-item-theme.pick.termui_dark')),
          findsOneWidget,
        );
        expect(find.text('Dark'), findsWidgets);
        expect(find.text('Light'), findsWidgets);

        final writesBefore = env.storage.writeCount;
        final decBefore = host.colorSchemeNotifications.length;

        // ArrowDown previews themes live without persisting or emitting DEC 2031.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final firstPreviewId = ws.activeTerminalTheme.id;
        expect(firstPreviewId, isNot(equals(initialThemeId)));
        expect(env.storage.writeCount, equals(writesBefore));
        expect(host.colorSchemeNotifications.length, equals(decBefore));

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final secondPreviewId = ws.activeTerminalTheme.id;
        expect(secondPreviewId, isNot(equals(firstPreviewId)));
        expect(env.storage.writeCount, equals(writesBefore));
        expect(host.colorSchemeNotifications.length, equals(decBefore));

        // ArrowUp returns to the previous preview with 0 writes / 0 DEC 2031.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals(firstPreviewId));
        expect(env.storage.writeCount, equals(writesBefore));
        expect(host.colorSchemeNotifications.length, equals(decBefore));

        // Esc dismisses overlay and rolls back to persisted theme cleanly.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, FtermOverlay.none);
        expect(ws.activeTerminalTheme.id, equals(initialThemeId));
        expect(env.storage.writeCount, equals(writesBefore));
        expect(host.colorSchemeNotifications.length, equals(decBefore));
      },
    );

    testWidgets(
      'switching to a palette prefix exits theme picker and rolls back preview without DEC 2031 or storage writes',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          themeCatalogLoader: () async => _buildTestCuratedBundleJson(),
        );
        final ws = env.workspace;
        final host = env.driver.hosts.first;
        final initialThemeId = ws.activeTerminalTheme.id;

        ws.openCommandPalette(initialInput: '> Choose Color Theme');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        final writesBefore = env.storage.writeCount;
        final decBefore = host.colorSchemeNotifications.length;

        // Filter to a curated light theme to trigger live preview.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'TokyoNight Day',
        );
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));
        expect(env.storage.writeCount, equals(writesBefore));
        expect(host.colorSchemeNotifications.length, equals(decBefore));

        // Typing '>' exits theme picker sub-mode and rolls back preview.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '>',
        );
        await tester.pump();
        expect(ws.activeOverlay, FtermOverlay.commandPalette);
        expect(find.text('Commands'), findsOneWidget);
        expect(ws.activeTerminalTheme.id, equals(initialThemeId));
        expect(env.storage.writeCount, equals(writesBefore));
        expect(host.colorSchemeNotifications.length, equals(decBefore));
      },
    );

    testWidgets(
      'Enter commits previewed curated theme, updates cached snapshot in FtermPreferences, and emits DEC 2031',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          themeCatalogLoader: () async => _buildTestCuratedBundleJson(),
        );
        final ws = env.workspace;
        final host = env.driver.hosts.first;

        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: ThemeAppearanceMode.system,
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        ws.openCommandPalette(initialInput: '> Choose Color Theme');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        final writesBefore = env.storage.writeCount;
        final decBefore = host.colorSchemeNotifications.length;

        // Filter to dark curated theme (matches dark platformBrightness -> keeps system mode).
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'TokyoNight Storm',
        );
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
        expect(env.storage.writeCount, equals(writesBefore));
        expect(host.colorSchemeNotifications.length, equals(decBefore));

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 250));

        expect(ws.activeOverlay, FtermOverlay.none);
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
        expect(
          ws.workspaceSettings.themeSettings.appearanceMode,
          equals(ThemeAppearanceMode.system),
        );
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('iterm2:tokyonight_storm'),
        );
        expect(
          ws.preferences.cachedDarkTheme?.id,
          equals('iterm2:tokyonight_storm'),
        );
        expect(env.storage.writeCount, greaterThan(writesBefore));
        expect(host.colorSchemeNotifications.length, greaterThan(decBefore));
        expect(
          host.colorSchemeNotifications.last,
          equals(tui.TerminalBrightness.dark),
        );

        // Opposite-polarity selection while in system mode switches to light mode.
        final decBeforeLight = host.colorSchemeNotifications.length;
        ws.openCommandPalette(initialInput: '> Choose Color Theme');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'TokyoNight Day',
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 250));

        expect(ws.activeOverlay, FtermOverlay.none);
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));
        expect(
          ws.workspaceSettings.themeSettings.appearanceMode,
          equals(ThemeAppearanceMode.light),
        );
        expect(
          ws.preferences.cachedLightTheme?.id,
          equals('iterm2:tokyonight_day'),
        );
        expect(
          host.colorSchemeNotifications.length,
          greaterThan(decBeforeLight),
        );
        expect(
          host.colorSchemeNotifications.last,
          equals(tui.TerminalBrightness.light),
        );
      },
    );

    testWidgets(
      'async catalog completion previews typed query, 0-match rolls back stale preview, and scrim tap rolls back cleanly',
      (tester) async {
        final gate = Completer<String>();
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          themeCatalogLoader: () => gate.future,
        );
        final ws = env.workspace;
        final host = env.driver.hosts.first;
        final storage = env.storage;

        ws.openCommandPalette(initialInput: '>choose color theme');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        // Drain debounced MRU persistence from activating `theme.choose` while
        // the catalog future is still pending.
        await tester.pump(const Duration(milliseconds: 250));

        // Type filter while catalog is still loading (0 curated entries yet).
        final decBefore = host.colorSchemeNotifications.length;
        final writesBefore = storage.writeCount;
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'tokyonight day',
        );
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('termui_dark'));

        // Catalog finishes loading -> top match previews live immediately.
        gate.complete(_buildTestCuratedBundleJson());
        await tester.pumpAndSettle();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));
        expect(host.colorSchemeNotifications.length, equals(decBefore));
        expect(storage.writeCount, equals(writesBefore));

        // 0-match query rolls back stale preview instead of leaving TokyoNight Day active.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'zzzz_no_match',
        );
        await tester.pump();
        expect(find.text('No matching themes.'), findsOneWidget);
        expect(ws.activeTerminalTheme.id, equals('termui_dark'));

        // Re-preview TokyoNight Storm, then dismiss via scrim tap -> rolls back cleanly.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'tokyonight storm',
        );
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));

        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, equals(FtermOverlay.none));
        expect(ws.activeTerminalTheme.id, equals('termui_dark'));
        expect(host.colorSchemeNotifications.length, equals(decBefore));
        expect(storage.writeCount, equals(writesBefore));
      },
    );

    testWidgets(
      'committing a theme in Theme Picker rolls back an abandoned scrollback jump preview',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          onPopulatePort: (port, prompts) {
            for (var i = 0; i < 60; i++) {
              port.appendScrollbackLine('history line $i');
            }
          },
          themeCatalogLoader: () async => _buildTestCuratedBundleJson(),
        );
        final ws = env.workspace;
        final pane = ws.focusedPane!;
        expect(pane.scrollOffsetLines, 0);

        // Preview a scrollback jump first, then switch to Choose Color Theme.
        ws.openCommandPalette(initialInput: ':');
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          ':50%',
        );
        await tester.pumpAndSettle();
        expect(pane.scrollOffsetLines, greaterThan(0));

        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '> Choose Color Theme',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'TokyoNight Storm',
        );
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));

        // Committing the theme must persist it while rolling back the abandoned scroll jump.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, equals(FtermOverlay.none));
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
        expect(pane.scrollOffsetLines, 0);
      },
    );

    testWidgets(
      'live user theme reload updates preview on edit, resets on delete with empty query, and rolls back on zero matches',
      (tester) async {
        final oceanV1 = ThemeCatalogEntry.fromTheme(
          theme: tui.TerminalColorTheme.solarizedDark.copyWith(
            id: 'user:custom_ocean',
            name: 'Custom Ocean',
          ),
          source: FtermThemeSource.user,
        );
        final oceanV2 = ThemeCatalogEntry.fromTheme(
          theme: tui.TerminalColorTheme.highContrastDark.copyWith(
            id: 'user:custom_ocean',
            name: 'Custom Ocean',
          ),
          source: FtermThemeSource.user,
        );
        final userStore = _FakeThemeUserStore(<ThemeCatalogEntry>[oceanV1]);
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          themeCatalogLoader: () async => _buildTestCuratedBundleJson(),
          themeUserStore: userStore,
        );
        final ws = env.workspace;

        ws.openCommandPalette(initialInput: '> Choose Color Theme');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        // Empty query + ArrowUp wraps to the final catalog item (user:custom_ocean).
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('user:custom_ocean'));
        expect(
          ws.activeTerminalTheme.background,
          equals(oceanV1.theme.background),
        );

        // Editing the user theme on disk refreshes the live preview colors.
        userStore.entries = <ThemeCatalogEntry>[oceanV2];
        await ws.themeCatalog.reloadUserThemes();
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('user:custom_ocean'));
        expect(
          ws.activeTerminalTheme.background,
          equals(oceanV2.theme.background),
        );

        // Deleting the previewed theme while query is empty resets preview to row 0.
        userStore.entries = const <ThemeCatalogEntry>[];
        await ws.themeCatalog.reloadUserThemes();
        await tester.pump();
        expect(
          ws.activeTerminalTheme.id,
          equals(ws.themeCatalog.entries.first.id),
        );

        // Filtered query matching only the user theme rolls back when deleted on disk.
        userStore.entries = <ThemeCatalogEntry>[oceanV1];
        await ws.themeCatalog.reloadUserThemes();
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'Custom Ocean',
        );
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('user:custom_ocean'));

        userStore.entries = const <ThemeCatalogEntry>[];
        await ws.themeCatalog.reloadUserThemes();
        await tester.pump();
        expect(find.text('No matching themes.'), findsOneWidget);
        expect(ws.activeTerminalTheme.id, equals('termui_dark'));
      },
    );

    testWidgets(
      'didUpdateWidget workspace swap detaches old themeCatalog listener and rolls back old preview',
      (tester) async {
        FtermWorkspaceController makeWorkspace(ThemeUserStore userStore) {
          final repo = CastClientRepository(
            transport: WsClientTransport(
              serverUri: CastLaunchConfig.defaultServerUri,
              token: '',
            ),
          );
          return FtermWorkspaceController(
            launchConfig: CastLaunchConfig(
              serverUri: Uri.parse('ws://127.0.0.1:9999/ws'),
              promptForConnection: false,
            ),
            repository: repo,
            localHostDriver: _FakeLocalDriver(),
            audioController: FtermAudioController(
              initialMuted: false,
              requireUserGesture: false,
            ),
            storage: _MemStorage(),
            resizeDebounce: Duration.zero,
            shaderController: TerminalShaderController(
              backendFactory: (_) => const DisabledShaderBackend(),
            ),
            shaderProfileStore: _FakeShaderProfileStore(),
            themeCatalogLoader: () async => _buildTestCuratedBundleJson(),
            themeUserStore: userStore,
          );
        }

        final store1 = _FakeThemeUserStore(const <ThemeCatalogEntry>[]);
        final store2 = _FakeThemeUserStore(const <ThemeCatalogEntry>[]);
        final ws1 = makeWorkspace(store1);
        final ws2 = makeWorkspace(store2);
        addTearDown(() async {
          await tester.runAsync(ws1.dispose);
          await tester.runAsync(ws2.dispose);
          await tester.pumpWidget(const SizedBox.shrink());
        });

        ws1.openCommandPalette(initialInput: '> Choose Color Theme');
        ws2
          ..openCommandPalette()
          ..consumeRequestedCommandPaletteInput();
        final activeWs = ValueNotifier<FtermWorkspaceController>(ws1);
        addTearDown(activeWs.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<FtermWorkspaceController>(
                valueListenable: activeWs,
                builder: (context, ws, _) => FtermCommandPaletteOverlay(
                  workspace: ws,
                  palette: FtermOverlayPalette.fromTerminalTheme(
                    ws.activeTerminalTheme,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter theme picker on ws1 and preview TokyoNight Storm.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'TokyoNight Storm',
        );
        await tester.pump();
        expect(ws1.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));

        // Swap widget.workspace to ws2 -> ws1 rolls back and detaches its listener.
        activeWs.value = ws2;
        await tester.pumpAndSettle();
        expect(ws1.activeTerminalTheme.id, equals('termui_dark'));

        // Reloading ws1's catalog must no longer drive previews on ws1 or ws2.
        await ws1.themeCatalog.reloadUserThemes();
        await tester.pump();
        expect(ws1.activeTerminalTheme.id, equals('termui_dark'));

        // Typing into the mounted picker now previews on ws2 only.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'TokyoNight Day',
        );
        await tester.pump();
        expect(ws2.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));
        expect(ws1.activeTerminalTheme.id, equals('termui_dark'));
      },
    );

    testWidgets(
      'async catalog load snaps selection to active curated theme and scrolls it into view',
      (tester) async {
        final gate = Completer<String>();
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          themeCatalogLoader: () => gate.future,
        );
        final ws = env.workspace;
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'iterm2:tokyonight_storm',
          ),
        );
        await tester.pump();

        ws.openCommandPalette(initialInput: '> Choose Color Theme');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();

        // Pad past viewport height so snapToActive actually scrolls to
        // iterm2:tokyonight_storm and ArrowDown moves directly to TokyoNight Day.
        gate.complete(_buildTestCuratedBundleJson(leadingFillerCount: 18));
        await tester.pumpAndSettle();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
        final stormFinder = find.byKey(
          const ValueKey('palette-item-theme.pick.iterm2:tokyonight_storm'),
        );
        expect(stormFinder, findsOneWidget);
        final listView = tester.widget<ListView>(
          find.descendant(
            of: find.byType(FtermCommandPaletteOverlay),
            matching: find.byType(ListView),
          ),
        );
        expect(listView.controller!.offset, greaterThan(0));

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));

        // Filtering and then clearing back to '' must still scroll the snapped
        // active theme row (_selectedIndex > 0) back into view instead of jumpTo(0).
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'TokyoNight Day',
        );
        await tester.pumpAndSettle();
        expect(listView.controller!.offset, equals(0));
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));

        await tester.enterText(find.byKey(const ValueKey('palette-input')), '');
        await tester.pumpAndSettle();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
        expect(stormFinder, findsOneWidget);
        expect(listView.controller!.offset, greaterThan(0));
      },
    );

    testWidgets(
      'whitespace during cold load does not desync preview and caret moves do not clobber selected preview',
      (tester) async {
        final gate = Completer<String>();
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          themeCatalogLoader: () => gate.future,
        );
        final ws = env.workspace;
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: ThemeAppearanceMode.dark,
            darkThemeId: 'iterm2:tokyonight_storm',
          ),
        );
        await tester.pump();

        ws.openCommandPalette(initialInput: '> Choose Color Theme');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();

        // Typing whitespace while cold leaves query empty and must not lock a
        // stale row-0 preview once the catalog completes.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          ' ',
        );
        await tester.pump();

        gate.complete(_buildTestCuratedBundleJson());
        await tester.pumpAndSettle();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));

        // Filter to 'dark', move selection down, then move the text caret:
        // selection-only controller notifications must not snap preview back to row 0.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'dark',
        );
        await tester.pump();
        final row0Id = ws.activeTerminalTheme.id;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final row1Id = ws.activeTerminalTheme.id;
        expect(row1Id, isNot(equals(row0Id)));

        final textField = tester.widget<TextField>(
          find.byKey(const ValueKey('palette-input')),
        );
        textField.controller!.selection = const TextSelection.collapsed(
          offset: 2,
        );
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals(row1Id));
      },
    );

    testWidgets(
      'handles re-opening Quick Switcher with empty input, row tap commit, Enter on 0 matches, MRU launch, and :/% exits',
      (tester) async {
        final env = await _mountShell(
          tester,
          platform: TargetPlatform.linux,
          themeCatalogLoader: () async => _buildTestCuratedBundleJson(),
        );
        final ws = env.workspace;
        final initialThemeId = ws.activeTerminalTheme.id;

        // 1. Open Theme Picker, preview TokyoNight Day, then re-open Quick
        // Switcher with initialInput: '' while input is already empty -> exits
        // Theme Picker and rolls back preview.
        ws.openCommandPalette(initialInput: '> Choose Color Theme');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));

        ws.openCommandPalette(initialInput: '');
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, equals(FtermOverlay.commandPalette));
        expect(find.text('Quick Switch'), findsOneWidget);
        expect(ws.activeTerminalTheme.id, equals(initialThemeId));

        // 2. Quick Switcher MRU launch enters Theme Picker directly.
        final mruChooseTheme = find.byKey(
          const ValueKey('palette-item-theme.choose'),
        );
        expect(mruChooseTheme, findsOneWidget);
        await tester.tap(mruChooseTheme);
        await tester.pumpAndSettle();
        expect(find.text('Themes'), findsOneWidget);

        // 3. Enter on 0 matches leaves overlay open without throwing or committing.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'zzzz_no_match',
        );
        await tester.pump();
        expect(find.text('No matching themes.'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, equals(FtermOverlay.commandPalette));
        expect(ws.activeTerminalTheme.id, equals(initialThemeId));

        // 4. ':' and '%' prefixes exit Theme Picker and roll back active previews.
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'TokyoNight Day',
        );
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          ':',
        );
        await tester.pumpAndSettle();
        expect(find.text('Go to Line'), findsOneWidget);
        expect(ws.activeTerminalTheme.id, equals(initialThemeId));

        ws.openCommandPalette(initialInput: '> Choose Color Theme');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'TokyoNight Storm',
        );
        await tester.pump();
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_storm'));
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          '%',
        );
        await tester.pumpAndSettle();
        expect(find.text('Search'), findsOneWidget);
        expect(ws.activeTerminalTheme.id, equals(initialThemeId));

        // 5. Tapping a Theme Picker tile commits the theme and closes overlay.
        ws.openCommandPalette(initialInput: '> Choose Color Theme');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('palette-input')),
          'TokyoNight Day',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(
            const ValueKey('palette-item-theme.pick.iterm2:tokyonight_day'),
          ),
        );
        await tester.pumpAndSettle();
        expect(ws.activeOverlay, equals(FtermOverlay.none));
        expect(ws.activeTerminalTheme.id, equals('iterm2:tokyonight_day'));
      },
    );
  });
}
