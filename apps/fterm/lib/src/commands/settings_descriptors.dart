import 'package:flutter/foundation.dart' show ValueKey;
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show DockPosition, ThemeAppearanceMode;
import 'package:termui_flutter/termui_flutter.dart'
    show ShaderAnimationMode, ShaderBackendKind;

import '../settings_storage.dart';
import '../themes/theme_catalog_models.dart' show coreFtermBuiltInThemes;
import '../workspace/fterm_workspace_controller.dart';
import '../workspace/tab_color_palette.dart';
import 'fterm_capability_context.dart';
import 'fterm_descriptor_models.dart';
import 'shortcut_catalog.dart';

final String _themePresetKeywords = <String>[
  'theme color scheme palette dark light appearance custom import ghostty',
  for (final theme in coreFtermBuiltInThemes) '${theme.id} ${theme.name}',
  'catppuccin gruvbox tokyonight dracula nord',
].join(' ');

String _formatPercent(double value) =>
    '${(value.clamp(0.0, 1.0) * 100).round()}%';

String _formatFontSize(double size) => size == size.roundToDouble()
    ? '${size.toInt()} pt'
    : '${size.toStringAsFixed(1)} pt';

String _metaKeyPolicySummary(
  FtermWorkspaceController ws,
  FtermCapabilityContext ctx,
) => switch (ws.preferences.metaKeyMode) {
  .passThrough =>
    ctx.isWeb
        ? 'Always passes unhandled Meta/Cmd chords to the browser.'
        : 'Always passes unhandled Meta/Cmd chords to the OS.',
  .kitty =>
    'Claims unhandled Meta/Cmd chords when Kitty keyboard protocol is active; '
        'passes through in legacy mode.',
  .auto when ctx.isWeb =>
    'Auto (Web): passes unhandled Meta/Cmd chords to the browser.',
  .auto when ctx.isMacOs =>
    'Auto (macOS): passes unhandled Cmd chords to macOS.',
  .auto =>
    'Auto (Desktop): claims unhandled Meta chords when Kitty keyboard '
        'protocol is active.',
};

const List<FtermEnumOption<DockPosition>> _dockPositionOptions =
    <FtermEnumOption<DockPosition>>[
      FtermEnumOption<DockPosition>(
        idSuffix: 'top',
        value: .top,
        label: 'Top',
        settingsKey: ValueKey('settings-dock-top'),
      ),
      FtermEnumOption<DockPosition>(
        idSuffix: 'left',
        value: .left,
        label: 'Left',
        settingsKey: ValueKey('settings-dock-left'),
      ),
      FtermEnumOption<DockPosition>(
        idSuffix: 'hidden',
        value: .hidden,
        label: 'Hidden',
        settingsKey: ValueKey('settings-dock-hidden'),
      ),
    ];

const List<FtermEnumOption<WindowStartupPolicy>> _windowStartupPolicyOptions =
    <FtermEnumOption<WindowStartupPolicy>>[
      FtermEnumOption<WindowStartupPolicy>(
        idSuffix: 'rememberLast',
        value: .rememberLast,
        label: 'Remember Last',
        settingsKey: ValueKey('settings-window-policy-remember'),
        extraKeywords: 'remember last previous geometry',
      ),
      FtermEnumOption<WindowStartupPolicy>(
        idSuffix: 'customDefault',
        value: .customDefault,
        label: 'Custom Default',
        settingsKey: ValueKey('settings-window-policy-custom'),
        extraKeywords: 'custom default fixed dimensions',
      ),
      FtermEnumOption<WindowStartupPolicy>(
        idSuffix: 'systemDefault',
        value: .systemDefault,
        label: 'System Default',
        settingsKey: ValueKey('settings-window-policy-system'),
        extraKeywords: 'system os window manager default',
      ),
    ];

String _windowStartupPolicySummary(
  FtermWorkspaceController ws,
  FtermCapabilityContext _,
) => switch (ws.windowStartupPolicy) {
  .rememberLast => switch (ws.lastWindowGeometry) {
    final geom? =>
      'Restores last bounds (${_formatWindowGeometrySummary(geom)}).',
    null => 'Restores window size and placement from your previous session.',
  },
  .customDefault => switch (ws.customWindowGeometry) {
    final geom? =>
      'Launches at custom bounds (${_formatWindowGeometrySummary(geom)}).',
    null =>
      'Configure a custom default width, height, and optional screen position.',
  },
  .systemDefault =>
    'Uses the operating system default window size and placement.',
};

String _formatWindowGeometrySummary(WindowGeometry geom) {
  final size = '${geom.width.round()}×${geom.height.round()}';
  final pos = geom.hasPosition
      ? ' at ${geom.x!.round()}, ${geom.y!.round()}'
      : '';
  final max = geom.maximized ? ', maximized' : '';
  return '$size$pos$max';
}

const List<FtermEnumOption<LinuxWindowDecorationMode>>
_linuxWindowDecorationOptions = <FtermEnumOption<LinuxWindowDecorationMode>>[
  FtermEnumOption<LinuxWindowDecorationMode>(
    idSuffix: 'integrated',
    value: .integrated,
    label: 'Integrated',
    settingsKey: ValueKey('settings-linux-decorations-integrated'),
    extraKeywords: 'integrated compact single tabbar csd shadow',
  ),
  FtermEnumOption<LinuxWindowDecorationMode>(
    idSuffix: 'system',
    value: .system,
    label: 'System',
    settingsKey: ValueKey('settings-linux-decorations-system'),
    extraKeywords: 'system native titlebar ssd kde breeze gnome headerbar',
  ),
];

String _linuxWindowDecorationSummary(
  FtermWorkspaceController ws,
  FtermCapabilityContext _,
) => switch (ws.linuxWindowDecorationMode) {
  .integrated =>
    'Compact 28px tab bar with GTK drop shadow and outer resize borders.',
  .system => 'Native desktop titlebar (KDE Breeze / GNOME) without Flutter window buttons.',
};

const List<FtermEnumOption<WindowsWindowDecorationMode>>
_windowsWindowDecorationOptions =
    <FtermEnumOption<WindowsWindowDecorationMode>>[
      FtermEnumOption<WindowsWindowDecorationMode>(
        idSuffix: 'integrated',
        value: .integrated,
        label: 'Integrated',
        settingsKey: ValueKey('settings-windows-decorations-integrated'),
        extraKeywords: 'integrated compact single tabbar caption',
      ),
      FtermEnumOption<WindowsWindowDecorationMode>(
        idSuffix: 'system',
        value: .system,
        label: 'System',
        settingsKey: ValueKey('settings-windows-decorations-system'),
        extraKeywords: 'system native titlebar win32 caption',
      ),
    ];

String _windowsWindowDecorationSummary(
  FtermWorkspaceController ws,
  FtermCapabilityContext _,
) => switch (ws.activeWindowsWindowDecorationMode) {
  .integrated => 'Compact 28px tab bar with Windows caption buttons, native shadow, snap, and resize borders.',
  .system => 'Standard Windows title bar above the tab bar.',
};

const List<FtermEnumOption<ThemeAppearanceMode>> _appearanceModeOptions =
    <FtermEnumOption<ThemeAppearanceMode>>[
      FtermEnumOption<ThemeAppearanceMode>(
        idSuffix: 'system',
        value: .system,
        label: 'System',
        settingsKey: ValueKey('settings-appearance-system'),
        extraKeywords: 'system',
      ),
      FtermEnumOption<ThemeAppearanceMode>(
        idSuffix: 'dark',
        value: .dark,
        label: 'Dark',
        settingsKey: ValueKey('settings-appearance-dark'),
        extraKeywords: 'dark',
      ),
      FtermEnumOption<ThemeAppearanceMode>(
        idSuffix: 'light',
        value: .light,
        label: 'Light',
        settingsKey: ValueKey('settings-appearance-light'),
        extraKeywords: 'light',
      ),
    ];

const List<FtermEnumOption<ShaderBackendKind?>> _shaderBackendOptions =
    <FtermEnumOption<ShaderBackendKind?>>[
      FtermEnumOption<ShaderBackendKind?>(
        idSuffix: 'auto',
        value: null,
        label: 'Auto',
        settingsKey: ValueKey('settings-shader-backend-auto'),
        extraKeywords: 'impeller webgl auto enable',
      ),
      FtermEnumOption<ShaderBackendKind?>(
        idSuffix: 'disabled',
        value: .disabled,
        label: 'Disabled',
        settingsKey: ValueKey('settings-shader-backend-disabled'),
        extraKeywords: 'disabled off rollback',
      ),
    ];

const List<FtermEnumOption<ShaderAnimationMode>> _shaderAnimationOptions =
    <FtermEnumOption<ShaderAnimationMode>>[
      FtermEnumOption<ShaderAnimationMode>(
        idSuffix: 'always',
        value: .always,
        label: 'Always',
        settingsKey: ValueKey('settings-shader-anim-always'),
        extraKeywords: 'always',
      ),
      FtermEnumOption<ShaderAnimationMode>(
        idSuffix: 'focused',
        value: .focused,
        label: 'Focused',
        settingsKey: ValueKey('settings-shader-anim-focused'),
        extraKeywords: 'focused',
      ),
      FtermEnumOption<ShaderAnimationMode>(
        idSuffix: 'onActivity',
        value: .onActivity,
        label: 'On Activity',
        settingsKey: ValueKey('settings-shader-anim-onActivity'),
        extraKeywords: 'on_activity',
      ),
      FtermEnumOption<ShaderAnimationMode>(
        idSuffix: 'staticOnly',
        value: .staticOnly,
        label: 'Static',
        settingsKey: ValueKey('settings-shader-anim-staticOnly'),
        extraKeywords: 'static',
      ),
    ];

const List<FtermEnumOption<int?>> _maxShaderFpsOptions =
    <FtermEnumOption<int?>>[
      FtermEnumOption<int?>(
        idSuffix: 'uncapped',
        value: null,
        label: 'Uncapped',
        settingsKey: ValueKey('settings-max-shader-fps-auto'),
        extraKeywords: 'Uncapped',
      ),
      FtermEnumOption<int?>(
        idSuffix: '120',
        value: 120,
        label: '120 FPS',
        settingsKey: ValueKey('settings-max-shader-fps-120'),
        extraKeywords: '120 FPS',
      ),
      FtermEnumOption<int?>(
        idSuffix: '60',
        value: 60,
        label: '60 FPS',
        settingsKey: ValueKey('settings-max-shader-fps-60'),
        extraKeywords: '60 FPS',
      ),
      FtermEnumOption<int?>(
        idSuffix: '30',
        value: 30,
        label: '30 FPS',
        settingsKey: ValueKey('settings-max-shader-fps-30'),
        extraKeywords: '30 FPS',
      ),
    ];

