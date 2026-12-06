import 'dart:async';
import 'dart:ui' show FontStyle, FontWeight;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/painting.dart' show TextStyle;
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/fonts/google_font_monospace_catalog.dart';
import 'package:fterm/src/fonts/google_font_service.dart';
import 'package:fterm/src/fonts/package_google_font_service.dart';
import 'package:fterm/src/fonts/system_font_models.dart';
import 'package:google_fonts/google_fonts_lite.dart';
import 'package:termui_flutter/termui_flutter.dart' show GlyphStyleVariant;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('google_font_monospace_catalog', () {
    test('every curated monospace family exists in real GoogleFontsLite.fontsMap.keys and tags monospace accurately', () {
      final originalAllowFetching = GoogleFontsLite.config.allowRuntimeFetching;
      GoogleFontsLite.config.allowRuntimeFetching = false;
      addTearDown(
        () =>
            GoogleFontsLite.config.allowRuntimeFetching = originalAllowFetching,
      );

      final liveKeys = {...GoogleFontsLite.fontsMap.keys};
      expect(liveKeys, isNotEmpty);

      // Ensure zero stale or misspelled names in the curated set.
      final missingFromCatalog = [
        for (final family in googleMonospaceFontFamilies)
          if (!liveKeys.contains(family)) family,
      ];
      expect(missingFromCatalog, isEmpty);

      final entries = buildGoogleFontCatalogEntries(liveKeys);
      expect(entries.length, equals(liveKeys.length));

      final byFamily = <String, FontCatalogEntry>{
        for (final entry in entries) entry.family: entry,
      };
      for (final expectedMono in const [
        'JetBrains Mono',
        'Fira Code',
        'Source Code Pro',
        'IBM Plex Mono',
        'Roboto Mono',
        'Inconsolata',
        'Ubuntu Mono',
        'Space Mono',
        'Geist Mono',
        'Victor Mono',
        'Martian Mono',
        'Recursive',
        'Fragment Mono',
        'Intel One Mono',
        'Noto Sans Mono',
        'Red Hat Mono',
        'VT323',
      ]) {
        expect(byFamily[expectedMono]?.isMonospace, isTrue);
        expect(byFamily[expectedMono]?.source, equals(FtermFontSource.google));
      }

      for (final expectedProportional in const ['Roboto', 'Inter', 'Lato']) {
        expect(byFamily[expectedProportional]?.isMonospace, isFalse);
        expect(
          byFamily[expectedProportional]?.source,
          equals(FtermFontSource.google),
        );
      }
    });

    test('buildGoogleFontCatalogEntries deduplicates, sanitizes blank keys, and sorts case-insensitively', () {
      final entries = buildGoogleFontCatalogEntries(const [
        '  ',
        'roboto mono',
        'Roboto Mono',
        'Anonymous Pro',
        'Inter',
      ]);
      expect([
        for (final entry in entries) entry.family,
      ], equals(['Anonymous Pro', 'Inter', 'Roboto Mono']));
      expect(entries.first.isMonospace, isTrue);
      expect(entries[1].isMonospace, isFalse);
      expect(entries[2].isMonospace, isTrue);
    });
  });

  group('PackageGoogleFontService', () {
    test('createDefaultGoogleFontService returns PackageGoogleFontService and lists fonts with zero network fetches', () async {
      final originalAllowFetching = GoogleFontsLite.config.allowRuntimeFetching;
      GoogleFontsLite.config.allowRuntimeFetching = false;
      addTearDown(
        () =>
            GoogleFontsLite.config.allowRuntimeFetching = originalAllowFetching,
      );

      final service = createDefaultGoogleFontService();
      expect(service, isA<PackageGoogleFontService>());

      final entries = service.listAvailableFonts();
      expect(entries, isNotEmpty);
      expect(
        [
          for (final entry in entries)
            if (entry.isMonospace) entry,
        ].length,
        equals(googleMonospaceFontFamilies.length),
      );
      expect(await GoogleFontsLite.pendingFonts(), isEmpty);
    });

    test('loadFamily resolves all 4 variants via real GoogleFontsLite.getFont and handles missing italic fallback', () async {
      final originalAllowFetching = GoogleFontsLite.config.allowRuntimeFetching;
      final originalDebugPrint = debugPrint;
      GoogleFontsLite.config.allowRuntimeFetching = false;
      debugPrint = (String? message, {int? wrapWidth}) {};
      addTearDown(() {
        GoogleFontsLite.config.allowRuntimeFetching = originalAllowFetching;
        debugPrint = originalDebugPrint;
      });

      var pendingAwaitCount = 0;
      final service = PackageGoogleFontService(
        pendingFontsAwaiter: () async {
          pendingAwaitCount++;
          // Drain real pending futures while allowRuntimeFetching is false so
          // no background load leaks past test teardown.
          try {
            await GoogleFontsLite.pendingFonts();
          } on Object catch (_) {}
        },
      );

      final jetBrains = await service.loadFamily('JetBrains Mono');
      expect(pendingAwaitCount, equals(1));
      expect(jetBrains.displayFamily, equals('JetBrains Mono'));
      expect(jetBrains.source, equals(FtermFontSource.google));
      expect(jetBrains.primaryFontFamily, equals('JetBrainsMono_regular'));
      expect(
        jetBrains.fontFamilyByVariant,
        equals(const <GlyphStyleVariant, String>{
          .regular: 'JetBrainsMono_regular',
          .bold: 'JetBrainsMono_700',
          .italic: 'JetBrainsMono_italic',
          .boldItalic: 'JetBrainsMono_700italic',
        }),
      );

      // VT323 only ships regular w400/normal; GoogleFontsLite.getFont maps all 4
      // requested variants to VT323_regular without throwing.
      final vt323 = await service.loadFamily('VT323');
      expect(pendingAwaitCount, equals(2));
      expect(vt323.primaryFontFamily, equals('VT323_regular'));
      expect(
        vt323.fontFamilyByVariant,
        equals(const <GlyphStyleVariant, String>{
          .regular: 'VT323_regular',
          .bold: 'VT323_regular',
          .italic: 'VT323_regular',
          .boldItalic: 'VT323_regular',
        }),
      );
    });

    test('loadFamily throws GoogleFontLoadException(kind: notFound) for unknown or blank families and sync ArgumentError', () async {
      var pendingCalled = false;
      final service = PackageGoogleFontService(
        fontFamiliesProvider: () => const ['JetBrains Mono'],
        variantStyleResolver: (family, {fontWeight, fontStyle}) =>
            const TextStyle(fontFamily: 'JetBrainsMono_regular'),
        pendingFontsAwaiter: () async {
          pendingCalled = true;
        },
      );

      await expectLater(
        () => service.loadFamily('Nonexistent Terminal Font'),
        throwsA(
          isA<GoogleFontLoadException>()
              .having((e) => e.kind, 'kind', GoogleFontLoadErrorKind.notFound)
              .having((e) => e.isRetryable, 'isRetryable', isFalse),
        ),
      );
      await expectLater(
        () => service.loadFamily('   '),
        throwsA(
          isA<GoogleFontLoadException>().having(
            (e) => e.kind,
            'kind',
            GoogleFontLoadErrorKind.notFound,
          ),
        ),
      );
      expect(pendingCalled, isFalse);

      // Synchronous ArgumentError from variantStyleResolver maps to notFound.
      final argErrorService = PackageGoogleFontService(
        fontFamiliesProvider: () => const ['JetBrains Mono'],
        variantStyleResolver: (family, {fontWeight, fontStyle}) {
          throw ArgumentError.value(family, 'fontFamily', 'Unknown font');
        },
        pendingFontsAwaiter: () async {},
      );
      await expectLater(
        () => argErrorService.loadFamily('JetBrains Mono'),
        throwsA(
          isA<GoogleFontLoadException>().having(
            (e) => e.kind,
            'kind',
            GoogleFontLoadErrorKind.notFound,
          ),
        ),
      );

      // Synchronous Exception from variantStyleResolver maps to notFound.
      final syncExceptionService = PackageGoogleFontService(
        fontFamiliesProvider: () => const ['JetBrains Mono'],
        variantStyleResolver: (family, {fontWeight, fontStyle}) {
          throw Exception("No font family by name '$family' was found.");
        },
        pendingFontsAwaiter: () async {},
      );
      await expectLater(
        () => syncExceptionService.loadFamily('JetBrains Mono'),
        throwsA(
          isA<GoogleFontLoadException>().having(
            (e) => e.kind,
            'kind',
            GoogleFontLoadErrorKind.notFound,
          ),
        ),
      );

      // GoogleFontLoadException from variantStyleResolver is rethrown intact.
      const customVariantException = GoogleFontLoadException(
        family: 'JetBrains Mono',
        kind: .networkOrCache,
        message: 'Variant fetch aborted',
      );
      final customExceptionService = PackageGoogleFontService(
        fontFamiliesProvider: () => const ['JetBrains Mono'],
        variantStyleResolver: (family, {fontWeight, fontStyle}) =>
            throw customVariantException,
        pendingFontsAwaiter: () async {},
      );
      await expectLater(
        () => customExceptionService.loadFamily('JetBrains Mono'),
        throwsA(same(customVariantException)),
      );
    });

    test('loadFamily falls back missing or blank bold/italic styles to the regular face', () async {
      final fallbackService = PackageGoogleFontService(
        fontFamiliesProvider: () => const ['Mono'],
        variantStyleResolver: (family, {fontWeight, fontStyle}) =>
            switch ((fontWeight, fontStyle)) {
              (FontWeight.w400, FontStyle.normal) => const TextStyle(
                fontFamily: 'Mono_regular',
              ),
              (FontWeight.w700, FontStyle.normal) => const TextStyle(
                fontFamily: '  ',
              ),
              _ => const TextStyle(),
            },
        pendingFontsAwaiter: () async {},
      );

      final resolved = await fallbackService.loadFamily('Mono');
      expect(resolved.primaryFontFamily, equals('Mono_regular'));
      expect(
        resolved.fontFamilyByVariant,
        equals(const <GlyphStyleVariant, String>{
          .regular: 'Mono_regular',
          .bold: 'Mono_regular',
          .italic: 'Mono_regular',
          .boldItalic: 'Mono_regular',
        }),
      );
    });

    test('loadFamily throws networkOrCache when regular face is missing or pendingFontsAwaiter throws GoogleFontLoadException', () async {
      final missingRegularService = PackageGoogleFontService(
        fontFamiliesProvider: () => const ['Fira Code'],
        variantStyleResolver: (family, {fontWeight, fontStyle}) =>
            const TextStyle(),
        pendingFontsAwaiter: () async {},
      );
      await expectLater(
        () => missingRegularService.loadFamily('Fira Code'),
        throwsA(
          isA<GoogleFontLoadException>().having(
            (e) => e.kind,
            'kind',
            GoogleFontLoadErrorKind.networkOrCache,
          ),
        ),
      );

      const originalException = GoogleFontLoadException(
        family: 'Fira Code',
        kind: .networkOrCache,
        message: 'Custom cache failure',
      );
      final rethrowService = PackageGoogleFontService(
        fontFamiliesProvider: () => const ['Fira Code'],
        variantStyleResolver: (family, {fontWeight, fontStyle}) =>
            const TextStyle(fontFamily: 'FiraCode_regular'),
        pendingFontsAwaiter: () => Future<void>.error(originalException),
      );
      await expectLater(
        () => rethrowService.loadFamily('Fira Code'),
        throwsA(same(originalException)),
      );
    });

    test('loadFamily propagates offline allowRuntimeFetching=false and pendingFonts errors as networkOrCache', () async {
      final originalAllowFetching = GoogleFontsLite.config.allowRuntimeFetching;
      final originalDebugPrint = debugPrint;
      GoogleFontsLite.config.allowRuntimeFetching = false;
      debugPrint = (String? message, {int? wrapWidth}) {};
      addTearDown(() {
        GoogleFontsLite.config.allowRuntimeFetching = originalAllowFetching;
        debugPrint = originalDebugPrint;
      });

      // Real GoogleFontsLite.getFont + GoogleFontsLite.pendingFonts with
      // allowRuntimeFetching = false rejects when font is not in assets/cache.
      final realOfflineService = PackageGoogleFontService();
      await expectLater(
        () => realOfflineService.loadFamily('Fira Code'),
        throwsA(
          isA<GoogleFontLoadException>()
              .having(
                (e) => e.kind,
                'kind',
                GoogleFontLoadErrorKind.networkOrCache,
              )
              .having((e) => e.isRetryable, 'isRetryable', isTrue),
        ),
      );

      // Injectable seam failure propagation.
      final failingSeamService = PackageGoogleFontService(
        fontFamiliesProvider: () => const ['Fira Code'],
        variantStyleResolver: (family, {fontWeight, fontStyle}) {
          final suffix = switch ((fontWeight, fontStyle)) {
            (FontWeight.w700, FontStyle.italic) => '700italic',
            (FontWeight.w700, _) => '700',
            (_, FontStyle.italic) => 'italic',
            _ => 'regular',
          };
          return TextStyle(fontFamily: 'FiraCode_$suffix');
        },
        pendingFontsAwaiter: () => Future<void>.error(StateError('Offline')),
      );
      await expectLater(
        () => failingSeamService.loadFamily('Fira Code'),
        throwsA(
          isA<GoogleFontLoadException>()
              .having(
                (e) => e.kind,
                'kind',
                GoogleFontLoadErrorKind.networkOrCache,
              )
              .having((e) => e.isRetryable, 'isRetryable', isTrue)
              .having((e) => e.cause, 'cause', isA<StateError>()),
        ),
      );
    });

    test('concurrent loadFamily calls do not cross-contaminate shared pendingFontFutures failures (M1)', () async {
      final pendingFontFutures = <Future<void>>{};
      final fontACompleter = Completer<void>();
      final fontBCompleter = Completer<void>();
      var fontAAwaiterEntered = false;
      final fontAAwaiterReady = Completer<void>();

      final service = PackageGoogleFontService(
        fontFamiliesProvider: () => const ['Fira Code', 'JetBrains Mono'],
        variantStyleResolver: (family, {fontWeight, fontStyle}) {
          if (fontWeight == FontWeight.w400 && fontStyle == FontStyle.normal) {
            final completer = family == 'Fira Code'
                ? fontACompleter
                : fontBCompleter;
            final f = completer.future;
            pendingFontFutures.add(f);
            unawaited(
              f.then(
                (_) => pendingFontFutures.remove(f),
                onError: (Object _) => pendingFontFutures.remove(f),
              ),
            );
          }
          final prefix = family.replaceAll(' ', '');
          return TextStyle(fontFamily: '${prefix}_regular');
        },
        pendingFontsAwaiter: () async {
          if (!fontAAwaiterEntered) {
            fontAAwaiterEntered = true;
            fontAAwaiterReady.complete();
          }
          await Future.wait([...pendingFontFutures]);
        },
      );

      final futureA = service.loadFamily('Fira Code');
      await fontAAwaiterReady.future;
      final futureB = service.loadFamily('JetBrains Mono');

      // Font A fails while Font B succeeds. Font B must NOT fail with Font A's error.
      fontACompleter.completeError(StateError('Font A download failed'));
      fontBCompleter.complete();

      await expectLater(
        futureA,
        throwsA(
          isA<GoogleFontLoadException>()
              .having((e) => e.family, 'family', 'Fira Code')
              .having(
                (e) => e.kind,
                'kind',
                GoogleFontLoadErrorKind.networkOrCache,
              ),
        ),
      );
      final resolvedB = await futureB;
      expect(resolvedB.displayFamily, equals('JetBrains Mono'));
      expect(resolvedB.primaryFontFamily, equals('JetBrainsMono_regular'));
    });
  });
}
