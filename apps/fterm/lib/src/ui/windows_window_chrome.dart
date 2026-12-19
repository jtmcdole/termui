import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../about/fterm_svg_baker.dart';

/// Compact vector `fterm` app emblem rendered on the leading (top-left) edge of
/// Windows integrated window chrome, replacing the native title bar icon and
/// opening the Win32 system menu on click or right-click.
final class WindowsAppIcon extends StatefulWidget {
  /// Icon glyph width and height in logical pixels (matches standard 16px Win32
  /// small titlebar icon).
  static const double iconSize = 16.0;

  /// Total slot height (matches the 28px tab bar height).
  final double height;

  /// Foreground color used for subtle hover feedback.
  final Color foreground;

  /// Invoked with the global bottom-left anchor offset when clicked or
  /// right-clicked to open the native Win32 system menu.
  final ValueChanged<Offset> onOpenWindowMenu;

  /// Creates a [WindowsAppIcon].
  const WindowsAppIcon({
    super.key,
    required this.foreground,
    required this.onOpenWindowMenu,
    this.height = 28.0,
  });

  @override
  State<WindowsAppIcon> createState() => _WindowsAppIconState();
}

final class _WindowsAppIconState extends State<WindowsAppIcon> {
  static final FtermLogoScene _scene = FtermLogoScene.fallback();
  bool _hovered = false;

