import 'package:termui/termui.dart';

/// A stub for PseudoTerminalView on platforms that do not support dart:ffi (like web).
class PseudoTerminalView extends StatelessWidget {
  /// The running pseudo-terminal process (typed as [Object?] to avoid importing `pty2` on web).
  final Object? pty;

  /// If true, the terminal will use a transparent background.
  final bool transparentBackground;

  /// The default foreground color.
  final Color? defaultForeground;

  /// Optional focus node.
  final FocusNode? focusNode;

  /// Optional callback invoked when the underlying PTY process exits.
  final void Function(int exitCode)? onExit;

  /// Maximum number of retained primary-screen scrollback lines (`0` disables retention).
  final int maxScrollbackLines;

  /// Creates a stubbed [PseudoTerminalView].
  const PseudoTerminalView({
    super.key,
    required this.pty,
    this.transparentBackground = false,
    this.defaultForeground,
    this.focusNode,
    this.onExit,
    this.maxScrollbackLines = 0,
  });

  @override
  int getIntrinsicHeight(int width) => 24;

  @override
  int getIntrinsicWidth(int height) => 80;

  @override
  Widget build(BuildContext context) {
    return const SizedBox();
  }
}
