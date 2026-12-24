import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:path/path.dart' as p;

import '../automation/automation_models.dart';
import '../safe_filename.dart';
import '../settings_storage.dart';
import '../shader_profile_store.dart';
import '../themes/theme_catalog_models.dart';
import '../themes/theme_user_store.dart';
import '../workspace/relay_connection_models.dart';
import 'bundle_manifest.dart';
import 'bundle_zip_codec.dart';
import 'exported_settings_dto.dart';
import 'pem_certificate_guard.dart';
import 'portability_models.dart';
import 'secret_canary_scanner.dart';
import 'settings_field_policy.dart';
import 'shader_path_remapper.dart';
import 'tls_ca_store.dart';

/// Pure-Dart coordinator for dry-run export planning and `.fterm.zip` archive
/// generation with runtime secret-canary verification.
final class SettingsBundleExporter {
  final SettingsStorage _storage;
  final ShaderProfileStore _shaderStore;
  final ThemeUserStore _themeStore;
  final TlsCaStore _tlsCaStore;
  final String _appVersion;
  final String _sourcePlatform;
  final Clock _clock;

  /// Creates a [SettingsBundleExporter].
  SettingsBundleExporter({
    required this._storage,
    required this._shaderStore,
    required this._themeStore,
    required this._tlsCaStore,
    required this._appVersion,
    required this._sourcePlatform,
    required this._clock,
  });

  /// Computes a dry-run [ExportPlan] without encoding a ZIP archive.
  Future<ExportPlan> planExport(
    ExportOptions options, {
    bool hasDirtyShaderEditor = false,
    bool hasUnsavedConnectionsDraft = false,
  }) async {
    final prepared = await _prepareExport(
      options,
      hasDirtyShaderEditor: hasDirtyShaderEditor,
      hasUnsavedConnectionsDraft: hasUnsavedConnectionsDraft,
    );
    return prepared.plan;
  }

  /// Builds, canary-checks (including `manifest.json` and `certs/*.pem`), and
  /// encodes a `.fterm.zip` archive.
  Future<ExportBundleOutput> buildBundle(
    ExportOptions options, {
    bool hasDirtyShaderEditor = false,
    bool hasUnsavedConnectionsDraft = false,
  }) async {
    final prepared = await _prepareExport(
      options,
      hasDirtyShaderEditor: hasDirtyShaderEditor,
      hasUnsavedConnectionsDraft: hasUnsavedConnectionsDraft,
    );

    final now = _clock.now().toUtc();
    final manifest = BundleManifest(
      appVersion: _appVersion,
      exportedAtUtc: now.toIso8601String(),
      sourcePlatform: _sourcePlatform,
      flags: BundleManifestFlags(
        includeUserThemes: options.includeUserThemes,
        includeWallpaper: options.includeWallpaper,
        includeMachineLocal: options.includeMachineLocal,
        includeSecurityPosture: options.includeSecurityPosture,
        includeRelayEndpoints: options.includeRelayEndpoints,
        includeAuthTokens: options.includeAuthTokens,
        includePrivateCaCerts: options.includePrivateCaCerts,
      ),
      entries: <String, BundleManifestEntry>{
        for (final MapEntry(:key, :value) in prepared.files.entries)
          key: BundleManifestEntry(
            sha256: sha256HexOf(value),
            bytes: value.length,
          ),
      },
      omitted: <BundleManifestOmission>[
        for (final item in prepared.plan.omitted)
          BundleManifestOmission(key: item.key, reason: item.reason),
      ],
    );

    assertNoLeakedSecrets(
      textPayloads: <String, String>{
        ...prepared.textPayloads,
        'manifest.json': manifest.toPrettyJsonString(),
      },
      excludedSecretValues: prepared.excludedSecrets,
    );

    final zipBytes = encodeBundleZip(manifest: manifest, files: prepared.files);
    return ExportBundleOutput(
      suggestedFilename: 'fterm-settings-${_formatDateStamp(now)}.fterm.zip',
      zipBytes: zipBytes,
      plan: prepared.plan,
    );
  }

