import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/remote_connection_chrome.dart';
import 'package:fterm/src/workspace/fterm_pane_controller.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/relay_connection_manager.dart';
import 'package:fterm/src/workspace/split_tree_model.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

final class _MemStorage implements SettingsStorage {
  final Map<String, String> _map = <String, String>{};

  @override
  String? getItem(String key) => _map[key];

  @override
  void setItem(String key, String value) => _map[key] = value;
}

final class _FakePipe {
  final StreamController<Uint8List> _toClient =
      StreamController<Uint8List>.broadcast();
  final StreamController<Uint8List> _fromClient =
      StreamController<Uint8List>.broadcast();

  StreamChannel<Uint8List> get clientChannel =>
      StreamChannel<Uint8List>(_toClient.stream, _fromClient.sink);

  void send(CastMessage message) =>
      _toClient.add(BufferFrameCodec.encode(message));

  Future<void> dispose() async {
    await _toClient.close();
    await _fromClient.close();
  }
}

void main() {
  group('remote_connection_chrome helpers', () {
    test('formatConnectionUptime covers seconds, minutes, hours, and days', () {
      final t0 = DateTime.utc(2026, 12, 22, 10, 0, 0);
      expect(
        formatConnectionUptime(t0, t0.subtract(const Duration(seconds: 5))),
        equals('0s'),
      );
      expect(
        formatConnectionUptime(t0, t0.add(const Duration(seconds: 12))),
        equals('12s'),
      );
      expect(
        formatConnectionUptime(
          t0,
          t0.add(const Duration(minutes: 14, seconds: 59)),
        ),
        equals('14m'),
      );
      expect(
        formatConnectionUptime(t0, t0.add(const Duration(hours: 2))),
        equals('2h'),
      );
      expect(
        formatConnectionUptime(
          t0,
          t0.add(const Duration(hours: 2, minutes: 15)),
        ),
        equals('2h 15m'),
      );
      expect(
        formatConnectionUptime(t0, t0.add(const Duration(days: 3))),
        equals('3d'),
      );
      expect(
        formatConnectionUptime(t0, t0.add(const Duration(days: 3, hours: 4))),
        equals('3d 4h'),
      );
    });

    test('resolveRemoteTabBadge, formatRemoteTabTooltip, resolveAggregateCloudChrome, groupRemoteSessionsByConnection, and buildQualifiedSessionKey', () async {
      final pipes = <String, _FakePipe>{};
      var nowUtc = DateTime.utc(2026, 12, 22, 10, 0, 0);
      final manager = RelayConnectionManager(
        persistence: SettingsStorageRelayPersistence(_MemStorage()),
        repositoryFactory:
            ({
              required CastEndpoint endpoint,
              required IapTokenProvider? iapTokenProvider,
              required String? tlsCaPath,
              required void Function(Object error) onConnectError,
            }) {
              WsClientTransport build(
                CastEndpoint ep, {
                IapTokenProvider? iapTokenProvider,
                String? tlsCaPath,
              }) {
                final pipe = _FakePipe();
                pipes['${ep.serverUri}'] = pipe;
                return WsClientTransport(
                  serverUri: ep.serverUri,
                  token: ep.token,
                  channelFactory: () async => pipe.clientChannel,
                );
              }

              return CastClientRepository(
                transport: build(endpoint),
                transportFactory: build,
                enableReconnect: false,
              );
            },
        isDesktopHost: true,
        clock: Clock(() => nowUtc),
      );
      addTearDown(() async {
        await manager.dispose();
        for (final pipe in pipes.values) {
          await pipe.dispose();
        }
      });

      final theme = tui.TerminalColorTheme.termuiDark;
      final chromeBg = Color(theme.background.argb);

      // Unconnected empty state.
      final emptyChrome = resolveAggregateCloudChrome(
        manager,
        theme,
        chromeBg,
        nowUtc: nowUtc,
      );
      expect(emptyChrome.icon, equals(Icons.cloud_outlined));

      final connA = await manager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('prod'),
          name: 'Prod GCP',
          emoji: '☁️',
          serverUrl: 'wss://prod.test/v1/client',
          clientToken: 'tok-a',
        ),
      );
      final connB = await manager.addProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId('home'),
          name: 'Home Mac',
          serverUrl: 'wss://home.test/v1/client',
          clientToken: 'tok-b',
        ),
      );

      pipes['wss://prod.test/v1/client']!
        ..send(const AuthAcceptedFrame(role: .client))
        ..send(
          const SessionDirectoryFrame(
            sessions: <SessionSummary>[
              SessionSummary(
                id: SessionId('shell-1'),
                title: 'prod-zsh',
                cols: 80,
                rows: 24,
              ),
            ],
          ),
        );
      pipes['wss://home.test/v1/client']!
        ..send(const AuthAcceptedFrame(role: .client))
        ..send(
          const SessionDirectoryFrame(
            sessions: <SessionSummary>[
              SessionSummary(
                id: SessionId('shell-1'),
                title: 'home-bash',
                cols: 80,
                rows: 24,
              ),
            ],
          ),
        );
      await Future<void>.delayed(Duration.zero);

      nowUtc = nowUtc.add(const Duration(minutes: 14));

      // Grouped sessions preserve connection order and collision-free keys.
      final groups = groupRemoteSessionsByConnection(manager);
      expect(groups, hasLength(2));
      expect(groups[0].connection.id, equals(connA));
      expect(groups[1].connection.id, equals(connB));
      expect(
        buildQualifiedSessionKey('picker-session', (
          connectionId: connA,
          sessionId: const SessionId('shell-1'),
        )),
        equals('picker-session-prod:shell-1'),
      );

      // Remote tab badges and tooltips (single and split multi-connection).
      final refA = (connectionId: connA, sessionId: const SessionId('shell-1'));
      final refB = (connectionId: connB, sessionId: const SessionId('shell-1'));
      final portA = manager.openTerminalPort(refA);
      final portB = manager.openTerminalPort(refB);
      final resolver = TerminalColorResolver(
        theme: theme,
        settings: const TerminalThemeSettings(),
      );
      final paneA = FtermPaneController(
        paneId: 'p-a',
        port: portA,
        colorResolver: resolver,
        remoteSessionRef: refA,
        resizeDebounce: Duration.zero,
      );
      final paneB = FtermPaneController(
        paneId: 'p-b',
        port: portB,
        colorResolver: resolver,
        remoteSessionRef: refB,
        resizeDebounce: Duration.zero,
      );
      addTearDown(() async {
        await paneA.dispose();
        await paneB.dispose();
      });

      final panes = <String, FtermPaneController>{'p-a': paneA, 'p-b': paneB};
      final tabA = FtermTabState(
        tabId: 't-a',
        splitTree: SplitTreeModel.single('p-a'),
      );
      final tabB = FtermTabState(
        tabId: 't-b',
        splitTree: SplitTreeModel.single('p-b'),
      );
      final splitTab = FtermTabState(
        tabId: 't-split',
        splitTree: SplitTreeModel.single('p-a').splitPane(
          targetPaneId: 'p-a',
          newPaneId: 'p-b',
          axis: SplitAxis.vertical,
        ),
      );

      expect(
        resolveRemoteTabBadge(tabA, panes, manager),
        equals((emoji: '☁️', isRemote: true)),
      );
      expect(
        resolveRemoteTabBadge(tabB, panes, manager),
        equals((emoji: null, isRemote: true)),
      );
      expect(
        formatRemoteTabTooltip(tabA, panes, manager, nowUtc),
        equals('☁️ Prod GCP · connected 14m'),
      );
      expect(
        formatRemoteTabTooltip(splitTab, panes, manager, nowUtc),
        equals('☁️ Prod GCP · connected 14m\nHome Mac · connected 14m'),
      );

      // Aggregate cloud chrome: authenticated -> authFailed severity precedence.
      final connectedChrome = resolveAggregateCloudChrome(
        manager,
        theme,
        chromeBg,
        nowUtc: nowUtc,
      );
      expect(connectedChrome.icon, equals(Icons.cloud_done_outlined));
      expect(connectedChrome.tooltip, contains('2/2 relays connected'));
      expect(connectedChrome.tooltip, contains('☁️ Prod GCP · connected 14m'));

      pipes['wss://home.test/v1/client']!.send(
        const ErrorFrame(code: 'auth_failed', message: 'Invalid token'),
      );
      await Future<void>.delayed(Duration.zero);

      final failedChrome = resolveAggregateCloudChrome(
        manager,
        theme,
        chromeBg,
        nowUtc: nowUtc,
      );
      expect(failedChrome.icon, equals(Icons.cloud_off_outlined));
      expect(failedChrome.tooltip, contains('Home Mac · auth failed'));
    });
  });
}
