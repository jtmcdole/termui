import 'dart:async';
import 'dart:ui' show FontStyle, FontWeight;

import 'package:flutter/painting.dart' show TextStyle;
import 'package:google_fonts/google_fonts_lite.dart';
import 'package:termui_flutter/termui_flutter.dart' show GlyphStyleVariant;

import 'google_font_monospace_catalog.dart';
import 'google_font_service.dart';
import 'system_font_models.dart';

/// Function returning available Google Fonts family names without downloading.
typedef GoogleFontFamiliesProvider = Iterable<String> Function();

/// Function resolving a Google Font [TextStyle] for a specific weight/style.
typedef GoogleFontVariantStyleResolver = TextStyle Function(
  String fontFamily, {
  FontWeight? fontWeight,
  FontStyle? fontStyle,
});

/// Function awaiting pending Google Font asset downloads/registrations.
typedef GoogleFontPendingAwaiter = Future<void> Function();

Iterable<String> _defaultFamiliesProvider() => GoogleFontsLite.fontsMap.keys;

TextStyle _defaultVariantStyleResolver(
  String fontFamily, {
  FontWeight? fontWeight,
  FontStyle? fontStyle,
}) => GoogleFontsLite.getFont(
  fontFamily,
  fontWeight: fontWeight,
  fontStyle: fontStyle,
);

Future<void> _defaultPendingFontsAwaiter() => GoogleFontsLite.pendingFonts();

/// [GoogleFontService] implementation backed by `package:google_fonts`.
final class PackageGoogleFontService implements GoogleFontService {
  final GoogleFontFamiliesProvider _fontFamiliesProvider;
  final GoogleFontVariantStyleResolver _variantStyleResolver;
  final GoogleFontPendingAwaiter _pendingFontsAwaiter;
  Future<void> _loadQueue = Future<void>.value();

  /// Creates a [PackageGoogleFontService] with optional test seams.
  PackageGoogleFontService({
    this._fontFamiliesProvider = _defaultFamiliesProvider,
    this._variantStyleResolver = _defaultVariantStyleResolver,
    this._pendingFontsAwaiter = _defaultPendingFontsAwaiter,
  });

  @override
  List<FontCatalogEntry> listAvailableFonts() =>
      buildGoogleFontCatalogEntries(_fontFamiliesProvider());

  @override
  Future<ResolvedTerminalFont> loadFamily(String family) async {
    final clean = sanitizeFontFamily(family);
    if (clean == null || !_fontFamiliesProvider().contains(clean)) {
      throw GoogleFontLoadException(
        family: family,
        kind: .notFound,
        message: 'Unknown Google Font "$family".',
      );
    }

    // Serialize getFont() + pendingFonts() across concurrent callers because
    // upstream GoogleFontsLite.pendingFonts() awaits a package-global set.
    final previous = _loadQueue;
    final done = Completer<void>();
    _loadQueue = done.future;
    try {
      await previous;
      return await _loadFamilyQueued(clean);
    } finally {
      done.complete();
    }
  }

  Future<ResolvedTerminalFont> _loadFamilyQueued(String clean) async {
    final (:regular, :byVariant) = _resolveVariantFamilies(clean);
    try {
      await _pendingFontsAwaiter();
    } on GoogleFontLoadException {
      rethrow;
    } on Object catch (error) {
      throw GoogleFontLoadException(
        family: clean,
        kind: .networkOrCache,
        message: 'Failed to load Google Font "$clean": $error',
        cause: error,
      );
    }

    return ResolvedTerminalFont(
      displayFamily: clean,
      source: .google,
      primaryFontFamily: regular,
      fontFamilyByVariant: Map<GlyphStyleVariant, String>.unmodifiable(
        byVariant,
      ),
    );
  }

  ({String regular, Map<GlyphStyleVariant, String> byVariant})
  _resolveVariantFamilies(String family) {
    final byVariant = <GlyphStyleVariant, String>{};
    try {
      for (final variant in GlyphStyleVariant.values) {
        final style = _variantStyleResolver(
          family,
          fontWeight: variant.isBold ? .w700 : .w400,
          fontStyle: variant.isItalic ? .italic : .normal,
        );
        if (sanitizeFontFamily(style.fontFamily) case final resolved?) {
          byVariant[variant] = resolved;
        }
      }
    } on GoogleFontLoadException {
      rethrow;
    } on ArgumentError catch (error) {
      throw GoogleFontLoadException(
        family: family,
        kind: .notFound,
        message: 'Unknown Google Font "$family".',
        cause: error,
      );
    } on Exception catch (error) {
      throw GoogleFontLoadException(
        family: family,
        kind: .notFound,
        message: 'Unknown Google Font "$family": $error',
        cause: error,
      );
    }

    final regular = byVariant[GlyphStyleVariant.regular];
    if (regular == null) {
      throw GoogleFontLoadException(
        family: family,
        kind: .networkOrCache,
        message: 'Google Font "$family" did not register a regular font face.',
      );
    }
    return (
      regular: regular,
      byVariant: <GlyphStyleVariant, String>{
        for (final variant in GlyphStyleVariant.values)
          variant: byVariant[variant] ?? regular,
      },
    );
  }
}
