import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'models.dart';

/// Async provider returning a bearer JWT for Cloud Run IAP WebSocket upgrades.
typedef IapTokenProvider = Future<String> Function();

const int _sha256ByteLength = 32;
const String _sha256Prefix = 'sha256:';

/// Matched token metadata attached to an authenticated peer (never holds raw secret).
final class AuthMatch {
  /// Sentinel match returned when a role is configured with [UnrestrictedRolePolicy].
  static const AuthMatch unrestricted = AuthMatch._unrestricted();

  /// Human-readable token label (`'default'`, YAML key, or `'unrestricted'`).
  final String label;

  /// Immutable 32-byte SHA-256 digest of the matched secret, or `null` when [isUnrestricted].
  final Uint8List? digest;

  /// Non-reversible display fingerprint (`'sha256:<8-hex>'` or `'unrestricted'`).
  final String fingerprint;

  /// Whether this peer authenticated under an unrestricted role policy.
  bool get isUnrestricted => digest == null;

  const AuthMatch._unrestricted()
    : label = 'unrestricted',
      digest = null,
      fingerprint = 'unrestricted';

  /// Creates matched token metadata for [label] and its 32-byte SHA-256 [digest].
  AuthMatch({required String label, required Uint8List digest})
    : label = _requireNonEmptyLabel(label),
      digest = _copyValidatedDigest(digest),
      fingerprint = '$_sha256Prefix${_formatHex8(digest)}';

  static String _requireNonEmptyLabel(String label) {
    if (label.trim().isEmpty) {
      throw ArgumentError.value(label, 'label', 'Label must not be empty.');
    }
    return label;
  }

  static Uint8List _copyValidatedDigest(Uint8List digest) {
    if (digest.length != _sha256ByteLength) {
      throw ArgumentError.value(
        digest.length,
        'digest',
        'Expected a $_sha256ByteLength-byte SHA-256 digest.',
      );
    }
    return Uint8List.fromList(digest).asUnmodifiableView();
  }

  static String _formatHex8(Uint8List digest) {
    final buffer = StringBuffer();
    for (var i = 0; i < 4; i++) {
      buffer.write(digest[i].toRadixString(16).padLeft(2, '0'));
    }
    return '$buffer';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! AuthMatch ||
        other.label != label ||
        other.fingerprint != fingerprint) {
      return false;
    }
    final selfDigest = digest;
    final otherDigest = other.digest;
    if (selfDigest == null || otherDigest == null) {
      return selfDigest == null && otherDigest == null;
    }
    return TokenAuthenticator.constantTimeEquals32(selfDigest, otherDigest);
  }

  @override
  int get hashCode {
    final d = digest;
    return Object.hash(
      label,
      fingerprint,
      d == null ? null : Object.hashAll(d),
    );
  }

  @override
  String toString() => 'AuthMatch(label: $label, fingerprint: $fingerprint)';
}

/// Immutable per-role token verification policy.
sealed class TokenRolePolicy {
  /// Base const constructor for sealed token policies.
  const TokenRolePolicy();
}

/// Permits every connection for the role without requiring a bearer secret.
final class UnrestrictedRolePolicy extends TokenRolePolicy {
  /// Creates an unrestricted role policy.
  const UnrestrictedRolePolicy();
}

/// Rejects every connection for the role (fail-closed empty token map).
final class DenyAllRolePolicy extends TokenRolePolicy {
  /// Creates a fail-closed deny-all role policy.
  const DenyAllRolePolicy();
}

/// Permits connections matching any 32-byte SHA-256 digest in [digestsByLabel].
final class AllowDigestsRolePolicy extends TokenRolePolicy {
  /// Unmodifiable map from token label to unmodifiable 32-byte SHA-256 digest.
  final Map<String, Uint8List> digestsByLabel;

  /// Creates a multi-token policy after validating and freezing [digestsByLabel].
  AllowDigestsRolePolicy(Map<String, Uint8List> digestsByLabel)
    : digestsByLabel = _freezeDigests(digestsByLabel);

  static Map<String, Uint8List> _freezeDigests(
    Map<String, Uint8List> digestsByLabel,
  ) {
    final frozen = <String, Uint8List>{};
    for (final MapEntry(:key, :value) in digestsByLabel.entries) {
      if (key.trim().isEmpty) {
        throw ArgumentError.value(
          key,
          'digestsByLabel',
          'Token label must not be empty.',
        );
      }
      if (value.length != _sha256ByteLength) {
        throw ArgumentError.value(
          value.length,
          'digestsByLabel[$key]',
          'Expected a $_sha256ByteLength-byte SHA-256 digest.',
        );
      }
      frozen[key] = Uint8List.fromList(value).asUnmodifiableView();
    }
    return Map<String, Uint8List>.unmodifiable(frozen);
  }
}

/// Constant-time SHA-256 bearer-token verifier for caster and client peers.
final class TokenAuthenticator {
  // Matches a service account email such as `<name>@<project>.iam.gserviceaccount.com`.
  static final RegExp _serviceAccountPattern = RegExp(
    r'^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$',
  );

