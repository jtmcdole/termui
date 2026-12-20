import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fonts/system_font_models.dart';
import 'package:fterm/src/fonts/system_font_service.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/themes/theme_catalog_controller.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/themes/theme_user_store_kv.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/ui/settings/settings_primitives.dart';
import 'package:fterm/src/ui/settings/settings_sections.dart';
import 'package:fterm/src/ui/settings/settings_theme_picker.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_flutter/termui_flutter.dart'
    show DisabledShaderBackend, TerminalShaderController;

final class _MemStorage implements SettingsStorage {
  final Map<String, String> _map = <String, String>{};
  @override
  String? getItem(String key) => _map[key];
  @override
  void setItem(String key, String value) => _map[key] = value;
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
  @override
  Future<({List<FontCatalogEntry> fonts, bool osDiscoverySupported})>
  listFonts() async =>
      (fonts: const <FontCatalogEntry>[], osDiscoverySupported: true);
}

final class _SpyImportXFile extends XFile {
  final String fileName;
  final int byteLength;
  final Uint8List bytes;
  int openReadCalls = 0;

  _SpyImportXFile({
    required this.fileName,
    required this.byteLength,
    Uint8List? bytes,
  }) : bytes = bytes ?? Uint8List(0),
       super('');

  @override
  String get name => fileName;

  @override
  Future<int> length() async => byteLength;

  @override
  Stream<Uint8List> openRead([int? start, int? end]) async* {
    openReadCalls++;
    yield bytes;
  }
}

final class _ConfigurableThemeUserStore implements ThemeUserStore {
  @override
  final String? themesDirectoryPath;

  final List<ThemeCatalogEntry> entries;
  final Future<List<ThemeCatalogEntry>> Function(
    String filename,
    Uint8List bytes,
  )?
  onImport;
  final Future<bool> Function(String id)? onDelete;

  const _ConfigurableThemeUserStore({
    this.themesDirectoryPath,
    this.entries = const <ThemeCatalogEntry>[],
    this.onImport,
    this.onDelete,
  });

  @override
  Future<void> ensureDirectory() => Future<void>.value();

  @override
  Future<ThemeUserLoadResult> loadUserThemes() async =>
      ThemeUserLoadResult(entries: entries);

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async => onImport != null
      ? onImport!(filename, bytes)
      : const <ThemeCatalogEntry>[];

  @override
  Future<bool> deleteUserTheme(String id) async =>
      onDelete != null ? onDelete!(id) : false;

  @override
  Stream<ThemeDirectoryChange> watchChanges() =>
      const Stream<ThemeDirectoryChange>.empty();

  @override
  void dispose() {}
}

Finder _k(String key) => find.byKey(ValueKey(key));

String _buildTestBundleJson() {
  final storm = tui.TerminalColorTheme(
    id: 'iterm2:tokyonight_storm',
    name: 'TokyoNight Storm',
    brightness: .dark,
    foreground: const tui.Color(0xC0, 0xCA, 0xF5),
    background: const tui.Color(0x24, 0x28, 0x3B),
    cursorColor: const tui.Color(0xC0, 0xCA, 0xF5),
    cursorTextColor: const tui.Color(0x1D, 0x20, 0x2F),
    selectionBackground: const tui.Color(0x36, 0x4A, 0x82),
    selectionForeground: const tui.Color(0xC0, 0xCA, 0xF5),
    ansi: tui.TerminalColorTheme.termuiDark.ansi,
  );
  final day = tui.TerminalColorTheme(
    id: 'iterm2:tokyonight_day',
    name: 'TokyoNight Day',
    brightness: .light,
    foreground: const tui.Color(0x37, 0x60, 0xBF),
    background: const tui.Color(0xE1, 0xE2, 0xE7),
    cursorColor: const tui.Color(0x37, 0x60, 0xBF),
    cursorTextColor: const tui.Color(0xE1, 0xE2, 0xE7),
    selectionBackground: const tui.Color(0xB7, 0xC1, 0xE3),
    ansi: tui.TerminalColorTheme.termuiLight.ansi,
  );
  final darkOnly = tui.TerminalColorTheme(
    id: 'iterm2:vesper',
    name: 'Vesper',
    brightness: .dark,
    foreground: const tui.Color(0xFF, 0xFF, 0xFF),
    background: const tui.Color(0x10, 0x10, 0x10),
    cursorColor: const tui.Color(0xFF, 0xC7, 0x99),
    cursorTextColor: const tui.Color(0x10, 0x10, 0x10),
    selectionBackground: const tui.Color(0x33, 0x33, 0x33),
    ansi: tui.TerminalColorTheme.termuiDark.ansi,
  );
  final mocha = tui.TerminalColorTheme.catppuccinMocha.copyWith(
    id: 'iterm2:catppuccin_mocha',
    name: 'Catppuccin Mocha',
  );
  return jsonEncode(<String, Object?>{
    'schemaVersion': 1,
    'upstreamCommit': 'test-sha',
    'themes': <Object?>[
      ThemeCatalogEntry.fromTheme(
        theme: storm,
        source: .bundled,
        pairedThemeId: day.id,
      ).toBundleJson(),
      ThemeCatalogEntry.fromTheme(
        theme: day,
        source: .bundled,
        pairedThemeId: storm.id,
      ).toBundleJson(),
      ThemeCatalogEntry.fromTheme(
        theme: darkOnly,
        source: .bundled,
      ).toBundleJson(),
      ThemeCatalogEntry.fromTheme(
        theme: mocha,
        source: .bundled,
      ).toBundleJson(),
    ],
  });
}

