#include "config_path.h"

#include <algorithm>
#include <optional>
#include <string>

namespace fterm {
namespace {

bool IsAsciiWhitespace(unsigned char c) {
  return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' ||
         c == '\v';
}

std::optional<std::string> TrimAsciiEnvValue(const char* raw) {
  if (raw == nullptr) {
    return std::nullopt;
  }
  std::string value(raw);
  value.erase(value.begin(),
              std::find_if_not(value.begin(), value.end(), IsAsciiWhitespace));
  value.erase(
      std::find_if_not(value.rbegin(), value.rend(), IsAsciiWhitespace).base(),
      value.end());
  if (value.empty()) {
    return std::nullopt;
  }
  return value;
}

std::string JoinPosix(std::string base, const char* child) {
  while (base.size() > 1 && base.back() == '/') {
    base.pop_back();
  }
  if (base == "/") {
    return std::string("/") + child;
  }
  return base + "/" + child;
}

}  // namespace

std::optional<std::string> ResolveLinuxConfigDir(const char* xdg_config_home,
                                                 const char* home) {
  if (const auto xdg = TrimAsciiEnvValue(xdg_config_home);
      xdg.has_value() && xdg->front() == '/') {
    return JoinPosix(*xdg, "fterm");
  }
  if (const auto home_dir = TrimAsciiEnvValue(home); home_dir.has_value()) {
    return JoinPosix(*home_dir, ".config/fterm");
  }
  return std::nullopt;
}

}  // namespace fterm
