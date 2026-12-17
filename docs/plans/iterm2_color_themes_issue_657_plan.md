# Expanded Color Themes via iTerm2-Color-Schemes (Issue #657)

Add a curated catalog of permissively licensed themes from `mbadolato/iTerm2-Color-Schemes` alongside local user theme loading. It also covers OKLab grouping, light/dark pairing, overlay contrast clamping, a Settings ANSI preview picker, Command Palette live preview, and `/v1/themes` endpoints.

## User Review Required

> [!IMPORTANT]
> `packages/termui` stays backwards-compatible (pure Dart `>=3.11.0`): it adds `TerminalContrast.srgbToLinear`, `TerminalContrast.linearToSrgbByte`, `TerminalContrast.srgbToOklab`, `TerminalContrast.inferBrightness`, and `TerminalColorTheme.copyWith`, while leaving all 8 existing preset constants intact. Theme JSON serialization (`encodeTerminalColorThemeJson`/`tryDecodeTerminalColorThemeJson`) lives in `apps/fterm` via `json_serializable` DTOs so `packages/termui` stays free of serialization dependencies. `apps/termui_cast/client_core` adds an optional `themeLookup` callback to `TerminalThemeSettings.resolveActiveTheme`, defaulting to `TerminalColorTheme.byId`.

> [!WARNING]
> Several `apps/fterm` behaviors change intentionally and require `AGENTS.md` §3 Rule 5 breaking-change review where applicable. Picking a theme in `system` mode keeps OS auto-switching active instead of forcing `dark` or `light`. `catppuccin_mocha` and `gruvbox_dark` hide from `fterm`'s picker and alias to MIT upstream entries. `GET /v1/ui` marks `availableThemes` deprecated in favor of `GET /v1/themes`, and `FtermOverlayPalette` clamps low-contrast colors to WCAG floors.

## Resolved Decisions

| Topic | Decision | Rationale |
| :--- | :--- | :--- |
| Upstream sync & CI | Run sync script offline against a pinned commit; commit generated assets. | Regular builds and CI make zero network calls. |
| Catalog scope | Curated permissive list (~60 to 80 themes) plus user-supplied themes. | Keeps quality high and licensing clean while letting users bring their own palettes. |
| License filter | Allow `MIT`, `Apache-2.0`, `MIT OR Apache-2.0`, `0BSD`, `BSD-*`, `ISC`, `CC0-1.0`, `Unlicense`, `Zlib`. Exclude `unknown`, `nonfree`, copyleft (`GPL-*`, `LGPL-*`, `CC-BY-SA-*`), and `CC-BY-4.0` for MVP. | Top-level `LICENSE` covers only the collection, not individual themes. `CC-BY-4.0` is deferred below. |
| Built-in retention rule | Keep built-ins not pulled from `iTerm2-Color-Schemes` (`termui_*`, `high_contrast_*`, `solarized_*`). Hide and alias `catppuccin_mocha` and `gruvbox_dark`. | Drops placeholder stand-ins without breaking `packages/termui` public API or saved `settings.json` files. |
| Startup latency | Cache un-overridden active dark and light `TerminalColorTheme` snapshots in `FtermPreferences` (~850 bytes). | Frame 1 renders synchronously with zero flash and zero catalog parsing. |
| Custom user themes | Load loose `ghostty` files and compiled `v1` JSON bundles from `~/.config/fterm/themes/` (macOS/Linux) or `%APPDATA%\fterm\themes\` (Windows), plus bounded Web `localStorage` import and delete. | Users drop single `ghostty` files directly or run our sync tool locally on `.itermcolors` files, keeping XML/P3 parsing out of `fterm`. |
| Settings UI | Keep existing `Themes` tab; add a standalone picker reusing `settings_primitives` plus a `widget_book`-inspired ANSI preview. | Avoids coupling runtime/user themes into static `SettingsCatalog.search` and avoids the font picker's download/OS complexity. |
| Light/dark pairing | Show independent `Dark Theme` and `Light Theme` slots in `system` mode with a one-click `Pair with <Counterpart>` chip and clean unlinked fallback. | Selecting a theme keeps OS auto-switching active and avoids surprising silent slot changes on first try. |
| Visual grouping | Precompute Cartesian OKLab signatures in the sync tool and on load for custom themes. | Supports tone/hue buckets and "Similar to active" sorting without hue wrap-around or cancellation bugs. |
| Automation API | Add `GET /v1/themes` and `GET /v1/themes/<theme_id>`, keep `GET /v1/ui` `availableThemes` deprecated, and add optional `appearanceMode`/slot fields on `POST /v1/ui`. | Keeps v1 clients working while letting PR review decide if `availableThemes` can be dropped later. |

### Deferred Licensing Note: Why `CC-BY-4.0` Is Excluded for MVP

All 56 `CC-BY-4.0` schemes in `iTerm2-Color-Schemes` come from `terminalthemes.com` artwork series (none of the mainstream developer themes). Including `CC-BY-4.0` adds three compliance catches:

- Section 3(a)(1)(B) requires noting any changes made. Upstream `tools/gen.py` mutates low-contrast hex values (`adjust_colors_for_wcag(1.75)`), and `fterm` clamps contrast for readability.
- Section 3(a) requires creator names, source URIs, and license links, while `licenses.yml` records only source URLs.
- Creative Commons advises against `CC-BY-4.0` for bundled software assets (unlike `CC0-1.0`).

Excluding `CC-BY-4.0` avoids these catches for MVP. If demand appears later, we can revisit `CC-BY-4.0` attribution handling separately.

## Existing System Context & Constraints

- Workspace SDK floors from `AGENTS.md`: `packages/termui` and `apps/termui_cast/client_core` stay pure Dart `>=3.11.0`; `apps/fterm` targets Flutter `>=3.50.0` / Dart `>=3.13.0`.
- Strict Dart rules: ban `dynamic` and `<dynamic>`, keep cognitive complexity `<= 15`, and add `///` docs on all public symbols (including `apps/fterm/tool/`). Guard Web imports against `dart:io` leaks and hit `>= 90%` LCOV diff coverage.
- `FtermWorkspaceController` initializes `_colorResolver` synchronously in its initializer list (`apps/fterm/lib/src/workspace/fterm_workspace_controller.dart:548-551`) via static `_buildColorResolver` (`L647-653`). New `FtermPreferences` fields must sync across constructor, `updateWorkspaceSettings` (`L3586-3594`), `updatePreferences`, `_applyCurrentSettingsToRuntime` (`L4763-4795`), and `setPlatformBrightness` (`L4798-4803`). `_FtermShellScaffoldState._computeLayoutSignature` (`L413`) already hashes `ws.activeTerminalTheme`.
- `FtermOverlayPalette.fromTerminalTheme` (`apps/fterm/lib/src/ui/fterm_overlays.dart:314-333`) uses alpha `0.65` for `muted` (ignored by `TerminalContrast.contrastRatio`) and ignores `surfaceAlt`. `fterm_shell_scaffold.dart` reads raw `resolveAnsi256(...)` at `L1225-1226`, `L1533-2710`, and `L3676-3677`.
- `AboutRepository.loadPackageLicenses` (`apps/fterm/lib/src/about/about_repository.dart:76-82`) creates one UI row per `LicenseRegistry` package name. Group theme notices under `'iTerm2-Color-Schemes'` at rank `5` in `_priorityRanks` (`L7-22`), shifting `'termui'`..`'termui_caster_cli'` to `6..14`.
- Existing tests impacted across waves: `about_overlay_test.dart`, `desktop_launch_and_storage_test.dart` (`L780-807`), `settings_overhaul_test.dart` (`L449-507`), `palette_fuzzy_and_commands_test.dart` (`L697-746, 1184-1311`), `command_palette_widget_test.dart` (`L769-779`), `descriptor_parity_test.dart` (`L406`), `automation_integration_test.dart` (`L148-202, 812-867`), and `fterm_shell_widget_test.dart` (`L3039-3082`).
- Native Windows startup (`apps/fterm/windows/runner/startup_settings.cpp:90-112`) skips nested `{}`/`[]` cleanly via `SkipBalancedContainer`, so storing ~850 bytes of cached theme JSON in `settings.json` is safe.

