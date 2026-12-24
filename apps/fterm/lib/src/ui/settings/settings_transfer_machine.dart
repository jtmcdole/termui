import 'dart:async' show unawaited;

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

import '../../workspace/workspace_overlay_types.dart';

/// States of the Settings Export/Import modal lifecycle governed by
/// [SettingsTransferMachine].
enum SettingsTransferState {
  /// Top-level composite root.
  root,

  /// No transfer modal is open.
  closed,

  /// Composite parent for all open transfer modals (blocks duplicate opens).
  active,

  /// Export Settings & Shaders modal is open.
  exporting,

  /// Composite parent for the Import flow.
  importFlow,

  /// Waiting for the user to choose a `.fterm.zip` file.
  pickingImport,

  /// Reviewing the in-memory `fs_shim` + `diff_match_patch` staged diff.
  reviewingDiff,

  /// Committing accepted changes to disk/storage (dismissal blocked).
  applying,

  /// Commit finished and dialog stays open awaiting user Close (e.g. restart notice).
  completed,
}

/// Events driving [SettingsTransferMachine].
enum SettingsTransferEvent {
  /// Request opening the Export modal (accepted only from `closed`).
  openExport,

  /// Request opening the Import modal (accepted only from `closed`).
  openImport,

  /// Staged import diff is ready for user review.
  bundleStaged,

  /// User clicked Accept All or Accept Selected to commit.
  beginApply,

  /// Commit failed; return to diff review so the user can retry or abort.
  applyFailed,

  /// Commit succeeded and modal stays open until the user clicks Close.
  applyCompletedAwaitingClose,

  /// Commit succeeded; close the modal.
  applySucceeded,

  /// User closed or aborted the modal (ignored while `applying`).
  abort,
}

/// Hierarchical state machine (`hierarchical_state_machine`) controlling
/// whether an Export or Import transfer modal is open and which stage it is in.
///
/// Structurally prevents stacking duplicate transfer dialogs and prevents
/// dismissing the dialog mid-commit before workspace reload completes.
final class SettingsTransferMachine {
  late final Machine<SettingsTransferState, SettingsTransferEvent> _machine;
  SettingsTransferState _state = .closed;
  bool _disposed = false;

  /// Creates and starts a [SettingsTransferMachine] in
  /// [SettingsTransferState.closed].
  SettingsTransferMachine() {
    final blueprint =
        MachineBlueprint<SettingsTransferState, SettingsTransferEvent>(
          name: 'fterm-settings-transfer',
          root: .composite(
            id: .root,
            initial: .closed,
            children: [
              .composite(
                id: .closed,
                entry: () => _state = .closed,
                on: {
                  .openExport: .to(target: .exporting),
                  .openImport: .to(target: .pickingImport),
                },
              ),
              .composite(
                id: .active,
                initial: .exporting,
                children: [
                  .composite(
                    id: .exporting,
                    entry: () => _state = .exporting,
                    on: {.abort: .to(target: .closed)},
                  ),
                  .composite(
                    id: .importFlow,
                    initial: .pickingImport,
                    children: [
                      .composite(
                        id: .pickingImport,
                        entry: () => _state = .pickingImport,
                        on: {
                          .bundleStaged: .to(target: .reviewingDiff),
                          .abort: .to(target: .closed),
                        },
                      ),
                      .composite(
                        id: .reviewingDiff,
                        entry: () => _state = .reviewingDiff,
                        on: {
                          .bundleStaged: .to(target: .reviewingDiff),
                          .beginApply: .to(target: .applying),
                          .abort: .to(target: .closed),
                        },
                      ),
                      .composite(
                        id: .applying,
                        entry: () => _state = .applying,
                        on: {
                          .applyFailed: .to(target: .reviewingDiff),
                          .applyCompletedAwaitingClose: .to(target: .completed),
                          .applySucceeded: .to(target: .closed),
                        },
                      ),
                      .composite(
                        id: .completed,
                        entry: () => _state = .completed,
                        on: {
                          .bundleStaged: .to(target: .reviewingDiff),
                          .abort: .to(target: .closed),
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
    final (compiled, errors) = blueprint.compile();
    assert(errors.isEmpty, 'SettingsTransferMachine blueprint errors: $errors');
    _machine = compiled!..start();
  }

  /// Current active leaf state.
  SettingsTransferState get state => _state;

  /// Whether any transfer modal is currently open.
  bool get isOpen => _state != .closed;

  /// Whether an import commit is actively mutating storage.
  bool get isApplying => _state == .applying;

  /// Whether the dialog can currently be closed or aborted by the user.
  bool get canDismiss => _state != .closed && _state != .applying;

  /// Attempts to transition from `closed` to the modal state for [mode].
  ///
  /// Returns `true` when opened; returns `false` (blocking dialog stacking) if
  /// a modal is already open or this machine is disposed.
  bool tryOpen(SettingsTransferMode mode) {
    if (_disposed || _state != .closed) return false;
    final event = mode == .exportBundle
        ? SettingsTransferEvent.openExport
        : SettingsTransferEvent.openImport;
    unawaited(_machine.handle(event));
    return _state != .closed;
  }

  /// Transitions `pickingImport` or `reviewingDiff` into `reviewingDiff`.
  void markBundleStaged() {
    if (_disposed) return;
    unawaited(_machine.handle(.bundleStaged));
  }

  /// Attempts to transition `reviewingDiff` -> `applying`.
  bool tryBeginApply() {
    if (_disposed || _state != .reviewingDiff) return false;
    unawaited(_machine.handle(.beginApply));
    return _state == .applying;
  }

  /// Transitions `applying` -> `reviewingDiff` after a commit failure.
  void markApplyFailed() {
    if (_disposed || _state != .applying) return;
    unawaited(_machine.handle(.applyFailed));
  }

  /// Transitions `applying` -> `completed` when the dialog stays open to show
  /// a post-import notice (for example, restart required) until closed.
  void markApplyCompletedAwaitingClose() {
    if (_disposed || _state != .applying) return;
    unawaited(_machine.handle(.applyCompletedAwaitingClose));
  }

  /// Transitions `applying` -> `closed` after a successful commit.
  void markApplySucceeded() {
    if (_disposed || _state != .applying) return;
    unawaited(_machine.handle(.applySucceeded));
  }

  /// Attempts to close or abort the active modal (ignored while `applying`).
  bool tryAbort() {
    if (_disposed || !canDismiss) return false;
    unawaited(_machine.handle(.abort));
    return _state == .closed;
  }

  /// Forces the machine to `closed` when the host widget disposes.
  void forceCloseOnDispose() {
    if (_disposed) return;
    _disposed = true;
    _state = .closed;
    _machine.stop();
  }
}
