import 'dart:io';
import 'dart:isolate';

/// Self-contained locked `.dill` precompiler for `packages/pty2` tests.
///
/// Kept inside `packages/pty2/test/` so `dart pub publish --dry-run` remains
/// self-contained without relative imports outside the package root.
Future<String> compilePty2TestKernel(
  String scriptPath, {
  bool includeNativeAssets = false,
}) async {
  final scriptFile = File(scriptPath).absolute;
  final pkgConfig = await _resolvePackageConfig(scriptFile);
  final sep = Platform.pathSeparator;
  final cacheDir = Directory(
    pkgConfig != null
        ? '${File(pkgConfig).parent.path}${sep}test_kernels'
        : '${scriptFile.parent.path}$sep.dart_tool${sep}test_kernels',
  )..createSync(recursive: true);

  final key = _cacheKey(
    scriptFile.path,
    pkgConfig,
    includeNativeAssets: includeNativeAssets,
  );
  final dillFile = File('${cacheDir.path}$sep$key.dill');
  final metaFile = File('${cacheDir.path}$sep$key.meta');
  final lockFile = File('${cacheDir.path}$sep$key.lock');
  final pkgLib = _findPkgLibDir(scriptFile.parent);
  final nativeAssetsFile = pkgConfig != null
      ? File('${File(pkgConfig).parent.path}${sep}native_assets.yaml')
      : null;
  final expectedMeta = includeNativeAssets
      ? _nativeAssetsMeta(nativeAssetsFile)
      : null;

  if (_isFresh(
    dillFile: dillFile,
    metaFile: metaFile,
    expectedMeta: expectedMeta,
    scriptFile: scriptFile,
    pkgConfig: pkgConfig,
    pkgLib: pkgLib,
  )) {
    return dillFile.path;
  }

  final raf = lockFile.openSync(mode: FileMode.write);
  try {
    raf.lockSync(FileLock.exclusive);
    if (_isFresh(
      dillFile: dillFile,
      metaFile: metaFile,
      expectedMeta: expectedMeta,
      scriptFile: scriptFile,
      pkgConfig: pkgConfig,
      pkgLib: pkgLib,
    )) {
      return dillFile.path;
    }
    return await _compileAndPublish(
      scriptFile: scriptFile,
      pkgConfig: pkgConfig,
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
      // Best-effort unlock.
    }
    raf.closeSync();
  }
}

Future<String> _compileAndPublish({
  required File scriptFile,
  required String? pkgConfig,
  required File dillFile,
  required File metaFile,
  required String? expectedMeta,
  required File? nativeAssetsFile,
  required bool includeNativeAssets,
}) async {
  final dartBin = _resolveDartCliExecutable();
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final tmpFile = File('${dillFile.path}.$pid.$stamp.tmp');
  try {
    final result = includeNativeAssets
        ? await Process.run(
            dartBin,
            <String>[
              '--snapshot=${tmpFile.path}',
              '--snapshot-kind=kernel',
              if (pkgConfig != null) '--packages=$pkgConfig',
              scriptFile.path,
            ],
            workingDirectory:
                nativeAssetsFile != null && nativeAssetsFile.existsSync()
                ? nativeAssetsFile.parent.parent.path
                : null,
          )
        : await Process.run(dartBin, <String>[
            'compile',
            'kernel',
            '--no-link-platform',
            if (pkgConfig != null) '--packages=$pkgConfig',
            '-o',
            tmpFile.path,
            scriptFile.path,
          ]);
    if (result.exitCode != 0 || !tmpFile.existsSync()) {
      throw StateError(
        'Failed to compile kernel for ${scriptFile.path} '
        '(exit ${result.exitCode}):\n'
        'stdout: ${result.stdout}\nstderr: ${result.stderr}',
      );
    }
    final published = _publishAtomic(tmpFile, dillFile, stamp);
    if (expectedMeta != null && published == dillFile.path) {
      metaFile.writeAsStringSync(expectedMeta);
    }
    return published;
  } finally {
    if (tmpFile.existsSync()) {
      try {
        tmpFile.deleteSync();
      } on FileSystemException {
        // Best-effort cleanup.
      }
    }
  }
}

