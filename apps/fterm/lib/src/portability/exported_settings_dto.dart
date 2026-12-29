import 'dart:convert';

import 'package:json_annotation/json_annotation.dart';
import 'package:termui/termui.dart'
    show CustomPaletteOverrides, ShaderAnimationMode, TerminalColorTheme;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';

import '../settings_storage.dart';
import '../themes/theme_catalog_models.dart';
import '../workspace/relay_connection_dto.dart';
import '../workspace/tab_shader_rules.dart';
import 'portability_models.dart';

part 'exported_settings_dto.g.dart';

/// Root `v1` JSON payload persisted as `settings.json` inside `.fterm.zip`.
@JsonSerializable(checked: true, explicitToJson: true, includeIfNull: false)
final class ExportedSettingsPayloadDto {
  /// Exported subset of `FtermPreferences`.
  final ExportedPreferencesDto preferences;

  /// Exported subset of `CastWorkspaceSettings`.
  final ExportedWorkspaceSettingsDto workspaceSettings;

  /// Optional exported `v2` relay connections store.
  final RelayConnectionsStoreDto? relayConnections;

  /// Creates an [ExportedSettingsPayloadDto].
  const ExportedSettingsPayloadDto({
    this.preferences = const ExportedPreferencesDto(),
    this.workspaceSettings = const ExportedWorkspaceSettingsDto(),
    this.relayConnections,
  });

  /// Decodes an [ExportedSettingsPayloadDto] from JSON [json].
  factory ExportedSettingsPayloadDto.fromJson(Map<String, Object?> json) =>
      _$ExportedSettingsPayloadDtoFromJson(json);

  /// Encodes this payload as a JSON-compatible map.
  Map<String, Object?> toJson() => _$ExportedSettingsPayloadDtoToJson(this);

  /// Encodes this payload as pretty-printed LF-terminated JSON.
  String toPrettyJsonString() =>
      '${const JsonEncoder.withIndent('  ').convert(toJson())}\n';

  /// Parses and validates a raw `settings.json` string, throwing
  /// [PortabilityFormatException] on malformed JSON or wrong field types.
  static ExportedSettingsPayloadDto decodeJsonString(String rawJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (error) {
      throw PortabilityFormatException(
        'Malformed settings.json: ${error.message}',
      );
    }
    if (decoded is! Map<Object?, Object?>) {
      throw const PortabilityFormatException(
        'settings.json root must be a JSON object.',
      );
    }
    final map = <String, Object?>{
      for (final MapEntry(:key, :value) in decoded.entries)
        if (key is String) key: value,
    };
    try {
      return ExportedSettingsPayloadDto.fromJson(map);
    } on CheckedFromJsonException catch (error) {
      throw PortabilityFormatException(
        'Invalid settings.json field "${error.key}": ${error.message}',
      );
    } on FormatException catch (error) {
      throw PortabilityFormatException(
        'Invalid settings.json payload: ${error.message}',
      );
    }
  }
}

/// Typed `@JsonSerializable` representation of [TabShaderSpec].
@JsonSerializable(checked: true, includeIfNull: false)
final class ExportedTabShaderSpecDto {
  /// Ordered background shader preset names, paths, or bundle tokens.
  final List<String> backgroundChain;

  /// Ordered foreground shader preset names, paths, or bundle tokens.
  final List<String> foregroundChain;

  /// Optional per-rule background opacity override.
  final double? backgroundOpacity;

  /// Creates an [ExportedTabShaderSpecDto].
  const ExportedTabShaderSpecDto({
    this.backgroundChain = const <String>[],
    this.foregroundChain = const <String>[],
    this.backgroundOpacity,
  });

  /// Converts a domain [TabShaderSpec] to its DTO.
  factory ExportedTabShaderSpecDto.fromDomain(TabShaderSpec spec) =>
      ExportedTabShaderSpecDto(
        backgroundChain: List<String>.unmodifiable(spec.backgroundChain),
        foregroundChain: List<String>.unmodifiable(spec.foregroundChain),
        backgroundOpacity: spec.backgroundOpacity,
      );

  /// Decodes an [ExportedTabShaderSpecDto] from JSON [json].
  factory ExportedTabShaderSpecDto.fromJson(Map<String, Object?> json) =>
      _$ExportedTabShaderSpecDtoFromJson(json);

