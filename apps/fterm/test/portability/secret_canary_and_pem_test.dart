import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/automation/automation_models.dart';
import 'package:fterm/src/portability/pem_certificate_guard.dart';
import 'package:fterm/src/portability/portability_models.dart';
import 'package:fterm/src/portability/secret_canary_scanner.dart';
import 'package:fterm/src/settings_storage.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';

void main() {
  group('SecretCanaryScanner', () {
    test('collects excluded secrets across all v2 profiles, legacy v1 credentials, and automation password', () {
      final store = RelayConnectionsStore(
        connections: const <RelayConnectionProfile>[
          RelayConnectionProfile(
            id: RelayConnectionId('p1'),
            name: 'P1',
            serverUrl: 'wss://a.example.com/ws',
            clientToken: 'alpha-client-secret',
            casterToken: 'alpha-caster-secret',
            iap: RelayIapConfig(
              keyFilePath: '/home/a/key1.json',
              gcloudEnvironment: <String, String>{
                'CLOUDSDK_AUTH_ACCESS_TOKEN': 'gcloud-env-secret-1',
              },
            ),
          ),
          RelayConnectionProfile(
            id: RelayConnectionId('p2'),
            name: 'P2',
            serverUrl: 'wss://b.example.com/ws',
            clientToken: 'beta-client-secret',
          ),
        ],
      );

      final collected = collectExcludedSecrets(
        relayConnections: store,
        legacyRelayCredentials: const RelayCredentials(
          clientToken: 'legacy-client-secret',
        ),
        automation: AutomationDriverConfig(password: 'auto-driver-secret'),
        options: ExportOptions(),
      );

      expect(
        collected,
        containsAll(<String>[
          'alpha-client-secret',
          'alpha-caster-secret',
          '/home/a/key1.json',
          'gcloud-env-secret-1',
          'beta-client-secret',
          'legacy-client-secret',
          'auto-driver-secret',
        ]),
      );

      // When includeAuthTokens is true, bearer tokens are allowed,
      // but automation password, iapKeyFilePath, and gcloudEnvironment remain canary-guarded.
      final optedIn = collectExcludedSecrets(
        relayConnections: store,
        legacyRelayCredentials: RelayCredentials.empty,
        automation: AutomationDriverConfig(password: 'auto-driver-secret'),
        options: ExportOptions(
          includeRelayEndpoints: true,
          includeAuthTokens: true,
        ),
      );
      expect(optedIn, isNot(contains('alpha-client-secret')));
      expect(optedIn, contains('auto-driver-secret'));
      expect(optedIn, contains('/home/a/key1.json'));
      expect(optedIn, contains('gcloud-env-secret-1'));
    });

    test('aborts export when excluded secret appears verbatim, JSON-escaped, base64-encoded, or URL-encoded in shader or settings', () {
      const secret = r'C:\Users\alice\tok/super+secret=99';
      final jsonQuoted = jsonEncode(secret);
      final jsonEscaped = jsonQuoted.substring(1, jsonQuoted.length - 1);
      final b64 = base64Encode(utf8.encode(secret));
      final urlEnc = Uri.encodeComponent(secret);

      expect(
        () => assertNoLeakedSecrets(
          textPayloads: const <String, String>{
            'shaders/clean.glsl': 'void mainImage(out vec4 c, in vec2 u) {}',
          },
          excludedSecretValues: const <String>[secret],
        ),
        returnsNormally,
      );

      for (final variant in <String>[secret, jsonEscaped, b64, urlEnc]) {
        expect(
          () => assertNoLeakedSecrets(
            textPayloads: <String, String>{
              'shaders/leaked.glsl': '// debug: $variant\nvoid main() {}',
            },
            excludedSecretValues: const <String>[secret],
          ),
          throwsA(isA<PortabilitySecurityException>()),
          reason: 'Expected canary to catch variant "$variant"',
        );
      }
    });

    test('ignores non-secret gcloudEnvironment values (M5)', () {
      final store = RelayConnectionsStore(
        connections: const <RelayConnectionProfile>[
          RelayConnectionProfile(
            id: RelayConnectionId('p1'),
            name: 'P1',
            serverUrl: 'wss://a.example.com/ws',
            iap: RelayIapConfig(
              serviceAccount: 'relay@proj.iam.gserviceaccount.com',
              gcloudEnvironment: <String, String>{
                'CLOUDSDK_AUTH_IMPERSONATE_SERVICE_ACCOUNT':
                    'relay@proj.iam.gserviceaccount.com',
                'HTTPS_PROXY': 'https://proxy.example.com:8080',
                'CLOUDSDK_AUTH_ACCESS_TOKEN': 'ya29.real-secret-token',
              },
            ),
          ),
        ],
      );
      final collected = collectExcludedSecrets(
        relayConnections: store,
        legacyRelayCredentials: RelayCredentials.empty,
        automation: AutomationDriverConfig(),
        options: ExportOptions(includeRelayEndpoints: true),
      );
      expect(collected, contains('ya29.real-secret-token'));
      expect(collected, isNot(contains('relay@proj.iam.gserviceaccount.com')));
      expect(collected, isNot(contains('https://proxy.example.com:8080')));
    });

    test('scanSuspiciousPatterns flags PEM private keys, GCP service accounts, and API tokens', () {
      final warnings = scanSuspiciousPatterns(const <String, String>{
        'shaders/a.glsl': '-----BEGIN RSA PRIVATE KEY-----\nMIIE...',
        'shaders/b.glsl': '{"type": "service_account", "project_id": "x"}',
        'settings.json': 'ghp_1234567890abcdefghij1234567890abcd',
      });
      final codes = <String>[for (final w in warnings) w.code];
      expect(
        codes,
        containsAll(<String>[
          'suspicious_private_key',
          'suspicious_service_account',
          'suspicious_token_pattern',
        ]),
      );
    });
  });

  group('PemCertificateGuard', () {
    final validBody = base64Encode(utf8.encode('mock-der-cert-payload-123456'));
    final validPem =
        '-----BEGIN CERTIFICATE-----\r\n$validBody\r\n-----END CERTIFICATE-----\r\n';

    test(
      'accepts valid single and multi-certificate PEM chains and normalizes LF',
      () {
        final chain = '$validPem\n# comment\n$validPem';
        final normalized = validatePublicCaPemBytes(
          Uint8List.fromList(utf8.encode(chain)),
        );
        final text = utf8.decode(normalized);
        expect(text, isNot(contains('\r')));
        expect(
          RegExp('-----BEGIN CERTIFICATE-----').allMatches(text).length,
          equals(2),
        );
      },
    );

    test('rejects private keys, mixed cert+key bundles, DER/NUL bytes, and oversized files', () {
      final mixed =
          '$validPem\n-----BEGIN PRIVATE KEY-----\n$validBody\n-----END PRIVATE KEY-----\n';
      expect(
        () => validatePublicCaPemBytes(Uint8List.fromList(utf8.encode(mixed))),
        throwsA(isA<PortabilitySecurityException>()),
      );

      final derWithNul = Uint8List.fromList(<int>[0x30, 0x82, 0x00, 0x01]);
      expect(
        () => validatePublicCaPemBytes(derWithNul),
        throwsA(isA<PortabilitySecurityException>()),
      );

      final oversized = Uint8List(maxPublicCaPemBytes + 1)
        ..fillRange(0, maxPublicCaPemBytes + 1, 0x41);
      expect(
        () => validatePublicCaPemBytes(oversized),
        throwsA(isA<PortabilityFormatException>()),
      );

      expect(
        () => validatePublicCaPemBytes(Uint8List(0)),
        throwsA(isA<PortabilityFormatException>()),
      );

      expect(
        () => validatePublicCaPemBytes(
          Uint8List.fromList(
            utf8.encode(
              '-----BEGIN CERTIFICATE-----\n!!!bad-b64!!!\n-----END CERTIFICATE-----\n',
            ),
          ),
        ),
        throwsA(isA<PortabilityFormatException>()),
      );

      // Invalid UTF-8, missing blocks, nested BEGIN, unmatched END, unterminated, empty block.
      expect(
        () => validatePublicCaPemBytes(Uint8List.fromList(<int>[0xFF, 0xFE])),
        throwsA(isA<PortabilityFormatException>()),
      );
      for (final malformed in <String>[
        'plain text without pem boundaries',
        '-----BEGIN CERTIFICATE-----\n-----BEGIN CERTIFICATE-----\n',
        '-----END CERTIFICATE-----\n',
        '-----BEGIN CERTIFICATE-----\n$validBody\n',
        '-----BEGIN CERTIFICATE-----\n-----END CERTIFICATE-----\n',
      ]) {
        expect(
          () => validatePublicCaPemBytes(
            Uint8List.fromList(utf8.encode(malformed)),
          ),
          throwsA(isA<PortabilityFormatException>()),
          reason: 'Expected malformed PEM to fail: $malformed',
        );
      }
    });
  });
}
