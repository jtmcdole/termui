import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../font_loader.dart';
import '../../workspace/tab_color_palette.dart';
import '../fterm_overlays.dart';
import 'settings_primitives.dart';

/// Channel input representation for [BlenderColorPicker].
enum BlenderColorPickerMode {
  /// Red, Green, Blue, and Alpha channels in `0.000..1.000`.
  rgb,

  /// Hue, Saturation, Value, and Alpha channels in `0.000..1.000`.
  hsv,
}

/// Blender-inspired HSV/RGB color wheel, vertical value bar, stacked numeric
/// fill sliders (including optional Alpha), and live `#RRGGBB` / `#AARRGGBB`
/// hex editor.
final class BlenderColorPicker extends StatefulWidget {
  /// Current packed 32-bit ARGB color (`0xAARRGGBB`).
  final int argb;

  /// Callback emitted whenever the user adjusts the wheel, sliders, or hex box.
  final ValueChanged<int> onChanged;

  /// Active Settings overlay color palette.
  final FtermOverlayPalette palette;

  /// Initial slider mode (`hsv` matches Blender's default).
  final BlenderColorPickerMode initialMode;

  /// Creates a [BlenderColorPicker].
  const BlenderColorPicker({
    super.key,
    required this.argb,
    required this.onChanged,
    required this.palette,
    this.initialMode = .hsv,
  });

  @override
  State<BlenderColorPicker> createState() => _BlenderColorPickerState();
}

