import 'package:flutter/foundation.dart' show immutable;

import 'linux_window_chrome.dart';

/// Immutable snapshot of native window-chrome capabilities and live window
/// state reported over the `fterm/window` method channel.
@immutable
final class WindowChromeState {
  /// Default state before the native runner reports chrome capabilities.
  static const WindowChromeState initial = WindowChromeState();

  /// Whether Flutter renders integrated caption chrome inside the tab bar.
  final bool integratedChrome;

  /// Whether the native window manager or OS owns outer resize hit-testing.
  final bool nativeResizeBorders;

  /// Whether the window is currently maximized.
  final bool maximized;

  /// Whether the window is currently fullscreen.
  final bool fullscreen;

  /// Whether the window currently has OS input focus.
  final bool focused;

  /// Parsed GTK `gtk-decoration-layout` button ordering on Linux.
  final LinuxDecorationLayout decorationLayout;

  /// Creates an immutable [WindowChromeState] snapshot.
  const WindowChromeState({
    this.integratedChrome = false,
    this.nativeResizeBorders = false,
    this.maximized = false,
    this.fullscreen = false,
    this.focused = true,
    this.decorationLayout = LinuxDecorationLayout.defaultLayout,
  });

  /// Parses the response map from `getWindowChromeState`.
  factory WindowChromeState.fromChannelMap(Map<Object?, Object?>? payload) {
    if (payload == null) return initial;
    final rawLayout = payload['decorationLayout'] is String
        ? payload['decorationLayout']! as String
        : null;
    return WindowChromeState(
      integratedChrome: payload['integratedChrome'] == true,
      nativeResizeBorders: payload['nativeResizeBorders'] == true,
      maximized: payload['maximized'] == true,
      fullscreen: payload['fullscreen'] == true,
      focused: payload['focused'] is bool ? payload['focused']! as bool : true,
      decorationLayout: LinuxDecorationLayout.parse(rawLayout),
    );
  }

  /// Returns a copy with any boolean `maximized`, `fullscreen`, or `focused`
  /// entries from a `windowStateChanged` channel payload applied.
  WindowChromeState mergeStateChanged(Map<Object?, Object?> payload) {
    final nextMaximized = payload['maximized'] is bool
        ? payload['maximized']! as bool
        : maximized;
    final nextFullscreen = payload['fullscreen'] is bool
        ? payload['fullscreen']! as bool
        : fullscreen;
    final nextFocused = payload['focused'] is bool
        ? payload['focused']! as bool
        : focused;
    if (nextMaximized == maximized &&
        nextFullscreen == fullscreen &&
        nextFocused == focused) {
      return this;
    }
    return WindowChromeState(
      integratedChrome: integratedChrome,
      nativeResizeBorders: nativeResizeBorders,
      maximized: nextMaximized,
      fullscreen: nextFullscreen,
      focused: nextFocused,
      decorationLayout: decorationLayout,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WindowChromeState &&
          other.integratedChrome == integratedChrome &&
          other.nativeResizeBorders == nativeResizeBorders &&
          other.maximized == maximized &&
          other.fullscreen == fullscreen &&
          other.focused == focused &&
          other.decorationLayout == decorationLayout;

  @override
  int get hashCode => Object.hash(
    integratedChrome,
    nativeResizeBorders,
    maximized,
    fullscreen,
    focused,
    decorationLayout,
  );
}
