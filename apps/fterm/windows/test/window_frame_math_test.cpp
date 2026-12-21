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

void TestComputeMinTrackSize() {
  using fterm::frame::ComputeMinTrackSize;
  using fterm::frame::IntSize;
  using fterm::frame::kMinWindowHeightLogical;
  using fterm::frame::kMinWindowWidthLogical;

  Expect(kMinWindowWidthLogical == 320 && kMinWindowHeightLogical == 200,
         "logical min size constants match WindowGeometry 320x200");

  const IntSize logical_min{kMinWindowWidthLogical, kMinWindowHeightLogical};

  // Standard Windows DPI scales (exact integer results)
  const IntSize dpi96 = ComputeMinTrackSize(logical_min, 96);
  Expect(dpi96.width == 320 && dpi96.height == 200, "96 DPI -> 320x200");

  const IntSize dpi120 = ComputeMinTrackSize(logical_min, 120);
  Expect(dpi120.width == 400 && dpi120.height == 250, "120 DPI -> 400x250");

  const IntSize dpi144 = ComputeMinTrackSize(logical_min, 144);
  Expect(dpi144.width == 480 && dpi144.height == 300, "144 DPI -> 480x300");

  const IntSize dpi168 = ComputeMinTrackSize(logical_min, 168);
  Expect(dpi168.width == 560 && dpi168.height == 350, "168 DPI -> 560x350");

  const IntSize dpi192 = ComputeMinTrackSize(logical_min, 192);
  Expect(dpi192.width == 640 && dpi192.height == 400, "192 DPI -> 640x400");

  // Non-standard DPI rounds UP so physical / (dpi/96) >= logical minimum
  const IntSize dpi100 = ComputeMinTrackSize(logical_min, 100);
  Expect(dpi100.width == 334 && dpi100.height == 209,
         "100 DPI rounds up to 334x209");

  // Zero DPI falls back to 96
  const IntSize dpi0 = ComputeMinTrackSize(logical_min, 0);
  Expect(dpi0.width == 320 && dpi0.height == 200, "0 DPI falls back to 96");

  // Invisible DWM frame extents are added to physical min size
  const IntSize with_extents =
      ComputeMinTrackSize(logical_min, 96, IntSize{14, 7});
  Expect(with_extents.width == 334 && with_extents.height == 207,
         "96 DPI with 14x7 invisible border extents -> 334x207");

  // Negative extents and negative logical inputs clamp to zero
  const IntSize clamped =
      ComputeMinTrackSize(IntSize{-10, 200}, 96, IntSize{-5, -3});
  Expect(clamped.width == 0 && clamped.height == 200,
         "negative logical dimensions and extents clamp safely");
}

