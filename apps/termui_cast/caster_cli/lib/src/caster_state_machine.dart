import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

/// Async probe returning the active server revision identifier, or `null` if unavailable.
typedef RevisionProber = Future<String?> Function();

/// Coarse public states of the caster connection lifecycle HSM.
enum CasterLifecycleState {
  /// Top-level composite root state.
  root,

  /// Initial unstarted state.
  idle,

  /// Opening WebSocket transport and awaiting `AuthAcceptedFrame`.
  connecting,

  /// Authenticated and registered with the relay server.
  streaming,

  /// Waiting for jittered backoff before reconnecting.
  reconnectBackoff,

  /// Terminal state after child exit or explicit stop.
  terminated,
}

/// Events driving [CasterConnectionMachine].
enum CasterLifecycleEvent {
  /// Begin initial connection attempt.
  start,

  /// Authentication accepted by the relay server; session registration queued.
  connected,

  /// Session registration confirmed by the relay server; resets backoff.
  registered,

  /// Connection or handshake failed.
  connectionFailed,

  /// Active transport closed while child process is still running.
  disconnected,

  /// Backoff timer elapsed; ready to retry connection.
  retryTimerFired,

  /// Force an immediate reconnect check-in and reset backoff attempts.
  checkIn,

  /// Begin graceful shutdown drain, aborting active timers and probes immediately.
  beginShutdown,

  /// Request an asynchronous server revision probe while streaming.
  probeRequested,

  /// Internal completion signal for an in-flight server revision probe.
  probeCompleted,

  /// Signals that all active file uploads have completed or aborted.
  uploadsIdle,

  /// Child process exited or service finished draining and stopped.
  stop,
}

enum _CasterHsmState {
  root,
  idle,
  active,
  connecting,
  streaming,
  registration,
  awaitingRegistration,
  registered,
  revisionProbe,
  revisionUnprobed,
  revisionIdle,
  revisionProbing,
  revisionProbeChoice,
  revisionReconnectDeferred,
  reconnectBackoff,
  draining,
  terminated,
}

final class _RevisionProbeResult {
  final int generation;
  final String? revision;

  const _RevisionProbeResult({
    required this.generation,
    required this.revision,
  });
}

final class _PeriodicRevisionProbe {
  final int generation;

  const _PeriodicRevisionProbe(this.generation);
}

final class _ZoneAsyncErrorObserver
    extends MachineObserver<_CasterHsmState, CasterLifecycleEvent> {
  const _ZoneAsyncErrorObserver();

  @override
  void onAsyncError(
    HsmState<_CasterHsmState, CasterLifecycleEvent> state,
    Object error,
    StackTrace stackTrace,
  ) {
    Zone.current.handleUncaughtError(error, stackTrace);
  }
}

/// Hierarchical state machine governing caster connection, jittered backoff,
/// registration confirmation, and streaming-scoped server revision probing.
final class CasterConnectionMachine {
  /// Default lower bound for randomized long-capped protocol mismatch backoff.
  static const Duration defaultProtocolMismatchMinDelay = Duration(minutes: 5);

  /// Default upper bound for randomized long-capped protocol mismatch backoff.
  static const Duration defaultProtocolMismatchMaxDelay = Duration(minutes: 10);

  static const Duration _customProberTimeout = Duration(seconds: 12);
  static const Duration _httpProbeTimeout = Duration(seconds: 5);

  final Random _random;
  final Duration _baseDelay;
  final Duration _maxDelay;
  final Duration _protocolMismatchMinDelay;
  final Duration _protocolMismatchMaxDelay;
  final Duration _authTimeout;
  final Duration _revisionPollInterval;
  final RevisionProber? _revisionProber;
  final Uri? _revisionProbeUri;
  final Future<String?> Function()? _revisionBearerTokenProvider;
  final FutureOr<HttpClient> Function()? _httpClientFactory;
  final bool Function()? _hasActiveUploadsProvider;
  final void Function(int epoch)? _onConnectAttempt;
  final void Function(int epoch)? _onAuthTimeout;
  final void Function(int epoch)? _onBackoffFired;
  final void Function(Duration delay, bool protocolMismatch)?
  _onBackoffScheduled;
  final void Function(String? previousRevision, String newRevision)?
  _onRevisionReconnectNeeded;
  final void Function(String? previousRevision, String newRevision)?
  _onRevisionReconnectDeferred;

