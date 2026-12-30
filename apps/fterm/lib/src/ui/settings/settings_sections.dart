import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show ThemeAppearanceMode;

import '../../commands/fterm_capability_context.dart';
import '../../commands/settings_descriptors.dart';
import '../../file_drop_bridge.dart';
import '../../settings_storage.dart';
import '../../themes/theme_catalog_models.dart';
import '../../themes/theme_picker_model.dart';
import '../../update/update_service.dart';
import '../../update/update_view_model.dart';
import '../../workspace/fterm_workspace_controller.dart';
import '../fterm_overlays.dart';
import 'settings_descriptor_renderer.dart';
import 'settings_font_picker.dart';
import 'settings_primitives.dart';
import 'settings_tab_colors_panel.dart';
import 'settings_theme_picker.dart';

Widget _renderSettingRow(
  String id, {
  required FtermWorkspaceController workspace,
  required FtermOverlayPalette palette,
  required FtermCapabilityContext capabilities,
  VoidCallback? onBeforeWrite,
}) {
  final descriptor = settingDescriptorById(id);
  if (descriptor == null) return const SizedBox.shrink();
  return buildSettingDescriptorWidget(
    descriptor,
    workspace: workspace,
    palette: palette,
    capabilities: capabilities,
    onBeforeWrite: onBeforeWrite,
  );
}

/// Builds the collapsible panels for the **Interface** section (Tab Bar and
/// Clipboard & Selection).
final class SettingsInterfaceSection extends StatelessWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether running in Web mode.
  final bool isWeb;

  /// Optional platform override for hermetic testing.
  final TargetPlatform? platformOverride;

  /// Optional precomputed capability context shared from the parent overlay.
  final FtermCapabilityContext? capabilities;

  /// Panel visibility, collapse state, and search-filter configuration.
  final SettingsPanelFilter filter;

  /// Creates the Interface settings section.
  const SettingsInterfaceSection({
    super.key,
    required this.workspace,
    required this.palette,
    this.isWeb = false,
    this.platformOverride,
    this.capabilities,
    this.filter = const SettingsPanelFilter.showAll(),
  });

  @override
  Widget build(BuildContext context) {
    final resolvedCapabilities =
        capabilities ??
        FtermCapabilityContext.fromWorkspace(
          workspace,
          isWeb: isWeb,
          platform: platformOverride ?? Theme.of(context).platform,
        );
    return SettingsSpacedColumn(
      children: [
        if (filter.showPanel('interface-tab-bar'))
          _InterfaceTabBarPanel(
            workspace: workspace,
            palette: palette,
            capabilities: resolvedCapabilities,
            filter: filter,
          ),
        if (filter.showPanel('interface-clipboard'))
          _InterfaceClipboardPanel(
            workspace: workspace,
            palette: palette,
            capabilities: resolvedCapabilities,
            filter: filter,
          ),
        if (!resolvedCapabilities.isWeb && filter.showPanel('interface-window'))
          _InterfaceWindowPanel(
            workspace: workspace,
            palette: palette,
            capabilities: resolvedCapabilities,
            filter: filter,
          ),
        if (filter.showPanel('interface-tab-colors'))
          SettingsTabColorsPanel(
            workspace: workspace,
            palette: palette,
            capabilities: resolvedCapabilities,
            filter: filter,
          ),
      ],
    );
  }
}

final class _InterfaceTabBarPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;

  const _InterfaceTabBarPanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
  });

  @override
  Widget build(BuildContext context) => BlenderSettingsPanel(
    id: 'interface-tab-bar',
    title: 'Tab Bar',
    categoryBreadcrumb: filter.categoryBreadcrumb,
    expanded: filter.panelExpanded('interface-tab-bar'),
    onToggleExpanded: filter.toggleFor('interface-tab-bar'),
    palette: palette,
    child: SettingsSpacedColumn(
      spacing: 8,
      children: [
        if (filter.showItem('interface-dock-position'))
          _renderSettingRow(
            'interface-dock-position',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (filter.showItem('interface-auto-hide-tab'))
          _renderSettingRow(
            'interface-auto-hide-tab',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
      ],
    ),
  );
}

final class _InterfaceClipboardPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;

  const _InterfaceClipboardPanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
  });

  @override
  Widget build(BuildContext context) => BlenderSettingsPanel(
    id: 'interface-clipboard',
    title: 'Clipboard & Selection',
    categoryBreadcrumb: filter.categoryBreadcrumb,
    expanded: filter.panelExpanded('interface-clipboard'),
    onToggleExpanded: filter.toggleFor('interface-clipboard'),
    palette: palette,
    child: SettingsSpacedColumn(
      spacing: 8,
      children: [
        if (filter.showItem('interface-copy-on-select'))
          _renderSettingRow(
            'interface-copy-on-select',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (capabilities.hasLocalDesktopShell &&
            filter.showItem('interface-local-clipboard-write'))
          _renderSettingRow(
            'interface-local-clipboard-write',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (capabilities.hasLocalDesktopShell &&
            filter.showItem('interface-local-clipboard-read'))
          _renderSettingRow(
            'interface-local-clipboard-read',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (filter.showItem('interface-osc52'))
          _renderSettingRow(
            'interface-osc52',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
      ],
    ),
  );
}

final class _InterfaceWindowPanel extends StatefulWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;

  const _InterfaceWindowPanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
  });

  @override
  State<_InterfaceWindowPanel> createState() => _InterfaceWindowPanelState();
}

final class _InterfaceWindowPanelState extends State<_InterfaceWindowPanel> {
  late final TextEditingController _widthCtrl;
  late final TextEditingController _heightCtrl;
  late final TextEditingController _xCtrl;
  late final TextEditingController _yCtrl;
  WindowGeometry? _lastSyncedCustom;
  bool _maximized = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _widthCtrl = TextEditingController();
    _heightCtrl = TextEditingController();
    _xCtrl = TextEditingController();
    _yCtrl = TextEditingController();
    _syncControllersFrom(widget.workspace.customWindowGeometry);
  }

  @override
  void didUpdateWidget(_InterfaceWindowPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = widget.workspace.customWindowGeometry;
    if (current != _lastSyncedCustom) {
      _syncControllersFrom(current);
    }
  }

  @override
  void dispose() {
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    _xCtrl.dispose();
    _yCtrl.dispose();
    super.dispose();
  }

  void _syncControllersFrom(WindowGeometry? geom) {
    _lastSyncedCustom = geom;
    _widthCtrl.text = (geom?.width ?? WindowGeometry.defaultWidth)
        .round()
        .toString();
    _heightCtrl.text = (geom?.height ?? WindowGeometry.defaultHeight)
        .round()
        .toString();
    _xCtrl.text = geom?.x != null ? geom!.x!.round().toString() : '';
    _yCtrl.text = geom?.y != null ? geom!.y!.round().toString() : '';
    _maximized = geom?.maximized ?? false;
    _validationError = null;
  }

  double? _parseOptionalCoord(String raw, String label) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = double.tryParse(trimmed);
    if (parsed == null || !parsed.isFinite) {
      throw FormatException('$label must be a finite number.');
    }
    return parsed;
  }

  void _applyCustomBounds() {
    final width = double.tryParse(_widthCtrl.text.trim());
    final height = double.tryParse(_heightCtrl.text.trim());
    if (width == null || !width.isFinite || width < WindowGeometry.minWidth) {
      setState(
        () => _validationError =
            'Width must be at least ${WindowGeometry.minWidth.round()} px.',
      );
      return;
    }
    if (height == null ||
        !height.isFinite ||
        height < WindowGeometry.minHeight) {
      setState(
        () => _validationError =
            'Height must be at least ${WindowGeometry.minHeight.round()} px.',
      );
      return;
    }
    final double? x;
    final double? y;
    try {
      x = _parseOptionalCoord(_xCtrl.text, 'X');
      y = _parseOptionalCoord(_yCtrl.text, 'Y');
    } on FormatException catch (e) {
      setState(() => _validationError = e.message);
      return;
    }
    if ((x == null) != (y == null)) {
      setState(
        () => _validationError =
            'Specify both X and Y coordinates, or leave both blank for Auto.',
      );
      return;
    }
    final geometry = WindowGeometry.tryCreate(
      x: x,
      y: y,
      width: width,
      height: height,
      maximized: _maximized,
    );
    if (geometry == null) {
      setState(() => _validationError = 'Invalid window dimensions.');
      return;
    }
    setState(() => _validationError = null);
    _lastSyncedCustom = geometry;
    widget.workspace.setWindowStartupPolicy(.customDefault);
    widget.workspace.setCustomWindowGeometry(geometry);
  }

  Future<void> _captureCurrentWindow() async {
    final captured = await widget.workspace
        .captureCurrentWindowAsCustomDefault();
    if (!mounted) return;
    if (captured == null) {
      setState(
        () => _validationError = 'Unable to read current window bounds.',
      );
      return;
    }
    setState(() => _syncControllersFrom(captured));
  }

  void _resetCustomBounds() {
    widget.workspace.setCustomWindowGeometry(null);
    setState(() => _syncControllersFrom(null));
  }

  static String _formatGeometry(WindowGeometry geom) {
    final size = '${geom.width.round()} × ${geom.height.round()}';
    final pos = geom.hasPosition
        ? ' at (${geom.x!.round()}, ${geom.y!.round()})'
        : '';
    final max = geom.maximized ? ' (Maximized)' : '';
    return '$size$pos$max';
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final palette = widget.palette;
    final filter = widget.filter;
    final showCustomEditor =
        filter.showItem('interface-window-custom-bounds') &&
        (ws.windowStartupPolicy == .customDefault ||
            filter.visibleItemIds != null);
    final showRememberedRow =
        ws.windowStartupPolicy == .rememberLast &&
        filter.showItem('interface-window-startup-policy');
    final showLinuxDecorations =
        widget.capabilities.isLinuxDesktop &&
        filter.showItem('interface-linux-window-decorations');
    final showWindowsDecorations =
        widget.capabilities.isWindowsDesktop &&
        filter.showItem('interface-windows-window-decorations');

    return BlenderSettingsPanel(
      id: 'interface-window',
      title: 'Window',
      categoryBreadcrumb: filter.categoryBreadcrumb,
      expanded: filter.panelExpanded('interface-window'),
      onToggleExpanded: filter.toggleFor('interface-window'),
      palette: palette,
      child: SettingsSpacedColumn(
        spacing: 8,
        children: [
          if (showLinuxDecorations)
            _LinuxWindowDecorationRow(
              workspace: ws,
              palette: palette,
              capabilities: widget.capabilities,
            ),
          if (showWindowsDecorations)
            _renderSettingRow(
              'interface-windows-window-decorations',
              workspace: ws,
              palette: palette,
              capabilities: widget.capabilities,
            ),
          if (filter.showItem('interface-window-startup-policy'))
            _renderSettingRow(
              'interface-window-startup-policy',
              workspace: ws,
              palette: palette,
              capabilities: widget.capabilities,
            ),
          if (showRememberedRow)
            _WindowRememberedRow(
              geometry: ws.lastWindowGeometry,
              palette: palette,
              formatGeometry: _formatGeometry,
              onReset: ws.clearRememberedWindowGeometry,
            ),
          if (showCustomEditor)
            _WindowCustomBoundsEditor(
              palette: palette,
              widthController: _widthCtrl,
              heightController: _heightCtrl,
              xController: _xCtrl,
              yController: _yCtrl,
              maximized: _maximized,
              canCaptureCurrent: ws.supportsWindowGeometryBridge,
              hasCustomSaved: ws.customWindowGeometry != null,
              validationError: _validationError,
              onMaximizedChanged: (next) => setState(() => _maximized = next),
              onApply: _applyCustomBounds,
              onCaptureCurrent: () => unawaited(_captureCurrentWindow()),
              onReset: _resetCustomBounds,
            ),
        ],
      ),
    );
  }
}