## Target Architecture & Wave Topology

This architecture splits **active color rendering** from **catalog browsing**. Active rendering needs one `TerminalColorTheme` (~400 bytes JSON), hydrated synchronously from built-ins or cached snapshots in `FtermPreferences`. `ThemeCatalogController` loads the full catalog lazily on first Settings, Command Palette, or Automation API use.

When either persisted slot starts with `user:`, startup schedules a deferred post-Frame-1 load. External edits to custom theme files stay in sync and arm `Directory.watch`.

```mermaid
flowchart TD
    subgraph W1["Wave 1: Core Contracts, Shared Models/Parser, Sync Tool & Assets [Sequential]"]
        S1["termui OKLab/JSON, client_core themeLookup, shared models/parser/store stubs, sync tool, curated_themes.json, LicenseRegistry"]
    end
    subgraph W2["Wave 2: Runtime Catalog, User Store & Chrome Contrast [Parallel - Disjoint Files]"]
        T2A["Track 2A: ThemeCatalogController, cached snapshots, workspace sync & preview hooks"]
        T2B["Track 2B: ThemeUserStore implementations (io/web/stub)"]
        T2C["Track 2C: FtermOverlayPalette & fterm_shell_scaffold contrast clamping"]
        V2["Wave 2 Verifier & Barrier Gate"]
        T2A -.-> V2
        T2B -.-> V2
        T2C -.-> V2
    end
    subgraph W3["Wave 3: Settings Theme Picker, ANSI Preview & Pairing [Sequential]"]
        S3["SettingsThemeSpecimenPreview, SettingsThemePicker, SettingsThemesSection, descriptors"]
    end
    subgraph W4["Wave 4: Command Palette Live Preview & Automation API [Parallel - Disjoint Files]"]
        T4A["Track 4A: Inline palette theme picker & rollback-safe preview UI"]
        T4B["Track 4B: /v1/themes, /v1/themes/:id, POST /v1/ui & OpenAPI spec"]
        V4["Wave 4 Verifier & Cross-Package Gate"]
        T4A -.-> V4
        T4B -.-> V4
    end
    W1 --> W2 --> W3 --> W4
```

### Orchestration & Parallel Verification Matrix

| Wave / Track | Execution Mode | Orchestrator / Role | Workspace Isolation | Owned Files / Scope | Verification Gate |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Wave 1** | Sequential | Coordinator / Single Agent | Primary workspace | `terminal_palette.dart`, `terminal_theme_settings.dart`, `theme_catalog_models.dart`, `theme_bundle_dto.dart`, `ghostty_theme_parser.dart`, `theme_user_store.dart` + stubs, `sync_iterm2_themes.dart`, `sync_manifest_models.dart`, `curated_iterm2_themes.yaml` + `.schema.json`, `assets/themes/*`, `apps/fterm/pubspec.yaml`, `font_loader.dart`, `about_repository.dart`, Wave 1 tests | `dart test` (`termui`, `client_core`) + `flutter test test/sync_iterm2_themes_test.dart test/about_overlay_test.dart` |
| **Track 2A** | Parallel (Wave 2) | Subagent (`catalog-workspace`) | `workspace: "share"` | `theme_catalog_controller.dart`, `settings_storage.dart`, `fterm_workspace_controller.dart`, `fterm_pane_controller.dart`, `fterm_app.dart`, `desktop_launch_and_storage_test.dart`, `theme_catalog_controller_test.dart`, `automation_integration_test.dart` (`L200`) | `flutter test test/theme_catalog_controller_test.dart test/desktop_launch_and_storage_test.dart test/automation_integration_test.dart` |
| **Track 2B** | Parallel (Wave 2) | Subagent (`user-store`) | `workspace: "share"` | `theme_user_store_kv.dart`, `theme_user_store_io.dart`, `theme_user_store_web.dart`, `theme_user_store_stub.dart`, `theme_user_store_test.dart` | `flutter test test/theme_user_store_test.dart` |
| **Track 2C** | Parallel (Wave 2) | Subagent (`chrome-contrast`) | `workspace: "share"` | `fterm_overlays.dart`, `fterm_shell_scaffold.dart`, `theme_chrome_contrast_test.dart` | `flutter test test/theme_chrome_contrast_test.dart test/fterm_shell_widget_test.dart` |
| **Wave 2 Verifier** | Parallel Critic | Subagent (`verifier`) | `workspace: "inherit"` | Audits zero file overlap, Web zero `dart:io` leaks, preference sync sites, complexity `<= 15` | `dart analyze --fatal-infos` + `flutter build web --wasm --no-web-resources-cdn` |
| **Wave 3** | Sequential | Coordinator / Single Agent | Primary workspace | `settings_theme_picker.dart`, `settings_sections.dart`, `settings_descriptors.dart`, `settings_overhaul_test.dart` | `flutter test test/settings_overhaul_test.dart test/settings_descriptors_test.dart` |
| **Track 4A** | Parallel (Wave 4) | Subagent (`palette-preview`) | `workspace: "share"` | `palette_command_registry.dart`, `palette_models.dart`, `fterm_command_palette_overlay.dart`, `palette_fuzzy_and_commands_test.dart`, `command_palette_widget_test.dart`, `descriptor_parity_test.dart` | `flutter test test/palette_fuzzy_and_commands_test.dart test/command_palette_widget_test.dart test/descriptor_parity_test.dart` |
| **Track 4B** | Parallel (Wave 4) | Subagent (`automation-api`) | `workspace: "share"` | `automation_router.dart`, `automation_api.openapi.yaml`, `automation_integration_test.dart` | `flutter test test/automation_integration_test.dart` |

