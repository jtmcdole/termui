import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../commands/fterm_capability_context.dart';
import '../../commands/settings_descriptors.dart';
import '../../font_loader.dart';
import '../../workspace/fterm_workspace_controller.dart';
import '../../workspace/tab_color_palette.dart';
import '../fterm_overlays.dart';
import 'auto_color_rule_dialog.dart';
import 'blender_color_picker.dart';
import 'settings_descriptor_renderer.dart';
import 'settings_primitives.dart';

/// Collapsible **Tab Colors** panel in Settings -> Interface providing:
/// - Global tab background opacity slider
/// - Customizable named Color Palette (visual Blender HSV/RGB/Alpha picker and
///   bulk `NAME=COLOR` text editor)
/// - Auto-Color Mode (`Off` | `On Open` | `Live`) and structured Auto-Color
///   Rules list backed by the Add/Edit modal dialog
final class SettingsTabColorsPanel extends StatefulWidget {
  /// Backing workspace coordinator.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Shared capability context for descriptor rendering.
  final FtermCapabilityContext capabilities;

  /// Panel collapse, scroll-anchor, and search-filtering configuration.
  final SettingsPanelFilter filter;

  /// Creates the Tab Colors settings panel.
  const SettingsTabColorsPanel({
    super.key,
    required this.workspace,
    required this.palette,
    required this.capabilities,
    required this.filter,
  });

  @override
  State<SettingsTabColorsPanel> createState() => _SettingsTabColorsPanelState();
}

