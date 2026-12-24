import 'dart:convert';
import 'dart:typed_data';

import 'portability_models.dart';

/// Maximum permitted public CA PEM bundle size in bytes (`256 KiB`).
const int maxPublicCaPemBytes = 256 * 1024;

// matches any pem encapsulation boundary begin header
final RegExp _pemBeginHeaderPattern = RegExp(r'^-----BEGIN ([A-Z0-9 ]+)-----$');

// matches any pem encapsulation boundary end footer
final RegExp _pemEndFooterPattern = RegExp(r'^-----END ([A-Z0-9 ]+)-----$');

/// Strict allowlist validator for public CA PEM files (`tlsCaPath`).
///
/// Accepts ONLY non-empty UTF-8 PEM files (`<= 256 KiB`, zero NUL bytes)
/// containing one or more `-----BEGIN CERTIFICATE-----` /
/// `-----END CERTIFICATE-----` blocks with valid base64 payloads.
///
/// Rejects DER/PKCS#12 binary files, NUL bytes, trailing/stray PEM blocks,
/// and **any** private-key block (`PRIVATE KEY`, `RSA PRIVATE KEY`,
/// `EC PRIVATE KEY`, `ENCRYPTED PRIVATE KEY`, etc.).
///
/// Returns the canonical normalized LF-terminated UTF-8 PEM bytes containing
/// only the validated `CERTIFICATE` blocks.
Uint8List validatePublicCaPemBytes(Uint8List bytes, {String? label}) {
  final target = label ?? 'CA certificate';
  if (bytes.isEmpty) {
    throw PortabilityFormatException('$target is empty.');
  }
  if (bytes.length > maxPublicCaPemBytes) {
    throw PortabilityFormatException(
      '$target exceeds the $maxPublicCaPemBytes-byte (256 KiB) limit '
      '(${bytes.length} bytes).',
    );
  }
  for (var i = 0; i < bytes.length; i++) {
    if (bytes[i] == 0) {
      throw PortabilitySecurityException(
        '$target contains NUL/binary bytes; only public PEM certificates are allowed.',
      );
    }
  }
  final String text;
  try {
    text = utf8.decode(bytes, allowMalformed: false);
  } on FormatException catch (error) {
    throw PortabilityFormatException(
      '$target is not valid UTF-8 PEM text: ${error.message}',
    );
  }

  final blocks = _extractCertificateBlocks(text, target);
  if (blocks.isEmpty) {
    throw PortabilityFormatException(
      '$target contains no valid -----BEGIN CERTIFICATE----- PEM blocks.',
    );
  }
  final normalized = '${blocks.join('\n')}\n';
  return Uint8List.fromList(utf8.encode(normalized));
}

List<String> _extractCertificateBlocks(String text, String target) {
  final lines = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  final blocks = <String>[];
  var inCert = false;
  final bodyLines = <String>[];

  for (final rawLine in lines) {
    final line = rawLine.trim();
    if (_tryHandleBeginBoundary(line, inCert: inCert, target: target)) {
      inCert = true;
      bodyLines.clear();
      continue;
    }
    if (_tryHandleEndBoundary(line, inCert: inCert, target: target)) {
      blocks.add(_validateAndFormatCertBlock(bodyLines, target));
      inCert = false;
      bodyLines.clear();
      continue;
    }
    if (inCert && line.isNotEmpty) {
      bodyLines.add(line);
    }
  }

  if (inCert) {
    throw PortabilityFormatException(
      '$target contains an unterminated CERTIFICATE PEM block.',
    );
  }
  return blocks;
}

bool _tryHandleBeginBoundary(
  String line, {
  required bool inCert,
  required String target,
}) {
  final beginMatch = _pemBeginHeaderPattern.firstMatch(line);
  if (beginMatch == null) return false;
  final headerType = beginMatch.group(1)!;
  if (inCert) {
    throw PortabilityFormatException(
      '$target contains nested PEM BEGIN boundary.',
    );
  }
  if (headerType != 'CERTIFICATE') {
    throw PortabilitySecurityException(
      '$target contains forbidden PEM block "$headerType"; '
      'only public CERTIFICATE blocks are allowed.',
    );
  }
  return true;
}

bool _tryHandleEndBoundary(
  String line, {
  required bool inCert,
  required String target,
}) {
  final endMatch = _pemEndFooterPattern.firstMatch(line);
  if (endMatch == null) return false;
  final footerType = endMatch.group(1)!;
  if (!inCert || footerType != 'CERTIFICATE') {
    throw PortabilityFormatException(
      '$target contains unmatched PEM END "$footerType" boundary.',
    );
  }
  return true;
}

String _validateAndFormatCertBlock(List<String> bodyLines, String target) {
  final joined = bodyLines.join();
  if (joined.isEmpty) {
    throw PortabilityFormatException(
      '$target contains an empty CERTIFICATE PEM block.',
    );
  }
  try {
    final decoded = base64Decode(joined);
    if (decoded.isEmpty) {
      throw PortabilityFormatException(
        '$target contains an empty decoded certificate.',
      );
    }
  } on FormatException catch (error) {
    throw PortabilityFormatException(
      '$target contains invalid base64 certificate data: ${error.message}',
    );
  }
  return <String>[
    '-----BEGIN CERTIFICATE-----',
    ...bodyLines,
    '-----END CERTIFICATE-----',
  ].join('\n');
}
