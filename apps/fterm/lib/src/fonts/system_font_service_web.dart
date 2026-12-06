import 'system_font_models.dart';
import 'system_font_service.dart';

/// Web [SystemFontService] returning bundled fonts without OS discovery.
///
/// Chromium's `queryLocalFonts()` permission prompt is intentionally omitted.
final class WebSystemFontService implements SystemFontService {
  /// Creates a stateless [WebSystemFontService].
  const WebSystemFontService();

  @override
  Future<({List<FontCatalogEntry> fonts, bool osDiscoverySupported})>
  listFonts() async =>
      (fonts: bundledFontCatalogEntries(), osDiscoverySupported: false);
}

/// Creates the Web [SystemFontService] returning bundled fonts only.
SystemFontService createPlatformSystemFontService() =>
    const WebSystemFontService();