### Interface & Schema Specifications

```dart
// packages/termui/lib/ui/terminal_palette.dart (pure Dart >=3.11.0)
abstract final class TerminalContrast {
  /// Returns OKLab coordinates `(l, a, b)` for [color] in sRGB.
  static ({double l, double a, double b}) srgbToOklab(Color color) {
    final (l, a, b) = _srgbToOklab(color);
    return (l: l, a: a, b: b);
  }

  /// Classifies [background] using the WCAG 2.1 white/black crossover (~0.179 L).
  static TerminalBrightness inferBrightness(Color background) =>
      contrastRatio(Colors.white, background) >=
              contrastRatio(Colors.black, background)
          ? TerminalBrightness.dark
          : TerminalBrightness.light;
}

// apps/termui_cast/client_core/lib/src/terminal_theme_settings.dart
/// Resolves a persisted theme [id] into a [TerminalColorTheme], or `null`.
typedef TerminalThemeLookup = TerminalColorTheme? Function(String id);
```

#### Compiled Catalog Schema (`curated_themes.json` & user `v1` bundles)

```json
{
  "schemaVersion": 1,
  "upstreamCommit": "fc1d21af4bdc...",
  "themes": [
    {
      "id": "iterm2:tokyonight_storm",
      "name": "TokyoNight Storm",
      "pairedThemeId": "iterm2:tokyonight_day",
      "visualGroup": "cool_blue",
      "oklab": [0.2819, 0.0029, -0.0354, 0.1564, 0.0283],
      "license": "Apache-2.0",
      "source": "https://github.com/folke/tokyonight.nvim",
      "theme": {
        "id": "iterm2:tokyonight_storm",
        "name": "TokyoNight Storm",
        "brightness": "dark",
        "foreground": "#C0CAF5",
        "background": "#24283B",
        "cursorColor": "#C0CAF5",
        "cursorTextColor": "#1D202F",
        "selectionBackground": "#364A82",
        "selectionForeground": "#C0CAF5",
        "ansi": ["#1D202F", "#F7768E", "...16 hex strings..."]
      }
    }
  ]
}
```

#### Automation API Response Schemas (`GET /v1/themes` & `GET /v1/themes/<id>`)

```json
// GET /v1/themes (200 OK)
{
  "theme": "iterm2:tokyonight_storm",
  "appearanceMode": "system",
  "darkThemeId": "iterm2:tokyonight_storm",
  "lightThemeId": "iterm2:tokyonight_day",
  "themes": [
    {
      "id": "iterm2:tokyonight_storm",
      "name": "TokyoNight Storm",
      "brightness": "dark",
      "source": "bundled",
      "pairedThemeId": "iterm2:tokyonight_day",
      "visualGroup": "cool_blue"
    }
  ]
}

// GET /v1/themes/iterm2%3Atokyonight_storm (200 OK)
{
  "id": "iterm2:tokyonight_storm",
  "name": "TokyoNight Storm",
  "brightness": "dark",
  "source": "bundled",
  "pairedThemeId": "iterm2:tokyonight_day",
  "visualGroup": "cool_blue",
  "license": "Apache-2.0",
  "sourceUrl": "https://github.com/folke/tokyonight.nvim",
  "colors": {
    "foreground": "#C0CAF5",
    "background": "#24283B",
    "cursorColor": "#C0CAF5",
    "cursorTextColor": "#1D202F",
    "selectionBackground": "#364A82",
    "selectionForeground": "#C0CAF5",
    "ansi": ["#1D202F", "#F7768E", "...16 hex strings..."]
  }
}
```

Note: `selectionForeground` is optional (`null` or omitted on themes like `termui_dark`, giving 21 or 22 hex colors).

#### Cartesian OKLab Visual Grouping & Similarity Formula

- Store 5 Cartesian floats `(bgL, bgA, bgB, accentA, accentB)`: background OKLab from `theme.background`, and `(accentA, accentB)` from the highest-chroma ANSI `1..6` slot (preventing opposite-hue cancellation).
- Classify `highContrast` when `contrastRatio(fg, bg) >= 12.0` and minimum ANSI `1..6` contrast `>= 7.0` (matching WCAG AAA and keeping `termui_dark` in `neutral`). Otherwise classify `neutral` when `sqrt(bgA^2 + bgB^2) < 0.025`.
- Classify chromatic backgrounds by OKLab hue angle `atan2(bgB, bgA)` in `[0, 360)`: `warmEarth` `[0°, 120°)` / `[345°, 360°)`, `greenTeal` `[120°, 215°)`, `coolBlue` `[215°, 290°)`, and `purpleViolet` `[290°, 345°)`.
- Rank similarity via `double oklabDistanceSquared(ThemeOklabSignature a, ThemeOklabSignature b)`: `2.5 * deltaBgL^2 + 2.0 * (deltaBgA^2 + deltaBgB^2) + 0.5 * (deltaAccentA^2 + deltaAccentB^2)`. Accepting any target `ThemeOklabSignature` supports both "Similar to active" sorting and future wallpaper matching.

______________________________________________________________________

## Migration & Execution Phases

### Wave 1: Core Contracts, Shared Models/Parser, Sync Tool & Curated Assets [Sequential]

Land pure-Dart OKLab/JSON helpers, `client_core` lookup injection, shared `fterm` theme models/parser/store stubs, the offline sync CLI tool, curated assets, and `LicenseRegistry` wiring.

- [ ] [MODIFY] [terminal_palette.dart](../../packages/termui/lib/ui/terminal_palette.dart) & [terminal_palette_test.dart](../../packages/termui/test/ui/terminal_palette_test.dart)
  - Expose `TerminalContrast.srgbToLinear(double)`, `TerminalContrast.linearToSrgbByte(double)`, `TerminalContrast.srgbToOklab(Color)` (destructuring positional `_srgbToOklab` into a named record), `TerminalContrast.inferBrightness(Color)`, and `TerminalColorTheme.copyWith(...)`.
- [ ] [MODIFY] [terminal_theme_settings.dart](../../apps/termui_cast/client_core/lib/src/terminal_theme_settings.dart) & [terminal_theme_compositor_test.dart](../../apps/termui_cast/client_core/test/terminal_theme_compositor_test.dart)
  - Add `typedef TerminalThemeLookup` and optional `{TerminalThemeLookup? themeLookup}` to `resolveActiveTheme`, defaulting to `TerminalColorTheme.byId`.
