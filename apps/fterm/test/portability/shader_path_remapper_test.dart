import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/portability/exported_settings_dto.dart';
import 'package:fterm/src/portability/portability_models.dart';
import 'package:fterm/src/portability/shader_path_remapper.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/workspace/tab_shader_rules.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_flutter/termui_flutter.dart';

void main() {
  group('shader_path_remapper', () {
    test('splitShaderPassId preserves Windows drive colons', () {
      final split = splitShaderPassId(
        r'background:C:\Users\alice\AppData\Roaming\fterm\shaders\crt.glsl',
      );
      expect(split, isNotNull);
      expect(split!.stage, equals('background'));
      expect(
        split.entry,
        equals(r'C:\Users\alice\AppData\Roaming\fterm\shaders\crt.glsl'),
      );
      expect(splitShaderPassId('uParams0'), isNull);
    });

    test('rewrites all 5 shader reference sites via typed @JsonSerializable DTOs across Windows export and POSIX import', () {
      const winPath = r'C:\Users\alice\AppData\Roaming\fterm\shaders\crt.glsl';
      final domainPrefs = FtermPreferences(
        backgroundImagePath: r'C:\Users\alice\Pictures\bg.png',
        backgroundShaderPaths: const <String>[
          'wallpaper_wave',
          winPath,
          'cli:temp-pass',
        ],
        foregroundShaderPaths: const <String>[winPath, 'crt_lottes'],
        customShaderProfileJson: jsonEncode(<String, Object?>{
          'background:$winPath': <String, Object?>{
            'uParams0': <double>[1, 0, 0, 0],
          },
          'foreground:cli:temp-pass': <String, Object?>{
            'uParams0': <double>[0],
          },
        }),
        shaderFrameBudgets: <String, ShaderFrameBudget>{
          winPath: const ShaderFrameBudget.unlimited(),
          'cli:temp-pass': ShaderFrameBudget.tryParseWireValue('50ms')!,
        },
        tabAutoShaderRules: TabAutoShaderRules.fromRules(<TabAutoShaderRule>[
          TabAutoShaderRule(
            pattern: 'vim*',
            spec: TabShaderSpec(
              backgroundChain: const <String>[winPath],
              foregroundChain: const <String>['crt_lottes', 'cli:temp-pass'],
            ),
          ),
        ]),
      );
      const domainWs = CastWorkspaceSettings(
        themeSettings: TerminalThemeSettings(
          backgroundShaderChain: <String>['wallpaper_wave', winPath],
          foregroundShaderChain: <String>[winPath, 'cli:temp-pass'],
        ),
      );

      final exported = rewriteShaderRefsForExportDto(
        preferences: ExportedPreferencesDto.fromDomain(
          domainPrefs,
          ExportOptions(includeWallpaper: true),
        ),
        workspaceSettings: ExportedWorkspaceSettingsDto.fromDomain(
          domainWs,
          ExportOptions(),
        ),
        wallpaperBundleToken: 'bundle:wallpaper/bg.png',
        rewriteRef: (raw) => 'bundle:shaders/${extractShaderLeafName(raw)}',
      );

      expect(exported.referencedCustomRefs, equals(<String>{winPath}));
      expect(
        exported.preferences.backgroundShaderPaths,
        equals(<String>['wallpaper_wave', 'bundle:shaders/crt.glsl']),
      );
      expect(
        exported.preferences.foregroundShaderPaths,
        equals(<String>['bundle:shaders/crt.glsl', 'crt_lottes']),
      );
      expect(
        exported.preferences.backgroundImagePath,
        equals('bundle:wallpaper/bg.png'),
      );

      // Verify serialized JSON uses canonical 'spec' key (H3).
      final exportedPayload = ExportedSettingsPayloadDto(
        preferences: exported.preferences,
        workspaceSettings: exported.workspaceSettings,
      );
      final roundTripped = ExportedSettingsPayloadDto.decodeJsonString(
        exportedPayload.toPrettyJsonString(),
      );
      expect(
        roundTripped
            .preferences
            .tabAutoShaderRules!
            .single
            .spec
            .backgroundChain,
        equals(<String>['bundle:shaders/crt.glsl']),
      );
      expect(
        roundTripped
            .preferences
            .tabAutoShaderRules!
            .single
            .spec
            .foregroundChain,
        equals(<String>['crt_lottes']),
      );

      // Import onto macOS/Linux with collision-renamed shader.
      const macTarget = '/Users/bob/.config/fterm/shaders/crt-12345678.glsl';
      final imported = remapShaderRefsForImportDto(
        preferences: roundTripped.preferences,
        workspaceSettings: roundTripped.workspaceSettings,
        resolvedWallpaperPath: '/Users/bob/.config/fterm/shaders/bg.png',
        resolveImportedShaderRef: (name) =>
            name == 'crt.glsl' ? macTarget : null,
      );

      expect(
        imported.preferences.backgroundShaderPaths,
        equals(<String>['wallpaper_wave', macTarget]),
      );
      expect(
        imported.preferences.foregroundShaderPaths,
        equals(<String>[macTarget, 'crt_lottes']),
      );
      final importedProfile = jsonDecode(
        imported.preferences.customShaderProfileJson!,
      ) as Map<String, Object?>;
      expect(importedProfile.keys, equals(<String>['background:$macTarget']));
      expect(
        imported.preferences.tabAutoShaderRules!.single.spec.backgroundChain,
        equals(<String>[macTarget]),
      );
      expect(
        imported.workspaceSettings.themeSettings!.backgroundShaderChain,
        equals(<String>['wallpaper_wave', macTarget]),
      );
      expect(
        imported.workspaceSettings.themeSettings!.foregroundShaderChain,
        equals(<String>[macTarget]),
      );
    });

    test('resolveNonDestructiveFilename reuses identical SHA-256 and detects case-insensitive collisions (H2)', () {
      final bytesA = Uint8List.fromList(utf8.encode('shader-a'));
      final bytesB = Uint8List.fromList(utf8.encode('shader-b'));
      final shaA = '${sha256.convert(bytesA)}'.toLowerCase();
      final shaB = '${sha256.convert(bytesB)}'.toLowerCase();

      final fresh = resolveNonDestructiveFilename(
        desiredFilename: 'crt.glsl',
        incomingBytes: bytesA,
        existingSha256ByName: const <String, String>{},
      );
      expect(fresh.resolvedName, equals('crt.glsl'));
      expect(fresh.reusedExisting, isFalse);
      expect(fresh.collided, isFalse);

      final reused = resolveNonDestructiveFilename(
        desiredFilename: 'CRT.glsl',
        incomingBytes: bytesA,
        existingSha256ByName: <String, String>{'crt.glsl': shaA},
      );
      expect(reused.resolvedName, equals('crt.glsl'));
      expect(reused.existingDiskName, equals('crt.glsl'));
      expect(reused.reusedExisting, isTrue);
      expect(reused.collided, isFalse);

      final collided = resolveNonDestructiveFilename(
        desiredFilename: 'CRT.glsl',
        incomingBytes: bytesB,
        existingSha256ByName: <String, String>{'crt.glsl': shaA},
      );
      expect(collided.resolvedName, equals('CRT-${shaB.substring(0, 8)}.glsl'));
      expect(collided.existingDiskName, equals('crt.glsl'));
      expect(collided.reusedExisting, isFalse);
      expect(collided.collided, isTrue);
    });

    test('hasUnlimitedSourceFrameBudget detects // @fterm-frame-budget: off via ShadertoyGlslShim', () {
      const unlimitedGlsl = '''
// @fterm-frame-budget: off
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = vec4(1.0);
}
''';
      const normalGlsl = '''
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = vec4(1.0);
}
''';
      expect(hasUnlimitedSourceFrameBudget(unlimitedGlsl), isTrue);
      expect(hasUnlimitedSourceFrameBudget(normalGlsl), isFalse);
    });
  });
}
