import 'dart:convert';
import 'dart:typed_data';

import '../settings_storage.dart';
import '../shader_profile_store.dart';
import '../themes/theme_catalog_models.dart';
import '../themes/theme_user_store.dart';
import '../workspace/relay_connection_dto.dart';
import '../workspace/relay_connection_models.dart';
import 'bundle_zip_codec.dart';
import 'exported_settings_dto.dart';
import 'import_staging_diff.dart';
import 'pem_certificate_guard.dart';
import 'portability_models.dart';
import 'settings_field_policy.dart';
import 'shader_path_remapper.dart';
import 'tls_ca_store.dart';

const int _kWebWallpaperQuotaBytes = 2 * 1024 * 1024;

/// Decoded bundle archive, typed settings payload, and staged plan bundled
/// together so commit does not re-decode the ZIP or re-scan local shaders.
final class StagedBundleContext {
  /// Decoded and integrity-verified bundle archive.
  final DecodedBundleArchive decoded;

  /// Typed `@JsonSerializable` settings payload.
  final ExportedSettingsPayloadDto payload;

  /// Snapshot of existing local managed shaders keyed by leaf filename.
  final Map<String, ({String sha256, Uint8List bytes})> existingShaders;

  /// Computed staged import plan with file diffs and conflicts.
  final StagedImportPlan plan;

  /// Creates a [StagedBundleContext].
  const StagedBundleContext({
    required this.decoded,
    required this.payload,
    required this.existingShaders,
    required this.plan,
  });
}

/// Pure-Dart coordinator for bundle inspection, audit preview generation, and
/// `fs_shim` + `diff_match_patch` in-memory staging without host disk writes.
final class SettingsBundleStager {
  final SettingsStorage _storage;
  final ShaderProfileStore _shaderStore;
  final ThemeUserStore _themeStore;
  final TlsCaStore _tlsCaStore;
  final Uri? _webOriginFilter;

  /// Creates a [SettingsBundleStager].
  const SettingsBundleStager({
    required this._storage,
    required this._shaderStore,
    required this._themeStore,
    required this._tlsCaStore,
    required this._webOriginFilter,
  });

  /// Decodes, validates, and audits [zipBytes] without mutating local state.
  Future<ImportPreview> inspectBundle(Uint8List zipBytes) async {
    final decoded = decodeBundleArchiveOrThrow(zipBytes);
    final payload = decodeSettingsPayloadOrThrow(
      decoded.files['settings.json']!,
    );
    final existingShaders = await readExistingShaders();
    return _buildImportPreview(decoded, payload, existingShaders);
  }

  /// Stages affected settings-folder files into an in-memory `fs_shim`
  /// filesystem and returns the full [StagedBundleContext].
  Future<StagedBundleContext> stageImportContext(
    Uint8List zipBytes,
    ImportOptions options,
  ) async {
    final decoded = decodeBundleArchiveOrThrow(zipBytes);
    final payload = decodeSettingsPayloadOrThrow(
      decoded.files['settings.json']!,
    );
    final existingShaders = await readExistingShaders();
    final preview = _buildImportPreview(decoded, payload, existingShaders);

    final stagingFs = SettingsFolderStagingFs();
    final fileDiffs = <StagedFileDiff>[];

    await _stageSettingsFileDiff(
      stagingFs: stagingFs,
      decoded: decoded,
      payload: payload,
      options: options,
      fileDiffs: fileDiffs,
    );
    if (options.applyShaders) {
      await _stageShaderFileDiffs(
        stagingFs: stagingFs,
        files: decoded.files,
        existingShaders: existingShaders,
        fileDiffs: fileDiffs,
      );
    }
    if (options.applyUserThemes) {
      final themeBytes = decoded.files['themes/user_themes.json'];
      if (themeBytes != null) {
        await _stageThemeFileDiff(
          stagingFs: stagingFs,
          incomingBytes: themeBytes,
          fileDiffs: fileDiffs,
        );
      }
    }
    if (options.applyRelayConnections &&
        options.applyPrivateCaCerts &&
        _tlsCaStore.supportsCertInstall) {
      await _stageCaCertFileDiffs(
        stagingFs: stagingFs,
        files: decoded.files,
        fileDiffs: fileDiffs,
      );
    }
    if (options.applyWallpaper) {
      await _stageWallpaperFileDiff(
        stagingFs: stagingFs,
        files: decoded.files,
        fileDiffs: fileDiffs,
      );
    }

    final incomingRelays = decodeBundledRelayStore(payload.relayConnections);
    final relayConflicts = options.applyRelayConnections
        ? detectRelayProfileConflicts(
            existing: loadStoredRelayConnections(_storage),
            importedStore: incomingRelays,
            webSameOriginFilter: _webOriginFilter,
          )
        : const <RelayProfileConflict>[];

    final unlimitedApprovals = _collectUnlimitedBudgetApprovals(
      decoded.files,
      payload.preferences,
    );

    final plan = StagedImportPlan(
      preview: preview,
      fileDiffs: fileDiffs,
      relayConflicts: relayConflicts,
      unlimitedBudgetApprovals: unlimitedApprovals,
    );
    return StagedBundleContext(
      decoded: decoded,
      payload: payload,
      existingShaders: existingShaders,
      plan: plan,
    );
  }

