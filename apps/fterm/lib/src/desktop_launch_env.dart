import 'package:args/args.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

import 'automation/automation_models.dart';
import 'desktop_launch_env_stub.dart'
    if (dart.library.io) 'desktop_launch_env_io.dart'
    as impl;
import 'launch_config.dart';

/// Pure-Dart factory seam building a platform [IapTokenProvider] at startup.
typedef DesktopIapProviderBuilder = IapTokenProvider? Function({
  required Uri serverUri,
  String? serviceAccount,
  String? keyFilePath,
  String? gcloudPath,
  Map<String, String>? gcloudEnvironment,
});

/// Startup connection overrides resolved from CLI flags or runtime environment
/// variables on native desktop (`dart:io`) platforms.
final class DesktopLaunchOverrides {
  /// Optional `/v1/client` WebSocket URL override (CLI or environment).
  final String? serverUrl;

  /// Optional `/v1/client` WebSocket URL explicitly passed via `--server` or
  /// `--url` on the CLI.
  final String? cliServerUrl;

  /// Optional bearer viewer token override.
  final String? token;

  /// Optional canonicalized `--token-file` path override.
  final String? tokenFile;

  /// Optional bearer caster token override (`--caster-token` /
  /// `TERMUI_CAST_CASTER_TOKEN`).
  final String? casterToken;

  /// Optional canonicalized `--caster-token-file` path override.
  final String? casterTokenFile;

  /// Normalized `--iap-service-account` CLI override, if non-empty.
  final String? cliIapServiceAccount;

  /// Canonicalized `--iap-key-file` CLI override, if non-empty.
  final String? cliIapKeyFile;

  /// Normalized `TERMUI_CAST_IAP_SERVICE_ACCOUNT` environment fallback.
  final String? envIapServiceAccount;

  /// Canonicalized `TERMUI_CAST_IAP_KEY_FILE` environment fallback.
  final String? envIapKeyFile;

  /// Optional canonicalized `gcloud` executable path override (CLI or env).
  final String? gcloudPath;

  /// Optional canonicalized `--gcloud-path` CLI override, if non-empty.
  final String? cliGcloudPath;

  /// Canonicalized `--tls-ca` CLI override, if non-empty.
  final String? cliTlsCaPath;

  /// Canonicalized `TERMUI_CAST_TLS_CA` environment fallback, if non-empty.
  final String? envTlsCaPath;

  /// Whether `--token` was explicitly supplied on the CLI.
  final bool hasCliToken;

  /// Whether `--caster-token` was explicitly supplied on the CLI.
  final bool hasCliCasterToken;

  /// Whether `--iap-service-account` was explicitly supplied on the CLI.
  final bool hasCliIapServiceAccount;

  /// Whether `--iap-key-file` was explicitly supplied on the CLI.
  final bool hasCliIapKeyFile;

  /// Whether `--tls-ca` was explicitly supplied on the CLI.
  final bool hasCliTlsCa;

  /// Optional base path for automatic startup performance trace recording.
  final String? traceOutPath;

  /// Optional positive auto-stop duration for startup performance tracing.
  final Duration? traceDuration;

  /// Whether `fterm` should exit automatically once a timed startup trace ends.
  final bool traceExitOnComplete;

  /// Whether `--automation-driver` was supplied to start the loopback HTTP
  /// automation driver on launch.
  final bool automationDriverEnabled;

  /// Whether `--automation-allow-pty` was supplied to enable PTY-scoped
  /// automation endpoints on launch.
  final bool automationAllowPty;

  /// Optional `--automation-port` loopback TCP port override (`1..65535`).
  final int? automationPort;

  /// Optional ephemeral Bearer token override read from
  /// `FTERM_AUTOMATION_TOKEN` (never accepted as a CLI flag).
  final String? automationTokenOverride;

  /// Optional primary-screen scrollback line limit override (`0..100000`)
  /// resolved from `--scrollback-lines`, `FTERM_SCROLLBACK_LINES`, or
  /// `TERMUI_CAST_SCROLLBACK_LINES`.
  final int? scrollbackLines;

  /// Optional `--scrollback-lines` value explicitly passed on the CLI.
  final int? cliScrollbackLines;