  /// Encodes this DTO to JSON.
  Map<String, Object?> toJson() => _$ExportedTabShaderSpecDtoToJson(this);

  /// Converts this DTO back to a normalized [TabShaderSpec].
  TabShaderSpec toDomain() => TabShaderSpec(
    backgroundChain: backgroundChain,
    foregroundChain: foregroundChain,
    backgroundOpacity: backgroundOpacity,
  );
}

/// Typed `@JsonSerializable` representation of [TabAutoShaderRule].
///
/// Uses the canonical `'spec'` JSON key matching [TabAutoShaderRule.toJsonMap].
@JsonSerializable(checked: true, explicitToJson: true)
final class ExportedTabAutoShaderRuleDto {
  /// Exact, glob, or regex tab-title pattern.
  final String pattern;

  /// Shader chain specification applied when [pattern] matches.
  final ExportedTabShaderSpecDto spec;

  /// Creates an [ExportedTabAutoShaderRuleDto].
  const ExportedTabAutoShaderRuleDto({
    required this.pattern,
    this.spec = const ExportedTabShaderSpecDto(),
  });

  /// Converts a domain [TabAutoShaderRule] to its DTO.
  factory ExportedTabAutoShaderRuleDto.fromDomain(TabAutoShaderRule rule) =>
      ExportedTabAutoShaderRuleDto(
        pattern: rule.pattern,
        spec: ExportedTabShaderSpecDto.fromDomain(rule.spec),
      );

  /// Decodes an [ExportedTabAutoShaderRuleDto] from JSON [json].
  factory ExportedTabAutoShaderRuleDto.fromJson(Map<String, Object?> json) =>
      _$ExportedTabAutoShaderRuleDtoFromJson(json);

  /// Encodes this DTO to JSON.
  Map<String, Object?> toJson() => _$ExportedTabAutoShaderRuleDtoToJson(this);

  /// Converts this DTO back to a domain [TabAutoShaderRule].
  TabAutoShaderRule toDomain() =>
      TabAutoShaderRule(pattern: pattern, spec: spec.toDomain());
}

/// Typed `@JsonSerializable` representation of [WindowGeometry].
@JsonSerializable(checked: true, includeIfNull: false)
final class ExportedWindowGeometryDto {
  /// Optional logical left coordinate.
  final double? x;

  /// Optional logical top coordinate.
  final double? y;

  /// Logical window width.
  final double width;

  /// Logical window height.
  final double height;

  /// Whether the window was maximized.
  final bool maximized;

  /// Optional device pixel ratio snapshot.
  final double? dpr;

  /// Creates an [ExportedWindowGeometryDto].
  const ExportedWindowGeometryDto({
    this.x,
    this.y,
    required this.width,
    required this.height,
    this.maximized = false,
    this.dpr,
  });

  /// Converts a domain [WindowGeometry] to its DTO.
  factory ExportedWindowGeometryDto.fromDomain(WindowGeometry geometry) =>
      ExportedWindowGeometryDto(
        x: geometry.x,
        y: geometry.y,
        width: geometry.width,
        height: geometry.height,
        maximized: geometry.maximized,
        dpr: geometry.dpr,
      );

  /// Decodes an [ExportedWindowGeometryDto] from JSON [json].
  factory ExportedWindowGeometryDto.fromJson(Map<String, Object?> json) =>
      _$ExportedWindowGeometryDtoFromJson(json);

  /// Encodes this DTO to JSON.
  Map<String, Object?> toJson() => _$ExportedWindowGeometryDtoToJson(this);

  /// Converts this DTO back to a validated [WindowGeometry], or `null`.
  WindowGeometry? toDomain() => WindowGeometry.tryCreate(
    x: x,
    y: y,
    width: width,
    height: height,
    maximized: maximized,
    dpr: dpr,
  );
}

/// Typed `@JsonSerializable` representation of [TerminalThemeSettings].
@JsonSerializable(checked: true, includeIfNull: false)
final class ExportedThemeSettingsDto {
  /// Appearance mode wire name (`system`, `dark`, `light`).
  final String? appearanceMode;

  /// Dark theme preset or user theme ID.
  final String? darkThemeId;

  /// Light theme preset or user theme ID.
  final String? lightThemeId;

