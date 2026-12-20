import 'package:material_ui/material_ui.dart';

/// Semantic version of `fterm` that [whatsNewHighlights] was authored for.
///
/// `.github/workflows/release-fterm-prepare.yml` compares the `major.minor`
/// pair of this constant against the bumped `apps/fterm/pubspec.yaml` version
/// and adds a refresh reminder to the release PR whenever a minor or major
/// release advances ahead of these cards.
const String whatsNewContentVersion = '0.13.0';

/// Optional interactive footer rendered at the bottom of a [WhatsNewHighlight]
/// card inside the What's New modal.
enum WhatsNewCardAction {
  /// No interactive footer.
  none,

  /// Button that opens the VS Code-style Command Palette (`>` mode).
  openCommandPalette,

  /// Button that opens the Blender-style Settings modal.
  openSettings,

  /// Live GPU shader preset preview chips (`Wave + Glow`, `Retro Phosphor CRT`,
  /// and one-click `Revert`).
  shaderTryIt,
}

/// Curated feature highlight card shown inside the `fterm` What's New modal.
final class WhatsNewHighlight {
  /// Stable identifier for this card.
  final String id;

  /// Leading Material icon displayed next to [title].
  final IconData icon;

  /// Short card heading.
  final String title;

  /// Concise summary of the capability and its primary shortcut or behavior.
  final String description;

  /// Optional interactive footer action rendered below [description].
  final WhatsNewCardAction action;

  /// Creates an immutable [WhatsNewHighlight].
  const WhatsNewHighlight({
    required this.id,
    required this.icon,
    required this.title,
    required this.description,
    this.action = .none,
  });
}

/// Ordered highlight cards rendered in the What's New modal for
/// [whatsNewContentVersion].
const List<WhatsNewHighlight> whatsNewHighlights = <WhatsNewHighlight>[
  .new(
    id: 'color-themes-catalog',
    icon: Icons.palette_outlined,
    title: 'Color Theme Catalog, Live Picker & Ghostty Themes',
    description:
        'Browse 83 built-in and curated themes or import custom Ghostty and '
        'JSON themes under Settings > Themes with a live ANSI specimen '
        'preview, System Dark/Light slot pairing, and WCAG chrome contrast, '
        'or live-preview themes inline from the Command Palette '
        '(Theme: Choose Color Theme...) with immediate indexed-color updates '
        'on local shells.',
    action: .openSettings,
  ),
  .new(
    id: 'desktop-window-decorations',
    icon: Icons.web_asset,
    title: 'Integrated & System Window Decorations (Windows & Linux)',
    description:
        'Windows and Linux now default to a compact 28px integrated tab bar '
        'with native-style caption buttons, window dragging, and edge '
        'resizing. Switch between Integrated and System title bars under '
        'Settings > Interface > Window (live with no restart on Windows; '
        'Restart Now on Linux).',
  ),
  .new(
    id: 'cli-launch-and-xdg',
    icon: Icons.play_arrow,
    title: 'CLI Launch Commands & XDG Config Support',
    description:
        'Run an executable directly in the initial tab with -e <cmd> [args...] '
        '(or --command) in your current directory, and add --quit-on-exit to '
        'close the pane and exit fterm when it finishes. POSIX desktop '
        r'installs now honor XDG_CONFIG_HOME ($XDG_CONFIG_HOME/fterm/) for '
        'settings, shaders, and themes.',
  ),
  .new(
    id: 'relay-disable-toggle',
    icon: Icons.cloud_off_outlined,
    title: 'Persistent Disable & Enable Relay Toggle',
    description:
        'Pause relay connections and suppress startup auto-reconnect without '
        'losing saved server URLs, tokens, IAP config, or custom CA bundles. '
        'Toggle Disable Relay or Enable Relay from Connect to Relay, '
        r'Sessions & Shells (Ctrl+\ c), or the Command Palette.',
  ),
  .new(
    id: 'configurable-scrollback-length',
    icon: Icons.history,
    title: 'Configurable Scrollback Length',
    description:
        'Adjust primary-screen scrollback retention (0 to 100,000 lines, '
        'default 5,000) with a live slider and inline numeric input under '
        'Settings > System or in the Command Palette, override per session '
        'via --scrollback-lines, and propagate overrides to new remote '
        'shells over authenticated wss:// relays (protocol v12).',
  ),
  .new(
    id: 'command-palette',
    icon: Icons.terminal,
    title: 'VS Code-Style Command Palette',
    description:
        'Press Ctrl+Shift+P (Cmd+Shift+P on macOS) or Ctrl+\\ Shift+P to '
        'fuzzy-search commands with out-of-order tokens, drag inline setting '
        'sliders, jump to scrollback lines or prompts (:), search history (%), '
        'or switch tabs and panes.',
    action: .openCommandPalette,
  ),
  .new(
    id: 'shader-editor-estop',
    icon: Icons.code,
    title: 'GLSL Shader Editor, Clipboard Shortcuts & Watchdog Budgets',
    description:
        r'Edit custom .glsl shaders in a split tab (Ctrl+\ e) with '
        'copy/cut/paste (Cmd/Ctrl+C/X/V), undo/redo, a Save As prompt, '
        r'instant Emergency Stop (Ctrl+Shift+F6 / Ctrl+\ 0), and per-shader '
        'watchdog frame budgets (1ms to 2000ms or Unlimited in Settings or '
        '// @fterm-frame-budget:).',
  ),
  .new(
    id: 'ghostty-shaders',
    icon: Icons.auto_awesome,
    title: 'Ghostty GLSL Shaders & Built-In Presets',
    description:
        'Drop Ghostty .glsl shaders into your shaders folder or stack '
        'built-in GPU passes (flutter_gpu on desktop, WebGL2 on web) with live '
        'preview and one-click revert.',
    action: .shaderTryIt,
  ),
];
