// ignore_for_file: depend_on_referenced_packages
import 'dart:io';
import 'package:logging/logging.dart';
import 'package:hooks/hooks.dart';
import 'package:code_assets/code_assets.dart';
import 'package:native_toolchain_cmake/native_toolchain_cmake.dart';

/// Runs an external command and returns its process result.
typedef ProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

final RegExp _neededXiphRe = RegExp(
  r'\(NEEDED\).*\[(lib(?:FLAC|ogg|opus|vorbis|vorbisfile)\.so(?:\.[^\]]+)?)\]',
);

final RegExp _cmakeCacheXiphRe = RegExp(
  r'^(?:OGG|OPUS|VORBIS|VORBISFILE|FLAC)_LIBRARY(?::[^=]*)?=(.+)$',
  multiLine: true,
);

List<String> _extractNeededXiphSonames(String readelfOutput) => [
  for (final match in _neededXiphRe.allMatches(readelfOutput)) ?match.group(1),
];

Set<String> _readXiphCacheSearchDirs(Uri outputDirectory) {
  final cacheFile = File.fromUri(outputDirectory.resolve('CMakeCache.txt'));
  if (!cacheFile.existsSync()) return const {};

  final dirs = <String>{};
  for (final match in _cmakeCacheXiphRe.allMatches(
    cacheFile.readAsStringSync(),
  )) {
    final value = match.group(1)?.trim() ?? '';
    if (value.isEmpty || value.endsWith('-NOTFOUND')) continue;
    final libFile = File(value);
    dirs.add(libFile.parent.path);
    if (libFile.existsSync()) {
      dirs.add(File(libFile.resolveSymbolicLinksSync()).parent.path);
    }
  }
  return dirs;
}

File? _findSonameInDirs(String soname, Iterable<String> dirs) {
  for (final dir in dirs) {
    final candidate = File('$dir${Platform.pathSeparator}$soname');
    if (candidate.existsSync()) return candidate;
  }
  return null;
}

