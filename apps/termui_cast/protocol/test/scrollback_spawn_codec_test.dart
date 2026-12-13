import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:test/test.dart';

void main() {
  const sessionId = SessionId('sess-scrollback');

  group('Protocol v12 scrollback spawn override codec', () {
    test(
      'bumps protocolVersion to 12 with legacyProtocolVersion 11 and spawnScrollbackProtocolVersion 12',
      () {
        check(BufferFrameCodec.protocolVersion).equals(12);
        check(BufferFrameCodec.legacyProtocolVersion).equals(11);
        check(BufferFrameCodec.spawnScrollbackProtocolVersion).equals(12);
        check(BufferFrameCodec.maxScrollbackLinesLimit).equals(100000);
      },
    );

    test(
      'AuthAcceptedFrame encodes allowScrollbackOverride on v12 and omits it on legacy v11',
      () {
        final v12Both = BufferFrameCodec.encode(
          const AuthAcceptedFrame(
            role: .client,
            shaderFrames: true,
            allowScrollbackOverride: true,
          ),
        );
        check(v12Both).deepEquals([12, 0x02, 0x01, 0x03]);
        final decodedBoth =
            BufferFrameCodec.decode(v12Both) as AuthAcceptedFrame;
        check(decodedBoth.shaderFrames).isTrue;
        check(decodedBoth.allowScrollbackOverride).isTrue;

        final v12ScrollOnly = BufferFrameCodec.encode(
          const AuthAcceptedFrame(
            role: .client,
            shaderFrames: false,
            allowScrollbackOverride: true,
          ),
        );
        check(v12ScrollOnly).deepEquals([12, 0x02, 0x01, 0x02]);
        final decodedScrollOnly =
            BufferFrameCodec.decode(v12ScrollOnly) as AuthAcceptedFrame;
        check(decodedScrollOnly.shaderFrames).isFalse;
        check(decodedScrollOnly.allowScrollbackOverride).isTrue;

        // Legacy v11 omits the v12 scrollback-override capability bit.
        final v11Wire = BufferFrameCodec.encode(
          const AuthAcceptedFrame(
            role: .client,
            shaderFrames: true,
            allowScrollbackOverride: true,
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v11Wire).deepEquals([11, 0x02, 0x01, 0x01]);
        final decodedV11 =
            BufferFrameCodec.decode(v11Wire) as AuthAcceptedFrame;
        check(decodedV11.shaderFrames).isTrue;
        check(decodedV11.allowScrollbackOverride).isFalse;

        // v11 rejects unknown flag bit 0x02 on AuthAcceptedFrame.
        check(
          () => BufferFrameCodec.decode(
            Uint8List.fromList([11, 0x02, 0x01, 0x02]),
          ),
        ).throws<ProtocolFormatException>();
      },
    );

    test(
      'SpawnSessionFrame round-trips optional maxScrollbackLines on v12 and strips on legacy v11',
      () {
        final withOverride = BufferFrameCodec.encode(
          const SpawnSessionFrame(
            sessionId: sessionId,
            maxScrollbackLines: 25000,
          ),
        );
        final decodedOverride =
            BufferFrameCodec.decode(withOverride) as SpawnSessionFrame;
        check(decodedOverride.sessionId).equals(sessionId);
        check(decodedOverride.maxScrollbackLines).equals(25000);

        final withZero = BufferFrameCodec.encode(
          const SpawnSessionFrame(sessionId: sessionId, maxScrollbackLines: 0),
        );
        final decodedZero =
            BufferFrameCodec.decode(withZero) as SpawnSessionFrame;
        check(decodedZero.maxScrollbackLines).equals(0);

        final withoutOverride = BufferFrameCodec.encode(
          const SpawnSessionFrame(sessionId: sessionId),
        );
        final decodedWithout =
            BufferFrameCodec.decode(withoutOverride) as SpawnSessionFrame;
        check(decodedWithout.maxScrollbackLines).isNull;

        // Legacy v11 strips optional maxScrollbackLines.
        final v11Wire = BufferFrameCodec.encode(
          const SpawnSessionFrame(
            sessionId: sessionId,
            maxScrollbackLines: 25000,
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        final decodedV11 =
            BufferFrameCodec.decode(v11Wire) as SpawnSessionFrame;
        check(decodedV11.maxScrollbackLines).isNull;

        // Rejects out-of-range values (< 0 or > 100000).
        check(
          () => BufferFrameCodec.encode(
            const SpawnSessionFrame(
              sessionId: sessionId,
              maxScrollbackLines: -1,
            ),
          ),
        ).throws<ProtocolFormatException>();
        check(
          () => BufferFrameCodec.encode(
            const SpawnSessionFrame(
              sessionId: sessionId,
              maxScrollbackLines: 100001,
            ),
          ),
        ).throws<ProtocolFormatException>();
      },
    );

    test(
      'enforces decode bounds, exact v11 omission, and trailing-byte rejection for v12 scrollback fields',
      () {
        // Upper boundary (100000) round-trips cleanly.
        final atLimit = BufferFrameCodec.encode(
          const SpawnSessionFrame(
            sessionId: sessionId,
            maxScrollbackLines: BufferFrameCodec.maxScrollbackLinesLimit,
          ),
        );
        final decodedAtLimit =
            BufferFrameCodec.decode(atLimit) as SpawnSessionFrame;
        check(
          decodedAtLimit.maxScrollbackLines,
        ).equals(BufferFrameCodec.maxScrollbackLinesLimit);

        // Decode rejects v12 SpawnSessionFrame carrying > maxScrollbackLinesLimit.
        final overLimit = Uint8List.fromList(atLimit);
        ByteData.sublistView(overLimit).setUint32(
          overLimit.length - 4,
          BufferFrameCodec.maxScrollbackLinesLimit + 1,
          .big,
        );
        check(
          () => BufferFrameCodec.decode(overLimit),
        ).throws<ProtocolFormatException>();

        // Decode rejects spoofed v11 SpawnSessionFrame carrying trailing uint32.
        final spoofedV11Spawn = Uint8List.fromList([
          BufferFrameCodec.legacyProtocolVersion,
          ...atLimit.sublist(1),
        ]);
        check(
          () => BufferFrameCodec.decode(spoofedV11Spawn),
        ).throws<ProtocolFormatException>();

        // Legacy v11 AuthAcceptedFrame with only allowScrollbackOverride omits flags byte completely.
        final v11ScrollOnly = BufferFrameCodec.encode(
          const AuthAcceptedFrame(
            role: .client,
            shaderFrames: false,
            allowScrollbackOverride: true,
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v11ScrollOnly).deepEquals([11, 0x02, 0x01]);

        // v12 AuthAcceptedFrame rejects unknown capability bit 0x04.
        check(
          () => BufferFrameCodec.decode(
            Uint8List.fromList([12, 0x02, 0x01, 0x04]),
          ),
        ).throws<ProtocolFormatException>();
      },
    );
  });
}
