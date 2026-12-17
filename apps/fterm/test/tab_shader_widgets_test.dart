import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/font_loader.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/settings/auto_shader_rule_dialog.dart';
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
        expect(tester.widget<Checkbox>(noneCheckbox).value, isFalse);

        // Toggle None ON -> clears both chains.
        await _tapScrollable(tester, noneCheckbox);
        expect(tester.widget<Checkbox>(noneCheckbox).value, isTrue);
        expect(
          tester
              .widget<FilterChip>(
                find.byKey(const ValueKey('tab-shader-bg-wallpaper_wave')),
              )
              .selected,
          isFalse,
        );
        expect(
          tester
              .widget<FilterChip>(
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
        expect(tester.widget<Checkbox>(noneCheckbox).value, isFalse);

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
              .widget<Checkbox>(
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
              .widget<Checkbox>(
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
        expect(tester.widget<Checkbox>(opacityToggle).value, isTrue);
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
        expect(tester.widget<Checkbox>(opacityToggle).value, isFalse);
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
              .widget<Checkbox>(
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
              source: c.source,
              activeShaderLabel: c.label,
              isMixedAuto: c.isMixedAuto,
              onSelectEntry: (e) => 'select:$e',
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
      'shows Reset to Auto-Shader tooltip when clearResetsToAuto is true and bounds custom chips',
      (tester) async {
        final palette = _testPalette();
        final customPaths = <String>[
          for (var i = 1; i <= 6; i++) '/shaders/custom_$i.glsl',
        ];

        await openMenuWith(
          tester,
          entry: TabShaderMenuEntry<String>(
            palette: palette,
            source: .pinned,
            activeShaderLabel: 'crt_lottes',
            activeShaderEntries: const <String>{'crt_lottes'},
            customShaders: customPaths,
            clearResetsToAuto: true,
            onSelectEntry: (e) => 'select:$e',
            clearValue: 'clear',
            noneValue: 'none',
            moreValue: 'more',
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

        // Default maxCustomChips == 4: first 4 shown, 5th and 6th omitted.
        for (var i = 1; i <= 4; i++) {
          expect(
            find.byKey(
              ValueKey('tab-menu-shader-custom-/shaders/custom_$i.glsl'),
            ),
            findsOne,
          );
        }
        expect(
          find.byKey(
            const ValueKey('tab-menu-shader-custom-/shaders/custom_5.glsl'),
          ),
          findsNothing,
        );
        expect(
          find.byKey(
            const ValueKey('tab-menu-shader-custom-/shaders/custom_6.glsl'),
          ),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('tab-menu-shader-more')), findsOne);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'emits clearValue, noneValue, preset entry, custom entry, and moreValue on chip tap',
      (tester) async {
        final palette = _testPalette();
        const customPath = '/shaders/glow_custom.glsl';

        Future<String?> tapChip(
          Key chipKey, {
          String? moreValue = 'more',
        }) async {
          String? picked;
          await openMenuWith(
            tester,
            entry: TabShaderMenuEntry<String>(
              palette: palette,
              presets: const <TerminalShaderPreset>[.wallpaperWave, .crtLottes],
              customShaders: const <String>[customPath],
              onSelectEntry: (e) => 'select:$e',
              clearValue: 'clear',
              noneValue: 'none',
              moreValue: moreValue,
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
        expect(
          await tapChip(const ValueKey('tab-menu-shader-preset-crt_lottes')),
          equals('select:crt_lottes'),
        );
        expect(
          await tapChip(
            const ValueKey('tab-menu-shader-preset-wallpaper_wave'),
          ),
          equals('select:wallpaper_wave'),
        );
        expect(
          await tapChip(const ValueKey('tab-menu-shader-custom-$customPath')),
          equals('select:$customPath'),
        );
        expect(
          await tapChip(const ValueKey('tab-menu-shader-more')),
          equals('more'),
        );

        // When moreValue is null, More… chip is not rendered.
        await openMenuWith(
          tester,
          entry: TabShaderMenuEntry<String>(
            palette: palette,
            onSelectEntry: (e) => 'select:$e',
            clearValue: 'clear',
            noneValue: 'none',
          ),
          onResult: (_) {},
        );
        expect(
          find.byKey(const ValueKey('tab-menu-shader-more')),
          findsNothing,
        );
      },
    );
  });
}
