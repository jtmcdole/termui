import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart'
    show expandHomePath;

import '../desktop_config_path_io.dart';
import '../private_file_io.dart';
import '../safe_filename.dart';
import 'bundle_zip_codec.dart';
import 'pem_certificate_guard.dart';
import 'portability_models.dart';
import 'shader_path_remapper.dart';
import 'tls_ca_store.dart';

/// Creates the `dart:io` [TlsCaStore] rooted at `<configDir>/certs`, or
/// [NoopTlsCaStore] under `FLUTTER_TEST` when no override directory is passed.
TlsCaStore createPlatformTlsCaStore({
  Map<String, String>? environment,
  bool? isWindows,
  Directory? certsDirectoryOverride,
}) {
  if (certsDirectoryOverride != null) {
    return IoTlsCaStore(
      certsDirectoryOverride,
      environment: environment,
      isWindows: isWindows,
    );
  }
  final env = environment ?? Platform.environment;
  if (env.containsKey('FLUTTER_TEST')) {
    return const NoopTlsCaStore();
  }
  final resolved = resolveDesktopConfigPath(
    segments: const <String>['certs'],
    environment: env,
    isWindows: isWindows,
  );
  if (resolved == null) {
    return const NoopTlsCaStore();
  }
  return IoTlsCaStore(
    Directory(resolved),
    environment: env,
    isWindows: isWindows,
  );
}

/// Desktop filesystem-backed [TlsCaStore] writing validated public CA PEM
/// certificates into `<configDir>/certs/` with private `0700`/`0600` POSIX
/// permissions or Windows user ACLs.
final class IoTlsCaStore implements TlsCaStore {
  /// Target `<configDir>/certs` directory.
  final Directory certsDirectory;

  final Map<String, String>? _environment;
  final bool? _isWindows;
  final PrivateFileProcessRunner? _processRunner;

  /// Creates an [IoTlsCaStore].
  const IoTlsCaStore(
    this.certsDirectory, {
    this._environment,
    this._isWindows,
    this._processRunner,
  });

  @override
  bool get supportsCertInstall => true;

  @override
  String get certsDirectoryPath => certsDirectory.path;

  @override
  Future<Uint8List> readCaFileBytes(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      throw const PortabilityAssetException('CA certificate path is empty.');
    }
    final resolved = expandHomePath(
      trimmed,
      environment: _environment,
      operatingSystem: (_isWindows ?? Platform.isWindows) ? 'windows' : 'posix',
    );
    final type = await FileSystemEntity.type(resolved, followLinks: false);
    if (type == .link) {
      throw const PortabilitySecurityException(
        'Refusing to read symlinked CA certificate file.',
      );
    }
    if (type != .file) {
      throw PortabilityAssetException(
        'CA certificate file does not exist.',
        assetKey: trimmed,
      );
    }
    final file = File(resolved);
    final size = await file.length();
    if (size > maxPublicCaPemBytes) {
      throw PortabilityFormatException(
        'CA certificate exceeds $maxPublicCaPemBytes-byte limit ($size bytes).',
      );
    }
    return file.readAsBytes();
  }

  @override
  Future<Map<String, Uint8List>> listInstalledCaCerts() async {
    final result = <String, Uint8List>{};
    if (await FileSystemEntity.type(certsDirectory.path, followLinks: false) !=
        .directory) {
      return result;
    }
    await for (final entity in certsDirectory.list(followLinks: false)) {
      if (entity is! File) continue;
      final base = p.basename(entity.path);
      if (p.posix.extension(base).toLowerCase() != '.pem') continue;
      try {
        final size = await entity.length();
        if (size <= maxPublicCaPemBytes) {
          result[base] = await entity.readAsBytes();
        }
      } on FileSystemException {
        continue;
      }
    }
    return result;
  }

  @override
  Future<String> installRelayCaPem(
    String filename,
    Uint8List validatedPemBytes, {
    bool overwriteExisting = false,
  }) async {
    final normalizedPem = validatePublicCaPemBytes(
      validatedPemBytes,
      label: filename,
    );
    final safeName = _validatePemFilename(filename);
    await ensurePrivateDirectoryIo(
      certsDirectory,
      environment: _environment,
      isWindows: _isWindows,
      processRunner: _processRunner,
    );

    final existingHashes = await _readExistingCertHashes();
    final String targetName;
    if (overwriteExisting) {
      final lower = safeName.toLowerCase();
      String? existingCaseName;
      for (final key in existingHashes.keys) {
        if (key.toLowerCase() == lower) {
          existingCaseName = key;
          break;
        }
      }
      targetName = existingCaseName ?? safeName;
    } else {
      final resolution = resolveNonDestructiveFilename(
        desiredFilename: safeName,
        incomingBytes: normalizedPem,
        existingSha256ByName: existingHashes,
      );
      targetName = resolution.resolvedName;
      if (resolution.reusedExisting) {
        return p.join(certsDirectory.path, targetName);
      }
    }
    final targetPath = p.join(certsDirectory.path, targetName);
    await writePrivateFileAtomicallyIo(
      File(targetPath),
      normalizedPem,
      restrictPermissions: true,
      secureParentDirectory: false,
      environment: _environment,
      isWindows: _isWindows,
      processRunner: _processRunner,
    );
    return targetPath;
  }

  String _validatePemFilename(String raw) {
    final safe = validateSafeChildFilename(raw);
    if (p.posix.extension(safe).toLowerCase() != '.pem') {
      throw PortabilityFormatException(
        'CA certificate filename must end in .pem: "$raw".',
      );
    }
    return safe;
  }

  Future<Map<String, String>> _readExistingCertHashes() async {
    final hashes = <String, String>{};
    if (await FileSystemEntity.type(certsDirectory.path, followLinks: false) !=
        .directory) {
      return hashes;
    }
    await for (final entity in certsDirectory.list(followLinks: false)) {
      if (entity is! File) continue;
      final base = p.basename(entity.path);
      if (p.posix.extension(base).toLowerCase() != '.pem') continue;
      try {
        final size = await entity.length();
        if (size <= maxPublicCaPemBytes) {
          hashes[base] = sha256HexOf(await entity.readAsBytes());
        }
      } on FileSystemException {
        continue;
      }
    }
    return hashes;
  }
}
