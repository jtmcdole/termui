import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../settings_storage.dart';
import '../shader_profile_store.dart';
import '../themes/theme_catalog_models.dart';
import '../themes/theme_user_store.dart';
import '../workspace/relay_connection_models.dart';
import 'bundle_zip_codec.dart';
import 'exported_settings_dto.dart';
import 'import_staging_diff.dart';
import 'pem_certificate_guard.dart';
import 'portability_models.dart';
import 'settings_bundle_stager.dart';
import 'settings_field_policy.dart';
import 'shader_path_remapper.dart';
import 'tls_ca_store.dart';

/// Pure-Dart coordinator committing user-selected files, `diff_match_patch`
/// chunks, conflict resolutions, and unlimited frame-budget approvals from a
/// [StagedBundleContext] into local storage.
final class SettingsBundleImporter {
  final SettingsStorage _storage;
  final ShaderProfileStore _shaderStore;
  final ThemeUserStore _themeStore;
  final TlsCaStore _tlsCaStore;
  final Uri? _webOriginFilter;

  /// Creates a [SettingsBundleImporter].
  const SettingsBundleImporter({
    required this._storage,
    required this._shaderStore,
    required this._themeStore,
    required this._tlsCaStore,
    required this._webOriginFilter,
  });

  /// Commits only the user-selected entries from [context] to local stores.
  Future<ImportResult> commitStaged({
    required StagedBundleContext context,
    required ImportOptions options,
    required ImportSelection selection,
  }) async {
    final files = context.decoded.files;
    final diffsByPath = <String, StagedFileDiff>{
      for (final item in context.plan.fileDiffs) item.path: item,
    };
    final settingsDiff = diffsByPath['settings.json'];
    final skipSettings =
        selection.fileResolutions['settings.json'] == .skip &&
        settingsDiff?.changeKind != .unchanged;
    // Validate any partial settings.json chunk selection BEFORE writing any
    // shaders, wallpaper, themes, or CA certs to disk.
    final preResolvedPartialSettings = skipSettings
        ? null
        : _tryResolvePartialSettingsChunks(
            settingsDiff: settingsDiff,
            selection: selection,
          );
    final warnings = <PortabilityWarning>[];

    final shaderImport = await _commitSelectedShaders(
      files: files,
      existingShaders: context.existingShaders,
      diffsByPath: diffsByPath,
      options: options,
      selection: selection,
    );
    final wallpaperPath = await _commitSelectedWallpaper(
      files: files,
      options: options,
      selection: selection,
      warnings: warnings,
    );
    final themesImported = await _commitSelectedThemes(
      themeBytes: files['themes/user_themes.json'],
      diff: diffsByPath['themes/user_themes.json'],
      options: options,
      selection: selection,
    );
    final caImport = await _commitSelectedCaCerts(
      files: files,
      diffsByPath: diffsByPath,
      options: options,
      selection: selection,
      warnings: warnings,
    );

    final settingsCommit = _commitSelectedSettings(
      decoded: context.decoded,
      payload: context.payload,
      settingsDiff: settingsDiff,
      partial: preResolvedPartialSettings,
      shaderRefByBundleName: shaderImport.refByBundleName,
      wallpaperPath: wallpaperPath,
      caPathByToken: caImport.pathByBundleToken,
      options: options,
      selection: selection,
    );

    if (settingsCommit.batch.isNotEmpty) {
      saveStoredBatch(_storage, settingsCommit.batch);
      if (_storage case final BatchSettingsStorage batchStorage) {
        await batchStorage.flush();
        if (batchStorage.lastError case final writeError?) {
          throw PortabilityAssetException(
            'Failed persisting imported settings: $writeError',
            assetKey: 'settings.json',
          );
        }
      }
    }

    return ImportResult(
      shadersImported: shaderImport.importedCount,
      themesImported: themesImported,
      wallpaperImported: wallpaperPath != null,
      relayConnectionsImported: settingsCommit.relayCount,
      caCertsInstalled: caImport.installedCount,
      restartRequired: settingsCommit.restartRequired,
      warnings: warnings,
    );
  }

