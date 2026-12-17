import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:termui_flutter/termui_flutter.dart'
    show
        BuiltinShaders,
        ShaderStageHint,
        TerminalShaderPreset,
        TerminalShaderStage;

import '../workspace/tab_shader_rules.dart';
import 'fterm_overlays.dart';

/// Default ordered built-in presets searchable inside [TabShaderMenuEntry].
const List<TerminalShaderPreset> defaultTabShaderMenuPresets =
    <TerminalShaderPreset>[
      .wallpaperWave,
      .cursorGlow,
      .scanlineOverlay,
      .crtLottes,
      .phosphorGlow,
      .retroPhosphor,
    ];

/// Optional stage-hint lookup for custom `.glsl` shader entries.
typedef TabShaderStageHintLookup = ShaderStageHint? Function(
  String entry,
  TerminalShaderStage stage,
);

/// Immutable snapshot of a tab's effective shader state for [TabShaderMenuEntry].
final class TabShaderMenuSnapshot {
  /// Resolution source of the clicked tab's current shader state.
  final TabShaderSource source;

  /// Optional display label for the clicked tab's active shader state.
  final String? activeShaderLabel;

  /// Whether split panes in the clicked tab currently match different
  /// auto-shader rules (renders `Mixed (Auto)` in the header).
  final bool isMixedAuto;

  /// Active ordered shader chains and optional opacity override, or `null`
  /// when inheriting workspace defaults, explicitly `None`, or `Mixed (Auto)`.
  final TabShaderSpec? activeSpec;

  /// Whether clicking `Default` removes a manual pin so a matching auto-shader
  /// rule can take over.
  final bool clearResetsToAuto;

  /// Whether the tab matches an active auto-shader rule (used to update the
  /// `Default` tooltip live when in-place edits pin a shader).
  final bool hasMatchingAutoRule;

  /// Creates a [TabShaderMenuSnapshot].
  const TabShaderMenuSnapshot({
    this.source = .workspaceDefault,
    this.activeShaderLabel,
    this.isMixedAuto = false,
    this.activeSpec,
    this.clearResetsToAuto = false,
    this.hasMatchingAutoRule = false,
  });
}

/// Custom [PopupMenuEntry] rendering a compact tab-shader status header,
/// `Default` / `None (Off)` quick toggles, currently selected shaders as
/// removable & reorderable pills, and an `Add shader…` search box that adds
/// matching presets or custom `.glsl` shaders live in place.
final class TabShaderMenuEntry<T> extends PopupMenuEntry<T> {
  /// Active overlay palette for consistent border and typography styling.
  final FtermOverlayPalette palette;

  /// Resolution source of the clicked tab's current shader state.
  final TabShaderSource source;

  /// Optional short display label for the clicked tab's active shader (for
  /// example `crt_lottes`, `crt_lottes +1`, or `null` when using workspace
  /// defaults).
  final String? activeShaderLabel;

  /// Whether split panes in the clicked tab currently match different
  /// auto-shader rules (renders `Mixed (Auto)` in the header).
  final bool isMixedAuto;

  /// Currently active shader spec (pinned or unified auto-matched), rendered
  /// as removable & reorderable selected pills.
  final TabShaderSpec? activeSpec;

  /// Built-in presets searchable from the `Add shader…` field.
  final List<TerminalShaderPreset> presets;

  /// All available custom `.glsl` shader paths or keys searchable from the
  /// `Add shader…` field (unbounded).
  final List<String> customShaders;

  /// Optional stage-hint lookup used to auto-route custom `.glsl` shaders to
  /// `backgroundChain` (`ShaderStageHint.background`) or `foregroundChain`.
  final TabShaderStageHintLookup? stageHintFor;

  /// Whether clicking `Default` removes a manual pin so a matching auto-shader
  /// rule can take over.
  final bool clearResetsToAuto;

  /// Whether the tab matches an active auto-shader rule (updates the `Default`
  /// tooltip live when in-place edits pin a shader).
  final bool hasMatchingAutoRule;

  /// Invoked live in place (without closing the popup menu) whenever a shader
  /// is added, removed (with remaining shaders), or reordered.
  final ValueChanged<TabShaderSpec>? onSpecChanged;

