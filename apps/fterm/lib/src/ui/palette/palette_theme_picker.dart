import '../../themes/theme_catalog_models.dart';
import 'fuzzy_matcher.dart';
import 'palette_models.dart';

/// Prefix applied to [PaletteItem.id] values produced by the inline Command
/// Palette theme picker.
const String paletteThemePickItemPrefix = 'theme.pick.';

/// Returns the stable [PaletteItem.id] for catalog theme [themeId].
String paletteThemePickItemId(String themeId) =>
    '$paletteThemePickItemPrefix$themeId';

/// Ranked catalog match produced by [matchPaletteThemeEntries].
typedef PaletteThemeMatch = ({
  ThemeCatalogEntry entry,
  List<int> matchedIndices,
});

/// Pure evaluation result for the inline Command Palette theme picker.
final class PaletteThemePickerResult {
  /// Ordered palette rows ready for rendering.
  final List<PaletteItem> items;

  /// Lookup from [PaletteItem.id] to its backing [ThemeCatalogEntry].
  final Map<String, ThemeCatalogEntry> entriesByItemId;

  /// Index into [items] that should be highlighted after recomputation.
  final int selectedIndex;

  /// Optional empty-state status hint (`Loading themes...` or `No matching themes.`).
  final String? statusHint;

  /// Creates an immutable [PaletteThemePickerResult].
  const PaletteThemePickerResult({
    required this.items,
    required this.entriesByItemId,
    required this.selectedIndex,
    this.statusHint,
  });
}

/// Fuzzy-matches and stably ranks [entries] against trimmed [query].
///
/// When [query] is empty, preserves [entries] in catalog order with empty
/// highlight index lists.
List<PaletteThemeMatch> matchPaletteThemeEntries(
  List<ThemeCatalogEntry> entries,
  String query,
) {
  if (query.isEmpty) {
    return <PaletteThemeMatch>[
      for (final entry in entries)
        (entry: entry, matchedIndices: const <int>[]),
    ];
  }
  final ranked =
      <
        ({
          ThemeCatalogEntry entry,
          List<int> matchedIndices,
          int score,
          int order,
        })
      >[];
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    final match = matchPaletteEntry(
      query,
      title: entry.name,
      keywords:
          '${entry.id} ${entry.visualGroup.displayLabel} '
          '${entry.brightness.name} ${entry.source.displayLabel}',
    );
    if (match == null) continue;
    ranked.add((
      entry: entry,
      matchedIndices: match.matchedIndices,
      score: match.score,
      order: i,
    ));
  }
  ranked.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0 ? byScore : a.order.compareTo(b.order);
  });
  return <PaletteThemeMatch>[
    for (final r in ranked) (entry: r.entry, matchedIndices: r.matchedIndices),
  ];
}

/// Resolves the highlighted row index in [items] for [query], preferring
/// [preserveItemId] over snapping to [persistedActiveId] on empty queries.
int resolvePaletteThemePickerSelection({
  required List<PaletteItem> items,
  required String query,
  required String persistedActiveId,
  required bool selectActiveIfEmpty,
  String? preserveItemId,
}) {
  final targetId =
      preserveItemId ??
      (selectActiveIfEmpty && query.isEmpty
          ? paletteThemePickItemId(persistedActiveId)
          : null);
  if (targetId == null) return 0;
  final idx = items.indexWhere((it) => it.id == targetId);
  return idx >= 0 ? idx : 0;
}

/// Builds the full [PaletteThemePickerResult] for catalog [entries] and
/// trimmed [query].
PaletteThemePickerResult buildPaletteThemePickerResult({
  required List<ThemeCatalogEntry> entries,
  required String query,
  required String persistedActiveId,
  required bool catalogIsLoading,
  required bool selectActiveIfEmpty,
  String? preserveItemId,
  required void Function(ThemeCatalogEntry entry) onPreviewEntry,
  required void Function(ThemeCatalogEntry entry) onCommitEntry,
}) {
  final matched = matchPaletteThemeEntries(entries, query);
  final entriesById = <String, ThemeCatalogEntry>{};
  final items = <PaletteItem>[];

  for (final (:entry, :matchedIndices) in matched) {
    final id = paletteThemePickItemId(entry.id);
    entriesById[id] = entry;
    items.add(
      PaletteItem(
        id: id,
        title: entry.name,
        subtitle: entry.visualGroup.displayLabel,
        activeBadge: entry.id == persistedActiveId ? 'Active' : null,
        shortcutHint: entry.brightness == .dark ? 'Dark' : 'Light',
        matchedTitleIndices: matchedIndices,
        onPreview: () => onPreviewEntry(entry),
        onExecute: () => onCommitEntry(entry),
      ),
    );
  }

  final unmodifiableItems = List<PaletteItem>.unmodifiable(items);
  final unmodifiableEntries = Map<String, ThemeCatalogEntry>.unmodifiable(
    entriesById,
  );
  if (unmodifiableItems.isEmpty) {
    return PaletteThemePickerResult(
      items: unmodifiableItems,
      entriesByItemId: unmodifiableEntries,
      selectedIndex: 0,
      statusHint: catalogIsLoading
          ? 'Loading themes...'
          : 'No matching themes.',
    );
  }

  return PaletteThemePickerResult(
    items: unmodifiableItems,
    entriesByItemId: unmodifiableEntries,
    selectedIndex: resolvePaletteThemePickerSelection(
      items: unmodifiableItems,
      query: query,
      persistedActiveId: persistedActiveId,
      selectActiveIfEmpty: selectActiveIfEmpty,
      preserveItemId: preserveItemId,
    ),
  );
}
