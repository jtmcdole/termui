// GENERATED CODE - DO NOT MODIFY BY HAND

// ignore_for_file: strict_raw_type

part of 'exported_settings_dto.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ExportedSettingsPayloadDto _$ExportedSettingsPayloadDtoFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('ExportedSettingsPayloadDto', json, ($checkedConvert) {
  final val = ExportedSettingsPayloadDto(
    preferences: $checkedConvert(
      'preferences',
      (v) => v == null
          ? const ExportedPreferencesDto()
          : ExportedPreferencesDto.fromJson(v as Map<String, dynamic>),
    ),
    workspaceSettings: $checkedConvert(
      'workspaceSettings',
      (v) => v == null
          ? const ExportedWorkspaceSettingsDto()
          : ExportedWorkspaceSettingsDto.fromJson(v as Map<String, dynamic>),
    ),
    relayConnections: $checkedConvert(
      'relayConnections',
      (v) => v == null
          ? null
          : RelayConnectionsStoreDto.fromJson(v as Map<String, dynamic>),
    ),
  );
  return val;
});

Map<String, dynamic> _$ExportedSettingsPayloadDtoToJson(
  ExportedSettingsPayloadDto instance,
) => <String, dynamic>{
  'preferences': instance.preferences.toJson(),
  'workspaceSettings': instance.workspaceSettings.toJson(),
  'relayConnections': ?instance.relayConnections?.toJson(),
};

ExportedTabShaderSpecDto _$ExportedTabShaderSpecDtoFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('ExportedTabShaderSpecDto', json, ($checkedConvert) {
  final val = ExportedTabShaderSpecDto(
    backgroundChain: $checkedConvert(
      'backgroundChain',
      (v) =>
          (v as List<dynamic>?)?.map((e) => e as String).toList() ??
          const <String>[],
    ),
    foregroundChain: $checkedConvert(
      'foregroundChain',
      (v) =>
          (v as List<dynamic>?)?.map((e) => e as String).toList() ??
          const <String>[],
    ),
    backgroundOpacity: $checkedConvert(
      'backgroundOpacity',
      (v) => (v as num?)?.toDouble(),
    ),
  );
  return val;
});

Map<String, dynamic> _$ExportedTabShaderSpecDtoToJson(
  ExportedTabShaderSpecDto instance,
) => <String, dynamic>{
  'backgroundChain': instance.backgroundChain,
  'foregroundChain': instance.foregroundChain,
  'backgroundOpacity': ?instance.backgroundOpacity,
};

ExportedTabAutoShaderRuleDto _$ExportedTabAutoShaderRuleDtoFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('ExportedTabAutoShaderRuleDto', json, ($checkedConvert) {
  final val = ExportedTabAutoShaderRuleDto(
    pattern: $checkedConvert('pattern', (v) => v as String),
    spec: $checkedConvert(
      'spec',
      (v) => v == null
          ? const ExportedTabShaderSpecDto()
          : ExportedTabShaderSpecDto.fromJson(v as Map<String, dynamic>),
    ),
  );
  return val;
});

Map<String, dynamic> _$ExportedTabAutoShaderRuleDtoToJson(
  ExportedTabAutoShaderRuleDto instance,
) => <String, dynamic>{
  'pattern': instance.pattern,
  'spec': instance.spec.toJson(),
};

ExportedWindowGeometryDto _$ExportedWindowGeometryDtoFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('ExportedWindowGeometryDto', json, ($checkedConvert) {
  final val = ExportedWindowGeometryDto(
    x: $checkedConvert('x', (v) => (v as num?)?.toDouble()),
    y: $checkedConvert('y', (v) => (v as num?)?.toDouble()),
    width: $checkedConvert('width', (v) => (v as num).toDouble()),
    height: $checkedConvert('height', (v) => (v as num).toDouble()),
    maximized: $checkedConvert('maximized', (v) => v as bool? ?? false),
    dpr: $checkedConvert('dpr', (v) => (v as num?)?.toDouble()),
  );
  return val;
});

Map<String, dynamic> _$ExportedWindowGeometryDtoToJson(
  ExportedWindowGeometryDto instance,
) => <String, dynamic>{
  'x': ?instance.x,
  'y': ?instance.y,
  'width': instance.width,
  'height': instance.height,
  'maximized': instance.maximized,
  'dpr': ?instance.dpr,
};

