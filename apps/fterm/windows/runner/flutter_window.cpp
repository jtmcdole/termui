#include "flutter_window.h"

#include <dwmapi.h>
#include <dwrite_1.h>
#include <dxgi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shlobj.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <limits>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

// Fallback constants for Windows SDKs older than 10.0.22000.0 (Windows 11).
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWCP_DEFAULT
#define DWMWCP_DEFAULT 0
#endif
#ifndef DWMWCP_DONOTROUND
#define DWMWCP_DONOTROUND 1
#endif

constexpr UINT_PTR kStartupRevealFallbackTimerId = 1;
constexpr UINT kStartupRevealFallbackMs = 2000;

struct DwmFrameDeltas {
  LONG left;
  LONG top;
  LONG right;
  LONG bottom;
};

struct BoundsMutation {
  std::optional<double> x;
  std::optional<double> y;
  std::optional<double> width;
  std::optional<double> height;
  bool is_logical = false;
  std::optional<bool> square_corners;
  std::optional<bool> always_on_top;
  bool focus = false;
  std::optional<bool> maximized;
  bool clamp_to_work_area = false;

  bool has_move() const { return x.has_value() || y.has_value(); }
  bool has_size() const { return width.has_value() || height.has_value(); }
};

std::optional<double> TryGetDouble(const flutter::EncodableMap& map,
                                   const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) {
    return std::nullopt;
  }
  if (const auto* value = std::get_if<double>(&it->second)) {
    return std::isfinite(*value) ? std::optional<double>(*value)
                                 : std::nullopt;
  }
  if (const auto* value = std::get_if<int32_t>(&it->second)) {
    return static_cast<double>(*value);
  }
  if (const auto* value = std::get_if<int64_t>(&it->second)) {
    return static_cast<double>(*value);
  }
  return std::nullopt;
}

std::optional<bool> TryGetBool(const flutter::EncodableMap& map,
                               const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) {
    return std::nullopt;
  }
  if (const auto* value = std::get_if<bool>(&it->second)) {
    return *value;
  }
  return std::nullopt;
}

std::optional<std::string> TryGetString(const flutter::EncodableMap& map,
                                        const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) {
    return std::nullopt;
  }
  if (const auto* value = std::get_if<std::string>(&it->second)) {
    return *value;
  }
  return std::nullopt;
}

BoundsMutation ParseBoundsMutation(const flutter::EncodableMap& args) {
  BoundsMutation mutation;
  mutation.x = TryGetDouble(args, "x");
  mutation.y = TryGetDouble(args, "y");
  const auto raw_width = TryGetDouble(args, "width");
  if (raw_width.has_value() && *raw_width > 0.0) {
    mutation.width = raw_width;
  }
  const auto raw_height = TryGetDouble(args, "height");
  if (raw_height.has_value() && *raw_height > 0.0) {
    mutation.height = raw_height;
  }
  const auto units = TryGetString(args, "units");
  mutation.is_logical = units.has_value() && *units == "logical";
  mutation.square_corners = TryGetBool(args, "squareCorners");
  mutation.always_on_top = TryGetBool(args, "alwaysOnTop");
  mutation.focus = TryGetBool(args, "focus").value_or(false);
  mutation.maximized = TryGetBool(args, "maximized");
  mutation.clamp_to_work_area =
      TryGetBool(args, "clampToWorkArea").value_or(false);
  return mutation;
}

UINT QueryWindowDpi(HWND hwnd) {
  UINT dpi = GetDpiForWindow(hwnd);
  if (dpi == 0) {
    dpi = FlutterDesktopGetDpiForHWND(hwnd);
  }
  return dpi == 0 ? 96u : dpi;
}

RECT QueryExtendedFrameRect(HWND hwnd, const RECT& window_rect) {
  RECT extended_rect = window_rect;
  if (FAILED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS,
                                   &extended_rect, sizeof(extended_rect)))) {
    return window_rect;
  }
  return extended_rect;
}

DwmFrameDeltas ComputeFrameDeltas(const RECT& window_rect,
                                  const RECT& extended_rect) {
  return DwmFrameDeltas{
      extended_rect.left - window_rect.left,
      extended_rect.top - window_rect.top,
      window_rect.right - extended_rect.right,
      window_rect.bottom - extended_rect.bottom,
  };
}

bool QuerySquareCorners(HWND hwnd) {
  DWORD preference = DWMWCP_DEFAULT;
  const HRESULT hr = DwmGetWindowAttribute(
      hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &preference, sizeof(preference));
  if (FAILED(hr)) {
    return false;
  }
  return preference == DWMWCP_DONOTROUND;
}