- [ ] [NEW] [theme_catalog_models.dart](../../apps/fterm/lib/src/themes/theme_catalog_models.dart), [theme_bundle_dto.dart](../../apps/fterm/lib/src/themes/theme_bundle_dto.dart), [ghostty_theme_parser.dart](../../apps/fterm/lib/src/themes/ghostty_theme_parser.dart), & [theme_user_store.dart](../../apps/fterm/lib/src/themes/theme_user_store.dart) (+ compiling placeholder `_io.dart`, `_web.dart`, `_stub.dart`)
  - Define `FtermThemeSource`, `ThemeVisualGroup`, `ThemeSortMode`, `ThemeOklabSignature`, `ThemeCatalogEntry`, `legacyThemeIdAliases`, `oklabDistanceSquared(ThemeOklabSignature a, ThemeOklabSignature b)`, `encodeTerminalColorThemeJson`, `tryDecodeTerminalColorThemeJson`, `encodeThemeBundleJson`, and `parseThemeBundleJson` (using checked `json_serializable` DTOs with optional `selectionForeground` and strict 16-color `ansi` validation). Enforce `entry.id == entry.theme.id` and `entry.name == entry.theme.name`, rebuilding the inner `TerminalColorTheme` when enforcing `user:<slug>` IDs (rewriting sibling `pairedThemeId` to `user:<slug>` or dropping unresolvable pairs).
  - Implement `GhosttyThemeParser` (`parse` and `format(TerminalColorTheme)`), supporting optional `#` prefix, `#` comments, and Ghostty fallback keywords `cell-foreground`/`cell-background` for omitted cursor/selection keys.
  - Define `ThemeUserStore`, `NoopThemeUserStore`, `ThemeDirectoryChange`, `ThemeStoreQuotaException`, and conditional factory import so Wave 2 tracks compile independently.
- [ ] [MODIFY] [pubspec.yaml](../../apps/fterm/pubspec.yaml), [font_loader.dart](../../apps/fterm/lib/src/font_loader.dart), & [about_repository.dart](../../apps/fterm/lib/src/about/about_repository.dart)
  - Declare `json_annotation` in `dependencies` and `args`, `build_runner`, `checked_yaml`, `json_serializable`, `xml`, and `yaml` under `dev_dependencies`, and run `flutter pub get` at workspace root (`pubspec.lock` is gitignored). Add `assets/themes/curated_themes.json` and `assets/themes/LICENSE-iterm2-themes.txt` to `flutter.assets`. Register `'iTerm2-Color-Schemes'` in `ensureFtermLicensesRegistered()`, insert `'iTerm2-Color-Schemes': 5` in `AboutRepository._priorityRanks`, and shift `'termui'`..`'termui_caster_cli'` to `6..14`.
- [ ] [NEW] [curated_iterm2_themes.yaml](../../apps/fterm/tool/curated_iterm2_themes.yaml), [curated_iterm2_themes.schema.json](../../apps/fterm/tool/curated_iterm2_themes.schema.json), [sync_manifest_models.dart](../../apps/fterm/tool/sync_manifest_models.dart), [sync_iterm2_themes.dart](../../apps/fterm/tool/sync_iterm2_themes.dart), `apps/fterm/assets/themes/*`, & [sync_iterm2_themes_test.dart](../../apps/fterm/test/sync_iterm2_themes_test.dart)
  - Build `--mode curated`: check `licenses.yml` via `package:checked_yaml` (handling `MIT OR Apache-2.0`), check opposite-brightness `pairedWith`, enforce `_plus` slugs, and emit pretty-printed, sorted-key `curated_themes.json` + `LICENSE-iterm2-themes.txt`. Build `--mode user` for `ghostty` and XML `.itermcolors` (P3-to-sRGB via `package:xml`).
  - Run sync against a pinned `iTerm2-Color-Schemes` commit (~60 to 80 themes) and tune the `0.025` OKLab chroma cutoff. Test idempotency, license rejection, slug collisions, and `GhosttyThemeParser` in `sync_iterm2_themes_test.dart`.

**Wave 1 Verification**: `flutter pub get && (cd packages/termui && dart analyze --fatal-infos && dart test test/ui/terminal_palette_test.dart) && (cd apps/termui_cast/client_core && dart analyze --fatal-infos && dart test test/terminal_theme_compositor_test.dart) && (cd apps/fterm && dart format --output=none --set-exit-if-changed . && flutter analyze --no-pub && flutter test test/sync_iterm2_themes_test.dart test/about_overlay_test.dart)`

______________________________________________________________________

### Wave 2: Runtime Catalog, User Store & Chrome Contrast [Parallel]

Implement the lazy catalog controller and startup caching, platform user theme stores, and overlay/chrome WCAG clamping across three file-disjoint parallel tracks.

#### Track 2A: `ThemeCatalogController`, Cached Snapshots & Workspace Sync

- **Depends on**: Wave 1
- **Owns**: `apps/fterm/lib/src/themes/theme_catalog_controller.dart`, `apps/fterm/lib/src/settings_storage.dart`, `apps/fterm/lib/src/workspace/fterm_workspace_controller.dart`, `apps/fterm/lib/src/workspace/fterm_pane_controller.dart`, `apps/fterm/lib/src/fterm_app.dart`, `apps/fterm/test/theme_catalog_controller_test.dart`, `apps/fterm/test/desktop_launch_and_storage_test.dart`, `apps/fterm/test/automation_integration_test.dart` (`L200` alias assertion only)
- **Must Not Touch**: `theme_user_store_kv.dart`, `theme_user_store_io.dart`, `theme_user_store_web.dart`, `theme_user_store_stub.dart`, `fterm_overlays.dart`, `fterm_shell_scaffold.dart`, `apps/fterm/lib/src/ui/settings/**`, `apps/fterm/lib/src/ui/palette/**`, `apps/fterm/lib/src/automation/**`, `packages/**`

- [ ] [NEW] [theme_catalog_controller.dart](../../apps/fterm/lib/src/themes/theme_catalog_controller.dart)
  - Implement `ThemeCatalogController extends ChangeNotifier` bundling the 6 core built-ins plus lazily loaded curated and `user:*` entries. Provide `O(1)` ID and lowercase-name maps (`built-in` > `curated` > `user`), `reloadUserThemes()`, `importThemeBytes(String filename, Uint8List bytes)`, `deleteUserTheme(String id)`, and `dispose()`.
  - Deduplicate concurrent `ensureLoaded()` calls via one in-flight `Future<void>? _loadFuture` (clearing on failure and guarding `_disposed` after every `await`).