  /// Optional startup executable passed via trailing command arguments
  /// (`-- <executable> [args...]`).
  final String? initialCommand;

  /// Arguments captured after [initialCommand] (`-- <executable> [args...]`).
  final List<String> initialCommandArgs;

  /// Caller working directory captured at launch when [initialCommand] is set.
  final String? initialWorkingDirectory;

  /// Whether `--quit-on-exit` was passed alongside a startup command.
  final bool quitOnExit;

  /// Creates an immutable set of desktop launch overrides.
  const DesktopLaunchOverrides({
    this.serverUrl,
    this.cliServerUrl,
    this.token,
    this.tokenFile,
    this.casterToken,
    this.casterTokenFile,
    this.cliIapServiceAccount,
    this.cliIapKeyFile,
    this.envIapServiceAccount,
    this.envIapKeyFile,
    this.gcloudPath,
    this.cliGcloudPath,
    this.cliTlsCaPath,
    this.envTlsCaPath,
    this.hasCliToken = false,
    this.hasCliCasterToken = false,
    this.hasCliIapServiceAccount = false,
    this.hasCliIapKeyFile = false,
    this.hasCliTlsCa = false,
    this.traceOutPath,
    this.traceDuration,
    this.traceExitOnComplete = false,
    this.automationDriverEnabled = false,
    this.automationAllowPty = false,
    this.automationPort,
    this.automationTokenOverride,
    this.scrollbackLines,
    this.cliScrollbackLines,
    this.initialCommand,
    this.initialCommandArgs = const [],
    this.initialWorkingDirectory,
    this.quitOnExit = false,
  });

  /// Effective custom PEM CA certificate path override (`--tls-ca` over
  /// `TERMUI_CAST_TLS_CA`), if any.
  String? get tlsCaPath => cliTlsCaPath ?? envTlsCaPath;

  /// Whether any HTTP automation driver CLI flag or environment override is set.
  bool get hasAutomationConfig =>
      automationDriverEnabled ||
      automationAllowPty ||
      automationPort != null ||
      automationTokenOverride != null;

  /// Sanitized CLI arguments safe to forward across an auto-update relaunch
  /// (preserving canonicalized file flags and server URL while stripping raw
  /// `--token`, `--caster-token`, `--automation-*`, `--quit-on-exit`, and
  /// trailing `-- <command>` arguments).
  List<String> get relaunchArgs => List<String>.unmodifiable(<String>[
    if (cliServerUrl case final server?) ...['--server', server],
    if (tokenFile case final tf?) ...['--token-file', tf],
    if (casterTokenFile case final ctf?) ...['--caster-token-file', ctf],
    if (cliIapServiceAccount case final sa?) ...['--iap-service-account', sa],
    if (cliIapKeyFile case final kf?) ...['--iap-key-file', kf],
    if (cliGcloudPath case final gp?) ...['--gcloud-path', gp],
    if (cliTlsCaPath case final ca?) ...['--tls-ca', ca],
    if (cliScrollbackLines case final lines?) ...[
      '--scrollback-lines',
      '$lines',
    ],
  ]);
}