  /// Reads all locally managed shaders keyed by leaf filename with SHA-256.
  Future<Map<String, ({String sha256, Uint8List bytes})>>
  readExistingShaders() async {
    final map = <String, ({String sha256, Uint8List bytes})>{};
    final existing = await _shaderStore.listShaderFiles();
    for (final path in existing) {
      try {
        final source = await _shaderStore.loadShaderSource(path);
        final leaf = extractShaderLeafName(path);
        final bytes = Uint8List.fromList(utf8.encode(source));
        map[leaf] = (sha256: sha256HexOf(bytes), bytes: bytes);
      } on Exception {
        continue;
      }
    }
    return map;
  }

  /// Decodes a `.fterm.zip` archive or throws [PortabilityFormatException].
  static DecodedBundleArchive decodeBundleArchiveOrThrow(Uint8List zipBytes) {
    try {
      return decodeBundleZip(zipBytes);
    } on FormatException catch (error) {
      throw PortabilityFormatException(error.message);
    }
  }

  /// Decodes `settings.json` UTF-8 bytes into an [ExportedSettingsPayloadDto].
  static ExportedSettingsPayloadDto decodeSettingsPayloadOrThrow(
    Uint8List bytes,
  ) {
    try {
      return ExportedSettingsPayloadDto.decodeJsonString(
        utf8.decode(bytes, allowMalformed: false),
      );
    } on FormatException catch (error) {
      throw PortabilityFormatException(
        'Malformed settings.json: ${error.message}',
      );
    }
  }

  /// Converts an optional [RelayConnectionsStoreDto] into domain form.
  static RelayConnectionsStore decodeBundledRelayStore(
    RelayConnectionsStoreDto? dto,
  ) {
    if (dto == null) return RelayConnectionsStore.empty;
    try {
      return dto.toDomain();
    } on Exception {
      return RelayConnectionsStore.empty;
    }
  }

  /// Returns archive paths starting with [prefix] in lexicographic order.
  static List<String> sortedPrefixedPaths(
    Map<String, Uint8List> files,
    String prefix,
  ) => <String>[
    for (final key in files.keys)
      if (key.startsWith(prefix)) key,
  ]..sort();

  /// Returns the first archive entry starting with [prefix], or `null`.
  static MapEntry<String, Uint8List>? findSingleBundledEntry(
    Map<String, Uint8List> files,
    String prefix,
  ) {
    for (final entry in files.entries) {
      if (entry.key.startsWith(prefix)) return entry;
    }
    return null;
  }