- [ ] [MODIFY] [settings_storage.dart](../../apps/fterm/lib/src/settings_storage.dart)
  - Add optional `cachedDarkTheme`, `cachedLightTheme` (base un-overridden `TerminalColorTheme` JSON), and `themeSortMode` to `FtermPreferences`. Clear cached slots on `resetSettingsToDefaults()` or switching to a core built-in.
- [ ] [MODIFY] [fterm_pane_controller.dart](../../apps/fterm/lib/src/workspace/fterm_pane_controller.dart), [fterm_workspace_controller.dart](../../apps/fterm/lib/src/workspace/fterm_workspace_controller.dart), & [fterm_app.dart](../../apps/fterm/lib/src/fterm_app.dart)
  - Add `bool notifyHostColorScheme = true` to `FtermPaneController.setColorResolver` (`L628-633`).
  - Expose public `themeCatalog`, `platformBrightness`, `isPersistedThemeMissing(String id)` (`false` while `!isLoaded` or degraded; canonicalizes aliases first), `setThemeSortMode(ThemeSortMode)`, `selectThemeForSlot(...)`, and optional `themeUserStore` / `themeCatalogLoader` constructor seams on `FtermWorkspaceController` and `FtermApp`.
  - Wire `_resolveThemeById`: canonicalize aliases, check built-ins, loaded catalog, and cached snapshots requiring `cached.id == canonicalId` (only while `!themeCatalog.isLoaded` or degraded). Fall back synchronously to `TerminalColorTheme.byId` for `catppuccin_mocha`/`gruvbox_dark`. In the constructor body and `_applyCurrentSettingsToRuntime`, schedule background `ensureLoaded()` whenever any persisted slot is an uncached non-core-built-in ID or starts with `user:` (post-Frame-1 refresh).
  - Subscribe `FtermWorkspaceController` to `themeCatalog.addListener(...)` (detached in `dispose()`) to reconcile both cached slots and refresh `_colorResolver` on live reloads or deletes. Sync both cached snapshots in constructor (`L548-551`), `updateWorkspaceSettings` (`L3586-3594`, persisting `_preferences`), `updatePreferences`, `_applyCurrentSettingsToRuntime` (`L4763-4795`), and `setPlatformBrightness` (`L4798-4803`).
  - Implement `previewTheme(TerminalColorTheme)` and `_rollbackCommandPalettePreview()` so both update `_colorResolver`, `_panes` (`notifyHostColorScheme: false`), `_editorPanes` (`setTheme`), and `_notifyChromeChanged()`. Apply `customOverrides` during preview and guard rollback behind `_hasThemePreview`.
- [ ] [NEW] [theme_catalog_controller_test.dart](../../apps/fterm/test/theme_catalog_controller_test.dart) & [MODIFY] [desktop_launch_and_storage_test.dart](../../apps/fterm/test/desktop_launch_and_storage_test.dart) & [automation_integration_test.dart](../../apps/fterm/test/automation_integration_test.dart)
  - Test cached cold start (0 asset loads for `iterm2:*`), post-Frame-1 refresh for active `user:*` and uncached `iterm2:*` IDs, `cached.id == canonicalId` guard, and `ensureLoaded()` deduplication. Also test deleted-user-theme fallback, legacy alias migration (`desktop_launch_and_storage_test.dart:780-807`, `automation_integration_test.dart:200`), reload/reset sync, `previewTheme` + rollback DEC `2031` suppression, and missing-ID preservation.

**Track 2A Verification**: `cd apps/fterm && dart format --output=none --set-exit-if-changed lib/src/themes/theme_catalog_controller.dart lib/src/settings_storage.dart lib/src/workspace/fterm_workspace_controller.dart lib/src/workspace/fterm_pane_controller.dart lib/src/fterm_app.dart test/theme_catalog_controller_test.dart test/desktop_launch_and_storage_test.dart test/automation_integration_test.dart && flutter analyze --no-pub && flutter test test/theme_catalog_controller_test.dart test/desktop_launch_and_storage_test.dart test/automation_integration_test.dart`

#### Track 2B: Platform `ThemeUserStore` Implementations (`kv`, `io`, `web`, `stub`)

- **Depends on**: Wave 1
- **Owns**: `apps/fterm/lib/src/themes/theme_user_store_kv.dart`, `apps/fterm/lib/src/themes/theme_user_store_io.dart`, `apps/fterm/lib/src/themes/theme_user_store_web.dart`, `apps/fterm/lib/src/themes/theme_user_store_stub.dart`, `apps/fterm/test/theme_user_store_test.dart`
- **Must Not Touch**: `theme_catalog_controller.dart`, `settings_storage.dart`, `apps/fterm/lib/src/workspace/**`, `apps/fterm/lib/src/ui/**`, `packages/**`

- [ ] [NEW] [theme_user_store_kv.dart](../../apps/fterm/lib/src/themes/theme_user_store_kv.dart)
  - Implement pure-Dart `KeyValueThemeUserStore` (injectable `read`/`write` seams) persisting `fterm.user_themes.v1` with a `256 KiB` UTF-8 cap (`maxWebUserThemesBytes`). Translate quota errors to `ThemeStoreQuotaException` and support `deleteUserTheme(String id)` for Dart VM testing.