  // Matches a 64-character hexadecimal SHA-256 digest string.
  static final RegExp _sha256HexPattern = RegExp(r'^[0-9A-Fa-f]{64}$');

  final TokenRolePolicy _casterPolicy;
  final TokenRolePolicy _clientPolicy;

  /// Creates a single-token verifier with optional expected plaintext secrets per role.
  TokenAuthenticator({String? casterToken, String? clientToken})
    : _casterPolicy = _policyFromSingleToken(casterToken),
      _clientPolicy = _policyFromSingleToken(clientToken);

  /// Creates a multi-token verifier from explicit per-role [TokenRolePolicy] values.
  const TokenAuthenticator.fromPolicies({
    required TokenRolePolicy casterPolicy,
    required TokenRolePolicy clientPolicy,
  }) : _casterPolicy = casterPolicy,
       _clientPolicy = clientPolicy;

  /// Returns the active [TokenRolePolicy] for [role].
  TokenRolePolicy policyFor(CastRole role) => switch (role) {
    .caster => _casterPolicy,
    .client => _clientPolicy,
  };

  /// Whether authentication requires a token policy check for [role].
  bool requiresToken(CastRole role) => switch (policyFor(role)) {
    UnrestrictedRolePolicy() => false,
    DenyAllRolePolicy() || AllowDigestsRolePolicy() => true,
  };

  /// Authenticates [candidate] against the [role] policy, returning [AuthMatch]
  /// on success or `null` on failure.
  ///
  /// For [AllowDigestsRolePolicy], hashes [candidate] once with SHA-256 and
  /// scans every configured digest via [constantTimeEquals32] without early exit.
  AuthMatch? authenticate(CastRole role, String candidate) {
    switch (policyFor(role)) {
      case UnrestrictedRolePolicy():
        return AuthMatch.unrestricted;
      case DenyAllRolePolicy():
        return null;
      case AllowDigestsRolePolicy(:final digestsByLabel):
        final actual = sha256.convert(utf8.encode(candidate)).bytes;
        String? matchedLabel;
        Uint8List? matchedDigest;
        for (final MapEntry(:key, :value) in digestsByLabel.entries) {
          if (constantTimeEquals32(value, actual) && matchedLabel == null) {
            matchedLabel = key;
            matchedDigest = value;
          }
        }
        if (matchedLabel == null || matchedDigest == null) return null;
        return AuthMatch(label: matchedLabel, digest: matchedDigest);
    }
  }

  /// Verifies [candidate] against the configured policy for [role] in constant time.
  bool verify(CastRole role, String candidate) =>
      authenticate(role, candidate) != null;

  /// Whether a previously authenticated peer [digest] remains active for [role].
  ///
  /// Returns `true` when [role] uses [UnrestrictedRolePolicy] (keeping proxy-auth
  /// clients alive across reloads), `false` for [DenyAllRolePolicy], and checks
  /// constant-time membership across all digests for [AllowDigestsRolePolicy]
  /// (returning `false` when [digest] is `null`).
  bool isDigestActive(CastRole role, Uint8List? digest) {
    switch (policyFor(role)) {
      case UnrestrictedRolePolicy():
        return true;
      case DenyAllRolePolicy():
        return false;
      case AllowDigestsRolePolicy(:final digestsByLabel):
        if (digest == null || digest.length != _sha256ByteLength) {
          return false;
        }
        var active = false;
        for (final allowed in digestsByLabel.values) {
          if (constantTimeEquals32(allowed, digest)) {
            active = true;
          }
        }
        return active;
    }
  }

  /// Parses either a plaintext token secret or a `sha256:<64-hex>` digest
  /// into its 32-byte SHA-256 digest.
  ///
  /// Throws [FormatException] when [raw] is empty/blank or uses a malformed
  /// `sha256:` prefix.
  static Uint8List parseDigestOrPlaintext(String raw) {
    if (raw.trim().isEmpty) {
      throw const FormatException('Token secret must not be empty.');
    }
    if (!raw.startsWith(_sha256Prefix)) {
      return Uint8List.fromList(sha256.convert(utf8.encode(raw)).bytes);
    }
    final hex = raw.substring(_sha256Prefix.length);
    if (!_sha256HexPattern.hasMatch(hex)) {
      throw const FormatException(
        'Expected sha256:<64-hex> digest with 64 hexadecimal characters.',
      );
    }
    final out = Uint8List(_sha256ByteLength);
    for (var i = 0; i < _sha256ByteLength; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  /// Compares two 32-byte SHA-256 digests without data-dependent branches.
  static bool constantTimeEquals32(List<int> expected, List<int> actual) {
    if (expected.length != _sha256ByteLength ||
        actual.length != _sha256ByteLength) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < _sha256ByteLength; i++) {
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

  static TokenRolePolicy _policyFromSingleToken(String? token) {
    final digest = _digestOrNull(token);
    if (digest == null) return const UnrestrictedRolePolicy();
    return AllowDigestsRolePolicy(<String, Uint8List>{'default': digest});
  }

  static Uint8List? _digestOrNull(String? token) {
    if (token == null || token.isEmpty) return null;
    return Uint8List.fromList(sha256.convert(utf8.encode(token)).bytes);
  }
}
