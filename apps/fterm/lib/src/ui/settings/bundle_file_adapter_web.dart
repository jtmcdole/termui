import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show XTypeGroup, openFile;
import 'package:web/web.dart' as web;

import 'bundle_file_adapter.dart';

const XTypeGroup _bundleTypeGroup = XTypeGroup(
  label: 'fterm Settings Bundle (.fterm.zip)',
  extensions: <String>['zip'],
);

/// Creates the Web browser [BundleFileAdapter].
BundleFileAdapter createPlatformBundleFileAdapter() =>
    const _WebBundleFileAdapter();

final class _WebBundleFileAdapter implements BundleFileAdapter {
  const _WebBundleFileAdapter();

  @override
  Future<String?> saveBundleBytes({
    required String suggestedFilename,
    required Uint8List bytes,
    required bool restrictPermissions,
  }) async {
    final jsBytes = bytes.toJS;
    final blobParts = <JSAny>[jsBytes].toJS;
    final blob = web.Blob(
      blobParts,
      web.BlobPropertyBag(type: 'application/zip'),
    );
    final url = web.URL.createObjectURL(blob);
    final anchor = web.HTMLAnchorElement()
      ..href = url
      ..download = suggestedFilename
      ..style.display = 'none';
    web.document.body?.appendChild(anchor);
    try {
      anchor.click();
    } finally {
      anchor.remove();
      Timer(const Duration(seconds: 10), () => web.URL.revokeObjectURL(url));
    }
    return suggestedFilename;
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
