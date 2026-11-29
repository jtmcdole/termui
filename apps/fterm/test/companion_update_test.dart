import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fterm_app.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/update/archive_validator_io.dart';
import 'package:fterm/src/update/manifest_utils.dart';
import 'package:fterm/src/update/swapper_io.dart';
import 'package:fterm/src/update/update_repository_io.dart';
import 'package:fterm/src/update/update_service.dart';
import 'package:fterm/src/update/update_service_io.dart';
import 'package:fterm/src/update/update_service_stub.dart' as web_stub;
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:path/path.dart' as p;
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_pty/termui_pty.dart';

import 'support/app_three_way_harness.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('Companion binary upgrades (termui_cast & termui_cast_server)', () {
    testWidgets(
      'detects local bin/termui_cast and bin/termui_cast_server on Linux, offers upgrade checkboxes, and upgrades them cleanly alongside fterm',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final root = Directory.systemTemp.createTempSync(
          'fterm_companion_linux_',
        );
        addTearDown(() {
          if (root.existsSync()) root.deleteSync(recursive: true);
        });

        final installDir = Directory(p.join(root.path, 'fterm_linux'))
          ..createSync();
        File(p.join(installDir.path, 'fterm')).writeAsStringSync('OLD-FTERM');
        Directory(p.join(installDir.path, 'data')).createSync();
        Directory(p.join(installDir.path, 'lib')).createSync();
        File(p.join(installDir.path, 'lib', 'libpty2_unix.so'))
            .writeAsStringSync('OLD-PTY');
        Directory(p.join(installDir.path, 'bin')).createSync();
        File(p.join(installDir.path, 'bin', 'termui_cast'))
            .writeAsStringSync('OLD-CASTER');
        File(p.join(installDir.path, 'bin', 'termui_cast_server'))
            .writeAsStringSync('OLD-SERVER');
        Directory(p.join(installDir.path, 'web')).createSync();
        File(p.join(installDir.path, 'web', 'old.gz'))
            .writeAsStringSync('OLD-WEB');

        final layout = resolvePortableInstallLayout(
          resolvedExecutable: p.join(installDir.path, 'fterm'),
          operatingSystem: 'linux',
          environment: const {},
          releaseMode: true,
        );
        expect(layout.capability, equals(SelfUpdateCapability.supported));

        final ftermArchive = _buildGzippedTar({
          'fterm': 'NEW-FTERM',
          'data/icudtl.dat': 'NEW-ICU',
          'lib/libapp.so': 'NEW-APP-SO',
          kFtermManifestFileName: jsonEncode([
            '.fterm-files.json',
            'data',
            'fterm',
            'lib',
          ]),
        });
        final casterArchive = _buildGzippedTar({
          'bin/termui_cast': 'NEW-CASTER',
          'lib/libpty2_unix.so': 'NEW-PTY',
        });
        final serverArchive = _buildGzippedTar({
          'bin/termui_cast_server': 'NEW-SERVER',
          'web/index.html.gz': 'NEW-WEB',
        });

        final httpClient = _MapUpdateHttpClient(
          tag: 'fterm-v0.11.0',
          assets: {
            'fterm-linux-x64.tar.gz': ftermArchive,
            'termui_cast-linux-x64.tar.gz': casterArchive,
            'termui_cast_server-linux-x64.tar.gz': serverArchive,
          },
        );

        int? exitCode;
        String? relaunchedExe;
        final service = IoUpdateService(
          currentVersion: FtermSemVer.parse('0.10.0'),
          repository: IoUpdateRepository(
            httpClient: httpClient,
            targetPlatform: DesktopTargetPlatform.linuxX64,
          ),
          layout: layout,
          freeDiskBytesProbe: (_) async => 1024 * 1024 * 1024,
          processRunner: (exe, args) async {
            if (exe.endsWith('tar')) {
              final archivePath = args[1];
              final destDir = args.last;
              final archiveName = p.basename(archivePath);
              if (archiveName.startsWith('fterm-')) {
                _writeFiles(destDir, {
                  'fterm': 'NEW-FTERM',
                  'data/icudtl.dat': 'NEW-ICU',
                  'lib/libapp.so': 'NEW-APP-SO',
                  kFtermManifestFileName: jsonEncode([
                    '.fterm-files.json',
                    'data',
                    'fterm',
                    'lib',
                  ]),
                });
              } else if (archiveName.startsWith('termui_cast_server-')) {
                _writeFiles(destDir, {
                  'bin/termui_cast_server': 'NEW-SERVER',
                  'web/index.html.gz': 'NEW-WEB',
                });
              } else if (archiveName.startsWith('termui_cast-')) {
                _writeFiles(destDir, {
                  'bin/termui_cast': 'NEW-CASTER',
                  'lib/libpty2_unix.so': 'NEW-PTY',
                });
              }
            }
            return ProcessResult(1, 0, '', '');
          },
          detachedLauncher: (exe, _, _) async => relaunchedExe = exe,
          onExit: (code) => exitCode = code,
          environment: const {},
        );

        FtermWorkspaceController? workspace;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(),
            localHostDriver: _IdleDesktopLocalHostDriver(),
            settingsStorage: _MemorySettingsStorage(),
            updateService: service,
            isWebOverride: false,
            resizeDebounce: Duration.zero,
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await settleCastApp(tester);

        workspace!.openSettingsOverlay(initialSection: .updates);
        await tester.pump();
        await tester.runAsync(workspace!.updateViewModel.checkForUpdates);
        await tester.pump();

        expect(
          workspace!.updateViewModel.status,
          equals(UpdateStatus.available),
        );
        expect(
          find.byKey(const ValueKey('settings-update-companion-termui_cast')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey('settings-update-companion-termui_cast_server'),
          ),
          findsOneWidget,
        );

        await tester.runAsync(
          workspace!.updateViewModel.downloadAvailableUpdate,
        );
        await tester.pump();
        expect(
          workspace!.updateViewModel.status,
          equals(UpdateStatus.readyToRestart),
        );

        final applied = await tester.runAsync(
          workspace!.updateViewModel.restartToUpdate,
        );
        expect(applied, isTrue);
        expect(exitCode, equals(0));
        expect(relaunchedExe, equals(p.join(installDir.path, 'fterm')));
        expect(
          File(p.join(installDir.path, 'fterm')).readAsStringSync(),
          equals('NEW-FTERM'),
        );
        expect(
          File(p.join(installDir.path, 'bin', 'termui_cast'))
              .readAsStringSync(),
          equals('NEW-CASTER'),
        );
        expect(
          File(p.join(installDir.path, 'lib', 'libpty2_unix.so'))
              .readAsStringSync(),
          equals('NEW-PTY'),
        );
        expect(
          File(p.join(installDir.path, 'bin', 'termui_cast_server'))
              .readAsStringSync(),
          equals('NEW-SERVER'),
        );
        expect(
          File(p.join(installDir.path, 'web', 'index.html.gz'))
              .readAsStringSync(),
          equals('NEW-WEB'),
        );
        expect(
          File(p.join(installDir.path, 'web', 'old.gz')).existsSync(),
          isFalse,
        );

        // Verify startup cleanup removes *.fterm-bak in root, bin/, and lib/.
        await tester.runAsync(workspace!.updateViewModel.runStartupCleanup);
        expect(
          File(p.join(installDir.path, 'fterm.fterm-bak')).existsSync(),
          isFalse,
        );
        expect(
          File(p.join(installDir.path, 'bin', 'termui_cast.fterm-bak'))
              .existsSync(),
          isFalse,
        );
        expect(
          File(p.join(installDir.path, 'lib', 'libpty2_unix.so.fterm-bak'))
              .existsSync(),
          isFalse,
        );

        await tester.runAsync(() => workspace!.dispose());
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'on Windows only offers detected bin/termui_cast.exe and swaps it in-process before launching --internal-swap-update',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final root = Directory.systemTemp.createTempSync(
          'fterm_companion_win_',
        );
        addTearDown(() {
          if (root.existsSync()) root.deleteSync(recursive: true);
        });

        final installDir = Directory(p.join(root.path, 'fterm_win'))
          ..createSync();
        File(p.join(installDir.path, 'fterm.exe')).writeAsStringSync('OLD-EXE');
        Directory(p.join(installDir.path, 'data')).createSync();
        File(p.join(installDir.path, 'data', 'icudtl.dat'))
            .writeAsStringSync('OLD-ICU');
        Directory(p.join(installDir.path, 'bin')).createSync();
        File(p.join(installDir.path, 'bin', 'termui_cast.exe'))
            .writeAsStringSync('OLD-CASTER-EXE');
        File(p.join(installDir.path, 'bin', 'conpty.dll'))
            .writeAsStringSync('OLD-CONPTY');
        File(p.join(installDir.path, 'bin', 'OpenConsole.exe'))
            .writeAsStringSync('OLD-OPENCONSOLE');

        final layout = resolvePortableInstallLayout(
          resolvedExecutable: p.join(installDir.path, 'fterm.exe'),
          operatingSystem: 'windows',
          environment: const {},
          releaseMode: true,
        );
        expect(layout.capability, equals(SelfUpdateCapability.supported));

        final ftermZip = _buildZip({
          'fterm.exe': 'NEW-EXE',
          'flutter_windows.dll': 'NEW-FLUTTER-DLL',
          'data/icudtl.dat': 'NEW-ICU',
          kFtermManifestFileName: jsonEncode([
            '.fterm-files.json',
            'data',
            'flutter_windows.dll',
            'fterm.exe',
          ]),
        });
        final casterZip = _buildZip({
          'bin/termui_cast.exe': 'NEW-CASTER-EXE',
          'bin/conpty.dll': 'NEW-CONPTY',
          'bin/OpenConsole.exe': 'NEW-OPENCONSOLE',
          'bin/THIRD-PARTY-NOTICES.txt': 'NEW-NOTICES',
        });
        final serverZip = _buildZip({
          'bin/termui_cast_server.exe': 'NEW-SERVER-EXE',
          'web/index.html.gz': 'NEW-WEB',
        });

        final httpClient = _MapUpdateHttpClient(
          tag: 'fterm-v0.11.0',
          assets: {
            'fterm-windows-x64.zip': ftermZip,
            'termui_cast-windows-x64.zip': casterZip,
            'termui_cast_server-windows-x64.zip': serverZip,
          },
        );

        int? exitCode;
        List<String>? spawnedArgs;
        final service = IoUpdateService(
          currentVersion: FtermSemVer.parse('0.10.0'),
          repository: IoUpdateRepository(
            httpClient: httpClient,
            targetPlatform: DesktopTargetPlatform.windowsX64,
          ),
          layout: layout,
          freeDiskBytesProbe: (_) async => 1024 * 1024 * 1024,
          processRunner: (_, _) async => ProcessResult(1, 0, '', ''),
          detachedLauncher: (_, args, _) async => spawnedArgs = args,
          onExit: (code) => exitCode = code,
          environment: const {},
        );

        FtermWorkspaceController? workspace;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(),
            localHostDriver: _IdleDesktopLocalHostDriver(),
            settingsStorage: _MemorySettingsStorage(),
            updateService: service,
            isWebOverride: false,
            resizeDebounce: Duration.zero,
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await settleCastApp(tester);

        workspace!.openSettingsOverlay(initialSection: .updates);
        await tester.pump();
        await tester.runAsync(workspace!.updateViewModel.checkForUpdates);
        await tester.pump();

        expect(
          find.byKey(const ValueKey('settings-update-companion-termui_cast')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey('settings-update-companion-termui_cast_server'),
          ),
          findsNothing,
        );

        await tester.runAsync(
          workspace!.updateViewModel.downloadAvailableUpdate,
        );
        await tester.pump();
        final applied = await tester.runAsync(
          workspace!.updateViewModel.restartToUpdate,
        );
        expect(applied, isTrue);
        expect(exitCode, equals(0));
        expect(spawnedArgs, isNotNull);
        expect(WindowsSwapCliArgs.tryParse(spawnedArgs!), isNotNull);

        // Execute the detached Windows --internal-swap-update flow and verify it
        // swaps both fterm.exe and staged bin/termui_cast.exe atomically.
        int? swapExit;
        String? relaunchedWinExe;
        final handled = await tester.runAsync(
          () => maybeExecuteWindowsInternalSwap(
            spawnedArgs!,
            onExit: (code) => swapExit = code,
            waitForProcessExit: (_, _) => true,
            detachedLauncher: (exe, _, _) async => relaunchedWinExe = exe,
            retryAttempts: 1,
            retryDelay: Duration.zero,
            pinTempWorkingDirectory: false,
          ),
        );
        expect(handled, isTrue);
        expect(swapExit, equals(0));
        expect(relaunchedWinExe, equals(p.join(installDir.path, 'fterm.exe')));
        expect(
          File(p.join(installDir.path, 'fterm.exe')).readAsStringSync(),
          equals('NEW-EXE'),
        );
        expect(
          File(p.join(installDir.path, 'bin', 'termui_cast.exe'))
              .readAsStringSync(),
          equals('NEW-CASTER-EXE'),
        );
        expect(
          File(p.join(installDir.path, 'bin', 'conpty.dll')).readAsStringSync(),
          equals('NEW-CONPTY'),
        );
        expect(
          File(p.join(installDir.path, 'bin', 'termui_cast_server.exe'))
              .existsSync(),
          isFalse,
        );

        await tester.runAsync(() => workspace!.dispose());
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'offers Download buttons in Companion Binaries when termui_cast or termui_cast_server are missing and installs them in-place from current release',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final root = Directory.systemTemp.createTempSync(
          'fterm_companion_install_',
        );
        addTearDown(() {
          if (root.existsSync()) root.deleteSync(recursive: true);
        });

        final installDir = Directory(p.join(root.path, 'fterm_linux'))
          ..createSync();
        File(p.join(installDir.path, 'fterm')).writeAsStringSync('FTERM-0.10');
        Directory(p.join(installDir.path, 'data')).createSync();
        Directory(p.join(installDir.path, 'lib')).createSync();

        final layout = resolvePortableInstallLayout(
          resolvedExecutable: p.join(installDir.path, 'fterm'),
          operatingSystem: 'linux',
          environment: const {},
          releaseMode: true,
        );
        expect(layout.capability, equals(SelfUpdateCapability.supported));

        final casterArchive = _buildGzippedTar({
          'bin/termui_cast': 'INSTALLED-CASTER',
          'lib/libpty2_unix.so': 'INSTALLED-PTY',
        });
        final serverArchive = _buildGzippedTar({
          'bin/termui_cast_server': 'INSTALLED-SERVER',
          'web/index.html.gz': 'INSTALLED-WEB',
        });

        final httpClient = _MapUpdateHttpClient(
          tag: 'fterm-v0.10.0',
          assets: {
            'fterm-linux-x64.tar.gz': _buildGzippedTar({'fterm': 'FTERM-0.10'}),
            'termui_cast-linux-x64.tar.gz': casterArchive,
            'termui_cast_server-linux-x64.tar.gz': serverArchive,
          },
        );

        final service = IoUpdateService(
          currentVersion: FtermSemVer.parse('0.10.0'),
          repository: IoUpdateRepository(
            httpClient: httpClient,
            targetPlatform: DesktopTargetPlatform.linuxX64,
          ),
          layout: layout,
          freeDiskBytesProbe: (_) async => 1024 * 1024 * 1024,
          processRunner: (exe, args) async {
            if (exe.endsWith('tar')) {
              final archiveName = p.basename(args[1]);
              final destDir = args.last;
              if (archiveName.startsWith('termui_cast_server-')) {
                _writeFiles(destDir, {
                  'bin/termui_cast_server': 'INSTALLED-SERVER',
                  'web/index.html.gz': 'INSTALLED-WEB',
                });
              } else if (archiveName.startsWith('termui_cast-')) {
                _writeFiles(destDir, {
                  'bin/termui_cast': 'INSTALLED-CASTER',
                  'lib/libpty2_unix.so': 'INSTALLED-PTY',
                });
              }
            }
            return ProcessResult(1, 0, '', '');
          },
          environment: const {},
        );

        FtermWorkspaceController? workspace;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(),
            localHostDriver: _IdleDesktopLocalHostDriver(),
            settingsStorage: _MemorySettingsStorage(),
            updateService: service,
            isWebOverride: false,
            resizeDebounce: Duration.zero,
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await settleCastApp(tester);

        workspace!.openSettingsOverlay(initialSection: .updates);
        await tester.runAsync(
          workspace!.updateViewModel.refreshInstalledCompanions,
        );
        await tester.pump();

        // Both companions are missing initially -> Download buttons shown.
        expect(
          find.byKey(const ValueKey('settings-companion-install-termui_cast')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey('settings-companion-install-termui_cast_server'),
          ),
          findsOneWidget,
        );

        // Install termui_cast in-place from current release and verify UI updates.
        await tester.runAsync(
          () => workspace!.updateViewModel.installCompanion(
            CompanionBinary.caster,
          ),
        );
        await tester.pump();

        expect(
          workspace!.updateViewModel.companionError(CompanionBinary.caster),
          isNull,
        );
        expect(
          File(p.join(installDir.path, 'bin', 'termui_cast'))
              .readAsStringSync(),
          equals('INSTALLED-CASTER'),
        );
        expect(
          File(p.join(installDir.path, 'lib', 'libpty2_unix.so'))
              .readAsStringSync(),
          equals('INSTALLED-PTY'),
        );
        expect(
          find.byKey(const ValueKey('settings-companion-install-termui_cast')),
          findsNothing,
        );
        expect(
          find.byKey(
            const ValueKey('settings-companion-installed-termui_cast'),
          ),
          findsOneWidget,
        );

        // Install termui_cast_server in-place from current release and verify UI updates.
        await tester.runAsync(
          () => workspace!.updateViewModel.installCompanion(
            CompanionBinary.server,
          ),
        );
        await tester.pump();

        expect(
          workspace!.updateViewModel.companionError(CompanionBinary.server),
          isNull,
        );
        expect(
          File(p.join(installDir.path, 'bin', 'termui_cast_server'))
              .readAsStringSync(),
          equals('INSTALLED-SERVER'),
        );
        expect(
          File(p.join(installDir.path, 'web', 'index.html.gz'))
              .readAsStringSync(),
          equals('INSTALLED-WEB'),
        );
        expect(
          find.byKey(
            const ValueKey('settings-companion-install-termui_cast_server'),
          ),
          findsNothing,
        );
        expect(
          find.byKey(
            const ValueKey('settings-companion-installed-termui_cast_server'),
          ),
          findsOneWidget,
        );

        await tester.runAsync(() => workspace!.dispose());
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'supports opt-out checkboxes, staged companion summary, standalone progress bar without chrome rebuilds, error retry, and hides panel when non-portable',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final fake = _ControllableCompanionService(
          capability: SelfUpdateCapability.supported,
          installed: {CompanionBinary.caster, CompanionBinary.server},
        );

        FtermWorkspaceController? workspace;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(),
            localHostDriver: _IdleDesktopLocalHostDriver(),
            settingsStorage: _MemorySettingsStorage(),
            updateService: fake,
            isWebOverride: false,
            resizeDebounce: Duration.zero,
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await settleCastApp(tester);

        workspace!.openSettingsOverlay(initialSection: .updates);
        await tester.pump();
        await tester.runAsync(workspace!.updateViewModel.checkForUpdates);
        await tester.pump();

        // Both checkboxes start checked; tap server checkbox to opt out.
        expect(
          workspace!.updateViewModel.isCompanionSelected(
            CompanionBinary.caster,
          ),
          isTrue,
        );
        expect(
          workspace!.updateViewModel.isCompanionSelected(
            CompanionBinary.server,
          ),
          isTrue,
        );
        final serverCheckbox = find.byKey(
          const ValueKey('settings-update-companion-termui_cast_server'),
        );
        await tester.ensureVisible(serverCheckbox);
        await tester.pump();
        await tester.tap(serverCheckbox);
        await tester.pump();
        expect(
          workspace!.updateViewModel.isCompanionSelected(
            CompanionBinary.server,
          ),
          isFalse,
        );

        // Start download and verify only caster was requested.
        final downloadBtn = find.byKey(
          const ValueKey('settings-update-download'),
        );
        await tester.ensureVisible(downloadBtn);
        await tester.pump();
        await tester.tap(downloadBtn);
        await tester.pump();
        expect(fake.lastRequestedCompanions, equals({CompanionBinary.caster}));

        fake.completeStage();
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-update-staged-companions')),
          findsOneWidget,
        );
        expect(find.textContaining('Staged with fterm: termui_cast'), findsOne);

        // M1: installCompanion is a no-op while readyToRestart is active.
        await workspace!.updateViewModel.installCompanion(
          CompanionBinary.server,
        );
        expect(workspace!.updateViewModel.installingCompanion, isNull);

        await tester.runAsync(() => workspace!.dispose());
        await tester.pumpWidget(const SizedBox.shrink());

        // Standalone companion download: progress ticks do NOT rebuild chrome,
        // error displays Retry Download, and retry flips to Installed.
        final installFake = _ControllableCompanionService(
          capability: SelfUpdateCapability.supported,
          installed: const {},
          failFirstInstall: true,
        );
        FtermWorkspaceController? installWs;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(),
            localHostDriver: _IdleDesktopLocalHostDriver(),
            settingsStorage: _MemorySettingsStorage(),
            updateService: installFake,
            isWebOverride: false,
            resizeDebounce: Duration.zero,
            onWorkspaceCreated: (ws) => installWs = ws,
          ),
        );
        await settleCastApp(tester);
        installWs!.openSettingsOverlay(initialSection: .updates);
        await tester.pump();

        final casterDownloadBtn = find.byKey(
          const ValueKey('settings-companion-install-termui_cast'),
        );
        await tester.ensureVisible(casterDownloadBtn);
        await tester.pump();
        await tester.tap(casterDownloadBtn);
        await tester.pump();

        expect(
          find.byKey(const ValueKey('settings-companion-progress-termui_cast')),
          findsOneWidget,
        );
        // M2: checkForUpdates is blocked while a companion install is active.
        await installWs!.updateViewModel.checkForUpdates();
        expect(installWs!.updateViewModel.status, equals(UpdateStatus.idle));

        var chromeTicks = 0;
        void onChrome() => chromeTicks += 1;
        installWs!.chromeNotifier.addListener(onChrome);
        installFake.emitInstallProgress(512 * 1024, 1024 * 1024);
        await tester.pump();
        expect(chromeTicks, equals(0));
        expect(find.textContaining('0.5 / 1.0 MB'), findsOneWidget);
        installWs!.chromeNotifier.removeListener(onChrome);

        // Fail first attempt -> error message & Retry Download.
        installFake.completeInstall();
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-companion-error-termui_cast')),
          findsOneWidget,
        );
        expect(find.text('Retry Download'), findsOneWidget);

        // Retry succeeds -> Installed indicator shown.
        await tester.tap(casterDownloadBtn);
        await tester.pump();
        installFake.completeInstall();
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(
            const ValueKey('settings-companion-installed-termui_cast'),
          ),
          findsOneWidget,
        );

        await tester.runAsync(() => installWs!.dispose());
        await tester.pumpWidget(const SizedBox.shrink());

        // Non-portable capability hides Companion Binaries panel.
        final roFake = _ControllableCompanionService(
          capability: SelfUpdateCapability.readOnlyOrNonPortable,
          installed: const {},
        );
        FtermWorkspaceController? roWs;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(),
            localHostDriver: _IdleDesktopLocalHostDriver(),
            settingsStorage: _MemorySettingsStorage(),
            updateService: roFake,
            isWebOverride: false,
            resizeDebounce: Duration.zero,
            onWorkspaceCreated: (ws) => roWs = ws,
          ),
        );
        await settleCastApp(tester);
        roWs!.openSettingsOverlay(initialSection: .updates);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('settings-companions-section')),
          findsNothing,
        );
        await tester.runAsync(() => roWs!.dispose());
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    test('covers macOS companion staging (xattr) + rollback, Windows standalone install + rollback, ARM64 fallback, symlink rejection, SHA-256 mismatch, and Web stub', () async {
      final root = Directory.systemTemp.createTempSync('fterm_companion_edge_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      // 1. macOS: detects beside fterm.app, clears quarantine via xattr,
      // upgrades cleanly, and rolls back both fterm.app + companions on relaunch error.
      final macParent = Directory(p.join(root.path, 'MacApps'))..createSync();
      final macExe = p.join(
        macParent.path,
        'fterm.app',
        'Contents',
        'MacOS',
        'fterm',
      );
      Directory(p.dirname(macExe)).createSync(recursive: true);
      File(macExe).writeAsStringSync('OLD-MAC-APP');
      Directory(p.join(macParent.path, 'bin')).createSync();
      File(p.join(macParent.path, 'bin', 'termui_cast'))
          .writeAsStringSync('OLD-MAC-CASTER');
      Directory(p.join(macParent.path, 'lib')).createSync();
      File(p.join(macParent.path, 'lib', 'libpty2_unix.dylib'))
          .writeAsStringSync('OLD-MAC-DYLIB');

      final macLayout = resolvePortableInstallLayout(
        resolvedExecutable: macExe,
        operatingSystem: 'macos',
        environment: const {},
        releaseMode: true,
        posixUid: 501,
        stagingNonce: 'maccomp1',
      );
      expect(macLayout.capability, equals(SelfUpdateCapability.supported));

      final macAppTar = _buildGzippedTar({
        'fterm.app/Contents/MacOS/fterm': 'NEW-MAC-APP',
      });
      final macCasterTar = _buildGzippedTar({
        'bin/termui_cast': 'NEW-MAC-CASTER',
        'lib/libpty2_unix.dylib': 'NEW-MAC-DYLIB',
      });
      final macHttp = _MapUpdateHttpClient(
        tag: 'fterm-v0.11.0',
        assets: {
          'fterm-macos-arm64.tar.gz': macAppTar,
          'termui_cast-macos-arm64.tar.gz': macCasterTar,
        },
      );
      final xattrTargets = <String>[];
      var failMacRelaunch = true;
      final macSvc = IoUpdateService(
        currentVersion: FtermSemVer.parse('0.10.0'),
        repository: IoUpdateRepository(
          httpClient: macHttp,
          targetPlatform: DesktopTargetPlatform.macosArm64,
        ),
        layout: macLayout,
        freeDiskBytesProbe: (_) async => 1024 * 1024 * 1024,
        processRunner: (exe, args) async {
          if (exe == '/usr/bin/xattr') {
            xattrTargets.add(args.last);
          } else if (exe.endsWith('tar')) {
            final archiveName = p.basename(args[1]);
            final dest = args.last;
            if (archiveName.startsWith('fterm-')) {
              _writeFiles(dest, {
                'fterm.app/Contents/MacOS/fterm': 'NEW-MAC-APP',
              });
            } else {
              _writeFiles(dest, {
                'bin/termui_cast': 'NEW-MAC-CASTER',
                'lib/libpty2_unix.dylib': 'NEW-MAC-DYLIB',
              });
            }
          }
          return ProcessResult(1, 0, '', '');
        },
        detachedLauncher: (_, _, _) async {
          if (failMacRelaunch) {
            throw const ProcessException('/usr/bin/open', [], 'blocked');
          }
        },
        onExit: (_) {},
        environment: const {},
      );
      addTearDown(macSvc.dispose);

      final macCheck = await macSvc.checkForUpdates(includePrereleases: false);
      expect(macCheck.installedCompanions, equals({CompanionBinary.caster}));
      final macStaged = await macSvc.stageUpdate(
        macCheck.availableUpdate!,
        companions: {CompanionBinary.caster},
      );
      expect(
        xattrTargets,
        contains(endsWith(p.join('companions', 'termui_cast'))),
      );

      // Relaunch failure rolls back both fterm.app and bin/termui_cast!
      await expectLater(
        macSvc.applyStagedUpdateAndExit(macStaged, relaunch: true),
        throwsA(isA<UpdateException>()),
      );
      expect(File(macExe).readAsStringSync(), equals('OLD-MAC-APP'));
      expect(
        File(p.join(macParent.path, 'bin', 'termui_cast')).readAsStringSync(),
        equals('OLD-MAC-CASTER'),
      );

      // Retry with relaunch succeeding -> upgraded!
      failMacRelaunch = false;
      await macSvc.applyStagedUpdateAndExit(macStaged, relaunch: true);
      expect(File(macExe).readAsStringSync(), equals('NEW-MAC-APP'));
      expect(
        File(p.join(macParent.path, 'bin', 'termui_cast')).readAsStringSync(),
        equals('NEW-MAC-CASTER'),
      );
      expect(
        File(p.join(macParent.path, 'lib', 'libpty2_unix.dylib'))
            .readAsStringSync(),
        equals('NEW-MAC-DYLIB'),
      );

      // 2. Windows: standalone installCompanion from scratch + ARM64 fallback + spawn failure rollback.
      final winDir = Directory(p.join(root.path, 'WinFresh'))..createSync();
      File(p.join(winDir.path, 'fterm.exe')).writeAsStringSync('WIN-0.10');
      Directory(p.join(winDir.path, 'data')).createSync();
      File(p.join(winDir.path, 'data', 'icudtl.dat')).writeAsStringSync('ICU');

      final winLayout = resolvePortableInstallLayout(
        resolvedExecutable: p.join(winDir.path, 'fterm.exe'),
        operatingSystem: 'windows',
        environment: const {},
        releaseMode: true,
      );
      final winCasterZip = _buildZip({
        'bin/termui_cast.exe': 'WIN-CASTER-V10',
        'bin/conpty.dll': 'WIN-CONPTY-V10',
        'bin/OpenConsole.exe': 'WIN-OC-V10',
      });
      final winFtermZip = _buildZip({
        'fterm.exe': 'WIN-0.11',
        'flutter_windows.dll': 'DLL',
        'data/icudtl.dat': 'ICU',
      });
      final winHttp = _MapUpdateHttpClient(
        tag: 'fterm-v0.10.0',
        assets: {
          'fterm-windows-x64.zip': winFtermZip,
          'termui_cast-windows-x64.zip': winCasterZip,
        },
      );
      final winSvc = IoUpdateService(
        currentVersion: FtermSemVer.parse('0.10.0'),
        repository: IoUpdateRepository(
          httpClient: winHttp,
          targetPlatform: DesktopTargetPlatform.windowsArm64,
        ),
        layout: winLayout,
        freeDiskBytesProbe: (_) async => 1024 * 1024 * 1024,
        processRunner: (_, _) async => ProcessResult(1, 0, '', ''),
        detachedLauncher: (_, _, _) async =>
            throw const ProcessException('fterm.exe', [], 'spawn failed'),
        onExit: (_) {},
        environment: const {},
      );
      addTearDown(winSvc.dispose);

      // Standalone install on Windows ARM64 falls back to windows-x64 zip and creates bin/.
      await winSvc.installCompanion(CompanionBinary.caster);
      expect(
        File(p.join(winDir.path, 'bin', 'termui_cast.exe')).readAsStringSync(),
        equals('WIN-CASTER-V10'),
      );
      // Missing server asset in fterm-v0.10.0 fails loud.
      await expectLater(
        winSvc.installCompanion(CompanionBinary.server),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('termui_cast_server'),
          ),
        ),
      );

      // Windows post-exit swap relaunch failure rolls back BOTH fterm.exe and companions!
      final winCasterV11Zip = _buildZip({
        'bin/termui_cast.exe': 'WIN-CASTER-V11',
        'bin/conpty.dll': 'WIN-CONPTY-V11',
        'bin/OpenConsole.exe': 'WIN-OC-V11',
      });
      final winV11Http = _MapUpdateHttpClient(
        tag: 'fterm-v0.11.0',
        assets: {
          'fterm-windows-x64.zip': winFtermZip,
          'termui_cast-windows-x64.zip': winCasterV11Zip,
        },
      );
      List<String>? winRollbackArgs;
      final winRollbackSvc = IoUpdateService(
        currentVersion: FtermSemVer.parse('0.10.0'),
        repository: IoUpdateRepository(
          httpClient: winV11Http,
          targetPlatform: DesktopTargetPlatform.windowsX64,
        ),
        layout: winLayout,
        freeDiskBytesProbe: (_) async => 1024 * 1024 * 1024,
        processRunner: (_, _) async => ProcessResult(1, 0, '', ''),
        detachedLauncher: (_, args, _) async => winRollbackArgs = args,
        onExit: (_) {},
        environment: const {},
      );
      addTearDown(winRollbackSvc.dispose);

      final winV11Check = await winRollbackSvc.checkForUpdates(
        includePrereleases: false,
      );
      final winV11Staged = await winRollbackSvc.stageUpdate(
        winV11Check.availableUpdate!,
        companions: {CompanionBinary.caster},
      );
      // H1 regression: standalone installCompanion uses a separate staging dir
      // and must NOT wipe an already-staged fterm update directory!
      await winSvc.installCompanion(CompanionBinary.caster);
      expect(Directory(winV11Staged.stagedPayloadPath).existsSync(), isTrue);
      // Release winSvc's shared .fterm-instance.lock handle so Windows
      // per-handle LockFileEx permits winRollbackSvc to upgrade to exclusive.
      winSvc.dispose();

      await winRollbackSvc.applyStagedUpdateAndExit(
        winV11Staged,
        relaunch: true,
      );
      expect(winRollbackArgs, isNotNull);
      int? winRollbackExit;
      await maybeExecuteWindowsInternalSwap(
        winRollbackArgs!,
        onExit: (code) => winRollbackExit = code,
        waitForProcessExit: (_, _) => true,
        detachedLauncher: (_, _, _) async =>
            throw const ProcessException('fterm.exe', [], 'relaunch failed'),
        retryAttempts: 1,
        retryDelay: Duration.zero,
        pinTempWorkingDirectory: false,
      );
      expect(winRollbackExit, equals(1));
      expect(
        File(p.join(winDir.path, 'fterm.exe')).readAsStringSync(),
        equals('WIN-0.10'),
      );
      expect(
        File(p.join(winDir.path, 'bin', 'termui_cast.exe')).readAsStringSync(),
        equals('WIN-CASTER-V10'),
      );

      // 3. Symlinked bin/ or binary is ignored by detection and rejected by swapper.
      final symDir = Directory(p.join(root.path, 'SymLinux'))..createSync();
      File(p.join(symDir.path, 'fterm')).writeAsStringSync('FTERM');
      Directory(p.join(symDir.path, 'data')).createSync();
      Directory(p.join(symDir.path, 'lib')).createSync();
      final realBin = Directory(p.join(root.path, 'outside_bin'))..createSync();
      File(p.join(realBin.path, 'termui_cast')).writeAsStringSync('EXT');
      Link(p.join(symDir.path, 'bin')).createSync(realBin.path);

      final symLayout = resolvePortableInstallLayout(
        resolvedExecutable: p.join(symDir.path, 'fterm'),
        operatingSystem: 'linux',
        environment: const {},
        releaseMode: true,
      );
      final symSvc = IoUpdateService(
        currentVersion: FtermSemVer.parse('0.10.0'),
        repository: IoUpdateRepository(
          httpClient: _MapUpdateHttpClient(tag: 'fterm-v0.10.0', assets: {}),
          targetPlatform: DesktopTargetPlatform.linuxX64,
        ),
        layout: symLayout,
        environment: const {},
      );
      addTearDown(symSvc.dispose);
      expect(await symSvc.detectInstalledCompanions(), isEmpty);

      final stagedDummy = Directory(p.join(root.path, 'staged_sym'))
        ..createSync();
      _writeFiles(stagedDummy.path, {'bin/termui_cast': 'NEW'});
      expect(
        () => performPosixCompanionSwaps([
          StagedCompanionUpdate(
            binary: CompanionBinary.caster,
            stagedPayloadPath: stagedDummy.path,
            targetRootPath: symDir.path,
            swapEntries: const ['bin/termui_cast'],
          ),
        ]),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('symlinked companion path'),
          ),
        ),
      );

      // 4. Web stub returns empty companions and rejects installCompanion.
      final stub = web_stub.createUpdateService();
      expect(await stub.detectInstalledCompanions(), isEmpty);
      await expectLater(
        stub.installCompanion(CompanionBinary.caster),
        throwsA(isA<UpdateException>()),
      );

      // 5. Nested lib/ subdirectory collection + multi-companion rollback on Windows & Linux.
      final nestedStage = Directory(p.join(root.path, 'nested_caster'))
        ..createSync();
      _writeFiles(nestedStage.path, {
        'bin/termui_cast': 'BIN',
        'lib/sub/extra.so': 'EXTRA',
      });
      expect(
        collectCompanionSwapEntries(
          nestedStage.path,
          CompanionBinary.caster,
          isWindows: false,
        ),
        equals(['bin/termui_cast', 'lib/sub/extra.so']),
      );

      // Windows companion swap failure rolls back previously swapped companion.
      final winFailTarget = Directory(p.join(root.path, 'win_fail_target'))
        ..createSync();
      _writeFiles(winFailTarget.path, {'bin/termui_cast.exe': 'OLD-C'});
      final winStage1 = Directory(p.join(root.path, 'win_stage_1'))
        ..createSync();
      _writeFiles(winStage1.path, {'bin/termui_cast.exe': 'NEW-C'});
      final winStage2 = Directory(p.join(root.path, 'win_stage_2'))
        ..createSync();
      _writeFiles(winStage2.path, {'blocked/sub/termui_cast_server.exe': 'S'});
      File(p.join(winFailTarget.path, 'blocked')).writeAsStringSync('file');
      await expectLater(
        performWindowsCompanionSwaps(
          [
            StagedCompanionUpdate(
              binary: CompanionBinary.caster,
              stagedPayloadPath: winStage1.path,
              targetRootPath: winFailTarget.path,
              swapEntries: const ['bin/termui_cast.exe'],
            ),
            StagedCompanionUpdate(
              binary: CompanionBinary.server,
              stagedPayloadPath: winStage2.path,
              targetRootPath: winFailTarget.path,
              swapEntries: const ['blocked/sub/termui_cast_server.exe'],
            ),
          ],
          retryAttempts: 1,
          retryDelay: Duration.zero,
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('termui_cast_server'),
          ),
        ),
      );
      expect(
        File(p.join(winFailTarget.path, 'bin', 'termui_cast.exe'))
            .readAsStringSync(),
        equals('OLD-C'),
      );

      // Linux companion swap failure rolls back both companion and fterm bundle.
      final linFailTarget = Directory(p.join(root.path, 'lin_fail_target'))
        ..createSync();
      _writeFiles(linFailTarget.path, {
        'fterm': 'OLD-LIN',
        'data/icudtl.dat': 'OLD-ICU',
        'lib/libapp.so': 'OLD-SO',
        'blocked': 'file',
      });
      final linStage = Directory(p.join(root.path, 'lin_fail_stage'))
        ..createSync();
      _writeFiles(linStage.path, {
        'fterm': 'NEW-LIN',
        'data/icudtl.dat': 'NEW-ICU',
        'lib/libapp.so': 'NEW-SO',
      });
      final linCompStage = Directory(p.join(root.path, 'lin_comp_stage'))
        ..createSync();
      _writeFiles(linCompStage.path, {'blocked/sub': 'NEW-COMP'});
      await expectLater(
        performLinuxInProcessSwap(
          stagedDirPath: linStage.path,
          targetDirPath: linFailTarget.path,
          relaunch: false,
          companionSwaps: [
            StagedCompanionUpdate(
              binary: CompanionBinary.caster,
              stagedPayloadPath: linCompStage.path,
              targetRootPath: linFailTarget.path,
              swapEntries: const ['blocked/sub'],
            ),
          ],
        ),
        throwsA(isA<UpdateException>()),
      );
      expect(
        File(p.join(linFailTarget.path, 'fterm')).readAsStringSync(),
        equals('OLD-LIN'),
      );

      // Missing requested companion asset in stageUpdate throws UpdateException.
      await expectLater(
        macSvc.stageUpdate(
          macCheck.availableUpdate!,
          companions: {CompanionBinary.server},
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('termui_cast_server'),
          ),
        ),
      );

      // 404 release tag lookup throws UpdateException on fetchReleaseForTag.
      final missingTagRepo = IoUpdateRepository(
        httpClient: _NotFoundUpdateHttpClient(),
        targetPlatform: DesktopTargetPlatform.linuxX64,
      );
      await expectLater(
        missingTagRepo.fetchReleaseForTag(
          tagName: 'fterm-v9.9.9',
          version: FtermSemVer.parse('9.9.9'),
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('fterm-v9.9.9'),
          ),
        ),
      );

      // 6. H2/L1: Pre-flight symlink & path traversal checks prevent partial Windows companion swaps.
      final preflightTarget = Directory(p.join(root.path, 'win_preflight'))
        ..createSync();
      _writeFiles(preflightTarget.path, {'bin/termui_cast.exe': 'KEEP-OLD'});
      final outsideWeb = Directory(p.join(root.path, 'outside_web'))
        ..createSync();
      Link(p.join(preflightTarget.path, 'web')).createSync(outsideWeb.path);
      await expectLater(
        performWindowsCompanionSwaps(
          [
            StagedCompanionUpdate(
              binary: CompanionBinary.caster,
              stagedPayloadPath: winStage1.path,
              targetRootPath: preflightTarget.path,
              swapEntries: const ['bin/termui_cast.exe'],
            ),
            StagedCompanionUpdate(
              binary: CompanionBinary.server,
              stagedPayloadPath: winStage2.path,
              targetRootPath: preflightTarget.path,
              swapEntries: const ['web'],
            ),
          ],
          retryAttempts: 1,
          retryDelay: Duration.zero,
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('symlinked companion path'),
          ),
        ),
      );
      expect(
        File(p.join(preflightTarget.path, 'bin', 'termui_cast.exe'))
            .readAsStringSync(),
        equals('KEEP-OLD'),
      );
      expect(
        () => performPosixCompanionSwaps([
          StagedCompanionUpdate(
            binary: CompanionBinary.caster,
            stagedPayloadPath: winStage1.path,
            targetRootPath: preflightTarget.path,
            swapEntries: const ['../escape'],
          ),
        ]),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('Unsafe bundle path'),
          ),
        ),
      );

      // 7. L2: Startup cleanup removes nested *.fterm-bak files inside lib/sub/.
      final nestedCleanupDir = Directory(p.join(root.path, 'nested_cleanup'))
        ..createSync();
      _writeFiles(nestedCleanupDir.path, {
        'lib/sub/extra.so': 'LIVE',
        'lib/sub/extra.so.fterm-bak': 'STALE',
        'bin/nested/tool.fterm-new': 'STALE-NEW',
      });
      await cleanupStaleUpdateArtifacts(
        lockDirPath: nestedCleanupDir.path,
        cleanupParentDir: nestedCleanupDir.path,
      );
      expect(
        File(p.join(nestedCleanupDir.path, 'lib', 'sub', 'extra.so'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(p.join(nestedCleanupDir.path, 'lib', 'sub', 'extra.so.fterm-bak'))
            .existsSync(),
        isFalse,
      );
      expect(
        File(p.join(nestedCleanupDir.path, 'bin', 'nested', 'tool.fterm-new'))
            .existsSync(),
        isFalse,
      );

      // 8. L3: Tampered companion SHA-256 digest is rejected and cleans staging dir.
      final badShaDir = Directory(p.join(root.path, 'bad_sha_linux'))
        ..createSync();
      _writeFiles(badShaDir.path, {
        'fterm': 'OLD',
        'data/icudtl.dat': 'ICU',
        'lib/libapp.so': 'SO',
        'bin/termui_cast': 'OLD-C',
      });
      final badShaLayout = resolvePortableInstallLayout(
        resolvedExecutable: p.join(badShaDir.path, 'fterm'),
        operatingSystem: 'linux',
        environment: const {},
        releaseMode: true,
      );
      final badShaHttp = _MapUpdateHttpClient(
        tag: 'fterm-v0.10.0',
        assets: {'termui_cast-linux-x64.tar.gz': macCasterTar},
        digestOverrides: {'termui_cast-linux-x64.tar.gz': '0' * 64},
      );
      final badShaSvc = IoUpdateService(
        currentVersion: FtermSemVer.parse('0.10.0'),
        repository: IoUpdateRepository(
          httpClient: badShaHttp,
          targetPlatform: DesktopTargetPlatform.linuxX64,
        ),
        layout: badShaLayout,
        freeDiskBytesProbe: (_) async => 1024 * 1024 * 1024,
        processRunner: (_, _) async => ProcessResult(1, 0, '', ''),
        environment: const {},
      );
      addTearDown(badShaSvc.dispose);
      await expectLater(
        badShaSvc.installCompanion(CompanionBinary.caster),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('SHA-256 mismatch'),
          ),
        ),
      );
      expect(
        Directory('${badShaLayout.stagingDirPath}-companion').existsSync(),
        isFalse,
      );
      expect(
        File(p.join(badShaDir.path, 'bin', 'termui_cast')).readAsStringSync(),
        equals('OLD-C'),
      );

      // 9. Pass 2 H1/L1: incomplete staged companion aborts Windows swap cleanly
      // before mutating fterm.exe, and backslash swapEntries normalize consistently.
      final corruptWinRoot = Directory(p.join(root.path, 'corrupt_win'))
        ..createSync();
      final corruptTarget = Directory(p.join(corruptWinRoot.path, 'target'))
        ..createSync();
      _writeFiles(corruptTarget.path, {
        'fterm.exe': 'ORIGINAL-EXE',
        'data/icudtl.dat': 'ICU',
      });
      final corruptStaging = Directory(p.join(corruptWinRoot.path, '.u'))
        ..createSync();
      final corruptExtracted = Directory(
        p.join(corruptStaging.path, 'extracted'),
      )..createSync();
      _writeFiles(corruptExtracted.path, {
        'fterm.exe': 'NEW-EXE',
        'data/icudtl.dat': 'ICU',
      });
      // Create incomplete companions/termui_cast directory missing required binaries.
      Directory(p.join(corruptStaging.path, 'companions', 'termui_cast'))
          .createSync(recursive: true);
      int? corruptExit;
      await maybeExecuteWindowsInternalSwap(
        [
          kInternalSwapUpdateFlag,
          '--staged',
          corruptExtracted.path,
          '--target',
          corruptTarget.path,
        ],
        onExit: (code) => corruptExit = code,
        retryAttempts: 1,
        retryDelay: Duration.zero,
        pinTempWorkingDirectory: false,
      );
      expect(corruptExit, equals(1));
      expect(
        File(p.join(corruptTarget.path, 'fterm.exe')).readAsStringSync(),
        equals('ORIGINAL-EXE'),
      );

      // L1: backslash entry is normalized and swapped consistently.
      final normTarget = Directory(p.join(root.path, 'norm_target'))
        ..createSync();
      _writeFiles(normTarget.path, {'bin/termui_cast': 'OLD-NORM'});
      final normStage = Directory(p.join(root.path, 'norm_stage'))
        ..createSync();
      _writeFiles(normStage.path, {'bin/termui_cast': 'NEW-NORM'});
      performPosixCompanionSwaps([
        StagedCompanionUpdate(
          binary: CompanionBinary.caster,
          stagedPayloadPath: normStage.path,
          targetRootPath: normTarget.path,
          swapEntries: const [r'bin\termui_cast'],
        ),
      ]);
      expect(
        File(p.join(normTarget.path, 'bin', 'termui_cast')).readAsStringSync(),
        equals('NEW-NORM'),
      );
    });
  });
}

