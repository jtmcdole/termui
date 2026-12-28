/// Runs affected workspace Dart/Flutter test suites with explicit worker counts
/// while strictly serializing hook-bearing Dart packages.
///
/// Key safety invariants:
/// 1. Pure-Dart packages without build hooks run at package-level concurrency 2.
/// 2. Hook-bearing Dart packages (`pty2`, `termui_audio`, `termui_pty`,
///    `termui_shared_examples`, `termui_caster_cli`, `termui_cast_client_core`)
///    ALWAYS run serially at package-level concurrency 1 so concurrent `dart test`
///    processes never race on the shared workspace `.dart_tool/native_assets.yaml`.
/// 3. Packages whose `dart_test.yaml` declares `concurrency:` (such as `pty2`
///    and `termui_audio`) NEVER receive `--concurrency=N` on the command line,
///    preserving their intra-package `concurrency: 1` protection.
/// 4. Flutter packages containing a `test_bundles/` directory invoke
///    `flutter test --no-pub --concurrency=N test_bundles`.
library;

import 'dart:convert';
import 'dart:io';

import 'affected_packages.dart';

/// A single planned test invocation produced by [planTestExecutions].
final class PlannedTestCommand {
  /// Pub package name.
  final String packageName;

  /// Repository-relative package directory.
  final String workingDirectory;

  /// Executable (`dart` or `flutter`).
  final String executable;

  /// Arguments passed to [executable].
  final List<String> arguments;

  /// Execution phase (`pure-dart-parallel`, `native-dart-serial`, `flutter-serial`,
  /// `cast-serial`).
  final String phase;

  /// Maximum package-level parallelism for this phase (`1` or `2`).
  final int packageConcurrency;

  /// Creates a [PlannedTestCommand].
  const PlannedTestCommand({
    required this.packageName,
    required this.workingDirectory,
    required this.executable,
    required this.arguments,
    required this.phase,
    required this.packageConcurrency,
  });

  /// Converts this command to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
    'package': packageName,
    'workingDirectory': workingDirectory,
    'executable': executable,
    'arguments': arguments,
    'phase': phase,
    'packageConcurrency': packageConcurrency,
  };
}

final RegExp _dartTestYamlConcurrencyRe = RegExp(
  r'^\s*concurrency\s*:',
  multiLine: true,
);

/// Returns whether `<repoRoot>/<pkgDir>/dart_test.yaml` restricts concurrency.
bool packageRestrictsDartTestConcurrency(String repoRoot, String pkgDir) {
  final file = File('$repoRoot/$pkgDir/dart_test.yaml');
  if (!file.existsSync()) return false;
  return _dartTestYamlConcurrencyRe.hasMatch(file.readAsStringSync());
}

/// Plans ordered test commands for [packageNames] under [repoRoot].
///
/// [mode] is one of `'dart'`, `'flutter'`, `'cast'`.
List<PlannedTestCommand> planTestExecutions({
  required String repoRoot,
  required WorkspaceGraph graph,
  required String mode,
  required List<String> packageNames,
  required int workerConcurrency,
  bool updateGoldens = false,
}) {
  final validPkgs = <WorkspacePackage>[];
  for (final name in packageNames) {
    final pkg = graph.packages[name];
    if (pkg == null) {
      throw ArgumentError('Unknown workspace package: $name');
    }
    if (!pkg.hasTests) continue;
    validPkgs.add(pkg);
  }

  return switch (mode) {
    'dart' => _planDartMode(repoRoot, graph, validPkgs, workerConcurrency),
    'flutter' => _planFlutterMode(
      repoRoot,
      validPkgs,
      workerConcurrency,
      updateGoldens: updateGoldens,
    ),
    'cast' => _planCastMode(repoRoot, validPkgs, workerConcurrency),
    _ => throw ArgumentError('Unsupported mode: $mode'),
  };
}

List<PlannedTestCommand> _planDartMode(
  String repoRoot,
  WorkspaceGraph graph,
  List<WorkspacePackage> pkgs,
  int workerConcurrency,
) {
  final pure = <PlannedTestCommand>[];
  final native = <PlannedTestCommand>[];

  for (final pkg in pkgs) {
    final restricts = packageRestrictsDartTestConcurrency(repoRoot, pkg.dir);
    final args = <String>[
      'test',
      '--reporter=expanded',
      if (!restricts) '--concurrency=$workerConcurrency',
    ];
    final isHookBearing = graph.hookBearingPackages.contains(pkg.name);
    if (isHookBearing) {
      native.add(
        PlannedTestCommand(
          packageName: pkg.name,
          workingDirectory: pkg.dir,
          executable: 'dart',
          arguments: args,
          phase: 'native-dart-serial',
          packageConcurrency: 1,
        ),
      );
    } else {
      pure.add(
        PlannedTestCommand(
          packageName: pkg.name,
          workingDirectory: pkg.dir,
          executable: 'dart',
          arguments: args,
          phase: 'pure-dart-parallel',
          packageConcurrency: 2,
        ),
      );
    }
  }

  return <PlannedTestCommand>[...pure, ...native];
}

