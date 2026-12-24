import 'dart:async' show unawaited;

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show DroppedFileSource;

import 'relay_connection_models.dart';
import 'workspace_overlay_types.dart';

enum _OverlayState {
  root,
  closed,
  open,
  sessionPicker,
  settings,
  stats,
  rename,
  help,
  thanks,
  aboutGroup,
  about,
  feedback,
  licenses,
  fileUpload,
  whatsNew,
  commandPalette,
}

enum _OverlayEvent { open, dismiss, cancelFileUpload }

/// Hierarchical state machine governing active `fterm` workspace overlays,
/// preview snapshot lifecycles, staged drag-and-drop uploads, settings section
/// memory, and Command Palette MRU history.
///
/// All transitions run synchronously in a single `Machine.handle` step with no
/// deferred or re-entrant events. [activeOverlay] is always updated to the
/// post-transition value before any external callback is invoked.
final class WorkspaceOverlayMachine {
  static const int _maxRecentCommands = 20;

  static const List<FtermOverlay> _aboutGroupOverlays = [
    FtermOverlay.about,
    FtermOverlay.feedback,
    FtermOverlay.licenses,
  ];

  final void Function() _onDisarmLeader;
  final void Function() _onEnsureAboutInitialized;
  final void Function() _onEnsureLicensesLoaded;
  final void Function() _onCaptureWhatsNewSnapshot;
  final void Function() _onClearWhatsNewSnapshot;
  final void Function() _onCaptureCommandPaletteSnapshot;
  final void Function() _onCommitCommandPalettePreview;
  final void Function() _onRollbackCommandPalettePreview;
  final void Function(RelayConnectionId? connectionId)
  _onCancelUploadCoordinator;

  late final Machine<_OverlayState, _OverlayEvent> _machine;

  FtermOverlay _activeOverlay = FtermOverlay.none;
  FtermSettingsSection _lastSettingsSection = FtermSettingsSection.interface;
  FtermSettingsSection? _requestedSettingsSection;
  String? _requestedSettingsPanelId;
  SettingsTransferMode? _requestedSettingsTransferMode;
  String? _requestedAutoColorTitle;
  String? _requestedAutoColorTabId;
  String? _requestedAutoShaderTitle;
  String? _requestedAutoShaderTabId;
  String? _requestedCommandPaletteInput;
  final List<String> _recentCommandIds = <String>[];
  List<DroppedFileSource> _pendingUploadFiles = const <DroppedFileSource>[];
  RemoteSessionRef? _stagedUploadSessionRef;
  bool _commandPalettePreviewCommitted = false;
  bool _disposing = false;
  bool _disposed = false;

  /// Creates and starts a [WorkspaceOverlayMachine] in [FtermOverlay.none].
  WorkspaceOverlayMachine({
    required this._onDisarmLeader,
    required this._onEnsureAboutInitialized,
    required this._onEnsureLicensesLoaded,
    required this._onCaptureWhatsNewSnapshot,
    required this._onClearWhatsNewSnapshot,
    required this._onCaptureCommandPaletteSnapshot,
    required this._onCommitCommandPalettePreview,
    required this._onRollbackCommandPalettePreview,
    required this._onCancelUploadCoordinator,
  }) {
    final blueprint = MachineBlueprint<_OverlayState, _OverlayEvent>(
      name: 'fterm-workspace-overlay',
      root: .composite(
        id: .root,
        initial: .closed,
        on: {.cancelFileUpload: .to(action: _onCancelUpload)},
        children: [_buildClosedState(), _buildOpenState()],
      ),
    );
    final (compiled, errors) = blueprint.compile();
    assert(errors.isEmpty, 'WorkspaceOverlayMachine blueprint errors: $errors');
    _machine = compiled!..start();
  }

  /// Currently active modal overlay (`FtermOverlay.none` when closed).
  FtermOverlay get activeOverlay => _activeOverlay;

  /// Last sidebar section selected in [FtermOverlay.settings] during this
  /// session (defaults to [FtermSettingsSection.interface]).
  FtermSettingsSection get lastSettingsSection => _lastSettingsSection;

  /// Session-only recently executed Command Palette command IDs, newest first
  /// (capped at 20 entries).
  List<String> get recentCommandIds =>
      List<String>.unmodifiable(_recentCommandIds);

  /// Unmodifiable list of files staged for [FtermOverlay.fileUpload].
  List<DroppedFileSource> get pendingUploadFiles => _pendingUploadFiles;

  /// Composite remote session reference pinned when files were staged for
  /// upload, or `null`.
  RemoteSessionRef? get stagedUploadSessionRef => _stagedUploadSessionRef;

