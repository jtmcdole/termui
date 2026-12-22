import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/ui/fterm_overlays.dart';
import 'package:fterm/src/ui/settings/connection_emoji_catalog.dart';
import 'package:fterm/src/ui/settings/connection_emoji_picker_panel.dart';
import 'package:fterm/src/ui/settings/fterm_connections_draft_controller.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';
import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;

import 'support/blender_button_test_helpers.dart';

void main() {
  group('ConnectionEmojiCatalog', () {
    test('maintains unique single-grapheme entries, dev-alias search, and OS hints', () {
      expect(ConnectionEmojiCatalog.entries.length, greaterThanOrEqualTo(100));
      final seen = <String>{};
      for (final entry in ConnectionEmojiCatalog.entries) {
        expect(
          seen.add(entry.emoji),
          isTrue,
          reason: 'Duplicate emoji in catalog: ${entry.emoji}',
        );
        expect(
          entry.emoji.normalizedRelayEmoji(),
          equals(entry.emoji),
          reason: 'Catalog emoji must normalize to 1 grapheme: ${entry.emoji}',
        );
      }

      final dockerMatches = ConnectionEmojiCatalog.search(query: 'docker');
      expect(dockerMatches.map((e) => e.emoji), contains('🐳'));
      final linuxMatches = ConnectionEmojiCatalog.search(query: 'linux');
      expect(linuxMatches.map((e) => e.emoji), contains('🐧'));
      final fruitMatches = ConnectionEmojiCatalog.search(
        category: ConnectionEmojiCategory.fruit,
      );
      expect(fruitMatches, isNotEmpty);
      expect(
        fruitMatches.every((e) => e.category == ConnectionEmojiCategory.fruit),
        isTrue,
      );

      expect(
        ConnectionEmojiCatalog.osEmojiShortcutHint(
          isMacOs: false,
          isWindows: true,
        ),
        contains('Win + .'),
      );
      expect(
        ConnectionEmojiCatalog.osEmojiShortcutHint(
          isMacOs: true,
          isWindows: false,
        ),
        contains('Ctrl + ⌘ + Space'),
      );
      expect(
        ConnectionEmojiCatalog.osEmojiShortcutHint(
          isMacOs: false,
          isWindows: false,
        ),
        contains('Ctrl + .'),
      );
    });
  });

  group('ConnectionEmojiPickerPanel', () {
    testWidgets(
      'filters by query and category, selects, clears, and uses Blender controls',
      (tester) async {
        String? selected = '🔥';
        var closed = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 420,
                  child: StatefulBuilder(
                    builder: (_, setState) => ConnectionEmojiPickerPanel(
                      palette: FtermOverlayPalette.fromTerminalTheme(
                        tui.TerminalColorTheme.termuiDark,
                      ),
                      activeEmoji: selected,
                      busy: false,
                      osShortcutHint: 'More emojis: Win + .',
                      onSelect: (emoji) => setState(() => selected = emoji),
                      onClear: () => setState(() => selected = null),
                      onClose: () => setState(() => closed = true),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        expectNoMaterialControls(
          find.byType(ConnectionEmojiPickerPanel),
          context: 'ConnectionEmojiPickerPanel',
        );
        expect(find.text('More emojis: Win + .'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('connections-emoji-search-field')),
          'docker',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('connections-emoji-option-🐳')),
        );
        await tester.pump();
        expect(selected, equals('🐳'));

        await tester.tap(find.byKey(const ValueKey('connections-emoji-clear')));
        await tester.pump();
        expect(selected, isNull);

        await tester.tap(find.byKey(const ValueKey('connections-emoji-close')));
        await tester.pump();
        expect(closed, isTrue);
      },
    );
  });

  group('FtermConnectionsDraftController', () {
    test(
      'defers attach/detach notifications via microtask and respects dispose',
      () async {
        final controller = FtermConnectionsDraftController();
        var dirty = false;
        var saved = 0;
        var discarded = 0;
        var notifications = 0;
        controller.addListener(() => notifications += 1);

        controller.attach(
          hasUnsavedChanges: () => dirty,
          saveDraft: () async {
            saved += 1;
            dirty = false;
            controller.notifyDirtyChanged();
            return true;
          },
          discardDraft: () {
            discarded += 1;
            dirty = false;
            controller.notifyDirtyChanged();
          },
        );
        expect(controller.hasUnsavedChanges, isFalse);

        dirty = true;
        controller.notifyDirtyChanged();
        expect(notifications, equals(1));
        expect(controller.hasUnsavedChanges, isTrue);

        // Detaching while dirty defers notification to a microtask.
        controller.detach();
        expect(notifications, equals(1));
        await Future<void>.delayed(Duration.zero);
        expect(notifications, equals(2));
        expect(controller.hasUnsavedChanges, isFalse);

        // Re-attach, test save/discard, then dispose before deferred detach fires.
        dirty = true;
        controller.attach(
          hasUnsavedChanges: () => dirty,
          saveDraft: () async {
            saved += 1;
            return true;
          },
          discardDraft: () => discarded += 1,
        );
        expect(await controller.saveDraft(), isTrue);
        expect(saved, equals(1));
        controller.discardDraft();
        expect(discarded, equals(1));

        controller.detach();
        controller.dispose();
        await Future<void>.delayed(Duration.zero);
      },
    );
  });
}
