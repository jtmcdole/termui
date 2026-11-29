import 'package:test/test.dart';
import 'package:termui/termui.dart';
import 'package:termui_test/termui_test.dart';
import 'package:termui_shared_examples/widget_book/widget_book_examples.dart';
import 'dart:math';
import 'package:termui/terminal/event.dart' as ui;

class TestPlatform implements WidgetBookPlatform {
  void Function(Duration)? _onTick;

  @override
  void startTicker(void Function(Duration) onTick) {
    _onTick = onTick;
  }

  @override
  void stopTicker() {
    _onTick = null;
  }

  void pumpTicker(Duration duration) {
    _onTick?.call(duration);
  }

  @override
  bool get shouldRenderToTerminal => false;

  @override
  void onFrameRedrawn(Buffer buffer) {}

  @override
  bool handleKeyEvent(Terminal terminal, ui.KeyEvent event) => false;

  @override
  String? get initialPage => null;

  @override
  void onExit() {}

  @override
  Future<void> saveFile(String basename, List<int> bytes) async {}
}

void main() {
  setUp(() {
    FocusManager.instance.setPrimaryFocus(null);
  });

  test('WidgetBook scrolls off screen bug verification', () async {
    final tester = TerminalTester(size: Point(120, 40));
    final platform = TestPlatform();

    tester.run(() async {
      // Instead of pumpWidget, we need to run runWidgetBookShared which uses runPrompt!
      final app = WidgetBookApp(
        terminal: tester.terminal,
        platform: platform,
        isInline: false,
      );

      final runner = PromptRunner<void>(
        terminal: tester.terminal,
        widget: app,
        alternateScreen: true,
      );

      try {
        await tester.runPrompt(runner, () async {
          await tester.pump();

          // Simulate user selecting an item in the sidebar by clicking on the 5th item
          tester.mouseDown(1, 5);
          tester.mouseUp(1, 5);

          await tester.pump();
          platform.pumpTicker(Duration(milliseconds: 16));
          await tester.pump();

          final listViewElement =
              find
                      .byType<ListView>()
                      .apply(collectAllElements(tester.rootElement!))
                      .first
                  as ListViewElement;
          expect(
            listViewElement.selectedIndex,
            greaterThan(0),
            reason: "Sidebar should have responded to keys",
          );
          final originalSelectedIndex = listViewElement.selectedIndex;

          // Move mouse over the sidebar
          tester.mouseMove(5, 5);
          await tester.pump();

          // Ticker rebuilds the app
          platform.pumpTicker(Duration(milliseconds: 16));
          await tester.pump();

          final updatedListViewElement =
              find
                      .byType<ListView>()
                      .apply(collectAllElements(tester.rootElement!))
                      .first
                  as ListViewElement;
          expect(
            updatedListViewElement.selectedIndex,
            equals(originalSelectedIndex),
            reason:
                "Mouse move + ticker rebuild caused the Sidebar ListView selectedIndex to reset to 0! This is the 'scrolls off screen' bug!",
          );

          runner.abort();
        });
      } on PromptAbortedException {
        // Expected
      }
    });
  });

  test('WidgetBook record cast button hit target works', () async {
    final tester = TerminalTester(size: Point(120, 40));
    final platform = TestPlatform();

    tester.run(() async {
      final app = WidgetBookApp(
        terminal: tester.terminal,
        platform: platform,
        isInline: false,
      );

      final runner = PromptRunner<void>(
        terminal: tester.terminal,
        widget: app,
        alternateScreen: true,
      );
      runner.resize(120, 40);

      try {
        await tester.runPrompt(runner, () async {
          await tester.pump();

          // Force a resize event to trigger a rebuild so the WidgetBookApp uses 120x40 instead of 0x0
          runner.resize(120, 40);
          find
              .byType<WidgetBookApp>()
              .apply(collectAllElements(tester.rootElement!))
              .first
              .markNeedsBuild();
          await tester.pump();

          // Get the Text widgets to find the Record Cast button
          var texts = find
              .byType<Text>()
              .apply(collectAllElements(tester.rootElement!))
              .cast<TextElement>();
          var headerText = texts
              .map((e) => (e.widget as Text).data)
              .firstWhere((s) => s.contains('[Record Cast]'), orElse: () => '');
          expect(headerText, contains('⏺ [Record Cast]'));

          // Find the exact X coordinate of the ⏺ symbol
          final startX = headerText.indexOf('⏺');
          expect(startX, greaterThanOrEqualTo(0));

          // Click on the Record Cast button
          tester.mouseDown(startX + 1, 1);
          tester.mouseUp(startX + 1, 1);

          await tester.pump();
          platform.pumpTicker(Duration(milliseconds: 16));
          await tester.pump();

          // Verify the button text changed to Stop Cast
          texts = find
              .byType<Text>()
              .apply(collectAllElements(tester.rootElement!))
              .cast<TextElement>();
          headerText = texts
              .map((e) => (e.widget as Text).data)
              .firstWhere(
                (s) => s.contains('[Stop Cast]') || s.contains('[Record Cast]'),
                orElse: () => '',
              );
          expect(headerText, contains('🔴 [Stop Cast]'));

          // Find the new X coordinate of the 🔴 symbol
          final stopX = headerText.indexOf('🔴');
          expect(stopX, greaterThanOrEqualTo(0));

          // Click on the Stop Cast button
          tester.mouseDown(stopX + 1, 1);
          tester.mouseUp(stopX + 1, 1);

          await tester.pump();
          platform.pumpTicker(Duration(milliseconds: 16));
          await tester.pump();

          // Verify the button text changed back to Record Cast
          texts = find
              .byType<Text>()
              .apply(collectAllElements(tester.rootElement!))
              .cast<TextElement>();
          headerText = texts
              .map((e) => (e.widget as Text).data)
              .firstWhere((s) => s.contains('[Record Cast]'), orElse: () => '');
          expect(headerText, contains('⏺ [Record Cast]'));

          runner.abort();
        });
      } on PromptAbortedException {
        // Expected
      }
    });
  });

  test('WidgetBook MouseCursors highlights and changes OS pointer', () async {
    final tester = TerminalTester(size: Point(120, 40));
    final platform = TestPlatform();

    tester.run(() async {
      final app = WidgetBookApp(
        terminal: tester.terminal,
        platform: platform,
        isInline: false,
      );

      final runner = PromptRunner<void>(
        terminal: tester.terminal,
        widget: app,
        alternateScreen: true,
      );
      runner.resize(120, 40);

      try {
        await tester.runPrompt(runner, () async {
          await tester.pump();
          runner.resize(120, 40);
          find
              .byType<WidgetBookApp>()
              .apply(collectAllElements(tester.rootElement!))
              .first
              .markNeedsBuild();
          await tester.pump();

          // Scroll down to the 17th item in the sidebar by pressing Down 16 times
          for (var i = 0; i < 16; i++) {
            tester.sendKey(LogicalKey.arrowDown);
            await tester.pump();
          }

          // Verify we reached the Mouse Cursors page
          final texts = find
              .byType<Text>()
              .apply(collectAllElements(tester.rootElement!))
              .cast<TextElement>();
          final hasMouseCursorsTitle = texts
              .map((e) => (e.widget as Text).data)
              .any((s) => s.contains('[ DEFAULT ]') || s.contains('[ TEXT ]'));
          expect(hasMouseCursorsTitle, isTrue);

          // Simulate hovering over the [ HELP ] cursor box
          // Layout info: PreviewPane starts at x=31, y=1.
          // help cursor is index 4 (row 1, col 1 in a 3x7 grid)
          // Width: 89, Height: 38
          // colWidth = 29, rowHeight = 5
          // Center of col 1, row 1 is roughly localX = 43, localY = 7
          // absolute x = 31 + 43 = 74, y = 3 + 7 = 10 (event.y = 11)

          final mockBackend = tester.terminal.backend as MockTerminalBackend;
          mockBackend.clearStdout();

          tester.mouseMove(74, 11);
          await tester.pump();
          platform.pumpTicker(Duration(milliseconds: 16));
          await tester.pump();

          // Check if the UI highlighted it and OS pointer changed to "help"
          expect(mockBackend.stdout, contains('\x1b]22;help\x1b\\'));
          // Verify that the UI background is set to the 'charple' highlight color
          expect(mockBackend.stdout, contains('\x1b[48;2;107;80;255m'));

          runner.abort();
        });
      } on PromptAbortedException {
        // Expected
      }
    });
  });

  test(
    'WidgetBook MouseCursors hit testing matches rendered card bounds at 146x39',
    () async {
      final tester = TerminalTester(size: Point(146, 39));
      final platform = TestPlatform();

      Offset globalOrigin(Element element) {
        var dx = 0;
        var dy = 0;
        Element? current = element;
        while (current != null) {
          dx += current.relativeOffset.dx;
          dy += current.relativeOffset.dy;
          current = current.parent;
        }
        return Offset(dx, dy);
      }

      tester.run(() async {
        final app = WidgetBookApp(
          terminal: tester.terminal,
          platform: platform,
          isInline: false,
        );

        final runner = PromptRunner<void>(
          terminal: tester.terminal,
          widget: app,
          alternateScreen: true,
        );
        runner.resize(146, 39);

        try {
          await tester.runPrompt(runner, () async {
            await tester.pump();
            runner.resize(146, 39);
            find
                .byType<WidgetBookApp>()
                .apply(collectAllElements(tester.rootElement!))
                .first
                .markNeedsBuild();
            await tester.pump();

            for (var i = 0; i < 16; i++) {
              tester.sendKey(LogicalKey.arrowDown);
              await tester.pump();
            }

            List<({String label, Rect bounds})> collectCards() {
              final boxes = find
                  .byType<DecoratedBox>()
                  .apply(collectAllElements(tester.rootElement!))
                  .toList();
              final cards = <({String label, Rect bounds})>[];
              for (final box in boxes) {
                final labelEl = find
                    .byType<Text>()
                    .apply(collectAllElements(box))
                    .cast<TextElement>()
                    .firstWhere(
                      (t) => (t.widget as Text).data.contains('['),
                      orElse: () => throw StateError('Missing card label'),
                    );
                final label = (labelEl.widget as Text).data.trim();
                final origin = globalOrigin(box);
                cards.add((
                  label: label,
                  bounds: Rect(
                    origin.dx,
                    origin.dy,
                    box.size.width,
                    box.size.height,
                  ),
                ));
              }
              return cards;
            }

            String? highlightedCardLabel() {
              final boxes = find
                  .byType<DecoratedBox>()
                  .apply(collectAllElements(tester.rootElement!))
                  .toList();
              for (final box in boxes) {
                final widget = box.widget as DecoratedBox;
                if (widget.decoration.backgroundStyle?.background ==
                    CharmColors.charple) {
                  final labelEl = find
                      .byType<Text>()
                      .apply(collectAllElements(box))
                      .cast<TextElement>()
                      .firstWhere((t) => (t.widget as Text).data.contains('['));
                  return (labelEl.widget as Text).data.trim();
                }
              }
              return null;
            }

            final cards = collectCards();
            expect(cards, hasLength(21));

            final mockBackend = tester.terminal.backend as MockTerminalBackend;

            // 1. Exact repro: hovering over [ GRAB ] must highlight [ GRAB ], not [ ALIAS ].
            final grabCard = cards.firstWhere((c) => c.label == '[ GRAB ]');
            mockBackend.clearStdout();
            tester.mouseMove(
              grabCard.bounds.x + grabCard.bounds.width ~/ 2 + 1,
              grabCard.bounds.y + 1 + 1, // 1-based terminal Y on the label row
              drag: false,
            );
            await tester.pump();
            expect(
              highlightedCardLabel(),
              equals('[ GRAB ]'),
              reason: 'Hovering [ GRAB ] at 146x39 should highlight [ GRAB ]',
            );
            expect(mockBackend.stdout, contains('\x1b]22;grab\x1b\\'));

            // 2. Exact repro: hovering over [ ALIAS ] bottom edge must highlight [ ALIAS ], not [ NS-RESIZE ].
            final aliasCard = cards.firstWhere((c) => c.label == '[ ALIAS ]');
            mockBackend.clearStdout();
            tester.mouseMove(
              aliasCard.bounds.x + aliasCard.bounds.width ~/ 2 + 1,
              aliasCard.bounds.y +
                  aliasCard.bounds.height, // 1-based bottom border row
              drag: false,
            );
            await tester.pump();
            expect(
              highlightedCardLabel(),
              equals('[ ALIAS ]'),
              reason:
                  'Hovering [ ALIAS ] bottom edge at 146x39 should highlight [ ALIAS ]',
            );
            expect(mockBackend.stdout, contains('\x1b]22;alias\x1b\\'));

            // 3. Sweep every card's top-left and bottom-right corner at 146x39.
            for (final card in cards) {
              tester.mouseMove(
                card.bounds.x + 1,
                card.bounds.y + 1,
                drag: false,
              );
              await tester.pump();
              expect(
                highlightedCardLabel(),
                equals(card.label),
                reason: 'Top-left corner of ${card.label} should hit itself',
              );

              tester.mouseMove(
                card.bounds.x + card.bounds.width,
                card.bounds.y + card.bounds.height,
                drag: false,
              );
              await tester.pump();
              expect(
                highlightedCardLabel(),
                equals(card.label),
                reason:
                    'Bottom-right corner of ${card.label} should hit itself',
              );
            }

            // 4. Collapsing the terminal so the preview pane lays out to height 0
            // must clear the hover cursor instead of falling back to stale contentHeight.
            mockBackend.clearStdout();
            runner.resize(40, 4);
            await tester.pump();
            tester.mouseMove(20, 4, drag: false);
            await tester.pump();
            expect(mockBackend.stdout, contains('\x1b]22;\x1b\\'));

            runner.abort();
          });
        } on PromptAbortedException {
          // Expected
        }
      });
    },
  );

  test(
    'WidgetBook MouseCursors hit testing covers flex remainder cells at 121x40',
    () async {
      final tester = TerminalTester(size: Point(121, 40));
      final platform = TestPlatform();

      Offset globalOrigin(Element element) {
        var dx = 0;
        var dy = 0;
        Element? current = element;
        while (current != null) {
          dx += current.relativeOffset.dx;
          dy += current.relativeOffset.dy;
          current = current.parent;
        }
        return Offset(dx, dy);
      }

      tester.run(() async {
        final app = WidgetBookApp(
          terminal: tester.terminal,
          platform: platform,
          isInline: false,
        );

        final runner = PromptRunner<void>(
          terminal: tester.terminal,
          widget: app,
          alternateScreen: true,
        );
        runner.resize(121, 40);

        try {
          await tester.runPrompt(runner, () async {
            await tester.pump();
            runner.resize(121, 40);
            find
                .byType<WidgetBookApp>()
                .apply(collectAllElements(tester.rootElement!))
                .first
                .markNeedsBuild();
            await tester.pump();

            for (var i = 0; i < 16; i++) {
              tester.sendKey(LogicalKey.arrowDown);
              await tester.pump();
            }

            Rect cardBounds(String label) {
              final boxes = find
                  .byType<DecoratedBox>()
                  .apply(collectAllElements(tester.rootElement!))
                  .toList();
              for (final box in boxes) {
                final labelEl = find
                    .byType<Text>()
                    .apply(collectAllElements(box))
                    .cast<TextElement>()
                    .firstWhere((t) => (t.widget as Text).data.contains('['));
                if ((labelEl.widget as Text).data.trim() == label) {
                  final origin = globalOrigin(box);
                  return Rect(
                    origin.dx,
                    origin.dy,
                    box.size.width,
                    box.size.height,
                  );
                }
              }
              throw StateError('Card $label not found');
            }

            String? highlightedCardLabel() {
              final boxes = find
                  .byType<DecoratedBox>()
                  .apply(collectAllElements(tester.rootElement!))
                  .toList();
              for (final box in boxes) {
                final widget = box.widget as DecoratedBox;
                if (widget.decoration.backgroundStyle?.background ==
                    CharmColors.charple) {
                  final labelEl = find
                      .byType<Text>()
                      .apply(collectAllElements(box))
                      .cast<TextElement>()
                      .firstWhere((t) => (t.widget as Text).data.contains('['));
                  return (labelEl.widget as Text).data.trim();
                }
              }
              return null;
            }

            // At 121x40, preview pane is 88x36 (88 % 3 == 1, 36 % 7 == 1):
            // Col 2 absorbs +1 remainder column and Row 6 absorbs +1 remainder row.
            final allScrollBounds = cardBounds('[ ALL-SCROLL ]');
            final mockBackend = tester.terminal.backend as MockTerminalBackend;
            mockBackend.clearStdout();

            // Hover the exact bottom-right corner cell of [ ALL-SCROLL ].
            tester.mouseMove(
              allScrollBounds.x + allScrollBounds.width,
              allScrollBounds.y + allScrollBounds.height,
              drag: false,
            );
            await tester.pump();

            expect(
              highlightedCardLabel(),
              equals('[ ALL-SCROLL ]'),
              reason:
                  'Bottom-right remainder cell of [ ALL-SCROLL ] should remain hit-testable',
            );
            expect(mockBackend.stdout, contains('\x1b]22;all-scroll\x1b\\'));

            runner.abort();
          });
        } on PromptAbortedException {
          // Expected
        }
      });
    },
  );

  test(
    'MouseCursorsExample.handleMouseEvent handles out-of-bounds and tiny viewports',
    () {
      final backend = MockTerminalBackend(size: const Point(80, 24));
      final terminal = Terminal(backend);
      final example = MouseCursorsExample()..terminal = terminal;
      const moveEvent = ui.MouseEvent(
        x: 1,
        y: 1,
        button: ui.MouseButton.none,
        type: ui.MouseEventType.move,
      );

      // Zero-size viewport is a safe no-op.
      backend.clearStdout();
      example.handleMouseEvent(moveEvent, 0, 0, 0, 0);
      expect(backend.stdout, isEmpty);

      // Tiny height (< 7) maps to row 6 (the flex remainder recipient) without dividing by zero.
      backend.clearStdout();
      example.handleMouseEvent(moveEvent, 0, 0, 9, 5);
      expect(backend.stdout, contains('\x1b]22;ns-resize\x1b\\'));

      // Moving outside bounds clears hover and emits OSC 22 reset.
      backend.clearStdout();
      example.handleMouseEvent(moveEvent, -1, 0, 9, 5);
      expect(backend.stdout, contains('\x1b]22;\x1b\\'));

      // Collapsing the viewport while hovered also clears hover and resets the pointer.
      example.handleMouseEvent(moveEvent, 0, 0, 9, 5);
      backend.clearStdout();
      example.handleMouseEvent(moveEvent, 0, 0, 0, 0);
      expect(backend.stdout, contains('\x1b]22;\x1b\\'));
    },
  );
}
