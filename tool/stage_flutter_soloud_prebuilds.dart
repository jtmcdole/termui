/// Pre-populates `flutter_soloud`'s Xiph (and opt-in VST3) prebuild caches
/// before native asset hooks run so cold builds do not trip `hooks_runner`'s
/// `File modified during build. Build must be rerun.` check.
///
/// Mirrors the directory layout, archive URLs, marker files, and validators in
/// `flutter_soloud` 5.6.1's `hook/build.dart`, then backdates extracted file
/// modification times by 2 minutes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// GitHub repository hosting `flutter_soloud` prebuild release archives.
const String prebuildRepository = 'alnitak/flutter_soloud_prebuilds';

/// Default GitHub release tag used when none is configured.
const String defaultPrebuildTag = 'latest';

/// File written at the Xiph prebuild root and inside each extracted directory
/// with the resolved release tag.
const String prebuildVersionFileName = 'flutter_soloud_prebuild_version.txt';

/// Marker file written last into each completed prebuild directory.
const String installMarkerFileName = 'flutter_soloud_prebuild_installed.txt';

/// Xiph library basenames validated inside platform prebuild directories.
const List<String> xiphLibraries = [
  'FLAC',
  'opus',
  'vorbisfile',
  'vorbisenc',
  'vorbis',
  'ogg',
];

const String _browserUserAgent =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const String _browserAcceptHeader =
    'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8';
const Duration _downloadDeadline = Duration(seconds: 60);
const Duration _backdateOffset = Duration(minutes: 2);
const int _maxDownloadAttempts = 4;

final RegExp _releaseTagRegex = RegExp('/releases/download/([^/]+)/');
final RegExp _enableVst3LineRegex = RegExp(
  r'^\s*enable_vst3\s*:\s*([^\s#]+)',
  multiLine: true,
);

/// Host platform archive descriptor matching `flutter_soloud`'s `XiphLink` or
/// `Vst3Link`.
final class PrebuildTarget {
  /// Creates a prebuild target descriptor.
  const PrebuildTarget({
    required this.subDir,
    required this.archiveName,
    required this.isZip,
    required this.validator,
  });

  /// Directory path relative to the corresponding `prebuild/` directory.
  final String subDir;

  /// Release archive filename on GitHub Releases.
  final String archiveName;

  /// Whether [archiveName] is a ZIP archive rather than `.tar.gz`.
  final bool isZip;

  /// Returns whether a directory contains all required platform binaries.
  final bool Function(Directory dir) validator;
}

/// Summary returned by [stageFlutterSoloudPrebuilds].
final class StageResult {
  /// Creates a staging summary.
  const StageResult({
    required this.packageRoot,
    required this.downloadedInclude,
    required this.downloadedPlatform,
    this.downloadedVst3Include = false,
    this.downloadedVst3Platform = false,
    required this.backdatedFiles,
  });

  /// Resolved root URI of `package:flutter_soloud`, or `null` if absent.
  final Uri? packageRoot;

  /// Whether `xiph-include.tar.gz` was downloaded during this run.
  final bool downloadedInclude;

  /// Whether the host Xiph platform archive was downloaded during this run.
  final bool downloadedPlatform;

  /// Whether `vst3-include.tar.gz` was downloaded during this run.
  final bool downloadedVst3Include;

  /// Whether the host VST3 platform archive was downloaded during this run.
  final bool downloadedVst3Platform;

  /// Number of regular files whose modification time was backdated.
  final int backdatedFiles;

  /// Whether any prebuild archive was downloaded and installed.
  bool get didStage =>
      downloadedInclude ||
      downloadedPlatform ||
      downloadedVst3Include ||
      downloadedVst3Platform;
}

/// CLI entrypoint for staging `flutter_soloud` prebuilds.
Future<void> main(List<String> args) async {
  final result = await stageFlutterSoloudPrebuilds();
  if (result.packageRoot == null) {
    stdout.writeln(
      '[stage_flutter_soloud_prebuilds] flutter_soloud not found in '
      'package_config.json; skipping.',
    );
    return;
  }
  if (!result.didStage) {
    stdout.writeln(
      '[stage_flutter_soloud_prebuilds] Prebuilds already installed; no-op.',
    );
    return;
  }
  stdout.writeln(
    '[stage_flutter_soloud_prebuilds] Staged prebuilds '
    '(xiphInclude=${result.downloadedInclude}, '
    'xiphPlatform=${result.downloadedPlatform}, '
    'vst3Include=${result.downloadedVst3Include}, '
    'vst3Platform=${result.downloadedVst3Platform}, '
    'backdated=${result.backdatedFiles} files).',
  );
}

