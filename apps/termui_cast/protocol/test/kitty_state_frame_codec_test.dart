import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:termui/termui.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:test/test.dart';

Uint8List _minimalPngBytes(int width, int height) {
  final bytes = Uint8List(32);
  // PNG magic signature.
  bytes.setRange(0, 8, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  final view = ByteData.sublistView(bytes);
  // IHDR length (13) + 'IHDR' + width + height.
  view.setUint32(8, 13, .big);
  bytes.setRange(12, 16, const [0x49, 0x48, 0x44, 0x52]);
  view.setUint32(16, width, .big);
  view.setUint32(20, height, .big);
  return bytes;
}

void main() {
  const sessionId = SessionId('kitty-state-sess');
  const otherSession = SessionId('other-sess');

  group('0x1E KittyStateFrame codec & relay inspection', () {
    test(
      'round-trips all 5 CastKittyStatePayload subtypes and passes zero-copy inspectRelayKittyStateFrame',
      () {
        final rgba = Uint8List.fromList(List<int>.generate(16, (i) => i * 11));
        final png = _minimalPngBytes(4, 3);
        final payloads = <CastKittyStatePayload>[
          CastKittyAnimationFrameChunk(
            imageId: 0x80000001,
            frameNumber: 2,
            gapMs: -1,
            version: 7,
            pixelWidth: 2,
            pixelHeight: 2,
            gridCols: 1,
            gridRows: 1,
            format: 32,
            encoding: .raw,
            totalDecodedBytes: 16,
            totalWireBytes: 16,
            chunkIndex: 0,
            chunkCount: 1,
            data: rgba,
          ),
          CastKittyAnimationFrameChunk(
            imageId: 9,
            frameNumber: 1,
            gapMs: 120,
            version: 1,
            pixelWidth: 4,
            pixelHeight: 3,
            gridCols: 2,
            gridRows: 1,
            format: 100,
            encoding: .raw,
            totalDecodedBytes: png.length,
            totalWireBytes: png.length,
            chunkIndex: 0,
            chunkCount: 1,
            data: png,
          ),
          const CastKittyAnimationPlayback(
            imageId: 42,
            playback: .stopped,
            loopCount: 0,
            currentFrameNumber: 1,
          ),
          const CastKittyAnimationPlayback(
            imageId: 42,
            playback: .loading,
            loopCount: 3,
            currentFrameNumber: 4,
            frame1GapMs: -1,
            isReplay: true,
          ),
          const CastKittyAnimationPlayback(
            imageId: 42,
            playback: .running,
            loopCount: 0,
            currentFrameNumber: 2,
            frame1GapMs: 250,
            isReplay: false,
          ),
          const CastKittyAnimationClear(imageId: 0),
          const CastKittyAnimationClear(imageId: 42),
          const CastKittyPlacementUpsert(
            placements: [
              KittyPlacement(
                imageId: 10,
                placementId: 0,
                isVirtual: false,
                isAltScreen: false,
                gridCol: 70000,
                gridRow: -12,
                cols: 6,
                rows: 4,
                srcX: 2,
                srcY: 4,
                srcWidth: 32,
                srcHeight: 24,
                cellOffsetX: 3,
                cellOffsetY: 5,
                zIndex: KittyPlacement.underBackgroundZThreshold,
                parentImageId: 0,
                parentPlacementId: 0,
                relCols: 0,
                relRows: 0,
              ),
              KittyPlacement(
                imageId: 11,
                placementId: 99,
                isVirtual: true,
                isAltScreen: true,
                gridCol: -2,
                gridRow: 5,
                cols: 2,
                rows: 2,
                zIndex: -5,
                parentImageId: 10,
                parentPlacementId: 1,
                relCols: -4,
                relRows: -2,
              ),
            ],
          ),
          const CastKittyPlacementRemove(clearAll: true),
          const CastKittyPlacementRemove(
            removals: [
              (imageId: 10, placementId: null),
              (imageId: 11, placementId: 99),
            ],
          ),
        ];

        for (final payload in payloads) {
          final frame = KittyStateFrame(sessionId: sessionId, payload: payload);
          final wire = BufferFrameCodec.encode(frame);
          check(wire[0]).equals(BufferFrameCodec.protocolVersion);
          check(wire[1]).equals(0x1E);
          check(
            wire.length,
          ).isLessOrEqual(BufferFrameCodec.maxKittyStateFrameBytes);

          check(
            BufferFrameCodec.inspectRelayKittyStateFrame(
              wire,
              expectedSession: sessionId,
            ),
          ).isTrue;
          check(
            BufferFrameCodec.inspectRelayKittyStateFrame(
              wire,
              expectedSession: otherSession,
            ),
          ).isFalse;

          final decoded = BufferFrameCodec.decode(wire) as KittyStateFrame;
          check(decoded.sessionId).equals(sessionId);
          check(decoded.payload).equals(payload);
          check(decoded.payload.hashCode).equals(payload.hashCode);
        }
      },
    );

    test('round-trips multi-chunk deflateRaw animation frames', () {
      final rawPixels = Uint8List(64 * 64 * 4);
      for (var i = 0; i < rawPixels.length; i++) {
        rawPixels[i] = (i * 31) & 0xFF;
      }
      final compressed = BufferFrameCodec.compressKittyBytes(rawPixels);
      final split = compressed.length ~/ 2;
      final chunks = [
        Uint8List.sublistView(compressed, 0, split),
        Uint8List.sublistView(compressed, split),
      ];

      final reassembled = BytesBuilder(copy: false);
      for (var i = 0; i < chunks.length; i++) {
        final payload = CastKittyAnimationFrameChunk(
          imageId: 77,
          frameNumber: 3,
          gapMs: 66,
          version: 4,
          pixelWidth: 64,
          pixelHeight: 64,
          gridCols: 8,
          gridRows: 4,
          format: 32,
          encoding: .deflateRaw,
          totalDecodedBytes: rawPixels.length,
          totalWireBytes: compressed.length,
          chunkIndex: i,
          chunkCount: chunks.length,
          data: chunks[i],
        );
        final wire = BufferFrameCodec.encode(
          KittyStateFrame(sessionId: sessionId, payload: payload),
        );
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            wire,
            expectedSession: sessionId,
          ),
        ).isTrue;
        final decoded = BufferFrameCodec.decode(wire) as KittyStateFrame;
        final decodedChunk = decoded.payload as CastKittyAnimationFrameChunk;
        check(decodedChunk).equals(payload);
        reassembled.add(decodedChunk.data);
      }
      final inflated = BufferFrameCodec.inflateKittyBytes(
        reassembled.takeBytes(),
        expectedBytes: rawPixels.length,
      );
      check(inflated).deepEquals(rawPixels);
    });

    test(
      'rejects dropped v10/v9 version bytes, wrong tags, and short frames',
      () {
        final wire = BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationClear(imageId: 1),
          ),
        );

        // Both v12 and legacy v11 support 0x1E KittyStateFrame; dropped v10/v9 are rejected.
        final v11Wire = BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationClear(imageId: 1),
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v11Wire[0]).equals(11);
        check(BufferFrameCodec.decode(v11Wire)).isA<KittyStateFrame>();

        final v10Wire = Uint8List.fromList([10, ...wire.sublist(1)]);
        check(
          () => BufferFrameCodec.decode(v10Wire),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            v10Wire,
            expectedSession: sessionId,
          ),
        ).isFalse;
        final v9Wire = Uint8List.fromList([9, ...wire.sublist(1)]);
        check(
          () => BufferFrameCodec.decode(v9Wire),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            v9Wire,
            expectedSession: sessionId,
          ),
        ).isFalse;
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            wire,
            expectedSession: sessionId,
            expectedProtocolVersion: 10,
          ),
        ).isFalse;
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            Uint8List(1),
            expectedSession: sessionId,
          ),
        ).isFalse;
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            BufferFrameCodec.encode(const BellFrame(sessionId: sessionId)),
            expectedSession: sessionId,
          ),
        ).isFalse;
      },
    );

    test(
      'gates 0x1E inspection on kittyStateProtocolVersion and expectedProtocolVersion',
      () {
        check(BufferFrameCodec.kittyStateProtocolVersion).equals(10);

        final wire = BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationClear(imageId: 1),
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        final v10Wire = Uint8List.fromList([10, ...wire.sublist(1)]);
        final v9Wire = Uint8List.fromList([9, ...wire.sublist(1)]);

        // expectedProtocolVersion: null accepts supported versions >= floor.
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            wire,
            expectedSession: sessionId,
            expectedProtocolVersion: null,
          ),
        ).isTrue;
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            v10Wire,
            expectedSession: sessionId,
            expectedProtocolVersion: null,
          ),
        ).isFalse;
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            v9Wire,
            expectedSession: sessionId,
            expectedProtocolVersion: null,
          ),
        ).isFalse;

        // Explicit legacy version accepts matching v11 frames and rejects dropped versions.
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            wire,
            expectedSession: sessionId,
            expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        ).isTrue;
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            v10Wire,
            expectedSession: sessionId,
            expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        ).isFalse;

        // Explicit protocolVersion mismatch rejects v11 frame when v12 expected.
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            wire,
            expectedSession: sessionId,
            expectedProtocolVersion: BufferFrameCodec.protocolVersion,
          ),
        ).isFalse;
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            v10Wire,
            expectedSession: sessionId,
            expectedProtocolVersion: 10,
          ),
        ).isFalse;
        check(
          BufferFrameCodec.inspectRelayKittyStateFrame(
            v9Wire,
            expectedSession: sessionId,
            expectedProtocolVersion: 9,
          ),
        ).isFalse;
      },
    );

    test(
      'rejects invalid kind, trailing bytes, and oversized frames on encode, decode, and inspect',
      () {
        final clearWire = BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationClear(imageId: 5),
          ),
        );

        // Trailing byte.
        final withTrailing = Uint8List.fromList([...clearWire, 0xFF]);
        check(() => BufferFrameCodec.decode(withTrailing))
            .throws<CorruptSessionFrameException>()
            .has('sessionId', (e) => e.sessionId)
            .equals(sessionId);
        check(
          () => BufferFrameCodec.inspectRelayKittyStateFrame(
            withTrailing,
            expectedSession: sessionId,
          ),
        ).throws<CorruptSessionFrameException>();

        // Unknown kind byte (5).
        final badKind = Uint8List.fromList(clearWire);
        badKind[clearWire.length - 5] = 5;
        check(
          () => BufferFrameCodec.decode(badKind),
        ).throws<CorruptSessionFrameException>();
        check(
          () => BufferFrameCodec.inspectRelayKittyStateFrame(
            badKind,
            expectedSession: sessionId,
          ),
        ).throws<CorruptSessionFrameException>();

        // Oversized raw frame on decode and inspect.
        final oversized = Uint8List(
          BufferFrameCodec.maxKittyStateFrameBytes + 1,
        );
        oversized[0] = BufferFrameCodec.protocolVersion;
        oversized[1] = 0x1E;
        check(
          () => BufferFrameCodec.decode(oversized),
        ).throws<ProtocolFormatException>();
        check(
          () => BufferFrameCodec.inspectRelayKittyStateFrame(
            oversized,
            expectedSession: sessionId,
          ),
        ).throws<ProtocolFormatException>();
      },
    );

    test('validates bounds on all 5 payload subtypes', () {
      // Invalid animation frameNumber (0 and 65) and out-of-range gapMs.
      for (final badFrameNumber in [0, 65]) {
        check(
          () => BufferFrameCodec.encode(
            KittyStateFrame(
              sessionId: sessionId,
              payload: CastKittyAnimationFrameChunk(
                imageId: 1,
                frameNumber: badFrameNumber,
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
          ),
        ).throws<ProtocolFormatException>();
      }
      check(
        () => BufferFrameCodec.encode(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 1,
              frameNumber: 1,
              gapMs: 0x80000000,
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
        ),
      ).throws<ProtocolFormatException>();

      // Oversized deflateRaw RGBA32 (> 16 MiB decoded) rejected on encode, decode, and inspect.
      const oversizedDecodedBytes = 2049 * 2048 * 4;
      check(
        () => BufferFrameCodec.encode(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 1,
              frameNumber: 1,
              pixelWidth: 2049,
              pixelHeight: 2048,
              gridCols: 1,
              gridRows: 1,
              format: 32,
              encoding: .deflateRaw,
              totalDecodedBytes: oversizedDecodedBytes,
              totalWireBytes: 4,
              chunkIndex: 0,
              chunkCount: 1,
              data: Uint8List(4),
            ),
          ),
        ),
      ).throws<ProtocolFormatException>();

      final validDeflateWire = BufferFrameCodec.encode(
        KittyStateFrame(
          sessionId: sessionId,
          payload: CastKittyAnimationFrameChunk(
            imageId: 1,
            frameNumber: 1,
            pixelWidth: 1,
            pixelHeight: 1,
            gridCols: 1,
            gridRows: 1,
            format: 32,
            encoding: .deflateRaw,
            totalDecodedBytes: 4,
            totalWireBytes: 4,
            chunkIndex: 0,
            chunkCount: 1,
            data: Uint8List(4),
          ),
        ),
      );
      // From the end: data(4) + dataLen(4) + chunkCount(2) + chunkIndex(2) +
      // totalWireBytes(4) + totalDecodedBytes(4) + encoding(1) + format(1) +
      // gridRows(2) + gridCols(2) + pixelHeight(2) + pixelWidth(2) = 30 bytes.
      final oversizedDeflateWire = Uint8List.fromList(validDeflateWire);
      final deflateView = ByteData.sublistView(oversizedDeflateWire);
      final pixelWidthOffset = oversizedDeflateWire.length - 30;
      deflateView
        ..setUint16(pixelWidthOffset, 2049, .big)
        ..setUint16(pixelWidthOffset + 2, 2048, .big)
        ..setUint32(pixelWidthOffset + 10, oversizedDecodedBytes, .big);
      check(
        () => BufferFrameCodec.decode(oversizedDeflateWire),
      ).throws<CorruptSessionFrameException>();
      check(
        () => BufferFrameCodec.inspectRelayKittyStateFrame(
          oversizedDeflateWire,
          expectedSession: sessionId,
        ),
      ).throws<CorruptSessionFrameException>();

      // PNG IHDR negative tests on 0x1E animation frame chunk (encode, decode, inspect).
      check(
        () => BufferFrameCodec.encode(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 1,
              frameNumber: 1,
              pixelWidth: 4,
              pixelHeight: 3,
              gridCols: 1,
              gridRows: 1,
              format: 100,
              encoding: .raw,
              totalDecodedBytes: 32,
              totalWireBytes: 32,
              chunkIndex: 0,
              chunkCount: 1,
              data: _minimalPngBytes(5, 3),
            ),
          ),
        ),
      ).throws<ProtocolFormatException>();
      check(
        () => BufferFrameCodec.encode(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationFrameChunk(
              imageId: 1,
              frameNumber: 1,
              pixelWidth: 4,
              pixelHeight: 3,
              gridCols: 1,
              gridRows: 1,
              format: 100,
              encoding: .raw,
              totalDecodedBytes: 32,
              totalWireBytes: 32,
              chunkIndex: 0,
              chunkCount: 1,
              data: Uint8List(32),
            ),
          ),
        ),
      ).throws<ProtocolFormatException>();

      final validPngWire = BufferFrameCodec.encode(
        KittyStateFrame(
          sessionId: sessionId,
          payload: CastKittyAnimationFrameChunk(
            imageId: 1,
            frameNumber: 1,
            pixelWidth: 4,
            pixelHeight: 3,
            gridCols: 1,
            gridRows: 1,
            format: 100,
            encoding: .raw,
            totalDecodedBytes: 32,
            totalWireBytes: 32,
            chunkIndex: 0,
            chunkCount: 1,
            data: _minimalPngBytes(4, 3),
          ),
        ),
      );
      final pngDataStart = validPngWire.length - 32;
      final badPngIhdrWire = Uint8List.fromList(validPngWire);
      ByteData.sublistView(
        badPngIhdrWire,
      ).setUint32(pngDataStart + 16, 9, .big);
      check(
        () => BufferFrameCodec.decode(badPngIhdrWire),
      ).throws<CorruptSessionFrameException>();
      check(
        () => BufferFrameCodec.inspectRelayKittyStateFrame(
          badPngIhdrWire,
          expectedSession: sessionId,
        ),
      ).throws<CorruptSessionFrameException>();

      final badPngMagicWire = Uint8List.fromList(validPngWire);
      badPngMagicWire[pngDataStart] = 0x00;
      check(
        () => BufferFrameCodec.decode(badPngMagicWire),
      ).throws<CorruptSessionFrameException>();
      check(
        () => BufferFrameCodec.inspectRelayKittyStateFrame(
          badPngMagicWire,
          expectedSession: sessionId,
        ),
      ).throws<CorruptSessionFrameException>();

      // Invalid playback imageId, currentFrameNumber, flags, and mode byte.
      check(
        () => BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(imageId: 0, playback: .running),
          ),
        ),
      ).throws<ProtocolFormatException>();
      check(
        () => BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationPlayback(
              imageId: 1,
              playback: .running,
              currentFrameNumber: 65,
            ),
          ),
        ),
      ).throws<ProtocolFormatException>();

      final validPlayback = BufferFrameCodec.encode(
        const KittyStateFrame(
          sessionId: sessionId,
          payload: CastKittyAnimationPlayback(imageId: 1, playback: .running),
        ),
      );
      final badPlaybackMode = Uint8List.fromList(validPlayback);
      // Last 8 bytes: mode(1) + loopCount(4) + currentFrameNumber(2) + flags(1).
      badPlaybackMode[badPlaybackMode.length - 8] = 3;
      check(
        () => BufferFrameCodec.decode(badPlaybackMode),
      ).throws<CorruptSessionFrameException>();
      final badPlaybackFlags = Uint8List.fromList(validPlayback);
      badPlaybackFlags[badPlaybackFlags.length - 1] = 0x04;
      check(
        () => BufferFrameCodec.decode(badPlaybackFlags),
      ).throws<CorruptSessionFrameException>();

      // Placement upsert validation: empty, >1024, bad grid span, bad crop, bad flags.
      check(
        () => BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementUpsert(placements: []),
          ),
        ),
      ).throws<ProtocolFormatException>();
      check(
        () => BufferFrameCodec.encode(
          KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementUpsert(
              placements: List<KittyPlacement>.filled(
                CastKittyStatePayload.maxKittyPlacementsPerFrame + 1,
                const KittyPlacement(imageId: 1, cols: 1, rows: 1),
              ),
            ),
          ),
        ),
      ).throws<ProtocolFormatException>();
      check(
        () => BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementUpsert(
              placements: [KittyPlacement(imageId: 1, cols: 0, rows: 1)],
            ),
          ),
        ),
      ).throws<ProtocolFormatException>();
      check(
        () => BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementUpsert(
              placements: [
                KittyPlacement(imageId: 1, cols: 1, rows: 1, srcX: -1),
              ],
            ),
          ),
        ),
      ).throws<ProtocolFormatException>();
      for (final badGridCol in [0x80000000, -0x80000001]) {
        check(
          () => BufferFrameCodec.encode(
            KittyStateFrame(
              sessionId: sessionId,
              payload: CastKittyPlacementUpsert(
                placements: [
                  KittyPlacement(
                    imageId: 1,
                    cols: 1,
                    rows: 1,
                    gridCol: badGridCol,
                  ),
                ],
              ),
            ),
          ),
        ).throws<ProtocolFormatException>();
      }

      final validUpsert = BufferFrameCodec.encode(
        const KittyStateFrame(
          sessionId: sessionId,
          payload: CastKittyPlacementUpsert(
            placements: [KittyPlacement(imageId: 1, cols: 1, rows: 1)],
          ),
        ),
      );
      final badUpsertFlags = Uint8List.fromList(validUpsert);
      // 53 bytes per placement; flags byte is at offset +8 within the placement record.
      badUpsertFlags[badUpsertFlags.length - 53 + 8] = 0x80;
      check(
        () => BufferFrameCodec.decode(badUpsertFlags),
      ).throws<CorruptSessionFrameException>();
      check(
        () => BufferFrameCodec.inspectRelayKittyStateFrame(
          badUpsertFlags,
          expectedSession: sessionId,
        ),
      ).throws<CorruptSessionFrameException>();

      // Placement remove validation: empty without clearAll, clearAll with removals, bad flags/hasPlacementId.
      check(
        () => BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementRemove(),
          ),
        ),
      ).throws<ProtocolFormatException>();
      check(
        () => BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyPlacementRemove(
              clearAll: true,
              removals: [(imageId: 1, placementId: null)],
            ),
          ),
        ),
      ).throws<ProtocolFormatException>();

      final validRemove = BufferFrameCodec.encode(
        const KittyStateFrame(
          sessionId: sessionId,
          payload: CastKittyPlacementRemove(
            removals: [(imageId: 1, placementId: null)],
          ),
        ),
      );
      final badRemoveFlags = Uint8List.fromList(validRemove);
      // Last 8 bytes: flags(1) + count(2) + imageId(4) + hasPlacementId(1).
      badRemoveFlags[badRemoveFlags.length - 8] = 0x02;
      check(
        () => BufferFrameCodec.decode(badRemoveFlags),
      ).throws<CorruptSessionFrameException>();
      check(
        () => BufferFrameCodec.inspectRelayKittyStateFrame(
          badRemoveFlags,
          expectedSession: sessionId,
        ),
      ).throws<CorruptSessionFrameException>();

      final badHasPlacement = Uint8List.fromList(validRemove);
      badHasPlacement[badHasPlacement.length - 1] = 2;
      check(
        () => BufferFrameCodec.decode(badHasPlacement),
      ).throws<CorruptSessionFrameException>();
      check(
        () => BufferFrameCodec.inspectRelayKittyStateFrame(
          badHasPlacement,
          expectedSession: sessionId,
        ),
      ).throws<CorruptSessionFrameException>();
    });

    test('equality returns false across distinct payload instances', () {
      final a = CastKittyAnimationFrameChunk(
        imageId: 1,
        frameNumber: 1,
        pixelWidth: 1,
        pixelHeight: 1,
        gridCols: 1,
        gridRows: 1,
        totalDecodedBytes: 4,
        totalWireBytes: 4,
        chunkIndex: 0,
        chunkCount: 1,
        data: Uint8List.fromList([1, 2, 3, 4]),
      );
      final b = CastKittyAnimationFrameChunk(
        imageId: 1,
        frameNumber: 1,
        pixelWidth: 1,
        pixelHeight: 1,
        gridCols: 1,
        gridRows: 1,
        totalDecodedBytes: 4,
        totalWireBytes: 4,
        chunkIndex: 0,
        chunkCount: 1,
        data: Uint8List.fromList([1, 2, 3, 5]),
      );
      check(a).not(.it()..equals(b));
      check(
        const CastKittyPlacementUpsert(
          placements: [KittyPlacement(imageId: 1, cols: 1, rows: 1)],
        ),
      ).not(
        .it()..equals(
          const CastKittyPlacementUpsert(
            placements: [KittyPlacement(imageId: 2, cols: 1, rows: 1)],
          ),
        ),
      );
      check(const CastKittyPlacementRemove(clearAll: true)).not(
        .it()..equals(
          const CastKittyPlacementRemove(
            removals: [(imageId: 1, placementId: null)],
          ),
        ),
      );
    });
  });
}
