import 'dart:convert';
import 'dart:io';

import 'package:checks/checks.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final RegExp _linuxArm64MatrixRe = RegExp(
  r'^\s*-\s+target:\s+linux-arm64\s*$\n'
  r'^\s+os:\s+ubuntu-24\.04-arm\s*$\n'
  r'^\s+archive_ext:\s+tar\.gz\s*$\n'
  r'^\s+build_desktop:\s+true\s*$',
  multiLine: true,
);

final RegExp _yamlRunBlockHeaderRe = RegExp(
  r'^([ \t]*(?:-\s+)?)run:\s*\|[-+]?\s*$',
);

String _findRepoRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final workflow = File(
      p.join(dir.path, '.github', 'workflows', 'release-fterm.yml'),
    );
    if (workflow.existsSync()) return dir.path;
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'Unable to locate repository root from ${Directory.current.path}',
      );
    }
    dir = parent;
  }
}

bool _hasCommand(String executable, List<String> probeArgs) {
  try {
    final result = Process.runSync(executable, probeArgs);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

List<String> _extractYamlRunBlocks(String yaml) {
  final lines = yaml.replaceAll('\r\n', '\n').split('\n');
  final blocks = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final match = _yamlRunBlockHeaderRe.firstMatch(lines[i]);
    if (match == null) continue;
    final runIndent = match.group(1)!.length;
    final buf = StringBuffer();
    for (var j = i + 1; j < lines.length; j++) {
      final line = lines[j];
      if (line.trim().isEmpty) {
        buf.writeln();
        continue;
      }
      final indent = line.length - line.trimLeft().length;
      if (indent <= runIndent) break;
      buf.writeln(line);
      i = j;
    }
    blocks.add(buf.toString());
  }
  return blocks;
}

Future<void> _runChecked(
  String executable,
  List<String> args, {
  String? workingDirectory,
}) async {
  final result = await Process.run(
    executable,
    args,
    workingDirectory: workingDirectory,
  );
  check(
    result.exitCode,
    because: '$executable ${args.join(' ')} stderr: ${result.stderr}',
  ).equals(0);
}

Future<({Directory repoDir, String commitHash})> _buildMockFlutterGitRepo(
  Directory sandbox,
) async {
  final repoDir = await Directory(
    p.join(sandbox.path, 'mock_flutter_repo'),
  ).create(recursive: true);

  await _runChecked('git', const ['init'], workingDirectory: repoDir.path);
  await _runChecked('git', const [
    'config',
    'user.email',
    'test@example.com',
  ], workingDirectory: repoDir.path);
  await _runChecked('git', const [
    'config',
    'user.name',
    'Test User',
  ], workingDirectory: repoDir.path);

  final flutterBin = File(p.join(repoDir.path, 'bin', 'flutter'));
  await flutterBin.parent.create(recursive: true);
  await flutterBin.writeAsString(r'''#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd -P)"
printf '%s\n' "$*" >> "${ROOT_DIR}/invocations.log"
if [ "${1:-}" = "--version" ]; then
  echo "Flutter 3.50.1 • channel stable"
fi
''');
  await _runChecked('chmod', ['+x', flutterBin.path]);

  await _runChecked('git', const [
    'add',
    'bin/flutter',
  ], workingDirectory: repoDir.path);
  await _runChecked('git', const [
    'commit',
    '-m',
    'Mock Flutter 3.50.1',
  ], workingDirectory: repoDir.path);
  await _runChecked('git', const [
    'tag',
    '3.50.1',
  ], workingDirectory: repoDir.path);

  final revParse = await Process.run('git', const [
    'rev-parse',
    'HEAD',
  ], workingDirectory: repoDir.path);
  check(revParse.exitCode, because: 'stderr: ${revParse.stderr}').equals(0);
  final commitHash = (revParse.stdout as String).trim();
  check(commitHash.length).equals(40);
  return (repoDir: repoDir, commitHash: commitHash);
}

void _assertNoExpressionInterpolationInRunBlocks(String yaml) {
  final runBlocks = _extractYamlRunBlocks(yaml);
  check(runBlocks.isNotEmpty).isTrue();
  for (final block in runBlocks) {
    check(
      block,
      because: 'run block must pass expressions via step-level env:',
    ).not((it) => it.contains(r'${{'));
  }
}

Future<void> _verifyInstallerEndToEnd(File installerScript) async {
  check(installerScript.existsSync()).isTrue();
  if (Platform.isWindows) {
    markTestSkipped('POSIX bash installer test runs on Linux/macOS.');
    return;
  }
  if (!_hasCommand('git', const ['--version']) ||
      !_hasCommand('curl', const ['--version']) ||
      !_hasCommand('python3', const ['--version'])) {
    markTestSkipped('Requires git, curl, and python3 on PATH.');
    return;
  }

  // --help exits 0 and prints usage.
  final helpResult = await Process.run('bash', [
    installerScript.path,
    '--help',
  ]);
  check(helpResult.exitCode).equals(0);
  check(helpResult.stdout as String).contains('Usage:');

  final sandbox = await Directory.systemTemp.createTemp(
    'flutter_arm64_install_test_',
  );
  addTearDown(() => sandbox.delete(recursive: true));

  final (:repoDir, :commitHash) = await _buildMockFlutterGitRepo(sandbox);
  final repoUrl = Uri.directory(repoDir.path).toString();

  String manifestBody({String version = '3.50.1', String? hash}) {
    final releaseHash = hash ?? commitHash;
    return jsonEncode(<String, Object?>{
      'base_url': '',
      'current_release': <String, Object?>{'stable': releaseHash},
      'releases': <Object?>[
        <String, Object?>{
          'hash': releaseHash,
          'channel': 'stable',
          'version': version,
          'dart_sdk_version': '3.14.0',
          'dart_sdk_arch': 'x64',
        },
      ],
    });
  }

  var currentManifest = manifestBody();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((req) async {
    if (req.uri.path == '/releases/releases_linux.json') {
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(currentManifest);
    } else {
      req.response.statusCode = HttpStatus.notFound;
    }
    await req.response.close();
  });

  final baseUrl = 'http://127.0.0.1:${server.port}/releases';

  // 1. --resolve-only emits validated stable version and commit hash.
  final resolveResult = await Process.run('bash', [
    installerScript.path,
    '--resolve-only',
    '--releases-base-url',
    baseUrl,
  ]);
  check(
    resolveResult.exitCode,
    because: 'stderr: ${resolveResult.stderr}',
  ).equals(0);
  final resolvedOut = resolveResult.stdout as String;
  check(resolvedOut).contains('version=3.50.1');
  check(resolvedOut).contains('hash=$commitHash');

  // 2. Rejects invalid version in manifest JSON.
  currentManifest = manifestBody(version: '../evil');
  final badVersionResult = await Process.run('bash', [
    installerScript.path,
    '--resolve-only',
    '--releases-base-url',
    baseUrl,
  ]);
  check(badVersionResult.exitCode).not((it) => it.equals(0));

  // 3. Rejects invalid hash in manifest JSON.
  currentManifest = manifestBody(hash: 'not-a-40-char-sha1');
  final badHashResult = await Process.run('bash', [
    installerScript.path,
    '--resolve-only',
    '--releases-base-url',
    baseUrl,
  ]);
  check(badHashResult.exitCode).not((it) => it.equals(0));

  // 4. Rejects HEAD commit hash mismatch without creating <install-dir>/flutter.
  currentManifest = manifestBody();
  final badHeadInstallDir = Directory(p.join(sandbox.path, 'bad_head'));
  final badHeadResult = await Process.run('bash', [
    installerScript.path,
    '--install-dir',
    badHeadInstallDir.path,
    '--releases-base-url',
    baseUrl,
    '--flutter-repo-url',
    repoUrl,
    '--version',
    '3.50.1',
    '--hash',
    '0' * 40,
  ]);
  check(badHeadResult.exitCode).not((it) => it.equals(0));
  check(
    Directory(p.join(badHeadInstallDir.path, 'flutter')).existsSync(),
  ).isFalse();

  // 5. Full shallow clone installs <install-dir>/flutter on local stable branch
  //    and runs precache --linux without invoking flutter config.
  final installDir = Directory(p.join(sandbox.path, 'sdk_install'));
  final installResult = await Process.run('bash', [
    installerScript.path,
    '--install-dir',
    installDir.path,
    '--releases-base-url',
    baseUrl,
    '--flutter-repo-url',
    repoUrl,
  ]);
  check(
    installResult.exitCode,
    because: 'stderr: ${installResult.stderr}',
  ).equals(0);

  final flutterDir = Directory(p.join(installDir.path, 'flutter'));
  final installedFlutter = File(p.join(flutterDir.path, 'bin', 'flutter'));
  check(installedFlutter.existsSync()).isTrue();

  final branchResult = await Process.run('git', [
    '-C',
    flutterDir.path,
    'symbolic-ref',
    '--short',
    'HEAD',
  ]);
  check(
    branchResult.exitCode,
    because: 'stderr: ${branchResult.stderr}',
  ).equals(0);
  check((branchResult.stdout as String).trim()).equals('stable');

  final logFile = File(p.join(flutterDir.path, 'invocations.log'));
  check(logFile.existsSync()).isTrue();
  final invocations = logFile.readAsStringSync();
  check(invocations).contains('precache --linux');
  check(invocations).not((it) => it.contains('config'));
}

void main() {
  final repoRoot = _findRepoRoot();
  final workflowFile = File(
    p.join(repoRoot, '.github', 'workflows', 'release-fterm.yml'),
  );
  final appsWorkflowFile = File(
    p.join(repoRoot, '.github', 'workflows', 'apps.yml'),
  );
  final setupActionFile = File(
    p.join(
      repoRoot,
      '.github',
      'actions',
      'setup-flutter-linux-arm64',
      'action.yml',
    ),
  );
  final installerScript = File(
    p.join(repoRoot, 'utils', 'install_flutter_linux_arm64.sh'),
  );
  final ftermReadmeFile = File(p.join(repoRoot, 'apps', 'fterm', 'README.md'));
  final ftermLinuxCmakeFile = File(
    p.join(repoRoot, 'apps', 'fterm', 'linux', 'CMakeLists.txt'),
  );
  final audioCmakeFile = File(
    p.join(repoRoot, 'packages', 'termui_audio', 'CMakeLists.txt'),
  );

  group('linux-arm64 release pipeline (#594)', () {
    test(
      'release-fterm.yml enables release-gating linux-arm64 on ubuntu-24.04-arm with dynamic paths, Xiph staging, RPATH/ldd gate, and ELF checks',
      () {
        final yaml = workflowFile.readAsStringSync().replaceAll('\r\n', '\n');

        // Active (uncommented) release-gating linux-arm64 matrix entry.
        check(
          _linuxArm64MatrixRe.hasMatch(yaml),
          because:
              'release-fterm.yml must enable linux-arm64 on ubuntu-24.04-arm with build_desktop: true',
        ).isTrue();
        check(yaml).not((it) => it.contains('continue-on-error'));
        _assertNoExpressionInterpolationInRunBlocks(yaml);

        // Dedicated composite action for linux-arm64 Flutter SDK setup.
        check(yaml).contains('./.github/actions/setup-flutter-linux-arm64');
        check(yaml).contains("matrix.target == 'linux-arm64'");
        check(yaml).contains("matrix.target != 'linux-arm64'");

        // No hardcoded x64 paths in Linux desktop packaging.
        check(yaml).not(
          (it) => it.contains('cache/artifacts/engine/linux-x64/impellerc'),
        );
        check(
          yaml,
        ).not((it) => it.contains('apps/fterm/build/linux/x64/release/bundle'));
        check(yaml).contains(r'cache/artifacts/engine/${TARGET}/impellerc');
        check(
          yaml,
        ).contains(r'apps/fterm/build/linux/${LINUX_ARCH}/release/bundle');

        // g++ + Xiph system dev libraries + TRY_SYSTEM_LIBS_FIRST=1 on linux-arm64.
        check(yaml).contains('g++');
        check(yaml).contains('libogg-dev');
        check(yaml).contains('libopus-dev');
        check(yaml).contains('libvorbis-dev');
        check(yaml).contains('libflac-dev');
        check(yaml).contains('TRY_SYSTEM_LIBS_FIRST=1');

        // Runtime readelf RUNPATH/RPATH + env-scrubbed ldd gate + bundle/lib ELF checks.
        check(yaml).contains('readelf -d');
        check(yaml).contains('env -u LD_LIBRARY_PATH ldd');
        check(yaml).contains('libvorbisfile');
        check(yaml).contains('libvorbisenc');
        check(yaml).contains('matched + 0 == 0');
        check(yaml).contains(r'"${LINUX_BUNDLE}/lib"/*.so');
        check(yaml).contains('file -b');
        check(yaml).contains('aarch64');

        // Release install notes document linux-arm64 and Ubuntu 24.04 / glibc 2.39 floor.
        check(yaml).contains('fterm-linux-arm64.tar.gz');
        check(yaml).contains('glibc 2.39');
        check(yaml).contains('24.04');
      },
    );

    test(
      'setup-flutter-linux-arm64 composite action is pinned, hardened, and keys cache on installer script hash',
      () {
        check(setupActionFile.existsSync()).isTrue();
        final actionYaml = setupActionFile.readAsStringSync();

        // Pinned actions/cache SHA, installer hash in cache key, and env exports.
        check(actionYaml).contains(
          'uses: actions/cache@caa296126883cff596d87d8935842f9db880ef25',
        );
        check(actionYaml).contains('utils/install_flutter_linux_arm64.sh');
        check(
          actionYaml,
        ).contains("hashFiles('utils/install_flutter_linux_arm64.sh')");
        check(actionYaml).contains('flutter-linux-arm64-stable-');
        check(actionYaml).contains('GITHUB_PATH');
        check(actionYaml).contains('FLUTTER_ROOT');

        // Workflow hardening: no direct ${{ ... }} interpolation inside run blocks (LF & CRLF).
        _assertNoExpressionInterpolationInRunBlocks(actionYaml);
        _assertNoExpressionInterpolationInRunBlocks(
          actionYaml.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n'),
        );
      },
    );

    test(
      'apps.yml watches setup-flutter-linux-arm64 and install_flutter_linux_arm64.sh and README documents linux-arm64',
      () {
        final appsYaml = appsWorkflowFile.readAsStringSync();
        check(appsYaml).contains('.github/actions/setup-flutter-linux-arm64/');
        check(appsYaml).contains('utils/install_flutter_linux_arm64.sh');

        final readme = ftermReadmeFile.readAsStringSync();
        check(readme).contains('fterm-linux-arm64.tar.gz');
        check(readme).contains('linux-arm64');
        check(readme).contains('ubuntu-24.04');
        check(readme).contains('glibc 2.39');
      },
    );

    test(
      'termui_audio and fterm Linux CMake configs key on CMAKE_SYSTEM_PROCESSOR and set build/install RPATH',
      () {
        final audioCmake = audioCmakeFile.readAsStringSync();
        check(audioCmake).contains('CMAKE_SYSTEM_PROCESSOR');
        check(audioCmake).contains('find_library');
        check(audioCmake).contains('NO_XIPH_LIBS');
        check(audioCmake).not((it) => it.contains(r'ENV{NO_XIPH_LIBS}'));
        check(
          audioCmake,
        ).not((it) => it.contains(r'ENV{TRY_SYSTEM_LIBS_FIRST}'));

        final ftermCmake = ftermLinuxCmakeFile.readAsStringSync();
        check(ftermCmake).contains(r'set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")');
        check(ftermCmake).contains(r'set(CMAKE_BUILD_RPATH "$ORIGIN")');
      },
    );

    test(
      'install_flutter_linux_arm64.sh resolves stable manifest, verifies git HEAD hash, checks out stable branch, and runs precache --linux without flutter config',
      () => _verifyInstallerEndToEnd(installerScript),
    );
  });
}