  /// Minimum WCAG contrast ratio.
  final double? minimumContrast;

  /// Whether bold remaps ANSI 0..7 to bright ANSI 8..15.
  final bool? boldIsBright;

  /// Opacity multiplier for faint text.
  final double? faintOpacity;

  /// Whether smart cursor contrast inversion is enabled.
  final bool? smartCursorColor;

  /// Optional serialized [CustomPaletteOverrides] map.
  final Map<String, Object?>? customOverrides;

  /// Background opacity override.
  final double? backgroundOpacity;

  /// Ordered background shader preset names, paths, or bundle tokens.
  final List<String>? backgroundShaderChain;

  /// Ordered foreground shader preset names, paths, or bundle tokens.
  final List<String>? foregroundShaderChain;

  /// Shader animation mode wire name.
  final String? animationMode;

  /// Creates an [ExportedThemeSettingsDto].
  const ExportedThemeSettingsDto({
    this.appearanceMode,
    this.darkThemeId,
    this.lightThemeId,
    this.minimumContrast,
    this.boldIsBright,
    this.faintOpacity,
    this.smartCursorColor,
    this.customOverrides,
    this.backgroundOpacity,
    this.backgroundShaderChain,
    this.foregroundShaderChain,
    this.animationMode,
  });

  /// Converts a domain [TerminalThemeSettings] to its explicit DTO.
  factory ExportedThemeSettingsDto.fromDomain(TerminalThemeSettings theme) =>
      ExportedThemeSettingsDto(
        appearanceMode: theme.appearanceMode.name,
        darkThemeId: theme.darkThemeId,
        lightThemeId: theme.lightThemeId,
        minimumContrast: theme.minimumContrast,
        boldIsBright: theme.boldIsBright,
        faintOpacity: theme.faintOpacity,
        smartCursorColor: theme.smartCursorColor,
        customOverrides: theme.customOverrides.isEmpty
            ? const <String, Object?>{}
            : theme.customOverrides.toJson(),
        backgroundOpacity: theme.backgroundOpacity,
        backgroundShaderChain: List<String>.unmodifiable(
          theme.backgroundShaderChain,
        ),
        foregroundShaderChain: List<String>.unmodifiable(
          theme.foregroundShaderChain,
        ),
        animationMode: theme.animationMode.wireName,
      );

  /// Decodes an [ExportedThemeSettingsDto] from JSON [json].
  factory ExportedThemeSettingsDto.fromJson(Map<String, Object?> json) =>
      _$ExportedThemeSettingsDtoFromJson(json);

  /// Encodes this DTO to JSON.
  Map<String, Object?> toJson() => _$ExportedThemeSettingsDtoToJson(this);

  /// Returns a copy with updated shader chains.
  ExportedThemeSettingsDto copyWithShaderChains({
    List<String>? backgroundShaderChain,
    List<String>? foregroundShaderChain,
  }) => ExportedThemeSettingsDto(
    appearanceMode: appearanceMode,
    darkThemeId: darkThemeId,
    lightThemeId: lightThemeId,
    minimumContrast: minimumContrast,
    boldIsBright: boldIsBright,
    faintOpacity: faintOpacity,
    smartCursorColor: smartCursorColor,
    customOverrides: customOverrides,
    backgroundOpacity: backgroundOpacity,
    backgroundShaderChain: backgroundShaderChain ?? this.backgroundShaderChain,
    foregroundShaderChain: foregroundShaderChain ?? this.foregroundShaderChain,
    animationMode: animationMode,
  );