/// Walks upward from [startDirectory] to locate `.dart_tool/package_config.json`.
Directory? findWorkspaceRoot({Directory? startDirectory}) {
  var current = (startDirectory ?? Directory.current).absolute;
  while (true) {
    final configFile = File.fromUri(
      current.uri.resolve('.dart_tool/package_config.json'),
    );
    if (configFile.existsSync()) return current;
    final parent = current.parent;
    if (parent.path == current.path) return null;
    current = parent;
  }
}

/// Walks upward from [startDirectory] to locate `.dart_tool/package_config.json`
/// and returns the resolved `rootUri` of `flutter_soloud`, or `null` if absent.
Uri? findFlutterSoloudRoot({Directory? startDirectory}) {
  final workspaceRoot = findWorkspaceRoot(startDirectory: startDirectory);
  if (workspaceRoot == null) return null;
  final configFile = File.fromUri(
    workspaceRoot.uri.resolve('.dart_tool/package_config.json'),
  );
  return _readFlutterSoloudRoot(configFile);
}

Uri? _readFlutterSoloudRoot(File configFile) {
  final decoded = jsonDecode(configFile.readAsStringSync());
  if (decoded is! Map<String, Object?>) return null;
  final packages = decoded['packages'];
  if (packages is! List<Object?>) return null;

  for (final entry in packages) {
    if (entry is! Map<String, Object?>) continue;
    if (entry['name'] != 'flutter_soloud') continue;
    final rawRoot = entry['rootUri'];
    if (rawRoot is! String || rawRoot.isEmpty) return null;
    final resolved = configFile.uri.resolve(rawRoot);
    final path = resolved.path.endsWith('/')
        ? resolved.path
        : '${resolved.path}/';
    return resolved.replace(path: path);
  }
  return null;
}

/// Checks whether `flutter_soloud` VST3 prebuilds are enabled via
/// `SOLOUD_ENABLE_VST3` or `hooks.user_defines.flutter_soloud.enable_vst3` in
/// the workspace root `pubspec.yaml`.
///
/// Mirrors `flutter_soloud` 5.6.1, where VST3 is opt-in (`false` by default).
bool isVst3Enabled({
  Directory? workspaceRoot,
  Map<String, String>? environment,
}) {
  final pubspecEnable = workspaceRoot == null
      ? null
      : _readEnableVst3FromPubspec(
          File.fromUri(workspaceRoot.uri.resolve('pubspec.yaml')),
        );
  if (pubspecEnable != null) return pubspecEnable;
  final env = environment ?? Platform.environment;
  return _parseBool(env['SOLOUD_ENABLE_VST3']) ?? false;
}

bool? _readEnableVst3FromPubspec(File pubspecFile) {
  if (!pubspecFile.existsSync()) return null;
  final section = <int, String>{};
  for (final rawLine in pubspecFile.readAsLinesSync()) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final indent = rawLine.length - rawLine.trimLeft().length;
    section.removeWhere((level, _) => level >= indent);
    if (trimmed.endsWith(':')) {
      section[indent] = trimmed;
      continue;
    }
    if (!_isInFlutterSoloudDefines(section)) continue;
    final match = _enableVst3LineRegex.firstMatch(rawLine);
    if (match != null) return _parseBool(match.group(1));
  }
  return null;
}

bool _isInFlutterSoloudDefines(Map<int, String> section) {
  final levels = section.keys.toList()..sort();
  return levels.length == 3 &&
      section[levels[0]] == 'hooks:' &&
      section[levels[1]] == 'user_defines:' &&
      section[levels[2]] == 'flutter_soloud:';
}

bool? _parseBool(String? raw) {
  if (raw == null) return null;
  final normalized = raw.trim().toLowerCase();
  if (normalized == 'true' || normalized == '1') return true;
  if (normalized == 'false' || normalized == '0') return false;
  return null;
}

