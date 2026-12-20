import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;

/// Six-dot terminal color swatch previewing background, foreground, and four
/// representative ANSI accents (red, green, blue, magenta) of [theme].
final class ThemeSwatchDots extends StatelessWidget {
  /// Terminal color theme whose colors are sampled for the six swatch dots.
  final tui.TerminalColorTheme theme;

  /// Base border color rendered at 60% alpha around each swatch dot.
  final Color border;

  /// Creates a [ThemeSwatchDots] widget.
  const ThemeSwatchDots({required this.theme, required this.border, super.key});

  @override
  Widget build(BuildContext context) {
    final colors = <Color>[
      Color(theme.background.argb),
      Color(theme.foreground.argb),
      Color(theme.ansi[1].argb),
      Color(theme.ansi[2].argb),
      Color(theme.ansi[4].argb),
      Color(theme.ansi[5].argb),
    ];
    final dotBorder = Border.all(
      color: border.withValues(alpha: 0.6),
      width: 0.5,
    );
    return Row(
      mainAxisSize: .min,
      children: <Widget>[
        for (var i = 0; i < colors.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 2),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: colors[i],
              shape: .circle,
              border: dotBorder,
            ),
          ),
        ],
      ],
    );
  }
}
