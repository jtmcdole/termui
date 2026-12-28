/// Computes affected workspace packages and CI workflow gates from changed files.
///
/// Uses only `dart:io` and `dart:convert` so GitHub Actions `changes` jobs can
/// execute it with `dart-lang/setup-dart` in seconds without running `pub get`.
library;

import 'dart:convert';
import 'dart:io';

/// The 6 OS-sensitive workspace packages that require macOS / Windows coverage
/// when affected on pull requests.
const Set<String> kOsSensitivePackages = <String>{
  'pty2',
  'termui_pty',
  'termui_audio',
  'termui_flutter',
  'termui_caster_cli',
  'fterm',
};

/// Native-hook packages whose changes require rebuilding the Windows `fterm`
/// desktop runner binary in debug mode.
const Set<String> kWindowsRunnerNativePackages = <String>{
  'pty2',
  'termui_audio',
  'termui_audio_flutter',
};

const Set<String> _globalInvalidatorFiles = <String>{
  'pubspec.yaml',
  'pubspec.lock',
  'analysis_options.yaml',
  '.github/workflows/apps.yml',
  '.github/workflows/dart.yml',
  '.github/workflows/macos.yml',
  '.github/workflows/format_analyze.yml',
  'tool/stage_flutter_soloud_prebuilds.dart',
  'tool/ci_skip_termui_audio_native.dart',
  'tool/test_kernel_cache.dart',
  'tool/generate_test_bundles.dart',
  'tool/affected_packages.dart',
  'tool/run_affected_tests.dart',
};

const List<String> _globalInvalidatorPrefixes = <String>[
  '.github/actions/detect-changes/',
  '.github/actions/provide-windows-unzip/',
  '.github/actions/setup-soloud/',
];

/// Non-package files directly read by `apps/termui_cast/server` CI/release meta-tests.
const Set<String> _serverMetaTestFiles = <String>{
  '.github/workflows/release-fterm.yml',
  '.github/workflows/release-fterm-prepare.yml',
  '.github/workflows/release-prepare.yml',
  '.github/workflows/release-publish.yml',
  '.github/workflows/release-tag.yml',
  'utils/install_flutter_linux_arm64.sh',
  'utils/package_fterm_web.sh',
  'apps/fterm/README.md',
  'apps/termui_cast/docs/setup.md',
};

const List<String> _serverMetaTestPrefixes = <String>[
  '.github/actions/setup-flutter-linux-arm64/',
];

/// Package-internal files that are ALSO asserted by `apps/termui_cast/server` meta-tests.
const Set<String> _crossPackageServerMetaTriggers = <String>{
  'apps/fterm/pubspec.yaml',
  'apps/fterm/linux/CMakeLists.txt',
  'packages/termui_audio/CMakeLists.txt',
};

/// Metadata for one workspace package parsed from its `pubspec.yaml`.
final class WorkspacePackage {
  /// Pub package name.
  final String name;

  /// Repository-relative POSIX directory path (no trailing slash).
  final String dir;

  /// Whether `flutter` appears under `dependencies`.
  final bool isFlutter;

  /// Whether `<dir>/test` exists.
  final bool hasTests;

  /// Whether `<dir>/hook` exists (Dart Build Hooks).
  final bool hasBuildHook;

  /// Direct workspace dependencies (`dependencies:`).
  final Set<String> workspaceDeps;

  /// Direct workspace dev dependencies (`dev_dependencies:`).
  final Set<String> workspaceDevDeps;

  /// Creates a [WorkspacePackage].
  const WorkspacePackage({
    required this.name,
    required this.dir,
    required this.isFlutter,
    required this.hasTests,
    required this.hasBuildHook,
    required this.workspaceDeps,
    required this.workspaceDevDeps,
  });

  /// Whether this package lives under `apps/termui_cast/`.
  bool get isCastApp => dir.startsWith('apps/termui_cast/');

