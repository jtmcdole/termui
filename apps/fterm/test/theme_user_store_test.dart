@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/themes/ghostty_theme_parser.dart';
import 'package:fterm/src/themes/theme_catalog_models.dart';
import 'package:fterm/src/themes/theme_user_store.dart'
    hide createPlatformThemeUserStore;
import 'package:fterm/src/themes/theme_user_store_io.dart';
import 'package:fterm/src/themes/theme_user_store_kv.dart';
import 'package:path/path.dart' as p;
import 'package:termui/termui.dart' show Color, TerminalColorTheme;

String _ghosttyPayload({
  String background = '#10141C',
  String foreground = '#E2E8F0',
}) {
  final buf = StringBuffer();
  for (var i = 0; i < 16; i++) {
    final hex = (0x20 + i * 12).toRadixString(16).padLeft(2, '0');
    buf.writeln('palette = $i=#$hex$hex$hex');
  }
  buf.writeln('background = $background');
  buf.writeln('foreground = $foreground');
  buf.writeln('cursor-color = $foreground');
  buf.writeln('cursor-text = $background');
  buf.writeln('selection-background = #334155');
  return buf.toString();
}

Uint8List _utf8Bytes(String text) => Uint8List.fromList(utf8.encode(text));

String _bundleJson(List<ThemeCatalogEntry> entries) =>
    jsonEncode(<String, Object?>{
      'schemaVersion': 1,
      'themes': <Map<String, Object?>>[
        for (final entry in entries) entry.toBundleJson(),
      ],
    });

ThemeCatalogEntry _makeEntry({
  required String id,
  required String name,
  String? pairedThemeId,
  Color background = const Color(0x18, 0x1E, 0x2A),
}) {
  final base = TerminalColorTheme.termuiDark;
  final theme = TerminalColorTheme(
    id: id,
    name: name,
    brightness: base.brightness,
    foreground: base.foreground,
    background: background,
    cursorColor: base.cursorColor,
    cursorTextColor: base.cursorTextColor,
    selectionBackground: base.selectionBackground,
    selectionForeground: base.selectionForeground,
    ansi: base.ansi,
  );
  return ThemeCatalogEntry.fromTheme(
    theme: theme,
    source: FtermThemeSource.user,
    pairedThemeId: pairedThemeId,
  );
}

void main() {
  _defineDesktopResolutionAndFactoryTests();
  _defineIoThemeUserStoreTests();
  _defineIoWatcherTests();
  _defineKeyValueThemeUserStoreTests();
}

void _defineDesktopResolutionAndFactoryTests() {
  group('Desktop theme directory resolution & factory', () {
    test('resolves macOS/Linux and Windows paths cleanly', () {
      expect(
        resolveDesktopThemesDirectoryPath(
          environment: const <String, String>{'HOME': '/Users/alice'},
          isWindows: false,
        ),
        equals('/Users/alice/.config/fterm/themes'),
      );
      expect(
        resolveDesktopThemesDirectoryPath(
          environment: const <String, String>{
            'XDG_CONFIG_HOME': '/xdg/config',
            'HOME': '/Users/alice',
          },
          isWindows: false,
        ),
        equals('/xdg/config/fterm/themes'),
      );
      expect(
        resolveDesktopThemesDirectoryPath(
          environment: const <String, String>{
            'XDG_CONFIG_HOME': 'relative/config',
            'HOME': '/Users/alice',
          },
          isWindows: false,
        ),
        equals('/Users/alice/.config/fterm/themes'),
      );
      expect(
        resolveDesktopThemesDirectoryPath(
          environment: const <String, String>{
            'APPDATA': r'C:\Users\alice\AppData\Roaming',
          },
          isWindows: true,
        ),
        equals(r'C:\Users\alice\AppData\Roaming\fterm\themes'),
      );
      expect(
        resolveDesktopThemesDirectoryPath(
          environment: const <String, String>{'USERPROFILE': r'C:\Users\alice'},
          isWindows: true,
        ),
        equals(r'C:\Users\alice\AppData\Roaming\fterm\themes'),
      );
      expect(
        resolveDesktopThemesDirectoryPath(
          environment: const <String, String>{},
          isWindows: false,
        ),
        isNull,
      );
    });

    test('returns NoopThemeUserStore under FLUTTER_TEST unless overridden', () {
      final underTest = createPlatformThemeUserStore(
        environment: const <String, String>{
          'FLUTTER_TEST': 'true',
          'HOME': '/Users/alice',
        },
        isWindows: false,
      );
      expect(underTest, isA<NoopThemeUserStore>());
      expect(underTest.themesDirectoryPath, isNull);

      final nonTest = createPlatformThemeUserStore(
        environment: const <String, String>{'HOME': '/Users/alice'},
        isWindows: false,
      );
      expect(nonTest, isA<IoThemeUserStore>());
      expect(
        nonTest.themesDirectoryPath,
        equals('/Users/alice/.config/fterm/themes'),
      );
      nonTest.dispose();
    });
  });
}