/// Resolves the Xiph prebuild archive target for the current host OS and CPU.
///
/// Returns `null` on unsupported host operating systems or architectures.
PrebuildTarget? resolveHostTarget({
  String? operatingSystem,
  String? archOverride,
}) {
  final os = operatingSystem ?? Platform.operatingSystem;
  switch (os) {
    case 'macos':
      return const PrebuildTarget(
        subDir: 'macos',
        archiveName: 'xiph-macos.tar.gz',
        isZip: false,
        validator: _hasMacosLibs,
      );
    case 'windows':
      final arch = archOverride ?? _detectWindowsArch();
      if (arch != 'x64' && arch != 'arm64') return null;
      return PrebuildTarget(
        subDir: 'windows/$arch',
        archiveName: 'xiph-windows-$arch.zip',
        isZip: true,
        validator: _hasWindowsLibs,
      );
    case 'linux':
      final arch = archOverride ?? _detectLinuxArch();
      if (arch != 'x64' && arch != 'arm64') return null;
      return PrebuildTarget(
        subDir: 'linux/$arch',
        archiveName: 'xiph-linux-$arch.tar.gz',
        isZip: false,
        validator: _hasLinuxLibs,
      );
    default:
      return null;
  }
}

/// Resolves the VST3 prebuild archive target for the current host OS and CPU.
///
/// Returns `null` on unsupported host operating systems or architectures.
PrebuildTarget? resolveVst3HostTarget({
  String? operatingSystem,
  String? archOverride,
}) {
  final os = operatingSystem ?? Platform.operatingSystem;
  switch (os) {
    case 'macos':
      return const PrebuildTarget(
        subDir: 'macos',
        archiveName: 'vst3-macos.tar.gz',
        isZip: false,
        validator: _hasUnixVst3Lib,
      );
    case 'linux':
      final arch = archOverride ?? _detectLinuxArch();
      if (arch != 'x64' && arch != 'arm64') return null;
      return PrebuildTarget(
        subDir: 'linux/$arch',
        archiveName: 'vst3-linux-$arch.tar.gz',
        isZip: false,
        validator: _hasUnixVst3Lib,
      );
    case 'windows':
      final arch = archOverride ?? _detectWindowsArch();
      if (arch != 'x64' && arch != 'arm64') return null;
      return PrebuildTarget(
        subDir: 'windows/$arch',
        archiveName: 'vst3-windows-$arch.zip',
        isZip: true,
        validator: _hasWindowsVst3Lib,
      );
    default:
      return null;
  }
}

String _detectWindowsArch() {
  final envArch =
      (Platform.environment['PROCESSOR_ARCHITECTURE'] ??
              Platform.environment['PROCESSOR_ARCHITEW6432'] ??
              '')
          .toLowerCase();
  if (envArch.contains('arm64') || envArch.contains('aarch64')) return 'arm64';
  if (envArch.contains('amd64') || envArch.contains('x64')) return 'x64';
  return _archFromPlatformVersion();
}

String _detectLinuxArch() {
  final fromVersion = _archFromPlatformVersion();
  if (fromVersion != 'unknown') return fromVersion;
  try {
    final result = Process.runSync('uname', const ['-m']);
    if (result.exitCode != 0) return 'unknown';
    final machine = result.stdout.toString().trim().toLowerCase();
    if (machine == 'aarch64' || machine == 'arm64') return 'arm64';
    if (machine == 'x86_64' || machine == 'amd64') return 'x64';
  } on ProcessException {
    return 'unknown';
  }
  return 'unknown';
}

String _archFromPlatformVersion() {
  final version = Platform.version.toLowerCase();
  if (version.contains('arm64') || version.contains('aarch64')) return 'arm64';
  if (version.contains('x64') || version.contains('x86_64')) return 'x64';
  return 'unknown';
}

/// Returns whether [dir] contains the required Xiph C header files.
bool hasXiphHeaders(Directory dir) =>
    File('${dir.path}/ogg/ogg.h').existsSync() &&
    File('${dir.path}/ogg/config_types.h').existsSync() &&
    File('${dir.path}/vorbis/codec.h').existsSync() &&
    File('${dir.path}/opus/opus.h').existsSync() &&
    File('${dir.path}/FLAC/all.h').existsSync();

/// Returns whether [dir] contains the required VST3 hosting header files.
bool hasVst3Headers(Directory dir) =>
    File('${dir.path}/pluginterfaces/vst/ivstaudioprocessor.h').existsSync() &&
    File('${dir.path}/public.sdk/source/vst/hosting/module.h').existsSync();

