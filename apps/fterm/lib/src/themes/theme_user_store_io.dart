import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:termui/termui.dart' show TerminalColorTheme;

import '../desktop_config_path_io.dart';
import '../safe_filename.dart';
import 'ghostty_theme_parser.dart';
import 'theme_catalog_models.dart';
import 'theme_user_store.dart';

/// Creates the `dart:io` [ThemeUserStore] for [environment] and OS polarity.
///
/// When [themesDirectoryOverride] is omitted and `FLUTTER_TEST` is present in
/// [environment] (or [Platform.environment]), returns [NoopThemeUserStore] so
/// `flutter test` never reads or writes `~/.config/fterm/themes` or
/// `%APPDATA%\fterm\themes`.
ThemeUserStore createPlatformThemeUserStore({
  Map<String, String>? environment,
  bool? isWindows,
  Directory? themesDirectoryOverride,
  Duration watchDebounce = defaultThemeWatchDebounce,
}) {
  if (themesDirectoryOverride != null) {
    return IoThemeUserStore(
      directory: themesDirectoryOverride,
      watchDebounce: watchDebounce,
    );
  }
  final env = environment ?? Platform.environment;
  if (env.containsKey('FLUTTER_TEST')) {
    return const NoopThemeUserStore();
  }
  final resolved = resolveDesktopThemesDirectoryPath(
    environment: env,
    isWindows: isWindows,
  );
  if (resolved == null) {
    return const NoopThemeUserStore();
  }
  return IoThemeUserStore(
    directory: Directory(resolved),
    watchDebounce: watchDebounce,
  );
}

/// Resolves `${XDG_CONFIG_HOME:-~/.config}/fterm/themes` on macOS/Linux or
/// `%APPDATA%\fterm\themes` (falling back to
/// `%USERPROFILE%\AppData\Roaming\fterm\themes`) on Windows, returning `null`
/// when no suitable configuration root is set in [environment].
String? resolveDesktopThemesDirectoryPath({
  Map<String, String>? environment,
  bool? isWindows,
}) => resolveDesktopConfigPath(
  segments: const <String>['themes'],
  environment: environment,
  isWindows: isWindows,
);

/// Returns `true` when [pathOrName] has a non-dotfile basename with an
/// accepted user theme extension (extensionless, `.ghostty`, `.theme`,
/// `.conf`, `.json`, or a dotted Ghostty theme name such as `Hopscotch.256` or
/// `🇺🇸 U.S. Navy`).
bool isSupportedUserThemeFilename(String pathOrName) =>
    isSupportedThemeFilename(
      p.basename(pathOrName),
      allowedExtensions: knownUserThemeExtensions,
    );

/// Asynchronous filesystem-backed [ThemeUserStore] for desktop platforms.
///
/// Scans `${XDG_CONFIG_HOME:-~/.config}/fterm/themes` (or
/// `%APPDATA%\fterm\themes`) in sorted
/// filename order, ignores dotfiles, subdirectories, and symlinks, enforces
/// pre-read byte and entry count caps, and lazily watches the directory with
/// debounced [ThemeDirectoryChange] notifications.
final class IoThemeUserStore implements MergeableThemeUserStore {
  /// Root directory scanned and watched for user theme files.
  final Directory directory;

  /// Debounce interval applied to filesystem watch events.
  final Duration watchDebounce;

  /// Optional watch event stream override for deterministic testing.
  final Stream<({String path, String? destination})> Function(Directory dir)?
  watchDirectory;

  final Set<_ThemeDirectoryWatchSession> _activeWatchers =
      <_ThemeDirectoryWatchSession>{};
  Future<void> _operationQueue = Future<void>.value();
  Map<String, String> _looseFileById = <String, String>{};
  bool _hasScanned = false;
  bool _disposed = false;

  /// Creates an [IoThemeUserStore] rooted at [directory].
  IoThemeUserStore({
    required this.directory,
    this.watchDebounce = defaultThemeWatchDebounce,
    this.watchDirectory,
  });

  @override
  String get themesDirectoryPath => directory.path;