  /// Merges this DTO onto [existing], optionally preserving host shader chains
  /// when [applyShaders] is `false`.
  TerminalThemeSettings mergeOnto(
    TerminalThemeSettings existing, {
    required bool applyShaders,
  }) {
    final parsedMode = switch (appearanceMode) {
      'system' => ThemeAppearanceMode.system,
      'dark' => ThemeAppearanceMode.dark,
      'light' => ThemeAppearanceMode.light,
      _ => existing.appearanceMode,
    };
    final parsedAnim = animationMode != null
        ? ShaderAnimationMode.fromWireName(animationMode)
        : existing.animationMode;
    final parsedOverrides = customOverrides != null
        ? CustomPaletteOverrides.fromJson(customOverrides)
        : existing.customOverrides;
    return existing.copyWith(
      appearanceMode: parsedMode,
      darkThemeId: darkThemeId ?? existing.darkThemeId,
      lightThemeId: lightThemeId ?? existing.lightThemeId,
      minimumContrast: minimumContrast ?? existing.minimumContrast,
      boldIsBright: boldIsBright ?? existing.boldIsBright,
      faintOpacity: faintOpacity ?? existing.faintOpacity,
      smartCursorColor: smartCursorColor ?? existing.smartCursorColor,
      customOverrides: parsedOverrides,
      backgroundOpacity: backgroundOpacity ?? existing.backgroundOpacity,
      backgroundShaderChain: applyShaders
          ? (backgroundShaderChain ?? existing.backgroundShaderChain)
          : existing.backgroundShaderChain,
      foregroundShaderChain: applyShaders
          ? (foregroundShaderChain ?? existing.foregroundShaderChain)
          : existing.foregroundShaderChain,
      animationMode: parsedAnim,
    );
  }
}

/// Typed `@JsonSerializable` representation of [CastWorkspaceSettings].
@JsonSerializable(checked: true, explicitToJson: true, includeIfNull: false)
final class ExportedWorkspaceSettingsDto {
  /// Tab dock position wire name (`top`, `left`, `hidden`).
  final String? dockPosition;

  /// Copy-on-select toggle.
  final bool? copyOnSelect;

  /// Debug overlay toggle.
  final bool? debugOverlayEnabled;

  /// F12 shortcuts toggle.
  final bool? f12ShortcutsEnabled;

  /// Terminal theme and shader chain settings.
  final ExportedThemeSettingsDto? themeSettings;

  /// Inbound remote OSC 52 clipboard policy (`allowFocused`, `deny`).
  final String? osc52Policy;

  /// Creates an [ExportedWorkspaceSettingsDto].
  const ExportedWorkspaceSettingsDto({
    this.dockPosition,
    this.copyOnSelect,
    this.debugOverlayEnabled,
    this.f12ShortcutsEnabled,
    this.themeSettings,
    this.osc52Policy,
  });

  /// Projects a domain [CastWorkspaceSettings] according to [options].
  factory ExportedWorkspaceSettingsDto.fromDomain(
    CastWorkspaceSettings settings,
    ExportOptions options,
  ) => ExportedWorkspaceSettingsDto(
    dockPosition: settings.dockPosition.name,
    copyOnSelect: settings.copyOnSelect,
    debugOverlayEnabled: settings.debugOverlayEnabled,
    f12ShortcutsEnabled: settings.f12ShortcutsEnabled,
    themeSettings: ExportedThemeSettingsDto.fromDomain(settings.themeSettings),
    osc52Policy: options.includeSecurityPosture
        ? settings.osc52Policy.name
        : null,
  );

  /// Decodes an [ExportedWorkspaceSettingsDto] from JSON [json].
  factory ExportedWorkspaceSettingsDto.fromJson(Map<String, Object?> json) =>
      _$ExportedWorkspaceSettingsDtoFromJson(json);

  /// Encodes this DTO to JSON.
  Map<String, Object?> toJson() => _$ExportedWorkspaceSettingsDtoToJson(this);

  /// Returns a copy with [themeSettings] replaced.
  ExportedWorkspaceSettingsDto copyWithThemeSettings(
    ExportedThemeSettingsDto? nextThemeSettings,
  ) => ExportedWorkspaceSettingsDto(
    dockPosition: dockPosition,
    copyOnSelect: copyOnSelect,
    debugOverlayEnabled: debugOverlayEnabled,
    f12ShortcutsEnabled: f12ShortcutsEnabled,
    themeSettings: nextThemeSettings,
    osc52Policy: osc52Policy,
  );