bool _hasMacosLibs(Directory dir) =>
    xiphLibraries.every((lib) => File('${dir.path}/lib$lib.a').existsSync());

bool _hasWindowsLibs(Directory dir) => xiphLibraries.every(
  (lib) =>
      File('${dir.path}/$lib.dll').existsSync() &&
      File('${dir.path}/$lib.lib').existsSync(),
);

bool _hasLinuxLibs(Directory dir) =>
    xiphLibraries.every((lib) => File('${dir.path}/lib$lib.so').existsSync());

bool _hasUnixVst3Lib(Directory dir) =>
    File('${dir.path}/libvst3_hosting.a').existsSync();

bool _hasWindowsVst3Lib(Directory dir) =>
    File('${dir.path}/vst3_hosting.lib').existsSync();

/// Returns whether [dir] contains a complete prebuild install matching [tag].
bool isPrebuildInstalled(
  Directory dir,
  String tag,
  bool Function(Directory dir) validator,
) {
  final marker = File('${dir.path}/$installMarkerFileName');
  if (!marker.existsSync()) return false;
  if (tag != defaultPrebuildTag) {
    final installed = marker.readAsStringSync().trim();
    if (installed != tag && 'v$installed' != tag) return false;
  }
  return validator(dir);
}

/// Pre-populates `flutter_soloud`'s Xiph (and opt-in VST3) prebuild caches.
///
/// When required archives are already installed, returns immediately with zero
/// network I/O and zero file writes. When anything is installed, backdates all
/// regular files in each modified `prebuild/` tree by 2 minutes.
Future<StageResult> stageFlutterSoloudPrebuilds({
  Directory? startDirectory,
  Uri? packageRoot,
  PrebuildTarget? target,
  PrebuildTarget? vst3Target,
  bool? enableVst3,
  String tag = defaultPrebuildTag,
  String? baseUrl,
  bool useCurl = true,
  Duration initialRetryDelay = const Duration(seconds: 2),
  DateTime? now,
}) async {
  final workspaceRoot = findWorkspaceRoot(startDirectory: startDirectory);
  final root =
      packageRoot ??
      (workspaceRoot == null
          ? null
          : _readFlutterSoloudRoot(
              File.fromUri(
                workspaceRoot.uri.resolve('.dart_tool/package_config.json'),
              ),
            ));
  if (root == null) {
    return const StageResult(
      packageRoot: null,
      downloadedInclude: false,
      downloadedPlatform: false,
      backdatedFiles: 0,
    );
  }

  final effectiveTarget = target ?? resolveHostTarget();
  if (effectiveTarget == null) {
    throw UnsupportedError(
      'Unsupported host platform for flutter_soloud prebuilds: '
      '${Platform.operatingSystem} (${Platform.version})',
    );
  }

  final effectiveEnableVst3 =
      enableVst3 ?? isVst3Enabled(workspaceRoot: workspaceRoot);
  final effectiveVst3Target = effectiveEnableVst3
      ? (vst3Target ?? resolveVst3HostTarget())
      : null;

  final xiphOutcome = await _stageGroup(
    prebuildRoot: Directory.fromUri(
      root.resolve('.dart_tool/flutter_soloud/xiph/prebuild/'),
    ),
    includeArchiveName: 'xiph-include.tar.gz',
    includeValidator: hasXiphHeaders,
    writeRootVersionFile: true,
    target: effectiveTarget,
    tag: tag,
    baseUrl: baseUrl ?? _baseUrlForTag(tag),
    useCurl: useCurl,
    initialRetryDelay: initialRetryDelay,
    now: now,
  );

  final vst3Outcome = effectiveVst3Target == null
      ? (downloadedInclude: false, downloadedPlatform: false, backdatedFiles: 0)
      : await _stageGroup(
          prebuildRoot: Directory.fromUri(
            root.resolve('.dart_tool/flutter_soloud/vst3/prebuild/'),
          ),
          includeArchiveName: 'vst3-include.tar.gz',
          includeValidator: hasVst3Headers,
          writeRootVersionFile: false,
          target: effectiveVst3Target,
          tag: tag,
          baseUrl: baseUrl ?? _baseUrlForTag(tag),
          useCurl: useCurl,
          initialRetryDelay: initialRetryDelay,
          now: now,
        );

  return StageResult(
    packageRoot: root,
    downloadedInclude: xiphOutcome.downloadedInclude,
    downloadedPlatform: xiphOutcome.downloadedPlatform,
    downloadedVst3Include: vst3Outcome.downloadedInclude,
    downloadedVst3Platform: vst3Outcome.downloadedPlatform,
    backdatedFiles: xiphOutcome.backdatedFiles + vst3Outcome.backdatedFiles,
  );
}

