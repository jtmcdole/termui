// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:native_toolchain_cmake/native_toolchain_cmake.dart';

/// Shared library target name built by `CMakeLists.txt`.
const String termuiSoloudLibraryName = 'termui_soloud';

/// Package-relative asset name matching `@Native` bindings in `soloud_cli.dart`.
const String termuiSoloudAssetName = 'src/soloud_cli.dart';

const Set<String> _nativeDependencyExtensions = {
  '.c',
  '.cc',
  '.cpp',
  '.h',
  '.hpp',
  '.m',
  '.mm',
  '.cmake',
};

/// Callback signature used to invoke CMake during the build hook.
typedef NativeBuildRunner =
    Future<void> Function(
      BuildInput input,
      BuildOutputBuilder output,
      Logger logger,
    );

bool _isNativeDependencyFile(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('/cmakelists.txt') || lower.endsWith(r'\cmakelists.txt')) {
    return true;
  }
  for (final ext in _nativeDependencyExtensions) {
    if (lower.endsWith(ext)) return true;
  }
  return false;
}

/// Collects `CMakeLists.txt` and native C/C++/CMake source files under `src/`
/// for accurate incremental build hook invalidation.
List<Uri> collectNativeDependencies(Uri packageRoot) {
  final deps = <Uri>[];
  final rootCmake = File.fromUri(packageRoot.resolve('CMakeLists.txt'));
  if (rootCmake.existsSync()) {
    deps.add(rootCmake.uri);
  }
  final srcDir = Directory.fromUri(packageRoot.resolve('src/'));
  if (srcDir.existsSync()) {
    for (final entity in srcDir.listSync(recursive: true)) {
      if (entity is File && _isNativeDependencyFile(entity.path)) {
        deps.add(entity.uri);
      }
    }
  }
  deps.sort((a, b) => a.toString().compareTo(b.toString()));
  return deps;
}

/// Removes a cached `CMakeCache.txt` and `CMakeFiles/` directory when the
/// build cache was generated from a different package root path.
void cleanStaleCmakeCache(Uri packageRoot, Uri outputDirectory) {
  final cmakeCacheFile = File.fromUri(
    outputDirectory.resolve('CMakeCache.txt'),
  );
  if (!cmakeCacheFile.existsSync()) return;

  final expectedHome = packageRoot.toFilePath().replaceAll(
    RegExp(r'[\\/]+$'),
    '',
  );
  final match = RegExp(
    r'^CMAKE_HOME_DIRECTORY:INTERNAL=(.+)$',
    multiLine: true,
  ).firstMatch(cmakeCacheFile.readAsStringSync());
  if (match == null) return;

  final cachedHome = match.group(1)!.trim().replaceAll(RegExp(r'[\\/]+$'), '');
  if (cachedHome == expectedHome) return;

  cmakeCacheFile.deleteSync();
  for (final dirName in const ['CMakeFiles', '_deps', 'xiph_include']) {
    final dir = Directory.fromUri(outputDirectory.resolve(dirName));
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  }
}

Uri _resolveBuiltLibrary(Uri outputDirectory, OS targetOS) {
  final fileName = targetOS.dylibFileName(termuiSoloudLibraryName);
  for (final prefix in const [
    '',
    'Release/',
    'RelWithDebInfo/',
    'MinSizeRel/',
    'Debug/',
  ]) {
    final candidate = outputDirectory.resolve('$prefix$fileName');
    if (File.fromUri(candidate).existsSync()) return candidate;
  }

  throw StateError(
    'Expected built library $fileName in ${outputDirectory.toFilePath()} '
    '(or multi-config subdirectory).',
  );
}

/// Builds the CMake `-D` definitions map for `termui_soloud`.
///
/// Enables `ccache` as the C/C++ compiler launcher on POSIX hosts when
/// [hasCcache] is `true` and `CCACHE_DISABLE` is not `'1'`, because
/// `hooks_runner` strips `CMAKE_*` environment variables while forwarding
/// `CCACHE_*`.
Map<String, String?> buildCmakeDefines({
  required bool isWindows,
  required bool hasCcache,
  Map<String, String>? environment,
}) {
  final env = environment ?? Platform.environment;
  final disableCcache = env['CCACHE_DISABLE'] == '1';
  return {
    'CMAKE_POLICY_VERSION_MINIMUM': '3.5',
    'CMAKE_POLICY_DEFAULT_CMP0063': 'NEW',
    'CMAKE_POLICY_DEFAULT_CMP0077': 'NEW',
    if (!isWindows && hasCcache && !disableCcache) ...const {
      'CMAKE_C_COMPILER_LAUNCHER': 'ccache',
      'CMAKE_CXX_COMPILER_LAUNCHER': 'ccache',
    },
  };
}

bool _detectCcache() {
  if (Platform.isWindows) return false;
  try {
    final result = Process.runSync('ccache', const ['--version']);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

Future<void> _defaultRunCmake(
  BuildInput input,
  BuildOutputBuilder output,
  Logger logger,
) async {
  // native_toolchain_cmake 0.3.x delegates run() directly to runStandalone()
  // without auto-registering assets on `output`, so asset registration and
  // routing remain exclusively controlled below.
  final builder = CMakeBuilder.create(
    name: termuiSoloudLibraryName,
    sourceDir: input.packageRoot,
    targets: const [termuiSoloudLibraryName],
    defines: buildCmakeDefines(
      isWindows: Platform.isWindows,
      hasCcache: _detectCcache(),
    ),
    parallelUseAllProcessors: true,
  );
  await builder.run(input: input, output: output, logger: logger);
}

/// Executes the `termui_audio` native build hook.
///
/// Short-circuits when `hooks.user_defines.termui_audio.skip_native_build` is
/// `true` or when [BuildInput.config] does not request code assets (such as
/// Web builds). Otherwise builds a single `termui_soloud` shared library with
/// statically linked Xiph codecs and registers strictly one [CodeAsset].
Future<void> runTermuiAudioBuild(
  BuildInput input,
  BuildOutputBuilder output, {
  NativeBuildRunner runCmake = _defaultRunCmake,
  Logger? logger,
}) async {
  final skipBuild = input.userDefines['skip_native_build'];
  if (skipBuild is! bool?) {
    throw const FormatException(
      'hooks.user_defines.termui_audio.skip_native_build must be a boolean.',
    );
  }
  if (skipBuild == true) return;

  if (!input.config.buildCodeAssets) return;

  cleanStaleCmakeCache(input.packageRoot, input.outputDirectory);

  final effectiveLogger =
      logger ??
      (Logger(termuiSoloudLibraryName)
        ..onRecord.listen((record) {
          // ignore: avoid_print
          print('${record.level.name}: ${record.time}: ${record.message}');
        }));

  await runCmake(input, output, effectiveLogger);

  final targetOS = input.config.code.targetOS;
  final dylibPath = _resolveBuiltLibrary(input.outputDirectory, targetOS);

  final AssetRouting routing = input.config.linkingEnabled
      ? ToLinkHook(input.packageName)
      : const ToAppBundle();

  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: termuiSoloudAssetName,
      linkMode: DynamicLoadingBundled(),
      file: dylibPath,
    ),
    routing: routing,
  );

  output.dependencies.addAll(collectNativeDependencies(input.packageRoot));
}

/// Entry point for Dart's native asset build hook.
Future<void> main(List<String> args) =>
    build(args, (input, output) => runTermuiAudioBuild(input, output));