- [ ] [MODIFY] [theme_user_store_io.dart](../../apps/fterm/lib/src/themes/theme_user_store_io.dart)
  - Scan `~/.config/fterm/themes/` (macOS/Linux) or `%APPDATA%\fterm\themes\` (Windows, fallback `%USERPROFILE%\AppData\Roaming\fterm\themes\`), returning `NoopThemeUserStore` under `FLUTTER_TEST` unless overridden.
  - Accept extensionless, `.ghostty`, `.theme`, `.conf`, and `.json` files in sorted order; ignore dotfiles, directories, and symlinked directories/targets (matching `shader_profile_store_io.dart:283-295, 318-347`). Check `stat.size` before buffering to cap loose files (`16 KiB`, max `256`) and JSON bundles (`2 MiB`, max `2,000` entries). Enforce `user:<slug>` IDs (rebuilding inner `theme.id`; first sorted file wins on duplicate slugs).
  - Support `importThemeBytes(String filename, Uint8List bytes)` with strict filename sanitization (rejecting `.`, `..`, `/`, `\`). `deleteUserTheme(String id)` deletes loose files and sets `canDelete = false` on multi-theme desktop `.json` bundles. Start `Directory.watch` lazily (`150 ms` debounce, injectable `watchDirectory` seam) with clean `dispose()`.
- [ ] [MODIFY] [theme_user_store_web.dart](../../apps/fterm/lib/src/themes/theme_user_store_web.dart) & [theme_user_store_stub.dart](../../apps/fterm/lib/src/themes/theme_user_store_stub.dart)
  - Wrap `KeyValueThemeUserStore` over `window.localStorage`, catching both `QuotaExceededError` (rethrowing `ThemeStoreQuotaException`) and browser privacy-mode `SecurityError`.
- [ ] [NEW] [theme_user_store_test.dart](../../apps/fterm/test/theme_user_store_test.dart)
  - Test `user:` prefix enforcement (outer and inner `theme.id`), symlink/dotfile rejection, size/count caps, and `fake_async` watcher debounce + disposal. Also test `KeyValueThemeUserStore` `256 KiB` quota errors and `deleteUserTheme` recovery on Dart VM.

**Track 2B Verification**: `cd apps/fterm && dart format --output=none --set-exit-if-changed lib/src/themes/theme_user_store_*.dart test/theme_user_store_test.dart && flutter analyze --no-pub && flutter test test/theme_user_store_test.dart`

#### Track 2C: Overlay & Chrome Contrast Guardrails

- **Depends on**: Wave 1
- **Owns**: `apps/fterm/lib/src/ui/fterm_overlays.dart`, `apps/fterm/lib/src/ui/fterm_shell_scaffold.dart`, `apps/fterm/test/theme_chrome_contrast_test.dart`
- **Must Not Touch**: `apps/fterm/lib/src/themes/**`, `apps/fterm/lib/src/workspace/**`, `apps/fterm/lib/src/settings_storage.dart`, `apps/fterm/lib/src/ui/settings/**`, `apps/fterm/lib/src/ui/palette/**`, `packages/**`

- [ ] [MODIFY] [fterm_overlays.dart](../../apps/fterm/lib/src/ui/fterm_overlays.dart)
  - Update `FtermOverlayPalette.fromTerminalTheme` (`L314-333`) to clamp `foreground`, `accent`, `danger`, and `warning` to `>= 4.5:1` against both `surface` and `surfaceAlt`.
  - Compute opaque `muted` as `Color.lerp(surfaceAlt, clampedFg, 0.65)!` and clamp to `>= 3.0:1` against both `surface` and `surfaceAlt` (never alpha-only `fg.withValues(alpha: 0.65)`).
- [ ] [MODIFY] [fterm_shell_scaffold.dart](../../apps/fterm/lib/src/ui/fterm_shell_scaffold.dart)
  - Clamp non-text icons, status dots, and borders (`L1533`, `L1555`, `L1567-1569`, `L2372`, `L2431-2468`, `L2528-2540`, `L2710`, `L3676-3677`) to WCAG 1.4.11 `>= 3.0:1` (keeping `termui_light` intact). Clamp search highlight fills (`L1225-1226`) to `>= 3.0:1` against `theme.background`.
  - Apply `TerminalContrast.enforceMinimumContrast(..., minRatio: 4.5)` or `settingsContrastingOnColor` on solid badge text-over-fill (`L1766-1776`, `L1882-1892`, `L2413-2423`, `L2493-2504`) and dirty-editor text over `#641` tinted tabs (`_resolveTintedTabVisualColors` at `L1666-1674`). Alpha-blend the `0.18`-alpha `NEW` pill (`L2299-2352`) over `_chromeBackground(theme)` before clamping `accent` text to `>= 4.5:1`.
- [ ] [NEW] [theme_chrome_contrast_test.dart](../../apps/fterm/test/theme_chrome_contrast_test.dart)
  - Sweep 100% of `curated_themes.json` and core built-ins asserting `>= 4.5:1` (`foreground`, `accent`, `danger`, `warning`) and opaque `>= 3.0:1` (`muted`) against `surface` and `surfaceAlt`. Add a mutation-resistant alpha test on `muted`.

**Track 2C Verification**: `cd apps/fterm && dart format --output=none --set-exit-if-changed lib/src/ui/fterm_overlays.dart lib/src/ui/fterm_shell_scaffold.dart test/theme_chrome_contrast_test.dart && flutter analyze --no-pub && flutter test test/theme_chrome_contrast_test.dart test/fterm_shell_widget_test.dart`

**Wave 2 Verifier & Barrier Gate**:
- Peer `verifier` audits Tracks 2A, 2B, and 2C for zero file overlap, clean Web conditional imports, preference sync sites, and cognitive complexity `<= 15`.
- Wave barrier command: `cd apps/fterm && flutter analyze --no-pub && flutter test test/theme_catalog_controller_test.dart test/theme_user_store_test.dart test/theme_chrome_contrast_test.dart test/desktop_launch_and_storage_test.dart test/fterm_shell_widget_test.dart test/automation_integration_test.dart && flutter build web --wasm --no-web-resources-cdn`

______________________________________________________________________

### Wave 3: Settings Theme Picker, ANSI Preview & Light/Dark Pairing [Sequential]

Replace the flat Settings theme dropdown with a standalone picker, ANSI specimen preview, independent `system`-mode dark/light slots, and one-click family pairing.

- [ ] [NEW] [settings_theme_picker.dart](../../apps/fterm/lib/src/ui/settings/settings_theme_picker.dart)
  - Implement `SettingsThemeSpecimenPreview` using resolved ANSI `0..15`, fg/bg, selection, and cursor colors (mirroring `termui_dark`'s reverse-video cursor check at `fterm_pane_controller.dart:1154-1157`, zero hardcoded `CharmColors`).
  - Implement standalone `SettingsThemePicker` reusing `settings_primitives.dart`: memoized filter/sort (`Visual`, `Similar`, `A-Z`), search bar, polarity pills, and source pills. Each row shows 6-dot swatches, plus delete on `canDelete` user rows or `Open Themes Folder` for desktop bundles, with `Import Theme...` (`XFile.readAsBytes()`) and a missing-theme notice.
- [ ] [MODIFY] [settings_sections.dart](../../apps/fterm/lib/src/ui/settings/settings_sections.dart) & [settings_descriptors.dart](../../apps/fterm/lib/src/commands/settings_descriptors.dart)
  - Wire `SettingsThemeSpecimenPreview`, `Appearance Mode`, `Dark Theme` / `Light Theme` slot rows in `system` mode, and `SettingsThemePicker` inside `SettingsThemesSection`. Read `workspace.platformBrightness` for the active badge and show a one-click `Pair with <Counterpart>` chip.
  - Replace `_themePresetKeywords` in `settings_descriptors.dart` with concise static keywords (`theme color scheme palette dark light appearance`).
- [ ] [MODIFY] [settings_overhaul_test.dart](../../apps/fterm/test/settings_overhaul_test.dart)
  - Drive real widget callbacks inside `820x620` and `520x480` viewports. Cover ANSI preview, `system` dark/light slots, pairing chip, unlinked dark-only fallback, OKLab groups, and custom theme import/delete.

**Wave 3 Verification**: `cd apps/fterm && dart format --output=none --set-exit-if-changed . && flutter analyze --no-pub && flutter test test/settings_overhaul_test.dart test/settings_descriptors_test.dart`

______________________________________________________________________

### Wave 4: Command Palette Live Preview & Automation API [Parallel]

Deliver rollback-safe theme preview in the Command Palette and RESTful `/v1/themes` automation endpoints in parallel across disjoint files.

#### Track 4A: Inline Theme Picker & Live Preview in Command Palette

- **Depends on**: Wave 3
- **Owns**: `apps/fterm/lib/src/ui/palette/palette_models.dart`, `apps/fterm/lib/src/ui/palette/palette_command_registry.dart`, `apps/fterm/lib/src/ui/palette/fterm_command_palette_overlay.dart`, `apps/fterm/test/palette_fuzzy_and_commands_test.dart`, `apps/fterm/test/command_palette_widget_test.dart`, `apps/fterm/test/descriptor_parity_test.dart`
- **Must Not Touch**: `apps/fterm/lib/src/automation/**`, `apps/fterm/docs/**`, `apps/fterm/lib/src/workspace/**`, `apps/fterm/lib/src/ui/settings/**`

- [ ] [MODIFY] [palette_models.dart](../../apps/fterm/lib/src/ui/palette/palette_models.dart) & [palette_command_registry.dart](../../apps/fterm/lib/src/ui/palette/palette_command_registry.dart)
  - Add `bool keepOpen = false` on `PaletteItem` and preserve `keepOpen` inside `PaletteItem.copyWith` (so `queryPaletteCommands` keeps it). Keep the 6 core built-ins (`theme.preset.<id>`) plus `theme.choose` (`Theme: Choose Color Theme...`, `keepOpen: true`).
  - Handle commit semantics cleanly: matching `workspace.platformBrightness` in `system` mode keeps `system` and updates that slot. Opposite polarity switches `appearanceMode` to `.dark` or `.light` so the selection takes visible effect immediately.
- [ ] [MODIFY] [fterm_command_palette_overlay.dart](../../apps/fterm/lib/src/ui/palette/fterm_command_palette_overlay.dart)
  - Support inline theme-picker sub-mode triggered by `theme.choose` inside overlay state (no `workspace/**` edits) without dismissing (`L622-624`) or rolling back (`L614`). Await/listen to `themeCatalog.ensureLoaded()` and preview via `workspace.previewTheme(entry.theme)`. Exit and roll back on `Esc` or prefix switch (`>`, `:`, `%`), and call `commitCommandPalettePreview()` before persisting on `Enter`.
- [ ] [MODIFY] [palette_fuzzy_and_commands_test.dart](../../apps/fterm/test/palette_fuzzy_and_commands_test.dart), [command_palette_widget_test.dart](../../apps/fterm/test/command_palette_widget_test.dart), & [descriptor_parity_test.dart](../../apps/fterm/test/descriptor_parity_test.dart)
  - Test `keepOpen` inline theme picker, zero DEC `2031` emissions, and zero storage writes during preview and `Esc` rollback. Also test `Enter` commit + cache update, `descriptor_parity_test.dart:406` (`theme.choose`), and legacy MRU resilience.

**Track 4A Verification**: `cd apps/fterm && dart format --output=none --set-exit-if-changed lib/src/ui/palette/palette_models.dart lib/src/ui/palette/palette_command_registry.dart lib/src/ui/palette/fterm_command_palette_overlay.dart test/palette_fuzzy_and_commands_test.dart test/command_palette_widget_test.dart test/descriptor_parity_test.dart && flutter analyze --no-pub && flutter test test/palette_fuzzy_and_commands_test.dart test/command_palette_widget_test.dart test/descriptor_parity_test.dart`

#### Track 4B: Automation API (`/v1/themes`, `/v1/themes/<id>`, `POST /v1/ui`)

- **Depends on**: Wave 3
- **Owns**: `apps/fterm/lib/src/automation/automation_router.dart`, `apps/fterm/docs/automation_api.openapi.yaml`, `apps/fterm/test/automation_integration_test.dart`
- **Must Not Touch**: `apps/fterm/lib/src/ui/palette/**`, `apps/fterm/lib/src/workspace/**`, `apps/fterm/lib/src/ui/settings/**`

- [ ] [MODIFY] [automation_router.dart](../../apps/fterm/lib/src/automation/automation_router.dart)
  - Add `GET /v1/themes` (loading catalog, returning active IDs plus summaries) and parameterized `GET /v1/themes/<theme_id>`. Catch `ArgumentError` and `FormatException` on `Uri.decodeComponent` (`400`), reject `/v1/themes/a/b` (`404`), and return `405` on non-GET methods. Resolve aliases and return 21 or 22 hex colors plus license metadata, or `404`.
  - Update `GET /v1/ui` to add `darkThemeId`/`lightThemeId` while keeping `availableThemes` (active + core built-ins, deprecated).
  - Update `POST /v1/ui` to await `themeCatalog.ensureLoaded()`, resolve aliases and lowercase names (`built-in` > `curated` > `user`), and reject combining `theme` with `darkThemeId` or `lightThemeId` (`400`). Allow any valid theme ID in `darkThemeId`/`lightThemeId`. Omit `appearanceMode` with `theme` to force polarity, or pass explicit `appearanceMode` to win while `theme` updates its polarity slot.
- [ ] [MODIFY] [automation_api.openapi.yaml](../../apps/fterm/docs/automation_api.openapi.yaml) & [automation_integration_test.dart](../../apps/fterm/test/automation_integration_test.dart)
  - Document `/v1/themes`, `/v1/themes/{themeId}`, optional `selectionForeground`, deprecated `availableThemes`, and new `POST /v1/ui` fields. Test URL-encoded IDs, `%FF` -> `400` over HTTP, `%ZZ` -> `400` directly against `AutomationRouter.handleRequest`, `POST /v1/themes/x` -> `405`, unknown ID -> `404`, legacy aliases, and multi-field precedence.

**Track 4B Verification**: `cd apps/fterm && dart format --output=none --set-exit-if-changed lib/src/automation/automation_router.dart test/automation_integration_test.dart && flutter analyze --no-pub && flutter test test/automation_integration_test.dart`

**Wave 4 Verifier & Cross-Package Gate**:
- Peer `verifier` audits Tracks 4A and 4B for zero file overlap, clean OpenAPI parity, and `AGENTS.md` §3 Rule 5 commit-message compliance.
- Wave barrier command: `dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos && (cd apps/fterm && flutter test && flutter build web --wasm --no-web-resources-cdn)`

______________________________________________________________________

## Verification Plan

### Automated Regression & Integration Tests

- Pure-Dart core & client tests: `(cd packages/termui && dart test) && (cd apps/termui_cast/client_core && dart test)`
- `fterm` targeted theme, UI, palette & automation suites: `cd apps/fterm && flutter test test/sync_iterm2_themes_test.dart test/about_overlay_test.dart test/theme_catalog_controller_test.dart test/theme_user_store_test.dart test/theme_chrome_contrast_test.dart test/desktop_launch_and_storage_test.dart test/fterm_shell_widget_test.dart test/settings_overhaul_test.dart test/descriptor_parity_test.dart test/palette_fuzzy_and_commands_test.dart test/command_palette_widget_test.dart test/automation_integration_test.dart`
- Full `fterm` regression suite: `cd apps/fterm && flutter test`
- Web WASM & asset gzip check: `cd apps/fterm && flutter build web --wasm --no-web-resources-cdn` (check that `utils/package_fterm_web.sh` produces `curated_themes.json.gz`)
- Workspace format, dynamic-ban & analysis gate: `dart format --output=none --set-exit-if-changed . && ! git grep -n -E '<dynamic>|,[[:space:]]*dynamic>|(^|[^[:alnum:]_])as[[:space:]]+dynamic([^[:alnum:]_]|$)' -- ':(glob)packages/**/*.dart' ':(glob)apps/**/*.dart' ':(exclude)apps/fterm/**/*.g.dart' && dart analyze --fatal-infos` (matching `.github/workflows/format_analyze.yml:47-55`)

