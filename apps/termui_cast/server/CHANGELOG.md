## 0.8.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.7.1

 - **FIX**(termui_cast): restore Linux process names via /proc/self/comm (#720).

## 0.7.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_cast): add v12 TLS-authenticated spawn scrollback override and dynamic cache (#660).

## 0.6.0

> Note: This release has breaking changes.

 - **FIX**(termui_cast): harden v11 rgb24 relay gating and trailer scanning.
 - **FIX**(termui_cast): harden RGB24 capability transitions and inline v10 relay filtering.
 - **BREAKING** **FEAT**(termui_cast): bump wire protocol to v11 for native format=24 RGB24 Kitty frames.

## 0.5.4

 - **FEAT**(cast,fterm): add in-app TLS, desktop custom CA trust, live tokens.yaml, and ACME HTTP-01 (#624).

## 0.5.3

 - **PERF**(fterm,termui_audio): cut desktop release size via arm64-only macOS, link-hook SoLoud pruning, stripped impellerc, and split symbols (#596).
 - **FEAT**(ci,release): build and publish linux-arm64 fterm and termui_cast archives (#595).

## 0.5.2

 - Update a dependency to the latest release.

## 0.5.1

 - **REFACTOR**(termui_cast_server): gate 0x1E on kittyStateProtocolVersion and add 2x2 N/N-1 matrix.
 - **FEAT**(termui_cast_server): relay v10 0x1E KittyStateFrame with v9 peer compatibility.

## 0.5.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_cast): bump wire protocol to v9 with v8 compatibility and mismatch backoff.

## 0.4.3

 - Update a dependency to the latest release.

## 0.4.2

 - Update a dependency to the latest release.

## 0.4.1

 - **REFACTOR**(api): apply API review mitigations.
 - **REFACTOR**(api): apply API review mitigations.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(termui_cast_server): log bound address and clickable HTTP URL on startup.
 - **FEAT**(cast-server,release): bundle gzip-only fterm WASM viewer with termui_cast_server (#423).

## 0.4.0

> Note: This release has breaking changes.

 - **FEAT**(cast-server): add loopback Host allowlist, static compression, subpath hosting, proxy auth, and spawn routing.
 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.

## 0.3.0

 - Graduate package to a stable release. See pre-releases prior to this version for changelog entries.

## 0.3.0-dev.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(cast_server): relay 0x1B Kitty image chunks zero-copy.

## 0.2.1

 - Update a dependency to the latest release.

## 0.2.0

> Note: This release has breaking changes.

 - **FEAT**(termui_cast): import protocol, server, caster CLI, and client core under apps/.
 - **BREAKING** **REFACTOR**(cast): remove in-app TLS plumbing and duplicate entrypoints.
 - **BREAKING** **FIX**(cast): harden protocol, relay, caster, and client_core in Wave 1.

