import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/workspace/shader_guard_machine.dart';

typedef _ObservedSnapshot = ({
  bool isEmergencyStopped,
  bool isAutoRecoverable,
  String? reason,
});

void main() {
  group('ShaderGuardMachine', () {
    test('starts healthy and handles manual trigger, resume, and toggle', () {
      final banners = <String>[];
      final stoppedSnapshots = <_ObservedSnapshot>[];
      final resumedSnapshots = <_ObservedSnapshot>[];
      var exhaustedCount = 0;

      late final ShaderGuardMachine machine;
      machine = ShaderGuardMachine(
        onEmergencyStopped: (banner) {
          banners.add(banner);
          stoppedSnapshots.add((
            isEmergencyStopped: machine.isEmergencyStopped,
            isAutoRecoverable: machine.isAutoRecoverable,
            reason: machine.reason,
          ));
        },
        onResumed: () {
          resumedSnapshots.add((
            isEmergencyStopped: machine.isEmergencyStopped,
            isAutoRecoverable: machine.isAutoRecoverable,
            reason: machine.reason,
          ));
        },
        onAutoRecoveryExhausted: () => exhaustedCount++,
      );
      addTearDown(machine.dispose);

      expect(machine.isEmergencyStopped, isFalse);
      expect(machine.isAutoRecoverable, isFalse);
      expect(machine.reason, isNull);
      expect(machine.isDisposed, isFalse);

      // Resuming while healthy is a no-op.
      expect(machine.resume(), isFalse);
      expect(resumedSnapshots, isEmpty);

      // Manual trigger without reason uses default banner.
      expect(machine.trigger(), isTrue);
      expect(machine.isEmergencyStopped, isTrue);
      expect(machine.isAutoRecoverable, isFalse);
      expect(machine.reason, isNull);
      expect(banners, equals(['Shaders stopped (Ctrl+Shift+F6 to resume).']));
      expect(
        stoppedSnapshots,
        equals([
          (isEmergencyStopped: true, isAutoRecoverable: false, reason: null),
        ]),
      );

      // Manual resume updates state synchronously BEFORE invoking onResumed.
      expect(machine.resume(), isTrue);
      expect(machine.isEmergencyStopped, isFalse);
      expect(machine.isAutoRecoverable, isFalse);
      expect(machine.reason, isNull);
      expect(
        resumedSnapshots,
        equals([
          (isEmergencyStopped: false, isAutoRecoverable: false, reason: null),
        ]),
      );

      // Toggle flips healthy -> manualStopped -> healthy.
      expect(machine.toggle(), isTrue);
      expect(machine.isEmergencyStopped, isTrue);
      expect(machine.isAutoRecoverable, isFalse);
      expect(banners.length, equals(2));

      expect(machine.toggle(), isTrue);
      expect(machine.isEmergencyStopped, isFalse);
      expect(machine.isAutoRecoverable, isFalse);
      expect(resumedSnapshots.length, equals(2));
      expect(exhaustedCount, equals(0));
    });

    test('trims and deduplicates reasons in manualStopped and ignores watchdog trips', () {
      final banners = <String>[];
      final stoppedSnapshots = <_ObservedSnapshot>[];

      late final ShaderGuardMachine machine;
      machine = ShaderGuardMachine(
        onEmergencyStopped: (banner) {
          banners.add(banner);
          stoppedSnapshots.add((
            isEmergencyStopped: machine.isEmergencyStopped,
            isAutoRecoverable: machine.isAutoRecoverable,
            reason: machine.reason,
          ));
        },
        onResumed: () {},
        onAutoRecoveryExhausted: () {},
      );
      addTearDown(machine.dispose);

      // Whitespace-only reason normalizes to null.
      expect(machine.trigger(reason: '   \t\n '), isTrue);
      expect(machine.reason, isNull);
      expect(banners, equals(['Shaders stopped (Ctrl+Shift+F6 to resume).']));

      // Duplicate manual trigger with null or blank reason is a no-op.
      expect(machine.trigger(), isFalse);
      expect(machine.trigger(reason: '   '), isFalse);
      expect(banners.length, equals(1));

      // Providing a non-empty reason updates state and notifies.
      expect(machine.trigger(reason: '  manual override  '), isTrue);
      expect(machine.reason, equals('manual override'));
      expect(banners.last, equals('Shaders stopped: manual override'));
      expect(stoppedSnapshots.last.reason, equals('manual override'));

      // Duplicate identical reason (even with surrounding whitespace) is a no-op.
      expect(machine.trigger(reason: 'manual override'), isFalse);
      expect(machine.trigger(reason: '  manual override  '), isFalse);
      expect(machine.trigger(), isFalse);
      expect(machine.reason, equals('manual override'));
      expect(banners.length, equals(2));

      // Watchdog auto-recoverable triggers are completely ignored in manualStopped.
      expect(
        machine.trigger(reason: 'late watchdog', autoRecoverable: true),
        isFalse,
      );
      expect(machine.isAutoRecoverable, isFalse);
      expect(machine.reason, equals('manual override'));
      expect(banners.length, equals(2));

      // tryAutoResume is ignored in manualStopped.
      expect(machine.tryAutoResume(workspaceVisible: true), isFalse);
      expect(machine.isEmergencyStopped, isTrue);

      // A new manual reason replaces the existing one.
      expect(machine.trigger(reason: 'driver reset'), isTrue);
      expect(machine.reason, equals('driver reset'));
      expect(banners.last, equals('Shaders stopped: driver reset'));
    });

    test('handles watchdog autoRecoverable triggers, reason updates, and manual downgrade', () {
      final banners = <String>[];
      final stoppedSnapshots = <_ObservedSnapshot>[];
      var resumedCount = 0;

      late final ShaderGuardMachine machine;
      machine = ShaderGuardMachine(
        onEmergencyStopped: (banner) {
          banners.add(banner);
          stoppedSnapshots.add((
            isEmergencyStopped: machine.isEmergencyStopped,
            isAutoRecoverable: machine.isAutoRecoverable,
            reason: machine.reason,
          ));
        },
        onResumed: () => resumedCount++,
        onAutoRecoveryExhausted: () {},
      );
      addTearDown(machine.dispose);

      // Watchdog trip enters autoRecoverableStopped.
      expect(
        machine.trigger(
          reason: '  Shader "fg" quarantined  ',
          autoRecoverable: true,
        ),
        isTrue,
      );
      expect(machine.isEmergencyStopped, isTrue);
      expect(machine.isAutoRecoverable, isTrue);
      expect(machine.reason, equals('Shader "fg" quarantined'));
      expect(banners.last, equals('Shaders stopped: Shader "fg" quarantined'));
      expect(
        stoppedSnapshots.last,
        equals((
          isEmergencyStopped: true,
          isAutoRecoverable: true,
          reason: 'Shader "fg" quarantined',
        )),
      );

      // Repeated watchdog trigger with null, blank, or identical reason is a no-op.
      expect(machine.trigger(autoRecoverable: true), isFalse);
      expect(machine.trigger(reason: '  ', autoRecoverable: true), isFalse);
      expect(
        machine.trigger(
          reason: 'Shader "fg" quarantined',
          autoRecoverable: true,
        ),
        isFalse,
      );
      expect(banners.length, equals(1));

      // Watchdog trigger with a new reason updates reason while staying auto-recoverable.
      expect(
        machine.trigger(reason: 'GPU command timed out', autoRecoverable: true),
        isTrue,
      );
      expect(machine.isAutoRecoverable, isTrue);
      expect(machine.reason, equals('GPU command timed out'));
      expect(banners.last, equals('Shaders stopped: GPU command timed out'));

      // Manual trigger without reason downgrades to manualStopped and clears reason.
      expect(machine.trigger(), isTrue);
      expect(machine.isEmergencyStopped, isTrue);
      expect(machine.isAutoRecoverable, isFalse);
      expect(machine.reason, isNull);
      expect(
        banners.last,
        equals('Shaders stopped (Ctrl+Shift+F6 to resume).'),
      );
      expect(stoppedSnapshots.last.isAutoRecoverable, isFalse);
      expect(machine.tryAutoResume(workspaceVisible: true), isFalse);

      // Resume and test downgrading with an explicit manual reason.
      expect(machine.resume(), isTrue);
      expect(resumedCount, equals(1));

      expect(
        machine.trigger(reason: 'watchdog trip', autoRecoverable: true),
        isTrue,
      );
      expect(machine.trigger(reason: '  user locked off  '), isTrue);
      expect(machine.isEmergencyStopped, isTrue);
      expect(machine.isAutoRecoverable, isFalse);
      expect(machine.reason, equals('user locked off'));
      expect(banners.last, equals('Shaders stopped: user locked off'));
    });

    test('enforces bounded 3-in-60s auto-recovery budget, latches permanent stop, and respects visibility and sliding window', () {
      var now = DateTime.utc(2026, 11, 28, 12);
      final resumedSnapshots = <_ObservedSnapshot>[];
      final exhaustedSnapshots = <_ObservedSnapshot>[];

      late final ShaderGuardMachine machine;
      machine = ShaderGuardMachine(
        clock: Clock(() => now),
        onEmergencyStopped: (_) {},
        onResumed: () {
          resumedSnapshots.add((
            isEmergencyStopped: machine.isEmergencyStopped,
            isAutoRecoverable: machine.isAutoRecoverable,
            reason: machine.reason,
          ));
        },
        onAutoRecoveryExhausted: () {
          exhaustedSnapshots.add((
            isEmergencyStopped: machine.isEmergencyStopped,
            isAutoRecoverable: machine.isAutoRecoverable,
            reason: machine.reason,
          ));
        },
      );
      addTearDown(machine.dispose);

      // Healthy tryAutoResume is a no-op.
      expect(machine.tryAutoResume(workspaceVisible: true), isFalse);
      expect(resumedSnapshots, isEmpty);
      expect(exhaustedSnapshots, isEmpty);

      // Hidden workspace does not auto-resume and does not consume budget.
      expect(machine.trigger(reason: 'hang #0', autoRecoverable: true), isTrue);
      expect(machine.tryAutoResume(workspaceVisible: false), isFalse);
      expect(machine.isEmergencyStopped, isTrue);
      expect(machine.isAutoRecoverable, isTrue);
      expect(resumedSnapshots, isEmpty);
      expect(exhaustedSnapshots, isEmpty);

      // First recovery succeeds (1/3 at t=0s).
      expect(machine.tryAutoResume(workspaceVisible: true), isTrue);
      expect(machine.isEmergencyStopped, isFalse);
      expect(machine.isAutoRecoverable, isFalse);
      expect(machine.reason, isNull);
      expect(
        resumedSnapshots.last,
        equals((
          isEmergencyStopped: false,
          isAutoRecoverable: false,
          reason: null,
        )),
      );

      // Second and third recoveries succeed within 60s (at t=15s, t=30s).
      for (var attempt = 2; attempt <= 3; attempt++) {
        now = now.add(const Duration(seconds: 15));
        expect(
          machine.trigger(reason: 'hang #$attempt', autoRecoverable: true),
          isTrue,
        );
        expect(machine.tryAutoResume(workspaceVisible: true), isTrue);
        expect(machine.isEmergencyStopped, isFalse);
      }
      expect(resumedSnapshots.length, equals(3));
      expect(exhaustedSnapshots, isEmpty);

      // 4th attempt within 60s (t=45s) exhausts budget and latches manualStopped.
      now = now.add(const Duration(seconds: 15));
      expect(machine.trigger(reason: 'hang #4', autoRecoverable: true), isTrue);
      expect(machine.tryAutoResume(workspaceVisible: true), isFalse);
      expect(machine.isEmergencyStopped, isTrue);
      expect(machine.isAutoRecoverable, isFalse);
      expect(machine.reason, equals('hang #4'));
      expect(resumedSnapshots.length, equals(3));
      expect(
        exhaustedSnapshots,
        equals([
          (
            isEmergencyStopped: true,
            isAutoRecoverable: false,
            reason: 'hang #4',
          ),
        ]),
      );

      // Once latched permanent, advancing > 60s still does not auto-resume.
      now = now.add(const Duration(seconds: 120));
      expect(machine.tryAutoResume(workspaceVisible: true), isFalse);
      expect(machine.isEmergencyStopped, isTrue);
      expect(machine.isAutoRecoverable, isFalse);
      expect(exhaustedSnapshots.length, equals(1));

      // Manual resume clears auto-recovery history so full budget is restored.
      expect(machine.resume(), isTrue);
      expect(machine.isEmergencyStopped, isFalse);

      // Sliding window expiry: 3 recoveries at t=0, t+10s, t+20s; advancing to
      // t+60s expires the oldest entry (cutoff == t0, !t0.isAfter(t0)).
      expect(
        machine.trigger(reason: 'window #1', autoRecoverable: true),
        isTrue,
      );
      expect(machine.tryAutoResume(workspaceVisible: true), isTrue);

      now = now.add(const Duration(seconds: 10));
      expect(
        machine.trigger(reason: 'window #2', autoRecoverable: true),
        isTrue,
      );
      expect(machine.tryAutoResume(workspaceVisible: true), isTrue);

      now = now.add(const Duration(seconds: 10));
      expect(
        machine.trigger(reason: 'window #3', autoRecoverable: true),
        isTrue,
      );
      expect(machine.tryAutoResume(workspaceVisible: true), isTrue);

      // Exactly 60s after window #1 expires it so window #4 succeeds.
      now = now.add(const Duration(seconds: 40));
      expect(
        machine.trigger(reason: 'window #4', autoRecoverable: true),
        isTrue,
      );
      expect(machine.tryAutoResume(workspaceVisible: true), isTrue);
      expect(machine.isEmergencyStopped, isFalse);
      expect(exhaustedSnapshots.length, equals(1));
    });

    test('toggle from autoRecoverableStopped manually resumes and clears auto-recovery history', () {
      var now = DateTime.utc(2026, 11, 28, 12);
      var exhaustedCount = 0;

      final machine = ShaderGuardMachine(
        clock: Clock(() => now),
        maxAutoRecoveries: 1,
        autoRecoveryWindow: const Duration(seconds: 30),
        onEmergencyStopped: (_) {},
        onResumed: () {},
        onAutoRecoveryExhausted: () => exhaustedCount++,
      );
      addTearDown(machine.dispose);

      // Consume the single allowed auto-recovery.
      expect(machine.trigger(reason: 'trip 1', autoRecoverable: true), isTrue);
      expect(machine.tryAutoResume(workspaceVisible: true), isTrue);

      // Trip again, then toggle() manually resumes and resets budget.
      now = now.add(const Duration(seconds: 5));
      expect(machine.trigger(reason: 'trip 2', autoRecoverable: true), isTrue);
      expect(machine.toggle(), isTrue);
      expect(machine.isEmergencyStopped, isFalse);

      // Because toggle() cleared history, the next auto-recovery succeeds.
      now = now.add(const Duration(seconds: 5));
      expect(machine.trigger(reason: 'trip 3', autoRecoverable: true), isTrue);
      expect(machine.tryAutoResume(workspaceVisible: true), isTrue);
      expect(exhaustedCount, equals(0));
    });

    test('dispose while stopped does not invoke onResumed and turns post-dispose calls into no-ops', () {
      for (final autoRecoverable in const <bool>[false, true]) {
        var stoppedCount = 0;
        var resumedCount = 0;
        var exhaustedCount = 0;

        final machine = ShaderGuardMachine(
          onEmergencyStopped: (_) => stoppedCount++,
          onResumed: () => resumedCount++,
          onAutoRecoveryExhausted: () => exhaustedCount++,
        );

        expect(
          machine.trigger(
            reason: 'active stop',
            autoRecoverable: autoRecoverable,
          ),
          isTrue,
        );
        expect(stoppedCount, equals(1));

        machine.dispose();
        expect(machine.isDisposed, isTrue);
        expect(resumedCount, equals(0));
        expect(exhaustedCount, equals(0));

        // Second dispose is idempotent.
        machine.dispose();
        expect(resumedCount, equals(0));

        // All post-dispose operations return false and invoke zero callbacks.
        expect(machine.trigger(reason: 'after dispose'), isFalse);
        expect(
          machine.trigger(reason: 'after dispose', autoRecoverable: true),
          isFalse,
        );
        expect(machine.resume(), isFalse);
        expect(machine.tryAutoResume(workspaceVisible: true), isFalse);
        expect(machine.toggle(), isFalse);
        expect(stoppedCount, equals(1));
        expect(resumedCount, equals(0));
        expect(exhaustedCount, equals(0));
      }
    });
  });
}
