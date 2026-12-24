import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'desktop_config_path_io.dart';
import 'private_file_io.dart';
import 'settings_storage.dart';

/// Default platform [SettingsStorage] on `dart:io` hosts.
///
/// Remains an isolated no-op store whenever `FLUTTER_TEST` is present in
/// [Platform.environment] so `flutter test` never reads or writes `~/.config`
/// or `%APPDATA%`.
final SettingsStorage platformSettingsStorage = createPlatformSettingsStorage();

/// Creates the `dart:io` [SettingsStorage] for [environment] and OS polarity.
SettingsStorage createPlatformSettingsStorage({
  Map<String, String>? environment,
  bool? isWindows,
}) {
  final env = environment ?? Platform.environment;
  if (env.containsKey('FLUTTER_TEST')) {
    return const _NoopIoSettingsStorage();
  }
  final windows = isWindows ?? Platform.isWindows;
  final path = resolveDesktopSettingsFilePath(
    environment: env,
    isWindows: windows,
  );
  if (path == null) {
    return const _NoopIoSettingsStorage();
  }
  final legacyPath = resolveLegacyDesktopSettingsFilePath(
    environment: env,
    isWindows: windows,
  );
  return FileSettingsStorage(
    File(path),
    legacyFile: legacyPath != null ? File(legacyPath) : null,
    isWindows: windows,
  );
}

/// Resolves `${XDG_CONFIG_HOME:-~/.config}/fterm/settings.json` on macOS/Linux
/// or `%APPDATA%\fterm\settings.json` on Windows, returning `null` when
/// no suitable configuration root is set in [environment].
String? resolveDesktopSettingsFilePath({
  Map<String, String>? environment,
  bool? isWindows,
}) => resolveDesktopConfigPath(
  segments: const <String>['settings.json'],
  environment: environment,
  isWindows: isWindows,
);

/// Resolves the legacy `${XDG_CONFIG_HOME:-~/.config}/termui_cast/settings.json`
/// path used for read-fallback migration into `fterm/settings.json`.
String? resolveLegacyDesktopSettingsFilePath({
  Map<String, String>? environment,
  bool? isWindows,
}) => resolveDesktopConfigPath(
  appFolder: 'termui_cast',
  segments: const <String>['settings.json'],
  environment: environment,
  isWindows: isWindows,
);

/// JSON file-backed [SettingsStorage] for macOS, Linux, and Windows desktops.
///
/// Caches the decoded root JSON map in memory and persists mutations
/// asynchronously through a coalescing writer without blocking the Flutter UI
/// isolate. Rejects symlinks on the settings directory, target file, and temp
/// staging files. On POSIX systems, applies mode `0700` on directory creation
/// and `0600` on temp file creation; on Windows, restricts directory ACLs to
/// the current user once on directory creation.
final class FileSettingsStorage implements BatchSettingsStorage {
  static const JsonEncoder _prettyEncoder = JsonEncoder.withIndent('  ');

  /// Backing `settings.json` file on disk.
  final File file;

  /// Optional legacy `termui_cast/settings.json` file migrated on first write.
  final File? legacyFile;

  final bool? _isWindowsOverride;
  final Map<String, String>? _environmentOverride;

  Map<String, Object?>? _cachedEntries;
  bool _dirSecured = false;
  String? _pendingPayload;
  Future<void>? _activeWrite;
  Object? _lastError;

  /// Creates a [SettingsStorage] persisted in [file].
  FileSettingsStorage(
    this.file, {
    this.legacyFile,
    bool? isWindows,
    Map<String, String>? environment,
  }) : _isWindowsOverride = isWindows,
       _environmentOverride = environment;

  bool get _isWindows => _isWindowsOverride ?? Platform.isWindows;

  /// Last filesystem or symlink rejection error encountered during an async write.
  @override
  Object? get lastError => _lastError;

  @override
  String? getItem(String key) {
    if (key == ftermWebWorkspaceResumeStorageKey) return null;
    final entry = _ensureEntriesLoaded()[key];
    return switch (entry) {
      final String s => s,
      final Map<Object?, Object?> m => jsonEncode(m),
      _ => null,
    };
  }

  @override
  void setItem(String key, String value) {
    if (key == ftermWebWorkspaceResumeStorageKey) return;
    setItems(<String, String>{key: value});
  }

  @override
  void setItems(Map<String, String> entries) {
    final filtered = <String, String>{
      for (final MapEntry(:key, :value) in entries.entries)
        if (key != ftermWebWorkspaceResumeStorageKey) key: value,
    };
    if (filtered.isEmpty) return;
    final current = _ensureEntriesLoaded();
    current.addAll(filtered);
    _pendingPayload = '${_prettyEncoder.convert(current)}\n';
    _activeWrite ??= Zone.root.run(_drainWrites);
  }

  @override
  void invalidateCache() {
    _cachedEntries = null;
    _pendingPayload = null;
  }

  @override
  Future<void> flush() async {
    while (_activeWrite != null) {
      await _activeWrite;
    }
  }

  Future<void> _drainWrites() async {
    try {
      while (_pendingPayload != null) {
        final payload = _pendingPayload!;
        _pendingPayload = null;
        try {
          await _writePayloadAsync(payload);
          _lastError = null;
        } on Object catch (e) {
          _lastError = e;
        }
      }
    } finally {
      _activeWrite = null;
    }
  }

  Future<void> _writePayloadAsync(String payload) async {
    final parentType = await FileSystemEntity.type(
      file.parent.path,
      followLinks: false,
    );
    if (parentType == .link) {
      _dirSecured = false;
      throw FileSystemException(
        'Refusing to use symlinked settings directory',
        file.parent.path,
      );
    }
    final secureParent = !_dirSecured || parentType != .directory;
    await writePrivateFileAtomicallyIo(
      file,
      Uint8List.fromList(utf8.encode(payload)),
      restrictPermissions: !_isWindows,
      secureParentDirectory: secureParent,
      environment: _environmentOverride,
      isWindows: _isWindows,
    );
    _dirSecured = true;
  }

  static bool _isSymlinkSync(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) == .link;

  Map<String, Object?> _ensureEntriesLoaded() =>
      _cachedEntries ??= _readEntriesFromDisk();

  Map<String, Object?> _readEntriesFromDisk() {
    if (_isSymlinkSync(file.parent.path) || _isSymlinkSync(file.path)) {
      return <String, Object?>{};
    }
    final File? source;
    if (file.existsSync()) {
      source = file;
    } else if (legacyFile != null &&
        !_isSymlinkSync(legacyFile!.path) &&
        legacyFile!.existsSync()) {
      source = legacyFile!;
    } else {
      source = null;
    }
    if (source == null) return <String, Object?>{};
    try {
      final Object? decoded = jsonDecode(source.readAsStringSync());
      if (decoded is Map<Object?, Object?>) {
        return <String, Object?>{
          for (final MapEntry(:key, :value) in decoded.entries)
            if (key is String) key: value,
        };
      }
    } on Object {
      // Fall back to empty map when missing, unreadable, or malformed.
    }
    return <String, Object?>{};
  }
}

final class _NoopIoSettingsStorage implements SettingsStorage {
  const _NoopIoSettingsStorage();

  @override
  String? getItem(String key) => null;

  @override
  void setItem(String key, String value) {}
}