/// Builds the `package:args` [ArgParser] for `fterm` desktop CLI options and
/// flags (`allowTrailingOptions: false` so trailing `-- <executable> [args...]`
/// tokens stay untouched in `ArgResults.rest`).
ArgParser buildDesktopLaunchArgParser() =>
    ArgParser(allowTrailingOptions: false)
      ..addOption(
        'server',
        aliases: const ['url'],
        help: 'Relay WebSocket or HTTPS URL (/v1/client).',
      )
      ..addOption(
        'token',
        help: 'Viewer bearer token (prefer --token-file or TERMUI_CAST_TOKEN).',
      )
      ..addOption(
        'token-file',
        help: 'Path to file containing the viewer bearer token.',
      )
      ..addOption(
        'caster-token',
        help:
            'Caster bearer token (prefer --caster-token-file or '
            'TERMUI_CAST_CASTER_TOKEN).',
      )
      ..addOption(
        'caster-token-file',
        help: 'Path to file containing the caster bearer token.',
      )
      ..addOption(
        'iap-service-account',
        help: 'Cloud Run IAP service account email.',
      )
      ..addOption(
        'iap-key-file',
        help: 'Path to Cloud Run IAP service account JSON key file.',
      )
      ..addOption(
        'gcloud-path',
        help: 'Explicit path to the gcloud executable.',
      )
      ..addOption(
        'tls-ca',
        help: 'Path to a custom PEM CA certificate for wss:// relays.',
      )
      ..addOption(
        'trace-out',
        help: 'Base output path for automatic startup performance tracing.',
      )
      ..addOption(
        'trace-seconds',
        help: 'Positive duration in seconds for automatic startup tracing.',
      )
      ..addFlag(
        'trace-exit',
        negatable: false,
        help: 'Exit cleanly after a timed startup trace completes.',
      )
      ..addFlag(
        'automation-driver',
        negatable: false,
        help: 'Start the loopback HTTP automation driver on launch.',
      )
      ..addFlag(
        'automation-allow-pty',
        negatable: false,
        help: 'Enable PTY-scoped endpoints on the automation driver.',
      )
      ..addOption(
        'automation-port',
        help: 'Loopback TCP port (1..65535) for the HTTP automation driver.',
      )
      ..addOption('automation-token', hide: true)
      ..addOption(
        'scrollback-lines',
        help:
            'Primary-screen scrollback line limit '
            '(0..${BufferFrameCodec.maxScrollbackLinesLimit}).',
      )
      ..addFlag(
        'quit-on-exit',
        negatable: false,
        help:
            'Close the startup command tab on exit and quit when no tabs '
            'remain.',
      )
      ..addOption('window-title', hide: true);

