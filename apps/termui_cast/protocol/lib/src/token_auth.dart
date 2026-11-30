import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'models.dart';

/// Async provider returning a bearer JWT for Cloud Run IAP WebSocket upgrades.
typedef IapTokenProvider = Future<String> Function();

// Matches a POSIX/Windows-safe environment variable identifier.
final RegExp _envVarNamePattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

// Matches an optional shell `export ` prefix at the start of an env line.
final RegExp _exportPrefixPattern = RegExp(r'^export\s+');

/// Whether [name] is a valid environment variable identifier (`[A-Za-z_][A-Za-z0-9_]*`).
bool isValidEnvironmentVariableName(String name) =>
    _envVarNamePattern.hasMatch(name);

/// Parses newline-delimited `KEY=VALUE` environment overrides for `gcloud`.
///
/// Blank lines and `#` comments are ignored. An optional leading `export `
/// prefix is stripped, and matching outer single or double quotes around values
/// are unwrapped without performing shell expansion. Throws [FormatException]
/// on malformed lines, invalid variable names, or NUL bytes.
Map<String, String> parseGcloudEnvironmentText(String raw) {
  final out = <String, String>{};
  for (final rawLine in raw.split('\n')) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final entry = trimmed.replaceFirst(_exportPrefixPattern, '');
    final eq = entry.indexOf('=');
    if (eq <= 0) {
      throw FormatException(
        'Invalid environment entry "$trimmed": expected KEY=VALUE.',
      );
    }
    final key = entry.substring(0, eq).trim();
    if (!isValidEnvironmentVariableName(key)) {
      throw FormatException('Invalid environment variable name "$key".');
    }
    final value = _unquoteEnvValue(entry.substring(eq + 1).trim());
    if (value.contains('\x00')) {
      throw FormatException(
        'Environment variable "$key" must not contain NUL bytes.',
      );
    }
    out[key] = value;
  }
  return Map<String, String>.unmodifiable(out);
}

/// Formats [environment] as newline-delimited `KEY=VALUE` lines that round-trip
/// losslessly through [parseGcloudEnvironmentText].
String formatGcloudEnvironmentText(Map<String, String> environment) {
  if (environment.isEmpty) return '';
  final lines = <String>[
    for (final MapEntry(:key, :value) in environment.entries)
      '$key=${_quoteEnvValueIfNeeded(value)}',
  ];
  return lines.join('\n');
}

String _unquoteEnvValue(String raw) {
  if (raw.length < 2) return raw;
  final first = raw.codeUnitAt(0);
  final last = raw.codeUnitAt(raw.length - 1);
  if ((first == 0x22 && last == 0x22) || (first == 0x27 && last == 0x27)) {
    return raw.substring(1, raw.length - 1);
  }
  return raw;
}

String _quoteEnvValueIfNeeded(String value) {
  if (value.isEmpty) return '';
  final hasOuterSpace = value.trim() != value;
  final hasOuterQuotes =
      value.length >= 2 &&
      ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'")));
  if (!hasOuterSpace && !hasOuterQuotes) return value;
  if (!value.startsWith("'") && !value.endsWith("'")) return "'$value'";
  return '"$value"';
}

/// Constant-time SHA-256 bearer-token verifier for caster and client peers.
final class TokenAuthenticator {
  // Matches a service account email such as `<name>@<project>.iam.gserviceaccount.com`.
  static final RegExp _serviceAccountPattern = RegExp(
    r'^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$',
  );

  final Uint8List? _casterDigest;
  final Uint8List? _clientDigest;

  /// Creates a token verifier with optional expected secrets per role.
  TokenAuthenticator({String? casterToken, String? clientToken})
    : _casterDigest = _digestOrNull(casterToken),
      _clientDigest = _digestOrNull(clientToken);

  /// Whether authentication requires a non-empty token for [role].
  bool requiresToken(CastRole role) => _expectedDigest(role) != null;

  /// Verifies [candidate] against the configured secret for [role] in constant time.
  bool verify(CastRole role, String candidate) {
    final expected = _expectedDigest(role);
    if (expected == null) return true;
    final actual = sha256.convert(utf8.encode(candidate)).bytes;
    return constantTimeEquals32(expected, actual);
  }

  /// Compares two 32-byte SHA-256 digests without data-dependent branches.
  static bool constantTimeEquals32(List<int> expected, List<int> actual) {
    if (expected.length != 32 || actual.length != 32) return false;
    var diff = 0;
    for (var i = 0; i < 32; i++) {
      diff |= expected[i] ^ actual[i];
    }
    return diff == 0;
  }

  /// Whether [email] has valid service-account email syntax.
  static bool isValidServiceAccountEmail(String email) =>
      _serviceAccountPattern.hasMatch(email);

  /// Derives the canonical `https://` IAP JWT audience URL from a `wss://` [wsUri].
  static String iapAudienceForWebSocketUri(Uri wsUri) {
    if (wsUri.scheme != 'wss' || wsUri.host.isEmpty) {
      throw FormatException(
        'IAP JWT audience requires a wss:// URI with a non-empty host, got "$wsUri".',
      );
    }
    final audienceUri = Uri(
      scheme: 'https',
      host: wsUri.host,
      port: wsUri.hasPort ? wsUri.port : null,
      path: wsUri.path.isEmpty ? '/' : wsUri.path,
    );
    return '$audienceUri';
  }

  Uint8List? _expectedDigest(CastRole role) => switch (role) {
    .caster => _casterDigest,
    .client => _clientDigest,
  };

  static Uint8List? _digestOrNull(String? token) {
    if (token == null || token.isEmpty) return null;
    return Uint8List.fromList(sha256.convert(utf8.encode(token)).bytes);
  }
}
