// GENERATED FILE — DO NOT EDIT BY HAND.
// Regenerate with: dart run tool/generate_test_bundles.dart

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Anchors [LocalFileComparator] to `test/` when running shards under
/// `test_bundles/` so `matchesGoldenFile('goldens/...')` resolves identically
/// to single-file runs under `test/`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final current = goldenFileComparator;
  if (current is LocalFileComparator &&
      current.basedir.path.endsWith('/test_bundles/')) {
    goldenFileComparator = LocalFileComparator(
      current.basedir.resolve('../test/_bundle_golden_anchor.dart'),
    );
  }
  await testMain();
}
