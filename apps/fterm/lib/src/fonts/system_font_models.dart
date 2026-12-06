import 'package:flutter/foundation.dart' show immutable, mapEquals;
import 'package:termui_flutter/termui_flutter.dart' show GlyphStyleVariant;

import '../font_loader.dart';

/// Maximum persisted length (in Unicode scalar values) for a font family name.
const int maxFontFamilyLength = 128;

final RegExp _controlCharsPattern = RegExp(r'[\x00-\x1F\x7F]');

/// Origin of a selectable terminal font family in `fterm`.
enum FtermFontSource {
  /// Font asset bundled inside the `fterm` application binary.
  bundled('bundled', 'Bundled'),

  /// Font installed in the host operating system's font collection.
  system('system', 'System'),

  /// Downloadable font provided via `package:google_fonts`.
  google('google', 'Google');

  /// Canonical JSON and Automation API wire identifier.
  final String wireName;

  /// Human-readable UI badge/subtitle label.
  final String displayLabel;

  const FtermFontSource(this.wireName, this.displayLabel);

  /// Parses [raw] from its [wireName], falling back to [bundled].
  static FtermFontSource fromWireName(Object? raw) =>
      tryFromWireName(raw) ?? .bundled;

  /// Parses [raw] from its [wireName], returning `null` when unrecognized.
  static FtermFontSource? tryFromWireName(Object? raw) => switch (raw) {
    final String value => switch (value.trim().toLowerCase()) {
      'bundled' => .bundled,
      'system' => .system,
      'google' => .google,
      _ => null,
    },
    _ => null,
  };
}

/// Immutable catalog entry shown in Settings and Command Palette.
@immutable
final class FontCatalogEntry {
  /// Display and platform typeface family name.
  final String family;

  /// Catalog origin for this font entry.
  final FtermFontSource source;

  /// Whether the font reports fixed-pitch / monospace metrics.
  final bool isMonospace;