Future<({bool downloadedInclude, bool downloadedPlatform, int backdatedFiles})>
_stageGroup({
  required Directory prebuildRoot,
  required String includeArchiveName,
  required bool Function(Directory dir) includeValidator,
  required bool writeRootVersionFile,
  required PrebuildTarget target,
  required String tag,
  required String baseUrl,
  required bool useCurl,
  required Duration initialRetryDelay,
  required DateTime? now,
}) async {
  final includeDir = Directory('${prebuildRoot.path}/include');
  final platformDir = Directory('${prebuildRoot.path}/${target.subDir}');

  final includeReady = isPrebuildInstalled(includeDir, tag, includeValidator);
  final platformReady = isPrebuildInstalled(platformDir, tag, target.validator);
  if (includeReady && platformReady) {
    return (
      downloadedInclude: false,
      downloadedPlatform: false,
      backdatedFiles: 0,
    );
  }

  final hasCurl = useCurl && await _hasSystemCurl();
  final downloadedInclude = includeReady
      ? false
      : await _stageInclude(
          prebuildRoot: prebuildRoot,
          includeDir: includeDir,
          archiveName: includeArchiveName,
          validator: includeValidator,
          writeRootVersionFile: writeRootVersionFile,
          baseUrl: baseUrl,
          tag: tag,
          hasCurl: hasCurl,
          initialRetryDelay: initialRetryDelay,
        );

  final downloadedPlatform = platformReady
      ? false
      : await _stagePlatform(
          platformDir: platformDir,
          target: target,
          baseUrl: baseUrl,
          tag: tag,
          hasCurl: hasCurl,
          initialRetryDelay: initialRetryDelay,
        );

  final cutoff = (now ?? DateTime.now()).toUtc().subtract(_backdateOffset);
  final backdated = backdateFiles(prebuildRoot, cutoff);

  return (
    downloadedInclude: downloadedInclude,
    downloadedPlatform: downloadedPlatform,
    backdatedFiles: backdated,
  );
}

