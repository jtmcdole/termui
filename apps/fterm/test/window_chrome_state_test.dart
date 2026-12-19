import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/ui/linux_window_chrome.dart';
import 'package:fterm/src/ui/window_chrome_state.dart';

void main() {
  group('WindowChromeState', () {
    test('initial defaults match baseline expectations', () {
      expect(WindowChromeState.initial.integratedChrome, isFalse);
      expect(WindowChromeState.initial.nativeResizeBorders, isFalse);
      expect(WindowChromeState.initial.nativeTopBorder, isTrue);
      expect(WindowChromeState.initial.maximized, isFalse);
      expect(WindowChromeState.initial.fullscreen, isFalse);
      expect(WindowChromeState.initial.focused, isTrue);
      expect(WindowChromeState.initial.decorationMode, isNull);
      expect(
        WindowChromeState.initial.decorationLayout,
        LinuxDecorationLayout.defaultLayout,
      );
    });

    test('fromChannelMap parses null and missing fields safely', () {
      expect(WindowChromeState.fromChannelMap(null), WindowChromeState.initial);
      final fromEmpty = WindowChromeState.fromChannelMap(
        const <Object?, Object?>{},
      );
      expect(fromEmpty, WindowChromeState.initial);
    });

    test('fromChannelMap parses all fields and ignores wrong types', () {
      final parsed = WindowChromeState.fromChannelMap(<Object?, Object?>{
        'integratedChrome': true,
        'nativeResizeBorders': true,
        'nativeTopBorder': false,
        'maximized': true,
        'fullscreen': true,
        'focused': false,
        'decorationMode': 'integrated',
        'decorationLayout': 'close,minimize:maximize',
      });
      expect(parsed.integratedChrome, isTrue);
      expect(parsed.nativeResizeBorders, isTrue);
      expect(parsed.nativeTopBorder, isFalse);
      expect(parsed.maximized, isTrue);
      expect(parsed.fullscreen, isTrue);
      expect(parsed.focused, isFalse);
      expect(parsed.decorationMode, 'integrated');
      expect(
        parsed.decorationLayout,
        LinuxDecorationLayout.parse('close,minimize:maximize'),
      );

      final wrongTypes = WindowChromeState.fromChannelMap(<Object?, Object?>{
        'integratedChrome': 'true',
        'nativeResizeBorders': 1,
        'nativeTopBorder': 'false',
        'maximized': 'yes',
        'fullscreen': 0,
        'focused': 'false',
        'decorationMode': 123,
        'decorationLayout': 42,
      });
      expect(wrongTypes, WindowChromeState.initial);
    });

    test('mergeStateChanged updates only valid bool entries', () {
      const customLayout = LinuxDecorationLayout(
        leading: <LinuxWindowButton>[LinuxWindowButton.close],
        trailing: <LinuxWindowButton>[],
      );
      const base = WindowChromeState(
        integratedChrome: true,
        nativeResizeBorders: true,
        nativeTopBorder: false,
        maximized: false,
        fullscreen: false,
        focused: true,
        decorationMode: 'integrated',
        decorationLayout: customLayout,
      );

      final unchanged = base.mergeStateChanged(<Object?, Object?>{
        'maximized': 'yes',
        'fullscreen': 1,
        'focused': null,
      });
      expect(identical(unchanged, base), isTrue);

      final sameValues = base.mergeStateChanged(<Object?, Object?>{
        'maximized': false,
        'fullscreen': false,
        'focused': true,
      });
      expect(identical(sameValues, base), isTrue);

      final updated = base.mergeStateChanged(<Object?, Object?>{
        'maximized': true,
        'fullscreen': true,
        'focused': false,
      });
      const expectedUpdated = WindowChromeState(
        integratedChrome: true,
        nativeResizeBorders: true,
        nativeTopBorder: false,
        maximized: true,
        fullscreen: true,
        focused: false,
        decorationMode: 'integrated',
        decorationLayout: customLayout,
      );
      expect(updated.integratedChrome, isTrue);
      expect(updated.nativeResizeBorders, isTrue);
      expect(updated.nativeTopBorder, isFalse);
      expect(updated.maximized, isTrue);
      expect(updated.fullscreen, isTrue);
      expect(updated.focused, isFalse);
      expect(updated.decorationMode, 'integrated');
      expect(updated.decorationLayout, customLayout);
      expect(updated == base, isFalse);
      expect(updated, expectedUpdated);
      expect(updated.hashCode, expectedUpdated.hashCode);
      expect(
        base,
        isNot(
          const WindowChromeState(
            integratedChrome: true,
            nativeResizeBorders: false,
            nativeTopBorder: false,
            maximized: false,
            fullscreen: false,
            focused: true,
            decorationMode: 'integrated',
            decorationLayout: customLayout,
          ),
        ),
      );
      expect(
        base,
        isNot(
          const WindowChromeState(
            integratedChrome: true,
            nativeResizeBorders: true,
            nativeTopBorder: true,
            maximized: false,
            fullscreen: false,
            focused: true,
            decorationMode: 'integrated',
            decorationLayout: customLayout,
          ),
        ),
      );
      expect(
        base,
        isNot(
          const WindowChromeState(
            integratedChrome: true,
            nativeResizeBorders: true,
            nativeTopBorder: false,
            maximized: false,
            fullscreen: false,
            focused: true,
            decorationMode: 'system',
            decorationLayout: customLayout,
          ),
        ),
      );
      expect(
        base,
        isNot(
          const WindowChromeState(
            integratedChrome: true,
            nativeResizeBorders: true,
            nativeTopBorder: false,
            maximized: false,
            fullscreen: false,
            focused: true,
            decorationMode: 'integrated',
          ),
        ),
      );
    });
  });
}