  /// Transitions to [overlay], returning `true` when the active overlay changed.
  ///
  /// Returns `false` without invoking callbacks if already disposed or if
  /// [activeOverlay] is already [overlay].
  bool open(FtermOverlay overlay) {
    if (_disposed || _activeOverlay == overlay) return false;
    _activeOverlay = overlay;
    unawaited(_machine.handle(.open, overlay));
    return true;
  }

  /// Opens [FtermOverlay.settings] focused on [initialSection], optional
  /// [initialPanelId], optional [initialAutoColorTitle] /
  /// [initialAutoColorTabId] (to open the Auto-Color Rule modal pre-filled
  /// for a tab), and optional [initialAutoShaderTitle] /
  /// [initialAutoShaderTabId] (to open the Auto-Shader Rule modal pre-filled
  /// for a tab).
  ///
  /// Returns `false` if already disposed; otherwise returns `true`.
  bool openSettings({
    FtermSettingsSection initialSection = FtermSettingsSection.interface,
    String? initialPanelId,
    SettingsTransferMode? transferMode,
    String? initialAutoColorTitle,
    String? initialAutoColorTabId,
    String? initialAutoShaderTitle,
    String? initialAutoShaderTabId,
  }) {
    if (_disposed) return false;
    _requestedSettingsSection = initialSection;
    _requestedSettingsPanelId = initialPanelId;
    _requestedSettingsTransferMode = transferMode;
    _requestedAutoColorTitle = initialAutoColorTitle;
    _requestedAutoColorTabId = initialAutoColorTabId;
    _requestedAutoShaderTitle = initialAutoShaderTitle;
    _requestedAutoShaderTabId = initialAutoShaderTabId;
    _lastSettingsSection = initialSection;
    open(FtermOverlay.settings);
    return true;
  }

  /// Records [section] as the last visited Settings sidebar section for this
  /// session.
  void rememberSettingsSection(FtermSettingsSection section) {
    if (_disposed) return;
    _lastSettingsSection = section;
  }

  /// Returns and clears the most recent section requested via [openSettings],
  /// or `null` when none is pending or the machine is disposed.
  FtermSettingsSection? consumeRequestedSettingsSection() {
    if (_disposed) return null;
    final requested = _requestedSettingsSection;
    _requestedSettingsSection = null;
    return requested;
  }

  /// Returns and clears the most recent panel ID requested via [openSettings],
  /// or `null` when none is pending or the machine is disposed.
  String? consumeRequestedSettingsPanelId() {
    if (_disposed) return null;
    final requested = _requestedSettingsPanelId;
    _requestedSettingsPanelId = null;
    return requested;
  }

  /// Returns and clears the pending [SettingsTransferMode] requested via
  /// [openSettings], or `null` when none is pending or disposed.
  SettingsTransferMode? consumeRequestedSettingsTransferMode() {
    if (_disposed) return null;
    final requested = _requestedSettingsTransferMode;
    _requestedSettingsTransferMode = null;
    return requested;
  }

  /// Returns and clears the pending tab title requested to open the Auto-Color
  /// Rule dialog via [openSettings], or `null` when none is pending.
  String? consumeRequestedAutoColorTitle() {
    if (_disposed) return null;
    final requested = _requestedAutoColorTitle;
    _requestedAutoColorTitle = null;
    return requested;
  }

  /// Returns and clears the pending tab ID requested to open the Auto-Color
  /// Rule dialog via [openSettings], or `null` when none is pending.
  String? consumeRequestedAutoColorTabId() {
    if (_disposed) return null;
    final requested = _requestedAutoColorTabId;
    _requestedAutoColorTabId = null;
    return requested;
  }

  /// Returns and clears the pending tab title requested to open the Auto-Shader
  /// Rule dialog via [openSettings], or `null` when none is pending.
  String? consumeRequestedAutoShaderTitle() {
    if (_disposed) return null;
    final requested = _requestedAutoShaderTitle;
    _requestedAutoShaderTitle = null;
    return requested;
  }

  /// Returns and clears the pending tab ID requested to open the Auto-Shader
  /// Rule dialog via [openSettings], or `null` when none is pending.
  String? consumeRequestedAutoShaderTabId() {
    if (_disposed) return null;
    final requested = _requestedAutoShaderTabId;
    _requestedAutoShaderTabId = null;
    return requested;
  }

  /// Opens [FtermOverlay.commandPalette] pre-filled with [initialInput], or
  /// updates the pending initial input when the palette is already open.
  ///
  /// Returns `false` if already disposed; otherwise returns `true`.
  bool openCommandPalette({String initialInput = '>'}) {
    if (_disposed) return false;
    _requestedCommandPaletteInput = initialInput;
    open(FtermOverlay.commandPalette);
    return true;
  }