  /// Whether this package is the `fterm` app.
  bool get isFterm => name == 'fterm';
}

/// Workspace dependency graph loaded from root and member `pubspec.yaml` files.
final class WorkspaceGraph {
  /// Packages indexed by pub package name.
  final Map<String, WorkspacePackage> packages;

  /// Packages sorted by descending directory length for longest-prefix matching.
  final List<WorkspacePackage> _byLongestDir;

  /// Packages that have a direct or transitive build hook via `dependencies`.
  final Set<String> hookBearingPackages;

  WorkspaceGraph._(this.packages, this._byLongestDir, this.hookBearingPackages);

  /// Loads the workspace graph from [repoRoot].
  factory WorkspaceGraph.load(String repoRoot) {
    final rootPubspec = File('$repoRoot/pubspec.yaml').readAsStringSync();
    final memberDirs = parseWorkspaceMembers(rootPubspec);
    final raw = <String, _RawPubspec>{};

    for (final dir in memberDirs) {
      final pubspecFile = File('$repoRoot/$dir/pubspec.yaml');
      if (!pubspecFile.existsSync()) continue;
      final parsed = _parsePackagePubspec(pubspecFile.readAsStringSync());
      raw[parsed.name] = parsed.withDir(dir);
    }

    final names = raw.keys.toSet();
    final packages = <String, WorkspacePackage>{};
    for (final entry in raw.entries) {
      final info = entry.value;
      packages[entry.key] = WorkspacePackage(
        name: info.name,
        dir: info.dir,
        isFlutter: info.deps.contains('flutter'),
        hasTests: Directory('$repoRoot/${info.dir}/test').existsSync(),
        hasBuildHook: Directory('$repoRoot/${info.dir}/hook').existsSync(),
        workspaceDeps: info.deps.intersection(names),
        workspaceDevDeps: info.devDeps.intersection(names),
      );
    }

    final sortedByDir = packages.values.toList()
      ..sort((a, b) => b.dir.length.compareTo(a.dir.length));
    final hookBearing = _computeHookBearingPackages(packages);
    return WorkspaceGraph._(packages, sortedByDir, hookBearing);
  }

  /// Resolves the owning workspace package for repository-relative POSIX [path].
  WorkspacePackage? packageForFile(String path) {
    for (final pkg in _byLongestDir) {
      if (path == pkg.dir || path.startsWith('${pkg.dir}/')) {
        return pkg;
      }
    }
    return null;
  }

  /// All testable packages sorted by name.
  List<WorkspacePackage> get testablePackages =>
      packages.values.where((p) => p.hasTests).toList()
        ..sort((a, b) => a.name.compareTo(b.name));
}

/// Computed CI scoping plan for a set of changed files (or a full sweep).
final class AffectedPlan {
  /// Whether a global invalidator or `--all` triggered a full workspace sweep.
  final bool fullSweep;

  /// All affected testable package names (sorted).
  final List<String> allAffected;

  /// Affected pure-Dart packages WITHOUT build hooks (safe at package concurrency 2).
  final List<String> dartPurePackages;

  /// Affected pure-Dart packages WITH build hooks (MUST run serially at concurrency 1).
  final List<String> dartNativePackages;

  /// Affected Flutter library/example packages (excluding `fterm`).
  final List<String> flutterPackages;

  /// Affected `apps/termui_cast/*` packages.
  final List<String> castPackages;

  /// Whether `apps/fterm` is affected.
  final bool ftermAffected;

  /// Whether the Windows `fterm` debug runner build (`suite: fterm-windows-build`) is needed.
  final bool ftermWindowsBuildNeeded;

  /// Affected subset of the 6 OS-sensitive packages for Windows.
  final List<String> windowsOsPackages;

  /// Affected subset of the 6 OS-sensitive packages for macOS.
  final List<String> macosOsPackages;

