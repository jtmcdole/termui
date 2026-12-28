import 'dart:convert';
import 'dart:io';

import 'package:checks/checks.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import '../../../../tool/stage_flutter_soloud_prebuilds.dart';
import 'support/repo_root.dart';

Future<void> _createTarGz(Directory sourceDir, File outputArchive) async {
  final result = await Process.run('tar', [
    '-czf',
    outputArchive.path,
    '-C',
    sourceDir.path,
    '.',
  ]);
  check(result.exitCode, because: 'tar failed: ${result.stderr}').equals(0);
}

Future<File> _buildIncludeArchive(Directory sandbox) async {
  final src = Directory(p.join(sandbox.path, 'include_src'))..createSync();
  for (final rel in const [
    'ogg/ogg.h',
    'ogg/config_types.h',
    'vorbis/codec.h',
    'opus/opus.h',
    'FLAC/all.h',
  ]) {
    File(p.join(src.path, rel))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('/* $rel */\n');
  }
  final archive = File(p.join(sandbox.path, 'xiph-include.tar.gz'));
  await _createTarGz(src, archive);
  return archive;
}

Future<File> _buildLinuxPlatformArchive(Directory sandbox) async {
  final src = Directory(p.join(sandbox.path, 'linux_src'))..createSync();
  for (final lib in xiphLibraries) {
    final realFile = File(p.join(src.path, 'lib$lib.so.1.0.0'))
      ..writeAsStringSync('stub-$lib');
    Link(p.join(src.path, 'lib$lib.so')).createSync(p.basename(realFile.path));
  }
  final archive = File(p.join(sandbox.path, 'xiph-linux-x64.tar.gz'));
  await _createTarGz(src, archive);
  return archive;
}

Future<File> _buildVst3IncludeArchive(Directory sandbox) async {
  final src = Directory(p.join(sandbox.path, 'vst3_include_src'))..createSync();
  for (final rel in const [
    'pluginterfaces/vst/ivstaudioprocessor.h',
    'public.sdk/source/vst/hosting/module.h',
  ]) {
    File(p.join(src.path, rel))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('/* $rel */\n');
  }
  final archive = File(p.join(sandbox.path, 'vst3-include.tar.gz'));
  await _createTarGz(src, archive);
  return archive;
}

Future<File> _buildVst3LinuxArchive(Directory sandbox) async {
  final src = Directory(p.join(sandbox.path, 'vst3_linux_src'))..createSync();
  File(p.join(src.path, 'libvst3_hosting.a')).writeAsStringSync('stub-vst3');
  final archive = File(p.join(sandbox.path, 'vst3-linux-x64.tar.gz'));
  await _createTarGz(src, archive);
  return archive;
}

