import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../commands/fterm_capability_context.dart';
import '../../commands/settings_descriptors.dart';
import '../../font_loader.dart';
import '../../workspace/fterm_workspace_controller.dart';
import '../../workspace/tab_shader_rules.dart';
import '../../workspace/title_pattern_matcher.dart';
import '../fterm_overlays.dart';
import 'auto_shader_rule_dialog.dart';
import 'settings_descriptor_renderer.dart';
import 'settings_primitives.dart';

/// Collapsible **Tab Shaders** panel in Settings -> Shaders providing:
/// - Auto-Shader Mode (`Off` | `On Open` | `Live`)
/// - Structured Auto-Shader Rules list with BG/FG/None/opacity summary pills
///   and Add/Edit/Delete/Clear controls backed by [showAutoShaderRuleDialog]
final class SettingsTabShadersPanel extends StatefulWidget {
  /// Backing workspace coordinator.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Shared capability context for descriptor rendering.
  final FtermCapabilityContext capabilities;

  /// Panel collapse, scroll-anchor, and search-filtering configuration.
  final SettingsPanelFilter filter;

  /// Creates the Tab Shaders settings panel.
  const SettingsTabShadersPanel({
    super.key,
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
  });

  @override
  State<SettingsTabShadersPanel> createState() =>
      _SettingsTabShadersPanelState();
}

