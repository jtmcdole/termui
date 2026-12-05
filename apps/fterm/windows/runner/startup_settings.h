#ifndef RUNNER_STARTUP_SETTINGS_H_
#define RUNNER_STARTUP_SETTINGS_H_

#include <optional>
#include <string>

namespace fterm {

enum class StartupGpuPreference {
  kAuto,
  kHighPerformance,
  kPowerSaving,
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
  std::optional<StartupWindowGeometry> window_geometry;
};

// Normalizes a GPU driver preference token (from FTERM_GPU_PREFERENCE or
// settings.json) into a StartupGpuPreference.
std::optional<StartupGpuPreference> ParseGpuPreferenceValue(
    const std::string& raw);

// Parses startup settings (GPU preference and saved window geometry) from the
// raw contents of `%APPDATA%\fterm\settings.json`.
StartupSettings ParseStartupSettingsJson(const std::string& content);

}  // namespace fterm

#endif  // RUNNER_STARTUP_SETTINGS_H_