ExportedThemeSettingsDto _$ExportedThemeSettingsDtoFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('ExportedThemeSettingsDto', json, ($checkedConvert) {
  final val = ExportedThemeSettingsDto(
    appearanceMode: $checkedConvert('appearanceMode', (v) => v as String?),
    darkThemeId: $checkedConvert('darkThemeId', (v) => v as String?),
    lightThemeId: $checkedConvert('lightThemeId', (v) => v as String?),
    minimumContrast: $checkedConvert(
      'minimumContrast',
      (v) => (v as num?)?.toDouble(),
    ),
    boldIsBright: $checkedConvert('boldIsBright', (v) => v as bool?),
    faintOpacity: $checkedConvert(
      'faintOpacity',
      (v) => (v as num?)?.toDouble(),
    ),
    smartCursorColor: $checkedConvert('smartCursorColor', (v) => v as bool?),
    customOverrides: $checkedConvert(
      'customOverrides',
      (v) => v as Map<String, dynamic>?,
    ),
    backgroundOpacity: $checkedConvert(
      'backgroundOpacity',
      (v) => (v as num?)?.toDouble(),
    ),
    backgroundShaderChain: $checkedConvert(
      'backgroundShaderChain',
      (v) => (v as List<dynamic>?)?.map((e) => e as String).toList(),
    ),
    foregroundShaderChain: $checkedConvert(
      'foregroundShaderChain',
      (v) => (v as List<dynamic>?)?.map((e) => e as String).toList(),
    ),
    animationMode: $checkedConvert('animationMode', (v) => v as String?),
  );
  return val;
});

Map<String, dynamic> _$ExportedThemeSettingsDtoToJson(
  ExportedThemeSettingsDto instance,
) => <String, dynamic>{
  'appearanceMode': ?instance.appearanceMode,
  'darkThemeId': ?instance.darkThemeId,
  'lightThemeId': ?instance.lightThemeId,
  'minimumContrast': ?instance.minimumContrast,
  'boldIsBright': ?instance.boldIsBright,
  'faintOpacity': ?instance.faintOpacity,
  'smartCursorColor': ?instance.smartCursorColor,
  'customOverrides': ?instance.customOverrides,
  'backgroundOpacity': ?instance.backgroundOpacity,
  'backgroundShaderChain': ?instance.backgroundShaderChain,
  'foregroundShaderChain': ?instance.foregroundShaderChain,
  'animationMode': ?instance.animationMode,
};

ExportedWorkspaceSettingsDto _$ExportedWorkspaceSettingsDtoFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('ExportedWorkspaceSettingsDto', json, ($checkedConvert) {
  final val = ExportedWorkspaceSettingsDto(
    dockPosition: $checkedConvert('dockPosition', (v) => v as String?),
    copyOnSelect: $checkedConvert('copyOnSelect', (v) => v as bool?),
    debugOverlayEnabled: $checkedConvert(
      'debugOverlayEnabled',
      (v) => v as bool?,
    ),
    f12ShortcutsEnabled: $checkedConvert(
      'f12ShortcutsEnabled',
      (v) => v as bool?,
    ),
    themeSettings: $checkedConvert(
      'themeSettings',
      (v) => v == null
          ? null
          : ExportedThemeSettingsDto.fromJson(v as Map<String, dynamic>),
    ),
    osc52Policy: $checkedConvert('osc52Policy', (v) => v as String?),
  );
  return val;
});

Map<String, dynamic> _$ExportedWorkspaceSettingsDtoToJson(
  ExportedWorkspaceSettingsDto instance,
) => <String, dynamic>{
  'dockPosition': ?instance.dockPosition,
  'copyOnSelect': ?instance.copyOnSelect,
  'debugOverlayEnabled': ?instance.debugOverlayEnabled,
  'f12ShortcutsEnabled': ?instance.f12ShortcutsEnabled,
  'themeSettings': ?instance.themeSettings?.toJson(),
  'osc52Policy': ?instance.osc52Policy,
};

