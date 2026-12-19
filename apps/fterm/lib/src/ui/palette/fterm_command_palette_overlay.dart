import 'dart:async' show scheduleMicrotask, unawaited;
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart'
    as tui
    show TerminalBrightness, TerminalColorTheme;
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show ThemeAppearanceMode;
import 'package:termui_flutter/termui_flutter.dart'
    show TerminalSearchHighlight;

import '../../font_loader.dart';
import '../../shader_editor/shader_editor_pane.dart';
import '../../themes/theme_catalog_models.dart'
    show ThemeCatalogEntry, canonicalizeThemeId;
import '../../workspace/fterm_pane_controller.dart';
import '../../workspace/fterm_workspace_controller.dart';
import '../fterm_overlays.dart';
import 'fuzzy_matcher.dart' show matchPaletteEntry;
import 'palette_command_registry.dart';
import 'palette_models.dart';
import 'palette_scrollback_jump.dart';
import 'palette_text_search.dart';

/// Top-anchored VS Code-style Command Palette supporting flat commands (`>`),
/// Quick Switcher (empty prefix), scrollback/editor line jump (`:`), and
/// multi-match text search (`%`) with live terminal canvas highlights.
final class FtermCommandPaletteOverlay extends StatefulWidget {
  /// Backing workspace coordinator.
  final FtermWorkspaceController workspace;

  /// Active theme-derived overlay colors.
  final FtermOverlayPalette palette;

  /// Whether `fterm` is running in Web/Wasm mode.
  final bool isWeb;

  /// Optional platform override for shortcut hints and OS-scoped commands.
  final TargetPlatform? platformOverride;

  /// Creates the [FtermCommandPaletteOverlay].
  const FtermCommandPaletteOverlay({
    super.key,
    required this.workspace,
    required this.palette,
    this.isWeb = false,
    this.platformOverride,
  });

  @override
  State<FtermCommandPaletteOverlay> createState() =>
      _FtermCommandPaletteOverlayState();
}

