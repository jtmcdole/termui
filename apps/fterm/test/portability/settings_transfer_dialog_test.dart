import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/portability/portability_models.dart';
import 'package:fterm/src/portability/settings_portability_service.dart';
import 'package:fterm/src/portability/tls_ca_store.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/settings/bundle_file_adapter.dart';
import 'package:fterm/src/ui/settings/settings_transfer_dialog.dart';
import 'package:fterm/src/ui/settings/settings_transfer_view_model.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui_flutter/termui_flutter.dart' show ShaderFrameBudget;

import '../support/memory_settings_storage.dart';

final class _FakeAdapter implements BundleFileAdapter {
  PickedBundleFile? nextPicked;

  @override
  Future<String?> saveBundleBytes({
    required String suggestedFilename,
    required Uint8List bytes,
    required bool restrictPermissions,
  }) async => '/tmp/$suggestedFilename';

  @override
  Future<PickedBundleFile?> pickBundleBytes({
    int maxBytes = kMaxPickedBundleBytes,
  }) async => nextPicked;
}

final class _FakeShaders implements ShaderProfileStore {
  final Map<String, String> shaders = <String, String>{};

  @override
  String? get shadersDirectoryPath => '/shaders';

  @override
  Future<void> ensureDirectory() async {}

  @override
  Future<List<String>> listShaderFiles() async => [...shaders.keys]..sort();

  @override
  Future<String> loadShaderSource(String pathOrKey) async =>
      shaders[pathOrKey]!;

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) =>
      Future.error(const ShaderAssetException('none'));

  @override
  Future<void> saveShaderSource(String name, String glslSource) async {
    shaders['/shaders/$name'] = glslSource;
  }

  @override
  Future<void> saveWallpaperBytes(String key, Uint8List bytes) async {}

  @override
  Stream<ShaderDirectoryChange> watchShaderDirectory() =>
      const Stream<ShaderDirectoryChange>.empty();

  @override
  void dispose() {}
}

