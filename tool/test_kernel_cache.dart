/// Precompiles Dart test child-process entrypoints into shared `.dill` kernels
/// under `.dart_tool/test_kernels/` using OS file locking so concurrent
/// `dart test` / `flutter test` worker isolates compile once and never corrupt
/// or double-compile shared artifacts.
library;

import 'dart:io';
import 'dart:isolate';

/// Compiles [scriptPath] into a cached `.dill` kernel and returns its path.
///
/// Uses double-checked exclusive file locking (`RandomAccessFile.lockSync`)
/// plus atomic temp-file rename so parallel test worker isolates safely share
/// the compiled kernel. Automatically recompiles if [scriptPath],
/// [packageConfigPath], or any `.dart` file in [extraSourceDirs] (or the
/// script's package `lib/` and `bin/` trees) is newer than the cached `.dill`.
///
/// Set [includeNativeAssets] to `true` for entrypoints that transitively invoke
/// `@Native` Dart Build Hook assets (e.g. `package:pty2`). Those scripts are
/// compiled with `dart --snapshot=<out> --snapshot-kind=kernel` so the active
/// `.dart_tool/native_assets.yaml` mapping is embedded into the `.dill`, and a
/// `.meta` sidecar invalidates the cache whenever `native_assets.yaml` rotates
/// across `dart test` runs.
Future<String> compileCachedTestKernel(
  String scriptPath, {
  String? packageConfigPath,
  String? cacheDirectoryPath,
  List<String> extraSourceDirs = const <String>[],
  String? dartExecutable,
  bool includeNativeAssets = false,
}) async {
  final scriptFile = File(scriptPath).absolute;
  if (!scriptFile.existsSync()) {
    throw FileSystemException(
      'Test kernel entrypoint does not exist',
      scriptFile.path,
    );
  }

  final resolvedPkgConfig = await _resolvePackageConfig(
    packageConfigPath,
    scriptFile,
  );
  final cacheDir = Directory(
    cacheDirectoryPath ??
        _resolveDefaultCacheDir(resolvedPkgConfig, scriptFile),
  )..createSync(recursive: true);

  final dartBin = dartExecutable ?? resolveDartCliExecutable();
  final key = _buildCacheKey(
    scriptFile.path,
    resolvedPkgConfig,
    includeNativeAssets: includeNativeAssets,
  );
  final sep = Platform.pathSeparator;
  final dillFile = File('${cacheDir.path}$sep$key.dill');
  final metaFile = File('${cacheDir.path}$sep$key.meta');
  final lockFile = File('${cacheDir.path}$sep$key.lock');

  final nativeAssetsFile = _resolveNativeAssetsFile(resolvedPkgConfig);
  final expectedMeta = includeNativeAssets
      ? _computeNativeAssetsMeta(nativeAssetsFile)
      : null;
  final sourceDirs = _collectWatchDirs(scriptFile, extraSourceDirs);

  if (_isKernelFresh(
    dillFile: dillFile,
    metaFile: metaFile,
    expectedMeta: expectedMeta,
    scriptFile: scriptFile,
    packageConfigPath: resolvedPkgConfig,
    sourceDirs: sourceDirs,
  )) {
    return dillFile.path;
  }

  final raf = lockFile.openSync(mode: FileMode.write);
  try {
    raf.lockSync(FileLock.exclusive);
    if (_isKernelFresh(
      dillFile: dillFile,
      metaFile: metaFile,
      expectedMeta: expectedMeta,
      scriptFile: scriptFile,
      packageConfigPath: resolvedPkgConfig,
      sourceDirs: sourceDirs,
    )) {
      return dillFile.path;
    }
    return await _compileAndPublish(
      dartBin: dartBin,
      scriptFile: scriptFile,
      packageConfigPath: resolvedPkgConfig,
      dillFile: dillFile,
      metaFile: metaFile,
      expectedMeta: expectedMeta,
      nativeAssetsFile: nativeAssetsFile,
      includeNativeAssets: includeNativeAssets,
    );
  } finally {
    try {
      raf.unlockSync();
    } on FileSystemException {
      // Best-effort unlock before closing.
    }
    raf.closeSync();
  }
}