final class _LinuxWindowDecorationRow extends StatefulWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;

  const _LinuxWindowDecorationRow({
    required this.workspace,
    required this.palette,
    required this.capabilities,
  });

  @override
  State<_LinuxWindowDecorationRow> createState() =>
      _LinuxWindowDecorationRowState();
}

final class _LinuxWindowDecorationRowState
    extends State<_LinuxWindowDecorationRow> {
  bool _awaitingRestartConfirm = false;

  @override
  void didUpdateWidget(_LinuxWindowDecorationRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_awaitingRestartConfirm &&
        !widget.workspace.linuxWindowDecorationRestartRequired) {
      _awaitingRestartConfirm = false;
    }
  }

  void _handleRestartPressed() {
    final counts = widget.workspace.activeLocalSessionCounts;
    if (counts.activeLocalShells > 0 || counts.activeLiveShares > 0) {
      setState(() => _awaitingRestartConfirm = true);
      return;
    }
    unawaited(widget.workspace.restartApplication());
  }

  void _confirmRestart() {
    setState(() => _awaitingRestartConfirm = false);
    unawaited(widget.workspace.restartApplication());
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final palette = widget.palette;
    return SettingsSpacedColumn(
      spacing: 8,
      children: [
        _renderSettingRow(
          'interface-linux-window-decorations',
          workspace: ws,
          palette: palette,
          capabilities: widget.capabilities,
          onBeforeWrite: () {
            if (_awaitingRestartConfirm) {
              setState(() => _awaitingRestartConfirm = false);
            }
          },
        ),
        if (ws.linuxWindowDecorationRestartRequired)
          _buildRestartControls(ws, palette),
      ],
    );
  }

  Widget _buildRestartControls(
    FtermWorkspaceController ws,
    FtermOverlayPalette palette,
  ) {
    if (!_awaitingRestartConfirm) {
      return Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: .center,
        children: [
          Text(
            'Restart fterm to apply window decoration change.',
            key: const ValueKey('settings-linux-decorations-restart-hint'),
            style: TextStyle(color: palette.accent, fontSize: 10.5),
          ),
          BlenderButton(
            buttonKey: const ValueKey('settings-linux-decorations-restart-now'),
            onPressed: _handleRestartPressed,
            icon: Icons.restart_alt,
            label: 'Restart Now',
            palette: palette,
          ),
        ],
      );
    }
    final impact = formatActiveSessionImpact(ws.activeLocalSessionCounts);
    return _ActiveSessionRestartConfirm(
      message: 'Restart now? This closes $impact.',
      messageColor: palette.accent,
      messageKey: const ValueKey(
        'settings-linux-decorations-restart-confirm-text',
      ),
      confirmKey: const ValueKey('settings-linux-decorations-confirm-restart'),
      cancelKey: const ValueKey('settings-linux-decorations-cancel-restart'),
      palette: palette,
      onConfirm: _confirmRestart,
      onCancel: () => setState(() => _awaitingRestartConfirm = false),
      inlineLayout: true,
    );
  }
}

final class _WindowRememberedRow extends StatelessWidget {
  final WindowGeometry? geometry;
  final FtermOverlayPalette palette;
  final String Function(WindowGeometry) formatGeometry;
  final VoidCallback onReset;

  const _WindowRememberedRow({
    required this.geometry,
    required this.palette,
    required this.formatGeometry,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) => BlenderPropertyRow(
    label: 'Saved Bounds',
    palette: palette,
    control: Row(
      children: [
        Expanded(
          child: Text(
            geometry == null ? 'Not saved yet' : formatGeometry(geometry!),
            key: const ValueKey('settings-window-remembered-value'),
            overflow: .ellipsis,
            style: TextStyle(
              color: geometry == null ? palette.muted : palette.foreground,
              fontSize: 11.5,
            ),
          ),
        ),
        const SizedBox(width: 8),
        BlenderButton(
          buttonKey: const ValueKey('settings-window-remember-reset'),
          label: 'Reset',
          variant: .ghost,
          palette: palette,
          onPressed: geometry != null ? onReset : null,
        ),
      ],
    ),
  );
}

final class _WindowCustomBoundsEditor extends StatelessWidget {
  final FtermOverlayPalette palette;
  final TextEditingController widthController;
  final TextEditingController heightController;
  final TextEditingController xController;
  final TextEditingController yController;
  final bool maximized;
  final bool canCaptureCurrent;
  final bool hasCustomSaved;
  final String? validationError;
  final ValueChanged<bool> onMaximizedChanged;
  final VoidCallback onApply;
  final VoidCallback onCaptureCurrent;
  final VoidCallback onReset;

  const _WindowCustomBoundsEditor({
    required this.palette,
    required this.widthController,
    required this.heightController,
    required this.xController,
    required this.yController,
    required this.maximized,
    required this.canCaptureCurrent,
    required this.hasCustomSaved,
    required this.validationError,
    required this.onMaximizedChanged,
    required this.onApply,
    required this.onCaptureCurrent,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) => SettingsSpacedColumn(
    spacing: 8,
    children: [
      BlenderPropertyRow(
        label: 'Size (W × H)',
        palette: palette,
        control: Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('settings-window-custom-width'),
                controller: widthController,
                keyboardType: .number,
                style: TextStyle(color: palette.foreground, fontSize: 11.5),
                decoration: blenderInputDecoration(
                  palette: palette,
                  labelText: 'Width',
                  hintText: '1280',
                ),
                onSubmitted: (_) => onApply(),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('settings-window-custom-height'),
                controller: heightController,
                keyboardType: .number,
                style: TextStyle(color: palette.foreground, fontSize: 11.5),
                decoration: blenderInputDecoration(
                  palette: palette,
                  labelText: 'Height',
                  hintText: '720',
                ),
                onSubmitted: (_) => onApply(),
              ),
            ),
          ],
        ),
      ),
      BlenderPropertyRow(
        label: 'Position (X, Y)',
        palette: palette,
        control: Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('settings-window-custom-x'),
                controller: xController,
                keyboardType: .number,
                style: TextStyle(color: palette.foreground, fontSize: 11.5),
                decoration: blenderInputDecoration(
                  palette: palette,
                  labelText: 'X',
                  hintText: 'Auto',
                ),
                onSubmitted: (_) => onApply(),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('settings-window-custom-y'),
                controller: yController,
                keyboardType: .number,
                style: TextStyle(color: palette.foreground, fontSize: 11.5),
                decoration: blenderInputDecoration(
                  palette: palette,
                  labelText: 'Y',
                  hintText: 'Auto',
                ),
                onSubmitted: (_) => onApply(),
              ),
            ),
          ],
        ),
      ),
      BlenderCheckboxRow(
        label: 'Start Maximized',
        caption: 'Launch expanded to the display work area',
        value: maximized,
        controlKey: const ValueKey('settings-window-custom-maximized'),
        palette: palette,
        onChanged: onMaximizedChanged,
      ),
      BlenderPropertyRow(
        label: 'Actions',
        palette: palette,
        control: Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: .center,
          children: [
            BlenderButton(
              buttonKey: const ValueKey('settings-window-custom-apply'),
              label: 'Apply',
              palette: palette,
              onPressed: onApply,
            ),
            BlenderButton(
              buttonKey: const ValueKey('settings-window-custom-capture'),
              label: 'Use Current Window',
              palette: palette,
              onPressed: canCaptureCurrent ? onCaptureCurrent : null,
            ),
            BlenderButton(
              buttonKey: const ValueKey('settings-window-custom-reset'),
              label: 'Reset',
              variant: .ghost,
              palette: palette,
              onPressed: hasCustomSaved ? onReset : null,
            ),
          ],
        ),
      ),
      if (validationError case final error?)
        Container(
          key: const ValueKey('settings-window-custom-error'),
          padding: const .symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: palette.danger.withValues(alpha: 0.12),
            borderRadius: .circular(6),
            border: .all(color: palette.danger),
          ),
          child: Text(
            error,
            style: TextStyle(color: palette.danger, fontSize: 11),
          ),
        ),
    ],
  );
}

/// Builds the collapsible panels for the **Themes** section (Theme &
/// Appearance and Background).
final class SettingsThemesSection extends StatefulWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether running in Web mode.
  final bool isWeb;

  /// Optional platform override for hermetic testing.
  final TargetPlatform? platformOverride;

  /// Optional precomputed capability context shared from the parent overlay.
  final FtermCapabilityContext? capabilities;

  /// Panel visibility, collapse state, and search-filter configuration.
  final SettingsPanelFilter filter;

  /// Optional injectable file picker seam for testing `Import Theme...`.
  @visibleForTesting
  final ThemeImportFilePicker? pickThemeImportFile;

  /// Creates the Themes settings section.
  const SettingsThemesSection({
    super.key,
    required this.workspace,
    required this.palette,
    required this.isWeb,
    this.platformOverride,
    this.capabilities,
    this.filter = const SettingsPanelFilter.showAll(),
    @visibleForTesting this.pickThemeImportFile,
  });

  @override
  State<SettingsThemesSection> createState() => _SettingsThemesSectionState();
}

final class _SettingsThemesSectionState extends State<SettingsThemesSection> {
  late final TextEditingController _wallpaperCtrl;
  late String _lastSyncedWallpaperPath;
  bool _editingWallpaper = false;

  @override
  void initState() {
    super.initState();
    _lastSyncedWallpaperPath = widget.workspace.backgroundImagePath ?? '';
    _wallpaperCtrl = TextEditingController(text: _lastSyncedWallpaperPath);
  }

