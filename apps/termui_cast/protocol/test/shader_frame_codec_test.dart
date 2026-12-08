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
      'encodes and decodes v11 and legacy v10 capability flags, shaders, and spawn while rejecting v9 and v12',
      () {
        check(BufferFrameCodec.protocolVersion).equals(11);
        check(BufferFrameCodec.legacyProtocolVersion).equals(10);
        check(BufferFrameCodec.shaderProtocolVersion).equals(9);

        // v11 AuthFrame omits capFlags when false and appends 0x01 when true.
        final v11AuthOff = BufferFrameCodec.encode(
          const AuthFrame(role: .caster, token: ''),
        );
        check(v11AuthOff).deepEquals([11, 0x01, 0, 0, 0]);
        final decodedV11Off = BufferFrameCodec.decodeWithVersion(v11AuthOff);
        check(decodedV11Off.protocolVersion).equals(11);
        check((decodedV11Off.message as AuthFrame).shaderFrames).isFalse();

        final v11AuthOn = BufferFrameCodec.encode(
          const AuthFrame(role: .client, token: 'tok', shaderFrames: true),
        );
        check(v11AuthOn[0]).equals(11);
        check(v11AuthOn.last).equals(0x01);
        final decodedV11On = BufferFrameCodec.decodeWithVersion(v11AuthOn);
        check(decodedV11On.protocolVersion).equals(11);
        final authOn = decodedV11On.message as AuthFrame;
        check(authOn.role).equals(CastRole.client);
        check(authOn.token).equals('tok');
        check(authOn.shaderFrames).isTrue();

        // Legacy v10 encoding retains shaderFrames, allowSpawn, 0x1C, 0x1D, and 0x1E.
        final v10Auth = BufferFrameCodec.encode(
          const AuthFrame(role: .caster, token: '', shaderFrames: true),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v10Auth).deepEquals([10, 0x01, 0, 0, 0, 0x01]);
        final decodedV10Auth = BufferFrameCodec.decodeWithVersion(v10Auth);
        check(decodedV10Auth.protocolVersion).equals(10);
        check((decodedV10Auth.message as AuthFrame).shaderFrames).isTrue();

        final v10Accepted = BufferFrameCodec.encode(
          const AuthAcceptedFrame(role: .caster, shaderFrames: true),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v10Accepted).deepEquals([10, 0x02, 0, 0x01]);
        final decodedV10Accepted = BufferFrameCodec.decodeWithVersion(
          v10Accepted,
        );
        check(decodedV10Accepted.protocolVersion).equals(10);
        check(
          (decodedV10Accepted.message as AuthAcceptedFrame).shaderFrames,
        ).isTrue();

        final v10Sub = BufferFrameCodec.encode(
          const SubscribeSessionFrame(
            sessionId: sessionId,
            cols: 80,
            rows: 24,
            shaderFrames: true,
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v10Sub[0]).equals(10);
        check(
          (BufferFrameCodec.decode(v10Sub) as SubscribeSessionFrame)
              .shaderFrames,
        ).isTrue();

        final v10Reg = BufferFrameCodec.encode(
          const RegisterSessionFrame(
            sessionId: sessionId,
            title: 'zsh',
            cols: 80,
            rows: 24,
            allowSpawn: true,
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v10Reg[0]).equals(10);
        check(
          (BufferFrameCodec.decode(v10Reg) as RegisterSessionFrame).allowSpawn,
        ).isTrue();

        final v10Dir = BufferFrameCodec.encode(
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
        check(v10Dir[0]).equals(10);
        final decodedV10Dir =
            BufferFrameCodec.decode(v10Dir) as SessionDirectoryFrame;
        check(decodedV10Dir.sessions.single.isUserPinned).isTrue();
        check(decodedV10Dir.sessions.single.allowSpawn).isTrue();

        // v10 supports 0x1C ShaderFrame, 0x1D SpawnSessionFrame, and 0x1E KittyStateFrame.
        final v10Shader = BufferFrameCodec.encode(
          const ShaderFrame(
            sessionId: sessionId,
            payload: CastResetShaderPayload(target: 'all'),
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v10Shader[0]).equals(10);
        check(
          BufferFrameCodec.inspectRelayShaderFrame(
            v10Shader,
            expectedSession: sessionId,
            expectedProtocolVersion: BufferFrameCodec.legacyProtocolVersion,
          ),
        ).isTrue();
        check(
          BufferFrameCodec.inspectRelayShaderFrame(
            v10Shader,
            expectedSession: sessionId,
            expectedProtocolVersion: BufferFrameCodec.protocolVersion,
          ),
        ).isFalse();
        check(BufferFrameCodec.decode(v10Shader)).isA<ShaderFrame>();

        final v10Spawn = BufferFrameCodec.encode(
          const SpawnSessionFrame(sessionId: sessionId),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v10Spawn[0]).equals(10);
        check(BufferFrameCodec.decode(v10Spawn)).isA<SpawnSessionFrame>();

        final v10KittyState = BufferFrameCodec.encode(
          const KittyStateFrame(
            sessionId: sessionId,
            payload: CastKittyAnimationClear(imageId: 0),
          ),
          protocolVersion: BufferFrameCodec.legacyProtocolVersion,
        );
        check(v10KittyState[0]).equals(10);
        check(BufferFrameCodec.decode(v10KittyState)).isA<KittyStateFrame>();

        // Unsupported wire versions (v9, v12) and expectedProtocolVersion enforcement.
        check(
          () => BufferFrameCodec.encode(
            const BellFrame(sessionId: sessionId),
            protocolVersion: 9,
          ),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          () => BufferFrameCodec.encode(
            const BellFrame(sessionId: sessionId),
            protocolVersion: 12,
          ),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          () => BufferFrameCodec.decode(Uint8List.fromList([9, 0x01, 0, 0, 0])),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          () =>
              BufferFrameCodec.decode(Uint8List.fromList([12, 0x01, 0, 0, 0])),
        ).throws<UnsupportedProtocolVersionException>();
        check(
          () => BufferFrameCodec.decode(
            v10Auth,
            expectedProtocolVersion: BufferFrameCodec.protocolVersion,
          ),
        ).throws<UnsupportedProtocolVersionException>();

        // adaptWireVersion is zero-copy when matching, copies on flip, and rejects bad versions.
        final v11Bell = BufferFrameCodec.encode(
          const BellFrame(sessionId: sessionId),
        );
        check(
          identical(
            BufferFrameCodec.adaptWireVersion(v11Bell, protocolVersion: 11),
            v11Bell,
          ),
        ).isTrue();
        final v10Bell = BufferFrameCodec.adaptWireVersion(
          v11Bell,
          protocolVersion: 10,
        );
        check(v10Bell[0]).equals(10);
        check(v11Bell[0]).equals(11);
        check(
          () => BufferFrameCodec.adaptWireVersion(v11Bell, protocolVersion: 9),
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