void main() {
  group('stage_flutter_soloud_prebuilds', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('stage_soloud_test_');
    });

    tearDown(() {
      if (sandbox.existsSync()) {
        sandbox.deleteSync(recursive: true);
      }
    });

    test('returns no-op when package_config.json is absent', () async {
      final result = await stageFlutterSoloudPrebuilds(startDirectory: sandbox);
      check(result.packageRoot).isNull;
      check(result.didStage).isFalse;
    });

    test(
      'returns no-op when flutter_soloud is absent from package_config.json',
      () async {
        final configFile = File(
          p.join(sandbox.path, '.dart_tool', 'package_config.json'),
        )..parent.createSync(recursive: true);
        configFile.writeAsStringSync(
          jsonEncode({
            'configVersion': 2,
            'packages': [
              {'name': 'termui', 'rootUri': '../packages/termui'},
            ],
          }),
        );

        final nested = Directory(p.join(sandbox.path, 'a', 'b'))
          ..createSync(recursive: true);
        final result = await stageFlutterSoloudPrebuilds(
          startDirectory: nested,
        );
        check(result.packageRoot).isNull;
        check(result.didStage).isFalse;
      },
    );

    test(
      'downloads via redirect with retry, writes markers, backdates files, skips symlinks, and is idempotent',
      () async {
        final includeArchive = await _buildIncludeArchive(sandbox);
        final platformArchive = await _buildLinuxPlatformArchive(sandbox);
        final pkgRoot = Directory(p.join(sandbox.path, 'flutter_soloud'))
          ..createSync();
        final configFile = File(
          p.join(sandbox.path, '.dart_tool', 'package_config.json'),
        )..parent.createSync(recursive: true);
        configFile.writeAsStringSync(
          jsonEncode({
            'configVersion': 2,
            'packages': [
              {'name': 'flutter_soloud', 'rootUri': pkgRoot.uri.toString()},
            ],
          }),
        );

        var includeHits = 0;
        var platformHits = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((request) async {
          switch (request.uri.path) {
            case '/latest/xiph-include.tar.gz':
              includeHits++;
              if (includeHits == 1) {
                request.response.statusCode = HttpStatus.internalServerError;
                await request.response.close();
                return;
              }
              await request.response.redirect(
                Uri.parse(
                  'http://127.0.0.1:${server.port}/releases/download/v2026.01.01/xiph-include.tar.gz',
                ),
              );
              return;
            case '/releases/download/v2026.01.01/xiph-include.tar.gz':
              request.response.headers.contentType = ContentType.binary;
              await request.response.addStream(includeArchive.openRead());
              await request.response.close();
              return;
            case '/latest/xiph-linux-x64.tar.gz':
              platformHits++;
              await request.response.redirect(
                Uri.parse(
                  'http://127.0.0.1:${server.port}/releases/download/v2026.01.01/xiph-linux-x64.tar.gz',
                ),
              );
              return;
            case '/releases/download/v2026.01.01/xiph-linux-x64.tar.gz':
              request.response.headers.contentType = ContentType.binary;
              await request.response.addStream(platformArchive.openRead());
              await request.response.close();
              return;
            default:
              request.response.statusCode = HttpStatus.notFound;
              await request.response.close();
          }
        });

        final fixedNow = DateTime.utc(2026, 12, 27, 20, 0, 0);
        final expectedMtime = fixedNow.subtract(const Duration(minutes: 2));
        final target = PrebuildTarget(
          subDir: 'linux/x64',
          archiveName: 'xiph-linux-x64.tar.gz',
          isZip: false,
          validator: (dir) => xiphLibraries.every(
            (lib) => File('${dir.path}/lib$lib.so').existsSync(),
          ),
        );

        final first = await stageFlutterSoloudPrebuilds(
          startDirectory: sandbox,
          target: target,
          baseUrl: 'http://127.0.0.1:${server.port}/latest',
          useCurl: false,
          initialRetryDelay: const Duration(milliseconds: 10),
          now: fixedNow,
        );
        check(first.downloadedInclude).isTrue;
        check(first.downloadedPlatform).isTrue;
        check(first.backdatedFiles).isGreaterThan(0);
        check(includeHits).equals(2);
        check(platformHits).equals(1);

        final prebuildRoot = Directory(
          p.join(
            pkgRoot.path,
            '.dart_tool',
            'flutter_soloud',
            'xiph',
            'prebuild',
          ),
        );
        final rootVersionFile = File(
          p.join(prebuildRoot.path, prebuildVersionFileName),
        );
        final includeMarker = File(
          p.join(prebuildRoot.path, 'include', installMarkerFileName),
        );
        final platformMarker = File(
          p.join(prebuildRoot.path, 'linux', 'x64', installMarkerFileName),
        );
        check(rootVersionFile.readAsStringSync().trim()).equals('v2026.01.01');
        check(includeMarker.readAsStringSync().trim()).equals('v2026.01.01');
        check(platformMarker.readAsStringSync().trim()).equals('v2026.01.01');

        for (final entity in prebuildRoot.listSync(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          check(
            entity.lastModifiedSync().toUtc().difference(expectedMtime).abs(),
          ).isLessOrEqual(const Duration(seconds: 2));
        }

        final second = await stageFlutterSoloudPrebuilds(
          startDirectory: sandbox,
          target: target,
          baseUrl: 'http://127.0.0.1:${server.port}/latest',
          useCurl: false,
          initialRetryDelay: const Duration(milliseconds: 10),
        );
        check(second.didStage).isFalse;
        check(second.backdatedFiles).equals(0);
        check(includeHits).equals(2);
        check(platformHits).equals(1);
      },
    );

    test(
      'stages VST3 prebuilds when enable_vst3 is true in pubspec.yaml or env',
      () async {
        final includeArchive = await _buildIncludeArchive(sandbox);
        final platformArchive = await _buildLinuxPlatformArchive(sandbox);
        final vst3IncludeArchive = await _buildVst3IncludeArchive(sandbox);
        final vst3PlatformArchive = await _buildVst3LinuxArchive(sandbox);
        final pkgRoot = Directory(p.join(sandbox.path, 'flutter_soloud'))
          ..createSync();
        File(p.join(sandbox.path, '.dart_tool', 'package_config.json'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(
            jsonEncode({
              'configVersion': 2,
              'packages': [
                {'name': 'flutter_soloud', 'rootUri': pkgRoot.uri.toString()},
              ],
            }),
          );
        File(p.join(sandbox.path, 'pubspec.yaml')).writeAsStringSync('''
name: test_workspace
hooks:
  user_defines:
    flutter_soloud:
      enable_vst3: true
''');

        check(isVst3Enabled(workspaceRoot: sandbox)).isTrue;
        check(
          isVst3Enabled(environment: const {'SOLOUD_ENABLE_VST3': '1'}),
        ).isTrue;
        check(isVst3Enabled(environment: const {})).isFalse;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var vst3IncludeHits = 0;
        var vst3PlatformHits = 0;
        server.listen((request) async {
          final file = switch (request.uri.path) {
            '/latest/xiph-include.tar.gz' => includeArchive,
            '/latest/xiph-linux-x64.tar.gz' => platformArchive,
            '/latest/vst3-include.tar.gz' => () {
              vst3IncludeHits++;
              return vst3IncludeArchive;
            }(),
            '/latest/vst3-linux-x64.tar.gz' => () {
              vst3PlatformHits++;
              return vst3PlatformArchive;
            }(),
            _ => null,
          };
          if (file == null) {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
            return;
          }
          request.response.headers.contentType = ContentType.binary;
          await request.response.addStream(file.openRead());
          await request.response.close();
        });

        final fixedNow = DateTime.utc(2026, 12, 27, 20, 0, 0);
        final expectedMtime = fixedNow.subtract(const Duration(minutes: 2));
        final xiphTarget = PrebuildTarget(
          subDir: 'linux/x64',
          archiveName: 'xiph-linux-x64.tar.gz',
          isZip: false,
          validator: (dir) => xiphLibraries.every(
            (lib) => File('${dir.path}/lib$lib.so').existsSync(),
          ),
        );
        final vst3Target = resolveVst3HostTarget(
          operatingSystem: 'linux',
          archOverride: 'x64',
        )!;

        final first = await stageFlutterSoloudPrebuilds(
          startDirectory: sandbox,
          target: xiphTarget,
          vst3Target: vst3Target,
          baseUrl: 'http://127.0.0.1:${server.port}/latest',
          useCurl: false,
          initialRetryDelay: const Duration(milliseconds: 10),
          now: fixedNow,
        );
        check(first.downloadedVst3Include).isTrue;
        check(first.downloadedVst3Platform).isTrue;
        check(vst3IncludeHits).equals(1);
        check(vst3PlatformHits).equals(1);

        final vst3Root = Directory(
          p.join(
            pkgRoot.path,
            '.dart_tool',
            'flutter_soloud',
            'vst3',
            'prebuild',
          ),
        );
        for (final entity in vst3Root.listSync(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          check(
            entity.lastModifiedSync().toUtc().difference(expectedMtime).abs(),
          ).isLessOrEqual(const Duration(seconds: 2));
        }

        final second = await stageFlutterSoloudPrebuilds(
          startDirectory: sandbox,
          target: xiphTarget,
          vst3Target: vst3Target,
          baseUrl: 'http://127.0.0.1:${server.port}/latest',
          useCurl: false,
          initialRetryDelay: const Duration(milliseconds: 10),
        );
        check(second.didStage).isFalse;
        check(vst3IncludeHits).equals(1);
        check(vst3PlatformHits).equals(1);
      },
    );

    test(
      'CI workflows invoke stage_flutter_soloud_prebuilds after pub get',
      () {
        final repoRoot = findRepoRoot();
        for (final rel in const [
          '.github/workflows/dart.yml',
          '.github/workflows/macos.yml',
          '.github/workflows/apps.yml',
          '.github/workflows/release-fterm.yml',
        ]) {
          final file = File(p.join(repoRoot, rel));
          final content = file.readAsStringSync();
          check(
            content,
            because: '$rel should run stage_flutter_soloud_prebuilds.dart',
          ).contains('dart run tool/stage_flutter_soloud_prebuilds.dart');
          check(loadYaml(content)).isA<YamlMap>();
        }
      },
    );
  });
}
