import 'dart:async' show FutureOr;
import 'dart:io'
    show
        Directory,
        File,
        FileStat,
        FileSystemException,
        IOException,
        Platform,
        Process,
        ProcessResult,
        ProcessStartMode,
        exit,
        stderr;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';

import 'desktop_launch_env.dart';

final Map<String, ({int modifiedMicros, int size, IapServiceAccountKey key})>
_cachedIapKeys = {};
int _debugIapKeyParseCount = 0;

/// Number of times an [IapServiceAccountKey] was parsed from disk (testing helper).
@visibleForTesting
int get debugIapKeyParseCount => _debugIapKeyParseCount;

/// Clears cached [IapServiceAccountKey] instances and parse counter (testing helper).
@visibleForTesting
void resetCachedPlatformIapKeys() {
  _cachedIapKeys.clear();
  _debugIapKeyParseCount = 0;
}

/// Resolves [DesktopLaunchOverrides] from CLI [args] and [Platform.environment]
/// on native desktop (`dart:io`) platforms.
DesktopLaunchOverrides readPlatformLaunchOverrides(List<String> args) =>
    parseDesktopLaunchOverrides(
      args: args,
      environment: Platform.environment,
      canonicalizePath: canonicalizePlatformFilePath,
      readCurrentDirectory: readPlatformCurrentDirectory,
    );

/// Returns the current working directory path on native desktop (`dart:io`)
/// platforms, or `null` if unavailable.
String? readPlatformCurrentDirectory() {
  try {
    return Directory.current.path;
  } on FileSystemException {
    return null;
  }
}

/// Resolves [rawPath] against the startup working directory (expanding leading
/// `~/` first) so relaunches from `/` (such as macOS `open -n`) keep valid file
/// flag paths.
String canonicalizePlatformFilePath(String rawPath) =>
    p.normalize(File(expandHomePath(rawPath)).absolute.path);

/// Probes `PATH` and standard SDK install locations for a `gcloud` executable.
String? probePlatformGcloudExecutable() => probeGcloudExecutable();

/// Reads and trims a bearer secret token from [path] at startup.
String readPlatformSecretFileSync(String path) {
  try {
    final trimmed = File(path).readAsStringSync().trim();
    if (trimmed.isEmpty) {
      throw FormatException('Secret file "$path" is empty.');
    }
    return trimmed;
  } on FileSystemException catch (e) {
    throw FormatException('Failed to read secret file "$path": ${e.message}');
  }
}

/// Warns when a bearer secret is passed directly via CLI [flag].
void warnPlatformCliSecret(
  String flag, {
  StringSink? err,
  Map<String, String>? environment,
}) {
  final env = environment ?? Platform.environment;
  if (err == null && env.containsKey('FLUTTER_TEST')) return;
  try {
    (err ?? stderr).writeln(
      'fterm: warning: $flag on command line may be visible in process listings; '
      'prefer $flag-file or TERMUI_CAST_* environment variables.',
    );
  } on Object catch (_) {
    // Best-effort stderr warning when process stderr is closed.
  }
}

IapServiceAccountKey _loadCachedIapKeySync(String keyFilePath) {
  final canonicalPath = File(keyFilePath).absolute.path;
  final FileStat stat;
  try {
    stat = File(canonicalPath).statSync();
  } on FileSystemException catch (e) {
    throw FormatException(
      'Failed to stat IAP key file "$keyFilePath": ${e.message}',
    );
  }
  if (stat.type == .notFound) {
    throw FormatException('IAP key file not found: "$keyFilePath".');
  }
  final modifiedMicros = stat.modified.microsecondsSinceEpoch;
  final cached = _cachedIapKeys[canonicalPath];
  if (cached != null &&
      cached.modifiedMicros == modifiedMicros &&
      cached.size == stat.size) {
    return cached.key;
  }
  final parsed = IapServiceAccountKey.fromFileSync(canonicalPath);
  _debugIapKeyParseCount++;
  _cachedIapKeys[canonicalPath] = (
    modifiedMicros: modifiedMicros,
    size: stat.size,
    key: parsed,
  );
  return parsed;
}