  /// Merges this DTO onto [existing] according to [options].
  CastWorkspaceSettings mergeOnto(
    CastWorkspaceSettings existing,
    ImportOptions options,
  ) {
    final nextDock = switch (dockPosition) {
      'top' => DockPosition.top,
      'left' => DockPosition.left,
      'hidden' => DockPosition.hidden,
      _ => existing.dockPosition,
    };
    final nextOsc52 = options.applySecurityPosture
        ? switch (osc52Policy) {
            'allowFocused' => Osc52ClipboardPolicy.allowFocused,
            'deny' => Osc52ClipboardPolicy.deny,
            _ => existing.osc52Policy,
          }
        : existing.osc52Policy;
    final nextTheme = themeSettings != null
        ? themeSettings!.mergeOnto(
            existing.themeSettings,
            applyShaders: options.applyShaders,
          )
        : existing.themeSettings;
    return existing.copyWith(
      dockPosition: nextDock,
      copyOnSelect: copyOnSelect ?? existing.copyOnSelect,
      debugOverlayEnabled: debugOverlayEnabled ?? existing.debugOverlayEnabled,
      f12ShortcutsEnabled: f12ShortcutsEnabled ?? existing.f12ShortcutsEnabled,
      themeSettings: nextTheme,
      osc52Policy: nextOsc52,
    );
  }
}

/// Typed `@JsonSerializable` representation of exportable [FtermPreferences].
///
/// Structurally omits host-internal fields (`lastUpdateCheckUtc`,
/// `skippedUpdateVersion`, `lastSeenWhatsNewVersion`, `lastReleaseTagEtag`,
/// `cachedReleaseTags`, `trustedCliShaderHashes`) so they can never serialize
/// into or deserialize out of `.fterm.zip`.
///
/// Portable fields always serialize explicitly (including default values such
/// as `showPerfHud: false` or `foregroundShaderPaths: []`) so imports never
/// suffer sparse-default drift.
@JsonSerializable(checked: true, explicitToJson: true, includeIfNull: false)
final class ExportedPreferencesDto {
  /// Whether terminal audio output is muted.
  final bool? audioMuted;

  /// Normalized terminal audio volume (`0.0..1.0`).
  final double? audioVolume;

  /// Whether the tab bar auto-hides when only a single tab is open.
  final bool? autoHideSingleTab;

  /// Whether macOS Option behaves as Alt/Meta.
  final bool? macosOptionAsAlt;

  /// Configured terminal font size in logical pixels.
  final double? fontSize;

  /// Sanitized terminal font family name.
  final String? fontFamily;

  /// Wire name of the font source (`bundled`, `system`, `google`).
  final String? fontSource;

  /// Wire name of the update check schedule (`manual`, `daily`).
  final String? updateCheckMode;

  /// Whether update checks include prerelease builds.
  final bool? includePrereleases;

  /// Wire name of shader animation pacing mode.
  final String? shaderAnimationMode;

  /// Whether the performance HUD overlay is enabled.
  final bool? showPerfHud;

  /// Optional maximum shader FPS cap.
  final int? maxShaderFps;

  /// Wire name of CLI full-pane shader compositing mode.
  final String? cliFullPaneShaderMode;

  /// Wire name of meta-key input encoding mode.
  final String? metaKeyMode;

  /// Canonical strings for passthrough shortcut chords.
  final List<String>? passthroughShortcuts;

  /// Kitty graphics GPU texture cache entry limit.
  final int? kittyGpuCacheImages;

  /// Kitty graphics GPU texture cache memory budget in MiB.
  final int? kittyGpuCacheMiB;

  /// Native Unix PTY reader buffer size in KiB for newly opened shells.
  final int? ptyReadBufferKiB;

  /// Terminal scrollback line limit.
  final int? scrollbackLines;

  /// Serialized custom tab color palette map.
  final Map<String, Object?>? tabColorPalette;

  /// Tab tint opacity (`0.0..1.0`).
  final double? tabColorOpacity;

  /// Serialized automatic tab color matching rules.
  final Map<String, Object?>? tabAutoColorRules;

  /// Wire name of automatic tab color mode.
  final String? tabAutoColorMode;

  /// Wire name of automatic tab shader matching mode.
  final String? tabAutoShaderMode;

  /// Cached dark terminal color theme JSON snapshot.
  final Map<String, Object?>? cachedDarkTheme;

  /// Cached light terminal color theme JSON snapshot.
  final Map<String, Object?>? cachedLightTheme;

  /// Wire name of theme picker sort mode.
  final String? themeSortMode;

  /// Wallpaper asset path or `bundle:wallpaper/<name>` token.
  final String? backgroundImagePath;

  /// Ordered background shader presets, paths, or bundle tokens.
  final List<String>? backgroundShaderPaths;

