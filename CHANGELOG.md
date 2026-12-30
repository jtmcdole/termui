# Change Log

All notable changes to this project will be documented in this file.
See [Conventional Commits](https://conventionalcommits.org) for commit guidelines.

## 2026-12-30

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.15.0`](#fterm---v0150)
 - [`termui_cast_client_core` - `v0.9.0`](#termui_cast_client_core---v090)
 - [`termui_cast_protocol` - `v0.10.0`](#termui_cast_protocol---v0100)
 - [`termui_cast_server` - `v0.8.0`](#termui_cast_server---v080)
 - [`termui_caster_cli` - `v0.9.0`](#termui_caster_cli---v090)

Packages with other changes:

 - There are no other changes in this release.

---

#### `fterm` - `v0.15.0`

 - **PERF**(ci): bundle fterm Flutter tests, speed up settleCastApp, and narrow macOS paths (#783).
 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_cast_client_core` - `v0.9.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_cast_protocol` - `v0.10.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_cast_server` - `v0.8.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_caster_cli` - `v0.9.0`

 - **PERF**(ci): bundle fterm Flutter tests, speed up settleCastApp, and narrow macOS paths (#783).
 - **FIX**(termui_cast): send 1:1 ackProcessed per chunk in Pty2Session (#784).
 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).


## 2026-12-30

### Changes

---

Packages with breaking changes:

 - [`pty2` - `v0.11.0`](#pty2---v0110)
 - [`termui` - `v0.26.0`](#termui---v0260)
 - [`termui_audio` - `v0.11.0`](#termui_audio---v0110)
 - [`termui_audio_flutter` - `v0.7.0`](#termui_audio_flutter---v070)
 - [`termui_flutter` - `v0.23.0`](#termui_flutter---v0230)
 - [`termui_hotreload` - `v0.7.0`](#termui_hotreload---v070)
 - [`termui_pty` - `v0.20.0`](#termui_pty---v0200)
 - [`termui_recorder` - `v0.11.0`](#termui_recorder---v0110)
 - [`termui_test` - `v0.5.0`](#termui_test---v050)
 - [`termui_tinpot` - `v0.6.0`](#termui_tinpot---v060)

Packages with other changes:

 - There are no other changes in this release.

---

#### `pty2` - `v0.11.0`

 - **PERF**(pty2): coalesce readable Unix PTY chunks and pipeline acks (#780).
 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui` - `v0.26.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_audio` - `v0.11.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_audio_flutter` - `v0.7.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_flutter` - `v0.23.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_hotreload` - `v0.7.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_pty` - `v0.20.0`

 - **PERF**(termui_pty): budget ack yields and bypass redundant UTF-8 transcoding (#782).
 - **PERF**(termui_pty): fast-path APC payload scanning in AnsiParser (#781).
 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_recorder` - `v0.11.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_test` - `v0.5.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

#### `termui_tinpot` - `v0.6.0`

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).


## 2026-12-28

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.14.0`](#fterm---v0140)

Packages with other changes:

 - [`termui_cast_protocol` - `v0.9.1`](#termui_cast_protocol---v091)
 - [`termui_cast_server` - `v0.7.1`](#termui_cast_server---v071)
 - [`termui_caster_cli` - `v0.8.1`](#termui_caster_cli---v081)
 - [`termui_cast_client_core` - `v0.8.2`](#termui_cast_client_core---v082)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_cast_client_core` - `v0.8.2`

---

#### `fterm` - `v0.14.0`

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

#### `termui_cast_protocol` - `v0.9.1`

 - **FIX**(termui_cast): restore Linux process names via /proc/self/comm (#720).

#### `termui_cast_server` - `v0.7.1`

 - **FIX**(termui_cast): restore Linux process names via /proc/self/comm (#720).

#### `termui_caster_cli` - `v0.8.1`

 - **FIX**(termui_cast): restore Linux process names via /proc/self/comm (#720).


## 2026-12-28

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.25.0`](#termui---v0250)
 - [`termui_flutter` - `v0.22.0`](#termui_flutter---v0220)
 - [`termui_pty` - `v0.19.0`](#termui_pty---v0190)

Packages with other changes:

 - [`termui_tinpot` - `v0.5.19`](#termui_tinpot---v0519)
 - [`termui_recorder` - `v0.10.21`](#termui_recorder---v01021)
 - [`termui_test` - `v0.4.21`](#termui_test---v0421)
 - [`termui_hotreload` - `v0.6.47`](#termui_hotreload---v0647)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.21`
 - `termui_test` - `v0.4.21`
 - `termui_hotreload` - `v0.6.47`

---

#### `termui` - `v0.25.0`

 - **BREAKING** **FEAT**(termui): enforce per-registry image byte quota with LRU eviction in KittyImageRegistry (#722).

#### `termui_flutter` - `v0.22.0`

 - **BREAKING** **FIX**(shaders): bypass shaders and suspend watchdog while resizing (#728) (#729).

#### `termui_pty` - `v0.19.0`

 - **FIX**(termui_pty): open and unlink t=s shared memory synchronously before async worker reads (#726).
 - **FIX**(termui_pty): prune handler metadata and direct cells on registry quota eviction (#723).
 - **FEAT**(termui_pty): evict fully overwritten anonymous direct z=0 Kitty placements (#724).
 - **BREAKING** **FIX**(termui_pty): ignore m=1 chunking for non-direct Kitty media (#721).
 - **BREAKING** **FEAT**(termui_pty): add synchronous open-and-unlink helpers for POSIX t=s shared memory (#725).

#### `termui_tinpot` - `v0.5.19`

 - **FIX**(termui_tinpot): bump image to ^4.15.0 and update gate.main.ansi golden (#774).


## 2026-12-20

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.13.0`](#fterm---v0130)

Packages with other changes:

 - [`termui_cast_client_core` - `v0.8.1`](#termui_cast_client_core---v081)

---

#### `fterm` - `v0.13.0`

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

#### `termui_cast_client_core` - `v0.8.1`

 - **FEAT**(fterm): add persistent disable and enable relay toggle (#682).
 - **FEAT**(themes): add theme catalog models, Ghostty parser, and iTerm2 sync tool (#666).


## 2026-12-20

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.24.1`](#termui---v0241)
 - [`termui_flutter` - `v0.21.3`](#termui_flutter---v0213)
 - [`termui_recorder` - `v0.10.20`](#termui_recorder---v01020)
 - [`termui_test` - `v0.4.20`](#termui_test---v0420)
 - [`termui_hotreload` - `v0.6.46`](#termui_hotreload---v0646)
 - [`termui_pty` - `v0.18.3`](#termui_pty---v0183)
 - [`termui_tinpot` - `v0.5.18`](#termui_tinpot---v0518)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.20`
 - `termui_test` - `v0.4.20`
 - `termui_hotreload` - `v0.6.46`
 - `termui_pty` - `v0.18.3`
 - `termui_tinpot` - `v0.5.18`

---

#### `termui` - `v0.24.1`

 - **FEAT**(themes): add theme catalog models, Ghostty parser, and iTerm2 sync tool (#666).

#### `termui_flutter` - `v0.21.3`

 - **FIX**(termui_flutter): resolve macOS Option-as-Alt keys from logicalKey (#699).
 - **FEAT**(shaders): add per-shader frame-budget overrides for watchdog (#680) (#692).


## 2026-12-17

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.12.4`](#fterm---v0124)

---

#### `fterm` - `v0.12.4`

 - **REFACTOR**(fterm): extract shared TitlePatternMatcher and TabAutoMatchMode.
 - **FIX**(fterm): sync editor title auto-shaders, harden ReDoS guard, remove duplicate opacity helper.
 - **FIX**(fterm): address Phase 3 panel review findings and fix tab shader search TapRegion.
 - **FIX**(fterm): fix review M3/L3 and redesign tab shader menu with search and reorderable pills.
 - **FIX**(fterm,termui_flutter): address code review findings H1-H2, M1-M2, M4-M7, L1-L2, L4-L5.
 - **FEAT**(fterm): wire Tab Shaders settings panel, tab menu, and Command Palette.
 - **FEAT**(fterm): add hybrid tab/pane shader state and rule dialog UI primitives.
 - **FEAT**(fterm): add TabShaderSpec, TabAutoShaderRules, and persistence.


## 2026-12-17

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.21.2`](#termui_flutter---v0212)

---

#### `termui_flutter` - `v0.21.2`

 - **FIX**(fterm,termui_flutter): address code review findings H1-H2, M1-M2, M4-M7, L1-L2, L4-L5.
 - **FEAT**(fterm): add TabShaderSpec, TabAutoShaderRules, and persistence.


## 2026-12-16

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.12.3`](#fterm---v0123)

---

#### `fterm` - `v0.12.3`

 - **FIX**(fterm): adopt auto-color rules after rename, rule save, and clear (#671).


## 2026-12-14

### Changes

---

Packages with breaking changes:

 - [`termui_cast_client_core` - `v0.8.0`](#termui_cast_client_core---v080)
 - [`termui_cast_protocol` - `v0.9.0`](#termui_cast_protocol---v090)
 - [`termui_cast_server` - `v0.7.0`](#termui_cast_server---v070)
 - [`termui_caster_cli` - `v0.8.0`](#termui_caster_cli---v080)

Packages with other changes:

 - [`fterm` - `v0.12.2`](#fterm---v0122)

---

#### `termui_cast_client_core` - `v0.8.0`

 - **BREAKING** **FEAT**(termui_cast): add v12 TLS-authenticated spawn scrollback override and dynamic cache (#660).

#### `termui_cast_protocol` - `v0.9.0`

 - **BREAKING** **FEAT**(termui_cast): add v12 TLS-authenticated spawn scrollback override and dynamic cache (#660).

#### `termui_cast_server` - `v0.7.0`

 - **BREAKING** **FEAT**(termui_cast): add v12 TLS-authenticated spawn scrollback override and dynamic cache (#660).

#### `termui_caster_cli` - `v0.8.0`

 - **BREAKING** **FEAT**(termui_cast): add v12 TLS-authenticated spawn scrollback override and dynamic cache (#660).

#### `fterm` - `v0.12.2`

 - **FEAT**(fterm): add unified scrollback length setting and CLI override (#661).


## 2026-12-14

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.21.1`](#termui_flutter---v0211)
 - [`termui_pty` - `v0.18.2`](#termui_pty---v0182)

---

#### `termui_flutter` - `v0.21.1`

 - **FEAT**(termui_pty): support live scrollback limit resizing (#659).

#### `termui_pty` - `v0.18.2`

 - **FEAT**(termui_pty): support live scrollback limit resizing (#659).


## 2026-12-13

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.12.1`](#fterm---v0121)

---

#### `fterm` - `v0.12.1`

 - **FEAT**(fterm): wire Tab Colors settings panel, tab context menu, and Command Palette.
 - **FEAT**(fterm): add Blender HSV color picker, auto-color rule modal, and UI primitives.
 - **FEAT**(fterm): add tab color palette, auto-color rules, persistence, and workspace state.


## 2026-12-13

### Changes

---

Packages with breaking changes:

 - [`termui_flutter` - `v0.21.0`](#termui_flutter---v0210)

Packages with other changes:

 - [`termui_pty` - `v0.18.1`](#termui_pty---v0181)

---

#### `termui_flutter` - `v0.21.0`

 - **FIX**(termui_flutter): address PR #645 review feedback.
 - **BREAKING** **FIX**(termui_flutter): prune detached Kitty RGB24 registries and tighten GpuKittyQuad assert.

#### `termui_pty` - `v0.18.1`

 - **FIX**(termui_pty): address PR #643 review feedback for POSIX errno retries.
 - **FIX**(termui_pty): capture POSIX errno across VM safepoints and free/close cleanup.


## 2026-12-13

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.12.0`](#fterm---v0120)
 - [`termui_cast_client_core` - `v0.7.0`](#termui_cast_client_core---v070)
 - [`termui_cast_protocol` - `v0.8.0`](#termui_cast_protocol---v080)
 - [`termui_cast_server` - `v0.6.0`](#termui_cast_server---v060)
 - [`termui_caster_cli` - `v0.7.0`](#termui_caster_cli---v070)

Packages with other changes:

 - There are no other changes in this release.

---

#### `fterm` - `v0.12.0`

 - **FIX**(termui_cast): surface relay protocol mismatches and add mismatch backoff on client (#648).
 - **BREAKING** **FEAT**(termui_cast): bump wire protocol to v11 for native format=24 RGB24 Kitty frames.

#### `termui_cast_client_core` - `v0.7.0`

 - **FIX**(termui_cast): surface relay protocol mismatches and add mismatch backoff on client (#648).
 - **FIX**(termui_cast): harden RGB24 capability transitions and inline v10 relay filtering.
 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.
 - **BREAKING** **FEAT**(termui_cast): bump wire protocol to v11 for native format=24 RGB24 Kitty frames.

#### `termui_cast_protocol` - `v0.8.0`

 - **FIX**(termui_cast): surface relay protocol mismatches and add mismatch backoff on client (#648).
 - **FIX**(termui_cast): harden v11 rgb24 relay gating and trailer scanning.
 - **FIX**(termui_cast): harden RGB24 capability transitions and inline v10 relay filtering.
 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.
 - **BREAKING** **FEAT**(termui_cast): bump wire protocol to v11 for native format=24 RGB24 Kitty frames.

#### `termui_cast_server` - `v0.6.0`

 - **FIX**(termui_cast): harden v11 rgb24 relay gating and trailer scanning.
 - **FIX**(termui_cast): harden RGB24 capability transitions and inline v10 relay filtering.
 - **BREAKING** **FEAT**(termui_cast): bump wire protocol to v11 for native format=24 RGB24 Kitty frames.

#### `termui_caster_cli` - `v0.7.0`

 - **FIX**(termui_cast): harden RGB24 capability transitions and inline v10 relay filtering.
 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.
 - **BREAKING** **FEAT**(termui_cast): bump wire protocol to v11 for native format=24 RGB24 Kitty frames.


## 2026-12-13

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.24.0`](#termui---v0240)
 - [`termui_flutter` - `v0.20.0`](#termui_flutter---v0200)
 - [`termui_pty` - `v0.18.0`](#termui_pty---v0180)

Packages with other changes:

 - [`termui_recorder` - `v0.10.19`](#termui_recorder---v01019)
 - [`termui_test` - `v0.4.19`](#termui_test---v0419)
 - [`termui_hotreload` - `v0.6.45`](#termui_hotreload---v0645)
 - [`termui_tinpot` - `v0.5.17`](#termui_tinpot---v0517)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.19`
 - `termui_test` - `v0.4.19`
 - `termui_hotreload` - `v0.6.45`
 - `termui_tinpot` - `v0.5.17`

---

#### `termui` - `v0.24.0`

 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.

#### `termui_flutter` - `v0.20.0`

 - **PERF**(termui_flutter): recycle evicted Kitty GPU textures via frame-quarantined pool.
 - **FIX**(termui_flutter): decouple pool sync into FlutterGpuShaderBackend and drop oversized entries first.
 - **FIX**(termui_flutter): preserve fitting recycled textures on shrink and test pool sync.
 - **FIX**(termui_flutter): address PR #629 review feedback for direct GPU RGB24 unpack.
 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **FIX**(termui_flutter): prevent recycle pool livelock and fix cache eviction callbacks.
 - **FEAT**(termui_flutter): sync KittyTextureRecyclePool limits with Kitty GPU cache budget.
 - **BREAKING** **PERF**(flutter_gpu): unpack Kitty RGB24 frames directly on GPU without ui.Image decode.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.

#### `termui_pty` - `v0.18.0`

 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.
 - **BREAKING** **FIX**(termui_pty): serialize terminal replies behind async local Kitty reads (#631).


## 2026-12-10

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.11.2`](#fterm---v0112)

---

#### `fterm` - `v0.11.2`


## 2026-12-09

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.19.6`](#termui_flutter---v0196)

---

#### `termui_flutter` - `v0.19.6`

 - **FIX**(termui_flutter): release per-pane GPU textures on unmount and fallback recovery (#637).


## 2026-12-06

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.11.1`](#fterm---v0111)
 - [`termui_cast_client_core` - `v0.6.3`](#termui_cast_client_core---v063)
 - [`termui_cast_protocol` - `v0.7.2`](#termui_cast_protocol---v072)
 - [`termui_cast_server` - `v0.5.4`](#termui_cast_server---v054)
 - [`termui_caster_cli` - `v0.6.4`](#termui_caster_cli---v064)

---

#### `fterm` - `v0.11.1`

 - **FEAT**(fterm): support user-defined bundled, system, and Google fonts (#623).
 - **FEAT**(cast,fterm): add in-app TLS, desktop custom CA trust, live tokens.yaml, and ACME HTTP-01 (#624).

#### `termui_cast_client_core` - `v0.6.3`

 - **FEAT**(cast,fterm): add in-app TLS, desktop custom CA trust, live tokens.yaml, and ACME HTTP-01 (#624).

#### `termui_cast_protocol` - `v0.7.2`

 - **FEAT**(cast,fterm): add in-app TLS, desktop custom CA trust, live tokens.yaml, and ACME HTTP-01 (#624).

#### `termui_cast_server` - `v0.5.4`

 - **FEAT**(cast,fterm): add in-app TLS, desktop custom CA trust, live tokens.yaml, and ACME HTTP-01 (#624).

#### `termui_caster_cli` - `v0.6.4`

 - **FEAT**(cast,fterm): add in-app TLS, desktop custom CA trust, live tokens.yaml, and ACME HTTP-01 (#624).


## 2026-12-06

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.23.2`](#termui---v0232)
 - [`termui_flutter` - `v0.19.5`](#termui_flutter---v0195)
 - [`termui_pty` - `v0.17.4`](#termui_pty---v0174)
 - [`termui_recorder` - `v0.10.18`](#termui_recorder---v01018)
 - [`termui_test` - `v0.4.18`](#termui_test---v0418)
 - [`termui_hotreload` - `v0.6.44`](#termui_hotreload---v0644)
 - [`termui_tinpot` - `v0.5.16`](#termui_tinpot---v0516)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.18`
 - `termui_test` - `v0.4.18`
 - `termui_hotreload` - `v0.6.44`
 - `termui_tinpot` - `v0.5.16`

---

#### `termui` - `v0.23.2`

 - **REFACTOR**(termui): reduce cognitive complexity in IntervalTree (#438).
 - **REFACTOR**(termui): reduce cognitive complexity in LazyTable (#436).
 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).

#### `termui_flutter` - `v0.19.5`

 - **FEAT**(fterm): support user-defined bundled, system, and Google fonts (#623).
 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).

#### `termui_pty` - `v0.17.4`

 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).


## 2026-12-05

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.11.0`](#fterm---v0110)

Packages with other changes:

 - There are no other changes in this release.

---

#### `fterm` - `v0.11.0`

 - **FIX**(fterm): preserve inverse cursor over single-cell SGR 7 highlights (#620).
 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).
 - **FEAT**(fterm): bundle Linux .desktop entry, icons, and install helper (#619).
 - **BREAKING** **FIX**(fterm): pre-size and cloak Windows startup window and trim startup font loads (#618).


## 2026-12-05

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.23.1`](#termui---v0231)
 - [`termui_flutter` - `v0.19.4`](#termui_flutter---v0194)
 - [`termui_pty` - `v0.17.3`](#termui_pty---v0173)
 - [`termui_recorder` - `v0.10.17`](#termui_recorder---v01017)
 - [`termui_test` - `v0.4.17`](#termui_test---v0417)
 - [`termui_hotreload` - `v0.6.43`](#termui_hotreload---v0643)
 - [`termui_tinpot` - `v0.5.15`](#termui_tinpot---v0515)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.17`
 - `termui_test` - `v0.4.17`
 - `termui_hotreload` - `v0.6.43`
 - `termui_tinpot` - `v0.5.15`

---

#### `termui` - `v0.23.1`

 - **REFACTOR**(termui): reduce cognitive complexity in IntervalTree (#438).
 - **REFACTOR**(termui): reduce cognitive complexity in LazyTable (#436).
 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).

#### `termui_flutter` - `v0.19.4`

 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).

#### `termui_pty` - `v0.17.3`

 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).


## 2026-12-05

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.10.7`](#fterm---v0107)
 - [`termui_caster_cli` - `v0.6.3`](#termui_caster_cli---v063)

---

#### `fterm` - `v0.10.7`

 - **PERF**(fterm): enable asyncLocalKittyMedia and handle pending async placeholders.

#### `termui_caster_cli` - `v0.6.3`

 - **PERF**(fterm): enable asyncLocalKittyMedia and handle pending async placeholders.
 - **FIX**(termui_flutter,termui_cast): share single-replacement Kitty helpers, prefer live fallback, and clear synced data on head chunk prune.
 - **FEAT**(caster_cli): add --daemon flag and fix broken-stderr async crash (#614).


## 2026-12-05

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.19.3`](#termui_flutter---v0193)
 - [`termui_pty` - `v0.17.2`](#termui_pty---v0172)

---

#### `termui_flutter` - `v0.19.3`

 - **PERF**(fterm): enable asyncLocalKittyMedia and handle pending async placeholders.
 - **PERF**(termui_flutter): coalesce Kitty raw decodes, add pan fallback, and decode eagerly.
 - **FIX**(termui_flutter,termui_cast): share single-replacement Kitty helpers, prefer live fallback, and clear synced data on head chunk prune.
 - **FIX**(termui_flutter): protect active-frame Kitty textures above maxBytes and fix registry pruning tracking.
 - **FIX**(termui_flutter): bound Kitty GPU caches to 64 MiB and prune deleted images.

#### `termui_pty` - `v0.17.2`

 - **PERF**(termui_pty): adopt POSIX native buffers via NativeFinalizer for async Kitty media.
 - **PERF**(termui_pty): incremental Kitty base64 decoder and direct @Native pread.
 - **FIX**(termui_pty): consolidate async upload metadata, claim queued reads on materialization, and fix rollback edge cases.
 - **FEAT**(termui_pty): add asyncLocalKittyMedia worker with superseded-frame coalescing.


## 2026-12-04

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.10.6`](#fterm---v0106)

---

#### `fterm` - `v0.10.6`

 - **FEAT**(fterm): support macOS Ctrl+Cmd window drag and add casted/remote tab icons (#612).
 - **FEAT**(fterm): add New Remote Shell to Command Palette and + context menu (#611).


## 2026-12-04

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.10.5`](#fterm---v0105)

---

#### `fterm` - `v0.10.5`

 - **FIX**(fterm): keep macOS window non-movable at idle so tab drags do not move the window (#609).


## 2026-12-04

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.10.4`](#fterm---v0104)

---

#### `fterm` - `v0.10.4`

 - **FIX**(fterm): support drag-to-reorder tabs without dragging macOS window (#601).
 - **FEAT**(fterm): add copy screenshot image to clipboard (#605).
 - **FEAT**(fterm): make saved feedback screenshot path clickable to reveal in file manager (#604).
 - **FEAT**(fterm): allow screenshot editor drags outside image bounds.


## 2026-12-04

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.19.2`](#termui_flutter---v0192)

---

#### `termui_flutter` - `v0.19.2`

 - **FIX**(termui_flutter): fill full terminal viewport with shaders and background (#602).


## 2026-12-03

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.10.3`](#fterm---v0103)
 - [`termui_cast_server` - `v0.5.3`](#termui_cast_server---v053)

---

#### `fterm` - `v0.10.3`

 - **PERF**(fterm,termui_audio): cut desktop release size via arm64-only macOS, link-hook SoLoud pruning, stripped impellerc, and split symbols (#596).
 - **FEAT**(ci,release): build and publish linux-arm64 fterm and termui_cast archives (#595).

#### `termui_cast_server` - `v0.5.3`

 - **PERF**(fterm,termui_audio): cut desktop release size via arm64-only macOS, link-hook SoLoud pruning, stripped impellerc, and split symbols (#596).
 - **FEAT**(ci,release): build and publish linux-arm64 fterm and termui_cast archives (#595).


## 2026-12-03

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_audio` - `v0.9.1`](#termui_audio---v091)
 - [`termui_audio_flutter` - `v0.5.2`](#termui_audio_flutter---v052)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_audio_flutter` - `v0.5.2`

---

#### `termui_audio` - `v0.9.1`

 - **PERF**(fterm,termui_audio): cut desktop release size via arm64-only macOS, link-hook SoLoud pruning, stripped impellerc, and split symbols (#596).
 - **FEAT**(ci,release): build and publish linux-arm64 fterm and termui_cast archives (#595).


## 2026-11-30

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.10.2`](#fterm---v0102)
 - [`termui_cast_protocol` - `v0.7.1`](#termui_cast_protocol---v071)
 - [`termui_cast_server` - `v0.5.2`](#termui_cast_server---v052)
 - [`termui_caster_cli` - `v0.6.2`](#termui_caster_cli---v062)
 - [`termui_cast_client_core` - `v0.6.2`](#termui_cast_client_core---v062)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_cast_server` - `v0.5.2`
 - `termui_caster_cli` - `v0.6.2`
 - `termui_cast_client_core` - `v0.6.2`

---

#### `fterm` - `v0.10.2`

 - **FEAT**(fterm): add gcloud environment overrides and surface relay connect errors (#585).

#### `termui_cast_protocol` - `v0.7.1`

 - **FEAT**(fterm): add gcloud environment overrides and surface relay connect errors (#585).


## 2026-11-30

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.19.1`](#termui_flutter---v0191)

---

#### `termui_flutter` - `v0.19.1`

 - **FIX**(termui_flutter): default FlutterGpuShaderBackend to texture ring on all desktop platforms (#587).
 - **FIX**(termui_flutter): stop Kitty canvasOnly fallback storms and cap subpixel drawRects.


## 2026-11-29

### Changes

---

Packages with breaking changes:

 - [`termui_cast_protocol` - `v0.7.0`](#termui_cast_protocol---v070)

Packages with other changes:

 - [`fterm` - `v0.10.1`](#fterm---v0101)
 - [`termui_cast_client_core` - `v0.6.1`](#termui_cast_client_core---v061)
 - [`termui_cast_server` - `v0.5.1`](#termui_cast_server---v051)
 - [`termui_caster_cli` - `v0.6.1`](#termui_caster_cli---v061)

---

#### `termui_cast_protocol` - `v0.7.0`

 - **REFACTOR**(termui_cast_protocol): add kittyStateProtocolVersion floor constant for 0x1E.
 - **FIX**(review): address PR 1 protocol codec review findings.
 - **BREAKING** **FEAT**(termui_cast_protocol): bump wire protocol to v10 with 0x1E KittyStateFrame.

#### `fterm` - `v0.10.1`

 - **FIX**(test): dispose winSvc lock handle before Windows swap rollback test.
 - **FIX**(test): use platform path separator in companion xattr assertion.
 - **FIX**(review): address code review feedback - pass 2.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(review): address PR 4 fterm parity test review findings.
 - **FEAT**(fterm): detect, upgrade, and install termui_cast companions.
 - **DOCS**(fterm): document companion binary upgrades and in-app downloads in README.

#### `termui_cast_client_core` - `v0.6.1`

 - **FIX**(review): address PR 2 client_core review findings.
 - **FEAT**(termui_cast_client_core): ingest 0x1E KittyStateFrame animations/placements and sync activeAltScreen.

#### `termui_cast_server` - `v0.5.1`

 - **REFACTOR**(termui_cast_server): gate 0x1E on kittyStateProtocolVersion and add 2x2 N/N-1 matrix.
 - **FEAT**(termui_cast_server): relay v10 0x1E KittyStateFrame with v9 peer compatibility.

#### `termui_caster_cli` - `v0.6.1`

 - **FIX**(review): allow signed int32 KittyPlacement.gridCol in AuthoritativeTerminal.
 - **FIX**(review): address PR 3 caster_cli review findings.
 - **FEAT**(termui_caster_cli): sync Kitty animations/placements over 0x1E and enable local media CLI flags.


## 2026-11-29

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.10.0`](#fterm---v0100)
 - [`termui_cast_client_core` - `v0.6.0`](#termui_cast_client_core---v060)
 - [`termui_cast_protocol` - `v0.6.0`](#termui_cast_protocol---v060)
 - [`termui_cast_server` - `v0.5.0`](#termui_cast_server---v050)
 - [`termui_caster_cli` - `v0.6.0`](#termui_caster_cli---v060)

Packages with other changes:

 - There are no other changes in this release.

---

#### `fterm` - `v0.10.0`

 - **REFACTOR**(fterm): wire HSM collaborators into FtermWorkspaceController.
 - **REFACTOR**(fterm): add RelayConnectionMachine and WorkspaceLifecycleMachine HSM collaborators.
 - **REFACTOR**(fterm): add ShaderGuardMachine HSM collaborator.
 - **REFACTOR**(fterm): add WorkspaceOverlayMachine HSM collaborator.
 - **REFACTOR**(fterm): declare hierarchical_state_machine and extract overlay enums.
 - **FIX**(fterm): use platform-aware color emoji fallback on Windows and macOS.
 - **FEAT**(fterm): persist and restore desktop window size and placement.
 - **DOCS**(fterm): document desktop window geometry persistence in README.
 - **BREAKING** **FIX**(termui_flutter,fterm): suspend GPU watchdog while hidden and auto-recover shaders on resume.

#### `termui_cast_client_core` - `v0.6.0`

 - **BREAKING** **FIX**(termui_cast): bump wire protocol to v9 with v8 compatibility and mismatch backoff.

#### `termui_cast_protocol` - `v0.6.0`

 - **FIX**(caster_cli): abort in-flight revision probes and reconnect timers on teardown.
 - **BREAKING** **FIX**(termui_cast): bump wire protocol to v9 with v8 compatibility and mismatch backoff.

#### `termui_cast_server` - `v0.5.0`

 - **BREAKING** **FIX**(termui_cast): bump wire protocol to v9 with v8 compatibility and mismatch backoff.

#### `termui_caster_cli` - `v0.6.0`

 - **REFACTOR**(caster_cli): promote CasterConnectionMachine to parallel HSM.
 - **FIX**(caster_cli): abort in-flight revision probes and reconnect timers on teardown.
 - **BREAKING** **FIX**(termui_cast): bump wire protocol to v9 with v8 compatibility and mismatch backoff.


## 2026-11-29

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.23.0`](#termui---v0230)
 - [`termui_flutter` - `v0.19.0`](#termui_flutter---v0190)

Packages with other changes:

 - [`termui_recorder` - `v0.10.16`](#termui_recorder---v01016)
 - [`termui_test` - `v0.4.16`](#termui_test---v0416)
 - [`termui_hotreload` - `v0.6.42`](#termui_hotreload---v0642)
 - [`termui_pty` - `v0.17.1`](#termui_pty---v0171)
 - [`termui_tinpot` - `v0.5.14`](#termui_tinpot---v0514)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.16`
 - `termui_test` - `v0.4.16`
 - `termui_hotreload` - `v0.6.42`
 - `termui_pty` - `v0.17.1`
 - `termui_tinpot` - `v0.5.14`

---

#### `termui` - `v0.23.0`

 - **REFACTOR**(termui): consolidate Window and ModalOverlay frame painting and title layout.
 - **REFACTOR**(termui): use guard clause in TextEditingController.value.
 - **PERF**(termui): avoid O(rows^2) selectableRegions scans and per-row clamping.
 - **FIX**(termui): guard zero-width border and corner painting by measured width.
 - **FIX**(text): use graphemeWidth for zero-width graphemes in wrap and truncation.
 - **FIX**(text): split CRLF paragraphs with RegExp(r'\r?\n').
 - **FIX**(text): emit oversized-word chunks sequentially in Text._wrapText.
 - **FIX**(termui): truncate and pad TreeWidget labels by display cell width.
 - **FIX**(termui): clamp selectedIndex in TreeWidgetState.handleKeyEvent.
 - **FIX**(termui): measure and advance InkwellButton labels by display cell width.
 - **FIX**(termui): reserve [x] close button slot in Window title layout and hit-testing.
 - **FIX**(termui): ignore non-left mouse presses in Window and ModalOverlay.
 - **FIX**(trace): clamp negative X dur and extend unclosed B spans to max X end.
 - **FIX**(termui): clamp horizontal border gradient cache index for zero-width borders.
 - **DOCS**(trace): document computeSpans clamping and unclosed B span rules.
 - **DOCS**(termui): document TextEditingController.value clamping and notification.
 - **DOCS**(table): document right-edge clipping and cell viewport behavior.
 - **BREAKING** **FIX**(termui): reconcile collapsed TextSelection offset and line/column.
 - **BREAKING** **FIX**(termui): sanitize negative/inverted constraints in splitRect and MinMaxConstraint.
 - **BREAKING** **FIX**(termui): stabilize SplitPane FlexConstraint/MinMaxConstraint drag and mouse handling.
 - **BREAKING** **FIX**(termui): fix InkwellButton contrast fallback, Color.ansi luminance, and compact rendering.
 - **BREAKING** **FIX**(termui): measure and truncate Window/ModalOverlay titles by display cell width.
 - **BREAKING** **FIX**(termui): clamp TextSelection bounds in TextEditingController.value.
 - **BREAKING** **FIX**(table): clip right-edge overflow, close selected-row gap, and skip plain-text viewports.
 - **BREAKING** **FEAT**(termui): support U+200B and U+00AD line breaks and copy preservation (#562).
 - **BREAKING** **FEAT**(termui): trim trailing spaces and unwrap full-width soft wraps in block selection.

#### `termui_flutter` - `v0.19.0`

 - **BREAKING** **FIX**(termui_flutter,fterm): suspend GPU watchdog while hidden and auto-recover shaders on resume.


## 2026-11-28

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.9.0`](#fterm---v090)
 - [`termui_cast_protocol` - `v0.5.0`](#termui_cast_protocol---v050)
 - [`termui_caster_cli` - `v0.5.0`](#termui_caster_cli---v050)

Packages with other changes:

 - [`termui_cast_server` - `v0.4.3`](#termui_cast_server---v043)
 - [`termui_cast_client_core` - `v0.5.2`](#termui_cast_client_core---v052)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_cast_server` - `v0.4.3`
 - `termui_cast_client_core` - `v0.5.2`

---

#### `fterm` - `v0.9.0`

 - **FIX**(review): serialize async clipboard replies, guard TOCTOU, sanitize OSC 52 selection, and re-check chunked Kitty t=f.
 - **FEAT**(fterm): add Thanks & Contributors overlay.
 - **FEAT**(fterm): update What's New highlights for v0.9.0.
 - **FEAT**(fterm): enable opt-in local Kitty t=f uploads and sync scrollback offsets.
 - **FEAT**(termui_pty,fterm): add System settings for Kitty local media (t=t, t=s).
 - **FEAT**(flutter,fterm): wire live OSC 22 pointer shapes to TerminalSurface.
 - **BREAKING** **FIX**(termui_pty,termui_flutter,termui): support Kitty t=t/t=s media, placement-preserving a=d, and U+10EEEE shorthand runs (#494).
 - **BREAKING** **FEAT**(fterm): add local clipboard and Kitty file medium settings.

#### `termui_cast_protocol` - `v0.5.0`

 - **BREAKING** **FIX**(termui_pty,termui_flutter,termui): support Kitty t=t/t=s media, placement-preserving a=d, and U+10EEEE shorthand runs (#494).

#### `termui_caster_cli` - `v0.5.0`

 - **BREAKING** **FIX**(termui_pty,termui_flutter,termui): support Kitty t=t/t=s media, placement-preserving a=d, and U+10EEEE shorthand runs (#494).


## 2026-11-28

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.22.0`](#termui---v0220)
 - [`termui_flutter` - `v0.18.0`](#termui_flutter---v0180)
 - [`termui_pty` - `v0.17.0`](#termui_pty---v0170)

Packages with other changes:

 - [`pty2` - `v0.10.3`](#pty2---v0103)
 - [`termui_recorder` - `v0.10.15`](#termui_recorder---v01015)
 - [`termui_test` - `v0.4.15`](#termui_test---v0415)
 - [`termui_hotreload` - `v0.6.41`](#termui_hotreload---v0641)
 - [`termui_tinpot` - `v0.5.13`](#termui_tinpot---v0513)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.15`
 - `termui_test` - `v0.4.15`
 - `termui_hotreload` - `v0.6.41`
 - `termui_tinpot` - `v0.5.13`

---

#### `termui` - `v0.22.0`

 - **FIX**(core): address PR #501 review findings for OSC 66 overlay uncover, clearImages, and loading animation resume.
 - **FEAT**(core): serialize Buffer OSC 66 text sizing in ANSI Renderer.
 - **FEAT**(core): add KittyTextSizing, Buffer._textSizing, and Viewport scoping.
 - **FEAT**(core): add KittyPlacement, animation state, and KittyImageRegistry lifecycle.
 - **BREAKING** **FIX**(termui_pty,termui_flutter,termui): support Kitty t=t/t=s media, placement-preserving a=d, and U+10EEEE shorthand runs (#494).
 - **BREAKING** **FEAT**(core): expand MousePointer to all 35 CSS/W3C shapes.

#### `termui_flutter` - `v0.18.0`

 - **REFACTOR**(api): apply API review mitigations.
 - **REFACTOR**(termui_flutter): extract KittyTextureUploadCache and expand test coverage.
 - **FIX**(flutter): address PR #503 review findings for HiDPI Kitty cell offsets and OSC 66 decorations.
 - **FIX**(termui_flutter): decode Kitty PNGs on CPU and defer GPU direct priming.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(termui_flutter): upload RGBA Kitty images directly and evict replaced IDs.
 - **FEAT**(flutter): drive lifecycle-safe Kitty animation timer and pre-decode in TerminalSurface.
 - **FEAT**(flutter): wire 3-pass Kitty quad rendering across Impeller GPU, WebGL2, and ShaderHost.
 - **FEAT**(flutter): render 3-pass Kitty layering and OSC 66 text sizing in TuiAtlasPainter.
 - **FEAT**(flutter): add 3-pass Kitty quads, per-frame cacheSlot, and OSC 66 fallback to GpuAtlasBatch.
 - **FEAT**(flutter): add layered Kitty placement resolver, crop/offset UVs, and OSC 66 row fingerprinting.
 - **FEAT**(flutter,fterm): wire live OSC 22 pointer shapes to TerminalSurface.
 - **FEAT**(fterm): add VS Code-style Command Palette with scrollback jump and search (#486).
 - **FEAT**(termui_flutter): export TerminalSurfaceState and add external iMouse pointer injection (#480).
 - **BREAKING** **FIX**(termui_flutter,termui_pty): align GlyphAtlasController physical cell metrics and notify listeners on combined resize.
 - **BREAKING** **FIX**(termui_flutter,termui_pty): align physical cell metrics, TIOCSWINSZ ordering, and DECSET 2048 resize handling.
 - **BREAKING** **FIX**(termui_pty,termui_flutter,termui): support Kitty t=t/t=s media, placement-preserving a=d, and U+10EEEE shorthand runs (#494).
 - **BREAKING** **FEAT**(termui_flutter,termui_pty): report physical cell pixels and support DECSET 2048 resize notifications.

#### `termui_pty` - `v0.17.0`

 - **FIX**(review): serialize async clipboard replies, guard TOCTOU, sanitize OSC 52 selection, and re-check chunked Kitty t=f.
 - **FIX**(pty): address PR #502 review findings for transparent OSC 66, pending-wrap anchor, and a=f budget/unlink.
 - **FIX**(termui_pty): continue explicit-ID Kitty chunked uploads when a= is repeated.
 - **FEAT**(pty): add live clipboard write/read policies and mutable Kitty t=f.
 - **FEAT**(pty): add safe non-unlinking Kitty t=f regular-file reader.
 - **FEAT**(pty): implement XTGETTCAP, DECRQSS, OSC 66, color stack, and OSC 5522.
 - **FEAT**(pty): retain OSC 66 text sizing in ScrollbackBuffer and TerminalView.
 - **FEAT**(termui_pty,fterm): add System settings for Kitty local media (t=t, t=s).
 - **DOCS**: update termui_pty and termui_shared_examples READMEs for clipboard policies and expanded ktty_probe.
 - **BREAKING** **FIX**(termui_flutter,termui_pty): align GlyphAtlasController physical cell metrics and notify listeners on combined resize.
 - **BREAKING** **FIX**(termui_flutter,termui_pty): align physical cell metrics, TIOCSWINSZ ordering, and DECSET 2048 resize handling.
 - **BREAKING** **FIX**(termui_pty,termui_flutter,termui): support Kitty t=t/t=s media, placement-preserving a=d, and U+10EEEE shorthand runs (#494).
 - **BREAKING** **FEAT**(pty): implement Kitty crop, layering, relative placements, deletes, and animations.
 - **BREAKING** **FEAT**(pty): add TerminalHandler.dcs hook and 96 KiB large-OSC buffer.
 - **BREAKING** **FEAT**(termui_flutter,termui_pty): report physical cell pixels and support DECSET 2048 resize notifications.
 - **BREAKING** **FEAT**(pty): handle OSC 22 pointer shapes and OSC 99 p=? queries.

#### `pty2` - `v0.10.3`

 - **REFACTOR**(api): apply API review mitigations for pty2 writer ownership and contracts.
 - **FIX**(review): add per-isolate CSPRNG nonce to Windows named pipe path - pass 2.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(pty2): offload PTY writes to writer isolate to prevent ConPTY pipe deadlock.
 - **FEAT**(fterm): wire HTTP automation v1 router, OpenAPI spec, ConPTY fix, and sizzle director (#483).
 - **DOCS**(pty2): sync README and architecture guide for async writer isolate.


## 2026-11-27

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.8.1`](#fterm---v081)

---

#### `fterm` - `v0.8.1`

 - **FEAT**(fterm): refresh What's New cards and add minor-release reminder.


## 2026-11-27

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.8.0`](#fterm---v080)

Packages with other changes:

 - [`termui_cast_protocol` - `v0.4.1`](#termui_cast_protocol---v041)
 - [`termui_cast_server` - `v0.4.2`](#termui_cast_server---v042)
 - [`termui_caster_cli` - `v0.4.1`](#termui_caster_cli---v041)
 - [`termui_cast_client_core` - `v0.5.1`](#termui_cast_client_core---v051)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_cast_server` - `v0.4.2`
 - `termui_caster_cli` - `v0.4.1`
 - `termui_cast_client_core` - `v0.5.1`

---

#### `fterm` - `v0.8.0`

 - **FEAT**(fterm): add VS Code-style Command Palette with scrollback jump and search (#486).
 - **FEAT**(fterm): overhaul Settings modal with Blender-style sidebar, panels, and search (#485).
 - **FEAT**(fterm): wire HTTP automation v1 router, OpenAPI spec, ConPTY fix, and sizzle director (#483).
 - **FEAT**(fterm): add loopback HTTP automation server, screen search, and Settings tab (#482).
 - **FEAT**(fterm): add automation driver contracts, CLI flags, and Win32 window bounds (#481).
 - **BREAKING** **REFACTOR**(fterm): unify command, setting, and shortcut descriptors (#487).

#### `termui_cast_protocol` - `v0.4.1`

 - **FIX**(cast_protocol): prevent premature sub.cancel() from leaking Dart 5s WebSocket close timer (#479).


## 2026-11-27

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`pty2` - `v0.10.2`](#pty2---v0102)
 - [`termui_flutter` - `v0.17.1`](#termui_flutter---v0171)
 - [`termui_pty` - `v0.16.3`](#termui_pty---v0163)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_pty` - `v0.16.3`

---

#### `pty2` - `v0.10.2`

 - **FEAT**(fterm): wire HTTP automation v1 router, OpenAPI spec, ConPTY fix, and sizzle director (#483).

#### `termui_flutter` - `v0.17.1`

 - **FEAT**(fterm): add VS Code-style Command Palette with scrollback jump and search (#486).
 - **FEAT**(termui_flutter): export TerminalSurfaceState and add external iMouse pointer injection (#480).


## 2026-11-25

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.7.0`](#fterm---v070)

Packages with other changes:

 - [`termui_cast_server` - `v0.4.1`](#termui_cast_server---v041)

---

#### `fterm` - `v0.7.0`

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

#### `termui_cast_server` - `v0.4.1`

 - **REFACTOR**(api): apply API review mitigations.
 - **REFACTOR**(api): apply API review mitigations.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(termui_cast_server): log bound address and clickable HTTP URL on startup.
 - **FEAT**(cast-server,release): bundle gzip-only fterm WASM viewer with termui_cast_server (#423).


## 2026-11-25

### Changes

---

Packages with breaking changes:

 - [`termui_flutter` - `v0.17.0`](#termui_flutter---v0170)

Packages with other changes:

 - [`termui` - `v0.21.2`](#termui---v0212)
 - [`termui_recorder` - `v0.10.14`](#termui_recorder---v01014)
 - [`termui_test` - `v0.4.14`](#termui_test---v0414)
 - [`termui_hotreload` - `v0.6.40`](#termui_hotreload---v0640)
 - [`termui_pty` - `v0.16.2`](#termui_pty---v0162)
 - [`termui_tinpot` - `v0.5.12`](#termui_tinpot---v0512)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.14`
 - `termui_test` - `v0.4.14`
 - `termui_hotreload` - `v0.6.40`
 - `termui_pty` - `v0.16.2`
 - `termui_tinpot` - `v0.5.12`

---

#### `termui_flutter` - `v0.17.0`

 - **REFACTOR**(termui_flutter): extract _handleDirectSyncOutcome from _renderDirectForPaintImpl.
 - **FIX**(termui_flutter): address all 18 PR #474 review findings (H1-H7, M1-M7, L1-L4).
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(termui_flutter): load fresh ShaderLibrary on reload instead of in-place reinit.
 - **FIX**(termui_flutter): skip failed shader pipelines and stop black priming loops.
 - **FIX**(termui_flutter): target GLSL ES 3.00 in impellerc and bump cache schema.
 - **FEAT**(termui_flutter): add per-shader warmup window to GpuFrameWatchdog.
 - **FEAT**(termui_flutter): track and skip quarantined custom shaders in host.
 - **FEAT**(termui_flutter): wire multi-span diagnostics into impellerc and WebGL2.
 - **FEAT**(termui_flutter): add pure-Dart GLSL diagnostic log parser.
 - **FEAT**(termui_flutter): add static GLSL linter for stage and GPU hazards.
 - **FEAT**(termui_flutter): attach source spans to GLSL shim errors.
 - **FEAT**(termui_flutter): track per-pass shader compile errors.
 - **FEAT**(termui_flutter): add span-annotated shader diagnostics.
 - **FEAT**(termui_flutter): scope watchdog custom shaders by source.
 - **BREAKING** **FEAT**(termui_flutter): add HostShortcutResult and TerminalMetaKeyPolicy to TerminalImeClient (#464).

#### `termui` - `v0.21.2`

 - **REFACTOR**(termui): reduce cognitive complexity in Window and ModalOverlay (#435).
 - **FIX**(termui): address PR #473 review findings for TextField and syntax highlighting.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(termui): default TextEditingController undo coalescing to disabled.
 - **FIX**(termui): prevent FormState.reset() from re-triggering validation and clear edit history (#445).
 - **FEAT**(termui): add reusable syntax TextSpan highlighter library.
 - **FEAT**(termui): add GLSL TextMate grammar with fterm directives.
 - **FEAT**(termui): add multi-line text selection and block deletion to TextField.
 - **FEAT**(termui): add TextField spanBuilder hook for TextSpan styling.
 - **FEAT**(termui): add TextField scroll persistence, insertText, and editing shortcuts.
 - **DOCS**(termui): document TextField selection, spanBuilder, and syntax library.


## 2026-11-24

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`pty2` - `v0.10.1`](#pty2---v0101)
 - [`termui` - `v0.21.1`](#termui---v0211)
 - [`termui_hotreload` - `v0.6.39`](#termui_hotreload---v0639)
 - [`termui_pty` - `v0.16.1`](#termui_pty---v0161)
 - [`termui_flutter` - `v0.16.1`](#termui_flutter---v0161)
 - [`termui_recorder` - `v0.10.13`](#termui_recorder---v01013)
 - [`termui_test` - `v0.4.13`](#termui_test---v0413)
 - [`termui_tinpot` - `v0.5.11`](#termui_tinpot---v0511)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_pty` - `v0.16.1`
 - `termui_flutter` - `v0.16.1`
 - `termui_recorder` - `v0.10.13`
 - `termui_test` - `v0.4.13`
 - `termui_tinpot` - `v0.5.11`

---

#### `pty2` - `v0.10.1`

 - **FIX**(pty2): short-circuit process-group kill to avoid reaper race (#433).

#### `termui` - `v0.21.1`

 - **REFACTOR**(termui): deduplicate shared internal helpers (#428).

#### `termui_hotreload` - `v0.6.39`

 - **REFACTOR**: remove dead declarations found by undead.


## 2026-11-24

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.6.0`](#fterm---v060)
 - [`termui_cast_client_core` - `v0.5.0`](#termui_cast_client_core---v050)
 - [`termui_cast_protocol` - `v0.4.0`](#termui_cast_protocol---v040)
 - [`termui_cast_server` - `v0.4.0`](#termui_cast_server---v040)
 - [`termui_caster_cli` - `v0.4.0`](#termui_caster_cli---v040)

Packages with other changes:

 - There are no other changes in this release.

---

#### `fterm` - `v0.6.0`

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **FEAT**(fterm): add subpath WS, proxy auto-connect, sessionStorage resume, remote spawn UI, and What's New.
 - **FEAT**(fterm): add About-styled Web splash and Nerd Font v3 / COLRv1 emoji fonts.
 - **FEAT**(cast,fterm): persist Cloud Run IAP config and gcloud path override in Connect UI.
 - **FEAT**(fterm): add Ghostty GLSL shaders, GPU Driver picker, Perf HUD, tracing, and What's New.
 - **BREAKING** **FEAT**(cast-protocol): add SpawnSessionFrame, allowSpawn flags, and subpath URI resolution.

#### `termui_cast_client_core` - `v0.5.0`

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **FEAT**(caster-cli,client-core): add multi-PTY shell spawning and client requestSpawnSession.
 - **FEAT**(cast,fterm): persist Cloud Run IAP config and gcloud path override in Connect UI.
 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.

#### `termui_cast_protocol` - `v0.4.0`

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **FEAT**(cast,fterm): persist Cloud Run IAP config and gcloud path override in Connect UI.
 - **BREAKING** **FEAT**(cast-protocol): add SpawnSessionFrame, allowSpawn flags, and subpath URI resolution.
 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.

#### `termui_cast_server` - `v0.4.0`

 - **FEAT**(cast-server): add loopback Host allowlist, static compression, subpath hosting, proxy auth, and spawn routing.
 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.

#### `termui_caster_cli` - `v0.4.0`

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **FEAT**(caster-cli,client-core): add multi-PTY shell spawning and client requestSpawnSession.
 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.


## 2026-11-24

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.21.0`](#termui---v0210)
 - [`termui_flutter` - `v0.16.0`](#termui_flutter---v0160)
 - [`termui_pty` - `v0.16.0`](#termui_pty---v0160)

Packages with other changes:

 - [`termui_recorder` - `v0.10.12`](#termui_recorder---v01012)
 - [`termui_test` - `v0.4.12`](#termui_test---v0412)
 - [`termui_hotreload` - `v0.6.38`](#termui_hotreload---v0638)
 - [`termui_tinpot` - `v0.5.10`](#termui_tinpot---v0510)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.12`
 - `termui_test` - `v0.4.12`
 - `termui_hotreload` - `v0.6.38`
 - `termui_tinpot` - `v0.5.10`

---

#### `termui` - `v0.21.0`

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.

#### `termui_flutter` - `v0.16.0`

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **FIX**(termui_flutter): ignore hidden cursor moves in shader cursor tracking.
 - **BREAKING** **FEAT**(termui_flutter): add direct flutter_gpu/WebGL2 atlas, Ghostty GLSL shim, live iMouse, and built-in presets.

#### `termui_pty` - `v0.16.0`

 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.


## 2026-11-20

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - There are no other changes in this release.

Packages graduated to a stable release (see pre-releases prior to the stable version for changelog entries):

 - `fterm` - `v0.5.0`
 - `termui_cast_client_core` - `v0.4.0`
 - `termui_cast_protocol` - `v0.3.0`
 - `termui_cast_server` - `v0.3.0`
 - `termui_caster_cli` - `v0.3.0`

## 2026-11-20

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.20.2`](#termui---v0202)
 - [`termui_flutter` - `v0.15.2`](#termui_flutter---v0152)
 - [`termui_recorder` - `v0.10.11`](#termui_recorder---v01011)
 - [`termui_test` - `v0.4.11`](#termui_test---v0411)
 - [`termui_hotreload` - `v0.6.37`](#termui_hotreload---v0637)
 - [`termui_pty` - `v0.15.2`](#termui_pty---v0152)
 - [`termui_tinpot` - `v0.5.9`](#termui_tinpot---v059)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.11`
 - `termui_test` - `v0.4.11`
 - `termui_hotreload` - `v0.6.37`
 - `termui_pty` - `v0.15.2`
 - `termui_tinpot` - `v0.5.9`

---

#### `termui` - `v0.20.2`

 - **FEAT**(termui): resolve hard-wrapped URLs and per-row link spans.

#### `termui_flutter` - `v0.15.2`

 - **FEAT**(flutter,fterm): highlight per-row wrapped links and propagate local PTY wraps.


## 2026-11-20

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.20.1`](#termui---v0201)
 - [`termui_flutter` - `v0.15.1`](#termui_flutter---v0151)
 - [`termui_recorder` - `v0.10.10`](#termui_recorder---v01010)
 - [`termui_test` - `v0.4.10`](#termui_test---v0410)
 - [`termui_hotreload` - `v0.6.36`](#termui_hotreload---v0636)
 - [`termui_pty` - `v0.15.1`](#termui_pty---v0151)
 - [`termui_tinpot` - `v0.5.8`](#termui_tinpot---v058)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.10`
 - `termui_test` - `v0.4.10`
 - `termui_hotreload` - `v0.6.36`
 - `termui_pty` - `v0.15.1`
 - `termui_tinpot` - `v0.5.8`

---

#### `termui` - `v0.20.1`

 - **FEAT**(termui): resolve hard-wrapped URLs and per-row link spans.

#### `termui_flutter` - `v0.15.1`

 - **FEAT**(flutter,fterm): highlight per-row wrapped links and propagate local PTY wraps.


## 2026-11-20

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.5.0-dev.1`](#fterm---v050-dev1)

---

#### `fterm` - `v0.5.0-dev.1`

 - **FEAT**(fterm): add blackout and highlight editor for feedback screenshots.
 - **FEAT**(fterm): add guided GitHub feedback modal with opt-in diagnostics.
 - **FEAT**(flutter,fterm): highlight per-row wrapped links and propagate local PTY wraps.


## 2026-11-19

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.5.0-dev.0`](#fterm---v050-dev0)
 - [`termui_cast_client_core` - `v0.4.0-dev.0`](#termui_cast_client_core---v040-dev0)
 - [`termui_cast_protocol` - `v0.3.0-dev.0`](#termui_cast_protocol---v030-dev0)
 - [`termui_cast_server` - `v0.3.0-dev.0`](#termui_cast_server---v030-dev0)
 - [`termui_caster_cli` - `v0.3.0-dev.0`](#termui_caster_cli---v030-dev0)

Packages with other changes:

 - There are no other changes in this release.

---

#### `fterm` - `v0.5.0-dev.0`

 - **BREAKING** **FIX**(termui_pty,termui): encode legacy xterm modifiers and decode double-ESC/SS3 keys.
 - **BREAKING** **FIX**(cast_protocol,fterm,termui_audio): fix WebSocket close timer, upload dispose, and CI test races.
 - **BREAKING** **FIX**(client_core,fterm): reassemble 0x1B Kitty chunks and log share diagnostics.

#### `termui_cast_client_core` - `v0.4.0-dev.0`

 - **BREAKING** **FIX**(client_core,fterm): reassemble 0x1B Kitty chunks and log share diagnostics.

#### `termui_cast_protocol` - `v0.3.0-dev.0`

 - **BREAKING** **FIX**(cast_protocol,fterm,termui_audio): fix WebSocket close timer, upload dispose, and CI test races.
 - **BREAKING** **FEAT**(cast_protocol): add v8 KittyImageChunkFrame (0x1B) wire codec.

#### `termui_cast_server` - `v0.3.0-dev.0`

 - **BREAKING** **FEAT**(cast_server): relay 0x1B Kitty image chunks zero-copy.

#### `termui_caster_cli` - `v0.3.0-dev.0`

 - **BREAKING** **FIX**(cast_protocol,fterm,termui_audio): fix WebSocket close timer, upload dispose, and CI test races.
 - **BREAKING** **FEAT**(caster_cli): stage and pace >4 MiB Kitty textures as 0x1B chunks.


## 2026-11-19

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.20.0`](#termui---v0200)
 - [`termui_audio` - `v0.9.0`](#termui_audio---v090)
 - [`termui_flutter` - `v0.15.0`](#termui_flutter---v0150)
 - [`termui_pty` - `v0.15.0`](#termui_pty---v0150)

Packages with other changes:

 - [`termui_recorder` - `v0.10.9`](#termui_recorder---v0109)
 - [`termui_test` - `v0.4.9`](#termui_test---v049)
 - [`termui_hotreload` - `v0.6.35`](#termui_hotreload---v0635)
 - [`termui_tinpot` - `v0.5.7`](#termui_tinpot---v057)
 - [`termui_audio_flutter` - `v0.5.1`](#termui_audio_flutter---v051)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.9`
 - `termui_test` - `v0.4.9`
 - `termui_hotreload` - `v0.6.35`
 - `termui_tinpot` - `v0.5.7`
 - `termui_audio_flutter` - `v0.5.1`

---

#### `termui` - `v0.20.0`

 - **BREAKING** **FIX**(termui_pty,termui): encode legacy xterm modifiers and decode double-ESC/SS3 keys.

#### `termui_audio` - `v0.9.0`

 - **BREAKING** **FIX**(cast_protocol,fterm,termui_audio): fix WebSocket close timer, upload dispose, and CI test races.

#### `termui_flutter` - `v0.15.0`

 - **BREAKING** **FIX**(termui_pty,termui): encode legacy xterm modifiers and decode double-ESC/SS3 keys.

#### `termui_pty` - `v0.15.0`

 - **BREAKING** **FIX**(termui_pty,termui): encode legacy xterm modifiers and decode double-ESC/SS3 keys.


## 2026-11-18

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.4.0`](#fterm---v040)
 - [`termui_cast_client_core` - `v0.3.0`](#termui_cast_client_core---v030)

Packages with other changes:

 - [`termui_caster_cli` - `v0.2.2`](#termui_caster_cli---v022)

---

#### `fterm` - `v0.4.0`

 - **BREAKING** **FIX**(client_core,fterm): preserve Kitty placeholder IDs across theme contrast and cursors.
 - **BREAKING** **FIX**: replace restricted audio assets and fix POSIX CI test races.
 - **BREAKING** **FEAT**(fterm): add splash About overlay and open-source licenses viewer.
 - **BREAKING** **FEAT**(selection): root scrollback selection and migrate pointer gestures to HSM.

#### `termui_cast_client_core` - `v0.3.0`

 - **BREAKING** **FIX**(client_core,fterm): preserve Kitty placeholder IDs across theme contrast and cursors.

#### `termui_caster_cli` - `v0.2.2`

 - **FIX**(caster_cli): defer revision reconnect during pending upload tasks.


## 2026-11-18

### Changes

---

Packages with breaking changes:

 - [`pty2` - `v0.10.0`](#pty2---v0100)
 - [`termui` - `v0.19.0`](#termui---v0190)
 - [`termui_audio` - `v0.8.0`](#termui_audio---v080)
 - [`termui_audio_flutter` - `v0.5.0`](#termui_audio_flutter---v050)
 - [`termui_flutter` - `v0.14.0`](#termui_flutter---v0140)
 - [`termui_pty` - `v0.14.0`](#termui_pty---v0140)

Packages with other changes:

 - [`termui_recorder` - `v0.10.8`](#termui_recorder---v0108)
 - [`termui_test` - `v0.4.8`](#termui_test---v048)
 - [`termui_hotreload` - `v0.6.34`](#termui_hotreload---v0634)
 - [`termui_tinpot` - `v0.5.6`](#termui_tinpot---v056)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.8`
 - `termui_test` - `v0.4.8`
 - `termui_hotreload` - `v0.6.34`
 - `termui_tinpot` - `v0.5.6`

---

#### `pty2` - `v0.10.0`

 - **BREAKING** **FIX**: replace restricted audio assets and fix POSIX CI test races.

#### `termui` - `v0.19.0`

 - **BREAKING** **FEAT**(termui,termui_flutter): support Color.ansi Kitty IDs and add format constants.
 - **BREAKING** **FEAT**(selection): root scrollback selection and migrate pointer gestures to HSM.

#### `termui_audio` - `v0.8.0`

 - **BREAKING** **FIX**: replace restricted audio assets and fix POSIX CI test races.

#### `termui_audio_flutter` - `v0.5.0`

 - **BREAKING** **FIX**: replace restricted audio assets and fix POSIX CI test races.

#### `termui_flutter` - `v0.14.0`

 - **BREAKING** **FIX**(termui_flutter): preserve overhanging glyphs in atlas and foreground pass.
 - **BREAKING** **FIX**(termui_flutter): clear selection highlight after copying to clipboard.
 - **BREAKING** **FEAT**(termui,termui_flutter): support Color.ansi Kitty IDs and add format constants.
 - **BREAKING** **FEAT**(selection): root scrollback selection and migrate pointer gestures to HSM.

#### `termui_pty` - `v0.14.0`

 - **BREAKING** **FIX**(termui_pty): support kitten icat direct streaming and multi-row Kitty scrolling.


## 2026-11-16

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.3.0`](#fterm---v030)

Packages with other changes:

 - There are no other changes in this release.

---

#### `fterm` - `v0.3.0`

 - **FEAT**(fterm): add portable auto-update engine and single-binary swapper.
 - **DOCS**(fterm): document appBuildName versioning and immutable release flow.
 - **BREAKING** **FIX**(fterm): parallelize local PTY teardown and canonicalize launch file flags.
 - **BREAKING** **FEAT**(fterm): wire auto-update settings controls, badges, and exit hooks.
 - **BREAKING** **BUILD**(fterm): set org.mcdole.fterm bundle IDs and stage immutable release manifests.


## 2026-11-16

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_cast_protocol` - `v0.2.1`](#termui_cast_protocol---v021)
 - [`termui_caster_cli` - `v0.2.1`](#termui_caster_cli---v021)
 - [`termui_cast_server` - `v0.2.1`](#termui_cast_server---v021)
 - [`termui_cast_client_core` - `v0.2.1`](#termui_cast_client_core---v021)
 - [`fterm` - `v0.2.2`](#fterm---v022)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_cast_server` - `v0.2.1`
 - `termui_cast_client_core` - `v0.2.1`
 - `fterm` - `v0.2.2`

---

#### `termui_cast_protocol` - `v0.2.1`

 - **FIX**(cast_protocol): require archive ^4.7.1 and pass throwOnError on inflate.

#### `termui_caster_cli` - `v0.2.1`

 - **FIX**(caster_cli): pause upload idle timer during queued disk tasks.


## 2026-11-16

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_audio_flutter` - `v0.4.1`](#termui_audio_flutter---v041)

---

#### `termui_audio_flutter` - `v0.4.1`

 - **FIX**(termui_audio_flutter): decode native Ogg Opus and Ogg FLAC clips via BufferStream.


## 2026-11-16

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`fterm` - `v0.2.1`](#fterm---v021)

---

#### `fterm` - `v0.2.1`

 - **FEAT**(fterm): add persistent login shell and custom shell overrides.
 - **FEAT**(fterm): add WSLg MediaQuery text scaling, font zoom, and pillNotifier.


## 2026-11-15

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.18.0`](#termui---v0180)

Packages with other changes:

 - [`termui_flutter` - `v0.13.1`](#termui_flutter---v0131)
 - [`termui_recorder` - `v0.10.7`](#termui_recorder---v0107)
 - [`termui_test` - `v0.4.7`](#termui_test---v047)
 - [`termui_hotreload` - `v0.6.33`](#termui_hotreload---v0633)
 - [`termui_pty` - `v0.13.1`](#termui_pty---v0131)
 - [`termui_tinpot` - `v0.5.5`](#termui_tinpot---v055)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.7`
 - `termui_test` - `v0.4.7`
 - `termui_hotreload` - `v0.6.33`
 - `termui_pty` - `v0.13.1`
 - `termui_tinpot` - `v0.5.5`

---

#### `termui` - `v0.18.0`

 - **BREAKING** **FEAT**(form): integrate FormField with FocusNode tree and Form.onSubmit.
 - **BREAKING** **FEAT**(ui): add MouseEventConsumer, non-stealing scope seeding, and TextField click-to-caret.

#### `termui_flutter` - `v0.13.1`

 - **FIX**(termui_flutter): wire terminal mouse tracking and add ASCII atlas lookup table.
 - **FIX**(widget_book): adopt Form focus tree, WCAG cursor contrast, and elapsed ticker delta.


## 2026-11-15

### Changes

---

Packages with breaking changes:

 - [`fterm` - `v0.2.0`](#fterm---v020)
 - [`termui_cast_client_core` - `v0.2.0`](#termui_cast_client_core---v020)
 - [`termui_cast_protocol` - `v0.2.0`](#termui_cast_protocol---v020)
 - [`termui_cast_server` - `v0.2.0`](#termui_cast_server---v020)
 - [`termui_caster_cli` - `v0.2.0`](#termui_caster_cli---v020)

Packages with other changes:

 - There are no other changes in this release.

---

#### `fterm` - `v0.2.0`

 - **FIX**(fterm): download and await ConPTY sidecar on Windows shell launch.
 - **FEAT**(ci,docs): add Melos fterm release prepare workflow and unsigned install docs.
 - **FEAT**(fterm): import fterm desktop mux and WASM web client under apps/fterm.
 - **BREAKING** **FEAT**(fterm): remediate security, performance, lifecycle, and UI defects.

#### `termui_cast_client_core` - `v0.2.0`

 - **FIX**(ci,test): stage ConPTY in Windows E2E tests and widen CLI subprocess startup timeouts.
 - **FEAT**(termui_cast): import protocol, server, caster CLI, and client core under apps/.
 - **BREAKING** **REFACTOR**(cast): remove in-app TLS plumbing and duplicate entrypoints.
 - **BREAKING** **REFACTOR**(client_core): remove unused pure-TUI viewer stack.
 - **BREAKING** **FIX**(cast): harden protocol, relay, caster, and client_core in Wave 1.

#### `termui_cast_protocol` - `v0.2.0`

 - **FIX**(ci,test): stage ConPTY in Windows E2E tests and widen CLI subprocess startup timeouts.
 - **FEAT**(termui_cast): import protocol, server, caster CLI, and client core under apps/.
 - **BREAKING** **REFACTOR**(cast): remove in-app TLS plumbing and duplicate entrypoints.
 - **BREAKING** **FIX**(cast): harden protocol, relay, caster, and client_core in Wave 1.

#### `termui_cast_server` - `v0.2.0`

 - **FEAT**(termui_cast): import protocol, server, caster CLI, and client core under apps/.
 - **BREAKING** **REFACTOR**(cast): remove in-app TLS plumbing and duplicate entrypoints.
 - **BREAKING** **FIX**(cast): harden protocol, relay, caster, and client_core in Wave 1.

#### `termui_caster_cli` - `v0.2.0`

 - **FIX**(ci,test): stage ConPTY in Windows E2E tests and widen CLI subprocess startup timeouts.
 - **FEAT**(termui_cast): import protocol, server, caster CLI, and client core under apps/.
 - **BREAKING** **REFACTOR**(cast): remove in-app TLS plumbing and duplicate entrypoints.
 - **BREAKING** **FIX**(cast): harden protocol, relay, caster, and client_core in Wave 1.


## 2026-11-15

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.17.0`](#termui---v0170)
 - [`termui_flutter` - `v0.13.0`](#termui_flutter---v0130)
 - [`termui_pty` - `v0.13.0`](#termui_pty---v0130)

Packages with other changes:

 - [`termui_recorder` - `v0.10.6`](#termui_recorder---v0106)
 - [`termui_test` - `v0.4.6`](#termui_test---v046)
 - [`termui_hotreload` - `v0.6.32`](#termui_hotreload---v0632)
 - [`termui_tinpot` - `v0.5.4`](#termui_tinpot---v054)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.6`
 - `termui_test` - `v0.4.6`
 - `termui_hotreload` - `v0.6.32`
 - `termui_tinpot` - `v0.5.4`

---

#### `termui` - `v0.17.0`

 - **BREAKING** **FEAT**(termui,termui_flutter): add Buffer.clearMetadata and harden atlas/IME handling.

#### `termui_flutter` - `v0.13.0`

 - **FIX**(flutter): pass FlutterView viewId when attaching TextInput.
 - **BREAKING** **FEAT**(termui,termui_flutter): add Buffer.clearMetadata and harden atlas/IME handling.

#### `termui_pty` - `v0.13.0`

 - **BREAKING** **FIX**(cast): harden protocol, relay, caster, and client_core in Wave 1.


## 2026-11-14

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.16.0`](#termui---v0160)
 - [`termui_audio` - `v0.7.0`](#termui_audio---v070)
 - [`termui_audio_flutter` - `v0.4.0`](#termui_audio_flutter---v040)
 - [`termui_pty` - `v0.12.0`](#termui_pty---v0120)

Packages with other changes:

 - [`termui_flutter` - `v0.12.1`](#termui_flutter---v0121)
 - [`termui_recorder` - `v0.10.5`](#termui_recorder---v0105)
 - [`termui_test` - `v0.4.5`](#termui_test---v045)
 - [`termui_hotreload` - `v0.6.31`](#termui_hotreload---v0631)
 - [`termui_tinpot` - `v0.5.3`](#termui_tinpot---v053)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.5`
 - `termui_test` - `v0.4.5`
 - `termui_hotreload` - `v0.6.31`
 - `termui_tinpot` - `v0.5.3`

---

#### `termui` - `v0.16.0`

 - **BREAKING** **FEAT**(termui,audio,audio_flutter,pty): add APC Float32 waveform queries and watchWaveform.

#### `termui_audio` - `v0.7.0`

 - **BREAKING** **FIX**(audio,audio_flutter,pty): harden stream PCM capacity, transport fades, pitch buses, and wave gate.
 - **BREAKING** **FEAT**(termui,audio,audio_flutter,pty): add APC Float32 waveform queries and watchWaveform.
 - **BREAKING** **FEAT**(audio,pty): add pass-through APC buffer streaming and caster-host loadUrl.
 - **BREAKING** **FEAT**(audio,audio_flutter,pty): add APC mixing buses, 12 DSP filters, and annexed pitch shift.
 - **BREAKING** **FEAT**(audio,pty): add MP3 duration parser, transport/fade APC updates, and Doppler.
 - **BREAKING** **FEAT**(audio,pty): add live APC a=update 3D spatial pan, attenuation, and gain.

#### `termui_audio_flutter` - `v0.4.0`

 - **BREAKING** **FIX**(audio,audio_flutter,pty): harden stream PCM capacity, transport fades, pitch buses, and wave gate.
 - **BREAKING** **FEAT**(termui,audio,audio_flutter,pty): add APC Float32 waveform queries and watchWaveform.
 - **BREAKING** **FEAT**(audio,audio_flutter,pty): add APC mixing buses, 12 DSP filters, and annexed pitch shift.

#### `termui_pty` - `v0.12.0`

 - **BREAKING** **FIX**(audio,audio_flutter,pty): harden stream PCM capacity, transport fades, pitch buses, and wave gate.
 - **BREAKING** **FEAT**(termui,audio,audio_flutter,pty): add APC Float32 waveform queries and watchWaveform.
 - **BREAKING** **FEAT**(audio,pty): add pass-through APC buffer streaming and caster-host loadUrl.
 - **BREAKING** **FEAT**(audio,audio_flutter,pty): add APC mixing buses, 12 DSP filters, and annexed pitch shift.
 - **BREAKING** **FEAT**(audio,pty): add MP3 duration parser, transport/fade APC updates, and Doppler.
 - **BREAKING** **FEAT**(audio,pty): add live APC a=update 3D spatial pan, attenuation, and gain.

#### `termui_flutter` - `v0.12.1`

 - **FIX**(flutter): support macOS Ctrl+RightClick and plain-text links.
 - **FEAT**(flutter): underline hovered links by default and batch style hoveredLinkStyler.


## 2026-11-13

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.15.0`](#termui---v0150)
 - [`termui_audio` - `v0.6.0`](#termui_audio---v060)
 - [`termui_flutter` - `v0.12.0`](#termui_flutter---v0120)
 - [`termui_pty` - `v0.11.0`](#termui_pty---v0110)

Packages with other changes:

 - [`termui_recorder` - `v0.10.4`](#termui_recorder---v0104)
 - [`termui_test` - `v0.4.4`](#termui_test---v044)
 - [`termui_hotreload` - `v0.6.30`](#termui_hotreload---v0630)
 - [`termui_tinpot` - `v0.5.2`](#termui_tinpot---v052)
 - [`termui_audio_flutter` - `v0.3.1`](#termui_audio_flutter---v031)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.4`
 - `termui_test` - `v0.4.4`
 - `termui_hotreload` - `v0.6.30`
 - `termui_tinpot` - `v0.5.2`
 - `termui_audio_flutter` - `v0.3.1`

---

#### `termui` - `v0.15.0`

 - **BREAKING** **FEAT**(termui): add Buffer.hasKittyImages and wide-safe word-drag selection.

#### `termui_audio` - `v0.6.0`

 - **BREAKING** **FIX**(termui_audio): parse Ogg Vorbis/Opus durations, track Clock playhead, and emit stop on zero-duration eviction.
 - **BREAKING** **FEAT**(termui_audio): route CLI createAudioEngine via TERMUI_AUDIO_APC, add loadFile, and parse WAV duration.

#### `termui_flutter` - `v0.12.0`

 - **BREAKING** **PERF**(termui_flutter): sparse background rects, procedural variant aliasing, and paint-time prep.
 - **BREAKING** **FEAT**(termui_flutter): add mouseTracking, Shift selection override, copyOnSelect, and word selection.

#### `termui_pty` - `v0.11.0`

 - **BREAKING** **FIX**(termui_pty): default TERMUI_AUDIO_APC=1 in Pty2RoutedBackend child environment.


## 2026-11-13

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.14.2`](#termui---v0142)
 - [`termui_flutter` - `v0.11.1`](#termui_flutter---v0111)
 - [`termui_pty` - `v0.10.1`](#termui_pty---v0101)
 - [`termui_recorder` - `v0.10.3`](#termui_recorder---v0103)
 - [`termui_test` - `v0.4.3`](#termui_test---v043)
 - [`termui_hotreload` - `v0.6.29`](#termui_hotreload---v0629)
 - [`termui_tinpot` - `v0.5.1`](#termui_tinpot---v051)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.3`
 - `termui_test` - `v0.4.3`
 - `termui_hotreload` - `v0.6.29`
 - `termui_tinpot` - `v0.5.1`

---

#### `termui` - `v0.14.2`

 - **FIX**(termui): bound scoped Kitty registries and cover combining marks in width checks.

#### `termui_flutter` - `v0.11.1`

 - **PERF**(termui_flutter): repaint steady-state buffer updates without widget rebuilds.
 - **PERF**(termui_flutter): support repaint listenable and zero-Record loops in TuiAtlasPainter.
 - **PERF**(termui_flutter): eliminate GlyphAtlas Record lookups and batch missing-glyph updates.

#### `termui_pty` - `v0.10.1`

 - **FIX**(termui_pty): reassemble chunk-split combining marks in VirtualTerminal.


## 2026-11-12

### Changes

---

Packages with breaking changes:

 - [`pty2` - `v0.9.0`](#pty2---v090)
 - [`termui_audio` - `v0.5.0`](#termui_audio---v050)
 - [`termui_audio_flutter` - `v0.3.0`](#termui_audio_flutter---v030)
 - [`termui_flutter` - `v0.11.0`](#termui_flutter---v0110)
 - [`termui_pty` - `v0.10.0`](#termui_pty---v0100)
 - [`termui_tinpot` - `v0.5.0`](#termui_tinpot---v050)

Packages with other changes:

 - There are no other changes in this release.

---

#### `pty2` - `v0.9.0`

 - **BREAKING** **FEAT**(pty2): add reaper shim for SIGCHLD safety and TIOCSWINSZ pixel dimensions.

#### `termui_audio` - `v0.5.0`

 - **DOCS**(termui_audio): fix 3D positional parameters, engine factory docs, and example README.
 - **BREAKING** **FIX**(termui_flutter,examples): drop deprecated flutter/material.dart for Flutter 3.50.
 - **BREAKING** **FEAT**(termui_audio,termui_audio_flutter): fix dart.library.io guard, add setVoicePan, and add ApcAudioEncoder.

#### `termui_audio_flutter` - `v0.3.0`

 - **DOCS**(termui_audio_flutter): replace non-existent TermuiAudioFlutter snippet with FlutterAudioEngine.
 - **BREAKING** **FIX**(termui_flutter,examples): drop deprecated flutter/material.dart for Flutter 3.50.
 - **BREAKING** **FEAT**(termui_audio,termui_audio_flutter): fix dart.library.io guard, add setVoicePan, and add ApcAudioEncoder.

#### `termui_flutter` - `v0.11.0`

 - **FEAT**(termui_flutter): extract GlyphAtlasController, TerminalImeClient, and TerminalSurface.
 - **BREAKING** **FIX**(termui_flutter,examples): drop deprecated flutter/material.dart for Flutter 3.50.

#### `termui_pty` - `v0.10.0`

 - **FEAT**(termui_pty): add BEL callback, audio APC parser, TerminalPort, and PtyRouter.
 - **BREAKING** **FEAT**(pty2): add reaper shim for SIGCHLD safety and TIOCSWINSZ pixel dimensions.

#### `termui_tinpot` - `v0.5.0`

 - **BREAKING** **FIX**(termui_flutter,examples): drop deprecated flutter/material.dart for Flutter 3.50.


## 2026-11-11

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.14.1`](#termui---v0141)
 - [`termui_flutter` - `v0.10.3`](#termui_flutter---v0103)
 - [`termui_pty` - `v0.9.1`](#termui_pty---v091)
 - [`termui_recorder` - `v0.10.2`](#termui_recorder---v0102)
 - [`termui_test` - `v0.4.2`](#termui_test---v042)
 - [`termui_hotreload` - `v0.6.28`](#termui_hotreload---v0628)
 - [`termui_tinpot` - `v0.4.2`](#termui_tinpot---v042)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.10.2`
 - `termui_test` - `v0.4.2`
 - `termui_hotreload` - `v0.6.28`
 - `termui_tinpot` - `v0.4.2`

---

#### `termui` - `v0.14.1`

 - **FEAT**(termui): support Color.ansi and barrierColor in DimmerEffect and DimmingBarrier.
 - **FEAT**(termui): support Color.ansi in Buffer, Compositor, and Renderer.
 - **FEAT**(termui): add TerminalColorTheme presets and OKLab contrast solver.
 - **FEAT**(termui): add Color.ansi indexed palette tokens and SGR helpers.
 - **FEAT**(termui): add SceneManager.enableDebugToggleKey and gate managed PromptRunner.

#### `termui_flutter` - `v0.10.3`

 - **FIX**(termui_flutter): normalize Ctrl+letter keys while preserving AltGr and shiftedCodepoint.
 - **FEAT**(termui_flutter): plumb TerminalColorTheme, default colors, and faintOpacity into TuiAtlasPainter.

#### `termui_pty` - `v0.9.1`

 - **FIX**(termui_pty): normalize C0 and CapsLock control keys in InputEncoder.
 - **FEAT**(termui_pty): add emitIndexedColors and OSC 4/10-12/?996n/?2031 queries.


## 2026-11-10

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.14.0`](#termui---v0140)
 - [`termui_pty` - `v0.9.0`](#termui_pty---v090)

Packages with other changes:

 - [`pty2` - `v0.8.1`](#pty2---v081)
 - [`termui_flutter` - `v0.10.2`](#termui_flutter---v0102)
 - [`termui_recorder` - `v0.10.1`](#termui_recorder---v0101)
 - [`termui_tinpot` - `v0.4.1`](#termui_tinpot---v041)
 - [`termui_test` - `v0.4.1`](#termui_test---v041)
 - [`termui_hotreload` - `v0.6.27`](#termui_hotreload---v0627)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_test` - `v0.4.1`
 - `termui_hotreload` - `v0.6.27`

---

#### `termui` - `v0.14.0`

 - **FIX**(termui,termui_pty): validate Kitty PNG IHDR bounds and track registry revision.
 - **FIX**(termui): delegate intrinsic sizing in LayoutBuilder and SizedBox.expand.
 - **FIX**(termui): refactor scroll_input_demo onto PromptRunner and add integration test.
 - **FIX**(termui): use official drag-and-drop widgets and remove log file side effect in drag_drop_demo.
 - **FEAT**(termui): support virtual scrollback selection and OSC 8 link spans.
 - **FEAT**(termui): add region-aware TerminalSelectionController and Viewport selectable regions.
 - **FEAT**(termui): add OSC 8 hyperlink support and extended SGR round-tripping in fromAnsi.
 - **FEAT**(termui): add KittyImage widget and U+10EEEE Unicode placeholder rendering.
 - **FEAT**(termui): support Overline, UnderlineStyle variants, and SGR 58 underlineColor.
 - **DOCS**(termui): fix broken container links and document all 12 examples.
 - **DOCS**(termui): update widget taxonomy, compositor effects, and termui_trace docs.
 - **BREAKING** **FEAT**(termui): support Kitty Keyboard protocol, streaming APC responses, and SGR-Pixels mouse events.

#### `termui_pty` - `v0.9.0`

 - **FIX**(termui,termui_pty): validate Kitty PNG IHDR bounds and track registry revision.
 - **FIX**(termui_pty): guard PseudoTerminalView against PTY subscription during intrinsic measurement.
 - **FEAT**(termui_pty): add scrollback viewport navigation and OSC 133 jumpToPrompt.
 - **FEAT**(termui_pty): support Kitty Keyboard, synchronized output, extended queries, OSC 9/99, and SGR-Pixels.
 - **FEAT**(termui_pty): parse SGR 4:x underline variants, overline, SGR 58/59 underline color, and OSC 8.
 - **FEAT**(termui_pty): support OSC 7 working directory and OSC 133 shell integration.
 - **FEAT**(termui_pty): support OSC 0/1/2 window titles and XTWINOPS 22t/23t title stack.
 - **DOCS**(termui_pty): replace invalid runApp and testWidgets snippets with PromptRunner and TerminalTester.
 - **BREAKING** **FEAT**(termui_pty): support Kitty Graphics APC ingestion and placements.

#### `pty2` - `v0.8.1`

 - **FIX**(pty2): fall back to gcc on Linux and suppress Visual Studio warning.
 - **DOCS**(pty2): update installation snippet version to ^0.8.0.

#### `termui_flutter` - `v0.10.2`

 - **FEAT**(termui_flutter): add selection/link delegation, exact cell metrics, and KTTY guards.
 - **FEAT**(termui_flutter): allow mailto URLs in external link launcher.
 - **FEAT**(example-flutter): add VirtualTerminal-wrapped KTTY probe demo.
 - **FEAT**(termui_flutter): add multi-style GlyphAtlas, ligatures, Kitty keyboard, and SGR-Pixels.
 - **FEAT**(termui_flutter): integrate TerminalSelectionController into Terminal and TuiAtlasPainter.
 - **FEAT**(example_flutter): add Kitty Protocol demo tab to termui_flutter example.
 - **FEAT**(termui_flutter): support Ctrl+click OSC 8 URLs, region/box selection, and GPU KittyImage caching.
 - **FEAT**(termui_flutter): render extended SGR styles and KittyImage U+10EEEE placeholder tiles.
 - **DOCS**(termui_flutter): update Terminal constructor, 3-pass painter, and example README.

#### `termui_recorder` - `v0.10.1`

 - **FEAT**(termui): add OSC 8 hyperlink support and extended SGR round-tripping in fromAnsi.
 - **DOCS**(termui_recorder): document termui_play CLI and remove unimplemented PNG claims.

#### `termui_tinpot` - `v0.4.1`

 - **FEAT**(termui_tinpot): add enableKittyPassthrough option to TermuiTinpot.
 - **DOCS**(termui_tinpot): fix convertBuffer snippet and document CLI and DIN99d options.


## 2026-11-06

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_pty` - `v0.8.3`](#termui_pty---v083)

---

#### `termui_pty` - `v0.8.3`

 - **FIX**(termui_pty): support SGR 6/21 and DECSED/DECSEL selective erase.
 - **FIX**(termui_pty): reset cursorX on IL/DL, guard CSI T/u, and support HPR/VPR.
 - **FIX**(termui_pty): support REP (CSI b) repeat preceding graphic character.
 - **FIX**(termui_pty): support CHT (CSI I) and CBT (CSI Z) tab-stop cursor motion.
 - **FEAT**(termui_pty): track independent mouse modes, focus reporting (?1004), and DECSCUSR.
 - **FEAT**(termui_pty): support custom tab stops via HTS (ESC H), TBC (CSI g), and DECST8C.
 - **FEAT**(termui_pty): answer DSR, CPR, DA1, DA2, DECRQM, and XTWINOPS 18t queries via onReply.
 - **FEAT**(termui_pty): track DECSET 2026 synchronizedOutput and 2027 graphemeClusterMode.
 - **FEAT**(termui_pty): support DEC Special Graphics G0/G1 charsets and SO/SI.
 - **FEAT**(termui_pty): clamp CUU/CUD/CNL/CPL at scroll margins and support DECOM (?6h/l).
 - **FEAT**(termui_pty): support ANSI IRM insert/replace mode (CSI 4 h/l).


## 2026-11-04

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_pty` - `v0.8.2`](#termui_pty---v082)

---

#### `termui_pty` - `v0.8.2`

 - **FIX**(termui_pty): preserve non-blank rows below cursorY on height shrink.
 - **FIX**(termui_pty): consume DCS/SOS/PM/APC control strings and unwrap tmux OSC passthrough.


## 2026-11-04

### Changes

---

Packages with breaking changes:

 - [`pty2` - `v0.8.0`](#pty2---v080)

Packages with other changes:

 - [`termui_pty` - `v0.8.1`](#termui_pty---v081)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_pty` - `v0.8.1`

---

#### `pty2` - `v0.8.0`

 - **FEAT**(pty2): add opt-in ConPTY NuGet download and ensureConPtyReady.
 - **FEAT**(pty2): add ConPTY NuGet ZIP extraction and installConPty.
 - **FEAT**(pty2): resolve SHA-256-verified ConPTY pair from per-user cache.
 - **BREAKING** **FEAT**(pty2): load side-by-side conpty.dll and OpenConsole.exe on Windows.


## 2026-11-03

### Changes

---

Packages with breaking changes:

 - [`termui_pty` - `v0.8.0`](#termui_pty---v080)

Packages with other changes:

 - [`termui_flutter` - `v0.10.1`](#termui_flutter---v0101)

---

#### `termui_pty` - `v0.8.0`

 - **FEAT**(termui_pty): integrate primary scrollback and row wrap tracking in VirtualTerminal.
 - **FEAT**(termui_pty): add ScrollbackBuffer ring data structure.
 - **FEAT**(termui_pty): add non-SGR X10 mouse encoding and wire TerminalView modes.
 - **FEAT**(termui_pty): track DECCKM/DECSET 1007 modes and encode alternate scroll.
 - **BREAKING** **FIX**(termui_pty): consume SGR 58 underline colors and parse colon subparameters.

#### `termui_flutter` - `v0.10.1`

 - **FIX**(termui_flutter): quantize trackpad scroll deltas and ignore zero-dy swipes.


## 2026-11-02

### Changes

---

Packages with breaking changes:

 - [`pty2` - `v0.7.0`](#pty2---v070)
 - [`termui` - `v0.13.0`](#termui---v0130)
 - [`termui_audio` - `v0.4.0`](#termui_audio---v040)
 - [`termui_audio_flutter` - `v0.2.0`](#termui_audio_flutter---v020)
 - [`termui_flutter` - `v0.10.0`](#termui_flutter---v0100)
 - [`termui_pty` - `v0.7.0`](#termui_pty---v070)
 - [`termui_recorder` - `v0.10.0`](#termui_recorder---v0100)
 - [`termui_test` - `v0.4.0`](#termui_test---v040)
 - [`termui_tinpot` - `v0.4.0`](#termui_tinpot---v040)

Packages with other changes:

 - [`termui_hotreload` - `v0.6.26`](#termui_hotreload---v0626)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_hotreload` - `v0.6.26`

---

#### `pty2` - `v0.7.0`

 - **BREAKING** **FIX**(pty2): harden native handle lifecycle, quoting, and isolate fd management.

#### `termui` - `v0.13.0`

 - **FIX**(termui): consolidate static Buffer ANSI codec, wide graphemes, and compositor safety.
 - **FIX**(termui): validate CSI parsing bounds, add Alt fallbacks, and harden raw mode cleanup.
 - **FIX**(termui): replace Windows console polling with event-driven reader session.
 - **FIX**(termui): decode Windows console INPUT_RECORD batches into UTF-8.
 - **FIX**(termui): disable QuickEdit and restore extended flags in Windows raw mode.
 - **FEAT**(termui): add OSC 52 clipboard API and reply parsing.
 - **DOCS**(termui): restore dartdoc comments across core layout and interactive widgets.
 - **BREAKING** **FIX**(termui): fix AnimatedButton constness and refactor widget complexity.
 - **BREAKING** **FIX**(termui): support web-safe trace viewer models, bounded gzip, and isolate tracer protection.
 - **BREAKING** **FIX**(termui): start raw input lazily behind Terminal.openInputStream.
 - **BREAKING** **FEAT**(termui): route PasteEvent through SceneManager and SceneRenderer.
 - **BREAKING** **FEAT**(audio): split pure-Dart termui_audio and termui_audio_flutter package.

#### `termui_audio` - `v0.4.0`

 - **BREAKING** **FEAT**(audio): split pure-Dart termui_audio and termui_audio_flutter package.

#### `termui_audio_flutter` - `v0.2.0`

 - **BREAKING** **FEAT**(audio): split pure-Dart termui_audio and termui_audio_flutter package.

#### `termui_flutter` - `v0.10.0`

 - **BREAKING** **FIX**(termui_flutter): refactor painter complexity, validate file paths, and update TUI player.
 - **BREAKING** **FEAT**(termui_flutter): bridge system clipboard and paste shortcuts.

#### `termui_pty` - `v0.7.0`

 - **BREAKING** **FIX**(termui_pty): handle wide graphemes, bounds, and lifecycle in VirtualTerminal.
 - **BREAKING** **FEAT**(termui_pty): parse OSC 52 clipboard writes and bound OSC buffer.
 - **BREAKING** **FEAT**(termui_pty): add DECSET 2004 bracketed paste and Meta key guard.

#### `termui_recorder` - `v0.10.0`

 - **BREAKING** **FIX**(termui_recorder): consolidate ANSI screenshot parser, sanitize asciicast player, and harden CLI.

#### `termui_test` - `v0.4.0`

 - **BREAKING** **FEAT**(audio): split pure-Dart termui_audio and termui_audio_flutter package.

#### `termui_tinpot` - `v0.4.0`

 - **BREAKING** **FIX**(termui_tinpot): refactor quantizer complexity, validate CLI dimensions, and offload processing via compute.


## 2026-11-01

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.9.1`](#termui_flutter---v091)
 - [`termui_pty` - `v0.6.1`](#termui_pty---v061)
 - [`termui_tinpot` - `v0.3.11`](#termui_tinpot---v0311)

---

#### `termui_flutter` - `v0.9.1`

 - **FIX**(examples): remove corrupt 404 HTML NotoSansBraille-Regular.ttf asset.

#### `termui_pty` - `v0.6.1`

 - **FEAT**(termui_pty): encode Shift+Tab, C0 punctuation, and mouse bounds in InputEncoder.

#### `termui_tinpot` - `v0.3.11`

 - **FIX**(examples): remove corrupt 404 HTML NotoSansBraille-Regular.ttf asset.


## 2026-11-01

### Changes

---

Packages with breaking changes:

 - [`pty2` - `v0.6.0`](#pty2---v060)
 - [`termui` - `v0.12.0`](#termui---v0120)
 - [`termui_audio` - `v0.3.0`](#termui_audio---v030)
 - [`termui_flutter` - `v0.9.0`](#termui_flutter---v090)
 - [`termui_pty` - `v0.6.0`](#termui_pty---v060)
 - [`termui_recorder` - `v0.9.0`](#termui_recorder---v090)
 - [`termui_test` - `v0.3.0`](#termui_test---v030)

Packages with other changes:

 - [`termui_hotreload` - `v0.6.25`](#termui_hotreload---v0625)
 - [`termui_tinpot` - `v0.3.10`](#termui_tinpot---v0310)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_hotreload` - `v0.6.25`
 - `termui_tinpot` - `v0.3.10`

---

#### `pty2` - `v0.6.0`

 - **BREAKING** **REFACTOR**: replace `dynamic` and raw types across workspace packages.
 - **BREAKING** **FIX**(pty2): spawn Unix PTYs in C native asset to stop fork deadlocks.

#### `termui` - `v0.12.0`

 - **REFACTOR**(termui): remove `dynamic` casts and raw types in examples and tests.
 - **BREAKING** **REFACTOR**(termui): replace `dynamic` with `Object?` across core library.
 - **BREAKING** **FIX**(core): cancel dismissible showDialog on Escape and keep barrier unfocused.
 - **BREAKING** **FIX**(core): preserve modal focus and cancel pointer capture on mouse press.
 - **BREAKING** **FIX**(buffer): replace stale cell colors on unstyled writes and BCE erases.
 - **BREAKING** **FIX**(pty2): spawn Unix PTYs in C native asset to stop fork deadlocks.
 - **BREAKING** **FEAT**(termui): add TextField.obscureText and redact character traces.

#### `termui_audio` - `v0.3.0`

 - **BREAKING** **REFACTOR**: replace `dynamic` and raw types across workspace packages.

#### `termui_flutter` - `v0.9.0`

 - **BREAKING** **REFACTOR**: replace `dynamic` and raw types across workspace packages.
 - **BREAKING** **FIX**(pty2): spawn Unix PTYs in C native asset to stop fork deadlocks.

#### `termui_pty` - `v0.6.0`

 - **FIX**(pty): decompose VirtualTerminal helpers and fix SGR 5/25 and 38/48.
 - **FIX**(pty): support RIS/DECSTR resets, DECSC/DECRC, CHA/VPA/ECH, and CSI intermediate guards.
 - **FEAT**(pty): add DECSTBM scroll regions and line/character editing.
 - **BREAKING** **REFACTOR**: replace `dynamic` and raw types across workspace packages.
 - **BREAKING** **FIX**(buffer): replace stale cell colors on unstyled writes and BCE erases.
 - **BREAKING** **FEAT**(pty): add alternate screen buffers (?47, ?1047, ?1048, ?1049).
 - **BREAKING** **FEAT**(pty): add DECTCEM (?25), DECAWM (?7), and right-margin wrap fixes.

#### `termui_recorder` - `v0.9.0`

 - **BREAKING** **REFACTOR**: replace `dynamic` and raw types across workspace packages.
 - **BREAKING** **FIX**(buffer): replace stale cell colors on unstyled writes and BCE erases.

#### `termui_test` - `v0.3.0`

 - **BREAKING** **REFACTOR**: replace `dynamic` and raw types across workspace packages.


## 2026-10-22

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.11.0`](#termui---v0110)
 - [`termui_pty` - `v0.5.0`](#termui_pty---v050)

Packages with other changes:

 - [`termui_flutter` - `v0.8.8`](#termui_flutter---v088)
 - [`termui_recorder` - `v0.8.1`](#termui_recorder---v081)
 - [`termui_test` - `v0.2.23`](#termui_test---v0223)
 - [`termui_hotreload` - `v0.6.24`](#termui_hotreload---v0624)
 - [`termui_audio` - `v0.2.1`](#termui_audio---v021)
 - [`termui_tinpot` - `v0.3.9`](#termui_tinpot---v039)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.8.8`
 - `termui_recorder` - `v0.8.1`
 - `termui_test` - `v0.2.23`
 - `termui_hotreload` - `v0.6.24`
 - `termui_audio` - `v0.2.1`
 - `termui_tinpot` - `v0.3.9`

---

#### `termui` - `v0.11.0`

 - **BREAKING** **FIX**(core): isolate SceneManager layer focus and synchronously unmount on PromptRunner.abort.

#### `termui_pty` - `v0.5.0`

 - **BREAKING** **FIX**(pty): complete enclosing PromptScope when PTY process exits.


## 2026-10-21

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.10.0`](#termui---v0100)
 - [`termui_audio` - `v0.2.0`](#termui_audio---v020)
 - [`termui_pty` - `v0.4.0`](#termui_pty---v040)
 - [`termui_recorder` - `v0.8.0`](#termui_recorder---v080)

Packages with other changes:

 - [`pty2` - `v0.5.7`](#pty2---v057)
 - [`termui_flutter` - `v0.8.7`](#termui_flutter---v087)
 - [`termui_test` - `v0.2.22`](#termui_test---v0222)
 - [`termui_tinpot` - `v0.3.8`](#termui_tinpot---v038)
 - [`termui_hotreload` - `v0.6.23`](#termui_hotreload---v0623)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_hotreload` - `v0.6.23`

---

#### `termui` - `v0.10.0`

 - **FIX**(animation): offset effect painting by area origin and guard ticker setState.
 - **FIX**(layout): apply minimum constraints in Row and Column, preserve scroll effects, and guard SplitPane.
 - **FIX**(overlay): guard empty DropdownButton and PopupMenuButton items and handle clicks.
 - **FIX**(core): deduplicate key bubbling and forward paste events in SceneManager.
 - **FIX**(buffer): clip wide graphemes, guard truncated SGR, and route Canvas through Viewport.
 - **FIX**(core): reconcile child elements with Widget.canUpdate instead of runtimeType.
 - **FIX**(terminal): decode multi-byte UTF-8 input, advance Alt+[, and parse CSI R.
 - **BREAKING** **TEST**(termui): remove hardcoded GENERATE_GOLDENS environment overrides.
 - **BREAKING** **REFACTOR**(examples): move shared example runners and tests to termui_shared_examples.
 - **BREAKING** **FIX**(widgets): fix Sparkline 1-row gradient, TabPanel unmount, and widget state guards.
 - **BREAKING** **FIX**(compositor): occlude lower-layer foregrounds and modifiers under opaque spaces.
 - **BREAKING** **FIX**(focus): detach children on dispose and preserve external FocusNodes.
 - **BREAKING** **FIX**(core): notify InheritedWidget dependents, fix unmount order, and guard intrinsics.
 - **BREAKING** **FIX**(trace): preserve complete-event duration, remove debug I/O, and fix RingBuffer.
 - **BREAKING** **FIX**(perf): use background isolate for file sink and guard close.
 - **BREAKING** **FIX**(terminal): fix Linux TermIOS struct ABI, c_ispeed restore, and Windows bitmask.

#### `termui_audio` - `v0.2.0`

 - **BREAKING** **FIX**(termui_audio): fix stream format, FFI pointer leaks, and C++ player bugs.

#### `termui_pty` - `v0.4.0`

 - **FIX**(termui_pty): decode streaming UTF-8, keep CSI params, and cancel timer.
 - **BREAKING** **REFACTOR**(examples): move shared example runners and tests to termui_shared_examples.

#### `termui_recorder` - `v0.8.0`

 - **BREAKING** **FIX**(termui_recorder): drop runtime test dependency and fix ANSI width and resize delay.

#### `pty2` - `v0.5.7`

 - **FIX**(pty2): release ConPTY handles and OVERLAPPED buffers on kill.
 - **FIX**(pty2): remove parent syscalls, close ptm on exit, and finish partial writes.
 - **FIX**(pty2): eliminate cross-isolate heap corruption and refactor unix spawn helpers.

#### `termui_flutter` - `v0.8.7`

 - **FIX**(termui_flutter): dispose GPU atlas resources, add white tile, and guard bounds.

#### `termui_test` - `v0.2.22`

 - **FIX**(termui_test): match multiline text, track virtual time, and unmount on exit.

#### `termui_tinpot` - `v0.3.8`

 - **FIX**(termui_tinpot): clamp cell bounds, simplify inner loop, and rename benchmark.


## 2026-09-30

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`pty2` - `v0.5.6`](#pty2---v056)
 - [`termui` - `v0.9.5`](#termui---v095)
 - [`termui_audio` - `v0.1.13`](#termui_audio---v0113)
 - [`termui_flutter` - `v0.8.6`](#termui_flutter---v086)
 - [`termui_pty` - `v0.3.19`](#termui_pty---v0319)
 - [`termui_recorder` - `v0.7.7`](#termui_recorder---v077)
 - [`termui_test` - `v0.2.21`](#termui_test---v0221)
 - [`termui_hotreload` - `v0.6.22`](#termui_hotreload---v0622)
 - [`termui_tinpot` - `v0.3.7`](#termui_tinpot---v037)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_pty` - `v0.3.19`
 - `termui_recorder` - `v0.7.7`
 - `termui_test` - `v0.2.21`
 - `termui_hotreload` - `v0.6.22`
 - `termui_tinpot` - `v0.3.7`

---

#### `pty2` - `v0.5.6`

 - **FIX**(pty2): resolve unix reader isolate hang on process exit.

#### `termui` - `v0.9.5`

 - **FIX**(testing): eliminate naked waits and migrate time sources to package:clock.

#### `termui_audio` - `v0.1.13`

 - **FIX**(testing): eliminate naked waits and migrate time sources to package:clock.

#### `termui_flutter` - `v0.8.6`

 - **FIX**(testing): eliminate naked waits and migrate time sources to package:clock.


## 2026-09-28

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`pty2` - `v0.5.5`](#pty2---v055)
 - [`termui_recorder` - `v0.7.6`](#termui_recorder---v076)
 - [`termui_pty` - `v0.3.18`](#termui_pty---v0318)
 - [`termui_test` - `v0.2.20`](#termui_test---v0220)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_pty` - `v0.3.18`
 - `termui_test` - `v0.2.20`

---

#### `pty2` - `v0.5.5`

 - **FIX**(pty2): prevent premature handle closure and output loss on process exit.

#### `termui_recorder` - `v0.7.6`

 - **FIX**(clocks): use package:clock in asciicast_player.dart.


## 2026-09-27

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_audio` - `v0.1.12`](#termui_audio---v0112)

---

#### `termui_audio` - `v0.1.12`

 - **FIX**(audio): dynamically attach PitchShiftFilter to active voices and bypass at 1.0x.
 - **FIX**(audio): route Opus streams to BufferStream and optimize format sniffing.
 - **FIX**(audio): forward paused parameter in CliAudioEngine.play.
 - **FEAT**(audio): add chunk & buffer streaming, pitch-preserved speed, and playhead streams.


## 2026-09-25

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_recorder` - `v0.7.5`](#termui_recorder---v075)
 - [`termui_tinpot` - `v0.3.6`](#termui_tinpot---v036)
 - [`termui_test` - `v0.2.19`](#termui_test---v0219)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_test` - `v0.2.19`

---

#### `termui_recorder` - `v0.7.5`

 - **FIX**(tinpot): use `Modifier.none` for non-transparent quantized cells.

#### `termui_tinpot` - `v0.3.6`

 - **FIX**(tinpot): use `Modifier.none` for non-transparent quantized cells.


## 2026-09-23

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.9.4`](#termui---v094)
 - [`termui_flutter` - `v0.8.5`](#termui_flutter---v085)
 - [`termui_recorder` - `v0.7.4`](#termui_recorder---v074)
 - [`termui_test` - `v0.2.18`](#termui_test---v0218)
 - [`termui_hotreload` - `v0.6.21`](#termui_hotreload---v0621)
 - [`termui_pty` - `v0.3.17`](#termui_pty---v0317)
 - [`termui_audio` - `v0.1.11`](#termui_audio---v0111)
 - [`termui_tinpot` - `v0.3.5`](#termui_tinpot---v035)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.8.5`
 - `termui_recorder` - `v0.7.4`
 - `termui_test` - `v0.2.18`
 - `termui_hotreload` - `v0.6.21`
 - `termui_pty` - `v0.3.17`
 - `termui_audio` - `v0.1.11`
 - `termui_tinpot` - `v0.3.5`

---

#### `termui` - `v0.9.4`

 - **FIX**(wide characters): zerowidth, wide, etc.


## 2026-09-18

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.9.3`](#termui---v093)
 - [`termui_audio` - `v0.1.10`](#termui_audio---v0110)
 - [`termui_flutter` - `v0.8.4`](#termui_flutter---v084)
 - [`termui_recorder` - `v0.7.3`](#termui_recorder---v073)
 - [`termui_test` - `v0.2.17`](#termui_test---v0217)
 - [`termui_hotreload` - `v0.6.20`](#termui_hotreload---v0620)
 - [`termui_pty` - `v0.3.16`](#termui_pty---v0316)
 - [`termui_tinpot` - `v0.3.4`](#termui_tinpot---v034)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.8.4`
 - `termui_recorder` - `v0.7.3`
 - `termui_test` - `v0.2.17`
 - `termui_hotreload` - `v0.6.20`
 - `termui_pty` - `v0.3.16`
 - `termui_tinpot` - `v0.3.4`

---

#### `termui` - `v0.9.3`

 - **FIX**(buffer): support wide BMP emojis and variation selectors.

#### `termui_audio` - `v0.1.10`

 - **FIX**(buffer): support wide BMP emojis and variation selectors.


## 2026-08-30

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`pty2` - `v0.5.4`](#pty2---v054)
 - [`termui` - `v0.9.2`](#termui---v092)
 - [`termui_audio` - `v0.1.9`](#termui_audio---v019)
 - [`termui_flutter` - `v0.8.3`](#termui_flutter---v083)
 - [`termui_hotreload` - `v0.6.19`](#termui_hotreload---v0619)
 - [`termui_pty` - `v0.3.15`](#termui_pty---v0315)
 - [`termui_recorder` - `v0.7.2`](#termui_recorder---v072)
 - [`termui_test` - `v0.2.16`](#termui_test---v0216)
 - [`termui_tinpot` - `v0.3.3`](#termui_tinpot---v033)

---

#### `pty2` - `v0.5.4`

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

#### `termui` - `v0.9.2`

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

#### `termui_audio` - `v0.1.9`

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

#### `termui_flutter` - `v0.8.3`

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

#### `termui_hotreload` - `v0.6.19`

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

#### `termui_pty` - `v0.3.15`

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

#### `termui_recorder` - `v0.7.2`

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

#### `termui_test` - `v0.2.16`

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

#### `termui_tinpot` - `v0.3.3`

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.


## 2026-08-12

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.9.1`](#termui---v091)
 - [`termui_tinpot` - `v0.3.2`](#termui_tinpot---v032)
 - [`termui_flutter` - `v0.8.2`](#termui_flutter---v082)
 - [`termui_recorder` - `v0.7.1`](#termui_recorder---v071)
 - [`termui_test` - `v0.2.15`](#termui_test---v0215)
 - [`termui_hotreload` - `v0.6.18`](#termui_hotreload---v0618)
 - [`termui_pty` - `v0.3.14`](#termui_pty---v0314)
 - [`termui_audio` - `v0.1.8`](#termui_audio---v018)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.8.2`
 - `termui_recorder` - `v0.7.1`
 - `termui_test` - `v0.2.15`
 - `termui_hotreload` - `v0.6.18`
 - `termui_pty` - `v0.3.14`
 - `termui_audio` - `v0.1.8`

---

#### `termui` - `v0.9.1`

 - **FIX**(core): resolve rendering bottlenecks and grapheme ghosting.
 - **FIX**(core): fix wide grapheme clipping.
 - **FIX**(core): Correct blendColor arguments and fgOccluded logic in Compositor and fix layer test buffer sizing.
 - **FIX**(core): optimize compositing and remove text_field render allocation.
 - **FIX**(layout): correctly calculate DecoratedBox intrinsic dimensions.

#### `termui_tinpot` - `v0.3.2`

 - **FIX**(core): resolve rendering bottlenecks and grapheme ghosting.
 - **FEAT**(tinpot): add multi-byte sub-pixel mapping symbols.
 - **FEAT**(cli): add --background flag for alpha compositing.


## 2026-08-08

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.8.1`](#termui_flutter---v081)
 - [`termui_tinpot` - `v0.3.1`](#termui_tinpot---v031)

---

#### `termui_flutter` - `v0.8.1`

 - **PERF**(termui_flutter): optimize TUI rendering and fix sub-pixel sampling artifacts.

#### `termui_tinpot` - `v0.3.1`

 - **PERF**(termui_flutter): optimize TUI rendering and fix sub-pixel sampling artifacts.


## 2026-08-07

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_hotreload` - `v0.6.17`](#termui_hotreload---v0617)

---

#### `termui_hotreload` - `v0.6.17`

 - y


## 2026-08-07

### Changes

---

Packages with breaking changes:

 - [`termui_recorder` - `v0.7.0`](#termui_recorder---v070)
 - [`termui` - `v0.9.0`](#termui---v090)
 - [`termui_flutter` - `v0.8.0`](#termui_flutter---v080)
 - [`termui_tinpot` - `v0.3.0`](#termui_tinpot---v030)

Packages with other changes:

 - [`termui_test` - `v0.2.14`](#termui_test---v0214)
 - [`termui_audio` - `v0.1.7`](#termui_audio---v017)
 - [`termui_hotreload` - `v0.6.16+13`](#termui_hotreload---v061613)
 - [`termui_pty` - `v0.3.13`](#termui_pty---v0313)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_hotreload` - `v0.6.16+13`
 - `termui_pty` - `v0.3.13`

---

#### `termui_recorder` - `v0.7.0`

 - removing "+" revision

 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

#### `termui` - `v0.9.0`

 - **PERF**(tinpot): optimize hot loop allocations and bitwise operations.
 - **PERF**(core): optimize render loops and defer layout clipping.
 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

#### `termui_flutter` - `v0.8.0`

 - **PERF**(tinpot): optimize hot loop allocations and bitwise operations.
 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

#### `termui_tinpot` - `v0.3.0`

 - **PERF**(tinpot): optimize hot loop allocations and bitwise operations.
 - **PERF**(tinpot): Make symbol candidates compile-time const and hoist block filtering.
 - **PERF**(tinpot): Eliminate closures, unbox pixel getters, and add Din99d direct-mapped cache.
 - **PERF**: math.
 - **PERF**(tinpot): Replace record allocations and sorting with bounded insertion topK.
 - **PERF**(tinpot): Implement branchless candidate scoring.
 - **FIX**(tinpot): Use true color error for candidate shape evaluation.
 - **FIX**(tinpot): Exclude TAG_DOT characters to prevent line breakage.
 - **FEAT**(tinpot): Add --work CLI flag to control CellQuantizer shape evaluation effort.
 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

#### `termui_test` - `v0.2.14`

 - removing "+" revision

#### `termui_audio` - `v0.1.7`

 - **PERF**(core): optimize render loops and defer layout clipping.
 - **FIX**(termui_audio): prevent native crash on invalid voice/bus handles.


## 2026-08-07

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.8.0`](#termui---v080)
 - [`termui_flutter` - `v0.7.0`](#termui_flutter---v070)
 - [`termui_recorder` - `v0.6.0+15`](#termui_recorder---v06015)
 - [`termui_tinpot` - `v0.2.0`](#termui_tinpot---v020)

Packages with other changes:

 - [`termui_audio` - `v0.1.6`](#termui_audio---v016)
 - [`termui_test` - `v0.2.13+16`](#termui_test---v021316)
 - [`termui_hotreload` - `v0.6.15+12`](#termui_hotreload---v061512)
 - [`termui_pty` - `v0.3.12`](#termui_pty---v0312)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_test` - `v0.2.13+16`
 - `termui_hotreload` - `v0.6.15+12`
 - `termui_pty` - `v0.3.12`

---

#### `termui` - `v0.8.0`

 - **PERF**(tinpot): optimize hot loop allocations and bitwise operations.
 - **PERF**(core): optimize render loops and defer layout clipping.
 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

#### `termui_flutter` - `v0.7.0`

 - **PERF**(tinpot): optimize hot loop allocations and bitwise operations.
 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

#### `termui_recorder` - `v0.6.0+15`

 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

#### `termui_tinpot` - `v0.2.0`

 - **PERF**(tinpot): optimize hot loop allocations and bitwise operations.
 - **PERF**(tinpot): Make symbol candidates compile-time const and hoist block filtering.
 - **PERF**(tinpot): Eliminate closures, unbox pixel getters, and add Din99d direct-mapped cache.
 - **PERF**: math.
 - **PERF**(tinpot): Replace record allocations and sorting with bounded insertion topK.
 - **PERF**(tinpot): Implement branchless candidate scoring.
 - **FIX**(tinpot): Use true color error for candidate shape evaluation.
 - **FIX**(tinpot): Exclude TAG_DOT characters to prevent line breakage.
 - **FEAT**(tinpot): Add --work CLI flag to control CellQuantizer shape evaluation effort.
 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

#### `termui_audio` - `v0.1.6`

 - **PERF**(core): optimize render loops and defer layout clipping.
 - **FIX**(termui_audio): prevent native crash on invalid voice/bus handles.


## 2026-07-30

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_audio` - `v0.1.5`](#termui_audio---v015)
 - [`termui_flutter` - `v0.6.16`](#termui_flutter---v0616)

---

#### `termui_audio` - `v0.1.5`

 - **REFACTOR**(audio): modernize control flow and implement setPaused.
 - **REFACTOR**(audio): modernize TermuiAudioEngine API and purge dead code.
 - **REFACTOR**(termui): optimize dsp loop, clean pattern match, and guard terminal focus.
 - **FIX**(audio): address memory boundaries and FFI allocator mismatch.
 - **FEAT**(audio): expose playSpriteSequence, waveform tapping, and golden WAV mixing.
 - **FEAT**(audio): implement in-memory WAV waveform generator for loadWaveform on CLI.
 - **FEAT**(audio): expose SoLoud pitch shifting, volume fading, DSP filter pipelines, audio sprite splicing, and bus management APIs.

#### `termui_flutter` - `v0.6.16`

 - **REFACTOR**(termui): optimize dsp loop, clean pattern match, and guard terminal focus.


## 2026-07-24

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.7.11`](#termui---v0711)
 - [`termui_recorder` - `v0.5.11+14`](#termui_recorder---v051114)
 - [`termui_flutter` - `v0.6.15`](#termui_flutter---v0615)
 - [`termui_test` - `v0.2.12+15`](#termui_test---v021215)
 - [`termui_hotreload` - `v0.6.14+11`](#termui_hotreload---v061411)
 - [`termui_pty` - `v0.3.11`](#termui_pty---v0311)
 - [`termui_audio` - `v0.1.4`](#termui_audio---v014)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.6.15`
 - `termui_test` - `v0.2.12+15`
 - `termui_hotreload` - `v0.6.14+11`
 - `termui_pty` - `v0.3.11`
 - `termui_audio` - `v0.1.4`

---

#### `termui` - `v0.7.11`

 - **FIX**(termui): prevent hover debug overlay from overwriting edge elements.
 - **FIX**: subpixel radar works above everything; asciicast plays fullscreen.

#### `termui_recorder` - `v0.5.11+14`

 - **FIX**(termui): prevent hover debug overlay from overwriting edge elements.
 - **FIX**: subpixel radar works above everything; asciicast plays fullscreen.


## 2026-07-23

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.7.10`](#termui---v0710)
 - [`termui_flutter` - `v0.6.14`](#termui_flutter---v0614)
 - [`termui_recorder` - `v0.5.10+13`](#termui_recorder---v051013)
 - [`termui_test` - `v0.2.11+14`](#termui_test---v021114)
 - [`termui_hotreload` - `v0.6.13+10`](#termui_hotreload---v061310)
 - [`termui_pty` - `v0.3.10`](#termui_pty---v0310)
 - [`termui_audio` - `v0.1.3`](#termui_audio---v013)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.6.14`
 - `termui_recorder` - `v0.5.10+13`
 - `termui_test` - `v0.2.11+14`
 - `termui_hotreload` - `v0.6.13+10`
 - `termui_pty` - `v0.3.10`
 - `termui_audio` - `v0.1.3`

---

#### `termui` - `v0.7.10`

 - **FEAT**(buffer): add active clip stack and enforce 2D spatial canvas clipping (#90).


## 2026-07-23

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.7.9`](#termui---v079)
 - [`termui_flutter` - `v0.6.13`](#termui_flutter---v0613)
 - [`termui_recorder` - `v0.5.9+12`](#termui_recorder---v05912)
 - [`termui_test` - `v0.2.10+13`](#termui_test---v021013)
 - [`termui_hotreload` - `v0.6.12+9`](#termui_hotreload---v06129)
 - [`termui_pty` - `v0.3.9`](#termui_pty---v039)
 - [`termui_audio` - `v0.1.2`](#termui_audio---v012)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.6.13`
 - `termui_recorder` - `v0.5.9+12`
 - `termui_test` - `v0.2.10+13`
 - `termui_hotreload` - `v0.6.12+9`
 - `termui_pty` - `v0.3.9`
 - `termui_audio` - `v0.1.2`

---

#### `termui` - `v0.7.9`

 - **FIX**(ui): limit buffer drawing to 2D bounding box intersections to prevent row wrapping.


## 2026-07-20

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`pty2` - `v0.5.3`](#pty2---v053)
 - [`termui` - `v0.7.8`](#termui---v078)
 - [`termui_audio` - `v0.1.1`](#termui_audio---v011)
 - [`termui_flutter` - `v0.6.12`](#termui_flutter---v0612)
 - [`termui_hotreload` - `v0.6.11+8`](#termui_hotreload---v06118)
 - [`termui_pty` - `v0.3.8`](#termui_pty---v038)
 - [`termui_recorder` - `v0.5.8+11`](#termui_recorder---v05811)
 - [`termui_test` - `v0.2.9+12`](#termui_test---v02912)

---

#### `pty2` - `v0.5.3`

 - **REFACTOR**(core): optimize render loops and decouple audio state.
 - **FIX**: racy test in pty2.

#### `termui` - `v0.7.8`

 - **REFACTOR**(core): optimize render loops and decouple audio state.
 - **FIX**: fakeAsync for inkwell test.
 - **FEAT**(termui): add focus properties to InkwellButton and event-driven audio APIs.

#### `termui_audio` - `v0.1.1`

 - **REFACTOR**(core): optimize render loops and decouple audio state.
 - **REFACTOR**(audio): apply codefu-persona recommendations for performance and correctness.
 - **FIX**: macos / linux missing libraries.
 - **FIX**(audio_example): resolve loading hang during intrinsic measurements via MVVM refactor.
 - **FEAT**(termui_audio): add 3D distance attenuation API.
 - **FEAT**(termui): add focus properties to InkwellButton and event-driven audio APIs.
 - **FEAT**: 3d audio and mixer volume sliders.
 - **FEAT**(audio): implement engine-agnostic TermuiAudio API with 3D spatial FFI.
 - **FEAT**(audio): enable full Ogg, Vorbis, FLAC, and Opus support on Windows CLI.
 - **FEAT**(example): add interactive audio player example and update playlist mapping.
 - **FEAT**(audio): add termui_audio package for multiplatform audio playback.

#### `termui_flutter` - `v0.6.12`

 - **REFACTOR**(core): optimize render loops and decouple audio state.

#### `termui_hotreload` - `v0.6.11+8`

 - **REFACTOR**(core): optimize render loops and decouple audio state.

#### `termui_pty` - `v0.3.8`

 - **REFACTOR**(core): optimize render loops and decouple audio state.

#### `termui_recorder` - `v0.5.8+11`

 - **REFACTOR**(core): optimize render loops and decouple audio state.

#### `termui_test` - `v0.2.9+12`

 - **REFACTOR**(core): optimize render loops and decouple audio state.


## 2026-07-18

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.6.11`](#termui_flutter---v0611)

---

#### `termui_flutter` - `v0.6.11`

 - **FIX**(rendering): respect unicode variation selectors for color emojis.
 - **FIX**: barrel export waitForFontsToLoad.


## 2026-07-16

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`pty2` - `v0.5.2`](#pty2---v052)
 - [`termui` - `v0.7.7`](#termui---v077)
 - [`termui_flutter` - `v0.6.10`](#termui_flutter---v0610)
 - [`termui_pty` - `v0.3.7`](#termui_pty---v037)
 - [`termui_recorder` - `v0.5.7+10`](#termui_recorder---v05710)
 - [`termui_test` - `v0.2.8+11`](#termui_test---v02811)
 - [`termui_hotreload` - `v0.6.10+7`](#termui_hotreload---v06107)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_pty` - `v0.3.7`
 - `termui_recorder` - `v0.5.7+10`
 - `termui_test` - `v0.2.8+11`
 - `termui_hotreload` - `v0.6.10+7`

---

#### `pty2` - `v0.5.2`

 - **FIX**(pty2): resolve ConPTY initialization failures and test hangs.
 - **FIX**(pty2): quote Windows command line tokens and enable ConPTY inside automated tests.
 - **FIX**(pty2): correct ioctl FFI varargs and remove automatic login shell flag.

#### `termui` - `v0.7.7`

 - **PERF**(trace): replace duration buckets with zero-allocation IntervalTree.
 - **PERF**: buckets and callbacks to speed up rendering.
 - **FIX**(pty2): quote Windows command line tokens and enable ConPTY inside automated tests.
 - **FIX**(trace): add visual off-screen clipping indicators to TimelineCanvas.
 - **FIX**: web trace removing dartify.

#### `termui_flutter` - `v0.6.10`

 - **FIX**(pty2): correct ioctl FFI varargs and remove automatic login shell flag.
 - **FIX**: web trace removing dartify.


## 2026-07-15

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.6.9`](#termui_flutter---v069)

---

#### `termui_flutter` - `v0.6.9`

 - **REFACTOR**(flutter): extract TerminalService for MVVM screenshot handling.


## 2026-07-15

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.7.6`](#termui---v076)
 - [`termui_flutter` - `v0.6.8`](#termui_flutter---v068)
 - [`termui_recorder` - `v0.5.6+9`](#termui_recorder---v0569)
 - [`termui_test` - `v0.2.7+10`](#termui_test---v02710)
 - [`termui_hotreload` - `v0.6.9+6`](#termui_hotreload---v0696)
 - [`termui_pty` - `v0.3.6`](#termui_pty---v036)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.5.6+9`
 - `termui_test` - `v0.2.7+10`
 - `termui_hotreload` - `v0.6.9+6`
 - `termui_pty` - `v0.3.6`

---

#### `termui` - `v0.7.6`

 - **FIX**(trace): resolve double-compression bug and decouple trace storage.

#### `termui_flutter` - `v0.6.8`

 - **FIX**(trace): resolve double-compression bug and decouple trace storage.


## 2026-07-15

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.7.5`](#termui---v075)
 - [`termui_flutter` - `v0.6.7`](#termui_flutter---v067)
 - [`termui_pty` - `v0.3.5`](#termui_pty---v035)
 - [`termui_recorder` - `v0.5.5+8`](#termui_recorder---v0558)
 - [`termui_test` - `v0.2.6+9`](#termui_test---v0269)
 - [`termui_hotreload` - `v0.6.8+5`](#termui_hotreload---v0685)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.5.5+8`
 - `termui_test` - `v0.2.6+9`
 - `termui_hotreload` - `v0.6.8+5`

---

#### `termui` - `v0.7.5`

 - **REFACTOR**(core): extract gzip_json compression logic into termui utilities.
 - **FIX**: ensure trace viewer updates on new drops and filters asciicast files.
 - **FEAT**: implement F7 and F8 keyboard shortcuts to record trace and asciicast in example app.

#### `termui_flutter` - `v0.6.7`

 - **REFACTOR**(core): extract gzip_json compression logic into termui utilities.
 - **FIX**: ensure trace viewer updates on new drops and filters asciicast files.
 - **FEAT**: implement F7 and F8 keyboard shortcuts to record trace and asciicast in example app.

#### `termui_pty` - `v0.3.5`

 - **FIX**(termui_pty): fix multi-byte emoji parsing in virtual terminal playback.


## 2026-07-13

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.7.4`](#termui---v074)
 - [`termui_flutter` - `v0.6.6`](#termui_flutter---v066)
 - [`termui_recorder` - `v0.5.4+7`](#termui_recorder---v0547)
 - [`termui_test` - `v0.2.5+8`](#termui_test---v0258)
 - [`termui_hotreload` - `v0.6.7+4`](#termui_hotreload---v0674)
 - [`termui_pty` - `v0.3.4`](#termui_pty---v034)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.5.4+7`
 - `termui_test` - `v0.2.5+8`
 - `termui_hotreload` - `v0.6.7+4`
 - `termui_pty` - `v0.3.4`

---

#### `termui` - `v0.7.4`

 - **PERF**(termui): remove Map allocation from compositor pipeline.
 - **PERF**(trace): optimize timeline canvas with BoolArray.
 - **FEAT**(trace): add pulse animation to selected search matches.
 - **FEAT**(termui_shared_examples): abstract platform save file capabilities.
 - **FEAT**(termui): optimize Trace Viewer search and rendering pipeline.

#### `termui_flutter` - `v0.6.6`

 - **PERF**(termui_flutter): offload gzip decompression from main thread.
 - **FIX**(test): revert default demo to glassCompositing and update test cleanup.
 - **FEAT**(termui_flutter): add trace file decoding and platform hooks.
 - **FEAT**(tui-player): implement pure termui asciicast player with drag-and-drop web support.


## 2026-07-11

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.7.3`](#termui---v073)
 - [`termui_flutter` - `v0.6.5`](#termui_flutter---v065)
 - [`termui_test` - `v0.2.4+7`](#termui_test---v0247)
 - [`termui_recorder` - `v0.5.3+6`](#termui_recorder---v0536)
 - [`termui_hotreload` - `v0.6.6+3`](#termui_hotreload---v0663)
 - [`termui_pty` - `v0.3.3`](#termui_pty---v033)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.5.3+6`
 - `termui_hotreload` - `v0.6.6+3`
 - `termui_pty` - `v0.3.3`

---

#### `termui` - `v0.7.3`

 - **FEAT**(flutter): implement URL query parameter routing and sub-page deep linking.
 - **FEAT**(animation): add onlyDrawOnSpaces canvas option and validate game logic tests.
 - **FEAT**(termui): implement production drag-and-drop, generic sub-pixel ripples, and focused paste routing.
 - **FEAT**(terminal): add bracketed paste mode support and optimize UTF-8 decoding.

#### `termui_flutter` - `v0.6.5`

 - **FEAT**(flutter): implement URL query parameter routing and sub-page deep linking.

#### `termui_test` - `v0.2.4+7`

 - **FEAT**(terminal): add bracketed paste mode support and optimize UTF-8 decoding.


## 2026-07-08

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.7.2`](#termui---v072)
 - [`termui_flutter` - `v0.6.4`](#termui_flutter---v064)
 - [`termui_recorder` - `v0.5.2+5`](#termui_recorder---v0525)
 - [`termui_test` - `v0.2.3+6`](#termui_test---v0236)
 - [`termui_hotreload` - `v0.6.5+2`](#termui_hotreload---v0652)
 - [`termui_pty` - `v0.3.2`](#termui_pty---v032)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.6.4`
 - `termui_recorder` - `v0.5.2+5`
 - `termui_test` - `v0.2.3+6`
 - `termui_hotreload` - `v0.6.5+2`
 - `termui_pty` - `v0.3.2`

---

#### `termui` - `v0.7.2`

 - **PERF**(widgets): eliminate render loop garbage and optimize progress bars.
 - **FEAT**(ui): add Sparkline widget and quads progress bar.
 - **FEAT**(ui): add 2D sub-unit layout and rich rendering to LinearProgressIndicator.


## 2026-07-05

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.7.1`](#termui---v071)
 - [`termui_flutter` - `v0.6.3`](#termui_flutter---v063)
 - [`termui_pty` - `v0.3.1`](#termui_pty---v031)
 - [`termui_recorder` - `v0.5.1+4`](#termui_recorder---v0514)
 - [`termui_test` - `v0.2.2+5`](#termui_test---v0225)
 - [`termui_hotreload` - `v0.6.4+1`](#termui_hotreload---v0641)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.5.1+4`
 - `termui_test` - `v0.2.2+5`
 - `termui_hotreload` - `v0.6.4+1`

---

#### `termui` - `v0.7.1`

 - **REFACTOR**(core): improve hit-testing tests and MVVM compliance.
 - **FEAT**(core): enhance emoji rendering, persistent settings, and interactive checkboxes.

#### `termui_flutter` - `v0.6.3`

 - **REFACTOR**(core): consolidate emoji and text glyphs into a unified texture atlas.
 - **FIX**(flutter): prevent redundant background block generation in atlas.
 - **FIX**: example not showing on web.
 - **FEAT**(flutter): dump atlas table alongside screenshots.
 - **FEAT**(core): enhance emoji rendering, persistent settings, and interactive checkboxes.

#### `termui_pty` - `v0.3.1`

 - **FEAT**(core): enhance emoji rendering, persistent settings, and interactive checkboxes.


## 2026-07-05

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.7.0`](#termui---v070)
 - [`termui_pty` - `v0.3.0`](#termui_pty---v030)

Packages with other changes:

 - [`pty2` - `v0.5.1`](#pty2---v051)
 - [`termui_flutter` - `v0.6.2`](#termui_flutter---v062)
 - [`termui_hotreload` - `v0.6.4`](#termui_hotreload---v064)
 - [`termui_recorder` - `v0.5.1+3`](#termui_recorder---v0513)
 - [`termui_test` - `v0.2.2+4`](#termui_test---v0224)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.5.1+3`
 - `termui_test` - `v0.2.2+4`

---

#### `termui` - `v0.7.0`

 - **REFACTOR**(core): change debug overlay hotkey from F6 to F10 and make logic dynamic.
 - **REFACTOR**(core): change debug overlay hotkey from F12 to F6.
 - **FIX**(termui): migrate DateTime.now to clock for test determinism.
 - **FEAT**(termui): standardize keyboard input handling with TermKey constants.
 - **FEAT**(core): implement android-style global touch visualizer and debug overlays.
 - **FEAT**(pty): stabilize termui_pty, add benchmarks, and finalize examples.
 - **FEAT**(pty): introduce termui_pty package for ANSI terminal emulation.
 - **BREAKING** **REFACTOR**(termui_pty): decouple PTY transport from terminal rendering.

#### `termui_pty` - `v0.3.0`

 - **FIX**(termui): migrate DateTime.now to clock for test determinism.
 - **FIX**(pty): fix test timer leak and buffer string comparison.
 - **FEAT**(termui_pty): decouple VirtualTerminal from FFI for web support.
 - **FEAT**(termui): standardize keyboard input handling with TermKey constants.
 - **FEAT**(pty): stabilize termui_pty, add benchmarks, and finalize examples.
 - **FEAT**(pty): introduce termui_pty package for ANSI terminal emulation.
 - **BREAKING** **REFACTOR**(termui_pty): decouple PTY transport from terminal rendering.

#### `pty2` - `v0.5.1`

 - **FIX**(tests): github actions exercised different pathways in the testing.
 - **FIX**(pty2): resolve fork deadlocks by replacing forkpty with native openpty and eagerly-resolved POSIX calls.
 - **FIX**(pty2): pre-evaluate properties before forkpty to avoid deadlocks.
 - **FIX**(pty2): strictly enforce POSIX async-signal-safety post-fork.
 - **FEAT**(termui_pty): decouple VirtualTerminal from FFI for web support.
 - **FEAT**(pty): stabilize termui_pty, add benchmarks, and finalize examples.

#### `termui_flutter` - `v0.6.2`

 - **FIX**(termui): migrate DateTime.now to clock for test determinism.
 - **FEAT**(termui_pty): decouple VirtualTerminal from FFI for web support.
 - **FEAT**(termui_flutter): showcase PTY glass example in Flutter demo.

#### `termui_hotreload` - `v0.6.4`

 - **FEAT**(termui): standardize keyboard input handling with TermKey constants.
 - **FEAT**(pty): stabilize termui_pty, add benchmarks, and finalize examples.


## 2026-07-04

### Changes

---

Packages with breaking changes:

 - [`pty2` - `v0.5.0`](#pty2---v050)

Packages with other changes:

 - [`termui` - `v0.6.3`](#termui---v063)
 - [`termui_flutter` - `v0.6.1`](#termui_flutter---v061)
 - [`termui_hotreload` - `v0.6.3`](#termui_hotreload---v063)
 - [`termui_recorder` - `v0.5.1+2`](#termui_recorder---v0512)
 - [`termui_test` - `v0.2.2+3`](#termui_test---v0223)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_recorder` - `v0.5.1+2`
 - `termui_test` - `v0.2.2+3`

---

#### `pty2` - `v0.5.0`

 - **DOCS**: fixing up documentation.
 - **BREAKING** **FEAT**(pty2): add pty2 package for cross-platform pseudo-terminals.

#### `termui` - `v0.6.3`

 - **FEAT**(demos): add glass compositing demo and flutter web integration.
 - **FEAT**(hotreload): introduce termui_hotreload package and StreamBuilder.
 - **FEAT**(hotreload): introduce termui_hotreload package and StreamBuilder.

#### `termui_flutter` - `v0.6.1`

 - **FEAT**(demos): add glass compositing demo and flutter web integration.

#### `termui_hotreload` - `v0.6.3`

 - **FEAT**(hotreload): introduce termui_hotreload package and StreamBuilder.
 - **FEAT**(hotreload): introduce termui_hotreload package and StreamBuilder.
 - **DOCS**: fixing up documentation.
 - **DOCS**(hotreload): crappy readme.


## 2026-07-02

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.6.2`](#termui---v062)
 - [`termui_hotreload` - `v0.6.2`](#termui_hotreload---v062)
 - [`termui_flutter` - `v0.6.0+2`](#termui_flutter---v0602)
 - [`termui_recorder` - `v0.5.1+1`](#termui_recorder---v0511)
 - [`termui_test` - `v0.2.2+2`](#termui_test---v0222)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.6.0+2`
 - `termui_recorder` - `v0.5.1+1`
 - `termui_test` - `v0.2.2+2`

---

#### `termui` - `v0.6.2`

 - **FEAT**(hotreload): introduce termui_hotreload package and StreamBuilder.

#### `termui_hotreload` - `v0.6.2`

 - **FEAT**(hotreload): introduce termui_hotreload package and StreamBuilder.


## 2026-07-01

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.6.1`](#termui---v061)
 - [`termui_recorder` - `v0.5.1`](#termui_recorder---v051)
 - [`termui_test` - `v0.2.2+1`](#termui_test---v0221)
 - [`termui_flutter` - `v0.6.0+1`](#termui_flutter---v0601)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.6.0+1`

---

#### `termui` - `v0.6.1`

 - **REFACTOR**(core): make modal dialog layers responsive to terminal resize events.
 - **FIX**(core): delegate intrinsic sizing in AbsorbPointer to child and add tests.
 - **FIX**(core): restrict alternate screen transitions in PromptRunner to standalone mode.
 - **FIX**(termui): support wide characters and CJK in tables without layout shifting.
 - **FIX**(termui): support wide characters and CJK in LazyTable without layout shifting.
 - **FIX**(testing): resolve pumpAndSettle timeouts and align fakeAsync time model with Flutter.
 - **FEAT**(core): extract Builder and implement overlay-based modal dialogs with dimming barriers.

#### `termui_recorder` - `v0.5.1`

 - **FEAT**(recorder): generate visual diff highlights and asciicast comparisons for golden mismatches.

#### `termui_test` - `v0.2.2+1`

 - **FIX**(testing): resolve pumpAndSettle timeouts and align fakeAsync time model with Flutter.


## 2026-06-25

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.6.0`](#termui---v060)
 - [`termui_flutter` - `v0.6.0`](#termui_flutter---v060)
 - [`termui_recorder` - `v0.5.0`](#termui_recorder---v050)

Packages with other changes:

 - [`termui_test` - `v0.2.2`](#termui_test---v022)

---

#### `termui` - `v0.6.0`

 - **REFACTOR**(termui): simplify Stack layout constraints calculation with pattern matching.
 - **REFACTOR**(termui): improve SceneRenderer lifecycle, memory management, and layout performance.
 - **REFACTOR**(core): remove legacy `cells` property and optimize rendering.
 - **PERF**(renderer): eliminate hot-path style allocations and add ASCII fast-path.
 - **PERF**(ui): optimize terminal effects to avoid Cell and Style allocations.
 - **PERF**(core): optimize buffer storage with typed arrays and modularize pointer absorption.
 - **FIX**(layout): support dynamic offset calculations for positioned children in Stack.
 - **FIX**(layout): resolve implicit FlexConstraint(1) on stateful and stateless widgets.
 - **FIX**(termui): correct intrinsic size measurement and avoid layout/focus desyncs.
 - **FEAT**(widgets): add custom border presets and border gradients.
 - **FEAT**(termui): add reactive rendering support and refactor mouse event handling.
 - **FEAT**(layout): implement terminal-native FittedBox.
 - **FEAT**(ui): implement terminal effects pipeline and dimming barrier.
 - **BREAKING** **PERF**(core): unify buffer attributes into flat array and remove Cell.

#### `termui_flutter` - `v0.6.0`

 - **REFACTOR**(core): remove legacy `cells` property and optimize rendering.
 - **BREAKING** **PERF**(core): unify buffer attributes into flat array and remove Cell.

#### `termui_recorder` - `v0.5.0`

 - **FIX**(layout): resolve implicit FlexConstraint(1) on stateful and stateless widgets.
 - **BREAKING** **PERF**(core): unify buffer attributes into flat array and remove Cell.

#### `termui_test` - `v0.2.2`

 - **FEAT**(termui): add reactive rendering support and refactor mouse event handling.


## 2026-06-19

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.5.0`](#termui---v050)
 - [`termui_flutter` - `v0.5.0`](#termui_flutter---v050)
 - [`termui_recorder` - `v0.4.0`](#termui_recorder---v040)

Packages with other changes:

 - [`termui_test` - `v0.2.1`](#termui_test---v021)

---

#### `termui` - `v0.5.0`

 - **REFACTOR**: simplify imports by using termui barrel file.
 - **REFACTOR**: modularize trace viewer and enhance testing utilities.
 - **REFACTOR**(core): rename draw to render in rendering pipeline.
 - **REFACTOR**(widgets): introduce type-safe mouse handlers and fix unmounted setState.
 - **REFACTOR**(widgets): introduce type-safe mouse handlers and fix unmounted setState.
 - **FIX**(core): globally clear mouse hover state on keyboard events and correctly clear list view hover out-of-bounds.
 - **FIX**(widgetbook): Prevent graceful exit on unhandled Enter key and clear hover highlight when selecting pages.
 - **FIX**(example): ensure 02_progress_bars exits on completion and add regression test.
 - **FEAT**(layout): implement intrinsic dimension queries for LayoutBuilder and SizedBox.
 - **FEAT**(examples): add 3D isometric logo widget book example.
 - **FEAT**(recorder): support asciicast v3 format and gzip trace compression.
 - **FEAT**(perf): introduce selective subsystem profiling using TraceCategory.
 - **FEAT**(widgets): enhance modal overlay focus management and event routing.
 - **FEAT**(ui): allow forcing mouse tracking in SceneManager.
 - **FEAT**(ui): add visual debug overlays and stable layer compositing.
 - **FEAT**(ui): add draggable layers and mouse event capturing in SceneManager.
 - **FEAT**(ui): introduce SceneManager for multi-layer rendering and input routing.
 - **FEAT**(ui): allow forcing mouse tracking in SceneManager.
 - **FEAT**(ui): add visual debug overlays and stable layer compositing.
 - **FEAT**(ui): add draggable layers and mouse event capturing in SceneManager.
 - **FEAT**(ui): introduce SceneManager for multi-layer rendering and input routing.
 - **DOCS**(workspace): consolidate documentation and remove obsolete examples package.
 - **DOCS**: document scene management and managed prompt execution.
 - **DOCS**: document scene management and managed prompt execution.
 - **BREAKING** **REFACTOR**(window): simplify windowing system and remove WindowManager.
 - **BREAKING** **FIX**(ui): make widgets immutable and preserve state on rebuild.
 - **BREAKING** **FEAT**(ui): update paint API and add trace utility.

#### `termui_flutter` - `v0.5.0`

 - **FEAT**(recorder): support asciicast v3 format and gzip trace compression.
 - **FEAT**(perf): introduce selective subsystem profiling using TraceCategory.
 - **DOCS**(workspace): consolidate documentation and remove obsolete examples package.
 - **DOCS**: document scene management and managed prompt execution.
 - **DOCS**: document scene management and managed prompt execution.
 - **BREAKING** **REFACTOR**(window): simplify windowing system and remove WindowManager.

#### `termui_recorder` - `v0.4.0`

 - **REFACTOR**: modularize trace viewer and enhance testing utilities.
 - **FEAT**(recorder): support asciicast v3 format and gzip trace compression.
 - **DOCS**(workspace): consolidate documentation and remove obsolete examples package.
 - **BREAKING** **FEAT**(ui): update paint API and add trace utility.

#### `termui_test` - `v0.2.1`

 - **REFACTOR**: simplify imports by using termui barrel file.
 - **REFACTOR**: modularize trace viewer and enhance testing utilities.
 - **REFACTOR**(widgets): introduce type-safe mouse handlers and fix unmounted setState.
 - **REFACTOR**(widgets): introduce type-safe mouse handlers and fix unmounted setState.
 - **FEAT**(recorder): support asciicast v3 format and gzip trace compression.
 - **DOCS**(workspace): consolidate documentation and remove obsolete examples package.


## 2026-06-15

### Changes

---

Packages with breaking changes:

 - [`termui` - `v0.4.0`](#termui---v040)
 - [`termui_flutter` - `v0.4.0`](#termui_flutter---v040)
 - [`termui_test` - `v0.2.0`](#termui_test---v020)

Packages with other changes:

 - [`termui_recorder` - `v0.3.1`](#termui_recorder---v031)

---

#### `termui` - `v0.4.0`

 - **REFACTOR**(widgets): introduce type-safe mouse handlers and fix unmounted setState.
 - **FIX**(ui): fix focus traversal - start to add integration tests.
 - **FEAT**(ui): allow forcing mouse tracking in SceneManager.
 - **FEAT**(ui): add visual debug overlays and stable layer compositing.
 - **FEAT**(ui): add draggable layers and mouse event capturing in SceneManager.
 - **FEAT**(ui): introduce SceneManager for multi-layer rendering and input routing.
 - **FEAT**(form): enable live field validation and support back tab simulation in tester.
 - **FEAT**(recorder): support action logging, trace recording, and interactive player debugging.
 - **FEAT**(widgets): implement automatic tab focus traversal and improve form state persistence.
 - **FEAT**(test): enhance TerminalTester capabilities and fix text input reactivity.
 - **FEAT**(core): introduce BuildOwner scheduler and spatial mouse event routing.
 - **FEAT**(termui_test): introduce integration testing harness and utilities.
 - **FEAT**(widgets): move SafeLayout to ui widget library.
 - **FEAT**(ui): implement widget-based focus system and key event bubbling.
 - **DOCS**: document scene management and managed prompt execution.
 - **BREAKING** **REFACTOR**(ui): replace getChildOffset with Element.relativeOffset and ListWidget with ListView.
 - **BREAKING** **REFACTOR**(ui): transition rendering pipeline to declarative Element-based architecture.

#### `termui_flutter` - `v0.4.0`

 - **DOCS**: document scene management and managed prompt execution.
 - **BREAKING** **REFACTOR**(ui): replace getChildOffset with Element.relativeOffset and ListWidget with ListView.
 - **BREAKING** **REFACTOR**(ui): transition rendering pipeline to declarative Element-based architecture.

#### `termui_test` - `v0.2.0`

 - **REFACTOR**(widgets): introduce type-safe mouse handlers and fix unmounted setState.
 - **FIX**(ui): fix focus traversal - start to add integration tests.
 - **FEAT**(form): enable live field validation and support back tab simulation in tester.
 - **FEAT**(recorder): support action logging, trace recording, and interactive player debugging.
 - **FEAT**(widgets): implement automatic tab focus traversal and improve form state persistence.
 - **FEAT**(test): enhance TerminalTester capabilities and fix text input reactivity.
 - **FEAT**(termui_test): introduce integration testing harness and utilities.
 - **BREAKING** **REFACTOR**(ui): replace getChildOffset with Element.relativeOffset and ListWidget with ListView.

#### `termui_recorder` - `v0.3.1`

 - **FEAT**(recorder): support action logging, trace recording, and interactive player debugging.


## 2026-06-12

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui_flutter` - `v0.3.0`](#termui_flutter---v030)
 - [`termui_recorder` - `v0.3.0`](#termui_recorder---v030)

---

#### `termui_flutter` - `v0.3.0`

#### `termui_recorder` - `v0.3.0`


## 2026-06-12

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.3.0`](#termui---v030)

---

#### `termui` - `v0.3.0`

 - **FEAT**(termui): add multi-progress bar compilation build dashboard example.
 - **FEAT**(termui): introduce focus and key event routing interfaces with PromptScope.
 - **FEAT**(ui): add intrinsic height calculation, SelectionController, and printWidget extension (#12).


## 2026-06-11

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`termui` - `v0.2.1`](#termui---v021)
 - [`termui_flutter` - `v0.2.0+1`](#termui_flutter---v0201)
 - [`termui_recorder` - `v0.2.0+1`](#termui_recorder---v0201)

Packages with dependency updates only:

> Packages listed below depend on other packages in this workspace that have had changes. Their versions have been incremented to bump the minimum dependency versions of the packages they depend upon in this project.

 - `termui_flutter` - `v0.2.0+1`
 - `termui_recorder` - `v0.2.0+1`

---

#### `termui` - `v0.2.1`

 - **FEAT**(ui): add intrinsic height calculation, SelectionController, and printWidget extension.

# Changelog

See packages for changes!
