import 'system_font_models.dart';
import 'system_font_service_stub.dart'
    if (dart.library.js_interop) 'system_font_service_web.dart'
    if (dart.library.io) 'system_font_service_io.dart'
    as impl;

/// Stateless platform boundary enumerating installed OS fonts.
abstract interface class SystemFontService {
  /// Lists available system fonts and whether OS discovery is supported.
  Future<({List<FontCatalogEntry> fonts, bool osDiscoverySupported})>
  listFonts();
}

/// Creates the platform default [SystemFontService].
SystemFontService createDefaultSystemFontService() =>
    impl.createPlatformSystemFontService();
