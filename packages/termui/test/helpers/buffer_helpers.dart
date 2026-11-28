import 'package:termui/termui.dart';

/// Returns the joined cell characters on row [y] of [buffer].
///
/// Set [trimRight] to `true` to strip trailing whitespace from the row.
String bufferRowText(Buffer buffer, int y, {bool trimRight = false}) {
  final text = [
    for (var x = 0; x < buffer.width; x++) buffer.getCharacter(x, y),
  ].join();
  return trimRight ? text.trimRight() : text;
}
