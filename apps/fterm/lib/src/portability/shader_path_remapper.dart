import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:termui_flutter/termui_flutter.dart'
    show ShaderFrameBudgetUnlimited, ShadertoyGlslShim, TerminalShaderPreset;

import '../safe_filename.dart';
import '../shader_profile_store.dart';
import 'exported_settings_dto.dart';

/// Token prefix written into exported `settings.json` for custom shader refs.
const String kBundleShaderTokenPrefix = 'bundle:shaders/';

/// Token prefix written into exported `settings.json` for bundled wallpapers.
const String kBundleWallpaperTokenPrefix = 'bundle:wallpaper/';

/// Token prefix written into exported `settings.json` for bundled CA certs.
const String kBundleCertTokenPrefix = 'bundle:certs/';

/// Ephemeral CLI shader prefix dropped from portable exports and imports.
const String kCliShaderPrefix = 'cli:';

final Set<String> _builtinShaderWireNames = <String>{
  for (final preset in TerminalShaderPreset.values)
    if (preset != .none) preset.wireName,
};

/// Returns `true` when [entry] names a built-in [TerminalShaderPreset].
bool isBuiltinShaderReference(String entry) =>
    _builtinShaderWireNames.contains(entry);

/// Returns `true` when [entry] is a session-ephemeral `cli:` shader pass.
bool isEphemeralCliShaderReference(String entry) =>
    entry.startsWith(kCliShaderPrefix);

/// Splits a `"stage:entry"` custom-shader profile key on the **first** colon
/// so Windows drive letters (such as `background:C:\shaders\crt.glsl`) stay
/// intact.
///
/// Returns `null` when [passId] has no leading `background:` or `foreground:`
/// stage prefix.
({String stage, String entry})? splitShaderPassId(String passId) {
  final colonIdx = passId.indexOf(':');
  if (colonIdx <= 0 || colonIdx >= passId.length - 1) return null;
  final stage = passId.substring(0, colonIdx);
  if (stage != 'background' && stage != 'foreground') return null;
  return (stage: stage, entry: passId.substring(colonIdx + 1));
}

/// Checks whether [glslSource] declares an inline unlimited frame-budget
/// directive (`// @fterm-frame-budget: off|unlimited|none`) using
/// [ShadertoyGlslShim.analyze].
bool hasUnlimitedSourceFrameBudget(String glslSource) {
  try {
    final analysis = ShadertoyGlslShim.analyze(glslSource);
    return analysis.frameBudget is ShaderFrameBudgetUnlimited;
  } on Exception {
    return false;
  }
}

/// Resolves a non-destructive target filename for an incoming shader or CA
/// asset using **case-insensitive** lookup so Windows NTFS and macOS APFS
/// never silently overwrite existing case-variant files:
/// - If no existing file matches [desiredFilename] (case-insensitively),
///   returns [desiredFilename].
/// - If a matching file has identical SHA-256 content, returns its existing
///   name with `reusedExisting: true`.
/// - Otherwise appends `-<sha8>` before the extension (`<stem>-<sha8><ext>`)
///   and sets `collided: true`.
({
  String resolvedName,
  String? existingDiskName,
  bool reusedExisting,
  bool collided,
})
resolveNonDestructiveFilename({
  required String desiredFilename,
  required Uint8List incomingBytes,
  required Map<String, String> existingSha256ByName,
}) {
  final safeName = validateSafeChildFilename(desiredFilename);
  final incomingSha = '${sha256.convert(incomingBytes)}'.toLowerCase();
  final existingByLower = <String, MapEntry<String, String>>{
    for (final entry in existingSha256ByName.entries)
      entry.key.toLowerCase(): entry,
  };
  final existingMatch = existingByLower[safeName.toLowerCase()];
  if (existingMatch == null) {
    return (
      resolvedName: safeName,
      existingDiskName: null,
      reusedExisting: false,
      collided: false,
    );
  }
  if (existingMatch.value.toLowerCase() == incomingSha) {
    return (
      resolvedName: existingMatch.key,
      existingDiskName: existingMatch.key,
      reusedExisting: true,
      collided: false,
    );
  }
  final ext = p.posix.extension(safeName);
  final stem = ext.isEmpty
      ? safeName
      : safeName.substring(0, safeName.length - ext.length);
  final shortHash = incomingSha.substring(0, 8);
  final suffixed = '$stem-$shortHash$ext';
  final suffixedMatch = existingByLower[suffixed.toLowerCase()];
  if (suffixedMatch != null &&
      suffixedMatch.value.toLowerCase() == incomingSha) {
    return (
      resolvedName: suffixedMatch.key,
      existingDiskName: existingMatch.key,
      reusedExisting: true,
      collided: true,
    );
  }
  return (
    resolvedName: suffixed,
    existingDiskName: existingMatch.key,
    reusedExisting: false,
    collided: true,
  );
}

