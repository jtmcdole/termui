import 'package:termui_pty/termui_pty.dart';
import 'package:test/test.dart';

final class _RecordingHandler implements TerminalHandler {
  final List<String> apcs = [];
  final List<String> texts = [];
  void Function(String payload)? onApc;

  @override
  void apc(String payload) {
    apcs.add(payload);
    onApc?.call(payload);
  }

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

      expect(handler.apcs, equals(['Gfirst', 'Gsecond', 'Gthird']));
      expect(handler.texts, equals(['tail']));
    });

    test('reassembles multi-chunk APC and split ESC \\ terminator', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      parser.parse('\x1b_Gpart1');
      parser.parse('-part2');
      parser.parse('-part3\x1b');
      parser.parse('\\after');

      expect(handler.apcs, equals(['Gpart1-part2-part3']));
      expect(handler.texts, equals(['after']));
    });

    test('aborts APC cleanly on CAN (0x18) and SUB (0x1A)', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      parser.parse('\x1b_Gdrop1\x18ok1\x1b_Gdrop2\x1aok2');

      expect(handler.apcs, isEmpty);
      expect(handler.texts, equals(['ok1', 'ok2']));
    });

    test('drops single-chunk and multi-chunk oversized APC payloads', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      parser.parse('\x1b_${'A' * 1_400_005}\x1b\\ok1');

      parser.parse('\x1b_${'B' * 800_000}');
      parser.parse('${'C' * 700_000}\x1b\\ok2');

      expect(handler.apcs, isEmpty);
      expect(handler.texts, equals(['ok1', 'ok2']));
    });

    test('respects exact _maxApcLength boundary (1,400,000 vs 1,400,001)', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      final exactSingle = 'X' * 1_400_000;
      parser.parse('\x1b_$exactSingle\x1b\\');
      parser.parse('\x1b_${'Y' * 1_400_001}\x1b\\');

      parser.parse('\x1b_${'M' * 700_000}');
      parser.parse('${'N' * 700_000}\x1b\\');

      parser.parse('\x1b_${'P' * 700_000}');
      parser.parse('${'Q' * 700_001}\x1b\\');

      expect(handler.apcs, hasLength(2));
      expect(handler.apcs[0].length, equals(1_400_000));
      expect(handler.apcs[1].length, equals(1_400_000));
    });

    test(
      'resets state to ground before dispatching fast-path handler.apc (throw & re-entry)',
      () {
        final handler = _RecordingHandler();
        final parser = AnsiParser(handler);

        handler.onApc = (_) => throw StateError('boom');
        expect(() => parser.parse('\x1b_Gfirst\x07'), throwsStateError);
        handler.onApc = null;
        parser.parse('after-throw');
        expect(handler.texts, equals(['after-throw']));

        final reentrant = _RecordingHandler();
        final reentrantParser = AnsiParser(reentrant);
        var depth = 0;
        reentrant.onApc = (payload) {
          if (depth == 0) {
            depth++;
            reentrantParser.parse('inner');
          }
        };
        reentrantParser.parse('\x1b_Gouter\x1b\\outer-tail');
        expect(reentrant.apcs, equals(['Gouter']));
        expect(reentrant.texts, equals(['inner', 'outer-tail']));
      },
    );

    test(
      'handles cross-chunk overflow with split ESC \\ and CAN/SUB recovery',
      () {
        final handler = _RecordingHandler();
        final parser = AnsiParser(handler);

        parser.parse('\x1b_${'A' * 1_400_005}\x1b');
        parser.parse('\\ok1\x1b_Ggood\x07');

        parser.parse('\x1b_${'B' * 1_400_005}');
        parser.parse('\x18ok2\x1b_Gafter-can\x07');

        expect(handler.apcs, equals(['Ggood', 'Gafter-can']));
        expect(handler.texts, equals(['ok1', 'ok2']));
      },
    );

    test('handles empty APCs and single-chunk non-ST ESC abort', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      parser.parse('\x1b_\x07\x1b_\x9c\x1b_\x1b\\ok1\x1b_Gdrop\x1b[31mok2');

      expect(handler.apcs, isEmpty);
      expect(handler.texts, equals(['ok1', 'ok2']));
    });

    test('preserves embedded C0 controls and UTF-16 code units', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      const sample = 'Gline1\n\r\t-αβγ-😀';
      parser.parse('\x1b_$sample\x07');
      parser.parse('\x1b_Gline1\n');
      parser.parse('\r\t-αβγ-😀\x1b\\');

      expect(handler.apcs, equals([sample, sample]));
    });

    test('buffers single-chunk APC ending with split ESC \\ terminator', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      // First chunk has empty _apcBuffer and ends at ESC (split ST candidate).
      parser.parse('\x1b_Gsplit\x1b');
      parser.parse('\\after');

      expect(handler.apcs, equals(['Gsplit']));
      expect(handler.texts, equals(['after']));
    });

    test('discards non-delimiter tail bytes after cross-chunk overflow', () {
      final handler = _RecordingHandler();
      final parser = AnsiParser(handler);

      parser.parse('\x1b_${'A' * 1_400_005}');
      parser.parse('TAIL_JUNK\x07ok\x1b_Gvalid\x07');

      expect(handler.apcs, equals(['Gvalid']));
      expect(handler.texts, equals(['ok']));
    });

    test(
      'resets APC state before dispatching slow-path _finishApc (re-entry & throw)',
      () {
        final reentrant = _RecordingHandler();
        final reentrantParser = AnsiParser(reentrant);
        var depth = 0;
        reentrant.onApc = (_) {
          if (depth == 0) {
            depth++;
            // Re-enter with an unterminated APC; trailing reset must not wipe it.
            reentrantParser.parse('\x1b_Ginner');
          }
        };
        reentrantParser.parse('\x1b_Gouter\x1b');
        reentrantParser.parse('\\');
        reentrantParser.parse('-tail\x07');
        expect(reentrant.apcs, equals(['Gouter', 'Ginner-tail']));

        final throwing = _RecordingHandler();
        final throwingParser = AnsiParser(throwing);
        throwing.onApc = (_) => throw StateError('boom');
        throwingParser.parse('\x1b_Gbad\x1b');
        expect(() => throwingParser.parse('\\'), throwsStateError);
        throwing.onApc = null;
        throwingParser.parse('\x1b_Gnext\x07');
        expect(throwing.apcs, equals(['Gbad', 'Gnext']));
      },
    );
  });
}
