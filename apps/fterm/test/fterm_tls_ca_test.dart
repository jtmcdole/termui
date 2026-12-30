@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/desktop_launch_env.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fterm_app.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:fterm/src/workspace/local_host_driver_io.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:path/path.dart' as p;
import 'package:termui/termui.dart' show TerminalBrightness;
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show CastClientRepository, WsClientTransport;
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
import 'package:termui_pty/termui_pty.dart'
    show PtyRouter, PtyRouterSession, RoutedPtyBackend, TerminalPort;

import 'support/app_three_way_harness.dart';

const String _testCaCertPem = '''
-----BEGIN CERTIFICATE-----
MIIBdTCCARygAwIBAgIUd20XIDGCYoaYndh7bBdAyofd3ZowCgYIKoZIzj0EAwIw
GTEXMBUGA1UEAwwOVGVybVVJIFRlc3QgQ0EwHhcNMjYxMjA2MDYzODM5WhcNMzYx
MjAzMDYzODM5WjAZMRcwFQYDVQQDDA5UZXJtVUkgVGVzdCBDQTBZMBMGByqGSM49
AgEGCCqGSM49AwEHA0IABCNCldQSKLrWljdZREUGNo8hppCgFrPo4rVPh1brBPGl
dO9rj+9HsSuiz9qB6qlNNHV5i9D1P5c9Ds19CluD6hKjQjBAMA8GA1UdEwEB/wQF
MAMBAf8wDgYDVR0PAQH/BAQDAgEGMB0GA1UdDgQWBBSYLlEvj4PJYiv2BTK4urSg
PxscVzAKBggqhkjOPQQDAgNHADBEAiA5fEVFjjzjxl2ttIBVbLaFxKDIf7hySBMA
gcIJA8iEowIgZ2DK70uGzF53Tn7ZvAgPiR59t9TBUS1b7NHGT7727i0=
-----END CERTIFICATE-----
''';

const String _testServerCertPem = '''
-----BEGIN CERTIFICATE-----
MIIBwjCCAWigAwIBAgIUZh3UjVUnR7vwti6jowUm8A5wQEMwCgYIKoZIzj0EAwIw
GTEXMBUGA1UEAwwOVGVybVVJIFRlc3QgQ0EwHhcNMjYxMjA2MDYzODM5WhcNMjkw
MjEzMDYzODM5WjAUMRIwEAYDVQQDDAkxMjcuMC4wLjEwWTATBgcqhkjOPQIBBggq
hkjOPQMBBwNCAAQNZgi/FOMjbK7hUvsn3phdpeYO5BVuubBz9XbaA0QxnjjpNrIH
3Co5l6C+Rb6KgG/bdWSLEnKleElbguSNtSgfo4GSMIGPMAwGA1UdEwEB/wQCMAAw
DgYDVR0PAQH/BAQDAgeAMBMGA1UdJQQMMAoGCCsGAQUFBwMBMBoGA1UdEQQTMBGH
BH8AAAGCCWxvY2FsaG9zdDAdBgNVHQ4EFgQUPcckL7b4qAG40a+qWGFemXWKX1Qw
HwYDVR0jBBgwFoAUmC5RL4+DyWIr9gUyuLq0oD8bHFcwCgYIKoZIzj0EAwIDSAAw
RQIhANfs94bSLxyTGjXL0fXKW/Dz9oNZa5EFZnw0F9JW6DaDAiBFgD85foqPqKGz
PQ/TfiZUuMV6QHWDsP5TLV9XXRGB6w==
-----END CERTIFICATE-----
''';

