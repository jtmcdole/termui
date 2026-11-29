import 'dart:async';

import 'package:clock/clock.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

enum _ShaderGuardState {
  root,
  healthy,
  stopped,
  autoRecoverableStopped,
  manualStopped,
}

enum _ShaderGuardEvent { trigger, resumeManual, tryAutoResume }

typedef _TriggerPayload = ({String? reason, bool autoRecoverable});
typedef _AutoResumePayload = ({bool workspaceVisible, DateTime? now});

/// Hierarchical state machine governing workspace GPU shader Emergency Stop,
/// watchdog-triggered auto-recovery, and sliding-window budget exhaustion.
///
/// All state transitions run synchronously (no deferred events and no
/// re-entrant dispatches inside callbacks). Observable getters
/// ([isEmergencyStopped], [isAutoRecoverable], [reason]) are updated before
/// invoking external callbacks so callers can rebuild shader configuration
/// synchronously inside `onEmergencyStopped`, `onResumed`, or
/// `onAutoRecoveryExhausted`.
final class ShaderGuardMachine {
  /// Default maximum number of automatic shader Emergency Stop recoveries
  /// permitted within [defaultAutoRecoveryWindow] before latching a permanent
  /// manual stop.
  static const int defaultMaxAutoRecoveries = 3;

  /// Default sliding time window applied to [defaultMaxAutoRecoveries].
  static const Duration defaultAutoRecoveryWindow = Duration(seconds: 60);

  final Clock _clock;
  final int _maxAutoRecoveries;
  final Duration _autoRecoveryWindow;
  final void Function(String bannerMessage) _onEmergencyStopped;
  final void Function() _onResumed;
  final void Function() _onAutoRecoveryExhausted;

  late final Machine<_ShaderGuardState, _ShaderGuardEvent> _machine;
  final List<DateTime> _autoRecoveryTimestamps = <DateTime>[];

  bool _isEmergencyStopped = false;
  bool _isAutoRecoverable = false;
  String? _reason;
  bool _disposed = false;
  bool _lastEventSucceeded = false;

  /// Creates and starts a [ShaderGuardMachine] in the healthy state.
  ///
  /// Inject [clock] to control sliding-window timestamps deterministically in
  /// tests. `maxAutoRecoveries` and `autoRecoveryWindow` bound how many
  /// watchdog-triggered stops may automatically recover before latching a
  /// permanent manual stop.
  ShaderGuardMachine({
    Clock? clock,
    this._maxAutoRecoveries = defaultMaxAutoRecoveries,
    this._autoRecoveryWindow = defaultAutoRecoveryWindow,
    required this._onEmergencyStopped,
    required this._onResumed,
    required this._onAutoRecoveryExhausted,
  }) : _clock = clock ?? const Clock() {
    final blueprint = MachineBlueprint<_ShaderGuardState, _ShaderGuardEvent>(
      name: 'fterm-shader-guard',
      root: .composite(
        id: .root,
        initial: .healthy,
        children: [
          .composite(
            id: .healthy,
            on: {
              .trigger: .any([
                .to(
                  target: .autoRecoverableStopped,
                  guard: _isAutoRecoverableTrigger,
                  action: _enterAutoRecoverableStop,
                ),
                .to(target: .manualStopped, action: _enterManualStop),
              ]),
            },
          ),
          .composite(
            id: .stopped,
            initial: .manualStopped,
            on: {
              .resumeManual: .to(target: .healthy, action: _onManualResumed),
            },
            children: [
              .composite(
                id: .autoRecoverableStopped,
                on: {
                  .trigger: .any([
                    .to(
                      target: .manualStopped,
                      guard: _isManualTrigger,
                      action: _enterManualStop,
                    ),
                    .to(guard: _hasUpdatedReason, action: _updateReason),
                  ]),
                  .tryAutoResume: .any([
                    .to(
                      target: .manualStopped,
                      guard: _isAutoRecoveryBudgetExhausted,
                      action: _latchAutoRecoveryExhausted,
                    ),
                    .to(
                      target: .healthy,
                      guard: _isWorkspaceVisible,
                      action: _onAutoResumed,
                    ),
                  ]),
                },
              ),
              .composite(
                id: .manualStopped,
                on: {
                  .trigger: .to(
                    guard: _isManualTriggerWithUpdatedReason,
                    action: _updateReason,
                  ),
                },
              ),
            ],
          ),
        ],
      ),
    );
    final (compiled, errors) = blueprint.compile();
    assert(errors.isEmpty, 'Invalid ShaderGuardMachine blueprint: $errors');
    _machine = compiled!..start();
  }

