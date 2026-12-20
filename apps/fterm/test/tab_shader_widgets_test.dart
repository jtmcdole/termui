import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/settings/auto_shader_rule_dialog.dart';
import 'package:fterm/src/ui/settings/settings_primitives.dart'
    show BlenderCheckbox, BlenderFilterChip;
import 'package:fterm/src/ui/tab_shader_menu_entry.dart';
import 'package:fterm/src/workspace/tab_shader_rules.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_flutter/termui_flutter.dart'
    show ShaderStageHint, TerminalShaderPreset, TerminalShaderStage;

FtermOverlayPalette _testPalette() =>
    FtermOverlayPalette.fromTerminalTheme(tui.TerminalColorTheme.termuiDark);

Widget _dialogHarness({
  required Future<void> Function(BuildContext context) onOpen,
}) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          key: const ValueKey('open-dialog-btn'),
          onPressed: () => onOpen(context),
          child: const Text('Open'),
        ),
      ),
    ),
  ),
);

Widget _menuHarness<T>({
  required List<PopupMenuEntry<T>> items,
  required ValueChanged<T?> onResult,
}) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          key: const ValueKey('open-menu-btn'),
          onPressed: () async {
            final res = await showMenu<T>(
              context: context,
              position: const RelativeRect.fromLTRB(40, 40, 40, 40),
              items: items,
            );
            onResult(res);
          },
          child: const Text('Menu'),
        ),
      ),
    ),
  ),
);