  /// Creates an immutable [FontCatalogEntry].
  const FontCatalogEntry({
    required this.family,
    required this.source,
    required this.isMonospace,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FontCatalogEntry &&
          other.family == family &&
          other.source == source &&
          other.isMonospace == isMonospace;

  @override
  int get hashCode => Object.hash(family, source, isMonospace);

  @override
  String toString() =>
      'FontCatalogEntry(family: $family, source: ${source.wireName}, '
      'isMonospace: $isMonospace)';
}

/// Active terminal font resolved for `GlyphAtlasController`.
@immutable
final class ResolvedTerminalFont {
  /// Default bundled `Cascadia Mono` resolution.
  static const ResolvedTerminalFont defaultBundled = ResolvedTerminalFont(
    displayFamily: castPrimaryFontFamily,
    source: .bundled,
    primaryFontFamily: castPrimaryFontFamily,
  );

  /// User-facing font family name persisted in preferences.
  final String displayFamily;

  /// Source from which [displayFamily] was resolved.
  final FtermFontSource source;

  /// Primary `TextStyle.fontFamily` passed into `GlyphAtlasController`.
  final String primaryFontFamily;

  /// Optional per-variant typeface family overrides (used by `google_fonts`).
  final Map<GlyphStyleVariant, String>? fontFamilyByVariant;

  /// Creates an immutable [ResolvedTerminalFont].
  const ResolvedTerminalFont({
    required this.displayFamily,
    required this.source,
    required this.primaryFontFamily,
    this.fontFamilyByVariant,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ResolvedTerminalFont &&
          other.displayFamily == displayFamily &&
          other.source == source &&
          other.primaryFontFamily == primaryFontFamily &&
          mapEquals(other.fontFamilyByVariant, fontFamilyByVariant);

  @override
  int get hashCode {
    final variants = fontFamilyByVariant;
    return Object.hash(
      displayFamily,
      source,
      primaryFontFamily,
      variants == null
          ? null
          : Object.hashAll([
              for (final variant in GlyphStyleVariant.values)
                if (variants[variant] case final family?)
                  Object.hash(variant, family),
            ]),
    );
  }

  @override
  String toString() =>
      'ResolvedTerminalFont(displayFamily: $displayFamily, '
      'source: ${source.wireName}, primaryFontFamily: $primaryFontFamily, '
      'fontFamilyByVariant: $fontFamilyByVariant)';
}

/// Lifecycle state of an asynchronous font download or hydration request.
sealed class FontLoadState {
  /// Base constructor for [FontLoadState] variants.
  const FontLoadState();

  /// Idle state with no active download or error.
  const factory FontLoadState.idle() = FontLoadIdle;

  /// Active download/hydration for [family].
  const factory FontLoadState.loading({required String family}) =
      FontLoadLoading;

  /// Failed download/hydration for [family] with user-facing [message].
  const factory FontLoadState.error({
    required String family,
    required String message,
    bool isRetryable,
  }) = FontLoadError;
}

/// Idle [FontLoadState] with no active download or error.
final class FontLoadIdle extends FontLoadState {
  /// Creates an idle [FontLoadState].
  const FontLoadIdle();

  @override
  bool operator ==(Object other) => other is FontLoadIdle;

  @override
  int get hashCode => (FontLoadIdle).hashCode;
}

/// Loading [FontLoadState] while a Google Font family is downloading/hydrating.
final class FontLoadLoading extends FontLoadState {
  /// Font family currently being downloaded/hydrated.
  final String family;

  /// Creates a loading [FontLoadState] for [family].
  const FontLoadLoading({required this.family});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FontLoadLoading && other.family == family;

  @override
  int get hashCode => Object.hash(FontLoadLoading, family);
}

/// Error [FontLoadState] surfaced when a font fails to download or load.
final class FontLoadError extends FontLoadState {
  /// Font family whose download or load failed.
  final String family;

  /// User-facing failure summary.
  final String message;

  /// Whether retrying the request later may succeed.
  final bool isRetryable;

  /// Creates an error [FontLoadState] for [family].
  const FontLoadError({
    required this.family,
    required this.message,
    this.isRetryable = true,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FontLoadError &&
          other.family == family &&
          other.message == message &&
          other.isRetryable == isRetryable;

  @override
  int get hashCode => Object.hash(FontLoadError, family, message, isRetryable);
}

/// Strips ASCII control characters, trims whitespace, and caps length at
/// [maxFontFamilyLength] Unicode scalar values, returning `null` if blank.
String? sanitizeFontFamily(String? raw) {
  if (raw == null) return null;
  final cleaned = raw.replaceAll(_controlCharsPattern, '').trim();
  if (cleaned.isEmpty) return null;
  final runes = cleaned.runes;
  if (runes.length <= maxFontFamilyLength) return cleaned;
  final truncated = String.fromCharCodes(runes.take(maxFontFamilyLength))
      .trim();
  return truncated.isEmpty ? null : truncated;
}

/// Returns bundled selectable monospace fonts as [FontCatalogEntry] items.
List<FontCatalogEntry> bundledFontCatalogEntries() =>
    List<FontCatalogEntry>.unmodifiable([
      for (final family in bundledSelectableFontFamilies)
        FontCatalogEntry(family: family, source: .bundled, isMonospace: true),
    ]);

/// Merges, deduplicates, and deterministically sorts bundled, system, and
/// Google Font catalog entries (`bundled` -> `system` -> `google`, alphabetical
/// within each source).
List<FontCatalogEntry> mergeFontCatalog({
  required List<FontCatalogEntry> bundled,
  required List<FontCatalogEntry> system,
  required List<FontCatalogEntry> google,
}) {
  final bundledList = normalizeFontCatalogEntries(bundled, source: .bundled);
  final bundledNames = <String>{
    for (final entry in bundledList) entry.family.toLowerCase(),
  };
  final systemList = normalizeFontCatalogEntries(
    system,
    source: .system,
    excludedLower: bundledNames,
  );
  final googleList = normalizeFontCatalogEntries(google, source: .google);
  return List<FontCatalogEntry>.unmodifiable([
    ...bundledList,
    ...systemList,
    ...googleList,
  ]);
}

/// Sanitizes, deduplicates (preferring `isMonospace: true`), and sorts
/// [entries] for a single [source].
List<FontCatalogEntry> normalizeFontCatalogEntries(
  List<FontCatalogEntry> entries, {
  required FtermFontSource source,
  Set<String> excludedLower = const <String>{},
}) {
  final byLower = <String, FontCatalogEntry>{};
  for (final entry in entries) {
    final clean = sanitizeFontFamily(entry.family);
    if (clean == null) continue;
    final lower = clean.toLowerCase();
    if (excludedLower.contains(lower)) continue;
    final normalized = FontCatalogEntry(
      family: clean,
      source: source,
      isMonospace: entry.isMonospace,
    );
    final existing = byLower[lower];
    if (existing == null || (!existing.isMonospace && normalized.isMonospace)) {
      byLower[lower] = normalized;
    }
  }
  if (source == .bundled) {
    return List<FontCatalogEntry>.unmodifiable([...byLower.values]);
  }
  final sorted = [...byLower.entries]..sort((a, b) => a.key.compareTo(b.key));
  return List<FontCatalogEntry>.unmodifiable([
    for (final item in sorted) item.value,
  ]);
}

/// Filters [entries] by search [query], optional [sourceFilter], and
/// [monospaceOnly] toggle.
List<FontCatalogEntry> filterFontCatalog(
  List<FontCatalogEntry> entries, {
  String query = '',
  FtermFontSource? sourceFilter,
  bool monospaceOnly = true,
}) {
  final normalizedQuery = query.trim().toLowerCase();
  return List<FontCatalogEntry>.unmodifiable([
    for (final entry in entries)
      if ((sourceFilter == null || entry.source == sourceFilter) &&
          (!monospaceOnly || entry.isMonospace) &&
          (normalizedQuery.isEmpty ||
              entry.family.toLowerCase().contains(normalizedQuery)))
        entry,
  ]);
}
