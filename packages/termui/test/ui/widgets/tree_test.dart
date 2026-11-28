import 'package:termui/termui.dart';
import 'package:test/test.dart';

void main() {
  setUp(() {
    FocusManager.instance.setPrimaryFocus(null);
  });

  TreeWidgetState<String> mountTree(TreeWidget<String> widget) {
    final element = widget.createElement() as StatefulElement;
    element.mount(null);
    addTearDown(element.unmount);
    return element.state as TreeWidgetState<String>;
  }

  Buffer paintTree(
    TreeWidget<String> widget,
    Size size, {
    Buffer? targetBuffer,
    Offset offset = Offset.zero,
  }) {
    final element = widget.createElement();
    element.mount(null);
    addTearDown(element.unmount);
    element.layout(BoxConstraints.tight(size));
    final buffer = targetBuffer ?? Buffer(size.width, size.height);
    element.paint(buffer, offset);
    return buffer;
  }

  group('Issue #441 - TreeWidgetState.handleKeyEvent bounds clamping', () {
    test(
      'pressing up at index 0 followed immediately by enter selects root without RangeError',
      () {
        TreeNode<String>? selected;
        final child = TreeNode<String>(label: 'child', value: 'c');
        final root = TreeNode<String>(
          label: 'root',
          value: 'r',
          children: [child],
          isExpanded: true,
        );

        final state = mountTree(
          TreeWidget<String>(
            root: root,
            showRoot: true,
            onSelect: (node) => selected = node,
          ),
        );

        expect(state.flatNodes.length, equals(2));
        expect(state.selectedIndex, equals(0));

        expect(state.handleKeyEvent(const KeyEvent('up', KeyType.up)), isTrue);
        expect(
          state.handleKeyEvent(const KeyEvent('enter', KeyType.enter)),
          isTrue,
        );
        expect(state.selectedIndex, equals(0));
        expect(selected, same(root));
      },
    );

    test(
      'pressing up at index 0 followed by space, right, or left does not throw RangeError',
      () {
        TreeNode<String>? selected;
        final child = TreeNode<String>(label: 'child', value: 'c');
        final root = TreeNode<String>(
          label: 'root',
          value: 'r',
          children: [child],
          isExpanded: false,
        );

        final state = mountTree(
          TreeWidget<String>(
            root: root,
            showRoot: true,
            onSelect: (node) => selected = node,
          ),
        );

        state.handleKeyEvent(const KeyEvent('up', KeyType.up));
        expect(
          () => state.handleKeyEvent(const KeyEvent(' ', KeyType.character)),
          returnsNormally,
        );
        expect(selected, same(root));

        state.handleKeyEvent(const KeyEvent('up', KeyType.up));
        expect(
          () => state.handleKeyEvent(const KeyEvent('right', KeyType.right)),
          returnsNormally,
        );
        expect(root.isExpanded, isTrue);

        state.handleKeyEvent(const KeyEvent('up', KeyType.up));
        expect(
          () => state.handleKeyEvent(const KeyEvent('left', KeyType.left)),
          returnsNormally,
        );
        expect(root.isExpanded, isFalse);
      },
    );

    test(
      'pressing down at the last item followed by enter, space, right, or left does not throw RangeError',
      () {
        TreeNode<String>? selected;
        final child = TreeNode<String>(label: 'child', value: 'c');
        final root = TreeNode<String>(
          label: 'root',
          value: 'r',
          children: [child],
          isExpanded: true,
        );

        final state = mountTree(
          TreeWidget<String>(
            root: root,
            showRoot: true,
            onSelect: (node) => selected = node,
          ),
        );

        // Move to last visible item (index 1) and press down again before paint.
        state.handleKeyEvent(const KeyEvent('down', KeyType.down));
        state.handleKeyEvent(const KeyEvent('down', KeyType.down));

        expect(
          () => state.handleKeyEvent(const KeyEvent('enter', KeyType.enter)),
          returnsNormally,
        );
        expect(state.selectedIndex, equals(1));
        expect(selected, same(child));

        state.handleKeyEvent(const KeyEvent('down', KeyType.down));
        expect(
          () => state.handleKeyEvent(const KeyEvent('right', KeyType.right)),
          returnsNormally,
        );
        expect(state.selectedIndex, equals(1));

        state.handleKeyEvent(const KeyEvent('down', KeyType.down));
        expect(
          () => state.handleKeyEvent(const KeyEvent('left', KeyType.left)),
          returnsNormally,
        );
        expect(state.selectedIndex, equals(0));
      },
    );

    test(
      'repeated up or down presses at boundaries stay clamped so reversing moves immediately',
      () {
        final childA = TreeNode<String>(label: 'a', value: 'a');
        final childB = TreeNode<String>(label: 'b', value: 'b');
        final root = TreeNode<String>(
          label: 'root',
          value: 'r',
          children: [childA, childB],
          isExpanded: true,
        );

        final state = mountTree(TreeWidget<String>(root: root, showRoot: true));

        // Repeated up at top boundary stays at 0.
        state.handleKeyEvent(const KeyEvent('up', KeyType.up));
        state.handleKeyEvent(const KeyEvent('up', KeyType.up));
        state.handleKeyEvent(const KeyEvent('up', KeyType.up));
        expect(state.selectedIndex, equals(0));

        // Reversing direction moves directly to index 1.
        state.handleKeyEvent(const KeyEvent('down', KeyType.down));
        expect(state.selectedIndex, equals(1));

        // Repeated down past bottom boundary stays at 2.
        state.handleKeyEvent(const KeyEvent('down', KeyType.down));
        state.handleKeyEvent(const KeyEvent('down', KeyType.down));
        state.handleKeyEvent(const KeyEvent('down', KeyType.down));
        expect(state.selectedIndex, equals(2));

        // Reversing direction moves directly to index 1.
        state.handleKeyEvent(const KeyEvent('up', KeyType.up));
        expect(state.selectedIndex, equals(1));
      },
    );

    test(
      'clamps pre-existing out-of-bounds selectedIndex before indexing flatNodes',
      () {
        TreeNode<String>? selected;
        final child = TreeNode<String>(label: 'child', value: 'c');
        final root = TreeNode<String>(
          label: 'root',
          value: 'r',
          children: [child],
          isExpanded: true,
        );

        final state = mountTree(
          TreeWidget<String>(
            root: root,
            showRoot: true,
            onSelect: (node) => selected = node,
          ),
        );

        state.selectedIndex = 10;
        expect(
          () => state.handleKeyEvent(const KeyEvent('enter', KeyType.enter)),
          returnsNormally,
        );
        expect(state.selectedIndex, equals(1));
        expect(selected, same(child));

        state.selectedIndex = -5;
        expect(
          () => state.handleKeyEvent(const KeyEvent('enter', KeyType.enter)),
          returnsNormally,
        );
        expect(state.selectedIndex, equals(0));
        expect(selected, same(root));
      },
    );

    test(
      'empty flatNodes returns false without throwing on navigation keys',
      () {
        final root = TreeNode<String>(
          label: 'root',
          value: 'r',
          isExpanded: true,
        );
        final state = mountTree(
          TreeWidget<String>(root: root, showRoot: false),
        );

        expect(state.flatNodes, isEmpty);
        expect(state.handleKeyEvent(const KeyEvent('up', KeyType.up)), isFalse);
        expect(
          state.handleKeyEvent(const KeyEvent('down', KeyType.down)),
          isFalse,
        );
        expect(
          state.handleKeyEvent(const KeyEvent('enter', KeyType.enter)),
          isFalse,
        );
        expect(state.selectedIndex, equals(0));
      },
    );

    test(
      'right steps into already-expanded branch, left on root without parent is no-op, and unhandled keys return false',
      () {
        final child = TreeNode<String>(label: 'child', value: 'c');
        final root = TreeNode<String>(
          label: 'root',
          value: 'r',
          children: [child],
          isExpanded: true,
        );
        final state = mountTree(TreeWidget<String>(root: root, showRoot: true));

        // Right on already-expanded root steps into child (index 1).
        expect(
          state.handleKeyEvent(const KeyEvent('right', KeyType.right)),
          isTrue,
        );
        expect(state.selectedIndex, equals(1));

        // Left on child moves back to parent (root, index 0).
        expect(
          state.handleKeyEvent(const KeyEvent('left', KeyType.left)),
          isTrue,
        );
        expect(state.selectedIndex, equals(0));

        // Collapse root, then press left again on collapsed root with null parent.
        expect(
          state.handleKeyEvent(const KeyEvent('left', KeyType.left)),
          isTrue,
        );
        expect(root.isExpanded, isFalse);
        expect(
          state.handleKeyEvent(const KeyEvent('left', KeyType.left)),
          isTrue,
        );
        expect(state.selectedIndex, equals(0));

        // Unhandled key returns false.
        expect(
          state.handleKeyEvent(const KeyEvent('x', KeyType.character)),
          isFalse,
        );
      },
    );
  });

  group('Issue #455 - TreeWidget cell-width label truncation and padding', () {
    test(
      'truncates wide CJK label by display cell width so trailing content past width does not bleed onto next row',
      () {
        // Depth 0 leaf prefix is '  ' (2 cells); width 6 leaves 4 label cells.
        // '漢字' already occupies all 4 cells, so '\nX' must be truncated.
        final root = TreeNode<String>(label: '漢字\nX', value: 'r');
        final buffer = paintTree(
          TreeWidget<String>(root: root, showRoot: true),
          const Size(6, 2),
        );

        expect(buffer.getCharacter(2, 0), equals('漢'));
        expect(buffer.getCharacter(3, 0), equals(''));
        expect(buffer.getCharacter(4, 0), equals('字'));
        expect(buffer.getCharacter(5, 0), equals(''));
        expect(
          buffer.getCharacter(2, 1),
          equals(' '),
          reason:
              'Characters past the 4-cell display width must not bleed onto row 1',
        );
      },
    );

    test(
      'truncates wide emoji label by display cell width so trailing content past width does not bleed onto next row',
      () {
        // Depth 0 leaf prefix is '  ' (2 cells); width 6 leaves 4 label cells.
        // '🚀🔥' occupies all 4 cells, so '\nY' must be truncated.
        final root = TreeNode<String>(label: '🚀🔥\nY', value: 'r');
        final buffer = paintTree(
          TreeWidget<String>(root: root, showRoot: true),
          const Size(6, 2),
        );

        expect(buffer.getCharacter(2, 0), equals('🚀'));
        expect(buffer.getCharacter(3, 0), equals(''));
        expect(buffer.getCharacter(4, 0), equals('🔥'));
        expect(buffer.getCharacter(5, 0), equals(''));
        expect(
          buffer.getCharacter(2, 1),
          equals(' '),
          reason:
              'Characters past the 4-cell display width must not bleed onto row 1',
        );
      },
    );

    test(
      'sanitizes embedded CRLF, LF, and CR newlines in short labels to spaces on the same row',
      () {
        final childCr = TreeNode<String>(label: 'c\rD', value: 'cr');
        final childCrlf = TreeNode<String>(label: 'b\r\nC', value: 'crlf');
        final root = TreeNode<String>(
          label: 'a\nB',
          value: 'lf',
          children: [childCrlf, childCr],
          isExpanded: true,
        );

        final buffer = paintTree(
          TreeWidget<String>(root: root, showRoot: true),
          const Size(12, 4),
        );

        // Row 0: '▼ a B       '
        expect(buffer.getCharacter(0, 0), equals('▼'));
        expect(buffer.getCharacter(2, 0), equals('a'));
        expect(buffer.getCharacter(3, 0), equals(' '));
        expect(buffer.getCharacter(4, 0), equals('B'));

        // Row 1: '├──   b C   '
        expect(buffer.getCharacter(6, 1), equals('b'));
        expect(buffer.getCharacter(7, 1), equals(' '));
        expect(buffer.getCharacter(8, 1), equals('C'));

        // Row 2: '└──   c D   '
        expect(buffer.getCharacter(6, 2), equals('c'));
        expect(buffer.getCharacter(7, 2), equals(' '));
        expect(buffer.getCharacter(8, 2), equals('D'));

        // Row 3 remains untouched.
        for (var x = 0; x < 12; x++) {
          expect(buffer.getCharacter(x, 3), equals(' '));
        }
      },
    );

    test(
      'does not prematurely truncate label containing zero-width graphemes when display width fits',
      () {
        // Width 5 -> 2-cell leaf prefix + 3 remaining label cells.
        // 'Hi\u200B!' has 4 graphemes but display width 3, so '!' must fit at x=4.
        final root = TreeNode<String>(label: 'Hi\u200B!', value: 'r');
        final buffer = paintTree(
          TreeWidget<String>(root: root, showRoot: true),
          const Size(5, 1),
        );

        expect(buffer.getCharacter(2, 0), equals('H'));
        expect(buffer.getCharacter(3, 0), equals('i'));
        expect(buffer.getCharacter(4, 0), equals('!'));
      },
    );

    test(
      'pads selected label containing zero-width graphemes across full remaining display width',
      () {
        // Width 6 -> 2-cell leaf prefix + 4 remaining label cells.
        // 'Hi\u200B' has display width 2, so columns 4..5 must be padded spaces.
        const selectedStyle = Style(
          foreground: CharmColors.pepper,
          background: CharmColors.charple,
        );
        final root = TreeNode<String>(label: 'Hi\u200B', value: 'r');
        final buffer = paintTree(
          TreeWidget<String>(
            root: root,
            showRoot: true,
            selectedStyle: selectedStyle,
          ),
          const Size(6, 1),
        );

        expect(buffer.getCharacter(2, 0), equals('H'));
        expect(buffer.getCharacter(3, 0), equals('i'));
        expect(buffer.getCharacter(4, 0), equals(' '));
        expect(buffer.getCharacter(5, 0), equals(' '));
        for (var x = 0; x < 6; x++) {
          expect(
            buffer.getBackground(x, 0),
            equals(CharmColors.charple.argb),
            reason: 'Selected row cell at x=$x must carry selected background',
          );
        }
      },
    );

    test(
      'wide CJK label combined with zero-width grapheme fits exact remaining width',
      () {
        // Width 5 -> 2-cell leaf prefix + 3 remaining label cells.
        // '\u200B漢a' has 3 graphemes and display width 0 + 2 + 1 = 3.
        final root = TreeNode<String>(label: '\u200B漢a', value: 'r');
        final buffer = paintTree(
          TreeWidget<String>(root: root, showRoot: true),
          const Size(5, 1),
        );

        expect(buffer.getCharacter(2, 0), equals('漢'));
        expect(buffer.getCharacter(3, 0), equals(''));
        expect(buffer.getCharacter(4, 0), equals('a'));
      },
    );

    test(
      'truncates wide CJK, emoji, variation-selector, and ZWJ labels cleanly at odd widths without bleeding into siblings',
      () {
        const selectedStyle = Style(
          foreground: CharmColors.pepper,
          background: CharmColors.charple,
        );
        final emojiNode = TreeNode<String>(label: '🚀🔥🎉', value: 'e');
        final vsNode = TreeNode<String>(label: '⚙️ cfg', value: 'vs');
        final zwjNode = TreeNode<String>(
          label: '👨‍👩‍👧‍👦 fam',
          value: 'zwj',
        );
        final root = TreeNode<String>(
          label: '漢字テスト',
          value: 'r',
          children: [emojiNode, vsNode, zwjNode],
          isExpanded: true,
        );

        // Paint a 9x4 tree at offset (1, 0) inside a 12x4 buffer filled with '#'.
        final parent = Buffer(12, 4);
        for (var y = 0; y < 4; y++) {
          parent.writeString(0, y, '#' * 12, Style.empty);
        }

        paintTree(
          TreeWidget<String>(
            root: root,
            showRoot: true,
            selectedStyle: selectedStyle,
          ),
          const Size(9, 4),
          targetBuffer: parent,
          offset: const Offset(1, 0),
        );

        // Row 0 (selected, x=1..9): '▼ ' (2) + remainingWidth=7 -> '漢字テ ' (2+2+2+1).
        expect(parent.getCharacter(1, 0), equals('▼'));
        expect(parent.getCharacter(2, 0), equals(' '));
        expect(parent.getCharacter(3, 0), equals('漢'));
        expect(parent.getCharacter(4, 0), equals(''));
        expect(parent.getCharacter(5, 0), equals('字'));
        expect(parent.getCharacter(6, 0), equals(''));
        expect(parent.getCharacter(7, 0), equals('テ'));
        expect(parent.getCharacter(8, 0), equals(''));
        expect(parent.getCharacter(9, 0), equals(' '));
        for (var x = 1; x <= 9; x++) {
          expect(parent.getBackground(x, 0), equals(CharmColors.charple.argb));
        }

        // Row 1 (depth 1 leaf): '├── ' (4) + '  ' (2) = 6, remainingWidth=3 -> '🚀 '
        expect(parent.getCharacter(7, 1), equals('🚀'));
        expect(parent.getCharacter(8, 1), equals(''));
        expect(parent.getCharacter(9, 1), equals(' '));

        // Row 2 (depth 1 leaf): remainingWidth=3 -> '⚙️ '
        expect(parent.getCharacter(7, 2), equals('⚙️'));
        expect(parent.getCharacter(8, 2), equals(''));
        expect(parent.getCharacter(9, 2), equals(' '));

        // Row 3 (depth 1 leaf): remainingWidth=3 -> '👨‍👩‍👧‍👦 '
        expect(parent.getCharacter(7, 3), equals('👨‍👩‍👧‍👦'));
        expect(parent.getCharacter(8, 3), equals(''));
        expect(parent.getCharacter(9, 3), equals(' '));

        // Sibling sentinels outside [1..9] must remain untouched.
        for (var y = 0; y < 4; y++) {
          expect(parent.getCharacter(0, y), equals('#'));
          expect(parent.getCharacter(10, y), equals('#'));
          expect(parent.getCharacter(11, y), equals('#'));
        }
      },
    );

    test(
      'handles narrow viewports where deep guide prefixes fill or exceed width without throwing',
      () {
        final greatGrand = TreeNode<String>(label: '漢字', value: 'gg');
        final grand = TreeNode<String>(
          label: 'grand',
          value: 'g',
          children: [greatGrand],
          isExpanded: true,
        );
        final child = TreeNode<String>(
          label: 'child',
          value: 'c',
          children: [grand],
          isExpanded: true,
        );
        final root = TreeNode<String>(
          label: 'root',
          value: 'r',
          children: [child],
          isExpanded: true,
        );

        // Width 3 is smaller than depth-2 and depth-3 prefixes (hits early returns).
        final buffer = paintTree(
          TreeWidget<String>(root: root, showRoot: true),
          const Size(3, 4),
        );

        // Row 0: '▼ r'
        expect(buffer.getCharacter(0, 0), equals('▼'));
        expect(buffer.getCharacter(1, 0), equals(' '));
        expect(buffer.getCharacter(2, 0), equals('r'));

        // Row 1 (depth 1): '└──' clipped to 3 cells, expander/label skipped.
        expect(buffer.getCharacter(0, 1), equals('└'));
        expect(buffer.getCharacter(1, 1), equals('─'));
        expect(buffer.getCharacter(2, 1), equals('─'));

        // Row 3 (depth 3): ancestor loop exits at x >= size.width cleanly.
        expect(buffer.getCharacter(0, 3), equals(' '));
        expect(buffer.getCharacter(1, 3), equals(' '));
        expect(buffer.getCharacter(2, 3), equals(' '));
      },
    );

    test(
      'renders zero-width and wide labels cleanly when nested inside a Viewport',
      () {
        final root = TreeNode<String>(label: 'Hi\u200B!漢', value: 'r');
        final parent = Buffer(10, 2);
        final outerViewport = Viewport(parent, const Rect(2, 1, 7, 1));

        paintTree(
          TreeWidget<String>(root: root, showRoot: true),
          const Size(7, 1),
          targetBuffer: outerViewport,
          offset: Offset.zero,
        );

        // Outer viewport starts at (2, 1): prefix '  ' at 2..3, 'Hi!漢' at 4..8.
        expect(parent.getCharacter(4, 1), equals('H'));
        expect(parent.getCharacter(5, 1), equals('i'));
        expect(parent.getCharacter(6, 1), equals('!'));
        expect(parent.getCharacter(7, 1), equals('漢'));
        expect(parent.getCharacter(8, 1), equals(''));
      },
    );
  });
}