final class _FtermCommandPaletteOverlayState
    extends State<FtermCommandPaletteOverlay> {
  static const double _listVerticalPadding = 4.0;
  static const double _firstSectionHeaderHeight = 19.0;
  static const double _sectionHeaderHeight = 25.0;
  static const double _titleOnlyTileHeight = 30.0;
  static const double _titleWithBadgeTileHeight = 32.0;
  static const double _subtitleTileHeight = 46.0;
  static const double _sliderTileHeight = 56.0;

  late final TextEditingController _inputController;
  late final FocusNode _inputFocusNode;
  final ScrollController _listScrollController = ScrollController();

  PaletteMode _mode = .commands;
  List<PaletteItem> _items = const <PaletteItem>[];
  List<TerminalTextMatch> _activeSearchMatches = const <TerminalTextMatch>[];
  int _selectedIndex = 0;
  String? _statusHint;
  String? _errorMessage;
  bool _searchCaseSensitive = false;
  bool _searchUseRegex = false;
  bool _searchTruncated = false;
  bool _inThemePicker = false;
  bool _themeCatalogListening = false;
  bool _themePickerUserInteracted = false;
  bool _suppressInputChange = false;
  Map<String, ThemeCatalogEntry> _themeEntriesByItemId =
      const <String, ThemeCatalogEntry>{};

  TargetPlatform get _effectivePlatform =>
      widget.platformOverride ?? defaultTargetPlatform;

  @override
  void initState() {
    super.initState();
    widget.workspace.captureCommandPalettePreviewSnapshot();
    final initial =
        widget.workspace.consumeRequestedCommandPaletteInput() ?? '>';
    _inputController = TextEditingController(text: initial)
      ..selection = TextSelection.collapsed(offset: initial.length);
    _inputFocusNode = FocusNode(
      debugLabel: 'fterm-command-palette-input',
      onKeyEvent: _handleInputKeyEvent,
    );
    _inputController.addListener(_handleInputChanged);
    widget.workspace.chromeNotifier.addListener(_handleWorkspaceChromeChanged);
    _recomputeResults(applyPreview: false);
    if (_mode == .scrollbackJump || _mode == .textSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            widget.workspace.activeOverlay != FtermOverlay.commandPalette) {
          return;
        }
        _applySelectedPreview();
      });
    }
  }

  @override
  void didUpdateWidget(FtermCommandPaletteOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.workspace, widget.workspace)) return;
    oldWidget.workspace.chromeNotifier.removeListener(
      _handleWorkspaceChromeChanged,
    );
    widget.workspace.chromeNotifier.addListener(_handleWorkspaceChromeChanged);
    if (_themeCatalogListening) {
      oldWidget.workspace.themeCatalog.removeListener(
        _handleThemeCatalogChanged,
      );
      widget.workspace.themeCatalog.addListener(_handleThemeCatalogChanged);
    }
    if (_inThemePicker) {
      _themePickerUserInteracted = false;
      final previousWorkspace = oldWidget.workspace;
      scheduleMicrotask(previousWorkspace.rollbackThemePreview);
      scheduleMicrotask(() {
        if (!mounted || !_inThemePicker) return;
        unawaited(widget.workspace.themeCatalog.ensureLoaded());
      });
      final query = _inputController.text.trim();
      _loadThemePickerResults(query, selectActiveIfEmpty: query.isEmpty);
    }
  }

  @override
  void dispose() {
    if (_inThemePicker) {
      _inThemePicker = false;
      _themePickerUserInteracted = false;
      _themeEntriesByItemId = const <String, ThemeCatalogEntry>{};
      _detachThemeCatalogListener();
      final workspace = widget.workspace;
      scheduleMicrotask(workspace.rollbackThemePreview);
    } else {
      _detachThemeCatalogListener();
    }
    widget.workspace.chromeNotifier.removeListener(
      _handleWorkspaceChromeChanged,
    );
    _inputController
      ..removeListener(_handleInputChanged)
      ..dispose();
    _inputFocusNode.dispose();
    _listScrollController.dispose();
    super.dispose();
  }

  void _attachThemeCatalogListener() {
    if (_themeCatalogListening) return;
    _themeCatalogListening = true;
    widget.workspace.themeCatalog.addListener(_handleThemeCatalogChanged);
  }

  void _detachThemeCatalogListener() {
    if (!_themeCatalogListening) return;
    _themeCatalogListening = false;
    widget.workspace.themeCatalog.removeListener(_handleThemeCatalogChanged);
  }

  void _handleThemeCatalogChanged() {
    if (!mounted || !_inThemePicker) return;
    final query = _inputController.text.trim();
    final selectedId = _selectedIndex >= 0 && _selectedIndex < _items.length
        ? _items[_selectedIndex].id
        : null;
    final snapToActive = !_themePickerUserInteracted && query.isEmpty;
    setState(() {
      _loadThemePickerResults(
        query,
        selectActiveIfEmpty: snapToActive,
        preserveItemId: snapToActive ? null : selectedId,
      );
    });
    if (snapToActive) {
      if (_selectedIndex > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _inThemePicker) {
            _scrollSelectedIntoView();
          }
        });
      }
      return;
    }
    if (_items.isEmpty) {
      widget.workspace.rollbackThemePreview();
    } else {
      _applySelectedPreview();
    }
  }

  void _enterThemePickerMode(PaletteItem item) {
    if (_mode == .commands || _mode == .quickSwitch) {
      widget.workspace.recordRecentCommand(item.id);
    }
    _inThemePicker = true;
    _themePickerUserInteracted = false;
    _attachThemeCatalogListener();
    scheduleMicrotask(() {
      if (!mounted || !_inThemePicker) return;
      unawaited(widget.workspace.themeCatalog.ensureLoaded());
    });
    if (_inputController.text.isNotEmpty) {
      _suppressInputChange = true;
      _inputController.value = TextEditingValue.empty;
      _suppressInputChange = false;
    }
    setState(() {
      _recomputeResults(applyPreview: false);
    });
    _inputFocusNode.requestFocus();
  }

  void _exitThemePickerMode({required bool rollbackPreview}) {
    _inThemePicker = false;
    _themePickerUserInteracted = false;
    _themeEntriesByItemId = const <String, ThemeCatalogEntry>{};
    _detachThemeCatalogListener();
    if (rollbackPreview) {
      widget.workspace.rollbackThemePreview();
    }
  }

  void _handleWorkspaceChromeChanged() {
    if (!mounted) return;
    final requested = widget.workspace.consumeRequestedCommandPaletteInput();
    if (requested == null) return;
    if (_inThemePicker) {
      _exitThemePickerMode(rollbackPreview: true);
      if (requested == _inputController.text) {
        setState(() {
          _recomputeResults(applyPreview: true);
        });
        return;
      }
    }
    if (requested == _inputController.text) return;
    _inputController.value = TextEditingValue(
      text: requested,
      selection: TextSelection.collapsed(offset: requested.length),
    );
  }

  void _handleInputChanged() {
    if (!mounted || _suppressInputChange) return;
    setState(() {
      _recomputeResults(applyPreview: true);
    });
  }

  void _dismissPalette() {
    if (_inThemePicker) {
      _exitThemePickerMode(rollbackPreview: true);
    }
    widget.workspace.dismissOverlay();
  }

  KeyEventResult _handleInputKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return .ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _dismissPalette();
      return .handled;
    }
    if (_isMoveDownEvent(key)) {
      _moveSelection(1);
      return .handled;
    }
    if (_isMoveUpEvent(key)) {
      _moveSelection(-1);
      return .handled;
    }
    if (_handleSelectedSliderKey(key)) {
      return .handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) {
        _executeSelected();
      }
      return .handled;
    }
    return .ignored;
  }

  PaletteSliderSpec? get _selectedSlider {
    if (_selectedIndex < 0 || _selectedIndex >= _items.length) return null;
    return _items[_selectedIndex].slider;
  }

  bool _handleSelectedSliderKey(LogicalKeyboardKey key) {
    final slider = _selectedSlider;
    if (slider == null || !_isAltOnlyPressed()) return false;
    final direction = switch (key) {
      LogicalKeyboardKey.arrowLeft => -1.0,
      LogicalKeyboardKey.arrowRight => 1.0,
      _ => 0.0,
    };
    if (direction == 0.0) return false;
    _handleSliderChanged(
      _selectedIndex,
      slider,
      slider.value + direction * slider.step,
    );
    return true;
  }

  static bool _isAltOnlyPressed() {
    final kb = HardwareKeyboard.instance;
    return kb.isAltPressed &&
        !kb.isControlPressed &&
        !kb.isMetaPressed &&
        !kb.isShiftPressed;
  }

  KeyEventResult _handleOuterKeyEvent(FocusNode _, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _dismissPalette();
      return .handled;
    }
    return .ignored;
  }

  static bool _isCtrlOnlyPressed() {
    final kb = HardwareKeyboard.instance;
    return kb.isControlPressed &&
        !kb.isAltPressed &&
        !kb.isMetaPressed &&
        !kb.isShiftPressed;
  }

  static bool _isMoveDownEvent(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowDown ||
      (key == LogicalKeyboardKey.keyN && _isCtrlOnlyPressed());

  static bool _isMoveUpEvent(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowUp ||
      (key == LogicalKeyboardKey.keyP && _isCtrlOnlyPressed());

  void _moveSelection(int delta) {
    if (_items.isEmpty) return;
    if (_inThemePicker) {
      _themePickerUserInteracted = true;
    }
    setState(() {
      _selectedIndex = (_selectedIndex + delta) % _items.length;
      if (_selectedIndex < 0) _selectedIndex += _items.length;
    });
    _scrollSelectedIntoView();
    _applySelectedPreview();
  }

  bool _hasGroupHeader(int index) {
    final label = _items[index].groupLabel;
    if (label == null || label.isEmpty) return false;
    return index == 0 || label != _items[index - 1].groupLabel;
  }

  static double _estimateTileHeight(PaletteItem item) {
    if (item.slider != null) return _sliderTileHeight;
    if (item.subtitle case final sub? when sub.isNotEmpty) {
      return _subtitleTileHeight;
    }
    final hasPill =
        (item.activeBadge?.isNotEmpty ?? false) ||
        (item.shortcutHint?.isNotEmpty ?? false);
    return hasPill ? _titleWithBadgeTileHeight : _titleOnlyTileHeight;
  }

  ({double top, double bottom}) _estimateItemBounds(int targetIndex) {
    var offset = _listVerticalPadding;
    for (var i = 0; i <= targetIndex; i++) {
      final headerHeight = _hasGroupHeader(i)
          ? (i == 0 ? _firstSectionHeaderHeight : _sectionHeaderHeight)
          : 0.0;
      final itemExtent = headerHeight + _estimateTileHeight(_items[i]);
      if (i == targetIndex) {
        return (top: offset, bottom: offset + itemExtent);
      }
      offset += itemExtent;
    }
    return (top: offset, bottom: offset);
  }

  void _scrollSelectedIntoView() {
    if (!_listScrollController.hasClients || _items.isEmpty) return;
    final position = _listScrollController.position;
    final (:top, :bottom) = _estimateItemBounds(_selectedIndex);
    final visibleTop = position.pixels;
    final visibleBottom = visibleTop + position.viewportDimension;
    if (top < visibleTop) {
      _listScrollController.jumpTo(
        top.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    } else if (bottom > visibleBottom) {
      _listScrollController.jumpTo(
        (bottom - position.viewportDimension).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
  }

  static bool _isModePrefix(String trimmedLeft) {
    if (trimmedLeft.isEmpty) return false;
    final ch = trimmedLeft[0];
    return ch == '>' || ch == ':' || ch == '%';
  }

  void _recomputeResults({required bool applyPreview}) {
    _errorMessage = null;
    _statusHint = null;
    _activeSearchMatches = const <TerminalTextMatch>[];
    _searchTruncated = false;

    if (_inThemePicker && _handleThemePickerRecompute(applyPreview)) {
      return;
    }

    final prevMode = _mode;
    final parsed = parsePaletteInput(_inputController.text);
    _mode = parsed.mode;

    if (applyPreview && prevMode == .textSearch && _mode != .textSearch) {
      widget.workspace.focusedPane?.setSearchHighlights(
        const <TerminalSearchHighlight>[],
      );
    }

    switch (_mode) {
      case .commands:
        _loadCommandResults(parsed.query);
      case .quickSwitch:
        _loadQuickSwitchResults(parsed.query);
      case .scrollbackJump:
        _loadScrollbackJumpResults(parsed.query);
      case .textSearch:
        _loadTextSearchResults(parsed.query);
    }

    _selectedIndex = 0;
    if (_listScrollController.hasClients) {
      _listScrollController.jumpTo(0);
    }
    if (applyPreview) {
      _applySelectedPreview();
    }
  }

  bool _handleThemePickerRecompute(bool applyPreview) {
    final trimmedLeft = _inputController.text.trimLeft();
    if (_isModePrefix(trimmedLeft)) {
      _exitThemePickerMode(rollbackPreview: true);
      return false;
    }
    final query = trimmedLeft.trim();
    if (query.isNotEmpty) {
      _themePickerUserInteracted = true;
    }
    _loadThemePickerResults(query, selectActiveIfEmpty: !applyPreview);
    if (!applyPreview && _selectedIndex > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _inThemePicker) {
          _scrollSelectedIntoView();
        }
      });
    } else if (_listScrollController.hasClients) {
      _listScrollController.jumpTo(0);
    }
    if (applyPreview) {
      if (_items.isEmpty) {
        widget.workspace.rollbackThemePreview();
      } else {
        _applySelectedPreview();
      }
    }
    return true;
  }

  String _persistedActiveThemeId() {
    final settings = widget.workspace.workspaceSettings.themeSettings;
    final rawId = switch (settings.appearanceMode) {
      ThemeAppearanceMode.dark => settings.darkThemeId,
      ThemeAppearanceMode.light => settings.lightThemeId,
      ThemeAppearanceMode.system =>
        widget.workspace.platformBrightness == tui.TerminalBrightness.dark
            ? settings.darkThemeId
            : settings.lightThemeId,
    };
    return canonicalizeThemeId(rawId);
  }

  void _loadThemePickerResults(
    String query, {
    bool selectActiveIfEmpty = false,
    String? preserveItemId,
  }) {
    final catalog = widget.workspace.themeCatalog;
    final persistedActiveId = _persistedActiveThemeId();
    final matched = _matchThemeEntries(catalog.entries, query);
    final entriesById = <String, ThemeCatalogEntry>{};
    final items = <PaletteItem>[];

    for (final (:entry, :matchedIndices) in matched) {
      final item = _buildThemePickerItem(
        entry,
        matchedIndices: matchedIndices,
        persistedActiveId: persistedActiveId,
      );
      entriesById[item.id] = entry;
      items.add(item);
    }

    _themeEntriesByItemId = entriesById;
    _items = List<PaletteItem>.unmodifiable(items);
    if (_items.isEmpty) {
      _statusHint = catalog.isLoading
          ? 'Loading themes...'
          : 'No matching themes.';
      _selectedIndex = 0;
      return;
    }
    _statusHint = null;
    _selectedIndex = _resolveThemePickerSelection(
      query: query,
      persistedActiveId: persistedActiveId,
      selectActiveIfEmpty: selectActiveIfEmpty,
      preserveItemId: preserveItemId,
    );
  }

  PaletteItem _buildThemePickerItem(
    ThemeCatalogEntry entry, {
    required List<int> matchedIndices,
    required String persistedActiveId,
  }) => PaletteItem(
    id: 'theme.pick.${entry.id}',
    title: entry.name,
    subtitle: entry.visualGroup.displayLabel,
    activeBadge: entry.id == persistedActiveId ? 'Active' : null,
    shortcutHint: entry.brightness == tui.TerminalBrightness.dark
        ? 'Dark'
        : 'Light',
    matchedTitleIndices: matchedIndices,
    onPreview: () => widget.workspace.previewTheme(entry.theme),
    onExecute: () => commitPaletteThemeEntry(widget.workspace, entry),
  );

  int _resolveThemePickerSelection({
    required String query,
    required String persistedActiveId,
    required bool selectActiveIfEmpty,
    required String? preserveItemId,
  }) {
    final targetId =
        preserveItemId ??
        (selectActiveIfEmpty && query.isEmpty
            ? 'theme.pick.$persistedActiveId'
            : null);
    if (targetId == null) return 0;
    final idx = _items.indexWhere((it) => it.id == targetId);
    return idx >= 0 ? idx : 0;
  }

  static List<({ThemeCatalogEntry entry, List<int> matchedIndices})>
  _matchThemeEntries(List<ThemeCatalogEntry> entries, String query) {
    if (query.isEmpty) {
      return <({ThemeCatalogEntry entry, List<int> matchedIndices})>[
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
    return <({ThemeCatalogEntry entry, List<int> matchedIndices})>[
      for (final r in ranked)
        (entry: r.entry, matchedIndices: r.matchedIndices),
    ];
  }

  PaletteContext _createPaletteContext() => PaletteContext(
    workspace: widget.workspace,
    isWeb: widget.isWeb,
    platform: _effectivePlatform,
  );

  void _loadCommandResults(String query) {
    _items = queryPaletteCommands(_createPaletteContext(), query);
    if (_items.isEmpty) {
      _statusHint = 'No matching commands.';
    }
  }

  void _loadQuickSwitchResults(String query) {
    _items = queryQuickSwitchItems(_createPaletteContext(), query);
    if (_items.isEmpty) {
      _statusHint = 'No matching tabs, panes, or sessions.';
    }
  }

  void _loadScrollbackJumpResults(String query) {
    final editor = widget.workspace.focusedEditorPane;
    if (editor != null) {
      final result = resolveShaderEditorJump(editor.controller, query);
      _statusHint = result.statusHint;
      _items = _mapEditorJumpCandidates(editor, result.candidates);
      return;
    }
    final pane = widget.workspace.focusedPane;
    if (pane == null) {
      _items = const <PaletteItem>[];
      _statusHint = 'No active pane to jump in.';
      return;
    }
    final result = resolveTerminalScrollbackJump(pane, query);
    _statusHint = result.statusHint;
    _items = _mapTerminalJumpCandidates(pane, result.candidates);
  }

  List<PaletteItem> _mapTerminalJumpCandidates(
    FtermPaneController pane,
    List<ScrollbackJumpCandidate> candidates,
  ) => <PaletteItem>[
    for (final c in candidates)
      PaletteItem(
        id: c.id,
        category: c.isLandmark ? 'Jump' : 'Prompt',
        title: c.title,
        subtitle: c.subtitle,
        icon: c.isLandmark
            ? Icons.vertical_align_center
            : Icons.subdirectory_arrow_right,
        matchedTitleIndices: c.matchedIndices,
        onPreview: c.targetVirtualRow == null
            ? null
            : () => pane.scrollToVirtualRow(c.targetVirtualRow!),
        onExecute: c.targetVirtualRow == null
            ? null
            : () => pane.scrollToVirtualRow(c.targetVirtualRow!),
      ),
  ];

  List<PaletteItem> _mapEditorJumpCandidates(
    ShaderEditorPane editor,
    List<ScrollbackJumpCandidate> candidates,
  ) => <PaletteItem>[
    for (final c in candidates)
      PaletteItem(
        id: c.id,
        category: c.isLandmark ? 'Jump' : 'Line',
        title: c.title,
        subtitle: c.subtitle,
        icon: c.isLandmark ? Icons.vertical_align_center : Icons.code,
        matchedTitleIndices: c.matchedIndices,
        onPreview: c.editorLine == null
            ? null
            : () => editor.controller.jumpToLine(c.editorLine!),
        onExecute: c.editorLine == null
            ? null
            : () => editor.controller.jumpToLine(c.editorLine!),
      ),
  ];

  void _loadTextSearchResults(String query) {
    final editor = widget.workspace.focusedEditorPane;
    final pane = widget.workspace.focusedPane;
    if (editor == null && pane == null) {
      _items = const <PaletteItem>[];
      _statusHint = 'No active pane to search.';
      return;
    }
    if (query.isEmpty) {
      _items = const <PaletteItem>[];
      _statusHint = 'Type text to search active pane (Aa case, .* regex).';
      return;
    }
    final result = editor != null
        ? searchShaderEditor(
            editor.controller,
            query,
            caseSensitive: _searchCaseSensitive,
            useRegex: _searchUseRegex,
          )
        : searchTerminalPane(
            pane!,
            query,
            caseSensitive: _searchCaseSensitive,
            useRegex: _searchUseRegex,
          );
    _errorMessage = result.errorMessage;
    _activeSearchMatches = result.matches;
    _searchTruncated = result.truncated;
    if (result.errorMessage != null) {
      _items = const <PaletteItem>[];
      return;
    }
    if (result.matches.isEmpty) {
      _items = const <PaletteItem>[];
      _statusHint = 'No matches found.';
      return;
    }
    _items = editor != null
        ? _mapEditorSearchMatches(editor, result.matches)
        : _mapTerminalSearchMatches(pane!, result.matches);
  }

  List<PaletteItem> _mapTerminalSearchMatches(
    FtermPaneController pane,
    List<TerminalTextMatch> matches,
  ) => <PaletteItem>[
    for (var i = 0; i < matches.length; i++)
      _terminalMatchToItem(pane, matches[i], i),
  ];

  PaletteItem _terminalMatchToItem(
    FtermPaneController pane,
    TerminalTextMatch match,
    int index,
  ) => PaletteItem(
    id: 'search.term.$index',
    category: 'L${match.oneBasedLine}:${match.startCol + 1}',
    title: match.snippet,
    icon: Icons.search,
    matchedTitleIndices: _utf16RangeToGraphemeIndices(
      match.snippet,
      match.snippetMatchStart,
      match.snippetMatchEnd,
    ),
    onPreview: match.virtualRow == null
        ? null
        : () => pane.scrollToVirtualRow(match.virtualRow!),
    onExecute: match.virtualRow == null
        ? null
        : () => pane.scrollToVirtualRow(match.virtualRow!),
  );

  List<PaletteItem> _mapEditorSearchMatches(
    ShaderEditorPane editor,
    List<TerminalTextMatch> matches,
  ) => <PaletteItem>[
    for (var i = 0; i < matches.length; i++)
      _editorMatchToItem(editor, matches[i], i),
  ];

  PaletteItem _editorMatchToItem(
    ShaderEditorPane editor,
    TerminalTextMatch match,
    int index,
  ) {
    final line = match.editorLine;
    final col = match.editorColumn ?? 1;
    void jump() {
      if (line == null) return;
      editor.controller.jumpToLine(
        line,
        oneBasedColumn: col,
        selectionLength: match.matchLength,
      );
    }

    return PaletteItem(
      id: 'search.editor.$index',
      category: 'L${match.oneBasedLine}:$col',
      title: match.snippet,
      icon: Icons.find_in_page_outlined,
      matchedTitleIndices: _utf16RangeToGraphemeIndices(
        match.snippet,
        match.snippetMatchStart,
        match.snippetMatchEnd,
      ),
      onPreview: jump,
      onExecute: jump,
    );
  }

  void _applySelectedPreview() {
    if (_mode == .textSearch) {
      final pane = widget.workspace.focusedPane;
      if (pane != null) {
        final spans = _activeSearchMatches.isEmpty
            ? const <TerminalSearchHighlight>[]
            : buildHighlightsForMatches(_activeSearchMatches, _selectedIndex);
        pane.setSearchHighlights(spans);
      }
    }
    if (_items.isEmpty ||
        _selectedIndex < 0 ||
        _selectedIndex >= _items.length) {
      return;
    }
    _items[_selectedIndex].onPreview?.call();
  }

  void _toggleSearchCase() {
    setState(() {
      _searchCaseSensitive = !_searchCaseSensitive;
      _recomputeResults(applyPreview: true);
    });
  }

  void _toggleSearchRegex() {
    setState(() {
      _searchUseRegex = !_searchUseRegex;
      _recomputeResults(applyPreview: true);
    });
  }

  void _executeSelected() {
    if (_items.isEmpty ||
        _selectedIndex < 0 ||
        _selectedIndex >= _items.length) {
      return;
    }
    _executeItem(_items[_selectedIndex]);
  }

  void _selectRow(int index) {
    if (index < 0 || index >= _items.length || index == _selectedIndex) return;
    setState(() {
      _selectedIndex = index;
    });
    _applySelectedPreview();
  }

  void _handleSliderChanged(
    int index,
    PaletteSliderSpec slider,
    double rawValue,
  ) {
    if (index < 0 || index >= _items.length) return;
    final clamped = rawValue.clamp(slider.min, slider.max).toDouble();
    final item = _items[index];
    final isCommandRecordable =
        _mode == .commands ||
        (_mode == .quickSwitch && !item.id.startsWith('switch.'));
    if (isCommandRecordable) {
      widget.workspace.recordRecentCommand(item.id);
    }
    slider.onChanged(clamped);
    if (!mounted) return;
    setState(() {
      _selectedIndex = index;
      _refreshItemsInPlace();
    });
  }

  void _refreshItemsInPlace() {
    if (_mode != .commands && _mode != .quickSwitch) return;
    final fresh = _mode == .commands
        ? buildPaletteCommands(_createPaletteContext())
        : buildQuickSwitchItems(_createPaletteContext());
    final byId = <String, PaletteItem>{for (final item in fresh) item.id: item};
    _items = List<PaletteItem>.unmodifiable(<PaletteItem>[
      for (final current in _items)
        if (byId[current.id] case final updated?)
          updated.copyWith(
            matchedTitleIndices: current.matchedTitleIndices,
            groupLabel: current.groupLabel,
            clearGroupLabel: current.groupLabel == null,
          )
        else
          current,
    ]);
  }

  bool _isCommandRecordable(PaletteItem item, {required bool wasThemePicker}) {
    if (wasThemePicker) return false;
    return _mode == .commands ||
        (_mode == .quickSwitch && !item.id.startsWith('switch.'));
  }

  void _finalizePreviewBeforeExecute({required bool wasThemePicker}) {
    if (wasThemePicker) {
      _exitThemePickerMode(rollbackPreview: false);
      return;
    }
    if (_mode == .scrollbackJump || _mode == .textSearch) {
      widget.workspace.commitCommandPalettePreview();
    } else {
      widget.workspace.rollbackCommandPalettePreview();
    }
  }

  void _executeItem(PaletteItem item) {
    if (item.id == paletteChooseThemeCommandId) {
      _enterThemePickerMode(item);
      return;
    }
    final action = item.onExecute;
    if (action == null && item.slider == null) return;
    final wasThemePicker = _inThemePicker;
    if (_isCommandRecordable(item, wasThemePicker: wasThemePicker)) {
      widget.workspace.recordRecentCommand(item.id);
    }
    _finalizePreviewBeforeExecute(wasThemePicker: wasThemePicker);
    if (action != null) {
      final result = action();
      if (result is Future<void>) {
        unawaited(result);
      }
    }
    if (widget.workspace.activeOverlay == FtermOverlay.commandPalette) {
      widget.workspace.dismissOverlay();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _handleOuterKeyEvent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _PaletteHeaderInput(
            mode: _mode,
            inThemePicker: _inThemePicker,
            palette: p,
            controller: _inputController,
            focusNode: _inputFocusNode,
            searchCaseSensitive: _searchCaseSensitive,
            searchUseRegex: _searchUseRegex,
            onToggleCase: _toggleSearchCase,
            onToggleRegex: _toggleSearchRegex,
          ),
          Divider(height: 1, thickness: 1, color: p.border),
          _PaletteStatusBar(
            palette: p,
            mode: _mode,
            matchCount: _activeSearchMatches.length,
            selectedIndex: _selectedIndex,
            truncated: _searchTruncated,
            errorMessage: _errorMessage,
            statusHint: _statusHint,
          ),
          if (_items.isNotEmpty)
            Flexible(
              child: ListView.builder(
                key: const ValueKey('palette-results-list'),
                controller: _listScrollController,
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: _items.length,
                itemBuilder: (context, index) => _buildResultEntry(index),
              ),
            ),
          Divider(height: 1, thickness: 1, color: p.border),
          _PaletteFooterBar(
            palette: p,
            hasSelectedSlider: _selectedSlider != null,
            inThemePicker: _inThemePicker,
          ),
        ],
      ),
    );
  }

  Widget _buildResultEntry(int index) {
    final item = _items[index];
    final showGroupHeader = _hasGroupHeader(index);
    final tile = _PaletteResultTile(
      item: item,
      palette: widget.palette,
      selected: index == _selectedIndex,
      swatchTheme: _inThemePicker
          ? _themeEntriesByItemId[item.id]?.theme
          : null,
      onTap: item.slider != null
          ? () => _selectRow(index)
          : () => _executeItem(item),
      onSliderChanged: item.slider == null
          ? null
          : (value) => _handleSliderChanged(index, item.slider!, value),
    );
    if (!showGroupHeader) return tile;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _PaletteSectionHeader(
          label: item.groupLabel!,
          palette: widget.palette,
          topPadding: index == 0 ? 2 : 8,
        ),
        tile,
      ],
    );
  }
}