flutter::EncodableMap MakeRectMap(double x, double y, double width,
                                  double height) {
  return flutter::EncodableMap{
      {flutter::EncodableValue("x"), flutter::EncodableValue(x)},
      {flutter::EncodableValue("y"), flutter::EncodableValue(y)},
      {flutter::EncodableValue("width"), flutter::EncodableValue(width)},
      {flutter::EncodableValue("height"), flutter::EncodableValue(height)},
  };
}

flutter::EncodableMap MakeUnsupportedBounds() {
  return flutter::EncodableMap{
      {flutter::EncodableValue("supported"), flutter::EncodableValue(false)},
  };
}

// Converts GetWindowPlacement's workspace-coordinate rcNormalPosition to screen
// coordinates by offsetting by the monitor's work-area origin. Note: iconic
// windows have no live DWM extended frame, so invisible-border adjustment is
// omitted and minimized bounds are approximate normal coordinates.
RECT WorkspaceRectToScreenRect(const RECT& workspace_rect) {
  HMONITOR monitor = MonitorFromRect(&workspace_rect, MONITOR_DEFAULTTONEAREST);
  if (monitor == nullptr) {
    return workspace_rect;
  }
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  if (!GetMonitorInfo(monitor, &mi)) {
    return workspace_rect;
  }
  const LONG dx = mi.rcWork.left - mi.rcMonitor.left;
  const LONG dy = mi.rcWork.top - mi.rcMonitor.top;
  return RECT{workspace_rect.left + dx, workspace_rect.top + dy,
              workspace_rect.right + dx, workspace_rect.bottom + dy};
}

