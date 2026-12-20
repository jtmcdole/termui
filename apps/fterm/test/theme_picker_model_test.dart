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

    test(
      'groups entries by ThemeVisualGroup with headers and alphabetical order',
      () {
        final rows = buildThemePickerRows(
          entries: entries,
          sortMode: .visualGroups,
        );
        final headers = rows.whereType<ThemePickerGroupHeader>().toList();
        expect(headers, isNotEmpty);
        expect(
          headers.fold<int>(0, (sum, h) => sum + h.count),
          equals(entries.length),
        );
        // Group headers appear in ThemeVisualGroup enum order.
        for (var i = 1; i < headers.length; i++) {
          expect(
            headers[i].group.index,
            greaterThan(headers[i - 1].group.index),
          );
        }
      },
    );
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

      // Literal dotfile ".json" gets the 16 KiB loose cap, not the 2 MiB JSON cap.
      await expectLater(
        readBoundedThemeImportStream(
          filename: '.json',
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