  Future<void> _stageSettingsFileDiff({
    required SettingsFolderStagingFs stagingFs,
    required DecodedBundleArchive decoded,
    required ExportedSettingsPayloadDto payload,
    required ImportOptions options,
    required List<StagedFileDiff> fileDiffs,
  }) async {
    final existingPrefs = loadStoredPreferences(_storage);
    final existingWs = loadStoredSettings(_storage);
    final existingRelays = loadStoredRelayConnections(_storage);

    final prefSnapshotOptions = ExportOptions(
      includeWallpaper: options.applyWallpaper,
      includeMachineLocal: options.applyMachineLocal,
      includeSecurityPosture: options.applySecurityPosture,
    );
    final wsSnapshotOptions = ExportOptions(
      includeSecurityPosture: options.applySecurityPosture,
    );

    final currentSnapshot = ExportedSettingsPayloadDto(
      preferences: ExportedPreferencesDto.fromDomain(
        existingPrefs,
        prefSnapshotOptions,
      ),
      workspaceSettings: ExportedWorkspaceSettingsDto.fromDomain(
        existingWs,
        wsSnapshotOptions,
      ),
      relayConnections: existingRelays.connections.isEmpty
          ? null
          : RelayConnectionsStoreDto.fromDomain(existingRelays),
    );

    final mergedPrefs = mergeImportedPreferencesDto(
      existing: existingPrefs,
      imported: payload.preferences,
      options: options,
    );
    final mergedWs = payload.workspaceSettings.mergeOnto(existingWs, options);
    final mergedRelays = mergeImportedRelayConnections(
      existing: existingRelays,
      importedStore: decodeBundledRelayStore(payload.relayConnections),
      options: options,
      bundleIncludedAuthTokens: decoded.manifest.flags.includeAuthTokens,
      bundleIncludedCaCerts:
          decoded.manifest.flags.includePrivateCaCerts &&
          _tlsCaStore.supportsCertInstall,
      webSameOriginFilter: _webOriginFilter,
    );

    final proposedSnapshot = ExportedSettingsPayloadDto(
      preferences: ExportedPreferencesDto.fromDomain(
        mergedPrefs.merged,
        prefSnapshotOptions,
      ),
      workspaceSettings: ExportedWorkspaceSettingsDto.fromDomain(
        mergedWs,
        wsSnapshotOptions,
      ),
      relayConnections: mergedRelays.merged.connections.isEmpty
          ? null
          : RelayConnectionsStoreDto.fromDomain(mergedRelays.merged),
    );

    await stagingFs.writeCurrentBytes(
      'settings.json',
      Uint8List.fromList(utf8.encode(currentSnapshot.toPrettyJsonString())),
    );
    await stagingFs.writeIncomingBytes(
      'settings.json',
      Uint8List.fromList(utf8.encode(proposedSnapshot.toPrettyJsonString())),
    );
    fileDiffs.add(
      await stagingFs.buildFileDiff(
        relPath: 'settings.json',
        category: .settings,
        isBinary: false,
      ),
    );
  }

  Future<void> _stageShaderFileDiffs({
    required SettingsFolderStagingFs stagingFs,
    required Map<String, Uint8List> files,
    required Map<String, ({String sha256, Uint8List bytes})> existingShaders,
    required List<StagedFileDiff> fileDiffs,
  }) async {
    final existingHashes = <String, String>{
      for (final MapEntry(:key, :value) in existingShaders.entries)
        key: value.sha256,
    };
    for (final archivePath in sortedPrefixedPaths(files, 'shaders/')) {
      final name = archivePath.substring('shaders/'.length);
      final incomingBytes = files[archivePath]!;
      final res = resolveNonDestructiveFilename(
        desiredFilename: name,
        incomingBytes: incomingBytes,
        existingSha256ByName: existingHashes,
      );
      if (res.existingDiskName case final diskName?) {
        if (existingShaders[diskName] case final existing?) {
          await stagingFs.writeCurrentBytes(archivePath, existing.bytes);
        }
      }
      await stagingFs.writeIncomingBytes(archivePath, incomingBytes);
      fileDiffs.add(
        await stagingFs.buildFileDiff(
          relPath: archivePath,
          category: .shader,
          isBinary: false,
          existingDiskName: res.existingDiskName,
          suffixedCollisionName: res.collided ? res.resolvedName : null,
          isCollision: res.collided,
        ),
      );
    }
  }

  Future<void> _stageThemeFileDiff({
    required SettingsFolderStagingFs stagingFs,
    required Uint8List incomingBytes,
    required List<StagedFileDiff> fileDiffs,
  }) async {
    final existing = await _themeStore.loadUserThemes();
    if (existing.entries.isNotEmpty) {
      final currentJson =
          '${encodeThemeBundleJson(entries: existing.entries, pretty: true)}\n';
      await stagingFs.writeCurrentBytes(
        'themes/user_themes.json',
        Uint8List.fromList(utf8.encode(currentJson)),
      );
    }
    await stagingFs.writeIncomingBytes(
      'themes/user_themes.json',
      incomingBytes,
    );
    fileDiffs.add(
      await stagingFs.buildFileDiff(
        relPath: 'themes/user_themes.json',
        category: .themes,
        isBinary: false,
      ),
    );
  }

