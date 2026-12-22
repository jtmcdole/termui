@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/desktop_launch_env.dart';
import 'package:fterm/src/desktop_launch_env_io.dart';
import 'package:fterm/src/feedback/diagnostic_log.dart';
import 'package:fterm/src/file_drop_bridge.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fterm_app.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/settings_storage_io.dart';
import 'package:fterm/src/ui/settings/settings_primitives.dart'
    show BlenderButton;
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver_io.dart';
import 'package:fterm/src/workspace/local_host_driver_stub.dart' as host_stub;
import 'package:fterm/src/workspace/split_tree_model.dart';
import 'package:material_ui/material_ui.dart' show Color, Scaffold, TextField;
import 'package:path/path.dart' as p;
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart' show TerminalBrightness, TerminalColorTheme;
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show
        CastClientRepository,
        CastWorkspaceSettings,
        ClientConnectionState,
        DockPosition,
        TerminalThemeSettings,
        ThemeAppearanceMode,
        WsClientTransport,
        clientConnectingEvent,
        clientMessageReceivedEvent;
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:termui_flutter/termui_flutter.dart';
import 'package:termui_pty/termui_pty.dart'
    show PtyRouter, PtyRouterSession, RoutedPtyBackend, TerminalPort;

import 'support/app_three_way_harness.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  _defineDesktopLaunchConfigTests();
  _defineDesktopIapLaunchTests();
  _defineFileSettingsStorageUnitTests();
  _defineFileSettingsStorageWidgetTests();
  _defineThrottledSettingsSaverTests();
  _defineDesktopIapWidgetTests();
  _definePersistentIapAndGcloudTests();
}

void _defineDesktopLaunchConfigTests() {
  group('Desktop CastLaunchConfig file:// and CLI/env resolution', () {
    test('falls back cleanly to defaultServerUri across POSIX, Windows drive, and UNC file:// base URIs', () {
      for (final rawBase in const [
        'file:///Users/dev/termui_caster/apps/fterm/',
        'file:///C:/Users/dev/fterm/',
        'file://fileserver/share/fterm/',
      ]) {
        final unconfigured = resolveCastLaunchConfig(
          baseUri: Uri.parse(rawBase),
          environment: const {},
        );
        expect(
          unconfigured.serverUri,
          equals(CastLaunchConfig.defaultServerUri),
        );
        expect(unconfigured.token, isEmpty);
        expect(unconfigured.promptForConnection, isTrue);
      }

      // URL fragments on file:// base URIs must never auto-populate a token.
      final fileFragmentIgnored = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///tmp/index.html#token=untrusted-frag'),
        environment: const {},
      );
      expect(fileFragmentIgnored.token, isEmpty);
      expect(fileFragmentIgnored.promptForConnection, isTrue);

      // Providing a token alone on desktop connects to defaultServerUri without prompting.
      final tokenOnlyDesktop = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        environment: const {'TERMUI_CAST_TOKEN': 'dev-client'},
      );
      expect(
        tokenOnlyDesktop.serverUri,
        equals(CastLaunchConfig.defaultServerUri),
      );
      expect(tokenOnlyDesktop.token, equals('dev-client'));
      expect(tokenOnlyDesktop.promptForConnection, isFalse);
    });

    test('applies CLI > runtime environment > --dart-define precedence and ignores unknown platform flags', () {
      final desktopBase = Uri.parse('file:///Users/dev/fterm/');

      // 1. --dart-define fallback when CLI and runtime environment are empty.
      final fromDefines = resolveCastLaunchConfig(
        baseUri: desktopBase,
        environment: const {'TERMUI_CAST_SERVER_URL': '   '},
        defineServerUrl: 'ws://127.0.0.1:9001/v1/client',
        defineToken: 'define-tok',
      );
      expect(
        fromDefines.serverUri,
        equals(Uri.parse('ws://127.0.0.1:9001/v1/client')),
      );
      expect(fromDefines.token, equals('define-tok'));
      expect(fromDefines.promptForConnection, isFalse);

      // 2. Runtime environment overrides --dart-define.
      final fromEnv = resolveCastLaunchConfig(
        baseUri: desktopBase,
        environment: const {
          'TERMUI_CAST_SERVER_URL': 'wss://relay.example.com/v1/client',
          'TERMUI_CAST_TOKEN': 'env-tok',
        },
        defineServerUrl: 'ws://127.0.0.1:9001/v1/client',
        defineToken: 'define-tok',
      );
      expect(
        fromEnv.serverUri,
        equals(Uri.parse('wss://relay.example.com/v1/client')),
      );
      expect(fromEnv.token, equals('env-tok'));
      expect(fromEnv.promptForConnection, isFalse);

      // 3. CLI flags (--server/--url and --token, space and =) override runtime env and ignore OS flags & post-'--' command args.
      final fromSpaceCli = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const [
          '-NSDocumentRevisionsDebugMode',
          'YES',
          '--url',
          'ws://127.0.0.1:9440/v1/client',
          '--token',
          'cli-space-tok',
          '--',
          '--server',
          'ws://ignored.example/v1/client',
        ],
        environment: const {
          'TERMUI_CAST_SERVER_URL': 'wss://relay.example.com/v1/client',
          'TERMUI_CAST_TOKEN': 'env-tok',
        },
      );
      expect(
        fromSpaceCli.serverUri,
        equals(Uri.parse('ws://127.0.0.1:9440/v1/client')),
      );
      expect(fromSpaceCli.token, equals('cli-space-tok'));

      final fromEqualsCli = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const [
          '--server=wss://cli.example.com/v1/client',
          '--token=base64+tok==',
        ],
        environment: const {
          'TERMUI_CAST_SERVER_URL': 'wss://relay.example.com/v1/client',
          'TERMUI_CAST_TOKEN': 'env-tok',
        },
      );
      expect(
        fromEqualsCli.serverUri,
        equals(Uri.parse('wss://cli.example.com/v1/client')),
      );
      expect(fromEqualsCli.token, equals('base64+tok=='));

      // Platform reader delegates cleanly to Platform.environment + CLI args.
      final ioOverrides = readPlatformLaunchOverrides(const [
        '--url=ws://127.0.0.1:8420/v1/client',
        '--token=io-tok',
      ]);
      expect(ioOverrides.serverUrl, equals('ws://127.0.0.1:8420/v1/client'));
      expect(ioOverrides.token, equals('io-tok'));

      for (final badArgs in const [
        ['--server'],
        ['--url'],
        ['--token'],
        ['--server=http://not-websocket.example/v1/client'],
        ['--server=ws://https://relay.run.app'],
        ['--server=wss://https://relay.run.app/v1/client'],
      ]) {
        expect(
          () => resolveCastLaunchConfig(
            baseUri: desktopBase,
            args: badArgs,
            environment: const {},
          ),
          throwsFormatException,
        );
      }

      // HTTPS, bare host, and /v1/caster relay URLs normalize to ws(s)://.../v1/client.
      final httpsRoot = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const ['--server=https://relay.run.app'],
        environment: const {},
      );
      expect(
        httpsRoot.serverUri,
        equals(Uri.parse('wss://relay.run.app/v1/client')),
      );
      final httpsCasterPath = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const ['--server=https://relay.run.app/v1/caster'],
        environment: const {},
      );
      expect(
        httpsCasterPath.serverUri,
        equals(Uri.parse('wss://relay.run.app/v1/client')),
      );
      final bareHost = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const ['--server=relay.run.app'],
        environment: const {},
      );
      expect(
        bareHost.serverUri,
        equals(Uri.parse('wss://relay.run.app/v1/client')),
      );
      final bareLoopback = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const ['--server=localhost:8420'],
        environment: const {},
      );
      expect(
        bareLoopback.serverUri,
        equals(Uri.parse('ws://localhost:8420/v1/client')),
      );
      final httpsSubpath = resolveCastLaunchConfig(
        baseUri: desktopBase,
        environment: const {
          'TERMUI_CAST_SERVER_URL': 'https://relay.run.app:8443/custom/client',
        },
      );
      expect(
        httpsSubpath.serverUri,
        equals(Uri.parse('wss://relay.run.app:8443/custom/client/v1/client')),
      );
      final httpsSubpathExplicit = resolveCastLaunchConfig(
        baseUri: desktopBase,
        environment: const {
          'TERMUI_CAST_SERVER_URL': 'https://relay.run.app:8443/term/v1/client',
        },
      );
      expect(
        httpsSubpathExplicit.serverUri,
        equals(Uri.parse('wss://relay.run.app:8443/term/v1/client')),
      );
      final httpsSubpathCaster = resolveCastLaunchConfig(
        baseUri: desktopBase,
        environment: const {
          'TERMUI_CAST_SERVER_URL': 'https://relay.run.app:8443/term/v1/caster',
        },
      );
      expect(
        httpsSubpathCaster.serverUri,
        equals(Uri.parse('wss://relay.run.app:8443/term/v1/client')),
      );
    });

    test('relaunchPlatformDesktopApp strips FTERM_GPU_PREFERENCE and guards FLUTTER_TEST', () async {
      expect(
        await relaunchPlatformDesktopApp(
          args: const ['--server', 'wss://relay.example'],
          environment: const {'FLUTTER_TEST': 'true'},
        ),
        isFalse,
      );
      expect(
        await openPlatformDirectory(
          '/tmp',
          environment: const {'FLUTTER_TEST': 'true'},
        ),
        isFalse,
      );
      expect(await openPlatformDirectory('.', environment: const {}), isFalse);

      String? capturedExec;
      List<String>? capturedArgs;
      Map<String, String>? capturedEnv;
      bool? capturedIncludeParent;
      ProcessStartMode? capturedMode;
      final launched = await relaunchPlatformDesktopApp(
        args: const ['--server', 'wss://relay.example'],
        environment: const {
          'PATH': '/usr/bin',
          'FTERM_GPU_PREFERENCE': 'highPerformance',
          'fterm_gpu_preference': 'low',
          'FTERM_LINUX_DECORATIONS': 'system',
          'FTERM_WINDOWS_DECORATIONS': 'system',
          'fterm_windows_decorations': 'integrated',
          'fterm_automation_token': 'ephemeral-secret',
        },
        processStarter:
            (
              executable,
              arguments, {
              environment,
              includeParentEnvironment = true,
              mode = ProcessStartMode.normal,
            }) async {
              capturedExec = executable;
              capturedArgs = arguments;
              capturedEnv = environment;
              capturedIncludeParent = includeParentEnvironment;
              capturedMode = mode;
              return Object();
            },
      );
      expect(launched, isTrue);
      expect(capturedExec, equals(Platform.resolvedExecutable));
      expect(capturedArgs, equals(const ['--server', 'wss://relay.example']));
      expect(capturedEnv, equals(const {'PATH': '/usr/bin'}));
      expect(capturedIncludeParent, isFalse);
      expect(capturedMode, equals(ProcessStartMode.detached));

      final failed = await relaunchPlatformDesktopApp(
        environment: const {'PATH': '/usr/bin'},
        processStarter: (
          executable,
          arguments, {
          environment,
          includeParentEnvironment = true,
          mode = ProcessStartMode.normal,
        }) async => throw const ProcessException('fterm', []),
      );
      expect(failed, isFalse);
    });

    test('resolves same-origin subpath WebSocket URIs and disables upfront connect prompt on HTTP(S) bases', () {
      final cases = <(String, String)>[
        ('https://cast.example.com', 'wss://cast.example.com/v1/client'),
        ('https://cast.example.com/', 'wss://cast.example.com/v1/client'),
        (
          'https://cast.example.com/index.html',
          'wss://cast.example.com/v1/client',
        ),
        (
          'https://cast.example.com/term',
          'wss://cast.example.com/term/v1/client',
        ),
        (
          'https://cast.example.com/term/',
          'wss://cast.example.com/term/v1/client',
        ),
        (
          'https://cast.example.com/term/index.html',
          'wss://cast.example.com/term/v1/client',
        ),
        ('http://127.0.0.1:8420/a/b/', 'ws://127.0.0.1:8420/a/b/v1/client'),
      ];
      for (final (rawBase, expectedWs) in cases) {
        final cfg = CastLaunchConfig.fromEnvironmentAndUri(
          baseUri: Uri.parse(rawBase),
        );
        expect(cfg.serverUri, equals(Uri.parse(expectedWs)), reason: rawBase);
        expect(cfg.promptForConnection, isFalse, reason: rawBase);
      }
      final fallback = Uri.parse('file:///Users/dev/fterm/');
      expect(resolveLaunchBaseUri(fallback), equals(fallback));

      // resolveSameOriginBaseUri enforces exact scheme+host+port match against HTTP(S) fallbacks.
      final httpFallback = Uri.parse(
        'https://cast.example.com/index.html#token=frag-secret',
      );
      expect(
        resolveSameOriginBaseUri(
          'https://cast.example.com/term/',
          httpFallback,
        ),
        equals(Uri.parse('https://cast.example.com/term/#token=frag-secret')),
      );
      expect(
        resolveSameOriginBaseUri(
          'https://CAST.EXAMPLE.COM:443/term/',
          httpFallback,
        ),
        equals(
          Uri.parse('https://CAST.EXAMPLE.COM:443/term/#token=frag-secret'),
        ),
      );
      // Cross-origin CDN host, scheme downgrade, port mismatch, or non-HTTP schemes fall back.
      for (final untrusted in const [
        'https://cdn.example.com/term/',
        'http://cast.example.com/term/',
        'https://cast.example.com:8443/term/',
        'javascript:alert(1)',
        'file:///etc/passwd',
        '   ',
      ]) {
        expect(
          resolveSameOriginBaseUri(untrusted, httpFallback),
          equals(httpFallback),
          reason: untrusted,
        );
      }
      // Non-HTTP fallback accepts valid HTTP(S) base URI.
      expect(
        resolveSameOriginBaseUri('https://cast.example.com/term/', fallback),
        equals(Uri.parse('https://cast.example.com/term/')),
      );
    });

    test('WebWorkspaceResumeSnapshot round-trips split trees, serverUrl, decode caps, ignores corrupt JSON, and desktop FileSettingsStorage skips it', () async {
      final snapshot = WebWorkspaceResumeSnapshot(
        serverUrl: 'wss://cast.example.com/team-a/v1/client',
        tabs: [
          WebTabResumeState(
            root: WebResumeSplitBranch(
              axis: SplitAxis.horizontal,
              ratio: 0.35,
              first: const WebResumePaneLeaf('s1'),
              second: WebResumeSplitBranch(
                axis: SplitAxis.vertical,
                ratio: 0.65,
                first: const WebResumePaneLeaf('s2'),
                second: const WebResumePaneLeaf('s3'),
              ),
            ),
            focusedLeafIndex: 2,
            pinnedTitle: 'Main Split',
          ),
          const WebTabResumeState(root: WebResumePaneLeaf('s4')),
        ],
        activeTabIndex: 1,
        dismissedSessionIds: const {'s5', 's6'},
      );

      final encoded = snapshot.toJsonString();
      final decoded = WebWorkspaceResumeSnapshot.fromJsonString(encoded);
      expect(decoded, equals(snapshot));
      expect(decoded.hashCode, equals(snapshot.hashCode));
      expect(
        decoded.serverUrl,
        equals('wss://cast.example.com/team-a/v1/client'),
      );
      expect(
        WebWorkspaceResumeSnapshot(
          serverUrl: 'wss://cast.example.com/team-b/v1/client',
          tabs: snapshot.tabs,
          activeTabIndex: snapshot.activeTabIndex,
          dismissedSessionIds: snapshot.dismissedSessionIds,
        ),
        isNot(equals(snapshot)),
      );
      expect(decoded.tabs.first.sessionIds, equals(const ['s1', 's2', 's3']));
      expect(decoded.tabs.first.focusedLeafIndex, equals(2));
      expect(decoded.tabs.first.pinnedTitle, equals('Main Split'));
      expect(decoded.activeTabIndex, equals(1));
      expect(decoded.dismissedSessionIds, equals(const {'s5', 's6'}));

      // Decode caps: max 64 tabs and max 32 leaves per tab.
      Map<String, Object?> buildBalancedLeaves(int count, int offset) {
        if (count == 1) {
          return <String, Object?>{'type': 'leaf', 'sessionId': 'leaf-$offset'};
        }
        final left = count ~/ 2;
        return <String, Object?>{
          'type': 'split',
          'axis': 'horizontal',
          'ratio': 0.5,
          'first': buildBalancedLeaves(left, offset),
          'second': buildBalancedLeaves(count - left, offset + left),
        };
      }

      final tab32 = WebTabResumeState.tryFromJson(<String, Object?>{
        'root': buildBalancedLeaves(WebResumeSplitNode.maxDecodedLeaves, 0),
      });
      expect(tab32, isNotNull);
      expect(tab32!.sessionIds, hasLength(WebResumeSplitNode.maxDecodedLeaves));
      final tab33 = WebTabResumeState.tryFromJson(<String, Object?>{
        'root': buildBalancedLeaves(WebResumeSplitNode.maxDecodedLeaves + 1, 0),
      });
      expect(tab33, isNull);

      final cappedTabsSnapshot = WebWorkspaceResumeSnapshot.fromJsonString(
        jsonEncode(<String, Object?>{
          'serverUrl': 'wss://cast.example.com/team-a/v1/client',
          'tabs': [
            for (
              var i = 0;
              i < WebWorkspaceResumeSnapshot.maxDecodedTabs + 8;
              i++
            )
              <String, Object?>{
                'root': <String, Object?>{'type': 'leaf', 'sessionId': 't-$i'},
              },
          ],
          'activeTabIndex': 99,
        }),
      );
      expect(
        cappedTabsSnapshot.tabs,
        hasLength(WebWorkspaceResumeSnapshot.maxDecodedTabs),
      );
      expect(
        cappedTabsSnapshot.activeTabIndex,
        equals(WebWorkspaceResumeSnapshot.maxDecodedTabs - 1),
      );

      // Corrupt or malformed JSON degrades cleanly to empty or skips bad entries.
      expect(
        WebWorkspaceResumeSnapshot.fromJsonString(null),
        equals(WebWorkspaceResumeSnapshot.empty),
      );
      expect(
        WebWorkspaceResumeSnapshot.fromJsonString('{bad json'),
        equals(WebWorkspaceResumeSnapshot.empty),
      );
      expect(
        WebWorkspaceResumeSnapshot.fromJsonString('[]'),
        equals(WebWorkspaceResumeSnapshot.empty),
      );
      final partial = WebWorkspaceResumeSnapshot.fromJsonString(
        jsonEncode({
          'tabs': [
            {
              'root': {'type': 'unknown'},
            },
            {
              'root': {'type': 'leaf', 'sessionId': '   '},
            },
            {
              'root': {
                'type': 'split',
                'axis': 'horizontal',
                'ratio': 5.0,
                'first': {'type': 'leaf', 'sessionId': 'live-1'},
                'second': {'type': 'leaf', 'sessionId': 'live-2'},
              },
              'focusedLeafIndex': 99,
            },
          ],
          'activeTabIndex': 10,
          'dismissedSessionIds': ['', 42, 'closed-1'],
        }),
      );
      expect(partial.tabs, hasLength(1));
      expect(partial.tabs.single.focusedLeafIndex, equals(1));
      expect(
        (partial.tabs.single.root as WebResumeSplitBranch).ratio,
        equals(SplitTreeNode.maxRatio),
      );
      expect(partial.activeTabIndex, equals(0));
      expect(partial.dismissedSessionIds, equals(const {'closed-1'}));

      // Desktop FileSettingsStorage must ignore ftermWebWorkspaceResumeStorageKey.
      final tempDir = Directory.systemTemp.createTempSync('fterm_web_resume_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final settingsFile = File(p.join(tempDir.path, 'settings.json'));
      final desktopStorage = FileSettingsStorage(settingsFile);
      saveWebWorkspaceResumeSnapshot(desktopStorage, snapshot);
      await desktopStorage.flush();
      expect(settingsFile.existsSync(), isFalse);
      expect(
        loadWebWorkspaceResumeSnapshot(desktopStorage),
        equals(WebWorkspaceResumeSnapshot.empty),
      );
    });
  });
}

