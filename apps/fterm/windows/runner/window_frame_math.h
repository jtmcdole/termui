#ifndef RUNNER_WINDOW_FRAME_MATH_H_
#define RUNNER_WINDOW_FRAME_MATH_H_

namespace fterm::frame {

struct IntRect {
  int left = 0;
  int top = 0;
  int right = 0;
  int bottom = 0;
};

enum class TopBandHit {
  kNone,
  kTopLeft,
  kTop,
  kTopRight,
};

struct EdgeSet {
  bool left = false;
  bool top = false;
  bool right = false;
  bool bottom = false;
};

// Classifies a client-relative cursor point against the top resize band of an
// integrated-chrome window. Returns kNone outside [0, band_px) vertically or
// [0, client_width) horizontally, or when band_px / client_width are <= 0.
TopBandHit ClassifyTopBand(int client_x, int client_y, int client_width,
                           int band_px, int corner_px);

// Insets |rect| along any edge flagged in |edges| by |inset_px|, clamping each
// axis so right >= left and bottom >= top.
IntRect ApplyEdgeInsets(IntRect rect, EdgeSet edges, int inset_px);

}  // namespace fterm::frame

#endif  // RUNNER_WINDOW_FRAME_MATH_H_