/// Recursively sets `lastModified` to [timestamp] on all regular files under
/// [root], skipping symbolic links so symlinked libraries are never touched.
int backdateFiles(Directory root, DateTime timestamp) {
  if (!root.existsSync()) return 0;
  var updated = 0;
  for (final entity in root.listSync(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    entity.setLastModifiedSync(timestamp);
    updated++;
  }
  return updated;
}

String _baseUrlForTag(String tag) => tag == defaultPrebuildTag
    ? 'https://github.com/$prebuildRepository/releases/latest/download'
    : 'https://github.com/$prebuildRepository/releases/download/$tag';

Future<bool> _stageInclude({
  required Directory prebuildRoot,
  required Directory includeDir,
  required String archiveName,
  required bool Function(Directory dir) validator,
  required bool writeRootVersionFile,
  required String baseUrl,
  required String tag,
  required bool hasCurl,
  required Duration initialRetryDelay,
}) async {
  final url = '$baseUrl/$archiveName';
  stdout.writeln(
    '[stage_flutter_soloud_prebuilds] Downloading $archiveName from $url...',
  );
  final resolvedTag = await _downloadAndInstall(
    url: url,
    parent: prebuildRoot,
    target: includeDir,
    tag: tag,
    isZip: false,
    validator: validator,
    hasCurl: hasCurl,
    initialRetryDelay: initialRetryDelay,
  );
  if (!isPrebuildInstalled(includeDir, tag, validator)) {
    throw StateError(
      'Downloaded headers from $url, but validation failed in '
      '${includeDir.path}.',
    );
  }
  if (writeRootVersionFile) {
    final tagToWrite = resolvedTag ?? tag;
    File('${prebuildRoot.path}/$prebuildVersionFileName')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('$tagToWrite\n');
  }
  return true;
}

Future<bool> _stagePlatform({
  required Directory platformDir,
  required PrebuildTarget target,
  required String baseUrl,
  required String tag,
  required bool hasCurl,
  required Duration initialRetryDelay,
}) async {
  final url = '$baseUrl/${target.archiveName}';
  stdout.writeln(
    '[stage_flutter_soloud_prebuilds] Downloading ${target.archiveName} '
    'from $url...',
  );
  await _downloadAndInstall(
    url: url,
    parent: platformDir.parent,
    target: platformDir,
    tag: tag,
    isZip: target.isZip,
    validator: target.validator,
    hasCurl: hasCurl,
    initialRetryDelay: initialRetryDelay,
  );
  if (!isPrebuildInstalled(platformDir, tag, target.validator)) {
    throw StateError(
      'Downloaded prebuilt libraries from $url, but validation failed in '
      '${platformDir.path}.',
    );
  }
  return true;
}

Future<String?> _downloadAndInstall({
  required String url,
  required Directory parent,
  required Directory target,
  required String tag,
  required bool isZip,
  required bool Function(Directory dir) validator,
  required bool hasCurl,
  required Duration initialRetryDelay,
}) async {
  parent.createSync(recursive: true);
  final staging = parent.createTempSync('.staging-');
  try {
    final extracted = Directory('${staging.path}/archive')..createSync();
    final resolvedTag = await _downloadAndExtract(
      url: url,
      destination: extracted,
      isZip: isZip,
      hasCurl: hasCurl,
      initialRetryDelay: initialRetryDelay,
    );
    if (!validator(extracted)) {
      throw StateError(
        'Extracted archive from $url is missing expected files in '
        '${extracted.path}.',
      );
    }
    _moveIntoPlace(
      staged: extracted,
      target: target,
      stagingPrefix: staging.path,
      tag: tag,
      validator: validator,
      resolvedTag: resolvedTag,
    );
    return resolvedTag;
  } finally {
    if (staging.existsSync()) {
      staging.deleteSync(recursive: true);
    }
  }
}

void _moveIntoPlace({
  required Directory staged,
  required Directory target,
  required String stagingPrefix,
  required String tag,
  required bool Function(Directory dir) validator,
  String? resolvedTag,
}) {
  final installedTag = resolvedTag ?? tag;
  File(
    '${staged.path}/$prebuildVersionFileName',
  ).writeAsStringSync('$installedTag\n');
  File(
    '${staged.path}/$installMarkerFileName',
  ).writeAsStringSync('$installedTag\n');

  FileSystemException? lastError;
  for (var attempt = 0; attempt < 5; attempt++) {
    if (isPrebuildInstalled(target, tag, validator)) return;
    try {
      staged.renameSync(target.path);
      return;
    } on FileSystemException catch (error) {
      lastError = error;
    }
    if (isPrebuildInstalled(target, tag, validator)) return;
    try {
      target.renameSync('$stagingPrefix.replaced$attempt');
    } on FileSystemException catch (error) {
      lastError = error;
    }
  }
  if (!isPrebuildInstalled(target, tag, validator) && lastError != null) {
    throw lastError;
  }
}

Future<bool> _hasSystemCurl() async {
  try {
    final result = await Process.run('curl', const ['--version']);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

Future<String?> _downloadAndExtract({
  required String url,
  required Directory destination,
  required bool isZip,
  required bool hasCurl,
  required Duration initialRetryDelay,
}) async {
  final ext = isZip ? 'zip' : 'tar.gz';
  final tempFile = File(
    '${destination.path}/dl_${DateTime.now().microsecondsSinceEpoch}.$ext',
  );
  try {
    final resolvedTag = await _downloadWithRetries(
      url: url,
      tempFile: tempFile,
      hasCurl: hasCurl,
      initialRetryDelay: initialRetryDelay,
    );
    await _extractArchive(
      archive: tempFile,
      destination: destination,
      isZip: isZip,
    );
    return resolvedTag;
  } finally {
    _deleteIfExists(tempFile);
  }
}

Future<String?> _downloadWithRetries({
  required String url,
  required File tempFile,
  required bool hasCurl,
  required Duration initialRetryDelay,
}) async {
  Object? lastError;
  for (var attempt = 1; attempt <= _maxDownloadAttempts; attempt++) {
    _deleteIfExists(tempFile);
    if (attempt > 1) {
      final delay = initialRetryDelay * (1 << (attempt - 2));
      stdout.writeln(
        '[stage_flutter_soloud_prebuilds] Retrying $url '
        '(attempt $attempt/$_maxDownloadAttempts) in '
        '${delay.inMilliseconds}ms after: $lastError',
      );
      await Future<void>.delayed(delay);
    }

    if (hasCurl) {
      final curlAttempt = await _tryDownloadWithCurl(url, tempFile);
      if (curlAttempt.succeeded) return curlAttempt.resolvedTag;
      lastError = curlAttempt.error;
      _deleteIfExists(tempFile);
    }

    try {
      return await _downloadWithHttpClient(url, tempFile);
    } on Object catch (error) {
      lastError = error;
    }
  }
  throw HttpException(
    'Failed to download prebuilt libraries from $url after '
    '$_maxDownloadAttempts attempts (last error: $lastError).',
    uri: Uri.parse(url),
  );
}

Future<({bool succeeded, String? resolvedTag, Object? error})>
_tryDownloadWithCurl(String url, File tempFile) async {
  try {
    final result = await Process.run('curl', [
      '-f',
      '-s',
      '-S',
      '-L',
      '--retry',
      '3',
      '--retry-delay',
      '2',
      '--connect-timeout',
      '15',
      '-m',
      '60',
      '-A',
      _browserUserAgent,
      '-H',
      'Accept: $_browserAcceptHeader',
      '-w',
      '\n%{url_effective}',
      '-o',
      tempFile.path,
      url,
    ]);
    if (result.exitCode == 0 &&
        tempFile.existsSync() &&
        tempFile.lengthSync() > 0) {
      final match = _releaseTagRegex.firstMatch(result.stdout.toString());
      return (succeeded: true, resolvedTag: match?.group(1), error: null);
    }
    return (
      succeeded: false,
      resolvedTag: null,
      error: 'curl exit ${result.exitCode}: ${result.stderr.toString().trim()}',
    );
  } on ProcessException catch (error) {
    return (succeeded: false, resolvedTag: null, error: error);
  }
}

Future<String?> _downloadWithHttpClient(String url, File file) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = _browserUserAgent;
  var timedOut = false;
  final timer = Timer(_downloadDeadline, () {
    timedOut = true;
    client.close(force: true);
  });
  try {
    final uri = Uri.parse(url);
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 15));
    request.headers.set(HttpHeaders.acceptHeader, _browserAcceptHeader);
    request.headers.set(HttpHeaders.acceptLanguageHeader, 'en-US,en;q=0.9');
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'HTTP ${response.statusCode} (${response.reasonPhrase})',
        uri: uri,
      );
    }
    final resolvedTag = _extractRedirectTag(response.redirects);
    await response.pipe(file.openWrite());
    if (!file.existsSync() || file.lengthSync() == 0) {
      throw const FileSystemException('Downloaded file is empty');
    }
    return resolvedTag;
  } catch (_) {
    if (timedOut) {
      throw TimeoutException(
        'Download not complete within ${_downloadDeadline.inSeconds}s',
        _downloadDeadline,
      );
    }
    rethrow;
  } finally {
    timer.cancel();
    client.close();
  }
}

