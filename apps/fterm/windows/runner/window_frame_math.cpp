#include "window_frame_math.h"

#include <algorithm>
#include <cstdint>

namespace fterm::frame {

namespace {

int ScaleLogicalCeil(int logical_px, unsigned int dpi) {
  if (logical_px <= 0) {
    return 0;
  }
  const int64_t effective_dpi = dpi == 0 ? 96 : static_cast<int64_t>(dpi);
  const int64_t numerator =
      static_cast<int64_t>(logical_px) * effective_dpi + 95;
  return static_cast<int>(numerator / 96);
}

}  // namespace

TopBandHit ClassifyTopBand(int client_x, int client_y, int client_width,
                           int band_px, int corner_px) {
  if (client_width <= 0 || band_px <= 0) {
    return TopBandHit::kNone;
  }
  if (client_y < 0 || client_y >= band_px || client_x < 0 ||
      client_x >= client_width) {
    return TopBandHit::kNone;
  }
  const int effective_corner =
      std::clamp(corner_px, 0, client_width / 2);
  if (client_x < effective_corner) {
    return TopBandHit::kTopLeft;
  }
  if (client_x >= client_width - effective_corner) {
    return TopBandHit::kTopRight;
  }
  return TopBandHit::kTop;
}

IntRect ApplyEdgeInsets(IntRect rect, EdgeSet edges, int inset_px) {
  if (inset_px <= 0) {
    return rect;
  }
  if (edges.left) {
    rect.left = std::min(rect.right, rect.left + inset_px);
  }
  if (edges.top) {
    rect.top = std::min(rect.bottom, rect.top + inset_px);
  }
  if (edges.right) {
    rect.right = std::max(rect.left, rect.right - inset_px);
  }
  if (edges.bottom) {
    rect.bottom = std::max(rect.top, rect.bottom - inset_px);
  }
  return rect;
}

IntSize ComputeMinTrackSize(int min_logical_width, int min_logical_height,
                            unsigned int dpi, int extra_width_px,
                            int extra_height_px) {
  const int phys_w = ScaleLogicalCeil(min_logical_width, dpi);
  const int phys_h = ScaleLogicalCeil(min_logical_height, dpi);
  return IntSize{
      phys_w + std::max(0, extra_width_px),
      phys_h + std::max(0, extra_height_px),
  };
}

IntSize ComputeInvisibleFrameExtents(IntRect window_rect,
                                     IntRect extended_rect) {
  if (extended_rect.right <= extended_rect.left ||
      extended_rect.bottom <= extended_rect.top ||
      extended_rect.left < window_rect.left ||
      extended_rect.top < window_rect.top ||
      extended_rect.right > window_rect.right ||
      extended_rect.bottom > window_rect.bottom) {
    return {};
  }
  const int extra_w = (extended_rect.left - window_rect.left) +
                      (window_rect.right - extended_rect.right);
  const int extra_h = (extended_rect.top - window_rect.top) +
                      (window_rect.bottom - extended_rect.bottom);
  return IntSize{extra_w, extra_h};
}

IntSize RescaleFrameExtentsForDpi(IntSize extents, unsigned int from_dpi,
                                  unsigned int to_dpi) {
  if (from_dpi == 0 || to_dpi == 0 || from_dpi == to_dpi) {
    return extents;
  }
  auto scale_round = [from_dpi, to_dpi](int value) -> int {
    if (value <= 0) {
      return 0;
    }
    const int64_t num =
        static_cast<int64_t>(value) * static_cast<int64_t>(to_dpi) +
        static_cast<int64_t>(from_dpi) / 2;
    return static_cast<int>(num / static_cast<int64_t>(from_dpi));
  };
  return IntSize{scale_round(extents.width), scale_round(extents.height)};
}

}  // namespace fterm::frame