final class _PaletteHeaderInput extends StatelessWidget {
  final PaletteMode mode;
  final bool inThemePicker;
  final FtermOverlayPalette palette;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool searchCaseSensitive;
  final bool searchUseRegex;
  final VoidCallback onToggleCase;
  final VoidCallback onToggleRegex;

  const _PaletteHeaderInput({
    required this.mode,
    required this.inThemePicker,
    required this.palette,
    required this.controller,
    required this.focusNode,
    required this.searchCaseSensitive,
    required this.searchUseRegex,
    required this.onToggleCase,
    required this.onToggleRegex,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        children: <Widget>[
          Container(
            key: const ValueKey('palette-mode-badge'),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: p.accent.withValues(alpha: 0.45)),
            ),
            child: Text(
              inThemePicker ? 'Themes' : mode.label,
              style: TextStyle(
                color: p.accent,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                fontFamily: castPrimaryFontFamily,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: const ValueKey('palette-input'),
              controller: controller,
              focusNode: focusNode,
              autofocus: true,
              maxLines: 1,
              style: TextStyle(
                color: p.foreground,
                fontFamily: castPrimaryFontFamily,
                fontSize: 12.5,
              ),
              cursorColor: p.accent,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 4),
                hintText: inThemePicker
                    ? 'Search color themes (↑↓ preview, ↵ apply, Esc cancel)...'
                    : _hintForMode(mode),
                hintStyle: TextStyle(
                  color: p.muted,
                  fontFamily: castPrimaryFontFamily,
                  fontSize: 12,
                ),
              ),
            ),
          ),
          if (!inThemePicker && mode == .textSearch) ...<Widget>[
            const SizedBox(width: 4),
            _SearchOptionChip(
              key: const ValueKey('palette-search-case-toggle'),
              label: 'Aa',
              tooltip: 'Match case',
              active: searchCaseSensitive,
              palette: p,
              onTap: onToggleCase,
            ),
            const SizedBox(width: 4),
            _SearchOptionChip(
              key: const ValueKey('palette-search-regex-toggle'),
              label: '.*',
              tooltip: 'Use regular expression',
              active: searchUseRegex,
              palette: p,
              onTap: onToggleRegex,
            ),
          ],
        ],
      ),
    );
  }

  static String _hintForMode(PaletteMode mode) => switch (mode) {
    .commands => 'Type a command...',
    .quickSwitch => 'Switch tab, pane, session, or type >, :, %...',
    .scrollbackJump => 'Line (:120, :-50, :50%) or filter prompts...',
    .textSearch => 'Search active pane text...',
  };
}