final class _BlenderColorPickerState extends State<BlenderColorPicker> {
  late BlenderColorPickerMode _mode;
  late double _hue; // 0.0..1.0 (turns)
  late double _sat; // 0.0..1.0
  late double _val; // 0.0..1.0
  late double _alpha; // 0.0..1.0
  late final TextEditingController _hexCtrl;
  final FocusNode _hexFocus = FocusNode(debugLabel: 'blender-picker-hex');
  String? _hexError;
  int? _lastEmittedHexArgb;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _hexCtrl = TextEditingController();
    _syncFromArgb(widget.argb, updateHex: true);
    _hexFocus.addListener(_onHexFocusChanged);
  }

  @override
  void didUpdateWidget(BlenderColorPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.argb != widget.argb && widget.argb != _currentArgb) {
      final fromHexInput = widget.argb == _lastEmittedHexArgb;
      if (!fromHexInput) {
        _lastEmittedHexArgb = null;
      }
      _syncFromArgb(widget.argb, updateHex: !fromHexInput);
    }
  }

  @override
  void dispose() {
    _hexFocus
      ..removeListener(_onHexFocusChanged)
      ..dispose();
    _hexCtrl.dispose();
    super.dispose();
  }

  int get _currentArgb {
    final c = HSVColor.fromAHSV(_alpha, _hue * 360.0, _sat, _val).toColor();
    return c.toARGB32();
  }

  void _syncFromArgb(int argb, {required bool updateHex}) {
    final hsv = HSVColor.fromColor(Color(argb));
    // Preserve hue when saturation or value hits zero so dragging back doesn't
    // snap hue to red unexpectedly.
    if (hsv.saturation > 1e-4 && hsv.value > 1e-4) {
      _hue = (hsv.hue / 360.0).clamp(0.0, 1.0);
    } else if (_hexCtrl.text.isEmpty) {
      _hue = (hsv.hue / 360.0).clamp(0.0, 1.0);
    }
    _sat = hsv.saturation.clamp(0.0, 1.0);
    _val = hsv.value.clamp(0.0, 1.0);
    _alpha = hsv.alpha.clamp(0.0, 1.0);
    if (updateHex) {
      _hexCtrl.text = TabColorPalette.formatHexColor(argb);
      _hexError = null;
    }
  }

  void _onHexFocusChanged() {
    if (!_hexFocus.hasFocus && mounted) {
      _lastEmittedHexArgb = null;
      setState(() {
        _hexCtrl.text = TabColorPalette.formatHexColor(_currentArgb);
        _hexError = null;
      });
    }
  }

  void _emitHsv({double? hue, double? sat, double? val, double? alpha}) {
    _lastEmittedHexArgb = null;
    setState(() {
      if (hue != null) _hue = hue.clamp(0.0, 1.0);
      if (sat != null) _sat = sat.clamp(0.0, 1.0);
      if (val != null) _val = val.clamp(0.0, 1.0);
      if (alpha != null) _alpha = alpha.clamp(0.0, 1.0);
      final nextArgb = _currentArgb;
      _hexCtrl.text = TabColorPalette.formatHexColor(nextArgb);
      _hexError = null;
      widget.onChanged(nextArgb);
    });
  }

  void _emitRgb({double? r, double? g, double? b, double? alpha}) {
    _lastEmittedHexArgb = null;
    final current = Color(_currentArgb);
    final nextColor = Color.from(
      alpha: (alpha ?? _alpha).clamp(0.0, 1.0),
      red: (r ?? current.r).clamp(0.0, 1.0),
      green: (g ?? current.g).clamp(0.0, 1.0),
      blue: (b ?? current.b).clamp(0.0, 1.0),
    );
    final nextArgb = nextColor.toARGB32();
    setState(() {
      _syncFromArgb(nextArgb, updateHex: true);
      widget.onChanged(nextArgb);
    });
  }

  void _onHexChanged(String raw) {
    final parsed = TabColorPalette.tryParseHexColor(raw);
    if (parsed == null) {
      setState(() => _hexError = 'Use #RRGGBB or #AARRGGBB');
      return;
    }
    _lastEmittedHexArgb = parsed;
    setState(() {
      _syncFromArgb(parsed, updateHex: false);
      _hexError = null;
      widget.onChanged(parsed);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final currentArgb = _currentArgb;
    final currentColor = Color(currentArgb);

    final wheelSection = SizedBox(
      width: 178,
      height: 152,
      child: Row(
        crossAxisAlignment: .stretch,
        children: [
          Center(
            child: _BlenderHsvWheel(
              key: const ValueKey('blender-picker-wheel'),
              hue: _hue,
              saturation: _sat,
              value: _val,
              borderColor: p.border,
              onChanged: (hue, sat) => _emitHsv(hue: hue, sat: sat),
            ),
          ),
          const SizedBox(width: 10),
          _BlenderValueBar(
            key: const ValueKey('blender-picker-value-bar'),
            value: _val,
            topColor: HSVColor.fromAHSV(1.0, _hue * 360.0, _sat, 1.0).toColor(),
            borderColor: p.border,
            onChanged: (val) => _emitHsv(val: val),
          ),
        ],
      ),
    );

    final controlsSection = Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        BlenderSegmentedControl<BlenderColorPickerMode>(
          value: _mode,
          palette: p,
          options: const <BlenderSegmentedOption<BlenderColorPickerMode>>[
            BlenderSegmentedOption<BlenderColorPickerMode>(
              value: .rgb,
              label: 'RGB',
              key: ValueKey('blender-picker-mode-rgb'),
            ),
            BlenderSegmentedOption<BlenderColorPickerMode>(
              value: .hsv,
              label: 'HSV',
              key: ValueKey('blender-picker-mode-hsv'),
            ),
          ],
          onChanged: (mode) => setState(() => _mode = mode),
        ),
        const SizedBox(height: 6),
        _BlenderChannelStack(
          palette: p,
          channels: _mode == .hsv
              ? <_ChannelSpec>[
                  (
                    key: const ValueKey('blender-slider-hue'),
                    label: 'Hue',
                    value: _hue,
                    onChanged: (v) => _emitHsv(hue: v),
                  ),
                  (
                    key: const ValueKey('blender-slider-saturation'),
                    label: 'Saturation',
                    value: _sat,
                    onChanged: (v) => _emitHsv(sat: v),
                  ),
                  (
                    key: const ValueKey('blender-slider-value'),
                    label: 'Value',
                    value: _val,
                    onChanged: (v) => _emitHsv(val: v),
                  ),
                  (
                    key: const ValueKey('blender-slider-alpha'),
                    label: 'Alpha',
                    value: _alpha,
                    onChanged: (v) => _emitHsv(alpha: v),
                  ),
                ]
              : <_ChannelSpec>[
                  (
                    key: const ValueKey('blender-slider-red'),
                    label: 'Red',
                    value: currentColor.r,
                    onChanged: (v) => _emitRgb(r: v),
                  ),
                  (
                    key: const ValueKey('blender-slider-green'),
                    label: 'Green',
                    value: currentColor.g,
                    onChanged: (v) => _emitRgb(g: v),
                  ),
                  (
                    key: const ValueKey('blender-slider-blue'),
                    label: 'Blue',
                    value: currentColor.b,
                    onChanged: (v) => _emitRgb(b: v),
                  ),
                  (
                    key: const ValueKey('blender-slider-alpha'),
                    label: 'Alpha',
                    value: _alpha,
                    onChanged: (v) => _emitRgb(alpha: v),
                  ),
                ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text('Hex', style: TextStyle(color: p.muted, fontSize: 11)),
            const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: 26,
                child: TextField(
                  key: const ValueKey('blender-picker-hex-field'),
                  controller: _hexCtrl,
                  focusNode: _hexFocus,
                  onChanged: _onHexChanged,
                  style: TextStyle(
                    color: p.foreground,
                    fontSize: 11,
                    fontFamily: castPrimaryFontFamily,
                  ),
                  decoration: blenderInputDecoration(
                    palette: p,
                    hintText: '#RRGGBB',
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            ColorSwatchPreview(
              key: const ValueKey('blender-picker-preview'),
              color: currentColor,
              borderColor: p.border,
              size: 26,
              borderRadius: 4,
            ),
          ],
        ),
        if (_hexError case final err?) ...[
          const SizedBox(height: 4),
          Text(err, style: TextStyle(color: p.danger, fontSize: 10)),
        ],
      ],
    );

    return LayoutBuilder(
      builder: (_, constraints) {
        if (constraints.maxWidth >= 390) {
          return Row(
            crossAxisAlignment: .start,
            children: [
              wheelSection,
              const SizedBox(width: 14),
              Expanded(child: controlsSection),
            ],
          );
        }
        return Column(
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          children: [
            Center(child: wheelSection),
            const SizedBox(height: 8),
            controlsSection,
          ],
        );
      },
    );
  }
}

typedef _ChannelSpec = ({
  Key key,
  String label,
  double value,
  ValueChanged<double> onChanged,
});

/// Checkerboard-backed color swatch preview that makes optional ARGB alpha
/// translucency immediately visible.
final class ColorSwatchPreview extends StatelessWidget {
  /// Color (including alpha) painted over the checkerboard.
  final Color color;

  /// Outline border color.
  final Color borderColor;

  /// Square width and height in logical pixels.
  final double size;

  /// Corner radius in logical pixels.
  final double borderRadius;

  /// Optional centered overlay child (such as a checkmark icon).
  final Widget? child;

  /// Creates a checkerboard-backed swatch preview.
  const ColorSwatchPreview({
    super.key,
    required this.color,
    required this.borderColor,
    this.size = 20,
    this.borderRadius = 4,
    this.child,
  });

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: .circular(borderRadius),
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: .circular(borderRadius),
        border: .all(color: borderColor),
      ),
      child: CustomPaint(
        painter: _CheckerboardColorPainter(color: color),
        child: child,
      ),
    ),
  );
}

