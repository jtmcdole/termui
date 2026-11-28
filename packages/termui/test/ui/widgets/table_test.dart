import 'package:termui/termui.dart';
import 'package:test/test.dart';

void main() {
  group('Table Tests', () {
    test('Table handles wide characters and CJK without layout shifting', () {
      final table = Table(
        headers: const ['Col1', 'Col2'],
        columnWidths: const [10, 5],
        rows: const [
          ['📁 folder', 'next'],
          ['📁 folder exceeds width', 'val'],
        ],
      );

      final element = table.createElement();
      element.mount(null);
      element.layout(const BoxConstraints.tightFor(width: 20, height: 4));

      final buffer = Buffer(20, 4);
      element.paint(buffer, Offset.zero);

      // Row 1 (first item, y == 2):
      // Col 1 has width 10, followed by a 1-space separator.
      // So 'next' in Col 2 should start exactly at x = 11.
      expect(buffer.getCharacter(0, 2), equals('📁'));
      expect(buffer.getCharacter(1, 2), equals('')); // Wide character marker
      expect(buffer.getCharacter(2, 2), equals(' '));
      expect(buffer.getCharacter(3, 2), equals('f'));
      expect(buffer.getCharacter(11, 2), equals('n'));
      expect(buffer.getCharacter(12, 2), equals('e'));

      // Row 2 (second item, y == 3):
      // Col 1 has width 10. The cell text is '📁 folder exceeds width'.
      // With visual truncation:
      // '📁' (2) + ' ' (1) + 'f' (1) + 'o' (1) + 'l' (1) + 'd' (1) + 'e' (1) + 'r' (1) + ' ' (1) = 10 visual width.
      // So it should truncate to '📁 folder ' (excluding 'exceeds width').
      // Let's verify buffer characters for Col 1 in row 2 (y == 3):
      expect(buffer.getCharacter(0, 3), equals('📁'));
      expect(buffer.getCharacter(1, 3), equals(''));
      expect(buffer.getCharacter(2, 3), equals(' '));
      expect(buffer.getCharacter(3, 3), equals('f'));
      expect(buffer.getCharacter(4, 3), equals('o'));
      expect(buffer.getCharacter(5, 3), equals('l'));
      expect(buffer.getCharacter(6, 3), equals('d'));
      expect(buffer.getCharacter(7, 3), equals('e'));
      expect(buffer.getCharacter(8, 3), equals('r'));
      expect(buffer.getCharacter(9, 3), equals(' '));
      expect(buffer.getCharacter(10, 3), equals(' ')); // Separator space
      expect(buffer.getCharacter(11, 3), equals('v')); // Start of Col 2
    });

    test(
      'Table does not overflow right edge into sibling cells when columns exceed width',
      () {
        const tableWidth = 10;
        const totalWidth = 20;
        const height = 4;

        final buffer = Buffer.blank(totalWidth, height);
        // Pre-fill sibling area (x = 10..19) with sentinel 'X'.
        for (var y = 0; y < height; y++) {
          buffer.writeString(
            tableWidth,
            y,
            'X' * (totalWidth - tableWidth),
            Style.empty,
          );
        }

        final table = Table(
          headers: const ['Col1', 'Col2', 'Col3'],
          columnWidths: const [6, 6, 6],
          rows: [
            const ['123456', 'ABCDEF', 'UVWXYZ'],
            ['row2__', Text('WIDGET'), Text('HIDDEN')],
          ],
          selectedRowIndex: 0,
        );

        final element = table.createElement();
        element.mount(null);
        element.layout(
          const BoxConstraints.tightFor(width: tableWidth, height: height),
        );
        element.paint(buffer, Offset.zero);

        // Plain-text row (y == 2) should clip Col2 at width 10: '123456 ABC'.
        expect(buffer.getCharacter(7, 2), equals('A'));
        expect(buffer.getCharacter(8, 2), equals('B'));
        expect(buffer.getCharacter(9, 2), equals('C'));

        // Sibling cells (x = 10..19) must remain untouched across all rows.
        for (var y = 0; y < height; y++) {
          for (var x = tableWidth; x < totalWidth; x++) {
            expect(
              buffer.getCharacter(x, y),
              equals('X'),
              reason: 'Table overflowed into sibling cell ($x, $y)',
            );
          }
        }
      },
    );

    test(
      'Selected row fills continuously without a 1-cell unstyled gap at totalContentWidth',
      () {
        // totalContentWidth = 3 + 1 + 6 = 10 < width (15).
        final table = Table(
          headers: const ['ID', 'Name'],
          columnWidths: const [3, 6],
          rows: const [
            ['1', 'Alice'],
            ['2', 'Bob'],
          ],
          selectedRowIndex: 1,
          selectedRowStyle: const Style(modifiers: Modifier.reverse),
        );

        final element = table.createElement();
        element.mount(null);
        element.layout(const BoxConstraints.tightFor(width: 15, height: 4));

        final buffer = Buffer.blank(15, 4);
        element.paint(buffer, Offset.zero);

        // Selected row is at y == 3; every cell 0..14 must carry Modifier.reverse,
        // including x == 10 (offset.dx + totalContentWidth).
        for (var x = 0; x < 15; x++) {
          expect(
            buffer.getModifiers(x, 3),
            equals(Modifier.reverse),
            reason: 'Selected row has unstyled gap at x=$x',
          );
        }

        // Boundary case: totalContentWidth (10) == width - 1 (width = 11).
        element.layout(const BoxConstraints.tightFor(width: 11, height: 4));
        final tightBuffer = Buffer.blank(11, 4);
        element.paint(tightBuffer, Offset.zero);
        expect(
          tightBuffer.getModifiers(10, 3),
          equals(Modifier.reverse),
          reason:
              'Selected row skipped trailing cell when width == totalContentWidth + 1',
        );
      },
    );

    test(
      'Plain-text table cells do not register per-cell Viewports in selectableRegions',
      () {
        final table = Table(
          headers: const ['C1', 'C2', 'C3', 'C4', 'C5'],
          columnWidths: const [8, 8, 8, 8, 8],
          rows: [
            for (var r = 0; r < 10; r++)
              ['r${r}c1', 'r${r}c2', 'r${r}c3', 'r${r}c4', 'r${r}c5'],
          ],
          selectedRowIndex: 0,
        );

        final element = table.createElement();
        element.mount(null);
        element.layout(const BoxConstraints.tightFor(width: 60, height: 12));

        final buffer = Buffer.blank(60, 12);
        element.paint(buffer, Offset.zero);

        // Plain-text cells should be written directly without per-cell Viewport
        // allocation, so selectableRegions remains empty instead of registering
        // 50 (rows * cols) regions and selection is no longer clamped per cell.
        expect(buffer.selectableRegions, isEmpty);
        expect(
          TerminalSelectionController.resolveRegionForCell(buffer, 1, 2),
          isNull,
        );
      },
    );

    test(
      'Plain-text cells sanitize newlines and carriage returns to stay on one row',
      () {
        final table = Table(
          headers: const ['A\nB', 'C\r\nD'],
          columnWidths: const [8, 8],
          rows: const [
            ['top\nbleed', 'win\r\nrow'],
            ['row2', 'safe\rcell'],
          ],
          selectedRowIndex: 0,
        );

        final element = table.createElement();
        element.mount(null);
        element.layout(const BoxConstraints.tightFor(width: 17, height: 4));

        final buffer = Buffer.blank(17, 4);
        element.paint(buffer, Offset.zero);

        // Header should stay on row 0 without overwriting the divider on row 1.
        expect(buffer.getCharacter(0, 0), equals('A'));
        expect(buffer.getCharacter(1, 0), equals(' '));
        expect(buffer.getCharacter(2, 0), equals('B'));
        expect(buffer.getCharacter(0, 1), equals('─'));

        // Row 0 (y == 2) should sanitize '\n' and '\r\n' to spaces and not bleed
        // into row 1 (y == 3).
        final row0Text = [
          for (var x = 0; x < 17; x++) buffer.getCharacter(x, 2),
        ].join();
        expect(row0Text, equals('top blee win row '));

        final row1Text = [
          for (var x = 0; x < 17; x++) buffer.getCharacter(x, 3),
        ].join();
        expect(row1Text, equals('row2     safe cel'));

        // All cells on selected row 0 remain styled.
        for (var x = 0; x < 17; x++) {
          expect(buffer.getModifiers(x, 2), equals(Modifier.reverse));
        }
      },
    );

    test(
      'Widget cells register clipped Viewports only for visible columns and honor non-zero offset',
      () {
        const offset = Offset(3, 1);
        const tableWidth = 10;
        const height = 4;

        final buffer = Buffer.blank(20, 6);
        for (var y = 0; y < 6; y++) {
          buffer.writeString(0, y, 'X' * 20, Style.empty);
        }

        final table = Table(
          headers: const ['Col1', 'Col2', 'Col3'],
          columnWidths: const [6, 6, 6],
          rows: [
            ['plain1', Text('WIDGET'), Text('HIDDEN')],
            const ['wide__', '📁📁📁', 'AFTER'],
          ],
          selectedRowIndex: 0,
        );

        final element = table.createElement();
        element.mount(null);
        element.layout(
          const BoxConstraints.tightFor(width: tableWidth, height: height),
        );
        element.paint(buffer, offset);

        // Only the visible Widget cell (Col2, clipped to width 3 at x=3+7=10)
        // registers a Viewport; Col3 ('HIDDEN') is beyond width and skipped.
        const expectedWidgetRect = Rect(10, 3, 3, 1);
        expect(buffer.selectableRegions, equals([expectedWidgetRect]));
        expect(
          TerminalSelectionController.resolveRegionForCell(buffer, 10, 3),
          equals(SelectionRegion.fromRect(expectedWidgetRect)),
        );
        expect(
          TerminalSelectionController.resolveRegionForCell(buffer, 4, 3),
          isNull,
        );

        // Clipped Widget cell renders 'WID' inside [10..12] on y == 3.
        expect(buffer.getCharacter(10, 3), equals('W'));
        expect(buffer.getCharacter(11, 3), equals('I'));
        expect(buffer.getCharacter(12, 3), equals('D'));

        // Wide character row (y == 4) fits one wide emoji (2 cells) + 1 space
        // in visibleWidth == 3 without overflowing into x == 13.
        expect(buffer.getCharacter(10, 4), equals('📁'));
        expect(buffer.getCharacter(11, 4), equals(''));
        expect(buffer.getCharacter(12, 4), equals(' '));

        // Left and right sibling areas outside offset..offset+tableWidth untouched.
        for (var y = offset.dy; y < offset.dy + height; y++) {
          expect(buffer.getCharacter(offset.dx - 1, y), equals('X'));
          expect(buffer.getCharacter(offset.dx + tableWidth, y), equals('X'));
        }
      },
    );
  });
}