### Edge Cases & Failure Scenarios

1. Cold start with cached `iterm2:*` snapshots performs `0` `rootBundle` loads and renders Frame 1 with zero flash. When an active slot starts with `user:` (or is uncached), Frame 1 stays synchronous and a deferred post-Frame-1 load refreshes external edits and arms `Directory.watch`.
2. Upgrading a saved `settings.json` with `darkThemeId: 'catppuccin_mocha'` (no cache yet) renders `catppuccin_mocha` on Frame 1. It then migrates asynchronously to `iterm2:catppuccin_mocha` and caches the snapshot for the next start.
3. Deleting an active `user:*` theme (or saving an unknown ID) falls back to `termui_dark`/`termui_light` once loaded without resurrecting cached data. The saved ID stays intact and Settings shows a notice.
4. Dropping a corrupt `ghostty` file, symlink, dotfile, `> 16 KiB` file, or `> 2 MiB` bundle into `~/.config/fterm/themes/` skips it safely. Valid themes stay loaded with a non-fatal warning.
5. Web import exceeding `256 KiB` or hitting `QuotaExceededError` throws `ThemeStoreQuotaException` and leaves existing themes intact. Privacy-mode `SecurityError` degrades safely; import succeeds after deleting a user theme.
6. Arrowing through themes in live preview updates panes and overlays with `0` `SettingsStorage` writes and `0` DEC `2031` host emissions. Pressing `Esc` or switching palette prefix restores `_colorResolver`, `_panes`, `_editorPanes`, and chrome with `0` DEC `2031` emissions.
7. Sweeping 100% of `curated_themes.json` through `FtermOverlayPalette.fromTerminalTheme` passes `>= 4.5:1` (`foreground`, `accent`, `danger`, `warning`) and opaque `>= 3.0:1` (`muted`) over `surface` and `surfaceAlt`. `termui_light` `3.0:1` status dots stay intact.
8. `GET /v1/themes/%FF` returns `400` over HTTP, `handleRequest('/v1/themes/%ZZ')` returns `400`, `POST /v1/themes/iterm2:tokyonight_storm` returns `405`, and `GET /v1/themes/a/b` returns `404`. `POST /v1/ui` rejects combining `theme` with `darkThemeId`/`lightThemeId` (`400`) while honoring `{"appearanceMode": "system", "theme": "..."}`.
9. `reloadSettingsFromStorage()` and `resetSettingsToDefaults()` synchronize `cachedDarkTheme`, `cachedLightTheme`, and `themeSortMode` and clear stale caches cleanly.
10. `SettingsThemesSection` renders inside both `820x620` and `520x480` viewports with zero overflow and mirrors `termui_dark`'s reverse-video cursor inside `SettingsThemeSpecimenPreview`.

