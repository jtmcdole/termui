import 'package:material_ui/material_ui.dart';

import '../../font_loader.dart';
import '../../workspace/tab_color_palette.dart';
import '../fterm_overlays.dart';
import 'blender_color_picker.dart';
import 'settings_primitives.dart';

/// Opens the Blender-styled modal dialog to create or edit a [TabAutoColorRule],
/// offering helpful pattern matching examples, clickable swatches from
/// [colorPalette], and the full [BlenderColorPicker] wheel + Alpha controls.
Future<TabAutoColorRule?> showAutoColorRuleDialog({
  required BuildContext context,
  required FtermOverlayPalette palette,
  required TabColorPalette colorPalette,
  TabAutoColorRule? existingRule,
  String? initialPattern,
  String? initialColorRef,
}) => showGeneralDialog<TabAutoColorRule>(
  context: context,
  barrierDismissible: true,
  barrierLabel: 'Auto-Color Rule',
  barrierColor: const Color(0x99000000),
  transitionDuration: const Duration(milliseconds: 140),
  pageBuilder: (_, _, _) => _AutoColorRuleDialog(
    palette: palette,
    colorPalette: colorPalette,
    existingRule: existingRule,
    initialPattern: initialPattern,
    initialColorRef: initialColorRef,
  ),
  transitionBuilder: (_, animation, _, child) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
        child: child,
      ),
    );
  },
);

final class _AutoColorRuleDialog extends StatefulWidget {
  final FtermOverlayPalette palette;
  final TabColorPalette colorPalette;
  final TabAutoColorRule? existingRule;
  final String? initialPattern;
  final String? initialColorRef;

  const _AutoColorRuleDialog({
    required this.palette,
    required this.colorPalette,
    this.existingRule,
    this.initialPattern,
    this.initialColorRef,
  });

  @override
  State<_AutoColorRuleDialog> createState() => _AutoColorRuleDialogState();
}

final class _AutoColorRuleDialogState extends State<_AutoColorRuleDialog> {
  late final TextEditingController _patternCtrl;
  String? _linkedPaletteName;
  late int _argb;
  String? _error;

  bool get _isEditing => widget.existingRule != null;

  @override
  void initState() {
    super.initState();
    _patternCtrl = TextEditingController(
      text: widget.existingRule?.pattern ?? widget.initialPattern ?? '',
    );
    _initColorSelection();
  }

  void _initColorSelection() {
    final colorRef = widget.existingRule?.colorRef ?? widget.initialColorRef;
    if (colorRef != null) {
      if (colorRef.startsWith('#')) {
        final hex = TabColorPalette.tryParseHexColor(colorRef);
        if (hex != null) {
          _linkedPaletteName = null;
          _argb = hex;
          return;
        }
      } else {
        final matched = widget.colorPalette.findByName(colorRef);
        if (matched != null) {
          _linkedPaletteName = matched.name;
          _argb = matched.argb;
          return;
        }
      }
    }
    if (widget.colorPalette.entries.isNotEmpty) {
      final first = widget.colorPalette.entries.first;
      _linkedPaletteName = first.name;
      _argb = first.argb;
    } else {
      _linkedPaletteName = null;
      _argb = TabColorPalette.defaultEntries.first.argb;
    }
  }

  @override
  void dispose() {
    _patternCtrl.dispose();
    super.dispose();
  }

  void _selectPaletteEntry(TabColorEntry entry) {
    setState(() {
      _linkedPaletteName = entry.name;
      _argb = entry.argb;
    });
  }

  void _onWheelColorChanged(int nextArgb) {
    setState(() {
      _argb = nextArgb;
      final linked = _linkedPaletteName != null
          ? widget.colorPalette.findByName(_linkedPaletteName!)
          : null;
      if (linked == null || linked.argb != nextArgb) {
        _linkedPaletteName = null;
      }
    });
  }

