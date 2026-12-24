@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/portability/pem_certificate_guard.dart';
import 'package:fterm/src/portability/portability_models.dart';
import 'package:fterm/src/portability/tls_ca_store.dart' show NoopTlsCaStore;
import 'package:fterm/src/portability/tls_ca_store_io.dart';
import 'package:path/path.dart' as p;

Uint8List _pemBytes(String tag) {
  final body = base64Encode(utf8.encode('test-ca-$tag-body'));
  return Uint8List.fromList(
    utf8.encode(
      '-----BEGIN CERTIFICATE-----\n$body\n-----END CERTIFICATE-----\n',
    ),
  );
}

void main() {
  group('IoTlsCaStore', () {
    late Directory tempRoot;
    late IoTlsCaStore store;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('fterm_tls_ca_store_');
      store = IoTlsCaStore(
        Directory(p.join(tempRoot.path, 'certs')),
        isWindows: true,
        environment: const <String, String>{'USERNAME': 'alice'},
        processRunner: (_, _) async => ProcessResult(1, 0, '', ''),
      );
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('installs validated PEM, reuses matching SHA-256, and suffixes collisions', () async {
      final pemA = _pemBytes('alpha');
      final pemB = _pemBytes('beta');

      final firstPath = await store.installRelayCaPem('work.pem', pemA);
      expect(p.basename(firstPath), equals('work.pem'));
      expect(await File(firstPath).readAsBytes(), equals(pemA));

      // Identical content reuses existing file.
      final reusedPath = await store.installRelayCaPem('work.pem', pemA);
      expect(reusedPath, equals(firstPath));

      // Differing content with same name (case-insensitively) suffixes <stem>-<sha8>.pem.
      final collidedPath = await store.installRelayCaPem('WORK.pem', pemB);
      expect(collidedPath, isNot(equals(firstPath)));
      expect(p.basename(collidedPath), startsWith('WORK-'));
      expect(p.basename(collidedPath), endsWith('.pem'));
      expect(await File(collidedPath).readAsBytes(), equals(pemB));
      expect(await File(firstPath).readAsBytes(), equals(pemA));

      // Explicit overwrite replaces the case-matched file in place.
      final overwrittenPath = await store.installRelayCaPem(
        'WORK.pem',
        pemB,
        overwriteExisting: true,
      );
      expect(overwrittenPath, equals(firstPath));
      expect(await File(firstPath).readAsBytes(), equals(pemB));

      final listed = await store.listInstalledCaCerts();
      expect(listed.keys, contains('work.pem'));
    });

    test('readCaFileBytes expands ~/ and ~\\ home paths (M11)', () async {
      final homeCert = File(p.join(tempRoot.path, 'ca', 'corp.pem'));
      await homeCert.parent.create(recursive: true);
      final pem = _pemBytes('home');
      await homeCert.writeAsBytes(pem);
      final homeStore = IoTlsCaStore(
        Directory(p.join(tempRoot.path, 'certs')),
        isWindows: false,
        environment: <String, String>{'HOME': tempRoot.path},
        processRunner: (_, _) async => ProcessResult(1, 0, '', ''),
      );
      expect(await homeStore.readCaFileBytes('~/ca/corp.pem'), equals(pem));
    });

    test(
      'readCaFileBytes rejects missing files, oversized files, and symlinks',
      () async {
        await expectLater(
          store.readCaFileBytes(p.join(tempRoot.path, 'missing.pem')),
          throwsA(isA<PortabilityAssetException>()),
        );

        final bigFile = File(p.join(tempRoot.path, 'big.pem'));
        await bigFile.writeAsBytes(Uint8List(maxPublicCaPemBytes + 1));
        await expectLater(
          store.readCaFileBytes(bigFile.path),
          throwsA(isA<PortabilityFormatException>()),
        );

        final realPem = File(p.join(tempRoot.path, 'real.pem'));
        await realPem.writeAsBytes(_pemBytes('real'));
        final linkPem = Link(p.join(tempRoot.path, 'linked.pem'));
        try {
          await linkPem.create(realPem.path);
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
          store.readCaFileBytes(linkPem.path),
          throwsA(isA<PortabilitySecurityException>()),
        );
      },
    );

    test('validates empty path, non-.pem filenames, NoopTlsCaStore, and FLUTTER_TEST isolation', () async {
      await expectLater(
        store.readCaFileBytes('   '),
        throwsA(isA<PortabilityAssetException>()),
      );
      await expectLater(
        store.installRelayCaPem('cert.crt', _pemBytes('crt')),
        throwsA(isA<PortabilityFormatException>()),
      );

      final noop = createPlatformTlsCaStore(
        environment: const <String, String>{'FLUTTER_TEST': 'true'},
      );
      expect(noop.supportsCertInstall, isFalse);
      expect(noop.certsDirectoryPath, isNull);
      await expectLater(noop.readCaFileBytes('/a.pem'), throwsUnsupportedError);
      await expectLater(
        noop.installRelayCaPem('a.pem', _pemBytes('a')),
        throwsUnsupportedError,
      );

      final noEnv = createPlatformTlsCaStore(
        environment: const <String, String>{},
        isWindows: true,
      );
      expect(noEnv, isA<NoopTlsCaStore>());
    });
  });
}
