import 'package:flutter/foundation.dart';

import '../../portability/portability_models.dart';
import '../../portability/settings_portability_service.dart';
import '../../workspace/workspace_overlay_types.dart';
import 'bundle_file_adapter.dart';
import 'settings_transfer_machine.dart';

/// Callback invoked after [SettingsTransferViewModel.applyPickedBundle] writes
/// imported settings/assets to storage so the live workspace reloads them.
typedef OnBundleImportApplied = Future<void> Function(ImportResult result);

/// MVVM ViewModel backing the Export and Import Settings & Shaders modal UI,
/// including `fs_shim` + `diff_match_patch` staged diff review, per-chunk
/// selection, relay conflict resolution, and HSM lifecycle enforcement.
final class SettingsTransferViewModel extends ChangeNotifier {
  final SettingsPortabilityService _service;
  final BundleFileAdapter _fileAdapter;
  final OnBundleImportApplied _onImportApplied;
  final SettingsTransferMachine _machine;
  final bool _ownsMachine;

  /// Whether any open tab has a shader editor with unsaved changes.
  final bool hasDirtyShaderEditor;

  /// Whether `Settings -> Connections` has unsaved draft changes.
  final bool hasUnsavedConnectionsDraft;

  ExportOptions _exportOptions = ExportOptions();
  ImportOptions _importOptions = const ImportOptions();
  ExportPlan? _exportPlan;
  String? _pickedFilename;
  Uint8List? _pickedZipBytes;
  StagedImportPlan? _stagedPlan;
  ImportSelection _selection = ImportSelection();
  String? _selectedDiffPath;
  ImportResult? _lastImportResult;
  String? _lastExportedLocation;
  bool _sensitiveExportConfirmed = false;
  bool _planningOrStaging = false;
  bool _picking = false;
  bool _exporting = false;
  bool _committing = false;
  String? _errorMessage;
  int _planGeneration = 0;
  int _stageGeneration = 0;
  bool _disposed = false;

  /// Creates a [SettingsTransferViewModel].
  SettingsTransferViewModel({
    required this._service,
    required this._fileAdapter,
    required this._onImportApplied,
    SettingsTransferMachine? machine,
    this.hasDirtyShaderEditor = false,
    this.hasUnsavedConnectionsDraft = false,
  }) : _machine = machine ?? SettingsTransferMachine(),
       _ownsMachine = machine == null;

  /// Underlying HSM governing modal states and non-stacking guarantees.
  SettingsTransferMachine get machine => _machine;

  /// Active export safety switches.
  ExportOptions get exportOptions => _exportOptions;

  /// Active import safety switches.
  ImportOptions get importOptions => _importOptions;

  /// Most recent dry-run export plan, or `null` while loading or failed.
  ExportPlan? get exportPlan => _exportPlan;

  /// Leaf filename of the selected `.fterm.zip` for import, if any.
  String? get pickedFilename => _pickedFilename;

  /// Staged in-memory diff plan computed via `fs_shim` and `diff_match_patch`.
  StagedImportPlan? get stagedPlan => _stagedPlan;

  /// Dry-run inspection preview for the selected import archive.
  ImportPreview? get importPreview => _stagedPlan?.preview;

  /// Current user selections (per-file resolution, per-chunk hunks, relay
  /// conflict choices, and unlimited frame-budget approvals).
  ImportSelection get selection => _selection;

  /// Currently focused relative file path in the diff viewer.
  String? get selectedDiffPath => _selectedDiffPath;

  /// Currently focused [StagedFileDiff], if any.
  StagedFileDiff? get selectedFileDiff {
    final plan = _stagedPlan;
    if (plan == null || plan.fileDiffs.isEmpty) return null;
    for (final file in plan.fileDiffs) {
      if (file.path == _selectedDiffPath) return file;
    }
    return plan.fileDiffs.first;
  }

  /// Result from the most recent completed import, if any.
  ImportResult? get lastImportResult => _lastImportResult;

  /// Destination path/filename from the most recent completed export.
  String? get lastExportedLocation => _lastExportedLocation;

  /// Whether the user acknowledged the sensitive-export confirmation gate.
  bool get sensitiveExportConfirmed => _sensitiveExportConfirmed;