const List<FtermEnumOption<CliShaderPolicy>> _localCliShaderPolicyOptions =
    <FtermEnumOption<CliShaderPolicy>>[
      FtermEnumOption<CliShaderPolicy>(
        idSuffix: 'disabled',
        value: .disabled,
        label: 'Disabled',
        extraKeywords: 'disabled',
      ),
      FtermEnumOption<CliShaderPolicy>(
        idSuffix: 'presetsAndTransforms',
        value: .presetsAndTransforms,
        label: 'Presets & Transforms',
        extraKeywords: 'presets_and_transforms',
      ),
      FtermEnumOption<CliShaderPolicy>(
        idSuffix: 'promptCustomGlsl',
        value: .promptCustomGlsl,
        label: 'Prompt Custom GLSL',
        extraKeywords: 'prompt_custom_glsl',
      ),
      FtermEnumOption<CliShaderPolicy>(
        idSuffix: 'allowLocalCustomGlsl',
        value: .allowLocalCustomGlsl,
        label: 'Allow Local GLSL (Dev)',
        extraKeywords: 'allow_local_custom_glsl',
      ),
    ];

const List<FtermEnumOption<CliShaderPolicy>> _remoteCliShaderPolicyOptions =
    <FtermEnumOption<CliShaderPolicy>>[
      FtermEnumOption<CliShaderPolicy>(
        idSuffix: 'disabled',
        value: .disabled,
        label: 'Disabled',
        extraKeywords: 'disabled',
      ),
      FtermEnumOption<CliShaderPolicy>(
        idSuffix: 'presetsAndTransforms',
        value: .presetsAndTransforms,
        label: 'Presets & Transforms',
        extraKeywords: 'presets_and_transforms',
      ),
      FtermEnumOption<CliShaderPolicy>(
        idSuffix: 'promptCustomGlsl',
        value: .promptCustomGlsl,
        label: 'Prompt Custom GLSL',
        extraKeywords: 'prompt_custom_glsl',
      ),
    ];

const List<FtermEnumOption<CliFullPaneShaderMode>> _cliStackingOptions =
    <FtermEnumOption<CliFullPaneShaderMode>>[
      FtermEnumOption<CliFullPaneShaderMode>(
        idSuffix: 'cliBeforeUser',
        value: .cliBeforeUser,
        label: 'CLI Before User',
        settingsKey: ValueKey('settings-cli-full-pane-mode-cli_before_user'),
        extraKeywords: 'cli_before_user',
      ),
      FtermEnumOption<CliFullPaneShaderMode>(
        idSuffix: 'cliReplacesUser',
        value: .cliReplacesUser,
        label: 'CLI Replaces User',
        settingsKey: ValueKey('settings-cli-full-pane-mode-cli_replaces_user'),
        extraKeywords: 'cli_replaces_user',
      ),
      FtermEnumOption<CliFullPaneShaderMode>(
        idSuffix: 'askOnConflict',
        value: .askOnConflict,
        label: 'Ask on Conflict',
        settingsKey: ValueKey('settings-cli-full-pane-mode-ask_on_conflict'),
        extraKeywords: 'ask_on_conflict',
      ),
    ];

const List<FtermEnumOption<FtermMetaKeyMode>> _metaKeyModeOptions =
    <FtermEnumOption<FtermMetaKeyMode>>[
      FtermEnumOption<FtermMetaKeyMode>(
        idSuffix: 'auto',
        value: .auto,
        label: 'Auto',
        settingsKey: ValueKey('settings-meta-mode-auto'),
      ),
      FtermEnumOption<FtermMetaKeyMode>(
        idSuffix: 'passThrough',
        value: .passThrough,
        label: 'Pass Through',
        settingsKey: ValueKey('settings-meta-mode-passThrough'),
      ),
      FtermEnumOption<FtermMetaKeyMode>(
        idSuffix: 'kitty',
        value: .kitty,
        label: 'Kitty Only',
        settingsKey: ValueKey('settings-meta-mode-kitty'),
      ),
    ];

const List<FtermEnumOption<String?>> _posixShellPresetOptions =
    <FtermEnumOption<String?>>[
      FtermEnumOption<String?>(
        idSuffix: 'default',
        value: null,
        label: r'Default ($SHELL)',
        settingsKey: ValueKey('settings-shell-preset-default'),
        extraKeywords: r'Default ($SHELL)',
      ),
      FtermEnumOption<String?>(
        idSuffix: 'zsh',
        value: 'zsh',
        label: 'zsh',
        settingsKey: ValueKey('settings-shell-preset-zsh'),
        extraKeywords: 'zsh',
      ),
      FtermEnumOption<String?>(
        idSuffix: 'bash',
        value: 'bash',
        label: 'bash',
        settingsKey: ValueKey('settings-shell-preset-bash'),
        extraKeywords: 'bash',
      ),
      FtermEnumOption<String?>(
        idSuffix: 'sh',
        value: 'sh',
        label: 'sh',
        settingsKey: ValueKey('settings-shell-preset-sh'),
        extraKeywords: 'sh',
      ),
    ];

const List<FtermEnumOption<String?>> _windowsShellPresetOptions =
    <FtermEnumOption<String?>>[
      FtermEnumOption<String?>(
        idSuffix: 'default',
        value: null,
        label: 'Default',
        settingsKey: ValueKey('settings-shell-preset-default'),
        extraKeywords: 'Default',
      ),
      FtermEnumOption<String?>(
        idSuffix: 'pwsh',
        value: 'pwsh',
        label: 'pwsh',
        settingsKey: ValueKey('settings-shell-preset-pwsh'),
        extraKeywords: 'pwsh',
      ),
      FtermEnumOption<String?>(
        idSuffix: 'powershell',
        value: 'powershell.exe',
        label: 'PowerShell',
        settingsKey: ValueKey('settings-shell-preset-powershell'),
        extraKeywords: 'PowerShell powershell.exe',
      ),
      FtermEnumOption<String?>(
        idSuffix: 'cmd',
        value: 'cmd.exe',
        label: 'cmd',
        settingsKey: ValueKey('settings-shell-preset-cmd'),
        extraKeywords: 'cmd cmd.exe',
      ),
    ];

const List<FtermEnumOption<GpuDriverPreference>> _gpuDriverOptions =
    <FtermEnumOption<GpuDriverPreference>>[
      FtermEnumOption<GpuDriverPreference>(
        idSuffix: 'auto',
        value: .auto,
        label: 'Auto',
        settingsKey: ValueKey('settings-gpu-driver-auto'),
        extraKeywords: 'auto Auto',
      ),
      FtermEnumOption<GpuDriverPreference>(
        idSuffix: 'highPerformance',
        value: .highPerformance,
        label: 'High Performance',
        settingsKey: ValueKey('settings-gpu-driver-highPerformance'),
        extraKeywords: 'highPerformance High Performance',
      ),
      FtermEnumOption<GpuDriverPreference>(
        idSuffix: 'powerSaving',
        value: .powerSaving,
        label: 'Power Saving',
        settingsKey: ValueKey('settings-gpu-driver-powerSaving'),
        extraKeywords: 'powerSaving Power Saving',
      ),
    ];

// ---------------------------------------------------------------------------
// Interface settings
// ---------------------------------------------------------------------------

final FtermEnumSettingDescriptor<DockPosition> _interfaceDockPosition =
    FtermEnumSettingDescriptor<DockPosition>(
      id: 'interface-dock-position',
      paletteIdPrefix: 'interface.dock',
      section: .interface,
      panelId: 'interface-tab-bar',
      panelTitle: 'Tab Bar',
      settingsLabel: 'Tab Bar Position',
      renderStyle: .segmented,
      paletteCategory: 'Interface',
      paletteTitlePrefix: 'Dock Position',
      keywords: 'dock tab bar position top left hidden chrome tabs layout',
      icon: Icons.view_quilt_outlined,
      optionsBuilder: (_) => _dockPositionOptions,
      read: (ws) => ws.dockPosition,
      write: (ws, pos) => ws.setDockPosition(pos),
    );

final FtermToggleSettingDescriptor _interfaceAutoHideTab =
    FtermToggleSettingDescriptor(
      id: 'interface-auto-hide-tab',
      paletteId: 'settings.toggle.auto_hide_single_tab',
      section: .interface,
      panelId: 'interface-tab-bar',
      panelTitle: 'Tab Bar',
      controlKey: const ValueKey('settings-auto-hide-single'),
      settingsLabel: 'Auto-Hide Single Tab',
      settingsCaption: 'Hide tab bar when only one tab is open',
      searchTitle: 'Auto-hide tab bar on single tab',
      paletteCategory: 'Settings',
      paletteTitle: 'Toggle Auto-Hide Single Tab',
      keywords: 'tab bar auto hide single compact minimal interface',
      icon: Icons.tune,
      read: (ws) => ws.preferences.autoHideSingleTab,
      write: (ws, value) => ws.updatePreferences(
        ws.preferences.copyWith(autoHideSingleTab: value),
      ),
    );

final FtermSliderSettingDescriptor _interfaceTabColorOpacity =
    FtermSliderSettingDescriptor(
      id: 'interface-tab-color-opacity',
      paletteId: 'interface.tab_color_opacity',
      section: .interface,
      panelId: 'interface-tab-colors',
      panelTitle: 'Tab Colors',
      label: 'Tab Background Opacity',
      paletteCategory: 'Interface',
      keywords: 'tab color opacity alpha background transparency slider',
      icon: Icons.opacity,
      min: 0.0,
      max: 1.0,
      step: 0.05,
      sliderKey: const ValueKey('settings-tab-color-opacity-slider'),
      valueKey: const ValueKey('settings-tab-color-opacity-value'),
      formatValue: _formatPercent,
      read: (ws) => ws.tabColorOpacity,
      write: (ws, value) => ws.setTabColorOpacity(value),
    );

