import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:termui/termui.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:test/test.dart';

void main() {
  const sessionId = SessionId('shader-sess');

  group('shaderFrames capability negotiation', () {
    test(
      'omits capability byte when false for backwards compatibility and encodes when true',
      () {
        final legacyAuth = BufferFrameCodec.encode(
          const AuthAcceptedFrame(role: .caster),
        );
        check(legacyAuth.length).equals(3);
        final decodedLegacyAuth =
            BufferFrameCodec.decode(legacyAuth) as AuthAcceptedFrame;
        check(decodedLegacyAuth.shaderFrames).isFalse();

        final modernAuth = BufferFrameCodec.encode(
          const AuthAcceptedFrame(role: .caster, shaderFrames: true),
        );
        check(modernAuth.length).equals(4);
        final decodedModernAuth =
            BufferFrameCodec.decode(modernAuth) as AuthAcceptedFrame;
        check(decodedModernAuth.shaderFrames).isTrue();

        final legacySub = BufferFrameCodec.encode(
          const SubscribeSessionFrame(sessionId: sessionId, cols: 80, rows: 24),
        );
        final modernSub = BufferFrameCodec.encode(
          const SubscribeSessionFrame(
            sessionId: sessionId,
            cols: 80,
            rows: 24,
            shaderFrames: true,
          ),
        );
        check(modernSub.length).equals(legacySub.length + 1);
        check(
          (BufferFrameCodec.decode(legacySub) as SubscribeSessionFrame)
              .shaderFrames,
        ).isFalse();
        check(
          (BufferFrameCodec.decode(modernSub) as SubscribeSessionFrame)
              .shaderFrames,
        ).isTrue();
      },
    );

    test('rejects unknown capability flag bits', () {
      final tampered = Uint8List.fromList([
        BufferFrameCodec.protocolVersion,
        0x02,
        0,
        0x80,
      ]);
      check(
        () => BufferFrameCodec.decode(tampered),
      ).throws<ProtocolFormatException>();

      final tamperedAuth = Uint8List.fromList([
        BufferFrameCodec.protocolVersion,
        0x01,
        0,
        0,
        0,
        0x80,
      ]);
      check(
        () => BufferFrameCodec.decode(tamperedAuth),
      ).throws<ProtocolFormatException>();
    });

    test(
      'encodes and decodes v10 and legacy v9 capability flags, shaders, and spawn while rejecting v8 and v11',
      () {
        check(BufferFrameCodec.protocolVersion).equals(10);
        check(BufferFrameCodec.legacyProtocolVersion).equals(9);
        check(BufferFrameCodec.shaderProtocolVersion).equals(9);

        // v10 AuthFrame omits capFlags when false and appends 0x01 when true.
        final v10AuthOff = BufferFrameCodec.encode(
          const AuthFrame(role: .caster, token: ''),
        );
        check(v10AuthOff).deepEquals([10, 0x01, 0, 0, 0]);
        final decodedV10Off = BufferFrameCodec.decodeWithVersion(v10AuthOff);
        check(decodedV10Off.protocolVersion).equals(10);
        check((decodedV10Off.message as AuthFrame).shaderFrames).isFalse();

        final v10AuthOn = BufferFrameCodec.encode(
          const AuthFrame(role: .client, token: 'tok', shaderFrames: true),
        );
        check(v10AuthOn[0]).equals(10);
        check(v10AuthOn.last).equals(0x01);
        final decodedV10On = BufferFrameCodec.decodeWithVersion(v10AuthOn);
        check(decodedV10On.protocolVersion).equals(10);
        final authOn = decodedV10On.message as AuthFrame;
        check(authOn.role).equals(CastRole.client);
        check(authOn.token).equals('tok');
        check(authOn.shaderFrames).isTrue();

        // Legacy v9 encoding retains shaderFrames, allowSpawn, 0x1C, and 0x1D.
        final v9Auth = BufferFrameCodec.encode(
          const AuthFrame(role: .caster, token: '', shaderFrames: true),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v9Auth).deepEquals([9, 0x01, 0, 0, 0, 0x01]);
        final decodedV9Auth = BufferFrameCodec.decodeWithVersion(v9Auth);
        check(decodedV9Auth.protocolVersion).equals(9);
        check((decodedV9Auth.message as AuthFrame).shaderFrames).isTrue();

        final v9Accepted = BufferFrameCodec.encode(
          const AuthAcceptedFrame(role: .caster, shaderFrames: true),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v9Accepted).deepEquals([9, 0x02, 0, 0x01]);
        final decodedV9Accepted = BufferFrameCodec.decodeWithVersion(
          v9Accepted,
        );
        check(decodedV9Accepted.protocolVersion).equals(9);
        check(
          (decodedV9Accepted.message as AuthAcceptedFrame).shaderFrames,
        ).isTrue();

        final v9Sub = BufferFrameCodec.encode(
          const SubscribeSessionFrame(
            sessionId: sessionId,
            cols: 80,
            rows: 24,
            shaderFrames: true,
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v9Sub[0]).equals(9);
        check(
          (BufferFrameCodec.decode(v9Sub) as SubscribeSessionFrame)
              .shaderFrames,
        ).isTrue();

        final v9Reg = BufferFrameCodec.encode(
          const RegisterSessionFrame(
            sessionId: sessionId,
            title: 'zsh',
            cols: 80,
            rows: 24,
            allowSpawn: true,
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v9Reg[0]).equals(9);
        check(
          (BufferFrameCodec.decode(v9Reg) as RegisterSessionFrame).allowSpawn,
        ).isTrue();

        final v9Dir = BufferFrameCodec.encode(
          const SessionDirectoryFrame(
            sessions: [
              SessionSummary(
                id: sessionId,
                title: 'zsh',
                cols: 80,
                rows: 24,
                isUserPinned: true,
                allowSpawn: true,
              ),
            ],
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v9Dir[0]).equals(9);
        final decodedV9Dir =
            BufferFrameCodec.decode(v9Dir) as SessionDirectoryFrame;
        check(decodedV9Dir.sessions.single.isUserPinned).isTrue();
        check(decodedV9Dir.sessions.single.allowSpawn).isTrue();

        // v9 supports 0x1C ShaderFrame and 0x1D SpawnSessionFrame.
        final v9Shader = BufferFrameCodec.encode(
          const ShaderFrame(
            sessionId: sessionId,
            payload: CastResetShaderPayload(target: 'all'),
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v9Shader[0]).equals(9);
        check(
          BufferFrameCodec.inspectRelayShaderFrame(
            v9Shader,
            expectedSession: sessionId,
            expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        ).isTrue();
        check(
          BufferFrameCodec.inspectRelayShaderFrame(
            v9Shader,
            expectedSession: sessionId,
            expectedProtocolVersion: BufferFrameCodec.protocolVersion,
          ),
        ).isFalse();
        check(BufferFrameCodec.decode(v9Shader)).isA<ShaderFrame>();

        final v9Spawn = BufferFrameCodec.encode(
          const SpawnSessionFrame(sessionId: sessionId),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v9Spawn[0]).equals(9);
        check(BufferFrameCodec.decode(v9Spawn)).isA<SpawnSessionFrame>();

        // v9 rejects v10-only 0x1E KittyStateFrame on encode and decode.
        check(
          () => BufferFrameCodec.encode(
            const KittyStateFrame(
              sessionId: sessionId,
              payload: CastKittyAnimationClear(imageId: 0),
            ),
            protocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        ).throws<ProtocolFormatException>();
        final v10KittyState = BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationClear(imageId: 0),
          ),
        );
        final spoofedV9KittyState = Uint8List.fromList([
          9,
          ...v10KittyState.sublist(1),
        ]);
        check(
          () => BufferFrameCodec.decode(spoofedV9KittyState),
        ).throws<ProtocolFormatException>();

        // Unsupported wire versions (v8, v11) and expectedProtocolVersion enforcement.
        check(
          () => BufferFrameCodec.encode(
            const BellFrame(sessionId: sessionId),
            protocolVersion: 8,
          ),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          () => BufferFrameCodec.encode(
            const BellFrame(sessionId: sessionId),
            protocolVersion: 11,
          ),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          () => BufferFrameCodec.decode(Uint8List.fromList([8, 0x01, 0, 0, 0])),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          () =>
              BufferFrameCodec.decode(Uint8List.fromList([11, 0x01, 0, 0, 0])),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          () => BufferFrameCodec.decode(
            v9Auth,
            expectedProtocolVersion: BufferFrameCodec.protocolVersion,
          ),
        ).throws<UnsupportedProtocolVersionException>();

        // adaptWireVersion is zero-copy when matching, copies on flip, and rejects bad versions.
        final v10Bell = BufferFrameCodec.encode(
          const BellFrame(sessionId: sessionId),
        );
        check(
          identical(
            BufferFrameCodec.adaptWireVersion(v10Bell, protocolVersion: 10),
            v10Bell,
          ),
        ).isTrue();
        final v9Bell = BufferFrameCodec.adaptWireVersion(
          v10Bell,
          protocolVersion: 9,
        );
        check(v9Bell[0]).equals(9);
        check(v10Bell[0]).equals(10);
        check(
          () => BufferFrameCodec.adaptWireVersion(v10Bell, protocolVersion: 8),
        ).throws<UnsupportedProtocolVersionException>();

        // patchScrollbackChunkRequestId validates targetProtocolVersion.
        final scrollbackWire = BufferFrameCodec.encode(
          const ScrollbackChunkFrame(
            sessionId: sessionId,
            requestId: 1,
            clearSeq: 0,
            startLine: 0,
            rows: [],
          ),
        );
        final info = BufferFrameCodec.inspectRelayScrollbackChunk(
          scrollbackWire,
          expectedSession: sessionId,
        )!;
        check(
          () => BufferFrameCodec.patchScrollbackChunkRequestId(
            scrollbackWire,
            requestIdOffset: info.requestIdOffset,
            newRequestId: 2,
            targetProtocolVersion: 8,
          ),
        ).throws<UnsupportedProtocolVersionException>();
      },
    );
  });

  group('0x1C ShaderFrame codec & relay inspection', () {
    test(
      'round-trips every CastShaderPayload subtype and passes inspectRelayShaderFrame',
      () {
        final payloads = <CastShaderPayload>[
          const CastDefineShaderPayload(
            id: 'fire_custom',
            glslSource: 'void mainImage(out vec4 c, in vec2 u){c=vec4(1.0);}',
            persist: true,
          ),
          CastRegionShaderPayload(
            id: 'r1',
            region: ShaderRegion(
              id: 'r1',
              shaderId: 'fire_custom',
              sourceRects: const [Rect(10, 4, 4, 1), Rect(0, 5, 6, 1)],
              padding: const CellPadding(top: 2, right: 1, bottom: 0, left: 1),
              stage: ShaderRegionStage.overGlyphs,
              zIndex: 3,
              persist: true,
              params: Float32List.fromList([1.2, 0, 0, -2.5, 0, 0, 0, 0]),
            ),
          ),
          const CastRegionShaderPayload(id: 'r1', remove: true),
          CastTransformsShaderPayload(
            replace: true,
            entries: [
              (
                col: 4,
                row: 2,
                transform: const CellTransform(
                  dx: 0.5,
                  dy: -1.0,
                  scaleX: 1.5,
                  scaleY: 0.75,
                  rotationRad: 1.25,
                  alpha: 0.75,
                  zLayer: 2,
                  tween: CellTween(
                    animationId: 9,
                    endDx: 3.0,
                    endDy: 8.0,
                    endRotationRad: 3.25,
                    endAlpha: 0.0,
                    durationSec: 0.5,
                    easing: CellTweenEasing.easeOut,
                    fromCurrent: true,
                    clearOnFinish: true,
                  ),
                ),
              ),
              (col: 5, row: 2, transform: null),
            ],
          ),
          CastSetShaderPayload(
            stage: 'post',
            presetId: 'crt_lottes',
            params: Float32List.fromList([0.4, 0, 0, 0, 0, 0, 0, 0]),
          ),
          CastSetShaderPayload(stage: 'post', clear: true),
          CastUniformShaderPayload(
            id: 'r1',
            paramMask: 0x05,
            params: Float32List.fromList([1.5, 0, -0.75, 0, 0, 0, 0, 0]),
          ),
          const CastResetShaderPayload(target: 'regions'),
        ];

        for (final payload in payloads) {
          final frame = ShaderFrame(sessionId: sessionId, payload: payload);
          final wire = BufferFrameCodec.encode(frame);
          check(wire[1]).equals(0x1C);
          check(
            wire.length,
          ).isLessOrEqual(BufferFrameCodec.maxShaderFrameBytes);
          check(
            BufferFrameCodec.inspectRelayShaderFrame(
              wire,
              expectedSession: sessionId,
            ),
          ).isTrue();
          check(
            BufferFrameCodec.inspectRelayShaderFrame(
              wire,
              expectedSession: const SessionId('other'),
            ),
          ).isFalse();

          final decoded = BufferFrameCodec.decode(wire) as ShaderFrame;
          check(decoded.sessionId).equals(sessionId);
          check(decoded.payload).equals(payload);
        }
      },
    );

    test('enforces <= 32 KiB GLSL and <= 64 KiB frame cap', () {
      check(
        () => BufferFrameCodec.encode(
          ShaderFrame(
            sessionId: sessionId,
            payload: CastDefineShaderPayload(
              id: 'too_big',
              glslSource: 'a' * (32 * 1024 + 1),
            ),
          ),
        ),
      ).throws<ProtocolFormatException>();

      final hugeBatch = List<CellTransformEntry>.generate(
        1100,
        (i) => (
          col: i % 80,
          row: i ~/ 80,
          transform: const CellTransform(dx: 1.0),
        ),
      );
      check(
        () => BufferFrameCodec.encode(
          ShaderFrame(
            sessionId: sessionId,
            payload: CastTransformsShaderPayload(entries: hugeBatch),
          ),
        ),
      ).throws<ProtocolFormatException>();
    });
  });
}