  void _openMenu() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final anchor = box.localToGlobal(Offset(0, box.size.height));
    widget.onOpenWindowMenu(anchor);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Window menu',
    onTap: _openMenu,
    child: Tooltip(
      message: 'fterm',
      excludeFromSemantics: true,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _openMenu,
          onSecondaryTapUp: (_) => _openMenu(),
          child: ColoredBox(
            color: _hovered
                ? widget.foreground.withValues(alpha: 0.10)
                : Colors.transparent,
            child: SizedBox(
              height: widget.height,
              child: Padding(
                padding: const EdgeInsets.only(left: 8, right: 6),
                child: Center(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: const Size.square(WindowsAppIcon.iconSize),
                      painter: _WindowsAppIconPainter(scene: _scene),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

final class _WindowsAppIconPainter extends CustomPainter {
  static const double _viewBoxSize = 1024.0;
  final FtermLogoScene scene;

  const _WindowsAppIconPainter({required this.scene});

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / _viewBoxSize;
    canvas.save();
    canvas.scale(scale, scale);

    final squircle = RRect.fromRectAndRadius(
      const Rect.fromLTWH(0, 0, _viewBoxSize, _viewBoxSize),
      const Radius.circular(228),
    );
    final bgShader = ui.Gradient.linear(
      const Offset(140, 40),
      const Offset(884, 984),
      scene.bgStops,
      const [0.0, 0.5, 1.0],
    );
    canvas.drawRRect(squircle, Paint()..shader = bgShader);

    final rimRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(20, 20, 984, 984),
      const Radius.circular(210),
    );
    final rimShader = ui.Gradient.linear(
      const Offset(512, 0),
      const Offset(512, 1024),
      scene.rimStops,
      const [0.0, 0.45, 1.0],
    );
    canvas.drawRRect(
      rimRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 36
        ..shader = rimShader,
    );

    final fShader = ui.Gradient.linear(
      const Offset(330, 220),
      const Offset(270, 800),
      scene.fStops,
    );
    final stemPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 104
      ..shader = fShader;
    canvas.drawPath(scene.fStemPath, stemPaint);

    final crossbarPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 94
      ..shader = fShader;
    canvas.drawPath(scene.fCrossbarPath, crossbarPaint);

    final gtShader = ui.Gradient.linear(
      const Offset(570, 360),
      const Offset(810, 660),
      scene.gtStops,
      const [0.0, 0.55, 1.0],
    );
    final gtPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 104
      ..shader = gtShader;
    canvas.drawPath(scene.promptChevronPath, gtPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_WindowsAppIconPainter oldDelegate) =>
      oldDelegate.scene != scene;
}

/// Standard Windows Fluent caption button cluster (`Minimize`,
/// `Maximize`/`Restore Down`, `Close`) rendered inside `fterm`'s integrated
/// 28px tab bar on Windows desktop.
final class WindowsCaptionButtons extends StatelessWidget {
  /// Standard Windows caption button width in logical pixels (46 DIP).
  static const double buttonWidth = 46.0;

  /// Windows Fluent close button hover fill (`#C42B1C`).
  static const Color closeHoverColor = Color(0xFFC42B1C);

  /// Windows Fluent close button pressed fill (`90%` `#C42B1C`).
  static const Color closePressedColor = Color(0xE6C42B1C);

  /// Whether the native window is currently maximized.
  final bool maximized;

  /// Whether the native window currently has OS input focus.
  final bool focused;

  /// Foreground icon tint color matching the active terminal theme.
  final Color foreground;

  /// Button height (matches the 28px tab bar height).
  final double height;

  /// Invoked when the minimize button is clicked.
  final VoidCallback onMinimize;

  /// Invoked when the maximize / restore button is clicked.
  final VoidCallback onMaximizeToggle;

  /// Invoked when the close button is clicked.
  final VoidCallback onClose;

  /// Creates a [WindowsCaptionButtons] cluster.
  const WindowsCaptionButtons({
    super.key,
    required this.maximized,
    required this.focused,
    required this.foreground,
    this.height = 28.0,
    required this.onMinimize,
    required this.onMaximizeToggle,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: .min,
    children: [
      _WindowsCaptionButton(
        key: const ValueKey('fterm-window-btn-minimize'),
        kind: _WindowsCaptionGlyphKind.minimize,
        label: 'Minimize',
        focused: focused,
        foreground: foreground,
        height: height,
        isClose: false,
        onPressed: onMinimize,
      ),
      _WindowsCaptionButton(
        key: const ValueKey('fterm-window-btn-maximize'),
        kind: maximized
            ? _WindowsCaptionGlyphKind.restore
            : _WindowsCaptionGlyphKind.maximize,
        label: maximized ? 'Restore Down' : 'Maximize',
        focused: focused,
        foreground: foreground,
        height: height,
        isClose: false,
        onPressed: onMaximizeToggle,
      ),
      _WindowsCaptionButton(
        key: const ValueKey('fterm-window-btn-close'),
        kind: _WindowsCaptionGlyphKind.close,
        label: 'Close',
        focused: focused,
        foreground: foreground,
        height: height,
        isClose: true,
        onPressed: onClose,
      ),
    ],
  );
}

enum _WindowsCaptionGlyphKind { minimize, maximize, restore, close }

final class _WindowsCaptionButton extends StatefulWidget {
  final _WindowsCaptionGlyphKind kind;
  final String label;
  final bool focused;
  final Color foreground;
  final double height;
  final bool isClose;
  final VoidCallback onPressed;

  const _WindowsCaptionButton({
    super.key,
    required this.kind,
    required this.label,
    required this.focused,
    required this.foreground,
    required this.height,
    required this.isClose,
    required this.onPressed,
  });

  @override
  State<_WindowsCaptionButton> createState() => _WindowsCaptionButtonState();
}

final class _WindowsCaptionButtonState extends State<_WindowsCaptionButton> {
  bool _hovered = false;
  bool _pressed = false;

  Color _backgroundColor() {
    if (widget.isClose) {
      if (_pressed) return WindowsCaptionButtons.closePressedColor;
      if (_hovered) return WindowsCaptionButtons.closeHoverColor;
      return Colors.transparent;
    }
    if (_pressed) return widget.foreground.withValues(alpha: 0.16);
    if (_hovered) return widget.foreground.withValues(alpha: 0.10);
    return Colors.transparent;
  }

  Color _glyphColor() {
    if (widget.isClose && (_hovered || _pressed)) {
      return Colors.white;
    }
    if (_hovered || _pressed) {
      return widget.foreground;
    }
    return widget.foreground.withValues(alpha: widget.focused ? 0.86 : 0.42);
  }

  @override
  Widget build(BuildContext context) {
    final bg = _backgroundColor();
    final glyph = _glyphColor();

    return Semantics(
      button: true,
      label: widget.label,
      onTap: widget.onPressed,
      child: Tooltip(
        message: widget.label,
        excludeFromSemantics: true,
        waitDuration: const Duration(milliseconds: 500),
        child: MouseRegion(
          cursor: SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() {
            _hovered = false;
            _pressed = false;
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) {
              if (_pressed) {
                setState(() => _pressed = false);
              }
              widget.onPressed();
            },
            onTapCancel: () {
              if (_pressed) {
                setState(() => _pressed = false);
              }
            },
            child: ColoredBox(
              color: bg,
              child: SizedBox(
                width: WindowsCaptionButtons.buttonWidth,
                height: widget.height,
                child: Center(
                  child: CustomPaint(
                    size: const Size(10, 10),
                    painter: _WindowsCaptionGlyphPainter(
                      kind: widget.kind,
                      color: glyph,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _WindowsCaptionGlyphPainter extends CustomPainter {
  final _WindowsCaptionGlyphKind kind;
  final Color color;

  const _WindowsCaptionGlyphPainter({required this.kind, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;

    switch (kind) {
      case _WindowsCaptionGlyphKind.minimize:
        canvas.drawLine(const Offset(0.5, 5.0), const Offset(9.5, 5.0), paint);
      case _WindowsCaptionGlyphKind.maximize:
        canvas.drawRect(const Rect.fromLTRB(0.5, 0.5, 9.5, 9.5), paint);
      case _WindowsCaptionGlyphKind.restore:
        canvas.drawRect(const Rect.fromLTRB(0.5, 2.5, 7.5, 9.5), paint);
        final back = Path()
          ..moveTo(2.5, 2.5)
          ..lineTo(2.5, 0.5)
          ..lineTo(9.5, 0.5)
          ..lineTo(9.5, 7.5)
          ..lineTo(7.5, 7.5);
        canvas.drawPath(back, paint);
      case _WindowsCaptionGlyphKind.close:
        canvas.drawLine(const Offset(0.5, 0.5), const Offset(9.5, 9.5), paint);
        canvas.drawLine(const Offset(9.5, 0.5), const Offset(0.5, 9.5), paint);
    }
  }

  @override
  bool shouldRepaint(_WindowsCaptionGlyphPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.color != color;
}
