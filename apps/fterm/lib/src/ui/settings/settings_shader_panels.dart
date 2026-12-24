import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:termui_flutter/termui_flutter.dart'
    show
        ShaderBackendKind,
        ShaderCompileException,
        ShaderDiagnostic,
        ShaderDiagnosticSeverity,
        ShaderFrameBudget,
        ShaderPassSpec,
        ShaderStageHint,
        ShadertoyGlslShim,
        TerminalShaderPreset,
        TerminalShaderStage;

import '../../commands/fterm_capability_context.dart';
import '../../commands/settings_descriptors.dart';
import '../../workspace/fterm_workspace_controller.dart';
import '../fterm_overlays.dart';
import 'settings_descriptor_renderer.dart';
import 'settings_primitives.dart';
import 'settings_tab_shaders_panel.dart';

Widget _renderShaderSetting(
  String id, {
  required FtermWorkspaceController workspace,
  required FtermOverlayPalette palette,
  required FtermCapabilityContext capabilities,
}) {
  final descriptor = settingDescriptorById(id);
  if (descriptor == null) return const SizedBox.shrink();
  return buildSettingDescriptorWidget(
    descriptor,
    workspace: workspace,
    palette: palette,
    capabilities: capabilities,
  );
}

/// Renders all collapsible panels for the **Shaders** sidebar section, or a
/// single filtered panel when [SettingsPanelFilter.onlyPanelId] is supplied by
/// unified search.
final class SettingsShadersSection extends StatefulWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether the host is running on Web/Wasm.
  final bool isWeb;

  /// Optional platform override for hermetic testing.
  final TargetPlatform? platformOverride;

  /// Optional precomputed capability context shared from the parent overlay.
  final FtermCapabilityContext? capabilities;

  /// Panel visibility, collapse state, and search-filter configuration.
  final SettingsPanelFilter filter;

  /// Creates the Shaders settings section or single search-filtered panel.
  const SettingsShadersSection({
    super.key,
    required this.workspace,
    required this.palette,
    required this.isWeb,
    this.platformOverride,
    this.capabilities,
    this.filter = const SettingsPanelFilter.showAll(),
  });

  @override
  State<SettingsShadersSection> createState() => _SettingsShadersSectionState();
}

final class _SettingsShadersSectionState extends State<SettingsShadersSection> {
  static const List<TerminalShaderPreset> _bgPresets = <TerminalShaderPreset>[
    .wallpaperWave,
  ];
  static const List<TerminalShaderPreset> _fgPresets = <TerminalShaderPreset>[
    .cursorGlow,
    .scanlineOverlay,
    .crtLottes,
    .phosphorGlow,
    .retroPhosphor,
  ];

  late final TextEditingController _customPathCtrl;
  late final TextEditingController _webNameCtrl;
  late final TextEditingController _webSourceCtrl;
  bool _showCustomPathForm = false;
  bool _showWebGlslForm = false;
  TerminalShaderStage _webUploadStage = .foreground;
  bool _webUploadStageLocked = false;
  ShaderStageHint? _webDetectedStageHint;

  @override
  void initState() {
    super.initState();
    _customPathCtrl = TextEditingController();
    _webNameCtrl = TextEditingController(text: 'custom.glsl');
    _webSourceCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _customPathCtrl.dispose();
    _webNameCtrl.dispose();
    _webSourceCtrl.dispose();
    super.dispose();
  }

  void _addCustomShaderPath(TerminalShaderStage stage) {
    final trimmed = _customPathCtrl.text.trim();
    if (trimmed.isEmpty) return;
    _customPathCtrl.clear();
    if (stage == .background) {
      final next = <String>[
        ...widget.workspace.backgroundShaderChain,
        if (!widget.workspace.backgroundShaderChain.contains(trimmed)) trimmed,
      ];
      unawaited(widget.workspace.setBackgroundShaderChain(next));
      return;
    }
    final next = <String>[
      ...widget.workspace.foregroundShaderChain,
      if (!widget.workspace.foregroundShaderChain.contains(trimmed)) trimmed,
    ];
    unawaited(widget.workspace.setForegroundShaderChain(next));
  }

  void _onWebGlslSourceChanged(String source) {
    ShaderStageHint? detected;
    try {
      detected = ShadertoyGlslShim.analyze(source).stageHint;
    } on Object {
      detected = null;
    }
    setState(() {
      _webDetectedStageHint = detected;
      if (!_webUploadStageLocked && detected != null) {
        _webUploadStage = detected == .background ? .background : .foreground;
      }
    });
  }

  void _selectWebUploadStage(TerminalShaderStage stage) {
    setState(() {
      _webUploadStage = stage;
      _webUploadStageLocked = true;
    });
  }

  void _submitWebGlsl() {
    final name = _webNameCtrl.text.trim();
    final source = _webSourceCtrl.text;
    if (name.isEmpty || source.trim().isEmpty) return;
    unawaited(
      widget.workspace.uploadCustomShader(name, source, stage: _webUploadStage),
    );
    setState(() {
      _showWebGlslForm = false;
      _webUploadStageLocked = false;
      _webDetectedStageHint = null;
    });
  }