final class _SearchOptionChip extends StatelessWidget {
  final String label;
  final String tooltip;
  final bool active;
  final FtermOverlayPalette palette;
  final VoidCallback onTap;

  const _SearchOptionChip({
    super.key,
    required this.label,
    required this.tooltip,
    required this.active,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: active ? p.accent.withValues(alpha: 0.22) : p.surfaceAlt,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: active ? p.accent : p.border),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: active ? p.accent : p.muted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              fontFamily: castPrimaryFontFamily,
            ),
          ),
        ),
      ),
    );
  }
}

final class _PaletteStatusBar extends StatelessWidget {
  final FtermOverlayPalette palette;
  final PaletteMode mode;
  final int matchCount;
  final int selectedIndex;
  final bool truncated;
  final String? errorMessage;
  final String? statusHint;

  const _PaletteStatusBar({
    required this.palette,
    required this.mode,
    required this.matchCount,
    required this.selectedIndex,
    required this.truncated,
    required this.errorMessage,
    required this.statusHint,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    if (errorMessage != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(
          errorMessage!,
          key: const ValueKey('palette-error-message'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: p.danger, fontSize: 11.5),
        ),
      );
    }
    if (mode == .textSearch && matchCount > 0) {
      final current = math.min(selectedIndex + 1, matchCount);
      final capSuffix = truncated ? '+' : '';
      final truncNote = truncated ? ' (capped)' : '';
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Text(
          '$current of $matchCount$capSuffix matches$truncNote',
          key: const ValueKey('palette-match-count'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: p.muted, fontSize: 11),
        ),
      );
    }
    if (statusHint != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          statusHint!,
          key: const ValueKey('palette-status-hint'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: p.muted, fontSize: 11.5),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

final class _PaletteSectionHeader extends StatelessWidget {
  final String label;
  final FtermOverlayPalette palette;
  final double topPadding;

  const _PaletteSectionHeader({
    required this.label,
    required this.palette,
    required this.topPadding,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(12, topPadding, 12, 3),
    child: Text(
      label.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: palette.muted,
        fontSize: 10,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
        fontFamily: castPrimaryFontFamily,
      ),
    ),
  );
}

final class _PaletteResultTile extends StatelessWidget {
  final PaletteItem item;
  final FtermOverlayPalette palette;
  final bool selected;
  final tui.TerminalColorTheme? swatchTheme;
  final VoidCallback onTap;
  final ValueChanged<double>? onSliderChanged;

  const _PaletteResultTile({
    required this.item,
    required this.palette,
    required this.selected,
    this.swatchTheme,
    required this.onTap,
    this.onSliderChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final bg = selected ? p.accent.withValues(alpha: 0.16) : Colors.transparent;
    final slider = item.slider;
    return InkWell(
      key: ValueKey('palette-item-${item.id}'),
      canRequestFocus: false,
      onTap: onTap,
      child: Container(
        color: bg,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                ..._buildLeading(p),
                Expanded(child: _buildTitleColumn(p, slider)),
                ..._buildTrailing(p, slider),
              ],
            ),
            if (slider != null && onSliderChanged != null)
              _PaletteInlineSlider(
                itemId: item.id,
                slider: slider,
                palette: p,
                indent: item.icon != null ? 22.0 : 0.0,
                onChanged: onSliderChanged!,
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildLeading(FtermOverlayPalette p) {
    if (swatchTheme case final theme?) {
      return <Widget>[
        _PaletteThemeSwatchDots(theme: theme, border: p.border),
        const SizedBox(width: 8),
      ];
    }
    if (item.icon case final icon?) {
      return <Widget>[
        Icon(icon, size: 14, color: selected ? p.accent : p.muted),
        const SizedBox(width: 8),
      ];
    }
    return const <Widget>[];
  }

  Widget _buildTitleColumn(FtermOverlayPalette p, PaletteSliderSpec? slider) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _HighlightedTitleText(
            category: item.category,
            title: item.title,
            matchedIndices: item.matchedTitleIndices,
            palette: p,
          ),
          if (slider == null &&
              item.subtitle != null &&
              item.subtitle!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Text(
                item.subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.muted, fontSize: 10.5),
              ),
            ),
        ],
      );

  List<Widget> _buildTrailing(
    FtermOverlayPalette p,
    PaletteSliderSpec? slider,
  ) => <Widget>[
    if (slider != null)
      Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Text(
          slider.formatValue(slider.value),
          key: ValueKey('palette-slider-value-${item.id}'),
          style: TextStyle(
            color: p.accent,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            fontFamily: castPrimaryFontFamily,
          ),
        ),
      ),
    if (item.activeBadge case final badge? when badge.isNotEmpty)
      Padding(
        padding: const EdgeInsets.only(left: 6),
        child: _PaletteBadgePill(
          text: badge,
          foreground: p.accent,
          background: p.accent.withValues(alpha: 0.15),
          borderColor: p.accent.withValues(alpha: 0.45),
        ),
      ),
    if (item.shortcutHint case final hint? when hint.isNotEmpty)
      Padding(
        padding: const EdgeInsets.only(left: 6),
        child: _PaletteBadgePill(
          text: hint,
          foreground: p.muted,
          background: p.surfaceAlt,
          borderColor: p.border,
        ),
      ),
  ];
}

final class _PaletteInlineSlider extends StatelessWidget {
  final String itemId;
  final PaletteSliderSpec slider;
  final FtermOverlayPalette palette;
  final double indent;
  final ValueChanged<double> onChanged;