  /// Whether an async plan/export/inspect/import operation is running.
  bool get busy =>
      _planningOrStaging ||
      _picking ||
      _exporting ||
      _committing ||
      _machine.isApplying;

  /// Whether the modal may currently be dismissed by the user.
  bool get canDismiss => !busy;

  /// Latest user-visible error message, if any.
  String? get errorMessage => _errorMessage;

  /// Whether the Export action button should be enabled right now.
  bool get canExport {
    if (busy || _exportPlan == null) return false;
    if (_exportOptions.requiresRestrictedPermissions &&
        !_sensitiveExportConfirmed) {
      return false;
    }
    return true;
  }

  /// Whether the Import Accept buttons should be enabled right now.
  bool get canApplyImport =>
      !busy && _pickedZipBytes != null && _stagedPlan != null;

  /// Updates export switches and refreshes the live [exportPlan].
  Future<void> updateExportOptions(ExportOptions next) async {
    if (_disposed || _exporting) return;
    _exportOptions = next;
    if (!next.requiresRestrictedPermissions) {
      _sensitiveExportConfirmed = false;
    }
    _errorMessage = null;
    _notifySafe();
    await refreshExportPlan();
  }

  /// Updates the explicit confirmation checkbox required when exporting
  /// bearer tokens or private CA certs.
  void setSensitiveExportConfirmed(bool confirmed) {
    if (_disposed || _exporting || _sensitiveExportConfirmed == confirmed) {
      return;
    }
    _sensitiveExportConfirmed = confirmed;
    _notifySafe();
  }

  /// Updates import opt-in switches and re-stages the in-memory diff when a
  /// bundle is already loaded.
  Future<void> updateImportOptions(ImportOptions next) async {
    if (_disposed || _picking || _committing || _machine.isApplying) return;
    _importOptions = next;
    _errorMessage = null;
    _notifySafe();
    final bytes = _pickedZipBytes;
    if (bytes != null) {
      await _restageLoadedBundle(bytes);
    }
  }

  /// Selects [path] in the side-by-side / chunk diff viewer.
  void selectDiffFile(String path) {
    if (_disposed || _selectedDiffPath == path) return;
    _selectedDiffPath = path;
    _notifySafe();
  }

  /// Sets the per-file conflict resolution (`overwrite`, `keepBoth`, `skip`).
  void setFileResolution(String path, FileConflictResolution resolution) {
    if (_disposed) return;
    final next = <String, FileConflictResolution>{
      ..._selection.fileResolutions,
      path: resolution,
    };
    _selection = _selection.copyWith(fileResolutions: next);
    _notifySafe();
  }

  /// Toggles an individual `diff_match_patch` hunk for [path].
  void toggleDiffChunk(String path, int chunkIndex, bool selected) {
    if (_disposed) return;
    final current = <int>{...?_selection.selectedChunksByFile[path]};
    if (selected) {
      current.add(chunkIndex);
    } else {
      current.remove(chunkIndex);
    }
    final next = <String, Set<int>>{
      ..._selection.selectedChunksByFile,
      path: current,
    };
    _selection = _selection.copyWith(selectedChunksByFile: next);
    _notifySafe();
  }

  /// Sets the per-profile resolution (`keepLocal`, `replace`, `keepBoth`) for
  /// a conflicting relay connection.
  void setRelayConflictResolution(
    String profileId,
    RelayConflictResolution resolution,
  ) {
    if (_disposed) return;
    final next = <String, RelayConflictResolution>{
      ..._selection.relayResolutions,
      profileId: resolution,
    };
    _selection = _selection.copyWith(relayResolutions: next);
    _notifySafe();
  }

  /// Approves or revokes an `unlimited` GPU frame-budget override for
  /// [shaderName].
  void setUnlimitedShaderApproved(String shaderName, bool approved) {
    if (_disposed) return;
    final next = <String>{..._selection.approvedUnlimitedShaders};
    if (approved) {
      next.add(shaderName);
    } else {
      next.remove(shaderName);
    }
    _selection = _selection.copyWith(approvedUnlimitedShaders: next);
    _notifySafe();
  }