String _buildGhosttySample({String background = '#1a1b26'}) {
  final buf = StringBuffer();
  for (var i = 0; i < 16; i++) {
    final hex = (0x20 + i * 12).toRadixString(16).padLeft(2, '0');
    buf.writeln('palette = $i=#${hex}66aa');
  }
  buf.writeln('background = $background');
  buf.writeln('foreground = #c0caf5');
  return buf.toString();
}

FtermWorkspaceController _buildWorkspace({
  SettingsStorage? storage,
  ThemeUserStore? themeUserStore,
  ThemeCatalogBundleLoader? themeCatalogLoader,
  Future<void> Function(String directoryPath)? openDirectoryHandler,
}) {
  final transport = WsClientTransport(
    serverUri: Uri.parse('ws://127.0.0.1:0/ws'),
    token: 'test-token',
  );
  final repo = CastClientRepository(transport: transport);
  return FtermWorkspaceController(
    launchConfig: CastLaunchConfig(
      serverUri: Uri.parse('ws://127.0.0.1:0/ws'),
      token: 'test-token',
      promptForConnection: false,
    ),
    repository: repo,
    localHostDriver: _NoopHostDriver(),
    audioController: FtermAudioController(),
    shaderController: TerminalShaderController(
      backend: DisabledShaderBackend(),
    ),
    systemFontService: _FakeSystemFontService(),
    storage: storage ?? _MemStorage(),
    resizeDebounce: Duration.zero,
    themeUserStore: themeUserStore ?? const _ConfigurableThemeUserStore(),
    themeCatalogLoader:
        themeCatalogLoader ?? () async => _buildTestBundleJson(),
    openDirectoryHandler: openDirectoryHandler,
  );
}

Future<void> _disposeWs(
  WidgetTester tester,
  FtermWorkspaceController ws,
) async {
  await tester.runAsync(ws.dispose);
  await tester.pumpWidget(const SizedBox.shrink());
}

Future<void> _pumpSettingsOverlay(
  WidgetTester tester,
  FtermWorkspaceController ws, {
  Size surfaceSize = const Size(820, 620),
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: FtermShellScaffold(workspace: ws, onOpenUrl: (_) {}),
    ),
  );
  await ws.themeCatalog.ensureLoaded();
  await tester.pumpAndSettle();
}