String? _extractRedirectTag(List<RedirectInfo> redirects) {
  for (final redirect in redirects) {
    final match = _releaseTagRegex.firstMatch(redirect.location.toString());
    if (match != null) return match.group(1);
  }
  return null;
}

Future<void> _extractArchive({
  required File archive,
  required Directory destination,
  required bool isZip,
}) async {
  if (isZip && Platform.isWindows) {
    final tarRes = await Process.run('tar', [
      '-xf',
      archive.path,
      '-C',
      destination.path,
    ]);
    if (tarRes.exitCode == 0) return;
    final command =
        'Expand-Archive -Path "${archive.path}" '
        '-DestinationPath "${destination.path}" -Force';
    final psRes = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      command,
    ]);
    if (psRes.exitCode == 0) return;
    throw ProcessException(
      'powershell',
      const ['Expand-Archive'],
      psRes.stderr.toString(),
      psRes.exitCode,
    );
  }
  final res = await Process.run('tar', [
    '-xzf',
    archive.path,
    '-C',
    destination.path,
  ]);
  if (res.exitCode != 0) {
    throw ProcessException(
      'tar',
      ['-xzf', archive.path, '-C', destination.path],
      res.stderr.toString(),
      res.exitCode,
    );
  }
}

void _deleteIfExists(File file) {
  if (!file.existsSync()) return;
  try {
    file.deleteSync();
  } on FileSystemException {
    // Best-effort cleanup of temporary download files.
  }
}