  late final Machine<_CasterHsmState, CasterLifecycleEvent> _machine;
  CasterLifecycleState _activeLeaf = .idle;
  int _reconnectAttempt = 0;
  int _connectEpoch = 0;
  int _probeGeneration = 0;
  bool _hasStarted = false;
  bool _isDraining = false;
  bool _terminated = false;
  bool _wasStreamingBeforeShutdown = false;
  bool _isRegistered = false;
  bool _protocolMismatchBackoff = false;
  bool _baselineProbeCompleted = false;
  bool _revisionProbeInFlight = false;
  bool _hasDeferredRevisionReconnect = false;
  bool _revisionReconnectRequested = false;
  String? _connectedRevision;
  String? _deferredNewRevision;
  Timer? _reconnectTimer;
  Timer? _revisionTimer;
  HttpClient? _activeRevisionProbeClient;
  Completer<void>? _activeRevisionProbeAbort;

  /// Creates a caster connection state machine.
  ///
  /// Inject [random] (defaults to `Random()`) to override backoff jitter
  /// deterministically in tests. Runtime timers stay passive unless the
  /// corresponding callbacks ([onAuthTimeout], [onBackoffFired]) or revision
  /// probe inputs ([revisionProber], [revisionProbeUri]) are provided.
  CasterConnectionMachine({
    Random? random,
    Duration baseDelay = const Duration(milliseconds: 200),
    Duration maxDelay = const Duration(seconds: 10),
    Duration protocolMismatchMinDelay = defaultProtocolMismatchMinDelay,
    Duration protocolMismatchMaxDelay = defaultProtocolMismatchMaxDelay,
    Duration authTimeout = const Duration(seconds: 10),
    Duration revisionPollInterval = const Duration(seconds: 60),
    RevisionProber? revisionProber,
    Uri? revisionProbeUri,
    Future<String?> Function()? revisionBearerTokenProvider,
    FutureOr<HttpClient> Function()? httpClientFactory,
    bool Function()? hasActiveUploadsProvider,
    void Function(int epoch)? onConnectAttempt,
    void Function(int epoch)? onAuthTimeout,
    void Function(int epoch)? onBackoffFired,
    void Function(Duration delay, bool protocolMismatch)? onBackoffScheduled,
    void Function(String? previousRevision, String newRevision)?
    onRevisionReconnectNeeded,
    void Function(String? previousRevision, String newRevision)?
    onRevisionReconnectDeferred,
  }) : _random = random ?? Random(),
       _baseDelay = baseDelay,
       _maxDelay = maxDelay,
       _protocolMismatchMinDelay = protocolMismatchMinDelay,
       _protocolMismatchMaxDelay = protocolMismatchMaxDelay,
       _authTimeout = authTimeout,
       _revisionPollInterval = revisionPollInterval,
       _revisionProber = revisionProber,
       _revisionProbeUri = revisionProbeUri,
       _revisionBearerTokenProvider = revisionBearerTokenProvider,
       _httpClientFactory = httpClientFactory,
       _hasActiveUploadsProvider = hasActiveUploadsProvider,
       _onConnectAttempt = onConnectAttempt,
       _onAuthTimeout = onAuthTimeout,
       _onBackoffFired = onBackoffFired,
       _onBackoffScheduled = onBackoffScheduled,
       _onRevisionReconnectNeeded = onRevisionReconnectNeeded,
       _onRevisionReconnectDeferred = onRevisionReconnectDeferred {
    final blueprint = MachineBlueprint<_CasterHsmState, CasterLifecycleEvent>(
      name: 'caster-connection',
      root: .composite(
        id: .root,
        initial: .idle,
        children: [
          _buildIdleState(),
          _buildActiveState(),
          _buildDrainingState(),
          .terminate(id: .terminated),
        ],
      ),
    );
    final (compiled, errors) = blueprint.compile(
      onTerminated: _onTerminated,
      observer: const _ZoneAsyncErrorObserver(),
    );
    if (compiled == null || errors.isNotEmpty) {
      throw StateError('Failed to compile CasterConnectionMachine: $errors');
    }
    _machine = compiled..start();
  }

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildIdleState() =>
      .composite(
        id: .idle,
        entry: _enterIdle,
        on: {
          .start: .to(target: .active),
          .beginShutdown: .to(
            target: .draining,
            action: _recordShutdownFromIdle,
          ),
          .stop: .to(target: .terminated),
        },
      );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildActiveState() =>
      .composite(
        id: .active,
        initial: .connecting,
        entry: _enterActive,
        exit: _exitActive,
        on: {
          .checkIn: .to(target: .connecting, action: _resetAttempts),
          .beginShutdown: .to(
            target: .draining,
            action: _recordShutdownFromActive,
          ),
          .stop: .to(target: .terminated),
        },
        children: [
          _buildConnectingState(),
          _buildStreamingState(),
          _buildReconnectBackoffState(),
        ],
      );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent>
  _buildConnectingState() => .composite(
    id: .connecting,
    entry: _enterConnecting,
    after: [
      if (_onAuthTimeout case final onAuthTimeout?
          when _authTimeout > Duration.zero)
        .to(duration: _authTimeout, action: () => onAuthTimeout(_connectEpoch)),
    ],
    on: {
      .connected: .to(target: .streaming),
      .connectionFailed: .to(
        target: .reconnectBackoff,
        action: _recordDisconnectAttempt,
      ),
      .disconnected: .to(
        target: .reconnectBackoff,
        action: _recordDisconnectAttempt,
      ),
    },
  );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent>
  _buildStreamingState() => .parallel(
    id: .streaming,
    entry: _enterStreaming,
    exit: _exitStreaming,
    on: {
      .disconnected: .to(
        target: .reconnectBackoff,
        action: _recordDisconnectAttempt,
      ),
    },
    children: [_buildRegistrationRegion(), _buildRevisionProbeRegion()],
  );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent>
  _buildRegistrationRegion() => .composite(
    id: .registration,
    initial: .awaitingRegistration,
    exit: _exitRegistrationRegion,
    children: [
      .composite(
        id: .awaitingRegistration,
        entry: _enterAwaitingRegistration,
        on: {.registered: .to(target: .registered, action: _resetAttempts)},
      ),
      .composite(
        id: .registered,
        entry: _enterRegistered,
        on: {.registered: .to(action: _resetAttempts)},
      ),
    ],
  );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent>
  _buildRevisionProbeRegion() => .composite(
    id: .revisionProbe,
    initial: .revisionUnprobed,
    exit: _exitRevisionProbeRegion,
    children: [
      .composite(
        id: .revisionUnprobed,
        on: {
          .probeRequested: .to(
            target: .revisionProbing,
            guard: _canStartRevisionProbe,
          ),
        },
      ),
      .composite(
        id: .revisionIdle,
        on: {
          .probeRequested: .to(
            target: .revisionProbing,
            guard: _canStartRevisionProbe,
          ),
        },
      ),
      .composite(
        id: .revisionProbing,
        defer: const {.probeRequested},
        entry: _enterRevisionProbing,
        exit: _exitRevisionProbing,
        on: {
          .probeCompleted: .to(
            target: .revisionProbeChoice,
            guard: _isCurrentProbeGeneration,
          ),
        },
      ),
      .choice(
        id: .revisionProbeChoice,
        transitions: [
          .to(
            target: .revisionIdle,
            guard: _isFirstBaselineProbe,
            action: _recordBaselineRevision,
          ),
          .to(target: .revisionIdle, guard: _isNullOrMatchingRevision),
          .to(
            target: .revisionReconnectDeferred,
            guard: _shouldDeferRevisionReconnect,
            action: _recordDeferredRevisionReconnect,
          ),
        ],
        defaultTransition: .to(
          target: .revisionIdle,
          action: _requestRevisionReconnect,
        ),
      ),
      _buildRevisionReconnectDeferredState(),
    ],
  );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent>
  _buildRevisionReconnectDeferredState() => .composite(
    id: .revisionReconnectDeferred,
    exit: _exitRevisionReconnectDeferred,
    on: {
      .probeRequested: .to(
        guard: _isCurrentPeriodicProbeRequest,
        action: _startDeferredRollbackProbe,
      ),
      .probeCompleted: .any([
        .to(
          target: .revisionIdle,
          guard: _isMatchingRevisionProbeResult,
          action: _clearDeferredRevisionReconnect,
        ),
        .to(
          target: .revisionIdle,
          guard: _isChangedRevisionWithUploadsIdle,
          action: _requestRevisionReconnect,
        ),
        .to(
          guard: _isCurrentProbeGeneration,
          action: _finishInPlaceDeferredProbe,
        ),
      ]),
      .uploadsIdle: .to(
        target: .revisionIdle,
        action: _releaseDeferredRevisionReconnect,
      ),
    },
  );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent>
  _buildReconnectBackoffState() => .composite(
    id: .reconnectBackoff,
    entry: _enterReconnectBackoff,
    exit: _exitReconnectBackoff,
    on: {.retryTimerFired: .to(target: .connecting)},
  );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildDrainingState() =>
      .composite(
        id: .draining,
        entry: _enterDraining,
        on: {.stop: .to(target: .terminated)},
      );

