import 'dart:typed_data';

/// Security and portability category for a single settings JSON key.
enum FieldClass {
  /// Safe cross-machine user preference (always exported and imported).
  portable,

  /// Path or asset reference rewritten into a bundle token on export/import.
  pathRef,

  /// Host-specific setting (GPU, window geometry, shell, gcloud path).
  machineLocal,

  /// Security-posture setting (CLI shader policies, clipboard/OSC52, Kitty media).
  securityPosture,

  /// Sensitive credential or auth material (gated or hard-excluded).
  secret,

  /// Host-internal state (release caches, update ETags, trusted CLI hashes).
  internal,
}

/// Typed failure hierarchy for settings/shader bundle export and import.
sealed class PortabilityException implements Exception {
  /// Human-readable error description.
  final String message;

  /// Creates a [PortabilityException].
  const PortabilityException(this.message);

  @override
  String toString() => '$runtimeType: $message';
}

/// Thrown when an archive, manifest, JSON payload, or PEM input is malformed
/// or violates schema version / integrity constraints.
final class PortabilityFormatException extends PortabilityException {
  /// Creates a [PortabilityFormatException].
  const PortabilityFormatException(super.message);
}

/// Thrown when a security invariant is violated (for example, an excluded
/// secret detected by the runtime canary or a private key inside a CA file).
final class PortabilitySecurityException extends PortabilityException {
  /// Creates a [PortabilitySecurityException].
  const PortabilitySecurityException(super.message);
}

/// Thrown when reading or persisting a shader, theme, wallpaper, or CA asset
/// fails during export or import.
final class PortabilityAssetException extends PortabilityException {
  /// Optional asset identifier or path associated with the failure.
  final String? assetKey;

  /// Creates a [PortabilityAssetException].
  const PortabilityAssetException(super.message, {this.assetKey});

  @override
  String toString() => assetKey == null
      ? 'PortabilityAssetException: $message'
      : 'PortabilityAssetException($assetKey): $message';
}

/// User-selected switches controlling what enters an exported `.fterm.zip`.
final class ExportOptions {
  /// Whether to bundle user-installed themes (`true` initially).
  final bool includeUserThemes;

  /// Whether to bundle the configured background wallpaper (`false` initially).
  final bool includeWallpaper;

  /// Whether to export machine-local settings (shell, GPU, geometry, decorations).
  final bool includeMachineLocal;

  /// Whether to export security-posture settings (CLI shader, clipboard, Kitty).
  final bool includeSecurityPosture;

  /// Whether to export saved relay connection profiles (without bearer tokens).
  final bool includeRelayEndpoints;

  /// Whether to include relay bearer tokens (`clientToken` / `casterToken`).
  ///
  /// Requires [includeRelayEndpoints] to be `true`.
  final bool includeAuthTokens;

  /// Whether to bundle public `CERTIFICATE`-only PEM files referenced by
  /// `tlsCaPath` on saved relay profiles.
  final bool includePrivateCaCerts;

  /// Creates immutable [ExportOptions], throwing [ArgumentError] if
  /// [includeAuthTokens] is enabled without [includeRelayEndpoints].
  ExportOptions({
    this.includeUserThemes = true,
    this.includeWallpaper = false,
    this.includeMachineLocal = false,
    this.includeSecurityPosture = false,
    this.includeRelayEndpoints = false,
    this.includeAuthTokens = false,
    this.includePrivateCaCerts = false,
  }) {
    if (includeAuthTokens && !includeRelayEndpoints) {
      throw ArgumentError.value(
        includeAuthTokens,
        'includeAuthTokens',
        'includeAuthTokens requires includeRelayEndpoints to be true.',
      );
    }
  }

  /// Whether the exported archive requires private (`0600` / user ACL) output.
  bool get requiresRestrictedPermissions =>
      includeAuthTokens || includePrivateCaCerts;