const List<FtermEnumOption<TabAutoColorMode>> _tabAutoColorModeOptions =
    <FtermEnumOption<TabAutoColorMode>>[
      FtermEnumOption<TabAutoColorMode>(
        idSuffix: 'off',
        value: .off,
        label: 'Off',
        settingsKey: ValueKey('settings-tab-auto-mode-off'),
        extraKeywords: 'off disabled pause',
      ),
      FtermEnumOption<TabAutoColorMode>(
        idSuffix: 'onOpen',
        value: .onOpen,
        label: 'On Open',
        settingsKey: ValueKey('settings-tab-auto-mode-onOpen'),
        extraKeywords: 'on open latch initial once',
      ),
      FtermEnumOption<TabAutoColorMode>(
        idSuffix: 'live',
        value: .live,
        label: 'Live',
        settingsKey: ValueKey('settings-tab-auto-mode-live'),
        extraKeywords: 'live follow title dynamic',
      ),
    ];

String _tabAutoColorModeSummary(
  FtermWorkspaceController ws,
  FtermCapabilityContext _,
) => switch (ws.tabAutoColorMode) {
  .off => 'Auto-color rules are paused; manually colored tabs stay colored.',
  .onOpen =>
    'Latches the first matching rule when a tab opens (or is renamed) '
        'without re-coloring on later title changes.',
  .live =>
    'Updates tab colors dynamically as shell titles change unless manually '
        'set or cleared.',
};

const FtermCustomSettingDescriptor _interfaceTabColors =
    FtermCustomSettingDescriptor(
      id: 'interface-tab-colors',
      section: .interface,
      panelId: 'interface-tab-colors',
      panelTitle: 'Tab Colors',
      title: 'Tab Color Palette (NAME=COLOR)',
      keywords:
          'tab color palette swatch custom group name=color hex argb hsv '
          'blender charm charple dolly julep zest',
    );

final FtermEnumSettingDescriptor<TabAutoColorMode> _interfaceTabAutoColorMode =
    FtermEnumSettingDescriptor<TabAutoColorMode>(
      id: 'interface-tab-auto-color-mode',
      paletteIdPrefix: 'interface.tab_auto_color_mode',
      section: .interface,
      panelId: 'interface-tab-colors',
      panelTitle: 'Tab Colors',
      settingsLabel: 'Auto-Color Mode',
      settingsHintBuilder: _tabAutoColorModeSummary,
      renderStyle: .segmented,
      paletteCategory: 'Interface',
      paletteTitlePrefix: 'Tab Auto-Color Mode',
      keywords: 'tab color auto mode off on open live follow title latch rules',
      icon: Icons.auto_fix_high_outlined,
      optionsBuilder: (_) => _tabAutoColorModeOptions,
      read: (ws) => ws.tabAutoColorMode,
      write: (ws, mode) => ws.setTabAutoColorMode(mode),
    );

const FtermCustomSettingDescriptor _interfaceTabAutoColorRules =
    FtermCustomSettingDescriptor(
      id: 'interface-tab-auto-color-rules',
      section: .interface,
      panelId: 'interface-tab-colors',
      panelTitle: 'Tab Colors',
      title: 'Tab Auto-Color Rules',
      keywords:
          'tab color auto match rule regex glob pattern pwsh shell title '
          'group',
      paletteExcludedReason:
          'Glob and regular expression tab auto-color rules managed via the '
          'Auto-Color Rules dialog in Settings.',
    );

final FtermToggleSettingDescriptor _interfaceCopyOnSelect =
    FtermToggleSettingDescriptor(
      id: 'interface-copy-on-select',
      paletteId: 'settings.toggle.copy_on_select',
      section: .interface,
      panelId: 'interface-clipboard',
      panelTitle: 'Clipboard & Selection',
      controlKey: const ValueKey('settings-copy-on-select'),
      settingsLabel: 'Copy on Selection',
      settingsCaption: 'Automatically copy highlighted mouse selections',
      searchTitle: 'Copy on mouse selection',
      paletteCategory: 'Settings',
      paletteTitle: 'Toggle Copy on Selection',
      keywords: 'clipboard yank highlight drag mouse select copy',
      icon: Icons.content_copy,
      read: (ws) => ws.copyOnSelect,
      write: (ws, value) => ws.setCopyOnSelect(value),
    );

final FtermToggleSettingDescriptor _interfaceLocalClipboardWrite =
    FtermToggleSettingDescriptor(
      id: 'interface-local-clipboard-write',
      paletteId: 'settings.toggle.local_clipboard_write',
      section: .interface,
      panelId: 'interface-clipboard',
      panelTitle: 'Clipboard & Selection',
      controlKey: const ValueKey('settings-local-clipboard-write'),
      settingsLabel: 'Local Clipboard Writes',
      settingsCaption:
          'Allow focused local shells to write clipboard (OSC 52 / OSC 5522)',
      searchTitle: 'Allow local OSC 52 / OSC 5522 clipboard writes',
      paletteCategory: 'Settings',
      paletteTitle: 'Toggle Local Clipboard Writes',
      keywords: 'osc52 osc5522 osc 52 5522 local clipboard write copy security',
      icon: Icons.content_paste,
      visibility: .localDesktopShell,
      read: (ws) => ws.preferences.localClipboardWrite,
      write: (ws, enabled) => ws.updatePreferences(
        ws.preferences.copyWith(localClipboardWrite: enabled),
      ),
    );

final FtermToggleSettingDescriptor _interfaceLocalClipboardRead =
    FtermToggleSettingDescriptor(
      id: 'interface-local-clipboard-read',
      paletteId: 'settings.toggle.local_clipboard_read',
      section: .interface,
      panelId: 'interface-clipboard',
      panelTitle: 'Clipboard & Selection',
      controlKey: const ValueKey('settings-local-clipboard-read'),
      settingsLabel: 'Local Clipboard Reads',
      settingsCaption:
          'Allow focused local shells to read clipboard (OSC 52 / OSC 5522)',
      searchTitle: 'Allow local OSC 52 / OSC 5522 clipboard reads',
      paletteCategory: 'Settings',
      paletteTitle: 'Toggle Local Clipboard Reads',
      keywords: 'osc52 osc5522 osc 52 5522 local clipboard read paste security',
      icon: Icons.content_paste_go,
      visibility: .localDesktopShell,
      read: (ws) => ws.preferences.localClipboardRead,
      write: (ws, enabled) => ws.updatePreferences(
        ws.preferences.copyWith(localClipboardRead: enabled),
      ),
    );

final FtermToggleSettingDescriptor _interfaceOsc52 =
    FtermToggleSettingDescriptor(
      id: 'interface-osc52',
      paletteId: 'settings.toggle.osc52',
      section: .interface,
      panelId: 'interface-clipboard',
      panelTitle: 'Clipboard & Selection',
      controlKey: const ValueKey('settings-osc52-toggle'),
      settingsLabel: 'Remote OSC 52 Writes',
      settingsCaption: 'Allow focused remote sessions to write clipboard',
      searchTitle: 'Allow focused remote OSC 52 clipboard writes',
      paletteCategory: 'Settings',
      paletteTitle: 'Toggle Remote OSC 52 Clipboard',
      keywords: 'osc52 osc 52 remote clipboard security paste copy',
      icon: Icons.content_paste,
      read: (ws) => ws.workspaceSettings.osc52Policy == .allowFocused,
      write: (ws, enabled) =>
          ws.setOsc52Policy(enabled ? .allowFocused : .deny),
    );

final FtermEnumSettingDescriptor<WindowStartupPolicy>
_interfaceWindowStartupPolicy = FtermEnumSettingDescriptor<WindowStartupPolicy>(
  id: 'interface-window-startup-policy',
  paletteIdPrefix: 'interface.window_startup',
  section: .interface,
  panelId: 'interface-window',
  panelTitle: 'Window',
  settingsLabel: 'Startup Size & Position',
  searchTitle: 'Window startup size and placement',
  settingsHintBuilder: _windowStartupPolicySummary,
  settingsHintKey: const ValueKey('settings-window-policy-hint'),
  renderStyle: .segmented,
  paletteCategory: 'Interface',
  paletteTitlePrefix: 'Window Startup',
  keywords:
      'window size position placement geometry remember last custom '
      'default startup bounds restore',
  icon: Icons.aspect_ratio,
  visibility: .desktopOnly,
  optionsBuilder: (_) => _windowStartupPolicyOptions,
  read: (ws) => ws.windowStartupPolicy,
  write: (ws, policy) => ws.setWindowStartupPolicy(policy),
);

const FtermCustomSettingDescriptor _interfaceWindowCustomBounds =
    FtermCustomSettingDescriptor(
      id: 'interface-window-custom-bounds',
      section: .interface,
      panelId: 'interface-window',
      panelTitle: 'Window',
      title: 'Custom Default Size & Position',
      keywords:
          'window custom default width height x y position placement '
          'maximized capture current reset bounds',
      visibility: .desktopOnly,
      paletteExcludedReason:
          'Numeric width, height, and screen coordinate inputs edited inline '
          'in Settings.',
    );

final FtermEnumSettingDescriptor<LinuxWindowDecorationMode>
_interfaceLinuxWindowDecorations =
    FtermEnumSettingDescriptor<LinuxWindowDecorationMode>(
      id: 'interface-linux-window-decorations',
      paletteIdPrefix: 'interface.linux_window_decorations',
      section: .interface,
      panelId: 'interface-window',
      panelTitle: 'Window',
      settingsLabel: 'Window Decorations',
      searchTitle: 'Linux Window Decorations (Integrated / System Titlebar)',
      settingsHintBuilder: _linuxWindowDecorationSummary,
      settingsHintKey: const ValueKey('settings-linux-decorations-hint'),
      renderStyle: .segmented,
      paletteCategory: 'Interface',
      paletteTitlePrefix: 'Window Decorations',
      keywords:
          'linux window decorations titlebar headerbar csd ssd integrated '
          'system kde breeze gnome frame border shadow restart',
      icon: Icons.web_asset,
      visibility: .linuxDesktop,
      optionsBuilder: (_) => _linuxWindowDecorationOptions,
      read: (ws) => ws.linuxWindowDecorationMode,
      write: (ws, mode) => ws.setLinuxWindowDecorationMode(mode),
    );