void _defineIoThemeUserStoreTests() {
  group('IoThemeUserStore', () {
    late Directory tempRoot;
    late Directory themesDir;
    late IoThemeUserStore store;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('fterm_theme_store_');
      themesDir = Directory(p.join(tempRoot.path, 'themes'));
      store = IoThemeUserStore(directory: themesDir);
    });

    tearDown(() async {
      store.dispose();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('returns empty result when themes directory does not exist', () async {
      final result = await store.loadUserThemes();
      expect(result.entries, isEmpty);
      expect(result.warnings, isEmpty);
    });

    test('enforces user: prefix on outer and inner theme.id for loose & JSON files', () async {
      await themesDir.create(recursive: true);
      await File(p.join(themesDir.path, 'Ocean Night'))
          .writeAsString(_ghosttyPayload(background: '#0F172A'));
      await File(p.join(themesDir.path, 'amber.ghostty'))
          .writeAsString(_ghosttyPayload(background: '#1C140D'));
      await File(p.join(themesDir.path, 'forest.theme'))
          .writeAsString(_ghosttyPayload(background: '#0D1C14'));
      await File(p.join(themesDir.path, 'slate.conf'))
          .writeAsString(_ghosttyPayload(background: '#18181B'));

      final bundle = _bundleJson(<ThemeCatalogEntry>[
        _makeEntry(
          id: 'iterm2:spoofed_dark',
          name: 'Spoofed Dark',
          pairedThemeId: 'iterm2:spoofed_light',
        ),
        _makeEntry(
          id: 'termui_dark',
          name: 'Spoofed Light',
          pairedThemeId: 'iterm2:spoofed_dark',
        ),
      ]);
      await File(p.join(themesDir.path, 'custom.json')).writeAsString(bundle);

      final result = await store.loadUserThemes();
      expect(result.warnings, isEmpty);
      expect(
        result.entries.map((e) => e.id).toSet(),
        equals(<String>{
          'user:ocean_night',
          'user:amber',
          'user:forest',
          'user:slate',
          'user:spoofed_dark',
          'user:termui_dark',
        }),
      );

      for (final entry in result.entries) {
        expect(entry.id, startsWith('user:'));
        expect(entry.theme.id, equals(entry.id));
        expect(entry.theme.name, equals(entry.name));
        expect(entry.source, equals(FtermThemeSource.user));
      }

      final looseEntry = result.entries.firstWhere((e) => e.id == 'user:amber');
      expect(looseEntry.canDelete, isTrue);

      final bundleEntry = result.entries.firstWhere(
        (e) => e.id == 'user:spoofed_dark',
      );
      expect(bundleEntry.canDelete, isFalse);
    });

    test(
      'first sorted file wins on duplicate slugs and emits warning',
      () async {
        await themesDir.create(recursive: true);
        await File(p.join(themesDir.path, 'My Theme.conf'))
            .writeAsString(_ghosttyPayload(background: '#112233'));
        await File(p.join(themesDir.path, 'My Theme.ghostty'))
            .writeAsString(_ghosttyPayload(background: '#445566'));

        final result = await store.loadUserThemes();
        expect(result.entries, hasLength(1));
        expect(result.entries.single.id, equals('user:my_theme'));
        expect(
          result.entries.single.theme.background,
          equals(const Color(0x11, 0x22, 0x33)),
        );
        expect(
          result.warnings,
          contains(contains('Duplicate user theme id "user:my_theme"')),
        );
      },
    );

    test(
      'ignores dotfiles, subdirectories, and unsupported extensions',
      () async {
        await themesDir.create(recursive: true);
        await File(p.join(themesDir.path, '.hidden.ghostty'))
            .writeAsString(_ghosttyPayload());
        await File(p.join(themesDir.path, '.DS_Store'))
            .writeAsString(_ghosttyPayload());
        await File(p.join(themesDir.path, 'readme.txt'))
            .writeAsString(_ghosttyPayload());
        final nestedDir = Directory(p.join(themesDir.path, 'nested.ghostty'));
        await nestedDir.create();
        await File(p.join(nestedDir.path, 'inner.ghostty'))
            .writeAsString(_ghosttyPayload());

        await File(p.join(themesDir.path, 'valid.ghostty'))
            .writeAsString(_ghosttyPayload());
        await File(p.join(themesDir.path, 'Hopscotch.256'))
            .writeAsString(_ghosttyPayload());
        await File(p.join(themesDir.path, 'Rothko — No. 4'))
            .writeAsString(_ghosttyPayload());
        await File(p.join(themesDir.path, '🇺🇸 U.S. Navy'))
            .writeAsString(_ghosttyPayload());

        final result = await store.loadUserThemes();
        expect(
          {for (final e in result.entries) e.id: e.name},
          equals(<String, String>{
            'user:valid': 'valid',
            'user:hopscotch_256': 'Hopscotch.256',
            'user:rothko_no_4': 'Rothko — No. 4',
            'user:u_s_navy': '🇺🇸 U.S. Navy',
          }),
        );
      },
    );

    test('ignores symlinked loose theme files', () async {
      await themesDir.create(recursive: true);
      final outsideFile = File(p.join(tempRoot.path, 'outside.ghostty'));
      await outsideFile.writeAsString(_ghosttyPayload());
      try {
        await Link(p.join(themesDir.path, 'linked.ghostty'))
            .create(outsideFile.path);
      } on FileSystemException catch (error) {
        if (Platform.isWindows) {
          markTestSkipped(
            'Symlink creation unavailable on Windows: ${error.message}',
          );
          return;
        }
        rethrow;
      }

      await File(p.join(themesDir.path, 'valid.ghostty'))
          .writeAsString(_ghosttyPayload());
      final result = await store.loadUserThemes();
      expect(result.entries.map((e) => e.id), equals(<String>['user:valid']));
    });

    test('refuses to scan symlinked themes directory', () async {
      final realDir = Directory(p.join(tempRoot.path, 'real_themes'));
      await realDir.create(recursive: true);
      await File(p.join(realDir.path, 'valid.ghostty'))
          .writeAsString(_ghosttyPayload());
      final linkedDir = Link(p.join(tempRoot.path, 'linked_themes'));
      try {
        await linkedDir.create(realDir.path);
      } on FileSystemException catch (error) {
        if (Platform.isWindows) {
          markTestSkipped(
            'Symlink creation unavailable on Windows: ${error.message}',
          );
          return;
        }
        rethrow;
      }

      final linkedStore = IoThemeUserStore(
        directory: Directory(linkedDir.path),
      );
      addTearDown(linkedStore.dispose);
      final result = await linkedStore.loadUserThemes();
      expect(result.entries, isEmpty);
      expect(result.degraded, isTrue);
      expect(result.warnings, contains(contains('symlinked')));
    });

    test(
      'enforces pre-read size caps on loose files and JSON bundles',
      () async {
        await themesDir.create(recursive: true);
        final oversizedLoose =
            '${_ghosttyPayload()}# ${'x' * maxLooseThemeBytes}\n';
        expect(
          utf8.encode(oversizedLoose).length,
          greaterThan(maxLooseThemeBytes),
        );
        await File(p.join(themesDir.path, 'too_big.ghostty'))
            .writeAsString(oversizedLoose);

        final oversizedJson = Uint8List(maxThemeBundleBytes + 1)
          ..fillRange(0, 1, 0x20);
        await File(p.join(themesDir.path, 'too_big.json'))
            .writeAsBytes(oversizedJson);

        await File(p.join(themesDir.path, 'ok.ghostty'))
            .writeAsString(_ghosttyPayload());

        final result = await store.loadUserThemes();
        expect(result.entries.map((e) => e.id), equals(<String>['user:ok']));
        expect(result.warnings.length, equals(2));
        expect(result.warnings, contains(contains('too_big.ghostty')));
        expect(result.warnings, contains(contains('too_big.json')));
      },
    );

    test('enforces maxLooseThemeFiles (256) cap', () async {
      await themesDir.create(recursive: true);
      final payload = _ghosttyPayload();
      for (var i = 0; i < maxLooseThemeFiles + 5; i++) {
        final name = 'theme_${i.toString().padLeft(4, '0')}.ghostty';
        await File(p.join(themesDir.path, name)).writeAsString(payload);
      }

      final result = await store.loadUserThemes();
      expect(result.entries, hasLength(maxLooseThemeFiles));
      expect(
        result.warnings,
        contains(contains('$maxLooseThemeFiles loose theme file limit')),
      );
    });

    test('importThemeBytes rejects traversal, dotfiles, bad extensions, and invalid payloads', () async {
      final validBytes = _utf8Bytes(_ghosttyPayload());
      for (final badName in <String>[
        '',
        '   ',
        '.',
        '..',
        '../evil.ghostty',
        'a/b.ghostty',
        r'a\b.ghostty',
        '.hidden',
        '.hidden.ghostty',
        '.json',
        'notes.txt',
        'trailing.',
      ]) {
        await expectLater(
          store.importThemeBytes(badName, validBytes),
          throwsA(isA<FormatException>()),
          reason: 'Expected "$badName" to be rejected',
        );
      }

      await expectLater(
        store.importThemeBytes('broken.ghostty', _utf8Bytes('not valid')),
        throwsA(isA<ThemeParseException>()),
      );
      expect(await themesDir.exists(), isFalse);

      final oversized = Uint8List(maxLooseThemeBytes + 1);
      await expectLater(
        store.importThemeBytes('huge.ghostty', oversized),
        throwsA(isA<ThemeStoreQuotaException>()),
      );
    });

    test('importThemeBytes writes valid files and deleteUserTheme deletes loose files only', () async {
      final looseImported = await store.importThemeBytes(
        'Cobalt Night.ghostty',
        _utf8Bytes(_ghosttyPayload(background: '#0A192F')),
      );
      expect(looseImported, hasLength(1));
      expect(looseImported.single.id, equals('user:cobalt_night'));
      expect(looseImported.single.canDelete, isTrue);

      final bundleImported = await store.importThemeBytes(
        'pack.json',
        _utf8Bytes(
          _bundleJson(<ThemeCatalogEntry>[
            _makeEntry(id: 'pack_dark', name: 'Pack Dark'),
          ]),
        ),
      );
      expect(bundleImported, hasLength(1));
      expect(bundleImported.single.id, equals('user:pack_dark'));
      expect(bundleImported.single.canDelete, isFalse);

      // Loose file can be deleted.
      expect(await store.deleteUserTheme('user:cobalt_night'), isTrue);
      expect(
        await File(p.join(themesDir.path, 'Cobalt Night.ghostty')).exists(),
        isFalse,
      );
      expect(await store.deleteUserTheme('user:cobalt_night'), isFalse);

      // Bundle theme cannot be deleted individually and bundle remains on disk.
      expect(await store.deleteUserTheme('user:pack_dark'), isFalse);
      expect(await File(p.join(themesDir.path, 'pack.json')).exists(), isTrue);

      // Unknown ID returns false.
      expect(await store.deleteUserTheme('user:missing'), isFalse);
    });

    test('serializes concurrent load/import/delete in FIFO order and guards dispose', () async {
      final themesDir = await Directory.systemTemp.createTemp(
        'fterm_theme_store_queue_',
      );
      addTearDown(() => themesDir.delete(recursive: true));
      final store = IoThemeUserStore(directory: themesDir);

      // Enqueue load -> import -> delete -> load back-to-back without awaiting
      // in between; FIFO serialization ensures import is visible to delete
      // and final load reflects the deletion cleanly.
      final fLoad1 = store.loadUserThemes();
      final fImport = store.importThemeBytes(
        'Queued.ghostty',
        _utf8Bytes(_ghosttyPayload(background: '#112233')),
      );
      final fDelete = store.deleteUserTheme('user:queued');
      final fLoad2 = store.loadUserThemes();

      final (load1, imported, deleted, load2) = await (
        fLoad1,
        fImport,
        fDelete,
        fLoad2,
      ).wait;
      expect(load1.entries, isEmpty);
      expect(imported.single.id, equals('user:queued'));
      expect(deleted, isTrue);
      expect(load2.entries, isEmpty);

      // After dispose, load/delete return inert results and import refuses to write.
      store.dispose();
      expect((await store.loadUserThemes()).entries, isEmpty);
      expect(await store.deleteUserTheme('user:queued'), isFalse);
      await expectLater(
        store.importThemeBytes(
          'AfterDispose.ghostty',
          _utf8Bytes(_ghosttyPayload()),
        ),
        throwsStateError,
      );
      expect(
        await File(p.join(themesDir.path, 'AfterDispose.ghostty')).exists(),
        isFalse,
      );
    });

    test('deleteUserTheme lazily scans before first load', () async {
      final themesDir = await Directory.systemTemp.createTemp(
        'fterm_theme_store_edge_',
      );
      addTearDown(() => themesDir.delete(recursive: true));

      final looseFile = File(p.join(themesDir.path, 'Lazy.ghostty'));
      await looseFile.writeAsString(_ghosttyPayload(background: '#202020'));

      final store = IoThemeUserStore(directory: themesDir);
      addTearDown(store.dispose);

      // deleteUserTheme before loadUserThemes triggers lazy scan and deletes file.
      expect(await store.deleteUserTheme('user:lazy'), isTrue);
      expect(await looseFile.exists(), isFalse);
    });

    test('importThemeBytes refuses to overwrite a symlink target', () async {
      final themesDir = await Directory.systemTemp.createTemp(
        'fterm_theme_store_symlink_target_',
      );
      addTearDown(() => themesDir.delete(recursive: true));

      final externalTarget = File(p.join(themesDir.path, '.external'));
      await externalTarget.writeAsString('secret');
      final symlinkPath = p.join(themesDir.path, 'Linked.ghostty');
      try {
        await Link(symlinkPath).create(externalTarget.path);
      } on FileSystemException catch (error) {
        if (Platform.isWindows) {
          markTestSkipped(
            'Symlink creation unavailable on Windows: ${error.message}',
          );
          return;
        }
        rethrow;
      }

      final store = IoThemeUserStore(directory: themesDir);
      addTearDown(store.dispose);

      await expectLater(
        store.importThemeBytes(
          'Linked.ghostty',
          _utf8Bytes(_ghosttyPayload(background: '#111111')),
        ),
        throwsA(isA<FileSystemException>()),
      );
    });

    test(
      'importThemeBytes replaces earlier-sorting loose file with matching slug',
      () async {
        final themesDir = await Directory.systemTemp.createTemp(
          'fterm_theme_store_replace_slug_',
        );
        addTearDown(() => themesDir.delete(recursive: true));

        final store = IoThemeUserStore(directory: themesDir);
        addTearDown(store.dispose);

        await store.importThemeBytes(
          'Ocean.ghostty',
          _utf8Bytes(_ghosttyPayload(background: '#111111')),
        );
        await store.importThemeBytes(
          'ocean.theme',
          _utf8Bytes(_ghosttyPayload(background: '#222222')),
        );

        final result = await store.loadUserThemes();
        expect(result.warnings, isEmpty);
        expect(result.entries, hasLength(1));
        expect(result.entries.single.id, equals('user:ocean'));
        expect(
          result.entries.single.theme.background,
          equals(const Color(0x22, 0x22, 0x22)),
        );
        expect(
          await File(p.join(themesDir.path, 'Ocean.ghostty')).exists(),
          isFalse,
        );
        expect(
          await File(p.join(themesDir.path, 'ocean.theme')).exists(),
          isTrue,
        );

        // Re-importing under the same filename updates in place without deleting itself.
        await store.importThemeBytes(
          'ocean.theme',
          _utf8Bytes(_ghosttyPayload(background: '#333333')),
        );
        final updated = await store.loadUserThemes();
        expect(updated.entries, hasLength(1));
        expect(
          updated.entries.single.theme.background,
          equals(const Color(0x33, 0x33, 0x33)),
        );
      },
    );

    test('deleteUserTheme respects sorted precedence for external duplicates, rescans on miss, and rejects Windows-invalid names', () async {
      final themesDir = await Directory.systemTemp.createTemp(
        'fterm_theme_store_hardening_',
      );
      addTearDown(() async {
        if (await themesDir.exists()) {
          await themesDir.delete(recursive: true);
        }
      });

      // 1. Sorted precedence when multiple external files share a canonical slug.
      final confFile = File(p.join(themesDir.path, 'My Theme.conf'));
      await confFile.writeAsString(_ghosttyPayload(background: '#111111'));
      final ghosttyFile = File(p.join(themesDir.path, 'My Theme.ghostty'));
      await ghosttyFile.writeAsString(_ghosttyPayload(background: '#222222'));
      final store = IoThemeUserStore(directory: themesDir);
      addTearDown(store.dispose);

      await store.loadUserThemes();
      expect(await store.deleteUserTheme('user:my_theme'), isTrue);
      expect(await confFile.exists(), isFalse);
      expect(await ghosttyFile.exists(), isTrue);

      // 2. Rescans on cache miss for externally added file after initial scan.
      final externalFile = File(p.join(themesDir.path, 'Added Later.ghostty'));
      await externalFile.writeAsString(_ghosttyPayload(background: '#333333'));
      expect(await store.deleteUserTheme('user:added_later'), isTrue);
      expect(await externalFile.exists(), isFalse);

      // 3. Rejects Windows reserved names, trailing dots, and forbidden NTFS/ADS characters.
      for (final badName in const <String>[
        'CON.ghostty',
        'NUL',
        'LPT1.dark.json',
        'foo:bar.ghostty',
        'bad<name>.ghostty',
        'trailing.',
      ]) {
        await expectLater(
          store.importThemeBytes(badName, _utf8Bytes(_ghosttyPayload())),
          throwsFormatException,
          reason: 'Expected "$badName" to be rejected',
        );
      }
    });

    test(
      'deleteUserTheme refuses to delete through a swapped symlinked directory',
      () async {
        final swapRoot = await Directory.systemTemp.createTemp(
          'fterm_theme_swap_root_',
        );
        addTearDown(() => swapRoot.delete(recursive: true));
        final realSubdir = Directory(p.join(swapRoot.path, 'themes'));
        await realSubdir.create(recursive: true);
        final targetFile = File(p.join(realSubdir.path, 'Keep.ghostty'));
        await targetFile.writeAsString(_ghosttyPayload());
        final outsideDir = Directory(p.join(swapRoot.path, 'outside'));
        await outsideDir.create(recursive: true);
        final outsideSecret = File(p.join(outsideDir.path, 'Keep.ghostty'));
        await outsideSecret.writeAsString('do-not-delete');

        final swapStore = IoThemeUserStore(directory: realSubdir);
        addTearDown(swapStore.dispose);
        await swapStore.loadUserThemes();

        await realSubdir.delete(recursive: true);
        try {
          await Link(realSubdir.path).create(outsideDir.path);
        } on FileSystemException catch (error) {
          if (Platform.isWindows) {
            markTestSkipped(
              'Symlink creation unavailable on Windows: ${error.message}',
            );
            return;
          }
          rethrow;
        }

        expect(await swapStore.deleteUserTheme('user:keep'), isFalse);
        expect(await outsideSecret.exists(), isTrue);
      },
    );

    test(
      'cross-file duplicate IDs do not drop unique themes below 2000 cap',
      () async {
        final themesDir = await Directory.systemTemp.createTemp(
          'fterm_theme_store_dedupe_cap_',
        );
        addTearDown(() => themesDir.delete(recursive: true));

        final firstEntries = <ThemeCatalogEntry>[
          for (var i = 0; i < maxUserThemeEntries - 1; i++)
            _makeEntry(id: 't_$i', name: 'Theme $i'),
        ];
        final secondEntries = <ThemeCatalogEntry>[
          _makeEntry(id: 't_0', name: 'Theme 0'),
          _makeEntry(id: 't_1', name: 'Theme 1'),
          _makeEntry(id: 't_unique', name: 'Unique Theme'),
        ];
        await File(p.join(themesDir.path, 'a.json'))
            .writeAsString(_bundleJson(firstEntries));
        await File(p.join(themesDir.path, 'b.json'))
            .writeAsString(_bundleJson(secondEntries));

        final store = IoThemeUserStore(directory: themesDir);
        addTearDown(store.dispose);
        final res = await store.loadUserThemes();
        expect(res.entries, hasLength(maxUserThemeEntries));
        expect(res.entries.map((e) => e.id), contains('user:t_unique'));
        expect(res.warnings, isNot(contains(contains('maximum of 2 entries'))));
      },
    );

    test(
      'truncates JSON bundles exceeding maxUserThemeEntries with warning',
      () async {
        final themesDir = await Directory.systemTemp.createTemp(
          'fterm_theme_store_cap_',
        );
        addTearDown(() => themesDir.delete(recursive: true));

        final bigEntries = <ThemeCatalogEntry>[
          for (var i = 0; i < maxUserThemeEntries + 5; i++)
            _makeEntry(id: 'bulk_$i', name: 'Bulk $i'),
        ];
        await File(p.join(themesDir.path, 'bulk.json'))
            .writeAsString(_bundleJson(bigEntries));
        await File(p.join(themesDir.path, 'z_extra.ghostty'))
            .writeAsString(_ghosttyPayload());

        final store = IoThemeUserStore(directory: themesDir);
        addTearDown(store.dispose);

        final result = await store.loadUserThemes();
        expect(result.entries, hasLength(maxUserThemeEntries));
        expect(
          result.warnings,
          contains(contains('maximum of $maxUserThemeEntries entries')),
        );
        expect(
          result.warnings,
          contains(contains('$maxUserThemeEntries-entry limit')),
        );
      },
    );

    test('degrades gracefully with per-file warnings when invalid UTF-8, bad JSON, and bad Ghostty files sit alongside valid themes', () async {
      final themesDir = await Directory.systemTemp.createTemp(
        'fterm_theme_store_degraded_',
      );
      addTearDown(() => themesDir.delete(recursive: true));

      await File(p.join(themesDir.path, '01_good.ghostty'))
          .writeAsString(_ghosttyPayload(background: '#181825'));
      await File(p.join(themesDir.path, '02_bad_utf8.ghostty'))
          .writeAsBytes(<int>[0xFF, 0xFE, 0xFD]);
      await File(p.join(themesDir.path, '03_bad_json.json'))
          .writeAsString('{not valid json');
      await File(p.join(themesDir.path, '04_bad_ghostty.ghostty'))
          .writeAsString('background = #000000\n');

      final store = IoThemeUserStore(directory: themesDir);
      addTearDown(store.dispose);

      final result = await store.loadUserThemes();
      expect(result.entries.map((e) => e.id), equals(<String>['user:01_good']));
      expect(result.warnings, hasLength(3));
      final joined = result.warnings.join('\n');
      expect(joined, contains('02_bad_utf8.ghostty'));
      expect(joined, contains('03_bad_json.json'));
      expect(joined, contains('04_bad_ghostty.ghostty'));
    });

    test(
      'ensureDirectory throws StateError when disposed before or mid-flight',
      () async {
        final midFlightFuture = store.ensureDirectory();
        await Future<void>.delayed(Duration.zero);
        store.dispose();
        await expectLater(midFlightFuture, throwsStateError);
        expect(await themesDir.exists(), isFalse);

        // Already-disposed calls also reject with StateError.
        await expectLater(store.ensureDirectory(), throwsStateError);
      },
    );
  });
}