  Future<void> _stageCaCertFileDiffs({
    required SettingsFolderStagingFs stagingFs,
    required Map<String, Uint8List> files,
    required List<StagedFileDiff> fileDiffs,
  }) async {
    final installed = await _tlsCaStore.listInstalledCaCerts();
    final existingHashes = <String, String>{
      for (final MapEntry(:key, :value) in installed.entries)
        key: sha256HexOf(value),
    };
    for (final archivePath in sortedPrefixedPaths(files, 'certs/')) {
      final name = archivePath.substring('certs/'.length);
      final validated = validatePublicCaPemBytes(
        files[archivePath]!,
        label: archivePath,
      );
      final res = resolveNonDestructiveFilename(
        desiredFilename: name,
        incomingBytes: validated,
        existingSha256ByName: existingHashes,
      );
      if (res.existingDiskName case final diskName?) {
        if (installed[diskName] case final existingBytes?) {
          await stagingFs.writeCurrentBytes(archivePath, existingBytes);
        }
      }
      await stagingFs.writeIncomingBytes(archivePath, validated);
      fileDiffs.add(
        await stagingFs.buildFileDiff(
          relPath: archivePath,
          category: .caCert,
          isBinary: false,
          existingDiskName: res.existingDiskName,
          suffixedCollisionName: res.collided ? res.resolvedName : null,
          isCollision: res.collided,
        ),
      );
    }
  }

  Future<void> _stageWallpaperFileDiff({
    required SettingsFolderStagingFs stagingFs,
    required Map<String, Uint8List> files,
    required List<StagedFileDiff> fileDiffs,
  }) async {
    final entry = findSingleBundledEntry(files, 'wallpaper/');
    if (entry == null) return;
    final currentPath = loadStoredPreferences(_storage).backgroundImagePath;
    if (currentPath != null && currentPath.trim().isNotEmpty) {
      try {
        final currentBytes = await _shaderStore.loadWallpaperBytes(currentPath);
        await stagingFs.writeCurrentBytes(entry.key, currentBytes);
      } on Exception {
        // Treat unreadable current wallpaper as absent.
      }
    }
    await stagingFs.writeIncomingBytes(entry.key, entry.value);
    fileDiffs.add(
      await stagingFs.buildFileDiff(
        relPath: entry.key,
        category: .wallpaper,
        isBinary: true,
      ),
    );
  }

  ImportPreview _buildImportPreview(
    DecodedBundleArchive decoded,
    ExportedSettingsPayloadDto payload,
    Map<String, ({String sha256, Uint8List bytes})> existingShaders,
  ) {
    final prefsMap = payload.preferences.toJson();
    final wsMap = payload.workspaceSettings.toJson();
    final relayStore = decodeBundledRelayStore(payload.relayConnections);
    final existingHashes = <String, String>{
      for (final MapEntry(:key, :value) in existingShaders.entries)
        key: value.sha256,
    };

    final shaderAudit = _auditBundledShaders(decoded.files, existingHashes);
    final unlimitedNames = <String>[
      for (final item in _collectUnlimitedBudgetApprovals(
        decoded.files,
        payload.preferences,
      ))
        item.shaderName,
    ];
    final caNames = <String>[
      for (final path in sortedPrefixedPaths(decoded.files, 'certs/'))
        path.substring('certs/'.length),
    ];
    final wallpaperEntry = findSingleBundledEntry(decoded.files, 'wallpaper/');
    final userThemeCount = _countBundledUserThemes(
      decoded.files['themes/user_themes.json'],
    );
    final warnings = _buildImportPreviewWarnings(
      unlimitedShaders: unlimitedNames,
      caNames: caNames,
      wallpaperBytes: wallpaperEntry?.value.length,
    );

    final hasAuthTokens = relayStore.connections.any(
      (p) => p.clientToken.isNotEmpty || p.casterToken.isNotEmpty,
    );
    final machineLocalKeys = keysWithFieldClass(
      prefsMap,
      preferenceFieldClasses,
      .machineLocal,
    );
    final securityPostureKeys = <String>[
      ...keysWithFieldClass(prefsMap, preferenceFieldClasses, .securityPosture),
      ...keysWithFieldClass(
        wsMap,
        workspaceSettingsFieldClasses,
        .securityPosture,
      ),
    ];
    final restartKeys = <String>[
      for (final key in prefsMap.keys)
        if (nativeBootRestartKeys.contains(key)) key,
    ];

    return ImportPreview(
      sourceAppVersion: decoded.manifest.appVersion,
      sourcePlatform: decoded.manifest.sourcePlatform,
      exportedAtUtc: DateTime.parse(decoded.manifest.exportedAtUtc).toUtc(),
      preferenceKeyCount: prefsMap.length,
      workspaceSettingKeyCount: wsMap.length,
      shaderNames: shaderAudit.shaderNames,
      collidingShaderNames: shaderAudit.collidingNames,
      unlimitedFrameBudgetShaders: unlimitedNames,
      userThemeCount: userThemeCount,
      hasWallpaper: wallpaperEntry != null,
      relayProfileCount: relayStore.connections.length,
      hasAuthTokens: hasAuthTokens,
      caCertNames: caNames,
      machineLocalKeys: machineLocalKeys,
      securityPostureKeys: securityPostureKeys,
      restartRequiredKeys: restartKeys,
      omittedAtExport: <OmittedField>[
        for (final item in decoded.manifest.omitted)
          OmittedField(key: item.key, reason: item.reason),
      ],
      warnings: warnings,
    );
  }

