import 'dart:async';
import 'dart:io';

import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';

import 'caster_service.dart';
import 'caster_supervisor.dart';
import 'pty_process_adapter.dart';

/// Internal environment marker set by a `--daemon` parent so the detached child
/// runs silently in the background without re-spawning.
///
/// Stripped automatically from spawned shell PTYs by `sanitizeChildEnvironment`
/// via the `TERMUI_CAST_*` prefix rule.
const String daemonChildEnvVar = 'TERMUI_CAST_DAEMONIZED';

/// Async launcher spawning the detached daemon process and returning its PID.
typedef DaemonSpawner =
    Future<int> Function(
      String executable,
      List<String> arguments, {
      required Map<String, String> environment,
    });

/// Resolves the executable and arguments used to re-exec `termui_cast` in
/// detached daemon mode across compiled binaries, `dart run` scripts, and
/// Dart VM snapshots.
({String executable, List<String> arguments}) resolveDaemonCommand(
  List<String> args, {
  String? resolvedExecutable,
  Uri? script,
  List<String>? executableArguments,
  bool? isWindows,
}) {
  final exec = resolvedExecutable ?? Platform.resolvedExecutable;
  final scriptUri = script ?? Platform.script;
  if (scriptUri.scheme != 'file') {
    return (executable: exec, arguments: List<String>.of(args));
  }
  final windows = isWindows ?? Platform.isWindows;
  final scriptPath = scriptUri.toFilePath(windows: windows);
  if (_sameExecutablePath(exec, scriptPath, isWindows: windows)) {
    return (executable: exec, arguments: List<String>.of(args));
  }
  final vmArgs = executableArguments ?? Platform.executableArguments;
  final hasExplicitPackages = vmArgs.any(
    (arg) => arg == '--packages' || arg.startsWith('--packages='),
  );
  if (scriptPath.toLowerCase().endsWith('.dart') && !hasExplicitPackages) {
    return (executable: exec, arguments: <String>['run', scriptPath, ...args]);
  }
  return (
    executable: exec,
    arguments: <String>[...vmArgs, scriptPath, ...args],
  );
}

bool _sameExecutablePath(String a, String b, {required bool isWindows}) {
  final normA = _tryResolvePath(a);
  final normB = _tryResolvePath(b);
  return isWindows
      ? normA.toLowerCase() == normB.toLowerCase()
      : normA == normB;
}

String _tryResolvePath(String path) {
  try {
    return File(path).resolveSymbolicLinksSync();
  } on FileSystemException catch (_) {
    return path;
  }
}

Future<int> _defaultDaemonSpawner(
  String executable,
  List<String> arguments, {
  required Map<String, String> environment,
}) async {
  final process = await Process.start(
    executable,
    arguments,
    environment: environment,
    includeParentEnvironment: false,
    mode: .detached,
  );
  return process.pid;
}

final class _SafeLineSink {
  final StringSink _sink;
  final IOSink? _flushable;
  bool _broken = false;

  factory _SafeLineSink.from(StringSink sink) => sink is IOSink
      ? _SafeLineSink.nonBlocking(sink)
      : _SafeLineSink.wrap(sink);

  _SafeLineSink.wrap(this._sink) : _flushable = null;

  _SafeLineSink.nonBlocking(IOSink sink) : _sink = sink, _flushable = sink {
    unawaited(
      sink.done.catchError((Object _) {
        _broken = true;
      }),
    );
  }

  void writeln(String line) {
    if (_broken) return;
    try {
      _sink.writeln(line);
    } on IOException catch (_) {
      _broken = true;
    }
  }

  Future<void> flushSafely() async {
    final flushable = _flushable;
    if (_broken || flushable == null) return;
    try {
      await flushable.flush().timeout(const Duration(seconds: 2));
    } on Object catch (_) {
      _broken = true;
    }
  }
}

({CasterConfig? config, int? exitCode}) _parseCliConfig(
  List<String> args,
  Map<String, String> env,
  _SafeLineSink stdoutSink,
  _SafeLineSink stderrSink,
) {
  try {
    final config = CasterConfig.fromArgs(args, environment: env);
    if (config == null) {
      stdoutSink.writeln('Usage: termui_cast [options] -- <command> [args...]');
      stdoutSink.writeln(CasterConfig.buildArgParser().usage);
      return (config: null, exitCode: 0);
    }
    return (config: config, exitCode: null);
  } on FormatException catch (e) {
    stderrSink.writeln('termui_cast: ${e.message}');
    stderrSink.writeln(CasterConfig.buildArgParser().usage);
    return (config: null, exitCode: 64);
  }
}

Future<int> _launchDaemon(
  List<String> args,
  Map<String, String> environment,
  _SafeLineSink stderrSink,
  DaemonSpawner? daemonSpawner,
) async {
  final cmd = resolveDaemonCommand(args);
  final childEnv = <String, String>{...environment, daemonChildEnvVar: '1'};
  try {
    await (daemonSpawner ?? _defaultDaemonSpawner)(
      cmd.executable,
      cmd.arguments,
      environment: childEnv,
    );
    return 0;
  } on Object catch (e) {
    stderrSink.writeln('termui_cast: failed to start daemon: $e');
    return 70;
  }
}

Future<void> _prewarmIapSigner(
  IapJwtSigner? signer,
  _SafeLineSink? logSink,
) async {
  if (signer == null) return;
  try {
    await signer.getBearerToken();
  } on Object catch (e) {
    logSink?.writeln('termui_cast: IAP token pre-warm failed: $e');
  }
}