/// Parses optional `--server` / `--url`, `--token`, `--token-file`,
/// `--caster-token`, `--caster-token-file`, `--iap-service-account`,
/// `--iap-key-file`, `--gcloud-path`, `--tls-ca`, `--scrollback-lines`,
/// `--trace-*`, `--automation-*`, and `--quit-on-exit` CLI flags plus optional
/// trailing `-- <executable> [args...]` from [args], along with
/// `TERMUI_CAST_*` / `FTERM_*` environment fallbacks in [environment].
///
/// macOS LaunchServices / Cocoa flags (`-psn_*`, `-NS* <value>`, and
/// `-Apple* <value>`) before `--` are stripped before parsing. Throws
/// [FormatException] on unknown flags or missing/invalid option values.
DesktopLaunchOverrides parseDesktopLaunchOverrides({
  List<String> args = const [],
  Map<String, String> environment = const {},
  String Function(String path)? canonicalizePath,
  String? Function()? readCurrentDirectory,
}) {
  final canonicalize = canonicalizePath ?? impl.canonicalizePlatformFilePath;
  final results = _parseDesktopLaunchArgs(args);
  _validateMutualExclusions(results);
  final cliTokenFile = _resolveRequiredFileFlag(
    results,
    option: 'token-file',
    canonicalize: canonicalize,
  );
  final cliCasterTokenFile = _resolveRequiredFileFlag(
    results,
    option: 'caster-token-file',
    canonicalize: canonicalize,
  );
  final cliAccount = _resolveRequiredTextFlag(
    results,
    option: 'iap-service-account',
  );
  final cliKeyFile = _resolveRequiredFileFlag(
    results,
    option: 'iap-key-file',
    canonicalize: canonicalize,
  );
  final cliGcloudPath = _resolveRequiredFileFlag(
    results,
    option: 'gcloud-path',
    canonicalize: canonicalize,
  );
  final cliTlsCaPath = _resolveRequiredFileFlag(
    results,
    option: 'tls-ca',
    canonicalize: canonicalize,
  );
  final cliTraceOut = _resolveRequiredTextFlag(results, option: 'trace-out');
  final traceDuration = _resolveTraceDuration(
    hasCliSeconds: results.wasParsed('trace-seconds'),
    cliSecondsRaw: results.option('trace-seconds'),
    envSecondsRaw: environment['TERMUI_TRACE_SECONDS'],
  );
  final traceExit = results.flag('trace-exit');
  if (traceExit && traceDuration == null) {
    throw const FormatException(
      '--trace-exit requires --trace-seconds or TERMUI_TRACE_SECONDS.',
    );
  }
  final automationPort = _resolveAutomationPort(
    hasCliPort: results.wasParsed('automation-port'),
    cliPortRaw: results.option('automation-port'),
  );
  final scrollback = _resolveScrollbackLines(
    hasCliScrollbackLines: results.wasParsed('scrollback-lines'),
    cliScrollbackLinesRaw: results.option('scrollback-lines'),
    environment: environment,
  );
  final (:command, :commandArgs) = _resolveStartupCommand(results.rest);
  final quitOnExit = results.flag('quit-on-exit');
  if (quitOnExit && command == null) {
    throw const FormatException(
      '--quit-on-exit requires a command (pass `-- <executable> [args...]`).',
    );
  }
  final initialWorkingDirectory = command == null
      ? null
      : _nonEmptyTrimmed(
          (readCurrentDirectory ?? impl.readPlatformCurrentDirectory)(),
        );
  final automationTokenOverride = _nonEmptyTrimmed(
    environment['FTERM_AUTOMATION_TOKEN'],
  );
  final cliServer = _nonEmptyTrimmed(results.option('server'));
  final envKeyRaw = _nonEmptyTrimmed(environment['TERMUI_CAST_IAP_KEY_FILE']);
  final envGcloudRaw = _nonEmptyTrimmed(environment['TERMUI_CAST_GCLOUD_PATH']);
  final envTlsCaRaw = _nonEmptyTrimmed(environment['TERMUI_CAST_TLS_CA']);
  return DesktopLaunchOverrides(
    serverUrl:
        cliServer ?? _nonEmptyTrimmed(environment['TERMUI_CAST_SERVER_URL']),
    cliServerUrl: cliServer,
    token:
        _nonEmptyRaw(results.option('token')) ??
        _nonEmptyRaw(environment['TERMUI_CAST_TOKEN']),
    tokenFile: cliTokenFile,
    casterToken:
        _nonEmptyRaw(results.option('caster-token')) ??
        _nonEmptyRaw(environment['TERMUI_CAST_CASTER_TOKEN']),
    casterTokenFile: cliCasterTokenFile,
    cliIapServiceAccount: cliAccount,
    cliIapKeyFile: cliKeyFile,
    envIapServiceAccount: _nonEmptyTrimmed(
      environment['TERMUI_CAST_IAP_SERVICE_ACCOUNT'],
    ),
    envIapKeyFile: envKeyRaw == null ? null : canonicalize(envKeyRaw),
    gcloudPath:
        cliGcloudPath ??
        (envGcloudRaw == null ? null : canonicalize(envGcloudRaw)),
    cliGcloudPath: cliGcloudPath,
    cliTlsCaPath: cliTlsCaPath,
    envTlsCaPath: envTlsCaRaw == null ? null : canonicalize(envTlsCaRaw),
    hasCliToken: results.wasParsed('token'),
    hasCliCasterToken: results.wasParsed('caster-token'),
    hasCliIapServiceAccount: results.wasParsed('iap-service-account'),
    hasCliIapKeyFile: results.wasParsed('iap-key-file'),
    hasCliTlsCa: results.wasParsed('tls-ca'),
    traceOutPath:
        cliTraceOut ?? _nonEmptyTrimmed(environment['TERMUI_TRACE_OUT']),
    traceDuration: traceDuration,
    traceExitOnComplete: traceExit,
    automationDriverEnabled: results.flag('automation-driver'),
    automationAllowPty: results.flag('automation-allow-pty'),
    automationPort: automationPort,
    automationTokenOverride: automationTokenOverride,
    scrollbackLines: scrollback.effective,
    cliScrollbackLines: scrollback.cli,
    initialCommand: command,
    initialCommandArgs: commandArgs,
    initialWorkingDirectory: initialWorkingDirectory,
    quitOnExit: quitOnExit,
  );
}