/// Copies and registers exact `DT_NEEDED` system Xiph SONAMEs for non-`x64`
/// Linux builds by inspecting `libsoloud_cli.so` with `readelf -d` and
/// resolving library directories from `CMakeCache.txt`.
Future<void> stageNonX64LinuxXiphAssets({
  required String packageName,
  required Uri outputDirectory,
  required Uri soloudCliPath,
  required BuildOutputBuilder output,
  AssetRouting routing = const ToAppBundle(),
  ProcessRunner runProcess = Process.run,
  Logger? logger,
}) async {
  final ProcessResult readelf;
  try {
    readelf = await runProcess('readelf', ['-d', soloudCliPath.toFilePath()]);
  } on ProcessException catch (error) {
    logger?.warning(
      'Skipping non-x64 Xiph .so staging because readelf failed: $error',
    );
    return;
  }
  if (readelf.exitCode != 0) {
    logger?.warning(
      'Skipping non-x64 Xiph .so staging: readelf exited ${readelf.exitCode}',
    );
    return;
  }

  final neededSonames = {..._extractNeededXiphSonames('${readelf.stdout}')};
  if (neededSonames.isEmpty) return;

  final searchDirs = _readXiphCacheSearchDirs(outputDirectory);
  for (final soname in neededSonames) {
    final source = _findSonameInDirs(soname, searchDirs);
    if (source == null) {
      logger?.warning(
        'Could not locate DT_NEEDED Xiph library $soname in CMakeCache dirs',
      );
      continue;
    }
    final destUri = outputDirectory.resolve(soname);
    final destFile = File.fromUri(destUri);
    if (source.path != destFile.path) {
      if (FileSystemEntity.typeSync(destFile.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        destFile.deleteSync();
      }
      source.copySync(destFile.path);
    }
    output.assets.code.add(
      CodeAsset(
        package: packageName,
        name: 'src/$soname',
        linkMode: DynamicLoadingBundled(),
        file: destUri,
      ),
      routing: routing,
    );
  }
}

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    final cmakeCacheFile = File.fromUri(
      input.outputDirectory.resolve('CMakeCache.txt'),
    );
    if (cmakeCacheFile.existsSync()) {
      final expectedHome = input.packageRoot.toFilePath().replaceAll(
        RegExp(r'[\\/]+$'),
        '',
      );
      final cacheContents = cmakeCacheFile.readAsStringSync();
      final match = RegExp(
        r'^CMAKE_HOME_DIRECTORY:INTERNAL=(.+)$',
        multiLine: true,
      ).firstMatch(cacheContents);
      if (match != null) {
        final cachedHome = match
            .group(1)!
            .trim()
            .replaceAll(RegExp(r'[\\/]+$'), '');
        if (cachedHome != expectedHome) {
          cmakeCacheFile.deleteSync();
          final cmakeFilesDir = Directory.fromUri(
            input.outputDirectory.resolve('CMakeFiles'),
          );
          if (cmakeFilesDir.existsSync()) {
            cmakeFilesDir.deleteSync(recursive: true);
          }
        }
      }
    }

    final builder = CMakeBuilder.create(
      name: 'soloud_cli',
      sourceDir: input.packageRoot,
      defines: {'CMAKE_POLICY_VERSION_MINIMUM': '3.5'},
      parallelUseAllProcessors: true,
    );

    final logger = Logger('soloud_cli')
      ..onRecord.listen((record) {
        print('${record.level.name}: ${record.time}: ${record.message}');
      });

    await builder.run(input: input, output: output, logger: logger);

    final targetOS = input.config.code.targetOS;
    final fileName = targetOS.dylibFileName('soloud_cli');

    var dllPath = input.outputDirectory.resolve(fileName);
    if (!File.fromUri(dllPath).existsSync()) {
      dllPath = input.outputDirectory.resolve('Release/$fileName');
    }

    final AssetRouting routing = input.config.linkingEnabled
        ? ToLinkHook(input.packageName)
        : const ToAppBundle();

    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'src/soloud_cli.dart',
        linkMode: DynamicLoadingBundled(),
        file: dllPath,
      ),
      routing: routing,
    );

    // If target OS is Windows, also register the dependent DLLs as code assets
    if (targetOS == OS.windows) {
      final xiphDlls = [
        'ogg.dll',
        'opus.dll',
        'vorbis.dll',
        'vorbisfile.dll',
        'FLAC.dll',
      ];
      for (final dll in xiphDlls) {
        var dllUri = input.outputDirectory.resolve(dll);
        if (!File.fromUri(dllUri).existsSync()) {
          dllUri = input.outputDirectory.resolve('Release/$dll');
        }
        if (File.fromUri(dllUri).existsSync()) {
          output.assets.code.add(
            CodeAsset(
              package: input.packageName,
              name: 'src/$dll',
              linkMode: DynamicLoadingBundled(),
              file: dllUri,
            ),
            routing: routing,
          );
        }
      }
    }

    // If target OS is Linux, also register the dependent SOs as code assets
    if (targetOS == OS.linux) {
      if (input.config.code.targetArchitecture == Architecture.x64) {
        final xiphSos = [
          'libogg.so',
          'libogg.so.0',
          'libogg.so.0.8.5',
          'libopus.so',
          'libopus.so.0',
          'libopus.so.0.10.1',
          'libvorbis.so',
          'libvorbis.so.0.4.9',
          'libvorbisfile.so',
          'libvorbisfile.so.3.3.8',
          'libFLAC.so',
          'libFLAC.so.14',
          'libFLAC.so.14.0.0',
        ];
        for (final so in xiphSos) {
          var soUri = input.outputDirectory.resolve(so);
          if (!File.fromUri(soUri).existsSync()) {
            soUri = input.outputDirectory.resolve('Release/$so');
          }
          if (File.fromUri(soUri).existsSync()) {
            output.assets.code.add(
              CodeAsset(
                package: input.packageName,
                name: 'src/$so',
                linkMode: DynamicLoadingBundled(),
                file: soUri,
              ),
              routing: routing,
            );
          }
        }
      } else {
        await stageNonX64LinuxXiphAssets(
          packageName: input.packageName,
          outputDirectory: input.outputDirectory,
          soloudCliPath: dllPath,
          output: output,
          routing: routing,
          logger: logger,
        );
      }
    }
  });
}
