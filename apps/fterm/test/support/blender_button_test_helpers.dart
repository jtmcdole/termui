import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Asserts that no legacy Material button widgets exist under [scope].
void expectNoMaterialButtons(Finder scope, {String? context}) {
  final prefix = context == null ? '' : '$context ';
  for (final (type, label) in const [
    (FilledButton, 'FilledButton'),
    (OutlinedButton, 'OutlinedButton'),
    (TextButton, 'TextButton'),
    (ElevatedButton, 'ElevatedButton'),
    (IconButton, 'IconButton'),
  ]) {
    expect(
      find.descendant(of: scope, matching: find.byType(type)),
      findsNothing,
      reason: '${prefix}must not render $label',
    );
  }
}
