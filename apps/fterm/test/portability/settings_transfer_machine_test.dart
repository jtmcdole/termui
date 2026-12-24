import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/portability/portability_models.dart';
import 'package:fterm/src/portability/settings_portability_service.dart';
import 'package:fterm/src/portability/tls_ca_store.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/ui/settings/bundle_file_adapter.dart';
import 'package:fterm/src/ui/settings/settings_transfer_machine.dart';
import 'package:fterm/src/ui/settings/settings_transfer_view_model.dart';
import 'package:fterm/src/workspace/workspace_overlay_types.dart';

import '../support/memory_settings_storage.dart';

final class _GatedShaderStore implements ShaderProfileStore {
  Completer<List<String>>? listGate;

  @override
  String? get shadersDirectoryPath => '/host/shaders';

  @override
  Future<void> ensureDirectory() async {}

  @override
  Future<List<String>> listShaderFiles() async {
    if (listGate case final gate?) {
      return gate.future;
    }
    return const <String>[];
  }

  @override
  Future<String> loadShaderSource(String pathOrKey) =>
      Future.error(ShaderAssetException('Missing', pathOrKey: pathOrKey));

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) =>
      Future.error(const ShaderAssetException('Missing wallpaper'));

  @override
  Future<void> saveShaderSource(String name, String glslSource) async {}

  @override
  Future<void> saveWallpaperBytes(String key, Uint8List bytes) async {}

  @override
  Stream<ShaderDirectoryChange> watchShaderDirectory() =>
      const Stream<ShaderDirectoryChange>.empty();

  @override
  void dispose() {}
}

final class _NoopAdapter implements BundleFileAdapter {
  @override
  Future<PickedBundleFile?> pickBundleBytes({
    int maxBytes = kMaxPickedBundleBytes,
  }) async => null;

  @override
  Future<String?> saveBundleBytes({
    required String suggestedFilename,
    required Uint8List bytes,
    required bool restrictPermissions,
  }) async => null;
}

