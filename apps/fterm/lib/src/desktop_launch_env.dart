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

  /// Optional startup executable passed via `-e` or `--command`.
  final String? initialCommand;

  /// Arguments captured after `-e` / `--command` for [initialCommand].
  final List<String> initialCommandArgs;

  /// Caller working directory captured at launch when [initialCommand] is set.
  final String? initialWorkingDirectory;

  /// Whether `--quit-on-exit` was passed alongside `-e` / `--command`.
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
  /// `--token`, `--caster-token`, `--automation-*`, `-e` / `--command`, and
  /// `--quit-on-exit` flags).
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

/// Parses optional `--server` / `--url`, `--token`, `--token-file`,
/// `--caster-token`, `--caster-token-file`, `--iap-service-account`,
/// `--iap-key-file`, `--gcloud-path`, `--tls-ca`, `--scrollback-lines`,
/// `--trace-*`, `--automation-*`, `--quit-on-exit`, and `-e` / `--command` CLI
/// flags from [args], along with `TERMUI_CAST_*` / `FTERM_*` environment
/// fallbacks in [environment].
///
/// `-e` / `--command` consumes all remaining arguments as the executable and
/// its arguments. Unknown platform arguments (such as macOS LaunchServices
/// flags) and any arguments following `--` are ignored. Throws
/// [FormatException] when a recognized option flag is missing or blank where a
/// value is required.
DesktopLaunchOverrides parseDesktopLaunchOverrides({
  List<String> args = const [],
  Map<String, String> environment = const {},
  String Function(String path)? canonicalizePath,
  String? Function()? readCurrentDirectory,
}) {
  final canonicalize = canonicalizePath ?? impl.canonicalizePlatformFilePath;
  final cli = _parseCliArgs(args);
  _validateMutualExclusions(cli);
  final cliTokenFile = _resolveRequiredFileFlag(
    present: cli.hasTokenFile,
    raw: cli.tokenFile,
    flag: '--token-file',
    canonicalize: canonicalize,
  );
  final cliCasterTokenFile = _resolveRequiredFileFlag(
    present: cli.hasCasterTokenFile,
    raw: cli.casterTokenFile,
    flag: '--caster-token-file',
    canonicalize: canonicalize,
  );
  final cliAccount = _resolveRequiredTextFlag(
    present: cli.hasIapServiceAccount,
    raw: cli.iapServiceAccount,
    flag: '--iap-service-account',
  );
  final cliKeyFile = _resolveRequiredFileFlag(
    present: cli.hasIapKeyFile,
    raw: cli.iapKeyFile,
    flag: '--iap-key-file',
    canonicalize: canonicalize,
  );
  final cliGcloudPath = _resolveRequiredFileFlag(
    present: cli.hasGcloudPath,
    raw: cli.gcloudPath,
    flag: '--gcloud-path',
    canonicalize: canonicalize,
  );
  final cliTlsCaPath = _resolveRequiredFileFlag(
    present: cli.hasTlsCa,
    raw: cli.tlsCa,
    flag: '--tls-ca',
    canonicalize: canonicalize,
  );
  final cliTraceOut = _resolveRequiredTextFlag(
    present: cli.hasTraceOut,
    raw: cli.traceOut,
    flag: '--trace-out',
  );
  final traceDuration = _resolveTraceDuration(
    hasCliSeconds: cli.hasTraceSeconds,
    cliSecondsRaw: cli.traceSeconds,
    envSecondsRaw: environment['TERMUI_TRACE_SECONDS'],
  );
  if (cli.traceExit && traceDuration == null) {
    throw const FormatException(
      '--trace-exit requires --trace-seconds or TERMUI_TRACE_SECONDS.',
    );
  }
  final automationPort = _resolveAutomationPort(
    hasCliPort: cli.hasAutomationPort,
    cliPortRaw: cli.automationPort,
  );
  final scrollback = _resolveScrollbackLines(
    hasCliScrollbackLines: cli.hasScrollbackLines,
    cliScrollbackLinesRaw: cli.scrollbackLines,
    environment: environment,
  );
  final cliCommand = _resolveRequiredTextFlag(
    present: cli.commandFlag != null,
    raw: cli.command,
    flag: cli.commandFlag ?? '--command',
  );
  if (cli.quitOnExit && cliCommand == null) {
    throw const FormatException('--quit-on-exit requires -e or --command.');
  }
  final initialWorkingDirectory = cliCommand == null
      ? null
      : _nonEmptyTrimmed(
          (readCurrentDirectory ?? impl.readPlatformCurrentDirectory)(),
        );
  final automationTokenOverride = _nonEmptyTrimmed(
    environment['FTERM_AUTOMATION_TOKEN'],
  );
  final cliServer = _nonEmptyTrimmed(cli.serverUrl);
  final envKeyRaw = _nonEmptyTrimmed(environment['TERMUI_CAST_IAP_KEY_FILE']);
  final envGcloudRaw = _nonEmptyTrimmed(environment['TERMUI_CAST_GCLOUD_PATH']);
  final envTlsCaRaw = _nonEmptyTrimmed(environment['TERMUI_CAST_TLS_CA']);
  return DesktopLaunchOverrides(
    serverUrl:
        cliServer ?? _nonEmptyTrimmed(environment['TERMUI_CAST_SERVER_URL']),
    cliServerUrl: cliServer,
    token:
        _nonEmptyRaw(cli.token) ??
        _nonEmptyRaw(environment['TERMUI_CAST_TOKEN']),
    tokenFile: cliTokenFile,
    casterToken:
        _nonEmptyRaw(cli.casterToken) ??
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
    hasCliToken: cli.hasToken,
    hasCliCasterToken: cli.hasCasterToken,
    hasCliIapServiceAccount: cli.hasIapServiceAccount,
    hasCliIapKeyFile: cli.hasIapKeyFile,
    hasCliTlsCa: cli.hasTlsCa,
    traceOutPath:
        cliTraceOut ?? _nonEmptyTrimmed(environment['TERMUI_TRACE_OUT']),
    traceDuration: traceDuration,
    traceExitOnComplete: cli.traceExit,
    automationDriverEnabled: cli.automationDriver,
    automationAllowPty: cli.automationAllowPty,
    automationPort: automationPort,
    automationTokenOverride: automationTokenOverride,
    scrollbackLines: scrollback.effective,
    cliScrollbackLines: scrollback.cli,
    initialCommand: cliCommand,
    initialCommandArgs: cliCommand == null ? const [] : cli.commandArgs,
    initialWorkingDirectory: initialWorkingDirectory,
    quitOnExit: cli.quitOnExit,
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

void _validateMutualExclusions(_ParsedCliFlags cli) {
  if (cli.hasToken && cli.hasTokenFile) {
    throw const FormatException(
      'Cannot specify both --token and --token-file.',
    );
  }
  if (cli.hasCasterToken && cli.hasCasterTokenFile) {
    throw const FormatException(
      'Cannot specify both --caster-token and --caster-token-file.',
    );
  }
}

String? _resolveRequiredTextFlag({
  required bool present,
  required String? raw,
  required String flag,
}) {
  final normalized = _nonEmptyTrimmed(raw);
  if (present && normalized == null) {
    throw FormatException('Missing non-empty value for $flag.');
  }
  return normalized;
}

String? _resolveRequiredFileFlag({
  required bool present,
  required String? raw,
  required String flag,
  required String Function(String path) canonicalize,
}) {
  final normalized = _resolveRequiredTextFlag(
    present: present,
    raw: raw,
    flag: flag,
  );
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

// Immutable carrier class rather than a 20-field record (which triggers a
// dart2wasm TFA crash in Dart 3.14, dart-lang/sdk#64709).
final class _ParsedCliFlags {
  final String? serverUrl;
  final String? token;
  final String? tokenFile;
  final String? casterToken;
  final String? casterTokenFile;
  final String? iapServiceAccount;
  final String? iapKeyFile;
  final String? gcloudPath;
  final String? tlsCa;
  final String? traceOut;
  final String? traceSeconds;
  final bool hasToken;
  final bool hasTokenFile;
  final bool hasCasterToken;
  final bool hasCasterTokenFile;
  final bool hasIapServiceAccount;
  final bool hasIapKeyFile;
  final bool hasGcloudPath;
  final bool hasTlsCa;
  final bool hasTraceOut;
  final bool hasTraceSeconds;
  final bool traceExit;
  final bool automationDriver;
  final bool automationAllowPty;
  final String? automationPort;
  final bool hasAutomationPort;
  final String? scrollbackLines;
  final bool hasScrollbackLines;
  final String? command;
  final String? commandFlag;
  final List<String> commandArgs;
  final bool quitOnExit;

  const _ParsedCliFlags({
    required this.serverUrl,
    required this.token,
    required this.tokenFile,
    required this.casterToken,
    required this.casterTokenFile,
    required this.iapServiceAccount,
    required this.iapKeyFile,
    required this.gcloudPath,
    required this.tlsCa,
    required this.traceOut,
    required this.traceSeconds,
    required this.hasToken,
    required this.hasTokenFile,
    required this.hasCasterToken,
    required this.hasCasterTokenFile,
    required this.hasIapServiceAccount,
    required this.hasIapKeyFile,
    required this.hasGcloudPath,
    required this.hasTlsCa,
    required this.hasTraceOut,
    required this.hasTraceSeconds,
    required this.traceExit,
    required this.automationDriver,
    required this.automationAllowPty,
    required this.automationPort,
    required this.hasAutomationPort,
    required this.scrollbackLines,
    required this.hasScrollbackLines,
    required this.command,
    required this.commandFlag,
    required this.commandArgs,
    required this.quitOnExit,
  });
}

_ParsedCliFlags _parseCliArgs(List<String> args) {
  String? serverUrl;
  String? token;
  String? tokenFile;
  String? casterToken;
  String? casterTokenFile;
  String? iapServiceAccount;
  String? iapKeyFile;
  String? gcloudPath;
  String? tlsCa;
  String? traceOut;
  String? traceSeconds;
  String? automationPort;
  String? scrollbackLines;
  String? command;
  String? commandFlag;
  var commandArgs = const <String>[];
  var hasToken = false;
  var hasTokenFile = false;
  var hasCasterToken = false;
  var hasCasterTokenFile = false;
  var hasIapServiceAccount = false;
  var hasIapKeyFile = false;
  var hasGcloudPath = false;
  var hasTlsCa = false;
  var hasTraceOut = false;
  var hasTraceSeconds = false;
  var traceExit = false;
  var automationDriver = false;
  var automationAllowPty = false;
  var hasAutomationPort = false;
  var hasScrollbackLines = false;
  var quitOnExit = false;
  for (var i = 0; i < args.length; i++) {
    final current = args[i];
    if (current == '--') break;
    final split = _splitEqualsOption(current);
    final flag = split?.flag ?? current;
    String readValue() =>
        split?.value ?? _requireNextArgValue(args, ++i, current);
    switch (flag) {
      case '--server' || '--url':
        serverUrl = readValue();
      case '--token':
        token = readValue();
        hasToken = true;
      case '--token-file':
        tokenFile = readValue();
        hasTokenFile = true;
      case '--caster-token':
        casterToken = readValue();
        hasCasterToken = true;
      case '--caster-token-file':
        casterTokenFile = readValue();
        hasCasterTokenFile = true;
      case '--iap-service-account':
        iapServiceAccount = readValue();
        hasIapServiceAccount = true;
      case '--iap-key-file':
        iapKeyFile = readValue();
        hasIapKeyFile = true;
      case '--gcloud-path':
        gcloudPath = readValue();
        hasGcloudPath = true;
      case '--tls-ca':
        tlsCa = readValue();
        hasTlsCa = true;
      case '--trace-out':
        traceOut = readValue();
        hasTraceOut = true;
      case '--trace-seconds':
        traceSeconds = readValue();
        hasTraceSeconds = true;
      case '--trace-exit':
        _rejectFlagValue(split, '--trace-exit', current);
        traceExit = true;
      case '--automation-driver':
        _rejectFlagValue(split, '--automation-driver', current);
        automationDriver = true;
      case '--automation-allow-pty':
        _rejectFlagValue(split, '--automation-allow-pty', current);
        automationAllowPty = true;
      case '--automation-port':
        automationPort = readValue();
        hasAutomationPort = true;
      case '--scrollback-lines':
        scrollbackLines = readValue();
        hasScrollbackLines = true;
      case '--quit-on-exit':
        _rejectFlagValue(split, '--quit-on-exit', current);
        quitOnExit = true;
      case '-e' || '--command':
        command = readValue();
        commandFlag = flag;
        final trailing = args.sublist(i + 1);
        commandArgs = trailing.isEmpty
            ? const <String>[]
            : List<String>.unmodifiable(trailing);
        i = args.length;
      case '--automation-token':
        throw const FormatException(
          '--automation-token is not supported on the command line; '
          'use the FTERM_AUTOMATION_TOKEN environment variable instead.',
        );
    }
  }
  return _ParsedCliFlags(
    serverUrl: serverUrl,
    token: token,
    tokenFile: tokenFile,
    casterToken: casterToken,
    casterTokenFile: casterTokenFile,
    iapServiceAccount: iapServiceAccount,
    iapKeyFile: iapKeyFile,
    gcloudPath: gcloudPath,
    tlsCa: tlsCa,
    traceOut: traceOut,
    traceSeconds: traceSeconds,
    hasToken: hasToken,
    hasTokenFile: hasTokenFile,
    hasCasterToken: hasCasterToken,
    hasCasterTokenFile: hasCasterTokenFile,
    hasIapServiceAccount: hasIapServiceAccount,
    hasIapKeyFile: hasIapKeyFile,
    hasGcloudPath: hasGcloudPath,
    hasTlsCa: hasTlsCa,
    hasTraceOut: hasTraceOut,
    hasTraceSeconds: hasTraceSeconds,
    traceExit: traceExit,
    automationDriver: automationDriver,
    automationAllowPty: automationAllowPty,
    automationPort: automationPort,
    hasAutomationPort: hasAutomationPort,
    scrollbackLines: scrollbackLines,
    hasScrollbackLines: hasScrollbackLines,
    command: command,
    commandFlag: commandFlag,
    commandArgs: commandArgs,
    quitOnExit: quitOnExit,
  );
}

void _rejectFlagValue(
  ({String flag, String value})? split,
  String flag,
  String current,
) {
  if (split != null) {
    throw FormatException('Unexpected value for $flag: $current');
  }
}

({String flag, String value})? _splitEqualsOption(String arg) {
  final eq = arg.indexOf('=');
  if (!arg.startsWith('--') || eq <= 2) return null;
  return (flag: arg.substring(0, eq), value: arg.substring(eq + 1));
}

String _requireNextArgValue(List<String> args, int index, String flag) {
  if (index >= args.length) {
    throw FormatException('Missing value for $flag.');
  }
  return args[index];
}

String? _nonEmptyTrimmed(String? value) {
  final trimmed = value?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

String? _nonEmptyRaw(String? value) =>
    (value == null || value.isEmpty) ? null : value;
