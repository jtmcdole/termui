import 'package:termui/termui.dart';
import 'package:test/test.dart';

import '../../helpers/buffer_helpers.dart';

List<String> _renderTextRows(
  Text widget, {
  required int maxWidth,
  required int maxHeight,
}) {
  final element = widget.createElement()..mount(null);
  element.layout(BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight));
  final buffer = Buffer.blank(maxWidth, maxHeight);
  element.paint(buffer, Offset.zero);
  return [
    for (var y = 0; y < maxHeight; y++)
      bufferRowText(buffer, y, trimRight: true),
  ];
}

void main() {
  group('Issue #442 - Text oversized-word wrapping order', () {
    test('wraps oversized word after leading word in sequential order', () {
      const widget = Text('hi abcdefgh', wrap: true);

      final rows = _renderTextRows(widget, maxWidth: 4, maxHeight: 4);

      expect(rows.sublist(0, 3), equals(['hi', 'abcd', 'efgh']));
      expect(rows[3], isEmpty);
    });

    test(
      'wraps multi-chunk oversized word followed by trailing word in order',
      () {
        const widget = Text('hi abcdefghijkl ok', wrap: true);

        final rows = _renderTextRows(widget, maxWidth: 4, maxHeight: 6);

        expect(
          rows.sublist(0, 5),
          equals(['hi', 'abcd', 'efgh', 'ijkl', 'ok']),
        );
      },
    );

    test('wraps oversized word after multi-word line and repeated spaces', () {
      const widget = Text('a b  abcdefgh', wrap: true);

      final rows = _renderTextRows(widget, maxWidth: 4, maxHeight: 4);

      expect(rows.sublist(0, 3), equals(['a b', 'abcd', 'efgh']));
    });

    test('wraps wide-character oversized word after leading word in order', () {
      const widget = Text('hi 漢字猫', wrap: true);

      final rows = _renderTextRows(widget, maxWidth: 3, maxHeight: 5);

      expect(rows.sublist(0, 4), equals(['hi', '漢', '字', '猫']));
    });

    test(
      'wraps oversized words across multiple paragraphs including blank lines',
      () {
        const widget = Text('hi abcdefgh\n\nok 12345678', wrap: true);

        final rows = _renderTextRows(widget, maxWidth: 4, maxHeight: 7);

        expect(rows, equals(['hi', 'abcd', 'efgh', '', 'ok', '1234', '5678']));
      },
    );

    test('handles maxWidth 0 and maxWidth 1 with 2-cell wide graphemes', () {
      const wideAfterLead = Text('a 漢字', wrap: true);

      expect(wideAfterLead.getIntrinsicHeight(0), equals(0));
      expect(wideAfterLead.getIntrinsicHeight(1), equals(3));
    });
  });
}