void _defineFileSettingsStorageUnitTests() {
  group('Desktop FileSettingsStorage and FLUTTER_TEST isolation', () {
    test('resolves macOS/Linux and Windows settings paths and isolates storage under FLUTTER_TEST', () async {
      expect(
        resolveDesktopSettingsFilePath(
          environment: const {'HOME': '/Users/alice'},
          isWindows: false,
        ),
        equals('/Users/alice/.config/fterm/settings.json'),
      );
      expect(
        resolveDesktopSettingsFilePath(
          environment: const {
            'XDG_CONFIG_HOME': '/xdg/config',
            'HOME': '/Users/alice',
          },
          isWindows: false,
        ),
        equals('/xdg/config/fterm/settings.json'),
      );
      expect(
        resolveLegacyDesktopSettingsFilePath(
          environment: const {
            'XDG_CONFIG_HOME': '/xdg/config',
            'HOME': '/Users/alice',
          },
          isWindows: false,
        ),
        equals('/xdg/config/termui_cast/settings.json'),
      );
      expect(
        resolveDesktopSettingsFilePath(
          environment: const {
            'XDG_CONFIG_HOME': 'relative/config',
            'HOME': '/Users/alice',
          },
          isWindows: false,
        ),
        equals('/Users/alice/.config/fterm/settings.json'),
      );
      expect(
        resolveDesktopSettingsFilePath(environment: const {}, isWindows: false),
        isNull,
      );
      expect(
        resolveDesktopSettingsFilePath(
          environment: const {'APPDATA': r'C:\Users\alice\AppData\Roaming'},
          isWindows: true,
        ),
        equals(r'C:\Users\alice\AppData\Roaming\fterm\settings.json'),
      );
      expect(
        resolveDesktopSettingsFilePath(
          environment: const {'USERPROFILE': r'C:\Users\alice'},
          isWindows: true,
        ),
        equals(r'C:\Users\alice\AppData\Roaming\fterm\settings.json'),
      );
      expect(
        resolveDesktopSettingsFilePath(environment: const {}, isWindows: true),
        isNull,
      );

      final tempHome = Directory.systemTemp.createTempSync('fterm_home_');
      addTearDown(() => tempHome.deleteSync(recursive: true));

      // Under FLUTTER_TEST, createPlatformSettingsStorage & defaultSettingsStorage never touch HOME.
      final testIsolated = createPlatformSettingsStorage(
        environment: {'FLUTTER_TEST': 'true', 'HOME': tempHome.path},
        isWindows: false,
      );
      testIsolated.setItem(castSettingsStorageKey, '{"copyOnSelect":false}');
      expect(testIsolated.getItem(castSettingsStorageKey), isNull);
      defaultSettingsStorage.setItem(
        castSettingsStorageKey,
        '{"copyOnSelect":false}',
      );
      expect(defaultSettingsStorage.getItem(castSettingsStorageKey), isNull);
      expect(
        File(p.join(tempHome.path, '.config', 'fterm', 'settings.json'))
            .existsSync(),
        isFalse,
      );

      // Outside FLUTTER_TEST, createPlatformSettingsStorage persists to <HOME>/.config/fterm/settings.json
      // with strict 0700 directory and 0600 file permissions on POSIX.
      final liveDesktop = createPlatformSettingsStorage(
        environment: {'HOME': tempHome.path},
        isWindows: false,
      );
      liveDesktop.setItem(castSettingsStorageKey, '{"copyOnSelect":false}');
      saveStoredRelayCredentials(
        liveDesktop,
        const RelayCredentials(
          serverUrl: 'wss://relay.example.com/v1/client',
          clientToken: 'viewer-secret',
          casterToken: 'caster-secret',
        ),
      );
      final settingsDir = Directory(p.join(tempHome.path, '.config', 'fterm'));
      final settingsFile = File(p.join(settingsDir.path, 'settings.json'));
      await (liveDesktop as BatchSettingsStorage).flush();
      expect(settingsFile.existsSync(), isTrue);
      expect(
        liveDesktop.getItem(castSettingsStorageKey),
        equals('{"copyOnSelect":false}'),
      );
      expect(
        loadStoredRelayCredentials(liveDesktop).casterToken,
        equals('caster-secret'),
      );
      if (!Platform.isWindows) {
        expect(settingsDir.statSync().mode & 0x1ff, equals(0x1c0));
        expect(settingsFile.statSync().mode & 0x1ff, equals(0x180));
      }

      // Legacy ~/.config/termui_cast/settings.json is read as fallback and migrated cleanly.
      final legacyHome = Directory.systemTemp.createTempSync('fterm_legacy_');
      addTearDown(() => legacyHome.deleteSync(recursive: true));
      final legacyFile = File(
        p.join(legacyHome.path, '.config', 'termui_cast', 'settings.json'),
      )..createSync(recursive: true);
      legacyFile.writeAsStringSync(
        jsonEncode({castSettingsStorageKey: '{"copyOnSelect":false}'}),
      );
      final migratedDesktop = createPlatformSettingsStorage(
        environment: {'HOME': legacyHome.path},
        isWindows: false,
      );
      expect(loadStoredSettings(migratedDesktop).copyOnSelect, isFalse);
      saveStoredRelayCredentials(
        migratedDesktop,
        const RelayCredentials(clientToken: 'migrated-token'),
      );
      expect(loadStoredSettings(migratedDesktop).copyOnSelect, isFalse);
      expect(
        loadStoredRelayCredentials(migratedDesktop).clientToken,
        equals('migrated-token'),
      );

      // When XDG_CONFIG_HOME is set to an absolute path, storage uses
      // $XDG_CONFIG_HOME/fterm/settings.json exclusively and does not fall back
      // to $HOME/.config/fterm/settings.json.
      if (!Platform.isWindows) {
        final xdgRoot = Directory.systemTemp.createTempSync('fterm_xdg_');
        addTearDown(() => xdgRoot.deleteSync(recursive: true));
        final xdgDesktop = createPlatformSettingsStorage(
          environment: {'XDG_CONFIG_HOME': xdgRoot.path, 'HOME': tempHome.path},
          isWindows: false,
        );
        expect(xdgDesktop.getItem(castSettingsStorageKey), isNull);
        xdgDesktop.setItem(castSettingsStorageKey, '{"copyOnSelect":true}');
        await (xdgDesktop as BatchSettingsStorage).flush();
        expect(
          File(p.join(xdgRoot.path, 'fterm', 'settings.json')).existsSync(),
          isTrue,
        );
        expect(
          xdgDesktop.getItem(castSettingsStorageKey),
          equals('{"copyOnSelect":true}'),
        );
      }
    });

    test('round-trips CastWorkspaceSettings in a temp directory, supports nested JSON maps, and heals corrupt files', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'termui_cast_settings_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final settingsFile = File(
        p.join(tempDir.path, 'nested', 'termui_cast', 'settings.json'),
      );
      final writer = FileSettingsStorage(settingsFile);
      expect(writer.getItem(castSettingsStorageKey), isNull);

      const saved = CastWorkspaceSettings(
        dockPosition: DockPosition.left,
        copyOnSelect: false,
        debugOverlayEnabled: true,
        f12ShortcutsEnabled: true,
        themeSettings: TerminalThemeSettings(
          appearanceMode: .light,
          darkThemeId: 'catppuccin_mocha',
          lightThemeId: 'solarized_light',
          minimumContrast: 4.5,
          boldIsBright: true,
          faintOpacity: 0.4,
          smartCursorColor: false,
        ),
      );
      saveStoredSettings(writer, saved);
      writer.setItem('other.key', 'preserved');
      await writer.flush();
      expect(writer.lastError, isNull);

      final reader = FileSettingsStorage(settingsFile);
      final restored = loadStoredSettings(reader);
      expect(restored.dockPosition, equals(DockPosition.left));
      expect(restored.copyOnSelect, isFalse);
      expect(restored.debugOverlayEnabled, isTrue);
      expect(restored.f12ShortcutsEnabled, isTrue);
      expect(
        restored.themeSettings.appearanceMode,
        equals(ThemeAppearanceMode.light),
      );
      expect(restored.themeSettings.darkThemeId, equals('catppuccin_mocha'));
      expect(restored.themeSettings.lightThemeId, equals('solarized_light'));
      expect(restored.themeSettings.minimumContrast, equals(4.5));
      expect(restored.themeSettings.boldIsBright, isTrue);
      expect(restored.themeSettings.faintOpacity, equals(0.4));
      expect(restored.themeSettings.smartCursorColor, isFalse);
      expect(reader.getItem('other.key'), equals('preserved'));

      // Hand-edited unescaped JSON object under castSettingsStorageKey also loads cleanly.
      settingsFile.writeAsStringSync(
        jsonEncode({
          castSettingsStorageKey: {
            'dockPosition': 'hidden',
            'copyOnSelect': true,
          },
        }),
      );
      reader.invalidateCache();
      final fromNestedMap = loadStoredSettings(reader);
      expect(fromNestedMap.dockPosition, equals(DockPosition.hidden));

      // Corrupt JSON falls back safely on read and heals on next write.
      settingsFile.writeAsStringSync('{corrupt-json');
      reader.invalidateCache();
      expect(reader.getItem(castSettingsStorageKey), isNull);
      saveStoredSettings(writer, CastWorkspaceSettings.defaults);
      await writer.flush();
      reader.invalidateCache();
      expect(loadStoredSettings(reader).dockPosition, equals(DockPosition.top));
    });
  });
}