  @override
  void didUpdateWidget(SettingsThemesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final expected = widget.workspace.backgroundImagePath ?? '';
    if (expected != _lastSyncedWallpaperPath) {
      _lastSyncedWallpaperPath = expected;
      if (!_editingWallpaper && _wallpaperCtrl.text != expected) {
        _wallpaperCtrl.text = expected;
      }
    }
  }

  @override
  void dispose() {
    _wallpaperCtrl.dispose();
    super.dispose();
  }

  void _toggleWallpaperEdit() {
    final next = !_editingWallpaper;
    if (!next) {
      _wallpaperCtrl.text = _lastSyncedWallpaperPath;
    } else if (_wallpaperCtrl.text != _lastSyncedWallpaperPath) {
      _wallpaperCtrl.text = _lastSyncedWallpaperPath;
    }
    setState(() => _editingWallpaper = next);
  }

  void _applyWallpaper() {
    final path = _wallpaperCtrl.text;
    setState(() => _editingWallpaper = false);
    unawaited(widget.workspace.setBackgroundImagePath(path));
  }

  void _clearWallpaper() {
    _lastSyncedWallpaperPath = '';
    _wallpaperCtrl.clear();
    setState(() => _editingWallpaper = false);
    unawaited(widget.workspace.setBackgroundImagePath(null));
  }

  @override
  Widget build(BuildContext context) {
    final filter = widget.filter;
    final ws = widget.workspace;
    final palette = widget.palette;
    final capabilities =
        widget.capabilities ??
        FtermCapabilityContext.fromWorkspace(
          ws,
          isWeb: widget.isWeb,
          platform: widget.platformOverride ?? Theme.of(context).platform,
        );

    return SettingsSpacedColumn(
      children: [
        if (filter.showPanel('themes-appearance'))
          _ThemesAppearancePanel(
            workspace: ws,
            palette: palette,
            isWeb: widget.isWeb,
            capabilities: capabilities,
            filter: filter,
            pickImportFile: widget.pickThemeImportFile,
          ),
        if (filter.showPanel('themes-background'))
          _ThemesBackgroundPanel(
            workspace: ws,
            palette: palette,
            capabilities: capabilities,
            filter: filter,
            wallpaperController: _wallpaperCtrl,
            editingWallpaper: _editingWallpaper,
            onToggleWallpaperEdit: _toggleWallpaperEdit,
            onApplyWallpaper: _applyWallpaper,
            onClearWallpaper: _clearWallpaper,
          ),
      ],
    );
  }
}

final class _ThemesAppearancePanel extends StatefulWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final bool isWeb;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;
  final ThemeImportFilePicker? pickImportFile;

  const _ThemesAppearancePanel({
    required this.workspace,
    required this.palette,
    required this.isWeb,
    required this.capabilities,
    required this.filter,
    this.pickImportFile,
  });

  @override
  State<_ThemesAppearancePanel> createState() => _ThemesAppearancePanelState();
}

final class _ThemesAppearancePanelState extends State<_ThemesAppearancePanel> {
  late tui.TerminalBrightness _systemEditingSlot;

  @override
  void initState() {
    super.initState();
    _systemEditingSlot = widget.workspace.platformBrightness;
  }

  @override
  void didUpdateWidget(_ThemesAppearancePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      _systemEditingSlot = widget.workspace.platformBrightness;
    }
  }

  tui.TerminalBrightness _effectiveEditingSlot(ThemeAppearanceMode mode) =>
      switch (mode) {
        .dark => .dark,
        .light => .light,
        .system => _systemEditingSlot,
      };

  void _handleSelectEntry(ThemeCatalogEntry entry, ThemeAppearanceMode mode) {
    if (mode == .system) {
      widget.workspace.selectThemeForSlot(
        slot: _systemEditingSlot,
        themeId: entry.id,
        theme: entry.theme,
      );
      return;
    }
    final ThemeAppearanceMode nextMode = entry.brightness == .light
        ? .light
        : .dark;
    widget.workspace.selectThemeForSlot(
      slot: entry.brightness,
      themeId: entry.id,
      theme: entry.theme,
      appearanceMode: nextMode,
    );
  }

  SettingsThemePairing? _resolvePairing({
    required ThemeCatalogEntry? selectedEntry,
    required tui.TerminalBrightness editingSlot,
    required String darkThemeId,
    required String lightThemeId,
  }) {
    final target = resolveThemePairing(
      selectedEntry: selectedEntry,
      editingSlot: editingSlot,
      darkThemeId: darkThemeId,
      lightThemeId: lightThemeId,
      lookupById: widget.workspace.themeCatalog.byId,
    );
    if (target == null) return null;
    return SettingsThemePairing(
      targetSlot: target.targetSlot,
      counterpart: target.counterpart,
      isPaired: target.isPaired,
      onApply: () => widget.workspace.selectThemeForSlot(
        slot: target.targetSlot,
        themeId: target.counterpart.id,
        theme: target.counterpart.theme,
      ),
    );
  }

  tui.TerminalColorTheme _resolveSpecimenTheme({
    required ThemeAppearanceMode mode,
    required tui.TerminalBrightness editingSlot,
  }) {
    final ws = widget.workspace;
    if (mode != .system || editingSlot == ws.platformBrightness) {
      return ws.activeTerminalTheme;
    }
    return ws.resolveThemeForSlot(editingSlot);
  }

  String _themeDisplayName(String rawId) {
    final canonical = canonicalizeThemeId(rawId);
    if (widget.workspace.themeCatalog.byId(canonical) case final entry?) {
      return entry.name;
    }
    return canonical;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.workspace,
    builder: (context, _) {
      final ws = widget.workspace;
      final palette = widget.palette;
      final filter = widget.filter;
      final settings = ws.workspaceSettings.themeSettings;
      final mode = settings.appearanceMode;
      final editingSlot = _effectiveEditingSlot(mode);
      final selectedSlotId = editingSlot == .dark
          ? canonicalizeThemeId(settings.darkThemeId)
          : canonicalizeThemeId(settings.lightThemeId);
      final selectedEntry = ws.themeCatalog.byId(selectedSlotId);
      final pairing = mode == .system
          ? _resolvePairing(
              selectedEntry: selectedEntry,
              editingSlot: editingSlot,
              darkThemeId: settings.darkThemeId,
              lightThemeId: settings.lightThemeId,
            )
          : null;
      final specimenTheme = _resolveSpecimenTheme(
        mode: mode,
        editingSlot: editingSlot,
      );

      return BlenderSettingsPanel(
        id: 'themes-appearance',
        title: 'Theme & Appearance',
        categoryBreadcrumb: filter.categoryBreadcrumb,
        expanded: filter.panelExpanded('themes-appearance'),
        onToggleExpanded: filter.toggleFor('themes-appearance'),
        palette: palette,
        child: SettingsSpacedColumn(
          children: [
            if (filter.showItem('themes-preset'))
              SettingsThemeSpecimenPreview(
                theme: specimenTheme,
                palette: palette,
                hasCustomCursorColor:
                    settings.customOverrides.cursorColor != null,
                pairing: pairing,
              ),
            if (filter.showItem('themes-appearance-mode'))
              _renderSettingRow(
                'themes-appearance-mode',
                workspace: ws,
                palette: palette,
                capabilities: widget.capabilities,
              ),
            if (filter.showItem('themes-preset') && mode == .system)
              Row(
                children: [
                  Expanded(
                    child: _ThemeSlotCard(
                      key: const ValueKey('settings-theme-slot-dark'),
                      slot: .dark,
                      title: 'Dark Theme',
                      themeName: _themeDisplayName(settings.darkThemeId),
                      isEditing: _systemEditingSlot == .dark,
                      isActive: ws.platformBrightness == .dark,
                      palette: palette,
                      onTap: () => setState(() => _systemEditingSlot = .dark),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ThemeSlotCard(
                      key: const ValueKey('settings-theme-slot-light'),
                      slot: .light,
                      title: 'Light Theme',
                      themeName: _themeDisplayName(settings.lightThemeId),
                      isEditing: _systemEditingSlot == .light,
                      isActive: ws.platformBrightness == .light,
                      palette: palette,
                      onTap: () => setState(() => _systemEditingSlot = .light),
                    ),
                  ),
                ],
              ),
            if (filter.showItem('themes-preset'))
              SettingsThemePicker(
                workspace: ws,
                palette: palette,
                isWeb: widget.isWeb,
                selectedThemeId: selectedSlotId,
                referenceTheme: specimenTheme,
                // ignore: invalid_use_of_visible_for_testing_member
                pickImportFile: widget.pickImportFile,
                onSelectEntry: (entry) => _handleSelectEntry(entry, mode),
              ),
          ],
        ),
      );
    },
  );
}

final class _ThemeSlotCard extends StatelessWidget {
  final tui.TerminalBrightness slot;
  final String title;
  final String themeName;
  final bool isEditing;
  final bool isActive;
  final FtermOverlayPalette palette;
  final VoidCallback onTap;

  const _ThemeSlotCard({
    super.key,
    required this.slot,
    required this.title,
    required this.themeName,
    required this.isEditing,
    required this.isActive,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: .circular(4),
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: isEditing
            ? palette.accent.withValues(alpha: 0.14)
            : palette.surfaceAlt,
        borderRadius: .circular(4),
        border: Border.all(
          color: isEditing ? palette.accent : palette.border,
          width: isEditing ? 1.2 : 1.0,
        ),
      ),
      child: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: palette.muted,
                  ),
                ),
              ),
              if (isActive)
                Container(
                  key: ValueKey('settings-theme-slot-active-${slot.name}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: palette.accent,
                    borderRadius: .circular(3),
                  ),
                  child: Text(
                    'Active',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w600,
                      color: settingsContrastingOnColor(palette.accent),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            themeName,
            maxLines: 1,
            overflow: .ellipsis,
            style: TextStyle(fontSize: 12, color: palette.foreground),
          ),
        ],
      ),
    ),
  );
}

/// Builds the **Typography** section (live font specimen preview, font size,
/// and inline font family catalog picker).
final class SettingsTypographySection extends StatelessWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether running in Web mode.
  final bool isWeb;

  /// Optional platform override for hermetic testing.
  final TargetPlatform? platformOverride;

  /// Optional precomputed capability context shared from the parent overlay.
  final FtermCapabilityContext? capabilities;

  /// Panel visibility, collapse state, and search-filter configuration.
  final SettingsPanelFilter filter;

  /// Creates the Typography settings section.
  const SettingsTypographySection({
    super.key,
    required this.workspace,
    required this.palette,
    this.isWeb = false,
    this.platformOverride,
    this.capabilities,
    this.filter = const SettingsPanelFilter.showAll(),
  });

  @override
  Widget build(BuildContext context) {
    final resolvedCapabilities =
        capabilities ??
        FtermCapabilityContext.fromWorkspace(
          workspace,
          isWeb: isWeb,
          platform: platformOverride ?? Theme.of(context).platform,
        );
    return SettingsSpacedColumn(
      children: [
        if (filter.showPanel('typography-font'))
          _TypographyPanel(
            workspace: workspace,
            palette: palette,
            capabilities: resolvedCapabilities,
            filter: filter,
          ),
      ],
    );
  }
}

