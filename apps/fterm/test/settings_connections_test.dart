import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/settings/connection_emoji_catalog.dart';
import 'package:fterm/src/ui/settings/fterm_settings_overlay.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';

import 'support/app_three_way_harness.dart';
import 'support/blender_button_test_helpers.dart';

final class _MemStorage implements SettingsStorage {
  final Map<String, String> _map = <String, String>{};

  @override
  String? getItem(String key) => _map[key];

  @override
  void setItem(String key, String value) => _map[key] = value;
}

final class _FakeDesktopDriver implements LocalHostDriver {
  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) =>
      throw UnimplementedError();

  @override
  Future<void> dispose() async {}
}

final class _StubWebDriver implements LocalHostDriver {
  @override
  bool get isSupported => false;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) =>
      throw UnsupportedError('Web');

  @override
  Future<void> dispose() async {}
}

FtermWorkspaceController _createWorkspace({
  required SettingsStorage storage,
  required bool isDesktop,
  AppThreeWayWsHarness? harness,
  String? Function()? gcloudPathProber,
}) => FtermWorkspaceController(
  launchConfig: CastLaunchConfig(promptForConnection: false),
  relayRepositoryFactory:
      ({
        required CastEndpoint endpoint,
        required IapTokenProvider? iapTokenProvider,
        required String? tlsCaPath,
        required void Function(Object error) onConnectError,
      }) {
        WsClientTransport buildTransport(
          CastEndpoint ep, {
          IapTokenProvider? iapTokenProvider,
          String? tlsCaPath,
        }) => WsClientTransport(
          serverUri: ep.serverUri,
          token: ep.token,
          iapTokenProvider: iapTokenProvider,
          tlsCaPath: tlsCaPath,
          channelFactory: harness == null
              ? () async => StreamChannelController<Uint8List>().local
              : harness.openClientChannel,
        );

        return CastClientRepository(
          transport: buildTransport(endpoint),
          transportFactory: buildTransport,
          enableReconnect: false,
          onConnectError: onConnectError,
        );
      },
  localHostDriver: isDesktop ? _FakeDesktopDriver() : _StubWebDriver(),
  audioController: FtermAudioController(
    requireUserGesture: false,
    engineFactory: null,
  ),
  storage: storage,
  clock: Clock.fixed(DateTime.utc(2026, 12, 22, 12, 0, 0)),
  resizeDebounce: Duration.zero,
  gcloudPathProber: gcloudPathProber ?? () => '/usr/local/bin/gcloud',
);

