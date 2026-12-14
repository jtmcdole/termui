import 'package:material_ui/material_ui.dart';

/// Semantic version of `fterm` that [whatsNewHighlights] was authored for.
///
/// `.github/workflows/release-fterm-prepare.yml` compares the `major.minor`
/// pair of this constant against the bumped `apps/fterm/pubspec.yaml` version
/// and adds a refresh reminder to the release PR whenever a minor or major
/// release advances ahead of these cards.
const String whatsNewContentVersion = '0.12.1';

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
    id: 'configurable-scrollback-length',
    icon: Icons.history,
    title: 'Configurable Scrollback Length',
    description:
        'Adjust primary-screen scrollback retention (0 to 100,000 lines, '
        'default 5,000) with a live slider and inline numeric input under '
        'Settings > System or in the Command Palette, override per session '
        'via --scrollback-lines, and propagate overrides to new remote '
        'shells over authenticated wss:// relays (protocol v12).',
    action: .openSettings,
  ),
  WhatsNewHighlight(
    id: 'tab-colors-and-tracking',
    icon: Icons.palette_outlined,
    title: 'Custom Tab Colors & Auto-Color Tracking',
    description:
        'Tint tabs from a customizable Charm-inspired palette with a '
        'Blender-style HSV picker, adjustable background opacity, and exact, '
        'glob, or regex auto-color rules with Off, On Open, or Live title '
        'tracking under Settings > Interface.',
  ),
  WhatsNewHighlight(
    id: 'kitty-gpu-performance',
    icon: Icons.speed,
    title: 'Zero-Decode Kitty RGB24 & GPU Texture Recycling',
    description:
        'Preserves raw format=24 RGB24 Kitty frames end-to-end (including '
        'termui_cast wire protocol v11), unpacks them directly on GPU without '
        'CPU ui.Image decoding, recycles evicted GPU textures via a '
        'frame-quarantined pool, and prunes detached pane caches immediately.',
  ),
  WhatsNewHighlight(
    id: 'custom-fonts',
    icon: Icons.format_size,
    title: 'Custom Bundled, System & Google Fonts',
    description:
        'Pick from bundled fonts, installed OS fonts, or Google Fonts '
        'monospace families under Settings > Typography with a live specimen '
        'preview and instant glyph-atlas hot-swap.',
  ),
  WhatsNewHighlight(
    id: 'tls-custom-ca-tokens',
    icon: Icons.security_outlined,
    title: 'In-App TLS, Custom CA Trust & Live Tokens',
    description:
        'Terminate HTTPS/WSS directly in termui_cast_server with ACME '
        'HTTP-01 and live tokens.yaml reloads, and trust custom PEM CA '
        'bundles on desktop from the Connect to Relay dialog.',
  ),
  WhatsNewHighlight(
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
  WhatsNewHighlight(
    id: 'shader-editor-estop',
    icon: Icons.code,
    title: 'Built-In GLSL Shader Editor & Emergency Stop',
    description:
        'Edit custom Ghostty .glsl shaders in a split tab (Ctrl+\\ e) with '
        'live debounced compile, Save As (Alt+S / Cmd+S), GPU watchdog '
        'recovery, and instant Emergency Stop (Ctrl+Shift+F6 / Ctrl+\\ 0).',
  ),
  WhatsNewHighlight(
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
