import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/fonts/system_font_models.dart';
import 'package:fterm/src/fonts/system_font_service.dart';
import 'package:fterm/src/fonts/system_font_service_io.dart';
import 'package:fterm/src/fonts/system_font_service_stub.dart' as stub_impl;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const defaultChannel = MethodChannel('fterm/window');
  const testChannel = MethodChannel('fterm/window_system_fonts_test');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(defaultChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, null);
  });

  test(
    'createDefaultSystemFontService invokes listSystemFonts on fterm/window',
    () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(defaultChannel, (call) async {
            calls.add(call);
            return <Map<String, Object?>>[
              <String, Object?>{'family': 'Fira Code', 'monospace': true},
            ];
          });

      final service = createDefaultSystemFontService();
      expect(service, isA<MethodChannelSystemFontService>());

      final result = await service.listFonts();
      expect(calls, hasLength(1));
      expect(calls.single.method, 'listSystemFonts');
      expect(calls.single.arguments, isNull);
      expect(result.osDiscoverySupported, isTrue);
      expect(
        result.fonts,
        contains(
          const FontCatalogEntry(
            family: 'Fira Code',
            source: .system,
            isMonospace: true,
          ),
        ),
      );
    },
  );

  test('parses valid payloads, preserves monospace flags, and sorts case-insensitively', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, (call) async {
          return <Map<String, Object?>>[
            <String, Object?>{'family': 'zed mono', 'monospace': true},
            <String, Object?>{'family': 'Arial', 'monospace': false},
            <String, Object?>{'family': 'Fira Code', 'monospace': true},
            <String, Object?>{'family': 'consolas', 'monospace': true},
          ];
        });

    const service = MethodChannelSystemFontService(channel: testChannel);
    final result = await service.listFonts();

    expect(result.osDiscoverySupported, isTrue);
    expect(result.fonts, <FontCatalogEntry>[
      ...bundledFontCatalogEntries(),
      const FontCatalogEntry(
        family: 'Arial',
        source: .system,
        isMonospace: false,
      ),
      const FontCatalogEntry(
        family: 'consolas',
        source: .system,
        isMonospace: true,
      ),
      const FontCatalogEntry(
        family: 'Fira Code',
        source: .system,
        isMonospace: true,
      ),
      const FontCatalogEntry(
        family: 'zed mono',
        source: .system,
        isMonospace: true,
      ),
    ]);
  });

  test(
    'skips empty/malformed entries and deduplicates system and bundled fonts',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
            return <Object?>[
              null,
              'not-a-map',
              42,
              <String, Object?>{'monospace': true},
              <String, Object?>{'family': 123, 'monospace': true},
              <String, Object?>{'family': '', 'monospace': true},
              <String, Object?>{'family': '   \n\t  ', 'monospace': true},
              // Duplicates bundled fonts (must remain .bundled only).
              <String, Object?>{'family': 'cascadia mono', 'monospace': true},
              <String, Object?>{'family': 'MesloLGS NF', 'monospace': true},
              // Case-insensitive duplicate preferring monospace: true.
              <String, Object?>{'family': 'JetBrains Mono', 'monospace': false},
              <String, Object?>{'family': 'jetbrains mono', 'monospace': true},
              // Non-bool monospace defaults safely to false.
              <String, Object?>{'family': 'Helvetica\x00', 'monospace': 'yes'},
            ];
          });

      const service = MethodChannelSystemFontService(channel: testChannel);
      final result = await service.listFonts();

      expect(result.osDiscoverySupported, isTrue);
      expect(result.fonts, <FontCatalogEntry>[
        ...bundledFontCatalogEntries(),
        const FontCatalogEntry(
          family: 'Helvetica',
          source: .system,
          isMonospace: false,
        ),
        const FontCatalogEntry(
          family: 'jetbrains mono',
          source: .system,
          isMonospace: true,
        ),
      ]);
    },
  );

  test('MissingPluginException degrades cleanly to bundled fonts with discovery disabled', () async {
    // No mock handler registered -> defaultBinaryMessenger throws MissingPluginException.
    const service = MethodChannelSystemFontService(channel: testChannel);
    final result = await service.listFonts();

    expect(result.osDiscoverySupported, isFalse);
    expect(result.fonts, bundledFontCatalogEntries());
  });

  test(
    'PlatformException is rethrown instead of disabling OS discovery (M2)',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
            throw PlatformException(
              code: 'FONT_QUERY_FAILED',
              message: 'DirectWrite unavailable',
            );
          });

      const service = MethodChannelSystemFontService(channel: testChannel);
      await expectLater(
        service.listFonts,
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'FONT_QUERY_FAILED',
          ),
        ),
      );
    },
  );

  test('non-list payload degrades cleanly to bundled fonts with discovery disabled', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, (call) async => 'unexpected');

    const service = MethodChannelSystemFontService(channel: testChannel);
    final result = await service.listFonts();

    expect(result.osDiscoverySupported, isFalse);
    expect(result.fonts, bundledFontCatalogEntries());
  });

  test('StubSystemFontService returns bundled fonts with osDiscoverySupported false', () async {
    final service = stub_impl.createPlatformSystemFontService();
    expect(service, isA<stub_impl.StubSystemFontService>());

    final result = await service.listFonts();
    expect(result.osDiscoverySupported, isFalse);
    expect(result.fonts, bundledFontCatalogEntries());
  });
}