void main() {
  test('M6 + M9: SettingsTransferMachine blocks dialog stacking and ViewModel guards concurrent refreshExportPlan', () async {
    final machine = SettingsTransferMachine();
    addTearDown(machine.forceCloseOnDispose);

    expect(machine.state, equals(SettingsTransferState.closed));
    expect(machine.tryOpen(SettingsTransferMode.exportBundle), isTrue);
    expect(machine.state, equals(SettingsTransferState.exporting));
    // Cannot stack a second dialog while active.
    expect(machine.tryOpen(SettingsTransferMode.importBundle), isFalse);
    expect(machine.tryAbort(), isTrue);
    expect(machine.state, equals(SettingsTransferState.closed));

    // Import lifecycle blocks abort while applying.
    expect(machine.tryOpen(SettingsTransferMode.importBundle), isTrue);
    expect(machine.state, equals(SettingsTransferState.pickingImport));
    machine.markBundleStaged();
    expect(machine.state, equals(SettingsTransferState.reviewingDiff));
    expect(machine.tryBeginApply(), isTrue);
    expect(machine.isApplying, isTrue);
    expect(machine.tryAbort(), isFalse);
    machine.markApplyFailed();
    expect(machine.state, equals(SettingsTransferState.reviewingDiff));
    expect(machine.tryAbort(), isTrue);

    // ViewModel generation guard prevents stale plan from overwriting newer one.
    final c1 = Completer<List<String>>();
    final c2 = Completer<List<String>>();
    final shaders = _GatedShaderStore()..listGate = c1;
    final svc = SettingsPortabilityService(
      storage: MemorySettingsStorage(),
      shaderStore: shaders,
      themeStore: const NoopThemeUserStore(),
      tlsCaStore: const NoopTlsCaStore(),
      appVersion: '0.13.0',
    );
    final vm = SettingsTransferViewModel(
      service: svc,
      fileAdapter: _NoopAdapter(),
      onImportApplied: (_) async {},
    );
    addTearDown(vm.dispose);

    final f1 = vm.updateExportOptions(ExportOptions(includeUserThemes: false));
    shaders.listGate = c2;
    final f2 = vm.updateExportOptions(ExportOptions(includeUserThemes: true));
    c2.complete(const <String>[]);
    await f2;
    expect(vm.exportOptions.includeUserThemes, isTrue);
    expect(vm.busy, isFalse);

    // Late completion of f1 must NOT overwrite exportPlan or flip busy.
    c1.complete(const <String>[]);
    await f1;
    expect(vm.exportOptions.includeUserThemes, isTrue);
    expect(vm.exportPlan, isNotNull);
  });

  test('M2 + M3: restartRequired keeps HSM open in completed state with canApplyImport=false and option toggles cannot clobber busy mid-export', () async {
    final machine = SettingsTransferMachine();
    addTearDown(machine.forceCloseOnDispose);
    final storageA = MemorySettingsStorage();
    saveStoredPreferences(
      storageA,
      const FtermPreferences(gpuDriverPreference: .highPerformance),
    );
    final svcA = SettingsPortabilityService(
      storage: storageA,
      shaderStore: _GatedShaderStore(),
      themeStore: const NoopThemeUserStore(),
      tlsCaStore: const NoopTlsCaStore(),
      appVersion: '0.13.0',
    );
    final bundle = await svcA.buildBundle(
      ExportOptions(includeMachineLocal: true),
    );

    final adapter = _GatedAdapter()
      ..nextPicked = PickedBundleFile(
        filename: 'gpu.fterm.zip',
        bytes: bundle.zipBytes,
      );
    final svcB = SettingsPortabilityService(
      storage: MemorySettingsStorage(),
      shaderStore: _GatedShaderStore(),
      themeStore: const NoopThemeUserStore(),
      tlsCaStore: const NoopTlsCaStore(),
      appVersion: '0.13.0',
    );
    final vm = SettingsTransferViewModel(
      service: svcB,
      fileAdapter: adapter,
      onImportApplied: (_) async {},
      machine: machine,
    );
    addTearDown(vm.dispose);

    expect(await vm.pickAndInspectBundle(), isTrue);
    await vm.updateImportOptions(const ImportOptions(applyMachineLocal: true));
    final result = await vm.acceptAllImport();
    expect(result?.restartRequired, isTrue);
    expect(machine.state, equals(SettingsTransferState.completed));
    expect(machine.isOpen, isTrue);
    expect(machine.tryOpen(SettingsTransferMode.exportBundle), isFalse);
    expect(vm.canApplyImport, isFalse);
    vm.abortImport();
    expect(machine.state, equals(SettingsTransferState.closed));

    // M3: toggling export options while saveBundleBytes is pending cannot
    // clear busy or mutate exportOptions mid-export.
    final saveGate = Completer<String?>();
    final exportAdapter = _GatedAdapter()..saveGate = saveGate;
    final exportVm = SettingsTransferViewModel(
      service: svcB,
      fileAdapter: exportAdapter,
      onImportApplied: (_) async {},
    );
    addTearDown(exportVm.dispose);
    await exportVm.refreshExportPlan();
    final exportFuture = exportVm.runExport();
    await Future<void>.delayed(Duration.zero);
    expect(exportVm.busy, isTrue);
    await exportVm.updateExportOptions(ExportOptions(includeUserThemes: false));
    expect(exportVm.busy, isTrue);
    expect(exportVm.exportOptions.includeUserThemes, isTrue);
    saveGate.complete('/tmp/out.fterm.zip');
    expect(await exportFuture, equals('/tmp/out.fterm.zip'));
    expect(exportVm.busy, isFalse);
  });
}

final class _GatedAdapter implements BundleFileAdapter {
  PickedBundleFile? nextPicked;
  Completer<String?>? saveGate;

  @override
  Future<PickedBundleFile?> pickBundleBytes({
    int maxBytes = kMaxPickedBundleBytes,
  }) async => nextPicked;

  @override
  Future<String?> saveBundleBytes({
    required String suggestedFilename,
    required Uint8List bytes,
    required bool restrictPermissions,
  }) async {
    if (saveGate case final gate?) return gate.future;
    return '/tmp/$suggestedFilename';
  }
}
