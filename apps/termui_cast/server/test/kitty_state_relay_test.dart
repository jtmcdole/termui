import 'dart:async';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
import 'package:test/test.dart';

BufferSnapshot _blankSnapshot(SessionId sessionId, int seq) =>
    BufferSnapshot.fromBuffer(
      sessionId: sessionId,
      seq: seq,
      buffer: Buffer.blank(4, 2),
      cursor: CursorState.origin,
      modes: TerminalModes.defaults,
    );

KittyStateFrame _sampleAnimChunkFrame(SessionId sessionId) => KittyStateFrame(
  sessionId: sessionId,
  payload: CastKittyAnimationFrameChunk(
    imageId: 42,
    frameNumber: 2,
    gapMs: 120,
    version: 1,
    pixelWidth: 1,
    pixelHeight: 1,
    gridCols: 1,
    gridRows: 1,
    format: 32,
    encoding: .raw,
    totalDecodedBytes: 4,
    totalWireBytes: 4,
    chunkIndex: 0,
    chunkCount: 1,
    data: Uint8List.fromList([0xFF, 0x00, 0x80, 0xFF]),
  ),
);

KittyStateFrame _samplePlaybackFrame(SessionId sessionId) => KittyStateFrame(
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
  group('0x1E KittyStateFrame relay routing', () {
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
      'fans out 0x1E zero-copy to synchronized v10 subscribers only and filters out v9 subscribers',
      () async {
        const sessionId = SessionId('kitty-v10-fanout');
        final casterOut = StreamController<Uint8List>.broadcast();
        final v10ClientOut = StreamController<Uint8List>.broadcast();
        final v10AwaitingOut = StreamController<Uint8List>.broadcast();
        final v9ClientOut = StreamController<Uint8List>.broadcast();

        final v10Received = <Uint8List>[];
        final v10AwaitingReceived = <Uint8List>[];
        final v9Received = <Uint8List>[];
        addTearDown(() async {
          await registry.close();
          await casterOut.close();
          await v10ClientOut.close();
          await v10AwaitingOut.close();
          await v9ClientOut.close();
        });
        addTearDown(v10ClientOut.stream.listen(v10Received.add).cancel);
        addTearDown(
          v10AwaitingOut.stream.listen(v10AwaitingReceived.add).cancel,
        );
        addTearDown(v9ClientOut.stream.listen(v9Received.add).cancel);

        final caster = registry.registerCasterPeer(sink: casterOut.sink);
        // Unregistered caster cannot forward 0x1E frames.
        check(
          registry.forwardCasterKittyStateBytes(
            caster,
            BufferFrameCodec.encode(_samplePlaybackFrame(sessionId)),
          ),
        ).isFalse;
        registry.registerSession(
          caster,
          const RegisterSessionFrame(
            sessionId: sessionId,
            title: 'kitty',
            cols: 4,
            rows: 2,
          ),
        );

        final v10Client = registry.registerClientPeer(sink: v10ClientOut.sink);
        final v9Client = registry.registerClientPeer(
          sink: v9ClientOut.sink,
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        registry.subscribeClient(
          v10Client,
          const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
        );
        registry.subscribeClient(
          v9Client,
          const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
        );
        await pumpEventQueue();

        // Synchronize v10Client and v9Client with a snapshot.
        registry.forwardCasterBufferBytes(
          caster,
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: _blankSnapshot(sessionId, 1)),
          ),
        );

        // Subscribe a second v10 client that remains awaitingKeyframe.
        final v10Awaiting = registry.registerClientPeer(
          sink: v10AwaitingOut.sink,
        );
        registry.subscribeClient(
          v10Awaiting,
          const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
        );
        await pumpEventQueue();

        v10Received.clear();
        v10AwaitingReceived.clear();
        v9Received.clear();

        final rawAnim = BufferFrameCodec.encode(
          _sampleAnimChunkFrame(sessionId),
        );
        final rawPlayback = BufferFrameCodec.encode(
          _samplePlaybackFrame(sessionId),
        );
        check(registry.forwardCasterKittyStateBytes(caster, rawAnim)).isTrue;
        check(
          registry.forwardCasterKittyStateBytes(caster, rawPlayback),
        ).isTrue;
        await pumpEventQueue();

        // Synchronized v11 subscriber receives the exact same Uint8List references zero-copy.
        check(v10Received).length.equals(2);
        check(identical(v10Received[0], rawAnim)).isTrue;
        check(identical(v10Received[1], rawPlayback)).isTrue;

        // Synchronized legacy v10 subscriber also supports 0x1E KittyStateFrame
        // (adapted to wire version 10), while awaiting-keyframe subscriber gets none.
        check(v10AwaitingReceived).isEmpty;
        check(v9Received).length.equals(2);
        check(v9Received[0][0]).equals(BufferFrameCodec.legacyProtocolVersion);

        // Both current v12 and legacy v11 support format=24 RGB24 0x1E animation
        // chunks and 0x1B image chunks: v12 gets zero-copy references, while
        // legacy v11 receives wire-adapted frames without being downgraded.
        v10Received.clear();
        v9Received.clear();
        final rgb24 = Uint8List.fromList(const <int>[1, 2, 3, 4, 5, 6]);
        final rawRgb24Anim = BufferFrameCodec.encode(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 42,
              frameNumber: 2,
              gapMs: 16,
              pixelWidth: 2,
              pixelHeight: 1,
              gridCols: 1,
              gridRows: 1,
              format: 24,
              totalDecodedBytes: rgb24.length,
              totalWireBytes: rgb24.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: rgb24,
            ),
          ),
        );
        check(
          registry.forwardCasterKittyStateBytes(caster, rawRgb24Anim),
        ).isTrue;
        final rawRgb24Chunk = BufferFrameCodec.encode(
          KittyImageChunkFrame(
            sessionId: sessionId,
            imageId: 42,
            version: 1,
            pixelWidth: 2,
            pixelHeight: 1,
            gridCols: 1,
            gridRows: 1,
            format: 24,
            encoding: .raw,
            totalDecodedBytes: rgb24.length,
            totalWireBytes: rgb24.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: rgb24,
          ),
        );
        check(
          registry.forwardCasterKittyChunkBytes(caster, rawRgb24Chunk),
        ).isTrue;
        await pumpEventQueue();
        check(v10Received).length.equals(2);
        check(identical(v10Received[0], rawRgb24Anim)).isTrue;
        check(identical(v10Received[1], rawRgb24Chunk)).isTrue;
        check(v9Received).length.equals(2);
        check(v9Received[0][0]).equals(BufferFrameCodec.legacyProtocolVersion);
        check(v9Received[1][0]).equals(BufferFrameCodec.legacyProtocolVersion);
        final decodedLegacyAnim =
            BufferFrameCodec.decode(
                  v9Received[0],
                  expectedProtocolVersion:
                      BufferFrameCodec.legacyProtocolVersion,
                )
                as KittyStateFrame;
        check(
          (decodedLegacyAnim.payload as CastKittyAnimationFrameChunk).format,
        ).equals(24);
        final decodedLegacyChunk =
            BufferFrameCodec.decode(
                  v9Received[1],
                  expectedProtocolVersion:
                      BufferFrameCodec.legacyProtocolVersion,
                )
                as KittyImageChunkFrame;
        check(decodedLegacyChunk.format).equals(24);

        // Both v12 and legacy v11 subscribers remain synchronized for follow-up deltas.
        v10Received.clear();
        v9Received.clear();
        check(
          registry.forwardCasterBufferBytes(
            caster,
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
                  runs: const <CellRun>[],
                ),
              ),
            ),
          ),
        ).isTrue;
        await pumpEventQueue();
        check(v10Received).length.equals(1);
        check(v9Received).length.equals(1);

        // Inline format=24 0x0A delta and 0x09 snapshot adapt cleanly to legacy v11.
        registry.unsubscribeClient(v10Awaiting, sessionId);
        await pumpEventQueue();
        v10Received.clear();
        v9Received.clear();
        final casterControl = <CastMessage>[];
        final casterCtrlSub = casterOut.stream.listen((raw) {
          casterControl.add(BufferFrameCodec.decode(raw));
        });
        addTearDown(casterCtrlSub.cancel);

        final rawInlineRgb24Delta = BufferFrameCodec.encode(
          BufferDeltaFrame(
            delta: BufferDelta(
              sessionId: sessionId,
              seq: 3,
              baseSeq: 2,
              cols: 4,
              rows: 2,
              cursor: CursorState.origin,
              modes: TerminalModes.defaults,
              runs: const <CellRun>[],
              kittyUpserts: <KittyImagePayload>[
                KittyImagePayload(
                  imageId: 77,
                  pixelWidth: 2,
                  pixelHeight: 1,
                  gridCols: 1,
                  gridRows: 1,
                  format: 24,
                  bytes: rgb24,
                ),
              ],
            ),
          ),
        );
        check(
          registry.forwardCasterBufferBytes(caster, rawInlineRgb24Delta),
        ).isTrue;
        await pumpEventQueue();
        check(v10Received).length.equals(1);
        check(v9Received).length.equals(1);
        final decodedLegacyDelta =
            BufferFrameCodec.decode(
                  v9Received.single,
                  expectedProtocolVersion:
                      BufferFrameCodec.legacyProtocolVersion,
                )
                as BufferDeltaFrame;
        check(decodedLegacyDelta.delta.kittyUpserts!.single.format).equals(24);
        check(casterControl.whereType<RequestKeyframeFrame>()).isEmpty;

        v10Received.clear();
        v9Received.clear();
        final rawInlineRgb24Snap = BufferFrameCodec.encode(
          BufferSnapshotFrame(
            snapshot: BufferSnapshot.fromBuffer(
              sessionId: sessionId,
              seq: 4,
              buffer: Buffer.blank(4, 2),
              cursor: CursorState.origin,
              modes: TerminalModes.defaults,
              kittyImages: <KittyImagePayload>[
                KittyImagePayload(
                  imageId: 77,
                  pixelWidth: 2,
                  pixelHeight: 1,
                  gridCols: 1,
                  gridRows: 1,
                  format: 24,
                  bytes: rgb24,
                ),
              ],
            ),
          ),
        );
        check(
          registry.forwardCasterBufferBytes(caster, rawInlineRgb24Snap),
        ).isTrue;
        await pumpEventQueue();
        check(v10Received).length.equals(1);
        check(v9Received).length.equals(1);
        final decodedLegacyRgbSnap =
            BufferFrameCodec.decode(
                  v9Received.single,
                  expectedProtocolVersion:
                      BufferFrameCodec.legacyProtocolVersion,
                )
                as BufferSnapshotFrame;
        check(
          decodedLegacyRgbSnap.snapshot.kittyImages!.single.format,
        ).equals(24);

        // Subsequent RGBA32 snapshot also adapts cleanly to legacy v11.
        v9Received.clear();
        final rawRgbaSnap = BufferFrameCodec.encode(
          BufferSnapshotFrame(
            snapshot: BufferSnapshot.fromBuffer(
              sessionId: sessionId,
              seq: 5,
              buffer: Buffer.blank(4, 2),
              cursor: CursorState.origin,
              modes: TerminalModes.defaults,
              kittyImages: <KittyImagePayload>[
                KittyImagePayload(
                  imageId: 77,
                  pixelWidth: 2,
                  pixelHeight: 1,
                  gridCols: 1,
                  gridRows: 1,
                  format: 32,
                  bytes: Uint8List.fromList(const <int>[
                    1, 2, 3, 255, //
                    4, 5, 6, 255,
                  ]),
                ),
              ],
            ),
          ),
        );
        check(registry.forwardCasterBufferBytes(caster, rawRgbaSnap)).isTrue;
        await pumpEventQueue();
        check(v9Received).length.equals(1);
        final decodedLegacyRgbaSnap =
            BufferFrameCodec.decode(
                  v9Received.single,
                  expectedProtocolVersion:
                      BufferFrameCodec.legacyProtocolVersion,
                )
                as BufferSnapshotFrame;
        check(
          decodedLegacyRgbaSnap.snapshot.kittyImages!.single.format,
        ).equals(32);

        // SubscriberCountFrame.allowRgb24Kitty remains true for both v12 and v11
        // peers and flips false when all subscribers disconnect.
        casterControl.clear();
        registry.unsubscribeClient(v9Client, sessionId);
        await pumpEventQueue();
        final oneSubCount = casterControl
            .whereType<SubscriberCountFrame>()
            .last;
        check(oneSubCount.subscriberCount).equals(1);
        check(oneSubCount.allowRgb24Kitty).isTrue;

        casterControl.clear();
        registry.subscribeClient(
          v9Client,
          const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
        );
        await pumpEventQueue();
        final twoSubCount = casterControl
            .whereType<SubscriberCountFrame>()
            .last;
        check(twoSubCount.subscriberCount).equals(2);
        check(twoSubCount.allowRgb24Kitty).isTrue;

        // Unsubscribing v10Client removes it from kittyStateSubscribers.
        registry.unsubscribeClient(v10Client, sessionId);
        await pumpEventQueue();
        v10Received.clear();

        check(
          registry.forwardCasterKittyStateBytes(caster, rawPlayback),
        ).isTrue;
        await pumpEventQueue();
        check(v10Received).isEmpty;
      },
    );

    test(
      'WsRelayHandler relays 0x1E to synchronized v10 client and never to v9 client',
      () async {
        const sessionId = SessionId('ws-kitty-fanout');
        final casterPipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(casterPipe.foreign);
        addTearDown(casterPipe.local.stream.listen((_) {}).cancel);

        casterPipe.local.sink.add(
          BufferFrameCodec.encode(const AuthFrame(role: .caster, token: '')),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const RegisterSessionFrame(
              sessionId: sessionId,
              title: 'anim',
              cols: 4,
              rows: 2,
            ),
          ),
        );

        final v10Pipe = StreamChannelController<Uint8List>();
        handler.attachClientChannel(v10Pipe.foreign);
        final v10Raw = <Uint8List>[];
        addTearDown(v10Pipe.local.stream.listen(v10Raw.add).cancel);
        v10Pipe.local.sink.add(
          BufferFrameCodec.encode(const AuthFrame(role: .client, token: '')),
        );
        v10Pipe.local.sink.add(
          BufferFrameCodec.encode(
            const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
          ),
        );

        final v9Pipe = StreamChannelController<Uint8List>();
        handler.attachClientChannel(v9Pipe.foreign);
        final v9Raw = <Uint8List>[];
        addTearDown(v9Pipe.local.stream.listen(v9Raw.add).cancel);
        v9Pipe.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .client, token: ''),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        v9Pipe.local.sink.add(
          BufferFrameCodec.encode(
            const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        await pumpEventQueue();

        v10Raw.clear();
        v9Raw.clear();

        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: _blankSnapshot(sessionId, 1)),
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(_sampleAnimChunkFrame(sessionId)),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(_samplePlaybackFrame(sessionId)),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(const BellFrame(sessionId: sessionId)),
        );
        await pumpEventQueue();

        final v10Messages = [
          for (final raw in v10Raw)
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.protocolVersion,
            ),
        ];
        check(v10Messages.whereType<BufferSnapshotFrame>()).length.equals(1);
        check(v10Messages.whereType<KittyStateFrame>()).length.equals(2);
        check(v10Messages.whereType<BellFrame>()).length.equals(1);

        final v9Messages = [
          for (final raw in v9Raw)
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
            ),
        ];
        check(v9Messages.whereType<BufferSnapshotFrame>()).length.equals(1);
        check(v9Messages.whereType<KittyStateFrame>()).length.equals(2);
        check(v9Messages.whereType<BellFrame>()).length.equals(1);
      },
    );

    test(
      'rejects malformed, oversized, and spoofed-session 0x1E frames from v10 casters with 1008',
      () async {
        const sessionId = SessionId('valid-session');
        const spoofedSession = SessionId('other-session');

        final validBytes = BufferFrameCodec.encode(
          _samplePlaybackFrame(sessionId),
        );
        final cases = <String, Uint8List>{
          'spoofed sessionId': BufferFrameCodec.encode(
            _samplePlaybackFrame(spoofedSession),
          ),
          'trailing bytes': Uint8List.fromList([...validBytes, 0xAB]),
          'truncated frame': validBytes.sublist(0, validBytes.length - 2),
          'oversized frame':
              Uint8List(BufferFrameCodec.maxKittyStateFrameBytes + 1)
                ..[0] = BufferFrameCodec.protocolVersion
                ..[1] = 0x1E,
        };

        for (final MapEntry(:key, :value) in cases.entries) {
          final localRegistry = SessionRegistry();
          final localHandler = WsRelayHandler(
            registry: localRegistry,
            authenticator: TokenAuthenticator(),
          );
          final closeCodes = <int>[];
          final casterPipe = StreamChannelController<Uint8List>();
          localHandler.attachCasterChannel(
            casterPipe.foreign,
            closeWithCode: (code, _) async => closeCodes.add(code),
          );
          final sub = casterPipe.local.stream.listen((_) {});

          casterPipe.local.sink.add(
            BufferFrameCodec.encode(const AuthFrame(role: .caster, token: '')),
          );
          casterPipe.local.sink.add(
            BufferFrameCodec.encode(
              const RegisterSessionFrame(
                sessionId: sessionId,
                title: 'kitty',
                cols: 4,
                rows: 2,
              ),
            ),
          );
          await pumpEventQueue();

          casterPipe.local.sink.add(value);
          await pumpEventQueue();

          check(
            because: 'case "$key" should reject caster with 1008',
            closeCodes,
          ).deepEquals([1008]);

          await sub.cancel();
          await localHandler.close();
          await localRegistry.close();
        }
      },
    );

    test(
      'rejects 0x1E KittyStateFrame from a v9 caster with 1008 and never forwards it',
      () async {
        const sessionId = SessionId('v9-caster-spoof-1e');
        final closeCodes = <int>[];
        final casterPipe = StreamChannelController<Uint8List>();
        handler.attachCasterChannel(
          casterPipe.foreign,
          closeWithCode: (code, _) async => closeCodes.add(code),
        );
        addTearDown(casterPipe.local.stream.listen((_) {}).cancel);

        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const AuthFrame(role: .caster, token: '', shaderFrames: true),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            const RegisterSessionFrame(
              sessionId: sessionId,
              title: 'legacy',
              cols: 4,
              rows: 2,
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );

        final v10ClientPipe = StreamChannelController<Uint8List>();
        handler.attachClientChannel(v10ClientPipe.foreign);
        final v10Raw = <Uint8List>[];
        addTearDown(v10ClientPipe.local.stream.listen(v10Raw.add).cancel);
        v10ClientPipe.local.sink.add(
          BufferFrameCodec.encode(const AuthFrame(role: .client, token: '')),
        );
        v10ClientPipe.local.sink.add(
          BufferFrameCodec.encode(
            const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
          ),
        );
        await pumpEventQueue();

        casterPipe.local.sink.add(
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: _blankSnapshot(sessionId, 1)),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        );
        await pumpEventQueue();
        v10Raw.clear();

        // Legacy v11 caster validly forwards a format=24 RGB24 0x1E frame to v12 client.
        final rgb24 = Uint8List.fromList(const <int>[1, 2, 3, 4, 5, 6]);
        final v11RgbFrame = BufferFrameCodec.encode(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 42,
              frameNumber: 2,
              gapMs: 16,
              pixelWidth: 2,
              pixelHeight: 1,
              gridCols: 1,
              gridRows: 1,
              format: 24,
              totalDecodedBytes: rgb24.length,
              totalWireBytes: rgb24.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: rgb24,
            ),
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        casterPipe.local.sink.add(v11RgbFrame);
        await pumpEventQueue();

        check(closeCodes).isEmpty;
        final forwardedKitty = [
          for (final raw in v10Raw)
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.protocolVersion,
            ),
        ].whereType<KittyStateFrame>();
        check(forwardedKitty).length.equals(1);
        check(
          (forwardedKitty.single.payload as CastKittyAnimationFrameChunk)
              .format,
        ).equals(24);

        // Sending a malformed 0x1E frame (corrupted format byte) from legacy v11
        // caster still closes with 1008 and never forwards it.
        v10Raw.clear();
        final malformedV11Frame = Uint8List.fromList(v11RgbFrame);
        final formatOffset = malformedV11Frame.lastIndexOf(24);
        malformedV11Frame[formatOffset] = 99;
        casterPipe.local.sink.add(malformedV11Frame);
        await pumpEventQueue();

        check(closeCodes).deepEquals([1008]);
        final v10KittyFrames = [
          for (final raw in v10Raw)
            BufferFrameCodec.decode(
              raw,
              expectedProtocolVersion: BufferFrameCodec.protocolVersion,
            ),
        ].whereType<KittyStateFrame>();
        check(v10KittyFrames).isEmpty;
      },
    );

    test(
      'downgrades backpressured v10 subscriber to awaitingKeyframe on 0x1E without affecting healthy v10 subscriber',
      () async {
        const sessionId = SessionId('kitty-backpressure');
        final smallRegistry = SessionRegistry(maxOutboundFrames: 4);

        final casterOut = StreamController<Uint8List>.broadcast();
        final healthyOut = StreamController<Uint8List>.broadcast();
        final slowOut = StreamController<Uint8List>();
        addTearDown(() async {
          await smallRegistry.close();
          await casterOut.close();
          await healthyOut.close();
          await slowOut.close();
        });

        final casterMessages = <CastMessage>[];
        final healthyFrames = <Uint8List>[];
        final slowFrames = <Uint8List>[];
        addTearDown(
          casterOut.stream
              .listen((b) => casterMessages.add(BufferFrameCodec.decode(b)))
              .cancel,
        );
        addTearDown(healthyOut.stream.listen(healthyFrames.add).cancel);
        final slowSub = slowOut.stream.listen(slowFrames.add);
        addTearDown(slowSub.cancel);

        final caster = smallRegistry.registerCasterPeer(sink: casterOut.sink);
        smallRegistry.registerSession(
          caster,
          const RegisterSessionFrame(
            sessionId: sessionId,
            title: 'bp',
            cols: 4,
            rows: 2,
          ),
        );

        final healthyClient = smallRegistry.registerClientPeer(
          sink: healthyOut.sink,
        );
        final slowClient = smallRegistry.registerClientPeer(sink: slowOut.sink);
        smallRegistry.subscribeClient(
          healthyClient,
          const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
        );
        smallRegistry.subscribeClient(
          slowClient,
          const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
        );
        await pumpEventQueue();

        // Synchronize both clients with a snapshot.
        smallRegistry.forwardCasterBufferBytes(
          caster,
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: _blankSnapshot(sessionId, 1)),
          ),
        );
        await pumpEventQueue();

        // Pause slowClient's downstream reader and fill its outbound pump past
        // the 3/4 high-water mark (3 of 4 frames).
        slowSub.pause();
        final bellBytes = BufferFrameCodec.encode(
          const BellFrame(sessionId: sessionId),
        );
        for (var i = 0; i < 3; i++) {
          smallRegistry.forwardCasterBellBytes(caster, bellBytes);
        }
        await pumpEventQueue();

        casterMessages.clear();
        healthyFrames.clear();

        final stateBytes = BufferFrameCodec.encode(
          _samplePlaybackFrame(sessionId),
        );
        check(
          smallRegistry.forwardCasterKittyStateBytes(caster, stateBytes),
        ).isTrue;
        await pumpEventQueue();

        // Healthy v10 client receives the 0x1E frame; caster gets RequestKeyframeFrame for slowClient.
        check(healthyFrames).length.equals(1);
        check(identical(healthyFrames.single, stateBytes)).isTrue;
        check(
          casterMessages.whereType<RequestKeyframeFrame>(),
        ).length.equals(1);

        // Resume slowClient and verify it did NOT receive the dropped 0x1E frame.
        slowFrames.clear();
        slowSub.resume();
        await pumpEventQueue();
        final slowDecoded = [
          for (final raw in slowFrames) BufferFrameCodec.decode(raw),
        ];
        check(slowDecoded.whereType<KittyStateFrame>()).isEmpty;

        // After a fresh snapshot, slowClient is synchronized again and receives new 0x1E frames.
        smallRegistry.forwardCasterBufferBytes(
          caster,
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: _blankSnapshot(sessionId, 2)),
          ),
        );
        await pumpEventQueue();
        slowFrames.clear();

        check(
          smallRegistry.forwardCasterKittyStateBytes(caster, stateBytes),
        ).isTrue;
        await pumpEventQueue();
        check(slowFrames).length.equals(1);
        check(identical(slowFrames.single, stateBytes)).isTrue;
      },
    );

    test(
      'format=24 0x1D chunks downgrade synchronized v10 peers hydrated by text snapshots',
      () async {
        const sessionId = SessionId('kitty-rgb24-chunk-downgrade');
        final casterOut = StreamController<Uint8List>.broadcast();
        final v11Out = StreamController<Uint8List>.broadcast();
        final v10Out = StreamController<Uint8List>.broadcast();
        final casterControl = <CastMessage>[];
        final v11Received = <Uint8List>[];
        final v10Received = <Uint8List>[];
        addTearDown(() async {
          await registry.close();
          await casterOut.close();
          await v11Out.close();
          await v10Out.close();
        });
        addTearDown(
          casterOut.stream
              .listen((raw) => casterControl.add(BufferFrameCodec.decode(raw)))
              .cancel,
        );
        addTearDown(v11Out.stream.listen(v11Received.add).cancel);
        addTearDown(v10Out.stream.listen(v10Received.add).cancel);

        final caster = registry.registerCasterPeer(sink: casterOut.sink);
        registry.registerSession(
          caster,
          const RegisterSessionFrame(
            sessionId: sessionId,
            title: 'chunk-downgrade',
            cols: 4,
            rows: 2,
          ),
        );
        final v11Client = registry.registerClientPeer(sink: v11Out.sink);
        final v10Client = registry.registerClientPeer(
          sink: v10Out.sink,
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        registry.subscribeClient(
          v11Client,
          const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
        );
        registry.subscribeClient(
          v10Client,
          const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
        );
        await pumpEventQueue();
        v11Received.clear();
        v10Received.clear();
        casterControl.clear();

        // Hydrate both subscribers with an ordinary text-only snapshot.
        registry.forwardCasterBufferBytes(
          caster,
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: _blankSnapshot(sessionId, 1)),
          ),
        );
        await pumpEventQueue();
        check(v11Received).length.equals(1);
        check(v10Received).length.equals(1);

        v11Received.clear();
        v10Received.clear();
        casterControl.clear();

        final rgb24 = Uint8List.fromList(const <int>[10, 20, 30]);
        final rawRgb24Chunk = BufferFrameCodec.encode(
          KittyImageChunkFrame(
            sessionId: sessionId,
            imageId: 88,
            version: 1,
            pixelWidth: 1,
            pixelHeight: 1,
            gridCols: 1,
            gridRows: 1,
            format: 24,
            encoding: .raw,
            totalDecodedBytes: rgb24.length,
            totalWireBytes: rgb24.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: rgb24,
          ),
        );
        check(
          registry.forwardCasterKittyChunkBytes(caster, rawRgb24Chunk),
        ).isTrue;
        await pumpEventQueue();

        check(v11Received).length.equals(1);
        check(identical(v11Received.single, rawRgb24Chunk)).isTrue;
        check(v10Received).length.equals(1);
        check(
          v10Received.single[0],
        ).equals(BufferFrameCodec.legacyProtocolVersion);
        final decodedLegacyChunk =
            BufferFrameCodec.decode(
                  v10Received.single,
                  expectedProtocolVersion:
                      BufferFrameCodec.legacyProtocolVersion,
                )
                as KittyImageChunkFrame;
        check(decodedLegacyChunk.format).equals(24);
        check(casterControl.whereType<RequestKeyframeFrame>()).isEmpty;

        // Follow-up text delta reaches both v12 and legacy v11 subscribers.
        v11Received.clear();
        v10Received.clear();
        registry.forwardCasterBufferBytes(
          caster,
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
                runs: const <CellRun>[],
              ),
            ),
          ),
        );
        await pumpEventQueue();
        check(v11Received).length.equals(1);
        check(v10Received).length.equals(1);

        // Subsequent snapshot reaches both cleanly as well.
        v10Received.clear();
        registry.forwardCasterBufferBytes(
          caster,
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: _blankSnapshot(sessionId, 3)),
          ),
        );
        await pumpEventQueue();
        check(v10Received).length.equals(1);
      },
    );

    test(
      'corrupt v11 snapshot or delta in mixed session throws before mutating session state',
      () async {
        const sessionId = SessionId('corrupt-mixed-guard');
        final casterOut = StreamController<Uint8List>.broadcast();
        final v11Out = StreamController<Uint8List>.broadcast();
        final v10Out = StreamController<Uint8List>.broadcast();
        final v11Received = <Uint8List>[];
        final v10Received = <Uint8List>[];
        addTearDown(() async {
          await registry.close();
          await casterOut.close();
          await v11Out.close();
          await v10Out.close();
        });
        addTearDown(v11Out.stream.listen(v11Received.add).cancel);
        addTearDown(v10Out.stream.listen(v10Received.add).cancel);

        final caster = registry.registerCasterPeer(sink: casterOut.sink);
        registry.registerSession(
          caster,
          const RegisterSessionFrame(
            sessionId: sessionId,
            title: 'corrupt-guard',
            cols: 4,
            rows: 2,
          ),
        );
        final v11Client = registry.registerClientPeer(sink: v11Out.sink);
        final v10Client = registry.registerClientPeer(
          sink: v10Out.sink,
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        registry.subscribeClient(
          v11Client,
          const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
        );
        registry.subscribeClient(
          v10Client,
          const SubscribeSessionFrame(sessionId: sessionId, cols: 4, rows: 2),
        );
        await pumpEventQueue();

        registry.forwardCasterBufferBytes(
          caster,
          BufferFrameCodec.encode(
            BufferSnapshotFrame(snapshot: _blankSnapshot(sessionId, 1)),
          ),
        );
        await pumpEventQueue();
        v11Received.clear();
        v10Received.clear();

        final largeRgba = Uint8List.fromList(
          List<int>.generate(1024, (i) => (i * 17) & 0xFF),
        );
        final validBigSnap = BufferFrameCodec.encode(
          BufferSnapshotFrame(
            snapshot: BufferSnapshot.fromBuffer(
              sessionId: sessionId,
              seq: 50,
              buffer: Buffer.blank(99, 77),
              cursor: CursorState.origin,
              modes: TerminalModes.defaults,
              kittyImages: <KittyImagePayload>[
                KittyImagePayload(
                  imageId: 901,
                  pixelWidth: 16,
                  pixelHeight: 16,
                  gridCols: 4,
                  gridRows: 2,
                  format: 32,
                  bytes: largeRgba,
                ),
              ],
            ),
          ),
        );
        // Corrupt the compression flag byte right after the snapshot header:
        // ver(1)+tag(1)+sidLen(2)+sid(19)+seq(8)+cols(2)+rows(2)+cursorModes(7)+scrollback(20)+wrapped((77+7)~/8=10) = 72.
        final snapCompFlagOffset =
            2 + 2 + sessionId.value.length + 8 + 4 + 7 + 20 + ((77 + 7) ~/ 8);
        final corruptSnap = Uint8List.fromList(validBigSnap)
          ..[snapCompFlagOffset] = 0xFF;
        check(
          () => registry.forwardCasterBufferBytes(caster, corruptSnap),
        ).throws<FormatException>();

        final sessionAfterCorruptSnap = registry.sessions.single;
        check(sessionAfterCorruptSnap.cols).equals(4);
        check(sessionAfterCorruptSnap.rows).equals(2);
        await pumpEventQueue();
        check(v11Received).isEmpty;
        check(v10Received).isEmpty;

        final validBigDelta = BufferFrameCodec.encode(
          BufferDeltaFrame(
            delta: BufferDelta(
              sessionId: sessionId,
              seq: 51,
              baseSeq: 1,
              cols: 4,
              rows: 2,
              cursor: CursorState.origin,
              modes: TerminalModes.defaults,
              runs: const <CellRun>[],
              kittyUpserts: <KittyImagePayload>[
                KittyImagePayload(
                  imageId: 902,
                  pixelWidth: 16,
                  pixelHeight: 16,
                  gridCols: 4,
                  gridRows: 2,
                  format: 32,
                  bytes: largeRgba,
                ),
              ],
            ),
          ),
        );
        final deltaCompFlagOffset =
            2 +
            2 +
            sessionId.value.length +
            8 +
            8 +
            4 +
            7 +
            20 +
            ((2 + 7) ~/ 8);
        final corruptDelta = Uint8List.fromList(validBigDelta)
          ..[deltaCompFlagOffset] = 0xFF;
        check(
          () => registry.forwardCasterBufferBytes(caster, corruptDelta),
        ).throws<FormatException>();

        await pumpEventQueue();
        check(v11Received).isEmpty;
        check(v10Received).isEmpty;

        // Subsequent valid delta from seq=1 succeeds and reaches both peers.
        check(
          registry.forwardCasterBufferBytes(
            caster,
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
                  runs: const <CellRun>[],
                ),
              ),
            ),
          ),
        ).isTrue;
        await pumpEventQueue();
        check(v11Received).length.equals(1);
        check(v10Received).length.equals(1);
      },
    );
  });
}
