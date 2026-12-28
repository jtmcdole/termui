import 'package:material_ui/material_ui.dart';

/// Semantic version of `fterm` that [whatsNewHighlights] was authored for.
///
/// `.github/workflows/release-fterm-prepare.yml` compares the `major.minor`
/// pair of this constant against the bumped `apps/fterm/pubspec.yaml` version
/// and adds a refresh reminder to the release PR whenever a minor or major
/// release advances ahead of these cards.
const String whatsNewContentVersion = '0.14.0';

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
    id: 'settings-export-import',
    icon: Icons.import_export,
    title: 'Export & Import Settings & Shader Bundles',
    description:
        'Move preferences, custom GLSL shaders, user themes, wallpapers, and '
        'v2 relay profiles between desktop and Web as portable .fterm.zip '
        'bundles from Settings or the Command Palette. Auth tokens and private '
        'CA certs stay excluded by default behind opt-in switches and a secret '
        'canary; imports stage in memory with a side-by-side diff viewer and '
        'conflict resolver before writing to disk.',
    action: .openSettings,
  ),
  .new(
    id: 'multi-relay-connections',
    icon: Icons.cloud_outlined,
    title: 'Multi-Relay Connections & Tab Emoji Badges',
    description:
        'Manage multiple named relay profiles under Settings > Connections '
        'with per-connection tokens, custom TLS CA bundles, Cloud Run IAP '
        'settings, and searchable tab emoji badges. Sessions & Shells '
        r'(Ctrl+\ c) groups remote sessions by relay, Share Pane (Ctrl+\ b) '
        'prompts for a target relay when multiple are configured, and '
        'Disconnect All Relays pauses active connections without losing '
        'saved profiles.',
  ),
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
        'Run an executable directly in the initial tab with -- <cmd> [args...] '
        'in your current directory, and add --quit-on-exit to '
        'close the pane and exit fterm when it finishes. POSIX desktop '
        r'installs now honor XDG_CONFIG_HOME ($XDG_CONFIG_HOME/fterm/) for '
        'settings, shaders, and themes.',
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
    title: 'GLSL Shader Editor, Resize Bypass & Watchdog Budgets',
    description:
        r'Edit custom .glsl shaders in a split tab (Ctrl+\ e) with '
        'copy/cut/paste (Cmd/Ctrl+C/X/V), undo/redo, a Save As prompt, '
        r'instant Emergency Stop (Ctrl+Shift+F6 / Ctrl+\ 0), per-shader '
        'watchdog frame budgets (1ms to 2000ms or Unlimited via Settings or '
        '// @fterm-frame-budget:), and automatic shader bypass while resizing '
        'windows or splits.',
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
