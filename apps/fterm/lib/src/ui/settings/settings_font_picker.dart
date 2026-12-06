import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, kIsWeb, visibleForTesting;
import 'package:material_ui/material_ui.dart';
import 'package:termui_flutter/termui_flutter.dart' show GlyphStyleVariant;

import '../../font_loader.dart';
import '../../fonts/google_font_service.dart' show GoogleFontLoadException;
import '../../fonts/system_font_models.dart';
import '../../workspace/fterm_workspace_controller.dart';
import '../fterm_overlays.dart';
import 'settings_primitives.dart';

/// Compact single-row terminal font family selector with a lazy inline catalog
/// drawer for Bundled, System, Google, and custom Web/CSS fonts.
final class SettingsFontFamilyRow extends StatefulWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether `fterm` is running in a Web browser environment.
  final bool isWeb;

  /// Whether the inline font catalog drawer starts expanded on mount.
  final bool initiallyExpanded;

  /// Creates the terminal font family selector row.
  const SettingsFontFamilyRow({
    super.key,
    required this.workspace,
    required this.palette,
    required this.isWeb,
    this.initiallyExpanded = false,
  });

  @override
  State<SettingsFontFamilyRow> createState() => SettingsFontFamilyRowState();
}

/// State backing [SettingsFontFamilyRow].
final class SettingsFontFamilyRowState extends State<SettingsFontFamilyRow> {
  late final TextEditingController _searchCtrl;
  late final TextEditingController _customCtrl;
  late Listenable _mergedListenable;
  late bool _expanded;
  String _query = '';
  FtermFontSource? _sourceFilter;
  bool _monospaceOnly = true;
  List<FontCatalogEntry>? _cachedSourceEntries;
  String _cachedQuery = '';
  FtermFontSource? _cachedSourceFilter;
  bool _cachedMonospaceOnly = true;
  bool _cachedHasExactMatch = true;
  List<FontCatalogEntry>? _cachedFiltered;

