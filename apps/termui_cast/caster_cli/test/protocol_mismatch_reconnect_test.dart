import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:fake_async/fake_async.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_caster_cli/termui_caster_cli.dart';
import 'package:test/test.dart';

final class _FixedRandom implements Random {
  final double value;

  const _FixedRandom(this.value);

  @override
  double nextDouble() => value;

  @override
  int nextInt(int max) => (value * max).floor().clamp(0, max - 1);

  @override
  bool nextBool() => value >= 0.5;
}

final class _FakePtySession implements PtySession {
  final StreamController<Uint8List> _outputController =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCompleter = Completer<int>();
  bool killed = false;

  @override
  Stream<Uint8List> get output => _outputController.stream;

  @override
  Future<int> get exitCode => _exitCompleter.future;

  Future<void> finish(int code) async {
    if (!_exitCompleter.isCompleted) {
      _exitCompleter.complete(code);
    }
    await _outputController.close();
  }

  @override
  void writeBytes(Uint8List data) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    unawaited(finish(-1));
    return true;
  }
}

void main() {
  group('Issue #446: CasterService reconnect policy on protocol mismatch', () {
    test(
      'stops tight-looping and logs actionable mismatch on unsupported wire version',
      () {
        fakeAsync((async) {
          final pty = _FakePtySession();
          final logs = <String>[];
          var connectAttempts = 0;

          final service = CasterService(
            config: CasterConfig(
              sessionId: const SessionId('mismatch-version'),
              title: 'shell',
              token: 'c-tok',
              initialCols: 80,
              initialRows: 24,
              command: const ['sh'],
              keepAliveOnHup: true,
            ),
            pty: pty,
            random: Random(1),
            baseReconnectDelay: const Duration(milliseconds: 200),
            onLog: logs.add,
            channelOpener: () async {
              connectAttempts++;
              final c2s = StreamController<Uint8List>();
              final s2c = StreamController<Uint8List>();
              c2s.stream.listen((_) {
                // Server replies with an incompatible future wire version.
                s2c.add(
                  Uint8List.fromList([
                    BufferFrameCodec.protocolVersion + 1,
                    0x02,
                    0x00,
                  ]),
                );
              });
              return StreamChannel<Uint8List>(s2c.stream, c2s.sink);
            },
          );

          unawaited(service.start());
          async.flushMicrotasks();

          // Simulate 5 minutes of wall-clock time; a tight ~6-10s retry loop
          // would rack up 30+ reconnect attempts.
          async.elapse(const Duration(minutes: 5));

          check(
            because:
                'Unsupported wire version cannot succeed without a binary '
                'upgrade and must not tight-loop forever (got $connectAttempts attempts)',
            connectAttempts,
          ).isLessOrEqual(3);
          check(
            because:
                'Logs should guide the user to restart/upgrade the caster '
                'on protocol mismatch',
            logs,
          ).any(
            .it()
              ..has(
                'lowercase log',
                (s) => s.toLowerCase(),
              ).contains('protocol mismatch'),
          );

          unawaited(service.stop());
          async.flushMicrotasks();
        });
      },
    );

    test(
      'stops tight-looping on repeated auth-phase trailing-bytes FormatException',
      () {
        fakeAsync((async) {
          final pty = _FakePtySession();
          final logs = <String>[];
          var connectAttempts = 0;

          final service = CasterService(
            config: CasterConfig(
              sessionId: const SessionId('mismatch-trailing'),
              title: 'shell',
              token: 'c-tok',
              initialCols: 80,
              initialRows: 24,
              command: const ['sh'],
              keepAliveOnHup: true,
            ),
            pty: pty,
            random: Random(2),
            baseReconnectDelay: const Duration(milliseconds: 200),
            onLog: logs.add,
            channelOpener: () async {
              connectAttempts++;
              final c2s = StreamController<Uint8List>();
              final s2c = StreamController<Uint8List>();
              c2s.stream.listen((_) {
                // Simulate server appending an unknown trailing byte to
                // AuthAcceptedFrame, triggering ProtocolFormatException:
                // "Trailing bytes after frame body".
                s2c.add(
                  Uint8List.fromList([
                    BufferFrameCodec.protocolVersion,
                    0x02,
                    0x00,
                    0x01,
                    0x99,
                  ]),
                );
              });
              return StreamChannel<Uint8List>(s2c.stream, c2s.sink);
            },
          );

          unawaited(service.start());
          async.flushMicrotasks();

          async.elapse(const Duration(minutes: 5));

          check(
            because:
                'Repeated trailing-bytes FormatException during auth must not '
                'retry forever every ~6-10s (got $connectAttempts attempts)',
            connectAttempts,
          ).isLessOrEqual(3);
          check(
            because:
                'Logs should include an actionable protocol mismatch message',
            logs,
          ).any(
            .it()
              ..has(
                'lowercase log',
                (s) => s.toLowerCase(),
              ).contains('protocol mismatch'),
          );

          unawaited(service.stop());
          async.flushMicrotasks();
        });
      },
    );

    test(
      'applies deterministic randomized 5–10 minute backoff with injected Random under FakeAsync and keeps PTY alive',
      () {
        final cases = <(double, Duration)>[
          (0.0, const Duration(minutes: 5)),
          (0.5, const Duration(minutes: 7, seconds: 30)),
          (1.0, const Duration(minutes: 10)),
        ];

        for (final (rngValue, expectedDelay) in cases) {
          fakeAsync((async) {
            final pty = _FakePtySession();
            final logs = <String>[];
            final sentAuthFrames = <AuthFrame>[];
            var connectAttempts = 0;

            final service = CasterService(
              config: CasterConfig(
                sessionId: const SessionId('mismatch-rng'),
                title: 'shell',
                token: 'c-tok',
                initialCols: 80,
                initialRows: 24,
                command: const ['sh'],
                keepAliveOnHup: true,
              ),
              pty: pty,
              random: _FixedRandom(rngValue),
              baseReconnectDelay: const Duration(milliseconds: 200),
              onLog: logs.add,
              channelOpener: () async {
                connectAttempts++;
                final c2s = StreamController<Uint8List>();
                final s2c = StreamController<Uint8List>();
                c2s.stream.listen((raw) {
                  final decoded = BufferFrameCodec.decodeWithVersion(raw);
                  if (decoded.message case final AuthFrame auth) {
                    check(
                      decoded.protocolVersion,
                    ).equals(BufferFrameCodec.protocolVersion);
                    sentAuthFrames.add(auth);
                  }
                  // Simulate older v8 server rejecting v9 AuthFrame with a v8 ErrorFrame.
                  s2c.add(
                    BufferFrameCodec.encode(
                      const ErrorFrame(
                        code: 'bad_auth',
                        message: 'Unsupported wire version: 9',
                      ),
                      protocolVersion: BufferFrameCodec.legacyProtocolVersion,
                    ),
                  );
                });
                return StreamChannel<Uint8List>(s2c.stream, c2s.sink);
              },
            );

            var doneCompleted = false;
            unawaited(service.done.then((_) => doneCompleted = true));

            unawaited(service.start());
            async.flushMicrotasks();

            check(connectAttempts).equals(1);
            check(sentAuthFrames.single.shaderFrames).isTrue;
            check(pty.killed).isFalse;
            check(doneCompleted).isFalse;

            // 1 millisecond before the randomized backoff expires: no retry yet.
            async.elapse(expectedDelay - const Duration(milliseconds: 1));
            check(connectAttempts).equals(1);
            check(pty.killed).isFalse;
            check(doneCompleted).isFalse;

            // Crossing the exact boundary fires attempt 2.
            async.elapse(const Duration(milliseconds: 1));
            check(connectAttempts).equals(2);
            check(pty.killed).isFalse;
            check(doneCompleted).isFalse;
            check(logs).any(
              .it()
                ..has(
                  'lowercase log',
                  (s) => s.toLowerCase(),
                ).contains('protocol mismatch'),
            );

            unawaited(service.stop());
            async.flushMicrotasks();
          });
        }
      },
    );

    test(
      'checkIn cancels long mismatch backoff and recovers cleanly once relay speaks v9',
      () {
        fakeAsync((async) {
          final pty = _FakePtySession();
          var connectAttempts = 0;
          var serverUpgraded = false;

          final service = CasterService(
            config: CasterConfig(
              sessionId: const SessionId('mismatch-recover'),
              title: 'shell',
              token: 'c-tok',
              initialCols: 80,
              initialRows: 24,
              command: const ['sh'],
              keepAliveOnHup: true,
            ),
            pty: pty,
            random: const _FixedRandom(1.0),
            baseReconnectDelay: const Duration(milliseconds: 200),
            channelOpener: () async {
              connectAttempts++;
              final c2s = StreamController<Uint8List>();
              final s2c = StreamController<Uint8List>();
              c2s.stream.listen((raw) {
                if (!serverUpgraded) {
                  s2c.add(
                    Uint8List.fromList([
                      BufferFrameCodec.protocolVersion,
                      0x02,
                      0x00,
                      0x01,
                      0x99,
                    ]),
                  );
                  return;
                }
                final msg = BufferFrameCodec.decode(raw);
                if (msg is AuthFrame) {
                  s2c.add(
                    BufferFrameCodec.encode(
                      const AuthAcceptedFrame(
                        role: .caster,
                        shaderFrames: true,
                      ),
                    ),
                  );
                } else if (msg is RegisterSessionFrame) {
                  s2c.add(
                    BufferFrameCodec.encode(
                      const SubscriberCountFrame(
                        sessionId: SessionId('mismatch-recover'),
                        subscriberCount: 0,
                      ),
                    ),
                  );
                }
              });
              return StreamChannel<Uint8List>(s2c.stream, c2s.sink);
            },
          );

          unawaited(service.start());
          async.flushMicrotasks();
          // Elapse past first fast retry so the 2nd auth FormatException enters 10m backoff.
          async.elapse(const Duration(seconds: 2));
          check(connectAttempts).equals(2);
          check(
            service.stateMachine.state,
          ).equals(CasterLifecycleState.reconnectBackoff);

          // Server upgrades; checkIn() (e.g. SIGHUP) cancels the 10m timer immediately.
          serverUpgraded = true;
          unawaited(service.checkIn());
          async.flushMicrotasks();
          check(connectAttempts).equals(3);
          check(
            service.stateMachine.state,
          ).equals(CasterLifecycleState.streaming);
          check(pty.killed).isFalse;

          unawaited(service.stop());
          async.flushMicrotasks();
        });
      },
    );
  });
}