final class _SettingsTabColorsPanelState extends State<SettingsTabColorsPanel> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _bulkCtrl = TextEditingController();

  bool _bulkTextMode = false;
  bool _editorOpen = false;
  bool _ruleDialogOpen = false;
  String? _editingOriginalName;
  int _draftArgb = TabColorPalette.defaultEntries.first.argb;
  String? _editorError;
  String? _bulkError;
  String? _rulesError;

  @override
  void initState() {
    super.initState();
    _consumePendingRuleTitle();
  }

  @override
  void didUpdateWidget(SettingsTabColorsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _consumePendingRuleTitle();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _bulkCtrl.dispose();
    super.dispose();
  }

  void _consumePendingRuleTitle() {
    final pendingTitle = widget.workspace.consumeRequestedAutoColorTitle();
    final pendingTabId = widget.workspace.consumeRequestedAutoColorTabId();
    if (pendingTitle == null || pendingTitle.trim().isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _ruleDialogOpen) return;
      final existing = widget.workspace.tabAutoColorRules.findMatchingRule(
        pendingTitle,
      );
      final targetTab = pendingTabId != null
          ? _findTabById(pendingTabId)
          : _findTabByTitle(pendingTitle);
      final initialColorRef = existing == null && targetTab != null
          ? (widget.workspace.resolveTabColorName(targetTab) ??
                switch (widget.workspace.resolveBaseTabColor(targetTab)) {
                  final argb? => TabColorPalette.formatHexColor(argb),
                  null => null,
                })
          : null;
      unawaited(
        _openRuleDialog(
          existingRule: existing,
          initialPattern: existing == null
              ? _initialPatternForTitle(pendingTitle)
              : null,
          initialColorRef: initialColorRef,
          promoteTabId: pendingTabId,
        ),
      );
    });
  }

  static String _initialPatternForTitle(String title) {
    if (TabAutoColorRules.classifyPattern(title) != .regex) return title;
    final escaped = RegExp.escape(title.replaceAll(r'\', '/'));
    if (TabAutoColorRules.classifyPattern(escaped) != .regex ||
        (escaped.startsWith('/') && escaped.endsWith('/'))) {
      return '^$escaped\$';
    }
    return escaped;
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

  Future<void> _openRuleDialog({
    TabAutoColorRule? existingRule,
    String? initialPattern,
    String? initialColorRef,
    String? promoteTabId,
  }) async {
    if (_ruleDialogOpen) return;
    _ruleDialogOpen = true;
    try {
      final result = await showAutoColorRuleDialog(
        context: context,
        palette: widget.palette,
        colorPalette: widget.workspace.tabColorPalette,
        existingRule: existingRule,
        initialPattern: initialPattern,
        initialColorRef: initialColorRef,
      );
      if (!mounted || result == null) return;
      try {
        final nextRules = widget.workspace.tabAutoColorRules.withRule(
          result,
          replacePattern: existingRule?.pattern,
        );
        widget.workspace.updateTabAutoColorRules(
          nextRules,
          promoteTabId: promoteTabId,
        );
        if (_rulesError != null) setState(() => _rulesError = null);
      } on FormatException catch (e) {
        setState(() => _rulesError = e.message);
      }
    } finally {
      _ruleDialogOpen = false;
    }
  }

  void _removeRule(TabAutoColorRule rule) {
    if (_rulesError != null) setState(() => _rulesError = null);
    widget.workspace.updateTabAutoColorRules(
      widget.workspace.tabAutoColorRules.withoutPattern(rule.pattern),
    );
  }

  void _clearRules() {
    if (_rulesError != null) setState(() => _rulesError = null);
    widget.workspace.updateTabAutoColorRules(TabAutoColorRules.empty);
  }

  void _openAddEditor() {
    setState(() {
      _bulkTextMode = false;
      _editorOpen = true;
      _editingOriginalName = null;
      _nameCtrl.clear();
      _draftArgb = TabColorPalette.defaultEntries.first.argb;
      _editorError = null;
    });
  }

  void _openEditEditor(TabColorEntry entry) {
    setState(() {
      _bulkTextMode = false;
      _editorOpen = true;
      _editingOriginalName = entry.name;
      _nameCtrl.text = entry.name;
      _draftArgb = entry.argb;
      _editorError = null;
    });
  }

  void _closeEditor() {
    setState(() {
      _editorOpen = false;
      _editingOriginalName = null;
      _editorError = null;
    });
  }

  void _saveDraftEntry() {
    final cleanName = TabColorPalette.normalizeName(_nameCtrl.text);
    if (cleanName == null) {
      setState(
        () => _editorError =
            'Enter a color name (no leading # or =, max '
            '${TabColorEntry.maxNameLength} chars).',
      );
      return;
    }
    try {
      final nextPalette = widget.workspace.tabColorPalette.withEntry(
        TabColorEntry(name: cleanName, argb: _draftArgb),
        replaceName: _editingOriginalName,
      );
      widget.workspace.updateTabColorPalette(
        nextPalette,
        renamedFrom: _editingOriginalName,
        renamedTo: _editingOriginalName != null ? cleanName : null,
      );
      _closeEditor();
    } on FormatException catch (e) {
      setState(() => _editorError = e.message);
    }
  }

  void _deleteEntry(TabColorEntry entry) {
    final current = widget.workspace.tabColorPalette;
    if (current.length <= 1) {
      setState(
        () => _editorError = 'Keep at least one color in the tab palette.',
      );
      return;
    }
    if (_editingOriginalName?.toLowerCase() == entry.name.toLowerCase()) {
      _editorOpen = false;
      _editingOriginalName = null;
    }
    widget.workspace.updateTabColorPalette(current.withoutName(entry.name));
    setState(() => _editorError = null);
  }

  void _toggleBulkMode() {
    final next = !_bulkTextMode;
    setState(() {
      _bulkTextMode = next;
      _bulkError = null;
      if (next) {
        _editorOpen = false;
        _bulkCtrl.text = widget.workspace.tabColorPalette.formatText();
      }
    });
  }

  void _applyBulkText() {
    try {
      final parsed = TabColorPalette.parseText(_bulkCtrl.text);
      widget.workspace.updateTabColorPalette(parsed);
      setState(() {
        _bulkTextMode = false;
        _bulkError = null;
      });
    } on FormatException catch (e) {
      setState(() => _bulkError = e.message);
    }
  }

  void _resetDefaults() {
    widget.workspace.resetTabColorPalette();
    setState(() {
      _editorOpen = false;
      _editingOriginalName = null;
      _editorError = null;
      _bulkError = null;
      if (_bulkTextMode) {
        _bulkCtrl.text = TabColorPalette.defaults.formatText();
      }
    });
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
    final p = widget.palette;
    final filter = widget.filter;
    final tabPalette = ws.tabColorPalette;
    final isDefault = tabPalette == TabColorPalette.defaults;
    final rules = ws.tabAutoColorRules;
    final showPalette = filter.showItem('interface-tab-colors');
    final showAutoMode = filter.showItem('interface-tab-auto-color-mode');
    final showRules = filter.showItem('interface-tab-auto-color-rules');

    return BlenderSettingsPanel(
      id: 'interface-tab-colors',
      title: 'Tab Colors',
      scrollAnchorKey: filter.anchorKeyFor('interface-tab-colors'),
      categoryBreadcrumb: filter.categoryBreadcrumb,
      expanded: filter.panelExpanded('interface-tab-colors'),
      onToggleExpanded: filter.toggleFor('interface-tab-colors'),
      palette: p,
      child: SettingsSpacedColumn(
        spacing: 10,
        children: [
          if (filter.showItem('interface-tab-color-opacity'))
            _buildDescriptorRow('interface-tab-color-opacity'),
          if (showPalette)
            _ColorPaletteSection(
              palette: p,
              entries: tabPalette.entries,
              isDefault: isDefault,
              bulkTextMode: _bulkTextMode,
              editorOpen: _editorOpen,
              editingName: _editorOpen ? _editingOriginalName : null,
              nameController: _nameCtrl,
              bulkController: _bulkCtrl,
              draftArgb: _draftArgb,
              editorError: _editorError,
              bulkError: _bulkError,
              onAddColor: _openAddEditor,
              onEditEntry: _openEditEditor,
              onDeleteEntry: _deleteEntry,
              onColorChanged: (argb) => setState(() => _draftArgb = argb),
              onSaveDraft: _saveDraftEntry,
              onCancelDraft: _closeEditor,
              onToggleBulkMode: _toggleBulkMode,
              onApplyBulk: _applyBulkText,
              onResetDefaults: _resetDefaults,
            ),
          if (showPalette && (showAutoMode || showRules))
            Divider(height: 1, thickness: 1, color: p.border),
          if (showAutoMode)
            _buildDescriptorRow('interface-tab-auto-color-mode'),
          if (showRules)
            _AutoColorRulesSection(
              palette: p,
              tabPalette: tabPalette,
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

final class _ColorPaletteSection extends StatelessWidget {
  final FtermOverlayPalette palette;
  final List<TabColorEntry> entries;
  final bool isDefault;
  final bool bulkTextMode;
  final bool editorOpen;
  final String? editingName;
  final TextEditingController nameController;
  final TextEditingController bulkController;
  final int draftArgb;
  final String? editorError;
  final String? bulkError;
  final VoidCallback onAddColor;
  final ValueChanged<TabColorEntry> onEditEntry;
  final ValueChanged<TabColorEntry> onDeleteEntry;
  final ValueChanged<int> onColorChanged;
  final VoidCallback onSaveDraft;
  final VoidCallback onCancelDraft;
  final VoidCallback onToggleBulkMode;
  final VoidCallback onApplyBulk;
  final VoidCallback onResetDefaults;

  const _ColorPaletteSection({
    required this.palette,
    required this.entries,
    required this.isDefault,
    required this.bulkTextMode,
    required this.editorOpen,
    required this.editingName,
    required this.nameController,
    required this.bulkController,
    required this.draftArgb,
    required this.editorError,
    required this.bulkError,
    required this.onAddColor,
    required this.onEditEntry,
    required this.onDeleteEntry,
    required this.onColorChanged,
    required this.onSaveDraft,
    required this.onCancelDraft,
    required this.onToggleBulkMode,
    required this.onApplyBulk,
    required this.onResetDefaults,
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
            'Color Palette',
            style: TextStyle(
              color: palette.foreground.withValues(alpha: 0.9),
              fontSize: 11.5,
              fontWeight: .w600,
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: .center,
            children: [
              if (!bulkTextMode)
                BlenderButton(
                  buttonKey: const ValueKey('settings-tab-colors-add'),
                  onPressed: onAddColor,
                  icon: Icons.add,
                  label: 'Add Color',
                  palette: palette,
                ),
              BlenderButton(
                buttonKey: const ValueKey('settings-tab-colors-text-mode'),
                onPressed: onToggleBulkMode,
                icon: bulkTextMode ? Icons.palette_outlined : Icons.code,
                label: bulkTextMode ? 'Visual Editor' : 'NAME=COLOR',
                palette: palette,
              ),
              BlenderButton(
                buttonKey: const ValueKey('settings-tab-colors-reset'),
                onPressed: isDefault ? null : onResetDefaults,
                label: 'Reset',
                variant: .ghost,
                palette: palette,
              ),
            ],
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (bulkTextMode)
        _BulkNameColorEditor(
          controller: bulkController,
          palette: palette,
          error: bulkError,
          onApply: onApplyBulk,
          onCancel: onToggleBulkMode,
        )
      else ...[
        _SwatchEntryList(
          entries: entries,
          palette: palette,
          canDelete: entries.length > 1,
          editingName: editingName,
          onEdit: onEditEntry,
          onDelete: onDeleteEntry,
        ),
        if (editorOpen) ...[
          const SizedBox(height: 10),
          _SwatchInlineEditor(
            palette: palette,
            isEditing: editingName != null,
            nameController: nameController,
            draftArgb: draftArgb,
            error: editorError,
            onColorChanged: onColorChanged,
            onSave: onSaveDraft,
            onCancel: onCancelDraft,
          ),
        ] else if (editorError case final err?) ...[
          const SizedBox(height: 6),
          _ErrorBanner(
            key: const ValueKey('settings-tab-colors-error'),
            message: err,
            palette: palette,
          ),
        ],
      ],
    ],
  );
}

final class _AutoColorRulesSection extends StatelessWidget {
  final FtermOverlayPalette palette;
  final TabColorPalette tabPalette;
  final TabAutoColorRules rules;
  final String? error;
  final VoidCallback onAddRule;
  final ValueChanged<TabAutoColorRule> onEditRule;
  final ValueChanged<TabAutoColorRule> onRemoveRule;
  final VoidCallback onClear;

  const _AutoColorRulesSection({
    required this.palette,
    required this.tabPalette,
    required this.rules,
    required this.error,
    required this.onAddRule,
    required this.onEditRule,
    required this.onRemoveRule,
    required this.onClear,
  });

  int? _resolveRulePreviewArgb(TabAutoColorRule rule) =>
      rule.colorRef.startsWith('#')
      ? TabColorPalette.tryParseHexColor(rule.colorRef)
      : tabPalette.findByName(rule.colorRef)?.argb;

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
            'Auto-Color Rules',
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
                buttonKey: const ValueKey('settings-tab-rules-add'),
                onPressed: onAddRule,
                icon: Icons.add,
                label: 'Add Rule',
                palette: palette,
              ),
              if (!rules.isEmpty)
                BlenderButton(
                  buttonKey: const ValueKey('settings-tab-rules-clear'),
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
          'No auto-color rules yet. Add a rule to color tabs matching a '
          'title, glob, or regex.',
          key: const ValueKey('settings-tab-rules-empty'),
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
                _AutoColorRuleRow(
                  rule: rules.rules[i],
                  previewArgb: _resolveRulePreviewArgb(rules.rules[i]),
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
        _ErrorBanner(
          key: const ValueKey('settings-tab-rules-error'),
          message: err,
          palette: palette,
        ),
      ],
    ],
  );
}

final class _AutoColorRuleRow extends StatelessWidget {
  final TabAutoColorRule rule;
  final int? previewArgb;
  final FtermOverlayPalette palette;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  const _AutoColorRuleRow({
    required this.rule,
    required this.previewArgb,
    required this.palette,
    required this.onEdit,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final kind = TabAutoColorRules.classifyPattern(rule.pattern);
    final kindLabel = switch (kind) {
      .exact => 'Exact',
      .glob => 'Glob',
      .regex => 'Regex',
    };
    return Padding(
      key: ValueKey('settings-tab-rule-row-${rule.pattern}'),
      padding: const .fromLTRB(8, 5, 6, 5),
      child: Row(
        children: [
          ColorSwatchPreview(
            color: Color(previewArgb ?? 0x00000000),
            borderColor: palette.border,
            size: 16,
            borderRadius: 3,
          ),
          const SizedBox(width: 8),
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
                Text(
                  '$kindLabel · ${rule.colorRef}',
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: TextStyle(color: palette.muted, fontSize: 10),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: 'Edit rule',
            child: InkWell(
              key: ValueKey('settings-tab-rule-edit-${rule.pattern}'),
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
              key: ValueKey('settings-tab-rule-delete-${rule.pattern}'),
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

final class _SwatchEntryList extends StatelessWidget {
  final List<TabColorEntry> entries;
  final FtermOverlayPalette palette;
  final bool canDelete;
  final String? editingName;
  final ValueChanged<TabColorEntry> onEdit;
  final ValueChanged<TabColorEntry> onDelete;

  const _SwatchEntryList({
    required this.entries,
    required this.palette,
    required this.canDelete,
    required this.editingName,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final entry in entries)
        _SwatchChip(
          entry: entry,
          palette: palette,
          isEditing:
              editingName != null &&
              editingName!.toLowerCase() == entry.name.toLowerCase(),
          canDelete: canDelete,
          onEdit: () => onEdit(entry),
          onDelete: () => onDelete(entry),
        ),
    ],
  );
}

final class _SwatchChip extends StatelessWidget {
  final TabColorEntry entry;
  final FtermOverlayPalette palette;
  final bool isEditing;
  final bool canDelete;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _SwatchChip({
    required this.entry,
    required this.palette,
    required this.isEditing,
    required this.canDelete,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: ValueKey('settings-tab-color-chip-${entry.name}'),
    decoration: BoxDecoration(
      color: palette.surface,
      borderRadius: .circular(5),
      border: .all(
        color: isEditing ? palette.accent : palette.border,
        width: isEditing ? 1.4 : 1.0,
      ),
    ),
    child: Row(
      mainAxisSize: .min,
      children: [
        InkWell(
          key: ValueKey('settings-tab-color-edit-${entry.name}'),
          borderRadius: .circular(4),
          onTap: onEdit,
          child: Padding(
            padding: const .fromLTRB(6, 4, 6, 4),
            child: Row(
              mainAxisSize: .min,
              children: [
                ColorSwatchPreview(
                  color: Color(entry.argb),
                  borderColor: palette.border,
                  size: 14,
                  borderRadius: 3,
                ),
                const SizedBox(width: 6),
                Text(
                  entry.name,
                  style: TextStyle(color: palette.foreground, fontSize: 11),
                ),
                const SizedBox(width: 4),
                Text(
                  entry.hex,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 10,
                    fontFamily: castPrimaryFontFamily,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (canDelete)
          InkWell(
            key: ValueKey('settings-tab-color-delete-${entry.name}'),
            borderRadius: .circular(4),
            onTap: onDelete,
            child: Padding(
              padding: const .fromLTRB(2, 4, 5, 4),
              child: Icon(Icons.close, size: 12, color: palette.muted),
            ),
          ),
      ],
    ),
  );
}

final class _SwatchInlineEditor extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool isEditing;
  final TextEditingController nameController;
  final int draftArgb;
  final String? error;
  final ValueChanged<int> onColorChanged;
  final VoidCallback onSave;
  final VoidCallback onCancel;

  const _SwatchInlineEditor({
    required this.palette,
    required this.isEditing,
    required this.nameController,
    required this.draftArgb,
    required this.error,
    required this.onColorChanged,
    required this.onSave,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('settings-tab-color-editor'),
    padding: const .all(10),
    decoration: BoxDecoration(
      color: palette.surfaceAlt,
      borderRadius: .circular(6),
      border: .all(color: palette.border),
    ),
    child: Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        TextField(
          key: const ValueKey('settings-tab-color-name-field'),
          controller: nameController,
          style: TextStyle(color: palette.foreground, fontSize: 11.5),
          decoration: blenderInputDecoration(
            palette: palette,
            labelText: 'Color Name',
            hintText: 'e.g. Prod, Dev, Charple',
          ),
          onSubmitted: (_) => onSave(),
        ),
        const SizedBox(height: 10),
        BlenderColorPicker(
          argb: draftArgb,
          palette: palette,
          onChanged: onColorChanged,
        ),
        if (error case final err?) ...[
          const SizedBox(height: 8),
          _ErrorBanner(
            key: const ValueKey('settings-tab-colors-error'),
            message: err,
            palette: palette,
          ),
        ],
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: .end,
          children: [
            BlenderButton(
              buttonKey: const ValueKey('settings-tab-color-editor-cancel'),
              onPressed: onCancel,
              label: 'Cancel',
              variant: .ghost,
              palette: palette,
            ),
            const SizedBox(width: 6),
            BlenderButton(
              buttonKey: const ValueKey('settings-tab-color-editor-save'),
              onPressed: onSave,
              label: isEditing ? 'Update Color' : 'Save Color',
              variant: .primary,
              palette: palette,
            ),
          ],
        ),
      ],
    ),
  );
}

final class _BulkNameColorEditor extends StatelessWidget {
  final TextEditingController controller;
  final FtermOverlayPalette palette;
  final String? error;
  final VoidCallback onApply;
  final VoidCallback onCancel;

  const _BulkNameColorEditor({
    required this.controller,
    required this.palette,
    required this.error,
    required this.onApply,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: .min,
    crossAxisAlignment: .stretch,
    children: [
      TextField(
        key: const ValueKey('settings-tab-colors-text-field'),
        controller: controller,
        minLines: 5,
        maxLines: 10,
        style: TextStyle(
          color: palette.foreground,
          fontSize: 11,
          fontFamily: castPrimaryFontFamily,
        ),
        decoration: blenderInputDecoration(
          palette: palette,
          hintText: 'Charple=#6B50FF\nProd=#EB4268\nDev=#8012C78F',
        ),
      ),
      if (error case final err?) ...[
        const SizedBox(height: 6),
        _ErrorBanner(
          key: const ValueKey('settings-tab-colors-error'),
          message: err,
          palette: palette,
        ),
      ],
      const SizedBox(height: 8),
      Row(
        mainAxisAlignment: .end,
        children: [
          BlenderButton(
            buttonKey: const ValueKey('settings-tab-colors-text-cancel'),
            onPressed: onCancel,
            label: 'Cancel',
            variant: .ghost,
            palette: palette,
          ),
          const SizedBox(width: 6),
          BlenderButton(
            buttonKey: const ValueKey('settings-tab-colors-text-apply'),
            onPressed: onApply,
            label: 'Apply',
            variant: .primary,
            palette: palette,
          ),
        ],
      ),
    ],
  );
}

final class _ErrorBanner extends StatelessWidget {
  final String message;
  final FtermOverlayPalette palette;

  const _ErrorBanner({super.key, required this.message, required this.palette});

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