/// Extracts all custom shader references across all 5 coupled settings sites
/// on typed [ExportedPreferencesDto] and [ExportedWorkspaceSettingsDto] models
/// and rewrites them using [rewriteRef].
///
/// Built-in presets are preserved untouched; `cli:` entries are dropped.
({
  ExportedPreferencesDto preferences,
  ExportedWorkspaceSettingsDto workspaceSettings,
  Set<String> referencedCustomRefs,
})
rewriteShaderRefsForExportDto({
  required ExportedPreferencesDto preferences,
  required ExportedWorkspaceSettingsDto workspaceSettings,
  required String? Function(String rawCustomRef) rewriteRef,
  String? wallpaperBundleToken,
}) {
  final referenced = <String>{};
  String? transformEntry(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || isEphemeralCliShaderReference(trimmed)) return null;
    if (isBuiltinShaderReference(trimmed)) return trimmed;
    referenced.add(trimmed);
    return rewriteRef(trimmed);
  }

  final nextPrefs = _rewritePreferenceSitesDto(
    preferences,
    transformEntry: transformEntry,
    wallpaperReplacement: wallpaperBundleToken,
    clearWallpaperWhenNull: true,
  );
  final nextWorkspace = _rewriteWorkspaceThemeChainsDto(
    workspaceSettings,
    transformEntry: transformEntry,
  );

  return (
    preferences: nextPrefs,
    workspaceSettings: nextWorkspace,
    referencedCustomRefs: referenced,
  );
}

/// Remaps portable `bundle:shaders/<name>` tokens across all 5 coupled
/// settings sites on typed [ExportedPreferencesDto] and
/// [ExportedWorkspaceSettingsDto] models to target host paths via
/// [resolveImportedShaderRef].
({
  ExportedPreferencesDto preferences,
  ExportedWorkspaceSettingsDto workspaceSettings,
})
remapShaderRefsForImportDto({
  required ExportedPreferencesDto preferences,
  required ExportedWorkspaceSettingsDto workspaceSettings,
  required String? Function(String bundleShaderName) resolveImportedShaderRef,
  String? resolvedWallpaperPath,
  bool preserveLocalPaths = false,
}) {
  String? transformEntry(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || isEphemeralCliShaderReference(trimmed)) return null;
    if (isBuiltinShaderReference(trimmed)) return trimmed;
    if (trimmed.startsWith(kBundleShaderTokenPrefix)) {
      final name = trimmed.substring(kBundleShaderTokenPrefix.length);
      return resolveImportedShaderRef(name);
    }
    if (preserveLocalPaths && !trimmed.startsWith('bundle:')) {
      return trimmed;
    }
    return null;
  }

  final nextPrefs = _rewritePreferenceSitesDto(
    preferences,
    transformEntry: transformEntry,
    wallpaperReplacement: resolvedWallpaperPath,
    clearWallpaperWhenNull: true,
  );
  final nextWorkspace = _rewriteWorkspaceThemeChainsDto(
    workspaceSettings,
    transformEntry: transformEntry,
  );
  return (preferences: nextPrefs, workspaceSettings: nextWorkspace);
}