final class _TypographyPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;

  const _TypographyPanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
  });

  @override
  Widget build(BuildContext context) {
    final showFontFamily = filter.showItem('typography-font-family');
    final showFontSize = filter.showItem('typography-font-size');
    return BlenderSettingsPanel(
      id: 'typography-font',
      title: 'Typography',
      categoryBreadcrumb: filter.categoryBreadcrumb,
      expanded: filter.panelExpanded('typography-font'),
      onToggleExpanded: filter.toggleFor('typography-font'),
      palette: palette,
      child: SettingsSpacedColumn(
        spacing: 8,
        children: [
          if (showFontFamily || showFontSize)
            SettingsFontSpecimenPreview(
              workspace: workspace,
              palette: palette,
              isWeb: capabilities.isWeb,
              platformOverride: capabilities.platform,
            ),
          if (showFontSize)
            _FontSizePropertyRow(workspace: workspace, palette: palette),
          if (showFontFamily)
            SettingsFontFamilyRow(
              workspace: workspace,
              palette: palette,
              isWeb: capabilities.isWeb,
              initiallyExpanded: filter.onlyPanelId == null,
            ),
        ],
      ),
    );
  }
}

final class _ThemesBackgroundPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;
  final TextEditingController wallpaperController;
  final bool editingWallpaper;
  final VoidCallback onToggleWallpaperEdit;
  final VoidCallback onApplyWallpaper;
  final VoidCallback onClearWallpaper;

  const _ThemesBackgroundPanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
    required this.wallpaperController,
    required this.editingWallpaper,
    required this.onToggleWallpaperEdit,
    required this.onApplyWallpaper,
    required this.onClearWallpaper,
  });

  @override
  Widget build(BuildContext context) => BlenderSettingsPanel(
    id: 'themes-background',
    title: 'Background',
    categoryBreadcrumb: filter.categoryBreadcrumb,
    expanded: filter.panelExpanded('themes-background'),
    onToggleExpanded: filter.toggleFor('themes-background'),
    palette: palette,
    child: SettingsSpacedColumn(
      children: [
        if (filter.showItem('themes-bg-opacity'))
          _renderSettingRow(
            'themes-bg-opacity',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (filter.showItem('themes-wallpaper'))
          _WallpaperPropertyRow(
            workspace: workspace,
            palette: palette,
            controller: wallpaperController,
            isWeb: capabilities.isWeb,
            isEditing: editingWallpaper,
            onToggleEdit: onToggleWallpaperEdit,
            onApply: onApplyWallpaper,
            onClear: onClearWallpaper,
          ),
      ],
    ),
  );
}

final class _FontSizePropertyRow extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _FontSizePropertyRow({required this.workspace, required this.palette});

  static String _formatFontSize(double size) => size == size.roundToDouble()
      ? '${size.toInt()} pt'
      : '${size.toStringAsFixed(1)} pt';

  @override
  Widget build(BuildContext context) {
    final size = workspace.effectiveFontSize;
    final canDecrease = size > FtermPreferences.minFontSize;
    final canIncrease = size < FtermPreferences.maxFontSize;
    final hasOverride = workspace.preferences.fontSize != null;

    return BlenderPropertyRow(
      label: 'Font Size',
      palette: palette,
      control: Row(
        children: [
          _StepperButton(
            key: const ValueKey('settings-font-decrease'),
            label: '-',
            palette: palette,
            onPressed: canDecrease
                ? () => workspace.adjustFontSize(-1.0)
                : null,
          ),
          Container(
            height: 26,
            padding: const .symmetric(horizontal: 14),
            alignment: .center,
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border.symmetric(
                horizontal: BorderSide(color: palette.border),
              ),
            ),
            child: Text(
              _formatFontSize(size),
              key: const ValueKey('settings-font-size-value'),
              style: TextStyle(
                color: palette.foreground,
                fontSize: 11.5,
                fontWeight: .w600,
              ),
            ),
          ),
          _StepperButton(
            key: const ValueKey('settings-font-increase'),
            label: '+',
            palette: palette,
            isRight: true,
            onPressed: canIncrease ? () => workspace.adjustFontSize(1.0) : null,
          ),
          const SizedBox(width: 8),
          BlenderButton(
            buttonKey: const ValueKey('settings-font-reset'),
            label: 'Reset',
            variant: .ghost,
            palette: palette,
            onPressed: hasOverride ? workspace.resetFontSize : null,
          ),
        ],
      ),
    );
  }
}

final class _StepperButton extends StatelessWidget {
  final String label;
  final FtermOverlayPalette palette;
  final VoidCallback? onPressed;
  final bool isRight;

  const _StepperButton({
    super.key,
    required this.label,
    required this.palette,
    required this.onPressed,
    this.isRight = false,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: 28,
    height: 26,
    decoration: BoxDecoration(
      color: palette.surface,
      borderRadius: isRight
          ? const BorderRadius.horizontal(right: .circular(5))
          : const BorderRadius.horizontal(left: .circular(5)),
      border: .all(color: palette.border),
    ),
    clipBehavior: .antiAlias,
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: onPressed == null
                  ? palette.muted.withValues(alpha: 0.4)
                  : palette.foreground,
              fontSize: 13,
              fontWeight: .w600,
            ),
          ),
        ),
      ),
    ),
  );
}

final class _WallpaperPropertyRow extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final TextEditingController controller;
  final bool isWeb;
  final bool isEditing;
  final VoidCallback onToggleEdit;
  final VoidCallback onApply;
  final VoidCallback onClear;

  const _WallpaperPropertyRow({
    required this.workspace,
    required this.palette,
    required this.controller,
    required this.isWeb,
    required this.isEditing,
    required this.onToggleEdit,
    required this.onApply,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final currentPath = workspace.backgroundImagePath;
    final hasWallpaper = currentPath != null;
    final wallpaperError = workspace.lastWallpaperError;
    return SettingsSpacedColumn(
      spacing: 8,
      children: [
        BlenderPropertyRow(
          label: 'Wallpaper',
          palette: palette,
          control: Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: .center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  hasWallpaper ? currentPath : 'None',
                  overflow: .ellipsis,
                  style: TextStyle(
                    color: hasWallpaper ? palette.foreground : palette.muted,
                    fontSize: 11,
                  ),
                ),
              ),
              BlenderButton(
                buttonKey: const ValueKey('settings-wallpaper-edit'),
                label: isEditing ? 'Cancel' : 'Set Wallpaper',
                palette: palette,
                onPressed: onToggleEdit,
              ),
              BlenderButton(
                buttonKey: const ValueKey('settings-wallpaper-clear'),
                label: 'Clear',
                variant: .ghost,
                palette: palette,
                onPressed: hasWallpaper ? onClear : null,
              ),
            ],
          ),
        ),
        if (isEditing)
          BlenderPropertyRow(
            label: isWeb ? 'Storage Key' : 'Image Path',
            palette: palette,
            control: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('settings-wallpaper-path-field'),
                    controller: controller,
                    style: TextStyle(color: palette.foreground, fontSize: 11.5),
                    decoration: blenderInputDecoration(
                      palette: palette,
                      hintText: isWeb
                          ? 'e.g. wallpaper.png'
                          : 'Path to PNG, JPEG, or WebP image',
                    ),
                    onSubmitted: (_) => onApply(),
                  ),
                ),
                const SizedBox(width: 6),
                BlenderButton(
                  buttonKey: const ValueKey('settings-wallpaper-apply'),
                  label: 'Apply',
                  palette: palette,
                  onPressed: onApply,
                ),
              ],
            ),
          ),
        if (wallpaperError != null && wallpaperError.isNotEmpty)
          Container(
            key: const ValueKey('settings-wallpaper-error'),
            padding: const .symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: palette.danger.withValues(alpha: 0.12),
              borderRadius: .circular(6),
              border: .all(color: palette.danger),
            ),
            child: Text(
              wallpaperError,
              style: TextStyle(color: palette.danger, fontSize: 11),
            ),
          ),
      ],
    );
  }
}

/// Builds the desktop-only **Shell** section panel (shell preset, executable,
/// arguments, and login shell flag), owning its text controllers locally.
final class SettingsShellSection extends StatefulWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether running on Web/Wasm.
  final bool isWeb;

  /// Optional platform override for hermetic testing.
  final TargetPlatform? platformOverride;

  /// Optional precomputed capability context shared from the parent overlay.
  final FtermCapabilityContext? capabilities;

  /// Panel visibility, collapse state, and search-filter configuration.
  final SettingsPanelFilter filter;

  /// Creates the Shell settings section.
  const SettingsShellSection({
    super.key,
    required this.workspace,
    required this.palette,
    this.isWeb = false,
    this.platformOverride,
    this.capabilities,
    this.filter = const SettingsPanelFilter.showAll(),
  });

  @override
  State<SettingsShellSection> createState() => _SettingsShellSectionState();
}

final class _SettingsShellSectionState extends State<SettingsShellSection> {
  late final TextEditingController _shellExecCtrl;
  late final TextEditingController _shellArgsCtrl;

  @override
  void initState() {
    super.initState();
    final prefs = widget.workspace.preferences;
    _shellExecCtrl = TextEditingController(text: prefs.shellExecutable ?? '');
    _shellArgsCtrl = TextEditingController(
      text: FtermWorkspaceController.formatShellArguments(prefs.shellArguments),
    );
  }

  @override
  void didUpdateWidget(SettingsShellSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncControllersFromPreferences();
  }

  @override
  void dispose() {
    _shellExecCtrl.dispose();
    _shellArgsCtrl.dispose();
    super.dispose();
  }

