@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/desktop_launch_env_io.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/shader_profile_store_io.dart' as io_store;
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> _items = <String, String>{};

  @override
  String? getItem(String key) => _items[key];

  @override
  void setItem(String key, String value) {
    _items[key] = value;
  }
}

final class _ReArmingShaderProfileStore implements ShaderProfileStore {
  @override
  final String? shadersDirectoryPath;

  int watchCalls = 0;
  int ensureCalls = 0;
  bool failNextEnsure = false;
  final List<StreamController<ShaderDirectoryChange>> controllers =
      <StreamController<ShaderDirectoryChange>>[];

  _ReArmingShaderProfileStore({
    this.shadersDirectoryPath = '/tmp/fterm/shaders',
  });

  @override
  Future<void> ensureDirectory() async {
    ensureCalls++;
    if (failNextEnsure) {
      throw const ShaderAssetException('Simulated ensure failure');
    }
  }

  @override
  Future<List<String>> listShaderFiles() async => const <String>[];

  @override
  Future<String> loadShaderSource(String pathOrKey) =>
      Future<String>.error(const ShaderAssetException('Not found'));

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) =>
      Future<Uint8List>.error(const ShaderAssetException('Not found'));

  @override
  Future<void> saveShaderSource(String name, String glslSource) async {}

  @override
  Future<void> saveWallpaperBytes(String key, Uint8List bytes) async {}

  @override
  Stream<ShaderDirectoryChange> watchShaderDirectory() {
    watchCalls++;
    final ctrl = StreamController<ShaderDirectoryChange>.broadcast();
    controllers.add(ctrl);
    return ctrl.stream;
  }

  @override
  void dispose() {
    for (final ctrl in controllers) {
      unawaited(ctrl.close());
    }
  }
}