  ShaderPassSpec? _primaryActivePass() {
    final cfg = widget.workspace.activeShaderConfig;
    if (cfg.foregroundPasses.isNotEmpty) return cfg.foregroundPasses.first;
    if (cfg.backgroundPasses.isNotEmpty) return cfg.backgroundPasses.first;
    return null;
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
      key: filter.onlyPanelId == null
          ? const ValueKey('settings-shaders-section')
          : null,
      children: [
        if (filter.showPanel('shaders-pipeline'))
          _ShadersPipelinePanel(
            workspace: ws,
            palette: palette,
            capabilities: capabilities,
            filter: filter,
            showWebGlslForm: _showWebGlslForm,
            webNameCtrl: _webNameCtrl,
            webSourceCtrl: _webSourceCtrl,
            webUploadStage: _webUploadStage,
            webDetectedStageHint: _webDetectedStageHint,
            onToggleWebUpload: () =>
                setState(() => _showWebGlslForm = !_showWebGlslForm),
            onWebSourceChanged: _onWebGlslSourceChanged,
            onWebStageSelected: _selectWebUploadStage,
            onWebSubmit: _submitWebGlsl,
          ),
        if (filter.showPanel('shaders-background'))
          _ShadersChainPanel(
            id: 'shaders-background',
            title: 'Background Shaders',
            keyPrefix: 'settings-bg-shader',
            stage: .background,
            presets: _bgPresets,
            activeChain: ws.backgroundShaderChain,
            showLegend: true,
            workspace: ws,
            palette: palette,
            filter: filter,
            onToggle: (entry) => unawaited(ws.toggleBackgroundShader(entry)),
            onMove: (from, to) => unawaited(ws.moveBackgroundShader(from, to)),
          ),
        if (filter.showPanel('shaders-foreground'))
          _ShadersChainPanel(
            id: 'shaders-foreground',
            title: 'Foreground Shaders',
            keyPrefix: 'settings-fg-shader',
            stage: .foreground,
            presets: _fgPresets,
            activeChain: ws.foregroundShaderChain,
            showLegend: false,
            workspace: ws,
            palette: palette,
            filter: filter,
            onToggle: (entry) => unawaited(ws.toggleForegroundShader(entry)),
            onMove: (from, to) => unawaited(ws.moveForegroundShader(from, to)),
          ),
        if (filter.showPanel('shaders-custom-params'))
          _ShadersCustomParamsPanel(
            workspace: ws,
            palette: palette,
            isWeb: capabilities.isWeb,
            filter: filter,
            primaryPass: _primaryActivePass(),
            customPathCtrl: _customPathCtrl,
            showCustomPathForm: _showCustomPathForm,
            onToggleCustomPathForm: () =>
                setState(() => _showCustomPathForm = !_showCustomPathForm),
            onAddBackground: () => _addCustomShaderPath(.background),
            onAddForeground: () => _addCustomShaderPath(.foreground),
          ),
        if (filter.showPanel('shaders-playback'))
          _ShadersPlaybackPanel(
            workspace: ws,
            palette: palette,
            capabilities: capabilities,
            filter: filter,
          ),
        if (filter.showPanel('shaders-tab-rules'))
          SettingsTabShadersPanel(
            workspace: ws,
            palette: palette,
            capabilities: capabilities,
            filter: filter,
          ),
        if (filter.showPanel('shaders-cli'))
          _ShadersCliPanel(
            workspace: ws,
            palette: palette,
            capabilities: capabilities,
            filter: filter,
          ),
      ],
    );
  }
}

final class _ShadersPipelinePanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;
  final bool showWebGlslForm;
  final TextEditingController webNameCtrl;
  final TextEditingController webSourceCtrl;
  final TerminalShaderStage webUploadStage;
  final ShaderStageHint? webDetectedStageHint;
  final VoidCallback onToggleWebUpload;
  final ValueChanged<String> onWebSourceChanged;
  final ValueChanged<TerminalShaderStage> onWebStageSelected;
  final VoidCallback onWebSubmit;

  const _ShadersPipelinePanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
    required this.showWebGlslForm,
    required this.webNameCtrl,
    required this.webSourceCtrl,
    required this.webUploadStage,
    required this.webDetectedStageHint,
    required this.onToggleWebUpload,
    required this.onWebSourceChanged,
    required this.onWebStageSelected,
    required this.onWebSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final activeKind = workspace.shaderController.backendKind;
    final hasError =
        workspace.lastShaderCompileError != null ||
        workspace.lastShaderAssetError != null;
    final isWeb = capabilities.isWeb;

    return BlenderSettingsPanel(
      id: 'shaders-pipeline',
      title: 'Pipeline & Actions',
      categoryBreadcrumb: filter.categoryBreadcrumb,
      expanded: filter.panelExpanded('shaders-pipeline'),
      onToggleExpanded: filter.toggleFor('shaders-pipeline'),
      palette: palette,
      trailing: _ShaderBackendBadge(activeKind: activeKind, palette: palette),
      child: SettingsSpacedColumn(
        spacing: 8,
        children: [
          if (filter.showItem('shaders-backend'))
            _renderShaderSetting(
              'shaders-backend',
              workspace: workspace,
              palette: palette,
              capabilities: capabilities,
            ),
          if (hasError)
            _ShaderCompileErrorBanner(
              compileError: workspace.lastShaderCompileError,
              assetError: workspace.lastShaderAssetError,
              palette: palette,
            ),
          if (filter.showItem('shaders-actions'))
            _ShaderActionsRow(
              workspace: workspace,
              palette: palette,
              isWeb: isWeb,
              onToggleWebUpload: onToggleWebUpload,
            ),
          if (isWeb && showWebGlslForm)
            _WebGlslUploadForm(
              nameController: webNameCtrl,
              sourceController: webSourceCtrl,
              stage: webUploadStage,
              detectedStageHint: webDetectedStageHint,
              palette: palette,
              onSourceChanged: onWebSourceChanged,
              onStageSelected: onWebStageSelected,
              onSubmit: onWebSubmit,
            ),
        ],
      ),
    );
  }
}

final class _ShadersChainPanel extends StatelessWidget {
  final String id;
  final String title;
  final String keyPrefix;
  final TerminalShaderStage stage;
  final List<TerminalShaderPreset> presets;
  final List<String> activeChain;
  final bool showLegend;
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final SettingsPanelFilter filter;
  final void Function(String entry) onToggle;
  final void Function(int fromIndex, int toIndex) onMove;

  const _ShadersChainPanel({
    required this.id,
    required this.title,
    required this.keyPrefix,
    required this.stage,
    required this.presets,
    required this.activeChain,
    required this.showLegend,
    required this.workspace,
    required this.palette,
    required this.filter,
    required this.onToggle,
    required this.onMove,
  });