  void _submit() {
    final cleanPattern = TabAutoColorRules.normalizePattern(_patternCtrl.text);
    if (cleanPattern == null) {
      setState(
        () => _error =
            'Enter a tab title or pattern (no leading # or =, max '
            '${TabAutoColorRule.maxPatternLength} chars).',
      );
      return;
    }
    try {
      TabAutoColorRules.validatePattern(cleanPattern);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    final colorRef =
        _linkedPaletteName ?? TabColorPalette.formatHexColor(_argb);
    Navigator.of(context)
        .pop(TabAutoColorRule(pattern: cleanPattern, colorRef: colorRef));
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final trimmedPattern = _patternCtrl.text.trim();
    final matchKind = trimmedPattern.isEmpty
        ? null
        : TabAutoColorRules.classifyPattern(trimmedPattern);

    return Center(
      child: Padding(
        padding: const .all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Material(
            key: const ValueKey('auto-color-rule-dialog'),
            color: p.surface,
            elevation: 16,
            clipBehavior: .antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: .circular(8),
              side: BorderSide(color: p.border),
            ),
            child: DefaultTextStyle(
              style: TextStyle(
                color: p.foreground,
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
                      title: _isEditing
                          ? 'Edit Auto-Color Rule'
                          : 'Add Auto-Color Rule',
                      palette: p,
                      onClose: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('auto-rule-pattern-field'),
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
                          _MatchKindBadge(kind: matchKind, palette: p),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    _PatternHelpBox(palette: p),
                    const SizedBox(height: 12),
                    _DialogPaletteRow(
                      entries: widget.colorPalette.entries,
                      selectedName: _linkedPaletteName,
                      customHex: _linkedPaletteName == null
                          ? TabColorPalette.formatHexColor(_argb)
                          : null,
                      palette: p,
                      onSelect: _selectPaletteEntry,
                    ),
                    const SizedBox(height: 10),
                    BlenderColorPicker(
                      argb: _argb,
                      palette: p,
                      onChanged: _onWheelColorChanged,
                    ),
                    if (_error case final err?) ...[
                      const SizedBox(height: 8),
                      Container(
                        key: const ValueKey('auto-rule-dialog-error'),
                        padding: const .symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: p.danger.withValues(alpha: 0.12),
                          borderRadius: .circular(5),
                          border: .all(color: p.danger),
                        ),
                        child: Text(
                          err,
                          style: TextStyle(color: p.danger, fontSize: 11),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: .end,
                      children: [
                        BlenderButton(
                          buttonKey: const ValueKey('auto-rule-dialog-cancel'),
                          label: 'Cancel',
                          variant: .ghost,
                          palette: p,
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        const SizedBox(width: 6),
                        BlenderButton(
                          buttonKey: const ValueKey('auto-rule-dialog-save'),
                          label: _isEditing ? 'Update Rule' : 'Add Rule',
                          variant: .primary,
                          palette: p,
                          onPressed: _submit,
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
}

final class _MatchKindBadge extends StatelessWidget {
  final TabColorMatchKind kind;
  final FtermOverlayPalette palette;

  const _MatchKindBadge({required this.kind, required this.palette});

  @override
  Widget build(BuildContext context) {
    final label = switch (kind) {
      .exact => 'Exact',
      .glob => 'Glob',
      .regex => 'Regex',
    };
    return Container(
      key: ValueKey('auto-rule-kind-$label'),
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

final class _PatternHelpBox extends StatelessWidget {
  final FtermOverlayPalette palette;

  const _PatternHelpBox({required this.palette});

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

final class _DialogPaletteRow extends StatelessWidget {
  final List<TabColorEntry> entries;
  final String? selectedName;
  final String? customHex;
  final FtermOverlayPalette palette;
  final ValueChanged<TabColorEntry> onSelect;

  const _DialogPaletteRow({
    required this.entries,
    required this.selectedName,
    required this.customHex,
    required this.palette,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: .min,
    crossAxisAlignment: .stretch,
    children: [
      Row(
        mainAxisAlignment: .spaceBetween,
        children: [
          Text(
            'Pick from Palette or Customize',
            style: TextStyle(
              color: palette.foreground.withValues(alpha: 0.9),
              fontSize: 11,
              fontWeight: .w600,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              selectedName != null
                  ? 'Palette: $selectedName'
                  : 'Custom: ${customHex ?? ''}',
              key: const ValueKey('auto-rule-selected-color-label'),
              maxLines: 1,
              overflow: .ellipsis,
              textAlign: .right,
              style: TextStyle(
                color: palette.accent,
                fontSize: 10.5,
                fontFamily: castPrimaryFontFamily,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final entry in entries)
            _DialogSwatchButton(
              entry: entry,
              selected:
                  selectedName != null &&
                  selectedName!.toLowerCase() == entry.name.toLowerCase(),
              borderColor: palette.border,
              onTap: () => onSelect(entry),
            ),
        ],
      ),
    ],
  );
}

final class _DialogSwatchButton extends StatelessWidget {
  final TabColorEntry entry;
  final bool selected;
  final Color borderColor;
  final VoidCallback onTap;

  const _DialogSwatchButton({
    required this.entry,
    required this.selected,
    required this.borderColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final checkColor = settingsContrastingOnColor(Color(entry.argb));
    return Tooltip(
      message: '${entry.name} (${entry.hex})',
      child: InkWell(
        key: ValueKey('auto-rule-palette-${entry.name}'),
        borderRadius: .circular(11),
        onTap: onTap,
        child: ColorSwatchPreview(
          color: Color(entry.argb),
          borderColor: selected ? checkColor : borderColor,
          size: 22,
          borderRadius: 11,
          child: selected
              ? Center(child: Icon(Icons.check, size: 13, color: checkColor))
              : null,
        ),
      ),
    );
  }
}
