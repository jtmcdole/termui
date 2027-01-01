import 'dart:convert';

import 'package:termui/termui.dart' show ShaderAnimationMode;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_flutter/termui_flutter.dart'
    show ShaderBackendKind, ShaderFrameBudget, ShaderFrameBudgetUnlimited;

import '../fonts/system_font_models.dart';
import '../input/key_chord.dart';
import '../settings_storage.dart';
import '../themes/theme_catalog_models.dart';
import '../workspace/relay_connection_dto.dart';
import '../workspace/relay_connection_models.dart';
import '../workspace/tab_color_palette.dart';
import '../workspace/tab_shader_rules.dart';
import 'exported_settings_dto.dart';
import 'portability_models.dart';

/// Closed allowlist mapping every JSON key of [FtermPreferences] to its
/// [FieldClass]. Used for audit reporting, completeness tests, and key
/// classification of [ExportedPreferencesDto].
const Map<String, FieldClass> preferenceFieldClasses = <String, FieldClass>{
  'audioMuted': .portable,
  'audioVolume': .portable,
  'autoHideSingleTab': .portable,
  'macosOptionAsAlt': .portable,
  'fontSize': .portable,
  'fontFamily': .portable,
  'fontSource': .portable,
  'shellExecutable': .machineLocal,
  'shellArguments': .machineLocal,
  'loginShell': .machineLocal,
  'updateCheckMode': .portable,
  'includePrereleases': .portable,
  'lastUpdateCheckUtc': .internal,
  'skippedUpdateVersion': .internal,
  'lastSeenWhatsNewVersion': .internal,
  'lastReleaseTagEtag': .internal,
  'cachedReleaseTags': .internal,
  'backgroundImagePath': .pathRef,
  'backgroundShaderPaths': .pathRef,
  'foregroundShaderPaths': .pathRef,
  'shaderAnimationMode': .portable,
  'shaderBackendOverride': .machineLocal,
  'customShaderProfileJson': .pathRef,
  'shaderFrameBudgets': .pathRef,
  'showPerfHud': .portable,
  'gpuDriverPreference': .machineLocal,
  'maxShaderFps': .portable,
  'localCliShaderPolicy': .securityPosture,
  'remoteCliShaderPolicy': .securityPosture,
  'cliFullPaneShaderMode': .portable,
  'trustedCliShaderHashes': .internal,
  'metaKeyMode': .portable,
  'passthroughShortcuts': .portable,
  'kittyTempFileMedium': .securityPosture,
  'kittyFileMedium': .securityPosture,
  'kittySharedMemoryMedium': .securityPosture,
  'kittyGpuCacheImages': .portable,
  'kittyGpuCacheMiB': .portable,
  'ptyReadBufferKiB': .portable,
  'scrollbackLines': .portable,
  'localClipboardWrite': .securityPosture,
  'localClipboardRead': .securityPosture,
  'windowStartupPolicy': .machineLocal,
  'linuxWindowDecorationMode': .machineLocal,
  'windowsWindowDecorationMode': .machineLocal,
  'lastWindowGeometry': .machineLocal,
  'customWindowGeometry': .machineLocal,
  'tabColorPalette': .portable,
  'tabColorOpacity': .portable,
  'tabAutoColorRules': .portable,
  'tabAutoColorMode': .portable,
  'tabAutoShaderRules': .pathRef,
  'tabAutoShaderMode': .portable,
  'cachedDarkTheme': .portable,
  'cachedLightTheme': .portable,
  'themeSortMode': .portable,
};

/// Closed allowlist mapping every JSON key of [CastWorkspaceSettings] to its
/// [FieldClass].
const Map<String, FieldClass> workspaceSettingsFieldClasses =
    <String, FieldClass>{
      'dockPosition': .portable,
      'copyOnSelect': .portable,
      'debugOverlayEnabled': .portable,
      'f12ShortcutsEnabled': .portable,
      'themeSettings': .pathRef,
      'osc52Policy': .securityPosture,
    };