  bool get _hasRevisionProbe =>
      _revisionProber != null || _revisionProbeUri != null;

  /// Active coarse lifecycle state of the connection machine.
  CasterLifecycleState get state => _activeLeaf;

  /// Consecutive failed reconnect attempts since last successful stream.
  int get reconnectAttempt => _reconnectAttempt;

  /// Monotonically increasing connection epoch bumped on `connecting` and
  /// `reconnectBackoff` entry to invalidate stale in-flight dial attempts.
  int get connectEpoch => _connectEpoch;

  /// Completes when the underlying state machine's event and deferral queue is empty.
  Future<void> get settled => _machine.settled;

  /// Whether the machine has started (left `idle` into `active`).
  bool get isStarted => _hasStarted;

  /// Whether the machine is draining for shutdown or already terminated.
  bool get isStopping => _isDraining || _terminated;

  /// Whether the machine was in `streaming` when `.beginShutdown` fired.
  bool get wasStreamingBeforeShutdown => _wasStreamingBeforeShutdown;

  /// Whether the relay server has confirmed session registration on the current stream.
  bool get isRegistered => _isRegistered;

  /// Whether an asynchronous server revision probe is currently in flight.
  bool get isRevisionProbeInFlight => _revisionProbeInFlight;

  /// Whether a revision-triggered reconnect is currently deferred for active uploads.
  bool get hasDeferredRevisionReconnect => _hasDeferredRevisionReconnect;

