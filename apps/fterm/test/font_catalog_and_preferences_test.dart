import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/audio/fterm_audio_controller.dart';
import 'package:fterm/src/automation/automation_models.dart';
import 'package:fterm/src/automation/automation_router.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/fonts/font_catalog_controller.dart';
import 'package:fterm/src/fonts/google_font_service.dart';
import 'package:fterm/src/fonts/package_google_font_service.dart';
import 'package:fterm/src/fonts/system_font_models.dart';
import 'package:fterm/src/fonts/system_font_service.dart';
import 'package:fterm/src/fterm_app.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/workspace/fterm_workspace_controller.dart';
import 'package:fterm/src/workspace/local_host_driver_stub.dart' as stub_host;
import 'package:google_fonts/google_fonts_lite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart' show SessionId;
import 'package:termui_flutter/termui_flutter.dart';

final class _MemorySettingsStorage implements SettingsStorage {
  final Map<String, String> values = <String, String>{};

  @override
  String? getItem(String key) => values[key];

  @override
  void setItem(String key, String value) {
    values[key] = value;
  }
}

final class _FakeSystemFontService implements SystemFontService {
  int listCalls = 0;
  Completer<({List<FontCatalogEntry> fonts, bool osDiscoverySupported})>?
  pendingGate;
  List<FontCatalogEntry> fonts = const [
    FontCatalogEntry(family: 'Fira Code', source: .system, isMonospace: true),
    FontCatalogEntry(
      family: 'Cascadia Mono',
      source: .system,
      isMonospace: true,
    ),
    FontCatalogEntry(family: 'Arial', source: .system, isMonospace: false),
  ];
  bool osDiscoverySupported = true;
  Object? nextError;

  @override
  Future<({List<FontCatalogEntry> fonts, bool osDiscoverySupported})>
  listFonts() async {
    listCalls++;
    if (pendingGate case final gate?) {
      return gate.future;
    }
    if (nextError case final error?) {
      throw error;
    }
    return (fonts: fonts, osDiscoverySupported: osDiscoverySupported);
  }
}

final class _FakeGoogleFontService implements GoogleFontService {
  final List<FontCatalogEntry> catalog = const [
    FontCatalogEntry(
      family: 'JetBrains Mono',
      source: .google,
      isMonospace: true,
    ),
    FontCatalogEntry(family: 'Inter', source: .google, isMonospace: false),
  ];
  final Map<String, Completer<ResolvedTerminalFont>> pendingByFamily = {};
  final List<String> requestedFamilies = [];
  Object? nextError;

  @override
  List<FontCatalogEntry> listAvailableFonts() => catalog;

  @override
  Future<ResolvedTerminalFont> loadFamily(String family) async {
    requestedFamilies.add(family);
    if (pendingByFamily[family] case final gate?) {
      return gate.future;
    }
    if (nextError case final error?) {
      throw error;
    }
    final exists = catalog.any((e) => e.family == family);
    if (!exists) {
      throw GoogleFontLoadException(
        family: family,
        kind: .notFound,
        message: 'Unknown Google Font "$family".',
      );
    }
    final prefix = family.replaceAll(' ', '');
    return ResolvedTerminalFont(
      displayFamily: family,
      source: .google,
      primaryFontFamily: '${prefix}_regular',
      fontFamilyByVariant: <GlyphStyleVariant, String>{
        .regular: '${prefix}_regular',
        .bold: '${prefix}_700',
        .italic: '${prefix}_italic',
        .boldItalic: '${prefix}_700italic',
      },
    );
  }
}

final class _FakeSystemFontsNotifier extends ChangeNotifier {
  void triggerChange() => notifyListeners();
}

