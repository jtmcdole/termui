import 'package:termui/termui.dart';

/// A widget that wraps a single child widget and makes it scrollable.
///
/// It clips the child's output to the viewport size and shifts the rendering
/// position based on the current scroll offset of the scroll controller.
///
/// ### Example Usage
///
/// The following example wraps a vertical column layout containing multiple
/// rows of text, allowing the user to scroll down through the list.
///
/// ```dart
/// SingleChildScrollView(
///   childLength: 100, // Total virtual lines
///   scrollDirection: LayoutDirection.vertical,
///   controller: myScrollController,
///   child: Column([
///     for (int i = 0; i < 100; i++)
///       SizedBox(height: 1, child: Text('Row #$i')),
///   ]),
/// );
/// ```
///
/// ### Properties and Settings
///
/// | Property | Type | Description |
/// | :--- | :--- | :--- |
/// | `child` | [Widget] | The nested widget that will be scrolled. |
/// | `scrollDirection`| [LayoutDirection] | Scroll orientation (vertical or horizontal). |
/// | `controller` | [DiscreteScrollController]?| Scroll state tracker and scroll operations handler. |
/// | `childLength` | [int] | The total virtual width/height content offset size. |
class SingleChildScrollView extends StatefulWidget {
  /// The nested widget that will be scrolled.
  final Widget child;

  /// Scroll orientation (vertical or horizontal).
  final LayoutDirection scrollDirection;

  /// Scroll state tracker and scroll operations handler.
  final DiscreteScrollController? controller;

  /// The total virtual width/height content offset size.
  final int childLength;

  /// Creates a new [SingleChildScrollView].
  const SingleChildScrollView({
    required this.child,
    this.scrollDirection = .vertical,
    this.controller,
    required this.childLength,
  });

  @override
  State createState() => _SingleChildScrollViewState();
}

class _SingleChildScrollViewState extends State<SingleChildScrollView> {
  DiscreteScrollController? _localController;
  DiscreteScrollController? _oldController;
  late DiscreteScrollController _activeController;

  void _onScroll() {
    setState(() {});
  }

  DiscreteScrollController _resolveController() {
    final current =
        widget.controller ?? (_localController ??= DiscreteScrollController());
    if (current != _oldController) {
      _oldController?.removeListener(_onScroll);
      current.addListener(_onScroll);
      _oldController = current;
    }
    _activeController = current;
    _activeController.totalExtent = widget.childLength;
    return _activeController;
  }

  @override
  void dispose() {
    _oldController?.removeListener(_onScroll);
    _localController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _resolveController();
    return _ScrollViewRenderProxy(
      child: widget.child,
      scrollDirection: widget.scrollDirection,
      controller: controller,
    );
  }
}

class _ScrollViewRenderProxy extends Widget {
  final Widget child;
  final LayoutDirection scrollDirection;
  final DiscreteScrollController controller;

  const _ScrollViewRenderProxy({
    required this.child,
    required this.scrollDirection,
    required this.controller,
  });

  @override
  Element createElement() => _ScrollViewRenderProxyElement(this);
}

class _ScrollViewRenderProxyElement extends Element {
  Element? childElement;

  _ScrollViewRenderProxyElement(_ScrollViewRenderProxy super.widget);

  @override
  void mount(Element? parent) {
    super.mount(parent);
    rebuild();
  }

  @override
  void unmount() {
    childElement?.unmount();
    super.unmount();
  }

  @override
  void update(Widget newWidget) {
    super.update(newWidget);
    rebuild();
  }

  @override
  void rebuild() {
    final proxyWidget = widget as _ScrollViewRenderProxy;
    if (childElement != null &&
        Widget.canUpdate(childElement!.widget, proxyWidget.child)) {
      childElement!.update(proxyWidget.child);
    } else {
      childElement?.unmount();
      childElement = proxyWidget.child.createElement();
      childElement!.mount(this);
    }
  }

  @override
  void visitChildren(void Function(Element child) visitor) {
    if (childElement != null) visitor(childElement!);
  }

  @override
  Size performLayout(BoxConstraints constraints) {
    final proxyWidget = widget as _ScrollViewRenderProxy;
    final width = constraints.hasBoundedWidth ? constraints.maxWidth : 80;
    final height = constraints.hasBoundedHeight ? constraints.maxHeight : 80;

    final extent = proxyWidget.scrollDirection == LayoutDirection.vertical
        ? height
        : width;
    proxyWidget.controller.viewportExtent = extent;

    final int childWidth =
        proxyWidget.scrollDirection == LayoutDirection.vertical
        ? width
        : proxyWidget.controller.totalExtent;
    final int childHeight =
        proxyWidget.scrollDirection == LayoutDirection.vertical
        ? proxyWidget.controller.totalExtent
        : height;

    if (childElement != null && childWidth > 0 && childHeight > 0) {
      final childConstraints = BoxConstraints.tight(
        Size(childWidth, childHeight),
      );
      childElement!.layout(childConstraints);
      final scrollOffset = proxyWidget.controller.scrollOffset;
      if (proxyWidget.scrollDirection == LayoutDirection.vertical) {
        childElement!.relativeOffset = Offset(0, -scrollOffset);
      } else {
        childElement!.relativeOffset = Offset(-scrollOffset, 0);
      }
    }

    return constraints.constrain(Size(width, height));
  }