/// Runs the `termui_cast` CLI with [args], returning the child or error exit code.
Future<int> runCasterCli(
  List<String> args, {
  StringSink? out,
  StringSink? err,
  ChannelOpener? channelOpener,
  IapJwtSigner? iapSigner,
  Stream<void>? shutdownSignal,
  Stream<void>? checkInSignal,
  Map<String, String>? environment,
  PtyStarter? ptyStarter,
  DaemonSpawner? daemonSpawner,
}) async {
  final stdoutSink = _SafeLineSink.from(out ?? stdout.nonBlocking);
  final stderrSink = _SafeLineSink.from(err ?? stderr.nonBlocking);
  final resolvedEnvironment = environment ?? Platform.environment;

  try {
    final parsed = _parseCliConfig(
      args,
      resolvedEnvironment,
      stdoutSink,
      stderrSink,
    );
    final config = parsed.config;
    if (config == null) return parsed.exitCode ?? 64;

    if (config.daemon && resolvedEnvironment[daemonChildEnvVar] != '1') {
      return await _launchDaemon(
        args,
        resolvedEnvironment,
        stderrSink,
        daemonSpawner,
      );
    }

    final logSink = config.daemon ? null : stderrSink;
    return await _runCasterSession(
      config: config,
      resolvedEnvironment: resolvedEnvironment,
      logSink: logSink,
      channelOpener: channelOpener,
      iapSigner: iapSigner,
      shutdownSignal: shutdownSignal,
      checkInSignal: checkInSignal,
      ptyStarter: ptyStarter,
    );
  } finally {
    await stdoutSink.flushSafely();
    await stderrSink.flushSafely();
  }
}

Future<int> _runCasterSession({
  required CasterConfig config,
  required Map<String, String> resolvedEnvironment,
  required _SafeLineSink? logSink,
  required ChannelOpener? channelOpener,
  required IapJwtSigner? iapSigner,
  required Stream<void>? shutdownSignal,
  required Stream<void>? checkInSignal,
  required PtyStarter? ptyStarter,
}) async {
  if (logSink != null) {
    for (final warning in config.warnings) {
      logSink.writeln('termui_cast: warning: $warning');
    }
  }

  final resolvedIapSigner = iapSigner ?? config.createIapSigner();
  var interrupted = false;
  CasterSupervisor? supervisor;
  StreamSubscription<void>? signalSub;

  void triggerShutdown() {
    if (interrupted) return;
    interrupted = true;
    final active = supervisor;
    if (active != null) unawaited(active.stop(killPty: true));
  }

  final hupSub = _subscribeHupSignal(
    config: config,
    checkInSignal: checkInSignal,
    logSink: logSink,
    onCheckIn: () => supervisor?.checkIn(),
    onShutdown: triggerShutdown,
    isInterrupted: () => interrupted,
  );
  try {
    await _prewarmIapSigner(resolvedIapSigner, logSink);
    if (interrupted) return -1;

    final activeSupervisor = CasterSupervisor(
      primaryConfig: config,
      ptyStarter: ptyStarter ?? (cfg) => _startCliPty(cfg, logSink),
      environment: resolvedEnvironment,
      channelOpener: channelOpener,
      iapTokenProvider: resolvedIapSigner?.getBearerToken,
      onLog: logSink == null
          ? null
          : (msg) => logSink.writeln('termui_cast: $msg'),
    );
    supervisor = activeSupervisor;
    final stopStream = shutdownSignal ?? watchPosixTerminationSignals();
    signalSub = stopStream.listen((_) => triggerShutdown());
    if (interrupted) unawaited(activeSupervisor.stop(killPty: true));
    final started = await activeSupervisor.start();
    if (!started) return interrupted ? -1 : 70;
    return await activeSupervisor.done;
  } finally {
    await signalSub?.cancel();
    await hupSub.cancel();
  }
}

StreamSubscription<void> _subscribeHupSignal({
  required CasterConfig config,
  required Stream<void>? checkInSignal,
  required _SafeLineSink? logSink,
  required Future<void>? Function() onCheckIn,
  required void Function() onShutdown,
  required bool Function() isInterrupted,
}) {
  if (checkInSignal != null || config.keepAliveOnHup) {
    return (checkInSignal ?? watchPosixHangupSignals()).listen((_) {
      if (isInterrupted()) return;
      final pending = onCheckIn();
      if (pending != null) unawaited(pending);
    });
  }
  return watchPosixHangupSignals().listen((_) {
    logSink?.writeln(
      'termui_cast: received SIGHUP; shutting down cleanly (pass --keep-alive-on-hup to check in instead)',
    );
    onShutdown();
  });
}

Future<PtySession?> _startCliPty(
  CasterConfig config,
  _SafeLineSink? logSink,
) async {
  try {
    await Pty2Session.ensureConPtyReady(
      download: config.downloadConPty,
      onWarning: logSink == null
          ? null
          : (msg) => logSink.writeln('termui_cast: $msg'),
    );
    return Pty2Session.start(
      config.command.first,
      config.command.sublist(1),
      initialCols: config.initialCols,
      initialRows: config.initialRows,
    );
  } on Object catch (e) {
    logSink?.writeln('termui_cast: failed to start PTY command: $e');
    return null;
  }
}
