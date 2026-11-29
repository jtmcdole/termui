import 'package:termui/termui.dart';
import 'package:termui/ui/widgets/interactive/selection_controller.dart'
    as legacy_sel;
import 'package:termui/ui/widgets/interactive/terminal_selection_controller.dart'
    as term_sel;
import 'package:test/test.dart';

Buffer _buildSplitBuffer() {
  final splitBuf = Buffer(40, 10);
  for (var y = 0; y < 10; y++) {
    splitBuf.setCharacter(15, y, '│');
  }
  for (var x = 16; x < 40; x++) {
    splitBuf.setCharacter(x, 5, '─');
  }
  return splitBuf;
}

void main() {
  group('TerminalSelectionController', () {
    late TerminalSelectionController controller;

    setUp(() {
      controller = TerminalSelectionController();
    });

    tearDown(() {
      controller.dispose();
    });

    test(
      'exports match across termui, selection_controller, and terminal_selection_controller',
      () {
        expect(SelectionMode.normal, same(SelectionMode.character));
        expect(SelectionMode.stream, same(SelectionMode.character));
        expect(SelectionMode.box, same(SelectionMode.block));
        expect(
          legacy_sel.SelectionMode.character,
          same(term_sel.SelectionMode.character),
        );
        expect(const SelectionPoint(2, 3), equals(const SelectionPoint(2, 3)));
        expect(
          const SelectionRegion(minCol: 1, maxCol: 5, minRow: 2, maxRow: 6),
          equals(
            const SelectionRegion(minCol: 1, maxCol: 5, minRow: 2, maxRow: 6),
          ),
        );
      },
    );

    test('initial state has no selection', () {
      expect(controller.hasSelection, isFalse);
      expect(controller.isSelecting, isFalse);
      expect(controller.anchor, isNull);
      expect(controller.focus, isNull);
      expect(controller.region, isNull);
      expect(controller.isCellSelected(0, 0), isFalse);
      expect(controller.containsCell(0, 0), isFalse);
    });

    group('Stream / character selection mode', () {
      test('single row selection', () {
        controller.startSelection(2, 1, mode: SelectionMode.stream);
        expect(controller.isSelecting, isTrue);
        expect(controller.hasSelection, isFalse);

        controller.updateSelection(5, 1);
        expect(controller.hasSelection, isTrue);

        expect(controller.isCellSelected(1, 1), isFalse);
        expect(controller.isCellSelected(2, 1), isTrue);
        expect(controller.containsCell(3, 1), isTrue);
        expect(controller.isCellSelected(5, 1), isTrue);
        expect(controller.isCellSelected(6, 1), isFalse);
        expect(controller.isCellSelected(3, 0), isFalse);
        expect(controller.isCellSelected(3, 2), isFalse);
      });

      test('multi-row forward and backward selection', () {
        controller.startSelection(5, 1, mode: SelectionMode.character);
        controller.updateSelection(3, 3);

        expect(controller.isCellSelected(4, 1), isFalse);
        expect(controller.isCellSelected(5, 1), isTrue);
        expect(controller.isCellSelected(10, 1), isTrue);
        expect(controller.isCellSelected(0, 2), isTrue);
        expect(controller.isCellSelected(3, 3), isTrue);
        expect(controller.isCellSelected(4, 3), isFalse);

        controller.startSelection(3, 3, mode: SelectionMode.stream);
        controller.updateSelection(5, 1);
        expect(controller.isCellSelected(5, 1), isTrue);
        expect(controller.isCellSelected(3, 3), isTrue);
        expect(controller.isCellSelected(4, 3), isFalse);
      });

      test('line and word selection modes', () {
        final buf = Buffer(20, 4);
        buf.writeString(0, 0, 'alpha beta gamma    ', const Style());
        buf.writeString(0, 1, 'second line text    ', const Style());

        controller.startSelection(3, 0, mode: SelectionMode.line);
        controller.updateSelection(2, 1);
        expect(controller.containsCell(0, 0), isTrue);
        expect(controller.containsCell(19, 1), isTrue);
        expect(
          controller.extractSelectedText(buf),
          equals('alpha beta gamma\nsecond line text'),
        );

        controller.selectWord(buf, 7, 0);
        expect(controller.mode, equals(SelectionMode.word));
        expect(controller.extractSelectedText(buf), equals('beta'));
      });

      test(
        'selectWord and updateWordSelection handle wide CJK words, forward/backward drags, and direction reversal',
        () {
          final buf = Buffer(24, 3);
          buf.writeString(0, 0, 'alpha beta gamma', const Style());
          // Row 1: 'hi 日本語 ok' -> cols: 0='h',1='i',2=' ',3='日',4='',5='本',6='',7='語',8='',9=' ',10='o',11='k'
          buf.writeString(0, 1, 'hi 日本語 ok', const Style());
          buf.writeString(0, 2, 'tail word', const Style());

          // 1. Wide CJK word selection hitting both lead and continuation columns.
          controller.selectWord(buf, 5, 1); // lead of '本'
          expect(controller.anchor, equals(const SelectionPoint(3, 1)));
          expect(controller.focus, equals(const SelectionPoint(8, 1)));
          expect(controller.extractSelectedText(buf), equals('日本語'));

          controller.selectWord(buf, 6, 1); // continuation '' of '本'
          expect(controller.anchor, equals(const SelectionPoint(3, 1)));
          expect(controller.focus, equals(const SelectionPoint(8, 1)));
          expect(controller.extractSelectedText(buf), equals('日本語'));

          // 2. Same-row forward drag, backward drag, and reversal back over anchor word.
          var notifications = 0;
          void listener() => notifications++;
          controller.addListener(listener);

          controller.selectWord(buf, 7, 0); // 'beta' (6..9)
          expect(notifications, equals(1));
          expect(controller.extractSelectedText(buf), equals('beta'));

          // Drag forward to 'gamma' (11..15).
          controller.updateWordSelection(buf, 12, 0);
          expect(notifications, equals(2));
          expect(controller.anchor, equals(const SelectionPoint(6, 0)));
          expect(controller.focus, equals(const SelectionPoint(15, 0)));
          expect(controller.extractSelectedText(buf), equals('beta gamma'));

          // Redundant update on same word skips listener notification.
          controller.updateWordSelection(buf, 14, 0);
          expect(notifications, equals(2));

          // Reverse backward onto initial word 'beta' (6..9).
          controller.updateWordSelection(buf, 8, 0);
          expect(notifications, equals(3));
          expect(controller.anchor, equals(const SelectionPoint(6, 0)));
          expect(controller.focus, equals(const SelectionPoint(9, 0)));
          expect(controller.extractSelectedText(buf), equals('beta'));

          // Continue dragging backward to 'alpha' (0..4).
          controller.updateWordSelection(buf, 2, 0);
          expect(notifications, equals(4));
          expect(controller.anchor, equals(const SelectionPoint(9, 0)));
          expect(controller.focus, equals(const SelectionPoint(0, 0)));
          expect(controller.extractSelectedText(buf), equals('alpha beta'));

          // Drag forward into row 1 onto CJK continuation col 6 ('本').
          controller.updateWordSelection(buf, 6, 1);
          expect(controller.anchor, equals(const SelectionPoint(6, 0)));
          expect(controller.focus, equals(const SelectionPoint(8, 1)));
          expect(
            controller.extractSelectedText(buf),
            equals('beta gamma\nhi 日本語'),
          );

          // Anchor on row 1 CJK word ('日本語', 3..8) and drag backward to row 0 'gamma' (11..15).
          controller.selectWord(buf, 4, 1);
          controller.updateWordSelection(buf, 13, 0);
          expect(controller.anchor, equals(const SelectionPoint(8, 1)));
          expect(controller.focus, equals(const SelectionPoint(11, 0)));
          expect(controller.extractSelectedText(buf), equals('gamma\nhi 日本語'));

          // Region clamping confines word drag bounds.
          const region = SelectionRegion(
            minCol: 3,
            maxCol: 10,
            minRow: 1,
            maxRow: 2,
          );
          controller.selectWord(buf, 4, 1, region: region);
          expect(controller.extractSelectedText(buf), equals('日本語'));
          controller.updateWordSelection(buf, 20, 2);
          expect(controller.focus, equals(const SelectionPoint(10, 2)));

          // startSelection clears _wordAnchor so subsequent updateWordSelection
          // uses the new anchor instead of the stale word span.
          controller.startSelection(0, 0);
          controller.updateWordSelection(buf, 13, 0);
          expect(controller.anchor, equals(const SelectionPoint(0, 0)));
          expect(controller.focus, equals(const SelectionPoint(15, 0)));
          expect(
            controller.extractSelectedText(buf),
            equals('alpha beta gamma'),
          );

          controller.removeListener(listener);
        },
      );
    });

    group('Block / box selection mode', () {
      test('rectangular box selection forward and backward', () {
        controller.startSelection(2, 1, mode: SelectionMode.box);
        controller.updateSelection(5, 3);

        expect(controller.isCellSelected(2, 1), isTrue);
        expect(controller.isCellSelected(5, 3), isTrue);
        expect(controller.isCellSelected(3, 2), isTrue);
        expect(controller.isCellSelected(1, 2), isFalse);
        expect(controller.isCellSelected(6, 2), isFalse);
        expect(controller.isCellSelected(3, 0), isFalse);
        expect(controller.isCellSelected(3, 4), isFalse);

        controller.startSelection(5, 3, mode: SelectionMode.block);
        controller.updateSelection(2, 1);
        expect(controller.isCellSelected(2, 1), isTrue);
        expect(controller.isCellSelected(5, 3), isTrue);
      });
    });

    group('Region clipping', () {
      const region = SelectionRegion(
        minCol: 10,
        maxCol: 20,
        minRow: 5,
        maxRow: 15,
      );

      test('clamps start and update coordinates within region', () {
        controller.startSelection(
          5,
          2,
          mode: SelectionMode.stream,
          region: region,
        );
        expect(controller.anchor, equals(const SelectionPoint(10, 5)));

        controller.updateSelection(25, 18);
        expect(controller.focus, equals(const SelectionPoint(20, 15)));
      });

      test('confines stream and block selection to region', () {
        controller.startSelection(
          12,
          6,
          mode: SelectionMode.stream,
          region: region,
        );
        controller.updateSelection(18, 8);

        expect(controller.isCellSelected(9, 7), isFalse);
        expect(controller.isCellSelected(21, 7), isFalse);
        expect(controller.isCellSelected(10, 7), isTrue);
        expect(controller.isCellSelected(20, 7), isTrue);
        expect(controller.isCellSelected(18, 8), isTrue);
        expect(controller.isCellSelected(19, 8), isFalse);

        controller.startSelection(
          12,
          6,
          mode: SelectionMode.block,
          region: region,
        );
        controller.updateSelection(25, 9);
        expect(controller.isCellSelected(20, 9), isTrue);
        expect(controller.isCellSelected(21, 9), isFalse);
      });
    });

    group('Selectable regions, Viewports, and resolveRegionForCell', () {
      test(
        'Viewport and nested Viewport register accurate root selectableRegions and clear resets them',
        () {
          final root = Buffer(80, 24);
          root.registerSelectableRegion(const Rect(0, 0, 0, 10)); // ignored
          expect(root.selectableRegions, isEmpty);

          final outer = Viewport(root, const Rect(10, 4, 50, 16));
          final inner = Viewport(outer, const Rect(5, 2, 20, 8));
          inner.writeString(0, 0, 'Nested', const Style());

          expect(
            root.selectableRegions,
            equals([const Rect(10, 4, 50, 16), const Rect(15, 6, 20, 8)]),
          );

          // Smallest-area matching sub-region wins for (18, 8).
          final resolvedInner =
              TerminalSelectionController.resolveRegionForCell(root, 18, 8);
          expect(
            resolvedInner,
            equals(
              const SelectionRegion(
                minCol: 15,
                maxCol: 34,
                minRow: 6,
                maxRow: 13,
              ),
            ),
          );

          // In outer but outside inner -> resolves to outer.
          final resolvedOuter =
              TerminalSelectionController.resolveRegionForCell(root, 12, 5);
          expect(
            resolvedOuter,
            equals(
              const SelectionRegion(
                minCol: 10,
                maxCol: 59,
                minRow: 4,
                maxRow: 19,
              ),
            ),
          );

          // Block/box mode returns null so Alt+Drag is never clamped automatically.
          expect(
            TerminalSelectionController.resolveRegionForCell(
              root,
              18,
              8,
              mode: SelectionMode.block,
            ),
            isNull,
          );

          root.clear();
          expect(root.selectableRegions, isEmpty);
        },
      );

      test(
        'Buffer.registerSelectableRegion deduplicates in O(1), upgrades zIndex, and stays in sync across clear/clearMetadata',
        () {
          final buf = Buffer(80, 2000);
          const r1 = Rect(0, 0, 20, 10);
          const r2 = Rect(20, 0, 20, 10);

          buf.registerSelectableRegion(r1, zIndex: 2);
          buf.registerSelectableRegion(r2, zIndex: 1);
          // Duplicate with lower zIndex keeps existing zIndex.
          buf.registerSelectableRegion(r1, zIndex: 0);
          expect(buf.selectableRegions, equals([r1, r2]));
          expect(buf.selectableRegionZIndexAt(0), equals(2));
          expect(buf.selectableRegionZIndexAt(1), equals(1));

          // Duplicate with higher zIndex upgrades zIndex in place without duplicating.
          buf.registerSelectableRegion(r1, zIndex: 7);
          expect(buf.selectableRegions, equals([r1, r2]));
          expect(buf.selectableRegionZIndexAt(0), equals(7));

          // clearMetadata resets regions, zIndices, and dedup index together.
          buf.clearMetadata();
          expect(buf.selectableRegions, isEmpty);
          buf.registerSelectableRegion(r1, zIndex: 1);
          expect(buf.selectableRegions, equals([r1]));
          expect(buf.selectableRegionZIndexAt(0), equals(1));

          // clear resets regions, zIndices, and dedup index together.
          buf.clear();
          expect(buf.selectableRegions, isEmpty);
          buf.registerSelectableRegion(r1, zIndex: 3);
          expect(buf.selectableRegions, equals([r1]));
          expect(buf.selectableRegionZIndexAt(0), equals(3));

          // Many distinct and duplicate registrations remain deduplicated with accurate zIndices.
          buf.clear();
          const count = 2000;
          for (var y = 0; y < count; y++) {
            buf.registerSelectableRegion(Rect(0, y, 80, 1), zIndex: 1);
          }
          for (var y = 0; y < count; y++) {
            buf.registerSelectableRegion(Rect(0, y, 80, 1), zIndex: y % 5);
          }
          expect(buf.selectableRegions.length, equals(count));
          expect(buf.selectableRegionZIndexAt(0), equals(1));
          expect(buf.selectableRegionZIndexAt(4), equals(4));
        },
      );

      test(
        'Viewport(registerSelectableRegion: false) clips writes without registering selectableRegions',
        () {
          final root = Buffer.blank(40, 10);
          final clipOnly = Viewport(
            root,
            const Rect(2, 1, 6, 1),
            registerSelectableRegion: false,
          );
          clipOnly.writeString(0, 0, 'ABCDEFGHIJ\nNEXT', const Style());

          // Writes are still clipped to the viewport bounds.
          expect(
            [for (var x = 2; x < 8; x++) root.getCharacter(x, 1)].join(),
            equals('ABCDEF'),
          );
          expect(root.getCharacter(8, 1), equals(' '));
          expect(root.getCharacter(2, 2), equals(' '));

          // Clip-only viewport did not register itself in selectableRegions.
          expect(root.selectableRegions, isEmpty);

          // Explicit nested registration through a clip-only viewport still
          // clips and forwards to the parent.
          clipOnly.registerSelectableRegion(const Rect(0, 0, 10, 5), zIndex: 3);
          expect(root.selectableRegions, equals([const Rect(2, 1, 6, 1)]));
          expect(root.selectableRegionZIndexAt(0), equals(3));

          // Nested inside an outer selectable Viewport, a clip-only child
          // preserves only the outer selectable region.
          root.clear();
          final outer = Viewport(root, const Rect(1, 1, 20, 6));
          Viewport(
            outer,
            const Rect(0, 0, 20, 1),
            registerSelectableRegion: false,
          );
          expect(root.selectableRegions, equals([const Rect(1, 1, 20, 6)]));
        },
      );

      test(
        'Compositor propagates selectableRegions across layers and prioritizes higher-zIndex modals over occluded background panes',
        () {
          final bgLayer = Buffer.blank(80, 24);
          Viewport(bgLayer, const Rect(0, 0, 30, 24)); // area 720, zIndex 0
          Viewport(bgLayer, const Rect(31, 0, 49, 24)); // zIndex 0

          // Larger modal (50x18 = area 900 > 720) floating at zIndex 10 over both panes.
          final modalLayer = Buffer(50, 18);
          Viewport(modalLayer, const Rect(1, 1, 48, 16)); // area 768 > 720!

          final target = Buffer.blank(80, 24);
          Compositor().composite(
            target: target,
            layers: [
              LayeredBuffer(buffer: bgLayer, x: 0, y: 0, zIndex: 0),
              LayeredBuffer(buffer: modalLayer, x: 10, y: 3, zIndex: 10),
            ],
          );

          // Unoccluded left pane cell (5, 5) resolves to left pane (0..29).
          expect(
            TerminalSelectionController.resolveRegionForCell(target, 5, 5),
            equals(
              const SelectionRegion(
                minCol: 0,
                maxCol: 29,
                minRow: 0,
                maxRow: 23,
              ),
            ),
          );

          // Cell (20, 8) inside the modal resolves to modal content (11..58, 4..19)
          // rather than getting sliced at col 29 by the occluded smaller-area background pane!
          expect(
            TerminalSelectionController.resolveRegionForCell(target, 20, 8),
            equals(
              const SelectionRegion(
                minCol: 11,
                maxCol: 58,
                minRow: 4,
                maxRow: 19,
              ),
            ),
          );
        },
      );

      test(
        'resolveRegionForCell clamps vertical/box dividers but NEVER clamps plain shell horizontal rules',
        () {
          // 1. Plain shell output with a full-width horizontal rule (no vertical dividers):
          final shellBuf = Buffer(40, 10);
          shellBuf.writeString(0, 2, 'commit 12345', const Style());
          shellBuf.writeString(0, 4, '─' * 40, const Style());
          shellBuf.writeString(0, 6, 'diff --git a/foo b/foo', const Style());

          expect(
            TerminalSelectionController.resolveRegionForCell(shellBuf, 5, 2),
            isNull,
          );

          // 2. Split panes with vertical divider at col 15 and horizontal split in right pane at row 5:
          final splitBuf = _buildSplitBuffer();

          final leftPane = TerminalSelectionController.resolveRegionForCell(
            splitBuf,
            5,
            3,
          );
          expect(
            leftPane,
            equals(
              const SelectionRegion(
                minCol: 0,
                maxCol: 14,
                minRow: 0,
                maxRow: 9,
              ),
            ),
          );

          final rightTopPane = TerminalSelectionController.resolveRegionForCell(
            splitBuf,
            20,
            2,
          );
          expect(
            rightTopPane,
            equals(
              const SelectionRegion(
                minCol: 16,
                maxCol: 39,
                minRow: 0,
                maxRow: 4,
              ),
            ),
          );

          // Block mode ignores dividers.
          expect(
            TerminalSelectionController.resolveRegionForCell(
              splitBuf,
              20,
              2,
              mode: SelectionMode.box,
            ),
            isNull,
          );
        },
      );
    });

    group('extractSelectedText / extractText', () {
      late Buffer buffer;

      setUp(() {
        buffer = Buffer(20, 10);
        buffer.writeString(0, 0, 'Hello World         ', const Style());
        buffer.writeString(0, 1, 'Secret Code: 1234   ', const Style());
        buffer.writeString(0, 2, 'Line Three Here     ', const Style());

        for (var x = 13; x <= 16; x++) {
          buffer.setModifiers(x, 1, Modifier.hidden);
        }
      });

      test('extracts stream, hidden, block, and skips kitty placeholders', () {
        controller.startSelection(6, 0, mode: SelectionMode.stream);
        controller.updateSelection(10, 1);
        expect(
          controller.extractSelectedText(buffer),
          equals('World\nSecret Code'),
        );

        controller.startSelection(0, 1, mode: SelectionMode.stream);
        controller.updateSelection(16, 1);
        expect(
          controller.extractText(buffer, includeHidden: true),
          equals('Secret Code: 1234'),
        );
        expect(
          controller.extractSelectedText(buffer, includeHidden: false),
          equals('Secret Code: '),
        );

        controller.startSelection(0, 0, mode: SelectionMode.block);
        controller.updateSelection(4, 2);
        expect(controller.extractText(buffer), equals('Hello\nSecre\nLine'));

        buffer.writeString(0, 3, 'AB[IMAGE]CD         ', const Style());
        for (var x = 2; x <= 8; x++) {
          buffer.setModifiers(x, 3, Modifier.kittyPlaceholder);
        }
        controller.startSelection(0, 3, mode: SelectionMode.stream);
        controller.updateSelection(10, 3);
        expect(controller.extractText(buffer), equals('ABCD'));
      });

      test(
        'block extraction trims trailing spaces while preserving leading indentation across direct and offset buffer paths',
        () {
          final indented = Buffer(20, 5);
          indented.writeString(0, 0, '    alpha   ', const Style());
          indented.writeString(0, 1, '      beta  ', const Style());
          indented.writeString(0, 2, '            ', const Style());
          indented.writeString(0, 3, '    gamma   ', const Style());

          // Direct _extractBlockText path (topVirtualRow == 0, leftVirtualCol == 0).
          controller
            ..startSelection(0, 0, mode: SelectionMode.block)
            ..updateSelection(11, 3, mode: SelectionMode.block);
          expect(
            controller.extractSelectedText(indented),
            equals('    alpha\n      beta\n\n    gamma'),
          );

          // Offset _extractOffsetBufferText path with topVirtualRow != 0 (partial width).
          controller
            ..startSelection(0, 10, mode: SelectionMode.block)
            ..updateSelection(11, 13, mode: SelectionMode.block);
          expect(
            controller.extractSelectedText(indented, topVirtualRow: 10),
            equals('    alpha\n      beta\n\n    gamma'),
          );

          // Offset _extractOffsetBufferText path with leftVirtualCol != 0.
          controller
            ..startSelection(4, 5, mode: SelectionMode.block)
            ..updateSelection(12, 8, mode: SelectionMode.block);
          expect(
            controller.extractSelectedText(
              indented,
              topVirtualRow: 5,
              leftVirtualCol: 2,
            ),
            equals('  alpha\n    beta\n\n  gamma'),
          );
        },
      );
    });

    group('Listeners and notifications', () {
      test('notifies listeners on start, update, and clear', () {
        var notifyCount = 0;
        void listener() => notifyCount++;

        controller.addListener(listener);
        controller.startSelection(1, 1);
        expect(notifyCount, equals(1));

        controller.updateSelection(2, 2);
        expect(notifyCount, equals(2));

        controller.updateSelection(2, 2);
        expect(notifyCount, equals(2));

        controller.clearSelection();
        expect(notifyCount, equals(3));

        controller.clearSelection();
        expect(notifyCount, equals(3));

        controller.removeListener(listener);
        controller.startSelection(3, 3);
        expect(notifyCount, equals(3));
      });
    });

    group('Virtual offsets, wide snapping, and resolveLinkSpanAt', () {
      test(
        'visibleRowSpans and extractVirtualText handle scrollback offsets, soft wraps, and wide graphemes',
        () {
          final lines = <VirtualLineSlice>[
            (
              isWrapped: false,
              characters: ['A', '🔥', '', 'B', 'Z'],
              uris: null,
            ),
            (
              isWrapped: true,
              characters: ['C', 'D', ' ', ' ', ' '],
              uris: null,
            ),
            (
              isWrapped: false,
              characters: ['E', 'F', ' ', ' ', ' '],
              uris: null,
            ),
          ];
          VirtualLineSlice? lookup(int y) =>
              y >= 0 && y < lines.length ? lines[y] : null;

          // Select from right-half continuation of '🔥' (col 2, row 0) through (col 1, row 2).
          controller.startSelection(2, 0, mode: SelectionMode.normal);
          controller.updateSelection(1, 2);
          expect(controller.extractVirtualText(lookup, cols: 5), '🔥BZCD\nEF');

          // Viewport showing virtual rows 0..1:
          final viewport = Buffer.blank(5, 2)
            ..writeString(0, 0, 'A🔥BZ', const Style())
            ..writeString(0, 1, 'CD', const Style());
          expect(
            controller.visibleRowSpans(viewport, topVirtualRow: 0),
            equals([(0, 1, 4), (1, 0, 4)]),
          );
          expect(controller.containsCell(2, 0, topVirtualRow: 0), isTrue);
          expect(controller.containsCell(0, 0, topVirtualRow: 1), isTrue);
        },
      );

      test(
        'resolveLinkSpanAt resolves contiguous OSC 8 spans across wraps before plain-text https and mailto',
        () {
          final lines = <VirtualLineSlice>[
            (
              isWrapped: false,
              characters: 'See Click'.split(''),
              uris: [
                null,
                null,
                null,
                null,
                ...List<String?>.filled(5, 'https://dart.dev/docs'),
              ],
            ),
            (
              isWrapped: true,
              characters: ' Here mailto:dev@dart.dev!'.split(''),
              uris: [
                ...List<String?>.filled(5, 'https://dart.dev/docs'),
                ...List<String?>.filled(21, null),
              ],
            ),
            (
              isWrapped: false,
              characters: 'Evil https://safe.example/ok'.split(''),
              uris: [
                ...List<String?>.filled(4, 'javascript:alert(1)'),
                ...List<String?>.filled(24, null),
              ],
            ),
          ];
          VirtualLineSlice? lookup(int y) =>
              y >= 0 && y < lines.length ? lines[y] : null;

          // 1. Multi-row wrapped OSC 8 span resolves full start..end across rows 0..1.
          final osc8Span = TerminalSelectionController.resolveLinkSpanAt(
            lookup: lookup,
            col: 2,
            virtualRow: 1,
          );
          expect(
            osc8Span,
            equals((
              uri: 'https://dart.dev/docs',
              startCol: 4,
              startRow: 0,
              endCol: 4,
              endRow: 1,
            )),
          );

          // 2. Plain-text mailto: fallback strips trailing '!'.
          final mailtoSpan = TerminalSelectionController.resolveLinkSpanAt(
            lookup: lookup,
            col: 12,
            virtualRow: 1,
          );
          expect(
            mailtoSpan,
            equals((
              uri: 'mailto:dev@dart.dev',
              startCol: 6,
              startRow: 1,
              endCol: 24,
              endRow: 1,
            )),
          );

          // 3. Hostile javascript: OSC 8 URI is rejected, while plain https:// works.
          expect(
            TerminalSelectionController.resolveLinkSpanAt(
              lookup: lookup,
              col: 1,
              virtualRow: 2,
            ),
            isNull,
          );
          expect(
            TerminalSelectionController.resolveLinkSpanAt(
              lookup: lookup,
              col: 10,
              virtualRow: 2,
            )?.uri,
            equals('https://safe.example/ok'),
          );
        },
      );

      test(
        'extractVirtualText preserves newlines across split-pane rows even when line.isWrapped is true',
        () {
          final lines = <VirtualLineSlice>[
            (
              isWrapped: false,
              characters: 'Left0│Right0'.split(''),
              uris: null,
            ),
            (isWrapped: true, characters: 'Left1│Right1'.split(''), uris: null),
            (isWrapped: true, characters: 'Left2│Right2'.split(''), uris: null),
          ];
          VirtualLineSlice? lookup(int y) =>
              y >= 0 && y < lines.length ? lines[y] : null;

          controller
            ..startSelection(
              0,
              0,
              mode: SelectionMode.normal,
              region: const SelectionRegion(
                minCol: 0,
                maxCol: 4,
                minRow: 0,
                maxRow: 2,
              ),
            )
            ..updateSelection(4, 2);

          expect(
            controller.extractVirtualText(lookup, cols: 12),
            equals('Left0\nLeft1\nLeft2'),
          );
        },
      );

      test(
        'clearSelection resets mode to character and block updateSelection ignores pane region clamping',
        () {
          controller
            ..startSelection(
              1,
              1,
              mode: SelectionMode.character,
              region: const SelectionRegion(
                minCol: 0,
                maxCol: 4,
                minRow: 0,
                maxRow: 3,
              ),
            )
            ..updateSelection(9, 6, mode: SelectionMode.block);
          expect(controller.mode, equals(SelectionMode.block));
          expect(controller.focus, equals(const SelectionPoint(9, 6)));

          controller.clearSelection();
          expect(controller.hasSelection, isFalse);
          expect(controller.mode, equals(SelectionMode.character));
        },
      );

      test(
        'selectWord and updateWordSelection anchor in virtual rows across scrollback shifts',
        () {
          final viewportA = Buffer.blank(20, 4)
            ..writeString(0, 1, 'alpha beta gamma', const Style());
          controller.selectWord(viewportA, 7, 1, topVirtualRow: 50);
          expect(controller.mode, equals(SelectionMode.word));
          expect(controller.anchor, equals(const SelectionPoint(6, 51)));
          expect(controller.focus, equals(const SelectionPoint(9, 51)));

          // Viewport scrolls down so virtual row 51 is off-screen above (topVirtualRow: 60).
          final viewportB = Buffer.blank(20, 4)
            ..writeString(0, 2, 'delta omega zeta', const Style());
          controller.updateWordSelection(viewportB, 7, 2, topVirtualRow: 60);
          expect(controller.anchor, equals(const SelectionPoint(6, 51)));
          expect(controller.focus, equals(const SelectionPoint(10, 62)));
        },
      );

      test(
        'resolveRegionForCell translates enclosed horizontal borders to virtual rows and opens uncapped scrollback bounds',
        () {
          // 1. Enclosed box with top (row 0) and bottom (row 3) horizontal borders:
          final boxed = Buffer.blank(12, 4)
            ..writeString(0, 0, '┌──────────┐', const Style())
            ..writeString(0, 1, '│inside    │', const Style())
            ..writeString(0, 2, '│box       │', const Style())
            ..writeString(0, 3, '└──────────┘', const Style());
          final enclosed = TerminalSelectionController.resolveRegionForCell(
            boxed,
            2,
            1,
            topVirtualRow: 100,
            openVerticalScrollback: true,
          );
          expect(
            enclosed,
            equals(
              const SelectionRegion(
                minCol: 1,
                maxCol: 10,
                minRow: 101,
                maxRow: 102,
              ),
            ),
          );

          // 2. Uncapped vertical split (no horizontal borders) opens vertical range across scrollback:
          final split = Buffer.blank(12, 3)
            ..writeString(0, 0, 'left │right ', const Style())
            ..writeString(0, 1, 'pane │pane  ', const Style())
            ..writeString(0, 2, 'text │text  ', const Style());
          final openSplit = TerminalSelectionController.resolveRegionForCell(
            split,
            2,
            1,
            topVirtualRow: 100,
            openVerticalScrollback: true,
          );
          expect(
            openSplit,
            equals(
              const SelectionRegion(
                minCol: 0,
                maxCol: 4,
                minRow: 0,
                maxRow: 0x3FFFFFFF,
              ),
            ),
          );
        },
      );

      test(
        'extractVirtualText trims trailing spaces in block mode and unwraps full-width soft-wrapped rows',
        () {
          final lines = <VirtualLineSlice>[
            (isWrapped: false, characters: 'hello '.split(''), uris: null),
            (isWrapped: true, characters: 'world '.split(''), uris: null),
            (isWrapped: true, characters: 'again '.split(''), uris: null),
            (isWrapped: false, characters: 'next  '.split(''), uris: null),
          ];
          VirtualLineSlice? lookup(int y) =>
              y >= 0 && y < lines.length ? lines[y] : null;

          // Full-width block selection unwraps soft-wrapped rows, preserves
          // wrap-boundary spaces so words do not glue together, and trims
          // trailing spaces on non-joined rows.
          controller
            ..startSelection(0, 0, mode: SelectionMode.block)
            ..updateSelection(5, 3, mode: SelectionMode.block);
          expect(
            controller.extractVirtualText(lookup, cols: 6),
            equals('hello world again\nnext'),
          );

          // Dragging past maxBound still unwraps soft-wrapped rows.
          controller
            ..startSelection(0, 0, mode: SelectionMode.block)
            ..updateSelection(20, 1, mode: SelectionMode.block);
          expect(
            controller.extractVirtualText(lookup, cols: 6),
            equals('hello world'),
          );

          // Selecting only row 0 trims its trailing space even though
          // unselected row 1 has isWrapped == true.
          controller
            ..startSelection(0, 0, mode: SelectionMode.block)
            ..updateSelection(5, 0, mode: SelectionMode.block);
          expect(
            controller.extractVirtualText(lookup, cols: 6),
            equals('hello'),
          );

          // Non-zero left column (partial-width box starting after minBound)
          // must NOT unwrap across soft-wrapped rows, because columns
          // [minBound, rawStart) on a wrapped row hold continuation content.
          final gutterLines = <VirtualLineSlice>[
            (isWrapped: false, characters: '| hi  '.split(''), uris: null),
            (isWrapped: true, characters: '| all '.split(''), uris: null),
          ];
          VirtualLineSlice? gutterLookup(int y) =>
              y >= 0 && y < gutterLines.length ? gutterLines[y] : null;
          controller
            ..startSelection(2, 0, mode: SelectionMode.block)
            ..updateSelection(5, 1, mode: SelectionMode.block);
          expect(
            controller.extractVirtualText(gutterLookup, cols: 6),
            equals('hi\nall'),
          );
        },
      );

      test(
        'extractVirtualText keeps newlines and trims trailing spaces for partial-width, non-wrapped, and region-clamped block selections',
        () {
          final wrappedLines = <VirtualLineSlice>[
            (isWrapped: false, characters: 'ab    '.split(''), uris: null),
            (isWrapped: true, characters: 'cd    '.split(''), uris: null),
          ];
          VirtualLineSlice? wrappedLookup(int y) =>
              y >= 0 && y < wrappedLines.length ? wrappedLines[y] : null;

          // Partial-width column selection (col 0..4 < maxBound 5) preserves
          // newline even when next row isWrapped == true, and trims trailing spaces.
          controller
            ..startSelection(0, 0, mode: SelectionMode.block)
            ..updateSelection(4, 1, mode: SelectionMode.block);
          expect(
            controller.extractVirtualText(wrappedLookup, cols: 6),
            equals('ab\ncd'),
          );

          // Full-width block selection with isWrapped == false keeps newline
          // and trims trailing spaces on every row.
          final hardLines = <VirtualLineSlice>[
            (isWrapped: false, characters: 'ab   '.split(''), uris: null),
            (isWrapped: false, characters: 'cd   '.split(''), uris: null),
          ];
          VirtualLineSlice? hardLookup(int y) =>
              y >= 0 && y < hardLines.length ? hardLines[y] : null;

          controller
            ..startSelection(0, 0, mode: SelectionMode.block)
            ..updateSelection(4, 1, mode: SelectionMode.block);
          expect(
            controller.extractVirtualText(hardLookup, cols: 5),
            equals('ab\ncd'),
          );

          // Sub-pane region keeps newlines even when outer PTY row isWrapped == true.
          final splitLines = <VirtualLineSlice>[
            (
              isWrapped: false,
              characters: 'L0  │Right0 '.split(''),
              uris: null,
            ),
            (isWrapped: true, characters: 'L1  │Right1 '.split(''), uris: null),
          ];
          VirtualLineSlice? splitLookup(int y) =>
              y >= 0 && y < splitLines.length ? splitLines[y] : null;

          controller
            ..startSelection(
              0,
              0,
              mode: SelectionMode.block,
              region: const SelectionRegion(
                minCol: 0,
                maxCol: 3,
                minRow: 0,
                maxRow: 1,
              ),
            )
            ..updateSelection(3, 1, mode: SelectionMode.block);
          expect(
            controller.extractVirtualText(splitLookup, cols: 12),
            equals('L0\nL1'),
          );
        },
      );

      test(
        'extractVirtualText preserves leading indentation and trims only trailing ASCII spaces in block mode',
        () {
          final lines = <VirtualLineSlice>[
            (
              isWrapped: false,
              characters: '    item 1  '.split(''),
              uris: null,
            ),
            (
              isWrapped: false,
              characters: '      sub   '.split(''),
              uris: null,
            ),
            (
              isWrapped: false,
              characters: '            '.split(''),
              uris: null,
            ),
            (
              isWrapped: false,
              characters: '    nb\u00A0  '.split(''),
              uris: null,
            ),
          ];
          VirtualLineSlice? lookup(int y) =>
              y >= 0 && y < lines.length ? lines[y] : null;

          controller
            ..startSelection(0, 0, mode: SelectionMode.block)
            ..updateSelection(11, 3, mode: SelectionMode.block);
          expect(
            controller.extractVirtualText(lookup, cols: 12),
            equals('    item 1\n      sub\n\n    nb\u00A0'),
          );
        },
      );

      test(
        'resolveLinkSpanDetailAt joins indented hard-wrapped CLI URLs (gcloud) across rows with exact per-row spans',
        () {
          VirtualLineSlice padRow(String text, int width) => (
            isWrapped: false,
            characters: text.padRight(width).split(''),
            uris: null,
          );

          const row0 =
              '  ✓ Building Container... Logs are available at [ https://console.cloud.google.';
          const row1 =
              '  com/cloud-build/builds;region=us-west2/471e9261-7f4e-45e2-ba1b-2269358f6bde?p';
          const row2 = '  roject=501742486119 ].';
          const expectedUrl =
              'https://console.cloud.google.com/cloud-build/builds;region=us-west2/471e9261-7f4e-45e2-ba1b-2269358f6bde?project=501742486119';

          for (final width in [80, 120]) {
            final lines = <VirtualLineSlice>[
              padRow(row0, width),
              padRow(row1, width),
              padRow(row2, width),
            ];
            VirtualLineSlice? lookup(int y) =>
                y >= 0 && y < lines.length ? lines[y] : null;

            // Hovering row 0, row 1, and row 2 all resolve the full URL and exact per-row spans.
            for (final (col, row) in [(55, 0), (10, 1), (8, 2)]) {
              final detail =
                  TerminalSelectionController.resolveLinkSpanDetailAt(
                    lookup: lookup,
                    col: col,
                    virtualRow: row,
                  );
              expect(
                detail,
                isNotNull,
                reason: 'width=$width cell=($col,$row)',
              );
              expect(detail!.link.uri, equals(expectedUrl));
              expect(
                detail.rowSpans,
                equals(const [
                  (row: 0, startCol: 50, endCol: 78),
                  (row: 1, startCol: 2, endCol: 78),
                  (row: 2, startCol: 2, endCol: 20),
                ]),
              );
            }

            // Leading indent spaces, trailing padding, and closing `].` are not links.
            expect(
              TerminalSelectionController.resolveLinkSpanDetailAt(
                lookup: lookup,
                col: 1,
                virtualRow: 1,
              ),
              isNull,
            );
            expect(
              TerminalSelectionController.resolveLinkSpanDetailAt(
                lookup: lookup,
                col: 79,
                virtualRow: 0,
              ),
              isNull,
            );
            expect(
              TerminalSelectionController.resolveLinkSpanDetailAt(
                lookup: lookup,
                col: 22,
                virtualRow: 2,
              ),
              isNull,
            );
          }
        },
      );

      test(
        'resolveLinkSpanDetailAt joins col-0 hard wraps and rejects consecutive URLs or prose breaks',
        () {
          VirtualLineSlice padRow(String text, int width) => (
            isWrapped: false,
            characters: text.padRight(width).split(''),
            uris: null,
          );

          // 1. Hard-wrapped at terminal right edge (col 0 continuation, 40-col pane).
          final edgeLines = <VirtualLineSlice>[
            padRow('Open https://github.com/jtmcdole/termui/', 40),
            padRow('issues/369 for feedback.', 40),
          ];
          final edgeDetail =
              TerminalSelectionController.resolveLinkSpanDetailAt(
                lookup: (y) =>
                    y >= 0 && y < edgeLines.length ? edgeLines[y] : null,
                col: 3,
                virtualRow: 1,
              );
          expect(
            edgeDetail?.link.uri,
            equals('https://github.com/jtmcdole/termui/issues/369'),
          );
          expect(
            edgeDetail?.rowSpans,
            equals(const [
              (row: 0, startCol: 5, endCol: 39),
              (row: 1, startCol: 0, endCol: 9),
            ]),
          );

          // 2. Two consecutive URLs must never merge.
          final stackedUrls = <VirtualLineSlice>[
            padRow(
              'https://example.com/first/path/reaching/column/seventy/five/segment/one',
              80,
            ),
            padRow('https://example.com/second', 80),
          ];
          expect(
            TerminalSelectionController.resolveLinkSpanAt(
              lookup: (y) =>
                  y >= 0 && y < stackedUrls.length ? stackedUrls[y] : null,
              col: 10,
              virtualRow: 0,
            )?.uri,
            equals(
              'https://example.com/first/path/reaching/column/seventy/five/segment/one',
            ),
          );

          // 3. Sentence ending in URL + period followed by capitalized prose must not merge.
          final sentenceBreak = <VirtualLineSlice>[
            padRow(
              'Please read our comprehensive documentation at https://example.com/docs/v2.',
              120,
            ),
            padRow(
              'After reviewing the guide, configure your environment variables.',
              120,
            ),
          ];
          expect(
            TerminalSelectionController.resolveLinkSpanAt(
              lookup: (y) =>
                  y >= 0 && y < sentenceBreak.length ? sentenceBreak[y] : null,
              col: 55,
              virtualRow: 0,
            )?.uri,
            equals('https://example.com/docs/v2'),
          );

          // 4. Mid-terminal 78-char line ending in URL followed by lowercase prose must not merge.
          final proseBreak = <VirtualLineSlice>[
            padRow(
              'Visit https://example.com/very/long/url/that/hits/the/exact/right/edge/of/line',
              120,
            ),
            padRow('and then restart your shell.', 120),
          ];
          expect(
            TerminalSelectionController.resolveLinkSpanAt(
              lookup: (y) =>
                  y >= 0 && y < proseBreak.length ? proseBreak[y] : null,
              col: 12,
              virtualRow: 0,
            )?.uri,
            equals(
              'https://example.com/very/long/url/that/hits/the/exact/right/edge/of/line',
            ),
          );

          // 5. Any whitespace on a regular span or trailing space before a soft wrap terminates the URL.
          final inlineSpace = <VirtualLineSlice>[
            padRow('See https://example.com/path   next-token', 80),
          ];
          expect(
            TerminalSelectionController.resolveLinkSpanAt(
              lookup: (y) => y == 0 ? inlineSpace[0] : null,
              col: 10,
              virtualRow: 0,
            )?.uri,
            equals('https://example.com/path'),
          );
          expect(
            TerminalSelectionController.resolveLinkSpanAt(
              lookup: (y) => y == 0 ? inlineSpace[0] : null,
              col: 33,
              virtualRow: 0,
            ),
            isNull,
          );

          final softWrapWithTrailingSpace = <VirtualLineSlice>[
            (
              isWrapped: false,
              characters: 'https://example.com/a '.split(''),
              uris: null,
            ),
            (
              isWrapped: true,
              characters: 'continued/path        '.split(''),
              uris: null,
            ),
          ];
          expect(
            TerminalSelectionController.resolveLinkSpanAt(
              lookup: (y) => y >= 0 && y < softWrapWithTrailingSpace.length
                  ? softWrapWithTrailingSpace[y]
                  : null,
              col: 5,
              virtualRow: 0,
            )?.uri,
            equals('https://example.com/a'),
          );
          expect(
            TerminalSelectionController.resolveLinkSpanAt(
              lookup: (y) => y >= 0 && y < softWrapWithTrailingSpace.length
                  ? softWrapWithTrailingSpace[y]
                  : null,
              col: 3,
              virtualRow: 1,
            ),
            isNull,
          );
        },
      );

      test(
        'resolveLinkSpanDetailAt never glues flutter run, git push, shell prompts, Done., punctuated prose, or next-line paths onto URLs',
        () {
          VirtualLineSlice padRow(String text, int width) => (
            isWrapped: false,
            characters: text.padRight(width).split(''),
            uris: null,
          );

          final cases =
              <
                ({
                  String name,
                  String row0,
                  String row1,
                  int hoverCol0,
                  int hoverCol1,
                  String expectedUri,
                })
              >[
                (
                  name: 'flutter run DevTools banner',
                  row0:
                      'A Dart VM Service on macOS is available at: http://127.0.0.1:50857/qkvVX3o3hSs=/',
                  row1: 'The Flutter DevTools debugger and profiler is ready.',
                  hoverCol0: 50,
                  hoverCol1: 1,
                  expectedUri: 'http://127.0.0.1:50857/qkvVX3o3hSs=/',
                ),
                (
                  name: 'git push remote pull request banner',
                  row0:
                      'remote:      https://github.com/org/repo/pull/new/feature-branch-name-long-here',
                  row1: 'remote:      ',
                  hoverCol0: 20,
                  hoverCol1: 2,
                  expectedUri:
                      'https://github.com/org/repo/pull/new/feature-branch-name-long-here',
                ),
                (
                  name: 'shell prompt after server status URL',
                  row0:
                      'Listening on http://127.0.0.1:8080/api/v1/sessions/active/stream/status',
                  row1: 'user@macbook:~/src/termui\$ ls -la',
                  hoverCol0: 20,
                  hoverCol1: 4,
                  expectedUri:
                      'http://127.0.0.1:8080/api/v1/sessions/active/stream/status',
                ),
                (
                  name: 'single-word Done. line after archive URL',
                  row0:
                      'Downloaded https://downloads.example.com/releases/2026/bundle-archive.tar.gz',
                  row1: 'Done.',
                  hoverCol0: 20,
                  hoverCol1: 1,
                  expectedUri:
                      'https://downloads.example.com/releases/2026/bundle-archive.tar.gz',
                ),
                (
                  name: 'punctuated prose After, after URL ending in dot',
                  row0:
                      'Please read our comprehensive documentation at https://example.com/docs/v2.',
                  row1: 'After, configure your environment variables.',
                  hoverCol0: 55,
                  hoverCol1: 1,
                  expectedUri: 'https://example.com/docs/v2',
                ),
                (
                  name: 'next-line absolute file path after trailing slash URL',
                  row0:
                      'Health endpoint ready at https://localhost:8080/healthz/live/v1/status/ready/',
                  row1: '/var/log/app.log rotated',
                  hoverCol0: 35,
                  hoverCol1: 3,
                  expectedUri:
                      'https://localhost:8080/healthz/live/v1/status/ready/',
                ),
              ];

          for (final width in [80, 120, 200]) {
            for (final c in cases) {
              final lines = <VirtualLineSlice>[
                padRow(c.row0, width),
                padRow(c.row1, width),
              ];
              VirtualLineSlice? lookup(int y) =>
                  y >= 0 && y < lines.length ? lines[y] : null;
              expect(
                TerminalSelectionController.resolveLinkSpanAt(
                  lookup: lookup,
                  col: c.hoverCol0,
                  virtualRow: 0,
                )?.uri,
                equals(c.expectedUri),
                reason: '${c.name} (width=$width, row0)',
              );
              expect(
                TerminalSelectionController.resolveLinkSpanAt(
                  lookup: lookup,
                  col: c.hoverCol1,
                  virtualRow: 1,
                ),
                isNull,
                reason: '${c.name} (width=$width, row1 must not highlight)',
              );
            }
          }
        },
      );
      test(
        'resolveLinkSpanDetailAt strips U+200B and U+00AD from plain-text URLs while preserving highlight spans',
        () {
          // Simulates VirtualTerminal._appendZeroWidthMark attaching U+200B
          // to cells (e.g. '/\u200B') and trailing punctuation followed by U+200B.
          final chars = [
            ...'https:/'.split(''),
            '/\u200B',
            ...'github.com'.split(''),
            '/\u200B',
            ...'jtmcdole'.split(''),
            '/\u00AD',
            ...'termui'.split(''),
            '.\u200B',
            ' ',
          ];
          final lines = <VirtualLineSlice>[
            (isWrapped: false, characters: chars, uris: null),
          ];
          VirtualLineSlice? lookup(int y) => y == 0 ? lines[0] : null;

          final detail = TerminalSelectionController.resolveLinkSpanDetailAt(
            lookup: lookup,
            col: 10,
            virtualRow: 0,
          );
          expect(detail, isNotNull);
          expect(
            detail!.link.uri,
            equals('https://github.com/jtmcdole/termui'),
          );
          expect(
            detail.rowSpans,
            equals([(row: 0, startCol: 0, endCol: chars.length - 3)]),
          );
        },
      );
    });
  });
}
