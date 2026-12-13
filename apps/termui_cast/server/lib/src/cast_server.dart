import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';

import 'acme_challenge_handler.dart';
import 'server_config.dart';
import 'session_registry.dart';
import 'static_web_handler.dart';
import 'tokens_file.dart';
import 'tokens_file_watcher.dart';
import 'ws_relay_handler.dart';

/// Running HTTP / HTTPS WebSocket relay and optional static web server instance.
final class CastServer {
  /// Active startup configuration.
  final ServerConfig config;

  /// Backing stateless session registry.
  final SessionRegistry registry;

  /// Channel relay handler attached to `/v1/caster` and `/v1/client`.
  final WsRelayHandler handler;

  final HttpServer _httpServer;
  final HttpServer? _httpChallengeServer;
  final StaticWebHandler? _staticHandler;
  final AcmeChallengeHandler? _acmeHandler;
  final TokensFileWatcher? _tokensWatcher;
  late final StreamSubscription<HttpRequest> _requestSub;
  late final StreamSubscription<HttpRequest>? _challengeSub;
  Future<void>? _closeFuture;
  bool _closed = false;

  CastServer._({
    required this.config,
    required this.registry,
    required this.handler,
    required HttpServer httpServer,
    HttpServer? httpChallengeServer,
    StaticWebHandler? staticHandler,
    AcmeChallengeHandler? acmeHandler,
    TokensFileWatcher? tokensWatcher,
  }) : _httpServer = httpServer,
       _httpChallengeServer = httpChallengeServer,
       _staticHandler = staticHandler,
       _acmeHandler = acmeHandler,
       _tokensWatcher = tokensWatcher {
    _requestSub = _httpServer.listen(
      _handleHttpRequest,
      onError: (Object error) => handler.onLog?.call('HTTP error: $error'),
    );
    _challengeSub = _httpChallengeServer?.listen(
      _handleChallengeHttpRequest,
      onError: (Object error) => handler.onLog?.call('ACME HTTP error: $error'),
    );
  }

  /// Bound interface address.
  InternetAddress get address => _httpServer.address;

  /// Bound TCP port.
  int get port => _httpServer.port;

  /// Bound TCP port for the dedicated plain-HTTP ACME HTTP-01 listener, or `null`.
  int? get httpChallengePort => _httpChallengeServer?.port;

  /// Local-connectable plain-HTTP URI for the dedicated ACME HTTP-01 listener,
  /// or `null` when `--http-challenge-port` is not configured.
  Uri? get httpChallengeUri {
    final challengeServer = _httpChallengeServer;
    if (challengeServer == null) return null;
    return _endpointUriFor(
      challengeServer,
      'http',
      AcmeChallengeHandler.challengePrefix,
    );
  }

  /// Local-connectable HTTP / HTTPS base URI for the server (`<basePath>/`).
  ///
  /// Wildcard bind addresses (`0.0.0.0` and `::`) are normalized to loopback
  /// (`127.0.0.1` and `::1`). Serves static web assets when [ServerConfig.webRoot]
  /// is configured; `<basePath>/healthz` is always served relative to this URI.
  Uri get httpUri => _endpointUri(
    config.isTlsEnabled ? 'https' : 'http',
    '${config.basePath}/',
  );

  /// Local-connectable WebSocket URI for caster peers (`<basePath>/v1/caster`).
  ///
  /// Wildcard bind addresses (`0.0.0.0` and `::`) are normalized to loopback
  /// (`127.0.0.1` and `::1`).
  Uri get casterUri => _endpointUri(
    config.isTlsEnabled ? 'wss' : 'ws',
    '${config.basePath}/v1/caster',
  );

  /// Local-connectable WebSocket URI for viewer client peers (`<basePath>/v1/client`).
  ///
  /// Wildcard bind addresses (`0.0.0.0` and `::`) are normalized to loopback
  /// (`127.0.0.1` and `::1`).
  Uri get clientUri => _endpointUri(
    config.isTlsEnabled ? 'wss' : 'ws',
    '${config.basePath}/v1/client',
  );