/// Parses any `--iap-key-file` once (cached across audiences) and builds [IapJwtSigner].
IapTokenProvider? buildPlatformIapTokenProvider({
  required Uri serverUri,
  String? serviceAccount,
  String? keyFilePath,
  String? gcloudPath,
  Map<String, String>? gcloudEnvironment,
  Clock clock = const Clock(),
  ProcessRunner? processRunner,
}) {
  if (serviceAccount == null && keyFilePath == null) return null;
  final trimmedKey = keyFilePath?.trim();
  final parsedKey = (trimmedKey == null || trimmedKey.isEmpty)
      ? null
      : _loadCachedIapKeySync(expandHomePath(trimmedKey));
  final overrides = gcloudEnvironment ?? const <String, String>{};
  final mergedEnv = overrides.isEmpty
      ? null
      : EnvironmentOverrides.merge(
          Platform.environment,
          overrides,
          caseInsensitive: Platform.isWindows,
        );
  final trimmedGcloud = gcloudPath?.trim();
  final resolvedGcloud = (trimmedGcloud != null && trimmedGcloud.isNotEmpty)
      ? expandHomePath(trimmedGcloud, environment: mergedEnv)
      : 'gcloud';
  return IapJwtSigner(
    serviceAccount: serviceAccount,
    serviceAccountKey: parsedKey,
    targetAudienceUrl: TokenAuthenticator.iapAudienceForWebSocketUri(serverUri),
    gcloudExecutable: resolvedGcloud,
    gcloudEnvironment: overrides,
    clock: clock,
    processRunner: processRunner,
  ).getBearerToken;
}

/// Logs [message] to `stderr` (ignoring detached-GUI console [IOException]s)
/// and exits with `EX_USAGE` (`64`) outside `FLUTTER_TEST`.
void reportPlatformStartupError(
  String message, {
  StringSink? err,
  Map<String, String>? environment,
  void Function(int code)? onExit,
}) {
  try {
    (err ?? stderr).writeln('fterm: $message');
  } on IOException catch (_) {}
  final env = environment ?? Platform.environment;
  if (!env.containsKey('FLUTTER_TEST')) {
    (onExit ?? exit)(64);
  }
}

/// Logs a transport connect [error] to `stderr` on desktop outside `FLUTTER_TEST`.
void logPlatformConnectError(
  Object error, {
  StringSink? err,
  Map<String, String>? environment,
}) {
  final env = environment ?? Platform.environment;
  if (err == null && env.containsKey('FLUTTER_TEST')) return;
  try {
    (err ?? stderr).writeln('fterm: connect failed: $error');
  } on IOException catch (_) {}
}

const Set<String> _strippedRelaunchEnvKeys = {
  'FTERM_GPU_PREFERENCE',
  'FTERM_LINUX_DECORATIONS',
  'FTERM_WINDOWS_DECORATIONS',
  'FTERM_AUTOMATION_TOKEN',
};

/// Launches a detached replacement `fterm` process with sanitized [args],
/// stripping ephemeral `FTERM_*` overrides case-insensitively so the restarted
/// instance honors saved settings and does not inherit automation secrets.
Future<bool> relaunchPlatformDesktopApp({
  List<String> args = const [],
  Map<String, String>? environment,
  Future<Object> Function(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    bool includeParentEnvironment,
    ProcessStartMode mode,
  })?
  processStarter,
}) async {
  final env = Map<String, String>.of(environment ?? Platform.environment);
  if (env.containsKey('FLUTTER_TEST')) return false;
  env.removeWhere((k, _) => _strippedRelaunchEnvKeys.contains(k.toUpperCase()));
  final starter = processStarter ?? Process.start;
  try {
    await starter(
      Platform.resolvedExecutable,
      args,
      environment: env,
      includeParentEnvironment: false,
      mode: ProcessStartMode.detached,
    );
    return true;
  } on Object {
    return false;
  }
}

/// Whether `FLUTTER_TEST` is present in [Platform.environment].
bool get isPlatformFlutterTest =>
    Platform.environment.containsKey('FLUTTER_TEST');

const Duration _macOsOpenDirectoryTimeout = Duration(seconds: 5);

