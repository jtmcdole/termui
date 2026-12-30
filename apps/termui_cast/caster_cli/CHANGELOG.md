## 0.9.0

> Note: This release has breaking changes.

 - **PERF**(ci): bundle fterm Flutter tests, speed up settleCastApp, and narrow macOS paths (#783).
 - **FIX**(termui_cast): send 1:1 ackProcessed per chunk in Pty2Session (#784).
 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.8.1

 - **FIX**(termui_cast): restore Linux process names via /proc/self/comm (#720).

## 0.8.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_cast): add v12 TLS-authenticated spawn scrollback override and dynamic cache (#660).

## 0.7.0

> Note: This release has breaking changes.

 - **FIX**(termui_cast): harden RGB24 capability transitions and inline v10 relay filtering.
 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.
 - **BREAKING** **FEAT**(termui_cast): bump wire protocol to v11 for native format=24 RGB24 Kitty frames.

## 0.6.4

 - **FEAT**(cast,fterm): add in-app TLS, desktop custom CA trust, live tokens.yaml, and ACME HTTP-01 (#624).

## 0.6.3

 - **PERF**(fterm): enable asyncLocalKittyMedia and handle pending async placeholders.
 - **FIX**(termui_flutter,termui_cast): share single-replacement Kitty helpers, prefer live fallback, and clear synced data on head chunk prune.
 - **FEAT**(caster_cli): add --daemon flag and fix broken-stderr async crash (#614).

## 0.6.2

 - Update a dependency to the latest release.

## 0.6.1

 - **FIX**(review): allow signed int32 KittyPlacement.gridCol in AuthoritativeTerminal.
 - **FIX**(review): address PR 3 caster_cli review findings.
 - **FEAT**(termui_caster_cli): sync Kitty animations/placements over 0x1E and enable local media CLI flags.

## 0.6.0

> Note: This release has breaking changes.

 - **REFACTOR**(caster_cli): promote CasterConnectionMachine to parallel HSM.
 - **FIX**(caster_cli): abort in-flight revision probes and reconnect timers on teardown.
 - **BREAKING** **FIX**(termui_cast): bump wire protocol to v9 with v8 compatibility and mismatch backoff.

## 0.5.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_pty,termui_flutter,termui): support Kitty t=t/t=s media, placement-preserving a=d, and U+10EEEE shorthand runs (#494).

## 0.4.1

 - Update a dependency to the latest release.

## 0.4.0

> Note: This release has breaking changes.

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **FEAT**(caster-cli,client-core): add multi-PTY shell spawning and client requestSpawnSession.
 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.

## 0.3.0

 - Graduate package to a stable release. See pre-releases prior to this version for changelog entries.

## 0.3.0-dev.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(cast_protocol,fterm,termui_audio): fix WebSocket close timer, upload dispose, and CI test races.
 - **BREAKING** **FEAT**(caster_cli): stage and pace >4 MiB Kitty textures as 0x1B chunks.

## 0.2.2

 - **FIX**(caster_cli): defer revision reconnect during pending upload tasks.

## 0.2.1

 - **FIX**(caster_cli): pause upload idle timer during queued disk tasks.

## 0.2.0

> Note: This release has breaking changes.

 - **FIX**(ci,test): stage ConPTY in Windows E2E tests and widen CLI subprocess startup timeouts.
 - **FEAT**(termui_cast): import protocol, server, caster CLI, and client core under apps/.
 - **BREAKING** **REFACTOR**(cast): remove in-app TLS plumbing and duplicate entrypoints.
 - **BREAKING** **FIX**(cast): harden protocol, relay, caster, and client_core in Wave 1.