  /// Creates an [AffectedPlan].
  const AffectedPlan({
    required this.fullSweep,
    required this.allAffected,
    required this.dartPurePackages,
    required this.dartNativePackages,
    required this.flutterPackages,
    required this.castPackages,
    required this.ftermAffected,
    required this.ftermWindowsBuildNeeded,
    required this.windowsOsPackages,
    required this.macosOsPackages,
  });

  /// Whether the single macOS job needs to run at all.
  bool get macosNeeded => macosOsPackages.isNotEmpty;

  /// Affected Windows pure-Dart OS-sensitive packages (`pty2`, `termui_pty`, `termui_audio`).
  List<String> get windowsDartPackages => windowsOsPackages
      .where((p) => p == 'pty2' || p == 'termui_pty' || p == 'termui_audio')
      .toList();

  /// Affected Windows Flutter library OS-sensitive packages (`termui_flutter`).
  List<String> get windowsFlutterPackages =>
      windowsOsPackages.where((p) => p == 'termui_flutter').toList();

  /// Affected Windows cast OS-sensitive packages (`termui_caster_cli`).
  List<String> get windowsCastPackages =>
      windowsOsPackages.where((p) => p == 'termui_caster_cli').toList();

  /// Affected macOS pure-Dart OS-sensitive packages.
  List<String> get macosDartPackages => macosOsPackages
      .where((p) => p == 'pty2' || p == 'termui_pty' || p == 'termui_audio')
      .toList();

  /// Affected macOS Flutter library OS-sensitive packages (`termui_flutter`).
  List<String> get macosFlutterPackages =>
      macosOsPackages.where((p) => p == 'termui_flutter').toList();

  /// Affected macOS cast OS-sensitive packages (`termui_caster_cli`).
  List<String> get macosCastPackages =>
      macosOsPackages.where((p) => p == 'termui_caster_cli').toList();

  /// Whether Ubuntu pure-Dart lane should run.
  bool get ubuntuDartNeeded =>
      dartPurePackages.isNotEmpty || dartNativePackages.isNotEmpty;

  /// Whether Ubuntu Flutter packages lane should run.
  bool get ubuntuFlutterNeeded => flutterPackages.isNotEmpty;

  /// Whether Ubuntu cast lane should run.
  bool get ubuntuCastNeeded => castPackages.isNotEmpty;

  /// Whether Windows pure-Dart lane should run.
  bool get windowsDartNeeded => windowsDartPackages.isNotEmpty;

  /// Whether Windows Flutter packages lane should run.
  bool get windowsFlutterNeeded => windowsFlutterPackages.isNotEmpty;

  /// Whether Windows cast lane should run.
  bool get windowsCastNeeded => windowsCastPackages.isNotEmpty;

  /// Whether Windows `fterm` widget test lane should run.
  bool get windowsFtermNeeded => windowsOsPackages.contains('fterm');

  /// Whether any job in `dart.yml` should run.
  bool get runPackagesCi =>
      ubuntuDartNeeded ||
      ubuntuFlutterNeeded ||
      windowsDartNeeded ||
      windowsFlutterNeeded;

  /// Whether any job in `apps.yml` should run.
  bool get runAppsCi =>
      ubuntuCastNeeded ||
      windowsCastNeeded ||
      ftermAffected ||
      ftermWindowsBuildNeeded;

