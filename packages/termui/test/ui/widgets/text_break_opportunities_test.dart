import 'package:termui/termui.dart';
import 'package:test/test.dart';

import '../../helpers/buffer_helpers.dart';

(Buffer, List<String>) _paintText(
  Text widget, {
  required int maxWidth,
  required int maxHeight,
}) {
  final element = widget.createElement()..mount(null);
  element.layout(BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight));
  final buffer = Buffer.blank(maxWidth, maxHeight);
  element.paint(buffer, Offset.zero);
  final rows = [
    for (var y = 0; y < maxHeight; y++)
      bufferRowText(buffer, y, trimRight: true),
  ];
  return (buffer, rows);
}

String _copyAll(Buffer buffer) {
  final selection = TerminalSelectionController()
    ..startSelection(0, 0)
    ..updateSelection(buffer.width - 1, buffer.height - 1);
  return selection.extractText(buffer);
}

void main() {
  group('Issue #556 - Zero-width space (U+200B) wrapping in Text', () {
    test('wraps long paths cleanly at U+200B without space or hyphen', () {
      const widget = Text('https://\u200Bexample.com/\u200Bdocs', wrap: true);

      expect(widget.getIntrinsicWidth(1), equals(24));
      expect(widget.getIntrinsicHeight(14), equals(3));

      final (_, rows) = _paintText(widget, maxWidth: 14, maxHeight: 4);
      expect(rows, equals(['https://', 'example.com/', 'docs', '']));
    });

    test('packs U+200B prefix onto current line after a leading word', () {
      const widget = Text('see foo\u200Bbar', wrap: true);

      expect(widget.getIntrinsicHeight(7), equals(2));

      final (_, rows) = _paintText(widget, maxWidth: 7, maxHeight: 3);
      expect(rows, equals(['see foo', 'bar', '']));
    });

    test('greedily packs multiple U+200B segments per line', () {
      const widget = Text('foo\u200Bbar\u200Bbaz', wrap: true);

      expect(widget.getIntrinsicHeight(6), equals(2));

      final (_, rows) = _paintText(widget, maxWidth: 6, maxHeight: 2);
      expect(rows, equals(['foobar', 'baz']));
    });

    test('keeps unbroken U+200B zero-width and handles edge marks', () {
      const unbroken = Text('foo\u200Bbar', wrap: true);
      expect(unbroken.getIntrinsicHeight(10), equals(1));
      final (_, unbrokenRows) = _paintText(
        unbroken,
        maxWidth: 10,
        maxHeight: 1,
      );
      expect(unbrokenRows, equals(['foobar']));

      const edgeMarks = Text('\u200Bfoo\u200B\u200Bbar\u200B', wrap: true);
      expect(edgeMarks.getIntrinsicHeight(3), equals(2));
      final (_, edgeRows) = _paintText(edgeMarks, maxWidth: 3, maxHeight: 2);
      expect(edgeRows, equals(['foo', 'bar']));
    });
  });

  group('Issue #556 - Soft hyphen (U+00AD) wrapping in Text', () {
    test('renders visible hyphen when wrapping at U+00AD', () {
      const widget = Text('super\u00ADcali', wrap: true);

      expect(widget.getIntrinsicWidth(1), equals(9));
      expect(widget.getIntrinsicHeight(6), equals(2));

      final (_, rows) = _paintText(widget, maxWidth: 6, maxHeight: 2);
      expect(rows, equals(['super-', 'cali']));
    });

    test('accounts for 1-cell hyphen width when choosing break point', () {
      const multi = Text('inter\u00ADna\u00ADtional', wrap: true);

      final (_, rowsAt8) = _paintText(multi, maxWidth: 8, maxHeight: 3);
      expect(rowsAt8, equals(['interna-', 'tional', '']));

      final (_, rowsAt7) = _paintText(multi, maxWidth: 7, maxHeight: 3);
      expect(rowsAt7, equals(['inter-', 'na-', 'tional']));

      // "super-" is width 6 > 5, so falls back to hard-chunking without overflow
      // while preserving U+00AD on copy.
      const tight = Text('super\u00ADcali', wrap: true);
      final (tightBuf, rowsAt5) = _paintText(tight, maxWidth: 5, maxHeight: 2);
      expect(rowsAt5, equals(['super', 'cali']));
      expect(_copyAll(tightBuf), equals('super\u00AD\ncali'));

      // Oversized first segment ("super" width 5 > 4) chunks to "supe", then
      // tail "r" breaks cleanly at U+00AD ("r-") before "cali".
      final (_, rowsAt4) = _paintText(tight, maxWidth: 4, maxHeight: 3);
      expect(rowsAt4, equals(['supe', 'r-', 'cali']));

      // Word with break opportunity fits whole on current line after space.
      const inlineFit = Text('hi a\u00ADb', wrap: true);
      final (_, inlineRows) = _paintText(inlineFit, maxWidth: 6, maxHeight: 1);
      expect(inlineRows, equals(['hi ab']));
    });

    test('keeps unbroken U+00AD invisible and avoids dangling hyphens', () {
      const unbroken = Text('super\u00ADcali', wrap: true);
      final (_, unbrokenRows) = _paintText(
        unbroken,
        maxWidth: 10,
        maxHeight: 1,
      );
      expect(unbrokenRows, equals(['supercali']));

      const trailing = Text('foo\u00AD', wrap: true);
      final (_, trailingRows) = _paintText(trailing, maxWidth: 4, maxHeight: 2);
      expect(trailingRows, equals(['foo', '']));

      const leading = Text('\u00ADfoo', wrap: true);
      final (_, leadingRows) = _paintText(leading, maxWidth: 4, maxHeight: 2);
      expect(leadingRows, equals(['foo', '']));
    });

    test('handles wide CJK graphemes and alignment with soft hyphens', () {
      const wide = Text('漢\u00AD字', wrap: true);
      final (_, rowsAt3) = _paintText(wide, maxWidth: 3, maxHeight: 2);
      expect(rowsAt3, equals(['漢-', '字']));

      final (wideBufAt2, rowsAt2) = _paintText(wide, maxWidth: 2, maxHeight: 2);
      expect(rowsAt2, equals(['漢', '字']));
      expect(_copyAll(wideBufAt2), equals('漢\u00AD\n字'));

      const aligned = Text(
        'ab\u00ADcde',
        wrap: true,
        textAlign: TextAlign.right,
      );
      final element = aligned.createElement()..mount(null);
      element.layout(
        const BoxConstraints(minWidth: 4, maxWidth: 4, maxHeight: 2),
      );
      final buf = Buffer.blank(4, 2);
      element.paint(buf, Offset.zero);
      expect(bufferRowText(buf, 0), equals(' ab-'));
      expect(bufferRowText(buf, 1), equals(' cde'));
      expect(buf.isSoftHyphenCell(3, 0), isTrue);
    });
  });

  group('Issue #556 - Copy preservation for U+200B and U+00AD in Buffer', () {
    test(
      'preserves unbroken U+200B and U+00AD on copy without altering rendered cells',
      () {
        const zwspText = Text('foo\u200Bbar', wrap: true);
        final (zwspBuf, zwspRows) = _paintText(
          zwspText,
          maxWidth: 8,
          maxHeight: 1,
        );
        expect(zwspRows, equals(['foobar']));
        expect(_copyAll(zwspBuf), equals('foo\u200Bbar'));

        const shyText = Text('super\u00ADcali', wrap: true);
        final (shyBuf, shyRows) = _paintText(
          shyText,
          maxWidth: 12,
          maxHeight: 1,
        );
        expect(shyRows, equals(['supercali']));
        expect(_copyAll(shyBuf), equals('super\u00ADcali'));
      },
    );

    test('preserves U+200B at wrapped line break when copying', () {
      const widget = Text('foo\u200Bbar', wrap: true);
      final (buf, rows) = _paintText(widget, maxWidth: 4, maxHeight: 2);
      expect(rows, equals(['foo', 'bar']));
      expect(_copyAll(buf), equals('foo\u200B\nbar'));
    });

    test(
      'copies wrapped soft hyphen as U+00AD on regular/line copy and keeps visible hyphen when box copy stays wrapped',
      () {
        const widget = Text('super\u00ADcali', wrap: true);
        final (buf, rows) = _paintText(widget, maxWidth: 6, maxHeight: 2);
        expect(rows, equals(['super-', 'cali']));
        expect(buf.isSoftHyphenCell(5, 0), isTrue);

        // Regular character/stream copy -> U+00AD.
        expect(_copyAll(buf), equals('super\u00AD\ncali'));

        // Line copy -> U+00AD.
        final lineSel = TerminalSelectionController()
          ..startSelection(0, 0, mode: SelectionMode.line)
          ..updateSelection(5, 1);
        expect(lineSel.extractText(buf), equals('super\u00AD\ncali'));

        // Box copy on Buffer stays wrapped with '\n' -> keeps visible '-'.
        final boxSel = TerminalSelectionController()
          ..startSelection(0, 0, mode: SelectionMode.block)
          ..updateSelection(5, 1);
        expect(boxSel.extractText(buf), equals('super-\ncali'));
      },
    );

    test(
      'extractVirtualText replaces soft hyphen with U+00AD on box unwrap and keeps visible hyphen when staying wrapped',
      () {
        final virtualRows = <VirtualLineSlice>[
          (
            isWrapped: false,
            characters: ['s', 'u', 'p', 'e', 'r', '-'],
            uris: null,
          ),
          (
            isWrapped: true,
            characters: ['c', 'a', 'l', 'i', ' ', ' '],
            uris: null,
          ),
        ];
        VirtualLineSlice? lookup(int y) =>
            (y >= 0 && y < virtualRows.length) ? virtualRows[y] : null;
        bool isSoftHyphen(int col, int row) => row == 0 && col == 5;

        // Full-width box select unwraps across isWrapped == true -> U+00AD, no newline.
        final fullBox = TerminalSelectionController()
          ..startSelection(0, 0, mode: SelectionMode.block)
          ..updateSelection(5, 1);
        expect(
          fullBox.extractVirtualText(
            lookup,
            cols: 6,
            isSoftHyphenCell: isSoftHyphen,
          ),
          equals('super\u00ADcali'),
        );

        // Partial-width box select (starts at col 1) stays wrapped -> visible '-'.
        final partialBox = TerminalSelectionController()
          ..startSelection(1, 0, mode: SelectionMode.block)
          ..updateSelection(5, 1);
        expect(
          partialBox.extractVirtualText(
            lookup,
            cols: 6,
            isSoftHyphenCell: isSoftHyphen,
          ),
          equals('uper-\nali'),
        );

        // Regular stream copy across soft-wrapped rows -> U+00AD.
        final streamSel = TerminalSelectionController()
          ..startSelection(0, 0)
          ..updateSelection(5, 1);
        expect(
          streamSel.extractVirtualText(
            lookup,
            cols: 6,
            isSoftHyphenCell: isSoftHyphen,
          ),
          equals('super\u00ADcali'),
        );
      },
    );

    test(
      'preserves marks after wide chars, in Viewport, across resize/copyAux, and clears on overwrite',
      () {
        final parent = Buffer.blank(8, 2);
        final viewport = Viewport(parent, const Rect(1, 0, 6, 2));
        viewport.writeString(0, 0, '漢\u200B字\u00ADx', Style.empty);

        expect(parent.getCharacter(1, 0), equals('漢'));
        expect(parent.getCharacter(3, 0), equals('字'));
        expect(parent.getCharacter(5, 0), equals('x'));
        expect(viewport.getCopySuffix(0, 0), equals('\u200B'));
        expect(viewport.getCopySuffix(2, 0), equals('\u00AD'));

        final sel = TerminalSelectionController()
          ..startSelection(1, 0)
          ..updateSelection(5, 0);
        expect(sel.extractText(parent), equals('漢\u200B字\u00ADx'));

        // Copy aux metadata into another buffer.
        final cloned = Buffer.blank(8, 2);
        cloned.copyCellAuxRangeFrom(parent, 0, 0, 8);
        expect(cloned.getCopySuffix(1, 0), equals('\u200B'));
        expect(cloned.getCopySuffix(3, 0), equals('\u00AD'));

        // Resize preserves overlapping copy metadata.
        parent.resize(10, 3);
        expect(parent.getCopySuffix(1, 0), equals('\u200B'));
        expect(parent.getCopySuffix(3, 0), equals('\u00AD'));

        // Overwriting cell clears stale break mark.
        parent.writeString(1, 0, 'AB', Style.empty);
        expect(parent.getCopySuffix(1, 0), isNull);
        expect(sel.extractText(parent), equals('AB字\u00ADx'));

        // Clearing buffer clears all break marks.
        parent.clear();
        expect(parent.getCopySuffix(3, 0), isNull);
        expect(_copyAll(parent), equals('\n\n'));
      },
    );

    test(
      'preserves copy suffix and soft-hyphen metadata across Viewport, copyCellAuxAt, clearCellAuxRange, copyCellAuxRangeFrom, and resize',
      () {
        final parent = Buffer.blank(6, 2);
        final viewport = Viewport(parent, const Rect(1, 0, 4, 2));

        // Direct set/clear via Viewport and out-of-bounds guards.
        viewport.setCopySuffix(0, 0, '\u200B');
        expect(viewport.getCopySuffix(0, 0), equals('\u200B'));
        viewport.setCopySuffix(0, 0, null);
        expect(viewport.getCopySuffix(0, 0), isNull);
        viewport.setCopySuffix(0, 0, '\u200B');
        viewport.setSoftHyphenCell(1, 0, true);
        expect(viewport.isSoftHyphenCell(1, 0), isTrue);
        viewport.setSoftHyphenCell(1, 0, false);
        expect(viewport.isSoftHyphenCell(1, 0), isFalse);
        viewport.setSoftHyphenCell(1, 0, true);

        // Out-of-bounds Viewport calls are safe no-ops.
        viewport.setCopySuffix(99, 0, '\u200B');
        viewport.setSoftHyphenCell(99, 0, true);
        expect(viewport.getCopySuffix(99, 0), isNull);
        expect(viewport.isSoftHyphenCell(99, 0), isFalse);

        // copyCellAuxAt copies both suffix and soft-hyphen bit, and clears absent entries.
        final target = Buffer.blank(6, 2);
        target.copyCellAuxAt(parent, 0, 1);
        target.copyCellAuxAt(parent, 1, 2);
        expect(target.getCopySuffix(0, 0), equals('\u200B'));
        expect(target.isSoftHyphenCell(1, 0), isTrue);
        target.copyCellAuxAt(parent, 0, 0);
        target.copyCellAuxAt(parent, 1, 0);
        expect(target.getCopySuffix(0, 0), isNull);
        expect(target.isSoftHyphenCell(1, 0), isFalse);

        // copyCellAuxRangeFrom and clearCellAuxRange handle both metadata sets.
        target.copyCellAuxRangeFrom(parent, 0, 0, 6);
        expect(target.getCopySuffix(1, 0), equals('\u200B'));
        expect(target.isSoftHyphenCell(2, 0), isTrue);
        target.clearCellAuxRange(0, 6);
        expect(target.getCopySuffix(1, 0), isNull);
        expect(target.isSoftHyphenCell(2, 0), isFalse);

        // Resize remaps soft-hyphen cells and drops clipped ones.
        parent.resize(8, 3);
        expect(parent.getCopySuffix(1, 0), equals('\u200B'));
        expect(parent.isSoftHyphenCell(2, 0), isTrue);
        parent.resize(0, 0);
        expect(parent.getCopySuffix(1, 0), isNull);
        expect(parent.isSoftHyphenCell(2, 0), isFalse);
      },
    );

    test(
      'handles overlapping self-copy shifts in copyCellAuxRangeFrom without throwing',
      () {
        final buf = Buffer.blank(6, 3);
        buf.setCopySuffix(1, 0, '\u200B');
        buf.setSoftHyphenCell(2, 0, true);
        buf.setCopySuffix(4, 1, '\u00AD');
        buf.setSoftHyphenCell(5, 1, true);

        // Shift rows 0..1 down by 1 row (overlapping range: src 0..12 -> dst 6..18).
        buf.copyCellAuxRangeFrom(buf, 6, 0, 12);
        expect(buf.getCopySuffix(1, 1), equals('\u200B'));
        expect(buf.isSoftHyphenCell(2, 1), isTrue);
        expect(buf.getCopySuffix(4, 2), equals('\u00AD'));
        expect(buf.isSoftHyphenCell(5, 2), isTrue);
        expect(buf.getCopySuffix(4, 1), isNull);
        expect(buf.isSoftHyphenCell(5, 1), isFalse);

        // Shift rows 1..2 back up by 1 row (overlapping range: src 6..18 -> dst 0..12).
        buf.copyCellAuxRangeFrom(buf, 0, 6, 12);
        expect(buf.getCopySuffix(1, 0), equals('\u200B'));
        expect(buf.isSoftHyphenCell(2, 0), isTrue);
        expect(buf.getCopySuffix(4, 1), equals('\u00AD'));
        expect(buf.isSoftHyphenCell(5, 1), isTrue);
        expect(buf.getCopySuffix(1, 1), isNull);
        expect(buf.isSoftHyphenCell(2, 1), isFalse);
      },
    );

    test(
      'propagates copy metadata across Compositor, copyFrom(Viewport), and SingleChildScrollView',
      () {
        final (textBuf, _) = _paintText(
          const Text('super\u00ADcali\nfoo\u200Bbar', wrap: true),
          maxWidth: 6,
          maxHeight: 3,
        );

        // Compositor: opaque layer preserves marks, higher opaque space clears them.
        final composited = Buffer.blank(6, 3);
        Compositor().composite(
          target: composited,
          layers: [LayeredBuffer(buffer: textBuf, x: 0, y: 0, zIndex: 0)],
        );
        expect(_copyAll(composited), equals('super\u00AD\ncali\nfoo\u200Bbar'));

        // Higher layer with opaque background space over (5, 0) clears soft-hyphen bit.
        final cover = Buffer.blank(6, 3);
        cover.setCell(5, 0, ' ', 0, Colors.black.argb, Modifier.none);
        final covered = Buffer.blank(6, 3);
        Compositor().composite(
          target: covered,
          layers: [
            LayeredBuffer(buffer: textBuf, x: 0, y: 0, zIndex: 0),
            LayeredBuffer(buffer: cover, x: 0, y: 0, zIndex: 1),
          ],
        );
        expect(covered.isSoftHyphenCell(5, 0), isFalse);

        // Compositor effect-layer path (_blendOpaqueCell) + translucent glass.
        final effectLayer = Buffer.blank(6, 3)..copyFrom(textBuf);
        effectLayer.addEffect(
          RegisteredEffect(
            const DimmerEffect(scalar: 0.5),
            const Rect(0, 0, 6, 3),
            0,
            0,
          ),
        );
        final glass = Buffer.blank(6, 3);
        glass.fillRect(const Rect(0, 0, 6, 3), char: ' ', bg: 0x80141428);
        final blended = Buffer.blank(6, 3);
        Compositor().composite(
          target: blended,
          layers: [
            LayeredBuffer(buffer: effectLayer, x: 0, y: 0, zIndex: 0),
            LayeredBuffer(buffer: glass, x: 0, y: 0, zIndex: 1),
          ],
        );
        expect(blended.isSoftHyphenCell(5, 0), isTrue);
        expect(blended.getCopySuffix(2, 2), equals('\u200B'));

        // Buffer.copyFrom(Viewport) (_copyFromSlow).
        final vp = Viewport(textBuf, const Rect(0, 0, 6, 3));
        final slowTarget = Buffer.blank(6, 3)..copyFrom(vp);
        expect(slowTarget.isSoftHyphenCell(5, 0), isTrue);
        expect(slowTarget.getCopySuffix(2, 2), equals('\u200B'));

        // SingleChildScrollView preserves copy metadata when blitting virtual buffer.
        final scrollWidget = SingleChildScrollView(
          childLength: 3,
          child: const Text('super\u00ADcali\nfoo\u200Bbar', wrap: true),
        );
        final el = scrollWidget.createElement()..mount(null);
        el.layout(const BoxConstraints(maxWidth: 6, maxHeight: 3));
        final scrollBuf = Buffer.blank(6, 3);
        el.paint(scrollBuf, Offset.zero);
        expect(scrollBuf.isSoftHyphenCell(5, 0), isTrue);
        expect(scrollBuf.getCopySuffix(2, 2), equals('\u200B'));
        expect(_copyAll(scrollBuf), equals('super\u00AD\ncali\nfoo\u200Bbar'));
      },
    );

    test(
      'clears copy metadata on fillRect, Viewport.clear, drawCautionTape, and writeCellAuxSlices',
      () {
        final buf = Buffer.blank(6, 2);
        buf.writeString(0, 0, 'foo\u200B', Style.empty);
        buf.setSoftHyphenCell(3, 0, true);
        final vp = Viewport(buf, const Rect(0, 0, 6, 2));
        vp.clear();
        expect(buf.getCopySuffix(2, 0), isNull);
        expect(buf.isSoftHyphenCell(3, 0), isFalse);

        buf.writeString(0, 0, 'foo\u200B', Style.empty);
        buf.setSoftHyphenCell(3, 0, true);
        buf.drawCautionTape(const Rect(0, 0, 6, 1), 0, 0);
        expect(buf.getCopySuffix(2, 0), isNull);
        expect(buf.isSoftHyphenCell(3, 0), isFalse);

        buf.writeString(0, 0, 'foo\u200B', Style.empty);
        buf.setSoftHyphenCell(3, 0, true);
        buf.writeCellAuxSlices(0, 6);
        expect(buf.getCopySuffix(2, 0), isNull);
        expect(buf.isSoftHyphenCell(3, 0), isFalse);
      },
    );

    test(
      'does not attach trailing break marks to wide-glyph fallback spaces at right edge',
      () {
        final buf = Buffer.blank(3, 1);
        buf.writeString(0, 0, 'ab漢\u200B', Style.empty);
        expect(buf.getCharacter(2, 0), equals(' '));
        expect(buf.getCopySuffix(2, 0), isNull);
        expect(_copyAll(buf), equals('ab'));

        final parent = Buffer.blank(5, 1);
        final vp = Viewport(parent, const Rect(1, 0, 3, 1));
        vp.writeString(0, 0, 'ab漢\u00AD', Style.empty);
        expect(parent.getCharacter(3, 0), equals(' '));
        expect(parent.getCopySuffix(3, 0), isNull);
      },
    );
  });
}
