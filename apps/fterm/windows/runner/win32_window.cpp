#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cmath>

#include "resource.h"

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

  UpdateTheme(window);
  SetCloaked(true);
  if (initial_maximized && is_cloaked_) {
    ShowCloaked(/*maximized=*/true);
  }

  return OnCreate();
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
  if (child_content_ != nullptr) {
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
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::Destroy() {
  OnDestroy();

  is_cloaked_ = false;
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
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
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