### Performance & Complexity Audit

- Cold-start budget: `0 ms` catalog load and `0` `rootBundle` reads when active dark/light themes are built-ins or cached in `FtermPreferences`.
- Lazy catalog & bundle size budget: pretty-printed, sorted-key `curated_themes.json` stays `<= 100 KiB` raw (`<= 16 KiB` gzipped; currently ~80.0 KiB raw / ~10.8 KiB gzipped) and parses in `< 3 ms`. Lookups run in `O(1)`, and `SettingsThemePicker` memoizes filtered rows.
- Cognitive complexity & coverage: every new and modified production function scores `<= 15`, with `>= 90%` LCOV diff coverage (`dart test --coverage=coverage` / `flutter test --coverage`, deleting `coverage/` before commit).
- Resource lifecycle: `FtermWorkspaceController.dispose()` detaches its `themeCatalog` listener, cancels `Directory.watch` subscriptions, and disposes `ThemeCatalogController` and owned `ThemeUserStore` with zero leaks.

## Rollback & Disaster Recovery Plan

1. **Rollback triggers**: cold-start theme flash, unreadable Settings/overlay chrome on any bundled theme, Web `localStorage` quota corruption, or unexpected breakage in `v1` Automation API clients.
2. **Automatic runtime degradation**: corrupt or missing `curated_themes.json` or `fterm.user_themes.v1` degrades cleanly to the 6 core built-in themes without blocking startup. Invalid cached snapshots are ignored by `tryDecodeTerminalColorThemeJson` and fall back to catalog lookup or built-ins.
3. **Scoped wave revert**: Waves 4 and 3 revert independently without reverting Wave 1 or 2 contracts. Persisted `settings.json` files stay backward-compatible because `darkThemeId`, `lightThemeId`, and `appearanceMode` keep their existing keys.

## Future Work

- **Match Wallpaper (theme recommendation and generation)**: Downsample the decoded wallpaper `ui.Image` from `TerminalShaderController` (for example 32x32 RGBA) into a `ThemeOklabSignature`. Pass that signature directly into `oklabDistanceSquared(ThemeOklabSignature a, ThemeOklabSignature b)` to rank matching catalog themes inside `SettingsThemesSection` (where wallpaper controls already live). As a second step, a wallpaper palette generator can synthesize a `TerminalColorTheme` with `TerminalContrast.enforceMinimumContrast` and save it through `ThemeUserStore.importThemeBytes` using `GhosttyThemeParser.format`.
- **In-app palette editor and export**: Expose a visual slot editor on top of `CustomPaletteOverrides` and save or export custom themes via `GhosttyThemeParser.format`.
