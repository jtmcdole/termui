import 'dart:async';

import 'package:characters/characters.dart';
import 'package:clock/clock.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

import '../desktop_launch_env.dart';
import '../launch_config.dart';
import 'relay_connection_machine.dart';
import 'relay_connection_models.dart';

/// Result returned by [RelayConnectionManager.reloadSavedProfilesFromPersistence].
final class RelayReloadResult {
  /// Saved connection IDs whose `serverUrl` changed or which were removed.
  final List<RelayConnectionId> urlChangedOrRemoved;

  /// Saved connection IDs that should be reconnected after workspace cleanup.
  final List<RelayConnectionId> toReconnect;

  /// Creates a [RelayReloadResult].
  const RelayReloadResult({
    required this.urlChangedOrRemoved,
    required this.toReconnect,
  });

  /// Empty reload result with no affected or pending connections.
  static const RelayReloadResult empty = RelayReloadResult(
    urlChangedOrRemoved: <RelayConnectionId>[],
    toReconnect: <RelayConnectionId>[],
  );
}

/// Factory constructing a [CastClientRepository] for a single relay endpoint.
typedef RelayRepositoryFactory = CastClientRepository Function({
  required CastEndpoint endpoint,
  required IapTokenProvider? iapTokenProvider,
  required String? tlsCaPath,
  required void Function(Object error) onConnectError,
});

final class _ManagedRelayEntry {
  final RelayConnectionId id;
  final RelayConnectionSource source;
  final CastClientRepository repository;
  final RelayConnectionMachine machine;
  final FileUploadCoordinator uploadCoordinator;
  final Map<String, IapTokenProvider?> iapProviderCache =
      <String, IapTokenProvider?>{};
  final List<SessionSummary> directorySessions = <SessionSummary>[];
  final Set<SessionId> ownedSharedSessionIds = <SessionId>{};
  final void Function(Uri) onConnectingListener;
  final void Function(bool) onConnectFailedListener;
  final void Function(CastMessage) onMessageListener;
  final void Function(bool) onDisconnectedListener;

  RelayConnectionProfile profile;
  DateTime? connectedAtUtc;
  String? lastConnectError;
  int disconnectEpoch = 0;
  bool persistWebOnAuth = false;
  bool hasRuntimeIapOverride = false;
  bool hasFreshValidatedIap = false;

  _ManagedRelayEntry({
    required this.id,
    required this.source,
    required this.profile,
    required this.repository,
    required this.machine,
    required this.uploadCoordinator,
    required this.onConnectingListener,
    required this.onConnectFailedListener,
    required this.onMessageListener,
    required this.onDisconnectedListener,
  });
}

/// Pure-Dart coordinator managing simultaneous desktop relay connections (or a
/// single-origin connection on Web), their transports, file upload pipelines,
/// audience-scoped IAP token caches, and `v2` storage persistence.
final class RelayConnectionManager {
  /// Stable connection identifier used for single-origin Web workspaces.
  static const RelayConnectionId webPrimaryConnectionId = RelayConnectionId(
    'web-primary',
  );

  final RelayConnectionsPersistence _persistence;
  final RelayRepositoryFactory _repositoryFactory;
  final DesktopIapProviderBuilder _iapProviderBuilder;
  final Clock _clock;
  final bool _isDesktopHost;
  final void Function()? _onChanged;
  final void Function(RelayConnectionId id, String message)? _onAuthFailed;
  final void Function(RelayConnectionId id, List<SessionSummary> sessions)?
  _onDirectoryUpdated;
  final void Function(RelayConnectionId id, FileUploadProgress? progress)?
  _onUploadProgressChanged;
  final void Function(RelayConnectionId id, String message)? _onUploadError;
  final void Function(RelayConnectionId id, String message)? _onError;
  final void Function(RelayConnectionId id, String code, String message)?
  _onProtocolError;
  final void Function(RelayConnectionId id)? _onDisconnected;
  final void Function(RelayConnectionId id, Object error)? _onConnectError;

  final Map<RelayConnectionId, _ManagedRelayEntry> _entries =
      <RelayConnectionId, _ManagedRelayEntry>{};

  CastLaunchConfig? _launchConfig;
  RelayConnectionId? _defaultShareConnectionId;
  int _nextIdCounter = 1;
  int _maxScrollbackCachedRows;
  bool _disposed = false;
  ClientConnectionState _disposedAggregateState = .unconnected;

  /// Creates a [RelayConnectionManager] and hydrates persisted `v2` (or
  /// migrated `v1`) profiles from `persistence`.
  RelayConnectionManager({
    required this._persistence,
    required this._repositoryFactory,
    required this._isDesktopHost,
    this._iapProviderBuilder = buildDesktopIapTokenProvider,
    this._clock = const Clock(),
    CastLaunchConfig? initialLaunchConfig,
    int maxScrollbackCachedRows = ScrollbackPageCache.defaultMaxCachedRows,
    this._onChanged,
    this._onAuthFailed,
    this._onDirectoryUpdated,
    this._onUploadProgressChanged,
    this._onUploadError,
    this._onError,
    this._onProtocolError,
    this._onDisconnected,
    this._onConnectError,
  }) : _launchConfig = initialLaunchConfig,
       _maxScrollbackCachedRows = maxScrollbackCachedRows.clamp(
         0,
         BufferFrameCodec.maxScrollbackLinesLimit,
       ) {
    _hydrateFromPersistence();
  }

  /// Whether this manager has been disposed.
  bool get isDisposed => _disposed;

  /// Designated default share target connection ID, if any.
  RelayConnectionId? get defaultShareConnectionId => _defaultShareConnectionId;

  /// Identifier of the first managed connection (`saved` > `cliEphemeral` >
  /// `managedLocal`), or `null` when no connections exist.
  RelayConnectionId? get primaryConnectionId {
    for (final source in RelayConnectionSource.values) {
      for (final entry in _entries.values) {
        if (entry.source == source) return entry.id;
      }
    }
    return null;
  }

  /// Whether any managed connection is currently connecting, authenticating,
  /// authenticated, reconnecting, or in `authFailed`.
  bool get hasActiveConnections {
    for (final entry in _entries.values) {
      if (entry.machine.connectionState != .unconnected) return true;
    }
    return false;
  }

  /// Records a transport or IAP connect [error] against [connectionId] (or the
  /// primary connection when omitted) without duplicating identical messages.
  void recordConnectError(Object error, {RelayConnectionId? connectionId}) {
    if (_disposed) return;
    final targetId = connectionId ?? primaryConnectionId;
    if (targetId == null) return;
    _handleTransportConnectError(targetId, error);
  }

  /// Ordered unmodifiable snapshots of all managed connections (`saved`, then
  /// `cliEphemeral`, then `managedLocal`).
  List<RelayConnectionSnapshot> get connections {
    final ordered = <RelayConnectionSnapshot>[
      for (final source in RelayConnectionSource.values)
        for (final entry in _entries.values)
          if (entry.source == source) _snapshotFor(entry),
    ];
    return List<RelayConnectionSnapshot>.unmodifiable(ordered);
  }

