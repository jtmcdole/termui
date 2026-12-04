import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:termui_flutter/termui_flutter.dart' show saveFile;
import 'package:web/web.dart' as web;

/// Triggers a browser download of the feedback screenshot PNG on Web.
Future<String?> savePlatformFeedbackScreenshot(
  String basename,
  Uint8List bytes,
) => saveFile(basename, bytes);

/// Native file manager reveal is unavailable inside a Web browser sandbox.
Future<bool> revealPlatformFeedbackScreenshot(String filePath) async => false;

Future<web.Blob> _encodePngBlob(Future<Uint8List?> Function() encodePng) async {
  final pngBytes = await encodePng();
  if (pngBytes == null || pngBytes.isEmpty) {
    throw StateError('Unable to encode screenshot PNG for clipboard.');
  }
  return web.Blob([pngBytes.toJS].toJS, web.BlobPropertyBag(type: 'image/png'));
}

bool _supportsAsyncClipboardWrite() {
  if (!web.window.isSecureContext) return false;
  if (!globalContext.has('ClipboardItem')) return false;
  final navigator = web.window.navigator as JSObject;
  if (!navigator.has('clipboard')) return false;
  final clipboard = navigator.getProperty<JSAny?>('clipboard'.toJS);
  return clipboard.isA<JSObject>() && (clipboard as JSObject).has('write');
}

/// Copies PNG bytes produced by [encodePng] to the browser clipboard using a
/// `Promise<Blob>` inside `ClipboardItem` so `navigator.clipboard.write` is
/// initiated synchronously within the user's click gesture.
Future<bool> copyPlatformFeedbackScreenshotToClipboard(
  Future<Uint8List?> Function() encodePng,
) {
  if (!_supportsAsyncClipboardWrite()) return Future<bool>.value(false);
  try {
    final blobPromise = _encodePngBlob(encodePng).toJS;
    final items = JSObject()..setProperty('image/png'.toJS, blobPromise);
    final clipboardItem = web.ClipboardItem(items);
    return web.window.navigator.clipboard
        .write([clipboardItem].toJS)
        .toDart
        .then((_) => true)
        .catchError((Object _) => false);
  } on Object {
    return Future<bool>.value(false);
  }
}
