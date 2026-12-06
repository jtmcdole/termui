import 'system_font_models.dart';
import 'system_font_service.dart';

/// Fallback [SystemFontService] used on platforms without native OS font
/// enumeration (including Web, where Chromium's `queryLocalFonts()` permission
/// prompt is intentionally omitted).
final class StubSystemFontService implements SystemFontService {
  /// Creates a stateless [StubSystemFontService].
  const StubSystemFontService();

  @override
  Future<({List<FontCatalogEntry> fonts, bool osDiscoverySupported})>
  listFonts() async =>
      (fonts: bundledFontCatalogEntries(), osDiscoverySupported: false);
}

/// Creates the stub [SystemFontService] returning bundled fonts only.
SystemFontService createPlatformSystemFontService() =>
    const StubSystemFontService();
