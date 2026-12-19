#include "settings_file_reader.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <cstdint>

namespace fterm {

namespace {

class ScopedHandle {
 public:
  explicit ScopedHandle(HANDLE handle) noexcept : handle_(handle) {}
  ~ScopedHandle() {
    if (handle_ != nullptr && handle_ != INVALID_HANDLE_VALUE) {
      ::CloseHandle(handle_);
    }
  }

  ScopedHandle(const ScopedHandle&) = delete;
  ScopedHandle& operator=(const ScopedHandle&) = delete;

  HANDLE get() const noexcept { return handle_; }
  bool valid() const noexcept {
    return handle_ != nullptr && handle_ != INVALID_HANDLE_VALUE;
  }

 private:
  HANDLE handle_;
};

bool QueryAttributeTagInfo(HANDLE handle, FILE_ATTRIBUTE_TAG_INFO* out_info) {
  return ::GetFileInformationByHandleEx(
             handle, FileAttributeTagInfo, out_info,
             static_cast<DWORD>(sizeof(*out_info))) != FALSE;
}

bool IsDisallowedReparseLink(const FILE_ATTRIBUTE_TAG_INFO& info) {
  if ((info.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) == 0) {
    return false;
  }
  return info.ReparseTag == IO_REPARSE_TAG_SYMLINK ||
         info.ReparseTag == IO_REPARSE_TAG_MOUNT_POINT;
}

std::wstring ExtractParentDirectory(const std::wstring& path) {
  const std::size_t sep = path.find_last_of(L"\\/");
  if (sep == std::wstring::npos || sep == 0) {
    return {};
  }
  return path.substr(0, sep);
}

bool ValidateParentDirectory(const std::wstring& dir_path) {
  if (dir_path.empty()) {
    return true;
  }
  const ScopedHandle dir_handle(::CreateFileW(
      dir_path.c_str(), FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING,
      FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
  if (!dir_handle.valid()) {
    return false;
  }
  FILE_ATTRIBUTE_TAG_INFO info{};
  if (!QueryAttributeTagInfo(dir_handle.get(), &info)) {
    return false;
  }
  if ((info.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    return false;
  }
  return !IsDisallowedReparseLink(info);
}

}  // namespace

std::optional<std::string> ReadSettingsFileGuarded(const std::wstring& path) {
  if (path.empty()) {
    return std::nullopt;
  }
  if (!ValidateParentDirectory(ExtractParentDirectory(path))) {
    return std::nullopt;
  }

  const ScopedHandle file_handle(::CreateFileW(
      path.c_str(), GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
  if (!file_handle.valid()) {
    return std::nullopt;
  }
  if (::GetFileType(file_handle.get()) != FILE_TYPE_DISK) {
    return std::nullopt;
  }

  FILE_ATTRIBUTE_TAG_INFO info{};
  if (!QueryAttributeTagInfo(file_handle.get(), &info)) {
    return std::nullopt;
  }
  if ((info.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0 ||
      IsDisallowedReparseLink(info)) {
    return std::nullopt;
  }

  LARGE_INTEGER file_size{};
  if (::GetFileSizeEx(file_handle.get(), &file_size) == FALSE ||
      file_size.QuadPart <= 0 ||
      static_cast<std::uint64_t>(file_size.QuadPart) >
          kMaxStartupSettingsFileBytes) {
    return std::nullopt;
  }

  const std::size_t expected_bytes =
      static_cast<std::size_t>(file_size.QuadPart);
  std::string buffer(expected_bytes, '\0');
  std::size_t total_read = 0;
  while (total_read < expected_bytes) {
    const DWORD chunk = static_cast<DWORD>(expected_bytes - total_read);
    DWORD bytes_read = 0;
    if (::ReadFile(file_handle.get(), buffer.data() + total_read, chunk,
                   &bytes_read, nullptr) == FALSE) {
      return std::nullopt;
    }
    if (bytes_read == 0) {
      break;
    }
    total_read += bytes_read;
  }
  if (total_read == 0) {
    return std::nullopt;
  }
  buffer.resize(total_read);
  return buffer;
}

}  // namespace fterm
