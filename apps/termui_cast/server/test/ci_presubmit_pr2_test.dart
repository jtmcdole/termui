import 'dart:io';

import 'package:checks/checks.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import '../../../../tool/affected_packages.dart';
import '../../../../tool/generate_test_bundles.dart';
import '../../../../tool/run_affected_tests.dart';
import 'support/repo_root.dart';

void main() {
  final repoRoot = findRepoRoot();
  final graph = WorkspaceGraph.load(repoRoot);

  group('test_bundles drift & coverage guard', () {
    test('all generated test_bundles/ files are up to date with generator', () {
      final result = generateTestBundles(repoRoot: repoRoot, checkOnly: true);
      check(
        result.isUpToDate,
        because:
            'stale=${result.changedOrStaleFiles} extra=${result.extraneousFiles}. '
            'Run: dart run tool/generate_test_bundles.dart',
      ).isTrue;
    });

    test(
      'every test/**/*_test.dart in bundled Flutter packages is imported and invoked exactly once',
      () {
        for (final config in kBundledFlutterPackages) {
          final errors = auditTestBundleCoverage(
            repoRoot: repoRoot,
            config: config,
          );
          check(errors, because: config.packageDir).isEmpty;
        }
      },
    );

    test(
      'preserves @TestOn annotations for browser/chrome bundles and isolates emoji_rendering_test',
      () {
        final ftermBrowser = File(
          p.join(
            repoRoot,
            'apps',
            'fterm',
            'test_bundles',
            'browser_bundle_test.dart',
          ),
        ).readAsStringSync();
        check(ftermBrowser).contains("@TestOn('browser')");
        check(ftermBrowser).contains('test/file_drop_bridge_web_test.dart');

        final exampleChrome = File(
          p.join(
            repoRoot,
            'packages',
            'termui_flutter',
            'example',
            'test_bundles',
            'chrome_bundle_test.dart',
          ),
        ).readAsStringSync();
        check(exampleChrome).contains("@TestOn('chrome')");
        check(exampleChrome).contains('test/trace_parser_web_test.dart');

        final emojiBundle = File(
          p.join(
            repoRoot,
            'apps',
            'fterm',
            'test_bundles',
            'emoji_rendering_bundle_test.dart',
          ),
        ).readAsStringSync();
        check(emojiBundle).contains('test/emoji_rendering_test.dart');
      },
    );
  });

  group('affected_packages DAG scoping', () {
    test(
      'edit in packages/termui_recorder skips macOS and fterm and classifies termui_recorder as dart_pure',
      () {
        final plan = computeAffectedPlan(graph, const <String>[
          'packages/termui_recorder/lib/src/asciicast_player.dart',
        ]);
        check(plan.fullSweep).isFalse;
        check(plan.macosNeeded).isFalse;
        check(plan.macosOsPackages).isEmpty;
        check(plan.windowsOsPackages).isEmpty;
        check(plan.ftermAffected).isFalse;
        check(plan.ftermWindowsBuildNeeded).isFalse;
        check(plan.dartPurePackages).contains('termui_recorder');
        check(plan.dartNativePackages.contains('termui_recorder')).isFalse;
        check(plan.runPackagesCi).isTrue;
        check(plan.runAppsCi).isFalse;
      },
    );

    test(
      'test-only edit in packages/termui_recorder scopes strictly to termui_recorder',
      () {
        final plan = computeAffectedPlan(graph, const <String>[
          'packages/termui_recorder/test/v3_gzip_test.dart',
        ]);
        check(plan.allAffected).deepEquals(const <String>['termui_recorder']);
        check(
          plan.dartPurePackages,
        ).deepEquals(const <String>['termui_recorder']);
        check(plan.dartNativePackages).isEmpty;
        check(plan.macosNeeded).isFalse;
      },
    );

    test(
      'edit in packages/pty2 marks pty2, termui_pty, caster_cli, fterm affected and serializes native Dart packages',
      () {
        final plan = computeAffectedPlan(graph, const <String>[
          'packages/pty2/src/pty2_unix.c',
        ]);
        check(plan.fullSweep).isFalse;
        check(plan.dartPurePackages).isEmpty;
        check(plan.dartNativePackages).contains('pty2');
        check(plan.dartNativePackages).contains('termui_pty');
        check(plan.castPackages).contains('termui_caster_cli');
        check(plan.ftermAffected).isTrue;
        check(plan.ftermWindowsBuildNeeded).isTrue;
        check(plan.macosNeeded).isTrue;
        check(plan.macosOsPackages).deepEquals(const <String>[
          'fterm',
          'pty2',
          'termui_caster_cli',
          'termui_pty',
        ]);
        // Untouched Darwin targets stay skipped.
        check(plan.macosOsPackages.contains('termui_audio')).isFalse;
        check(plan.macosOsPackages.contains('termui_flutter')).isFalse;
      },
    );

    test(
      'edit in packages/termui separates pure and native Dart packages and runs only affected OS-sensitive leaves',
      () {
        final plan = computeAffectedPlan(graph, const <String>[
          'packages/termui/lib/src/ui/buffer.dart',
        ]);
        check(plan.fullSweep).isFalse;
        check(plan.dartPurePackages).contains('termui');
        check(plan.dartPurePackages).contains('termui_recorder');
        check(plan.dartNativePackages).contains('termui_pty');
        check(plan.dartNativePackages).contains('termui_shared_examples');
        check(plan.dartNativePackages.contains('pty2')).isFalse;
        check(plan.dartNativePackages.contains('termui_audio')).isFalse;
        check(plan.ftermAffected).isTrue;
        check(plan.ftermWindowsBuildNeeded).isFalse;
        check(plan.macosNeeded).isTrue;
        check(plan.macosOsPackages).deepEquals(const <String>[
          'fterm',
          'termui_caster_cli',
          'termui_flutter',
          'termui_pty',
        ]);
      },
    );

    test(
      'edit in .github/workflows/release-fterm.yml triggers termui_cast_server meta-tests without macOS or fterm builds',
      () {
        final plan = computeAffectedPlan(graph, const <String>[
          '.github/workflows/release-fterm.yml',
        ]);
        check(plan.fullSweep).isFalse;
        check(
          plan.allAffected,
        ).deepEquals(const <String>['termui_cast_server']);
        check(
          plan.castPackages,
        ).deepEquals(const <String>['termui_cast_server']);
        check(plan.macosNeeded).isFalse;
        check(plan.ftermAffected).isFalse;
        check(plan.ftermWindowsBuildNeeded).isFalse;
        check(plan.runPackagesCi).isFalse;
        check(plan.runAppsCi).isTrue;
      },
    );

    test('docs-only .md edits skip heavy native builds and test jobs', () {
      final plan = computeAffectedPlan(graph, const <String>[
        'README.md',
        'packages/termui/CHANGELOG.md',
        'docs/design.md',
      ]);
      check(plan.fullSweep).isFalse;
      check(plan.allAffected).isEmpty;
      check(plan.macosNeeded).isFalse;
      check(plan.ftermAffected).isFalse;
      check(plan.ftermWindowsBuildNeeded).isFalse;
      check(plan.runPackagesCi).isFalse;
      check(plan.runAppsCi).isFalse;
    });

    test(
      'apps/fterm/windows edits trigger Windows runner build while global invalidators trigger full sweep',
      () {
        final winPlan = computeAffectedPlan(graph, const <String>[
          'apps/fterm/windows/runner/main.cpp',
        ]);
        check(winPlan.ftermAffected).isTrue;
        check(winPlan.ftermWindowsBuildNeeded).isTrue;
        check(winPlan.macosOsPackages).deepEquals(const <String>['fterm']);

        final fullPlan = computeAffectedPlan(graph, const <String>[
          'pubspec.lock',
        ]);
        check(fullPlan.fullSweep).isTrue;
        check(fullPlan.macosNeeded).isTrue;
        check(fullPlan.ftermWindowsBuildNeeded).isTrue;
        check(
          fullPlan.toAppsMatrix().any(
            (e) => e['suite'] == 'fterm-windows-build',
          ),
        ).isTrue;
      },
    );
  });

  group('run_affected_tests concurrency & native_assets.yaml serialization', () {
    test(
      'never overrides dart_test.yaml concurrency on pty2 or termui_audio and serializes all hook-bearing packages',
      () {
        for (final workerConcurrency in const <int>[3, 4]) {
          final commands = planTestExecutions(
            repoRoot: repoRoot,
            graph: graph,
            mode: 'dart',
            packageNames: const <String>[
              'termui',
              'termui_recorder',
              'pty2',
              'termui_audio',
              'termui_pty',
              'termui_shared_examples',
            ],
            workerConcurrency: workerConcurrency,
          );

          final byPkg = <String, PlannedTestCommand>{
            for (final c in commands) c.packageName: c,
          };

          // pty2 and termui_audio must NEVER receive --concurrency=3 or 4.
          for (final restricted in const <String>['pty2', 'termui_audio']) {
            final cmd = byPkg[restricted]!;
            check(cmd.packageConcurrency, because: restricted).equals(1);
            check(cmd.phase, because: restricted).equals('native-dart-serial');
            check(
              cmd.arguments.any((a) => a.startsWith('--concurrency=')),
              because: '$restricted has dart_test.yaml concurrency: 1',
            ).isFalse;
          }

          // All hook-bearing Dart packages must serialize at package concurrency 1.
          for (final hookPkg in const <String>[
            'pty2',
            'termui_audio',
            'termui_pty',
            'termui_shared_examples',
          ]) {
            check(
              byPkg[hookPkg]!.packageConcurrency,
              because: hookPkg,
            ).equals(1);
          }

          // Pure-Dart packages without build hooks run at package concurrency 2
          // and saturate worker cores with explicit --concurrency=N.
          for (final purePkg in const <String>['termui', 'termui_recorder']) {
            final cmd = byPkg[purePkg]!;
            check(cmd.packageConcurrency, because: purePkg).equals(2);
            check(cmd.arguments).contains('--concurrency=$workerConcurrency');
          }
        }
      },
    );

    test(
      'flutter mode targets test_bundles/ for bundled packages and explicit worker counts',
      () {
        final commands = planTestExecutions(
          repoRoot: repoRoot,
          graph: graph,
          mode: 'flutter',
          packageNames: const <String>[
            'termui_flutter',
            'example_flutter',
            'termui_tinpot_example',
            'fterm',
          ],
          workerConcurrency: 3,
        );
        final byPkg = <String, PlannedTestCommand>{
          for (final c in commands) c.packageName: c,
        };
        check(
          byPkg['termui_flutter']!.arguments,
        ).deepEquals(const <String>['test', '--no-pub', '--concurrency=3']);
        for (final bundled in const <String>[
          'example_flutter',
          'termui_tinpot_example',
          'fterm',
        ]) {
          check(byPkg[bundled]!.arguments, because: bundled).deepEquals(
            const <String>[
              'test',
              '--no-pub',
              '--concurrency=3',
              'test_bundles',
            ],
          );
        }
      },
    );

    test(
      'cast mode serializes hook-bearing cast packages at package concurrency 1',
      () {
        final commands = planTestExecutions(
          repoRoot: repoRoot,
          graph: graph,
          mode: 'cast',
          packageNames: const <String>[
            'termui_cast_protocol',
            'termui_cast_server',
            'termui_caster_cli',
            'termui_cast_client_core',
          ],
          workerConcurrency: 4,
        );
        for (final cmd in commands) {
          check(cmd.packageConcurrency, because: cmd.packageName).equals(1);
          check(cmd.arguments).contains('--concurrency=4');
        }
      },
    );
  });

  group('PR 2 workflow invariants', () {
    test(
      'macos.yml has strictly one macOS job gated on macos_needed and uses --concurrency 3 via run_affected_tests',
      () {
        final raw = File(
          p.join(repoRoot, '.github', 'workflows', 'macos.yml'),
        ).readAsStringSync();
        final doc = loadYaml(raw) as YamlMap;
        final jobs = doc['jobs'] as YamlMap;
        final macosJobs = <String>[
          for (final e in jobs.entries)
            if ('${(e.value as YamlMap)['runs-on']}'.toLowerCase().contains(
              'macos',
            ))
              '${e.key}',
        ];
        check(macosJobs).deepEquals(const <String>['macos']);

        final macosJob = jobs['macos'] as YamlMap;
        check(
          '${macosJob['if']}',
        ).equals("needs.changes.outputs.macos_needed == 'true'");
        check(raw).contains('tool/run_affected_tests.dart');
        check(raw).contains('--concurrency 3');
        check(raw.contains('dart test --concurrency=3')).isFalse;
        check(raw.contains('dart test --concurrency=4')).isFalse;
      },
    );

    test(
      'dart.yml, apps.yml, and format_analyze.yml wire DAG scoping, run_affected_tests, and bundle drift guard',
      () {
        final dartRaw = File(
          p.join(repoRoot, '.github', 'workflows', 'dart.yml'),
        ).readAsStringSync();
        check(dartRaw).contains('fromJson(needs.changes.outputs.matrix)');
        check(dartRaw).contains('tool/run_affected_tests.dart');
        check(dartRaw.contains('dart test --concurrency=4')).isFalse;

        final appsRaw = File(
          p.join(repoRoot, '.github', 'workflows', 'apps.yml'),
        ).readAsStringSync();
        check(appsRaw).contains('fromJson(needs.changes.outputs.matrix)');
        check(appsRaw).contains('tool/run_affected_tests.dart');

        final fmtRaw = File(
          p.join(repoRoot, '.github', 'workflows', 'format_analyze.yml'),
        ).readAsStringSync();
        check(
          fmtRaw,
        ).contains('dart run tool/generate_test_bundles.dart --check');
      },
    );
  });
}