/// Preference keys read by native desktop runners prior to Dart boot, requiring
/// an application restart when changed on import.
const Set<String> nativeBootRestartKeys = <String>{
  'gpuDriverPreference',
  'linuxWindowDecorationMode',
  'windowStartupPolicy',
  'customWindowGeometry',
  'lastWindowGeometry',
};

/// Projects [preferences] into an [ExportedPreferencesDto] and records omitted
/// categories for the export audit plan.
({ExportedPreferencesDto dto, List<OmittedField> omitted})
projectPreferencesDtoForExport(
  FtermPreferences preferences,
  ExportOptions options,
) {
  final omitted = <OmittedField>[
    if (!options.includeMachineLocal)
      const OmittedField(
        key: 'preferences.machineLocal',
        reason: 'Machine-local settings excluded by export option.',
      ),
    if (!options.includeSecurityPosture)
      const OmittedField(
        key: 'preferences.securityPosture',
        reason: 'Security-posture settings excluded by export option.',
      ),
    if (preferences.trustedCliShaderHashes.isNotEmpty)
      const OmittedField(
        key: 'preferences.trustedCliShaderHashes',
        reason: 'Host-internal trust cache is never exportable.',
      ),
  ];
  return (
    dto: ExportedPreferencesDto.fromDomain(preferences, options),
    omitted: omitted,
  );
}

/// Projects [settings] into an [ExportedWorkspaceSettingsDto] and records
/// omitted categories for the export audit plan.
({ExportedWorkspaceSettingsDto dto, List<OmittedField> omitted})
projectWorkspaceSettingsDtoForExport(
  CastWorkspaceSettings settings,
  ExportOptions options,
) => (
  dto: ExportedWorkspaceSettingsDto.fromDomain(settings, options),
  omitted: <OmittedField>[
    if (!options.includeSecurityPosture)
      const OmittedField(
        key: 'workspaceSettings.osc52Policy',
        reason: 'Security-posture setting excluded by export option.',
      ),
  ],
);

/// Strips `?query`, `#fragment`, and `userInfo` from a relay server URL.
String scrubRelayServerUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return '';
  final parsed = Uri.tryParse(trimmed);
  if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
    return trimmed;
  }
  return Uri(
    scheme: parsed.scheme,
    host: parsed.host,
    port: parsed.hasPort ? parsed.port : null,
    path: parsed.path,
  ).toString();
}

/// Returns `true` when [rawUrl] shares the same `scheme`, `host`, and `port`
/// as [origin].
bool isSameOriginRelayUrl(String rawUrl, Uri origin) {
  final parsed = Uri.tryParse(rawUrl.trim());
  if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) return false;
  return parsed.scheme.toLowerCase() == origin.scheme.toLowerCase() &&
      parsed.host.toLowerCase() == origin.host.toLowerCase() &&
      parsed.port == origin.port;
}

/// Projects [store] (`v2` multi-relay connections) into a typed
/// [RelayConnectionsStoreDto] for export according to [options].
///
/// Always strips `iap.keyFilePath`, `iap.gcloudEnvironment`, and URL
/// query/fragment components.
({
  RelayConnectionsStoreDto? projected,
  int profileCount,
  int authTokenProfileCount,
  List<OmittedField> omitted,
})
projectRelayConnectionsForExport(
  RelayConnectionsStore store,
  ExportOptions options, {
  String? Function(String localCaPath)? mapCaPath,
}) {
  if (store.connections.isEmpty) {
    return (
      projected: null,
      profileCount: 0,
      authTokenProfileCount: 0,
      omitted: const <OmittedField>[],
    );
  }
  if (!options.includeRelayEndpoints) {
    return (
      projected: null,
      profileCount: 0,
      authTokenProfileCount: 0,
      omitted: const <OmittedField>[
        OmittedField(
          key: 'relayConnections',
          reason: 'Relay endpoints excluded by export option.',
        ),
      ],
    );
  }

  final omitted = <OmittedField>[];
  final exportedDtos = <RelayConnectionProfileDto>[];
  var authTokenProfiles = 0;

  for (final profile in store.connections) {
    final result = _projectRelayProfile(
      profile,
      options: options,
      mapCaPath: mapCaPath,
      omitted: omitted,
    );
    if (result.exportedTokens) authTokenProfiles += 1;
    exportedDtos.add(result.dto);
  }

  final dtoStore = RelayConnectionsStoreDto(
    schemaVersion: RelayConnectionsStore.schemaVersion,
    defaultShareConnectionId: store.defaultShareConnectionId?.value,
    connections: exportedDtos,
  );
  return (
    projected: dtoStore,
    profileCount: exportedDtos.length,
    authTokenProfileCount: authTokenProfiles,
    omitted: omitted,
  );
}