  /// Returns the live snapshot for [id], or `null` if unknown.
  RelayConnectionSnapshot? connectionById(RelayConnectionId id) {
    final entry = _entries[id];
    return entry == null ? null : _snapshotFor(entry);
  }

  /// Highest-severity aggregate connection state across all entries
  /// (`authFailed` > `connecting`/`reconnecting` > `authenticated` >
  /// `unconnected`).
  ClientConnectionState get aggregateConnectionState {
    if (_disposed) return _disposedAggregateState;
    var best = ClientConnectionState.unconnected;
    for (final entry in _entries.values) {
      final current = entry.machine.connectionState;
      if (_stateSeverity(current) > _stateSeverity(best)) {
        best = current;
      }
    }
    return best;
  }

  /// All available remote directory sessions across connections, excluding
  /// locally owned outbound shares for each connection.
  List<RemoteSessionEntry> get availableRemoteSessions {
    final result = <RemoteSessionEntry>[
      for (final source in RelayConnectionSource.values)
        for (final entry in _entries.values)
          if (entry.source == source)
            for (final session in entry.directorySessions)
              if (!entry.ownedSharedSessionIds.contains(session.id))
                (connectionId: entry.id, session: session),
    ];
    return List<RemoteSessionEntry>.unmodifiable(result);
  }

  /// Whether at least one saved profile exists in this manager.
  bool get hasSavedProfiles {
    for (final entry in _entries.values) {
      if (entry.source == .saved) return true;
    }
    return false;
  }

  /// Sets whether Web `AuthAcceptedFrame` should persist credentials for [id].
  void setWebPersistOnAuth(RelayConnectionId id, {required bool persist}) {
    final entry = _entries[id];
    if (entry != null) {
      entry.persistWebOnAuth = persist;
    }
  }

  /// Returns the underlying [CastClientRepository] for [id], if present.
  CastClientRepository? repositoryFor(RelayConnectionId id) =>
      _entries[id]?.repository;

  /// Returns the current disconnect epoch for [id], or `-1` if [id] no longer
  /// exists (used to race-guard async `host.startShare` calls).
  int disconnectEpochFor(RelayConnectionId id) =>
      _entries[id]?.disconnectEpoch ?? -1;

  /// Returns the latest advertised subscriber count for [ref], or `0`.
  int subscriberCountFor(RemoteSessionRef ref) {
    final entry = _entries[ref.connectionId];
    if (entry == null) return 0;
    for (final session in entry.directorySessions) {
      if (session.id == ref.sessionId) return session.subscriberCount;
    }
    return 0;
  }

  /// Whether [ref] appears in its connection's directory with `allowSpawn`.
  bool canSpawnRemoteSession(RemoteSessionRef ref) {
    final entry = _entries[ref.connectionId];
    if (entry == null) return false;
    for (final session in entry.directorySessions) {
      if (session.id == ref.sessionId) return session.allowSpawn;
    }
    return false;
  }

  /// Resolves the share target for `Ctrl+\ b` local pane sharing.
  ShareTargetResolution resolveShareTarget() {
    final candidates = <RelayConnectionId>[
      for (final source in RelayConnectionSource.values)
        for (final entry in _entries.values)
          if (entry.source == source && entry.profile.isShareCapable) entry.id,
    ];
    if (candidates.isEmpty) return const ShareTargetUnavailable();
    final preferred = _defaultShareConnectionId;
    if (preferred != null && candidates.contains(preferred)) {
      return ShareTargetResolved(preferred);
    }
    if (candidates.length == 1) {
      return ShareTargetResolved(candidates.first);
    }
    return ShareTargetAmbiguous(candidates);
  }

  /// Builds the resolved [RelayShareConfig] for sharing a local pane to [id].
  RelayShareConfig? shareConfigFor(RelayConnectionId id) {
    final entry = _entries[id];
    if (entry == null) return null;
    final clientUri = CastLaunchConfig.parseRelayUri(entry.profile.serverUrl);
    final casterUri = CastLaunchConfig.deriveCasterServerUri(clientUri);
    final tlsCa =
        casterUri.scheme == 'wss' && entry.profile.tlsCaPath.isNotEmpty
        ? entry.profile.tlsCaPath
        : null;
    return (
      casterServerUri: casterUri,
      casterToken: entry.profile.casterToken,
      iapTokenProvider: _resolveIapProviderForEntry(entry, casterUri),
      tlsCaPath: tlsCa,
    );
  }

  /// Starts configured auto-connections and registers any CLI/Web launch
  /// endpoint from [config].
  Future<void> startAutoConnections(CastLaunchConfig config) async {
    _ensureNotDisposed();
    _launchConfig = config;
    if (!_isDesktopHost) {
      await _startWebConnection(config);
      return;
    }
    final toDial = <RelayConnectionId>[
      for (final entry in _entries.values)
        if (entry.source == .saved && entry.profile.autoConnect) entry.id,
    ];
    if (_hasExplicitLaunchRelay(config)) {
      final cliId = _resolveOrRegisterCliConnection(config);
      if (!toDial.contains(cliId)) {
        toDial.add(cliId);
      }
    }
    if (toDial.isEmpty) return;
    await [for (final id in toDial) _connectIgnoringError(id)].wait;
  }

  static bool _hasExplicitLaunchRelay(CastLaunchConfig config) =>
      config.hasExplicitServerUrl ||
      (!config.promptForConnection &&
          (config.serverUri != CastLaunchConfig.defaultServerUri ||
              config.token.isNotEmpty ||
              config.casterToken.isNotEmpty ||
              config.iapServiceAccount.isNotEmpty ||
              config.iapKeyFilePath.isNotEmpty ||
              config.iapTokenProvider != null ||
              config.iapTokenProviderFactory != null ||
              config.tlsCaPath.isNotEmpty));

  /// Adds a new saved [profile], persists `v2` storage, and optionally connects.
  Future<RelayConnectionId> addProfile(
    RelayConnectionProfile profile, {
    bool setDefaultShare = false,
    bool connectNow = true,
  }) async {
    _ensureNotDisposed();
    final validated = _validateAndNormalizeProfile(profile);
    final prebuiltIap = _buildValidatedIapProvider(validated);
    if (!_isDesktopHost) {
      return _upsertWebProfile(
        validated,
        connectNow: connectNow,
        prebuiltIap: prebuiltIap,
      );
    }
    final assignedId = _allocateUniqueId(validated.id);
    final finalProfile = validated.copyWith(id: assignedId);
    final entry = _createEntry(
      id: assignedId,
      source: .saved,
      profile: finalProfile,
      hasRuntimeIapOverride: true,
    );
    _cachePrebuiltIap(entry, finalProfile, prebuiltIap);
    _entries[assignedId] = entry;
    if (setDefaultShare && finalProfile.isShareCapable) {
      _defaultShareConnectionId = assignedId;
    }
    _persistSavedStore();
    _onChanged?.call();
    if (connectNow) {
      await connect(assignedId);
    }
    return assignedId;
  }

