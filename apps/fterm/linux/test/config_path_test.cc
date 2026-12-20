#include <iostream>
#include <optional>
#include <string>

#include "../runner/config_path.h"

namespace {

int g_failures = 0;

void ExpectEqual(const std::optional<std::string>& actual,
                 const std::optional<std::string>& expected,
                 const char* message) {
  if (actual != expected) {
    std::cerr << "FAIL: " << message << " (actual="
              << (actual.has_value() ? *actual : "<nullopt>") << ", expected="
              << (expected.has_value() ? *expected : "<nullopt>") << ")\n";
    ++g_failures;
  }
}

void TestXdgPrecedence() {
  ExpectEqual(
      fterm::ResolveLinuxConfigDir("/xdg/config", "/home/alice"),
      std::string("/xdg/config/fterm"),
      "honors absolute XDG_CONFIG_HOME over HOME");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir("  \t/xdg/config///\n  ", "/home/alice"),
      std::string("/xdg/config/fterm"),
      "trims ASCII whitespace and repeated trailing slashes on XDG_CONFIG_HOME");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir("///", "/home/alice"),
      std::string("/fterm"),
      "collapses repeated root slashes on XDG_CONFIG_HOME");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir("/xdg/config", nullptr),
      std::string("/xdg/config/fterm"),
      "resolves absolute XDG_CONFIG_HOME when HOME is unset");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir("/", "/home/alice"),
      std::string("/fterm"),
      "handles root XDG_CONFIG_HOME cleanly");
}

void TestInvalidXdgFallback() {
  ExpectEqual(
      fterm::ResolveLinuxConfigDir(nullptr, "/home/alice"),
      std::string("/home/alice/.config/fterm"),
      "falls back to HOME/.config/fterm when XDG_CONFIG_HOME is unset");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir("", "/home/alice"),
      std::string("/home/alice/.config/fterm"),
      "ignores empty XDG_CONFIG_HOME");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir(" \t\r\n ", "/home/alice"),
      std::string("/home/alice/.config/fterm"),
      "ignores blank XDG_CONFIG_HOME");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir("relative/config", "/home/alice"),
      std::string("/home/alice/.config/fterm"),
      "ignores relative XDG_CONFIG_HOME");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir("./.config", "/home/alice"),
      std::string("/home/alice/.config/fterm"),
      "ignores dot-relative XDG_CONFIG_HOME");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir("~/.config", "/home/alice"),
      std::string("/home/alice/.config/fterm"),
      "ignores tilde XDG_CONFIG_HOME");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir(nullptr, "  /home/alice///  "),
      std::string("/home/alice/.config/fterm"),
      "trims whitespace and repeated trailing slashes on HOME");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir(nullptr, "/"),
      std::string("/.config/fterm"),
      "handles root HOME cleanly");
}

void TestMissingEnvironment() {
  ExpectEqual(
      fterm::ResolveLinuxConfigDir(nullptr, nullptr),
      std::nullopt,
      "returns nullopt when both XDG_CONFIG_HOME and HOME are unset");
  ExpectEqual(
      fterm::ResolveLinuxConfigDir("relative/path", "   "),
      std::nullopt,
      "returns nullopt when XDG_CONFIG_HOME is relative and HOME is blank");
}

}  // namespace

int main() {
  TestXdgPrecedence();
  TestInvalidXdgFallback();
  TestMissingEnvironment();
  if (g_failures > 0) {
    std::cerr << g_failures << " test failure(s).\n";
    return 1;
  }
  std::cout << "All Linux config_path tests passed.\n";
  return 0;
}
