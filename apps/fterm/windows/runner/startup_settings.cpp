#include "startup_settings.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdlib>

#include "window_frame_math.h"

namespace fterm {

namespace {

std::string ToLowerAscii(std::string value) {
  std::transform(value.begin(), value.end(), value.begin(),
                 [](unsigned char c) {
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

bool SkipWhitespace(const std::string& json, size_t* cursor) {
  while (*cursor < json.size() &&
         std::isspace(static_cast<unsigned char>(json[*cursor]))) {
    ++(*cursor);
  }
  return *cursor < json.size();
}

bool SkipBalancedContainer(const std::string& json, size_t* cursor, char open,
                           char close) {
  if (*cursor >= json.size() || json[*cursor] != open) {
    return false;
  }
  int depth = 0;
  while (*cursor < json.size()) {
    const char ch = json[*cursor];
    if (ch == '"') {
      if (!ParseJsonStringAt(json, cursor).has_value()) {
        return false;
      }
      continue;
    }
    ++(*cursor);
    if (ch == open) {
      ++depth;
    } else if (ch == close && --depth == 0) {
      return true;
    }
  }
  return false;
}

bool SkipJsonValue(const std::string& json, size_t* cursor) {
  if (!SkipWhitespace(json, cursor)) {
    return false;
  }
  const char ch = json[*cursor];
  if (ch == '"') {
    return ParseJsonStringAt(json, cursor).has_value();
  }
  if (ch == '{') {
    return SkipBalancedContainer(json, cursor, '{', '}');
  }
  if (ch == '[') {
    return SkipBalancedContainer(json, cursor, '[', ']');
  }
  const size_t start = *cursor;
  while (*cursor < json.size()) {
    const char c = json[*cursor];
    if (c == ',' || c == '}' || c == ']' ||
        std::isspace(static_cast<unsigned char>(c))) {
      break;
    }
    ++(*cursor);
  }
  return *cursor > start;
}

bool IsJsonValueDelimiter(char ch) {
  return ch == ',' || ch == '}' || ch == ']' ||
         std::isspace(static_cast<unsigned char>(ch));
}

bool MatchesJsonLiteral(const std::string& json, size_t pos,
                        const char* literal, size_t len) {
  if (json.compare(pos, len, literal) != 0) {
    return false;
  }
  const size_t after = pos + len;
  return after == json.size() || IsJsonValueDelimiter(json[after]);
}

std::optional<std::string> ParseObjectMemberKey(const std::string& json,
                                                size_t* cursor) {
  auto member_key = ParseJsonStringAt(json, cursor);
  if (!member_key.has_value() || !SkipWhitespace(json, cursor) ||
      json[*cursor] != ':') {
    return std::nullopt;
  }
  ++(*cursor);
  if (!SkipWhitespace(json, cursor)) {
    return std::nullopt;
  }
  return member_key;
}

// Finds the value start offset for top-level `key` inside a JSON object string.
std::optional<size_t> FindObjectMemberValue(const std::string& json,
                                            const std::string& key) {
  size_t cursor = 0;
  if (!SkipWhitespace(json, &cursor) || json[cursor] != '{') {
    return std::nullopt;
  }
  ++cursor;
  while (SkipWhitespace(json, &cursor) && json[cursor] != '}') {
    const auto member_key = ParseObjectMemberKey(json, &cursor);
    if (!member_key.has_value()) {
      return std::nullopt;
    }
    if (*member_key == key) {
      return cursor;
    }
    if (!SkipJsonValue(json, &cursor) || !SkipWhitespace(json, &cursor) ||
        json[cursor] != ',') {
      return std::nullopt;
    }
    ++cursor;
  }
  return std::nullopt;
}

std::optional<std::string> ExtractStringMember(const std::string& json,
                                               const std::string& key) {
  auto pos = FindObjectMemberValue(json, key);
  if (!pos.has_value()) {
    return std::nullopt;
  }
  size_t cursor = *pos;
  return ParseJsonStringAt(json, &cursor);
}

std::optional<std::string> ExtractObjectMember(const std::string& json,
                                               const std::string& key) {
  auto pos = FindObjectMemberValue(json, key);
  if (!pos.has_value() || json[*pos] != '{') {
    return std::nullopt;
  }
  size_t cursor = *pos;
  if (!SkipBalancedContainer(json, &cursor, '{', '}')) {
    return std::nullopt;
  }
  return json.substr(*pos, cursor - *pos);
}

bool HasDisallowedNumberPrefix(const std::string& json, size_t pos) {
  const char first = json[pos];
  if (first == '+') {
    return true;
  }
  const size_t digit_pos = (first == '-') ? pos + 1 : pos;
  return digit_pos + 1 < json.size() && json[digit_pos] == '0' &&
         (json[digit_pos + 1] == 'x' || json[digit_pos + 1] == 'X');
}

std::optional<double> ExtractNumberMember(const std::string& json,
                                          const std::string& key,
                                          bool* out_invalid_non_null) {
  auto pos = FindObjectMemberValue(json, key);
  if (!pos.has_value()) {
    return std::nullopt;
  }
  if (MatchesJsonLiteral(json, *pos, "null", 4)) {
    return std::nullopt;
  }
  if (HasDisallowedNumberPrefix(json, *pos)) {
    if (out_invalid_non_null != nullptr) {
      *out_invalid_non_null = true;
    }
    return std::nullopt;
  }
  const char* begin = json.c_str() + *pos;
  char* end = nullptr;
  const double value = std::strtod(begin, &end);
  const bool at_end = end == json.c_str() + json.size();
  if (end == begin || (!at_end && !IsJsonValueDelimiter(*end)) ||
      !std::isfinite(value)) {
    if (out_invalid_non_null != nullptr) {
      *out_invalid_non_null = true;
    }
    return std::nullopt;
  }
  return value;
}

bool ExtractBoolMember(const std::string& json, const std::string& key) {
  auto pos = FindObjectMemberValue(json, key);
  if (!pos.has_value()) {
    return false;
  }
  return MatchesJsonLiteral(json, *pos, "true", 4);
}

std::string ExtractPreferencesJson(const std::string& content) {
  if (auto as_string = ExtractStringMember(content, "fterm.preferences.v1")) {
    return *as_string;
  }
  if (auto as_object = ExtractObjectMember(content, "fterm.preferences.v1")) {
    return *as_object;
  }
  return content;
}

std::optional<StartupWindowGeometry> ParseWindowGeometryObject(
    const std::string& obj_json) {
  bool invalid = false;
  const auto width = ExtractNumberMember(obj_json, "width", &invalid);
  const auto height = ExtractNumberMember(obj_json, "height", &invalid);
  if (invalid || !width.has_value() || !height.has_value() ||
      *width < static_cast<double>(frame::kMinWindowWidthLogical) ||
      *height < static_cast<double>(frame::kMinWindowHeightLogical)) {
    return std::nullopt;
  }
  const auto x = ExtractNumberMember(obj_json, "x", &invalid);
  const auto y = ExtractNumberMember(obj_json, "y", &invalid);
  if (invalid) {
    return std::nullopt;
  }
  const auto raw_dpr = ExtractNumberMember(obj_json, "dpr", nullptr);
  StartupWindowGeometry geom;
  geom.x = x;
  geom.y = y;
  geom.width = *width;
  geom.height = *height;
  geom.maximized = ExtractBoolMember(obj_json, "maximized");
  if (raw_dpr.has_value() && *raw_dpr > 0.0) {
    geom.dpr = *raw_dpr;
  }
  return geom;
}

std::optional<StartupWindowGeometry> ResolveStartupWindowGeometry(
    const std::string& prefs_json) {
  const std::string policy =
      ExtractStringMember(prefs_json, "windowStartupPolicy").value_or("");
  if (policy == "systemDefault" || policy == "system_default") {
    return std::nullopt;
  }
  const char* geometry_key =
      (policy == "customDefault" || policy == "custom_default")
          ? "customWindowGeometry"
          : "lastWindowGeometry";
  const auto geom_obj = ExtractObjectMember(prefs_json, geometry_key);
  if (!geom_obj.has_value()) {
    return std::nullopt;
  }
  return ParseWindowGeometryObject(*geom_obj);
}

int HexDigitValue(char c) {
  if (c >= '0' && c <= '9') {
    return c - '0';
  }
  if (c >= 'a' && c <= 'f') {
    return 10 + (c - 'a');
  }
  if (c >= 'A' && c <= 'F') {
    return 10 + (c - 'A');
  }
  return -1;
}

bool ParseHex4(const std::string& json, std::size_t* pos, unsigned int* out) {
  if (json.size() - *pos < 4) {
    return false;
  }
  unsigned int value = 0;
  for (int i = 0; i < 4; ++i) {
    const int nibble = HexDigitValue(json[(*pos)++]);
    if (nibble < 0) {
      return false;
    }
    value = (value << 4) | static_cast<unsigned int>(nibble);
  }
  *out = value;
  return true;
}

void AppendUtf8(unsigned int cp, std::string* out) {
  if (cp <= 0x7Fu) {
    out->push_back(static_cast<char>(cp));
  } else if (cp <= 0x7FFu) {
    out->push_back(static_cast<char>(0xC0u | (cp >> 6)));
    out->push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  } else if (cp <= 0xFFFFu) {
    out->push_back(static_cast<char>(0xE0u | (cp >> 12)));
    out->push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
    out->push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  } else {
    out->push_back(static_cast<char>(0xF0u | (cp >> 18)));
    out->push_back(static_cast<char>(0x80u | ((cp >> 12) & 0x3Fu)));
    out->push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
    out->push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  }
}

bool DecodeUnicodeEscape(const std::string& json, std::size_t* pos,
                         std::string* out) {
  unsigned int unit = 0;
  if (!ParseHex4(json, pos, &unit) || (unit >= 0xDC00u && unit <= 0xDFFFu)) {
    return false;
  }
  if (unit >= 0xD800u && unit <= 0xDBFFu) {
    if (json.size() - *pos < 2 || json[*pos] != '\\' ||
        json[*pos + 1] != 'u') {
      return false;
    }
    *pos += 2;
    unsigned int low = 0;
    if (!ParseHex4(json, pos, &low) || low < 0xDC00u || low > 0xDFFFu) {
      return false;
    }
    AppendUtf8(0x10000u + (((unit - 0xD800u) << 10) | (low - 0xDC00u)), out);
    return true;
  }
  AppendUtf8(unit, out);
  return true;
}

bool DecodeEscapeSequence(const std::string& json, std::size_t* pos,
                          std::string* out) {
  if (*pos >= json.size()) {
    return false;
  }
  const char esc = json[(*pos)++];
  switch (esc) {
    case '"':
    case '\\':
    case '/':
      out->push_back(esc);
      return true;
    case 'b':
      out->push_back('\b');
      return true;
    case 'f':
      out->push_back('\f');
      return true;
    case 'n':
      out->push_back('\n');
      return true;
    case 'r':
      out->push_back('\r');
      return true;
    case 't':
      out->push_back('\t');
      return true;
    case 'u':
      return DecodeUnicodeEscape(json, pos, out);
    default:
      return false;
  }
}

}  // namespace

std::optional<std::string> ParseJsonStringAt(const std::string& json,
                                             std::size_t* cursor) {
  if (cursor == nullptr || *cursor >= json.size() || json[*cursor] != '"') {
    return std::nullopt;
  }
  std::size_t pos = *cursor + 1;
  std::string out;
  while (pos < json.size()) {
    const char ch = json[pos++];
    if (ch == '"') {
      *cursor = pos;
      return out;
    }
    if (ch == '\\') {
      if (!DecodeEscapeSequence(json, &pos, &out)) {
        return std::nullopt;
      }
      continue;
    }
    if (static_cast<unsigned char>(ch) < 0x20u) {
      return std::nullopt;
    }
    out.push_back(ch);
  }
  return std::nullopt;
}

std::optional<StartupGpuPreference> ParseGpuPreferenceValue(
    const std::string& raw) {
  const std::string normalized = ToLowerAscii(TrimAscii(raw));
  if (normalized.empty()) {
    return std::nullopt;
  }
  if (normalized == "high" || normalized == "highperformance" ||
      normalized == "high_performance" || normalized == "discrete") {
    return StartupGpuPreference::kHighPerformance;
  }
  if (normalized == "low" || normalized == "powersaving" ||
      normalized == "power_saving" || normalized == "integrated") {
    return StartupGpuPreference::kPowerSaving;
  }
  if (normalized == "auto" || normalized == "default" ||
      normalized == "none" || normalized == "nopreference") {
    return StartupGpuPreference::kAuto;
  }
  return std::nullopt;
}

std::optional<StartupWindowDecorationMode> ParseWindowDecorationModeValue(
    const std::string& raw) {
  const std::string normalized = ToLowerAscii(TrimAscii(raw));
  if (normalized == "integrated") {
    return StartupWindowDecorationMode::kIntegrated;
  }
  if (normalized == "system") {
    return StartupWindowDecorationMode::kSystem;
  }
  return std::nullopt;
}

StartupSettings ParseStartupSettingsJson(const std::string& content) {
  StartupSettings settings;
  if (content.empty()) {
    return settings;
  }
  const std::string prefs = ExtractPreferencesJson(content);
  if (auto gpu_raw = ExtractStringMember(prefs, "gpuDriverPreference")) {
    if (auto parsed = ParseGpuPreferenceValue(*gpu_raw)) {
      settings.gpu_preference = *parsed;
    }
  }
  if (auto dec_raw =
          ExtractStringMember(prefs, "windowsWindowDecorationMode")) {
    if (auto parsed = ParseWindowDecorationModeValue(*dec_raw)) {
      settings.window_decoration_mode = *parsed;
    }
  }
  settings.window_geometry = ResolveStartupWindowGeometry(prefs);
  return settings;
}

}  // namespace fterm
