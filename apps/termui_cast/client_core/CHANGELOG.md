## 0.9.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.8.2

 - Update a dependency to the latest release.

## 0.8.1

 - **FEAT**(fterm): add persistent disable and enable relay toggle (#682).
 - **FEAT**(themes): add theme catalog models, Ghostty parser, and iTerm2 sync tool (#666).

## 0.8.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_cast): add v12 TLS-authenticated spawn scrollback override and dynamic cache (#660).

## 0.7.0

> Note: This release has breaking changes.

 - **FIX**(termui_cast): surface relay protocol mismatches and add mismatch backoff on client (#648).
 - **FIX**(termui_cast): harden RGB24 capability transitions and inline v10 relay filtering.
 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.
 - **BREAKING** **FEAT**(termui_cast): bump wire protocol to v11 for native format=24 RGB24 Kitty frames.

## 0.6.3

 - **FEAT**(cast,fterm): add in-app TLS, desktop custom CA trust, live tokens.yaml, and ACME HTTP-01 (#624).

## 0.6.2

 - Update a dependency to the latest release.

## 0.6.1

 - **FIX**(review): address PR 2 client_core review findings.
 - **FEAT**(termui_cast_client_core): ingest 0x1E KittyStateFrame animations/placements and sync activeAltScreen.

## 0.6.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_cast): bump wire protocol to v9 with v8 compatibility and mismatch backoff.

## 0.5.2

 - Update a dependency to the latest release.

## 0.5.1

 - Update a dependency to the latest release.

## 0.5.0

> Note: This release has breaking changes.

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **FEAT**(caster-cli,client-core): add multi-PTY shell spawning and client requestSpawnSession.
 - **FEAT**(cast,fterm): persist Cloud Run IAP config and gcloud path override in Connect UI.
 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.

## 0.4.0

 - Graduate package to a stable release. See pre-releases prior to this version for changelog entries.

## 0.4.0-dev.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(client_core,fterm): reassemble 0x1B Kitty chunks and log share diagnostics.

## 0.3.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(client_core,fterm): preserve Kitty placeholder IDs across theme contrast and cursors.

## 0.2.1

 - Update a dependency to the latest release.

## 0.2.0

> Note: This release has breaking changes.

 - **FIX**(ci,test): stage ConPTY in Windows E2E tests and widen CLI subprocess startup timeouts.
 - **FEAT**(termui_cast): import protocol, server, caster CLI, and client core under apps/.
 - **BREAKING** **REFACTOR**(cast): remove in-app TLS plumbing and duplicate entrypoints.
 - **BREAKING** **REFACTOR**(client_core): remove unused pure-TUI viewer stack.
 - **BREAKING** **FIX**(cast): harden protocol, relay, caster, and client_core in Wave 1.

