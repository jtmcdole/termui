import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'iap_token_signer.dart';

/// Async byte reader seam for hermetic TLS material loading.
typedef FileBytesReader = Future<Uint8List> Function(String path);

Future<Uint8List> _defaultFileBytesReader(String path) =>
    File(path).readAsBytes();

String _requireNonEmptyPath(String path, String name) {
  final trimmed = path.trim();
  if (trimmed.isEmpty) {
    throw ArgumentError.value(path, name, 'TLS path must not be empty.');
  }
  return trimmed;
}

String? _normalizeOptionalPath(String? path, String name) {
  if (path == null) return null;
  final trimmed = path.trim();
  if (trimmed.isEmpty) {
    throw ArgumentError.value(
      path,
      name,
      'TLS path must not be empty when provided.',
    );
  }
  return trimmed;
}

Future<Uint8List> _readRequiredBytes(
  FileBytesReader reader,
  String resolvedPath,
  String roleLabel,
) async {
  final Uint8List bytes;
  try {
    bytes = await reader(resolvedPath);
  } on FileSystemException catch (e) {
    throw FileSystemException(
      'Failed to read $roleLabel file: ${e.message}',
      resolvedPath,
      e.osError,
    );
  }
  if (bytes.isEmpty) {
    throw FormatException('$roleLabel file "$resolvedPath" is empty.');
  }
  return bytes;
}

String _stripTrailingLineEndings(String value) {
  var end = value.length;
  while (end > 0) {
    final code = value.codeUnitAt(end - 1);
    if (code != 0x0a && code != 0x0d) break;
    end--;
  }
  return value.substring(0, end);
}

String _decodeKeyPassword(Uint8List bytes, String resolvedPath) {
  final String decoded;
  try {
    decoded = utf8.decode(bytes);
  } on FormatException {
    throw FormatException(
      'TLS key password file "$resolvedPath" is not valid UTF-8.',
    );
  }
  final password = _stripTrailingLineEndings(decoded);
  if (password.isEmpty) {
    throw FormatException('TLS key password file "$resolvedPath" is empty.');
  }
  return password;
}

void _applyTlsMaterial(
  String roleLabel,
  String resolvedPath,
  void Function() apply,
) {
  try {
    apply();
  } on TlsException catch (e) {
    throw TlsException(
      'Failed to load $roleLabel from "$resolvedPath": ${e.message}',
      e.osError,
    );
  } on ArgumentError catch (e) {
    throw TlsException(
      'Failed to load $roleLabel from "$resolvedPath": ${e.message}',
    );
  }
}

/// Server-side PEM certificate, private key, and optional key-password file
/// configuration for `HttpServer.bindSecure`.
final class TlsServerConfig {
  /// Path to the PEM-encoded X.509 certificate chain file (supports leading `~/`).
  final String certPath;

  /// Path to the PEM-encoded private key file (supports leading `~/`).
  final String keyPath;

  /// Optional path to a UTF-8 passphrase file for encrypted private keys.
  final String? keyPasswordFilePath;

  /// Creates a validated server TLS configuration.
  TlsServerConfig({
    required String certPath,
    required String keyPath,
    String? keyPasswordFilePath,
  }) : certPath = _requireNonEmptyPath(certPath, 'certPath'),
       keyPath = _requireNonEmptyPath(keyPath, 'keyPath'),
       keyPasswordFilePath = _normalizeOptionalPath(
         keyPasswordFilePath,
         'keyPasswordFilePath',
       );

  /// Asynchronously reads PEM materials and constructs a [SecurityContext]
  /// without calling synchronous file-loading APIs on the event loop.
  Future<SecurityContext> buildSecurityContext({
    FileBytesReader? readFileBytes,
    Map<String, String>? environment,
    String? operatingSystem,
  }) async {
    final reader = readFileBytes ?? _defaultFileBytesReader;
    final resolvedCertPath = expandHomePath(
      certPath,
      environment: environment,
      operatingSystem: operatingSystem,
    );
    final resolvedKeyPath = expandHomePath(
      keyPath,
      environment: environment,
      operatingSystem: operatingSystem,
    );
    final rawPasswordPath = keyPasswordFilePath;
    final resolvedPasswordPath = rawPasswordPath == null
        ? null
        : expandHomePath(
            rawPasswordPath,
            environment: environment,
            operatingSystem: operatingSystem,
          );

    final certBytes = await _readRequiredBytes(
      reader,
      resolvedCertPath,
      'TLS certificate',
    );
    final keyBytes = await _readRequiredBytes(
      reader,
      resolvedKeyPath,
      'TLS private key',
    );
    final String? password;
    if (resolvedPasswordPath == null) {
      password = null;
    } else {
      final passwordBytes = await _readRequiredBytes(
        reader,
        resolvedPasswordPath,
        'TLS key password',
      );
      password = _decodeKeyPassword(passwordBytes, resolvedPasswordPath);
    }

    final context = SecurityContext();
    _applyTlsMaterial(
      'TLS certificate chain',
      resolvedCertPath,
      () => context.useCertificateChainBytes(certBytes),
    );
    _applyTlsMaterial(
      'TLS private key',
      resolvedKeyPath,
      () => context.usePrivateKeyBytes(keyBytes, password: password),
    );
    return context;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TlsServerConfig &&
          other.certPath == certPath &&
          other.keyPath == keyPath &&
          other.keyPasswordFilePath == keyPasswordFilePath;

  @override
  int get hashCode => Object.hash(certPath, keyPath, keyPasswordFilePath);

  @override
  String toString() =>
      'TlsServerConfig(certPath: $certPath, keyPath: $keyPath, '
      'keyPasswordFilePath: $keyPasswordFilePath)';
}

/// Client-side custom PEM Certificate Authority trust configuration for `wss://`
/// and `https://` connections.
final class TlsClientConfig {
  /// Path to the PEM-encoded CA certificate bundle (supports leading `~/`).
  final String caCertPath;

  /// Whether to also trust OS/built-in root certificates alongside [caCertPath].
  final bool includeSystemRoots;

  /// Creates a validated client TLS CA trust configuration.
  TlsClientConfig({required String caCertPath, this.includeSystemRoots = false})
    : caCertPath = _requireNonEmptyPath(caCertPath, 'caCertPath');

  /// Asynchronously reads the CA bundle and constructs a [SecurityContext]
  /// without calling synchronous file-loading APIs on the event loop.
  Future<SecurityContext> buildSecurityContext({
    FileBytesReader? readFileBytes,
    Map<String, String>? environment,
    String? operatingSystem,
  }) async {
    final reader = readFileBytes ?? _defaultFileBytesReader;
    final resolvedCaPath = expandHomePath(
      caCertPath,
      environment: environment,
      operatingSystem: operatingSystem,
    );
    final caBytes = await _readRequiredBytes(
      reader,
      resolvedCaPath,
      'TLS CA certificate',
    );
    final context = SecurityContext(withTrustedRoots: includeSystemRoots);
    _applyTlsMaterial(
      'TLS CA certificate',
      resolvedCaPath,
      () => context.setTrustedCertificatesBytes(caBytes),
    );
    return context;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TlsClientConfig &&
          other.caCertPath == caCertPath &&
          other.includeSystemRoots == includeSystemRoots;

  @override
  int get hashCode => Object.hash(caCertPath, includeSystemRoots);

  @override
  String toString() =>
      'TlsClientConfig(caCertPath: $caCertPath, '
      'includeSystemRoots: $includeSystemRoots)';
}
