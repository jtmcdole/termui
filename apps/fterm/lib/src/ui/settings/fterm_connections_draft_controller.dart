import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Coordinates unsaved-change detection and save/discard actions between
/// `FtermSettingsOverlay` and `FtermConnectionsSettingsTab`.
final class FtermConnectionsDraftController extends ChangeNotifier {
  bool Function()? _hasUnsavedChanges;
  Future<bool> Function()? _saveDraft;
  void Function()? _discardDraft;
  bool _lastDirty = false;
  bool _disposed = false;

  /// Whether the active Connections draft contains unsaved edits.
  bool get hasUnsavedChanges => _hasUnsavedChanges?.call() ?? false;

  /// Validates and saves the active draft without reconnecting, returning
  /// `true` on success or `false` if validation failed.
  Future<bool> saveDraft() async => (await _saveDraft?.call()) ?? true;

  /// Discards unsaved draft edits and restores the last persisted baseline.
  void discardDraft() => _discardDraft?.call();

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Registers callbacks for the mounted Connections editor state.
  ///
  /// Notifications are deferred to a microtask so mounting or updating the
  /// child tab cannot trigger `setState` on an ancestor during build.
  void attach({
    required bool Function() hasUnsavedChanges,
    required Future<bool> Function() saveDraft,
    required void Function() discardDraft,
  }) {
    _hasUnsavedChanges = hasUnsavedChanges;
    _saveDraft = saveDraft;
    _discardDraft = discardDraft;
    notifyDirtyChanged(defer: true);
  }

  /// Detaches the mounted Connections editor state on unmount.
  ///
  /// Defers clearing notifications to a microtask so `State.dispose` never
  /// fires `notifyListeners` while Flutter's widget tree is locked.
  void detach() {
    _hasUnsavedChanges = null;
    _saveDraft = null;
    _discardDraft = null;
    if (_lastDirty) {
      _lastDirty = false;
      scheduleMicrotask(() {
        if (!_disposed && !_lastDirty) {
          notifyListeners();
        }
      });
    }
  }

  /// Re-evaluates [hasUnsavedChanges] and notifies listeners when dirty state
  /// flips.
  void notifyDirtyChanged({bool defer = false}) {
    final dirty = hasUnsavedChanges;
    if (dirty != _lastDirty) {
      _lastDirty = dirty;
      if (defer) {
        scheduleMicrotask(() {
          if (!_disposed) {
            notifyListeners();
          }
        });
      } else {
        notifyListeners();
      }
    }
  }
}
