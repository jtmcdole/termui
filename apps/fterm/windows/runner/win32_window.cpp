#include "win32_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <cwchar>

#include "resource.h"
#include "window_frame_math.h"

namespace {

/// Window attribute that cloaks the window in DWM without hiding its HWND.
#ifndef DWMWA_CLOAK
#define DWMWA_CLOAK 13
#endif

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr UINT_PTR kChildHitTestSubclassId = 0x4654524Du;
constexpr int kAutoHideTaskbarInsetPx = 2;

void ApplyAutoHideTaskbarInsets(const RECT& monitor_rect, RECT* client_rect) {
  const bool flush_left = client_rect->left == monitor_rect.left;
  const bool flush_top = client_rect->top == monitor_rect.top;
  const bool flush_right = client_rect->right == monitor_rect.right;
  const bool flush_bottom = client_rect->bottom == monitor_rect.bottom;
  if (!flush_left && !flush_top && !flush_right && !flush_bottom) {
    return;
  }
  APPBARDATA state_data{};
  state_data.cbSize = sizeof(state_data);
  if ((SHAppBarMessage(ABM_GETSTATE, &state_data) & ABS_AUTOHIDE) == 0) {
    return;
  }
  auto has_autohide_bar = [&](UINT edge, bool flush) -> bool {
    if (!flush) {
      return false;
    }
    APPBARDATA query{};
    query.cbSize = sizeof(query);
    query.uEdge = edge;
    query.rc = monitor_rect;
    return SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &query) != 0;
  };
  const fterm::frame::EdgeSet edges{
      has_autohide_bar(ABE_LEFT, flush_left),
      has_autohide_bar(ABE_TOP, flush_top),
      has_autohide_bar(ABE_RIGHT, flush_right),
      has_autohide_bar(ABE_BOTTOM, flush_bottom),
  };
  const fterm::frame::IntRect inset = fterm::frame::ApplyEdgeInsets(
      fterm::frame::IntRect{
          static_cast<int>(client_rect->left),
          static_cast<int>(client_rect->top),
          static_cast<int>(client_rect->right),
          static_cast<int>(client_rect->bottom),
      },
      edges, kAutoHideTaskbarInsetPx);
  client_rect->left = static_cast<LONG>(inset.left);
  client_rect->top = static_cast<LONG>(inset.top);
  client_rect->right = static_cast<LONG>(inset.right);
  client_rect->bottom = static_cast<LONG>(inset.bottom);
}

fterm::frame::IntSize QueryInvisibleFrameExtents(HWND hwnd) {
  if (!IsWindowVisible(hwnd) || IsIconic(hwnd) || IsZoomed(hwnd)) {
    return {};
  }
  RECT window_rect{};
  RECT extended_rect{};
  if (!GetWindowRect(hwnd, &window_rect) ||
      FAILED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS,
                                   &extended_rect, sizeof(extended_rect)))) {
    return {};
  }
  return fterm::frame::ComputeInvisibleFrameExtents(
      fterm::frame::IntRect{
          static_cast<int>(window_rect.left),
          static_cast<int>(window_rect.top),
          static_cast<int>(window_rect.right),
          static_cast<int>(window_rect.bottom),
      },
      fterm::frame::IntRect{
          static_cast<int>(extended_rect.left),
          static_cast<int>(extended_rect.top),
          static_cast<int>(extended_rect.right),
          static_cast<int>(extended_rect.bottom),
      });
}

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical scaler values to physical using passed in
// scale factor.
int Scale(int source, double scale_factor) {
  return static_cast<int>(std::llround(static_cast<double>(source) * scale_factor));
}

