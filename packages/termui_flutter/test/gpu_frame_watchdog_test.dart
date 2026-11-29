import 'dart:ui' show FrameTiming;

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:termui_flutter/termui_flutter.dart';

void main() {
  group('GpuFrameWatchdog source-scoped active custom shaders', () {
    test(
      'keeps cli and host shader sets isolated without clobbering each other',
      () {
        final watchdog = GpuFrameWatchdog(
          isBuiltinPreset: (id) => id == 'preset:crt',
        );
        addTearDown(watchdog.dispose);

        // Register host user/draft shader.
        watchdog.setActiveCustomShaders(const <String>[
          'editor:pane-1',
          'preset:crt',
        ], source: 'host');
        expect(
          watchdog.activeCustomShaderIds,
          equals(<String>{'editor:pane-1'}),
        );

        // Default source ('cli') updates must not wipe 'host' shaders.
        watchdog.setActiveCustomShaders(const <String>['cli:spark']);
        expect(
          watchdog.activeCustomShaderIds,
          equals(<String>{'editor:pane-1', 'cli:spark'}),
        );

        // Clearing 'cli' shaders leaves 'host' shaders active.
        watchdog.setActiveCustomShaders(const <String>[]);
        expect(
          watchdog.activeCustomShaderIds,
          equals(<String>{'editor:pane-1'}),
        );
        expect(watchdog.isActiveCustomShader('editor:pane-1'), isTrue);
        expect(watchdog.isActiveCustomShader('cli:spark'), isFalse);

        // Updating 'host' leaves newly added 'cli' shaders active.
        watchdog.setActiveCustomShaders(const <String>[
          'cli:ripple',
        ], source: 'cli');
        watchdog.setActiveCustomShaders(const <String>[
          'user:custom.glsl',
        ], source: 'host');
        expect(
          watchdog.activeCustomShaderIds,
          equals(<String>{'cli:ripple', 'user:custom.glsl'}),
        );

        // Clearing 'host' preserves 'cli'.
        watchdog.setActiveCustomShaders(const <String>[], source: 'host');
        expect(watchdog.activeCustomShaderIds, equals(<String>{'cli:ripple'}));
      },
    );

    test('quarantines slow shaders independently across sources and cleans up on clearQuarantine/reset', () {
      final quarantined = <String>[];
      final watchdog = GpuFrameWatchdog(
        slowFrameThreshold: const Duration(milliseconds: 20),
        consecutiveSlowFrameLimit: 2,
        onShaderQuarantined: (id, _) => quarantined.add(id),
      );
      addTearDown(watchdog.dispose);

      watchdog.setActiveCustomShaders(const <String>['cli:fx'], source: 'cli');
      watchdog.setActiveCustomShaders(const <String>[
        'host:draft',
      ], source: 'host');

      // Slow frames only on host:draft quarantine host:draft without affecting cli:fx.
      watchdog.recordShaderFrameDuration(
        'host:draft',
        const Duration(milliseconds: 40),
      );
      watchdog.recordShaderFrameDuration(
        'host:draft',
        const Duration(milliseconds: 45),
      );
      expect(watchdog.isQuarantined('host:draft'), isTrue);
      expect(watchdog.isQuarantined('cli:fx'), isFalse);
      expect(quarantined, equals(<String>['host:draft']));

      // clearQuarantine lifts quarantine for a specific ID or all IDs.
      watchdog.clearQuarantine('host:draft');
      expect(watchdog.isQuarantined('host:draft'), isFalse);

      // Quarantine both via frame timing, then reset().
      watchdog.recordFrameTiming(const Duration(milliseconds: 50));
      watchdog.recordFrameTiming(const Duration(milliseconds: 50));
      expect(
        watchdog.quarantinedShaderIds,
        equals(<String>{'cli:fx', 'host:draft'}),
      );

      watchdog.reset();
      expect(watchdog.activeCustomShaderIds, isEmpty);
      expect(watchdog.quarantinedShaderIds, isEmpty);

      // Re-adding 'cli' after reset must NOT resurrect old 'host' entries.
      watchdog.setActiveCustomShaders(const <String>[
        'cli:fresh',
      ], source: 'cli');
      expect(watchdog.activeCustomShaderIds, equals(<String>{'cli:fresh'}));
    });

    test('dispose clears per-source maps and ignores subsequent updates', () {
      final watchdog = GpuFrameWatchdog();
      watchdog.setActiveCustomShaders(const <String>[
        'host:draft',
      ], source: 'host');
      watchdog.dispose();

      expect(watchdog.isDisposed, isTrue);
      expect(watchdog.activeCustomShaderIds, isEmpty);

      watchdog.setActiveCustomShaders(const <String>[
        'cli:after',
      ], source: 'cli');
      expect(watchdog.activeCustomShaderIds, isEmpty);
    });

    test('skips per-shader warmup frames before slow-frame quarantine while still quarantining explicit GPU failures immediately', () {
      final quarantined = <String>[];
      final watchdog = GpuFrameWatchdog(
        slowFrameThreshold: const Duration(milliseconds: 33),
        consecutiveSlowFrameLimit: 3,
        warmupFrameCount: 4,
        onShaderQuarantined: (id, _) => quarantined.add(id),
      );
      addTearDown(watchdog.dispose);

      watchdog.setActiveCustomShaders(const <String>[
        'host:circles',
      ], source: 'host');
      expect(watchdog.warmupFramesRemainingFor('host:circles'), equals(4));

      // 4 slow warmup frames are recorded for telemetry but never quarantine.
      for (var i = 0; i < 4; i++) {
        watchdog.recordShaderFrameDuration(
          'host:circles',
          const Duration(milliseconds: 60),
        );
      }
      expect(watchdog.warmupFramesRemainingFor('host:circles'), equals(0));
      expect(watchdog.consecutiveSlowFramesFor('host:circles'), equals(0));
      expect(
        watchdog.lastFrameDurationFor('host:circles'),
        equals(const Duration(milliseconds: 60)),
      );
      expect(watchdog.isQuarantined('host:circles'), isFalse);

      // Adding a sibling shader gives only the new shader its own warmup.
      watchdog.setActiveCustomShaders(const <String>[
        'host:circles',
        'host:aurora',
      ], source: 'host');
      expect(watchdog.warmupFramesRemainingFor('host:circles'), equals(0));
      expect(watchdog.warmupFramesRemainingFor('host:aurora'), equals(4));

      // Next 3 slow frames quarantine host:circles while host:aurora warms up.
      for (var i = 0; i < 3; i++) {
        watchdog.recordFrameTiming(const Duration(milliseconds: 55));
      }
      expect(watchdog.isQuarantined('host:circles'), isTrue);
      expect(watchdog.isQuarantined('host:aurora'), isFalse);
      expect(watchdog.warmupFramesRemainingFor('host:aurora'), equals(1));
      expect(quarantined, equals(<String>['host:circles']));

      // clearQuarantine restores warmup for the resumed shader.
      watchdog.clearQuarantine('host:circles');
      expect(watchdog.isQuarantined('host:circles'), isFalse);
      expect(watchdog.warmupFramesRemainingFor('host:circles'), equals(4));

      // Explicit command buffer failure still quarantines during warmup.
      final token = watchdog.beginCommandSubmission(const <String>[
        'host:circles',
      ]);
      watchdog.completeCommandSubmission(token, success: false);
      expect(watchdog.isQuarantined('host:circles'), isTrue);

      // resetWarmup refreshes active shaders and reset() clears warmup state.
      watchdog.resetWarmup();
      expect(watchdog.warmupFramesRemainingFor('host:aurora'), equals(4));
      watchdog.reset();
      expect(watchdog.warmupFramesRemainingFor('host:aurora'), equals(0));
    });

    test('setActiveCustomShaders trims source keys and rejects blank sources', () {
      final watchdog = GpuFrameWatchdog();
      addTearDown(watchdog.dispose);

      expect(
        () => watchdog.setActiveCustomShaders(const <String>[
          'orphan:shader',
        ], source: ''),
        throwsArgumentError,
      );
      expect(
        () => watchdog.setActiveCustomShaders(const <String>[
          'orphan:shader',
        ], source: '   \t\n '),
        throwsArgumentError,
      );
      expect(watchdog.activeCustomShaderIds, isEmpty);

      // Whitespace-padded source normalizes to the same key as trimmed source.
      watchdog.setActiveCustomShaders(const <String>[
        'host:trimmed',
      ], source: ' host ');
      expect(watchdog.activeCustomShaderIds, equals(<String>{'host:trimmed'}));
      watchdog.setActiveCustomShaders(const <String>[], source: 'host');
      expect(watchdog.activeCustomShaderIds, isEmpty);
    });
  });

  group('GpuFrameWatchdog suspension and OS sleep-gap guard', () {
    testWidgets(
      'setSuspended cancels pending submissions, ignores samples while suspended, and resets warmup on resume',
      (tester) async {
        final quarantined = <String>[];
        final watchdog = GpuFrameWatchdog(
          slowFrameThreshold: const Duration(milliseconds: 33),
          consecutiveSlowFrameLimit: 3,
          completionTimeout: const Duration(seconds: 2),
          warmupFrameCount: 3,
          onShaderQuarantined: (id, _) => quarantined.add(id),
        );
        addTearDown(watchdog.dispose);

        watchdog.setActiveCustomShaders(const <String>[
          'host:bg',
        ], source: 'host');
        watchdog.setActiveBuiltinPresets(true);

        // Drain initial warmup and build a partial slow streak + pending submission.
        for (var i = 0; i < 3; i++) {
          watchdog.recordShaderFrameDuration(
            'host:bg',
            const Duration(milliseconds: 10),
          );
        }
        expect(watchdog.warmupFramesRemainingFor('host:bg'), equals(0));
        watchdog.recordShaderFrameDuration(
          'host:bg',
          const Duration(milliseconds: 50),
        );
        watchdog.recordShaderFrameDuration(
          'host:bg',
          const Duration(milliseconds: 50),
        );
        expect(watchdog.consecutiveSlowFramesFor('host:bg'), equals(2));

        final pendingToken = watchdog.beginCommandSubmission(const <String>[
          'host:bg',
        ]);
        expect(pendingToken, isNonZero);
        expect(watchdog.pendingSubmissionCount, equals(1));

        // Suspend: cancels pending submissions, clears slow streaks, ignores work.
        expect(watchdog.isSuspended, isFalse);
        watchdog.setSuspended(true);
        expect(watchdog.isSuspended, isTrue);
        expect(watchdog.pendingSubmissionCount, equals(0));
        expect(watchdog.consecutiveSlowFramesFor('host:bg'), equals(0));

        // Redundant setSuspended(true) is a safe no-op.
        watchdog.setSuspended(true);
        expect(watchdog.isSuspended, isTrue);

        // Submissions, completions, and slow timings are ignored while suspended.
        expect(
          watchdog.beginCommandSubmission(const <String>['host:bg']),
          equals(0),
        );
        watchdog.completeCommandSubmission(pendingToken, success: false);
        for (var i = 0; i < 5; i++) {
          watchdog.recordShaderFrameDuration(
            'host:bg',
            const Duration(milliseconds: 80),
          );
          watchdog.recordFrameTiming(const Duration(milliseconds: 80));
          watchdog.recordWebGlTimerQueryResult(80 * 1000 * 1000);
          watchdog.recordPresetFrameDuration(const Duration(milliseconds: 80));
          watchdog.handleFrameTimings(<FrameTiming>[
            FrameTiming(
              vsyncStart: 0,
              buildStart: 0,
              buildFinish: 1000,
              rasterStart: 1000,
              rasterFinish: 81000,
              rasterFinishWallTime: 81000,
            ),
          ]);
        }
        await tester.pump(const Duration(seconds: 3));
        expect(watchdog.isQuarantined('host:bg'), isFalse);
        expect(watchdog.throttledPresetMaxFps, isNull);
        expect(quarantined, isEmpty);

        // Unsuspend: refreshes warmup grace window for wake-up frames.
        watchdog.setSuspended(false);
        expect(watchdog.isSuspended, isFalse);
        expect(watchdog.warmupFramesRemainingFor('host:bg'), equals(3));

        // 3 slow wake-up frames consume warmup without quarantining.
        for (var i = 0; i < 3; i++) {
          watchdog.recordShaderFrameDuration(
            'host:bg',
            const Duration(milliseconds: 60),
          );
        }
        expect(watchdog.isQuarantined('host:bg'), isFalse);
        expect(watchdog.warmupFramesRemainingFor('host:bg'), equals(0));

        // Next 3 slow frames after warmup DO quarantine normally.
        for (var i = 0; i < 3; i++) {
          watchdog.recordShaderFrameDuration(
            'host:bg',
            const Duration(milliseconds: 60),
          );
        }
        expect(watchdog.isQuarantined('host:bg'), isTrue);
        expect(quarantined, equals(<String>['host:bg']));

        // setSuspended after dispose is ignored.
        watchdog.dispose();
        watchdog.setSuspended(true);
        expect(watchdog.isSuspended, isFalse);
      },
    );

    testWidgets(
      'OS sleep / clock-jump gap guard discards stale submissions and resets warmup instead of quarantining',
      (tester) async {
        var now = DateTime.utc(2026, 11, 28, 12);
        await withClock(Clock(() => now), () async {
          final quarantined = <String>[];
          final watchdog = GpuFrameWatchdog(
            completionTimeout: const Duration(seconds: 2),
            warmupFrameCount: 4,
            onShaderQuarantined: (id, _) => quarantined.add(id),
          );
          addTearDown(watchdog.dispose);

          watchdog.setActiveCustomShaders(const <String>[
            'host:idle',
          ], source: 'host');
          for (var i = 0; i < 4; i++) {
            watchdog.recordShaderFrameDuration(
              'host:idle',
              const Duration(milliseconds: 8),
            );
          }
          expect(watchdog.warmupFramesRemainingFor('host:idle'), equals(0));

          final token = watchdog.beginCommandSubmission(const <String>[
            'host:idle',
          ]);
          expect(token, isNonZero);
          expect(watchdog.pendingSubmissionCount, equals(1));

          // Simulate OS sleep / Windows screen lock: wall clock jumps 10s
          // between consecutive 250ms sweep ticks.
          now = now.add(const Duration(seconds: 10));
          await tester.pump(const Duration(milliseconds: 250));

          expect(watchdog.isQuarantined('host:idle'), isFalse);
          expect(quarantined, isEmpty);
          expect(watchdog.pendingSubmissionCount, equals(0));
          expect(watchdog.warmupFramesRemainingFor('host:idle'), equals(4));

          // Simulate backward NTP clock jump: also discards stale submission
          // cleanly and resets warmup without quarantining.
          for (var i = 0; i < 4; i++) {
            watchdog.recordShaderFrameDuration(
              'host:idle',
              const Duration(milliseconds: 8),
            );
          }
          expect(
            watchdog.beginCommandSubmission(const <String>['host:idle']),
            isNonZero,
          );
          now = now.subtract(const Duration(seconds: 5));
          await tester.pump(const Duration(milliseconds: 250));
          expect(watchdog.isQuarantined('host:idle'), isFalse);
          expect(watchdog.pendingSubmissionCount, equals(0));
          expect(watchdog.warmupFramesRemainingFor('host:idle'), equals(4));
        });
      },
    );

    testWidgets(
      'live GPU command timeout still quarantines when sweep ticks advance normally without a sleep gap',
      (tester) async {
        var now = DateTime.utc(2026, 11, 28, 12);
        await withClock(Clock(() => now), () async {
          final quarantined = <String>[];
          final watchdog = GpuFrameWatchdog(
            completionTimeout: const Duration(seconds: 2),
            onShaderQuarantined: (id, _) => quarantined.add(id),
          );
          addTearDown(watchdog.dispose);

          watchdog.setActiveCustomShaders(const <String>[
            'host:hang',
          ], source: 'host');
          final token = watchdog.beginCommandSubmission(const <String>[
            'host:hang',
          ]);
          expect(token, isNonZero);

          // Advance wall clock smoothly in 250ms sweep steps across 2 seconds.
          for (var i = 0; i < 8; i++) {
            now = now.add(const Duration(milliseconds: 250));
            await tester.pump(const Duration(milliseconds: 250));
          }

          expect(watchdog.isQuarantined('host:hang'), isTrue);
          expect(quarantined, equals(<String>['host:hang']));
          expect(watchdog.pendingSubmissionCount, equals(0));
        });
      },
    );
  });
}
