## 0.23.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.22.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(shaders): bypass shaders and suspend watchdog while resizing (#728) (#729).

## 0.21.3

 - **FIX**(termui_flutter): resolve macOS Option-as-Alt keys from logicalKey (#699).
 - **FEAT**(shaders): add per-shader frame-budget overrides for watchdog (#680) (#692).

## 0.21.2

 - **FIX**(fterm,termui_flutter): address code review findings H1-H2, M1-M2, M4-M7, L1-L2, L4-L5.
 - **FEAT**(fterm): add TabShaderSpec, TabAutoShaderRules, and persistence.

## 0.21.1

 - **FEAT**(termui_pty): support live scrollback limit resizing (#659).

## 0.21.0

> Note: This release has breaking changes.

 - **FIX**(termui_flutter): address PR #645 review feedback.
 - **BREAKING** **FIX**(termui_flutter): prune detached Kitty RGB24 registries and tighten GpuKittyQuad assert.

## 0.20.0

> Note: This release has breaking changes.

 - **PERF**(termui_flutter): recycle evicted Kitty GPU textures via frame-quarantined pool.
 - **FIX**(termui_flutter): decouple pool sync into FlutterGpuShaderBackend and drop oversized entries first.
 - **FIX**(termui_flutter): preserve fitting recycled textures on shrink and test pool sync.
 - **FIX**(termui_flutter): address PR #629 review feedback for direct GPU RGB24 unpack.
 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **FIX**(termui_flutter): prevent recycle pool livelock and fix cache eviction callbacks.
 - **FEAT**(termui_flutter): sync KittyTextureRecyclePool limits with Kitty GPU cache budget.
 - **BREAKING** **PERF**(flutter_gpu): unpack Kitty RGB24 frames directly on GPU without ui.Image decode.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.

## 0.19.6

 - **FIX**(termui_flutter): release per-pane GPU textures on unmount and fallback recovery (#637).

## 0.19.5

 - **FEAT**(fterm): support user-defined bundled, system, and Google fonts (#623).
 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).

## 0.19.4

 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).

## 0.19.3

 - **PERF**(fterm): enable asyncLocalKittyMedia and handle pending async placeholders.
 - **PERF**(termui_flutter): coalesce Kitty raw decodes, add pan fallback, and decode eagerly.
 - **FIX**(termui_flutter,termui_cast): share single-replacement Kitty helpers, prefer live fallback, and clear synced data on head chunk prune.
 - **FIX**(termui_flutter): protect active-frame Kitty textures above maxBytes and fix registry pruning tracking.
 - **FIX**(termui_flutter): bound Kitty GPU caches to 64 MiB and prune deleted images.

## 0.19.2

 - **FIX**(termui_flutter): fill full terminal viewport with shaders and background (#602).

## 0.19.1

 - **FIX**(termui_flutter): default FlutterGpuShaderBackend to texture ring on all desktop platforms (#587).
 - **FIX**(termui_flutter): stop Kitty canvasOnly fallback storms and cap subpixel drawRects.

## 0.19.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_flutter,fterm): suspend GPU watchdog while hidden and auto-recover shaders on resume.

## 0.18.0

> Note: This release has breaking changes.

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

## 0.17.1

 - **FEAT**(fterm): add VS Code-style Command Palette with scrollback jump and search (#486).
 - **FEAT**(termui_flutter): export TerminalSurfaceState and add external iMouse pointer injection (#480).

## 0.17.0

> Note: This release has breaking changes.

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

## 0.16.1

 - Update a dependency to the latest release.

## 0.16.0

> Note: This release has breaking changes.

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **FIX**(termui_flutter): ignore hidden cursor moves in shader cursor tracking.
 - **BREAKING** **FEAT**(termui_flutter): add direct flutter_gpu/WebGL2 atlas, Ghostty GLSL shim, live iMouse, and built-in presets.

## 0.15.2

 - **FEAT**(flutter,fterm): highlight per-row wrapped links and propagate local PTY wraps.

## 0.15.1

 - **FEAT**(flutter,fterm): highlight per-row wrapped links and propagate local PTY wraps.

## 0.15.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_pty,termui): encode legacy xterm modifiers and decode double-ESC/SS3 keys.

## 0.14.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_flutter): preserve overhanging glyphs in atlas and foreground pass.
 - **BREAKING** **FIX**(termui_flutter): clear selection highlight after copying to clipboard.
 - **BREAKING** **FEAT**(termui,termui_flutter): support Color.ansi Kitty IDs and add format constants.
 - **BREAKING** **FEAT**(selection): root scrollback selection and migrate pointer gestures to HSM.

## 0.13.1

 - **FIX**(termui_flutter): wire terminal mouse tracking and add ASCII atlas lookup table.
 - **FIX**(widget_book): adopt Form focus tree, WCAG cursor contrast, and elapsed ticker delta.

## 0.13.0

> Note: This release has breaking changes.

 - **FIX**(flutter): pass FlutterView viewId when attaching TextInput.
 - **BREAKING** **FEAT**(termui,termui_flutter): add Buffer.clearMetadata and harden atlas/IME handling.

## 0.12.1

 - **FIX**(flutter): support macOS Ctrl+RightClick and plain-text links.
 - **FEAT**(flutter): underline hovered links by default and batch style hoveredLinkStyler.

## 0.12.0

> Note: This release has breaking changes.

 - **BREAKING** **PERF**(termui_flutter): sparse background rects, procedural variant aliasing, and paint-time prep.
 - **BREAKING** **FEAT**(termui_flutter): add mouseTracking, Shift selection override, copyOnSelect, and word selection.

## 0.11.1

 - **PERF**(termui_flutter): repaint steady-state buffer updates without widget rebuilds.
 - **PERF**(termui_flutter): support repaint listenable and zero-Record loops in TuiAtlasPainter.
 - **PERF**(termui_flutter): eliminate GlyphAtlas Record lookups and batch missing-glyph updates.

## 0.11.0

> Note: This release has breaking changes.

 - **FEAT**(termui_flutter): extract GlyphAtlasController, TerminalImeClient, and TerminalSurface.
 - **BREAKING** **FIX**(termui_flutter,examples): drop deprecated flutter/material.dart for Flutter 3.50.

## 0.10.3

 - **FIX**(termui_flutter): normalize Ctrl+letter keys while preserving AltGr and shiftedCodepoint.
 - **FEAT**(termui_flutter): plumb TerminalColorTheme, default colors, and faintOpacity into TuiAtlasPainter.

## 0.10.2

 - **FEAT**(termui_flutter): add selection/link delegation, exact cell metrics, and KTTY guards.
 - **FEAT**(termui_flutter): allow mailto URLs in external link launcher.
 - **FEAT**(example-flutter): add VirtualTerminal-wrapped KTTY probe demo.
 - **FEAT**(termui_flutter): add multi-style GlyphAtlas, ligatures, Kitty keyboard, and SGR-Pixels.
 - **FEAT**(termui_flutter): integrate TerminalSelectionController into Terminal and TuiAtlasPainter.
 - **FEAT**(example_flutter): add Kitty Protocol demo tab to termui_flutter example.
 - **FEAT**(termui_flutter): support Ctrl+click OSC 8 URLs, region/box selection, and GPU KittyImage caching.
 - **FEAT**(termui_flutter): render extended SGR styles and KittyImage U+10EEEE placeholder tiles.
 - **DOCS**(termui_flutter): update Terminal constructor, 3-pass painter, and example README.

## 0.10.1

 - **FIX**(termui_flutter): quantize trackpad scroll deltas and ignore zero-dy swipes.

## 0.10.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_flutter): refactor painter complexity, validate file paths, and update TUI player.
 - **BREAKING** **FEAT**(termui_flutter): bridge system clipboard and paste shortcuts.

## 0.9.1

 - **FIX**(examples): remove corrupt 404 HTML NotoSansBraille-Regular.ttf asset.

## 0.9.0

> Note: This release has breaking changes.

 - **BREAKING** **REFACTOR**: replace `dynamic` and raw types across workspace packages.
 - **BREAKING** **FIX**(pty2): spawn Unix PTYs in C native asset to stop fork deadlocks.

## 0.8.8

 - Update a dependency to the latest release.

## 0.8.7

 - **FIX**(termui_flutter): dispose GPU atlas resources, add white tile, and guard bounds.

## 0.8.6

 - **FIX**(testing): eliminate naked waits and migrate time sources to package:clock.

## 0.8.5

 - Update a dependency to the latest release.

## 0.8.4

 - Update a dependency to the latest release.

## 0.8.3

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

## 0.8.2

 - Update a dependency to the latest release.

## 0.8.1

 - **PERF**(termui_flutter): optimize TUI rendering and fix sub-pixel sampling artifacts.

## 0.8.0

> Note: This release has breaking changes.

 - **PERF**(tinpot): optimize hot loop allocations and bitwise operations.
 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

## 0.7.0

> Note: This release has breaking changes.

 - **PERF**(tinpot): optimize hot loop allocations and bitwise operations.
 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

## 0.6.16

 - **REFACTOR**(termui): optimize dsp loop, clean pattern match, and guard terminal focus.

## 0.6.15

 - Update a dependency to the latest release.

## 0.6.14

 - Update a dependency to the latest release.

## 0.6.13

 - Update a dependency to the latest release.

## 0.6.12

 - **REFACTOR**(core): optimize render loops and decouple audio state.

## 0.6.11

 - **FIX**(rendering): respect unicode variation selectors for color emojis.
 - **FIX**: barrel export waitForFontsToLoad.

## 0.6.10

 - **FIX**(pty2): correct ioctl FFI varargs and remove automatic login shell flag.
 - **FIX**: web trace removing dartify.

## 0.6.9

 - **REFACTOR**(flutter): extract TerminalService for MVVM screenshot handling.

## 0.6.8

 - **FIX**(trace): resolve double-compression bug and decouple trace storage.

## 0.6.7

 - **REFACTOR**(core): extract gzip_json compression logic into termui utilities.
 - **FIX**: ensure trace viewer updates on new drops and filters asciicast files.
 - **FEAT**: implement F7 and F8 keyboard shortcuts to record trace and asciicast in example app.

## 0.6.6

 - **PERF**(termui_flutter): offload gzip decompression from main thread.
 - **FIX**(test): revert default demo to glassCompositing and update test cleanup.
 - **FEAT**(termui_flutter): add trace file decoding and platform hooks.
 - **FEAT**(tui-player): implement pure termui asciicast player with drag-and-drop web support.

## 0.6.5

 - **FEAT**(flutter): implement URL query parameter routing and sub-page deep linking.

## 0.6.4

 - Update a dependency to the latest release.

## 0.6.3

 - **REFACTOR**(core): consolidate emoji and text glyphs into a unified texture atlas.
 - **FIX**(flutter): prevent redundant background block generation in atlas.
 - **FIX**: example not showing on web.
 - **FEAT**(flutter): dump atlas table alongside screenshots.
 - **FEAT**(core): enhance emoji rendering, persistent settings, and interactive checkboxes.

## 0.6.2

 - **FIX**(termui): migrate DateTime.now to clock for test determinism.
 - **FEAT**(termui_pty): decouple VirtualTerminal from FFI for web support.
 - **FEAT**(termui_flutter): showcase PTY glass example in Flutter demo.

## 0.6.1

 - **FEAT**(demos): add glass compositing demo and flutter web integration.

## 0.6.0+2

 - Update a dependency to the latest release.

## 0.6.0+1

 - Update a dependency to the latest release.

## 0.6.0

> Note: This release has breaking changes.

 - **REFACTOR**(core): remove legacy `cells` property and optimize rendering.
 - **BREAKING** **PERF**(core): unify buffer attributes into flat array and remove Cell.

## 0.5.0

> Note: This release has breaking changes.

 - **FEAT**(recorder): support asciicast v3 format and gzip trace compression.
 - **FEAT**(perf): introduce selective subsystem profiling using TraceCategory.
 - **DOCS**(workspace): consolidate documentation and remove obsolete examples package.
 - **DOCS**: document scene management and managed prompt execution.
 - **DOCS**: document scene management and managed prompt execution.
 - **BREAKING** **REFACTOR**(window): simplify windowing system and remove WindowManager.

## 0.4.0

> Note: This release has breaking changes.

 - **DOCS**: document scene management and managed prompt execution.
 - **BREAKING** **REFACTOR**(ui): replace getChildOffset with Element.relativeOffset and ListWidget with ListView.
 - **BREAKING** **REFACTOR**(ui): transition rendering pipeline to declarative Element-based architecture.

## 0.3.0

 - Update a dependency to the latest release.

## 0.2.0+1

 - Update a dependency to the latest release.

## 0.2.0

- Add golden image tests
- Add OSC 22 mouse cursors (don't use iterm2, use something good)
- Fix form navigation; add reverse text cursor
- Consolidate widget_book examples.

## 0.1.0

A custom flutter renderer for termui that uses atlases to render performantly.
