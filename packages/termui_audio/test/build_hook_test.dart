import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import '../hook/build.dart';

const _sampleReadelfOutput = '''
Dynamic section at offset 0x2000 contains 12 entries:
  Tag        Type                         Name/Value
 0x0000000000000001 (NEEDED)             Shared library: [libFLAC.so.12]
 0x0000000000000001 (NEEDED)             Shared library: [libogg.so.0]
 0x0000000000000001 (NEEDED)             Shared library: [libopus.so.0]
 0x0000000000000001 (NEEDED)             Shared library: [libvorbis.so.0]
 0x0000000000000001 (NEEDED)             Shared library: [libvorbisfile.so.3]
 0x0000000000000001 (NEEDED)             Shared library: [libstdc++.so.6]
 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
''';

void main() {
  group('stageNonX64LinuxXiphAssets', () {
    late Directory tempDir;
    late Directory outputDir;
    late Directory sysLibDir;
    late File soloudCliSo;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('termui_audio_hook_');
      outputDir = Directory.fromUri(tempDir.uri.resolve('out/'))..createSync();
      sysLibDir = Directory.fromUri(tempDir.uri.resolve('syslib/'))
        ..createSync();
      soloudCliSo = File.fromUri(outputDir.uri.resolve('libsoloud_cli.so'))
        ..writeAsBytesSync(const [0x7f, 0x45, 0x4c, 0x46]);
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test(
      'copies and registers exact DT_NEEDED Xiph SONAMEs from CMakeCache dirs',
      () async {
        final sonames = const [
          'libFLAC.so.12',
          'libogg.so.0',
          'libopus.so.0',
          'libvorbis.so.0',
          'libvorbisfile.so.3',
        ];
        for (final name in sonames) {
          File.fromUri(
            sysLibDir.uri.resolve(name),
          ).writeAsBytesSync([0x7f, ...name.codeUnits]);
        }
        // Unversioned -dev library entry exists on disk to exercise realpath lookup.
        File.fromUri(
          sysLibDir.uri.resolve('libFLAC.so'),
        ).writeAsBytesSync(const [0x7f]);
        // Pre-existing stale SONAME in outputDir is cleanly replaced.
        File.fromUri(
          outputDir.uri.resolve('libFLAC.so.12'),
        ).writeAsBytesSync(const [0x00]);
        // Unrelated leftover file in outputDir must NOT be registered.
        File.fromUri(
          outputDir.uri.resolve('libFLAC.so.14.0.0'),
        ).writeAsBytesSync(const [0x00]);

        final cacheFile = File.fromUri(outputDir.uri.resolve('CMakeCache.txt'))
          ..writeAsStringSync('''
FLAC_LIBRARY:FILEPATH=${sysLibDir.path}${Platform.pathSeparator}libFLAC.so
OGG_LIBRARY:FILEPATH=${sysLibDir.path}${Platform.pathSeparator}libogg.so
OPUS_LIBRARY:FILEPATH=${sysLibDir.path}${Platform.pathSeparator}libopus.so
VORBIS_LIBRARY:FILEPATH=${sysLibDir.path}${Platform.pathSeparator}libvorbis.so
VORBISFILE_LIBRARY:FILEPATH=${sysLibDir.path}${Platform.pathSeparator}libvorbisfile.so
''');
        expect(cacheFile.existsSync(), isTrue);

        final output = BuildOutputBuilder();
        await stageNonX64LinuxXiphAssets(
          packageName: 'termui_audio',
          outputDirectory: outputDir.uri,
          soloudCliPath: soloudCliSo.uri,
          output: output,
          runProcess: (exe, args) async {
            expect(exe, 'readelf');
            expect(args, ['-d', soloudCliSo.path]);
            return ProcessResult(1, 0, _sampleReadelfOutput, '');
          },
        );

        final built = output.build();
        final assetIds = [for (final a in built.assets.code) a.id];
        expect(assetIds, [
          for (final name in sonames) 'package:termui_audio/src/$name',
        ]);
        for (final name in sonames) {
          final staged = File.fromUri(outputDir.uri.resolve(name));
          expect(staged.existsSync(), isTrue);
          expect(staged.readAsBytesSync(), [0x7f, ...name.codeUnits]);
        }
      },
    );

    test('stages nothing when NO_XIPH_LIBS leaves no Xiph DT_NEEDED', () async {
      final output = BuildOutputBuilder();
      await stageNonX64LinuxXiphAssets(
        packageName: 'termui_audio',
        outputDirectory: outputDir.uri,
        soloudCliPath: soloudCliSo.uri,
        output: output,
        runProcess: (_, _) async => ProcessResult(
          1,
          0,
          ' 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]\n',
          '',
        ),
      );
      expect(output.build().assets.code, isEmpty);
    });

    test('logs warning and skips when readelf is unavailable', () async {
      final warnings = <String>[];
      final logger = Logger.detached('test_hook')
        ..level = Level.ALL
        ..onRecord.listen((r) => warnings.add(r.message));
      final output = BuildOutputBuilder();
      await stageNonX64LinuxXiphAssets(
        packageName: 'termui_audio',
        outputDirectory: outputDir.uri,
        soloudCliPath: soloudCliSo.uri,
        output: output,
        logger: logger,
        runProcess: (exe, args) => throw ProcessException(exe, args),
      );
      expect(output.build().assets.code, isEmpty);
      expect(warnings, contains(contains('readelf')));
    });

    test('logs warning and skips when readelf exits non-zero', () async {
      final warnings = <String>[];
      final logger = Logger.detached('test_hook_nonzero')
        ..level = Level.ALL
        ..onRecord.listen((r) => warnings.add(r.message));
      final output = BuildOutputBuilder();
      await stageNonX64LinuxXiphAssets(
        packageName: 'termui_audio',
        outputDirectory: outputDir.uri,
        soloudCliPath: soloudCliSo.uri,
        output: output,
        logger: logger,
        runProcess: (_, _) async => ProcessResult(1, 1, '', 'bad elf'),
      );
      expect(output.build().assets.code, isEmpty);
      expect(warnings, contains(contains('readelf exited 1')));
    });

    test('ignores *-NOTFOUND entries in CMakeCache.txt', () async {
      File.fromUri(
        outputDir.uri.resolve('CMakeCache.txt'),
      ).writeAsStringSync('FLAC_LIBRARY:FILEPATH=FLAC_LIBRARY-NOTFOUND\n');
      final warnings = <String>[];
      final logger = Logger.detached('test_hook_notfound')
        ..level = Level.ALL
        ..onRecord.listen((r) => warnings.add(r.message));
      final output = BuildOutputBuilder();
      await stageNonX64LinuxXiphAssets(
        packageName: 'termui_audio',
        outputDirectory: outputDir.uri,
        soloudCliPath: soloudCliSo.uri,
        output: output,
        logger: logger,
        runProcess: (_, _) async => ProcessResult(
          1,
          0,
          ' 0x0000000000000001 (NEEDED)             Shared library: [libFLAC.so.12]\n',
          '',
        ),
      );
      expect(output.build().assets.code, isEmpty);
      expect(warnings, contains(contains('libFLAC.so.12')));
    });

    test(
      'routes staged Xiph SONAMEs to ToLinkHook when linking is enabled',
      () async {
        final sonames = const [
          'libFLAC.so.12',
          'libogg.so.0',
          'libopus.so.0',
          'libvorbis.so.0',
          'libvorbisfile.so.3',
        ];
        for (final name in sonames) {
          File.fromUri(
            sysLibDir.uri.resolve(name),
          ).writeAsBytesSync([0x7f, ...name.codeUnits]);
        }
        File.fromUri(outputDir.uri.resolve('CMakeCache.txt')).writeAsStringSync(
          'FLAC_LIBRARY:FILEPATH=${sysLibDir.path}${Platform.pathSeparator}libFLAC.so\n',
        );

        final output = BuildOutputBuilder();
        await stageNonX64LinuxXiphAssets(
          packageName: 'termui_audio',
          outputDirectory: outputDir.uri,
          soloudCliPath: soloudCliSo.uri,
          output: output,
          routing: const ToLinkHook('termui_audio'),
          runProcess: (_, _) async =>
              ProcessResult(1, 0, _sampleReadelfOutput, ''),
        );

        final built = output.build();
        expect(built.assets.code, isEmpty);
        final linkedAssets =
            built.assets.encodedAssetsForLinking['termui_audio'] ??
            const <EncodedAsset>[];
        final linkedIds = [
          for (final asset in linkedAssets)
            if (asset.isCodeAsset) asset.asCodeAsset.id,
        ];
        expect(linkedIds, [
          for (final name in sonames) 'package:termui_audio/src/$name',
        ]);
      },
    );
  });
}