Future<void> _pumpThemesSection(
  WidgetTester tester,
  FtermWorkspaceController ws, {
  bool isWeb = false,
  ThemeImportFilePicker? pickThemeImportFile,
  bool ensureLoaded = true,
  Size surfaceSize = const Size(820, 620),
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SettingsThemesSection(
            workspace: ws,
            palette: FtermOverlayPalette.fromTerminalTheme(
              ws.activeTerminalTheme,
            ),
            isWeb: isWeb,
            pickThemeImportFile: pickThemeImportFile,
          ),
        ),
      ),
    ),
  );
  if (ensureLoaded) {
    await ws.themeCatalog.ensureLoaded();
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('SettingsThemeSpecimenPreview & pairing', () {
    testWidgets(
      'renders reverse-video cursor on termui_dark and respects custom cursorColor override',
      (tester) async {
        const customCursor = tui.Color(0xFF, 0x33, 0x99);
        final ws = _buildWorkspace();
        ws.openSettingsOverlay(initialSection: .themes);

        await _pumpSettingsOverlay(tester, ws);

        // Default termui_dark uses inverse foreground cursor.
        expect(_k('settings-theme-specimen-preview'), findsOneWidget);
        expect(_k('settings-theme-specimen-header'), findsOneWidget);
        final defaultCursor = tester.widget<Container>(
          _k('settings-theme-specimen-cursor'),
        );
        expect(
          defaultCursor.color,
          equals(Color(tui.TerminalColorTheme.termuiDark.foreground.argb)),
        );

        // Explicit custom cursor override bypasses inverse fallback on termui_dark.
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            customOverrides: const tui.CustomPaletteOverrides(
              cursorColor: customCursor,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final overrideCursor = tester.widget<Container>(
          _k('settings-theme-specimen-cursor'),
        );
        expect(overrideCursor.color, equals(Color(customCursor.argb)));

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'renders system dark/light slots, pairing chip, paired status, unlinked fallback, and cross-polarity guard with zero layout shift',
      (tester) async {
        final ws = _buildWorkspace();
        ws.openSettingsOverlay(initialSection: .themes);

        await _pumpSettingsOverlay(tester, ws);

        expect(_k('settings-theme-pair-status'), findsOneWidget);
        expect(find.text('Paired: TermUI Light'), findsOneWidget);
        expect(_k('settings-theme-pair-chip'), findsNothing);
        expect(_k('settings-theme-slot-dark'), findsOneWidget);
        expect(_k('settings-theme-slot-light'), findsOneWidget);
        expect(_k('settings-theme-slot-active-dark'), findsOneWidget);
        expect(_k('settings-theme-group-neutral'), findsOneWidget);

        final initialSpecimenHeight = tester
            .getSize(_k('settings-theme-specimen-preview'))
            .height;
        final initialSearchTop = tester
            .getTopLeft(_k('settings-theme-search-field'))
            .dy;

        // Selecting TokyoNight Storm offers Pair Light chip with zero layout shift.
        await tester.enterText(_k('settings-theme-search-field'), 'tokyonight');
        await tester.pump();
        await tester.tap(_k('settings-theme-row-iterm2:tokyonight_storm'));
        await tester.pumpAndSettle();
        expect(_k('settings-theme-pair-chip'), findsOneWidget);
        expect(find.text('Pair Light: TokyoNight Day'), findsOneWidget);
        final semantics = tester.ensureSemantics();
        try {
          expect(
            tester.getSemantics(_k('settings-theme-pair-chip')),
            matchesSemantics(
              label: 'Pair Light: TokyoNight Day',
              tooltip: 'Set Light Theme to TokyoNight Day',
              isButton: true,
              isEnabled: true,
              hasEnabledState: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
            ),
          );
        } finally {
          semantics.dispose();
        }
        expect(
          tester.getSize(_k('settings-theme-specimen-preview')).height,
          equals(initialSpecimenHeight),
        );
        expect(
          tester.getTopLeft(_k('settings-theme-search-field')).dy,
          equals(initialSearchTop),
        );

        // One-click Pair Light updates light slot and transitions to paired badge.
        await tester.tap(_k('settings-theme-pair-chip'));
        await tester.pumpAndSettle();
        expect(
          ws.workspaceSettings.themeSettings.lightThemeId,
          equals('iterm2:tokyonight_day'),
        );
        expect(_k('settings-theme-pair-chip'), findsNothing);
        expect(_k('settings-theme-pair-status'), findsOneWidget);
        expect(find.text('Paired: TokyoNight Day'), findsOneWidget);

        // Unlinked dark-only theme clears pairing controls without layout shift.
        await tester.enterText(_k('settings-theme-search-field'), 'vesper');
        await tester.pump();
        await tester.tap(_k('settings-theme-row-iterm2:vesper'));
        await tester.pumpAndSettle();
        expect(_k('settings-theme-pair-chip'), findsNothing);
        expect(_k('settings-theme-pair-status'), findsNothing);
        expect(
          tester.getSize(_k('settings-theme-specimen-preview')).height,
          equals(initialSpecimenHeight),
        );

        // Editing Light slot previews TokyoNight Day and offers Pair Dark.
        await tester.enterText(_k('settings-theme-search-field'), 'tokyonight');
        await tester.pump();
        await tester.tap(_k('settings-theme-slot-light'));
        await tester.pump();
        await tester.tap(_k('settings-theme-row-iterm2:tokyonight_day'));
        await tester.pumpAndSettle();
        final previewCard = tester.widget<Container>(
          _k('settings-theme-specimen-preview'),
        );
        expect(
          (previewCard.decoration! as BoxDecoration).color,
          equals(const Color(0xFFE1E2E7)),
        );
        expect(_k('settings-theme-pair-chip'), findsOneWidget);
        expect(find.text('Pair Dark: TokyoNight Storm'), findsOneWidget);

        await tester.tap(_k('settings-theme-pair-chip'));
        await tester.pumpAndSettle();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('iterm2:tokyonight_storm'),
        );
        expect(_k('settings-theme-pair-status'), findsOneWidget);

        // Explicit Light/Dark modes hide pairing controls.
        for (final mode in const <ThemeAppearanceMode>[.light, .dark]) {
          ws.setThemeSettings(
            ws.workspaceSettings.themeSettings.copyWith(appearanceMode: mode),
          );
          await tester.pumpAndSettle();
          expect(_k('settings-theme-pair-chip'), findsNothing);
          expect(_k('settings-theme-pair-status'), findsNothing);
        }

        // Cross-polarity selection (dark theme in Light slot) hides pairing controls.
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(appearanceMode: .system),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          _k('settings-theme-row-iterm2:tokyonight_storm'),
        );
        await tester.pump();
        await tester.tap(_k('settings-theme-row-iterm2:tokyonight_storm'));
        await tester.pumpAndSettle();
        expect(_k('settings-theme-pair-chip'), findsNothing);
        expect(_k('settings-theme-pair-status'), findsNothing);

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'renders cleanly in compact 520x480 viewport and at 2.0x text scaling without overflow',
      (tester) async {
        final ws = _buildWorkspace();
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: .system,
            darkThemeId: 'iterm2:vesper',
            lightThemeId: 'iterm2:tokyonight_day',
          ),
        );
        ws.openSettingsOverlay(initialSection: .themes);

        await _pumpSettingsOverlay(
          tester,
          ws,
          surfaceSize: const Size(520, 480),
        );
        await tester.tap(_k('settings-theme-slot-light'));
        await tester.pumpAndSettle();
        expect(_k('settings-theme-pair-chip'), findsOneWidget);
        expect(tester.takeException(), isNull);

        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        final scaledHeaderSize = tester.getSize(
          _k('settings-theme-specimen-header'),
        );
        final scaledChipSize = tester.getSize(_k('settings-theme-pair-chip'));
        expect(scaledHeaderSize.height, greaterThan(30));
        expect(scaledChipSize.height, lessThan(scaledHeaderSize.height));
        expect(tester.takeException(), isNull);

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'canonicalizes legacy catppuccin_mocha theme ID and renders selected checkmark',
      (tester) async {
        final ws = _buildWorkspace();
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: .dark,
            darkThemeId: 'catppuccin_mocha',
          ),
        );
        await _pumpThemesSection(tester, ws);

        await tester.enterText(_k('settings-theme-search-field'), 'catppuccin');
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: _k('settings-theme-row-iterm2:catppuccin_mocha'),
            matching: find.byIcon(Icons.check),
          ),
          findsOneWidget,
        );

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'inactive system slot specimen uses unloaded cached snapshot and falls back to slot polarity when missing',
      (tester) async {
        final dayTheme = tui.TerminalColorTheme(
          id: 'iterm2:tokyonight_day',
          name: 'TokyoNight Day',
          brightness: .light,
          foreground: const tui.Color(0x37, 0x60, 0xBF),
          background: const tui.Color(0xE1, 0xE2, 0xE7),
          cursorColor: const tui.Color(0x37, 0x60, 0xBF),
          cursorTextColor: const tui.Color(0xE1, 0xE2, 0xE7),
          selectionBackground: const tui.Color(0xB7, 0xC1, 0xE3),
          ansi: tui.TerminalColorTheme.termuiLight.ansi,
        );
        final loaderCompleter = Completer<String>();
        const customCursor = tui.Color(0xFF, 0x55, 0x00);
        final storage = _MemStorage();
        saveStoredSettings(
          storage,
          const CastWorkspaceSettings(
            themeSettings: TerminalThemeSettings(
              appearanceMode: .system,
              darkThemeId: 'termui_dark',
              lightThemeId: 'iterm2:tokyonight_day',
              customOverrides: tui.CustomPaletteOverrides(
                cursorColor: customCursor,
              ),
            ),
          ),
        );
        saveStoredPreferences(
          storage,
          FtermPreferences(cachedLightTheme: dayTheme),
        );
        final ws = _buildWorkspace(
          storage: storage,
          themeCatalogLoader: () => loaderCompleter.future,
        );

        await _pumpThemesSection(tester, ws, ensureLoaded: false);
        await tester.tap(_k('settings-theme-slot-light'));
        await tester.pump();

        final cachedPreview = tester.widget<Container>(
          _k('settings-theme-specimen-preview'),
        );
        expect(
          (cachedPreview.decoration! as BoxDecoration).color,
          equals(const Color(0xFFE1E2E7)),
        );
        final cachedCursor = tester.widget<Container>(
          _k('settings-theme-specimen-cursor'),
        );
        expect(cachedCursor.color, equals(Color(customCursor.argb)));

        loaderCompleter.complete(_buildTestBundleJson());
        await ws.themeCatalog.ensureLoaded();
        await tester.pumpAndSettle();

        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: .system,
            darkThemeId: 'termui_dark',
            lightThemeId: 'user:deleted_light',
            customOverrides: tui.CustomPaletteOverrides.empty,
          ),
        );
        await tester.pumpAndSettle();
        expect(_k('settings-theme-missing-notice'), findsOneWidget);
        final fallbackPreview = tester.widget<Container>(
          _k('settings-theme-specimen-preview'),
        );
        expect(
          (fallbackPreview.decoration! as BoxDecoration).color,
          equals(Color(tui.TerminalColorTheme.termuiLight.background.argb)),
        );

        await _disposeWs(tester, ws);
      },
    );
  });

  group('Import, delete, Web gating, and workspace-swap guards', () {
    testWidgets(
      'imports single Ghostty theme, multi-theme JSON bundle, handles cancel, and deletes cleanly',
      (tester) async {
        final kvBacking = <String, String>{};
        final userStore = KeyValueThemeUserStore(
          read: (k) => kvBacking[k],
          write: (k, v) => kvBacking[k] = v,
        );
        final ws = _buildWorkspace(themeUserStore: userStore);

        // 1. File-picker cancel returns null without status banner or mutation.
        await _pumpThemesSection(
          tester,
          ws,
          pickThemeImportFile: () async => null,
        );
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pumpAndSettle();
        expect(_k('settings-theme-import-status'), findsNothing);
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('termui_dark'),
        );

        // 2. Single Ghostty theme import asserts exact success copy.
        await _pumpThemesSection(
          tester,
          ws,
          pickThemeImportFile: () async => (
            filename: 'My Custom.ghostty',
            bytes: Uint8List.fromList(utf8.encode(_buildGhosttySample())),
          ),
        );
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pumpAndSettle();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:my_custom'),
        );
        expect(
          tester.widget<Text>(_k('settings-theme-import-status')).data,
          equals('Imported "My Custom".'),
        );

        // 3. Multi-theme JSON bundle import asserts plural status copy.
        final multiBundle = encodeThemeBundleJson(
          entries: <ThemeCatalogEntry>[
            ThemeCatalogEntry.fromTheme(
              theme: tui.TerminalColorTheme.termuiDark.copyWith(
                id: 'user:pack_one',
                name: 'Pack One',
              ),
              source: .user,
              canDelete: true,
            ),
            ThemeCatalogEntry.fromTheme(
              theme: tui.TerminalColorTheme.termuiLight.copyWith(
                id: 'user:pack_two',
                name: 'Pack Two',
              ),
              source: .user,
              canDelete: true,
            ),
          ],
        );
        await _pumpThemesSection(
          tester,
          ws,
          pickThemeImportFile: () async => (
            filename: 'bundle.json',
            bytes: Uint8List.fromList(utf8.encode(multiBundle)),
          ),
        );
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(_k('settings-theme-import-status')).data,
          equals('Imported 2 themes from "bundle.json".'),
        );

        // 4. Filter to User source and delete user:my_custom.
        await tester.ensureVisible(_k('settings-theme-source-user'));
        await tester.tap(_k('settings-theme-source-user'));
        await tester.pumpAndSettle();
        expect(_k('settings-theme-row-user:my_custom'), findsOneWidget);
        await tester.tap(_k('settings-theme-delete-user:my_custom'));
        await tester.pumpAndSettle();
        expect(ws.themeCatalog.byId('user:my_custom'), isNull);
        expect(_k('settings-theme-row-user:my_custom'), findsNothing);

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'isWeb: true hides Open Themes Folder button, bundle-folder row action, and dead spacer',
      (tester) async {
        final bundleEntry = ThemeCatalogEntry.fromTheme(
          theme: tui.TerminalColorTheme.termuiDark.copyWith(
            id: 'user:web_bundle_item',
            name: 'Web Bundle Item',
          ),
          source: .user,
          canDelete: false,
        );
        final ws = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            entries: <ThemeCatalogEntry>[bundleEntry],
          ),
        );
        await _pumpThemesSection(tester, ws, isWeb: true);

        expect(_k('settings-theme-open-folder-button'), findsNothing);
        await tester.tap(_k('settings-theme-source-user'));
        await tester.pumpAndSettle();
        expect(_k('settings-theme-row-user:web_bundle_item'), findsOneWidget);
        expect(
          _k('settings-theme-bundle-folder-user:web_bundle_item'),
          findsNothing,
        );
        expect(
          find.descendant(
            of: _k('settings-theme-row-user:web_bundle_item'),
            matching: find.byIcon(Icons.folder_open),
          ),
          findsNothing,
        );
        // Only the title-to-polarity 6px spacer should exist (no dead spacer
        // before a hidden user-row action).
        final sixPxSpacers = tester
            .widgetList<SizedBox>(
              find.descendant(
                of: _k('settings-theme-row-user:web_bundle_item'),
                matching: find.byType(SizedBox),
              ),
            )
            .where((box) => box.width == 6);
        expect(sixPxSpacers, hasLength(1));

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'swapping workspace during in-flight import or delete never corrupts the new workspace',
      (tester) async {
        // 1. In-flight import across workspace swap (wsA -> wsB).
        final pickCompleter =
            Completer<({String filename, Uint8List bytes})?>();
        final wsAImports = <String>[];
        final wsBImports = <String>[];
        final wsA = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            onImport: (filename, _) async {
              wsAImports.add(filename);
              return <ThemeCatalogEntry>[
                ThemeCatalogEntry.fromTheme(
                  theme: tui.TerminalColorTheme.termuiDark.copyWith(
                    id: 'user:only_in_a',
                    name: 'Only In A',
                  ),
                  source: .user,
                  canDelete: true,
                ),
              ];
            },
          ),
        );
        final wsB = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            onImport: (filename, _) async {
              wsBImports.add(filename);
              return const <ThemeCatalogEntry>[];
            },
          ),
        );

        await _pumpThemesSection(
          tester,
          wsA,
          pickThemeImportFile: () => pickCompleter.future,
        );
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pump();

        // Swap to wsB while wsA's file picker is pending.
        await _pumpThemesSection(
          tester,
          wsB,
          pickThemeImportFile: () async => null,
        );
        // wsB's import button must be immediately enabled, not locked by wsA.
        expect(
          tester
              .widget<BlenderButton>(
                find.ancestor(
                  of: _k('settings-theme-import-button'),
                  matching: find.byType(BlenderButton),
                ),
              )
              .onPressed,
          isNotNull,
        );

        // Complete wsA's picker; must not import into wsB or mutate wsB selection/status.
        pickCompleter.complete((
          filename: 'stale.ghostty',
          bytes: Uint8List.fromList(utf8.encode(_buildGhosttySample())),
        ));
        await tester.pumpAndSettle();
        expect(wsAImports, isEmpty);
        expect(wsBImports, isEmpty);
        expect(
          wsB.workspaceSettings.themeSettings.darkThemeId,
          equals('termui_dark'),
        );
        expect(_k('settings-theme-import-status'), findsNothing);

        // 2. In-flight delete of same ID across workspace swap (wsDelA -> wsDelB).
        final delACompleter = Completer<bool>();
        final delBCompleter = Completer<bool>();
        final sharedEntry = ThemeCatalogEntry.fromTheme(
          theme: tui.TerminalColorTheme.termuiDark.copyWith(
            id: 'user:shared_id',
            name: 'Shared Theme',
          ),
          source: .user,
          canDelete: true,
        );
        final wsDelA = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            entries: <ThemeCatalogEntry>[sharedEntry],
            onDelete: (_) => delACompleter.future,
          ),
        );
        final wsDelB = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            entries: <ThemeCatalogEntry>[sharedEntry],
            onDelete: (_) => delBCompleter.future,
          ),
        );

        await _pumpThemesSection(tester, wsDelA);
        await tester.tap(_k('settings-theme-source-user'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-theme-delete-user:shared_id'));
        await tester.pump();

        // Swap to wsDelB and start deleting user:shared_id on wsDelB.
        await _pumpThemesSection(tester, wsDelB);
        await tester.tap(_k('settings-theme-delete-user:shared_id'));
        await tester.pump();
        expect(
          tester
              .widget<InkWell>(_k('settings-theme-delete-user:shared_id'))
              .onTap,
          isNull,
        );

        // Completing wsDelA's stale delete must NOT re-enable wsDelB's delete button.
        delACompleter.complete(true);
        await tester.pump();
        expect(
          tester
              .widget<InkWell>(_k('settings-theme-delete-user:shared_id'))
              .onTap,
          isNull,
        );

        delBCompleter.complete(true);
        await tester.pumpAndSettle();

        await _disposeWs(tester, wsDelB);
        await tester.runAsync(wsDelA.dispose);
        await tester.runAsync(wsB.dispose);
        await tester.runAsync(wsA.dispose);
      },
    );

    testWidgets(
      'swapping workspace mid-importThemeBytes() never corrupts the new workspace',
      (tester) async {
        final importStarted = Completer<void>();
        final importCompleter = Completer<List<ThemeCatalogEntry>>();
        final wsAImports = <String>[];
        final wsBImports = <String>[];
        final wsA = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            onImport: (filename, _) {
              wsAImports.add(filename);
              if (!importStarted.isCompleted) {
                importStarted.complete();
              }
              return importCompleter.future;
            },
          ),
        );
        final wsB = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            onImport: (filename, _) async {
              wsBImports.add(filename);
              return const <ThemeCatalogEntry>[];
            },
          ),
        );

        await _pumpThemesSection(
          tester,
          wsA,
          pickThemeImportFile: () async => (
            filename: 'mid_flight.ghostty',
            bytes: Uint8List.fromList(utf8.encode(_buildGhosttySample())),
          ),
        );
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pump();
        await importStarted.future.timeout(const Duration(seconds: 2));
        expect(wsAImports, equals(<String>['mid_flight.ghostty']));

        // Swap to wsB while wsA's importThemeBytes() is still pending.
        await _pumpThemesSection(
          tester,
          wsB,
          pickThemeImportFile: () async => null,
        );
        expect(
          tester
              .widget<BlenderButton>(
                find.ancestor(
                  of: _k('settings-theme-import-button'),
                  matching: find.byType(BlenderButton),
                ),
              )
              .onPressed,
          isNotNull,
        );

        // Completing wsA's import must not select the imported theme on wsB or
        // overwrite wsB's status notice.
        importCompleter.complete(<ThemeCatalogEntry>[
          ThemeCatalogEntry.fromTheme(
            theme: tui.TerminalColorTheme.termuiDark.copyWith(
              id: 'user:mid_flight',
              name: 'Mid Flight',
            ),
            source: .user,
            canDelete: true,
          ),
        ]);
        await tester.pumpAndSettle();
        expect(wsBImports, isEmpty);
        expect(
          wsB.workspaceSettings.themeSettings.darkThemeId,
          equals('termui_dark'),
        );
        expect(_k('settings-theme-import-status'), findsNothing);

        await _disposeWs(tester, wsB);
        await tester.runAsync(wsA.dispose);
      },
    );

    testWidgets(
      'readBoundedThemeImportFile rejects oversized, lying-length, and dotfile .json XFiles',
      (tester) async {
        final oversizedLoose = _SpyImportXFile(
          fileName: 'huge.ghostty',
          byteLength: maxLooseThemeBytes + 1,
        );
        await expectLater(
          () => readBoundedThemeImportFile(oversizedLoose),
          throwsA(isA<ThemeStoreQuotaException>()),
        );
        expect(oversizedLoose.openReadCalls, equals(0));

        final lyingFifo = _SpyImportXFile(
          fileName: 'fifo.ghostty',
          byteLength: 0,
          bytes: Uint8List(maxLooseThemeBytes + 128),
        );
        await expectLater(
          () => readBoundedThemeImportFile(lyingFifo),
          throwsA(isA<ThemeStoreQuotaException>()),
        );

        final dotJson = _SpyImportXFile(
          fileName: '.json',
          byteLength: maxLooseThemeBytes + 10,
          bytes: Uint8List(maxLooseThemeBytes + 10),
        );
        await expectLater(
          () => readBoundedThemeImportFile(dotJson),
          throwsA(isA<ThemeStoreQuotaException>()),
        );

        final validJsonBytes = Uint8List.fromList(
          utf8.encode(_buildTestBundleJson()),
        );
        final allowedBundle = _SpyImportXFile(
          fileName: 'valid.json',
          byteLength: maxLooseThemeBytes + 64,
          bytes: validJsonBytes,
        );
        final readResult = await readBoundedThemeImportFile(allowedBundle);
        expect(allowedBundle.openReadCalls, equals(1));
        expect(readResult.bytes, equals(validJsonBytes));

        final ws = _buildWorkspace();
        await _pumpThemesSection(
          tester,
          ws,
          pickThemeImportFile: () => readBoundedThemeImportFile(oversizedLoose),
        );
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(_k('settings-theme-import-status')).data,
          contains('Import failed'),
        );

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'empty theme import, delete error, and concurrent delete taps surface inline errors',
      (tester) async {
        final noopWs = _buildWorkspace(
          themeUserStore: const NoopThemeUserStore(),
        );
        await _pumpThemesSection(
          tester,
          noopWs,
          pickThemeImportFile: () async => (
            filename: 'Valid.ghostty',
            bytes: Uint8List.fromList(utf8.encode(_buildGhosttySample())),
          ),
        );
        await tester.ensureVisible(_k('settings-theme-import-button'));
        await tester.tap(_k('settings-theme-import-button'));
        await tester.pumpAndSettle();
        final emptyStatus = tester.widget<Text>(
          _k('settings-theme-import-status'),
        );
        expect(
          emptyStatus.data,
          contains('Import failed: no themes were saved'),
        );

        final pendingDelete = Completer<bool>();
        var deleteCalls = 0;
        final delWs = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            entries: <ThemeCatalogEntry>[
              ThemeCatalogEntry.fromTheme(
                theme: tui.TerminalColorTheme.termuiDark.copyWith(
                  id: 'user:pending_theme',
                  name: 'Pending Theme',
                ),
                source: .user,
                canDelete: true,
              ),
            ],
            onDelete: (_) {
              deleteCalls++;
              return pendingDelete.future;
            },
          ),
        );
        await _pumpThemesSection(tester, delWs);
        await tester.tap(_k('settings-theme-source-user'));
        await tester.pumpAndSettle();

        final deleteFinder = _k('settings-theme-delete-user:pending_theme');
        await tester.tap(deleteFinder);
        await tester.pump();
        expect(tester.widget<InkWell>(deleteFinder).onTap, isNull);
        await tester.tap(deleteFinder, warnIfMissed: false);
        await tester.pump();
        expect(deleteCalls, equals(1));

        pendingDelete.complete(false);
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(_k('settings-theme-import-status')).data,
          contains('Could not delete "Pending Theme"'),
        );
        expect(tester.widget<InkWell>(deleteFinder).onTap, isNotNull);

        final errWs = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            entries: <ThemeCatalogEntry>[
              ThemeCatalogEntry.fromTheme(
                theme: tui.TerminalColorTheme.termuiDark.copyWith(
                  id: 'user:locked_theme',
                  name: 'Locked Theme',
                ),
                source: .user,
                canDelete: true,
              ),
            ],
            onDelete: (_) async => throw StateError('permission denied'),
          ),
        );
        await _pumpThemesSection(tester, errWs);
        await tester.tap(_k('settings-theme-source-user'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-theme-delete-user:locked_theme'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(_k('settings-theme-import-status')).data,
          contains('Delete failed'),
        );

        await _disposeWs(tester, errWs);
        await tester.runAsync(delWs.dispose);
        await tester.runAsync(noopWs.dispose);
      },
    );

    testWidgets(
      'shows missing-theme notice, polarity/search-clear/empty filters, and Open Themes Folder actions',
      (tester) async {
        final bundleEntry = ThemeCatalogEntry.fromTheme(
          theme: tui.TerminalColorTheme.termuiDark.copyWith(
            id: 'user:bundled_pack_item',
            name: 'Bundled Pack Item',
          ),
          source: .user,
          canDelete: false,
        );
        final openedDirs = <String>[];
        final ws = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            themesDirectoryPath: '/tmp/fterm/themes',
            entries: <ThemeCatalogEntry>[bundleEntry],
          ),
          openDirectoryHandler: (path) async => openedDirs.add(path),
        );
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: .dark,
            darkThemeId: 'user:deleted_custom',
          ),
        );

        await _pumpThemesSection(tester, ws);
        expect(_k('settings-theme-missing-notice'), findsOneWidget);

        await tester.tap(_k('settings-theme-polarity-light'));
        await tester.pump();
        expect(_k('settings-theme-row-iterm2:tokyonight_day'), findsOneWidget);
        expect(_k('settings-theme-row-iterm2:tokyonight_storm'), findsNothing);

        await tester.tap(_k('settings-theme-polarity-dark'));
        await tester.pump();
        expect(
          _k('settings-theme-row-iterm2:tokyonight_storm'),
          findsOneWidget,
        );
        expect(_k('settings-theme-row-iterm2:tokyonight_day'), findsNothing);

        await tester.tap(_k('settings-theme-polarity-all'));
        await tester.tap(_k('settings-theme-source-all'));
        await tester.pump();

        await tester.enterText(_k('settings-theme-search-field'), 'zzzz_none');
        await tester.pump();
        expect(_k('settings-theme-empty-state'), findsOneWidget);
        await tester.tap(_k('settings-theme-search-clear'));
        await tester.pump();
        expect(_k('settings-theme-empty-state'), findsNothing);

        // Open Themes Folder footer button and bundle-row action both open dir.
        await tester.ensureVisible(_k('settings-theme-open-folder-button'));
        await tester.tap(_k('settings-theme-open-folder-button'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(_k('settings-theme-source-user'));
        await tester.tap(_k('settings-theme-source-user'));
        await tester.pumpAndSettle();
        await tester.tap(
          _k('settings-theme-bundle-folder-user:bundled_pack_item'),
        );
        await tester.pumpAndSettle();
        expect(
          openedDirs,
          equals(<String>['/tmp/fterm/themes', '/tmp/fterm/themes']),
        );

        await _disposeWs(tester, ws);
      },
    );
  });

  group('Keyboard navigation & Similar-sort anchoring', () {
    List<ThemeCatalogEntry> buildScanEntries() => <ThemeCatalogEntry>[
      for (var i = 0; i < 18; i++)
        ThemeCatalogEntry.fromTheme(
          theme: tui.TerminalColorTheme.termuiDark.copyWith(
            id: 'user:scan_${i.toString().padLeft(2, '0')}',
            name: 'Scan ${i.toString().padLeft(2, '0')}',
            background: tui.Color(10 + i * 2, 16 + i, 24 + i * 2),
          ),
          source: .user,
          canDelete: true,
        ),
    ];

    testWidgets(
      'arrow keys, key repeat, page/home/end, and Visual Groups header skipping scan and auto-scroll',
      (tester) async {
        final ws = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            entries: buildScanEntries(),
          ),
        );
        await _pumpThemesSection(tester, ws);

        await tester.tap(_k('settings-theme-sort-alphabetical'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-theme-row-user:scan_00'));
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_01'),
        );
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_02'),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_01'),
        );

        final scrollCtrl = tester
            .widget<ListView>(_k('settings-theme-list'))
            .controller!;
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_09'),
        );
        expect(scrollCtrl.offset, greaterThan(0.0));

        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pump();
        final lastId = ws.workspaceSettings.themeSettings.darkThemeId;
        expect(scrollCtrl.offset, equals(scrollCtrl.position.maxScrollExtent));

        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          isNot(equals(lastId)),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.pump();
        final firstId = ws.workspaceSettings.themeSettings.darkThemeId;
        expect(scrollCtrl.offset, equals(0.0));

        // Modified arrow chord (Ctrl+Down) is ignored.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(ws.workspaceSettings.themeSettings.darkThemeId, equals(firstId));

        // Visual Groups End/Home scrolls cleanly across group headers.
        await tester.ensureVisible(_k('settings-theme-sort-visual_groups'));
        await tester.pump();
        await tester.tap(_k('settings-theme-sort-visual_groups'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(_k('settings-theme-row-termui_dark'));
        await tester.pump();
        await tester.tap(_k('settings-theme-row-termui_dark'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pumpAndSettle();
        expect(scrollCtrl.offset, equals(scrollCtrl.position.maxScrollExtent));
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.pumpAndSettle();
        expect(scrollCtrl.offset, equals(0.0));

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'search field arrows handle IME composition, filtered-out selection, and empty results',
      (tester) async {
        final ws = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            entries: buildScanEntries(),
          ),
        );
        await _pumpThemesSection(tester, ws);

        await tester.tap(_k('settings-theme-sort-alphabetical'));
        await tester.pumpAndSettle();
        await tester.tap(_k('settings-theme-row-user:scan_00'));
        await tester.pumpAndSettle();

        await tester.tap(_k('settings-theme-search-field'));
        await tester.pump();
        await tester.enterText(_k('settings-theme-search-field'), 'Scan 1');
        await tester.pump();

        // Home, End, and Shift+ArrowDown stay in the text field.
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_00'),
        );

        // Active IME composition ignores ArrowDown.
        final searchCtrl = tester
            .widget<TextField>(_k('settings-theme-search-field'))
            .controller!;
        searchCtrl.value = searchCtrl.value.copyWith(
          composing: const TextRange(start: 0, end: 4),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_00'),
        );
        searchCtrl.value = searchCtrl.value.copyWith(
          composing: TextRange.empty,
        );
        await tester.pump();

        // ArrowUp jumps to last visible match; ArrowDown jumps to first match.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_17'),
        );

        ws.selectThemeForSlot(slot: .dark, themeId: 'user:scan_00');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          ws.workspaceSettings.themeSettings.darkThemeId,
          equals('user:scan_10'),
        );

        // Empty filter result consumes ArrowDown safely.
        await tester.enterText(
          _k('settings-theme-search-field'),
          'no_such_theme_xyz',
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(tester.takeException(), isNull);

        await _disposeWs(tester, ws);
      },
    );

    testWidgets(
      'Similar sort pins keyboard anchor, re-ranks on re-tap/override/slot switch, and works standalone with required referenceTheme',
      (tester) async {
        final ws = _buildWorkspace(
          themeUserStore: _ConfigurableThemeUserStore(
            entries: buildScanEntries(),
          ),
        );
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            appearanceMode: .system,
            darkThemeId: 'termui_dark',
            lightThemeId: 'iterm2:tokyonight_day',
          ),
        );
        await _pumpThemesSection(tester, ws);

        await tester.tap(_k('settings-theme-sort-similar'));
        await tester.pumpAndSettle();

        // Keyboard stepping pins order without jumping selection back to row 0.
        await tester.ensureVisible(_k('settings-theme-row-termui_dark'));
        await tester.pump();
        await tester.tap(_k('settings-theme-row-termui_dark'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final secondSimilar = ws.workspaceSettings.themeSettings.darkThemeId;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final thirdSimilar = ws.workspaceSettings.themeSettings.darkThemeId;
        expect(thirdSimilar, isNot(equals('termui_dark')));
        expect(thirdSimilar, isNot(equals(secondSimilar)));

        // Re-clicking active Similar pill clears anchor and moves thirdSimilar to top.
        await tester.ensureVisible(_k('settings-theme-sort-similar'));
        await tester.pump();
        await tester.tap(_k('settings-theme-sort-similar'));
        await tester.pumpAndSettle();
        final listTopY = tester.getTopLeft(_k('settings-theme-list')).dy;
        expect(
          tester.getTopLeft(_k('settings-theme-row-$thirdSimilar')).dy,
          closeTo(listTopY, 2.0),
        );

        // Changing custom override resets referenceTheme anchor.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            customOverrides: const tui.CustomPaletteOverrides(
              background: tui.Color(0xF8, 0xF8, 0xF8),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(_k('settings-theme-row-termui_light')).dy,
          lessThan(listTopY + 90.0),
        );
        ws.setThemeSettings(
          ws.workspaceSettings.themeSettings.copyWith(
            customOverrides: tui.CustomPaletteOverrides.empty,
          ),
        );
        await tester.pumpAndSettle();

        // Switching to inactive Light slot re-ranks around TokyoNight Day at row 0.
        await tester.ensureVisible(_k('settings-theme-slot-light'));
        await tester.pump();
        await tester.tap(_k('settings-theme-slot-light'));
        await tester.pumpAndSettle();
        final lightSlotTopY = tester.getTopLeft(_k('settings-theme-list')).dy;
        expect(
          tester.getTopLeft(_k('settings-theme-row-iterm2:tokyonight_day')).dy,
          closeTo(lightSlotTopY, 2.0),
        );

        // Standalone SettingsThemePicker with explicit required referenceTheme.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SettingsThemePicker(
                  workspace: ws,
                  palette: FtermOverlayPalette.fromTerminalTheme(
                    ws.activeTerminalTheme,
                  ),
                  isWeb: false,
                  selectedThemeId: 'iterm2:tokyonight_day',
                  referenceTheme: ws.resolveThemeForSlot(.light),
                  onSelectEntry: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final standaloneTopY = tester.getTopLeft(_k('settings-theme-list')).dy;
        expect(
          tester.getTopLeft(_k('settings-theme-row-iterm2:tokyonight_day')).dy,
          closeTo(standaloneTopY, 2.0),
        );

        await _disposeWs(tester, ws);
      },
    );
  });
}
