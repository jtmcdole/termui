import 'dart:async';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart';
import 'package:termui_cast_client_core/src/session_slot.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:test/test.dart';

BufferSnapshot _makeSnapshot({
  required SessionId sessionId,
  required int seq,
  int cols = 8,
  int rows = 4,
  bool altScreen = false,
  List<KittyImagePayload>? kittyImages,
}) => BufferSnapshot.fromBuffer(
  sessionId: sessionId,
  seq: seq,
  buffer: Buffer.blank(cols, rows),
  cursor: const CursorState(x: 0, y: 0),
  modes: TerminalModes(altScreen: altScreen),
  kittyImages: kittyImages,
);

BufferDelta _makeDelta({
  required SessionId sessionId,
  required int seq,
  int cols = 8,
  int rows = 4,
  bool altScreen = false,
  bool clearKittyImages = false,
  List<int>? kittyRemovals,
  List<KittyImagePayload>? kittyUpserts,
}) => BufferDelta(
  sessionId: sessionId,
  baseSeq: seq - 1,
  seq: seq,
  cols: cols,
  rows: rows,
  cursor: const CursorState(x: 0, y: 0),
  modes: TerminalModes(altScreen: altScreen),
  runs: const [],
  clearKittyImages: clearKittyImages,
  kittyRemovals: kittyRemovals,
  kittyUpserts: kittyUpserts,
);

Uint8List _rgbaBytes(int width, int height, int seed) => Uint8List.fromList(
  List<int>.generate(width * height * 4, (i) => (i * 13 + seed) & 0xFF),
);

final class _FakeServerTransportHarness {
  final StreamController<Uint8List> toClient = StreamController<Uint8List>();
  final StreamController<Uint8List> fromClient = StreamController<Uint8List>();
  final List<CastMessage> received = <CastMessage>[];
  late final StreamSubscription<Uint8List> _sub;

  _FakeServerTransportHarness() {
    _sub = fromClient.stream.listen((raw) {
      received.add(BufferFrameCodec.decode(raw));
    });
  }

  Future<StreamChannel<Uint8List>> openChannel() async =>
      StreamChannel<Uint8List>(toClient.stream, fromClient.sink);

  void send(CastMessage message) {
    toClient.add(BufferFrameCodec.encode(message));
  }

  Future<void> close() async {
    await _sub.cancel();
    await toClient.close();
    await fromClient.close();
  }
}

Future<
  ({
    _FakeServerTransportHarness server,
    CastClientRepository repo,
    RemoteTerminalPort port,
    int Function() visualChanges,
  })
>
_openConnectedPort(SessionId sessionId) async {
  final server = _FakeServerTransportHarness();
  final transport = WsClientTransport(channelFactory: server.openChannel);
  final repo = CastClientRepository(
    transport: transport,
    enableReconnect: false,
  );
  await repo.connect();
  server.send(const AuthAcceptedFrame(role: .client));
  await Future<void>.delayed(Duration.zero);

  final port = repo.openTerminalPort(sessionId);
  var changes = 0;
  port.addListener(() => changes += 1);
  return (server: server, repo: repo, port: port, visualChanges: () => changes);
}

