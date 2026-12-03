import 'dart:io';

import 'package:path/path.dart' as p;

/// Walks upward from [Directory.current] to locate the monorepo root containing
/// `.github/workflows/release-fterm.yml`.
String findRepoRoot() {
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
