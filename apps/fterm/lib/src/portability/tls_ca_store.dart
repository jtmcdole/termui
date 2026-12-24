import 'dart:typed_data';

import 'tls_ca_store_stub.dart'
    if (dart.library.io) 'tls_ca_store_io.dart'
    as impl;

/// Platform seam for reading an existing `tlsCaPath` PEM file on export and
/// non-destructively installing validated public CA PEM certificates into
/// `<configDir>/certs/` on Desktop import.
abstract interface class TlsCaStore {
  /// Whether this platform supports installing CA PEM files on disk (`true` on
  /// Desktop, `false` on Web and headless no-op stores).
  bool get supportsCertInstall;

  /// Absolute path to `<configDir>/certs`, or `null` on unsupported platforms.
  String? get certsDirectoryPath;

  /// Reads raw bytes from [path], rejecting symlinks and files exceeding
  /// `256 KiB`.
  Future<Uint8List> readCaFileBytes(String path);

  /// Lists existing `.pem` files currently stored in `<configDir>/certs/`
  /// keyed by filename -> raw bytes (used for staging import diffs).
  Future<Map<String, Uint8List>> listInstalledCaCerts();

  /// Persists [validatedPemBytes] under `<configDir>/certs/<filename>` using
  /// private `0600`/ACL permissions, returning the installed path.
  ///
  /// When [overwriteExisting] is `true`, replaces an existing file matching
  /// [filename] (case-insensitively) in place; otherwise resolves a
  /// non-destructive `<stem>-<sha8>.pem` name on collision.
  Future<String> installRelayCaPem(
    String filename,
    Uint8List validatedPemBytes, {
    bool overwriteExisting = false,
  });
}

/// Inert [TlsCaStore] used on Web and in tests without local certificate disk
/// storage.
final class NoopTlsCaStore implements TlsCaStore {
  /// Creates a [NoopTlsCaStore].
  const NoopTlsCaStore();

  @override
  bool get supportsCertInstall => false;

  @override
  String? get certsDirectoryPath => null;

  @override
  Future<Uint8List> readCaFileBytes(String path) => Future.error(
    UnsupportedError('Reading local CA files is unsupported on this platform.'),
  );

  @override
  Future<Map<String, Uint8List>> listInstalledCaCerts() async =>
      const <String, Uint8List>{};

  @override
  Future<String> installRelayCaPem(
    String filename,
    Uint8List validatedPemBytes, {
    bool overwriteExisting = false,
  }) => Future.error(
    UnsupportedError(
      'Installing local CA certificates is unsupported on this platform.',
    ),
  );
}

/// Creates the platform [TlsCaStore] for the current runtime.
TlsCaStore createPlatformTlsCaStore() => impl.createPlatformTlsCaStore();