final FtermEnumSettingDescriptor<WindowsWindowDecorationMode>
_interfaceWindowsWindowDecorations =
    FtermEnumSettingDescriptor<WindowsWindowDecorationMode>(
      id: 'interface-windows-window-decorations',
      paletteIdPrefix: 'interface.windows_window_decorations',
      section: .interface,
      panelId: 'interface-window',
      panelTitle: 'Window',
      settingsLabel: 'Window Decorations',
      searchTitle: 'Windows Window Decorations (Integrated / System Titlebar)',
      settingsHintBuilder: _windowsWindowDecorationSummary,
      settingsHintKey: const ValueKey('settings-windows-decorations-hint'),
      renderStyle: .segmented,
      paletteCategory: 'Interface',
      paletteTitlePrefix: 'Window Decorations',
      keywords:
          'windows window decorations titlebar caption integrated system snap '
          'frame border shadow',
      icon: Icons.web_asset,
      visibility: .windowsDesktop,
      optionsBuilder: (_) => _windowsWindowDecorationOptions,
      read: (ws) => ws.activeWindowsWindowDecorationMode,
      write: (ws, mode) => ws.setWindowsWindowDecorationMode(mode),
    );

// ---------------------------------------------------------------------------
// Themes settings
// ---------------------------------------------------------------------------

final FtermEnumSettingDescriptor<ThemeAppearanceMode> _themesAppearanceMode =
    FtermEnumSettingDescriptor<ThemeAppearanceMode>(
      id: 'themes-appearance-mode',
      paletteIdPrefix: 'appearance.mode',
      section: .themes,
      panelId: 'themes-appearance',
      panelTitle: 'Theme & Appearance',
      settingsLabel: 'Appearance Mode',
      renderStyle: .segmented,
      paletteCategory: 'Appearance',
      paletteTitlePrefix: 'Mode',
      keywords: 'appearance mode theme system dark light brightness color',
      icon: Icons.brightness_6_outlined,
      optionsBuilder: (_) => _appearanceModeOptions,
      read: (ws) => ws.workspaceSettings.themeSettings.appearanceMode,
      write: (ws, mode) => ws.setThemeSettings(
        ws.workspaceSettings.themeSettings.copyWith(appearanceMode: mode),
      ),
    );

final FtermCustomSettingDescriptor _themesPreset = FtermCustomSettingDescriptor(
  id: 'themes-preset',
  section: .themes,
  panelId: 'themes-appearance',
  panelTitle: 'Theme & Appearance',
  title: 'Theme Preset',
  keywords: _themePresetKeywords,
);

final FtermSliderSettingDescriptor _themesBgOpacity =
    FtermSliderSettingDescriptor(
      id: 'themes-bg-opacity',
      paletteId: 'appearance.background_opacity',
      section: .themes,
      panelId: 'themes-background',
      panelTitle: 'Background',
      label: 'Background Opacity',
      paletteCategory: 'Appearance',
      keywords:
          'background opacity transparency alpha translucent glass slider',
      icon: Icons.opacity,
      min: 0.0,
      max: 1.0,
      step: 0.05,
      sliderKey: const ValueKey('settings-background-opacity-slider'),
      valueKey: const ValueKey('settings-background-opacity-value'),
      formatValue: _formatPercent,
      read: (ws) => ws.backgroundOpacity,
      write: (ws, value) => ws.setBackgroundOpacity(value),
    );

const FtermCustomSettingDescriptor _themesWallpaper =
    FtermCustomSettingDescriptor(
      id: 'themes-wallpaper',
      section: .themes,
      panelId: 'themes-background',
      panelTitle: 'Background',
      title: 'Wallpaper',
      keywords: 'background image png jpeg webp picture wallpaper',
    );

// ---------------------------------------------------------------------------
// Typography settings
// ---------------------------------------------------------------------------

final FtermCustomSettingDescriptor
_typographyFontFamily = FtermCustomSettingDescriptor(
  id: 'typography-font-family',
  section: .typography,
  panelId: 'typography-font',
  panelTitle: 'Typography',
  title: 'Font Family',
  keywords:
      'font family typeface monospace nerd os system google fonts typography',
);

final FtermSliderSettingDescriptor _typographyFontSize =
    FtermSliderSettingDescriptor(
      id: 'typography-font-size',
      paletteId: 'appearance.font_size',
      section: .typography,
      panelId: 'typography-font',
      panelTitle: 'Typography',
      label: 'Font Size',
      paletteCategory: 'Appearance',
      keywords: 'font size text zoom pt points scale typography slider',
      icon: Icons.format_size,
      min: FtermPreferences.minFontSize,
      max: FtermPreferences.maxFontSize,
      step: 1.0,
      divisions: (FtermPreferences.maxFontSize - FtermPreferences.minFontSize)
          .round(),
      usesCustomSettingsWidget: true,
      formatValue: _formatFontSize,
      read: (ws) => ws.effectiveFontSize,
      write: (ws, value) => ws.setFontSize(value),
    );

// ---------------------------------------------------------------------------
// Shaders settings
// ---------------------------------------------------------------------------

final FtermEnumSettingDescriptor<ShaderBackendKind?> _shadersBackend =
    FtermEnumSettingDescriptor<ShaderBackendKind?>(
      id: 'shaders-backend',
      paletteIdPrefix: 'shader.backend',
      section: .shaders,
      panelId: 'shaders-pipeline',
      panelTitle: 'Pipeline & Actions',
      settingsLabel: 'Shader Backend',
      renderStyle: .segmented,
      paletteCategory: 'Shader',
      paletteTitlePrefix: 'Backend',
      keywords: 'shader backend gpu impeller webgl auto disabled shaders',
      icon: Icons.memory_outlined,
      optionsBuilder: (_) => _shaderBackendOptions,
      read: (ws) => ws.shaderBackendOverride == .disabled ? .disabled : null,
      write: (ws, override) => ws.setShaderBackendOverride(override),
    );

const FtermCustomSettingDescriptor _shadersActions =
    FtermCustomSettingDescriptor(
      id: 'shaders-actions',
      section: .shaders,
      panelId: 'shaders-pipeline',
      panelTitle: 'Pipeline & Actions',
      title: 'Shader Editor, Folder & Web GLSL Upload',
      keywords:
          'new shader tab open folder upload web glsl shadertoy ghostty '
          'reload ctrl shift f5',
    );

const FtermCustomSettingDescriptor _shadersBgChain =
    FtermCustomSettingDescriptor(
      id: 'shaders-bg-chain',
      section: .shaders,
      panelId: 'shaders-background',
      panelTitle: 'Background Shaders',
      title: 'Background Shader Chain',
      keywords: 'wallpaper_wave background pass chain glsl order',
    );

const FtermCustomSettingDescriptor _shadersFgChain =
    FtermCustomSettingDescriptor(
      id: 'shaders-fg-chain',
      section: .shaders,
      panelId: 'shaders-foreground',
      panelTitle: 'Foreground Shaders',
      title: 'Foreground Shader Chain',
      keywords:
          'crt scanline phosphor glow cursor_glow scanline_overlay '
          'crt_lottes phosphor_glow retro_phosphor postprocess pass chain glsl',
    );

const FtermCustomSettingDescriptor _shadersCustomPath =
    FtermCustomSettingDescriptor(
      id: 'shaders-custom-path',
      section: .shaders,
      panelId: 'shaders-custom-params',
      panelTitle: 'Custom Shaders & Parameters',
      title: 'Add Custom .glsl Path',
      keywords: 'custom glsl file path shadertoy ghostty',
      visibility: .desktopOnly,
      paletteExcludedReason:
          'Free-form local .glsl file path input edited inline in Settings.',
    );

const FtermCustomSettingDescriptor _shadersParams =
    FtermCustomSettingDescriptor(
      id: 'shaders-params',
      section: .shaders,
      panelId: 'shaders-custom-params',
      panelTitle: 'Custom Shaders & Parameters',
      title: 'Shader Parameters (uParams0)',
      keywords: 'uparams uniforms sliders intensity x y z',
    );

const FtermCustomSettingDescriptor _shadersFrameBudget =
    FtermCustomSettingDescriptor(
      id: 'shaders-frame-budget',
      section: .shaders,
      panelId: 'shaders-custom-params',
      panelTitle: 'Custom Shaders & Parameters',
      title: 'Watchdog Frame Budget (Per Custom Shader)',
      keywords:
          'watchdog frame budget slow e-stop estop 33ms unlimited override '
          'custom shader timeout',
      paletteExcludedReason:
          'Per-custom-shader watchdog frame budget dropdown configured inline '
          'in Settings.',
    );

final FtermEnumSettingDescriptor<ShaderAnimationMode> _shadersAnimationMode =
    FtermEnumSettingDescriptor<ShaderAnimationMode>(
      id: 'shaders-animation-mode',
      paletteIdPrefix: 'shader.animation',
      section: .shaders,
      panelId: 'shaders-playback',
      panelTitle: 'Playback & Frame Pacing',
      settingsLabel: 'Animation Mode',
      searchTitle: 'Shader Animation Mode',
      renderStyle: .segmented,
      paletteCategory: 'Shader',
      paletteTitlePrefix: 'Animation Mode',
      keywords:
          'shader animation playback focused always on activity static itime '
          'idle',
      icon: Icons.animation,
      optionsBuilder: (_) => _shaderAnimationOptions,
      read: (ws) => ws.shaderAnimationMode,
      write: (ws, mode) => ws.setShaderAnimationMode(mode),
    );

final FtermEnumSettingDescriptor<int?> _shadersMaxFps =
    FtermEnumSettingDescriptor<int?>(
      id: 'shaders-max-fps',
      paletteIdPrefix: 'shader.max_fps',
      section: .shaders,
      panelId: 'shaders-playback',
      panelTitle: 'Playback & Frame Pacing',
      settingsLabel: 'Max Shader FPS',
      settingsHintBuilder: (_, _) =>
          'Cap to 60 or 120 FPS on integrated graphics for smoother pacing.',
      renderStyle: .segmented,
      paletteCategory: 'Shader',
      paletteTitlePrefix: 'Max FPS',
      keywords:
          'shader fps frame rate cap uncapped 120 60 30 pacing battery '
          'integrated',
      icon: Icons.speed,
      optionsBuilder: (_) => _maxShaderFpsOptions,
      read: (ws) => ws.maxShaderFps,
      write: (ws, maxFps) => ws.setMaxShaderFps(maxFps),
    );

