## 0.6.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.5.19

 - **FIX**(termui_tinpot): bump image to ^4.15.0 and update gate.main.ansi golden (#774).

## 0.5.18

 - Update a dependency to the latest release.

## 0.5.17

 - Update a dependency to the latest release.

## 0.5.16

 - Update a dependency to the latest release.

## 0.5.15

 - Update a dependency to the latest release.

## 0.5.14

 - Update a dependency to the latest release.

## 0.5.13

 - Update a dependency to the latest release.

## 0.5.12

 - Update a dependency to the latest release.

## 0.5.11

 - Update a dependency to the latest release.

## 0.5.10

 - Update a dependency to the latest release.

## 0.5.9

 - Update a dependency to the latest release.

## 0.5.8

 - Update a dependency to the latest release.

## 0.5.7

 - Update a dependency to the latest release.

## 0.5.6

 - Update a dependency to the latest release.

## 0.5.5

 - Update a dependency to the latest release.

## 0.5.4

 - Update a dependency to the latest release.

## 0.5.3

 - Update a dependency to the latest release.

## 0.5.2

 - Update a dependency to the latest release.

## 0.5.1

 - Update a dependency to the latest release.

## 0.5.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_flutter,examples): drop deprecated flutter/material.dart for Flutter 3.50.

## 0.4.2

 - Update a dependency to the latest release.

## 0.4.1

 - **FEAT**(termui_tinpot): add enableKittyPassthrough option to TermuiTinpot.
 - **DOCS**(termui_tinpot): fix convertBuffer snippet and document CLI and DIN99d options.

## 0.4.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_tinpot): refactor quantizer complexity, validate CLI dimensions, and offload processing via compute.

## 0.3.11

 - **FIX**(examples): remove corrupt 404 HTML NotoSansBraille-Regular.ttf asset.

## 0.3.10

 - Update a dependency to the latest release.

## 0.3.9

 - Update a dependency to the latest release.

## 0.3.8

 - **FIX**(termui_tinpot): clamp cell bounds, simplify inner loop, and rename benchmark.

## 0.3.7

 - Update a dependency to the latest release.

## 0.3.6

 - **FIX**(tinpot): use `Modifier.none` for non-transparent quantized cells.

## 0.3.5

 - Update a dependency to the latest release.

## 0.3.4

 - Update a dependency to the latest release.

## 0.3.3

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

## 0.3.2

 - **FIX**(core): resolve rendering bottlenecks and grapheme ghosting.
 - **FEAT**(tinpot): add multi-byte sub-pixel mapping symbols.
 - **FEAT**(cli): add --background flag for alpha compositing.

## 0.3.1

 - **PERF**(termui_flutter): optimize TUI rendering and fix sub-pixel sampling artifacts.

## 0.3.0

> Note: This release has breaking changes.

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

## 0.2.0

> Note: This release has breaking changes.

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

## 0.1.0

* Initial open source release.
* Added `TermuiTinpot` class and `TinpotOutputCell` to parse `package:image` inputs into terminal output grids.
* Optimized color comparisons using approximate DIN99d calculations and bitwise color distances.
* Removed hard dependency on legacy terminal computing symbols to maintain standard cross-platform font compatibility.
