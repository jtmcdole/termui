@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/desktop_config_path_io.dart';

void main() {
  group('resolveDesktopConfigPath', () {
    test('resolves POSIX home config root, custom appFolder, and segments', () {
      expect(
        resolveDesktopConfigPath(
          environment: const <String, String>{'HOME': '/Users/alice'},
          isWindows: false,
        ),
        equals('/Users/alice/.config/fterm'),
      );
      expect(
        resolveDesktopConfigPath(
          segments: const <String>['settings.json'],
          environment: const <String, String>{'HOME': '  /home/alice  '},
          isWindows: false,
        ),
        equals('/home/alice/.config/fterm/settings.json'),
      );
      expect(
        resolveDesktopConfigPath(
          appFolder: 'termui_cast',
          segments: const <String>['tls', 'ca.pem'],
          environment: const <String, String>{'HOME': '/home/alice'},
          isWindows: false,
        ),
        equals('/home/alice/.config/termui_cast/tls/ca.pem'),
      );
    });

    test('returns null on POSIX when HOME is missing or blank', () {
      expect(
        resolveDesktopConfigPath(
          environment: const <String, String>{},
          isWindows: false,
        ),
        isNull,
      );
      expect(
        resolveDesktopConfigPath(
          environment: const <String, String>{'HOME': '   '},
          isWindows: false,
        ),
        isNull,
      );
    });

    test('resolves Windows APPDATA and falls back to USERPROFILE', () {
      expect(
        resolveDesktopConfigPath(
          environment: const <String, String>{
            'APPDATA': r'C:\Users\alice\AppData\Roaming',
            'USERPROFILE': r'C:\Users\ignored',
          },
          isWindows: true,
        ),
        equals(r'C:\Users\alice\AppData\Roaming\fterm'),
      );
      expect(
        resolveDesktopConfigPath(
          segments: const <String>['shaders'],
          environment: const <String, String>{
            'APPDATA': '  ',
            'USERPROFILE': r'  C:\Users\alice  ',
          },
          isWindows: true,
        ),
        equals(r'C:\Users\alice\AppData\Roaming\fterm\shaders'),
      );
      expect(
        resolveDesktopConfigPath(
          appFolder: 'termui_cast',
          segments: const <String>['settings.json'],
          environment: const <String, String>{
            'APPDATA': r'C:\Users\alice\AppData\Roaming',
          },
          isWindows: true,
        ),
        equals(r'C:\Users\alice\AppData\Roaming\termui_cast\settings.json'),
      );
    });

    test('returns null on Windows when APPDATA and USERPROFILE are unset', () {
      expect(
        resolveDesktopConfigPath(
          environment: const <String, String>{},
          isWindows: true,
        ),
        isNull,
      );
      expect(
        resolveDesktopConfigPath(
          environment: const <String, String>{
            'APPDATA': '',
            'USERPROFILE': ' \t ',
          },
          isWindows: true,
        ),
        isNull,
      );
    });

    test(
      'uses host environment and OS polarity when overrides are omitted',
      () {
        final expected = resolveDesktopConfigPath(
          segments: const <String>['settings.json'],
          environment: Platform.environment,
          isWindows: Platform.isWindows,
        );
        expect(
          resolveDesktopConfigPath(segments: const <String>['settings.json']),
          equals(expected),
        );
      },
    );
  });
}