  /// JSON matrix for `.github/workflows/dart.yml` (`test` job).
  List<Map<String, String>> toPackagesMatrix() {
    final entries = <Map<String, String>>[];
    if (ubuntuDartNeeded) {
      entries.add(<String, String>{
        'os': 'ubuntu-latest',
        'suite': 'dart',
        'packages': <String>[
          ...dartPurePackages,
          ...dartNativePackages,
        ].join(' '),
        'worker_concurrency': '4',
        'termui_audio_needed': '${allAffected.contains('termui_audio')}',
      });
    }
    if (ubuntuFlutterNeeded) {
      entries.add(<String, String>{
        'os': 'ubuntu-latest',
        'suite': 'flutter',
        'packages': flutterPackages.join(' '),
        'worker_concurrency': '4',
        'termui_audio_needed': 'false',
      });
    }
    final winDartPkgs = fullSweep
        ? <String>[...dartPurePackages, ...dartNativePackages]
        : windowsDartPackages;
    if (winDartPkgs.isNotEmpty) {
      entries.add(<String, String>{
        'os': 'windows-latest',
        'suite': 'dart',
        'packages': winDartPkgs.join(' '),
        'worker_concurrency': '4',
        'termui_audio_needed': '${winDartPkgs.contains('termui_audio')}',
      });
    }
    final winFlutterPkgs = fullSweep ? flutterPackages : windowsFlutterPackages;
    if (winFlutterPkgs.isNotEmpty) {
      entries.add(<String, String>{
        'os': 'windows-latest',
        'suite': 'flutter',
        'packages': winFlutterPkgs.join(' '),
        'worker_concurrency': '4',
        'termui_audio_needed': 'false',
      });
    }
    return entries;
  }

  /// JSON matrix for `.github/workflows/apps.yml` (`test-apps` job).
  List<Map<String, String>> toAppsMatrix() {
    final entries = <Map<String, String>>[];
    if (ubuntuCastNeeded) {
      entries.add(<String, String>{
        'os': 'ubuntu-latest',
        'suite': 'cast',
        'packages': castPackages.join(' '),
        'worker_concurrency': '4',
      });
    }
    if (ftermAffected) {
      entries.add(<String, String>{
        'os': 'ubuntu-latest',
        'suite': 'fterm',
        'packages': 'fterm',
        'worker_concurrency': '4',
      });
      entries.add(<String, String>{
        'os': 'ubuntu-latest',
        'suite': 'web',
        'packages': 'fterm',
        'worker_concurrency': '4',
      });
    }
    final winCastPkgs = fullSweep ? castPackages : windowsCastPackages;
    if (winCastPkgs.isNotEmpty) {
      entries.add(<String, String>{
        'os': 'windows-latest',
        'suite': 'cast',
        'packages': winCastPkgs.join(' '),
        'worker_concurrency': '4',
      });
    }
    if (fullSweep ? ftermAffected : windowsFtermNeeded) {
      entries.add(<String, String>{
        'os': 'windows-latest',
        'suite': 'fterm',
        'packages': 'fterm',
        'worker_concurrency': '4',
      });
    }
    if (ftermWindowsBuildNeeded) {
      entries.add(<String, String>{
        'os': 'windows-latest',
        'suite': 'fterm-windows-build',
        'packages': 'fterm',
        'worker_concurrency': '4',
      });
    }
    return entries;
  }