Future<void> _pumpSettingsOverlay(
  WidgetTester tester,
  FtermWorkspaceController ws, {
  bool isWeb = false,
  TlsCaFilePicker? onPickTlsCaFile,
  TargetPlatform platformOverride = TargetPlatform.linux,
}) async {
  await tester.binding.setSurfaceSize(const Size(1024, 720));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final palette = FtermOverlayPalette.fromTerminalTheme(ws.activeTerminalTheme);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: FtermSettingsOverlay(
            workspace: ws,
            palette: palette,
            onOpenUrl: (_) async => true,
            isWeb: isWeb,
            onPickTlsCaFile:
                onPickTlsCaFile ?? ({initialDirectory}) async => null,
            platformOverride: platformOverride,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('FtermConnectionsSettingsTab', () {
    testWidgets(
      'renders desktop master-detail with Blender controls only, adds/edits/deletes profiles, picks TLS CA, switches IAP modes, and preserves connections on Reset All',
      (tester) async {
        final harness = AppThreeWayWsHarness();
        addTearDown(harness.dispose);
        final storage = _MemStorage();
        final ws = _createWorkspace(
          storage: storage,
          isDesktop: true,
          harness: harness,
        );
        addTearDown(ws.dispose);

        ws.openSettingsOverlay(initialSection: .connections);
        await _pumpSettingsOverlay(
          tester,
          ws,
          onPickTlsCaFile: ({initialDirectory}) async => '/certs/corp-ca.pem',
        );

        expect(
          find.byKey(const ValueKey('connections-desktop-master-detail')),
          findsOneWidget,
        );
        expectNoMaterialControls(
          find.byType(FtermSettingsOverlay),
          context: 'connections desktop view',
        );

        // Add a new profile with emoji, TLS CA picker, IAP mode, and default share.
        await tester.tap(find.byKey(const ValueKey('connections-add-button')));
        await tester.pump();

        await tester.enterText(
          find.byKey(const ValueKey('connections-name-field')),
          'Prod GCP',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-emoji-field')),
          '☁️extra',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'wss://prod.example.com/v1/client',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-client-token-field')),
          harness.token,
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-caster-token-field')),
          'caster-secret',
        );

        await tester.ensureVisible(
          find.byKey(const ValueKey('connections-tls-ca-browse')),
        );
        await tester.tap(
          find.byKey(const ValueKey('connections-tls-ca-browse')),
        );
        await tester.pump();
        final caField = tester.widget<TextField>(
          find.byKey(const ValueKey('connections-tls-ca-field')),
        );
        expect(caField.controller?.text, equals('/certs/corp-ca.pem'));

        // Toggle IAP Service Account mode and check auto-detected hint.
        await tester.ensureVisible(
          find.byKey(const ValueKey('connections-iap-mode-sa')),
        );
        await tester.tap(find.byKey(const ValueKey('connections-iap-mode-sa')));
        await tester.pump();
        expect(
          find.text('Auto-detected: /usr/local/bin/gcloud'),
          findsOneWidget,
        );
        expectNoMaterialControls(
          find.byType(FtermSettingsOverlay),
          context: 'connections IAP SA mode',
        );

        // Switch back to None so Save works without dialing gcloud.
        await tester.tap(
          find.byKey(const ValueKey('connections-iap-mode-none')),
        );
        await tester.pump();

        // Mark Default share relay and Save (without connecting).
        await tester.ensureVisible(
          find.byKey(const ValueKey('connections-default-share-checkbox')),
        );
        await tester.tap(
          find.byKey(const ValueKey('connections-default-share-checkbox')),
        );
        await tester.pump();

        await tester.ensureVisible(
          find.byKey(const ValueKey('connections-save-button')),
        );
        await tester.tap(find.byKey(const ValueKey('connections-save-button')));
        await tester.pump();

        expect(ws.relayManager.connections, hasLength(1));
        final saved = ws.relayManager.connections.single;
        expect(saved.profile.name, equals('Prod GCP'));
        expect(saved.profile.emoji, equals('☁️'));
        expect(saved.profile.tlsCaPath, equals('/certs/corp-ca.pem'));
        expect(ws.relayManager.defaultShareConnectionId, equals(saved.id));

        // Reset All to Defaults preserves saved relay connections!
        ws.resetSettingsToDefaults();
        await tester.pump();
        expect(ws.relayManager.connections, hasLength(1));
        expect(
          loadStoredRelayConnections(storage).connections.single.name,
          equals('Prod GCP'),
        );

        // Delete removes the profile cleanly.
        await tester.ensureVisible(
          find.byKey(const ValueKey('connections-delete-button')),
        );
        await tester.tap(
          find.byKey(const ValueKey('connections-delete-button')),
        );
        await tester.pump();
        expect(ws.relayManager.connections, isEmpty);
      },
    );

    testWidgets(
      'supports Save as Profile on cliEphemeral connections and compact Settings search jump card',
      (tester) async {
        final storage = _MemStorage();
        final ws = _createWorkspace(storage: storage, isDesktop: true);
        addTearDown(ws.dispose);

        ws.relayManager.registerRuntimeConnection(
          const RelayConnectionProfile(
            id: RelayConnectionId('cli-1'),
            name: 'CLI Relay',
            serverUrl: 'ws://127.0.0.1:8420/v1/client',
          ),
          source: .cliEphemeral,
        );

        ws.openSettingsOverlay(initialSection: .interface);
        await _pumpSettingsOverlay(tester, ws);

        // Search "IAP" renders compact intrinsic-height card without layout error.
        await tester.enterText(
          find.byKey(const ValueKey('settings-search-field')),
          'IAP',
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('settings-connections-open-section')),
          findsOneWidget,
        );

        // Jumping to Connections reveals the cliEphemeral entry and Save as Profile button.
        await tester.tap(
          find.byKey(const ValueKey('settings-connections-open-section')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-promote-profile')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('connections-promote-profile')),
        );
        await tester.pump();
        expect(
          ws.relayManager.connections.single.source,
          equals(RelayConnectionSource.saved),
        );
      },
    );

    testWidgets(
      'renders single-origin compact form on Web without Add Connection button',
      (tester) async {
        final storage = _MemStorage();
        final ws = _createWorkspace(storage: storage, isDesktop: false);
        addTearDown(ws.dispose);

        ws.openSettingsOverlay(initialSection: .connections);
        await _pumpSettingsOverlay(tester, ws, isWeb: true);

        expect(
          find.byKey(const ValueKey('connections-web-view')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('connections-add-button')),
          findsNothing,
        );
        expectNoMaterialControls(
          find.byType(FtermSettingsOverlay),
          context: 'connections web view',
        );
      },
    );

    test('ConnectionEmojiCatalog maintains unique single-grapheme entries, dev-alias search, and OS hints', () {
      final seen = <String>{};
      final categories = <ConnectionEmojiCategory>{};
      for (final entry in ConnectionEmojiCatalog.entries) {
        expect(
          RelayConnectionProfile.normalizeEmoji(entry.emoji),
          equals(entry.emoji),
          reason: '${entry.name} (${entry.emoji}) must be a single grapheme',
        );
        expect(
          seen.add(entry.emoji),
          isTrue,
          reason: 'Duplicate emoji in catalog: ${entry.emoji}',
        );
        categories.add(entry.category);
      }
      expect(categories, equals(ConnectionEmojiCategory.values.toSet()));

      expect(
        ConnectionEmojiCatalog.search(query: 'docker').map((e) => e.emoji),
        contains('🐳'),
      );
      expect(
        ConnectionEmojiCatalog.search(query: 'linux').map((e) => e.emoji),
        contains('🐧'),
      );
      expect(
        ConnectionEmojiCatalog.search(query: 'lock tls').map((e) => e.emoji),
        contains('🔒'),
      );
      expect(
        ConnectionEmojiCatalog.search(
          query: 'apple',
          category: .fruit,
        ).map((e) => e.emoji),
        contains('🍎'),
      );
      expect(
        ConnectionEmojiCatalog.search(
          query: 'island',
          category: .places,
        ).map((e) => e.emoji),
        contains('🏝️'),
      );
      expect(ConnectionEmojiCatalog.search(query: 'nonexistent-xyz'), isEmpty);
      expect(
        ConnectionEmojiCatalog.osEmojiShortcutHint(
          isMacOs: false,
          isWindows: true,
        ),
        contains('Win + .'),
      );
      expect(
        ConnectionEmojiCatalog.osEmojiShortcutHint(
          isMacOs: true,
          isWindows: false,
        ),
        contains('Ctrl + ⌘ + Space'),
      );
      expect(
        ConnectionEmojiCatalog.osEmojiShortcutHint(
          isMacOs: false,
          isWindows: false,
        ),
        contains('Ctrl + .'),
      );
    });

    testWidgets(
      'clicking Tab Emoji opens searchable Blender emoji picker with categories, OS shortcut hint, selection, and clear',
      (tester) async {
        final storage = _MemStorage();
        final ws = _createWorkspace(storage: storage, isDesktop: true);
        addTearDown(ws.dispose);

        ws.openSettingsOverlay(initialSection: .connections);
        await _pumpSettingsOverlay(
          tester,
          ws,
          platformOverride: TargetPlatform.windows,
        );

        await tester.tap(find.byKey(const ValueKey('connections-add-button')));
        await tester.pump();

        expect(
          find.byKey(const ValueKey('connections-emoji-picker-panel')),
          findsNothing,
        );

        // Tapping the Tab Emoji text field opens the searchable picker with Windows OS hint.
        await tester.tap(find.byKey(const ValueKey('connections-emoji-field')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-emoji-picker-panel')),
          findsOneWidget,
        );
        expect(find.text('More emojis: Win + .'), findsOneWidget);
        expectNoMaterialControls(
          find.byType(FtermSettingsOverlay),
          context: 'connections emoji picker open',
        );

        // Search by dev keyword ('docker') filters to the whale emoji.
        await tester.enterText(
          find.byKey(const ValueKey('connections-emoji-search-field')),
          'docker',
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-emoji-option-🐳')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('connections-emoji-option-🍎')),
          findsNothing,
        );

        // Empty match surfaces OS emoji picker fallback hint cleanly.
        await tester.enterText(
          find.byKey(const ValueKey('connections-emoji-search-field')),
          'zzz-no-match',
        );
        await tester.pump();
        expect(find.textContaining('No matching emojis'), findsOneWidget);

        // Clear search and filter by Fruit category -> Apple appears.
        await tester.tap(
          find.byKey(const ValueKey('connections-emoji-search-clear')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('connections-emoji-cat-fruit')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-emoji-option-🍎')),
          findsOneWidget,
        );

        // Selecting an emoji populates the field and collapses the picker.
        await tester.tap(
          find.byKey(const ValueKey('connections-emoji-option-🍎')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-emoji-picker-panel')),
          findsNothing,
        );
        final emojiField = tester.widget<TextField>(
          find.byKey(const ValueKey('connections-emoji-field')),
        );
        expect(emojiField.controller?.text, equals('🍎'));

        // Re-opening via the emoji button exposes Clear and wipes the emoji.
        await tester.tap(
          find.byKey(const ValueKey('connections-emoji-picker-button')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-emoji-clear')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('connections-emoji-clear')));
        await tester.pump();
        expect(emojiField.controller?.text, isEmpty);
      },
    );

    testWidgets(
      'guards unsaved connection edits on Done, Escape, sidebar switch, and connection switch with Save / Discard / Keep Editing',
      (tester) async {
        final storage = _MemStorage();
        saveStoredRelayConnections(
          storage,
          const RelayConnectionsStore(
            connections: <RelayConnectionProfile>[
              RelayConnectionProfile(
                id: RelayConnectionId('prod'),
                name: 'Prod',
                serverUrl: 'wss://prod.example.com/v1/client',
              ),
              RelayConnectionProfile(
                id: RelayConnectionId('staging'),
                name: 'Staging',
                serverUrl: 'wss://staging.example.com/v1/client',
              ),
            ],
          ),
        );
        final ws = _createWorkspace(storage: storage, isDesktop: true);
        addTearDown(ws.dispose);

        ws.openSettingsOverlay(initialSection: .connections);
        await _pumpSettingsOverlay(tester, ws);

        // Unmodified: clicking Done closes Settings immediately without prompting.
        expect(find.text('Changes save automatically'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('settings-done')));
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.none));

        // Re-open Connections and edit Name without saving.
        ws.openSettingsOverlay(initialSection: .connections);
        await _pumpSettingsOverlay(tester, ws);
        await tester.enterText(
          find.byKey(const ValueKey('connections-name-field')),
          'Prod Edited',
        );
        await tester.pump();
        expect(find.text('Unsaved connection changes'), findsOneWidget);

        // 1. Clicking Done prompts Save / Discard / Keep Editing instead of closing.
        await tester.tap(find.byKey(const ValueKey('settings-done')));
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.settings));
        expect(
          find.byKey(const ValueKey('connections-unsaved-dialog')),
          findsOneWidget,
        );
        expectNoMaterialControls(
          find.byType(FtermSettingsOverlay),
          context: 'connections unsaved banner',
        );

        // Keep Editing keeps edits intact and stays on Connections.
        await tester.tap(
          find.byKey(const ValueKey('connections-unsaved-cancel')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-unsaved-dialog')),
          findsNothing,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('connections-name-field')),
              )
              .controller
              ?.text,
          equals('Prod Edited'),
        );

        // 2. Escape via requestDismissOverlay also opens the confirmation banner.
        ws.requestDismissOverlay();
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.settings));
        expect(
          find.byKey(const ValueKey('connections-unsaved-dialog')),
          findsOneWidget,
        );
        // Pressing Escape again dismisses the confirmation banner (Keep Editing).
        ws.requestDismissOverlay();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-unsaved-dialog')),
          findsNothing,
        );

        // 3. Switching to another connection in the rail while dirty prompts,
        // and Discard reverts the edit before switching.
        await tester.tap(
          find.byKey(const ValueKey('connections-item-staging')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-unsaved-dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('connections-unsaved-discard')),
        );
        await tester.pump();
        expect(
          ws.relayManager
              .connectionById(const RelayConnectionId('prod'))!
              .profile
              .name,
          equals('Prod'),
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('connections-name-field')),
              )
              .controller
              ?.text,
          equals('Staging'),
        );

        // 4. Edit Staging and click Done -> Save & Continue persists and closes Settings.
        await tester.enterText(
          find.byKey(const ValueKey('connections-name-field')),
          'Staging Updated',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('settings-done')));
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('connections-unsaved-save')),
        );
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.none));
        expect(
          ws.relayManager
              .connectionById(const RelayConnectionId('staging'))!
              .profile
              .name,
          equals('Staging Updated'),
        );
      },
    );

    testWidgets(
      'Pass 1 regressions: search card skips gcloud probe, search/sidebar respect dirty guard without locked-tree crash, FormatException is clean, Save & Reconnect retries authFailed, and Web URL switch closes old tabs',
      (tester) async {
        // 1. B-L3: Settings search card must not synchronously probe gcloud.
        var gcloudProbes = 0;
        final storage = _MemStorage();
        saveStoredRelayConnections(
          storage,
          const RelayConnectionsStore(
            connections: <RelayConnectionProfile>[
              RelayConnectionProfile(
                id: RelayConnectionId('prod'),
                name: 'Prod',
                serverUrl: 'wss://prod.example/v1/client',
                clientToken: 'tok-prod',
                autoConnect: false,
              ),
            ],
          ),
        );
        final ws = _createWorkspace(
          storage: storage,
          isDesktop: true,
          gcloudPathProber: () {
            gcloudProbes += 1;
            return '/usr/bin/gcloud';
          },
        );
        addTearDown(ws.dispose);
        ws.openSettingsOverlay(initialSection: .interface);
        await _pumpSettingsOverlay(tester, ws);
        await tester.enterText(
          find.byKey(const ValueKey('settings-search-field')),
          'IAP',
        );
        await tester.pump();
        expect(gcloudProbes, equals(0));

        // Clear search and navigate to Connections -> now gcloud probe runs once.
        await tester.enterText(
          find.byKey(const ValueKey('settings-search-field')),
          '',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-connections')),
        );
        await tester.pump();
        expect(gcloudProbes, equals(1));

        // 2. B-H1 & B-H2: Dirty Connections + typing in search prompts instead of
        // silently unmounting and throwing setState-on-locked-tree.
        await tester.enterText(
          find.byKey(const ValueKey('connections-name-field')),
          'Prod Edited',
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('settings-search-field')),
          'font',
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('connections-unsaved-dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('connections-unsaved-cancel')),
        );
        await tester.pump();
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('connections-name-field')),
              )
              .controller
              ?.text,
          equals('Prod Edited'),
        );

        // Sidebar switch while dirty also prompts, and Discard cleanly unmounts
        // without throwing setState-on-locked-tree.
        await tester.tap(find.byKey(const ValueKey('settings-tab-interface')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-unsaved-dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('connections-unsaved-discard')),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        // 3. B-L4: Validation errors unwrap FormatException cleanly.
        await tester.tap(
          find.byKey(const ValueKey('settings-tab-connections')),
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'ftp://invalid-scheme.example',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('connections-save-button')));
        await tester.pump();
        expect(find.textContaining('ws://'), findsOneWidget);
        expect(find.textContaining('FormatException:'), findsNothing);

        // Discard invalid edit before exiting.
        await tester.tap(find.byKey(const ValueKey('settings-done')));
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('connections-unsaved-discard')),
        );
        await tester.pump();

        // 4. A-M2: Save & Reconnect retries an authFailed connection even when
        // fields are unchanged.
        final authHarness = AppThreeWayWsHarness(token: 'correct-token');
        addTearDown(authHarness.dispose);
        var dialCount = 0;
        final authStorage = _MemStorage();
        saveStoredRelayConnections(
          authStorage,
          const RelayConnectionsStore(
            connections: <RelayConnectionProfile>[
              RelayConnectionProfile(
                id: RelayConnectionId('auth-1'),
                name: 'Auth Relay',
                serverUrl: 'wss://auth.example/v1/client',
                clientToken: 'wrong-token',
                autoConnect: false,
              ),
            ],
          ),
        );
        final authWs = FtermWorkspaceController(
          launchConfig: CastLaunchConfig(promptForConnection: false),
          relayRepositoryFactory:
              ({
                required CastEndpoint endpoint,
                required IapTokenProvider? iapTokenProvider,
                required String? tlsCaPath,
                required void Function(Object error) onConnectError,
              }) {
                WsClientTransport buildTransport(
                  CastEndpoint ep, {
                  IapTokenProvider? iapTokenProvider,
                  String? tlsCaPath,
                }) => WsClientTransport(
                  serverUri: ep.serverUri,
                  token: ep.token,
                  channelFactory: () async {
                    dialCount += 1;
                    return authHarness.openClientChannel();
                  },
                );
                return CastClientRepository(
                  transport: buildTransport(endpoint),
                  transportFactory: buildTransport,
                  enableReconnect: false,
                  onConnectError: onConnectError,
                );
              },
          localHostDriver: _FakeDesktopDriver(),
          audioController: FtermAudioController(
            requireUserGesture: false,
            engineFactory: null,
          ),
          storage: authStorage,
          resizeDebounce: Duration.zero,
        );
        addTearDown(authWs.dispose);
        await authWs.connectConnection(const RelayConnectionId('auth-1'));
        await tester.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(seconds: 3));
          while (authWs.relayManager
                      .connectionById(const RelayConnectionId('auth-1'))
                      ?.connectionState !=
                  ClientConnectionState.authFailed &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        expect(dialCount, equals(1));
        authWs.openSettingsOverlay(initialSection: .connections);
        await _pumpSettingsOverlay(tester, authWs);
        await tester.tap(
          find.byKey(const ValueKey('connections-save-connect-button')),
        );
        await tester.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(seconds: 3));
          while (dialCount < 2 && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        expect(dialCount, greaterThanOrEqualTo(2));

        // 5. A-H5 / B-H4: Web URL switch via Connections tab routes through
        // saveConnectionProfile and closes Relay A's open remote tabs.
        final harnessA = AppThreeWayWsHarness(token: 'tok-a');
        final harnessB = AppThreeWayWsHarness(token: 'tok-b');
        addTearDown(harnessA.dispose);
        addTearDown(harnessB.dispose);
        await tester.runAsync(() async {
          await harnessA.startCaster(id: 'sess-a', title: 'Alpha Shell');
          await harnessB.startCaster(id: 'sess-b', title: 'Beta Shell');
        });
        final webWs = FtermWorkspaceController(
          launchConfig: CastLaunchConfig(
            serverUri: Uri.parse('wss://relay-a.test/v1/client'),
            token: 'tok-a',
          ),
          relayRepositoryFactory:
              ({
                required CastEndpoint endpoint,
                required IapTokenProvider? iapTokenProvider,
                required String? tlsCaPath,
                required void Function(Object error) onConnectError,
              }) {
                WsClientTransport buildTransport(
                  CastEndpoint ep, {
                  IapTokenProvider? iapTokenProvider,
                  String? tlsCaPath,
                }) {
                  final target = ep.serverUri.host == 'relay-a.test'
                      ? harnessA
                      : harnessB;
                  return WsClientTransport(
                    serverUri: ep.serverUri,
                    token: ep.token,
                    channelFactory: target.openClientChannel,
                  );
                }

                return CastClientRepository(
                  transport: buildTransport(endpoint),
                  transportFactory: buildTransport,
                  enableReconnect: false,
                  onConnectError: onConnectError,
                );
              },
          localHostDriver: _StubWebDriver(),
          audioController: FtermAudioController(
            requireUserGesture: false,
            engineFactory: null,
          ),
          storage: _MemStorage(),
          resizeDebounce: Duration.zero,
        );
        addTearDown(webWs.dispose);
        await tester.runAsync(() async {
          await webWs.start();
          final deadline = DateTime.now().add(const Duration(seconds: 3));
          while (webWs.tabs.isEmpty && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        expect(
          webWs.panes.values.map((p) => p.remoteSessionRef?.sessionId.value),
          contains('sess-a'),
        );

        webWs.openSettingsOverlay(initialSection: .connections);
        await _pumpSettingsOverlay(tester, webWs, isWeb: true);
        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'wss://relay-b.test/v1/client',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-client-token-field')),
          'tok-b',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('connections-save-connect-button')),
        );
        await tester.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(seconds: 3));
          while (!webWs.panes.values.any(
                (p) => p.remoteSessionRef?.sessionId.value == 'sess-b',
              ) &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        final openIds = <String?>[
          for (final pane in webWs.panes.values)
            pane.remoteSessionRef?.sessionId.value,
        ];
        expect(openIds, contains('sess-b'));
        expect(openIds, isNot(contains('sess-a')));
      },
    );

    testWidgets(
      'Fresh-review regression H1: deleting the last profile while dirty clears controllers and dismisses unsaved banner without resurrecting profile',
      (tester) async {
        final storage = _MemStorage();
        saveStoredRelayConnections(
          storage,
          const RelayConnectionsStore(
            connections: <RelayConnectionProfile>[
              RelayConnectionProfile(
                id: RelayConnectionId('sole-prod'),
                name: 'Sole Prod',
                serverUrl: 'wss://sole.example/v1/client',
                clientToken: 'secret-token',
                autoConnect: false,
              ),
            ],
          ),
        );
        final ws = _createWorkspace(storage: storage, isDesktop: true);
        addTearDown(ws.dispose);
        ws.openSettingsOverlay(initialSection: .connections);
        await _pumpSettingsOverlay(tester, ws);

        // Make form dirty and trigger the unsaved-changes banner via Done.
        await tester.enterText(
          find.byKey(const ValueKey('connections-name-field')),
          'Sole Prod Edited',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('settings-done')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-unsaved-dialog')),
          findsOneWidget,
        );

        // Delete the sole connection while the unsaved banner is open.
        await tester.tap(
          find.byKey(const ValueKey('connections-delete-button')),
        );
        await tester.pumpAndSettle();

        expect(ws.relayManager.connections, isEmpty);
        expect(
          find.byKey(const ValueKey('connections-unsaved-dialog')),
          findsNothing,
        );

        // Clicking Done now closes Settings directly and never resurrects the deleted profile.
        await tester.tap(find.byKey(const ValueKey('settings-done')));
        await tester.pump();
        expect(ws.activeOverlay, equals(FtermOverlay.none));
        expect(ws.relayManager.connections, isEmpty);

        // Homeostasis L1: bare loopback host ('localhost:8420') enables Default Share
        // checkbox immediately in preview before saving.
        ws.openSettingsOverlay(initialSection: .connections);
        await _pumpSettingsOverlay(tester, ws);
        await tester.tap(find.byKey(const ValueKey('connections-add-button')));
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'localhost:8420',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('connections-default-share-checkbox')),
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('connections-save-button')));
        await tester.pumpAndSettle();
        expect(ws.relayManager.defaultShareConnectionId, isNotNull);
      },
    );
  });
}
