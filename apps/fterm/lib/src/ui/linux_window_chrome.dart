import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Standard caption buttons rendered in Linux integrated window chrome.
enum LinuxWindowButton {
  /// Iconifies / minimizes the window.
  minimize,

  /// Toggles between maximized and restored window states.
  maximize,

  /// Closes the window.
  close,
}

/// Parsed GTK `gtk-decoration-layout` button arrangement (`leading:trailing`).
@immutable
final class LinuxDecorationLayout {
  /// Default KDE/Windows-style right-aligned layout used when GTK omits a value.
  static const LinuxDecorationLayout defaultLayout = LinuxDecorationLayout(
    leading: <LinuxWindowButton>[],
    trailing: <LinuxWindowButton>[
      LinuxWindowButton.minimize,
      LinuxWindowButton.maximize,
      LinuxWindowButton.close,
    ],
  );

  /// Buttons placed on the leading (left) edge of the title bar.
  final List<LinuxWindowButton> leading;

  /// Buttons placed on the trailing (right) edge of the title bar.
  final List<LinuxWindowButton> trailing;

  /// Creates an immutable [LinuxDecorationLayout].
  const LinuxDecorationLayout({required this.leading, required this.trailing});

  /// Parses GTK's `gtk-decoration-layout` string (for example
  /// `icon:minimize,maximize,close` or `close,minimize,maximize:`).
  ///
  /// Returns [defaultLayout] only when [raw] is `null`. An explicit empty or
  /// colon-only value (such as `":"`) preserves zero buttons for tiling WMs.
  static LinuxDecorationLayout parse(String? raw) {
    if (raw == null) return defaultLayout;
    final colon = raw.indexOf(':');
    final leftRaw = colon >= 0 ? raw.substring(0, colon) : raw;
    final rightRaw = colon >= 0 ? raw.substring(colon + 1) : '';
    final seen = <LinuxWindowButton>{};
    return LinuxDecorationLayout(
      leading: _parseSide(leftRaw, seen),
      trailing: _parseSide(rightRaw, seen),
    );
  }

  static List<LinuxWindowButton> _parseSide(
    String rawSide,
    Set<LinuxWindowButton> seen,
  ) {
    final result = <LinuxWindowButton>[];
    for (final token in rawSide.split(',')) {
      final button = switch (token.trim().toLowerCase()) {
        'minimize' => LinuxWindowButton.minimize,
        'maximize' => LinuxWindowButton.maximize,
        'close' => LinuxWindowButton.close,
        _ => null,
      };
      if (button != null && seen.add(button)) {
        result.add(button);
      }
    }
    return List<LinuxWindowButton>.unmodifiable(result);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LinuxDecorationLayout &&
          _listEquals(leading, other.leading) &&
          _listEquals(trailing, other.trailing);

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(leading), Object.hashAll(trailing));