  @override
  Widget build(BuildContext context) {
    final selector = _ShaderChainSelector(
      keyPrefix: keyPrefix,
      stage: stage,
      presets: presets,
      activeChain: activeChain,
      availableCustomShaders: workspace.availableCustomShaders,
      samplesChannel0For: (entry) =>
          workspace.shaderSamplesChannel0(entry, stage),
      stageHintFor: (entry) => workspace.shaderStageHint(entry, stage),
      warningMessage: workspace.shaderChainWarningFor(stage),
      palette: palette,
      onToggle: onToggle,
      onMove: onMove,
      onEditCustom: (entry) =>
          unawaited(workspace.openShaderEditorTab(pathOrKey: entry)),
      onClonePreset: (preset) =>
          unawaited(workspace.openShaderEditorTab(clonePreset: preset)),
    );
    return BlenderSettingsPanel(
      id: id,
      title: title,
      categoryBreadcrumb: filter.categoryBreadcrumb,
      expanded: filter.panelExpanded(id),
      onToggleExpanded: filter.toggleFor(id),
      palette: palette,
      trailing: activeChain.length > 1
          ? Text(
              '${activeChain.length} active • top → bottom',
              style: TextStyle(color: palette.muted, fontSize: 10),
            )
          : null,
      child: showLegend
          ? SettingsSpacedColumn(
              spacing: 8,
              children: [
                _ShaderRoleLegend(palette: palette),
                selector,
              ],
            )
          : selector,
    );
  }
}

final class _ShadersCustomParamsPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final bool isWeb;
  final SettingsPanelFilter filter;
  final ShaderPassSpec? primaryPass;
  final TextEditingController customPathCtrl;
  final bool showCustomPathForm;
  final VoidCallback onToggleCustomPathForm;
  final VoidCallback onAddBackground;
  final VoidCallback onAddForeground;

  const _ShadersCustomParamsPanel({
    required this.workspace,
    required this.palette,
    required this.isWeb,
    required this.filter,
    required this.primaryPass,
    required this.customPathCtrl,
    required this.showCustomPathForm,
    required this.onToggleCustomPathForm,
    required this.onAddBackground,
    required this.onAddForeground,
  });

  @override
  Widget build(BuildContext context) {
    final showCustom = !isWeb && filter.showItem('shaders-custom-path');
    final showBudgets = filter.showItem('shaders-frame-budget');
    final showParams = filter.showItem('shaders-params');
    final customBudgets = showBudgets
        ? _activeCustomShaderBudgets(workspace)
        : const <({String entry, ShaderFrameBudget? directive})>[];
    return BlenderSettingsPanel(
      id: 'shaders-custom-params',
      title: 'Custom Shaders & Parameters',
      categoryBreadcrumb: filter.categoryBreadcrumb,
      expanded: filter.panelExpanded('shaders-custom-params'),
      onToggleExpanded: filter.toggleFor('shaders-custom-params'),
      palette: palette,
      child: SettingsSpacedColumn(
        children: [
          if (showCustom)
            _CustomShaderAddRow(
              controller: customPathCtrl,
              palette: palette,
              isExpanded: showCustomPathForm,
              onToggleExpanded: onToggleCustomPathForm,
              onAddBackground: onAddBackground,
              onAddForeground: onAddForeground,
            ),
          if (customBudgets.isNotEmpty)
            _CustomShaderFrameBudgetsSection(
              workspace: workspace,
              entries: customBudgets,
              palette: palette,
            )
          else if (showBudgets && !showCustom && !showParams)
            Text(
              'Enable a custom .glsl shader to configure per-shader watchdog '
              'frame budgets.',
              style: TextStyle(color: palette.muted, fontSize: 11),
            ),
          if (showParams && primaryPass != null)
            _ShaderParamSliders(
              workspace: workspace,
              pass: primaryPass!,
              palette: palette,
            )
          else if (showParams && !showCustom && customBudgets.isEmpty)
            Text(
              'Enable a background or foreground shader to adjust parameters.',
              style: TextStyle(color: palette.muted, fontSize: 11),
            ),
        ],
      ),
    );
  }
}

final class _ShadersPlaybackPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;

  const _ShadersPlaybackPanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
  });

  @override
  Widget build(BuildContext context) => BlenderSettingsPanel(
    id: 'shaders-playback',
    title: 'Playback & Frame Pacing',
    categoryBreadcrumb: filter.categoryBreadcrumb,
    expanded: filter.panelExpanded('shaders-playback'),
    onToggleExpanded: filter.toggleFor('shaders-playback'),
    palette: palette,
    child: SettingsSpacedColumn(
      children: [
        if (filter.showItem('shaders-animation-mode'))
          _renderShaderSetting(
            'shaders-animation-mode',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
        if (filter.showItem('shaders-max-fps'))
          _renderShaderSetting(
            'shaders-max-fps',
            workspace: workspace,
            palette: palette,
            capabilities: capabilities,
          ),
      ],
    ),
  );
}

final class _ShadersCliPanel extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;

  const _ShadersCliPanel({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
  });

  @override
  Widget build(BuildContext context) => BlenderSettingsPanel(
    id: 'shaders-cli',
    title: 'CLI Shaders & Transforms (ESC _ S)',
    categoryBreadcrumb: filter.categoryBreadcrumb,
    expanded: filter.panelExpanded('shaders-cli'),
    onToggleExpanded: filter.toggleFor('shaders-cli'),
    palette: palette,
    child: _CliShaderPolicyBody(
      workspace: workspace,
      palette: palette,
      capabilities: capabilities,
      filter: filter,
    ),
  );
}

final class _ShaderBackendBadge extends StatelessWidget {
  final ShaderBackendKind activeKind;
  final FtermOverlayPalette palette;

  const _ShaderBackendBadge({required this.activeKind, required this.palette});

  @override
  Widget build(BuildContext context) {
    final disabled = activeKind == .disabled;
    return Container(
      key: const ValueKey('settings-shader-backend-badge'),
      padding: const .symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: .circular(4),
        border: .all(color: disabled ? palette.border : palette.accent),
      ),
      child: Text(
        activeKind.name,
        style: TextStyle(
          color: disabled ? palette.muted : palette.accent,
          fontSize: 10,
          fontWeight: .w600,
        ),
      ),
    );
  }
}

final class _ShaderCompileErrorBanner extends StatelessWidget {
  final ShaderCompileException? compileError;
  final String? assetError;
  final FtermOverlayPalette palette;

  const _ShaderCompileErrorBanner({
    required this.compileError,
    required this.assetError,
    required this.palette,
  });

  String _formatSingleCompileError(ShaderCompileException err) {
    final loc = err.lineNumber == null ? '' : ' (line ${err.lineNumber})';
    return '${err.shaderId}$loc: ${err.message}';
  }