void _writeFiles(String rootDir, Map<String, String> files) {
  for (final MapEntry(:key, :value) in files.entries) {
    final target = p.joinAll([rootDir, ...key.split('/')]);
    Directory(p.dirname(target)).createSync(recursive: true);
    File(target).writeAsStringSync(value);
  }
}

Uint8List _buildZip(Map<String, String> entries) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in entries.entries) {
    final bytes = utf8.encode(value);
    archive.addFile(ArchiveFile(key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _buildGzippedTar(Map<String, String> entries) {
  final out = BytesBuilder(copy: false);
  for (final MapEntry(:key, :value) in entries.entries) {
    final payload = utf8.encode(value);
    final header = Uint8List(512);
    final nameBytes = utf8.encode(key);
    header.setRange(0, nameBytes.length, nameBytes);
    _writeAscii(header, 100, '0000755\x00');
    _writeAscii(header, 108, '0000000\x00');
    _writeAscii(header, 116, '0000000\x00');
    _writeAscii(
      header,
      124,
      '${payload.length.toRadixString(8).padLeft(11, '0')}\x00',
    );
    _writeAscii(header, 136, '00000000000\x00');
    for (var i = 148; i < 156; i++) {
      header[i] = 0x20;
    }
    header[156] = 0x30; // '0' regular file
    _writeAscii(header, 257, 'ustar\x00');
    _writeAscii(header, 263, '00');
    var sum = 0;
    for (final b in header) {
      sum += b;
    }
    _writeAscii(header, 148, '${sum.toRadixString(8).padLeft(6, '0')}\x00 ');
    out.add(header);
    out.add(payload);
    final rem = payload.length % 512;
    if (rem != 0) {
      out.add(Uint8List(512 - rem));
    }
  }
  out.add(Uint8List(1024));
  return Uint8List.fromList(gzip.encode(out.takeBytes()));
}

void _writeAscii(Uint8List buf, int offset, String value) {
  final bytes = ascii.encode(value);
  buf.setRange(offset, offset + bytes.length, bytes);
}

final class _MapUpdateHttpClient implements UpdateHttpClient {
  final String tag;
  final Map<String, Uint8List> assets;
  final Map<String, String> digestOverrides;

  _MapUpdateHttpClient({
    required this.tag,
    required this.assets,
    this.digestOverrides = const {},
  });

  @override
  Future<UpdateHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
  }) async {
    if (uri.path.contains('matching-refs')) {
      return UpdateHttpResponse(
        statusCode: HttpStatus.ok,
        body: jsonEncode([
          {'ref': 'refs/tags/$tag'},
        ]),
        etag: '"etag-1"',
      );
    }
    return UpdateHttpResponse(
      statusCode: HttpStatus.ok,
      body: jsonEncode({
        'tag_name': tag,
        'draft': false,
        'prerelease': false,
        'immutable': true,
        'html_url': 'https://github.com/jtmcdole/termui/releases/tag/$tag',
        'body': 'Release $tag with companion archives.',
        'assets': [
          for (final MapEntry(:key, :value) in assets.entries)
            {
              'name': key,
              'size': value.length,
              'digest':
                  'sha256:${digestOverrides[key] ?? sha256.convert(value)}',
              'browser_download_url':
                  'https://objects.githubusercontent.com/$tag/$key',
            },
        ],
      }),
    );
  }

  @override
  Future<void> downloadToFile({
    required Uri uri,
    required File destinationFile,
    required int expectedBytes,
    int maxBytes = kMaxArchiveDownloadBytes,
    void Function(DownloadProgress progress)? onProgress,
  }) async {
    final name = uri.pathSegments.last;
    final payload = assets[name];
    if (payload == null) {
      throw UpdateException('Unexpected download URL: $uri');
    }
    await destinationFile.writeAsBytes(payload, flush: true);
    onProgress?.call(
      DownloadProgress(
        receivedBytes: payload.length,
        totalBytes: expectedBytes,
      ),
    );
  }

  @override
  void close() {}
}

final class _NotFoundUpdateHttpClient implements UpdateHttpClient {
  @override
  Future<UpdateHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
  }) async =>
      const UpdateHttpResponse(statusCode: HttpStatus.notFound, body: '');

  @override
  Future<void> downloadToFile({
    required Uri uri,
    required File destinationFile,
    required int expectedBytes,
    int maxBytes = kMaxArchiveDownloadBytes,
    void Function(DownloadProgress progress)? onProgress,
  }) async {}

  @override
  void close() {}
}

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> _map = {};

  @override
  String? getItem(String key) => _map[key];

  @override
  void setItem(String key, String value) => _map[key] = value;
}