ExportedPreferencesDto _$ExportedPreferencesDtoFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('ExportedPreferencesDto', json, ($checkedConvert) {
  final val = ExportedPreferencesDto(
    audioMuted: $checkedConvert('audioMuted', (v) => v as bool?),
    audioVolume: $checkedConvert('audioVolume', (v) => (v as num?)?.toDouble()),
    autoHideSingleTab: $checkedConvert('autoHideSingleTab', (v) => v as bool?),
    macosOptionAsAlt: $checkedConvert('macosOptionAsAlt', (v) => v as bool?),
    fontSize: $checkedConvert('fontSize', (v) => (v as num?)?.toDouble()),
    fontFamily: $checkedConvert('fontFamily', (v) => v as String?),
    fontSource: $checkedConvert('fontSource', (v) => v as String?),
    updateCheckMode: $checkedConvert('updateCheckMode', (v) => v as String?),
    includePrereleases: $checkedConvert(
      'includePrereleases',
      (v) => v as bool?,
    ),
    shaderAnimationMode: $checkedConvert(
      'shaderAnimationMode',
      (v) => v as String?,
    ),
    showPerfHud: $checkedConvert('showPerfHud', (v) => v as bool?),
    maxShaderFps: $checkedConvert('maxShaderFps', (v) => (v as num?)?.toInt()),
    cliFullPaneShaderMode: $checkedConvert(
      'cliFullPaneShaderMode',
      (v) => v as String?,
    ),
    metaKeyMode: $checkedConvert('metaKeyMode', (v) => v as String?),
    passthroughShortcuts: $checkedConvert(
      'passthroughShortcuts',
      (v) => (v as List<dynamic>?)?.map((e) => e as String).toList(),
    ),
    kittyGpuCacheImages: $checkedConvert(
      'kittyGpuCacheImages',
      (v) => (v as num?)?.toInt(),
    ),
    kittyGpuCacheMiB: $checkedConvert(
      'kittyGpuCacheMiB',
      (v) => (v as num?)?.toInt(),
    ),
    ptyReadBufferKiB: $checkedConvert(
      'ptyReadBufferKiB',
      (v) => (v as num?)?.toInt(),
    ),
    scrollbackLines: $checkedConvert(
      'scrollbackLines',
      (v) => (v as num?)?.toInt(),
    ),
    tabColorPalette: $checkedConvert(
      'tabColorPalette',
      (v) => v as Map<String, dynamic>?,
    ),
    tabColorOpacity: $checkedConvert(
      'tabColorOpacity',
      (v) => (v as num?)?.toDouble(),
    ),
    tabAutoColorRules: $checkedConvert(
      'tabAutoColorRules',
      (v) => v as Map<String, dynamic>?,
    ),
    tabAutoColorMode: $checkedConvert('tabAutoColorMode', (v) => v as String?),
    tabAutoShaderMode: $checkedConvert(
      'tabAutoShaderMode',
      (v) => v as String?,
    ),
    cachedDarkTheme: $checkedConvert(
      'cachedDarkTheme',
      (v) => v as Map<String, dynamic>?,
    ),
    cachedLightTheme: $checkedConvert(
      'cachedLightTheme',
      (v) => v as Map<String, dynamic>?,
    ),
    themeSortMode: $checkedConvert('themeSortMode', (v) => v as String?),
    backgroundImagePath: $checkedConvert(
      'backgroundImagePath',
      (v) => v as String?,
    ),
    backgroundShaderPaths: $checkedConvert(
      'backgroundShaderPaths',
      (v) => (v as List<dynamic>?)?.map((e) => e as String).toList(),
    ),
    foregroundShaderPaths: $checkedConvert(
      'foregroundShaderPaths',
      (v) => (v as List<dynamic>?)?.map((e) => e as String).toList(),
    ),
    customShaderProfileJson: $checkedConvert(
      'customShaderProfileJson',
      (v) => v as String?,
    ),
    shaderFrameBudgets: $checkedConvert(
      'shaderFrameBudgets',
      (v) =>
          (v as Map<String, dynamic>?)?.map((k, e) => MapEntry(k, e as String)),
    ),
    tabAutoShaderRules: $checkedConvert(
      'tabAutoShaderRules',
      (v) => (v as List<dynamic>?)
          ?.map(
            (e) => ExportedTabAutoShaderRuleDto.fromJson(
              e as Map<String, dynamic>,
            ),
          )
          .toList(),
    ),
    shellExecutable: $checkedConvert('shellExecutable', (v) => v as String?),
    shellArguments: $checkedConvert(
      'shellArguments',
      (v) => (v as List<dynamic>?)?.map((e) => e as String).toList(),
    ),
    loginShell: $checkedConvert('loginShell', (v) => v as bool?),
    shaderBackendOverride: $checkedConvert(
      'shaderBackendOverride',
      (v) => v as String?,
    ),
    gpuDriverPreference: $checkedConvert(
      'gpuDriverPreference',
      (v) => v as String?,
    ),
    windowStartupPolicy: $checkedConvert(
      'windowStartupPolicy',
      (v) => v as String?,
    ),
    linuxWindowDecorationMode: $checkedConvert(
      'linuxWindowDecorationMode',
      (v) => v as String?,
    ),
    windowsWindowDecorationMode: $checkedConvert(
      'windowsWindowDecorationMode',
      (v) => v as String?,
    ),
    lastWindowGeometry: $checkedConvert(
      'lastWindowGeometry',
      (v) => v == null
          ? null
          : ExportedWindowGeometryDto.fromJson(v as Map<String, dynamic>),
    ),
    customWindowGeometry: $checkedConvert(
      'customWindowGeometry',
      (v) => v == null
          ? null
          : ExportedWindowGeometryDto.fromJson(v as Map<String, dynamic>),
    ),
    localCliShaderPolicy: $checkedConvert(
      'localCliShaderPolicy',
      (v) => v as String?,
    ),
    remoteCliShaderPolicy: $checkedConvert(
      'remoteCliShaderPolicy',
      (v) => v as String?,
    ),
    kittyTempFileMedium: $checkedConvert(
      'kittyTempFileMedium',
      (v) => v as bool?,
    ),
    kittyFileMedium: $checkedConvert('kittyFileMedium', (v) => v as bool?),
    kittySharedMemoryMedium: $checkedConvert(
      'kittySharedMemoryMedium',
      (v) => v as bool?,
    ),
    localClipboardWrite: $checkedConvert(
      'localClipboardWrite',
      (v) => v as bool?,
    ),
    localClipboardRead: $checkedConvert(
      'localClipboardRead',
      (v) => v as bool?,
    ),
  );
  return val;
});