  /// Returns a copy with overridden switches.
  ///
  /// Disabling [includeRelayEndpoints] automatically clears [includeAuthTokens].
  ExportOptions copyWith({
    bool? includeUserThemes,
    bool? includeWallpaper,
    bool? includeMachineLocal,
    bool? includeSecurityPosture,
    bool? includeRelayEndpoints,
    bool? includeAuthTokens,
    bool? includePrivateCaCerts,
  }) {
    final nextRelay = includeRelayEndpoints ?? this.includeRelayEndpoints;
    final nextTokens = nextRelay
        ? (includeAuthTokens ?? this.includeAuthTokens)
        : false;
    return ExportOptions(
      includeUserThemes: includeUserThemes ?? this.includeUserThemes,
      includeWallpaper: includeWallpaper ?? this.includeWallpaper,
      includeMachineLocal: includeMachineLocal ?? this.includeMachineLocal,
      includeSecurityPosture:
          includeSecurityPosture ?? this.includeSecurityPosture,
      includeRelayEndpoints: nextRelay,
      includeAuthTokens: nextTokens,
      includePrivateCaCerts:
          includePrivateCaCerts ?? this.includePrivateCaCerts,
    );
  }
}

/// User-selected switches controlling how an imported `.fterm.zip` is applied.
final class ImportOptions {
  /// Whether to apply `machineLocal` settings (shell, GPU, geometry, decorations).
  final bool applyMachineLocal;

  /// Whether to apply `securityPosture` settings (CLI shader, clipboard, Kitty).
  final bool applySecurityPosture;

  /// Whether to merge bundled relay connection profiles (if present).
  final bool applyRelayConnections;

  /// Whether to apply bundled relay bearer tokens (if present and
  /// [applyRelayConnections] is `true`).
  final bool applyAuthTokens;

  /// Whether to install bundled CA PEM certificates on Desktop (if present and
  /// [applyRelayConnections] is `true`).
  final bool applyPrivateCaCerts;

  /// Whether to import bundled custom shaders.
  final bool applyShaders;

  /// Whether to merge bundled user themes.
  final bool applyUserThemes;

  /// Whether to import the bundled wallpaper (if present).
  final bool applyWallpaper;

  /// Creates immutable [ImportOptions] with fail-closed security defaults.
  const ImportOptions({
    this.applyMachineLocal = false,
    this.applySecurityPosture = false,
    this.applyRelayConnections = true,
    this.applyAuthTokens = false,
    this.applyPrivateCaCerts = false,
    this.applyShaders = true,
    this.applyUserThemes = true,
    this.applyWallpaper = true,
  });

  /// Returns a copy with overridden import switches.
  ImportOptions copyWith({
    bool? applyMachineLocal,
    bool? applySecurityPosture,
    bool? applyRelayConnections,
    bool? applyAuthTokens,
    bool? applyPrivateCaCerts,
    bool? applyShaders,
    bool? applyUserThemes,
    bool? applyWallpaper,
  }) {
    final nextRelay = applyRelayConnections ?? this.applyRelayConnections;
    return ImportOptions(
      applyMachineLocal: applyMachineLocal ?? this.applyMachineLocal,
      applySecurityPosture: applySecurityPosture ?? this.applySecurityPosture,
      applyRelayConnections: nextRelay,
      applyAuthTokens: nextRelay
          ? (applyAuthTokens ?? this.applyAuthTokens)
          : false,
      applyPrivateCaCerts: nextRelay
          ? (applyPrivateCaCerts ?? this.applyPrivateCaCerts)
          : false,
      applyShaders: applyShaders ?? this.applyShaders,
      applyUserThemes: applyUserThemes ?? this.applyUserThemes,
      applyWallpaper: applyWallpaper ?? this.applyWallpaper,
    );
  }
}

/// Describes a field or asset omitted during export and why it was excluded.
final class OmittedField {
  /// Settings key or asset label.
  final String key;

  /// Short machine- and user-readable omission reason.
  final String reason;

  /// Creates an [OmittedField].
  const OmittedField({required this.key, required this.reason});
}

/// Severity level for non-fatal export/import audit warnings.
enum PortabilityWarningSeverity {
  /// Informational notice (for example, a skipped Web CA certificate).
  info,

  /// Security or posture caution surfaced before confirming transfer.
  caution,
}