flutter::EncodableMap QueryWindowBounds(HWND hwnd) {
  if (hwnd == nullptr) {
    return MakeUnsupportedBounds();
  }
  const bool minimized = IsIconic(hwnd) != 0;
  const bool maximized = IsZoomed(hwnd) != 0;
  RECT extended_rect{};
  if (minimized) {
    WINDOWPLACEMENT placement{};
    placement.length = sizeof(WINDOWPLACEMENT);
    if (!GetWindowPlacement(hwnd, &placement)) {
      return MakeUnsupportedBounds();
    }
    extended_rect = WorkspaceRectToScreenRect(placement.rcNormalPosition);
  } else {
    RECT window_rect{};
    if (!GetWindowRect(hwnd, &window_rect)) {
      return MakeUnsupportedBounds();
    }
    extended_rect = QueryExtendedFrameRect(hwnd, window_rect);
  }
  const double dpr = static_cast<double>(QueryWindowDpi(hwnd)) / 96.0;
  const double phys_x = static_cast<double>(extended_rect.left);
  const double phys_y = static_cast<double>(extended_rect.top);
  const double phys_w =
      static_cast<double>(std::max<LONG>(0, extended_rect.right - extended_rect.left));
  const double phys_h =
      static_cast<double>(std::max<LONG>(0, extended_rect.bottom - extended_rect.top));
  const bool always_on_top =
      (GetWindowLongPtr(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;

  return flutter::EncodableMap{
      {flutter::EncodableValue("supported"), flutter::EncodableValue(true)},
      {flutter::EncodableValue("physical"),
       flutter::EncodableValue(MakeRectMap(phys_x, phys_y, phys_w, phys_h))},
      {flutter::EncodableValue("logical"),
       flutter::EncodableValue(MakeRectMap(phys_x / dpr, phys_y / dpr,
                                           phys_w / dpr, phys_h / dpr))},
      {flutter::EncodableValue("dpr"), flutter::EncodableValue(dpr)},
      {flutter::EncodableValue("alwaysOnTop"),
       flutter::EncodableValue(always_on_top)},
      {flutter::EncodableValue("squareCorners"),
       flutter::EncodableValue(QuerySquareCorners(hwnd))},
      {flutter::EncodableValue("maximized"),
       flutter::EncodableValue(maximized)},
      {flutter::EncodableValue("minimized"),
       flutter::EncodableValue(minimized)},
  };
}

double ResolveTargetDpr(const BoundsMutation& mutation,
                        const RECT& extended_rect, double current_dpr) {
  if (!mutation.is_logical) {
    return current_dpr;
  }
  const POINT probe = {
      mutation.x.has_value()
          ? static_cast<LONG>(std::llround(*mutation.x * current_dpr))
          : extended_rect.left,
      mutation.y.has_value()
          ? static_cast<LONG>(std::llround(*mutation.y * current_dpr))
          : extended_rect.top,
  };
  HMONITOR monitor = MonitorFromPoint(probe, MONITOR_DEFAULTTONEAREST);
  if (monitor == nullptr) {
    return current_dpr;
  }
  const UINT monitor_dpi = FlutterDesktopGetDpiForMonitor(monitor);
  return monitor_dpi != 0 ? static_cast<double>(monitor_dpi) / 96.0
                          : current_dpr;
}

RECT ResolveTargetPhysicalRect(const BoundsMutation& mutation,
                               const RECT& base_extended_rect, double scale) {
  const LONG target_x = mutation.x.has_value()
                            ? static_cast<LONG>(std::llround(*mutation.x * scale))
                            : base_extended_rect.left;
  const LONG target_y = mutation.y.has_value()
                            ? static_cast<LONG>(std::llround(*mutation.y * scale))
                            : base_extended_rect.top;
  const LONG base_w =
      std::max<LONG>(0, base_extended_rect.right - base_extended_rect.left);
  const LONG base_h =
      std::max<LONG>(0, base_extended_rect.bottom - base_extended_rect.top);
  const LONG target_w =
      mutation.width.has_value()
          ? std::max<LONG>(1, static_cast<LONG>(std::llround(*mutation.width * scale)))
          : base_w;
  const LONG target_h =
      mutation.height.has_value()
          ? std::max<LONG>(1, static_cast<LONG>(std::llround(*mutation.height * scale)))
          : base_h;
  return RECT{target_x, target_y, target_x + target_w, target_y + target_h};
}

void IssueSetWindowPos(HWND hwnd, const BoundsMutation& mutation,
                       const RECT& target_ext, const DwmFrameDeltas& deltas,
                       bool allow_zorder) {
  UINT flags = 0;
  if (!mutation.has_move()) {
    flags |= SWP_NOMOVE;
  }
  if (!mutation.has_size()) {
    flags |= SWP_NOSIZE;
  }
  HWND insert_after = nullptr;
  if (allow_zorder && mutation.always_on_top.has_value()) {
    insert_after = *mutation.always_on_top ? HWND_TOPMOST : HWND_NOTOPMOST;
  } else {
    flags |= SWP_NOZORDER;
  }
  if (!mutation.focus) {
    flags |= SWP_NOACTIVATE;
  }

  const int win_x = static_cast<int>(target_ext.left - deltas.left);
  const int win_y = static_cast<int>(target_ext.top - deltas.top);
  const int win_w = static_cast<int>(
      (target_ext.right - target_ext.left) + deltas.left + deltas.right);
  const int win_h = static_cast<int>(
      (target_ext.bottom - target_ext.top) + deltas.top + deltas.bottom);

  SetWindowPos(hwnd, insert_after, win_x, win_y, win_w, win_h, flags);
}

bool NeedsCorrectivePos(const BoundsMutation& mutation, const RECT& actual_ext,
                        const RECT& target_ext, UINT initial_dpi,
                        UINT post_dpi) {
  if (post_dpi != initial_dpi) {
    return true;
  }
  if (mutation.x.has_value() && actual_ext.left != target_ext.left) {
    return true;
  }
  if (mutation.y.has_value() && actual_ext.top != target_ext.top) {
    return true;
  }
  const LONG actual_w = actual_ext.right - actual_ext.left;
  const LONG target_w = target_ext.right - target_ext.left;
  if (mutation.width.has_value() && actual_w != target_w) {
    return true;
  }
  const LONG actual_h = actual_ext.bottom - actual_ext.top;
  const LONG target_h = target_ext.bottom - target_ext.top;
  return mutation.height.has_value() && actual_h != target_h;
}

RECT ClampToMonitorWorkArea(const RECT& target_ext) {
  HMONITOR monitor = MonitorFromRect(&target_ext, MONITOR_DEFAULTTONEAREST);
  if (monitor == nullptr) {
    return target_ext;
  }
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  if (!GetMonitorInfo(monitor, &mi)) {
    return target_ext;
  }
  const RECT& work = mi.rcWork;
  const LONG work_w = work.right - work.left;
  const LONG work_h = work.bottom - work.top;
  if (work_w <= 0 || work_h <= 0) {
    return target_ext;
  }
  const LONG target_w = std::max<LONG>(1, target_ext.right - target_ext.left);
  const LONG target_h = std::max<LONG>(1, target_ext.bottom - target_ext.top);
  const LONG clamped_w = std::min(target_w, work_w);
  const LONG clamped_h = std::min(target_h, work_h);
  const LONG clamped_x =
      std::clamp(target_ext.left, work.left, work.right - clamped_w);
  const LONG clamped_y =
      std::clamp(target_ext.top, work.top, work.bottom - clamped_h);
  return RECT{clamped_x, clamped_y, clamped_x + clamped_w,
              clamped_y + clamped_h};
}

RECT ResolveAndClampTargetPhysicalRect(const BoundsMutation& mutation,
                                       const RECT& base_extended_rect,
                                       double scale) {
  const RECT raw =
      ResolveTargetPhysicalRect(mutation, base_extended_rect, scale);
  return mutation.clamp_to_work_area ? ClampToMonitorWorkArea(raw) : raw;
}

void ApplyCorrectiveWindowPosIfNeeded(HWND hwnd, const BoundsMutation& mutation,
                                      const RECT& initial_ext,
                                      UINT initial_dpi) {
  RECT post_window_rect{};
  if (!GetWindowRect(hwnd, &post_window_rect)) {
    return;
  }
  const RECT post_ext = QueryExtendedFrameRect(hwnd, post_window_rect);
  const UINT post_dpi = QueryWindowDpi(hwnd);
  const double post_scale =
      mutation.is_logical ? (static_cast<double>(post_dpi) / 96.0) : 1.0;
  const RECT final_target_ext =
      ResolveAndClampTargetPhysicalRect(mutation, initial_ext, post_scale);
  if (!NeedsCorrectivePos(mutation, post_ext, final_target_ext, initial_dpi,
                          post_dpi)) {
    return;
  }
  const DwmFrameDeltas post_deltas =
      ComputeFrameDeltas(post_window_rect, post_ext);
  IssueSetWindowPos(hwnd, mutation, final_target_ext, post_deltas,
                    /*allow_zorder=*/false);
}

void EnsureVisibleForBoundsMutation(HWND hwnd, const BoundsMutation& mutation,
                                    bool defer_reveal, bool is_cloaked) {
  if (IsWindowVisible(hwnd)) {
    return;
  }
  if (!defer_reveal) {
    ShowWindow(hwnd, mutation.focus ? SW_SHOWNORMAL : SW_SHOWNOACTIVATE);
    return;
  }
  if (!is_cloaked) {
    return;
  }
  // Show while DWM-cloaked so DWMWA_EXTENDED_FRAME_BOUNDS reports real
  // shadow deltas without displaying any unpainted frame on screen.
  ShowWindow(hwnd, SW_SHOWNOACTIVATE);
  if (!IsWindowVisible(hwnd)) {
    ShowWindow(hwnd, SW_SHOWNOACTIVATE);
  }
}

void PrepareWindowVisibilityAndState(HWND hwnd,
                                     const BoundsMutation& mutation,
                                     bool defer_reveal, bool is_cloaked) {
  EnsureVisibleForBoundsMutation(hwnd, mutation, defer_reveal, is_cloaked);
  const bool unmaximize =
      mutation.maximized.has_value() && !*mutation.maximized;
  const bool needs_restore =
      mutation.has_move() || mutation.has_size() || unmaximize;
  if (needs_restore && (IsIconic(hwnd) || IsZoomed(hwnd))) {
    const int restore_cmd =
        (!defer_reveal && mutation.focus) ? SW_RESTORE : SW_SHOWNOACTIVATE;
    ShowWindow(hwnd, restore_cmd);
  } else if (!defer_reveal && mutation.focus && IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  }
  if (mutation.square_corners.has_value()) {
    DWORD preference =
        *mutation.square_corners ? DWMWCP_DONOTROUND : DWMWCP_DEFAULT;
    DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &preference,
                          sizeof(preference));
  }
}

void ApplyMaximizeAndFocus(HWND hwnd, const BoundsMutation& mutation,
                           bool defer_reveal, bool is_cloaked,
                           bool* pending_startup_maximized) {
  if (defer_reveal && pending_startup_maximized != nullptr &&
      mutation.maximized.has_value()) {
    *pending_startup_maximized = *mutation.maximized;
  }
  if (mutation.maximized.has_value() && *mutation.maximized) {
    if (!defer_reveal || is_cloaked) {
      ShowWindow(hwnd, SW_MAXIMIZE);
    }
  }
  if (!defer_reveal && mutation.focus) {
    BringWindowToTop(hwnd);
    SetForegroundWindow(hwnd);
  }
}

flutter::EncodableMap ApplyWindowBounds(HWND hwnd,
                                        const flutter::EncodableMap& args,
                                        bool defer_reveal, bool is_cloaked,
                                        bool* pending_startup_maximized) {
  if (hwnd == nullptr) {
    return MakeUnsupportedBounds();
  }
  BoundsMutation mutation = ParseBoundsMutation(args);
  if (defer_reveal) {
    mutation.focus = false;
  }
  PrepareWindowVisibilityAndState(hwnd, mutation, defer_reveal, is_cloaked);

  RECT window_rect{};
  if (!GetWindowRect(hwnd, &window_rect)) {
    return MakeUnsupportedBounds();
  }
  const RECT initial_ext = QueryExtendedFrameRect(hwnd, window_rect);
  const UINT initial_dpi = QueryWindowDpi(hwnd);
  const double initial_dpr = static_cast<double>(initial_dpi) / 96.0;

  if (mutation.has_move() || mutation.has_size() ||
      mutation.always_on_top.has_value()) {
    const double target_dpr =
        ResolveTargetDpr(mutation, initial_ext, initial_dpr);
    const double scale = mutation.is_logical ? target_dpr : 1.0;
    const RECT target_ext =
        ResolveAndClampTargetPhysicalRect(mutation, initial_ext, scale);
    const DwmFrameDeltas deltas = ComputeFrameDeltas(window_rect, initial_ext);
    IssueSetWindowPos(hwnd, mutation, target_ext, deltas,
                      /*allow_zorder=*/true);

    if (mutation.has_move() || mutation.has_size()) {
      ApplyCorrectiveWindowPosIfNeeded(hwnd, mutation, initial_ext,
                                       initial_dpi);
    }
  }

  ApplyMaximizeAndFocus(hwnd, mutation, defer_reveal, is_cloaked,
                        pending_startup_maximized);
  return QueryWindowBounds(hwnd);
}

const char* GpuPreferenceName(flutter::GpuPreference preference) {
  switch (preference) {
    case flutter::GpuPreference::HighPerformancePreference:
      return "highPerformance";
    case flutter::GpuPreference::LowPowerPreference:
      return "powerSaving";
    case flutter::GpuPreference::NoPreference:
      return "auto";
  }
  return "auto";
}

flutter::EncodableMap QueryGraphicsAdapterInfo(
    flutter::FlutterEngine* engine, flutter::GpuPreference gpu_preference) {
  flutter::EncodableMap info;
  info[flutter::EncodableValue("gpuPreference")] =
      flutter::EncodableValue(GpuPreferenceName(gpu_preference));
  if (!engine) {
    return info;
  }
  IDXGIAdapter* adapter = nullptr;
  if (!engine->GetGraphicsAdapter(&adapter) || adapter == nullptr) {
    return info;
  }
  DXGI_ADAPTER_DESC desc = {};
  const HRESULT hr = adapter->GetDesc(&desc);
  adapter->Release();
  if (SUCCEEDED(hr)) {
    info[flutter::EncodableValue("description")] =
        flutter::EncodableValue(Utf8FromUtf16(desc.Description));
    info[flutter::EncodableValue("vendorId")] =
        flutter::EncodableValue(static_cast<int32_t>(desc.VendorId));
    info[flutter::EncodableValue("dedicatedVideoMemoryMB")] =
        flutter::EncodableValue(
            static_cast<int32_t>(desc.DedicatedVideoMemory / (1024ULL * 1024ULL)));
  }
  return info;
}

std::wstring Utf16FromUtf8Path(const std::string& utf8_path) {
  if (utf8_path.empty()) {
    return {};
  }
  const int length = MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8_path.data(),
      static_cast<int>(utf8_path.size()), nullptr, 0);
  if (length <= 0) {
    return {};
  }
  std::wstring wide(static_cast<size_t>(length), L'\0');
  if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8_path.data(),
                          static_cast<int>(utf8_path.size()), wide.data(),
                          length) <= 0) {
    return {};
  }
  return wide;
}

