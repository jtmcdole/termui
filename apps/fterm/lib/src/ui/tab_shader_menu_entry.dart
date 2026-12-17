import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:termui_flutter/termui_flutter.dart' show TerminalShaderPreset;

import '../workspace/tab_shader_rules.dart';
import 'fterm_overlays.dart';

/// Default ordered built-in presets shown as compact quick-action chips inside
/// [TabShaderMenuEntry].
const List<TerminalShaderPreset> defaultTabShaderMenuPresets =
    <TerminalShaderPreset>[
      .wallpaperWave,
      .cursorGlow,
      .scanlineOverlay,
      .crtLottes,
      .phosphorGlow,
      .retroPhosphor,
    ];

/// Custom [PopupMenuEntry] rendering a compact tab-shader status header and
/// quick-action chips inside a tab's right-click context menu, styled to match
/// `TabColorSwatchMenuEntry`.
final class TabShaderMenuEntry<T> extends PopupMenuEntry<T> {
  /// Active overlay palette for consistent border and typography styling.
  final FtermOverlayPalette palette;

  /// Resolution source of the clicked tab's current shader state.
  final TabShaderSource source;

  /// Optional short display label for the clicked tab's active shader (for
  /// example `crt_lottes`, `2 Shaders`, or `null` when using workspace
  /// defaults).
  final String? activeShaderLabel;

  /// Whether split panes in the clicked tab currently match different
  /// auto-shader rules (renders `Mixed (Auto)` in the header).
  final bool isMixedAuto;

  /// Currently active shader entry IDs (preset `wireName`s or custom `.glsl`
  /// paths) highlighted as selected in the quick-action chip list.
  final Set<String> activeShaderEntries;

  /// Built-in presets rendered as quick-action chips.
  final List<TerminalShaderPreset> presets;

  /// Available custom `.glsl` shader paths or keys, capped inline at
  /// [maxCustomChips].
  final List<String> customShaders;

  /// Maximum number of custom `.glsl` chips displayed inline before users fall
  /// back to the `More…` chip.
  final int maxCustomChips;

  /// Whether clicking Reset / Default removes a manual pin so a matching
  /// auto-shader rule can take over.
  final bool clearResetsToAuto;

  /// Builds the menu result emitted when the user taps a built-in preset
  /// (`preset.wireName`) or custom `.glsl` shader chip.
  final T Function(String entry) onSelectEntry;

  /// Menu result emitted when the user taps the Reset / Default chip.
  final T clearValue;

  /// Menu result emitted when the user taps the `None (Off)` chip.
  final T noneValue;

  /// Optional menu result emitted when the user taps the `More…` chip to open
  /// the full multi-pass pin dialog (`showPinTabShaderDialog`).
  final T? moreValue;

  /// Creates a [TabShaderMenuEntry].
  const TabShaderMenuEntry({
    super.key,
    required this.palette,
    this.source = .workspaceDefault,
    this.activeShaderLabel,
    this.isMixedAuto = false,
    this.activeShaderEntries = const <String>{},
    this.presets = defaultTabShaderMenuPresets,
    this.customShaders = const <String>[],
    this.maxCustomChips = 4,
    this.clearResetsToAuto = false,
    required this.onSelectEntry,
    required this.clearValue,
    required this.noneValue,
    this.moreValue,
  });

  @override
  double get height => 88.0;

  @override
  bool represents(T? value) => false;

  @override
  State<TabShaderMenuEntry<T>> createState() => _TabShaderMenuEntryState<T>();
}

final class _TabShaderMenuEntryState<T> extends State<TabShaderMenuEntry<T>> {
  String get _statusLabel => switch (widget.source) {
    .workspaceDefault || .autoSuppressed => 'Workspace Default',
    .pinnedNone => 'None',
    .autoRule => _formatAutoStatusLabel(),
    .pinned => _formatPinnedStatusLabel(),
  };

