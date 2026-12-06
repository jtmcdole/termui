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
  final TokensFileReader? _readFile;

  StreamSubscription<FileSystemEvent>? _dirSub;
  StreamSubscription<void>? _signalSub;
  Timer? _debounceTimer;
  Future<bool>? _inFlightReload;
  Future<void>? _closeFuture;
  bool _reloadQueued = false;
  bool _started = false;
  bool _closed = false;

  /// Creates a live watcher for [path]. Call [start] to begin listening.
  TokensFileWatcher({
    required this.path,
    required this.trustProxyClientAuth,
    required this.onReload,
    this.onError,
    this.debounce = defaultDebounce,
    this.reloadSignals,
    TokensFileReader? readFile,
    Map<String, String>? environment,
    String? operatingSystem,
  }) : _resolvedPath = expandHomePath(
         path,
         environment: environment,
         operatingSystem: operatingSystem,
       ),
       _targetFileName = p.basename(
         expandHomePath(
           path,
           environment: environment,
           operatingSystem: operatingSystem,
         ),
       ),
       _readFile = readFile;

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
        .listen(
          _onFileSystemEvent,
          onError: (Object error, StackTrace stackTrace) {
            if (!_closed) onError?.call(error, stackTrace);
          },
        );
    try {
      final signals = reloadSignals;
      if (signals != null) {
        _signalSub = signals.listen(
          (_) {
            _debounceTimer?.cancel();
            _debounceTimer = null;
            unawaited(reloadNow());
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!_closed) onError?.call(error, stackTrace);
          },
        );
      }
      _dirSub = dirSub;
    } on Object {
      _started = false;
      unawaited(dirSub.cancel());
      rethrow;
    }
  }

  /// Immediately reads, validates, and applies the current tokens file.
  ///
  /// Concurrent calls coalesce so reloads execute sequentially without racing.
  /// Returns `true` if a valid configuration was parsed and delivered to
  /// [onReload], or `false` if closed or if reading/parsing failed.
  Future<bool> reloadNow() {
    if (_closed) return Future<bool>.value(false);
    final active = _inFlightReload;
    if (active != null) {
      _reloadQueued = true;
      return active;
    }
    return _startSerializedReload();
  }

  Future<bool> _startSerializedReload() {
    final completer = Completer<bool>();
    _inFlightReload = completer.future;
    unawaited(_runReloadLoop(completer));
    return completer.future;
  }

  Future<void> _runReloadLoop(Completer<bool> completer) async {
    var lastSucceeded = false;
    try {
      do {
        _reloadQueued = false;
        if (_closed) {
          lastSucceeded = false;
          break;
        }
        lastSucceeded = await _performSingleReload();
      } while (_reloadQueued && !_closed);
      if (identical(_inFlightReload, completer.future)) {
        _inFlightReload = null;
      }
      completer.complete(lastSucceeded);
    } on Object catch (error, stackTrace) {
      if (identical(_inFlightReload, completer.future)) {
        _inFlightReload = null;
      }
      completer.completeError(error, stackTrace);
    }
  }

  Future<bool> _performSingleReload() async {
    try {
      final next = await TokensFileParser.parseFile(
        _resolvedPath,
        trustProxyClientAuth: trustProxyClientAuth,
        readFile: _readFile,
      );
      if (_closed) return false;
      await onReload(next);
      return true;
    } on Object catch (error, stackTrace) {
      if (!_closed) {
        onError?.call(error, stackTrace);
      }
      return false;
    }
  }

  void _onFileSystemEvent(FileSystemEvent event) {
    if (_closed || !_matchesTargetFile(event)) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () {
      _debounceTimer = null;
      if (!_closed) {
        unawaited(reloadNow());
      }
    });
  }

  bool _matchesTargetFile(FileSystemEvent event) {
    if (p.basename(event.path) == _targetFileName) return true;
    if (event is FileSystemMoveEvent) {
      final destination = event.destination;
      if (destination != null && p.basename(destination) == _targetFileName) {
        return true;
      }
    }
    return false;
  }

  /// Cancels directory/signal subscriptions and waits for any active reload.
  Future<void> close() => _closeFuture ??= _closeInternal();

  Future<void> _closeInternal() async {
    _closed = true;
    _reloadQueued = false;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    try {
      await [
        if (_dirSub != null) _dirSub!.cancel(),
        if (_signalSub != null) _signalSub!.cancel(),
      ].wait;
    } finally {
      _dirSub = null;
      _signalSub = null;
      final inFlight = _inFlightReload;
      if (inFlight != null) {
        await inFlight.catchError((Object _) => false);
      }
    }
  }
}
