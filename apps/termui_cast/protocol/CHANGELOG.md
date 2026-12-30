## 0.10.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.9.1

 - **FIX**(termui_cast): restore Linux process names via /proc/self/comm (#720).

## 0.9.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_cast): add v12 TLS-authenticated spawn scrollback override and dynamic cache (#660).

## 0.8.0

> Note: This release has breaking changes.

 - **FIX**(termui_cast): surface relay protocol mismatches and add mismatch backoff on client (#648).
 - **FIX**(termui_cast): harden v11 rgb24 relay gating and trailer scanning.
 - **FIX**(termui_cast): harden RGB24 capability transitions and inline v10 relay filtering.
 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.
 - **BREAKING** **FEAT**(termui_cast): bump wire protocol to v11 for native format=24 RGB24 Kitty frames.

## 0.7.2

 - **FEAT**(cast,fterm): add in-app TLS, desktop custom CA trust, live tokens.yaml, and ACME HTTP-01 (#624).

## 0.7.1

 - **FEAT**(fterm): add gcloud environment overrides and surface relay connect errors (#585).

## 0.7.0

> Note: This release has breaking changes.

 - **REFACTOR**(termui_cast_protocol): add kittyStateProtocolVersion floor constant for 0x1E.
 - **FIX**(review): address PR 1 protocol codec review findings.
 - **BREAKING** **FEAT**(termui_cast_protocol): bump wire protocol to v10 with 0x1E KittyStateFrame.

## 0.6.0

> Note: This release has breaking changes.

 - **FIX**(caster_cli): abort in-flight revision probes and reconnect timers on teardown.
 - **BREAKING** **FIX**(termui_cast): bump wire protocol to v9 with v8 compatibility and mismatch backoff.

## 0.5.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_pty,termui_flutter,termui): support Kitty t=t/t=s media, placement-preserving a=d, and U+10EEEE shorthand runs (#494).

## 0.4.1

 - **FIX**(cast_protocol): prevent premature sub.cancel() from leaking Dart 5s WebSocket close timer (#479).

## 0.4.0

> Note: This release has breaking changes.

 - **FIX**(shaders,cast,fterm): resolve Ship-It review defects and dart2wasm record crash.
 - **FEAT**(cast,fterm): persist Cloud Run IAP config and gcloud path override in Connect UI.
 - **BREAKING** **FEAT**(cast-protocol): add SpawnSessionFrame, allowSpawn flags, and subpath URI resolution.
 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.

## 0.3.0

 - Graduate package to a stable release. See pre-releases prior to this version for changelog entries.

## 0.3.0-dev.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(cast_protocol,fterm,termui_audio): fix WebSocket close timer, upload dispose, and CI test races.
 - **BREAKING** **FEAT**(cast_protocol): add v8 KittyImageChunkFrame (0x1B) wire codec.

## 0.2.1

 - **FIX**(cast_protocol): require archive ^4.7.1 and pass throwOnError on inflate.

## 0.2.0

> Note: This release has breaking changes.

 - **FIX**(ci,test): stage ConPTY in Windows E2E tests and widen CLI subprocess startup timeouts.
 - **FEAT**(termui_cast): import protocol, server, caster CLI, and client core under apps/.
 - **BREAKING** **REFACTOR**(cast): remove in-app TLS plumbing and duplicate entrypoints.
 - **BREAKING** **FIX**(cast): harden protocol, relay, caster, and client_core in Wave 1.