RECT ClampStartupRectToMonitorWorkArea(const RECT& desired) {
  HMONITOR monitor = MonitorFromRect(&desired, MONITOR_DEFAULTTONEAREST);
  if (monitor == nullptr) {
    return desired;
  }
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  if (!GetMonitorInfo(monitor, &mi)) {
    return desired;
  }
  const RECT& work = mi.rcWork;
  const LONG work_w = work.right - work.left;
  const LONG work_h = work.bottom - work.top;
  if (work_w <= 0 || work_h <= 0) {
    return desired;
  }
  const LONG desired_w = std::max<LONG>(1, desired.right - desired.left);
  const LONG desired_h = std::max<LONG>(1, desired.bottom - desired.top);
  const LONG clamped_w = std::min(desired_w, work_w);
  const LONG clamped_h = std::min(desired_h, work_h);
  const LONG clamped_x =
      std::clamp(desired.left, work.left, work.right - clamped_w);
  const LONG clamped_y =
      std::clamp(desired.top, work.top, work.bottom - clamped_h);
  return RECT{clamped_x, clamped_y, clamped_x + clamped_w,
              clamped_y + clamped_h};
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    // Match fterm's default dark surface (#0D1017) so resize/maximize
    // invalidations never flash white. Ownership transfers to Win32 on
    // RegisterClass and the system frees the brush on UnregisterClass.
    HBRUSH background_brush = CreateSolidBrush(RGB(0x0D, 0x10, 0x17));
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = background_brush;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    if (RegisterClass(&window_class) == 0) {
      if (background_brush != nullptr) {
        DeleteObject(background_brush);
      }
    } else {
      class_registered_ = true;
    }
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  if (UnregisterClass(kWindowClassName, GetModuleHandle(nullptr)) != 0) {
    class_registered_ = false;
  }
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size,
                         bool clamp_to_work_area,
                         bool initial_maximized,
                         double probe_dpr) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const double probe_scale = (std::isfinite(probe_dpr) && probe_dpr > 0.0)
                                 ? std::clamp(probe_dpr, 0.25, 16.0)
                                 : 1.0;
  const POINT target_point = {
      static_cast<LONG>(Scale(origin.x, probe_scale)),
      static_cast<LONG>(Scale(origin.y, probe_scale)),
  };
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;

  const int phys_x = Scale(origin.x, scale_factor);
  const int phys_y = Scale(origin.y, scale_factor);
  const int phys_w = Scale(static_cast<int>(size.width), scale_factor);
  const int phys_h = Scale(static_cast<int>(size.height), scale_factor);
  RECT rect{phys_x, phys_y, phys_x + phys_w, phys_y + phys_h};
  if (clamp_to_work_area) {
    rect = ClampStartupRectToMonitorWorkArea(rect);
  }

  HWND window = CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top,
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  last_dpi_ = QueryWindowDpi(window);

  if (frame_mode_ == WindowFrameMode::kIntegrated) {
    SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                     SWP_NOACTIVATE | SWP_NOOWNERZORDER);
  }

  UpdateTheme(window);
  SetCloaked(true);
  if (initial_maximized && is_cloaked_) {
    ShowCloaked(/*maximized=*/true);
  }

  return OnCreate();
}

void Win32Window::SetFrameMode(WindowFrameMode mode) {
  frame_mode_ = mode;
}

bool Win32Window::ApplyFrameModeLive(WindowFrameMode mode) {
  if (mode == frame_mode_) {
    return false;
  }
  frame_mode_ = mode;
  if (window_handle_ != nullptr) {
    SetWindowPos(window_handle_, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                     SWP_NOACTIVATE | SWP_NOOWNERZORDER);
    if (child_content_ != nullptr) {
      const RECT rect = GetClientArea();
      MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                 rect.bottom - rect.top, TRUE);
    }
    UpdateTheme(window_handle_);
    RedrawWindow(window_handle_, nullptr, nullptr,
                 RDW_FRAME | RDW_INVALIDATE | RDW_UPDATENOW);
  }
  return true;
}

void Win32Window::DetachChildContentHooks() {
  if (child_subclass_installed_ && child_content_ != nullptr) {
    RemoveWindowSubclass(child_content_, &Win32Window::ChildHitTestSubclassProc,
                         kChildHitTestSubclassId);
    child_subclass_installed_ = false;
  }
}

LRESULT Win32Window::HitTestTopBand(POINT screen_pt) const {
  if (window_handle_ == nullptr ||
      frame_mode_ != WindowFrameMode::kIntegrated || IsZoomed(window_handle_)) {
    return HTCLIENT;
  }
  const UINT dpi = QueryWindowDpi(window_handle_);
  const int band = GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi);
  const int corner = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) +
                     GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
  POINT client_pt = screen_pt;
  if (!ScreenToClient(window_handle_, &client_pt)) {
    return HTCLIENT;
  }
  RECT client_rect{};
  if (!GetClientRect(window_handle_, &client_rect)) {
    return HTCLIENT;
  }
  const int client_width =
      static_cast<int>(client_rect.right - client_rect.left);
  switch (fterm::frame::ClassifyTopBand(static_cast<int>(client_pt.x),
                                        static_cast<int>(client_pt.y),
                                        client_width, band, corner)) {
    case fterm::frame::TopBandHit::kTopLeft:
      return HTTOPLEFT;
    case fterm::frame::TopBandHit::kTop:
      return HTTOP;
    case fterm::frame::TopBandHit::kTopRight:
      return HTTOPRIGHT;
    case fterm::frame::TopBandHit::kNone:
      return HTCLIENT;
  }
  return HTCLIENT;
}

