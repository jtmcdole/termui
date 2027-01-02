import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/commands/fterm_descriptor_models.dart';
import 'package:fterm/src/commands/settings_descriptors.dart';
import 'package:fterm/src/launch_config.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/settings/settings_font_picker.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver_io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_flutter/termui_flutter.dart'
    show DisabledShaderBackend, TerminalShaderController;
import 'package:termui_pty/termui_pty.dart';

final class _MemStorage implements SettingsStorage {
  final Map<String, String> _map = <String, String>{};

  @override
  String? getItem(String key) => _map[key];

  @override
  void setItem(String key, String value) => _map[key] = value;
}

final class _FakeRoutedBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exit = Completer<int>();

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List bytes) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exit.isCompleted) _exit.complete(0);
  }

  @override
  Future<void> dispose() async {
    kill();
    await _output.close();
  }
}

void main() {
  group('FtermPreferences.lineHeight', () {
    test(
      'defaults to 1.0, omits default JSON, and round-trips custom values',
      () {
        const defaults = FtermPreferences();
        expect(defaults.lineHeight, equals(1.0));
        expect(defaults.effectiveLineHeight, equals(1.0));
        final defaultMap =
            jsonDecode(defaults.toJsonString()) as Map<String, Object?>;
        expect(defaultMap.containsKey('lineHeight'), isFalse);

        final updated = defaults.copyWith(lineHeight: 1.35);
        expect(updated.lineHeight, equals(1.35));
        final updatedJson = updated.toJsonString();
        final updatedMap = jsonDecode(updatedJson) as Map<String, Object?>;
        expect(updatedMap['lineHeight'], equals(1.35));
        expect(updated, isNot(equals(defaults)));

        final decoded = FtermPreferences.fromJsonString(updatedJson);
        expect(decoded.lineHeight, equals(1.35));
        expect(decoded, equals(updated));
      },
    );

    test('clamps out-of-range and non-finite values', () {
      const prefs = FtermPreferences();
      expect(prefs.copyWith(lineHeight: 0.25).effectiveLineHeight, equals(1.0));
      expect(prefs.copyWith(lineHeight: 5.0).effectiveLineHeight, equals(2.0));
      expect(
        prefs.copyWith(lineHeight: double.nan).effectiveLineHeight,
        equals(1.0),
      );
      expect(
        FtermPreferences.fromJsonString('{"lineHeight": 3.5}').lineHeight,
        equals(2.0),
      );
      expect(
        FtermPreferences.fromJsonString('{"lineHeight": "bad"}').lineHeight,
        equals(1.0),
      );
    });

    test('registers typography-line-height descriptor with 0.05 step', () {
      final descriptor = settingDescriptorById('typography-line-height');
      expect(descriptor, isA<FtermSliderSettingDescriptor>());
      final slider = descriptor! as FtermSliderSettingDescriptor;
      expect(slider.min, equals(1.0));
      expect(slider.max, equals(2.0));
      expect(slider.divisions, equals(20));
      expect(slider.formatValue(1.25), equals('1.25x'));
    });

    testWidgets(
      'SettingsFontSpecimenPreview scales TextStyle.height live with lineHeight',
      (tester) async {
        final driver = IoLocalHostDriver(
          router: PtyRouter(),
          isWindows: false,
          downloadConPty: false,
          backendFactory: ({
            required executable,
            required arguments,
            required initialCols,
            required initialRows,
            required pixelWidth,
            required pixelHeight,
            workingDirectory,
            environment,
          }) => _FakeRoutedBackend(),
          ensureConPtyReady: ({
            bool download = false,
            void Function(String)? onWarning,
          }) async => null,
        );
        final ws = FtermWorkspaceController(
          launchConfig: CastLaunchConfig(promptForConnection: false),
          repository: CastClientRepository(
            transport: WsClientTransport(
              serverUri: CastLaunchConfig.defaultServerUri,
              token: '',
            ),
          ),
          localHostDriver: driver,
          audioController: FtermAudioController(
            initialMuted: false,
            requireUserGesture: false,
          ),
          storage: _MemStorage(),
          resizeDebounce: Duration.zero,
          shaderController: TerminalShaderController(
            backendFactory: (_) => const DisabledShaderBackend(),
          ),
        );
        addTearDown(() async {
          await ws.dispose();
          await driver.dispose();
        });

        final palette = FtermOverlayPalette.fromTerminalTheme(
          ws.activeTerminalTheme,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: .linux),
            home: Scaffold(
              body: SettingsFontSpecimenPreview(
                workspace: ws,
                palette: palette,
                isWeb: false,
                platformOverride: .linux,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final specimenFinder = find.text('AaBbCc 0O1lI != => ┌─┐ ░▒▓ 🚀');
        expect(
          tester.widget<Text>(specimenFinder).style?.height,
          closeTo(1.25, 0.001),
        );

        ws.updatePreferences(ws.preferences.copyWith(lineHeight: 1.5));
        await tester.pump();
        expect(
          tester.widget<Text>(specimenFinder).style?.height,
          closeTo(1.25 * 1.5, 0.001),
        );
      },
    );
  });
}
