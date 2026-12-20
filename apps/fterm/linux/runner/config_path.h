#ifndef RUNNER_CONFIG_PATH_H_
#define RUNNER_CONFIG_PATH_H_

#include <optional>
#include <string>

namespace fterm {

// Resolves the Linux fterm configuration directory from XDG_CONFIG_HOME and
// HOME following the XDG Base Directory Specification:
//   - When |xdg_config_home| is non-empty after ASCII whitespace trimming and
//     starts with '/', returns "<xdg>/fterm".
//   - Otherwise, when |home| is non-empty after ASCII whitespace trimming,
//     returns "<home>/.config/fterm".
//   - Returns std::nullopt when neither provides a usable root.
std::optional<std::string> ResolveLinuxConfigDir(const char* xdg_config_home,
                                                 const char* home);

}  // namespace fterm

#endif  // RUNNER_CONFIG_PATH_H_