  /// Converts this plan into flat key/value strings for `GITHUB_OUTPUT`.
  Map<String, String> toGitHubOutputs() {
    final effectiveMacosDart = fullSweep
        ? <String>[...dartPurePackages, ...dartNativePackages]
        : macosDartPackages;
    final effectiveMacosFlutter = fullSweep
        ? flutterPackages
        : macosFlutterPackages;
    final effectiveMacosCast = fullSweep ? castPackages : macosCastPackages;
    final effectiveMacosFterm = fullSweep
        ? ftermAffected
        : macosOsPackages.contains('fterm');
    return <String, String>{
      'full_sweep': '$fullSweep',
      'run_packages_ci': '$runPackagesCi',
      'run_apps_ci': '$runAppsCi',
      'packages_matrix': jsonEncode(toPackagesMatrix()),
      'apps_matrix': jsonEncode(toAppsMatrix()),
      'ubuntu_dart_needed': '$ubuntuDartNeeded',
      'ubuntu_flutter_needed': '$ubuntuFlutterNeeded',
      'ubuntu_cast_needed': '$ubuntuCastNeeded',
      'windows_dart_needed': '$windowsDartNeeded',
      'windows_flutter_needed': '$windowsFlutterNeeded',
      'windows_cast_needed': '$windowsCastNeeded',
      'windows_fterm_needed': '$windowsFtermNeeded',
      'dart_pure_packages': dartPurePackages.join(' '),
      'dart_native_packages': dartNativePackages.join(' '),
      'flutter_packages': flutterPackages.join(' '),
      'cast_packages': castPackages.join(' '),
      'fterm_affected': '$ftermAffected',
      'fterm_windows_build_needed': '$ftermWindowsBuildNeeded',
      'windows_os_packages': windowsOsPackages.join(' '),
      'windows_dart_packages': windowsDartPackages.join(' '),
      'windows_flutter_packages': windowsFlutterPackages.join(' '),
      'windows_cast_packages': windowsCastPackages.join(' '),
      'macos_os_packages': macosOsPackages.join(' '),
      'macos_dart_packages': effectiveMacosDart.join(' '),
      'macos_flutter_packages': effectiveMacosFlutter.join(' '),
      'macos_cast_packages': effectiveMacosCast.join(' '),
      'macos_termui_audio_needed':
          '${effectiveMacosDart.contains('termui_audio')}',
      'termui_audio_needed': '${allAffected.contains('termui_audio')}',
      'macos_fterm_needed': '$effectiveMacosFterm',
      'macos_needed': '$macosNeeded',
    };
  }

  /// Converts this plan to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
    'full_sweep': fullSweep,
    'all_affected': allAffected,
    'dart_pure_packages': dartPurePackages,
    'dart_native_packages': dartNativePackages,
    'flutter_packages': flutterPackages,
    'cast_packages': castPackages,
    'fterm_affected': ftermAffected,
    'fterm_windows_build_needed': ftermWindowsBuildNeeded,
    'windows_os_packages': windowsOsPackages,
    'macos_os_packages': macosOsPackages,
    'macos_needed': macosNeeded,
    'run_packages_ci': runPackagesCi,
    'run_apps_ci': runAppsCi,
  };
}

/// Computes the [AffectedPlan] for [changedFiles] against [graph].
///
/// When [forceAll] is `true`, marks every testable workspace package affected.
AffectedPlan computeAffectedPlan(
  WorkspaceGraph graph,
  Iterable<String> changedFiles, {
  bool forceAll = false,
}) {
  if (forceAll) {
    return _buildPlan(
      graph,
      affected: graph.testablePackages.map((p) => p.name).toSet(),
      fullSweep: true,
      windowsRunnerTouched: true,
    );
  }

  final normalized = <String>[
    for (final raw in changedFiles)
      if (raw.trim().isNotEmpty)
        raw.trim().replaceAll('\\', '/').replaceFirst(RegExp(r'^\./'), ''),
  ];

  final directPropagating = <String>{};
  final directNonPropagating = <String>{};
  var fullSweep = false;
  var windowsRunnerTouched = false;

  for (final file in normalized) {
    if (_isGlobalInvalidator(file)) {
      fullSweep = true;
      windowsRunnerTouched = true;
      break;
    }
    if (file.startsWith('apps/fterm/windows/')) {
      windowsRunnerTouched = true;
    }
    if (_isServerMetaTrigger(file)) {
      directNonPropagating.add('termui_cast_server');
      if (!_crossPackageServerMetaTriggers.contains(file)) {
        continue;
      }
    }
    if (file.startsWith('packages/termui_audio/example/assets/')) {
      directNonPropagating.add('termui_audio');
    }

    final pkg = graph.packageForFile(file);
    if (pkg == null) {
      if (!_isDocOnlyFile(file)) {
        fullSweep = true;
        windowsRunnerTouched = true;
        break;
      }
      continue;
    }

    final rel = file.length > pkg.dir.length
        ? file.substring(pkg.dir.length + 1)
        : '';
    if (_isDocOnlyPackageFile(pkg, rel)) {
      continue;
    }
    if (_isTestOnlyPackageFile(rel)) {
      directNonPropagating.add(pkg.name);
    } else {
      directPropagating.add(pkg.name);
    }
  }

  if (fullSweep) {
    return _buildPlan(
      graph,
      affected: graph.testablePackages.map((p) => p.name).toSet(),
      fullSweep: true,
      windowsRunnerTouched: true,
    );
  }

  final affected = _expandAffectedGraph(
    graph,
    directPropagating: directPropagating,
    directNonPropagating: directNonPropagating,
  );
  return _buildPlan(
    graph,
    affected: affected,
    fullSweep: false,
    windowsRunnerTouched: windowsRunnerTouched,
  );
}

