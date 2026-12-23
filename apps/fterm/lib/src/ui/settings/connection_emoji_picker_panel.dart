import 'package:material_ui/material_ui.dart';

import '../fterm_overlays.dart';
import 'connection_emoji_catalog.dart';
import 'settings_primitives.dart';

/// Inline Blender-styled searchable emoji picker panel for selecting a single
/// connection tab emoji from [ConnectionEmojiCatalog].
final class ConnectionEmojiPickerPanel extends StatefulWidget {
  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Currently selected single-grapheme emoji, or `null` if none is set.
  final String? activeEmoji;

  /// Whether parent save/connect work is in progress (disables interaction).
  final bool busy;

  /// Platform-specific hint pointing users to their OS emoji picker.
  final String osShortcutHint;

  /// Called when the user selects an emoji from the grid.
  final ValueChanged<String> onSelect;

  /// Called when the user clears the current emoji selection.
  final VoidCallback onClear;

  /// Called when the user closes the inline picker panel.
  final VoidCallback onClose;

  /// Creates the inline emoji picker panel.
  const ConnectionEmojiPickerPanel({
    super.key,
    required this.palette,
    required this.activeEmoji,
    required this.busy,
    required this.osShortcutHint,
    required this.onSelect,
    required this.onClear,
    required this.onClose,
  });

  @override
  State<ConnectionEmojiPickerPanel> createState() =>
      _ConnectionEmojiPickerPanelState();
}

final class _ConnectionEmojiPickerPanelState
    extends State<ConnectionEmojiPickerPanel> {
  final TextEditingController _searchCtrl = TextEditingController();
  ConnectionEmojiCategory? _selectedCategory;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final query = _searchCtrl.text;
    final matches = ConnectionEmojiCatalog.search(
      query: query,
      category: _selectedCategory,
    );
    return Container(
      key: const ValueKey('connections-emoji-picker-panel'),
      padding: const .all(8),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: .circular(5),
        border: .all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: .stretch,
        mainAxisSize: .min,
        children: [
          _buildSearchRow(p, query),
          const SizedBox(height: 6),
          _buildCategoryStrip(p),
          const SizedBox(height: 6),
          _buildEmojiGrid(p, matches),
          const SizedBox(height: 6),
          _buildFooter(p),
        ],
      ),
    );
  }

  Widget _buildSearchRow(FtermOverlayPalette p, String query) => Row(
    children: [
      Expanded(
        child: TextField(
          key: const ValueKey('connections-emoji-search-field'),
          controller: _searchCtrl,
          enabled: !widget.busy,
          onChanged: (_) => setState(() {}),
          style: TextStyle(color: p.foreground, fontSize: 11.5),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Search (whale, lock, rocket, linux...)',
            hintStyle: TextStyle(
              color: p.muted.withValues(alpha: 0.65),
              fontSize: 11,
            ),
            prefixIcon: Icon(Icons.search, size: 14, color: p.muted),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 26,
              minHeight: 24,
            ),
            filled: true,
            fillColor: p.surface,
            contentPadding: const .symmetric(horizontal: 6, vertical: 6),
            border: OutlineInputBorder(
              borderRadius: .circular(4),
              borderSide: BorderSide(color: p.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: .circular(4),
              borderSide: BorderSide(color: p.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: .circular(4),
              borderSide: BorderSide(color: p.accent),
            ),
          ),
        ),
      ),
      if (query.isNotEmpty) ...[
        const SizedBox(width: 4),
        BlenderIconButton(
          buttonKey: const ValueKey('connections-emoji-search-clear'),
          icon: Icons.close,
          tooltip: 'Clear emoji search',
          size: 24,
          iconSize: 13,
          variant: .ghost,
          palette: p,
          onPressed: () {
            _searchCtrl.clear();
            setState(() {});
          },
        ),
      ],
    ],
  );

  Widget _buildCategoryStrip(FtermOverlayPalette p) => Wrap(
    spacing: 4,
    runSpacing: 4,
    children: [
      _buildCategoryChip(
        key: const ValueKey('connections-emoji-cat-all'),
        label: 'All',
        selected: _selectedCategory == null,
        palette: p,
        onTap: () => setState(() => _selectedCategory = null),
      ),
      for (final category in ConnectionEmojiCategory.values)
        _buildCategoryChip(
          key: ValueKey('connections-emoji-cat-${category.name}'),
          label: category.label,
          selected: _selectedCategory == category,
          palette: p,
          onTap: () => setState(() => _selectedCategory = category),
        ),
    ],
  );

  Widget _buildCategoryChip({
    required Key key,
    required String label,
    required bool selected,
    required FtermOverlayPalette palette,
    required VoidCallback onTap,
  }) => Material(
    color: selected ? palette.accent.withValues(alpha: 0.22) : palette.surface,
    shape: RoundedRectangleBorder(
      borderRadius: .circular(4),
      side: BorderSide(color: selected ? palette.accent : palette.border),
    ),
    clipBehavior: .antiAlias,
    child: InkWell(
      key: key,
      onTap: widget.busy ? null : onTap,
      child: Padding(
        padding: const .symmetric(horizontal: 7, vertical: 3),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? palette.foreground : palette.muted,
            fontSize: 10.5,
            fontWeight: selected ? .w600 : .w500,
          ),
        ),
      ),
    ),
  );

  Widget _buildEmojiGrid(
    FtermOverlayPalette p,
    List<ConnectionEmojiEntry> matches,
  ) {
    if (matches.isEmpty) {
      return SizedBox(
        height: 52,
        child: Center(
          child: Text(
            'No matching emojis — ${widget.osShortcutHint}',
            style: TextStyle(color: p.muted, fontSize: 11),
            textAlign: .center,
          ),
        ),
      );
    }
    return SizedBox(
      height: 156,
      child: GridView.builder(
        key: const ValueKey('connections-emoji-grid'),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 34,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          childAspectRatio: 1.05,
        ),
        itemCount: matches.length,
        itemBuilder: (_, index) {
          final entry = matches[index];
          final selected = widget.activeEmoji == entry.emoji;
          return Tooltip(
            message: entry.name,
            child: Material(
              color: selected ? p.accent.withValues(alpha: 0.22) : p.surface,
              shape: RoundedRectangleBorder(
                borderRadius: .circular(4),
                side: BorderSide(color: selected ? p.accent : p.border),
              ),
              clipBehavior: .antiAlias,
              child: InkWell(
                key: ValueKey('connections-emoji-option-${entry.emoji}'),
                onTap: widget.busy ? null : () => widget.onSelect(entry.emoji),
                child: Center(
                  child: Text(
                    entry.emoji,
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFooter(FtermOverlayPalette p) => Wrap(
    spacing: 8,
    runSpacing: 4,
    alignment: .spaceBetween,
    crossAxisAlignment: .center,
    children: [
      Text(
        widget.osShortcutHint,
        key: const ValueKey('connections-emoji-os-hint'),
        style: TextStyle(color: p.muted, fontSize: 10.5),
      ),
      Row(
        mainAxisSize: .min,
        children: [
          if (widget.activeEmoji != null)
            BlenderButton(
              buttonKey: const ValueKey('connections-emoji-clear'),
              label: 'Clear',
              variant: .ghost,
              palette: p,
              onPressed: widget.busy ? null : widget.onClear,
            ),
          BlenderButton(
            buttonKey: const ValueKey('connections-emoji-close'),
            label: 'Close',
            variant: .ghost,
            palette: p,
            onPressed: widget.onClose,
          ),
        ],
      ),
    ],
  );
}
