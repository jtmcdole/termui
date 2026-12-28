import 'dart:async';
import 'dart:io';

import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';

/// Multi-mode child-process fixture for `iap_token_signer_test.dart` so all
/// subprocess tests reuse one precompiled `.dill` kernel instead of invoking
/// `dart run` from source.
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('Missing mode argument.');
    exit(64);
  }
  switch (args.first) {
    case 'sleeper':
      final lockHandle = File(args.last).openSync(mode: FileMode.write);
      lockHandle.writeStringSync('locked');
      await Future<void>.delayed(const Duration(seconds: 30));
      lockHandle.closeSync();
    case 'writer':
      final token = args[1];
      File(args.last).writeAsStringSync('$token\n');
    case 'writer-check-claim':
      final token = args[1];
      final claim = File(args[args.length - 2]);
      if (!claim.existsSync()) {
        stderr.writeln('missing claim: ${claim.path}');
        exit(2);
      }
      File(args.last).writeAsStringSync('$token\n');
    case 'checker':
      final env = Platform.environment;
      if (env['CLOUDSDK_CONTEXT_AWARE_USE_CLIENT_CERTIFICATE'] != 'true' ||
          env['CLOUDSDK_CONTEXT_AWARE_CERTIFICATE_CONFIG_FILE_PATH'] !=
              '/etc/certificate_config.json') {
        stderr.writeln(
          'ERROR: (gcloud.iam.service-accounts.sign-jwt) '
          'Access was blocked by Context Aware Access.',
        );
        exit(1);
      }
      File(args.last).writeAsStringSync('signed-env-jwt\n');
    case 'probe-spaced':
      final signer = IapJwtSigner(
        serviceAccount: 'viewer@proj.iam.gserviceaccount.com',
        targetAudienceUrl: 'https://relay.run.app/v1/client',
        gcloudExecutable: args[1],
      );
      stdout.write(await signer.getBearerToken());
    case 'probe-env':
      await _runEnvProbe(explicitPath: args[1], sdkBin: args[2]);
    default:
      stderr.writeln('Unknown mode: ${args.first}');
      exit(64);
  }
}

Future<void> _runEnvProbe({
  required String explicitPath,
  required String sdkBin,
}) async {
  final pathSep = Platform.isWindows ? ';' : ':';
  final envMap = <String, String>{
    'CLOUDSDK_CONTEXT_AWARE_USE_CLIENT_CERTIFICATE': 'true',
    'CLOUDSDK_CONTEXT_AWARE_CERTIFICATE_CONFIG_FILE_PATH':
        '/etc/certificate_config.json',
    'PATH': '$sdkBin$pathSep${Platform.environment['PATH'] ?? ''}',
  };
  final withoutEnvSigner = IapJwtSigner(
    serviceAccount: 'viewer@proj.iam.gserviceaccount.com',
    targetAudienceUrl: 'https://relay.run.app/v1/client',
    gcloudExecutable: explicitPath,
  );
  try {
    await withoutEnvSigner.getBearerToken();
    stderr.writeln('Expected failure without gcloudEnvironment');
    exit(1);
  } on ProcessException catch (_) {}
  final explicitSigner = IapJwtSigner(
    serviceAccount: 'viewer@proj.iam.gserviceaccount.com',
    targetAudienceUrl: 'https://relay.run.app/v1/client',
    gcloudExecutable: explicitPath,
    gcloudEnvironment: envMap,
  );
  final t1 = await explicitSigner.getBearerToken();
  final autoSigner = IapJwtSigner(
    serviceAccount: 'viewer@proj.iam.gserviceaccount.com',
    targetAudienceUrl: 'https://relay.run.app/v1/client',
    gcloudEnvironment: envMap,
  );
  final t2 = await autoSigner.getBearerToken();
  stdout.write('$t1|$t2');
}
