import 'dart:async';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

enum _WorkspaceLifecycleState {
  root,
  alive,
  startup,
  unstarted,
  running,
  geometry,
  geometryIdle,
  applyingStartupGeometry,
  disposed,
}

enum _WorkspaceLifecycleEvent {
  start,
  beginStartupGeometry,
  endStartupGeometry,
  dispose,
}

/// Hierarchical state machine governing the top-level lifecycle of an `fterm`
/// workspace (`alive` parallel regions `startup` + `geometry` -> `disposed`).
///
/// The `alive` state is a [ParallelBlueprint] with two orthogonal regions:
/// - `startup`: `unstarted` -> `running`
/// - `geometry`: `geometryIdle` <-> `applyingStartupGeometry`
///
/// Modeling startup and startup-window-geometry restoration as orthogonal
/// regions allows desktop startup geometry to be applied before or concurrently
/// with [tryStart], while exiting `alive` on [tryDispose] atomically tears down
/// both regions (clearing [isApplyingStartupGeometry]) before entering the
/// [BasicBlueprint.terminate] `disposed` state and invoking `onDispose` exactly
/// once.
final class WorkspaceLifecycleMachine {
  final void Function() _onDispose;
  late final Machine<_WorkspaceLifecycleState, _WorkspaceLifecycleEvent>
  _machine;

  bool _started = false;
  bool _disposed = false;
  bool _applyingStartupGeometry = false;

  /// Creates and starts a [WorkspaceLifecycleMachine] in the `alive` state
  /// (`unstarted` + `geometryIdle`).
  ///
  /// `onDispose` is invoked synchronously at most once when [tryDispose]
  /// transitions the machine to `disposed`.
  WorkspaceLifecycleMachine({required this._onDispose}) {
    final blueprint =
        MachineBlueprint<_WorkspaceLifecycleState, _WorkspaceLifecycleEvent>(
          name: 'fterm-workspace-lifecycle',
          root: .composite(
            id: .root,
            initial: .alive,
            children: [
              .parallel(
                id: .alive,
                on: {.dispose: .to(target: .disposed)},
                children: [
                  .composite(
                    id: .startup,
                    initial: .unstarted,
                    children: [
                      .composite(
                        id: .unstarted,
                        on: {.start: .to(target: .running)},
                      ),
                      .composite(id: .running, entry: _enterRunning),
                    ],
                  ),
                  .composite(
                    id: .geometry,
                    initial: .geometryIdle,
                    children: [
                      .composite(
                        id: .geometryIdle,
                        on: {
                          .beginStartupGeometry: .to(
                            target: .applyingStartupGeometry,
                          ),
                        },
                      ),
                      .composite(
                        id: .applyingStartupGeometry,
                        entry: _enterApplyingStartupGeometry,
                        exit: _exitApplyingStartupGeometry,
                        on: {.endStartupGeometry: .to(target: .geometryIdle)},
                      ),
                    ],
                  ),
                ],
              ),
              .terminate(id: .disposed),
            ],
          ),
        );
    final (compiled, errors) = blueprint.compile(
      onTerminated: _handleTerminated,
    );
    assert(
      errors.isEmpty,
      'WorkspaceLifecycleMachine blueprint invalid: $errors',
    );
    _machine = compiled!..start();
  }

  /// Whether [tryStart] has transitioned the `startup` region into `running`.
  bool get isStarted => _started;

  /// Whether [tryDispose] has terminated the workspace lifecycle.
  bool get isDisposed => _disposed;

  /// Whether the workspace is currently applying startup desktop window bounds.
  bool get isApplyingStartupGeometry => _applyingStartupGeometry;

  /// Transitions the `startup` region from `unstarted` to `running`, returning
  /// `true` only on the first successful start before disposal.
  ///
  /// Does not disturb an in-flight startup window geometry restore.
  bool tryStart() {
    if (_disposed || _started) return false;
    unawaited(_machine.handle(.start));
    return _started;
  }

  /// Enters `applyingStartupGeometry` from `geometryIdle` while the workspace
  /// is alive (`unstarted` or `running`), returning `true` when the transition
  /// succeeded.
  ///
  /// Returns `false` if startup geometry is already being applied or if the
  /// workspace has been disposed.
  bool beginStartupGeometry() {
    if (_disposed || _applyingStartupGeometry) return false;
    unawaited(_machine.handle(.beginStartupGeometry));
    return _applyingStartupGeometry;
  }

  /// Exits `applyingStartupGeometry` back to `geometryIdle`.
  ///
  /// No-op when not currently applying startup geometry or after disposal.
  void endStartupGeometry() {
    if (_disposed) return;
    unawaited(_machine.handle(.endStartupGeometry));
  }

  /// Transitions from `alive` (`unstarted` or `running`, regardless of geometry
  /// state) to `disposed`, invoking `onDispose` synchronously at most once.
  ///
  /// Returns `true` on the transition that disposed the machine and `false` on
  /// any subsequent duplicate call.
  bool tryDispose() {
    if (_disposed) return false;
    unawaited(_machine.handle(.dispose));
    return _disposed;
  }

  void _enterRunning() {
    _started = true;
  }

  void _enterApplyingStartupGeometry() {
    _applyingStartupGeometry = true;
  }

  void _exitApplyingStartupGeometry() {
    _applyingStartupGeometry = false;
  }

  void _handleTerminated() {
    _disposed = true;
    _onDispose();
  }
}