Set<String> _expandAffectedGraph(
  WorkspaceGraph graph, {
  required Set<String> directPropagating,
  required Set<String> directNonPropagating,
}) {
  final reverseDeps = <String, Set<String>>{};
  final reverseDevDeps = <String, Set<String>>{};
  for (final pkg in graph.packages.values) {
    for (final dep in pkg.workspaceDeps) {
      reverseDeps.putIfAbsent(dep, () => <String>{}).add(pkg.name);
    }
    for (final dep in pkg.workspaceDevDeps) {
      reverseDevDeps.putIfAbsent(dep, () => <String>{}).add(pkg.name);
    }
  }

  // Transitive closure over runtime `dependencies` edges.
  final affected = <String>{...directPropagating, ...directNonPropagating};
  final queue = directPropagating.toList();
  var idx = 0;
  while (idx < queue.length) {
    final current = queue[idx++];
    for (final dependent in reverseDeps[current] ?? const <String>{}) {
      if (affected.add(dependent)) {
        queue.add(dependent);
      }
    }
  }

  // Direct 1-hop `dev_dependencies` dependents of directly changed libraries
  // (non-propagating so test-only dev edges never pull unrelated leaves).
  for (final changed in directPropagating) {
    for (final devDep in reverseDevDeps[changed] ?? const <String>{}) {
      affected.add(devDep);
    }
  }
  return affected;
}

AffectedPlan _buildPlan(
  WorkspaceGraph graph, {
  required Set<String> affected,
  required bool fullSweep,
  required bool windowsRunnerTouched,
}) {
  final testableAffected = <WorkspacePackage>[
    for (final pkg in graph.testablePackages)
      if (affected.contains(pkg.name)) pkg,
  ];

  final dartPure = <String>[];
  final dartNative = <String>[];
  final flutterPkgs = <String>[];
  final castPkgs = <String>[];
  var ftermAffected = false;

  for (final pkg in testableAffected) {
    if (pkg.isFterm) {
      ftermAffected = true;
    } else if (pkg.isCastApp) {
      castPkgs.add(pkg.name);
    } else if (pkg.isFlutter) {
      flutterPkgs.add(pkg.name);
    } else if (graph.hookBearingPackages.contains(pkg.name)) {
      dartNative.add(pkg.name);
    } else {
      dartPure.add(pkg.name);
    }
  }

  final osAffected = <String>[
    for (final pkg in testableAffected)
      if (kOsSensitivePackages.contains(pkg.name)) pkg.name,
  ];

  final nativeHookAffected = kWindowsRunnerNativePackages.any(
    affected.contains,
  );
  final ftermWindowsBuildNeeded =
      fullSweep || windowsRunnerTouched || nativeHookAffected;

  return AffectedPlan(
    fullSweep: fullSweep,
    allAffected: testableAffected.map((p) => p.name).toList(),
    dartPurePackages: dartPure,
    dartNativePackages: dartNative,
    flutterPackages: flutterPkgs,
    castPackages: castPkgs,
    ftermAffected: ftermAffected,
    ftermWindowsBuildNeeded: ftermWindowsBuildNeeded,
    windowsOsPackages: osAffected,
    macosOsPackages: osAffected,
  );
}

