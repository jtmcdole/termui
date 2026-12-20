import 'dart:typed_data';

import 'package:termui/termui.dart' as tui;

import 'theme_catalog_models.dart';
import 'theme_user_store.dart';

/// Display row emitted by [buildThemePickerRows] for the Settings theme picker.
sealed class ThemePickerRowItem {
  /// Base constructor for [ThemePickerRowItem] variants.
  const ThemePickerRowItem();
}

/// Visual-group section header row rendered in [ThemeSortMode.visualGroups].
final class ThemePickerGroupHeader extends ThemePickerRowItem {
  /// Visual hue/luminance group represented by this header.
  final ThemeVisualGroup group;

  /// Number of visible theme entries beneath this header.
  final int count;

  /// Creates a [ThemePickerGroupHeader].
  const ThemePickerGroupHeader(this.group, this.count);
}

/// Selectable catalog entry row rendered in the Settings theme picker.
final class ThemePickerEntryRow extends ThemePickerRowItem {
  /// Catalog entry rendered by this row.
  final ThemeCatalogEntry entry;

  /// Creates a [ThemePickerEntryRow].
  const ThemePickerEntryRow(this.entry);
}

/// Counterpart light/dark pairing metadata resolved for the currently edited
/// theme slot.
final class ThemePairingTarget {
  /// Opposite brightness slot that [counterpart] applies to.
  final tui.TerminalBrightness targetSlot;

  /// Counterpart catalog entry (opposite brightness of the edited slot).
  final ThemeCatalogEntry counterpart;

  /// Whether [targetSlot] is already assigned to [counterpart].
  final bool isPaired;

  /// Creates a [ThemePairingTarget].
  const ThemePairingTarget({
    required this.targetSlot,
    required this.counterpart,
    required this.isPaired,
  });
}

/// Filters, sorts, and optionally buckets [entries] into display rows for the
/// Settings theme picker.
///
/// When [sortMode] is [ThemeSortMode.similar], [referenceOklab] must be
/// non-null.
List<ThemePickerRowItem> buildThemePickerRows({
  required List<ThemeCatalogEntry> entries,
  required ThemeSortMode sortMode,
  String query = '',
  tui.TerminalBrightness? polarityFilter,
  FtermThemeSource? sourceFilter,
  ThemeOklabSignature? referenceOklab,
}) {
  final filtered = _filterEntries(
    entries,
    lowerQuery: query.trim().toLowerCase(),
    polarityFilter: polarityFilter,
    sourceFilter: sourceFilter,
  );
  return switch (sortMode) {
    .alphabetical => _sortAlphabetical(filtered),
    .similar => _sortBySimilarity(
      filtered,
      referenceOklab ?? (throw ArgumentError.notNull('referenceOklab')),
    ),
    .visualGroups => _groupByVisualOrder(filtered),
  };
}

List<ThemeCatalogEntry> _filterEntries(
  List<ThemeCatalogEntry> entries, {
  required String lowerQuery,
  required tui.TerminalBrightness? polarityFilter,
  required FtermThemeSource? sourceFilter,
}) => <ThemeCatalogEntry>[
  for (final entry in entries)
    if (_matchesFilters(
      entry,
      lowerQuery: lowerQuery,
      polarityFilter: polarityFilter,
      sourceFilter: sourceFilter,
    ))
      entry,
];

bool _matchesFilters(
  ThemeCatalogEntry entry, {
  required String lowerQuery,
  required tui.TerminalBrightness? polarityFilter,
  required FtermThemeSource? sourceFilter,
}) {
  if (polarityFilter != null && entry.brightness != polarityFilter) {
    return false;
  }
  if (sourceFilter != null && entry.source != sourceFilter) {
    return false;
  }
  if (lowerQuery.isEmpty) return true;
  return entry.name.toLowerCase().contains(lowerQuery) ||
      entry.id.toLowerCase().contains(lowerQuery) ||
      entry.visualGroup.displayLabel.toLowerCase().contains(lowerQuery);
}

int _compareNameTieBreak(ThemeCatalogEntry a, ThemeCatalogEntry b) {
  final sourceCmp = a.source.index.compareTo(b.source.index);
  return sourceCmp != 0 ? sourceCmp : a.id.compareTo(b.id);
}

List<ThemePickerRowItem> _sortAlphabetical(List<ThemeCatalogEntry> entries) {
  final keyed =
      <({ThemeCatalogEntry entry, String lowerName})>[
        for (final entry in entries)
          (entry: entry, lowerName: entry.name.toLowerCase()),
      ]..sort((a, b) {
        final cmp = a.lowerName.compareTo(b.lowerName);
        return cmp != 0 ? cmp : _compareNameTieBreak(a.entry, b.entry);
      });
  return <ThemePickerRowItem>[
    for (final item in keyed) ThemePickerEntryRow(item.entry),
  ];
}

List<ThemePickerRowItem> _sortBySimilarity(
  List<ThemeCatalogEntry> entries,
  ThemeOklabSignature referenceOklab,
) {
  final keyed = <({ThemeCatalogEntry entry, double distance})>[
    for (final entry in entries)
      (
        entry: entry,
        distance: oklabDistanceSquared(referenceOklab, entry.oklab),
      ),
  ];
  keyed.sort((a, b) {
    final distanceCmp = a.distance.compareTo(b.distance);
    if (distanceCmp != 0) return distanceCmp;
    final nameCmp = a.entry.name.toLowerCase().compareTo(
      b.entry.name.toLowerCase(),
    );
    return nameCmp != 0 ? nameCmp : _compareNameTieBreak(a.entry, b.entry);
  });
  return <ThemePickerRowItem>[
    for (final item in keyed) ThemePickerEntryRow(item.entry),
  ];
}