  void _syncControllersFromPreferences() {
    final prefs = widget.workspace.preferences;
    final expectedExec = prefs.shellExecutable ?? '';
    if (_shellExecCtrl.text.trim() != expectedExec) {
      _shellExecCtrl.text = expectedExec;
    }
    final parsedArgs = FtermWorkspaceController.parseShellArguments(
      _shellArgsCtrl.text,
    );
    if (!listEquals(parsedArgs, prefs.shellArguments)) {
      _shellArgsCtrl.text = FtermWorkspaceController.formatShellArguments(
        prefs.shellArguments,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final palette = widget.palette;
    final filter = widget.filter;
    final capabilities =
        widget.capabilities ??
        FtermCapabilityContext.fromWorkspace(
          ws,
          isWeb: widget.isWeb,
          platform: widget.platformOverride ?? Theme.of(context).platform,
        );
    final isWindows = capabilities.isWindows;

    return BlenderSettingsPanel(
      id: 'shell-default',
      title: 'Default Shell',
      categoryBreadcrumb: filter.categoryBreadcrumb,
      expanded: filter.panelExpanded('shell-default'),
      onToggleExpanded: filter.toggleFor('shell-default'),
      palette: palette,
      child: SettingsSpacedColumn(
        children: [
          if (filter.showItem('shell-preset'))
            _renderSettingRow(
              'shell-preset',
              workspace: ws,
              palette: palette,
              capabilities: capabilities,
            ),
          if (filter.showItem('shell-executable'))
            BlenderPropertyRow(
              label: 'Shell Executable',
              palette: palette,
              control: TextField(
                key: const ValueKey('settings-shell-executable'),
                controller: _shellExecCtrl,
                style: TextStyle(color: palette.foreground, fontSize: 11.5),
                decoration: blenderInputDecoration(
                  palette: palette,
                  hintText: isWindows
                      ? 'Leave blank for default (e.g. pwsh, powershell.exe)'
                      : r'Leave blank for $SHELL (e.g. zsh, /bin/zsh)',
                ),
                onChanged: (value) {
                  final trimmed = value.trim();
                  ws.updatePreferences(
                    ws.preferences.copyWith(
                      shellExecutable: trimmed,
                      clearShellExecutable: trimmed.isEmpty,
                    ),
                  );
                },
              ),
            ),
          if (filter.showItem('shell-arguments'))
            BlenderPropertyRow(
              label: 'Shell Arguments',
              palette: palette,
              control: TextField(
                key: const ValueKey('settings-shell-arguments'),
                controller: _shellArgsCtrl,
                style: TextStyle(color: palette.foreground, fontSize: 11.5),
                decoration: blenderInputDecoration(
                  palette: palette,
                  hintText: 'Flags (e.g. -l --norc or -c "tmux new")',
                ),
                onChanged: (value) => ws.updatePreferences(
                  ws.preferences.copyWith(
                    shellArguments:
                        FtermWorkspaceController.parseShellArguments(value),
                  ),
                ),
              ),
            ),
          if (filter.showItem('shell-login'))
            _renderSettingRow(
              'shell-login',
              workspace: ws,
              palette: palette,
              capabilities: capabilities,
            ),
        ],
      ),
    );
  }
}

/// Builds the **System** section panels (Graphics & Performance, Sound, and
/// Backup & Transfer).
final class SettingsSystemSection extends StatelessWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether running on Web/Wasm.
  final bool isWeb;

  /// Optional platform override for hermetic testing.
  final TargetPlatform? platformOverride;

  /// Optional precomputed capability context shared from the parent overlay.
  final FtermCapabilityContext? capabilities;

  /// Panel visibility, collapse state, and search-filter configuration.
  final SettingsPanelFilter filter;

  /// Optional callback invoked when the user clicks **Export…**.
  final VoidCallback? onExportBundle;

  /// Optional callback invoked when the user clicks **Import…**.
  final VoidCallback? onImportBundle;

  /// Creates the System settings section.
  const SettingsSystemSection({
    super.key,
    required this.workspace,
    required this.palette,
    required this.isWeb,
    this.platformOverride,
    this.capabilities,
    this.filter = const SettingsPanelFilter.showAll(),
    this.onExportBundle,
    this.onImportBundle,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedCapabilities =
        capabilities ??
        FtermCapabilityContext.fromWorkspace(
          workspace,
          isWeb: isWeb,
          platform: platformOverride ?? Theme.of(context).platform,
        );
    final showGpuDriver =
        resolvedCapabilities.isWindowsDesktop &&
        filter.showItem('system-gpu-driver');
    final showPerfHud = filter.showItem('system-perf-hud');
    final showKittyTempFile =
        resolvedCapabilities.hasLocalDesktopShell &&
        filter.showItem('system-kitty-temp-file');
    final showKittyFileMedium =
        resolvedCapabilities.hasLocalDesktopShell &&
        filter.showItem('system-kitty-file-medium');
    final showKittySharedMemory =
        resolvedCapabilities.hasLocalDesktopShell &&
        (resolvedCapabilities.isLinuxDesktop ||
            resolvedCapabilities.isMacOsDesktop) &&
        filter.showItem('system-kitty-shared-memory');
    final showKittyGpuCacheImages = filter.showItem(
      'system-kitty-gpu-cache-images',
    );
    final showKittyGpuCacheMiB = filter.showItem('system-kitty-gpu-cache-mib');
    final showPtyReadBufferKiB =
        resolvedCapabilities.hasLocalDesktopShell &&
        filter.showItem('system-pty-read-buffer-kib');
    final showScrollbackLines = filter.showItem('system-scrollback-lines');

    return SettingsSpacedColumn(
      children: [
        if (filter.showPanel('system-graphics') &&
            (showPerfHud ||
                showGpuDriver ||
                showScrollbackLines ||
                showKittyGpuCacheImages ||
                showKittyGpuCacheMiB ||
                showPtyReadBufferKiB))
          _SystemGraphicsPanel(
            workspace: workspace,
            palette: palette,
            capabilities: resolvedCapabilities,
            filter: filter,
            showPerfHud: showPerfHud,
            showGpuDriver: showGpuDriver,
            showScrollbackLines: showScrollbackLines,
            showKittyGpuCacheImages: showKittyGpuCacheImages,
            showKittyGpuCacheMiB: showKittyGpuCacheMiB,
            showPtyReadBufferKiB: showPtyReadBufferKiB,
          ),
        if (filter.showPanel('system-kitty-media') &&
            (showKittyTempFile || showKittyFileMedium || showKittySharedMemory))
          _SystemKittyMediaPanel(
            workspace: workspace,
            palette: palette,
            capabilities: resolvedCapabilities,
            filter: filter,
            showTempFile: showKittyTempFile,
            showFileMedium: showKittyFileMedium,
            showSharedMemory: showKittySharedMemory,
          ),
        if (filter.showPanel('system-sound'))
          _SystemSoundPanel(
            workspace: workspace,
            palette: palette,
            capabilities: resolvedCapabilities,
            filter: filter,
          ),
        if (filter.showPanel('system-backup-transfer') &&
            filter.showItem('system-backup-transfer'))
          _SystemBackupTransferPanel(
            palette: palette,
            filter: filter,
            onExportBundle: onExportBundle,
            onImportBundle: onImportBundle,
          ),
      ],
    );
  }
}

final class _SystemGraphicsPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;
  final bool showPerfHud;
  final bool showGpuDriver;
  final bool showScrollbackLines;
  final bool showKittyGpuCacheImages;
  final bool showKittyGpuCacheMiB;
  final bool showPtyReadBufferKiB;

  const _SystemGraphicsPanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
    required this.showPerfHud,
    required this.showGpuDriver,
    required this.showScrollbackLines,
    required this.showKittyGpuCacheImages,
    required this.showKittyGpuCacheMiB,
    required this.showPtyReadBufferKiB,
  });

  @override
  Widget build(BuildContext context) => BlenderSettingsPanel(
    id: 'system-graphics',
    title: 'Graphics & Performance',
    categoryBreadcrumb: filter.categoryBreadcrumb,
    expanded: filter.panelExpanded('system-graphics'),
    onToggleExpanded: filter.toggleFor('system-graphics'),
    palette: palette,
    child: SettingsSpacedColumn(
      children: [
        if (showPerfHud)
          _renderSettingRow(
            'system-perf-hud',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (showGpuDriver)
          _GpuDriverPreferenceRow(
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (showScrollbackLines) ...[
          _ScrollbackLinesSliderRow(workspace: workspace, palette: palette),
          Text(
            capabilities.hasLocalDesktopShell
                ? 'Applies live to local shell retention and remote client '
                      'scrollback cache. Remote session history is controlled '
                      'by termui_cast --scrollback-lines; new remote shells '
                      'spawned over authenticated wss:// relays request this '
                      'limit.'
                : 'Applies live to the remote client scrollback cache. '
                      'Remote session history is controlled by '
                      'termui_cast --scrollback-lines; new remote shells '
                      'spawned over authenticated wss:// relays request this '
                      'limit.',
            key: const ValueKey('settings-scrollback-lines-hint'),
            style: TextStyle(color: palette.muted, fontSize: 11),
          ),
        ],
        if (showKittyGpuCacheImages)
          _renderSettingRow(
            'system-kitty-gpu-cache-images',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (showKittyGpuCacheMiB)
          _renderSettingRow(
            'system-kitty-gpu-cache-mib',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (showKittyGpuCacheImages || showKittyGpuCacheMiB)
          Text(
            'Per-cache limit for Kitty graphics retained in GPU memory. '
            'Older images are evicted when either limit is reached.',
            style: TextStyle(color: palette.muted, fontSize: 11),
          ),
        if (showPtyReadBufferKiB) ...[
          _renderSettingRow(
            'system-pty-read-buffer-kib',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
          Text(
            'Native Unix PTY reader buffer size per pane. '
            'Applies to newly opened shells.',
            style: TextStyle(color: palette.muted, fontSize: 11),
          ),
        ],
      ],
    ),
  );
}

final class _SystemKittyMediaPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;
  final bool showTempFile;
  final bool showFileMedium;
  final bool showSharedMemory;

  const _SystemKittyMediaPanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
    required this.showTempFile,
    required this.showFileMedium,
    required this.showSharedMemory,
  });

  @override
  Widget build(BuildContext context) => BlenderSettingsPanel(
    id: 'system-kitty-media',
    title: 'Kitty Graphics Media',
    categoryBreadcrumb: filter.categoryBreadcrumb,
    expanded: filter.panelExpanded('system-kitty-media'),
    onToggleExpanded: filter.toggleFor('system-kitty-media'),
    palette: palette,
    child: SettingsSpacedColumn(
      spacing: 8,
      children: [
        if (showTempFile)
          _renderSettingRow(
            'system-kitty-temp-file',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (showFileMedium)
          _renderSettingRow(
            'system-kitty-file-medium',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (showSharedMemory)
          _renderSettingRow(
            'system-kitty-shared-memory',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
      ],
    ),
  );
}

final class _SystemSoundPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;

  const _SystemSoundPanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
  });

  @override
  Widget build(BuildContext context) => BlenderSettingsPanel(
    id: 'system-sound',
    title: 'Sound',
    categoryBreadcrumb: filter.categoryBreadcrumb,
    expanded: filter.panelExpanded('system-sound'),
    onToggleExpanded: filter.toggleFor('system-sound'),
    palette: palette,
    child: SettingsSpacedColumn(
      spacing: 8,
      children: [
        if (filter.showItem('system-audio-mute'))
          _renderSettingRow(
            'system-audio-mute',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (filter.showItem('system-audio-volume'))
          _renderSettingRow(
            'system-audio-volume',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
      ],
    ),
  );
}

final class _SystemBackupTransferPanel extends StatelessWidget {
  final FtermOverlayPalette palette;
  final SettingsPanelFilter filter;
  final VoidCallback? onExportBundle;
  final VoidCallback? onImportBundle;

  const _SystemBackupTransferPanel({
    required this.palette,
    required this.filter,
    this.onExportBundle,
    this.onImportBundle,
  });

  @override
  Widget build(BuildContext context) => BlenderSettingsPanel(
    id: 'system-backup-transfer',
    title: 'Backup & Transfer',
    categoryBreadcrumb: filter.categoryBreadcrumb,
    expanded: filter.panelExpanded('system-backup-transfer'),
    onToggleExpanded: filter.toggleFor('system-backup-transfer'),
    palette: palette,
    child: SettingsSpacedColumn(
      spacing: 8,
      children: [
        BlenderPropertyRow(
          label: 'Settings Bundle',
          palette: palette,
          control: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              BlenderButton(
                buttonKey: const ValueKey('settings-system-export-bundle'),
                label: 'Export Settings & Shaders…',
                icon: Icons.file_upload_outlined,
                palette: palette,
                onPressed: onExportBundle,
              ),
              BlenderButton(
                buttonKey: const ValueKey('settings-system-import-bundle'),
                label: 'Import Settings & Shaders…',
                icon: Icons.file_download_outlined,
                palette: palette,
                onPressed: onImportBundle,
              ),
            ],
          ),
        ),
        Text(
          'Export or import portable .fterm.zip bundles containing '
          'preferences, custom shaders, user themes, and relay profiles.',
          style: TextStyle(color: palette.muted, fontSize: 11),
        ),
      ],
    ),
  );
}

/// Formats active local shells and live broadcasts into a concise human phrase.
String formatActiveSessionImpact(
  ({int activeLocalShells, int activeLiveShares}) counts,
) {
  final parts = <String>[
    if (counts.activeLocalShells > 0)
      '${counts.activeLocalShells} active local '
          '${counts.activeLocalShells == 1 ? 'shell' : 'shells'}',
    if (counts.activeLiveShares > 0)
      '${counts.activeLiveShares} live '
          '${counts.activeLiveShares == 1 ? 'broadcast' : 'broadcasts'}',
  ];
  return parts.isEmpty ? 'active sessions' : parts.join(' and ');
}

final class _ActiveSessionRestartConfirm extends StatelessWidget {
  final String message;
  final Color messageColor;
  final Key messageKey;
  final Key confirmKey;
  final Key cancelKey;
  final FtermOverlayPalette palette;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final bool inlineLayout;

  const _ActiveSessionRestartConfirm({
    required this.message,
    required this.messageColor,
    required this.messageKey,
    required this.confirmKey,
    required this.cancelKey,
    required this.palette,
    required this.onConfirm,
    required this.onCancel,
    required this.inlineLayout,
  });

  @override
  Widget build(BuildContext context) {
    final text = Text(
      message,
      key: messageKey,
      style: TextStyle(color: messageColor, fontSize: inlineLayout ? 10.5 : 11),
    );
    final confirmBtn = BlenderButton(
      buttonKey: confirmKey,
      label: 'Confirm Restart',
      variant: .primary,
      palette: palette,
      onPressed: onConfirm,
    );
    final cancelBtn = BlenderButton(
      buttonKey: cancelKey,
      label: 'Cancel',
      variant: .ghost,
      palette: palette,
      onPressed: onCancel,
    );
    if (inlineLayout) {
      return Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: .center,
        children: [text, confirmBtn, cancelBtn],
      );
    }
    return SettingsSpacedColumn(
      spacing: 6,
      children: [
        text,
        Wrap(alignment: .end, spacing: 8, children: [cancelBtn, confirmBtn]),
      ],
    );
  }
}

