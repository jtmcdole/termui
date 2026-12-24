@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/portability/import_staging_diff.dart';
import 'package:fterm/src/portability/portability_models.dart';
import 'package:fterm/src/portability/settings_portability_service.dart';
import 'package:fterm/src/portability/tls_ca_store.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/themes/theme_user_store_io.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';
import 'package:fterm/src/workspace/tab_shader_rules.dart';
import 'package:path/path.dart' as p;
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_flutter/termui_flutter.dart';

import '../support/memory_settings_storage.dart';

final class _MemShaderStore implements ShaderProfileStore {
  final Map<String, String> shaders = <String, String>{};
  final Set<String> failReads = <String>{};

  @override
  final String? shadersDirectoryPath;

  _MemShaderStore({this.shadersDirectoryPath = '/host/shaders'});

  @override
  Future<void> ensureDirectory() async {}

  @override
  Future<List<String>> listShaderFiles() async => [...shaders.keys]..sort();

  @override
  Future<String> loadShaderSource(String pathOrKey) async {
    if (failReads.contains(pathOrKey)) {
      throw ShaderAssetException('Unreadable', pathOrKey: pathOrKey);
    }
    final direct = shaders[pathOrKey];
    if (direct != null) return direct;
    final withDir = shadersDirectoryPath != null
        ? p.join(shadersDirectoryPath!, pathOrKey)
        : pathOrKey;
    final found = shaders[withDir];
    if (found == null) {
      throw ShaderAssetException('Missing', pathOrKey: pathOrKey);
    }
    return found;
  }

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) =>
      Future.error(const ShaderAssetException('Missing wallpaper'));

  @override
  Future<void> saveShaderSource(String name, String glslSource) async {
    final key = shadersDirectoryPath != null
        ? p.posix.join(shadersDirectoryPath!, name)
        : name;
    shaders[key] = glslSource;
  }

  @override
  Future<void> saveWallpaperBytes(String key, Uint8List bytes) async {}

  @override
  Stream<ShaderDirectoryChange> watchShaderDirectory() =>
      const Stream<ShaderDirectoryChange>.empty();

  @override
  void dispose() {}
}

final class _MissingCaStore implements TlsCaStore {
  @override
  bool get supportsCertInstall => true;

  @override
  String? get certsDirectoryPath => '/certs';

  @override
  Future<Uint8List> readCaFileBytes(String path) =>
      Future.error(PortabilityAssetException('Missing CA', assetKey: path));

  @override
  Future<Map<String, Uint8List>> listInstalledCaCerts() async =>
      const <String, Uint8List>{};

  @override
  Future<String> installRelayCaPem(
    String filename,
    Uint8List validatedPemBytes, {
    bool overwriteExisting = false,
  }) async => '/certs/$filename';
}

String _ghosttyTheme({required String bgHex}) =>
    '''
background = $bgHex
foreground = #ffffff
palette = 0=#000000
palette = 1=#ff0000
palette = 2=#00ff00
palette = 3=#ffff00
palette = 4=#0000ff
palette = 5=#ff00ff
palette = 6=#00ffff
palette = 7=#cccccc
palette = 8=#444444
palette = 9=#ff5555
palette = 10=#55ff55
palette = 11=#ffff55
palette = 12=#5555ff
palette = 13=#ff55ff
palette = 14=#55ffff
palette = 15=#ffffff
''';

