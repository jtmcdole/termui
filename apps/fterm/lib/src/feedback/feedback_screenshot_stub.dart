import 'dart:typed_data';

import 'package:termui_flutter/termui_flutter.dart' show saveFile;

/// Fallback screenshot saver for non-IO, non-Web platforms.
Future<String?> savePlatformFeedbackScreenshot(
  String basename,
  Uint8List bytes,
) => saveFile(basename, bytes);

/// Fallback file-manager reveal for unsupported platforms.
Future<bool> revealPlatformFeedbackScreenshot(String filePath) async => false;

/// Fallback image clipboard writer for unsupported platforms.
Future<bool> copyPlatformFeedbackScreenshotToClipboard(
  Future<Uint8List?> Function() encodePng,
) async => false;