/// Resolves the `dart` CLI executable even when called from `dartvm` or
/// `flutter_tester`.
String resolveDartCliExecutable() {
  final binName = Platform.isWindows ? 'dart.exe' : 'dart';
  final resolved = Platform.resolvedExecutable;
  final sep = Platform.pathSeparator;
  final base = resolved.split(RegExp(r'[/\\]')).last.toLowerCase();
  if (base == binName) return resolved;

  var dir = File(resolved).parent;
  for (var i = 0; i < 8; i++) {
    final candidate = File(
      '${dir.path}${sep}bin${sep}cache${sep}dart-sdk${sep}bin$sep$binName',
    );
    if (candidate.existsSync()) return candidate.path;
    final sibling = File('${dir.path}$sep$binName');
    if (sibling.existsSync()) return sibling.path;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return binName;
}

Future<String?> _resolvePackageConfig(
  String? explicitPath,
  File scriptFile,
) async {
  if (explicitPath != null) return explicitPath;
  try {
    final uri = await Isolate.packageConfig;
    if (uri != null) return uri.toFilePath();
  } on UnsupportedError {
    // `flutter_tester` does not implement `Isolate.packageConfig`; fall back
    // to searching upward for `.dart_tool/package_config.json`.
  }
  return _findPackageConfigUpwards(scriptFile.parent) ??
      _findPackageConfigUpwards(Directory.current);
}

String? _findPackageConfigUpwards(Directory start) {
  var current = start.absolute;
  final sep = Platform.pathSeparator;
  while (true) {
    final candidate = File(
      '${current.path}$sep.dart_tool${sep}package_config.json',
    );
    if (candidate.existsSync()) return candidate.path;
    final parent = current.parent;
    if (parent.path == current.path) return null;
    current = parent;
  }
}

File? _resolveNativeAssetsFile(String? packageConfigPath) {
  if (packageConfigPath == null) return null;
  final dotDartTool = File(packageConfigPath).parent;
  return File('${dotDartTool.path}${Platform.pathSeparator}native_assets.yaml');
}

String _computeNativeAssetsMeta(File? nativeAssetsFile) {
  if (nativeAssetsFile == null || !nativeAssetsFile.existsSync()) {
    return 'native:none\n${Platform.version}';
  }
  final hash = _fnv1a64Hex(nativeAssetsFile.readAsStringSync());
  return 'native:$hash\n${Platform.version}';
}

Future<String> _compileAndPublish({
  required String dartBin,
  required File scriptFile,
  required String? packageConfigPath,
  required File dillFile,
  required File metaFile,
  required String? expectedMeta,
  required File? nativeAssetsFile,
  required bool includeNativeAssets,
}) async {
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final tmpFile = File('${dillFile.path}.$pid.$stamp.tmp');
  try {
    final result = await _invokeKernelCompiler(
      dartBin: dartBin,
      scriptFile: scriptFile,
      packageConfigPath: packageConfigPath,
      outputFile: tmpFile,
      nativeAssetsFile: nativeAssetsFile,
      includeNativeAssets: includeNativeAssets,
    );
    if (result.exitCode != 0 || !tmpFile.existsSync()) {
      throw StateError(
        'Failed to compile test kernel for ${scriptFile.path} '
        '(exit ${result.exitCode}):\n'
        'stdout: ${result.stdout}\nstderr: ${result.stderr}',
      );
    }
    final publishedPath = _publishAtomic(tmpFile, dillFile, stamp);
    if (expectedMeta != null && publishedPath == dillFile.path) {
      metaFile.writeAsStringSync(expectedMeta);
    }
    return publishedPath;
  } finally {
    if (tmpFile.existsSync()) {
      try {
        tmpFile.deleteSync();
      } on FileSystemException {
        // Best-effort cleanup of temp file.
      }
    }
  }
}

Future<ProcessResult> _invokeKernelCompiler({
  required String dartBin,
  required File scriptFile,
  required String? packageConfigPath,
  required File outputFile,
  required File? nativeAssetsFile,
  required bool includeNativeAssets,
}) {
  if (includeNativeAssets) {
    final workDir = nativeAssetsFile != null && nativeAssetsFile.existsSync()
        ? nativeAssetsFile.parent.parent.path
        : null;
    return Process.run(dartBin, <String>[
      '--snapshot=${outputFile.path}',
      '--snapshot-kind=kernel',
      if (packageConfigPath != null) '--packages=$packageConfigPath',
      scriptFile.path,
    ], workingDirectory: workDir);
  }
  return Process.run(dartBin, <String>[
    'compile',
    'kernel',
    '--no-link-platform',
    if (packageConfigPath != null) '--packages=$packageConfigPath',
    '-o',
    outputFile.path,
    scriptFile.path,
  ]);
}

String _publishAtomic(File tmpFile, File dillFile, int stamp) {
  try {
    if (Platform.isWindows && dillFile.existsSync()) {
      dillFile.deleteSync();
    }
    tmpFile.renameSync(dillFile.path);
    return dillFile.path;
  } on FileSystemException {
    // On Windows, an active reader process may hold a lock on dillFile while
    // replacing a stale kernel. Fall back to a unique sibling .dill path.
    final fallbackPath = '${dillFile.path}.$pid.$stamp.dill';
    tmpFile.renameSync(fallbackPath);
    return fallbackPath;
  }
}

String _resolveDefaultCacheDir(String? packageConfigPath, File scriptFile) {
  final sep = Platform.pathSeparator;
  if (packageConfigPath != null) {
    final dotDartTool = File(packageConfigPath).parent;
    return '${dotDartTool.path}${sep}test_kernels';
  }
  return '${scriptFile.parent.path}$sep.dart_tool${sep}test_kernels';
}

List<Directory> _collectWatchDirs(File scriptFile, List<String> extraDirs) {
  final seen = <String>{};
  final dirs = <Directory>[];
  void addIfExists(Directory dir) {
    final abs = dir.absolute;
    if (!abs.existsSync()) return;
    if (seen.add(abs.path)) dirs.add(abs);
  }

  final pkgRoot = _findNearestPubspecDir(scriptFile.parent);
  if (pkgRoot != null) {
    final sep = Platform.pathSeparator;
    addIfExists(Directory('${pkgRoot.path}${sep}lib'));
    addIfExists(Directory('${pkgRoot.path}${sep}bin'));
  }
  for (final raw in extraDirs) {
    addIfExists(Directory(raw));
  }
  return dirs;
}

Directory? _findNearestPubspecDir(Directory start) {
  var current = start.absolute;
  final sep = Platform.pathSeparator;
  while (true) {
    if (File('${current.path}${sep}pubspec.yaml').existsSync()) return current;
    final parent = current.parent;
    if (parent.path == current.path) return null;
    current = parent;
  }
}

bool _isKernelFresh({
  required File dillFile,
  required File metaFile,
  required String? expectedMeta,
  required File scriptFile,
  required String? packageConfigPath,
  required List<Directory> sourceDirs,
}) {
  if (!dillFile.existsSync()) return false;
  final dillStat = dillFile.statSync();
  if (dillStat.size == 0) return false;
  if (expectedMeta != null) {
    if (!metaFile.existsSync() || metaFile.readAsStringSync() != expectedMeta) {
      return false;
    }
  }
  final dillModified = dillStat.modified;
  if (dillModified.isBefore(scriptFile.statSync().modified)) return false;
  if (packageConfigPath != null) {
    final pkgFile = File(packageConfigPath);
    if (pkgFile.existsSync() &&
        dillModified.isBefore(pkgFile.statSync().modified)) {
      return false;
    }
  }
  for (final dir in sourceDirs) {
    if (_anyDartFileNewerThan(dir, dillModified)) return false;
  }
  return true;
}

bool _anyDartFileNewerThan(Directory dir, DateTime cutoff) {
  for (final entity in dir.listSync(recursive: true, followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    if (cutoff.isBefore(entity.statSync().modified)) return true;
  }
  return false;
}

String _buildCacheKey(
  String scriptPath,
  String? packageConfigPath, {
  required bool includeNativeAssets,
}) {
  final stem = scriptPath
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'\.dart$'), '')
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  final mode = includeNativeAssets ? 'native' : 'pure';
  final fingerprint = _fnv1a64Hex(
    '$scriptPath|$mode|${Platform.version}|${packageConfigPath ?? ''}',
  );
  return '${stem}_$fingerprint';
}

String _fnv1a64Hex(String input) {
  const mask = 0xFFFFFFFFFFFFFFFF;
  var hash = 0xcbf29ce484222325;
  for (final unit in input.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x100000001b3) & mask;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}