/// Non-fatal audit notice surfaced in [ExportPlan], [ImportPreview], or
/// [ImportResult].
final class PortabilityWarning {
  /// Machine-readable warning code.
  final String code;

  /// Human-readable explanation.
  final String message;

  /// Visual severity indicator.
  final PortabilityWarningSeverity severity;

  /// Creates a [PortabilityWarning].
  const PortabilityWarning({
    required this.code,
    required this.message,
    this.severity = .caution,
  });
}

/// Dry-run audit report produced before encoding a `.fterm.zip` bundle.
final class ExportPlan {
  /// Number of `FtermPreferences` keys included.
  final int preferenceKeyCount;

  /// Number of `CastWorkspaceSettings` keys included.
  final int workspaceSettingKeyCount;

  /// Safe shader filenames queued for export.
  final List<String> shaderNames;

  /// Number of user themes queued for export.
  final int userThemeCount;

  /// Whether a wallpaper image will be bundled.
  final bool includesWallpaper;

  /// Number of relay profiles queued for export.
  final int relayProfileCount;

  /// Number of profiles whose bearer tokens will be exported.
  final int exportedAuthTokenProfileCount;

  /// Safe CA PEM filenames queued for export.
  final List<String> caCertNames;

  /// Fields or assets intentionally excluded from the export.
  final List<OmittedField> omitted;

  /// Audit warnings (dirty editors, suspicious patterns, skipped assets).
  final List<PortabilityWarning> warnings;

  /// Whether output file should be written with restricted permissions.
  final bool requiresRestrictedPermissions;

  /// Creates an immutable [ExportPlan].
  ExportPlan({
    required this.preferenceKeyCount,
    required this.workspaceSettingKeyCount,
    required List<String> shaderNames,
    required this.userThemeCount,
    required this.includesWallpaper,
    required this.relayProfileCount,
    required this.exportedAuthTokenProfileCount,
    required List<String> caCertNames,
    required List<OmittedField> omitted,
    required List<PortabilityWarning> warnings,
    required this.requiresRestrictedPermissions,
  }) : shaderNames = List<String>.unmodifiable(shaderNames),
       caCertNames = List<String>.unmodifiable(caCertNames),
       omitted = List<OmittedField>.unmodifiable(omitted),
       warnings = List<PortabilityWarning>.unmodifiable(warnings);
}

/// Final encoded `.fterm.zip` archive bytes and matching audit plan.
final class ExportBundleOutput {
  /// Suggested default output filename (for example `fterm-export-20261223.fterm.zip`).
  final String suggestedFilename;

  /// Encoded ZIP archive bytes.
  final Uint8List zipBytes;

  /// Audit plan matching the serialized archive.
  final ExportPlan plan;

  /// Creates an [ExportBundleOutput].
  const ExportBundleOutput({
    required this.suggestedFilename,
    required this.zipBytes,
    required this.plan,
  });
}

/// Dry-run inspection summary for a decoded `.fterm.zip` archive.
final class ImportPreview {
  /// Version of `fterm` that created the archive.
  final String sourceAppVersion;

  /// Source host platform (`windows`, `macos`, `linux`, `web`).
  final String sourcePlatform;

  /// UTC export timestamp from the manifest.
  final DateTime exportedAtUtc;

  /// Number of preference keys carried in the bundle.
  final int preferenceKeyCount;

  /// Number of workspace setting keys carried in the bundle.
  final int workspaceSettingKeyCount;

  /// Bundled custom shader names.
  final List<String> shaderNames;

  /// Shaders that collide with an existing local file of different content.
  final List<String> collidingShaderNames;

  /// Bundled shaders containing `// @fterm-frame-budget: off|unlimited|none`.
  final List<String> unlimitedFrameBudgetShaders;

  /// Number of bundled user themes.
  final int userThemeCount;

  /// Whether the bundle carries a wallpaper image.
  final bool hasWallpaper;

  /// Number of bundled relay connection profiles.
  final int relayProfileCount;

  /// Whether any bundled relay profile carries bearer tokens.
  final bool hasAuthTokens;

  /// Safe CA PEM filenames bundled under `certs/`.
  final List<String> caCertNames;

