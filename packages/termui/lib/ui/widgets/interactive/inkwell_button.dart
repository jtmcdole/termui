import 'dart:async';
import 'dart:math';
import 'package:characters/characters.dart';
import 'package:termui/termui.dart';

/// A button widget with hover elevation (floating shadow) and pressed radial gradient inkwell ripple animation.
class InkwellButton extends StatefulWidget implements MouseEventHandler {
  /// The label text.
  final String text;

  /// The click handler.
  final void Function() onPressed;

  /// The first color for the radial gradient.
  final Color color1;

  /// The second color for the radial gradient.
  final Color color2;

  /// The style of the label text.
  final Style textStyle;

  /// Optional width constraint.
  final int? width;

  /// Optional height constraint.
  final int? height;

  /// Creates a new [InkwellButton].
  InkwellButton({
    required this.text,
    required this.onPressed,
    this.color1 = CharmColors.charple,
    this.color2 = CharmColors.hazy,
    this.textStyle = const Style(
      foreground: Colors.white,
      modifiers: Modifier.bold,
    ),
    this.width,
    this.height,
    this.focusNode,
    this.autofocus = false,
    this.highlightBackground,
    this.highlightForeground,
    this.onFocusChange,
  });

  /// Called when the focus state of the button changes.
  final void Function(bool)? onFocusChange;

  /// The background color when the button is focused or hovered.
  /// If null, a lighter or darker shade of [color1] will be computed automatically.
  final Color? highlightBackground;

  /// The foreground color when the button is focused or hovered.
  /// If null, the default foreground color is used.
  final Color? highlightForeground;

  /// An optional external focus node.
  final FocusNode? focusNode;

  /// Automatically request focus on mount.
  final bool autofocus;

  // Keep a reference to the active state.
  InkwellButtonState? _state;

  /// Translates mouse interactions to update hover and pressed states.
  @override
  void handleMouseEvent(MouseEvent event, int localX, int localY) {
    _state?.handleMouseEvent(event, localX, localY);
  }

  @override
  State<InkwellButton> createState() {
    final state = InkwellButtonState();
    _state = state;
    return state;
  }
}

