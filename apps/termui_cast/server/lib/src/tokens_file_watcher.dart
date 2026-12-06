import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';

import 'tokens_file.dart';

/// Callback invoked whenever a watched `tokens.yaml` reloads cleanly.
typedef TokensAuthenticatorCallback =
    FutureOr<void> Function(TokenAuthenticator next);

/// Callback invoked when reloading or watching `tokens.yaml` fails.
typedef TokensWatcherErrorCallback =
    void Function(Object error, StackTrace stackTrace);

/// Watches the parent directory of a `tokens.yaml` file (plus optional reload
/// signals such as `SIGHUP`) and emits validated [TokenAuthenticator] updates.
///
/// Watching the parent directory for `create | modify | move` events catches
/// both in-place saves and atomic editor renames (`tokens.yaml.tmp -> rename`).
/// Any read or parse failure invokes [onError] and preserves the previous
/// active [TokenAuthenticator].
final class TokensFileWatcher {
  /// Default debounce duration coalescing rapid editor save events.
  static const Duration defaultDebounce = Duration(milliseconds: 200);

  /// Configured path to the watched tokens YAML file.
  final String path;

  /// Whether `/v1/client` uses upstream proxy authentication.
  final bool trustProxyClientAuth;

  /// Debounce window applied to filesystem watcher events.
  final Duration debounce;

  /// Invoked with each newly parsed [TokenAuthenticator].
  final TokensAuthenticatorCallback onReload;

  /// Invoked when reading, parsing, or watching fails.
  final TokensWatcherErrorCallback? onError;

  /// Optional external reload trigger stream (e.g., POSIX `SIGHUP`).
  final Stream<void>? reloadSignals;

  final String _resolvedPath;
  final String _targetFileName;
  final String _parentDirPath;
  final String _canonicalParentPath;
  final TokensFileReader? _readFile;
  final Map<String, String>? _environment;
  final String? _operatingSystem;

  StreamSubscription<FileSystemEvent>? _dirSub;
  StreamSubscription<FileSystemEvent>? _targetDirSub;
  StreamSubscription<void>? _signalSub;
  String? _intermediateBasename;
  String? _watchedTargetDir;
  String? _watchedTargetFileName;
  Timer? _debounceTimer;
  Future<void>? _activeLoop;
  Completer<bool>? _queuedCompleter;
  Future<void>? _closeFuture;
  bool _started = false;
  bool _closed = false;

  /// Creates a live watcher for [path]. Call [start] to begin listening.
  factory TokensFileWatcher({
    required String path,
    required bool trustProxyClientAuth,
    required TokensAuthenticatorCallback onReload,
    TokensWatcherErrorCallback? onError,
    Duration debounce = defaultDebounce,
    Stream<void>? reloadSignals,
    TokensFileReader? readFile,
    Map<String, String>? environment,
    String? operatingSystem,
  }) {
    final resolvedPath = expandHomePath(
      path,
      environment: environment,
      operatingSystem: operatingSystem,
    );
    final parentDirPath = File(resolvedPath).parent.path;
    return TokensFileWatcher._(
      path: path,
      trustProxyClientAuth: trustProxyClientAuth,
      onReload: onReload,
      onError: onError,
      debounce: debounce,
      reloadSignals: reloadSignals,
      resolvedPath: resolvedPath,
      targetFileName: p.basename(resolvedPath),
      parentDirPath: parentDirPath,
      canonicalParentPath:
          _tryResolveDirLinksSync(parentDirPath) ?? parentDirPath,
      readFile: readFile,
      environment: environment,
      operatingSystem: operatingSystem,
    );
  }