void _defineFileSettingsStorageWidgetTests() {
  testWidgets(
    'loads file-backed SettingsStorage on startup, flushes edits to disk, and reloads external settings.json edits via Reload from Storage',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(640, 384));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tempDir = Directory.systemTemp.createTempSync(
        'termui_cast_widget_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final settingsFile = File(
        p.join(tempDir.path, 'termui_cast', 'settings.json'),
      );
      final fileStorage = FileSettingsStorage(settingsFile);
      saveStoredSettings(
        fileStorage,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            appearanceMode: .dark,
            darkThemeId: 'catppuccin_mocha',
            faintOpacity: 0.65,
          ),
        ),
      );

      final harness = AppThreeWayWsHarness();
      await tester.runAsync(
        () => harness.startCaster(id: 'desk-s1', title: 'zsh'),
      );

      FtermWorkspaceController? workspace;
      await tester.pumpWidget(
        FtermApp(
          config: CastLaunchConfig(token: harness.token),
          channelFactory: harness.openClientChannel,
          resizeDebounce: Duration.zero,
          settingsStorage: fileStorage,
          onWorkspaceCreated: (ws) => workspace = ws,
        ),
      );
      await settleCastApp(tester);

      expect(workspace, isNotNull);
      expect(
        tester.widget<TerminalSurface>(find.byType(TerminalSurface)).palette.id,
        equals('iterm2:catppuccin_mocha'),
      );

      // Mutating a setting in the workspace persists asynchronously to settings.json on disk.
      workspace!.setCopyOnSelect(false);
      await tester.runAsync(fileStorage.flush);
      expect(
        loadStoredSettings(FileSettingsStorage(settingsFile)).copyOnSelect,
        isFalse,
      );

      // Simulate editing settings.json externally on disk, then invoking Reload from Storage.
      final externalWriter = FileSettingsStorage(settingsFile);
      saveStoredSettings(
        externalWriter,
        const CastWorkspaceSettings(
          copyOnSelect: true,
          themeSettings: TerminalThemeSettings(
            appearanceMode: .light,
            lightThemeId: 'solarized_light',
            faintOpacity: 0.35,
          ),
        ),
      );
      await tester.runAsync(externalWriter.flush);

      expect(workspace!.reloadSettingsFromStorage(), isTrue);
      await tester.pump();

      expect(workspace!.copyOnSelect, isTrue);
      expect(workspace!.activeTerminalTheme.id, equals('solarized_light'));
      final terminal = tester.widget<TerminalSurface>(
        find.byType(TerminalSurface),
      );
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      final expectedBg = Color(
        TerminalColorTheme.solarizedLight.background.argb,
      );
      expect(terminal.palette.id, equals('solarized_light'));
      expect(terminal.faintOpacity, equals(0.35));
      expect(terminal.backgroundColor, equals(expectedBg));
      expect(scaffold.backgroundColor, equals(expectedBg));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(harness.dispose);
    },
  );
}

const String _iapLoopbackCertPem = '''
-----BEGIN CERTIFICATE-----
MIIBXjCCAQSgAwIBAgIULU3zm1zY44xP1dipeoCjSC/8K70wCgYIKoZIzj0EAwIw
FDESMBAGA1UEAwwJMTI3LjAuMC4xMCAXDTI2MTAzMTA0MDU0M1oYDzIxMjYxMDA3
MDQwNTQzWjAUMRIwEAYDVQQDDAkxMjcuMC4wLjEwWTATBgcqhkjOPQIBBggqhkjO
PQMBBwNCAAT6yG8zLGFj+MjDuYRd1ADtqLt5rTI8w4exRE3P94LpwktT6JM3sijt
RxSUJM5sfrP/nuLlt0ybG+f2ZAfvG8sOozIwMDAdBgNVHQ4EFgQUKyz+9Glq20Rm
nJ0YWXDYbbbE1d4wDwYDVR0TAQH/BAUwAwEB/zAKBggqhkjOPQQDAgNIADBFAiEA
uYj8rkQ0YjvzlQEAK+n0RKl/u3RajZVX6AegRkn32rQCIHjGmHCbsMIbqGi+tuMy
Kd7O/JigQBUF35okHmv7/y+N
-----END CERTIFICATE-----
''';

