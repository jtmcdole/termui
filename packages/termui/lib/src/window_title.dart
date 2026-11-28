import 'dart:math';

import 'package:characters/characters.dart';

/// Laid-out title text, horizontal offset within the frame, and width.
typedef WindowTitleLayout = ({String text, int offsetX, int width});

/// Formats [title] to fit inside a bordered frame of [width] grapheme clusters.
///
/// Returns an empty string when [title] is empty or [width] is too narrow to
/// display a truncated title.
String formatWindowTitle(String title, int width) {
  if (title.isEmpty) return '';
  final titleChars = title.characters;
  if (titleChars.length <= width - 4) return ' $title ';
  final cutLen = width - 7;
  if (cutLen <= 0) return '';
  return ' ${titleChars.take(cutLen).string}... ';
}

/// Computes the formatted title and centered horizontal offset for a bordered
/// frame of [width] columns, or `null` when no title can be displayed.
WindowTitleLayout? layoutWindowTitle(String title, int width) {
  if (width < 2) return null;
  final text = formatWindowTitle(title, width);
  if (text.isEmpty) return null;
  final titleWidth = text.characters.length;
  final offsetX = max(1, min(width - 2, (width - titleWidth) ~/ 2));
  return (text: text, offsetX: offsetX, width: titleWidth);
}
