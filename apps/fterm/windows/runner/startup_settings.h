#ifndef RUNNER_STARTUP_SETTINGS_H_
#define RUNNER_STARTUP_SETTINGS_H_

#include <cstddef>
#include <optional>
#include <string>

namespace fterm {

enum class StartupGpuPreference {
  kAuto,
  kHighPerformance,
  kPowerSaving,
};

// Must match Dart's WindowsWindowDecorationMode default (integrated).
enum class StartupWindowDecorationMode {
  kIntegrated,
  kSystem,
};

struct StartupWindowGeometry {
  std::optional<double> x;
  std::optional<double> y;
  double width = 1280.0;
  double height = 720.0;
  bool maximized = false;
  std::optional<double> dpr;
};

struct StartupSettings {
  StartupGpuPreference gpu_preference = StartupGpuPreference::kAuto;
  StartupWindowDecorationMode window_decoration_mode =
      StartupWindowDecorationMode::kIntegrated;
  std::optional<StartupWindowGeometry> window_geometry;
};

// Parses a JSON string literal starting at `*cursor` (which must point to `"`),
// decoding RFC 8259 escapes (\", \\, \/, \b, \f, \n, \r, \t, and \uXXXX
// including UTF-16 surrogate pairs) and rejecting invalid escapes. Advances
// `*cursor` past the closing `"` only on success.
std::optional<std::string> ParseJsonStringAt(const std::string& json,
                                             std::size_t* cursor);

// Normalizes a GPU driver preference token (from FTERM_GPU_PREFERENCE or
// settings.json) into a StartupGpuPreference.
std::optional<StartupGpuPreference> ParseGpuPreferenceValue(
    const std::string& raw);

// Parses a Windows decoration mode token ("integrated" or "system",
// ASCII-trimmed and case-insensitive) from FTERM_WINDOWS_DECORATIONS or
// settings.json. Rejects unknown aliases.
std::optional<StartupWindowDecorationMode> ParseWindowDecorationModeValue(
    const std::string& raw);

// Parses startup settings (GPU preference, decoration mode, and saved window
// geometry) from the raw contents of `%APPDATA%\fterm\settings.json`.
StartupSettings ParseStartupSettingsJson(const std::string& content);

}  // namespace fterm

#endif  // RUNNER_STARTUP_SETTINGS_H_
