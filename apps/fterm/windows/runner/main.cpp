#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <string>

#include "flutter_window.h"
#include "settings_file_reader.h"
#include "startup_settings.h"
#include "utils.h"
#include "window_frame_math.h"

namespace {

std::string ReadEnvString(const char* name) {
  DWORD required = ::GetEnvironmentVariableA(name, nullptr, 0);
  if (required == 0) {
    return {};
  }
  std::string buffer(required, '\0');
  DWORD written = ::GetEnvironmentVariableA(name, buffer.data(), required);
  if (written == 0) {
    return {};
  }
  buffer.resize(written);
  return buffer;
}

std::wstring ReadEnvWideString(const wchar_t* name) {
  DWORD required = ::GetEnvironmentVariableW(name, nullptr, 0);
  if (required == 0) {
    return {};
  }
  std::wstring buffer(required, L'\0');
  DWORD written = ::GetEnvironmentVariableW(name, buffer.data(), required);
  if (written == 0) {
    return {};
  }
  buffer.resize(written);
  return buffer;
}

std::string ToLowerAscii(std::string value) {
  std::transform(value.begin(), value.end(), value.begin(), [](unsigned char c) {
    return static_cast<char>(std::tolower(c));
  });
  return value;
}

std::string TrimAscii(const std::string& value) {
  size_t start = 0;
  while (start < value.size() &&
         std::isspace(static_cast<unsigned char>(value[start]))) {
    ++start;
  }
  size_t end = value.size();
  while (end > start &&
         std::isspace(static_cast<unsigned char>(value[end - 1]))) {
    --end;
  }
  return value.substr(start, end - start);
}

flutter::GpuPreference ToFlutterGpuPreference(
    fterm::StartupGpuPreference pref) {
  switch (pref) {
    case fterm::StartupGpuPreference::kHighPerformance:
      return flutter::GpuPreference::HighPerformancePreference;
    case fterm::StartupGpuPreference::kPowerSaving:
      return flutter::GpuPreference::LowPowerPreference;
    case fterm::StartupGpuPreference::kAuto:
      return flutter::GpuPreference::NoPreference;
  }
  return flutter::GpuPreference::NoPreference;
}

std::wstring TrimAsciiWide(const std::wstring& value) {
  size_t start = 0;
  while (start < value.size() && value[start] <= 0x7F &&
         std::isspace(static_cast<unsigned char>(value[start]))) {
    ++start;
  }
  size_t end = value.size();
  while (end > start && value[end - 1] <= 0x7F &&
         std::isspace(static_cast<unsigned char>(value[end - 1]))) {
    --end;
  }
  return value.substr(start, end - start);
}

std::wstring ResolveSettingsFilePath() {
  const std::wstring appdata = TrimAsciiWide(ReadEnvWideString(L"APPDATA"));
  if (!appdata.empty()) {
    return appdata + L"\\fterm\\settings.json";
  }
  const std::wstring userprofile =
      TrimAsciiWide(ReadEnvWideString(L"USERPROFILE"));
  if (!userprofile.empty()) {
    return userprofile + L"\\AppData\\Roaming\\fterm\\settings.json";
  }
  return {};
}

fterm::StartupSettings LoadStartupSettings() {
  fterm::StartupSettings settings;
  const std::wstring settings_path = ResolveSettingsFilePath();
  if (!settings_path.empty()) {
    if (const auto contents = fterm::ReadSettingsFileGuarded(settings_path);
        contents.has_value()) {
      settings = fterm::ParseStartupSettingsJson(*contents);
    }
  }
  if (const auto env_pref =
          fterm::ParseGpuPreferenceValue(ReadEnvString("FTERM_GPU_PREFERENCE"));
      env_pref.has_value()) {
    settings.gpu_preference = *env_pref;
  }
  if (const auto env_decorations = fterm::ParseWindowDecorationModeValue(
          ReadEnvString("FTERM_WINDOWS_DECORATIONS"));
      env_decorations.has_value()) {
    settings.window_decoration_mode = *env_decorations;
  }
  return settings;
}

flutter::UIThreadPolicy ResolveStartupUiThreadPolicy() {
  const std::string env_value =
      ToLowerAscii(TrimAscii(ReadEnvString("FTERM_UI_THREAD_POLICY")));
  if (env_value == "separate") {
    return flutter::UIThreadPolicy::RunOnSeparateThread;
  }
  if (env_value == "platform") {
    return flutter::UIThreadPolicy::RunOnPlatformThread;
  }
  return flutter::UIThreadPolicy::Default;
}

std::wstring Utf16FromUtf8(const std::string& utf8_string) {
  if (utf8_string.empty()) {
    return {};
  }
  const int target_length = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8_string.data(),
      static_cast<int>(utf8_string.size()), nullptr, 0);
  if (target_length <= 0) {
    return {};
  }
  std::wstring utf16_string(static_cast<size_t>(target_length), L'\0');
  const int converted = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8_string.data(),
      static_cast<int>(utf8_string.size()), utf16_string.data(), target_length);
  if (converted <= 0) {
    return {};
  }
  return utf16_string;
}

