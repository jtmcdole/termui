import 'dart:math' as math;

import 'package:termui/termui.dart';
import 'package:termui/ui/event.dart' as ui;

import 'example_base.dart';

/// Interactive Widget Book page demonstrating Unicode break opportunities
/// (`U+200B` zero-width space and `U+00AD` soft hyphen) in [Text] wrapping.
final class TextWrappingExample extends WidgetBookExample {
  /// Minimum interactive inner box width in terminal columns.
  static const int minBoxWidth = 6;

  /// Default interactive inner box width in terminal columns.
  static const int defaultBoxWidth = 16;

  /// Maximum interactive inner box width in terminal columns.
  static const int maxBoxWidth = 48;

  static const String _zwspUrlSample =
      'https://\u200Bgithub.com/\u200Bjtmcdole/\u200Btermui/\u200Bissues/556';

  static const String _zwspUrlTarget =
      'https://github.com/jtmcdole/termui/issues/556';

  static const String _softHyphenSample =
      'Super\u00ADcali\u00ADfragil\u00ADistic inter\u00ADna\u00ADtional\u00ADiza\u00ADtion';

  static const String _plainControlSample =
      'Supercalifragilistic internationalization';

  static const String _wideSoftHyphenSample = '日本語\u00ADテキ\u00ADスト\u00AD折り返し';

  int _boxWidth = defaultBoxWidth;
  final DiscreteScrollController _scrollController = DiscreteScrollController();

  /// Current inner column width of the wrapping preview boxes.
  int get boxWidth => _boxWidth;

  /// Current vertical scroll offset for the preview card list.
  int get scrollOffset => _scrollController.scrollOffset;

  @override
  bool handleKeyEvent(ui.KeyEvent event) {
    final scrollDelta = switch (event.type) {
      ui.KeyType.up => -1,
      ui.KeyType.down => 1,
      ui.KeyType.pageUp => -5,
      ui.KeyType.pageDown => 5,
      _ => 0,
    };
    if (scrollDelta != 0) {
      _scrollController.jumpTo(_scrollController.scrollOffset + scrollDelta);
      return true;
    }

    final nextWidth = switch (event.key) {
      '-' || '[' => math.max(minBoxWidth, _boxWidth - 1),
      '+' || '=' || ']' => math.min(maxBoxWidth, _boxWidth + 1),
      'r' || '0' => defaultBoxWidth,
      _ => null,
    };
    if (nextWidth == null) return false;
    _boxWidth = nextWidth;
    return true;
  }

  @override
  void handleMouseEvent(
    ui.MouseEvent event,
    int localX,
    int localY,
    int width,
    int height,
  ) {
    if (event.button == ui.MouseButton.wheelDown) {
      _scrollController.jumpTo(_scrollController.scrollOffset + 3);
    } else if (event.button == ui.MouseButton.wheelUp) {
      _scrollController.jumpTo(_scrollController.scrollOffset - 3);
    }
  }

  @override
  Map<String, String> get helpBindings => const {
    '- / [': 'Shrink wrap box width (-1 col)',
    '+ / ]': 'Grow wrap box width (+1 col)',
    'r': 'Reset wrap box width to 16 cols',
    'Up/Down': 'Scroll preview cards',
  };

  @override
  Widget build({
    required bool focusDemoPane,
    required int width,
    required int height,
  }) {
    final maxInner = math.max(minBoxWidth, width - 6);
    final effectiveWidth = _boxWidth.clamp(minBoxWidth, maxInner);
    final ruler = _buildColumnRuler(effectiveWidth);
    final cards = [
      (
        title: 'Zero-Width Space (U+200B) URL',
        sample: _zwspUrlSample,
        borderColor: CharmColors.soda,
        uri: _zwspUrlTarget,
      ),
      (
        title: 'Soft Hyphen (U+00AD) Prose',
        sample: _softHyphenSample,
        borderColor: CharmColors.julep,
        uri: null,
      ),
      (
        title: 'Plain Text (No Break Marks)',
        sample: _plainControlSample,
        borderColor: CharmColors.smoke,
        uri: null,
      ),
      (
        title: 'Wide CJK + Soft Hyphen (U+00AD)',
        sample: _wideSoftHyphenSample,
        borderColor: CharmColors.tang,
        uri: null,
      ),
    ];
    final cardWidgets = <Widget>[];
    var totalCardRows = 0;
    for (var i = 0; i < cards.length; i++) {
      final card = cards[i];
      final wrappedRows = math.max(
        1,
        Text(card.sample, wrap: true).getIntrinsicHeight(effectiveWidth),
      );
      if (i > 0) {
        cardWidgets.add(const SizedBox(height: 1));
        totalCardRows += 1;
      }
      cardWidgets.add(
        _WrapDemoCard(
          title: card.title,
          sample: card.sample,
          innerWidth: effectiveWidth,
          wrappedRows: wrappedRows,
          borderColor: card.borderColor,
          uri: card.uri,
        ),
      );
      totalCardRows += wrappedRows + 3;
    }

    return Column([
      SizedBox(
        height: 1,
        child: Text(
          'Text Wrapping: U+200B (ZWSP) & U+00AD (Soft Hyphen)',
          style: const Style(
            foreground: CharmColors.cherry,
            modifiers: Modifier.bold,
          ),
          wrap: false,
        ),
      ),
      SizedBox(
        height: 1,
        child: Text(
          'Inner width: $effectiveWidth cols  ([-]/[+]: resize, [r]: reset)',
          style: const Style(foreground: CharmColors.soda),
          wrap: false,
        ),
      ),
      SizedBox(
        height: 1,
        child: Text(
          'Ruler: |$ruler|',
          style: const Style(foreground: CharmColors.smoke),
          wrap: false,
        ),
      ),
      const SizedBox(height: 1),
      Expanded(
        child: SingleChildScrollView(
          controller: _scrollController,
          childLength: totalCardRows,
          child: Column(cardWidgets),
        ),
      ),
    ]);
  }

  static String _buildColumnRuler(int width) {
    final buf = StringBuffer();
    for (var i = 1; i <= width; i++) {
      buf.write(i % 10);
    }
    return '$buf';
  }
}

final class _WrapDemoCard extends StatelessWidget {
  final String title;
  final String sample;
  final int innerWidth;
  final int wrappedRows;
  final Color borderColor;
  final String? uri;

  const _WrapDemoCard({
    required this.title,
    required this.sample,
    required this.innerWidth,
    required this.wrappedRows,
    required this.borderColor,
    this.uri,
  });

  @override
  Widget build(BuildContext context) {
    return Column([
      SizedBox(
        height: 1,
        child: Text(
          title,
          style: Style(foreground: borderColor, modifiers: Modifier.bold),
          wrap: false,
        ),
      ),
      SizedBox(
        width: innerWidth + 2,
        height: wrappedRows + 2,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              style: Style(foreground: borderColor),
              topLeftChar: '╭',
              topRightChar: '╮',
              bottomLeftChar: '╰',
              bottomRightChar: '╯',
            ),
          ),
          child: Text(
            sample,
            style: Style(foreground: Colors.white, uri: uri),
            wrap: true,
          ),
        ),
      ),
    ]);
  }
}