  /// Persists edits to an existing connection [profile] without reconnecting.
  ///
  /// When `serverUrl` changes on an active connection, disconnects the old
  /// transport, increments `disconnectEpoch`, and aborts in-flight uploads
  /// before returning [ProfileUpdateEffect.serverUrlChanged] so the workspace
  /// can close stale remote panes prior to calling [connect].
  Future<ProfileUpdateEffect> saveProfile(
    RelayConnectionProfile profile, {
    bool? setDefaultShare,
  }) async {
    _ensureNotDisposed();
    final entry = _entries[profile.id];
    if (entry == null) {
      throw StateError('Unknown relay connection: ${profile.id.value}');
    }
    final validated = _validateAndNormalizeProfile(profile);
    final prebuiltIap = _buildValidatedIapProvider(validated);
    final previous = entry.profile;
    final urlChanged = previous.serverUrl != validated.serverUrl;
    final transportChanged = _didTransportConfigChange(previous, validated);
    final hasKeyRotation = validated.iap.keyFilePath.isNotEmpty;
    final wasActive = entry.machine.connectionState != .unconnected;

    entry.profile = validated;
    entry.hasRuntimeIapOverride = true;
    if (setDefaultShare == true && validated.isShareCapable) {
      _defaultShareConnectionId = entry.id;
    } else if (_defaultShareConnectionId == entry.id &&
        (setDefaultShare == false || !validated.isShareCapable)) {
      _defaultShareConnectionId = null;
    }

    if (urlChanged || transportChanged || hasKeyRotation) {
      entry.iapProviderCache.clear();
    }
    _cachePrebuiltIap(entry, validated, prebuiltIap);
    _persistUpdatedEntry(
      entry,
      validated,
      transportChanged: urlChanged || transportChanged,
    );

    if (urlChanged) {
      await _teardownEntryTransport(entry);
      _onChanged?.call();
      return .serverUrlChanged;
    }
    _onChanged?.call();
    if ((transportChanged || hasKeyRotation) && wasActive) {
      return .requiresReconnect;
    }
    return .saved;
  }

  void _persistUpdatedEntry(
    _ManagedRelayEntry entry,
    RelayConnectionProfile validated, {
    required bool transportChanged,
  }) {
    if (entry.source == .saved && _isDesktopHost) {
      _persistSavedStore();
      return;
    }
    if (_isDesktopHost) return;
    entry.persistWebOnAuth = validated.clientToken.isNotEmpty;
    final shouldPersistWeb =
        validated.clientToken.isNotEmpty &&
        !transportChanged &&
        (entry.machine.connectionState == .authenticated ||
            !validated.autoConnect);
    if (shouldPersistWeb) {
      _persistence.save(
        RelayConnectionsStore(connections: <RelayConnectionProfile>[validated]),
      );
    }
  }

  /// Disconnects and removes saved profile [id], scrubbing legacy `v1` storage
  /// when deleting a migrated or final saved profile.
  Future<void> removeProfile(RelayConnectionId id) async {
    _ensureNotDisposed();
    final entry = _entries[id];
    if (entry == null) return;
    if (entry.source != .saved) {
      await unregisterRuntimeConnection(id);
      return;
    }
    await _teardownEntryTransport(entry);
    _entries.remove(id);
    if (_defaultShareConnectionId == id) {
      _defaultShareConnectionId = null;
    }
    await _disposeEntry(entry);
    final remainingSaved = _savedProfiles();
    _persistSavedStore();
    if (remainingSaved.isEmpty || id == migratedDefaultRelayConnectionId) {
      _persistence.clearLegacyCredentials();
    }
    _onChanged?.call();
  }

  /// Connects or reconnects entry [id] using its current profile settings.
  Future<void> connect(RelayConnectionId id) async {
    _ensureNotDisposed();
    final entry = _entries[id];
    if (entry == null) return;
    final uri = CastLaunchConfig.parseRelayUri(entry.profile.serverUrl);
    final tlsCa = uri.scheme == 'wss' && entry.profile.tlsCaPath.isNotEmpty
        ? entry.profile.tlsCaPath
        : null;
    final reuseValidated = entry.hasFreshValidatedIap;
    entry.hasFreshValidatedIap = false;
    if (entry.profile.iap.keyFilePath.isNotEmpty && !reuseValidated) {
      entry.iapProviderCache.clear();
    }
    final iapProvider = _resolveIapProviderForEntry(entry, uri);
    entry.lastConnectError = null;
    _onChanged?.call();
    final transport = entry.repository.transport;
    final matchesInitialTransport =
        entry.machine.connectionState == .unconnected &&
        !transport.isConnected &&
        transport.serverUri == uri &&
        transport.token == entry.profile.clientToken &&
        transport.tlsCaPath == tlsCa &&
        identical(transport.iapTokenProvider, iapProvider);
    if (matchesInitialTransport) {
      await entry.repository.connect(retryOnFailure: true);
      return;
    }
    await entry.repository.reconnect(
      (serverUri: uri, token: entry.profile.clientToken),
      iapTokenProvider: iapProvider,
      replaceIapTokenProvider: true,
      tlsCaPath: tlsCa,
      replaceTlsCaPath: true,
    );
  }

  /// Disconnects entry [id], cancels reconnect retries and active uploads, and
  /// bumps its `disconnectEpoch`.
  Future<void> disconnect(RelayConnectionId id) async {
    _ensureNotDisposed();
    final entry = _entries[id];
    if (entry == null) return;
    await _teardownEntryTransport(entry);
    _onChanged?.call();
  }

  /// Disconnects every managed connection in parallel, returning any errors
  /// encountered without abandoning sibling teardowns.
  Future<List<Object>> disconnectAll() async {
    _ensureNotDisposed();
    final errors = <Object>[];
    final snapshot = [..._entries.values];
    await [
      for (final entry in snapshot)
        _runGuarded(() => _teardownEntryTransport(entry), errors),
    ].wait;
    _onChanged?.call();
    return errors;
  }

