## 0.11.0

> Note: This release has breaking changes.

 - **PERF**(pty2): coalesce readable Unix PTY chunks and pipeline acks (#780).
 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.10.3

 - **REFACTOR**(api): apply API review mitigations for pty2 writer ownership and contracts.
 - **FIX**(review): add per-isolate CSPRNG nonce to Windows named pipe path - pass 2.
 - **FIX**(review): address code review feedback - pass 1.
 - **FIX**(pty2): offload PTY writes to writer isolate to prevent ConPTY pipe deadlock.
 - **FEAT**(fterm): wire HTTP automation v1 router, OpenAPI spec, ConPTY fix, and sizzle director (#483).
 - **DOCS**(pty2): sync README and architecture guide for async writer isolate.

## 0.10.2

 - **FEAT**(fterm): wire HTTP automation v1 router, OpenAPI spec, ConPTY fix, and sizzle director (#483).

## 0.10.1

 - **FIX**(pty2): short-circuit process-group kill to avoid reaper race (#433).

## 0.10.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**: replace restricted audio assets and fix POSIX CI test races.

## 0.9.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(pty2): add reaper shim for SIGCHLD safety and TIOCSWINSZ pixel dimensions.

## 0.8.1

 - **FIX**(pty2): fall back to gcc on Linux and suppress Visual Studio warning.
 - **DOCS**(pty2): update installation snippet version to ^0.8.0.

## 0.8.0

> Note: This release has breaking changes.

 - **FEAT**(pty2): add opt-in ConPTY NuGet download and ensureConPtyReady.
 - **FEAT**(pty2): add ConPTY NuGet ZIP extraction and installConPty.
 - **FEAT**(pty2): resolve SHA-256-verified ConPTY pair from per-user cache.
 - **BREAKING** **FEAT**(pty2): load side-by-side conpty.dll and OpenConsole.exe on Windows.

## 0.7.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(pty2): harden native handle lifecycle, quoting, and isolate fd management.

## 0.6.0

> Note: This release has breaking changes.

 - **BREAKING** **REFACTOR**: replace `dynamic` and raw types across workspace packages.
 - **BREAKING** **FIX**(pty2): spawn Unix PTYs in C native asset to stop fork deadlocks.

## 0.5.7

 - **FIX**(pty2): release ConPTY handles and OVERLAPPED buffers on kill.
 - **FIX**(pty2): remove parent syscalls, close ptm on exit, and finish partial writes.
 - **FIX**(pty2): eliminate cross-isolate heap corruption and refactor unix spawn helpers.

## 0.5.6

 - **FIX**(pty2): resolve unix reader isolate hang on process exit.

## 0.5.5

 - **FIX**(pty2): prevent premature handle closure and output loss on process exit.

## 0.5.4

 - **REFACTOR**: modernize codebase to Dart 3.x language idioms across monorepo.

## 0.5.3

 - **REFACTOR**(core): optimize render loops and decouple audio state.
 - **FIX**: racy test in pty2.

## 0.5.2

 - **FIX**(pty2): resolve ConPTY initialization failures and test hangs.
 - **FIX**(pty2): quote Windows command line tokens and enable ConPTY inside automated tests.
 - **FIX**(pty2): correct ioctl FFI varargs and remove automatic login shell flag.

## 0.5.1

 - **FIX**(tests): github actions exercised different pathways in the testing.
 - **FIX**(pty2): resolve fork deadlocks by replacing forkpty with native openpty and eagerly-resolved POSIX calls.
 - **FIX**(pty2): pre-evaluate properties before forkpty to avoid deadlocks.
 - **FIX**(pty2): strictly enforce POSIX async-signal-safety post-fork.
 - **FEAT**(termui_pty): decouple VirtualTerminal from FFI for web support.
 - **FEAT**(pty): stabilize termui_pty, add benchmarks, and finalize examples.

## 0.5.0

> Note: This release has breaking changes.

 - **DOCS**: fixing up documentation.
 - **BREAKING** **FEAT**(pty2): add pty2 package for cross-platform pseudo-terminals.

## 0.4.0

The real fix for Windows being flakey: "more data in buffer" was treated as an error instead of just reading again. "ERROR_SUCCESS" is such a great enum.

- Upgrade win32 to 6.0
- Upgrade ffi to 2.2.0
- Removed _NamedPipe for windows.


## 0.2.2-pre

- Upgrade win32 package to 2.1.x
- Fix Windows stdio handle leak issue.

## 0.2.1-pre

- Bugfix: path error macos zsh [#4](https://github.com/TerminalStudio/pty/pull/4), thanks [@devmil](https://github.com/devmil)

## 0.2.0-pre

- Using forkpty to set up the pty connection [#2](https://github.com/TerminalStudio/pty/pull/2), thanks [@devmil](https://github.com/devmil)

## 0.1.1

- Fix pid reference

## 0.1.0

- Migrate to nnbd

## 0.0.1

- Initial version