final class _CheckerboardColorPainter extends CustomPainter {
  final Color color;

  const _CheckerboardColorPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a < 0.999) {
      const cell = 5.0;
      final light = Paint()..color = const Color(0xFFCCCCCC);
      final dark = Paint()..color = const Color(0xFF888888);
      for (var y = 0.0; y < size.height; y += cell) {
        for (var x = 0.0; x < size.width; x += cell) {
          final isEven = (((x / cell).floor() + (y / cell).floor()) & 1) == 0;
          canvas.drawRect(
            Rect.fromLTWH(
              x,
              y,
              math.min(cell, size.width - x),
              math.min(cell, size.height - y),
            ),
            isEven ? light : dark,
          );
        }
      }
    }
    canvas.drawRect(Offset.zero & size, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_CheckerboardColorPainter oldDelegate) =>
      oldDelegate.color != color;
}

final class _BlenderHsvWheel extends StatelessWidget {
  static const double _diameter = 148.0;

  final double hue;
  final double saturation;
  final double value;
  final Color borderColor;
  final void Function(double hue, double saturation) onChanged;

  const _BlenderHsvWheel({
    super.key,
    required this.hue,
    required this.saturation,
    required this.value,
    required this.borderColor,
    required this.onChanged,
  });

  void _updateFromLocal(Offset local) {
    const radius = _diameter / 2.0;
    final dx = local.dx - radius;
    final dy = local.dy - radius;
    final dist = math.sqrt(dx * dx + dy * dy);
    final sat = (dist / radius).clamp(0.0, 1.0);
    // Match Blender wheel orientation: Red at bottom (+90 deg), Yellow
    // bottom-left (+150 deg), Green top-left (+210 deg), Cyan top (+270 deg),
    // Blue top-right (+330 deg), Magenta bottom-right (+30 deg).
    final angleDeg = math.atan2(dy, dx) * 180.0 / math.pi;
    final normalizedHue = (((angleDeg - 90.0) % 360.0) + 360.0) % 360.0;
    onChanged(normalizedHue / 360.0, sat);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: .opaque,
    onPanDown: (details) => _updateFromLocal(details.localPosition),
    onPanUpdate: (details) => _updateFromLocal(details.localPosition),
    child: SizedBox(
      width: _diameter,
      height: _diameter,
      child: Stack(
        fit: .expand,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              painter: _HsvWheelBackgroundPainter(
                value: value,
                borderColor: borderColor,
              ),
            ),
          ),
          CustomPaint(
            painter: _HsvWheelHandlePainter(hue: hue, saturation: saturation),
          ),
        ],
      ),
    ),
  );
}

