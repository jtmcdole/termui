import 'dart:math';
import 'package:termui/termui.dart';

/// A widget that divides a viewport into two side-by-side or stacked children.
///
/// The two child widgets are separated by an interactive divider bar.
///
/// ### Resizing Behavior via Divider Dragging
/// - When a left mouse press occurs on the divider's cell coordinates, the
///   widget enters dragging mode. Non-left presses are ignored, and any release
///   (including X10 [MouseButton.none]) ends dragging.
/// - During a mouse drag event, the split pane recalculates the divider position
///   based on the mouse coordinates, clamps it to respect both children's
///   min/max limits, mutates [constraint1] and [constraint2] in place, and
///   re-layouts its children immediately so subsequent paints stay synchronized.
///
/// ### Example Usage
///
/// ```dart
/// SplitPane(
///   direction: LayoutDirection.horizontal,
///   dividerChar: '│',
///   child1: LeftPanel(),
///   constraint1: const LengthConstraint(20),
///   child2: RightPanel(),
///   constraint2: const FlexConstraint(1),
/// );
/// ```
///
/// ### Properties and Settings
///
/// | Property | Type | Description |
/// | :--- | :--- | :--- |
/// | `child1` | [Widget] | The first child widget. |
/// | `child2` | [Widget] | The second child widget. |
/// | `constraint1` | [Constraint] | The layout constraint for child1. |
/// | `constraint2` | [Constraint] | The layout constraint for child2. |
/// | `direction` | [LayoutDirection] | Split direction (horizontal or vertical). |
/// | `dividerChar` | [String] | The character character representing the divider line. |
/// | `dividerStyle` | [Style] | Rendering style attributes for the divider cells. |
class SplitPane extends Widget {
  /// The first child widget.
  final Widget child1;

  /// The second child widget.
  final Widget child2;

  /// The layout constraint for child1.
  Constraint constraint1;

  /// The layout constraint for child2.
  Constraint constraint2;

  /// Split direction (horizontal or vertical).
  final LayoutDirection direction;

  /// The character representing the divider line.
  final String dividerChar;

  /// Rendering style attributes for the divider cells.
  final Style dividerStyle;

  /// Creates a [SplitPane] widget.
  SplitPane({
    required this.child1,
    required this.child2,
    required this.constraint1,
    required this.constraint2,
    this.direction = .horizontal,
    this.dividerChar = '│',
    this.dividerStyle = Style.empty,
  });

  Rect? _lastArea;

  /// The bounds of the split pane in the last paint pass.
  Rect? get lastArea => _lastArea;

  int _dividerX = 0;
  bool _isDragging = false;
  bool _limitsInitialized = false;
  int? _origMin1;
  int? _origMax1;
  int? _origMin2;
  int? _origMax2;

  /// Gets the current divider position.
  int get dividerPosition => _dividerX;

  /// Whether the divider is currently being dragged.
  bool get isDragging => _isDragging;

  void _initLimits() {
    if (_limitsInitialized) return;
    _limitsInitialized = true;
    if (constraint1 case MinMaxConstraint(:final min, :final max)) {
      _origMin1 = min;
      _origMax1 = max;
    }
    if (constraint2 case MinMaxConstraint(:final min, :final max)) {
      _origMin2 = min;
      _origMax2 = max;
    }
  }

  @override
  Element createElement() => SplitPaneElement(this);

  @override
  int getIntrinsicHeight(int width) {
    final h1 = child1.getIntrinsicHeight(width);
    final h2 = child2.getIntrinsicHeight(width);
    if (direction == .vertical) {
      return h1 + h2 + 1;
    } else {
      return max(h1, h2);
    }
  }

  @override
  int getIntrinsicWidth(int height) {
    final w1 = child1.getIntrinsicWidth(height);
    final w2 = child2.getIntrinsicWidth(height);
    if (direction == LayoutDirection.horizontal) {
      return w1 + w2 + 1;
    } else {
      return max(w1, w2);
    }
  }
}

/// An element that manages the layout and rendering of a [SplitPane] widget.
class SplitPaneElement extends Element implements MouseEventHandler {
  /// The element for the first pane child widget.
  Element? childElement1;

  /// The element for the second pane child widget.
  Element? childElement2;

  /// Creates a [SplitPaneElement] for the given [widget].
  SplitPaneElement(SplitPane super.widget);

  @override
  void mount(Element? parent) {
    super.mount(parent);
    rebuild();
  }

  @override
  void update(Widget newWidget) {
    super.update(newWidget);
    rebuild();
  }

