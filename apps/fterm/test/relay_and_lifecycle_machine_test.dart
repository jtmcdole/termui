import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/workspace/relay_connection_machine.dart';
import 'package:fterm/src/workspace/workspace_lifecycle_machine.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';

void main() {
  group('RelayConnectionMachine', () {
    test('starts unconnected with initial webResumeReconciled value', () {
      final reconciled = RelayConnectionMachine(
        initialWebResumeReconciled: true,
      );
      expect(reconciled.connectionState, ClientConnectionState.unconnected);
      expect(reconciled.authErrorMessage, isNull);
      expect(reconciled.webResumeReconciled, isTrue);
      expect(reconciled.isDisposed, isFalse);

      final pending = RelayConnectionMachine(initialWebResumeReconciled: false);
      expect(pending.webResumeReconciled, isFalse);

      reconciled.dispose();
      pending.dispose();
    });

    test(
      'transitions across recoverable states and clears auth error on auth',
      () {
        final machine = RelayConnectionMachine(
          initialWebResumeReconciled: false,
        );
        addTearDown(machine.dispose);

        machine.markConnecting();
        expect(machine.connectionState, ClientConnectionState.connecting);

        machine.markConnectFailed();
        expect(machine.connectionState, ClientConnectionState.reconnecting);

        machine.markConnecting();
        expect(machine.connectionState, ClientConnectionState.connecting);

        machine.markAuthAccepted();
        expect(machine.connectionState, ClientConnectionState.authenticated);
        expect(machine.authErrorMessage, isNull);

        machine.markDisconnected();
        expect(machine.connectionState, ClientConnectionState.reconnecting);

        machine.markSessionDirectoryReceived();
        expect(machine.connectionState, ClientConnectionState.authenticated);
        expect(machine.authErrorMessage, isNull);

        machine.markUnconnected();
        expect(machine.connectionState, ClientConnectionState.unconnected);
      },
    );

    test(
      'unconnected transitions to reconnecting on disconnect and connectFailed',
      () {
        final onDisconnect = RelayConnectionMachine(
          initialWebResumeReconciled: true,
        );
        addTearDown(onDisconnect.dispose);
        onDisconnect.markDisconnected();
        expect(
          onDisconnect.connectionState,
          ClientConnectionState.reconnecting,
        );

        final onConnectFailed = RelayConnectionMachine(
          initialWebResumeReconciled: true,
        );
        addTearDown(onConnectFailed.dispose);
        onConnectFailed.markConnectFailed();
        expect(
          onConnectFailed.connectionState,
          ClientConnectionState.reconnecting,
        );
      },
    );

    test('authFailed ignores stale connectFailed and disconnected events', () {
      final observed =
          <
            ({
              ClientConnectionState state,
              String? error,
              String callbackMessage,
            })
          >[];
      late final RelayConnectionMachine machine;
      machine = RelayConnectionMachine(
        initialWebResumeReconciled: true,
        onAuthFailed: (message) {
          observed.add((
            state: machine.connectionState,
            error: machine.authErrorMessage,
            callbackMessage: message,
          ));
        },
      );
      addTearDown(machine.dispose);

      machine.markConnecting();
      machine.markAuthFailed('Invalid bearer token');
      expect(machine.connectionState, ClientConnectionState.authFailed);
      expect(machine.authErrorMessage, 'Invalid bearer token');
      expect(observed, [
        (
          state: ClientConnectionState.authFailed,
          error: 'Invalid bearer token',
          callbackMessage: 'Invalid bearer token',
        ),
      ]);

      // Stale transport errors must not clobber authFailed.
      machine.markConnectFailed();
      expect(machine.connectionState, ClientConnectionState.authFailed);
      expect(machine.authErrorMessage, 'Invalid bearer token');

      machine.markDisconnected();
      expect(machine.connectionState, ClientConnectionState.authFailed);
      expect(machine.authErrorMessage, 'Invalid bearer token');

      // Repeated authFailed updates message and notifies synchronously.
      machine.markAuthFailed('Token expired');
      expect(machine.connectionState, ClientConnectionState.authFailed);
      expect(machine.authErrorMessage, 'Token expired');
      expect(observed.last, (
        state: ClientConnectionState.authFailed,
        error: 'Token expired',
        callbackMessage: 'Token expired',
      ));
    });

    test('recovers from authFailed via connecting, authAccepted, sessionDirectory, and unconnected', () {
      final machine = RelayConnectionMachine(initialWebResumeReconciled: true);
      addTearDown(machine.dispose);

      // Recover via markConnecting -> re-enters recoverable superstate.
      machine.markAuthFailed('Bad token');
      machine.markConnecting();
      expect(machine.connectionState, ClientConnectionState.connecting);
      expect(machine.authErrorMessage, 'Bad token');

      // Disconnecting after recovery returns to reconnecting.
      machine.markDisconnected();
      expect(machine.connectionState, ClientConnectionState.reconnecting);

      // Recover directly via markAuthAccepted clears authErrorMessage.
      machine.markAuthFailed('Bad role');
      machine.markAuthAccepted();
      expect(machine.connectionState, ClientConnectionState.authenticated);
      expect(machine.authErrorMessage, isNull);

      // Recover directly via markSessionDirectoryReceived clears error.
      machine.markAuthFailed('Auth timeout');
      machine.markSessionDirectoryReceived();
      expect(machine.connectionState, ClientConnectionState.authenticated);
      expect(machine.authErrorMessage, isNull);

      // Recover directly via markUnconnected re-enters recoverable and clears error.
      machine.markAuthFailed('Revoked');
      machine.markUnconnected();
      expect(machine.connectionState, ClientConnectionState.unconnected);
      expect(machine.authErrorMessage, isNull);
      machine.markConnectFailed();
      expect(machine.connectionState, ClientConnectionState.reconnecting);
    });

    test(
      'markWebResumeReconciled and resetWebResumeReconciled toggle flag',
      () {
        final machine = RelayConnectionMachine(
          initialWebResumeReconciled: false,
        );
        addTearDown(machine.dispose);

        expect(machine.webResumeReconciled, isFalse);
        machine.markWebResumeReconciled();
        expect(machine.webResumeReconciled, isTrue);
        machine.resetWebResumeReconciled();
        expect(machine.webResumeReconciled, isFalse);
      },
    );

    test('post-dispose calls are strict no-ops', () {
      var authFailedCalls = 0;
      final machine = RelayConnectionMachine(
        initialWebResumeReconciled: false,
        onAuthFailed: (_) => authFailedCalls++,
      );

      machine.markConnecting();
      machine.dispose();
      expect(machine.isDisposed, isTrue);

      // Duplicate dispose is safe.
      machine.dispose();
      expect(machine.isDisposed, isTrue);

      // All mutating calls leave prior state untouched and fire no callbacks.
      machine.markConnectFailed();
      machine.markDisconnected();
      machine.markAuthAccepted();
      machine.markSessionDirectoryReceived();
      machine.markAuthFailed('Should be ignored');
      machine.markUnconnected();
      machine.markConnecting();
      machine.markWebResumeReconciled();
      machine.resetWebResumeReconciled();

      expect(machine.connectionState, ClientConnectionState.connecting);
      expect(machine.authErrorMessage, isNull);
      expect(machine.webResumeReconciled, isFalse);
      expect(authFailedCalls, 0);
    });
  });

  group('WorkspaceLifecycleMachine', () {
    test('starts unstarted, supports startup geometry before start, and keeps tryStart idempotent', () {
      var disposeCalls = 0;
      final machine = WorkspaceLifecycleMachine(
        onDispose: () => disposeCalls++,
      );

      expect(machine.isStarted, isFalse);
      expect(machine.isDisposed, isFalse);
      expect(machine.isApplyingStartupGeometry, isFalse);

      // Splash-gated desktop launch: startup geometry completes while unstarted.
      expect(machine.beginStartupGeometry(), isTrue);
      expect(machine.isApplyingStartupGeometry, isTrue);
      expect(machine.isStarted, isFalse);
      expect(machine.beginStartupGeometry(), isFalse);
      machine.endStartupGeometry();
      expect(machine.isApplyingStartupGeometry, isFalse);

      // Extra endStartupGeometry in geometryIdle is a safe no-op.
      machine.endStartupGeometry();
      expect(machine.isApplyingStartupGeometry, isFalse);

      // First tryStart succeeds; duplicate tryStart is idempotent no-op.
      expect(machine.tryStart(), isTrue);
      expect(machine.isStarted, isTrue);
      expect(machine.isDisposed, isFalse);
      expect(machine.tryStart(), isFalse);

      // Startup geometry toggles cleanly while running.
      expect(machine.beginStartupGeometry(), isTrue);
      expect(machine.isApplyingStartupGeometry, isTrue);

      // Duplicate begin while already applying returns false without exiting.
      expect(machine.beginStartupGeometry(), isFalse);
      expect(machine.isApplyingStartupGeometry, isTrue);

      // Duplicate tryStart while applying does not disrupt startup geometry.
      expect(machine.tryStart(), isFalse);
      expect(machine.isApplyingStartupGeometry, isTrue);

      machine.endStartupGeometry();
      expect(machine.isApplyingStartupGeometry, isFalse);

      expect(disposeCalls, 0);
      expect(machine.tryDispose(), isTrue);
      expect(disposeCalls, 1);
    });

    test(
      'tryStart while applyingStartupGeometry preserves active geometry region',
      () {
        var disposeCalls = 0;
        final machine = WorkspaceLifecycleMachine(
          onDispose: () => disposeCalls++,
        );

        // Non-splash desktop launch: beginStartupGeometry runs before tryStart.
        expect(machine.beginStartupGeometry(), isTrue);
        expect(machine.isStarted, isFalse);
        expect(machine.isApplyingStartupGeometry, isTrue);

        expect(machine.tryStart(), isTrue);
        expect(machine.isStarted, isTrue);
        expect(machine.isApplyingStartupGeometry, isTrue);

        machine.endStartupGeometry();
        expect(machine.isStarted, isTrue);
        expect(machine.isApplyingStartupGeometry, isFalse);

        expect(machine.tryDispose(), isTrue);
        expect(disposeCalls, 1);
      },
    );

    test('tryDispose from unstarted + applyingStartupGeometry clears geometry before onDispose', () {
      final observed = <({bool started, bool disposed, bool applying})>[];
      late final WorkspaceLifecycleMachine machine;
      machine = WorkspaceLifecycleMachine(
        onDispose: () {
          observed.add((
            started: machine.isStarted,
            disposed: machine.isDisposed,
            applying: machine.isApplyingStartupGeometry,
          ));
        },
      );

      expect(machine.beginStartupGeometry(), isTrue);
      expect(machine.isStarted, isFalse);
      expect(machine.isApplyingStartupGeometry, isTrue);

      expect(machine.tryDispose(), isTrue);
      expect(machine.isStarted, isFalse);
      expect(machine.isDisposed, isTrue);
      expect(machine.isApplyingStartupGeometry, isFalse);
      expect(observed, [(started: false, disposed: true, applying: false)]);

      // Post-dispose operations and duplicate dispose are no-ops.
      expect(machine.tryDispose(), isFalse);
      expect(machine.tryStart(), isFalse);
      expect(machine.beginStartupGeometry(), isFalse);
      machine.endStartupGeometry();
      expect(observed, hasLength(1));
    });

    test(
      'tryDispose from unstarted fires onDispose once with synchronous state',
      () {
        final observed = <({bool started, bool disposed, bool applying})>[];
        late final WorkspaceLifecycleMachine machine;
        machine = WorkspaceLifecycleMachine(
          onDispose: () {
            observed.add((
              started: machine.isStarted,
              disposed: machine.isDisposed,
              applying: machine.isApplyingStartupGeometry,
            ));
          },
        );

        expect(machine.tryDispose(), isTrue);
        expect(machine.isStarted, isFalse);
        expect(machine.isDisposed, isTrue);
        expect(machine.isApplyingStartupGeometry, isFalse);
        expect(observed, [(started: false, disposed: true, applying: false)]);

        // Duplicate dispose and post-dispose operations are no-ops.
        expect(machine.tryDispose(), isFalse);
        expect(machine.tryStart(), isFalse);
        expect(machine.beginStartupGeometry(), isFalse);
        machine.endStartupGeometry();
        expect(observed, hasLength(1));
      },
    );

    test('tryDispose from running/idle fires onDispose once', () {
      final observed = <({bool started, bool disposed, bool applying})>[];
      late final WorkspaceLifecycleMachine machine;
      machine = WorkspaceLifecycleMachine(
        onDispose: () {
          observed.add((
            started: machine.isStarted,
            disposed: machine.isDisposed,
            applying: machine.isApplyingStartupGeometry,
          ));
        },
      );

      expect(machine.tryStart(), isTrue);
      expect(machine.tryDispose(), isTrue);
      expect(machine.isStarted, isTrue);
      expect(machine.isDisposed, isTrue);
      expect(machine.isApplyingStartupGeometry, isFalse);
      expect(observed, [(started: true, disposed: true, applying: false)]);

      expect(machine.tryDispose(), isFalse);
      expect(machine.tryStart(), isFalse);
      expect(machine.beginStartupGeometry(), isFalse);
      machine.endStartupGeometry();
      expect(observed, hasLength(1));
    });

    test('tryDispose from running/applyingStartupGeometry exits geometry before onDispose', () {
      final observed = <({bool started, bool disposed, bool applying})>[];
      late final WorkspaceLifecycleMachine machine;
      machine = WorkspaceLifecycleMachine(
        onDispose: () {
          observed.add((
            started: machine.isStarted,
            disposed: machine.isDisposed,
            applying: machine.isApplyingStartupGeometry,
          ));
        },
      );

      expect(machine.tryStart(), isTrue);
      expect(machine.beginStartupGeometry(), isTrue);
      expect(machine.isApplyingStartupGeometry, isTrue);

      expect(machine.tryDispose(), isTrue);
      expect(machine.isStarted, isTrue);
      expect(machine.isDisposed, isTrue);
      expect(machine.isApplyingStartupGeometry, isFalse);
      expect(observed, [(started: true, disposed: true, applying: false)]);

      // Post-dispose operations and duplicate dispose are no-ops.
      expect(machine.tryDispose(), isFalse);
      expect(machine.tryStart(), isFalse);
      expect(machine.beginStartupGeometry(), isFalse);
      machine.endStartupGeometry();
      expect(observed, hasLength(1));
    });
  });
}