Future<void> _tapScrollable(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCastFonts();
  });

  group('showAutoShaderRuleDialog', () {
    testWidgets('updates live match kind badge for Exact, Glob, and Regex', (
      tester,
    ) async {
      final palette = _testPalette();
      await tester.pumpWidget(
        _dialogHarness(
          onOpen: (context) async {
            await showAutoShaderRuleDialog(context: context, palette: palette);
          },
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open-dialog-btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto-shader-rule-dialog')), findsOne);
      expect(find.text('Add Auto-Shader Rule'), findsOne);

      final field = find.byKey(const ValueKey('auto-shader-pattern-field'));
      await tester.enterText(field, 'Prod');
      await tester.pump();
      expect(find.byKey(const ValueKey('auto-shader-kind-Exact')), findsOne);

      await tester.enterText(field, 'prod-*');
      await tester.pump();
      expect(find.byKey(const ValueKey('auto-shader-kind-Glob')), findsOne);

      await tester.enterText(field, '/^ssh\\b/');
      await tester.pump();
      expect(find.byKey(const ValueKey('auto-shader-kind-Regex')), findsOne);

      await tester.enterText(field, '   ');
      await tester.pump();
      expect(
        find.byKey(const ValueKey('auto-shader-kind-Exact')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('auto-shader-kind-Glob')), findsNothing);
      expect(
        find.byKey(const ValueKey('auto-shader-kind-Regex')),
        findsNothing,
      );
    });

    testWidgets(
      'displays inline validation errors for empty, forbidden, and ReDoS regex patterns',
      (tester) async {
        final palette = _testPalette();
        TabAutoShaderRule? saved;

        await tester.pumpWidget(
          _dialogHarness(
            onOpen: (context) async {
              saved = await showAutoShaderRuleDialog(
                context: context,
                palette: palette,
              );
            },
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open-dialog-btn')));
        await tester.pumpAndSettle();

        final saveBtn = find.byKey(const ValueKey('auto-shader-dialog-save'));
        final patternField = find.byKey(
          const ValueKey('auto-shader-pattern-field'),
        );

        // Empty pattern rejected.
        await _tapScrollable(tester, saveBtn);
        expect(
          find.byKey(const ValueKey('auto-shader-dialog-error')),
          findsOne,
        );
        expect(saved, isNull);

        // Leading '#' rejected by normalizePattern.
        await tester.enterText(patternField, '#prod');
        await tester.pump();
        expect(
          find.byKey(const ValueKey('auto-shader-dialog-error')),
          findsNothing,
        );
        await _tapScrollable(tester, saveBtn);
        expect(
          find.byKey(const ValueKey('auto-shader-dialog-error')),
          findsOne,
        );

        // ReDoS nested quantifier rejected by validatePattern.
        await tester.enterText(patternField, '/(a+)+/');
        await tester.pump();
        await _tapScrollable(tester, saveBtn);
        expect(
          find.byKey(const ValueKey('auto-shader-dialog-error')),
          findsOne,
        );
        expect(find.textContaining('nested quantifiers'), findsOne);
        expect(saved, isNull);

        // Valid pattern saves cleanly.
        await tester.enterText(patternField, 'prod-*');
        await tester.pump();
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-crt_lottes')),
        );
        await _tapScrollable(tester, saveBtn);
        expect(saved, isNotNull);
        expect(saved!.pattern, equals('prod-*'));
        expect(saved!.spec.foregroundChain, equals(<String>['crt_lottes']));
      },
    );

    testWidgets(
      'supports multi-pass BG+FG selection, custom stage hints, and opacity slider round-trip',
      (tester) async {
        final palette = _testPalette();
        TabAutoShaderRule? saved;

        const customBg = '/shaders/nebula_bg.glsl';
        const customFg = '/shaders/vignette_fg.glsl';
        ShaderStageHint? stageHint(String entry, TerminalShaderStage stage) =>
            switch (entry) {
              customBg => .background,
              customFg => .foreground,
              _ => null,
            };

        await tester.pumpWidget(
          _dialogHarness(
            onOpen: (context) async {
              saved = await showAutoShaderRuleDialog(
                context: context,
                palette: palette,
                availableCustomShaders: const <String>[customFg, customBg],
                stageHintFor: stageHint,
                initialPattern: '*deploy*',
              );
            },
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open-dialog-btn')));
        await tester.pumpAndSettle();

        // Stage hint badges render for custom shaders.
        expect(
          find.byKey(const ValueKey('tab-shader-bg-stage-hint-$customBg')),
          findsOne,
        );
        expect(
          find.byKey(const ValueKey('tab-shader-fg-stage-hint-$customFg')),
          findsOne,
        );

        // Select multi-pass BG and FG chains.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-bg-wallpaper_wave')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-bg-$customBg')),
        );
        expect(
          find.byKey(const ValueKey('tab-shader-bg-order-summary')),
          findsOne,
        );

        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-cursor_glow')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-retro_phosphor')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-$customFg')),
        );
        expect(
          find.byKey(const ValueKey('tab-shader-fg-order-summary')),
          findsOne,
        );

        // Opacity slider starts disabled with 'Auto' label.
        final sliderFinder = find.byKey(
          const ValueKey('tab-shader-opacity-slider'),
        );
        expect(tester.widget<Slider>(sliderFinder).onChanged, isNull);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-shader-opacity-value')),
              )
              .data,
          equals('Auto'),
        );

        // Enable opacity override and set slider to 75%.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-opacity-toggle')),
        );
        final enabledSlider = tester.widget<Slider>(sliderFinder);
        expect(enabledSlider.onChanged, isNotNull);
        enabledSlider.onChanged!(0.75);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-shader-opacity-value')),
              )
              .data,
          equals('75%'),
        );

        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('auto-shader-dialog-save')),
        );

        expect(saved, isNotNull);
        expect(saved!.pattern, equals('*deploy*'));
        expect(
          saved!.spec.backgroundChain,
          equals(<String>['wallpaper_wave', customBg]),
        );
        expect(
          saved!.spec.foregroundChain,
          equals(<String>['cursor_glow', 'retro_phosphor', customFg]),
        );
        expect(saved!.spec.backgroundOpacity, closeTo(0.75, 1e-6));
      },
    );

    testWidgets(
      'None toggle clears selected BG/FG chains and picking a chip re-enables shaders',
      (tester) async {
        final palette = _testPalette();
        TabAutoShaderRule? saved;

        await tester.pumpWidget(
          _dialogHarness(
            onOpen: (context) async {
              saved = await showAutoShaderRuleDialog(
                context: context,
                palette: palette,
                initialPattern: 'clean-tab',
                initialSpec: TabShaderSpec(
                  backgroundChain: const <String>['wallpaper_wave'],
                  foregroundChain: const <String>['crt_lottes'],
                ),
              );
            },
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open-dialog-btn')));
        await tester.pumpAndSettle();

        final noneCheckbox = find.byKey(
          const ValueKey('tab-shader-none-toggle'),
        );
        expect(tester.widget<BlenderCheckbox>(noneCheckbox).value, isFalse);

        // Toggle None ON -> clears both chains.
        await _tapScrollable(tester, noneCheckbox);
        expect(tester.widget<BlenderCheckbox>(noneCheckbox).value, isTrue);
        expect(
          tester
              .widget<BlenderFilterChip>(
                find.byKey(const ValueKey('tab-shader-bg-wallpaper_wave')),
              )
              .selected,
          isFalse,
        );
        expect(
          tester
              .widget<BlenderFilterChip>(
                find.byKey(const ValueKey('tab-shader-fg-crt_lottes')),
              )
              .selected,
          isFalse,
        );

        // Selecting a chip automatically clears None toggle.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-phosphor_glow')),
        );
        expect(tester.widget<BlenderCheckbox>(noneCheckbox).value, isFalse);

        // Toggle None back ON and save -> TabShaderSpec.none.
        await _tapScrollable(tester, noneCheckbox);
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('auto-shader-dialog-save')),
        );
        expect(saved, isNotNull);
        expect(saved!.pattern, equals('clean-tab'));
        expect(saved!.spec, equals(TabShaderSpec.none));
        expect(saved!.spec.isNone, isTrue);
      },
    );

    testWidgets(
      'edits existing rule, preserves None initial state, and stays overflow-free at 520x480',
      (tester) async {
        tester.view.physicalSize = const Size(520, 480);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final palette = _testPalette();
        TabAutoShaderRule? saved;

        await tester.pumpWidget(
          _dialogHarness(
            onOpen: (context) async {
              saved = await showAutoShaderRuleDialog(
                context: context,
                palette: palette,
                availableCustomShaders: const <String>[
                  '/very/long/path/to/custom_shader_effect_one.glsl',
                  '/very/long/path/to/custom_shader_effect_two.glsl',
                ],
                existingRule: const TabAutoShaderRule(
                  pattern: 'vim*',
                  spec: TabShaderSpec.none,
                ),
              );
            },
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open-dialog-btn')));
        await tester.pumpAndSettle();

        expect(find.text('Edit Auto-Shader Rule'), findsOne);
        expect(find.text('Update Rule'), findsOne);
        expect(
          tester
              .widget<BlenderCheckbox>(
                find.byKey(const ValueKey('tab-shader-none-toggle')),
              )
              .value,
          isTrue,
        );
        expect(tester.takeException(), isNull);

        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('auto-shader-dialog-cancel')),
        );
        expect(saved, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'rejects saving when None is unchecked and zero shaders are selected, even with opacity override',
      (tester) async {
        final palette = _testPalette();
        TabAutoShaderRule? saved;

        await tester.pumpWidget(
          _dialogHarness(
            onOpen: (context) async {
              saved = await showAutoShaderRuleDialog(
                context: context,
                palette: palette,
                initialPattern: 'prod-*',
              );
            },
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open-dialog-btn')));
        await tester.pumpAndSettle();

        final saveBtn = find.byKey(const ValueKey('auto-shader-dialog-save'));
        expect(
          tester
              .widget<BlenderCheckbox>(
                find.byKey(const ValueKey('tab-shader-none-toggle')),
              )
              .value,
          isFalse,
        );

        // Saving with None unchecked and zero shaders must stay open and show error.
        await _tapScrollable(tester, saveBtn);
        expect(find.byKey(const ValueKey('auto-shader-rule-dialog')), findsOne);
        expect(saved, isNull);
        expect(
          find.byKey(const ValueKey('auto-shader-dialog-error')),
          findsOne,
        );
        expect(
          find.text(
            'Select at least one shader, or enable None (Disable Shaders).',
          ),
          findsOne,
        );

        // Even with opacity override toggled on, zero shaders with None unchecked is rejected.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-opacity-toggle')),
        );
        await _tapScrollable(tester, saveBtn);
        expect(find.byKey(const ValueKey('auto-shader-rule-dialog')), findsOne);
        expect(saved, isNull);
        expect(
          find.byKey(const ValueKey('auto-shader-dialog-error')),
          findsOne,
        );
        expect(
          find.text(
            'Select at least one shader, or enable None (Disable Shaders).',
          ),
          findsOne,
        );

        // Picking a shader clears the error and allows saving cleanly.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-crt_lottes')),
        );
        expect(
          find.byKey(const ValueKey('auto-shader-dialog-error')),
          findsNothing,
        );
        await _tapScrollable(tester, saveBtn);
        expect(saved, isNotNull);
        expect(saved!.pattern, equals('prod-*'));
        expect(saved!.spec.foregroundChain, equals(<String>['crt_lottes']));
        expect(saved!.spec.backgroundOpacity, closeTo(0.5, 1e-6));
      },
    );
  });

  group('showPinTabShaderDialog', () {
    testWidgets(
      'edits initial pinned spec, clears opacity override, and renders without pattern field',
      (tester) async {
        final palette = _testPalette();
        TabShaderSpec? pinned;

        await tester.pumpWidget(
          _dialogHarness(
            onOpen: (context) async {
              pinned = await showPinTabShaderDialog(
                context: context,
                palette: palette,
                tabTitle: 'prod-api',
                initialSpec: TabShaderSpec(
                  backgroundChain: const <String>['wallpaper_wave'],
                  foregroundChain: const <String>['crt_lottes'],
                  backgroundOpacity: 0.8,
                ),
              );
            },
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open-dialog-btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('pin-tab-shader-dialog')), findsOne);
        expect(find.text('Pin Tab Shader — prod-api'), findsOne);
        expect(
          find.byKey(const ValueKey('auto-shader-pattern-field')),
          findsNothing,
        );

        // Initial opacity override is active at 80%.
        final opacityToggle = find.byKey(
          const ValueKey('tab-shader-opacity-toggle'),
        );
        expect(tester.widget<BlenderCheckbox>(opacityToggle).value, isTrue);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-shader-opacity-value')),
              )
              .data,
          equals('80%'),
        );

        // Clear opacity override and add scanline_overlay to FG chain.
        await _tapScrollable(tester, opacityToggle);
        expect(tester.widget<BlenderCheckbox>(opacityToggle).value, isFalse);
        expect(
          tester
              .widget<Slider>(
                find.byKey(const ValueKey('tab-shader-opacity-slider')),
              )
              .onChanged,
          isNull,
        );

        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-scanline_overlay')),
        );
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('pin-shader-dialog-save')),
        );

        expect(pinned, isNotNull);
        expect(pinned!.backgroundChain, equals(<String>['wallpaper_wave']));
        expect(
          pinned!.foregroundChain,
          equals(<String>['crt_lottes', 'scanline_overlay']),
        );
        expect(pinned!.backgroundOpacity, isNull);
      },
    );

    testWidgets('supports pinning None and stays overflow-free at 520x480', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(520, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final palette = _testPalette();
      TabShaderSpec? pinned;

      await tester.pumpWidget(
        _dialogHarness(
          onOpen: (context) async {
            pinned = await showPinTabShaderDialog(
              context: context,
              palette: palette,
              initialSpec: TabShaderSpec(
                foregroundChain: const <String>['cursor_glow'],
              ),
            );
          },
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open-dialog-btn')));
      await tester.pumpAndSettle();

      await _tapScrollable(
        tester,
        find.byKey(const ValueKey('tab-shader-none-toggle')),
      );
      await _tapScrollable(
        tester,
        find.byKey(const ValueKey('pin-shader-dialog-save')),
      );

      expect(pinned, equals(TabShaderSpec.none));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'rejects applying when None is unchecked and zero shaders are selected',
      (tester) async {
        final palette = _testPalette();
        TabShaderSpec? pinned;

        await tester.pumpWidget(
          _dialogHarness(
            onOpen: (context) async {
              pinned = await showPinTabShaderDialog(
                context: context,
                palette: palette,
                tabTitle: 'shell',
              );
            },
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open-dialog-btn')));
        await tester.pumpAndSettle();

        final saveBtn = find.byKey(const ValueKey('pin-shader-dialog-save'));
        expect(
          tester
              .widget<BlenderCheckbox>(
                find.byKey(const ValueKey('tab-shader-none-toggle')),
              )
              .value,
          isFalse,
        );

        // Applying with None unchecked and zero shaders must stay open and show error.
        await _tapScrollable(tester, saveBtn);
        expect(find.byKey(const ValueKey('pin-tab-shader-dialog')), findsOne);
        expect(pinned, isNull);
        expect(find.byKey(const ValueKey('pin-shader-dialog-error')), findsOne);
        expect(
          find.text(
            'Select at least one shader, or enable None (Disable Shaders).',
          ),
          findsOne,
        );

        // Toggling opacity override alone still must not pop TabShaderSpec.none.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-opacity-toggle')),
        );
        await _tapScrollable(tester, saveBtn);
        expect(find.byKey(const ValueKey('pin-tab-shader-dialog')), findsOne);
        expect(pinned, isNull);
        expect(find.byKey(const ValueKey('pin-shader-dialog-error')), findsOne);

        // Enabling None clears the error and allows applying explicitly.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-none-toggle')),
        );
        expect(
          find.byKey(const ValueKey('pin-shader-dialog-error')),
          findsNothing,
        );
        await _tapScrollable(tester, saveBtn);
        expect(pinned, isNotNull);
        expect(pinned!.isNone, isTrue);
        expect(pinned!.backgroundOpacity, closeTo(0.5, 1e-6));

        // Deselecting the last active shader chip also triggers validation.
        pinned = null;
        await tester.pumpWidget(
          _dialogHarness(
            onOpen: (context) async {
              pinned = await showPinTabShaderDialog(
                context: context,
                palette: palette,
                initialSpec: TabShaderSpec(
                  foregroundChain: const <String>['cursor_glow'],
                ),
              );
            },
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open-dialog-btn')));
        await tester.pumpAndSettle();

        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-shader-fg-cursor_glow')),
        );
        await _tapScrollable(tester, saveBtn);
        expect(find.byKey(const ValueKey('pin-tab-shader-dialog')), findsOne);
        expect(pinned, isNull);
        expect(find.byKey(const ValueKey('pin-shader-dialog-error')), findsOne);
        expect(
          find.text(
            'Select at least one shader, or enable None (Disable Shaders).',
          ),
          findsOne,
        );
      },
    );
  });

  group('TabShaderMenuEntry', () {
    Future<void> openMenuWith(
      WidgetTester tester, {
      required TabShaderMenuEntry<String> entry,
      required ValueChanged<String?> onResult,
    }) async {
      await tester.pumpWidget(
        _menuHarness<String>(
          items: <PopupMenuEntry<String>>[entry],
          onResult: onResult,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open-menu-btn')));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'renders exact status labels for Workspace Default, None, Pinned, Auto, and Mixed (Auto)',
      (tester) async {
        final palette = _testPalette();
        final cases =
            <
              ({
                TabShaderSource source,
                String? label,
                bool isMixedAuto,
                String expected,
              })
            >[
              (
                source: .workspaceDefault,
                label: null,
                isMixedAuto: false,
                expected: 'Workspace Default',
              ),
              (
                source: .autoSuppressed,
                label: null,
                isMixedAuto: false,
                expected: 'Workspace Default',
              ),
              (
                source: .pinnedNone,
                label: null,
                isMixedAuto: false,
                expected: 'None',
              ),
              (
                source: .pinned,
                label: 'crt_lottes',
                isMixedAuto: false,
                expected: 'crt_lottes',
              ),
              (
                source: .autoRule,
                label: 'retro_phosphor',
                isMixedAuto: false,
                expected: 'retro_phosphor (Auto)',
              ),
              (
                source: .autoRule,
                label: 'retro_phosphor (Auto)',
                isMixedAuto: false,
                expected: 'retro_phosphor (Auto)',
              ),
              (
                source: .autoRule,
                label: null,
                isMixedAuto: true,
                expected: 'Mixed (Auto)',
              ),
            ];

        for (final c in cases) {
          await openMenuWith(
            tester,
            entry: TabShaderMenuEntry<String>(
              palette: palette,
              initialState: TabShaderMenuSnapshot(
                source: c.source,
                activeShaderLabel: c.label,
                isMixedAuto: c.isMixedAuto,
              ),
              clearValue: 'clear',
              noneValue: 'none',
            ),
            onResult: (_) {},
          );

          final statusText = tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data;
          expect(statusText, equals(c.expected));

          // Dismiss menu before next case.
          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'shows only selected pills (no unselected preset wall or More… chip), Reset to Auto-Shader tooltip, and searches all custom shaders without cap',
      (tester) async {
        final palette = _testPalette();
        final customPaths = <String>[
          for (var i = 1; i <= 6; i++) '/shaders/custom_$i.glsl',
        ];
        final specs = <TabShaderSpec>[];

        await openMenuWith(
          tester,
          entry: TabShaderMenuEntry<String>(
            palette: palette,
            initialState: TabShaderMenuSnapshot(
              source: .pinned,
              activeShaderLabel: 'crt_lottes',
              activeSpec: TabShaderSpec(
                foregroundChain: const <String>['crt_lottes'],
              ),
              clearResetsToAuto: true,
            ),
            customShaders: customPaths,
            stageHintFor: (entry, _) =>
                entry.endsWith('custom_6.glsl') ? .background : .foreground,
            onSpecChanged: specs.add,
            clearValue: 'clear',
            noneValue: 'none',
          ),
          onResult: (_) {},
        );

        final clearTooltip = tester.widget<Tooltip>(
          find.ancestor(
            of: find.byKey(const ValueKey('tab-menu-shader-clear')),
            matching: find.byType(Tooltip),
          ),
        );
        expect(clearTooltip.message, equals('Reset to Auto-Shader'));

        // Only the selected shader renders as a pill; unselected presets,
        // custom shaders, and the removed More… chip are absent.
        expect(
          find.byKey(const ValueKey('tab-menu-shader-pill-crt_lottes')),
          findsOne,
        );
        expect(
          find.byKey(const ValueKey('tab-menu-shader-pill-wallpaper_wave')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('tab-menu-shader-more')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('tab-menu-shader-search-results')),
          findsNothing,
        );

        // Search exposes custom shaders beyond the old 4-file cap (e.g. #6)
        // and excludes already-selected crt_lottes.
        final searchField = find.byKey(
          const ValueKey('tab-menu-shader-search'),
        );
        await tester.enterText(searchField, 'custom_6');
        await tester.pumpAndSettle();

        final custom6Option = find.byKey(
          const ValueKey('tab-menu-shader-option-/shaders/custom_6.glsl'),
        );
        expect(custom6Option, findsOne);
        expect(
          find.descendant(of: custom6Option, matching: find.text('BG')),
          findsOne,
        );

        // Tapping the suggestion adds it live in place without closing menu.
        await tester.tap(custom6Option);
        await tester.pumpAndSettle();

        expect(specs, hasLength(1));
        expect(
          specs.last.backgroundChain,
          equals(<String>['/shaders/custom_6.glsl']),
        );
        expect(specs.last.foregroundChain, equals(<String>['crt_lottes']));
        expect(searchField, findsOne);
        expect(
          find.byKey(
            const ValueKey('tab-menu-shader-pill-/shaders/custom_6.glsl'),
          ),
          findsOne,
        );
        expect(tester.widget<TextField>(searchField).controller!.text, isEmpty);

        // Already-selected crt_lottes is filtered out of search results.
        await tester.enterText(searchField, 'crt_lottes');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('tab-menu-shader-search-empty')),
          findsOne,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'supports Enter-to-add, button and drag reordering within a stage, × removal (clearing on last), opacity preservation, and 520x480 overflow safety',
      (tester) async {
        tester.view.physicalSize = const Size(520, 480);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final palette = _testPalette();
        final specs = <TabShaderSpec>[];
        var clearedCount = 0;

        await openMenuWith(
          tester,
          entry: TabShaderMenuEntry<String>(
            palette: palette,
            initialState: TabShaderMenuSnapshot(
              source: .pinned,
              activeSpec: TabShaderSpec(
                foregroundChain: const <String>['crt_lottes'],
                backgroundOpacity: 0.72,
              ),
            ),
            customShaders: const <String>[
              '/very/long/path/to/custom_shader_effect_one.glsl',
            ],
            onSpecChanged: specs.add,
            onClearSpec: () => clearedCount += 1,
            clearValue: 'clear',
            noneValue: 'none',
          ),
          onResult: (_) {},
        );

        final searchField = find.byKey(
          const ValueKey('tab-menu-shader-search'),
        );

        // Enter adds top matching preset live without closing menu.
        await tester.enterText(searchField, 'cursor');
        await tester.pumpAndSettle();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        expect(specs, hasLength(1));
        expect(
          specs.last.foregroundChain,
          equals(<String>['crt_lottes', 'cursor_glow']),
        );
        expect(specs.last.backgroundOpacity, closeTo(0.72, 1e-6));
        expect(
          find.byKey(const ValueKey('tab-menu-shader-pill-cursor_glow')),
          findsOne,
        );

        // Add a third FG shader (long custom path) via Enter.
        await tester.enterText(searchField, 'custom_shader_effect_one');
        await tester.pumpAndSettle();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        const longCustom = '/very/long/path/to/custom_shader_effect_one.glsl';
        expect(
          specs.last.foregroundChain,
          equals(<String>['crt_lottes', 'cursor_glow', longCustom]),
        );
        expect(tester.takeException(), isNull);

        // Reorder via ↑ button: move cursor_glow before crt_lottes.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-move-up-cursor_glow')),
        );
        expect(
          specs.last.foregroundChain,
          equals(<String>['cursor_glow', 'crt_lottes', longCustom]),
        );

        // Reorder via ↓ button: move cursor_glow back after crt_lottes.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-move-down-cursor_glow')),
        );
        expect(
          specs.last.foregroundChain,
          equals(<String>['crt_lottes', 'cursor_glow', longCustom]),
        );

        // Reorder via drag-and-drop: drag longCustom onto crt_lottes.
        final dragStart = tester.getCenter(
          find.byKey(const ValueKey('tab-menu-shader-pill-$longCustom')),
        );
        final dragEnd = tester.getCenter(
          find.byKey(const ValueKey('tab-menu-shader-pill-crt_lottes')),
        );
        await tester.dragFrom(dragStart, dragEnd - dragStart);
        await tester.pumpAndSettle();

        expect(
          specs.last.foregroundChain,
          equals(<String>[longCustom, 'crt_lottes', 'cursor_glow']),
        );
        expect(specs.last.backgroundOpacity, closeTo(0.72, 1e-6));

        // Remove shaders one by one via ×; removing the last invokes onClearSpec.
        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-remove-$longCustom')),
        );
        expect(
          specs.last.foregroundChain,
          equals(<String>['crt_lottes', 'cursor_glow']),
        );
        expect(clearedCount, equals(0));

        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-remove-cursor_glow')),
        );
        expect(specs.last.foregroundChain, equals(<String>['crt_lottes']));
        expect(clearedCount, equals(0));

        await _tapScrollable(
          tester,
          find.byKey(const ValueKey('tab-menu-shader-remove-crt_lottes')),
        );
        expect(clearedCount, equals(1));
        expect(
          find.byKey(const ValueKey('tab-menu-shader-pill-crt_lottes')),
          findsNothing,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('tab-menu-shader-status')),
              )
              .data,
          equals('Workspace Default'),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'emits clearValue and noneValue on Default and None (Off) chip tap',
      (tester) async {
        final palette = _testPalette();

        Future<String?> tapChip(Key chipKey) async {
          String? picked;
          await openMenuWith(
            tester,
            entry: TabShaderMenuEntry<String>(
              palette: palette,
              presets: const <TerminalShaderPreset>[.wallpaperWave, .crtLottes],
              clearValue: 'clear',
              noneValue: 'none',
            ),
            onResult: (value) => picked = value,
          );
          await tester.tap(find.byKey(chipKey));
          await tester.pumpAndSettle();
          return picked;
        }

        expect(
          await tapChip(const ValueKey('tab-menu-shader-clear')),
          equals('clear'),
        );
        expect(
          await tapChip(const ValueKey('tab-menu-shader-none')),
          equals('none'),
        );
      },
    );

    testWidgets(
      'empty-query search suggestion stays mounted across pointerDown and adds shader on pointerUp (desktop TapRegion)',
      variant: TargetPlatformVariant.desktop(),
      (tester) async {
        final palette = _testPalette();
        final specs = <TabShaderSpec>[];

        await openMenuWith(
          tester,
          entry: TabShaderMenuEntry<String>(
            palette: palette,
            presets: const <TerminalShaderPreset>[.wallpaperWave, .crtLottes],
            onSpecChanged: specs.add,
            clearValue: 'clear',
            noneValue: 'none',
          ),
          onResult: (_) {},
        );

        final searchField = find.byKey(
          const ValueKey('tab-menu-shader-search'),
        );
        await tester.tap(searchField);
        await tester.pumpAndSettle();

        final resultsList = find.byKey(
          const ValueKey('tab-menu-shader-search-results'),
        );
        final crtOption = find.byKey(
          const ValueKey('tab-menu-shader-option-crt_lottes'),
        );
        expect(resultsList, findsOne);
        expect(crtOption, findsOne);

        // Simulate realistic desktop mouse click: pointerDown -> frame pump ->
        // pointerUp. Before the TapRegion groupId fix, TextField's default
        // onTapOutside unfocuses on pointerDown and unmounts the results list
        // before pointerUp can trigger InkWell.onTap.
        final gesture = await tester.startGesture(tester.getCenter(crtOption));
        await tester.pump();
        expect(
          resultsList,
          findsOne,
          reason: 'PointerDown on a suggestion must not dismiss the list',
        );
        expect(crtOption, findsOne);

        await gesture.up();
        await tester.pumpAndSettle();

        expect(specs, hasLength(1));
        expect(specs.last.foregroundChain, equals(<String>['crt_lottes']));
        expect(
          find.byKey(const ValueKey('tab-menu-shader-pill-crt_lottes')),
          findsOne,
        );
        // Multi-add UX: search stays focused so the user can pick another
        // shader from the unfiltered list without re-focusing the field.
        expect(resultsList, findsOne);
        final waveOption = find.byKey(
          const ValueKey('tab-menu-shader-option-wallpaper_wave'),
        );
        expect(waveOption, findsOne);
        final secondGesture = await tester.startGesture(
          tester.getCenter(waveOption),
        );
        await tester.pump();
        expect(waveOption, findsOne);
        await secondGesture.up();
        await tester.pumpAndSettle();

        expect(specs, hasLength(2));
        expect(specs.last.backgroundChain, equals(<String>['wallpaper_wave']));
        expect(specs.last.foregroundChain, equals(<String>['crt_lottes']));

        // Clicking outside the search field and results list (e.g. header row)
        // unfocuses the search field and collapses the suggestion list cleanly.
        final headerStatus = find.byKey(
          const ValueKey('tab-menu-shader-status'),
        );
        final outsideGesture = await tester.startGesture(
          tester.getCenter(headerStatus),
        );
        await tester.pump();
        await outsideGesture.up();
        await tester.pumpAndSettle();

        expect(resultsList, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