void main() {
  group('Remote Kitty state sync (0x1E) and activeAltScreen', () {
    test(
      'ignores 0x1E frames while awaitingKeyframe and assembles single-chunk raw and multi-chunk deflateRaw animation frames once synchronized',
      () async {
        const sessionId = SessionId('kitty-anim-assembly');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        final rootRgba = _rgbaBytes(4, 4, 1);
        final frame2Rgba = _rgbaBytes(4, 4, 2);
        final frame3Rgba = _rgbaBytes(4, 4, 3);

        // Ignored while awaitingKeyframe.
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 10,
              frameNumber: 2,
              gapMs: 50,
              pixelWidth: 4,
              pixelHeight: 4,
              gridCols: 2,
              gridRows: 1,
              totalDecodedBytes: frame2Rgba.length,
              totalWireBytes: frame2Rgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: frame2Rgba,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.lookupAnimation(10)).isNull();

        // Synchronize with root image 10.
        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(
              sessionId: sessionId,
              seq: 1,
              kittyImages: [
                KittyImagePayload(
                  imageId: 10,
                  pixelWidth: 4,
                  pixelHeight: 4,
                  gridCols: 2,
                  gridRows: 1,
                  bytes: rootRgba,
                ),
              ],
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // 1. Single-chunk raw frame 2.
        final revBeforeRaw = env.port.fullSyncRevision;
        final changesBeforeRaw = env.visualChanges();
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 10,
              frameNumber: 2,
              gapMs: 55,
              version: 2,
              pixelWidth: 4,
              pixelHeight: 4,
              gridCols: 2,
              gridRows: 1,
              totalDecodedBytes: frame2Rgba.length,
              totalWireBytes: frame2Rgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: frame2Rgba,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        final animAfterRaw = env.port.slot.kittyRegistry.lookupAnimation(10);
        check(animAfterRaw).isNotNull();
        check(animAfterRaw!.frames.length).equals(2);
        check(animAfterRaw.frames[0].frameNumber).equals(1);
        check(animAfterRaw.frames[1].frameNumber).equals(2);
        check(animAfterRaw.frames[1].gapMs).equals(55);
        check(
          animAfterRaw.frames[1].imageData.rgbaPixels,
        ).deepEquals(frame2Rgba);
        check(env.port.fullSyncRevision).isGreaterThan(revBeforeRaw);
        check(env.visualChanges()).isGreaterThan(changesBeforeRaw);

        // 2. Multi-chunk deflateRaw frame 3.
        final deflated3 = BufferFrameCodec.compressKittyBytes(frame3Rgba);
        final split = deflated3.length ~/ 2;
        final revBeforeDeflate = env.port.fullSyncRevision;
        final changesBeforeDeflate = env.visualChanges();
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 10,
              frameNumber: 3,
              gapMs: 75,
              version: 3,
              pixelWidth: 4,
              pixelHeight: 4,
              gridCols: 2,
              gridRows: 1,
              encoding: .deflateRaw,
              totalDecodedBytes: frame3Rgba.length,
              totalWireBytes: deflated3.length,
              chunkIndex: 0,
              chunkCount: 2,
              data: Uint8List.sublistView(deflated3, 0, split),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        // Incomplete assembly has not registered frame 3 yet.
        check(animAfterRaw.frames.length).equals(2);

        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 10,
              frameNumber: 3,
              gapMs: 75,
              version: 3,
              pixelWidth: 4,
              pixelHeight: 4,
              gridCols: 2,
              gridRows: 1,
              encoding: .deflateRaw,
              totalDecodedBytes: frame3Rgba.length,
              totalWireBytes: deflated3.length,
              chunkIndex: 1,
              chunkCount: 2,
              data: Uint8List.sublistView(deflated3, split),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(animAfterRaw.frames.length).equals(3);
        check(animAfterRaw.frames[2].frameNumber).equals(3);
        check(animAfterRaw.frames[2].gapMs).equals(75);
        check(
          animAfterRaw.frames[2].imageData.rgbaPixels,
        ).deepEquals(frame3Rgba);
        check(env.port.fullSyncRevision).isGreaterThan(revBeforeDeflate);
        check(env.visualChanges()).isGreaterThan(changesBeforeDeflate);
      },
    );

    test(
      'skips duplicate animation frame pixel re-upload and applies in-place gapMs timing updates',
      () async {
        const sessionId = SessionId('kitty-anim-dedup');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        final rootRgba = _rgbaBytes(2, 2, 10);
        final frame2Rgba = _rgbaBytes(2, 2, 20);
        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(
              sessionId: sessionId,
              seq: 1,
              kittyImages: [
                KittyImagePayload(
                  imageId: 20,
                  pixelWidth: 2,
                  pixelHeight: 2,
                  gridCols: 1,
                  gridRows: 1,
                  bytes: rootRgba,
                ),
              ],
            ),
          ),
        );
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 20,
              frameNumber: 2,
              gapMs: 40,
              version: 7,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: frame2Rgba.length,
              totalWireBytes: frame2Rgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: frame2Rgba,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final anim = env.port.slot.kittyRegistry.lookupAnimation(20)!;
        final initialImageData = anim.frames[1].imageData;

        // Exact duplicate frame is a no-op (keeps texture warm, no visual change).
        final revBeforeDup = env.port.fullSyncRevision;
        final changesBeforeDup = env.visualChanges();
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 20,
              frameNumber: 2,
              gapMs: 40,
              version: 7,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: frame2Rgba.length,
              totalWireBytes: frame2Rgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: frame2Rgba,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(identical(anim.frames[1].imageData, initialImageData)).isTrue();
        check(env.port.fullSyncRevision).equals(revBeforeDup);
        check(env.visualChanges()).equals(changesBeforeDup);

        // Matching pixel metadata with updated gapMs updates timing in place without re-uploading pixels.
        final revBeforeGap = env.port.fullSyncRevision;
        final changesBeforeGap = env.visualChanges();
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 20,
              frameNumber: 2,
              gapMs: 125,
              version: 7,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: frame2Rgba.length,
              totalWireBytes: frame2Rgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: frame2Rgba,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(identical(anim.frames[1].imageData, initialImageData)).isTrue();
        check(anim.frames[1].gapMs).equals(125);
        check(env.port.fullSyncRevision).isGreaterThan(revBeforeGap);
        check(env.visualChanges()).isGreaterThan(changesBeforeGap);
      },
    );

    test(
      'rejects corrupt animation chunks and enforces pending-assembly count and byte caps',
      () async {
        const sessionId = SessionId('kitty-anim-corrupt');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        Future<void> syncAt(int seq) async {
          env.server.send(
            BufferSnapshotFrame(
              snapshot: _makeSnapshot(sessionId: sessionId, seq: seq),
            ),
          );
          await Future<void>.delayed(Duration.zero);
          check(
            env.port.slot.state,
          ).equals(ClientSessionSyncState.synchronized);
        }

        await syncAt(1);

        // 1. Corrupt deflateRaw payload triggers corruptFrame -> awaitingKeyframe.
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 30,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              encoding: .deflateRaw,
              totalDecodedBytes: 16,
              totalWireBytes: 4,
              chunkIndex: 0,
              chunkCount: 1,
              data: Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF]),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(
          env.port.slot.state,
        ).equals(ClientSessionSyncState.awaitingKeyframe);
        check(env.port.slot.kittyRegistry.lookupAnimation(30)).isNull();

        // 2. Mismatched totalWireBytes on single-chunk frame triggers recovery.
        await syncAt(2);
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 31,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 16,
              totalWireBytes: 20,
              chunkIndex: 0,
              chunkCount: 1,
              data: Uint8List(16),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(
          env.port.slot.state,
        ).equals(ClientSessionSyncState.awaitingKeyframe);

        // 3. Invalid RGBA byte length triggers recovery.
        await syncAt(3);
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 32,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 12,
              totalWireBytes: 12,
              chunkIndex: 0,
              chunkCount: 1,
              data: Uint8List(12),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(
          env.port.slot.state,
        ).equals(ClientSessionSyncState.awaitingKeyframe);

        // 4. Out-of-order chunkIndex triggers recovery.
        await syncAt(4);
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 33,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 16,
              totalWireBytes: 16,
              chunkIndex: 0,
              chunkCount: 3,
              data: Uint8List(6),
            ),
          ),
        );
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 33,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 16,
              totalWireBytes: 16,
              chunkIndex: 2,
              chunkCount: 3,
              data: Uint8List(5),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(
          env.port.slot.state,
        ).equals(ClientSessionSyncState.awaitingKeyframe);

        // 5. Eviction cap: opening > maxPendingKittyAssemblies evicts oldest (frame 2 of image 100).
        await syncAt(5);
        final chunk16 = _rgbaBytes(2, 2, 99);
        for (var i = 0; i <= SessionSlot.maxPendingKittyAssemblies; i++) {
          env.port.slot.ingestKittyStateFrame(
            KittyStateFrame(
              sessionId: sessionId,
              payload: CastKittyAnimationFrameChunk(
                imageId: 100 + i,
                frameNumber: 2,
                pixelWidth: 2,
                pixelHeight: 2,
                gridCols: 1,
                gridRows: 1,
                totalDecodedBytes: 16,
                totalWireBytes: 16,
                chunkIndex: 0,
                chunkCount: 2,
                data: Uint8List.sublistView(chunk16, 0, 8),
              ),
            ),
          );
        }
        // Newest assembly (100 + maxPendingKittyAssemblies) still completes cleanly.
        final newestId = 100 + SessionSlot.maxPendingKittyAssemblies;
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: newestId,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 16,
              totalWireBytes: 16,
              chunkIndex: 1,
              chunkCount: 2,
              data: Uint8List.sublistView(chunk16, 8),
            ),
          ),
        );
        check(
          env.port.slot.kittyRegistry.lookupAnimation(newestId),
        ).isNotNull();

        // Oldest assembly (100) was evicted, so its continuation chunk triggers recovery.
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 100,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 16,
              totalWireBytes: 16,
              chunkIndex: 1,
              chunkCount: 2,
              data: Uint8List.sublistView(chunk16, 8),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(
          env.port.slot.state,
        ).equals(ClientSessionSyncState.awaitingKeyframe);

        // 6. Byte cap: three 12 MiB pending assemblies exceed maxPendingKittyAssemblyBytes (32 MiB)
        // and evict the oldest pending assembly (image 200).
        await syncAt(6);
        const twelveMiB = 12 * 1024 * 1024;
        const tailBytes = 8192;
        const totalAnimBytes = twelveMiB + tailBytes; // 2048 * 1537 * 4
        final bigPool = Uint8List(20 * 1024 * 1024);
        final chunk12MiB = Uint8List.sublistView(bigPool, 0, twelveMiB);
        final chunkTail = Uint8List(tailBytes);
        for (var i = 0; i < 3; i++) {
          env.port.slot.ingestKittyStateFrame(
            KittyStateFrame(
              sessionId: sessionId,
              payload: CastKittyAnimationFrameChunk(
                imageId: 200 + i,
                frameNumber: 2,
                pixelWidth: 2048,
                pixelHeight: 1537,
                gridCols: 1,
                gridRows: 1,
                totalDecodedBytes: totalAnimBytes,
                totalWireBytes: totalAnimBytes,
                chunkIndex: 0,
                chunkCount: 2,
                data: chunk12MiB,
              ),
            ),
          );
        }
        // Newest assembly (202) completes cleanly.
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 202,
              frameNumber: 2,
              pixelWidth: 2048,
              pixelHeight: 1537,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: totalAnimBytes,
              totalWireBytes: totalAnimBytes,
              chunkIndex: 1,
              chunkCount: 2,
              data: chunkTail,
            ),
          ),
        );
        check(env.port.slot.kittyRegistry.lookupAnimation(202)).isNotNull();

        // Oldest assembly (200) was byte-evicted, so its continuation chunk triggers recovery.
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 200,
              frameNumber: 2,
              pixelWidth: 2048,
              pixelHeight: 1537,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: totalAnimBytes,
              totalWireBytes: totalAnimBytes,
              chunkIndex: 1,
              chunkCount: 2,
              data: chunkTail,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(
          env.port.slot.state,
        ).equals(ClientSessionSyncState.awaitingKeyframe);

        // 7. Single assembly exceeding maxPendingKittyAssemblyBytes on append triggers recovery.
        await syncAt(7);
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 210,
              frameNumber: 2,
              pixelWidth: 4096,
              pixelHeight: 2560,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: bigPool.length * 2,
              totalWireBytes: bigPool.length * 2,
              chunkIndex: 0,
              chunkCount: 2,
              data: bigPool,
            ),
          ),
        );
        env.port.slot.ingestKittyStateFrame(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 210,
              frameNumber: 2,
              pixelWidth: 4096,
              pixelHeight: 2560,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: bigPool.length * 2,
              totalWireBytes: bigPool.length * 2,
              chunkIndex: 1,
              chunkCount: 2,
              data: bigPool,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(
          env.port.slot.state,
        ).equals(ClientSessionSyncState.awaitingKeyframe);
      },
    );

    test(
      'bounds deferred Kitty playback entries with FIFO eviction at maxDeferredKittyPlayback',
      () async {
        const sessionId = SessionId('kitty-deferred-cap');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(sessionId: sessionId, seq: 1),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        const cap = SessionSlot.maxDeferredKittyPlayback;
        for (var i = 0; i < cap; i++) {
          env.port.slot.ingestKittyStateFrame(
            KittyStateFrame(
              sessionId: sessionId,
              payload: CastKittyAnimationPlayback(
                imageId: 300 + i,
                playback: .running,
                loopCount: 2,
                currentFrameNumber: 1,
                frame1GapMs: 95,
              ),
            ),
          );
        }

        // Refresh image 300 so image 301 becomes oldest, then insert one more beyond cap.
        env.port.slot.ingestKittyStateFrame(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 300,
              playback: .running,
              loopCount: 3,
              currentFrameNumber: 1,
              frame1GapMs: 105,
            ),
          ),
        );
        env.port.slot.ingestKittyStateFrame(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 300 + cap,
              playback: .running,
              loopCount: 4,
              currentFrameNumber: 1,
              frame1GapMs: 115,
            ),
          ),
        );

        final rootRgba = _rgbaBytes(2, 2, 33);
        void sendRoot(int imageId) {
          env.port.slot.ingestKittyImageChunk(
            KittyImageChunkFrame(
              sessionId: sessionId,
              imageId: imageId,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: rootRgba.length,
              totalWireBytes: rootRgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: rootRgba,
            ),
          );
        }

        // Image 301 was oldest and evicted -> root image has no deferred animation playback.
        sendRoot(301);
        check(env.port.slot.kittyRegistry.lookupAnimation(301)).isNull();

        // Refreshed image 300 and newest image (300 + cap) retained their deferred playback.
        sendRoot(300);
        final anim300 = env.port.slot.kittyRegistry.lookupAnimation(300);
        check(anim300).isNotNull();
        check(anim300!.playback).equals(KittyAnimationPlayback.running);
        check(anim300.loopCount).equals(3);
        check(anim300.frames[0].gapMs).equals(105);

        sendRoot(300 + cap);
        final animNewest = env.port.slot.kittyRegistry.lookupAnimation(
          300 + cap,
        );
        check(animNewest).isNotNull();
        check(animNewest!.playback).equals(KittyAnimationPlayback.running);
        check(animNewest.loopCount).equals(4);
        check(animNewest.frames[0].gapMs).equals(115);
      },
    );

    test(
      'applies CastKittyAnimationPlayback, fires onVisualChange, and preserves running playback on isReplay',
      () async {
        const sessionId = SessionId('kitty-anim-playback');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        final rootRgba = _rgbaBytes(2, 2, 1);
        final frame2Rgba = _rgbaBytes(2, 2, 2);
        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(
              sessionId: sessionId,
              seq: 1,
              kittyImages: [
                KittyImagePayload(
                  imageId: 40,
                  pixelWidth: 2,
                  pixelHeight: 2,
                  gridCols: 1,
                  gridRows: 1,
                  bytes: rootRgba,
                ),
              ],
            ),
          ),
        );
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 40,
              frameNumber: 2,
              gapMs: 60,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: frame2Rgba.length,
              totalWireBytes: frame2Rgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: frame2Rgba,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Start playback with frame1GapMs override.
        final revBeforePlay = env.port.fullSyncRevision;
        final changesBeforePlay = env.visualChanges();
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 40,
              playback: .running,
              loopCount: 3,
              currentFrameNumber: 1,
              frame1GapMs: 50,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final anim = env.port.slot.kittyRegistry.lookupAnimation(40)!;
        check(anim.playback).equals(KittyAnimationPlayback.running);
        check(anim.loopCount).equals(3);
        check(anim.currentFrameNumber).equals(1);
        check(anim.frames[0].gapMs).equals(50);
        check(env.port.fullSyncRevision).isGreaterThan(revBeforePlay);
        check(env.visualChanges()).isGreaterThan(changesBeforePlay);

        // Advance animation locally so currentFrameIndex == 1 and lastStepMs is non-null.
        env.port.slot.kittyRegistry.advanceAnimations(1000);
        env.port.slot.kittyRegistry.advanceAnimations(1060);
        check(anim.currentFrameIndex).equals(1);
        final savedLastStepMs = anim.lastStepMs;
        check(savedLastStepMs).isNotNull();

        // Replay with identical playback + loopCount + unchanged frame1GapMs is a non-disruptive no-op.
        final revBeforeReplay = env.port.fullSyncRevision;
        final changesBeforeReplay = env.visualChanges();
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 40,
              playback: .running,
              loopCount: 3,
              currentFrameNumber: 1,
              frame1GapMs: 50,
              isReplay: true,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(anim.currentFrameIndex).equals(1);
        check(anim.lastStepMs).equals(savedLastStepMs);
        check(env.port.fullSyncRevision).equals(revBeforeReplay);
        check(env.visualChanges()).equals(changesBeforeReplay);

        // Replay with updated frame1GapMs updates gapMs only without resetting index/lastStepMs.
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 40,
              playback: .running,
              loopCount: 3,
              currentFrameNumber: 1,
              frame1GapMs: 90,
              isReplay: true,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(anim.currentFrameIndex).equals(1);
        check(anim.lastStepMs).equals(savedLastStepMs);
        check(anim.frames[0].gapMs).equals(90);
        check(env.port.fullSyncRevision).isGreaterThan(revBeforeReplay);
        check(env.visualChanges()).isGreaterThan(changesBeforeReplay);

        // Replay with changed playback mode (stopped) DOES apply.
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 40,
              playback: .stopped,
              loopCount: 3,
              currentFrameNumber: 1,
              isReplay: true,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(anim.playback).equals(KittyAnimationPlayback.stopped);
        check(anim.currentFrameNumber).equals(1);
      },
    );

    test(
      'handles out-of-order 0x1E before 0x1B root seeding while preserving frame1GapMs and currentFrameNumber',
      () async {
        const sessionId = SessionId('kitty-ooo-seed');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(sessionId: sessionId, seq: 1),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final rootRgba = _rgbaBytes(2, 2, 11);
        final frame2Rgba = _rgbaBytes(2, 2, 22);

        // Case A: frame 2 + playback (frame1GapMs=120, currentFrameNumber=1) arrive BEFORE 0x1B root.
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 50,
              frameNumber: 2,
              gapMs: 80,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: frame2Rgba.length,
              totalWireBytes: frame2Rgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: frame2Rgba,
            ),
          ),
        );
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 50,
              playback: .running,
              loopCount: 2,
              currentFrameNumber: 1,
              frame1GapMs: 120,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        final animBeforeRoot = env.port.slot.kittyRegistry.lookupAnimation(50)!;
        check(animBeforeRoot.indexOfFrame(1)).equals(-1);

        // Now 0x1B root arrives.
        env.server.send(
          KittyImageChunkFrame(
            sessionId: sessionId,
            imageId: 50,
            pixelWidth: 2,
            pixelHeight: 2,
            gridCols: 1,
            gridRows: 1,
            totalDecodedBytes: rootRgba.length,
            totalWireBytes: rootRgba.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: rootRgba,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        final animAfterRoot = env.port.slot.kittyRegistry.lookupAnimation(50)!;
        check(animAfterRoot.frames.length).equals(2);
        check(animAfterRoot.frames[0].frameNumber).equals(1);
        check(animAfterRoot.frames[0].gapMs).equals(120);
        check(
          animAfterRoot.frames[0].imageData.rgbaPixels,
        ).deepEquals(rootRgba);
        check(animAfterRoot.currentFrameNumber).equals(1);
        check(animAfterRoot.playback).equals(KittyAnimationPlayback.running);
        check(animAfterRoot.loopCount).equals(2);

        // Case B: frame 2 alone arrives BEFORE 0x1B root -> frame 1 seeded as active frame (not shifted to frame 2).
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 51,
              frameNumber: 2,
              gapMs: 60,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: frame2Rgba.length,
              totalWireBytes: frame2Rgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: frame2Rgba,
            ),
          ),
        );
        env.server.send(
          KittyImageChunkFrame(
            sessionId: sessionId,
            imageId: 51,
            pixelWidth: 2,
            pixelHeight: 2,
            gridCols: 1,
            gridRows: 1,
            totalDecodedBytes: rootRgba.length,
            totalWireBytes: rootRgba.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: rootRgba,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        final anim51 = env.port.slot.kittyRegistry.lookupAnimation(51)!;
        check(anim51.frames.length).equals(2);
        check(anim51.currentFrameNumber).equals(1);

        // Case C: playback arrives before ANY frame or 0x1B root, then 0x1B root arrives.
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 52,
              playback: .running,
              loopCount: 4,
              currentFrameNumber: 1,
              frame1GapMs: 70,
            ),
          ),
        );
        env.server.send(
          KittyImageChunkFrame(
            sessionId: sessionId,
            imageId: 52,
            pixelWidth: 2,
            pixelHeight: 2,
            gridCols: 1,
            gridRows: 1,
            totalDecodedBytes: rootRgba.length,
            totalWireBytes: rootRgba.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: rootRgba,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        final anim52 = env.port.slot.kittyRegistry.lookupAnimation(52)!;
        check(anim52.playback).equals(KittyAnimationPlayback.running);
        check(anim52.loopCount).equals(4);
        check(anim52.frames[0].gapMs).equals(70);
      },
    );

    test(
      'preserves deferred frame1GapMs on follow-up playback, applies deferred playback for 0x1E frame 1, and reconciles delta kittyUpserts',
      () async {
        const sessionId = SessionId('kitty-ooo-merge-and-reconcile');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(sessionId: sessionId, seq: 1),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final rootRgba = _rgbaBytes(2, 2, 41);
        final frame2Rgba = _rgbaBytes(2, 2, 42);

        // 1. Follow-up playback omitting frame1GapMs before any animation or root exists (!applied path).
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 53,
              playback: .loading,
              loopCount: 1,
              currentFrameNumber: 1,
              frame1GapMs: 135,
            ),
          ),
        );
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 53,
              playback: .running,
              loopCount: 3,
              currentFrameNumber: 1,
            ),
          ),
        );
        env.server.send(
          KittyImageChunkFrame(
            sessionId: sessionId,
            imageId: 53,
            pixelWidth: 2,
            pixelHeight: 2,
            gridCols: 1,
            gridRows: 1,
            totalDecodedBytes: rootRgba.length,
            totalWireBytes: rootRgba.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: rootRgba,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        final anim53 = env.port.slot.kittyRegistry.lookupAnimation(53)!;
        check(anim53.playback).equals(KittyAnimationPlayback.running);
        check(anim53.loopCount).equals(3);
        check(anim53.frames[0].gapMs).equals(135);

        // 2. Follow-up playback omitting frame1GapMs when frame 2 exists without frame 1 (applied path).
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 54,
              frameNumber: 2,
              gapMs: 60,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: frame2Rgba.length,
              totalWireBytes: frame2Rgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: frame2Rgba,
            ),
          ),
        );
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 54,
              playback: .loading,
              loopCount: 1,
              currentFrameNumber: 2,
              frame1GapMs: 145,
            ),
          ),
        );
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 54,
              playback: .running,
              loopCount: 2,
              currentFrameNumber: 1,
            ),
          ),
        );
        env.server.send(
          KittyImageChunkFrame(
            sessionId: sessionId,
            imageId: 54,
            pixelWidth: 2,
            pixelHeight: 2,
            gridCols: 1,
            gridRows: 1,
            totalDecodedBytes: rootRgba.length,
            totalWireBytes: rootRgba.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: rootRgba,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        final anim54 = env.port.slot.kittyRegistry.lookupAnimation(54)!;
        check(anim54.playback).equals(KittyAnimationPlayback.running);
        check(anim54.loopCount).equals(2);
        check(anim54.currentFrameNumber).equals(1);
        check(anim54.frames[0].gapMs).equals(145);

        // 3. _applyDeferredPlaybackForFrame1 when frame 1 arrives directly via 0x1E chunk.
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 55,
              playback: .running,
              loopCount: 5,
              currentFrameNumber: 1,
              frame1GapMs: 160,
            ),
          ),
        );
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 55,
              frameNumber: 1,
              gapMs: 0,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: rootRgba.length,
              totalWireBytes: rootRgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: rootRgba,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        final anim55 = env.port.slot.kittyRegistry.lookupAnimation(55)!;
        check(anim55.playback).equals(KittyAnimationPlayback.running);
        check(anim55.loopCount).equals(5);
        check(anim55.currentFrameNumber).equals(1);
        check(anim55.frames[0].gapMs).equals(160);

        // 4. delta.kittyUpserts reconciles pending frame 2 + deferred playback with root image.
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 56,
              frameNumber: 2,
              gapMs: 85,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: frame2Rgba.length,
              totalWireBytes: frame2Rgba.length,
              chunkIndex: 0,
              chunkCount: 1,
              data: frame2Rgba,
            ),
          ),
        );
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 56,
              playback: .running,
              loopCount: 3,
              currentFrameNumber: 1,
              frame1GapMs: 175,
            ),
          ),
        );
        // Replay playback before root arrives updates deferred frame1GapMs while preserving currentFrameNumber.
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 56,
              playback: .running,
              loopCount: 3,
              currentFrameNumber: 2,
              frame1GapMs: 185,
              isReplay: true,
            ),
          ),
        );
        env.server.send(
          BufferDeltaFrame(
            delta: _makeDelta(
              sessionId: sessionId,
              seq: 2,
              kittyUpserts: [
                KittyImagePayload(
                  imageId: 56,
                  pixelWidth: 2,
                  pixelHeight: 2,
                  gridCols: 1,
                  gridRows: 1,
                  bytes: rootRgba,
                ),
              ],
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        final anim56 = env.port.slot.kittyRegistry.lookupAnimation(56)!;
        check(anim56.frames.length).equals(2);
        check(anim56.frames[0].frameNumber).equals(1);
        check(anim56.frames[0].gapMs).equals(185);
        check(anim56.frames[0].imageData.rgbaPixels).deepEquals(rootRgba);
        check(anim56.playback).equals(KittyAnimationPlayback.running);
        check(anim56.loopCount).equals(3);
        check(anim56.currentFrameNumber).equals(1);
      },
    );

    test(
      'handles CastKittyAnimationClear for single image and all images and fires onVisualChange only when state changed',
      () async {
        const sessionId = SessionId('kitty-anim-clear');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        final rgba = _rgbaBytes(2, 2, 5);
        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(
              sessionId: sessionId,
              seq: 1,
              kittyImages: [
                KittyImagePayload(
                  imageId: 60,
                  pixelWidth: 2,
                  pixelHeight: 2,
                  gridCols: 1,
                  gridRows: 1,
                  bytes: rgba,
                ),
                KittyImagePayload(
                  imageId: 61,
                  pixelWidth: 2,
                  pixelHeight: 2,
                  gridCols: 1,
                  gridRows: 1,
                  bytes: rgba,
                ),
              ],
            ),
          ),
        );
        for (final id in [60, 61]) {
          env.server.send(
            KittyStateFrame(
              sessionId: sessionId,
              payload: CastKittyAnimationFrameChunk(
                imageId: id,
                frameNumber: 2,
                pixelWidth: 2,
                pixelHeight: 2,
                gridCols: 1,
                gridRows: 1,
                totalDecodedBytes: rgba.length,
                totalWireBytes: rgba.length,
                chunkIndex: 0,
                chunkCount: 1,
                data: rgba,
              ),
            ),
          );
        }
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.lookupAnimation(60)).isNotNull();
        check(env.port.slot.kittyRegistry.lookupAnimation(61)).isNotNull();

        // Clear image 60 only.
        final revBefore60 = env.port.fullSyncRevision;
        final changesBefore60 = env.visualChanges();
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationClear(imageId: 60),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.lookupAnimation(60)).isNull();
        check(env.port.slot.kittyRegistry.lookupAnimation(61)).isNotNull();
        check(env.port.fullSyncRevision).isGreaterThan(revBefore60);
        check(env.visualChanges()).isGreaterThan(changesBefore60);

        // Clearing image 60 again is a no-op (no visual change).
        final changesBeforeNoop = env.visualChanges();
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationClear(imageId: 60),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.visualChanges()).equals(changesBeforeNoop);

        // Clear all animations (imageId == 0).
        final revBeforeAll = env.port.fullSyncRevision;
        final changesBeforeAll = env.visualChanges();
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationClear(imageId: 0),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.lookupAnimation(61)).isNull();
        check(env.port.fullSyncRevision).isGreaterThan(revBeforeAll);
        check(env.visualChanges()).isGreaterThan(changesBeforeAll);

        // Clearing all again when empty is a no-op.
        final changesBeforeEmpty = env.visualChanges();
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationClear(imageId: 0),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.visualChanges()).equals(changesBeforeEmpty);
      },
    );

    test(
      'handles CastKittyPlacementUpsert and CastKittyPlacementRemove (single, per-image, clearAll)',
      () async {
        const sessionId = SessionId('kitty-placements');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(sessionId: sessionId, seq: 1),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        const p1 = KittyPlacement(
          imageId: 70,
          placementId: 1,
          gridCol: 2,
          gridRow: -3,
          cols: 4,
          rows: 2,
          zIndex: -1,
          isAltScreen: false,
        );
        const p2 = KittyPlacement(
          imageId: 70,
          placementId: 2,
          gridCol: 0,
          gridRow: 1,
          cols: 2,
          rows: 2,
          parentImageId: 70,
          parentPlacementId: 1,
          relCols: -1,
          relRows: 2,
          isAltScreen: true,
        );
        const p3 = KittyPlacement(
          imageId: 71,
          placementId: 5,
          gridCol: 1,
          gridRow: 1,
          cols: 1,
          rows: 1,
        );

        final revBeforeUpsert = env.port.fullSyncRevision;
        final changesBeforeUpsert = env.visualChanges();
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementUpsert(placements: [p1, p2, p3]),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.lookupPlacement(70, 1)).equals(p1);
        check(env.port.slot.kittyRegistry.lookupPlacement(70, 2)).equals(p2);
        check(env.port.slot.kittyRegistry.lookupPlacement(71, 5)).equals(p3);
        check(env.port.fullSyncRevision).isGreaterThan(revBeforeUpsert);
        check(env.visualChanges()).isGreaterThan(changesBeforeUpsert);

        // Remove single placement (70, 1).
        final changesBeforeRemove1 = env.visualChanges();
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementRemove(
              removals: [(imageId: 70, placementId: 1)],
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.lookupPlacement(70, 1)).isNull();
        check(env.port.slot.kittyRegistry.lookupPlacement(70, 2)).equals(p2);
        check(env.visualChanges()).isGreaterThan(changesBeforeRemove1);

        // Remove all placements for image 70 (placementId: null).
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementRemove(
              removals: [(imageId: 70, placementId: null)],
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.lookupPlacement(70, 2)).isNull();
        check(env.port.slot.kittyRegistry.lookupPlacement(71, 5)).equals(p3);

        // Clear all placements.
        final changesBeforeClearAll = env.visualChanges();
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementRemove(clearAll: true),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.hasPlacements).isFalse();
        check(env.visualChanges()).isGreaterThan(changesBeforeClearAll);

        // Repeated clearAll on empty placements does not fire onVisualChange.
        final changesAfterClearAll = env.visualChanges();
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementRemove(clearAll: true),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.visualChanges()).equals(changesAfterClearAll);
      },
    );

    test(
      'clears pending animation assemblies and deferred playback on snapshot replace, delta clearKittyImages, and per-image kittyRemovals',
      () async {
        const sessionId = SessionId('kitty-anim-cleanup');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        final rgba = _rgbaBytes(2, 2, 77);
        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(sessionId: sessionId, seq: 1),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Start a 2-chunk animation assembly and deferred playback for image 80.
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 80,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 16,
              totalWireBytes: 16,
              chunkIndex: 0,
              chunkCount: 2,
              data: Uint8List.sublistView(rgba, 0, 8),
            ),
          ),
        );
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 80,
              playback: .running,
              loopCount: 2,
              currentFrameNumber: 1,
              frame1GapMs: 111,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Delta per-image removal discards image 80's pending assembly and deferred playback.
        env.server.send(
          BufferDeltaFrame(
            delta: _makeDelta(
              sessionId: sessionId,
              seq: 2,
              kittyRemovals: const [80],
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Now registering root image 80 must NOT resurrect the discarded deferred playback.
        env.server.send(
          KittyImageChunkFrame(
            sessionId: sessionId,
            imageId: 80,
            pixelWidth: 2,
            pixelHeight: 2,
            gridCols: 1,
            gridRows: 1,
            totalDecodedBytes: rgba.length,
            totalWireBytes: rgba.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: rgba,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.lookupAnimation(80)).isNull();

        // Start pending assembly for image 81, then send delta clearKittyImages: true.
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 81,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 16,
              totalWireBytes: 16,
              chunkIndex: 0,
              chunkCount: 2,
              data: Uint8List.sublistView(rgba, 0, 8),
            ),
          ),
        );
        env.server.send(
          BufferDeltaFrame(
            delta: _makeDelta(
              sessionId: sessionId,
              seq: 3,
              clearKittyImages: true,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Sending chunk 1 for image 81 now fails (pending assembly was cleared) -> awaitingKeyframe.
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 81,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 16,
              totalWireBytes: 16,
              chunkIndex: 1,
              chunkCount: 2,
              data: Uint8List.sublistView(rgba, 8),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(
          env.port.slot.state,
        ).equals(ClientSessionSyncState.awaitingKeyframe);

        // Re-sync and test replacement BufferSnapshotFrame cleanup while synchronized.
        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(sessionId: sessionId, seq: 4),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.state).equals(ClientSessionSyncState.synchronized);

        // Queue a pending 2-chunk animation assembly and deferred playback for image 82.
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 82,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 16,
              totalWireBytes: 16,
              chunkIndex: 0,
              chunkCount: 2,
              data: Uint8List.sublistView(rgba, 0, 8),
            ),
          ),
        );
        env.server.send(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 82,
              playback: .running,
              loopCount: 2,
              currentFrameNumber: 1,
              frame1GapMs: 123,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Send a replacement BufferSnapshotFrame while synchronized.
        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(sessionId: sessionId, seq: 5),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.state).equals(ClientSessionSyncState.synchronized);

        // Registering root image 82 must NOT resurrect the cleared deferred playback.
        env.server.send(
          KittyImageChunkFrame(
            sessionId: sessionId,
            imageId: 82,
            pixelWidth: 2,
            pixelHeight: 2,
            gridCols: 1,
            gridRows: 1,
            totalDecodedBytes: rgba.length,
            totalWireBytes: rgba.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: rgba,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.lookupAnimation(82)).isNull();

        // Sending chunk 1 for image 82 now fails because replacement snapshot cleared pending assemblies.
        env.server.send(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 82,
              frameNumber: 2,
              pixelWidth: 2,
              pixelHeight: 2,
              gridCols: 1,
              gridRows: 1,
              totalDecodedBytes: 16,
              totalWireBytes: 16,
              chunkIndex: 1,
              chunkCount: 2,
              data: Uint8List.sublistView(rgba, 8),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(
          env.port.slot.state,
        ).equals(ClientSessionSyncState.awaitingKeyframe);
      },
    );

    test(
      'syncs kittyRegistry.activeAltScreen across snapshots and deltas',
      () async {
        const sessionId = SessionId('kitty-alt-screen');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        // Initial snapshot with altScreen: true.
        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(
              sessionId: sessionId,
              seq: 1,
              altScreen: true,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.activeAltScreen).isTrue();

        // Delta leaving altScreen -> false.
        env.server.send(
          BufferDeltaFrame(
            delta: _makeDelta(sessionId: sessionId, seq: 2, altScreen: false),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.activeAltScreen).isFalse();

        // Delta entering altScreen -> true.
        env.server.send(
          BufferDeltaFrame(
            delta: _makeDelta(sessionId: sessionId, seq: 3, altScreen: true),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.activeAltScreen).isTrue();

        // Snapshot returning to primary screen -> false.
        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(
              sessionId: sessionId,
              seq: 4,
              altScreen: false,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(env.port.slot.kittyRegistry.activeAltScreen).isFalse();
      },
    );

    test(
      'assembles multi-chunk deflated format=24 0x1B and 0x1E frames and recovers from corrupt RGB24 byte counts on protocol v11',
      () async {
        const sessionId = SessionId('kitty-rgb24-chunk');
        final env = await _openConnectedPort(sessionId);
        addTearDown(() async {
          await env.port.dispose();
          await env.repo.dispose();
          await env.server.close();
        });

        env.server.send(
          BufferSnapshotFrame(
            snapshot: _makeSnapshot(sessionId: sessionId, seq: 1),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // 1. Multi-chunk (3 chunks) deflateRaw 0x1B format=24 image assembly.
        final rgb24 = Uint8List.fromList(
          List<int>.generate(8 * 4 * 3, (i) => (i * 17 + 11) & 0xFF),
        );
        final deflated = BufferFrameCodec.compressKittyBytes(rgb24);
        final part1 = deflated.sublist(0, 20);
        final part2 = deflated.sublist(20, 45);
        final part3 = deflated.sublist(45);
        final parts = <Uint8List>[part1, part2, part3];
        for (var idx = 0; idx < parts.length; idx++) {
          env.server.send(
            KittyImageChunkFrame(
              sessionId: sessionId,
              imageId: 404,
              pixelWidth: 8,
              pixelHeight: 4,
              gridCols: 2,
              gridRows: 1,
              format: 24,
              encoding: .deflateRaw,
              totalDecodedBytes: rgb24.length,
              totalWireBytes: deflated.length,
              chunkIndex: idx,
              chunkCount: parts.length,
              data: parts[idx],
            ),
          );
          await Future<void>.delayed(Duration.zero);
          if (idx < parts.length - 1) {
            check(env.port.slot.kittyRegistry.lookupImage(404)).isNull();
          }
        }

        check(env.port.slot.state).equals(ClientSessionSyncState.synchronized);
        final img = env.port.slot.kittyRegistry.lookupImage(404);
        check(img).isNotNull();
        check(img!.format).equals(24);
        check(img.rgbaPixels).deepEquals(rgb24);

        // 2. Multi-chunk (2 chunks) deflateRaw 0x1E CastKittyAnimationFrameChunk
        //    format=24 assembly.
        final animRgb24 = Uint8List.fromList(
          List<int>.generate(8 * 4 * 3, (i) => (255 - i * 9) & 0xFF),
        );
        final animDeflated = BufferFrameCodec.compressKittyBytes(animRgb24);
        final animSplit = animDeflated.length ~/ 2;
        final animParts = <Uint8List>[
          animDeflated.sublist(0, animSplit),
          animDeflated.sublist(animSplit),
        ];
        for (var idx = 0; idx < animParts.length; idx++) {
          env.server.send(
            KittyStateFrame(
              sessionId: sessionId,
              payload: CastKittyAnimationFrameChunk(
                imageId: 404,
                frameNumber: 2,
                gapMs: 33,
                pixelWidth: 8,
                pixelHeight: 4,
                gridCols: 2,
                gridRows: 1,
                format: 24,
                encoding: .deflateRaw,
                totalDecodedBytes: animRgb24.length,
                totalWireBytes: animDeflated.length,
                chunkIndex: idx,
                chunkCount: animParts.length,
                data: animParts[idx],
              ),
            ),
          );
          await Future<void>.delayed(Duration.zero);
        }
        final anim = env.port.slot.kittyRegistry.lookupAnimation(404);
        check(anim).isNotNull();
        final frame2 = anim!.frames.firstWhere((f) => f.frameNumber == 2);
        check(frame2.imageData.format).equals(24);
        check(frame2.imageData.rgbaPixels).deepEquals(animRgb24);

        // 3. Deflated format=24 payload whose inflated byte count mismatches
        //    totalDecodedBytes / w*h*3 triggers corrupt-frame keyframe recovery.
        final wrongBytes = BufferFrameCodec.compressKittyBytes(
          Uint8List(8 * 4 * 3 - 1),
        );
        env.server.send(
          KittyImageChunkFrame(
            sessionId: sessionId,
            imageId: 405,
            pixelWidth: 8,
            pixelHeight: 4,
            gridCols: 2,
            gridRows: 1,
            format: 24,
            encoding: .deflateRaw,
            totalDecodedBytes: 8 * 4 * 3,
            totalWireBytes: wrongBytes.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: wrongBytes,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        check(
          env.port.slot.state,
        ).equals(ClientSessionSyncState.awaitingKeyframe);
      },
    );
  });
}