  /// Machine-local setting keys present in the bundle (gated behind opt-in).
  final List<String> machineLocalKeys;

  /// Security-posture setting keys present in the bundle (gated behind opt-in).
  final List<String> securityPostureKeys;

  /// Native-boot keys whose changes require an application restart.
  final List<String> restartRequiredKeys;

  /// Fields omitted when the bundle was exported.
  final List<OmittedField> omittedAtExport;

  /// Audit warnings for the user before applying the import.
  final List<PortabilityWarning> warnings;

  /// Creates an immutable [ImportPreview].
  ImportPreview({
    required this.sourceAppVersion,
    required this.sourcePlatform,
    required this.exportedAtUtc,
    required this.preferenceKeyCount,
    required this.workspaceSettingKeyCount,
    required List<String> shaderNames,
    required List<String> collidingShaderNames,
    required List<String> unlimitedFrameBudgetShaders,
    required this.userThemeCount,
    required this.hasWallpaper,
    required this.relayProfileCount,
    required this.hasAuthTokens,
    required List<String> caCertNames,
    required List<String> machineLocalKeys,
    required List<String> securityPostureKeys,
    required List<String> restartRequiredKeys,
    required List<OmittedField> omittedAtExport,
    required List<PortabilityWarning> warnings,
  }) : shaderNames = List<String>.unmodifiable(shaderNames),
       collidingShaderNames = List<String>.unmodifiable(collidingShaderNames),
       unlimitedFrameBudgetShaders = List<String>.unmodifiable(
         unlimitedFrameBudgetShaders,
       ),
       caCertNames = List<String>.unmodifiable(caCertNames),
       machineLocalKeys = List<String>.unmodifiable(machineLocalKeys),
       securityPostureKeys = List<String>.unmodifiable(securityPostureKeys),
       restartRequiredKeys = List<String>.unmodifiable(restartRequiredKeys),
       omittedAtExport = List<OmittedField>.unmodifiable(omittedAtExport),
       warnings = List<PortabilityWarning>.unmodifiable(warnings);
}

/// Summary returned after an import apply operation completes.
final class ImportResult {
  /// Number of custom shaders newly written or reused.
  final int shadersImported;

  /// Number of user themes merged into local theme storage.
  final int themesImported;

  /// Whether a wallpaper image was imported.
  final bool wallpaperImported;

  /// Number of relay profiles merged into `fterm.relay_connections.v2`.
  final int relayConnectionsImported;

  /// Number of CA PEM files installed into `<configDir>/certs/`.
  final int caCertsInstalled;

  /// Whether native-boot settings changed and require restarting `fterm`.
  final bool restartRequired;

  /// Non-fatal warnings recorded during apply.
  final List<PortabilityWarning> warnings;

  /// Creates an immutable [ImportResult].
  ImportResult({
    required this.shadersImported,
    required this.themesImported,
    required this.wallpaperImported,
    required this.relayConnectionsImported,
    required this.caCertsInstalled,
    required this.restartRequired,
    required List<PortabilityWarning> warnings,
  }) : warnings = List<PortabilityWarning>.unmodifiable(warnings);
}

/// Per-file resolution chosen by the user when an imported file collides with
/// a different existing file (case-insensitively) on disk.
enum FileConflictResolution {
  /// Replace the existing file with the staged/selected incoming content.
  overwrite,

  /// Keep the existing file and save the incoming file under `<stem>-<sha8><ext>`.
  keepBoth,

  /// Skip importing this file and leave the local copy untouched.
  skip,
}

/// Per-profile resolution chosen by the user when an imported relay profile
/// collides on `id` with an existing local relay profile.
enum RelayConflictResolution {
  /// Keep Machine B's local profile, endpoint, and tokens untouched.
  keepLocal,

  /// Replace the local profile with the imported endpoint (clearing host tokens
  /// and `autoConnect` unless explicitly matching or opted in).
  replace,

  /// Option C: keep Machine B's local profile untouched and import Machine A's
  /// profile under a new non-colliding ID and name (`autoConnect: false`).
  keepBoth,
}

