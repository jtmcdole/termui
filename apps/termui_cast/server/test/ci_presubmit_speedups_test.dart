import 'dart:io';

import 'package:checks/checks.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import '../../../../tool/ci_skip_termui_audio_native.dart';
import '../../../../tool/test_kernel_cache.dart';
import 'support/repo_root.dart';

void main() {
  group('ci_skip_termui_audio_native', () {
    test(
      'enables and disables skip_native_build idempotently while preserving pubspec formatting',
      () {
        const original = 'name: termui_monorepo\nversion: 0.0.1\n';
        final enabled = transformPubspecSkipNative(original, enable: true);
        check(enabled).contains(skipBlockBeginMarker);
        check(enabled).contains('skip_native_build: true');
        check(enabled).contains(skipBlockEndMarker);

        final enabledDoc = loadYaml(enabled) as YamlMap;
        final hooks = enabledDoc['hooks'] as YamlMap;
        final userDefines = hooks['user_defines'] as YamlMap;
        final termuiAudio = userDefines['termui_audio'] as YamlMap;
        check(termuiAudio['skip_native_build']).equals(true);

        // Enabling twice does not duplicate the block.
        check(
          transformPubspecSkipNative(enabled, enable: true),
        ).equals(enabled);

        // Disabling restores the original file byte-for-byte.
        check(
          transformPubspecSkipNative(enabled, enable: false),
        ).equals(original);
        check(
          transformPubspecSkipNative(original, enable: false),
        ).equals(original);
      },
    );

    test('preserves CRLF line endings on Windows checkouts', () {
      const crlf = 'name: termui_monorepo\r\nversion: 0.0.1\r\n';
      final enabled = transformPubspecSkipNative(crlf, enable: true);
      check(enabled).contains('\r\n$skipBlockBeginMarker\r\n');
      check(transformPubspecSkipNative(enabled, enable: false)).equals(crlf);
    });
  });

  group('test_kernel_cache', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('test_kernel_cache_');
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    test(
      'compiles once under concurrent callers, executes cleanly, and recompiles when source changes',
      () async {
        final script = File(p.join(sandbox.path, 'echo_v1.dart'))
          ..writeAsStringSync(
            'void main(List<String> args) => print("v1:\${args.join(",")}");\n',
          );
        final cacheDir = p.join(sandbox.path, 'kernels');

        // Launch 3 concurrent compile requests against the same entrypoint.
        final paths = await Future.wait(<Future<String>>[
          compileCachedTestKernel(script.path, cacheDirectoryPath: cacheDir),
          compileCachedTestKernel(script.path, cacheDirectoryPath: cacheDir),
          compileCachedTestKernel(script.path, cacheDirectoryPath: cacheDir),
        ]);
        check(paths.toSet().length).equals(1);
        final dillPath = paths.first;
        check(File(dillPath).existsSync()).isTrue;

        final run1 = await Process.run(Platform.resolvedExecutable, <String>[
          dillPath,
          'hello',
        ]);
        check(run1.exitCode, because: '${run1.stderr}').equals(0);
        check('${run1.stdout}'.trim()).equals('v1:hello');

        // Bump source mtime strictly after dill mtime to trigger rebuild.
        script.writeAsStringSync(
          'void main(List<String> args) => print("v2:\${args.join(",")}");\n',
        );
        script.setLastModifiedSync(
          File(dillPath).lastModifiedSync().add(const Duration(seconds: 2)),
        );

        final rebuilt = await compileCachedTestKernel(
          script.path,
          cacheDirectoryPath: cacheDir,
        );
        final run2 = await Process.run(Platform.resolvedExecutable, <String>[
          rebuilt,
          'world',
        ]);
        check(run2.exitCode, because: '${run2.stderr}').equals(0);
        check('${run2.stdout}'.trim()).equals('v2:world');
      },
    );

    test(
      'invalidates native-asset kernels when native_assets.yaml rotates',
      () async {
        final dotDartTool = Directory(p.join(sandbox.path, '.dart_tool'))
          ..createSync(recursive: true);
        final pkgConfig = File(p.join(dotDartTool.path, 'package_config.json'))
          ..writeAsStringSync('{"configVersion":2,"packages":[]}\n');
        final nativeAssets = File(
          p.join(dotDartTool.path, 'native_assets.yaml'),
        )..writeAsStringSync('{"format-version":[1,0,0],"native-assets":{}}\n');
        final script = File(p.join(sandbox.path, 'native_echo.dart'))
          ..writeAsStringSync('void main() => print("native_ok");\n');
        final cacheDir = p.join(dotDartTool.path, 'test_kernels');

        final first = await compileCachedTestKernel(
          script.path,
          packageConfigPath: pkgConfig.path,
          cacheDirectoryPath: cacheDir,
          includeNativeAssets: true,
        );
        final metaFile = File(first.replaceFirst(RegExp(r'\.dill$'), '.meta'));
        check(metaFile.existsSync()).isTrue;
        final meta1 = metaFile.readAsStringSync();

        // Simulate a new dart test invocation rotating native_assets.yaml.
        nativeAssets.writeAsStringSync(
          '{"format-version":[1,0,0],"native-assets":{"linux_x64":{}}}\n',
        );
        final second = await compileCachedTestKernel(
          script.path,
          packageConfigPath: pkgConfig.path,
          cacheDirectoryPath: cacheDir,
          includeNativeAssets: true,
        );
        check(second).equals(first);
        check(metaFile.readAsStringSync() == meta1).isFalse;

        final run = await Process.run(Platform.resolvedExecutable, <String>[
          second,
        ]);
        check(run.exitCode, because: '${run.stderr}').equals(0);
        check('${run.stdout}'.trim()).equals('native_ok');
      },
    );
  });

  group('PR 1 CI workflow invariants', () {
    final repoRoot = findRepoRoot();

    test(
      'macos.yml defines strictly one macOS runner job with PR cancellation',
      () {
        final raw = File(
          p.join(repoRoot, '.github', 'workflows', 'macos.yml'),
        ).readAsStringSync();
        final doc = loadYaml(raw) as YamlMap;
        final jobs = doc['jobs'] as YamlMap;

        final macosJobs = <String>[];
        for (final entry in jobs.entries) {
          final job = entry.value as YamlMap;
          final runsOn = '${job['runs-on']}';
          if (runsOn.toLowerCase().contains('macos')) {
            macosJobs.add('${entry.key}');
          }
        }
        check(macosJobs).deepEquals(const <String>['macos']);

        final concurrency = doc['concurrency'] as YamlMap;
        check(
          '${concurrency['cancel-in-progress']}',
        ).contains('refs/heads/main');
        check(raw).contains('tool/ci_skip_termui_audio_native.dart --enable');
        check(raw).contains('tool/ci_skip_termui_audio_native.dart --disable');
      },
    );

    test(
      'setup-soloud caches hooks_runner metadata + shared builds and normalizes TMPDIR',
      () {
        final raw = File(
          p.join(repoRoot, '.github', 'actions', 'setup-soloud', 'action.yml'),
        ).readAsStringSync();
        final doc = loadYaml(raw) as YamlMap;
        check(doc).isNotNull();
        check(raw).contains('TMPDIR=');
        check(raw).contains('.dart_tool/hooks_runner/flutter_soloud');
        check(raw).contains('.dart_tool/hooks_runner/shared/flutter_soloud');
        check(raw).contains('.dart_tool/hooks_runner/termui_audio');
        check(raw).contains('.dart_tool/hooks_runner/shared/termui_audio');
        check(raw).contains('.dart_tool/hooks_runner/pty2');
        check(raw).contains('.dart_tool/hooks_runner/shared/pty2');
        check(raw).contains('.dart_tool/hooks_runner/objective_c');
        check(raw).contains('.dart_tool/hooks_runner/shared/objective_c');
      },
    );

    test(
      'apps.yml splits Windows debug runner build, dart.yml skips dead termui_audio in flutter lane, and format_analyze.yml drops redundant steps',
      () {
        final appsRaw = File(
          p.join(repoRoot, '.github', 'workflows', 'apps.yml'),
        ).readAsStringSync();
        check(loadYaml(appsRaw)).isA<YamlMap>();
        check(appsRaw).contains('suite: fterm-windows-build');
        check(appsRaw).contains('ci_skip_termui_audio_native.dart --enable');
        check(appsRaw).contains(r'$env:GITHUB_WORKSPACE');

        final dartRaw = File(
          p.join(repoRoot, '.github', 'workflows', 'dart.yml'),
        ).readAsStringSync();
        check(loadYaml(dartRaw)).isA<YamlMap>();
        check(dartRaw).contains('ci_skip_termui_audio_native.dart --enable');
        check(dartRaw).contains(r'$env:GITHUB_WORKSPACE');

        final fmtRaw = File(
          p.join(repoRoot, '.github', 'workflows', 'format_analyze.yml'),
        ).readAsStringSync();
        check(loadYaml(fmtRaw)).isA<YamlMap>();
        check(fmtRaw.contains('libasound2-dev')).isFalse;
        check(fmtRaw.contains('melos bootstrap')).isFalse;
      },
    );
  });
}
