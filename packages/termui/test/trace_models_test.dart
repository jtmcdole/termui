import 'dart:convert';

import 'package:file/memory.dart';
import 'package:termui/termui_trace.dart';
import 'package:termui/utils/interval_tree.dart';
import 'package:test/test.dart';

void main() {
  group('computeSpans', () {
    test('clamps negative dur on X events to non-inverted span', () async {
      final event = TraceEvent.fromJson({
        'name': 'BadX',
        'ph': 'X',
        'cat': 'tui',
        'ts': 100,
        'dur': -50,
        'tid': 1,
      });

      final spans = computeSpans([event]);
      expect(spans, hasLength(1));
      final span = spans.single;
      expect(span.startUs, equals(100));
      expect(
        span.endUs,
        equals(100),
        reason: 'Negative dur must clamp to 0 so endUs >= startUs',
      );

      final tree = IntervalTree<int>()..insertAll(spans);
      final hits = <TraceSpan>[];
      tree.query(100, 100, (interval) => hits.add(interval as TraceSpan));
      expect(hits, hasLength(1));

      final fs = MemoryFileSystem();
      final file = fs.file('/trace.json')
        ..writeAsStringSync(
          jsonEncode([
            {
              'name': 'BadX',
              'ph': 'X',
              'cat': 'tui',
              'ts': 100,
              'dur': -50,
              'tid': 1,
            },
          ]),
        );
      final parsed = await parseTraceFile(file.path, fileSystem: fs);
      expect(parsed, isNotNull);
      expect(parsed!['minTs'], equals(0));
      expect(parsed['maxTs'], equals(0));
      expect(parsed['maxSpanDuration'], equals(0));
    });

    test('preserves zero dur and defaults null dur to 1 on X events', () {
      final events = [
        TraceEvent(
          name: 'ZeroX',
          phase: 'X',
          category: 'tui',
          timestamp: 10,
          dur: 0,
          tid: 1,
          args: {},
        ),
        TraceEvent(
          name: 'NullDurX',
          phase: 'X',
          category: 'tui',
          timestamp: 20,
          tid: 1,
          args: {},
        ),
      ];

      final spans = computeSpans(events);
      expect(spans, hasLength(2));
      expect(spans[0].startUs, equals(10));
      expect(spans[0].endUs, equals(10));
      expect(spans[1].startUs, equals(20));
      expect(spans[1].endUs, equals(21));
    });

    test('clamps unclosed B span to nested X event end timestamp', () {
      final events = [
        TraceEvent(
          name: 'Outer',
          phase: 'B',
          category: 'tui',
          timestamp: 10,
          tid: 1,
          args: {},
        ),
        TraceEvent(
          name: 'Work',
          phase: 'X',
          category: 'tui',
          timestamp: 20,
          dur: 100,
          tid: 1,
          args: {},
        ),
      ];

      final spans = computeSpans(events);
      final work = spans.singleWhere((s) => s.name == 'Work');
      final outer = spans.singleWhere((s) => s.name == 'Outer');

      expect(work.startUs, equals(20));
      expect(work.endUs, equals(120));
      expect(outer.startUs, equals(10));
      expect(
        outer.endUs,
        equals(120),
        reason: 'Unclosed B span must extend to nested X event end timestamp',
      );
    });

    test(
      'clamps unclosed B span to maximum X end timestamp across earlier longer X events',
      () {
        final events = [
          TraceEvent(
            name: 'Outer',
            phase: 'B',
            category: 'tui',
            timestamp: 10,
            tid: 1,
            args: {},
          ),
          TraceEvent(
            name: 'LongWork',
            phase: 'X',
            category: 'tui',
            timestamp: 20,
            dur: 500,
            tid: 1,
            args: {},
          ),
          TraceEvent(
            name: 'ShortWork',
            phase: 'X',
            category: 'tui',
            timestamp: 100,
            dur: 10,
            tid: 1,
            args: {},
          ),
        ];

        final spans = computeSpans(events);
        final outer = spans.singleWhere((s) => s.name == 'Outer');
        expect(outer.startUs, equals(10));
        expect(outer.endUs, equals(520));
      },
    );

    test(
      'clamps unclosed B span safely when following X event has negative dur',
      () {
        final events = [
          TraceEvent(
            name: 'Outer',
            phase: 'B',
            category: 'tui',
            timestamp: 10,
            tid: 1,
            args: {},
          ),
          TraceEvent(
            name: 'BadX',
            phase: 'X',
            category: 'tui',
            timestamp: 20,
            dur: -50,
            tid: 1,
            args: {},
          ),
        ];

        final spans = computeSpans(events);
        final badX = spans.singleWhere((s) => s.name == 'BadX');
        final outer = spans.singleWhere((s) => s.name == 'Outer');
        expect(badX.startUs, equals(20));
        expect(badX.endUs, equals(20));
        expect(outer.startUs, equals(10));
        expect(outer.endUs, equals(20));
      },
    );

    test('returns empty list for empty event input', () {
      expect(computeSpans([]), isEmpty);
    });

    test(
      'handles B/E nesting, orphan auto-close, unmatched E, instant events, and equal-timestamp ordering',
      () {
        final events = [
          TraceEvent(
            name: 'StrayEnd',
            phase: 'E',
            category: 'tui',
            timestamp: 5,
            tid: 1,
            args: {},
          ),
          TraceEvent(
            name: 'Parent',
            phase: 'B',
            category: 'tui',
            timestamp: 10,
            tid: 1,
            args: {},
          ),
          TraceEvent(
            name: 'OrphanChild',
            phase: 'B',
            category: 'tui',
            timestamp: 10,
            tid: 1,
            args: {},
          ),
          TraceEvent(
            name: 'Ping',
            phase: 'i',
            category: 'tui',
            timestamp: 15,
            tid: 1,
            args: {},
          ),
          TraceEvent(
            name: 'Parent',
            phase: 'E',
            category: 'tui',
            timestamp: 30,
            tid: 1,
            args: {},
          ),
        ];

        final spans = computeSpans(events);
        expect(spans, hasLength(3));

        final ping = spans.singleWhere((s) => s.name == 'Ping');
        final orphan = spans.singleWhere((s) => s.name == 'OrphanChild');
        final parent = spans.singleWhere((s) => s.name == 'Parent');

        expect(ping.startUs, equals(15));
        expect(ping.endUs, equals(16));
        expect(ping.depth, equals(2));

        expect(orphan.startUs, equals(10));
        expect(orphan.endUs, equals(30));
        expect(orphan.depth, equals(1));

        expect(parent.startUs, equals(10));
        expect(parent.endUs, equals(30));
        expect(parent.depth, equals(0));
      },
    );

    test('clamps unclosed B spans accurately with negative timestamps', () {
      final events = [
        TraceEvent(
          name: 'Outer',
          phase: 'B',
          category: 'tui',
          timestamp: -100,
          tid: 1,
          args: {},
        ),
        TraceEvent(
          name: 'Work',
          phase: 'X',
          category: 'tui',
          timestamp: -50,
          dur: 20,
          tid: 1,
          args: {},
        ),
      ];

      final spans = computeSpans(events);
      final work = spans.singleWhere((s) => s.name == 'Work');
      final outer = spans.singleWhere((s) => s.name == 'Outer');

      expect(work.startUs, equals(-50));
      expect(work.endUs, equals(-30));
      expect(outer.startUs, equals(-100));
      expect(outer.endUs, equals(-30));
    });
  });
}