final class _ControllableCompanionService implements UpdateService {
  @override
  final FtermSemVer currentVersion = FtermSemVer.parse('0.10.0');

  @override
  final SelfUpdateCapability capability;

  final Set<CompanionBinary> _installed;
  bool failFirstInstall;
  Set<CompanionBinary> lastRequestedCompanions = const {};
  Completer<StagedUpdate>? _stageCompleter;
  Completer<void>? _installCompleter;
  void Function(DownloadProgress progress)? _installProgress;

  _ControllableCompanionService({
    required this.capability,
    required Set<CompanionBinary> installed,
    this.failFirstInstall = false,
  }) : _installed = {...installed};

  @override
  Future<Set<CompanionBinary>> detectInstalledCompanions() async => {
    ..._installed,
  };

  @override
  Future<UpdateCheckOutcome> checkForUpdates({
    required bool includePrereleases,
    String? lastEtag,
    List<String> cachedTags = const [],
  }) async => UpdateCheckOutcome(
    availableUpdate: AvailableUpdate(
      version: FtermSemVer.parse('0.11.0'),
      tagName: 'fterm-v0.11.0',
      htmlUrl: Uri.parse(
        'https://github.com/jtmcdole/termui/releases/tag/fterm-v0.11.0',
      ),
      asset: ReleaseAssetInfo(
        name: 'fterm-linux-x64.tar.gz',
        browserDownloadUrl: Uri.parse(
          'https://objects.githubusercontent.com/fterm.tar.gz',
        ),
        size: 1024 * 1024,
        sha256Hex: 'a' * 64,
      ),
      companionAssets: {
        CompanionBinary.caster: ReleaseAssetInfo(
          name: 'termui_cast-linux-x64.tar.gz',
          browserDownloadUrl: Uri.parse(
            'https://objects.githubusercontent.com/caster.tar.gz',
          ),
          size: 512 * 1024,
          sha256Hex: 'b' * 64,
        ),
        CompanionBinary.server: ReleaseAssetInfo(
          name: 'termui_cast_server-linux-x64.tar.gz',
          browserDownloadUrl: Uri.parse(
            'https://objects.githubusercontent.com/server.tar.gz',
          ),
          size: 2048 * 1024,
          sha256Hex: 'c' * 64,
        ),
      },
    ),
    tagEtag: '"etag-1"',
    cachedTags: const ['fterm-v0.11.0'],
    cacheTagState: true,
    installedCompanions: {..._installed},
  );