  List<UnlimitedBudgetApproval> _collectUnlimitedBudgetApprovals(
    Map<String, Uint8List> files,
    ExportedPreferencesDto prefs,
  ) {
    final seen = <String>{};
    final items = <UnlimitedBudgetApproval>[];
    for (final path in sortedPrefixedPaths(files, 'shaders/')) {
      final name = path.substring('shaders/'.length);
      final source = utf8.decode(files[path]!, allowMalformed: false);
      if (hasUnlimitedSourceFrameBudget(source) && seen.add(name)) {
        items.add(
          UnlimitedBudgetApproval(shaderName: name, source: 'glsl_directive'),
        );
      }
    }
    final budgets = prefs.shaderFrameBudgets ?? const <String, String>{};
    for (final MapEntry(:key, :value) in budgets.entries) {
      if (value.trim().toLowerCase() != 'unlimited') continue;
      final name = key.startsWith(kBundleShaderTokenPrefix)
          ? key.substring(kBundleShaderTokenPrefix.length)
          : key;
      if (seen.add(name)) {
        items.add(
          UnlimitedBudgetApproval(
            shaderName: name,
            source: 'preference_override',
          ),
        );
      }
    }
    return List<UnlimitedBudgetApproval>.unmodifiable(items);
  }

  ({List<String> shaderNames, List<String> collidingNames})
  _auditBundledShaders(
    Map<String, Uint8List> files,
    Map<String, String> existingHashes,
  ) {
    final names = <String>[];
    final colliding = <String>[];
    for (final path in sortedPrefixedPaths(files, 'shaders/')) {
      final name = path.substring('shaders/'.length);
      names.add(name);
      final res = resolveNonDestructiveFilename(
        desiredFilename: name,
        incomingBytes: files[path]!,
        existingSha256ByName: existingHashes,
      );
      if (res.collided) colliding.add(name);
    }
    return (shaderNames: names, collidingNames: colliding);
  }

  List<PortabilityWarning> _buildImportPreviewWarnings({
    required List<String> unlimitedShaders,
    required List<String> caNames,
    required int? wallpaperBytes,
  }) => <PortabilityWarning>[
    if (unlimitedShaders.isNotEmpty)
      PortabilityWarning(
        code: 'unlimited_frame_budget_shader',
        message:
            'Bundled shader(s) relax the slow-frame watchdog: '
            '${unlimitedShaders.join(', ')}. Review and approve in the diff.',
      ),
    if (caNames.isNotEmpty && !_tlsCaStore.supportsCertInstall)
      const PortabilityWarning(
        code: 'web_ca_skipped',
        message: 'Bundle contains custom CA PEM certificates which are skipped on Web.',
        severity: .info,
      ),
    if (wallpaperBytes != null &&
        _shaderStore.shadersDirectoryPath == null &&
        wallpaperBytes > _kWebWallpaperQuotaBytes)
      PortabilityWarning(
        code: 'web_wallpaper_too_large',
        message:
            'Bundled wallpaper ($wallpaperBytes bytes) exceeds the 2 MiB Web '
            'storage limit and will be skipped.',
        severity: .info,
      ),
  ];

  static int _countBundledUserThemes(Uint8List? bytes) {
    if (bytes == null) return 0;
    try {
      return parseThemeBundleJson(
        utf8.decode(bytes, allowMalformed: false),
        source: .user,
        canDelete: true,
      ).entries.length;
    } on Exception {
      return 0;
    }
  }
}
