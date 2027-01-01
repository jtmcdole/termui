import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:pty2/pty2.dart';

import 'pty_router.dart';

final class _Utf8InputDecoder {
  final ByteConversionSink _byteSink;
  bool _closed = false;

  _Utf8InputDecoder(void Function(String text) onText)
    : _byteSink = const Utf8Decoder(
        allowMalformed: true,
      ).startChunkedConversion(_ImmediateTextSink(onText));

  void add(Uint8List chunk) {
    if (_closed || chunk.isEmpty) return;
    _byteSink.add(chunk);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _byteSink.close();
  }
}

final class _ImmediateTextSink extends StringConversionSinkBase {
  final void Function(String text) _onText;

  _ImmediateTextSink(this._onText);

  @override
  void addSlice(String str, int start, int end, bool isLast) {
    if (start < end) {
      _onText(str.substring(start, end));
    }
  }

  @override
  void close() {}
}

/// `dart:io` [RoutedPtyBackend] backed by `package:pty2`'s [PseudoTerminal].
final class Pty2RoutedBackend
    implements RoutedPtyBackend, StringOutputPtyBackend {
  final PseudoTerminal _pty;
  final bool _ackProcessed;
  final _Utf8InputDecoder _inputDecoder;
  late final StreamController<Uint8List> _controller;
  late final StreamController<String> _stringController;

  static const int _ackYieldByteBudget = 1024 * 1024;
  static const int _ackYieldTimeBudgetUs = 8000;

  StreamSubscription<String>? _outSub;
  final Stopwatch _ackBurstClock = Stopwatch();
  final int Function()? _nowUs;
  int? _burstStartUs;
  int? _lastChunkUs;
  int _ackBurstBytes = 0;
  bool _ackScheduled = false;
  bool _waitingForResumeToAck = false;
  bool _outSubPaused = false;
  bool _cancelled = false;
  bool _done = false;
  bool _exited = false;
  bool _disposed = false;

  Pty2RoutedBackend._(
    this._pty, {
    required bool ackProcessed,
    int Function()? nowUs,
  }) : _ackProcessed = ackProcessed,
       _nowUs = nowUs,
       _inputDecoder = _Utf8InputDecoder(_pty.write) {
    unawaited(
      _pty.exitCode.whenComplete(() {
        _exited = true;
      }),
    );
    _controller = StreamController<Uint8List>(
      sync: true,
      onListen: _onListen,
      onPause: _onPause,
      onResume: _onResume,
      onCancel: _onCancel,
    );
    _stringController = StreamController<String>(
      sync: true,
      onListen: _onListen,
      onPause: _onPause,
      onResume: _onResume,
      onCancel: _onCancel,
    );
  }

  /// Builds the child PTY environment from [baseEnvironment], stripping
  /// inherited multiplexer/caster variables (case-insensitively), defaulting
  /// `TERM` to `xterm-256color`, and enabling `TERMUI_AUDIO_APC=1` unless
  /// opted out.
  static Map<String, String> buildChildEnvironment({
    required Map<String, String> baseEnvironment,
    Map<String, String>? overrides,
  }) => sanitizeChildEnvironment(
    baseEnvironment: baseEnvironment,
    overrides: overrides,
  );

  /// Ensures Windows ConPTY redistributables are staged when [download] is `true`.
  static Future<String?> ensureConPtyReady({
    bool download = false,
    void Function(String message)? onWarning,
  }) => PseudoTerminal.ensureConPtyReady(
    download: download,
    onWarning: onWarning,
  );

  /// Spawns [executable] with [arguments] inside a `pty2` [PseudoTerminal].
  factory Pty2RoutedBackend.start(
    String executable,
    List<String> arguments, {
    int initialCols = 80,
    int initialRows = 24,
    int pixelWidth = 0,
    int pixelHeight = 0,
    String? workingDirectory,
    Map<String, String>? environment,
    bool ackProcessed = true,
    bool raw = false,
    int readBufferSize = PseudoTerminal.defaultReadBufferSize,
    @visibleForTesting
    PseudoTerminal Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
      bool ackProcessed,
      bool raw,
      int readBufferSize,
    })?
    startPty,
  }) {
    final mergedEnv = buildChildEnvironment(
      baseEnvironment: Platform.environment,
      overrides: environment,
    );
    final pty = (startPty ?? PseudoTerminal.start)(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: mergedEnv,
      ackProcessed: ackProcessed,
      raw: raw,
      readBufferSize: readBufferSize,
    );
    try {
      pty.resize(
        math.max(1, initialCols),
        math.max(1, initialRows),
        pixelWidth: pixelWidth.clamp(0, 65535),
        pixelHeight: pixelHeight.clamp(0, 65535),
      );
    } on Object catch (_) {}
    return Pty2RoutedBackend._(pty, ackProcessed: ackProcessed);
  }

  /// Wraps an already-started [PseudoTerminal] instance.
  factory Pty2RoutedBackend.wrap(
    PseudoTerminal pty, {
    bool ackProcessed = true,
  }) => Pty2RoutedBackend._(pty, ackProcessed: ackProcessed);

  /// Test-only factory allowing injection of a monotonic microsecond clock
  /// ([nowUs]) to deterministically exercise ack burst time-budget logic.
  @visibleForTesting
  factory Pty2RoutedBackend.wrapForTesting(
    PseudoTerminal pty, {
    bool ackProcessed = true,
    required int Function() nowUs,
  }) => Pty2RoutedBackend._(pty, ackProcessed: ackProcessed, nowUs: nowUs);

  @override
  Stream<Uint8List> get output => _controller.stream;

  @override
  Stream<String> get outputStrings => _stringController.stream;

  @override
  Future<int> get exitCode => _pty.exitCode;

  void _ackIfEnabled() {
    if (_ackProcessed) {
      _pty.ackProcessed();
    }
  }

  void _onListen() {
    if (_done) return;
    if (_hasActiveListener && !_disposed) {
      _cancelled = false;
    }
    _outSub ??= _pty.out.listen(_onChunk, onError: _onError, onDone: _onDone);
    _syncOutSubPaused();
    if (_waitingForResumeToAck && !_areAllListenersPaused) {
      _waitingForResumeToAck = false;
      _scheduleAck();
    }
  }

  void _syncOutSubPaused() {
    final sub = _outSub;
    if (sub == null) return;
    final shouldPause = _areAllListenersPaused;
    if (shouldPause && !_outSubPaused) {
      _outSubPaused = true;
      sub.pause();
    } else if (!shouldPause && _outSubPaused) {
      _outSubPaused = false;
      sub.resume();
    }
  }

  void _onChunk(String chunk) {
    if (_done || _cancelled) {
      _ackIfEnabled();
      return;
    }
    final chunkStartUs = _readNowUs();
    try {
      if (_stringController.hasListener && !_stringController.isClosed) {
        _stringController.add(chunk);
      }
      if (_controller.hasListener && !_controller.isClosed) {
        _controller.add(utf8.encode(chunk));
      }
    } finally {
      if (_done || _cancelled) {
        _ackIfEnabled();
      } else if (_areAllListenersPaused) {
        _waitingForResumeToAck = true;
      } else {
        _ackOrYield(chunk.length, chunkStartUs);
      }
    }
  }

  bool get _hasActiveListener =>
      _controller.hasListener || _stringController.hasListener;

  bool get _areAllListenersPaused =>
      _hasActiveListener &&
      (!_controller.hasListener || _controller.isPaused) &&
      (!_stringController.hasListener || _stringController.isPaused);

  int _readNowUs() {
    final override = _nowUs;
    if (override != null) return override();
    if (!_ackBurstClock.isRunning) {
      _ackBurstClock.start();
    }
    return _ackBurstClock.elapsedMicroseconds;
  }

  void _resetAckBurst() {
    _ackBurstBytes = 0;
    _burstStartUs = null;
    _lastChunkUs = null;
    if (_nowUs == null) {
      _ackBurstClock
        ..stop()
        ..reset();
    }
  }

  void _ackOrYield(int chunkChars, int chunkStartUs) {
    if (!_ackProcessed || _ackScheduled || _done) return;
    final last = _lastChunkUs;
    // Start a fresh burst window after an idle gap (measured before listener
    // work) so a single slow chunk taking >= 8 ms still triggers a yield.
    if (last == null || chunkStartUs - last >= _ackYieldTimeBudgetUs) {
      _ackBurstBytes = 0;
      _burstStartUs = chunkStartUs;
    }
    final now = _readNowUs();
    _lastChunkUs = now;
    _ackBurstBytes += chunkChars;
    final start = _burstStartUs ?? chunkStartUs;
    if (_ackBurstBytes >= _ackYieldByteBudget ||
        now - start >= _ackYieldTimeBudgetUs) {
      _resetAckBurst();
      _scheduleAck();
      return;
    }
    _ackIfEnabled();
  }

  void _scheduleAck() {
    if (!_ackProcessed || _ackScheduled || _done) return;
    _ackScheduled = true;
    Timer.run(_flushScheduledAck);
  }

  void _flushScheduledAck() {
    _ackScheduled = false;
    _resetAckBurst();
    if (_done) return;
    if (_cancelled) {
      _ackIfEnabled();
      return;
    }
    if (_areAllListenersPaused) {
      _waitingForResumeToAck = true;
      return;
    }
    _ackIfEnabled();
  }

  void _onPause() {
    _syncOutSubPaused();
  }

  void _onResume() {
    _syncOutSubPaused();
    if (_waitingForResumeToAck && !_areAllListenersPaused) {
      _waitingForResumeToAck = false;
      _scheduleAck();
    }
  }

  void _onCancel() {
    if (_hasActiveListener) {
      _syncOutSubPaused();
      return;
    }
    _cancelled = true;
    if (_outSubPaused) {
      _outSubPaused = false;
      _outSub?.resume();
    }
    if (_waitingForResumeToAck) {
      _waitingForResumeToAck = false;
      if (!_done) _ackIfEnabled();
    }
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (!_cancelled && _controller.hasListener && !_controller.isClosed) {
      _controller.addError(error, stackTrace);
    }
    if (!_cancelled &&
        _stringController.hasListener &&
        !_stringController.isClosed) {
      _stringController.addError(error, stackTrace);
    }
    if (!_done) _ackIfEnabled();
  }

  void _onDone() {
    _done = true;
    _waitingForResumeToAck = false;
    _outSub = null;
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
    if (!_stringController.isClosed) {
      unawaited(_stringController.close());
    }
  }

  @override
  void write(Uint8List bytes) {
    if (_disposed || bytes.isEmpty) return;
    _inputDecoder.add(bytes);
  }

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {
    if (_disposed) return;
    _pty.resize(
      math.max(1, cols),
      math.max(1, rows),
      pixelWidth: pixelWidth.clamp(0, 65535),
      pixelHeight: pixelHeight.clamp(0, 65535),
    );
  }

  @override
  void kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    _inputDecoder.close();
    if (_outSub == null && !_done) {
      _cancelled = true;
      _onListen();
    }
    _pty.kill(signal);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (!_exited) {
      kill(ProcessSignal.sigterm);
    } else {
      _inputDecoder.close();
    }
    await _outSub?.cancel();
    _outSub = null;
    _outSubPaused = false;
    final ackOnDispose = !_done;
    _done = true;
    _waitingForResumeToAck = false;
    _resetAckBurst();
    if (ackOnDispose) {
      _ackIfEnabled();
    }
    if (!_exited) {
      await _pty.exitCode
          .then<void>((_) {}, onError: (Object _) {})
          .timeout(const Duration(milliseconds: 250), onTimeout: () {});
    }
    if (!_exited) {
      _pty.kill(ProcessSignal.sigkill);
      await _pty.exitCode
          .then<void>((_) {}, onError: (Object _) {})
          .timeout(const Duration(milliseconds: 500), onTimeout: () {});
    }
    for (final controller in <StreamController<Object?>>[
      _controller,
      _stringController,
    ]) {
      if (!controller.isClosed) {
        final closeFuture = controller.close();
        if (controller.hasListener && !controller.isPaused) {
          await closeFuture;
        }
      }
    }
  }
}