const List<FtermEnumOption<TabAutoMatchMode>> _tabAutoShaderModeOptions =
    <FtermEnumOption<TabAutoMatchMode>>[
      FtermEnumOption<TabAutoMatchMode>(
        idSuffix: 'off',
        value: .off,
        label: 'Off',
        settingsKey: ValueKey('settings-tab-shader-auto-mode-off'),
        extraKeywords: 'off disabled pause',
      ),
      FtermEnumOption<TabAutoMatchMode>(
        idSuffix: 'onOpen',
        value: .onOpen,
        label: 'On Open',
        settingsKey: ValueKey('settings-tab-shader-auto-mode-onOpen'),
        extraKeywords: 'on open latch initial once',
      ),
      FtermEnumOption<TabAutoMatchMode>(
        idSuffix: 'live',
        value: .live,
        label: 'Live',
        settingsKey: ValueKey('settings-tab-shader-auto-mode-live'),
        extraKeywords: 'live follow title dynamic',
      ),
    ];

String _tabAutoShaderModeSummary(
  FtermWorkspaceController ws,
  FtermCapabilityContext _,
) => switch (ws.tabAutoShaderMode) {
  .off =>
    'Auto-shader rules are paused; manually pinned tab shaders stay active.',
  .onOpen =>
    'Latches the first matching rule when a tab or split opens (or is '
        'renamed) without re-evaluating on later title changes.',
  .live =>
    'Updates per-pane shaders dynamically as shell titles change unless '
        'manually pinned or cleared.',
};

final FtermEnumSettingDescriptor<TabAutoMatchMode> _shadersTabAutoMode =
    FtermEnumSettingDescriptor<TabAutoMatchMode>(
      id: 'shaders-tab-auto-mode',
      paletteIdPrefix: 'shader.tab_auto_mode',
      section: .shaders,
      panelId: 'shaders-tab-rules',
      panelTitle: 'Tab Shaders',
      settingsLabel: 'Auto-Shader Mode',
      settingsHintBuilder: _tabAutoShaderModeSummary,
      renderStyle: .segmented,
      paletteCategory: 'Shader',
      paletteTitlePrefix: 'Tab Auto-Shader Mode',
      keywords:
          'tab shader auto mode off on open live follow title latch rules '
          'split pane',
      icon: Icons.auto_fix_high_outlined,
      optionsBuilder: (_) => _tabAutoShaderModeOptions,
      read: (ws) => ws.tabAutoShaderMode,
      write: (ws, mode) => ws.setTabAutoShaderMode(mode),
    );

const FtermCustomSettingDescriptor _shadersTabRules =
    FtermCustomSettingDescriptor(
      id: 'shaders-tab-rules',
      section: .shaders,
      panelId: 'shaders-tab-rules',
      panelTitle: 'Tab Shaders',
      title: 'Tab Auto-Shader Rules',
      keywords:
          'tab shader auto match rule regex glob pattern pin per-tab '
          'disable none opacity split pane',
    );

final FtermEnumSettingDescriptor<CliShaderPolicy> _shadersCliLocalPolicy =
    FtermEnumSettingDescriptor<CliShaderPolicy>(
      id: 'shaders-cli-local-policy',
      paletteIdPrefix: 'shader.cli_local_policy',
      section: .shaders,
      panelId: 'shaders-cli',
      panelTitle: 'CLI Shaders & Transforms (ESC _ S)',
      settingsLabel: 'Local Pane Policy',
      dropdownKey: const ValueKey('settings-local-cli-shader-policy'),
      renderStyle: .dropdown,
      paletteCategory: 'CLI Shader',
      paletteTitlePrefix: 'Local Policy',
      keywords:
          'cli esc s local shader transform presets prompt custom glsl policy '
          'trust',
      icon: Icons.security_outlined,
      optionsBuilder: (_) => _localCliShaderPolicyOptions,
      read: (ws) => ws.localCliShaderPolicy,
      write: (ws, policy) => ws.setLocalCliShaderPolicy(policy),
    );

final FtermEnumSettingDescriptor<CliShaderPolicy> _shadersCliRemotePolicy =
    FtermEnumSettingDescriptor<CliShaderPolicy>(
      id: 'shaders-cli-remote-policy',
      paletteIdPrefix: 'shader.cli_remote_policy',
      section: .shaders,
      panelId: 'shaders-cli',
      panelTitle: 'CLI Shaders & Transforms (ESC _ S)',
      settingsLabel: 'Remote Cast Policy',
      dropdownKey: const ValueKey('settings-remote-cli-shader-policy'),
      renderStyle: .dropdown,
      paletteCategory: 'CLI Shader',
      paletteTitlePrefix: 'Remote Policy',
      keywords: 'cli esc s remote cast relay shader trust policy',
      icon: Icons.security_outlined,
      optionsBuilder: (_) => _remoteCliShaderPolicyOptions,
      read: (ws) => ws.remoteCliShaderPolicy,
      write: (ws, policy) => ws.setRemoteCliShaderPolicy(policy),
    );

final FtermEnumSettingDescriptor<CliFullPaneShaderMode> _shadersCliStacking =
    FtermEnumSettingDescriptor<CliFullPaneShaderMode>(
      id: 'shaders-cli-stacking',
      paletteIdPrefix: 'shader.cli_stacking',
      section: .shaders,
      panelId: 'shaders-cli',
      panelTitle: 'CLI Shaders & Transforms (ESC _ S)',
      settingsLabel: 'Full-Pane Stacking',
      searchTitle: 'Full-Pane CLI Shader Stacking',
      renderStyle: .segmented,
      paletteCategory: 'CLI Shader',
      paletteTitlePrefix: 'Stacking',
      keywords:
          'cli before user replaces ask conflict stacking full pane shader '
          'replace',
      icon: Icons.layers_outlined,
      optionsBuilder: (_) => _cliStackingOptions,
      read: (ws) => ws.cliFullPaneShaderMode,
      write: (ws, mode) => ws.setCliFullPaneShaderMode(mode),
    );

final FtermToggleSettingDescriptor _shadersCliDevTrust =
    FtermToggleSettingDescriptor(
      id: 'shaders-cli-dev-trust',
      paletteId: 'shader.cli_dev_auto_trust',
      section: .shaders,
      panelId: 'shaders-cli',
      panelTitle: 'CLI Shaders & Transforms (ESC _ S)',
      controlKey: const ValueKey('settings-cli-dev-auto-trust'),
      settingsLabel: 'Dev Auto-Trust GLSL',
      settingsCaption: 'Auto-trust local custom CLI GLSL without prompting',
      searchTitle: 'Dev Auto-Trust Local Custom GLSL',
      paletteCategory: 'CLI Shader',
      paletteTitle: 'Toggle Dev Auto-Trust GLSL',
      keywords: 'cli dev auto trust local custom glsl shader',
      icon: Icons.verified_user_outlined,
      read: (ws) => ws.localCliShaderPolicy == .allowLocalCustomGlsl,
      write: (ws, enabled) => ws.setLocalCliShaderPolicy(
        enabled ? .allowLocalCustomGlsl : .promptCustomGlsl,
      ),
    );

const FtermCustomSettingDescriptor _shadersCliTrustedHashes =
    FtermCustomSettingDescriptor(
      id: 'shaders-cli-trusted-hashes',
      section: .shaders,
      panelId: 'shaders-cli',
      panelTitle: 'CLI Shaders & Transforms (ESC _ S)',
      title: 'Trusted CLI GLSL Hashes',
      keywords: 'sha256 trusted hashes reset clear cli glsl',
    );

// ---------------------------------------------------------------------------
// Keyboard settings
// ---------------------------------------------------------------------------

final FtermEnumSettingDescriptor<FtermMetaKeyMode> _keyboardMetaPolicy =
    FtermEnumSettingDescriptor<FtermMetaKeyMode>(
      id: 'keyboard-meta-policy',
      paletteIdPrefix: 'keyboard.meta_policy',
      section: .keyboard,
      panelId: 'keyboard-meta',
      panelTitle: 'Meta / Cmd Key Policy',
      settingsLabel: 'Meta / Cmd Mode',
      searchTitle: 'Meta / Cmd Key Policy',
      settingsHintBuilder: _metaKeyPolicySummary,
      settingsHintKey: const ValueKey('settings-meta-mode-summary'),
      renderStyle: .segmented,
      paletteCategory: 'Keyboard',
      paletteTitlePrefix: 'Meta Key Policy',
      keywords:
          'meta cmd command super key policy auto pass through kitty keyboard',
      icon: Icons.keyboard_outlined,
      optionsBuilder: (_) => _metaKeyModeOptions,
      read: (ws) => ws.preferences.metaKeyMode,
      write: (ws, mode) =>
          ws.updatePreferences(ws.preferences.copyWith(metaKeyMode: mode)),
    );

const FtermCustomSettingDescriptor _keyboardIgnoredChords =
    FtermCustomSettingDescriptor(
      id: 'keyboard-ignored-chords',
      section: .keyboard,
      panelId: 'keyboard-passthrough',
      panelTitle: 'Ignored Chords (Do Not Intercept)',
      title: 'Ignored Passthrough Key Chords',
      keywords:
          'ignored passthrough shortcuts keybindings chord record preset '
          'alt+f4 ctrl+shift+i',
      paletteExcludedReason:
          'Interactive key chord recorder and chip editor managed inline in '
          'Settings.',
    );

final FtermToggleSettingDescriptor
_keyboardMacosOption = FtermToggleSettingDescriptor(
  id: 'keyboard-macos-option',
  paletteId: 'settings.toggle.macos_option_as_alt',
  section: .keyboard,
  panelId: 'keyboard-host-keys',
  panelTitle: 'Host & Platform Keys',
  controlKey: const ValueKey('settings-macos-option-as-alt'),
  settingsLabel: 'macOS Option as Alt',
  settingsCaption: 'Emit Alt+key instead of macOS Option dead-key composition',
  searchTitle: 'macOS Option key acts as Alt',
  paletteCategory: 'Keyboard',
  paletteTitle: 'Toggle macOS Option as Alt',
  keywords: 'macos option alt meta keyboard dead key',
  icon: Icons.keyboard_outlined,
  read: (ws) => ws.preferences.macosOptionAsAlt,
  write: (ws, value) =>
      ws.updatePreferences(ws.preferences.copyWith(macosOptionAsAlt: value)),
);