({int? effective, int? cli}) _resolveScrollbackLines({
  required bool hasCliScrollbackLines,
  required String? cliScrollbackLinesRaw,
  required Map<String, String> environment,
}) {
  if (hasCliScrollbackLines) {
    final parsed = _parseScrollbackLines(
      cliScrollbackLinesRaw,
      source: '--scrollback-lines',
    );
    return (effective: parsed, cli: parsed);
  }
  final ftermEnv = _nonEmptyTrimmed(environment['FTERM_SCROLLBACK_LINES']);
  if (ftermEnv != null) {
    return (
      effective: _parseScrollbackLines(
        ftermEnv,
        source: 'FTERM_SCROLLBACK_LINES',
      ),
      cli: null,
    );
  }
  final castEnv = _nonEmptyTrimmed(environment['TERMUI_CAST_SCROLLBACK_LINES']);
  if (castEnv != null) {
    return (
      effective: _parseScrollbackLines(
        castEnv,
        source: 'TERMUI_CAST_SCROLLBACK_LINES',
      ),
      cli: null,
    );
  }
  return (effective: null, cli: null);
}

int _parseScrollbackLines(String? raw, {required String source}) {
  final trimmed = _nonEmptyTrimmed(raw);
  final parsed = trimmed == null ? null : int.tryParse(trimmed);
  if (parsed == null ||
      parsed < 0 ||
      parsed > BufferFrameCodec.maxScrollbackLinesLimit) {
    throw FormatException(
      'Invalid scrollback line count for $source (expected '
      '0..${BufferFrameCodec.maxScrollbackLinesLimit}): "$raw".',
    );
  }
  return parsed;
}

int? _resolveAutomationPort({
  required bool hasCliPort,
  required String? cliPortRaw,
}) {
  if (!hasCliPort) return null;
  final trimmed = _nonEmptyTrimmed(cliPortRaw);
  final parsed = trimmed == null ? null : int.tryParse(trimmed);
  if (parsed == null || !AutomationDriverConfig.isValidPort(parsed)) {
    throw FormatException(
      'Invalid port for --automation-port (expected '
      '${AutomationDriverConfig.minPort}..'
      '${AutomationDriverConfig.maxPort}): "$cliPortRaw".',
    );
  }
  return parsed;
}

Duration? _resolveTraceDuration({
  required bool hasCliSeconds,
  required String? cliSecondsRaw,
  required String? envSecondsRaw,
}) {
  if (hasCliSeconds) {
    return _parsePositiveTraceSeconds(cliSecondsRaw, flag: '--trace-seconds');
  }
  final envTrimmed = _nonEmptyTrimmed(envSecondsRaw);
  if (envTrimmed == null) return null;
  return _parsePositiveTraceSeconds(envTrimmed, flag: 'TERMUI_TRACE_SECONDS');
}

Duration _parsePositiveTraceSeconds(String? raw, {required String flag}) {
  final trimmed = _nonEmptyTrimmed(raw);
  final parsed = trimmed == null ? null : int.tryParse(trimmed);
  if (parsed == null || parsed <= 0) {
    throw FormatException('Invalid positive integer for $flag: "$raw".');
  }
  return Duration(seconds: parsed);
}

void _validateMutualExclusions(ArgResults results) {
  if (results.wasParsed('token') && results.wasParsed('token-file')) {
    throw const FormatException(
      'Cannot specify both --token and --token-file.',
    );
  }
  if (results.wasParsed('caster-token') &&
      results.wasParsed('caster-token-file')) {
    throw const FormatException(
      'Cannot specify both --caster-token and --caster-token-file.',
    );
  }
}

String? _resolveRequiredTextFlag(ArgResults results, {required String option}) {
  final normalized = _nonEmptyTrimmed(results.option(option));
  if (results.wasParsed(option) && normalized == null) {
    throw FormatException('Missing non-empty value for --$option.');
  }
  return normalized;
}

String? _resolveRequiredFileFlag(
  ArgResults results, {
  required String option,
  required String Function(String path) canonicalize,
}) {
  final normalized = _resolveRequiredTextFlag(results, option: option);
  return normalized == null ? null : canonicalize(normalized);
}

