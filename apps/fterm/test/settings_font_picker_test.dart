import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fonts/google_font_service.dart';
import 'package:fterm/src/fonts/system_font_models.dart';
import 'package:fterm/src/fonts/system_font_service.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/settings/settings_font_picker.dart';
import 'package:fterm/src/ui/settings/settings_primitives.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_flutter/termui_flutter.dart'
    show DisabledShaderBackend, GlyphStyleVariant, TerminalShaderController;

final class _MemoryStorage implements SettingsStorage {
  final Map<String, String> values = <String, String>{};

  @override
  String? getItem(String key) => values[key];

  @override
  void setItem(String key, String value) {
    values[key] = value;
  }
}

final class _NoopHostDriver implements LocalHostDriver {
  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) =>
      throw UnimplementedError();

  @override
  Future<void> dispose() async {}
}

final class _FakeSystemFontService implements SystemFontService {
  int listCalls = 0;
  bool osDiscoverySupported = true;
  Completer<({List<FontCatalogEntry> fonts, bool osDiscoverySupported})>?
  pendingGate;
  List<FontCatalogEntry> fonts = const <FontCatalogEntry>[
    FontCatalogEntry(family: 'Fira Code', source: .system, isMonospace: true),
    FontCatalogEntry(
      family: 'IBM Plex Mono',
      source: .system,
      isMonospace: true,
    ),
    FontCatalogEntry(family: 'Arial', source: .system, isMonospace: false),
  ];

  @override
  Future<({List<FontCatalogEntry> fonts, bool osDiscoverySupported})>
  listFonts() async {
    listCalls++;
    if (pendingGate case final gate?) {
      return gate.future;
    }
    return (fonts: fonts, osDiscoverySupported: osDiscoverySupported);
  }
}

final class _FakeGoogleFontService implements GoogleFontService {
  List<FontCatalogEntry> catalog = const <FontCatalogEntry>[
    FontCatalogEntry(
      family: 'JetBrains Mono',
      source: .google,
      isMonospace: true,
    ),
    FontCatalogEntry(
      family: 'Source Code Pro',
      source: .google,
      isMonospace: true,
    ),
    FontCatalogEntry(family: 'Inter', source: .google, isMonospace: false),
  ];
  final Map<String, Completer<ResolvedTerminalFont>> pendingByFamily =
      <String, Completer<ResolvedTerminalFont>>{};
  final List<String> requestedFamilies = <String>[];
  Object? nextError;

  @override
  List<FontCatalogEntry> listAvailableFonts() => catalog;

  @override
  Future<ResolvedTerminalFont> loadFamily(String family) async {
    requestedFamilies.add(family);
    if (pendingByFamily[family] case final gate?) {
      return gate.future;
    }
    if (nextError case final error?) {
      throw error;
    }
    final prefix = family.replaceAll(' ', '');
    return ResolvedTerminalFont(
      displayFamily: family,
      source: .google,
      primaryFontFamily: '${prefix}_regular',
      fontFamilyByVariant: <GlyphStyleVariant, String>{
        .regular: '${prefix}_regular',
        .bold: '${prefix}_700',
        .italic: '${prefix}_italic',
        .boldItalic: '${prefix}_700italic',
      },
    );
  }
}

FtermWorkspaceController _buildWorkspace({
  _MemoryStorage? storage,
  _FakeSystemFontService? systemFontService,
  _FakeGoogleFontService? googleFontService,
}) {
  final channel = StreamChannelController<Uint8List>();
  final transport = WsClientTransport(
    serverUri: CastLaunchConfig.defaultServerUri,
    token: 'test-token',
    channelFactory: () async => channel.foreign,
  );
  return FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: false),
    repository: CastClientRepository(transport: transport),
    localHostDriver: _NoopHostDriver(),
    audioController: FtermAudioController(
      initialMuted: false,
      requireUserGesture: false,
    ),
    storage: storage ?? _MemoryStorage(),
    resizeDebounce: Duration.zero,
    shaderController: TerminalShaderController(
      backendFactory: (_) => const DisabledShaderBackend(),
    ),
    systemFontService: systemFontService,
    googleFontService: googleFontService,
  );
}