final class _ScrollbackLinesSliderRow extends StatefulWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _ScrollbackLinesSliderRow({
    required this.workspace,
    required this.palette,
  });

  @override
  State<_ScrollbackLinesSliderRow> createState() =>
      _ScrollbackLinesSliderRowState();
}

final class _ScrollbackLinesSliderRowState
    extends State<_ScrollbackLinesSliderRow> {
  static const int _sliderStep = 1000;

  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  late int _lastSyncedLines;
  late double _sliderValue;
  bool _isDragging = false;
  bool _dirty = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _lastSyncedLines = widget.workspace.effectiveScrollbackLines;
    _sliderValue = _lastSyncedLines.toDouble();
    _controller = TextEditingController(text: '$_lastSyncedLines');
    _focusNode = FocusNode()..addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(_ScrollbackLinesSliderRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isDragging) return;
    final current = widget.workspace.effectiveScrollbackLines;
    if (current != _lastSyncedLines) {
      _lastSyncedLines = current;
      _sliderValue = current.toDouble();
      if (_controller.text.trim() != '$current') {
        _controller.text = '$current';
      }
      _dirty = false;
      _validationError = null;
    }
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_handleFocusChange)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (_focusNode.hasFocus || !_dirty) return;
    final parsed = _parseValidLines(_controller.text);
    if (parsed != null) {
      _commitValue(parsed);
    }
  }

  static int? _parseValidLines(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = int.tryParse(trimmed);
    if (parsed == null ||
        parsed < FtermPreferences.minScrollbackLines ||
        parsed > FtermPreferences.maxScrollbackLines) {
      return null;
    }
    return parsed;
  }

  void _onSliderChanged(double value) {
    final rounded = value.round().clamp(
      FtermPreferences.minScrollbackLines,
      FtermPreferences.maxScrollbackLines,
    );
    setState(() {
      _isDragging = true;
      _dirty = false;
      _sliderValue = rounded.toDouble();
      _validationError = null;
      _controller.text = '$rounded';
    });
  }

  void _onSliderChangeEnd(double value) {
    final rounded = value.round().clamp(
      FtermPreferences.minScrollbackLines,
      FtermPreferences.maxScrollbackLines,
    );
    _isDragging = false;
    _commitValue(rounded);
  }

  void _onTextChanged(String raw) {
    final parsed = _parseValidLines(raw);
    final nextError = parsed == null
        ? 'Enter an integer between ${FtermPreferences.minScrollbackLines} '
              'and ${FtermPreferences.maxScrollbackLines}.'
        : null;
    setState(() {
      _dirty = true;
      _validationError = nextError;
      if (parsed != null) {
        _sliderValue = parsed.toDouble();
      }
    });
  }

  void _commitInput() {
    final parsed = _parseValidLines(_controller.text);
    if (parsed == null) {
      setState(
        () => _validationError =
            'Enter an integer between ${FtermPreferences.minScrollbackLines} '
            'and ${FtermPreferences.maxScrollbackLines}.',
      );
      return;
    }
    _commitValue(parsed);
  }

  void _commitValue(int lines) {
    setState(() {
      _dirty = false;
      _validationError = null;
      _lastSyncedLines = lines;
      _sliderValue = lines.toDouble();
      if (_controller.text.trim() != '$lines') {
        _controller.text = '$lines';
      }
    });
    widget.workspace.setScrollbackLines(lines);
  }

  @override
  Widget build(BuildContext context) {
    final min = FtermPreferences.minScrollbackLines.toDouble();
    final max = FtermPreferences.maxScrollbackLines.toDouble();
    final divisions =
        (FtermPreferences.maxScrollbackLines -
            FtermPreferences.minScrollbackLines) ~/
        _sliderStep;
    return BlenderPropertyRow(
      label: 'Scrollback Lines',
      palette: widget.palette,
      control: Row(
        children: [
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                activeTrackColor: widget.palette.accent,
                inactiveTrackColor: widget.palette.surface,
                thumbColor: widget.palette.foreground,
              ),
              child: Slider(
                key: const ValueKey('settings-scrollback-lines-slider'),
                value: _sliderValue.clamp(min, max),
                min: min,
                max: max,
                divisions: divisions,
                onChanged: _onSliderChanged,
                onChangeEnd: _onSliderChangeEnd,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 82,
            child: TextField(
              key: const ValueKey('settings-scrollback-lines-input'),
              controller: _controller,
              focusNode: _focusNode,
              keyboardType: .number,
              textAlign: .right,
              style: TextStyle(
                color: widget.palette.foreground,
                fontSize: 11.5,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              decoration: blenderInputDecoration(
                palette: widget.palette,
                hintText:
                    '${FtermPreferences.minScrollbackLines}–'
                    '${FtermPreferences.maxScrollbackLines}',
              ),
              onChanged: _onTextChanged,
              onSubmitted: (_) => _commitInput(),
            ),
          ),
        ],
      ),
      hint: _validationError == null
          ? null
          : Text(
              _validationError!,
              key: const ValueKey('settings-scrollback-lines-error'),
              style: TextStyle(color: widget.palette.danger, fontSize: 10.5),
            ),
    );
  }
}

final class _GpuDriverPreferenceRow extends StatefulWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;

  const _GpuDriverPreferenceRow({
    required this.workspace,
    required this.palette,
    required this.capabilities,
  });

  @override
  State<_GpuDriverPreferenceRow> createState() =>
      _GpuDriverPreferenceRowState();
}

final class _GpuDriverPreferenceRowState
    extends State<_GpuDriverPreferenceRow> {
  bool _awaitingRestartConfirm = false;

  void _handleRestartPressed() {
    final counts = widget.workspace.activeLocalSessionCounts;
    if (counts.activeLocalShells > 0 || counts.activeLiveShares > 0) {
      setState(() => _awaitingRestartConfirm = true);
      return;
    }
    unawaited(widget.workspace.restartApplication());
  }

  void _confirmRestart() {
    setState(() => _awaitingRestartConfirm = false);
    unawaited(widget.workspace.restartApplication());
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final palette = widget.palette;
    final current = ws.gpuDriverPreference;
    final showIntegratedCapTip =
        current == .powerSaving && ws.maxShaderFps == null;

    return SettingsSpacedColumn(
      spacing: 8,
      children: [
        _renderSettingRow(
          'system-gpu-driver',
          workspace: ws,
          palette: palette,
          capabilities: widget.capabilities,
          onBeforeWrite: () {
            if (_awaitingRestartConfirm) {
              setState(() => _awaitingRestartConfirm = false);
            }
          },
        ),
        if (ws.gpuDriverRestartRequired)
          _GpuDriverRestartControls(
            workspace: ws,
            palette: palette,
            awaitingConfirm: _awaitingRestartConfirm,
            onRestartPressed: _handleRestartPressed,
            onConfirmRestart: _confirmRestart,
            onCancelRestart: () =>
                setState(() => _awaitingRestartConfirm = false),
          ),
        if (showIntegratedCapTip)
          Wrap(
            spacing: 6,
            crossAxisAlignment: .center,
            children: [
              Text(
                'Integrated GPU tip: cap shader ticks for smooth pacing:',
                style: TextStyle(color: palette.muted, fontSize: 10.5),
              ),
              BlenderButton(
                buttonKey: const ValueKey('settings-gpu-suggest-60fps'),
                label: 'Use 60 FPS',
                variant: .ghost,
                palette: palette,
                onPressed: () => ws.setMaxShaderFps(60),
              ),
              BlenderButton(
                buttonKey: const ValueKey('settings-gpu-suggest-120fps'),
                label: 'Use 120 FPS',
                variant: .ghost,
                palette: palette,
                onPressed: () => ws.setMaxShaderFps(120),
              ),
            ],
          ),
      ],
    );
  }
}