  Future<({Map<String, String> refByBundleName, int importedCount})>
  _commitSelectedShaders({
    required Map<String, Uint8List> files,
    required Map<String, ({String sha256, Uint8List bytes})> existingShaders,
    required Map<String, StagedFileDiff> diffsByPath,
    required ImportOptions options,
    required ImportSelection selection,
  }) async {
    if (!options.applyShaders) {
      return (refByBundleName: const <String, String>{}, importedCount: 0);
    }
    final existingHashes = <String, String>{
      for (final MapEntry(:key, :value) in existingShaders.entries)
        key: value.sha256,
    };
    final refByBundleName = <String, String>{};
    var count = 0;
    final shadersDir = _shaderStore.shadersDirectoryPath;

    for (final archivePath in SettingsBundleStager.sortedPrefixedPaths(
      files,
      'shaders/',
    )) {
      final imported = await _commitSingleShader(
        archivePath: archivePath,
        incomingBytes: files[archivePath]!,
        diff: diffsByPath[archivePath],
        selection: selection,
        existingHashes: existingHashes,
        shadersDir: shadersDir,
        refByBundleName: refByBundleName,
      );
      if (imported) count += 1;
    }

    return (refByBundleName: refByBundleName, importedCount: count);
  }

  Future<bool> _commitSingleShader({
    required String archivePath,
    required Uint8List incomingBytes,
    required StagedFileDiff? diff,
    required ImportSelection selection,
    required Map<String, String> existingHashes,
    required String? shadersDir,
    required Map<String, String> refByBundleName,
  }) async {
    final bundleName = archivePath.substring('shaders/'.length);
    final resChoice =
        selection.fileResolutions[archivePath] ??
        diff?.defaultResolution ??
        .keepBoth;
    if (resChoice == .skip && diff?.changeKind != .unchanged) {
      if (diff?.existingDiskName case final existingName?) {
        refByBundleName[bundleName] = _joinShaderRef(shadersDir, existingName);
      }
      return false;
    }

    if (_isAddedFileUnchecked(archivePath, diff, selection)) {
      return false;
    }

    final incomingSource = utf8.decode(incomingBytes, allowMalformed: false);
    final resolvedSource = _resolveSelectedFileText(
      archivePath: archivePath,
      diff: diff,
      incomingText: incomingSource,
      selection: selection,
    );
    final resolvedBytes = Uint8List.fromList(utf8.encode(resolvedSource));
    final targetName = _resolveShaderCommitFilename(
      bundleName: bundleName,
      resChoice: resChoice,
      diff: diff,
      resolvedBytes: resolvedBytes,
      existingHashes: existingHashes,
    );
    if (targetName.shouldWrite) {
      await _shaderStore.saveShaderSource(targetName.filename, resolvedSource);
      existingHashes[targetName.filename] = sha256HexOf(resolvedBytes);
    }
    refByBundleName[bundleName] = _joinShaderRef(
      shadersDir,
      targetName.filename,
    );
    return true;
  }

  static String _joinShaderRef(String? shadersDir, String filename) =>
      shadersDir != null ? p.join(shadersDir, filename) : filename;

  ({String filename, bool shouldWrite}) _resolveShaderCommitFilename({
    required String bundleName,
    required FileConflictResolution resChoice,
    required StagedFileDiff? diff,
    required Uint8List resolvedBytes,
    required Map<String, String> existingHashes,
  }) {
    if (resChoice == .overwrite && diff?.existingDiskName != null) {
      return (filename: diff!.existingDiskName!, shouldWrite: true);
    }
    final resolution = resolveNonDestructiveFilename(
      desiredFilename: bundleName,
      incomingBytes: resolvedBytes,
      existingSha256ByName: existingHashes,
    );
    return (
      filename: resolution.resolvedName,
      shouldWrite: !resolution.reusedExisting,
    );
  }

  Future<String?> _commitSelectedWallpaper({
    required Map<String, Uint8List> files,
    required ImportOptions options,
    required ImportSelection selection,
    required List<PortabilityWarning> warnings,
  }) async {
    if (!options.applyWallpaper) return null;
    final entry = SettingsBundleStager.findSingleBundledEntry(
      files,
      'wallpaper/',
    );
    if (entry == null || selection.fileResolutions[entry.key] == .skip) {
      return null;
    }
    final name = entry.key.substring('wallpaper/'.length);
    try {
      await _shaderStore.saveWallpaperBytes(name, entry.value);
      final dir = _shaderStore.shadersDirectoryPath;
      return dir != null ? p.join(dir, name) : name;
    } on ShaderAssetException catch (error) {
      warnings.add(
        PortabilityWarning(
          code: 'wallpaper_import_skipped',
          message: 'Skipped wallpaper "$name": ${error.message}',
        ),
      );
      return null;
    }
  }

