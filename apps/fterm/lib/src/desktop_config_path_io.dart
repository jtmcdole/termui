import 'dart:io';

import 'package:path/path.dart' as p;

/// Resolves a desktop configuration path under [appFolder] (default `'fterm'`)
/// with optional trailing path [segments].
///
/// On Windows (`isWindows ?? Platform.isWindows`), resolves
/// `%APPDATA%\<appFolder>\<segments...>` and falls back to
/// `%USERPROFILE%\AppData\Roaming\<appFolder>\<segments...>`.
/// On POSIX systems (macOS and Linux), resolves
/// `$HOME/.config/<appFolder>/<segments...>`.
///
/// Returns `null` when no suitable home or app-data directory is set in
/// [environment] (or [Platform.environment] when omitted).
String? resolveDesktopConfigPath({
  String appFolder = 'fterm',
  List<String> segments = const <String>[],
  Map<String, String>? environment,
  bool? isWindows,
}) {
  final env = environment ?? Platform.environment;
  if (isWindows ?? Platform.isWindows) {
    final appData = _nonEmptyPath(env['APPDATA']);
    if (appData != null) {
      return p.windows.joinAll(<String>[appData, appFolder, ...segments]);
    }
    final userProfile = _nonEmptyPath(env['USERPROFILE']);
    if (userProfile != null) {
      return p.windows.joinAll(<String>[
        userProfile,
        'AppData',
        'Roaming',
        appFolder,
        ...segments,
      ]);
    }
    return null;
  }
  final home = _nonEmptyPath(env['HOME']);
  if (home == null) return null;
  return p.posix.joinAll(<String>[home, '.config', appFolder, ...segments]);
}

String? _nonEmptyPath(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}