  /// Baseline server revision recorded for the active streaming connection, if any.
  String? get connectedRevision => _connectedRevision;

  /// Computes the next jittered backoff delay.
  Duration nextBackoffDelay() {
    final shift = (_reconnectAttempt - 1).clamp(0, 10);
    final cappedMs = min(
      _maxDelay.inMilliseconds,
      _baseDelay.inMilliseconds * (1 << shift),
    );
    final jitterFactor = 0.5 + _random.nextDouble() * 0.5;
    final delayMs = max(1, (cappedMs * jitterFactor).round());
    return Duration(milliseconds: delayMs);
  }

  /// Computes a randomized long-capped backoff delay for deterministic protocol
  /// mismatches (defaulting to a uniform 5–10 minute window).
  Duration nextProtocolMismatchBackoffDelay() {
    final minMs = max(1, _protocolMismatchMinDelay.inMilliseconds);
    final maxMs = max(minMs, _protocolMismatchMaxDelay.inMilliseconds);
    final spanMs = maxMs - minMs;
    final delayMs =
        minMs + (spanMs == 0 ? 0 : (_random.nextDouble() * spanMs).round());
    return Duration(milliseconds: delayMs);
  }

  /// Dispatches [event] with optional [data] to the underlying `Machine`.
  Future<bool> dispatch(CasterLifecycleEvent event, [Object? data]) {
    if (_terminated) return Future<bool>.value(false);
    return _machine.handle(event, data);
  }

  /// Halts the state machine and cancels all owned timers and active probes.
  void dispose() {
    _terminated = true;
    _isDraining = false;
    _cancelAllTimersAndProbes();
    _machine.stop();
  }

  void _enterIdle() => _activeLeaf = .idle;

  void _enterActive() {
    _hasStarted = true;
  }

