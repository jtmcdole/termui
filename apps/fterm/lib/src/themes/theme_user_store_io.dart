import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:termui/termui.dart' show TerminalColorTheme;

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

/// Resolves `~/.config/fterm/themes` on macOS/Linux or
/// `%APPDATA%\fterm\themes` (falling back to
/// `%USERPROFILE%\AppData\Roaming\fterm\themes`) on Windows, returning `null`
/// when no home or app-data directory is set in [environment].
String? resolveDesktopThemesDirectoryPath({
  Map<String, String>? environment,
  bool? isWindows,
}) {
  final env = environment ?? Platform.environment;
  if (isWindows ?? Platform.isWindows) {
    final appData = _nonEmptyPath(env['APPDATA']);
    if (appData != null) {
      return p.windows.join(appData, 'fterm', 'themes');
    }
    final userProfile = _nonEmptyPath(env['USERPROFILE']);
    if (userProfile != null) {
      return p.windows.join(
        userProfile,
        'AppData',
        'Roaming',
        'fterm',
        'themes',
      );
    }
    return null;
  }
  final home = _nonEmptyPath(env['HOME']);
  if (home == null) return null;
  return p.posix.join(home, '.config', 'fterm', 'themes');
}

/// Returns `true` when [pathOrName] has a non-dotfile basename with an
/// accepted user theme extension (extensionless, `.ghostty`, `.theme`,
/// `.conf`, or `.json`).
bool isSupportedUserThemeFilename(String pathOrName) {
  final base = p.basename(pathOrName);
  if (base.isEmpty || base.startsWith('.')) {
    return false;
  }
  final ext = p.extension(base).toLowerCase();
  return ext.isEmpty ||
      ext == '.ghostty' ||
      ext == '.theme' ||
      ext == '.conf' ||
      ext == '.json';
}

