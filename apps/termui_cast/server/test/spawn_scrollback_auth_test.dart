import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
import 'package:test/test.dart';

Future<void> _send(
  StreamChannel<Uint8List> ch,
  CastMessage msg, {
  int protocolVersion = BufferFrameCodec.protocolVersion,
}) async {
  ch.sink.add(BufferFrameCodec.encode(msg, protocolVersion: protocolVersion));
  await pumpEventQueue();
}

void main() {
  const sessionId = SessionId('sess-spawn-auth');

  group('WsRelayHandler spawn scrollback override authorization', () {
    test(
      'allows SpawnSessionFrame.maxScrollbackLines only when BOTH transport is secure (TLS) AND client is authenticated',
      () async {
        final registry = SessionRegistry();
        final handler = WsRelayHandler(
          registry: registry,
          authenticator: TokenAuthenticator(
            casterToken: 'caster-secret',
            clientToken: 'client-secret',
          ),
        );
        addTearDown(() async {
          await handler.close();
          await registry.close();
        });

        final casterCh = StreamChannelController<Uint8List>();
        final casterMsgs = <CastMessage>[];
        casterCh.local.stream.listen(
          (b) => casterMsgs.add(BufferFrameCodec.decode(b)),
        );
        handler.attachCasterChannel(casterCh.foreign);
        await _send(
          casterCh.local,
          const AuthFrame(role: .caster, token: 'caster-secret'),
        );
        await _send(
          casterCh.local,
          const RegisterSessionFrame(
            sessionId: sessionId,
            title: 'zsh',
            cols: 80,
            rows: 24,
            allowSpawn: true,
          ),
        );

        // 1. Authenticated + TLS (certificates): allowed.
        final tlsClientCh = StreamChannelController<Uint8List>();
        final tlsClientMsgs = <CastMessage>[];
        tlsClientCh.local.stream.listen(
          (b) => tlsClientMsgs.add(BufferFrameCodec.decode(b)),
        );
        handler.attachClientChannel(
          tlsClientCh.foreign,
          isTransportSecure: true,
        );
        await _send(
          tlsClientCh.local,
          const AuthFrame(role: .client, token: 'client-secret'),
        );
        final tlsAccepted = tlsClientMsgs.whereType<AuthAcceptedFrame>().single;
        check(tlsAccepted.allowScrollbackOverride).isTrue;

        casterMsgs.clear();
        await _send(
          tlsClientCh.local,
          const SpawnSessionFrame(
            sessionId: sessionId,
            maxScrollbackLines: 40000,
          ),
        );
        final forwardedAllowed = casterMsgs
            .whereType<SpawnSessionFrame>()
            .single;
        check(forwardedAllowed.maxScrollbackLines).equals(40000);

        // 2. Authenticated WITHOUT TLS (ws://): NOT allowed -> override stripped.
        final plainClientCh = StreamChannelController<Uint8List>();
        final plainClientMsgs = <CastMessage>[];
        plainClientCh.local.stream.listen(
          (b) => plainClientMsgs.add(BufferFrameCodec.decode(b)),
        );
        handler.attachClientChannel(
          plainClientCh.foreign,
          isTransportSecure: false,
        );
        await _send(
          plainClientCh.local,
          const AuthFrame(role: .client, token: 'client-secret'),
        );
        final plainAccepted = plainClientMsgs
            .whereType<AuthAcceptedFrame>()
            .single;
        check(plainAccepted.allowScrollbackOverride).isFalse;

        casterMsgs.clear();
        await _send(
          plainClientCh.local,
          const SpawnSessionFrame(
            sessionId: sessionId,
            maxScrollbackLines: 40000,
          ),
        );
        final forwardedStripped = casterMsgs
            .whereType<SpawnSessionFrame>()
            .single;
        check(forwardedStripped.maxScrollbackLines).isNull;
      },
    );

    test(
      'denies and strips SpawnSessionFrame.maxScrollbackLines when server has NO authentication even over TLS',
      () async {
        final registry = SessionRegistry();
        final handler = WsRelayHandler(
          registry: registry,
          authenticator: TokenAuthenticator(),
        );
        addTearDown(() async {
          await handler.close();
          await registry.close();
        });

        final casterCh = StreamChannelController<Uint8List>();
        final casterMsgs = <CastMessage>[];
        casterCh.local.stream.listen(
          (b) => casterMsgs.add(BufferFrameCodec.decode(b)),
        );
        handler.attachCasterChannel(casterCh.foreign);
        await _send(casterCh.local, const AuthFrame(role: .caster, token: ''));
        await _send(
          casterCh.local,
          const RegisterSessionFrame(
            sessionId: sessionId,
            title: 'zsh',
            cols: 80,
            rows: 24,
            allowSpawn: true,
          ),
        );

        final clientCh = StreamChannelController<Uint8List>();
        final clientMsgs = <CastMessage>[];
        clientCh.local.stream.listen(
          (b) => clientMsgs.add(BufferFrameCodec.decode(b)),
        );
        handler.attachClientChannel(clientCh.foreign, isTransportSecure: true);
        await _send(clientCh.local, const AuthFrame(role: .client, token: ''));

        final accepted = clientMsgs.whereType<AuthAcceptedFrame>().single;
        check(accepted.allowScrollbackOverride).isFalse;

        casterMsgs.clear();
        await _send(
          clientCh.local,
          const SpawnSessionFrame(
            sessionId: sessionId,
            maxScrollbackLines: 90000,
          ),
        );
        final forwarded = casterMsgs.whereType<SpawnSessionFrame>().single;
        check(forwarded.maxScrollbackLines).isNull;
      },
    );

    test(
      'strips SpawnSessionFrame.maxScrollbackLines when target caster is legacy v11',
      () async {
        final registry = SessionRegistry();
        final handler = WsRelayHandler(
          registry: registry,
          authenticator: TokenAuthenticator(
            casterToken: 'caster-secret',
            clientToken: 'client-secret',
          ),
        );
        addTearDown(() async {
          await handler.close();
          await registry.close();
        });

        final casterCh = StreamChannelController<Uint8List>();
        final casterRaw = <Uint8List>[];
        casterCh.local.stream.listen(casterRaw.add);
        handler.attachCasterChannel(casterCh.foreign);
        await _send(
          casterCh.local,
          const AuthFrame(role: .caster, token: 'caster-secret'),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        await _send(
          casterCh.local,
          const RegisterSessionFrame(
            sessionId: sessionId,
            title: 'legacy-zsh',
            cols: 80,
            rows: 24,
            allowSpawn: true,
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );

        final clientCh = StreamChannelController<Uint8List>();
        handler.attachClientChannel(clientCh.foreign, isTransportSecure: true);
        await _send(
          clientCh.local,
          const AuthFrame(role: .client, token: 'client-secret'),
        );

        casterRaw.clear();
        await _send(
          clientCh.local,
          const SpawnSessionFrame(
            sessionId: sessionId,
            maxScrollbackLines: 30000,
          ),
        );
        check(casterRaw).length.equals(1);
        final decoded = BufferFrameCodec.decode(
          casterRaw.single,
          expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(decoded).isA<SpawnSessionFrame>()
          ..has('sessionId', (f) => f.sessionId).equals(sessionId)
          ..has('maxScrollbackLines', (f) => f.maxScrollbackLines).isNull;
      },
    );
  });

  group('CastServer end-to-end spawn scrollback override gating', () {
    Future<({bool allowScrollbackOverride, int? forwardedScrollback})>
    exerciseClientSpawn({
      required CastServer server,
      required String casterToken,
      required String clientToken,
      Map<String, Object>? clientHeaders,
      int requestedScrollback = 40000,
    }) async {
      final casterChan = await connectCastWebSocket(server.casterUri);
      final casterAuthed = Completer<void>();
      final spawnReceived = Completer<SpawnSessionFrame>();
      final casterSub = casterChan.stream.listen((raw) {
        final msg = BufferFrameCodec.decode(raw);
        if (msg is AuthAcceptedFrame && !casterAuthed.isCompleted) {
          casterAuthed.complete();
        } else if (msg is SpawnSessionFrame && !spawnReceived.isCompleted) {
          spawnReceived.complete(msg);
        }
      });

      final clientChan = await connectCastWebSocket(
        server.clientUri,
        headers: clientHeaders,
      );
      final clientAccepted = Completer<AuthAcceptedFrame>();
      final clientDirectory = Completer<void>();
      final clientSub = clientChan.stream.listen((raw) {
        final msg = BufferFrameCodec.decode(raw);
        if (msg is AuthAcceptedFrame && !clientAccepted.isCompleted) {
          clientAccepted.complete(msg);
        } else if (msg is SessionDirectoryFrame &&
            msg.sessions.any((s) => s.id == sessionId) &&
            !clientDirectory.isCompleted) {
          clientDirectory.complete();
        }
      });

      try {
        casterChan.sink.add(
          BufferFrameCodec.encode(AuthFrame(role: .caster, token: casterToken)),
        );
        await casterAuthed.future.timeout(const Duration(seconds: 2));
        casterChan.sink.add(
          BufferFrameCodec.encode(
            const RegisterSessionFrame(
              sessionId: sessionId,
              title: 'e2e-zsh',
              cols: 80,
              rows: 24,
              allowSpawn: true,
            ),
          ),
        );

        clientChan.sink.add(
          BufferFrameCodec.encode(AuthFrame(role: .client, token: clientToken)),
        );
        final accepted = await clientAccepted.future.timeout(
          const Duration(seconds: 2),
        );
        await clientDirectory.future.timeout(const Duration(seconds: 2));

        clientChan.sink.add(
          BufferFrameCodec.encode(
            SpawnSessionFrame(
              sessionId: sessionId,
              maxScrollbackLines: requestedScrollback,
            ),
          ),
        );
        final forwarded = await spawnReceived.future.timeout(
          const Duration(seconds: 2),
        );
        return (
          allowScrollbackOverride: accepted.allowScrollbackOverride,
          forwardedScrollback: forwarded.maxScrollbackLines,
        );
      } finally {
        await clientSub.cancel();
        await casterSub.cancel();
        await clientChan.sink.close();
        await casterChan.sink.close();
      }
    }

    test(
      'plain HTTP + bearer token denies override even when x-forwarded-proto: https is spoofed',
      () async {
        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: 0,
            casterToken: 'caster-tok',
            clientToken: 'client-tok',
          ),
        );
        addTearDown(server.close);

        final plainResult = await exerciseClientSpawn(
          server: server,
          casterToken: 'caster-tok',
          clientToken: 'client-tok',
        );
        check(plainResult.allowScrollbackOverride).isFalse;
        check(plainResult.forwardedScrollback).isNull;

        final spoofedResult = await exerciseClientSpawn(
          server: server,
          casterToken: 'caster-tok',
          clientToken: 'client-tok',
          clientHeaders: const {'x-forwarded-proto': 'https'},
        );
        check(spoofedResult.allowScrollbackOverride).isFalse;
        check(spoofedResult.forwardedScrollback).isNull;
      },
    );

    test(
      '--insecure-no-auth denies override even when x-forwarded-proto: https is sent',
      () async {
        final config = ServerConfig.fromArgs(
          const ['--port', '0', '--insecure-no-auth', '--no-web'],
          environment: const {},
          resolvedExecutable: '',
        )!;
        final server = await CastServer.bind(config);
        addTearDown(server.close);

        final result = await exerciseClientSpawn(
          server: server,
          casterToken: '',
          clientToken: '',
          clientHeaders: const {'x-forwarded-proto': 'https'},
        );
        check(result.allowScrollbackOverride).isFalse;
        check(result.forwardedScrollback).isNull;
      },
    );

    test(
      'trustProxyClientAuth allows override with x-forwarded-proto: https and denies without it',
      () async {
        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: 0,
            casterToken: 'caster-tok',
            trustProxyClientAuth: true,
          ),
        );
        addTearDown(server.close);

        final httpProxyResult = await exerciseClientSpawn(
          server: server,
          casterToken: 'caster-tok',
          clientToken: '',
          clientHeaders: const {'x-forwarded-proto': 'http'},
        );
        check(httpProxyResult.allowScrollbackOverride).isFalse;
        check(httpProxyResult.forwardedScrollback).isNull;

        final httpsProxyResult = await exerciseClientSpawn(
          server: server,
          casterToken: 'caster-tok',
          clientToken: '',
          clientHeaders: const {'x-forwarded-proto': 'https, http'},
        );
        check(httpsProxyResult.allowScrollbackOverride).isTrue;
        check(httpsProxyResult.forwardedScrollback).equals(40000);
      },
    );

    test(
      'Cloud Run (K_SERVICE) with bearer token allows override on x-forwarded-proto: https and denies on http',
      () async {
        final server = await CastServer.bind(
          ServerConfig(
            host: InternetAddress.loopbackIPv4,
            port: 0,
            casterToken: 'caster-tok',
            clientToken: 'client-tok',
            environment: const {'K_SERVICE': 'termui-cast-relay'},
          ),
        );
        addTearDown(server.close);

        final httpsResult = await exerciseClientSpawn(
          server: server,
          casterToken: 'caster-tok',
          clientToken: 'client-tok',
          clientHeaders: const {'x-forwarded-proto': 'https'},
        );
        check(httpsResult.allowScrollbackOverride).isTrue;
        check(httpsResult.forwardedScrollback).equals(40000);

        final httpResult = await exerciseClientSpawn(
          server: server,
          casterToken: 'caster-tok',
          clientToken: 'client-tok',
          clientHeaders: const {'x-forwarded-proto': 'http'},
        );
        check(httpResult.allowScrollbackOverride).isFalse;
        check(httpResult.forwardedScrollback).isNull;
      },
    );

    test(
      'SessionRegistry.registerClientPeer forces canOverrideSpawnScrollback false for legacy v11 clients',
      () {
        final registry = SessionRegistry();
        final clientCh = StreamChannelController<Uint8List>();
        final peer = registry.registerClientPeer(
          sink: clientCh.local.sink,
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          canOverrideSpawnScrollback: true,
        );
        addTearDown(() => registry.detachClientPeer(peer));
        check(peer.canOverrideSpawnScrollback).isFalse;
      },
    );
  });
}