  void _exitActive() {
    _cancelAllTimersAndProbes();
    _isRegistered = false;
    _resetRevisionState();
  }

  void _enterConnecting() {
    _activeLeaf = .connecting;
    final epoch = ++_connectEpoch;
    _onConnectAttempt?.call(epoch);
  }

  void _enterStreaming() {
    _activeLeaf = .streaming;
    _resetRevisionState();
    if (!_hasRevisionProbe) return;
    if (_revisionPollInterval > Duration.zero) {
      _revisionTimer = Timer.periodic(_revisionPollInterval, (_) {
        if (_terminated || _isDraining || _activeLeaf != .streaming) return;
        unawaited(
          _machine.handle(
            .probeRequested,
            _PeriodicRevisionProbe(_probeGeneration),
          ),
        );
      });
    }
    unawaited(_machine.handle(.probeRequested));
  }

  void _exitStreaming() {
    _cancelRevisionTimer();
    _probeGeneration++;
    _abortActiveRevisionProbe();
    _resetRevisionState();
  }

  void _enterAwaitingRegistration() => _isRegistered = false;
  void _enterRegistered() => _isRegistered = true;
  void _exitRegistrationRegion() => _isRegistered = false;

  void _exitRevisionProbeRegion() {
    _probeGeneration++;
    _revisionProbeInFlight = false;
    _abortActiveRevisionProbe();
  }

  void _enterRevisionProbing() {
    _revisionProbeInFlight = true;
    final generation = ++_probeGeneration;
    _launchRevisionProbe(generation);
  }

  void _exitRevisionProbing() {
    _revisionProbeInFlight = false;
    _abortActiveRevisionProbe();
  }

  void _exitRevisionReconnectDeferred() {
    _probeGeneration++;
    _revisionProbeInFlight = false;
    _hasDeferredRevisionReconnect = false;
    _abortActiveRevisionProbe();
  }

