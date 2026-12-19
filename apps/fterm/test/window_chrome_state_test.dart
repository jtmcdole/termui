import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/ui/linux_window_chrome.dart';
import 'package:fterm/src/ui/window_chrome_state.dart';

void main() {
  group('WindowChromeState', () {
    test('initial defaults match baseline expectations', () {
      expect(WindowChromeState.initial.integratedChrome, isFalse);
      expect(WindowChromeState.initial.nativeResizeBorders, isFalse);
      expect(WindowChromeState.initial.maximized, isFalse);
      expect(WindowChromeState.initial.fullscreen, isFalse);
      expect(WindowChromeState.initial.focused, isTrue);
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
        'maximized': true,
        'fullscreen': true,
        'focused': false,
        'decorationLayout': 'close,minimize:maximize',
      });
      expect(parsed.integratedChrome, isTrue);
      expect(parsed.nativeResizeBorders, isTrue);
      expect(parsed.maximized, isTrue);
      expect(parsed.fullscreen, isTrue);
      expect(parsed.focused, isFalse);
      expect(
        parsed.decorationLayout,
        LinuxDecorationLayout.parse('close,minimize:maximize'),
      );

      final wrongTypes = WindowChromeState.fromChannelMap(<Object?, Object?>{
        'integratedChrome': 'true',
        'nativeResizeBorders': 1,
        'maximized': 'yes',
        'fullscreen': 0,
        'focused': 'false',
        'decorationLayout': 42,
      });
      expect(wrongTypes, WindowChromeState.initial);
    });

    test('mergeStateChanged updates only valid bool entries', () {
      const base = WindowChromeState(
        integratedChrome: true,
        nativeResizeBorders: true,
        maximized: false,
        fullscreen: false,
        focused: true,
      );

      final unchanged = base.mergeStateChanged(<Object?, Object?>{
        'maximized': 'yes',
        'fullscreen': 1,
        'focused': null,
      });
      expect(identical(unchanged, base), isTrue);

      final updated = base.mergeStateChanged(<Object?, Object?>{
        'maximized': true,
        'focused': false,
      });
      expect(updated.integratedChrome, isTrue);
      expect(updated.nativeResizeBorders, isTrue);
      expect(updated.maximized, isTrue);
      expect(updated.fullscreen, isFalse);
      expect(updated.focused, isFalse);
      expect(updated == base, isFalse);
      expect(updated.hashCode, isNot(base.hashCode));
    });
  });
}