/// Opens [directoryPath] in the native desktop file manager:
/// - Windows: detached `%SystemRoot%\explorer.exe` (falling back to
///   `explorer.exe` when unset or when the rooted launch fails) with normalized
///   backslash path.
/// - macOS: `/usr/bin/open` (5-second timeout) verifying exit code `0`.
/// - Linux: `org.freedesktop.FileManager1.ShowFolders` via `dbus-send`
///   (2-second reply timeout), falling back to detached `xdg-open`, when
///   `DISPLAY` or `WAYLAND_DISPLAY` is set.
///
/// Returns `false` under `FLUTTER_TEST`, when [directoryPath] is invalid or
/// does not exist as a directory, or when launching fails.
Future<bool> openPlatformDirectory(
  String directoryPath, {
  @visibleForTesting String? operatingSystem,
  @visibleForTesting Map<String, String>? environment,
  @visibleForTesting String? workingDirectory,
  @visibleForTesting FutureOr<bool> Function(String path)? directoryExists,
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
  @visibleForTesting Duration? macOsTimeout,
}) async {
  final os = (operatingSystem ?? Platform.operatingSystem).trim().toLowerCase();
  final env = environment ?? Platform.environment;
  if (_isDirectoryOpenBlockedByTestEnv(
    os: os,
    explicitEnvironment: environment,
    processRunner: processRunner,
    processStarter: processStarter,
  )) {
    return false;
  }

  final trimmed = directoryPath.trim();
  if (trimmed.isEmpty || trimmed.contains('\x00')) return false;

  final resolved = _canonicalizeDirectoryPath(
    trimmed,
    os,
    environment: env,
    workingDirectory: workingDirectory,
  );
  if (resolved == null) return false;

  final exists = directoryExists ?? (path) => Directory(path).exists();
  try {
    if (!await exists(resolved)) return false;
  } on Object {
    return false;
  }

  final runner = processRunner ?? Process.run;
  final starter = processStarter ?? Process.start;
  return switch (os) {
    'windows' => _openDirectoryOnWindows(resolved, env, starter),
    'macos' => _openDirectoryOnMacOs(
      resolved,
      runner,
      timeout: macOsTimeout ?? _macOsOpenDirectoryTimeout,
    ),
    'linux' => _openDirectoryOnLinux(resolved, env, runner, starter),
    _ => false,
  };
}

bool _isDirectoryOpenBlockedByTestEnv({
  required String os,
  required Map<String, String>? explicitEnvironment,
  required Object? processRunner,
  required Object? processStarter,
}) {
  if (explicitEnvironment != null &&
      explicitEnvironment.containsKey('FLUTTER_TEST')) {
    return true;
  }
  final hasActiveHook = switch (os) {
    'macos' => processRunner != null,
    'windows' => processStarter != null,
    'linux' => processRunner != null && processStarter != null,
    _ => false,
  };
  return !hasActiveHook && Platform.environment.containsKey('FLUTTER_TEST');
}

String? _canonicalizeDirectoryPath(
  String trimmed,
  String os, {
  required Map<String, String> environment,
  String? workingDirectory,
}) {
  if (os == 'windows') {
    return _canonicalizeWindowsDirectoryPath(
      trimmed,
      workingDirectory: workingDirectory,
    );
  }
  return _canonicalizePosixDirectoryPath(
    trimmed,
    environment: environment,
    workingDirectory: workingDirectory,
  );
}

