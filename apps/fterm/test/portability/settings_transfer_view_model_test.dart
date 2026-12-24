import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/portability/portability_models.dart';
import 'package:fterm/src/portability/settings_portability_service.dart';
import 'package:fterm/src/portability/tls_ca_store.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/ui/settings/bundle_file_adapter.dart';
import 'package:fterm/src/ui/settings/settings_transfer_view_model.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';

import '../support/memory_settings_storage.dart';

final class _FakeBundleFileAdapter implements BundleFileAdapter {
  Uint8List? savedBytes;
  bool? lastRestrictPermissions;
  String? nextSaveResult = '/tmp/out.fterm.zip';
  PickedBundleFile? nextPicked;

  @override
  Future<String?> saveBundleBytes({
    required String suggestedFilename,
    required Uint8List bytes,
    required bool restrictPermissions,
  }) async {
    savedBytes = bytes;
    lastRestrictPermissions = restrictPermissions;
    return nextSaveResult;
  }

  @override
  Future<PickedBundleFile?> pickBundleBytes({
    int maxBytes = kMaxPickedBundleBytes,
  }) async => nextPicked;
}

final class _MemoryShaderStore implements ShaderProfileStore {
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

final class _MemoryTlsCaStore implements TlsCaStore {
  final Map<String, Uint8List> installed = <String, Uint8List>{};
  final Map<String, Uint8List> readableByPath = <String, Uint8List>{};

  @override
  bool get supportsCertInstall => true;

  @override
  String? get certsDirectoryPath => '/certs';

  @override
  Future<Uint8List> readCaFileBytes(String localPath) async =>
      readableByPath[localPath]!;

  @override
  Future<Map<String, Uint8List>> listInstalledCaCerts() async =>
      Map<String, Uint8List>.of(installed);

