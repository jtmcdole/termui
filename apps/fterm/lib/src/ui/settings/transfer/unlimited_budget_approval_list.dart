import 'package:material_ui/material_ui.dart';

import '../../../portability/portability_models.dart';
import '../../fterm_overlays.dart';
import '../settings_primitives.dart';

/// Standalone approval checklist for imported shaders requesting an unlimited
/// GPU frame-budget (relaxing the slow-frame watchdog).
final class UnlimitedBudgetApprovalList extends StatelessWidget {
  /// Shaders requesting unlimited GPU frame budgets in the staged bundle.
  final List<UnlimitedBudgetApproval> approvals;

  /// Currently approved shader names.
  final Set<String> approvedShaders;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Invoked when the user toggles approval for a shader.
  final void Function(String shaderName, bool approved) onChanged;

  /// Creates an [UnlimitedBudgetApprovalList].
  const UnlimitedBudgetApprovalList({
    super.key,
    required this.approvals,
    required this.approvedShaders,
    required this.palette,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('import-unlimited-budgets'),
    padding: const .all(10),
    decoration: BoxDecoration(
      color: palette.warning.withValues(alpha: 0.08),
      borderRadius: .circular(6),
      border: .all(color: palette.warning.withValues(alpha: 0.45)),
    ),
    child: Column(
      crossAxisAlignment: .stretch,
      children: [
        Text(
          'Unlimited GPU Frame-Budget Approvals',
          style: TextStyle(
            color: palette.warning,
            fontSize: 12,
            fontWeight: .w600,
          ),
        ),
        for (final item in approvals)
          BlenderCheckboxRow(
            label: item.shaderName,
            caption: 'Allow relaxing slow-frame watchdog (${item.source})',
            value: approvedShaders.contains(item.shaderName),
            controlKey: ValueKey('approve-unlimited-${item.shaderName}'),
            palette: palette,
            onChanged: (v) => onChanged(item.shaderName, v),
          ),
      ],
    ),
  );
}
