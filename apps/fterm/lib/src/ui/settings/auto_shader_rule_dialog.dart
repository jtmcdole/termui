import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:termui_flutter/termui_flutter.dart'
    show ShaderStageHint, TerminalShaderPreset, TerminalShaderStage;

import '../../font_loader.dart';
import '../../workspace/tab_shader_rules.dart';
import '../../workspace/title_pattern_matcher.dart';
import '../fterm_overlays.dart';
import 'settings_primitives.dart';

/// Built-in presets offered in the background shader stage picker.
const List<TerminalShaderPreset> _bgShaderPresets = <TerminalShaderPreset>[
  .wallpaperWave,
];

/// Built-in presets offered in the foreground shader stage picker.
const List<TerminalShaderPreset> _fgShaderPresets = <TerminalShaderPreset>[
  .cursorGlow,
  .scanlineOverlay,
  .crtLottes,
  .phosphorGlow,
  .retroPhosphor,
];

/// Default opacity shown when enabling per-tab/rule opacity override for the
/// first time (matches `FtermWorkspaceController.autoRevealBackgroundOpacity`).
const double _defaultOverrideOpacity = 0.5;

/// Inline validation error shown when submitting a shader dialog with neither
/// `None (Disable Shaders)` nor any shader selected.
const String _emptyShaderSelectionError =
    'Select at least one shader, or enable None (Disable Shaders).';

/// Optional stage-hint lookup for custom `.glsl` shader entries.
typedef ShaderStageHintLookup = ShaderStageHint? Function(
  String entry,
  TerminalShaderStage stage,
);

/// Opens the Blender-styled modal dialog to create or edit a
/// [TabAutoShaderRule], with live pattern classification (`Exact` / `Glob` /
/// `Regex`), ReDoS-safe pattern validation, a **None (Disable Shaders)**
/// toggle, multi-pass background/foreground shader chip pickers, and an
/// optional background opacity override slider.
Future<TabAutoShaderRule?> showAutoShaderRuleDialog({
  required BuildContext context,
  required FtermOverlayPalette palette,
  List<String> availableCustomShaders = const <String>[],
  ShaderStageHintLookup? stageHintFor,
  TabAutoShaderRule? existingRule,
  String? initialPattern,
  TabShaderSpec? initialSpec,
}) => _showShaderDialog<TabAutoShaderRule>(
  context: context,
  barrierLabel: 'Auto-Shader Rule',
  child: _AutoShaderRuleDialog(
    palette: palette,
    availableCustomShaders: availableCustomShaders,
    stageHintFor: stageHintFor,
    existingRule: existingRule,
    initialPattern: initialPattern,
    initialSpec: initialSpec,
  ),
);

/// Opens the Blender-styled modal dialog to pin a multi-pass [TabShaderSpec]
/// (or explicit [TabShaderSpec.none] / optional background opacity override)
/// directly to a tab without a title pattern field.
Future<TabShaderSpec?> showPinTabShaderDialog({
  required BuildContext context,
  required FtermOverlayPalette palette,
  List<String> availableCustomShaders = const <String>[],
  ShaderStageHintLookup? stageHintFor,
  TabShaderSpec? initialSpec,
  String? tabTitle,
}) => _showShaderDialog<TabShaderSpec>(
  context: context,
  barrierLabel: 'Pin Tab Shader',
  child: _PinTabShaderDialog(
    palette: palette,
    availableCustomShaders: availableCustomShaders,
    stageHintFor: stageHintFor,
    initialSpec: initialSpec,
    tabTitle: tabTitle,
  ),
);

Future<T?> _showShaderDialog<T>({
  required BuildContext context,
  required String barrierLabel,
  required Widget child,
}) => showGeneralDialog<T>(
  context: context,
  barrierDismissible: true,
  barrierLabel: barrierLabel,
  barrierColor: const Color(0x99000000),
  transitionDuration: const Duration(milliseconds: 140),
  pageBuilder: (_, _, _) => child,
  transitionBuilder: (_, animation, _, dialog) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
        child: dialog,
      ),
    );
  },
);