const String _testServerKeyPem = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg/2OnKaKGLzPBMwJD
6Yl0kVK9f7qIBLwm8wVOu+RljDOhRANCAAQNZgi/FOMjbK7hUvsn3phdpeYO5BVu
ubBz9XbaA0QxnjjpNrIH3Co5l6C+Rb6KgG/bdWSLEnKleElbguSNtSgf
-----END PRIVATE KEY-----
''';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('RelayCredentials and CastLaunchConfig TLS CA', () {
    test('RelayCredentials round-trips tlsCaPath and preserves legacy JSON compatibility', () {
      expect(RelayCredentials.empty.tlsCaPath, isEmpty);
      expect(RelayCredentials.empty.isEmpty, isTrue);

      const caOnly = RelayCredentials(tlsCaPath: '/certs/ca.pem');
      expect(caOnly.isEmpty, isFalse);

      const full = RelayCredentials(
        serverUrl: 'wss://relay.lan/v1/client',
        clientToken: 'viewer-tok',
        casterToken: 'caster-tok',
        iapServiceAccount: 'sa@proj.iam.gserviceaccount.com',
        iapKeyFilePath: '/keys/sa.json',
        gcloudPath: '/usr/local/bin/gcloud',
        tlsCaPath: '/etc/ssl/custom-ca.pem',
      );
      final decoded = RelayCredentials.fromJsonString(full.toJsonString());
      expect(decoded, equals(full));
      expect(decoded.hashCode, equals(full.hashCode));
      expect(decoded.tlsCaPath, equals('/etc/ssl/custom-ca.pem'));

      final legacy = RelayCredentials.fromJsonString(
        jsonEncode(<String, Object?>{
          'serverUrl': 'wss://legacy.example/v1/client',
          'clientToken': 'old-tok',
        }),
      );
      expect(legacy.tlsCaPath, isEmpty);
    });

    test('CastLaunchConfig defaults tlsCaPath to empty and stores explicit tlsCaPath', () {
      final defaultCfg = CastLaunchConfig();
      expect(defaultCfg.tlsCaPath, isEmpty);

      final explicitCfg = CastLaunchConfig(tlsCaPath: '/certs/lan-ca.pem');
      expect(explicitCfg.tlsCaPath, equals('/certs/lan-ca.pem'));

      final envWithoutServer = CastLaunchConfig.fromEnvironmentAndUri(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
      );
      expect(
        envWithoutServer.serverUri,
        equals(CastLaunchConfig.defaultServerUri),
      );
      expect(envWithoutServer.tlsCaPath, isEmpty);

      final envWithServer = CastLaunchConfig.fromEnvironmentAndUri(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        envServerUrl: 'wss://relay.lan/v1/client',
      );
      expect(envWithServer.tlsCaPath, isEmpty);
    });

    test('desktop_launch_env parses --tls-ca and TERMUI_CAST_TLS_CA, canonicalizes relaunchArgs, and guards ws://', () {
      final desktopBase = Uri.parse('file:///Users/dev/fterm/');

      // Env-only TERMUI_CAST_TLS_CA without --server keeps default ws:// non-fatal
      // and is not dropped by resolveCastLaunchConfig's early return.
      final envOnlyDefaultWs = resolveCastLaunchConfig(
        baseUri: desktopBase,
        environment: const {'TERMUI_CAST_TLS_CA': './certs/env-ca.pem'},
        canonicalizePath: (raw) => '/abs/${raw.replaceFirst('./', '')}',
      );
      expect(
        envOnlyDefaultWs.serverUri,
        equals(CastLaunchConfig.defaultServerUri),
      );
      expect(envOnlyDefaultWs.tlsCaPath, equals('/abs/certs/env-ca.pem'));
      expect(envOnlyDefaultWs.relaunchArgs, isEmpty);

      // Env fallback with wss:// server omits --tls-ca from relaunchArgs.
      final envWithWss = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const ['--server=wss://relay.lan/v1/client'],
        environment: const {'TERMUI_CAST_TLS_CA': './certs/env-ca.pem'},
        canonicalizePath: (raw) => '/abs/${raw.replaceFirst('./', '')}',
      );
      expect(envWithWss.tlsCaPath, equals('/abs/certs/env-ca.pem'));
      expect(
        envWithWss.relaunchArgs,
        equals(const ['--server', 'wss://relay.lan/v1/client']),
      );

      // CLI --tls-ca overrides env, canonicalizes path, and forwards in relaunchArgs.
      final cliOverride = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const [
          '--server',
          'wss://relay.lan/v1/client',
          '--tls-ca',
          '~/ca/lan.pem',
        ],
        environment: const {'TERMUI_CAST_TLS_CA': '/ignored/env-ca.pem'},
        canonicalizePath: (raw) => '/home/dev/${raw.replaceFirst('~/', '')}',
      );
      expect(cliOverride.tlsCaPath, equals('/home/dev/ca/lan.pem'));
      expect(
        cliOverride.relaunchArgs,
        equals(const [
          '--server',
          'wss://relay.lan/v1/client',
          '--tls-ca',
          '/home/dev/ca/lan.pem',
        ]),
      );

      // Equals syntax --tls-ca=... also works.
      final equalsCli = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const [
          '--server=wss://relay.lan/v1/client',
          '--tls-ca=./local-ca.pem',
        ],
        environment: const {},
        canonicalizePath: (raw) => '/work/${raw.replaceFirst('./', '')}',
      );
      expect(equalsCli.tlsCaPath, equals('/work/local-ca.pem'));
      expect(
        equalsCli.relaunchArgs,
        equals(const [
          '--server',
          'wss://relay.lan/v1/client',
          '--tls-ca',
          '/work/local-ca.pem',
        ]),
      );

      // Explicit CLI --tls-ca rejects both explicit ws:// and default ws://.
      expect(
        () => resolveCastLaunchConfig(
          baseUri: desktopBase,
          args: const [
            '--server=ws://127.0.0.1:8420/v1/client',
            '--tls-ca=/certs/ca.pem',
          ],
          environment: const {},
          canonicalizePath: (raw) => raw,
        ),
        throwsFormatException,
      );
      expect(
        () => resolveCastLaunchConfig(
          baseUri: desktopBase,
          args: const ['--tls-ca=/certs/ca.pem'],
          environment: const {},
          canonicalizePath: (raw) => raw,
        ),
        throwsFormatException,
      );

      // Blank --tls-ca throws FormatException; blank env var is ignored.
      expect(
        () => resolveCastLaunchConfig(
          baseUri: desktopBase,
          args: const ['--server=wss://relay.lan/v1/client', '--tls-ca=   '],
          environment: const {},
          canonicalizePath: (raw) => raw,
        ),
        throwsFormatException,
      );
      final blankEnv = resolveCastLaunchConfig(
        baseUri: desktopBase,
        environment: const {'TERMUI_CAST_TLS_CA': '   '},
        canonicalizePath: (raw) => raw,
      );
      expect(blankEnv.tlsCaPath, isEmpty);
    });
  });

  group('FtermApp and FtermWorkspaceController TLS CA propagation', () {
    testWidgets(
      'FtermApp forwards tlsCaPath only on wss:// and stays safe with ambient CA on ws://',
      (tester) async {
        final harness = AppThreeWayWsHarness();
        addTearDown(harness.dispose);

        late FtermWorkspaceController wssWs;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(
              serverUri: Uri.parse('wss://relay.lan:8443/v1/client'),
              token: 'tok',
              tlsCaPath: '/certs/lan-ca.pem',
            ),
            channelFactory: harness.openClientChannel,
            localHostDriver: _StubDesktopDriver(),
            audioControllerFactory: () =>
                FtermAudioController(requireUserGesture: false),
            settingsStorage: _InMemorySettingsStorage(),
            onWorkspaceCreated: (ws) => wssWs = ws,
            deferStartupForWindowBoundsOverride: false,
          ),
        );
        await settleCastApp(tester);
        expect(
          wssWs.repository.transport.tlsCaPath,
          equals('/certs/lan-ca.pem'),
        );
        expect(
          wssWs.relayManager.connections.single.profile.tlsCaPath,
          equals('/certs/lan-ca.pem'),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await settleCastApp(tester);

        late FtermWorkspaceController wsWs;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(
              serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
              token: 'tok',
              tlsCaPath: '/certs/ambient-ca.pem',
            ),
            channelFactory: harness.openClientChannel,
            localHostDriver: _StubDesktopDriver(),
            audioControllerFactory: () =>
                FtermAudioController(requireUserGesture: false),
            settingsStorage: _InMemorySettingsStorage(),
            onWorkspaceCreated: (ws) => wsWs = ws,
            deferStartupForWindowBoundsOverride: false,
          ),
        );
        await settleCastApp(tester);
        expect(wsWs.repository.transport.tlsCaPath, isNull);
        expect(
          wsWs.relayManager.connections.single.profile.tlsCaPath,
          equals('/certs/ambient-ca.pem'),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await settleCastApp(tester);
      },
    );

    test('hydrates saved tlsCaPath in _startInitialRelayConnection, supports ws<->wss transitions, and propagates to LocalPaneHost shares', () async {
      final storage = _InMemorySettingsStorage();
      saveStoredRelayCredentials(
        storage,
        const RelayCredentials(
          serverUrl: 'wss://saved.lan:8443/v1/client',
          clientToken: 'saved-viewer',
          casterToken: 'saved-caster',
          tlsCaPath: '/saved/ca.pem',
        ),
      );

      final harness = AppThreeWayWsHarness();
      addTearDown(harness.dispose);
      final driver = _FakeDesktopHostDriver();

      // Match launchConfig serverUri & token to saved credentials while leaving
      // launchConfig.tlsCaPath empty so tlsCaChanged alone triggers reconnect.
      final ws = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(
          serverUri: Uri.parse('wss://saved.lan:8443/v1/client'),
          token: 'saved-viewer',
        ),
        repository: CastClientRepository(
          transport: WsClientTransport(
            serverUri: Uri.parse('wss://saved.lan:8443/v1/client'),
            token: 'saved-viewer',
            channelFactory: harness.openClientChannel,
          ),
          enableReconnect: false,
        ),
        localHostDriver: driver,
        audioController: FtermAudioController(requireUserGesture: false),
        storage: storage,
        resizeDebounce: Duration.zero,
      );
      addTearDown(ws.dispose);

      final savedConn = ws.relayManager.connections.single;
      expect(savedConn.profile.tlsCaPath, equals('/saved/ca.pem'));

      await ws.start();
      expect(ws.repository.transport.tlsCaPath, equals('/saved/ca.pem'));

      // Share propagation on wss:// passes saved CA to TlsShareConfigurablePaneHost.
      expect(await ws.togglePaneShare(), isTrue);
      final host = driver.hosts.single;
      expect(host.setCaCalls, equals(<String?>['/saved/ca.pem']));
      expect(
        host.lastShareServerUri,
        equals(Uri.parse('wss://saved.lan:8443/v1/caster')),
      );

      // Stop active share so we can test ws:// share clearing later.
      expect(await ws.togglePaneShare(), isTrue);

      // Plain LocalPaneHost fake (not implementing TlsShareConfigurablePaneHost) still works.
      final plainDriver = _PlainDesktopHostDriver();
      final plainWs = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(
          serverUri: Uri.parse('wss://saved.lan:8443/v1/client'),
          token: 'saved-viewer',
          casterToken: 'saved-caster',
          tlsCaPath: '/launch/ca.pem',
        ),
        repository: CastClientRepository(
          transport: WsClientTransport(
            serverUri: Uri.parse('wss://saved.lan:8443/v1/client'),
            token: 'saved-viewer',
            tlsCaPath: '/launch/ca.pem',
            channelFactory: harness.openClientChannel,
          ),
          enableReconnect: false,
        ),
        localHostDriver: plainDriver,
        audioController: FtermAudioController(requireUserGesture: false),
        storage: _InMemorySettingsStorage(),
        resizeDebounce: Duration.zero,
      );
      addTearDown(plainWs.dispose);
      await plainWs.start();
      expect(await plainWs.togglePaneShare(), isTrue);

      // saveConnectionProfile rejects explicit non-empty tlsCaPath on ws:// without mutating state.
      await expectLater(
        () => ws.saveConnectionProfile(
          savedConn.profile.copyWith(
            serverUrl: 'ws://127.0.0.1:8420/v1/client',
            clientToken: 'plain-tok',
            tlsCaPath: '/bad/ca.pem',
          ),
        ),
        throwsFormatException,
      );
      expect(
        ws.relayManager.connectionById(savedConn.id)!.profile.tlsCaPath,
        equals('/saved/ca.pem'),
      );
      expect(
        ws.activeRelayUri,
        equals(Uri.parse('wss://saved.lan:8443/v1/client')),
      );

      // Switching wss:// -> ws:// with cleared tlsCaPath succeeds without crashing,
      // clears transport.tlsCaPath, and clears host CA before startShare.
      await ws.saveConnectionProfile(
        savedConn.profile.copyWith(
          serverUrl: 'ws://127.0.0.1:8420/v1/client',
          clientToken: 'plain-tok',
          tlsCaPath: '',
        ),
      );
      expect(ws.repository.transport.tlsCaPath, isNull);
      expect(await ws.togglePaneShare(), isTrue);
      expect(host.setCaCalls.last, isNull);
      expect(await ws.togglePaneShare(), isTrue);

      // Switching ws:// -> wss:// with CA path restores active CA on transport.
      await ws.saveConnectionProfile(
        savedConn.profile.copyWith(
          serverUrl: 'wss://saved.lan:8443/v1/client',
          clientToken: 'saved-viewer',
          tlsCaPath: '/saved/ca.pem',
        ),
      );
      expect(ws.repository.transport.tlsCaPath, equals('/saved/ca.pem'));

      // Explicit empty tlsCaPath clears profile, transport, and storage.
      await ws.saveConnectionProfile(
        savedConn.profile.copyWith(
          serverUrl: 'wss://saved.lan:8443/v1/client',
          clientToken: 'saved-viewer',
          tlsCaPath: '',
        ),
      );
      expect(
        ws.relayManager.connectionById(savedConn.id)!.profile.tlsCaPath,
        isEmpty,
      );
      expect(ws.repository.transport.tlsCaPath, isNull);
      expect(
        loadStoredRelayConnections(storage).connections.single.tlsCaPath,
        isEmpty,
      );
    });

    test('IoLocalHostDriver pane host implements TlsShareConfigurablePaneHost and trusts private CA over wss://', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final tempDir = Directory.systemTemp.createTempSync('fterm_tls_share_');
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final caFile = File(p.join(tempDir.path, 'ca.pem'))
          ..writeAsStringSync(_testCaCertPem);
        final serverCertFile = File(p.join(tempDir.path, 'server.pem'))
          ..writeAsStringSync(_testServerCertPem);
        final serverKeyFile = File(p.join(tempDir.path, 'server.key'))
          ..writeAsStringSync(_testServerKeyPem);

        final serverCtx = await TlsServerConfig(
          certPath: serverCertFile.path,
          keyPath: serverKeyFile.path,
        ).buildSecurityContext();
        final httpServer = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          serverCtx,
        );
        addTearDown(() => httpServer.close(force: true));

        final registry = SessionRegistry();
        final relayHandler = WsRelayHandler(
          registry: registry,
          authenticator: TokenAuthenticator(
            casterToken: 'caster-secret',
            clientToken: 'client-secret',
          ),
        );
        addTearDown(() async {
          await relayHandler.close();
          await registry.close();
        });
        final sub = httpServer.listen((req) async {
          if (req.uri.path == '/v1/caster' &&
              WebSocketTransformer.isUpgradeRequest(req)) {
            final (:channel, :closeWithCode) = await upgradeCastWebSocket(req);
            relayHandler.attachCasterChannel(
              channel,
              closeWithCode: closeWithCode,
            );
            return;
          }
          req.response.statusCode = req.method == 'HEAD'
              ? HttpStatus.noContent
              : HttpStatus.notFound;
          await req.response.close();
        });
        addTearDown(sub.cancel);

        final driver = IoLocalHostDriver(
          backendFactory: ({
            required executable,
            required arguments,
            required initialCols,
            required initialRows,
            required pixelWidth,
            required pixelHeight,
            workingDirectory,
            environment,
            required readBufferSize,
          }) => _FakeRoutedBackend(),
          downloadConPty: false,
        );
        addTearDown(driver.dispose);

        final host = await driver.openShell(const LocalShellConfig());
        expect(host, isA<TlsShareConfigurablePaneHost>());
        final tlsHost = host as TlsShareConfigurablePaneHost;
        tlsHost.setShareTlsCaPath(caFile.path);

        final sessionId = await host.startShare(
          serverUri: Uri.parse('wss://127.0.0.1:${httpServer.port}/v1/caster'),
          casterToken: 'caster-secret',
          title: 'TLS Share Shell',
        );

        await _waitUntil(() => registry.sessions.any((s) => s.id == sessionId));
        expect(registry.sessions.map((s) => s.id), contains(sessionId));
        await host.stopShare();
      }, _PassthroughHttpOverrides());
    });
  });

  group('Settings -> Connections TLS CA field', () {
    testWidgets(
      'shows pre-populated CA field on desktop, validates ws://, persists on wss://, and hides on Web',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final storage = _InMemorySettingsStorage();
        saveStoredRelayCredentials(
          storage,
          const RelayCredentials(
            serverUrl: 'wss://relay.lan:8443/v1/client',
            clientToken: 'saved-client',
            tlsCaPath: '/saved/ca.pem',
          ),
        );
        final harness = AppThreeWayWsHarness();
        addTearDown(harness.dispose);
        final desktopDriver = _FakeDesktopHostDriver();

        late FtermWorkspaceController desktopWs;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: true),
            channelFactory: harness.openClientChannel,
            localHostDriver: desktopDriver,
            audioControllerFactory: () =>
                FtermAudioController(requireUserGesture: false),
            settingsStorage: storage,
            onWorkspaceCreated: (ws) => desktopWs = ws,
            deferStartupForWindowBoundsOverride: false,
          ),
        );
        await settleCastApp(tester);

        desktopWs.openSettingsOverlay(initialSection: .connections);
        await tester.pump();

        final caFieldFinder = find.byKey(
          const ValueKey('connections-tls-ca-field'),
        );
        expect(caFieldFinder, findsOneWidget);
        final caField = tester.widget<TextField>(caFieldFinder);
        expect(caField.controller?.text, equals('/saved/ca.pem'));

        // Switching URL to ws:// while CA is non-empty shows validation error without mutating profile.
        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'ws://127.0.0.1:8420/v1/client',
        );
        final submitFinder = find.byKey(
          const ValueKey('connections-save-connect-button'),
        );
        await tester.ensureVisible(submitFinder);
        await tester.pump();
        await tester.tap(submitFinder);
        await tester.pump();
        expect(
          find.textContaining(
            'Custom TLS CA certificate requires a wss:// relay URL.',
          ),
          findsOneWidget,
        );
        expect(desktopWs.activeOverlay, equals(FtermOverlay.settings));

        // Switching back to wss:// with updated CA path connects, updates transport, and persists.
        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'wss://relay2.lan:8443/v1/client',
        );
        await tester.enterText(caFieldFinder, '/updated/ca.pem');
        await tester.ensureVisible(submitFinder);
        await tester.pump();
        await tester.tap(submitFinder);
        await settleCastApp(tester);

        expect(
          desktopWs.relayManager.connections.single.profile.tlsCaPath,
          equals('/updated/ca.pem'),
        );
        expect(
          desktopWs.repository.transport.tlsCaPath,
          equals('/updated/ca.pem'),
        );
        expect(
          loadStoredRelayConnections(storage).connections.single.tlsCaPath,
          equals('/updated/ca.pem'),
        );

        // Unmount desktop app and verify Web hides the CA field cleanly.
        await tester.pumpWidget(const SizedBox.shrink());
        await settleCastApp(tester);

        late FtermWorkspaceController webWs;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: true),
            channelFactory: harness.openClientChannel,
            localHostDriver: createLocalHostDriver(),
            audioControllerFactory: () =>
                FtermAudioController(requireUserGesture: false),
            settingsStorage: _InMemorySettingsStorage(),
            isWebOverride: true,
            onWorkspaceCreated: (ws) => webWs = ws,
            deferStartupForWindowBoundsOverride: false,
          ),
        );
        await settleCastApp(tester);

        expect(webWs.isDesktopHost, isFalse);
        webWs.openSettingsOverlay(initialSection: .connections);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('connections-tls-ca-field')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('connections-tls-ca-browse')),
          findsNothing,
        );

        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'wss://web-relay.lan/v1/client',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-client-token-field')),
          'web-tok',
        );
        await tester.tap(
          find.byKey(const ValueKey('connections-save-connect-button')),
        );
        await settleCastApp(tester);
        expect(webWs.repository.transport.tlsCaPath, isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await settleCastApp(tester);
      },
    );

    testWidgets(
      'Browse file picker populates, cancels cleanly, clears, guards re-entry, and surfaces errors',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final storage = _InMemorySettingsStorage();
        final harness = AppThreeWayWsHarness();
        addTearDown(harness.dispose);
        final desktopDriver = _FakeDesktopHostDriver();

        final initialDirs = <String?>[];
        Future<String?> Function({String? initialDirectory}) nextPickHandler =
            ({String? initialDirectory}) async =>
                r'C:\Users\john\certs\lan-ca.pem';

        late FtermWorkspaceController ws;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(
              serverUri: Uri.parse('wss://relay.lan:8420/v1/client'),
              token: 'viewer-tok',
              promptForConnection: true,
            ),
            channelFactory: harness.openClientChannel,
            localHostDriver: desktopDriver,
            audioControllerFactory: () =>
                FtermAudioController(requireUserGesture: false),
            settingsStorage: storage,
            onPickTlsCaFile: ({String? initialDirectory}) {
              initialDirs.add(initialDirectory);
              return nextPickHandler(initialDirectory: initialDirectory);
            },
            onWorkspaceCreated: (controller) => ws = controller,
            deferStartupForWindowBoundsOverride: false,
          ),
        );
        await settleCastApp(tester);

        ws.openSettingsOverlay(initialSection: .connections);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('connections-add-button')));
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'wss://relay.lan:8420/v1/client',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-client-token-field')),
          'viewer-tok',
        );

        final caFieldFinder = find.byKey(
          const ValueKey('connections-tls-ca-field'),
        );
        final browseFinder = find.byKey(
          const ValueKey('connections-tls-ca-browse'),
        );
        final clearFinder = find.byKey(
          const ValueKey('connections-tls-ca-clear'),
        );

        await tester.ensureVisible(browseFinder);
        await tester.pump();
        expect(browseFinder, findsOneWidget);
        expect(clearFinder, findsNothing);

        // 1. Pick Windows CA file path from empty field (initialDirectory == null).
        await tester.tap(browseFinder);
        await tester.pumpAndSettle();
        expect(initialDirs, equals(<String?>[null]));
        expect(
          tester.widget<TextField>(caFieldFinder).controller?.text,
          equals(r'C:\Users\john\certs\lan-ca.pem'),
        );
        expect(clearFinder, findsOneWidget);

        // 2. Second browse passes parent directory; canceling (null) preserves existing path.
        nextPickHandler = ({String? initialDirectory}) async => null;
        await tester.tap(browseFinder);
        await tester.pumpAndSettle();
        expect(initialDirs.last, equals(r'C:\Users\john\certs'));
        expect(
          tester.widget<TextField>(caFieldFinder).controller?.text,
          equals(r'C:\Users\john\certs\lan-ca.pem'),
        );

        // 3. Picker errors surface in overlay banner without crashing.
        nextPickHandler = ({String? initialDirectory}) async =>
            throw StateError('dialog failed');
        await tester.tap(browseFinder);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Failed to select CA file:'),
          findsOneWidget,
        );

        // 4. Tilde paths omit initialDirectory; POSIX paths extract POSIX dirname.
        await tester.enterText(caFieldFinder, '~/tls/ca.pem');
        await tester.pump();
        nextPickHandler = ({String? initialDirectory}) async =>
            '/etc/ssl/custom-ca.pem';
        await tester.tap(browseFinder);
        await tester.pumpAndSettle();
        expect(initialDirs.last, isNull);
        expect(
          tester.widget<TextField>(caFieldFinder).controller?.text,
          equals('/etc/ssl/custom-ca.pem'),
        );

        // 5. Re-entry guard ignores double taps while picker is pending and handles unmount.
        final pendingPick = Completer<String?>();
        nextPickHandler = ({String? initialDirectory}) => pendingPick.future;
        final callsBefore = initialDirs.length;
        await tester.tap(browseFinder);
        await tester.pump();
        await tester.tap(browseFinder);
        await tester.pump();
        expect(initialDirs.length, equals(callsBefore + 1));
        expect(initialDirs.last, equals('/etc/ssl'));
        pendingPick.complete('/picked/final-ca.pem');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(caFieldFinder).controller?.text,
          equals('/picked/final-ca.pem'),
        );

        // 6. Clear button clears the CA field and hides itself.
        await tester.tap(clearFinder);
        await tester.pump();
        expect(
          tester.widget<TextField>(caFieldFinder).controller?.text,
          isEmpty,
        );
        expect(clearFinder, findsNothing);

        // 7. Pick again and Save & Connect persists the selected CA path.
        nextPickHandler = ({String? initialDirectory}) async =>
            '/picked/persisted-ca.pem';
        await tester.tap(browseFinder);
        await tester.pumpAndSettle();
        final submitFinder = find.byKey(
          const ValueKey('connections-save-connect-button'),
        );
        await tester.ensureVisible(submitFinder);
        await tester.pump();
        await tester.tap(submitFinder);
        await settleCastApp(tester);

        expect(
          ws.relayManager.connections.single.profile.tlsCaPath,
          equals('/picked/persisted-ca.pem'),
        );
        expect(
          ws.repository.transport.tlsCaPath,
          equals('/picked/persisted-ca.pem'),
        );
        expect(
          loadStoredRelayConnections(storage).connections.single.tlsCaPath,
          equals('/picked/persisted-ca.pem'),
        );

        // 8. Unmounting while a picker future is in flight does not throw on late completion.
        final latePick = Completer<String?>();
        nextPickHandler = ({String? initialDirectory}) => latePick.future;
        await tester.ensureVisible(browseFinder);
        await tester.pump();
        await tester.tap(browseFinder);
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        await settleCastApp(tester);
        latePick.complete('/ignored/late-ca.pem');
        await tester.pump();
      },
    );
  });
}

final class _PassthroughHttpOverrides extends HttpOverrides {}

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final sw = Stopwatch()..start();
  while (!condition() && sw.elapsed < timeout) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue);
}

final class _InMemorySettingsStorage implements SettingsStorage {
  final Map<String, String> _values = <String, String>{};

  @override
  String? getItem(String key) => _values[key];

  @override
  void setItem(String key, String value) {
    _values[key] = value;
  }
}

final class _FakeRoutedBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCode = Completer<int>();

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void write(Uint8List bytes) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exitCode.isCompleted) {
      _exitCode.complete(0);
    }
    if (!_output.isClosed) {
      unawaited(_output.close());
    }
  }

  @override
  Future<void> dispose() async {
    kill();
  }
}

final class _StubDesktopDriver implements LocalHostDriver {
  final PtyRouter _router = PtyRouter();
  final List<_FakeLocalPaneHost> hosts = <_FakeLocalPaneHost>[];

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    final session = _router.createSession(backend: _FakeRoutedBackend());
    final host = _FakeLocalPaneHost(
      id: 'stub-${hosts.length + 1}',
      session: session,
      port: session.openPort(),
    );
    hosts.add(host);
    return host;
  }

  @override
  Future<void> dispose() async {
    for (final host in hosts) {
      await host.dispose();
    }
    await _router.dispose();
  }
}

final class _FakeDesktopHostDriver implements LocalHostDriver {
  final PtyRouter _router = PtyRouter();
  final List<_FakeLocalPaneHost> hosts = <_FakeLocalPaneHost>[];

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    final session = _router.createSession(backend: _FakeRoutedBackend());
    final host = _FakeLocalPaneHost(
      id: 'fake-${hosts.length + 1}',
      session: session,
      port: session.openPort(),
    );
    hosts.add(host);
    return host;
  }

  @override
  Future<void> dispose() async {
    for (final host in hosts) {
      await host.dispose();
    }
    await _router.dispose();
  }
}

final class _PlainDesktopHostDriver implements LocalHostDriver {
  final PtyRouter _router = PtyRouter();
  final List<_PlainLocalPaneHost> hosts = <_PlainLocalPaneHost>[];

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    final session = _router.createSession(backend: _FakeRoutedBackend());
    final host = _PlainLocalPaneHost(
      id: 'plain-${hosts.length + 1}',
      session: session,
      port: session.openPort(),
    );
    hosts.add(host);
    return host;
  }

  @override
  Future<void> dispose() async {
    for (final host in hosts) {
      await host.dispose();
    }
    await _router.dispose();
  }
}

final class _PlainLocalPaneHost implements LocalPaneHost {
  @override
  final String id;
  final PtyRouterSession _session;
  @override
  final TerminalPort port;
  final StreamController<LocalShareSnapshot> _shareCtrl =
      StreamController<LocalShareSnapshot>.broadcast();
  LocalShareSnapshot _snapshot = LocalShareSnapshot.unshared;
  bool _disposed = false;

  _PlainLocalPaneHost({
    required this.id,
    required this._session,
    required this.port,
  });

  @override
  Future<int> get exitCode => _session.exitCode;

  @override
  LocalShareSnapshot get shareSnapshot => _snapshot;

  @override
  Stream<LocalShareSnapshot> get shareUpdates => _shareCtrl.stream;

  @override
  Future<SessionId> startShare({
    required Uri serverUri,
    required String casterToken,
    required String title,
    String? uploadDirPath,
    IapTokenProvider? iapTokenProvider,
    CasterTransportOpener? channelOpener,
  }) async {
    const id = SessionId('plain-shared-1');
    _snapshot = const LocalShareSnapshot(
      state: LocalShareState.live,
      sessionId: id,
    );
    _shareCtrl.add(_snapshot);
    return id;
  }

  @override
  Future<void> stopShare() async {
    _snapshot = LocalShareSnapshot.unshared;
    _shareCtrl.add(_snapshot);
  }

  @override
  void setColorScheme(TerminalBrightness brightness) {
    _session.terminal.setColorScheme(brightness);
  }

  @override
  bool isLiveRowWrapped(int row) => _session.terminal.isRowWrapped(row);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await port.dispose();
    await _session.dispose();
    if (!_shareCtrl.isClosed) {
      await _shareCtrl.close();
    }
  }
}

final class _FakeLocalPaneHost implements TlsShareConfigurablePaneHost {
  @override
  final String id;
  final PtyRouterSession _session;
  @override
  final TerminalPort port;
  final StreamController<LocalShareSnapshot> _shareCtrl =
      StreamController<LocalShareSnapshot>.broadcast();
  LocalShareSnapshot _snapshot = LocalShareSnapshot.unshared;
  final List<String?> setCaCalls = <String?>[];
  Uri? lastShareServerUri;
  bool _disposed = false;

  _FakeLocalPaneHost({
    required this.id,
    required this._session,
    required this.port,
  });

  @override
  Future<int> get exitCode => _session.exitCode;

  @override
  LocalShareSnapshot get shareSnapshot => _snapshot;

  @override
  Stream<LocalShareSnapshot> get shareUpdates => _shareCtrl.stream;

  @override
  void setShareTlsCaPath(String? tlsCaPath) {
    setCaCalls.add(tlsCaPath);
  }

  @override
  Future<SessionId> startShare({
    required Uri serverUri,
    required String casterToken,
    required String title,
    String? uploadDirPath,
    IapTokenProvider? iapTokenProvider,
    CasterTransportOpener? channelOpener,
  }) async {
    lastShareServerUri = serverUri;
    const id = SessionId('fake-shared-1');
    _snapshot = const LocalShareSnapshot(
      state: LocalShareState.live,
      sessionId: id,
    );
    _shareCtrl.add(_snapshot);
    return id;
  }

  @override
  Future<void> stopShare() async {
    _snapshot = LocalShareSnapshot.unshared;
    _shareCtrl.add(_snapshot);
  }

  @override
  void setColorScheme(TerminalBrightness brightness) {
    _session.terminal.setColorScheme(brightness);
  }

  @override
  bool isLiveRowWrapped(int row) => _session.terminal.isRowWrapped(row);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await port.dispose();
    await _session.dispose();
    if (!_shareCtrl.isClosed) {
      await _shareCtrl.close();
    }
  }
}
