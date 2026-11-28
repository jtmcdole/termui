import 'package:material_ui/material_ui.dart';

/// Semantic version of `fterm` that [whatsNewHighlights] was authored for.
///
/// `.github/workflows/release-fterm-prepare.yml` compares the `major.minor`
/// pair of this constant against the bumped `apps/fterm/pubspec.yaml` version
/// and adds a refresh reminder to the release PR whenever a minor or major
/// release advances ahead of these cards.
const String whatsNewContentVersion = '0.9.0';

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
  WhatsNewHighlight(
    id: 'kitty-protocol-expansion',
    icon: Icons.layers_outlined,
    title: 'Expanded Kitty Protocol Support',
    description:
        'Renders 3-pass Kitty graphics layering, cropping, animations '
        '(a=f/a/c), and OSC 66 scaled multi-cell text across GPU and WebGL2, '
        'plus XTGETTCAP, DECRQSS, color stacks (OSC 30001 / CSI #P/#Q), and '
        'DECSET 2048 resizes.',
  ),
  WhatsNewHighlight(
    id: 'clipboard-and-local-media',
    icon: Icons.content_paste,
    title: 'Clipboard Policies & Kitty Local Media Settings',
    description:
        'Configure live OSC 52 and OSC 5522 clipboard write/read policies and '
        'opt-in local file, temp, and shared-memory Kitty graphics uploads '
        '(t=f, t=t, t=s) directly in System Settings.',
  ),
  WhatsNewHighlight(
    id: 'osc22-pointer-shapes',
    icon: Icons.mouse_outlined,
    title: 'Dynamic Mouse Pointer Shapes (OSC 22)',
    description:
        'Terminal apps can switch the mouse cursor live across all 35 CSS/W3C '
        'pointer shapes (pointer, text, grab, resize handles, and more) with '
        'automatic stack push/pop and OSC 22 capability queries.',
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
    id: 'blender-settings',
    icon: Icons.tune,
    title: 'Blender-Style Settings Overhaul & Live Search',
    description:
        'Navigate categorized sidebar panels with collapsible sections, '
        'cross-category live search with per-section match badges, and unified '
        'controls synced with the Command Palette.',
    action: .openSettings,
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