  Color _colorForSeverity(ShaderDiagnosticSeverity severity) =>
      switch (severity) {
        .error => palette.danger,
        .warning => palette.warning,
        .info => palette.accent,
      };

  static String _formatDiagnosticLine(ShaderDiagnostic diag) {
    final line = diag.line;
    final col = diag.column;
    final loc = line == null
        ? ''
        : (col == null ? 'L$line: ' : 'L$line:$col: ');
    final hint = diag.hint;
    final suffix = (hint != null && hint.isNotEmpty) ? ' ($hint)' : '';
    return '$loc${diag.message}$suffix';
  }

  @override
  Widget build(BuildContext context) {
    final err = compileError;
    final diags = err?.diagnostics ?? const <ShaderDiagnostic>[];
    final asset = assetError;
    return Container(
      key: const ValueKey('settings-shader-compile-error'),
      padding: const .all(8),
      decoration: BoxDecoration(
        color: palette.danger.withValues(alpha: 0.12),
        borderRadius: .circular(6),
        border: .all(color: palette.danger),
      ),
      child: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .stretch,
        children: [
          if (err != null && diags.isNotEmpty) ...[
            Text(
              '${err.shaderId} (${diags.length} '
              '${diags.length == 1 ? 'diagnostic' : 'diagnostics'})',
              style: TextStyle(
                color: palette.danger,
                fontSize: 11,
                fontWeight: .w600,
              ),
            ),
            const SizedBox(height: 4),
            for (var i = 0; i < diags.length; i++)
              Padding(
                key: ValueKey('settings-shader-diagnostic-$i'),
                padding: const .only(top: 2),
                child: Text(
                  _formatDiagnosticLine(diags[i]),
                  style: TextStyle(
                    color: _colorForSeverity(diags[i].severity),
                    fontSize: 11,
                  ),
                ),
              ),
          ] else if (err != null)
            Text(
              _formatSingleCompileError(err),
              style: TextStyle(color: palette.danger, fontSize: 11),
            ),
          if (asset != null && asset.isNotEmpty) ...[
            if (err != null) const SizedBox(height: 4),
            Text(asset, style: TextStyle(color: palette.danger, fontSize: 11)),
          ],
        ],
      ),
    );
  }
}

final class _ShaderRoleLegend extends StatelessWidget {
  final FtermOverlayPalette palette;

  const _ShaderRoleLegend({required this.palette});

  @override
  Widget build(BuildContext context) => Wrap(
    key: const ValueKey('settings-shader-role-legend'),
    spacing: 12,
    runSpacing: 4,
    crossAxisAlignment: .center,
    children: [
      Row(
        mainAxisSize: .min,
        children: [
          Icon(Icons.bolt, size: 12, color: palette.warning),
          const SizedBox(width: 3),
          Text(
            'base (starts chain)',
            style: TextStyle(color: palette.muted, fontSize: 10),
          ),
        ],
      ),
      Row(
        mainAxisSize: .min,
        children: [
          Icon(Icons.input, size: 12, color: palette.accent),
          const SizedBox(width: 3),
          Text(
            'chains (reads iChannel0)',
            style: TextStyle(color: palette.muted, fontSize: 10),
          ),
        ],
      ),
    ],
  );
}

final class _ShaderRoleBadge extends StatelessWidget {
  final bool samplesChannel0;
  final FtermOverlayPalette palette;

  const _ShaderRoleBadge({
    super.key,
    required this.samplesChannel0,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final color = samplesChannel0 ? palette.accent : palette.warning;
    final icon = samplesChannel0 ? Icons.input : Icons.bolt;
    final text = samplesChannel0 ? 'chains' : 'base';
    final tooltip = samplesChannel0
        ? 'Chains from previous pass (reads iChannel0)'
        : 'Base shader (starts chain — ignores iChannel0)';
    return Tooltip(
      message: tooltip,
      child: Container(
        padding: const .symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: .circular(4),
          border: .all(color: color.withValues(alpha: 0.5)),
        ),
        child: Row(
          mainAxisSize: .min,
          children: [
            Icon(icon, size: 10, color: color),
            const SizedBox(width: 3),
            Text(
              text,
              style: TextStyle(color: color, fontSize: 9, fontWeight: .w600),
            ),
          ],
        ),
      ),
    );
  }
}

final class _ShaderChainSelector extends StatelessWidget {
  final String keyPrefix;
  final TerminalShaderStage stage;
  final List<TerminalShaderPreset> presets;
  final List<String> activeChain;
  final List<String> availableCustomShaders;
  final bool? Function(String entry) samplesChannel0For;
  final ShaderStageHint? Function(String entry) stageHintFor;
  final String? warningMessage;
  final FtermOverlayPalette palette;
  final void Function(String entry) onToggle;
  final void Function(int fromIndex, int toIndex) onMove;
  final void Function(String entry) onEditCustom;
  final void Function(TerminalShaderPreset preset) onClonePreset;

  const _ShaderChainSelector({
    required this.keyPrefix,
    required this.stage,
    required this.presets,
    required this.activeChain,
    required this.availableCustomShaders,
    required this.samplesChannel0For,
    required this.stageHintFor,
    required this.warningMessage,
    required this.palette,
    required this.onToggle,
    required this.onMove,
    required this.onEditCustom,
    required this.onClonePreset,
  });

  bool _isRecommendedForStage(ShaderStageHint? hint) => switch (hint) {
    null || .any => true,
    .background => stage == .background,
    .foreground => stage == .foreground,
  };

  List<(String id, String label, bool isCustom)> _collectOptions() {
    final seen = <String>{};
    final seenCustomBasenames = <String>{};
    final options = <(String, String, bool)>[
      for (final preset in presets)
        if (seen.add(preset.wireName))
          (preset.wireName, preset.wireName, false),
    ];
    final customMatching = <(String, String, bool)>[];
    final customOther = <(String, String, bool)>[];
    void addCustom(String id, {bool recordBasename = false}) {
      if (!seen.add(id)) return;
      final base = _basename(id);
      if (recordBasename) {
        seenCustomBasenames.add(base);
      } else if (_isBareFilename(id) && seenCustomBasenames.contains(id)) {
        return;
      }
      final item = (id, base, true);
      if (_isRecommendedForStage(stageHintFor(id))) {
        customMatching.add(item);
      } else {
        customOther.add(item);
      }
    }

    for (final path in availableCustomShaders) {
      addCustom(path, recordBasename: true);
    }
    for (final active in activeChain) {
      addCustom(active);
    }
    return [...options, ...customMatching, ...customOther];
  }