  /// Invoked live in place (without closing the popup menu) when the user
  /// removes the last selected shader via `×`.
  final VoidCallback? onClearSpec;

  /// Optional live state reader queried after [onSpecChanged] / [onClearSpec]
  /// so the menu stays synchronized with workspace auto-rule fallback state.
  final TabShaderMenuSnapshot? Function()? readLiveState;

  /// Menu result emitted when the user taps the `Default` button.
  final T clearValue;

  /// Menu result emitted when the user taps the `None (Off)` button.
  final T noneValue;

  /// Creates a [TabShaderMenuEntry].
  const TabShaderMenuEntry({
    super.key,
    required this.palette,
    this.source = .workspaceDefault,
    this.activeShaderLabel,
    this.isMixedAuto = false,
    this.activeSpec,
    this.presets = defaultTabShaderMenuPresets,
    this.customShaders = const <String>[],
    this.stageHintFor,
    this.clearResetsToAuto = false,
    this.hasMatchingAutoRule = false,
    this.onSpecChanged,
    this.onClearSpec,
    this.readLiveState,
    required this.clearValue,
    required this.noneValue,
  });

  @override
  double get height => 112.0;

  @override
  bool represents(T? value) => false;

  @override
  State<TabShaderMenuEntry<T>> createState() => _TabShaderMenuEntryState<T>();
}

typedef _ShaderSearchCandidate = ({
  String entry,
  String displayName,
  String searchHaystack,
  TerminalShaderStage stage,
});

typedef _ShaderDragPayload = ({TerminalShaderStage stage, int index});

final class _TabShaderMenuEntryState<T> extends State<TabShaderMenuEntry<T>> {
  late final TextEditingController _searchController;
  late final FocusNode _searchFocusNode;