/// Resolves [CastLaunchConfig] across CLI flags, runtime environment variables
/// (on `dart:io`), `--dart-define` constants, and [baseUri].
CastLaunchConfig resolveCastLaunchConfig({
  required Uri baseUri,
  List<String> args = const [],
  Map<String, String>? environment,
  String initialFragmentToken = '',
  String defineServerUrl = '',
  String defineToken = '',
  String defineCasterToken = '',
  DesktopIapProviderBuilder? iapProviderBuilder,
  String Function(String path)? secretFileReader,
  String Function(String path)? canonicalizePath,
  String? Function()? readCurrentDirectory,
  void Function(String flag)? onCliSecretWarning,
}) {
  final overrides =
      (environment != null ||
          canonicalizePath != null ||
          readCurrentDirectory != null)
      ? parseDesktopLaunchOverrides(
          args: args,
          environment: environment ?? const {},
          canonicalizePath: canonicalizePath,
          readCurrentDirectory: readCurrentDirectory,
        )
      : impl.readPlatformLaunchOverrides(args);
  final warnSecret = onCliSecretWarning ?? impl.warnPlatformCliSecret;
  if (overrides.hasCliToken) warnSecret('--token');
  if (overrides.hasCliCasterToken) warnSecret('--caster-token');
  final readSecretFile = secretFileReader ?? impl.readPlatformSecretFileSync;
  final resolvedToken = overrides.tokenFile != null
      ? readSecretFile(overrides.tokenFile!)
      : (overrides.token ?? defineToken);
  final resolvedCasterToken = overrides.casterTokenFile != null
      ? readSecretFile(overrides.casterTokenFile!)
      : (overrides.casterToken ?? defineCasterToken);
  final baseConfig = CastLaunchConfig.fromEnvironmentAndUri(
    baseUri: baseUri,
    initialFragmentToken: initialFragmentToken,
    envServerUrl: overrides.serverUrl ?? defineServerUrl,
    envToken: resolvedToken,
    envCasterToken: resolvedCasterToken,
  );
  final builder = iapProviderBuilder ?? impl.buildPlatformIapTokenProvider;
  final iapProvider = _resolveIapTokenProvider(
    overrides: overrides,
    serverUri: baseConfig.serverUri,
    builder: builder,
  );
  final iapFactory = _buildScopedIapProviderFactory(
    overrides: overrides,
    startupUri: baseConfig.serverUri,
    startupProvider: iapProvider,
    builder: builder,
  );
  final (selectedIapSa, selectedIapKey) = _selectIapCredentials(
    overrides: overrides,
    serverUri: baseConfig.serverUri,
    requireWssForEnv: false,
  );
  _validateTlsCaOptions(overrides: overrides, serverUri: baseConfig.serverUri);
  final relaunchArgs = overrides.relaunchArgs;
  final hasTraceConfig =
      overrides.traceOutPath != null ||
      overrides.traceDuration != null ||
      overrides.traceExitOnComplete;
  final hasGcloudOverride = overrides.gcloudPath != null;
  final hasTlsCaOverride = overrides.tlsCaPath != null;
  final hasCommandConfig =
      overrides.initialCommand != null || overrides.quitOnExit;
  if (iapProvider == null &&
      iapFactory == null &&
      !hasGcloudOverride &&
      !hasTlsCaOverride &&
      relaunchArgs.isEmpty &&
      !hasTraceConfig &&
      !overrides.hasAutomationConfig &&
      overrides.scrollbackLines == null &&
      !hasCommandConfig) {
    return baseConfig;
  }
  return CastLaunchConfig(
    serverUri: baseConfig.serverUri,
    token: baseConfig.token,
    casterToken: baseConfig.casterToken,
    promptForConnection: baseConfig.promptForConnection,
    iapTokenProvider: iapProvider,
    iapTokenProviderFactory: iapFactory,
    iapServiceAccount: selectedIapSa ?? '',
    iapKeyFilePath: selectedIapKey ?? '',
    gcloudPath: overrides.gcloudPath ?? '',
    tlsCaPath: overrides.tlsCaPath ?? '',
    relaunchArgs: relaunchArgs,
    traceOutPath: overrides.traceOutPath,
    traceDuration: overrides.traceDuration,
    traceExitOnComplete: overrides.traceExitOnComplete,
    automationDriverEnabled: overrides.automationDriverEnabled,
    automationAllowPty: overrides.automationAllowPty,
    automationPort: overrides.automationPort,
    automationTokenOverride: overrides.automationTokenOverride,
    scrollbackLines: overrides.scrollbackLines,
    initialCommand: overrides.initialCommand,
    initialCommandArgs: overrides.initialCommandArgs,
    initialWorkingDirectory: overrides.initialWorkingDirectory,
    quitOnExit: overrides.quitOnExit,
  );
}