  /// Ordered foreground shader presets, paths, or bundle tokens.
  final List<String>? foregroundShaderPaths;

  /// Serialized custom shader uniform profile JSON blob.
  final String? customShaderProfileJson;

  /// Map of shader identifier or bundle token to frame-budget wire value.
  final Map<String, String>? shaderFrameBudgets;

  /// Typed automatic tab-title shader rules (`pattern` + `spec`).
  final List<ExportedTabAutoShaderRuleDto>? tabAutoShaderRules;

  /// Machine-local shell executable path.
  final String? shellExecutable;

  /// Machine-local shell startup arguments.
  final List<String>? shellArguments;

  /// Whether the local shell starts as a login shell.
  final bool? loginShell;

  /// Machine-local shader backend override wire name.
  final String? shaderBackendOverride;

  /// Machine-local GPU driver preference wire name.
  final String? gpuDriverPreference;

  /// Machine-local window startup geometry policy wire name.
  final String? windowStartupPolicy;

  /// Machine-local Linux window decoration mode wire name.
  final String? linuxWindowDecorationMode;

  /// Machine-local Windows window decoration mode wire name.
  final String? windowsWindowDecorationMode;

  /// Machine-local last remembered window geometry.
  final ExportedWindowGeometryDto? lastWindowGeometry;

  /// Machine-local custom default window geometry.
  final ExportedWindowGeometryDto? customWindowGeometry;

  /// Security-posture policy for local CLI shader requests.
  final String? localCliShaderPolicy;

  /// Security-posture policy for remote CLI shader requests.
  final String? remoteCliShaderPolicy;

  /// Security-posture flag enabling Kitty temp-file medium.
  final bool? kittyTempFileMedium;

  /// Security-posture flag enabling Kitty local file medium.
  final bool? kittyFileMedium;

  /// Security-posture flag enabling Kitty shared-memory medium.
  final bool? kittySharedMemoryMedium;

  /// Security-posture flag allowing local OSC 52 clipboard writes.
  final bool? localClipboardWrite;

  /// Security-posture flag allowing local OSC 52 clipboard reads.
  final bool? localClipboardRead;

  /// Creates an [ExportedPreferencesDto].
  const ExportedPreferencesDto({
    this.audioMuted,
    this.audioVolume,
    this.autoHideSingleTab,
    this.macosOptionAsAlt,
    this.fontSize,
    this.fontFamily,
    this.fontSource,
    this.updateCheckMode,
    this.includePrereleases,
    this.shaderAnimationMode,
    this.showPerfHud,
    this.maxShaderFps,
    this.cliFullPaneShaderMode,
    this.metaKeyMode,
    this.passthroughShortcuts,
    this.kittyGpuCacheImages,
    this.kittyGpuCacheMiB,
    this.ptyReadBufferKiB,
    this.scrollbackLines,
    this.tabColorPalette,
    this.tabColorOpacity,
    this.tabAutoColorRules,
    this.tabAutoColorMode,
    this.tabAutoShaderMode,
    this.cachedDarkTheme,
    this.cachedLightTheme,
    this.themeSortMode,
    this.backgroundImagePath,
    this.backgroundShaderPaths,
    this.foregroundShaderPaths,
    this.customShaderProfileJson,
    this.shaderFrameBudgets,
    this.tabAutoShaderRules,
    this.shellExecutable,
    this.shellArguments,
    this.loginShell,
    this.shaderBackendOverride,
    this.gpuDriverPreference,
    this.windowStartupPolicy,
    this.linuxWindowDecorationMode,
    this.windowsWindowDecorationMode,
    this.lastWindowGeometry,
    this.customWindowGeometry,
    this.localCliShaderPolicy,
    this.remoteCliShaderPolicy,
    this.kittyTempFileMedium,
    this.kittyFileMedium,
    this.kittySharedMemoryMedium,
    this.localClipboardWrite,
    this.localClipboardRead,
  });