  /// Latest filtered catalog entries produced for the expanded picker panel.
  @visibleForTesting
  List<FontCatalogEntry>? get debugFilteredEntries => _cachedFiltered;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
    _searchCtrl = TextEditingController();
    _customCtrl = TextEditingController();
    _mergedListenable = Listenable.merge([
      widget.workspace,
      widget.workspace.fontCatalog,
    ]);
    if (_expanded) {
      _scheduleEnsureLoaded();
    }
  }

  @override
  void didUpdateWidget(SettingsFontFamilyRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      _mergedListenable = Listenable.merge([
        widget.workspace,
        widget.workspace.fontCatalog,
      ]);
      if (_expanded) {
        _scheduleEnsureLoaded();
      }
    }
  }

  void _scheduleEnsureLoaded() {
    scheduleMicrotask(() {
      if (mounted && _expanded) {
        unawaited(widget.workspace.fontCatalog.ensureLoaded());
      }
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _customCtrl.dispose();
    super.dispose();
  }

  void _toggleExpanded() {
    final next = !_expanded;
    setState(() => _expanded = next);
    if (next) {
      unawaited(widget.workspace.fontCatalog.ensureLoaded());
    }
  }

  Future<void> _selectFont(String family, FtermFontSource source) async {
    try {
      await widget.workspace.selectFont(family, source: source);
    } on GoogleFontLoadException {
      // FontCatalogController records FontLoadError and notifies listeners.
    } on Object catch (error) {
      debugPrint('SettingsFontFamilyRow: font selection failed: $error');
    }
  }

  void _applyCustomFamily() {
    final customText = _customCtrl.text;
    final raw = customText.trim().isNotEmpty
        ? customText
        : (widget.isWeb ? '' : _query);
    final clean = sanitizeFontFamily(raw);
    if (clean == null) return;
    _customCtrl.clear();
    final bundledMatch = matchBundledFontFamily(clean);
    final resolvedFamily = bundledMatch ?? clean;
    final source = bundledMatch != null
        ? FtermFontSource.bundled
        : FtermFontSource.system;
    unawaited(_selectFont(resolvedFamily, source));
  }

  static bool _hasExactCatalogMatch(
    List<FontCatalogEntry> entries,
    String trimmedQuery,
  ) {
    if (trimmedQuery.isEmpty) return true;
    final lower = trimmedQuery.toLowerCase();
    for (final entry in entries) {
      if (entry.family.toLowerCase() == lower) return true;
    }
    return false;
  }

  ({List<FontCatalogEntry> filtered, bool hasExactMatch})
  _resolveFilteredCatalog(List<FontCatalogEntry> entries) {
    final cached = _cachedFiltered;
    if (cached != null &&
        identical(_cachedSourceEntries, entries) &&
        _cachedQuery == _query &&
        _cachedSourceFilter == _sourceFilter &&
        _cachedMonospaceOnly == _monospaceOnly) {
      return (filtered: cached, hasExactMatch: _cachedHasExactMatch);
    }
    final filtered = filterFontCatalog(
      entries,
      query: _query,
      sourceFilter: _sourceFilter,
      monospaceOnly: _monospaceOnly,
    );
    final hasExactMatch = _hasExactCatalogMatch(entries, _query.trim());
    _cachedSourceEntries = entries;
    _cachedQuery = _query;
    _cachedSourceFilter = _sourceFilter;
    _cachedMonospaceOnly = _monospaceOnly;
    _cachedFiltered = filtered;
    _cachedHasExactMatch = hasExactMatch;
    return (filtered: filtered, hasExactMatch: hasExactMatch);
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final catalog = ws.fontCatalog;
    final palette = widget.palette;

    return ListenableBuilder(
      listenable: _mergedListenable,
      builder: (_, _) {
        final activeFamily = ws.effectiveFontFamily;
        final activeSource = ws.activeFontSource;
        final hasOverride =
            activeSource != .bundled || activeFamily != castPrimaryFontFamily;
        final showMissingNotice = catalog.isPersistedSystemFontMissing(
          activeFamily,
          activeSource,
        );
        final resolvedCatalog = _expanded
            ? _resolveFilteredCatalog(catalog.entries)
            : null;

        return SettingsSpacedColumn(
          spacing: 8,
          children: [
            _FontFamilyControlRow(
              activeFamily: activeFamily,
              activeSource: activeSource,
              expanded: _expanded,
              hasOverride: hasOverride,
              showMissingNotice: showMissingNotice,
              palette: palette,
              onToggleExpanded: _toggleExpanded,
              onReset: ws.resetFontFamily,
            ),
            if (resolvedCatalog != null)
              _ExpandedFontPickerPanel(
                palette: palette,
                isWeb: widget.isWeb,
                searchController: _searchCtrl,
                customController: _customCtrl,
                query: _query,
                sourceFilter: _sourceFilter,
                monospaceOnly: _monospaceOnly,
                activeFamily: activeFamily,
                activeSource: activeSource,
                isDiscoveringSystemFonts: catalog.isDiscoveringSystemFonts,
                loadState: catalog.loadState,
                showCustomInput: widget.isWeb || !resolvedCatalog.hasExactMatch,
                filteredEntries: resolvedCatalog.filtered,
                onQueryChanged: (value) => setState(() {
                  _query = value;
                  if (!widget.isWeb && _customCtrl.text.isNotEmpty) {
                    _customCtrl.clear();
                  }
                }),
                onSourceChanged: (source) =>
                    setState(() => _sourceFilter = source),
                onMonospaceChanged: (value) =>
                    setState(() => _monospaceOnly = value),
                onRefreshSystemFonts: () =>
                    unawaited(catalog.refreshSystemFonts()),
                onSelectFont: (family, source) =>
                    unawaited(_selectFont(family, source)),
                onDismissLoadError: catalog.clearLoadError,
                onApplyCustom: _applyCustomFamily,
              ),
          ],
        );
      },
    );
  }
}

final class _FontFamilyControlRow extends StatelessWidget {
  final String activeFamily;
  final FtermFontSource activeSource;
  final bool expanded;
  final bool hasOverride;
  final bool showMissingNotice;
  final FtermOverlayPalette palette;
  final VoidCallback onToggleExpanded;
  final VoidCallback onReset;

  const _FontFamilyControlRow({
    required this.activeFamily,
    required this.activeSource,
    required this.expanded,
    required this.hasOverride,
    required this.showMissingNotice,
    required this.palette,
    required this.onToggleExpanded,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) => BlenderPropertyRow(
    label: 'Font Family',
    palette: palette,
    hint: showMissingNotice ? _MissingFontNotice(palette: palette) : null,
    control: Row(
      children: [
        Expanded(
          child: _FontPickerTriggerButton(
            activeFamily: activeFamily,
            activeSource: activeSource,
            expanded: expanded,
            palette: palette,
            onTap: onToggleExpanded,
          ),
        ),
        const SizedBox(width: 6),
        TextButton(
          key: const ValueKey('settings-font-family-reset'),
          onPressed: hasOverride ? onReset : null,
          child: const Text('Reset'),
        ),
      ],
    ),
  );
}

final class _FontPickerTriggerButton extends StatelessWidget {
  final String activeFamily;
  final FtermFontSource activeSource;
  final bool expanded;
  final FtermOverlayPalette palette;
  final VoidCallback onTap;

  const _FontPickerTriggerButton({
    required this.activeFamily,
    required this.activeSource,
    required this.expanded,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    expanded: expanded,
    child: Material(
      color: palette.surface,
      borderRadius: .circular(5),
      child: InkWell(
        key: const ValueKey('settings-font-family-button'),
        borderRadius: .circular(5),
        onTap: onTap,
        child: Container(
          height: 28,
          padding: const .symmetric(horizontal: 9),
          decoration: BoxDecoration(
            borderRadius: .circular(5),
            border: .all(color: expanded ? palette.accent : palette.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  activeFamily,
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: TextStyle(color: palette.foreground, fontSize: 11.5),
                ),
              ),
              const SizedBox(width: 6),
              _FontSourceBadge(source: activeSource, palette: palette),
              const SizedBox(width: 4),
              Icon(
                expanded ? Icons.expand_less : Icons.expand_more,
                size: 16,
                color: palette.muted,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

final class _FontSourceBadge extends StatelessWidget {
  final FtermFontSource source;
  final FtermOverlayPalette palette;

  const _FontSourceBadge({required this.source, required this.palette});

  @override
  Widget build(BuildContext context) => Container(
    padding: const .symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: palette.accent.withValues(alpha: 0.14),
      borderRadius: .circular(4),
      border: .all(color: palette.accent.withValues(alpha: 0.35), width: 0.6),
    ),
    child: Text(
      source.displayLabel,
      style: TextStyle(color: palette.accent, fontSize: 9.5, fontWeight: .w600),
    ),
  );
}

final class _MissingFontNotice extends StatelessWidget {
  final FtermOverlayPalette palette;

  const _MissingFontNotice({required this.palette});

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('settings-font-missing-notice'),
    padding: const .symmetric(horizontal: 7, vertical: 4),
    decoration: BoxDecoration(
      color: palette.warning.withValues(alpha: 0.12),
      borderRadius: .circular(4),
      border: .all(color: palette.warning.withValues(alpha: 0.5)),
    ),
    child: Row(
      children: [
        Icon(Icons.warning_amber_rounded, size: 13, color: palette.warning),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            'Not installed on this device (using fallback)',
            style: TextStyle(color: palette.warning, fontSize: 10.5),
          ),
        ),
      ],
    ),
  );
}

final class _ExpandedFontPickerPanel extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool isWeb;
  final TextEditingController searchController;
  final TextEditingController customController;
  final String query;
  final FtermFontSource? sourceFilter;
  final bool monospaceOnly;
  final String activeFamily;
  final FtermFontSource activeSource;
  final bool isDiscoveringSystemFonts;
  final FontLoadState loadState;
  final bool showCustomInput;
  final List<FontCatalogEntry> filteredEntries;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<FtermFontSource?> onSourceChanged;
  final ValueChanged<bool> onMonospaceChanged;
  final VoidCallback onRefreshSystemFonts;
  final void Function(String family, FtermFontSource source) onSelectFont;
  final VoidCallback onDismissLoadError;
  final VoidCallback onApplyCustom;

  const _ExpandedFontPickerPanel({
    required this.palette,
    required this.isWeb,
    required this.searchController,
    required this.customController,
    required this.query,
    required this.sourceFilter,
    required this.monospaceOnly,
    required this.activeFamily,
    required this.activeSource,
    required this.isDiscoveringSystemFonts,
    required this.loadState,
    required this.showCustomInput,
    required this.filteredEntries,
    required this.onQueryChanged,
    required this.onSourceChanged,
    required this.onMonospaceChanged,
    required this.onRefreshSystemFonts,
    required this.onSelectFont,
    required this.onDismissLoadError,
    required this.onApplyCustom,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const .all(8),
    decoration: BoxDecoration(
      color: palette.surfaceAlt,
      borderRadius: .circular(6),
      border: .all(color: palette.border),
    ),
    child: SettingsSpacedColumn(
      spacing: 8,
      children: [
        _PickerSearchBar(
          palette: palette,
          isWeb: isWeb,
          searchController: searchController,
          isDiscoveringSystemFonts: isDiscoveringSystemFonts,
          onQueryChanged: onQueryChanged,
          onRefreshSystemFonts: onRefreshSystemFonts,
        ),
        BlenderSegmentedControl<FtermFontSource?>(
          palette: palette,
          value: sourceFilter,
          onChanged: onSourceChanged,
          options: const <BlenderSegmentedOption<FtermFontSource?>>[
            BlenderSegmentedOption(
              key: ValueKey('settings-font-source-all'),
              value: null,
              label: 'All',
            ),
            BlenderSegmentedOption(
              key: ValueKey('settings-font-source-bundled'),
              value: .bundled,
              label: 'Bundled',
            ),
            BlenderSegmentedOption(
              key: ValueKey('settings-font-source-system'),
              value: .system,
              label: 'System',
            ),
            BlenderSegmentedOption(
              key: ValueKey('settings-font-source-google'),
              value: .google,
              label: 'Google',
            ),
          ],
        ),
        _MonospaceToggleRow(
          palette: palette,
          monospaceOnly: monospaceOnly,
          isDiscoveringSystemFonts: isDiscoveringSystemFonts,
          onChanged: onMonospaceChanged,
        ),
        if (loadState case FontLoadLoading(:final family))
          _FontLoadingBanner(family: family, palette: palette),
        if (loadState case final FontLoadError error)
          _FontErrorBanner(
            error: error,
            palette: palette,
            onRetry: () => onSelectFont(error.family, .google),
            onDismiss: onDismissLoadError,
          ),
        _FontCatalogListView(
          palette: palette,
          isWeb: isWeb,
          query: query,
          sourceFilter: sourceFilter,
          entries: filteredEntries,
          activeFamily: activeFamily,
          activeSource: activeSource,
          loadState: loadState,
          onSelectFont: onSelectFont,
        ),
        if (showCustomInput)
          _CustomFontInputRow(
            palette: palette,
            isWeb: isWeb,
            controller: customController,
            fallbackQuery: query.trim(),
            onApply: onApplyCustom,
          ),
      ],
    ),
  );
}

final class _PickerSearchBar extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool isWeb;
  final TextEditingController searchController;
  final bool isDiscoveringSystemFonts;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onRefreshSystemFonts;

  const _PickerSearchBar({
    required this.palette,
    required this.isWeb,
    required this.searchController,
    required this.isDiscoveringSystemFonts,
    required this.onQueryChanged,
    required this.onRefreshSystemFonts,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: TextField(
          key: const ValueKey('settings-font-search'),
          controller: searchController,
          onChanged: onQueryChanged,
          style: TextStyle(color: palette.foreground, fontSize: 11.5),
          decoration: blenderInputDecoration(
            palette: palette,
            hintText: 'Search fonts...',
          ),
        ),
      ),
      if (!isWeb) ...[
        const SizedBox(width: 6),
        Tooltip(
          message: 'Refresh system fonts',
          child: SizedBox(
            width: 28,
            height: 28,
            child: OutlinedButton(
              key: const ValueKey('settings-font-refresh'),
              onPressed: isDiscoveringSystemFonts ? null : onRefreshSystemFonts,
              style: OutlinedButton.styleFrom(
                padding: .zero,
                side: BorderSide(color: palette.border),
                shape: RoundedRectangleBorder(borderRadius: .circular(5)),
              ),
              child: Icon(Icons.refresh, size: 15, color: palette.foreground),
            ),
          ),
        ),
      ],
    ],
  );
}

final class _MonospaceToggleRow extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool monospaceOnly;
  final bool isDiscoveringSystemFonts;
  final ValueChanged<bool> onChanged;

  const _MonospaceToggleRow({
    required this.palette,
    required this.monospaceOnly,
    required this.isDiscoveringSystemFonts,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    crossAxisAlignment: .center,
    children: [
      InkWell(
        borderRadius: .circular(4),
        onTap: () => onChanged(!monospaceOnly),
        child: Padding(
          padding: const .symmetric(vertical: 2),
          child: Row(
            mainAxisSize: .min,
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: Checkbox(
                  key: const ValueKey('settings-font-monospace-only'),
                  value: monospaceOnly,
                  activeColor: palette.accent,
                  checkColor: settingsContrastingOnColor(palette.accent),
                  side: BorderSide(color: palette.border, width: 1.4),
                  visualDensity: .compact,
                  materialTapTargetSize: .shrinkWrap,
                  onChanged: (value) => onChanged(value ?? false),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'Monospace only',
                style: TextStyle(color: palette.foreground, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
      if (isDiscoveringSystemFonts)
        Row(
          mainAxisSize: .min,
          children: [
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: palette.accent,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              'Scanning OS fonts...',
              style: TextStyle(color: palette.muted, fontSize: 10.5),
            ),
          ],
        ),
    ],
  );
}

final class _FontLoadingBanner extends StatelessWidget {
  final String family;
  final FtermOverlayPalette palette;

  const _FontLoadingBanner({required this.family, required this.palette});

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('settings-font-loading'),
    padding: const .symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(
      color: palette.accent.withValues(alpha: 0.1),
      borderRadius: .circular(5),
      border: .all(color: palette.accent.withValues(alpha: 0.4)),
    ),
    child: Row(
      children: [
        SizedBox(
          width: 13,
          height: 13,
          child: CircularProgressIndicator(
            strokeWidth: 1.8,
            color: palette.accent,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Downloading $family...',
            maxLines: 1,
            overflow: .ellipsis,
            style: TextStyle(color: palette.foreground, fontSize: 11),
          ),
        ),
      ],
    ),
  );
}

final class _FontErrorBanner extends StatelessWidget {
  final FontLoadError error;
  final FtermOverlayPalette palette;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;

  const _FontErrorBanner({
    required this.error,
    required this.palette,
    required this.onRetry,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('settings-font-error'),
    padding: const .symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(
      color: palette.danger.withValues(alpha: 0.12),
      borderRadius: .circular(5),
      border: .all(color: palette.danger),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            '${error.family}: ${error.message}',
            style: TextStyle(color: palette.danger, fontSize: 11),
          ),
        ),
        if (error.isRetryable) ...[
          const SizedBox(width: 8),
          OutlinedButton(
            key: const ValueKey('settings-font-retry'),
            onPressed: onRetry,
            style: OutlinedButton.styleFrom(
              padding: const .symmetric(horizontal: 8, vertical: 4),
              minimumSize: const Size(0, 24),
              side: BorderSide(color: palette.danger),
            ),
            child: Text(
              'Retry',
              style: TextStyle(color: palette.danger, fontSize: 11),
            ),
          ),
        ],
        const SizedBox(width: 4),
        IconButton(
          key: const ValueKey('settings-font-error-dismiss'),
          tooltip: 'Dismiss',
          onPressed: onDismiss,
          padding: .zero,
          constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
          visualDensity: .compact,
          icon: Icon(Icons.close, size: 14, color: palette.danger),
        ),
      ],
    ),
  );
}

final class _FontCatalogListView extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool isWeb;
  final String query;
  final FtermFontSource? sourceFilter;
  final List<FontCatalogEntry> entries;
  final String activeFamily;
  final FtermFontSource activeSource;
  final FontLoadState loadState;
  final void Function(String family, FtermFontSource source) onSelectFont;

  const _FontCatalogListView({
    required this.palette,
    required this.isWeb,
    required this.query,
    required this.sourceFilter,
    required this.entries,
    required this.activeFamily,
    required this.activeSource,
    required this.loadState,
    required this.onSelectFont,
  });

  String get _emptyMessage {
    if (isWeb && sourceFilter == .system) {
      return 'OS font discovery is unavailable on Web. '
          'Use Bundled, Google Fonts, or Custom font below.';
    }
    final trimmed = query.trim();
    return trimmed.isEmpty
        ? 'No fonts available for this filter.'
        : 'No fonts match "$trimmed".';
  }

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const .symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: .circular(5),
          border: .all(color: palette.border),
        ),
        child: Text(
          _emptyMessage,
          style: TextStyle(color: palette.muted, fontSize: 11),
        ),
      );
    }

    final activeLower = activeFamily.toLowerCase();
    final loadingGoogleFamily = switch (loadState) {
      FontLoadLoading(:final family) => family.toLowerCase(),
      _ => null,
    };

    return Container(
      constraints: const BoxConstraints(maxHeight: 160),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: .circular(5),
        border: .all(color: palette.border),
      ),
      clipBehavior: .antiAlias,
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: entries.length,
        itemBuilder: (_, index) {
          final entry = entries[index];
          final isSelected =
              entry.source == activeSource &&
              entry.family.toLowerCase() == activeLower;
          final isLoading =
              entry.source == .google &&
              entry.family.toLowerCase() == loadingGoogleFamily;
          return _FontCatalogRow(
            entry: entry,
            palette: palette,
            isSelected: isSelected,
            isLoading: isLoading,
            onTap: () => onSelectFont(entry.family, entry.source),
          );
        },
      ),
    );
  }
}

