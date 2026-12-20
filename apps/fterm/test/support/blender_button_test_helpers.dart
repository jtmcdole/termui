import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Asserts that no legacy Material button, chip, or checkbox widgets exist
/// under [scope].
void expectNoMaterialControls(Finder scope, {String? context}) {
  final prefix = context == null ? '' : '$context ';
  for (final (type, label) in const [
    (FilledButton, 'FilledButton'),
    (OutlinedButton, 'OutlinedButton'),
    (TextButton, 'TextButton'),
    (ElevatedButton, 'ElevatedButton'),
    (IconButton, 'IconButton'),
    (ChoiceChip, 'ChoiceChip'),
    (FilterChip, 'FilterChip'),
    (ActionChip, 'ActionChip'),
    (InputChip, 'InputChip'),
    (Chip, 'Chip'),
    (RawChip, 'RawChip'),
    (Checkbox, 'Checkbox'),
    (CheckboxListTile, 'CheckboxListTile'),
  ]) {
    expect(
      find.descendant(of: scope, matching: find.byType(type)),
      findsNothing,
      reason: '${prefix}must not render $label',
    );
  }
  expect(
    find.descendant(
      of: scope,
      matching: find.byWidgetPredicate((w) => w is SegmentedButton),
    ),
    findsNothing,
    reason: '${prefix}must not render SegmentedButton',
  );
}
