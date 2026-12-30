## 0.15.0

> Note: This release has breaking changes.

 - **PERF**(ci): bundle fterm Flutter tests, speed up settleCastApp, and narrow macOS paths (#783).
 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.14.0

> Note: This release has breaking changes.

 - **REFACTOR**(fterm): harden safe filenames, loose theme merges, shader chip dedup, and test storage helper (#756).
 - **REFACTOR**(fterm): extract shared private file I/O helpers and skip redundant Windows icacls (#755).
 - **REFACTOR**(fterm): use BlenderIconButton in overlay header and centralize button dimming (#710).
 - **REFACTOR**(fterm): use composite RemoteSessionRef across panes, overlays, and palette (#738).
 - **FIX**(fterm): update Windows runner theme refresh, min size, focus guard, and JSON escapes (#717).
 - **FEAT**(fterm): add in-memory settings bundle stager coordinator (#767).
 - **FEAT**(fterm): add settings bundle exporter coordinator (#766).
 - **FEAT**(fterm): add fs_shim staged diff engine and relay persistence reload (#765).
 - **FEAT**(fterm): add secret canary scanner, PEM guard, and TLS CA store (#764).
 - **FEAT**(fterm): add closed settings field policy and v2 relay merge rules (#763).
 - **FEAT**(fterm): add JsonSerializable settings DTO and 5-site shader remapper (#762).
 - **FEAT**(fterm): add portability models, manifest schema, and bounded ZIP codec (#761).
 - **FEAT**(fterm): wire export/import into Settings, Command Palette, and workspace (#772).
 - **FEAT**(fterm): add line-numbered side-by-side staged diff viewer widget (#770).
 - **FEAT**(fterm): add multi-relay tab badges, grouped pickers, and share target modal (#740).
 - **FEAT**(fterm): add remote connection chrome formatting and grouping helpers (#750).
 - **FEAT**(fterm): wire searchable tab emoji picker and unsaved-changes guard (#739).
 - **FEAT**(fterm): add multi-relay profile CRUD and share-target resolution APIs (#746).
 - **FEAT**(fterm): wire FtermConnectionsSettingsTab into Settings -> Connections (#742).
 - **FEAT**(fterm): add ConnectionFormFields controller and Web origin view (#749).
 - **FEAT**(fterm): add stateless Connections editor section widgets (#748).
 - **FEAT**(fterm): add stateless Connections master-list widgets (#747).
 - **FEAT**(fterm): add transfer HSM, ViewModel, and platform file adapters (#769).
 - **FEAT**(fterm): back FtermWorkspaceController and FtermApp with RelayConnectionManager (#745).
 - **FEAT**(fterm): add bundle importer, portability service facade, and tests (#768).
 - **FEAT**(fterm): add ConnectionEmojiCatalog, ConnectionEmojiPickerPanel, and draft controller (#737).
 - **FEAT**(fterm): add pure-Dart RelayConnectionManager (#736).
 - **FEAT**(fterm): add pure-Dart relay connection models and v2 storage (#735).
 - **FEAT**(fterm): use BlenderButton in What's New overlay (#711).
 - **FEAT**(fterm): migrate remaining buttons and chips to Blender controls (#714).
 - **FEAT**(fterm): add export/import panels, conflict resolvers, and transfer dialog (#771).
 - **FEAT**(fterm): add BlenderCheckbox and migrate all Material checkboxes (#715).
 - **BREAKING** **REFACTOR**(fterm): parse desktop CLI arguments with package:args (#719).
 - **BREAKING** **FIX**(shaders): bypass shaders and suspend watchdog while resizing (#728) (#729).
 - **BREAKING** **FEAT**(fterm): remove legacy Connect modal and switch to Settings -> Connections (#743).

## 0.13.0

> Note: This release has breaking changes.

 - **REFACTOR**(fterm): extract shared resolveDesktopConfigPath helper (#702).
 - **REFACTOR**(fterm): extract shell scaffold window-chrome helpers (#687).
 - **FIX**(termui_flutter): resolve macOS Option-as-Alt keys from logicalKey (#699).
 - **FIX**(fterm): replace remaining Material buttons in Settings with BlenderButton and BlenderIconButton (#701).
 - **FIX**(review): remove unused ShaderEditorPane.copyAllSource - pass 4.
 - **FIX**(review): address code review feedback - pass 3.
 - **FIX**(review): address code review feedback - pass 2.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(fterm): support copy, cut, paste, and editing shortcuts in shader editor.
 - **FEAT**(palette): add inline Command Palette theme picker with live preview (#669).
 - **FEAT**(automation): add theme catalog endpoints and /v1/ui theme slots (#697).
 - **FEAT**(themes): add Settings theme picker UI and ANSI specimen preview (#668).
 - **FEAT**(themes): add pure-Dart theme picker model and workspace folder helpers (#695).
 - **FEAT**(fterm): add persistent disable and enable relay toggle (#682).
 - **FEAT**(fterm): add -e / --command and --quit-on-exit CLI options (#684).
 - **FEAT**(fterm): use TextField for shader editor Save As prompt (#693).
 - **FEAT**(fterm): emit indexed ANSI colors on local PTY sessions (#694).
 - **FEAT**(themes): add runtime theme catalog, user stores, and WCAG chrome contrast (#667).
 - **FEAT**(shaders): add per-shader frame-budget overrides for watchdog (#680) (#692).
 - **FEAT**(fterm): add selectable integrated and system window decorations on Linux (#683).
 - **FEAT**(themes): add theme catalog models, Ghostty parser, and iTerm2 sync tool (#666).
 - **DOCS**(fterm): document shader editor clipboard and editing shortcuts in README.
 - **BREAKING** **FIX**(fterm): ensure shaders folder exists, harden OS launcher, and surface UI feedback (#700).
 - **BREAKING** **FIX**(fterm): harden Windows startup settings read and relaunch env stripping (#688).
 - **BREAKING** **FEAT**(fterm): honor XDG_CONFIG_HOME on POSIX in Dart and Linux runner (#703).
 - **BREAKING** **FEAT**(fterm): add selectable integrated and system window decorations on Windows (#689).

## 0.12.4

 - **REFACTOR**(fterm): extract shared TitlePatternMatcher and TabAutoMatchMode.
 - **FIX**(fterm): sync editor title auto-shaders, harden ReDoS guard, remove duplicate opacity helper.
 - **FIX**(fterm): address Phase 3 panel review findings and fix tab shader search TapRegion.
 - **FIX**(fterm): fix review M3/L3 and redesign tab shader menu with search and reorderable pills.
 - **FIX**(fterm,termui_flutter): address code review findings H1-H2, M1-M2, M4-M7, L1-L2, L4-L5.
 - **FEAT**(fterm): wire Tab Shaders settings panel, tab menu, and Command Palette.
 - **FEAT**(fterm): add hybrid tab/pane shader state and rule dialog UI primitives.
 - **FEAT**(fterm): add TabShaderSpec, TabAutoShaderRules, and persistence.

## 0.12.3

 - **FIX**(fterm): adopt auto-color rules after rename, rule save, and clear (#671).

## 0.12.2

 - **FEAT**(fterm): add unified scrollback length setting and CLI override (#661).

## 0.12.1

 - **FEAT**(fterm): wire Tab Colors settings panel, tab context menu, and Command Palette.
 - **FEAT**(fterm): add Blender HSV color picker, auto-color rule modal, and UI primitives.
 - **FEAT**(fterm): add tab color palette, auto-color rules, persistence, and workspace state.

## 0.12.0

> Note: This release has breaking changes.

 - **FIX**(termui_cast): surface relay protocol mismatches and add mismatch backoff on client (#648).
 - **BREAKING** **FEAT**(termui_cast): bump wire protocol to v11 for native format=24 RGB24 Kitty frames.

## 0.11.2

## 0.11.1

 - **FEAT**(fterm): support user-defined bundled, system, and Google fonts (#623).
 - **FEAT**(cast,fterm): add in-app TLS, desktop custom CA trust, live tokens.yaml, and ACME HTTP-01 (#624).

## 0.11.0

> Note: This release has breaking changes.

 - **FIX**(fterm): preserve inverse cursor over single-cell SGR 7 highlights (#620).
 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).
 - **FEAT**(fterm): bundle Linux .desktop entry, icons, and install helper (#619).
 - **BREAKING** **FIX**(fterm): pre-size and cloak Windows startup window and trim startup font loads (#618).

## 0.10.7

 - **PERF**(fterm): enable asyncLocalKittyMedia and handle pending async placeholders.

## 0.10.6

 - **FEAT**(fterm): support macOS Ctrl+Cmd window drag and add casted/remote tab icons (#612).
 - **FEAT**(fterm): add New Remote Shell to Command Palette and + context menu (#611).

## 0.10.5

 - **FIX**(fterm): keep macOS window non-movable at idle so tab drags do not move the window (#609).

## 0.10.4

 - **FIX**(fterm): support drag-to-reorder tabs without dragging macOS window (#601).
 - **FEAT**(fterm): add copy screenshot image to clipboard (#605).
 - **FEAT**(fterm): make saved feedback screenshot path clickable to reveal in file manager (#604).
 - **FEAT**(fterm): allow screenshot editor drags outside image bounds.

## 0.10.3

 - **PERF**(fterm,termui_audio): cut desktop release size via arm64-only macOS, link-hook SoLoud pruning, stripped impellerc, and split symbols (#596).
 - **FEAT**(ci,release): build and publish linux-arm64 fterm and termui_cast archives (#595).

## 0.10.2

 - **FEAT**(fterm): add gcloud environment overrides and surface relay connect errors (#585).

## 0.10.1

 - **FIX**(test): dispose winSvc lock handle before Windows swap rollback test.
 - **FIX**(test): use platform path separator in companion xattr assertion.
 - **FIX**(review): address code review feedback - pass 2.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(review): address PR 4 fterm parity test review findings.
 - **FEAT**(fterm): detect, upgrade, and install termui_cast companions.
 - **DOCS**(fterm): document companion binary upgrades and in-app downloads in README.

## 0.10.0

> Note: This release has breaking changes.

 - **REFACTOR**(fterm): wire HSM collaborators into FtermWorkspaceController.
 - **REFACTOR**(fterm): add RelayConnectionMachine and WorkspaceLifecycleMachine HSM collaborators.
 - **REFACTOR**(fterm): add ShaderGuardMachine HSM collaborator.
 - **REFACTOR**(fterm): add WorkspaceOverlayMachine HSM collaborator.
 - **REFACTOR**(fterm): declare hierarchical_state_machine and extract overlay enums.
 - **FIX**(fterm): use platform-aware color emoji fallback on Windows and macOS.
 - **FEAT**(fterm): persist and restore desktop window size and placement.
 - **DOCS**(fterm): document desktop window geometry persistence in README.
 - **BREAKING** **FIX**(termui_flutter,fterm): suspend GPU watchdog while hidden and auto-recover shaders on resume.

## 0.9.0

> Note: This release has breaking changes.

 - **FIX**(review): serialize async clipboard replies, guard TOCTOU, sanitize OSC 52 selection, and re-check chunked Kitty t=f.
 - **FEAT**(fterm): add Thanks & Contributors overlay.
 - **FEAT**(fterm): update What's New highlights for v0.9.0.
 - **FEAT**(fterm): enable opt-in local Kitty t=f uploads and sync scrollback offsets.
 - **FEAT**(termui_pty,fterm): add System settings for Kitty local media (t=t, t=s).
 - **FEAT**(flutter,fterm): wire live OSC 22 pointer shapes to TerminalSurface.
 - **BREAKING** **FIX**(termui_pty,termui_flutter,termui): support Kitty t=t/t=s media, placement-preserving a=d, and U+10EEEE shorthand runs (#494).
 - **BREAKING** **FEAT**(fterm): add local clipboard and Kitty file medium settings.

## 0.8.1

 - **FEAT**(fterm): refresh What's New cards and add minor-release reminder.

## 0.8.0

> Note: This release has breaking changes.

 - **FEAT**(fterm): add VS Code-style Command Palette with scrollback jump and search (#486).
 - **FEAT**(fterm): overhaul Settings modal with Blender-style sidebar, panels, and search (#485).
 - **FEAT**(fterm): wire HTTP automation v1 router, OpenAPI spec, ConPTY fix, and sizzle director (#483).
 - **FEAT**(fterm): add loopback HTTP automation server, screen search, and Settings tab (#482).
 - **FEAT**(fterm): add automation driver contracts, CLI flags, and Win32 window bounds (#481).
 - **BREAKING** **REFACTOR**(fterm): unify command, setting, and shortcut descriptors (#487).

## 0.7.0

> Note: This release has breaking changes.

 - **REFACTOR**(api): apply API review mitigations.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(fterm): opt into 500ms undo burst coalescing in ShaderEditorController.
 - **FIX**(fterm): use default cell background in shader editor so BG preview shows.
 - **FIX**(fterm): surface runtime GPU link errors in open shader editors.
 - **FIX**(fterm): pass through unhandled Meta/Cmd chords by default on Web and macOS (#465).
 - **FEAT**(fterm): add Save As workflow and selection highlight to shader editor.
 - **FEAT**(fterm): enable GpuFrameWatchdog warmup for CLI and editor shaders.
 - **FEAT**(fterm): add escape pill above opaque FG previews lacking iChannel0.
 - **FEAT**(fterm): add dirty shader tab highlight and right-click context menu.
 - **FEAT**(fterm): render shader editor pane leaves and E-Stop recovery pill.
 - **FEAT**(fterm): add shader editor shortcut and settings overlay entry points.
 - **FEAT**(fterm): track ShaderEditorPane lifecycle in workspace controller.
 - **FEAT**(fterm): add in-process ShaderEditorPane host.
 - **FEAT**(fterm): add pure termui ShaderEditorView widget.
 - **FEAT**(fterm): add shader editor controller with debounced compile.
 - **FEAT**(fterm): bind Ctrl+Shift+F6 and Ctrl+\ 0 hotkeys to shader E-Stop.
 - **FEAT**(fterm): add shader emergency stop state and watchdog escalation.
 - **FEAT**(fterm): add chord recorder, platform presets, and collision hints to Keyboard Settings (#471).
 - **FEAT**(fterm): add Ignored Chords list and validated text input to Keyboard Settings tab (#470).
 - **FEAT**(fterm): add General and Keyboard Settings tabs with Meta key policy and toggles (#469).
 - **FEAT**(fterm): dispatch configured passthroughShortcuts through host and early-F12 handlers (#468).
 - **FEAT**(fterm): add compact KeyChord codec and persist passthroughShortcuts in FtermPreferences (#467).
 - **FEAT**(fterm): add configurable FtermMetaKeyMode preference for Meta/Cmd key policy (#466).
 - **FEAT**(cast-server,release): bundle gzip-only fterm WASM viewer with termui_cast_server (#423).
 - **DOCS**(fterm): document GLSL shader editor and Emergency Stop controls.
 - **BREAKING** **FIX**(fterm): address all 22 PR #475 shader editor review findings.
 - **BREAKING** **FEAT**(termui_flutter): add HostShortcutResult and TerminalMetaKeyPolicy to TerminalImeClient (#464).

## 0.6.0

> Note: This release has breaking changes.

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **FEAT**(fterm): add subpath WS, proxy auto-connect, sessionStorage resume, remote spawn UI, and What's New.
 - **FEAT**(fterm): add About-styled Web splash and Nerd Font v3 / COLRv1 emoji fonts.
 - **FEAT**(cast,fterm): persist Cloud Run IAP config and gcloud path override in Connect UI.
 - **FEAT**(fterm): add Ghostty GLSL shaders, GPU Driver picker, Perf HUD, tracing, and What's New.
 - **BREAKING** **FEAT**(cast-protocol): add SpawnSessionFrame, allowSpawn flags, and subpath URI resolution.

## 0.5.0

 - Graduate package to a stable release. See pre-releases prior to this version for changelog entries.

## 0.5.0-dev.1

 - **FEAT**(fterm): add blackout and highlight editor for feedback screenshots.
 - **FEAT**(fterm): add guided GitHub feedback modal with opt-in diagnostics.
 - **FEAT**(flutter,fterm): highlight per-row wrapped links and propagate local PTY wraps.

## 0.5.0-dev.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_pty,termui): encode legacy xterm modifiers and decode double-ESC/SS3 keys.
 - **BREAKING** **FIX**(cast_protocol,fterm,termui_audio): fix WebSocket close timer, upload dispose, and CI test races.
 - **BREAKING** **FIX**(client_core,fterm): reassemble 0x1B Kitty chunks and log share diagnostics.

## 0.4.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(client_core,fterm): preserve Kitty placeholder IDs across theme contrast and cursors.
 - **BREAKING** **FIX**: replace restricted audio assets and fix POSIX CI test races.
 - **BREAKING** **FEAT**(fterm): add splash About overlay and open-source licenses viewer.
 - **BREAKING** **FEAT**(selection): root scrollback selection and migrate pointer gestures to HSM.

## 0.3.0

> Note: This release has breaking changes.

 - **FEAT**(fterm): add portable auto-update engine and single-binary swapper.
 - **DOCS**(fterm): document appBuildName versioning and immutable release flow.
 - **BREAKING** **FIX**(fterm): parallelize local PTY teardown and canonicalize launch file flags.
 - **BREAKING** **FEAT**(fterm): wire auto-update settings controls, badges, and exit hooks.
 - **BREAKING** **BUILD**(fterm): set org.mcdole.fterm bundle IDs and stage immutable release manifests.

## 0.2.2

 - Update a dependency to the latest release.

## 0.2.1

 - **FEAT**(fterm): add persistent login shell and custom shell overrides.
 - **FEAT**(fterm): add WSLg MediaQuery text scaling, font zoom, and pillNotifier.

## 0.2.0

> Note: This release has breaking changes.

 - **FIX**(fterm): download and await ConPTY sidecar on Windows shell launch.
 - **FEAT**(ci,docs): add Melos fterm release prepare workflow and unsigned install docs.
 - **FEAT**(fterm): import fterm desktop mux and WASM web client under apps/fterm.
 - **BREAKING** **FEAT**(fterm): remediate security, performance, lifecycle, and UI defects.