  /// Projects a domain [FtermPreferences] according to [options], explicitly
  /// emitting non-null defaults for every included category.
  factory ExportedPreferencesDto.fromDomain(
    FtermPreferences prefs,
    ExportOptions options,
  ) {
    final cleanFontFamily = prefs.fontFamily?.trim();
    final hasCustomFont = cleanFontFamily != null && cleanFontFamily.isNotEmpty;
    final wireFontSource = !hasCustomFont ? null : prefs.fontSource.wireName;
    final local = options.includeMachineLocal ? prefs : null;
    final sec = options.includeSecurityPosture ? prefs : null;
    return ExportedPreferencesDto(
      audioMuted: prefs.audioMuted,
      audioVolume: prefs.audioVolume,
      autoHideSingleTab: prefs.autoHideSingleTab,
      macosOptionAsAlt: prefs.macosOptionAsAlt,
      fontSize: prefs.fontSize,
      fontFamily: cleanFontFamily,
      fontSource: wireFontSource,
      updateCheckMode: prefs.updateCheckMode.name,
      includePrereleases: prefs.includePrereleases,
      shaderAnimationMode: prefs.shaderAnimationMode.wireName,
      showPerfHud: prefs.showPerfHud,
      maxShaderFps: prefs.maxShaderFps,
      cliFullPaneShaderMode: prefs.cliFullPaneShaderMode.wireName,
      metaKeyMode: prefs.metaKeyMode.wireName,
      passthroughShortcuts: <String>[
        for (final chord in prefs.passthroughShortcuts)
          chord.toCanonicalString(),
      ],
      kittyGpuCacheImages: prefs.effectiveKittyGpuCacheImages,
      kittyGpuCacheMiB: prefs.kittyGpuCacheMiB,
      ptyReadBufferKiB: prefs.effectivePtyReadBufferBytes ~/ 1024,
      scrollbackLines: prefs.effectiveScrollbackLines,
      tabColorPalette: prefs.tabColorPalette.toJsonMap(),
      tabColorOpacity: prefs.tabColorOpacity,
      tabAutoColorRules: prefs.tabAutoColorRules.toJsonMap(),
      tabAutoColorMode: prefs.tabAutoColorMode.wireName,
      tabAutoShaderMode: prefs.tabAutoShaderMode.wireName,
      cachedDarkTheme: _encodeOptionalTheme(prefs.cachedDarkTheme),
      cachedLightTheme: _encodeOptionalTheme(prefs.cachedLightTheme),
      themeSortMode: prefs.themeSortMode.wireName,
      backgroundImagePath: options.includeWallpaper
          ? prefs.backgroundImagePath
          : null,
      backgroundShaderPaths: List<String>.unmodifiable(
        prefs.backgroundShaderPaths,
      ),
      foregroundShaderPaths: List<String>.unmodifiable(
        prefs.foregroundShaderPaths,
      ),
      customShaderProfileJson: prefs.customShaderProfileJson,
      shaderFrameBudgets: <String, String>{
        for (final MapEntry(:key, :value) in prefs.shaderFrameBudgets.entries)
          key: value.wireValue,
      },
      tabAutoShaderRules: <ExportedTabAutoShaderRuleDto>[
        for (final rule in prefs.tabAutoShaderRules.rules)
          ExportedTabAutoShaderRuleDto.fromDomain(rule),
      ],
      shellExecutable: local?.shellExecutable,
      shellArguments: local != null
          ? List<String>.unmodifiable(local.shellArguments)
          : null,
      loginShell: local?.loginShell,
      shaderBackendOverride: local?.shaderBackendOverride?.wireName,
      gpuDriverPreference: local?.gpuDriverPreference.wireName,
      windowStartupPolicy: local?.windowStartupPolicy.wireName,
      linuxWindowDecorationMode: local?.linuxWindowDecorationMode.wireName,
      windowsWindowDecorationMode: local?.windowsWindowDecorationMode.wireName,
      lastWindowGeometry: _encodeOptionalGeometry(local?.lastWindowGeometry),
      customWindowGeometry: _encodeOptionalGeometry(
        local?.customWindowGeometry,
      ),
      localCliShaderPolicy: sec?.localCliShaderPolicy.wireName,
      remoteCliShaderPolicy: sec?.remoteCliShaderPolicy.wireName,
      kittyTempFileMedium: sec?.kittyTempFileMedium,
      kittyFileMedium: sec?.kittyFileMedium,
      kittySharedMemoryMedium: sec?.kittySharedMemoryMedium,
      localClipboardWrite: sec?.localClipboardWrite,
      localClipboardRead: sec?.localClipboardRead,
    );
  }