// static
LRESULT CALLBACK Win32Window::ChildHitTestSubclassProc(
    HWND hwnd,
    UINT message,
    WPARAM wparam,
    LPARAM lparam,
    UINT_PTR subclass_id,
    DWORD_PTR ref_data) noexcept {
  auto* owner = reinterpret_cast<Win32Window*>(ref_data);
  if (message == WM_NCHITTEST) {
    if (owner != nullptr && GetCapture() != hwnd) {
      const POINT pt{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      if (owner->HitTestTopBand(pt) != HTCLIENT) {
        return HTTRANSPARENT;
      }
    }
  } else if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(hwnd, &Win32Window::ChildHitTestSubclassProc,
                         subclass_id);
    if (owner != nullptr && owner->child_content_ == hwnd) {
      owner->child_subclass_installed_ = false;
    }
  }
  return DefSubclassProc(hwnd, message, wparam, lparam);
}

bool Win32Window::SetCloaked(bool cloaked) {
  if (!window_handle_) {
    is_cloaked_ = false;
    return false;
  }
  BOOL value = cloaked ? TRUE : FALSE;
  const HRESULT hr =
      DwmSetWindowAttribute(window_handle_, DWMWA_CLOAK, &value, sizeof(value));
  if (SUCCEEDED(hr)) {
    is_cloaked_ = cloaked;
    return true;
  }
  return false;
}

bool Win32Window::ShowCloaked(bool maximized) {
  if (!window_handle_ || !is_cloaked_) {
    return false;
  }
  const int cmd = maximized ? SW_SHOWMAXIMIZED : SW_SHOWNOACTIVATE;
  const bool shown = ShowWindow(window_handle_, cmd) != FALSE;
  const bool needs_maximize_retry =
      maximized && !IsZoomed(window_handle_) && !IsIconic(window_handle_);
  if (!IsWindowVisible(window_handle_) || needs_maximize_retry) {
    // Win32 ignores the nCmdShow argument on a process's first ShowWindow call
    // when the parent passed STARTF_USESHOWWINDOW (e.g. SW_HIDE or
    // SW_SHOWNORMAL). A second call applies the requested visibility/maximize.
    ShowWindow(window_handle_, cmd);
  }
  return shown || IsWindowVisible(window_handle_) != FALSE;
}

bool Win32Window::Show(bool maximized) {
  if (!window_handle_) {
    return false;
  }
  const int first_cmd = maximized ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
  const int retry_cmd = maximized ? SW_SHOWMAXIMIZED : SW_SHOW;
  const bool shown = ShowWindow(window_handle_, first_cmd) != FALSE;
  const bool needs_maximize_retry =
      maximized && !IsZoomed(window_handle_) && !IsIconic(window_handle_);
  if (!IsWindowVisible(window_handle_) || needs_maximize_retry) {
    // Win32 ignores the nCmdShow argument on a process's first ShowWindow call
    // when the parent passed STARTF_USESHOWWINDOW (e.g. SW_HIDE from Dart's
    // ProcessStartMode.detached or SW_SHOWNORMAL from Explorer). A second call
    // guarantees the requested visibility and maximized state.
    ShowWindow(window_handle_, retry_cmd);
  }
  return shown || IsWindowVisible(window_handle_) != FALSE;
}

