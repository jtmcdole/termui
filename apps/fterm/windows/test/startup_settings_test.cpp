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
    Expect(g.dpr.has_value() && Near(*g.dpr, 1.5), "dpr 1.5 parsed");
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

void TestStrictJsonTokenDelimitersNullAndInvalidFields() {
  const std::string trailing_num =
      "{\"fterm.preferences.v1\":{\"lastWindowGeometry\":"
      "{\"width\":800px,\"height\":600}}}";
  Expect(!fterm::ParseStartupSettingsJson(trailing_num).window_geometry.has_value(),
         "rejects trailing garbage on numeric width");

  const std::string plus_prefix =
      "{\"fterm.preferences.v1\":{\"lastWindowGeometry\":"
      "{\"width\":+800,\"height\":600}}}";
  Expect(!fterm::ParseStartupSettingsJson(plus_prefix).window_geometry.has_value(),
         "rejects non-JSON leading + on numeric width");

  const std::string hex_float =
      "{\"fterm.preferences.v1\":{\"lastWindowGeometry\":"
      "{\"width\":0x400,\"height\":600}}}";
  Expect(!fterm::ParseStartupSettingsJson(hex_float).window_geometry.has_value(),
         "rejects non-JSON 0x hex numeric literal");

  const std::string negative_hex_x =
      "{\"fterm.preferences.v1\":{\"lastWindowGeometry\":"
      "{\"x\":-0x400,\"y\":0,\"width\":800,\"height\":600}}}";
  Expect(!fterm::ParseStartupSettingsJson(negative_hex_x)
              .window_geometry.has_value(),
         "rejects non-JSON negative -0x hex numeric literal");

  const std::string bad_null_x =
      "{\"fterm.preferences.v1\":{\"lastWindowGeometry\":"
      "{\"x\":nullish,\"width\":800,\"height\":600}}}";
  Expect(!fterm::ParseStartupSettingsJson(bad_null_x).window_geometry.has_value(),
         "rejects trailing characters after null");

  const std::string valid_null_and_bad_bool =
      "{\"fterm.preferences.v1\":{\"lastWindowGeometry\":"
      "{\"x\":null,\"y\":null,\"width\":800,\"height\":600,"
      "\"maximized\":trueish,\"dpr\":-1.0}}}";
  const auto parsed = fterm::ParseStartupSettingsJson(valid_null_and_bad_bool);
  Expect(parsed.window_geometry.has_value(),
         "accepts null x/y with valid dimensions");
  if (parsed.window_geometry.has_value()) {
    const auto& g = *parsed.window_geometry;
    Expect(!g.x.has_value() && !g.y.has_value(), "null x/y become nullopt");
    Expect(!g.maximized, "trueish is not accepted as true");
    Expect(!g.dpr.has_value(), "non-positive dpr is ignored");
  }
}

void TestWindowsWindowDecorationModeParsing() {
  using fterm::ParseStartupSettingsJson;
  using fterm::ParseWindowDecorationModeValue;
  using fterm::StartupWindowDecorationMode;

  Expect(ParseStartupSettingsJson("{}").window_decoration_mode ==
             StartupWindowDecorationMode::kIntegrated,
         "absent windowsWindowDecorationMode defaults to integrated");

  const std::string escaped_system =
      "{\"fterm.preferences.v1\": "
      "\"{\\\"windowsWindowDecorationMode\\\":\\\"  SYSTEM \\\"}\"}";
  Expect(ParseStartupSettingsJson(escaped_system).window_decoration_mode ==
             StartupWindowDecorationMode::kSystem,
         "escaped preferences string parses trimmed uppercase SYSTEM");

  const std::string inline_integrated =
      "{\"fterm.preferences.v1\": "
      "{\"windowsWindowDecorationMode\": \"integrated\"}}";
  Expect(ParseStartupSettingsJson(inline_integrated).window_decoration_mode ==
             StartupWindowDecorationMode::kIntegrated,
         "inline preferences object parses integrated");

  const std::string junk =
      "{\"fterm.preferences.v1\": "
      "{\"windowsWindowDecorationMode\": \"native\"}}";
  Expect(ParseStartupSettingsJson(junk).window_decoration_mode ==
             StartupWindowDecorationMode::kIntegrated,
         "unknown windowsWindowDecorationMode falls back to integrated");

  const std::string outside_prefs =
      "{\"windowsWindowDecorationMode\": \"system\", "
      "\"fterm.preferences.v1\": \"{}\"}";
  Expect(ParseStartupSettingsJson(outside_prefs).window_decoration_mode ==
             StartupWindowDecorationMode::kIntegrated,
         "windowsWindowDecorationMode outside fterm.preferences.v1 is ignored");

  Expect(ParseWindowDecorationModeValue("integrated") ==
             StartupWindowDecorationMode::kIntegrated,
         "ParseWindowDecorationModeValue accepts integrated");
  Expect(ParseWindowDecorationModeValue("  SYSTEM\t") ==
             StartupWindowDecorationMode::kSystem,
         "ParseWindowDecorationModeValue accepts trimmed SYSTEM");
  Expect(!ParseWindowDecorationModeValue("native").has_value(),
         "ParseWindowDecorationModeValue rejects alias native");
  Expect(!ParseWindowDecorationModeValue("custom").has_value(),
         "ParseWindowDecorationModeValue rejects alias custom");
  Expect(!ParseWindowDecorationModeValue("").has_value(),
         "ParseWindowDecorationModeValue rejects empty string");
}