/// The state for an [InkwellButton].
class InkwellButtonState extends State<InkwellButton>
    with
        TuiAnimatedStateMixin<InkwellButton>,
        FocusableStateMixin<InkwellButton>
    implements MouseEventHandler {
  late final InkwellRippleEffect _ripple;

  @override
  bool get isWidgetFocused => widget.autofocus;

  @override
  String get focusNodeIdPrefix => 'inkwell_btn';

  bool _isHovered = false;
  bool _isPressed = false;
  int _lastWidth = 0;
  int _lastHeight = 0;

  /// Exposed for testing
  bool get isHovered => _isHovered;

  /// Exposed for testing
  bool get isPressed => _isPressed;

  /// Exposed for testing
  double get rippleProgress => _ripple.isVisible ? _ripple.progress : 0.0;

  /// Exposed for testing
  double get rippleCenterX => _ripple.triggerPoint?.x.toDouble() ?? 0.0;

  /// Exposed for testing
  double get rippleCenterY => _ripple.triggerPoint?.y.toDouble() ?? 0.0;

  bool _isInternalFocusNode = true;
  Timer? _keyboardActivationTimer;

  @override
  void initState() {
    super.initState();

    _ripple = InkwellRippleEffect(
      duration: const Duration(milliseconds: 200),
      rippleColor: widget.color2,
    );

    registerEffect(_ripple);

    // Override the auto-created focus node if one was provided.
    if (widget.focusNode != null) {
      focusNode.dispose();
      focusNode = widget.focusNode!;
      _isInternalFocusNode = false;
      ownsFocusNode = false;
    }
  }

  @override
  void didUpdateWidget(InkwellButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusNode != oldWidget.focusNode) {
      if (_isInternalFocusNode) {
        focusNode.dispose();
      }
      if (widget.focusNode != null) {
        focusNode = widget.focusNode!;
        _isInternalFocusNode = false;
        ownsFocusNode = false;
      } else {
        focusNode = FocusNode(id: '${focusNodeIdPrefix}_${widget.hashCode}');
        _isInternalFocusNode = true;
        ownsFocusNode = true;
      }
    }
  }

  @override
  void dispose() {
    _keyboardActivationTimer?.cancel();
    _keyboardActivationTimer = null;
    super.dispose();
  }

  /// Handles mouse interactions.
  @override
  void handleMouseEvent(MouseEvent event, int localX, int localY) {
    final resolvedWidth = widget.width ?? _lastWidth;
    final resolvedHeight = widget.height ?? _lastHeight;
    if (resolvedWidth <= 0 || resolvedHeight <= 0) return;

    final fallback = resolvedWidth < 2 || resolvedHeight < 2;
    final bodyW = fallback ? resolvedWidth : resolvedWidth - 1;
    final bodyH = fallback ? resolvedHeight : resolvedHeight - 1;

    final inBounds =
        localX >= 0 && localX < bodyW && localY >= 0 && localY < bodyH;

    if (event.type == MouseEventType.press) {
      if (inBounds) {
        focusNode.requestFocus();
        setState(() {
          _isPressed = true;
          _isHovered = false;

          final clickPoint = Point(localX, localY);
          triggerEffect(_ripple, clickPoint);
        });
      }
    } else if (event.type == MouseEventType.release) {
      if (_isPressed) {
        setState(() {
          _isPressed = false;
          reverseEffect(_ripple);
          if (inBounds) {
            _isHovered = true;
            widget.onPressed();
          } else {
            _isHovered = false;
          }
        });
      }
    } else if (event.type == MouseEventType.move ||
        event.type == MouseEventType.drag) {
      final oldHovered = _isHovered;
      _isHovered = inBounds && !_isPressed;
      if (_isHovered != oldHovered) {
        setState(() {});
      }
    }
  }

  void _render(Buffer buffer, Rect area) {
    final W = widget.width ?? area.width;
    final H = widget.height ?? area.height;
    _lastWidth = W;
    _lastHeight = H;

    if (W <= 0 || H <= 0) return;

    final bool hasFocus = focusNode.hasFocus;
    final bool isHighlighted = hasFocus || _isHovered;

    Color resolvedHighlightBg =
        widget.highlightBackground ?? _computeHighlightColor(widget.color1);
    final Color effectiveBg = isHighlighted
        ? resolvedHighlightBg
        : widget.color1;
    final Color effectiveFg =
        isHighlighted && widget.highlightForeground != null
        ? widget.highlightForeground!
        : (widget.textStyle.foreground ?? Colors.white);
    final baseStyle = Style(background: effectiveBg);

    // Clear rendering area with transparent cells first
    buffer.fillRect(
      Rect(0, 0, W, H),
      char: ' ',
      fg: 0,
      bg: 0,
      modifiers: Modifier.transparent,
    );

    if (W < 2 || H < 2) {
      _renderCompact(buffer, W, H, baseStyle, effectiveBg, effectiveFg);
      return;
    }

    // Body is always at (0, 0) in all states
    final int bodyWidth = W - 1;
    final int bodyHeight = H - 1;

    // Draw shadow if hovering (and not pressed)
    if (_isHovered && !_isPressed) {
      _paintHoverShadow(buffer, W, H);
    }

    // Paint baseline button cells (only spaces first)
    final bodyRect = Rect(0, 0, bodyWidth, bodyHeight);
    buffer.fillRect(
      bodyRect,
      char: ' ',
      fg: baseStyle.foreground?.argb ?? 0,
      bg: baseStyle.background?.argb ?? 0,
      modifiers: baseStyle.modifiers,
    );

    // Delegate overlay drawing to the animation mixin
    paintEffects(buffer, bodyRect, baseStyle);

    // Draw the label on top, adjusting foreground for contrast
    _paintLabel(
      buffer,
      bodyWidth: bodyWidth,
      bodyHeight: bodyHeight,
      baseStyle: baseStyle,
      effectiveFg: effectiveFg,
    );
  }

  void _renderCompact(
    Buffer buffer,
    int width,
    int height,
    Style baseStyle,
    Color effectiveBg,
    Color effectiveFg,
  ) {
    buffer.fillRect(
      Rect(0, 0, width, height),
      char: ' ',
      fg: 0,
      bg: effectiveBg.argb,
      modifiers: Modifier.none,
    );

    paintEffects(buffer, Rect(0, 0, width, height), baseStyle);

    if (widget.text.isEmpty) return;

    final textWidth = measureStringWidth(widget.text);
    final startX = max(0, (width - textWidth) ~/ 2);
    final textY = max(0, (height - 1) ~/ 2);

    // Ensure text contrast against possibly animated background
    final bgArgb = buffer.getBackground(startX, textY);
    final bgColor = bgArgb != 0 ? Color.argb(bgArgb) : effectiveBg;

    buffer.writeString(
      startX,
      textY,
      widget.text,
      widget.textStyle.merge(
        Style(background: bgColor, foreground: effectiveFg),
      ),
    );
  }

  void _paintHoverShadow(Buffer buffer, int width, int height) {
    const shadowStyle = Style(
      foreground: Color(64, 64, 64),
      modifiers: Modifier.dim,
    );
    final shadowFg = shadowStyle.foreground?.argb ?? 0;
    final shadowBg = shadowStyle.background?.argb ?? 0;
    // Rightmost column width - 1 (from row 1 to height - 2) draws '▐'
    for (var y = 1; y < height - 1; y++) {
      buffer.setAttributes(
        width - 1,
        y,
        char: '▐',
        fg: shadowFg,
        bg: shadowBg,
        modifiers: shadowStyle.modifiers,
      );
    }
    // Bottom row height - 1 (from column 1 to width - 1) draws '▄'
    for (var x = 1; x < width; x++) {
      buffer.setAttributes(
        x,
        height - 1,
        char: '▄',
        fg: shadowFg,
        bg: shadowBg,
        modifiers: shadowStyle.modifiers,
      );
    }
  }

  void _paintLabel(
    Buffer buffer, {
    required int bodyWidth,
    required int bodyHeight,
    required Style baseStyle,
    required Color effectiveFg,
  }) {
    if (widget.text.isEmpty || bodyHeight <= 0) return;

    final textWidth = measureStringWidth(widget.text);
    final textY = (bodyHeight - 1) ~/ 2;
    var bx = (bodyWidth - textWidth) ~/ 2;

    final baseResolvedTextStyle = widget.textStyle.merge(
      Style(foreground: effectiveFg),
    );
    final fgColor = baseResolvedTextStyle.foreground!;
    final baseFgLuminance =
        0.299 * fgColor.r + 0.587 * fgColor.g + 0.114 * fgColor.b;

    for (final char in widget.text.characters) {
      final charWidth = graphemeWidth(char);
      if (charWidth <= 0) continue;
      if (bx >= 0 && bx + charWidth <= bodyWidth) {
        _paintLabelCell(
          buffer,
          bx,
          textY,
          char,
          baseStyle,
          baseResolvedTextStyle,
          baseFgLuminance,
        );
      }
      bx += charWidth;
    }
  }

  void _paintLabelCell(
    Buffer buffer,
    int x,
    int y,
    String char,
    Style baseStyle,
    Style baseResolvedTextStyle,
    double baseFgLuminance,
  ) {
    final bgArgb = buffer.getBackground(x, y);
    final bgColor = bgArgb != 0
        ? Color.argb(bgArgb)
        : (baseStyle.background ?? const Color.argb(0));
    final bgLuminance =
        0.299 * bgColor.r + 0.587 * bgColor.g + 0.114 * bgColor.b;

    var resolvedTextStyle = baseResolvedTextStyle;
    final bothDark = baseFgLuminance < 110 && bgLuminance < 110;
    final bothLight = baseFgLuminance >= 110 && bgLuminance >= 110;
    if (bothDark) {
      final fg =
          widget.color1.r < 50 && widget.color1.g < 50 && widget.color1.b < 50
          ? Colors.white
          : widget.color1;
      resolvedTextStyle = widget.textStyle.merge(Style(foreground: fg));
    } else if (bothLight) {
      resolvedTextStyle = widget.textStyle.merge(
        const Style(foreground: Colors.black),
      );
    }

    var mergedModifiers =
        buffer.getModifiers(x, y) | resolvedTextStyle.modifiers;
    if ((resolvedTextStyle.modifiers & Modifier.transparent) == 0) {
      mergedModifiers &= ~Modifier.transparent;
    }

    buffer.setAttributes(
      x,
      y,
      char: char,
      fg: resolvedTextStyle.foreground?.argb ?? buffer.getForeground(x, y),
      bg: resolvedTextStyle.background?.argb ?? bgArgb,
      modifiers: mergedModifiers,
    );
  }

  @override
  Widget build(BuildContext context) {
    widget._state = this;
    return Focus(
      focusNode: focusNode,
      onKeyEvent: (event) {
        if (event.type == KeyType.character &&
            (event.key == ' ' || event.key == '\r' || event.key == '\n')) {
          triggerEffect(
            _ripple,
            Point((widget.width ?? 10) ~/ 2, (widget.height ?? 3) ~/ 2),
          );
          _keyboardActivationTimer?.cancel();
          _keyboardActivationTimer = Timer.periodic(
            TuiAnimationConfig.vsyncInterval,
            (timer) {
              if (!mounted) {
                timer.cancel();
                return;
              }
              if (_ripple.status == AnimationStatus.completed) {
                reverseEffect(_ripple);
                widget.onPressed();
                timer.cancel();
                _keyboardActivationTimer = null;
              } else if (!_ripple.isAnimating &&
                  _ripple.status != AnimationStatus.forward) {
                timer.cancel();
                _keyboardActivationTimer = null;
              }
            },
          );
          return true;
        }
        return false;
      },
      onFocusChange: (focused) {
        if (mounted) setState(() {});
        widget.onFocusChange?.call(focused);
      },
      child: _InkwellButtonRenderWidget(this),
    );
  }

  Color _computeHighlightColor(Color base) {
    final luminance = 0.299 * base.r + 0.587 * base.g + 0.114 * base.b;
    // If the base color is light, darken it. Otherwise, lighten it.
    if (luminance > 128) {
      return Color(
        max(0, base.r - 40),
        max(0, base.g - 40),
        max(0, base.b - 40),
      );
    } else {
      return Color(
        min(255, base.r + 40),
        min(255, base.g + 40),
        min(255, base.b + 40),
      );
    }
  }
}

class _InkwellButtonRenderWidget extends Widget {
  final InkwellButtonState state;
  const _InkwellButtonRenderWidget(this.state);

  @override
  Element createElement() => _InkwellButtonElement(this);
}

class _InkwellButtonElement extends Element {
  _InkwellButtonElement(_InkwellButtonRenderWidget super.widget);

  @override
  Size performLayout(BoxConstraints constraints) {
    final wWidget = widget as _InkwellButtonRenderWidget;
    final state = wWidget.state;
    final w =
        state.widget.width ??
        (constraints.maxWidth == BoxConstraints.infinity
            ? 0
            : constraints.maxWidth);
    final h =
        state.widget.height ??
        (constraints.maxHeight == BoxConstraints.infinity
            ? 0
            : constraints.maxHeight);
    state._lastWidth = w;
    state._lastHeight = h;
    return constraints.constrain(Size(w, h));
  }

  @override
  void performPaint(Buffer buffer, Offset offset) {
    final viewport = Viewport(
      buffer,
      Rect(offset.dx, offset.dy, size.width, size.height),
    );
    final wWidget = widget as _InkwellButtonRenderWidget;
    final state = wWidget.state;
    state._render(viewport, Rect(0, 0, size.width, size.height));
  }
}