  void _enterReconnectBackoff() {
    _activeLeaf = .reconnectBackoff;
    final scheduledEpoch = ++_connectEpoch;
    final onBackoffFired = _onBackoffFired;
    if (onBackoffFired == null) return;
    final isProtocolMismatch = _protocolMismatchBackoff;
    final delay = isProtocolMismatch
        ? nextProtocolMismatchBackoffDelay()
        : nextBackoffDelay();
    _onBackoffScheduled?.call(delay, isProtocolMismatch);
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      if (_terminated || _isDraining || _connectEpoch != scheduledEpoch) return;
      final expectedEpoch = scheduledEpoch + 1;
      unawaited(
        dispatch(.retryTimerFired).then((transitioned) {
          if (transitioned &&
              !_terminated &&
              !_isDraining &&
              _activeLeaf == .connecting &&
              _connectEpoch == expectedEpoch) {
            onBackoffFired(expectedEpoch);
          }
        }),
      );
    });
  }

  void _exitReconnectBackoff() {
    _cancelReconnectTimer();
  }

  void _enterDraining() {
    _isDraining = true;
  }

  void _onTerminated() {
    _terminated = true;
    _isDraining = false;
    _activeLeaf = .terminated;
    _cancelAllTimersAndProbes();
  }

  void _resetAttempts(CasterLifecycleEvent? _, Object? _) {
    _reconnectAttempt = 0;
    _protocolMismatchBackoff = false;
  }

  void _recordDisconnectAttempt(CasterLifecycleEvent? _, Object? data) {
    _reconnectAttempt++;
    _protocolMismatchBackoff = data == true;
  }

  void _recordShutdownFromIdle(CasterLifecycleEvent? _, Object? _) {
    _wasStreamingBeforeShutdown = false;
  }

  void _recordShutdownFromActive(CasterLifecycleEvent? _, Object? _) {
    _wasStreamingBeforeShutdown = _activeLeaf == .streaming;
  }

  bool _canStartRevisionProbe(CasterLifecycleEvent? _, Object? _) =>
      _hasRevisionProbe && !_revisionReconnectRequested;

  bool _isCurrentProbeGeneration(CasterLifecycleEvent? _, Object? data) =>
      data is _RevisionProbeResult && data.generation == _probeGeneration;

  bool _isFirstBaselineProbe(CasterLifecycleEvent? _, Object? _) =>
      !_baselineProbeCompleted;

  bool _isNullOrMatchingRevision(CasterLifecycleEvent? _, Object? data) {
    if (data case final _RevisionProbeResult result) {
      return result.revision == null || result.revision == _connectedRevision;
    }
    return true;
  }

  bool _shouldDeferRevisionReconnect(CasterLifecycleEvent? _, Object? data) =>
      data is _RevisionProbeResult &&
      data.revision != null &&
      (_hasActiveUploadsProvider?.call() ?? false);

  bool _isCurrentPeriodicProbeRequest(CasterLifecycleEvent? _, Object? data) =>
      _hasRevisionProbe &&
      !_revisionProbeInFlight &&
      data is _PeriodicRevisionProbe &&
      data.generation == _probeGeneration;

  bool _isMatchingRevisionProbeResult(CasterLifecycleEvent? _, Object? data) =>
      data is _RevisionProbeResult &&
      data.generation == _probeGeneration &&
      data.revision != null &&
      data.revision == _connectedRevision;

  bool _isChangedRevisionWithUploadsIdle(
    CasterLifecycleEvent? _,
    Object? data,
  ) =>
      data is _RevisionProbeResult &&
      data.generation == _probeGeneration &&
      data.revision != null &&
      data.revision != _connectedRevision &&
      !(_hasActiveUploadsProvider?.call() ?? false);

  void _recordBaselineRevision(CasterLifecycleEvent? _, Object? data) {
    _baselineProbeCompleted = true;
    if (data case final _RevisionProbeResult result) {
      _connectedRevision = result.revision;
    }
  }

  void _recordDeferredRevisionReconnect(CasterLifecycleEvent? _, Object? data) {
    if (data case _RevisionProbeResult(:final revision?)) {
      _hasDeferredRevisionReconnect = true;
      _deferredNewRevision = revision;
      _probeGeneration++;
      _onRevisionReconnectDeferred?.call(_connectedRevision, revision);
    }
  }

  void _requestRevisionReconnect(CasterLifecycleEvent? _, Object? data) {
    if (data case _RevisionProbeResult(:final revision?)) {
      _deferredNewRevision = null;
      _revisionReconnectRequested = true;
      _onRevisionReconnectNeeded?.call(_connectedRevision, revision);
    }
  }

  void _startDeferredRollbackProbe(CasterLifecycleEvent? _, Object? _) {
    _revisionProbeInFlight = true;
    final generation = ++_probeGeneration;
    _launchRevisionProbe(generation);
  }

  void _finishInPlaceDeferredProbe(CasterLifecycleEvent? _, Object? data) {
    _revisionProbeInFlight = false;
    if (data case _RevisionProbeResult(:final revision?)) {
      _deferredNewRevision = revision;
    }
  }

  void _clearDeferredRevisionReconnect(CasterLifecycleEvent? _, Object? _) {
    _deferredNewRevision = null;
  }

  void _releaseDeferredRevisionReconnect(CasterLifecycleEvent? _, Object? _) {
    final nextRevision = _deferredNewRevision;
    _deferredNewRevision = null;
    if (nextRevision == null) return;
    _revisionReconnectRequested = true;
    _onRevisionReconnectNeeded?.call(_connectedRevision, nextRevision);
  }

  void _resetRevisionState() {
    _baselineProbeCompleted = false;
    _revisionProbeInFlight = false;
    _hasDeferredRevisionReconnect = false;
    _revisionReconnectRequested = false;
    _connectedRevision = null;
    _deferredNewRevision = null;
  }

  void _cancelReconnectTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  void _cancelRevisionTimer() {
    _revisionTimer?.cancel();
    _revisionTimer = null;
  }

  void _cancelAllTimersAndProbes() {
    _cancelReconnectTimer();
    _cancelRevisionTimer();
    _probeGeneration++;
    _abortActiveRevisionProbe();
  }

  void _abortActiveRevisionProbe() {
    final abort = _activeRevisionProbeAbort;
    _activeRevisionProbeAbort = null;
    if (abort != null && !abort.isCompleted) {
      abort.complete();
    }
    final client = _activeRevisionProbeClient;
    _activeRevisionProbeClient = null;
    client?.close(force: true);
  }

  void _launchRevisionProbe(int generation) {
    _abortActiveRevisionProbe();
    final abortSignal = Completer<void>();
    _activeRevisionProbeAbort = abortSignal;
    unawaited(
      _executeRevisionProbe(abortSignal).then((revision) {
        if (identical(_activeRevisionProbeAbort, abortSignal)) {
          _activeRevisionProbeAbort = null;
        }
        if (_terminated || _isDraining || generation != _probeGeneration) {
          return;
        }
        unawaited(
          _machine.handle(
            .probeCompleted,
            _RevisionProbeResult(generation: generation, revision: revision),
          ),
        );
      }),
    );
  }

  Future<String?> _executeRevisionProbe(Completer<void> abortSignal) async {
    final customProber = _revisionProber;
    if (customProber != null) {
      final raw = await _awaitWithAbortAndTimeout(
        Future<String?>.sync(customProber),
        timeout: _customProberTimeout,
        abortSignal: abortSignal,
      );
      return _normalizeRevision(raw);
    }
    final probeUri = _revisionProbeUri;
    if (probeUri == null) return null;
    return _probeRevisionOverHttp(probeUri, abortSignal: abortSignal);
  }

  Future<String?> _probeRevisionOverHttp(
    Uri probeUri, {
    required Completer<void> abortSignal,
  }) async {
    HttpClient? client;
    try {
      final bearer = await _fetchRevisionBearerToken(abortSignal);
      if (_revisionBearerTokenProvider != null &&
          (bearer == null || abortSignal.isCompleted)) {
        return null;
      }
      if (abortSignal.isCompleted) return null;
      final clientFuture = Future<HttpClient>.sync(
        _httpClientFactory ?? HttpClient.new,
      );
      final activeClient = await _awaitWithAbortAndTimeout<HttpClient>(
        clientFuture,
        timeout: _httpProbeTimeout,
        abortSignal: abortSignal,
      );
      if (activeClient == null) {
        unawaited(
          clientFuture.then(
            (lateClient) => lateClient.close(force: true),
            onError: (Object _, StackTrace _) {},
          ),
        );
        return null;
      }
      if (abortSignal.isCompleted) {
        activeClient.close(force: true);
        return null;
      }
      client = activeClient;
      _activeRevisionProbeClient = activeClient;
      activeClient.connectionTimeout = _httpProbeTimeout;
      return await _awaitWithAbortAndTimeout(
        _executeRevisionHeadRequest(activeClient, probeUri, bearer),
        timeout: _httpProbeTimeout,
        abortSignal: abortSignal,
      );
    } on Object {
      return null;
    } finally {
      if (identical(_activeRevisionProbeClient, client)) {
        _activeRevisionProbeClient = null;
      }
      client?.close(force: true);
    }
  }

  Future<String?> _fetchRevisionBearerToken(Completer<void> abortSignal) async {
    final tokenProvider = _revisionBearerTokenProvider;
    if (tokenProvider == null) return null;
    return _awaitWithAbortAndTimeout(
      tokenProvider(),
      timeout: _httpProbeTimeout,
      abortSignal: abortSignal,
    );
  }

  static Future<String?> _executeRevisionHeadRequest(
    HttpClient client,
    Uri probeUri,
    String? bearer,
  ) async {
    final request = await client.openUrl('HEAD', probeUri);
    request.followRedirects = false;
    request.persistentConnection = false;
    if (bearer != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode != HttpStatus.ok) return null;
    return _normalizeRevision(response.headers.value(castRevisionHeader));
  }

  static Future<T?> _awaitWithAbortAndTimeout<T>(
    Future<T?> future, {
    required Duration timeout,
    required Completer<void> abortSignal,
  }) async {
    if (abortSignal.isCompleted) return null;
    final result = Completer<T?>();
    void completeOnce(T? value) {
      if (!result.isCompleted) result.complete(value);
    }

    final timer = Timer(timeout, () => completeOnce(null));
    unawaited(abortSignal.future.then((_) => completeOnce(null)));
    unawaited(
      future.then(
        completeOnce,
        onError: (Object _, StackTrace _) => completeOnce(null),
      ),
    );
    try {
      return await result.future;
    } finally {
      timer.cancel();
    }
  }

  static String? _normalizeRevision(String? raw) {
    final trimmed = raw?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}
