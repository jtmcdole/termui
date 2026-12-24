# fterm

Flutter native desktop terminal multiplexer (`macos`, `linux`, `windows`) and WebAssembly client (`web`) for `termui_caster`, built on `package:termui_flutter`, `package:termui_pty`, `package:termui_audio_flutter`, and `package:termui_cast_client_core`.

See [SPEC.md](../SPEC.md) for the custom terminal escape sequences (audio, shaders, cell transforms, queries) and chunked file transfer protocol.

## Features & Controls

- **Desktop local startup**: Spawns your interactive shell (`$SHELL`, `pwsh.exe`, or `%COMSPEC%`) immediately on startup via `PtyRouter` and connects configured relays in the background.
- **Multiple remote relay connections (`Settings > Connections`)**: Connect desktop sessions to several relays at once with per-connection viewer/caster tokens, optional 1-grapheme tab emoji badges (searchable inline emoji picker or OS emoji picker), custom TLS CA bundles, and Cloud Run IAP settings persisted in `fterm.relay_connections.v2` (with automatic one-way `v1` migration). Remote tabs display their connection's emoji badge (or cloud icon) and connection uptime on hover, the Session Picker groups remote sessions by relay, and Web retains single-origin `sessionStorage` isolation.
- **Desktop window geometry persistence**: Restores your last remembered window size, position, and maximized state across restarts on macOS, Linux, and Windows. On Windows, the runner reads saved geometry before window creation and keeps the window cloaked via `DWMWA_CLOAK` until the first rendered shell frame commits. Configure **Remember Last**, **Custom Default** (width, height, optional X/Y, maximized, Use Current Window, and Reset), or **System Default** under **Settings > Interface > Window** (`fterm.preferences.v1`).
- **Per-pane relay sharing (`Ctrl+\ b`)**: Toggle relay broadcast on any local desktop pane (`killPty: false` on stop) while filtering self-cast `SessionId`s out of the Session Picker. When multiple share-capable relays are configured without a default share relay, `fterm` opens a share-target picker modal so you can choose the target relay.
- **Remote shell spawning**: Start new remote shells on casters running with `--allow-spawn` via the Command Palette (`> New Remote Shell`) or by right-clicking the tab bar `+` button. Active remote tabs target that tab's host directly, while local tabs list every spawnable remote session and append session IDs when titles collide.
- **Scrollback length (`0..100,000`, default `5,000`)**: Configure primary-screen scrollback retention under **Settings > System > Graphics & Performance** or via the Command Palette (`fterm.preferences.v1`). Updates apply live to open local desktop panes and remote client caches (`0` disables retention), and attach as a spawn override for new remote shells when connected over authenticated `wss://`. Override per session on desktop with `--scrollback-lines`, `FTERM_SCROLLBACK_LINES`, or `TERMUI_CAST_SCROLLBACK_LINES`.
- **Binary split trees & single shared atlas**: Horizontal (`Ctrl+\ |`, `Ctrl+\ %`, `Cmd+D`) and vertical (`Ctrl+\ -`, `Ctrl+\ "`, `Cmd+Shift+D`) splits with `1px` draggable dividers, `hjkl`/arrow navigation, `Ctrl+\ z` zoom, and `TerminalSurface` leaves sharing one `GlyphAtlas`.
- **Smallest-viewport sizing**: Intersects viewport dimensions across active local and remote subscribers before resizing PTYs, dimming excess canvas margins cleanly.
- **Audio & Web CSP**: Lazy first-gesture `FlutterAudioEngine` setup with stereo-panned `BEL` chimes, `ESC _ A` (`APC A`) tones/clips, and external `web/audio_unlock.js` (zero inline scripts).
- **28px tab bar & 0px bottom bar**: Supports `top` (with `72px` macOS traffic-light inset and empty-strip window drag), `left`, `hidden`, and `autoHideSingle` modes, drag-to-reorder tabs in `top` and `left` modes, unread bell badges, and live vs user-pinned titles (`clearPin`).
- **Customizable tab colors, auto-color rules, and grouping**: Right-click any tab (or open the Command Palette) to tint tabs from a customizable CharmTone starter palette, cluster matching tabs with **Group Tabs by Color**, or jump straight to **Settings > Interface > Tab Colors** with an Add/Edit Rule modal pre-filled for that tab's title. Configure global background opacity, edit swatches with a Blender-style HSV/RGB/Alpha color picker (or bulk `NAME=COLOR` text), and match shell titles via exact, glob, or regex rules in **Off**, **On Open**, or **Live** mode (`fterm.preferences.v1`).
- **Per-tab shader pinning & title-based auto-shader rules**: Right-click any tab (or use the Command Palette for single-shader pins, explicit **None (Off)**, and reset) to pin built-in presets, custom `.glsl` chains, or explicit **None (Off)** with optional per-tab background opacity overrides, or jump straight to **Settings > Shaders > Tab Shaders** to add exact, glob, or regex auto-shader rules in **Off**, **On Open**, or **Live** mode (`fterm.preferences.v1`). Manual pins apply across the whole tab while auto-shader rules evaluate per split pane (automatically revealing background shaders at 50% opacity when global opacity is 100%).
- **In-app GLSL shader editor (`Ctrl+\ e`)**: Opens a live Shadertoy GLSL editor tab with syntax highlighting, SGR 58 diagnostic squiggles, live BG/FG preview (`Solo` or `Blend`), multi-line selection, host clipboard copy/cut/paste (`Cmd+C`/`X`/`V` on macOS, `Ctrl+C`/`X`/`V` on Windows and Linux, or **Copy Shader Source** in the tab context menu), select all, undo/redo, word and line navigation, Save (`Alt+S` / `Cmd+S`), and Save As (`Alt+Shift+S` / `Cmd+Shift+S` / `Ctrl+Shift+S` or tab context menu).
- **GPU shader Emergency Stop (`Ctrl+Shift+F6` or `Ctrl+\ 0`)**: Immediately bypasses all custom and preset shaders across desktop and web, paired with a per-shader `GpuFrameWatchdog` warmup grace window and an out-of-band recovery pill. Custom user shaders can override the default 33ms slow-frame limit (`1ms..2000ms` or `Unlimited`) under **Settings > Shaders > Custom Shaders & Parameters** (`fterm.preferences.v1`) or via an inline `// @fterm-frame-budget: 100ms` (or `off`) comment directive, while hard GPU failures, 2-second hangs, and untrusted CLI shaders remain guarded.
- **Settings & shader bundle export/import (`.fterm.zip`)**: Open **Export Settings & Shaders…** or **Import Settings & Shaders…** from the Settings menu or Command Palette to move preferences, custom GLSL shaders, user themes, wallpapers, and `v2` relay profiles between machines (desktop and Web). Auth tokens and private CA certificates stay excluded by default behind opt-in safety switches, an explicit confirmation prompt, private output permissions (`0600` / user ACL), and a runtime secret canary. Imports stage affected settings-folder files in memory and display side-by-side `diff_match_patch` hunks so you can resolve shader, certificate, relay URL, and unlimited frame-budget conflicts, then choose **Accept All**, **Accept Selected**, or **Abort** with zero disk writes.

