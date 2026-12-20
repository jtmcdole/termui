import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/ui/palette/palette_models.dart';
import 'package:fterm/src/ui/palette/palette_theme_picker.dart';
import 'package:termui/termui.dart' as tui;

void main() {
  final entries = <ThemeCatalogEntry>[
    ThemeCatalogEntry.fromTheme(
      theme: tui.TerminalColorTheme.termuiDark,
      source: .builtIn,
    ),
    ThemeCatalogEntry.fromTheme(
      theme: tui.TerminalColorTheme.termuiLight,
      source: .builtIn,
    ),
    ThemeCatalogEntry.fromTheme(
      theme: tui.TerminalColorTheme.solarizedDark.copyWith(
        id: 'iterm2:tokyonight_storm',
        name: 'TokyoNight Storm',
      ),
      source: .bundled,
    ),
    ThemeCatalogEntry.fromTheme(
      theme: tui.TerminalColorTheme.solarizedLight.copyWith(
        id: 'iterm2:tokyonight_day',
        name: 'TokyoNight Day',
      ),
      source: .bundled,
    ),
    ThemeCatalogEntry.fromTheme(
      theme: tui.TerminalColorTheme.highContrastDark.copyWith(
        id: 'user:custom_ocean',
        name: 'Custom Ocean',
      ),
      source: .user,
    ),
  ];

  group('matchPaletteThemeEntries', () {
    test('preserves catalog order with empty highlight indices when query is empty', () {
      final matched = matchPaletteThemeEntries(entries, '');
      expect(
        matched.map((m) => m.entry.id).toList(),
        equals(entries.map((e) => e.id).toList()),
      );
      expect(matched.every((m) => m.matchedIndices.isEmpty), isTrue);
    });

    test('matches by title, id, visual group, brightness, and source with stable tie-breaking', () {
      final byTitle = matchPaletteThemeEntries(entries, 'tokyonight');
      // Shorter candidate ("TokyoNight Day") outranks longer ("TokyoNight Storm").
      expect(
        byTitle.map((m) => m.entry.id).toList(),
        equals(<String>['iterm2:tokyonight_day', 'iterm2:tokyonight_storm']),
      );
      expect(byTitle.first.matchedIndices, isNotEmpty);

      // Equal-length equal-score candidates preserve catalog order.
      final tied = <ThemeCatalogEntry>[
        ThemeCatalogEntry.fromTheme(
          theme: tui.TerminalColorTheme.termuiDark.copyWith(
            id: 'iterm2:nord_alpha',
            name: 'Nord Alpha',
          ),
          source: .bundled,
        ),
        ThemeCatalogEntry.fromTheme(
          theme: tui.TerminalColorTheme.termuiDark.copyWith(
            id: 'iterm2:nord_bravo',
            name: 'Nord Bravo',
          ),
          source: .bundled,
        ),
      ];
      expect(
        matchPaletteThemeEntries(tied, 'nord').map((m) => m.entry.id).toList(),
        equals(<String>['iterm2:nord_alpha', 'iterm2:nord_bravo']),
      );

      final bySource = matchPaletteThemeEntries(entries, 'custom');
      expect(
        bySource.map((m) => m.entry.id).toList(),
        contains('user:custom_ocean'),
      );

      final byBrightness = matchPaletteThemeEntries(entries, 'light');
      expect(
        byBrightness.map((m) => m.entry.id).toList(),
        containsAll(<String>['termui_light', 'iterm2:tokyonight_day']),
      );

      expect(matchPaletteThemeEntries(entries, 'zzzz_no_match'), isEmpty);
    });
  });

  group('resolvePaletteThemePickerSelection', () {
    final items = <PaletteItem>[
      for (final e in entries)
        PaletteItem(id: paletteThemePickItemId(e.id), title: e.name),
    ];

    test(
      'prefers preserveItemId over active-theme snapping and falls back to 0',
      () {
        expect(
          resolvePaletteThemePickerSelection(
            items: items,
            query: '',
            persistedActiveId: 'iterm2:tokyonight_storm',
            selectActiveIfEmpty: true,
            preserveItemId: paletteThemePickItemId('user:custom_ocean'),
          ),
          equals(4),
        );
        expect(
          resolvePaletteThemePickerSelection(
            items: items,
            query: '',
            persistedActiveId: 'iterm2:tokyonight_storm',
            selectActiveIfEmpty: true,
            preserveItemId: 'theme.pick.deleted_theme',
          ),
          equals(0),
        );
      },
    );

    test('snaps to persistedActiveId only when query is empty and selectActiveIfEmpty is true', () {
      expect(
        resolvePaletteThemePickerSelection(
          items: items,
          query: '',
          persistedActiveId: 'iterm2:tokyonight_storm',
          selectActiveIfEmpty: true,
        ),
        equals(2),
      );
      expect(
        resolvePaletteThemePickerSelection(
          items: items,
          query: 'tokyo',
          persistedActiveId: 'iterm2:tokyonight_storm',
          selectActiveIfEmpty: true,
        ),
        equals(0),
      );
      expect(
        resolvePaletteThemePickerSelection(
          items: items,
          query: '',
          persistedActiveId: 'iterm2:tokyonight_storm',
          selectActiveIfEmpty: false,
        ),
        equals(0),
      );
    });
  });

  group('buildPaletteThemePickerResult', () {
    test('populates badges, Dark/Light hints, lookup map, and preview/commit callbacks', () {
      String? previewedId;
      String? committedId;

      final result = buildPaletteThemePickerResult(
        entries: entries,
        query: '',
        persistedActiveId: 'iterm2:tokyonight_storm',
        catalogIsLoading: false,
        selectActiveIfEmpty: true,
        onPreviewEntry: (e) => previewedId = e.id,
        onCommitEntry: (e) => committedId = e.id,
      );

      expect(result.statusHint, isNull);
      expect(result.selectedIndex, equals(2));
      expect(result.items, hasLength(entries.length));
      expect(result.items[2].activeBadge, equals('Active'));
      expect(result.items[0].activeBadge, isNull);
      expect(result.items[2].shortcutHint, equals('Dark'));
      expect(result.items[3].shortcutHint, equals('Light'));
      expect(
        result
            .entriesByItemId[paletteThemePickItemId('iterm2:tokyonight_storm')]
            ?.name,
        equals('TokyoNight Storm'),
      );

      result.items[3].onPreview!();
      expect(previewedId, equals('iterm2:tokyonight_day'));
      result.items[3].onExecute!();
      expect(committedId, equals('iterm2:tokyonight_day'));
    });

    test('emits Loading or No matching status hints when empty', () {
      final loading = buildPaletteThemePickerResult(
        entries: const <ThemeCatalogEntry>[],
        query: '',
        persistedActiveId: 'termui_dark',
        catalogIsLoading: true,
        selectActiveIfEmpty: true,
        onPreviewEntry: (_) {},
        onCommitEntry: (_) {},
      );
      expect(loading.items, isEmpty);
      expect(loading.selectedIndex, equals(0));
      expect(loading.statusHint, equals('Loading themes...'));

      final noMatch = buildPaletteThemePickerResult(
        entries: entries,
        query: 'zzzz_no_match',
        persistedActiveId: 'termui_dark',
        catalogIsLoading: false,
        selectActiveIfEmpty: true,
        onPreviewEntry: (_) {},
        onCommitEntry: (_) {},
      );
      expect(noMatch.items, isEmpty);
      expect(noMatch.selectedIndex, equals(0));
      expect(noMatch.statusHint, equals('No matching themes.'));
    });
  });
}
