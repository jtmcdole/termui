#include "window_frame_math.h"

#include <algorithm>

namespace fterm::frame {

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

}  // namespace fterm::frame