  /// Computes or refreshes [exportPlan] for the current [exportOptions],
  /// guarding against out-of-order concurrent completions via generation token.
  Future<void> refreshExportPlan() async {
    if (_disposed || _exporting) return;
    final gen = ++_planGeneration;
    _planningOrStaging = true;
    _errorMessage = null;
    _notifySafe();
    try {
      final plan = await _service.planExport(
        _exportOptions,
        hasDirtyShaderEditor: hasDirtyShaderEditor,
        hasUnsavedConnectionsDraft: hasUnsavedConnectionsDraft,
      );
      if (_disposed || gen != _planGeneration) return;
      _exportPlan = plan;
    } on Exception catch (error) {
      if (_disposed || gen != _planGeneration) return;
      _exportPlan = null;
      _errorMessage = _formatError(error);
    } finally {
      if (!_disposed && gen == _planGeneration) {
        _planningOrStaging = false;
        _notifySafe();
      }
    }
  }

  /// Builds the `.fterm.zip` bundle and saves it via [_fileAdapter].
  Future<String?> runExport() async {
    if (!canExport) return null;
    _exporting = true;
    _errorMessage = null;
    _notifySafe();
    try {
      final bundle = await _service.buildBundle(
        _exportOptions,
        hasDirtyShaderEditor: hasDirtyShaderEditor,
        hasUnsavedConnectionsDraft: hasUnsavedConnectionsDraft,
      );
      if (_disposed) return null;
      _exportPlan = bundle.plan;
      final savedPath = await _fileAdapter.saveBundleBytes(
        suggestedFilename: bundle.suggestedFilename,
        bytes: bundle.zipBytes,
        restrictPermissions: bundle.plan.requiresRestrictedPermissions,
      );
      if (_disposed) return null;
      _lastExportedLocation = savedPath;
      return savedPath;
    } on Exception catch (error) {
      if (_disposed) return null;
      _errorMessage = _formatError(error);
      return null;
    } finally {
      if (!_disposed) {
        _exporting = false;
        _notifySafe();
      }
    }
  }

  /// Prompts the user to pick a `.fterm.zip` file and stages the in-memory
  /// `fs_shim` + `diff_match_patch` import diff.
  Future<bool> pickAndInspectBundle() async {
    if (_disposed || busy) return false;
    if (!_machine.isOpen) {
      _machine.tryOpen(SettingsTransferMode.importBundle);
    }
    final gen = ++_stageGeneration;
    _picking = true;
    _errorMessage = null;
    _lastImportResult = null;
    _notifySafe();
    try {
      final picked = await _fileAdapter.pickBundleBytes();
      if (_disposed || gen != _stageGeneration || picked == null) return false;
      final preview = await _service.inspectBundle(picked.bytes);
      if (_disposed || gen != _stageGeneration) return false;
      _importOptions = _defaultImportOptionsForPreview(preview);
      final staged = await _service.stageImport(picked.bytes, _importOptions);
      if (_disposed || gen != _stageGeneration) return false;
      _pickedFilename = picked.filename;
      _pickedZipBytes = picked.bytes;
      _applyStagedPlan(staged, resetSelection: true);
      _machine.markBundleStaged();
      return true;
    } on Exception catch (error) {
      if (_disposed || gen != _stageGeneration) return false;
      _clearStagedImportState();
      _errorMessage = _formatError(error);
      return false;
    } finally {
      if (!_disposed && gen == _stageGeneration) {
        _picking = false;
        _notifySafe();
      }
    }
  }

  /// **(a) Accept All**: commits all staged files, all chunks, and approved
  /// unlimited frame budgets (keeping safe `keepBoth` for URL-conflicting
  /// relays unless explicitly overridden).
  Future<ImportResult?> acceptAllImport() {
    final plan = _stagedPlan;
    if (plan == null) return Future<ImportResult?>.value();
    final acceptAll = ImportSelection.acceptAll(plan).copyWith(
      relayResolutions: <String, RelayConflictResolution>{
        for (final conflict in plan.relayConflicts)
          conflict.profileId:
              _selection.relayResolutions[conflict.profileId] ??
              conflict.defaultResolution,
      },
    );
    return _commitWithSelection(acceptAll);
  }

  /// **(b) Accept Selected**: commits only the user-selected files,
  /// `diff_match_patch` chunks, conflict choices, and approved budgets.
  Future<ImportResult?> acceptSelectedImport() =>
      _commitWithSelection(_selection);

