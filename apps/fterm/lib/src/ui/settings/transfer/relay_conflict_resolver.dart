import 'package:material_ui/material_ui.dart';

import '../../../portability/portability_models.dart';
import '../../fterm_overlays.dart';
import 'transfer_ui_primitives.dart';

/// Standalone panel listing conflicting relay profiles and letting the user
/// choose Keep Local, Replace, or Keep Both (Copy) per profile.
final class RelayConflictResolver extends StatelessWidget {
  /// Conflicting relay profiles detected during import staging.
  final List<RelayProfileConflict> conflicts;

  /// Current user resolution per relay profile ID.
  final Map<String, RelayConflictResolution> resolutions;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Invoked when the user picks a resolution for a relay profile.
  final void Function(String profileId, RelayConflictResolution resolution)
  onResolutionChanged;

  /// Creates a [RelayConflictResolver].
  const RelayConflictResolver({
    super.key,
    required this.conflicts,
    required this.resolutions,
    required this.palette,
    required this.onResolutionChanged,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('import-relay-conflicts'),
    padding: const .all(10),
    decoration: BoxDecoration(
      color: palette.danger.withValues(alpha: 0.08),
      borderRadius: .circular(6),
      border: .all(color: palette.danger.withValues(alpha: 0.45)),
    ),
    child: Column(
      crossAxisAlignment: .stretch,
      children: [
        Text(
          'Conflicting Relay Connections (${conflicts.length})',
          style: TextStyle(
            color: palette.danger,
            fontSize: 12,
            fontWeight: .w600,
          ),
        ),
        const SizedBox(height: 6),
        for (final conflict in conflicts)
          _RelayConflictRow(
            conflict: conflict,
            selected:
                resolutions[conflict.profileId] ?? conflict.defaultResolution,
            palette: palette,
            onChanged: (next) => onResolutionChanged(conflict.profileId, next),
          ),
      ],
    ),
  );
}

final class _RelayConflictRow extends StatelessWidget {
  final RelayProfileConflict conflict;
  final RelayConflictResolution selected;
  final FtermOverlayPalette palette;
  final ValueChanged<RelayConflictResolution> onChanged;

  const _RelayConflictRow({
    required this.conflict,
    required this.selected,
    required this.palette,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const .only(bottom: 8),
    child: Column(
      crossAxisAlignment: .start,
      children: [
        Text(
          '${conflict.profileId}: ${conflict.localServerUrl} -> '
          '${conflict.incomingServerUrl}',
          style: TextStyle(color: palette.foreground, fontSize: 11.5),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            TransferChoiceChip(
              chipKey: ValueKey('relay-conflict-${conflict.profileId}-keep'),
              label: 'Keep Local',
              selected: selected == .keepLocal,
              palette: palette,
              onTap: () => onChanged(.keepLocal),
            ),
            TransferChoiceChip(
              chipKey: ValueKey('relay-conflict-${conflict.profileId}-replace'),
              label: 'Replace',
              selected: selected == .replace,
              palette: palette,
              onTap: () => onChanged(.replace),
            ),
            TransferChoiceChip(
              chipKey: ValueKey('relay-conflict-${conflict.profileId}-copy'),
              label: 'Keep Both (Copy)',
              selected: selected == .keepBoth,
              palette: palette,
              onTap: () => onChanged(.keepBoth),
            ),
          ],
        ),
      ],
    ),
  );
}
