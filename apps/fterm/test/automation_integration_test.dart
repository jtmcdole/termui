import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/automation/automation_models.dart';
import 'package:fterm/src/automation/automation_router.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fterm_app.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_shell_scaffold.dart'
    show resolveShellChromeBackground;
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver.dart';
import 'package:fterm/src/workspace/split_tree_model.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show CastWorkspaceSettings, DockPosition, ThemeAppearanceMode;
import 'package:termui_cast_protocol/termui_cast_protocol.dart'
    show IapTokenProvider, SessionId;
import 'package:termui_flutter/termui_flutter.dart' show ShaderBackendKind;
import 'package:termui_pty/termui_pty.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('Automation HTTP driver end-to-end integration', () {
    testWidgets(
      'routes all Base endpoints: state, bounds, UI polarity, shader opacity, '
      'shader editor 200/422/404, pointer, tabs select/close force',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final storage = _MemorySettingsStorage()
          ..setItem(
            ftermPreferencesStorageKey,
            const FtermPreferences(
              shaderBackendOverride: ShaderBackendKind.disabled,
            ).toJsonString(),
          );
        final windowBridge = _RecordingWindowBridge();
        final hostDriver = _FakeLocalHostDriver();
        final port = await _reserveFreeLoopbackPort(tester);
        FtermWorkspaceController? workspace;

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(
              automationDriverEnabled: true,
              automationPort: port,
            ),
            localHostDriver: hostDriver,
            channelFactory: _neverConnectChannelFactory,
            settingsStorage: storage,
            resizeDebounce: Duration.zero,
            automationWindowBridge: windowBridge,
            automationFrameSettle: () async {},
            themeCatalogLoader: () async =>
                File('assets/themes/curated_themes.json').readAsStringSync(),
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await _settleApp(tester);

        final ws = workspace!;
        expect(ws.automationDriver.isRunning, isTrue);
        expect(ws.automationDriver.allowPty, isFalse);
        final token = ws.automationDriver.password;
        expect(token, isNotEmpty);

        // 1. GET /v1/state (no fps key).
        final stateRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/state',
          token: token,
        );
        expect(stateRes.statusCode, equals(200));
        final stateResult = _resultMap(stateRes);
        expect(stateResult.containsKey('fps'), isFalse);
        expect(stateResult['theme'], equals(ws.activeTerminalTheme.id));
        expect(stateResult['overlay'], equals('none'));
        expect(stateResult['tabs'], isA<List<Object?>>());

        // 2. GET & POST /v1/window/bounds.
        final getBounds = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/window/bounds',
          token: token,
        );
        expect(getBounds.statusCode, equals(200));
        expect(_resultMap(getBounds)['supported'], isTrue);
        expect(_resultMap(getBounds)['cols'], equals(80));
        expect(_resultMap(getBounds)['rows'], equals(24));

        final postBounds = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/window/bounds',
          token: token,
          body: <String, Object?>{
            'x': 10,
            'y': 20,
            'width': 1280,
            'height': 720,
            'units': 'logical',
            'squareCorners': true,
            'alwaysOnTop': true,
            'focus': true,
          },
        );
        expect(postBounds.statusCode, equals(200));
        expect(windowBridge.requests, hasLength(1));
        expect(
          windowBridge.requests.single.units,
          equals(WindowBoundsUnits.logical),
        );
        expect(windowBridge.requests.single.squareCorners, isTrue);
        expect(_resultMap(postBounds)['alwaysOnTop'], isTrue);
        expect(_resultMap(postBounds)['squareCorners'], isTrue);

        final badBounds = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/window/bounds',
          token: token,
          body: <String, Object?>{'width': -5},
        );
        expect(badBounds.statusCode, equals(400));

        // 3. GET & POST /v1/ui with light/dark polarity switching + 400 unknown.
        final getUi = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/ui',
          token: token,
        );
        expect(getUi.statusCode, equals(200));
        expect(
          _resultMap(getUi)['availableThemes'],
          containsAll(<String>['termui_dark', 'solarized_light']),
        );

        final unknownTheme = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: <String, Object?>{'theme': 'nonexistent_theme'},
        );
        expect(unknownTheme.statusCode, equals(400));

        final switchLight = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: <String, Object?>{
            'theme': 'Solarized Light',
            'fontSize': 16,
            'perfHud': true,
            'overlay': 'about',
          },
        );
        expect(switchLight.statusCode, equals(200));
        final lightUi = _resultMap(switchLight);
        expect(lightUi['theme'], equals('solarized_light'));
        expect(lightUi['appearanceMode'], equals('light'));
        expect(lightUi['fontSize'], equals(16.0));
        expect(lightUi['perfHud'], isTrue);
        expect(lightUi['overlay'], equals('about'));
        expect(
          ws.activeTerminalTheme.brightness,
          equals(tui.TerminalBrightness.light),
        );

        final switchDark = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: <String, Object?>{
            'theme': 'catppuccin_mocha',
            'perfHud': false,
            'overlay': 'none',
          },
        );
        expect(switchDark.statusCode, equals(200));
        expect(
          _resultMap(switchDark)['theme'],
          equals('iterm2:catppuccin_mocha'),
        );
        expect(_resultMap(switchDark)['appearanceMode'], equals('dark'));
        expect(ws.activeOverlay, equals(FtermOverlay.none));

        final canonicalRoundTrip = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{'theme': 'iterm2:catppuccin_mocha'},
        );
        expect(canonicalRoundTrip.statusCode, equals(200));
        expect(
          _resultMap(canonicalRoundTrip)['theme'],
          equals('iterm2:catppuccin_mocha'),
        );

        // 4. GET & POST /v1/shader preserving explicit backgroundOpacity.
        final postShader = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/shader',
          token: token,
          body: <String, Object?>{
            'background': <String>['wallpaper_wave'],
            'foreground': <String>['crt_lottes'],
            'backgroundOpacity': 0.82,
          },
        );
        expect(postShader.statusCode, equals(200));
        final shaderRes = _resultMap(postShader);
        expect(shaderRes['background'], equals(<String>['wallpaper_wave']));
        expect(shaderRes['foreground'], equals(<String>['crt_lottes']));
        expect(shaderRes['backgroundOpacity'], closeTo(0.82, 1e-6));

        final clearShader = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/shader',
          token: token,
          body: <String, Object?>{'clear': true},
        );
        expect(clearShader.statusCode, equals(200));
        expect(_resultMap(clearShader)['background'], isEmpty);
        expect(_resultMap(clearShader)['foreground'], isEmpty);

        // 5. GET & POST /v1/shader/editor (404 closed, 400 preset, 200, 404 find, 422 error).
        final closedEditor = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/shader/editor',
          token: token,
        );
        expect(closedEditor.statusCode, equals(200));
        expect(_resultMap(closedEditor)['open'], isFalse);

        final editWhenClosed = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/shader/editor',
          token: token,
          body: <String, Object?>{'open': false, 'previewMode': 'bg'},
        );
        expect(editWhenClosed.statusCode, equals(404));

        final badPreset = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/shader/editor',
          token: token,
          body: <String, Object?>{'preset': 'totally_fake_preset'},
        );
        expect(badPreset.statusCode, equals(400));

        final openEditor = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/shader/editor',
          token: token,
          body: <String, Object?>{
            'preset': 'wallpaper_wave',
            'previewMode': 'bg',
            'composition': 'blend',
          },
        );
        expect(openEditor.statusCode, equals(200));
        final editorBody = _resultMap(openEditor);
        expect(editorBody['open'], isTrue);
        expect(editorBody['compiled'], isTrue);
        expect(editorBody['previewMode'], equals('bg'));
        expect(editorBody['composition'], equals('blend'));
        final editorPaneId = editorBody['paneId']! as String;

        final missingFind = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/shader/editor',
          token: token,
          body: <String, Object?>{
            'find': 'THIS_STRING_DOES_NOT_EXIST',
            'replace': 'foo',
          },
        );
        expect(missingFind.statusCode, equals(404));

        final validEdit = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/shader/editor',
          token: token,
          body: <String, Object?>{
            'find': 'void mainImage',
            'replace': '// edited\nvoid mainImage',
          },
        );
        expect(validEdit.statusCode, equals(200));
        expect(_resultMap(validEdit)['isDirty'], isTrue);

        final badGlsl = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/shader/editor',
          token: token,
          body: <String, Object?>{
            'source': 'broken glsl without entry point {{{',
            'awaitCompile': true,
          },
        );
        expect(badGlsl.statusCode, equals(422));
        final badGlslErr = badGlsl.body['error']! as Map<String, Object?>;
        final badGlslDetails = badGlslErr['details']! as Map<String, Object?>;
        expect(badGlslDetails['diagnostics'], isNotEmpty);

        // 6. POST /v1/input/pointer (Base scope, succeeds even with allowPty=false).
        await _settleApp(tester);
        final pointerRes = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/input/pointer',
          token: token,
          body: <String, Object?>{'x': 0.5, 'y': 0.25, 'pressed': true},
        );
        expect(pointerRes.statusCode, equals(200));
        expect(hostDriver.hosts.first.port.inputs, isEmpty);

        final pointerClear = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/input/pointer',
          token: token,
          body: <String, Object?>{'clear': true},
        );
        expect(pointerClear.statusCode, equals(200));

        // 7. Tabs select + close (force: false keeps dirty editor, force: true closes it).
        final tabsRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/tabs',
          token: token,
        );
        expect(tabsRes.statusCode, equals(200));
        expect(_resultMap(tabsRes)['tabs'], hasLength(2));

        final selectFirst = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/tabs/select',
          token: token,
          body: <String, Object?>{'index': 0},
        );
        expect(selectFirst.statusCode, equals(200));
        expect(_resultMap(selectFirst)['activeTabIndex'], equals(0));

        final softCloseDirty = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/tabs/close',
          token: token,
          body: <String, Object?>{'paneId': editorPaneId, 'force': false},
        );
        expect(softCloseDirty.statusCode, equals(200));
        expect(ws.shaderEditorPaneById(editorPaneId), isNotNull);

        final forceCloseDirty = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/tabs/close',
          token: token,
          body: <String, Object?>{'paneId': editorPaneId, 'force': true},
        );
        expect(forceCloseDirty.statusCode, equals(200));
        expect(ws.shaderEditorPaneById(editorPaneId), isNull);
        expect(ws.tabs, hasLength(1));

        await _disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'enforces PTY scope gating and executes spawn, pty/write, screen/find '
      'with wide glyphs, and input/mouse on PTY and ShaderEditorPane',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final storage = _MemorySettingsStorage()
          ..setItem(
            ftermPreferencesStorageKey,
            const FtermPreferences(
              shaderBackendOverride: ShaderBackendKind.disabled,
            ).toJsonString(),
          );
        final hostDriver = _FakeLocalHostDriver();
        final port = await _reserveFreeLoopbackPort(tester);
        FtermWorkspaceController? workspace;

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(
              automationDriverEnabled: true,
              automationPort: port,
            ),
            localHostDriver: hostDriver,
            channelFactory: _neverConnectChannelFactory,
            settingsStorage: storage,
            resizeDebounce: Duration.zero,
            automationWindowBridge: _RecordingWindowBridge(),
            automationFrameSettle: () async {},
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await _settleApp(tester);

        final ws = workspace!;
        final token = ws.automationDriver.password;

        // With allowPty == false, every PTY endpoint returns 403.
        for (final check in const <(String, String, Map<String, Object?>?)>[
          ('POST', '/v1/tabs/spawn', <String, Object?>{}),
          ('POST', '/v1/pty/write', <String, Object?>{'text': 'hi'}),
          ('GET', '/v1/screen', null),
          ('POST', '/v1/screen/find', <String, Object?>{'text': 'a'}),
          (
            'POST',
            '/v1/input/mouse',
            <String, Object?>{'action': 'click', 'col': 1, 'row': 1},
          ),
        ]) {
          final res = await _httpRequest(
            tester,
            method: check.$1,
            port: port,
            path: check.$2,
            token: token,
            body: check.$3,
          );
          expect(
            res.statusCode,
            equals(403),
            reason: '${check.$1} ${check.$2}',
          );
        }

        // Enable PTY scope live.
        ws.automationDriver.setAllowPty(true);
        ws.updatePreferences(
          ws.preferences.copyWith(
            shellExecutable: '/bin/custom-zsh',
            shellArguments: const <String>['--interactive'],
            loginShell: true,
          ),
        );

        // 1. Spawn tab with only cwd: preserves user shell defaults & renames tab.
        final spawnTab = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/tabs/spawn',
          token: token,
          body: <String, Object?>{'cwd': '/tmp/demo', 'title': 'Demo Shell'},
        );
        expect(spawnTab.statusCode, equals(200));
        final spawnedTabId = _resultMap(spawnTab)['tabId']! as String;
        final spawnedPaneId = _resultMap(spawnTab)['paneId']! as String;
        expect(ws.activeTab!.tabId, equals(spawnedTabId));
        expect(ws.activeTab!.pinnedTitle, equals('Demo Shell'));
        expect(
          hostDriver.openedConfigs.last.executable,
          equals('/bin/custom-zsh'),
        );
        expect(
          hostDriver.openedConfigs.last.arguments,
          equals(<String>['--interactive']),
        );
        expect(hostDriver.openedConfigs.last.loginShell, isTrue);
        expect(
          hostDriver.openedConfigs.last.workingDirectory,
          equals('/tmp/demo'),
        );

        // Horizontal and vertical splits.
        final splitHoriz = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/tabs/spawn',
          token: token,
          body: <String, Object?>{'split': 'horizontal'},
        );
        expect(splitHoriz.statusCode, equals(200));
        final splitPaneId = _resultMap(splitHoriz)['paneId']! as String;
        expect(ws.activeTab!.splitTree.paneIds, contains(splitPaneId));
        expect(
          (ws.activeTab!.splitTree.root as SplitNode).axis,
          equals(SplitAxis.horizontal),
        );

        // 2. POST /v1/pty/write (UTF-8 + base64 + invalid base64 + editor + exited).
        final activeHost = hostDriver.hosts.last;
        final writeText = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/pty/write',
          token: token,
          body: <String, Object?>{'text': 'echo hello\n'},
        );
        expect(writeText.statusCode, equals(200));
        expect(
          utf8.decode(activeHost.port.inputs.last),
          equals('echo hello\n'),
        );

        const rawEsc = '\x1b_Sa=set,p=crt_lottes\x1b\\';
        final writeB64 = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/pty/write',
          token: token,
          body: <String, Object?>{
            'base64': base64Encode(utf8.encode(rawEsc)),
            'paneId': spawnedPaneId,
          },
        );
        expect(writeB64.statusCode, equals(200));
        expect(
          utf8.decode(hostDriver.hosts[1].port.inputs.last),
          equals(rawEsc),
        );

        final badB64 = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/pty/write',
          token: token,
          body: <String, Object?>{'base64': '!!!not-base64!!!'},
        );
        expect(badB64.statusCode, equals(400));

        // 3. GET /v1/screen & POST /v1/screen/find with wide CJK glyphs.
        final targetHost = hostDriver.hosts[1];
        targetHost.port.writeRowCells(2, <String>[
          '漢',
          '',
          '字',
          '',
          ' ',
          'C',
          'l',
          'i',
          'c',
          'k',
          ' ',
          '星',
          '',
        ]);
        targetHost.port.emitFrame();

        final screenRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/screen?paneId=$spawnedPaneId',
          token: token,
        );
        expect(screenRes.statusCode, equals(200));
        final screenData = _resultMap(screenRes);
        expect(screenData['cols'], equals(80));
        expect(screenData['rows'], equals(24));
        expect(
          (screenData['lines']! as List<Object?>)[2],
          equals('漢字 Click 星'),
        );

        final findWide = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/screen/find',
          token: token,
          body: <String, Object?>{'text': 'Click 星', 'paneId': spawnedPaneId},
        );
        expect(findWide.statusCode, equals(200));
        final matches = _resultMap(findWide)['matches']! as List<Object?>;
        expect(matches, hasLength(1));
        final match = matches.single! as Map<String, Object?>;
        expect(match['row'], equals(2));
        expect(match['col'], equals(5));
        expect(
          match['endCol'],
          equals(13),
        ); // includes trailing empty continuation cell
        expect(match['x'], closeTo((5 + 13) / (2 * 80), 1e-6));
        expect(match['y'], closeTo(2.5 / 24, 1e-6));

        // 4. POST /v1/input/mouse on PTY pane (SGR mouse tracking on -> 1-based bytes).
        targetHost.port.modes = const TerminalPortModes(
          mouseTracking: true,
          sgrMouse: true,
        );
        targetHost.port.inputs.clear();
        final mouseClick = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/input/mouse',
          token: token,
          body: <String, Object?>{
            'action': 'click',
            'col': 5,
            'row': 2,
            'paneId': spawnedPaneId,
          },
        );
        expect(mouseClick.statusCode, equals(200));
        final clickWire = [
          for (final chunk in targetHost.port.inputs) utf8.decode(chunk),
        ].join();
        expect(clickWire, contains('\x1b[<0;6;3M'));
        expect(clickWire, contains('\x1b[<0;6;3m'));

        targetHost.port.inputs.clear();
        final mouseDrag = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/input/mouse',
          token: token,
          body: <String, Object?>{
            'action': 'drag',
            'col': 7,
            'row': 2,
            'paneId': spawnedPaneId,
          },
        );
        expect(mouseDrag.statusCode, equals(200));
        final dragWire = [
          for (final chunk in targetHost.port.inputs) utf8.decode(chunk),
        ].join();
        expect(dragWire, contains('\x1b[<32;8;3M'));

        targetHost.port.inputs.clear();
        final mouseScroll = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/input/mouse',
          token: token,
          body: <String, Object?>{
            'action': 'scroll',
            'col': 5,
            'row': 2,
            'deltaY': -1,
            'paneId': spawnedPaneId,
          },
        );
        expect(mouseScroll.statusCode, equals(200));
        final scrollWire = [
          for (final chunk in targetHost.port.inputs) utf8.decode(chunk),
        ].join();
        expect(scrollWire, contains('\x1b[<64;6;3M'));

        // Exited PTY returns 409 on pty/write and input/mouse.
        activeHost.port.completeExit(0);
        await _settleApp(tester);
        final exitedWrite = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/pty/write',
          token: token,
          body: <String, Object?>{'text': 'ls', 'paneId': splitPaneId},
        );
        expect(exitedWrite.statusCode, equals(409));

        // 5. ShaderEditorPane: pty/write returns 400; input/mouse succeeds (200).
        await tester.runAsync(() => ws.openShaderEditorTab());
        await _settleApp(tester);
        final editorId = ws.focusedEditorPane!.paneId;

        final writeEditor = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/pty/write',
          token: token,
          body: <String, Object?>{'text': 'nope', 'paneId': editorId},
        );
        expect(writeEditor.statusCode, equals(400));

        final mouseEditor = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/input/mouse',
          token: token,
          body: <String, Object?>{
            'action': 'click',
            'x': 0.3,
            'y': 0.4,
            'paneId': editorId,
          },
        );
        expect(mouseEditor.statusCode, equals(200));

        // 6. Empty-workspace split spawn succeeds.
        for (final tab in [...ws.tabs]) {
          await tester.runAsync(
            () => ws.closeTab(ws.tabs.indexOf(tab), force: true),
          );
        }
        expect(ws.tabs, isEmpty);
        final emptySplit = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/tabs/spawn',
          token: token,
          body: <String, Object?>{'split': 'vertical'},
        );
        expect(emptySplit.statusCode, equals(200));
        expect(_resultMap(emptySplit)['tabId'], isNotEmpty);
        expect(_resultMap(emptySplit)['paneId'], isNotEmpty);
        expect(ws.tabs, hasLength(1));

        await _disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'renders non-dismissable indicator in tab bar & hidden tab bar with '
      'accent/amber dot and navigates directly to Settings -> Automation',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final storage = _MemorySettingsStorage()
          ..setItem(
            ftermPreferencesStorageKey,
            const FtermPreferences(
              shaderBackendOverride: ShaderBackendKind.disabled,
            ).toJsonString(),
          );
        final hostDriver = _FakeLocalHostDriver();
        final port = await _reserveFreeLoopbackPort(tester);
        FtermWorkspaceController? workspace;

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(),
            localHostDriver: hostDriver,
            channelFactory: _neverConnectChannelFactory,
            settingsStorage: storage,
            resizeDebounce: Duration.zero,
            automationWindowBridge: _RecordingWindowBridge(),
            automationFrameSettle: () async {},
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await _settleApp(tester);

        final ws = workspace!;
        // Stopped by default -> neither indicator appears.
        expect(
          find.byKey(const ValueKey('fterm-automation-indicator')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('fterm-automation-corner-pill')),
          findsNothing,
        );

        // Start driver (Base only) -> tab bar indicator appears with accent dot.
        ws.automationDriver.setPort(port);
        await tester.runAsync(() => ws.automationDriver.setEnabled(true));
        await _settleApp(tester);

        expect(
          find.byKey(const ValueKey('fterm-automation-indicator')),
          findsOneWidget,
        );
        final theme = ws.activeTerminalTheme;
        final baseDotColor = _readContainerColor(
          tester,
          const ValueKey('fterm-automation-indicator-dot'),
        );
        expect(baseDotColor, equals(Color(theme.resolveAnsi256(4).argb)));

        // Enable PTY -> dot switches to amber (ANSI 3).
        ws.automationDriver.setAllowPty(true);
        await _settleApp(tester);
        final ptyDotColor = _readContainerColor(
          tester,
          const ValueKey('fterm-automation-indicator-dot'),
        );
        expect(ptyDotColor, equals(Color(theme.resolveAnsi256(3).argb)));

        // Mid-luminance theme: tab-bar indicator dot clamps against the chrome
        // bar background itself (`>= 3.0:1`), not a nonexistent pill background.
        final midTheme = tui.TerminalColorTheme(
          id: 'mid_luma_test',
          name: 'Mid Luma Test',
          brightness: .dark,
          foreground: const tui.Color(0xEE, 0xEE, 0xEE),
          background: const tui.Color(0x5E, 0x5E, 0x5E),
          cursorColor: const tui.Color(0xEE, 0xEE, 0xEE),
          cursorTextColor: const tui.Color(0x5E, 0x5E, 0x5E),
          selectionBackground: const tui.Color(0x70, 0x70, 0x70),
          ansi: <tui.Color>[
            for (var i = 0; i < 16; i++)
              i == 3
                  ? const tui.Color(0xDC, 0xC8, 0x32)
                  : const tui.Color(0xDC, 0xDC, 0xDC),
          ],
        );
        ws.previewTheme(midTheme);
        await _settleApp(tester);
        final midDotColor = _readContainerColor(
          tester,
          const ValueKey('fterm-automation-indicator-dot'),
        )!;
        final midChromeBg = resolveShellChromeBackground(midTheme);
        expect(
          tui.TerminalContrast.contrastRatio(
            tui.Color.argb(midDotColor.toARGB32()),
            tui.Color.argb(midChromeBg.toARGB32()),
          ),
          greaterThanOrEqualTo(3.0),
        );
        ws.rollbackThemePreview();
        await _settleApp(tester);

        // Clicking indicator opens Settings directly on the Automation tab.
        await tester.tap(
          find.byKey(const ValueKey('fterm-automation-indicator')),
        );
        await _settleApp(tester);
        expect(ws.activeOverlay, equals(FtermOverlay.settings));
        expect(
          find.byKey(const ValueKey('automation-enable-switch')),
          findsOneWidget,
        );

        // Switch to Interface while Settings stays open, then request Automation ->
        // switches immediately even though Settings was already mounted.
        await tester.tap(find.byKey(const ValueKey('settings-tab-interface')));
        await _settleApp(tester);
        expect(
          find.byKey(const ValueKey('automation-enable-switch')),
          findsNothing,
        );

        ws.openSettingsOverlay(initialSection: .automation);
        await _settleApp(tester);
        expect(
          find.byKey(const ValueKey('automation-enable-switch')),
          findsOneWidget,
        );

        // Dismiss Settings and hide the tab bar -> corner pill stays visible!
        ws.dismissOverlay();
        ws.setDockPosition(DockPosition.hidden);
        await _settleApp(tester);

        expect(
          find.byKey(const ValueKey('fterm-automation-indicator')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('fterm-automation-corner-pill')),
          findsOneWidget,
        );
        final pillDotColor = _readContainerColor(
          tester,
          const ValueKey('fterm-automation-corner-pill-dot'),
        );
        expect(pillDotColor, equals(Color(theme.resolveAnsi256(3).argb)));

        // Clicking the hidden-tab-bar corner pill opens Settings -> Automation.
        await tester.tap(
          find.byKey(const ValueKey('fterm-automation-corner-pill')),
        );
        await _settleApp(tester);
        expect(ws.activeOverlay, equals(FtermOverlay.settings));
        expect(
          find.byKey(const ValueKey('automation-enable-switch')),
          findsOneWidget,
        );

        await _disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'applies CLI startup flags including ephemeral FTERM_AUTOMATION_TOKEN',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final storage = _MemorySettingsStorage()
          ..setItem(
            ftermPreferencesStorageKey,
            const FtermPreferences(
              shaderBackendOverride: ShaderBackendKind.disabled,
            ).toJsonString(),
          );
        final hostDriver = _FakeLocalHostDriver();
        final port = await _reserveFreeLoopbackPort(tester);
        FtermWorkspaceController? workspace;

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(
              automationDriverEnabled: true,
              automationAllowPty: true,
              automationPort: port,
              automationTokenOverride: 'cli-ephemeral-secret',
            ),
            localHostDriver: hostDriver,
            channelFactory: _neverConnectChannelFactory,
            settingsStorage: storage,
            resizeDebounce: Duration.zero,
            automationWindowBridge: _RecordingWindowBridge(),
            automationFrameSettle: () async {},
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await _settleApp(tester);

        final ws = workspace!;
        expect(ws.automationDriver.isRunning, isTrue);
        expect(ws.automationDriver.allowPty, isTrue);
        expect(ws.automationDriver.hasEphemeralTokenOverride, isTrue);

        // Ephemeral token authenticates and unlocks PTY endpoints immediately.
        final screenRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/screen',
          token: 'cli-ephemeral-secret',
        );
        expect(screenRes.statusCode, equals(200));

        // Wrong token is rejected with 401.
        final badAuth = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/state',
          token: 'wrong-secret',
        );
        expect(badAuth.statusCode, equals(401));

        await _disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'Web mode hides Automation Settings tab and keeps storage/backend inert',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final storage = _MemorySettingsStorage()
          ..setItem(
            ftermPreferencesStorageKey,
            const FtermPreferences(
              shaderBackendOverride: ShaderBackendKind.disabled,
            ).toJsonString(),
          );
        FtermWorkspaceController? workspace;

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: false),
            isWebOverride: true,
            channelFactory: _neverConnectChannelFactory,
            settingsStorage: storage,
            resizeDebounce: Duration.zero,
            automationFrameSettle: () async {},
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await _settleApp(tester);

        final ws = workspace!;
        expect(ws.automationDriver.isSupported, isFalse);
        expect(ws.automationDriver.isRunning, isFalse);
        expect(storage.getItem(ftermAutomationConfigStorageKey), isNull);

        ws.openSettingsOverlay(initialSection: .automation);
        await _settleApp(tester);
        expect(
          find.byKey(const ValueKey('settings-tab-interface')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings-tab-keyboard')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings-tab-automation')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('automation-enable-switch')),
          findsNothing,
        );

        await _disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'routes /v1/themes, /v1/themes/<id>, and /v1/ui theme catalog updates',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final storage = _MemorySettingsStorage()
          ..setItem(
            ftermPreferencesStorageKey,
            const FtermPreferences(
              shaderBackendOverride: ShaderBackendKind.disabled,
            ).toJsonString(),
          );
        final windowBridge = _RecordingWindowBridge();
        final hostDriver = _FakeLocalHostDriver();
        final port = await _reserveFreeLoopbackPort(tester);
        FtermWorkspaceController? workspace;

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(
              automationDriverEnabled: true,
              automationPort: port,
            ),
            localHostDriver: hostDriver,
            channelFactory: _neverConnectChannelFactory,
            settingsStorage: storage,
            resizeDebounce: Duration.zero,
            automationWindowBridge: windowBridge,
            automationFrameSettle: () async {},
            themeCatalogLoader: () async =>
                File('assets/themes/curated_themes.json').readAsStringSync(),
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await _settleApp(tester);

        final ws = workspace!;
        final token = ws.automationDriver.password;

        // 1. GET /v1/themes returns active IDs and full catalog summaries.
        final listRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/themes',
          token: token,
        );
        expect(listRes.statusCode, equals(200));
        final listBody = _resultMap(listRes);
        expect(listBody['theme'], equals(ws.activeTerminalTheme.id));
        expect(listBody['appearanceMode'], equals('system'));
        expect(listBody['darkThemeId'], equals('termui_dark'));
        expect(listBody['lightThemeId'], equals('termui_light'));
        final summaries = (listBody['themes']! as List<Object?>)
            .cast<Map<String, Object?>>();
        final summaryIds = <String>{
          for (final item in summaries) item['id']! as String,
        };
        expect(
          summaryIds,
          containsAll(<String>[
            'termui_dark',
            'termui_light',
            'iterm2:tokyonight_storm',
            'iterm2:tokyonight_day',
            'iterm2:catppuccin_mocha',
          ]),
        );

        // Non-GET on /v1/themes -> 405.
        final postThemes = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/themes',
          token: token,
          body: const <String, Object?>{},
        );
        expect(postThemes.statusCode, equals(405));

        // 2. GET /v1/themes/<id>: URL-encoded ID, legacy alias, built-in without
        // selectionForeground.
        final stormRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/themes/iterm2%3Atokyonight_storm',
          token: token,
        );
        expect(stormRes.statusCode, equals(200));
        final storm = _resultMap(stormRes);
        expect(storm['id'], equals('iterm2:tokyonight_storm'));
        expect(storm['name'], equals('TokyoNight Storm'));
        expect(storm['brightness'], equals('dark'));
        expect(storm['source'], equals('bundled'));
        expect(storm['pairedThemeId'], equals('iterm2:tokyonight_day'));
        expect(storm['visualGroup'], equals('cool_blue'));
        expect(storm['license'], equals('Apache-2.0'));
        expect(
          storm['sourceUrl'],
          equals('https://github.com/folke/tokyonight.nvim'),
        );
        final stormColors = storm['colors']! as Map<String, Object?>;
        expect(stormColors['foreground'], equals('#C0CAF5'));
        expect(stormColors['background'], equals('#24283B'));
        expect(stormColors['selectionForeground'], equals('#C0CAF5'));
        expect(stormColors['ansi']! as List<Object?>, hasLength(16));

        final aliasRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/themes/catppuccin_mocha',
          token: token,
        );
        expect(aliasRes.statusCode, equals(200));
        expect(_resultMap(aliasRes)['id'], equals('iterm2:catppuccin_mocha'));

        final builtInRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/themes/termui_dark',
          token: token,
        );
        expect(builtInRes.statusCode, equals(200));
        final builtInColors =
            _resultMap(builtInRes)['colors']! as Map<String, Object?>;
        expect(builtInColors.containsKey('selectionForeground'), isFalse);
        expect(builtInColors['ansi']! as List<Object?>, hasLength(16));

        // 3. Malformed percent-encoding, method enforcement, and 404 edge cases.
        final invalidUtf8Res = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/themes/%FF',
          token: token,
        );
        expect(invalidUtf8Res.statusCode, equals(400));

        final directRouter = AutomationRouter(
          workspace: ws,
          windowBridge: windowBridge,
          readPointerDispatcher: () => null,
          awaitFrameSettle: () async {},
        );
        final invalidPercentRes = await tester.runAsync(
          () => directRouter.handleRequest(
            const AutomationHttpRequest(method: 'GET', path: '/v1/themes/%ZZ'),
          ),
        );
        expect(invalidPercentRes!.statusCode, equals(400));

        final postThemeDetail = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/themes/iterm2:tokyonight_storm',
          token: token,
          body: const <String, Object?>{},
        );
        expect(postThemeDetail.statusCode, equals(405));

        final nestedPathRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/themes/a/b',
          token: token,
        );
        expect(nestedPathRes.statusCode, equals(404));

        final emptyTrailingRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/themes/',
          token: token,
        );
        expect(emptyTrailingRes.statusCode, equals(404));

        final missingThemeRes = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/themes/nonexistent',
          token: token,
        );
        expect(missingThemeRes.statusCode, equals(404));

        // 4. POST /v1/ui conflict rejection, multi-field precedence, and slot updates.
        final conflictDark = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{
            'theme': 'iterm2:tokyonight_storm',
            'darkThemeId': 'termui_dark',
          },
        );
        expect(conflictDark.statusCode, equals(400));

        final conflictLight = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{
            'theme': 'iterm2:tokyonight_storm',
            'lightThemeId': 'termui_light',
          },
        );
        expect(conflictLight.statusCode, equals(400));

        final badMode = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{'appearanceMode': 'twilight'},
        );
        expect(badMode.statusCode, equals(400));

        // First switch to light mode so the next call proves explicit
        // appearanceMode: "system" overrides theme polarity.
        final forceLight = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{'theme': 'termui_light'},
        );
        expect(forceLight.statusCode, equals(200));
        expect(_resultMap(forceLight)['appearanceMode'], equals('light'));

        // Explicit appearanceMode: "system" + case-insensitive name "TokyoNight Storm"
        // honors system mode while updating the dark slot.
        final systemWithTheme = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{
            'appearanceMode': 'system',
            'theme': 'TokyoNight Storm',
          },
        );
        expect(systemWithTheme.statusCode, equals(200));
        final systemUi = _resultMap(systemWithTheme);
        expect(systemUi['appearanceMode'], equals('system'));
        expect(systemUi['darkThemeId'], equals('iterm2:tokyonight_storm'));
        expect(systemUi['lightThemeId'], equals('termui_light'));
        expect(
          ws.preferences.cachedDarkTheme?.id,
          equals('iterm2:tokyonight_storm'),
        );

        // Set darkThemeId and lightThemeId directly alongside explicit appearanceMode.
        // Drain both the previous pending write and its trailing 200ms cooldown
        // so this request's atomic write executes immediately.
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 250));
        final host = hostDriver.hosts.first;
        final decBeforeMultiSlot = host.colorSchemeNotifications.length;
        final writesBeforeMultiSlot = storage.settingsWrites.length;
        final setSlots = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{
            'darkThemeId': 'catppuccin_mocha',
            'lightThemeId': 'TokyoNight Day',
            'appearanceMode': 'light',
          },
        );
        expect(setSlots.statusCode, equals(200));
        final slotsUi = _resultMap(setSlots);
        expect(slotsUi['appearanceMode'], equals('light'));
        expect(slotsUi['theme'], equals('iterm2:tokyonight_day'));
        expect(slotsUi['darkThemeId'], equals('iterm2:catppuccin_mocha'));
        expect(slotsUi['lightThemeId'], equals('iterm2:tokyonight_day'));
        expect(
          host.colorSchemeNotifications.length,
          equals(decBeforeMultiSlot + 1),
        );
        expect(
          host.colorSchemeNotifications.last,
          equals(tui.TerminalBrightness.light),
        );
        expect(
          storage.settingsWrites.length,
          equals(writesBeforeMultiSlot + 1),
        );
        final writtenTheme = CastWorkspaceSettings.fromJsonString(
          storage.settingsWrites.last,
        ).themeSettings;
        expect(writtenTheme.darkThemeId, equals('iterm2:catppuccin_mocha'));
        expect(writtenTheme.lightThemeId, equals('iterm2:tokyonight_day'));
        expect(writtenTheme.appearanceMode, equals(ThemeAppearanceMode.light));
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          storage.settingsWrites.length,
          equals(writesBeforeMultiSlot + 1),
        );
        final availableThemes = (slotsUi['availableThemes']! as List<Object?>)
            .cast<String>();
        expect(availableThemes.first, equals('iterm2:tokyonight_day'));
        expect(availableThemes, hasLength(7));
        expect(
          ws.preferences.cachedDarkTheme?.id,
          equals('iterm2:catppuccin_mocha'),
        );
        expect(
          ws.preferences.cachedLightTheme?.id,
          equals('iterm2:tokyonight_day'),
        );

        // GET /v1/ui reflects canonical darkThemeId and lightThemeId.
        final getUiAfter = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/ui',
          token: token,
        );
        expect(getUiAfter.statusCode, equals(200));
        final uiAfter = _resultMap(getUiAfter);
        expect(uiAfter['darkThemeId'], equals('iterm2:catppuccin_mocha'));
        expect(uiAfter['lightThemeId'], equals('iterm2:tokyonight_day'));

        // Additional edge cases: display-name lookup, encoded slash 404,
        // appearanceMode-only, lightThemeId-only, and unknown theme 400.
        final byDisplayName = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/themes/TokyoNight%20Storm',
          token: token,
        );
        expect(byDisplayName.statusCode, equals(200));
        expect(
          _resultMap(byDisplayName)['id'],
          equals('iterm2:tokyonight_storm'),
        );

        final encodedSlash = await _httpRequest(
          tester,
          method: 'GET',
          port: port,
          path: '/v1/themes/a%2Fb',
          token: token,
        );
        expect(encodedSlash.statusCode, equals(404));

        final modeOnly = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{'appearanceMode': 'dark'},
        );
        expect(modeOnly.statusCode, equals(200));
        expect(_resultMap(modeOnly)['appearanceMode'], equals('dark'));

        final lightOnly = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{'lightThemeId': 'solarized_light'},
        );
        expect(lightOnly.statusCode, equals(200));
        expect(
          _resultMap(lightOnly)['lightThemeId'],
          equals('solarized_light'),
        );

        final darkOnly = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{
            'darkThemeId': 'iterm2:tokyonight_storm',
          },
        );
        expect(darkOnly.statusCode, equals(200));
        expect(
          _resultMap(darkOnly)['darkThemeId'],
          equals('iterm2:tokyonight_storm'),
        );

        // No-op dual-slot update without appearanceMode preserves mode and rolls
        // back any active transient theme preview.
        ws.previewTheme(tui.TerminalColorTheme.highContrastLight);
        expect(ws.activeTerminalTheme.id, equals('high_contrast_light'));
        final dualSlotNoOp = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{
            'darkThemeId': 'iterm2:tokyonight_storm',
            'lightThemeId': 'solarized_light',
          },
        );
        expect(dualSlotNoOp.statusCode, equals(200));
        expect(_resultMap(dualSlotNoOp)['appearanceMode'], equals('dark'));
        expect(
          _resultMap(dualSlotNoOp)['theme'],
          equals('iterm2:tokyonight_storm'),
        );

        final unknownTheme = await _httpRequest(
          tester,
          method: 'POST',
          port: port,
          path: '/v1/ui',
          token: token,
          body: const <String, Object?>{'theme': 'nonexistent_theme_xyz'},
        );
        expect(unknownTheme.statusCode, equals(400));

        await _disposeWidgetTree(tester);
      },
    );

    testWidgets(
      'validates overlay and perfHud before loading catalog and awaits cold catalog on theme detail and POST /v1/ui',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final curatedJson = File('assets/themes/curated_themes.json')
            .readAsStringSync();

        Future<({FtermWorkspaceController ws, int port, String token})>
        mountColdApp(Future<String> Function() loader) async {
          final storage = _MemorySettingsStorage()
            ..setItem(
              ftermPreferencesStorageKey,
              const FtermPreferences(
                shaderBackendOverride: ShaderBackendKind.disabled,
              ).toJsonString(),
            );
          final port = await _reserveFreeLoopbackPort(tester);
          FtermWorkspaceController? workspace;
          await tester.pumpWidget(
            FtermApp(
              config: CastLaunchConfig(
                automationDriverEnabled: true,
                automationPort: port,
              ),
              localHostDriver: _FakeLocalHostDriver(),
              channelFactory: _neverConnectChannelFactory,
              settingsStorage: storage,
              resizeDebounce: Duration.zero,
              automationWindowBridge: _RecordingWindowBridge(),
              automationFrameSettle: () async {},
              themeCatalogLoader: loader,
              onWorkspaceCreated: (ws) => workspace = ws,
            ),
          );
          await _settleApp(tester);
          final ws = workspace!;
          return (ws: ws, port: port, token: ws.automationDriver.password);
        }

        // Part 1: invalid overlay/perfHud fail fast before ensureLoaded, then
        // GET /v1/themes/<id> awaits a cold Completer-gated catalog.
        var detailLoadCalls = 0;
        final detailGate = Completer<String>();
        final app1 = await mountColdApp(() {
          detailLoadCalls++;
          return detailGate.future;
        });

        final badOverlay = await _httpRequest(
          tester,
          method: 'POST',
          port: app1.port,
          path: '/v1/ui',
          token: app1.token,
          body: const <String, Object?>{
            'theme': 'TokyoNight Storm',
            'overlay': 'invalid_overlay_name',
          },
        );
        expect(badOverlay.statusCode, equals(400));
        expect(detailLoadCalls, equals(0));
        expect(app1.ws.themeCatalog.isLoaded, isFalse);

        final badPerfHud = await _httpRequest(
          tester,
          method: 'POST',
          port: app1.port,
          path: '/v1/ui',
          token: app1.token,
          body: const <String, Object?>{
            'theme': 'TokyoNight Storm',
            'perfHud': 'not_a_bool',
          },
        );
        expect(badPerfHud.statusCode, equals(400));
        expect(detailLoadCalls, equals(0));

        final detailPending = _startHttpRequest(
          method: 'GET',
          port: app1.port,
          path: '/v1/themes/iterm2%3Atokyonight_storm',
          token: app1.token,
        );
        await _settleApp(tester, cycles: 6);
        expect(detailLoadCalls, equals(1));
        expect(detailPending.isCompleted, isFalse);

        detailGate.complete(curatedJson);
        final detailRes = await _awaitHttpRequest(
          tester,
          detailPending,
          label: 'GET /v1/themes/iterm2%3Atokyonight_storm',
        );
        expect(detailRes.statusCode, equals(200));
        expect(_resultMap(detailRes)['id'], equals('iterm2:tokyonight_storm'));
        await _disposeWidgetTree(tester);

        // Part 2: cold POST /v1/ui + concurrent GET /v1/themes share one
        // deduplicated ensureLoaded() and wait until the catalog completes.
        var postLoadCalls = 0;
        final postGate = Completer<String>();
        final app2 = await mountColdApp(() {
          postLoadCalls++;
          return postGate.future;
        });

        final postPending = _startHttpRequest(
          method: 'POST',
          port: app2.port,
          path: '/v1/ui',
          token: app2.token,
          body: const <String, Object?>{
            'darkThemeId': 'catppuccin_mocha',
            'lightThemeId': 'TokyoNight Day',
            'appearanceMode': 'light',
          },
        );
        final listPending = _startHttpRequest(
          method: 'GET',
          port: app2.port,
          path: '/v1/themes',
          token: app2.token,
        );
        await _settleApp(tester, cycles: 6);
        expect(postLoadCalls, equals(1));
        expect(postPending.isCompleted, isFalse);
        expect(listPending.isCompleted, isFalse);

        postGate.complete(curatedJson);
        final postRes = await _awaitHttpRequest(
          tester,
          postPending,
          label: 'POST /v1/ui cold catalog',
        );
        final listRes = await _awaitHttpRequest(
          tester,
          listPending,
          label: 'GET /v1/themes concurrent cold catalog',
        );
        expect(postRes.statusCode, equals(200));
        expect(_resultMap(postRes)['theme'], equals('iterm2:tokyonight_day'));
        expect(
          _resultMap(postRes)['darkThemeId'],
          equals('iterm2:catppuccin_mocha'),
        );
        expect(listRes.statusCode, equals(200));
        expect(
          (_resultMap(listRes)['themes']! as List<Object?>).length,
          greaterThan(6),
        );
        expect(postLoadCalls, equals(1));

        await _disposeWidgetTree(tester);
      },
    );
  });
}