final class _SettingsTabShadersPanelState
    extends State<SettingsTabShadersPanel> {
  bool _ruleDialogOpen = false;
  String? _rulesError;

  @override
  void initState() {
    super.initState();
    _consumePendingRuleTitle();
  }

  @override
  void didUpdateWidget(SettingsTabShadersPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _consumePendingRuleTitle();
  }

  void _consumePendingRuleTitle() {
    final pendingTitle = widget.workspace.consumeRequestedAutoShaderTitle();
    final pendingTabId = widget.workspace.consumeRequestedAutoShaderTabId();
    if (pendingTitle == null || pendingTitle.trim().isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _openDialogForPendingTab(pendingTitle, pendingTabId),
    );
  }

  void _openDialogForPendingTab(String pendingTitle, String? pendingTabId) {
    if (!mounted || _ruleDialogOpen) return;
    final existing = widget.workspace.tabAutoShaderRules.findMatchingRule(
      pendingTitle,
    );
    final targetTab = pendingTabId != null
        ? _findTabById(pendingTabId)
        : _findTabByTitle(pendingTitle);
    final initialSpec = existing == null && targetTab != null
        ? _resolveInitialSpecForTab(targetTab)
        : null;
    unawaited(
      _openRuleDialog(
        existingRule: existing,
        initialPattern: existing == null
            ? TitlePatternMatcher.initialPatternForTitle(pendingTitle)
            : null,
        initialSpec: initialSpec,
        promoteTabId: pendingTabId,
      ),
    );
  }

  FtermTabState? _findTabById(String tabId) {
    for (final tab in widget.workspace.tabs) {
      if (tab.tabId == tabId) return tab;
    }
    return null;
  }

  FtermTabState? _findTabByTitle(String title) {
    final ws = widget.workspace;
    for (final tab in ws.tabs) {
      if (tab.resolveTitle(ws.panes, editorPanes: ws.editorPanes) == title) {
        return tab;
      }
    }
    return ws.activeTab;
  }

  TabShaderSpec? _resolveInitialSpecForTab(FtermTabState tab) {
    if (tab.pinnedShader case final pinned?) return pinned;
    final ws = widget.workspace;
    final focusedPane = ws.paneById(tab.splitTree.focusedPaneId);
    if (focusedPane != null) {
      return ws.resolvePaneShaderState(tab, focusedPane).spec;
    }
    return null;
  }

  Future<void> _openRuleDialog({
    TabAutoShaderRule? existingRule,
    String? initialPattern,
    TabShaderSpec? initialSpec,
    String? promoteTabId,
  }) async {
    if (_ruleDialogOpen) return;
    _ruleDialogOpen = true;
    try {
      final ws = widget.workspace;
      final result = await showAutoShaderRuleDialog(
        context: context,
        palette: widget.palette,
        availableCustomShaders: ws.availableCustomShaders,
        stageHintFor: ws.shaderStageHint,
        existingRule: existingRule,
        initialPattern: initialPattern,
        initialSpec: initialSpec,
      );
      if (!mounted || result == null) return;
      try {
        final nextRules = ws.tabAutoShaderRules.withRule(
          result,
          replacePattern: existingRule?.pattern,
        );
        ws.updateTabAutoShaderRules(nextRules, promoteTabId: promoteTabId);
        if (_rulesError != null) setState(() => _rulesError = null);
      } on FormatException catch (e) {
        setState(() => _rulesError = e.message);
      }
    } finally {
      _ruleDialogOpen = false;
    }
  }

  void _removeRule(TabAutoShaderRule rule) {
    if (_rulesError != null) setState(() => _rulesError = null);
    widget.workspace.updateTabAutoShaderRules(
      widget.workspace.tabAutoShaderRules.withoutPattern(rule.pattern),
    );
  }

  void _clearRules() {
    if (_rulesError != null) setState(() => _rulesError = null);
    widget.workspace.updateTabAutoShaderRules(TabAutoShaderRules.empty);
  }

  Widget _buildDescriptorRow(String id) {
    final descriptor = settingDescriptorById(id);
    if (descriptor == null) return const SizedBox.shrink();
    return buildSettingDescriptorWidget(
      descriptor,
      workspace: widget.workspace,
      palette: widget.palette,
      capabilities: widget.capabilities,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final palette = widget.palette;
    final filter = widget.filter;
    final rules = ws.tabAutoShaderRules;
    final showAutoMode = filter.showItem('shaders-tab-auto-mode');
    final showRules = filter.showItem('shaders-tab-rules');

    return BlenderSettingsPanel(
      id: 'shaders-tab-rules',
      title: 'Tab Shaders',
      scrollAnchorKey: filter.anchorKeyFor('shaders-tab-rules'),
      categoryBreadcrumb: filter.categoryBreadcrumb,
      expanded: filter.panelExpanded('shaders-tab-rules'),
      onToggleExpanded: filter.toggleFor('shaders-tab-rules'),
      palette: palette,
      child: SettingsSpacedColumn(
        spacing: 10,
        children: [
          if (showAutoMode) _buildDescriptorRow('shaders-tab-auto-mode'),
          if (showAutoMode && showRules)
            Divider(height: 1, thickness: 1, color: palette.border),
          if (showRules)
            _AutoShaderRulesSection(
              palette: palette,
              rules: rules,
              error: _rulesError,
              onAddRule: () => unawaited(_openRuleDialog()),
              onEditRule: (rule) =>
                  unawaited(_openRuleDialog(existingRule: rule)),
              onRemoveRule: _removeRule,
              onClear: _clearRules,
            ),
        ],
      ),
    );
  }
}

final class _AutoShaderRulesSection extends StatelessWidget {
  final FtermOverlayPalette palette;
  final TabAutoShaderRules rules;
  final String? error;
  final VoidCallback onAddRule;
  final ValueChanged<TabAutoShaderRule> onEditRule;
  final ValueChanged<TabAutoShaderRule> onRemoveRule;
  final VoidCallback onClear;

  const _AutoShaderRulesSection({
    required this.palette,
    required this.rules,
    required this.error,
    required this.onAddRule,
    required this.onEditRule,
    required this.onRemoveRule,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: .min,
    crossAxisAlignment: .stretch,
    children: [
      Wrap(
        alignment: .spaceBetween,
        crossAxisAlignment: .center,
        spacing: 8,
        runSpacing: 6,
        children: [
          Text(
            'Auto-Shader Rules',
            style: TextStyle(
              color: palette.foreground.withValues(alpha: 0.9),
              fontSize: 11.5,
              fontWeight: .w600,
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              BlenderButton(
                buttonKey: const ValueKey('settings-tab-shader-rules-add'),
                onPressed: onAddRule,
                icon: Icons.add,
                label: 'Add Rule',
                palette: palette,
              ),
              if (rules.isNotEmpty)
                BlenderButton(
                  buttonKey: const ValueKey('settings-tab-shader-rules-clear'),
                  onPressed: onClear,
                  label: 'Clear All',
                  variant: .ghost,
                  palette: palette,
                ),
            ],
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (rules.isEmpty)
        Text(
          'No auto-shader rules yet. Add a rule to apply shaders or disable '
          'workspace shaders for matching tab or pane titles.',
          key: const ValueKey('settings-tab-shader-rules-empty'),
          style: TextStyle(color: palette.muted, fontSize: 11),
        )
      else
        Container(
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: .circular(5),
            border: .all(color: palette.border),
          ),
          clipBehavior: .antiAlias,
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: .stretch,
            children: [
              for (var i = 0; i < rules.rules.length; i++) ...[
                if (i > 0)
                  Divider(height: 1, thickness: 1, color: palette.border),
                _AutoShaderRuleRow(
                  rule: rules.rules[i],
                  palette: palette,
                  onEdit: () => onEditRule(rules.rules[i]),
                  onRemove: () => onRemoveRule(rules.rules[i]),
                ),
              ],
            ],
          ),
        ),
      if (error case final err?) ...[
        const SizedBox(height: 6),
        _ShaderRulesErrorBanner(
          key: const ValueKey('settings-tab-shader-rules-error'),
          message: err,
          palette: palette,
        ),
      ],
    ],
  );
}

final class _AutoShaderRuleRow extends StatelessWidget {
  final TabAutoShaderRule rule;
  final FtermOverlayPalette palette;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  const _AutoShaderRuleRow({
    required this.rule,
    required this.palette,
    required this.onEdit,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final kind = TitlePatternMatcher.classifyPattern(rule.pattern);
    final kindLabel = switch (kind) {
      .exact => 'Exact',
      .glob => 'Glob',
      .regex => 'Regex',
    };
    return Padding(
      key: ValueKey('settings-tab-shader-rule-row-${rule.pattern}'),
      padding: const .fromLTRB(8, 6, 6, 6),
      child: Row(
        crossAxisAlignment: .start,
        children: [
          Expanded(
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                Text(
                  rule.pattern,
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: TextStyle(
                    color: palette.foreground,
                    fontSize: 11,
                    fontFamily: castPrimaryFontFamily,
                  ),
                ),
                const SizedBox(height: 4),
                _RuleSummaryPills(
                  kindLabel: kindLabel,
                  spec: rule.spec,
                  palette: palette,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: 'Edit rule',
            child: InkWell(
              key: ValueKey('settings-tab-shader-rule-edit-${rule.pattern}'),
              borderRadius: .circular(4),
              onTap: onEdit,
              child: Padding(
                padding: const .all(5),
                child: Icon(
                  Icons.edit_outlined,
                  size: 14,
                  color: palette.foreground.withValues(alpha: 0.8),
                ),
              ),
            ),
          ),
          Tooltip(
            message: 'Remove rule',
            child: InkWell(
              key: ValueKey('settings-tab-shader-rule-delete-${rule.pattern}'),
              borderRadius: .circular(4),
              onTap: onRemove,
              child: Padding(
                padding: const .all(5),
                child: Icon(Icons.close, size: 14, color: palette.muted),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final class _RuleSummaryPills extends StatelessWidget {
  final String kindLabel;
  final TabShaderSpec spec;
  final FtermOverlayPalette palette;

  const _RuleSummaryPills({
    required this.kindLabel,
    required this.spec,
    required this.palette,
  });

  static String _formatChain(List<String> chain) =>
      <String>[for (final entry in chain) p.basename(entry)].join(', ');

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 4,
    runSpacing: 4,
    crossAxisAlignment: .center,
    children: [
      _SummaryPill(
        label: kindLabel,
        textColor: palette.muted,
        borderColor: palette.border,
        backgroundColor: palette.surfaceAlt,
      ),
      if (spec.isNone)
        _SummaryPill(
          label: 'None (Off)',
          textColor: palette.warning,
          borderColor: palette.warning.withValues(alpha: 0.55),
          backgroundColor: palette.warning.withValues(alpha: 0.12),
        )
      else ...[
        if (spec.hasBackground)
          _SummaryPill(
            label: 'BG: ${_formatChain(spec.backgroundChain)}',
            textColor: palette.accent,
            borderColor: palette.accent.withValues(alpha: 0.5),
            backgroundColor: palette.accent.withValues(alpha: 0.12),
          ),
        if (spec.hasForeground)
          _SummaryPill(
            label: 'FG: ${_formatChain(spec.foregroundChain)}',
            textColor: palette.accent,
            borderColor: palette.accent.withValues(alpha: 0.5),
            backgroundColor: palette.accent.withValues(alpha: 0.12),
          ),
      ],
      if (spec.backgroundOpacity case final opacity?)
        _SummaryPill(
          label: 'Opacity: ${(opacity * 100).round()}%',
          textColor: palette.foreground.withValues(alpha: 0.85),
          borderColor: palette.border,
          backgroundColor: palette.surfaceAlt,
        ),
    ],
  );
}

final class _SummaryPill extends StatelessWidget {
  final String label;
  final Color textColor;
  final Color borderColor;
  final Color backgroundColor;

  const _SummaryPill({
    required this.label,
    required this.textColor,
    required this.borderColor,
    required this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const .symmetric(horizontal: 5, vertical: 1.5),
    decoration: BoxDecoration(
      color: backgroundColor,
      borderRadius: .circular(4),
      border: .all(color: borderColor),
    ),
    child: Text(
      label,
      maxLines: 1,
      overflow: .ellipsis,
      style: TextStyle(
        color: textColor,
        fontSize: 9.5,
        fontWeight: .w600,
        fontFamily: castPrimaryFontFamily,
      ),
    ),
  );
}

final class _ShaderRulesErrorBanner extends StatelessWidget {
  final String message;
  final FtermOverlayPalette palette;

  const _ShaderRulesErrorBanner({
    super.key,
    required this.message,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const .symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(
      color: palette.danger.withValues(alpha: 0.12),
      borderRadius: .circular(5),
      border: .all(color: palette.danger),
    ),
    child: Text(message, style: TextStyle(color: palette.danger, fontSize: 11)),
  );
}