  /// Alias for [acceptSelectedImport].
  Future<ImportResult?> applyPickedBundle() => acceptSelectedImport();

  /// **(c) Abort**: discards staged in-memory diff state with zero disk writes.
  void abortImport() {
    if (_disposed || _machine.isApplying) return;
    _clearStagedImportState();
    _errorMessage = null;
    _machine.tryAbort();
    _notifySafe();
  }

  static ImportOptions _defaultImportOptionsForPreview(ImportPreview preview) =>
      ImportOptions(
        applyAuthTokens: preview.hasAuthTokens,
        applyPrivateCaCerts: preview.caCertNames.isNotEmpty,
      );

  Future<void> _restageLoadedBundle(Uint8List bytes) async {
    if (_disposed || _picking || _committing || _machine.isApplying) return;
    final gen = ++_stageGeneration;
    _planningOrStaging = true;
    _errorMessage = null;
    _notifySafe();
    try {
      final staged = await _service.stageImport(bytes, _importOptions);
      if (_disposed || gen != _stageGeneration) return;
      _applyStagedPlan(staged, resetSelection: false);
      _machine.markBundleStaged();
    } on Exception catch (error) {
      if (_disposed || gen != _stageGeneration) return;
      _errorMessage = _formatError(error);
    } finally {
      if (!_disposed && gen == _stageGeneration) {
        _planningOrStaging = false;
        _notifySafe();
      }
    }
  }

  void _applyStagedPlan(
    StagedImportPlan staged, {
    required bool resetSelection,
  }) {
    _stagedPlan = staged;
    final defaults = ImportSelection.defaultsFor(staged);
    if (resetSelection) {
      _selection = defaults;
    } else {
      _selection = defaults.copyWith(
        relayResolutions: <String, RelayConflictResolution>{
          ...defaults.relayResolutions,
          for (final entry in _selection.relayResolutions.entries)
            if (defaults.relayResolutions.containsKey(entry.key))
              entry.key: entry.value,
        },
        approvedUnlimitedShaders: _selection.approvedUnlimitedShaders,
      );
    }
    final validPaths = <String>{for (final file in staged.fileDiffs) file.path};
    if (_selectedDiffPath == null || !validPaths.contains(_selectedDiffPath)) {
      _selectedDiffPath = staged.fileDiffs.isNotEmpty
          ? staged.fileDiffs.first.path
          : null;
    }
  }

  Future<ImportResult?> _commitWithSelection(ImportSelection selection) async {
    final bytes = _pickedZipBytes;
    if (!canApplyImport || bytes == null) return null;
    if (_machine.state == .closed) {
      _machine.tryOpen(SettingsTransferMode.importBundle);
      _machine.markBundleStaged();
    } else if (_machine.state == .pickingImport) {
      _machine.markBundleStaged();
    }
    if (!_machine.tryBeginApply()) return null;

    _committing = true;
    _errorMessage = null;
    _notifySafe();
    try {
      final result = await _service.applyStagedImport(
        bytes,
        _importOptions,
        selection,
      );
      if (_disposed) return null;
      await _onImportApplied(result);
      if (_disposed) return null;
      _lastImportResult = result;
      if (result.restartRequired) {
        _clearStagedImportState();
        _machine.markApplyCompletedAwaitingClose();
      } else {
        _machine.markApplySucceeded();
      }
      return result;
    } on Exception catch (error) {
      if (_disposed) return null;
      _machine.markApplyFailed();
      _errorMessage = _formatError(error);
      return null;
    } finally {
      if (!_disposed) {
        _committing = false;
        _notifySafe();
      }
    }
  }

  void _clearStagedImportState() {
    _pickedFilename = null;
    _pickedZipBytes = null;
    _stagedPlan = null;
    _selection = ImportSelection();
    _selectedDiffPath = null;
  }

  static String _formatError(Exception error) => switch (error) {
    final PortabilityException e when e.message.isNotEmpty => e.message,
    final FormatException e when e.message.isNotEmpty => e.message,
    _ => '$error',
  };

  void _notifySafe() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_ownsMachine) {
      _machine.forceCloseOnDispose();
    }
    super.dispose();
  }
}
