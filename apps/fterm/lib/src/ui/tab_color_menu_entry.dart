import 'package:material_ui/material_ui.dart';

import '../workspace/tab_color_palette.dart';
import 'fterm_overlays.dart';
import 'settings/blender_color_picker.dart';
import 'settings/settings_primitives.dart';

/// Custom [PopupMenuEntry] rendering a compact color swatch palette grid and a
/// Clear-color swatch inside a tab's right-click context menu, styled to match
/// the Settings action menu.
final class TabColorSwatchMenuEntry<T> extends PopupMenuEntry<T> {
  /// Ordered palette entries to display as clickable swatches.
  final List<TabColorEntry> entries;

  /// Active overlay palette for consistent border and typography styling.
  final FtermOverlayPalette palette;

  /// Active color group name currently assigned to the clicked tab, if any.
  final String? activeColorName;

  /// Active resolved ARGB color of the clicked tab, if any.
  final int? activeColorArgb;

  /// Whether the clicked tab's active color currently comes from an auto-color
  /// rule rather than a manual pin.
  final bool isAutoColored;

  /// Whether clicking Clear removes a manual color pin so a matching auto-color
  /// rule can take over.
  final bool clearResetsToAuto;

  /// Builds the menu result emitted when the user clicks a palette entry.
  final T Function(TabColorEntry entry) onSelectEntry;

  /// Menu result emitted when the user clicks the Clear-color swatch.
  final T clearValue;

  /// Creates a [TabColorSwatchMenuEntry].
  const TabColorSwatchMenuEntry({
    super.key,
    required this.entries,
    required this.palette,
    required this.activeColorName,
    required this.activeColorArgb,
    this.isAutoColored = false,
    this.clearResetsToAuto = false,
    required this.onSelectEntry,
    required this.clearValue,
  });

  @override
  double get height => 68.0;

  @override
  bool represents(T? value) => false;

  @override
  State<TabColorSwatchMenuEntry<T>> createState() =>
      _TabColorSwatchMenuEntryState<T>();
}

final class _TabColorSwatchMenuEntryState<T>
    extends State<TabColorSwatchMenuEntry<T>> {
  bool _isSelected(TabColorEntry entry) {
    if (widget.activeColorName case final activeName?) {
      return activeName.toLowerCase() == entry.name.toLowerCase();
    }
    return widget.activeColorArgb != null &&
        widget.activeColorArgb == entry.argb;
  }

  String? get _activeStatusLabel {
    if (widget.activeColorName case final activeName?) {
      return widget.isAutoColored ? '$activeName (Auto)' : activeName;
    }
    if (widget.isAutoColored && widget.activeColorArgb != null) {
      return 'Auto';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final statusLabel = _activeStatusLabel;
    return Padding(
      padding: const .fromLTRB(12, 6, 12, 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 206),
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            Row(
              mainAxisAlignment: .spaceBetween,
              children: [
                Text(
                  'Tab Color',
                  style: TextStyle(
                    color: p.muted,
                    fontSize: 11,
                    fontWeight: .w600,
                  ),
                ),
                if (statusLabel != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      statusLabel,
                      key: const ValueKey('tab-menu-color-status'),
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: TextStyle(color: p.foreground, fontSize: 11),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _ClearSwatchButton<T>(
                  selected: widget.activeColorArgb == null,
                  tooltip: widget.clearResetsToAuto
                      ? 'Reset to Auto-Color'
                      : 'Default (Clear Tab Color)',
                  borderColor: p.border,
                  iconColor: p.foreground.withValues(alpha: 0.8),
                  onTap: () => Navigator.of(context).pop(widget.clearValue),
                ),
                for (final entry in widget.entries)
                  _PaletteSwatchButton(
                    entry: entry,
                    selected: _isSelected(entry),
                    borderColor: p.border,
                    onTap: () =>
                        Navigator.of(context).pop(widget.onSelectEntry(entry)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

final class _ClearSwatchButton<T> extends StatelessWidget {
  final bool selected;
  final String tooltip;
  final Color borderColor;
  final Color iconColor;
  final VoidCallback onTap;

  const _ClearSwatchButton({
    required this.selected,
    required this.tooltip,
    required this.borderColor,
    required this.iconColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      key: const ValueKey('tab-menu-color-clear'),
      borderRadius: .circular(11),
      onTap: onTap,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          shape: .circle,
          border: .all(
            color: selected ? iconColor : borderColor,
            width: selected ? 1.8 : 1.0,
          ),
        ),
        child: Icon(Icons.format_color_reset, size: 13, color: iconColor),
      ),
    ),
  );
}

final class _PaletteSwatchButton extends StatelessWidget {
  final TabColorEntry entry;
  final bool selected;
  final Color borderColor;
  final VoidCallback onTap;

  const _PaletteSwatchButton({
    required this.entry,
    required this.selected,
    required this.borderColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final checkColor = settingsContrastingOnColor(Color(entry.argb));
    return Tooltip(
      message: '${entry.name} (${entry.hex})',
      child: InkWell(
        key: ValueKey('tab-menu-color-${entry.name}'),
        borderRadius: .circular(11),
        onTap: onTap,
        child: ColorSwatchPreview(
          color: Color(entry.argb),
          borderColor: selected ? checkColor : borderColor,
          size: 22,
          borderRadius: 11,
          child: selected
              ? Center(child: Icon(Icons.check, size: 13, color: checkColor))
              : null,
        ),
      ),
    );
  }
}
