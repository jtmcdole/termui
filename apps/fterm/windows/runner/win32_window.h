#ifndef RUNNER_WIN32_WINDOW_H_
#define RUNNER_WIN32_WINDOW_H_

#include <windows.h>

#include <functional>
#include <memory>
#include <string>

// A class abstraction for a high DPI-aware Win32 Window. Intended to be
// inherited from by classes that wish to specialize with custom
// rendering and input handling
class Win32Window {
 public:
  struct Point {
    int x;
    int y;
    Point(int x, int y) : x(x), y(y) {}
  };

  struct Size {
    unsigned int width;
    unsigned int height;
    Size(unsigned int width, unsigned int height)
        : width(width), height(height) {}
  };

  enum class WindowFrameMode {
    kSystem,
    kIntegrated,
  };

  Win32Window();
  virtual ~Win32Window();

  // Configures the initial decoration frame mode before Create() is called.
  void SetFrameMode(WindowFrameMode mode);

  // Returns the active decoration frame mode.
  WindowFrameMode frame_mode() const { return frame_mode_; }

  // Switches the decoration frame mode live on an existing HWND without
  // recreating the window or restarting the Flutter engine. Returns true when
  // the mode changed.
  bool ApplyFrameModeLive(WindowFrameMode mode);

  // Creates a win32 window with |title| that is positioned and sized using
  // |origin| and |size|. New windows are created on the monitor nearest
  // |origin| (scaled by |probe_dpr| into physical virtual-screen coordinates)
  // and scaled from logical to physical pixels using that monitor's DPI. When
  // |clamp_to_work_area| is true, the resulting rect is clamped into the
  // monitor's work area. The window is cloaked/invisible until revealed.
  // Returns true if the window was created successfully.
  bool Create(const std::wstring& title, const Point& origin, const Size& size,
              bool clamp_to_work_area = false, bool initial_maximized = false,
              double probe_dpr = 1.0);

  // Show the current window (optionally maximized). Returns true if visible.
  bool Show(bool maximized = false);

  // Shows the window while DWM-cloaked so DWM extended frame bounds and client
  // sizing are computed without displaying any pixels on screen.
  bool ShowCloaked(bool maximized = false);

  // Cloaks or uncloaks the window via DWMWA_CLOAK.
  bool SetCloaked(bool cloaked);

  // Returns whether the window is currently DWM-cloaked.
  bool IsCloaked() const { return is_cloaked_; }

  // Moves keyboard focus to the hosted Flutter child window when present.
  void FocusChildContent();

  // Release OS resources associated with window.
  void Destroy();

  // Inserts |content| into the window tree.
  void SetChildContent(HWND content);

  // Returns the backing Window handle to enable clients to set icon and other
  // window properties. Returns nullptr if the window has been destroyed.
  HWND GetHandle();

  // If true, closing this window will quit the application.
  void SetQuitOnClose(bool quit_on_close);

  // Return a RECT representing the bounds of the current client area.
  RECT GetClientArea();

  // Returns the effective DPI for |hwnd|, falling back to 96 if unavailable.
  static UINT QueryWindowDpi(HWND hwnd);

 protected:
  // Processes and route salient window messages for mouse handling,
  // size change and DPI. Delegates handling of these to member overloads that
  // inheriting classes can handle.
  virtual LRESULT MessageHandler(HWND window,
                                 UINT const message,
                                 WPARAM const wparam,
                                 LPARAM const lparam) noexcept;

  // Called when CreateAndShow is called, allowing subclass window-related
  // setup. Subclasses should return false if setup fails.
  virtual bool OnCreate();

  // Called when Destroy is called.
  virtual void OnDestroy();

  // Removes the FLUTTERVIEW WM_NCHITTEST subclass hook if currently installed.
  void DetachChildContentHooks();

  // Returns the hosted child HWND, or nullptr if unset.
  HWND GetChildContent() const { return child_content_; }

 private:
  friend class WindowClassRegistrar;

  static LRESULT CALLBACK ChildHitTestSubclassProc(HWND hwnd,
                                                   UINT message,
                                                   WPARAM wparam,
                                                   LPARAM lparam,
                                                   UINT_PTR subclass_id,
                                                   DWORD_PTR ref_data) noexcept;

  LRESULT HitTestTopBand(POINT screen_pt) const;
  void HandleDpiChanged(HWND hwnd, WPARAM wparam, LPARAM lparam);
  bool HandleGetMinMaxInfo(HWND hwnd, MINMAXINFO* mmi);
  static void HandleSettingChange(HWND hwnd, LPARAM lparam);

  // OS callback called by message pump. Handles the WM_NCCREATE message which
  // is passed when the non-client area is being created and enables automatic
  // non-client DPI scaling so that the non-client area automatically
  // responds to changes in DPI. All other messages are handled by
  // MessageHandler.
  static LRESULT CALLBACK WndProc(HWND const window,
                                  UINT const message,
                                  WPARAM const wparam,
                                  LPARAM const lparam) noexcept;

  // Retrieves a class instance pointer for |window|
  static Win32Window* GetThisFromHandle(HWND const window) noexcept;

  // Update the window frame's theme to match the system theme.
  static void UpdateTheme(HWND const window);

  bool quit_on_close_ = false;
  bool is_cloaked_ = false;
  bool child_subclass_installed_ = false;
  WindowFrameMode frame_mode_ = WindowFrameMode::kSystem;
  UINT last_dpi_ = 0;
  UINT pending_dpi_ = 0;

  // window handle for top level window.
  HWND window_handle_ = nullptr;

  // window handle for hosted content.
  HWND child_content_ = nullptr;
};

#endif  // RUNNER_WIN32_WINDOW_H_
