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
import '../../themes/theme_picker_model.dart';
import '../../workspace/fterm_workspace_controller.dart';
import '../fterm_overlays.dart';
import 'settings_primitives.dart';

/// Injectable file-picker callback used by [SettingsThemePicker] for importing
/// loose Ghostty theme files or `v1` JSON theme bundles.
typedef ThemeImportFilePicker =
    Future<({String filename, Uint8List bytes})?> Function();

/// Reads [file] for theme import by streaming chunks up to the per-format byte
/// limit (`maxThemeBundleBytes` for `.json` bundles, `maxLooseThemeBytes`
/// otherwise).
@visibleForTesting
Future<({String filename, Uint8List bytes})> readBoundedThemeImportFile(
  XFile file,
) async => readBoundedThemeImportStream(
  filename: file.name,
  reportedLength: await file.length(),
  openRead: file.openRead,
);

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
      clipBehavior: .antiAlias,
      decoration: BoxDecoration(color: bg, borderRadius: .circular(5)),
      foregroundDecoration: BoxDecoration(
        borderRadius: .circular(5),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .stretch,
        children: [
          _SpecimenHeaderBar(
            themeName: theme.name,
            brightness: theme.brightness,
            palette: palette,
            pairing: pairing,
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .stretch,
              children: [
                RichText(
                  maxLines: 1,
                  overflow: .ellipsis,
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
                        alignment: .middle,
                        child: Container(
                          key: const ValueKey('settings-theme-specimen-cursor'),
                          width: 7,
                          height: 13,
                          color: cursorBg,
                          alignment: .center,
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
                  overflow: .ellipsis,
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

final class _SpecimenHeaderBar extends StatelessWidget {
  final String themeName;
  final tui.TerminalBrightness brightness;
  final FtermOverlayPalette palette;
  final SettingsThemePairing? pairing;

  const _SpecimenHeaderBar({
    required this.themeName,
    required this.brightness,
    required this.palette,
    this.pairing,
  });

  @override
  Widget build(BuildContext context) {
    final polarityLabel = brightness == .dark ? 'Dark' : 'Light';
    final scaledChipFontSize = MediaQuery.textScalerOf(context).scale(10.5);
    final minHeaderHeight = math.max(30.0, scaledChipFontSize * 1.4 + 13.0);
    final leftTitle = Row(
      children: [
        Flexible(
          child: Text(
            themeName,
            maxLines: 1,
            overflow: .ellipsis,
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
              if (pairing case final activePairing?) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxActionWidth),
                  child: _SpecimenPairingControl(
                    pairing: activePairing,
                    palette: palette,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

final class _SpecimenPairingControl extends StatelessWidget {
  final SettingsThemePairing pairing;
  final FtermOverlayPalette palette;

  const _SpecimenPairingControl({required this.pairing, required this.palette});

  @override
  Widget build(BuildContext context) {
    final slotWord = pairing.targetSlot == .light ? 'Light' : 'Dark';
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
                  overflow: .ellipsis,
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
          type: .transparency,
          child: InkWell(
            key: const ValueKey('settings-theme-pair-chip'),
            borderRadius: .circular(4),
            onTap: pairing.onApply,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: palette.accent.withValues(alpha: 0.14),
                borderRadius: .circular(4),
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
                      overflow: .ellipsis,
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
              borderRadius: .circular(2),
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

  /// Resolved theme for the slot being edited, used as the reference signature
  /// for [ThemeSortMode.similar].
  final tui.TerminalColorTheme referenceTheme;

  /// Callback invoked when the user selects a catalog entry.
  final ValueChanged<ThemeCatalogEntry> onSelectEntry;

  /// Optional injectable file picker seam for testing `Import Theme...`.
  @visibleForTesting
  final ThemeImportFilePicker? pickImportFile;

  /// Creates a [SettingsThemePicker].
  const SettingsThemePicker({
    super.key,
    required this.workspace,
    required this.palette,
    required this.isWeb,
    required this.selectedThemeId,
    required this.referenceTheme,
    required this.onSelectEntry,
    @visibleForTesting this.pickImportFile,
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

  String _query = '';
  tui.TerminalBrightness? _polarityFilter;
  FtermThemeSource? _sourceFilter;
  bool _importing = false;
  int _workspaceEpoch = 0;
  final Set<String> _deletingIds = <String>{};
  ({String message, bool isError})? _statusNotice;

  List<ThemeCatalogEntry>? _cachedSourceEntries;
  String _cachedQuery = '';
  tui.TerminalBrightness? _cachedPolarity;
  FtermThemeSource? _cachedSource;
  ThemeSortMode? _cachedSortMode;
  ThemeOklabSignature? _cachedReferenceOklab;
  ThemeOklabSignature? _similarSortAnchorOklab;
  String? _lastKeyboardSelectedId;
  List<ThemePickerRowItem> _cachedRows = const <ThemePickerRowItem>[];
  double _lastHeaderHeight = 24.0;
  double _lastRowHeight = 30.0;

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
    _scheduleEnsureLoaded();
  }

  @override
  void didUpdateWidget(SettingsThemePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      _workspaceEpoch++;
      _importing = false;
      _statusNotice = null;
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

  KeyEventResult _stepSelection(int delta) {
    final target = stepThemePickerSelection(
      _cachedRows,
      selectedThemeId: widget.selectedThemeId,
      delta: delta,
    );
    if (target != null) {
      _selectEntryFromKeyboard(target);
    }
    return .handled;
  }

  KeyEventResult _jumpToBoundary({required bool toEnd}) {
    final target = jumpThemePickerBoundary(_cachedRows, toEnd: toEnd);
    if (target != null) {
      _selectEntryFromKeyboard(target);
    }
    return .handled;
  }

  void _selectEntryFromKeyboard(
    ({int rowIndex, ThemeCatalogEntry entry}) target,
  ) {
    if (widget.workspace.preferences.themeSortMode == .similar) {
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
    if (widget.workspace.preferences.themeSortMode == .similar) {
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
      top += _cachedRows[i] is ThemePickerGroupHeader
          ? _lastHeaderHeight
          : _lastRowHeight;
    }
    final bottom = top + _lastRowHeight;
    final revealTop =
        rowIndex > 0 && _cachedRows[rowIndex - 1] is ThemePickerGroupHeader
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

  List<ThemePickerRowItem> _resolveRows(
    List<ThemeCatalogEntry> sourceEntries,
    ThemeSortMode sortMode,
    ThemeOklabSignature? activeOklab,
  ) {
    final referenceOklab = sortMode == .similar ? activeOklab : null;
    if (identical(_cachedSourceEntries, sourceEntries) &&
        _cachedQuery == _query &&
        _cachedPolarity == _polarityFilter &&
        _cachedSource == _sourceFilter &&
        _cachedSortMode == sortMode &&
        _cachedReferenceOklab == referenceOklab) {
      return _cachedRows;
    }

    final rows = buildThemePickerRows(
      entries: sourceEntries,
      sortMode: sortMode,
      query: _query,
      polarityFilter: _polarityFilter,
      sourceFilter: _sourceFilter,
      referenceOklab: referenceOklab,
    );

    _cachedSourceEntries = sourceEntries;
    _cachedQuery = _query;
    _cachedPolarity = _polarityFilter;
    _cachedSource = _sourceFilter;
    _cachedSortMode = sortMode;
    _cachedReferenceOklab = referenceOklab;
    _cachedRows = rows;
    return rows;
  }

  Future<void> _handleImportTheme() async {
    if (_importing) return;
    final epoch = _workspaceEpoch;
    final catalog = widget.workspace.themeCatalog;
    setState(() {
      _importing = true;
      _statusNotice = null;
    });
    try {
      final picked = await _pickFile();
      if (!mounted || epoch != _workspaceEpoch || picked == null) return;
      final imported = await catalog.importThemeBytes(
        picked.filename,
        picked.bytes,
      );
      if (!mounted || epoch != _workspaceEpoch) return;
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
      if (!mounted || epoch != _workspaceEpoch) return;
      setState(() {
        _statusNotice = (message: 'Import failed: $error', isError: true);
      });
    } finally {
      if (mounted && epoch == _workspaceEpoch) {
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
    final epoch = _workspaceEpoch;
    final catalog = widget.workspace.themeCatalog;
    setState(() => _statusNotice = null);
    try {
      final deleted = await catalog.deleteUserTheme(entry.id);
      if (!mounted || epoch != _workspaceEpoch) return;
      if (deleted) {
        _clearKeyboardAnchor();
      }
      setState(() {
        _statusNotice = deleted
            ? (message: 'Deleted "${entry.name}".', isError: false)
            : (message: 'Could not delete "${entry.name}".', isError: true);
      });
    } on Object catch (error) {
      if (!mounted || epoch != _workspaceEpoch) return;
      setState(() {
        _statusNotice = (message: 'Delete failed: $error', isError: true);
      });
    } finally {
      if (epoch == _workspaceEpoch) {
        _deletingIds.remove(entry.id);
        if (mounted) {
          setState(() {});
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    return ListenableBuilder(
      listenable: widget.workspace,
      builder: (context, _) {
        final catalog = widget.workspace.themeCatalog;
        final sortMode = widget.workspace.preferences.themeSortMode;
        final canonicalSelected = canonicalizeThemeId(widget.selectedThemeId);
        final activeOklab = sortMode == .similar
            ? (_similarSortAnchorOklab ??
                  ThemeOklabSignature.fromTheme(widget.referenceTheme))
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
            _buildFooterActions(),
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
      borderRadius: .circular(4),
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
          borderRadius: .circular(4),
          borderSide: BorderSide(color: palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: .circular(4),
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: .circular(4),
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
    crossAxisAlignment: .center,
    children: [
      _ThemePickerPill(
        key: const ValueKey('settings-theme-polarity-all'),
        label: 'All',
        selected: _polarityFilter == null,
        palette: palette,
        onTap: () {
          _clearKeyboardAnchor();
          setState(() => _polarityFilter = null);
        },
      ),
      _ThemePickerPill(
        key: const ValueKey('settings-theme-polarity-dark'),
        label: 'Dark',
        selected: _polarityFilter == .dark,
        palette: palette,
        onTap: () {
          _clearKeyboardAnchor();
          setState(() => _polarityFilter = .dark);
        },
      ),
      _ThemePickerPill(
        key: const ValueKey('settings-theme-polarity-light'),
        label: 'Light',
        selected: _polarityFilter == .light,
        palette: palette,
        onTap: () {
          _clearKeyboardAnchor();
          setState(() => _polarityFilter = .light);
        },
      ),
      SizedBox(
        height: 16,
        child: VerticalDivider(width: 8, color: palette.border),
      ),
      _ThemePickerPill(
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
        _ThemePickerPill(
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
        _ThemePickerPill(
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

  Widget _buildThemeList(
    BuildContext context,
    FtermOverlayPalette palette,
    ThemeCatalogController catalog,
    List<ThemePickerRowItem> rows,
    String canonicalSelected,
  ) {
    if (rows.isEmpty) {
      return Container(
        key: const ValueKey('settings-theme-empty-state'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.surfaceAlt,
          borderRadius: .circular(4),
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
      totalHeight += row is ThemePickerGroupHeader ? headerHeight : rowHeight;
    }
    final viewportHeight = math.min(_maxListHeight, totalHeight);

    return Focus(
      focusNode: _listFocusNode,
      child: Container(
        clipBehavior: .antiAlias,
        padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: palette.surfaceAlt,
          borderRadius: .circular(4),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: .circular(4),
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
                    rows[index] is ThemePickerGroupHeader
                    ? headerHeight
                    : rowHeight,
                childrenDelegate: _ExactExtentBuilderDelegate(
                  (context, index) => switch (rows[index]) {
                    ThemePickerGroupHeader(:final group, :final count) =>
                      _ThemePickerGroupHeaderRow(
                        palette: palette,
                        group: group,
                        count: count,
                      ),
                    ThemePickerEntryRow(:final entry) => _ThemePickerRow(
                      palette: palette,
                      entry: entry,
                      selected: entry.id == canonicalSelected,
                      isWeb: widget.isWeb,
                      deleting: _deletingIds.contains(entry.id),
                      onTap: () => _handleTapEntry(entry),
                      onDelete: () => unawaited(_handleDeleteUserTheme(entry)),
                      onOpenFolder: () =>
                          unawaited(widget.workspace.openThemesFolder()),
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

  Widget _buildFooterActions() => Wrap(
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

final class _ThemePickerPill extends StatelessWidget {
  final String label;
  final bool selected;
  final FtermOverlayPalette palette;
  final VoidCallback onTap;

  const _ThemePickerPill({
    super.key,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: .circular(4),
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: selected ? palette.accent : palette.surfaceAlt,
        borderRadius: .circular(4),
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
}

final class _ThemePickerGroupHeaderRow extends StatelessWidget {
  final FtermOverlayPalette palette;
  final ThemeVisualGroup group;
  final int count;

  const _ThemePickerGroupHeaderRow({
    required this.palette,
    required this.group,
    required this.count,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: ValueKey('settings-theme-group-${group.wireName}'),
    alignment: .centerLeft,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    color: palette.surface,
    child: Text(
      '${group.displayLabel} ($count)',
      maxLines: 1,
      overflow: .ellipsis,
      style: TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        color: palette.muted,
      ),
    ),
  );
}

final class _ThemePickerRow extends StatelessWidget {
  final FtermOverlayPalette palette;
  final ThemeCatalogEntry entry;
  final bool selected;
  final bool isWeb;
  final bool deleting;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final VoidCallback onOpenFolder;

  const _ThemePickerRow({
    required this.palette,
    required this.entry,
    required this.selected,
    required this.isWeb,
    required this.deleting,
    required this.onTap,
    required this.onDelete,
    required this.onOpenFolder,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    key: ValueKey('settings-theme-row-${entry.id}'),
    canRequestFocus: false,
    onTap: onTap,
    child: Container(
      alignment: .centerLeft,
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
              overflow: .ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: palette.foreground,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            entry.brightness == .dark ? 'Dark' : 'Light',
            style: TextStyle(fontSize: 10.5, color: palette.muted),
          ),
          if (entry.source == .user && (entry.canDelete || !isWeb)) ...[
            const SizedBox(width: 6),
            _ThemeUserRowAction(
              palette: palette,
              entry: entry,
              deleting: deleting,
              onDelete: onDelete,
              onOpenFolder: onOpenFolder,
            ),
          ],
          if (selected) ...[
            const SizedBox(width: 6),
            Icon(Icons.check, size: 14, color: palette.accent),
          ],
        ],
      ),
    ),
  );
}

final class _ThemeUserRowAction extends StatelessWidget {
  final FtermOverlayPalette palette;
  final ThemeCatalogEntry entry;
  final bool deleting;
  final VoidCallback onDelete;
  final VoidCallback onOpenFolder;

  const _ThemeUserRowAction({
    required this.palette,
    required this.entry,
    required this.deleting,
    required this.onDelete,
    required this.onOpenFolder,
  });

  @override
  Widget build(BuildContext context) {
    if (entry.canDelete) {
      return Tooltip(
        message: 'Delete user theme',
        child: InkWell(
          key: ValueKey('settings-theme-delete-${entry.id}'),
          borderRadius: .circular(3),
          onTap: deleting ? null : onDelete,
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
    return Tooltip(
      message: 'Open Themes Folder (bundle theme)',
      child: InkWell(
        key: ValueKey('settings-theme-bundle-folder-${entry.id}'),
        borderRadius: .circular(3),
        onTap: onOpenFolder,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Icon(Icons.folder_open, size: 14, color: palette.muted),
        ),
      ),
    );
  }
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
              shape: .circle,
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