bool RevealFileInExplorer(const flutter::EncodableMap& args) {
  const auto path = TryGetString(args, "path");
  if (!path.has_value() || path->empty()) {
    return false;
  }
  const std::wstring wide_path = Utf16FromUtf8Path(*path);
  if (wide_path.empty()) {
    return false;
  }
  PIDLIST_ABSOLUTE pidl = ILCreateFromPathW(wide_path.c_str());
  if (pidl == nullptr) {
    return false;
  }
  const HRESULT hr = SHOpenFolderAndSelectItems(pidl, 0, nullptr, 0);
  ILFree(pidl);
  return SUCCEEDED(hr);
}

const std::vector<uint8_t>* TryGetBytes(const flutter::EncodableMap& map,
                                        const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) {
    return nullptr;
  }
  return std::get_if<std::vector<uint8_t>>(&it->second);
}

std::vector<uint8_t> DecodePngToDib(const std::vector<uint8_t>& png) {
  if (png.empty() || png.size() > (std::numeric_limits<DWORD>::max)()) {
    return {};
  }
  Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)))) {
    return {};
  }
  Microsoft::WRL::ComPtr<IWICStream> stream;
  if (FAILED(factory->CreateStream(&stream)) ||
      FAILED(stream->InitializeFromMemory(const_cast<BYTE*>(png.data()),
                                          static_cast<DWORD>(png.size())))) {
    return {};
  }
  Microsoft::WRL::ComPtr<IWICBitmapDecoder> decoder;
  if (FAILED(factory->CreateDecoderFromStream(
          stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder))) {
    return {};
  }
  Microsoft::WRL::ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(decoder->GetFrame(0, &frame))) {
    return {};
  }
  UINT width = 0;
  UINT height = 0;
  if (FAILED(frame->GetSize(&width, &height)) || width == 0 || height == 0 ||
      width > 16384 || height > 16384) {
    return {};
  }
  Microsoft::WRL::ComPtr<IWICFormatConverter> converter;
  if (FAILED(factory->CreateFormatConverter(&converter)) ||
      FAILED(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppBGRA,
                                   WICBitmapDitherTypeNone, nullptr, 0.0,
                                   WICBitmapPaletteTypeCustom))) {
    return {};
  }
  Microsoft::WRL::ComPtr<IWICBitmapFlipRotator> flipper;
  if (FAILED(factory->CreateBitmapFlipRotator(&flipper)) ||
      FAILED(flipper->Initialize(converter.Get(),
                                 WICBitmapTransformFlipVertical))) {
    return {};
  }
  const uint64_t stride64 = static_cast<uint64_t>(width) * 4ULL;
  const uint64_t pixel_bytes64 = stride64 * static_cast<uint64_t>(height);
  if (pixel_bytes64 > (std::numeric_limits<UINT>::max)()) {
    return {};
  }
  const UINT stride = static_cast<UINT>(stride64);
  const UINT pixel_bytes = static_cast<UINT>(pixel_bytes64);

  std::vector<uint8_t> dib(sizeof(BITMAPINFOHEADER) + pixel_bytes, 0);
  BITMAPINFOHEADER header{};
  header.biSize = sizeof(BITMAPINFOHEADER);
  header.biWidth = static_cast<LONG>(width);
  header.biHeight = static_cast<LONG>(height);  // Positive = bottom-up CF_DIB.
  header.biPlanes = 1;
  header.biBitCount = 32;
  header.biCompression = BI_RGB;
  header.biSizeImage = pixel_bytes;
  std::memcpy(dib.data(), &header, sizeof(header));

  if (FAILED(flipper->CopyPixels(nullptr, stride, pixel_bytes,
                                 dib.data() + sizeof(BITMAPINFOHEADER)))) {
    return {};
  }
  return dib;
}

