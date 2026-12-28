/// Generates non-destructive Flutter test bundles under `<pkg>/test_bundles/`.
///
/// Original `test/**/*_test.dart` files stay untouched for IDE test lenses and
/// single-file runs, while CI executes `flutter test --no-pub --concurrency=N
/// test_bundles` to amortize `flutter_tester` startup and `loadCastFonts()`
/// across shards.
library;

import 'dart:io';

/// Configuration for a Flutter package that uses generated `test_bundles/`.
final class TestBundlePackageConfig {
  /// Repository-relative package directory (POSIX separators).
  final String packageDir;

  /// Number of balanced widget shards (`1` emits a single `all_bundle_test.dart`).
  final int widgetShardCount;

  /// Whether to separate pure-Dart (non-widget) tests into `pure_dart_bundle_test.dart`.
  final bool separatePureDartBundle;

  /// Relative `test/` paths (POSIX) that require a dedicated isolate bundle
  /// (for example `emoji_rendering_test.dart`, which must call `loadCastFonts()`
  /// before any other test registers `NotoColorEmoji-COLRv1.ttf` on Windows/macOS).
  final Set<String> isolatedTestPaths;

  /// Whether to emit `test_bundles/flutter_test_config.dart` anchoring
  /// `LocalFileComparator` to `test/` so `matchesGoldenFile('goldens/...')`
  /// resolves identically to individual file runs.
  final bool anchorGoldenComparator;

  /// Creates a package bundle configuration.
  const TestBundlePackageConfig({
    required this.packageDir,
    required this.widgetShardCount,
    this.separatePureDartBundle = false,
    this.isolatedTestPaths = const <String>{},
    this.anchorGoldenComparator = false,
  });
}

/// Workspace Flutter packages with generated `test_bundles/`.
const List<TestBundlePackageConfig> kBundledFlutterPackages =
    <TestBundlePackageConfig>[
      TestBundlePackageConfig(
        packageDir: 'apps/fterm',
        widgetShardCount: 4,
        separatePureDartBundle: true,
        isolatedTestPaths: <String>{'test/emoji_rendering_test.dart'},
        anchorGoldenComparator: true,
      ),
      TestBundlePackageConfig(
        packageDir: 'packages/termui_flutter/example',
        widgetShardCount: 1,
      ),
      TestBundlePackageConfig(
        packageDir: 'packages/termui_tinpot/example',
        widgetShardCount: 1,
      ),
    ];

final RegExp _widgetUsagePattern = RegExp(
  r'\b(testWidgets|WidgetTester|pumpWidget|loadCastFonts|GoldenFileComparator|matchesGoldenFile|GlyphAtlas|TestWidgetsFlutterBinding|WidgetsFlutterBinding|TestDefaultBinaryMessengerBinding)\b',
);

final RegExp _testOnPattern = RegExp(
  r'''^@TestOn\(\s*(['"])([^'"]+)\1\s*\)''',
  multiLine: true,
);

final RegExp _skipAnnotationPattern = RegExp(
  r'''^@Skip\(([^)]*)\)''',
  multiLine: true,
);

final RegExp _timeoutAnnotationPattern = RegExp(
  r'''^@Timeout\(([^)]*)\)''',
  multiLine: true,
);

final RegExp _testWidgetsCallPattern = RegExp(r'\btestWidgets\s*\(');
final RegExp _settleCastAppPattern = RegExp(r'\bsettleCastApp\s*\(');
final RegExp _heavyKittyImagePattern = RegExp(
  r'\b(_createNoisyPng|_buildNoisyRgbZlibIcat)\b',
);

final class _DiscoveredTestFile {
  final String relPath;
  final int weight;
  final bool isWidget;
  final String? testOn;
  final String? skipExpr;
  final String? timeoutExpr;

  const _DiscoveredTestFile({
    required this.relPath,
    required this.weight,
    required this.isWidget,
    required this.testOn,
    required this.skipExpr,
    required this.timeoutExpr,
  });
}

/// Result of checking or generating `test_bundles/` across configured packages.
final class BundleGenerationResult {
  /// Repository-relative paths written or found stale/missing.
  final List<String> changedOrStaleFiles;

  /// Repository-relative extra generated files removed or flagged.
  final List<String> extraneousFiles;

  /// Creates a [BundleGenerationResult].
  const BundleGenerationResult({
    required this.changedOrStaleFiles,
    required this.extraneousFiles,
  });

  /// Whether all generated files on disk match the deterministic generator output.
  bool get isUpToDate => changedOrStaleFiles.isEmpty && extraneousFiles.isEmpty;
}

