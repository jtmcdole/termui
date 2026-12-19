#include <iostream>

#include "../runner/window_frame_math.h"

namespace {

int g_failures = 0;

void Expect(bool condition, const char* message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << "\n";
    ++g_failures;
  }
}

void TestClassifyTopBandBoundaries() {
  using fterm::frame::ClassifyTopBand;
  using fterm::frame::TopBandHit;

  // 96 DPI: band=4, corner=8
  Expect(ClassifyTopBand(0, 0, 1000, 4, 8) == TopBandHit::kTopLeft,
         "top-left corner at (0, 0)");
  Expect(ClassifyTopBand(7, 3, 1000, 4, 8) == TopBandHit::kTopLeft,
         "top-left corner inner boundary");
  Expect(ClassifyTopBand(8, 0, 1000, 4, 8) == TopBandHit::kTop,
         "middle top band after corner");
  Expect(ClassifyTopBand(991, 3, 1000, 4, 8) == TopBandHit::kTop,
         "middle top band before right corner");
  Expect(ClassifyTopBand(992, 0, 1000, 4, 8) == TopBandHit::kTopRight,
         "top-right corner start");
  Expect(ClassifyTopBand(999, 3, 1000, 4, 8) == TopBandHit::kTopRight,
         "top-right corner end");

  // y == band is outside top band
  Expect(ClassifyTopBand(500, 4, 1000, 4, 8) == TopBandHit::kNone,
         "y == band is outside band (96 DPI)");
  Expect(ClassifyTopBand(500, 6, 1000, 6, 12) == TopBandHit::kNone,
         "y == band is outside band (150% DPI)");
  Expect(ClassifyTopBand(500, 5, 1000, 6, 12) == TopBandHit::kTop,
         "y == band - 1 is inside band (150% DPI)");
  Expect(ClassifyTopBand(500, 7, 1000, 8, 16) == TopBandHit::kTop,
         "y == band - 1 is inside band (200% DPI)");
  Expect(ClassifyTopBand(500, 8, 1000, 8, 16) == TopBandHit::kNone,
         "y == band is outside band (200% DPI)");

  // Out-of-bounds and degenerate inputs
  Expect(ClassifyTopBand(-1, 0, 1000, 4, 8) == TopBandHit::kNone,
         "negative x returns kNone");
  Expect(ClassifyTopBand(1000, 0, 1000, 4, 8) == TopBandHit::kNone,
         "x == width returns kNone");
  Expect(ClassifyTopBand(10, -1, 1000, 4, 8) == TopBandHit::kNone,
         "negative y returns kNone");
  Expect(ClassifyTopBand(10, 0, 1000, 0, 8) == TopBandHit::kNone,
         "zero band returns kNone");
  Expect(ClassifyTopBand(0, 0, 0, 4, 8) == TopBandHit::kNone,
         "zero width returns kNone");

  // Narrow width < 2 * corner splits cleanly at half
  Expect(ClassifyTopBand(4, 1, 10, 4, 8) == TopBandHit::kTopLeft,
         "narrow width left half");
  Expect(ClassifyTopBand(5, 1, 10, 4, 8) == TopBandHit::kTopRight,
         "narrow width right half");
}

void TestApplyEdgeInsets() {
  using fterm::frame::ApplyEdgeInsets;
  using fterm::frame::EdgeSet;
  using fterm::frame::IntRect;

  const IntRect base{0, 0, 1920, 1080};

  const IntRect bottom = ApplyEdgeInsets(base, EdgeSet{false, false, false, true}, 2);
  Expect(bottom.left == 0 && bottom.top == 0 && bottom.right == 1920 &&
             bottom.bottom == 1078,
         "bottom auto-hide inset");

  const IntRect top = ApplyEdgeInsets(base, EdgeSet{false, true, false, false}, 2);
  Expect(top.left == 0 && top.top == 2 && top.right == 1920 &&
             top.bottom == 1080,
         "top auto-hide inset");

  const IntRect left_right = ApplyEdgeInsets(base, EdgeSet{true, false, true, false}, 2);
  Expect(left_right.left == 2 && left_right.top == 0 &&
             left_right.right == 1918 && left_right.bottom == 1080,
         "left+right auto-hide inset");

  const IntRect all = ApplyEdgeInsets(base, EdgeSet{true, true, true, true}, 2);
  Expect(all.left == 2 && all.top == 2 && all.right == 1918 &&
             all.bottom == 1078,
         "all edges inset");

  const IntRect clamped =
      ApplyEdgeInsets(IntRect{0, 0, 1, 1}, EdgeSet{true, true, true, true}, 5);
  Expect(clamped.left == 1 && clamped.right == 1 && clamped.top == 1 &&
             clamped.bottom == 1,
         "insets clamp without inverting rect");

  const IntRect zero = ApplyEdgeInsets(base, EdgeSet{true, true, true, true}, 0);
  Expect(zero.left == 0 && zero.top == 0 && zero.right == 1920 &&
             zero.bottom == 1080,
         "zero inset is a no-op");
}

}  // namespace

int main() {
  TestClassifyTopBandBoundaries();
  TestApplyEdgeInsets();

  if (g_failures == 0) {
    std::cout << "ALL window_frame_math tests passed.\n";
    return 0;
  }
  std::cerr << g_failures << " window_frame_math test(s) failed.\n";
  return 1;
}
