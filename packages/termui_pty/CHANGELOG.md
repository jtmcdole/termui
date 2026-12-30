## 0.20.0

> Note: This release has breaking changes.

 - **PERF**(termui_pty): budget ack yields and bypass redundant UTF-8 transcoding (#782).
 - **PERF**(termui_pty): fast-path APC payload scanning in AnsiParser (#781).
 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.19.0

> Note: This release has breaking changes.

 - **FIX**(termui_pty): open and unlink t=s shared memory synchronously before async worker reads (#726).
 - **FIX**(termui_pty): prune handler metadata and direct cells on registry quota eviction (#723).
 - **FEAT**(termui_pty): evict fully overwritten anonymous direct z=0 Kitty placements (#724).
 - **BREAKING** **FIX**(termui_pty): ignore m=1 chunking for non-direct Kitty media (#721).
 - **BREAKING** **FEAT**(termui_pty): add synchronous open-and-unlink helpers for POSIX t=s shared memory (#725).

## 0.18.3

 - Update a dependency to the latest release.

## 0.18.2

 - **FEAT**(termui_pty): support live scrollback limit resizing (#659).

## 0.18.1

 - **FIX**(termui_pty): address PR #643 review feedback for POSIX errno retries.
 - **FIX**(termui_pty): capture POSIX errno across VM safepoints and free/close cleanup.

## 0.18.0

> Note: This release has breaking changes.

 - **FIX**(kitty): address PR #628 review feedback for RGB24 passthrough.
 - **BREAKING** **PERF**(kitty): preserve raw format=24 RGB24 pixel buffers end-to-end.
 - **BREAKING** **FIX**(termui_pty): serialize terminal replies behind async local Kitty reads (#631).

## 0.17.4

 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).

## 0.17.3

 - **FEAT**(kitty): align 16 MP payload limits and make GPU cache configurable (#617).

## 0.17.2

 - **PERF**(termui_pty): adopt POSIX native buffers via NativeFinalizer for async Kitty media.
 - **PERF**(termui_pty): incremental Kitty base64 decoder and direct @Native pread.
 - **FIX**(termui_pty): consolidate async upload metadata, claim queued reads on materialization, and fix rollback edge cases.
 - **FEAT**(termui_pty): add asyncLocalKittyMedia worker with superseded-frame coalescing.

## 0.17.1

 - Update a dependency to the latest release.

## 0.17.0

> Note: This release has breaking changes.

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

## 0.16.3

 - Update a dependency to the latest release.

## 0.16.2

 - Update a dependency to the latest release.

## 0.16.1

 - Update a dependency to the latest release.

## 0.16.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui,pty,cast): add GlyphCellList, ESC _ S CLI shader/transform protocol, 0x1C cast frames, and perf tracing.

## 0.15.2

 - Update a dependency to the latest release.

## 0.15.1

 - Update a dependency to the latest release.

## 0.15.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_pty,termui): encode legacy xterm modifiers and decode double-ESC/SS3 keys.

## 0.14.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_pty): support kitten icat direct streaming and multi-row Kitty scrolling.

## 0.13.1

 - Update a dependency to the latest release.

## 0.13.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(cast): harden protocol, relay, caster, and client_core in Wave 1.

## 0.12.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(audio,audio_flutter,pty): harden stream PCM capacity, transport fades, pitch buses, and wave gate.
 - **BREAKING** **FEAT**(termui,audio,audio_flutter,pty): add APC Float32 waveform queries and watchWaveform.
 - **BREAKING** **FEAT**(audio,pty): add pass-through APC buffer streaming and caster-host loadUrl.
 - **BREAKING** **FEAT**(audio,audio_flutter,pty): add APC mixing buses, 12 DSP filters, and annexed pitch shift.
 - **BREAKING** **FEAT**(audio,pty): add MP3 duration parser, transport/fade APC updates, and Doppler.
 - **BREAKING** **FEAT**(audio,pty): add live APC a=update 3D spatial pan, attenuation, and gain.

## 0.11.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_pty): default TERMUI_AUDIO_APC=1 in Pty2RoutedBackend child environment.

## 0.10.1

 - **FIX**(termui_pty): reassemble chunk-split combining marks in VirtualTerminal.

## 0.10.0

> Note: This release has breaking changes.

 - **FEAT**(termui_pty): add BEL callback, audio APC parser, TerminalPort, and PtyRouter.
 - **BREAKING** **FEAT**(pty2): add reaper shim for SIGCHLD safety and TIOCSWINSZ pixel dimensions.

## 0.9.1

 - **FIX**(termui_pty): normalize C0 and CapsLock control keys in InputEncoder.
 - **FEAT**(termui_pty): add emitIndexedColors and OSC 4/10-12/?996n/?2031 queries.

## 0.9.0

> Note: This release has breaking changes.

 - **FIX**(termui,termui_pty): validate Kitty PNG IHDR bounds and track registry revision.
 - **FIX**(termui_pty): guard PseudoTerminalView against PTY subscription during intrinsic measurement.
 - **FEAT**(termui_pty): add scrollback viewport navigation and OSC 133 jumpToPrompt.
 - **FEAT**(termui_pty): support Kitty Keyboard, synchronized output, extended queries, OSC 9/99, and SGR-Pixels.
 - **FEAT**(termui_pty): parse SGR 4:x underline variants, overline, SGR 58/59 underline color, and OSC 8.
 - **FEAT**(termui_pty): support OSC 7 working directory and OSC 133 shell integration.
 - **FEAT**(termui_pty): support OSC 0/1/2 window titles and XTWINOPS 22t/23t title stack.
 - **DOCS**(termui_pty): replace invalid runApp and testWidgets snippets with PromptRunner and TerminalTester.
 - **BREAKING** **FEAT**(termui_pty): support Kitty Graphics APC ingestion and placements.

## 0.8.3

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

## 0.8.2

 - **FIX**(termui_pty): preserve non-blank rows below cursorY on height shrink.
 - **FIX**(termui_pty): consume DCS/SOS/PM/APC control strings and unwrap tmux OSC passthrough.

## 0.8.1

 - Update a dependency to the latest release.

## 0.8.0

> Note: This release has breaking changes.

 - **FEAT**(termui_pty): integrate primary scrollback and row wrap tracking in VirtualTerminal.
 - **FEAT**(termui_pty): add ScrollbackBuffer ring data structure.
 - **FEAT**(termui_pty): add non-SGR X10 mouse encoding and wire TerminalView modes.
 - **FEAT**(termui_pty): track DECCKM/DECSET 1007 modes and encode alternate scroll.
 - **BREAKING** **FIX**(termui_pty): consume SGR 58 underline colors and parse colon subparameters.

## 0.7.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(termui_pty): handle wide graphemes, bounds, and lifecycle in VirtualTerminal.
 - **BREAKING** **FEAT**(termui_pty): parse OSC 52 clipboard writes and bound OSC buffer.
 - **BREAKING** **FEAT**(termui_pty): add DECSET 2004 bracketed paste and Meta key guard.

## 0.6.1

 - **FEAT**(termui_pty): encode Shift+Tab, C0 punctuation, and mouse bounds in InputEncoder.

## 0.6.0

> Note: This release has breaking changes.

 - **FIX**(pty): decompose VirtualTerminal helpers and fix SGR 5/25 and 38/48.
 - **FIX**(pty): support RIS/DECSTR resets, DECSC/DECRC, CHA/VPA/ECH, and CSI intermediate guards.
 - **FEAT**(pty): add DECSTBM scroll regions and line/character editing.
 - **BREAKING** **REFACTOR**: replace `dynamic` and raw types across workspace packages.
 - **BREAKING** **FIX**(buffer): replace stale cell colors on unstyled writes and BCE erases.
 - **BREAKING** **FEAT**(pty): add alternate screen buffers (?47, ?1047, ?1048, ?1049).
 - **BREAKING** **FEAT**(pty): add DECTCEM (?25), DECAWM (?7), and right-margin wrap fixes.

## 0.5.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(pty): complete enclosing PromptScope when PTY process exits.

## 0.4.0

> Note: This release has breaking changes.

 - **FIX**(termui_pty): decode streaming UTF-8, keep CSI params, and cancel timer.
 - **BREAKING** **REFACTOR**(examples): move shared example runners and tests to termui_shared_examples.

## 0.3.19

 - Update a dependency to the latest release.

## 0.3.18

 - Update a dependency to the latest release.

## 0.3.17

 - Update a dependency to the latest release.

## 0.3.16

 - Update a dependency to the latest release.

## 0.3.15

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

## 0.3.14

 - Update a dependency to the latest release.

## 0.3.13

 - Update a dependency to the latest release.

## 0.3.12

 - Update a dependency to the latest release.

## 0.3.11

 - Update a dependency to the latest release.

## 0.3.10

 - Update a dependency to the latest release.

## 0.3.9

 - Update a dependency to the latest release.

## 0.3.8

 - **REFACTOR**(core): optimize render loops and decouple audio state.

## 0.3.7

 - Update a dependency to the latest release.

## 0.3.6

 - Update a dependency to the latest release.

## 0.3.5

 - **FIX**(termui_pty): fix multi-byte emoji parsing in virtual terminal playback.

## 0.3.4

 - Update a dependency to the latest release.

## 0.3.3

 - Update a dependency to the latest release.

## 0.3.2

 - Update a dependency to the latest release.

## 0.3.1

 - **FEAT**(core): enhance emoji rendering, persistent settings, and interactive checkboxes.

## 0.3.0

> Note: This release has breaking changes.

 - **FIX**(termui): migrate DateTime.now to clock for test determinism.
 - **FIX**(pty): fix test timer leak and buffer string comparison.
 - **FEAT**(termui_pty): decouple VirtualTerminal from FFI for web support.
 - **FEAT**(termui): standardize keyboard input handling with TermKey constants.
 - **FEAT**(pty): stabilize termui_pty, add benchmarks, and finalize examples.
 - **FEAT**(pty): introduce termui_pty package for ANSI terminal emulation.
 - **BREAKING** **REFACTOR**(termui_pty): decouple PTY transport from terminal rendering.

## 0.2.0-wip

* **BREAKING**: Replaced `PlatformView` with `TerminalView` and `PseudoTerminalView` to decouple the UI from `package:pty2` and adhere to strict MVVM architecture.
* **PERF**: Removed synchronous, blocking file I/O (`writeAsStringSync`) from the `AnsiParser` hot path.
* **PERF**: Bypassed string allocation and `grapheme.runes.first` decoding during rapid layout composition in `buffer.dart` by implementing 1D array blitting and integer-based boundaries (`isWideCodePoint`).
* **FIX**: Mouse events are properly gated by DECSET `?1000h` and `?1006h` parsing to prevent unexpected input injection.
* **FIX**: Resolved memory leak in `SceneManager` by properly cancelling `_debugTouchTimer` on disposal.