  Future<int> _commitSelectedThemes({
    required Uint8List? themeBytes,
    required StagedFileDiff? diff,
    required ImportOptions options,
    required ImportSelection selection,
  }) async {
    if (!options.applyUserThemes || themeBytes == null) return 0;
    if (selection.fileResolutions['themes/user_themes.json'] == .skip &&
        diff?.changeKind != .unchanged) {
      return 0;
    }
    if (_isAddedFileUnchecked('themes/user_themes.json', diff, selection)) {
      return 0;
    }
    final incomingJson = utf8.decode(themeBytes, allowMalformed: false);
    final selectedJson = _resolveSelectedFileText(
      archivePath: 'themes/user_themes.json',
      diff: diff,
      incomingText: incomingJson,
      selection: selection,
    );
    final parsed = parseThemeBundleJson(
      selectedJson,
      source: .user,
      canDelete: true,
    );
    if (parsed.entries.isEmpty) return 0;
    if (_themeStore case final MergeableThemeUserStore mergeable) {
      return mergeable.mergeUserThemes(parsed.entries);
    }
    final existing = await _themeStore.loadUserThemes();
    final mergedById = <String, ThemeCatalogEntry>{
      for (final entry in existing.entries) entry.id: entry,
      for (final entry in parsed.entries) entry.id: entry,
    };
    final mergedJson = encodeThemeBundleJson(
      entries: mergedById.values,
      pretty: true,
    );
    await _themeStore.importThemeBytes(
      'user_themes.json',
      Uint8List.fromList(utf8.encode('$mergedJson\n')),
    );
    return parsed.entries.length;
  }

  Future<({Map<String, String> pathByBundleToken, int installedCount})>
  _commitSelectedCaCerts({
    required Map<String, Uint8List> files,
    required Map<String, StagedFileDiff> diffsByPath,
    required ImportOptions options,
    required ImportSelection selection,
    required List<PortabilityWarning> warnings,
  }) async {
    final certPaths = SettingsBundleStager.sortedPrefixedPaths(files, 'certs/');
    if (!options.applyRelayConnections ||
        !options.applyPrivateCaCerts ||
        certPaths.isEmpty) {
      return (pathByBundleToken: const <String, String>{}, installedCount: 0);
    }
    if (!_tlsCaStore.supportsCertInstall) {
      warnings.add(
        const PortabilityWarning(
          code: 'web_ca_skipped',
          message: 'Custom CA certificates cannot be installed on Web and were skipped.',
          severity: .info,
        ),
      );
      return (pathByBundleToken: const <String, String>{}, installedCount: 0);
    }

    final installed = <String, String>{};
    for (final archivePath in certPaths) {
      final diff = diffsByPath[archivePath];
      final resChoice =
          selection.fileResolutions[archivePath] ??
          diff?.defaultResolution ??
          .keepBoth;
      if (resChoice == .skip && diff?.changeKind != .unchanged) continue;
      final name = archivePath.substring('certs/'.length);
      final validated = validatePublicCaPemBytes(
        files[archivePath]!,
        label: archivePath,
      );
      final targetPath = await _tlsCaStore.installRelayCaPem(
        name,
        validated,
        overwriteExisting: resChoice == .overwrite,
      );
      installed['$kBundleCertTokenPrefix$name'] = targetPath;
    }
    return (pathByBundleToken: installed, installedCount: installed.length);
  }

  ({Map<String, String> batch, int relayCount, bool restartRequired})
  _commitSelectedSettings({
    required DecodedBundleArchive decoded,
    required ExportedSettingsPayloadDto payload,
    required StagedFileDiff? settingsDiff,
    required ExportedSettingsPayloadDto? partial,
    required Map<String, String> shaderRefByBundleName,
    required String? wallpaperPath,
    required Map<String, String> caPathByToken,
    required ImportOptions options,
    required ImportSelection selection,
  }) {
    if (selection.fileResolutions['settings.json'] == .skip &&
        settingsDiff?.changeKind != .unchanged) {
      return (
        batch: const <String, String>{},
        relayCount: 0,
        restartRequired: false,
      );
    }

    final remapped = remapShaderRefsForImportDto(
      preferences: partial != null ? partial.preferences : payload.preferences,
      workspaceSettings: partial != null
          ? partial.workspaceSettings
          : payload.workspaceSettings,
      resolvedWallpaperPath: partial != null
          ? _resolvePartialWallpaperPath(
              partial.preferences.backgroundImagePath,
              wallpaperPath,
            )
          : wallpaperPath,
      resolveImportedShaderRef: (name) => shaderRefByBundleName[name],
      preserveLocalPaths: partial != null,
    );
    final incomingRelays = _remapRelayCaTokensForImport(
      SettingsBundleStager.decodeBundledRelayStore(payload.relayConnections),
      installedPathByToken: caPathByToken,
    );
    final expandedApproved = _expandApprovedUnlimitedShaders(
      selection.approvedUnlimitedShaders,
      shaderRefByBundleName,
    );

    final mergedPrefs = mergeImportedPreferencesDto(
      existing: loadStoredPreferences(_storage),
      imported: remapped.preferences,
      options: options,
      approvedUnlimitedShaders: expandedApproved,
    );
    final mergedWs = remapped.workspaceSettings.mergeOnto(
      loadStoredSettings(_storage),
      options,
    );
    final mergedRelays = mergeImportedRelayConnections(
      existing: loadStoredRelayConnections(_storage),
      importedStore: incomingRelays,
      options: options,
      bundleIncludedAuthTokens: decoded.manifest.flags.includeAuthTokens,
      bundleIncludedCaCerts:
          decoded.manifest.flags.includePrivateCaCerts &&
          _tlsCaStore.supportsCertInstall,
      conflictResolutions: selection.relayResolutions,
      webSameOriginFilter: _webOriginFilter,
    );

    final batch = <String, String>{
      ftermPreferencesStorageKey: mergedPrefs.merged.toJsonString(),
      castSettingsStorageKey: mergedWs.toJsonString(),
      if (mergedRelays.importedCount > 0)
        ftermRelayConnectionsStorageKey: mergedRelays.merged.toJsonString(),
    };
    return (
      batch: batch,
      relayCount: mergedRelays.importedCount,
      restartRequired: mergedPrefs.restartKeysChanged.isNotEmpty,
    );
  }

