import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/portability/bundle_manifest.dart';
import 'package:fterm/src/portability/bundle_zip_codec.dart';
import 'package:fterm/src/portability/portability_models.dart';

Uint8List _utf8Bytes(String text) => Uint8List.fromList(utf8.encode(text));

BundleManifest _buildManifest(
  Map<String, Uint8List> files, {
  int version = kCurrentBundleManifestVersion,
}) => BundleManifest(
  version: version,
  appVersion: '0.13.0',
  exportedAtUtc: '2026-12-23T12:00:00.000Z',
  sourcePlatform: 'windows',
  flags: const BundleManifestFlags(
    includeUserThemes: true,
    includePrivateCaCerts: true,
  ),
  entries: <String, BundleManifestEntry>{
    for (final MapEntry(:key, :value) in files.entries)
      key: BundleManifestEntry(sha256: sha256HexOf(value), bytes: value.length),
  },
);

void main() {
  group('bundle_zip_codec', () {
    test('round-trips valid .fterm.zip with shaders, themes, and multiple CA certs', () {
      final files = <String, Uint8List>{
        'settings.json': _utf8Bytes('{"preferences":{"audioMuted":true}}'),
        'shaders/crt.glsl': _utf8Bytes(
          'void mainImage(out vec4 c, in vec2 u) {}',
        ),
        'themes/user_themes.json': _utf8Bytes('{"version":1,"themes":[]}'),
        'certs/work-ca.pem': _utf8Bytes(
          '-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n',
        ),
        'certs/lab-ca.pem': _utf8Bytes(
          '-----BEGIN CERTIFICATE-----\nBBBB\n-----END CERTIFICATE-----\n',
        ),
      };
      final manifest = _buildManifest(files);
      final encoded = encodeBundleZip(manifest: manifest, files: files);

      final decoded = decodeBundleZip(encoded);
      expect(decoded.manifest.version, equals(1));
      expect(decoded.manifest.appVersion, equals('0.13.0'));
      expect(decoded.files.keys, containsAll(files.keys));
      expect(utf8.decode(decoded.files['certs/lab-ca.pem']!), contains('BBBB'));
    });

    test('rejects path traversal, nested certs paths, disallowed files, and unsupported manifest versions', () {
      for (final badPath in const <String>[
        '../escape.glsl',
        r'shaders\..\evil.glsl',
        'certs/sub/ca.pem',
        'certs/ca.key',
        'shaders/CON.glsl',
        'random.txt',
      ]) {
        final badArchive = Archive()
          ..addFile(ArchiveFile.bytes(badPath, _utf8Bytes('bad')));
        final rawZip = Uint8List.fromList(ZipEncoder().encode(badArchive));
        expect(
          () => decodeBundleZip(rawZip),
          throwsFormatException,
          reason: 'Expected decodeBundleZip to reject "$badPath"',
        );
      }

      // Unsupported manifest version > 1.
      final files = <String, Uint8List>{'settings.json': _utf8Bytes('{}')};
      final v2Manifest = _buildManifest(files, version: 2);
      final v2Zip = encodeBundleZip(manifest: v2Manifest, files: files);
      expect(() => decodeBundleZip(v2Zip), throwsFormatException);
    });

    test('rejects symlinks, unmanifested files, SHA-256 mismatches, and decompression bombs', () {
      // Symlink entry.
      final symEntry = ArchiveFile.bytes(
        'shaders/link.glsl',
        _utf8Bytes('/etc/passwd'),
      )..mode = 0xA1FF;
      final symArchive = Archive()..addFile(symEntry);
      expect(
        () => decodeBundleZip(
          Uint8List.fromList(ZipEncoder().encode(symArchive)),
        ),
        throwsFormatException,
      );

      // Unmanifested extra file.
      final files = <String, Uint8List>{'settings.json': _utf8Bytes('{}')};
      final manifest = _buildManifest(files);
      final extraArchive = Archive()
        ..addFile(
          ArchiveFile.bytes(
            'manifest.json',
            _utf8Bytes(manifest.toPrettyJsonString()),
          ),
        )
        ..addFile(ArchiveFile.bytes('settings.json', files['settings.json']!))
        ..addFile(
          ArchiveFile.bytes('shaders/sneaky.glsl', _utf8Bytes('void main(){}')),
        );
      expect(
        () => decodeBundleZip(
          Uint8List.fromList(ZipEncoder().encode(extraArchive)),
        ),
        throwsFormatException,
      );

      // SHA-256 mismatch.
      final tamperedArchive = Archive()
        ..addFile(
          ArchiveFile.bytes(
            'manifest.json',
            _utf8Bytes(manifest.toPrettyJsonString()),
          ),
        )
        ..addFile(ArchiveFile.bytes('settings.json', _utf8Bytes('  ')));
      expect(
        () => decodeBundleZip(
          Uint8List.fromList(ZipEncoder().encode(tamperedArchive)),
        ),
        throwsFormatException,
      );

      // Decompression budget cap (tight 1 KiB cap vs 4 KiB highly compressible payload).
      final bombPayload = Uint8List(4096)..fillRange(0, 4096, 0x41);
      final bombFiles = <String, Uint8List>{
        'settings.json': _utf8Bytes('{}'),
        'shaders/big.glsl': bombPayload,
      };
      final bombZip = encodeBundleZip(
        manifest: _buildManifest(bombFiles),
        files: bombFiles,
      );
      expect(
        () => decodeBundleZip(bombZip, maxTotalBytes: 1024),
        throwsFormatException,
      );
    });

    test('rejects empty, corrupt, missing manifest/settings, bad manifest JSON, and duplicate entries', () {
      expect(() => decodeBundleZip(Uint8List(0)), throwsFormatException);
      expect(
        () => decodeBundleZip(_utf8Bytes('not-a-zip-archive')),
        throwsFormatException,
      );

      // Missing manifest.json.
      final noManifest = Archive()
        ..addFile(ArchiveFile.bytes('settings.json', _utf8Bytes('{}')));
      expect(
        () => decodeBundleZip(
          Uint8List.fromList(ZipEncoder().encode(noManifest)),
        ),
        throwsFormatException,
      );

      // Missing settings.json.
      final onlyShader = <String, Uint8List>{
        'shaders/a.glsl': _utf8Bytes('void main(){}'),
      };
      final noSettingsZip = encodeBundleZip(
        manifest: _buildManifest(onlyShader),
        files: onlyShader,
      );
      expect(() => decodeBundleZip(noSettingsZip), throwsFormatException);

      // Malformed manifest JSON & bad timestamp.
      final badManifest = Archive()
        ..addFile(ArchiveFile.bytes('manifest.json', _utf8Bytes('{bad')))
        ..addFile(ArchiveFile.bytes('settings.json', _utf8Bytes('{}')));
      expect(
        () => decodeBundleZip(
          Uint8List.fromList(ZipEncoder().encode(badManifest)),
        ),
        throwsFormatException,
      );

      expect(
        () => BundleManifest.decodeJsonString('[]'),
        throwsFormatException,
      );
      expect(
        () => BundleManifest.decodeJsonString(
          jsonEncode(<String, Object?>{
            'version': 1,
            'appVersion': '0.13.0',
            'exportedAtUtc': 'not-a-date',
            'sourcePlatform': 'linux',
            'flags': <String, Object?>{},
            'entries': <String, Object?>{},
          }),
        ),
        throwsFormatException,
      );

      // Rejects manifest.json inside encodeBundleZip files map.
      expect(
        () => encodeBundleZip(
          manifest: _buildManifest(const <String, Uint8List>{}),
          files: <String, Uint8List>{'manifest.json': _utf8Bytes('{}')},
        ),
        throwsFormatException,
      );

      // Rejects duplicate entries and excess entry count.
      final dupArchive = Archive()
        ..addFile(ArchiveFile.bytes('settings.json', _utf8Bytes('{}')))
        ..addFile(ArchiveFile.bytes('settings.json', _utf8Bytes('{}')));
      expect(
        () => decodeBundleZip(
          Uint8List.fromList(ZipEncoder().encode(dupArchive)),
        ),
        throwsFormatException,
      );
      expect(
        () => decodeBundleZip(
          Uint8List.fromList(ZipEncoder().encode(dupArchive)),
          maxEntries: 1,
        ),
        throwsFormatException,
      );

      // Allows safe directory entries, rejects missing manifested file & oversized shader.
      final validFiles = <String, Uint8List>{
        'settings.json': _utf8Bytes('{}'),
        'wallpaper/bg.png': Uint8List(16),
      };
      final withDir = Archive()
        ..addFile(ArchiveFile.directory('shaders/'))
        ..addFile(
          ArchiveFile.bytes(
            'manifest.json',
            _utf8Bytes(_buildManifest(validFiles).toPrettyJsonString()),
          ),
        )
        ..addFile(
          ArchiveFile.bytes('settings.json', validFiles['settings.json']!),
        )
        ..addFile(
          ArchiveFile.bytes(
            'wallpaper/bg.png',
            validFiles['wallpaper/bg.png']!,
          ),
        );
      final decodedWithDir = decodeBundleZip(
        Uint8List.fromList(ZipEncoder().encode(withDir)),
      );
      expect(decodedWithDir.files.containsKey('wallpaper/bg.png'), isTrue);

      final missingEntryManifest = _buildManifest(<String, Uint8List>{
        'settings.json': _utf8Bytes('{}'),
        'shaders/missing.glsl': _utf8Bytes('void main(){}'),
      });
      final missingArchive = Archive()
        ..addFile(
          ArchiveFile.bytes(
            'manifest.json',
            _utf8Bytes(missingEntryManifest.toPrettyJsonString()),
          ),
        )
        ..addFile(ArchiveFile.bytes('settings.json', _utf8Bytes('{}')));
      expect(
        () => decodeBundleZip(
          Uint8List.fromList(ZipEncoder().encode(missingArchive)),
        ),
        throwsFormatException,
      );

      final hugeShader = Uint8List(70 * 1024)..fillRange(0, 70 * 1024, 0x41);
      final hugeArchive = Archive()
        ..addFile(ArchiveFile.bytes('shaders/huge.glsl', hugeShader));
      expect(
        () => decodeBundleZip(
          Uint8List.fromList(ZipEncoder().encode(hugeArchive)),
        ),
        throwsFormatException,
      );

      // M7: uncompressed stored entries (writeStream) must count against maxTotalBytes.
      final storedPayload = Uint8List(512)..fillRange(0, 512, 0x42);
      final storedFile = ArchiveFile.bytes('shaders/a.glsl', storedPayload)
        ..compression = CompressionType.none;
      final storedSettings = ArchiveFile.bytes(
        'settings.json',
        _utf8Bytes('{}'),
      )..compression = CompressionType.none;
      final storedManifest = ArchiveFile.bytes(
        'manifest.json',
        _utf8Bytes(
          _buildManifest(<String, Uint8List>{
            'settings.json': _utf8Bytes('{}'),
            'shaders/a.glsl': storedPayload,
          }).toPrettyJsonString(),
        ),
      )..compression = CompressionType.none;
      final storedArchive = Archive()
        ..addFile(storedManifest)
        ..addFile(storedSettings)
        ..addFile(storedFile);
      final storedZip = Uint8List.fromList(
        ZipEncoder().encode(storedArchive, level: DeflateLevel.none),
      );
      expect(
        () => decodeBundleZip(storedZip, maxTotalBytes: 400),
        throwsFormatException,
      );

      // PortabilityException toString formatting.
      expect('${const PortabilityFormatException('bad')}', contains('bad'));
      expect(
        '${const PortabilityAssetException('missing', assetKey: 'a.glsl')}',
        contains('a.glsl'),
      );
      expect(
        '${const PortabilityAssetException('missing')}',
        contains('missing'),
      );
    });
  });
}