  /// Whether GPU shaders are currently bypassed by an active Emergency Stop.
  bool get isEmergencyStopped => _isEmergencyStopped;

  /// Whether the active Emergency Stop was triggered by a GPU watchdog and
  /// remains eligible for automatic recovery on visibility or focus resume.
  ///
  /// Always `false` when healthy, for manual stops, and once the sliding-window
  /// auto-recovery budget is exhausted.
  bool get isAutoRecoverable => _isAutoRecoverable;

  /// Optional trimmed human-readable reason for the active Emergency Stop.
  String? get reason => _reason;

  /// Whether [dispose] has been called on this machine.
  bool get isDisposed => _disposed;

  /// Activates or updates shader Emergency Stop.
  ///
  /// Pass [autoRecoverable] as `true` only for automatic GPU watchdog trips.
  /// Manual stops (`autoRecoverable: false`) are never upgraded by watchdog
  /// callbacks and downgrade any active auto-recoverable stop to permanent.
  ///
  /// Returns `true` if the stop state, auto-recoverability, or reason changed,
  /// and `false` if this call was a no-op or the machine is disposed.
  bool trigger({String? reason, bool autoRecoverable = false}) {
    if (_disposed) return false;
    _lastEventSucceeded = false;
    final _TriggerPayload payload = (
      reason: _normalizeReason(reason),
      autoRecoverable: autoRecoverable,
    );
    unawaited(_machine.handle(.trigger, payload));
    return _lastEventSucceeded;
  }

  /// Manually exits shader Emergency Stop, clears auto-recovery history and
  /// [reason], and invokes the resume callback.
  ///
  /// Returns `true` if shaders transitioned from stopped to healthy, and
  /// `false` if already healthy or disposed.
  bool resume() {
    if (_disposed) return false;
    _lastEventSucceeded = false;
    unawaited(_machine.handle(.resumeManual));
    return _lastEventSucceeded;
  }

  /// Attempts bounded automatic recovery from a watchdog-triggered Emergency
  /// Stop when [workspaceVisible] is `true`.
  ///
  /// Manual stops are never auto-resumed. If the sliding-window recovery budget
  /// is exhausted, this transitions to a permanent manual stop, invokes the
  /// exhaustion callback, and returns `false`.
  ///
  /// Returns `true` only when shaders automatically resume to healthy.
  bool tryAutoResume({required bool workspaceVisible}) {
    if (_disposed) return false;
    _lastEventSucceeded = false;
    final _AutoResumePayload payload = (
      workspaceVisible: workspaceVisible,
      now: workspaceVisible ? _clock.now() : null,
    );
    unawaited(_machine.handle(.tryAutoResume, payload));
    return _lastEventSucceeded;
  }

  /// Toggles between healthy and manual Emergency Stop.
  ///
  /// Resumes (and clears auto-recovery history) if currently stopped; triggers
  /// a manual Emergency Stop if currently healthy. Returns `false` if disposed.
  bool toggle() {
    if (_disposed) return false;
    return _isEmergencyStopped ? resume() : trigger();
  }

