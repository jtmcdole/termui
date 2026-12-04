import 'dart:async' show FutureOr;
import 'dart:io'
    show
        Directory,
        File,
        FileSystemException,
        Platform,
        Process,
        ProcessResult,
        ProcessStartMode;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../automation/window_channel_bridge.dart';

/// Saves a feedback screenshot PNG into a user-writable directory (`~/Downloads`
/// when present, otherwise [Directory.systemTemp]), avoiding read-only app
/// bundle working directories (such as `/` on macOS Finder launches).
Future<String?> savePlatformFeedbackScreenshot(
  String basename,
  Uint8List bytes, {
  @visibleForTesting Map<String, String>? environment,
  @visibleForTesting Directory? tempDirectory,
}) async {
  final safeName = p.basename(basename.trim());
  if (safeName.isEmpty || safeName == '.' || safeName == '..') return null;

  final candidates = resolveFeedbackScreenshotDirectories(
    environment: environment,
    tempDirectory: tempDirectory,
  );
  for (final dir in candidates) {
    try {
      if (!dir.existsSync()) continue;
      final outPath = p.join(dir.path, safeName);
      await File(outPath).writeAsBytes(bytes, flush: true);
      return outPath;
    } on FileSystemException {
      continue;
    }
  }
  return null;
}

/// Returns ordered candidate directories for desktop feedback screenshots:
/// `~/Downloads` first (if a home directory is configured), then system temp.
List<Directory> resolveFeedbackScreenshotDirectories({
  @visibleForTesting Map<String, String>? environment,
  @visibleForTesting Directory? tempDirectory,
}) {
  final env = environment ?? Platform.environment;
  final home = env['HOME']?.trim().isNotEmpty == true
      ? env['HOME']!.trim()
      : env['USERPROFILE']?.trim();
  final temp = tempDirectory ?? Directory.systemTemp;
  return [
    if (home != null && home.isNotEmpty) Directory(p.join(home, 'Downloads')),
    temp,
  ];
}

/// Reveals [filePath] in the host OS native file manager:
/// - Windows: `SHOpenFolderAndSelectItems` via `fterm/window` (`revealFile`),
///   falling back to detached `explorer.exe /select,`.
/// - macOS: `open -R <path>`.
/// - Linux: `org.freedesktop.FileManager1.ShowItems` via `dbus-send`
///   (2-second timeout), falling back to `xdg-open <parentDir>`.
Future<bool> revealPlatformFeedbackScreenshot(
  String filePath, {
  @visibleForTesting String? operatingSystem,
  @visibleForTesting Map<String, String>? environment,
  @visibleForTesting String? workingDirectory,
  @visibleForTesting FutureOr<bool> Function(String path)? fileExists,
  @visibleForTesting
  Future<ProcessResult> Function(String executable, List<String> arguments)?
  processRunner,
  @visibleForTesting
  Future<Object> Function(
    String executable,
    List<String> arguments, {
    ProcessStartMode mode,
  })?
  processStarter,
  @visibleForTesting
  Future<bool?> Function(String method, Map<String, Object?> arguments)?
  channelInvoker,
}) async {
  final trimmed = filePath.trim();
  if (trimmed.isEmpty) return false;

  final env = environment ?? Platform.environment;
  final hasCustomHook =
      processRunner != null || processStarter != null || channelInvoker != null;
  if (!hasCustomHook && env.containsKey('FLUTTER_TEST')) return false;

  final exists = fileExists ?? (path) => File(path).exists();
  if (!await exists(trimmed)) return false;

  final os = (operatingSystem ?? Platform.operatingSystem).trim().toLowerCase();
  final resolved = _canonicalizeRevealPath(
    trimmed,
    os,
    workingDirectory: workingDirectory,
  );
  final runner = processRunner ?? Process.run;
  final starter = processStarter ?? Process.start;
  final invoker =
      channelInvoker ??
      (method, payload) => MethodChannelWindowBridge.defaultChannel
          .invokeMethod<bool>(method, payload);

  return switch (os) {
    'windows' => _revealOnWindows(resolved, invoker, starter),
    'macos' => _revealOnMacOs(resolved, runner),
    'linux' => _revealOnLinux(resolved, runner),
    _ => false,
  };
}

