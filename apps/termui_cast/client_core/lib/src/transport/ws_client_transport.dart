import 'dart:async';
import 'dart:typed_data';

import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

import '../models.dart';
import 'ws_connector_stub.dart' if (dart.library.io) 'ws_connector_io.dart';

/// Factory opening a binary `StreamChannel<Uint8List>` for a client viewer.
typedef ClientChannelFactory = Future<StreamChannel<Uint8List>> Function();

/// Binary WebSocket transport authenticating as a [CastRole.client] peer.
final class WsClientTransport {
  /// Default local relay server viewer endpoint.
  static final Uri defaultServerUri = Uri.parse(defaultClientServerUrl);

  /// Synthetic [ErrorFrame.code] emitted when the relay responds with an
  /// incompatible wire protocol version byte.
  static const String protocolMismatchErrorCode = 'protocol_mismatch';

  /// Target `/v1/client` WebSocket URI.
  final Uri serverUri;

  /// Bearer token sent inside the initial binary `AuthFrame`.
  final String token;

  /// Whether this transport advertises capability-negotiated `0x1C` shader frames in `AuthFrame`.
  final bool enableShaderFrames;

  /// Optional Cloud Run IAP bearer token provider (`dart:io` `wss://` only).
  final IapTokenProvider? iapTokenProvider;

  /// Optional custom PEM CA certificate path (`dart:io` `wss://` only).
  final String? tlsCaPath;

  final ClientChannelFactory? _customChannelFactory;
  final ClientChannelFactory _channelFactory;
  final StreamController<CastMessage> _messages =
      StreamController<CastMessage>.broadcast();
  final StreamController<SessionId> _corruptSessionFrames =
      StreamController<SessionId>.broadcast();
  final StreamController<void> _disconnects =
      StreamController<void>.broadcast();

  StreamChannel<Uint8List>? _channel;
  StreamSubscription<Uint8List>? _sub;
  int _rxBytes = 0;
  int _txBytes = 0;
  bool _connecting = false;
  bool _closed = false;

  /// Creates a client WebSocket transport.
  factory WsClientTransport({
    Uri? serverUri,
    String token = '',
    bool enableShaderFrames = true,
    IapTokenProvider? iapTokenProvider,
    String? tlsCaPath,
    ClientChannelFactory? channelFactory,
  }) {
    final resolvedUri = _validateServerUri(serverUri);
    if (iapTokenProvider != null && resolvedUri.scheme != 'wss') {
      throw const FormatException(
        'Cloud Run IAP authentication requires a wss:// server URI.',
      );
    }
    final normalizedTlsCaPath = _normalizeOptionalTlsCaPath(tlsCaPath);
    if (normalizedTlsCaPath != null && resolvedUri.scheme != 'wss') {
      throw const FormatException(
        'Custom TLS CA certificate requires a wss:// server URI.',
      );
    }
    return WsClientTransport._(
      serverUri: resolvedUri,
      token: token,
      enableShaderFrames: enableShaderFrames,
      iapTokenProvider: iapTokenProvider,
      tlsCaPath: normalizedTlsCaPath,
      customChannelFactory: channelFactory,
      channelFactory:
          channelFactory ??
          (() => openPlatformClientWebSocket(
            resolvedUri,
            iapTokenProvider: iapTokenProvider,
            tlsCaPath: normalizedTlsCaPath,
          )),
    );
  }

  WsClientTransport._({
    required this.serverUri,
    required this.token,
    required this.enableShaderFrames,
    required this.iapTokenProvider,
    required this.tlsCaPath,
    required ClientChannelFactory? customChannelFactory,
    required ClientChannelFactory channelFactory,
  }) : _customChannelFactory = customChannelFactory,
       _channelFactory = channelFactory;