bool SetClipboardBytes(UINT format, const std::vector<uint8_t>& bytes) {
  if (format == 0 || bytes.empty()) {
    return false;
  }
  HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE, bytes.size());
  if (mem == nullptr) {
    return false;
  }
  void* dst = GlobalLock(mem);
  if (dst == nullptr) {
    GlobalFree(mem);
    return false;
  }
  std::memcpy(dst, bytes.data(), bytes.size());
  GlobalUnlock(mem);
  if (SetClipboardData(format, mem) == nullptr) {
    GlobalFree(mem);
    return false;
  }
  return true;
}

bool CopyPngToClipboard(HWND hwnd, const flutter::EncodableMap& args) {
  if (hwnd == nullptr) {
    return false;
  }
  const auto* png = TryGetBytes(args, "png");
  if (png == nullptr || png->empty()) {
    return false;
  }
  const std::vector<uint8_t> dib = DecodePngToDib(*png);

  bool opened = false;
  for (int attempt = 0; attempt < 3; ++attempt) {
    if (OpenClipboard(hwnd) != 0) {
      opened = true;
      break;
    }
    if (attempt + 1 < 3) {
      Sleep(10);
    }
  }
  if (!opened) {
    return false;
  }

  bool ok = false;
  if (EmptyClipboard() != 0) {
    const UINT png_format = RegisterClipboardFormatW(L"PNG");
    const bool wrote_png = SetClipboardBytes(png_format, *png);
    const bool wrote_dib = !dib.empty() && SetClipboardBytes(CF_DIB, dib);
    ok = wrote_png || wrote_dib;
  }
  CloseClipboard();
  return ok;
}