List<PlannedTestCommand> _planFlutterMode(
  String repoRoot,
  List<WorkspacePackage> pkgs,
  int workerConcurrency, {
  required bool updateGoldens,
}) {
  return <PlannedTestCommand>[
    for (final pkg in pkgs)
      PlannedTestCommand(
        packageName: pkg.name,
        workingDirectory: pkg.dir,
        executable: 'flutter',
        arguments: <String>[
          'test',
          '--no-pub',
          '--concurrency=$workerConcurrency',
          if (updateGoldens) '--update-goldens',
          if (Directory('$repoRoot/${pkg.dir}/test_bundles').existsSync())
            'test_bundles',
        ],
        phase: 'flutter-serial',
        packageConcurrency: 1,
      ),
  ];
}

List<PlannedTestCommand> _planCastMode(
  String repoRoot,
  List<WorkspacePackage> pkgs,
  int workerConcurrency,
) {
  return <PlannedTestCommand>[
    for (final pkg in pkgs)
      PlannedTestCommand(
        packageName: pkg.name,
        workingDirectory: pkg.dir,
        executable: 'dart',
        arguments: <String>[
          'test',
          if (!packageRestrictsDartTestConcurrency(repoRoot, pkg.dir))
            '--concurrency=$workerConcurrency',
        ],
        phase: 'cast-serial',
        packageConcurrency: 1,
      ),
  ];
}

Future<int> _runCommand(String repoRoot, PlannedTestCommand cmd) async {
  stdout.writeln(
    '==> [${cmd.packageName}] (${cmd.workingDirectory}) '
    '${cmd.executable} ${cmd.arguments.join(' ')}',
  );
  final process = await Process.start(
    cmd.executable,
    cmd.arguments,
    workingDirectory: '$repoRoot/${cmd.workingDirectory}',
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows,
  );
  final code = await process.exitCode;
  if (code != 0) {
    stderr.writeln('FAILED [${cmd.packageName}] (exit $code)');
  }
  return code;
}

Future<int> _executeCommands(
  String repoRoot,
  List<PlannedTestCommand> commands,
) async {
  final pureBatch = commands.where((c) => c.packageConcurrency > 1).toList();
  final serialBatch = commands.where((c) => c.packageConcurrency <= 1).toList();

  if (pureBatch.isNotEmpty) {
    var nextIndex = 0;
    var failedCode = 0;
    final workerCount = pureBatch.length < 2 ? pureBatch.length : 2;
    await Future.wait(<Future<void>>[
      for (var w = 0; w < workerCount; w++)
        () async {
          while (nextIndex < pureBatch.length && failedCode == 0) {
            final cmd = pureBatch[nextIndex++];
            final code = await _runCommand(repoRoot, cmd);
            if (code != 0 && failedCode == 0) {
              failedCode = code;
            }
          }
        }(),
    ]);
    if (failedCode != 0) return failedCode;
  }

  for (final cmd in serialBatch) {
    final code = await _runCommand(repoRoot, cmd);
    if (code != 0) return code;
  }
  return 0;
}

/// CLI entrypoint for `dart tool/run_affected_tests.dart`.
Future<void> main(List<String> args) async {
  String? mode;
  String? packagesRaw;
  String? repoRootArg;
  var workerConcurrency = 4;
  var updateGoldens = false;
  var dryRun = false;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--mode':
        mode = args[++i];
      case '--packages':
        packagesRaw = args[++i];
      case '--repo-root':
        repoRootArg = args[++i];
      case '--concurrency':
        workerConcurrency = int.parse(args[++i]);
      case '--update-goldens':
        updateGoldens = true;
      case '--dry-run':
        dryRun = true;
      default:
        stderr.writeln('Unknown argument: ${args[i]}');
        exitCode = 64;
        return;
    }
  }

  if (mode == null) {
    stderr.writeln('Missing required --mode <dart|flutter|cast>.');
    exitCode = 64;
    return;
  }

  final packageNames = (packagesRaw ?? '')
      .split(RegExp(r'[\s,]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  if (packageNames.isEmpty) {
    stdout.writeln('No affected packages to run for mode=$mode; skipping.');
    return;
  }

  final repoRoot = repoRootArg ?? _findRepoRoot(Directory.current).path;
  final graph = WorkspaceGraph.load(repoRoot);
  final commands = planTestExecutions(
    repoRoot: repoRoot,
    graph: graph,
    mode: mode,
    packageNames: packageNames,
    workerConcurrency: workerConcurrency,
    updateGoldens: updateGoldens,
  );

  if (dryRun) {
    stdout.writeln(
      const JsonEncoder.withIndent(
        '  ',
      ).convert(commands.map((c) => c.toJson()).toList()),
    );
    return;
  }

  exitCode = await _executeCommands(repoRoot, commands);
}

Directory _findRepoRoot(Directory start) {
  var current = start.absolute;
  while (true) {
    final pubspec = File(
      '${current.path}${Platform.pathSeparator}pubspec.yaml',
    );
    if (pubspec.existsSync() &&
        pubspec.readAsStringSync().contains('name: termui_monorepo')) {
      return current;
    }
    final parent = current.parent;
    if (parent.path == current.path) {
      throw StateError('Could not locate termui_monorepo root from $start');
    }
    current = parent;
  }
}
