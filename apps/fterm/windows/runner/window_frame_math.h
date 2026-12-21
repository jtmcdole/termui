#ifndef RUNNER_WINDOW_FRAME_MATH_H_
#define RUNNER_WINDOW_FRAME_MATH_H_

namespace fterm::frame {

// Minimum logical window dimensions matching Dart's WindowGeometry.minWidth /
// WindowGeometry.minHeight and startup_settings.cpp.
constexpr int kMinWindowWidthLogical = 320;
constexpr int kMinWindowHeightLogical = 200;

struct IntRect {
  int left = 0;
  int top = 0;
  int right = 0;
  int bottom = 0;
};

struct IntSize {
  int width = 0;
  int height = 0;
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

// Computes the physical minimum tracking size in pixels for a window at |dpi|
// (96 = 100% scale; 0 falls back to 96), adding any non-negative invisible
// DWM frame border extents. Uses ceiling scaling so physical / (dpi / 96.0)
// never dips below the logical minimum.
IntSize ComputeMinTrackSize(int min_logical_width, int min_logical_height,
                            unsigned int dpi, int extra_width_px = 0,
                            int extra_height_px = 0);

// Computes non-negative invisible DWM frame extents (window_rect minus
// extended_rect) when |extended_rect| is non-empty and contained within
// |window_rect|; otherwise returns {0, 0}.
IntSize ComputeInvisibleFrameExtents(IntRect window_rect,
                                     IntRect extended_rect);

// Rescales |extents| measured at |from_dpi| to |to_dpi| (rounding to nearest
// integer pixel). Returns |extents| unchanged when either DPI is 0 or equal.
IntSize RescaleFrameExtentsForDpi(IntSize extents, unsigned int from_dpi,
                                  unsigned int to_dpi);

}  // namespace fterm::frame

#endif  // RUNNER_WINDOW_FRAME_MATH_H_
