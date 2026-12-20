---
trigger: glob
globs: "apps/fterm/**"
description: "fterm desktop and web app engineering and review invariants."
---

# fterm App Engineering & Review Invariants

1. **User-Asset Store Parity**: Keep `IoShaderProfileStore` and `IoThemeUserStore` lifecycle contracts aligned—normalize trailing path separators before leaf-only symlink checks, throw `StateError` on `_disposed` inside shared `_ensure*DirectoryAsync` helpers and across `await` boundaries before writes, forward `onDone: () => unawaited(close())` in watch sessions, and wrap `await sub.cancel()` in `try/finally`.
2. **Status Banner vs. Folder Notice Separation**: `_ConnectOverlayState` renders `FtermWorkspaceController.statusBanner` in danger red. Keep non-error folder notices on `folderStatusNotice` only, mirror only `isError` notices into `_statusBanner`, and clear `_statusBanner` on dismiss, auto-expiry, or replacement when it matches the active folder notice.
3. **Desktop Launcher Hardening & Coverage**: Use `runBoundedProcessExitZero` (`Process.start` + `stdin.close()` + background stdout/stderr drain + `process.kill()`) for macOS/Linux folder launchers so `FLUTTER_TEST` isolation in `openPlatformDirectory` does not leave timeout/kill branches uncovered under LCOV.
4. **Pure-Dart vs. Native Runner Boundary**: Keep desktop folder launchers pure Dart in `lib/src/desktop_launch_env_io.dart` unless a PR intentionally scopes a native platform-channel change in `windows/runner/flutter_window.cpp` (which triggers `--panel` review per global rules).