  @override
  Future<String> installRelayCaPem(
    String preferredFilename,
    Uint8List pemBytes, {
    bool overwriteExisting = false,
  }) async {
    installed[preferredFilename] = pemBytes;
    return '/certs/$preferredFilename';
  }
}

void main() {
  group('SettingsTransferViewModel', () {
    test('enforces sensitive export confirmation gate and executes export/import round-trip', () async {
      final storage = MemorySettingsStorage();
      saveStoredPreferences(storage, const FtermPreferences(audioMuted: true));
      final adapter = _FakeBundleFileAdapter();
      ImportResult? appliedResult;

      final service = SettingsPortabilityService(
        storage: storage,
        shaderStore: _MemoryShaderStore(),
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
        clock: Clock.fixed(DateTime.utc(2026, 12, 23)),
      );

      final vm = SettingsTransferViewModel(
        service: service,
        fileAdapter: adapter,
        onImportApplied: (result) async {
          appliedResult = result;
        },
        hasDirtyShaderEditor: true,
        hasUnsavedConnectionsDraft: true,
      );
      addTearDown(vm.dispose);

      await vm.refreshExportPlan();
      expect(vm.canExport, isTrue);
      expect(vm.exportPlan, isNotNull);

      // Enabling auth tokens requires explicit confirmation.
      await vm.updateExportOptions(
        vm.exportOptions.copyWith(
          includeRelayEndpoints: true,
          includeAuthTokens: true,
        ),
      );
      expect(vm.canExport, isFalse);

      vm.setSensitiveExportConfirmed(true);
      expect(vm.canExport, isTrue);

      final savedPath = await vm.runExport();
      expect(savedPath, equals('/tmp/out.fterm.zip'));
      expect(adapter.lastRestrictPermissions, isTrue);
      expect(adapter.savedBytes, isNotNull);

      // Disabling relay endpoints clears auth tokens and confirmation.
      await vm.updateExportOptions(
        vm.exportOptions.copyWith(includeRelayEndpoints: false),
      );
      expect(vm.exportOptions.includeAuthTokens, isFalse);
      expect(vm.sensitiveExportConfirmed, isFalse);

      // Pick and apply the exported archive.
      adapter.nextPicked = PickedBundleFile(
        filename: 'bundle.fterm.zip',
        bytes: adapter.savedBytes!,
      );
      final ok = await vm.pickAndInspectBundle();
      expect(ok, isTrue);
      expect(vm.canApplyImport, isTrue);

      final result = await vm.applyPickedBundle();
      expect(result, isNotNull);
      expect(appliedResult, same(result));
    });

    test('pickAndInspectBundle auto-enables bundled CA certs and auth tokens and binds tlsCaPath on Accept All', () async {
      final pemBytes = Uint8List.fromList(
        utf8.encode(
          '-----BEGIN CERTIFICATE-----\n'
          '${base64Encode(utf8.encode('test-relay-ca'))}\n'
          '-----END CERTIFICATE-----\n',
        ),
      );
      final srcStorage = MemorySettingsStorage();
      saveStoredRelayConnections(
        srcStorage,
        RelayConnectionsStore(
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('prod'),
              name: 'Prod Relay',
              serverUrl: 'wss://relay.example.com:8420/v1/client',
              clientToken: 'secret-token-123',
              tlsCaPath: '/src/certs/ca.pem',
              autoConnect: true,
            ),
          ],
        ),
      );
      final srcCaStore = _MemoryTlsCaStore()
        ..readableByPath['/src/certs/ca.pem'] = pemBytes;
      final srcService = SettingsPortabilityService(
        storage: srcStorage,
        shaderStore: _MemoryShaderStore(),
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: srcCaStore,
        appVersion: '0.13.0',
        clock: Clock.fixed(DateTime.utc(2026, 12, 23)),
      );
      final bundleWithCert = await srcService.buildBundle(
        ExportOptions(
          includeRelayEndpoints: true,
          includeAuthTokens: true,
          includePrivateCaCerts: true,
        ),
      );
      final bundlePlain = await srcService.buildBundle(ExportOptions());

      final dstStorage = MemorySettingsStorage();
      final dstCaStore = _MemoryTlsCaStore();
      final dstService = SettingsPortabilityService(
        storage: dstStorage,
        shaderStore: _MemoryShaderStore(),
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: dstCaStore,
        appVersion: '0.13.0',
        clock: Clock.fixed(DateTime.utc(2026, 12, 23)),
      );
      final adapter = _FakeBundleFileAdapter()
        ..nextPicked = PickedBundleFile(
          filename: 'with-cert.fterm.zip',
          bytes: bundleWithCert.zipBytes,
        );
      final vm = SettingsTransferViewModel(
        service: dstService,
        fileAdapter: adapter,
        onImportApplied: (_) async {},
      );
      addTearDown(vm.dispose);

      expect(await vm.pickAndInspectBundle(), isTrue);
      expect(vm.importOptions.applyPrivateCaCerts, isTrue);
      expect(vm.importOptions.applyAuthTokens, isTrue);
      expect(
        vm.stagedPlan!.fileDiffs.any((f) => f.path == 'certs/ca.pem'),
        isTrue,
      );

      final result = await vm.acceptAllImport();
      expect(result, isNotNull);
      expect(result!.caCertsInstalled, equals(1));
      expect(dstCaStore.installed.containsKey('ca.pem'), isTrue);

      final importedRelays = loadStoredRelayConnections(dstStorage);
      expect(importedRelays.connections, hasLength(1));
      expect(
        importedRelays.connections.single.tlsCaPath,
        equals('/certs/ca.pem'),
      );
      expect(
        importedRelays.connections.single.clientToken,
        equals('secret-token-123'),
      );

      // Picking a subsequent plain bundle resets sensitive import toggles.
      adapter.nextPicked = PickedBundleFile(
        filename: 'plain.fterm.zip',
        bytes: bundlePlain.zipBytes,
      );
      expect(await vm.pickAndInspectBundle(), isTrue);
      expect(vm.importOptions.applyPrivateCaCerts, isFalse);
      expect(vm.importOptions.applyAuthTokens, isFalse);
    });

    test('readBoundedBundleStream rejects oversized stream chunks', () async {
      await expectLater(
        readBoundedBundleStream(
          filename: 'huge.fterm.zip',
          reportedLength: 2048,
          openRead: () => Stream<Uint8List>.value(Uint8List(2048)),
          maxBytes: 1024,
        ),
        throwsFormatException,
      );

      await expectLater(
        readBoundedBundleStream(
          filename: 'streamed.fterm.zip',
          reportedLength: null,
          openRead: () => Stream<Uint8List>.fromIterable(<Uint8List>[
            Uint8List(600),
            Uint8List(600),
          ]),
          maxBytes: 1024,
        ),
        throwsFormatException,
      );
    });
  });
}
