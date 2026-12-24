import 'dart:convert';

import '../automation/automation_models.dart';
import '../settings_storage.dart';
import '../workspace/relay_connection_models.dart';
import 'portability_models.dart';

/// Minimum character length for a secret value to be tracked by the exact-value
/// canary (avoids false positives on tiny tokens like `"1"` or `"true"`).
const int minCanarySecretLength = 6;

// matches pem private key headers (rsa, ec, pkcs8, openssh, encrypted)
final RegExp _pemPrivateKeyPattern = RegExp(
  r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----',
);

// matches gcp service account json key payloads
final RegExp _gcpServiceAccountPattern = RegExp(
  r'"type"\s*:\s*"service_account"',
);

// matches common high-entropy provider tokens and jwts
final RegExp _providerTokenPattern = RegExp(
  r'\b(?:ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|'
  r'AKIA[0-9A-Z]{16}|ya29\.[A-Za-z0-9\-_]{20,}|'
  r'xox[baprs]-[A-Za-z0-9\-]{10,}|'
  r'eyJ[A-Za-z0-9\-_]{10,}\.eyJ[A-Za-z0-9\-_]{10,}\.[A-Za-z0-9\-_]{10,})\b',
);

// matches env var keys likely to carry credentials or secrets
final RegExp _secretEnvKeyPattern = RegExp(
  r'(?:TOKEN|SECRET|KEY|PASSWORD|PASSWD|CREDENTIAL|PRIVATE|AUTH_HEADER)',
  caseSensitive: false,
);

/// Returns `true` when an environment variable name is likely to hold secret
/// material rather than non-secret settings such as `HTTPS_PROXY` or
/// `CLOUDSDK_AUTH_IMPERSONATE_SERVICE_ACCOUNT`.
bool isSecretEnvironmentKey(String key) => _secretEnvKeyPattern.hasMatch(key);

/// Collects every excluded non-empty secret string across all `v2` relay
/// profiles, legacy `v1` relay credentials, and [automation] config.
///
/// Always includes `automation.password`, `iap.keyFilePath`, and secret-like
/// `gcloudEnvironment` values. Includes `clientToken` and `casterToken`
/// whenever `options.includeAuthTokens` is `false`.
List<String> collectExcludedSecrets({
  required RelayConnectionsStore relayConnections,
  required RelayCredentials legacyRelayCredentials,
  required AutomationDriverConfig automation,
  required ExportOptions options,
}) {
  final secrets = <String>{};
  void addIfEligible(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length >= minCanarySecretLength) {
      secrets.add(trimmed);
    }
  }

  addIfEligible(automation.password);

  for (final profile in relayConnections.connections) {
    if (!options.includeAuthTokens) {
      addIfEligible(profile.clientToken);
      addIfEligible(profile.casterToken);
    }
    addIfEligible(profile.iap.keyFilePath);
    for (final MapEntry(:key, :value)
        in profile.iap.gcloudEnvironment.entries) {
      if (isSecretEnvironmentKey(key)) {
        addIfEligible(value);
      }
    }
  }

  if (!options.includeAuthTokens) {
    addIfEligible(legacyRelayCredentials.clientToken);
    addIfEligible(legacyRelayCredentials.casterToken);
  }
  addIfEligible(legacyRelayCredentials.iapKeyFilePath);
  for (final MapEntry(:key, :value)
      in legacyRelayCredentials.gcloudEnvironment.entries) {
    if (isSecretEnvironmentKey(key)) {
      addIfEligible(value);
    }
  }

  return List<String>.unmodifiable(secrets);
}

/// Hard export invariant: scans every entry in [textPayloads] for verbatim,
/// base64, base64url, and URL-encoded occurrences of any value in
/// [excludedSecretValues].
///
/// Throws [PortabilitySecurityException] on the first leak detected so zero
/// archive bytes are emitted.
void assertNoLeakedSecrets({
  required Map<String, String> textPayloads,
  required Iterable<String> excludedSecretValues,
}) {
  final needles = _buildEncodedNeedles(excludedSecretValues);
  if (needles.isEmpty) return;

  for (final MapEntry(:key, :value) in textPayloads.entries) {
    if (value.isEmpty) continue;
    for (final needle in needles) {
      if (value.contains(needle)) {
        throw PortabilitySecurityException(
          'Export aborted: excluded secret value detected inside "$key".',
        );
      }
    }
  }
}

/// Secondary heuristic scanner flagging PEM private keys, GCP service account
/// JSON payloads, and common bearer/API token patterns inside exported text
/// payloads (such as custom `.glsl` shaders or `shellArguments`).
List<PortabilityWarning> scanSuspiciousPatterns(
  Map<String, String> textPayloads,
) {
  final warnings = <PortabilityWarning>[];
  for (final MapEntry(:key, :value) in textPayloads.entries) {
    if (_pemPrivateKeyPattern.hasMatch(value)) {
      warnings.add(
        PortabilityWarning(
          code: 'suspicious_private_key',
          message: 'Entry "$key" contains a PEM private key header.',
        ),
      );
    }
    if (_gcpServiceAccountPattern.hasMatch(value)) {
      warnings.add(
        PortabilityWarning(
          code: 'suspicious_service_account',
          message: 'Entry "$key" resembles a GCP service account key JSON.',
        ),
      );
    }
    if (_providerTokenPattern.hasMatch(value)) {
      warnings.add(
        PortabilityWarning(
          code: 'suspicious_token_pattern',
          message: 'Entry "$key" contains a token-like credential pattern.',
        ),
      );
    }
  }
  return List<PortabilityWarning>.unmodifiable(warnings);
}

List<String> _buildEncodedNeedles(Iterable<String> secrets) {
  final needles = <String>{};
  for (final raw in secrets) {
    final trimmed = raw.trim();
    if (trimmed.length < minCanarySecretLength) continue;
    needles.add(trimmed);
    final jsonQuoted = jsonEncode(trimmed);
    final jsonEscaped = jsonQuoted.substring(1, jsonQuoted.length - 1);
    if (jsonEscaped != trimmed) {
      needles.add(jsonEscaped);
    }
    final utf8Bytes = utf8.encode(trimmed);
    needles.add(base64Encode(utf8Bytes));
    final b64Url = base64UrlEncode(utf8Bytes).replaceAll('=', '');
    if (b64Url.length >= minCanarySecretLength) {
      needles.add(b64Url);
    }
    final urlEncoded = Uri.encodeComponent(trimmed);
    if (urlEncoded != trimmed) {
      needles.add(urlEncoded);
    }
  }
  return [...needles];
}