  @override
  void performPaint(Buffer buffer, Offset offset) {
    final proxyWidget = widget as _ScrollViewRenderProxy;
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final scrollOffset = proxyWidget.controller.scrollOffset;
    final int childWidth =
        proxyWidget.scrollDirection == LayoutDirection.vertical
        ? w
        : proxyWidget.controller.totalExtent;
    final int childHeight =
        proxyWidget.scrollDirection == LayoutDirection.vertical
        ? proxyWidget.controller.totalExtent
        : h;

    if (childWidth <= 0 || childHeight <= 0 || childElement == null) return;

    final virtualBuffer = Buffer.blank(childWidth, childHeight);
    childElement!.paint(virtualBuffer, Offset.zero);

    if (proxyWidget.scrollDirection == LayoutDirection.vertical) {
      _blitVerticalScroll(
        buffer,
        virtualBuffer,
        offset,
        w,
        h,
        childHeight,
        scrollOffset,
      );
    } else {
      _blitHorizontalScroll(
        buffer,
        virtualBuffer,
        offset,
        w,
        h,
        childWidth,
        scrollOffset,
      );
    }

    final scrollDx = proxyWidget.scrollDirection == LayoutDirection.horizontal
        ? scrollOffset
        : 0;
    final scrollDy = proxyWidget.scrollDirection == LayoutDirection.vertical
        ? scrollOffset
        : 0;
    buffer.propagateMetadataFrom(
      virtualBuffer,
      dx: offset.dx - scrollDx,
      dy: offset.dy - scrollDy,
      clip: Rect(offset.dx, offset.dy, w, h),
    );
  }

  static void _blitVerticalScroll(
    Buffer buffer,
    Buffer virtualBuffer,
    Offset offset,
    int w,
    int h,
    int childHeight,
    int scrollOffset,
  ) {
    for (var y = 0; y < h; y++) {
      final srcY = scrollOffset + y;
      if (srcY >= childHeight) break;
      for (var x = 0; x < w; x++) {
        _mergeVirtualCell(
          buffer,
          virtualBuffer,
          x,
          srcY,
          offset.dx + x,
          offset.dy + y,
          virtualBuffer.getCharacter(x, srcY),
        );
      }
    }
  }

  static void _blitHorizontalScroll(
    Buffer buffer,
    Buffer virtualBuffer,
    Offset offset,
    int w,
    int h,
    int childWidth,
    int scrollOffset,
  ) {
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final srcX = scrollOffset + x;
        if (srcX >= childWidth) break;
        var char = virtualBuffer.getCharacter(srcX, y);
        if ((x == 0 && char == '') || (x == w - 1 && isWideGrapheme(char))) {
          char = ' ';
        }
        _mergeVirtualCell(
          buffer,
          virtualBuffer,
          srcX,
          y,
          offset.dx + x,
          offset.dy + y,
          char,
        );
      }
    }
  }

  static void _mergeVirtualCell(
    Buffer buffer,
    Buffer virtualBuffer,
    int srcX,
    int srcY,
    int dstX,
    int dstY,
    String char,
  ) {
    final vFg = virtualBuffer.getForeground(srcX, srcY);
    final vBg = virtualBuffer.getBackground(srcX, srcY);
    final vMod = virtualBuffer.getModifiers(srcX, srcY);
    final vUl = virtualBuffer.getUnderlineColor(srcX, srcY);
    final vUri = virtualBuffer.getUri(srcX, srcY);

    final targetFg = buffer.getForeground(dstX, dstY);
    final targetBg = buffer.getBackground(dstX, dstY);
    final targetMod = buffer.getModifiers(dstX, dstY);

    var mergedMod = Modifier.mergeLayered(vMod, targetMod);
    if ((vMod & Modifier.transparent) == 0) {
      mergedMod &= ~Modifier.transparent;
    }

    buffer.setAttributes(
      dstX,
      dstY,
      char: char,
      fg: vFg != 0 ? vFg : targetFg,
      bg: vBg != 0 ? vBg : targetBg,
      modifiers: mergedMod,
      underlineColor: vUl != 0 ? vUl : buffer.getUnderlineColor(dstX, dstY),
      uri: vUri ?? buffer.getUri(dstX, dstY),
    );
    if (char == virtualBuffer.getCharacter(srcX, srcY)) {
      if (virtualBuffer.getCopySuffix(srcX, srcY) case final suffix?) {
        buffer.setCopySuffix(dstX, dstY, suffix);
      }
      if (virtualBuffer.isSoftHyphenCell(srcX, srcY)) {
        buffer.setSoftHyphenCell(dstX, dstY, true);
      }
    }
  }
}