  const _PaletteInlineSlider({
    required this.itemId,
    required this.slider,
    required this.palette,
    required this.indent,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final clamped = slider.value.clamp(slider.min, slider.max).toDouble();
    return Padding(
      padding: EdgeInsets.only(left: indent, top: 2),
      child: SizedBox(
        height: 22,
        child: Row(
          children: <Widget>[
            _SliderStepButton(
              key: ValueKey('palette-slider-dec-$itemId'),
              label: '−',
              palette: p,
              onTap: clamped > slider.min
                  ? () => onChanged(clamped - slider.step)
                  : null,
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3.5,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 5.5,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 10,
                  ),
                  activeTrackColor: p.accent,
                  inactiveTrackColor: p.surfaceAlt,
                  thumbColor: p.foreground,
                ),
                child: Slider(
                  key: ValueKey('palette-slider-$itemId'),
                  value: clamped,
                  min: slider.min,
                  max: slider.max,
                  divisions: slider.divisions,
                  onChanged: onChanged,
                ),
              ),
            ),
            _SliderStepButton(
              key: ValueKey('palette-slider-inc-$itemId'),
              label: '+',
              palette: p,
              onTap: clamped < slider.max
                  ? () => onChanged(clamped + slider.step)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

final class _SliderStepButton extends StatelessWidget {
  final String label;
  final FtermOverlayPalette palette;
  final VoidCallback? onTap;

  const _SliderStepButton({
    super.key,
    required this.label,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    canRequestFocus: false,
    borderRadius: BorderRadius.circular(3),
    onTap: onTap,
    child: Container(
      width: 20,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.surfaceAlt,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: palette.border),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: onTap == null
              ? palette.muted.withValues(alpha: 0.4)
              : palette.foreground,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          height: 1.0,
        ),
      ),
    ),
  );
}

final class _HighlightedTitleText extends StatelessWidget {
  final String? category;
  final String title;
  final List<int> matchedIndices;
  final FtermOverlayPalette palette;

  const _HighlightedTitleText({
    required this.category,
    required this.title,
    required this.matchedIndices,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final baseStyle = TextStyle(
      color: palette.foreground,
      fontFamily: castPrimaryFontFamily,
      fontSize: 12,
    );
    final matchStyle = baseStyle.copyWith(
      color: palette.accent,
      fontWeight: FontWeight.w700,
    );
    final spans = <TextSpan>[
      if (category case final cat? when cat.isNotEmpty)
        TextSpan(
          text: '$cat: ',
          style: baseStyle.copyWith(color: palette.muted),
        ),
      ..._buildTitleSpans(title, matchedIndices, baseStyle, matchStyle),
    ];
    return Text.rich(
      TextSpan(style: baseStyle, children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  static List<TextSpan> _buildTitleSpans(
    String title,
    List<int> matchedIndices,
    TextStyle baseStyle,
    TextStyle matchStyle,
  ) {
    if (matchedIndices.isEmpty || title.isEmpty) {
      return <TextSpan>[TextSpan(text: title, style: baseStyle)];
    }
    final matchSet = matchedIndices.toSet();
    final spans = <TextSpan>[];
    final buffer = StringBuffer();
    bool? currentMatched;
    var idx = 0;

    for (final ch in title.characters) {
      final isMatch = matchSet.contains(idx);
      if (currentMatched != null && currentMatched != isMatch) {
        spans.add(
          TextSpan(
            text: buffer.toString(),
            style: currentMatched ? matchStyle : baseStyle,
          ),
        );
        buffer.clear();
      }
      buffer.write(ch);
      currentMatched = isMatch;
      idx++;
    }
    if (buffer.isNotEmpty) {
      spans.add(
        TextSpan(
          text: buffer.toString(),
          style: (currentMatched ?? false) ? matchStyle : baseStyle,
        ),
      );
    }
    return spans;
  }
}

final class _PaletteBadgePill extends StatelessWidget {
  final String text;
  final Color foreground;
  final Color background;
  final Color borderColor;

  const _PaletteBadgePill({
    required this.text,
    required this.foreground,
    required this.background,
    required this.borderColor,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: borderColor),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: foreground,
        fontSize: 10,
        fontWeight: FontWeight.w600,
        fontFamily: castPrimaryFontFamily,
      ),
    ),
  );
}

final class _PaletteThemeSwatchDots extends StatelessWidget {
  final tui.TerminalColorTheme theme;
  final Color border;

  const _PaletteThemeSwatchDots({required this.theme, required this.border});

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
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < colors.length; i++) ...<Widget>[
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

final class _PaletteFooterBar extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool hasSelectedSlider;
  final bool inThemePicker;

  const _PaletteFooterBar({
    required this.palette,
    this.hasSelectedSlider = false,
    this.inThemePicker = false,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Row(
      children: <Widget>[
        Expanded(
          child: Text(
            inThemePicker
                ? '> commands   : line   % search'
                : '> commands   : line   % search   empty switch',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.muted, fontSize: 10.5),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          inThemePicker
              ? '↑↓ preview  ↵ apply  Esc cancel'
              : (hasSelectedSlider
                    ? 'Alt+←→ adjust  ↵ done  Esc close'
                    : '↑↓ nav  ↵ run  Esc close'),
          style: TextStyle(color: palette.muted, fontSize: 10.5),
        ),
      ],
    ),
  );
}

List<int> _utf16RangeToGraphemeIndices(
  String text,
  int startUtf16,
  int endUtf16,
) {
  if (text.isEmpty || endUtf16 <= startUtf16) return const <int>[];
  final indices = <int>[];
  var utf16Offset = 0;
  var graphemeIndex = 0;
  for (final ch in text.characters) {
    final nextOffset = utf16Offset + ch.length;
    if (nextOffset > startUtf16 && utf16Offset < endUtf16) {
      indices.add(graphemeIndex);
    }
    utf16Offset = nextOffset;
    graphemeIndex++;
    if (utf16Offset >= endUtf16) break;
  }
  return indices;
}