IapTokenProvider? Function(Uri targetUri)? _buildScopedIapProviderFactory({
  required DesktopLaunchOverrides overrides,
  required Uri startupUri,
  required IapTokenProvider? startupProvider,
  required DesktopIapProviderBuilder builder,
}) {
  final (serviceAccount, keyFilePath) = _selectIapCredentials(
    overrides: overrides,
    serverUri: startupUri,
    requireWssForEnv: false,
  );
  if (serviceAccount == null && keyFilePath == null) return null;
  _validateIapCredentialFormat(
    serviceAccount: serviceAccount,
    keyFilePath: keyFilePath,
  );
  final cache = <String, IapTokenProvider?>{};
  if (startupProvider != null && startupUri.scheme == 'wss') {
    cache[TokenAuthenticator.iapAudienceForWebSocketUri(startupUri)] =
        startupProvider;
  }
  return (Uri targetUri) {
    if (targetUri.scheme != 'wss') return null;
    final audience = TokenAuthenticator.iapAudienceForWebSocketUri(targetUri);
    return cache.putIfAbsent(
      audience,
      () => builder(
        serverUri: targetUri,
        serviceAccount: serviceAccount,
        keyFilePath: keyFilePath,
        gcloudPath: overrides.gcloudPath,
      ),
    );
  };
}

(String?, String?) _selectIapCredentials({
  required DesktopLaunchOverrides overrides,
  required Uri serverUri,
  bool requireWssForEnv = true,
}) {
  final fromCli =
      overrides.hasCliIapServiceAccount || overrides.hasCliIapKeyFile;
  final useEnv = !fromCli && (!requireWssForEnv || serverUri.scheme == 'wss');
  final serviceAccount = fromCli
      ? overrides.cliIapServiceAccount
      : (useEnv ? overrides.envIapServiceAccount : null);
  final keyFilePath = fromCli
      ? overrides.cliIapKeyFile
      : (useEnv ? overrides.envIapKeyFile : null);
  return (serviceAccount, keyFilePath);
}

/// Builds a platform [IapTokenProvider] for [serverUri] on `dart:io` desktops,
/// returning `null` on Web or when neither [serviceAccount] nor [keyFilePath] is set.
IapTokenProvider? buildDesktopIapTokenProvider({
  required Uri serverUri,
  String? serviceAccount,
  String? keyFilePath,
  String? gcloudPath,
  Map<String, String>? gcloudEnvironment,
}) => impl.buildPlatformIapTokenProvider(
  serverUri: serverUri,
  serviceAccount: serviceAccount,
  keyFilePath: keyFilePath,
  gcloudPath: gcloudPath,
  gcloudEnvironment: gcloudEnvironment,
);

/// Probes `PATH` and standard SDK install locations for `gcloud` on desktop,
/// returning `null` when unavailable or on Web.
String? probeDesktopGcloudExecutable() => impl.probePlatformGcloudExecutable();

/// Reports a fatal startup configuration [message] on `dart:io` desktops.
void reportDesktopStartupError(String message) =>
    impl.reportPlatformStartupError(message);

/// Logs a non-fatal transport connection [error] on `dart:io` desktops.
void logDesktopConnectError(Object error) =>
    impl.logPlatformConnectError(error);

/// Launches a detached replacement `fterm` desktop process with sanitized
/// [args], returning `false` on Web or when launch fails.
Future<bool> relaunchDesktopApp({List<String> args = const []}) =>
    impl.relaunchPlatformDesktopApp(args: args);

/// Opens [directoryPath] in the OS file manager on desktop, returning `false`
/// on Web or under `FLUTTER_TEST`.
Future<bool> openDesktopDirectory(String directoryPath) =>
    impl.openPlatformDirectory(directoryPath);

/// Whether the process is executing under `flutter test` (`FLUTTER_TEST` set).
bool get isFlutterTestEnvironment => impl.isPlatformFlutterTest;

