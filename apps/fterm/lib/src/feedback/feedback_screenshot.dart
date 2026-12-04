import 'dart:typed_data';

import 'feedback_screenshot_stub.dart'
    if (dart.library.js_interop) 'feedback_screenshot_web.dart'
    if (dart.library.io) 'feedback_screenshot_io.dart'
    as platform;

/// Saves a captured feedback PNG [bytes] with filename [basename] to a
/// user-writable location (desktop `~/Downloads` or system temp; browser
/// download on Web), returning the saved local path or filename.
Future<String?> saveFeedbackScreenshot(String basename, Uint8List bytes) =>
    platform.savePlatformFeedbackScreenshot(basename, bytes);

/// Reveals a saved screenshot [filePath] in the host operating system's native
/// file manager (Windows Explorer, macOS Finder, Linux file manager), returning
/// `false` on Web or when the file cannot be opened.
Future<bool> revealFeedbackScreenshot(String filePath) =>
    platform.revealPlatformFeedbackScreenshot(filePath);

/// Copies a PNG screenshot produced by [encodePng] to the system or browser
/// clipboard.
///
/// Accepts a lazy [encodePng] callback so Web browsers (including Safari) can
/// invoke `navigator.clipboard.write` synchronously with a `Promise<Blob>`
/// before losing transient user activation.
Future<bool> copyFeedbackScreenshotToClipboard(
  Future<Uint8List?> Function() encodePng,
) => platform.copyPlatformFeedbackScreenshotToClipboard(encodePng);