FtermWorkspaceController _createTestWorkspace({
  required _MemorySettingsStorage storage,
  _FakeSystemFontService? systemFontService,
  _FakeGoogleFontService? googleFontService,
}) {
  final controller = StreamChannelController<Uint8List>();
  final transport = WsClientTransport(
    serverUri: CastLaunchConfig.defaultServerUri,
    token: 'test-token',
    channelFactory: () async => controller.foreign,
  );
  final repository = CastClientRepository(transport: transport);
  final audio = FtermAudioController();
  return FtermWorkspaceController(
    launchConfig: CastLaunchConfig(promptForConnection: false),
    repository: repository,
    localHostDriver: stub_host.createPlatformLocalHostDriver(),
    audioController: audio,
    storage: storage,
    resizeDebounce: Duration.zero,
    systemFontService: systemFontService,
    googleFontService: googleFontService,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Font models, sanitization & FtermPreferences', () {
    test('sanitizeFontFamily strips control chars, trims, caps at 128 chars, and returns null on blank', () {
      expect(sanitizeFontFamily(null), isNull);
      expect(sanitizeFontFamily('   \x00\n\t\x7F  '), isNull);
      expect(
        sanitizeFontFamily('  JetBrains\x07 Mono\x1B  '),
        equals('JetBrains Mono'),
      );
      final overLong = 'A' * 150;
      expect(sanitizeFontFamily(overLong), hasLength(128));
      // Surrogate pair safe truncation at 128 scalar values.
      final emojiRun = '${'A' * 127}🚀Z';
      final truncated = sanitizeFontFamily(emojiRun)!;
      expect(truncated.runes.length, equals(128));
      expect(truncated.endsWith('🚀'), isTrue);
    });

    test('FtermPreferences persists fontFamily/fontSource cleanly and omits defaults', () {
      const defaults = FtermPreferences.defaults;
      expect(defaults.fontFamily, isNull);
      expect(defaults.fontSource, equals(FtermFontSource.bundled));
      expect(defaults.effectiveFontFamily, equals(castPrimaryFontFamily));

      final defaultJson =
          jsonDecode(defaults.toJsonString()) as Map<Object?, Object?>;
      expect(defaultJson.containsKey('fontFamily'), isFalse);
      expect(defaultJson.containsKey('fontSource'), isFalse);

      final custom = defaults.copyWith(
        fontFamily: '  Fira\x00 Code  ',
        fontSource: .system,
      );
      expect(custom.fontFamily, equals('Fira Code'));
      expect(custom.fontSource, equals(FtermFontSource.system));
      expect(custom.effectiveFontFamily, equals('Fira Code'));

      final encoded = custom.toJsonString();
      final decoded = FtermPreferences.fromJsonString(encoded);
      expect(decoded, equals(custom));
      expect(decoded.hashCode, equals(custom.hashCode));

      // Unknown fontSource falls back to bundled; blank fontFamily clears source to bundled.
      final unknownSource = FtermPreferences.fromJsonString(
        '{"fontFamily":"Menlo","fontSource":"alien"}',
      );
      expect(unknownSource.fontFamily, equals('Menlo'));
      expect(unknownSource.fontSource, equals(FtermFontSource.bundled));

      final blankFamily = FtermPreferences.fromJsonString(
        '{"fontFamily":"   ","fontSource":"google"}',
      );
      expect(blankFamily.fontFamily, isNull);
      expect(blankFamily.fontSource, equals(FtermFontSource.bundled));

      final cleared = custom.copyWith(clearFontFamily: true);
      expect(cleared.fontFamily, isNull);
      expect(cleared.fontSource, equals(FtermFontSource.bundled));

      final googlePrefs = defaults.copyWith(
        fontFamily: 'JetBrains Mono',
        fontSource: .google,
      );
      final blankCopy = googlePrefs.copyWith(fontFamily: '   ');
      expect(blankCopy.fontFamily, isNull);
      expect(blankCopy.fontSource, equals(FtermFontSource.bundled));

      final clearedWithSource = googlePrefs.copyWith(
        clearFontFamily: true,
        fontSource: .google,
      );
      expect(clearedWithSource.fontFamily, isNull);
      expect(clearedWithSource.fontSource, equals(FtermFontSource.bundled));
    });

    test('model equality, hashCode, and toString contracts are consistent', () {
      const entryA = FontCatalogEntry(
        family: 'Fira Code',
        source: .system,
        isMonospace: true,
      );
      const entryB = FontCatalogEntry(
        family: 'Fira Code',
        source: .system,
        isMonospace: true,
      );
      expect(entryA, equals(entryB));
      expect(entryA.hashCode, equals(entryB.hashCode));
      expect(entryA.toString(), contains('Fira Code'));

      const resolved = ResolvedTerminalFont(
        displayFamily: 'JetBrains Mono',
        source: .google,
        primaryFontFamily: 'JetBrainsMono_regular',
        fontFamilyByVariant: {.regular: 'JetBrainsMono_regular'},
      );
      expect(resolved.toString(), contains('JetBrainsMono_regular'));

      const idleA = FontLoadState.idle();
      const idleB = FontLoadIdle();
      expect(idleA, equals(idleB));
      expect(idleA.hashCode, equals(idleB.hashCode));

      const loadingA = FontLoadState.loading(family: 'Fira Code');
      const loadingB = FontLoadLoading(family: 'Fira Code');
      expect(loadingA, equals(loadingB));
      expect(loadingA.hashCode, equals(loadingB.hashCode));

      const errA = FontLoadState.error(
        family: 'Fira Code',
        message: 'offline',
        isRetryable: true,
      );
      const errB = FontLoadError(
        family: 'Fira Code',
        message: 'offline',
        isRetryable: true,
      );
      expect(errA, equals(errB));
      expect(errA.hashCode, equals(errB.hashCode));

      const loadEx = GoogleFontLoadException(
        family: 'Fira Code',
        kind: .networkOrCache,
        message: 'offline',
      );
      expect(loadEx.toString(), contains('networkOrCache'));
    });
  });

  group('resolveCastFontFallbackChain & catalog helpers', () {
    test('keeps Cascadia Mono ahead of Nerd Font & emoji across all platforms and deduplicates primaryFamily', () {
      expect(
        resolveCastFontFallbackChain(
          'Cascadia Mono',
          platform: TargetPlatform.windows,
          isWeb: false,
        ),
        equals(['MesloLGS NF', 'Symbols Nerd Font Mono', 'Segoe UI Emoji']),
      );
      expect(
        resolveCastFontFallbackChain(
          'MesloLGS NF',
          platform: TargetPlatform.macOS,
          isWeb: false,
        ),
        equals([
          'Cascadia Mono',
          'Symbols Nerd Font Mono',
          'Apple Color Emoji',
        ]),
      );
      expect(
        resolveCastFontFallbackChain(
          'Fira Code',
          platform: TargetPlatform.linux,
          isWeb: false,
        ),
        equals([
          'Cascadia Mono',
          'MesloLGS NF',
          'Symbols Nerd Font Mono',
          'Noto Color Emoji',
        ]),
      );
      expect(
        resolveCastFontFallbackChain(
          'JetBrainsMono_regular',
          platform: TargetPlatform.windows,
          isWeb: true,
        ),
        equals([
          'Cascadia Mono',
          'MesloLGS NF',
          'Symbols Nerd Font Mono',
          'Noto Color Emoji',
        ]),
      );
      expect(
        resolveCastFontFallbackChain(
          'Symbols Nerd Font Mono',
          platform: TargetPlatform.linux,
          isWeb: false,
        ),
        equals(['Cascadia Mono', 'MesloLGS NF', 'Noto Color Emoji']),
      );
    });

    test('mergeFontCatalog deduplicates bundled over system and filterFontCatalog filters by source/query/monospace', () {
      final merged = mergeFontCatalog(
        bundled: const [
          FontCatalogEntry(
            family: 'Cascadia Mono',
            source: .bundled,
            isMonospace: true,
          ),
          FontCatalogEntry(
            family: 'MesloLGS NF',
            source: .bundled,
            isMonospace: true,
          ),
        ],
        system: const [
          FontCatalogEntry(
            family: 'Cascadia Mono',
            source: .system,
            isMonospace: true,
          ),
          FontCatalogEntry(
            family: 'Fira Code',
            source: .system,
            isMonospace: false,
          ),
          FontCatalogEntry(
            family: 'Fira Code',
            source: .system,
            isMonospace: true,
          ),
          FontCatalogEntry(
            family: 'Arial',
            source: .system,
            isMonospace: false,
          ),
        ],
        google: const [
          FontCatalogEntry(
            family: 'JetBrains Mono',
            source: .google,
            isMonospace: true,
          ),
          FontCatalogEntry(
            family: 'Inter',
            source: .google,
            isMonospace: false,
          ),
        ],
      );
      expect(merged.where((e) => e.family == 'Cascadia Mono'), hasLength(1));
      expect(
        filterFontCatalog(merged, monospaceOnly: true).map((e) => e.family),
        equals(['Cascadia Mono', 'MesloLGS NF', 'Fira Code', 'JetBrains Mono']),
      );
      expect(
        filterFontCatalog(
          merged,
          monospaceOnly: false,
          sourceFilter: .system,
        ).map((e) => e.family),
        equals(['Arial', 'Fira Code']),
      );
      expect(
        filterFontCatalog(merged, query: 'jet', monospaceOnly: true),
        equals([
          const FontCatalogEntry(
            family: 'JetBrains Mono',
            source: .google,
            isMonospace: true,
          ),
        ]),
      );
    });
  });

  group('FontCatalogController', () {
    test('defers OS font scan until ensureLoaded, deduplicates concurrent calls, and invalidates on systemFonts change', () async {
      final sys = _FakeSystemFontService();
      final google = _FakeGoogleFontService();
      final sysNotifier = _FakeSystemFontsNotifier();
      addTearDown(sysNotifier.dispose);

      final catalog = FontCatalogController(
        systemFontService: sys,
        googleFontService: google,
        systemFontsListenable: sysNotifier,
      );
      addTearDown(catalog.dispose);

      // Lazy: zero OS calls on construction.
      expect(sys.listCalls, equals(0));
      expect(catalog.hasLoadedSystemFonts, isFalse);

      // Concurrent ensureLoaded() coalesces to one listFonts() call.
      final gate =
          Completer<
            ({List<FontCatalogEntry> fonts, bool osDiscoverySupported})
          >();
      sys.pendingGate = gate;
      final f1 = catalog.ensureLoaded();
      final f2 = catalog.ensureLoaded();
      expect(sys.listCalls, equals(1));
      expect(catalog.isDiscoveringSystemFonts, isTrue);

      gate.complete((fonts: sys.fonts, osDiscoverySupported: true));
      await [f1, f2].wait;
      sys.pendingGate = null;

      expect(catalog.hasLoadedSystemFonts, isTrue);
      expect(catalog.isDiscoveringSystemFonts, isFalse);
      expect(catalog.osDiscoverySupported, isTrue);
      expect([
        for (final e in catalog.entries) e.family,
      ], contains('Fira Code'));
      await catalog.ensureLoaded();
      expect(sys.listCalls, equals(1));
      expect(catalog.isPersistedSystemFontMissing('Menlo', .system), isTrue);
      expect(
        catalog.isPersistedSystemFontMissing('Fira Code', .system),
        isFalse,
      );

      // systemFonts notification triggers refresh once already loaded.
      sys.fonts = const [
        FontCatalogEntry(family: 'Menlo', source: .system, isMonospace: true),
      ];
      sysNotifier.triggerChange();
      await pumpEventQueue();
      expect(sys.listCalls, equals(2));
      expect(catalog.isPersistedSystemFontMissing('Menlo', .system), isFalse);
      // Bundled fonts saved with .system source never falsely report missing.
      expect(
        catalog.isPersistedSystemFontMissing('MesloLGS NF', .system),
        isFalse,
      );
      expect(
        catalog.isPersistedSystemFontMissing('cascadia mono', .system),
        isFalse,
      );

      // Mid-discovery systemFonts notifications coalesce into one trailing refresh.
      final midGate1 =
          Completer<
            ({List<FontCatalogEntry> fonts, bool osDiscoverySupported})
          >();
      final midGate2 =
          Completer<
            ({List<FontCatalogEntry> fonts, bool osDiscoverySupported})
          >();
      sys.pendingGate = midGate1;
      final refreshFuture = catalog.refreshSystemFonts();
      expect(sys.listCalls, equals(3));
      sysNotifier.triggerChange();
      sysNotifier.triggerChange();
      expect(sys.listCalls, equals(3));

      sys.pendingGate = midGate2;
      midGate1.complete((fonts: sys.fonts, osDiscoverySupported: true));
      await refreshFuture;
      await pumpEventQueue();
      expect(sys.listCalls, equals(4));
      midGate2.complete((fonts: sys.fonts, osDiscoverySupported: true));
      await pumpEventQueue();
      sys.pendingGate = null;

      // OS discovery failure preserves catalog and clears discovering flag.
      sys.nextError = StateError('DirectWrite unavailable');
      await catalog.refreshSystemFonts();
      expect(catalog.isDiscoveringSystemFonts, isFalse);
      expect([for (final e in catalog.entries) e.family], contains('Menlo'));
      sys.nextError = null;

      // systemFonts notifications are ignored when osDiscoverySupported is false.
      final unsupportedCalls = sys.listCalls;
      final unsupportedGate =
          Completer<
            ({List<FontCatalogEntry> fonts, bool osDiscoverySupported})
          >();
      sys.pendingGate = unsupportedGate;
      final unsupportedFuture = catalog.refreshSystemFonts();
      unsupportedGate.complete((
        fonts: bundledFontCatalogEntries(),
        osDiscoverySupported: false,
      ));
      await unsupportedFuture;
      sys.pendingGate = null;
      expect(sys.listCalls, equals(unsupportedCalls + 1));
      sysNotifier.triggerChange();
      await pumpEventQueue();
      expect(sys.listCalls, equals(unsupportedCalls + 1));
    });

    test(
      'ignores systemFonts notifications while a Google Font load is in flight',
      () async {
        final sys = _FakeSystemFontService();
        final google = _FakeGoogleFontService();
        final sysNotifier = _FakeSystemFontsNotifier();
        addTearDown(sysNotifier.dispose);

        final catalog = FontCatalogController(
          systemFontService: sys,
          googleFontService: google,
          systemFontsListenable: sysNotifier,
        );
        addTearDown(catalog.dispose);

        await catalog.ensureLoaded();
        expect(sys.listCalls, equals(1));

        final googleGate = Completer<ResolvedTerminalFont>();
        google.pendingByFamily['Fira Code'] = googleGate;
        final selectFuture = catalog.selectFont('Fira Code', source: .google);
        sysNotifier.triggerChange();
        await pumpEventQueue();
        expect(sys.listCalls, equals(1));

        googleGate.complete(
          const ResolvedTerminalFont(
            displayFamily: 'Fira Code',
            source: .google,
            primaryFontFamily: 'FiraCode_regular',
          ),
        );
        await selectFuture;
      },
    );

    test('deduplicates concurrent Google Font loads, discards stale generations, and preserves previous font on offline error', () async {
      final sys = _FakeSystemFontService();
      final google = _FakeGoogleFontService();
      final catalog = FontCatalogController(
        systemFontService: sys,
        googleFontService: google,
      );
      addTearDown(catalog.dispose);

      // Offline failure preserves previous font and surfaces error state.
      google.nextError = const GoogleFontLoadException(
        family: 'JetBrains Mono',
        kind: .networkOrCache,
        message: 'Network unreachable',
      );
      await expectLater(
        () => catalog.selectFont('JetBrains Mono', source: .google),
        throwsA(isA<GoogleFontLoadException>()),
      );
      expect(
        catalog.resolvedTerminalFont,
        equals(ResolvedTerminalFont.defaultBundled),
      );
      expect(catalog.loadState, isA<FontLoadError>());
      expect((catalog.loadState as FontLoadError).isRetryable, isTrue);
      google.nextError = null;

      // In-flight deduplication for same family.
      google.requestedFamilies.clear();
      final gateA = Completer<ResolvedTerminalFont>();
      google.pendingByFamily['JetBrains Mono'] = gateA;
      final req1 = catalog.selectFont('JetBrains Mono', source: .google);
      final req2 = catalog.selectFont('JetBrains Mono', source: .google);
      expect(google.requestedFamilies, equals(['JetBrains Mono']));
      expect(catalog.loadState, isA<FontLoadLoading>());

      // Stale generation discarded if user switches to system font mid-load.
      final switched = await catalog.selectFont('Fira Code', source: .system);
      expect(switched?.displayFamily, equals('Fira Code'));
      expect(catalog.loadState, isA<FontLoadIdle>());

      gateA.complete(
        const ResolvedTerminalFont(
          displayFamily: 'JetBrains Mono',
          source: .google,
          primaryFontFamily: 'JetBrainsMono_regular',
          fontFamilyByVariant: {.regular: 'JetBrainsMono_regular'},
        ),
      );
      final res1 = await req1;
      final res2 = await req2;
      expect(res1, isNull);
      expect(res2, isNull);
      expect(catalog.resolvedTerminalFont.displayFamily, equals('Fira Code'));
      expect(catalog.resolvedTerminalFont.fontFamilyByVariant, isNull);

      // Generic (non-GoogleFontLoadException) errors are marked retryable.
      google.pendingByFamily.clear();
      google.nextError = StateError('Socket closed');
      await expectLater(
        () => catalog.selectFont('JetBrains Mono', source: .google),
        throwsStateError,
      );
      expect(catalog.loadState, isA<FontLoadError>());
      expect((catalog.loadState as FontLoadError).isRetryable, isTrue);
      google.nextError = null;

      // Blank family resets to defaultBundled.
      final blankReset = await catalog.selectFont('   ', source: .system);
      expect(blankReset, equals(ResolvedTerminalFont.defaultBundled));
      expect(
        catalog.resolvedTerminalFont,
        equals(ResolvedTerminalFont.defaultBundled),
      );
    });
  });

  group('Workspace lifecycle, startup hydration & Automation API', () {
    test('hydrates persisted Google Font asynchronously on startup and reconciles resetSettingsToDefaults and reloadSettingsFromStorage', () async {
      final storage = _MemorySettingsStorage();
      saveStoredPreferences(
        storage,
        const FtermPreferences(
          fontFamily: 'JetBrains Mono',
          fontSource: .google,
        ),
      );

      final sys = _FakeSystemFontService();
      final google = _FakeGoogleFontService();
      final hydrateGate = Completer<ResolvedTerminalFont>();
      google.pendingByFamily['JetBrains Mono'] = hydrateGate;

      final ws = _createTestWorkspace(
        storage: storage,
        systemFontService: sys,
        googleFontService: google,
      );
      addTearDown(ws.dispose);

      // Immediately renders with Cascadia Mono fallback; zero OS font scan at startup.
      expect(sys.listCalls, equals(0));
      expect(ws.effectiveFontFamily, equals('JetBrains Mono'));
      expect(ws.activeFontSource, equals(FtermFontSource.google));
      expect(
        ws.resolvedTerminalFont.primaryFontFamily,
        equals(castPrimaryFontFamily),
      );
      expect(ws.fontCatalog.loadState, isA<FontLoadLoading>());

      hydrateGate.complete(
        const ResolvedTerminalFont(
          displayFamily: 'JetBrains Mono',
          source: .google,
          primaryFontFamily: 'JetBrainsMono_regular',
          fontFamilyByVariant: <GlyphStyleVariant, String>{
            .regular: 'JetBrainsMono_regular',
            .bold: 'JetBrainsMono_700',
          },
        ),
      );
      await pumpEventQueue();

      expect(
        ws.resolvedTerminalFont.primaryFontFamily,
        equals('JetBrainsMono_regular'),
      );
      expect(
        ws.resolvedTerminalFont.fontFamilyByVariant,
        equals(const <GlyphStyleVariant, String>{
          .regular: 'JetBrainsMono_regular',
          .bold: 'JetBrainsMono_700',
        }),
      );
      expect(ws.fontCatalog.loadState, isA<FontLoadIdle>());

      // Re-syncing identical already-hydrated Google preferences is a no-op.
      ws.fontCatalog.syncFromPreferences(
        const FtermPreferences(
          fontFamily: 'JetBrains Mono',
          fontSource: .google,
        ),
      );
      expect(
        ws.resolvedTerminalFont.primaryFontFamily,
        equals('JetBrainsMono_regular'),
      );
      expect(ws.fontCatalog.loadState, isA<FontLoadIdle>());

      // Startup hydration offline failure surfaces FontLoadError and keeps fallback.
      google.pendingByFamily.clear();
      google.nextError = const GoogleFontLoadException(
        family: 'JetBrains Mono',
        kind: .networkOrCache,
        message: 'Offline',
      );
      final failedHydrateWs = _createTestWorkspace(
        storage: storage,
        systemFontService: sys,
        googleFontService: google,
      );
      addTearDown(failedHydrateWs.dispose);
      await pumpEventQueue();
      expect(
        failedHydrateWs.resolvedTerminalFont.primaryFontFamily,
        equals(castPrimaryFontFamily),
      );
      expect(failedHydrateWs.fontCatalog.loadState, isA<FontLoadError>());
      google.nextError = null;

      // Reset while a new Google Font load is in-flight cancels it and restores Cascadia Mono.
      final resetGate = Completer<ResolvedTerminalFont>();
      google.pendingByFamily['Fira Code'] = resetGate;
      final inFlightSelect = ws.selectFont('Fira Code', source: .google);
      expect(ws.fontCatalog.loadState, isA<FontLoadLoading>());

      ws.resetSettingsToDefaults();
      expect(ws.effectiveFontFamily, equals(castPrimaryFontFamily));
      expect(ws.activeFontSource, equals(FtermFontSource.bundled));
      expect(
        ws.resolvedTerminalFont,
        equals(ResolvedTerminalFont.defaultBundled),
      );
      expect(ws.fontCatalog.loadState, isA<FontLoadIdle>());

      resetGate.complete(
        const ResolvedTerminalFont(
          displayFamily: 'Fira Code',
          source: .google,
          primaryFontFamily: 'FiraCode_regular',
        ),
      );
      await inFlightSelect;
      expect(ws.effectiveFontFamily, equals(castPrimaryFontFamily));
      expect(
        ws.resolvedTerminalFont,
        equals(ResolvedTerminalFont.defaultBundled),
      );

      // reloadSettingsFromStorage restores externally edited preferences.
      saveStoredPreferences(
        storage,
        const FtermPreferences(fontFamily: 'Fira Code', fontSource: .system),
      );
      expect(ws.reloadSettingsFromStorage(), isTrue);
      expect(ws.effectiveFontFamily, equals('Fira Code'));
      expect(ws.activeFontSource, equals(FtermFontSource.system));
      expect(ws.resolvedTerminalFont.primaryFontFamily, equals('Fira Code'));
    });

    test('Automation /v1/state and /v1/ui expose, validate, infer, and await font mutations', () async {
      final storage = _MemorySettingsStorage();
      final sys = _FakeSystemFontService();
      final google = _FakeGoogleFontService();
      final ws = _createTestWorkspace(
        storage: storage,
        systemFontService: sys,
        googleFontService: google,
      );
      addTearDown(ws.dispose);

      final router = AutomationRouter(
        workspace: ws,
        windowBridge: const UnsupportedAutomationWindowBridge(),
        readPointerDispatcher: () => null,
        awaitFrameSettle: () async {},
        resizeSettleDelay: Duration.zero,
      );

      Map<String, Object?> decodeResult(AutomationHttpResponse res) =>
          (res.body['result'] as Map<Object?, Object?>).cast<String, Object?>();

      // GET /v1/state & /v1/ui default values.
      final stateRes = await router.handleRequest(
        const AutomationHttpRequest(method: 'GET', path: '/v1/state'),
      );
      expect(stateRes.statusCode, equals(200));
      expect(decodeResult(stateRes)['fontFamily'], equals('Cascadia Mono'));
      expect(decodeResult(stateRes)['fontSource'], equals('bundled'));

      final uiRes = await router.handleRequest(
        const AutomationHttpRequest(method: 'GET', path: '/v1/ui'),
      );
      expect(uiRes.statusCode, equals(200));
      expect(decodeResult(uiRes)['fontFamily'], equals('Cascadia Mono'));
      expect(decodeResult(uiRes)['fontSource'], equals('bundled'));

      // Invalid fontSource -> 400.
      final badSource = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{
            'fontFamily': 'Fira Code',
            'fontSource': 'invalid_source',
          },
        ),
      );
      expect(badSource.statusCode, equals(400));

      // fontSource without fontFamily -> 400.
      final missingFamily = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'fontSource': 'system'},
        ),
      );
      expect(missingFamily.statusCode, equals(400));

      // Unknown bundled fontFamily -> 400.
      final badBundled = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{
            'fontFamily': 'Arial',
            'fontSource': 'bundled',
          },
        ),
      );
      expect(badBundled.statusCode, equals(400));

      // Inference when only fontFamily is provided: MesloLGS NF -> bundled; Menlo -> system.
      final inferBundled = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'fontFamily': 'MesloLGS NF'},
        ),
      );
      expect(inferBundled.statusCode, equals(200));
      expect(decodeResult(inferBundled)['fontFamily'], equals('MesloLGS NF'));
      expect(decodeResult(inferBundled)['fontSource'], equals('bundled'));

      // Selecting default bundled Cascadia Mono normalizes preferences.fontFamily to null.
      await ws.selectFont(castPrimaryFontFamily, source: .bundled);
      expect(ws.preferences.fontFamily, isNull);
      expect(ws.activeFontSource, equals(FtermFontSource.bundled));

      final inferSystem = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'fontFamily': 'Menlo'},
        ),
      );
      expect(inferSystem.statusCode, equals(200));
      expect(decodeResult(inferSystem)['fontFamily'], equals('Menlo'));
      expect(decodeResult(inferSystem)['fontSource'], equals('system'));

      // Async Google Font success.
      final googleOk = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{
            'fontFamily': 'JetBrains Mono',
            'fontSource': 'google',
          },
        ),
      );
      expect(googleOk.statusCode, equals(200));
      expect(decodeResult(googleOk)['fontFamily'], equals('JetBrains Mono'));
      expect(decodeResult(googleOk)['fontSource'], equals('google'));
      expect(
        ws.resolvedTerminalFont.primaryFontFamily,
        equals('JetBrainsMono_regular'),
      );

      // Unknown Google Font -> 400.
      final googleNotFound = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{
            'fontFamily': 'NoSuchGoogleFont',
            'fontSource': 'google',
          },
        ),
      );
      expect(googleNotFound.statusCode, equals(400));

      // Upstream Google Font download failure -> 502.
      google.nextError = const GoogleFontLoadException(
        family: 'JetBrains Mono',
        kind: .networkOrCache,
        message: 'Upstream 503',
      );
      final googleBadGateway = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{
            'fontFamily': 'JetBrains Mono',
            'fontSource': 'google',
          },
        ),
      );
      expect(googleBadGateway.statusCode, equals(502));
      google.nextError = null;

      // Empty fontFamily resets to bundled default.
      final resetRes = await router.handleRequest(
        const AutomationHttpRequest(
          method: 'POST',
          path: '/v1/ui',
          body: <String, Object?>{'fontFamily': ''},
        ),
      );
      expect(resetRes.statusCode, equals(200));
      expect(decodeResult(resetRes)['fontFamily'], equals('Cascadia Mono'));
      expect(decodeResult(resetRes)['fontSource'], equals('bundled'));
    });

    testWidgets(
      'FtermApp injects font services and FtermShellScaffold updates GlyphAtlasController when font changes',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 500));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final sys = _FakeSystemFontService();
        final google = _FakeGoogleFontService();
        final storage = _MemorySettingsStorage();
        final channelCtrl = StreamChannelController<Uint8List>();
        addTearDown(() => unawaited(channelCtrl.local.sink.close()));
        FtermWorkspaceController? workspace;

        await tester.pumpWidget(
          FtermApp(
            config: CastLaunchConfig(promptForConnection: false),
            channelFactory: () async => channelCtrl.foreign,
            localHostDriver: stub_host.createPlatformLocalHostDriver(),
            settingsStorage: storage,
            systemFontService: sys,
            googleFontService: google,
            resizeDebounce: Duration.zero,
            onWorkspaceCreated: (ws) => workspace = ws,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Zero OS font enumeration during startup.
        expect(sys.listCalls, equals(0));
        expect(workspace, isNotNull);

        workspace!.openRemoteSessionTab(const SessionId('remote-font-test'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final initialSurface = tester.widget<TerminalSurface>(
          find.byType(TerminalSurface).first,
        );
        expect(initialSurface.fontFamily, equals(castPrimaryFontFamily));
        expect(initialSurface.fontFamilyByVariant, isNull);
        expect(
          initialSurface.atlasController?.fontFamily,
          equals(castPrimaryFontFamily),
        );
        expect(initialSurface.atlasController?.fontFamilyByVariant, isNull);

        await tester.runAsync(
          () => workspace!.selectFont('JetBrains Mono', source: .google),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          workspace!.resolvedTerminalFont.primaryFontFamily,
          equals('JetBrainsMono_regular'),
        );

        final updatedSurface = tester.widget<TerminalSurface>(
          find.byType(TerminalSurface).first,
        );
        const expectedVariants = <GlyphStyleVariant, String>{
          .regular: 'JetBrainsMono_regular',
          .bold: 'JetBrainsMono_700',
          .italic: 'JetBrainsMono_italic',
          .boldItalic: 'JetBrainsMono_700italic',
        };
        expect(updatedSurface.fontFamily, equals('JetBrainsMono_regular'));
        expect(updatedSurface.fontFamilyByVariant, equals(expectedVariants));
        expect(
          updatedSurface.atlasController?.fontFamily,
          equals('JetBrainsMono_regular'),
        );
        expect(
          updatedSurface.atlasController?.fontFamilyByVariant,
          equals(expectedVariants),
        );
        expect(
          updatedSurface.atlasController?.fontFamilyFallback,
          contains(castPrimaryFontFamily),
        );
      },
    );
  });

  group('Default stubs & platform overrides', () {
    test(
      'default stub services degrade cleanly without platform channels',
      () async {
        final sys = createDefaultSystemFontService();
        final sysResult = await sys.listFonts();
        expect(sysResult.osDiscoverySupported, isFalse);
        expect(
          sysResult.fonts.map((e) => e.family),
          equals(bundledSelectableFontFamilies),
        );

        final originalAllowFetching =
            GoogleFontsLite.config.allowRuntimeFetching;
        GoogleFontsLite.config.allowRuntimeFetching = false;
        addTearDown(
          () => GoogleFontsLite.config.allowRuntimeFetching =
              originalAllowFetching,
        );

        final google = createDefaultGoogleFontService();
        expect(google, isA<PackageGoogleFontService>());
        expect(google.listAvailableFonts(), isNotEmpty);
        expect(await GoogleFontsLite.pendingFonts(), isEmpty);
      },
    );
  });
}