({RelayConnectionProfileDto dto, bool exportedTokens}) _projectRelayProfile(
  RelayConnectionProfile profile, {
  required ExportOptions options,
  required String? Function(String localCaPath)? mapCaPath,
  required List<OmittedField> omitted,
}) {
  final prefix = 'relayConnections.${profile.id.value}';
  final hasTokens =
      profile.clientToken.isNotEmpty || profile.casterToken.isNotEmpty;
  if (hasTokens && !options.includeAuthTokens) {
    omitted.add(
      OmittedField(
        key: '$prefix.tokens',
        reason: 'Relay bearer tokens excluded by safety switch.',
      ),
    );
  }
  final projectedIap = _projectRelayIap(
    profile.iap,
    prefix: prefix,
    options: options,
    omitted: omitted,
  );
  final mappedCa = _projectRelayCaPath(
    profile.tlsCaPath,
    prefix: prefix,
    options: options,
    mapCaPath: mapCaPath,
    omitted: omitted,
  );

  return (
    dto: RelayConnectionProfileDto(
      id: profile.id.value,
      name: profile.name,
      emoji: (profile.emoji?.isNotEmpty ?? false) ? profile.emoji : null,
      serverUrl: scrubRelayServerUrl(profile.serverUrl),
      clientToken: options.includeAuthTokens ? profile.clientToken : '',
      casterToken: options.includeAuthTokens ? profile.casterToken : '',
      iap: projectedIap,
      tlsCaPath: mappedCa,
      autoConnect: profile.autoConnect,
    ),
    exportedTokens: hasTokens && options.includeAuthTokens,
  );
}

RelayIapConfigDto? _projectRelayIap(
  RelayIapConfig iap, {
  required String prefix,
  required ExportOptions options,
  required List<OmittedField> omitted,
}) {
  if (iap.keyFilePath.isNotEmpty) {
    omitted.add(
      OmittedField(
        key: '$prefix.iap.keyFilePath',
        reason: 'Private service account key path is never exportable.',
      ),
    );
  }
  if (iap.gcloudEnvironment.isNotEmpty) {
    omitted.add(
      OmittedField(
        key: '$prefix.iap.gcloudEnvironment',
        reason: 'gcloud environment overrides are never exportable.',
      ),
    );
  }
  final gcloudPath = options.includeMachineLocal ? iap.gcloudPath : '';
  if (iap.gcloudPath.isNotEmpty && !options.includeMachineLocal) {
    omitted.add(
      OmittedField(
        key: '$prefix.iap.gcloudPath',
        reason: 'Machine-local executable path excluded by export option.',
      ),
    );
  }
  if (iap.serviceAccount.isEmpty && gcloudPath.isEmpty) return null;
  return RelayIapConfigDto(
    serviceAccount: iap.serviceAccount,
    gcloudPath: gcloudPath,
  );
}

String _projectRelayCaPath(
  String tlsCaPath, {
  required String prefix,
  required ExportOptions options,
  required String? Function(String localCaPath)? mapCaPath,
  required List<OmittedField> omitted,
}) {
  if (tlsCaPath.isEmpty) return '';
  if (!options.includePrivateCaCerts) {
    omitted.add(
      OmittedField(
        key: '$prefix.tlsCaPath',
        reason: 'Private CA certificate excluded by safety switch.',
      ),
    );
    return '';
  }
  return mapCaPath?.call(tlsCaPath) ?? '';
}

