import 'dart:math';
import 'package:termui/termui.dart';

/// How children are aligned along the cross axis in a flex layout.
enum CrossAxisAlignment {
  /// Align children to the start of the cross axis.
  start,

  /// Align children to the center of the cross axis.
  center,

  /// Align children to the end of the cross axis.
  end,

  /// Stretch children to fill the cross axis.
  stretch,
}

/// How children are aligned along the main axis.
enum MainAxisAlignment {
  /// Place children as close to the start of the main axis as possible.
  start,

  /// Place children as close to the end of the main axis as possible.
  end,

  /// Place children as close to the center of the main axis as possible.
  center,

  /// Place free space evenly between children.
  spaceBetween,

  /// Place free space evenly between children, and half of that space before the first and after the last child.
  spaceAround,

  /// Place free space evenly between children, and before the first and after the last child.
  spaceEvenly,
}

/// Layout direction for box splitting.
enum LayoutDirection {
  /// Split horizontally.
  horizontal,

  /// Split vertically.
  vertical,
}

/// Partitions [area] along [direction] according to [constraints].
List<Rect> splitRect(
  Rect area,
  List<Constraint> constraints,
  LayoutDirection direction, {
  MainAxisAlignment mainAxisAlignment = MainAxisAlignment.start,
}) {
  final n = constraints.length;
  if (n == 0) return <Rect>[];

  final clampedArea = Rect(
    area.x,
    area.y,
    max(0, area.width),
    max(0, area.height),
  );
  final isHorizontal = direction == LayoutDirection.horizontal;
  final totalSize = isHorizontal ? clampedArea.width : clampedArea.height;
  final sizes = List<int>.filled(n, 0);

  var usedSize = 0;
  var totalFlex = 0;
  final flexIndices = <int>[];

  // 1. Calculate non-negative fixed sizes, percentages, and min constraints
  for (var i = 0; i < n; i++) {
    switch (constraints[i]) {
      case LengthConstraint(:final length):
        final size = max(0, length);
        sizes[i] = size;
        usedSize += size;
      case PercentageConstraint(:final percentage):
        final size = max(0, (totalSize * percentage / 100).round());
        sizes[i] = size;
        usedSize += size;
      case FlexConstraint(:final flex):
        if (flex > 0) {
          totalFlex += flex;
          flexIndices.add(i);
        }
      case MinMaxConstraint(min: final minBound, max: final maxBound):
        // Defensive clamp in case asserts are disabled in release builds.
        final size = max(0, min(minBound, maxBound));
        sizes[i] = size;
        usedSize += size;
    }
  }

  // 2. Distribute remaining space among positive Flex constraints
  if (totalFlex > 0 && usedSize < totalSize) {
    _distributeFlexSpace(
      sizes,
      constraints,
      flexIndices,
      totalFlex,
      totalSize - usedSize,
    );
  }

  // 3. (Removed: Scale down if used size exceeds total size)
  // We no longer forcefully scale down rigid constraints. This allows layouts
  // to correctly overflow their bounds so the rendering engine can detect it
  // and display a visual warning, rather than silently hiding elements.

  // 4. Construct child Rects using final clamped sizes
  final sumOfSizes = List<int>.filled(n + 1, 0);
  for (var i = 0; i < n; i++) {
    sumOfSizes[i + 1] = sumOfSizes[i] + sizes[i];
  }
  final remaining = totalSize - sumOfSizes[n];

  final rects = <Rect>[];
  for (var i = 0; i < n; i++) {
    final size = sizes[i];
    final offset = _computeChildOffset(
      mainAxisAlignment,
      i,
      n,
      remaining,
      sumOfSizes,
    );
    rects.add(
      isHorizontal
          ? Rect(
              clampedArea.x + offset,
              clampedArea.y,
              size,
              clampedArea.height,
            )
          : Rect(
              clampedArea.x,
              clampedArea.y + offset,
              clampedArea.width,
              size,
            ),
    );
  }

  return rects;
}

void _distributeFlexSpace(
  List<int> sizes,
  List<Constraint> constraints,
  List<int> flexIndices,
  int totalFlex,
  int remaining,
) {
  var distributed = 0;
  final lastIdx = flexIndices.length - 1;
  for (var j = 0; j < flexIndices.length; j++) {
    final idx = flexIndices[j];
    final flex = (constraints[idx] as FlexConstraint).flex;
    final size = j == lastIdx
        ? remaining - distributed
        : (remaining * flex / totalFlex).floor();
    sizes[idx] = size;
    distributed += size;
  }
}

int _computeChildOffset(
  MainAxisAlignment alignment,
  int index,
  int count,
  int remaining,
  List<int> sumOfSizes,
) {
  final base = sumOfSizes[index];
  if (remaining <= 0) {
    return switch (alignment) {
      .start => base,
      .end => remaining + base,
      .center => (remaining ~/ 2) + base,
      _ => base, // Fallback to start for spaced alignments when overflowing
    };
  }
  return switch (alignment) {
    .start => base,
    .end => remaining + base,
    .center => (remaining ~/ 2) + base,
    .spaceBetween =>
      count <= 1 ? base : ((remaining * index) ~/ (count - 1)) + base,
    .spaceAround => (remaining * (index * 2 + 1) / (count * 2)).floor() + base,
    .spaceEvenly => (remaining * (index + 1) / (count + 1)).floor() + base,
  };
}

/// Retrieves the layout constraint for the given [widget].
/// If the optional [element] parameter is provided, we query its intrinsic
/// size by calling the element's polymorphic layout getters.
Constraint getConstraint(
  Widget widget,
  LayoutDirection direction, {
  int crossSize = 0,
  Element? element,
}) {
  if (widget is Flexible) {
    return FlexConstraint(widget.flex);
  }
  if (widget is SizedBox) {
    final size = direction == LayoutDirection.horizontal
        ? widget.width
        : widget.height;
    if (size != null) {
      return LengthConstraint(size);
    }
  }
  if (direction == LayoutDirection.vertical) {
    final intH = element != null
        ? element.getIntrinsicHeight(crossSize)
        : widget.getIntrinsicHeight(crossSize);
    if (intH > 0) {
      return LengthConstraint(intH);
    }
  } else {
    final intW = element != null
        ? element.getIntrinsicWidth(crossSize)
        : widget.getIntrinsicWidth(crossSize);
    if (intW > 0) {
      return LengthConstraint(intW);
    }
  }
  return const FlexConstraint(1);
}