  late TabShaderSource _source;
  String? _activeLabel;
  late bool _isMixedAuto;
  late bool _clearResetsToAuto;
  late bool _hasMatchingAutoRule;
  late List<String> _backgroundChain;
  late List<String> _foregroundChain;
  double? _backgroundOpacity;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _searchFocusNode = FocusNode()..addListener(_onSearchFocusChanged);
    _applyInitialProps();
  }

  @override
  void didUpdateWidget(TabShaderMenuEntry<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.activeShaderLabel != widget.activeShaderLabel ||
        oldWidget.isMixedAuto != widget.isMixedAuto ||
        oldWidget.activeSpec != widget.activeSpec ||
        oldWidget.clearResetsToAuto != widget.clearResetsToAuto ||
        oldWidget.hasMatchingAutoRule != widget.hasMatchingAutoRule) {
      _applyInitialProps();
    }
  }

  @override
  void dispose() {
    _searchFocusNode
      ..removeListener(_onSearchFocusChanged)
      ..dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _applyInitialProps() {
    _applySnapshot(
      TabShaderMenuSnapshot(
        source: widget.source,
        activeShaderLabel: widget.activeShaderLabel,
        isMixedAuto: widget.isMixedAuto,
        activeSpec: widget.activeSpec,
        clearResetsToAuto: widget.clearResetsToAuto,
        hasMatchingAutoRule: widget.hasMatchingAutoRule,
      ),
    );
  }

  void _applySnapshot(TabShaderMenuSnapshot snapshot) {
    final spec = snapshot.activeSpec;
    _source = snapshot.source;
    _activeLabel = snapshot.activeShaderLabel;
    _isMixedAuto = snapshot.isMixedAuto;
    _clearResetsToAuto = snapshot.clearResetsToAuto;
    _hasMatchingAutoRule =
        snapshot.hasMatchingAutoRule || snapshot.clearResetsToAuto;
    _backgroundChain = spec != null && !spec.isNone
        ? <String>[...spec.backgroundChain]
        : <String>[];
    _foregroundChain = spec != null && !spec.isNone
        ? <String>[...spec.foregroundChain]
        : <String>[];
    _backgroundOpacity = spec?.backgroundOpacity;
  }

  void _onSearchFocusChanged() {
    if (mounted) setState(() {});
  }

  String get _statusLabel => switch (_source) {
    .workspaceDefault || .autoSuppressed => 'Workspace Default',
    .pinnedNone => 'None',
    .autoRule => _formatAutoStatusLabel(),
    .pinned => _formatPinnedStatusLabel(),
  };

  String _formatAutoStatusLabel() {
    if (_isMixedAuto) return 'Mixed (Auto)';
    final trimmed = _activeLabel?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      return trimmed.endsWith('(Auto)') ? trimmed : '$trimmed (Auto)';
    }
    final summary = _formatSelectedSummary();
    return summary == null ? 'Auto' : '$summary (Auto)';
  }

  String _formatPinnedStatusLabel() {
    final trimmed = _activeLabel?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    return _formatSelectedSummary() ?? 'Pinned';
  }

  String? _formatSelectedSummary() {
    final total = _backgroundChain.length + _foregroundChain.length;
    if (total == 0) return null;
    final first = _backgroundChain.isNotEmpty
        ? _backgroundChain.first
        : _foregroundChain.first;
    final name = p.basename(first);
    return total == 1 ? name : '$name +${total - 1}';
  }

  TerminalShaderStage _stageForEntry(String entry) {
    final preset = TerminalShaderPreset.fromWireName(entry);
    if (preset != .none) {
      return BuiltinShaders.defaultStageForPreset(preset);
    }
    final hint = widget.stageHintFor?.call(entry, .foreground);
    return hint == .background ? .background : .foreground;
  }

  List<_ShaderSearchCandidate> _availableCandidates() {
    final seen = <String>{};
    final result = <_ShaderSearchCandidate>[];

    void addCandidate(String raw, TerminalShaderStage stage) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) return;
      final activeChain = stage == .background
          ? _backgroundChain
          : _foregroundChain;
      if (activeChain.contains(trimmed) ||
          activeChain.length >= TabShaderSpec.maxPassesPerStage) {
        return;
      }
      final displayName = p.basename(trimmed);
      result.add((
        entry: trimmed,
        displayName: displayName,
        searchHaystack: '${displayName.toLowerCase()} ${trimmed.toLowerCase()}',
        stage: stage,
      ));
    }

    for (final preset in widget.presets) {
      if (preset == .none) continue;
      addCandidate(
        preset.wireName,
        BuiltinShaders.defaultStageForPreset(preset),
      );
    }
    for (final custom in widget.customShaders) {
      final trimmed = custom.trim();
      if (trimmed.isEmpty) continue;
      addCandidate(trimmed, _stageForEntry(trimmed));
    }
    return result;
  }

  List<_ShaderSearchCandidate> _filteredCandidates() {
    final candidates = _availableCandidates();
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return candidates;
    final normalized = query.replaceAll(' ', '_');
    final prefixMatches = <_ShaderSearchCandidate>[];
    final substringMatches = <_ShaderSearchCandidate>[];

    for (final candidate in candidates) {
      final lowerName = candidate.displayName.toLowerCase();
      if (lowerName.startsWith(query) || lowerName.startsWith(normalized)) {
        prefixMatches.add(candidate);
      } else if (candidate.searchHaystack.contains(query) ||
          candidate.searchHaystack.contains(normalized)) {
        substringMatches.add(candidate);
      }
    }
    return <_ShaderSearchCandidate>[...prefixMatches, ...substringMatches];
  }

  void _addCandidate(
    _ShaderSearchCandidate candidate, {
    bool keepFocus = false,
  }) {
    final target = candidate.stage == .background
        ? _backgroundChain
        : _foregroundChain;
    if (target.contains(candidate.entry) ||
        target.length >= TabShaderSpec.maxPassesPerStage) {
      return;
    }
    target.add(candidate.entry);
    _searchController.clear();
    _commitSelectedSpec();
    if (keepFocus && mounted) {
      _searchFocusNode.requestFocus();
    }
  }

  void _removeShader(TerminalShaderStage stage, String entry) {
    final target = stage == .background ? _backgroundChain : _foregroundChain;
    if (!target.remove(entry)) return;
    if (_backgroundChain.isEmpty && _foregroundChain.isEmpty) {
      widget.onClearSpec?.call();
      _syncAfterLiveMutation(cleared: true);
      return;
    }
    _commitSelectedSpec();
  }

  void _reorderShader(TerminalShaderStage stage, int fromIndex, int toIndex) {
    final target = stage == .background ? _backgroundChain : _foregroundChain;
    if (fromIndex < 0 ||
        fromIndex >= target.length ||
        toIndex < 0 ||
        toIndex >= target.length ||
        fromIndex == toIndex) {
      return;
    }
    final moved = target.removeAt(fromIndex);
    target.insert(toIndex, moved);
    _commitSelectedSpec();
  }

  void _commitSelectedSpec() {
    final nextSpec = TabShaderSpec(
      backgroundChain: _backgroundChain,
      foregroundChain: _foregroundChain,
      backgroundOpacity: _backgroundOpacity,
    );
    widget.onSpecChanged?.call(nextSpec);
    _syncAfterLiveMutation(cleared: false);
  }

  void _syncAfterLiveMutation({required bool cleared}) {
    if (widget.readLiveState?.call() case final snapshot?) {
      setState(() => _applySnapshot(snapshot));
      return;
    }
    setState(() {
      if (cleared) {
        _source = .workspaceDefault;
        _activeLabel = null;
        _isMixedAuto = false;
        _clearResetsToAuto = false;
        _backgroundChain = <String>[];
        _foregroundChain = <String>[];
        _backgroundOpacity = null;
      } else {
        _source = .pinned;
        _activeLabel = null;
        _isMixedAuto = false;
        _clearResetsToAuto = _hasMatchingAutoRule;
      }
    });
  }

  void _submitTopMatch() {
    final matches = _filteredCandidates();
    if (matches.isEmpty) return;
    _addCandidate(matches.first, keepFocus: true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final isDefault =
        _source == .workspaceDefault || _source == .autoSuppressed;
    final hasSelected =
        _backgroundChain.isNotEmpty || _foregroundChain.isNotEmpty;
    final showSuggestions =
        _searchFocusNode.hasFocus || _searchController.text.isNotEmpty;
    final filtered = showSuggestions
        ? _filteredCandidates()
        : const <_ShaderSearchCandidate>[];

    return Padding(
      padding: const .fromLTRB(12, 6, 12, 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 248),
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          children: [
            _HeaderRow(palette: palette, statusLabel: _statusLabel),
            const SizedBox(height: 6),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                _ShaderMenuChip(
                  chipKey: const ValueKey('tab-menu-shader-clear'),
                  label: 'Default',
                  icon: Icons.restart_alt,
                  selected: isDefault,
                  tooltip: _clearResetsToAuto
                      ? 'Reset to Auto-Shader'
                      : 'Workspace Default (Clear Tab Shader)',
                  palette: palette,
                  onTap: () => Navigator.of(context).pop(widget.clearValue),
                ),
                _ShaderMenuChip(
                  chipKey: const ValueKey('tab-menu-shader-none'),
                  label: 'None (Off)',
                  icon: Icons.block,
                  selected: _source == .pinnedNone,
                  tooltip: 'Disable shaders on this tab',
                  palette: palette,
                  onTap: () => Navigator.of(context).pop(widget.noneValue),
                ),
              ],
            ),
            if (hasSelected) ...[
              const SizedBox(height: 6),
              _SelectedShaderPillsList(
                palette: palette,
                backgroundChain: _backgroundChain,
                foregroundChain: _foregroundChain,
                onRemove: _removeShader,
                onReorder: _reorderShader,
              ),
            ],
            const SizedBox(height: 6),
            _ShaderSearchField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              palette: palette,
              onChanged: () => setState(() {}),
              onClear: () {
                _searchController.clear();
                setState(() {});
              },
              onSubmitted: _submitTopMatch,
            ),
            if (showSuggestions) ...[
              const SizedBox(height: 4),
              _ShaderSearchResultsList(
                palette: palette,
                candidates: filtered,
                onSelect: _addCandidate,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

final class _HeaderRow extends StatelessWidget {
  final FtermOverlayPalette palette;
  final String statusLabel;

  const _HeaderRow({required this.palette, required this.statusLabel});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: .spaceBetween,
    children: [
      Text(
        'Tab Shader',
        style: TextStyle(color: palette.muted, fontSize: 11, fontWeight: .w600),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          statusLabel,
          key: const ValueKey('tab-menu-shader-status'),
          maxLines: 1,
          overflow: .ellipsis,
          textAlign: .right,
          style: TextStyle(color: palette.foreground, fontSize: 11),
        ),
      ),
    ],
  );
}

final class _SelectedShaderPillsList extends StatelessWidget {
  final FtermOverlayPalette palette;
  final List<String> backgroundChain;
  final List<String> foregroundChain;
  final void Function(TerminalShaderStage stage, String entry) onRemove;
  final void Function(TerminalShaderStage stage, int fromIndex, int toIndex)
  onReorder;

  const _SelectedShaderPillsList({
    required this.palette,
    required this.backgroundChain,
    required this.foregroundChain,
    required this.onRemove,
    required this.onReorder,
  });

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxHeight: 140),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .stretch,
        children: [
          if (backgroundChain.isNotEmpty)
            _SelectedStageColumn(
              stage: .background,
              chain: backgroundChain,
              palette: palette,
              onRemove: onRemove,
              onReorder: onReorder,
            ),
          if (backgroundChain.isNotEmpty && foregroundChain.isNotEmpty)
            const SizedBox(height: 4),
          if (foregroundChain.isNotEmpty)
            _SelectedStageColumn(
              stage: .foreground,
              chain: foregroundChain,
              palette: palette,
              onRemove: onRemove,
              onReorder: onReorder,
            ),
        ],
      ),
    ),
  );
}