void _defineIoWatcherTests() {
  group('IoThemeUserStore watcher (fake_async)', () {
    test('lazily watches, debounces bursts, filters extensions, and cleans up on dispose', () {
      fakeAsync((async) {
        final watchController =
            StreamController<({String path, String? destination})>();
        var watchCalls = 0;
        final store = IoThemeUserStore(
          directory: Directory('/tmp/fake_themes'),
          watchDebounce: const Duration(milliseconds: 150),
          watchDirectory: (_) {
            watchCalls++;
            return watchController.stream;
          },
        );

        final stream = store.watchChanges();
        // Lazy: should not start watching until listened to.
        expect(watchCalls, equals(0));

        final changes = <ThemeDirectoryChange>[];
        final errors = <Object>[];
        final sub = stream.listen(changes.add, onError: errors.add);
        expect(watchCalls, equals(1));

        // Upstream watcher error is forwarded cleanly without killing the session.
        watchController.addError(const FileSystemException('inotify limit'));
        async.flushMicrotasks();
        expect(errors, hasLength(1));
        expect(errors.single, isA<FileSystemException>());

        // Ignored dotfile and unsupported extension do not trigger events.
        watchController.add((
          path: '/tmp/fake_themes/.DS_Store',
          destination: null,
        ));
        watchController.add((
          path: '/tmp/fake_themes/readme.txt',
          destination: null,
        ));
        async.elapse(const Duration(milliseconds: 200));
        expect(changes, isEmpty);

        // Rapid burst coalesces into one sorted batch after 150 ms.
        watchController.add((
          path: '/tmp/fake_themes/z.ghostty',
          destination: null,
        ));
        async.elapse(const Duration(milliseconds: 100));
        watchController.add((
          path: '/tmp/fake_themes/.tmp_swap',
          destination: '/tmp/fake_themes/a.json',
        ));
        async.elapse(const Duration(milliseconds: 100));
        expect(changes, isEmpty);

        async.elapse(const Duration(milliseconds: 50));
        expect(changes, hasLength(1));
        expect(
          changes.single.paths,
          equals(<String>[
            '/tmp/fake_themes/a.json',
            '/tmp/fake_themes/z.ghostty',
          ]),
        );

        // Queue another event, then dispose the store while the watcher is active.
        watchController.add((
          path: '/tmp/fake_themes/pending.ghostty',
          destination: null,
        ));
        async.elapse(const Duration(milliseconds: 50));
        store.dispose();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 300));
        expect(changes, hasLength(1));
        expect(async.pendingTimers, isEmpty);
        expect(watchController.hasListener, isFalse);

        unawaited(sub.cancel());
      });
    });

    test(
      'real watcher startup emits error and closes when themes path is a file',
      () async {
        final tempRoot = await Directory.systemTemp.createTemp(
          'fterm_watch_err_',
        );
        addTearDown(() => tempRoot.delete(recursive: true));
        final blockingFile = File(p.join(tempRoot.path, 'themes'));
        await blockingFile.writeAsString('not-a-directory');

        final store = IoThemeUserStore(directory: Directory(blockingFile.path));
        addTearDown(store.dispose);

        final errors = <Object>[];
        final done = Completer<void>();
        final sub = store.watchChanges().listen(
          (_) {},
          onError: errors.add,
          onDone: done.complete,
        );
        addTearDown(sub.cancel);

        await done.future;
        expect(errors, isNotEmpty);
        expect(errors.single, isA<FileSystemException>());
      },
    );

    test(
      'real watcher starts and disposes cleanly on an existing directory',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'fterm_watch_real_',
        );
        addTearDown(() => tempDir.delete(recursive: true));

        final store = IoThemeUserStore(directory: tempDir);
        final done = Completer<void>();
        final sub = store.watchChanges().listen((_) {}, onDone: done.complete);
        addTearDown(sub.cancel);

        // Give _startAsync a microtask/event turn to attach Directory.watch().
        await Future<void>.delayed(const Duration(milliseconds: 20));
        store.dispose();
        await done.future;
      },
    );
  });
}