/// Category of a staged file inside the in-memory `fs_shim` diff view.
enum StagedFileCategory {
  /// Pretty-printed `settings.json` (preferences, workspace settings, relays).
  settings,

  /// Custom `.glsl` or `.frag` shader file under `shaders/`.
  shader,

  /// Bundled `themes/user_themes.json` user theme catalog entries.
  themes,

  /// Public `CERTIFICATE`-only PEM file under `certs/`.
  caCert,

  /// Binary wallpaper image under `wallpaper/`.
  wallpaper,
}

/// Change classification of a staged settings-folder file.
enum StagedChangeKind {
  /// New file that does not exist locally.
  added,

  /// Existing file whose content differs from the incoming bundle.
  modified,

  /// Existing file colliding by name (including case-insensitive NTFS/APFS
  /// match) with a different SHA-256 hash.
  collision,

  /// Identical content already exists locally.
  unchanged,
}

/// Operation kind for a single `diff_match_patch` segment.
enum DiffOp {
  /// Context text identical on both sides.
  equal,

  /// Text removed from the local file.
  delete,

  /// Text inserted from the incoming bundle.
  insert,
}

/// One typed span inside a [StagedDiffChunk].
final class StagedDiffSegment {
  /// Operation (`equal`, `delete`, `insert`).
  final DiffOp op;

  /// Raw text content of this span.
  final String text;

  /// Creates a [StagedDiffSegment].
  const StagedDiffSegment({required this.op, required this.text});
}

/// One selectable line-aligned `diff_match_patch` hunk inside a text
/// [StagedFileDiff].
final class StagedDiffChunk {
  /// Zero-based index of this hunk within its parent file diff.
  final int index;

  /// One-based starting line number in the local file.
  final int oldStartLine;

  /// Number of local file lines covered by this hunk.
  final int oldLineCount;

  /// One-based starting line number in the incoming file.
  final int newStartLine;

  /// Number of incoming file lines covered by this hunk.
  final int newLineCount;

  /// Number of leading display-only unchanged context lines in [segments].
  final int leadingContextCount;

  /// Number of trailing display-only unchanged context lines in [segments].
  final int trailingContextCount;

  /// Unified-style hunk range summary (for example `@@ -10,4 +10,5 @@`).
  final String header;

  /// Serialized patch representation for diagnostics or fallback tooling.
  final String patchText;

  /// Ordered line-level diff spans belonging to this chunk (including context).
  final List<StagedDiffSegment> segments;

  /// One-based starting line number of the changed lines (excluding leading
  /// display context) in the local file.
  int get changeOldStartLine => oldStartLine + leadingContextCount;

  /// Number of local lines replaced by this hunk (excluding display context).
  int get changeOldLineCount =>
      (oldLineCount - leadingContextCount - trailingContextCount).clamp(
        0,
        oldLineCount,
      );

  /// Creates an immutable [StagedDiffChunk].
  StagedDiffChunk({
    required this.index,
    this.oldStartLine = 1,
    this.oldLineCount = 0,
    this.newStartLine = 1,
    this.newLineCount = 0,
    this.leadingContextCount = 0,
    this.trailingContextCount = 0,
    required this.header,
    this.patchText = '',
    required List<StagedDiffSegment> segments,
  }) : segments = List<StagedDiffSegment>.unmodifiable(segments);
}

/// Staged file entry inside the `fs_shim` in-memory settings-folder snapshot.
final class StagedFileDiff {
  /// Relative bundle path (for example `settings.json` or `shaders/crt.glsl`).
  final String path;

  /// Logical settings-folder category.
  final StagedFileCategory category;

  /// Whether this file is added, modified, colliding, or unchanged.
  final StagedChangeKind changeKind;

  /// Whether the file is binary (no line/chunk text diff).
  final bool isBinary;

  /// Exact existing filename on disk when colliding (preserves host casing).
  final String? existingDiskName;

  /// Precomputed `<stem>-<sha8><ext>` filename when `keepBoth` is selected.
  final String? suffixedCollisionName;

  /// SHA-256 hex digest of the local file, or `null` if added.
  final String? currentSha256;

  /// SHA-256 hex digest of the incoming file.
  final String incomingSha256;

