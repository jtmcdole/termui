import 'dart:io';

import 'package:pty2/src/impl/conpty_bundle.dart';
import 'package:pty2/src/impl/unix.dart';
import 'package:pty2/src/impl/windows.dart';
import 'package:pty2/src/pty.dart';
import 'package:pty2/src/pty_core.dart';

export 'src/pty.dart';
export 'src/pty_error.dart';

/// A pseudo-terminal interface that provides programmatic access to a terminal process.
///
/// This class represents a pseudo-terminal (PTY), allowing you to interact
/// with command-line applications programmatically as if they were running
/// in a real terminal emulator.
abstract interface class PseudoTerminal {
  /// Installs the Windows ConPTY redistributable (`conpty.dll` +
  /// `OpenConsole.exe`) into the per-user cache from a local [nupkg] archive.
  ///
  /// Verifies the archive and per-entry SHA-256 digests before atomically
  /// staging both files, and resets the cached ConPTY probe so subsequent
  /// [start] calls use the staged binaries. Throws [FormatException] on any
  /// SHA-256 or ZIP structure mismatch.
  static Future<String> installConPty(
    File nupkg, {
    Map<String, String>? environment,
  }) async {
    final path = await ConPtyBundle.installFromNupkgFile(
      nupkg,
      environment: environment,
    );
    PtyCoreWindows.resetConPtyProbeIfUnbound();
    return path;
  }

  /// Ensures the Windows ConPTY redistributable (`conpty.dll` +
  /// `OpenConsole.exe` from `Microsoft.Windows.Console.ConPTY`) is available
  /// before calling [start].
  ///
  /// By default (`download: false`), no network download is performed. When
  /// [download] is `true` and no local or cached sidecar is present, downloads
  /// the pinned `Microsoft.Windows.Console.ConPTY` NuGet package over HTTPS,
  /// verifies its SHA-256 digest, and atomically stages `conpty.dll` and
  /// `OpenConsole.exe`.
  static Future<String?> ensureConPtyReady({
    bool download = false,
    Map<String, String>? environment,
    Uri? downloadUri,
    void Function(String message)? onWarning,
  }) async {
    if (!Platform.isWindows && environment == null && downloadUri == null) {
      return null;
    }
    final path = await ConPtyBundle.ensureReady(
      download: download,
      environment: environment,
      downloadUri: downloadUri,
      onWarning: onWarning,
    );
    if (path != null) {
      PtyCoreWindows.resetConPtyProbeIfUnbound();
    }
    return path;
  }

  /// Default native PTY reader buffer size in bytes (`128 KiB`).
  static const int defaultReadBufferSize = defaultPtyReadBufferSize;

  /// Minimum supported native PTY reader buffer size in bytes (`64 KiB`).
  static const int minReadBufferSize = minPtyReadBufferSize;

  /// Maximum supported native PTY reader buffer size in bytes (`1024 KiB`).
  static const int maxReadBufferSize = maxPtyReadBufferSize;

  /// Starts a new process attached to a pseudo-terminal.
  ///
  /// Uses a dedicated reader isolate, exit-waiter isolate, and writer isolate
  /// so blocking OS reads and writes never stall the caller's isolate.
  ///
  /// The [raw] flag puts the terminal into raw mode on Unix. By default, Unix
  /// pseudo-terminals operate in canonical mode with ECHO enabled. This means
  /// the kernel buffers input line-by-line and physically echoes characters back.
  /// If you are transferring binary data, streaming high-throughput buffers, or
  /// do not want the kernel to mangle line endings and echo data, set [raw] to true.
  ///
  /// [readBufferSize] configures the native PTY reader buffer size in bytes on
  /// Unix and Windows (clamped to `[minReadBufferSize, maxReadBufferSize]`,
  /// defaulting to [defaultReadBufferSize]).
  static PseudoTerminal start(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool ackProcessed = false,
    bool raw = false,
    int readBufferSize = defaultReadBufferSize,
    // bool includeParentEnvironment = true,
    // bool runInShell = false,
    // ProcessStartMode mode = ProcessStartMode.normal,
  }) {
    final effectiveReadBufferSize = clampPtyReadBufferSize(readBufferSize);
    late PtyCore core;

    if (Platform.isWindows) {
      core = PtyCoreWindows.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        environment: environment,
        readBufferSize: effectiveReadBufferSize,
      );
    } else {
      core = PtyCoreUnix.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        environment: environment,
        raw: raw,
        readBufferSize: effectiveReadBufferSize,
      );
    }

    return BlockingPseudoTerminal(core, ackProcessed)..init();
  }

  /// Initializes the pseudo-terminal process.
  ///
  /// This must be called after creating the terminal, usually done automatically
  /// by [start].
  void init();

  /// Terminates the underlying process and closes the PTY input writer.
  ///
  /// Sends [signal] (defaults to [ProcessSignal.sigterm] on Unix; Windows
  /// terminates the child process) and immediately discards any queued,
  /// unflushed [write] payloads. Subsequent [write] calls are ignored.
  /// Returns `true` if the signal was delivered.
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]);

  /// A future that completes with the exit code of the process when it terminates.
  Future<int> get exitCode;

  // int get pid {
  //   return _core.pid;
  // }

  /// Asynchronously queues [input] (UTF-8 encoded) to be written in FIFO order
  /// to the pseudo-terminal's standard input on a background writer isolate.
  ///
  /// Returns immediately without waiting for the OS pipe/PTY write to complete
  /// so callers can safely emit replies inside [out] listeners (including when
  /// `ackProcessed: true`). Empty strings and writes issued after [kill] or
  /// writer shutdown are ignored. Note that queued writes are buffered in
  /// memory until drained by the child process.
  void write(String input);

  /// A stream of output from the standard output and standard error of the pseudo-terminal.
  ///
  /// This stream emits the decoded output from the process.
  Stream<String> get out;

  /// Acknowledges that a chunk of output has been processed.
  ///
  /// Used in conjunction with `ackProcessed: true` in [start] to manage flow control
  /// and prevent the terminal from overwhelming the Dart process. The reader
  /// keeps up to 4 unacknowledged chunks in flight; callers should invoke
  /// [ackProcessed] once per received chunk so the credit window stays full
  /// (coalescing multiple chunks into a single ack collapses pipelining back to
  /// 1 chunk in flight).
  void ackProcessed();

  /// Resizes the pseudo-terminal window size.
  ///
  /// The process running in the pseudo-terminal will be notified of the new
  /// [width] (columns) and [height] (rows), along with optional viewport pixel
  /// dimensions [pixelWidth] and [pixelHeight] on Unix terminals (`TIOCSWINSZ`).
  void resize(int width, int height, {int pixelWidth = 0, int pixelHeight = 0});
}
