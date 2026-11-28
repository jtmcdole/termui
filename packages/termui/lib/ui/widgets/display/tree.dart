import 'dart:async';
import 'package:termui/termui.dart';
import 'package:termui/terminal/terminal.dart' as term;

/// A node in the hierarchical tree structure.
class TreeNode<T> {
  /// The label displayed for this node in the tree.
  final String label;

  /// The underlying value associated with this node.
  final T value;

  /// The child nodes nested under this node.
  final List<TreeNode<T>> children;

  /// The parent node of this node, if any.
  TreeNode<T>? parent;

  /// Whether this folder node is currently expanded to show its children.
  bool isExpanded;

  /// Creates a new [TreeNode] with the specified [label] and [value].
  TreeNode({
    required this.label,
    required this.value,
    this.children = const [],
    this.isExpanded = false,
  }) {
    for (final child in children) {
      child.parent = this;
    }
  }

  /// Returns `true` if this node has no children.
  bool get isLeaf => children.isEmpty;
}

/// Helper info for rendering a flattened tree node.
class FlatNode<T> {
  /// The tree node being flattened.
  final TreeNode<T> node;

  /// The depth level of the node in the tree hierarchy.
  final int depth;

  /// A boolean list representing whether each ancestor of this node is the last child in its respective parent.
  final List<bool> ancestorIsLast;

  /// Creates a new [FlatNode] helper.
  FlatNode({
    required this.node,
    required this.depth,
    required this.ancestorIsLast,
  });
}

/// A tree widget that displays nested TreeNode hierarchies.
class TreeWidget<T> extends StatefulWidget {
  /// The root node of the tree.
  final TreeNode<T> root;

  /// Callback executed when a node is selected.
  final void Function(TreeNode<T>)? onSelect;

  /// The style applied to the selected active node.
  final Style selectedStyle;

  /// The style applied to unselected nodes.
  final Style unselectedStyle;

  /// The style applied to the horizontal and vertical guide lines.
  final Style lineStyle;

  /// Whether to show the root node in the tree.
  final bool showRoot;

  /// Whether the tree currently has keyboard focus.
  final bool focused;

  /// Creates a [TreeWidget] with the specified [root] node.
  const TreeWidget({
    super.key,
    required this.root,
    this.onSelect,
    this.selectedStyle = const Style(
      foreground: CharmColors.pepper,
      background: CharmColors.charple,
      modifiers: Modifier.bold,
    ),
    this.unselectedStyle = const Style(foreground: CharmColors.soda),
    this.lineStyle = const Style(foreground: CharmColors.bbq),
    this.showRoot = true,
    this.focused = true,
  });

  @override
  State<TreeWidget<T>> createState() => TreeWidgetState<T>();
}