  TokensFileWatcher._({
    required this.path,
    required this.trustProxyClientAuth,
    required this.onReload,
    this.onError,
    required this.debounce,
    this.reloadSignals,
    required String resolvedPath,
    required String targetFileName,
    required String parentDirPath,
    required String canonicalParentPath,
    required TokensFileReader? readFile,
    required Map<String, String>? environment,
    required String? operatingSystem,
  }) : _resolvedPath = resolvedPath,
       _targetFileName = targetFileName,
       _parentDirPath = parentDirPath,
       _canonicalParentPath = canonicalParentPath,
       _readFile = readFile,
       _environment = environment,
       _operatingSystem = operatingSystem;

  /// Starts watching the parent directory and [reloadSignals].
  void start() {
    if (_closed || _started) return;
    _started = true;
    final parentDir = File(_resolvedPath).parent;
    final dirSub = parentDir
        .watch(
          events:
              FileSystemEvent.create |
              FileSystemEvent.modify |
              FileSystemEvent.move,
        )
        .listen(_onParentDirEvent, onError: _reportError);
    _dirSub = dirSub;
    try {
      _syncTargetWatcher();
      final signals = reloadSignals;
      if (signals != null) {
        _signalSub = signals.listen((_) {
          _debounceTimer?.cancel();
          _debounceTimer = null;
          unawaited(reloadNow());
        }, onError: _reportError);
      }
    } on Object {
      _started = false;
      _dirSub = null;
      _clearTargetWatcher();
      _intermediateBasename = null;
      unawaited(dirSub.cancel());
      rethrow;
    }
  }

  /// Immediately reads, validates, and applies the current tokens file.
  ///
  /// Concurrent calls serialize cleanly: callers arriving while a pass is
  /// already running coalesce onto the next queued pass and receive that
  /// queued pass's own boolean outcome rather than the earlier pass's outcome.
  /// Returns `true` if a valid configuration was parsed and delivered to
  /// [onReload], or `false` if closed or if reading/parsing failed.
  Future<bool> reloadNow() {
    if (_closed) return Future<bool>.value(false);
    if (_activeLoop != null) {
      return (_queuedCompleter ??= Completer<bool>()).future;
    }
    final initial = Completer<bool>();
    _activeLoop = _runReloadLoop(initial);
    return initial.future;
  }

  Future<void> _runReloadLoop(Completer<bool> initial) async {
    Completer<bool>? current = initial;
    try {
      while (current != null) {
        final succeeded = _closed ? false : await _performSingleReload();
        current.complete(succeeded);
        if (_closed) break;
        current = _queuedCompleter;
        _queuedCompleter = null;
      }
    } on Object catch (error, stackTrace) {
      if (current != null && !current.isCompleted) {
        current.completeError(error, stackTrace);
      }
    } finally {
      final pending = _queuedCompleter;
      _queuedCompleter = null;
      if (pending != null && !pending.isCompleted) {
        pending.complete(false);
      }
      _activeLoop = null;
    }
  }

  Future<bool> _performSingleReload() async {
    try {
      final next = await TokensFileParser.parseFile(
        _resolvedPath,
        trustProxyClientAuth: trustProxyClientAuth,
        readFile: _readFile,
        environment: _environment,
        operatingSystem: _operatingSystem,
      );
      if (_closed) return false;
      _syncTargetWatcher();
      await onReload(next);
      return true;
    } on Object catch (error, stackTrace) {
      if (!_closed) {
        _syncTargetWatcher();
        onError?.call(error, stackTrace);
      }
      return false;
    }
  }

  void _reportError(Object error, StackTrace stackTrace) {
    if (!_closed) {
      onError?.call(error, stackTrace);
    }
  }

  void _onParentDirEvent(FileSystemEvent event) {
    if (_closed) return;
    if (!_matchesAnyName(event, _targetFileName, _intermediateBasename)) {
      return;
    }
    _syncTargetWatcher();
    _scheduleDebouncedReload();
  }

  void _onTargetDirEvent(FileSystemEvent event) {
    if (_closed) return;
    final targetName = _watchedTargetFileName;
    if (targetName == null || !_matchesAnyName(event, targetName, null)) {
      return;
    }
    _scheduleDebouncedReload();
  }

