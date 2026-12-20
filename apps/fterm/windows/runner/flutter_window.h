#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(
      const flutter::DartProject& project,
      bool initial_maximized = false,
      Win32Window::WindowFrameMode initial_frame_mode =
          Win32Window::WindowFrameMode::kIntegrated);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Arms first-frame reveal once Dart finishes startup layout.
  void ArmStartupReveal();

  // Reveals and uncloaks the startup window once a frame is committed (or
  // when the safety fallback timer fires).
  void RevealStartupWindow();

  // Handles incoming calls on the `fterm/window` MethodChannel.
  void HandleWindowMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Handles window-chrome methods (`getWindowChromeState`, `startDrag`, etc.).
  // Returns true when |call| was handled (consuming |result|).
  bool HandleChromeMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>& result);

  // Builds the `getWindowChromeState` / `setWindowDecorationMode` payload.
  flutter::EncodableMap QueryWindowChromeState();

  // Emits `windowStateChanged` when maximized or focused state transitions.
  void UpdateChromeState(bool maximized, bool focused);

  // Emits `windowStateChanged` unconditionally with current state.
  void EmitWindowStateChanged();

  // Runs the posted modal caption drag sequence (kWmBeginCaptionDrag).
  void BeginCaptionDrag();

  // Displays the native Win32 system menu at screen coordinates.
  void ShowSystemMenuAt(int screen_x, int screen_y);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Channel notifying Dart of modal Win32 move/resize and chrome transitions.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  bool startup_revealed_ = false;
  bool startup_reveal_armed_ = false;
  bool startup_maximized_ = false;
  bool native_top_border_ = false;
  bool is_maximized_ = false;
  bool is_focused_ = false;
  bool in_caption_drag_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