Set<String> _computeHookBearingPackages(
  Map<String, WorkspacePackage> packages,
) {
  final hookBearing = <String>{
    for (final pkg in packages.values)
      if (pkg.hasBuildHook) pkg.name,
  };
  var changed = true;
  while (changed) {
    changed = false;
    for (final pkg in packages.values) {
      if (hookBearing.contains(pkg.name)) continue;
      if (pkg.workspaceDeps.any(hookBearing.contains)) {
        hookBearing.add(pkg.name);
        changed = true;
      }
    }
  }
  return hookBearing;
}

bool _isGlobalInvalidator(String path) {
  if (_globalInvalidatorFiles.contains(path)) return true;
  for (final prefix in _globalInvalidatorPrefixes) {
    if (path.startsWith(prefix)) return true;
  }
  return false;
}

bool _isServerMetaTrigger(String path) {
  if (_serverMetaTestFiles.contains(path) ||
      _crossPackageServerMetaTriggers.contains(path)) {
    return true;
  }
  for (final prefix in _serverMetaTestPrefixes) {
    if (path.startsWith(prefix)) return true;
  }
  return false;
}

bool _isDocOnlyFile(String path) {
  final lower = path.toLowerCase();
  if (lower.startsWith('docs/')) return true;
  if (lower.endsWith('.md') || lower.endsWith('.txt')) return true;
  final base = lower.split('/').last;
  return base == 'license' ||
      base == 'authors' ||
      base == 'notice' ||
      base == '.gitignore';
}

bool _isDocOnlyPackageFile(WorkspacePackage pkg, String rel) {
  if (rel.isEmpty) return false;
  // `apps/fterm/LICENSE` and `fonts/*.txt` / `assets/**/*.txt` are bundled assets.
  if (pkg.isFterm &&
      (rel == 'LICENSE' ||
          rel.startsWith('fonts/') ||
          rel.startsWith('assets/'))) {
    return false;
  }
  return _isDocOnlyFile(rel);
}

bool _isTestOnlyPackageFile(String rel) =>
    rel.startsWith('test/') || rel.startsWith('test_bundles/');

/// Parses the top-level `workspace:` sequence from a root `pubspec.yaml`.
List<String> parseWorkspaceMembers(String yamlText) {
  final members = <String>[];
  var inWorkspace = false;
  for (final rawLine in yamlText.split(RegExp(r'\r?\n'))) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final indent = rawLine.length - rawLine.trimLeft().length;
    if (indent == 0) {
      inWorkspace = trimmed == 'workspace:';
      continue;
    }
    if (inWorkspace && trimmed.startsWith('- ')) {
      members.add(_stripQuotes(trimmed.substring(2).trim()));
    }
  }
  return members;
}

final class _RawPubspec {
  final String name;
  final String dir;
  final Set<String> deps;
  final Set<String> devDeps;

  const _RawPubspec({
    required this.name,
    required this.dir,
    required this.deps,
    required this.devDeps,
  });

  _RawPubspec withDir(String newDir) =>
      _RawPubspec(name: name, dir: newDir, deps: deps, devDeps: devDeps);
}

_RawPubspec _parsePackagePubspec(String yamlText) {
  var name = '';
  final deps = <String>{};
  final devDeps = <String>{};
  String? section;
  int? sectionChildIndent;

  for (final rawLine in yamlText.split(RegExp(r'\r?\n'))) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final indent = rawLine.length - rawLine.trimLeft().length;
    if (indent == 0) {
      section = null;
      sectionChildIndent = null;
      if (trimmed.startsWith('name:')) {
        name = _stripQuotes(trimmed.substring(5).trim());
      } else if (trimmed == 'dependencies:') {
        section = 'dependencies';
      } else if (trimmed == 'dev_dependencies:') {
        section = 'dev_dependencies';
      }
      continue;
    }
    if (section == null) continue;
    sectionChildIndent ??= indent;
    if (indent != sectionChildIndent) continue;
    final colonIdx = trimmed.indexOf(':');
    if (colonIdx <= 0) continue;
    final key = _stripQuotes(trimmed.substring(0, colonIdx).trim());
    if (key.isEmpty) continue;
    if (section == 'dependencies') {
      deps.add(key);
    } else {
      devDeps.add(key);
    }
  }

  return _RawPubspec(name: name, dir: '', deps: deps, devDeps: devDeps);
}

