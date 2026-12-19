#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>

#include "../runner/settings_file_reader.h"

namespace {

int g_failures = 0;

void Expect(bool condition, const char* message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << "\n";
    ++g_failures;
  }
}

std::filesystem::path MakeTempDir() {
  wchar_t temp_root[MAX_PATH];
  const DWORD len = ::GetTempPathW(MAX_PATH, temp_root);
  std::filesystem::path base(len > 0 ? std::wstring(temp_root, len) : L".");
  const DWORD pid = ::GetCurrentProcessId();
  const ULONGLONG ticks = ::GetTickCount64();
  std::filesystem::path dir =
      base / (L"fterm_reader_test_" + std::to_wstring(pid) + L"_" +
              std::to_wstring(ticks));
  std::error_code ec;
  std::filesystem::create_directories(dir, ec);
  return dir;
}

void WriteBytes(const std::filesystem::path& path, const std::string& content) {
  std::ofstream out(path, std::ios::binary | std::ios::trunc);
  out.write(content.data(), static_cast<std::streamsize>(content.size()));
}

void TestNormalFile(const std::filesystem::path& root) {
  const auto file = root / L"settings.json";
  const std::string payload = "{\"fterm.preferences.v1\":{}}";
  WriteBytes(file, payload);
  const auto read = fterm::ReadSettingsFileGuarded(file.wstring());
  Expect(read.has_value() && *read == payload, "reads normal settings file");
}

void TestEmptyAndMissingAndDirectory(const std::filesystem::path& root) {
  const auto empty_file = root / L"empty.json";
  WriteBytes(empty_file, "");
  Expect(!fterm::ReadSettingsFileGuarded(empty_file.wstring()).has_value(),
         "rejects empty file");

  const auto missing = root / L"does_not_exist.json";
  Expect(!fterm::ReadSettingsFileGuarded(missing.wstring()).has_value(),
         "rejects missing file");

  const auto sub_dir = root / L"subdir";
  std::error_code ec;
  std::filesystem::create_directory(sub_dir, ec);
  Expect(!fterm::ReadSettingsFileGuarded(sub_dir.wstring()).has_value(),
         "rejects directory path as file");
}

void TestRejectsOversizedFile(const std::filesystem::path& root) {
  const auto oversized = root / L"oversized.json";
  WriteBytes(oversized,
             std::string(fterm::kMaxStartupSettingsFileBytes + 1, 'a'));
  Expect(!fterm::ReadSettingsFileGuarded(oversized.wstring()).has_value(),
         "rejects file exceeding 2 MiB limit");
}

void TestRejectsSymlinkWhenPermitted(const std::filesystem::path& root) {
  const auto target = root / L"target.json";
  WriteBytes(target, "{\"ok\":true}");
  const auto link_file = root / L"link.json";
  if (::CreateSymbolicLinkW(link_file.c_str(), target.c_str(),
                            SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE) ==
      FALSE) {
    std::cout << "SKIP: symlink creation requires Developer Mode or elevation\n";
    return;
  }
  Expect(!fterm::ReadSettingsFileGuarded(link_file.wstring()).has_value(),
         "rejects symlink settings file");

  const auto real_dir = root / L"real_dir";
  std::error_code ec;
  std::filesystem::create_directory(real_dir, ec);
  WriteBytes(real_dir / L"settings.json", "{\"ok\":true}");
  const auto link_dir = root / L"link_dir";
  if (::CreateSymbolicLinkW(link_dir.c_str(), real_dir.c_str(),
                            SYMBOLIC_LINK_FLAG_DIRECTORY |
                                SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE) !=
      FALSE) {
    Expect(!fterm::ReadSettingsFileGuarded(
                (link_dir / L"settings.json").wstring())
                .has_value(),
           "rejects symlink parent directory");
  }
}

}  // namespace

int main() {
  const std::filesystem::path root = MakeTempDir();
  TestNormalFile(root);
  TestEmptyAndMissingAndDirectory(root);
  TestRejectsOversizedFile(root);
  TestRejectsSymlinkWhenPermitted(root);

  std::error_code ec;
  std::filesystem::remove_all(root, ec);

  if (g_failures > 0) {
    std::cerr << g_failures << " test(s) failed.\n";
    return 1;
  }
  std::cout << "All settings_file_reader tests passed.\n";
  return 0;
}