  @override
  Future<StagedUpdate> stageUpdate(
    AvailableUpdate update, {
    Set<CompanionBinary> companions = const {},
    void Function(DownloadProgress progress)? onProgress,
  }) {
    lastRequestedCompanions = {...companions};
    _stageCompleter = Completer<StagedUpdate>();
    return _stageCompleter!.future;
  }

  void completeStage() {
    _stageCompleter?.complete(
      StagedUpdate(
        update: AvailableUpdate(
          version: FtermSemVer.parse('0.11.0'),
          tagName: 'fterm-v0.11.0',
          htmlUrl: Uri.parse(
            'https://github.com/jtmcdole/termui/releases/tag/fterm-v0.11.0',
          ),
        ),
        stagingDirPath: '/tmp/.fterm-update',
        stagedPayloadPath: '/tmp/.fterm-update/extracted',
        portableRootPath: '/tmp/fterm',
        stagedCompanions: [
          for (final c in lastRequestedCompanions)
            StagedCompanionUpdate(
              binary: c,
              stagedPayloadPath: '/tmp/.fterm-update/companions/${c.id}',
              targetRootPath: '/tmp/fterm',
              swapEntries: ['bin/${c.id}'],
            ),
        ],
      ),
    );
  }

  @override
  Future<void> installCompanion(
    CompanionBinary binary, {
    void Function(DownloadProgress progress)? onProgress,
  }) {
    _installProgress = onProgress;
    _installCompleter = Completer<void>();
    return _installCompleter!.future.then((_) => _installed.add(binary));
  }

