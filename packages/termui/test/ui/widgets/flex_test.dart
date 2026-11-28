import 'package:termui/termui.dart';
import 'package:test/test.dart';

void main() {
  group('splitRect', () {
    test(
      'clamped negative constraints do not leave stale usedSize for alignment',
      () {
        final endRects = splitRect(
          const Rect(0, 0, 20, 5),
          const [LengthConstraint(-5), LengthConstraint(10)],
          LayoutDirection.horizontal,
          mainAxisAlignment: MainAxisAlignment.end,
        );

        expect(endRects, equals(const [Rect(10, 0, 0, 5), Rect(10, 0, 10, 5)]));
        expect(endRects[1].right, equals(20));

        final centerRects = splitRect(
          const Rect(0, 0, 20, 5),
          const [PercentageConstraint(-25), LengthConstraint(10)],
          LayoutDirection.horizontal,
          mainAxisAlignment: MainAxisAlignment.center,
        );
        expect(
          centerRects,
          equals(const [Rect(5, 0, 0, 5), Rect(5, 0, 10, 5)]),
        );

        final minMaxEndRects = splitRect(
          const Rect(0, 0, 20, 5),
          const [MinMaxConstraint(min: -5, max: 10), LengthConstraint(10)],
          LayoutDirection.horizontal,
          mainAxisAlignment: MainAxisAlignment.end,
        );
        expect(
          minMaxEndRects,
          equals(const [Rect(10, 0, 0, 5), Rect(10, 0, 10, 5)]),
        );
      },
    );

    test(
      'negative fixed constraints do not inflate remaining space for flex children',
      () {
        final rects = splitRect(const Rect(0, 0, 20, 5), const [
          LengthConstraint(-5),
          LengthConstraint(10),
          FlexConstraint(1),
        ], LayoutDirection.horizontal);

        expect(
          rects,
          equals(const [
            Rect(0, 0, 0, 5),
            Rect(0, 0, 10, 5),
            Rect(10, 0, 10, 5),
          ]),
        );
      },
    );

    test(
      'negative FlexConstraint weights do not over-allocate the final flex child',
      () {
        final rects = splitRect(const Rect(0, 0, 20, 5), const [
          FlexConstraint(-2),
          FlexConstraint(4),
        ], LayoutDirection.horizontal);

        expect(rects, equals(const [Rect(0, 0, 0, 5), Rect(0, 0, 20, 5)]));

        final trailingNegative = splitRect(const Rect(0, 0, 20, 5), const [
          FlexConstraint(4),
          FlexConstraint(-2),
        ], LayoutDirection.horizontal);
        expect(
          trailingNegative,
          equals(const [Rect(0, 0, 20, 5), Rect(20, 0, 0, 5)]),
        );

        final zeroWeightTrailing = splitRect(const Rect(0, 0, 21, 5), const [
          FlexConstraint(1),
          FlexConstraint(1),
          FlexConstraint(0),
        ], LayoutDirection.horizontal);
        expect(
          zeroWeightTrailing,
          equals(const [
            Rect(0, 0, 10, 5),
            Rect(10, 0, 11, 5),
            Rect(21, 0, 0, 5),
          ]),
        );

        final allNonPositive = splitRect(
          const Rect(0, 0, 20, 5),
          const [FlexConstraint(-2), FlexConstraint(0)],
          LayoutDirection.horizontal,
          mainAxisAlignment: MainAxisAlignment.end,
        );
        expect(
          allNonPositive,
          equals(const [Rect(20, 0, 0, 5), Rect(20, 0, 0, 5)]),
        );
      },
    );

    test(
      'handles empty constraints, vertical spacing, and overflow alignment',
      () {
        expect(
          splitRect(
            const Rect(0, 0, 20, 5),
            const [],
            LayoutDirection.horizontal,
          ),
          isEmpty,
        );

        final spaceBetween = splitRect(
          const Rect(0, 0, 10, 12),
          const [LengthConstraint(2), LengthConstraint(2)],
          LayoutDirection.vertical,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
        );
        expect(
          spaceBetween,
          equals(const [Rect(0, 0, 10, 2), Rect(0, 10, 10, 2)]),
        );

        final spaceAround = splitRect(
          const Rect(0, 0, 10, 12),
          const [LengthConstraint(2), LengthConstraint(2)],
          LayoutDirection.vertical,
          mainAxisAlignment: MainAxisAlignment.spaceAround,
        );
        expect(
          spaceAround,
          equals(const [Rect(0, 2, 10, 2), Rect(0, 8, 10, 2)]),
        );

        final spaceEvenly = splitRect(
          const Rect(0, 0, 10, 13),
          const [LengthConstraint(2), LengthConstraint(2)],
          LayoutDirection.vertical,
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        );
        expect(
          spaceEvenly,
          equals(const [Rect(0, 3, 10, 2), Rect(0, 8, 10, 2)]),
        );

        // Overflow alignment (remaining < 0)
        final overflowEnd = splitRect(
          const Rect(0, 0, 10, 5),
          const [LengthConstraint(14)],
          LayoutDirection.horizontal,
          mainAxisAlignment: MainAxisAlignment.end,
        );
        expect(overflowEnd, equals(const [Rect(-4, 0, 14, 5)]));

        final overflowCenter = splitRect(
          const Rect(0, 0, 10, 5),
          const [LengthConstraint(14)],
          LayoutDirection.horizontal,
          mainAxisAlignment: MainAxisAlignment.center,
        );
        expect(overflowCenter, equals(const [Rect(-2, 0, 14, 5)]));

        final overflowSpaced = splitRect(
          const Rect(0, 0, 10, 5),
          const [LengthConstraint(8), LengthConstraint(6)],
          LayoutDirection.horizontal,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
        );
        expect(
          overflowSpaced,
          equals(const [Rect(0, 0, 8, 5), Rect(8, 0, 6, 5)]),
        );
      },
    );
  });
}