  /// Local UTF-8 text loaded from the settings folder (`null` for binary or new).
  final String? currentText;

  /// Proposed incoming UTF-8 text (`null` for binary files).
  final String? incomingText;

  /// Selectable `diff_match_patch` chunks for modified/colliding text files.
  final List<StagedDiffChunk> chunks;

  /// Recommended default conflict resolution for this file.
  final FileConflictResolution defaultResolution;

  /// Creates an immutable [StagedFileDiff].
  StagedFileDiff({
    required this.path,
    required this.category,
    required this.changeKind,
    required this.isBinary,
    this.existingDiskName,
    this.suffixedCollisionName,
    this.currentSha256,
    required this.incomingSha256,
    this.currentText,
    this.incomingText,
    List<StagedDiffChunk> chunks = const <StagedDiffChunk>[],
    this.defaultResolution = .overwrite,
  }) : chunks = List<StagedDiffChunk>.unmodifiable(chunks);
}

/// Relay connection conflict surfaced before committing an import.
final class RelayProfileConflict {
  /// Colliding profile identifier.
  final String profileId;

  /// Local profile display name.
  final String localName;

  /// Incoming profile display name.
  final String incomingName;

  /// Local normalized relay server URL.
  final String localServerUrl;

  /// Incoming normalized relay server URL.
  final String incomingServerUrl;

  /// Whether the normalized server URL differs between local and incoming.
  final bool urlChanged;

  /// Whether the local profile holds saved bearer tokens.
  final bool localHasTokens;

  /// Whether the incoming profile requests `autoConnect: true`.
  final bool incomingAutoConnect;

  /// Recommended default resolution (`keepBoth` when URL differs).
  final RelayConflictResolution defaultResolution;

  /// Creates a [RelayProfileConflict].
  const RelayProfileConflict({
    required this.profileId,
    required this.localName,
    required this.incomingName,
    required this.localServerUrl,
    required this.incomingServerUrl,
    required this.urlChanged,
    required this.localHasTokens,
    required this.incomingAutoConnect,
    required this.defaultResolution,
  });
}

/// Approval item for a shader that relaxes the GPU slow-frame watchdog.
final class UnlimitedBudgetApproval {
  /// Shader filename or identifier.
  final String shaderName;

  /// Source of the relaxation (`glsl_directive` or `preference_override`).
  final String source;

  /// Creates an [UnlimitedBudgetApproval].
  const UnlimitedBudgetApproval({
    required this.shaderName,
    required this.source,
  });
}

/// Complete in-memory staged import plan computed via `fs_shim` and
/// `diff_match_patch` before any disk writes occur.
final class StagedImportPlan {
  /// Dry-run bundle summary metadata.
  final ImportPreview preview;

  /// Staged file diffs rooted strictly in the settings folder.
  final List<StagedFileDiff> fileDiffs;

  /// Detected relay profile ID/URL conflicts needing user resolution.
  final List<RelayProfileConflict> relayConflicts;

  /// Shaders relaxing the GPU slow-frame watchdog for explicit user approval.
  final List<UnlimitedBudgetApproval> unlimitedBudgetApprovals;

  /// Creates an immutable [StagedImportPlan].
  StagedImportPlan({
    required this.preview,
    required List<StagedFileDiff> fileDiffs,
    required List<RelayProfileConflict> relayConflicts,
    required List<UnlimitedBudgetApproval> unlimitedBudgetApprovals,
  }) : fileDiffs = List<StagedFileDiff>.unmodifiable(fileDiffs),
       relayConflicts = List<RelayProfileConflict>.unmodifiable(relayConflicts),
       unlimitedBudgetApprovals = List<UnlimitedBudgetApproval>.unmodifiable(
         unlimitedBudgetApprovals,
       );

  /// Whether at least one file has pending changes.
  bool get hasChanges => fileDiffs.any((diff) => diff.changeKind != .unchanged);
}

/// User selections accumulated in the diff review modal for Accept All or
/// Accept Selected (chunk by chunk).
final class ImportSelection {
  /// Per-file conflict resolution keyed by relative bundle path.
  final Map<String, FileConflictResolution> fileResolutions;