  /// Reconciles persisted `v2` saved profiles from storage (for example after
  /// importing a `.fterm.zip` settings bundle) without disturbing non-persisted
  /// `cliEphemeral` or `managedLocal` runtime connections.
  ///
  /// When [autoReconnect] is `false`, returns the lists of removed/URL-changed
  /// connection IDs and IDs pending reconnect so callers (such as
  /// `FtermWorkspaceController`) can close open remote panes and stop local
  /// shares before invoking [connectMany].
  ///
  /// On Web hosts (`!_isDesktopHost`), ignores non-same-origin relay profiles
  /// and refreshes the single same-origin Web connection when present.
  Future<RelayReloadResult> reloadSavedProfilesFromPersistence({
    bool autoReconnect = true,
  }) async {
    _ensureNotDisposed();
    if (!_isDesktopHost) {
      final config = _launchConfig;
      if (config != null) {
        return _reloadWebSameOriginProfile(
          config,
          autoReconnect: autoReconnect,
        );
      }
      return RelayReloadResult.empty;
    }
    final store = _persistence.load();
    final incomingById = <RelayConnectionId, RelayConnectionProfile>{
      for (final profile in store.connections) profile.id: profile,
    };
    final urlChangedOrRemoved = <RelayConnectionId>[];
    final toReconnect = <RelayConnectionId>[];

    // Update or remove existing saved entries while preserving runtime entries.
    final existingSavedIds = <RelayConnectionId>[
      for (final entry in _entries.values)
        if (entry.source == .saved) entry.id,
    ];
    for (final id in existingSavedIds) {
      if (_disposed) return RelayReloadResult.empty;
      final entry = _entries[id];
      if (entry == null) continue;
      final incoming = incomingById.remove(id);
      if (incoming == null) {
        urlChangedOrRemoved.add(id);
        await _teardownEntryTransport(entry);
        if (_disposed) return RelayReloadResult.empty;
        _entries.remove(id);
        await _disposeEntry(entry);
        if (_disposed) return RelayReloadResult.empty;
        continue;
      }
      final outcome = await _reconcileSavedEntry(entry, incoming);
      if (_disposed) return RelayReloadResult.empty;
      if (outcome.urlChanged) urlChangedOrRemoved.add(id);
      if (outcome.shouldReconnect) toReconnect.add(id);
    }
    if (_disposed) return RelayReloadResult.empty;

    // Add newly imported saved profiles.
    for (final profile in incomingById.values) {
      final entry = _createEntry(
        id: profile.id,
        source: .saved,
        profile: profile,
        hasRuntimeIapOverride: true,
      );
      _entries[profile.id] = entry;
      if (profile.autoConnect) {
        toReconnect.add(profile.id);
      }
    }

    final defaultId = store.defaultShareConnectionId;
    _defaultShareConnectionId =
        defaultId != null &&
            (_entries[defaultId]?.profile.isShareCapable ?? false)
        ? defaultId
        : null;
    _onChanged?.call();

    if (autoReconnect) {
      await connectMany(toReconnect);
    }
    return RelayReloadResult(
      urlChangedOrRemoved: List<RelayConnectionId>.unmodifiable(
        urlChangedOrRemoved,
      ),
      toReconnect: List<RelayConnectionId>.unmodifiable(toReconnect),
    );
  }

  /// Connects each connection in [ids] sequentially, isolating transport
  /// errors per profile so one unreachable relay does not abort the rest.
  Future<void> connectMany(Iterable<RelayConnectionId> ids) async {
    for (final id in ids) {
      if (_disposed) return;
      await _connectIgnoringError(id);
    }
  }

  Future<RelayReloadResult> _reloadWebSameOriginProfile(
    CastLaunchConfig config, {
    required bool autoReconnect,
  }) async {
    final stored = _persistence.load();
    final targetUri = config.serverUri;
    RelayConnectionProfile? sameOrigin;
    for (final profile in stored.connections) {
      final parsed = Uri.tryParse(profile.serverUrl);
      if (parsed != null && _isSameWebOrigin(parsed, targetUri)) {
        sameOrigin = profile;
        break;
      }
    }
    if (sameOrigin == null) return RelayReloadResult.empty;
    final webProfile = RelayConnectionProfile(
      id: webPrimaryConnectionId,
      name: sameOrigin.name,
      emoji: sameOrigin.emoji,
      serverUrl: '${config.serverUri}',
      clientToken: sameOrigin.clientToken.isNotEmpty
          ? sameOrigin.clientToken
          : config.token,
      casterToken: sameOrigin.casterToken,
      autoConnect: sameOrigin.autoConnect,
    ).normalized();
    final id = _replaceSingleWebEntry(webProfile, source: .saved);
    _onChanged?.call();
    if (_disposed) return RelayReloadResult.empty;
    final shouldConnect =
        webProfile.autoConnect &&
        (!config.promptForConnection || webProfile.clientToken.isNotEmpty);
    final toReconnect = shouldConnect
        ? <RelayConnectionId>[id]
        : const <RelayConnectionId>[];
    if (autoReconnect && shouldConnect) {
      await _connectIgnoringError(id);
    }
    return RelayReloadResult(
      urlChangedOrRemoved: const <RelayConnectionId>[],
      toReconnect: toReconnect,
    );
  }

  static bool _isSameWebOrigin(Uri candidate, Uri target) =>
      candidate.scheme.toLowerCase() == target.scheme.toLowerCase() &&
      candidate.host.toLowerCase() == target.host.toLowerCase() &&
      candidate.port == target.port;

  Future<({bool urlChanged, bool shouldReconnect})> _reconcileSavedEntry(
    _ManagedRelayEntry entry,
    RelayConnectionProfile incoming,
  ) async {
    final previous = entry.profile;
    final urlChanged = previous.serverUrl != incoming.serverUrl;
    final transportChanged = _didTransportConfigChange(previous, incoming);
    final wasActive = entry.machine.connectionState != .unconnected;
    entry.profile = incoming;
    entry.hasRuntimeIapOverride = true;
    if (urlChanged || transportChanged) {
      entry.iapProviderCache.clear();
    }
    if (urlChanged) {
      await _teardownEntryTransport(entry);
      return (
        urlChanged: true,
        shouldReconnect: wasActive || (_isDesktopHost && incoming.autoConnect),
      );
    }
    return (urlChanged: false, shouldReconnect: transportChanged && wasActive);
  }

  /// Registers a non-persisted runtime connection (`cliEphemeral` or
  /// `managedLocal` for `#708`).
  RelayConnectionId registerRuntimeConnection(
    RelayConnectionProfile profile, {
    required RelayConnectionSource source,
  }) {
    _ensureNotDisposed();
    if (source == .saved) {
      throw ArgumentError.value(
        source,
        'source',
        'Use addProfile for saved connections.',
      );
    }
    final validated = _validateAndNormalizeProfile(
      profile,
      allowAmbientWsTlsCa: true,
    );
    if (!_isDesktopHost) {
      return _replaceSingleWebEntry(validated, source: source);
    }
    final assignedId = _allocateUniqueId(validated.id);
    final entry = _createEntry(
      id: assignedId,
      source: source,
      profile: validated.copyWith(id: assignedId),
    );
    _entries[assignedId] = entry;
    _onChanged?.call();
    return assignedId;
  }

  /// Disconnects and disposes a non-persisted runtime connection [id].
  Future<void> unregisterRuntimeConnection(RelayConnectionId id) async {
    _ensureNotDisposed();
    final entry = _entries[id];
    if (entry == null || entry.source == .saved) return;
    await _teardownEntryTransport(entry);
    _entries.remove(id);
    if (_defaultShareConnectionId == id) {
      _defaultShareConnectionId = null;
    }
    await _disposeEntry(entry);
    _onChanged?.call();
  }

