import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/workspace/tab_color_palette.dart';
import 'package:fterm/src/workspace/tab_shader_rules.dart';
import 'package:fterm/src/workspace/workspace_overlay_machine.dart';
import 'package:fterm/src/workspace/workspace_overlay_types.dart';

void _noop() {}

WorkspaceOverlayMachine _createOverlayMachine() => WorkspaceOverlayMachine(
  onDisarmLeader: _noop,
  onEnsureAboutInitialized: _noop,
  onEnsureLicensesLoaded: _noop,
  onCaptureWhatsNewSnapshot: _noop,
  onClearWhatsNewSnapshot: _noop,
  onCaptureCommandPaletteSnapshot: _noop,
  onCommitCommandPalettePreview: _noop,
  onRollbackCommandPalettePreview: _noop,
  onCancelUploadCoordinator: (_) {},
);

void main() {
  group('TabAutoMatchMode and compatibility aliases', () {
    test('parses wire names and keeps TabColorPalette typedef aliases', () {
      expect(TabAutoMatchMode.fromWireName('off'), TabAutoMatchMode.off);
      expect(TabAutoMatchMode.fromWireName('onOpen'), TabAutoMatchMode.onOpen);
      expect(TabAutoMatchMode.fromWireName('on_open'), TabAutoMatchMode.onOpen);
      expect(TabAutoMatchMode.fromWireName('live'), TabAutoMatchMode.live);
      expect(TabAutoMatchMode.fromWireName(null), TabAutoMatchMode.live);
      expect(TabAutoMatchMode.fromWireName('unknown'), TabAutoMatchMode.live);

      // Backward-compatible typedef aliases exported from tab_color_palette.dart.
      const TabColorMatchKind colorKind = TabMatchKind.glob;
      const TabAutoColorMode colorMode = TabAutoMatchMode.onOpen;
      expect(colorKind, TabColorMatchKind.glob);
      expect(colorMode, TabAutoColorMode.onOpen);
      expect(
        TabAutoColorRule.maxPatternLength,
        TitlePatternMatcher.maxPatternLength,
      );
    });
  });

  group('TitlePatternMatcher', () {
    test(
      'normalizes patterns and rejects empty, overlong, or invalid chars',
      () {
        expect(TitlePatternMatcher.normalizePattern('  prod-*  '), 'prod-*');
        expect(TitlePatternMatcher.normalizePattern(''), isNull);
        expect(TitlePatternMatcher.normalizePattern('   '), isNull);
        expect(TitlePatternMatcher.normalizePattern('#comment'), isNull);
        expect(TitlePatternMatcher.normalizePattern('foo=bar'), isNull);
        expect(TitlePatternMatcher.normalizePattern('bad\nline'), isNull);
        expect(TitlePatternMatcher.normalizePattern('bad\x00null'), isNull);
        expect(TitlePatternMatcher.normalizePattern('bad\x7Fdel'), isNull);

        final maxLen = 'a' * TitlePatternMatcher.maxPatternLength;
        expect(TitlePatternMatcher.normalizePattern(maxLen), maxLen);
        expect(TitlePatternMatcher.normalizePattern('${maxLen}x'), isNull);
      },
    );

    test('classifies exact, glob, and regex patterns', () {
      expect(TitlePatternMatcher.classifyPattern('zsh'), TabMatchKind.exact);
      expect(TitlePatternMatcher.classifyPattern('prod-*'), TabMatchKind.glob);
      expect(TitlePatternMatcher.classifyPattern('web-?'), TabMatchKind.glob);
      expect(
        TitlePatternMatcher.classifyPattern('/^ssh\\b/'),
        TabMatchKind.regex,
      );
      expect(
        TitlePatternMatcher.classifyPattern('.*/pwsh.exe'),
        TabMatchKind.regex,
      );
      expect(
        TitlePatternMatcher.classifyPattern('prod|stage'),
        TabMatchKind.regex,
      );
      expect(TitlePatternMatcher.classifyPattern('^dev\$'), TabMatchKind.regex);
      expect(
        TitlePatternMatcher.classifyPattern('node[0-9]'),
        TabMatchKind.regex,
      );
    });

    test(
      'validates regex syntax and blocks ReDoS nested quantifiers and backrefs',
      () {
        expect(TitlePatternMatcher.isValidPattern('zsh'), isTrue);
        expect(TitlePatternMatcher.isValidPattern('prod-*'), isTrue);
        expect(TitlePatternMatcher.isValidPattern(r'/^ssh\s+prod/'), isTrue);
        expect(TitlePatternMatcher.isValidPattern(r'/[a-z+1]+/'), isTrue);
        expect(TitlePatternMatcher.isValidPattern(r'/\(a+\)+/'), isTrue);
        expect(TitlePatternMatcher.isValidPattern(r'/[\1]+/'), isTrue);
        expect(TitlePatternMatcher.isValidPattern('prod|stage'), isTrue);
        expect(TitlePatternMatcher.isValidPattern('(prod|stage)-.*'), isTrue);
        expect(TitlePatternMatcher.isValidPattern(r'/(a\|b)+/'), isTrue);
        expect(TitlePatternMatcher.isValidPattern('/[a|b]+/'), isTrue);
        expect(TitlePatternMatcher.isValidPattern('/(?:foo)+/'), isTrue);
        expect(
          TitlePatternMatcher.compile('/(?:foo)+/').matches('foofoo'),
          isTrue,
        );
        expect(TitlePatternMatcher.isValidPattern('/(?:foo|bar)/'), isTrue);
        expect(
          TitlePatternMatcher.compile('/(?:foo|bar)/').matches('bar'),
          isTrue,
        );
        expect(TitlePatternMatcher.isValidPattern('/(?=foo)/'), isTrue);
        expect(
          TitlePatternMatcher.compile('/(?=foo)/').matches('foobar'),
          isTrue,
        );
        expect(TitlePatternMatcher.isValidPattern('/(?!bar)foo/'), isTrue);
        expect(TitlePatternMatcher.isValidPattern('/(?<name>foo)/'), isTrue);
        expect(TitlePatternMatcher.isValidPattern(r'/(\(\?)+/'), isTrue);

        for (final bad in const <String>[
          '//',
          '/[unclosed/',
          '/(a+)+/',
          '/(a*)*/',
          '/(a+){2,}/',
          '/((a+))+/',
          '/(a{2,})+/',
          '/(a?){30}a{30}\$/',
          '/(a?)+\$/',
          '/((a)?)+/',
          r'/(\(?\()+$/',
          r'/(\(?)+/',
          r'/(?:\(?a)+/',
          '/(a|a)+\$/',
          '/(a|aa)+\$/',
          '/(a|a)*/',
          '(foo|bar){2,}',
          '/((a|b))+/',
          r'/(\w+)\1/',
          r'/(\w+)\2/',
          r'/(?<g>\w+)\k<g>/',
        ]) {
          expect(
            () => TitlePatternMatcher.validatePattern(bad),
            throwsFormatException,
            reason: 'Expected $bad to be rejected',
          );
          expect(TitlePatternMatcher.isValidPattern(bad), isFalse);
          expect(
            () => TitlePatternMatcher.compile(bad),
            throwsFormatException,
            reason: 'Expected compile($bad) to throw',
          );
        }

        expect(
          () => TitlePatternMatcher.validatePattern('/(a|a)+\$/'),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('quantified alternations'),
            ),
          ),
        );

        final unquantifiedAlt = TitlePatternMatcher.compile('prod|stage');
        expect(unquantifiedAlt.matches('prod'), isTrue);
        expect(unquantifiedAlt.matches('stage'), isTrue);
        expect(unquantifiedAlt.matches('dev'), isFalse);

        final groupedAlt = TitlePatternMatcher.compile('(prod|stage)-.*');
        expect(groupedAlt.matches('prod-api'), isTrue);
        expect(groupedAlt.matches('stage-1'), isTrue);
        expect(groupedAlt.matches('dev-1'), isFalse);

        // TabAutoShaderRules and TabAutoColorRules both drop quantified
        // alternations while preserving safe unquantified alternations.
        final shaderRules = TabAutoShaderRules.fromRules(<TabAutoShaderRule>[
          const TabAutoShaderRule(
            pattern: '/(a|a)+\$/',
            spec: TabShaderSpec.none,
          ),
          const TabAutoShaderRule(
            pattern: '/(a|aa)+\$/',
            spec: TabShaderSpec.none,
          ),
          const TabAutoShaderRule(
            pattern: 'prod|stage',
            spec: TabShaderSpec.none,
          ),
          const TabAutoShaderRule(
            pattern: '(prod|stage)-.*',
            spec: TabShaderSpec.none,
          ),
        ]);
        expect(shaderRules.rules.map((r) => r.pattern), <String>[
          'prod|stage',
          '(prod|stage)-.*',
        ]);

        final colorRules = TabAutoColorRules.fromRules(const <TabAutoColorRule>[
          TabAutoColorRule(pattern: '/(a|a)+\$/', colorRef: 'preset:crimson'),
          TabAutoColorRule(pattern: '/(a|aa)+\$/', colorRef: 'preset:crimson'),
          TabAutoColorRule(pattern: 'prod|stage', colorRef: 'preset:emerald'),
          TabAutoColorRule(
            pattern: '(prod|stage)-.*',
            colorRef: 'preset:amber',
          ),
        ]);
        expect(colorRules.rules.map((r) => r.pattern), <String>[
          'prod|stage',
          '(prod|stage)-.*',
        ]);
      },
    );

    test('compiles and matches exact, glob, regex, Windows paths, and 512-char cap', () {
      final exact = TitlePatternMatcher.compile('C:/Users/Dev');
      expect(exact.kind, TabMatchKind.exact);
      expect(exact.matches('  c:\\users\\dev  '), isTrue);
      expect(exact.matches(''), isFalse);
      expect(exact.matches('other'), isFalse);

      final glob = TitlePatternMatcher.compile('**/bin/pwsh?.exe');
      expect(glob.kind, TabMatchKind.glob);
      expect(glob.matches(r'C:\Program Files\bin\pwsh7.exe'), isTrue);
      expect(glob.matches(r'C:\Program Files\bin\pwsh.exe'), isFalse);

      final regexBracket = TitlePatternMatcher.compile(r'app[1]+\.log');
      expect(regexBracket.kind, TabMatchKind.regex);
      expect(regexBracket.matches('app11.log'), isTrue);
      final pureGlobMeta = TitlePatternMatcher.compile('app.v1-*.log');
      expect(pureGlobMeta.kind, TabMatchKind.glob);
      expect(pureGlobMeta.matches('app.v1-main.log'), isTrue);
      expect(pureGlobMeta.matches('appXv1-main.log'), isFalse);

      final explicitRegex = TitlePatternMatcher.compile('/pwsh\\.exe\$/');
      expect(explicitRegex.kind, TabMatchKind.regex);
      expect(explicitRegex.matches(r'C:\Windows\pwsh.exe'), isTrue);

      final implicitRegex = TitlePatternMatcher.compile('.*/pwsh\\.exe');
      expect(implicitRegex.kind, TabMatchKind.regex);
      expect(implicitRegex.matches(r'C:\Windows\pwsh.exe'), isTrue);
      expect(implicitRegex.matches(r'C:\Windows\pwsh.exe extra'), isFalse);

      // Untrusted titles longer than 512 chars are truncated before matching.
      final pad = 'x' * TitlePatternMatcher.maxMatchedTitleLength;
      final needleRegex = TitlePatternMatcher.compile('/needle/');
      expect(needleRegex.matches('${pad}needle'), isFalse);
      expect(needleRegex.matches('${'x' * 100}needle$pad'), isTrue);
    });

    test('initialPatternForTitle escapes regex metacharacters and Windows slashes', () {
      expect(TitlePatternMatcher.initialPatternForTitle('zsh'), 'zsh');
      expect(TitlePatternMatcher.initialPatternForTitle('  zsh  '), 'zsh');
      expect(TitlePatternMatcher.initialPatternForTitle('prod-*'), 'prod-*');

      const x86Title = r'C:\Program Files (x86)\Git\bin\bash.exe';
      final escapedX86 = TitlePatternMatcher.initialPatternForTitle(x86Title);
      expect(TitlePatternMatcher.compile(escapedX86).matches(x86Title), isTrue);

      const slashWrapped = '/var/log/';
      final escapedSlash = TitlePatternMatcher.initialPatternForTitle(
        slashWrapped,
      );
      expect(escapedSlash.startsWith('^'), isTrue);
      expect(
        TitlePatternMatcher.compile(escapedSlash).matches(slashWrapped),
        isTrue,
      );

      // Untrimmed slash-wrapped titles must still be anchored after trimming
      // so normalizePattern + compile matches literal slashes, not 'var/log'.
      const untrimmedSlashWrapped = ' /var/log/ ';
      final escapedUntrimmedSlash = TitlePatternMatcher.initialPatternForTitle(
        untrimmedSlashWrapped,
      );
      expect(escapedUntrimmedSlash.startsWith('^'), isTrue);
      expect(escapedUntrimmedSlash.endsWith(r'$'), isTrue);
      final normalizedSlash = TitlePatternMatcher.normalizePattern(
        escapedUntrimmedSlash,
      );
      expect(normalizedSlash, isNotNull);
      final compiledSlash = TitlePatternMatcher.compile(normalizedSlash!);
      expect(compiledSlash.matches(untrimmedSlashWrapped), isTrue);
      expect(compiledSlash.matches(slashWrapped), isTrue);
      expect(compiledSlash.matches('var/log'), isFalse);
      expect(compiledSlash.matches('/var/log/extra'), isFalse);

      // Escaping 'a.*b' removes the unescaped '.*' regex trigger, so
      // initialPatternForTitle anchors it as '^a\.\*b$' to preserve regex kind.
      const dotStarTitle = 'a.*b';
      final escapedDotStar = TitlePatternMatcher.initialPatternForTitle(
        dotStarTitle,
      );
      expect(
        TitlePatternMatcher.classifyPattern(escapedDotStar),
        TabMatchKind.regex,
      );
      expect(
        TitlePatternMatcher.compile(escapedDotStar).matches(dotStarTitle),
        isTrue,
      );
      expect(
        TitlePatternMatcher.compile(escapedDotStar).matches('axxxb'),
        isFalse,
      );
    });

    test('addedOrChangedPatterns and shouldPromoteForRuleUpdate capture #671 invariants', () {
      final changed = TitlePatternMatcher.addedOrChangedPatterns<String>(
        previous: const <({String pattern, String value})>[
          (pattern: 'Prod-*', value: 'crt_lottes'),
          (pattern: 'dev-*', value: 'retro_phosphor'),
          (pattern: 'removed-*', value: 'wallpaper_wave'),
        ],
        next: const <({String pattern, String value})>[
          (pattern: 'prod-*', value: 'crt_lottes'), // unchanged (case diff)
          (pattern: 'dev-*', value: 'wallpaper_wave'), // modified
          (pattern: 'stage-*', value: 'retro_phosphor'), // added
        ],
      );
      expect(changed, equals(<String>{'dev-*', 'stage-*'}));

      // Changed winning rule promotes any matching tab.
      expect(
        TitlePatternMatcher.shouldPromoteForRuleUpdate(
          winningPatternLower: 'dev-*',
          changedPatterns: changed,
          isPromotedTab: false,
          previousWinningPatternLower: 'dev-*',
        ),
        isTrue,
      );

      // Unchanged winning rule promotes ONLY the originating promoted tab.
      expect(
        TitlePatternMatcher.shouldPromoteForRuleUpdate(
          winningPatternLower: 'prod-*',
          changedPatterns: changed,
          isPromotedTab: true,
          previousWinningPatternLower: 'prod-*',
        ),
        isTrue,
      );
      expect(
        TitlePatternMatcher.shouldPromoteForRuleUpdate(
          winningPatternLower: 'prod-*',
          changedPatterns: changed,
          isPromotedTab: false,
          previousWinningPatternLower: 'prod-*',
        ),
        isFalse,
      );

      // Retargeting a rule away must not promote an unchanged fallback rule.
      expect(
        TitlePatternMatcher.shouldPromoteForRuleUpdate(
          winningPatternLower: 'prod-*',
          changedPatterns: changed,
          isPromotedTab: true,
          previousWinningPatternLower: 'other-*',
        ),
        isFalse,
      );
    });
  });

  group('TabShaderSpec', () {
    test(
      'normalizes chains, caps at 8 entries per stage, and clamps opacity',
      () {
        expect(TabShaderSpec.none.isNone, isTrue);
        expect(TabShaderSpec.none.hasBackground, isFalse);
        expect(TabShaderSpec.none.hasForeground, isFalse);
        expect(TabShaderSpec.none.backgroundOpacity, isNull);
        expect(identical(TabShaderSpec(), TabShaderSpec.none), isTrue);

        final spec = TabShaderSpec(
          backgroundChain: <String>[
            '  wallpaper_wave  ',
            '',
            '   ',
            'bad\nshader',
            'bad\x7Fshader',
            for (var i = 1; i <= 10; i++) 'bg_$i',
          ],
          foregroundChain: <String>[
            ' crt_lottes ',
            for (var i = 1; i <= 10; i++) 'fg_$i',
          ],
          backgroundOpacity: 1.5,
        );
        expect(spec.isNone, isFalse);
        expect(spec.hasBackground, isTrue);
        expect(spec.hasForeground, isTrue);
        expect(spec.backgroundChain.length, TabShaderSpec.maxPassesPerStage);
        expect(spec.backgroundChain.first, 'wallpaper_wave');
        expect(spec.backgroundChain.last, 'bg_7');
        expect(spec.foregroundChain.length, TabShaderSpec.maxPassesPerStage);
        expect(spec.foregroundChain.first, 'crt_lottes');
        expect(spec.backgroundOpacity, 1.0);
        expect(() => spec.backgroundChain.add('x'), throwsUnsupportedError);
        expect(() => spec.foregroundChain.add('x'), throwsUnsupportedError);

        expect(TabShaderSpec(backgroundOpacity: -0.5).backgroundOpacity, 0.0);
        expect(TabShaderSpec(backgroundOpacity: 0.45).backgroundOpacity, 0.45);
        expect(
          TabShaderSpec(backgroundOpacity: double.nan).backgroundOpacity,
          isNull,
        );
        expect(
          TabShaderSpec(backgroundOpacity: double.infinity).backgroundOpacity,
          isNull,
        );
        expect(
          TabShaderSpec(backgroundOpacity: double.negativeInfinity)
              .backgroundOpacity,
          isNull,
        );

        final copied = spec.copyWith(
          backgroundChain: const <String>['only_bg'],
          clearBackgroundOpacity: true,
        );
        expect(copied.backgroundChain, const <String>['only_bg']);
        expect(copied.foregroundChain, spec.foregroundChain);
        expect(copied.backgroundOpacity, isNull);

        // Per-stage deduplication preserves first occurrence order and still
        // allows reusing a custom shader across background and foreground.
        final deduped = TabShaderSpec(
          backgroundChain: const <String>[
            'wallpaper_wave',
            ' wallpaper_wave ',
            'shared.glsl',
            'shared.glsl',
          ],
          foregroundChain: const <String>[
            'crt_lottes',
            'crt_lottes',
            'shared.glsl',
            ' crt_lottes ',
          ],
        );
        expect(deduped.backgroundChain, const <String>[
          'wallpaper_wave',
          'shared.glsl',
        ]);
        expect(deduped.foregroundChain, const <String>[
          'crt_lottes',
          'shared.glsl',
        ]);

        final decodedDupes = TabShaderSpec.tryFromJson(const <String, Object?>{
          'backgroundChain': <Object?>['wallpaper_wave', 'wallpaper_wave'],
          'foregroundChain': <Object?>['crt_lottes', 'crt_lottes'],
        });
        expect(decodedDupes?.backgroundChain, const <String>['wallpaper_wave']);
        expect(decodedDupes?.foregroundChain, const <String>['crt_lottes']);
      },
    );

    test('round-trips JSON cleanly and rejects malformed payloads', () {
      expect(TabShaderSpec.none.toJsonMap(), isEmpty);
      expect(
        TabShaderSpec.tryFromJson(TabShaderSpec.none.toJsonMap()),
        TabShaderSpec.none,
      );
      expect(
        TabShaderSpec.tryFromJson(const <String, Object?>{
          'backgroundChain': <Object?>[],
          'foregroundChain': <Object?>[],
        }),
        TabShaderSpec.none,
      );

      final full = TabShaderSpec(
        backgroundChain: const <String>['wallpaper_wave'],
        foregroundChain: const <String>['crt_lottes', 'bloom.glsl'],
        backgroundOpacity: 0.65,
      );
      final encoded = full.toJsonMap();
      final decoded = TabShaderSpec.tryFromJson(encoded);
      expect(decoded, equals(full));
      expect(decoded.hashCode, equals(full.hashCode));
      expect(full.toString(), contains('wallpaper_wave'));

      // Non-string items filtered and non-finite opacity ignored.
      final partial = TabShaderSpec.tryFromJson(<String, Object?>{
        'backgroundChain': <Object?>['wallpaper_wave', 123, '  '],
        'backgroundOpacity': double.nan,
      });
      expect(
        partial,
        TabShaderSpec(backgroundChain: const <String>['wallpaper_wave']),
      );

      // Valid opacity-only payload still decodes cleanly.
      expect(
        TabShaderSpec.tryFromJson(const <String, Object?>{
          'backgroundOpacity': 0.5,
        }),
        TabShaderSpec(backgroundOpacity: 0.5),
      );

      for (final malformed in <Object?>[
        null,
        'crt_lottes',
        42,
        <Object?>['crt_lottes'],
        <String, Object?>{'unrelated': true},
        <String, Object?>{'backgroundChain': 'not-a-list'},
        <String, Object?>{'foregroundChain': 99},
        <String, Object?>{'backgroundOpacity': 'invalid'},
        <String, Object?>{'backgroundOpacity': double.nan},
        <String, Object?>{'backgroundOpacity': double.infinity},
        <String, Object?>{'backgroundOpacity': null},
        <String, Object?>{
          'backgroundChain': <Object?>['wallpaper_wave'],
          'backgroundOpacity': 'invalid',
        },
      ]) {
        expect(
          TabShaderSpec.tryFromJson(malformed),
          isNull,
          reason: 'Expected malformed payload $malformed to decode as null',
        );
      }
    });
  });

  group('TabAutoShaderRules', () {
    test('supports priority order, case-insensitive dedup, withRule, withoutPattern, and 64-rule cap', () {
      expect(TabAutoShaderRules.empty.isEmpty, isTrue);
      expect(TabAutoShaderRules.empty.isNotEmpty, isFalse);
      expect(TabAutoShaderRules.empty.length, 0);
      expect(
        TabAutoShaderRule.maxPatternLength,
        TitlePatternMatcher.maxPatternLength,
      );

      final waveSpec = TabShaderSpec(
        backgroundChain: const <String>['wallpaper_wave'],
        backgroundOpacity: 0.55,
      );
      final crtSpec = TabShaderSpec(
        foregroundChain: const <String>['crt_lottes'],
      );
      final phosphorSpec = TabShaderSpec(
        foregroundChain: const <String>['retro_phosphor'],
      );

      var rules = TabAutoShaderRules.empty
          .withRule(TabAutoShaderRule(pattern: 'prod-*', spec: phosphorSpec))
          .withRule(TabAutoShaderRule(pattern: '*', spec: waveSpec));
      expect(rules.length, 2);
      expect(rules.isNotEmpty, isTrue);
      expect(rules.findMatchingRule('prod-api')?.pattern, 'prod-*');
      expect(rules.match('prod-api'), phosphorSpec);
      expect(rules.match('dev-box'), waveSpec);
      expect(rules.match(''), isNull);

      // Case-insensitive update preserves slot priority.
      rules = rules.withRule(
        TabAutoShaderRule(pattern: 'PROD-*', spec: crtSpec),
      );
      expect(rules.length, 2);
      expect(rules.rules.first.pattern, 'PROD-*');
      expect(rules.match('prod-api'), crtSpec);

      // Rename rule in-place using replacePattern, dropping conflicting duplicate.
      rules = rules.withRule(
        TabAutoShaderRule(pattern: '*', spec: TabShaderSpec.none),
        replacePattern: 'prod-*',
      );
      expect(rules.length, 1);
      expect(rules.rules.single.pattern, '*');
      expect(rules.match('anything'), TabShaderSpec.none);

      // Remove rule case-insensitively.
      rules = rules.withoutPattern('*');
      expect(rules.isEmpty, isTrue);

      // Invalid / ReDoS patterns throw on withRule and are skipped in fromRules.
      expect(
        () => TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(pattern: '  ', spec: crtSpec),
        ),
        throwsFormatException,
      );
      expect(
        () => TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(pattern: '/(a+)+/', spec: crtSpec),
        ),
        throwsFormatException,
      );

      final constructed = TabAutoShaderRules.fromRules(<TabAutoShaderRule>[
        TabAutoShaderRule(pattern: ' /(a+)+/ ', spec: crtSpec),
        TabAutoShaderRule(pattern: 'valid-a', spec: crtSpec),
        TabAutoShaderRule(pattern: 'VALID-A', spec: waveSpec),
      ]);
      expect(constructed.length, 1);
      expect(constructed.rules.single.spec, waveSpec);

      // 64-rule cap in fromRules and withRule.
      final maxed = TabAutoShaderRules.fromRules(<TabAutoShaderRule>[
        for (var i = 0; i < TabAutoShaderRules.maxRules + 5; i++)
          TabAutoShaderRule(pattern: 'rule-$i', spec: crtSpec),
      ]);
      expect(maxed.length, TabAutoShaderRules.maxRules);
      expect(
        () => maxed.withRule(
          TabAutoShaderRule(pattern: 'overflow-rule', spec: crtSpec),
        ),
        throwsFormatException,
      );

      // Replacing an existing rule at max capacity is still allowed.
      final updatedAtCap = maxed.withRule(
        TabAutoShaderRule(pattern: 'rule-0', spec: waveSpec),
      );
      expect(updatedAtCap.length, TabAutoShaderRules.maxRules);
      expect(updatedAtCap.match('rule-0'), waveSpec);

      // Value equality & toString.
      final ruleA = TabAutoShaderRule(pattern: 'zsh', spec: crtSpec);
      final ruleB = TabAutoShaderRule(pattern: 'zsh', spec: crtSpec);
      expect(ruleA, equals(ruleB));
      expect(ruleA.hashCode, equals(ruleB.hashCode));
      expect(ruleA.toString(), contains('zsh'));
      expect(TabShaderSource.values.length, 5);
    });

    test('round-trips JSON and ignores malformed entries', () {
      final rules = TabAutoShaderRules.fromRules(<TabAutoShaderRule>[
        TabAutoShaderRule(
          pattern: 'prod-*',
          spec: TabShaderSpec(
            backgroundChain: const <String>['wallpaper_wave'],
            foregroundChain: const <String>['retro_phosphor'],
            backgroundOpacity: 0.7,
          ),
        ),
        const TabAutoShaderRule(pattern: 'plain', spec: TabShaderSpec.none),
      ]);

      final jsonList = rules.toJsonList();
      final decoded = TabAutoShaderRules.fromJson(jsonList);
      expect(decoded, equals(rules));
      expect(decoded.hashCode, equals(rules.hashCode));
      expect(decoded.match('plain'), TabShaderSpec.none);

      expect(TabAutoShaderRules.fromJson('not-a-list'), isEmpty);
      expect(TabAutoShaderRules.fromJson(null), isEmpty);

      final resilient = TabAutoShaderRules.fromJson(<Object?>[
        'not-a-map',
        <String, Object?>{'pattern': 123, 'spec': <String, Object?>{}},
        <String, Object?>{'pattern': '/(a+)+/', 'spec': <String, Object?>{}},
        <String, Object?>{'pattern': 'bad-spec', 'spec': 'oops'},
        <String, Object?>{
          'pattern': 'ok-*',
          'spec': <String, Object?>{
            'foregroundChain': <Object?>['crt_lottes'],
          },
        },
      ]);
      expect(resilient.length, 1);
      expect(
        resilient.match('ok-1'),
        TabShaderSpec(foregroundChain: const <String>['crt_lottes']),
      );
    });
  });

  group('FtermPreferences & WebTabResumeState tab shader persistence', () {
    test(
      'omits default tab shader fields from JSON and round-trips custom values',
      () {
        final defaultMap = jsonDecode(
          FtermPreferences.defaults.toJsonString(),
        ) as Map<String, Object?>;
        expect(defaultMap.containsKey('tabAutoShaderRules'), isFalse);
        expect(defaultMap.containsKey('tabAutoShaderMode'), isFalse);

        final rules = TabAutoShaderRules.empty.withRule(
          TabAutoShaderRule(
            pattern: '*prod*',
            spec: TabShaderSpec(
              backgroundChain: const <String>['wallpaper_wave'],
              foregroundChain: const <String>['crt_lottes'],
              backgroundOpacity: 0.6,
            ),
          ),
        );
        final prefs = FtermPreferences.defaults.copyWith(
          tabAutoShaderRules: rules,
          tabAutoShaderMode: TabAutoMatchMode.onOpen,
        );
        final encoded = prefs.toJsonString();
        final decodedMap = jsonDecode(encoded) as Map<String, Object?>;
        expect(decodedMap['tabAutoShaderMode'], 'onOpen');
        expect(decodedMap['tabAutoShaderRules'], isA<List<Object?>>());

        final roundTripped = FtermPreferences.fromJsonString(encoded);
        expect(roundTripped, equals(prefs));
        expect(roundTripped.hashCode, equals(prefs.hashCode));
        expect(roundTripped.tabAutoShaderRules, equals(rules));
        expect(roundTripped.tabAutoShaderMode, TabAutoMatchMode.onOpen);

        final cleared = prefs.copyWith(
          clearTabAutoShaderRules: true,
          tabAutoShaderMode: TabAutoMatchMode.live,
        );
        expect(cleared.tabAutoShaderRules.isEmpty, isTrue);
        expect(cleared.tabAutoShaderMode, TabAutoMatchMode.live);
        expect(cleared, equals(FtermPreferences.defaults));

        final snakeCaseDecoded = FtermPreferences.fromJsonString(
          jsonEncode(<String, Object?>{
            'tabAutoShaderMode': 'on_open',
            'tabAutoShaderRules': 'malformed',
          }),
        );
        expect(snakeCaseDecoded.tabAutoShaderMode, TabAutoMatchMode.onOpen);
        expect(snakeCaseDecoded.tabAutoShaderRules.isEmpty, isTrue);
      },
    );

    test('WebTabResumeState round-trips pinnedShader, pinned none, and shaderExplicitlyCleared', () {
      const baseline = WebTabResumeState(root: WebResumePaneLeaf('sess-1'));
      final baselineJson = baseline.toJsonMap();
      expect(baselineJson.containsKey('pinnedShader'), isFalse);
      expect(baselineJson.containsKey('shaderExplicitlyCleared'), isFalse);
      expect(WebTabResumeState.tryFromJson(baselineJson), equals(baseline));

      final pinned = WebTabResumeState(
        root: const WebResumePaneLeaf('sess-2'),
        pinnedShader: TabShaderSpec(
          backgroundChain: const <String>['wallpaper_wave'],
          foregroundChain: const <String>['crt_lottes'],
          backgroundOpacity: 0.75,
        ),
      );
      final decodedPinned = WebTabResumeState.tryFromJson(pinned.toJsonMap());
      expect(decodedPinned, equals(pinned));
      expect(decodedPinned.hashCode, equals(pinned.hashCode));

      const pinnedNone = WebTabResumeState(
        root: WebResumePaneLeaf('sess-3'),
        pinnedShader: TabShaderSpec.none,
      );
      final decodedNone = WebTabResumeState.tryFromJson(pinnedNone.toJsonMap());
      expect(decodedNone, equals(pinnedNone));
      expect(decodedNone?.pinnedShader, TabShaderSpec.none);

      const suppressed = WebTabResumeState(
        root: WebResumePaneLeaf('sess-4'),
        shaderExplicitlyCleared: true,
      );
      final decodedSuppressed = WebTabResumeState.tryFromJson(
        suppressed.toJsonMap(),
      );
      expect(decodedSuppressed, equals(suppressed));
      expect(decodedSuppressed?.shaderExplicitlyCleared, isTrue);

      // Malformed pinnedShader field degrades cleanly to null.
      final malformed = WebTabResumeState.tryFromJson(<String, Object?>{
        'root': const WebResumePaneLeaf('sess-5').toJsonMap(),
        'pinnedShader': 'invalid',
      });
      expect(malformed?.pinnedShader, isNull);
    });
  });

  group('WorkspaceOverlayMachine auto-shader consume lifecycle', () {
    test('queues, consumes once, clears on next openSettings, and no-ops after dispose', () {
      final m = _createOverlayMachine();
      addTearDown(m.dispose);

      expect(m.consumeRequestedAutoShaderTitle(), isNull);
      expect(m.consumeRequestedAutoShaderTabId(), isNull);

      expect(
        m.openSettings(
          initialSection: FtermSettingsSection.shaders,
          initialPanelId: 'shaders-tab-rules',
          initialAutoShaderTitle: 'prod-1',
          initialAutoShaderTabId: 'tab-7',
        ),
        isTrue,
      );
      expect(m.activeOverlay, FtermOverlay.settings);
      expect(m.consumeRequestedSettingsSection(), FtermSettingsSection.shaders);
      expect(m.consumeRequestedSettingsPanelId(), 'shaders-tab-rules');
      expect(m.consumeRequestedAutoShaderTitle(), 'prod-1');
      expect(m.consumeRequestedAutoShaderTabId(), 'tab-7');

      // Second consume returns null.
      expect(m.consumeRequestedAutoShaderTitle(), isNull);
      expect(m.consumeRequestedAutoShaderTabId(), isNull);

      // Re-opening without auto-shader arguments clears unconsumed requests.
      m.openSettings(
        initialSection: FtermSettingsSection.shaders,
        initialAutoShaderTitle: 'stale',
        initialAutoShaderTabId: 'tab-stale',
      );
      m.openSettings(initialSection: FtermSettingsSection.interface);
      expect(m.consumeRequestedAutoShaderTitle(), isNull);
      expect(m.consumeRequestedAutoShaderTabId(), isNull);

      // Disposed machine returns false / null.
      m.dispose();
      expect(
        m.openSettings(
          initialSection: FtermSettingsSection.shaders,
          initialAutoShaderTitle: 'after-dispose',
          initialAutoShaderTabId: 'tab-9',
        ),
        isFalse,
      );
      expect(m.consumeRequestedAutoShaderTitle(), isNull);
      expect(m.consumeRequestedAutoShaderTabId(), isNull);
    });
  });
}
