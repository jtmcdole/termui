import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart'
    show XTypeGroup, getSaveLocation, openFile;

import '../../private_file_io.dart';
import 'bundle_file_adapter.dart';

const XTypeGroup _bundleTypeGroup = XTypeGroup(
  label: 'fterm Settings Bundle (.fterm.zip)',
  extensions: <String>['zip'],
);

/// Creates the Desktop `dart:io` [BundleFileAdapter].
BundleFileAdapter createPlatformBundleFileAdapter() =>
    const _IoBundleFileAdapter();

final class _IoBundleFileAdapter implements BundleFileAdapter {
  const _IoBundleFileAdapter();

  @override
  Future<String?> saveBundleBytes({
    required String suggestedFilename,
    required Uint8List bytes,
    required bool restrictPermissions,
  }) async {
    final location = await getSaveLocation(
      suggestedName: suggestedFilename,
      acceptedTypeGroups: const <XTypeGroup>[_bundleTypeGroup],
    );
    if (location == null || location.path.trim().isEmpty) return null;
    await writePrivateFileAtomicallyIo(
      File(location.path),
      bytes,
      restrictPermissions: restrictPermissions,
      secureParentDirectory: false,
    );
    return location.path;
  }

  @override
  Future<PickedBundleFile?> pickBundleBytes({
    int maxBytes = kMaxPickedBundleBytes,
  }) async {
    final file = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[_bundleTypeGroup],
    );
    if (file == null) return null;
    final length = await file.length();
    final bytes = await readBoundedBundleStream(
      filename: file.name,
      reportedLength: length,
      openRead: file.openRead,
      maxBytes: maxBytes,
    );
    return PickedBundleFile(filename: file.name, bytes: bytes);
  }
}