final class _FontCatalogRow extends StatelessWidget {
  final FontCatalogEntry entry;
  final FtermOverlayPalette palette;
  final bool isSelected;
  final bool isLoading;
  final VoidCallback onTap;

  const _FontCatalogRow({
    required this.entry,
    required this.palette,
    required this.isSelected,
    required this.isLoading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: isSelected
        ? palette.accent.withValues(alpha: 0.12)
        : Colors.transparent,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const .symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            Icon(
              Icons.check,
              size: 13,
              color: isSelected ? palette.accent : Colors.transparent,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                entry.family,
                maxLines: 1,
                overflow: .ellipsis,
                style: TextStyle(
                  color: palette.foreground,
                  fontSize: 11.5,
                  fontWeight: isSelected ? .w600 : .w400,
                ),
              ),
            ),
            if (isLoading) ...[
              const SizedBox(width: 6),
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: palette.accent,
                ),
              ),
            ],
            if (!entry.isMonospace) ...[
              const SizedBox(width: 6),
              Text(
                'Prop',
                style: TextStyle(color: palette.muted, fontSize: 9.5),
              ),
            ],
            const SizedBox(width: 6),
            _FontSourceBadge(source: entry.source, palette: palette),
          ],
        ),
      ),
    ),
  );
}

final class _CustomFontInputRow extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool isWeb;
  final TextEditingController controller;
  final String fallbackQuery;
  final VoidCallback onApply;

  const _CustomFontInputRow({
    required this.palette,
    required this.isWeb,
    required this.controller,
    required this.fallbackQuery,
    required this.onApply,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: TextField(
          key: const ValueKey('settings-font-custom-input'),
          controller: controller,
          style: TextStyle(color: palette.foreground, fontSize: 11.5),
          decoration: blenderInputDecoration(
            palette: palette,
            hintText: isWeb
                ? 'Custom CSS font family (e.g. Berkeley Mono)'
                : 'Use custom family "$fallbackQuery"',
          ),
          onSubmitted: (_) => onApply(),
        ),
      ),
      const SizedBox(width: 6),
      OutlinedButton(
        key: const ValueKey('settings-font-custom-apply'),
        onPressed: onApply,
        style: OutlinedButton.styleFrom(
          padding: const .symmetric(horizontal: 10, vertical: 6),
          minimumSize: const Size(0, 28),
          side: BorderSide(color: palette.border),
        ),
        child: const Text('Apply'),
      ),
    ],
  );
}

