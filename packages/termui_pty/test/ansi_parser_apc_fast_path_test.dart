import 'package:termui_pty/termui_pty.dart';
import 'package:test/test.dart';

final class _RecordingHandler implements TerminalHandler {
  final List<String> apcs = <String>[];
  final List<String> texts = <String>[];

  @override
  void apc(String payload) => apcs.add(payload);

  @override
  void csi(
    String command,
    List<int> params, {
    String? intermediate,
    List<List<int>?>? subparams,
  }) {}

  @override
  void dcs(String payload) {}

  @override
  void esc(String command) {}

  @override
  void execute(int charCode) {}

  @override
  void osc(int command, String payload) {}

  @override
  void printText(String text) => texts.add(text);
}

void main() {
  group('AnsiParser fast-path APC scanning', () {
    test('handles BEL, C1 ST, and ESC \\ terminators in one chunk', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      parser.parse('\x1b_Gfirst\x07\x1b_Gsecond\x9c\x1b_Gthird\x1b\\tail');

      expect(handler.apcs, equals(<String>['Gfirst', 'Gsecond', 'Gthird']));
      expect(handler.texts, equals(<String>['tail']));
    });

    test('reassembles multi-chunk APC and split ESC \\ terminator', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      parser.parse('\x1b_Gpart1');
      parser.parse('-part2');
      parser.parse('-part3\x1b');
      parser.parse('\\after');

      expect(handler.apcs, equals(<String>['Gpart1-part2-part3']));
      expect(handler.texts, equals(<String>['after']));
    });

    test('aborts APC cleanly on CAN (0x18) and SUB (0x1A)', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      parser.parse('\x1b_Gdrop1\x18ok1\x1b_Gdrop2\x1aok2');

      expect(handler.apcs, isEmpty);
      expect(handler.texts, equals(<String>['ok1', 'ok2']));
    });

    test('drops single-chunk and multi-chunk oversized APC payloads', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      final bigSingle = 'A' * 1_400_005;
      parser.parse('\x1b_$bigSingle\x1b\\ok1');

      parser.parse('\x1b_${'B' * 800_000}');
      parser.parse('${'C' * 700_000}\x1b\\ok2');

      expect(handler.apcs, isEmpty);
      expect(handler.texts, equals(<String>['ok1', 'ok2']));
    });
  });
}