/// The state for a [TreeWidget] widget.
class TreeWidgetState<T> extends State<TreeWidget<T>>
    implements KeyEventHandler {
  late FocusNode _focusNode;

  /// The list of visible nodes after flattening the tree based on expansion state.
  List<FlatNode<T>> flatNodes = [];

  /// The currently selected node index within the [flatNodes] list.
  int selectedIndex = 0;

  /// The current vertical scroll offset.
  int scrollOffset = 0;

  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _isFocused = widget.focused;
    updateFlatNodes();
    _focusNode = FocusNode(id: 'tree_${widget.hashCode}');
    if (_isFocused) {
      scheduleMicrotask(() {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  /// Rebuilds the [flatNodes] list by traversing the tree starting from the root.
  void updateFlatNodes() {
    flatNodes = [];
    _flatten(widget.root, 0, [], true, flatNodes);
    if (flatNodes.isNotEmpty) {
      selectedIndex = selectedIndex.clamp(0, flatNodes.length - 1);
    } else {
      selectedIndex = 0;
    }
  }

  void _flatten(
    TreeNode<T> node,
    int depth,
    List<bool> ancestorIsLast,
    bool isLast,
    List<FlatNode<T>> target,
  ) {
    if (depth > 0 || widget.showRoot) {
      target.add(
        FlatNode(
          node: node,
          depth: widget.showRoot ? depth : depth - 1,
          ancestorIsLast: depth == 0
              ? []
              : widget.showRoot
              ? [...ancestorIsLast, isLast]
              : ancestorIsLast,
        ),
      );
    }

    if (node.isExpanded) {
      final nextAncestorIsLast = widget.showRoot
          ? [...ancestorIsLast, isLast]
          : <bool>[];
      if (!widget.showRoot && depth > 0) {
        nextAncestorIsLast.addAll([...ancestorIsLast, isLast]);
      }
      for (var i = 0; i < node.children.length; i++) {
        final child = node.children[i];
        final isLastChild = i == node.children.length - 1;
        _flatten(child, depth + 1, nextAncestorIsLast, isLastChild, target);
      }
    }
  }

  /// Adjusts the scroll offset so that the [selectedIndex] item is visible.
  void adjustScroll(int viewportHeight) {
    if (flatNodes.isEmpty || viewportHeight <= 0) return;
    selectedIndex = selectedIndex.clamp(0, flatNodes.length - 1);

    if (selectedIndex < scrollOffset) {
      scrollOffset = selectedIndex;
    } else if (selectedIndex >= scrollOffset + viewportHeight) {
      scrollOffset = selectedIndex - viewportHeight + 1;
    }
    scrollOffset = scrollOffset.clamp(
      0,
      (flatNodes.length - viewportHeight).clamp(0, flatNodes.length),
    );
  }

  @override
  void didUpdateWidget(TreeWidget<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focused != oldWidget.focused) {
      _isFocused = widget.focused;
      if (_isFocused) {
        _focusNode.requestFocus();
      } else {
        _focusNode.unfocus();
      }
    }
    updateFlatNodes();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  bool handleKeyEvent(term.KeyEvent event) {
    final nodes = flatNodes;
    if (nodes.isEmpty) return false;

    final maxIndex = nodes.length - 1;
    selectedIndex = selectedIndex.clamp(0, maxIndex);

    switch (event.type) {
      case KeyType.up:
        selectedIndex = (selectedIndex - 1).clamp(0, maxIndex);
      case KeyType.down:
        selectedIndex = (selectedIndex + 1).clamp(0, maxIndex);
      case KeyType.right:
        _expandOrStepInto(nodes);
      case KeyType.left:
        _collapseOrMoveToParent(nodes);
      case KeyType.enter:
        widget.onSelect?.call(nodes[selectedIndex].node);
      case _ when event.key == ' ':
        widget.onSelect?.call(nodes[selectedIndex].node);
      case _:
        return false;
    }

    setState(() {});
    return true;
  }

  void _expandOrStepInto(List<FlatNode<T>> nodes) {
    final node = nodes[selectedIndex].node;
    if (node.isLeaf) return;
    if (!node.isExpanded) {
      node.isExpanded = true;
      updateFlatNodes();
      return;
    }
    if (selectedIndex < nodes.length - 1) {
      selectedIndex = selectedIndex + 1;
    }
  }

  void _collapseOrMoveToParent(List<FlatNode<T>> nodes) {
    final node = nodes[selectedIndex].node;
    if (!node.isLeaf && node.isExpanded) {
      node.isExpanded = false;
      updateFlatNodes();
      return;
    }
    final parent = node.parent;
    if (parent == null) return;
    final parentIdx = nodes.indexWhere((f) => f.node == parent);
    if (parentIdx != -1) {
      selectedIndex = parentIdx;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      onFocusChange: (hasFocus) {
        if (_isFocused != hasFocus) {
          _isFocused = hasFocus;
          if (mounted) {
            setState(() {});
          }
        }
      },
      onKeyEvent: (event) {
        return handleKeyEvent(event);
      },
      child: _TreeWidgetRenderWidget(
        widget: widget,
        state: this,
        focused: _focusNode.hasFocus || _isFocused,
      ),
    );
  }
}

class _TreeWidgetRenderWidget extends Widget {
  final TreeWidget<Object?> widget;
  final TreeWidgetState<Object?> state;
  final bool focused;

  const _TreeWidgetRenderWidget({
    required this.widget,
    required this.state,
    required this.focused,
  });

  @override
  Element createElement() => _TreeWidgetElement(this);
}

class _TreeWidgetElement extends Element {
  _TreeWidgetElement(_TreeWidgetRenderWidget super.widget);

  @override
  Size performLayout(BoxConstraints constraints) {
    final wWidget = widget as _TreeWidgetRenderWidget;
    wWidget.state.updateFlatNodes();
    final w = constraints.maxWidth == BoxConstraints.infinity
        ? 20
        : constraints.maxWidth;
    final h = constraints.maxHeight == BoxConstraints.infinity
        ? wWidget.state.flatNodes.length
        : constraints.maxHeight;
    return constraints.constrain(Size(w, h));
  }

  @override
  void performPaint(Buffer buffer, Offset offset) {
    final viewport = Viewport(
      buffer,
      Rect(offset.dx, offset.dy, size.width, size.height),
    );
    final wWidget = widget as _TreeWidgetRenderWidget;
    final tWidget = wWidget.widget;
    final state = wWidget.state;

    state.updateFlatNodes();
    state.adjustScroll(size.height);

    final activeSelectedStyle = wWidget.focused
        ? tWidget.selectedStyle
        : Style(
            foreground: tWidget.selectedStyle.foreground,
            background: CharmColors.char,
            modifiers: tWidget.selectedStyle.modifiers,
          );

    final nodes = state.flatNodes;
    final scrollOffsetVal = state.scrollOffset;
    final selIdx = state.selectedIndex;

    for (var i = 0; i < size.height; i++) {
      final nodeIdx = scrollOffsetVal + i;
      if (nodeIdx >= nodes.length) break;

      final isSelected = nodeIdx == selIdx;
      _paintRow(
        viewport,
        rowY: i,
        flat: nodes[nodeIdx],
        lineStyle: isSelected ? activeSelectedStyle : tWidget.lineStyle,
        labelStyle: isSelected ? activeSelectedStyle : tWidget.unselectedStyle,
      );
    }
  }

  void _paintRow(
    Viewport viewport, {
    required int rowY,
    required FlatNode<Object?> flat,
    required Style lineStyle,
    required Style labelStyle,
  }) {
    final x = _paintPrefix(viewport, rowY, flat, lineStyle);
    final remainingWidth = size.width - x;
    if (remainingWidth <= 0) return;

    final sanitized = _sanitizeSingleLine(flat.node.label);
    final labelText = padOrTruncate(sanitized, remainingWidth);
    viewport.writeString(x, rowY, labelText, labelStyle);
  }

  int _paintPrefix(
    Viewport viewport,
    int rowY,
    FlatNode<Object?> flat,
    Style lineStyle,
  ) {
    var x = 0;

    // 1. Ancestor guide lines
    for (var depthIdx = 0; depthIdx < flat.depth - 1; depthIdx++) {
      if (x >= size.width) return x;
      final part = flat.ancestorIsLast[depthIdx] ? '   ' : '│  ';
      viewport.writeString(x, rowY, part, lineStyle);
      x += 3;
    }

    // 2. Active node guide line
    if (flat.depth > 0 && x < size.width) {
      final part = flat.ancestorIsLast.last ? '└── ' : '├── ';
      viewport.writeString(x, rowY, part, lineStyle);
      x += 4;
    }

    // 3. Expander indicator
    if (x >= size.width) return x;
    final indicator = flat.node.isLeaf
        ? '  '
        : (flat.node.isExpanded ? '▼ ' : '▶ ');
    viewport.writeString(x, rowY, indicator, lineStyle);
    return x + 2;
  }

  static String _sanitizeSingleLine(String text) {
    if (!text.contains('\n') && !text.contains('\r')) return text;
    return text
        .replaceAll('\r\n', ' ')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ');
  }
}