std::optional<std::string> ReadFontFamilyName(IDWriteFontFamily* family) {
  Microsoft::WRL::ComPtr<IDWriteLocalizedStrings> names;
  if (FAILED(family->GetFamilyNames(&names)) || !names ||
      names->GetCount() == 0) {
    return std::nullopt;
  }
  UINT32 locale_index = 0;
  BOOL exists = FALSE;
  if (FAILED(names->FindLocaleName(L"en-us", &locale_index, &exists)) ||
      !exists) {
    locale_index = 0;
  }
  UINT32 length = 0;
  if (FAILED(names->GetStringLength(locale_index, &length)) || length == 0 ||
      length >= UNICODE_STRING_MAX_CHARS) {
    return std::nullopt;
  }
  std::wstring wide_name(static_cast<size_t>(length) + 1, L'\0');
  if (FAILED(names->GetString(locale_index, wide_name.data(), length + 1))) {
    return std::nullopt;
  }
  std::string utf8_name = Utf8FromUtf16(wide_name.c_str());
  if (utf8_name.empty()) {
    return std::nullopt;
  }
  return utf8_name;
}

bool IsFontFamilyMonospace(IDWriteFontFamily* family) {
  Microsoft::WRL::ComPtr<IDWriteFont> font;
  if (FAILED(family->GetFirstMatchingFont(
          DWRITE_FONT_WEIGHT_NORMAL, DWRITE_FONT_STRETCH_NORMAL,
          DWRITE_FONT_STYLE_NORMAL, &font)) ||
      !font) {
    if (FAILED(family->GetFont(0, &font)) || !font) {
      return false;
    }
  }
  Microsoft::WRL::ComPtr<IDWriteFont1> font1;
  if (FAILED(font.As(&font1)) || !font1) {
    return false;
  }
  return font1->IsMonospacedFont() != FALSE;
}

