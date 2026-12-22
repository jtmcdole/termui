import 'package:args/args.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/desktop_launch_env.dart';

void main() {
  group('buildDesktopLaunchArgParser', () {
    test('declares all fterm CLI options, aliases, and non-negatable flags with allowTrailingOptions: false', () {
      final parser = buildDesktopLaunchArgParser();

      expect(parser, isA<ArgParser>());
      expect(parser.allowTrailingOptions, isFalse);
      expect(parser.findByNameOrAlias('server')?.name, equals('server'));
      expect(parser.findByNameOrAlias('url')?.name, equals('server'));
      expect(parser.findByNameOrAlias('command'), isNull);
      expect(parser.findByAbbreviation('e'), isNull);
      expect(parser.options['automation-token'], isNull);
      expect(parser.findByNameOrAlias('automation-token'), isNull);

      for (final optionName in const <String>[
        'server',
        'token',
        'token-file',
        'caster-token',
        'caster-token-file',
        'iap-service-account',
        'iap-key-file',
        'gcloud-path',
        'tls-ca',
        'trace-out',
        'trace-seconds',
        'automation-port',
        'scrollback-lines',
        'window-title',
      ]) {
        final option = parser.options[optionName];
        expect(option, isNotNull, reason: 'Missing option --$optionName');
        expect(
          option!.isSingle,
          isTrue,
          reason: '--$optionName should be a single option',
        );
      }

      for (final flagName in const <String>[
        'trace-exit',
        'automation-driver',
        'automation-allow-pty',
        'quit-on-exit',
      ]) {
        final flag = parser.options[flagName];
        expect(flag, isNotNull, reason: 'Missing flag --$flagName');
        expect(flag!.isFlag, isTrue, reason: '--$flagName should be a flag');
        expect(
          flag.negatable,
          isFalse,
          reason: '--$flagName should not be negatable',
        );
      }

      expect(parser.usage, contains('--server'));
      expect(parser.usage, contains('--quit-on-exit'));
      expect(parser.usage, contains('--scrollback-lines'));
      expect(parser.usage, isNot(contains('--automation-token')));
      expect(parser.usage, isNot(contains('--window-title')));
    });
  });

  group('parseDesktopLaunchOverrides with ArgParser', () {
    test('strips macOS LaunchServices/Cocoa flags before -- and accepts --window-title', () {
      final overrides = parseDesktopLaunchOverrides(
        args: const [
          '-psn_0_123456',
          '-NSDocumentRevisionsDebugMode',
          'YES',
          '-ApplePersistenceIgnoreState',
          'NO',
          '--window-title=fterm-sizzle',
          '--server=ws://first.example/v1/client',
          '--url',
          'wss://second.example/v1/client',
          '--window-title',
          'Second Title',
          '--token=base64+tok==',
        ],
      );

      expect(overrides.serverUrl, equals('wss://second.example/v1/client'));
      expect(overrides.cliServerUrl, equals('wss://second.example/v1/client'));
      expect(overrides.token, equals('base64+tok=='));
      expect(overrides.hasCliToken, isTrue);
      expect(overrides.initialCommand, isNull);
      expect(overrides.initialCommandArgs, isEmpty);

      // Value-less -NS* flag immediately preceding a real flag must not swallow it.
      final valueLessMacFlag = parseDesktopLaunchOverrides(
        args: const ['-NSDebugMode', '--server=wss://relay.example/v1/client'],
      );
      expect(
        valueLessMacFlag.serverUrl,
        equals('wss://relay.example/v1/client'),
      );

      // Trailing valueless -NS* flag at end-of-args is stripped cleanly.
      final trailingMacFlag = parseDesktopLaunchOverrides(
        args: const ['-NSDebugMode'],
      );
      expect(trailingMacFlag.serverUrl, isNull);
      expect(trailingMacFlag.initialCommand, isNull);
      expect(trailingMacFlag.initialCommandArgs, isEmpty);
    });

    test(
      'preserves macOS-shaped flags after -- as startup command arguments',
      () {
        final overrides = parseDesktopLaunchOverrides(
          args: const [
            '--quit-on-exit',
            '--',
            'btop',
            '-NSDocumentRevisionsDebugMode',
            'YES',
            '-psn_0_123456',
            '--automation-token',
            '--server',
            'ws://ignored.example',
            '--',
            '',
            '  spaced  ',
          ],
          readCurrentDirectory: () => '/work',
        );
        expect(overrides.quitOnExit, isTrue);
        expect(overrides.initialCommand, equals('btop'));
        expect(
          overrides.initialCommandArgs,
          equals(const [
            '-NSDocumentRevisionsDebugMode',
            'YES',
            '-psn_0_123456',
            '--automation-token',
            '--server',
            'ws://ignored.example',
            '--',
            '',
            '  spaced  ',
          ]),
        );
        expect(overrides.serverUrl, isNull);
        expect(overrides.initialWorkingDirectory, equals('/work'));
      },
    );

    test('rejects unregistered --automation-token before later flags and does not misclassify --token values', () {
      final tokenConsumesRejectedFlag = parseDesktopLaunchOverrides(
        args: const ['--token', '--automation-token'],
      );
      expect(tokenConsumesRejectedFlag.token, equals('--automation-token'));
      expect(tokenConsumesRejectedFlag.hasCliToken, isTrue);

      expect(
        () => buildDesktopLaunchArgParser().parse(const [
          '--automation-token',
          'secret',
        ]),
        throwsA(
          isA<ArgParserException>().having(
            (e) => e.argumentName,
            'argumentName',
            equals('--automation-token'),
          ),
        ),
      );

      expect(
        () => parseDesktopLaunchOverrides(
          args: const ['--automation-token', 'secret', '--unknown'],
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('FTERM_AUTOMATION_TOKEN'),
          ),
        ),
      );
    });

    test('handles empty-string --token= and --caster-token= env fallback and conflicts', () {
      final fallback = parseDesktopLaunchOverrides(
        args: const ['--token=', '--caster-token='],
        environment: const {
          'TERMUI_CAST_TOKEN': 'env-viewer',
          'TERMUI_CAST_CASTER_TOKEN': 'env-caster',
        },
      );
      expect(fallback.hasCliToken, isTrue);
      expect(fallback.hasCliCasterToken, isTrue);
      expect(fallback.token, equals('env-viewer'));
      expect(fallback.casterToken, equals('env-caster'));

      expect(
        () => parseDesktopLaunchOverrides(
          args: const ['--token=', '--token-file=secret.tok'],
        ),
        throwsFormatException,
      );
      expect(
        () => parseDesktopLaunchOverrides(
          args: const ['--caster-token=', '--caster-token-file=caster.tok'],
        ),
        throwsFormatException,
      );
    });

    test('throws FormatException for unknown flags, missing values, negations, and bad flag values', () {
      for (final badArgs in const <List<String>>[
        ['--unknown-flag'],
        ['-e', 'btop'],
        ['--command', 'btop'],
        ['--no-trace-exit'],
        ['--automation-driver', '--no-automation-driver'],
        ['--no-quit-on-exit'],
        ['--server'],
        ['--url'],
        ['--token'],
        ['--token-file'],
        ['--caster-token'],
        ['--caster-token-file'],
        ['--iap-service-account'],
        ['--iap-key-file'],
        ['--gcloud-path'],
        ['--tls-ca'],
        ['--trace-out'],
        ['--trace-seconds'],
        ['--automation-port'],
        ['--scrollback-lines'],
        ['--window-title'],
        ['--trace-seconds=5', '--trace-exit=true'],
        ['--automation-driver=1'],
        ['--automation-allow-pty=0'],
        ['--quit-on-exit=true', '--', 'btop'],
        ['--token=abc', '--token-file=secret.tok'],
        ['--caster-token=abc', '--caster-token-file=caster.tok'],
      ]) {
        expect(
          () => parseDesktopLaunchOverrides(args: badArgs),
          throwsFormatException,
          reason: 'Expected FormatException for $badArgs',
        );
      }
    });
  });
}