Future<int> _reserveFreeLoopbackPort(WidgetTester tester) async {
  final port = await tester.runAsync(() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final freePort = socket.port;
    await socket.close();
    return freePort;
  });
  return port!;
}

Future<void> _settleApp(WidgetTester tester, {int cycles = 4}) async {
  for (var i = 0; i < cycles; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

Future<void> _disposeWidgetTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pump(const Duration(seconds: 3));
}

Color? _readContainerColor(WidgetTester tester, ValueKey<String> key) {
  final container = tester.widget<Container>(find.byKey(key));
  final deco = container.decoration as BoxDecoration?;
  return deco?.color;
}

Map<String, Object?> _resultMap(
  ({int statusCode, Map<String, Object?> body}) res,
) => res.body['result']! as Map<String, Object?>;

Completer<({int statusCode, Map<String, Object?> body})> _startHttpRequest({
  required String method,
  required int port,
  required String path,
  required String token,
  Map<String, Object?>? body,
}) {
  final completer = Completer<({int statusCode, Map<String, Object?> body})>();
  Zone.root.run(() {
    unawaited(
      HttpOverrides.runWithHttpOverrides(() async {
        final client = HttpClient();
        try {
          final uri = Uri.parse('http://127.0.0.1:$port$path');
          final req = await client.openUrl(method, uri);
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
          if (body != null) {
            req.headers.contentType = ContentType.json;
            req.add(utf8.encode(jsonEncode(body)));
          }
          final res = await req.close();
          final text = await utf8.decoder.bind(res).join();
          final decoded = jsonDecode(text) as Map<String, Object?>;
          completer.complete((statusCode: res.statusCode, body: decoded));
        } on Object catch (error, stackTrace) {
          if (!completer.isCompleted) {
            completer.completeError(error, stackTrace);
          }
        } finally {
          client.close(force: true);
        }
      }, _PassthroughHttpOverrides()),
    );
  });
  return completer;
}

Future<({int statusCode, Map<String, Object?> body})> _awaitHttpRequest(
  WidgetTester tester,
  Completer<({int statusCode, Map<String, Object?> body})> completer, {
  required String label,
}) async {
  for (var i = 0; i < 400 && !completer.isCompleted; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  if (!completer.isCompleted) {
    throw TimeoutException('HTTP timeout: $label');
  }
  return completer.future;
}

Future<({int statusCode, Map<String, Object?> body})> _httpRequest(
  WidgetTester tester, {
  required String method,
  required int port,
  required String path,
  required String token,
  Map<String, Object?>? body,
}) => _awaitHttpRequest(
  tester,
  _startHttpRequest(
    method: method,
    port: port,
    path: path,
    token: token,
    body: body,
  ),
  label: '$method $path',
);

final class _PassthroughHttpOverrides extends HttpOverrides {}

Future<StreamChannel<Uint8List>> _neverConnectChannelFactory() =>
    Completer<StreamChannel<Uint8List>>().future;

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> _values = <String, String>{};
  final List<String> settingsWrites = <String>[];

  @override
  String? getItem(String key) => _values[key];

  @override
  void setItem(String key, String value) {
    _values[key] = value;
    if (key == castSettingsStorageKey) {
      settingsWrites.add(value);
    }
  }
}

final class _RecordingWindowBridge implements AutomationWindowBridge {
  final List<WindowBoundsRequest> requests = <WindowBoundsRequest>[];

  WindowBoundsSnapshot _snapshot = const WindowBoundsSnapshot(
    supported: true,
    physical: WindowBoundsRect(x: 0, y: 0, width: 1920, height: 1080),
    logical: WindowBoundsRect(x: 0, y: 0, width: 960, height: 540),
    dpr: 2.0,
    alwaysOnTop: false,
    squareCorners: false,
  );

  @override
  Future<WindowBoundsSnapshot> getBounds() async => _snapshot;

  @override
  Future<bool> revealWindow() async => true;

  @override
  Future<WindowBoundsSnapshot> setBounds(WindowBoundsRequest request) async {
    requests.add(request);
    final dpr = _snapshot.dpr;
    final curPhys = _snapshot.physical!;
    final curLog = _snapshot.logical!;
    final isLog = request.units == WindowBoundsUnits.logical;
    final nextLog = WindowBoundsRect(
      x: isLog ? (request.x ?? curLog.x) : (request.x ?? curPhys.x) / dpr,
      y: isLog ? (request.y ?? curLog.y) : (request.y ?? curPhys.y) / dpr,
      width: isLog
          ? (request.width ?? curLog.width)
          : (request.width ?? curPhys.width) / dpr,
      height: isLog
          ? (request.height ?? curLog.height)
          : (request.height ?? curPhys.height) / dpr,
    );
    final nextPhys = WindowBoundsRect(
      x: nextLog.x * dpr,
      y: nextLog.y * dpr,
      width: nextLog.width * dpr,
      height: nextLog.height * dpr,
    );
    _snapshot = WindowBoundsSnapshot(
      supported: true,
      physical: nextPhys,
      logical: nextLog,
      dpr: dpr,
      alwaysOnTop: request.alwaysOnTop ?? _snapshot.alwaysOnTop,
      squareCorners: request.squareCorners ?? _snapshot.squareCorners,
    );
    return _snapshot;
  }
}

final class _FakeLocalHostDriver implements LocalHostDriver {
  final List<_FakeLocalPaneHost> hosts = <_FakeLocalPaneHost>[];
  final List<LocalShellConfig> openedConfigs = <LocalShellConfig>[];
  int _counter = 0;

  @override
  bool get isSupported => true;

  @override
  Future<LocalPaneHost> openShell(LocalShellConfig config) async {
    openedConfigs.add(config);
    final host = _FakeLocalPaneHost(
      id: 'auto-local-${++_counter}',
      workingDirectory: config.workingDirectory,
    );
    hosts.add(host);
    return host;
  }

  @override
  Future<void> dispose() async {
    for (final host in [...hosts]) {
      await host.dispose();
    }
  }
}

final class _FakeLocalPaneHost implements LocalPaneHost {
  @override
  final String id;

  @override
  final _FakeTerminalPort port;

  final Completer<int> _exitCode = Completer<int>();
  final StreamController<LocalShareSnapshot> _shareUpdates =
      StreamController<LocalShareSnapshot>.broadcast();

  _FakeLocalPaneHost({required this.id, String? workingDirectory})
    : port = _FakeTerminalPort(
        id: 'port-$id',
        workingDirectory: workingDirectory,
      );

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  LocalShareSnapshot get shareSnapshot => LocalShareSnapshot.unshared;

  @override
  Stream<LocalShareSnapshot> get shareUpdates => _shareUpdates.stream;

  @override
  Future<SessionId> startShare({
    required Uri serverUri,
    required String casterToken,
    required String title,
    String? uploadDirPath,
    IapTokenProvider? iapTokenProvider,
    CasterTransportOpener? channelOpener,
  }) => throw UnimplementedError();

  @override
  Future<void> stopShare() async {}

  final List<tui.TerminalBrightness> colorSchemeNotifications =
      <tui.TerminalBrightness>[];

  @override
  void setColorScheme(tui.TerminalBrightness brightness) {
    colorSchemeNotifications.add(brightness);
  }

  @override
  bool isLiveRowWrapped(int row) => false;

  @override
  Future<void> dispose() async {
    await port.dispose();
    if (!_exitCode.isCompleted) _exitCode.complete(0);
    await _shareUpdates.close();
  }
}

final class _FakeTerminalPort implements TerminalPort {
  @override
  final String id;

  @override
  final String? workingDirectory;

  final tui.Buffer _buffer = tui.Buffer.blank(80, 24);
  final Set<void Function()> _listeners = <void Function()>{};
  final Set<void Function()> _bellListeners = <void Function()>{};
  final Set<void Function(String)> _titleListeners = <void Function(String)>{};
  final Set<void Function(TerminalAudioEvent)> _audioListeners =
      <void Function(TerminalAudioEvent)>{};
  final Set<void Function(String, String)> _clipboardListeners =
      <void Function(String, String)>{};
  final Set<void Function(TerminalShaderApcEvent)> _shaderListeners =
      <void Function(TerminalShaderApcEvent)>{};
  final Completer<int> _exitCode = Completer<int>();
  final List<Uint8List> inputs = <Uint8List>[];

  int _renderRevision = 0;
  int _fullSyncRevision = 0;
  TerminalPortModes _modes = TerminalPortModes.defaults;
  final String _title = 'zsh';

  _FakeTerminalPort({required this.id, this.workingDirectory});

  void writeRowCells(int row, List<String> cells) {
    final rowOffset = row * _buffer.width;
    for (var col = 0; col < cells.length && col < _buffer.width; col++) {
      _buffer.characters[rowOffset + col] = cells[col];
    }
  }

  void emitFrame() {
    _renderRevision += 1;
    _fullSyncRevision += 1;
    for (final fn in [..._listeners]) {
      fn();
    }
  }

  void completeExit([int code = 0]) {
    if (!_exitCode.isCompleted) _exitCode.complete(code);
  }

  set modes(TerminalPortModes next) => _modes = next;

  @override
  tui.Buffer get buffer => _buffer;

  @override
  int get cols => _buffer.width;

  @override
  int get rows => _buffer.height;

  @override
  int get renderRevision => _renderRevision;

  @override
  int get fullSyncRevision => _fullSyncRevision;

  @override
  List<DirtyCellSpan> get dirtySpans => const <DirtyCellSpan>[];

  @override
  (int cols, int rows) get activePtySize => (_buffer.width, _buffer.height);

  @override
  CursorStateData get cursor => CursorStateData.origin;

  @override
  TerminalPortModes get modes => _modes;

  @override
  ScrollbackWindowData get scrollbackWindow =>
      (clearSeq: 0, oldestLine: 0, totalLines: 0);

  @override
  String get windowTitle => _title;

  @override
  List<ScrollbackLine> readScrollbackSlice(int startLine, int count) =>
      const <ScrollbackLine>[];

  @override
  void setViewportSize(
    int cols,
    int rows, {
    int cellPixelWidth = 0,
    int cellPixelHeight = 0,
  }) {}

  @override
  void sendInput(Uint8List data) {
    inputs.add(Uint8List.fromList(data));
  }

  @override
  void setShaderCapabilities(TerminalShaderCapabilities capabilities) {}

  @override
  void addListener(void Function() listener) => _listeners.add(listener);

  @override
  void removeListener(void Function() listener) => _listeners.remove(listener);

  @override
  void addBellListener(void Function() listener) =>
      _bellListeners.add(listener);

  @override
  void removeBellListener(void Function() listener) =>
      _bellListeners.remove(listener);

  @override
  void addTitleListener(void Function(String title) listener) =>
      _titleListeners.add(listener);

  @override
  void removeTitleListener(void Function(String title) listener) =>
      _titleListeners.remove(listener);

  @override
  void addAudioListener(void Function(TerminalAudioEvent event) listener) =>
      _audioListeners.add(listener);

  @override
  void removeAudioListener(void Function(TerminalAudioEvent event) listener) =>
      _audioListeners.remove(listener);

  @override
  void addClipboardListener(
    void Function(String selection, String text) listener,
  ) => _clipboardListeners.add(listener);

  @override
  void removeClipboardListener(
    void Function(String selection, String text) listener,
  ) => _clipboardListeners.remove(listener);

  @override
  void addShaderListener(
    void Function(TerminalShaderApcEvent event) listener,
  ) => _shaderListeners.add(listener);

  @override
  void removeShaderListener(
    void Function(TerminalShaderApcEvent event) listener,
  ) => _shaderListeners.remove(listener);

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  Future<void> dispose() async {
    _listeners.clear();
    _bellListeners.clear();
    _titleListeners.clear();
    _audioListeners.clear();
    _clipboardListeners.clear();
    _shaderListeners.clear();
    if (!_exitCode.isCompleted) _exitCode.complete(0);
  }
}