  static bool _isBareFilename(String entry) =>
      !entry.contains('/') && !entry.contains(r'\');

  static String _basename(String entry) =>
      p.posix.basename(entry.replaceAll(r'\', '/'));

  String? _matchingActiveEntry(String id, bool isCustom) {
    if (activeChain.contains(id)) return id;
    if (!isCustom) return null;
    final idBase = _basename(id);
    for (final active in activeChain) {
      if (_isBareFilename(active) && active == idBase) {
        return active;
      }
      if (_isBareFilename(id) && _basename(active) == id) {
        return active;
      }
    }
    return null;
  }

  Widget _buildChipLabel(
    String id,
    String label,
    bool isCustom, {
    required bool selected,
  }) {
    final samples = samplesChannel0For(id);
    final stageHint = isCustom ? stageHintFor(id) : null;
    if (samples == null && stageHint == null) {
      return Text(label);
    }
    final isStageMatch = _isRecommendedForStage(stageHint);
    final onAccent = settingsContrastingOnColor(palette.accent);
    final hintColor = selected
        ? onAccent
        : (isStageMatch ? palette.accent : palette.muted);
    return Row(
      mainAxisSize: .min,
      children: [
        if (samples != null) ...[
          Icon(
            samples ? Icons.input : Icons.bolt,
            size: 12,
            color: selected
                ? onAccent
                : (samples ? palette.accent : palette.warning),
          ),
          const SizedBox(width: 4),
        ],
        Flexible(child: Text(label, overflow: .ellipsis)),
        if (stageHint != null) ...[
          const SizedBox(width: 5),
          Container(
            key: ValueKey('$keyPrefix-stage-hint-$id'),
            padding: const .symmetric(horizontal: 4, vertical: 0.5),
            decoration: BoxDecoration(
              color: hintColor.withValues(alpha: 0.14),
              borderRadius: .circular(3),
              border: .all(color: hintColor.withValues(alpha: 0.45)),
            ),
            child: Text(
              stageHint.shortLabel,
              style: TextStyle(
                color: hintColor,
                fontSize: 9,
                fontWeight: .w600,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildShaderChipEntry(String id, String label, bool isCustom) {
    final preset = isCustom
        ? TerminalShaderPreset.none
        : TerminalShaderPreset.fromWireName(id);
    final matchingActive = _matchingActiveEntry(id, isCustom);
    final selected = matchingActive != null;
    return Row(
      mainAxisSize: .min,
      children: [
        Flexible(
          child: Tooltip(
            message: _chipTooltip(id),
            child: BlenderFilterChip(
              key: ValueKey('$keyPrefix-$id'),
              label: _buildChipLabel(id, label, isCustom, selected: selected),
              selected: selected,
              palette: palette,
              onToggle: () => onToggle(matchingActive ?? id),
            ),
          ),
        ),
        if (isCustom)
          BlenderIconButton(
            buttonKey: ValueKey('$keyPrefix-edit-$id'),
            onPressed: () => onEditCustom(id),
            icon: Icons.edit,
            iconSize: 13,
            iconColor: palette.muted,
            variant: .ghost,
            size: 24,
            palette: palette,
            tooltip: 'Edit $label in Shader Editor',
          )
        else if (preset != .none)
          BlenderIconButton(
            buttonKey: ValueKey('$keyPrefix-clone-$id'),
            onPressed: () => onClonePreset(preset),
            icon: Icons.file_copy_outlined,
            iconSize: 13,
            iconColor: palette.muted,
            variant: .ghost,
            size: 24,
            palette: palette,
            tooltip: 'Clone & Edit $label',
          ),
      ],
    );
  }

  String _chipTooltip(String id) {
    final samples = samplesChannel0For(id);
    final hint = stageHintFor(id);
    final stageText = switch (hint) {
      .background => 'Designed for Background',
      .foreground => 'Designed for Foreground',
      .any => 'Works in Background or Foreground',
      null => null,
    };
    final roleText = switch (samples) {
      true => 'chains from previous pass (reads iChannel0)',
      false => 'base shader (starts chain, ignores iChannel0)',
      null => null,
    };
    final details = <String>[?stageText, ?roleText];
    return details.isEmpty ? id : '$id — ${details.join(' • ')}';
  }

  @override
  Widget build(BuildContext context) {
    final options = _collectOptions();
    return SettingsSpacedColumn(
      spacing: 8,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (id, label, isCustom) in options)
              _buildShaderChipEntry(id, label, isCustom),
          ],
        ),
        if (warningMessage case final message?)
          Container(
            key: ValueKey('$keyPrefix-warning'),
            padding: const .symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: palette.warning.withValues(alpha: 0.12),
              borderRadius: .circular(6),
              border: .all(color: palette.warning),
            ),
            child: Row(
              crossAxisAlignment: .start,
              children: [
                Padding(
                  padding: const .only(top: 1),
                  child: Icon(
                    Icons.warning_amber_rounded,
                    size: 14,
                    color: palette.warning,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    message,
                    style: TextStyle(color: palette.warning, fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
        if (activeChain.length > 1)
          _ShaderChainOrderList(
            keyPrefix: keyPrefix,
            activeChain: activeChain,
            samplesChannel0For: samplesChannel0For,
            palette: palette,
            onMove: onMove,
            onRemove: onToggle,
          ),
      ],
    );
  }
}

final class _ShaderChainOrderList extends StatelessWidget {
  final String keyPrefix;
  final List<String> activeChain;
  final bool? Function(String entry) samplesChannel0For;
  final FtermOverlayPalette palette;
  final void Function(int fromIndex, int toIndex) onMove;
  final void Function(String entry) onRemove;

  const _ShaderChainOrderList({
    required this.keyPrefix,
    required this.activeChain,
    required this.samplesChannel0For,
    required this.palette,
    required this.onMove,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: ValueKey('$keyPrefix-order-list'),
    padding: const .symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: palette.surface,
      borderRadius: .circular(5),
      border: .all(color: palette.border),
    ),
    child: Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        for (var i = 0; i < activeChain.length; i++)
          _ShaderChainOrderRow(
            keyPrefix: keyPrefix,
            index: i,
            totalCount: activeChain.length,
            entry: activeChain[i],
            samplesChannel0: samplesChannel0For(activeChain[i]),
            palette: palette,
            onMove: onMove,
            onRemove: onRemove,
          ),
      ],
    ),
  );
}

final class _ShaderChainOrderRow extends StatelessWidget {
  final String keyPrefix;
  final int index;
  final int totalCount;
  final String entry;
  final bool? samplesChannel0;
  final FtermOverlayPalette palette;
  final void Function(int fromIndex, int toIndex) onMove;
  final void Function(String entry) onRemove;

  const _ShaderChainOrderRow({
    required this.keyPrefix,
    required this.index,
    required this.totalCount,
    required this.entry,
    required this.samplesChannel0,
    required this.palette,
    required this.onMove,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final isFirst = index == 0;
    final isLast = index == totalCount - 1;
    final label = p.basename(entry);
    return Padding(
      padding: const .symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 18,
            child: Text(
              '${index + 1}.',
              style: TextStyle(
                color: isLast ? palette.accent : palette.muted,
                fontSize: 11,
                fontWeight: isLast ? .w600 : .normal,
              ),
            ),
          ),
          Expanded(
            child: Text(
              label,
              overflow: .ellipsis,
              style: TextStyle(color: palette.foreground, fontSize: 11),
            ),
          ),
          if (samplesChannel0 case final samples?) ...[
            const SizedBox(width: 6),
            _ShaderRoleBadge(
              key: ValueKey('$keyPrefix-role-$index'),
              samplesChannel0: samples,
              palette: palette,
            ),
          ],
          if (isLast) ...[
            const SizedBox(width: 4),
            Container(
              padding: const .symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: palette.accent.withValues(alpha: 0.14),
                borderRadius: .circular(4),
                border: .all(color: palette.accent.withValues(alpha: 0.5)),
              ),
              child: Text(
                'final',
                style: TextStyle(
                  color: palette.accent,
                  fontSize: 9,
                  fontWeight: .w600,
                ),
              ),
            ),
          ],
          const SizedBox(width: 4),
          BlenderIconButton(
            buttonKey: ValueKey('$keyPrefix-move-up-$index'),
            onPressed: isFirst ? null : () => onMove(index, index - 1),
            icon: Icons.arrow_upward,
            variant: .ghost,
            size: 24,
            palette: palette,
            tooltip: 'Move earlier (lower priority)',
          ),
          BlenderIconButton(
            buttonKey: ValueKey('$keyPrefix-move-down-$index'),
            onPressed: isLast ? null : () => onMove(index, index + 1),
            icon: Icons.arrow_downward,
            variant: .ghost,
            size: 24,
            palette: palette,
            tooltip: 'Move later (higher priority)',
          ),
          BlenderIconButton(
            buttonKey: ValueKey('$keyPrefix-remove-$index'),
            onPressed: () => onRemove(entry),
            icon: Icons.close,
            variant: .ghost,
            size: 24,
            palette: palette,
            tooltip: 'Disable shader',
          ),
        ],
      ),
    );
  }
}

final class _CustomShaderAddRow extends StatelessWidget {
  final TextEditingController controller;
  final FtermOverlayPalette palette;
  final bool isExpanded;
  final VoidCallback onToggleExpanded;
  final VoidCallback onAddBackground;
  final VoidCallback onAddForeground;

  const _CustomShaderAddRow({
    required this.controller,
    required this.palette,
    required this.isExpanded,
    required this.onToggleExpanded,
    required this.onAddBackground,
    required this.onAddForeground,
  });

  @override
  Widget build(BuildContext context) {
    if (!isExpanded) {
      return BlenderPropertyRow(
        label: 'Custom .glsl File',
        palette: palette,
        control: Align(
          alignment: .centerLeft,
          child: BlenderButton(
            buttonKey: const ValueKey('settings-custom-shader-toggle'),
            onPressed: onToggleExpanded,
            icon: Icons.add,
            label: 'Add Custom .glsl Path…',
            palette: palette,
          ),
        ),
      );
    }
    return Row(
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('settings-custom-shader-path-field'),
            controller: controller,
            style: TextStyle(color: palette.foreground, fontSize: 11.5),
            decoration: blenderInputDecoration(
              palette: palette,
              labelText: 'Custom .glsl file',
              hintText: 'my_effect.glsl or /path/to/shader.glsl',
            ),
            onSubmitted: (_) => onAddForeground(),
          ),
        ),
        const SizedBox(width: 6),
        BlenderButton(
          buttonKey: const ValueKey('settings-custom-shader-add-bg'),
          label: 'Add BG',
          palette: palette,
          onPressed: onAddBackground,
        ),
        const SizedBox(width: 4),
        BlenderButton(
          buttonKey: const ValueKey('settings-custom-shader-add-fg'),
          label: 'Add FG',
          palette: palette,
          onPressed: onAddForeground,
        ),
      ],
    );
  }
}

List<({String entry, ShaderFrameBudget? directive})> _activeCustomShaderBudgets(
  FtermWorkspaceController workspace,
) {
  final rawEntries = <String>[
    ...workspace.backgroundShaderChain,
    ...workspace.foregroundShaderChain,
    ..._collectTabCustomShaderEntries(workspace),
  ];
  final seen = <String>{};
  final entries = <String>[
    for (final raw in rawEntries)
      if (raw.trim() case final trimmed
          when trimmed.isNotEmpty &&
              TerminalShaderPreset.fromWireName(trimmed) == .none &&
              seen.add(trimmed))
        trimmed,
  ];
  return <({String entry, ShaderFrameBudget? directive})>[
    for (final entry in entries)
      (entry: entry, directive: workspace.shaderFrameBudgetDirectiveFor(entry)),
  ];
}

List<String> _collectTabCustomShaderEntries(
  FtermWorkspaceController workspace,
) => <String>[
  for (final tab in workspace.tabs)
    if (tab.pinnedShader case final pinned?) ...[
      ...pinned.backgroundChain,
      ...pinned.foregroundChain,
    ],
  for (final rule in workspace.tabAutoShaderRules.rules) ...[
    ...rule.spec.backgroundChain,
    ...rule.spec.foregroundChain,
  ],
];

final class _CustomShaderFrameBudgetsSection extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final List<({String entry, ShaderFrameBudget? directive})> entries;
  final FtermOverlayPalette palette;

  const _CustomShaderFrameBudgetsSection({
    required this.workspace,
    required this.entries,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final baseCounts = <String, int>{};
    for (final item in entries) {
      final base = p.basename(item.entry);
      baseCounts[base] = (baseCounts[base] ?? 0) + 1;
    }
    return Column(
      key: const ValueKey('settings-shader-frame-budgets'),
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        Text(
          'Watchdog Frame Budget (Per Custom Shader)',
          style: TextStyle(
            color: palette.muted,
            fontSize: 10.5,
            fontWeight: .w600,
          ),
        ),
        const SizedBox(height: 6),
        SettingsSpacedColumn(
          spacing: 4,
          children: [
            for (var i = 0; i < entries.length; i++)
              _CustomShaderFrameBudgetRow(
                key: ValueKey<String>('shader-budget-row:${entries[i].entry}'),
                index: i,
                item: entries[i],
                disambiguateParent:
                    (baseCounts[p.basename(entries[i].entry)] ?? 0) > 1,
                workspace: workspace,
                palette: palette,
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Overrides the 33ms slow-frame e-stop (or // @fterm-frame-budget: directive). '
          'Hung GPU submissions (>2s) still trigger emergency stop.',
          style: TextStyle(color: palette.muted, fontSize: 10),
        ),
      ],
    );
  }
}

final class _CustomShaderFrameBudgetRow extends StatelessWidget {
  final int index;
  final ({String entry, ShaderFrameBudget? directive}) item;
  final bool disambiguateParent;
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _CustomShaderFrameBudgetRow({
    super.key,
    required this.index,
    required this.item,
    required this.disambiguateParent,
    required this.workspace,
    required this.palette,
  });

  static const List<({String wire, String label})> _choices = [
    (wire: '66ms', label: '66ms (15 FPS)'),
    (wire: '100ms', label: '100ms (10 FPS)'),
    (wire: '250ms', label: '250ms (4 FPS)'),
    (wire: '500ms', label: '500ms (2 FPS)'),
    (wire: 'unlimited', label: 'Unlimited (e-stop off)'),
  ];

  @override
  Widget build(BuildContext context) {
    final override = workspace.shaderFrameBudgetFor(item.entry);
    final currentWire = override?.wireValue ?? '';
    final defaultLabel = switch (item.directive) {
      final budget? => 'Shader directive (${budget.displayLabel})',
      null => 'Default (33ms)',
    };
    final choices = <({String wire, String label})>[
      if (item.directive != null) (wire: '33ms', label: '33ms (30 FPS)'),
      ..._choices,
    ];
    final hasPresetMatch =
        currentWire.isEmpty || choices.any((c) => c.wire == currentWire);
    final base = p.basename(item.entry);
    final parent = p.basename(p.dirname(item.entry));
    final label = disambiguateParent && parent.isNotEmpty && parent != '.'
        ? '$parent/$base'
        : base;
    final items = <DropdownMenuItem<String>>[
      DropdownMenuItem<String>(
        value: '',
        child: Text(defaultLabel, overflow: .ellipsis),
      ),
      if (!hasPresetMatch && override != null)
        DropdownMenuItem<String>(
          value: currentWire,
          child: Text('${override.displayLabel} (custom)', overflow: .ellipsis),
        ),
      for (final choice in choices)
        DropdownMenuItem<String>(
          value: choice.wire,
          child: Text(choice.label, overflow: .ellipsis),
        ),
    ];
    return BlenderPropertyRow(
      label: label,
      palette: palette,
      control: BlenderDropdown<String>(
        dropdownKey: ValueKey('settings-shader-frame-budget-$index'),
        value: currentWire,
        palette: palette,
        items: items,
        onChanged: (next) => workspace.setShaderFrameBudget(
          item.entry,
          next == null || next.isEmpty
              ? null
              : ShaderFrameBudget.tryParseWireValue(next),
        ),
      ),
    );
  }
}

final class _ShaderParamSliders extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final ShaderPassSpec pass;
  final FtermOverlayPalette palette;

  const _ShaderParamSliders({
    required this.workspace,
    required this.pass,
    required this.palette,
  });

  static const List<String> _labels = <String>[
    'uParams0.x',
    'uParams0.y',
    'uParams0.z',
  ];

  @override
  Widget build(BuildContext context) {
    final values = workspace.shaderParamsFor(pass.id);
    return Column(
      key: const ValueKey('settings-shader-params'),
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        Text(
          'Shader Parameters (${pass.id})',
          style: TextStyle(
            color: palette.muted,
            fontSize: 10.5,
            fontWeight: .w600,
          ),
        ),
        const SizedBox(height: 6),
        SettingsSpacedColumn(
          spacing: 4,
          children: [
            for (var i = 0; i < _labels.length; i++)
              BlenderSliderRow(
                label: _labels[i],
                value: values[i].clamp(0.0, 2.0),
                min: 0.0,
                max: 2.0,
                valueLabel: values[i].clamp(0.0, 2.0).toStringAsFixed(2),
                sliderKey: ValueKey('settings-shader-param-$i'),
                palette: palette,
                onChanged: (v) => workspace.setShaderParam(pass.id, i, v),
              ),
          ],
        ),
      ],
    );
  }
}

final class _ShaderActionsRow extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final bool isWeb;
  final VoidCallback onToggleWebUpload;

  const _ShaderActionsRow({
    required this.workspace,
    required this.palette,
    required this.isWeb,
    required this.onToggleWebUpload,
  });

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 6,
    children: [
      BlenderButton(
        buttonKey: const ValueKey('settings-new-shader-tab'),
        onPressed: () => unawaited(workspace.openShaderEditorTab()),
        icon: Icons.code,
        label: 'New Shader Tab',
        variant: .primary,
        palette: palette,
      ),
      if (isWeb)
        BlenderButton(
          buttonKey: const ValueKey('settings-upload-glsl'),
          onPressed: onToggleWebUpload,
          icon: Icons.upload_file,
          label: 'Upload .glsl',
          palette: palette,
        )
      else
        BlenderButton(
          buttonKey: const ValueKey('settings-open-shaders-folder'),
          onPressed: () => unawaited(workspace.openShadersFolder()),
          icon: Icons.folder_open,
          label: 'Open Shaders Folder',
          palette: palette,
        ),
      Tooltip(
        message: 'Reload Shaders (Ctrl+Shift+F5)',
        child: BlenderButton(
          buttonKey: const ValueKey('settings-reload-shaders'),
          onPressed: () => unawaited(workspace.reloadShaders()),
          icon: Icons.refresh,
          label: 'Reload Shaders',
          palette: palette,
        ),
      ),
    ],
  );
}

final class _WebGlslUploadForm extends StatelessWidget {
  final TextEditingController nameController;
  final TextEditingController sourceController;
  final TerminalShaderStage stage;
  final ShaderStageHint? detectedStageHint;
  final FtermOverlayPalette palette;
  final ValueChanged<String> onSourceChanged;
  final ValueChanged<TerminalShaderStage> onStageSelected;
  final VoidCallback onSubmit;