final class _AutoShaderRuleDialog extends StatefulWidget {
  final FtermOverlayPalette palette;
  final List<String> availableCustomShaders;
  final ShaderStageHintLookup? stageHintFor;
  final TabAutoShaderRule? existingRule;
  final String? initialPattern;
  final TabShaderSpec? initialSpec;

  const _AutoShaderRuleDialog({
    required this.palette,
    required this.availableCustomShaders,
    required this.stageHintFor,
    this.existingRule,
    this.initialPattern,
    this.initialSpec,
  });

  @override
  State<_AutoShaderRuleDialog> createState() => _AutoShaderRuleDialogState();
}

final class _AutoShaderRuleDialogState extends State<_AutoShaderRuleDialog> {
  late final TextEditingController _patternCtrl;
  late _ShaderSpecDraft _draft;
  String? _error;

  bool get _isEditing => widget.existingRule != null;

  @override
  void initState() {
    super.initState();
    _patternCtrl = TextEditingController(
      text: widget.existingRule?.pattern ?? widget.initialPattern ?? '',
    );
    _draft = _ShaderSpecDraft.fromSpec(
      widget.existingRule?.spec ?? widget.initialSpec,
    );
  }

  @override
  void dispose() {
    _patternCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final cleanPattern = TitlePatternMatcher.normalizePattern(
      _patternCtrl.text,
    );
    if (cleanPattern == null) {
      setState(
        () => _error =
            'Enter a tab title or pattern (no leading # or =, max '
            '${TabAutoShaderRule.maxPatternLength} chars).',
      );
      return;
    }
    try {
      TitlePatternMatcher.validatePattern(cleanPattern);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    if (!_draft.hasSelection) {
      setState(() => _error = _emptyShaderSelectionError);
      return;
    }
    Navigator.of(context)
        .pop(TabAutoShaderRule(pattern: cleanPattern, spec: _draft.toSpec()));
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final trimmedPattern = _patternCtrl.text.trim();
    final matchKind = trimmedPattern.isEmpty
        ? null
        : TitlePatternMatcher.classifyPattern(trimmedPattern);

    return _ShaderDialogFrame(
      dialogKey: const ValueKey('auto-shader-rule-dialog'),
      title: _isEditing ? 'Edit Auto-Shader Rule' : 'Add Auto-Shader Rule',
      palette: p,
      cancelKey: const ValueKey('auto-shader-dialog-cancel'),
      saveKey: const ValueKey('auto-shader-dialog-save'),
      saveLabel: _isEditing ? 'Update Rule' : 'Add Rule',
      onSave: _submit,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('auto-shader-pattern-field'),
                controller: _patternCtrl,
                autofocus: true,
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _submit(),
                style: TextStyle(
                  color: p.foreground,
                  fontSize: 11.5,
                  fontFamily: castPrimaryFontFamily,
                ),
                decoration: blenderInputDecoration(
                  palette: p,
                  labelText: 'Tab Title or Pattern',
                  hintText: 'e.g. Prod, prod-*, or .*/pwsh.exe',
                ),
              ),
            ),
            if (matchKind != null) ...[
              const SizedBox(width: 8),
              _ShaderMatchKindBadge(kind: matchKind, palette: p),
            ],
          ],
        ),
        const SizedBox(height: 8),
        _ShaderPatternHelpBox(palette: p),
        const SizedBox(height: 10),
        _TabShaderSpecEditor(
          draft: _draft,
          availableCustomShaders: widget.availableCustomShaders,
          stageHintFor: widget.stageHintFor,
          palette: p,
          onChanged: (next) => setState(() {
            _draft = next;
            _error = null;
          }),
        ),
        if (_error case final err?) ...[
          const SizedBox(height: 8),
          _ShaderDialogErrorBanner(
            bannerKey: const ValueKey('auto-shader-dialog-error'),
            message: err,
            palette: p,
          ),
        ],
      ],
    );
  }
}