final class _GpuDriverRestartControls extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final bool awaitingConfirm;
  final VoidCallback onRestartPressed;
  final VoidCallback onConfirmRestart;
  final VoidCallback onCancelRestart;

  const _GpuDriverRestartControls({
    required this.workspace,
    required this.palette,
    required this.awaitingConfirm,
    required this.onRestartPressed,
    required this.onConfirmRestart,
    required this.onCancelRestart,
  });

  @override
  Widget build(BuildContext context) {
    if (!awaitingConfirm) {
      return Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: .center,
        children: [
          Text(
            'Restart fterm to apply GPU adapter change.',
            key: const ValueKey('settings-gpu-driver-restart-hint'),
            style: TextStyle(color: palette.accent, fontSize: 10.5),
          ),
          BlenderButton(
            buttonKey: const ValueKey('settings-gpu-driver-restart-now'),
            onPressed: onRestartPressed,
            icon: Icons.restart_alt,
            label: 'Restart Now',
            palette: palette,
          ),
        ],
      );
    }
    final impact = formatActiveSessionImpact(
      workspace.activeLocalSessionCounts,
    );
    return _ActiveSessionRestartConfirm(
      message: 'Restart now? This closes $impact.',
      messageColor: palette.accent,
      messageKey: const ValueKey('settings-gpu-driver-restart-confirm-text'),
      confirmKey: const ValueKey('settings-gpu-driver-confirm-restart'),
      cancelKey: const ValueKey('settings-gpu-driver-cancel-restart'),
      palette: palette,
      onConfirm: onConfirmRestart,
      onCancel: onCancelRestart,
      inlineLayout: true,
    );
  }
}

/// Builds the desktop-only **Updates** section panel.
final class SettingsUpdatesSection extends StatefulWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// External URL launcher for release links.
  final UrlOpener onOpenUrl;

  /// Whether running on Web/Wasm.
  final bool isWeb;

  /// Optional platform override for hermetic testing.
  final TargetPlatform? platformOverride;

  /// Optional precomputed capability context shared from the parent overlay.
  final FtermCapabilityContext? capabilities;

  /// Panel visibility, collapse state, and search-filter configuration.
  final SettingsPanelFilter filter;

  /// Creates the desktop Updates settings section.
  const SettingsUpdatesSection({
    super.key,
    required this.workspace,
    required this.palette,
    required this.onOpenUrl,
    this.isWeb = false,
    this.platformOverride,
    this.capabilities,
    this.filter = const SettingsPanelFilter.showAll(),
  });

  @override
  State<SettingsUpdatesSection> createState() => _SettingsUpdatesSectionState();
}

final class _SettingsUpdatesSectionState extends State<SettingsUpdatesSection> {
  bool _awaitingRestartConfirm = false;

  @override
  void initState() {
    super.initState();
    unawaited(widget.workspace.updateViewModel.refreshInstalledCompanions());
  }

  void _onRestartPressed(UpdateViewModel vm) {
    final counts = widget.workspace.activeLocalSessionCounts;
    if (counts.activeLocalShells > 0 || counts.activeLiveShares > 0) {
      setState(() => _awaitingRestartConfirm = true);
      return;
    }
    unawaited(vm.restartToUpdate());
  }

  void _confirmRestart(UpdateViewModel vm) {
    setState(() => _awaitingRestartConfirm = false);
    unawaited(vm.restartToUpdate());
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.workspace.updateViewModel;
    final capabilities =
        widget.capabilities ??
        FtermCapabilityContext.fromWorkspace(
          widget.workspace,
          isWeb: widget.isWeb,
          platform: widget.platformOverride ?? Theme.of(context).platform,
        );
    return ListenableBuilder(
      listenable: vm,
      builder: (_, _) {
        final appPanel = _UpdatesApplicationPanel(
          workspace: widget.workspace,
          vm: vm,
          palette: widget.palette,
          capabilities: capabilities,
          onOpenUrl: widget.onOpenUrl,
          filter: widget.filter,
          awaitingRestartConfirm: _awaitingRestartConfirm,
          onRestartPressed: () => _onRestartPressed(vm),
          onConfirmRestart: () => _confirmRestart(vm),
          onCancelRestart: () =>
              setState(() => _awaitingRestartConfirm = false),
        );
        final showCompanions =
            widget.filter.onlyPanelId == null && vm.capability == .supported;
        if (!showCompanions) return appPanel;
        return SettingsSpacedColumn(
          spacing: 10,
          children: [
            appPanel,
            _CompanionBinariesPanel(
              vm: vm,
              palette: widget.palette,
              filter: widget.filter,
            ),
          ],
        );
      },
    );
  }
}

final class _UpdatesApplicationPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final UpdateViewModel vm;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final UrlOpener onOpenUrl;
  final SettingsPanelFilter filter;
  final bool awaitingRestartConfirm;
  final VoidCallback onRestartPressed;
  final VoidCallback onConfirmRestart;
  final VoidCallback onCancelRestart;

  const _UpdatesApplicationPanel({
    required this.workspace,
    required this.vm,
    required this.palette,
    required this.capabilities,
    required this.onOpenUrl,
    required this.filter,
    required this.awaitingRestartConfirm,
    required this.onRestartPressed,
    required this.onConfirmRestart,
    required this.onCancelRestart,
  });

  @override
  Widget build(BuildContext context) {
    final isBusy =
        vm.status == .checking ||
        vm.status == .downloading ||
        vm.status == .readyToRestart ||
        vm.installingCompanion != null;
    return BlenderSettingsPanel(
      id: 'updates-application',
      title: 'Application Updates',
      categoryBreadcrumb: filter.categoryBreadcrumb,
      expanded: filter.panelExpanded('updates-application'),
      onToggleExpanded: filter.toggleFor('updates-application'),
      palette: palette,
      trailing: Text(
        'v${vm.currentVersion}',
        key: const ValueKey('settings-update-current-version'),
        style: TextStyle(
          color: palette.foreground,
          fontSize: 11,
          fontWeight: .w600,
        ),
      ),
      child: SettingsSpacedColumn(
        key: const ValueKey('settings-updates-section'),
        spacing: 8,
        children: [
          if (filter.showItem('updates-check'))
            BlenderPropertyRow(
              label: 'Update Check',
              palette: palette,
              control: Align(
                alignment: .centerLeft,
                child: BlenderButton(
                  buttonKey: const ValueKey('settings-update-check'),
                  onPressed: isBusy
                      ? null
                      : () => unawaited(vm.checkForUpdates()),
                  icon: Icons.system_update_alt,
                  label: vm.status == .checking
                      ? 'Checking…'
                      : 'Check for Updates',
                  palette: palette,
                ),
              ),
            ),
          if (filter.showItem('updates-daily'))
            _renderSettingRow(
              'updates-daily',
              workspace: workspace,
              palette: palette,
              capabilities: capabilities,
            ),
          if (filter.showItem('updates-prereleases'))
            _renderSettingRow(
              'updates-prereleases',
              workspace: workspace,
              palette: palette,
              capabilities: capabilities,
            ),
          if (vm.statusMessage case final infoMsg?)
            Text(
              infoMsg,
              key: const ValueKey('settings-update-status-message'),
              style: TextStyle(color: palette.muted, fontSize: 11),
            ),
          if (vm.errorMessage case final errMsg?)
            Text(
              errMsg,
              key: const ValueKey('settings-update-error-message'),
              style: TextStyle(color: palette.danger, fontSize: 11),
            ),
          if (vm.availableUpdate case final update?)
            _UpdateReleaseCard(
              workspace: workspace,
              vm: vm,
              update: update,
              palette: palette,
              onOpenUrl: onOpenUrl,
              awaitingRestartConfirm: awaitingRestartConfirm,
              onRestartPressed: onRestartPressed,
              onConfirmRestart: onConfirmRestart,
              onCancelRestart: onCancelRestart,
            ),
        ],
      ),
    );
  }
}

final class _UpdateReleaseCard extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final UpdateViewModel vm;
  final AvailableUpdate update;
  final FtermOverlayPalette palette;
  final UrlOpener onOpenUrl;
  final bool awaitingRestartConfirm;
  final VoidCallback onRestartPressed;
  final VoidCallback onConfirmRestart;
  final VoidCallback onCancelRestart;

  const _UpdateReleaseCard({
    required this.workspace,
    required this.vm,
    required this.update,
    required this.palette,
    required this.onOpenUrl,
    required this.awaitingRestartConfirm,
    required this.onRestartPressed,
    required this.onConfirmRestart,
    required this.onCancelRestart,
  });

  static String _summarizeNotes(String raw) {
    final lines = [
      for (final line in raw.split('\n'))
        if (line.trim() case final t when t.isNotEmpty && !t.startsWith('#')) t,
    ];
    if (lines.isEmpty) return '';
    return lines.take(2).join('\n');
  }

  static String _formatMegabytes(int bytes) =>
      (bytes / (1024 * 1024)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final summary = _summarizeNotes(update.notes);
    final progress = vm.downloadProgress;
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: .circular(6),
        side: BorderSide(color: palette.border),
      ),
      child: Padding(
        padding: const .all(10),
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    update.isPrerelease
                        ? 'fterm v${update.version} (pre-release)'
                        : 'fterm v${update.version} available',
                    style: TextStyle(
                      color: palette.foreground,
                      fontWeight: .w600,
                      fontSize: 12,
                    ),
                  ),
                ),
                BlenderButton(
                  buttonKey: const ValueKey('settings-update-release-link'),
                  label: 'Release Notes',
                  variant: .ghost,
                  palette: palette,
                  onPressed: () => onOpenUrl(update.htmlUrl),
                ),
              ],
            ),
            if (summary.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                summary,
                maxLines: 3,
                overflow: .ellipsis,
                style: TextStyle(color: palette.muted, fontSize: 11),
              ),
            ],
            if (update.unavailableAssetReason case final reason?) ...[
              const SizedBox(height: 4),
              Text(
                reason,
                style: TextStyle(color: palette.muted, fontSize: 11),
              ),
            ],
            if (vm.capability == .supported &&
                update.asset != null &&
                vm.availableCompanionUpgrades.isNotEmpty &&
                vm.status != .downloading &&
                vm.status != .readyToRestart) ...[
              const SizedBox(height: 8),
              _CompanionUpgradeCheckboxes(
                vm: vm,
                update: update,
                palette: palette,
              ),
            ],
            const SizedBox(height: 8),
            if (vm.status == .downloading) ...[
              LinearProgressIndicator(
                key: const ValueKey('settings-update-progress'),
                value: (progress != null && progress.totalBytes > 0)
                    ? progress.fraction
                    : null,
              ),
              if (progress != null && progress.totalBytes > 0) ...[
                const SizedBox(height: 4),
                Text(
                  '${_formatMegabytes(progress.receivedBytes)} / '
                  '${_formatMegabytes(progress.totalBytes)} MB',
                  style: TextStyle(color: palette.muted, fontSize: 10),
                ),
              ],
            ] else if (vm.status == .readyToRestart)
              _UpdateReadyControls(
                workspace: workspace,
                vm: vm,
                palette: palette,
                awaitingRestartConfirm: awaitingRestartConfirm,
                onRestartPressed: onRestartPressed,
                onConfirmRestart: onConfirmRestart,
                onCancelRestart: onCancelRestart,
              )
            else
              _UpdateActionButtons(
                vm: vm,
                update: update,
                palette: palette,
                onOpenUrl: onOpenUrl,
              ),
          ],
        ),
      ),
    );
  }
}