final class _SelectedStageColumn extends StatelessWidget {
  final TerminalShaderStage stage;
  final List<String> chain;
  final FtermOverlayPalette palette;
  final void Function(TerminalShaderStage stage, String entry) onRemove;
  final void Function(TerminalShaderStage stage, int fromIndex, int toIndex)
  onReorder;

  const _SelectedStageColumn({
    required this.stage,
    required this.chain,
    required this.palette,
    required this.onRemove,
    required this.onReorder,
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: .min,
    crossAxisAlignment: .stretch,
    children: [
      for (var i = 0; i < chain.length; i++) ...[
        if (i > 0) const SizedBox(height: 4),
        _SelectedShaderPill(
          stage: stage,
          entry: chain[i],
          index: i,
          stageCount: chain.length,
          palette: palette,
          onRemove: () => onRemove(stage, chain[i]),
          onReorder: (from, to) => onReorder(stage, from, to),
        ),
      ],
    ],
  );
}

final class _SelectedShaderPill extends StatelessWidget {
  final TerminalShaderStage stage;
  final String entry;
  final int index;
  final int stageCount;
  final FtermOverlayPalette palette;
  final VoidCallback onRemove;
  final void Function(int fromIndex, int toIndex) onReorder;

  const _SelectedShaderPill({
    required this.stage,
    required this.entry,
    required this.index,
    required this.stageCount,
    required this.palette,
    required this.onRemove,
    required this.onReorder,
  });