  @override
  void rebuild() {
    final split = widget as SplitPane;
    if (childElement1 != null &&
        Widget.canUpdate(childElement1!.widget, split.child1)) {
      childElement1!.update(split.child1);
    } else {
      childElement1?.unmount();
      childElement1 = split.child1.createElement();
      childElement1!.mount(this);
    }

    if (childElement2 != null &&
        Widget.canUpdate(childElement2!.widget, split.child2)) {
      childElement2!.update(split.child2);
    } else {
      childElement2?.unmount();
      childElement2 = split.child2.createElement();
      childElement2!.mount(this);
    }
  }

  @override
  void unmount() {
    childElement1?.unmount();
    childElement2?.unmount();
    super.unmount();
  }

  @override
  void visitChildren(void Function(Element child) visitor) {
    if (childElement1 != null) visitor(childElement1!);
    if (childElement2 != null) visitor(childElement2!);
  }

  @override
  int getIntrinsicHeight(int width) {
    final split = widget as SplitPane;
    final h1 = childElement1?.getIntrinsicHeight(width) ?? 0;
    final h2 = childElement2?.getIntrinsicHeight(width) ?? 0;
    if (split.direction == LayoutDirection.vertical) {
      return h1 + h2 + 1;
    } else {
      return max(h1, h2);
    }
  }

  @override
  int getIntrinsicWidth(int height) {
    final split = widget as SplitPane;
    final w1 = childElement1?.getIntrinsicWidth(height) ?? 0;
    final w2 = childElement2?.getIntrinsicWidth(height) ?? 0;
    if (split.direction == LayoutDirection.horizontal) {
      return w1 + w2 + 1;
    } else {
      return max(w1, w2);
    }
  }

  ({int minPos, int maxPos}) _dividerBounds(SplitPane split, int totalSize) {
    final maxIndex = totalSize - 1;
    var minPos = split._origMin1 ?? 0;
    var maxPos = split._origMax1 ?? maxIndex;
    if (split._origMin2 case final min2?) {
      maxPos = min(maxPos, maxIndex - min2);
    }
    if (split._origMax2 case final max2?) {
      minPos = max(minPos, maxIndex - max2);
    }
    minPos = minPos.clamp(0, maxIndex);
    maxPos = maxPos.clamp(0, maxIndex);
    if (minPos > maxPos) minPos = maxPos;
    return (minPos: minPos, maxPos: maxPos);
  }

  void _layoutChild(
    Element? child,
    Offset offset,
    int mainAxisSize,
    Size childSize,
  ) {
    if (child == null) return;
    child.relativeOffset = offset;
    if (mainAxisSize > 0) {
      child.layout(BoxConstraints.tight(childSize));
    }
  }

  @override
  Size performLayout(BoxConstraints constraints) {
    final split = widget as SplitPane;
    final w = constraints.maxWidth == BoxConstraints.infinity
        ? 20
        : constraints.maxWidth;
    final h = constraints.maxHeight == BoxConstraints.infinity
        ? 10
        : constraints.maxHeight;

    split._initLimits();
    final isHorizontal = split.direction == LayoutDirection.horizontal;
    final totalSize = isHorizontal ? w : h;
    if (totalSize <= 0) {
      split._dividerX = 0;
      return Size(w, h);
    }

    final (:minPos, :maxPos) = _dividerBounds(split, totalSize);
    final dividerPos = _calculateDividerPos(totalSize).clamp(minPos, maxPos);
    split._dividerX = dividerPos;

    final child2Main = totalSize - dividerPos - 1;
    if (isHorizontal) {
      _layoutChild(childElement1, Offset.zero, dividerPos, Size(dividerPos, h));
      _layoutChild(
        childElement2,
        Offset(dividerPos + 1, 0),
        child2Main,
        Size(child2Main, h),
      );
    } else {
      _layoutChild(childElement1, Offset.zero, dividerPos, Size(w, dividerPos));
      _layoutChild(
        childElement2,
        Offset(0, dividerPos + 1),
        child2Main,
        Size(w, child2Main),
      );
    }

    return constraints.constrain(Size(w, h));
  }

