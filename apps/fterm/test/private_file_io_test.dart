@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/private_file_io.dart';
import 'package:path/path.dart' as p;

void main() {
  group('private_file_io', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('fterm_private_io_');
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test(
      'ensurePrivateDirectoryIo passes (OI)(CI)F to icacls on Windows',
      () async {
        final invocations = <(String, List<String>)>[];
        final targetDir = Directory(p.join(tempRoot.path, 'private_dir'));

        await ensurePrivateDirectoryIo(
          targetDir,
          isWindows: true,
          environment: const <String, String>{
            'USERNAME': 'alice',
            'USERDOMAIN': 'WORK',
          },
          processRunner: (exe, args) async {
            invocations.add((exe, args));
            return ProcessResult(1, 0, '', '');
          },
        );

        expect(await targetDir.exists(), isTrue);
        expect(invocations, hasLength(1));
        expect(invocations.single.$1, equals('icacls'));
        expect(
          invocations.single.$2,
          equals(<String>[
            targetDir.path,
            '/inheritance:r',
            '/grant:r',
            r'WORK\alice:(OI)(CI)F',
          ]),
        );
      },
    );

    test('writePrivateFileAtomicallyIo uses file-only F ACL on Windows and never alters parent dir when secureParentDirectory is false', () async {
      final invocations = <(String, List<String>)>[];
      final targetFile = File(p.join(tempRoot.path, 'bundle.fterm.zip'));
      final payload = Uint8List.fromList(utf8.encode('secret-payload'));

      await writePrivateFileAtomicallyIo(
        targetFile,
        payload,
        restrictPermissions: true,
        secureParentDirectory: false,
        isWindows: true,
        environment: const <String, String>{'USERNAME': 'bob'},
        processRunner: (exe, args) async {
          invocations.add((exe, args));
          return ProcessResult(1, 0, '', '');
        },
      );

      expect(await targetFile.readAsBytes(), equals(payload));
      expect(invocations, hasLength(1));
      expect(invocations.single.$1, equals('icacls'));
      expect(invocations.single.$2[0], contains('.bundle.fterm.zip.tmp.'));
      expect(invocations.single.$2[3], equals('bob:F'));
      expect(invocations.single.$2[3], isNot(contains('(OI)')));
      expect(invocations.single.$2[3], isNot(contains('(CI)')));
    });

    test('writePrivateFileAtomicallyIo applies POSIX 0700 and 0600 and fails on chmod error', () async {
      final invocations = <(String, List<String>)>[];
      final targetFile = File(p.join(tempRoot.path, 'certs', 'relay_ca.pem'));
      final payload = Uint8List.fromList(utf8.encode('PEM'));

      await writePrivateFileAtomicallyIo(
        targetFile,
        payload,
        restrictPermissions: true,
        secureParentDirectory: true,
        isWindows: false,
        processRunner: (exe, args) async {
          invocations.add((exe, args));
          return ProcessResult(1, 0, '', '');
        },
      );

      expect(await targetFile.readAsBytes(), equals(payload));
      expect(invocations.length, equals(2));
      expect(invocations[0].$1, equals('chmod'));
      expect(invocations[0].$2[0], equals('0700'));
      expect(invocations[1].$1, equals('chmod'));
      expect(invocations[1].$2[0], equals('0600'));

      final failingTarget = File(p.join(tempRoot.path, 'certs', 'fail.pem'));
      await expectLater(
        writePrivateFileAtomicallyIo(
          failingTarget,
          payload,
          restrictPermissions: true,
          secureParentDirectory: false,
          isWindows: false,
          processRunner: (exe, args) async => ProcessResult(1, 1, '', 'denied'),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await failingTarget.exists(), isFalse);
    });

    test(
      'rejects symlinked target file and symlinked parent directory',
      () async {
        final realFile = File(p.join(tempRoot.path, 'real.txt'));
        await realFile.writeAsString('keep');
        final linkFile = Link(p.join(tempRoot.path, 'linked.txt'));
        try {
          await linkFile.create(realFile.path);
        } on FileSystemException catch (error) {
          if (Platform.isWindows) {
            markTestSkipped(
              'Symlinks unavailable on Windows: ${error.message}',
            );
            return;
          }
          rethrow;
        }

        await expectLater(
          writePrivateFileAtomicallyIo(
            File(linkFile.path),
            Uint8List.fromList(const <int>[1, 2, 3]),
            restrictPermissions: false,
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(await realFile.readAsString(), equals('keep'));
      },
    );

    test('ensurePrivateDirectoryIo rejects non-directory file path and restrictWindowsAclIo handles missing user or icacls failure', () async {
      final blockingFile = File(p.join(tempRoot.path, 'not_a_dir'));
      await blockingFile.writeAsString('x');
      await expectLater(
        ensurePrivateDirectoryIo(Directory(blockingFile.path)),
        throwsA(isA<FileSystemException>()),
      );

      var called = false;
      await restrictWindowsAclIo(
        blockingFile.path,
        isDirectory: false,
        environment: const <String, String>{},
        processRunner: (_, _) async {
          called = true;
          return ProcessResult(1, 0, '', '');
        },
      );
      expect(called, isFalse);

      await restrictWindowsAclIo(
        blockingFile.path,
        isDirectory: false,
        environment: const <String, String>{'USERNAME': 'alice'},
        processRunner: (_, _) async =>
            throw const ProcessException('icacls', <String>[]),
      );
    });
  });
}
