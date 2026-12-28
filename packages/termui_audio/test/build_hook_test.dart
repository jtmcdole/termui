import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import '../hook/build.dart';

BuildInput _buildInput({
  required Directory packageRoot,
  required Directory outputDirShared,
  bool buildCodeAssets = true,
  bool linkingEnabled = false,
  OS targetOS = OS.linux,
  Architecture targetArchitecture = Architecture.x64,
  Map<String, Object?>? userDefines,
}) {
  final builder = BuildInputBuilder()
    ..setupShared(
      packageRoot: packageRoot.uri,
      packageName: 'termui_audio',
      outputDirectoryShared: outputDirShared.uri,
      outputFile: outputDirShared.uri.resolve('build_output.json'),
      userDefines: userDefines == null
          ? null
          : PackageUserDefines(
              workspacePubspec: PackageUserDefinesSource(
                defines: userDefines,
                basePath: packageRoot.uri.resolve('pubspec.yaml'),
              ),
            ),
    )
    ..setupBuildInput()
    ..config.setupBuild(linkingEnabled: linkingEnabled);

  if (buildCodeAssets) {
    builder.addExtension(
      CodeAssetExtension(
        targetOS: targetOS,
        targetArchitecture: targetArchitecture,
        linkModePreference: LinkModePreference.dynamic,
        macOS: targetOS == OS.macOS
            ? MacOSCodeConfig(deploymentVersion: AppleVersion(12))
            : null,
      ),
    );
  }

  return builder.build();
}