  const _WebGlslUploadForm({
    required this.nameController,
    required this.sourceController,
    required this.stage,
    required this.detectedStageHint,
    required this.palette,
    required this.onSourceChanged,
    required this.onStageSelected,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('settings-web-glsl-form'),
    padding: const .all(10),
    decoration: BoxDecoration(
      color: palette.surface,
      borderRadius: .circular(5),
      border: .all(color: palette.border),
    ),
    child: SettingsSpacedColumn(
      spacing: 8,
      children: [
        TextField(
          key: const ValueKey('settings-web-glsl-name'),
          controller: nameController,
          style: TextStyle(color: palette.foreground, fontSize: 11.5),
          decoration: blenderInputDecoration(
            palette: palette,
            labelText: 'Shader filename (.glsl)',
          ),
        ),
        TextField(
          key: const ValueKey('settings-web-glsl-source'),
          controller: sourceController,
          maxLines: 4,
          onChanged: onSourceChanged,
          style: TextStyle(color: palette.foreground, fontSize: 11.5),
          decoration: blenderInputDecoration(
            palette: palette,
            labelText: 'Ghostty Shadertoy GLSL',
            hintText:
                'void mainImage(out vec4 fragColor, in vec2 fragCoord) {}',
          ),
        ),
        Row(
          children: [
            Expanded(
              child: BlenderSegmentedControl<TerminalShaderStage>(
                value: stage,
                palette: palette,
                options: const [
                  BlenderSegmentedOption<TerminalShaderStage>(
                    key: ValueKey('settings-web-glsl-stage-bg'),
                    value: .background,
                    label: 'Background',
                  ),
                  BlenderSegmentedOption<TerminalShaderStage>(
                    key: ValueKey('settings-web-glsl-stage-fg'),
                    value: .foreground,
                    label: 'Foreground',
                  ),
                ],
                onChanged: onStageSelected,
              ),
            ),
            if (detectedStageHint case final hint?) ...[
              const SizedBox(width: 8),
              Text(
                'Detected: ${hint.shortLabel}',
                key: const ValueKey('settings-web-glsl-detected-stage'),
                style: TextStyle(color: palette.muted, fontSize: 10.5),
              ),
            ],
            const SizedBox(width: 8),
            BlenderButton(
              buttonKey: const ValueKey('settings-web-glsl-save'),
              label: 'Save & Apply',
              variant: .primary,
              palette: palette,
              onPressed: onSubmit,
            ),
          ],
        ),
      ],
    ),
  );
}

final class _CliShaderPolicyBody extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;