  void _scheduleDebouncedReload() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () {
      _debounceTimer = null;
      if (!_closed) {
        unawaited(reloadNow());
      }
    });
  }

  void _syncTargetWatcher() {
    if (_closed || !_started) return;
    _intermediateBasename = _readIntermediateBasename();
    final target = _resolveTargetLocation();
    if (target == null) {
      _clearTargetWatcher();
      return;
    }
    _watchedTargetFileName = target.fileName;
    if (_targetDirSub != null &&
        _watchedTargetDir != null &&
        p.equals(target.dirPath, _watchedTargetDir!)) {
      return;
    }
    _clearTargetWatcher(keepFileName: true);
    try {
      _targetDirSub = Directory(target.dirPath)
          .watch(
            events:
                FileSystemEvent.create |
                FileSystemEvent.modify |
                FileSystemEvent.move,
          )
          .listen(_onTargetDirEvent, onError: _reportError);
      _watchedTargetDir = target.dirPath;
    } on FileSystemException {
      _clearTargetWatcher();
    }
  }

  void _clearTargetWatcher({bool keepFileName = false}) {
    final oldSub = _targetDirSub;
    _targetDirSub = null;
    _watchedTargetDir = null;
    if (!keepFileName) {
      _watchedTargetFileName = null;
    }
    if (oldSub != null) {
      unawaited(oldSub.cancel());
    }
  }

  String? _readIntermediateBasename() {
    final String linkTarget;
    try {
      linkTarget = Link(_resolvedPath).targetSync();
    } on FileSystemException {
      return null;
    }
    final candidate = p.normalize(
      p.isAbsolute(linkTarget)
          ? linkTarget
          : p.join(_parentDirPath, linkTarget),
    );
    if (!p.isWithin(_parentDirPath, candidate)) return null;
    final rel = p.relative(candidate, from: _parentDirPath);
    final first = p.split(rel).first;
    return first == '.' || first == '..' || first == _targetFileName
        ? null
        : first;
  }

  ({String dirPath, String fileName})? _resolveTargetLocation() {
    final canonicalTarget = _tryResolveFileLinksSync(_resolvedPath);
    if (canonicalTarget == null) return null;
    final targetDirPath = p.dirname(canonicalTarget);
    final canonicalParent =
        _tryResolveDirLinksSync(_parentDirPath) ?? _canonicalParentPath;
    if (p.equals(targetDirPath, canonicalParent)) return null;
    return (dirPath: targetDirPath, fileName: p.basename(canonicalTarget));
  }

  static String? _tryResolveFileLinksSync(String path) {
    try {
      return File(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return null;
    }
  }

  static String? _tryResolveDirLinksSync(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return null;
    }
  }

  static bool _matchesAnyName(
    FileSystemEvent event,
    String primary,
    String? secondary,
  ) {
    final base = p.basename(event.path);
    if (base == primary || (secondary != null && base == secondary)) {
      return true;
    }
    if (event is FileSystemMoveEvent && event.destination != null) {
      final destBase = p.basename(event.destination!);
      if (destBase == primary || (secondary != null && destBase == secondary)) {
        return true;
      }
    }
    return false;
  }

  /// Cancels directory/signal subscriptions and waits for any active reload.
  Future<void> close() => _closeFuture ??= _closeInternal();

  Future<void> _closeInternal() async {
    _closed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    try {
      await [
        if (_dirSub != null) _dirSub!.cancel(),
        if (_targetDirSub != null) _targetDirSub!.cancel(),
        if (_signalSub != null) _signalSub!.cancel(),
      ].wait;
    } finally {
      _dirSub = null;
      _targetDirSub = null;
      _signalSub = null;
      _watchedTargetDir = null;
      _watchedTargetFileName = null;
      _intermediateBasename = null;
      final activeLoop = _activeLoop;
      if (activeLoop != null) {
        await activeLoop.catchError((Object _) {});
      }
    }
  }
}