/// Merges a typed [ExportedPreferencesDto] onto Machine B's [existing]
/// [FtermPreferences], always preserving host release metadata and
/// `trustedCliShaderHashes`, preserving host shader chains when
/// `options.applyShaders` is `false`, and gating `"unlimited"` frame-budget
/// overrides behind [approvedUnlimitedShaders].
({FtermPreferences merged, List<String> restartKeysChanged})
mergeImportedPreferencesDto({
  required FtermPreferences existing,
  required ExportedPreferencesDto imported,
  required ImportOptions options,
  Set<String>? approvedUnlimitedShaders,
}) {
  final nextPortable = _mergePortablePreferences(existing, imported);
  final nextAssets = _mergeAssetPreferences(
    existing: existing,
    base: nextPortable,
    imported: imported,
    options: options,
    approvedUnlimitedShaders: approvedUnlimitedShaders,
  );
  final nextLocal = options.applyMachineLocal
      ? _mergeMachineLocalPreferences(nextAssets, imported)
      : nextAssets;
  final nextFinal = options.applySecurityPosture
      ? _mergeSecurityPosturePreferences(nextLocal, imported)
      : nextLocal;

  final restartKeysChanged = _detectRestartKeysChanged(existing, nextFinal);
  return (merged: nextFinal, restartKeysChanged: restartKeysChanged);
}

FtermPreferences _mergePortablePreferences(
  FtermPreferences existing,
  ExportedPreferencesDto dto,
) {
  final parsedShortcuts = dto.passthroughShortcuts != null
      ? KeyChord.parseAll(dto.passthroughShortcuts!).chords
      : existing.passthroughShortcuts;
  final parsedUpdateMode = dto.updateCheckMode != null
      ? (dto.updateCheckMode == 'daily'
            ? UpdateCheckMode.daily
            : UpdateCheckMode.manual)
      : existing.updateCheckMode;
  final parsedPalette = dto.tabColorPalette != null
      ? TabColorPalette.fromJson(dto.tabColorPalette)
      : existing.tabColorPalette;
  final parsedColorRules = dto.tabAutoColorRules != null
      ? TabAutoColorRules.fromJson(dto.tabAutoColorRules)
      : existing.tabAutoColorRules;

  return existing.copyWith(
    audioMuted: dto.audioMuted,
    audioVolume: dto.audioVolume,
    autoHideSingleTab: dto.autoHideSingleTab,
    macosOptionAsAlt: dto.macosOptionAsAlt,
    fontSize: dto.fontSize,
    fontFamily: dto.fontFamily,
    fontSource: _resolveImportedFontSource(dto),
    updateCheckMode: parsedUpdateMode,
    includePrereleases: dto.includePrereleases,
    shaderAnimationMode: dto.shaderAnimationMode != null
        ? ShaderAnimationMode.fromWireName(dto.shaderAnimationMode)
        : null,
    showPerfHud: dto.showPerfHud,
    maxShaderFps: dto.maxShaderFps,
    cliFullPaneShaderMode: dto.cliFullPaneShaderMode != null
        ? CliFullPaneShaderMode.fromWireName(dto.cliFullPaneShaderMode)
        : null,
    metaKeyMode: dto.metaKeyMode != null
        ? FtermMetaKeyMode.fromWireName(dto.metaKeyMode)
        : null,
    passthroughShortcuts: parsedShortcuts,
    kittyGpuCacheImages: dto.kittyGpuCacheImages,
    kittyGpuCacheMiB: dto.kittyGpuCacheMiB,
    ptyReadBufferKiB: dto.ptyReadBufferKiB,
    scrollbackLines: dto.scrollbackLines,
    tabColorPalette: parsedPalette,
    tabColorOpacity: dto.tabColorOpacity,
    tabAutoColorRules: parsedColorRules,
    tabAutoColorMode: dto.tabAutoColorMode != null
        ? TabAutoColorMode.fromWireName(dto.tabAutoColorMode)
        : null,
    tabAutoShaderMode: dto.tabAutoShaderMode != null
        ? TabAutoMatchMode.fromWireName(dto.tabAutoShaderMode)
        : null,
    cachedDarkTheme: dto.cachedDarkTheme != null
        ? tryDecodeTerminalColorThemeJson(dto.cachedDarkTheme)
        : null,
    cachedLightTheme: dto.cachedLightTheme != null
        ? tryDecodeTerminalColorThemeJson(dto.cachedLightTheme)
        : null,
    themeSortMode: dto.themeSortMode != null
        ? ThemeSortMode.fromWireName(dto.themeSortMode)
        : null,
  );
}

