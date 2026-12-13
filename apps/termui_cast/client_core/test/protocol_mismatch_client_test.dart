import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:fake_async/fake_async.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:test/test.dart';

const int _currentWireVersion = BufferFrameCodec.protocolVersion;

Uint8List _encodeErrorWithVersion(
  int version, {
  required String code,
  required String message,
}) {
  final bytes = BufferFrameCodec.encode(
    ErrorFrame(code: code, message: message),
  );
  return Uint8List.fromList(bytes)..[0] = version;
}

void main() {
  group('WsClientTransport and CastClientRepository protocol mismatch', () {
    test(
      'WsClientTransport surfaces version-mismatched ErrorFrame and non-ErrorFrame diagnostics before closing',
      () async {
        final channels = <StreamChannelController<Uint8List>>[];
        final transport = WsClientTransport(
          serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
          token: 'secret-token',
          channelFactory: () async {
            final controller = StreamChannelController<Uint8List>();
            channels.add(controller);
            return controller.foreign;
          },
        );
        addTearDown(transport.close);

        final messages = <CastMessage>[];
        var disconnects = 0;
        final msgSub = transport.messages.listen(messages.add);
        final discSub = transport.disconnects.listen((_) => disconnects++);
        addTearDown(() async {
          await msgSub.cancel();
          await discSub.cancel();
        });

        // 1. Server v10 replies with a v10 ErrorFrame explaining the version mismatch.
        await transport.connect();
        final v10Error = _encodeErrorWithVersion(
          10,
          code: 'bad_auth',
          message: 'Unsupported wire version: $_currentWireVersion',
        );
        channels.last.local.sink.add(v10Error);
        await Future<void>.delayed(Duration.zero);

        check(transport.isConnected).isFalse;
        check(transport.rxBytes).equals(v10Error.length);
        check(disconnects).equals(1);
        check(messages).length.equals(1);
        check(messages.single).isA<ErrorFrame>().which(
          .it()
            ..has(
              'code',
              (e) => e.code,
            ).equals(WsClientTransport.protocolMismatchErrorCode)
            ..has('message', (e) => e.message).equals(
              'Relay protocol mismatch (server v10, '
              'client v$_currentWireVersion): '
              'Unsupported wire version: $_currentWireVersion',
            ),
        );

        // 2. Server v9 sends a non-ErrorFrame (e.g. AuthAcceptedFrame with version 9).
        await transport.connect();
        final v9Frame = Uint8List.fromList(
          BufferFrameCodec.encode(const AuthAcceptedFrame(role: .client)),
        )..[0] = 9;
        channels.last.local.sink.add(v9Frame);
        await Future<void>.delayed(Duration.zero);

        check(transport.isConnected).isFalse;
        check(disconnects).equals(2);
        check(messages).length.equals(2);
        check(messages.last).isA<ErrorFrame>().which(
          .it()
            ..has(
              'code',
              (e) => e.code,
            ).equals(WsClientTransport.protocolMismatchErrorCode)
            ..has('message', (e) => e.message).equals(
              'Relay protocol mismatch (server v9, '
              'client v$_currentWireVersion).',
            ),
        );

        // 3. Server newer than current wire version sends an ErrorFrame with an empty message -> no trailing colon.
        const futureVersion = _currentWireVersion + 1;
        await transport.connect();
        final futureEmptyError = _encodeErrorWithVersion(
          futureVersion,
          code: 'bad_auth',
          message: '   ',
        );
        channels.last.local.sink.add(futureEmptyError);
        await Future<void>.delayed(Duration.zero);

        check(disconnects).equals(3);
        check(messages.last).isA<ErrorFrame>().which(
          .it()
            ..has(
              'code',
              (e) => e.code,
            ).equals(WsClientTransport.protocolMismatchErrorCode)
            ..has('message', (e) => e.message).equals(
              'Relay protocol mismatch (server v$futureVersion, '
              'client v$_currentWireVersion).',
            ),
        );
      },
    );

    test(
      'CastClientRepository reports protocol mismatch via onConnectError and EventBus, uses long mismatch backoff per attempt, falls back to fast backoff on transient errors, and recovers after upgrade',
      () {
        fakeAsync((async) {
          var serverVersion = 10;
          var failNextDial = false;
          var connectAttempts = 0;
          final connectErrors = <Object>[];
          final busMessages = <CastMessage>[];
          final activeControllers = <StreamChannelController<Uint8List>>[];

          Future<StreamChannel<Uint8List>> openChannel() async {
            connectAttempts++;
            if (failNextDial) {
              failNextDial = false;
              throw StateError('transient rolling restart 503');
            }
            final controller = StreamChannelController<Uint8List>();
            activeControllers.add(controller);
            unawaited(
              controller.local.stream.first.then((_) {
                if (serverVersion != _currentWireVersion) {
                  controller.local.sink.add(
                    _encodeErrorWithVersion(
                      serverVersion,
                      code: 'bad_auth',
                      message: 'Unsupported wire version: $_currentWireVersion',
                    ),
                  );
                } else {
                  controller.local.sink.add(
                    BufferFrameCodec.encode(
                      const AuthAcceptedFrame(role: .client),
                    ),
                  );
                }
              }),
            );
            return controller.foreign;
          }

          final transport = WsClientTransport(
            serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
            token: 'secret-token',
            channelFactory: openChannel,
          );
          final repo = CastClientRepository(
            transport: transport,
            random: Random(0),
            baseReconnectDelay: const Duration(milliseconds: 200),
            maxReconnectDelay: const Duration(seconds: 2),
            protocolMismatchMinDelay: const Duration(minutes: 5),
            protocolMismatchMaxDelay: const Duration(minutes: 10),
            onConnectError: connectErrors.add,
          );
          clientMessageReceivedEvent.addListener(repo.bus, busMessages.add);

          // 1. Initial connect hits v10 server -> surfaces mismatch, keeps auto-reconnect, backs off 5-10 min.
          unawaited(repo.connect(retryOnFailure: true));
          async.flushMicrotasks();

          check(connectAttempts).equals(1);
          check(repo.willAutoReconnect).isTrue;
          check(connectErrors).length.equals(1);
          check(connectErrors.single).isA<ProtocolFormatException>();
          check(
            (connectErrors.single as ProtocolFormatException).message,
          ).contains('Relay protocol mismatch (server v10');
          check(busMessages).length.equals(1);
          check(busMessages.single).isA<ErrorFrame>().which(
            .it()
              ..has('code', (e) => e.code).equals('protocol_mismatch')
              ..has(
                'message',
                (e) => e.message,
              ).contains('Unsupported wire version: $_currentWireVersion'),
          );

          // Must NOT hammer the server before 5m floor.
          async.elapse(const Duration(minutes: 4, seconds: 59));
          async.flushMicrotasks();
          check(connectAttempts).equals(1);

          // 2. Second attempt fires within [5m, 10m] and hits a transient rolling-restart dial error ->
          //    mismatch flag was consumed, so attempt 3 recovers within normal <=2s backoff (no second 5-10m stall).
          failNextDial = true;
          serverVersion = _currentWireVersion;
          async.elapse(const Duration(minutes: 5, seconds: 5));
          async.flushMicrotasks();
          check(connectAttempts).equals(3);
          check(connectErrors.last).isA<StateError>();
          check(busMessages.last).isA<AuthAcceptedFrame>();

          // 3. Post-upgrade transport drop also uses normal short backoff (not 5-10m).
          unawaited(activeControllers.last.local.sink.close());
          async.flushMicrotasks();
          async.elapse(const Duration(seconds: 3));
          async.flushMicrotasks();
          check(connectAttempts).equals(4);

          clientMessageReceivedEvent.removeListener(repo.bus, busMessages.add);
          unawaited(repo.dispose());
          async.flushMicrotasks();
        });
      },
    );

    test(
      'CastClientRepository.reconnect resets protocol mismatch backoff and handles equal min/max bounds',
      () {
        fakeAsync((async) {
          var serverVersion = 10;
          var failNextDial = false;
          var connectAttempts = 0;

          Future<StreamChannel<Uint8List>> openChannel() async {
            connectAttempts++;
            if (failNextDial) {
              failNextDial = false;
              throw StateError('transient dial error after reconnect');
            }
            final controller = StreamChannelController<Uint8List>();
            unawaited(
              controller.local.stream.first.then((_) {
                if (serverVersion != _currentWireVersion) {
                  controller.local.sink.add(
                    _encodeErrorWithVersion(
                      serverVersion,
                      code: 'bad_auth',
                      message: 'Unsupported wire version: $_currentWireVersion',
                    ),
                  );
                } else {
                  controller.local.sink.add(
                    BufferFrameCodec.encode(
                      const AuthAcceptedFrame(role: .client),
                    ),
                  );
                }
              }),
            );
            return controller.foreign;
          }

          final repo = CastClientRepository(
            transport: WsClientTransport(
              serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
              token: 'secret-token',
              channelFactory: openChannel,
            ),
            random: Random(0),
            baseReconnectDelay: const Duration(milliseconds: 200),
            maxReconnectDelay: const Duration(seconds: 1),
            protocolMismatchMinDelay: const Duration(minutes: 5),
            protocolMismatchMaxDelay: const Duration(minutes: 5),
          );
          final busMessages = <CastMessage>[];
          clientMessageReceivedEvent.addListener(repo.bus, busMessages.add);

          // 1. Mismatch schedules exact 5m delay when min == max.
          unawaited(repo.connect(retryOnFailure: true));
          async.flushMicrotasks();
          check(connectAttempts).equals(1);

          // 2. Explicit reconnect immediately cancels the 5m timer, resets backoff,
          //    and a transient dial failure uses normal <=1s backoff instead of 5m.
          failNextDial = true;
          serverVersion = _currentWireVersion;
          unawaited(
            repo.reconnect((
              serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
              token: 'secret-token',
            )),
          );
          async.flushMicrotasks();
          check(connectAttempts).equals(2);

          async.elapse(const Duration(seconds: 2));
          async.flushMicrotasks();
          check(connectAttempts).equals(3);
          check(busMessages.last).isA<AuthAcceptedFrame>();

          clientMessageReceivedEvent.removeListener(repo.bus, busMessages.add);
          unawaited(repo.dispose());
          async.flushMicrotasks();
        });
      },
    );
  });
}