final class _HsvWheelBackgroundPainter extends CustomPainter {
  final double value;
  final Color borderColor;

  const _HsvWheelBackgroundPainter({
    required this.value,
    required this.borderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) / 2.0;
    final center = Offset(size.width / 2.0, size.height / 2.0);
    final rect = Rect.fromCircle(center: center, radius: radius);

    // 13 stops (every 30 deg from hue 270 deg) hit all six 60-deg HSV vertices
    // so primaries and secondaries match tapped HSV colors without clipping.
    final sweepColors = <Color>[
      for (var i = 0; i <= 12; i++)
        HSVColor.fromAHSV(
          1.0,
          ((i * 30.0) + 270.0) % 360.0,
          1.0,
          value,
        ).toColor(),
    ];
    final huePaint = Paint()
      ..shader = SweepGradient(colors: sweepColors).createShader(rect);
    canvas.drawCircle(center, radius, huePaint);

    final centerGray = Color.from(
      alpha: 1.0,
      red: value,
      green: value,
      blue: value,
    );
    final satPaint = Paint()
      ..shader = RadialGradient(
        colors: <Color>[centerGray, centerGray.withValues(alpha: 0.0)],
      ).createShader(rect);
    canvas.drawCircle(center, radius, satPaint);

    canvas.drawCircle(
      center,
      radius - 0.5,
      Paint()
        ..color = borderColor
        ..style = .stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(_HsvWheelBackgroundPainter oldDelegate) =>
      oldDelegate.value != value || oldDelegate.borderColor != borderColor;
}

final class _HsvWheelHandlePainter extends CustomPainter {
  final double hue;
  final double saturation;

  const _HsvWheelHandlePainter({required this.hue, required this.saturation});

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) / 2.0;
    final center = Offset(size.width / 2.0, size.height / 2.0);
    final angleRad = ((hue * 360.0) + 90.0) * math.pi / 180.0;
    final handleOffset = Offset(
      center.dx + math.cos(angleRad) * saturation * (radius - 4.0),
      center.dy + math.sin(angleRad) * saturation * (radius - 4.0),
    );
    canvas.drawCircle(
      handleOffset,
      5.5,
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.drawCircle(
      handleOffset,
      5.5,
      Paint()
        ..color = const Color(0xCC000000)
        ..style = .stroke
        ..strokeWidth = 1.25,
    );
  }

  @override
  bool shouldRepaint(_HsvWheelHandlePainter oldDelegate) =>
      oldDelegate.hue != hue || oldDelegate.saturation != saturation;
}

final class _BlenderValueBar extends StatelessWidget {
  static const double _width = 18.0;