String? _canonicalizeWindowsDirectoryPath(
  String trimmed, {
  String? workingDirectory,
}) {
  final normalizedInput = trimmed.replaceAll('/', r'\');
  if (p.windows.normalize(normalizedInput) == '.') return null;
  if (_isWindowsDriveRelative(normalizedInput)) return null;
  if (p.windows.isAbsolute(normalizedInput) &&
      !p.windows.isRootRelative(normalizedInput)) {
    return p.windows.normalize(normalizedInput);
  }
  final rawCwd = workingDirectory ?? readPlatformCurrentDirectory();
  if (rawCwd == null || rawCwd.trim().isEmpty) return null;
  final cwd = rawCwd.replaceAll('/', r'\');
  return p.windows.normalize(p.windows.join(cwd, normalizedInput));
}

String _expandPosixHomePath(String path, Map<String, String> environment) {
  if (path != '~' && !path.startsWith('~/')) return path;
  final home = environment['HOME']?.trim();
  if (home == null || home.isEmpty) return path;
  return path == '~' ? home : p.posix.join(home, path.substring(2));
}

String? _canonicalizePosixDirectoryPath(
  String trimmed, {
  required Map<String, String> environment,
  String? workingDirectory,
}) {
  final expanded = _expandPosixHomePath(trimmed, environment);
  if (p.posix.normalize(expanded) == '.') return null;
  if (p.posix.isAbsolute(expanded)) {
    return p.posix.normalize(expanded);
  }
  final rawCwd = workingDirectory ?? readPlatformCurrentDirectory();
  if (rawCwd == null || rawCwd.trim().isEmpty) return null;
  final posixCwd = rawCwd.replaceAll(r'\', '/');
  final rootedCwd = posixCwd.startsWith('/') ? posixCwd : '/$posixCwd';
  return p.posix.normalize(p.posix.join(rootedCwd, expanded));
}

bool _isWindowsDriveRelative(String path) {
  if (path.length < 2 || path.codeUnitAt(1) != 0x3A) return false;
  final first = path.codeUnitAt(0);
  final isLetter =
      (first >= 0x41 && first <= 0x5A) || (first >= 0x61 && first <= 0x7A);
  if (!isLetter) return false;
  return path.length == 2 || path.codeUnitAt(2) != 0x5C;
}

String? _lookupEnvCaseInsensitive(
  Map<String, String> environment,
  String targetUpperKey,
) {
  for (final entry in environment.entries) {
    if (entry.key.toUpperCase() != targetUpperKey) continue;
    final trimmed = entry.value.trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return null;
}

String _resolveWindowsExplorerExecutable(Map<String, String> environment) {
  final root =
      _lookupEnvCaseInsensitive(environment, 'SYSTEMROOT') ??
      _lookupEnvCaseInsensitive(environment, 'WINDIR');
  if (root == null) return 'explorer.exe';
  return p.windows.normalize(
    p.windows.join(root.replaceAll('/', r'\'), 'explorer.exe'),
  );
}

Future<bool> _openDirectoryOnWindows(
  String directoryPath,
  Map<String, String> environment,
  Future<Object> Function(
    String executable,
    List<String> arguments, {
    ProcessStartMode mode,
  })
  starter,
) async {
  final executable = _resolveWindowsExplorerExecutable(environment);
  try {
    await starter(executable, <String>[directoryPath], mode: .detached);
    return true;
  } on Object {
    if (executable == 'explorer.exe') return false;
  }
  try {
    await starter('explorer.exe', <String>[directoryPath], mode: .detached);
    return true;
  } on Object {
    return false;
  }
}

Future<bool> _openDirectoryOnMacOs(
  String directoryPath,
  Future<ProcessResult> Function(String executable, List<String> arguments)
  runner, {
  required Duration timeout,
}) async {
  try {
    final result = await runner('/usr/bin/open', <String>[
      directoryPath,
    ]).timeout(timeout);
    return result.exitCode == 0;
  } on Object {
    return false;
  }
}

Future<bool> _openDirectoryOnLinux(
  String directoryPath,
  Map<String, String> environment,
  Future<ProcessResult> Function(String executable, List<String> arguments)
  runner,
  Future<Object> Function(
    String executable,
    List<String> arguments, {
    ProcessStartMode mode,
  })
  starter,
) async {
  final hasDisplay =
      (environment['DISPLAY']?.trim().isNotEmpty ?? false) ||
      (environment['WAYLAND_DISPLAY']?.trim().isNotEmpty ?? false);
  if (!hasDisplay) return false;
  final dirUri = '${Uri.directory(directoryPath, windows: false)}'.replaceAll(
    ',',
    '%2C',
  );
  try {
    final dbusResult = await runner('dbus-send', <String>[
      '--session',
      '--print-reply',
      '--reply-timeout=2000',
      '--dest=org.freedesktop.FileManager1',
      '--type=method_call',
      '/org/freedesktop/FileManager1',
      'org.freedesktop.FileManager1.ShowFolders',
      'array:string:$dirUri',
      'string:',
    ]);
    if (dbusResult.exitCode == 0) return true;
  } on Object {
    // Fall through to detached xdg-open.
  }
  try {
    await starter('xdg-open', <String>[directoryPath], mode: .detached);
    return true;
  } on Object {
    return false;
  }
}