void TestComputeInvisibleFrameExtents() {
  using fterm::frame::ComputeInvisibleFrameExtents;
  using fterm::frame::IntRect;
  using fterm::frame::IntSize;

  // Typical Win10/11 96-DPI DWM frame: 7px left/right/bottom invisible border
  const IntSize normal = ComputeInvisibleFrameExtents(
      IntRect{100, 100, 1114, 707}, IntRect{107, 100, 1107, 700});
  Expect(normal.width == 14 && normal.height == 7,
         "computes 14x7 invisible DWM border extents");

  // Non-zero top border extent contributes to vertical extent
  const IntSize with_top = ComputeInvisibleFrameExtents(
      IntRect{100, 100, 1114, 710}, IntRect{107, 103, 1107, 703});
  Expect(with_top.width == 14 && with_top.height == 10,
         "includes non-zero top invisible border extent");

  // Degenerate or out-of-bounds extended rects return 0x0
  const IntSize empty_w = ComputeInvisibleFrameExtents(
      IntRect{100, 100, 1100, 700}, IntRect{200, 100, 200, 500});
  Expect(empty_w.width == 0 && empty_w.height == 0,
         "zero-width extended rect yields 0x0 extents");

  const IntSize empty_h = ComputeInvisibleFrameExtents(
      IntRect{100, 100, 1100, 700}, IntRect{100, 300, 500, 300});
  Expect(empty_h.width == 0 && empty_h.height == 0,
         "zero-height extended rect yields 0x0 extents");

  const IntSize outside_left = ComputeInvisibleFrameExtents(
      IntRect{100, 100, 500, 400}, IntRect{90, 100, 500, 400});
  Expect(outside_left.width == 0 && outside_left.height == 0,
         "extended rect left of window rect yields 0x0 extents");

  const IntSize outside_top = ComputeInvisibleFrameExtents(
      IntRect{100, 100, 500, 400}, IntRect{100, 95, 500, 400});
  Expect(outside_top.width == 0 && outside_top.height == 0,
         "extended rect above window rect yields 0x0 extents");

  const IntSize outside_right = ComputeInvisibleFrameExtents(
      IntRect{100, 100, 500, 400}, IntRect{100, 100, 505, 400});
  Expect(outside_right.width == 0 && outside_right.height == 0,
         "extended rect right of window rect yields 0x0 extents");

  const IntSize outside_bottom = ComputeInvisibleFrameExtents(
      IntRect{100, 100, 500, 400}, IntRect{100, 100, 500, 405});
  Expect(outside_bottom.width == 0 && outside_bottom.height == 0,
         "extended rect below window rect yields 0x0 extents");

  // Negative multi-monitor virtual-screen coordinates
  const IntSize neg_monitor = ComputeInvisibleFrameExtents(
      IntRect{-1927, -100, -913, 507}, IntRect{-1920, -100, -920, 500});
  Expect(neg_monitor.width == 14 && neg_monitor.height == 7,
         "computes invisible extents on negative multi-monitor coordinates");
}

void TestRescaleFrameExtentsForDpi() {
  using fterm::frame::IntSize;
  using fterm::frame::RescaleFrameExtentsForDpi;

  // 200% -> 100% DPI (192 -> 96)
  const IntSize down = RescaleFrameExtentsForDpi(IntSize{28, 14}, 192, 96);
  Expect(down.width == 14 && down.height == 7,
         "rescales 28x14 from 192 DPI to 14x7 at 96 DPI");

  // 100% -> 200% DPI (96 -> 192)
  const IntSize up = RescaleFrameExtentsForDpi(IntSize{14, 7}, 96, 192);
  Expect(up.width == 28 && up.height == 14,
         "rescales 14x7 from 96 DPI to 28x14 at 192 DPI");

  // 150% -> 100% DPI (144 -> 96)
  const IntSize mid = RescaleFrameExtentsForDpi(IntSize{21, 10}, 144, 96);
  Expect(mid.width == 14 && mid.height == 7,
         "rescales 21x10 from 144 DPI to 14x7 at 96 DPI");

  // Equal or zero DPI is a no-op
  const IntSize same = RescaleFrameExtentsForDpi(IntSize{14, 7}, 96, 96);
  Expect(same.width == 14 && same.height == 7, "equal DPI is a no-op");
  const IntSize zero_from = RescaleFrameExtentsForDpi(IntSize{14, 7}, 0, 96);
  Expect(zero_from.width == 14 && zero_from.height == 7,
         "zero from_dpi is a no-op");
  const IntSize zero_to = RescaleFrameExtentsForDpi(IntSize{14, 7}, 96, 0);
  Expect(zero_to.width == 14 && zero_to.height == 7, "zero to_dpi is a no-op");

  // Negative extents clamp to 0 when rescaled
  const IntSize neg = RescaleFrameExtentsForDpi(IntSize{-4, 14}, 192, 96);
  Expect(neg.width == 0 && neg.height == 7,
         "negative extent clamps to 0 during rescale");
}

}  // namespace

int main() {
  TestClassifyTopBandBoundaries();
  TestApplyEdgeInsets();
  TestComputeMinTrackSize();
  TestComputeInvisibleFrameExtents();
  TestRescaleFrameExtentsForDpi();

  if (g_failures == 0) {
    std::cout << "ALL window_frame_math tests passed.\n";
    return 0;
  }
  std::cerr << g_failures << " window_frame_math test(s) failed.\n";
  return 1;
}