  Future<_PreparedExport> _prepareExport(
    ExportOptions options, {
    required bool hasDirtyShaderEditor,
    required bool hasUnsavedConnectionsDraft,
  }) async {
    final prefs = loadStoredPreferences(_storage);
    final wsSettings = loadStoredSettings(_storage);
    final relayStore = loadStoredRelayConnections(_storage);
    final legacyRelay = loadStoredRelayCredentials(_storage);
    final automation =
        AutomationDriverConfig.tryFromJsonString(
          _storage.getItem(ftermAutomationConfigStorageKey),
        ) ??
        AutomationDriverConfig();

    final warnings = <PortabilityWarning>[
      if (hasDirtyShaderEditor)
        const PortabilityWarning(
          code: 'dirty_shader_editor',
          message:
              'An open shader editor has unsaved changes; only saved files '
              'on disk will be exported.',
        ),
      if (hasUnsavedConnectionsDraft)
        const PortabilityWarning(
          code: 'unsaved_connections_draft',
          message:
              'Settings -> Connections has unsaved edits; only saved relay '
              'profiles will be exported.',
        ),
    ];

    final prefProj = projectPreferencesDtoForExport(prefs, options);
    final wsProj = projectWorkspaceSettingsDtoForExport(wsSettings, options);
    final omitted = <OmittedField>[...prefProj.omitted, ...wsProj.omitted];
    final files = <String, Uint8List>{};
    final textPayloads = <String, String>{};

    final wallpaperToken = await _collectWallpaper(
      prefs.backgroundImagePath,
      options: options,
      files: files,
      omitted: omitted,
      warnings: warnings,
    );
    final shaderCollection = await _collectShaders(
      preferences: prefProj.dto,
      workspaceSettings: wsProj.dto,
      wallpaperBundleToken: wallpaperToken,
      files: files,
      textPayloads: textPayloads,
      warnings: warnings,
    );
    final themeCount = await _collectThemes(
      options: options,
      files: files,
      textPayloads: textPayloads,
      omitted: omitted,
    );
    final caCollection = await _collectCaCerts(
      relayStore,
      options: options,
      files: files,
      textPayloads: textPayloads,
      warnings: warnings,
    );

    final relayProj = projectRelayConnectionsForExport(
      relayStore,
      options,
      mapCaPath: (localPath) => caCollection.tokenByLocalPath[localPath.trim()],
    );
    omitted.addAll(relayProj.omitted);

    final settingsPayload = ExportedSettingsPayloadDto(
      preferences: shaderCollection.preferences,
      workspaceSettings: shaderCollection.workspaceSettings,
      relayConnections: relayProj.projected,
    );
    final settingsJson = settingsPayload.toPrettyJsonString();
    files['settings.json'] = Uint8List.fromList(utf8.encode(settingsJson));
    textPayloads['settings.json'] = settingsJson;

    warnings.addAll(scanSuspiciousPatterns(textPayloads));
    final excludedSecrets = collectExcludedSecrets(
      relayConnections: relayStore,
      legacyRelayCredentials: legacyRelay,
      automation: automation,
      options: options,
    );

    final plan = ExportPlan(
      preferenceKeyCount: shaderCollection.preferences.toJson().length,
      workspaceSettingKeyCount: shaderCollection.workspaceSettings
          .toJson()
          .length,
      shaderNames: shaderCollection.shaderNames,
      userThemeCount: themeCount,
      includesWallpaper: wallpaperToken != null,
      relayProfileCount: relayProj.profileCount,
      exportedAuthTokenProfileCount: relayProj.authTokenProfileCount,
      caCertNames: caCollection.certNames,
      omitted: omitted,
      warnings: warnings,
      requiresRestrictedPermissions: options.requiresRestrictedPermissions,
    );

    return _PreparedExport(
      plan: plan,
      files: files,
      textPayloads: textPayloads,
      excludedSecrets: excludedSecrets,
    );
  }

