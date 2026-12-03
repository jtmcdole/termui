import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:record_use/record_use.dart';
import 'package:test/test.dart';

import '../hook/link.dart' as link_hook;

final RegExp _cliAudioEngineRecordUseRe = RegExp(
  r'^@RecordUse\(\)\r?\nfinal class CliAudioEngine\b',
  multiLine: true,
);

List<CodeAsset> _sampleCliCodeAssets(Uri dir) => [
  CodeAsset(
    package: 'termui_audio',
    name: 'src/soloud_cli.dart',
    linkMode: DynamicLoadingBundled(),
    file: dir.resolve('libsoloud_cli.dylib'),
  ),
  CodeAsset(
    package: 'termui_audio',
    name: 'src/ogg.dll',
    linkMode: DynamicLoadingBundled(),
    file: dir.resolve('ogg.dll'),
  ),
];

LinkInput _buildLinkInput({
  required Directory tempDir,
  required List<CodeAsset> codeAssets,
  Recordings? recordings,
}) {
  Uri? recordedUsesFile;
  if (recordings != null) {
    final file = File.fromUri(tempDir.uri.resolve('recorded_uses.json'));
    file.writeAsStringSync(jsonEncode(recordings.toJson()));
    recordedUsesFile = file.uri;
  }

  final builder = LinkInputBuilder()
    ..setupShared(
      packageRoot: tempDir.uri,
      packageName: 'termui_audio',
      outputDirectoryShared: tempDir.uri.resolve('shared/'),
      outputFile: tempDir.uri.resolve('link_output.json'),
    )
    ..setupLink(
      assets: [for (final asset in codeAssets) asset.encode()],
      assetsFromLinking: const [],
      recordedUsesFile: recordedUsesFile,
    )
    ..addExtension(
      CodeAssetExtension(
        targetOS: .macOS,
        targetArchitecture: .arm64,
        linkModePreference: .dynamic,
        macOS: MacOSCodeConfig(deploymentVersion: AppleVersion(12)),
      ),
    );
  return builder.build();
}

void main() {
  group('termui_audio link hook tree-shaking (Option B)', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('termui_audio_link_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test(
      'drops soloud_cli and Xiph assets when recordedUses has no termui_audio usages',
      () {
        final input = _buildLinkInput(
          tempDir: tempDir,
          codeAssets: _sampleCliCodeAssets(tempDir.uri),
          recordings: Recordings(calls: const {}, instances: const {}),
        );
        final output = LinkOutputBuilder();

        link_hook.linkCliAudioAssets(input, output);

        expect(output.build().assets.code, isEmpty);
      },
    );

    test(
      'drops soloud_cli when recordedUses only contains usages from other packages or non-CLI classes',
      () {
        final otherClass = Class(
          'OtherWidget',
          Library('package:fterm/src/other.dart'),
        );
        final nonCliAudioClass = Class(
          'ApcAudioEncoder',
          Library('package:termui_audio/src/apc_audio_encoder.dart'),
        );
        final input = _buildLinkInput(
          tempDir: tempDir,
          codeAssets: _sampleCliCodeAssets(tempDir.uri),
          recordings: Recordings(
            calls: const {},
            instances: {
              otherClass: [
                InstanceCreationReference(
                  definition: Constructor.unnamed(otherClass),
                  loadingUnit: LoadingUnit('1'),
                  positionalArguments: const [],
                  namedArguments: const {},
                ),
              ],
              nonCliAudioClass: [
                InstanceCreationReference(
                  definition: Constructor.unnamed(nonCliAudioClass),
                  loadingUnit: LoadingUnit('1'),
                  positionalArguments: const [],
                  namedArguments: const {},
                ),
              ],
            },
          ),
        );
        final output = LinkOutputBuilder();

        link_hook.linkCliAudioAssets(input, output);

        expect(output.build().assets.code, isEmpty);
      },
    );

    test(
      'keeps soloud_cli and Xiph assets when CliAudioEngine is recorded as used',
      () {
        final cliEngineClass = Class(
          'CliAudioEngine',
          Library('package:termui_audio/src/impl/cli/cli_audio_engine.dart'),
        );
        final input = _buildLinkInput(
          tempDir: tempDir,
          codeAssets: _sampleCliCodeAssets(tempDir.uri),
          recordings: Recordings(
            calls: const {},
            instances: {
              cliEngineClass: [
                InstanceCreationReference(
                  definition: Constructor.unnamed(cliEngineClass),
                  loadingUnit: LoadingUnit('1'),
                  positionalArguments: const [],
                  namedArguments: const {},
                ),
              ],
            },
          ),
        );
        final output = LinkOutputBuilder();

        link_hook.linkCliAudioAssets(input, output);

        final linkedIds = [for (final a in output.build().assets.code) a.id];
        expect(linkedIds, [
          'package:termui_audio/src/soloud_cli.dart',
          'package:termui_audio/src/ogg.dll',
        ]);
      },
    );

    test(
      'keeps soloud_cli assets as a safe fallback when recordedUses is null',
      () {
        final input = _buildLinkInput(
          tempDir: tempDir,
          codeAssets: _sampleCliCodeAssets(tempDir.uri),
          recordings: null,
        );
        final output = LinkOutputBuilder();

        link_hook.linkCliAudioAssets(input, output);

        final linkedIds = [for (final a in output.build().assets.code) a.id];
        expect(linkedIds, [
          'package:termui_audio/src/soloud_cli.dart',
          'package:termui_audio/src/ogg.dll',
        ]);
      },
    );

    test(
      'main entrypoint round-trips LinkInput JSON and writes validated LinkOutput',
      () async {
        final assets = _sampleCliCodeAssets(tempDir.uri);
        for (final asset in assets) {
          File.fromUri(asset.file!).writeAsBytesSync(const [0, 1, 2, 3]);
        }
        final input = _buildLinkInput(
          tempDir: tempDir,
          codeAssets: assets,
          recordings: Recordings(calls: const {}, instances: const {}),
        );
        final inputFile = File.fromUri(tempDir.uri.resolve('link_input.json'))
          ..writeAsStringSync(jsonEncode(input.json));

        await link_hook.main(['--config', inputFile.path]);

        final outputFile = File.fromUri(input.outputFile);
        expect(outputFile.existsSync(), isTrue);
        final decoded =
            jsonDecode(outputFile.readAsStringSync()) as Map<String, Object?>;
        final linkOutput = LinkOutput(decoded);
        expect(linkOutput.assets.code, isEmpty);
      },
    );

    test('CliAudioEngine is a final class annotated with @RecordUse()', () {
      final uri = Isolate.resolvePackageUriSync(
        Uri.parse('package:termui_audio/src/impl/cli/cli_audio_engine.dart'),
      );
      expect(uri, isNotNull);
      final cliSource = File.fromUri(uri!).readAsStringSync();
      expect(cliSource, contains("import 'package:meta/meta.dart';"));
      expect(cliSource, matches(_cliAudioEngineRecordUseRe));
    });
  });
}
