import 'dart:typed_data';

import 'bundle_file_adapter.dart';

/// Creates a no-op [BundleFileAdapter] stub for unsupported platforms.
BundleFileAdapter createPlatformBundleFileAdapter() =>
    const _StubBundleFileAdapter();

final class _StubBundleFileAdapter implements BundleFileAdapter {
  const _StubBundleFileAdapter();

  @override
  Future<String?> saveBundleBytes({
    required String suggestedFilename,
    required Uint8List bytes,
    required bool restrictPermissions,
  }) async => null;

  @override
  Future<PickedBundleFile?> pickBundleBytes({
    int maxBytes = kMaxPickedBundleBytes,
  }) async => null;
}
