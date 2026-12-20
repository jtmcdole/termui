import 'dart:async' show FutureOr, unawaited;
import 'dart:io'
    show
        Directory,
        File,
        FileStat,
        FileSystemException,
        IOException,
        Platform,
        Process,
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
const Duration _linuxDbusReplyTimeout = Duration(seconds: 5);
const Duration _linuxDbusProcessTimeout = Duration(seconds: 6);

/// Opens [directoryPath] in the native desktop file manager:
/// - Windows: detached `%SystemRoot%\explorer.exe` (falling back to
///   `explorer.exe` when unset or when the rooted launch fails) with normalized
///   backslash path.
/// - macOS: `/usr/bin/open` (5-second timeout) verifying exit code `0`.
/// - Linux: `org.freedesktop.FileManager1.ShowFolders` via `dbus-send`
///   (5-second reply timeout, 6-second process timeout), falling back to
///   detached `xdg-open`, when `DISPLAY` or `WAYLAND_DISPLAY` is set.
///
/// Returns `false` under `FLUTTER_TEST`, when [directoryPath] is invalid or
/// does not exist as a directory, or when launching fails.
Future<bool> openPlatformDirectory(
  String directoryPath, {
  @visibleForTesting String? operatingSystem,
  @visibleForTesting Map<String, String>? environment,
  @visibleForTesting String? workingDirectory,
  @visibleForTesting FutureOr<bool> Function(String path)? directoryExists,
  @visibleForTesting ProcessRunner? processRunner,
  @visibleForTesting
  Future<Object> Function(
    String executable,
    List<String> arguments, {
    ProcessStartMode mode,
  })?
  processStarter,
  @visibleForTesting Duration? macOsTimeout,
  @visibleForTesting Duration? linuxDbusTimeout,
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
  if (resolved == null || resolved.contains('\x00')) return false;

  final exists = directoryExists ?? (path) => Directory(path).exists();
  try {
    if (!await exists(resolved)) return false;
  } on Exception {
    return false;
  }

  final starter = processStarter ?? Process.start;
  return switch (os) {
    'windows' => _openDirectoryOnWindows(resolved, env, starter),
    'macos' => _openDirectoryOnMacOs(
      resolved,
      processRunner,
      timeout: macOsTimeout ?? _macOsOpenDirectoryTimeout,
    ),
    'linux' => _openDirectoryOnLinux(
      resolved,
      env,
      processRunner,
      starter,
      dbusTimeout: linuxDbusTimeout ?? _linuxDbusProcessTimeout,
    ),
    _ => false,
  };
}

/// Spawns [executable] with [arguments] and returns `true` iff it exits with
/// code `0` within [timeout], killing the child process on timeout.
@visibleForTesting
Future<bool> runBoundedProcessExitZero(
  String executable,
  List<String> arguments, {
  required Duration timeout,
  @visibleForTesting
  Future<Process> Function(String executable, List<String> arguments)?
  processStart,
}) async {
  final start = processStart ?? Process.start;
  Process? process;
  try {
    process = await start(executable, arguments);
    unawaited(process.stdin.close().catchError((Object _) {}));
    unawaited(process.stdout.drain<void>().catchError((Object _) {}));
    unawaited(process.stderr.drain<void>().catchError((Object _) {}));
    final exitCode = await process.exitCode.timeout(timeout);
    return exitCode == 0;
  } on Exception {
    process?.kill();
    return false;
  }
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

String? _expandPosixHomePath(String path, Map<String, String> environment) {
  if (path != '~' && !path.startsWith('~/')) return path;
  final home = environment['HOME']?.trim();
  if (home == null ||
      home.isEmpty ||
      home.contains('\x00') ||
      !p.posix.isAbsolute(home)) {
    return null;
  }
  return path == '~' ? home : '$home/${path.substring(2)}';
}

String? _canonicalizePosixDirectoryPath(
  String trimmed, {
  required Map<String, String> environment,
  String? workingDirectory,
}) {
  final expanded = _expandPosixHomePath(trimmed, environment);
  if (expanded == null || p.posix.normalize(expanded) == '.') return null;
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

String? _normalizeWindowsLocalDriveRoot(String? rawRoot) {
  if (rawRoot == null || rawRoot.contains('\x00')) return null;
  final normalized = p.windows.normalize(rawRoot.replaceAll('/', r'\'));
  if (normalized.length < 3 ||
      normalized.codeUnitAt(1) != 0x3A ||
      normalized.codeUnitAt(2) != 0x5C) {
    return null;
  }
  final drive = normalized.codeUnitAt(0);
  final isLetter =
      (drive >= 0x41 && drive <= 0x5A) || (drive >= 0x61 && drive <= 0x7A);
  return isLetter ? normalized : null;
}

String _resolveWindowsExplorerExecutable(Map<String, String> environment) {
  final root =
      _normalizeWindowsLocalDriveRoot(
        _lookupEnvCaseInsensitive(environment, 'SYSTEMROOT'),
      ) ??
      _normalizeWindowsLocalDriveRoot(
        _lookupEnvCaseInsensitive(environment, 'WINDIR'),
      );
  if (root == null) return 'explorer.exe';
  return p.windows.normalize(p.windows.join(root, 'explorer.exe'));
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
  // Dart's Process.start leaves space-free Windows arguments unquoted, so
  // explorer.exe splits unquoted commas (silently opening Quick Access or
  // parsing switches). Fail closed so callers copy the exact path instead.
  if (directoryPath.contains(',') && !directoryPath.contains(' ')) {
    return false;
  }
  final executable = _resolveWindowsExplorerExecutable(environment);
  try {
    await starter(executable, <String>[directoryPath], mode: .detached);
    return true;
  } on Exception {
    if (executable == 'explorer.exe') return false;
  }
  try {
    await starter('explorer.exe', <String>[directoryPath], mode: .detached);
    return true;
  } on Exception {
    return false;
  }
}

Future<bool> _runProcessWithTimeout(
  String executable,
  List<String> arguments, {
  required Duration timeout,
  required ProcessRunner? processRunner,
}) async {
  if (processRunner == null) {
    return runBoundedProcessExitZero(executable, arguments, timeout: timeout);
  }
  try {
    final result = await processRunner(executable, arguments).timeout(timeout);
    return result.exitCode == 0;
  } on Exception {
    return false;
  }
}

Future<bool> _openDirectoryOnMacOs(
  String directoryPath,
  ProcessRunner? processRunner, {
  required Duration timeout,
}) => _runProcessWithTimeout(
  '/usr/bin/open',
  <String>[directoryPath],
  timeout: timeout,
  processRunner: processRunner,
);

Future<bool> _openDirectoryOnLinux(
  String directoryPath,
  Map<String, String> environment,
  ProcessRunner? processRunner,
  Future<Object> Function(
    String executable,
    List<String> arguments, {
    ProcessStartMode mode,
  })
  starter, {
  required Duration dbusTimeout,
}) async {
  final hasDisplay =
      (environment['DISPLAY']?.trim().isNotEmpty ?? false) ||
      (environment['WAYLAND_DISPLAY']?.trim().isNotEmpty ?? false);
  if (!hasDisplay) return false;
  final dirUri = '${Uri.directory(directoryPath, windows: false)}'.replaceAll(
    ',',
    '%2C',
  );
  if (await _runProcessWithTimeout(
    'dbus-send',
    <String>[
      '--session',
      '--print-reply',
      '--reply-timeout=${_linuxDbusReplyTimeout.inMilliseconds}',
      '--dest=org.freedesktop.FileManager1',
      '--type=method_call',
      '/org/freedesktop/FileManager1',
      'org.freedesktop.FileManager1.ShowFolders',
      'array:string:$dirUri',
      'string:',
    ],
    timeout: dbusTimeout,
    processRunner: processRunner,
  )) {
    return true;
  }
  try {
    await starter('xdg-open', <String>[directoryPath], mode: .detached);
    return true;
  } on Exception {
    return false;
  }
}
