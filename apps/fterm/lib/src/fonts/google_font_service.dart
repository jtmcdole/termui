import 'package_google_font_service.dart';
import 'system_font_models.dart';

/// Classification for failures thrown by [GoogleFontService.loadFamily].
enum GoogleFontLoadErrorKind {
  /// Requested family is not present in the Google Fonts catalog.
  notFound,

  /// Network fetch, disk cache write, or font registration failed.
  networkOrCache,

  /// Google Fonts service is not configured in this build.
  unsupported,
}

/// Typed exception raised when [GoogleFontService.loadFamily] fails.
final class GoogleFontLoadException implements Exception {
  /// Requested font family name.
  final String family;

  /// Error classification used for HTTP status mapping and UI retry UX.
  final GoogleFontLoadErrorKind kind;

  /// Human-readable error message.
  final String message;

  /// Optional underlying error object.
  final Object? cause;

  /// Creates a [GoogleFontLoadException].
  const GoogleFontLoadException({
    required this.family,
    required this.kind,
    required this.message,
    this.cause,
  });

  /// Whether retrying the load later may succeed.
  bool get isRetryable => kind == .networkOrCache;

  @override
  String toString() =>
      'GoogleFontLoadException(${kind.name}, family: $family): $message';
}

/// Stateless boundary listing and downloading fonts via `package:google_fonts`.
abstract interface class GoogleFontService {
  /// Synchronously lists Google Fonts catalog entries without downloading.
  List<FontCatalogEntry> listAvailableFonts();

  /// Downloads or hydrates [family] and returns its [ResolvedTerminalFont].
  Future<ResolvedTerminalFont> loadFamily(String family);
}

/// Default [GoogleFontService] used before `package:google_fonts` wiring.
final class UnsupportedGoogleFontService implements GoogleFontService {
  /// Creates a stateless [UnsupportedGoogleFontService].
  const UnsupportedGoogleFontService();

  @override
  List<FontCatalogEntry> listAvailableFonts() => const <FontCatalogEntry>[];

  @override
  Future<ResolvedTerminalFont> loadFamily(String family) =>
      Future<ResolvedTerminalFont>.error(
        GoogleFontLoadException(
          family: family,
          kind: .unsupported,
          message: 'Google Fonts service is not configured.',
        ),
      );
}

/// Creates the default [GoogleFontService].
GoogleFontService createDefaultGoogleFontService() =>
    const PackageGoogleFontService();