  /// Promotes a `cliEphemeral` or `managedLocal` connection into a persisted
  /// `saved` profile without dropping its live transport.
  Future<RelayConnectionId> promoteRuntimeConnectionToSaved(
    RelayConnectionId id,
  ) async {
    _ensureNotDisposed();
    final entry = _entries[id];
    if (entry == null) {
      throw StateError('Unknown relay connection: ${id.value}');
    }
    if (entry.source == .saved) return id;
    final promoted =
        _ManagedRelayEntry(
            id: entry.id,
            source: .saved,
            profile: entry.profile,
            repository: entry.repository,
            machine: entry.machine,
            uploadCoordinator: entry.uploadCoordinator,
            onConnectingListener: entry.onConnectingListener,
            onConnectFailedListener: entry.onConnectFailedListener,
            onMessageListener: entry.onMessageListener,
            onDisconnectedListener: entry.onDisconnectedListener,
          )
          ..connectedAtUtc = entry.connectedAtUtc
          ..lastConnectError = entry.lastConnectError
          ..disconnectEpoch = entry.disconnectEpoch
          ..persistWebOnAuth = entry.persistWebOnAuth
          ..hasRuntimeIapOverride = entry.hasRuntimeIapOverride;
    promoted.iapProviderCache.addAll(entry.iapProviderCache);
    promoted.directorySessions.addAll(entry.directorySessions);
    promoted.ownedSharedSessionIds.addAll(entry.ownedSharedSessionIds);
    _entries[id] = promoted;
    _persistSavedStore();
    _onChanged?.call();
    return id;
  }

  /// Updates the set of outbound local share session IDs owned by this desktop
  /// workspace on [id] for self-cast filtering.
  void setOwnedShareSessions(RelayConnectionId id, Set<SessionId> ids) {
    if (_disposed) return;
    final entry = _entries[id];
    if (entry == null) return;
    entry.ownedSharedSessionIds
      ..clear()
      ..addAll(ids);
    _onChanged?.call();
  }

  /// Opens a reference-counted [RemoteTerminalPort] for [ref].
  RemoteTerminalPort openTerminalPort(
    RemoteSessionRef ref, {
    String? portId,
    int? initialCols,
    int? initialRows,
  }) {
    _ensureNotDisposed();
    final entry = _entries[ref.connectionId];
    if (entry == null) {
      throw StateError('Unknown relay connection: ${ref.connectionId.value}');
    }
    return entry.repository.openTerminalPort(
      ref.sessionId,
      portId: portId,
      initialCols: initialCols,
      initialRows: initialRows,
    );
  }

  /// Current [FileUploadProgress] for [id], or `null` when idle.
  FileUploadProgress? uploadProgressFor(RelayConnectionId id) =>
      _entries[id]?.uploadCoordinator.progress;

  /// Resolves an audience-scoped [IapTokenProvider] for [targetUri] using
  /// connection [id]'s IAP settings (`wss://` only).
  IapTokenProvider? resolveIapProviderFor(RelayConnectionId id, Uri targetUri) {
    final entry = _entries[id];
    if (entry == null) return null;
    return _resolveIapProviderForEntry(entry, targetUri);
  }

  /// Dispatches a remote shell spawn request for [ref].
  bool requestSpawnSession(RemoteSessionRef ref, {int? maxScrollbackLines}) {
    if (_disposed) return false;
    final entry = _entries[ref.connectionId];
    if (entry == null) return false;
    return entry.repository.requestSpawnSession(
      ref.sessionId,
      maxScrollbackLines: maxScrollbackLines,
    );
  }

  /// Requests an immediate keyframe for [ref].
  void requestKeyframe(RemoteSessionRef ref) {
    if (_disposed) return;
    _entries[ref.connectionId]?.repository.requestKeyframe(ref.sessionId);
  }

  /// Uploads dropped [files] to [ref] via its connection's upload coordinator.
  Future<bool> uploadFiles(
    RemoteSessionRef ref,
    List<DroppedFileSource> files,
  ) async {
    _ensureNotDisposed();
    final entry = _entries[ref.connectionId];
    if (entry == null) return false;
    return entry.uploadCoordinator.uploadFiles(ref.sessionId, files);
  }

  /// Cancels any active file upload on connection [id].
  void cancelUpload(RelayConnectionId id) {
    if (_disposed) return;
    _entries[id]?.uploadCoordinator.cancel();
  }

  /// Cancels active file uploads across every connection.
  void cancelAllUploads() {
    if (_disposed) return;
    for (final entry in _entries.values) {
      entry.uploadCoordinator.cancel();
    }
  }

  /// Updates the scrollback row cache cap for all existing and future
  /// repositories managed by this instance.
  void setMaxScrollbackCachedRows(int maxRows) {
    if (_disposed) return;
    final clamped = maxRows.clamp(0, BufferFrameCodec.maxScrollbackLinesLimit);
    if (clamped == _maxScrollbackCachedRows) return;
    _maxScrollbackCachedRows = clamped;
    for (final entry in _entries.values) {
      entry.repository.setMaxScrollbackCachedRows(clamped);
    }
  }

  /// Clears owned local share metadata, disconnects transports, and cancels
  /// uploads ahead of a desktop self-update swap.
  void prepareForUpdateSwap() {
    if (_disposed) return;
    for (final entry in _entries.values) {
      entry.disconnectEpoch += 1;
      entry.connectedAtUtc = null;
      entry.ownedSharedSessionIds.clear();
      entry.uploadCoordinator.cancel();
      entry.machine.markUnconnected();
      unawaited(entry.repository.disconnect());
    }
  }

