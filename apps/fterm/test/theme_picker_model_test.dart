import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_picker_model.dart';
import 'package:fterm/src/themes/theme_user_store.dart';
import 'package:fterm/src/ui/settings/settings_catalog.dart';
import 'package:termui/termui.dart' as tui;

ThemeCatalogEntry _entry({
  required String id,
  required String name,
  tui.TerminalBrightness brightness = .dark,
  FtermThemeSource source = .bundled,
  tui.Color? background,
  tui.Color? foreground,
  String? pairedThemeId,
}) {
  final base = brightness == .dark
      ? tui.TerminalColorTheme.termuiDark
      : tui.TerminalColorTheme.termuiLight;
  return ThemeCatalogEntry.fromTheme(
    theme: base.copyWith(
      id: id,
      name: name,
      brightness: brightness,
      background: background ?? base.background,
      foreground: foreground ?? base.foreground,
    ),
    source: source,
    pairedThemeId: pairedThemeId,
  );
}

void main() {
  group('buildThemePickerRows', () {
    final alphaDark = _entry(
      id: 'iterm2:alpha_dark',
      name: 'Alpha Dark',
      brightness: .dark,
      source: .bundled,
      background: const tui.Color(0x10, 0x12, 0x18),
    );
    final betaLight = _entry(
      id: 'iterm2:beta_light',
      name: 'Beta Light',
      brightness: .light,
      source: .bundled,
      background: const tui.Color(0xF8, 0xF8, 0xF4),
      foreground: const tui.Color(0x18, 0x18, 0x18),
    );
    final zetaUser = _entry(
      id: 'user:zeta_night',
      name: 'Zeta Night',
      brightness: .dark,
      source: .user,
      background: const tui.Color(0x11, 0x13, 0x19),
    );
    final builtInDark = ThemeCatalogEntry.fromTheme(
      theme: tui.TerminalColorTheme.termuiDark,
      source: .builtIn,
    );
    final entries = <ThemeCatalogEntry>[
      zetaUser,
      betaLight,
      builtInDark,
      alphaDark,
    ];

    test('filters by polarity, source, and case-insensitive name/id/group', () {
      final darkOnly = buildThemePickerRows(
        entries: entries,
        sortMode: .alphabetical,
        polarityFilter: .dark,
      );
      expect(
        darkOnly.whereType<ThemePickerEntryRow>().map((r) => r.entry.id),
        equals(<String>['iterm2:alpha_dark', 'termui_dark', 'user:zeta_night']),
      );

      final userOnly = buildThemePickerRows(
        entries: entries,
        sortMode: .alphabetical,
        sourceFilter: .user,
      );
      expect(
        userOnly.whereType<ThemePickerEntryRow>().map((r) => r.entry.id),
        equals(<String>['user:zeta_night']),
      );

      final byId = buildThemePickerRows(
        entries: entries,
        sortMode: .alphabetical,
        query: '  BETA_LIGHT ',
      );
      expect(
        byId.whereType<ThemePickerEntryRow>().map((r) => r.entry.id),
        equals(<String>['iterm2:beta_light']),
      );

      final byGroup = buildThemePickerRows(
        entries: entries,
        sortMode: .alphabetical,
        query: betaLight.visualGroup.displayLabel,
      );
      expect(
        byGroup.whereType<ThemePickerEntryRow>().map((r) => r.entry.id),
        contains('iterm2:beta_light'),
      );
    });

    test(
      'sorts by OKLab similarity and breaks equal-distance ties alphabetically',
      () {
        final tieB = _entry(
          id: 'iterm2:tie_b',
          name: 'Tie B',
          background: alphaDark.theme.background,
        );
        final tieA = _entry(
          id: 'iterm2:tie_a',
          name: 'tie a',
          background: alphaDark.theme.background,
        );
        final rows = buildThemePickerRows(
          entries: <ThemeCatalogEntry>[betaLight, tieB, zetaUser, tieA],
          sortMode: .similar,
          referenceOklab: alphaDark.oklab,
        );
        final ids = rows
            .whereType<ThemePickerEntryRow>()
            .map((r) => r.entry.id)
            .toList();
        expect(
          ids.sublist(0, 2),
          equals(<String>['iterm2:tie_a', 'iterm2:tie_b']),
        );
        expect(ids.last, equals('iterm2:beta_light'));
      },
    );

    test('groups entries by ThemeVisualGroup with headers and alphabetical order', () {
      final neutralZ = _entry(
        id: 'iterm2:neutral_z',
        name: 'Neutral Z',
        background: const tui.Color(0x14, 0x14, 0x14),
      );
      final neutralA = _entry(
        id: 'iterm2:neutral_a',
        name: 'Neutral A',
        background: const tui.Color(0x18, 0x18, 0x18),
      );
      final blueZ = _entry(
        id: 'iterm2:blue_z',
        name: 'Blue Z',
        background: const tui.Color(0x10, 0x20, 0x48),
      );
      final blueA = _entry(
        id: 'iterm2:blue_a',
        name: 'Blue A',
        background: const tui.Color(0x14, 0x24, 0x52),
      );
      // Sanity check that each pair shares a visual group before testing order.
      expect(neutralZ.visualGroup, equals(neutralA.visualGroup));
      expect(blueZ.visualGroup, equals(blueA.visualGroup));
      expect(neutralZ.visualGroup, isNot(equals(blueZ.visualGroup)));

      final input = <ThemeCatalogEntry>[neutralZ, blueZ, neutralA, blueA];
      final rows = buildThemePickerRows(
        entries: input,
        sortMode: .visualGroups,
      );
      final groupedIds = <ThemeVisualGroup, List<String>>{};
      ThemeVisualGroup? currentGroup;
      final headerOrder = <ThemeVisualGroup>[];
      for (final row in rows) {
        switch (row) {
          case ThemePickerGroupHeader(:final group, :final count):
            currentGroup = group;
            headerOrder.add(group);
            groupedIds[group] = <String>[];
            expect(count, equals(2));
          case ThemePickerEntryRow(:final entry):
            expect(currentGroup, isNotNull);
            expect(entry.visualGroup, equals(currentGroup));
            groupedIds[currentGroup!]!.add(entry.id);
        }
      }
      expect(headerOrder.length, equals(2));
      expect(headerOrder[1].index, greaterThan(headerOrder[0].index));
      expect(
        groupedIds[neutralA.visualGroup],
        equals(<String>['iterm2:neutral_a', 'iterm2:neutral_z']),
      );
      expect(
        groupedIds[blueA.visualGroup],
        equals(<String>['iterm2:blue_a', 'iterm2:blue_z']),
      );
    });

    test('breaks equal-name ties deterministically above 32 entries across all sort modes', () {
      final sharedBg = alphaDark.theme.background;
      final builtInTie = _entry(
        id: 'termui_same',
        name: 'Same Name',
        source: .builtIn,
        background: sharedBg,
      );
      final bundledTieA = _entry(
        id: 'iterm2:same_a',
        name: 'Same Name',
        source: .bundled,
        background: sharedBg,
      );
      final bundledTieB = _entry(
        id: 'iterm2:same_b',
        name: 'Same Name',
        source: .bundled,
        background: sharedBg,
      );
      final userTie = _entry(
        id: 'user:same_a',
        name: 'Same Name',
        source: .user,
        background: sharedBg,
      );
      final fillers = <ThemeCatalogEntry>[
        for (var i = 0; i < 40; i++)
          _entry(
            id: 'iterm2:t_$i',
            name: 'Theme ${i.toString().padLeft(2, '0')}',
            background: sharedBg,
          ),
      ];
      final listForward = <ThemeCatalogEntry>[
        ...fillers.sublist(0, 15),
        builtInTie,
        ...fillers.sublist(15, 25),
        bundledTieA,
        ...fillers.sublist(25, 35),
        bundledTieB,
        ...fillers.sublist(35),
        userTie,
      ];
      final listReversed = <ThemeCatalogEntry>[
        userTie,
        ...fillers.sublist(0, 10),
        bundledTieB,
        ...fillers.sublist(10, 20),
        bundledTieA,
        ...fillers.sublist(20),
        builtInTie,
      ];
      const expectedOrder = <String>[
        'termui_same',
        'iterm2:same_a',
        'iterm2:same_b',
        'user:same_a',
      ];
      for (final mode in ThemeSortMode.values) {
        List<String> tieIds(List<ThemeCatalogEntry> src) => <String>[
          for (final row in buildThemePickerRows(
            entries: src,
            sortMode: mode,
            referenceOklab: mode == .similar ? alphaDark.oklab : null,
          ))
            if (row case ThemePickerEntryRow(:final entry)
                when entry.name == 'Same Name')
              entry.id,
        ];
        expect(tieIds(listForward), equals(expectedOrder), reason: '$mode');
        expect(tieIds(listReversed), equals(expectedOrder), reason: '$mode');
      }
    });

    test('throws ArgumentError naming referenceOklab when sortMode is similar and omitted', () {
      expect(
        () => buildThemePickerRows(entries: entries, sortMode: .similar),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.name,
            'name',
            equals('referenceOklab'),
          ),
        ),
      );
    });
  });

  group('stepThemePickerSelection & jumpThemePickerBoundary', () {
    final e1 = _entry(id: 'iterm2:first', name: 'First');
    final e2 = _entry(id: 'iterm2:second', name: 'Second');
    final e3 = _entry(id: 'iterm2:third', name: 'Third');
    final rows = <ThemePickerRowItem>[
      const ThemePickerGroupHeader(.neutral, 2),
      ThemePickerEntryRow(e1),
      ThemePickerEntryRow(e2),
      const ThemePickerGroupHeader(.coolBlue, 1),
      ThemePickerEntryRow(e3),
    ];

    test('returns null on empty rows', () {
      expect(
        stepThemePickerSelection(
          const <ThemePickerRowItem>[],
          selectedThemeId: 'termui_dark',
          delta: 1,
        ),
        isNull,
      );
      expect(
        jumpThemePickerBoundary(const <ThemePickerRowItem>[], toEnd: false),
        isNull,
      );
    });

    test('skips headers, clamps bounds, and handles missing selected ID', () {
      final downFromFirst = stepThemePickerSelection(
        rows,
        selectedThemeId: 'iterm2:first',
        delta: 1,
      )!;
      expect(downFromFirst.rowIndex, equals(2));
      expect(downFromFirst.entry.id, equals('iterm2:second'));

      final acrossHeader = stepThemePickerSelection(
        rows,
        selectedThemeId: 'iterm2:second',
        delta: 1,
      )!;
      expect(acrossHeader.rowIndex, equals(4));
      expect(acrossHeader.entry.id, equals('iterm2:third'));

      // Clamped at bottom.
      final clampedEnd = stepThemePickerSelection(
        rows,
        selectedThemeId: 'iterm2:third',
        delta: 8,
      )!;
      expect(clampedEnd.entry.id, equals('iterm2:third'));

      // Missing selected ID selects first on positive delta, last on negative.
      expect(
        stepThemePickerSelection(
          rows,
          selectedThemeId: 'iterm2:not_visible',
          delta: 1,
        )!.entry.id,
        equals('iterm2:first'),
      );
      expect(
        stepThemePickerSelection(
          rows,
          selectedThemeId: 'iterm2:not_visible',
          delta: -1,
        )!.entry.id,
        equals('iterm2:third'),
      );

      expect(jumpThemePickerBoundary(rows, toEnd: false)!.rowIndex, equals(1));
      expect(jumpThemePickerBoundary(rows, toEnd: true)!.rowIndex, equals(4));

      // Canonicalizes legacy theme ID aliases when locating the selected row.
      final aliasRows = <ThemePickerRowItem>[
        ThemePickerEntryRow(e1),
        ThemePickerEntryRow(
          _entry(id: 'iterm2:catppuccin_mocha', name: 'Catppuccin Mocha'),
        ),
        ThemePickerEntryRow(e3),
      ];
      final steppedFromAlias = stepThemePickerSelection(
        aliasRows,
        selectedThemeId: 'catppuccin_mocha',
        delta: 1,
      )!;
      expect(steppedFromAlias.rowIndex, equals(2));
      expect(steppedFromAlias.entry.id, equals('iterm2:third'));
    });
  });

  group('resolveThemePairing', () {
    final dark = _entry(
      id: 'iterm2:tokyo_dark',
      name: 'Tokyo Dark',
      brightness: .dark,
      pairedThemeId: 'iterm2:tokyo_light',
    );
    final light = _entry(
      id: 'iterm2:tokyo_light',
      name: 'Tokyo Light',
      brightness: .light,
      pairedThemeId: 'iterm2:tokyo_dark',
    );
    final byId = <String, ThemeCatalogEntry>{dark.id: dark, light.id: light};

    test('resolves counterpart and detects paired vs unpaired state', () {
      final unpaired = resolveThemePairing(
        selectedEntry: dark,
        editingSlot: .dark,
        darkThemeId: dark.id,
        lightThemeId: 'termui_light',
        lookupById: (id) => byId[id],
      )!;
      expect(unpaired.targetSlot, equals(tui.TerminalBrightness.light));
      expect(unpaired.counterpart.id, equals(light.id));
      expect(unpaired.isPaired, isFalse);

      final paired = resolveThemePairing(
        selectedEntry: dark,
        editingSlot: .dark,
        darkThemeId: dark.id,
        lightThemeId: light.id,
        lookupById: (id) => byId[id],
      )!;
      expect(paired.isPaired, isTrue);

      final lightSide = resolveThemePairing(
        selectedEntry: light,
        editingSlot: .light,
        darkThemeId: dark.id,
        lightThemeId: light.id,
        lookupById: (id) => byId[id],
      )!;
      expect(lightSide.targetSlot, equals(tui.TerminalBrightness.dark));
      expect(lightSide.isPaired, isTrue);

      // Canonicalizes legacy opposite-slot alias IDs when detecting pairing.
      final catDark = _entry(
        id: 'iterm2:catppuccin_mocha',
        name: 'Catppuccin Mocha',
        brightness: .dark,
        pairedThemeId: 'iterm2:catppuccin_latte',
      );
      final catLight = _entry(
        id: 'iterm2:catppuccin_latte',
        name: 'Catppuccin Latte',
        brightness: .light,
        pairedThemeId: 'iterm2:catppuccin_mocha',
      );
      final catById = <String, ThemeCatalogEntry>{
        catDark.id: catDark,
        catLight.id: catLight,
      };
      final pairedViaAlias = resolveThemePairing(
        selectedEntry: catLight,
        editingSlot: .light,
        darkThemeId: 'catppuccin_mocha',
        lightThemeId: catLight.id,
        lookupById: (id) => catById[id],
      )!;
      expect(pairedViaAlias.counterpart.id, equals('iterm2:catppuccin_mocha'));
      expect(pairedViaAlias.isPaired, isTrue);
    });

    test('returns null on null entry, polarity mismatch, missing pair, or same-polarity counterpart', () {
      expect(
        resolveThemePairing(
          selectedEntry: null,
          editingSlot: .dark,
          darkThemeId: dark.id,
          lightThemeId: light.id,
          lookupById: (id) => byId[id],
        ),
        isNull,
      );
      expect(
        resolveThemePairing(
          selectedEntry: light,
          editingSlot: .dark,
          darkThemeId: dark.id,
          lightThemeId: light.id,
          lookupById: (id) => byId[id],
        ),
        isNull,
      );
      final unpairedEntry = _entry(id: 'iterm2:solo', name: 'Solo');
      expect(
        resolveThemePairing(
          selectedEntry: unpairedEntry,
          editingSlot: .dark,
          darkThemeId: unpairedEntry.id,
          lightThemeId: light.id,
          lookupById: (id) => byId[id],
        ),
        isNull,
      );
      final samePolarityPair = _entry(
        id: 'iterm2:bad_pair',
        name: 'Bad Pair',
        brightness: .dark,
        pairedThemeId: dark.id,
      );
      expect(
        resolveThemePairing(
          selectedEntry: samePolarityPair,
          editingSlot: .dark,
          darkThemeId: samePolarityPair.id,
          lightThemeId: light.id,
          lookupById: (id) => byId[id],
        ),
        isNull,
      );
    });
  });

  group('readBoundedThemeImportStream & isJsonThemeImportFilename', () {
    test('classifies JSON filenames consistently across dotfiles, colons, and Windows fake paths', () {
      expect(isJsonThemeImportFilename('bundle.json'), isTrue);
      expect(isJsonThemeImportFilename('Theme: Dark.JSON'), isTrue);
      expect(
        isJsonThemeImportFilename(r'C:\fakepath\Theme: Dark.json'),
        isTrue,
      );
      expect(isJsonThemeImportFilename('.json'), isFalse);
      expect(isJsonThemeImportFilename('.hidden.json'), isFalse);
      expect(isJsonThemeImportFilename(r'C:\fakepath\.settings.json'), isFalse);
      expect(isJsonThemeImportFilename('custom.ghostty'), isFalse);
    });

    test('enforces byte limits on streamed chunks even when reportedLength is 0 or negative', () async {
      // Lying reportedLength == 0 (e.g. POSIX FIFO or growing file).
      await expectLater(
        readBoundedThemeImportStream(
          filename: 'fifo.ghostty',
          reportedLength: 0,
          openRead: () => Stream<Uint8List>.fromIterable(<Uint8List>[
            Uint8List(maxLooseThemeBytes),
            Uint8List(128),
          ]),
        ),
        throwsA(
          isA<ThemeStoreQuotaException>().having(
            (e) => e.maxBytes,
            'maxBytes',
            equals(maxLooseThemeBytes),
          ),
        ),
      );

      // Negative reportedLength fails fast without opening stream.
      var opened = false;
      await expectLater(
        readBoundedThemeImportStream(
          filename: 'neg.ghostty',
          reportedLength: -1,
          openRead: () {
            opened = true;
            return const Stream<Uint8List>.empty();
          },
        ),
        throwsA(isA<ThemeStoreQuotaException>()),
      );
      expect(opened, isFalse);

      // Dotfiles (including multi-segment ".hidden.json") get the 16 KiB loose cap,
      // not the 2 MiB JSON cap.
      for (final dotfile in const <String>['.json', '.hidden.json']) {
        await expectLater(
          readBoundedThemeImportStream(
            filename: dotfile,
            reportedLength: maxLooseThemeBytes + 10,
            openRead: () =>
                Stream<Uint8List>.value(Uint8List(maxLooseThemeBytes + 10)),
          ),
          throwsA(
            isA<ThemeStoreQuotaException>().having(
              (e) => e.maxBytes,
              'maxBytes',
              equals(maxLooseThemeBytes),
            ),
          ),
        );
      }

      // Valid JSON bundle above 16 KiB but under 2 MiB streams cleanly.
      final validJsonPayload = Uint8List(maxLooseThemeBytes + 64);
      final read = await readBoundedThemeImportStream(
        filename: r'C:\fakepath\Theme: Dark.json',
        reportedLength: validJsonPayload.length,
        openRead: () => Stream<Uint8List>.fromIterable(<Uint8List>[
          validJsonPayload.sublist(0, 1024),
          validJsonPayload.sublist(1024),
        ]),
      );
      expect(read.bytes.length, equals(validJsonPayload.length));
    });
  });

  group('SettingsCatalog Themes search keywords', () {
    test('matches built-in, popular curated, and picker keywords', () {
      for (final query in const <String>[
        'catppuccin',
        'gruvbox',
        'termui',
        'tokyonight',
        'dracula',
        'nord',
        'solarized',
        'high contrast',
        'import ghostty',
      ]) {
        final result = SettingsCatalog.search(
          query,
          isWeb: false,
          platform: .linux,
        );
        expect(
          result.totalMatches,
          greaterThan(0),
          reason: 'Expected SettingsCatalog.search("$query") to match Themes',
        );
      }
    });
  });
}