  /// Selected chunk indices per relative bundle path (when a path is absent,
  /// all chunks in that file are selected).
  final Map<String, Set<int>> selectedChunksByFile;

  /// Per-relay-profile conflict resolution keyed by `profile.id.value`.
  final Map<String, RelayConflictResolution> relayResolutions;

  /// Shader names whose `unlimited` frame budget override the user approved.
  final Set<String> approvedUnlimitedShaders;

  /// Creates an immutable [ImportSelection].
  ImportSelection({
    Map<String, FileConflictResolution> fileResolutions =
        const <String, FileConflictResolution>{},
    Map<String, Set<int>> selectedChunksByFile = const <String, Set<int>>{},
    Map<String, RelayConflictResolution> relayResolutions =
        const <String, RelayConflictResolution>{},
    Set<String> approvedUnlimitedShaders = const <String>{},
  }) : fileResolutions = Map<String, FileConflictResolution>.unmodifiable(
         fileResolutions,
       ),
       selectedChunksByFile = Map<String, Set<int>>.unmodifiable(
         <String, Set<int>>{
           for (final MapEntry(:key, :value) in selectedChunksByFile.entries)
             key: Set<int>.unmodifiable(value),
         },
       ),
       relayResolutions = Map<String, RelayConflictResolution>.unmodifiable(
         relayResolutions,
       ),
       approvedUnlimitedShaders = Set<String>.unmodifiable(
         approvedUnlimitedShaders,
       );

  /// Builds default safe selections for [plan]: keeps colliding files as
  /// `keepBoth`, keeps URL-conflicting relays as Option C `keepBoth`, selects
  /// all non-conflicting chunks, and leaves unlimited frame-budget overrides
  /// unchecked until approved.
  factory ImportSelection.defaultsFor(StagedImportPlan plan) => ImportSelection(
    fileResolutions: <String, FileConflictResolution>{
      for (final file in plan.fileDiffs) file.path: file.defaultResolution,
    },
    selectedChunksByFile: <String, Set<int>>{
      for (final file in plan.fileDiffs)
        if (file.chunks.isNotEmpty)
          file.path: <int>{for (final chunk in file.chunks) chunk.index},
    },
    relayResolutions: <String, RelayConflictResolution>{
      for (final conflict in plan.relayConflicts)
        conflict.profileId: conflict.defaultResolution,
    },
  );

  /// Builds an "Accept All" selection: applies all files, all chunks, and
  /// approves unlimited frame budgets, while keeping safe `keepBoth` defaults
  /// for URL-conflicting relay profiles unless overridden.
  factory ImportSelection.acceptAll(StagedImportPlan plan) => ImportSelection(
    fileResolutions: <String, FileConflictResolution>{
      for (final file in plan.fileDiffs)
        file.path: file.changeKind == .collision
            ? .overwrite
            : file.defaultResolution,
    },
    selectedChunksByFile: <String, Set<int>>{
      for (final file in plan.fileDiffs)
        if (file.chunks.isNotEmpty)
          file.path: <int>{for (final chunk in file.chunks) chunk.index},
    },
    relayResolutions: <String, RelayConflictResolution>{
      for (final conflict in plan.relayConflicts)
        conflict.profileId: conflict.defaultResolution,
    },
    approvedUnlimitedShaders: <String>{
      for (final item in plan.unlimitedBudgetApprovals) item.shaderName,
    },
  );

  /// Returns a copy with updated selection maps.
  ImportSelection copyWith({
    Map<String, FileConflictResolution>? fileResolutions,
    Map<String, Set<int>>? selectedChunksByFile,
    Map<String, RelayConflictResolution>? relayResolutions,
    Set<String>? approvedUnlimitedShaders,
  }) => ImportSelection(
    fileResolutions: fileResolutions ?? this.fileResolutions,
    selectedChunksByFile: selectedChunksByFile ?? this.selectedChunksByFile,
    relayResolutions: relayResolutions ?? this.relayResolutions,
    approvedUnlimitedShaders:
        approvedUnlimitedShaders ?? this.approvedUnlimitedShaders,
  );
}