final FtermToggleSettingDescriptor _keyboardF12Shortcuts =
    FtermToggleSettingDescriptor(
      id: 'keyboard-f12-shortcuts',
      paletteId: 'settings.toggle.f12_shortcuts',
      section: .keyboard,
      panelId: 'keyboard-host-keys',
      panelTitle: 'Host & Platform Keys',
      controlKey: const ValueKey('settings-f12-toggle'),
      settingsLabel: 'F12 Host Shortcuts',
      settingsCaption: 'Enable F12 screenshot and Shift+F12 atlas reload keys',
      searchTitle: 'Enable F12 host shortcuts (screenshot/atlas)',
      paletteCategory: 'Keyboard',
      paletteTitle: 'Toggle F12 Shortcuts',
      keywords: 'f12 screenshot atlas reload host shortcut debug',
      icon: Icons.keyboard_outlined,
      read: (ws) => ws.f12ShortcutsEnabled,
      write: (ws, value) => ws.setF12ShortcutsEnabled(value),
    );

// ---------------------------------------------------------------------------
// Shell settings (desktop)
// ---------------------------------------------------------------------------

final FtermEnumSettingDescriptor<String?> _shellPreset =
    FtermEnumSettingDescriptor<String?>(
      id: 'shell-preset',
      paletteIdPrefix: 'shell.preset',
      section: .shell,
      panelId: 'shell-default',
      panelTitle: 'Default Shell',
      settingsLabel: 'Shell Preset',
      settingsHintBuilder: (_, _) =>
          'Applies to newly opened tabs and split panes.',
      renderStyle: .segmented,
      paletteCategory: 'Shell',
      paletteTitlePrefix: 'Shell Preset',
      keywords:
          'default zsh bash sh pwsh powershell cmd shell preset override '
          'executable terminal',
      icon: Icons.terminal,
      visibility: .localDesktopShell,
      optionsBuilder: (ctx) =>
          ctx.isWindows ? _windowsShellPresetOptions : _posixShellPresetOptions,
      read: (ws) => ws.preferences.shellExecutable,
      write: (ws, selected) => ws.updatePreferences(
        ws.preferences.copyWith(
          shellExecutable: selected,
          clearShellExecutable: selected == null,
        ),
      ),
    );

const FtermCustomSettingDescriptor _shellExecutable =
    FtermCustomSettingDescriptor(
      id: 'shell-executable',
      section: .shell,
      panelId: 'shell-default',
      panelTitle: 'Default Shell',
      title: 'Shell Executable',
      keywords: 'shell path binary executable /bin/zsh powershell pwsh cmd',
      visibility: .localDesktopShell,
      paletteExcludedReason:
          'Free-form shell executable path text input edited inline in '
          'Settings.',
    );

const FtermCustomSettingDescriptor _shellArguments =
    FtermCustomSettingDescriptor(
      id: 'shell-arguments',
      section: .shell,
      panelId: 'shell-default',
      panelTitle: 'Default Shell',
      title: 'Shell Arguments',
      keywords: 'shell flags args arguments norc tmux startup',
      visibility: .localDesktopShell,
      paletteExcludedReason:
          'Free-form shell CLI arguments text input edited inline in Settings.',
    );

final FtermToggleSettingDescriptor _shellLogin = FtermToggleSettingDescriptor(
  id: 'shell-login',
  paletteId: 'settings.toggle.login_shell',
  section: .shell,
  panelId: 'shell-default',
  panelTitle: 'Default Shell',
  controlKey: const ValueKey('settings-login-shell'),
  settingsLabel: 'Login Shell (-l)',
  settingsCaption: 'Launch POSIX shells with -l when arguments are empty',
  searchTitle: 'Run as login shell (-l)',
  paletteCategory: 'Shell',
  paletteTitle: 'Toggle Login Shell (-l)',
  keywords: 'login shell -l profile environment posix',
  icon: Icons.terminal,
  visibility: .localDesktopShell,
  read: (ws) => ws.preferences.loginShell,
  write: (ws, value) =>
      ws.updatePreferences(ws.preferences.copyWith(loginShell: value)),
);

// ---------------------------------------------------------------------------
// Relay connections settings
// ---------------------------------------------------------------------------

const FtermCustomSettingDescriptor _connectionsRelays =
    FtermCustomSettingDescriptor(
      id: 'connections-relays',
      section: .connections,
      panelId: 'connections-relays',
      panelTitle: 'Relay Connections',
      title: 'Saved Relay Connections',
      keywords:
          'relay remote connection server url token viewer caster emoji '
          'auto-connect profile wss ws',
      paletteExcludedReason:
          'Multi-field connection profile master-detail editor managed inline '
          'in Settings -> Connections.',
    );

const FtermCustomSettingDescriptor _connectionsTlsCa =
    FtermCustomSettingDescriptor(
      id: 'connections-tls-ca',
      section: .connections,
      panelId: 'connections-relays',
      panelTitle: 'Relay Connections',
      title: 'Custom TLS CA Certificate',
      keywords: 'tls ca certificate pem crt ssl wss relay self-signed',
      visibility: .desktopOnly,
      paletteExcludedReason:
          'Per-connection file path picker managed inline in Settings -> '
          'Connections.',
    );

const FtermCustomSettingDescriptor _connectionsIap =
    FtermCustomSettingDescriptor(
      id: 'connections-iap',
      section: .connections,
      panelId: 'connections-relays',
      panelTitle: 'Relay Connections',
      title: 'Cloud Run IAP Authentication',
      keywords:
          'iap cloud run gcp service account key file gcloud path environment '
          'jwt bearer relay',
      visibility: .desktopOnly,
      paletteExcludedReason:
          'Per-connection Cloud Run IAP credentials and gcloud environment '
          'editor managed inline in Settings -> Connections.',
    );

const FtermCustomSettingDescriptor _connectionsDefaultShare =
    FtermCustomSettingDescriptor(
      id: 'connections-default-share',
      section: .connections,
      panelId: 'connections-relays',
      panelTitle: 'Relay Connections',
      title: 'Default Share Relay',
      keywords: 'share cast broadcast default relay target loopback caster',
      visibility: .desktopOnly,
      paletteExcludedReason:
          'Per-connection default share target checkbox managed inline in '
          'Settings -> Connections.',
    );

// ---------------------------------------------------------------------------
// System settings
// ---------------------------------------------------------------------------

final FtermToggleSettingDescriptor _systemPerfHud =
    FtermToggleSettingDescriptor(
      id: 'system-perf-hud',
      paletteId: 'settings.toggle.perf_hud',
      section: .system,
      panelId: 'system-graphics',
      panelTitle: 'Graphics & Performance',
      controlKey: const ValueKey('settings-perf-hud-switch'),
      settingsLabel: 'Performance HUD',
      settingsCaption: 'Show live FPS & frame timing overlay (Ctrl+Shift+F9)',
      searchTitle: 'Performance HUD (FPS • Ctrl+Shift+F9)',
      paletteCategory: 'Settings',
      paletteTitle: 'Toggle Performance HUD',
      keywords: 'perf hud fps vram frame timing overlay diagnostics',
      icon: Icons.speed,
      shortcut: FtermShortcuts.togglePerfHud,
      read: (ws) => ws.showPerfHud,
      write: (ws, value) => ws.setShowPerfHud(value),
    );

final FtermEnumSettingDescriptor<GpuDriverPreference> _systemGpuDriver =
    FtermEnumSettingDescriptor<GpuDriverPreference>(
      id: 'system-gpu-driver',
      paletteIdPrefix: 'system.gpu_driver',
      section: .system,
      panelId: 'system-graphics',
      panelTitle: 'Graphics & Performance',
      settingsLabel: 'GPU Adapter',
      searchTitle: 'Graphics Driver (Desktop GPU Adapter)',
      renderStyle: .segmented,
      paletteCategory: 'System',
      paletteTitlePrefix: 'GPU Driver',
      keywords:
          'gpu graphics adapter driver discrete integrated high performance '
          'power saving dxgi windows restart',
      icon: Icons.memory_outlined,
      visibility: .windowsDesktop,
      optionsBuilder: (_) => _gpuDriverOptions,
      read: (ws) => ws.gpuDriverPreference,
      write: (ws, pref) => ws.setGpuDriverPreference(pref),
    );

String _formatScrollbackLines(double value) {
  final rounded = value.round();
  return rounded == 0 ? 'Off' : '$rounded';
}

final FtermSliderSettingDescriptor _systemScrollbackLines = .new(
  id: 'system-scrollback-lines',
  paletteId: 'system.scrollback_lines',
  section: .system,
  panelId: 'system-graphics',
  panelTitle: 'Graphics & Performance',
  label: 'Scrollback Lines',
  paletteCategory: 'System',
  keywords:
      'scrollback history buffer lines memory retention cache limit slider '
      '0 1000 5000 10000 50000 100000',
  icon: Icons.history,
  visibility: .always,
  min: FtermPreferences.minScrollbackLines.toDouble(),
  max: FtermPreferences.maxScrollbackLines.toDouble(),
  step: 1000.0,
  divisions:
      (FtermPreferences.maxScrollbackLines -
          FtermPreferences.minScrollbackLines) ~/
      1000,
  usesCustomSettingsWidget: true,
  formatValue: _formatScrollbackLines,
  read: (ws) => ws.effectiveScrollbackLines.toDouble(),
  write: (ws, value) => ws.setScrollbackLines(value.round()),
);

bool _isPosixDesktop(FtermCapabilityContext ctx) =>
    ctx.isLinuxDesktop || ctx.isMacOsDesktop;

final FtermToggleSettingDescriptor _systemKittyTempFile =
    FtermToggleSettingDescriptor(
      id: 'system-kitty-temp-file',
      paletteId: 'settings.toggle.kitty_temp_file',
      section: .system,
      panelId: 'system-kitty-media',
      panelTitle: 'Kitty Graphics Media',
      controlKey: const ValueKey('settings-kitty-temp-file'),
      settingsLabel: 'Temp File Medium (t=t)',
      settingsCaption:
          'Allow local CLI apps to transfer Kitty images via temp files',
      searchTitle: 'Kitty Temp File Medium (APC t=t)',
      paletteCategory: 'System',
      paletteTitle: 'Toggle Kitty Temp File Medium (t=t)',
      keywords:
          'kitty graphics image local media temp file t=t apc icat filesystem',
      icon: Icons.image_outlined,
      visibility: .localDesktopShell,
      read: (ws) => ws.preferences.kittyTempFileMedium,
      write: (ws, value) => ws.updatePreferences(
        ws.preferences.copyWith(kittyTempFileMedium: value),
      ),
    );