void main() {
  final palette = FtermOverlayPalette.fromTerminalTheme(
    coreFtermBuiltInThemes.first,
  );

  testWidgets(
    'Export dialog shows dirty editor + unsaved connections warnings and sensitive token confirmation banner',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final storage = MemorySettingsStorage();
      final service = SettingsPortabilityService(
        storage: storage,
        shaderStore: _FakeShaders(),
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
        clock: Clock.fixed(DateTime.utc(2026, 12, 23)),
      );
      final vm = SettingsTransferViewModel(
        service: service,
        fileAdapter: _FakeAdapter(),
        onImportApplied: (_) async {},
        hasDirtyShaderEditor: true,
        hasUnsavedConnectionsDraft: true,
      );
      addTearDown(vm.dispose);

      await tester.runAsync(vm.refreshExportPlan);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsTransferDialog(
              mode: .exportBundle,
              viewModel: vm,
              palette: palette,
              onClose: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('export-plan-summary')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('export-warning-dirty_shader_editor')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('export-warning-unsaved_connections_draft')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('export-sensitive-warning')),
        findsNothing,
      );

      // Opt into relay endpoints and bearer tokens -> warning + confirm gate appear.
      await tester.tap(
        find.byKey(const ValueKey('export-toggle-relay-endpoints')),
      );
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('export-toggle-auth-tokens')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      expect(
        find.byKey(const ValueKey('export-sensitive-warning')),
        findsOneWidget,
      );
      expect(vm.canExport, isFalse);

      await tester.ensureVisible(
        find.byKey(const ValueKey('export-confirm-sensitive')),
      );
      await tester.tap(find.byKey(const ValueKey('export-confirm-sensitive')));
      await tester.pump();
      expect(vm.canExport, isTrue);

      // Exercise remaining export toggles and submit button.
      for (final toggleKey in const <String>[
        'export-toggle-themes',
        'export-toggle-wallpaper',
        'export-toggle-machine-local',
        'export-toggle-security-posture',
        'export-toggle-ca-certs',
      ]) {
        final finder = find.byKey(ValueKey(toggleKey));
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      await tester.tap(
        find.byKey(const ValueKey('settings-transfer-export-submit')),
      );
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(vm.lastExportedLocation, isNotNull);
    },
  );

  testWidgets(
    'Import dialog flags // @fterm-frame-budget: off and shows restart-required banner when native keys change',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Build a bundle with a frame-budget-off shader and gpuDriverPreference.
      final srcStorage = MemorySettingsStorage();
      saveStoredPreferences(
        srcStorage,
        const FtermPreferences(gpuDriverPreference: .highPerformance),
      );
      final srcShaders = _FakeShaders();
      srcShaders.shaders['/shaders/slow.glsl'] = '// @fterm-frame-budget: off\nvoid mainImage(out vec4 c, in vec2 u) { c = vec4(1.0); }';
      final srcService = SettingsPortabilityService(
        storage: srcStorage,
        shaderStore: srcShaders,
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      );
      final exported = await srcService.buildBundle(
        ExportOptions(includeMachineLocal: true),
      );

      final dstStorage = MemorySettingsStorage();
      final dstService = SettingsPortabilityService(
        storage: dstStorage,
        shaderStore: _FakeShaders(),
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      );
      final adapter = _FakeAdapter()
        ..nextPicked = PickedBundleFile(
          filename: 'incoming.fterm.zip',
          bytes: exported.zipBytes,
        );
      final vm = SettingsTransferViewModel(
        service: dstService,
        fileAdapter: adapter,
        onImportApplied: (_) async {},
      );
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsTransferDialog(
              mode: .importBundle,
              viewModel: vm,
              palette: palette,
              onClose: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('import-pick-bundle')));
      await _waitUntilIdle(tester, vm);

      expect(
        find.byKey(
          const ValueKey('import-warning-unlimited_frame_budget_shader'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('import-staged-diff-panel')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('import-unlimited-budgets')),
        findsOneWidget,
      );

      // Opt into machineLocal so gpuDriverPreference triggers restart banner.
      final machineLocalToggle = find.byKey(
        const ValueKey('import-toggle-machine-local'),
      );
      await tester.ensureVisible(machineLocalToggle);
      await tester.tap(machineLocalToggle);
      await _waitUntilIdle(tester, vm);

      await tester.tap(
        find.byKey(const ValueKey('settings-transfer-import-submit')),
      );
      await _waitUntilIdle(tester, vm);

      expect(
        find.byKey(const ValueKey('import-restart-required')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Import dialog renders relay, token, CA, wallpaper, and posture toggles plus error banner on corrupt bundle',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final png = Uint8List(32)
        ..setRange(0, 8, const <int>[
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
          0x1A,
          0x0A,
        ]);
      final pem = Uint8List.fromList(
        utf8.encode(
          '-----BEGIN CERTIFICATE-----\n'
          '${base64Encode(utf8.encode('dialog-ca'))}\n'
          '-----END CERTIFICATE-----\n',
        ),
      );
      final srcStorage = MemorySettingsStorage();
      saveStoredPreferences(
        srcStorage,
        const FtermPreferences(
          backgroundImagePath: '/bg.png',
          localCliShaderPolicy: .allowLocalCustomGlsl,
        ),
      );
      saveStoredRelayConnections(
        srcStorage,
        RelayConnectionsStore(
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('corp'),
              name: 'Corp',
              serverUrl: 'wss://corp.example.com/ws',
              clientToken: 'corp-tok',
              tlsCaPath: '/ca/corp.pem',
            ),
          ],
        ),
      );
      final srcShaders = _FakeShaders();
      srcShaders.shaders['/shaders/a.glsl'] =
          'void mainImage(out vec4 c, in vec2 u) { c = vec4(1.0); }';
      final srcService = SettingsPortabilityService(
        storage: srcStorage,
        shaderStore: _FakeWallpaperShaders(srcShaders.shaders, png),
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: _FakeMemoryCaStore(pem),
        appVersion: '0.13.0',
      );
      final exported = await srcService.buildBundle(
        ExportOptions(
          includeWallpaper: true,
          includeSecurityPosture: true,
          includeRelayEndpoints: true,
          includeAuthTokens: true,
          includePrivateCaCerts: true,
        ),
      );

      final dstService = SettingsPortabilityService(
        storage: MemorySettingsStorage(),
        shaderStore: _FakeShaders(),
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: _FakeMemoryCaStore(pem),
        appVersion: '0.13.0',
      );
      final adapter = _FakeAdapter()
        ..nextPicked = PickedBundleFile(
          filename: 'full.fterm.zip',
          bytes: exported.zipBytes,
        );
      final vm = SettingsTransferViewModel(
        service: dstService,
        fileAdapter: adapter,
        onImportApplied: (_) async {},
      );
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsTransferDialog(
              mode: .importBundle,
              viewModel: vm,
              palette: palette,
              onClose: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('import-pick-bundle')));
      await _waitUntilIdle(tester, vm);

      for (final key in const <String>[
        'import-toggle-shaders',
        'import-toggle-themes',
        'import-toggle-wallpaper',
        'import-toggle-security-posture',
        'import-toggle-auth-tokens',
        'import-toggle-ca-certs',
        'import-toggle-relay-connections',
      ]) {
        final finder = find.byKey(ValueKey(key));
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await _waitUntilIdle(tester, vm);
      }

      // Picking a corrupt bundle surfaces the error banner.
      adapter.nextPicked = PickedBundleFile(
        filename: 'corrupt.fterm.zip',
        bytes: Uint8List.fromList(utf8.encode('not-a-zip')),
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('import-pick-bundle')),
      );
      await tester.tap(find.byKey(const ValueKey('import-pick-bundle')));
      await _waitUntilIdle(tester, vm);
      expect(
        find.byKey(const ValueKey('settings-transfer-error')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Import dialog renders relay conflict Option C chips, staged diff chunk toggles, Accept All, and Abort',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final srcStorage = MemorySettingsStorage();
      saveStoredPreferences(
        srcStorage,
        const FtermPreferences(
          audioMuted: true,
          backgroundShaderPaths: <String>['/src/shaders/fx.glsl'],
          shaderFrameBudgets: <String, ShaderFrameBudget>{
            '/src/shaders/fx.glsl': ShaderFrameBudget.unlimited(),
          },
        ),
      );
      saveStoredRelayConnections(
        srcStorage,
        RelayConnectionsStore(
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('work'),
              name: 'Other Work',
              serverUrl: 'wss://other.example.com/v1/client',
              autoConnect: true,
            ),
          ],
        ),
      );
      final srcShaders = _FakeShaders()
        ..shaders['/src/shaders/fx.glsl'] =
            'void mainImage(out vec4 c, in vec2 u) { c = vec4(1.0); }';
      final exported = await SettingsPortabilityService(
        storage: srcStorage,
        shaderStore: srcShaders,
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      ).buildBundle(ExportOptions(includeRelayEndpoints: true));

      final dstStorage = MemorySettingsStorage();
      saveStoredRelayConnections(
        dstStorage,
        RelayConnectionsStore(
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('work'),
              name: 'Corp Work',
              serverUrl: 'wss://corp.example.com/v1/client',
              clientToken: 'host-secret',
            ),
          ],
        ),
      );
      final dstShaders = _FakeShaders()
        ..shaders['/shaders/fx.glsl'] =
            'void mainImage(out vec4 c, in vec2 u) { c = vec4(0.0); }';
      final dstService = SettingsPortabilityService(
        storage: dstStorage,
        shaderStore: dstShaders,
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      );
      final adapter = _FakeAdapter()
        ..nextPicked = PickedBundleFile(
          filename: 'conflict.fterm.zip',
          bytes: exported.zipBytes,
        );
      final vm = SettingsTransferViewModel(
        service: dstService,
        fileAdapter: adapter,
        onImportApplied: (_) async {},
      );
      addTearDown(vm.dispose);

      String? closedFeedback;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsTransferDialog(
              mode: .importBundle,
              viewModel: vm,
              palette: palette,
              onClose: (feedback) => closedFeedback = feedback,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('import-pick-bundle')));
      await _waitUntilIdle(tester, vm);

      expect(
        find.byKey(const ValueKey('import-relay-conflicts')),
        findsOneWidget,
      );
      // Exercise Keep Local, Replace, and Keep Both (Option C) chips.
      for (final suffix in const <String>['keep', 'replace', 'copy']) {
        final chip = find.byKey(ValueKey('relay-conflict-work-$suffix'));
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pump();
      }

      // Exercise file selection, conflict resolution chips, chunk toggle, and budget approval.
      final shaderChip = find.byKey(
        const ValueKey('diff-file-shaders/fx.glsl'),
      );
      await tester.ensureVisible(shaderChip);
      await tester.tap(shaderChip);
      await tester.pump();
      for (final suffix in const <String>['overwrite', 'skip', 'keepBoth']) {
        final res = find.byKey(ValueKey('file-res-shaders/fx.glsl-$suffix'));
        await tester.ensureVisible(res);
        await tester.tap(res);
        await tester.pump();
      }
      final chunkBox = find.byKey(
        const ValueKey('diff-chunk-shaders/fx.glsl-0'),
      );
      await tester.ensureVisible(chunkBox);
      await tester.tap(chunkBox);
      await tester.pump();

      final approveBudget = find.byKey(
        const ValueKey('approve-unlimited-fx.glsl'),
      );
      await tester.ensureVisible(approveBudget);
      await tester.tap(approveBudget);
      await tester.pump();

      // Test Abort clears staged state and leaves host storage untouched.
      await tester.tap(find.byKey(const ValueKey('settings-transfer-cancel')));
      await tester.pump();
      expect(vm.stagedPlan, isNull);
      expect(loadStoredPreferences(dstStorage).audioMuted, isFalse);

      // Re-pick and click Accept All -> commits cleanly with Option C copy preserved!
      await tester.tap(find.byKey(const ValueKey('import-pick-bundle')));
      await _waitUntilIdle(tester, vm);
      await tester.tap(
        find.byKey(const ValueKey('settings-transfer-import-accept-all')),
      );
      await _waitUntilIdle(tester, vm);
      expect(closedFeedback, equals('Imported settings bundle'));
      final relays = loadStoredRelayConnections(dstStorage);
      expect(relays.connections, hasLength(2));
      expect(
        relays.byId(const RelayConnectionId('work'))!.clientToken,
        equals('host-secret'),
      );
      expect(
        relays.byId(const RelayConnectionId('work-imported'))!.clientToken,
        isEmpty,
      );
    },
  );
}

Future<void> _waitUntilIdle(
  WidgetTester tester,
  SettingsTransferViewModel vm,
) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
    if (!vm.busy) return;
  }
}

final class _FakeWallpaperShaders extends _FakeShaders {
  final Uint8List wallpaper;

  _FakeWallpaperShaders(Map<String, String> initial, this.wallpaper) {
    shaders.addAll(initial);
  }

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) async => wallpaper;
}

final class _FakeMemoryCaStore implements TlsCaStore {
  final Uint8List pem;

  _FakeMemoryCaStore(this.pem);

  @override
  bool get supportsCertInstall => true;

  @override
  String? get certsDirectoryPath => '/certs';

  @override
  Future<Uint8List> readCaFileBytes(String path) async => pem;

  @override
  Future<Map<String, Uint8List>> listInstalledCaCerts() async =>
      const <String, Uint8List>{};

  @override
  Future<String> installRelayCaPem(
    String filename,
    Uint8List validatedPemBytes, {
    bool overwriteExisting = false,
  }) async => '/certs/$filename';
}