IapTokenProvider? _resolveIapTokenProvider({
  required DesktopLaunchOverrides overrides,
  required Uri serverUri,
  required DesktopIapProviderBuilder builder,
}) {
  final (serviceAccount, keyFilePath) = _selectIapCredentials(
    overrides: overrides,
    serverUri: serverUri,
  );
  if (serviceAccount == null && keyFilePath == null) return null;

  _validateIapOptions(
    serverUri: serverUri,
    serviceAccount: serviceAccount,
    keyFilePath: keyFilePath,
  );
  return builder(
    serverUri: serverUri,
    serviceAccount: serviceAccount,
    keyFilePath: keyFilePath,
    gcloudPath: overrides.gcloudPath,
  );
}

void _validateIapCredentialFormat({
  required String? serviceAccount,
  required String? keyFilePath,
}) {
  if (serviceAccount != null && keyFilePath != null) {
    throw const FormatException(
      'Cannot specify both --iap-service-account and --iap-key-file.',
    );
  }
  if (serviceAccount != null &&
      !TokenAuthenticator.isValidServiceAccountEmail(serviceAccount)) {
    throw FormatException(
      'Invalid --iap-service-account email: "$serviceAccount".',
    );
  }
}

void _validateTlsCaOptions({
  required DesktopLaunchOverrides overrides,
  required Uri serverUri,
}) {
  if (overrides.hasCliTlsCa && serverUri.scheme != 'wss') {
    throw const FormatException('--tls-ca requires a wss:// server URI.');
  }
}

void _validateIapOptions({
  required Uri serverUri,
  required String? serviceAccount,
  required String? keyFilePath,
}) {
  _validateIapCredentialFormat(
    serviceAccount: serviceAccount,
    keyFilePath: keyFilePath,
  );
  if (serviceAccount != null && serverUri.scheme != 'wss') {
    throw const FormatException(
      '--iap-service-account requires a wss:// server URI.',
    );
  }
  if (keyFilePath != null && serverUri.scheme != 'wss') {
    throw const FormatException('--iap-key-file requires a wss:// server URI.');
  }
}

const FormatException _automationTokenCliError = FormatException(
  '--automation-token is not supported on the command line; '
  'use the FTERM_AUTOMATION_TOKEN environment variable instead.',
);

ArgResults _parseDesktopLaunchArgs(List<String> args) {
  final parser = buildDesktopLaunchArgParser();
  final ArgResults results;
  try {
    results = parser.parse(_stripMacOsLaunchArgs(args));
  } on ArgParserException catch (e) {
    if (e.argumentName == '--automation-token') {
      throw _automationTokenCliError;
    }
    rethrow;
  }
  if (results.wasParsed('automation-token')) {
    throw _automationTokenCliError;
  }
  return results;
}

({String? command, List<String> commandArgs}) _resolveStartupCommand(
  List<String> rest,
) {
  if (rest.isEmpty) {
    return (command: null, commandArgs: const <String>[]);
  }
  final executable = _nonEmptyTrimmed(rest.first);
  if (executable == null) {
    throw const FormatException('Missing non-empty command executable.');
  }
  final commandArgs = rest.length > 1
      ? List<String>.unmodifiable(rest.sublist(1))
      : const <String>[];
  return (command: executable, commandArgs: commandArgs);
}

List<String> _stripMacOsLaunchArgs(List<String> args) {
  final filtered = <String>[];
  for (var i = 0; i < args.length; i++) {
    final current = args[i];
    if (current == '--') {
      filtered.addAll(args.sublist(i));
      break;
    }
    if (current.startsWith('-psn_')) continue;
    if (_isMacOsKeyValueFlag(current)) {
      if (i + 1 < args.length && !args[i + 1].startsWith('-')) {
        i++;
      }
      continue;
    }
    filtered.add(current);
  }
  return filtered;
}

bool _isMacOsKeyValueFlag(String arg) =>
    arg.startsWith('-NS') || arg.startsWith('-Apple');

String? _nonEmptyTrimmed(String? value) {
  final trimmed = value?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

String? _nonEmptyRaw(String? value) =>
    (value == null || value.isEmpty) ? null : value;