std::wstring ResolveStartupWindowTitle(
    const std::vector<std::string>& arguments) {
  constexpr const char kPrefix[] = "--window-title=";
  constexpr size_t kPrefixLen = sizeof(kPrefix) - 1;
  std::string raw_title;
  for (size_t i = 0; i < arguments.size(); ++i) {
    const std::string& arg = arguments[i];
    if (arg == "--" || arg == "-e" || arg == "--command" ||
        arg.rfind("--command=", 0) == 0) {
      break;
    }
    if (arg == "--window-title" && i + 1 < arguments.size()) {
      raw_title = arguments[++i];
    } else if (arg.size() > kPrefixLen &&
               arg.compare(0, kPrefixLen, kPrefix) == 0) {
      raw_title = arg.substr(kPrefixLen);
    }
  }
  const std::string trimmed = TrimAscii(raw_title);
  if (trimmed.empty()) {
    return L"fterm";
  }
  const std::wstring wide = Utf16FromUtf8(trimmed);
  return wide.empty() ? L"fterm" : wide;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  const std::wstring window_title =
      ResolveStartupWindowTitle(command_line_arguments);

  const fterm::StartupSettings startup_settings = LoadStartupSettings();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));
  project.set_enable_flutter_gpu(true);
  project.set_gpu_preference(
      ToFlutterGpuPreference(startup_settings.gpu_preference));
  const flutter::UIThreadPolicy ui_policy = ResolveStartupUiThreadPolicy();
  if (ui_policy != flutter::UIThreadPolicy::Default) {
    project.set_ui_thread_policy(ui_policy);
  }

  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  bool clamp_to_work_area = false;
  bool initial_maximized = false;
  double probe_dpr = 1.0;
  if (startup_settings.window_geometry.has_value()) {
    const auto& geom = *startup_settings.window_geometry;
    const double clamped_w = std::clamp(
        geom.width,
        static_cast<double>(fterm::frame::kMinWindowWidthLogical), 32768.0);
    const double clamped_h = std::clamp(
        geom.height,
        static_cast<double>(fterm::frame::kMinWindowHeightLogical), 32768.0);
    size = Win32Window::Size(
        static_cast<unsigned int>(std::llround(clamped_w)),
        static_cast<unsigned int>(std::llround(clamped_h)));
    if (geom.x.has_value() && geom.y.has_value()) {
      const double clamped_x = std::clamp(*geom.x, -1000000.0, 1000000.0);
      const double clamped_y = std::clamp(*geom.y, -1000000.0, 1000000.0);
      origin = Win32Window::Point(static_cast<int>(std::llround(clamped_x)),
                                  static_cast<int>(std::llround(clamped_y)));
      probe_dpr = geom.dpr.value_or(1.0);
    }
    clamp_to_work_area = true;
    initial_maximized = geom.maximized;
  }

  const Win32Window::WindowFrameMode initial_frame_mode =
      startup_settings.window_decoration_mode ==
              fterm::StartupWindowDecorationMode::kSystem
          ? Win32Window::WindowFrameMode::kSystem
          : Win32Window::WindowFrameMode::kIntegrated;

  FlutterWindow window(project, initial_maximized, initial_frame_mode);
  if (!window.Create(window_title, origin, size, clamp_to_work_area,
                     initial_maximized, probe_dpr)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
