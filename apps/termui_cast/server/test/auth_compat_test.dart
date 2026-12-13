import 'dart:async';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
import 'package:test/test.dart';

/// Encodes a dropped legacy v8 `AuthFrame`:
/// `[protocolVersion=8, tag=0x01, role, tokenLenHi=0, tokenLenLo=0]`.
Uint8List _droppedV8AuthFrame({required int roleCode}) =>
    Uint8List.fromList([8, 0x01, roleCode, 0, 0]);

List<CastMessage> _decodeAllAtVersion(
  List<Uint8List> rawFrames,
  int expectedProtocolVersion,
) {
  final decoded = <CastMessage>[];
  for (final raw in rawFrames) {
    check(raw[0]).equals(expectedProtocolVersion);
    decoded.add(
      BufferFrameCodec.decode(
        raw,
        expectedProtocolVersion: expectedProtocolVersion,
      ),
    );
  }
  return decoded;
}

KittyStateFrame _matrixKittyStateFrame(SessionId sessionId) => KittyStateFrame(
  sessionId: sessionId,
  payload: const CastKittyAnimationPlayback(
    imageId: 42,
    playback: .running,
    loopCount: 0,
    currentFrameNumber: 1,
    frame1GapMs: 80,
  ),
);

void main() {
  group('Protocol v10 relay compatibility with v9 (fterm 0.10.0) peers', () {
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
      'negotiates shaderFrames for both v9 and v10 peers from enableShaderFrames && peerSupportsShaderFrames',
      () async {
        // 1. v10 caster with shaderFrames=true -> 4-byte [10, 0x02, 0, 1]
        final v10CasterOn = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(v10CasterOn.foreign);
        final v10CasterOnFrames = <Uint8List>[];
        addTearDown(
          v10CasterOn.local.stream.listen(v10CasterOnFrames.add).cancel,
        );
        v10CasterOn.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: '', shaderFrames: true),
          ),
        );

        // 2. v9 (fterm 0.10.0) caster with shaderFrames=true -> 4-byte [9, 0x02, 0, 1]
        final v9CasterOn = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(v9CasterOn.foreign);
        final v9CasterOnFrames = <Uint8List>[];
        addTearDown(
          v9CasterOn.local.stream.listen(v9CasterOnFrames.add).cancel,
        );
        v9CasterOn.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: '', shaderFrames: true),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );

        // 3. v9 client with shaderFrames=true -> 4-byte [9, 0x02, 1, 1]
        final v9ClientOn = StreamChannelController<Uint8List>();
        handler.attachClientChannel(v9ClientOn.foreign);
        final v9ClientOnFrames = <Uint8List>[];
        addTearDown(
          v9ClientOn.local.stream.listen(v9ClientOnFrames.add).cancel,
        );
        v9ClientOn.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: '', shaderFrames: true),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );

        // 4. v10 client with shaderFrames=false -> 3-byte [10, 0x02, 1]
        final v10ClientOff = StreamChannelController<Uint8List>();
        handler.attachClientChannel(v10ClientOff.foreign);
        final v10ClientOffFrames = <Uint8List>[];
        addTearDown(
          v10ClientOff.local.stream.listen(v10ClientOffFrames.add).cancel,
        );
        v10ClientOff.local.sink.add(
          BufferFrameCodec.encode(const AuthFrame(role: .client, token: '')),
        );

        // 5. enableShaderFrames=false + v9 peer with shaderFrames=true -> 3-byte [9, 0x02, 0]
        final disabledHandler = WsRelayHandler(
          registry: registry,
          authenticator: TokenAuthenticator(),
          enableShaderFrames: false,
        );
        addTearDown(disabledHandler.close);
        final v9CasterDisabled = StreamChannelController<Uint8List>();
        disabledHandler.attachCasterChannel(v9CasterDisabled.foreign);
        final v9CasterDisabledFrames = <Uint8List>[];
        addTearDown(
          v9CasterDisabled.local.stream
              .listen(v9CasterDisabledFrames.add)
              .cancel,
        );
        v9CasterDisabled.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: '', shaderFrames: true),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );

        await pumpEventQueue();

        check(
          v10CasterOnFrames.single,
        ).deepEquals([BufferFrameCodec.protocolVersion, 0x02, 0x00, 0x01]);
        check(v9CasterOnFrames.single).deepEquals([
          BufferFrameCodec.legacyProtocolVersion,
          0x02,
          0x00,
          0x01,
        ]);
        check(v9ClientOnFrames.first).deepEquals([
          BufferFrameCodec.legacyProtocolVersion,
          0x02,
          0x01,
          0x01,
        ]);
        check(
          v10ClientOffFrames.first,
        ).deepEquals([BufferFrameCodec.protocolVersion, 0x02, 0x01]);
        check(
          v9CasterDisabledFrames.single,
        ).deepEquals([BufferFrameCodec.legacyProtocolVersion, 0x02, 0x00]);
      },
    );

    test(
      'relays all session frames including 0x1C shaders, allowSpawn, and takeover cleanly between a v9 caster and a v10 client',
      () async {
        const sessionId = SessionId('mixed-v9-caster');
        final resumeToken = Uint8List.fromList(List.generate(16, (i) => i + 1));
        final casterPipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(casterPipe.foreign);
        final casterRaw = <Uint8List>[];
        addTearDown(casterPipe.local.stream.listen(casterRaw.add).cancel);

        // v9 (fterm 0.10.0) caster authenticates with shaderFrames and registers with allowSpawn.
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: '', shaderFrames: true),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            RegisterSessionFrame(
              sessionId: sessionId,
              title: 'bluefin',
              cols: 80,
              rows: 24,
              allowSpawn: true,
              resumeToken: resumeToken,
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        await pumpEventQueue();

        // Every frame sent to the v9 caster uses wire version 9.
        check(casterRaw).isNotEmpty;
        for (final raw in casterRaw) {
          check(raw[0]).equals(BufferFrameCodec.legacyProtocolVersion);
        }

        // Modern v10 client connects and subscribes with shaderFrames=true.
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

        // Client receives current-version AuthAcceptedFrame + SessionDirectoryFrame with allowSpawn=true.
        check(
          clientRaw.first,
        ).deepEquals([BufferFrameCodec.protocolVersion, 0x02, 0x01, 0x01]);
        final initialDir = clientRaw
            .map(
              (b) => BufferFrameCodec.decode(
                b,
                expectedProtocolVersion: BufferFrameCodec.protocolVersion,
              ),
            )
            .whereType<SessionDirectoryFrame>()
            .last;
        check(initialDir.sessions.single.allowSpawn).isTrue;
        for (final raw in clientRaw) {
          check(raw[0]).equals(BufferFrameCodec.protocolVersion);
        }
        // Caster receives v9 SubscriberCount, Resize, and RequestKeyframe frames.
        for (final raw in casterRaw) {
          check(raw[0]).equals(BufferFrameCodec.legacyProtocolVersion);
        }

        // v9 caster resume takeover preserves allowSpawn=true.
        clientRaw.clear();
        final replacementCasterPipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(replacementCasterPipe.foreign);
        final replacementCasterRaw = <Uint8List>[];
        addTearDown(
          replacementCasterPipe.local.stream
              .listen(replacementCasterRaw.add)
              .cancel,
        );
        replacementCasterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: '', shaderFrames: true),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        replacementCasterPipe.local.sink.add(
          BufferFrameCodec.encode(
            RegisterSessionFrame(
              sessionId: sessionId,
              title: 'bluefin',
              cols: 80,
              rows: 24,
              allowSpawn: true,
              resumeToken: resumeToken,
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        await pumpEventQueue();

        final takeoverDir = clientRaw
            .map(
              (b) => BufferFrameCodec.decode(
                b,
                expectedProtocolVersion: BufferFrameCodec.protocolVersion,
              ),
            )
            .whereType<SessionDirectoryFrame>()
            .last;
        check(takeoverDir.sessions.single.allowSpawn).isTrue;

        // v9 replacement caster sends snapshot, delta, bell, audio, kitty chunk,
        // shader frame, clipboard, shell title; v10 client receives every frame adapted to v10.
        clientRaw.clear();
        final snap = BufferSnapshot.fromBuffer(
          sessionId: sessionId,
          seq: 1,
          buffer: Buffer.blank(4, 2),
          cursor: CursorState.origin,
          modes: TerminalModes.defaults,
        );
        replacementCasterPipe.local.sink.add(
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: snap),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        replacementCasterPipe.local.sink.add(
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
        replacementCasterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const BellFrame(sessionId: sessionId),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        replacementCasterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const AudioFrame(
              sessionId: sessionId,
              payload: CastStopAudioPayload(),
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        replacementCasterPipe.local.sink.add(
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
        replacementCasterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const ShaderFrame(
              sessionId: sessionId,
              payload: CastResetShaderPayload(target: 'all'),
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        replacementCasterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const ClipboardFrame(sessionId: sessionId, text: 'hi'),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        replacementCasterPipe.local.sink.add(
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
        check(clientMessages.whereType<ShaderFrame>()).length.equals(1);
        check(clientMessages.whereType<ClipboardFrame>()).length.equals(1);
        check(clientMessages.whereType<ShellTitleFrame>()).length.equals(1);

        // v10 client sends input, scrollback request, waveform reply, and SpawnSessionFrame
        // -> v9 caster receives every frame adapted to v9.
        replacementCasterRaw.clear();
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
        clientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const SpawnSessionFrame(sessionId: sessionId),
          ),
        );
        await pumpEventQueue();

        final casterMessages = <CastMessage>[];
        for (final raw in replacementCasterRaw) {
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
        check(casterMessages.whereType<SpawnSessionFrame>()).length.equals(1);

        // v9 caster replies with v9 ScrollbackChunkFrame -> v10 client receives v10 with rewritten requestId.
        replacementCasterPipe.local.sink.add(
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
        // v9 caster closes session -> v10 client receives v10 SessionClosedFrame.
        replacementCasterPipe.local.sink.add(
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
      'adapts v10 caster frames (0x09, 0x0A, 0x1B, 0x1C) to v9 client and preserves allowSpawn and 0x1D spawn',
      () async {
        const sessionId = SessionId('mixed-v10-caster');
        final casterPipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(casterPipe.foreign);
        final casterRaw = <Uint8List>[];
        addTearDown(casterPipe.local.stream.listen(casterRaw.add).cancel);

        // v10 caster with shaderFrames + allowSpawn.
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

        // Both a v10 client and a v9 (fterm 0.10.0) client connect and subscribe.
        final v10ClientPipe = StreamChannelController<Uint8List>();
        handler.attachClientChannel(v10ClientPipe.foreign);
        final v10ClientRaw = <Uint8List>[];
        addTearDown(v10ClientPipe.local.stream.listen(v10ClientRaw.add).cancel);
        v10ClientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: '', shaderFrames: true),
          ),
        );
        v10ClientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const SubscribeSessionFrame(
              sessionId: sessionId,
              cols: 80,
              rows: 24,
              shaderFrames: true,
            ),
          ),
        );

        final v9ClientPipe = StreamChannelController<Uint8List>();
        handler.attachClientChannel(v9ClientPipe.foreign);
        final v9ClientRaw = <Uint8List>[];
        addTearDown(v9ClientPipe.local.stream.listen(v9ClientRaw.add).cancel);
        v9ClientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: '', shaderFrames: true),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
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
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        await pumpEventQueue();

        // Both v9 and v10 clients see allowSpawn=true in SessionDirectoryFrame.
        final v9Dir = v9ClientRaw
            .map(
              (b) => BufferFrameCodec.decode(
                b,
                expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
              ),
            )
            .whereType<SessionDirectoryFrame>()
            .last;
        check(v9Dir.sessions.single.allowSpawn).isTrue;
        final v10Dir = v10ClientRaw
            .map(
              (b) => BufferFrameCodec.decode(
                b,
                expectedProtocolVersion: BufferFrameCodec.protocolVersion,
              ),
            )
            .whereType<SessionDirectoryFrame>()
            .last;
        check(v10Dir.sessions.single.allowSpawn).isTrue;

        // v10 caster sends snapshot (0x09), delta (0x0A), KittyImageChunk (0x1B),
        // ShaderFrame (0x1C), and BellFrame (0x18).
        v9ClientRaw.clear();
        v10ClientRaw.clear();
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
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            KittyImageChunkFrame(
              sessionId: sessionId,
              imageId: 7,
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

        // v10 client receives all five frames at wire version 10.
        final v10Messages = [
          for (final raw in v10ClientRaw)
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.protocolVersion,
            ),
        ];
        check(v10Messages.whereType<BufferSnapshotFrame>()).length.equals(1);
        check(v10Messages.whereType<BufferDeltaFrame>()).length.equals(1);
        check(v10Messages.whereType<KittyImageChunkFrame>()).length.equals(1);
        check(v10Messages.whereType<ShaderFrame>()).length.equals(1);
        check(v10Messages.whereType<BellFrame>()).length.equals(1);

        // v9 client receives all five frames adapted to wire version 9, including 0x1C ShaderFrame.
        final v9Messages = [
          for (final raw in v9ClientRaw)
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
            ),
        ];
        check(v9Messages.whereType<BufferSnapshotFrame>()).length.equals(1);
        check(v9Messages.whereType<BufferDeltaFrame>()).length.equals(1);
        check(v9Messages.whereType<KittyImageChunkFrame>()).length.equals(1);
        check(v9Messages.whereType<ShaderFrame>()).length.equals(1);
        check(v9Messages.whereType<BellFrame>()).length.equals(1);

        // v9 client sends 0x1D SpawnSessionFrame -> v10 caster receives it at wire version 10.
        casterRaw.clear();
        v9ClientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const SpawnSessionFrame(sessionId: sessionId),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        await pumpEventQueue();

        final spawnFrames = [
          for (final raw in casterRaw)
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.protocolVersion,
            ),
        ].whereType<SpawnSessionFrame>();
        check(spawnFrames).length.equals(1);
      },
    );

    test(
      'rejects dropped v8 peers with bad_auth and rejects unsupported protocolVersion in registry',
      () async {
        final casterCloseCodes = <int>[];
        final casterPipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(
          casterPipe.foreign,
          closeWithCode: (code, _) async => casterCloseCodes.add(code),
        );
        final casterRaw = <Uint8List>[];
        addTearDown(casterPipe.local.stream.listen(casterRaw.add).cancel);

        casterPipe.local.sink.add(_droppedV8AuthFrame(roleCode: 0));
        await pumpEventQueue();

        check(casterRaw).length.equals(1);
        final casterErr =
            BufferFrameCodec.decode(casterRaw.single) as ErrorFrame;
        check(casterErr.code).equals('bad_auth');
        check(casterCloseCodes).deepEquals([1008]);

        final clientCloseCodes = <int>[];
        final clientPipe = StreamChannelController<Uint8List>();
        handler.attachClientChannel(
          clientPipe.foreign,
          closeWithCode: (code, _) async => clientCloseCodes.add(code),
        );
        final clientRaw = <Uint8List>[];
        addTearDown(clientPipe.local.stream.listen(clientRaw.add).cancel);

        clientPipe.local.sink.add(_droppedV8AuthFrame(roleCode: 1));
        await pumpEventQueue();

        check(clientRaw).length.equals(1);
        final clientErr =
            BufferFrameCodec.decode(clientRaw.single) as ErrorFrame;
        check(clientErr.code).equals('bad_auth');
        check(clientCloseCodes).deepEquals([1008]);

        final dummyOut = StreamController<Uint8List>.broadcast();
        addTearDown(dummyOut.close);
        check(
          () => registry.registerCasterPeer(
            sink: dummyOut.sink,
            protocolVersion: BufferFrameCodec.legacyProtocolVersion - 1,
          ),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          () => registry.registerClientPeer(
            sink: dummyOut.sink,
            protocolVersion: BufferFrameCodec.protocolVersion + 1,
          ),
        ).throws<UnsupportedProtocolVersionException>();
      },
    );

    test(
      'encodes bad_auth ErrorFrame with wire version 9 when a v9 peer sends a malformed AuthFrame',
      () async {
        final closeCodes = <int>[];
        final pipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(
          pipe.foreign,
          closeWithCode: (code, _) async => closeCodes.add(code),
        );

        final rawFrames = <Uint8List>[];
        addTearDown(pipe.local.stream.listen(rawFrames.add).cancel);

        // Malformed v9 AuthFrame with invalid role byte 0xFF.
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

  group('2x2 N/N-1 protocol version compatibility matrix', () {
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

    const supportedVersions = [
      BufferFrameCodec.legacyProtocolVersion,
      BufferFrameCodec.protocolVersion,
    ];

    for (final casterVersion in supportedVersions) {
      for (final clientVersion in supportedVersions) {
        test(
          'caster v$casterVersion <-> client v$clientVersion enforces feature floors and wire adaptation',
          () async {
            final casterSupportsShaders =
                casterVersion >= BufferFrameCodec.shaderProtocolVersion;
            final clientSupportsShaders =
                clientVersion >= BufferFrameCodec.shaderProtocolVersion;
            final expectAllowSpawn =
                casterVersion >= BufferFrameCodec.shaderProtocolVersion;
            final expectSpawnForward =
                expectAllowSpawn &&
                clientVersion >= BufferFrameCodec.shaderProtocolVersion;
            final casterSupportsKittyState =
                casterVersion >= BufferFrameCodec.kittyStateProtocolVersion;
            final clientSupportsKittyState =
                clientVersion >= BufferFrameCodec.kittyStateProtocolVersion;
            final expectKittyStateDelivery =
                casterSupportsKittyState && clientSupportsKittyState;

            final sessionId = SessionId(
              'matrix-c$casterVersion-v$clientVersion',
            );
            final resumeToken = Uint8List.fromList([
              for (var i = 0; i < 16; i++) i + 1,
            ]);

            final casterPipe = StreamChannelController<Uint8List>();
            handler.attachCasterChannel(casterPipe.foreign);
            final casterRaw = <Uint8List>[];
            addTearDown(casterPipe.local.stream.listen(casterRaw.add).cancel);

            casterPipe.local.sink.add(
              BufferFrameCodec.encode(
                const AuthFrame(role: .caster, token: '', shaderFrames: true),
                protocolVersion: casterVersion,
              ),
            );
            casterPipe.local.sink.add(
              BufferFrameCodec.encode(
                RegisterSessionFrame(
                  sessionId: sessionId,
                  title: 'matrix',
                  cols: 80,
                  rows: 24,
                  allowSpawn: true,
                  resumeToken: resumeToken,
                ),
                protocolVersion: casterVersion,
              ),
            );

            final clientPipe = StreamChannelController<Uint8List>();
            handler.attachClientChannel(clientPipe.foreign);
            final clientRaw = <Uint8List>[];
            addTearDown(clientPipe.local.stream.listen(clientRaw.add).cancel);

            clientPipe.local.sink.add(
              BufferFrameCodec.encode(
                const AuthFrame(role: .client, token: '', shaderFrames: true),
                protocolVersion: clientVersion,
              ),
            );
            clientPipe.local.sink.add(
              BufferFrameCodec.encode(
                SubscribeSessionFrame(
                  sessionId: sessionId,
                  cols: 80,
                  rows: 24,
                  shaderFrames: true,
                ),
                protocolVersion: clientVersion,
              ),
            );
            await pumpEventQueue();

            // 1. Auth negotiation & AuthAcceptedFrame.shaderFrames.
            final casterAuthMessages = _decodeAllAtVersion(
              casterRaw,
              casterVersion,
            );
            final casterAccepted = casterAuthMessages
                .whereType<AuthAcceptedFrame>()
                .single;
            check(casterAccepted.role).equals(.caster);
            check(casterAccepted.shaderFrames).equals(casterSupportsShaders);

            final clientAuthMessages = _decodeAllAtVersion(
              clientRaw,
              clientVersion,
            );
            final clientAccepted = clientAuthMessages
                .whereType<AuthAcceptedFrame>()
                .single;
            check(clientAccepted.role).equals(.client);
            check(clientAccepted.shaderFrames).equals(clientSupportsShaders);

            // 2. RegisterSessionFrame.allowSpawn -> SessionDirectoryFrame.allowSpawn + 0x1D spawn forwarding.
            final initialDir = clientAuthMessages
                .whereType<SessionDirectoryFrame>()
                .last;
            check(
              initialDir.sessions.single.allowSpawn,
            ).equals(expectAllowSpawn);

            casterRaw.clear();
            clientPipe.local.sink.add(
              BufferFrameCodec.encode(
                SpawnSessionFrame(sessionId: sessionId),
                protocolVersion: clientVersion,
              ),
            );
            await pumpEventQueue();

            final spawnMessages = _decodeAllAtVersion(
              casterRaw,
              casterVersion,
            ).whereType<SpawnSessionFrame>();
            check(spawnMessages).length.equals(expectSpawnForward ? 1 : 0);

            // 3. Wire-version adaptation on 0x09 snapshots, 0x0A deltas, 0x1B Kitty chunks, and 0x1C shader frames.
            clientRaw.clear();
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
                protocolVersion: casterVersion,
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
                protocolVersion: casterVersion,
              ),
            );
            casterPipe.local.sink.add(
              BufferFrameCodec.encode(
                KittyImageChunkFrame(
                  sessionId: sessionId,
                  imageId: 7,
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
                protocolVersion: casterVersion,
              ),
            );
            if (casterSupportsShaders) {
              casterPipe.local.sink.add(
                BufferFrameCodec.encode(
                  ShaderFrame(
                    sessionId: sessionId,
                    payload: const CastResetShaderPayload(target: 'all'),
                  ),
                  protocolVersion: casterVersion,
                ),
              );
            }
            await pumpEventQueue();

            final adaptedMessages = _decodeAllAtVersion(
              clientRaw,
              clientVersion,
            );
            check(
              adaptedMessages.whereType<BufferSnapshotFrame>(),
            ).length.equals(1);
            check(
              adaptedMessages.whereType<BufferDeltaFrame>(),
            ).length.equals(1);
            check(
              adaptedMessages.whereType<KittyImageChunkFrame>(),
            ).length.equals(1);
            check(adaptedMessages.whereType<ShaderFrame>()).length.equals(
              casterSupportsShaders && clientSupportsShaders ? 1 : 0,
            );

            // 4. Resume takeover preserves allowSpawn for both legacy and current casters.
            clientRaw.clear();
            final takeoverCloseCodes = <int>[];
            final replacementPipe = StreamChannelController<Uint8List>();
            handler.attachCasterChannel(
              replacementPipe.foreign,
              closeWithCode: (code, _) async => takeoverCloseCodes.add(code),
            );
            addTearDown(replacementPipe.local.stream.listen((_) {}).cancel);

            replacementPipe.local.sink.add(
              BufferFrameCodec.encode(
                const AuthFrame(role: .caster, token: '', shaderFrames: true),
                protocolVersion: casterVersion,
              ),
            );
            replacementPipe.local.sink.add(
              BufferFrameCodec.encode(
                RegisterSessionFrame(
                  sessionId: sessionId,
                  title: 'matrix',
                  cols: 80,
                  rows: 24,
                  allowSpawn: true,
                  resumeToken: resumeToken,
                ),
                protocolVersion: casterVersion,
              ),
            );
            await pumpEventQueue();

            final takeoverDir = _decodeAllAtVersion(
              clientRaw,
              clientVersion,
            ).whereType<SessionDirectoryFrame>().last;
            check(
              takeoverDir.sessions.single.allowSpawn,
            ).equals(expectAllowSpawn);

            // Re-synchronize client after takeover before exercising 0x1E delivery/rejection.
            replacementPipe.local.sink.add(
              BufferFrameCodec.encode(
                BufferSnapshotFrame(
                  snapshot: BufferSnapshot.fromBuffer(
                    sessionId: sessionId,
                    seq: 3,
                    buffer: Buffer.blank(4, 2),
                    cursor: CursorState.origin,
                    modes: TerminalModes.defaults,
                  ),
                ),
                protocolVersion: casterVersion,
              ),
            );
            await pumpEventQueue();

            // 5. 0x1E KittyStateFrame delivery iff both peers >= kittyStateProtocolVersion,
            // and 1008 rejection when casterVersion < kittyStateProtocolVersion.
            clientRaw.clear();
            final kittyStateFrame = _matrixKittyStateFrame(sessionId);
            if (casterSupportsKittyState) {
              replacementPipe.local.sink.add(
                BufferFrameCodec.encode(
                  kittyStateFrame,
                  protocolVersion: casterVersion,
                ),
              );
              await pumpEventQueue();

              check(takeoverCloseCodes).isEmpty;
              final afterKittyState = _decodeAllAtVersion(
                clientRaw,
                clientVersion,
              );
              check(
                afterKittyState.whereType<KittyStateFrame>(),
              ).length.equals(expectKittyStateDelivery ? 1 : 0);
            } else {
              final encodedV10 = BufferFrameCodec.encode(
                kittyStateFrame,
                protocolVersion: BufferFrameCodec.kittyStateProtocolVersion,
              );
              final spoofedLegacyFrame = Uint8List.fromList([
                casterVersion,
                ...encodedV10.sublist(1),
              ]);
              replacementPipe.local.sink.add(spoofedLegacyFrame);
              await pumpEventQueue();

              check(takeoverCloseCodes).deepEquals([1008]);
              final afterRejected = _decodeAllAtVersion(
                clientRaw,
                clientVersion,
              );
              check(afterRejected.whereType<KittyStateFrame>()).isEmpty;
            }
          },
        );
      }
    }
  });
}
