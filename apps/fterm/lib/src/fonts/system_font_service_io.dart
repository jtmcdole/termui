import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

import '../font_loader.dart' show bundledSelectableFontFamilies;
import 'system_font_models.dart';
import 'system_font_service.dart';

final Set<String> _bundledFamiliesLower = Set<String>.unmodifiable(<String>{
  for (final family in bundledSelectableFontFamilies) family.toLowerCase(),
});

/// Desktop/IO [SystemFontService] querying installed OS fonts over the native
/// `fterm/window` [MethodChannel].
final class MethodChannelSystemFontService implements SystemFontService {
  /// Default native window method channel shared with desktop runners.
  static const MethodChannel defaultChannel = MethodChannel('fterm/window');

  /// Method channel used to invoke `listSystemFonts`.
  final MethodChannel channel;

  /// Creates a [MethodChannelSystemFontService] backed by [channel].
  const MethodChannelSystemFontService({this.channel = defaultChannel});

  @override
  Future<({List<FontCatalogEntry> fonts, bool osDiscoverySupported})>
  listFonts() async {
    try {
      final raw = await channel.invokeMethod<Object?>('listSystemFonts');
      if (raw is! List<Object?>) {
        return (
          fonts: bundledFontCatalogEntries(),
          osDiscoverySupported: false,
        );
      }
      return (fonts: _parseSystemFontPayload(raw), osDiscoverySupported: true);
    } on MissingPluginException {
      return (fonts: bundledFontCatalogEntries(), osDiscoverySupported: false);
    } on PlatformException catch (error) {
      debugPrint(
        'MethodChannelSystemFontService: listSystemFonts failed: $error',
      );
      rethrow;
    }
  }
}

List<FontCatalogEntry> _parseSystemFontPayload(List<Object?> rawEntries) {
  final parsed = <FontCatalogEntry>[];
  for (final item in rawEntries) {
    if (item is! Map<Object?, Object?>) continue;
    final rawFamily = item['family'];
    if (rawFamily is! String) continue;
    final family = sanitizeFontFamily(rawFamily);
    if (family == null) continue;
    parsed.add(
      FontCatalogEntry(
        family: family,
        source: .system,
        isMonospace: item['monospace'] == true,
      ),
    );
  }
  final bundled = bundledFontCatalogEntries();
  final system = normalizeFontCatalogEntries(
    parsed,
    source: .system,
    excludedLower: _bundledFamiliesLower,
  );
  return List<FontCatalogEntry>.unmodifiable([...bundled, ...system]);
}

/// Creates the IO [SystemFontService] backed by `MethodChannel('fterm/window')`.
SystemFontService createPlatformSystemFontService() =>
    const MethodChannelSystemFontService();