FtermFontSource? _resolveImportedFontSource(ExportedPreferencesDto dto) {
  if (dto.fontSource case final source?) {
    return FtermFontSource.fromWireName(source);
  }
  return dto.fontFamily != null ? FtermFontSource.bundled : null;
}

FtermPreferences _mergeAssetPreferences({
  required FtermPreferences existing,
  required FtermPreferences base,
  required ExportedPreferencesDto imported,
  required ImportOptions options,
  required Set<String>? approvedUnlimitedShaders,
}) {
  final nextWallpaper =
      options.applyWallpaper && imported.backgroundImagePath != null
      ? imported.backgroundImagePath
      : existing.backgroundImagePath;
  if (!options.applyShaders) {
    return base.copyWith(backgroundImagePath: nextWallpaper);
  }
  final parsedBudgets = _parseImportedBudgets(
    imported.shaderFrameBudgets,
    existing: existing.shaderFrameBudgets,
    approvedUnlimitedShaders: approvedUnlimitedShaders,
  );
  final parsedRules = imported.tabAutoShaderRules != null
      ? TabAutoShaderRules.fromRules(<TabAutoShaderRule>[
          for (final rule in imported.tabAutoShaderRules!) rule.toDomain(),
        ])
      : existing.tabAutoShaderRules;
  return base.copyWith(
    backgroundImagePath: nextWallpaper,
    backgroundShaderPaths:
        imported.backgroundShaderPaths ?? existing.backgroundShaderPaths,
    foregroundShaderPaths:
        imported.foregroundShaderPaths ?? existing.foregroundShaderPaths,
    customShaderProfileJson: imported.customShaderProfileJson,
    clearCustomShaderProfileJson:
        imported.customShaderProfileJson == null &&
        imported.backgroundShaderPaths != null,
    shaderFrameBudgets: parsedBudgets,
    tabAutoShaderRules: parsedRules,
  );
}

Map<String, ShaderFrameBudget> _parseImportedBudgets(
  Map<String, String>? raw, {
  required Map<String, ShaderFrameBudget> existing,
  required Set<String>? approvedUnlimitedShaders,
}) {
  if (raw == null) return existing;
  final out = <String, ShaderFrameBudget>{};
  for (final MapEntry(:key, :value) in raw.entries) {
    final parsed = ShaderFrameBudget.tryParseWireValue(value);
    if (parsed == null) continue;
    if (parsed is ShaderFrameBudgetUnlimited &&
        existing[key] is! ShaderFrameBudgetUnlimited &&
        approvedUnlimitedShaders != null &&
        !_isUnlimitedApproved(key, approvedUnlimitedShaders)) {
      continue;
    }
    out[key] = parsed;
  }
  return out;
}

