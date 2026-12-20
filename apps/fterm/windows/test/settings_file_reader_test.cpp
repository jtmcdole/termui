#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <winioctl.h>

#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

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
  std::error_code ec;
  const std::filesystem::path base = std::filesystem::temp_directory_path(ec);
  if (ec || base.empty()) {
    std::cerr << "FAIL: unable to resolve temp directory\n";
    ::ExitProcess(1);
  }
  const DWORD pid = ::GetCurrentProcessId();
  const ULONGLONG ticks = ::GetTickCount64();
  std::filesystem::path dir =
      base / (L"fterm_reader_test_" + std::to_wstring(pid) + L"_" +
              std::to_wstring(ticks));
  std::filesystem::create_directories(dir, ec);
  if (ec) {
    std::cerr << "FAIL: unable to create temp directory\n";
    ::ExitProcess(1);
  }
  return dir;
}

bool CreateDirectoryJunction(const std::filesystem::path& junction_dir,
                             const std::filesystem::path& target_dir) {
  std::error_code ec;
  if (!std::filesystem::create_directory(junction_dir, ec) || ec) {
    return false;
  }
  const HANDLE dir_handle = ::CreateFileW(
      junction_dir.c_str(), GENERIC_WRITE,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING,
      FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (dir_handle == INVALID_HANDLE_VALUE) {
    ::RemoveDirectoryW(junction_dir.c_str());
    return false;
  }

  const std::wstring print_name = target_dir.wstring();
  const std::wstring substitute_name = L"\\??\\" + print_name;
  const std::size_t substitute_bytes = substitute_name.size() * sizeof(wchar_t);
  const std::size_t print_bytes = print_name.size() * sizeof(wchar_t);
  const std::size_t path_buffer_bytes =
      substitute_bytes + sizeof(wchar_t) + print_bytes + sizeof(wchar_t);
  constexpr std::size_t kHeaderBytes = 8;
  constexpr std::size_t kMountPointFieldsBytes = 8;
  std::vector<std::uint8_t> raw(
      kHeaderBytes + kMountPointFieldsBytes + path_buffer_bytes, 0);

  struct MountPointHeader {
    DWORD reparse_tag;
    WORD reparse_data_length;
    WORD reserved;
    WORD substitute_name_offset;
    WORD substitute_name_length;
    WORD print_name_offset;
    WORD print_name_length;
  };
  static_assert(sizeof(MountPointHeader) ==
                kHeaderBytes + kMountPointFieldsBytes);

  MountPointHeader header{};
  header.reparse_tag = IO_REPARSE_TAG_MOUNT_POINT;
  header.reparse_data_length =
      static_cast<WORD>(kMountPointFieldsBytes + path_buffer_bytes);
  header.substitute_name_offset = 0;
  header.substitute_name_length = static_cast<WORD>(substitute_bytes);
  header.print_name_offset =
      static_cast<WORD>(substitute_bytes + sizeof(wchar_t));
  header.print_name_length = static_cast<WORD>(print_bytes);

  std::memcpy(raw.data(), &header, sizeof(header));
  std::memcpy(raw.data() + sizeof(header), substitute_name.data(),
              substitute_bytes);
  std::memcpy(
      raw.data() + sizeof(header) + substitute_bytes + sizeof(wchar_t),
      print_name.data(), print_bytes);

  DWORD bytes_returned = 0;
  const BOOL ok = ::DeviceIoControl(
      dir_handle, FSCTL_SET_REPARSE_POINT, raw.data(),
      static_cast<DWORD>(raw.size()), nullptr, 0, &bytes_returned, nullptr);
  ::CloseHandle(dir_handle);
  if (ok == FALSE) {
    ::RemoveDirectoryW(junction_dir.c_str());
    return false;
  }
  return true;
}

void WriteBytes(const std::filesystem::path& path, const std::string& content) {
  std::ofstream out(path, std::ios::binary | std::ios::trunc);
  out.write(content.data(), static_cast<std::streamsize>(content.size()));
}

void TestExtractParentDirectory() {
  Expect(fterm::ExtractParentDirectory(L"C:\\settings.json") == L"C:\\",
         "preserves trailing slash on drive-root backslash path");
  Expect(fterm::ExtractParentDirectory(L"C:\\\\settings.json") == L"C:\\",
         "collapses repeated slashes on drive-root path");
  Expect(fterm::ExtractParentDirectory(L"C:/settings.json") == L"C:/",
         "preserves trailing forward slash on drive-root path");
  Expect(fterm::ExtractParentDirectory(L"\\\\?\\C:\\settings.json") ==
             L"\\\\?\\C:\\",
         "preserves trailing slash on extended drive-root path");
  Expect(fterm::ExtractParentDirectory(L"C:\\Users\\a\\\\settings.json") ==
             L"C:\\Users\\a",
         "collapses repeated separators before filename");
  Expect(fterm::ExtractParentDirectory(L"settings.json").empty(),
         "returns empty for bare filename");
  Expect(fterm::ExtractParentDirectory(L"\\\\settings.json").empty(),
         "returns empty for leading separators only");
}

void TestNormalFile(const std::filesystem::path& root) {
  const auto file = root / L"settings.json";
  const std::string payload = "{\"fterm.preferences.v1\":{}}";
  WriteBytes(file, payload);
  const auto read = fterm::ReadSettingsFileGuarded(file.wstring());
  Expect(read.has_value() && *read == payload, "reads normal settings file");

  const std::wstring repeated_sep = root.wstring() + L"\\\\settings.json";
  const auto read_repeated = fterm::ReadSettingsFileGuarded(repeated_sep);
  Expect(read_repeated.has_value() && *read_repeated == payload,
         "reads settings file with repeated path separators");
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

void TestSizeBoundaryAndOversizedFile(const std::filesystem::path& root) {
  const auto exact_limit = root / L"exact_limit.json";
  const std::string exact_payload(fterm::kMaxStartupSettingsFileBytes, 'x');
  WriteBytes(exact_limit, exact_payload);
  const auto read_exact = fterm::ReadSettingsFileGuarded(exact_limit.wstring());
  Expect(read_exact.has_value() && read_exact->size() == exact_payload.size(),
         "accepts file at exact 2 MiB limit");

  const auto oversized = root / L"oversized.json";
  WriteBytes(oversized,
             std::string(fterm::kMaxStartupSettingsFileBytes + 1, 'a'));
  Expect(!fterm::ReadSettingsFileGuarded(oversized.wstring()).has_value(),
         "rejects file exceeding 2 MiB limit");
}

void TestRejectsNonDiskDevice(const std::filesystem::path& root) {
  const auto nul_device = root / L"NUL";
  Expect(!fterm::ReadSettingsFileGuarded(nul_device.wstring()).has_value(),
         "rejects non-disk NUL device");
}

void TestRejectsDirectoryJunction(const std::filesystem::path& root) {
  const auto target_dir = root / L"junction_target";
  std::error_code ec;
  std::filesystem::create_directory(target_dir, ec);
  WriteBytes(target_dir / L"settings.json", "{\"ok\":true}");

  const auto junction_dir = root / L"junction_dir";
  const bool created = CreateDirectoryJunction(junction_dir, target_dir);
  Expect(created, "creates unprivileged NTFS directory junction");
  if (created) {
    Expect(!fterm::ReadSettingsFileGuarded(
                (junction_dir / L"settings.json").wstring())
                .has_value(),
           "rejects NTFS directory junction parent");
    ::RemoveDirectoryW(junction_dir.c_str());
  }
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
  TestExtractParentDirectory();
  const std::filesystem::path root = MakeTempDir();
  TestNormalFile(root);
  TestEmptyAndMissingAndDirectory(root);
  TestSizeBoundaryAndOversizedFile(root);
  TestRejectsNonDiskDevice(root);
  TestRejectsDirectoryJunction(root);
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
