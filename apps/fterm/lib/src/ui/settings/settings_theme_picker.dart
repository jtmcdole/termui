import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart'
    show XFile, XTypeGroup, openFile;
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;

import '../../themes/theme_catalog_controller.dart';
import '../../themes/theme_catalog_models.dart';
import '../../themes/theme_user_store.dart'
    show ThemeStoreQuotaException, maxLooseThemeBytes, maxThemeBundleBytes;
import '../../workspace/fterm_workspace_controller.dart';
import '../fterm_overlays.dart';
import 'settings_primitives.dart';

/// Injectable file-picker callback used by [SettingsThemePicker] for importing
/// loose Ghostty theme files or `v1` JSON theme bundles.
typedef ThemeImportFilePicker =
    Future<({String filename, Uint8List bytes})?> Function();

/// Reads [file] for theme import after verifying its byte length against
/// [maxThemeBundleBytes] (for `.json` bundles) or [maxLooseThemeBytes].
@visibleForTesting
Future<({String filename, Uint8List bytes})> readBoundedThemeImportFile(
  XFile file,
) async {
  final isJson = file.name.trim().toLowerCase().endsWith('.json');
  final maxBytes = isJson ? maxThemeBundleBytes : maxLooseThemeBytes;
  final byteLength = await file.length();
  if (byteLength > maxBytes) {
    throw ThemeStoreQuotaException(
      'Theme file "${file.name}" ($byteLength bytes) exceeds the '
      '$maxBytes-byte limit.',
      byteLength: byteLength,
      maxBytes: maxBytes,
    );
  }
  final bytes = await file.readAsBytes();
  return (filename: file.name, bytes: bytes);
}

/// Counterpart light/dark pairing metadata rendered inside the fixed-height
/// header bar of [SettingsThemeSpecimenPreview].
final class SettingsThemePairing {
  /// Opposite brightness slot that [counterpart] applies to.
  final tui.TerminalBrightness targetSlot;

  /// Counterpart catalog entry (opposite brightness of the edited slot).
  final ThemeCatalogEntry counterpart;

  /// Whether [targetSlot] is already assigned to [counterpart].
  final bool isPaired;

  /// Assigns [counterpart] to [targetSlot].
  final VoidCallback onApply;

  /// Creates a [SettingsThemePairing] descriptor.
  const SettingsThemePairing({
    required this.targetSlot,
    required this.counterpart,
    required this.isPaired,
    required this.onApply,
  });
}

/// Compact live ANSI specimen preview card rendered directly from a resolved
/// [tui.TerminalColorTheme] (foreground, background, cursor, selection, and
/// ANSI slots `0..15`).
final class SettingsThemeSpecimenPreview extends StatelessWidget {
  /// Resolved terminal color theme to preview.
  final tui.TerminalColorTheme theme;

  /// Active overlay palette used for the outer card frame.
  final FtermOverlayPalette palette;

  /// Whether the user has configured an explicit cursor color override.
  final bool hasCustomCursorColor;

  /// Optional light/dark counterpart pairing action or confirmed status
  /// rendered inside the fixed-height header bar.
  final SettingsThemePairing? pairing;

  /// Creates a [SettingsThemeSpecimenPreview].
  const SettingsThemeSpecimenPreview({
    super.key,
    required this.theme,
    required this.palette,
    this.hasCustomCursorColor = false,
    this.pairing,
  });