  /// Permanently stops this machine without invoking any transition callbacks.
  ///
  /// All subsequent method calls return `false` and perform no work.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _machine.stop();
  }

  bool _isAutoRecoverableTrigger(_ShaderGuardEvent? _, Object? data) =>
      data is _TriggerPayload && data.autoRecoverable;

  bool _isManualTrigger(_ShaderGuardEvent? _, Object? data) =>
      data is _TriggerPayload && !data.autoRecoverable;

  bool _hasUpdatedReason(_ShaderGuardEvent? _, Object? data) =>
      data is _TriggerPayload && data.reason != null && data.reason != _reason;

  bool _isManualTriggerWithUpdatedReason(_ShaderGuardEvent? _, Object? data) =>
      data is _TriggerPayload &&
      !data.autoRecoverable &&
      data.reason != null &&
      data.reason != _reason;

  bool _isAutoRecoveryBudgetExhausted(_ShaderGuardEvent? _, Object? data) =>
      switch (data) {
        final _AutoResumePayload payload
            when payload.workspaceVisible && payload.now != null =>
          _countActiveAutoRecoveries(payload.now!) >= _maxAutoRecoveries,
        _ => false,
      };

  bool _isWorkspaceVisible(_ShaderGuardEvent? _, Object? data) =>
      switch (data) {
        final _AutoResumePayload payload
            when payload.workspaceVisible && payload.now != null =>
          true,
        _ => false,
      };

  void _enterAutoRecoverableStop(_ShaderGuardEvent? _, Object? data) {
    if (data case final _TriggerPayload payload) {
      _isEmergencyStopped = true;
      _isAutoRecoverable = true;
      _reason = payload.reason;
      _lastEventSucceeded = true;
      _onEmergencyStopped(_formatBanner(_reason));
    }
  }

  void _enterManualStop(_ShaderGuardEvent? _, Object? data) {
    if (data case final _TriggerPayload payload) {
      _isEmergencyStopped = true;
      _isAutoRecoverable = false;
      _reason = payload.reason;
      _lastEventSucceeded = true;
      _onEmergencyStopped(_formatBanner(_reason));
    }
  }

  void _updateReason(_ShaderGuardEvent? _, Object? data) {
    if (data case final _TriggerPayload payload) {
      _reason = payload.reason;
      _lastEventSucceeded = true;
      _onEmergencyStopped(_formatBanner(_reason));
    }
  }

  void _onManualResumed(_ShaderGuardEvent? _, Object? _) {
    _isEmergencyStopped = false;
    _isAutoRecoverable = false;
    _reason = null;
    _autoRecoveryTimestamps.clear();
    _lastEventSucceeded = true;
    _onResumed();
  }

  void _onAutoResumed(_ShaderGuardEvent? _, Object? data) {
    if (data case final _AutoResumePayload payload when payload.now != null) {
      final now = payload.now!;
      _pruneAutoRecoveryHistory(now);
      _autoRecoveryTimestamps.add(now);
      _isEmergencyStopped = false;
      _isAutoRecoverable = false;
      _reason = null;
      _lastEventSucceeded = true;
      _onResumed();
    }
  }

  void _latchAutoRecoveryExhausted(_ShaderGuardEvent? _, Object? data) {
    if (data case final _AutoResumePayload payload when payload.now != null) {
      _pruneAutoRecoveryHistory(payload.now!);
      _isAutoRecoverable = false;
      _onAutoRecoveryExhausted();
    }
  }

  int _countActiveAutoRecoveries(DateTime now) {
    final cutoff = now.subtract(_autoRecoveryWindow);
    return _autoRecoveryTimestamps
        .where((timestamp) => timestamp.isAfter(cutoff))
        .length;
  }

  void _pruneAutoRecoveryHistory(DateTime now) {
    final cutoff = now.subtract(_autoRecoveryWindow);
    _autoRecoveryTimestamps.removeWhere(
      (timestamp) => !timestamp.isAfter(cutoff),
    );
  }

  static String? _normalizeReason(String? reason) {
    final trimmed = reason?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  static String _formatBanner(String? reason) => reason == null
      ? 'Shaders stopped (Ctrl+Shift+F6 to resume).'
      : 'Shaders stopped: $reason';
}