/// Live terminal typography specimen preview showing Regular, Bold, Italic,
/// Bold Italic, ligatures, box-drawing, and emoji using the active
/// [FtermWorkspaceController.resolvedTerminalFont] and fallback chain.
final class SettingsFontSpecimenPreview extends StatefulWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Optional Web override for hermetic testing.
  final bool? isWeb;

  /// Optional platform override for hermetic testing.
  final TargetPlatform? platformOverride;

  /// Creates the live terminal font specimen preview widget.
  const SettingsFontSpecimenPreview({
    super.key,
    required this.workspace,
    required this.palette,
    this.isWeb,
    this.platformOverride,
  });

  @override
  State<SettingsFontSpecimenPreview> createState() =>
      _SettingsFontSpecimenPreviewState();
}

final class _SettingsFontSpecimenPreviewState
    extends State<SettingsFontSpecimenPreview> {
  late Listenable _mergedListenable;

  @override
  void initState() {
    super.initState();
    _mergedListenable = Listenable.merge([
      widget.workspace,
      widget.workspace.fontCatalog,
    ]);
  }

  @override
  void didUpdateWidget(SettingsFontSpecimenPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      _mergedListenable = Listenable.merge([
        widget.workspace,
        widget.workspace.fontCatalog,
      ]);
    }
  }

  static TextStyle _styleForVariant({
    required ResolvedTerminalFont resolved,
    required GlyphStyleVariant variant,
    required double fontSize,
    required Color foreground,
    required TargetPlatform platform,
    required bool web,
  }) {
    final family =
        resolved.fontFamilyByVariant?[variant] ?? resolved.primaryFontFamily;
    final fallback = resolveCastFontFallbackChain(
      family,
      platform: platform,
      isWeb: web,
    );
    return TextStyle(
      fontFamily: family,
      fontFamilyFallback: fallback,
      fontSize: fontSize,
      fontWeight: variant.isBold ? .bold : .normal,
      fontStyle: variant.isItalic ? .italic : .normal,
      color: foreground,
      height: 1.25,
    );
  }

  @override
  Widget build(BuildContext context) {
    final platform = widget.platformOverride ?? Theme.of(context).platform;
    final web = widget.isWeb ?? kIsWeb;
    final ws = widget.workspace;
    final palette = widget.palette;

    return ListenableBuilder(
      listenable: _mergedListenable,
      builder: (_, _) {
        final resolved = ws.resolvedTerminalFont;
        final fontSize = ws.effectiveFontSize;
        final theme = ws.activeTerminalTheme;
        final bg = Color(theme.background.argb);
        final fg = Color(theme.foreground.argb);

        TextStyle styleFor(GlyphStyleVariant variant) => _styleForVariant(
          resolved: resolved,
          variant: variant,
          fontSize: fontSize,
          foreground: fg,
          platform: platform,
          web: web,
        );

        final regularStyle = styleFor(.regular);
        return BlenderPropertyRow(
          label: 'Preview',
          palette: palette,
          crossAxisAlignment: .start,
          control: Container(
            key: const ValueKey('settings-font-specimen'),
            width: double.infinity,
            padding: const .symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: .circular(5),
              border: .all(color: palette.border),
            ),
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: 'Regular ', style: regularStyle),
                      TextSpan(text: 'Bold ', style: styleFor(.bold)),
                      TextSpan(text: 'Italic ', style: styleFor(.italic)),
                      TextSpan(
                        text: 'Bold Italic',
                        style: styleFor(.boldItalic),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text('AaBbCc 0O1lI != => ┌─┐ ░▒▓ 🚀', style: regularStyle),
              ],
            ),
          ),
        );
      },
    );
  }
}