void Win32Window::FocusChildContent() {
  if (child_content_ != nullptr && IsWindow(child_content_)) {
    SetFocus(child_content_);
  }
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_NCCALCSIZE: {
      if (frame_mode_ != WindowFrameMode::kIntegrated) {
        break;
      }
      RECT* rect = wparam != FALSE
                       ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                       : reinterpret_cast<RECT*>(lparam);
      if (IsZoomed(hwnd)) {
        HMONITOR mon = MonitorFromRect(rect, MONITOR_DEFAULTTONEAREST);
        MONITORINFO mi{};
        mi.cbSize = sizeof(mi);
        if (mon != nullptr && GetMonitorInfo(mon, &mi)) {
          *rect = mi.rcWork;
          ApplyAutoHideTaskbarInsets(mi.rcMonitor, rect);
          return 0;
        }
      }
      const LONG original_top = rect->top;
      const LRESULT result = DefWindowProc(hwnd, message, wparam, lparam);
      if (result != 0) {
        return result;
      }
      rect->top = original_top;
      return 0;
    }

    case WM_NCHITTEST: {
      if (frame_mode_ != WindowFrameMode::kIntegrated) {
        break;
      }
      const LRESULT base_hit = DefWindowProc(hwnd, message, wparam, lparam);
      if (base_hit != HTCLIENT) {
        return base_hit;
      }
      return HitTestTopBand(POINT{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)});
    }

    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED:
      HandleDpiChanged(hwnd, wparam, lparam);
      return 0;

    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_GETMINMAXINFO:
      if (HandleGetMinMaxInfo(hwnd, reinterpret_cast<MINMAXINFO*>(lparam))) {
        return 0;
      }
      break;

    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE && HIWORD(wparam) == 0) {
        FocusChildContent();
      }
      return 0;

    case WM_SETTINGCHANGE:
      HandleSettingChange(hwnd, lparam);
      break;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::Destroy() {
  OnDestroy();
  DetachChildContentHooks();
  child_content_ = nullptr;

  is_cloaked_ = false;
  last_dpi_ = 0;
  pending_dpi_ = 0;
  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  DetachChildContentHooks();
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
  if (child_content_ != nullptr) {
    child_subclass_installed_ =
        SetWindowSubclass(child_content_,
                          &Win32Window::ChildHitTestSubclassProc,
                          kChildHitTestSubclassId,
                          reinterpret_cast<DWORD_PTR>(this)) != FALSE;
  }
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

// static
UINT Win32Window::QueryWindowDpi(HWND hwnd) {
  UINT dpi = GetDpiForWindow(hwnd);
  if (dpi == 0) {
    dpi = FlutterDesktopGetDpiForHWND(hwnd);
  }
  return dpi == 0 ? 96u : dpi;
}

void Win32Window::HandleDpiChanged(HWND hwnd, WPARAM wparam, LPARAM lparam) {
  const UINT prev_pending = pending_dpi_;
  pending_dpi_ = HIWORD(wparam);
  auto* new_rect = reinterpret_cast<RECT*>(lparam);
  const LONG new_width = new_rect->right - new_rect->left;
  const LONG new_height = new_rect->bottom - new_rect->top;

  SetWindowPos(hwnd, nullptr, new_rect->left, new_rect->top, new_width,
               new_height, SWP_NOZORDER | SWP_NOACTIVATE);
  pending_dpi_ = prev_pending;
  if (window_handle_ == hwnd) {
    last_dpi_ = QueryWindowDpi(hwnd);
  }
}

bool Win32Window::HandleGetMinMaxInfo(HWND hwnd, MINMAXINFO* mmi) {
  if (mmi == nullptr) {
    return false;
  }
  const UINT target_dpi =
      pending_dpi_ != 0 ? pending_dpi_ : QueryWindowDpi(hwnd);
  if (pending_dpi_ == 0) {
    last_dpi_ = target_dpi;
  }
  const UINT rescale_from_dpi = pending_dpi_ != 0 ? last_dpi_ : 0;
  const fterm::frame::IntSize invisible_extents =
      fterm::frame::RescaleFrameExtentsForDpi(QueryInvisibleFrameExtents(hwnd),
                                              rescale_from_dpi, target_dpi);
  const fterm::frame::IntSize min_size = fterm::frame::ComputeMinTrackSize(
      fterm::frame::IntSize{fterm::frame::kMinWindowWidthLogical,
                            fterm::frame::kMinWindowHeightLogical},
      target_dpi, invisible_extents);
  mmi->ptMinTrackSize.x =
      std::max<LONG>(mmi->ptMinTrackSize.x, static_cast<LONG>(min_size.width));
  mmi->ptMinTrackSize.y =
      std::max<LONG>(mmi->ptMinTrackSize.y, static_cast<LONG>(min_size.height));
  return true;
}

// static
void Win32Window::HandleSettingChange(HWND hwnd, LPARAM lparam) {
  if (lparam != 0 &&
      std::wcscmp(reinterpret_cast<const wchar_t*>(lparam),
                  L"ImmersiveColorSet") == 0) {
    UpdateTheme(hwnd);
  }
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