String? _nonEmptyPath(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

Directory _defaultThemesDirectory() {
  final resolved = resolveDesktopThemesDirectoryPath();
  if (resolved != null) {
    return Directory(resolved);
  }
  return Directory(p.join(Directory.current.path, 'themes'));
}

/// Asynchronous filesystem-backed [ThemeUserStore] for desktop platforms.
///
/// Scans `~/.config/fterm/themes` (or `%APPDATA%\fterm\themes`) in sorted
/// filename order, ignores dotfiles, subdirectories, and symlinks, enforces
/// pre-read byte and entry count caps, and lazily watches the directory with
/// debounced [ThemeDirectoryChange] notifications.
final class IoThemeUserStore implements ThemeUserStore {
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
    Directory? directory,
    this.watchDebounce = defaultThemeWatchDebounce,
    this.watchDirectory,
  }) : directory = directory ?? _defaultThemesDirectory();

  @override
  String get themesDirectoryPath => directory.path;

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
    if (dirType == FileSystemEntityType.notFound) {
      _looseFileById = <String, String>{};
      _hasScanned = true;
      return const ThemeUserLoadResult.empty();
    }
    if (dirType == FileSystemEntityType.link) {
      _looseFileById = <String, String>{};
      _hasScanned = false;
      return ThemeUserLoadResult(
        entries: const <ThemeCatalogEntry>[],
        warnings: <String>[
          'Refusing to scan symlinked themes directory: ${directory.path}',
        ],
      );
    }
    if (dirType != FileSystemEntityType.directory) {
      _looseFileById = <String, String>{};
      _hasScanned = false;
      return ThemeUserLoadResult(
        entries: const <ThemeCatalogEntry>[],
        warnings: <String>['Themes path is not a directory: ${directory.path}'],
      );
    }

    final files = await _listSortedThemeFiles();
    if (_disposed) return const ThemeUserLoadResult.empty();
    final state = _ScanState();
    for (final file in files) {
      if (_disposed) return const ThemeUserLoadResult.empty();
      if (state.isAtEntryLimit) {
        state.warnEntryLimitOnce();
        break;
      }
      await _scanFile(file, state);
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
    final maxBytes = isJson ? maxThemeBundleBytes : maxLooseThemeBytes;
    if (bytes.length > maxBytes) {
      throw ThemeStoreQuotaException(
        'Theme file "$safeName" (${bytes.length} bytes) exceeds the '
        '$maxBytes-byte limit.',
        byteLength: bytes.length,
        maxBytes: maxBytes,
      );
    }
    final content = utf8.decode(bytes);
    final imported = _parseValidatedImport(safeName, content, isJson: isJson);

    return _enqueue(() async {
      if (_disposed) {
        throw StateError('ThemeUserStore has been disposed.');
      }
      await _ensureThemesDirectoryAsync();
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
      return List<ThemeCatalogEntry>.unmodifiable(imported);
    });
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
    if (_disposed || dirType != FileSystemEntityType.directory) {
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
    if (entityType != FileSystemEntityType.file) {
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
    final sessions = _activeWatchers.toList(growable: false);
    _activeWatchers.clear();
    for (final session in sessions) {
      unawaited(session.close());
    }
  }

  Future<List<File>> _listSortedThemeFiles() async {
    final files = <File>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File && isSupportedUserThemeFilename(entity.path)) {
        files.add(entity);
      }
    }
    files.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
    return files;
  }

  Future<void> _scanFile(File file, _ScanState state) async {
    final baseName = p.basename(file.path);
    final entityType = await FileSystemEntity.type(
      file.path,
      followLinks: false,
    );
    if (entityType != FileSystemEntityType.file) {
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
    final remainingCapacity = maxUserThemeEntries - state.entries.length;
    final ParsedThemeBundle parsed;
    try {
      parsed = parseThemeBundleJson(
        content,
        source: FtermThemeSource.user,
        canDelete: false,
        maxEntries: remainingCapacity + 1,
      );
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
      ThemeCatalogEntry.fromTheme(
        theme: theme,
        source: FtermThemeSource.user,
        canDelete: true,
      ),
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

  List<ThemeCatalogEntry> _parseValidatedImport(
    String safeName,
    String content, {
    required bool isJson,
  }) {
    if (isJson) {
      final parsed = parseThemeBundleJson(
        content,
        source: FtermThemeSource.user,
        canDelete: false,
      );
      if (parsed.entries.isEmpty) {
        throw const ThemeParseException(
          'Theme bundle contains no valid themes.',
        );
      }
      return parsed.entries;
    }
    final stem = _stripThemeExtension(safeName);
    final id = 'user:${normalizeThemeSlug(stem)}';
    final theme = GhosttyThemeParser.parse(content, id: id, name: stem);
    return <ThemeCatalogEntry>[
      ThemeCatalogEntry.fromTheme(
        theme: theme,
        source: FtermThemeSource.user,
        canDelete: true,
      ),
    ];
  }

  static final RegExp _invalidFilenameChars = RegExp(r'[<>:"|?*\x00-\x1F]');
  static final RegExp _windowsReservedStem = RegExp(
    r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$',
    caseSensitive: false,
  );

  String _validateImportFilename(String raw) {
    final trimmed = raw.trim();
    final firstSegment = trimmed.split('.').first.trim();
    if (trimmed.isEmpty ||
        trimmed == '.' ||
        trimmed == '..' ||
        trimmed.startsWith('.') ||
        trimmed.contains('/') ||
        trimmed.contains('\\') ||
        _invalidFilenameChars.hasMatch(trimmed) ||
        _windowsReservedStem.hasMatch(firstSegment)) {
      throw FormatException('Invalid theme filename: "$raw".');
    }
    if (!isSupportedUserThemeFilename(trimmed)) {
      throw FormatException('Unsupported theme filename extension: "$raw".');
    }
    if (_stripThemeExtension(trimmed).isEmpty) {
      throw FormatException('Theme filename stem must not be empty: "$raw".');
    }
    return trimmed;
  }

  static String _stripThemeExtension(String baseName) {
    final ext = p.extension(baseName).toLowerCase();
    if (ext == '.ghostty' ||
        ext == '.theme' ||
        ext == '.conf' ||
        ext == '.json') {
      return baseName.substring(0, baseName.length - ext.length).trim();
    }
    return baseName.trim();
  }

  Future<void> _ensureThemesDirectoryAsync() async {
    if (_disposed) return;
    final dirType = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (_disposed) return;
    if (dirType == FileSystemEntityType.link) {
      throw FileSystemException(
        'Refusing to use symlinked themes directory.',
        directory.path,
      );
    }
    if (dirType == FileSystemEntityType.notFound) {
      await directory.create(recursive: true);
    } else if (dirType != FileSystemEntityType.directory) {
      throw FileSystemException(
        'Themes path exists and is not a directory.',
        directory.path,
      );
    }
  }

  static Future<void> _rejectSymlinkAsync(String path) async {
    final entityType = await FileSystemEntity.type(path, followLinks: false);
    if (entityType == FileSystemEntityType.link) {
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
    final paths = _pendingPaths.toList()..sort();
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