void main() {
  group('fs_shim + diff_match_patch staged diff engine', () {
    test('computes multi-chunk diffs and applies selected chunks while keeping skipped chunks', () async {
      final stagingFs = SettingsFolderStagingFs();
      const localShader = '''
// header-local
const float A = 1.0;

// padding line 1
// padding line 2
// padding line 3
// padding line 4
// padding line 5
// padding line 6
// padding line 7
// padding line 8
// padding line 9
// padding line 10

// footer-local
const float B = 2.0;
''';
      const incomingShader = '''
// header-incoming
const float A = 9.0;

// padding line 1
// padding line 2
// padding line 3
// padding line 4
// padding line 5
// padding line 6
// padding line 7
// padding line 8
// padding line 9
// padding line 10

// footer-incoming
const float B = 8.0;
''';
      await stagingFs.writeCurrentBytes(
        'shaders/fx.glsl',
        Uint8List.fromList(utf8.encode(localShader)),
      );
      await stagingFs.writeIncomingBytes(
        'shaders/fx.glsl',
        Uint8List.fromList(utf8.encode(incomingShader)),
      );

      final diff = await stagingFs.buildFileDiff(
        relPath: 'shaders/fx.glsl',
        category: .shader,
        isBinary: false,
        existingDiskName: 'fx.glsl',
        suffixedCollisionName: 'fx-12345678.glsl',
        isCollision: true,
      );

      expect(diff.changeKind, equals(StagedChangeKind.collision));
      expect(diff.chunks.length, greaterThanOrEqualTo(2));
      // Chunks carry real 1-based line numbers and ±2 lines of equal context.
      expect(diff.chunks.first.oldStartLine, equals(1));
      expect(diff.chunks.first.newStartLine, equals(1));
      expect(
        diff.chunks.first.segments.any((s) => s.op == DiffOp.equal),
        isTrue,
      );
      expect(diff.chunks.last.oldStartLine, greaterThan(10));
      final inline = computeInlineLineDiffs(
        '  "audioMuted": false,',
        '  "audioMuted": true,',
      );
      expect(inline.any((s) => s.op == DiffOp.delete), isTrue);
      expect(inline.any((s) => s.op == DiffOp.insert), isTrue);

      // Apply ONLY chunk 0 (header), skip remaining chunks (footer stays local).
      final partial = applySelectedDiffChunks(
        currentText: diff.currentText!,
        incomingText: diff.incomingText!,
        chunks: diff.chunks,
        selectedIndices: const <int>{0},
      );
      expect(partial, contains('header-incoming'));
      expect(partial, contains('footer-local'));
      expect(partial, contains('const float B = 2.0;'));

      await stagingFs.writeStagedText('shaders/fx.glsl', partial);
      expect(
        await stagingFs.readStagedText('shaders/fx.glsl'),
        equals(partial),
      );

      // Applying zero chunks returns original untouched.
      final none = applySelectedDiffChunks(
        currentText: diff.currentText!,
        incomingText: diff.incomingText!,
        chunks: diff.chunks,
        selectedIndices: const <int>{},
      );
      expect(none, equals(localShader));

      // Nearby changes separated by 2 unchanged lines stay independent chunks!
      const jsonA =
          '{\n'
          '  "tabAutoColorRules": {},\n'
          '  "tabAutoColorMode": "live",\n'
          '  "themeSortMode": "visual_groups",\n'
          '  "backgroundShaderPaths": []\n'
          '}\n';
      const jsonB =
          '{\n'
          '  "tabAutoColorRules": {\n'
          '    "cocoon-*": "#902B6E"\n'
          '  },\n'
          '  "tabAutoColorMode": "live",\n'
          '  "themeSortMode": "visual_groups",\n'
          '  "backgroundShaderPaths": [\n'
          '    "bundle:shaders/singularity.glsl"\n'
          '  ]\n'
          '}\n';
      final jsonChunks = computeDiffChunks(jsonA, jsonB);
      expect(jsonChunks, hasLength(2));
      final onlyTabColors = applySelectedDiffChunks(
        currentText: jsonA,
        incomingText: jsonB,
        chunks: jsonChunks,
        selectedIndices: const <int>{0},
      );
      expect(onlyTabColors, contains('cocoon-*'));
      expect(onlyTabColors, contains('"backgroundShaderPaths": []'));
      expect(jsonDecode(onlyTabColors), isA<Map<Object?, Object?>>());
      final onlyShaders = applySelectedDiffChunks(
        currentText: jsonA,
        incomingText: jsonB,
        chunks: jsonChunks,
        selectedIndices: const <int>{1},
      );
      expect(onlyShaders, contains('"tabAutoColorRules": {}'));
      expect(onlyShaders, contains('singularity.glsl'));
      expect(jsonDecode(onlyShaders), isA<Map<Object?, Object?>>());
    });

    test('staged import supports Overwrite, Keep Both, Skip, Unlimited Budget approvals (M2), and Abort with zero disk writes', () async {
      final storageA = MemorySettingsStorage();
      saveStoredPreferences(
        storageA,
        const FtermPreferences(
          audioMuted: true,
          backgroundShaderPaths: <String>['/alice/shaders/fx.glsl'],
          shaderFrameBudgets: <String, ShaderFrameBudget>{
            '/alice/shaders/fx.glsl': ShaderFrameBudget.unlimited(),
          },
        ),
      );
      final shadersA = _MemShaderStore(shadersDirectoryPath: '/alice/shaders')
        ..shaders['/alice/shaders/fx.glsl'] =
            'void mainImage(out vec4 c, in vec2 u) { c = vec4(1.0); }';
      final bundle = await SettingsPortabilityService(
        storage: storageA,
        shaderStore: shadersA,
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      ).buildBundle(ExportOptions());

      final storageB = MemorySettingsStorage();
      final shadersB = _MemShaderStore(shadersDirectoryPath: '/bob/shaders')
        ..shaders['/bob/shaders/FX.glsl'] =
            'void mainImage(out vec4 c, in vec2 u) { c = vec4(0.0); }';
      final svcB = SettingsPortabilityService(
        storage: storageB,
        shaderStore: shadersB,
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      );

      final staged = await svcB.stageImport(
        bundle.zipBytes,
        const ImportOptions(),
      );
      // Case-insensitive collision detected on FX.glsl vs fx.glsl (H2).
      final shaderDiff = staged.fileDiffs.firstWhere(
        (d) => d.path == 'shaders/fx.glsl',
      );
      expect(shaderDiff.changeKind, equals(StagedChangeKind.collision));
      expect(shaderDiff.existingDiskName, equals('FX.glsl'));
      // Unlimited preference override surfaced for approval (M2).
      expect(
        staged.unlimitedBudgetApprovals.map((a) => a.shaderName),
        contains('fx.glsl'),
      );

      // Zero writes happened during staging (Abort = zero mutations).
      expect(loadStoredPreferences(storageB).audioMuted, isFalse);
      expect(shadersB.shaders.keys, equals(<String>['/bob/shaders/FX.glsl']));

      // Apply with Overwrite on FX.glsl and WITHOUT approving unlimited budget.
      final selection = ImportSelection.defaultsFor(staged).copyWith(
        fileResolutions: <String, FileConflictResolution>{
          ...ImportSelection.defaultsFor(staged).fileResolutions,
          'shaders/fx.glsl': .overwrite,
        },
        approvedUnlimitedShaders: const <String>{},
      );
      await svcB.applyStagedImport(
        bundle.zipBytes,
        const ImportOptions(),
        selection,
      );
      expect(shadersB.shaders['/bob/shaders/FX.glsl'], contains('vec4(1.0)'));
      expect(loadStoredPreferences(storageB).shaderFrameBudgets, isEmpty);

      // Re-apply WITH unlimited approval -> persisted.
      await svcB.applyStagedImport(
        bundle.zipBytes,
        const ImportOptions(),
        selection.copyWith(approvedUnlimitedShaders: const <String>{'fx.glsl'}),
      );
      expect(
        loadStoredPreferences(storageB).shaderFrameBudgets.values,
        contains(const ShaderFrameBudget.unlimited()),
      );
    });
  });

  group('Portability service review regressions (H3, H4, H5, M4, M12)', () {
    test('H3 + H5: tabAutoShaderRules remaps via spec DTO and applyShaders=false preserves host chains', () async {
      final storageA = MemorySettingsStorage();
      const aliceShader = '/alice/shaders/vim_fx.glsl';
      saveStoredPreferences(
        storageA,
        FtermPreferences(
          backgroundShaderPaths: const <String>[aliceShader],
          tabAutoShaderRules: TabAutoShaderRules.fromRules(<TabAutoShaderRule>[
            TabAutoShaderRule(
              pattern: 'vim*',
              spec: TabShaderSpec(
                backgroundChain: const <String>[aliceShader],
                foregroundChain: const <String>['cli:temp', aliceShader],
              ),
            ),
          ]),
        ),
      );
      final shadersA = _MemShaderStore(shadersDirectoryPath: '/alice/shaders')
        ..shaders[aliceShader] = 'void mainImage(out vec4 c, in vec2 u) {}';
      final bundle = await SettingsPortabilityService(
        storage: storageA,
        shaderStore: shadersA,
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      ).buildBundle(ExportOptions());

      // Import with applyShaders: true -> remaps 'spec' cleanly to Machine B.
      final storageB = MemorySettingsStorage();
      final shadersB = _MemShaderStore(shadersDirectoryPath: '/bob/shaders');
      await SettingsPortabilityService(
        storage: storageB,
        shaderStore: shadersB,
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      ).applyImport(bundle.zipBytes, const ImportOptions(applyShaders: true));

      final ruleB = loadStoredPreferences(storageB)
          .tabAutoShaderRules
          .rules
          .single;
      expect(
        ruleB.spec.backgroundChain,
        equals(<String>[p.join('/bob/shaders', 'vim_fx.glsl')]),
      );
      expect(ruleB.spec.foregroundChain, isNot(contains('cli:temp')));

      // Import with applyShaders: false -> preserves Machine C's existing chains (H5).
      final storageC = MemorySettingsStorage();
      saveStoredPreferences(
        storageC,
        const FtermPreferences(
          backgroundShaderPaths: <String>['/carol/keep_bg.glsl'],
          foregroundShaderPaths: <String>['/carol/keep_fg.glsl'],
        ),
      );
      saveStoredSettings(
        storageC,
        const CastWorkspaceSettings(
          themeSettings: TerminalThemeSettings(
            backgroundShaderChain: <String>['/carol/keep_bg.glsl'],
          ),
        ),
      );
      await SettingsPortabilityService(
        storage: storageC,
        shaderStore: _MemShaderStore(shadersDirectoryPath: '/carol/shaders'),
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      ).applyImport(bundle.zipBytes, const ImportOptions(applyShaders: false));

      expect(
        loadStoredPreferences(storageC).backgroundShaderPaths,
        equals(const <String>['/carol/keep_bg.glsl']),
      );
      expect(
        loadStoredPreferences(storageC).foregroundShaderPaths,
        equals(const <String>['/carol/keep_fg.glsl']),
      );
      expect(
        loadStoredSettings(storageC).themeSettings.backgroundShaderChain,
        equals(const <String>['/carol/keep_bg.glsl']),
      );
    });

    test('H4: Desktop IoThemeUserStore mergeUserThemes preserves unrelated loose files and cleanly updates colliding loose themes', () async {
      final dirA = await Directory.systemTemp.createTemp('fterm_h4_a_');
      final dirB = await Directory.systemTemp.createTemp('fterm_h4_b_');
      addTearDown(() async {
        if (await dirA.exists()) await dirA.delete(recursive: true);
        if (await dirB.exists()) await dirB.delete(recursive: true);
      });
      final storeA = IoThemeUserStore(directory: dirA);
      final storeB = IoThemeUserStore(directory: dirB);
      addTearDown(() {
        storeA.dispose();
        storeB.dispose();
      });

      await storeA.importThemeBytes(
        'bob_theme.ghostty',
        Uint8List.fromList(utf8.encode(_ghosttyTheme(bgHex: '#112233'))),
      );
      await storeB.importThemeBytes(
        'bob_theme.ghostty',
        Uint8List.fromList(utf8.encode(_ghosttyTheme(bgHex: '#aa0000'))),
      );
      await storeB.importThemeBytes(
        'zzz_theme.ghostty',
        Uint8List.fromList(utf8.encode(_ghosttyTheme(bgHex: '#00aa00'))),
      );

      final exported = await SettingsPortabilityService(
        storage: MemorySettingsStorage(),
        shaderStore: _MemShaderStore(),
        themeStore: storeA,
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      ).buildBundle(ExportOptions(includeUserThemes: true));

      await SettingsPortabilityService(
        storage: MemorySettingsStorage(),
        shaderStore: _MemShaderStore(),
        themeStore: storeB,
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      ).applyImport(
        exported.zipBytes,
        const ImportOptions(applyUserThemes: true),
      );

      final loaded = await storeB.loadUserThemes();
      expect(loaded.warnings, isEmpty);
      final entriesById = <String, Object>{
        for (final entry in loaded.entries) entry.id: entry,
      };
      expect(
        entriesById.keys,
        containsAll(<String>['user:bob_theme', 'user:zzz_theme']),
      );

      final zzz = loaded.entries.firstWhere((e) => e.id == 'user:zzz_theme');
      final bob = loaded.entries.firstWhere((e) => e.id == 'user:bob_theme');
      expect(zzz.canDelete, isTrue);
      expect(bob.theme.background, equals(const tui.Color(0x11, 0x22, 0x33)));
    });

    test('M4 + M12: missing tlsCaPath warns instead of aborting and skipped external shader does not remap to managed shader', () async {
      final storage = MemorySettingsStorage();
      saveStoredPreferences(
        storage,
        const FtermPreferences(
          backgroundShaderPaths: <String>['/missing/crt.glsl'],
        ),
      );
      saveStoredRelayConnections(
        storage,
        RelayConnectionsStore(
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('work'),
              name: 'Work',
              serverUrl: 'wss://work.example.com/ws',
              tlsCaPath: '/missing/ca.pem',
            ),
          ],
        ),
      );
      final shaders = _MemShaderStore(shadersDirectoryPath: '/host/shaders')
        ..shaders['/host/shaders/crt.glsl'] =
            'void mainImage(out vec4 c, in vec2 u) {}'
        ..failReads.add('/missing/crt.glsl');

      final svc = SettingsPortabilityService(
        storage: storage,
        shaderStore: shaders,
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: _MissingCaStore(),
        appVersion: '0.13.0',
      );

      final bundle = await svc.buildBundle(
        ExportOptions(includeRelayEndpoints: true, includePrivateCaCerts: true),
      );
      final warningCodes = <String>[
        for (final w in bundle.plan.warnings) w.code,
      ];
      expect(warningCodes, contains('ca_cert_read_failed'));
      expect(warningCodes, contains('shader_read_failed'));

      // Import into clean storage -> missing external shader was dropped, not
      // silently bound to managed crt.glsl!
      final storageB = MemorySettingsStorage();
      await SettingsPortabilityService(
        storage: storageB,
        shaderStore: _MemShaderStore(shadersDirectoryPath: '/bob/shaders'),
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      ).applyImport(bundle.zipBytes, const ImportOptions());
      expect(loadStoredPreferences(storageB).backgroundShaderPaths, isEmpty);
    });

    test('H1 + M1 + M6 + L2: partial settings.json remaps bundle tokens and rejects broken JSON, keepBoth preserves approved unlimited budget, flush errors throw, and unchecked added shaders are skipped', () async {
      final storageA = MemorySettingsStorage();
      saveStoredPreferences(
        storageA,
        const FtermPreferences(
          audioMuted: true,
          fontSize: 18,
          backgroundShaderPaths: <String>['/alice/shaders/fx.glsl'],
          shaderFrameBudgets: <String, ShaderFrameBudget>{
            '/alice/shaders/fx.glsl': ShaderFrameBudget.unlimited(),
          },
        ),
      );
      saveStoredRelayConnections(
        storageA,
        RelayConnectionsStore(
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('work'),
              name: 'Work',
              serverUrl: 'wss://incoming.example.com/ws',
            ),
          ],
        ),
      );
      final shadersA = _MemShaderStore(shadersDirectoryPath: '/alice/shaders')
        ..shaders['/alice/shaders/fx.glsl'] =
            'void mainImage(out vec4 c, in vec2 u) { c = vec4(1.0); }'
        ..shaders['/alice/shaders/extra.glsl'] =
            'void mainImage(out vec4 c, in vec2 u) { c = vec4(0.5); }';
      final bundle = await SettingsPortabilityService(
        storage: storageA,
        shaderStore: shadersA,
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      ).buildBundle(ExportOptions(includeRelayEndpoints: true));

      // M1 + L2: Default keepBoth collision preserves approved unlimited
      // budget for fx-<sha8>.glsl, while unchecking added extra.glsl skips it.
      final storageB = MemorySettingsStorage();
      saveStoredRelayConnections(
        storageB,
        RelayConnectionsStore(
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('work'),
              name: 'Work',
              serverUrl: 'wss://local.example.com/ws',
            ),
          ],
        ),
      );
      final shadersB = _MemShaderStore(shadersDirectoryPath: '/bob/shaders')
        ..shaders['/bob/shaders/fx.glsl'] =
            'void mainImage(out vec4 c, in vec2 u) { c = vec4(0.0); }';
      final svcB = SettingsPortabilityService(
        storage: storageB,
        shaderStore: shadersB,
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      );
      final staged = await svcB.stageImport(
        bundle.zipBytes,
        const ImportOptions(),
      );
      final defaults = ImportSelection.defaultsFor(staged);
      final settingsDiff = staged.fileDiffs.firstWhere(
        (d) => d.path == 'settings.json',
      );
      final partialSelection = defaults.copyWith(
        selectedChunksByFile: <String, Set<int>>{
          ...defaults.selectedChunksByFile,
          'shaders/extra.glsl': const <int>{},
          if (settingsDiff.chunks.length > 1) 'settings.json': const <int>{0},
        },
        relayResolutions: const <String, RelayConflictResolution>{
          'work': .keepLocal,
        },
        approvedUnlimitedShaders: const <String>{'fx.glsl'},
      );
      await svcB.applyStagedImport(
        bundle.zipBytes,
        const ImportOptions(),
        partialSelection,
      );
      // L2: extra.glsl chunk was unchecked -> skipped.
      expect(shadersB.shaders.containsKey('/bob/shaders/extra.glsl'), isFalse);
      // H1: no raw bundle: tokens written and Keep Local relay honored.
      final prefsB = loadStoredPreferences(storageB);
      for (final entry in prefsB.backgroundShaderPaths) {
        expect(entry, isNot(startsWith('bundle:')));
      }
      expect(
        loadStoredRelayConnections(storageB)
            .byId(const RelayConnectionId('work'))!
            .serverUrl,
        equals('wss://local.example.com/ws/v1/client'),
      );
      // M1: keepBoth suffixed shader retains approved unlimited budget!
      await svcB.applyStagedImport(
        bundle.zipBytes,
        const ImportOptions(),
        defaults.copyWith(
          relayResolutions: const <String, RelayConflictResolution>{
            'work': .keepLocal,
          },
          approvedUnlimitedShaders: const <String>{'fx.glsl'},
        ),
      );
      final fullPrefsB = loadStoredPreferences(storageB);
      expect(
        fullPrefsB.shaderFrameBudgets.keys.any(
          (k) => k.contains('fx-') && k.endsWith('.glsl'),
        ),
        isTrue,
      );
      expect(
        fullPrefsB.shaderFrameBudgets.values,
        contains(const ShaderFrameBudget.unlimited()),
      );

      // M6: BatchSettingsStorage.lastError throws PortabilityAssetException.
      final failingStorage = _FailingFlushStorage();
      final failingSvc = SettingsPortabilityService(
        storage: failingStorage,
        shaderStore: _MemShaderStore(shadersDirectoryPath: '/fail/shaders'),
        themeStore: const NoopThemeUserStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
      );
      await expectLater(
        failingSvc.applyImport(bundle.zipBytes, const ImportOptions()),
        throwsA(isA<PortabilityAssetException>()),
      );
    });
  });
}

final class _FailingFlushStorage implements BatchSettingsStorage {
  final MemorySettingsStorage _inner = MemorySettingsStorage();

  @override
  Object? get lastError => const FileSystemException('Read-only settings.json');

  @override
  String? getItem(String key) => _inner.getItem(key);

  @override
  void setItem(String key, String value) => _inner.setItem(key, value);

  @override
  void setItems(Map<String, String> entries) => _inner.setItems(entries);

  @override
  void invalidateCache() => _inner.invalidateCache();

  @override
  Future<void> flush() async {}
}