void _defineKeyValueThemeUserStoreTests() {
  group('KeyValueThemeUserStore', () {
    test(
      'imports loose Ghostty and JSON bundles, merges IDs, and deletes cleanly',
      () async {
        final backing = <String, String>{};
        final store = KeyValueThemeUserStore(
          read: (key) => backing[key],
          write: (key, value) => backing[key] = value,
        );

        expect(store.themesDirectoryPath, isNull);
        expect((await store.loadUserThemes()).entries, isEmpty);

        final loose = await store.importThemeBytes(
          'Dracula Custom.ghostty',
          _utf8Bytes(_ghosttyPayload(background: '#282A36')),
        );
        expect(loose, hasLength(1));
        expect(loose.single.id, equals('user:dracula_custom'));
        expect(loose.single.theme.id, equals('user:dracula_custom'));
        expect(loose.single.canDelete, isTrue);

        final bundle = await store.importThemeBytes(
          'bundle.json',
          _utf8Bytes(
            _bundleJson(<ThemeCatalogEntry>[
              _makeEntry(
                id: 'dracula_custom',
                name: 'Dracula Custom Replaced',
                background: const Color(0x1E, 0x1F, 0x29),
              ),
              _makeEntry(
                id: 'iterm2:nord_custom',
                name: 'Nord Custom',
                background: const Color(0x2E, 0x34, 0x40),
              ),
            ]),
          ),
        );
        expect(bundle, hasLength(2));

        // Colons and Windows fake paths still classify as JSON bundles (Web URL-path safety).
        final colonJson = await store.importThemeBytes(
          r'C:\fakepath\Theme: Dark.json',
          _utf8Bytes(
            _bundleJson(<ThemeCatalogEntry>[
              _makeEntry(id: 'colon_dark', name: 'Colon Dark'),
            ]),
          ),
        );
        expect(colonJson.single.id, equals('user:colon_dark'));
        expect(await store.deleteUserTheme('user:colon_dark'), isTrue);

        final loaded = await store.loadUserThemes();
        expect(loaded.warnings, isEmpty);
        expect(loaded.entries, hasLength(2));
        final replaced = loaded.entries.firstWhere(
          (e) => e.id == 'user:dracula_custom',
        );
        expect(replaced.name, equals('Dracula Custom Replaced'));
        expect(replaced.theme.name, equals('Dracula Custom Replaced'));
        expect(replaced.canDelete, isTrue);

        expect(await store.deleteUserTheme('user:dracula_custom'), isTrue);
        expect(await store.deleteUserTheme('user:dracula_custom'), isFalse);

        final afterDelete = await store.loadUserThemes();
        expect(
          afterDelete.entries.map((e) => e.id),
          equals(<String>['user:nord_custom']),
        );
      },
    );

    test(
      'enforces 256 KiB UTF-8 quota and recovers after deleteUserTheme',
      () async {
        final backing = <String, String>{};
        final store = KeyValueThemeUserStore(
          read: (key) => backing[key],
          write: (key, value) => backing[key] = value,
        );

        // Generate a large bundle comfortably under 256 KiB, then push over 256 KiB.
        final initialEntries = <ThemeCatalogEntry>[
          for (var i = 0; i < 350; i++)
            _makeEntry(
              id: 'theme_$i',
              name: 'Custom Theme Number ${i.toString().padLeft(4, '0')}',
            ),
        ];
        await store.importThemeBytes(
          'initial.json',
          _utf8Bytes(_bundleJson(initialEntries)),
        );
        final savedBeforeOverflow = backing[userThemesWebStorageKey]!;
        final currentBytes = utf8.encode(savedBeforeOverflow).length;
        expect(currentBytes, lessThan(maxWebUserThemesBytes));

        // Importing another 250 entries crosses the 256 KiB cap.
        final overflowEntries = <ThemeCatalogEntry>[
          for (var i = 350; i < 600; i++)
            _makeEntry(
              id: 'theme_$i',
              name: 'Custom Theme Number ${i.toString().padLeft(4, '0')}',
            ),
        ];
        await expectLater(
          store.importThemeBytes(
            'overflow.json',
            _utf8Bytes(_bundleJson(overflowEntries)),
          ),
          throwsA(
            isA<ThemeStoreQuotaException>().having(
              (e) => e.maxBytes,
              'maxBytes',
              equals(maxWebUserThemesBytes),
            ),
          ),
        );
        // Existing persisted themes must remain intact.
        expect(backing[userThemesWebStorageKey], equals(savedBeforeOverflow));

        // Delete several themes to free space, then import succeeds.
        for (var i = 0; i < 120; i++) {
          expect(await store.deleteUserTheme('user:theme_$i'), isTrue);
        }
        final recovered = await store.importThemeBytes(
          'recovered.ghostty',
          _utf8Bytes(_ghosttyPayload(background: '#121212')),
        );
        expect(recovered.single.id, equals('user:recovered'));
      },
    );

    test('translates QuotaExceededError from write callback', () async {
      final store = KeyValueThemeUserStore(
        read: (_) => null,
        write: (_, _) => throw StateError('DOMException: QuotaExceededError'),
      );
      await expectLater(
        store.importThemeBytes('a.ghostty', _utf8Bytes(_ghosttyPayload())),
        throwsA(isA<ThemeStoreQuotaException>()),
      );
    });

    test('degrades gracefully on load and propagates errors on mutation for malformed storage', () async {
      final backing = <String, String>{
        userThemesWebStorageKey: '{not-valid-json',
      };
      final store = KeyValueThemeUserStore(
        read: (key) => backing[key],
        write: (key, value) => backing[key] = value,
      );
      final result = await store.loadUserThemes();
      expect(result.entries, isEmpty);
      expect(result.degraded, isTrue);
      expect(result.warnings, isNotEmpty);
      expect(result.warnings.single, contains('Failed to parse'));

      // Mutations report corrupt storage instead of silently overwriting it.
      await expectLater(
        store.importThemeBytes('ok.ghostty', _utf8Bytes(_ghosttyPayload())),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains(userThemesWebStorageKey),
          ),
        ),
      );
      await expectLater(
        store.deleteUserTheme('user:anything'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains(userThemesWebStorageKey),
          ),
        ),
      );
      expect(backing[userThemesWebStorageKey], equals('{not-valid-json'));
    });

    test('handles read SecurityError, unsupported extensions, oversized payloads, invalid UTF-8, and entry-count truncation', () async {
      // 1. Read throwing (privacy-mode SecurityError) degrades on load and propagates on mutation.
      final blockedStore = KeyValueThemeUserStore(
        read: (_) => throw StateError('SecurityError: storage denied'),
        write: (_, _) {},
      );
      final blockedResult = await blockedStore.loadUserThemes();
      expect(blockedResult.entries, isEmpty);
      expect(blockedResult.degraded, isTrue);
      expect(blockedResult.warnings.single, contains('SecurityError'));
      await expectLater(
        blockedStore.importThemeBytes(
          'ok.ghostty',
          _utf8Bytes(_ghosttyPayload()),
        ),
        throwsStateError,
      );
      await expectLater(
        blockedStore.deleteUserTheme('user:ok'),
        throwsStateError,
      );

      // 2. Unsupported extension (.txt), oversized loose/JSON imports, and invalid UTF-8.
      final backing = <String, String>{};
      final store = KeyValueThemeUserStore(
        read: (k) => backing[k],
        write: (k, v) => backing[k] = v,
        maxBytes: 10 * 1024 * 1024,
      );
      await expectLater(
        store.importThemeBytes('notes.txt', _utf8Bytes(_ghosttyPayload())),
        throwsFormatException,
      );
      await expectLater(
        store.importThemeBytes(
          'too_big.ghostty',
          Uint8List(maxLooseThemeBytes + 1),
        ),
        throwsA(
          isA<ThemeStoreQuotaException>().having(
            (e) => e.maxBytes,
            'maxBytes',
            equals(maxLooseThemeBytes),
          ),
        ),
      );
      await expectLater(
        store.importThemeBytes(
          'too_big.json',
          Uint8List(maxThemeBundleBytes + 1),
        ),
        throwsA(
          isA<ThemeStoreQuotaException>().having(
            (e) => e.maxBytes,
            'maxBytes',
            equals(maxThemeBundleBytes),
          ),
        ),
      );
      await expectLater(
        store.importThemeBytes(
          'bad.ghostty',
          Uint8List.fromList(<int>[0xFF, 0xFE]),
        ),
        throwsFormatException,
      );

      // 3. Entry-count cap throws ThemeStoreQuotaException with null byteLength/maxBytes.
      final tooMany = <ThemeCatalogEntry>[
        for (var i = 0; i < maxUserThemeEntries + 1; i++)
          _makeEntry(id: 'kv_$i', name: 'KV $i'),
      ];
      final oversizedBundle = _bundleJson(tooMany);
      await expectLater(
        store.importThemeBytes('many.json', _utf8Bytes(oversizedBundle)),
        throwsA(
          isA<ThemeStoreQuotaException>()
              .having((e) => e.byteLength, 'byteLength', isNull)
              .having((e) => e.maxBytes, 'maxBytes', isNull),
        ),
      );

      // 4. Persisted storage already over maxUserThemeEntries truncates with warning.
      backing[userThemesWebStorageKey] = oversizedBundle;
      final truncated = await store.loadUserThemes();
      expect(truncated.degraded, isFalse);
      expect(truncated.entries, hasLength(maxUserThemeEntries));
      expect(
        truncated.warnings,
        contains(contains('Truncated persisted user themes')),
      );
    });

    test(
      'preserves all concurrent imports and deletes without lost updates',
      () async {
        final backing = <String, String>{};
        final store = KeyValueThemeUserStore(
          read: (k) => backing[k],
          write: (k, v) => backing[k] = v,
        );

        await Future.wait(<Future<Object?>>[
          store.importThemeBytes(
            'Alpha.ghostty',
            _utf8Bytes(_ghosttyPayload(background: '#101010')),
          ),
          store.importThemeBytes(
            'Beta.ghostty',
            _utf8Bytes(_ghosttyPayload(background: '#202020')),
          ),
          store.importThemeBytes(
            'Gamma.ghostty',
            _utf8Bytes(_ghosttyPayload(background: '#303030')),
          ),
        ]);
        final afterImports = await store.loadUserThemes();
        expect(
          afterImports.entries.map((e) => e.id),
          unorderedEquals(<String>['user:alpha', 'user:beta', 'user:gamma']),
        );

        final deleted = await Future.wait(<Future<bool>>[
          store.deleteUserTheme('user:alpha'),
          store.deleteUserTheme('user:gamma'),
        ]);
        expect(deleted, equals(<bool>[true, true]));
        final afterDeletes = await store.loadUserThemes();
        expect(
          afterDeletes.entries.map((e) => e.id),
          equals(<String>['user:beta']),
        );
      },
    );
  });
}