  void emitInstallProgress(int received, int total) {
    _installProgress?.call(
      DownloadProgress(receivedBytes: received, totalBytes: total),
    );
  }

  void completeInstall() {
    if (failFirstInstall) {
      failFirstInstall = false;
      _installCompleter?.completeError(
        const UpdateException('Simulated network drop'),
      );
      return;
    }
    _installCompleter?.complete();
  }

  @override
  bool hasSiblingInstances() => false;

  @override
  bool prepareExclusiveSwapLock() => true;

  @override
  void cancelExclusiveSwapLock() {}

  @override
  Future<void> applyStagedUpdateAndExit(
    StagedUpdate staged, {
    required bool relaunch,
    List<String> relaunchArgs = const [],
    Future<void> Function()? beforeExitTeardown,
  }) async {}

  @override
  Future<void> revealStagedInFinder(StagedUpdate staged) async {}

  @override
  Future<void> runStartupCleanup() async {}

  @override
  void dispose() {}
}

final class _IdleDesktopLocalHostDriver implements LocalHostDriver {
  final PtyRouter _router = PtyRouter();
  final List<_IdleLocalPaneHost> _hosts = [];
  int _counter = 0;

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    final session = _router.createSession(
      backend: _IdlePtyBackend(),
      initialCols: 80,
      initialRows: 24,
    );
    final port = session.openPort(initialCols: 80, initialRows: 24);
    final host = _IdleLocalPaneHost('local-${++_counter}', session, port);
    _hosts.add(host);
    return host;
  }

  @override
  Future<void> dispose() async {
    for (final h in _hosts) {
      await h.dispose();
    }
    await _router.dispose();
  }
}

final class _IdlePtyBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _out =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exit = Completer<int>();

  @override
  Stream<Uint8List> get output => _out.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exit.isCompleted) {
      _exit.complete(0);
    }
  }

  @override
  Future<void> dispose() async {
    kill();
    await _out.close();
  }
}

final class _IdleLocalPaneHost implements LocalPaneHost {
  @override
  final String id;

  final PtyRouterSession _session;
  @override
  final TerminalPort port;

  final StreamController<LocalShareSnapshot> _shareCtrl =
      StreamController<LocalShareSnapshot>.broadcast();
  bool _disposed = false;

  _IdleLocalPaneHost(this.id, this._session, this.port);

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
  }) async => const SessionId('live-1');

  @override
  Future<void> stopShare() async {}

  @override
  void setColorScheme(tui.TerminalBrightness brightness) {}

  @override
  bool isLiveRowWrapped(int row) => false;

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await port.dispose();
    await _session.dispose();
    await _shareCtrl.close();
  }
}