String _canonicalizeRevealPath(
  String trimmed,
  String os, {
  String? workingDirectory,
}) {
  if (os == 'windows') {
    if (p.windows.isAbsolute(trimmed)) return p.windows.normalize(trimmed);
    final cwd = workingDirectory ?? Directory.current.path;
    return p.windows.normalize(p.windows.join(cwd, trimmed));
  }
  if (p.posix.isAbsolute(trimmed)) return p.posix.normalize(trimmed);
  final rawCwd = workingDirectory ?? Directory.current.path;
  final posixCwd = rawCwd.replaceAll('\\', '/');
  final rootedCwd = posixCwd.startsWith('/') ? posixCwd : '/$posixCwd';
  return p.posix.normalize(p.posix.join(rootedCwd, trimmed));
}

Future<bool> _revealOnWindows(
  String filePath,
  Future<bool?> Function(String method, Map<String, Object?> arguments) invoker,
  Future<Object> Function(
    String executable,
    List<String> arguments, {
    ProcessStartMode mode,
  })
  starter,
) async {
  try {
    if (await invoker('revealFile', {'path': filePath}) == true) {
      return true;
    }
  } on Exception {
    // Fall back to explorer.exe when native runner channel is unavailable.
  }
  try {
    await starter('explorer.exe', ['/select,', filePath], mode: .detached);
    return true;
  } on Exception {
    return false;
  }
}

Future<bool> _revealOnMacOs(
  String filePath,
  Future<ProcessResult> Function(String executable, List<String> arguments)
  runner,
) async {
  try {
    final result = await runner('open', ['-R', filePath]);
    return result.exitCode == 0;
  } on Exception {
    return false;
  }
}

Future<bool> _revealOnLinux(
  String filePath,
  Future<ProcessResult> Function(String executable, List<String> arguments)
  runner,
) async {
  final fileUri = '${Uri.file(filePath, windows: false)}'.replaceAll(
    ',',
    '%2C',
  );
  try {
    final dbusResult = await runner('dbus-send', [
      '--session',
      '--print-reply',
      '--reply-timeout=2000',
      '--dest=org.freedesktop.FileManager1',
      '--type=method_call',
      '/org/freedesktop/FileManager1',
      'org.freedesktop.FileManager1.ShowItems',
      'array:string:$fileUri',
      'string:',
    ]);
    if (dbusResult.exitCode == 0) return true;
  } on Exception {
    // Fall through to xdg-open on the parent directory.
  }

  try {
    final parentDir = p.posix.dirname(filePath);
    final result = await runner('xdg-open', [parentDir]);
    return result.exitCode == 0;
  } on Exception {
    return false;
  }
}

/// Copies PNG bytes produced by [encodePng] to the system clipboard via the
/// native `fterm/window` channel (`copyPngToClipboard`).
Future<bool> copyPlatformFeedbackScreenshotToClipboard(
  Future<Uint8List?> Function() encodePng, {
  @visibleForTesting
  Future<bool?> Function(String method, Map<String, Object?> arguments)?
  channelInvoker,
}) async {
  final Uint8List? pngBytes;
  try {
    pngBytes = await encodePng();
  } on Exception {
    return false;
  }
  if (pngBytes == null || pngBytes.isEmpty) return false;
  try {
    final invoker =
        channelInvoker ??
        (method, payload) => MethodChannelWindowBridge.defaultChannel
            .invokeMethod<bool>(method, payload);
    return await invoker('copyPngToClipboard', {'png': pngBytes}) == true;
  } on Exception {
    return false;
  }
}