  static Map<String, Object?>? _encodeOptionalTheme(
    TerminalColorTheme? theme,
  ) => theme == null ? null : encodeTerminalColorThemeJson(theme);

  static ExportedWindowGeometryDto? _encodeOptionalGeometry(
    WindowGeometry? geometry,
  ) => geometry == null ? null : ExportedWindowGeometryDto.fromDomain(geometry);

  /// Decodes an [ExportedPreferencesDto] from JSON [json].
  factory ExportedPreferencesDto.fromJson(Map<String, Object?> json) =>
      _$ExportedPreferencesDtoFromJson(json);

  /// Encodes this DTO to JSON.
  Map<String, Object?> toJson() => _$ExportedPreferencesDtoToJson(this);

  /// Returns a copy with rewritten shader and wallpaper reference fields.
  ExportedPreferencesDto copyWithAssetRefs({
    String? backgroundImagePath,
    bool clearBackgroundImagePath = false,
    List<String>? backgroundShaderPaths,
    List<String>? foregroundShaderPaths,
    String? customShaderProfileJson,
    bool clearCustomShaderProfileJson = false,
    Map<String, String>? shaderFrameBudgets,
    List<ExportedTabAutoShaderRuleDto>? tabAutoShaderRules,
  }) => ExportedPreferencesDto(
    audioMuted: audioMuted,
    audioVolume: audioVolume,
    autoHideSingleTab: autoHideSingleTab,
    macosOptionAsAlt: macosOptionAsAlt,
    fontSize: fontSize,
    fontFamily: fontFamily,
    fontSource: fontSource,
    updateCheckMode: updateCheckMode,
    includePrereleases: includePrereleases,
    shaderAnimationMode: shaderAnimationMode,
    showPerfHud: showPerfHud,
    maxShaderFps: maxShaderFps,
    cliFullPaneShaderMode: cliFullPaneShaderMode,
    metaKeyMode: metaKeyMode,
    passthroughShortcuts: passthroughShortcuts,
    kittyGpuCacheImages: kittyGpuCacheImages,
    kittyGpuCacheMiB: kittyGpuCacheMiB,
    ptyReadBufferKiB: ptyReadBufferKiB,
    scrollbackLines: scrollbackLines,
    tabColorPalette: tabColorPalette,
    tabColorOpacity: tabColorOpacity,
    tabAutoColorRules: tabAutoColorRules,
    tabAutoColorMode: tabAutoColorMode,
    tabAutoShaderMode: tabAutoShaderMode,
    cachedDarkTheme: cachedDarkTheme,
    cachedLightTheme: cachedLightTheme,
    themeSortMode: themeSortMode,
    backgroundImagePath: clearBackgroundImagePath
        ? null
        : (backgroundImagePath ?? this.backgroundImagePath),
    backgroundShaderPaths: backgroundShaderPaths ?? this.backgroundShaderPaths,
    foregroundShaderPaths: foregroundShaderPaths ?? this.foregroundShaderPaths,
    customShaderProfileJson: clearCustomShaderProfileJson
        ? null
        : (customShaderProfileJson ?? this.customShaderProfileJson),
    shaderFrameBudgets: shaderFrameBudgets ?? this.shaderFrameBudgets,
    tabAutoShaderRules: tabAutoShaderRules ?? this.tabAutoShaderRules,
    shellExecutable: shellExecutable,
    shellArguments: shellArguments,
    loginShell: loginShell,
    shaderBackendOverride: shaderBackendOverride,
    gpuDriverPreference: gpuDriverPreference,
    windowStartupPolicy: windowStartupPolicy,
    linuxWindowDecorationMode: linuxWindowDecorationMode,
    windowsWindowDecorationMode: windowsWindowDecorationMode,
    lastWindowGeometry: lastWindowGeometry,
    customWindowGeometry: customWindowGeometry,
    localCliShaderPolicy: localCliShaderPolicy,
    remoteCliShaderPolicy: remoteCliShaderPolicy,
    kittyTempFileMedium: kittyTempFileMedium,
    kittyFileMedium: kittyFileMedium,
    kittySharedMemoryMedium: kittySharedMemoryMedium,
    localClipboardWrite: localClipboardWrite,
    localClipboardRead: localClipboardRead,
  );
}