final FtermToggleSettingDescriptor _systemKittyFileMedium =
    FtermToggleSettingDescriptor(
      id: 'system-kitty-file-medium',
      paletteId: 'settings.toggle.kitty_file_medium',
      section: .system,
      panelId: 'system-kitty-media',
      panelTitle: 'Kitty Graphics Media',
      controlKey: const ValueKey('settings-kitty-file-medium'),
      settingsLabel: 'Regular File Medium (t=f)',
      settingsCaption:
          'Allow local CLI apps to read Kitty images from regular files',
      searchTitle: 'Kitty Regular File Medium (APC t=f)',
      paletteCategory: 'System',
      paletteTitle: 'Toggle Kitty Regular File Medium (t=f)',
      keywords: 'kitty graphics image local media file t=f apc icat filesystem',
      icon: Icons.insert_drive_file_outlined,
      visibility: .localDesktopShell,
      read: (ws) => ws.preferences.kittyFileMedium,
      write: (ws, value) =>
          ws.updatePreferences(ws.preferences.copyWith(kittyFileMedium: value)),
    );

final FtermToggleSettingDescriptor _systemKittySharedMemory =
    FtermToggleSettingDescriptor(
      id: 'system-kitty-shared-memory',
      paletteId: 'settings.toggle.kitty_shared_memory',
      section: .system,
      panelId: 'system-kitty-media',
      panelTitle: 'Kitty Graphics Media',
      controlKey: const ValueKey('settings-kitty-shared-memory'),
      settingsLabel: 'Shared Memory Medium (t=s)',
      settingsCaption:
          'Allow local CLI apps to transfer Kitty images via POSIX shared '
          'memory',
      searchTitle: 'Kitty Shared Memory Medium (APC t=s)',
      paletteCategory: 'System',
      paletteTitle: 'Toggle Kitty Shared Memory Medium (t=s)',
      keywords:
          'kitty graphics image local media shared memory shm t=s apc icat '
          'posix',
      icon: Icons.memory_outlined,
      visibility: .localDesktopShell,
      isAvailable: _isPosixDesktop,
      read: (ws) => ws.preferences.kittySharedMemoryMedium,
      write: (ws, value) => ws.updatePreferences(
        ws.preferences.copyWith(kittySharedMemoryMedium: value),
      ),
    );

String _formatKittyGpuCacheImages(double value) => '${value.round()} images';

String _formatKittyGpuCacheMiB(double value) => '${value.round()} MiB';

final FtermSliderSettingDescriptor _systemKittyGpuCacheImages =
    FtermSliderSettingDescriptor(
      id: 'system-kitty-gpu-cache-images',
      paletteId: 'system.kitty_gpu_cache_images',
      section: .system,
      panelId: 'system-graphics',
      panelTitle: 'Graphics & Performance',
      label: 'Max Cached Images',
      searchTitle: 'Max Cached Kitty Images',
      paletteCategory: 'System',
      keywords:
          'kitty graphics image gpu cache texture limit max images count vram',
      icon: Icons.collections_outlined,
      min: FtermPreferences.minKittyGpuCacheImages.toDouble(),
      max: FtermPreferences.maxKittyGpuCacheImages.toDouble(),
      step: 16.0,
      divisions:
          (FtermPreferences.maxKittyGpuCacheImages -
              FtermPreferences.minKittyGpuCacheImages) ~/
          16,
      sliderKey: const ValueKey('settings-kitty-gpu-cache-images-slider'),
      valueKey: const ValueKey('settings-kitty-gpu-cache-images-value'),
      formatValue: _formatKittyGpuCacheImages,
      read: (ws) => ws.preferences.effectiveKittyGpuCacheImages.toDouble(),
      write: (ws, value) => ws.updatePreferences(
        ws.preferences.copyWith(kittyGpuCacheImages: value.round()),
      ),
    );

final FtermSliderSettingDescriptor
_systemKittyGpuCacheMiB = FtermSliderSettingDescriptor(
  id: 'system-kitty-gpu-cache-mib',
  paletteId: 'system.kitty_gpu_cache_mib',
  section: .system,
  panelId: 'system-graphics',
  panelTitle: 'Graphics & Performance',
  label: 'Image Cache Memory',
  searchTitle: 'Kitty Image Cache Memory',
  paletteCategory: 'System',
  keywords: 'kitty graphics image gpu cache memory vram budget bytes mib limit',
  icon: Icons.sd_storage_outlined,
  min: FtermPreferences.minKittyGpuCacheMiB.toDouble(),
  max: FtermPreferences.maxKittyGpuCacheMiB.toDouble(),
  step: 64.0,
  divisions:
      (FtermPreferences.maxKittyGpuCacheMiB -
          FtermPreferences.minKittyGpuCacheMiB) ~/
      64,
  sliderKey: const ValueKey('settings-kitty-gpu-cache-mib-slider'),
  valueKey: const ValueKey('settings-kitty-gpu-cache-mib-value'),
  formatValue: _formatKittyGpuCacheMiB,
  read: (ws) =>
      (ws.preferences.effectiveKittyGpuCacheBytes ~/ (1024 * 1024)).toDouble(),
  write: (ws, value) => ws.updatePreferences(
    ws.preferences.copyWith(kittyGpuCacheMiB: value.round()),
  ),
);

final FtermSliderSettingDescriptor _systemPtyReadBufferKiB =
    FtermSliderSettingDescriptor(
      id: 'system-pty-read-buffer-kib',
      paletteId: 'system.pty_read_buffer_kib',
      section: .system,
      panelId: 'system-graphics',
      panelTitle: 'Graphics & Performance',
      label: 'PTY Read Buffer (new shells)',
      searchTitle: 'PTY Read Buffer Size',
      paletteCategory: 'System',
      keywords: 'pty read buffer memory kib throughput kitty video new shells',
      icon: Icons.memory_outlined,
      visibility: .localDesktopShell,
      min: FtermPreferences.minPtyReadBufferKiB.toDouble(),
      max: FtermPreferences.maxPtyReadBufferKiB.toDouble(),
      step: 64.0,
      divisions:
          (FtermPreferences.maxPtyReadBufferKiB -
              FtermPreferences.minPtyReadBufferKiB) ~/
          64,
      sliderKey: const ValueKey('settings-pty-read-buffer-kib-slider'),
      valueKey: const ValueKey('settings-pty-read-buffer-kib-value'),
      formatValue: (value) => '${value.round()} KiB',
      read: (ws) =>
          (ws.preferences.effectivePtyReadBufferBytes ~/ 1024).toDouble(),
      write: (ws, value) => ws.updatePreferences(
        ws.preferences.copyWith(ptyReadBufferKiB: value.round()),
      ),
    );

final FtermToggleSettingDescriptor _systemAudioMute =
    FtermToggleSettingDescriptor(
      id: 'system-audio-mute',
      paletteId: 'settings.toggle.mute_audio',
      section: .system,
      panelId: 'system-sound',
      panelTitle: 'Sound',
      controlKey: const ValueKey('settings-audio-mute'),
      settingsLabel: 'Mute Terminal Audio',
      settingsCaption: 'Silence terminal bell & APC synthesized audio',
      searchTitle: 'Mute terminal bell & APC audio',
      paletteCategory: 'Settings',
      paletteTitle: 'Toggle Mute Audio',
      keywords: 'sound audio bell beep apc mute silence',
      icon: Icons.volume_up,
      activeIcon: Icons.volume_off,
      read: (ws) => ws.preferences.audioMuted,
      write: (ws, value) =>
          ws.updatePreferences(ws.preferences.copyWith(audioMuted: value)),
    );

final FtermSliderSettingDescriptor _systemAudioVolume =
    FtermSliderSettingDescriptor(
      id: 'system-audio-volume',
      paletteId: 'system.audio_volume',
      section: .system,
      panelId: 'system-sound',
      panelTitle: 'Sound',
      label: 'Output Volume',
      paletteCategory: 'System',
      keywords: 'sound audio output volume gain loudness slider',
      icon: Icons.volume_up,
      min: 0.0,
      max: 1.0,
      step: 0.05,
      sliderKey: const ValueKey('settings-audio-volume-slider'),
      valueKey: const ValueKey('settings-audio-volume-value'),
      formatValue: _formatPercent,
      read: (ws) => ws.preferences.audioVolume,
      write: (ws, value) =>
          ws.updatePreferences(ws.preferences.copyWith(audioVolume: value)),
    );

const FtermCustomSettingDescriptor _systemBackupTransfer =
    FtermCustomSettingDescriptor(
      id: 'system-backup-transfer',
      section: .system,
      panelId: 'system-backup-transfer',
      panelTitle: 'Backup & Transfer',
      title: 'Export & Import Settings & Shaders',
      keywords:
          'export import settings shaders themes relay bundle zip backup '
          'restore portable transfer',
    );

// ---------------------------------------------------------------------------
// Automation settings (desktop)
// ---------------------------------------------------------------------------

final FtermToggleSettingDescriptor _automationEnable =
    FtermToggleSettingDescriptor(
      id: 'automation-enable',
      paletteId: 'settings.toggle.automation_driver',
      section: .automation,
      panelId: 'automation-driver',
      panelTitle: 'HTTP Automation Driver',
      controlKey: const ValueKey('automation-enable-switch'),
      settingsLabel: 'Enable HTTP Driver',
      settingsCaption: 'Loopback 127.0.0.1 only; resets off on restart.',
      searchTitle: 'Enable HTTP Automation Driver',
      paletteCategory: 'Automation',
      paletteTitle: 'Toggle HTTP Automation Driver',
      keywords: 'automation http server loopback driver enable api',
      icon: Icons.smart_toy_outlined,
      visibility: .desktopOnly,
      read: (ws) => ws.automationDriver.isRunning,
      write: (ws, enabled) => ws.automationDriver.setEnabled(enabled),
    );

const FtermCustomSettingDescriptor _automationPort =
    FtermCustomSettingDescriptor(
      id: 'automation-port',
      section: .automation,
      panelId: 'automation-network',
      panelTitle: 'Network & Authentication',
      title: 'Loopback Port',
      keywords: 'port 127.0.0.1 localhost tcp automation http',
      visibility: .desktopOnly,
      paletteExcludedReason:
          'Validated loopback TCP port text input managed inline in Settings.',
    );

const FtermCustomSettingDescriptor _automationPassword =
    FtermCustomSettingDescriptor(
      id: 'automation-password',
      section: .automation,
      panelId: 'automation-network',
      panelTitle: 'Network & Authentication',
      title: 'Bearer Password',
      keywords: 'bearer token password auth header regenerate copy secret',
      visibility: .desktopOnly,
      paletteExcludedReason:
          'Sensitive bearer token viewer, copy, and regenerate controls '
          'managed inline in Settings.',
    );