/// Entrypoint for `dart run tool/generate_test_bundles.dart [--check]`.
Future<void> main(List<String> args) async {
  final checkOnly = args.contains('--check');
  final repoRoot = _findRepoRoot(Directory.current);
  final result = generateTestBundles(
    repoRoot: repoRoot.path,
    checkOnly: checkOnly,
  );

  if (checkOnly) {
    if (!result.isUpToDate) {
      stderr.writeln('test_bundles/ are out of date:');
      for (final f in result.changedOrStaleFiles) {
        stderr.writeln('  stale/missing: $f');
      }
      for (final f in result.extraneousFiles) {
        stderr.writeln('  extraneous: $f');
      }
      stderr.writeln('Run: dart run tool/generate_test_bundles.dart');
      exitCode = 1;
      return;
    }
    stdout.writeln('All test_bundles/ files are up to date.');
    return;
  }

  stdout.writeln(
    'Updated ${result.changedOrStaleFiles.length} bundle file(s), '
    'removed ${result.extraneousFiles.length} extraneous file(s).',
  );
}

/// Generates (or verifies when [checkOnly] is `true`) all configured
/// `test_bundles/` files under [repoRoot].
BundleGenerationResult generateTestBundles({
  required String repoRoot,
  bool checkOnly = false,
}) {
  final changed = <String>[];
  final extraneous = <String>[];

  for (final config in kBundledFlutterPackages) {
    final expectedFiles = buildExpectedBundleFiles(
      repoRoot: repoRoot,
      config: config,
    );
    _syncBundleDirectory(
      repoRoot: repoRoot,
      packageDir: config.packageDir,
      expectedFiles: expectedFiles,
      checkOnly: checkOnly,
      changed: changed,
      extraneous: extraneous,
    );
  }

  return BundleGenerationResult(
    changedOrStaleFiles: changed,
    extraneousFiles: extraneous,
  );
}

/// Computes the deterministic map of bundle filename -> Dart source for [config].
Map<String, String> buildExpectedBundleFiles({
  required String repoRoot,
  required TestBundlePackageConfig config,
}) {
  final discovered = _discoverTests(repoRoot, config.packageDir);
  final bundles = <String, String>{};

  if (config.anchorGoldenComparator) {
    bundles['flutter_test_config.dart'] = _renderGoldenAnchorConfig();
  }

  final platformGroups = <String, List<_DiscoveredTestFile>>{};
  final isolated = <_DiscoveredTestFile>[];
  final regular = <_DiscoveredTestFile>[];

  for (final file in discovered) {
    if (config.isolatedTestPaths.contains(file.relPath)) {
      isolated.add(file);
    } else if (_isPlatformSpecificTestOn(file.testOn)) {
      platformGroups
          .putIfAbsent(file.testOn!, () => <_DiscoveredTestFile>[])
          .add(file);
    } else {
      regular.add(file);
    }
  }

  for (final entry in platformGroups.entries) {
    final slug = entry.key.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_');
    bundles['${slug}_bundle_test.dart'] = _renderBundleFile(
      files: entry.value,
      libraryTestOn: entry.key,
    );
  }

  for (final file in isolated) {
    final stem = file.relPath
        .split('/')
        .last
        .replaceFirst(RegExp(r'_test\.dart$'), '');
    bundles['${stem}_bundle_test.dart'] = _renderBundleFile(
      files: <_DiscoveredTestFile>[file],
      libraryTestOn: file.testOn ?? 'vm',
    );
  }

  _populateRegularBundles(config: config, regular: regular, bundles: bundles);

  return bundles;
}

/// Audits `test_bundles/` coverage for [config], returning a list of errors
/// (missing tests, duplicate invocations, or unmapped references).
List<String> auditTestBundleCoverage({
  required String repoRoot,
  required TestBundlePackageConfig config,
}) {
  final errors = <String>[];
  final discovered = _discoverTests(repoRoot, config.packageDir);
  final expectedSet = <String>{for (final t in discovered) t.relPath};
  final counts = <String, int>{for (final path in expectedSet) path: 0};

  final bundlesDir = Directory('$repoRoot/${config.packageDir}/test_bundles');
  if (!bundlesDir.existsSync()) {
    return <String>['Missing ${config.packageDir}/test_bundles directory'];
  }

  final importRe = RegExp(
    r'''import '\.\./(test/[^']+_test\.dart)' as (\w+);''',
  );
  for (final entity in bundlesDir.listSync(followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('_test.dart')) continue;
    final content = entity.readAsStringSync();
    for (final match in importRe.allMatches(content)) {
      final relPath = match.group(1)!;
      final alias = match.group(2)!;
      if (!content.contains('$alias.main()')) {
        errors.add(
          '${config.packageDir}: $relPath imported as $alias but $alias.main() is not invoked',
        );
      }
      if (!counts.containsKey(relPath)) {
        errors.add(
          '${config.packageDir}: bundle references non-existent test $relPath',
        );
      } else {
        counts[relPath] = counts[relPath]! + 1;
      }
    }
  }

  for (final entry in counts.entries) {
    if (entry.value == 0) {
      errors.add(
        '${config.packageDir}: ${entry.key} is missing from test_bundles/',
      );
    } else if (entry.value > 1) {
      errors.add(
        '${config.packageDir}: ${entry.key} is invoked ${entry.value} times across test_bundles/',
      );
    }
  }

  return errors;
}