  /// Returns and clears the most recent initial input requested via
  /// [openCommandPalette], or `null` when none is pending or disposed.
  String? consumeRequestedCommandPaletteInput() {
    if (_disposed) return null;
    final requested = _requestedCommandPaletteInput;
    _requestedCommandPaletteInput = null;
    return requested;
  }

  /// Records [commandId] at the front of the session-only MRU list, capped at
  /// 20 unique entries.
  void recordRecentCommand(String commandId) {
    if (_disposed || commandId.isEmpty) return;
    _recentCommandIds
      ..remove(commandId)
      ..insert(0, commandId);
    if (_recentCommandIds.length > _maxRecentCommands) {
      _recentCommandIds.removeRange(
        _maxRecentCommands,
        _recentCommandIds.length,
      );
    }
  }

  /// Pins [sessionRef] and [files] for upload and opens [FtermOverlay.fileUpload].
  ///
  /// Returns `false` without mutating state when disposed or [files] is empty.
  bool stageFileUpload({
    required RemoteSessionRef sessionRef,
    required List<DroppedFileSource> files,
  }) {
    if (_disposed || files.isEmpty) return false;
    _stagedUploadSessionRef = sessionRef;
    _pendingUploadFiles = List<DroppedFileSource>.unmodifiable(files);
    open(FtermOverlay.fileUpload);
    return true;
  }

  /// Clears staged upload files and session binding after a completed upload
  /// without cancelling the upload coordinator.
  void clearStagedUploadFiles() {
    if (_disposed) return;
    _clearStagedUploadState();
  }

  /// Marks the active Command Palette preview as committed and notifies the
  /// host callback so exiting [FtermOverlay.commandPalette] will not roll back.
  void commitCommandPalettePreview() {
    if (_disposed) return;
    _commandPalettePreviewCommitted = true;
    _onCommitCommandPalettePreview();
  }

  /// Rolls back any uncommitted Command Palette preview via the host callback.
  void rollbackCommandPalettePreview() {
    if (_disposed) return;
    _onRollbackCommandPalettePreview();
  }

  /// Dismisses the active overlay:
  /// - [FtermOverlay.licenses] returns to [FtermOverlay.about].
  /// - [FtermOverlay.fileUpload] cancels the upload, clears staged files, and
  ///   closes to [FtermOverlay.none].
  /// - Any other open overlay closes to [FtermOverlay.none].
  /// - Always disarms the leader chord unless disposed.
  void dismiss() {
    if (_disposed) return;
    _activeOverlay = _activeOverlay == FtermOverlay.licenses
        ? FtermOverlay.about
        : FtermOverlay.none;
    unawaited(_machine.handle(.dismiss));
  }

  /// Cancels any active or staged upload, clears staged files, disarms the
  /// leader chord, and closes [FtermOverlay.fileUpload] if it is active.
  void cancelFileUpload() {
    if (_disposed) return;
    if (_activeOverlay == FtermOverlay.fileUpload) {
      _activeOverlay = FtermOverlay.none;
    }
    unawaited(_machine.handle(.cancelFileUpload));
  }

  /// Stops the underlying state machine without invoking preview rollback,
  /// What's New snapshot clear, or upload cancellation callbacks.
  ///
  /// Subsequent calls to any mutating or consuming method are strict no-ops.
  void dispose() {
    if (_disposed) return;
    _disposing = true;
    _disposed = true;
    _machine.stop();
  }

  BasicBlueprint<_OverlayState, _OverlayEvent> _buildClosedState() =>
      .composite(
        id: .closed,
        entry: _enterClosed,
        on: {
          .dismiss: .to(action: _onDisarmLeaderAction),
          .open: _openTransitions([
            for (final overlay in FtermOverlay.values)
              if (overlay != FtermOverlay.none) overlay,
          ]),
        },
      );

  BasicBlueprint<_OverlayState, _OverlayEvent> _buildOpenState() => .composite(
    id: .open,
    on: {
      .dismiss: .to(target: .closed, action: _onDisarmLeaderAction),
      .open: _openTransitions(FtermOverlay.values),
    },
    children: [
      _buildLeafState(.sessionPicker, FtermOverlay.sessionPicker),
      _buildLeafState(.settings, FtermOverlay.settings),
      _buildLeafState(.stats, FtermOverlay.stats),
      _buildLeafState(.rename, FtermOverlay.rename),
      _buildLeafState(.help, FtermOverlay.help),
      _buildLeafState(.thanks, FtermOverlay.thanks),
      _buildAboutGroupState(),
      _buildFileUploadState(),
      _buildWhatsNewState(),
      _buildCommandPaletteState(),
    ],
  );