  ExportedSettingsPayloadDto? _tryResolvePartialSettingsChunks({
    required StagedFileDiff? settingsDiff,
    required ImportSelection selection,
  }) {
    if (settingsDiff == null || settingsDiff.chunks.isEmpty) return null;
    final selected = selection.selectedChunksByFile['settings.json'];
    if (selected == null || selected.length >= settingsDiff.chunks.length) {
      return null;
    }
    final patchedJson = applySelectedDiffChunks(
      currentText: settingsDiff.currentText ?? '',
      incomingText: settingsDiff.incomingText ?? '',
      chunks: settingsDiff.chunks,
      selectedIndices: selected,
    );
    try {
      return ExportedSettingsPayloadDto.decodeJsonString(patchedJson);
    } on PortabilityFormatException catch (error) {
      throw PortabilityFormatException(
        'Selected settings.json chunks do not form valid JSON: '
        '${error.message}',
      );
    }
  }

  static bool _isAddedFileUnchecked(
    String archivePath,
    StagedFileDiff? diff,
    ImportSelection selection,
  ) {
    if (diff == null || diff.currentText != null || diff.chunks.isEmpty) {
      return false;
    }
    final selected = selection.selectedChunksByFile[archivePath];
    return selected != null && selected.isEmpty;
  }

  static String? _resolvePartialWallpaperPath(
    String? partialPath,
    String? resolvedImportedWallpaper,
  ) =>
      partialPath != null && partialPath.startsWith(kBundleWallpaperTokenPrefix)
      ? resolvedImportedWallpaper
      : partialPath;

  static Set<String> _expandApprovedUnlimitedShaders(
    Set<String> approved,
    Map<String, String> shaderRefByBundleName,
  ) {
    if (approved.isEmpty) return approved;
    final lowerApproved = <String>{
      for (final name in approved) name.toLowerCase(),
    };
    return <String>{
      ...approved,
      for (final MapEntry(:key, :value) in shaderRefByBundleName.entries)
        if (lowerApproved.contains(key.toLowerCase())) value,
    };
  }

  String _resolveSelectedFileText({
    required String archivePath,
    required StagedFileDiff? diff,
    required String incomingText,
    required ImportSelection selection,
  }) {
    if (diff == null || diff.chunks.isEmpty || diff.currentText == null) {
      return incomingText;
    }
    final selected = selection.selectedChunksByFile[archivePath];
    if (selected == null) return incomingText;
    return applySelectedDiffChunks(
      currentText: diff.currentText!,
      incomingText: incomingText,
      chunks: diff.chunks,
      selectedIndices: selected,
    );
  }

  RelayConnectionsStore _remapRelayCaTokensForImport(
    RelayConnectionsStore incoming, {
    required Map<String, String> installedPathByToken,
  }) {
    if (incoming.connections.isEmpty) return incoming;
    final remapped = <RelayConnectionProfile>[
      for (final profile in incoming.connections)
        profile.copyWith(
          tlsCaPath: profile.tlsCaPath.trim().startsWith(kBundleCertTokenPrefix)
              ? (installedPathByToken[profile.tlsCaPath.trim()] ?? '')
              : '',
        ),
    ];
    return RelayConnectionsStore(
      connections: List<RelayConnectionProfile>.unmodifiable(remapped),
      defaultShareConnectionId: incoming.defaultShareConnectionId,
    );
  }
}