/// Extracts a safe leaf filename from a local Windows or POSIX shader path.
String extractShaderLeafName(String rawPathOrKey) {
  final normalized = rawPathOrKey.trim().replaceAll(r'\', '/');
  final base = p.posix.basename(normalized);
  final safe = validateSafeChildFilename(base);
  if (!isSupportedShaderFilename(safe)) {
    throw FormatException('Unsupported shader filename: "$rawPathOrKey".');
  }
  return safe;
}

ExportedPreferencesDto _rewritePreferenceSitesDto(
  ExportedPreferencesDto prefs, {
  required String? Function(String raw) transformEntry,
  required String? wallpaperReplacement,
  required bool clearWallpaperWhenNull,
}) {
  final nextBg = prefs.backgroundShaderPaths != null
      ? _rewriteChainList(prefs.backgroundShaderPaths!, transformEntry)
      : null;
  final nextFg = prefs.foregroundShaderPaths != null
      ? _rewriteChainList(prefs.foregroundShaderPaths!, transformEntry)
      : null;
  final nextProfile = prefs.customShaderProfileJson != null
      ? _rewriteCustomShaderProfileJson(
          prefs.customShaderProfileJson!,
          transformEntry,
        )
      : null;
  final nextBudgets = prefs.shaderFrameBudgets != null
      ? _rewriteFrameBudgetsMap(prefs.shaderFrameBudgets!, transformEntry)
      : null;
  final nextRules = prefs.tabAutoShaderRules != null
      ? <ExportedTabAutoShaderRuleDto>[
          for (final rule in prefs.tabAutoShaderRules!)
            ExportedTabAutoShaderRuleDto(
              pattern: rule.pattern,
              spec: ExportedTabShaderSpecDto(
                backgroundChain: _rewriteChainList(
                  rule.spec.backgroundChain,
                  transformEntry,
                ),
                foregroundChain: _rewriteChainList(
                  rule.spec.foregroundChain,
                  transformEntry,
                ),
                backgroundOpacity: rule.spec.backgroundOpacity,
              ),
            ),
        ]
      : null;

  return prefs.copyWithAssetRefs(
    backgroundImagePath: wallpaperReplacement,
    clearBackgroundImagePath:
        wallpaperReplacement == null && clearWallpaperWhenNull,
    backgroundShaderPaths: nextBg,
    foregroundShaderPaths: nextFg,
    customShaderProfileJson: nextProfile,
    clearCustomShaderProfileJson: nextProfile == null,
    shaderFrameBudgets: nextBudgets,
    tabAutoShaderRules: nextRules,
  );
}

Map<String, String> _rewriteFrameBudgetsMap(
  Map<String, String> budgets,
  String? Function(String raw) transformEntry,
) => <String, String>{
  for (final MapEntry(:key, :value) in budgets.entries)
    ?transformEntry(key): value,
};

ExportedWorkspaceSettingsDto _rewriteWorkspaceThemeChainsDto(
  ExportedWorkspaceSettingsDto workspaceSettings, {
  required String? Function(String raw) transformEntry,
}) {
  final theme = workspaceSettings.themeSettings;
  if (theme == null) return workspaceSettings;
  final nextTheme = theme.copyWithShaderChains(
    backgroundShaderChain: theme.backgroundShaderChain != null
        ? _rewriteChainList(theme.backgroundShaderChain!, transformEntry)
        : null,
    foregroundShaderChain: theme.foregroundShaderChain != null
        ? _rewriteChainList(theme.foregroundShaderChain!, transformEntry)
        : null,
  );
  return workspaceSettings.copyWithThemeSettings(nextTheme);
}

List<String> _rewriteChainList(
  List<String> raw,
  String? Function(String raw) transformEntry,
) => <String>[for (final item in raw) ?transformEntry(item)];

String? _rewriteCustomShaderProfileJson(
  String rawJson,
  String? Function(String raw) transformEntry,
) {
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } on FormatException {
    return null;
  }
  if (decoded is! Map<Object?, Object?>) return null;
  final out = <String, Object?>{};
  for (final MapEntry(:key, :value) in decoded.entries) {
    if (key is! String) continue;
    final split = splitShaderPassId(key);
    if (split == null) {
      // Preserve flat legacy profile fields such as uParams0.
      out[key] = value;
      continue;
    }
    final mappedEntry = transformEntry(split.entry);
    if (mappedEntry != null) {
      out['${split.stage}:$mappedEntry'] = value;
    }
  }
  return out.isEmpty ? null : jsonEncode(out);
}