## Install from GitHub Releases

Prebuilt desktop archives are published on [GitHub Releases](https://github.com/jtmcdole/termui/releases) without paid Apple Developer ID or Windows Authenticode code-signing certificates. Follow the platform steps below on first launch.

### macOS (`fterm-macos-arm64.tar.gz`)

macOS Gatekeeper quarantines unsigned archives downloaded in a browser and may report `fterm.app` as damaged. Clear the quarantine extended attribute after extracting, then open the app:

```bash
tar -xzf fterm-macos-arm64.tar.gz
xattr -dr com.apple.quarantine fterm.app
open fterm.app
```

You can move `fterm.app` into `/Applications` after clearing quarantine.

### Windows (`fterm-windows-x64.zip`)

Extract the full `.zip` archive to a folder so `conpty.dll`, `OpenConsole.exe`, `THIRD-PARTY-NOTICES.txt`, and `data/` stay next to `fterm.exe`:

```powershell
Expand-Archive -Path fterm-windows-x64.zip -DestinationPath .\fterm
.\fterm\fterm.exe
```

If Windows Defender SmartScreen shows **"Windows protected your PC"** on first launch, select **More info** and then **Run anyway**. Downloading via `gh release download` or `curl.exe` avoids adding the browser Mark-of-the-Web stream.

### Linux (`fterm-linux-x64.tar.gz`, `fterm-linux-arm64.tar.gz`)

Prebuilt Linux archives target `ubuntu-24.04` / `ubuntu-24.04-arm` (Ubuntu 24.04) and require glibc 2.39 or newer. Extract the archive matching your architecture (`x64` or `arm64`) into its own directory so `lib/` and `data/` remain adjacent to the `fterm` binary:

```bash
mkdir -p fterm
tar -xzf fterm-linux-x64.tar.gz -C fterm
# or on ARM64 (aarch64):
# tar -xzf fterm-linux-arm64.tar.gz -C fterm
./fterm/install-desktop.sh   # optional: installs launcher entry + dock/app icons
./fterm/fterm
```

Run `./fterm/install-desktop.sh --uninstall` to remove the desktop entry and icons from `${XDG_DATA_HOME:-~/.local/share}`.

### Relay Server & Caster Bundles (`termui_cast_server-<os>-<arch>`, `termui_cast-<os>-<arch>`, `fterm-web.tar.gz`)

- `termui_cast_server-<os>-<arch>.tar.gz` / `.zip` bundles `bin/termui_cast_server` with the prebuilt `fterm` WASM web viewer under `web/` (compressible assets stored as `.gz` without uncompressed duplicates). Running `./bin/termui_cast_server` auto-discovers `../web` on startup.
- `termui_cast-<os>-<arch>.tar.gz` / `.zip` contains only the lightweight caster CLI (`bin/termui_cast` + native PTY libraries).
- `fterm-web.tar.gz` contains the same gzip-only `web/` tree for `termui_cast_server --web-dir` or reverse proxies configured for gzip-only static files (such as Nginx `gzip_static always; gunzip on;`).

Portable desktop installs of `fterm` detect `bin/termui_cast` and `bin/termui_cast_server` beside the app and offer to upgrade them together with `fterm` under **Settings > Updates**. When either binary is missing, the **Companion Binaries** panel lets you download and install it directly from the matching immutable GitHub Release.

## Run in Chrome

```bash
flutter run -d chrome \
  --dart-define=TERMUI_CAST_SERVER_URL=ws://127.0.0.1:8420/v1/client \
  --dart-define=TERMUI_CAST_TOKEN=dev-client
```

Pass tokens on Web via `#token=...` URL fragments or `--dart-define=TERMUI_CAST_TOKEN=...` to keep credentials out of `Referer` headers and server access logs. On startup, the web app immediately scrubs `#token=...` from the browser address bar and history.

## Run on Native Desktop (macOS, Linux, Windows)

Launch on `macos`, `linux`, or `windows` using `--dart-define`, runtime environment variables, or CLI flags (`--server` / `--url`, `--token`, `--caster-token`, `--scrollback-lines` / `FTERM_SCROLLBACK_LINES` / `TERMUI_CAST_SCROLLBACK_LINES`, `--quit-on-exit`, and `-- <executable> [args...]`):

```bash
# Runtime environment variables (replace -d macos with -d linux or -d windows)
TERMUI_CAST_SERVER_URL=ws://127.0.0.1:8420/v1/client \
TERMUI_CAST_TOKEN=dev-client \
TERMUI_CAST_CASTER_TOKEN=dev-caster \
flutter run -d macos

# CLI flags via Flutter desktop entrypoint args
flutter run -d macos \
  -a --server=ws://127.0.0.1:8420/v1/client \
  -a --token=dev-client \
  -a --caster-token=dev-caster

# Or directly against a built desktop binary
./build/macos/Build/Products/Debug/fterm.app/Contents/MacOS/fterm \
  --server ws://127.0.0.1:8420/v1/client \
  --token dev-client \
  --caster-token dev-caster
```

### Run a Command on Startup (`[--] <executable> [args...]`)

Pass a trailing command (recommended after `--`) to launch an executable in the initial desktop tab instead of your default shell:

```bash
# Run btop directly in the initial tab (keeps the pane open after exit)
fterm -- btop -p 1

# Close the pane when btop exits (and quit fterm if no other panes or tabs remain)
fterm --quit-on-exit -- btop -p 1
```

Put all `fterm` flags before `--` (or before the positional executable). Every argument after `--` is forwarded verbatim as the executable and its arguments; always pass `--` when the child command carries flags that could match `fterm` options or OS launch prefixes (such as `--window-title` on Windows or `-NS*`, `-Apple*`, and `-psn_*` on macOS). The process starts in your current working directory without a POSIX login-shell `-l` flag, while any tabs or splits you open later use your configured default shell.

By default, the pane remains open after the command finishes so you can inspect its output. Add `--quit-on-exit` (which requires a startup command) to close that pane automatically on exit and quit `fterm` when no other panes or tabs remain.

### Connecting Through Google Cloud Run IAP

Desktop clients can connect to relays gated behind Google Cloud Run Identity-Aware Proxy (IAP) over `wss://`. Authenticate the WebSocket upgrade with a service-account JSON key file (`--iap-key-file` / `TERMUI_CAST_IAP_KEY_FILE`) or `gcloud iam service-accounts sign-jwt` (`--iap-service-account` / `TERMUI_CAST_IAP_SERVICE_ACCOUNT`):

```bash
# Local pure-Dart RS256 signing from a service-account JSON key file
TERMUI_CAST_SERVER_URL=wss://relay.example.run.app/v1/client \
TERMUI_CAST_TOKEN=viewer-secret \
TERMUI_CAST_IAP_KEY_FILE=/path/to/service-account.json \
flutter run -d macos

# Or via gcloud IAM service-account impersonation on the CLI
./build/macos/Build/Products/Debug/fterm.app/Contents/MacOS/fterm \
  --server wss://relay.example.run.app/v1/client \
  --token viewer-secret \
  --iap-service-account viewer@my-project.iam.gserviceaccount.com
```

Desktop launchers often skip shell init files. Open **Settings > Connections** (click the cloud icon in the tab bar, or press `Ctrl+\ c` and select **Manage Connections**), select **Service Account**, and fill in **gcloud Path Override** and **gcloud Environment** with one `KEY=VALUE` per line. On Context-Aware Access hosts, add `CLOUDSDK_CONTEXT_AWARE_USE_CLIENT_CERTIFICATE=true` and `CLOUDSDK_CONTEXT_AWARE_CERTIFICATE_CONFIG_FILE_PATH=/etc/certificate_config.json`. Lines starting with `#` are ignored, and a leading `export ` prefix is stripped. Connection and `gcloud` signing errors appear in the Connections tab, Session Picker, and cloud status tooltip.

When running on Web without a server/token, `fterm` opens **Settings > Connections** (dismissible with `Escape`). Desktop settings and saved relay profiles persist to `${XDG_CONFIG_HOME:-~/.config}/fterm/settings.json` (`0700` dir, `0600` atomic file on POSIX; migrating legacy `termui_cast/settings.json` under the same config root) and `%APPDATA%\fterm\settings.json` on Windows. Use per-connection **Connect** / **Disconnect** controls in **Settings > Connections** or the Command Palette, or **Disconnect All Relays** from **Sessions & Shells** (`Ctrl+\ c`) or the Command Palette to stop active relays and local shares while keeping saved profiles intact.

### Connecting to Private-CA `wss://` Relays

For relays using a private CA over `wss://`, pass `--tls-ca` or set `TERMUI_CAST_TLS_CA` on desktop (`macos`, `linux`, `windows`):

```bash
TERMUI_CAST_SERVER_URL=wss://192.168.1.50:8420/v1/client \
TERMUI_CAST_TOKEN=viewer-secret \
TERMUI_CAST_TLS_CA="$HOME/.config/termui_cast/tls/ca.pem" \
flutter run -d macos
```

You can also open **Settings > Connections**, click **Browse** next to **Custom TLS CA Certificate** to select `ca.pem` (or type the path directly), and save. `fterm` stores the path per connection in `settings.json` and forwards it when you share a local pane with `Ctrl+\ b` over `wss://`. On Web, browsers rely on the OS certificate store instead of a local `.pem` path.

## Build and Test

```bash
flutter analyze
flutter test
flutter build web --wasm --no-web-resources-cdn
flutter build macos
```

### Updating Flutter Golden Tests (Linux-only)

Flutter UI screenshot goldens (`apps/fterm/test/goldens/` and `packages/termui_flutter/test/goldens/`) run strictly on **Linux** (`Platform.isLinux`) for deterministic FreeType font rasterization across CI runners.

On a Linux host:

```bash
flutter test --update-goldens
```

On macOS or Windows with Docker and [`gh act`](https://github.com/nektos/gh-act), run the Linux workflow locally to inspect failures or accept golden updates:

```shell
# Verify goldens locally in a Linux container (writes diffs into test/failures/)
gh act \
  -b \
  --container-architecture linux/amd64 \
  --container-options="--tty" \
  --workflows ".github/workflows/apps.yml" \
  -j test-apps \
  --matrix os:ubuntu-latest \
  --matrix suite:fterm

# Update fterm goldens locally in a Linux container
gh act \
  -b \
  --env UPDATE_GOLDENS=true \
  --container-architecture linux/amd64 \
  --container-options="--tty" \
  --workflows ".github/workflows/apps.yml" \
  -j test-apps \
  --matrix os:ubuntu-latest \
  --matrix suite:fterm
```

On GitHub Actions, failed Linux golden runs automatically upload `test/failures/*.png` as a `fterm-golden-failures` (or `flutter-golden-failures`) workflow artifact so you can review or download the rendered `*_testImage.png` without running Docker locally.

### Desktop Versioning & Testing Auto-Updates

`fterm` reads its compiled semantic version from `appBuildName` (`package:flutter/services.dart`), which Flutter (`>=3.41.0`) populates automatically via `FLUTTER_BUILD_NAME`:

- `flutter test`, `flutter run`, and `flutter build` read `version:` from `apps/fterm/pubspec.yaml` automatically. Never hardcode a version string in Dart.
- Pass `--build-name=<x.y.z>` to `flutter build` when testing updates locally (for example, `flutter build windows --release --build-name=0.2.0`). `flutter run` does not accept `--build-name`, and Flutter reserves `FLUTTER_BUILD_NAME` so `--dart-define=FLUTTER_BUILD_NAME=...` is rejected.
- Copy the release bundle (`build/windows/x64/runner/Release`, `build/linux/<arch>/release/bundle`, or `build/macos/Build/Products/Release/fterm.app`) into a standalone writable folder (such as `C:\temp\fterm-test` or `~/fterm-test`) before testing self-updates. `resolvePortableInstallLayout` disables in-place updates inside `build/`, in debug/profile builds (`!kReleaseMode`), and under `FLUTTER_TEST`.

## Releasing on GitHub

Releases use a two-step GitHub Actions pipeline powered by Melos and **GitHub Immutable Releases**:

1. If workspace libraries under `packages/` have unreleased changes that `fterm` depends on, run **[Prepare release](../../.github/workflows/release-prepare.yml)** first so Melos versions and tags those packages.
2. Run **[Prepare fterm release](../../.github/workflows/release-fterm-prepare.yml)** (`Actions -> Prepare fterm release -> Run workflow`):
   - For a pre-release, select `mode: prerelease` (automatic `-dev.N` bump) or pass `manual_version: X.Y.Z-rc.N` with `mode: standard` (`manual_version` is only supported in `standard` mode).
   - To graduate a pre-release to stable, select `mode: graduate` (`manual_version: ''`) to promote `-dev.N` / `-rc.N` to `X.Y.Z`.
   - For a standard release, leave `mode: standard` and `manual_version: ''` so Melos bumps from Conventional Commits and opens (or updates) a `chore(fterm-release): release fterm vX.Y.Z` pull request against `main`.
3. Review and merge that pull request into `main`. **[Release fterm](../../.github/workflows/release-fterm.yml)** builds the `macos-arm64`, `linux-x64`, `linux-arm64`, and `windows-x64` archives with `--build-name` (Linux archives are built on `ubuntu-24.04` / `ubuntu-24.04-arm`, requiring glibc 2.39+), uploads them to a draft release, and promotes `--draft=false` so GitHub locks the `fterm-vX.Y.Z` tag and `sha256:` asset digests as immutable. Note that `fterm`'s auto-updater requires `immutable: true` and rejects releases published before repository immutability was enabled (`<= v0.2.2`).

You can also trigger **[Release fterm](../../.github/workflows/release-fterm.yml)** manually via `workflow_dispatch` to cut a draft release or override the version string.
