import 'dart:io'
    show Directory, File, ProcessException, ProcessResult, ProcessStartMode;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/about/about_models.dart';
import 'package:fterm/src/about/about_service_stub.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/automation/window_channel_bridge.dart';
import 'package:fterm/src/feedback/diagnostic_log.dart';
import 'package:fterm/src/feedback/feedback_models.dart';
import 'package:fterm/src/feedback/feedback_platform_io.dart';
import 'package:fterm/src/feedback/feedback_screenshot.dart';
import 'package:fterm/src/feedback/feedback_screenshot_io.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fterm_app.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_feedback_overlay.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/update/update_service.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show
        CastClientRepository,
        WsClientTransport,
        clientDisconnectedEvent,
        clientMessageReceivedEvent;
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

import 'support/app_three_way_harness.dart';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String description,
  Duration timeout = const Duration(seconds: 5),
  Duration step = const Duration(milliseconds: 20),
}) async {
  final stopwatch = Stopwatch()..start();
  while (!condition()) {
    if (stopwatch.elapsed >= timeout) {
      fail('Timed out after $timeout waiting for $description');
    }
    await tester.runAsync(() => Future<void>.delayed(step));
    await tester.pump();
  }
}

Future<ui.Image> _createSyntheticPaneImage({
  int width = 200,
  int height = 120,
}) async {
  final recorder = ui.PictureRecorder();
  final rect = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  Canvas(
    recorder,
    rect,
  ).drawRect(rect, Paint()..color = const Color(0xFF102030));
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

Future<FtermWorkspaceController> _startFocusedWorkspace(
  WidgetTester tester, {
  required String casterTitle,
}) async {
  final harness = AppThreeWayWsHarness();
  await tester.runAsync(
    () => harness.startCaster(id: 's1', title: casterTitle),
  );
  addTearDown(() => tester.runAsync(harness.dispose));

  final ws = FtermWorkspaceController(
    launchConfig: CastLaunchConfig(token: harness.token),
    repository: CastClientRepository(
      transport: WsClientTransport(
        serverUri: CastLaunchConfig.defaultServerUri,
        token: harness.token,
        channelFactory: harness.openClientChannel,
      ),
    ),
    localHostDriver: createLocalHostDriver(),
    audioController: FtermAudioController(),
    storage: _MemorySettingsStorage(),
    updateService: createPlatformUpdateService(),
    aboutService: const WebAboutService(
      compileTimeMetadataOverride: FtermBuildMetadata(version: '0.10.3'),
    ),
    resizeDebounce: .zero,
  );
  addTearDown(() => tester.runAsync(ws.dispose));
  await tester.runAsync(() async {
    await ws.start();
    final sw = Stopwatch()..start();
    while (ws.focusedPane == null && sw.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  expect(ws.focusedPane, isNotNull);
  return ws;
}

Future<void> _mountFeedbackOverlay(
  WidgetTester tester, {
  required FtermWorkspaceController workspace,
  Key? overlayKey,
  bool isWeb = false,
  void Function(Uri)? onOpenUrl,
  Future<ui.Image?> Function()? onCaptureScreenshot,
  Future<String?> Function(String, Uint8List)? onSaveScreenshot,
  Future<bool> Function(String)? onRevealScreenshot,
  Future<bool> Function(Uint8List)? onCopyScreenshotImage,
  Future<void> Function(String)? onCopyToClipboard,
  String Function()? platformLabelResolver,
}) async {
  await tester.binding.setSurfaceSize(const Size(1280, 820));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final palette = FtermOverlayPalette.fromTerminalTheme(
    workspace.activeTerminalTheme,
  );
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 560,
            height: 620,
            child: FtermFeedbackOverlay(
              key: overlayKey,
              workspace: workspace,
              palette: palette,
              onOpenUrl: onOpenUrl ?? (_) {},
              isWeb: isWeb,
              onCaptureScreenshot: onCaptureScreenshot,
              onSaveScreenshot: onSaveScreenshot,
              onRevealScreenshot: onRevealScreenshot,
              onCopyScreenshotImage: onCopyScreenshotImage,
              onCopyToClipboard: onCopyToClipboard,
              platformLabelResolver: platformLabelResolver,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openScreenshotEditor(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('feedback-save-screenshot')));
  await tester.pump();
  await _pumpUntil(
    tester,
    () => find
        .byKey(const ValueKey('fterm-screenshot-editor'))
        .evaluate()
        .isNotEmpty,
    description: 'screenshot editor dialog',
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  _registerPlatformAndRevealTests();
  _registerClipboardUnitTests();
  _registerPayloadTests();
  _registerWorkspaceDiagnosticTests();
  _registerFeedbackOverlayWidgetTests();
  _registerScreenshotClipboardWidgetTests();
}

void _registerClipboardUnitTests() {
  test('copyPlatformFeedbackScreenshotToClipboard sends PNG over fterm/window channel and handles errors', () async {
    final calls = <({String method, Map<String, Object?> args})>[];
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);

    expect(
      await copyPlatformFeedbackScreenshotToClipboard(
        () async => png,
        channelInvoker: (method, args) async {
          calls.add((method: method, args: args));
          return true;
        },
      ),
      isTrue,
    );
    expect(calls.single.method, equals('copyPngToClipboard'));
    expect(calls.single.args, equals({'png': png}));

    // Channel returning false or null returns false cleanly.
    expect(
      await copyPlatformFeedbackScreenshotToClipboard(
        () async => png,
        channelInvoker: (_, _) async => false,
      ),
      isFalse,
    );
    expect(
      await copyPlatformFeedbackScreenshotToClipboard(
        () async => png,
        channelInvoker: (_, _) async => null,
      ),
      isFalse,
    );

    // Channel exceptions return false cleanly.
    expect(
      await copyPlatformFeedbackScreenshotToClipboard(
        () async => png,
        channelInvoker: (_, _) async =>
            throw const ProcessException('clip', []),
      ),
      isFalse,
    );

    // Null, empty, or throwing encoder short-circuits without calling channel.
    calls.clear();
    expect(
      await copyPlatformFeedbackScreenshotToClipboard(
        () async => null,
        channelInvoker: (method, args) async {
          calls.add((method: method, args: args));
          return true;
        },
      ),
      isFalse,
    );
    expect(
      await copyPlatformFeedbackScreenshotToClipboard(
        () async => Uint8List(0),
        channelInvoker: (method, args) async {
          calls.add((method: method, args: args));
          return true;
        },
      ),
      isFalse,
    );
    expect(
      await copyPlatformFeedbackScreenshotToClipboard(
        () async => throw const FormatException('encode failed'),
        channelInvoker: (method, args) async {
          calls.add((method: method, args: args));
          return true;
        },
      ),
      isFalse,
    );
    expect(calls, isEmpty);

    // Top-level dispatcher short-circuits safely on empty bytes and invokes
    // MethodChannelWindowBridge.defaultChannel for non-empty PNG payloads.
    expect(
      await copyFeedbackScreenshotToClipboard(() async => Uint8List(0)),
      isFalse,
    );
    final channelCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannelWindowBridge.defaultChannel, (
          call,
        ) async {
          channelCalls.add(call.method);
          return call.method == 'copyPngToClipboard';
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannelWindowBridge.defaultChannel,
            null,
          ),
    );
    expect(await copyFeedbackScreenshotToClipboard(() async => png), isTrue);
    expect(channelCalls, equals(['copyPngToClipboard']));
  });
}

void _registerPlatformAndRevealTests() {
  group('FtermDiagnosticLog, platform labels, and screenshot saver', () {
    test('FtermDiagnosticLog uses injected Clock, records allowlisted event codes, and enforces ring-buffer capacity', () {
      var tick = 0;
      final log = FtermDiagnosticLog(
        maxEntries: 3,
        clock: Clock(() => DateTime.utc(2026, 11, 19, 12, 0, tick++)),
      );
      addTearDown(log.dispose);

      log.record(.relayConnectFailed);
      log.record(.relayAuthFailed);
      log.record(.localShareFailed);
      log.record(.updateError);

      expect(log.length, equals(3));
      expect(
        [for (final e in log.entries) e.formatLine()],
        equals([
          '[12:00:01Z] relay_auth_failed',
          '[12:00:02Z] local_share_failed',
          '[12:00:03Z] update_error',
        ]),
      );
    });

    test('resolvePlatformFeedbackLabel emits OS family and numeric version without hostnames', () {
      expect(
        resolvePlatformFeedbackLabel(
          operatingSystem: 'macos',
          operatingSystemVersion: 'Version 15.4 (Build 24E248)',
        ),
        equals('macOS 15.4'),
      );
      expect(
        resolvePlatformFeedbackLabel(
          operatingSystem: 'windows',
          operatingSystemVersion: '"Windows 11 Pro" 10.0 (Build 22631)',
        ),
        equals('Windows 10.0'),
      );
      expect(
        resolvePlatformFeedbackLabel(
          operatingSystem: 'linux',
          operatingSystemVersion:
              '#1 SMP PREEMPT Debian 6.8.0 (builder@corp-host.internal)',
        ),
        equals('Linux 6.8.0'),
      );
      expect(
        resolvePlatformFeedbackLabel(
          operatingSystem: 'linux',
          operatingSystemVersion: '',
        ),
        equals('Linux'),
      );
      expect(
        resolvePlatformFeedbackLabel(
          operatingSystem: 'fuchsia',
          operatingSystemVersion: '',
        ),
        equals('Unknown OS'),
      );
    });

    test('savePlatformFeedbackScreenshot prefers ~/Downloads, falls back to temp, and rejects invalid names', () async {
      final sandbox = await Directory.systemTemp.createTemp(
        'fterm-feedback-shot-',
      );
      addTearDown(() async {
        if (sandbox.existsSync()) await sandbox.delete(recursive: true);
      });
      final homeDir = Directory(p.join(sandbox.path, 'home'))..createSync();
      final downloadsDir = Directory(p.join(homeDir.path, 'Downloads'))
        ..createSync();
      final tempDir = Directory(p.join(sandbox.path, 'tmp'))..createSync();
      final pngBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);

      final savedInDownloads = await savePlatformFeedbackScreenshot(
        'shot_1.png',
        pngBytes,
        environment: {'HOME': homeDir.path},
        tempDirectory: tempDir,
      );
      expect(savedInDownloads, equals(p.join(downloadsDir.path, 'shot_1.png')));
      expect(File(savedInDownloads!).readAsBytesSync(), equals(pngBytes));

      downloadsDir.deleteSync(recursive: true);
      final savedInTemp = await savePlatformFeedbackScreenshot(
        'nested/dir/shot_2.png',
        pngBytes,
        environment: {'HOME': homeDir.path},
        tempDirectory: tempDir,
      );
      expect(savedInTemp, equals(p.join(tempDir.path, 'shot_2.png')));
      expect(File(savedInTemp!).readAsBytesSync(), equals(pngBytes));

      expect(
        await savePlatformFeedbackScreenshot(
          '..',
          pngBytes,
          environment: {'HOME': homeDir.path},
          tempDirectory: tempDir,
        ),
        isNull,
      );
    });

    test('revealPlatformFeedbackScreenshot canonicalizes paths and dispatches native file managers across Windows, macOS, and Linux', () async {
      final channelCalls = <({String method, Map<String, Object?> args})>[];
      final startedCalls =
          <({String exe, List<String> args, ProcessStartMode mode})>[];
      final runCalls = <({String exe, List<String> args})>[];

      // 1. Windows uses fterm/window revealFile (SHOpenFolderAndSelectItems) first.
      expect(
        await revealPlatformFeedbackScreenshot(
          r'C:\Users\alice/Downloads/a,b 1.png',
          operatingSystem: 'windows',
          fileExists: (_) async => true,
          channelInvoker: (method, args) async {
            channelCalls.add((method: method, args: args));
            return true;
          },
          processStarter: (exe, args, {mode = .normal}) async {
            startedCalls.add((exe: exe, args: args, mode: mode));
            return Object();
          },
        ),
        isTrue,
      );
      expect(channelCalls.single.method, equals('revealFile'));
      expect(
        channelCalls.single.args['path'],
        equals(r'C:\Users\alice\Downloads\a,b 1.png'),
      );
      expect(startedCalls, isEmpty);

      // 2. Windows falls back to detached explorer.exe /select, when channel returns false or throws.
      expect(
        await revealPlatformFeedbackScreenshot(
          'shot.png',
          operatingSystem: 'windows',
          workingDirectory: r'C:\Users\alice\Downloads',
          fileExists: (_) async => true,
          channelInvoker: (_, _) async =>
              throw const ProcessException('win', []),
          processStarter: (exe, args, {mode = .normal}) async {
            startedCalls.add((exe: exe, args: args, mode: mode));
            return Object();
          },
        ),
        isTrue,
      );
      expect(startedCalls.single.exe, equals('explorer.exe'));
      expect(
        startedCalls.single.args,
        equals(['/select,', r'C:\Users\alice\Downloads\shot.png']),
      );
      expect(startedCalls.single.mode, equals(ProcessStartMode.detached));

      // Windows returns false if both channel and explorer.exe fail.
      expect(
        await revealPlatformFeedbackScreenshot(
          r'C:\Users\alice\shot.png',
          operatingSystem: 'windows',
          fileExists: (_) async => true,
          channelInvoker: (_, _) async => false,
          processStarter: (exe, args, {mode = .normal}) async =>
              throw const ProcessException('explorer.exe', []),
        ),
        isFalse,
      );

      // 3. macOS runs `open -R` on canonicalized path (preventing `-` flag injection).
      expect(
        await revealPlatformFeedbackScreenshot(
          '-shot.png',
          operatingSystem: 'macos',
          workingDirectory: '/Users/alice/Downloads',
          fileExists: (_) async => true,
          processRunner: (exe, args) async {
            runCalls.add((exe: exe, args: args));
            return ProcessResult(1, 0, '', '');
          },
        ),
        isTrue,
      );
      expect(runCalls.single.exe, equals('open'));
      expect(
        runCalls.single.args,
        equals(['-R', '/Users/alice/Downloads/-shot.png']),
      );

      // macOS returns false on non-zero exit or ProcessException.
      expect(
        await revealPlatformFeedbackScreenshot(
          '/Users/alice/shot.png',
          operatingSystem: 'macos',
          fileExists: (_) async => true,
          processRunner: (_, _) async => ProcessResult(1, 1, '', 'err'),
        ),
        isFalse,
      );
      expect(
        await revealPlatformFeedbackScreenshot(
          '/Users/alice/shot.png',
          operatingSystem: 'macos',
          fileExists: (_) async => true,
          processRunner: (_, _) async =>
              throw const ProcessException('open', []),
        ),
        isFalse,
      );

      // 4. Linux runs dbus-send with 2s reply timeout and canonical comma-escaped file:// URI.
      runCalls.clear();
      expect(
        await revealPlatformFeedbackScreenshot(
          'a,b.png',
          operatingSystem: 'linux',
          workingDirectory: '/home/alice/Downloads',
          fileExists: (_) async => true,
          processRunner: (exe, args) async {
            runCalls.add((exe: exe, args: args));
            return ProcessResult(1, 0, '', '');
          },
        ),
        isTrue,
      );
      expect(runCalls.single.exe, equals('dbus-send'));
      expect(runCalls.single.args, contains('--reply-timeout=2000'));
      expect(
        runCalls.single.args,
        contains('array:string:file:///home/alice/Downloads/a%2Cb.png'),
      );

      // Linux falls back to xdg-open on parent directory if dbus-send throws.
      runCalls.clear();
      expect(
        await revealPlatformFeedbackScreenshot(
          '/home/alice/Downloads/shot.png',
          operatingSystem: 'linux',
          fileExists: (_) async => true,
          processRunner: (exe, args) async {
            runCalls.add((exe: exe, args: args));
            if (exe == 'dbus-send') {
              throw const ProcessException('dbus-send', []);
            }
            return ProcessResult(1, 0, '', '');
          },
        ),
        isTrue,
      );
      expect([
        for (final call in runCalls) call.exe,
      ], equals(['dbus-send', 'xdg-open']));
      expect(runCalls.last.args, equals(['/home/alice/Downloads']));

      // Linux returns false when both dbus-send and xdg-open fail.
      expect(
        await revealPlatformFeedbackScreenshot(
          '/home/alice/Downloads/shot.png',
          operatingSystem: 'linux',
          fileExists: (_) async => true,
          processRunner: (exe, _) async => exe == 'dbus-send'
              ? ProcessResult(1, 1, '', '')
              : throw const ProcessException('xdg-open', []),
        ),
        isFalse,
      );

      // 5. Rejects empty path, missing file, unknown OS, and uninjected FLUTTER_TEST.
      expect(
        await revealPlatformFeedbackScreenshot(
          '   ',
          operatingSystem: 'macos',
          fileExists: (_) async => true,
          processRunner: (_, _) async => ProcessResult(1, 0, '', ''),
        ),
        isFalse,
      );
      expect(
        await revealPlatformFeedbackScreenshot(
          '/tmp/missing.png',
          operatingSystem: 'macos',
          fileExists: (_) async => false,
          processRunner: (_, _) async => ProcessResult(1, 0, '', ''),
        ),
        isFalse,
      );
      expect(
        await revealPlatformFeedbackScreenshot(
          '/tmp/shot.png',
          operatingSystem: 'fuchsia',
          fileExists: (_) async => true,
          processRunner: (_, _) async => ProcessResult(1, 0, '', ''),
        ),
        isFalse,
      );
      expect(
        await revealPlatformFeedbackScreenshot(
          '/tmp/shot.png',
          environment: {'FLUTTER_TEST': ''},
          fileExists: (_) async => true,
        ),
        isFalse,
      );
      expect(await revealFeedbackScreenshot('/tmp/shot.png'), isFalse);
    });
  });
}

void _registerPayloadTests() {
  group('buildGitHubIssuePayload budget, grapheme safety, and diagnostics', () {
    final env = FtermEnvironmentInfo(
      metadata: FtermBuildMetadata(
        version: '0.5.0',
        buildDateUtc: DateTime.utc(2026, 11, 19, 10, 30),
        flutterVersion: '3.41.0',
        flutterChannel: 'stable',
        dartVersion: '3.11.0',
      ),
      platformLabel: 'macOS 15.4',
    );
    const state = FtermWorkspaceDiagnosticSummary(
      tabCount: 2,
      paneCount: 3,
      focusedPaneKind: 'remote session (via relay)',
      usesRelay: true,
      activePtySize: '120x40',
      themeId: 'termui-dark',
      appearanceMode: 'dark',
      fontSize: 14.0,
      dockPosition: 'top',
      connectionState: 'authenticated',
      audioInitialized: false,
      isWeb: false,
      updateStatus: 'idle',
    );

    test('keeps default payload minimal and wraps opt-in state and event codes in <details> with zero URLs', () {
      final minimal = buildGitHubIssuePayload(
        draft: const FeedbackDraft(
          category: .bug,
          title: 'Wrapped URL click',
          details: 'Only first row highlights.',
        ),
        environment: env,
        workspaceState: state,
      );
      expect(minimal.bodyTruncated, isFalse);
      expect(
        '${minimal.uri}',
        startsWith('https://github.com/jtmcdole/termui/issues/new?'),
      );
      expect(
        minimal.uri.queryParameters['title'],
        equals('[fterm] Wrapped URL click'),
      );
      expect(minimal.uri.queryParameters['labels'], equals('bug'));
      expect(minimal.fullMarkdown, contains('- App: fterm v0.5.0'));
      expect(minimal.fullMarkdown, contains('- Client: macOS 15.4'));
      expect(minimal.fullMarkdown, isNot(contains('<details>')));

      final logs = [
        DiagnosticLogEntry(
          timestampUtc: DateTime.utc(2026, 11, 19, 11, 0, 5),
          kind: .localShareFailed,
        ),
      ];
      final rich = buildGitHubIssuePayload(
        draft: const FeedbackDraft(
          category: .feature,
          title: 'Add feedback button',
          details: 'Pre-fill version metadata.',
          includeWorkspaceState: true,
          includeDiagnosticLogs: true,
          savedScreenshotName: 'screenshot_123.png',
        ),
        environment: env,
        workspaceState: state,
        diagnosticLogs: logs,
      );
      expect(rich.uri.queryParameters['labels'], equals('enhancement'));
      expect(rich.fullMarkdown, contains('<details>'));
      expect(
        rich.fullMarkdown,
        contains('<summary>Diagnostics (opt-in)</summary>'),
      );
      expect(rich.fullMarkdown, contains('via relay (authenticated)'));
      expect(rich.fullMarkdown, contains('[11:00:05Z] local_share_failed'));
      expect(rich.fullMarkdown, contains('</details>'));
      expect(rich.fullMarkdown, contains('screenshot_123.png'));
      expect(rich.fullMarkdown, isNot(contains('ws://')));
      expect(rich.fullMarkdown, isNot(contains('wss://')));
      expect(rich.fullMarkdown, isNot(contains('http://')));
      expect(rich.fullMarkdown, isNot(contains('https://')));

      final general = buildGitHubIssuePayload(
        draft: const FeedbackDraft(category: .general),
        environment: env,
      );
      expect(general.uri.queryParameters.containsKey('labels'), isFalse);
    });

    test('caps long titles, drops diagnostics cleanly without unclosed fences, and never splits emoji surrogates', () {
      final manyLogs = [
        for (var i = 0; i < 35; i++)
          DiagnosticLogEntry(
            timestampUtc: DateTime.utc(2026, 11, 19, 11, 0, i),
            kind: .relayProtocolError,
          ),
      ];

      final truncated = buildGitHubIssuePayload(
        draft: const FeedbackDraft(
          category: .bug,
          title: 'Long log report',
          details: 'Some details here.',
          includeWorkspaceState: true,
          includeDiagnosticLogs: true,
        ),
        environment: env,
        workspaceState: state,
        diagnosticLogs: manyLogs,
        maxUrlLength: 900,
      );
      expect(truncated.bodyTruncated, isTrue);
      expect('${truncated.uri}'.length, lessThanOrEqualTo(900));
      final urlBody = truncated.uri.queryParameters['body']!;
      expect(urlBody, isNot(contains('<details>')));
      expect(urlBody, isNot(contains('```text')));
      expect(urlBody, contains('Full diagnostics copied to clipboard'));
      expect(
        truncated.fullMarkdown,
        contains('[11:00:34Z] relay_protocol_error'),
      );

      final emojiDraft = FeedbackDraft(
        category: .bug,
        title: '🚀' * 2500,
        details: List<String>.filled(40, '🔥🚀👨‍👩‍👧‍👦').join(' '),
      );
      for (final budget in [360, 420, 500, 780, 792, 1900]) {
        final payload = buildGitHubIssuePayload(
          draft: emojiDraft,
          environment: env,
          maxUrlLength: budget,
        );
        expect(payload.bodyTruncated, isTrue);
        expect(
          '${payload.uri}'.length,
          lessThanOrEqualTo(budget),
          reason: 'budget=$budget exceeded',
        );
        final body = payload.uri.queryParameters['body'] ?? '';
        expect(body.contains('\uFFFD'), isFalse, reason: 'budget=$budget');
      }
    });
  });
}

void _registerWorkspaceDiagnosticTests() {
  group('Workspace diagnostic events', () {
    test('FtermWorkspaceController records relayProtocolError, relayDisconnected, and remote buildDiagnosticSummary', () async {
      final harness = AppThreeWayWsHarness();
      await harness.startCaster(id: 's1', title: 'diag-shell');
      addTearDown(harness.dispose);

      final ws = FtermWorkspaceController(
        launchConfig: CastLaunchConfig(token: harness.token),
        repository: CastClientRepository(
          transport: WsClientTransport(
            serverUri: CastLaunchConfig.defaultServerUri,
            token: harness.token,
            channelFactory: harness.openClientChannel,
          ),
        ),
        localHostDriver: createLocalHostDriver(),
        audioController: FtermAudioController(),
        storage: _MemorySettingsStorage(),
        updateService: createPlatformUpdateService(),
        resizeDebounce: .zero,
      );
      addTearDown(ws.dispose);
      await ws.start();

      final sw = Stopwatch()..start();
      while (ws.focusedPane == null &&
          sw.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(ws.focusedPane, isNotNull);

      final summary = ws.buildDiagnosticSummary(isWeb: false);
      expect(summary.usesRelay, isTrue);
      expect(summary.focusedPaneKind, equals('remote session (via relay)'));
      expect(summary.activePtySize, isNotNull);

      clientMessageReceivedEvent.post(
        ws.repository.bus,
        const ErrorFrame(code: 'rate_limited', message: 'slow down'),
      );
      clientDisconnectedEvent.post(ws.repository.bus, true);

      final kinds = [for (final e in ws.diagnosticLog.entries) e.kind];
      expect(kinds, contains(DiagnosticEventKind.relayProtocolError));
      expect(kinds, contains(DiagnosticEventKind.relayDisconnected));
    });
  });
}

void _registerFeedbackOverlayWidgetTests() {
  group('FtermFeedbackOverlay widget & entry points', () {
    testWidgets(
      'FtermFeedbackOverlay previews <details>, copies report, opens GitHub, and warns if truncated clipboard copy fails',
      (tester) async {
        final launchedUris = <Uri>[];
        final copiedTexts = <String>[];
        var failClipboard = false;

        final ws = _createWorkspace(
          aboutService: WebAboutService(
            compileTimeMetadataOverride: FtermBuildMetadata(
              version: '0.5.0',
              buildDateUtc: DateTime.utc(2026, 11, 19, 9, 0),
              flutterVersion: '3.41.0',
              flutterChannel: 'stable',
              dartVersion: '3.11.0',
            ),
          ),
        );
        addTearDown(() => tester.runAsync(ws.dispose));
        ws.diagnosticLog.record(.relayConnectFailed);

        await _mountFeedbackOverlay(
          tester,
          workspace: ws,
          onOpenUrl: launchedUris.add,
          onCopyToClipboard: (text) async {
            if (failClipboard) throw StateError('clipboard denied');
            copiedTexts.add(text);
          },
          platformLabelResolver: () => 'macOS 15.4',
        );

        expect(find.textContaining('fterm v0.5.0'), findsOneWidget);
        expect(find.textContaining('macOS 15.4'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('feedback-title-field')),
          'Rainbow road wrap',
        );
        await tester.enterText(
          find.byKey(const ValueKey('feedback-details-field')),
          'Hard-wrapped gcloud URLs work now.',
        );
        await tester.tap(find.byKey(const ValueKey('feedback-include-state')));
        await tester.tap(find.byKey(const ValueKey('feedback-include-logs')));
        final togglePreview = find.byKey(
          const ValueKey('feedback-toggle-preview'),
        );
        await tester.ensureVisible(togglePreview);
        await tester.tap(togglePreview);
        await tester.pumpAndSettle();

        final previewBox = find.byKey(const ValueKey('feedback-preview-box'));
        expect(previewBox, findsOneWidget);
        expect(
          find.descendant(
            of: previewBox,
            matching: find.textContaining('<details>'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: previewBox,
            matching: find.textContaining('relay_connect_failed'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('feedback-copy-report')));
        await tester.pumpAndSettle();
        expect(copiedTexts, hasLength(1));
        expect(copiedTexts.single, contains('<details>'));

        await tester.tap(find.byKey(const ValueKey('feedback-open-github')));
        await tester.pumpAndSettle();
        expect(launchedUris, hasLength(1));
        expect(
          launchedUris.single.queryParameters['title'],
          equals('[fterm] Rainbow road wrap'),
        );
        expect(
          launchedUris.single.queryParameters['body'],
          contains('relay_connect_failed'),
        );

        failClipboard = true;
        await tester.enterText(
          find.byKey(const ValueKey('feedback-details-field')),
          'x' * 2200,
        );
        await tester.tap(find.byKey(const ValueKey('feedback-open-github')));
        await tester.pumpAndSettle();
        expect(find.textContaining('clipboard copy failed'), findsOneWidget);
      },
    );

    testWidgets(
      'Top chrome button and About link open Feedback overlay, Save Screenshot captures focused pane, and Esc dismisses',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 820));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final harness = AppThreeWayWsHarness();
        await tester.runAsync(
          () => harness.startCaster(id: 's1', title: 'feedback-shell'),
        );
        addTearDown(() => tester.runAsync(harness.dispose));

        final launchedUris = <Uri>[];
        FtermWorkspaceController? workspace;
        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(token: harness.token),
            channelFactory: harness.openClientChannel,
            settingsStorage: _MemorySettingsStorage(),
            onOpenUrl: launchedUris.add,
            resizeDebounce: .zero,
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await settleCastApp(tester);

        await tester.tap(find.byKey(const ValueKey('fterm-about-button')));
        await settleCastApp(tester, cycles: 2);
        await tester.tap(find.byKey(const ValueKey('about-send-feedback')));
        await settleCastApp(tester, cycles: 2);
        expect(workspace!.activeOverlay, equals(FtermOverlay.feedback));

        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await settleCastApp(tester, cycles: 2);
        expect(workspace!.activeOverlay, equals(FtermOverlay.none));

        await tester.tap(find.byKey(const ValueKey('fterm-feedback-button')));
        await settleCastApp(tester, cycles: 2);
        expect(workspace!.activeOverlay, equals(FtermOverlay.feedback));

        await _openScreenshotEditor(tester);
        final canvasRect = tester.getRect(
          find.byKey(const ValueKey('screenshot-editor-canvas')),
        );
        await tester.dragFrom(
          canvasRect.center - const Offset(60, 30),
          const Offset(120, 60),
        );
        await tester.pump();
        expect(find.textContaining('1 blackout'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('screenshot-editor-save')));
        await tester.pump();
        await _pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('feedback-reveal-screenshot'))
              .evaluate()
              .isNotEmpty,
          description: 'saved screenshot reveal link',
        );
        final revealLink = find.byKey(
          const ValueKey('feedback-reveal-screenshot'),
        );
        final savedPathText = tester.widget<Text>(
          find.descendant(of: revealLink, matching: find.byType(Text)),
        );
        final savedFile = File(savedPathText.data!);
        expect(savedFile.existsSync(), isTrue);
        addTearDown(() async {
          if (savedFile.existsSync()) await savedFile.delete();
        });
        expect(launchedUris, isEmpty);
      },
    );

    testWidgets(
      'Screenshot editor attaches basename only to Markdown, preserves edits on reopen, handles Cancel cleanly, and surfaces save/capture failures',
      (tester) async {
        final ws = await _startFocusedWorkspace(
          tester,
          casterTitle: 'shot-shell',
        );
        final launchedUris = <Uri>[];
        final savedPngSizes = <int>[];
        var captureCalls = 0;
        var shouldThrowOnCapture = false;
        var shouldThrowOnSave = false;

        Future<ui.Image?> captureImage() async {
          captureCalls++;
          if (shouldThrowOnCapture) throw StateError('capture failed');
          return _createSyntheticPaneImage();
        }

        await _mountFeedbackOverlay(
          tester,
          workspace: ws,
          onOpenUrl: launchedUris.add,
          onCaptureScreenshot: captureImage,
          onSaveScreenshot: (_, bytes) async {
            if (shouldThrowOnSave) throw StateError('disk full');
            savedPngSizes.add(bytes.length);
            return r'C:\Users\alice/screenshot_99.png';
          },
        );

        // 1. First-capture Cancel disposes cleanly without FlutterError and
        // resets uncommitted annotations so the next capture starts fresh.
        await _openScreenshotEditor(tester);
        final firstCanvas = tester.getRect(
          find.byKey(const ValueKey('screenshot-editor-canvas')),
        );
        await tester.dragFrom(
          firstCanvas.center - const Offset(50, 20),
          const Offset(100, 40),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('1 blackout'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('screenshot-editor-cancel')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 2. Fresh capture starts with zero stale annotations; failing save
        // surfaces save error (not capture error) and does not commit edits.
        shouldThrowOnSave = true;
        await _openScreenshotEditor(tester);
        expect(
          find.textContaining('No edits — raw pane capture'),
          findsOneWidget,
        );
        final canvasRect = tester.getRect(
          find.byKey(const ValueKey('screenshot-editor-canvas')),
        );
        await tester.dragFrom(
          canvasRect.center - const Offset(60, 30),
          const Offset(120, 60),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('screenshot-editor-save')));
        await _pumpUntil(
          tester,
          () => find
              .textContaining('Unable to save screenshot file')
              .evaluate()
              .isNotEmpty,
          description: 'save failure notice',
        );
        expect(
          find.byKey(const ValueKey('feedback-reveal-screenshot')),
          findsNothing,
        );
        expect(captureCalls, equals(2));

        // 3. Reopening after failed save triggers a fresh pane capture and commits on success.
        shouldThrowOnSave = false;
        await _openScreenshotEditor(tester);
        expect(captureCalls, equals(3));
        expect(
          find.textContaining('No edits — raw pane capture'),
          findsOneWidget,
        );
        await tester.dragFrom(
          canvasRect.center - const Offset(60, 30),
          const Offset(120, 60),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('screenshot-editor-save')));
        await _pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('feedback-reveal-screenshot'))
              .evaluate()
              .isNotEmpty,
          description: 'saved screenshot link',
        );
        await tester.pumpAndSettle();
        expect(savedPngSizes, hasLength(1));
        expect(savedPngSizes.single, greaterThan(0));
        expect(find.text('Edit Screenshot'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('feedback-open-github')));
        await tester.pumpAndSettle();
        expect(launchedUris, hasLength(1));
        final body = launchedUris.single.queryParameters['body']!;
        expect(body, contains('screenshot_99.png'));
        expect(body, isNot(contains('alice')));

        // 4. Reopening Edit Screenshot preserves committed annotations.
        await _openScreenshotEditor(tester);
        expect(find.textContaining('1 blackout'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('screenshot-editor-cancel')),
        );
        await tester.pumpAndSettle();

        // 5. Fresh overlay surfaces capture failure cleanly.
        shouldThrowOnCapture = true;
        await _mountFeedbackOverlay(
          tester,
          overlayKey: const ValueKey('failing-feedback-overlay'),
          workspace: ws,
          onOpenUrl: launchedUris.add,
          onCaptureScreenshot: captureImage,
        );
        await tester.tap(
          find.byKey(const ValueKey('feedback-save-screenshot')),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Unable to capture screenshot'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Saved screenshot exposes clickable file-manager reveal on desktop and static filename on Web',
      (tester) async {
        final ws = await _startFocusedWorkspace(
          tester,
          casterTitle: 'reveal-shell',
        );
        final revealedPaths = <String>[];
        var revealOutcome = 'ok';

        await _mountFeedbackOverlay(
          tester,
          workspace: ws,
          onCaptureScreenshot: () =>
              _createSyntheticPaneImage(width: 120, height: 80),
          onSaveScreenshot: (_, _) async =>
              r'C:\Users\alice\Downloads\fterm_shot.png',
          onRevealScreenshot: (path) async {
            revealedPaths.add(path);
            return switch (revealOutcome) {
              'throw' => throw StateError('explorer failed'),
              'false' => false,
              _ => true,
            };
          },
        );

        await _openScreenshotEditor(tester);
        await tester.tap(find.byKey(const ValueKey('screenshot-editor-save')));
        await _pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('feedback-reveal-screenshot'))
              .evaluate()
              .isNotEmpty,
          description: 'desktop reveal link',
        );

        final revealFinder = find.byKey(
          const ValueKey('feedback-reveal-screenshot'),
        );
        await tester.tap(revealFinder);
        await tester.pumpAndSettle();
        expect(
          revealedPaths,
          equals([r'C:\Users\alice\Downloads\fterm_shot.png']),
        );
        expect(
          find.textContaining('Opened screenshot location in file manager'),
          findsOneWidget,
        );

        // Reveal returning false or throwing surfaces error notice while keeping path clickable.
        revealOutcome = 'false';
        await tester.tap(revealFinder);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Unable to open file manager'),
          findsOneWidget,
        );

        revealOutcome = 'throw';
        await tester.tap(revealFinder);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Unable to open file manager'),
          findsOneWidget,
        );
        expect(revealFinder, findsOneWidget);

        // Web mode shows downloaded filename without clickable file-manager reveal.
        await _mountFeedbackOverlay(
          tester,
          overlayKey: const ValueKey('web-feedback-overlay'),
          workspace: ws,
          isWeb: true,
          onCaptureScreenshot: () =>
              _createSyntheticPaneImage(width: 120, height: 80),
          onSaveScreenshot: (_, _) async => 'fterm_web_shot.png',
        );
        await _openScreenshotEditor(tester);
        await tester.tap(find.byKey(const ValueKey('screenshot-editor-save')));
        await _pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('feedback-screenshot-bar'))
              .evaluate()
              .isNotEmpty,
          description: 'web screenshot bar',
        );
        expect(
          find.byKey(const ValueKey('feedback-reveal-screenshot')),
          findsNothing,
        );
        expect(find.text('fterm_web_shot.png'), findsOneWidget);
      },
    );
  });
}

