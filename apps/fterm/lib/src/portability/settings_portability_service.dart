import 'dart:typed_data';

import 'package:clock/clock.dart';

import '../settings_storage.dart';
import '../shader_profile_store.dart';
import '../themes/theme_user_store.dart';
import 'portability_models.dart';
import 'settings_bundle_exporter.dart';
import 'settings_bundle_importer.dart';
import 'settings_bundle_stager.dart';
import 'tls_ca_store.dart';

/// Pure-Dart facade orchestrating dry-run inspection, `.fterm.zip` export,
/// `fs_shim` + `diff_match_patch` staged diffing, and selective import of
/// `fterm` settings, shaders, user themes, wallpapers, and `v2` multi-relay
/// profiles.
final class SettingsPortabilityService {
  final SettingsBundleExporter _exporter;
  final SettingsBundleStager _stager;
  final SettingsBundleImporter _importer;

  /// Creates a [SettingsPortabilityService].
  SettingsPortabilityService({
    required SettingsStorage storage,
    required ShaderProfileStore shaderStore,
    required ThemeUserStore themeStore,
    required TlsCaStore tlsCaStore,
    required String appVersion,
    String sourcePlatform = 'desktop',
    Uri? webOrigin,
    Clock? clock,
  }) : _exporter = SettingsBundleExporter(
         storage: storage,
         shaderStore: shaderStore,
         themeStore: themeStore,
         tlsCaStore: tlsCaStore,
         appVersion: appVersion,
         sourcePlatform: sourcePlatform,
         clock: clock ?? const Clock(),
       ),
       _stager = SettingsBundleStager(
         storage: storage,
         shaderStore: shaderStore,
         themeStore: themeStore,
         tlsCaStore: tlsCaStore,
         webOriginFilter: sourcePlatform == 'web' ? webOrigin : null,
       ),
       _importer = SettingsBundleImporter(
         storage: storage,
         shaderStore: shaderStore,
         themeStore: themeStore,
         tlsCaStore: tlsCaStore,
         webOriginFilter: sourcePlatform == 'web' ? webOrigin : null,
       );

  /// Computes a dry-run [ExportPlan] without encoding a ZIP archive.
  Future<ExportPlan> planExport(
    ExportOptions options, {
    bool hasDirtyShaderEditor = false,
    bool hasUnsavedConnectionsDraft = false,
  }) => _exporter.planExport(
    options,
    hasDirtyShaderEditor: hasDirtyShaderEditor,
    hasUnsavedConnectionsDraft: hasUnsavedConnectionsDraft,
  );

  /// Builds, canary-checks (including `manifest.json` and `certs/*.pem`), and
  /// encodes a `.fterm.zip` archive.
  Future<ExportBundleOutput> buildBundle(
    ExportOptions options, {
    bool hasDirtyShaderEditor = false,
    bool hasUnsavedConnectionsDraft = false,
  }) => _exporter.buildBundle(
    options,
    hasDirtyShaderEditor: hasDirtyShaderEditor,
    hasUnsavedConnectionsDraft: hasUnsavedConnectionsDraft,
  );

  /// Decodes, validates, and audits [zipBytes] without mutating local state.
  Future<ImportPreview> inspectBundle(Uint8List zipBytes) =>
      _stager.inspectBundle(zipBytes);

  /// Stages strictly the affected settings-folder files into an in-memory
  /// `fs_shim` filesystem and computes `diff_match_patch` file/chunk diffs,
  /// relay connection conflicts, and unlimited frame-budget approvals without
  /// touching the host filesystem.
  Future<StagedImportPlan> stageImport(
    Uint8List zipBytes,
    ImportOptions options,
  ) async {
    final context = await _stager.stageImportContext(zipBytes, options);
    return context.plan;
  }

  /// Validates and applies [zipBytes] using safe defaults derived from
  /// [stageImport] (non-destructive `keepBoth` for colliding files and
  /// URL-conflicting relay profiles).
  Future<ImportResult> applyImport(
    Uint8List zipBytes,
    ImportOptions options,
  ) async {
    final context = await _stager.stageImportContext(zipBytes, options);
    return _importer.commitStaged(
      context: context,
      options: options,
      selection: ImportSelection.defaultsFor(context.plan),
    );
  }

  /// Commits only the user-selected files, `diff_match_patch` chunks,
  /// conflict resolutions, and unlimited frame-budget approvals to local
  /// storage.
  Future<ImportResult> applyStagedImport(
    Uint8List zipBytes,
    ImportOptions options,
    ImportSelection selection,
  ) async {
    final context = await _stager.stageImportContext(zipBytes, options);
    return _importer.commitStaged(
      context: context,
      options: options,
      selection: selection,
    );
  }
}
