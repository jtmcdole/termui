import 'dart:ui' as ui;
import 'dart:ui' show FrameTiming;

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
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

    test('source-scoped setSuspended isolates visibility, size_move, and resize sources', () {
      final watchdog = GpuFrameWatchdog(warmupFrameCount: 3);
      addTearDown(watchdog.dispose);
      watchdog.setActiveCustomShaders(const <String>[
        'host:bg',
      ], source: 'host');
      for (var i = 0; i < 3; i++) {
        watchdog.recordShaderFrameDuration(
          'host:bg',
          const Duration(milliseconds: 5),
        );
      }
      expect(watchdog.warmupFramesRemainingFor('host:bg'), equals(0));

      expect(
        () => watchdog.setSuspended(true, source: '   '),
        throwsArgumentError,
      );

      watchdog.setSuspended(true, source: 'visibility');
      watchdog.setSuspended(true, source: 'size_move');
      watchdog.setSuspended(true, source: 'host_resize:1');
      expect(watchdog.isSuspended, isTrue);

      // Resuming one source must not clobber remaining active sources.
      watchdog.setSuspended(false, source: 'host_resize:1');
      expect(watchdog.isSuspended, isTrue);
      expect(watchdog.warmupFramesRemainingFor('host:bg'), equals(0));

      watchdog.setSuspended(false, source: 'size_move');
      expect(watchdog.isSuspended, isTrue);

      // Resuming the final source clears suspension and resets warmup.
      watchdog.setSuspended(false, source: 'visibility');
      expect(watchdog.isSuspended, isFalse);
      expect(watchdog.warmupFramesRemainingFor('host:bg'), equals(3));
    });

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

  group('GpuFrameWatchdog per-shader frame budget overrides (#680)', () {
    test('expands slow-frame threshold for specific shaders without relaxing sibling defaults', () {
      final quarantined = <(String, String)>[];
      final watchdog = GpuFrameWatchdog(
        slowFrameThreshold: const Duration(milliseconds: 33),
        consecutiveSlowFrameLimit: 3,
        onShaderQuarantined: (id, reason) => quarantined.add((id, reason)),
      );
      addTearDown(watchdog.dispose);

      watchdog.setActiveCustomShaders(
        const <String>['host:heavy.glsl', 'host:normal.glsl'],
        source: 'host',
        frameBudgets: <String, ShaderFrameBudget>{
          'host:heavy.glsl': ShaderFrameBudget.limit(
            const Duration(milliseconds: 100),
          ),
        },
      );
      expect(
        watchdog.slowFrameThresholdFor('host:heavy.glsl'),
        equals(const Duration(milliseconds: 100)),
      );
      expect(
        watchdog.slowFrameThresholdFor('host:normal.glsl'),
        equals(const Duration(milliseconds: 33)),
      );

      // 60ms frames quarantine normal.glsl at 33ms, but heavy.glsl survives under its 100ms budget.
      for (var i = 0; i < 3; i++) {
        watchdog.recordFrameTiming(const Duration(milliseconds: 60));
      }
      expect(watchdog.isQuarantined('host:normal.glsl'), isTrue);
      expect(watchdog.isQuarantined('host:heavy.glsl'), isFalse);

      // Sustained >100ms frames still quarantine heavy.glsl and cite its 100ms threshold.
      for (var i = 0; i < 3; i++) {
        watchdog.recordShaderFrameDuration(
          'host:heavy.glsl',
          const Duration(milliseconds: 120),
        );
      }
      expect(watchdog.isQuarantined('host:heavy.glsl'), isTrue);
      expect(quarantined.last.$2, contains('exceeded 100ms'));
    });

    testWidgets(
      'ShaderFrameBudget.unlimited disables slow-frame e-stop while preserving hard GPU failure and timeout guards',
      (tester) async {
        var now = DateTime.utc(2026, 1, 1);
        await withClock(Clock(() => now), () async {
          final quarantined = <(String, String)>[];
          final watchdog = GpuFrameWatchdog(
            slowFrameThreshold: const Duration(milliseconds: 33),
            consecutiveSlowFrameLimit: 3,
            completionTimeout: const Duration(seconds: 2),
            onShaderQuarantined: (id, reason) => quarantined.add((id, reason)),
          );
          addTearDown(watchdog.dispose);

          watchdog.setActiveCustomShaders(
            const <String>['host:raymarch.glsl'],
            source: 'host',
            frameBudgets: const <String, ShaderFrameBudget>{
              'host:raymarch.glsl': ShaderFrameBudget.unlimited(),
            },
          );
          expect(watchdog.slowFrameThresholdFor('host:raymarch.glsl'), isNull);

          for (var i = 0; i < 10; i++) {
            watchdog.recordShaderFrameDuration(
              'host:raymarch.glsl',
              const Duration(milliseconds: 250),
            );
          }
          expect(watchdog.isQuarantined('host:raymarch.glsl'), isFalse);
          expect(
            watchdog.lastFrameDurationFor('host:raymarch.glsl'),
            equals(const Duration(milliseconds: 250)),
          );

          // Hard GPU command buffer failure still quarantines immediately.
          final failToken = watchdog.beginCommandSubmission(const <String>[
            'host:raymarch.glsl',
          ]);
          watchdog.completeCommandSubmission(failToken, success: false);
          expect(watchdog.isQuarantined('host:raymarch.glsl'), isTrue);
          expect(quarantined.last.$1, 'host:raymarch.glsl');

          // Completion timeout (>2s) still quarantines an unlimited shader.
          watchdog.clearQuarantine();
          final timeoutToken = watchdog.beginCommandSubmission(const <String>[
            'host:raymarch.glsl',
          ]);
          expect(timeoutToken, isNonZero);
          for (var i = 0; i < 8; i++) {
            now = now.add(const Duration(milliseconds: 250));
            await tester.pump(const Duration(milliseconds: 250));
          }
          expect(watchdog.isQuarantined('host:raymarch.glsl'), isTrue);
          expect(quarantined.last.$2, contains('timed out after 2000ms'));
        });
      },
    );

    test(
      'prunes per-shader budgets when shader deactivates or watchdog resets',
      () {
        final watchdog = GpuFrameWatchdog();
        addTearDown(watchdog.dispose);

        watchdog.setActiveCustomShaders(
          const <String>['host:heavy.glsl'],
          source: 'host',
          frameBudgets: <String, ShaderFrameBudget>{
            'host:heavy.glsl': ShaderFrameBudget.limit(
              const Duration(milliseconds: 120),
            ),
          },
        );
        expect(
          watchdog.frameBudgetFor('host:heavy.glsl'),
          equals(ShaderFrameBudget.limit(const Duration(milliseconds: 120))),
        );

        watchdog.setActiveCustomShaders(const <String>[], source: 'host');
        expect(watchdog.frameBudgetFor('host:heavy.glsl'), isNull);
        expect(
          watchdog.slowFrameThresholdFor('host:heavy.glsl'),
          equals(GpuFrameWatchdog.defaultSlowFrameThreshold),
        );

        // Re-activate then verify reset() clears all per-shader budgets too.
        watchdog.setActiveCustomShaders(
          const <String>['host:heavy.glsl'],
          source: 'host',
          frameBudgets: const <String, ShaderFrameBudget>{
            'host:heavy.glsl': ShaderFrameBudget.unlimited(),
          },
        );
        expect(
          watchdog.frameBudgetFor('host:heavy.glsl'),
          equals(const ShaderFrameBudget.unlimited()),
        );
        watchdog.reset();
        expect(watchdog.frameBudgetFor('host:heavy.glsl'), isNull);
        expect(
          watchdog.slowFrameThresholdFor('host:heavy.glsl'),
          equals(GpuFrameWatchdog.defaultSlowFrameThreshold),
        );
      },
    );

    test('cross-source budget merge enforces strictest threshold on colliding IDs', () {
      final watchdog = GpuFrameWatchdog(
        slowFrameThreshold: const Duration(milliseconds: 33),
      );
      addTearDown(watchdog.dispose);

      // Untrusted CLI source tracks 'shared_fx' with default 33ms budget.
      watchdog.setActiveCustomShaders(const <String>[
        'shared_fx',
      ], source: 'cli');
      // Host source registers the same ID with unlimited budget: CLI's 33ms
      // default MUST still win.
      watchdog.setActiveCustomShaders(
        const <String>['shared_fx'],
        source: 'host',
        frameBudgets: const <String, ShaderFrameBudget>{
          'shared_fx': ShaderFrameBudget.unlimited(),
        },
      );
      expect(watchdog.frameBudgetFor('shared_fx'), isNull);
      expect(
        watchdog.slowFrameThresholdFor('shared_fx'),
        equals(const Duration(milliseconds: 33)),
      );

      // Two sources with explicit limits keep the minimum regardless of order.
      watchdog.setActiveCustomShaders(
        const <String>['dual_fx'],
        source: 'host',
        frameBudgets: <String, ShaderFrameBudget>{
          'dual_fx': ShaderFrameBudget.limit(const Duration(milliseconds: 200)),
        },
      );
      watchdog.setActiveCustomShaders(
        const <String>['dual_fx'],
        source: 'preview',
        frameBudgets: <String, ShaderFrameBudget>{
          'dual_fx': ShaderFrameBudget.limit(const Duration(milliseconds: 66)),
        },
      );
      expect(
        watchdog.slowFrameThresholdFor('dual_fx'),
        equals(const Duration(milliseconds: 66)),
      );

      // Reverse order (66ms first, then 200ms) also keeps 66ms.
      watchdog.setActiveCustomShaders(
        const <String>['dual_rev'],
        source: 'host',
        frameBudgets: <String, ShaderFrameBudget>{
          'dual_rev': ShaderFrameBudget.limit(const Duration(milliseconds: 66)),
        },
      );
      watchdog.setActiveCustomShaders(
        const <String>['dual_rev'],
        source: 'preview',
        frameBudgets: <String, ShaderFrameBudget>{
          'dual_rev': ShaderFrameBudget.limit(
            const Duration(milliseconds: 200),
          ),
        },
      );
      expect(
        watchdog.slowFrameThresholdFor('dual_rev'),
        equals(const Duration(milliseconds: 66)),
      );
    });

    test('changing an active shader budget resets its slow-frame streak while unchanged effective threshold preserves it', () {
      final watchdog = GpuFrameWatchdog(
        slowFrameThreshold: const Duration(milliseconds: 33),
        consecutiveSlowFrameLimit: 3,
      );
      addTearDown(watchdog.dispose);

      watchdog.setActiveCustomShaders(
        const <String>['host:heavy.glsl'],
        source: 'host',
        frameBudgets: <String, ShaderFrameBudget>{
          'host:heavy.glsl': ShaderFrameBudget.limit(
            const Duration(milliseconds: 33),
          ),
        },
      );
      watchdog.recordShaderFrameDuration(
        'host:heavy.glsl',
        const Duration(milliseconds: 50),
      );
      watchdog.recordShaderFrameDuration(
        'host:heavy.glsl',
        const Duration(milliseconds: 50),
      );
      expect(watchdog.consecutiveSlowFramesFor('host:heavy.glsl'), 2);

      // Registering a colliding source with default 33ms keeps effective
      // threshold at 33ms and preserves the in-progress streak.
      watchdog.setActiveCustomShaders(const <String>[
        'host:heavy.glsl',
      ], source: 'cli');
      expect(
        watchdog.slowFrameThresholdFor('host:heavy.glsl'),
        const Duration(milliseconds: 33),
      );
      expect(watchdog.consecutiveSlowFramesFor('host:heavy.glsl'), 2);
      watchdog.setActiveCustomShaders(const <String>[], source: 'cli');
      expect(watchdog.consecutiveSlowFramesFor('host:heavy.glsl'), 2);

      // Raising the budget clears the stale streak under the old threshold.
      watchdog.setActiveCustomShaders(
        const <String>['host:heavy.glsl'],
        source: 'host',
        frameBudgets: <String, ShaderFrameBudget>{
          'host:heavy.glsl': ShaderFrameBudget.limit(
            const Duration(milliseconds: 100),
          ),
        },
      );
      expect(watchdog.consecutiveSlowFramesFor('host:heavy.glsl'), 0);

      // A single 110ms frame now starts at streak 1 instead of quarantining.
      watchdog.recordShaderFrameDuration(
        'host:heavy.glsl',
        const Duration(milliseconds: 110),
      );
      expect(watchdog.consecutiveSlowFramesFor('host:heavy.glsl'), 1);
      expect(watchdog.isQuarantined('host:heavy.glsl'), isFalse);
    });

    test('completeCommandSubmission evaluates gpuDuration independently per shader budget', () {
      final watchdog = GpuFrameWatchdog(
        slowFrameThreshold: const Duration(milliseconds: 33),
        consecutiveSlowFrameLimit: 2,
      );
      addTearDown(watchdog.dispose);

      watchdog.setActiveCustomShaders(
        const <String>['host:unlimited.glsl', 'host:strict.glsl'],
        source: 'host',
        frameBudgets: const <String, ShaderFrameBudget>{
          'host:unlimited.glsl': ShaderFrameBudget.unlimited(),
        },
      );

      for (var i = 0; i < 2; i++) {
        final token = watchdog.beginCommandSubmission(const <String>[
          'host:unlimited.glsl',
          'host:strict.glsl',
        ]);
        watchdog.completeCommandSubmission(
          token,
          success: true,
          gpuDuration: const Duration(milliseconds: 60),
        );
      }

      expect(watchdog.isQuarantined('host:strict.glsl'), isTrue);
      expect(watchdog.isQuarantined('host:unlimited.glsl'), isFalse);
    });

    testWidgets(
      'completeCommandSubmission discounts fast raster against custom budget',
      (tester) async {
        final watchdog = GpuFrameWatchdog(
          slowFrameThreshold: const Duration(milliseconds: 33),
          consecutiveSlowFrameLimit: 2,
        );
        addTearDown(watchdog.dispose);
        watchdog.attachFrameTimingsCallback();
        watchdog.setActiveCustomShaders(
          const <String>['host:budget100.glsl', 'host:default33.glsl'],
          source: 'host',
          frameBudgets: <String, ShaderFrameBudget>{
            'host:budget100.glsl': ShaderFrameBudget.limit(
              const Duration(milliseconds: 100),
            ),
          },
        );
        watchdog.handleFrameTimings(<FrameTiming>[
          FrameTiming(
            vsyncStart: 0,
            buildStart: 0,
            buildFinish: 1000,
            rasterStart: 1000,
            rasterFinish: 51000,
            rasterFinishWallTime: 51000,
          ),
        ]);
        for (var i = 0; i < 2; i++) {
          final token = watchdog.beginCommandSubmission(const <String>[
            'host:budget100.glsl',
            'host:default33.glsl',
          ]);
          watchdog.completeCommandSubmission(
            token,
            success: true,
            gpuDuration: const Duration(milliseconds: 120),
          );
        }
        expect(watchdog.isQuarantined('host:default33.glsl'), isTrue);
        expect(watchdog.isQuarantined('host:budget100.glsl'), isFalse);
      },
    );

    test('ShaderFrameBudget.limit rejects out-of-range thresholds and normalizes fractional ms at construction', () {
      for (final invalid in const <Duration>[
        Duration.zero,
        Duration(microseconds: 500),
        Duration(milliseconds: 2000, microseconds: 1),
        Duration(milliseconds: 2001),
      ]) {
        expect(() => ShaderFrameBudget.limit(invalid), throwsRangeError);
      }

      final fractional = ShaderFrameBudget.limit(
        const Duration(milliseconds: 100, microseconds: 500),
      );
      expect(
        fractional,
        equals(ShaderFrameBudget.limit(const Duration(milliseconds: 100))),
      );
      expect(
        ShaderFrameBudget.tryParseWireValue(fractional.wireValue),
        equals(fractional),
      );
    });

    testWidgets(
      'TerminalShaderHost enforces fail-closed defaults, explicit precedence, and strictest-wins on colliding pass IDs',
      (tester) async {
        const budgetGlsl = '''
// @fterm-stage: bg
// @fterm-frame-budget: 150ms
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = vec4(1.0);
}
''';
        final watchdog = GpuFrameWatchdog();
        final controller = TerminalShaderController(
          backend: _StubWatchdogBackend(),
        );
        addTearDown(() {
          watchdog.dispose();
          controller.dispose();
        });

        final config = TerminalShaderConfig(
          backgroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'cli-fullpane:untrusted',
              stage: TerminalShaderStage.background,
              inlineGlsl: budgetGlsl,
            ),
            ShaderPassSpec(
              id: 'bg:user_directive.glsl',
              stage: TerminalShaderStage.background,
              inlineGlsl: budgetGlsl,
              honorSourceFrameBudget: true,
            ),
            ShaderPassSpec(
              id: 'bg:user_override.glsl',
              stage: TerminalShaderStage.background,
              inlineGlsl: budgetGlsl,
              honorSourceFrameBudget: true,
              frameBudget: const ShaderFrameBudget.unlimited(),
            ),
            ShaderPassSpec(
              id: 'shared:fail_closed_first',
              stage: TerminalShaderStage.background,
              inlineGlsl: budgetGlsl,
            ),
            ShaderPassSpec(
              id: 'shared:relaxed_first',
              stage: TerminalShaderStage.background,
              inlineGlsl: budgetGlsl,
              honorSourceFrameBudget: true,
              frameBudget: const ShaderFrameBudget.unlimited(),
            ),
            ShaderPassSpec(
              id: 'shared:limits',
              stage: TerminalShaderStage.background,
              inlineGlsl: budgetGlsl,
              frameBudget: ShaderFrameBudget.limit(
                const Duration(milliseconds: 66),
              ),
            ),
          ],
          foregroundPasses: <ShaderPassSpec>[
            ShaderPassSpec(
              id: 'shared:fail_closed_first',
              stage: TerminalShaderStage.foreground,
              inlineGlsl: budgetGlsl,
              honorSourceFrameBudget: true,
              frameBudget: const ShaderFrameBudget.unlimited(),
            ),
            ShaderPassSpec(
              id: 'shared:relaxed_first',
              stage: TerminalShaderStage.foreground,
              inlineGlsl: budgetGlsl,
            ),
            ShaderPassSpec(
              id: 'shared:limits',
              stage: TerminalShaderStage.foreground,
              inlineGlsl: budgetGlsl,
              frameBudget: ShaderFrameBudget.limit(
                const Duration(milliseconds: 250),
              ),
            ),
          ],
        );
        await controller.syncConfig(config);

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TerminalShaderHost(
              config: config,
              controller: controller,
              watchdog: watchdog,
              child: const SizedBox(width: 200, height: 100),
            ),
          ),
        );
        await tester.pump();

        expect(watchdog.frameBudgetFor('cli-fullpane:untrusted'), isNull);
        expect(
          watchdog.slowFrameThresholdFor('cli-fullpane:untrusted'),
          equals(GpuFrameWatchdog.defaultSlowFrameThreshold),
        );
        expect(
          watchdog.slowFrameThresholdFor('bg:user_directive.glsl'),
          equals(const Duration(milliseconds: 150)),
        );
        expect(watchdog.slowFrameThresholdFor('bg:user_override.glsl'), isNull);
        // Colliding host passes must keep the strictest budget (33ms / 66ms).
        expect(
          watchdog.slowFrameThresholdFor('shared:fail_closed_first'),
          equals(GpuFrameWatchdog.defaultSlowFrameThreshold),
        );
        expect(
          watchdog.slowFrameThresholdFor('shared:relaxed_first'),
          equals(GpuFrameWatchdog.defaultSlowFrameThreshold),
        );
        expect(
          watchdog.slowFrameThresholdFor('shared:limits'),
          equals(const Duration(milliseconds: 66)),
        );
      },
    );

    test('ShaderFrameBudget and ShaderPassSpec equality, copyWith, and wire codecs behave consistently', () {
      final limitA = ShaderFrameBudget.tryParseWireValue('100ms')!;
      final limitB = ShaderFrameBudget.limit(const Duration(milliseconds: 100));
      final unlimitedA = ShaderFrameBudget.tryParseWireValue('OFF')!;
      const unlimitedB = ShaderFrameBudget.unlimited();

      expect(limitA, equals(limitB));
      expect(limitA.hashCode, equals(limitB.hashCode));
      expect(limitA.wireValue, '100ms');
      expect(limitA.displayLabel, '100ms');
      expect(limitA.toString(), 'ShaderFrameBudget.limit(100ms)');

      expect(unlimitedA, equals(unlimitedB));
      expect(unlimitedA.hashCode, equals(unlimitedB.hashCode));
      expect(unlimitedA.wireValue, 'unlimited');
      expect(unlimitedA.displayLabel, 'Off');
      expect(unlimitedA.toString(), 'ShaderFrameBudget.unlimited()');

      expect(ShaderFrameBudget.tryParseWireValue(null), isNull);
      expect(ShaderFrameBudget.tryParseWireValue(''), isNull);
      expect(ShaderFrameBudget.tryParseWireValue('0ms'), isNull);
      expect(ShaderFrameBudget.tryParseWireValue('2001ms'), isNull);
      expect(ShaderFrameBudget.tryParseWireValue('bogus'), isNull);

      // ShaderPassSpec.copyWith(clearFrameBudget: true) and == / hashCode.
      final baseSpec = ShaderPassSpec(
        id: 'fg:test.glsl',
        stage: TerminalShaderStage.foreground,
        frameBudget: limitB,
        honorSourceFrameBudget: true,
      );
      final cleared = baseSpec.copyWith(clearFrameBudget: true);
      expect(cleared.frameBudget, isNull);
      expect(cleared.honorSourceFrameBudget, isTrue);
      expect(cleared, isNot(equals(baseSpec)));

      final failClosed = baseSpec.copyWith(honorSourceFrameBudget: false);
      expect(failClosed, isNot(equals(baseSpec)));
      expect(failClosed.hashCode, isNot(equals(baseSpec.hashCode)));
    });
  });
}

final class _StubWatchdogHandle implements CompiledShaderHandle {
  @override
  final String id;

  @override
  final bool usesPrevFrame;

  const _StubWatchdogHandle(this.id, this.usesPrevFrame);

  @override
  void dispose() {}
}

final class _StubWatchdogBackend implements TerminalShaderBackend {
  @override
  ShaderBackendKind get kind => ShaderBackendKind.flutterGpu;

  @override
  bool get supportsCustomGlsl => true;

  @override
  bool get supportsSyncBackground => true;

  @override
  Future<CompiledShaderHandle> compile(
    String id,
    String shadertoyGlsl, {
    bool usesPrevFrame = false,
  }) async => _StubWatchdogHandle(id, usesPrevFrame);

  @override
  Future<void> reload(
    CompiledShaderHandle handle,
    String shadertoyGlsl,
  ) async {}

  @override
  ui.Image? renderBackgroundSync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) => null;

  @override
  Future<ui.Image?> renderPassesAsync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? inputImage,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  }) async => null;

  @override
  void dispose() {}
}
