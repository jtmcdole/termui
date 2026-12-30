## 0.26.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.25.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui): enforce per-registry image byte quota with LRU eviction in KittyImageRegistry (#722).

## 0.24.1

 - **FEAT**(themes): add theme catalog models, Ghostty parser, and iTerm2 sync tool (#666).

## 0.24.0

> Note: This release has breaking changes.

 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.

## 0.23.2

 - **REFACTOR**(termui): reduce cognitive complexity in IntervalTree (#438).
 - **REFACTOR**(termui): reduce cognitive complexity in LazyTable (#436).
 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).

## 0.23.1

 - **REFACTOR**(termui): reduce cognitive complexity in IntervalTree (#438).
 - **REFACTOR**(termui): reduce cognitive complexity in LazyTable (#436).
 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).

## 0.23.0

> Note: This release has breaking changes.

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

## 0.22.0

> Note: This release has breaking changes.

 - **FIX**(core): address PR #501 review findings for OSC 66 overlay uncover, clearImages, and loading animation resume.
 - **FEAT**(core): serialize Buffer OSC 66 text sizing in ANSI Renderer.
 - **FEAT**(core): add KittyTextSizing, Buffer._textSizing, and Viewport scoping.
 - **FEAT**(core): add KittyPlacement, animation state, and KittyImageRegistry lifecycle.
 - **BREAKING** **FIX**(termui_pty,termui_flutter,termui): support Kitty t=t/t=s media, placement-preserving a=d, and U+10EEEE shorthand runs (#494).
 - **BREAKING** **FEAT**(core): expand MousePointer to all 35 CSS/W3C shapes.

## 0.21.2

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

## 0.21.1

 - **REFACTOR**(termui): deduplicate shared internal helpers (#428).

## 0.21.0

> Note: This release has breaking changes.

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.

## 0.20.2

 - **FEAT**(termui): resolve hard-wrapped URLs and per-row link spans.

## 0.20.1

 - **FEAT**(termui): resolve hard-wrapped URLs and per-row link spans.

## 0.20.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_pty,termui): encode legacy xterm modifiers and decode double-ESC/SS3 keys.

## 0.19.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui,termui_flutter): support Color.ansi Kitty IDs and add format constants.
 - **BREAKING** **FEAT**(selection): root scrollback selection and migrate pointer gestures to HSM.

## 0.18.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(form): integrate FormField with FocusNode tree and Form.onSubmit.
 - **BREAKING** **FEAT**(ui): add MouseEventConsumer, non-stealing scope seeding, and TextField click-to-caret.

## 0.17.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui,termui_flutter): add Buffer.clearMetadata and harden atlas/IME handling.

## 0.16.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui,audio,audio_flutter,pty): add APC Float32 waveform queries and watchWaveform.

## 0.15.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui): add Buffer.hasKittyImages and wide-safe word-drag selection.

## 0.14.2

 - **FIX**(termui): bound scoped Kitty registries and cover combining marks in width checks.

## 0.14.1

 - **FEAT**(termui): support Color.ansi and barrierColor in DimmerEffect and DimmingBarrier.
 - **FEAT**(termui): support Color.ansi in Buffer, Compositor, and Renderer.
 - **FEAT**(termui): add TerminalColorTheme presets and OKLab contrast solver.
 - **FEAT**(termui): add Color.ansi indexed palette tokens and SGR helpers.
 - **FEAT**(termui): add SceneManager.enableDebugToggleKey and gate managed PromptRunner.

## 0.14.0

> Note: This release has breaking changes.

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

## 0.13.0

> Note: This release has breaking changes.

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

## 0.12.0

> Note: This release has breaking changes.

 - **REFACTOR**(termui): remove `dynamic` casts and raw types in examples and tests.
 - **BREAKING** **REFACTOR**(termui): replace `dynamic` with `Object?` across core library.
 - **BREAKING** **FIX**(core): cancel dismissible showDialog on Escape and keep barrier unfocused.
 - **BREAKING** **FIX**(core): preserve modal focus and cancel pointer capture on mouse press.
 - **BREAKING** **FIX**(buffer): replace stale cell colors on unstyled writes and BCE erases.
 - **BREAKING** **FIX**(pty2): spawn Unix PTYs in C native asset to stop fork deadlocks.
 - **BREAKING** **FEAT**(termui): add TextField.obscureText and redact character traces.

## 0.11.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(core): isolate SceneManager layer focus and synchronously unmount on PromptRunner.abort.

## 0.10.0

> Note: This release has breaking changes.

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

## 0.9.5

 - **FIX**(testing): eliminate naked waits and migrate time sources to package:clock.

## 0.9.4

 - **FIX**(wide characters): zerowidth, wide, etc.

## 0.9.3

 - **FIX**(buffer): support wide BMP emojis and variation selectors.

## 0.9.2

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

## 0.9.1

 - **FIX**(core): resolve rendering bottlenecks and grapheme ghosting.
 - **FIX**(core): fix wide grapheme clipping.
 - **FIX**(core): Correct blendColor arguments and fgOccluded logic in Compositor and fix layer test buffer sizing.
 - **FIX**(core): optimize compositing and remove text_field render allocation.
 - **FIX**(layout): correctly calculate DecoratedBox intrinsic dimensions.

## 0.9.0

> Note: This release has breaking changes.

 - **PERF**(tinpot): optimize hot loop allocations and bitwise operations.
 - **PERF**(core): optimize render loops and defer layout clipping.
 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

## 0.8.0

> Note: This release has breaking changes.

 - **PERF**(tinpot): optimize hot loop allocations and bitwise operations.
 - **PERF**(core): optimize render loops and defer layout clipping.
 - **BREAKING** **REFACTOR**(tinpot): optimize quantization render loop and fix ansi screenshot bloat.

## 0.7.11

 - **FIX**(termui): prevent hover debug overlay from overwriting edge elements.
 - **FIX**: subpixel radar works above everything; asciicast plays fullscreen.

## 0.7.10

 - **FEAT**(buffer): add active clip stack and enforce 2D spatial canvas clipping (#90).

## 0.7.9

 - **FIX**(ui): limit buffer drawing to 2D bounding box intersections to prevent row wrapping.

## 0.7.8

 - **REFACTOR**(core): optimize render loops and decouple audio state.
 - **FIX**: fakeAsync for inkwell test.
 - **FEAT**(termui): add focus properties to InkwellButton and event-driven audio APIs.

## 0.7.7

 - **PERF**(trace): replace duration buckets with zero-allocation IntervalTree.
 - **PERF**: buckets and callbacks to speed up rendering.
 - **FIX**(pty2): quote Windows command line tokens and enable ConPTY inside automated tests.
 - **FIX**(trace): add visual off-screen clipping indicators to TimelineCanvas.
 - **FIX**: web trace removing dartify.

## 0.7.6

 - **FIX**(trace): resolve double-compression bug and decouple trace storage.

## 0.7.5

 - **REFACTOR**(core): extract gzip_json compression logic into termui utilities.
 - **FIX**: ensure trace viewer updates on new drops and filters asciicast files.
 - **FEAT**: implement F7 and F8 keyboard shortcuts to record trace and asciicast in example app.

## 0.7.4

 - **PERF**(termui): remove Map allocation from compositor pipeline.
 - **PERF**(trace): optimize timeline canvas with BoolArray.
 - **FEAT**(trace): add pulse animation to selected search matches.
 - **FEAT**(termui_shared_examples): abstract platform save file capabilities.
 - **FEAT**(termui): optimize Trace Viewer search and rendering pipeline.

## 0.7.3

 - **FEAT**(flutter): implement URL query parameter routing and sub-page deep linking.
 - **FEAT**(animation): add onlyDrawOnSpaces canvas option and validate game logic tests.
 - **FEAT**(termui): implement production drag-and-drop, generic sub-pixel ripples, and focused paste routing.
 - **FEAT**(terminal): add bracketed paste mode support and optimize UTF-8 decoding.

## 0.7.2

 - **PERF**(widgets): eliminate render loop garbage and optimize progress bars.
 - **FEAT**(ui): add Sparkline widget and quads progress bar.
 - **FEAT**(ui): add 2D sub-unit layout and rich rendering to LinearProgressIndicator.

## 0.7.1

 - **REFACTOR**(core): improve hit-testing tests and MVVM compliance.
 - **FEAT**(core): enhance emoji rendering, persistent settings, and interactive checkboxes.

## 0.7.0

> Note: This release has breaking changes.

 - **REFACTOR**(core): change debug overlay hotkey from F6 to F10 and make logic dynamic.
 - **REFACTOR**(core): change debug overlay hotkey from F12 to F6.
 - **FIX**(termui): migrate DateTime.now to clock for test determinism.
 - **FEAT**(termui): standardize keyboard input handling with TermKey constants.
 - **FEAT**(core): implement android-style global touch visualizer and debug overlays.
 - **FEAT**(pty): stabilize termui_pty, add benchmarks, and finalize examples.
 - **FEAT**(pty): introduce termui_pty package for ANSI terminal emulation.
 - **BREAKING** **REFACTOR**(termui_pty): decouple PTY transport from terminal rendering.

## 0.6.3

 - **FEAT**(demos): add glass compositing demo and flutter web integration.
 - **FEAT**(hotreload): introduce termui_hotreload package and StreamBuilder.
 - **FEAT**(hotreload): introduce termui_hotreload package and StreamBuilder.

## 0.6.2

 - **FEAT**(hotreload): introduce termui_hotreload package and StreamBuilder.

## 0.6.1

 - **REFACTOR**(core): make modal dialog layers responsive to terminal resize events.
 - **FIX**(core): delegate intrinsic sizing in AbsorbPointer to child and add tests.
 - **FIX**(core): restrict alternate screen transitions in PromptRunner to standalone mode.
 - **FIX**(termui): support wide characters and CJK in tables without layout shifting.
 - **FIX**(termui): support wide characters and CJK in LazyTable without layout shifting.
 - **FIX**(testing): resolve pumpAndSettle timeouts and align fakeAsync time model with Flutter.
 - **FEAT**(core): extract Builder and implement overlay-based modal dialogs with dimming barriers.

## 0.6.0

> Note: This release has breaking changes.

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

## 0.5.0

> Note: This release has breaking changes.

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

## 0.4.0

> Note: This release has breaking changes.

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

## 0.3.0

 - **FEAT**(termui): add multi-progress bar compilation build dashboard example.
 - **FEAT**(termui): introduce focus and key event routing interfaces with PromptScope.
 - **FEAT**(ui): add intrinsic height calculation, SelectionController, and printWidget extension (#12).

## 0.2.1

 - **FEAT**(ui): add intrinsic height calculation, SelectionController, and printWidget extension.

# Changelog

All notable changes to this project will be documented in this file.

## 0.2.0

- Add golden image tests
- Add OSC 22 mouse cursors (don't use iterm2, use something good)
- Fix form navigation; add reverse text cursor
- Consolidate widget_book examples.
- upgrade win32 package to 6+

## 0.1.0

Overhauled to be more flutter like!

## 0.0.1

### Added

- **Color Interpolation APIs:**
  - `drawLineColored`: Bresenham line drawing with linear color gradients.
  - `fillTriangleColored`: Scanline-based triangle rasterizer with 3-way vertex color interpolation (RGB Triangle).
  - `fillQuadColored`: Bilinear quadrilateral rasterizer with 4-corner color interpolation (Bilinear Quad Gradient).
- **Per-Cell Style Overrides:** Added a custom `List<Style?> _styles` override grid to the `Canvas` widget, allowing custom coloring on a per-cell basis while falling back to the default widget `style`.
- **Interactive Pause Control:** Added a keyboard binding for the **`P`** key to pause/resume the shape rotations and radar sweeps in real-time, displaying `[PAUSED]` or `[RUNNING]` in the demo header.
- **High-Fidelity TUI Showcase:**
  - Styled the Analog Clock with custom amber ticks, steel face outlines, and sweeping color-coded hands.
  - Colored the Radar scopes and cross-hairs in forest green, sweep lines in bright neon green, and fade-out blips in amber/orange.
  - Integrated rotating outline and filled RGB triangles/quads using the new color interpolation APIs.

### Changed

- **Gap-Free Rasterization:**
  - Replaced the edge-sweep triangle filler with a mathematically sound **scanline rasterization algorithm** to guarantee 100% solid fills with no empty cells or gaps at any rotation angle.
  - Quad rasterization now splits the polygon into two adjacent scanline-rasterized triangles, ensuring zero-gap fills.
- **Project Renaming:** Renamed the codebase/package from `cli_experiment` to `termui` in `pubspec.yaml`, package lock configuration, and all 86 project-wide Dart source imports.

### Fixed

- Fixed sub-pixel coverage gaps inside the rotating triangles and squares where the lines would fan out and leave unfilled cells.