  const _CliShaderPolicyBody({
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
  });

  @override
  Widget build(BuildContext context) => SettingsSpacedColumn(
    key: const ValueKey('settings-cli-shader-policy-section'),
    spacing: 8,
    children: [
      if (filter.showItem('shaders-cli-local-policy'))
        _renderShaderSetting(
          'shaders-cli-local-policy',
          workspace: workspace,
          palette: palette,
          capabilities: capabilities,
        ),
      if (filter.showItem('shaders-cli-remote-policy'))
        _renderShaderSetting(
          'shaders-cli-remote-policy',
          workspace: workspace,
          palette: palette,
          capabilities: capabilities,
        ),
      if (filter.showItem('shaders-cli-stacking'))
        _renderShaderSetting(
          'shaders-cli-stacking',
          workspace: workspace,
          palette: palette,
          capabilities: capabilities,
        ),
      if (filter.showItem('shaders-cli-dev-trust'))
        _renderShaderSetting(
          'shaders-cli-dev-trust',
          workspace: workspace,
          palette: palette,
          capabilities: capabilities,
        ),
      if (filter.showItem('shaders-cli-trusted-hashes'))
        _CliTrustedHashesRow(workspace: workspace, palette: palette),
    ],
  );
}

final class _CliTrustedHashesRow extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _CliTrustedHashesRow({required this.workspace, required this.palette});

  @override
  Widget build(BuildContext context) {
    final trustedCount = workspace.trustedCliShaderHashes.length;
    return BlenderPropertyRow(
      label: 'Trusted GLSL Hashes',
      palette: palette,
      control: Wrap(
        alignment: .spaceBetween,
        crossAxisAlignment: .center,
        spacing: 8,
        runSpacing: 4,
        children: [
          Text(
            '$trustedCount trusted',
            key: const ValueKey('settings-trusted-cli-hash-count'),
            style: TextStyle(color: palette.muted, fontSize: 11),
          ),
          BlenderButton(
            buttonKey: const ValueKey('settings-reset-trusted-cli-hashes'),
            label: 'Reset Trusted Hashes',
            variant: .ghost,
            palette: palette,
            onPressed: trustedCount > 0
                ? workspace.clearTrustedCliShaderHashes
                : null,
          ),
        ],
      ),
    );
  }
}
