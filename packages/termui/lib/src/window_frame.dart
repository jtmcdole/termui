import 'package:termui/src/window_title.dart';
import 'package:termui/termui.dart';

/// Paints a bordered frame, optional `[x]` close button, and centered title
/// at ([x], [y]) for a [Window] or [ModalOverlay] whose dimensions are at least
/// 2x2.
void paintWindowFrame(
  Buffer buffer, {
  required int x,
  required int y,
  required int width,
  required int height,
  required List<String> borderChars,
  required Style borderStyle,
  required String title,
  required Style titleStyle,
  bool showCloseButton = false,
}) {
  final topBorder =
      borderChars[0] + borderChars[1] * (width - 2) + borderChars[2];
  buffer.writeString(x, y, topBorder, borderStyle);

  if (showCloseButton && width >= 6) {
    buffer.writeString(x + width - 4, y, '[x]', borderStyle);
  }

  final titleLayout = layoutWindowTitle(
    title,
    width,
    showCloseButton: showCloseButton,
  );
  if (titleLayout != null) {
    buffer.writeString(
      x + titleLayout.offsetX,
      y,
      titleLayout.text,
      titleStyle,
    );
  }

  for (var row = 1; row < height - 1; row++) {
    buffer.writeString(x, y + row, borderChars[3], borderStyle);
    buffer.writeString(x + width - 1, y + row, borderChars[5], borderStyle);
  }

  final bottomBorder =
      borderChars[6] + borderChars[7] * (width - 2) + borderChars[8];
  buffer.writeString(x, y + height - 1, bottomBorder, borderStyle);
}