  @override
  Future<void> ensureDirectory() => _enqueue(() async {
    if (_disposed) {
      throw StateError('ThemeUserStore has been disposed.');
    }
    await _ensureThemesDirectoryAsync();
    if (_disposed) {
      throw StateError('ThemeUserStore has been disposed.');
    }
  });

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _operationQueue = _operationQueue.catchError((Object _) {}).then((_) async {
      try {
        completer.complete(await action());
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  @override
  Future<ThemeUserLoadResult> loadUserThemes() =>
      _enqueue(_loadUserThemesUnlocked);

  Future<ThemeUserLoadResult> _loadUserThemesUnlocked() async {
    if (_disposed) return const ThemeUserLoadResult.empty();
    final dirType = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (_disposed) return const ThemeUserLoadResult.empty();
    if (dirType == .notFound) {
      _looseFileById = <String, String>{};
      _hasScanned = true;
      return const ThemeUserLoadResult.empty();
    }
    if (dirType == .link) {
      _looseFileById = <String, String>{};
      _hasScanned = false;
      return ThemeUserLoadResult(
        entries: const <ThemeCatalogEntry>[],
        warnings: <String>[
          'Refusing to scan symlinked themes directory: ${directory.path}',
        ],
        degraded: true,
      );
    }
    if (dirType != .directory) {
      _looseFileById = <String, String>{};
      _hasScanned = false;
      return ThemeUserLoadResult(
        entries: const <ThemeCatalogEntry>[],
        warnings: <String>['Themes path is not a directory: ${directory.path}'],
        degraded: true,
      );
    }

    final files = await _listSortedThemeFiles();
    if (_disposed) return const ThemeUserLoadResult.empty();
    final state = _ScanState();
    for (final (:file, :baseName) in files) {
      if (_disposed) return const ThemeUserLoadResult.empty();
      if (state.isAtEntryLimit) {
        state.warnEntryLimitOnce();
        break;
      }
      await _scanFile(file, baseName, state);
    }
    if (_disposed) return const ThemeUserLoadResult.empty();

    _looseFileById = state.looseFileById;
    _hasScanned = true;
    return ThemeUserLoadResult(
      entries: state.entries,
      warnings: state.warnings,
    );
  }

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async {
    final safeName = _validateImportFilename(filename);
    final isJson = p.extension(safeName).toLowerCase() == '.json';
    final imported = parseImportedUserThemeBytes(
      safeName,
      bytes,
      jsonBundleCanDelete: false,
    );

    return _enqueue(() async {
      if (_disposed) {
        throw StateError('ThemeUserStore has been disposed.');
      }
      await _ensureThemesDirectoryAsync();
      if (_disposed) {
        throw StateError('ThemeUserStore has been disposed.');
      }
      final supersededPath = isJson
          ? null
          : await _resolveDeletableLooseFile(imported.single.id);
      if (_disposed) {
        throw StateError('ThemeUserStore has been disposed.');
      }
      final targetPath = p.join(directory.path, safeName);
      await _rejectSymlinkAsync(targetPath);
      if (_disposed) {
        throw StateError('ThemeUserStore has been disposed.');
      }
      await File(targetPath).writeAsBytes(bytes, flush: true);
      _hasScanned = false;
      if (supersededPath != null) {
        await _deleteSupersededLooseFile(supersededPath, targetPath);
      }
      return List<ThemeCatalogEntry>.unmodifiable(imported);
    });
  }

  @override
  Future<int> mergeUserThemes(List<ThemeCatalogEntry> entries) async {
    if (entries.isEmpty) return 0;
    return _enqueue(() => _mergeUserThemesUnlocked(entries));
  }

  Future<int> _mergeUserThemesUnlocked(List<ThemeCatalogEntry> entries) async {
    _throwIfDisposed();
    await _ensureThemesDirectoryAsync();
    _throwIfDisposed();
    final bundlePath = p.join(directory.path, 'user_themes.json');
    await _rejectSymlinkAsync(bundlePath);
    _throwIfDisposed();

    // Read only existing user_themes.json entries so unrelated loose
    // .ghostty/.theme files are never duplicated into user_themes.json.
    final existingBundle = await _readExistingUserThemesBundle(bundlePath);
    final mergedById = <String, ThemeCatalogEntry>{
      for (final entry in existingBundle) entry.id: entry,
      for (final entry in entries) entry.id: entry,
    };
    final supersededLoosePaths = await _collectSupersededLoosePaths(entries);
    final bytes = _encodeCheckedMergedBundle(mergedById.values);

    await File(bundlePath).writeAsBytes(bytes, flush: true);
    _hasScanned = false;
    for (final loosePath in supersededLoosePaths) {
      await _deleteSupersededLooseFile(loosePath, bundlePath);
    }
    return entries.length;
  }

  void _throwIfDisposed() {
    if (_disposed) {
      throw StateError('ThemeUserStore has been disposed.');
    }
  }

  Future<List<String>> _collectSupersededLoosePaths(
    List<ThemeCatalogEntry> entries,
  ) async {
    final paths = <String>[];
    for (final entry in entries) {
      final loosePath = await _resolveDeletableLooseFile(entry.id);
      _throwIfDisposed();
      if (loosePath != null) paths.add(loosePath);
    }
    return paths;
  }

  Uint8List _encodeCheckedMergedBundle(Iterable<ThemeCatalogEntry> entries) {
    final payload =
        '${encodeThemeBundleJson(entries: entries, pretty: true)}\n';
    final bytes = Uint8List.fromList(utf8.encode(payload));
    if (bytes.length > maxThemeBundleBytes) {
      throw ThemeStoreQuotaException(
        'Merged user_themes.json (${bytes.length} bytes) exceeds the '
        '$maxThemeBundleBytes-byte limit.',
        byteLength: bytes.length,
        maxBytes: maxThemeBundleBytes,
      );
    }
    return bytes;
  }

  Future<List<ThemeCatalogEntry>> _readExistingUserThemesBundle(
    String bundlePath,
  ) async {
    final type = await FileSystemEntity.type(bundlePath, followLinks: false);
    if (type != .file) return const <ThemeCatalogEntry>[];
    final rawBytes = await File(bundlePath).readAsBytes();
    if (rawBytes.length > maxThemeBundleBytes) {
      return const <ThemeCatalogEntry>[];
    }
    try {
      final raw = utf8.decode(rawBytes);
      return parseThemeBundleJson(raw, source: .user, canDelete: false).entries;
    } on FormatException {
      return const <ThemeCatalogEntry>[];
    }
  }

  Future<void> _deleteSupersededLooseFile(
    String supersededPath,
    String targetPath,
  ) async {
    try {
      if (await FileSystemEntity.identical(supersededPath, targetPath)) {
        return;
      }
      await File(supersededPath).delete();
    } on PathNotFoundException {
      // Already removed concurrently.
    }
  }

  @override
  Future<bool> deleteUserTheme(String id) => _enqueue(() async {
    if (_disposed) return false;
    final path = await _resolveDeletableLooseFile(id);
    if (_disposed || path == null) return false;
    try {
      await File(path).delete();
    } on PathNotFoundException {
      _looseFileById.remove(id);
      return false;
    }
    _looseFileById.remove(id);
    return true;
  });

  Future<String?> _resolveDeletableLooseFile(String id) async {
    if (!await _isRealThemesDirectory()) return null;
    var rescanned = false;
    if (!_hasScanned || !_looseFileById.containsKey(id)) {
      await _loadUserThemesUnlocked();
      rescanned = true;
    }
    final path = await _verifiedLooseFilePath(id);
    if (path != null || rescanned || _disposed) return path;
    await _loadUserThemesUnlocked();
    return _verifiedLooseFilePath(id);
  }

  Future<bool> _isRealThemesDirectory() async {
    final dirType = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (_disposed || dirType != .directory) {
      _looseFileById = <String, String>{};
      _hasScanned = false;
      return false;
    }
    return true;
  }

  Future<String?> _verifiedLooseFilePath(String id) async {
    if (_disposed) return null;
    final path = _looseFileById[id];
    if (path == null) return null;
    final entityType = await FileSystemEntity.type(path, followLinks: false);
    if (_disposed) return null;
    if (entityType != .file) {
      _looseFileById.remove(id);
      return null;
    }
    return path;
  }

  @override
  Stream<ThemeDirectoryChange> watchChanges() {
    if (_disposed) {
      return const Stream<ThemeDirectoryChange>.empty();
    }
    late final _ThemeDirectoryWatchSession session;
    session = _ThemeDirectoryWatchSession(
      directory: directory,
      debounce: watchDebounce,
      ensureDirectory: _ensureThemesDirectoryAsync,
      watchDirectory: watchDirectory,
      onClosed: () => _activeWatchers.remove(session),
    );
    _activeWatchers.add(session);
    return session.stream;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final sessions = [..._activeWatchers];
    _activeWatchers.clear();
    for (final session in sessions) {
      unawaited(session.close());
    }
  }

  Future<List<({File file, String baseName})>> _listSortedThemeFiles() async {
    final files = <({File file, String baseName})>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final baseName = p.basename(entity.path);
      if (isSupportedThemeFilename(
        baseName,
        allowedExtensions: knownUserThemeExtensions,
      )) {
        files.add((file: entity, baseName: baseName));
      }
    }
    files.sort((a, b) => a.baseName.compareTo(b.baseName));
    return files;
  }

  Future<void> _scanFile(File file, String baseName, _ScanState state) async {
    final entityType = await FileSystemEntity.type(
      file.path,
      followLinks: false,
    );
    if (entityType != .file) {
      return;
    }
    final isJson = p.extension(baseName).toLowerCase() == '.json';
    if (!isJson && !_consumeLooseFileSlot(baseName, state)) {
      return;
    }
    final maxBytes = isJson ? maxThemeBundleBytes : maxLooseThemeBytes;
    final content = await _readBoundedUtf8(file, baseName, maxBytes, state);
    if (content == null) return;

    if (isJson) {
      _loadJsonBundle(baseName, content, state);
    } else {
      _loadLooseTheme(file.path, baseName, content, state);
    }
  }

  bool _consumeLooseFileSlot(String baseName, _ScanState state) {
    if (state.looseFileCount >= maxLooseThemeFiles) {
      if (!state.looseFileLimitWarned) {
        state.looseFileLimitWarned = true;
        state.warnings.add(
          'Skipped "$baseName" and subsequent loose theme files: exceeded '
          '$maxLooseThemeFiles loose theme file limit.',
        );
      }
      return false;
    }
    state.looseFileCount++;
    return true;
  }

  Future<String?> _readBoundedUtf8(
    File file,
    String baseName,
    int maxBytes,
    _ScanState state,
  ) async {
    final stat = await file.stat();
    if (stat.size > maxBytes) {
      state.warnings.add(
        'Skipped "$baseName": size ${stat.size} bytes exceeds '
        '$maxBytes-byte limit.',
      );
      return null;
    }
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (error) {
      state.warnings.add('Skipped "$baseName": ${error.message}');
      return null;
    }
    if (bytes.length > maxBytes) {
      state.warnings.add(
        'Skipped "$baseName": size ${bytes.length} bytes exceeds '
        '$maxBytes-byte limit.',
      );
      return null;
    }
    try {
      return utf8.decode(bytes);
    } on FormatException catch (error) {
      state.warnings.add(
        'Skipped "$baseName": invalid UTF-8 (${error.message}).',
      );
      return null;
    }
  }

  void _loadJsonBundle(String baseName, String content, _ScanState state) {
    final ParsedThemeBundle parsed;
    try {
      parsed = parseThemeBundleJson(content, source: .user, canDelete: false);
    } on FormatException catch (error) {
      state.warnings.add('Skipped "$baseName": ${error.message}');
      return;
    }
    state.warnings.addAll(parsed.warnings);
    for (final entry in parsed.entries) {
      if (state.isAtEntryLimit) {
        state.warnEntryLimitOnce();
        break;
      }
      if (!state.seenIds.add(entry.id)) {
        state.warnings.add(
          'Duplicate user theme id "${entry.id}" in "$baseName" skipped.',
        );
        continue;
      }
      state.entries.add(entry);
    }
  }

  void _loadLooseTheme(
    String filePath,
    String baseName,
    String content,
    _ScanState state,
  ) {
    final stem = _stripThemeExtension(baseName);
    final id = 'user:${normalizeThemeSlug(stem)}';
    final theme = _tryParseLooseTheme(baseName, content, id, stem, state);
    if (theme == null) return;
    if (!state.seenIds.add(id)) {
      state.warnings.add(
        'Duplicate user theme id "$id" in "$baseName" skipped.',
      );
      return;
    }
    state.entries.add(
      ThemeCatalogEntry.fromTheme(theme: theme, source: .user, canDelete: true),
    );
    state.looseFileById[id] = filePath;
  }

  TerminalColorTheme? _tryParseLooseTheme(
    String baseName,
    String content,
    String id,
    String stem,
    _ScanState state,
  ) {
    try {
      return GhosttyThemeParser.parse(content, id: id, name: stem);
    } on FormatException catch (error) {
      state.warnings.add('Skipped "$baseName": ${error.message}');
      return null;
    }
  }

  String _validateImportFilename(String raw) {
    final trimmed = validateSafeChildFilename(raw);
    if (!isSupportedUserThemeFilename(trimmed)) {
      throw FormatException('Unsupported theme filename extension: "$raw".');
    }
    if (_stripThemeExtension(trimmed).isEmpty) {
      throw FormatException('Theme filename stem must not be empty: "$raw".');
    }
    return trimmed;
  }

  static String _stripThemeExtension(String baseName) =>
      stripKnownThemeExtension(
        baseName,
        knownExtensions: knownUserThemeExtensions,
      ).trim();

  Future<void> _ensureThemesDirectoryAsync() async {
    if (_disposed) return;
    final dirType = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (_disposed) return;
    if (dirType == .link) {
      throw FileSystemException(
        'Refusing to use symlinked themes directory.',
        directory.path,
      );
    }
    if (dirType == .notFound) {
      await directory.create(recursive: true);
    } else if (dirType != .directory) {
      throw FileSystemException(
        'Themes path exists and is not a directory.',
        directory.path,
      );
    }
  }

  static Future<void> _rejectSymlinkAsync(String path) async {
    final entityType = await FileSystemEntity.type(path, followLinks: false);
    if (entityType == .link) {
      throw FileSystemException('Refusing to access symlinked path.', path);
    }
  }
}

final class _ScanState {
  final List<ThemeCatalogEntry> entries = <ThemeCatalogEntry>[];
  final List<String> warnings = <String>[];
  final Set<String> seenIds = <String>{};
  final Map<String, String> looseFileById = <String, String>{};
  int looseFileCount = 0;
  bool entryLimitWarned = false;
  bool looseFileLimitWarned = false;

  bool get isAtEntryLimit => entries.length >= maxUserThemeEntries;

  void warnEntryLimitOnce() {
    if (entryLimitWarned) return;
    entryLimitWarned = true;
    warnings.add(
      'Stopped loading user themes after reaching the '
      '$maxUserThemeEntries-entry limit.',
    );
  }
}

final class _ThemeDirectoryWatchSession {
  final Directory directory;
  final Duration debounce;
  final Future<void> Function() ensureDirectory;
  final Stream<({String path, String? destination})> Function(Directory dir)?
  watchDirectory;
  final void Function() onClosed;

  late final StreamController<ThemeDirectoryChange> _controller =
      StreamController<ThemeDirectoryChange>(onListen: _start, onCancel: close);

  StreamSubscription<({String path, String? destination})>? _subscription;
  Timer? _debounceTimer;
  final Set<String> _pendingPaths = <String>{};
  bool _closed = false;

  _ThemeDirectoryWatchSession({
    required this.directory,
    required this.debounce,
    required this.ensureDirectory,
    required this.watchDirectory,
    required this.onClosed,
  });

  Stream<ThemeDirectoryChange> get stream => _controller.stream;

  void _start() {
    if (watchDirectory case final override?) {
      _attachWatchStream(override(directory));
      return;
    }
    unawaited(_startAsync());
  }

  void _attachWatchStream(Stream<({String path, String? destination})> stream) {
    _subscription = stream.listen(
      _handleEvent,
      onError: (Object error, StackTrace stackTrace) {
        if (!_closed && !_controller.isClosed) {
          _controller.addError(error, stackTrace);
        }
      },
      onDone: () => unawaited(close()),
    );
  }

  Future<void> _startAsync() async {
    try {
      await ensureDirectory();
      if (_closed) return;
      _attachWatchStream(
        directory.watch().map(
          (event) => (
            path: event.path,
            destination: event is FileSystemMoveEvent
                ? event.destination
                : null,
          ),
        ),
      );
    } on Object catch (error, stackTrace) {
      if (!_closed && !_controller.isClosed) {
        _controller.addError(error, stackTrace);
        await close();
      }
    }
  }

  void _handleEvent(({String path, String? destination}) event) {
    if (_closed) return;
    var matched = false;
    if (isSupportedUserThemeFilename(event.path)) {
      _pendingPaths.add(event.path);
      matched = true;
    }
    if (event.destination case final destination?
        when isSupportedUserThemeFilename(destination)) {
      _pendingPaths.add(destination);
      matched = true;
    }
    if (!matched) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, _flushPending);
  }

  void _flushPending() {
    _debounceTimer = null;
    if (_closed || _pendingPaths.isEmpty || _controller.isClosed) return;
    final paths = [..._pendingPaths]..sort();
    _pendingPaths.clear();
    _controller.add(ThemeDirectoryChange(paths: paths));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _pendingPaths.clear();
    final sub = _subscription;
    _subscription = null;
    try {
      if (sub != null) {
        await sub.cancel();
      }
    } finally {
      onClosed();
      if (!_controller.isClosed) {
        await _controller.close();
      }
    }
  }
}