  BasicBlueprint<_OverlayState, _OverlayEvent> _buildLeafState(
    _OverlayState id,
    FtermOverlay overlay,
  ) => .composite(id: id, entry: () => _activeOverlay = overlay);

  BasicBlueprint<_OverlayState, _OverlayEvent> _buildAboutGroupState() =>
      .composite(
        id: .aboutGroup,
        entry: _onEnsureAboutInitialized,
        on: {.open: _openTransitions(_aboutGroupOverlays)},
        children: [
          _buildLeafState(.about, FtermOverlay.about),
          _buildLeafState(.feedback, FtermOverlay.feedback),
          .composite(
            id: .licenses,
            entry: _enterLicenses,
            on: {.dismiss: .to(target: .about, action: _onDisarmLeaderAction)},
          ),
        ],
      );

  BasicBlueprint<_OverlayState, _OverlayEvent> _buildFileUploadState() =>
      .composite(
        id: .fileUpload,
        entry: _enterFileUpload,
        on: {
          .dismiss: .to(target: .closed, action: _onCancelUpload),
          .cancelFileUpload: .to(target: .closed, action: _onCancelUpload),
        },
      );

  BasicBlueprint<_OverlayState, _OverlayEvent> _buildWhatsNewState() =>
      .composite(id: .whatsNew, entry: _enterWhatsNew, exit: _exitWhatsNew);

  BasicBlueprint<_OverlayState, _OverlayEvent> _buildCommandPaletteState() =>
      .composite(
        id: .commandPalette,
        entry: _enterCommandPalette,
        exit: _exitCommandPalette,
      );

  TransitionBlueprint<_OverlayState, _OverlayEvent> _openTransitions(
    Iterable<FtermOverlay> targets,
  ) => .any([
    for (final overlay in targets)
      .to(
        target: _stateForOverlay(overlay),
        guard: _isOverlay(overlay),
        action: _onDisarmLeaderAction,
      ),
  ]);

  void _enterClosed() => _activeOverlay = FtermOverlay.none;

  void _enterLicenses() {
    _activeOverlay = FtermOverlay.licenses;
    _onEnsureLicensesLoaded();
  }

  void _enterFileUpload() => _activeOverlay = FtermOverlay.fileUpload;

  void _enterWhatsNew() {
    _activeOverlay = FtermOverlay.whatsNew;
    _onCaptureWhatsNewSnapshot();
  }

  void _exitWhatsNew() {
    if (!_disposing) {
      _onClearWhatsNewSnapshot();
    }
  }

  void _enterCommandPalette() {
    _activeOverlay = FtermOverlay.commandPalette;
    _commandPalettePreviewCommitted = false;
    _onCaptureCommandPaletteSnapshot();
  }

  void _exitCommandPalette() {
    if (!_disposing && !_commandPalettePreviewCommitted) {
      _onRollbackCommandPalettePreview();
    }
  }

  void _onDisarmLeaderAction(_OverlayEvent? _, Object? _) {
    _onDisarmLeader();
  }

  void _onCancelUpload(_OverlayEvent? _, Object? _) {
    final connectionId = _stagedUploadSessionRef?.connectionId;
    _clearStagedUploadState();
    _onDisarmLeader();
    _onCancelUploadCoordinator(connectionId);
  }

  void _clearStagedUploadState() {
    _pendingUploadFiles = const <DroppedFileSource>[];
    _stagedUploadSessionRef = null;
  }

  static GuardFunction<_OverlayEvent?, Object?> _isOverlay(
    FtermOverlay expected,
  ) => (_, Object? data) {
    if (data case final FtermOverlay overlay) {
      return overlay == expected;
    }
    return false;
  };

  static _OverlayState _stateForOverlay(FtermOverlay overlay) =>
      switch (overlay) {
        FtermOverlay.none => _OverlayState.closed,
        FtermOverlay.sessionPicker => _OverlayState.sessionPicker,
        FtermOverlay.settings => _OverlayState.settings,
        FtermOverlay.stats => _OverlayState.stats,
        FtermOverlay.rename => _OverlayState.rename,
        FtermOverlay.help => _OverlayState.help,
        FtermOverlay.about => _OverlayState.about,
        FtermOverlay.licenses => _OverlayState.licenses,
        FtermOverlay.thanks => _OverlayState.thanks,
        FtermOverlay.feedback => _OverlayState.feedback,
        FtermOverlay.fileUpload => _OverlayState.fileUpload,
        FtermOverlay.whatsNew => _OverlayState.whatsNew,
        FtermOverlay.commandPalette => _OverlayState.commandPalette,
      };
}