void TestJsonFormFeedEscapesInStartupSettings() {
  using fterm::ParseStartupSettingsJson;
  using fterm::StartupGpuPreference;
  using fterm::StartupWindowDecorationMode;

  // \f (0x0C) must decode to form-feed whitespace, not literal 'f'.
  const std::string form_feed_trimmed =
      "{\"fterm.preferences.v1\": "
      "{\"windowsWindowDecorationMode\": \"\\fsystem\\f\"}}";
  Expect(ParseStartupSettingsJson(form_feed_trimmed).window_decoration_mode ==
             StartupWindowDecorationMode::kSystem,
         "\\f escapes decode to whitespace and trim around system");

  // \f must not masquerade as literal 'f' in "systemDefault".
  const std::string fake_system_default =
      "{\"fterm.preferences.v1\": "
      "{\"windowStartupPolicy\": \"systemDe\\fault\", "
      "\"lastWindowGeometry\": {\"width\": 1024, \"height\": 768}}}";
  Expect(ParseStartupSettingsJson(fake_system_default)
             .window_geometry.has_value(),
         "systemDe\\fault does not falsely match systemDefault");

  // \f must not masquerade as literal 'f' in "highPerformance".
  const std::string fake_high_perf =
      "{\"fterm.preferences.v1\": "
      "{\"gpuDriverPreference\": \"highPer\\formance\"}}";
  Expect(ParseStartupSettingsJson(fake_high_perf).gpu_preference ==
             StartupGpuPreference::kAuto,
         "highPer\\formance does not falsely match highPerformance");

  // Nested escaped preferences JSON containing \f and \b escapes in other
  // fields must still parse cleanly.
  const std::string nested_escaped =
      "{\"fterm.preferences.v1\": "
      "\"{\\\"notes\\\":\\\"a\\\\bb\\\\fc\\\","
      "\\\"windowsWindowDecorationMode\\\":\\\"\\\\fsystem\\\\f\\\"}\"}";
  Expect(ParseStartupSettingsJson(nested_escaped).window_decoration_mode ==
             StartupWindowDecorationMode::kSystem,
         "nested escaped preferences string decodes \\b and \\f cleanly");

  // Direct ParseJsonStringAt verification of all RFC 8259 escapes,
  // including \b (0x08), \f (0x0C), \uXXXX BMP, and UTF-16 surrogate pairs.
  {
    const std::string literal = "\"a\\bb\\fc\\nd\\re\\tf\\\"g\\\\h\\/i\"";
    std::size_t cursor = 0;
    const auto decoded = fterm::ParseJsonStringAt(literal, &cursor);
    const std::string expected = "a\bb\fc\nd\re\tf\"g\\h/i";
    Expect(decoded.has_value() && *decoded == expected,
           "ParseJsonStringAt decodes \\b, \\f, and all simple RFC 8259 escapes");
    Expect(cursor == literal.size(),
           "ParseJsonStringAt advances cursor past closing quote");
  }
  {
    const std::string unicode =
        "\"\\u0041\\u00e9\\u2603\\uD83D\\uDE00\\u001b\"";
    std::size_t cursor = 0;
    const auto decoded = fterm::ParseJsonStringAt(unicode, &cursor);
    const std::string expected = "A\xC3\xA9\xE2\x98\x83\xF0\x9F\x98\x80\x1B";
    Expect(decoded.has_value() && *decoded == expected,
           "ParseJsonStringAt decodes \\uXXXX BMP and surrogate pairs to UTF-8");
    Expect(cursor == unicode.size(),
           "ParseJsonStringAt advances cursor past unicode string");
  }
  {
    // UTF-8 byte-width and surrogate boundary code points + non-zero cursor.
    const std::string padded =
        "prefix:\"\\u0000\\u007F\\u0080\\u07FF\\u0800\\uD7FF\\uE000\\uFFFF"
        "\\uD800\\uDC00\\uDBFF\\uDFFF\"suffix";
    std::size_t cursor = 7;
    const auto decoded = fterm::ParseJsonStringAt(padded, &cursor);
    const std::string expected(
        "\x00\x7F\xC2\x80\xDF\xBF\xE0\xA0\x80\xED\x9F\xBF\xEE\x80\x80"
        "\xEF\xBF\xBF\xF0\x90\x80\x80\xF4\x8F\xBF\xBF",
        26);
    Expect(decoded.has_value() && *decoded == expected,
           "ParseJsonStringAt decodes UTF-8 and surrogate boundary code points");
    Expect(cursor == padded.size() - 6,
           "ParseJsonStringAt advances non-zero cursor past closing quote");
  }
  {
    // Valid \u001b control escape in an earlier Dart-written field must not
    // break subsequent preference extraction.
    const std::string with_unicode_field =
        "{\"fterm.preferences.v1\": "
        "{\"promptPrefix\": \"\\u001b[32m\", "
        "\"windowsWindowDecorationMode\": \"system\"}}";
    Expect(ParseStartupSettingsJson(with_unicode_field).window_decoration_mode ==
               StartupWindowDecorationMode::kSystem,
           "valid \\u001b escape in earlier field does not abort settings parse");
  }
  {
    // Decoded \u0000 in stringified preferences must not act as a JSON value
    // delimiter for numbers or literals.
    const std::string nul_in_number =
        "{\"fterm.preferences.v1\": "
        "\"{\\\"lastWindowGeometry\\\":{\\\"width\\\":800\\u0000px,"
        "\\\"height\\\":600}}\"}";
    Expect(!ParseStartupSettingsJson(nul_in_number).window_geometry.has_value(),
           "embedded \\u0000 does not truncate numeric delimiter validation");

    const std::string nul_in_null =
        "{\"fterm.preferences.v1\": "
        "\"{\\\"lastWindowGeometry\\\":{\\\"x\\\":null\\u0000ish,"
        "\\\"width\\\":800,\\\"height\\\":600}}\"}";
    Expect(!ParseStartupSettingsJson(nul_in_null).window_geometry.has_value(),
           "embedded \\u0000 does not truncate null literal validation");

    const std::string nul_in_bool =
        "{\"fterm.preferences.v1\": "
        "\"{\\\"lastWindowGeometry\\\":{\\\"width\\\":800,\\\"height\\\":600,"
        "\\\"maximized\\\":true\\u0000ish}}\"}";
    const auto parsed_bool = ParseStartupSettingsJson(nul_in_bool);
    Expect(parsed_bool.window_geometry.has_value() &&
               !parsed_bool.window_geometry->maximized,
           "embedded \\u0000 does not truncate true literal validation");
  }
  {
    // Invalid escape sequences, unescaped control chars (0x00..0x1F), and bad
    // surrogate tails must be rejected without modifying a non-zero *cursor.
    const std::string bad_inputs[] = {
        "xxx\"systemD\\efault\"",
        "xxx\"abc",
        "xxx\"abc\\",
        "xxx\"\\u123",
        "xxx\"\\u123\"",
        "xxx\"\\uZZZZ\"",
        "xxx\"\\uD800\"",
        "xxx\"\\uD800x\"",
        "xxx\"\\uD800\\",
        "xxx\"\\uD800\\n\"",
        "xxx\"\\uD800\\uDC0\"",
        "xxx\"\\uD800\\u0041\"",
        "xxx\"\\uD800\\uE000\"",
        "xxx\"\\uDC00\"",
        std::string("xxx\"a\0b\"", 7),
        "xxx\"a\nb\"",
        "xxx\"a\x1F" "b\"",
        "xxxnot-a-quote",
    };
    for (const auto& bad : bad_inputs) {
      std::size_t cursor = 3;
      Expect(!fterm::ParseJsonStringAt(bad, &cursor).has_value(),
             "ParseJsonStringAt rejects invalid escape or control char");
      Expect(cursor == 3,
             "ParseJsonStringAt preserves non-zero cursor on failure");
    }
    std::size_t oob_cursor = 4;
    Expect(!fterm::ParseJsonStringAt("\"ok\"", &oob_cursor).has_value() &&
               oob_cursor == 4,
           "ParseJsonStringAt rejects out-of-bounds cursor without mutating it");
    Expect(!fterm::ParseJsonStringAt("\"ok\"", nullptr).has_value(),
           "ParseJsonStringAt rejects null cursor");
  }
  {
    // Invalid escape in an enum value must not strip backslash and false-match.
    const std::string bad_gpu =
        "{\"fterm.preferences.v1\": "
        "{\"gpuDriverPreference\": \"highP\\erformance\"}}";
    Expect(ParseStartupSettingsJson(bad_gpu).gpu_preference ==
               StartupGpuPreference::kAuto,
           "highP\\erformance does not falsely match highPerformance");
  }
}

}  // namespace

int main() {
  TestRememberLastFromEscapedPreferencesString();
  TestCustomDefaultPolicyAndMissingPosition();
  TestSystemDefaultPolicyIgnoresSavedGeometry();
  TestRejectsBelowMinimumSizeAndMalformedJson();
  TestInlineObjectFormatAndNestedStringKeysDoNotCollide();
  TestStrictJsonTokenDelimitersNullAndInvalidFields();
  TestWindowsWindowDecorationModeParsing();
  TestJsonFormFeedEscapesInStartupSettings();

  if (g_failures == 0) {
    std::cout << "ALL startup_settings tests passed.\n";
    return 0;
  }
  std::cerr << g_failures << " startup_settings test(s) failed.\n";
  return 1;
}
