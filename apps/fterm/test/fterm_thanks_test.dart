import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/ui/fterm_thanks_overlay.dart';
import 'package:fterm/src/ui/thanks_catalog.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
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

FtermWorkspaceController _createWorkspace() {
  final transport = WsClientTransport(
    serverUri: Uri.parse('ws://127.0.0.1:9/v1/client'),
  );
  return FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: false),
    repository: CastClientRepository(transport: transport),
    localHostDriver: _FakeLocalHostDriver(),
    audioController: FtermAudioController(),
    storage: _MemorySettingsStorage(),
    resizeDebounce: Duration.zero,
  );
}

Widget _buildScaffoldApp(
  FtermWorkspaceController workspace, {
  required List<Uri> openedUrls,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  themeMode: ThemeMode.dark,
  darkTheme: ThemeData(
    brightness: Brightness.dark,
    fontFamily: castPrimaryFontFamily,
    fontFamilyFallback: castFallbackFontFamilies,
  ),
  home: FtermShellScaffold(
    workspace: workspace,
    onOpenUrl: openedUrls.add,
    platformOverride: TargetPlatform.windows,
    isWebOverride: false,
  ),
);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('thanksContributors catalog', () {
    test('defines unique contributors with valid GitHub URLs and initials', () {
      expect(thanksContributors, isNotEmpty);
      final handles = <String>{};
      for (final c in thanksContributors) {
        expect(c.githubHandle.trim(), isNotEmpty);
        expect(handles.add(c.githubHandle), isTrue);
        expect(
          c.profileUrl,
          equals(Uri.https('github.com', '/${c.githubHandle}')),
        );
        expect(c.initials.trim(), isNotEmpty);
        expect(c.avatarAsset, isNotNull);
      }
      expect(handles, containsAll(const <String>['pope', 'kevmoo']));

      const handleOnly = ThanksContributor(githubHandle: 'ada');
      expect(handleOnly.initials, equals('AD'));
      const singleChar = ThanksContributor(githubHandle: 'x');
      expect(singleChar.initials, equals('X'));
      const multiWord = ThanksContributor(
        githubHandle: 'grace',
        displayName: 'Grace Murray Hopper',
      );
      expect(multiWord.initials, equals('GH'));
      const blank = ThanksContributor(githubHandle: '  ');
      expect(blank.initials, equals('?'));
    });

    test('bundled avatar assets exist in rootBundle', () async {
      for (final c in thanksContributors) {
        final data = await rootBundle.load(c.avatarAsset!);
        expect(data.lengthInBytes, greaterThan(100));
      }
    });
  });

  group('FtermThanksOverlay', () {
    testWidgets(
      'opens from About, launches contributor GitHub profiles, navigates back to About, and dismisses cleanly',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final openedUrls = <Uri>[];
        final ws = _createWorkspace();
        addTearDown(() => tester.runAsync(ws.dispose));
        await tester.runAsync(ws.start);

        await tester.pumpWidget(_buildScaffoldApp(ws, openedUrls: openedUrls));
        await tester.pump();

        // 1. Open About, then tap Thanks & Contributors link.
        ws.setOverlay(FtermOverlay.about);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('about-thanks-button')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('about-thanks-button')));
        await tester.pump();

        expect(ws.activeOverlay, equals(FtermOverlay.thanks));
        expect(
          find.byKey(const ValueKey('fterm-overlay-thanks')),
          findsOneWidget,
        );
        expect(find.text('Thanks & Contributors'), findsOneWidget);
        expect(find.text('K. Adam Christensen'), findsOneWidget);
        expect(find.text('@pope'), findsOneWidget);
        expect(find.text('Kevin Moore'), findsOneWidget);
        expect(find.text('@kevmoo'), findsOneWidget);

        // 2. Tap both contributor cards -> opens GitHub profiles.
        await tester.tap(find.byKey(const ValueKey('thanks-contributor-pope')));
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('thanks-contributor-kevmoo')),
        );
        await tester.pump();
        expect(
          openedUrls,
          equals(<Uri>[
            Uri.parse('https://github.com/pope'),
            Uri.parse('https://github.com/kevmoo'),
          ]),
        );

        // 3. Back to About returns to About overlay.
        await tester.tap(find.byKey(const ValueKey('thanks-back-to-about')));
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.about));

        // 4. Open Thanks via Command Palette search ('thanks').
        ws.openCommandPalette(initialInput: '>thanks');
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('palette-item-overlay.thanks')),
        );
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.thanks));

        // 5. Done button dismisses Thanks overlay.
        await tester.tap(find.byKey(const ValueKey('thanks-done')));
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.none));

        // 6. Tapping backdrop scrim also dismisses Thanks overlay.
        ws.setOverlay(FtermOverlay.thanks);
        await tester.pump();
        await tester.tapAt(const Offset(12, 12));
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.none));
      },
    );

    testWidgets(
      'renders monogram fallback and optional note cleanly on narrow widths',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 520));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final openedUrls = <Uri>[];
        final ws = _createWorkspace();
        addTearDown(() => tester.runAsync(ws.dispose));

        final palette = FtermOverlayPalette.fromTerminalTheme(
          ws.activeTerminalTheme,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FtermThanksOverlay(
                workspace: ws,
                palette: palette,
                onOpenUrl: openedUrls.add,
                contributors: const <ThanksContributor>[
                  ThanksContributor(
                    githubHandle: 'octocat',
                    note: 'ConPTY and shader testing',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('@octocat'), findsOneWidget);
        expect(find.text('OC'), findsOneWidget);
        expect(find.text('ConPTY and shader testing'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const ValueKey('thanks-contributor-octocat')),
        );
        await tester.pump();
        expect(
          openedUrls,
          equals(<Uri>[Uri.parse('https://github.com/octocat')]),
        );
      },
    );
  });
}