Map<String, dynamic> _$ExportedPreferencesDtoToJson(
  ExportedPreferencesDto instance,
) => <String, dynamic>{
  'audioMuted': ?instance.audioMuted,
  'audioVolume': ?instance.audioVolume,
  'autoHideSingleTab': ?instance.autoHideSingleTab,
  'macosOptionAsAlt': ?instance.macosOptionAsAlt,
  'fontSize': ?instance.fontSize,
  'fontFamily': ?instance.fontFamily,
  'fontSource': ?instance.fontSource,
  'updateCheckMode': ?instance.updateCheckMode,
  'includePrereleases': ?instance.includePrereleases,
  'shaderAnimationMode': ?instance.shaderAnimationMode,
  'showPerfHud': ?instance.showPerfHud,
  'maxShaderFps': ?instance.maxShaderFps,
  'cliFullPaneShaderMode': ?instance.cliFullPaneShaderMode,
  'metaKeyMode': ?instance.metaKeyMode,
  'passthroughShortcuts': ?instance.passthroughShortcuts,
  'kittyGpuCacheImages': ?instance.kittyGpuCacheImages,
  'kittyGpuCacheMiB': ?instance.kittyGpuCacheMiB,
  'ptyReadBufferKiB': ?instance.ptyReadBufferKiB,
  'scrollbackLines': ?instance.scrollbackLines,
  'tabColorPalette': ?instance.tabColorPalette,
  'tabColorOpacity': ?instance.tabColorOpacity,
  'tabAutoColorRules': ?instance.tabAutoColorRules,
  'tabAutoColorMode': ?instance.tabAutoColorMode,
  'tabAutoShaderMode': ?instance.tabAutoShaderMode,
  'cachedDarkTheme': ?instance.cachedDarkTheme,
  'cachedLightTheme': ?instance.cachedLightTheme,
  'themeSortMode': ?instance.themeSortMode,
  'backgroundImagePath': ?instance.backgroundImagePath,
  'backgroundShaderPaths': ?instance.backgroundShaderPaths,
  'foregroundShaderPaths': ?instance.foregroundShaderPaths,
  'customShaderProfileJson': ?instance.customShaderProfileJson,
  'shaderFrameBudgets': ?instance.shaderFrameBudgets,
  'tabAutoShaderRules': ?instance.tabAutoShaderRules
      ?.map((e) => e.toJson())
      .toList(),
  'shellExecutable': ?instance.shellExecutable,
  'shellArguments': ?instance.shellArguments,
  'loginShell': ?instance.loginShell,
  'shaderBackendOverride': ?instance.shaderBackendOverride,
  'gpuDriverPreference': ?instance.gpuDriverPreference,
  'windowStartupPolicy': ?instance.windowStartupPolicy,
  'linuxWindowDecorationMode': ?instance.linuxWindowDecorationMode,
  'windowsWindowDecorationMode': ?instance.windowsWindowDecorationMode,
  'lastWindowGeometry': ?instance.lastWindowGeometry?.toJson(),
  'customWindowGeometry': ?instance.customWindowGeometry?.toJson(),
  'localCliShaderPolicy': ?instance.localCliShaderPolicy,
  'remoteCliShaderPolicy': ?instance.remoteCliShaderPolicy,
  'kittyTempFileMedium': ?instance.kittyTempFileMedium,
  'kittyFileMedium': ?instance.kittyFileMedium,
  'kittySharedMemoryMedium': ?instance.kittySharedMemoryMedium,
  'localClipboardWrite': ?instance.localClipboardWrite,
  'localClipboardRead': ?instance.localClipboardRead,
};
