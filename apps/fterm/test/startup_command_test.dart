import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/desktop_launch_env.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:fterm/src/workspace/local_host_driver_io.dart'
    show IoLocalHostDriver;
import 'package:fterm/src/workspace/split_tree_model.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_audio_flutter/termui_audio_flutter.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_pty/termui_pty.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CLI -e / --command and --quit-on-exit parsing', () {
    test('parses -e with no extra args, captures CWD, and stays out of relaunchArgs', () {
      var cwdReads = 0;
      final cfg = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const ['-e', 'btop'],
        environment: const {},
        readCurrentDirectory: () {
          cwdReads++;
          return '/home/dev/project';
        },
      );
      expect(cwdReads, equals(1));
      expect(cfg.initialCommand, equals('btop'));
      expect(cfg.initialCommandArgs, isEmpty);
      expect(cfg.initialWorkingDirectory, equals('/home/dev/project'));
      expect(cfg.quitOnExit, isFalse);
      expect(cfg.relaunchArgs, isEmpty);
    });

    test('consumes all trailing arguments verbatim after -e or --command', () {
      final shortCfg = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const [
          '-e',
          'btop',
          '-p',
          '1',
          '--server',
          'ws://ignored.example/v1/client',
          '--quit-on-exit',
          '--',
          '',
          '  spaced  ',
        ],
        environment: const {},
        readCurrentDirectory: () => '/tmp/work',
      );
      expect(shortCfg.initialCommand, equals('btop'));
      expect(
        shortCfg.initialCommandArgs,
        equals(const [
          '-p',
          '1',
          '--server',
          'ws://ignored.example/v1/client',
          '--quit-on-exit',
          '--',
          '',
          '  spaced  ',
        ]),
      );
      expect(shortCfg.serverUri, equals(CastLaunchConfig.defaultServerUri));
      expect(shortCfg.quitOnExit, isFalse);

      final longSpaceCfg = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const ['--command', 'vim', 'README.md', '-R'],
        environment: const {},
        readCurrentDirectory: () => '/tmp/work',
      );
      expect(longSpaceCfg.initialCommand, equals('vim'));
      expect(
        longSpaceCfg.initialCommandArgs,
        equals(const ['README.md', '-R']),
      );
      expect(longSpaceCfg.initialWorkingDirectory, equals('/tmp/work'));

      final longEqualsCfg = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const ['--command=htop', '-d', '10'],
        environment: const {},
        readCurrentDirectory: () => '/tmp/work',
      );
      expect(longEqualsCfg.initialCommand, equals('htop'));
      expect(longEqualsCfg.initialCommandArgs, equals(const ['-d', '10']));

      final longEqualsSolo = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const ['--command=btop'],
        environment: const {},
        readCurrentDirectory: () => '/tmp/work',
      );
      expect(longEqualsSolo.initialCommand, equals('btop'));
      expect(longEqualsSolo.initialCommandArgs, isEmpty);
    });

    test('parses preceding fterm flags alongside --quit-on-exit and excludes command flags from relaunchArgs', () {
      final cfg = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const [
          '--scrollback-lines',
          '12000',
          '--quit-on-exit',
          '-e',
          'btop',
          '-p',
          '1',
        ],
        environment: const {},
        readCurrentDirectory: () => '/tmp/work',
      );
      expect(cfg.scrollbackLines, equals(12000));
      expect(cfg.quitOnExit, isTrue);
      expect(cfg.initialCommand, equals('btop'));
      expect(cfg.initialCommandArgs, equals(const ['-p', '1']));
      expect(cfg.initialWorkingDirectory, equals('/tmp/work'));
      expect(cfg.relaunchArgs, equals(const ['--scrollback-lines', '12000']));
    });

    test('reads Directory.current by default for -e and skips CWD lookup without -e', () {
      final defaultPlatformCfg = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const ['-e', 'btop'],
      );
      expect(defaultPlatformCfg.initialCommand, equals('btop'));
      expect(
        defaultPlatformCfg.initialWorkingDirectory,
        equals(Directory.current.path),
      );

      var cwdReads = 0;
      final normalCfg = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const ['--', '-e', 'btop'],
        environment: const {},
        readCurrentDirectory: () {
          cwdReads++;
          return '/should/not/be/read';
        },
      );
      expect(cwdReads, equals(0));
      expect(normalCfg.initialCommand, isNull);
      expect(normalCfg.initialCommandArgs, isEmpty);
      expect(normalCfg.initialWorkingDirectory, isNull);
      expect(normalCfg.quitOnExit, isFalse);

      final blankCwdCfg = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const ['-e', 'btop'],
        environment: const {},
        readCurrentDirectory: () => '   ',
      );
      expect(blankCwdCfg.initialWorkingDirectory, isNull);
    });

    test(
      'rejects missing/blank commands and invalid --quit-on-exit combinations',
      () {
        for (final badArgs in const <List<String>>[
          <String>['-e'],
          <String>['--command'],
          <String>['-e', ''],
          <String>['-e', '   '],
          <String>['--command='],
          <String>['--command=   '],
          <String>['--quit-on-exit'],
          <String>['--quit-on-exit', '--', '-e', 'btop'],
          <String>['--quit-on-exit=true', '-e', 'btop'],
          <String>['--quit-on-exit=false', '--command', 'btop'],
        ]) {
          expect(
            () => resolveCastLaunchConfig(
              baseUri: Uri.parse('file:///Users/dev/fterm/'),
              args: badArgs,
              environment: const {},
              readCurrentDirectory: () => '/tmp',
            ),
            throwsFormatException,
            reason: 'Expected FormatException for args: $badArgs',
          );
        }
      },
    );
  });

  group('FtermWorkspaceController startup command & --quit-on-exit', () {
    test('launches -e command in caller CWD without loginShell and keeps pane open by default; new tabs/splits use default shell', () async {
      final env = _buildEnv(
        launchConfig: resolveCastLaunchConfig(
          baseUri: Uri.parse('file:///Users/dev/fterm/'),
          args: const ['-e', 'btop', '-p', '1'],
          environment: const {},
          readCurrentDirectory: () => '/home/dev/project',
        ),
      );
      addTearDown(env.dispose);

      await env.workspace.start();
      expect(env.driver.openedConfigs, hasLength(1));
      final startupShell = env.driver.openedConfigs.single;
      expect(startupShell.executable, equals('btop'));
      expect(startupShell.arguments, equals(const ['-p', '1']));
      expect(startupShell.loginShell, isFalse);
      expect(startupShell.workingDirectory, equals('/home/dev/project'));

      // Default behavior (no --quit-on-exit): pane stays open after exit.
      env.driver.backends.first.completeExit(0);
      await _waitForChrome(
        env.workspace,
        () => env.workspace.focusedPane?.hasExited == true,
      );
      expect(env.workspace.tabs, hasLength(1));
      expect(env.workspace.focusedPane?.hasExited, isTrue);
      expect(env.exitCount, equals(0));

      // Opening a new tab or split uses the configured default shell, not btop.
      await env.workspace.openLocalShellTab();
      await env.workspace.splitFocusedPane(SplitAxis.horizontal);
      expect(env.driver.openedConfigs, hasLength(3));
      expect(env.driver.openedConfigs[1].executable, isNull);
      expect(env.driver.openedConfigs[1].arguments, isEmpty);
      expect(env.driver.openedConfigs[1].loginShell, isTrue);
      expect(env.driver.openedConfigs[2].executable, isNull);
      expect(env.driver.openedConfigs[2].loginShell, isTrue);
    });

    test('--quit-on-exit closes the -e tab and requests app exit when it is the last tab', () async {
      final exited = Completer<void>();
      final env = _buildEnv(
        launchConfig: resolveCastLaunchConfig(
          baseUri: Uri.parse('file:///Users/dev/fterm/'),
          args: const ['--quit-on-exit', '--command', 'btop', '-p', '1'],
          environment: const {},
          readCurrentDirectory: () => '/home/dev/project',
        ),
        onExit: () {
          if (!exited.isCompleted) exited.complete();
        },
      );
      addTearDown(env.dispose);

      await env.workspace.start();
      expect(env.workspace.tabs, hasLength(1));

      env.driver.backends.first.completeExit(0);
      await exited.future.timeout(const Duration(seconds: 2));
      expect(env.workspace.tabs, isEmpty);
      expect(env.exitCount, equals(1));
    });

    test('--quit-on-exit requests cancelable app exit by default so didRequestAppExit runs', () async {
      final flushStarted = Completer<void>();
      final env = _buildEnv(
        launchConfig: CastLaunchConfig(
          promptForConnection: true,
          initialCommand: 'btop',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
        useDefaultExit: true,
      );
      addTearDown(env.dispose);

      await env.workspace.start();
      env.storage.flushStarted = flushStarted;

      // Under TestWidgetsFlutterBinding, AppExitType.required throws
      // FlutterError('Unexpected application exit request while running test'),
      // whereas AppExitType.cancelable resolves cleanly with AppExitResponse.cancel.
      env.driver.backends.first.completeExit(0);
      await flushStarted.future.timeout(const Duration(seconds: 2));
      await env.driver.hosts.first.onDisposed.timeout(
        const Duration(seconds: 2),
      );
      await Future<void>.delayed(Duration.zero);
      expect(env.workspace.tabs, isEmpty);
      expect(env.storage.flushCalls, greaterThanOrEqualTo(1));
    });

    test('--quit-on-exit awaits BatchSettingsStorage.flush() before requesting exit', () async {
      final flushStarted = Completer<void>();
      final flushGate = Completer<void>();
      final exited = Completer<void>();
      final env = _buildEnv(
        launchConfig: CastLaunchConfig(
          promptForConnection: true,
          initialCommand: 'btop',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
        onExit: () {
          if (!exited.isCompleted) exited.complete();
        },
      );
      addTearDown(env.dispose);

      await env.workspace.start();
      env.workspace.updatePreferences(
        env.workspace.preferences.copyWith(fontSize: 16.0),
      );
      env.storage
        ..flushStarted = flushStarted
        ..flushGate = flushGate;

      env.driver.backends.first.completeExit(0);
      await flushStarted.future.timeout(const Duration(seconds: 2));
      expect(env.exitCount, equals(0));
      expect(
        env.storage.entries[ftermPreferencesStorageKey],
        contains('"fontSize":16.0'),
      );

      flushGate.complete();
      await exited.future.timeout(const Duration(seconds: 2));
      expect(env.exitCount, equals(1));
      expect(env.storage.flushCalls, greaterThanOrEqualTo(1));
    });

    test('opening a tab while --quit-on-exit settings flush is pending cancels app exit', () async {
      final flushStarted = Completer<void>();
      final flushGate = Completer<void>();
      final env = _buildEnv(
        launchConfig: CastLaunchConfig(
          promptForConnection: true,
          initialCommand: 'btop',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
      );
      addTearDown(env.dispose);

      await env.workspace.start();
      env.storage
        ..flushStarted = flushStarted
        ..flushGate = flushGate;

      env.driver.backends.first.completeExit(0);
      await flushStarted.future.timeout(const Duration(seconds: 2));

      // Opening a new tab mid-flush must abort the pending quit.
      await env.workspace.openLocalShellTab();
      flushGate.complete();
      await Future<void>.delayed(Duration.zero);

      expect(env.exitCount, equals(0));
      expect(env.workspace.tabs, hasLength(1));
    });

    test('aborted immediate --quit-on-exit resumes start() and initiates relay startup', () async {
      final flushStarted = Completer<void>();
      final flushGate = Completer<void>();
      var channelOpens = 0;
      final env = _buildEnv(
        launchConfig: CastLaunchConfig(
          serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
          token: 'dev-token',
          promptForConnection: false,
          initialCommand: 'true',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
        immediateExitCode: 0,
        channelFactory: () {
          channelOpens += 1;
          return Completer<Never>().future;
        },
      );
      addTearDown(env.dispose);
      env.storage
        ..flushStarted = flushStarted
        ..flushGate = flushGate;

      final startFuture = env.workspace.start();
      await flushStarted.future.timeout(const Duration(seconds: 2));

      // Open a tab while the immediate quit-on-exit flush is pending so exit cancels.
      await env.workspace.openLocalShellTab();
      flushGate.complete();
      await startFuture;
      await Future<void>.delayed(Duration.zero);

      expect(env.exitCount, equals(0));
      expect(env.workspace.tabs, hasLength(1));
      expect(channelOpens, greaterThanOrEqualTo(1));
    });

    test('--quit-on-exit isolates pane dispose, flush, and exit errors without leaking unhandled zone exceptions', () async {
      final zoneErrors = <Object>[];
      await runZonedGuarded(() async {
        final exited = Completer<void>();
        final env = _buildEnv(
          launchConfig: CastLaunchConfig(
            promptForConnection: true,
            initialCommand: 'btop',
            initialWorkingDirectory: '/home/dev/project',
            quitOnExit: true,
          ),
          onExit: () {
            if (!exited.isCompleted) exited.complete();
          },
        );
        addTearDown(env.dispose);

        await env.workspace.start();
        env.driver.hosts.first.throwOnDispose = StateError('pty boom');
        env.storage.throwOnFlush = StateError('flush boom');

        env.driver.backends.first.completeExit(0);
        await exited.future.timeout(const Duration(seconds: 2));
        expect(env.workspace.tabs, isEmpty);
        expect(env.exitCount, equals(1));

        // Throwing inside onRequestExit is also caught without leaking to the root zone.
        final exitThrowEnv = _buildEnv(
          launchConfig: CastLaunchConfig(
            promptForConnection: true,
            initialCommand: 'btop',
            initialWorkingDirectory: '/home/dev/project',
            quitOnExit: true,
          ),
          onExit: () => throw StateError('exit channel boom'),
        );
        addTearDown(exitThrowEnv.dispose);

        await exitThrowEnv.workspace.start();
        exitThrowEnv.driver.backends.first.completeExit(0);
        await exitThrowEnv.driver.hosts.first.onDisposed.timeout(
          const Duration(seconds: 2),
        );
        await Future<void>.delayed(Duration.zero);
        expect(exitThrowEnv.workspace.tabs, isEmpty);
        expect(exitThrowEnv.exitCount, equals(1));
      }, (error, _) => zoneErrors.add(error));
      expect(zoneErrors, isEmpty);
    });

    test('prepareForUpdateSwap overlapping openShell disposes late host and does not re-arm --quit-on-exit', () async {
      final openShellStarted = Completer<void>();
      final openShellGate = Completer<void>();
      final env = _buildEnv(
        launchConfig: CastLaunchConfig(
          promptForConnection: true,
          initialCommand: 'btop',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
      );
      addTearDown(env.dispose);
      env.driver
        ..openShellStarted = openShellStarted
        ..openShellGate = openShellGate;

      final startFuture = env.workspace.start();
      await openShellStarted.future.timeout(const Duration(seconds: 2));

      await env.workspace.prepareForUpdateSwap();
      openShellGate.complete();
      await startFuture;

      expect(env.workspace.tabs, isEmpty);
      expect(env.driver.hosts, hasLength(1));
      await env.driver.hosts.single.onDisposed.timeout(
        const Duration(seconds: 2),
      );
      env.driver.backends.single.completeExit(0);
      await Future<void>.delayed(Duration.zero);
      expect(env.exitCount, equals(0));
    });

    test('--quit-on-exit handles commands that exit immediately before start() returns and skips relay startup', () async {
      final exited = Completer<void>();
      var channelOpens = 0;
      final env = _buildEnv(
        launchConfig: CastLaunchConfig(
          serverUri: Uri.parse('ws://127.0.0.1:8420/v1/client'),
          token: 'dev-token',
          promptForConnection: false,
          initialCommand: 'true',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
        immediateExitCode: 0,
        channelFactory: () {
          channelOpens += 1;
          throw StateError('Relay should not connect when exiting');
        },
        onExit: () {
          if (!exited.isCompleted) exited.complete();
        },
      );
      addTearDown(env.dispose);

      await env.workspace.start();
      await exited.future.timeout(const Duration(seconds: 2));
      expect(env.workspace.tabs, isEmpty);
      expect(env.exitCount, equals(1));
      expect(channelOpens, equals(0));
    });

    test('--quit-on-exit closes and requests exit on non-zero immediate exit (such as missing binary)', () async {
      final exited = Completer<void>();
      final env = _buildEnv(
        launchConfig: CastLaunchConfig(
          promptForConnection: true,
          initialCommand: 'missing-binary',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
        immediateExitCode: 1,
        onExit: () {
          if (!exited.isCompleted) exited.complete();
        },
      );
      addTearDown(env.dispose);

      await env.workspace.start();
      await exited.future.timeout(const Duration(seconds: 2));
      expect(env.workspace.tabs, isEmpty);
      expect(env.exitCount, equals(1));
    });

    test('prepareForUpdateSwap cancels both in-flight and future --quit-on-exit app exits', () async {
      // Case 1: exit already in flight waiting on settings flush when update swap starts.
      final flushStarted = Completer<void>();
      final flushGate = Completer<void>();
      final inFlightEnv = _buildEnv(
        launchConfig: CastLaunchConfig(
          promptForConnection: true,
          initialCommand: 'btop',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
      );
      addTearDown(inFlightEnv.dispose);

      await inFlightEnv.workspace.start();
      inFlightEnv.storage
        ..flushStarted = flushStarted
        ..flushGate = flushGate;

      inFlightEnv.driver.backends.first.completeExit(0);
      await flushStarted.future.timeout(const Duration(seconds: 2));

      final swapFuture = inFlightEnv.workspace.prepareForUpdateSwap();
      flushGate.complete();
      await swapFuture;
      await Future<void>.delayed(Duration.zero);
      expect(inFlightEnv.exitCount, equals(0));

      // Case 2: prepareForUpdateSwap runs before the -e pane exits.
      final postSwapEnv = _buildEnv(
        launchConfig: CastLaunchConfig(
          promptForConnection: true,
          initialCommand: 'btop',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
      );
      addTearDown(postSwapEnv.dispose);

      await postSwapEnv.workspace.start();
      await postSwapEnv.workspace.prepareForUpdateSwap();
      postSwapEnv.driver.backends.first.completeExit(0);
      await postSwapEnv.driver.backends.first.exitCode;
      await Future<void>.delayed(Duration.zero);
      expect(postSwapEnv.exitCount, equals(0));
    });

    test('--quit-on-exit closes only the -e tab and keeps fterm open when another tab exists', () async {
      final env = _buildEnv(
        launchConfig: CastLaunchConfig(
          promptForConnection: true,
          initialCommand: 'btop',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
      );
      addTearDown(env.dispose);

      await env.workspace.start();
      final secondTabId = await env.workspace.openLocalShellTab();
      expect(env.workspace.tabs, hasLength(2));

      // Exiting the -e command closes tab 0 but does NOT quit fterm.
      env.driver.backends[0].completeExit(0);
      await _waitForChrome(env.workspace, () => env.workspace.tabs.length == 1);
      await env.driver.hosts[0].onDisposed.timeout(const Duration(seconds: 2));
      expect(env.workspace.tabs, hasLength(1));
      expect(env.workspace.tabs.single.tabId, equals(secondTabId));
      expect(env.exitCount, equals(0));

      // Exiting the normal second tab keeps it open (quit-on-exit applies only to -e).
      env.driver.backends[1].completeExit(0);
      await _waitForChrome(
        env.workspace,
        () => env.workspace.focusedPane?.hasExited == true,
      );
      expect(env.workspace.tabs, hasLength(1));
      expect(env.workspace.focusedPane?.hasExited, isTrue);
      expect(env.exitCount, equals(0));
    });

    test('--quit-on-exit closes only the -e pane when the tab has another split pane', () async {
      final env = _buildEnv(
        launchConfig: CastLaunchConfig(
          promptForConnection: true,
          initialCommand: 'btop',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
      );
      addTearDown(env.dispose);

      await env.workspace.start();
      await env.workspace.splitFocusedPane(SplitAxis.horizontal);
      expect(env.workspace.tabs, hasLength(1));
      expect(env.workspace.activeTab!.splitTree.paneIds, hasLength(2));
      final siblingPaneId = env.workspace.activeTab!.splitTree.paneIds.last;

      env.driver.backends[0].completeExit(0);
      await _waitForChrome(
        env.workspace,
        () => env.workspace.activeTab!.splitTree.paneIds.length == 1,
      );
      await env.driver.hosts[0].onDisposed.timeout(const Duration(seconds: 2));
      expect(env.workspace.tabs, hasLength(1));
      expect(
        env.workspace.activeTab!.splitTree.paneIds,
        equals([siblingPaneId]),
      );
      expect(env.exitCount, equals(0));
    });

    test(
      'manually closing the -e tab before exit does not trigger --quit-on-exit',
      () async {
        final env = _buildEnv(
          launchConfig: CastLaunchConfig(
            promptForConnection: true,
            initialCommand: 'btop',
            initialWorkingDirectory: '/home/dev/project',
            quitOnExit: true,
          ),
        );
        addTearDown(env.dispose);

        await env.workspace.start();
        await env.workspace.closeTab(0);
        expect(env.workspace.tabs, isEmpty);

        env.driver.backends.first.completeExit(0);
        await env.driver.backends.first.exitCode;
        await Future<void>.delayed(Duration.zero);
        expect(env.exitCount, equals(0));
      },
    );

    test('driver openShell failure reports status banner without quitting when --quit-on-exit is set', () async {
      final env = _buildEnv(
        launchConfig: CastLaunchConfig(
          promptForConnection: true,
          initialCommand: 'btop',
          initialWorkingDirectory: '/home/dev/project',
          quitOnExit: true,
        ),
        failNextOpenShell: true,
      );
      addTearDown(env.dispose);

      await env.workspace.start();
      expect(env.workspace.tabs, isEmpty);
      expect(env.workspace.statusBanner, contains('Local shell failed:'));
      expect(env.workspace.statusBanner, contains('openpty failed'));
      expect(env.exitCount, equals(0));
    });

    test(
      'ignores quitOnExit when CastLaunchConfig has no initialCommand',
      () async {
        final env = _buildEnv(
          launchConfig: CastLaunchConfig(
            promptForConnection: true,
            quitOnExit: true,
          ),
        );
        addTearDown(env.dispose);

        await env.workspace.start();
        env.driver.backends.first.completeExit(0);
        await _waitForChrome(
          env.workspace,
          () => env.workspace.focusedPane?.hasExited == true,
        );
        expect(env.workspace.tabs, hasLength(1));
        expect(env.workspace.focusedPane?.hasExited, isTrue);
        expect(env.exitCount, equals(0));
      },
    );

    test('IoLocalHostDriver launches -e zsh without POSIX -l and passes caller CWD while later tabs use loginShell', () async {
      final spawns =
          <
            ({
              String executable,
              List<String> arguments,
              String? workingDirectory,
            })
          >[];
      final driver = IoLocalHostDriver(
        isWindows: false,
        downloadConPty: false,
        backendFactory:
            ({
              required executable,
              required arguments,
              required initialCols,
              required initialRows,
              required pixelWidth,
              required pixelHeight,
              workingDirectory,
              environment,
            }) {
              spawns.add((
                executable: executable,
                arguments: List<String>.of(arguments),
                workingDirectory: workingDirectory,
              ));
              return _ControllablePtyBackend();
            },
      );
      final launchConfig = resolveCastLaunchConfig(
        baseUri: Uri.parse('file:///Users/dev/fterm/'),
        args: const ['-e', '/bin/zsh'],
        environment: const {},
        readCurrentDirectory: () => '/home/dev/project',
      );
      final repo = CastClientRepository(
        transport: WsClientTransport(
          serverUri: launchConfig.serverUri,
          token: launchConfig.token,
        ),
        enableReconnect: false,
      );
      final workspace = FtermWorkspaceController(
        launchConfig: launchConfig,
        repository: repo,
        localHostDriver: driver,
        audioController: FtermAudioController(
          engineFactory: _NoopAudioEngine.new,
        ),
        storage: _InMemorySettingsStorage(),
        resizeDebounce: Duration.zero,
      );
      addTearDown(workspace.dispose);

      await workspace.start();
      await workspace.openLocalShellTab(
        const LocalShellConfig(executable: '/bin/zsh', loginShell: true),
      );

      expect(spawns, hasLength(2));
      expect(spawns[0].executable, equals('/bin/zsh'));
      expect(spawns[0].arguments, isEmpty);
      expect(spawns[0].workingDirectory, equals('/home/dev/project'));
      expect(spawns[1].executable, equals('/bin/zsh'));
      expect(spawns[1].arguments, equals(const ['-l']));
    });
  });
}

Future<void> _waitForChrome(
  FtermWorkspaceController workspace,
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  if (predicate()) return;
  final completer = Completer<void>();
  void onChanged() {
    if (!completer.isCompleted && predicate()) {
      completer.complete();
    }
  }

  workspace.chromeNotifier.addListener(onChanged);
  try {
    if (!predicate()) {
      await completer.future.timeout(timeout);
    }
  } finally {
    workspace.chromeNotifier.removeListener(onChanged);
  }
}

final class _TestEnv {
  final FtermWorkspaceController workspace;
  final _CapturingLocalHostDriver driver;
  final _InMemorySettingsStorage storage;
  int exitCount = 0;

  _TestEnv({
    required this.workspace,
    required this.driver,
    required this.storage,
  });

  Future<void> dispose() => workspace.dispose();
}

_TestEnv _buildEnv({
  required CastLaunchConfig launchConfig,
  int? immediateExitCode,
  bool failNextOpenShell = false,
  bool useDefaultExit = false,
  ClientChannelFactory? channelFactory,
  void Function()? onExit,
}) {
  final driver = _CapturingLocalHostDriver(
    immediateExitCode: immediateExitCode,
    failNextOpenShell: failNextOpenShell,
  );
  final storage = _InMemorySettingsStorage();
  final repo = CastClientRepository(
    transport: WsClientTransport(
      serverUri: launchConfig.serverUri,
      token: launchConfig.token,
      channelFactory: channelFactory,
    ),
    enableReconnect: false,
  );
  late final _TestEnv env;
  final ws = FtermWorkspaceController(
    launchConfig: launchConfig,
    repository: repo,
    localHostDriver: driver,
    audioController: FtermAudioController(engineFactory: _NoopAudioEngine.new),
    storage: storage,
    resizeDebounce: Duration.zero,
    onRequestExit: useDefaultExit
        ? null
        : () async {
            env.exitCount++;
            onExit?.call();
          },
  );
  env = _TestEnv(workspace: ws, driver: driver, storage: storage);
  return env;
}

final class _CapturingLocalHostDriver implements LocalHostDriver {
  final PtyRouter _router = PtyRouter();
  final List<LocalShellConfig> openedConfigs = [];
  final List<_ControllablePtyBackend> backends = [];
  final List<_FakeLocalPaneHost> hosts = [];
  int? immediateExitCode;
  bool failNextOpenShell;
  Completer<void>? openShellStarted;
  Completer<void>? openShellGate;

  _CapturingLocalHostDriver({
    this.immediateExitCode,
    this.failNextOpenShell = false,
  });

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    if (failNextOpenShell) {
      failNextOpenShell = false;
      throw StateError('openpty failed');
    }
    if (openShellStarted case final started? when !started.isCompleted) {
      started.complete();
    }
    final gate = openShellGate;
    if (gate != null) {
      openShellGate = null;
      await gate.future;
    }
    openedConfigs.add(config);
    final backend = _ControllablePtyBackend();
    if (immediateExitCode case final code? when backends.isEmpty) {
      backend.completeExit(code);
    }
    backends.add(backend);
    final session = _router.createSession(backend: backend);
    final host = _FakeLocalPaneHost(
      id: 'fake-host-${hosts.length + 1}',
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

final class _ControllablePtyBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exit = Completer<int>();
  bool _disposed = false;

  void completeExit(int code) {
    if (!_exit.isCompleted) {
      _exit.complete(code);
    }
  }

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List bytes) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() => completeExit(0);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    kill();
    if (!_output.isClosed) {
      await _output.close();
    }
  }
}

final class _FakeLocalPaneHost implements LocalPaneHost {
  @override
  final String id;
  final PtyRouterSession _session;
  @override
  final TerminalPort port;
  final StreamController<LocalShareSnapshot> _shareCtrl =
      StreamController<LocalShareSnapshot>.broadcast();
  final Completer<void> _disposedCompleter = Completer<void>();
  bool _disposed = false;
  Object? throwOnDispose;

  Future<void> get onDisposed => _disposedCompleter.future;

  _FakeLocalPaneHost({
    required this.id,
    required this._session,
    required this.port,
  });

  @override
  Future<int> get exitCode => _session.exitCode;

  @override
  LocalShareSnapshot get shareSnapshot => LocalShareSnapshot.unshared;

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
  }) async => const SessionId('fake-share');

  @override
  Future<void> stopShare() async {}

  @override
  void setColorScheme(tui.TerminalBrightness brightness) {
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
    if (!_disposedCompleter.isCompleted) {
      _disposedCompleter.complete();
    }
    final err = throwOnDispose;
    if (err != null) {
      throwOnDispose = null;
      throw err;
    }
  }
}

final class _InMemorySettingsStorage implements BatchSettingsStorage {
  final Map<String, String> _entries = {};
  int flushCalls = 0;
  Completer<void>? flushStarted;
  Completer<void>? flushGate;
  Object? throwOnFlush;

  Map<String, String> get entries => Map<String, String>.unmodifiable(_entries);

  @override
  String? getItem(String key) => _entries[key];

  @override
  void setItem(String key, String value) {
    _entries[key] = value;
  }

  @override
  void setItems(Map<String, String> entries) {
    _entries.addAll(entries);
  }

  @override
  Object? get lastError => null;

  @override
  void invalidateCache() {}

  @override
  Future<void> flush() async {
    flushCalls += 1;
    if (flushStarted case final started? when !started.isCompleted) {
      started.complete();
    }
    final gate = flushGate;
    if (gate != null) {
      await gate.future;
    }
    final err = throwOnFlush;
    if (err != null) {
      throwOnFlush = null;
      throw err;
    }
  }
}

final class _NoopAudioEngine extends FlutterAudioEngine {
  @override
  Future<void> init({bool enableVisualization = true}) async {}

  @override
  Future<void> dispose() async {}
}