  Future<String?> _collectWallpaper(
    String? backgroundImagePath, {
    required ExportOptions options,
    required Map<String, Uint8List> files,
    required List<OmittedField> omitted,
    required List<PortabilityWarning> warnings,
  }) async {
    if (backgroundImagePath == null || backgroundImagePath.trim().isEmpty) {
      return null;
    }
    if (!options.includeWallpaper) {
      omitted.add(
        const OmittedField(
          key: 'preferences.backgroundImagePath',
          reason: 'Wallpaper image excluded by export option.',
        ),
      );
      return null;
    }
    try {
      final bytes = await _shaderStore.loadWallpaperBytes(backgroundImagePath);
      final rawBase = p.posix.basename(
        backgroundImagePath.trim().replaceAll(r'\', '/'),
      );
      final safeName = _safeWallpaperFilename(rawBase, bytes);
      files['wallpaper/$safeName'] = bytes;
      return '$kBundleWallpaperTokenPrefix$safeName';
    } on Exception catch (error) {
      warnings.add(
        PortabilityWarning(
          code: 'wallpaper_read_failed',
          message: 'Skipped wallpaper: $error',
        ),
      );
      return null;
    }
  }

  Future<
    ({
      ExportedPreferencesDto preferences,
      ExportedWorkspaceSettingsDto workspaceSettings,
      List<String> shaderNames,
    })
  >
  _collectShaders({
    required ExportedPreferencesDto preferences,
    required ExportedWorkspaceSettingsDto workspaceSettings,
    required String? wallpaperBundleToken,
    required Map<String, Uint8List> files,
    required Map<String, String> textPayloads,
    required List<PortabilityWarning> warnings,
  }) async {
    final tokenBySourceRef = <String, String>{};
    final shaByArchiveName = <String, String>{};
    final orderedRefs = <String>[];
    final seenRefs = <String>{};

    final managed = await _shaderStore.listShaderFiles();
    for (final path in managed) {
      if (seenRefs.add(path)) orderedRefs.add(path);
    }

    final probe = rewriteShaderRefsForExportDto(
      preferences: preferences,
      workspaceSettings: workspaceSettings,
      rewriteRef: (raw) => raw,
    );
    for (final ref in probe.referencedCustomRefs) {
      if (seenRefs.add(ref)) orderedRefs.add(ref);
    }

    for (final ref in orderedRefs) {
      await _addSingleShader(
        ref,
        tokenBySourceRef: tokenBySourceRef,
        shaByArchiveName: shaByArchiveName,
        files: files,
        textPayloads: textPayloads,
        warnings: warnings,
      );
    }

    final rewritten = rewriteShaderRefsForExportDto(
      preferences: preferences,
      workspaceSettings: workspaceSettings,
      wallpaperBundleToken: wallpaperBundleToken,
      rewriteRef: (raw) => _resolveShaderToken(raw, tokenBySourceRef),
    );
    final shaderNames = [...shaByArchiveName.keys]..sort();
    return (
      preferences: rewritten.preferences,
      workspaceSettings: rewritten.workspaceSettings,
      shaderNames: shaderNames,
    );
  }

  Future<void> _addSingleShader(
    String ref, {
    required Map<String, String> tokenBySourceRef,
    required Map<String, String> shaByArchiveName,
    required Map<String, Uint8List> files,
    required Map<String, String> textPayloads,
    required List<PortabilityWarning> warnings,
  }) async {
    try {
      final source = await _shaderStore.loadShaderSource(ref);
      final bytes = Uint8List.fromList(utf8.encode(source));
      final leaf = extractShaderLeafName(ref);
      final resolved = resolveNonDestructiveFilename(
        desiredFilename: leaf,
        incomingBytes: bytes,
        existingSha256ByName: shaByArchiveName,
      );
      final archivePath = 'shaders/${resolved.resolvedName}';
      if (!resolved.reusedExisting) {
        files[archivePath] = bytes;
        textPayloads[archivePath] = source;
        shaByArchiveName[resolved.resolvedName] = sha256HexOf(bytes);
      }
      final token = '$kBundleShaderTokenPrefix${resolved.resolvedName}';
      tokenBySourceRef[ref] = token;
      tokenBySourceRef.putIfAbsent(leaf, () => token);
    } on Exception catch (error) {
      warnings.add(
        PortabilityWarning(
          code: 'shader_read_failed',
          message: 'Skipped shader "$ref": $error',
        ),
      );
    }
  }

  String? _resolveShaderToken(
    String raw,
    Map<String, String> tokenBySourceRef,
  ) {
    if (tokenBySourceRef[raw] case final token?) return token;
    if (raw.contains('/') || raw.contains(r'\')) return null;
    try {
      return tokenBySourceRef[extractShaderLeafName(raw)];
    } on FormatException {
      return null;
    }
  }

  Future<int> _collectThemes({
    required ExportOptions options,
    required Map<String, Uint8List> files,
    required Map<String, String> textPayloads,
    required List<OmittedField> omitted,
  }) async {
    final loaded = await _themeStore.loadUserThemes();
    if (loaded.entries.isEmpty) return 0;
    if (!options.includeUserThemes) {
      omitted.add(
        OmittedField(
          key: 'themes',
          reason:
              '${loaded.entries.length} user theme(s) excluded by export option.',
        ),
      );
      return 0;
    }
    final json =
        '${encodeThemeBundleJson(entries: loaded.entries, pretty: true)}\n';
    files['themes/user_themes.json'] = Uint8List.fromList(utf8.encode(json));
    textPayloads['themes/user_themes.json'] = json;
    return loaded.entries.length;
  }

  Future<({Map<String, String> tokenByLocalPath, List<String> certNames})>
  _collectCaCerts(
    RelayConnectionsStore relayStore, {
    required ExportOptions options,
    required Map<String, Uint8List> files,
    required Map<String, String> textPayloads,
    required List<PortabilityWarning> warnings,
  }) async {
    if (!options.includeRelayEndpoints || !options.includePrivateCaCerts) {
      return (
        tokenByLocalPath: const <String, String>{},
        certNames: const <String>[],
      );
    }
    final tokenByLocalPath = <String, String>{};
    final shaByName = <String, String>{};
    final nameBySha = <String, String>{};

    for (final profile in relayStore.connections) {
      final caPath = profile.tlsCaPath.trim();
      if (caPath.isEmpty || tokenByLocalPath.containsKey(caPath)) continue;
      final Uint8List normalizedPem;
      try {
        final rawBytes = await _tlsCaStore.readCaFileBytes(caPath);
        normalizedPem = validatePublicCaPemBytes(rawBytes, label: caPath);
      } on PortabilitySecurityException {
        rethrow;
      } on Exception catch (error) {
        warnings.add(
          PortabilityWarning(
            code: 'ca_cert_read_failed',
            message: 'Skipped CA certificate for "${profile.name}": $error',
          ),
        );
        continue;
      }
      final digest = sha256HexOf(normalizedPem);
      if (nameBySha[digest] case final existingName?) {
        tokenByLocalPath[caPath] = '$kBundleCertTokenPrefix$existingName';
        continue;
      }
      final desired = _safePemFilename(caPath, profile.id.value);
      final resolved = resolveNonDestructiveFilename(
        desiredFilename: desired,
        incomingBytes: normalizedPem,
        existingSha256ByName: shaByName,
      );
      final archivePath = 'certs/${resolved.resolvedName}';
      files[archivePath] = normalizedPem;
      textPayloads[archivePath] = utf8.decode(normalizedPem);
      shaByName[resolved.resolvedName] = digest;
      nameBySha[digest] = resolved.resolvedName;
      tokenByLocalPath[caPath] =
          '$kBundleCertTokenPrefix${resolved.resolvedName}';
    }

    final certNames = [...shaByName.keys]..sort();
    return (tokenByLocalPath: tokenByLocalPath, certNames: certNames);
  }

  static String _safeWallpaperFilename(String rawBase, Uint8List bytes) {
    try {
      final safe = validateSafeChildFilename(rawBase);
      final ext = p.posix.extension(safe).toLowerCase();
      if (ext == '.png' || ext == '.jpg' || ext == '.jpeg' || ext == '.webp') {
        return safe;
      }
    } on FormatException {
      // Fall through to magic-byte inferred filename.
    }
    final ext = bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8
        ? '.jpg'
        : (bytes.length >= 12 && bytes[0] == 0x52 && bytes[8] == 0x57
              ? '.webp'
              : '.png');
    return 'wallpaper$ext';
  }

  static String _safePemFilename(String rawPath, String fallbackProfileId) {
    final base = p.posix.basename(rawPath.trim().replaceAll(r'\', '/'));
    try {
      final safe = validateSafeChildFilename(base);
      if (p.posix.extension(safe).toLowerCase() == '.pem') return safe;
    } on FormatException {
      // Fall through to profile-derived name.
    }
    final sanitizedId = fallbackProfileId.replaceAll(
      RegExp(r'[^A-Za-z0-9_-]'),
      '_',
    );
    return '${sanitizedId.isEmpty ? 'relay' : sanitizedId}_ca.pem';
  }

  static String _formatDateStamp(DateTime utc) {
    final y = utc.year.toString().padLeft(4, '0');
    final m = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    return '$y$m$d';
  }
}

final class _PreparedExport {
  final ExportPlan plan;
  final Map<String, Uint8List> files;
  final Map<String, String> textPayloads;
  final List<String> excludedSecrets;

  const _PreparedExport({
    required this.plan,
    required this.files,
    required this.textPayloads,
    required this.excludedSecrets,
  });
}