  /// Disposes all transports, upload coordinators, and state machines in
  /// parallel.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposedAggregateState = aggregateConnectionState;
    _disposed = true;
    final entries = [..._entries.values];
    _entries.clear();
    final errors = <Object>[];
    await [
      for (final entry in entries)
        _runGuarded(() => _disposeEntry(entry), errors),
    ].wait;
  }

  void _ensureNotDisposed() {
    if (_disposed) {
      throw StateError('RelayConnectionManager has been disposed.');
    }
  }

  void _hydrateFromPersistence() {
    final store = _persistence.load();
    _defaultShareConnectionId = store.defaultShareConnectionId;
    if (!_isDesktopHost) {
      return;
    }
    for (final profile in store.connections) {
      _entries[profile.id] = _createEntry(
        id: profile.id,
        source: .saved,
        profile: profile,
      );
    }
    final defaultId = _defaultShareConnectionId;
    if (defaultId != null &&
        !(_entries[defaultId]?.profile.isShareCapable ?? false)) {
      _defaultShareConnectionId = null;
    }
  }

  Future<void> _startWebConnection(CastLaunchConfig config) async {
    final stored = _persistence.load();
    final targetUrl = '${config.serverUri}';
    var token = config.token;
    var autoConnect = !config.promptForConnection;
    if (stored.connections.isNotEmpty &&
        stored.connections.first.serverUrl == targetUrl) {
      final saved = stored.connections.first;
      autoConnect = saved.autoConnect;
      if (token.isEmpty && saved.clientToken.isNotEmpty) {
        token = saved.clientToken;
      }
    }
    final webProfile = RelayConnectionProfile(
      id: webPrimaryConnectionId,
      name: '',
      serverUrl: targetUrl,
      clientToken: token,
      autoConnect: autoConnect,
    ).normalized();
    final id = _replaceSingleWebEntry(webProfile, source: .saved);
    final shouldConnect =
        autoConnect && (!config.promptForConnection || token.isNotEmpty);
    if (shouldConnect) {
      await _connectIgnoringError(id);
    }
  }

  Future<RelayConnectionId> _upsertWebProfile(
    RelayConnectionProfile profile, {
    required bool connectNow,
    IapTokenProvider? prebuiltIap,
  }) async {
    final existing = _entries[webPrimaryConnectionId];
    final urlChanged =
        existing != null && existing.profile.serverUrl != profile.serverUrl;
    if (urlChanged) {
      await _teardownEntryTransport(existing);
    }
    final id = _replaceSingleWebEntry(
      profile.copyWith(id: webPrimaryConnectionId),
      source: .saved,
    );
    final entry = _entries[id];
    if (entry != null) {
      _cachePrebuiltIap(entry, entry.profile, prebuiltIap);
    }
    _onChanged?.call();
    if (connectNow) {
      await connect(id);
    }
    return id;
  }

  RelayConnectionId _replaceSingleWebEntry(
    RelayConnectionProfile profile, {
    required RelayConnectionSource source,
  }) {
    final existing = _entries[webPrimaryConnectionId];
    if (existing != null) {
      existing.profile = profile.copyWith(id: webPrimaryConnectionId);
      existing.persistWebOnAuth = profile.clientToken.isNotEmpty;
      return webPrimaryConnectionId;
    }
    final entry = _createEntry(
      id: webPrimaryConnectionId,
      source: source,
      profile: profile.copyWith(id: webPrimaryConnectionId),
    )..persistWebOnAuth = profile.clientToken.isNotEmpty;
    _entries[webPrimaryConnectionId] = entry;
    return webPrimaryConnectionId;
  }

  RelayConnectionId _resolveOrRegisterCliConnection(CastLaunchConfig config) {
    final cliUrl = '${config.serverUri}';
    final existing = _findMatchingCliEntry(config, cliUrl);
    if (existing != null) return existing;
    final (:gcloudPath, :gcloudEnvironment) = _resolveCliGcloudDefaults(config);
    final profile = RelayConnectionProfile(
      id: const RelayConnectionId('cli-ephemeral'),
      name: '',
      serverUrl: cliUrl,
      clientToken: config.token,
      casterToken: config.casterToken,
      iap: RelayIapConfig(
        serviceAccount: config.iapServiceAccount.trim(),
        keyFilePath: config.iapKeyFilePath.trim(),
        gcloudPath: gcloudPath,
        gcloudEnvironment: gcloudEnvironment,
      ),
      tlsCaPath: config.tlsCaPath.trim(),
      autoConnect: true,
    ).normalized();
    return registerRuntimeConnection(profile, source: .cliEphemeral);
  }

  RelayConnectionId? _findMatchingCliEntry(
    CastLaunchConfig config,
    String cliUrl,
  ) {
    final hasExtraOverrides = _hasCliExtraOverrides(config);
    for (final entry in _entries.values) {
      if (entry.profile.serverUrl != cliUrl) continue;
      if (entry.source == .cliEphemeral) return entry.id;
      if (entry.source != .saved || hasExtraOverrides) continue;
      if (config.token.isEmpty || entry.profile.clientToken == config.token) {
        return entry.id;
      }
    }
    return null;
  }

  static bool _hasCliExtraOverrides(CastLaunchConfig config) =>
      config.casterToken.isNotEmpty ||
      config.iapServiceAccount.trim().isNotEmpty ||
      config.iapKeyFilePath.trim().isNotEmpty ||
      config.gcloudPath.trim().isNotEmpty ||
      config.tlsCaPath.trim().isNotEmpty ||
      config.iapTokenProvider != null ||
      config.iapTokenProviderFactory != null;

  ({String gcloudPath, Map<String, String> gcloudEnvironment})
  _resolveCliGcloudDefaults(CastLaunchConfig config) {
    final explicit = config.gcloudPath.trim();
    if (explicit.isNotEmpty) {
      return (
        gcloudPath: explicit,
        gcloudEnvironment: const <String, String>{},
      );
    }
    for (final entry in _entries.values) {
      if (entry.source == .saved && entry.profile.iap.gcloudPath.isNotEmpty) {
        return (
          gcloudPath: entry.profile.iap.gcloudPath,
          gcloudEnvironment: entry.profile.iap.gcloudEnvironment,
        );
      }
    }
    return (gcloudPath: '', gcloudEnvironment: const <String, String>{});
  }

  _ManagedRelayEntry _createEntry({
    required RelayConnectionId id,
    required RelayConnectionSource source,
    required RelayConnectionProfile profile,
    bool hasRuntimeIapOverride = false,
  }) {
    final uri = CastLaunchConfig.parseRelayUri(profile.serverUrl);
    final tlsCa = uri.scheme == 'wss' && profile.tlsCaPath.isNotEmpty
        ? profile.tlsCaPath
        : null;
    final initialIap = _matchLaunchIapProvider(
      profile,
      uri,
      hasRuntimeIapOverride: hasRuntimeIapOverride,
    );
    final repository = _repositoryFactory(
      endpoint: (serverUri: uri, token: profile.clientToken),
      iapTokenProvider: initialIap,
      tlsCaPath: tlsCa,
      onConnectError: (error) => _handleTransportConnectError(id, error),
    )..setMaxScrollbackCachedRows(_maxScrollbackCachedRows);

    late final _ManagedRelayEntry entry;
    final machine = RelayConnectionMachine(
      onAuthFailed: (message) => _handleMachineAuthFailed(id, message),
    );
    final uploadCoordinator = FileUploadCoordinator(
      repository: repository,
      onProgressChanged: () {
        if (_disposed) return;
        _onUploadProgressChanged?.call(id, entry.uploadCoordinator.progress);
        _onChanged?.call();
      },
      onError: (message) {
        if (_disposed) return;
        _onUploadError?.call(id, message);
        _onError?.call(id, message);
      },
    );

    void onConnecting(Uri _) => _handleConnecting(id);
    void onConnectFailed(bool _) => _handleConnectFailed(id);
    void onMessage(CastMessage msg) => _handleServerMessage(id, msg);
    void onDisconnected(bool _) => _handleDisconnected(id);

    entry = _ManagedRelayEntry(
      id: id,
      source: source,
      profile: profile,
      repository: repository,
      machine: machine,
      uploadCoordinator: uploadCoordinator,
      onConnectingListener: onConnecting,
      onConnectFailedListener: onConnectFailed,
      onMessageListener: onMessage,
      onDisconnectedListener: onDisconnected,
    )..hasRuntimeIapOverride = hasRuntimeIapOverride;
    if (repository.transport.isConnected) {
      machine.markConnecting();
    }
    clientConnectingEvent.addListener(repository.bus, onConnecting);
    clientConnectFailedEvent.addListener(repository.bus, onConnectFailed);
    clientMessageReceivedEvent.addListener(repository.bus, onMessage);
    clientDisconnectedEvent.addListener(repository.bus, onDisconnected);
    return entry;
  }

  Future<void> _teardownEntryTransport(_ManagedRelayEntry entry) async {
    entry.disconnectEpoch += 1;
    entry.connectedAtUtc = null;
    entry.lastConnectError = null;
    entry.directorySessions.clear();
    entry.uploadCoordinator.cancel();
    entry.machine.markUnconnected();
    await entry.repository.disconnect();
  }

  Future<void> _disposeEntry(_ManagedRelayEntry entry) async {
    clientConnectingEvent.removeListener(
      entry.repository.bus,
      entry.onConnectingListener,
    );
    clientConnectFailedEvent.removeListener(
      entry.repository.bus,
      entry.onConnectFailedListener,
    );
    clientMessageReceivedEvent.removeListener(
      entry.repository.bus,
      entry.onMessageListener,
    );
    clientDisconnectedEvent.removeListener(
      entry.repository.bus,
      entry.onDisconnectedListener,
    );
    entry.uploadCoordinator.cancel();
    entry.machine.dispose();
    await entry.repository.dispose();
  }

  void _handleConnecting(RelayConnectionId id) {
    if (_disposed) return;
    final entry = _entries[id];
    if (entry == null) return;
    entry.machine.markConnecting();
    _onChanged?.call();
  }

  void _handleConnectFailed(RelayConnectionId id) {
    if (_disposed) return;
    final entry = _entries[id];
    if (entry == null) return;
    entry.connectedAtUtc = null;
    entry.machine.markConnectFailed();
    _onChanged?.call();
  }

  void _handleTransportConnectError(RelayConnectionId id, Object error) {
    if (_disposed) return;
    final entry = _entries[id];
    if (entry != null) {
      entry.lastConnectError = _formatError(error);
    }
    _onConnectError?.call(id, error);
    _onChanged?.call();
  }

  void _handleDisconnected(RelayConnectionId id) {
    if (_disposed) return;
    final entry = _entries[id];
    if (entry == null) return;
    entry.connectedAtUtc = null;
    entry.uploadCoordinator.abortOnDisconnect();
    entry.machine.markDisconnected();
    _onDisconnected?.call(id);
    _onChanged?.call();
  }

  void _handleServerMessage(RelayConnectionId id, CastMessage message) {
    if (_disposed) return;
    final entry = _entries[id];
    if (entry == null) return;
    switch (message) {
      case AuthAcceptedFrame():
        _handleAuthAccepted(entry);
      case SessionDirectoryFrame(:final sessions):
        _handleSessionDirectory(entry, sessions);
      case FileUploadAckFrame():
        entry.uploadCoordinator.handleAckFrame(message);
      case SessionClosedFrame():
        _onChanged?.call();
      case ErrorFrame(:final code, :final message):
        _handleErrorFrame(entry, code, message);
      default:
        break;
    }
  }

  void _handleAuthAccepted(_ManagedRelayEntry entry) {
    entry.connectedAtUtc = _clock.now().toUtc();
    entry.lastConnectError = null;
    entry.machine.markAuthAccepted();
    if (!_isDesktopHost &&
        entry.persistWebOnAuth &&
        entry.profile.clientToken.isNotEmpty) {
      _persistence.save(
        RelayConnectionsStore(
          connections: <RelayConnectionProfile>[entry.profile],
        ),
      );
    }
    _onChanged?.call();
  }

  void _handleSessionDirectory(
    _ManagedRelayEntry entry,
    List<SessionSummary> sessions,
  ) {
    entry.connectedAtUtc ??= _clock.now().toUtc();
    entry.lastConnectError = null;
    entry.machine.markSessionDirectoryReceived();
    entry.directorySessions
      ..clear()
      ..addAll(sessions);
    _onDirectoryUpdated?.call(
      entry.id,
      List<SessionSummary>.unmodifiable(sessions),
    );
    _onChanged?.call();
  }

  void _handleErrorFrame(
    _ManagedRelayEntry entry,
    String code,
    String message,
  ) {
    if (CastClientRepository.isFatalAuthErrorCode(code)) {
      entry.connectedAtUtc = null;
      entry.lastConnectError = null;
      entry.machine.markAuthFailed(message);
      _onChanged?.call();
      return;
    }
    _onProtocolError?.call(entry.id, code, message);
    _onError?.call(entry.id, message);
  }

  void _handleMachineAuthFailed(RelayConnectionId id, String message) {
    if (!_isDesktopHost) {
      _persistence.save(RelayConnectionsStore.empty);
      _persistence.clearLegacyCredentials();
    }
    _onAuthFailed?.call(id, message);
  }

  RelayConnectionProfile _validateAndNormalizeProfile(
    RelayConnectionProfile profile, {
    bool allowAmbientWsTlsCa = false,
  }) {
    EnvironmentOverrides.validate(profile.iap.gcloudEnvironment);
    final rawHasSa = profile.iap.serviceAccount.trim().isNotEmpty;
    final rawHasKey = profile.iap.keyFilePath.trim().isNotEmpty;
    if (rawHasSa && rawHasKey) {
      throw const FormatException(
        'Specify either a Cloud Run IAP service account or JSON key file, '
        'not both.',
      );
    }
    final normalized = profile.normalized();
    final uri = CastLaunchConfig.parseRelayUri(normalized.serverUrl);
    if (!allowAmbientWsTlsCa &&
        normalized.tlsCaPath.isNotEmpty &&
        uri.scheme != 'wss') {
      throw const FormatException(
        'Custom TLS CA certificate requires a wss:// relay URL.',
      );
    }
    final hasSa = normalized.iap.serviceAccount.isNotEmpty;
    final hasKey = normalized.iap.keyFilePath.isNotEmpty;
    if ((hasSa || hasKey) && uri.scheme != 'wss') {
      throw const FormatException(
        'Cloud Run IAP authentication requires a wss:// relay URI.',
      );
    }
    if (hasSa &&
        !TokenAuthenticator.isValidServiceAccountEmail(
          normalized.iap.serviceAccount,
        )) {
      throw FormatException(
        'Invalid GCP service account email: "${normalized.iap.serviceAccount}".',
      );
    }
    return normalized;
  }

  IapTokenProvider? _buildValidatedIapProvider(RelayConnectionProfile profile) {
    final uri = CastLaunchConfig.parseRelayUri(profile.serverUrl);
    if (uri.scheme != 'wss') return null;
    final iap = profile.iap;
    if (iap.serviceAccount.isEmpty && iap.keyFilePath.isEmpty) return null;
    return _iapProviderBuilder(
      serverUri: uri,
      serviceAccount: iap.serviceAccount.isEmpty ? null : iap.serviceAccount,
      keyFilePath: iap.keyFilePath.isEmpty ? null : iap.keyFilePath,
      gcloudPath: iap.gcloudPath.isEmpty ? null : iap.gcloudPath,
      gcloudEnvironment: iap.gcloudEnvironment,
    );
  }

  void _cachePrebuiltIap(
    _ManagedRelayEntry entry,
    RelayConnectionProfile profile,
    IapTokenProvider? provider,
  ) {
    if (provider == null) return;
    final uri = CastLaunchConfig.parseRelayUri(profile.serverUrl);
    if (uri.scheme != 'wss') return;
    final audience = TokenAuthenticator.iapAudienceForWebSocketUri(uri);
    entry.iapProviderCache[audience] = provider;
    entry.hasFreshValidatedIap = true;
  }

  IapTokenProvider? _resolveIapProviderForEntry(
    _ManagedRelayEntry entry,
    Uri targetUri,
  ) {
    if (targetUri.scheme != 'wss') return null;
    final fromLaunch = _tryReuseLaunchIapProvider(entry, targetUri);
    if (fromLaunch != null) return fromLaunch;
    final iap = entry.profile.iap;
    if (iap.serviceAccount.isEmpty && iap.keyFilePath.isEmpty) return null;
    final audience = TokenAuthenticator.iapAudienceForWebSocketUri(targetUri);
    return entry.iapProviderCache.putIfAbsent(
      audience,
      () => _iapProviderBuilder(
        serverUri: targetUri,
        serviceAccount: iap.serviceAccount.isEmpty ? null : iap.serviceAccount,
        keyFilePath: iap.keyFilePath.isEmpty ? null : iap.keyFilePath,
        gcloudPath: iap.gcloudPath.isEmpty ? null : iap.gcloudPath,
        gcloudEnvironment: iap.gcloudEnvironment,
      ),
    );
  }

  IapTokenProvider? _tryReuseLaunchIapProvider(
    _ManagedRelayEntry entry,
    Uri targetUri,
  ) => _matchLaunchIapProvider(
    entry.profile,
    targetUri,
    hasRuntimeIapOverride: entry.hasRuntimeIapOverride,
  );

  IapTokenProvider? _matchLaunchIapProvider(
    RelayConnectionProfile profile,
    Uri targetUri, {
    required bool hasRuntimeIapOverride,
  }) {
    final launch = _launchConfig;
    if (launch == null || hasRuntimeIapOverride || targetUri.scheme != 'wss') {
      return null;
    }
    if (_isDesktopHost &&
        (profile.iap.serviceAccount != launch.iapServiceAccount.trim() ||
            profile.iap.keyFilePath != launch.iapKeyFilePath.trim() ||
            profile.iap.gcloudPath != launch.gcloudPath.trim() ||
            profile.iap.gcloudEnvironment.isNotEmpty)) {
      return null;
    }
    if (launch.iapTokenProviderFactory != null) {
      return launch.iapTokenProviderFor(targetUri);
    }
    if (launch.iapTokenProvider != null &&
        launch.serverUri.scheme == 'wss' &&
        TokenAuthenticator.iapAudienceForWebSocketUri(targetUri) ==
            TokenAuthenticator.iapAudienceForWebSocketUri(launch.serverUri)) {
      return launch.iapTokenProvider;
    }
    return null;
  }

  List<RelayConnectionProfile> _savedProfiles() => <RelayConnectionProfile>[
    for (final entry in _entries.values)
      if (entry.source == .saved) entry.profile,
  ];

  void _persistSavedStore() {
    final saved = _savedProfiles();
    final shareCapableSavedIds = <RelayConnectionId>{
      for (final profile in saved)
        if (profile.isShareCapable) profile.id,
    };
    final validDefault =
        _defaultShareConnectionId != null &&
            shareCapableSavedIds.contains(_defaultShareConnectionId)
        ? _defaultShareConnectionId
        : null;
    _defaultShareConnectionId = validDefault;
    _persistence.save(
      RelayConnectionsStore(
        connections: saved,
        defaultShareConnectionId: validDefault,
      ),
    );
  }

  RelayConnectionId _allocateUniqueId(RelayConnectionId preferred) {
    final trimmed = preferred.value.trim();
    if (trimmed.isNotEmpty &&
        !_entries.containsKey(RelayConnectionId(trimmed))) {
      return RelayConnectionId(trimmed);
    }
    while (true) {
      final candidate = RelayConnectionId('relay-${_nextIdCounter++}');
      if (!_entries.containsKey(candidate)) return candidate;
    }
  }

  RelayConnectionSnapshot _snapshotFor(_ManagedRelayEntry entry) =>
      RelayConnectionSnapshot(
        id: entry.id,
        source: entry.source,
        profile: entry.profile,
        connectionState: entry.machine.connectionState,
        connectedAtUtc: entry.connectedAtUtc,
        authErrorMessage: entry.machine.authErrorMessage,
        lastConnectError: entry.lastConnectError,
        directorySessions: entry.directorySessions,
        uploadProgress: entry.uploadCoordinator.progress,
        totalRxBytes: entry.repository.totalRxBytes,
        totalTxBytes: entry.repository.totalTxBytes,
      );

  Future<void> _connectIgnoringError(RelayConnectionId id) async {
    try {
      await connect(id);
    } on FormatException catch (error) {
      _onError?.call(id, 'Saved Cloud Run IAP config invalid: $error');
    } on ArgumentError catch (error) {
      _onError?.call(id, 'Saved Cloud Run IAP config invalid: $error');
    } on Exception catch (error) {
      final entry = _entries[id];
      if (entry != null && entry.lastConnectError == null) {
        _onError?.call(id, 'Saved Cloud Run IAP config invalid: $error');
      }
    } on Object {
      // Dial failures are already surfaced via onConnectError and reconnect backoff.
    }
  }

  Future<void> _runGuarded(
    Future<void> Function() action,
    List<Object> errors,
  ) async {
    try {
      await action();
    } on Object catch (error) {
      errors.add(error);
    }
  }

  static bool _didTransportConfigChange(
    RelayConnectionProfile a,
    RelayConnectionProfile b,
  ) =>
      a.serverUrl != b.serverUrl ||
      a.clientToken != b.clientToken ||
      a.iap != b.iap ||
      a.tlsCaPath != b.tlsCaPath;

  static int _stateSeverity(ClientConnectionState state) => switch (state) {
    .unconnected => 0,
    .authenticated => 1,
    .connecting => 2,
    .reconnecting => 3,
    .authFailed => 4,
  };

  static String _formatError(Object error) {
    final raw = '$error'.trim();
    if (raw.isEmpty) return 'Relay connection failed.';
    final graphemes = raw.characters;
    return graphemes.length <= 240 ? raw : '${graphemes.take(240)}';
  }
}