  /// Creates a fresh transport targeting [endpoint], preserving any injected
  /// channel factory seam, compatible `wss://` IAP signer unless
  /// [replaceIapTokenProvider] is `true`, and `wss://` custom TLS CA path
  /// unless [replaceTlsCaPath] is `true`.
  WsClientTransport copyWithEndpoint(
    CastEndpoint endpoint, {
    IapTokenProvider? iapTokenProvider,
    bool replaceIapTokenProvider = false,
    String? tlsCaPath,
    bool replaceTlsCaPath = false,
  }) {
    if (!replaceIapTokenProvider && iapTokenProvider != null) {
      throw ArgumentError.value(
        iapTokenProvider,
        'iapTokenProvider',
        'Requires replaceIapTokenProvider: true.',
      );
    }
    if (!replaceTlsCaPath && tlsCaPath != null) {
      throw ArgumentError.value(
        tlsCaPath,
        'tlsCaPath',
        'Requires replaceTlsCaPath: true.',
      );
    }
    final resolvedUri = _validateServerUri(endpoint.serverUri);
    final nextIapProvider = _resolveNextIapProvider(
      resolvedUri: resolvedUri,
      iapTokenProvider: iapTokenProvider,
      replaceIapTokenProvider: replaceIapTokenProvider,
    );
    final nextTlsCaPath = _resolveNextTlsCaPath(
      resolvedUri: resolvedUri,
      tlsCaPath: tlsCaPath,
      replaceTlsCaPath: replaceTlsCaPath,
    );
    final customFactory = _customChannelFactory;
    return WsClientTransport._(
      serverUri: resolvedUri,
      token: endpoint.token,
      enableShaderFrames: enableShaderFrames,
      iapTokenProvider: nextIapProvider,
      tlsCaPath: nextTlsCaPath,
      customChannelFactory: customFactory,
      channelFactory:
          customFactory ??
          (() => openPlatformClientWebSocket(
            resolvedUri,
            iapTokenProvider: nextIapProvider,
            tlsCaPath: nextTlsCaPath,
          )),
    );
  }

  IapTokenProvider? _resolveNextIapProvider({
    required Uri resolvedUri,
    required IapTokenProvider? iapTokenProvider,
    required bool replaceIapTokenProvider,
  }) {
    if (replaceIapTokenProvider) {
      if (iapTokenProvider != null && resolvedUri.scheme != 'wss') {
        throw const FormatException(
          'Cloud Run IAP authentication requires a wss:// server URI.',
        );
      }
      return iapTokenProvider;
    }
    final canInherit =
        this.iapTokenProvider != null &&
        resolvedUri.scheme == 'wss' &&
        serverUri.scheme == 'wss' &&
        TokenAuthenticator.iapAudienceForWebSocketUri(resolvedUri) ==
            TokenAuthenticator.iapAudienceForWebSocketUri(serverUri);
    return canInherit ? this.iapTokenProvider : null;
  }

  String? _resolveNextTlsCaPath({
    required Uri resolvedUri,
    required String? tlsCaPath,
    required bool replaceTlsCaPath,
  }) {
    if (replaceTlsCaPath) {
      final normalized = _normalizeOptionalTlsCaPath(tlsCaPath);
      if (normalized != null && resolvedUri.scheme != 'wss') {
        throw const FormatException(
          'Custom TLS CA certificate requires a wss:// server URI.',
        );
      }
      return normalized;
    }
    return resolvedUri.scheme == 'wss' ? this.tlsCaPath : null;
  }

