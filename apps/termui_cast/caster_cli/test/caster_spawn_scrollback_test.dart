import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_caster_cli/termui_caster_cli.dart';
import 'package:test/test.dart';

final class _FakePtySession implements PtySession {
  final StreamController<Uint8List> _outputController =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCompleter = Completer<int>();

  @override
  Stream<Uint8List> get output => _outputController.stream;

  @override
  Future<int> get exitCode => _exitCompleter.future;

  Future<void> finish(int code) async {
    if (!_exitCompleter.isCompleted) _exitCompleter.complete(code);
    if (!_outputController.isClosed) await _outputController.close();
  }

  @override
  void writeBytes(Uint8List data) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  bool kill([ProcessSignal signal = .sigterm]) {
    unawaited(finish(-1));
    return true;
  }
}

final class _FakeRelayEndpoint {
  final StreamChannelController<Uint8List> controller =
      StreamChannelController<Uint8List>();
  final Completer<RegisterSessionFrame> registered =
      Completer<RegisterSessionFrame>();

  _FakeRelayEndpoint() {
    controller.foreign.stream.listen((raw) {
      final msg = BufferFrameCodec.decode(raw);
      if (msg is AuthFrame) {
        controller.foreign.sink.add(
          BufferFrameCodec.encode(const AuthAcceptedFrame(role: .caster)),
        );
      } else if (msg is RegisterSessionFrame && !registered.isCompleted) {
        registered.complete(msg);
      }
    });
  }

  void sendSpawn(SessionId sessionId, {int? maxScrollbackLines}) {
    controller.foreign.sink.add(
      BufferFrameCodec.encode(
        SpawnSessionFrame(
          sessionId: sessionId,
          maxScrollbackLines: maxScrollbackLines,
        ),
      ),
    );
  }
}

void main() {
  group('CasterSupervisor spawn maxScrollbackLines override', () {
    test(
      'applies SpawnSessionFrame.maxScrollbackLines override to child shell and falls back to primaryConfig when omitted',
      () async {
        final endpoints = <_FakeRelayEndpoint>[];
        final startedConfigs = <CasterConfig>[];
        final ptys = <_FakePtySession>[];

        final supervisor = CasterSupervisor(
          primaryConfig: CasterConfig(
            sessionId: const SessionId('primary-shell'),
            title: 'zsh',
            maxScrollbackLines: 5000,
            command: const ['/bin/zsh'],
          ),
          environment: const {'SHELL': '/bin/zsh'},
          isWindows: false,
          random: Random(42),
          channelOpener: () async {
            final ep = _FakeRelayEndpoint();
            endpoints.add(ep);
            return ep.controller.local;
          },
          ptyStarter: (config) async {
            startedConfigs.add(config);
            final pty = _FakePtySession();
            ptys.add(pty);
            return pty;
          },
        );
        addTearDown(() => supervisor.stop(killPty: true));

        check(await supervisor.start()).isTrue;
        await endpoints.first.registered.future;

        // 1. Spawn with explicit override -> child gets 42000.
        endpoints.first.sendSpawn(
          const SessionId('primary-shell'),
          maxScrollbackLines: 42000,
        );
        await pumpEventQueue();
        check(startedConfigs).length.equals(2);
        check(startedConfigs[1].maxScrollbackLines).equals(42000);

        // 2. Spawn without override -> child inherits primaryConfig (5000).
        endpoints.first.sendSpawn(const SessionId('primary-shell'));
        await pumpEventQueue();
        check(startedConfigs).length.equals(3);
        check(startedConfigs[2].maxScrollbackLines).equals(5000);

        // 3. Spawn with explicit 0 -> disables scrollback on child instead of falling back.
        endpoints.first.sendSpawn(
          const SessionId('primary-shell'),
          maxScrollbackLines: 0,
        );
        await pumpEventQueue();
        check(startedConfigs).length.equals(4);
        check(startedConfigs[3].maxScrollbackLines).equals(0);
      },
    );

    test(
      'CasterService rejects passing both onSpawnRequested and onSpawnSessionRequested',
      () {
        check(
          () => CasterService(
            config: CasterConfig(
              sessionId: const SessionId('primary-shell'),
              title: 'zsh',
              command: const ['/bin/zsh'],
            ),
            pty: _FakePtySession(),
            onSpawnRequested: () async {},
            onSpawnSessionRequested: ({int? maxScrollbackLines}) async {},
          ),
        ).throws<ArgumentError>();
      },
    );
  });
}
