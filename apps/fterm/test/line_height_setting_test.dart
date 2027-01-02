import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/commands/fterm_descriptor_models.dart';
import 'package:fterm/src/commands/settings_descriptors.dart';
import 'package:fterm/src/settings_storage.dart';

void main() {
  group('FtermPreferences.lineHeight', () {
    test(
      'defaults to 1.0, omits default JSON, and round-trips custom values',
      () {
        const defaults = FtermPreferences();
        expect(defaults.lineHeight, equals(1.0));
        expect(defaults.effectiveLineHeight, equals(1.0));
        final defaultMap =
            jsonDecode(defaults.toJsonString()) as Map<String, Object?>;
        expect(defaultMap.containsKey('lineHeight'), isFalse);

        final updated = defaults.copyWith(lineHeight: 1.35);
        expect(updated.lineHeight, equals(1.35));
        final updatedJson = updated.toJsonString();
        final updatedMap = jsonDecode(updatedJson) as Map<String, Object?>;
        expect(updatedMap['lineHeight'], equals(1.35));
        expect(updated, isNot(equals(defaults)));

        final decoded = FtermPreferences.fromJsonString(updatedJson);
        expect(decoded.lineHeight, equals(1.35));
        expect(decoded, equals(updated));
      },
    );

    test('clamps out-of-range and non-finite values', () {
      const prefs = FtermPreferences();
      expect(prefs.copyWith(lineHeight: 0.25).effectiveLineHeight, equals(1.0));
      expect(prefs.copyWith(lineHeight: 5.0).effectiveLineHeight, equals(2.0));
      expect(
        prefs.copyWith(lineHeight: double.nan).effectiveLineHeight,
        equals(1.0),
      );
      expect(
        FtermPreferences.fromJsonString('{"lineHeight": 3.5}').lineHeight,
        equals(2.0),
      );
      expect(
        FtermPreferences.fromJsonString('{"lineHeight": "bad"}').lineHeight,
        equals(1.0),
      );
    });

    test('registers typography-line-height descriptor with 0.05 step', () {
      final descriptor = settingDescriptorById('typography-line-height');
      expect(descriptor, isA<FtermSliderSettingDescriptor>());
      final slider = descriptor! as FtermSliderSettingDescriptor;
      expect(slider.min, equals(1.0));
      expect(slider.max, equals(2.0));
      expect(slider.divisions, equals(20));
      expect(slider.formatValue(1.25), equals('1.25x'));
    });
  });
}
