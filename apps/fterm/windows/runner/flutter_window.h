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
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool initial_maximized = false);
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

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Channel notifying Dart of modal Win32 move/resize transitions so continuous
  // shader tickers pause while DefWindowProc pumps WM_MOVING.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  bool startup_revealed_ = false;
  bool startup_reveal_armed_ = false;
  bool startup_maximized_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
