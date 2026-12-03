import 'dart:io';

import 'package:checks/checks.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'support/repo_root.dart';

final RegExp _profileBlockRe = RegExp(
  r'338D0CE9231458BD00FA5F75 /\* Profile \*/ = \{[\s\S]*?name = Profile;\s*\};',
);
final RegExp _releaseBlockRe = RegExp(
  r'33CC10FA2044A3C60003C045 /\* Release \*/ = \{[\s\S]*?name = Release;\s*\};',
);
final RegExp _debugBlockRe = RegExp(
  r'33CC10F92044A3C60003C045 /\* Debug \*/ = \{[\s\S]*?name = Debug;\s*\};',
);
final RegExp _archsArm64Re = RegExp(r'^\s*ARCHS = arm64;$', multiLine: true);
final RegExp _excludedX8664Re = RegExp(
  r'^\s*EXCLUDED_ARCHS = x86_64;$',
  multiLine: true,
);
final RegExp _desktopFlutterBuildRe = RegExp(
  r'flutter build ("\$DESKTOP_OS"|windows) --release[^\n]*',
);

void main() {
  final repoRoot = findRepoRoot();
  final pbxprojFile = File(
    p.join(
      repoRoot,
      'apps',
      'fterm',
      'macos',
      'Runner.xcodeproj',
      'project.pbxproj',
    ),
  );
  final ftermPubspecFile = File(
    p.join(repoRoot, 'apps', 'fterm', 'pubspec.yaml'),
  );
  final workflowFile = File(
    p.join(repoRoot, '.github', 'workflows', 'release-fterm.yml'),
  );

  group('fterm release size optimizations (#593)', () {
    test(
      'macOS Xcode project targets arm64-only in Release and Profile without breaking Debug',
      () {
        final pbxproj = pbxprojFile.readAsStringSync().replaceAll('\r\n', '\n');

        final profileBlock = _profileBlockRe.firstMatch(pbxproj)?.group(0);
        final releaseBlock = _releaseBlockRe.firstMatch(pbxproj)?.group(0);
        final debugBlock = _debugBlockRe.firstMatch(pbxproj)?.group(0);

        check(profileBlock).isNotNull();
        check(releaseBlock).isNotNull();
        check(debugBlock).isNotNull();

        check(_archsArm64Re.hasMatch(profileBlock!)).isTrue();
        check(_excludedX8664Re.hasMatch(profileBlock)).isTrue();
        check(_archsArm64Re.hasMatch(releaseBlock!)).isTrue();
        check(_excludedX8664Re.hasMatch(releaseBlock)).isTrue();

        check(_archsArm64Re.hasMatch(debugBlock!)).isFalse();
        check(_excludedX8664Re.hasMatch(debugBlock)).isFalse();
      },
    );

    test(
      'apps/fterm/pubspec.yaml restricts NotoColorEmoji-COLRv1.ttf to linux, web, and android',
      () {
        final doc = loadYaml(ftermPubspecFile.readAsStringSync()) as YamlMap;
        final flutter = doc['flutter'] as YamlMap;
        final assets = flutter['assets'] as YamlList;

        YamlMap? emojiAsset;
        for (final entry in assets) {
          if (entry is YamlMap &&
              entry['path'] == 'fonts/NotoColorEmoji-COLRv1.ttf') {
            emojiAsset = entry;
            break;
          }
        }
        check(emojiAsset).isNotNull();
        final platforms = [
          for (final p in (emojiAsset!['platforms'] as YamlList)) '$p',
        ];
        check(platforms).unorderedEquals(const ['linux', 'web', 'android']);
      },
    );

    test(
      'release-fterm.yml strips impellerc, enforces arm64-only and no soloud_cli/NotoColorEmoji, and uploads split debug symbols',
      () {
        final yaml = workflowFile.readAsStringSync().replaceAll('\r\n', '\n');

        // 1. macOS arm64-only verification gate (zero x86_64 Mach-O slices).
        check(yaml).contains('archs="\$(lipo -archs "\$bin_path")"');
        check(yaml).contains('if [ "\$archs" != "arm64" ]; then');
        check(yaml).contains('if [[ "\$file_desc" == *Mach-O* ]]; then');

        // 2. impellerc made writable, stripped before codesigning, and smoke-tested on macOS.
        check(
          yaml,
        ).contains(r'chmod u+w,a+x "${MACOS_APP}/Contents/Helpers/impellerc"');
        check(
          yaml,
        ).contains(r'strip "${MACOS_APP}/Contents/Helpers/impellerc"');
        check(
          yaml,
        ).contains(r'"${MACOS_APP}/Contents/Helpers/impellerc" --help');

        // 3. Archive checks write tar listings to a file (no pipefail SIGPIPE or ! tar masking).
        check(yaml).contains(
          r'tar -tzf "dist/fterm-${TARGET}.tar.gz" > apps/fterm/build/macos/archive.list',
        );
        check(yaml).contains(
          r"! grep -Eq '(soloud_cli\.framework|NotoColorEmoji-COLRv1\.ttf)' apps/fterm/build/macos/archive.list",
        );
        check(yaml).contains(
          r'tar -tzf "dist/fterm-${TARGET}-symbols.tar.gz" > apps/fterm/build/fterm-symbols.archive.list',
        );

        // 4. Duplicate soloud_cli asserted absent across macOS, Linux, and Windows bundles.
        check(yaml).contains(
          r'if [ -e "${MACOS_APP}/Contents/Frameworks/soloud_cli.framework" ]; then',
        );
        check(
          yaml,
        ).contains(r'! test -e "${LINUX_BUNDLE}/lib/libsoloud_cli.so"');
        check(yaml).contains(
          r'AUDIO_SO="${LINUX_BUNDLE}/lib/libflutter_soloud_plugin.so"',
        );
        check(yaml).not((it) => it.contains('for audio_so in'));
        check(yaml).contains(
          '-ForbiddenEntries @("soloud_cli.dll", "data/flutter_assets/fonts/NotoColorEmoji-COLRv1.ttf")',
        );

        // 5. Every desktop flutter build invocation passes --split-debug-info (without --obfuscate)
        //    and uploads per-target symbol archives.
        final buildLines = [
          for (final m in _desktopFlutterBuildRe.allMatches(yaml)) m.group(0)!,
        ];
        check(buildLines.length).equals(3);
        for (final line in buildLines) {
          check(line).contains('--split-debug-info=');
          check(line).not((it) => it.contains('--obfuscate'));
        }
        check(yaml).contains(r'fterm-${TARGET}-symbols.tar.gz');
        check(yaml).contains(r'fterm-$($env:TARGET)-symbols.zip');
        check(yaml).contains(r'app.$($env:TARGET).symbols');
        check(yaml).contains('name: fterm-\${{ matrix.target }}-symbols');
      },
    );
  });
}