final FtermToggleSettingDescriptor _automationPtyScope =
    FtermToggleSettingDescriptor(
      id: 'automation-pty-scope',
      paletteId: 'settings.toggle.automation_pty_scope',
      section: .automation,
      panelId: 'automation-scope',
      panelTitle: 'Terminal Access Scope',
      controlKey: const ValueKey('automation-allow-pty-checkbox'),
      settingsLabel: 'Allow PTY Access',
      settingsCaption: 'Allow PTY input, shell spawning & screen readback',
      searchTitle: 'Allow PTY input, shell spawning & screen readback',
      paletteCategory: 'Automation',
      paletteTitle: 'Toggle Automation PTY Access',
      keywords: 'automation pty input spawn readback mouse scope security',
      icon: Icons.smart_toy_outlined,
      visibility: .desktopOnly,
      read: (ws) => ws.automationDriver.allowPty,
      write: (ws, enabled) => ws.automationDriver.setAllowPty(enabled),
    );

// ---------------------------------------------------------------------------
// Updates settings (desktop)
// ---------------------------------------------------------------------------

const FtermCustomSettingDescriptor _updatesCheck = FtermCustomSettingDescriptor(
  id: 'updates-check',
  section: .updates,
  panelId: 'updates-application',
  panelTitle: 'Application Updates',
  title: 'Check for Updates',
  keywords: 'update check version release github download upgrade',
  visibility: .updatesSupported,
);

final FtermToggleSettingDescriptor _updatesDaily = FtermToggleSettingDescriptor(
  id: 'updates-daily',
  paletteId: 'settings.toggle.updates_daily',
  section: .updates,
  panelId: 'updates-application',
  panelTitle: 'Application Updates',
  controlKey: const ValueKey('settings-update-daily'),
  settingsLabel: 'Automatic Check',
  settingsCaption: 'Check daily for updates',
  searchTitle: 'Check daily for updates',
  paletteCategory: 'Updates',
  paletteTitle: 'Toggle Daily Update Checks',
  keywords: 'update daily automatic background check schedule',
  icon: Icons.system_update_alt,
  visibility: .updatesSupported,
  read: (ws) => ws.preferences.updateCheckMode == .daily,
  write: (ws, daily) => ws.updatePreferences(
    ws.preferences.copyWith(updateCheckMode: daily ? .daily : .manual),
  ),
);

final FtermToggleSettingDescriptor _updatesPrereleases =
    FtermToggleSettingDescriptor(
      id: 'updates-prereleases',
      paletteId: 'settings.toggle.updates_prereleases',
      section: .updates,
      panelId: 'updates-application',
      panelTitle: 'Application Updates',
      controlKey: const ValueKey('settings-update-prereleases'),
      settingsLabel: 'Pre-Releases',
      settingsCaption: 'Include pre-release builds (rc / beta)',
      searchTitle: 'Include pre-releases',
      paletteCategory: 'Updates',
      paletteTitle: 'Toggle Pre-Release Updates',
      keywords: 'update prerelease pre-release beta rc canary',
      icon: Icons.system_update_alt,
      visibility: .updatesSupported,
      read: (ws) => ws.preferences.includePrereleases,
      write: (ws, include) => ws.updatePreferences(
        ws.preferences.copyWith(includePrereleases: include),
      ),
    );

// ---------------------------------------------------------------------------
// Public registries & lookup helpers
// ---------------------------------------------------------------------------

/// Canonical ordered list of all setting descriptors matching the Settings
/// sidebar section and panel hierarchy.
final List<FtermDescriptor> allSettingDescriptors =
    List<FtermDescriptor>.unmodifiable(<FtermDescriptor>[
      // Interface
      _interfaceDockPosition,
      _interfaceAutoHideTab,
      _interfaceTabColorOpacity,
      _interfaceTabColors,
      _interfaceTabAutoColorMode,
      _interfaceTabAutoColorRules,
      _interfaceCopyOnSelect,
      _interfaceLocalClipboardWrite,
      _interfaceLocalClipboardRead,
      _interfaceOsc52,
      _interfaceWindowStartupPolicy,
      _interfaceWindowCustomBounds,
      _interfaceLinuxWindowDecorations,
      _interfaceWindowsWindowDecorations,
      // Themes
      _themesAppearanceMode,
      _themesPreset,
      _themesBgOpacity,
      _themesWallpaper,
      // Typography
      _typographyFontFamily,
      _typographyFontSize,
      // Shaders
      _shadersBackend,
      _shadersActions,
      _shadersBgChain,
      _shadersFgChain,
      _shadersCustomPath,
      _shadersFrameBudget,
      _shadersParams,
      _shadersAnimationMode,
      _shadersMaxFps,
      _shadersTabAutoMode,
      _shadersTabRules,
      _shadersCliLocalPolicy,
      _shadersCliRemotePolicy,
      _shadersCliStacking,
      _shadersCliDevTrust,
      _shadersCliTrustedHashes,
      // Keyboard
      _keyboardMetaPolicy,
      _keyboardIgnoredChords,
      _keyboardMacosOption,
      _keyboardF12Shortcuts,
      // Shell
      _shellPreset,
      _shellExecutable,
      _shellArguments,
      _shellLogin,
      // Connections
      _connectionsRelays,
      _connectionsTlsCa,
      _connectionsIap,
      _connectionsDefaultShare,
      // System
      _systemPerfHud,
      _systemGpuDriver,
      _systemScrollbackLines,
      _systemKittyTempFile,
      _systemKittyFileMedium,
      _systemKittySharedMemory,
      _systemKittyGpuCacheImages,
      _systemKittyGpuCacheMiB,
      _systemPtyReadBufferKiB,
      _systemAudioMute,
      _systemAudioVolume,
      _systemBackupTransfer,
      // Automation
      _automationEnable,
      _automationPort,
      _automationPassword,
      _automationPtyScope,
      // Updates
      _updatesCheck,
      _updatesDaily,
      _updatesPrereleases,
    ]);

/// Ordered Appearance setting descriptors projected into the Command Palette
/// Appearance group.
final List<FtermDescriptor> appearanceSettingDescriptors =
    List<FtermDescriptor>.unmodifiable(<FtermDescriptor>[
      _themesBgOpacity,
      _typographyFontSize,
      _themesAppearanceMode,
    ]);

/// Ordered Shader control setting descriptors projected into the Command
/// Palette Shader Control group.
final List<FtermDescriptor> shaderControlSettingDescriptors =
    List<FtermDescriptor>.unmodifiable(<FtermDescriptor>[
      _shadersBackend,
      _shadersAnimationMode,
      _shadersMaxFps,
      _shadersTabAutoMode,
    ]);

/// Ordered CLI shader policy setting descriptors projected into the Command
/// Palette CLI Shader group.
final List<FtermDescriptor> cliShaderSettingDescriptors =
    List<FtermDescriptor>.unmodifiable(<FtermDescriptor>[
      _shadersCliLocalPolicy,
      _shadersCliRemotePolicy,
      _shadersCliStacking,
      _shadersCliDevTrust,
    ]);

/// Ordered Settings toggle and volume slider descriptors projected into the
/// Command Palette Settings Toggle group.
final List<FtermDescriptor> paletteSettingsToggleDescriptors =
    List<FtermDescriptor>.unmodifiable(<FtermDescriptor>[
      _interfaceAutoHideTab,
      _interfaceTabColorOpacity,
      _interfaceCopyOnSelect,
      _interfaceLocalClipboardWrite,
      _interfaceLocalClipboardRead,
      _interfaceOsc52,
      _systemAudioMute,
      _systemAudioVolume,
      _systemPerfHud,
      _systemScrollbackLines,
      _systemKittyTempFile,
      _systemKittyFileMedium,
      _systemKittySharedMemory,
      _systemKittyGpuCacheImages,
      _systemKittyGpuCacheMiB,
      _systemPtyReadBufferKiB,
      _keyboardMacosOption,
      _keyboardF12Shortcuts,
      _shellLogin,
      _automationEnable,
      _automationPtyScope,
      _updatesDaily,
      _updatesPrereleases,
    ]);

/// Ordered Settings enum descriptors projected into the Command Palette
/// Settings Enum group.
final List<FtermDescriptor> paletteSettingsEnumDescriptors =
    List<FtermDescriptor>.unmodifiable(<FtermDescriptor>[
      _interfaceDockPosition,
      _interfaceTabAutoColorMode,
      _interfaceWindowStartupPolicy,
      _interfaceLinuxWindowDecorations,
      _interfaceWindowsWindowDecorations,
      _keyboardMetaPolicy,
      _shellPreset,
      _systemGpuDriver,
    ]);

final Map<String, FtermDescriptor> _settingDescriptorsById =
    Map<String, FtermDescriptor>.unmodifiable(<String, FtermDescriptor>{
      for (final descriptor in allSettingDescriptors) descriptor.id: descriptor,
    });

final Map<FtermSettingsSection, List<FtermDescriptor>>
_settingDescriptorsBySection =
    Map<FtermSettingsSection, List<FtermDescriptor>>.unmodifiable(
      <FtermSettingsSection, List<FtermDescriptor>>{
        for (final section in FtermSettingsSection.values)
          section: List<FtermDescriptor>.unmodifiable(<FtermDescriptor>[
            for (final descriptor in allSettingDescriptors)
              if (_sectionOf(descriptor) == section) descriptor,
          ]),
      },
    );

FtermSettingsSection? _sectionOf(FtermDescriptor descriptor) =>
    switch (descriptor) {
      FtermToggleSettingDescriptor(:final section) => section,
      FtermEnumSettingDescriptor(:final section) => section,
      FtermSliderSettingDescriptor(:final section) => section,
      FtermCustomSettingDescriptor(:final section) => section,
      FtermActionDescriptor() => null,
    };

/// Looks up a declared setting descriptor by its stable [id], or returns `null`
/// if no setting with [id] exists.
FtermDescriptor? settingDescriptorById(String id) =>
    _settingDescriptorsById[id];

/// Returns the ordered unmodifiable list of setting descriptors belonging to
/// [section].
List<FtermDescriptor> settingDescriptorsForSection(
  FtermSettingsSection section,
) => _settingDescriptorsBySection[section] ?? const <FtermDescriptor>[];
