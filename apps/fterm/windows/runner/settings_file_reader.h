#ifndef RUNNER_SETTINGS_FILE_READER_H_
#define RUNNER_SETTINGS_FILE_READER_H_

#include <cstddef>
#include <optional>
#include <string>

namespace fterm {

constexpr std::size_t kMaxStartupSettingsFileBytes = 2u * 1024u * 1024u;

// Reads |path| into memory while guarding against symlink/junction traversal
// on both the parent directory and target file, non-disk files, directories,
// empty files, and files exceeding kMaxStartupSettingsFileBytes.
//
// Preserves non-link reparse points such as OneDrive / Cloud Files placeholders
// and NTFS deduplication entries.
std::optional<std::string> ReadSettingsFileGuarded(const std::wstring& path);

}  // namespace fterm

#endif  // RUNNER_SETTINGS_FILE_READER_H_