void _populateRegularBundles({
  required TestBundlePackageConfig config,
  required List<_DiscoveredTestFile> regular,
  required Map<String, String> bundles,
}) {
  if (regular.isEmpty) return;

  final hasVmRestricted = regular.any((f) => f.testOn == 'vm');
  final defaultTestOn = hasVmRestricted ? 'vm' : null;

  if (!config.separatePureDartBundle && config.widgetShardCount <= 1) {
    bundles['all_bundle_test.dart'] = _renderBundleFile(
      files: regular,
      libraryTestOn: defaultTestOn,
    );
    return;
  }

  final pureDart = <_DiscoveredTestFile>[];
  final widgets = <_DiscoveredTestFile>[];
  for (final file in regular) {
    if (config.separatePureDartBundle && !file.isWidget) {
      pureDart.add(file);
    } else {
      widgets.add(file);
    }
  }

  if (pureDart.isNotEmpty) {
    final pureVm = pureDart.any((f) => f.testOn == 'vm') ? 'vm' : null;
    bundles['pure_dart_bundle_test.dart'] = _renderBundleFile(
      files: pureDart,
      libraryTestOn: pureVm,
    );
  }

  final shards = _balanceIntoShards(widgets, config.widgetShardCount);
  for (var i = 0; i < shards.length; i++) {
    final shard = shards[i];
    if (shard.isEmpty) continue;
    final shardVm = shard.any((f) => f.testOn == 'vm') ? 'vm' : null;
    bundles['widget_shard_${i + 1}_test.dart'] = _renderBundleFile(
      files: shard,
      libraryTestOn: shardVm,
    );
  }
}

List<List<_DiscoveredTestFile>> _balanceIntoShards(
  List<_DiscoveredTestFile> files,
  int shardCount,
) {
  final count = shardCount < 1 ? 1 : shardCount;
  final sorted = List<_DiscoveredTestFile>.of(files)
    ..sort((a, b) {
      final weightCmp = b.weight.compareTo(a.weight);
      return weightCmp != 0 ? weightCmp : a.relPath.compareTo(b.relPath);
    });

  final shards = List<List<_DiscoveredTestFile>>.generate(
    count,
    (_) => <_DiscoveredTestFile>[],
  );
  final weights = List<int>.filled(count, 0);

  for (final file in sorted) {
    var bestIdx = 0;
    for (var i = 1; i < count; i++) {
      if (weights[i] < weights[bestIdx]) {
        bestIdx = i;
      }
    }
    shards[bestIdx].add(file);
    weights[bestIdx] += file.weight;
  }

  for (final shard in shards) {
    shard.sort((a, b) => a.relPath.compareTo(b.relPath));
  }
  return shards;
}

bool _isPlatformSpecificTestOn(String? testOn) =>
    testOn != null && testOn != 'vm';

