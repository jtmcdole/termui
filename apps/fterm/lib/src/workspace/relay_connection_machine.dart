import 'dart:async';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';

enum _RelayConnectionState {
  root,
  recoverable,
  unconnected,
  connecting,
  authenticated,
  reconnecting,
  authFailed,
}

enum _RelayConnectionEvent {
  connecting,
  connectFailed,
  disconnected,
  authAccepted,
  sessionDirectory,
  authFailed,
  unconnected,
}

/// Hierarchical state machine tracking relay connection state, fatal auth
/// errors, and web resume reconciliation for an `fterm` workspace.
///
/// Non-fatal states ([ClientConnectionState.unconnected],
/// [ClientConnectionState.connecting], [ClientConnectionState.authenticated],
/// and [ClientConnectionState.reconnecting]) live inside a composite
/// `recoverable` superstate so stale disconnects or dial failures from any of
/// them transition uniformly to [ClientConnectionState.reconnecting]. Once in
/// [ClientConnectionState.authFailed], subsequent disconnect and connect-failed
/// events are ignored until an explicit reconnect attempt ([markConnecting]),
/// authentication ([markAuthAccepted], [markSessionDirectoryReceived]), or
/// reset ([markUnconnected]) occurs.
final class RelayConnectionMachine {
  final void Function(String message)? _onAuthFailed;
  late final Machine<_RelayConnectionState, _RelayConnectionEvent> _machine;

  ClientConnectionState _connectionState = ClientConnectionState.unconnected;
  String? _authErrorMessage;
  bool _webResumeReconciled;
  bool _disposed = false;

  /// Creates and starts a [RelayConnectionMachine] in
  /// [ClientConnectionState.unconnected].
  ///
  /// [initialWebResumeReconciled] seeds [webResumeReconciled]. When provided,
  /// `onAuthFailed` is invoked synchronously after [connectionState] and
  /// [authErrorMessage] have already been updated to reflect the fatal auth
  /// failure.
  RelayConnectionMachine({
    required bool initialWebResumeReconciled,
    this._onAuthFailed,
  }) : _webResumeReconciled = initialWebResumeReconciled {
    final blueprint =
        MachineBlueprint<_RelayConnectionState, _RelayConnectionEvent>(
          name: 'fterm-relay-connection',
          root: .composite(
            id: .root,
            initial: .recoverable,
            children: [
              .composite(
                id: .recoverable,
                initial: .unconnected,
                on: {
                  .connectFailed: .to(target: .reconnecting),
                  .disconnected: .to(target: .reconnecting),
                  .connecting: .to(target: .connecting),
                  .authAccepted: .to(target: .authenticated),
                  .sessionDirectory: .to(target: .authenticated),
                  .authFailed: .to(
                    target: .authFailed,
                    action: _recordAuthError,
                  ),
                  .unconnected: .to(target: .unconnected),
                },
                children: [
                  .composite(id: .unconnected, entry: _enterUnconnected),
                  .composite(id: .connecting, entry: _enterConnecting),
                  .composite(id: .authenticated, entry: _enterAuthenticated),
                  .composite(id: .reconnecting, entry: _enterReconnecting),
                ],
              ),
              .composite(
                id: .authFailed,
                entry: _enterAuthFailed,
                on: {
                  .connecting: .to(target: .connecting),
                  .authAccepted: .to(target: .authenticated),
                  .sessionDirectory: .to(target: .authenticated),
                  .unconnected: .to(target: .unconnected),
                  .authFailed: .to(action: _onRepeatAuthFailed),
                },
              ),
            ],
          ),
        );
    final (compiled, errors) = blueprint.compile();
    assert(errors.isEmpty, 'RelayConnectionMachine blueprint invalid: $errors');
    _machine = compiled!..start();
  }

  /// Current relay connection state observed by the workspace.
  ClientConnectionState get connectionState => _connectionState;

  /// Latest fatal authentication error message, cleared upon authentication.
  String? get authErrorMessage => _authErrorMessage;

  /// Whether web workspace resume reconciliation has already completed.
  bool get webResumeReconciled => _webResumeReconciled;

  /// Whether [dispose] has been called on this machine.
  bool get isDisposed => _disposed;

  /// Transitions to [ClientConnectionState.connecting].
  void markConnecting() => _dispatch(.connecting);

  /// Transitions recoverable states to [ClientConnectionState.reconnecting].
  ///
  /// Ignored while in [ClientConnectionState.authFailed].
  void markConnectFailed() => _dispatch(.connectFailed);

  /// Transitions recoverable states to [ClientConnectionState.reconnecting].
  ///
  /// Ignored while in [ClientConnectionState.authFailed].
  void markDisconnected() => _dispatch(.disconnected);

  /// Transitions to [ClientConnectionState.authenticated] and clears
  /// [authErrorMessage].
  void markAuthAccepted() => _dispatch(.authAccepted);

  /// Transitions to [ClientConnectionState.authenticated] and clears
  /// [authErrorMessage].
  void markSessionDirectoryReceived() => _dispatch(.sessionDirectory);

  /// Transitions to (or updates) [ClientConnectionState.authFailed] with
  /// [message], updating [connectionState] and [authErrorMessage] before
  /// notifying the `onAuthFailed` callback.
  void markAuthFailed(String message) => _dispatch(.authFailed, message);

  /// Transitions to [ClientConnectionState.unconnected] and clears
  /// [authErrorMessage].
  void markUnconnected() => _dispatch(.unconnected);

  /// Marks web workspace resume reconciliation as completed.
  void markWebResumeReconciled() {
    if (_disposed) return;
    _webResumeReconciled = true;
  }

  /// Resets web workspace resume reconciliation so a subsequent directory frame
  /// can reconcile pending tabs.
  void resetWebResumeReconciled() {
    if (_disposed) return;
    _webResumeReconciled = false;
  }

  /// Halts the underlying state machine; all subsequent mutating calls become
  /// strict no-ops.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _machine.stop();
  }

  void _dispatch(_RelayConnectionEvent event, [Object? data]) {
    if (_disposed) return;
    unawaited(_machine.handle(event, data));
  }

  void _enterUnconnected() {
    _connectionState = ClientConnectionState.unconnected;
    _authErrorMessage = null;
  }

  void _enterConnecting() {
    _connectionState = ClientConnectionState.connecting;
  }

  void _enterAuthenticated() {
    _connectionState = ClientConnectionState.authenticated;
    _authErrorMessage = null;
  }

  void _enterReconnecting() {
    _connectionState = ClientConnectionState.reconnecting;
  }

  void _recordAuthError(_RelayConnectionEvent? _, Object? data) {
    if (data case final String message) {
      _authErrorMessage = message;
    }
  }

  void _enterAuthFailed() {
    _connectionState = ClientConnectionState.authFailed;
    if (_authErrorMessage case final String message) {
      _onAuthFailed?.call(message);
    }
  }

  void _onRepeatAuthFailed(_RelayConnectionEvent? _, Object? data) {
    if (data case final String message) {
      _authErrorMessage = message;
      _onAuthFailed?.call(message);
    }
  }
}