String _stripQuotes(String raw) {
  if (raw.length >= 2 &&
      ((raw.startsWith("'") && raw.endsWith("'")) ||
          (raw.startsWith('"') && raw.endsWith('"')))) {
    return raw.substring(1, raw.length - 1);
  }
  return raw;
}

/// CLI entrypoint for `dart tool/affected_packages.dart`.
///
/// Options:
/// - `--repo-root <path>`: repository root (defaults to auto-detected monorepo root)
/// - `--base-ref <ref>`: compute changed files via `git diff --name-only <ref> HEAD`
/// - `--changed-files <csv-or-file>`: comma-separated changed file paths
/// - `--all`: force a full workspace sweep (used on `push` to `main` / `workflow_dispatch`)
/// - `--github-output <path>`: append `key=value` lines to `GITHUB_OUTPUT`
/// - `--json`: print full JSON summary to stdout
Future<void> main(List<String> args) async {
  String? repoRootArg;
  String? baseRef;
  String? changedFilesArg;
  String? githubOutputPath;
  var forceAll = false;
  var emitJson = false;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--repo-root':
        repoRootArg = args[++i];
      case '--base-ref':
        baseRef = args[++i];
      case '--changed-files':
        changedFilesArg = args[++i];
      case '--github-output':
        githubOutputPath = args[++i];
      case '--all':
        forceAll = true;
      case '--json':
        emitJson = true;
      default:
        stderr.writeln('Unknown argument: ${args[i]}');
        exitCode = 64;
        return;
    }
  }

  final repoRoot = repoRootArg ?? _findRepoRoot(Directory.current).path;
  final graph = WorkspaceGraph.load(repoRoot);

  List<String> changedFiles = const <String>[];
  if (!forceAll) {
    if (changedFilesArg != null) {
      changedFiles = changedFilesArg
          .split(RegExp(r'[\r\n,]+'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } else if (baseRef != null && baseRef.isNotEmpty) {
      final result = await Process.run('git', <String>[
        '-c',
        'core.quotepath=false',
        'diff',
        '--name-only',
        '--no-renames',
        baseRef,
        'HEAD',
      ], workingDirectory: repoRoot);
      if (result.exitCode != 0) {
        stderr.writeln(
          'git diff against $baseRef failed (exit ${result.exitCode}); '
          'falling back to full sweep: ${result.stderr}',
        );
        forceAll = true;
      } else {
        changedFiles = '${result.stdout}'
            .split(RegExp(r'\r?\n'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
      }
    } else {
      forceAll = true;
    }
  }

  final plan = computeAffectedPlan(graph, changedFiles, forceAll: forceAll);

  if (githubOutputPath != null && githubOutputPath.isNotEmpty) {
    final buf = StringBuffer();
    for (final entry in plan.toGitHubOutputs().entries) {
      buf.writeln('${entry.key}=${entry.value}');
    }
    File(
      githubOutputPath,
    ).writeAsStringSync(buf.toString(), mode: FileMode.append);
  }

  if (emitJson || githubOutputPath == null) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(plan.toJson()));
  } else {
    stdout.writeln(
      'Affected plan (fullSweep=${plan.fullSweep}): '
      'dartPure=${plan.dartPurePackages}, '
      'dartNative=${plan.dartNativePackages}, '
      'flutter=${plan.flutterPackages}, '
      'cast=${plan.castPackages}, '
      'fterm=${plan.ftermAffected}, '
      'ftermWinBuild=${plan.ftermWindowsBuildNeeded}, '
      'macosNeeded=${plan.macosNeeded} (${plan.macosOsPackages})',
    );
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