Finder _k(String key) => find.byKey(ValueKey(key));

Future<void> _pumpPickerHarness(
  WidgetTester tester,
  FtermWorkspaceController workspace, {
  bool isWeb = false,
  TargetPlatform platform = .linux,
  Size surfaceSize = const Size(960, 760),
  Widget? trailingChild,
  bool includeSidebarConstraint = false,
  bool initiallyExpanded = false,
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final palette = FtermOverlayPalette.fromTerminalTheme(
    workspace.activeTerminalTheme,
  );
  final panelContent = SingleChildScrollView(
    padding: const EdgeInsets.all(12),
    child: BlenderSettingsPanel(
      id: 'typography-font',
      title: 'Typography',
      expanded: true,
      palette: palette,
      child: SettingsSpacedColumn(
        spacing: 8,
        children: [
          SettingsFontFamilyRow(
            workspace: workspace,
            palette: palette,
            isWeb: isWeb,
            initiallyExpanded: initiallyExpanded,
          ),
          ?trailingChild,
          SettingsFontSpecimenPreview(workspace: workspace, palette: palette),
        ],
      ),
    ),
  );
  final constrainedBody = includeSidebarConstraint
      ? Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: .stretch,
            children: [
              const SizedBox(width: 172),
              const VerticalDivider(width: 1, thickness: 1),
              Expanded(child: panelContent),
            ],
          ),
        )
      : panelContent;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: platform),
      home: Scaffold(
        backgroundColor: palette.surface,
        body: DefaultTextStyle(
          style: TextStyle(
            color: palette.foreground,
            fontFamily: castPrimaryFontFamily,
            fontSize: 12,
          ),
          child: constrainedBody,
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _disposeWorkspace(
  WidgetTester tester,
  FtermWorkspaceController workspace,
) async {
  await tester.runAsync(workspace.dispose);
  await tester.pumpWidget(const SizedBox.shrink());
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('SettingsFontFamilyRow & SettingsFontSpecimenPreview', () {
    testWidgets(
      'starts collapsed without triggering OS scan, keeps compact single-row height, and lazily loads on open',
      (tester) async {
        final sys = _FakeSystemFontService();
        final google = _FakeGoogleFontService();
        final ws = _buildWorkspace(
          systemFontService: sys,
          googleFontService: google,
        );

        await _pumpPickerHarness(
          tester,
          ws,
          trailingChild: SizedBox(
            key: const ValueKey('settings-font-increase'),
            height: 28,
            child: const Text('+'),
          ),
        );

        expect(sys.listCalls, equals(0));
        expect(_k('settings-font-family-button'), findsOneWidget);
        expect(_k('settings-font-family-reset'), findsOneWidget);
        expect(_k('settings-font-search'), findsNothing);
        expect(_k('settings-font-source-all'), findsNothing);
        expect(
          tester
              .widget<BlenderButton>(
                find.ancestor(
                  of: _k('settings-font-family-reset'),
                  matching: find.byType(BlenderButton),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(find.text('Cascadia Mono'), findsOneWidget);
        expect(find.text('Bundled'), findsOneWidget);

        final rowHeight = tester
            .getSize(find.byType(SettingsFontFamilyRow))
            .height;
        expect(rowHeight, lessThanOrEqualTo(44.0));
        final increaseRect = tester.getRect(_k('settings-font-increase'));
        expect(increaseRect.bottom, lessThan(620.0));

        await tester.tap(_k('settings-font-family-button'));
        await tester.pump();
        await tester.pump();

        expect(sys.listCalls, equals(1));
        expect(_k('settings-font-search'), findsOneWidget);
        expect(_k('settings-font-source-all'), findsOneWidget);
        expect(_k('settings-font-source-bundled'), findsOneWidget);
        expect(_k('settings-font-source-system'), findsOneWidget);
        expect(_k('settings-font-source-google'), findsOneWidget);
        expect(_k('settings-font-monospace-only'), findsOneWidget);
        expect(_k('settings-font-refresh'), findsOneWidget);

        final refreshGate =
            Completer<
              ({List<FontCatalogEntry> fonts, bool osDiscoverySupported})
            >();
        sys.pendingGate = refreshGate;
        await tester.tap(_k('settings-font-refresh'));
        await tester.pump();
        expect(sys.listCalls, equals(2));
        expect(find.text('Scanning OS fonts...'), findsOneWidget);
        refreshGate.complete((
          fonts: sys.fonts,
          osDiscoverySupported: sys.osDiscoverySupported,
        ));
        await tester.pump();
        await tester.pump();
        expect(find.text('Scanning OS fonts...'), findsNothing);

        await _disposeWorkspace(tester, ws);
      },
    );

    testWidgets(
      'filters by source tabs, search query, and monospace toggle, and supports selection + reset',
      (tester) async {
        final sys = _FakeSystemFontService();
        final google = _FakeGoogleFontService();
        final ws = _buildWorkspace(
          systemFontService: sys,
          googleFontService: google,
        );

        await _pumpPickerHarness(tester, ws);
        await tester.tap(_k('settings-font-family-button'));
        await tester.pump();
        await tester.pump();

        // Monospace only defaults to true -> proportional fonts hidden.
        final monoCheckbox = tester.widget<BlenderCheckbox>(
          _k('settings-font-monospace-only'),
        );
        expect(monoCheckbox.value, isTrue);
        expect(find.text('Arial'), findsNothing);
        expect(find.text('Inter'), findsNothing);
        expect(find.text('Fira Code'), findsOneWidget);

        // Tapping the 'Monospace only' label toggles it off, revealing proportional fonts.
        await tester.tap(find.text('Monospace only'));
        await tester.pump();
        expect(find.text('Arial'), findsOneWidget);
        expect(find.text('Inter'), findsOneWidget);

        // Source tabs filter rows cleanly.
        await tester.tap(_k('settings-font-source-bundled'));
        await tester.pump();
        expect(find.text('MesloLGS NF'), findsOneWidget);
        expect(find.text('Fira Code'), findsNothing);
        expect(find.text('JetBrains Mono'), findsNothing);

        await tester.tap(_k('settings-font-source-system'));
        await tester.pump();
        expect(find.text('Fira Code'), findsOneWidget);
        expect(find.text('Arial'), findsOneWidget);
        expect(find.text('MesloLGS NF'), findsNothing);

        await tester.tap(_k('settings-font-source-google'));
        await tester.pump();
        expect(find.text('JetBrains Mono'), findsOneWidget);
        expect(find.text('Fira Code'), findsNothing);

        await tester.tap(_k('settings-font-source-all'));
        await tester.pump();
        await tester.enterText(_k('settings-font-search'), 'ibm');
        await tester.pump();
        expect(find.text('IBM Plex Mono'), findsOneWidget);
        expect(find.text('Fira Code'), findsNothing);

        // Selecting a system font persists preference and enables Reset.
        await tester.tap(find.text('IBM Plex Mono'));
        await tester.pump();
        expect(ws.effectiveFontFamily, equals('IBM Plex Mono'));
        expect(ws.activeFontSource, equals(FtermFontSource.system));
        expect(
          tester
              .widget<BlenderButton>(
                find.ancestor(
                  of: _k('settings-font-family-reset'),
                  matching: find.byType(BlenderButton),
                ),
              )
              .onPressed,
          isNotNull,
        );

        // Reset restores Cascadia Mono.
        await tester.tap(_k('settings-font-family-reset'));
        await tester.pump();
        expect(ws.preferences.fontFamily, isNull);
        expect(ws.effectiveFontFamily, equals(castPrimaryFontFamily));
        expect(ws.activeFontSource, equals(FtermFontSource.bundled));

        await _disposeWorkspace(tester, ws);
      },
    );

    testWidgets(
      'never downloads Google Fonts on scroll; downloads on tap with spinner and inline error + retry',
      (tester) async {
        final sys = _FakeSystemFontService();
        final google = _FakeGoogleFontService()
          ..catalog = <FontCatalogEntry>[
            for (var i = 0; i < 30; i++)
              FontCatalogEntry(
                family: 'Mono Google $i',
                source: .google,
                isMonospace: true,
              ),
          ];
        final ws = _buildWorkspace(
          systemFontService: sys,
          googleFontService: google,
        );

        await _pumpPickerHarness(tester, ws);
        await tester.tap(_k('settings-font-family-button'));
        await tester.pump();
        await tester.pump();

        await tester.tap(_k('settings-font-source-google'));
        await tester.pump();

        // Scroll through the Google Fonts list — zero downloads triggered.
        final listFinder = find.descendant(
          of: find.byType(SettingsFontFamilyRow),
          matching: find.byType(ListView),
        );
        await tester.drag(listFinder, const Offset(0, -300));
        await tester.pump();
        expect(google.requestedFamilies, isEmpty);

        // Offline error on tap preserves previous font and shows inline error + Retry.
        google.nextError = const GoogleFontLoadException(
          family: 'Mono Google 0',
          kind: .networkOrCache,
          message: 'Network unreachable',
        );
        await tester.drag(listFinder, const Offset(0, 300));
        await tester.pump();
        await tester.tap(find.text('Mono Google 0'));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(ws.effectiveFontFamily, equals(castPrimaryFontFamily));
        expect(find.textContaining('Network unreachable'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);

        // Retry with pending gate shows loading spinner, then completes cleanly.
        google.nextError = null;
        final gate = Completer<ResolvedTerminalFont>();
        google.pendingByFamily['Mono Google 0'] = gate;
        await tester.tap(find.text('Retry'));
        await tester.pump();

        expect(find.byType(CircularProgressIndicator), findsWidgets);
        gate.complete(
          const ResolvedTerminalFont(
            displayFamily: 'Mono Google 0',
            source: .google,
            primaryFontFamily: 'MonoGoogle0_regular',
            fontFamilyByVariant: <GlyphStyleVariant, String>{
              .regular: 'MonoGoogle0_regular',
              .bold: 'MonoGoogle0_700',
              .italic: 'MonoGoogle0_italic',
              .boldItalic: 'MonoGoogle0_700italic',
            },
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(ws.effectiveFontFamily, equals('Mono Google 0'));
        expect(ws.activeFontSource, equals(FtermFontSource.google));
        expect(find.text('Retry'), findsNothing);

        // Non-retryable error (e.g. notFound) hides Retry button but shows Dismiss (L4).
        google.pendingByFamily.clear();
        google.nextError = const GoogleFontLoadException(
          family: 'Mono Google 1',
          kind: .notFound,
          message: 'Unknown font family',
        );
        await tester.tap(find.text('Mono Google 1'));
        await tester.pump();
        await tester.pump();
        expect(find.textContaining('Unknown font family'), findsOneWidget);
        expect(_k('settings-font-retry'), findsNothing);
        expect(_k('settings-font-error-dismiss'), findsOneWidget);

        await tester.tap(_k('settings-font-error-dismiss'));
        await tester.pump();
        expect(_k('settings-font-error'), findsNothing);

        await _disposeWorkspace(tester, ws);
      },
    );

    testWidgets(
      'displays missing OS font notice when persisted system font is not installed',
      (tester) async {
        final storage = _MemoryStorage();
        saveStoredPreferences(
          storage,
          const FtermPreferences(fontFamily: 'Menlo', fontSource: .system),
        );
        final sys = _FakeSystemFontService();
        final google = _FakeGoogleFontService();
        final ws = _buildWorkspace(
          storage: storage,
          systemFontService: sys,
          googleFontService: google,
        );

        await _pumpPickerHarness(tester, ws);
        await tester.tap(_k('settings-font-family-button'));
        await tester.pump();
        await tester.pump();

        expect(
          find.text('Not installed on this device (using fallback)'),
          findsOneWidget,
        );

        await _disposeWorkspace(tester, ws);
      },
    );

    testWidgets(
      'supports Web custom CSS family input (and hides desktop refresh button) and desktop unlisted family input',
      (tester) async {
        final webSys = _FakeSystemFontService()
          ..osDiscoverySupported = false
          ..fonts = const <FontCatalogEntry>[];
        final webWs = _buildWorkspace(
          systemFontService: webSys,
          googleFontService: _FakeGoogleFontService(),
        );

        await _pumpPickerHarness(tester, webWs, isWeb: true);
        await tester.tap(_k('settings-font-family-button'));
        await tester.pump();
        await tester.pump();

        expect(_k('settings-font-refresh'), findsNothing);
        expect(_k('settings-font-custom-input'), findsOneWidget);

        await tester.tap(_k('settings-font-source-system'));
        await tester.pump();
        expect(
          find.textContaining('OS font discovery is unavailable on Web.'),
          findsOneWidget,
        );

        // On Web, empty custom input does NOT fall back to search query.
        await tester.enterText(_k('settings-font-search'), 'UnlistedWebQuery');
        await tester.pump();
        await tester.tap(_k('settings-font-custom-apply'));
        await tester.pump();
        expect(webWs.effectiveFontFamily, equals(castPrimaryFontFamily));
        expect(webWs.activeFontSource, equals(FtermFontSource.bundled));

        await tester.enterText(
          _k('settings-font-custom-input'),
          'Berkeley Mono',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();

        expect(webWs.effectiveFontFamily, equals('Berkeley Mono'));
        expect(webWs.activeFontSource, equals(FtermFontSource.system));
        expect(
          find.text('Not installed on this device (using fallback)'),
          findsNothing,
        );
        await _disposeWorkspace(tester, webWs);

        // Desktop shows custom input when user searches an unlisted family,
        // falls back to search query on Apply, and clears stale custom text.
        final desktopWs = _buildWorkspace(
          systemFontService: _FakeSystemFontService(),
          googleFontService: _FakeGoogleFontService(),
        );
        await _pumpPickerHarness(tester, desktopWs, isWeb: false);
        await tester.tap(_k('settings-font-family-button'));
        await tester.pump();
        await tester.pump();

        expect(_k('settings-font-custom-input'), findsNothing);
        await tester.enterText(_k('settings-font-search'), 'PragmataPro');
        await tester.pump();
        expect(_k('settings-font-custom-input'), findsOneWidget);

        await tester.tap(_k('settings-font-custom-apply'));
        await tester.pump();
        expect(desktopWs.effectiveFontFamily, equals('PragmataPro'));
        expect(desktopWs.activeFontSource, equals(FtermFontSource.system));

        // Case-insensitive bundled entry resolves to canonical name & .bundled,
        // clears fontFamily to null, and disables Reset.
        await tester.enterText(_k('settings-font-search'), 'AnotherUnlisted');
        await tester.pump();
        await tester.enterText(
          _k('settings-font-custom-input'),
          'cascadia mono',
        );
        await tester.tap(_k('settings-font-custom-apply'));
        await tester.pump();
        expect(desktopWs.preferences.fontFamily, isNull);
        expect(desktopWs.effectiveFontFamily, equals(castPrimaryFontFamily));
        expect(desktopWs.activeFontSource, equals(FtermFontSource.bundled));
        expect(
          tester
              .widget<BlenderButton>(
                find.ancestor(
                  of: _k('settings-font-family-reset'),
                  matching: find.byType(BlenderButton),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<TextField>(_k('settings-font-custom-input'))
              .controller!
              .text,
          isEmpty,
        );

        // Typing into search clears stale custom text on desktop.
        await tester.enterText(
          _k('settings-font-custom-input'),
          'StaleCustomFont',
        );
        await tester.pump();
        await tester.enterText(_k('settings-font-search'), 'NextQuery');
        await tester.pump();
        expect(
          tester
              .widget<TextField>(_k('settings-font-custom-input'))
              .controller!
              .text,
          isEmpty,
        );

        await _disposeWorkspace(tester, desktopWs);
      },
    );

    testWidgets(
      'SettingsFontSpecimenPreview renders all 4 style variants, ligatures, box-drawing, and emoji with variant font families',
      (tester) async {
        final sys = _FakeSystemFontService();
        final google = _FakeGoogleFontService();
        final ws = _buildWorkspace(
          systemFontService: sys,
          googleFontService: google,
        );
        ws.setFontSize(16.0);

        await _pumpPickerHarness(tester, ws, platform: .linux);
        expect(_k('settings-font-specimen'), findsOneWidget);
        expect(
          find.textContaining('AaBbCc 0O1lI != => ┌─┐ ░▒▓ 🚀'),
          findsOneWidget,
        );

        await tester.runAsync(
          () => ws.selectFont('JetBrains Mono', source: .google),
        );
        await tester.pump();

        final spansByLabel = <String, TextSpan>{};
        void collect(InlineSpan span) {
          if (span is TextSpan) {
            final label = span.text?.trim();
            if (label != null && label.isNotEmpty) {
              spansByLabel[label] = span;
            }
            if (span.children case final children?) {
              for (final child in children) {
                collect(child);
              }
            }
          }
        }

        for (final rt in tester.widgetList<RichText>(
          find.descendant(
            of: _k('settings-font-specimen'),
            matching: find.byType(RichText),
          ),
        )) {
          collect(rt.text);
        }

        final expectedFallback = resolveCastFontFallbackChain(
          'JetBrainsMono_regular',
          platform: .linux,
          isWeb: false,
        );
        final regularStyle = spansByLabel['Regular']?.style;
        expect(regularStyle?.fontFamily, equals('JetBrainsMono_regular'));
        expect(regularStyle?.fontWeight, equals(FontWeight.normal));
        expect(regularStyle?.fontStyle, equals(FontStyle.normal));
        expect(regularStyle?.fontSize, equals(16.0));
        expect(regularStyle?.fontFamilyFallback, equals(expectedFallback));

        final boldStyle = spansByLabel['Bold']?.style;
        expect(boldStyle?.fontFamily, equals('JetBrainsMono_700'));
        expect(boldStyle?.fontWeight, equals(FontWeight.bold));
        expect(boldStyle?.fontStyle, equals(FontStyle.normal));

        final italicStyle = spansByLabel['Italic']?.style;
        expect(italicStyle?.fontFamily, equals('JetBrainsMono_italic'));
        expect(italicStyle?.fontWeight, equals(FontWeight.normal));
        expect(italicStyle?.fontStyle, equals(FontStyle.italic));

        final boldItalicStyle = spansByLabel['Bold Italic']?.style;
        expect(boldItalicStyle?.fontFamily, equals('JetBrainsMono_700italic'));
        expect(boldItalicStyle?.fontWeight, equals(FontWeight.bold));
        expect(boldItalicStyle?.fontStyle, equals(FontStyle.italic));

        final glyphSampleStyle =
            spansByLabel['AaBbCc 0O1lI != => ┌─┐ ░▒▓ 🚀']?.style;
        expect(glyphSampleStyle?.fontFamily, equals('JetBrainsMono_regular'));
        expect(glyphSampleStyle?.fontSize, equals(16.0));

        await _disposeWorkspace(tester, ws);
      },
    );

    testWidgets(
      'renders with zero overflow on narrow 520x480 sidebar-constrained viewport with error & missing-font banners',
      (tester) async {
        final storage = _MemoryStorage();
        saveStoredPreferences(
          storage,
          const FtermPreferences(fontFamily: 'Menlo', fontSource: .system),
        );
        final sys = _FakeSystemFontService();
        final google = _FakeGoogleFontService()
          ..nextError = const GoogleFontLoadException(
            family: 'JetBrains Mono',
            kind: .networkOrCache,
            message: 'Network unreachable while downloading font weights',
          );
        final ws = _buildWorkspace(
          storage: storage,
          systemFontService: sys,
          googleFontService: google,
        );
        ws.setFontSize(FtermPreferences.maxFontSize);

        await _pumpPickerHarness(
          tester,
          ws,
          surfaceSize: const Size(520, 480),
          includeSidebarConstraint: true,
        );
        expect(tester.takeException(), isNull);

        await tester.tap(_k('settings-font-family-button'));
        await tester.pump();
        await tester.pump();
        expect(_k('settings-font-missing-notice'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Trigger Google error banner inside narrow constrained panel.
        await tester.tap(_k('settings-font-source-google'));
        await tester.pump();
        await tester.tap(find.text('JetBrains Mono'));
        await tester.pump();
        await tester.pump();
        expect(_k('settings-font-error'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.enterText(_k('settings-font-search'), 'UnlistedFont');
        await tester.pump();
        expect(_k('settings-font-custom-input'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _disposeWorkspace(tester, ws);

        final webWs = _buildWorkspace(
          systemFontService: _FakeSystemFontService()
            ..osDiscoverySupported = false
            ..fonts = const <FontCatalogEntry>[],
          googleFontService: _FakeGoogleFontService(),
        );
        await _pumpPickerHarness(
          tester,
          webWs,
          isWeb: true,
          surfaceSize: const Size(520, 480),
          includeSidebarConstraint: true,
        );
        await tester.tap(_k('settings-font-family-button'));
        await tester.pump();
        await tester.pump();
        expect(tester.takeException(), isNull);

        await _disposeWorkspace(tester, webWs);
      },
    );

    testWidgets(
      'when initiallyExpanded is true, opens catalog drawer and triggers OS scan on mount',
      (tester) async {
        final sys = _FakeSystemFontService();
        final google = _FakeGoogleFontService();
        final ws = _buildWorkspace(
          systemFontService: sys,
          googleFontService: google,
        );

        await _pumpPickerHarness(tester, ws, initiallyExpanded: true);
        await tester.pump();

        expect(sys.listCalls, equals(1));
        expect(_k('settings-font-search'), findsOneWidget);
        expect(_k('settings-font-source-all'), findsOneWidget);

        // Swapping workspace while expanded loads the new workspace's catalog.
        final sys2 = _FakeSystemFontService();
        final google2 = _FakeGoogleFontService();
        final ws2 = _buildWorkspace(
          systemFontService: sys2,
          googleFontService: google2,
        );
        await _pumpPickerHarness(tester, ws2, initiallyExpanded: true);
        await tester.pump();
        expect(sys2.listCalls, equals(1));

        await _disposeWorkspace(tester, ws2);
        await tester.runAsync(ws.dispose);
      },
    );

    testWidgets(
      'initiallyExpanded defers ensureLoaded past initState and didUpdateWidget so sibling catalog listeners never throw during build (M4)',
      (tester) async {
        final sys1 = _FakeSystemFontService();
        final ws1 = _buildWorkspace(
          systemFontService: sys1,
          googleFontService: _FakeGoogleFontService(),
        );
        final sys2 = _FakeSystemFontService();
        final ws2 = _buildWorkspace(
          systemFontService: sys2,
          googleFontService: _FakeGoogleFontService(),
        );
        final palette = FtermOverlayPalette.fromTerminalTheme(
          ws1.activeTerminalTheme,
        );

        // Put _CatalogSetStateSibling in a separate branch from _M4Host so
        // _M4Host's dirty rebuild does not have _CatalogSetStateSibling as a
        // descendant (matching real FtermShellScaffold sibling listeners).
        late void Function(FtermWorkspaceController ws, bool show) updateHost;
        late void Function(FtermWorkspaceController ws) updateSibling;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  _M4SiblingBranch(
                    initialCatalog: ws1.fontCatalog,
                    onReady: (updater) => updateSibling = updater,
                  ),
                  Expanded(
                    child: _M4Host(
                      initialWorkspace: ws1,
                      palette: palette,
                      onReady: (updater) => updateHost = updater,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        // Trigger mount of SettingsFontFamilyRow(initiallyExpanded: true) inside
        // _M4Host's dirty rebuild while _M4SiblingBranch is NOT an ancestor descendant.
        updateHost(ws1, true);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.pump();
        expect(sys1.listCalls, equals(1));

        // Switch sibling to ws2 first, then swap SettingsFontFamilyRow's workspace
        // inside _M4Host's dirty rebuild (didUpdateWidget).
        updateSibling(ws2);
        await tester.pump();
        updateHost(ws2, true);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.pump();
        expect(sys2.listCalls, equals(1));

        await _disposeWorkspace(tester, ws2);
        await tester.runAsync(ws1.dispose);
      },
    );

    testWidgets(
      'memoizes filteredEntries across unrelated workspace updates while expanded (M9)',
      (tester) async {
        final sys = _FakeSystemFontService();
        final google = _FakeGoogleFontService();
        final ws = _buildWorkspace(
          systemFontService: sys,
          googleFontService: google,
        );

        await _pumpPickerHarness(tester, ws, initiallyExpanded: true);
        await tester.pump();

        final state = tester.state<SettingsFontFamilyRowState>(
          find.byType(SettingsFontFamilyRow),
        );
        final beforeResize = state.debugFilteredEntries;
        expect(beforeResize, isNotNull);
        expect(beforeResize, isNotEmpty);

        // Unrelated workspace update (changing font size) must keep the identical
        // memoized filteredEntries list instead of re-filtering on every build.
        ws.setFontSize(18.0);
        await tester.pump();

        final afterResize = state.debugFilteredEntries;
        expect(identical(afterResize, beforeResize), isTrue);

        // Changing query/filter invalidates the cache and produces a new list.
        await tester.enterText(_k('settings-font-search'), 'Fira');
        await tester.pump();
        final afterSearch = state.debugFilteredEntries;
        expect(identical(afterSearch, beforeResize), isFalse);
        expect(afterSearch!.map((e) => e.family), equals(['Fira Code']));

        await _disposeWorkspace(tester, ws);
      },
    );
  });
}

final class _M4SiblingBranch extends StatefulWidget {
  final Listenable initialCatalog;
  final void Function(void Function(FtermWorkspaceController)) onReady;

  const _M4SiblingBranch({required this.initialCatalog, required this.onReady});

  @override
  State<_M4SiblingBranch> createState() => _M4SiblingBranchState();
}

final class _M4SiblingBranchState extends State<_M4SiblingBranch> {
  late Listenable _catalog = widget.initialCatalog;

  @override
  void initState() {
    super.initState();
    widget.onReady((ws) {
      setState(() {
        _catalog = ws.fontCatalog;
      });
    });
  }

  @override
  Widget build(BuildContext context) =>
      _CatalogSetStateSibling(catalog: _catalog);
}

final class _M4Host extends StatefulWidget {
  final FtermWorkspaceController initialWorkspace;
  final FtermOverlayPalette palette;
  final void Function(void Function(FtermWorkspaceController, bool)) onReady;

  const _M4Host({
    required this.initialWorkspace,
    required this.palette,
    required this.onReady,
  });

  @override
  State<_M4Host> createState() => _M4HostState();
}

final class _M4HostState extends State<_M4Host> {
  late FtermWorkspaceController _ws = widget.initialWorkspace;
  bool _showPicker = false;

  @override
  void initState() {
    super.initState();
    widget.onReady((ws, show) {
      setState(() {
        _ws = ws;
        _showPicker = show;
      });
    });
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: _showPicker
        ? SettingsFontFamilyRow(
            workspace: _ws,
            palette: widget.palette,
            isWeb: false,
            initiallyExpanded: true,
          )
        : const SizedBox.shrink(),
  );
}

final class _CatalogSetStateSibling extends StatefulWidget {
  final Listenable catalog;

  const _CatalogSetStateSibling({required this.catalog});

  @override
  State<_CatalogSetStateSibling> createState() =>
      _CatalogSetStateSiblingState();
}

final class _CatalogSetStateSiblingState
    extends State<_CatalogSetStateSibling> {
  int _notifications = 0;

  @override
  void initState() {
    super.initState();
    widget.catalog.addListener(_onCatalogChanged);
  }

  @override
  void didUpdateWidget(_CatalogSetStateSibling oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.catalog, widget.catalog)) {
      oldWidget.catalog.removeListener(_onCatalogChanged);
      widget.catalog.addListener(_onCatalogChanged);
    }
  }

  void _onCatalogChanged() {
    setState(() {
      _notifications++;
    });
  }

  @override
  void dispose() {
    widget.catalog.removeListener(_onCatalogChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text('n=$_notifications');
}