final class _UpdateReadyControls extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final UpdateViewModel vm;
  final FtermOverlayPalette palette;
  final bool awaitingRestartConfirm;
  final VoidCallback onRestartPressed;
  final VoidCallback onConfirmRestart;
  final VoidCallback onCancelRestart;

  const _UpdateReadyControls({
    required this.workspace,
    required this.vm,
    required this.palette,
    required this.awaitingRestartConfirm,
    required this.onRestartPressed,
    required this.onConfirmRestart,
    required this.onCancelRestart,
  });

  @override
  Widget build(BuildContext context) {
    final impact = formatActiveSessionImpact(
      workspace.activeLocalSessionCounts,
    );
    final stagedCompanions = vm.stagedUpdate?.stagedCompanions ?? const [];
    return SettingsSpacedColumn(
      spacing: 8,
      children: [
        if (stagedCompanions.isNotEmpty)
          Text(
            'Staged with fterm: '
            '${[for (final c in stagedCompanions) c.binary.displayName].join(', ')}',
            key: const ValueKey('settings-update-staged-companions'),
            style: TextStyle(color: palette.muted, fontSize: 11),
          ),
        BlenderCheckboxRow(
          label: 'Apply on Quit',
          caption: 'Install staged update when fterm closes',
          value: vm.applyOnQuit,
          controlKey: const ValueKey('settings-update-apply-on-quit'),
          palette: palette,
          onChanged: vm.setApplyOnQuit,
        ),
        if (awaitingRestartConfirm)
          _ActiveSessionRestartConfirm(
            message: 'Restarting closes $impact.',
            messageColor: palette.danger,
            messageKey: const ValueKey('settings-update-restart-warning'),
            confirmKey: const ValueKey('settings-update-confirm-restart'),
            cancelKey: const ValueKey('settings-update-cancel-restart'),
            palette: palette,
            onConfirm: onConfirmRestart,
            onCancel: onCancelRestart,
            inlineLayout: false,
          )
        else
          Align(
            alignment: .centerRight,
            child: BlenderButton(
              buttonKey: const ValueKey('settings-update-restart'),
              label: 'Restart to Update',
              variant: .primary,
              palette: palette,
              onPressed: onRestartPressed,
            ),
          ),
      ],
    );
  }
}

final class _UpdateActionButtons extends StatelessWidget {
  final UpdateViewModel vm;
  final AvailableUpdate update;
  final FtermOverlayPalette palette;
  final UrlOpener onOpenUrl;

  const _UpdateActionButtons({
    required this.vm,
    required this.update,
    required this.palette,
    required this.onOpenUrl,
  });

  @override
  Widget build(BuildContext context) {
    final canDownload = vm.capability == .supported && update.asset != null;
    final showFinderReveal =
        vm.capability == .macosAppManagementDenied && vm.stagedUpdate != null;
    return Wrap(
      alignment: .end,
      spacing: 8,
      runSpacing: 6,
      children: [
        BlenderButton(
          buttonKey: const ValueKey('settings-update-skip'),
          label: 'Skip Version',
          variant: .ghost,
          palette: palette,
          onPressed: vm.skipAvailableVersion,
        ),
        if (showFinderReveal)
          BlenderButton(
            buttonKey: const ValueKey('settings-update-reveal-finder'),
            label: 'Reveal Staged App in Finder',
            variant: .primary,
            palette: palette,
            onPressed: () => unawaited(vm.revealStagedInFinder()),
          ),
        if (canDownload)
          BlenderButton(
            buttonKey: const ValueKey('settings-update-download'),
            label: vm.status == .error ? 'Retry Download' : 'Download Update',
            variant: .primary,
            palette: palette,
            onPressed: vm.installingCompanion != null
                ? null
                : () => unawaited(vm.downloadAvailableUpdate()),
          )
        else
          BlenderButton(
            buttonKey: const ValueKey('settings-update-open-release'),
            label: 'Open GitHub Release',
            palette: palette,
            onPressed: () => onOpenUrl(update.htmlUrl),
          ),
      ],
    );
  }
}

final class _CompanionUpgradeCheckboxes extends StatelessWidget {
  final UpdateViewModel vm;
  final AvailableUpdate update;
  final FtermOverlayPalette palette;

  const _CompanionUpgradeCheckboxes({
    required this.vm,
    required this.update,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return SettingsSpacedColumn(
      spacing: 6,
      children: [
        for (final binary in vm.availableCompanionUpgrades)
          BlenderCheckboxRow(
            label: 'Upgrade ${binary.displayName}',
            caption: _captionFor(binary),
            value: vm.isCompanionSelected(binary),
            controlKey: ValueKey('settings-update-companion-${binary.id}'),
            palette: palette,
            onChanged: (selected) => vm.setCompanionSelected(binary, selected),
          ),
      ],
    );
  }

  String _captionFor(CompanionBinary binary) {
    final size = update.companionAssets[binary]?.size;
    if (size == null) return 'Detected in bin/';
    final mb = (size / (1024 * 1024)).toStringAsFixed(1);
    return 'Detected in bin/ ($mb MB)';
  }
}

final class _CompanionBinariesPanel extends StatelessWidget {
  final UpdateViewModel vm;
  final FtermOverlayPalette palette;
  final SettingsPanelFilter filter;

  const _CompanionBinariesPanel({
    required this.vm,
    required this.palette,
    required this.filter,
  });

  @override
  Widget build(BuildContext context) {
    return BlenderSettingsPanel(
      id: 'updates-companions',
      title: 'Companion Binaries',
      categoryBreadcrumb: filter.categoryBreadcrumb,
      expanded: filter.panelExpanded('updates-companions'),
      onToggleExpanded: filter.toggleFor('updates-companions'),
      palette: palette,
      child: SettingsSpacedColumn(
        key: const ValueKey('settings-companions-section'),
        spacing: 8,
        children: [
          for (final binary in CompanionBinary.values)
            _CompanionBinaryRow(vm: vm, binary: binary, palette: palette),
        ],
      ),
    );
  }
}

final class _CompanionBinaryRow extends StatelessWidget {
  final UpdateViewModel vm;
  final CompanionBinary binary;
  final FtermOverlayPalette palette;

  const _CompanionBinaryRow({
    required this.vm,
    required this.binary,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final installed = vm.installedCompanions.contains(binary);
    final isInstallingThis = vm.installingCompanion == binary;
    final isBusy =
        vm.status == .checking ||
        vm.status == .downloading ||
        vm.status == .readyToRestart ||
        vm.installingCompanion != null;
    final errorMsg = vm.companionError(binary);
    final buttonLabel = switch ((isInstallingThis, errorMsg != null)) {
      (true, _) => 'Downloading…',
      (false, true) => 'Retry Download',
      (false, false) => 'Download',
    };

    return BlenderPropertyRow(
      label: binary.displayName,
      palette: palette,
      crossAxisAlignment: .start,
      control: Align(
        alignment: .centerLeft,
        child: installed
            ? _CompanionInstalledBadge(binary: binary, palette: palette)
            : BlenderButton(
                buttonKey: ValueKey('settings-companion-install-${binary.id}'),
                onPressed: isBusy
                    ? null
                    : () => unawaited(vm.installCompanion(binary)),
                icon: Icons.download_outlined,
                label: buttonLabel,
                palette: palette,
              ),
      ),
      hint: SettingsSpacedColumn(
        spacing: 4,
        children: [
          Text(
            installed
                ? binary.description
                : '${binary.description} · Downloads from fterm-v${vm.currentVersion}',
            style: TextStyle(color: palette.muted, fontSize: 10.5),
          ),
          if (isInstallingThis)
            _CompanionDownloadProgress(
              binary: binary,
              progress: vm.companionProgress,
              palette: palette,
            ),
          if (errorMsg != null)
            Text(
              errorMsg,
              key: ValueKey('settings-companion-error-${binary.id}'),
              style: TextStyle(color: palette.danger, fontSize: 11),
            ),
        ],
      ),
    );
  }
}

final class _CompanionInstalledBadge extends StatelessWidget {
  final CompanionBinary binary;
  final FtermOverlayPalette palette;

  const _CompanionInstalledBadge({required this.binary, required this.palette});

  @override
  Widget build(BuildContext context) {
    return Row(
      key: ValueKey('settings-companion-installed-${binary.id}'),
      mainAxisSize: .min,
      children: [
        Icon(Icons.check_circle_outline, size: 14, color: palette.accent),
        const SizedBox(width: 6),
        Text(
          'Installed (bin/${binary.id})',
          style: TextStyle(color: palette.muted, fontSize: 11),
        ),
      ],
    );
  }
}

final class _CompanionDownloadProgress extends StatelessWidget {
  final CompanionBinary binary;
  final DownloadProgress? progress;
  final FtermOverlayPalette palette;

  const _CompanionDownloadProgress({
    required this.binary,
    required this.progress,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final active = progress;
    final hasTotal = active != null && active.totalBytes > 0;
    return SettingsSpacedColumn(
      spacing: 4,
      children: [
        LinearProgressIndicator(
          key: ValueKey('settings-companion-progress-${binary.id}'),
          value: hasTotal ? active.fraction : null,
        ),
        if (hasTotal)
          Text(
            '${(active.receivedBytes / (1024 * 1024)).toStringAsFixed(1)} / '
            '${(active.totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB',
            style: TextStyle(color: palette.muted, fontSize: 10),
          ),
      ],
    );
  }
}