  String _formatAutoStatusLabel() {
    if (widget.isMixedAuto) return 'Mixed (Auto)';
    final trimmed = widget.activeShaderLabel?.trim();
    if (trimmed == null || trimmed.isEmpty) return 'Auto';
    return trimmed.endsWith('(Auto)') ? trimmed : '$trimmed (Auto)';
  }

  String _formatPinnedStatusLabel() {
    final trimmed = widget.activeShaderLabel?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    final entries = widget.activeShaderEntries;
    if (entries.length == 1) return p.basename(entries.first);
    if (entries.length > 1) return '${entries.length} Shaders';
    return 'Pinned';
  }

  List<String> _boundedCustomShaders() {
    if (widget.maxCustomChips <= 0 || widget.customShaders.isEmpty) {
      return const <String>[];
    }
    final seen = <String>{for (final preset in widget.presets) preset.wireName};
    final result = <String>[];
    for (final raw in widget.customShaders) {
      if (result.length >= widget.maxCustomChips) break;
      final trimmed = raw.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) continue;
      result.add(trimmed);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final isDefault =
        widget.source == .workspaceDefault || widget.source == .autoSuppressed;
    final visiblePresets = <TerminalShaderPreset>[
      for (final preset in widget.presets)
        if (preset != .none) preset,
    ];
    final visibleCustom = _boundedCustomShaders();

    return Padding(
      padding: const .fromLTRB(12, 6, 12, 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 236),
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            Row(
              mainAxisAlignment: .spaceBetween,
              children: [
                Text(
                  'Tab Shader',
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 11,
                    fontWeight: .w600,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _statusLabel,
                    key: const ValueKey('tab-menu-shader-status'),
                    maxLines: 1,
                    overflow: .ellipsis,
                    textAlign: .right,
                    style: TextStyle(color: palette.foreground, fontSize: 11),
                  ),
                ),
              ],
            ),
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
                  tooltip: widget.clearResetsToAuto
                      ? 'Reset to Auto-Shader'
                      : 'Workspace Default (Clear Tab Shader)',
                  palette: palette,
                  onTap: () => Navigator.of(context).pop(widget.clearValue),
                ),
                _ShaderMenuChip(
                  chipKey: const ValueKey('tab-menu-shader-none'),
                  label: 'None (Off)',
                  icon: Icons.block,
                  selected: widget.source == .pinnedNone,
                  tooltip: 'Disable shaders on this tab',
                  palette: palette,
                  onTap: () => Navigator.of(context).pop(widget.noneValue),
                ),
                for (final preset in visiblePresets)
                  _ShaderMenuChip(
                    chipKey: ValueKey(
                      'tab-menu-shader-preset-${preset.wireName}',
                    ),
                    label: preset.wireName,
                    selected: widget.activeShaderEntries.contains(
                      preset.wireName,
                    ),
                    tooltip: 'Pin ${preset.wireName} to this tab',
                    palette: palette,
                    onTap: () =>
                        Navigator.of(context)
                            .pop(widget.onSelectEntry(preset.wireName)),
                  ),
                for (final custom in visibleCustom)
                  _ShaderMenuChip(
                    chipKey: ValueKey('tab-menu-shader-custom-$custom'),
                    label: p.basename(custom),
                    selected: widget.activeShaderEntries.contains(custom),
                    tooltip: custom,
                    palette: palette,
                    onTap: () =>
                        Navigator.of(context).pop(widget.onSelectEntry(custom)),
                  ),
                if (widget.moreValue case final more?)
                  _ShaderMenuChip(
                    chipKey: const ValueKey('tab-menu-shader-more'),
                    label: 'More…',
                    icon: Icons.tune,
                    selected: false,
                    tooltip: 'Pin custom shader chain or opacity…',
                    palette: palette,
                    onTap: () => Navigator.of(context).pop(more),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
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
            constraints: const BoxConstraints(maxWidth: 112),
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
