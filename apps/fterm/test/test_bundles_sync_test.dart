@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../../tool/generate_test_bundles.dart';

String _findMonorepoRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final pubspec = File('${dir.path}${Platform.pathSeparator}pubspec.yaml');
    if (pubspec.existsSync() &&
        pubspec.readAsStringSync().contains('name: termui_monorepo')) {
      return dir.path;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) throw StateError('Repo root not found');
    dir = parent;
  }
}

void main() {
  test('apps/fterm test_bundles are up to date and cover every test once', () {
    final root = _findMonorepoRoot();
    final check = generateTestBundles(repoRoot: root, checkOnly: true);
    expect(check.isUpToDate, isTrue, reason: '${check.changedOrStaleFiles}');
    expect(
      auditTestBundleCoverage(
        repoRoot: root,
        config: kBundledFlutterPackages.single,
      ),
      isEmpty,
    );
  });

  test('generateTestBundles normalizes Windows CRLF line endings', () {
    final sandbox = Directory.systemTemp.createTempSync('fterm_bundles_crlf_');
    addTearDown(() => sandbox.deleteSync(recursive: true));
    final testFile = File('${sandbox.path}/apps/fterm/test/sample_test.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync("@TestOn('vm')\r\nlibrary;\r\nvoid main() {}\r\n");
    expect(testFile.existsSync(), isTrue);
    generateTestBundles(repoRoot: sandbox.path);
    final bundlesDir = Directory('${sandbox.path}/apps/fterm/test_bundles');
    for (final file in bundlesDir.listSync().whereType<File>()) {
      file.writeAsStringSync(file.readAsStringSync().replaceAll('\n', '\r\n'));
    }
    expect(
      generateTestBundles(repoRoot: sandbox.path, checkOnly: true).isUpToDate,
      isTrue,
    );
  });
}