  static String? _normalizeOptionalTlsCaPath(String? path) {
    if (path == null) return null;
    final trimmed = path.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static Uri _validateServerUri(Uri? uri) {
    if (uri == null) return defaultServerUri;
    if ((uri.scheme != 'ws' && uri.scheme != 'wss') || uri.host.isEmpty) {
      throw FormatException(
        'Expected ws:// or wss:// URL with a non-empty host, got "$uri".',
      );
    }
    if (uri.userInfo.isNotEmpty) {
      throw const FormatException(
        'Relay server URI must not contain userInfo credentials.',
      );
    }
    return uri;
  }

  /// Decoded protocol messages arriving from the relay server.
  Stream<CastMessage> get messages => _messages.stream;

  /// Session IDs of inbound compressed snapshot/delta/scrollback frames whose
  /// payload failed decompression or validation after their outer header was
  /// parsed, allowing the session to recover via `RequestKeyframeFrame`
  /// without tearing down the WebSocket.
  Stream<SessionId> get corruptSessionFrames => _corruptSessionFrames.stream;

  /// Emits whenever an established channel closes unexpectedly prior to [close].
  Stream<void> get disconnects => _disconnects.stream;

  /// Whether an underlying channel is currently open.
  bool get isConnected => _channel != null && !_closed;

  /// Cumulative inbound wire bytes decoded by this transport instance.
  int get rxBytes => _rxBytes;

  /// Cumulative outbound wire bytes encoded and written by this transport instance.
  int get txBytes => _txBytes;

  /// Opens the transport channel and sends the initial `AuthFrame`.
  Future<void> connect() async {
    if (_closed || _channel != null || _connecting) return;
    _connecting = true;
    final StreamChannel<Uint8List> channel;
    try {
      channel = await _channelFactory();
    } finally {
      _connecting = false;
    }
    if (_closed) {
      unawaited(channel.sink.close().catchError((Object _) {}));
      return;
    }
    _channel = channel;
    _sub = channel.stream.listen(
      _onRawFrame,
      onError: (Object _) => _handleChannelClosed(),
      onDone: _handleChannelClosed,
    );
    send(
      AuthFrame(role: .client, token: token, shaderFrames: enableShaderFrames),
    );
  }

  void _onRawFrame(Uint8List raw) {
    if (_closed) return;
    try {
      final decoded = BufferFrameCodec.decode(
        raw,
        expectedProtocolVersion: BufferFrameCodec.protocolVersion,
      );
      _rxBytes += raw.length;
      _messages.add(decoded);
    } on CorruptAudioFrameException catch (_) {
      _rxBytes += raw.length;
    } on CorruptSessionFrameException catch (e) {
      _rxBytes += raw.length;
      _corruptSessionFrames.add(e.sessionId);
    } on UnsupportedProtocolVersionException catch (e) {
      _rxBytes += raw.length;
      _messages.add(_buildProtocolMismatchErrorFrame(raw, e.version));
      _handleChannelClosed();
    } on FormatException catch (_) {
      _handleChannelClosed();
    }
  }

  static ErrorFrame _buildProtocolMismatchErrorFrame(
    Uint8List raw,
    int serverVersion,
  ) {
    final decoded = BufferFrameCodec.tryDecodeErrorFrameAnyVersion(raw);
    final serverMessage = decoded?.error.message.trim();
    final prefix =
        'Relay protocol mismatch (server v$serverVersion, '
        'client v${BufferFrameCodec.protocolVersion})';
    final detail = serverMessage != null && serverMessage.isNotEmpty
        ? '$prefix: $serverMessage'
        : '$prefix.';
    return ErrorFrame(code: protocolMismatchErrorCode, message: detail);
  }

  void _handleChannelClosed() {
    final chan = _channel;
    final sub = _sub;
    _channel = null;
    _sub = null;
    if (sub != null) unawaited(sub.cancel());
    if (chan != null) {
      unawaited(chan.sink.close().catchError((Object _) {}));
      if (!_closed) {
        _disconnects.add(null);
      }
    }
  }

  /// Encodes and transmits [message] if connected.
  void send(CastMessage message) {
    final chan = _channel;
    if (_closed || chan == null) return;
    try {
      final encoded = BufferFrameCodec.encode(message);
      chan.sink.add(encoded);
      _txBytes += encoded.length;
    } on Object catch (_) {
      _handleChannelClosed();
    }
  }

  /// Closes the underlying channel and streams.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _handleChannelClosed();
    await [
      _messages.close(),
      _corruptSessionFrames.close(),
      _disconnects.close(),
    ].wait;
  }
}
