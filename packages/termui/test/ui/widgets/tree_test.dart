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
}