  static bool _listEquals(
    List<LinuxWindowButton> a,
    List<LinuxWindowButton> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Compact Linux caption button group (`minimize`, `maximize`/`restore`,
/// `close`) styled to blend into `fterm`'s tab bar chrome.
final class LinuxWindowControlButtons extends StatelessWidget {
  /// Ordered buttons to display in this cluster.
  final List<LinuxWindowButton> buttons;

  /// Whether the native window is currently maximized.
  final bool maximized;

  /// Foreground icon tint color.
  final Color foreground;

  /// Hover highlight background used for the close button.
  final Color closeHoverBackground;

  /// Button height (matches the tab bar height).
  final double height;

  /// Invoked when the minimize button is pressed.
  final VoidCallback onMinimize;

  /// Invoked when the maximize/restore button is pressed.
  final VoidCallback onMaximizeToggle;

  /// Invoked when the close button is pressed.
  final VoidCallback onClose;

  /// Creates [LinuxWindowControlButtons].
  const LinuxWindowControlButtons({
    super.key,
    required this.buttons,
    required this.maximized,
    required this.foreground,
    required this.closeHoverBackground,
    required this.height,
    required this.onMinimize,
    required this.onMaximizeToggle,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [for (final button in buttons) _buildButton(button)],
    );
  }

  /// Returns a contrasting glyph color for a hovered close button over
  /// [background].
  static Color closeHoverForegroundFor(Color background) =>
      ThemeData.estimateBrightnessForColor(background) == .dark
      ? Colors.white
      : const Color(0xFF111111);

  Widget _buildButton(LinuxWindowButton button) => switch (button) {
    LinuxWindowButton.minimize => _LinuxCaptionButton(
      key: const ValueKey('fterm-window-btn-minimize'),
      tooltip: 'Minimize',
      kind: _CaptionGlyphKind.minimize,
      foreground: foreground,
      hoverBackground: foreground.withValues(alpha: 0.12),
      hoverForeground: foreground,
      height: height,
      onPressed: onMinimize,
    ),
    LinuxWindowButton.maximize => _LinuxCaptionButton(
      key: const ValueKey('fterm-window-btn-maximize'),
      tooltip: maximized ? 'Restore' : 'Maximize',
      kind: maximized ? _CaptionGlyphKind.restore : _CaptionGlyphKind.maximize,
      foreground: foreground,
      hoverBackground: foreground.withValues(alpha: 0.12),
      hoverForeground: foreground,
      height: height,
      onPressed: onMaximizeToggle,
    ),
    LinuxWindowButton.close => _LinuxCaptionButton(
      key: const ValueKey('fterm-window-btn-close'),
      tooltip: 'Close',
      kind: _CaptionGlyphKind.close,
      foreground: foreground,
      hoverBackground: closeHoverBackground,
      hoverForeground: closeHoverForegroundFor(closeHoverBackground),
      height: height,
      onPressed: onClose,
    ),
  };
}

enum _CaptionGlyphKind { minimize, maximize, restore, close }

final class _LinuxCaptionButton extends StatefulWidget {
  final String tooltip;
  final _CaptionGlyphKind kind;
  final Color foreground;
  final Color hoverBackground;
  final Color hoverForeground;
  final double height;
  final VoidCallback onPressed;

  const _LinuxCaptionButton({
    super.key,
    required this.tooltip,
    required this.kind,
    required this.foreground,
    required this.hoverBackground,
    required this.hoverForeground,
    required this.height,
    required this.onPressed,
  });

  @override
  State<_LinuxCaptionButton> createState() => _LinuxCaptionButtonState();
}

final class _LinuxCaptionButtonState extends State<_LinuxCaptionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final glyphColor = _hovered
        ? widget.hoverForeground
        : widget.foreground.withValues(alpha: 0.78);
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        excludeFromSemantics: true,
        waitDuration: const Duration(milliseconds: 500),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: SizedBox(
              width: 32.0,
              height: widget.height,
              child: ColoredBox(
                color: _hovered ? widget.hoverBackground : Colors.transparent,
                child: Center(
                  child: CustomPaint(
                    size: const Size.square(10.0),
                    painter: _WindowCaptionGlyphPainter(
                      kind: widget.kind,
                      color: glyphColor,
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

final class _WindowCaptionGlyphPainter extends CustomPainter {
  final _CaptionGlyphKind kind;
  final Color color;

  const _WindowCaptionGlyphPainter({required this.kind, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.miter;
    switch (kind) {
      case _CaptionGlyphKind.minimize:
        final y = size.height * 0.55;
        canvas.drawLine(Offset(1.0, y), Offset(size.width - 1.0, y), paint);
      case _CaptionGlyphKind.maximize:
        canvas.drawRect(
          Rect.fromLTRB(1.0, 1.0, size.width - 1.0, size.height - 1.0),
          paint,
        );
      case _CaptionGlyphKind.restore:
        final front = Rect.fromLTRB(
          1.0,
          3.0,
          size.width - 3.0,
          size.height - 1.0,
        );
        canvas.drawRect(front, paint);
        final backPath = Path()
          ..moveTo(3.0, 3.0)
          ..lineTo(3.0, 1.0)
          ..lineTo(size.width - 1.0, 1.0)
          ..lineTo(size.width - 1.0, size.height - 3.0)
          ..lineTo(size.width - 3.0, size.height - 3.0);
        canvas.drawPath(backPath, paint);
      case _CaptionGlyphKind.close:
        canvas.drawLine(
          const Offset(1.5, 1.5),
          Offset(size.width - 1.5, size.height - 1.5),
          paint,
        );
        canvas.drawLine(
          Offset(size.width - 1.5, 1.5),
          Offset(1.5, size.height - 1.5),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(_WindowCaptionGlyphPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.color != color;
}

/// Invisible perimeter hit-test strips that initiate native GTK/Wayland window
/// resizes on borderless (`gtk_window_set_decorated(FALSE)`) Linux windows.
final class LinuxWindowResizeBorders extends StatelessWidget {
  /// Thickness of the straight N/S/E/W edge resize strips in logical pixels.
  static const double edgeThickness = 4.0;

  /// Size of the NW/NE/SW/SE corner resize squares in logical pixels.
  static const double cornerThickness = 8.0;

  /// Callback invoked with one of `n`, `s`, `e`, `w`, `ne`, `nw`, `se`, `sw`.
  final void Function(String edge) onStartResize;

  /// Creates [LinuxWindowResizeBorders].
  const LinuxWindowResizeBorders({super.key, required this.onStartResize});

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      // Straight edges
      Positioned(
        top: 0,
        left: cornerThickness,
        right: cornerThickness,
        height: edgeThickness,
        child: _buildHandle('n', SystemMouseCursors.resizeUp),
      ),
      Positioned(
        bottom: 0,
        left: cornerThickness,
        right: cornerThickness,
        height: edgeThickness,
        child: _buildHandle('s', SystemMouseCursors.resizeDown),
      ),
      Positioned(
        left: 0,
        top: cornerThickness,
        bottom: cornerThickness,
        width: edgeThickness,
        child: _buildHandle('w', SystemMouseCursors.resizeLeft),
      ),
      Positioned(
        right: 0,
        top: cornerThickness,
        bottom: cornerThickness,
        width: edgeThickness,
        child: _buildHandle('e', SystemMouseCursors.resizeRight),
      ),
      // Corners
      Positioned(
        top: 0,
        left: 0,
        width: cornerThickness,
        height: cornerThickness,
        child: _buildHandle('nw', SystemMouseCursors.resizeUpLeft),
      ),
      Positioned(
        top: 0,
        right: 0,
        width: cornerThickness,
        height: cornerThickness,
        child: _buildHandle('ne', SystemMouseCursors.resizeUpRight),
      ),
      Positioned(
        bottom: 0,
        left: 0,
        width: cornerThickness,
        height: cornerThickness,
        child: _buildHandle('sw', SystemMouseCursors.resizeDownLeft),
      ),
      Positioned(
        bottom: 0,
        right: 0,
        width: cornerThickness,
        height: cornerThickness,
        child: _buildHandle('se', SystemMouseCursors.resizeDownRight),
      ),
    ],
  );

  Widget _buildHandle(String edge, MouseCursor cursor) => MouseRegion(
    key: ValueKey('fterm-resize-edge-$edge'),
    cursor: cursor,
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (event.buttons == kPrimaryMouseButton) {
          onStartResize(edge);
        }
      },
    ),
  );
}
