import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/automation/automation_models.dart';
import 'package:fterm/src/portability/portability_models.dart';
import 'package:fterm/src/portability/settings_portability_service.dart';
import 'package:fterm/src/portability/tls_ca_store.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/shader_profile_store.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';
import 'package:path/path.dart' as p;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';

import '../support/memory_settings_storage.dart';

Uint8List _pngBytes([int len = 32]) {
  final bytes = Uint8List(len);
  bytes.setRange(0, 8, const <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ]);
  return bytes;
}

String _validPem(String tag) {
  final body = base64Encode(utf8.encode('mock-cert-$tag-payload'));
  return '-----BEGIN CERTIFICATE-----\n$body\n-----END CERTIFICATE-----\n';
}

final class _FakeShaderStore implements ShaderProfileStore {
  @override
  final String? shadersDirectoryPath;

  final Map<String, String> shaders = <String, String>{};
  final Map<String, Uint8List> wallpapers = <String, Uint8List>{};
  final int? webWallpaperCap;

  _FakeShaderStore({this.shadersDirectoryPath, this.webWallpaperCap});

  @override
  Future<void> ensureDirectory() async {}

  @override
  Future<List<String>> listShaderFiles() async => [...shaders.keys]..sort();

  @override
  Future<String> loadShaderSource(String pathOrKey) async {
    if (shaders[pathOrKey] case final src?) return src;
    final base = p.posix.basename(pathOrKey.replaceAll(r'\', '/'));
    for (final MapEntry(:key, :value) in shaders.entries) {
      if (p.posix.basename(key.replaceAll(r'\', '/')) == base) return value;
    }
    throw ShaderAssetException('Missing shader', pathOrKey: pathOrKey);
  }

  @override
  Future<Uint8List> loadWallpaperBytes(String pathOrKey) async {
    final bytes = wallpapers[pathOrKey];
    if (bytes == null) {
      throw ShaderAssetException('Missing wallpaper', pathOrKey: pathOrKey);
    }
    return bytes;
  }

  @override
  Future<void> saveShaderSource(String name, String glslSource) async {
    final key = shadersDirectoryPath != null
        ? p.join(shadersDirectoryPath!, name)
        : name;
    shaders[key] = glslSource;
  }

  @override
  Future<void> saveWallpaperBytes(String key, Uint8List bytes) async {
    if (webWallpaperCap != null && bytes.length > webWallpaperCap!) {
      throw ShaderAssetException(
        'Wallpaper exceeds Web quota.',
        pathOrKey: key,
      );
    }
    wallpapers[key] = bytes;
  }

  @override
  Stream<ShaderDirectoryChange> watchShaderDirectory() =>
      const Stream<ShaderDirectoryChange>.empty();

  @override
  void dispose() {}
}

final class _FakeThemeStore implements ThemeUserStore {
  final Map<String, ThemeCatalogEntry> entriesById =
      <String, ThemeCatalogEntry>{};

  @override
  String? get themesDirectoryPath => '/fake/themes';

  @override
  Future<void> ensureDirectory() async {}

  @override
  Future<ThemeUserLoadResult> loadUserThemes() async =>
      ThemeUserLoadResult(entries: [...entriesById.values]);

  @override
  Future<List<ThemeCatalogEntry>> importThemeBytes(
    String filename,
    Uint8List bytes,
  ) async {
    final parsed = parseImportedUserThemeBytes(
      filename,
      bytes,
      jsonBundleCanDelete: true,
    );
    // Simulate Desktop IoThemeUserStore replacing user_themes.json wholesale
    // to prove SettingsPortabilityService merges prior themes before writing.
    entriesById
      ..clear()
      ..addEntries(<MapEntry<String, ThemeCatalogEntry>>[
        for (final e in parsed) MapEntry<String, ThemeCatalogEntry>(e.id, e),
      ]);
    return parsed;
  }

  @override
  Future<bool> deleteUserTheme(String id) async =>
      entriesById.remove(id) != null;

  @override
  Stream<ThemeDirectoryChange> watchChanges() =>
      const Stream<ThemeDirectoryChange>.empty();

  @override
  void dispose() {}
}

final class _FakeTlsCaStore implements TlsCaStore {
  @override
  final bool supportsCertInstall;

  @override
  final String? certsDirectoryPath;

  final Map<String, Uint8List> readableFiles = <String, Uint8List>{};
  final Map<String, Uint8List> installedFiles = <String, Uint8List>{};

  _FakeTlsCaStore({this.certsDirectoryPath = '/fake/certs'})
    : supportsCertInstall = true;

  @override
  Future<Uint8List> readCaFileBytes(String path) async {
    final bytes = readableFiles[path];
    if (bytes == null) {
      throw PortabilityAssetException('Missing CA file', assetKey: path);
    }
    return bytes;
  }

  @override
  Future<Map<String, Uint8List>> listInstalledCaCerts() async =>
      <String, Uint8List>{
        for (final MapEntry(:key, :value) in installedFiles.entries)
          p.basename(key): value,
      };

  @override
  Future<String> installRelayCaPem(
    String filename,
    Uint8List validatedPemBytes, {
    bool overwriteExisting = false,
  }) async {
    final path = p.join(certsDirectoryPath!, filename);
    installedFiles[path] = validatedPemBytes;
    return path;
  }
}

void main() {
  group('SettingsPortabilityService end-to-end', () {
    test('exports multi-relay v2 profiles with distinct CA certs, shaders, themes, and wallpaper, and imports cleanly onto another machine without clobbering host themes or release metadata', () async {
      final fixedClock = Clock.fixed(DateTime.utc(2026, 12, 23, 14, 0));

      // Machine A (Windows)
      final storageA = MemorySettingsStorage();
      saveStoredPreferences(
        storageA,
        const FtermPreferences(
          audioMuted: true,
          fontSize: 16.0,
          shellExecutable: 'pwsh.exe',
          localCliShaderPolicy: .allowLocalCustomGlsl,
          trustedCliShaderHashes: <String>{'hash-a'},
          skippedUpdateVersion: '0.14.0',
          backgroundImagePath: r'C:\Users\alice\bg.png',
          backgroundShaderPaths: <String>[
            'wallpaper_wave',
            r'C:\Users\alice\AppData\Roaming\fterm\shaders\crt.glsl',
          ],
          customShaderProfileJson: r'{"background:C:\Users\alice\AppData\Roaming\fterm\shaders\crt.glsl":{"uParams0":[1,0,0,0]}}',
        ),
      );
      saveStoredSettings(
        storageA,
        const CastWorkspaceSettings(dockPosition: .left, osc52Policy: .deny),
      );
      saveStoredRelayConnections(
        storageA,
        RelayConnectionsStore(
          defaultShareConnectionId: const RelayConnectionId('work'),
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('work'),
              name: 'Work',
              emoji: '💼',
              serverUrl: 'wss://work.example.com/ws#token=leaked-frag',
              clientToken: 'work-client-token',
              casterToken: 'work-caster-token',
              iap: RelayIapConfig(
                serviceAccount: 'sa@work.iam.gserviceaccount.com',
                keyFilePath: r'C:\Users\alice\secret-sa.json',
                gcloudEnvironment: <String, String>{
                  'CLOUDSDK_AUTH_ACCESS_TOKEN': 'ya29.hidden-gcloud-secret',
                },
              ),
              tlsCaPath: r'C:\certs\work-ca.pem',
              autoConnect: true,
            ),
            RelayConnectionProfile(
              id: RelayConnectionId('lab'),
              name: 'Lab',
              serverUrl: 'wss://lab.example.com/ws',
              clientToken: 'lab-client-token',
              tlsCaPath: r'C:\certs\lab-ca.pem',
            ),
          ],
        ),
      );

      final shaderStoreA = _FakeShaderStore(
        shadersDirectoryPath: r'C:\Users\alice\AppData\Roaming\fterm\shaders',
      );
      shaderStoreA
              .shaders[r'C:\Users\alice\AppData\Roaming\fterm\shaders\crt.glsl'] =
          '// @fterm-frame-budget: off\nvoid mainImage(out vec4 c, in vec2 u) { c = vec4(1.0); }';
      shaderStoreA
              .shaders[r'C:\Users\alice\AppData\Roaming\fterm\shaders\extra.glsl'] =
          'void mainImage(out vec4 c, in vec2 u) { c = vec4(0.5); }';
      shaderStoreA.wallpapers[r'C:\Users\alice\bg.png'] = _pngBytes(64);

      final themeStoreA = _FakeThemeStore();
      final themeA = coreFtermBuiltInThemes.first.copyWith(
        id: 'user:alice_dark',
        name: 'Alice Dark',
      );
      themeStoreA.entriesById[themeA.id] = ThemeCatalogEntry.fromTheme(
        theme: themeA,
        source: .user,
        canDelete: true,
      );

      final caStoreA = _FakeTlsCaStore();
      caStoreA.readableFiles[r'C:\certs\work-ca.pem'] = Uint8List.fromList(
        utf8.encode(_validPem('work')),
      );
      caStoreA.readableFiles[r'C:\certs\lab-ca.pem'] = Uint8List.fromList(
        utf8.encode(_validPem('lab')),
      );

      final serviceA = SettingsPortabilityService(
        storage: storageA,
        shaderStore: shaderStoreA,
        themeStore: themeStoreA,
        tlsCaStore: caStoreA,
        appVersion: '0.13.0',
        sourcePlatform: 'windows',
        clock: fixedClock,
      );

      final exported = await serviceA.buildBundle(
        ExportOptions(
          includeUserThemes: true,
          includeWallpaper: true,
          includeMachineLocal: true,
          includeSecurityPosture: true,
          includeRelayEndpoints: true,
          includeAuthTokens: true,
          includePrivateCaCerts: true,
        ),
        hasDirtyShaderEditor: true,
        hasUnsavedConnectionsDraft: true,
      );

      expect(
        exported.suggestedFilename,
        equals('fterm-settings-20261223.fterm.zip'),
      );
      expect(
        exported.plan.shaderNames,
        containsAll(<String>['crt.glsl', 'extra.glsl']),
      );
      expect(
        exported.plan.caCertNames,
        containsAll(<String>['work-ca.pem', 'lab-ca.pem']),
      );
      expect(exported.plan.relayProfileCount, equals(2));
      expect(exported.plan.exportedAuthTokenProfileCount, equals(2));
      expect(
        <String>[for (final w in exported.plan.warnings) w.code],
        containsAll(<String>[
          'dirty_shader_editor',
          'unsaved_connections_draft',
        ]),
      );

      // Machine B (Linux) with pre-existing colliding crt.glsl, local theme,
      // local relay profile, and release metadata.
      final storageB = MemorySettingsStorage();
      saveStoredPreferences(
        storageB,
        const FtermPreferences(
          shellExecutable: '/bin/bash',
          localCliShaderPolicy: .disabled,
          skippedUpdateVersion: '0.15.0',
          lastSeenWhatsNewVersion: '0.13.0',
        ),
      );
      saveStoredRelayConnections(
        storageB,
        RelayConnectionsStore(
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('bob-local'),
              name: 'Bob Local',
              serverUrl: 'wss://bob.example.com/ws',
              clientToken: 'bob-secret',
            ),
          ],
        ),
      );

      final shaderStoreB = _FakeShaderStore(
        shadersDirectoryPath: '/home/bob/.config/fterm/shaders',
      );
      shaderStoreB.shaders['/home/bob/.config/fterm/shaders/crt.glsl'] =
          'void mainImage(out vec4 c, in vec2 u) { c = vec4(0.0); }';

      final themeStoreB = _FakeThemeStore();
      final themeB = coreFtermBuiltInThemes.last.copyWith(
        id: 'user:bob_theme',
        name: 'Bob Theme',
      );
      themeStoreB.entriesById[themeB.id] = ThemeCatalogEntry.fromTheme(
        theme: themeB,
        source: .user,
        canDelete: true,
      );

      final caStoreB = _FakeTlsCaStore(
        certsDirectoryPath: '/home/bob/.config/fterm/certs',
      );

      final serviceB = SettingsPortabilityService(
        storage: storageB,
        shaderStore: shaderStoreB,
        themeStore: themeStoreB,
        tlsCaStore: caStoreB,
        appVersion: '0.13.0',
        sourcePlatform: 'linux',
        clock: fixedClock,
      );

      // Preview inspects frame-budget relaxation and collision before apply.
      final preview = await serviceB.inspectBundle(exported.zipBytes);
      expect(preview.collidingShaderNames, equals(<String>['crt.glsl']));
      expect(preview.unlimitedFrameBudgetShaders, equals(<String>['crt.glsl']));
      expect(preview.relayProfileCount, equals(2));
      expect(preview.caCertNames, hasLength(2));
      expect(preview.userThemeCount, equals(1));
      expect(preview.hasWallpaper, isTrue);

      // Apply with fail-closed defaults for machineLocal/securityPosture,
      // opting into relay tokens and CA certs.
      final result = await serviceB.applyImport(
        exported.zipBytes,
        const ImportOptions(
          applyMachineLocal: false,
          applySecurityPosture: false,
          applyRelayConnections: true,
          applyAuthTokens: true,
          applyPrivateCaCerts: true,
        ),
      );

      expect(result.shadersImported, equals(2));
      expect(result.themesImported, equals(1));
      expect(result.wallpaperImported, isTrue);
      expect(result.relayConnectionsImported, equals(2));
      expect(result.caCertsInstalled, equals(2));
      expect(result.restartRequired, isFalse);
      expect(storageB.flushCount, equals(1));

      final prefsB = loadStoredPreferences(storageB);
      expect(prefsB.audioMuted, isTrue);
      expect(prefsB.fontSize, equals(16.0));
      expect(prefsB.shellExecutable, equals('/bin/bash'));
      expect(prefsB.localCliShaderPolicy, equals(CliShaderPolicy.disabled));
      expect(prefsB.trustedCliShaderHashes, isEmpty);
      expect(prefsB.skippedUpdateVersion, equals('0.15.0'));
      expect(prefsB.lastSeenWhatsNewVersion, equals('0.13.0'));
      // Colliding crt.glsl was renamed non-destructively so Bob's original stayed intact.
      expect(prefsB.backgroundShaderPaths.last, contains('crt-'));
      expect(
        shaderStoreB.shaders['/home/bob/.config/fterm/shaders/crt.glsl'],
        contains('vec4(0.0)'),
      );

      // Both Alice's imported theme AND Bob's pre-existing theme survive!
      expect(
        themeStoreB.entriesById.keys,
        containsAll(<String>['user:alice_dark', 'user:bob_theme']),
      );

      // Multi-relay profiles merged without wiping Bob's local profile,
      // with distinct installed CA paths!
      final relaysB = loadStoredRelayConnections(storageB);
      expect(relaysB.connections, hasLength(3));
      final workB = relaysB.byId(const RelayConnectionId('work'))!;
      final labB = relaysB.byId(const RelayConnectionId('lab'))!;
      expect(workB.serverUrl, equals('wss://work.example.com/ws/v1/client'));
      expect(workB.clientToken, equals('work-client-token'));
      expect(workB.tlsCaPath, contains('work-ca.pem'));
      expect(labB.tlsCaPath, contains('lab-ca.pem'));
      expect(workB.tlsCaPath, isNot(equals(labB.tlsCaPath)));
      expect(relaysB.byId(const RelayConnectionId('bob-local')), isNotNull);
    });

    test('runtime secret canary aborts export when any v2 profile secret or automation password leaks into a shader comment', () async {
      final storage = MemorySettingsStorage();
      storage.setItem(
        ftermAutomationConfigStorageKey,
        AutomationDriverConfig(password: 'super-secret-auto-pw').toJsonString(),
      );
      saveStoredRelayConnections(
        storage,
        RelayConnectionsStore(
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('prod'),
              name: 'Prod',
              serverUrl: 'wss://prod.example.com/ws',
              clientToken: 'prod-bearer-secret-xyz',
            ),
          ],
        ),
      );

      final shaderStore = _FakeShaderStore(shadersDirectoryPath: '/shaders');
      shaderStore.shaders['/shaders/leaky.glsl'] = '// accidental copy: prod-bearer-secret-xyz\nvoid mainImage(out vec4 c, in vec2 u) {}';

      final service = SettingsPortabilityService(
        storage: storage,
        shaderStore: shaderStore,
        themeStore: _FakeThemeStore(),
        tlsCaStore: _FakeTlsCaStore(),
        appVersion: '0.13.0',
      );

      await expectLater(
        service.buildBundle(ExportOptions()),
        throwsA(isA<PortabilitySecurityException>()),
      );
    });

    test('Web import skips CA certs and oversized wallpapers with warnings instead of failing settings import', () async {
      final storageDesktop = MemorySettingsStorage();
      saveStoredPreferences(
        storageDesktop,
        const FtermPreferences(
          audioMuted: true,
          backgroundImagePath: '/desktop/big.png',
        ),
      );
      saveStoredRelayConnections(
        storageDesktop,
        RelayConnectionsStore(
          connections: const <RelayConnectionProfile>[
            RelayConnectionProfile(
              id: RelayConnectionId('corp'),
              name: 'Corp',
              serverUrl: 'wss://corp.example.com/ws',
              tlsCaPath: '/desktop/corp.pem',
            ),
          ],
        ),
      );
      final shaderStoreDesktop = _FakeShaderStore(
        shadersDirectoryPath: '/desktop/shaders',
      )..wallpapers['/desktop/big.png'] = _pngBytes(3 * 1024 * 1024);
      final caStoreDesktop = _FakeTlsCaStore()
        ..readableFiles['/desktop/corp.pem'] = Uint8List.fromList(
          utf8.encode(_validPem('corp')),
        );

      final desktopService = SettingsPortabilityService(
        storage: storageDesktop,
        shaderStore: shaderStoreDesktop,
        themeStore: _FakeThemeStore(),
        tlsCaStore: caStoreDesktop,
        appVersion: '0.13.0',
      );
      final bundle = await desktopService.buildBundle(
        ExportOptions(
          includeWallpaper: true,
          includeRelayEndpoints: true,
          includePrivateCaCerts: true,
        ),
      );

      // Import on Web (NoopTlsCaStore + 2 MiB Web wallpaper quota).
      final storageWeb = MemorySettingsStorage();
      final webService = SettingsPortabilityService(
        storage: storageWeb,
        shaderStore: _FakeShaderStore(
          shadersDirectoryPath: null,
          webWallpaperCap: 2 * 1024 * 1024,
        ),
        themeStore: _FakeThemeStore(),
        tlsCaStore: const NoopTlsCaStore(),
        appVersion: '0.13.0',
        sourcePlatform: 'web',
      );

      final preview = await webService.inspectBundle(bundle.zipBytes);
      expect(<String>[
        for (final w in preview.warnings) w.code,
      ], containsAll(<String>['web_ca_skipped', 'web_wallpaper_too_large']));

      final applied = await webService.applyImport(
        bundle.zipBytes,
        const ImportOptions(
          applyRelayConnections: true,
          applyPrivateCaCerts: true,
          applyWallpaper: true,
        ),
      );
      expect(applied.caCertsInstalled, equals(0));
      expect(applied.wallpaperImported, isFalse);
      expect(loadStoredPreferences(storageWeb).audioMuted, isTrue);
      expect(<String>[
        for (final w in applied.warnings) w.code,
      ], containsAll(<String>['web_ca_skipped', 'wallpaper_import_skipped']));
    });
  });
}