void main() {
  group('termui_audio build hook', () {
    test('buildCmakeDefines enables ccache on POSIX when available', () {
      final enabled = buildCmakeDefines(
        isWindows: false,
        hasCcache: true,
        environment: const {},
      );
      expect(enabled['CMAKE_C_COMPILER_LAUNCHER'], 'ccache');
      expect(enabled['CMAKE_CXX_COMPILER_LAUNCHER'], 'ccache');

      final disabled = buildCmakeDefines(
        isWindows: false,
        hasCcache: true,
        environment: const {'CCACHE_DISABLE': '1'},
      );
      expect(disabled.containsKey('CMAKE_C_COMPILER_LAUNCHER'), isFalse);

      final windows = buildCmakeDefines(
        isWindows: true,
        hasCcache: true,
        environment: const {},
      );
      expect(windows.containsKey('CMAKE_C_COMPILER_LAUNCHER'), isFalse);
    });

    late Directory tempDir;
    late Directory packageRoot;
    late Directory sharedDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('termui_audio_build_hook_');
      packageRoot = Directory.fromUri(tempDir.uri.resolve('pkg/'))
        ..createSync(recursive: true);
      sharedDir = Directory.fromUri(tempDir.uri.resolve('shared/'))
        ..createSync(recursive: true);
      File.fromUri(
        packageRoot.uri.resolve('CMakeLists.txt'),
      ).writeAsStringSync('cmake_minimum_required(VERSION 3.16)\n');
      File.fromUri(packageRoot.uri.resolve('src/bindings.cpp'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('// native stub\n');
      File.fromUri(
        packageRoot.uri.resolve('src/apple_helper.mm'),
      ).writeAsStringSync('// objc++ stub\n');
      File.fromUri(
        packageRoot.uri.resolve('src/notes.md'),
      ).writeAsStringSync('# ignored non-native file\n');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test(
      'short-circuits without invoking CMake when skip_native_build is true',
      () async {
        final input = _buildInput(
          packageRoot: packageRoot,
          outputDirShared: sharedDir,
          userDefines: const {'skip_native_build': true},
        );
        final output = BuildOutputBuilder();
        var cmakeInvoked = false;

        await runTermuiAudioBuild(
          input,
          output,
          runCmake: (_, _, _) async {
            cmakeInvoked = true;
          },
          logger: Logger.detached('test_skip'),
        );

        expect(cmakeInvoked, isFalse);
        expect(output.build().assets.code, isEmpty);
      },
    );

    test(
      'throws FormatException when skip_native_build is not a boolean',
      () async {
        final input = _buildInput(
          packageRoot: packageRoot,
          outputDirShared: sharedDir,
          userDefines: const {'skip_native_build': 'yes'},
        );
        final output = BuildOutputBuilder();

        await expectLater(
          () => runTermuiAudioBuild(
            input,
            output,
            runCmake: (_, _, _) async {},
            logger: Logger.detached('test_bad_define'),
          ),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'short-circuits cleanly when buildCodeAssets is false (e.g. Web target)',
      () async {
        final input = _buildInput(
          packageRoot: packageRoot,
          outputDirShared: sharedDir,
          buildCodeAssets: false,
        );
        final output = BuildOutputBuilder();
        var cmakeInvoked = false;

        await runTermuiAudioBuild(
          input,
          output,
          runCmake: (_, _, _) async {
            cmakeInvoked = true;
          },
          logger: Logger.detached('test_web'),
        );

        expect(cmakeInvoked, isFalse);
        expect(output.build().assets.code, isEmpty);
      },
    );

    test(
      'emits strictly one termui_soloud CodeAsset routed ToAppBundle when linking is disabled',
      () async {
        final input = _buildInput(
          packageRoot: packageRoot,
          outputDirShared: sharedDir,
          linkingEnabled: false,
          targetOS: OS.linux,
        );
        final output = BuildOutputBuilder();

        await runTermuiAudioBuild(
          input,
          output,
          runCmake: (inVal, _, _) async {
            final dylib = File.fromUri(
              inVal.outputDirectory.resolve('libtermui_soloud.so'),
            );
            dylib.parent.createSync(recursive: true);
            dylib.writeAsBytesSync(const [0x7f, 0x45, 0x4c, 0x46]);
          },
          logger: Logger.detached('test_debug'),
        );

        final built = output.build();
        expect(built.assets.code, hasLength(1));
        final asset = built.assets.code.single;
        expect(asset.id, equals('package:termui_audio/src/soloud_cli.dart'));
        expect(asset.linkMode, equals(DynamicLoadingBundled()));
        expect(asset.file?.pathSegments.last, equals('libtermui_soloud.so'));
        expect(built.assets.encodedAssetsForLinking, isEmpty);
        expect(
          built.dependencies,
          containsAll([
            packageRoot.uri.resolve('CMakeLists.txt'),
            packageRoot.uri.resolve('src/bindings.cpp'),
            packageRoot.uri.resolve('src/apple_helper.mm'),
          ]),
        );
        expect(
          built.dependencies,
          isNot(contains(packageRoot.uri.resolve('src/notes.md'))),
        );
      },
    );

    test(
      'routes single termui_soloud CodeAsset to ToLinkHook when linking is enabled and supports Release/ output dir',
      () async {
        final input = _buildInput(
          packageRoot: packageRoot,
          outputDirShared: sharedDir,
          linkingEnabled: true,
          targetOS: OS.windows,
        );
        final output = BuildOutputBuilder();

        await runTermuiAudioBuild(
          input,
          output,
          runCmake: (inVal, _, _) async {
            final dll = File.fromUri(
              inVal.outputDirectory.resolve('Release/termui_soloud.dll'),
            );
            dll.parent.createSync(recursive: true);
            dll.writeAsBytesSync(const [0x4d, 0x5a]);
          },
          logger: Logger.detached('test_release'),
        );

        final built = output.build();
        expect(built.assets.code, isEmpty);
        final linked =
            built.assets.encodedAssetsForLinking['termui_audio'] ??
            const <EncodedAsset>[];
        expect(linked, hasLength(1));
        final asset = linked.single.asCodeAsset;
        expect(asset.id, equals('package:termui_audio/src/soloud_cli.dart'));
        expect(asset.file?.pathSegments.last, equals('termui_soloud.dll'));
      },
    );

    test(
      'throws StateError when CMake does not produce termui_soloud',
      () async {
        final input = _buildInput(
          packageRoot: packageRoot,
          outputDirShared: sharedDir,
        );
        final output = BuildOutputBuilder();

        await expectLater(
          () => runTermuiAudioBuild(
            input,
            output,
            runCmake: (_, _, _) async {},
            logger: Logger.detached('test_missing'),
          ),
          throwsStateError,
        );
      },
    );

    test(
      'resolves built library from multi-config subdirectories (RelWithDebInfo and Debug)',
      () async {
        for (final configDir in const ['RelWithDebInfo', 'Debug']) {
          final cfgShared = Directory.fromUri(
            tempDir.uri.resolve('shared_$configDir/'),
          )..createSync(recursive: true);
          final input = _buildInput(
            packageRoot: packageRoot,
            outputDirShared: cfgShared,
            linkingEnabled: false,
            targetOS: OS.windows,
          );
          final output = BuildOutputBuilder();

          await runTermuiAudioBuild(
            input,
            output,
            runCmake: (inVal, _, _) async {
              final dll = File.fromUri(
                inVal.outputDirectory.resolve('$configDir/termui_soloud.dll'),
              );
              dll.parent.createSync(recursive: true);
              dll.writeAsBytesSync(const [0x4d, 0x5a]);
            },
            logger: Logger.detached('test_$configDir'),
          );

          final built = output.build();
          expect(built.assets.code, hasLength(1));
          expect(
            built.assets.code.single.file?.path,
            endsWith('/$configDir/termui_soloud.dll'),
          );
        }
      },
    );

    test(
      'cleanStaleCmakeCache deletes CMakeCache.txt, CMakeFiles, _deps, and xiph_include when source root changed',
      () {
        final outDir = Directory.fromUri(tempDir.uri.resolve('out/'))
          ..createSync();
        final cacheFile = File.fromUri(outDir.uri.resolve('CMakeCache.txt'))
          ..writeAsStringSync(
            'CMAKE_HOME_DIRECTORY:INTERNAL=/old/checkout/termui_audio\n',
          );
        final cmakeFiles = Directory.fromUri(outDir.uri.resolve('CMakeFiles/'))
          ..createSync();
        final depsDir = Directory.fromUri(outDir.uri.resolve('_deps/ogg-src/'))
          ..createSync(recursive: true);
        final xiphIncludeDir = Directory.fromUri(
          outDir.uri.resolve('xiph_include/opus/'),
        )..createSync(recursive: true);

        cleanStaleCmakeCache(packageRoot.uri, outDir.uri);

        expect(cacheFile.existsSync(), isFalse);
        expect(cmakeFiles.existsSync(), isFalse);
        expect(depsDir.parent.existsSync(), isFalse);
        expect(xiphIncludeDir.parent.existsSync(), isFalse);
      },
    );
  });
}