  /// Binds an HTTP or HTTPS server according to [config].
  ///
  /// Validates TLS materials and initial `--tokens-file` contents before
  /// binding the listening socket so startup failures never leak a port.
  static Future<CastServer> bind(
    ServerConfig config, {
    Clock clock = const Clock(),
    Duration scrollbackRequestTimeout =
        SessionRegistry.defaultScrollbackRequestTimeout,
    int maxPendingAuth = WsRelayHandler.defaultMaxPendingAuth,
    int maxTotalPeers = WsRelayHandler.defaultMaxTotalPeers,
    void Function(String message)? onLog,
    Stream<void>? tokenReloadSignals,
  }) async {
    final staticHandler = config.webRoot == null
        ? null
        : StaticWebHandler(config.webRoot!, basePath: config.basePath);
    final acmeHandler = config.acmeWebroot == null
        ? null
        : AcmeChallengeHandler(
            config.acmeWebroot!,
            environment: config.environment,
          );
    final tlsConfig = config.tlsConfig;
    final securityContext = tlsConfig == null
        ? null
        : await tlsConfig.buildSecurityContext(environment: config.environment);
    final authenticator = await _loadInitialAuthenticator(config, onLog: onLog);
    final httpServer = await _bindHttpServer(
      config,
      securityContext: securityContext,
    );
    HttpServer? httpChallengeServer;
    TokensFileWatcher? tokensWatcher;
    try {
      if (config.httpChallengePort != null) {
        httpChallengeServer = await HttpServer.bind(
          config.host,
          config.httpChallengePort!,
        );
      }
      final registry = SessionRegistry(
        clock: clock,
        scrollbackRequestTimeout: scrollbackRequestTimeout,
      );
      final handler = WsRelayHandler(
        registry: registry,
        authenticator: authenticator,
        authTimeout: config.authTimeout,
        maxPendingAuth: maxPendingAuth,
        maxTotalPeers: maxTotalPeers,
        trustProxyClientAuth: config.trustProxyClientAuth,
        onLog: onLog,
      );
      tokensWatcher = _startTokensWatcher(
        config,
        handler: handler,
        onLog: onLog,
        reloadSignals: tokenReloadSignals,
      );
      return CastServer._(
        config: config,
        registry: registry,
        handler: handler,
        httpServer: httpServer,
        httpChallengeServer: httpChallengeServer,
        staticHandler: staticHandler,
        acmeHandler: acmeHandler,
        tokensWatcher: tokensWatcher,
      );
    } on Object {
      await tokensWatcher?.close();
      await httpChallengeServer?.close(force: true);
      await httpServer.close(force: true);
      rethrow;
    }
  }

  static Future<TokenAuthenticator> _loadInitialAuthenticator(
    ServerConfig config, {
    void Function(String message)? onLog,
  }) async {
    final tokensPath = config.tokensFilePath;
    if (tokensPath == null) {
      return TokenAuthenticator(
        casterToken: config.casterToken,
        clientToken: config.clientToken,
      );
    }
    final permissionWarning = checkTokensFilePermissions(
      tokensPath,
      environment: config.environment,
    );
    if (permissionWarning != null) {
      onLog?.call('WARNING: $permissionWarning');
    }
    return TokensFileParser.parseFile(
      tokensPath,
      trustProxyClientAuth: config.trustProxyClientAuth,
      environment: config.environment,
    );
  }

  static TokensFileWatcher? _startTokensWatcher(
    ServerConfig config, {
    required WsRelayHandler handler,
    void Function(String message)? onLog,
    Stream<void>? reloadSignals,
  }) {
    final tokensPath = config.tokensFilePath;
    if (tokensPath == null) return null;
    return TokensFileWatcher(
      path: tokensPath,
      trustProxyClientAuth: config.trustProxyClientAuth,
      environment: config.environment,
      reloadSignals: reloadSignals,
      onReload: (next) async {
        final evicted = await handler.updateAuthenticator(next);
        onLog?.call(
          'Reloaded tokens file "$tokensPath" '
          '(evicted $evicted stale peer${evicted == 1 ? '' : 's'})',
        );
      },
      onError: (error, _) {
        onLog?.call(
          'WARNING: Failed to reload tokens file "$tokensPath": $error; '
          'keeping previous active tokens',
        );
      },
    )..start();
  }

  /// Manually reloads [ServerConfig.tokensFilePath] and evicts any stale peers.
  ///
  /// Returns `true` when a valid policy was loaded and applied, or `false` if
  /// no tokens file is configured, the server is closed, or parsing failed.
  Future<bool> reloadTokensFile() async {
    final watcher = _tokensWatcher;
    if (_closed || watcher == null) return false;
    return watcher.reloadNow();
  }

  /// Gracefully closes the HTTP listener, tokens watcher, and active peers.
  Future<void> close() => _closeFuture ??= _closeInternal();

  Future<void> _closeInternal() async {
    _closed = true;
    try {
      await [
        _requestSub.cancel(),
        if (_challengeSub case final challengeSub?) challengeSub.cancel(),
      ].wait;
    } finally {
      try {
        await _tokensWatcher?.close();
      } finally {
        try {
          await [handler.close(), registry.close()].wait;
        } finally {
          try {
            await _httpServer.close(force: true);
          } finally {
            await _httpChallengeServer?.close(force: true);
          }
        }
      }
    }
  }

  Uri _endpointUri(String scheme, String path) =>
      _endpointUriFor(_httpServer, scheme, path);

  Uri _endpointUriFor(HttpServer server, String scheme, String path) {
    final bound = server.address;
    final String connectHost;
    if (bound == InternetAddress.anyIPv4) {
      connectHost = InternetAddress.loopbackIPv4.address;
    } else if (bound == InternetAddress.anyIPv6) {
      connectHost = InternetAddress.loopbackIPv6.address;
    } else {
      connectHost = bound.address;
    }
    return Uri(
      scheme: scheme,
      host: connectHost,
      port: server.port,
      path: path,
    );
  }

  Future<void> _handleChallengeHttpRequest(HttpRequest request) async {
    try {
      await _acmeHandler!.handle(request);
    } on Object catch (error) {
      handler.onLog?.call('ACME HTTP error: $error');
    }
  }

