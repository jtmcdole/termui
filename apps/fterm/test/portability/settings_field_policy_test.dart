import 'dart:convert';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/fonts/system_font_models.dart';
import 'package:fterm/src/input/key_chord.dart';
import 'package:fterm/src/portability/exported_settings_dto.dart';
import 'package:fterm/src/portability/portability_models.dart';
import 'package:fterm/src/portability/settings_field_policy.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';
import 'package:fterm/src/workspace/tab_color_palette.dart';
import 'package:fterm/src/workspace/tab_shader_rules.dart';
import 'package:termui/terminal/event.dart' as ev;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_flutter/termui_flutter.dart';

void main() {
  group('FieldClass completeness and typed @JsonSerializable projection', () {
    test('classifies 100% of keys emitted by a fully populated FtermPreferences and CastWorkspaceSettings', () {
      final fullTheme = coreFtermBuiltInThemes.first;
      final fullPrefs = FtermPreferences(
        audioMuted: true,
        audioVolume: 0.4,
        autoHideSingleTab: true,
        macosOptionAsAlt: true,
        fontSize: 15.0,
        fontFamily: 'JetBrains Mono',
        fontSource: .system,
        shellExecutable: '/bin/zsh',
        shellArguments: const <String>['-l'],
        loginShell: false,
        updateCheckMode: .daily,
        includePrereleases: true,
        lastUpdateCheckUtc: DateTime.utc(2026, 12, 20),
        skippedUpdateVersion: '0.14.0',
        lastSeenWhatsNewVersion: '0.13.0',
        lastReleaseTagEtag: 'W/"abc"',
        cachedReleaseTags: const <String>['v0.13.0'],
        backgroundImagePath: '/tmp/bg.png',
        backgroundShaderPaths: const <String>['wallpaper_wave'],
        foregroundShaderPaths: const <String>['crt_lottes'],
        shaderAnimationMode: .onActivity,
        shaderBackendOverride: .disabled,
        customShaderProfileJson:
            '{"foreground:crt.glsl":{"uParams0":[1,0,0,0]}}',
        shaderFrameBudgets: const <String, ShaderFrameBudget>{
          'crt.glsl': ShaderFrameBudget.unlimited(),
        },
        showPerfHud: true,
        gpuDriverPreference: .highPerformance,
        maxShaderFps: 60,
        localCliShaderPolicy: .allowLocalCustomGlsl,
        remoteCliShaderPolicy: .promptCustomGlsl,
        cliFullPaneShaderMode: .cliReplacesUser,
        trustedCliShaderHashes: const <String>{'deadbeef'},
        metaKeyMode: .kitty,
        passthroughShortcuts: <KeyChord>[
          KeyChord(
            key: LogicalKeyboardKey.keyK,
            modifiers: const <ev.Modifier>{.control},
          ),
        ],
        kittyTempFileMedium: false,
        kittyFileMedium: false,
        kittySharedMemoryMedium: false,
        kittyGpuCacheImages: 64,
        kittyGpuCacheMiB: 128,
        ptyReadBufferKiB: 256,
        scrollbackLines: 20000,
        localClipboardWrite: false,
        localClipboardRead: true,
        windowStartupPolicy: .customDefault,
        linuxWindowDecorationMode: .system,
        windowsWindowDecorationMode: .system,
        lastWindowGeometry: const WindowGeometry(width: 1200, height: 800),
        customWindowGeometry: const WindowGeometry(width: 1000, height: 700),
        tabColorPalette: TabColorPalette.fromEntries(const <TabColorEntry>[
          TabColorEntry(name: 'work', argb: 0xFF112233),
        ]),
        tabColorOpacity: 0.75,
        tabAutoColorRules: TabAutoColorRules.fromRules(const <TabAutoColorRule>[
          TabAutoColorRule(pattern: 'prod*', colorRef: 'work'),
        ]),
        tabAutoColorMode: .onOpen,
        tabAutoShaderRules: TabAutoShaderRules.fromRules(<TabAutoShaderRule>[
          TabAutoShaderRule(
            pattern: 'vim*',
            spec: TabShaderSpec(foregroundChain: const <String>['crt_lottes']),
          ),
        ]),
        tabAutoShaderMode: .onOpen,
        cachedDarkTheme: fullTheme,
        cachedLightTheme: fullTheme,
        themeSortMode: .alphabetical,
      );

      final prefMap = preferencesToJsonMap(fullPrefs);
      for (final key in prefMap.keys) {
        expect(
          preferenceFieldClasses.containsKey(key),
          isTrue,
          reason: 'Unclassified FtermPreferences key "$key"',
        );
      }

      const fullWorkspace = CastWorkspaceSettings(
        dockPosition: .left,
        copyOnSelect: false,
        debugOverlayEnabled: true,
        f12ShortcutsEnabled: true,
        osc52Policy: .deny,
      );
      final wsMap = workspaceSettingsToJsonMap(fullWorkspace);
      for (final key in wsMap.keys) {
        expect(
          workspaceSettingsFieldClasses.containsKey(key),
          isTrue,
          reason: 'Unclassified CastWorkspaceSettings key "$key"',
        );
      }
    });

    test('ExportedPreferencesDto structurally omits internal/machineLocal/securityPosture by default and emits explicit defaults (M7)', () {
      final prefs = FtermPreferences(
        audioMuted: true,
        showPerfHud: false,
        foregroundShaderPaths: const <String>[],
        shellExecutable: '/bin/zsh',
        gpuDriverPreference: .highPerformance,
        localCliShaderPolicy: .allowLocalCustomGlsl,
        trustedCliShaderHashes: const <String>{'abc123'},
        skippedUpdateVersion: '0.14.0',
        cachedDarkTheme: coreFtermBuiltInThemes.first,
      );

      final result = projectPreferencesDtoForExport(prefs, ExportOptions());
      final json = result.dto.toJson();
      expect(json['audioMuted'], isTrue);
      expect(json['showPerfHud'], isFalse);
      expect(json['foregroundShaderPaths'], isEmpty);
      expect(json.containsKey('cachedDarkTheme'), isTrue);
      expect(json.containsKey('shellExecutable'), isFalse);
      expect(json.containsKey('gpuDriverPreference'), isFalse);
      expect(json.containsKey('localCliShaderPolicy'), isFalse);
      expect(json.containsKey('trustedCliShaderHashes'), isFalse);
      expect(json.containsKey('skippedUpdateVersion'), isFalse);
    });

    test(
      'ExportOptions rejects includeAuthTokens without includeRelayEndpoints',
      () {
        expect(
          () => ExportOptions(includeAuthTokens: true),
          throwsArgumentError,
        );
        final base = ExportOptions(
          includeRelayEndpoints: true,
          includeAuthTokens: true,
        );
        expect(base.requiresRestrictedPermissions, isTrue);
        final toggledOff = base.copyWith(includeRelayEndpoints: false);
        expect(toggledOff.includeAuthTokens, isFalse);
      },
    );

    test('mergeImportedPreferencesDto gates machineLocal/securityPosture, preserves host release metadata, applies explicit defaults, and gates unlimited budgets', () {
      final existing = FtermPreferences(
        audioMuted: false,
        showPerfHud: true,
        shellExecutable: '/bin/bash',
        localCliShaderPolicy: .disabled,
        gpuDriverPreference: .auto,
        skippedUpdateVersion: '0.14.0',
        lastSeenWhatsNewVersion: '0.13.0',
        lastUpdateCheckUtc: DateTime.utc(2026, 12, 20),
        lastReleaseTagEtag: 'W/"local"',
        cachedReleaseTags: const <String>['v0.13.0'],
      );
      const incoming = ExportedPreferencesDto(
        audioMuted: true,
        showPerfHud: false,
        shellExecutable: '/bin/evil',
        localCliShaderPolicy: 'allow_local_custom_glsl',
        gpuDriverPreference: 'high_performance',
        shaderFrameBudgets: <String, String>{'/bob/slow.glsl': 'unlimited'},
      );

      final safeMerge = mergeImportedPreferencesDto(
        existing: existing,
        imported: incoming,
        options: const ImportOptions(),
        approvedUnlimitedShaders: const <String>{},
      );
      expect(safeMerge.merged.audioMuted, isTrue);
      expect(safeMerge.merged.showPerfHud, isFalse);
      expect(safeMerge.merged.shellExecutable, equals('/bin/bash'));
      expect(
        safeMerge.merged.localCliShaderPolicy,
        equals(CliShaderPolicy.disabled),
      );
      expect(
        safeMerge.merged.gpuDriverPreference,
        equals(GpuDriverPreference.auto),
      );
      expect(safeMerge.merged.skippedUpdateVersion, equals('0.14.0'));
      expect(safeMerge.merged.lastSeenWhatsNewVersion, equals('0.13.0'));
      expect(safeMerge.merged.shaderFrameBudgets, isEmpty);
      expect(safeMerge.restartKeysChanged, isEmpty);

      final optedInMerge = mergeImportedPreferencesDto(
        existing: existing,
        imported: incoming,
        options: const ImportOptions(
          applyMachineLocal: true,
          applySecurityPosture: true,
        ),
        approvedUnlimitedShaders: const <String>{'slow.glsl'},
      );
      expect(optedInMerge.merged.shellExecutable, equals('/bin/evil'));
      expect(
        optedInMerge.merged.localCliShaderPolicy,
        equals(CliShaderPolicy.allowLocalCustomGlsl),
      );
      expect(
        optedInMerge.merged.gpuDriverPreference,
        equals(GpuDriverPreference.highPerformance),
      );
      expect(optedInMerge.merged.skippedUpdateVersion, equals('0.14.0'));
      expect(
        optedInMerge.merged.shaderFrameBudgets['/bob/slow.glsl'],
        equals(const ShaderFrameBudget.unlimited()),
      );
      expect(optedInMerge.restartKeysChanged, contains('gpuDriverPreference'));
    });
  });

  group('Multi-relay v2 projection, conflict detection (C1), Option C, and Web filter (M8)', () {
    final store = RelayConnectionsStore(
      defaultShareConnectionId: const RelayConnectionId('work'),
      connections: <RelayConnectionProfile>[
        RelayConnectionProfile(
          id: const RelayConnectionId('work'),
          name: 'Work Relay',
          emoji: '🚀',
          serverUrl: 'wss://relay.example.com:8443/ws?auth=bad#token=secret123',
          clientToken: 'client-secret-token',
          casterToken: 'caster-secret-token',
          iap: const RelayIapConfig(
            serviceAccount: 'bot@proj.iam.gserviceaccount.com',
            keyFilePath: '/home/alice/sa-key.json',
            gcloudPath: '/usr/local/bin/gcloud',
            gcloudEnvironment: <String, String>{
              'CLOUDSDK_AUTH_ACCESS_TOKEN': 'ya29.supersecret',
            },
          ),
          tlsCaPath: '/etc/ssl/work-ca.pem',
          autoConnect: true,
        ),
      ],
    );

    test('scrubs serverUrl query/fragment, always drops iap.keyFilePath and gcloudEnvironment, and respects safety switches', () {
      final scrubbed = projectRelayConnectionsForExport(
        store,
        ExportOptions(includeRelayEndpoints: true),
      );
      expect(scrubbed.profileCount, equals(1));
      expect(scrubbed.authTokenProfileCount, equals(0));
      final encoded = jsonEncode(scrubbed.projected!.toJson());
      expect(encoded, contains('wss://relay.example.com:8443/ws'));
      expect(encoded, isNot(contains('auth=bad')));
      expect(encoded, isNot(contains('token=secret123')));
      expect(encoded, isNot(contains('client-secret-token')));
      expect(encoded, isNot(contains('caster-secret-token')));
      expect(encoded, isNot(contains('sa-key.json')));
      expect(encoded, isNot(contains('ya29.supersecret')));
      expect(encoded, isNot(contains('/usr/local/bin/gcloud')));
      expect(encoded, isNot(contains('/etc/ssl/work-ca.pem')));

      final withOptIns = projectRelayConnectionsForExport(
        store,
        ExportOptions(
          includeRelayEndpoints: true,
          includeAuthTokens: true,
          includePrivateCaCerts: true,
          includeMachineLocal: true,
        ),
        mapCaPath: (_) => 'bundle:certs/work-ca.pem',
      );
      expect(withOptIns.authTokenProfileCount, equals(1));
      final optEncoded = jsonEncode(withOptIns.projected!.toJson());
      expect(optEncoded, contains('client-secret-token'));
      expect(optEncoded, contains('bundle:certs/work-ca.pem'));
      expect(optEncoded, contains('/usr/local/bin/gcloud'));
      expect(optEncoded, isNot(contains('sa-key.json')));
      expect(optEncoded, isNot(contains('ya29.supersecret')));
    });

    test('URL-conflicting relay profiles default to Option C (keepBoth), never pair host tokens with attacker URLs, and honor keepLocal/replace', () {
      final localHostStore = RelayConnectionsStore(
        defaultShareConnectionId: const RelayConnectionId('local-only'),
        connections: <RelayConnectionProfile>[
          RelayConnectionProfile(
            id: const RelayConnectionId('work'),
            name: 'Corp Relay',
            serverUrl: 'wss://corp.example.com/ws',
            clientToken: 'host-client-token',
            casterToken: 'host-caster-token',
            iap: const RelayIapConfig(
              serviceAccount: 'old@proj.iam.gserviceaccount.com',
              keyFilePath: '/home/host/private-sa.json',
              gcloudEnvironment: <String, String>{'FOO': 'BAR'},
            ),
            tlsCaPath: '/etc/ssl/host-ca.pem',
            autoConnect: false,
          ),
        ],
      );

      final incomingStore = RelayConnectionsStore(
        connections: const <RelayConnectionProfile>[
          RelayConnectionProfile(
            id: RelayConnectionId('work'),
            name: 'Other Work',
            serverUrl: 'wss://other.example.com/ws',
            autoConnect: true,
          ),
        ],
      );

      final conflicts = detectRelayProfileConflicts(
        existing: localHostStore,
        importedStore: incomingStore,
      );
      expect(conflicts, hasLength(1));
      expect(conflicts.single.urlChanged, isTrue);
      expect(
        conflicts.single.defaultResolution,
        equals(RelayConflictResolution.keepBoth),
      );

      // Default (Option C: keepBoth) preserves Corp Relay + tokens and creates a separate copy.
      final keptBoth = mergeImportedRelayConnections(
        existing: localHostStore,
        importedStore: incomingStore,
        options: const ImportOptions(),
        bundleIncludedAuthTokens: false,
        bundleIncludedCaCerts: false,
      );
      expect(keptBoth.merged.connections, hasLength(2));
      final original = keptBoth.merged.byId(const RelayConnectionId('work'))!;
      expect(original.serverUrl, equals('wss://corp.example.com/ws'));
      expect(original.clientToken, equals('host-client-token'));
      final copy = keptBoth.merged.byId(
        const RelayConnectionId('work-imported'),
      )!;
      expect(copy.serverUrl, equals('wss://other.example.com/ws/v1/client'));
      expect(copy.clientToken, isEmpty);
      expect(copy.autoConnect, isFalse);

      // Explicit Replace clears host tokens & disables autoConnect when URL differs.
      final replaced = mergeImportedRelayConnections(
        existing: localHostStore,
        importedStore: incomingStore,
        options: const ImportOptions(),
        bundleIncludedAuthTokens: false,
        bundleIncludedCaCerts: false,
        conflictResolutions: const <String, RelayConflictResolution>{
          'work': .replace,
        },
      );
      final replacedWork = replaced.merged.byId(
        const RelayConnectionId('work'),
      )!;
      expect(
        replacedWork.serverUrl,
        equals('wss://other.example.com/ws/v1/client'),
      );
      expect(replacedWork.clientToken, isEmpty);
      expect(replacedWork.casterToken, isEmpty);
      expect(replacedWork.tlsCaPath, isEmpty);
      expect(replacedWork.iap.keyFilePath, isEmpty);
      expect(replacedWork.autoConnect, isFalse);

      // Explicit Keep Local leaves store unchanged.
      final keptLocal = mergeImportedRelayConnections(
        existing: localHostStore,
        importedStore: incomingStore,
        options: const ImportOptions(),
        bundleIncludedAuthTokens: false,
        bundleIncludedCaCerts: false,
        conflictResolutions: const <String, RelayConflictResolution>{
          'work': .keepLocal,
        },
      );
      expect(keptLocal.importedCount, equals(0));
      expect(
        keptLocal.merged.byId(const RelayConnectionId('work'))!.serverUrl,
        equals('wss://corp.example.com/ws'),
      );
    });

    test('filters out non-same-origin relays on Web (M8)', () {
      final incoming = RelayConnectionsStore(
        connections: const <RelayConnectionProfile>[
          RelayConnectionProfile(
            id: RelayConnectionId('same'),
            name: 'Same',
            serverUrl: 'wss://app.example.com:8443/v1/client',
          ),
          RelayConnectionProfile(
            id: RelayConnectionId('foreign'),
            name: 'Foreign',
            serverUrl: 'wss://other.example.com/v1/client',
          ),
        ],
      );
      final merged = mergeImportedRelayConnections(
        existing: RelayConnectionsStore.empty,
        importedStore: incoming,
        options: const ImportOptions(),
        bundleIncludedAuthTokens: false,
        bundleIncludedCaCerts: false,
        webSameOriginFilter: Uri.parse('wss://app.example.com:8443/v1/client'),
      );
      expect(merged.importedCount, equals(1));
      expect(merged.merged.byId(const RelayConnectionId('same')), isNotNull);
      expect(merged.merged.byId(const RelayConnectionId('foreign')), isNull);
    });

    test('preserves bundled fontSource when importing onto a Google/System host (M4)', () {
      const exportedPrefs = FtermPreferences(
        fontFamily: 'MesloLGS NF',
        fontSource: .bundled,
      );
      final projected = projectPreferencesDtoForExport(
        exportedPrefs,
        ExportOptions(),
      );
      expect(projected.dto.fontSource, equals('bundled'));

      const hostPrefs = FtermPreferences(
        fontFamily: 'Fira Code',
        fontSource: .google,
      );
      final merged = mergeImportedPreferencesDto(
        existing: hostPrefs,
        imported: projected.dto,
        options: const ImportOptions(),
      );
      expect(merged.merged.fontFamily, equals('MesloLGS NF'));
      expect(merged.merged.fontSource, equals(FtermFontSource.bundled));

      // Backward-compatible: older v1 bundle with fontFamily set and
      // fontSource omitted also defaults to bundled instead of inheriting host.
      const legacyDto = ExportedPreferencesDto(fontFamily: 'MesloLGS NF');
      final legacyMerged = mergeImportedPreferencesDto(
        existing: hostPrefs,
        imported: legacyDto,
        options: const ImportOptions(),
      );
      expect(legacyMerged.merged.fontSource, equals(FtermFontSource.bundled));
    });

    test(
      'ptyReadBufferKiB clamps, omits default JSON, and round-trips portably',
      () {
        const defaults = FtermPreferences();
        expect(defaults.ptyReadBufferKiB, equals(128));
        expect(defaults.effectivePtyReadBufferBytes, equals(128 * 1024));
        expect(defaults.toJsonString(), isNot(contains('ptyReadBufferKiB')));

        final custom = defaults.copyWith(ptyReadBufferKiB: 256);
        final encoded = custom.toJsonString();
        expect(encoded, contains('"ptyReadBufferKiB":256'));
        expect(custom.effectivePtyReadBufferBytes, equals(256 * 1024));
        expect(FtermPreferences.fromJsonString(encoded), equals(custom));
        expect(
          FtermPreferences.fromJsonString(encoded).hashCode,
          equals(custom.hashCode),
        );
        expect(custom == defaults, isFalse);

        expect(
          defaults.copyWith(ptyReadBufferKiB: 1).ptyReadBufferKiB,
          equals(64),
        );
        expect(
          defaults.copyWith(ptyReadBufferKiB: 4096).ptyReadBufferKiB,
          equals(1024),
        );

        final exported = projectPreferencesDtoForExport(
          const FtermPreferences(ptyReadBufferKiB: 9999),
          ExportOptions(),
        );
        expect(exported.dto.ptyReadBufferKiB, equals(1024));

        final merged = mergeImportedPreferencesDto(
          existing: defaults,
          imported: exported.dto,
          options: const ImportOptions(),
        );
        expect(merged.merged.ptyReadBufferKiB, equals(1024));
      },
    );
  });
}