bool _isUnlimitedApproved(String key, Set<String> approved) {
  final lowerKey = key.toLowerCase();
  final normalized = key.replaceAll(r'\', '/');
  final slash = normalized.lastIndexOf('/');
  final lowerLeaf = (slash >= 0 ? normalized.substring(slash + 1) : normalized)
      .toLowerCase();
  for (final item in approved) {
    final lowerItem = item.toLowerCase();
    if (lowerItem == lowerKey || lowerItem == lowerLeaf) return true;
  }
  return false;
}

FtermPreferences _mergeMachineLocalPreferences(
  FtermPreferences base,
  ExportedPreferencesDto dto,
) => base.copyWith(
  shellExecutable: dto.shellExecutable,
  shellArguments: dto.shellArguments,
  loginShell: dto.loginShell,
  shaderBackendOverride: dto.shaderBackendOverride != null
      ? ShaderBackendKind.tryFromWireName(dto.shaderBackendOverride)
      : null,
  gpuDriverPreference: dto.gpuDriverPreference != null
      ? GpuDriverPreference.fromWireName(dto.gpuDriverPreference)
      : null,
  windowStartupPolicy: dto.windowStartupPolicy != null
      ? WindowStartupPolicy.fromWireName(dto.windowStartupPolicy)
      : null,
  linuxWindowDecorationMode: dto.linuxWindowDecorationMode != null
      ? LinuxWindowDecorationMode.fromWireName(dto.linuxWindowDecorationMode)
      : null,
  windowsWindowDecorationMode: dto.windowsWindowDecorationMode != null
      ? WindowsWindowDecorationMode.fromWireName(
          dto.windowsWindowDecorationMode,
        )
      : null,
  lastWindowGeometry: dto.lastWindowGeometry?.toDomain(),
  customWindowGeometry: dto.customWindowGeometry?.toDomain(),
);

FtermPreferences _mergeSecurityPosturePreferences(
  FtermPreferences base,
  ExportedPreferencesDto dto,
) => base.copyWith(
  localCliShaderPolicy: dto.localCliShaderPolicy != null
      ? CliShaderPolicy.fromWireName(
          dto.localCliShaderPolicy,
          fallback: base.localCliShaderPolicy,
        )
      : null,
  remoteCliShaderPolicy: dto.remoteCliShaderPolicy != null
      ? CliShaderPolicy.fromWireName(
          dto.remoteCliShaderPolicy,
          fallback: base.remoteCliShaderPolicy,
        )
      : null,
  kittyTempFileMedium: dto.kittyTempFileMedium,
  kittyFileMedium: dto.kittyFileMedium,
  kittySharedMemoryMedium: dto.kittySharedMemoryMedium,
  localClipboardWrite: dto.localClipboardWrite,
  localClipboardRead: dto.localClipboardRead,
);

List<String> _detectRestartKeysChanged(
  FtermPreferences before,
  FtermPreferences after,
) => <String>[
  if (before.gpuDriverPreference != after.gpuDriverPreference)
    'gpuDriverPreference',
  if (before.linuxWindowDecorationMode != after.linuxWindowDecorationMode)
    'linuxWindowDecorationMode',
  if (before.windowStartupPolicy != after.windowStartupPolicy)
    'windowStartupPolicy',
  if (before.customWindowGeometry != after.customWindowGeometry)
    'customWindowGeometry',
  if (before.lastWindowGeometry != after.lastWindowGeometry)
    'lastWindowGeometry',
];

/// Detects relay profile ID conflicts between Machine B's [existing] store and
/// an incoming [importedStore] before any commit happens.
List<RelayProfileConflict> detectRelayProfileConflicts({
  required RelayConnectionsStore existing,
  required RelayConnectionsStore importedStore,
  Uri? webSameOriginFilter,
}) {
  final existingById = <RelayConnectionId, RelayConnectionProfile>{
    for (final p in existing.connections) p.id: p,
  };
  final conflicts = <RelayProfileConflict>[];
  for (final incoming in importedStore.connections) {
    if (webSameOriginFilter != null &&
        !isSameOriginRelayUrl(incoming.serverUrl, webSameOriginFilter)) {
      continue;
    }
    final prior = existingById[incoming.id];
    if (prior == null) continue;
    final localUrl = scrubRelayServerUrl(prior.serverUrl);
    final incomingUrl = scrubRelayServerUrl(incoming.serverUrl);
    final urlChanged = localUrl != incomingUrl;
    final differs =
        urlChanged ||
        prior.name != incoming.name ||
        prior.autoConnect != incoming.autoConnect ||
        prior.iap.serviceAccount != incoming.iap.serviceAccount;
    if (!differs) continue;
    conflicts.add(
      RelayProfileConflict(
        profileId: incoming.id.value,
        localName: prior.name,
        incomingName: incoming.name,
        localServerUrl: localUrl,
        incomingServerUrl: incomingUrl,
        urlChanged: urlChanged,
        localHasTokens:
            prior.clientToken.isNotEmpty || prior.casterToken.isNotEmpty,
        incomingAutoConnect: incoming.autoConnect,
        defaultResolution: urlChanged ? .keepBoth : .replace,
      ),
    );
  }
  return List<RelayProfileConflict>.unmodifiable(conflicts);
}

/// Merges imported `v2` [importedStore] profiles into Machine B's [existing]
/// store while preventing credential hijacking across URL changes (`C1`),
/// supporting Option C (`RelayConflictResolution.keepBoth`), and filtering
/// non-same-origin relays on Web (`M8`).
({RelayConnectionsStore merged, int importedCount})
mergeImportedRelayConnections({
  required RelayConnectionsStore existing,
  required RelayConnectionsStore importedStore,
  required ImportOptions options,
  required bool bundleIncludedAuthTokens,
  required bool bundleIncludedCaCerts,
  Map<String, RelayConflictResolution> conflictResolutions =
      const <String, RelayConflictResolution>{},
  Uri? webSameOriginFilter,
}) {
  if (!options.applyRelayConnections || importedStore.connections.isEmpty) {
    return (merged: existing, importedCount: 0);
  }

  final byId = <RelayConnectionId, RelayConnectionProfile>{
    for (final profile in existing.connections) profile.id: profile,
  };
  final orderedIds = <RelayConnectionId>[
    for (final profile in existing.connections) profile.id,
  ];

  var importedCount = 0;
  for (final incoming in importedStore.connections) {
    if (webSameOriginFilter != null &&
        !isSameOriginRelayUrl(incoming.serverUrl, webSameOriginFilter)) {
      continue;
    }
    final prior = byId[incoming.id];
    final applied = _applySingleRelayImport(
      prior: prior,
      incoming: incoming,
      byId: byId,
      orderedIds: orderedIds,
      options: options,
      bundleIncludedAuthTokens: bundleIncludedAuthTokens,
      bundleIncludedCaCerts: bundleIncludedCaCerts,
      resolution: conflictResolutions[incoming.id.value],
    );
    if (applied) importedCount += 1;
  }

  final nextConnections = <RelayConnectionProfile>[
    for (final id in orderedIds) ?byId[id],
  ];
  final nextDefaultShare =
      existing.defaultShareConnectionId ??
      (importedStore.defaultShareConnectionId != null &&
              byId.containsKey(importedStore.defaultShareConnectionId)
          ? importedStore.defaultShareConnectionId
          : null);

  return (
    merged: RelayConnectionsStore(
      connections: List<RelayConnectionProfile>.unmodifiable(nextConnections),
      defaultShareConnectionId: nextDefaultShare,
    ),
    importedCount: importedCount,
  );
}

bool _applySingleRelayImport({
  required RelayConnectionProfile? prior,
  required RelayConnectionProfile incoming,
  required Map<RelayConnectionId, RelayConnectionProfile> byId,
  required List<RelayConnectionId> orderedIds,
  required ImportOptions options,
  required bool bundleIncludedAuthTokens,
  required bool bundleIncludedCaCerts,
  required RelayConflictResolution? resolution,
}) {
  if (prior == null) {
    if (orderedIds.length >= RelayConnectionsStore.maxDecodedConnections) {
      return false;
    }
    final profile = _mergeSingleRelayProfile(
      prior: null,
      incoming: incoming,
      options: options,
      bundleIncludedAuthTokens: bundleIncludedAuthTokens,
      bundleIncludedCaCerts: bundleIncludedCaCerts,
    );
    orderedIds.add(profile.id);
    byId[profile.id] = profile;
    return true;
  }

  final sameEndpoint =
      scrubRelayServerUrl(prior.serverUrl) ==
      scrubRelayServerUrl(incoming.serverUrl);
  final effectiveResolution =
      resolution ?? (sameEndpoint ? .replace : .keepBoth);

  switch (effectiveResolution) {
    case .keepLocal:
      return false;
    case .keepBoth:
      if (orderedIds.length >= RelayConnectionsStore.maxDecodedConnections) {
        return false;
      }
      final copyId = _allocateImportedCopyId(incoming.id.value, byId);
      final copyName = incoming.name.isEmpty
          ? 'Imported'
          : '${incoming.name} (imported)';
      final copyProfile = _mergeSingleRelayProfile(
        prior: null,
        incoming: incoming.copyWith(
          id: copyId,
          name: copyName,
          autoConnect: false,
        ),
        options: options,
        bundleIncludedAuthTokens: bundleIncludedAuthTokens,
        bundleIncludedCaCerts: bundleIncludedCaCerts,
      );
      orderedIds.add(copyId);
      byId[copyId] = copyProfile;
      return true;
    case .replace:
      byId[incoming.id] = _mergeSingleRelayProfile(
        prior: prior,
        incoming: incoming,
        options: options,
        bundleIncludedAuthTokens: bundleIncludedAuthTokens,
        bundleIncludedCaCerts: bundleIncludedCaCerts,
      );
      return true;
  }
}

RelayConnectionId _allocateImportedCopyId(
  String baseId,
  Map<RelayConnectionId, RelayConnectionProfile> existing,
) {
  final first = RelayConnectionId('$baseId-imported');
  if (!existing.containsKey(first)) return first;
  for (var i = 2; i <= 999; i++) {
    final candidate = RelayConnectionId('$baseId-imported-$i');
    if (!existing.containsKey(candidate)) return candidate;
  }
  return RelayConnectionId('$baseId-imported-${existing.length + 1}');
}

RelayConnectionProfile _mergeSingleRelayProfile({
  required RelayConnectionProfile? prior,
  required RelayConnectionProfile incoming,
  required ImportOptions options,
  required bool bundleIncludedAuthTokens,
  required bool bundleIncludedCaCerts,
}) {
  final nextServerUrl = scrubRelayServerUrl(incoming.serverUrl);
  final sameEndpoint =
      prior != null && scrubRelayServerUrl(prior.serverUrl) == nextServerUrl;
  final useTokens = options.applyAuthTokens && bundleIncludedAuthTokens;
  final useCa = options.applyPrivateCaCerts && bundleIncludedCaCerts;
  final nextClientToken = useTokens
      ? incoming.clientToken
      : (sameEndpoint ? prior.clientToken : '');
  final nextCasterToken = useTokens
      ? incoming.casterToken
      : (sameEndpoint ? prior.casterToken : '');
  final nextTlsCaPath = useCa
      ? incoming.tlsCaPath
      : (sameEndpoint ? prior.tlsCaPath : '');
  final nextGcloudPath = options.applyMachineLocal
      ? incoming.iap.gcloudPath
      : (sameEndpoint ? prior.iap.gcloudPath : '');

  final nextIap = RelayIapConfig(
    serviceAccount: incoming.iap.serviceAccount,
    keyFilePath: sameEndpoint ? prior.iap.keyFilePath : '',
    gcloudPath: nextGcloudPath,
    gcloudEnvironment: sameEndpoint
        ? prior.iap.gcloudEnvironment
        : const <String, String>{},
  ).normalized();

  return RelayConnectionProfile(
    id: incoming.id,
    name: incoming.name,
    emoji: incoming.emoji,
    serverUrl: nextServerUrl,
    clientToken: nextClientToken,
    casterToken: nextCasterToken,
    iap: nextIap,
    tlsCaPath: nextTlsCaPath,
    autoConnect: sameEndpoint
        ? incoming.autoConnect
        : (useTokens && incoming.autoConnect),
  ).normalized();
}

/// Lists classified keys present in [rawMap] matching [targetClass].
List<String> keysWithFieldClass(
  Map<String, Object?> rawMap,
  Map<String, FieldClass> classification,
  FieldClass targetClass,
) => <String>[
  for (final key in rawMap.keys)
    if (classification[key] == targetClass) key,
];

/// Converts [preferences] to a decoded JSON map for key inspection tests.
Map<String, Object?> preferencesToJsonMap(FtermPreferences preferences) =>
    _decodeObjectMap(preferences.toJsonString());

/// Converts [settings] to a decoded JSON map for key inspection tests.
Map<String, Object?> workspaceSettingsToJsonMap(
  CastWorkspaceSettings settings,
) => _decodeObjectMap(settings.toJsonString());

Map<String, Object?> _decodeObjectMap(String rawJson) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! Map<Object?, Object?>) return <String, Object?>{};
  return <String, Object?>{
    for (final MapEntry(:key, :value) in decoded.entries)
      if (key is String) key: value,
  };
}