const String _iapLoopbackKeyPem = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgcnEPuDznhktG/80D
VI1RW5oy4n+z93IGlv9cLtYJuBOhRANCAAT6yG8zLGFj+MjDuYRd1ADtqLt5rTI8
w4exRE3P94LpwktT6JM3sijtRxSUJM5sfrP/nuLlt0ybG+f2ZAfvG8sO
-----END PRIVATE KEY-----
''';

const String _iapRsaKeyPem = '''
-----BEGIN PRIVATE KEY-----
MIICdQIBADANBgkqhkiG9w0BAQEFAASCAl8wggJbAgEAAoGBAKEbjO9lhv9IyH7m
FdUnxE9DeZhlOpUv6m24yYDzGKODSXUKkP5j3ulvCjIlFkRZNtC/zxCEdCFzIy60
jCgWOzgNSi50xrprE4vbPssG5G7Nssv6UX+rY5p2DEmS+Ivy+Szn4xb4KkYlncgm
fXAsTV71MAHHcmh9OXs9T0Hsf4KzAgMBAAECgYAuUtmnTC4Q4UClHEtSyuhrUh94
bkL1+p0Rh3yJE10WRv2sJamjO9wwirkHyhoo9O4J/9zuBufNZmnLWCaksB++fWnH
AuuA9xf7TC/TMUxETYCGrFBAWB2VM+tJn2/7OSdYzLByUZPY4DW3t/74c4TaLk/H
J/tRc3cINOfmwCUgAQJBAMt3XQgEm8QmGnoC1UtUr2iVS8/NIKgF0j1ERPPHLN2E
7rUjHQC3J78CSetCFQzm1NBEELJwI7WqSbEym+raTrMCQQDKtGGi2P+yYW2gxUms
kh3sk2sEHNfA74Gquj+1LduCUX4aR5IKDycKTSJtInY0d5RfJgMgYwfFbvlOKWxZ
n/wBAkAX0lTREIEQOQnWiShh1ntm+jvTC4gsQ+o2hByykfo9wUeVa5QEtmzv3xu6
cJU4WnpGHAH8ckasCVDxbyR0HbUjAkAdGt1SBppgQID/LpSvhKNrTpd1Fbcc6sbR
fsCbASSdh5n1qAUeEKLoZb7lsKcMTYcuSkT0p4N8I70ELgpyq/gBAkB0cyb73k5w
AcUmR6oniiNfTkhtwRerwKrdqSbSjEbxlevwqqQnM1+Kl1vKC0Tyy8WM5yVuQkAJ
EwFSx/7Q3CSd
-----END PRIVATE KEY-----
''';

void _defineDesktopIapLaunchTests() {
  group('Desktop Cloud Run IAP CLI and environment resolution', () {
    late Directory tempDir;
    late File keyFile;
    final desktopBase = Uri.parse('file:///Users/dev/fterm/');

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('desktop_iap_cfg_');
      keyFile = File(p.join(tempDir.path, 'sa.json'))
        ..writeAsStringSync(
          jsonEncode(<String, Object>{
            'client_email': 'desktop-viewer@proj.iam.gserviceaccount.com',
            'private_key_id': 'kid-desktop',
            'private_key': _iapRsaKeyPem,
          }),
        );
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('resolves --iap-key-file and --iap-service-account with CLI > env precedence and ws:// env ignore', () async {
      // 1. Ambient TERMUI_CAST_IAP_* ignored on default ws:// loopback iapTokenProvider,
      //    but preserved for later wss:// connections via iapTokenProviderFor.
      final loopbackCfg = resolveCastLaunchConfig(
        baseUri: desktopBase,
        environment: <String, String>{'TERMUI_CAST_IAP_KEY_FILE': keyFile.path},
      );
      expect(loopbackCfg.iapTokenProvider, isNull);
      expect(
        loopbackCfg.iapTokenProviderFor(
          Uri.parse('wss://relay.run.app/v1/client'),
        ),
        isNotNull,
      );

      // 2. Ambient TERMUI_CAST_IAP_KEY_FILE activates when defineServerUrl or --server uses wss://.
      final envKeyCfg = resolveCastLaunchConfig(
        baseUri: desktopBase,
        defineServerUrl: 'wss://relay.run.app/v1/client',
        environment: <String, String>{'TERMUI_CAST_IAP_KEY_FILE': keyFile.path},
      );
      expect(envKeyCfg.iapTokenProvider, isNotNull);
      final jwt = await envKeyCfg.iapTokenProvider!();
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(jwt.split('.')[1]))),
      ) as Map<String, Object?>;
      expect(
        payload['iss'],
        equals('desktop-viewer@proj.iam.gserviceaccount.com'),
      );
      expect(payload['aud'], equals('https://relay.run.app/v1/client'));

      // Sharing derives /v1/caster and must mint an IAP JWT targeting /v1/caster, not /v1/client.
      final casterProvider = envKeyCfg.iapTokenProviderFor(
        envKeyCfg.casterServerUri,
      );
      expect(casterProvider, isNotNull);
      final casterJwt = await casterProvider!();
      final casterPayload = jsonDecode(
        utf8.decode(
          base64Url.decode(base64Url.normalize(casterJwt.split('.')[1])),
        ),
      ) as Map<String, Object?>;
      expect(casterPayload['aud'], equals('https://relay.run.app/v1/caster'));

      // 3. Explicit --iap-service-account on CLI overrides TERMUI_CAST_IAP_KEY_FILE in env without conflict.
      final cliAccountCfg = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const [
          '--server=wss://relay.run.app/v1/client',
          '--iap-service-account=cli-sa@proj.iam.gserviceaccount.com',
        ],
        environment: <String, String>{'TERMUI_CAST_IAP_KEY_FILE': keyFile.path},
        iapProviderBuilder:
            ({
              required serverUri,
              serviceAccount,
              keyFilePath,
              gcloudPath,
              gcloudEnvironment,
            }) => buildPlatformIapTokenProvider(
              serverUri: serverUri,
              serviceAccount: serviceAccount,
              keyFilePath: keyFilePath,
              gcloudPath: gcloudPath,
              gcloudEnvironment: gcloudEnvironment,
              clock: Clock.fixed(DateTime.utc(2026, 11, 10)),
              processRunner: (_, arguments) async {
                await File(arguments.last).writeAsString('gcloud-signed-jwt\n');
                return ProcessResult(1, 0, '', '');
              },
            ),
      );
      expect(
        await cliAccountCfg.iapTokenProvider!(),
        equals('gcloud-signed-jwt'),
      );

      // 4. buildPlatformIapTokenProvider expands ~/ gcloudPath using gcloudEnvironment HOME/USERPROFILE overrides.
      String? capturedGcloudExecutable;
      final overrideHome = Platform.isWindows
          ? r'C:\override-home'
          : '/override-home';
      final overrideProvider = buildPlatformIapTokenProvider(
        serverUri: Uri.parse('wss://relay.run.app/v1/client'),
        serviceAccount: 'cli-sa@proj.iam.gserviceaccount.com',
        gcloudPath: Platform.isWindows
            ? r'~\custom-sdk\bin\gcloud.cmd'
            : '~/custom-sdk/bin/gcloud',
        gcloudEnvironment: Platform.isWindows
            ? <String, String>{'USERPROFILE': overrideHome}
            : <String, String>{'HOME': overrideHome},
        clock: Clock.fixed(DateTime.utc(2026, 11, 10)),
        processRunner: (executable, arguments) async {
          capturedGcloudExecutable = executable;
          await File(arguments.last).writeAsString('tilde-env-jwt\n');
          return ProcessResult(1, 0, '', '');
        },
      );
      expect(await overrideProvider!(), equals('tilde-env-jwt'));
      expect(
        capturedGcloudExecutable,
        equals(
          Platform.isWindows
              ? r'C:\override-home\custom-sdk\bin\gcloud.cmd'
              : '/override-home/custom-sdk/bin/gcloud',
        ),
      );
    });

    test('rejects conflicting flags, ws:// CLI flags, invalid emails, and bad key files', () {
      final badInvocations = <void Function()>[
        // Both CLI flags.
        () => resolveCastLaunchConfig(
          baseUri: desktopBase,
          args: [
            '--server=wss://relay.run.app/v1/client',
            '--iap-service-account=sa@proj.iam.gserviceaccount.com',
            '--iap-key-file=${keyFile.path}',
          ],
          environment: const {},
        ),
        // Both env vars on wss://.
        () => resolveCastLaunchConfig(
          baseUri: desktopBase,
          args: const ['--server=wss://relay.run.app/v1/client'],
          environment: <String, String>{
            'TERMUI_CAST_IAP_SERVICE_ACCOUNT':
                'sa@proj.iam.gserviceaccount.com',
            'TERMUI_CAST_IAP_KEY_FILE': keyFile.path,
          },
        ),
        // Explicit CLI IAP flag on ws://.
        () => resolveCastLaunchConfig(
          baseUri: desktopBase,
          args: ['--iap-key-file', keyFile.path],
          environment: const {},
        ),
        // Blank explicit CLI flag value.
        () => resolveCastLaunchConfig(
          baseUri: desktopBase,
          args: const [
            '--server=wss://relay.run.app/v1/client',
            '--iap-service-account=',
          ],
          environment: const {},
        ),
        // Invalid email format.
        () => resolveCastLaunchConfig(
          baseUri: desktopBase,
          args: const [
            '--server=wss://relay.run.app/v1/client',
            '--iap-service-account=not-an-email',
          ],
          environment: const {},
        ),
        // Missing key file on disk.
        () => resolveCastLaunchConfig(
          baseUri: desktopBase,
          args: [
            '--server=wss://relay.run.app/v1/client',
            '--iap-key-file=${p.join(tempDir.path, "missing.json")}',
          ],
          environment: const {},
        ),
      ];

      for (final call in badInvocations) {
        expect(call, throwsFormatException);
      }
    });

    test('reportPlatformStartupError swallows IOException and skips exit under FLUTTER_TEST', () {
      final buffer = StringBuffer();
      int? exitedCode;
      reportPlatformStartupError(
        'bad --iap-key-file',
        err: buffer,
        environment: const {'FLUTTER_TEST': 'true'},
        onExit: (code) => exitedCode = code,
      );
      expect('$buffer', contains('fterm: bad --iap-key-file'));
      expect(exitedCode, isNull);

      reportPlatformStartupError(
        'detached console failure',
        err: _ThrowingStdoutSink(),
        environment: const {},
        onExit: (code) => exitedCode = code,
      );
      expect(exitedCode, equals(64));

      final connectErrBuf = StringBuffer();
      logPlatformConnectError(
        const SocketException('dial failed'),
        err: connectErrBuf,
      );
      expect(
        '$connectErrBuf',
        contains('fterm: connect failed: SocketException'),
      );
    });
  });
}

void _defineDesktopIapWidgetTests() {
  testWidgets(
    'CastApp upgrades over loopback wss:// with RS256 IAP Authorization header and binary AuthFrame token',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('cast_app_iap_wss_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final keyFile = File(p.join(tempDir.path, 'sa.json'))
        ..writeAsStringSync(
          jsonEncode(<String, Object>{
            'client_email': 'app-viewer@proj.iam.gserviceaccount.com',
            'private_key_id': 'kid-live',
            'private_key': _iapRsaKeyPem,
          }),
        );

      String? capturedUpgradeAuth;
      String? capturedViewerToken;
      final server = await tester.runAsync(() async {
        final ctx = SecurityContext()
          ..useCertificateChainBytes(_iapLoopbackCertPem.codeUnits)
          ..usePrivateKeyBytes(_iapLoopbackKeyPem.codeUnits);
        final bound = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          ctx,
        );
        bound.listen((req) async {
          capturedUpgradeAuth = req.headers.value(
            HttpHeaders.authorizationHeader,
          );
          if (capturedUpgradeAuth == null ||
              !capturedUpgradeAuth!.startsWith('Bearer eyJ')) {
            req.response.statusCode = HttpStatus.unauthorized;
            await req.response.close();
            return;
          }
          final (:channel, closeWithCode: _) = await upgradeCastWebSocket(req);
          channel.stream.listen((raw) {
            final msg = BufferFrameCodec.decode(raw);
            if (msg is AuthFrame) {
              capturedViewerToken = msg.token;
              channel.sink.add(
                BufferFrameCodec.encode(const AuthAcceptedFrame(role: .client)),
              );
            }
          });
        });
        return bound;
      });
      addTearDown(() => tester.runAsync(() => server!.close(force: true)));

      final config = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: [
          '--server=wss://127.0.0.1:${server!.port}/v1/client',
          '--token=desktop-viewer-secret',
          '--iap-key-file=${keyFile.path}',
        ],
        environment: const {},
      );

      FtermWorkspaceController? workspace;
      await tester.pumpWidget(
        FtermApp(
          config: config,
          resizeDebounce: Duration.zero,
          onWorkspaceCreated: (ws) => workspace = ws,
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => HttpOverrides.runZoned(
          () async {
            await workspace!.repository.reconnect((
              serverUri: config.serverUri,
              token: config.token,
            ));
            final deadline = DateTime.now().add(const Duration(seconds: 4));
            while (workspace?.connectionState !=
                ClientConnectionState.authenticated) {
              if (DateTime.now().isAfter(deadline)) {
                throw TimeoutException(
                  'Timed out awaiting FtermApp wss:// auth',
                );
              }
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
            await workspace!.repository.dispose();
          },
          createHttpClient: (context) =>
              _LoopbackTrustHttpOverrides().createHttpClient(context),
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));

      expect(capturedUpgradeAuth, startsWith('Bearer eyJ'));
      expect(capturedViewerToken, equals('desktop-viewer-secret'));
      expect(
        workspace!.connectionState,
        equals(ClientConnectionState.authenticated),
      );
    },
  );
}

final class _ThrowingStdoutSink implements StringSink {
  @override
  void write(Object? object) =>
      throw const StdoutException('No console attached');

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      write(objects);

  @override
  void writeCharCode(int charCode) => write(charCode);

  @override
  void writeln([Object? object = '']) => write(object);
}

final class _LoopbackTrustHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..badCertificateCallback = (_, host, _) => host == '127.0.0.1';
  }
}

void _defineThrottledSettingsSaverTests() {
  group('ThrottledSettingsSaver', () {
    testWidgets(
      'writes leading immediately, coalesces rapid updates into trailing write at 200ms, and resets to idle after quiet cooldown',
      (tester) async {
        final storage = _CountingSettingsStorage();
        final saver = ThrottledSettingsSaver(storage);

        const s1 = CastWorkspaceSettings(copyOnSelect: false);
        const s2 = CastWorkspaceSettings(
          copyOnSelect: false,
          debugOverlayEnabled: true,
        );
        const s3 = CastWorkspaceSettings(
          copyOnSelect: false,
          debugOverlayEnabled: true,
          f12ShortcutsEnabled: true,
        );
        const s4 = CastWorkspaceSettings(dockPosition: DockPosition.left);

        saver.save(s1);
        expect(storage.writeCount, equals(1));
        expect(loadStoredSettings(storage), equals(s1));

        saver
          ..save(s2)
          ..save(s3);
        expect(storage.writeCount, equals(1));

        await tester.pump(const Duration(milliseconds: 200));
        expect(storage.writeCount, equals(2));
        expect(loadStoredSettings(storage), equals(s3));

        // After one quiet cooldown window, the next save writes on the leading edge again.
        await tester.pump(const Duration(milliseconds: 200));
        saver.save(s4);
        expect(storage.writeCount, equals(3));
        expect(loadStoredSettings(storage), equals(s4));
        saver.dispose();
      },
    );

    testWidgets(
      'cancelPending prevents stale trailing write from overwriting reloaded storage and resets leading edge',
      (tester) async {
        final storage = _CountingSettingsStorage();
        final saver = ThrottledSettingsSaver(storage);

        const initial = CastWorkspaceSettings(copyOnSelect: false);
        const staleQueued = CastWorkspaceSettings(debugOverlayEnabled: true);
        const reloadedOnDisk = CastWorkspaceSettings(f12ShortcutsEnabled: true);
        const afterReload = CastWorkspaceSettings(
          dockPosition: DockPosition.hidden,
        );

        saver
          ..save(initial)
          ..save(staleQueued);
        expect(storage.writeCount, equals(1));

        saver.cancelPending();
        saveStoredSettings(storage, reloadedOnDisk);
        final writesAfterExternalReload = storage.writeCount;

        await tester.pump(const Duration(milliseconds: 250));
        expect(storage.writeCount, equals(writesAfterExternalReload));
        expect(loadStoredSettings(storage), equals(reloadedOnDisk));

        saver.save(afterReload);
        expect(storage.writeCount, equals(writesAfterExternalReload + 1));
        expect(loadStoredSettings(storage), equals(afterReload));
        saver.dispose();
      },
    );

    testWidgets(
      'flush keeps saver active, dispose flushes once and ignores post-dispose saves, and _onCooldownDone recovers from throw',
      (tester) async {
        final storage = _CountingSettingsStorage();
        final saver = ThrottledSettingsSaver(storage);

        const s1 = CastWorkspaceSettings(copyOnSelect: false);
        const s2 = CastWorkspaceSettings(debugOverlayEnabled: true);
        const s3 = CastWorkspaceSettings(f12ShortcutsEnabled: true);
        const s4 = CastWorkspaceSettings(dockPosition: DockPosition.left);

        saver
          ..save(s1)
          ..save(s2)
          ..flush();
        expect(storage.writeCount, equals(2));
        expect(loadStoredSettings(storage), equals(s2));

        // Saver remains usable and idle after flush(), then recovers if a cooldown write throws once.
        final errors = <Object>[];
        await runZonedGuarded(() async {
          saver.save(s3);
          expect(storage.writeCount, equals(3));
          storage.throwOnNextSetItem = true;
          saver.save(s4);
          await tester.pump(const Duration(milliseconds: 200));
        }, (error, _) => errors.add(error));
        expect(errors, hasLength(1));

        // After the failed cooldown write, _cooldownTimer was cleared so the next save recovers immediately.
        saver.save(s4);
        expect(storage.writeCount, equals(4));
        expect(loadStoredSettings(storage), equals(s4));

        // Coalesced BatchSettingsStorage write: dirtying both settings & preferences flushes in 1 batch call.
        await tester.pump(const Duration(milliseconds: 200));
        storage.batchWriteCount = 0;
        storage.writeCount = 0;
        saver
          ..save(s1) // leading edge workspace write
          ..save(s2) // queued trailing workspace write
          ..savePreferences(
            const FtermPreferences(audioMuted: false),
          ) // leading edge prefs
          ..savePreferences(
            const FtermPreferences(audioMuted: true),
          ); // queued trailing prefs
        expect(storage.writeCount, equals(2));
        expect(storage.batchWriteCount, equals(0));
        saver.flush();
        expect(storage.batchWriteCount, equals(1));
        expect(loadStoredSettings(storage), equals(s2));
        expect(loadStoredPreferences(storage).audioMuted, isTrue);

        // dispose() flushes pending s1 and ignores subsequent save() calls.
        saver
          ..save(s1)
          ..dispose();
        expect(storage.writeCount, equals(3));
        expect(loadStoredSettings(storage), equals(s1));

        saver.save(s2);
        expect(storage.writeCount, equals(3));
        expect(loadStoredSettings(storage), equals(s1));
      },
    );

    testWidgets(
      'flushes pending trailing settings synchronously on AppLifecycleState.paused in CastApp',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(640, 384));
        addTearDown(() {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          return tester.binding.setSurfaceSize(null);
        });

        final storage = _CountingSettingsStorage();
        final harness = AppThreeWayWsHarness();
        await tester.runAsync(
          () => harness.startCaster(id: 'lifecycle-flush', title: 'zsh'),
        );

        FtermWorkspaceController? workspace;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(token: harness.token),
            channelFactory: harness.openClientChannel,
            resizeDebounce: Duration.zero,
            settingsStorage: storage,
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await settleCastApp(tester);

        storage.writeCount = 0;
        workspace!.setCopyOnSelect(false);
        workspace!.updateWorkspaceSettings(
          workspace!.workspaceSettings.copyWith(debugOverlayEnabled: true),
        );
        expect(storage.writeCount, equals(1));
        expect(loadStoredSettings(storage).debugOverlayEnabled, isFalse);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(storage.writeCount, equals(2));
        expect(loadStoredSettings(storage).debugOverlayEnabled, isTrue);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(harness.dispose);
      },
    );
  });

  group('Wave 2 launch secret files, IAP cache, and symlink guards', () {
    test('--token-file and --caster-token-file read secrets, CLI flags warn, and TERMUI_CAST_IAP_* stays wired when --server is omitted', () {
      final tempDir = Directory.systemTemp.createTempSync(
        'fterm_secret_files_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final clientSecretFile = File(p.join(tempDir.path, 'client.tok'))
        ..writeAsStringSync('  file-client-tok\n');
      final casterSecretFile = File(p.join(tempDir.path, 'caster.tok'))
        ..writeAsStringSync('file-caster-tok\n');

      final warnings = <String>[];
      final fromFiles = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: [
          '--token-file=${clientSecretFile.path}',
          '--caster-token-file',
          casterSecretFile.path,
        ],
        environment: const {},
        secretFileReader: readPlatformSecretFileSync,
        onCliSecretWarning: warnings.add,
      );
      expect(fromFiles.token, equals('file-client-tok'));
      expect(fromFiles.casterToken, equals('file-caster-tok'));
      expect(warnings, isEmpty);

      // Passing --token directly emits warning; both --token and --token-file fail.
      resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const ['--token=cli-secret'],
        environment: const {},
        secretFileReader: readPlatformSecretFileSync,
        onCliSecretWarning: warnings.add,
      );
      expect(warnings, equals(['--token']));

      expect(
        () => resolveCastLaunchConfig(
          baseUri: Uri.parse('file:///Users/dev/fterm/'),
          args: ['--token=a', '--token-file=${clientSecretFile.path}'],
          environment: const {},
          secretFileReader: readPlatformSecretFileSync,
        ),
        throwsFormatException,
      );

      // TERMUI_CAST_IAP_* stays active in scopedIapProviderFactory even with omitted --server (ws:// default).
      resetCachedPlatformIapKeys();
      final iapKeyFile = File(p.join(tempDir.path, 'sa.json'))
        ..writeAsStringSync(
          jsonEncode(<String, String>{
            'client_email': 'sa@proj.iam.gserviceaccount.com',
            'private_key_id': 'key-1',
            'private_key': _iapRsaKeyPem,
          }),
        );
      final cfg = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const [],
        environment: {'TERMUI_CAST_IAP_KEY_FILE': iapKeyFile.path},
        iapProviderBuilder: buildPlatformIapTokenProvider,
      );
      expect(cfg.serverUri, equals(CastLaunchConfig.defaultServerUri));
      expect(
        cfg.iapTokenProvider,
        isNull,
      ); // ws:// default doesn't use IAP directly

      // Caching across distinct wss:// audiences preserves env IAP credentials and parses key JSON once.
      final p1 = cfg.iapTokenProviderFor(
        Uri.parse('wss://relay-a.run.app/v1/client'),
      );
      final p2 = cfg.iapTokenProviderFor(
        Uri.parse('wss://relay-b.run.app/v1/client'),
      );
      expect(p1, isNotNull);
      expect(p2, isNotNull);
      expect(debugIapKeyParseCount, equals(1));
    });

    test(
      'FileSettingsStorage rejects symlinks on write without clobbering target',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('fterm_symlink_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        final target = File(p.join(tempDir.path, 'victim.txt'))
          ..writeAsStringSync('keep-me');
        final linkPath = p.join(tempDir.path, 'settings.json');
        try {
          Link(linkPath).createSync(target.path);
        } on FileSystemException {
          // Windows without Developer Mode / SeCreateSymbolicLinkPrivilege cannot create symlinks.
          return;
        }

        final storage = FileSettingsStorage(File(linkPath));
        storage.setItem('k', 'v');
        await storage.flush();

        expect(storage.lastError, isA<FileSystemException>());
        expect(target.readAsStringSync(), equals('keep-me'));
      },
    );

    test('D-14: FileSettingsStorage.invalidateCache clears queued _pendingPayload so stale write does not overwrite', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'fterm_invalidate_cache_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final file = File(p.join(tempDir.path, 'settings.json'));
      final storage = FileSettingsStorage(file);

      // First write enters _writePayloadAsync immediately; second write queues in _pendingPayload.
      storage.setItem('persisted', '1');
      storage.setItem('stale_queued', '2');
      storage.invalidateCache();
      await storage.flush();

      final reloaded = FileSettingsStorage(file);
      expect(reloaded.getItem('persisted'), equals('1'));
      expect(reloaded.getItem('stale_queued'), isNull);
    });

    test('FtermPreferences round-trips fontSize & shell overrides with clamping and corrupt JSON fallback', () {
      final mem = _CountingSettingsStorage();
      const prefs = FtermPreferences(
        audioMuted: true,
        audioVolume: 0.4,
        autoHideSingleTab: true,
        macosOptionAsAlt: true,
        fontSize: 18.5,
        shellExecutable: '/bin/zsh',
        shellArguments: ['-l', '-i'],
        loginShell: false,
      );
      saveStoredPreferences(mem, prefs);
      final decoded = loadStoredPreferences(mem);
      expect(decoded, equals(prefs));
      expect(decoded.effectiveFontSize(), equals(18.5));

      final low = FtermPreferences.fromJsonString(
        jsonEncode({'fontSize': 2.0}),
      );
      expect(low.fontSize, equals(FtermPreferences.minFontSize));
      final high = FtermPreferences.fromJsonString(
        jsonEncode({'fontSize': 200.0}),
      );
      expect(high.fontSize, equals(FtermPreferences.maxFontSize));
      final invalid = FtermPreferences.fromJsonString(
        jsonEncode({'fontSize': 'not-a-number'}),
      );
      expect(invalid.fontSize, isNull);

      mem.setItem(ftermPreferencesStorageKey, '{corrupt json');
      expect(loadStoredPreferences(mem), equals(const FtermPreferences()));
    });

    test('IoLocalHostDriver.resolveShellExecutable searches injected pathEnv for bare command names', () async {
      final tempDir = await Directory.systemTemp.createTemp('fterm_path_');
      addTearDown(() => tempDir.delete(recursive: true));

      final posixDir = Directory(p.join(tempDir.path, 'posix_bin'))
        ..createSync();
      final posixZsh = File(p.join(posixDir.path, 'zsh'))..createSync();
      expect(
        IoLocalHostDriver.resolveShellExecutable(
          'zsh',
          pathEnv: '/nonexistent:${posixDir.path}',
          isWindows: false,
        ),
        equals(posixZsh.path),
      );
      expect(
        IoLocalHostDriver.resolveShellExecutable(
          'missing_shell',
          pathEnv: posixDir.path,
          isWindows: false,
        ),
        equals('missing_shell'),
      );

      final winDir = Directory(p.join(tempDir.path, 'win_bin'))..createSync();
      final winZsh = File(p.join(winDir.path, 'zsh.exe'))..createSync();
      expect(
        IoLocalHostDriver.resolveShellExecutable(
          'zsh',
          pathEnv: winDir.path,
          isWindows: true,
        ),
        equals(winZsh.path),
      );
    });

    test(
      'FtermPreferences persists GpuDriverPreference and maxShaderFps cleanly',
      () {
        const defaults = FtermPreferences.defaults;
        expect(defaults.gpuDriverPreference, equals(GpuDriverPreference.auto));
        expect(defaults.maxShaderFps, isNull);

        final custom = defaults.copyWith(
          gpuDriverPreference: GpuDriverPreference.highPerformance,
          maxShaderFps: 120,
        );
        final roundTrip = FtermPreferences.fromJsonString(
          custom.toJsonString(),
        );
        expect(roundTrip, equals(custom));
        expect(roundTrip.hashCode, equals(custom.hashCode));
        expect(
          roundTrip.gpuDriverPreference,
          equals(GpuDriverPreference.highPerformance),
        );
        expect(roundTrip.maxShaderFps, equals(120));

        final cleared = custom.copyWith(
          gpuDriverPreference: GpuDriverPreference.powerSaving,
          clearMaxShaderFps: true,
        );
        final clearedRoundTrip = FtermPreferences.fromJsonString(
          cleared.toJsonString(),
        );
        expect(
          clearedRoundTrip.gpuDriverPreference,
          equals(GpuDriverPreference.powerSaving),
        );
        expect(clearedRoundTrip.maxShaderFps, isNull);

        final clamped = FtermPreferences.fromJsonString(
          jsonEncode(<String, Object?>{
            'gpuDriverPreference': 'low',
            'maxShaderFps': 500,
          }),
        );
        expect(
          clamped.gpuDriverPreference,
          equals(GpuDriverPreference.powerSaving),
        );
        expect(clamped.maxShaderFps, equals(240));
      },
    );

    test('CLI --trace-out, --trace-seconds, and --trace-exit resolve cleanly and stay excluded from relaunchArgs', () {
      final cfg = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const [
          '--trace-out',
          'C:/tmp/win_trace',
          '--trace-seconds=15',
          '--trace-exit',
        ],
        environment: const {},
      );
      expect(cfg.traceOutPath, equals('C:/tmp/win_trace'));
      expect(cfg.traceDuration, equals(const Duration(seconds: 15)));
      expect(cfg.traceExitOnComplete, isTrue);
      expect(cfg.relaunchArgs, isEmpty);

      // Environment fallbacks work when CLI flags are omitted.
      final fromEnv = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const [],
        environment: const {
          'TERMUI_TRACE_OUT': '/tmp/env_trace',
          'TERMUI_TRACE_SECONDS': '8',
        },
      );
      expect(fromEnv.traceOutPath, equals('/tmp/env_trace'));
      expect(fromEnv.traceDuration, equals(const Duration(seconds: 8)));
      expect(fromEnv.traceExitOnComplete, isFalse);

      // Invalid --trace-seconds, blank --trace-out, and invalid --trace-exit throw FormatException.
      for (final badArgs in const <List<String>>[
        <String>['--trace-seconds', '0'],
        <String>['--trace-seconds=-5'],
        <String>['--trace-seconds', 'abc'],
        <String>['--trace-out', '   '],
        <String>['--trace-exit'],
        <String>['--trace-out', 'C:/tmp/x', '--trace-exit'],
        <String>['--trace-seconds', '5', '--trace-exit=false'],
      ]) {
        expect(
          () => resolveCastLaunchConfig(
            baseUri: Uri.parse('file:///Users/dev/fterm/'),
            args: badArgs,
            environment: const {},
          ),
          throwsFormatException,
        );
      }
    });
  });
}

final class _CountingSettingsStorage implements BatchSettingsStorage {
  final Map<String, String> _entries = {};
  int writeCount = 0;
  int batchWriteCount = 0;
  bool throwOnNextSetItem = false;
  @override
  Object? lastError;

  @override
  String? getItem(String key) => _entries[key];

  @override
  void setItem(String key, String value) {
    if (throwOnNextSetItem) {
      throwOnNextSetItem = false;
      throw StateError('Simulated storage write failure');
    }
    writeCount++;
    _entries[key] = value;
  }

  @override
  void setItems(Map<String, String> entries) {
    batchWriteCount++;
    _entries.addAll(entries);
  }

  @override
  void invalidateCache() {}

  @override
  Future<void> flush() async {}
}

void _definePersistentIapAndGcloudTests() {
  group('Persistent Cloud Run IAP credentials & gcloud path override', () {
    test('RelayCredentials round-trips IAP & gcloudPath fields and stays backward-compatible with legacy JSON', () {
      expect(RelayCredentials.empty.isEmpty, isTrue);

      const full = RelayCredentials(
        serverUrl: 'wss://relay.run.app/v1/client',
        clientToken: 'viewer-tok',
        casterToken: 'caster-tok',
        iapServiceAccount: 'caster@proj.iam.gserviceaccount.com',
        iapKeyFilePath: '/keys/sa.json',
        gcloudPath: '/Users/codefu/dvelopment/google-cloud-sdk/bin/gcloud',
      );
      expect(full.isEmpty, isFalse);
      final roundTripped = RelayCredentials.fromJsonString(full.toJsonString());
      expect(roundTripped, equals(full));
      expect(roundTripped.hashCode, equals(full.hashCode));

      // Only gcloudPath populated still counts as non-empty.
      const gcloudOnly = RelayCredentials(gcloudPath: '/custom/gcloud');
      expect(gcloudOnly.isEmpty, isFalse);

      // Legacy JSON missing the new keys decodes cleanly with empty defaults.
      final legacy = RelayCredentials.fromJsonString(
        jsonEncode(<String, Object?>{
          'serverUrl': 'wss://legacy.example/v1/client',
          'clientToken': 'old-client',
          'casterToken': 'old-caster',
        }),
      );
      expect(legacy.serverUrl, equals('wss://legacy.example/v1/client'));
      expect(legacy.clientToken, equals('old-client'));
      expect(legacy.casterToken, equals('old-caster'));
      expect(legacy.iapServiceAccount, isEmpty);
      expect(legacy.iapKeyFilePath, isEmpty);
      expect(legacy.gcloudPath, isEmpty);
    });

    test('DesktopLaunchOverrides parses --gcloud-path and TERMUI_CAST_GCLOUD_PATH with CLI > env precedence and relaunchArgs', () async {
      final desktopBase = Uri.parse('file:///Users/codefu/fterm/');
      final seenCalls =
          <({Uri uri, String? sa, String? key, String? gcloud})>[];

      IapTokenProvider? recordingBuilder({
        required Uri serverUri,
        String? serviceAccount,
        String? keyFilePath,
        String? gcloudPath,
        Map<String, String>? gcloudEnvironment,
      }) {
        seenCalls.add((
          uri: serverUri,
          sa: serviceAccount,
          key: keyFilePath,
          gcloud: gcloudPath,
        ));
        return () async => 'jwt-$gcloudPath';
      }

      // 1. Env fallback populates CastLaunchConfig.gcloudPath & forwards to builder (omitted from relaunchArgs).
      final fromEnv = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const ['--server=wss://relay.run.app/v1/client'],
        environment: const {
          'TERMUI_CAST_IAP_SERVICE_ACCOUNT':
              'env-sa@proj.iam.gserviceaccount.com',
          'TERMUI_CAST_GCLOUD_PATH':
              '/Users/codefu/dvelopment/google-cloud-sdk/bin/gcloud',
        },
        canonicalizePath: (raw) => raw,
        iapProviderBuilder: recordingBuilder,
      );
      expect(
        fromEnv.iapServiceAccount,
        equals('env-sa@proj.iam.gserviceaccount.com'),
      );
      expect(
        fromEnv.gcloudPath,
        equals('/Users/codefu/dvelopment/google-cloud-sdk/bin/gcloud'),
      );
      expect(
        fromEnv.relaunchArgs,
        equals(const ['--server', 'wss://relay.run.app/v1/client']),
      );
      expect(
        seenCalls.single.gcloud,
        equals('/Users/codefu/dvelopment/google-cloud-sdk/bin/gcloud'),
      );

      // 2. CLI --gcloud-path overrides TERMUI_CAST_GCLOUD_PATH and is included in relaunchArgs.
      seenCalls.clear();
      final fromCli = resolveCastLaunchConfig(
        baseUri: desktopBase,
        args: const [
          '--server=wss://relay.run.app/v1/client',
          '--iap-service-account=cli-sa@proj.iam.gserviceaccount.com',
          '--gcloud-path=/opt/custom/bin/gcloud',
        ],
        environment: const {'TERMUI_CAST_GCLOUD_PATH': '/ignored/env/gcloud'},
        canonicalizePath: (raw) => raw,
        iapProviderBuilder: recordingBuilder,
      );
      expect(fromCli.gcloudPath, equals('/opt/custom/bin/gcloud'));
      expect(
        fromCli.relaunchArgs,
        containsAllInOrder(const ['--gcloud-path', '/opt/custom/bin/gcloud']),
      );
      expect(seenCalls.single.gcloud, equals('/opt/custom/bin/gcloud'));

      // Also forwards gcloudPath into scoped caster factory.
      final casterProvider = fromCli.iapTokenProviderFor(
        Uri.parse('wss://relay.run.app/v1/caster'),
      );
      expect(await casterProvider!(), equals('jwt-/opt/custom/bin/gcloud'));

      // Blank --gcloud-path throws FormatException.
      expect(
        () => resolveCastLaunchConfig(
          baseUri: desktopBase,
          args: const ['--gcloud-path=   '],
          environment: const {},
        ),
        throwsFormatException,
      );
    });

    test('FtermWorkspaceController hydrates saved IAP + gcloudPath on startup, wires shareLocalPane, handles invalid saved key, and updates via connectRelay', () async {
      final storage = _CountingSettingsStorage();
      saveStoredRelayCredentials(
        storage,
        const RelayCredentials(
          serverUrl: 'wss://saved-iap.run.app/v1/client',
          clientToken: 'saved-viewer',
          casterToken: 'saved-caster',
          iapServiceAccount: 'saved-sa@proj.iam.gserviceaccount.com',
          gcloudPath: '/Users/codefu/dvelopment/google-cloud-sdk/bin/gcloud',
        ),
      );

      final builderCalls =
          <({Uri uri, String? sa, String? key, String? gcloud})>[];
      IapTokenProvider? fakeBuilder({
        required Uri serverUri,
        String? serviceAccount,
        String? keyFilePath,
        String? gcloudPath,
        Map<String, String>? gcloudEnvironment,
      }) {
        builderCalls.add((
          uri: serverUri,
          sa: serviceAccount,
          key: keyFilePath,
          gcloud: gcloudPath,
        ));
        if (keyFilePath == '/missing/key.json') {
          throw const FormatException('IAP key file not found.');
        }
        return () async =>
            'jwt:${serverUri.path}:${serviceAccount ?? keyFilePath}:${gcloudPath ?? "auto"}';
      }

      final harness = AppThreeWayWsHarness();
      addTearDown(harness.dispose);
      final driver = _RecordingDesktopHostDriver();
      final repo = CastClientRepository(
        transport: WsClientTransport(channelFactory: harness.openClientChannel),
        enableReconnect: false,
      );
      final ws = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(promptForConnection: true),
        repository: repo,
        localHostDriver: driver,
        audioController: FtermAudioController(
          requireUserGesture: false,
          engineFactory: null,
        ),
        storage: storage,
        resizeDebounce: Duration.zero,
        iapProviderBuilder: fakeBuilder,
        gcloudPathProber: () => null,
      );
      addTearDown(ws.dispose);

      final savedConn = ws.relayManager.connections.single;
      expect(
        savedConn.profile.iap.serviceAccount,
        equals('saved-sa@proj.iam.gserviceaccount.com'),
      );
      expect(
        savedConn.profile.iap.gcloudPath,
        equals('/Users/codefu/dvelopment/google-cloud-sdk/bin/gcloud'),
      );

      await ws.start();
      expect(ws.repository.transport.iapTokenProvider, isNotNull);
      expect(
        await ws.repository.transport.iapTokenProvider!(),
        equals(
          'jwt:/v1/client:saved-sa@proj.iam.gserviceaccount.com:/Users/codefu/dvelopment/google-cloud-sdk/bin/gcloud',
        ),
      );

      // Local pane sharing resolves audience-scoped /v1/caster IAP provider from saved credentials!
      final shared = await ws.togglePaneShare();
      expect(shared, isTrue);
      final shareIap = driver.hosts.single.lastShareIapProvider;
      expect(shareIap, isNotNull);
      expect(
        await shareIap!(),
        equals(
          'jwt:/v1/caster:saved-sa@proj.iam.gserviceaccount.com:/Users/codefu/dvelopment/google-cloud-sdk/bin/gcloud',
        ),
      );

      // saveConnectionProfile rejects ws:// + IAP, invalid SA email, both SA & key, and missing key file without mutating state.
      await expectLater(
        () => ws.saveConnectionProfile(
          savedConn.profile.copyWith(
            serverUrl: 'ws://127.0.0.1:8420/v1/client',
            clientToken: 't',
            iap: savedConn.profile.iap.copyWith(
              serviceAccount: 'ok@proj.iam.gserviceaccount.com',
              keyFilePath: '',
            ),
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        () => ws.saveConnectionProfile(
          savedConn.profile.copyWith(
            serverUrl: 'wss://saved-iap.run.app/v1/client',
            clientToken: 't',
            iap: savedConn.profile.iap.copyWith(
              serviceAccount: 'bad-email',
              keyFilePath: '',
            ),
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        () => ws.saveConnectionProfile(
          savedConn.profile.copyWith(
            serverUrl: 'wss://saved-iap.run.app/v1/client',
            clientToken: 't',
            iap: savedConn.profile.iap.copyWith(
              serviceAccount: 'ok@proj.iam.gserviceaccount.com',
              keyFilePath: '/keys/sa.json',
            ),
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        () => ws.saveConnectionProfile(
          savedConn.profile.copyWith(
            serverUrl: 'wss://saved-iap.run.app/v1/client',
            clientToken: 't',
            iap: savedConn.profile.iap.copyWith(
              serviceAccount: '',
              keyFilePath: '/missing/key.json',
            ),
          ),
        ),
        throwsFormatException,
      );
      // Active state remained intact after validation failures.
      expect(
        ws.relayManager
            .connectionById(savedConn.id)!
            .profile
            .iap
            .serviceAccount,
        equals('saved-sa@proj.iam.gserviceaccount.com'),
      );

      // Switching to JSON Key File updates active state, transport provider, and persisted credentials.
      await ws.saveConnectionProfile(
        savedConn.profile.copyWith(
          serverUrl: 'wss://other.run.app/v1/client',
          clientToken: 'viewer-2',
          casterToken: 'caster-2',
          iap: const RelayIapConfig(keyFilePath: '/valid/sa.json'),
        ),
      );
      final updatedKey = ws.relayManager.connectionById(savedConn.id)!.profile;
      expect(updatedKey.iap.serviceAccount, isEmpty);
      expect(updatedKey.iap.keyFilePath, equals('/valid/sa.json'));
      expect(updatedKey.iap.gcloudPath, isEmpty);
      expect(
        await ws.repository.transport.iapTokenProvider!(),
        equals('jwt:/v1/client:/valid/sa.json:auto'),
      );
      final persistedKey = loadStoredRelayConnections(storage)
          .connections
          .single;
      expect(persistedKey.iap.serviceAccount, isEmpty);
      expect(persistedKey.iap.keyFilePath, equals('/valid/sa.json'));

      // Clearing to None removes IAP provider from transport and storage.
      await ws.saveConnectionProfile(
        updatedKey.copyWith(iap: RelayIapConfig.empty),
      );
      expect(ws.repository.transport.iapTokenProvider, isNull);
      expect(
        loadStoredRelayConnections(storage).connections.single.iap.keyFilePath,
        isEmpty,
      );

      // Corrupt/missing saved IAP key file on startup sets statusBanner gracefully instead of throwing.
      final badStorage = _CountingSettingsStorage();
      saveStoredRelayCredentials(
        badStorage,
        const RelayCredentials(
          serverUrl: 'wss://bad-key.run.app/v1/client',
          clientToken: 'tok',
          iapKeyFilePath: '/missing/key.json',
        ),
      );
      final badWs = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(promptForConnection: true),
        repository: CastClientRepository(
          transport: WsClientTransport(
            channelFactory: harness.openClientChannel,
          ),
          enableReconnect: false,
        ),
        localHostDriver: _RecordingDesktopHostDriver(),
        audioController: FtermAudioController(requireUserGesture: false),
        storage: badStorage,
        resizeDebounce: Duration.zero,
        iapProviderBuilder: fakeBuilder,
      );
      addTearDown(badWs.dispose);
      await badWs.start();
      expect(
        badWs.statusBanner,
        contains('Saved Cloud Run IAP config invalid'),
      );
    });

    testWidgets(
      'Settings -> Connections displays auto-detected vs missing gcloud hint, validates IAP, connects with custom gcloudPath, and persists to settings.json',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = Directory.systemTemp.createTempSync('fterm_iap_ui_');
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final settingsFile = File(p.join(tempDir.path, 'settings.json'));
        final fileStorage = FileSettingsStorage(settingsFile);

        final harness = AppThreeWayWsHarness();
        addTearDown(harness.dispose);
        final builtCalls =
            <({Uri uri, String? sa, String? key, String? gcloud})>[];

        String? probedPath;
        FtermWorkspaceController? workspace;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: true),
            channelFactory: harness.openClientChannel,
            localHostDriver: _RecordingDesktopHostDriver(),
            settingsStorage: fileStorage,
            resizeDebounce: Duration.zero,
            gcloudPathProber: () => probedPath,
            iapProviderBuilder:
                ({
                  required serverUri,
                  serviceAccount,
                  keyFilePath,
                  gcloudPath,
                  gcloudEnvironment,
                }) {
                  builtCalls.add((
                    uri: serverUri,
                    sa: serviceAccount,
                    key: keyFilePath,
                    gcloud: gcloudPath,
                  ));
                  return () async => 'ui-iap-jwt';
                },
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await settleCastApp(tester, cycles: 3);

        // Open Settings -> Connections when gcloud is NOT auto-detected (null).
        workspace!.openSettingsOverlay(initialSection: .connections);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('connections-add-button')));
        await tester.pump();

        expect(
          find.byKey(const ValueKey('connections-iap-mode-none')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('connections-iap-mode-sa')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('connections-iap-mode-key')),
          findsOneWidget,
        );

        final saModeFinder = find.byKey(
          const ValueKey('connections-iap-mode-sa'),
        );
        await tester.ensureVisible(saModeFinder);
        await tester.pump();
        await tester.tap(saModeFinder);
        await tester.pump();
        expect(
          find.text(
            'gcloud not found on PATH — enter full path '
            '(e.g. /Users/.../google-cloud-sdk/bin/gcloud)',
          ),
          findsOneWidget,
        );

        // Enter wss:// relay URL, viewer token, SA email, and custom gcloud path.
        const customGcloud =
            '/Users/codefu/dvelopment/google-cloud-sdk/bin/gcloud';
        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'wss://iap-relay.run.app/v1/client',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-client-token-field')),
          harness.token,
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-iap-sa-field')),
          'viewer@proj.iam.gserviceaccount.com',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-gcloud-path-field')),
          customGcloud,
        );
        await tester.pump();
        expect(find.text('Using custom gcloud path'), findsOneWidget);

        final saveConnectBtn = find.byKey(
          const ValueKey('connections-save-connect-button'),
        );
        await tester.ensureVisible(saveConnectBtn);
        await tester.pump();
        await tester.tap(saveConnectBtn);
        await settleCastApp(tester, cycles: 5);
        await tester.runAsync(fileStorage.flush);

        expect(builtCalls, isNotEmpty);
        expect(
          builtCalls.last.sa,
          equals('viewer@proj.iam.gserviceaccount.com'),
        );
        expect(builtCalls.last.gcloud, equals(customGcloud));

        final persisted = loadStoredRelayConnections(
          FileSettingsStorage(settingsFile),
        ).connections.single;
        expect(
          persisted.serverUrl,
          equals('wss://iap-relay.run.app/v1/client'),
        );
        expect(
          persisted.iap.serviceAccount,
          equals('viewer@proj.iam.gserviceaccount.com'),
        );
        expect(persisted.iap.gcloudPath, equals(customGcloud));

        // Verify auto-detected hint appears when gcloudPathProber finds a binary and override is blank.
        probedPath = '/opt/homebrew/bin/gcloud';
        workspace!.dismissOverlay();
        await tester.pump();
        workspace!.openSettingsOverlay(initialSection: .connections);
        await tester.pump();
        final gcloudField = find.byKey(
          const ValueKey('connections-gcloud-path-field'),
        );
        await tester.ensureVisible(gcloudField);
        await tester.pump();
        await tester.enterText(gcloudField, '');
        await tester.pump();
        expect(
          find.text('Auto-detected: /opt/homebrew/bin/gcloud'),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await settleCastApp(tester, cycles: 2);
      },
    );

    test('M5: startup applies hydrated saved gcloudPath even when CLI IAP flags supplied iapTokenProvider', () async {
      const savedGcloud =
          '/Users/codefu/dvelopment/google-cloud-sdk/bin/gcloud';
      final storage = _CountingSettingsStorage();
      saveStoredRelayCredentials(
        storage,
        const RelayCredentials(gcloudPath: savedGcloud),
      );

      final relayUri = Uri.parse('wss://relay.example.com/v1/client');
      Future<String> startupProvider() async => 'startup-without-gcloud';

      final builderCalls =
          <({Uri uri, String? sa, String? key, String? gcloud})>[];
      IapTokenProvider? fakeBuilder({
        required Uri serverUri,
        String? serviceAccount,
        String? keyFilePath,
        String? gcloudPath,
        Map<String, String>? gcloudEnvironment,
      }) {
        builderCalls.add((
          uri: serverUri,
          sa: serviceAccount,
          key: keyFilePath,
          gcloud: gcloudPath,
        ));
        return () async =>
            'rebuilt:${serviceAccount ?? ""}:${gcloudPath ?? ""}';
      }

      final harness = AppThreeWayWsHarness();
      addTearDown(harness.dispose);
      final repo = CastClientRepository(
        transport: WsClientTransport(
          serverUri: relayUri,
          token: 'tok',
          iapTokenProvider: startupProvider,
          channelFactory: harness.openClientChannel,
        ),
        enableReconnect: false,
      );
      final ws = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(
          serverUri: relayUri,
          token: 'tok',
          promptForConnection: false,
          iapServiceAccount: 'sa@proj.iam.gserviceaccount.com',
          iapTokenProvider: startupProvider,
        ),
        repository: repo,
        localHostDriver: _RecordingDesktopHostDriver(),
        audioController: FtermAudioController(
          requireUserGesture: false,
          engineFactory: null,
        ),
        storage: storage,
        resizeDebounce: Duration.zero,
        iapProviderBuilder: fakeBuilder,
        gcloudPathProber: () => null,
      );
      addTearDown(ws.dispose);

      await ws.start();
      expect(builderCalls, isNotEmpty);
      expect(builderCalls.single.gcloud, equals(savedGcloud));
      expect(
        await ws.repository.transport.iapTokenProvider!(),
        equals('rebuilt:sa@proj.iam.gserviceaccount.com:$savedGcloud'),
      );
    });

    test('M6: connectRelay re-invokes iapProviderBuilder for keyFilePath to pick up on-disk rotation or deletion', () async {
      final storage = _CountingSettingsStorage();
      final harness = AppThreeWayWsHarness();
      addTearDown(harness.dispose);

      var builderInvocations = 0;
      var simulateDeleted = false;
      IapTokenProvider? fakeBuilder({
        required Uri serverUri,
        String? serviceAccount,
        String? keyFilePath,
        String? gcloudPath,
        Map<String, String>? gcloudEnvironment,
      }) {
        builderInvocations++;
        if (simulateDeleted) {
          throw const FormatException('IAP key file not found');
        }
        final version = builderInvocations;
        return () async => 'key-jwt-v$version';
      }

      final repo = CastClientRepository(
        transport: WsClientTransport(channelFactory: harness.openClientChannel),
        enableReconnect: false,
      );
      final ws = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(promptForConnection: true),
        repository: repo,
        localHostDriver: _RecordingDesktopHostDriver(),
        audioController: FtermAudioController(
          requireUserGesture: false,
          engineFactory: null,
        ),
        storage: storage,
        resizeDebounce: Duration.zero,
        iapProviderBuilder: fakeBuilder,
      );
      addTearDown(ws.dispose);

      const wssUrl = 'wss://relay.example.com/v1/client';
      final id = await ws.addConnectionProfile(
        const RelayConnectionProfile(
          id: RelayConnectionId(''),
          name: 'relay',
          serverUrl: wssUrl,
          clientToken: 't',
          iap: RelayIapConfig(keyFilePath: '/tmp/key.json'),
        ),
        connectNow: true,
      );
      expect(builderInvocations, equals(1));
      expect(
        await ws.repository.transport.iapTokenProvider!(),
        equals('key-jwt-v1'),
      );

      // Second saveConnectionProfile with identical keyFilePath must re-invoke builder for key rotation.
      final existing = ws.relayManager.connectionById(id)!.profile;
      await ws.saveConnectionProfile(existing, reconnect: true);
      expect(builderInvocations, equals(2));
      expect(
        await ws.repository.transport.iapTokenProvider!(),
        equals('key-jwt-v2'),
      );

      // Third saveConnectionProfile after key file deletion must fail rather than returning stale cached signer.
      simulateDeleted = true;
      await expectLater(
        () => ws.saveConnectionProfile(existing, reconnect: true),
        throwsFormatException,
      );
      expect(builderInvocations, equals(3));
    });

    testWidgets(
      'L4: Settings -> Connections resets _busy state when addConnectionProfile throws non-FormatException',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final harness = AppThreeWayWsHarness();
        addTearDown(harness.dispose);
        final storage = _CountingSettingsStorage();

        FtermWorkspaceController? workspace;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: true),
            channelFactory: harness.openClientChannel,
            localHostDriver: _RecordingDesktopHostDriver(),
            settingsStorage: storage,
            resizeDebounce: Duration.zero,
            gcloudPathProber: () => null,
            iapProviderBuilder: ({
              required serverUri,
              serviceAccount,
              keyFilePath,
              gcloudPath,
              gcloudEnvironment,
            }) => throw StateError('simulated unexpected IAP builder crash'),
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await settleCastApp(tester, cycles: 3);

        workspace!.openSettingsOverlay(initialSection: .connections);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('connections-add-button')));
        await tester.pump();

        final saMode = find.byKey(const ValueKey('connections-iap-mode-sa'));
        await tester.ensureVisible(saMode);
        await tester.pump();
        await tester.tap(saMode);
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'wss://iap-relay.run.app/v1/client',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-client-token-field')),
          'tok',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-iap-sa-field')),
          'viewer@proj.iam.gserviceaccount.com',
        );
        await tester.pump();

        final submitFinder = find.byKey(
          const ValueKey('connections-save-connect-button'),
        );
        await tester.ensureVisible(submitFinder);
        await tester.pump();
        await tester.tap(submitFinder);
        await tester.pump();
        expect(tester.takeException(), isNull);

        final submitButton = tester.widget<BlenderButton>(
          find.ancestor(of: submitFinder, matching: find.byType(BlenderButton)),
        );
        expect(submitButton.onPressed, isNotNull);
        expect(
          find.textContaining('simulated unexpected IAP builder crash'),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await settleCastApp(tester, cycles: 2);
      },
    );

    testWidgets(
      'surfaces async relay connect errors (such as gcloud IAP failures) in Settings -> Connections and clears them on auth',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final harness = AppThreeWayWsHarness();
        addTearDown(harness.dispose);
        final storage = _CountingSettingsStorage();
        var shouldFailDial = true;

        FtermWorkspaceController? workspace;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(
              serverUri: Uri.parse('wss://iap-relay.run.app/v1/client'),
              token: 'tok',
              promptForConnection: false,
            ),
            channelFactory: () {
              if (shouldFailDial) {
                return Future.error(
                  const ProcessException(
                    '/Users/codefu/development/google-cloud-sdk/bin/gcloud',
                    ['iam', 'service-accounts', 'sign-jwt'],
                    'exit code 1: Access was blocked by Context Aware Access.',
                    1,
                  ),
                );
              }
              return harness.openClientChannel();
            },
            localHostDriver: _RecordingDesktopHostDriver(),
            settingsStorage: storage,
            resizeDebounce: Duration.zero,
            gcloudPathProber: () => null,
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await settleCastApp(tester, cycles: 4);

        workspace!.openSettingsOverlay(initialSection: .connections);
        await tester.pump();
        expect(
          find.textContaining('Access was blocked by Context Aware Access.'),
          findsOneWidget,
        );

        // Session Picker also reflects the connect error.
        workspace!.setOverlay(FtermOverlay.sessionPicker);
        await tester.pump();
        expect(
          find.textContaining('Access was blocked by Context Aware Access.'),
          findsOneWidget,
        );

        shouldFailDial = false;
        final connId = workspace!.relayManager.connections.single.id;
        await workspace!.connectConnection(connId);
        await settleCastApp(tester, cycles: 4);

        workspace!.openSettingsOverlay(initialSection: .connections);
        await tester.pump();
        expect(
          find.textContaining('Access was blocked by Context Aware Access.'),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await settleCastApp(tester, cycles: 2);
      },
    );

    test('RelayCredentials persists and hydrates gcloudEnvironment and drops malformed stored entries', () async {
      const creds = RelayCredentials(
        serverUrl: 'wss://iap-relay.run.app/v1/client',
        clientToken: 'tok',
        iapServiceAccount: 'viewer@proj.iam.gserviceaccount.com',
        gcloudPath: '/Users/codefu/development/google-cloud-sdk/bin/gcloud',
        gcloudEnvironment: {
          'CLOUDSDK_CONTEXT_AWARE_USE_CLIENT_CERTIFICATE': 'true',
          'CLOUDSDK_CONTEXT_AWARE_CERTIFICATE_CONFIG_FILE_PATH':
              '/etc/certificate_config.json',
        },
      );
      final decoded = RelayCredentials.fromJsonString(creds.toJsonString());
      expect(decoded, equals(creds));
      expect(decoded.hashCode, equals(creds.hashCode));
      expect(decoded.isEmpty, isFalse);

      final envOnly = const RelayCredentials(
        gcloudEnvironment: {'HTTPS_PROXY': 'http://proxy:8080'},
      );
      expect(envOnly.isEmpty, isFalse);

      // Corrupt entries in hand-edited settings.json are filtered cleanly.
      final filtered = RelayCredentials.fromJsonString(
        jsonEncode({
          'gcloudEnvironment': {
            'VALID_KEY': 'ok',
            'BAD-KEY': 'drop',
            'NUM_VAL': 42,
            'NUL_VAL': 'a\x00b',
          },
        }),
      );
      expect(filtered.gcloudEnvironment, equals({'VALID_KEY': 'ok'}));

      // Startup hydration forwards saved gcloudEnvironment to iapProviderBuilder.
      final storage = _CountingSettingsStorage();
      saveStoredRelayCredentials(storage, creds);
      final seenEnvs = <Map<String, String>>[];
      final harness = AppThreeWayWsHarness();
      addTearDown(harness.dispose);
      final ws = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(promptForConnection: true),
        repository: CastClientRepository(
          transport: WsClientTransport(
            channelFactory: harness.openClientChannel,
          ),
          enableReconnect: false,
        ),
        localHostDriver: _RecordingDesktopHostDriver(),
        audioController: FtermAudioController(
          requireUserGesture: false,
          engineFactory: null,
        ),
        storage: storage,
        resizeDebounce: Duration.zero,
        iapProviderBuilder:
            ({
              required serverUri,
              serviceAccount,
              keyFilePath,
              gcloudPath,
              gcloudEnvironment,
            }) {
              seenEnvs.add(gcloudEnvironment ?? const {});
              return () async => 'hydrated-jwt';
            },
      );
      addTearDown(ws.dispose);
      await ws.start();

      expect(seenEnvs, hasLength(1));
      expect(seenEnvs.single, equals(creds.gcloudEnvironment));
      expect(
        ws.relayManager.connections.single.profile.iap.gcloudEnvironment,
        equals(creds.gcloudEnvironment),
      );
    });

    testWidgets(
      'Settings -> Connections multi-line gcloud Environment box validates, persists, forwards, and restores KEY=VALUE lines',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = Directory.systemTemp.createTempSync(
          'fterm_gcloud_env_ui_',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final settingsFile = File(p.join(tempDir.path, 'settings.json'));
        final fileStorage = FileSettingsStorage(settingsFile);

        final harness = AppThreeWayWsHarness();
        addTearDown(harness.dispose);
        final builtEnvs = <Map<String, String>>[];

        FtermWorkspaceController? workspace;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: true),
            channelFactory: harness.openClientChannel,
            localHostDriver: _RecordingDesktopHostDriver(),
            settingsStorage: fileStorage,
            resizeDebounce: Duration.zero,
            gcloudPathProber: () => '/usr/local/bin/gcloud',
            iapProviderBuilder:
                ({
                  required serverUri,
                  serviceAccount,
                  keyFilePath,
                  gcloudPath,
                  gcloudEnvironment,
                }) {
                  builtEnvs.add(gcloudEnvironment ?? const {});
                  return () async => 'ui-env-jwt';
                },
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await settleCastApp(tester, cycles: 3);

        workspace!.openSettingsOverlay(initialSection: .connections);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('connections-add-button')));
        await tester.pump();
        final saMode = find.byKey(const ValueKey('connections-iap-mode-sa'));
        await tester.ensureVisible(saMode);
        await tester.pump();
        await tester.tap(saMode);
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('connections-url-field')),
          'wss://iap-relay.run.app/v1/client',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-client-token-field')),
          'viewer-tok',
        );
        await tester.enterText(
          find.byKey(const ValueKey('connections-iap-sa-field')),
          'viewer@proj.iam.gserviceaccount.com',
        );

        // Invalid env line surfaces inline validation error and keeps overlay open.
        final envFieldFinder = find.byKey(
          const ValueKey('connections-gcloud-env-field'),
        );
        await tester.ensureVisible(envFieldFinder);
        await tester.pump();
        await tester.enterText(envFieldFinder, 'MISSING_EQUALS_LINE');
        await tester.pump();
        final submitFinder = find.byKey(
          const ValueKey('connections-save-connect-button'),
        );
        await tester.ensureVisible(submitFinder);
        await tester.pump();
        await tester.tap(submitFinder);
        await tester.pump();
        expect(find.textContaining('expected KEY=VALUE'), findsOneWidget);
        expect(builtEnvs, isEmpty);

        // Valid multi-line KEY=VALUE entries with comments and `export ` submit and persist.
        await tester.ensureVisible(envFieldFinder);
        await tester.pump();
        await tester.enterText(
          envFieldFinder,
          '# Context Aware Access\n'
          'export CLOUDSDK_CONTEXT_AWARE_USE_CLIENT_CERTIFICATE=true\n'
          'CLOUDSDK_CONTEXT_AWARE_CERTIFICATE_CONFIG_FILE_PATH="/etc/certificate_config.json"\n',
        );
        await tester.pump();
        await tester.ensureVisible(submitFinder);
        await tester.pump();
        await tester.tap(submitFinder);
        await settleCastApp(tester, cycles: 4);
        await tester.runAsync(fileStorage.flush);

        const expectedEnv = {
          'CLOUDSDK_CONTEXT_AWARE_USE_CLIENT_CERTIFICATE': 'true',
          'CLOUDSDK_CONTEXT_AWARE_CERTIFICATE_CONFIG_FILE_PATH':
              '/etc/certificate_config.json',
        };
        expect(builtEnvs, isNotEmpty);
        expect(builtEnvs.last, equals(expectedEnv));
        expect(
          loadStoredRelayConnections(FileSettingsStorage(settingsFile))
              .connections
              .single
              .iap
              .gcloudEnvironment,
          equals(expectedEnv),
        );

        // Re-opening Settings -> Connections restores the persisted env lines.
        workspace!.dismissOverlay();
        await tester.pump();
        workspace!.openSettingsOverlay(initialSection: .connections);
        await tester.pump();
        await tester.ensureVisible(envFieldFinder);
        await tester.pump();
        final envField = tester.widget<TextField>(envFieldFinder);
        expect(
          envField.controller!.text,
          contains('CLOUDSDK_CONTEXT_AWARE_USE_CLIENT_CERTIFICATE=true'),
        );
        expect(
          envField.controller!.text,
          contains(
            'CLOUDSDK_CONTEXT_AWARE_CERTIFICATE_CONFIG_FILE_PATH=/etc/certificate_config.json',
          ),
        );

        // Leaving invalid text in the hidden Service Account env field does not
        // block saving after switching to None, and preserves saved env.
        await tester.enterText(envFieldFinder, 'INVALID_HIDDEN_LINE');
        final noneMode = find.byKey(
          const ValueKey('connections-iap-mode-none'),
        );
        await tester.ensureVisible(noneMode);
        await tester.pump();
        await tester.tap(noneMode);
        await tester.pump();
        await tester.ensureVisible(submitFinder);
        await tester.pump();
        await tester.tap(submitFinder);
        await settleCastApp(tester, cycles: 3);
        await tester.runAsync(fileStorage.flush);
        expect(
          workspace!
              .relayManager
              .connections
              .single
              .profile
              .iap
              .gcloudEnvironment,
          equals(expectedEnv),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await settleCastApp(tester, cycles: 2);
      },
    );

    test('recordRelayConnectError deduplicates logs, truncates emojis safely, clears on authFailed, and ws:// switch accepts gcloudEnvironment', () async {
      // RelayCredentials.toJsonString filters invalid keys & newline values.
      const dirtyCreds = RelayCredentials(
        gcloudEnvironment: {'GOOD': 'ok', 'BAD-KEY': 'drop', 'NEWLINE': 'a\nb'},
      );
      expect(
        RelayCredentials.fromJsonString(dirtyCreds.toJsonString())
            .gcloudEnvironment,
        equals({'GOOD': 'ok'}),
      );

      final storage = _CountingSettingsStorage();
      final harness = AppThreeWayWsHarness();
      addTearDown(harness.dispose);
      final repo = CastClientRepository(
        transport: WsClientTransport(channelFactory: harness.openClientChannel),
        enableReconnect: false,
      );
      final ws = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(
          serverUri: Uri.parse('wss://iap-relay.run.app/v1/client'),
          token: 'tok',
          iapServiceAccount: 'viewer@proj.iam.gserviceaccount.com',
        ),
        repository: repo,
        localHostDriver: _RecordingDesktopHostDriver(),
        audioController: FtermAudioController(
          requireUserGesture: false,
          engineFactory: null,
        ),
        storage: storage,
        resizeDebounce: Duration.zero,
        iapProviderBuilder:
            ({
              required serverUri,
              serviceAccount,
              keyFilePath,
              gcloudPath,
              gcloudEnvironment,
            }) =>
                () async => 'jwt',
      );
      addTearDown(ws.dispose);

      // Repeated identical connect errors are idempotent (single diagnostic entry).
      ws.recordRelayConnectError('Line 1\nLine 2');
      ws.recordRelayConnectError('Line 1\nLine 2');
      expect(ws.lastConnectError, equals('Line 1\nLine 2'));
      expect(ws.lastConnectErrorSummary, equals('Line 1'));
      expect(
        ws.diagnosticLog.entries
            .where((e) => e.kind == DiagnosticEventKind.relayConnectFailed)
            .length,
        equals(1),
      );

      // Long emoji errors truncate on grapheme boundaries without splitting surrogate pairs.
      final emojiBoom = List<String>.filled(450, '🔥').join();
      ws.recordRelayConnectError(emojiBoom);
      expect(ws.lastConnectError, endsWith('...'));
      expect(() => utf8.encode(ws.lastConnectError!), returnsNormally);

      // Fatal auth error clears stale dial error.
      clientMessageReceivedEvent.post(
        repo.bus,
        const ErrorFrame(code: 'auth_failed', message: 'Invalid token'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(ws.lastConnectError, isNull);
      expect(ws.lastConnectErrorSummary, isNull);

      // Switching from wss:// (with active SA) to ws:// while passing gcloudEnvironment succeeds.
      final connId = ws.relayManager.connections.single.id;
      await ws.saveConnectionProfile(
        RelayConnectionProfile(
          id: connId,
          name: 'local',
          serverUrl: 'ws://127.0.0.1:8420/v1/client',
          clientToken: 'tok',
          iap: RelayIapConfig.empty,
        ),
        reconnect: true,
      );
      expect(ws.activeRelayUri.scheme, equals('ws'));

      // Invalid programmatic gcloudEnvironment map throws ArgumentError.
      await expectLater(
        () => ws.saveConnectionProfile(
          RelayConnectionProfile(
            id: connId,
            name: 'bad-env',
            serverUrl: 'wss://iap-relay.run.app/v1/client',
            clientToken: 'tok',
            iap: const RelayIapConfig(
              gcloudEnvironment: <String, String>{'BAD-KEY': 'x'},
            ),
          ),
          reconnect: true,
        ),
        throwsArgumentError,
      );
    });

    test('surfaces protocol mismatch banner and connect error without wiping Web credentials or entering authFailed', () async {
      final storage = _CountingSettingsStorage();
      const storedCreds = RelayCredentials(
        serverUrl: 'wss://relay.example:8420/v1/client',
        clientToken: 'valid-secret-token',
      );
      saveStoredRelayCredentials(storage, storedCreds);

      var serverVersion = 10;
      Future<StreamChannel<Uint8List>> openChannel() async {
        final controller = StreamChannelController<Uint8List>();
        unawaited(
          controller.local.stream.first.then((_) {
            if (serverVersion != BufferFrameCodec.protocolVersion) {
              final raw = Uint8List.fromList(
                BufferFrameCodec.encode(
                  const ErrorFrame(
                    code: 'bad_auth',
                    message:
                        'Unsupported wire version: '
                        '${BufferFrameCodec.protocolVersion}',
                  ),
                ),
              )..[0] = serverVersion;
              controller.local.sink.add(raw);
            } else {
              controller.local.sink.add(
                BufferFrameCodec.encode(const AuthAcceptedFrame(role: .client)),
              );
            }
          }),
        );
        return controller.foreign;
      }

      late FtermWorkspaceController ws;
      final repo = CastClientRepository(
        transport: WsClientTransport(
          serverUri: Uri.parse('wss://relay.example:8420/v1/client'),
          token: 'valid-secret-token',
          channelFactory: openChannel,
        ),
        enableReconnect: false,
        onConnectError: (error) => ws.recordRelayConnectError(error),
      );
      ws = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(
          serverUri: Uri.parse('wss://relay.example:8420/v1/client'),
          token: 'valid-secret-token',
        ),
        repository: repo,
        localHostDriver: host_stub.createPlatformLocalHostDriver(),
        audioController: FtermAudioController(
          requireUserGesture: false,
          engineFactory: null,
        ),
        storage: storage,
        resizeDebounce: Duration.zero,
      );
      addTearDown(ws.dispose);

      await repo.connect(retryOnFailure: true);
      await Future<void>.delayed(Duration.zero);

      expect(
        ws.statusBanner,
        contains(
          'Relay protocol mismatch '
          '(server v10, client v${BufferFrameCodec.protocolVersion})',
        ),
      );
      expect(
        ws.lastConnectError,
        contains(
          'Relay protocol mismatch '
          '(server v10, client v${BufferFrameCodec.protocolVersion})',
        ),
      );
      expect(ws.connectionState, isNot(ClientConnectionState.authFailed));
      expect(
        ws.diagnosticLog.entries.map((e) => e.kind),
        contains(DiagnosticEventKind.relayProtocolError),
      );
      // Stored Web credentials must remain intact across protocol mismatch.
      expect(loadStoredRelayCredentials(storage), equals(storedCreds));

      // Once the server upgrades to v11 and accepts auth, errors clear.
      serverVersion = BufferFrameCodec.protocolVersion;
      await repo.connect(retryOnFailure: true);
      await Future<void>.delayed(Duration.zero);

      expect(ws.connectionState, equals(ClientConnectionState.authenticated));
      expect(ws.statusBanner, isNull);
      expect(ws.lastConnectError, isNull);
    });
  });

  group('Desktop relay disabled state persistence', () {
    test('RelayCredentials round-trips disabled flag while staying backward-compatible with legacy JSON', () {
      expect(RelayCredentials.empty.hasConfiguration, isFalse);
      expect(RelayCredentials.empty.disabled, isFalse);

      const configured = RelayCredentials(
        serverUrl: 'wss://relay.example/v1/client',
        clientToken: 'viewer-tok',
        casterToken: 'caster-tok',
        disabled: true,
      );
      expect(configured.hasConfiguration, isTrue);
      expect(configured.isEmpty, isFalse);
      expect(
        RelayCredentials.fromJsonString(configured.toJsonString()),
        equals(configured),
      );
      expect(
        RelayCredentials.fromJsonString(configured.toJsonString()).hashCode,
        equals(configured.hashCode),
      );

      // Enabled credentials omit the optional 'disabled' key for backward compatibility.
      final enabled = configured.copyWith(disabled: false);
      expect(enabled.disabled, isFalse);
      final decodedMap =
          jsonDecode(enabled.toJsonString()) as Map<Object?, Object?>;
      expect(decodedMap.containsKey('disabled'), isFalse);

      // Legacy JSON without 'disabled' defaults to disabled == false.
      final legacy = RelayCredentials.fromJsonString(
        jsonEncode(<String, Object?>{
          'serverUrl': 'wss://legacy.example/v1/client',
          'clientToken': 'old-tok',
        }),
      );
      expect(legacy.disabled, isFalse);
    });

    test('per-connection autoConnect: false persists across desktop restarts while connectConnection connects on demand', () async {
      final tmp = Directory.systemTemp.createTempSync(
        'fterm_autoconnect_restart_test_',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));

      final settingsFile = File(p.join(tmp.path, 'fterm', 'settings.json'));
      final initialStorage = FileSettingsStorage(settingsFile);
      saveStoredPreferences(
        initialStorage,
        const FtermPreferences(autoHideSingleTab: true),
      );
      saveStoredRelayCredentials(
        initialStorage,
        const RelayCredentials(
          serverUrl: 'ws://127.0.0.1:8420/v1/client',
          clientToken: 'saved-client-token',
          casterToken: 'saved-caster-token',
        ),
      );
      await initialStorage.flush();

      // First launch: migrated v1 profile auto-connects to dead relay.
      final firstAttempts = <Uri>[];
      final firstStorage = FileSettingsStorage(settingsFile);
      final firstRepo = CastClientRepository(
        transport: WsClientTransport(
          channelFactory: () => Future<StreamChannel<Uint8List>>.error(
            const SocketException('Connection refused'),
          ),
        ),
        baseReconnectDelay: const Duration(seconds: 30),
      );
      clientConnectingEvent.addListener(firstRepo.bus, firstAttempts.add);
      final firstDriver = _RecordingDesktopHostDriver();
      final firstWs = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(promptForConnection: true),
        repository: firstRepo,
        localHostDriver: firstDriver,
        audioController: FtermAudioController(),
        storage: firstStorage,
        resizeDebounce: Duration.zero,
      );
      addTearDown(() async {
        await firstWs.dispose();
        await firstDriver.dispose();
      });

      await firstWs.start();
      await Future<void>.delayed(Duration.zero);
      expect(
        firstAttempts,
        equals([Uri.parse('ws://127.0.0.1:8420/v1/client')]),
      );
      expect(
        firstWs.connectionState,
        equals(ClientConnectionState.reconnecting),
      );
      expect(firstWs.relayManager.hasActiveConnections, isTrue);

      // Save profile with autoConnect: false and disconnect all relays.
      final conn = firstWs.relayManager.connections.single;
      await firstWs.saveConnectionProfile(
        conn.profile.copyWith(autoConnect: false),
        reconnect: false,
      );
      await firstWs.disconnectAllRelays();
      await firstStorage.flush();

      expect(
        firstWs.connectionState,
        equals(ClientConnectionState.unconnected),
      );
      expect(firstWs.relayManager.hasActiveConnections, isFalse);
      expect(firstWs.lastConnectError, isNull);
      expect(firstWs.statusBanner, isNull);

      // settings.json retains saved profile with autoConnect: false and siblings.
      final onDisk = loadStoredRelayConnections(
        FileSettingsStorage(settingsFile),
      ).connections.single;
      expect(onDisk.autoConnect, isFalse);
      expect(onDisk.serverUrl, equals('ws://127.0.0.1:8420/v1/client'));
      expect(onDisk.clientToken, equals('saved-client-token'));
      expect(onDisk.casterToken, equals('saved-caster-token'));

      // Second launch reading the same settings.json must NOT dial any relay.
      final secondAttempts = <Uri>[];
      final secondStorage = FileSettingsStorage(settingsFile);
      final secondRepo = CastClientRepository(
        transport: WsClientTransport(
          channelFactory: () => Future<StreamChannel<Uint8List>>.error(
            const SocketException('Connection refused'),
          ),
        ),
        baseReconnectDelay: const Duration(seconds: 30),
      );
      clientConnectingEvent.addListener(secondRepo.bus, secondAttempts.add);
      final secondDriver = _RecordingDesktopHostDriver();
      final secondWs = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(promptForConnection: true),
        repository: secondRepo,
        localHostDriver: secondDriver,
        audioController: FtermAudioController(),
        storage: secondStorage,
        resizeDebounce: Duration.zero,
      );
      addTearDown(() async {
        await secondWs.dispose();
        await secondDriver.dispose();
      });

      await secondWs.start();
      await Future<void>.delayed(Duration.zero);
      expect(secondAttempts, isEmpty);
      expect(
        secondWs.connectionState,
        equals(ClientConnectionState.unconnected),
      );
      expect(secondWs.preferences.autoHideSingleTab, isTrue);
      expect(secondWs.tabs, hasLength(1));

      // Connecting on demand dials the preserved relay, and saving autoConnect: true persists it.
      final secondConn = secondWs.relayManager.connections.single;
      await secondWs.connectConnection(secondConn.id);
      expect(
        secondAttempts,
        equals([Uri.parse('ws://127.0.0.1:8420/v1/client')]),
      );
      await secondWs.saveConnectionProfile(
        secondConn.profile.copyWith(autoConnect: true),
        reconnect: false,
      );
      await secondStorage.flush();
      expect(
        loadStoredRelayConnections(FileSettingsStorage(settingsFile))
            .connections
            .single
            .autoConnect,
        isTrue,
      );
    });

    test('disconnectAllRelays preserves Settings -> Connections overlay while disconnecting', () async {
      final storage = _CountingSettingsStorage();
      saveStoredRelayCredentials(
        storage,
        const RelayCredentials(
          serverUrl: 'ws://127.0.0.1:8420/v1/client',
          clientToken: 'tok',
        ),
      );
      final repo = CastClientRepository(
        transport: WsClientTransport(
          channelFactory: () => Future<StreamChannel<Uint8List>>.error(
            const SocketException('Connection refused'),
          ),
        ),
        baseReconnectDelay: const Duration(seconds: 30),
      );
      final driver = _RecordingDesktopHostDriver();
      final ws = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(promptForConnection: true),
        repository: repo,
        localHostDriver: driver,
        audioController: FtermAudioController(),
        storage: storage,
        resizeDebounce: Duration.zero,
      );
      addTearDown(() async {
        await ws.dispose();
        await driver.dispose();
      });

      await ws.start();
      await Future<void>.delayed(Duration.zero);
      ws.openSettingsOverlay(initialSection: .connections);

      await ws.disconnectAllRelays();

      expect(ws.connectionState, equals(ClientConnectionState.unconnected));
      expect(ws.activeOverlay, equals(FtermOverlay.settings));
      expect(
        ws.activeSettingsSection,
        equals(FtermSettingsSection.connections),
      );
    });
  });
}

final class _RecordingRoutedBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _outputController =
      StreamController<Uint8List>();
  final Completer<int> _exitCompleter = Completer<int>();
  bool _disposed = false;

  @override
  Stream<Uint8List> get output => _outputController.stream;

  @override
  Future<int> get exitCode => _exitCompleter.future;

  @override
  void write(Uint8List bytes) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exitCompleter.isCompleted) {
      _exitCompleter.complete(0);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    kill();
    if (!_outputController.isClosed) {
      await _outputController.close();
    }
  }
}

final class _RecordingDesktopHostDriver implements LocalHostDriver {
  final PtyRouter _router = PtyRouter();
  final List<_RecordingLocalPaneHost> hosts = [];

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    final session = _router.createSession(backend: _RecordingRoutedBackend());
    final host = _RecordingLocalPaneHost(
      id: 'rec-host-${hosts.length + 1}',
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

final class _RecordingLocalPaneHost implements LocalPaneHost {
  @override
  final String id;
  final PtyRouterSession _session;
  @override
  final TerminalPort port;
  final StreamController<LocalShareSnapshot> _shareCtrl =
      StreamController<LocalShareSnapshot>.broadcast();
  LocalShareSnapshot _snapshot = LocalShareSnapshot.unshared;
  IapTokenProvider? lastShareIapProvider;
  bool _disposed = false;

  _RecordingLocalPaneHost({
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
    lastShareIapProvider = iapTokenProvider;
    const id = SessionId('shared-1');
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
