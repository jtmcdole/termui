#include <cmath>
#include <iostream>
#include <string>

#include "../runner/startup_settings.h"

namespace {

int g_failures = 0;

void Expect(bool condition, const char* message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << "\n";
    ++g_failures;
  }
}

bool Near(double a, double b) { return std::fabs(a - b) < 1e-6; }

void TestRememberLastFromEscapedPreferencesString() {
  const std::string json =
      "{\n"
      "  \"fterm.preferences.v1\": "
      "\"{\\\"gpuDriverPreference\\\":\\\"highPerformance\\\","
      "\\\"lastWindowGeometry\\\":{\\\"x\\\":-1920.5,\\\"y\\\":42.0,"
      "\\\"width\\\":1440.0,\\\"height\\\":900.0,\\\"maximized\\\":true,"
      "\\\"dpr\\\":1.5}}\"\n"
      "}\n";
  const auto parsed = fterm::ParseStartupSettingsJson(json);
  Expect(parsed.gpu_preference == fterm::StartupGpuPreference::kHighPerformance,
         "gpuDriverPreference parsed from escaped preferences string");
  Expect(parsed.window_geometry.has_value(),
         "lastWindowGeometry parsed when windowStartupPolicy is omitted");
  if (parsed.window_geometry.has_value()) {
    const auto& g = *parsed.window_geometry;
    Expect(g.x.has_value() && Near(*g.x, -1920.5), "negative multi-monitor x");
    Expect(g.y.has_value() && Near(*g.y, 42.0), "positive y");
    Expect(Near(g.width, 1440.0), "width 1440");
    Expect(Near(g.height, 900.0), "height 900");
    Expect(g.maximized, "maximized true");
  }
}

void TestCustomDefaultPolicyAndMissingPosition() {
  const std::string json =
      "{\"fterm.preferences.v1\": "
      "\"{\\\"windowStartupPolicy\\\":\\\"customDefault\\\","
      "\\\"lastWindowGeometry\\\":{\\\"width\\\":800,\\\"height\\\":600},"
      "\\\"customWindowGeometry\\\":{\\\"width\\\":1600,\\\"height\\\":1000,"
      "\\\"maximized\\\":false}}\"}";
  const auto parsed = fterm::ParseStartupSettingsJson(json);
  Expect(parsed.window_geometry.has_value(),
         "customWindowGeometry selected under customDefault");
  if (parsed.window_geometry.has_value()) {
    const auto& g = *parsed.window_geometry;
    Expect(!g.x.has_value() && !g.y.has_value(), "optional x/y omitted");
    Expect(Near(g.width, 1600.0), "custom width 1600");
    Expect(Near(g.height, 1000.0), "custom height 1000");
    Expect(!g.maximized, "maximized false");
  }
}

void TestSystemDefaultPolicyIgnoresSavedGeometry() {
  const std::string json =
      "{\"fterm.preferences.v1\": "
      "\"{\\\"windowStartupPolicy\\\":\\\"systemDefault\\\","
      "\\\"lastWindowGeometry\\\":{\\\"width\\\":1600,\\\"height\\\":1000}}\"}";
  const auto parsed = fterm::ParseStartupSettingsJson(json);
  Expect(!parsed.window_geometry.has_value(),
         "systemDefault returns no startup window geometry");
}

void TestRejectsBelowMinimumSizeAndMalformedJson() {
  const std::string too_small =
      "{\"fterm.preferences.v1\": "
      "\"{\\\"lastWindowGeometry\\\":{\\\"width\\\":319,\\\"height\\\":500}}\"}";
  Expect(!fterm::ParseStartupSettingsJson(too_small).window_geometry.has_value(),
         "rejects width < 320");

  const std::string short_height =
      "{\"fterm.preferences.v1\": "
      "\"{\\\"lastWindowGeometry\\\":{\\\"width\\\":800,\\\"height\\\":199}}\"}";
  Expect(
      !fterm::ParseStartupSettingsJson(short_height).window_geometry.has_value(),
      "rejects height < 200");

  const std::string malformed = "{not valid json";
  const auto bad = fterm::ParseStartupSettingsJson(malformed);
  Expect(bad.gpu_preference == fterm::StartupGpuPreference::kAuto,
         "malformed json falls back to auto GPU");
  Expect(!bad.window_geometry.has_value(),
         "malformed json falls back to empty geometry");
}

void TestInlineObjectFormatAndNestedStringKeysDoNotCollide() {
  const std::string json =
      "{\n"
      "  \"other\": \"{\\\"lastWindowGeometry\\\":{\\\"width\\\":9999}}\",\n"
      "  \"fterm.preferences.v1\": {\n"
      "    \"gpuDriverPreference\": \"power_saving\",\n"
      "    \"lastWindowGeometry\": {\"x\": 10, \"y\": 20, \"width\": 1024, "
      "\"height\": 768, \"maximized\": false}\n"
      "  }\n"
      "}\n";
  const auto parsed = fterm::ParseStartupSettingsJson(json);
  Expect(parsed.gpu_preference == fterm::StartupGpuPreference::kPowerSaving,
         "inline object gpuDriverPreference parsed");
  Expect(parsed.window_geometry.has_value() &&
             Near(parsed.window_geometry->width, 1024.0),
         "inline object geometry parsed without colliding with string values");
}

}  // namespace

int main() {
  TestRememberLastFromEscapedPreferencesString();
  TestCustomDefaultPolicyAndMissingPosition();
  TestSystemDefaultPolicyIgnoresSavedGeometry();
  TestRejectsBelowMinimumSizeAndMalformedJson();
  TestInlineObjectFormatAndNestedStringKeysDoNotCollide();

  if (g_failures == 0) {
    std::cout << "ALL startup_settings tests passed.\n";
    return 0;
  }
  std::cerr << g_failures << " startup_settings test(s) failed.\n";
  return 1;
}