  @override
  void performPaint(Buffer buffer, Offset offset) {
    final split = widget as SplitPane;
    split._lastArea = Rect(offset.dx, offset.dy, size.width, size.height);
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final dividerPos = split._dividerX;

    if (split.direction == LayoutDirection.horizontal) {
      if (dividerPos > 0 && childElement1 != null) {
        childElement1!.paint(buffer, offset + childElement1!.relativeOffset);
      }

      for (var y = 0; y < h; y++) {
        buffer.setAttributes(
          offset.dx + dividerPos,
          offset.dy + y,
          char: split.dividerChar,
          fg: split.dividerStyle.foreground?.argb ?? 0,
          bg: split.dividerStyle.background?.argb ?? 0,
          modifiers: split.dividerStyle.modifiers,
        );
      }

      final child2Width = w - dividerPos - 1;
      if (child2Width > 0 && childElement2 != null) {
        childElement2!.paint(buffer, offset + childElement2!.relativeOffset);
      }
    } else {
      if (dividerPos > 0 && childElement1 != null) {
        childElement1!.paint(buffer, offset + childElement1!.relativeOffset);
      }

      for (var x = 0; x < w; x++) {
        buffer.setAttributes(
          offset.dx + x,
          offset.dy + dividerPos,
          char: split.dividerChar,
          fg: split.dividerStyle.foreground?.argb ?? 0,
          bg: split.dividerStyle.background?.argb ?? 0,
          modifiers: split.dividerStyle.modifiers,
        );
      }

      final child2Height = h - dividerPos - 1;
      if (child2Height > 0 && childElement2 != null) {
        childElement2!.paint(buffer, offset + childElement2!.relativeOffset);
      }
    }
  }

  int _calculateDividerPos(int totalSize) {
    final split = widget as SplitPane;
    final available = totalSize - 1;

    switch (split.constraint1) {
      case LengthConstraint(:final length):
        return length.clamp(0, available);
      case PercentageConstraint(:final percentage):
        return (totalSize * percentage / 100).round().clamp(0, available);
      case FlexConstraint(:final flex):
        final f1 = max(0, flex);
        final f2 = switch (split.constraint2) {
          FlexConstraint(:final flex) => max(0, flex),
          _ => 1,
        };
        final sum = f1 + f2;
        if (sum <= 0) return (available / 2).floor();
        return (available * f1 / sum).round().clamp(0, available);
      case MinMaxConstraint(:final min):
        return min.clamp(0, available);
    }
  }

  void _updateDraggedConstraints(
    SplitPane split,
    int newDividerPos,
    int totalSize,
  ) {
    final remaining = totalSize - newDividerPos - 1;
    switch (split.constraint1) {
      case LengthConstraint():
        split.constraint1 = LengthConstraint(newDividerPos);
        split.constraint2 = LengthConstraint(remaining);
      case PercentageConstraint():
        final p1 = (newDividerPos * 100 / totalSize).round().clamp(0, 100);
        split.constraint1 = PercentageConstraint(p1);
        split.constraint2 = PercentageConstraint(100 - p1);
      case FlexConstraint():
        split.constraint1 = FlexConstraint(newDividerPos);
        split.constraint2 = FlexConstraint(remaining);
      case MinMaxConstraint():
        // MinMaxConstraint stores the dragged size in `min`, while original
        // bounds live in `_origMin*`/`_origMax*` for clamping future drags.
        final max1 = max(0, split._origMax1 ?? BoxConstraints.infinity);
        final max2 = max(0, split._origMax2 ?? BoxConstraints.infinity);
        split.constraint1 = MinMaxConstraint(
          min: min(newDividerPos, max1),
          max: max1,
        );
        split.constraint2 = MinMaxConstraint(
          min: min(remaining, max2),
          max: max2,
        );
    }
  }

  /// Intercepts mouse drag/press events over the divider.
  @override
  void handleMouseEvent(MouseEvent event, int localX, int localY) {
    final split = widget as SplitPane;
    final lastArea = split._lastArea;
    if (lastArea == null) return;
    split._initLimits();
    final isHorizontal = split.direction == LayoutDirection.horizontal;
    final totalSize = isHorizontal ? lastArea.width : lastArea.height;
    if (totalSize <= 0) return;

    final mousePos = isHorizontal ? localX : localY;

    switch (event.type) {
      case .press:
        if (event.button == .left && mousePos == split._dividerX) {
          split._isDragging = true;
        }
      case .release:
        split._isDragging = false;
      case .drag when split._isDragging:
        final (:minPos, :maxPos) = _dividerBounds(split, totalSize);
        final newDividerPos = mousePos.clamp(minPos, maxPos);
        _updateDraggedConstraints(split, newDividerPos, totalSize);
        layout(
          constraints ??
              BoxConstraints.tight(Size(lastArea.width, lastArea.height)),
        );
      case .drag:
      case .move:
        break;
    }
  }
}