  final double value;
  final Color topColor;
  final Color borderColor;
  final ValueChanged<double> onChanged;

  const _BlenderValueBar({
    super.key,
    required this.value,
    required this.topColor,
    required this.borderColor,
    required this.onChanged,
  });

  void _updateFromDy(double dy, double height) {
    if (height <= 0) return;
    onChanged((1.0 - (dy / height)).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      final height = constraints.maxHeight;
      final thumbTop = ((1.0 - value) * (height - 6.0)).clamp(
        0.0,
        height - 6.0,
      );
      return GestureDetector(
        behavior: .opaque,
        onPanDown: (details) => _updateFromDy(details.localPosition.dy, height),
        onPanUpdate: (details) =>
            _updateFromDy(details.localPosition.dy, height),
        child: SizedBox(
          width: _width,
          height: height,
          child: Stack(
            clipBehavior: .none,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: .circular(2),
                    border: .all(color: borderColor),
                    gradient: LinearGradient(
                      begin: .topCenter,
                      end: .bottomCenter,
                      colors: <Color>[topColor, const Color(0xFF000000)],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: -1,
                right: -1,
                top: thumbTop,
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF),
                    borderRadius: .circular(1.5),
                    border: .all(color: const Color(0xCC000000), width: 1.0),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

final class _BlenderChannelStack extends StatelessWidget {
  final FtermOverlayPalette palette;
  final List<_ChannelSpec> channels;

  const _BlenderChannelStack({required this.palette, required this.channels});

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: palette.surface,
      borderRadius: .circular(5),
      border: .all(color: palette.border),
    ),
    clipBehavior: .antiAlias,
    child: Column(
      mainAxisSize: .min,
      children: [
        for (var i = 0; i < channels.length; i++) ...[
          if (i > 0) Divider(height: 1, thickness: 1, color: palette.border),
          _BlenderChannelSlider(
            key: channels[i].key,
            label: channels[i].label,
            value: channels[i].value,
            palette: palette,
            onChanged: channels[i].onChanged,
          ),
        ],
      ],
    ),
  );
}

final class _BlenderChannelSlider extends StatelessWidget {
  final String label;
  final double value;
  final FtermOverlayPalette palette;
  final ValueChanged<double> onChanged;

  const _BlenderChannelSlider({
    super.key,
    required this.label,
    required this.value,
    required this.palette,
    required this.onChanged,
  });

  void _updateFromDx(double dx, double width) {
    if (width <= 0) return;
    onChanged((dx / width).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      final width = constraints.maxWidth;
      final clamped = value.clamp(0.0, 1.0);
      final fillColor = palette.accent.withValues(alpha: 0.52);
      final textColor = clamped > 0.55
          ? settingsContrastingOnColor(
              Color.alphaBlend(fillColor, palette.surface),
            )
          : palette.foreground;
      return GestureDetector(
        behavior: .opaque,
        onTapDown: (details) => _updateFromDx(details.localPosition.dx, width),
        onHorizontalDragUpdate: (details) =>
            _updateFromDx(details.localPosition.dx, width),
        child: SizedBox(
          height: 22,
          child: Stack(
            fit: .expand,
            children: [
              FractionallySizedBox(
                alignment: .centerLeft,
                widthFactor: clamped,
                child: ColoredBox(color: fillColor),
              ),
              Padding(
                padding: const .symmetric(horizontal: 8),
                child: Row(
                  mainAxisAlignment: .spaceBetween,
                  children: [
                    Text(
                      label,
                      style: TextStyle(color: textColor, fontSize: 10.5),
                    ),
                    Text(
                      clamped.toStringAsFixed(3),
                      style: TextStyle(
                        color: textColor,
                        fontSize: 10.5,
                        fontFamily: castPrimaryFontFamily,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