FtermWorkspaceController _createWorkspace({
  required ShaderProfileStore shaderProfileStore,
  Future<void> Function(String directoryPath)? openDirectoryHandler,
}) {
  final transport = WsClientTransport(
    serverUri: CastLaunchConfig.defaultServerUri,
    token: '',
  );
  final repository = CastClientRepository(transport: transport);
  return FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: false),
    repository: repository,
    localHostDriver: createLocalHostDriver(),
    audioController: FtermAudioController(),
    storage: _MemorySettingsStorage(),
    resizeDebounce: Duration.zero,
    shaderProfileStore: shaderProfileStore,
    themeUserStore: const NoopThemeUserStore(),
    openDirectoryHandler: openDirectoryHandler,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('IoShaderProfileStore.ensureDirectory', () {
    test(
      'creates missing directory, is idempotent, and rejects disposed',
      () async {
        final tempRoot = await Directory.systemTemp.createTemp(
          'fterm_ensure_shaders_',
        );
        addTearDown(() => tempRoot.delete(recursive: true));

        final shadersDir = Directory(
          p.join(tempRoot.path, 'nested', 'shaders'),
        );
        final store = io_store.IoShaderProfileStore(
          shadersDir,
          watchDirectory: (_) => const Stream.empty(),
        );

        expect(await shadersDir.exists(), isFalse);
        await store.ensureDirectory();
        expect(await shadersDir.exists(), isTrue);

        // Idempotent when already present.
        await store.ensureDirectory();
        expect(await shadersDir.exists(), isTrue);

        // Rejects after dispose.
        store.dispose();
        await expectLater(store.ensureDirectory(), throwsStateError);
      },
    );

    test(
      'aborts mid-flight ensureDirectory when disposed concurrently',
      () async {
        final tempRoot = await Directory.systemTemp.createTemp(
          'fterm_ensure_shaders_midflight_',
        );
        addTearDown(() => tempRoot.delete(recursive: true));

        final shadersDir = Directory(
          p.join(tempRoot.path, 'midflight_shaders'),
        );
        final store = io_store.IoShaderProfileStore(
          shadersDir,
          watchDirectory: (_) => const Stream.empty(),
        );

        final pending = store.ensureDirectory();
        store.dispose();
        await expectLater(pending, throwsStateError);
        expect(await shadersDir.exists(), isFalse);
      },
    );

    test('rejects non-directory path with ShaderAssetException', () async {
      final tempRoot = await Directory.systemTemp.createTemp(
        'fterm_ensure_shaders_file_',
      );
      addTearDown(() => tempRoot.delete(recursive: true));

      final blockingFile = File(p.join(tempRoot.path, 'shaders'));
      await blockingFile.writeAsString('not a directory');

      final store = io_store.IoShaderProfileStore(
        Directory(blockingFile.path),
        watchDirectory: (_) => const Stream.empty(),
      );
      addTearDown(store.dispose);

      await expectLater(
        store.ensureDirectory(),
        throwsA(isA<ShaderAssetException>()),
      );
    });

    test(
      'rejects symlinked shaders directory even with trailing separator',
      () async {
        final tempRoot = await Directory.systemTemp.createTemp(
          'fterm_ensure_shaders_link_',
        );
        addTearDown(() => tempRoot.delete(recursive: true));

        final targetDir = await Directory(p.join(tempRoot.path, 'real_target'))
            .create();
        final linkPath = p.join(tempRoot.path, 'shaders_link');
        try {
          await Link(linkPath).create(targetDir.path);
        } on FileSystemException {
          // Windows without Developer Mode / SeCreateSymbolicLinkPrivilege.
          return;
        }

        final store = io_store.IoShaderProfileStore(
          Directory('$linkPath${Platform.pathSeparator}'),
          watchDirectory: (_) => const Stream.empty(),
        );
        addTearDown(store.dispose);

        await expectLater(
          store.ensureDirectory(),
          throwsA(
            isA<ShaderAssetException>().having(
              (e) => e.message,
              'message',
              contains('symlinked'),
            ),
          ),
        );
      },
    );

    test('no-op platform store ensureDirectory completes cleanly', () async {
      final noopStore = io_store.createPlatformShaderProfileStore(
        environment: const {'FLUTTER_TEST': 'true'},
      );
      expect(noopStore.shadersDirectoryPath, isNull);
      await expectLater(noopStore.ensureDirectory(), completes);
    });
  });

  group('openShadersFolder', () {
    test(
      'creates missing shaders directory before invoking directory handler',
      () async {
        final tempRoot = await Directory.systemTemp.createTemp(
          'fterm_open_shaders_folder_',
        );
        addTearDown(() => tempRoot.delete(recursive: true));

        final shadersDir = Directory(p.join(tempRoot.path, 'shaders'));
        expect(await shadersDir.exists(), isFalse);

        final openedPaths = <String>[];
        final store = io_store.IoShaderProfileStore(
          shadersDir,
          watchDirectory: (_) => const Stream.empty(),
        );
        addTearDown(store.dispose);
        final ws = _createWorkspace(
          shaderProfileStore: store,
          openDirectoryHandler: (path) async => openedPaths.add(path),
        );
        addTearDown(ws.dispose);

        expect(await ws.openShadersFolder(), isTrue);
        expect(
          await shadersDir.exists(),
          isTrue,
          reason: 'openShadersFolder must create missing shaders directory',
        );
        expect(openedPaths, equals(<String>[shadersDir.path]));
        expect(ws.folderStatusNotice, isNull);
      },
    );

    test(
      'rejects non-directory shaders path without invoking directory handler',
      () async {
        final tempRoot = await Directory.systemTemp.createTemp(
          'fterm_open_shaders_blocked_',
        );
        addTearDown(() => tempRoot.delete(recursive: true));

        final blockingFile = File(p.join(tempRoot.path, 'not_a_dir'));
        await blockingFile.writeAsString('blocking file');

        final openedPaths = <String>[];
        final store = io_store.IoShaderProfileStore(
          Directory(blockingFile.path),
          watchDirectory: (_) => const Stream.empty(),
        );
        addTearDown(store.dispose);
        final ws = _createWorkspace(
          shaderProfileStore: store,
          openDirectoryHandler: (path) async => openedPaths.add(path),
        );
        addTearDown(ws.dispose);

        expect(await ws.openShadersFolder(), isFalse);
        expect(openedPaths, isEmpty);
        expect(ws.statusBanner, contains('Failed to open shaders folder'));
        expect(
          ws.folderStatusNotice,
          contains('Failed to open shaders folder'),
        );
        expect(ws.folderStatusNoticeIsError, isTrue);
      },
    );

    test(
      'guards concurrent re-entrancy and re-arms closed shader watcher',
      () async {
        final store = _ReArmingShaderProfileStore();
        addTearDown(store.dispose);

        final gate = Completer<void>();
        final openedPaths = <String>[];
        final ws = _createWorkspace(
          shaderProfileStore: store,
          openDirectoryHandler: (path) async {
            openedPaths.add(path);
            await gate.future;
          },
        );
        addTearDown(ws.dispose);

        expect(store.watchCalls, equals(1));
        // Simulate watcher stream closing after directory deletion.
        await store.controllers.single.close();

        final first = ws.openShadersFolder();
        // Second concurrent click is ignored while first is in flight.
        expect(await ws.openShadersFolder(), isFalse);
        gate.complete();
        expect(await first, isTrue);
        expect(openedPaths, hasLength(1));
        expect(store.ensureCalls, equals(1));
        expect(
          store.watchCalls,
          equals(2),
          reason: 'openShadersFolder must re-arm closed shader watcher',
        );
      },
    );

    test('copies path to clipboard on fallback, surfaces errors, and handles null/disposed', () async {
      final tempRoot = await Directory.systemTemp.createTemp(
        'fterm_open_shaders_clip_',
      );
      addTearDown(() => tempRoot.delete(recursive: true));

      final shadersDir = Directory(p.join(tempRoot.path, 'shaders'));
      var failClipboard = false;
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              if (failClipboard) {
                throw PlatformException(
                  code: 'clipboard_error',
                  message: 'denied',
                );
              }
              final args = call.arguments as Map<Object?, Object?>;
              copiedText = args['text'] as String?;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final store = io_store.IoShaderProfileStore(
        shadersDir,
        watchDirectory: (_) => const Stream.empty(),
      );
      addTearDown(store.dispose);
      final ws = _createWorkspace(shaderProfileStore: store);
      addTearDown(ws.dispose);

      // Happy-path clipboard fallback when openDesktopDirectory returns false under FLUTTER_TEST.
      expect(await ws.openShadersFolder(), isTrue);
      expect(await shadersDir.exists(), isTrue);
      expect(copiedText, equals(shadersDir.path));
      expect(
        ws.folderStatusNotice,
        equals('Shaders folder copied: ${shadersDir.path}'),
      );
      expect(ws.folderStatusNoticeIsError, isFalse);

      ws.dismissFolderStatusNotice();
      expect(ws.folderStatusNotice, isNull);

      // Clipboard failure surfaces error notice.
      failClipboard = true;
      expect(await ws.openShadersFolder(), isFalse);
      expect(
        ws.folderStatusNotice,
        contains('Failed to copy shaders folder path'),
      );
      expect(ws.folderStatusNoticeIsError, isTrue);

      // Disposed workspace returns false cleanly.
      await ws.dispose();
      expect(await ws.openShadersFolder(), isFalse);

      // Null path surfaces unavailable notice.
      final nullStore = _ReArmingShaderProfileStore(shadersDirectoryPath: null);
      addTearDown(nullStore.dispose);
      final nullWs = _createWorkspace(shaderProfileStore: nullStore);
      addTearDown(nullWs.dispose);
      expect(await nullWs.openShadersFolder(), isFalse);
      expect(
        nullWs.folderStatusNotice,
        equals('Shaders folder is unavailable on this platform.'),
      );
      expect(nullWs.folderStatusNoticeIsError, isTrue);
    });
  });

  group('openPlatformDirectory', () {
    test('enforces OS-specific FLUTTER_TEST isolation and rejects invalid or throwing paths', () async {
      final tempRoot = await Directory.systemTemp.createTemp(
        'fterm_open_dir_guard_',
      );
      addTearDown(() => tempRoot.delete(recursive: true));

      final missingPath = p.join(tempRoot.path, 'missing');
      final filePath = p.join(tempRoot.path, 'plain.txt');
      await File(filePath).writeAsString('hi');

      var invoked = false;
      Future<ProcessResult> failRunner(String exe, List<String> args) async {
        invoked = true;
        return ProcessResult(0, 0, '', '');
      }

      Future<Object> failStarter(
        String exe,
        List<String> args, {
        ProcessStartMode mode = .normal,
      }) async {
        invoked = true;
        return Object();
      }

      // Explicit FLUTTER_TEST environment blocks even with active hooks.
      expect(
        await openPlatformDirectory(
          tempRoot.path,
          operatingSystem: 'macos',
          environment: const {'FLUTTER_TEST': 'true'},
          directoryExists: (_) => true,
          processRunner: failRunner,
        ),
        isFalse,
      );
      // Empty environment WITHOUT active hook still respects Platform FLUTTER_TEST.
      expect(
        await openPlatformDirectory(
          tempRoot.path,
          operatingSystem: 'macos',
          environment: const {},
          directoryExists: (_) => true,
        ),
        isFalse,
      );
      // Asymmetric hooks (wrong hook for target OS) stay blocked under FLUTTER_TEST.
      expect(
        await openPlatformDirectory(
          tempRoot.path,
          operatingSystem: 'windows',
          directoryExists: (_) => true,
          processRunner: failRunner,
        ),
        isFalse,
      );
      expect(
        await openPlatformDirectory(
          tempRoot.path,
          operatingSystem: 'macos',
          directoryExists: (_) => true,
          processStarter: failStarter,
        ),
        isFalse,
      );
      expect(
        await openPlatformDirectory(
          tempRoot.path,
          operatingSystem: 'linux',
          environment: const {'DISPLAY': ':0'},
          directoryExists: (_) => true,
          processStarter: failStarter,
        ),
        isFalse,
      );
      // Blank, dot variants, NUL bytes, and Windows drive-relative paths rejected.
      for (final badPath in const <String>[
        '   ',
        '.',
        './',
        './.',
        '/tmp/bad\x00dir',
      ]) {
        expect(
          await openPlatformDirectory(
            badPath,
            operatingSystem: 'macos',
            environment: const {},
            directoryExists: (_) => true,
            processRunner: failRunner,
          ),
          isFalse,
          reason: 'macOS should reject "$badPath"',
        );
      }
      for (final badWinPath in const <String>[
        '.',
        './',
        r'.\',
        'C:',
        'C:shaders',
        r'D:foo\bar',
      ]) {
        expect(
          await openPlatformDirectory(
            badWinPath,
            operatingSystem: 'windows',
            environment: const {},
            directoryExists: (_) => true,
            processStarter: failStarter,
          ),
          isFalse,
          reason: 'Windows should reject "$badWinPath"',
        );
      }
      // Default directoryExists rejects missing path and regular file.
      expect(
        await openPlatformDirectory(
          missingPath,
          operatingSystem: Platform.operatingSystem,
          environment: const {'DISPLAY': ':0'},
          processRunner: failRunner,
          processStarter: failStarter,
        ),
        isFalse,
      );
      expect(
        await openPlatformDirectory(
          filePath,
          operatingSystem: Platform.operatingSystem,
          environment: const {'DISPLAY': ':0'},
          processRunner: failRunner,
          processStarter: failStarter,
        ),
        isFalse,
      );
      // Throwing directoryExists returns false instead of propagating.
      expect(
        await openPlatformDirectory(
          '/Users/alice/.config/fterm/shaders',
          operatingSystem: 'macos',
          environment: const {},
          directoryExists: (_) =>
              throw const FileSystemException('permission denied'),
          processRunner: failRunner,
        ),
        isFalse,
      );
      expect(invoked, isFalse);
    });

    test('macOS runs /usr/bin/open with ~/, normalized path, exit check, and timeout', () async {
      final calls = <({String exe, List<String> args})>[];
      final ok = await openPlatformDirectory(
        '~/.config/fterm/shaders/',
        operatingSystem: 'macos',
        environment: const {'HOME': '/Users/alice'},
        directoryExists: (path) => path == '/Users/alice/.config/fterm/shaders',
        processRunner: (exe, args) async {
          calls.add((exe: exe, args: args));
          return ProcessResult(0, 0, '', '');
        },
      );
      expect(ok, isTrue);
      expect(calls, hasLength(1));
      expect(calls.single.exe, equals('/usr/bin/open'));
      expect(
        calls.single.args,
        equals(const ['/Users/alice/.config/fterm/shaders']),
      );

      // Relative POSIX path is canonicalized against workingDirectory (e.g. Dock `/`).
      calls.clear();
      final relativeOk = await openPlatformDirectory(
        'Users/alice/.config/fterm/shaders',
        operatingSystem: 'macos',
        environment: const {},
        workingDirectory: '/',
        directoryExists: (path) => path == '/Users/alice/.config/fterm/shaders',
        processRunner: (exe, args) async {
          calls.add((exe: exe, args: args));
          return ProcessResult(0, 0, '', '');
        },
      );
      expect(relativeOk, isTrue);
      expect(
        calls.single.args,
        equals(const ['/Users/alice/.config/fterm/shaders']),
      );

      // Non-zero exit code returns false so callers fall back to clipboard.
      final nonZero = await openPlatformDirectory(
        '/Users/alice/.config/fterm/shaders',
        operatingSystem: 'macos',
        environment: const {},
        directoryExists: (_) => true,
        processRunner: (exe, args) async =>
            ProcessResult(0, 1, '', 'does not exist'),
      );
      expect(nonZero, isFalse);

      // ProcessException returns false.
      final threw = await openPlatformDirectory(
        '/Users/alice/.config/fterm/shaders',
        operatingSystem: 'macos',
        environment: const {},
        directoryExists: (_) => true,
        processRunner: (exe, args) =>
            throw const ProcessException('/usr/bin/open', <String>[]),
      );
      expect(threw, isFalse);

      // Hung /usr/bin/open times out cleanly and returns false.
      final stalled = Completer<ProcessResult>();
      final timedOut = await openPlatformDirectory(
        '/Users/alice/.config/fterm/shaders',
        operatingSystem: 'macos',
        environment: const {},
        directoryExists: (_) => true,
        macOsTimeout: const Duration(milliseconds: 20),
        processRunner: (exe, args) => stalled.future,
      );
      expect(timedOut, isFalse);
    });

    test('Windows launches detached explorer.exe with normalized paths and runtime fallback', () async {
      final calls =
          <({String exe, List<String> args, ProcessStartMode mode})>[];

      // Normalizes forward-slashed SystemRoot and forward-slashed target path.
      final ok = await openPlatformDirectory(
        'C:/Users/Alice Smith/AppData/Roaming/fterm/shaders/',
        operatingSystem: 'windows',
        environment: const {'SystemRoot': 'C:/Windows/'},
        directoryExists: (path) =>
            path == r'C:\Users\Alice Smith\AppData\Roaming\fterm\shaders',
        processStarter: (exe, args, {mode = .normal}) async {
          calls.add((exe: exe, args: args, mode: mode));
          return Object();
        },
      );
      expect(ok, isTrue);
      expect(calls, hasLength(1));
      expect(calls.single.exe, equals(r'C:\Windows\explorer.exe'));
      expect(
        calls.single.args,
        equals(const [r'C:\Users\Alice Smith\AppData\Roaming\fterm\shaders']),
      );
      expect(calls.single.mode, equals(ProcessStartMode.detached));

      // Resolves root-relative `\shaders` against workingDirectory drive.
      calls.clear();
      final rootRelOk = await openPlatformDirectory(
        r'\shaders',
        operatingSystem: 'windows',
        workingDirectory: r'D:\work\termui',
        environment: const {'windir': r'D:\WINNT'},
        directoryExists: (path) => path == r'D:\shaders',
        processStarter: (exe, args, {mode = .normal}) async {
          calls.add((exe: exe, args: args, mode: mode));
          return Object();
        },
      );
      expect(rootRelOk, isTrue);
      expect(calls.single.exe, equals(r'D:\WINNT\explorer.exe'));
      expect(calls.single.args, equals(const [r'D:\shaders']));

      // Retries bare explorer.exe when rooted %SystemRoot%\explorer.exe throws.
      calls.clear();
      final retriedOk = await openPlatformDirectory(
        r'C:\Users\alice\AppData\Roaming\fterm\shaders',
        operatingSystem: 'windows',
        environment: const {'SystemRoot': r'C:\MissingWin'},
        directoryExists: (_) => true,
        processStarter: (exe, args, {mode = .normal}) async {
          calls.add((exe: exe, args: args, mode: mode));
          if (exe != 'explorer.exe') {
            throw ProcessException(exe, args);
          }
          return Object();
        },
      );
      expect(retriedOk, isTrue);
      expect([
        for (final call in calls) call.exe,
      ], equals(const [r'C:\MissingWin\explorer.exe', 'explorer.exe']));

      // Returns false when both rooted and bare explorer.exe fail.
      final bothFailed = await openPlatformDirectory(
        r'C:\Users\alice\AppData\Roaming\fterm\shaders',
        operatingSystem: 'windows',
        environment: const {'SystemRoot': r'C:\Windows'},
        directoryExists: (_) => true,
        processStarter: (exe, args, {mode = .normal}) =>
            throw ProcessException(exe, args),
      );
      expect(bothFailed, isFalse);

      // Returns false when bare explorer.exe fails (no duplicate retry).
      calls.clear();
      final bareFailed = await openPlatformDirectory(
        r'C:\Users\alice\AppData\Roaming\fterm\shaders',
        operatingSystem: 'windows',
        environment: const {},
        directoryExists: (_) => true,
        processStarter: (exe, args, {mode = .normal}) {
          calls.add((exe: exe, args: args, mode: mode));
          throw ProcessException(exe, args);
        },
      );
      expect(bareFailed, isFalse);
      expect(calls, hasLength(1));
    });

    test('Linux gates on DISPLAY/WAYLAND_DISPLAY, tries dbus-send ShowFolders, then xdg-open', () async {
      final runCalls = <({String exe, List<String> args})>[];
      final startCalls =
          <({String exe, List<String> args, ProcessStartMode mode})>[];

      // Headless (unset or whitespace DISPLAY/WAYLAND_DISPLAY) returns false.
      final headless = await openPlatformDirectory(
        '/home/alice/.config/fterm/shaders',
        operatingSystem: 'linux',
        environment: const {'DISPLAY': '   '},
        directoryExists: (_) => true,
        processRunner: (exe, args) async {
          runCalls.add((exe: exe, args: args));
          return ProcessResult(0, 0, '', '');
        },
        processStarter: (exe, args, {mode = .normal}) async {
          startCalls.add((exe: exe, args: args, mode: mode));
          return Object();
        },
      );
      expect(headless, isFalse);
      expect(runCalls, isEmpty);
      expect(startCalls, isEmpty);

      // D-Bus FileManager1.ShowFolders succeeds (encoding commas as %2C) without xdg-open.
      final dbusOk = await openPlatformDirectory(
        '/home/alice/my,shaders/',
        operatingSystem: 'linux',
        environment: const {'DISPLAY': ':0'},
        directoryExists: (path) => path == '/home/alice/my,shaders',
        processRunner: (exe, args) async {
          runCalls.add((exe: exe, args: args));
          return ProcessResult(0, 0, '', '');
        },
        processStarter: (exe, args, {mode = .normal}) async {
          startCalls.add((exe: exe, args: args, mode: mode));
          return Object();
        },
      );
      expect(dbusOk, isTrue);
      expect(runCalls, hasLength(1));
      expect(runCalls.single.exe, equals('dbus-send'));
      expect(
        runCalls.single.args,
        contains('org.freedesktop.FileManager1.ShowFolders'),
      );
      expect(
        runCalls.single.args,
        contains('array:string:file:///home/alice/my%2Cshaders/'),
      );
      expect(startCalls, isEmpty);

      // Falls back to detached xdg-open when dbus-send throws or exits non-zero.
      runCalls.clear();
      final xdgOk = await openPlatformDirectory(
        '/home/alice/.config/fterm/shaders/',
        operatingSystem: 'linux',
        environment: const {'WAYLAND_DISPLAY': 'wayland-0'},
        directoryExists: (path) => path == '/home/alice/.config/fterm/shaders',
        processRunner: (exe, args) =>
            throw const ProcessException('dbus-send', <String>[]),
        processStarter: (exe, args, {mode = .normal}) async {
          startCalls.add((exe: exe, args: args, mode: mode));
          return Object();
        },
      );
      expect(xdgOk, isTrue);
      expect(startCalls, hasLength(1));
      expect(startCalls.single.exe, equals('xdg-open'));
      expect(
        startCalls.single.args,
        equals(const ['/home/alice/.config/fterm/shaders']),
      );
      expect(startCalls.single.mode, equals(ProcessStartMode.detached));

      // Returns false when both dbus-send and xdg-open fail.
      final bothFailed = await openPlatformDirectory(
        '/home/alice/.config/fterm/shaders',
        operatingSystem: 'linux',
        environment: const {'DISPLAY': ':0'},
        directoryExists: (_) => true,
        processRunner: (exe, args) async => ProcessResult(0, 1, '', 'err'),
        processStarter: (exe, args, {mode = .normal}) =>
            throw const ProcessException('xdg-open', <String>[]),
      );
      expect(bothFailed, isFalse);

      // Unsupported OS returns false.
      final unsupported = await openPlatformDirectory(
        '/tmp/shaders',
        operatingSystem: 'fuchsia',
        environment: const {},
        directoryExists: (_) => true,
        processRunner: (exe, args) async => ProcessResult(0, 0, '', ''),
        processStarter: (exe, args, {mode = .normal}) async => Object(),
      );
      expect(unsupported, isFalse);
    });
  });

  group('Folder status notice UI feedback', () {
    testWidgets(
      'renders folder feedback visibly in Settings footer, What\'s New, and shell toast',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null),
        );

        final store = _ReArmingShaderProfileStore(
          shadersDirectoryPath: '/tmp/fterm/shaders',
        );
        addTearDown(store.dispose);
        final ws = _createWorkspace(shaderProfileStore: store);

        await tester.pumpWidget(
          MaterialApp(
            home: FtermShellScaffold(
              workspace: ws,
              onOpenUrl: (_) {},
              isWebOverride: false,
            ),
          ),
        );
        await tester.pump();

        // 1. Command Palette / no overlay: shell toast displays clipboard fallback and dismisses.
        await tester.runAsync(ws.openShadersFolder);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('shell-folder-status-toast')),
          findsOneWidget,
        );
        expect(
          find.text('Shaders folder copied: /tmp/fterm/shaders'),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('shell-folder-status-dismiss')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('shell-folder-status-toast')),
          findsNothing,
        );

        // 2. Settings overlay: shows folder failure in footer without double-rendering shell toast.
        ws.openSettingsOverlay(initialSection: .shaders);
        await tester.pump();
        store.failNextEnsure = true;
        await tester.tap(
          find.byKey(const ValueKey('settings-open-shaders-folder')),
        );
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('shell-folder-status-toast')),
          findsNothing,
        );
        final footerText = tester.widget<Text>(
          find.byKey(const ValueKey('settings-status-feedback')),
        );
        expect(footerText.data, contains('Failed to open shaders folder'));

        // 3. What's New overlay: shows folder notice visibly above action buttons.
        ws.setOverlay(.whatsNew);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('whats-new-folder-status-notice')),
          findsOneWidget,
        );

        // Clean up timer/controller before test exits.
        await tester.runAsync(ws.dispose);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}