  Widget _buildPillContainer({required bool highlighted}) {
    final canReorder = stageCount >= 2;
    final displayName = p.basename(entry);
    final borderColor = highlighted
        ? palette.accent
        : palette.accent.withValues(alpha: 0.65);

    return Material(
      key: ValueKey('tab-menu-shader-pill-$entry'),
      color: palette.accent.withValues(alpha: highlighted ? 0.24 : 0.14),
      shape: RoundedRectangleBorder(
        borderRadius: .circular(4),
        side: BorderSide(color: borderColor, width: highlighted ? 1.5 : 1.0),
      ),
      clipBehavior: .antiAlias,
      child: Padding(
        padding: const .symmetric(horizontal: 5, vertical: 3),
        child: Row(
          children: [
            if (canReorder) ...[
              Icon(Icons.drag_indicator, size: 12, color: palette.muted),
              const SizedBox(width: 2),
            ],
            _StageBadge(stage: stage, palette: palette),
            const SizedBox(width: 5),
            Expanded(
              child: Tooltip(
                message: entry,
                child: Text(
                  displayName,
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: TextStyle(
                    color: palette.foreground,
                    fontSize: 10.5,
                    fontWeight: .w600,
                  ),
                ),
              ),
            ),
            if (canReorder) ...[
              const SizedBox(width: 2),
              _PillIconButton(
                buttonKey: ValueKey('tab-menu-shader-move-up-$entry'),
                icon: Icons.keyboard_arrow_up,
                tooltip: 'Move earlier',
                color: index > 0
                    ? palette.foreground
                    : palette.muted.withValues(alpha: 0.35),
                onTap: index > 0 ? () => onReorder(index, index - 1) : null,
              ),
              _PillIconButton(
                buttonKey: ValueKey('tab-menu-shader-move-down-$entry'),
                icon: Icons.keyboard_arrow_down,
                tooltip: 'Move later',
                color: index < stageCount - 1
                    ? palette.foreground
                    : palette.muted.withValues(alpha: 0.35),
                onTap: index < stageCount - 1
                    ? () => onReorder(index, index + 1)
                    : null,
              ),
            ],
            const SizedBox(width: 2),
            _PillIconButton(
              buttonKey: ValueKey('tab-menu-shader-remove-$entry'),
              icon: Icons.close,
              tooltip: 'Remove $displayName',
              color: palette.foreground,
              onTap: onRemove,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canReorder = stageCount >= 2;
    if (!canReorder) return _buildPillContainer(highlighted: false);

    return DragTarget<_ShaderDragPayload>(
      onWillAcceptWithDetails: (details) =>
          details.data.stage == stage && details.data.index != index,
      onAcceptWithDetails: (details) => onReorder(details.data.index, index),
      builder: (context, candidateData, _) {
        final pill = _buildPillContainer(highlighted: candidateData.isNotEmpty);
        return Draggable<_ShaderDragPayload>(
          axis: .vertical,
          data: (stage: stage, index: index),
          feedback: Material(
            color: Colors.transparent,
            elevation: 4,
            child: SizedBox(
              width: 224,
              child: _buildPillContainer(highlighted: true),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: pill),
          child: pill,
        );
      },
    );
  }
}

final class _PillIconButton extends StatelessWidget {
  final Key buttonKey;
  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onTap;

  const _PillIconButton({
    required this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      key: buttonKey,
      canRequestFocus: false,
      borderRadius: .circular(3),
      onTap: onTap,
      child: Padding(
        padding: const .all(2),
        child: Icon(icon, size: 13, color: color),
      ),
    ),
  );
}

final class _StageBadge extends StatelessWidget {
  final TerminalShaderStage stage;
  final FtermOverlayPalette palette;

  const _StageBadge({required this.stage, required this.palette});

  @override
  Widget build(BuildContext context) {
    final isBg = stage == .background;
    final fg = isBg ? palette.accent : palette.foreground;
    final bg = isBg
        ? palette.accent.withValues(alpha: 0.18)
        : palette.surfaceAlt;
    final border = isBg
        ? palette.accent.withValues(alpha: 0.55)
        : palette.border;

    return Container(
      padding: const .symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: .circular(3),
        border: .all(color: border),
      ),
      child: Text(
        isBg ? 'BG' : 'FG',
        style: TextStyle(
          color: fg,
          fontSize: 8.5,
          fontWeight: .w700,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

final class _ShaderSearchField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final FtermOverlayPalette palette;
  final VoidCallback onChanged;
  final VoidCallback onClear;
  final VoidCallback onSubmitted;

  const _ShaderSearchField({
    required this.controller,
    required this.focusNode,
    required this.palette,
    required this.onChanged,
    required this.onClear,
    required this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('tab-menu-shader-search'),
    controller: controller,
    focusNode: focusNode,
    onChanged: (_) => onChanged(),
    onSubmitted: (_) => onSubmitted(),
    textInputAction: .done,
    style: TextStyle(color: palette.foreground, fontSize: 11),
    decoration: InputDecoration(
      isDense: true,
      hintText: 'Add shader…',
      hintStyle: TextStyle(color: palette.muted, fontSize: 11),
      filled: true,
      fillColor: palette.surface,
      contentPadding: const .symmetric(horizontal: 6, vertical: 6),
      prefixIcon: Padding(
        padding: const .only(left: 6, right: 4),
        child: Icon(Icons.search, size: 13, color: palette.muted),
      ),
      prefixIconConstraints: const BoxConstraints(minWidth: 22, minHeight: 22),
      suffixIcon: controller.text.isEmpty
          ? null
          : InkWell(
              key: const ValueKey('tab-menu-shader-search-clear'),
              canRequestFocus: false,
              onTap: onClear,
              child: Padding(
                padding: const .symmetric(horizontal: 5),
                child: Icon(Icons.close, size: 12, color: palette.muted),
              ),
            ),
      suffixIconConstraints: const BoxConstraints(minWidth: 20, minHeight: 20),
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
        borderSide: BorderSide(color: palette.accent, width: 1.2),
      ),
    ),
  );
}

final class _ShaderSearchResultsList extends StatelessWidget {
  final FtermOverlayPalette palette;
  final List<_ShaderSearchCandidate> candidates;
  final void Function(_ShaderSearchCandidate candidate) onSelect;

  const _ShaderSearchResultsList({
    required this.palette,
    required this.candidates,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('tab-menu-shader-search-results'),
    decoration: BoxDecoration(
      color: palette.surface,
      borderRadius: .circular(4),
      border: .all(color: palette.border),
    ),
    clipBehavior: .antiAlias,
    child: candidates.isEmpty
        ? Padding(
            key: const ValueKey('tab-menu-shader-search-empty'),
            padding: const .symmetric(horizontal: 8, vertical: 6),
            child: Text(
              'No matching shaders',
              style: TextStyle(color: palette.muted, fontSize: 10.5),
            ),
          )
        : ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 130),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: .min,
                crossAxisAlignment: .stretch,
                children: [
                  for (var i = 0; i < candidates.length; i++) ...[
                    if (i > 0)
                      Divider(height: 1, thickness: 1, color: palette.border),
                    _ShaderSearchResultRow(
                      candidate: candidates[i],
                      palette: palette,
                      onTap: () => onSelect(candidates[i]),
                    ),
                  ],
                ],
              ),
            ),
          ),
  );
}

final class _ShaderSearchResultRow extends StatelessWidget {
  final _ShaderSearchCandidate candidate;
  final FtermOverlayPalette palette;
  final VoidCallback onTap;

  const _ShaderSearchResultRow({
    required this.candidate,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    key: ValueKey('tab-menu-shader-option-${candidate.entry}'),
    canRequestFocus: false,
    onTap: onTap,
    child: Padding(
      padding: const .symmetric(horizontal: 6, vertical: 5),
      child: Row(
        children: [
          _StageBadge(stage: candidate.stage, palette: palette),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              candidate.displayName,
              maxLines: 1,
              overflow: .ellipsis,
              style: TextStyle(color: palette.foreground, fontSize: 10.5),
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.add, size: 12, color: palette.muted),
        ],
      ),
    ),
  );
}

final class _ShaderMenuChip extends StatelessWidget {
  final Key chipKey;
  final String label;
  final IconData? icon;
  final bool selected;
  final String tooltip;
  final FtermOverlayPalette palette;
  final VoidCallback onTap;

  const _ShaderMenuChip({
    required this.chipKey,
    required this.label,
    required this.selected,
    required this.tooltip,
    required this.palette,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected ? palette.accent : palette.foreground;
    final bg = selected
        ? palette.accent.withValues(alpha: 0.16)
        : palette.surface;
    final border = selected ? palette.accent : palette.border;

    return Tooltip(
      message: tooltip,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: .circular(4),
          side: BorderSide(color: border, width: selected ? 1.2 : 1.0),
        ),
        clipBehavior: .antiAlias,
        child: InkWell(
          key: chipKey,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 118),
            child: Padding(
              padding: const .symmetric(horizontal: 6, vertical: 3),
              child: Row(
                mainAxisSize: .min,
                children: [
                  if (icon case final iconData?) ...[
                    Icon(iconData, size: 11, color: fg),
                    const SizedBox(width: 3),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: 10.5,
                        fontWeight: selected ? .w600 : .w400,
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