final class _PinTabShaderDialog extends StatefulWidget {
  final FtermOverlayPalette palette;
  final List<String> availableCustomShaders;
  final ShaderStageHintLookup? stageHintFor;
  final TabShaderSpec? initialSpec;
  final String? tabTitle;

  const _PinTabShaderDialog({
    required this.palette,
    required this.availableCustomShaders,
    required this.stageHintFor,
    this.initialSpec,
    this.tabTitle,
  });

  @override
  State<_PinTabShaderDialog> createState() => _PinTabShaderDialogState();
}

final class _PinTabShaderDialogState extends State<_PinTabShaderDialog> {
  late _ShaderSpecDraft _draft;
  String? _error;

  @override
  void initState() {
    super.initState();
    _draft = _ShaderSpecDraft.fromSpec(widget.initialSpec);
  }

  void _submit() {
    if (!_draft.hasSelection) {
      setState(() => _error = _emptyShaderSelectionError);
      return;
    }
    Navigator.of(context).pop(_draft.toSpec());
  }

  @override
  Widget build(BuildContext context) {
    final trimmedTitle = widget.tabTitle?.trim();
    final heading = (trimmedTitle != null && trimmedTitle.isNotEmpty)
        ? 'Pin Tab Shader — $trimmedTitle'
        : 'Pin Tab Shader';

    return _ShaderDialogFrame(
      dialogKey: const ValueKey('pin-tab-shader-dialog'),
      title: heading,
      palette: widget.palette,
      cancelKey: const ValueKey('pin-shader-dialog-cancel'),
      saveKey: const ValueKey('pin-shader-dialog-save'),
      saveLabel: 'Apply Shader',
      onSave: _submit,
      children: [
        _TabShaderSpecEditor(
          draft: _draft,
          availableCustomShaders: widget.availableCustomShaders,
          stageHintFor: widget.stageHintFor,
          palette: widget.palette,
          onChanged: (next) => setState(() {
            _draft = next;
            _error = null;
          }),
        ),
        if (_error case final err?) ...[
          const SizedBox(height: 8),
          _ShaderDialogErrorBanner(
            bannerKey: const ValueKey('pin-shader-dialog-error'),
            message: err,
            palette: widget.palette,
          ),
        ],
      ],
    );
  }
}

final class _ShaderDialogErrorBanner extends StatelessWidget {
  final Key bannerKey;
  final String message;
  final FtermOverlayPalette palette;

  const _ShaderDialogErrorBanner({
    required this.bannerKey,
    required this.message,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: bannerKey,
    padding: const .symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(
      color: palette.danger.withValues(alpha: 0.12),
      borderRadius: .circular(5),
      border: .all(color: palette.danger),
    ),
    child: Text(message, style: TextStyle(color: palette.danger, fontSize: 11)),
  );
}

final class _ShaderDialogFrame extends StatelessWidget {
  final Key dialogKey;
  final String title;
  final FtermOverlayPalette palette;
  final Key cancelKey;
  final Key saveKey;
  final String saveLabel;
  final VoidCallback onSave;
  final List<Widget> children;