std::string FormatStepHresult(const char* step, HRESULT hr) {
  char buffer[160];
  std::snprintf(buffer, sizeof(buffer), "%s failed (HRESULT=0x%08lX).", step,
                static_cast<unsigned long>(hr));
  return std::string(buffer);
}

std::optional<flutter::EncodableList> QuerySystemFonts(
    std::string* error_message) {
  Microsoft::WRL::ComPtr<IDWriteFactory> factory;
  const HRESULT factory_hr = DWriteCreateFactory(
      DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
      reinterpret_cast<IUnknown**>(factory.GetAddressOf()));
  if (FAILED(factory_hr) || !factory) {
    if (error_message != nullptr) {
      *error_message = FormatStepHresult("DWriteCreateFactory", factory_hr);
    }
    return std::nullopt;
  }
  Microsoft::WRL::ComPtr<IDWriteFontCollection> collection;
  const HRESULT collection_hr =
      factory->GetSystemFontCollection(&collection, TRUE);
  if (FAILED(collection_hr) || !collection) {
    if (error_message != nullptr) {
      *error_message =
          FormatStepHresult("GetSystemFontCollection", collection_hr);
    }
    return std::nullopt;
  }
  const UINT32 family_count = collection->GetFontFamilyCount();
  flutter::EncodableList results;
  results.reserve(family_count);
  for (UINT32 i = 0; i < family_count; ++i) {
    Microsoft::WRL::ComPtr<IDWriteFontFamily> family;
    if (FAILED(collection->GetFontFamily(i, &family)) || !family ||
        family->GetFontCount() == 0) {
      continue;
    }
    const auto name = ReadFontFamilyName(family.Get());
    if (!name.has_value()) {
      continue;
    }
    flutter::EncodableMap entry;
    entry[flutter::EncodableValue("family")] = flutter::EncodableValue(*name);
    entry[flutter::EncodableValue("monospace")] =
        flutter::EncodableValue(IsFontFamilyMonospace(family.Get()));
    results.push_back(flutter::EncodableValue(std::move(entry)));
  }
  return results;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool initial_maximized)
    : project_(project), startup_maximized_(initial_maximized) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "fterm/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "getGraphicsAdapterInfo") {
          auto* engine =
              flutter_controller_ ? flutter_controller_->engine() : nullptr;
          result->Success(flutter::EncodableValue(
              QueryGraphicsAdapterInfo(engine, project_.gpu_preference())));
          return;
        }
        if (call.method_name() == "getBounds") {
          result->Success(
              flutter::EncodableValue(QueryWindowBounds(GetHandle())));
          return;
        }
        if (call.method_name() == "setBounds") {
          const auto* args = call.arguments() != nullptr
                                 ? std::get_if<flutter::EncodableMap>(
                                       call.arguments())
                                 : nullptr;
          if (args == nullptr) {
            result->Error("INVALID_ARGUMENTS",
                          "setBounds expects a map of window bounds options.");
            return;
          }
          result->Success(flutter::EncodableValue(ApplyWindowBounds(
              GetHandle(), *args, /*defer_reveal=*/!startup_revealed_,
              IsCloaked(), &startup_maximized_)));
          return;
        }
        if (call.method_name() == "revealWindow") {
          ArmStartupReveal();
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (call.method_name() == "revealFile") {
          const auto* args = call.arguments() != nullptr
                                 ? std::get_if<flutter::EncodableMap>(
                                       call.arguments())
                                 : nullptr;
          if (args == nullptr) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          result->Success(flutter::EncodableValue(RevealFileInExplorer(*args)));
          return;
        }
        if (call.method_name() == "copyPngToClipboard") {
          const auto* args = call.arguments() != nullptr
                                 ? std::get_if<flutter::EncodableMap>(
                                       call.arguments())
                                 : nullptr;
          if (args == nullptr) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          result->Success(
              flutter::EncodableValue(CopyPngToClipboard(GetHandle(), *args)));
          return;
        }
        if (call.method_name() == "listSystemFonts") {
          std::string error_message;
          auto fonts = QuerySystemFonts(&error_message);
          if (!fonts.has_value()) {
            result->Error("FONT_QUERY_FAILED", error_message);
            return;
          }
          result->Success(flutter::EncodableValue(std::move(*fonts)));
          return;
        }
        result->NotImplemented();
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Keep the window cloaked until Dart restores saved bounds and commits the
  // first shell frame via `revealWindow`. A 2-second safety timer guarantees
  // interactive launches still appear even if Dart startup aborts early, while
  // skipping headless `--internal-swap-update` self-update runs.
  const auto& launch_args = project_.dart_entrypoint_arguments();
  const bool is_internal_swap =
      !launch_args.empty() && launch_args.front() == "--internal-swap-update";
  if (!is_internal_swap) {
    SetTimer(GetHandle(), kStartupRevealFallbackTimerId,
             kStartupRevealFallbackMs, nullptr);
  }

  // Kick off the initial Flutter frame immediately while the window is cloaked.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::ArmStartupReveal() {
  if (startup_revealed_ || startup_reveal_armed_) {
    return;
  }
  startup_reveal_armed_ = true;
  if (flutter_controller_ && flutter_controller_->engine()) {
    flutter_controller_->engine()->SetNextFrameCallback([this]() {
      RevealStartupWindow();
    });
    flutter_controller_->ForceRedraw();
    return;
  }
  RevealStartupWindow();
}

void FlutterWindow::RevealStartupWindow() {
  if (startup_revealed_) {
    return;
  }
  startup_revealed_ = true;
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  KillTimer(hwnd, kStartupRevealFallbackTimerId);
  Show(startup_maximized_);
  SetCloaked(false);
  if (!IsIconic(hwnd)) {
    BringWindowToTop(hwnd);
    SetForegroundWindow(hwnd);
    FocusChildContent();
  }
}

void FlutterWindow::OnDestroy() {
  if (HWND hwnd = GetHandle()) {
    KillTimer(hwnd, kStartupRevealFallbackTimerId);
  }
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_TIMER:
      if (wparam == kStartupRevealFallbackTimerId) {
        RevealStartupWindow();
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_ENTERSIZEMOVE:
      if (window_channel_) {
        window_channel_->InvokeMethod(
            "windowSizeMoveChanged",
            std::make_unique<flutter::EncodableValue>(true));
      }
      break;
    case WM_EXITSIZEMOVE:
      if (window_channel_) {
        window_channel_->InvokeMethod(
            "windowSizeMoveChanged",
            std::make_unique<flutter::EncodableValue>(false));
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