List<_DiscoveredTestFile> _discoverTests(String repoRoot, String packageDir) {
  final testRoot = Directory('$repoRoot/$packageDir/test');
  if (!testRoot.existsSync()) return const <_DiscoveredTestFile>[];

  final pkgPrefix = '${Directory('$repoRoot/$packageDir').path}/';
  final results = <_DiscoveredTestFile>[];

  for (final entity in testRoot.listSync(recursive: true, followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('_test.dart')) continue;
    final normPath = entity.path.replaceAll('\\', '/');
    final normPrefix = pkgPrefix.replaceAll('\\', '/');
    final relPath = normPath.startsWith(normPrefix)
        ? normPath.substring(normPrefix.length)
        : normPath;
    final content = entity.readAsStringSync();
    final header = content.split('\n').take(25).join('\n');
    final testWidgetsCount = _testWidgetsCallPattern.allMatches(content).length;
    final settleCount = _settleCastAppPattern.allMatches(content).length;
    final heavyKittyCount = _heavyKittyImagePattern.allMatches(content).length;
    final weight =
        10 +
        testWidgetsCount * 15 +
        settleCount * 5 +
        heavyKittyCount * 150 +
        (entity.lengthSync() ~/ 4096);
    results.add(
      _DiscoveredTestFile(
        relPath: relPath,
        weight: weight,
        isWidget: _widgetUsagePattern.hasMatch(content),
        testOn: _testOnPattern.firstMatch(header)?.group(2),
        skipExpr: _skipAnnotationPattern.firstMatch(header)?.group(1)?.trim(),
        timeoutExpr: _timeoutAnnotationPattern
            .firstMatch(header)
            ?.group(1)
            ?.trim(),
      ),
    );
  }

  results.sort((a, b) => a.relPath.compareTo(b.relPath));
  return results;
}

String _renderBundleFile({
  required List<_DiscoveredTestFile> files,
  required String? libraryTestOn,
}) {
  final buf = StringBuffer()
    ..writeln('// GENERATED FILE — DO NOT EDIT BY HAND.')
    ..writeln('// Regenerate with: dart run tool/generate_test_bundles.dart');
  if (libraryTestOn != null) {
    buf
      ..writeln("@TestOn('$libraryTestOn')")
      ..writeln('library;');
  }
  buf
    ..writeln()
    ..writeln("import 'package:flutter_test/flutter_test.dart';")
    ..writeln();

  for (var i = 0; i < files.length; i++) {
    buf.writeln("import '../${files[i].relPath}' as t$i;");
  }

  buf
    ..writeln()
    ..writeln('void main() {');
  for (var i = 0; i < files.length; i++) {
    final file = files[i];
    final extraArgs = <String>[];
    if (file.skipExpr != null) {
      extraArgs.add(
        file.skipExpr!.isEmpty ? 'skip: true' : 'skip: ${file.skipExpr}',
      );
    }
    if (file.timeoutExpr != null) {
      extraArgs.add('timeout: Timeout(${file.timeoutExpr})');
    }
    final suffix = extraArgs.isEmpty ? '' : ', ${extraArgs.join(', ')}';
    final singleLine = "  group('${file.relPath}', () => t$i.main()$suffix);";
    if (singleLine.length <= 80) {
      buf.writeln(singleLine);
    } else {
      buf
        ..writeln('  group(')
        ..writeln("    '${file.relPath}',")
        ..writeln('    () => t$i.main(),');
      for (final extra in extraArgs) {
        buf.writeln('    $extra,');
      }
      buf.writeln('  );');
    }
  }
  buf.writeln('}');
  return buf.toString();
}

String _renderGoldenAnchorConfig() => '''
// GENERATED FILE — DO NOT EDIT BY HAND.
// Regenerate with: dart run tool/generate_test_bundles.dart

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Anchors [LocalFileComparator] to `test/` when running shards under
/// `test_bundles/` so `matchesGoldenFile('goldens/...')` resolves identically
/// to single-file runs under `test/`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final current = goldenFileComparator;
  if (current is LocalFileComparator &&
      current.basedir.path.endsWith('/test_bundles/')) {
    goldenFileComparator = LocalFileComparator(
      current.basedir.resolve('../test/_bundle_golden_anchor.dart'),
    );
  }
  await testMain();
}
''';

void _syncBundleDirectory({
  required String repoRoot,
  required String packageDir,
  required Map<String, String> expectedFiles,
  required bool checkOnly,
  required List<String> changed,
  required List<String> extraneous,
}) {
  final dir = Directory('$repoRoot/$packageDir/test_bundles');
  if (!checkOnly && !dir.existsSync()) {
    dir.createSync(recursive: true);
  }

  for (final entry in expectedFiles.entries) {
    final relFile = '$packageDir/test_bundles/${entry.key}';
    final target = File('$repoRoot/$relFile');
    final existing = target.existsSync() ? target.readAsStringSync() : null;
    if (existing != entry.value) {
      changed.add(relFile);
      if (!checkOnly) {
        target.writeAsStringSync(entry.value);
      }
    }
  }

  if (!dir.existsSync()) return;
  for (final entity in dir.listSync(followLinks: false)) {
    if (entity is! File) continue;
    final name = entity.path.split(RegExp(r'[/\\]')).last;
    if (!expectedFiles.containsKey(name)) {
      extraneous.add('$packageDir/test_bundles/$name');
      if (!checkOnly) {
        entity.deleteSync();
      }
    }
  }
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