void _registerScreenshotClipboardWidgetTests() {
  testWidgets(
    'Copy Image works from editor and overlay, clears stale saved path after re-edit, and surfaces failures',
    (tester) async {
      final ws = await _startFocusedWorkspace(
        tester,
        casterTitle: 'clip-shell',
      );
      final launchedUris = <Uri>[];
      final copiedPngLengths = <int>[];
      var copyOutcome = 'ok';

      await _mountFeedbackOverlay(
        tester,
        workspace: ws,
        onOpenUrl: launchedUris.add,
        onCaptureScreenshot: () =>
            _createSyntheticPaneImage(width: 120, height: 80),
        onSaveScreenshot: (_, _) async =>
            r'C:\Users\alice\Downloads\unredacted.png',
        onCopyScreenshotImage: (pngBytes) async {
          copiedPngLengths.add(pngBytes.length);
          return switch (copyOutcome) {
            'throw' => throw StateError('clipboard denied'),
            'false' => false,
            _ => true,
          };
        },
      );

      // 1. Copy Image directly from editor (without saving to disk).
      await _openScreenshotEditor(tester);
      await tester.tap(find.byKey(const ValueKey('screenshot-editor-copy')));
      await _pumpUntil(
        tester,
        () => copiedPngLengths.length == 1,
        description: 'initial image copy',
      );
      await tester.pumpAndSettle();
      expect(copiedPngLengths.single, greaterThan(0));
      expect(find.text('Edit Screenshot'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('feedback-copy-screenshot')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('feedback-reveal-screenshot')),
        findsNothing,
      );

      // 2. Save PNG -> clickable path link appears and Markdown references it.
      await _openScreenshotEditor(tester);
      await tester.tap(find.byKey(const ValueKey('screenshot-editor-save')));
      await _pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey('feedback-reveal-screenshot'))
            .evaluate()
            .isNotEmpty,
        description: 'saved unredacted path link',
      );
      await tester.pumpAndSettle();

      // 3. Clicking Copy Image on overlay copies same image and keeps saved path valid.
      await tester.tap(find.byKey(const ValueKey('feedback-copy-screenshot')));
      await _pumpUntil(
        tester,
        () => copiedPngLengths.length == 2,
        description: 'overlay image copy',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('feedback-reveal-screenshot')),
        findsOneWidget,
      );

      // 4. Re-edit to add a blackout and click Copy Image -> stale unredacted
      // path link AND Markdown reference must be cleared.
      await _openScreenshotEditor(tester);
      final canvasRect = tester.getRect(
        find.byKey(const ValueKey('screenshot-editor-canvas')),
      );
      await tester.dragFrom(
        canvasRect.center - const Offset(40, 20),
        const Offset(80, 40),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('screenshot-editor-copy')));
      await _pumpUntil(
        tester,
        () => copiedPngLengths.length == 3,
        description: 'redacted image copy',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('feedback-reveal-screenshot')),
        findsNothing,
      );
      expect(find.textContaining('1 blackout'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('feedback-open-github')));
      await tester.pumpAndSettle();
      expect(
        launchedUris.single.queryParameters['body'],
        isNot(contains('unredacted.png')),
      );

      // 5. Copy Image failure (false and exception) surfaces error notice cleanly.
      copyOutcome = 'false';
      await tester.tap(find.byKey(const ValueKey('feedback-copy-screenshot')));
      await _pumpUntil(
        tester,
        () => copiedPngLengths.length == 4,
        description: 'false copy outcome',
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Unable to copy screenshot image'),
        findsOneWidget,
      );

      copyOutcome = 'throw';
      await tester.tap(find.byKey(const ValueKey('feedback-copy-screenshot')));
      await _pumpUntil(
        tester,
        () => copiedPngLengths.length == 5,
        description: 'throwing copy outcome',
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Unable to copy screenshot image'),
        findsOneWidget,
      );

      // 6. Web mode keeps Copy Image button without file-manager reveal.
      await _mountFeedbackOverlay(
        tester,
        overlayKey: const ValueKey('web-copy-overlay'),
        workspace: ws,
        isWeb: true,
        onCaptureScreenshot: () =>
            _createSyntheticPaneImage(width: 120, height: 80),
        onSaveScreenshot: (_, _) async => 'fterm_web_shot.png',
        onCopyScreenshotImage: (_) async => true,
      );
      await _openScreenshotEditor(tester);
      await tester.tap(find.byKey(const ValueKey('screenshot-editor-save')));
      await _pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey('feedback-copy-screenshot'))
            .evaluate()
            .isNotEmpty,
        description: 'web copy image button',
      );
      expect(
        find.byKey(const ValueKey('feedback-reveal-screenshot')),
        findsNothing,
      );
    },
  );
}

FtermWorkspaceController _createWorkspace({
  required WebAboutService aboutService,
}) {
  final transport = WsClientTransport(
    serverUri: Uri.parse('ws://127.0.0.1:9/v1/client'),
  );
  return FtermWorkspaceController(
    launchConfig: CastLaunchConfig(),
    repository: CastClientRepository(transport: transport),
    localHostDriver: createLocalHostDriver(),
    audioController: FtermAudioController(),
    storage: _MemorySettingsStorage(),
    updateService: createPlatformUpdateService(),
    aboutService: aboutService,
    initialBrightness: .dark,
  );
}

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> _values = {};

  @override
  String? getItem(String key) => _values[key];

  @override
  void setItem(String key, String value) {
    _values[key] = value;
  }
}