  Future<void> _handleHttpRequest(HttpRequest request) async {
    try {
      final rawPath = request.uri.path;
      final acmeHandler = _acmeHandler;
      if (acmeHandler != null && acmeHandler.isChallengePath(rawPath)) {
        await acmeHandler.handle(request);
        return;
      }
      final basePath = config.basePath;
      if (basePath.isNotEmpty) {
        if (await _handleBasePathRedirect(request, rawPath, basePath)) return;
        if (rawPath != basePath && !rawPath.startsWith('$basePath/')) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
      }

      final routePath = basePath.isEmpty
          ? rawPath
          : rawPath.substring(basePath.length);
      if (await _handleHealthOrProbeRequest(request, routePath)) return;

      if (routePath == '/v1/caster' || routePath == '/v1/client') {
        await _handleWebSocketUpgrade(request, routePath);
        return;
      }

      final staticHandler = _staticHandler;
      if (staticHandler != null && !routePath.startsWith('/v1/')) {
        await staticHandler.handle(request);
        return;
      }

      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } on Object catch (error) {
      handler.onLog?.call('HTTP error: $error');
    }
  }

  Future<bool> _handleBasePathRedirect(
    HttpRequest request,
    String rawPath,
    String basePath,
  ) async {
    if (rawPath != basePath) return false;
    if (request.method != 'GET' && request.method != 'HEAD') return false;
    final location = request.uri.hasQuery
        ? '$basePath/?${request.uri.query}'
        : '$basePath/';
    request.response
      ..statusCode = HttpStatus.permanentRedirect
      ..headers.set(HttpHeaders.locationHeader, location);
    await request.response.close();
    return true;
  }

  Future<bool> _handleHealthOrProbeRequest(
    HttpRequest request,
    String path,
  ) async {
    final revision = config.revision;
    if (path == '/healthz' &&
        (request.method == 'GET' || request.method == 'HEAD')) {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
        ..headers.contentType = ContentType.text
        ..headers.contentLength = 3;
      if (revision != null) {
        request.response.headers.set(castRevisionHeader, revision);
      }
      if (request.method != 'HEAD') {
        request.response.add(utf8.encode('ok\n'));
      }
      await request.response.close();
      return true;
    }

    if ((path == '/v1/caster' || path == '/v1/client') &&
        request.method == 'HEAD' &&
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
        ..headers.contentLength = 0;
      if (revision != null) {
        request.response.headers.set(castRevisionHeader, revision);
      }
      await request.response.close();
      return true;
    }
    return false;
  }

  Future<void> _handleWebSocketUpgrade(HttpRequest request, String path) async {
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    if (!config.isOriginAllowed(
      request.headers['origin'],
      requestHostHeader: request.headers.value(HttpHeaders.hostHeader),
      forwardedProtoHeader: request.headers.value('x-forwarded-proto'),
    )) {
      handler.onLog?.call('Rejected cross-origin WebSocket upgrade on $path');
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
      return;
    }
    if (path == '/v1/client' && !_hasRequiredClientAuthHeader(request)) {
      handler.onLog?.call(
        'Rejected WebSocket upgrade on $path: missing required header '
        '${config.requireClientAuthHeader}',
      );
      request.response.statusCode = HttpStatus.unauthorized;
      await request.response.close();
      return;
    }
    if (_closed || !handler.tryReserveUpgrade()) {
      handler.onLog?.call('Rejected WebSocket upgrade on $path: at capacity');
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
      return;
    }

    try {
      final revision = config.revision;
      if (revision != null) {
        request.response.headers.set(castRevisionHeader, revision);
      }
      final (:channel, :closeWithCode) = await upgradeCastWebSocket(request);
      if (_closed) {
        await closeWithCode(
          1001,
          'Server shutting down',
        ).catchError((Object _) {});
        return;
      }
      if (path == '/v1/caster') {
        handler.attachCasterChannel(channel, closeWithCode: closeWithCode);
      } else {
        final isTransportSecure =
            config.isTlsEnabled ||
            (config.trustProxyClientAuth &&
                config.isHttpsForwardedProto(
                  request.headers.value('x-forwarded-proto'),
                ));
        handler.attachClientChannel(
          channel,
          closeWithCode: closeWithCode,
          isTransportSecure: isTransportSecure,
        );
      }
    } on Object catch (error) {
      handler.onLog?.call('WebSocket upgrade failed on $path: $error');
    } finally {
      handler.releaseUpgradeReservation();
    }
  }

  bool _hasRequiredClientAuthHeader(HttpRequest request) {
    final headerName = config.requireClientAuthHeader;
    if (headerName == null) return true;
    final values = request.headers[headerName];
    if (values == null || values.isEmpty) return false;
    return values.any((value) => value.trim().isNotEmpty);
  }

  static Future<HttpServer> _bindHttpServer(
    ServerConfig config, {
    SecurityContext? securityContext,
  }) => securityContext != null
      ? HttpServer.bindSecure(config.host, config.port, securityContext)
      : HttpServer.bind(config.host, config.port);
}
