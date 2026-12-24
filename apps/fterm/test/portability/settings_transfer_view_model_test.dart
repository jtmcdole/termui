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
