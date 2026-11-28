import 'dart:async';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
import 'package:test/test.dart';

/// Encodes a pre-81faf2d legacy v8 `AuthFrame` (no trailing capability byte):
/// `[protocolVersion=8, tag=0x01, role, tokenLenHi=0, tokenLenLo=0]`.
Uint8List _legacyV8AuthFrame({required int roleCode}) => Uint8List.fromList([
  BufferFrameCodec.legacyProtocolVersion,
  0x01,
  roleCode,
  0,
  0,
]);

/// Simulates the strict pre-81faf2d v8 `AuthAcceptedFrame` decoder which reads
/// `[version, tag=0x02, role]` and throws `ProtocolFormatException` if any
/// trailing bytes remain (`if (!reader.isAtEnd)`).
int _decodeLegacyV8AuthAccepted(Uint8List frame) {
  if (frame.length < 3 ||
      frame[0] != BufferFrameCodec.legacyProtocolVersion ||
      frame[1] != 0x02) {
    throw const ProtocolFormatException('Not a v8 AuthAcceptedFrame');
  }
  if (frame.length > 3) {
    throw const ProtocolFormatException('Trailing bytes after frame body');
  }
  return frame[2];
}

void main() {
  group('Issue #446: legacy v8 AuthAcceptedFrame wire compatibility', () {
    late SessionRegistry registry;
    late WsRelayHandler handler;

    setUp(() {
      registry = SessionRegistry();
      handler = WsRelayHandler(
        registry: registry,
        authenticator: TokenAuthenticator(),
      );
    });

    tearDown(() async {
      await handler.close();
      await registry.close();
    });

    test(
      'omits trailing shaderFrames capability byte when a legacy v8 caster authenticates',
      () async {
        final pipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(pipe.foreign);

        final rawFrames = <Uint8List>[];
        final sub = pipe.local.stream.listen(rawFrames.add);
        addTearDown(sub.cancel);

        // Pre-81faf2d caster sends a 5-byte v8 AuthFrame with no capFlags byte.
        pipe.local.sink.add(_legacyV8AuthFrame(roleCode: 0));
        await pumpEventQueue();

        check(rawFrames).length.equals(1);
        final acceptedBytes = rawFrames.single;

        // Legacy v8 caster expects exact 3-byte AuthAcceptedFrame [8, 0x02, 0]
        // and rejects any trailing byte with "Trailing bytes after frame body".
        check(
          acceptedBytes,
        ).deepEquals([BufferFrameCodec.legacyProtocolVersion, 0x02, 0x00]);
        check(_decodeLegacyV8AuthAccepted(acceptedBytes)).equals(0x00);
      },
    );

    test(
      'omits trailing shaderFrames capability byte when a legacy v8 client authenticates',
      () async {
        final pipe = StreamChannelController<Uint8List>();
        handler.attachClientChannel(pipe.foreign);

        final rawFrames = <Uint8List>[];
        final sub = pipe.local.stream.listen(rawFrames.add);
        addTearDown(sub.cancel);

        // Pre-81faf2d client sends a 5-byte v8 AuthFrame with no capFlags byte.
        pipe.local.sink.add(_legacyV8AuthFrame(roleCode: 1));
        await pumpEventQueue();

        check(rawFrames.length).isGreaterOrEqual(1);
        final acceptedBytes = rawFrames.first;

        check(
          acceptedBytes,
        ).deepEquals([BufferFrameCodec.legacyProtocolVersion, 0x02, 0x01]);
        check(_decodeLegacyV8AuthAccepted(acceptedBytes)).equals(0x01);
      },
    );

    test(
      'negotiates v9 AuthAcceptedFrame shaderFrames from enableShaderFrames && peerSupportsShaderFrames',
      () async {
        // 1. enableShaderFrames=true + v9 peer with shaderFrames=true -> 4-byte [9, 0x02, role, 1]
        final casterOn = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(casterOn.foreign);
        final casterOnFrames = <Uint8List>[];
        addTearDown(casterOn.local.stream.listen(casterOnFrames.add).cancel);
        casterOn.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: '', shaderFrames: true),
          ),
        );

        // 2. enableShaderFrames=true + v9 peer with shaderFrames=false -> 3-byte [9, 0x02, role]
        final clientOff = StreamChannelController<Uint8List>();
        handler.attachClientChannel(clientOff.foreign);
        final clientOffFrames = <Uint8List>[];
        addTearDown(clientOff.local.stream.listen(clientOffFrames.add).cancel);
        clientOff.local.sink.add(
          BufferFrameCodec.encode(const AuthFrame(role: .client, token: '')),
        );

        // 3. enableShaderFrames=false + v9 peer with shaderFrames=true -> 3-byte [9, 0x02, role]
        final disabledHandler = WsRelayHandler(
          registry: registry,
          authenticator: TokenAuthenticator(),
          enableShaderFrames: false,
        );
        addTearDown(disabledHandler.close);
        final casterDisabled = StreamChannelController<Uint8List>();
        disabledHandler.attachCasterChannel(casterDisabled.foreign);
        final casterDisabledFrames = <Uint8List>[];
        addTearDown(
          casterDisabled.local.stream.listen(casterDisabledFrames.add).cancel,
        );
        casterDisabled.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: '', shaderFrames: true),
          ),
        );

        await pumpEventQueue();

        check(casterOnFrames.single).deepEquals([9, 0x02, 0x00, 0x01]);
        check(clientOffFrames.first).deepEquals([9, 0x02, 0x01]);
        check(casterDisabledFrames.single).deepEquals([9, 0x02, 0x00]);
      },
    );

    test(
      'relays all session frames cleanly between a legacy v8 caster and a v9 client',
      () async {
        const sessionId = SessionId('mixed-v8-caster');
        final casterPipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(casterPipe.foreign);
        final casterRaw = <Uint8List>[];
        addTearDown(casterPipe.local.stream.listen(casterRaw.add).cancel);

        // Legacy v8 caster authenticates and registers session.
        casterPipe.local.sink.add(_legacyV8AuthFrame(roleCode: 0));
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const RegisterSessionFrame(
              sessionId: sessionId,
              title: 'bluefin',
              cols: 80,
              rows: 24,
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        await pumpEventQueue();

        // Every frame sent to the v8 caster uses wire version 8.
        check(casterRaw).isNotEmpty();
        for (final raw in casterRaw) {
          check(raw[0]).equals(BufferFrameCodec.legacyProtocolVersion);
        }

        // Modern v9 client connects and subscribes.
        final clientPipe = StreamChannelController<Uint8List>();
        handler.attachClientChannel(clientPipe.foreign);
        final clientRaw = <Uint8List>[];
        addTearDown(clientPipe.local.stream.listen(clientRaw.add).cancel);

        clientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: '', shaderFrames: true),
          ),
        );
        clientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const SubscribeSessionFrame(
              sessionId: sessionId,
              cols: 100,
              rows: 30,
              shaderFrames: true,
            ),
          ),
        );
        await pumpEventQueue();

        // Client receives v9 AuthAcceptedFrame + v9 SessionDirectoryFrame.
        check(clientRaw.first).deepEquals([9, 0x02, 0x01, 0x01]);
        for (final raw in clientRaw) {
          check(raw[0]).equals(BufferFrameCodec.protocolVersion);
        }
        // Caster receives v8 SubscriberCount, Resize, and RequestKeyframe frames.
        for (final raw in casterRaw) {
          check(raw[0]).equals(BufferFrameCodec.legacyProtocolVersion);
        }

        // v8 caster sends snapshot, delta, bell, audio, kitty chunk, clipboard,
        // shell title; v9 client must receive every frame adapted to wire version 9.
        clientRaw.clear();
        final snap = BufferSnapshot.fromBuffer(
          sessionId: sessionId,
          seq: 1,
          buffer: Buffer.blank(4, 2),
          cursor: CursorState.origin,
          modes: TerminalModes.defaults,
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: snap),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            BufferDeltaFrame(
              delta: BufferDelta(
                sessionId: sessionId,
                seq: 2,
                baseSeq: 1,
                cols: 4,
                rows: 2,
                cursor: CursorState.origin,
                modes: TerminalModes.defaults,
                runs: const [],
              ),
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const BellFrame(sessionId: sessionId),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const AudioFrame(
              sessionId: sessionId,
              payload: CastStopAudioPayload(),
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            KittyImageChunkFrame(
              sessionId: sessionId,
              imageId: 1,
              pixelWidth: 1,
              pixelHeight: 1,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 4,
              totalWireBytes: 4,
              chunkIndex: 0,
              chunkCount: 1,
              data: Uint8List(4),
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const ClipboardFrame(sessionId: sessionId, text: 'hi'),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const ShellTitleFrame(sessionId: sessionId, title: 'vim'),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        await pumpEventQueue();

        final clientMessages = <CastMessage>[];
        for (final raw in clientRaw) {
          check(raw[0]).equals(BufferFrameCodec.protocolVersion);
          clientMessages.add(
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.protocolVersion,
            ),
          );
        }
        check(clientMessages.whereType<BufferSnapshotFrame>()).length.equals(1);
        check(clientMessages.whereType<BufferDeltaFrame>()).length.equals(1);
        check(clientMessages.whereType<BellFrame>()).length.equals(1);
        check(clientMessages.whereType<AudioFrame>()).length.equals(1);
        check(
          clientMessages.whereType<KittyImageChunkFrame>(),
        ).length.equals(1);
        check(clientMessages.whereType<ClipboardFrame>()).length.equals(1);
        check(clientMessages.whereType<ShellTitleFrame>()).length.equals(1);

        // v9 client sends input, scrollback request, and waveform reply -> v8 caster receives v8!
        casterRaw.clear();
        clientRaw.clear();
        clientPipe.local.sink.add(
          BufferFrameCodec.encode(
            InputFrame(sessionId: sessionId, data: Uint8List.fromList([0x61])),
          ),
        );
        clientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const RequestScrollbackFrame(
              sessionId: sessionId,
              requestId: 77,
              clearSeq: 0,
              startLine: 0,
              count: 4,
            ),
          ),
        );
        clientPipe.local.sink.add(
          BufferFrameCodec.encode(
            AudioWaveformReplyFrame(
              sessionId: sessionId,
              requestId: 1,
              samples: Float32List(AudioWaveformReplyFrame.sampleCount),
            ),
          ),
        );
        await pumpEventQueue();

        final casterMessages = <CastMessage>[];
        for (final raw in casterRaw) {
          check(raw[0]).equals(BufferFrameCodec.legacyProtocolVersion);
          casterMessages.add(
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
            ),
          );
        }
        check(casterMessages.whereType<InputFrame>()).length.equals(1);
        final scrollReq = casterMessages
            .whereType<RequestScrollbackFrame>()
            .single;
        check(
          casterMessages.whereType<AudioWaveformReplyFrame>(),
        ).length.equals(1);

        // v8 caster replies with v8 ScrollbackChunkFrame -> v9 client receives v9 with rewritten requestId!
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            ScrollbackChunkFrame(
              sessionId: sessionId,
              requestId: scrollReq.requestId,
              clearSeq: 0,
              startLine: 0,
              rows: const [],
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        // v8 caster closes session -> v9 client receives v9 SessionClosedFrame.
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const SessionClosedFrame(
              sessionId: sessionId,
              exitCode: 0,
              reason: .exited,
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        await pumpEventQueue();

        final afterScrollAndClose = <CastMessage>[];
        for (final raw in clientRaw) {
          check(raw[0]).equals(BufferFrameCodec.protocolVersion);
          afterScrollAndClose.add(
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.protocolVersion,
            ),
          );
        }
        check(
          afterScrollAndClose
              .whereType<ScrollbackChunkFrame>()
              .single
              .requestId,
        ).equals(77);
        check(
          afterScrollAndClose.whereType<SessionClosedFrame>(),
        ).length.equals(1);
      },
    );

    test(
      'adapts v9 caster frames to legacy v8 client, masks allowSpawn in v8 directory, and suppresses 0x1C shaders for v8 client',
      () async {
        const sessionId = SessionId('mixed-v9-caster');
        final casterPipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(casterPipe.foreign);
        addTearDown(casterPipe.local.stream.listen((_) {}).cancel);

        // v9 caster with shaderFrames + allowSpawn.
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: '', shaderFrames: true),
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const RegisterSessionFrame(
              sessionId: sessionId,
              title: 'modern',
              cols: 80,
              rows: 24,
              allowSpawn: true,
            ),
          ),
        );
        await pumpEventQueue();

        // Both a v9 client and a legacy v8 client connect and subscribe.
        final v9ClientPipe = StreamChannelController<Uint8List>();
        handler.attachClientChannel(v9ClientPipe.foreign);
        final v9ClientRaw = <Uint8List>[];
        addTearDown(v9ClientPipe.local.stream.listen(v9ClientRaw.add).cancel);
        v9ClientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: '', shaderFrames: true),
          ),
        );
        v9ClientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const SubscribeSessionFrame(
              sessionId: sessionId,
              cols: 80,
              rows: 24,
              shaderFrames: true,
            ),
          ),
        );

        final v8ClientPipe = StreamChannelController<Uint8List>();
        handler.attachClientChannel(v8ClientPipe.foreign);
        final v8ClientRaw = <Uint8List>[];
        addTearDown(v8ClientPipe.local.stream.listen(v8ClientRaw.add).cancel);
        v8ClientPipe.local.sink.add(_legacyV8AuthFrame(roleCode: 1));
        v8ClientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const SubscribeSessionFrame(
              sessionId: sessionId,
              cols: 80,
              rows: 24,
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        await pumpEventQueue();

        // Verify v8 client directory masks allowSpawn=false while v9 client sees allowSpawn=true.
        final v8Dir = v8ClientRaw
            .map(
              (b) => BufferFrameCodec.decode(
                b,
                expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
              ),
            )
            .whereType<SessionDirectoryFrame>()
            .last;
        check(v8Dir.sessions.single.allowSpawn).isFalse();
        final v9Dir = v9ClientRaw
            .map(
              (b) => BufferFrameCodec.decode(
                b,
                expectedProtocolVersion: BufferFrameCodec.protocolVersion,
              ),
            )
            .whereType<SessionDirectoryFrame>()
            .last;
        check(v9Dir.sessions.single.allowSpawn).isTrue();

        // v9 caster sends snapshot + ShaderFrame + BellFrame.
        v8ClientRaw.clear();
        v9ClientRaw.clear();
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            BufferSnapshotFrame(
              snapshot: BufferSnapshot.fromBuffer(
                sessionId: sessionId,
                seq: 1,
                buffer: Buffer.blank(4, 2),
                cursor: CursorState.origin,
                modes: TerminalModes.defaults,
              ),
            ),
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const ShaderFrame(
              sessionId: sessionId,
              payload: CastResetShaderPayload(target: 'all'),
            ),
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(const BellFrame(sessionId: sessionId)),
        );
        await pumpEventQueue();

        // v9 client receives snapshot, ShaderFrame, and BellFrame (all v9).
        final v9Messages = [
          for (final raw in v9ClientRaw)
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.protocolVersion,
            ),
        ];
        check(v9Messages.whereType<BufferSnapshotFrame>()).length.equals(1);
        check(v9Messages.whereType<ShaderFrame>()).length.equals(1);
        check(v9Messages.whereType<BellFrame>()).length.equals(1);

        // v8 client receives snapshot and BellFrame adapted to v8, and ZERO ShaderFrames.
        final v8Messages = [
          for (final raw in v8ClientRaw)
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
            ),
        ];
        check(v8Messages.whereType<BufferSnapshotFrame>()).length.equals(1);
        check(v8Messages.whereType<BellFrame>()).length.equals(1);
        check(v8Messages.whereType<ShaderFrame>()).isEmpty();
      },
    );

    test(
      'rejects v8 peer sending v9-only 0x1C ShaderFrame and rejects unsupported protocolVersion in registry',
      () async {
        final closeCodes = <int>[];
        final casterPipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(
          casterPipe.foreign,
          closeWithCode: (code, _) async => closeCodes.add(code),
        );
        addTearDown(casterPipe.local.stream.listen((_) {}).cancel);

        casterPipe.local.sink.add(_legacyV8AuthFrame(roleCode: 0));
        await pumpEventQueue();

        final v9Shader = BufferFrameCodec.encode(
          const ShaderFrame(
            sessionId: SessionId('s1'),
            payload: CastResetShaderPayload(target: 'all'),
          ),
        );
        final spoofedV8Shader = Uint8List.fromList([8, ...v9Shader.sublist(1)]);
        casterPipe.local.sink.add(spoofedV8Shader);
        await pumpEventQueue();
        check(closeCodes).deepEquals([1008]);

        final dummyOut = StreamController<Uint8List>.broadcast();
        addTearDown(dummyOut.close);
        check(
          () => registry.registerCasterPeer(
            sink: dummyOut.sink,
            protocolVersion: 7,
          ),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          () => registry.registerClientPeer(
            sink: dummyOut.sink,
            protocolVersion: 10,
          ),
        ).throws<UnsupportedProtocolVersionException>();
      },
    );

    test(
      'encodes bad_auth ErrorFrame with wire version 8 when a v8 peer sends a malformed AuthFrame',
      () async {
        final closeCodes = <int>[];
        final pipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(
          pipe.foreign,
          closeWithCode: (code, _) async => closeCodes.add(code),
        );

        final rawFrames = <Uint8List>[];
        addTearDown(pipe.local.stream.listen(rawFrames.add).cancel);

        // Malformed v8 AuthFrame with invalid role byte 0xFF.
        pipe.local.sink.add(
          Uint8List.fromList([
            BufferFrameCodec.legacyProtocolVersion,
            0x01,
            0xFF,
            0,
            0,
          ]),
        );
        await pumpEventQueue();

        check(rawFrames).length.equals(1);
        check(
          rawFrames.single[0],
        ).equals(BufferFrameCodec.legacyProtocolVersion);
        final decoded =
            BufferFrameCodec.decode(
                  rawFrames.single,
                  expectedProtocolVersion:
                      BufferFrameCodec.legacyProtocolVersion,
                )
                as ErrorFrame;
        check(decoded.code).equals('bad_auth');
        check(closeCodes).deepEquals([1008]);
      },
    );
  });
}
