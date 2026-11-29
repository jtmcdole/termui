import 'dart:math';

import 'package:characters/characters.dart';
import 'package:termui/ui/buffer.dart';
import 'package:termui/ui/widgets/display/text.dart';

const _closeButtonWidth = 3;
const _hybridSlackThreshold = 2 * (_closeButtonWidth + 1);

/// Laid-out title text, horizontal offset within the frame, and display width
/// in terminal cells.
typedef WindowTitleLayout = ({String text, int offsetX, int width});

/// Formats [title] to fit inside a bordered frame of [width] terminal cells.
///
/// Measures grapheme clusters by terminal cell width ([measureStringWidth] /
/// [graphemeWidth]) and truncates overflowing titles with a single-cell
/// horizontal ellipsis (`…`). Returns an empty string when [title] has zero
/// display width or [width] is too narrow to fit any visible prefix before `…`.
String formatWindowTitle(String title, int width) {
  if (title.isEmpty) return '';
  final titleWidth = measureStringWidth(title);
  if (titleWidth == 0) return '';
  if (titleWidth <= width - 4) return ' $title ';

  final maxPrefixWidth = width - 5;
  if (maxPrefixWidth <= 0) return '';

  var prefixWidth = 0;
  final buffer = StringBuffer();
  for (final char in title.characters) {
    final charWidth = graphemeWidth(char);
    if (charWidth == 0) continue;
    if (prefixWidth + charWidth > maxPrefixWidth) break;
    buffer.write(char);
    prefixWidth += charWidth;
  }
  if (prefixWidth == 0) return '';
  return ' $buffer… ';
}

/// Computes the formatted title, centered horizontal offset, and terminal cell
/// width for a bordered frame of [width] columns, or `null` when no title can
/// be displayed.
///
/// When [showCloseButton] is `true` and [width] is at least 6, the 3-column
/// `[x]` close button at `width - 4 .. width - 2` is reserved when truncating.
/// If more than 8 border cells of slack remain between `┌` and `[x]`, the
/// title centers across the full [width]; otherwise it centers inside the
/// remaining `width - 3` columns so it never collides with `[x]`.
WindowTitleLayout? layoutWindowTitle(
  String title,
  int width, {
  bool showCloseButton = false,
}) {
  if (width < 2) return null;
  final hasCloseButton = showCloseButton && width >= 6;
  final effectiveWidth = hasCloseButton ? width - _closeButtonWidth : width;
  final text = formatWindowTitle(title, effectiveWidth);
  if (text.isEmpty) return null;
  final displayWidth = measureStringWidth(text);
  final slack = (effectiveWidth - 2) - displayWidth;
  final int offsetX;
  if (hasCloseButton && slack > _hybridSlackThreshold) {
    offsetX = (width - displayWidth) ~/ 2;
  } else {
    offsetX = max(
      1,
      min(
        effectiveWidth - 1 - displayWidth,
        (effectiveWidth - displayWidth) ~/ 2,
      ),
    );
  }
  return (text: text, offsetX: offsetX, width: displayWidth);
}