String _publishAtomic(File tmpFile, File dillFile, int stamp) {
  try {
    if (Platform.isWindows && dillFile.existsSync()) {
      dillFile.deleteSync();
    }
    tmpFile.renameSync(dillFile.path);
    return dillFile.path;
  } on FileSystemException {
    final fallback = '${dillFile.path}.$pid.$stamp.dill';
    tmpFile.renameSync(fallback);
    return fallback;
  }
}

Future<String?> _resolvePackageConfig(File scriptFile) async {
  try {
    final uri = await Isolate.packageConfig;
    if (uri != null) return uri.toFilePath();
  } on UnsupportedError {
    // Fallback for embedders where Isolate.packageConfig is unsupported.
  }
  var current = scriptFile.parent.absolute;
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

String _resolveDartCliExecutable() {
  final binName = Platform.isWindows ? 'dart.exe' : 'dart';
  final resolved = Platform.resolvedExecutable;
  final sep = Platform.pathSeparator;
  final base = resolved.split(RegExp(r'[/\\]')).last.toLowerCase();
  if (base == binName) return resolved;

  var dir = File(resolved).parent;
  for (var i = 0; i < 8; i++) {
    final sibling = File('${dir.path}$sep$binName');
    if (sibling.existsSync()) return sibling.path;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return binName;
}

String _nativeAssetsMeta(File? nativeAssetsFile) {
  if (nativeAssetsFile == null || !nativeAssetsFile.existsSync()) {
    return 'native:none\n${Platform.version}';
  }
  return 'native:${_fnv1a64Hex(nativeAssetsFile.readAsStringSync())}\n'
      '${Platform.version}';
}

Directory? _findPkgLibDir(Directory start) {
  var current = start.absolute;
  final sep = Platform.pathSeparator;
  while (true) {
    if (File('${current.path}${sep}pubspec.yaml').existsSync()) {
      final lib = Directory('${current.path}${sep}lib');
      return lib.existsSync() ? lib : null;
    }
    final parent = current.parent;
    if (parent.path == current.path) return null;
    current = parent;
  }
}

bool _isFresh({
  required File dillFile,
  required File metaFile,
  required String? expectedMeta,
  required File scriptFile,
  required String? pkgConfig,
  required Directory? pkgLib,
}) {
  if (!dillFile.existsSync()) return false;
  final stat = dillFile.statSync();
  if (stat.size == 0) return false;
  if (expectedMeta != null) {
    if (!metaFile.existsSync() || metaFile.readAsStringSync() != expectedMeta) {
      return false;
    }
  }
  final mtime = stat.modified;
  if (mtime.isBefore(scriptFile.statSync().modified)) return false;
  if (pkgConfig != null) {
    final f = File(pkgConfig);
    if (f.existsSync() && mtime.isBefore(f.statSync().modified)) return false;
  }
  if (pkgLib != null) {
    for (final e in pkgLib.listSync(recursive: true, followLinks: false)) {
      if (e is File &&
          e.path.endsWith('.dart') &&
          mtime.isBefore(e.statSync().modified)) {
        return false;
      }
    }
  }
  return true;
}

String _cacheKey(
  String scriptPath,
  String? pkgConfig, {
  required bool includeNativeAssets,
}) {
  final stem = scriptPath
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'\.dart$'), '')
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  final mode = includeNativeAssets ? 'native' : 'pure';
  final hash = _fnv1a64Hex(
    '$scriptPath|$mode|${Platform.version}|${pkgConfig ?? ''}',
  );
  return '${stem}_$hash';
}

String _fnv1a64Hex(String input) {
  const mask = 0xFFFFFFFFFFFFFFFF;
  var hash = 0xcbf29ce484222325;
  for (final u in input.codeUnits) {
    hash ^= u;
    hash = (hash * 0x100000001b3) & mask;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}