  Widget _buildHeaderBar(BuildContext context) {
    final polarityLabel = theme.brightness == tui.TerminalBrightness.dark
        ? 'Dark'
        : 'Light';
    final scaledChipFontSize = MediaQuery.textScalerOf(context).scale(10.5);
    final minHeaderHeight = math.max(30.0, scaledChipFontSize * 1.4 + 13.0);
    final leftTitle = Row(
      children: [
        Flexible(
          child: Text(
            theme.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: palette.foreground,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          polarityLabel,
          style: TextStyle(fontSize: 10.5, color: palette.muted),
        ),
      ],
    );
    final trailing = _buildPairingControl();

    return Container(
      key: const ValueKey('settings-theme-specimen-header'),
      constraints: BoxConstraints(minHeight: minHeaderHeight),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        color: palette.surfaceAlt,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxActionWidth = math.max(0.0, constraints.maxWidth * 0.58);
          return Row(
            children: [
              Expanded(child: leftTitle),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxActionWidth),
                  child: trailing,
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget? _buildPairingControl() {
    final pairing = this.pairing;
    if (pairing == null) return null;
    final slotWord = pairing.targetSlot == tui.TerminalBrightness.light
        ? 'Light'
        : 'Dark';
    if (pairing.isPaired) {
      return Tooltip(
        message: '$slotWord Theme is set to ${pairing.counterpart.name}',
        child: Container(
          key: const ValueKey('settings-theme-pair-status'),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Row(
            mainAxisSize: .min,
            children: [
              Icon(Icons.check, size: 12, color: palette.muted),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  'Paired: ${pairing.counterpart.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: palette.muted),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Tooltip(
      message: 'Set $slotWord Theme to ${pairing.counterpart.name}',
      child: Semantics(
        button: true,
        enabled: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: const ValueKey('settings-theme-pair-chip'),
            borderRadius: BorderRadius.circular(4),
            onTap: pairing.onApply,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: palette.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: palette.accent.withValues(alpha: 0.55),
                ),
              ),
              child: Row(
                mainAxisSize: .min,
                children: [
                  Icon(Icons.contrast, size: 12, color: palette.foreground),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Pair $slotWord: ${pairing.counterpart.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: palette.foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bg = Color(theme.background.argb);
    final fg = Color(theme.foreground.argb);
    final selBg = Color(theme.selectionBackground.argb);
    final selFg = Color((theme.selectionForeground ?? theme.foreground).argb);
    final useInverseCursor = theme.id == 'termui_dark' && !hasCustomCursorColor;
    final cursorBg = useInverseCursor ? fg : Color(theme.cursorColor.argb);
    final cursorFg = useInverseCursor ? bg : Color(theme.cursorTextColor.argb);

    const monoStyle = TextStyle(
      fontFamily: 'Cascadia Mono',
      fontSize: 11.5,
      height: 1.35,
    );

    return Container(
      key: const ValueKey('settings-theme-specimen-preview'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .stretch,
        children: [
          _buildHeaderBar(context),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .stretch,
              children: [
                RichText(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  text: TextSpan(
                    style: monoStyle.copyWith(color: fg),
                    children: [
                      TextSpan(
                        text: 'fterm',
                        style: TextStyle(color: Color(theme.ansi[2].argb)),
                      ),
                      const TextSpan(text: ' '),
                      TextSpan(
                        text: '~/termui',
                        style: TextStyle(color: Color(theme.ansi[6].argb)),
                      ),
                      const TextSpan(text: ' '),
                      TextSpan(
                        text: '(main)',
                        style: TextStyle(color: Color(theme.ansi[5].argb)),
                      ),
                      const TextSpan(text: r' $ git status '),
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          key: const ValueKey('settings-theme-specimen-cursor'),
                          width: 7,
                          height: 13,
                          color: cursorBg,
                          alignment: Alignment.center,
                          child: Text(
                            'a',
                            style: monoStyle.copyWith(
                              color: cursorFg,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 3),
                RichText(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  text: TextSpan(
                    style: monoStyle.copyWith(color: fg),
                    children: [
                      TextSpan(
                        text: '+77 themes ',
                        style: TextStyle(color: Color(theme.ansi[2].argb)),
                      ),
                      TextSpan(
                        text: '-1 legacy ',
                        style: TextStyle(color: Color(theme.ansi[1].argb)),
                      ),
                      TextSpan(
                        text: ' warn ',
                        style: TextStyle(color: Color(theme.ansi[3].argb)),
                      ),
                      TextSpan(
                        text: ' selected ',
                        style: TextStyle(backgroundColor: selBg, color: selFg),
                      ),
                      const TextSpan(text: ' '),
                      TextSpan(
                        text: 'docs',
                        style: TextStyle(
                          color: Color(theme.ansi[4].argb),
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                _AnsiPaletteStrip(
                  ansi: theme.ansi,
                  start: 0,
                  border: palette.border,
                ),
                const SizedBox(height: 3),
                _AnsiPaletteStrip(
                  ansi: theme.ansi,
                  start: 8,
                  border: palette.border,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final class _AnsiPaletteStrip extends StatelessWidget {
  final List<tui.Color> ansi;
  final int start;
  final Color border;

  const _AnsiPaletteStrip({
    required this.ansi,
    required this.start,
    required this.border,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var i = 0; i < 8; i++) ...[
        if (i > 0) const SizedBox(width: 3),
        Expanded(
          child: Container(
            height: 8,
            decoration: BoxDecoration(
              color: Color(ansi[start + i].argb),
              borderRadius: BorderRadius.circular(2),
              border: Border.all(
                color: border.withValues(alpha: 0.4),
                width: 0.5,
              ),
            ),
          ),
        ),
      ],
    ],
  );
}

sealed class _ThemePickerRowItem {
  const _ThemePickerRowItem();
}

final class _ThemePickerGroupHeader extends _ThemePickerRowItem {
  final ThemeVisualGroup group;
  final int count;

  const _ThemePickerGroupHeader(this.group, this.count);
}

final class _ThemePickerEntryRow extends _ThemePickerRowItem {
  final ThemeCatalogEntry entry;

  const _ThemePickerEntryRow(this.entry);
}

/// Searchable, filterable, OKLab-grouped terminal color theme picker for the
/// Settings overlay.
final class SettingsThemePicker extends StatefulWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether running on Web.
  final bool isWeb;

  /// Canonical theme ID currently assigned to the slot being edited.
  final String selectedThemeId;

  /// Optional resolved theme for the slot being edited, used as the reference
  /// signature for [ThemeSortMode.similar].
  final tui.TerminalColorTheme? referenceTheme;

  /// Callback invoked when the user selects a catalog entry.
  final ValueChanged<ThemeCatalogEntry> onSelectEntry;

  /// Optional injectable file picker seam for testing `Import Theme...`.
  final ThemeImportFilePicker? pickImportFile;

  /// Creates a [SettingsThemePicker].
  const SettingsThemePicker({
    super.key,
    required this.workspace,
    required this.palette,
    required this.isWeb,
    required this.selectedThemeId,
    required this.onSelectEntry,
    this.referenceTheme,
    this.pickImportFile,
  });

  @override
  State<SettingsThemePicker> createState() => _SettingsThemePickerState();
}

final class _SettingsThemePickerState extends State<SettingsThemePicker> {
  static const double _maxListHeight = 260.0;
  static const int _pageStepEntries = 8;

  late final TextEditingController _searchCtrl;
  late final FocusNode _searchFocusNode;
  late final FocusNode _listFocusNode;
  late final ScrollController _listScrollCtrl;
  late Listenable _mergedListenable;

  String _query = '';
  tui.TerminalBrightness? _polarityFilter;
  FtermThemeSource? _sourceFilter;
  ({String message, bool isError})? _statusNotice;
  bool _importing = false;
  final Set<String> _deletingIds = <String>{};

  // Keeps Similar-sort order anchored while arrow-scanning through entries so
  // stepping down does not re-sort the newly selected item back to index 0.
  ThemeOklabSignature? _similarSortAnchorOklab;
  String? _lastKeyboardSelectedId;
  double _lastHeaderHeight = 24.0;
  double _lastRowHeight = 30.0;

  // Memoization cache for filtered/sorted row list.
  List<ThemeCatalogEntry>? _cachedSourceEntries;
  String _cachedQuery = '';
  tui.TerminalBrightness? _cachedPolarity;
  FtermThemeSource? _cachedSource;
  ThemeSortMode? _cachedSortMode;
  ThemeOklabSignature? _cachedReferenceOklab;
  List<_ThemePickerRowItem> _cachedRows = const <_ThemePickerRowItem>[];

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController();
    _searchFocusNode = FocusNode(
      debugLabel: 'settings-theme-search',
      onKeyEvent: (_, event) =>
          _handleNavigationKeyEvent(event, allowHomeEnd: false),
    );
    _listFocusNode = FocusNode(
      debugLabel: 'settings-theme-list',
      onKeyEvent: (_, event) =>
          _handleNavigationKeyEvent(event, allowHomeEnd: true),
    );
    _listFocusNode.addListener(_onListFocusChanged);
    _listScrollCtrl = ScrollController();
    _mergedListenable = Listenable.merge([
      widget.workspace,
      widget.workspace.themeCatalog,
    ]);
    _scheduleEnsureLoaded();
  }

  @override
  void didUpdateWidget(SettingsThemePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      _mergedListenable = Listenable.merge([
        widget.workspace,
        widget.workspace.themeCatalog,
      ]);
      _cachedSourceEntries = null;
      _similarSortAnchorOklab = null;
      _lastKeyboardSelectedId = null;
      _deletingIds.clear();
      _scheduleEnsureLoaded();
    } else if (oldWidget.selectedThemeId != widget.selectedThemeId) {
      if (canonicalizeThemeId(widget.selectedThemeId) !=
          _lastKeyboardSelectedId) {
        _clearKeyboardAnchor();
      }
    } else if (oldWidget.referenceTheme != widget.referenceTheme) {
      _clearKeyboardAnchor();
    }
  }

  void _onListFocusChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _clearKeyboardAnchor() {
    _similarSortAnchorOklab = null;
    _lastKeyboardSelectedId = null;
  }

  void _scheduleEnsureLoaded() {
    if (widget.workspace.themeCatalog.isLoaded) return;
    scheduleMicrotask(() {
      if (!mounted) return;
      unawaited(widget.workspace.themeCatalog.ensureLoaded());
    });
  }

  @override
  void dispose() {
    _listFocusNode.removeListener(_onListFocusChanged);
    _listFocusNode.dispose();
    _searchFocusNode.dispose();
    _listScrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  KeyEventResult _handleNavigationKeyEvent(
    KeyEvent event, {
    required bool allowHomeEnd,
  }) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return .ignored;
    }
    final kb = HardwareKeyboard.instance;
    if (kb.isControlPressed ||
        kb.isAltPressed ||
        kb.isMetaPressed ||
        kb.isShiftPressed) {
      return .ignored;
    }
    if (!allowHomeEnd &&
        _searchCtrl.value.isComposingRangeValid &&
        !_searchCtrl.value.composing.isCollapsed) {
      return .ignored;
    }
    return switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => _stepSelection(1),
      LogicalKeyboardKey.arrowUp => _stepSelection(-1),
      LogicalKeyboardKey.pageDown => _stepSelection(_pageStepEntries),
      LogicalKeyboardKey.pageUp => _stepSelection(-_pageStepEntries),
      LogicalKeyboardKey.home when allowHomeEnd => _jumpToBoundary(
        toEnd: false,
      ),
      LogicalKeyboardKey.end when allowHomeEnd => _jumpToBoundary(toEnd: true),
      _ => .ignored,
    };
  }

  List<({int rowIndex, ThemeCatalogEntry entry})> _visibleEntryRows() => [
    for (var i = 0; i < _cachedRows.length; i++)
      if (_cachedRows[i] case _ThemePickerEntryRow(:final entry))
        (rowIndex: i, entry: entry),
  ];

  KeyEventResult _stepSelection(int delta) {
    final entries = _visibleEntryRows();
    if (entries.isEmpty) return .handled;
    final canonicalSelected = canonicalizeThemeId(widget.selectedThemeId);
    final currentIdx = entries.indexWhere(
      (item) => item.entry.id == canonicalSelected,
    );
    final nextIdx = currentIdx < 0
        ? (delta >= 0 ? 0 : entries.length - 1)
        : (currentIdx + delta).clamp(0, entries.length - 1);
    _selectEntryFromKeyboard(entries[nextIdx]);
    return .handled;
  }

  KeyEventResult _jumpToBoundary({required bool toEnd}) {
    final entries = _visibleEntryRows();
    if (entries.isEmpty) return .handled;
    _selectEntryFromKeyboard(toEnd ? entries.last : entries.first);
    return .handled;
  }

  void _selectEntryFromKeyboard(
    ({int rowIndex, ThemeCatalogEntry entry}) target,
  ) {
    if (widget.workspace.preferences.themeSortMode == ThemeSortMode.similar) {
      _similarSortAnchorOklab ??= _cachedReferenceOklab;
    }
    _lastKeyboardSelectedId = target.entry.id;
    _scrollRowIntoView(target.rowIndex);
    widget.onSelectEntry(target.entry);
  }

  void _scrollListToTop() {
    if (_listScrollCtrl.hasClients) {
      _listScrollCtrl.jumpTo(0);
    }
  }

  void _handleTapEntry(ThemeCatalogEntry entry) {
    _clearKeyboardAnchor();
    _listFocusNode.requestFocus();
    if (widget.workspace.preferences.themeSortMode == ThemeSortMode.similar) {
      _scrollListToTop();
    }
    widget.onSelectEntry(entry);
  }

  void _scrollRowIntoView(int rowIndex) {
    if (!_listScrollCtrl.hasClients ||
        rowIndex < 0 ||
        rowIndex >= _cachedRows.length) {
      return;
    }
    var top = 0.0;
    for (var i = 0; i < rowIndex; i++) {
      top += _cachedRows[i] is _ThemePickerGroupHeader
          ? _lastHeaderHeight
          : _lastRowHeight;
    }
    final bottom = top + _lastRowHeight;
    final revealTop =
        rowIndex > 0 && _cachedRows[rowIndex - 1] is _ThemePickerGroupHeader
        ? top - _lastHeaderHeight
        : top;
    final position = _listScrollCtrl.position;
    if (revealTop < position.pixels) {
      _listScrollCtrl.jumpTo(
        revealTop.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    } else if (bottom > position.pixels + position.viewportDimension) {
      _listScrollCtrl.jumpTo(
        (bottom - position.viewportDimension).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
  }

  List<_ThemePickerRowItem> _resolveRows(
    List<ThemeCatalogEntry> sourceEntries,
    ThemeSortMode sortMode,
    ThemeOklabSignature? activeOklab,
  ) {
    final referenceOklab = sortMode == ThemeSortMode.similar
        ? activeOklab
        : null;
    if (identical(_cachedSourceEntries, sourceEntries) &&
        _cachedQuery == _query &&
        _cachedPolarity == _polarityFilter &&
        _cachedSource == _sourceFilter &&
        _cachedSortMode == sortMode &&
        _cachedReferenceOklab == referenceOklab) {
      return _cachedRows;
    }

    final filtered = _filterEntries(sourceEntries);
    final rows = _sortAndGroupEntries(filtered, sortMode, referenceOklab);

    _cachedSourceEntries = sourceEntries;
    _cachedQuery = _query;
    _cachedPolarity = _polarityFilter;
    _cachedSource = _sourceFilter;
    _cachedSortMode = sortMode;
    _cachedReferenceOklab = referenceOklab;
    _cachedRows = rows;
    return rows;
  }

  List<ThemeCatalogEntry> _filterEntries(List<ThemeCatalogEntry> entries) {
    final q = _query.trim().toLowerCase();
    return [
      for (final entry in entries)
        if (_matchesFilters(entry, q)) entry,
    ];
  }

  bool _matchesFilters(ThemeCatalogEntry entry, String lowerQuery) {
    if (_polarityFilter != null && entry.brightness != _polarityFilter) {
      return false;
    }
    if (_sourceFilter != null && entry.source != _sourceFilter) {
      return false;
    }
    if (lowerQuery.isEmpty) return true;
    return entry.name.toLowerCase().contains(lowerQuery) ||
        entry.id.toLowerCase().contains(lowerQuery) ||
        entry.visualGroup.displayLabel.toLowerCase().contains(lowerQuery);
  }

  List<_ThemePickerRowItem> _sortAndGroupEntries(
    List<ThemeCatalogEntry> entries,
    ThemeSortMode sortMode,
    ThemeOklabSignature? activeOklab,
  ) => switch (sortMode) {
    ThemeSortMode.alphabetical => _sortAlphabetical(entries),
    ThemeSortMode.similar => _sortBySimilarity(entries, activeOklab!),
    ThemeSortMode.visualGroups => _groupByVisualOrder(entries),
  };

  List<_ThemePickerRowItem> _sortAlphabetical(List<ThemeCatalogEntry> entries) {
    final sorted = List<ThemeCatalogEntry>.of(entries)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return [for (final e in sorted) _ThemePickerEntryRow(e)];
  }

  List<_ThemePickerRowItem> _sortBySimilarity(
    List<ThemeCatalogEntry> entries,
    ThemeOklabSignature activeOklab,
  ) {
    final sorted = List<ThemeCatalogEntry>.of(entries)
      ..sort((a, b) {
        final da = oklabDistanceSquared(activeOklab, a.oklab);
        final db = oklabDistanceSquared(activeOklab, b.oklab);
        final cmp = da.compareTo(db);
        return cmp != 0
            ? cmp
            : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return [for (final e in sorted) _ThemePickerEntryRow(e)];
  }

  List<_ThemePickerRowItem> _groupByVisualOrder(
    List<ThemeCatalogEntry> entries,
  ) {
    final byGroup = <ThemeVisualGroup, List<ThemeCatalogEntry>>{};
    for (final entry in entries) {
      (byGroup[entry.visualGroup] ??= <ThemeCatalogEntry>[]).add(entry);
    }
    final rows = <_ThemePickerRowItem>[];
    for (final group in ThemeVisualGroup.values) {
      final bucket = byGroup[group];
      if (bucket == null || bucket.isEmpty) continue;
      bucket.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      rows.add(_ThemePickerGroupHeader(group, bucket.length));
      for (final entry in bucket) {
        rows.add(_ThemePickerEntryRow(entry));
      }
    }
    return rows;
  }

  Future<void> _handleImportTheme() async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _statusNotice = null;
    });
    try {
      final picked = await _pickFile();
      if (!mounted || picked == null) return;
      final imported = await widget.workspace.themeCatalog.importThemeBytes(
        picked.filename,
        picked.bytes,
      );
      if (!mounted) return;
      if (imported.isEmpty) {
        setState(() {
          _statusNotice = (
            message:
                'Import failed: no themes were saved from "${picked.filename}".',
            isError: true,
          );
        });
        return;
      }
      _clearKeyboardAnchor();
      widget.onSelectEntry(imported.first);
      setState(() {
        _statusNotice = (
          message: imported.length == 1
              ? 'Imported "${imported.first.name}".'
              : 'Imported ${imported.length} themes from "${picked.filename}".',
          isError: false,
        );
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _statusNotice = (message: 'Import failed: $error', isError: true);
      });
    } finally {
      if (mounted) {
        setState(() => _importing = false);
      }
    }
  }

  Future<({String filename, Uint8List bytes})?> _pickFile() async {
    if (widget.pickImportFile case final customPicker?) {
      return customPicker();
    }
    const themeTypeGroup = XTypeGroup(
      label: 'Terminal Themes',
      extensions: <String>['ghostty', 'theme', 'conf', 'json'],
    );
    const allFilesGroup = XTypeGroup(label: 'All Files');
    final file = await openFile(
      acceptedTypeGroups: const [themeTypeGroup, allFilesGroup],
    );
    if (file == null) return null;
    return readBoundedThemeImportFile(file);
  }

  Future<void> _handleDeleteUserTheme(ThemeCatalogEntry entry) async {
    if (!_deletingIds.add(entry.id)) return;
    final catalog = widget.workspace.themeCatalog;
    setState(() => _statusNotice = null);
    try {
      final deleted = await catalog.deleteUserTheme(entry.id);
      if (!mounted || !identical(widget.workspace.themeCatalog, catalog)) {
        return;
      }
      if (deleted) {
        _clearKeyboardAnchor();
      }
      setState(() {
        _statusNotice = deleted
            ? (message: 'Deleted "${entry.name}".', isError: false)
            : (message: 'Could not delete "${entry.name}".', isError: true);
      });
    } on Object catch (error) {
      if (!mounted || !identical(widget.workspace.themeCatalog, catalog)) {
        return;
      }
      setState(() {
        _statusNotice = (message: 'Delete failed: $error', isError: true);
      });
    } finally {
      _deletingIds.remove(entry.id);
      if (mounted) {
        setState(() {});
      }
    }
  }

  tui.TerminalColorTheme _resolveReferenceTheme(
    ThemeCatalogController catalog,
    String canonicalSelected,
  ) {
    if (widget.referenceTheme case final explicit?) {
      return explicit;
    }
    final active = widget.workspace.activeTerminalTheme;
    if (canonicalSelected == active.id) return active;
    final base = catalog.byId(canonicalSelected)?.theme ?? active;
    final overrides =
        widget.workspace.workspaceSettings.themeSettings.customOverrides;
    return overrides.isEmpty ? base : base.withOverrides(overrides);
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    return AnimatedBuilder(
      animation: _mergedListenable,
      builder: (context, _) {
        final catalog = widget.workspace.themeCatalog;
        final sortMode = widget.workspace.preferences.themeSortMode;
        final canonicalSelected = canonicalizeThemeId(widget.selectedThemeId);
        final activeOklab = sortMode == ThemeSortMode.similar
            ? (_similarSortAnchorOklab ??
                  ThemeOklabSignature.fromTheme(
                    _resolveReferenceTheme(catalog, canonicalSelected),
                  ))
            : null;
        final rows = _resolveRows(catalog.entries, sortMode, activeOklab);
        final isMissing = widget.workspace.isPersistedThemeMissing(
          widget.selectedThemeId,
        );

        return Column(
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          children: [
            if (isMissing) ...[
              _buildMissingThemeNotice(palette, canonicalSelected),
              const SizedBox(height: 8),
            ],
            _buildSearchField(palette),
            const SizedBox(height: 8),
            _buildFilterAndSortRow(palette, sortMode),
            const SizedBox(height: 8),
            _buildThemeList(context, palette, catalog, rows, canonicalSelected),
            const SizedBox(height: 8),
            _buildFooterActions(palette),
            if (_statusNotice case final notice?) ...[
              const SizedBox(height: 6),
              Text(
                notice.message,
                key: const ValueKey('settings-theme-import-status'),
                style: TextStyle(
                  fontSize: 11,
                  color: notice.isError ? palette.danger : palette.muted,
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildMissingThemeNotice(
    FtermOverlayPalette palette,
    String missingId,
  ) => Container(
    key: const ValueKey('settings-theme-missing-notice'),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: palette.warning.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: palette.warning.withValues(alpha: 0.5)),
    ),
    child: Text(
      'Saved theme "$missingId" was not found; showing fallback until '
      'restored or another theme is selected.',
      style: TextStyle(fontSize: 11, color: palette.foreground),
    ),
  );

  Widget _buildSearchField(FtermOverlayPalette palette) => SizedBox(
    height: 30,
    child: TextField(
      key: const ValueKey('settings-theme-search-field'),
      controller: _searchCtrl,
      focusNode: _searchFocusNode,
      style: TextStyle(fontSize: 12, color: palette.foreground),
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Search themes by name or color group...',
        hintStyle: TextStyle(fontSize: 12, color: palette.muted),
        prefixIcon: Icon(Icons.search, size: 15, color: palette.muted),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                key: const ValueKey('settings-theme-search-clear'),
                icon: Icon(Icons.close, size: 14, color: palette.muted),
                padding: EdgeInsets.zero,
                onPressed: () {
                  _searchCtrl.clear();
                  _clearKeyboardAnchor();
                  setState(() => _query = '');
                },
              ),
        filled: true,
        fillColor: palette.surfaceAlt,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide(color: palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide(color: palette.accent),
        ),
      ),
      onChanged: (value) {
        _clearKeyboardAnchor();
        setState(() => _query = value);
      },
    ),
  );

  Widget _buildFilterAndSortRow(
    FtermOverlayPalette palette,
    ThemeSortMode sortMode,
  ) => Wrap(
    spacing: 6,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _buildPill(
        key: const ValueKey('settings-theme-polarity-all'),
        label: 'All',
        selected: _polarityFilter == null,
        palette: palette,
        onTap: () {
          _clearKeyboardAnchor();
          setState(() => _polarityFilter = null);
        },
      ),
      _buildPill(
        key: const ValueKey('settings-theme-polarity-dark'),
        label: 'Dark',
        selected: _polarityFilter == tui.TerminalBrightness.dark,
        palette: palette,
        onTap: () {
          _clearKeyboardAnchor();
          setState(() => _polarityFilter = tui.TerminalBrightness.dark);
        },
      ),
      _buildPill(
        key: const ValueKey('settings-theme-polarity-light'),
        label: 'Light',
        selected: _polarityFilter == tui.TerminalBrightness.light,
        palette: palette,
        onTap: () {
          _clearKeyboardAnchor();
          setState(() => _polarityFilter = tui.TerminalBrightness.light);
        },
      ),
      SizedBox(
        height: 16,
        child: VerticalDivider(width: 8, color: palette.border),
      ),
      _buildPill(
        key: const ValueKey('settings-theme-source-all'),
        label: 'Any Source',
        selected: _sourceFilter == null,
        palette: palette,
        onTap: () {
          _clearKeyboardAnchor();
          setState(() => _sourceFilter = null);
        },
      ),
      for (final source in FtermThemeSource.values)
        _buildPill(
          key: ValueKey('settings-theme-source-${source.wireName}'),
          label: source.displayLabel,
          selected: _sourceFilter == source,
          palette: palette,
          onTap: () {
            _clearKeyboardAnchor();
            setState(() => _sourceFilter = source);
          },
        ),
      SizedBox(
        height: 16,
        child: VerticalDivider(width: 8, color: palette.border),
      ),
      for (final mode in ThemeSortMode.values)
        _buildPill(
          key: ValueKey('settings-theme-sort-${mode.wireName}'),
          label: mode.displayLabel,
          selected: sortMode == mode,
          palette: palette,
          onTap: () {
            final hadAnchor =
                _similarSortAnchorOklab != null ||
                _lastKeyboardSelectedId != null;
            _clearKeyboardAnchor();
            if (sortMode != mode || hadAnchor) {
              _scrollListToTop();
            }
            if (sortMode == mode && hadAnchor) {
              setState(() {});
            }
            widget.workspace.setThemeSortMode(mode);
          },
        ),
    ],
  );

  Widget _buildPill({
    required Key key,
    required String label,
    required bool selected,
    required FtermOverlayPalette palette,
    required VoidCallback onTap,
  }) => InkWell(
    key: key,
    borderRadius: BorderRadius.circular(4),
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: selected ? palette.accent : palette.surfaceAlt,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: selected ? palette.accent : palette.border),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected
              ? settingsContrastingOnColor(palette.accent)
              : palette.foreground,
        ),
      ),
    ),
  );

  Widget _buildThemeList(
    BuildContext context,
    FtermOverlayPalette palette,
    ThemeCatalogController catalog,
    List<_ThemePickerRowItem> rows,
    String canonicalSelected,
  ) {
    if (rows.isEmpty) {
      return Container(
        key: const ValueKey('settings-theme-empty-state'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.surfaceAlt,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: palette.border),
        ),
        child: Text(
          catalog.isLoading
              ? 'Loading themes...'
              : 'No themes match the current filter.',
          style: TextStyle(fontSize: 12, color: palette.muted),
        ),
      );
    }

    final textScaler = MediaQuery.textScalerOf(context);
    final headerHeight = math.max(24.0, textScaler.scale(10.5) * 1.4 + 8.0);
    final rowHeight = math.max(30.0, textScaler.scale(12.0) * 1.4 + 12.0);
    _lastHeaderHeight = headerHeight;
    _lastRowHeight = rowHeight;

    var totalHeight = 0.0;
    for (final row in rows) {
      totalHeight += row is _ThemePickerGroupHeader ? headerHeight : rowHeight;
    }
    final viewportHeight = math.min(_maxListHeight, totalHeight);

    return Focus(
      focusNode: _listFocusNode,
      child: Container(
        clipBehavior: Clip.antiAlias,
        padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: palette.surfaceAlt,
          borderRadius: BorderRadius.circular(4),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: _listFocusNode.hasFocus ? palette.accent : palette.border,
          ),
        ),
        child: SizedBox(
          height: viewportHeight,
          child: Scrollbar(
            controller: _listScrollCtrl,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: ListView.custom(
                key: const ValueKey('settings-theme-list'),
                controller: _listScrollCtrl,
                padding: EdgeInsets.zero,
                semanticChildCount: rows.length,
                itemExtentBuilder: (index, _) =>
                    rows[index] is _ThemePickerGroupHeader
                    ? headerHeight
                    : rowHeight,
                childrenDelegate: _ExactExtentBuilderDelegate(
                  (context, index) => switch (rows[index]) {
                    _ThemePickerGroupHeader(:final group, :final count) =>
                      _buildGroupHeader(palette, group, count),
                    _ThemePickerEntryRow(:final entry) => _buildThemeRow(
                      palette,
                      entry,
                      selected: entry.id == canonicalSelected,
                    ),
                  },
                  childCount: rows.length,
                  totalExtent: totalHeight,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroupHeader(
    FtermOverlayPalette palette,
    ThemeVisualGroup group,
    int count,
  ) => Container(
    key: ValueKey('settings-theme-group-${group.wireName}'),
    alignment: Alignment.centerLeft,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    color: palette.surface,
    child: Text(
      '${group.displayLabel} ($count)',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        color: palette.muted,
      ),
    ),
  );

  Widget _buildThemeRow(
    FtermOverlayPalette palette,
    ThemeCatalogEntry entry, {
    required bool selected,
  }) => InkWell(
    key: ValueKey('settings-theme-row-${entry.id}'),
    canRequestFocus: false,
    onTap: () => _handleTapEntry(entry),
    child: Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: selected ? palette.accent.withValues(alpha: 0.16) : null,
      child: Row(
        children: [
          _ThemeSwatchDots(theme: entry.theme, border: palette.border),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: palette.foreground,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            entry.brightness == tui.TerminalBrightness.dark ? 'Dark' : 'Light',
            style: TextStyle(fontSize: 10.5, color: palette.muted),
          ),
          if (entry.source == FtermThemeSource.user) ...[
            const SizedBox(width: 6),
            _buildUserRowAction(palette, entry),
          ],
          if (selected) ...[
            const SizedBox(width: 6),
            Icon(Icons.check, size: 14, color: palette.accent),
          ],
        ],
      ),
    ),
  );

  Widget _buildUserRowAction(
    FtermOverlayPalette palette,
    ThemeCatalogEntry entry,
  ) {
    if (entry.canDelete) {
      final deleting = _deletingIds.contains(entry.id);
      return Tooltip(
        message: 'Delete user theme',
        child: InkWell(
          key: ValueKey('settings-theme-delete-${entry.id}'),
          borderRadius: BorderRadius.circular(3),
          onTap: deleting
              ? null
              : () => unawaited(_handleDeleteUserTheme(entry)),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Icon(
              Icons.delete_outline,
              size: 14,
              color: deleting ? palette.muted : palette.danger,
            ),
          ),
        ),
      );
    }
    if (!widget.isWeb) {
      return Tooltip(
        message: 'Open Themes Folder (bundle theme)',
        child: InkWell(
          key: ValueKey('settings-theme-bundle-folder-${entry.id}'),
          borderRadius: BorderRadius.circular(3),
          onTap: () => unawaited(widget.workspace.openThemesFolder()),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Icon(Icons.folder_open, size: 14, color: palette.muted),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildFooterActions(FtermOverlayPalette palette) => Wrap(
    spacing: 8,
    runSpacing: 6,
    children: [
      OutlinedButton.icon(
        key: const ValueKey('settings-theme-import-button'),
        onPressed: _importing ? null : () => unawaited(_handleImportTheme()),
        icon: const Icon(Icons.file_upload_outlined, size: 14),
        label: Text(_importing ? 'Importing...' : 'Import Theme...'),
      ),
      if (!widget.isWeb)
        OutlinedButton.icon(
          key: const ValueKey('settings-theme-open-folder-button'),
          onPressed: () => unawaited(widget.workspace.openThemesFolder()),
          icon: const Icon(Icons.folder_open, size: 14),
          label: const Text('Open Themes Folder'),
        ),
    ],
  );
}

final class _ThemeSwatchDots extends StatelessWidget {
  final tui.TerminalColorTheme theme;
  final Color border;

  const _ThemeSwatchDots({required this.theme, required this.border});

  @override
  Widget build(BuildContext context) {
    final colors = <Color>[
      Color(theme.background.argb),
      Color(theme.foreground.argb),
      Color(theme.ansi[1].argb),
      Color(theme.ansi[2].argb),
      Color(theme.ansi[4].argb),
      Color(theme.ansi[5].argb),
    ];
    return Row(
      mainAxisSize: .min,
      children: [
        for (var i = 0; i < colors.length; i++) ...[
          if (i > 0) const SizedBox(width: 2),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: colors[i],
              shape: BoxShape.circle,
              border: Border.all(
                color: border.withValues(alpha: 0.6),
                width: 0.5,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

final class _ExactExtentBuilderDelegate extends SliverChildBuilderDelegate {
  final double totalExtent;

  _ExactExtentBuilderDelegate(
    super.builder, {
    required super.childCount,
    required this.totalExtent,
  });

  @override
  double estimateMaxScrollOffset(
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) => totalExtent;
}
