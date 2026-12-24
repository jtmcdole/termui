import 'package:material_ui/material_ui.dart';

import '../../fterm_overlays.dart';

/// Compact surface-tinted box displaying multi-line transfer summary metrics.
final class TransferSummaryBox extends StatelessWidget {
  /// Key attached to the outer container for widget testing.
  final Key summaryKey;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Summary lines displayed vertically.
  final List<String> lines;

  /// Creates a [TransferSummaryBox].
  const TransferSummaryBox({
    super.key,
    required this.summaryKey,
    required this.palette,
    required this.lines,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: summaryKey,
    padding: const .all(10),
    decoration: BoxDecoration(
      color: palette.surfaceAlt,
      borderRadius: .circular(6),
      border: .all(color: palette.border),
    ),
    child: Column(
      crossAxisAlignment: .start,
      children: [
        for (final line in lines)
          Padding(
            padding: const .symmetric(vertical: 1.5),
            child: Text(
              line,
              style: TextStyle(color: palette.foreground, fontSize: 11.5),
            ),
          ),
      ],
    ),
  );
}

/// Tinted inline alert banner for transfer warnings, errors, and notices.
final class TransferNoticeBanner extends StatelessWidget {
  /// Key attached to the outer container for widget testing.
  final Key bannerKey;

  /// Accent color for icon, border, and message text.
  final Color color;

  /// Leading icon.
  final IconData icon;

  /// Human-readable banner message.
  final String message;

  /// Creates a [TransferNoticeBanner].
  const TransferNoticeBanner({
    super.key,
    required this.bannerKey,
    required this.color,
    required this.icon,
    required this.message,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: bannerKey,
    padding: const .all(8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: .circular(6),
      border: .all(color: color.withValues(alpha: 0.5)),
    ),
    child: Row(
      crossAxisAlignment: .start,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(message, style: TextStyle(color: color, fontSize: 11.5)),
        ),
      ],
    ),
  );
}

/// Selectable chip used for file tabs and per-item conflict resolutions.
final class TransferChoiceChip extends StatelessWidget {
  /// Key attached to the interactive chip.
  final Key chipKey;

  /// Visible chip text.
  final String label;

  /// Whether this chip is currently selected.
  final bool selected;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Callback invoked when the chip is tapped.
  final VoidCallback onTap;

  /// Creates a [TransferChoiceChip].
  const TransferChoiceChip({
    super.key,
    required this.chipKey,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    key: chipKey,
    onTap: onTap,
    borderRadius: .circular(4),
    child: Container(
      padding: const .symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: selected
            ? palette.accent.withValues(alpha: 0.22)
            : palette.surface,
        borderRadius: .circular(4),
        border: .all(color: selected ? palette.accent : palette.border),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: selected ? palette.accent : palette.foreground,
          fontSize: 11,
          fontWeight: selected ? .w600 : .w400,
        ),
      ),
    ),
  );
}