List<ThemePickerRowItem> _groupByVisualOrder(List<ThemeCatalogEntry> entries) {
  final byGroup =
      <ThemeVisualGroup, List<({ThemeCatalogEntry entry, String lowerName})>>{};
  for (final entry in entries) {
    (byGroup[entry.visualGroup] ??=
            <({ThemeCatalogEntry entry, String lowerName})>[])
        .add((entry: entry, lowerName: entry.name.toLowerCase()));
  }
  final rows = <ThemePickerRowItem>[];
  for (final group in ThemeVisualGroup.values) {
    final bucket = byGroup[group];
    if (bucket == null || bucket.isEmpty) continue;
    bucket.sort((a, b) {
      final cmp = a.lowerName.compareTo(b.lowerName);
      return cmp != 0 ? cmp : _compareNameTieBreak(a.entry, b.entry);
    });
    rows.add(ThemePickerGroupHeader(group, bucket.length));
    for (final item in bucket) {
      rows.add(ThemePickerEntryRow(item.entry));
    }
  }
  return rows;
}

/// Steps keyboard selection across selectable [ThemePickerEntryRow] items in
/// [rows] by [delta] relative to [selectedThemeId], clamping to list bounds.
///
/// Returns `null` when [rows] contains no selectable entries.
({int rowIndex, ThemeCatalogEntry entry})? stepThemePickerSelection(
  List<ThemePickerRowItem> rows, {
  required String selectedThemeId,
  required int delta,
}) {
  final entries = _visibleEntryRows(rows);
  if (entries.isEmpty) return null;
  final canonicalSelected = canonicalizeThemeId(selectedThemeId);
  final currentIdx = entries.indexWhere(
    (item) => item.entry.id == canonicalSelected,
  );
  final nextIdx = currentIdx < 0
      ? (delta >= 0 ? 0 : entries.length - 1)
      : (currentIdx + delta).clamp(0, entries.length - 1);
  return entries[nextIdx];
}

/// Jumps keyboard selection to the first (`toEnd: false`) or last
/// (`toEnd: true`) selectable [ThemePickerEntryRow] in [rows].
///
/// Returns `null` when [rows] contains no selectable entries.
({int rowIndex, ThemeCatalogEntry entry})? jumpThemePickerBoundary(
  List<ThemePickerRowItem> rows, {
  required bool toEnd,
}) {
  final entries = _visibleEntryRows(rows);
  if (entries.isEmpty) return null;
  return toEnd ? entries.last : entries.first;
}

List<({int rowIndex, ThemeCatalogEntry entry})> _visibleEntryRows(
  List<ThemePickerRowItem> rows,
) => <({int rowIndex, ThemeCatalogEntry entry})>[
  for (var i = 0; i < rows.length; i++)
    if (rows[i] case ThemePickerEntryRow(:final entry))
      (rowIndex: i, entry: entry),
];

/// Resolves counterpart light/dark pairing metadata for [selectedEntry] when
/// editing [editingSlot].
///
/// Returns `null` when [selectedEntry] does not match [editingSlot] polarity,
/// has no `pairedThemeId`, or its counterpart is missing or shares
/// [editingSlot] polarity.
ThemePairingTarget? resolveThemePairing({
  required ThemeCatalogEntry? selectedEntry,
  required tui.TerminalBrightness editingSlot,
  required String darkThemeId,
  required String lightThemeId,
  required ThemeCatalogEntry? Function(String id) lookupById,
}) {
  if (selectedEntry == null || selectedEntry.brightness != editingSlot) {
    return null;
  }
  final pairId = selectedEntry.pairedThemeId;
  if (pairId == null) return null;
  final counterpart = lookupById(pairId);
  if (counterpart == null || counterpart.brightness == editingSlot) {
    return null;
  }
  final tui.TerminalBrightness targetSlot = editingSlot == .dark
      ? .light
      : .dark;
  final oppositeSlotId = targetSlot == .light
      ? canonicalizeThemeId(lightThemeId)
      : canonicalizeThemeId(darkThemeId);
  return ThemePairingTarget(
    targetSlot: targetSlot,
    counterpart: counterpart,
    isPaired: counterpart.id == oppositeSlotId,
  );
}

/// Streams a theme import payload from [openRead] while enforcing the
/// per-format byte limit ([maxThemeBundleBytes] for `.json` bundles,
/// [maxLooseThemeBytes] otherwise).
///
/// Fast-fails when [reportedLength] is negative or exceeds the format limit,
/// and also caps streamed bytes to protect against special files (FIFOs,
/// `/dev/zero`, `/proc/*`) or growing files reporting `0` length.
Future<({String filename, Uint8List bytes})> readBoundedThemeImportStream({
  required String filename,
  required int? reportedLength,
  required Stream<Uint8List> Function() openRead,
}) async {
  final isJson = isJsonThemeImportFilename(filename);
  final maxBytes = isJson ? maxThemeBundleBytes : maxLooseThemeBytes;
  if (reportedLength != null &&
      (reportedLength < 0 || reportedLength > maxBytes)) {
    throw ThemeStoreQuotaException(
      'Theme file "$filename" ($reportedLength bytes) exceeds the '
      '$maxBytes-byte limit.',
      byteLength: reportedLength,
      maxBytes: maxBytes,
    );
  }
  final builder = BytesBuilder(copy: false);
  var totalBytes = 0;
  await for (final chunk in openRead()) {
    totalBytes += chunk.length;
    if (totalBytes > maxBytes) {
      throw ThemeStoreQuotaException(
        'Theme file "$filename" ($totalBytes bytes) exceeds the '
        '$maxBytes-byte limit.',
        byteLength: totalBytes,
        maxBytes: maxBytes,
      );
    }
    builder.add(chunk);
  }
  return (filename: filename, bytes: builder.takeBytes());
}