  const _ShaderDialogFrame({
    required this.dialogKey,
    required this.title,
    required this.palette,
    required this.cancelKey,
    required this.saveKey,
    required this.saveLabel,
    required this.onSave,
    required this.children,
  });

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const .all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Material(
          key: dialogKey,
          color: palette.surface,
          elevation: 16,
          clipBehavior: .antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: .circular(8),
            side: BorderSide(color: palette.border),
          ),
          child: DefaultTextStyle(
            style: TextStyle(
              color: palette.foreground,
              fontFamily: castPrimaryFontFamily,
              fontSize: 12,
            ),
            child: SingleChildScrollView(
              padding: const .all(14),
              child: Column(
                mainAxisSize: .min,
                crossAxisAlignment: .stretch,
                children: [
                  buildFtermOverlayHeader(
                    title: title,
                    palette: palette,
                    onClose: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(height: 10),
                  ...children,
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: .end,
                    children: [
                      BlenderButton(
                        buttonKey: cancelKey,
                        label: 'Cancel',
                        variant: .ghost,
                        palette: palette,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 6),
                      BlenderButton(
                        buttonKey: saveKey,
                        label: saveLabel,
                        variant: .primary,
                        palette: palette,
                        onPressed: onSave,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

final class _ShaderSpecDraft {
  final bool disableShaders;
  final List<String> backgroundChain;
  final List<String> foregroundChain;
  final bool overrideOpacity;
  final double opacity;

  const _ShaderSpecDraft({
    required this.disableShaders,
    required this.backgroundChain,
    required this.foregroundChain,
    required this.overrideOpacity,
    required this.opacity,
  });

  factory _ShaderSpecDraft.fromSpec(TabShaderSpec? spec) {
    if (spec == null) {
      return const _ShaderSpecDraft(
        disableShaders: false,
        backgroundChain: <String>[],
        foregroundChain: <String>[],
        overrideOpacity: false,
        opacity: _defaultOverrideOpacity,
      );
    }
    return _ShaderSpecDraft(
      disableShaders: spec.isNone,
      backgroundChain: [...spec.backgroundChain],
      foregroundChain: [...spec.foregroundChain],
      overrideOpacity: spec.backgroundOpacity != null,
      opacity: spec.backgroundOpacity ?? _defaultOverrideOpacity,
    );
  }

  _ShaderSpecDraft withDisableShaders(bool disabled) => _ShaderSpecDraft(
    disableShaders: disabled,
    backgroundChain: disabled ? const <String>[] : backgroundChain,
    foregroundChain: disabled ? const <String>[] : foregroundChain,
    overrideOpacity: overrideOpacity,
    opacity: opacity,
  );

  _ShaderSpecDraft toggleEntry(TerminalShaderStage stage, String entry) {
    final current = stage == .background ? backgroundChain : foregroundChain;
    final next = _toggleChainEntry(current, entry);
    return _ShaderSpecDraft(
      disableShaders: false,
      backgroundChain: stage == .background ? next : backgroundChain,
      foregroundChain: stage == .foreground ? next : foregroundChain,
      overrideOpacity: overrideOpacity,
      opacity: opacity,
    );
  }

  _ShaderSpecDraft withOverrideOpacity(bool enabled) => _ShaderSpecDraft(
    disableShaders: disableShaders,
    backgroundChain: backgroundChain,
    foregroundChain: foregroundChain,
    overrideOpacity: enabled,
    opacity: opacity,
  );

  _ShaderSpecDraft withOpacity(double value) => _ShaderSpecDraft(
    disableShaders: disableShaders,
    backgroundChain: backgroundChain,
    foregroundChain: foregroundChain,
    overrideOpacity: true,
    opacity: value.clamp(0.0, 1.0).toDouble(),
  );

  bool get hasSelection =>
      disableShaders ||
      backgroundChain.isNotEmpty ||
      foregroundChain.isNotEmpty;

  TabShaderSpec toSpec() => TabShaderSpec(
    backgroundChain: disableShaders ? const <String>[] : backgroundChain,
    foregroundChain: disableShaders ? const <String>[] : foregroundChain,
    backgroundOpacity: overrideOpacity ? opacity : null,
  );

  static List<String> _toggleChainEntry(List<String> chain, String entry) {
    if (chain.contains(entry)) {
      return <String>[
        for (final item in chain)
          if (item != entry) item,
      ];
    }
    if (chain.length >= TabShaderSpec.maxPassesPerStage) {
      return chain;
    }
    return <String>[...chain, entry];
  }
}

final class _TabShaderSpecEditor extends StatelessWidget {
  final _ShaderSpecDraft draft;
  final List<String> availableCustomShaders;
  final ShaderStageHintLookup? stageHintFor;
  final FtermOverlayPalette palette;
  final ValueChanged<_ShaderSpecDraft> onChanged;

  const _TabShaderSpecEditor({
    required this.draft,
    required this.availableCustomShaders,
    required this.stageHintFor,
    required this.palette,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final opacityPct = '${(draft.opacity * 100).round()}%';

    return SettingsSpacedColumn(
      spacing: 10,
      children: [
        _NoneToggleCard(
          value: draft.disableShaders,
          palette: p,
          onChanged: (next) => onChanged(draft.withDisableShaders(next)),
        ),
        _ShaderStagePicker(
          title: 'Background Shaders',
          keyPrefix: 'tab-shader-bg',
          stage: .background,
          presets: _bgShaderPresets,
          activeChain: draft.backgroundChain,
          availableCustomShaders: availableCustomShaders,
          stageHintFor: stageHintFor,
          palette: p,
          onToggle: (entry) => onChanged(draft.toggleEntry(.background, entry)),
        ),
        _ShaderStagePicker(
          title: 'Foreground Shaders',
          keyPrefix: 'tab-shader-fg',
          stage: .foreground,
          presets: _fgShaderPresets,
          activeChain: draft.foregroundChain,
          availableCustomShaders: availableCustomShaders,
          stageHintFor: stageHintFor,
          palette: p,
          onToggle: (entry) => onChanged(draft.toggleEntry(.foreground, entry)),
        ),
        Container(
          padding: const .symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: p.surfaceAlt,
            borderRadius: .circular(5),
            border: .all(color: p.border),
          ),
          child: SettingsSpacedColumn(
            spacing: 6,
            children: [
              BlenderCheckboxRow(
                label: 'Override Background Opacity',
                value: draft.overrideOpacity,
                controlKey: const ValueKey('tab-shader-opacity-toggle'),
                caption: draft.overrideOpacity
                    ? 'Applies $opacityPct opacity to matching panes'
                    : 'Auto (50% reveal for BG shaders)',
                palette: p,
                onChanged: (next) => onChanged(draft.withOverrideOpacity(next)),
              ),
              BlenderSliderRow(
                label: 'Background Opacity',
                value: draft.opacity,
                valueLabel: draft.overrideOpacity ? opacityPct : 'Auto',
                sliderKey: const ValueKey('tab-shader-opacity-slider'),
                valueKey: const ValueKey('tab-shader-opacity-value'),
                palette: p,
                onChanged: draft.overrideOpacity
                    ? (next) => onChanged(draft.withOpacity(next))
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

final class _NoneToggleCard extends StatelessWidget {
  final bool value;
  final FtermOverlayPalette palette;
  final ValueChanged<bool> onChanged;

  const _NoneToggleCard({
    required this.value,
    required this.palette,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const .symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: value ? palette.accent.withValues(alpha: 0.1) : palette.surfaceAlt,
      borderRadius: .circular(5),
      border: .all(
        color: value ? palette.accent.withValues(alpha: 0.55) : palette.border,
      ),
    ),
    child: InkWell(
      borderRadius: .circular(4),
      onTap: () => onChanged(!value),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: Checkbox(
              key: const ValueKey('tab-shader-none-toggle'),
              value: value,
              activeColor: palette.accent,
              checkColor: settingsContrastingOnColor(palette.accent),
              side: BorderSide(color: palette.border, width: 1.4),
              visualDensity: .compact,
              materialTapTargetSize: .shrinkWrap,
              onChanged: (next) => onChanged(next ?? false),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                Text(
                  'None (Disable Shaders)',
                  style: TextStyle(
                    color: palette.foreground,
                    fontSize: 11.5,
                    fontWeight: .w600,
                  ),
                ),
                Text(
                  'Clears BG/FG chains and disables workspace shaders for this target.',
                  style: TextStyle(color: palette.muted, fontSize: 10),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

final class _ShaderStagePicker extends StatelessWidget {
  final String title;
  final String keyPrefix;
  final TerminalShaderStage stage;
  final List<TerminalShaderPreset> presets;
  final List<String> activeChain;
  final List<String> availableCustomShaders;
  final ShaderStageHintLookup? stageHintFor;
  final FtermOverlayPalette palette;
  final ValueChanged<String> onToggle;

  const _ShaderStagePicker({
    required this.title,
    required this.keyPrefix,
    required this.stage,
    required this.presets,
    required this.activeChain,
    required this.availableCustomShaders,
    required this.stageHintFor,
    required this.palette,
    required this.onToggle,
  });

  bool _isRecommendedForStage(ShaderStageHint? hint) => switch (hint) {
    null || .any => true,
    .background => stage == .background,
    .foreground => stage == .foreground,
  };

  List<({String id, String label, bool isCustom, ShaderStageHint? hint})>
  _collectOptions() {
    final seen = <String>{};
    final builtIns =
        <({String id, String label, bool isCustom, ShaderStageHint? hint})>[
          for (final preset in presets)
            if (seen.add(preset.wireName))
              (
                id: preset.wireName,
                label: preset.wireName,
                isCustom: false,
                hint: null,
              ),
        ];
    final matchingCustom =
        <({String id, String label, bool isCustom, ShaderStageHint? hint})>[];
    final otherCustom =
        <({String id, String label, bool isCustom, ShaderStageHint? hint})>[];

    void addCustom(String id) {
      if (!seen.add(id)) return;
      final hint = stageHintFor?.call(id, stage);
      final item = (id: id, label: p.basename(id), isCustom: true, hint: hint);
      if (_isRecommendedForStage(hint)) {
        matchingCustom.add(item);
      } else {
        otherCustom.add(item);
      }
    }

    for (final path in availableCustomShaders) {
      addCustom(path);
    }
    for (final active in activeChain) {
      addCustom(active);
    }
    return [...builtIns, ...matchingCustom, ...otherCustom];
  }

  @override
  Widget build(BuildContext context) {
    final options = _collectOptions();
    final chainSummary = activeChain.length > 1
        ? [
            for (var i = 0; i < activeChain.length; i++)
              '${i + 1}. ${p.basename(activeChain[i])}',
          ].join(' → ')
        : null;

    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        Row(
          mainAxisAlignment: .spaceBetween,
          children: [
            Text(
              title,
              style: TextStyle(
                color: palette.foreground.withValues(alpha: 0.9),
                fontSize: 11,
                fontWeight: .w600,
              ),
            ),
            if (activeChain.isNotEmpty)
              Text(
                '${activeChain.length} selected',
                style: TextStyle(color: palette.accent, fontSize: 10),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final opt in options)
              _ShaderPickerChip(
                chipKey: ValueKey('$keyPrefix-${opt.id}'),
                hintKey: opt.hint == null
                    ? null
                    : ValueKey('$keyPrefix-stage-hint-${opt.id}'),
                label: opt.label,
                tooltip: opt.isCustom ? opt.id : opt.label,
                selected: activeChain.contains(opt.id),
                stageHint: opt.hint,
                isStageMatch: _isRecommendedForStage(opt.hint),
                palette: palette,
                onTap: () => onToggle(opt.id),
              ),
          ],
        ),
        if (chainSummary case final summary?) ...[
          const SizedBox(height: 4),
          Text(
            'Order: $summary',
            key: ValueKey('$keyPrefix-order-summary'),
            maxLines: 2,
            overflow: .ellipsis,
            style: TextStyle(
              color: palette.muted,
              fontSize: 10,
              fontFamily: castPrimaryFontFamily,
            ),
          ),
        ],
      ],
    );
  }
}

final class _ShaderPickerChip extends StatelessWidget {
  final Key chipKey;
  final Key? hintKey;
  final String label;
  final String tooltip;
  final bool selected;
  final ShaderStageHint? stageHint;
  final bool isStageMatch;
  final FtermOverlayPalette palette;
  final VoidCallback onTap;

  const _ShaderPickerChip({
    required this.chipKey,
    required this.hintKey,
    required this.label,
    required this.tooltip,
    required this.selected,
    required this.stageHint,
    required this.isStageMatch,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hintColor = isStageMatch ? palette.accent : palette.muted;
    return Tooltip(
      message: tooltip,
      child: FilterChip(
        key: chipKey,
        selected: selected,
        visualDensity: .compact,
        materialTapTargetSize: .shrinkWrap,
        backgroundColor: palette.surfaceAlt,
        selectedColor: palette.accent.withValues(alpha: 0.2),
        checkmarkColor: palette.accent,
        side: BorderSide(
          color: selected ? palette.accent : palette.border,
          width: selected ? 1.2 : 1.0,
        ),
        labelStyle: TextStyle(
          color: selected ? palette.accent : palette.foreground,
          fontSize: 11,
          fontWeight: selected ? .w600 : .w400,
        ),
        label: Row(
          mainAxisSize: .min,
          children: [
            Flexible(child: Text(label, maxLines: 1, overflow: .ellipsis)),
            if (stageHint case final hint?) ...[
              const SizedBox(width: 5),
              Container(
                key: hintKey,
                padding: const .symmetric(horizontal: 4, vertical: 0.5),
                decoration: BoxDecoration(
                  color: hintColor.withValues(alpha: 0.14),
                  borderRadius: .circular(3),
                  border: .all(color: hintColor.withValues(alpha: 0.45)),
                ),
                child: Text(
                  hint.shortLabel,
                  style: TextStyle(
                    color: hintColor,
                    fontSize: 9,
                    fontWeight: .w600,
                  ),
                ),
              ),
            ],
          ],
        ),
        onSelected: (_) => onTap(),
      ),
    );
  }
}

final class _ShaderMatchKindBadge extends StatelessWidget {
  final TabMatchKind kind;
  final FtermOverlayPalette palette;

  const _ShaderMatchKindBadge({required this.kind, required this.palette});

  @override
  Widget build(BuildContext context) {
    final label = switch (kind) {
      .exact => 'Exact',
      .glob => 'Glob',
      .regex => 'Regex',
    };
    return Container(
      key: ValueKey('auto-shader-kind-$label'),
      padding: const .symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: palette.accent.withValues(alpha: 0.16),
        borderRadius: .circular(4),
        border: .all(color: palette.accent.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: palette.accent,
          fontSize: 10.5,
          fontWeight: .w600,
        ),
      ),
    );
  }
}

final class _ShaderPatternHelpBox extends StatelessWidget {
  final FtermOverlayPalette palette;

  const _ShaderPatternHelpBox({required this.palette});

  @override
  Widget build(BuildContext context) => Container(
    padding: const .symmetric(horizontal: 9, vertical: 7),
    decoration: BoxDecoration(
      color: palette.surfaceAlt,
      borderRadius: .circular(5),
      border: .all(color: palette.border),
    ),
    child: Column(
      mainAxisSize: .min,
      crossAxisAlignment: .start,
      children: [
        Text(
          'Pattern matching (case-insensitive, \\ normalized to /):',
          style: TextStyle(
            color: palette.foreground.withValues(alpha: 0.85),
            fontSize: 10.5,
            fontWeight: .w600,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          '• Exact: Prod   • Glob: prod-*, *pwsh.exe   • Regex: .*/pwsh.exe, /^ssh\\b/',
          style: TextStyle(
            color: palette.muted,
            fontSize: 10,
            fontFamily: castPrimaryFontFamily,
          ),
        ),
      ],
    ),
  );
}
