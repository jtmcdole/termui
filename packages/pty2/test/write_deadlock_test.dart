@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:pty2/pty2.dart';
import 'package:pty2/src/pty_core.dart';
import 'package:test/test.dart';

final class _FakePtyCore implements PtyCore {
  _FakePtyCore(this._worker, this._writer);

  final PtyCoreWorker _worker;
  final PtyCoreWriter _writer;
  bool _writerTaken = false;

  @override
  PtyCoreWorker get worker => _worker;

  @override
  PtyCoreWriter takeWriter() {
    if (_writerTaken) {
      throw StateError('PTY writer ownership has already been transferred.');
    }
    _writerTaken = true;
    return _writer;
  }

  @override
  Uint8List? read() => null;

  @override
  int? exitCodeNonBlocking() => 0;

  @override
  int exitCodeBlocking() => 0;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;

  @override
  void resize(
    int width,
    int height, {
    int pixelWidth = 0,
    int pixelHeight = 0,
  }) {}

  @override
  void write(List<int> data) {}

  @override
  void onReaderClosed() {}
}

final class _FakeWorker implements PtyCoreWorker {
  const _FakeWorker({this.stopFlagAddress = 0});

  final int stopFlagAddress;

  void _waitUntilStopped() {
    if (stopFlagAddress == 0) return;
    final ptr = Pointer<Int32>.fromAddress(stopFlagAddress);
    while (ptr.value == 0) {
      sleep(const Duration(milliseconds: 1));
    }
  }

  @override
  Uint8List? read() {
    _waitUntilStopped();
    return null;
  }

  @override
  int exitCodeBlocking() {
    _waitUntilStopped();
    return 0;
  }

  @override
  void free() {}
}

final class _UnsendableWriter implements PtyCoreWriter {
  _UnsendableWriter(this._unsendablePort, this._onFreed);

  // Holding a ReceivePort causes Isolate.spawn to fail with an ArgumentError.
  final ReceivePort _unsendablePort;
  final void Function() _onFreed;

  @override
  PtyWriteStatus write(Uint8List data) => PtyWriteStatus.closed;

  @override
  void free() {
    _unsendablePort.close();
    _onFreed();
  }
}

final class _FakeWriter implements PtyCoreWriter {
  _FakeWriter(this.eventsPort, {this.failAfterWrites = -1});

  final SendPort eventsPort;
  final int failAfterWrites;
  int _writeCount = 0;

  @override
  PtyWriteStatus write(Uint8List data) {
    _writeCount++;
    eventsPort.send('write:${utf8.decode(data)}');
    if (failAfterWrites >= 0 && _writeCount >= failAfterWrites) {
      return PtyWriteStatus.closed;
    }
    return PtyWriteStatus.written;
  }

  @override
  void free() {
    eventsPort.send('free');
  }
}

void _safeDeleteDir(Directory dir) {
  try {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  } on FileSystemException {
    // Ignore transient Windows file lock during teardown.
  }
}

enum _DriverTimeoutKind { none, startup, execution }

typedef _DriverResult = ({
  int exitCode,
  String stdout,
  String stderr,
  _DriverTimeoutKind timeoutKind,
});

final _driverReadyPattern = RegExp(r'^DRIVER_READY\r?\n', multiLine: true);

Future<String> _resolvePackageRoot() async {
  final libUri = await Isolate.resolvePackageUri(
    Uri.parse('package:pty2/pty2.dart'),
  );
  if (libUri == null) {
    throw StateError('Unable to resolve package:pty2/pty2.dart');
  }
  return p.dirname(p.dirname(libUri.toFilePath()));
}

Future<String> _compileKernel(
  String sourcePath,
  Directory outDir,
  String outputName,
) async {
  final outputPath = p.join(outDir.path, outputName);
  final result = await Process.run(Platform.resolvedExecutable, [
    'compile',
    'kernel',
    '--no-link-platform',
    '-o',
    outputPath,
    sourcePath,
  ]);
  if (result.exitCode != 0) {
    throw StateError(
      'Failed to compile kernel for $sourcePath (exit ${result.exitCode}):\n'
      'stdout: ${result.stdout}\nstderr: ${result.stderr}',
    );
  }
  return outputPath;
}

Future<int> _killAndReap(Process proc, Future<int> exitFuture) async {
  proc.kill(ProcessSignal.sigkill);
  await exitFuture.timeout(const Duration(seconds: 2), onTimeout: () => -1);
  return -1;
}

Future<_DriverResult> _runProcessWithReadyWatchdog(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Duration startupTimeout = const Duration(seconds: 30),
  Duration executionTimeout = const Duration(seconds: 10),
}) async {
  final proc = await Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
  );

  final outBuf = StringBuffer();
  final errBuf = StringBuffer();
  final driverReady = Completer<bool>();
  final outDone = Completer<void>();
  final errDone = Completer<void>();

  final outSub = proc.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .listen((chunk) {
        outBuf.write(chunk);
        if (!driverReady.isCompleted &&
            _driverReadyPattern.hasMatch(outBuf.toString())) {
          driverReady.complete(true);
        }
      }, onDone: outDone.complete);
  final errSub = proc.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .listen(errBuf.write, onDone: errDone.complete);

  final exitFuture = proc.exitCode;
  unawaited(
    exitFuture.then((_) {
      if (!driverReady.isCompleted) driverReady.complete(false);
    }),
  );

  try {
    var timeoutKind = _DriverTimeoutKind.none;
    await driverReady.future.timeout(
      startupTimeout,
      onTimeout: () {
        timeoutKind = _DriverTimeoutKind.startup;
        return false;
      },
    );

    final exitCode = switch (timeoutKind) {
      _DriverTimeoutKind.startup => await _killAndReap(proc, exitFuture),
      _ => await exitFuture.timeout(
        executionTimeout,
        onTimeout: () async {
          timeoutKind = _DriverTimeoutKind.execution;
          return _killAndReap(proc, exitFuture);
        },
      ),
    };

    if (timeoutKind == _DriverTimeoutKind.none) {
      await Future.wait([
        outDone.future.timeout(const Duration(seconds: 2), onTimeout: () {}),
        errDone.future.timeout(const Duration(seconds: 2), onTimeout: () {}),
      ]);
    }
    return (
      exitCode: exitCode,
      stdout: outBuf.toString(),
      stderr: errBuf.toString(),
      timeoutKind: timeoutKind,
    );
  } finally {
    await outSub.cancel();
    await errSub.cancel();
  }
}

Future<_DriverResult> _runDriverFixture({
  required String packageRoot,
  required String driverPath,
  required String mode,
  required String childPath,
  Duration startupTimeout = const Duration(seconds: 30),
  Duration executionTimeout = const Duration(seconds: 10),
}) async {
  final pkgConfig = (await Isolate.packageConfig)?.toFilePath();
  // Invoke the Dart VM directly with `--packages` rather than `dart run` so
  // the driver reuses `dart test`'s live `.dart_tool/native_assets.yaml`
  // instead of re-running build hooks and deleting shared native asset temp
  // directories out from under concurrent tests.
  return _runProcessWithReadyWatchdog(
    Platform.resolvedExecutable,
    [
      if (pkgConfig != null) '--packages=$pkgConfig',
      driverPath,
      mode,
      childPath,
    ],
    workingDirectory: packageRoot,
    startupTimeout: startupTimeout,
    executionTimeout: executionTimeout,
  );
}

void _expectDriverSucceeded(
  _DriverResult result, {
  required String deadlockMessage,
}) {
  expect(
    result.timeoutKind,
    isNot(_DriverTimeoutKind.startup),
    reason:
        'Driver timed out during startup before printing DRIVER_READY '
        '(cold dart run / build-hook overhead, not a deadlock).\n'
        'stdout: ${result.stdout}\nstderr: ${result.stderr}',
  );
  expect(
    result.timeoutKind,
    equals(_DriverTimeoutKind.none),
    reason:
        '$deadlockMessage\nstdout: ${result.stdout}\nstderr: ${result.stderr}',
  );
  expect(
    result.exitCode,
    equals(0),
    reason: 'stdout: ${result.stdout}\nstderr: ${result.stderr}',
  );
  expect(result.stdout, contains('DRIVER_READY'));
}

Future<void> _testBidirectionalBurst(
  String packageRoot,
  String driverPath,
  String burstChildDill,
) async {
  final result = await _runDriverFixture(
    packageRoot: packageRoot,
    driverPath: driverPath,
    mode: 'burst',
    childPath: burstChildDill,
  );
  _expectDriverSucceeded(
    result,
    deadlockMessage:
        'Driver deadlocked during bidirectional burst after DRIVER_READY!',
  );
  expect(result.stdout, contains('EXIT:0'));

  final match = RegExp(r'MATCH:(\d+)').firstMatch(result.stdout);
  expect(match, isNotNull, reason: 'stdout: ${result.stdout}');
  final receivedBytes = int.parse(match!.group(1)!);
  expect(receivedBytes, greaterThanOrEqualTo(128 * 1024));

  final writeMsMatch = RegExp(r'WRITE_MS:(\d+)').firstMatch(result.stdout);
  expect(writeMsMatch, isNotNull, reason: 'stdout: ${result.stdout}');
  final writeMs = int.parse(writeMsMatch!.group(1)!);
  expect(
    writeMs,
    lessThan(500),
    reason: 'pty.write() blocked main isolate for ${writeMs}ms',
  );
}

Future<void> _testKillBackpressured(
  String packageRoot,
  String driverPath,
  String sleepChildDill,
) async {
  final result = await _runDriverFixture(
    packageRoot: packageRoot,
    driverPath: driverPath,
    mode: 'kill',
    childPath: sleepChildDill,
  );
  _expectDriverSucceeded(
    result,
    deadlockMessage:
        'Driver hung during kill() with backpressured writer after DRIVER_READY!',
  );
  expect(result.stdout, contains('CLEAN_EXIT'));
}

Future<void> _testSequentialWriteOrdering(String orderChildDill) async {
  final pty = PseudoTerminal.start(
    Platform.resolvedExecutable,
    [orderChildDill],
    ackProcessed: true,
    raw: true,
  );
  addTearDown(() => pty.kill(ProcessSignal.sigkill));

  final ready = Completer<void>();
  final output = StringBuffer();
  final done = Completer<void>();
  final sub = pty.out.listen(
    (chunk) {
      output.write(chunk);
      if (output.toString().contains('READY') && !ready.isCompleted) {
        ready.complete();
      }
      Timer.run(pty.ackProcessed);
    },
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
  );
  addTearDown(sub.cancel);

  await ready.future.timeout(const Duration(seconds: 10));
  for (var i = 0; i < 200; i++) {
    pty.write('T$i ');
  }
  pty.write('FIN\n');

  await done.future.timeout(const Duration(seconds: 10));
  await pty.exitCode.timeout(const Duration(seconds: 5));
  expect(output.toString(), contains('ORDERED:true:200'));
}

void main() {
  late final String packageRoot;
  late final String driverPath;
  late final String burstChildDill;
  late final String sleepChildDill;
  late final String orderChildDill;
  late final String watchdogProbeDill;
  Directory? compiledDir;

  setUpAll(() async {
    packageRoot = await _resolvePackageRoot();
    final fixturesDir = p.join(packageRoot, 'test', 'fixtures');
    driverPath = p.join(fixturesDir, 'write_deadlock_driver.dart');

    final outDir = Directory.systemTemp.createTempSync('pty2_write_dl_');
    compiledDir = outDir;

    final compiled = await Future.wait([
      _compileKernel(
        p.join(fixturesDir, 'burst_child.dart'),
        outDir,
        'burst_child.dill',
      ),
      _compileKernel(
        p.join(fixturesDir, 'sleep_child.dart'),
        outDir,
        'sleep_child.dill',
      ),
      _compileKernel(
        p.join(fixturesDir, 'order_child.dart'),
        outDir,
        'order_child.dill',
      ),
      _compileKernel(
        p.join(fixturesDir, 'watchdog_probe.dart'),
        outDir,
        'watchdog_probe.dill',
      ),
    ]);
    burstChildDill = compiled[0];
    sleepChildDill = compiled[1];
    orderChildDill = compiled[2];
    watchdogProbeDill = compiled[3];
  });

  tearDownAll(() {
    final dir = compiledDir;
    if (dir != null) _safeDeleteDir(dir);
  });

  test(
    'ackProcessed bidirectional burst does not deadlock when writing inside onData',
    () => _testBidirectionalBurst(packageRoot, driverPath, burstChildDill),
  );

  test(
    'kill() unblocks cleanly when writer is backpressured on a full input pipe',
    () => _testKillBackpressured(packageRoot, driverPath, sleepChildDill),
  );

  test(
    'sequential writes preserve exact byte ordering off-thread',
    () => _testSequentialWriteOrdering(orderChildDill),
  );

  group('driver ready watchdog separation', () {
    test(
      'does not charge pre-DRIVER_READY startup delay against execution timeout',
      () async {
        final result = await _runProcessWithReadyWatchdog(
          Platform.resolvedExecutable,
          [watchdogProbeDill, '3000', '0'],
          startupTimeout: const Duration(seconds: 15),
          executionTimeout: const Duration(milliseconds: 2500),
        );

        expect(
          result.timeoutKind,
          equals(_DriverTimeoutKind.none),
          reason: 'stdout: ${result.stdout}\nstderr: ${result.stderr}',
        );
        expect(result.exitCode, equals(0));
        expect(result.stdout, contains('DRIVER_READY'));
        expect(result.stdout, contains('PROBE_DONE'));
      },
    );

    test(
      'reports startup timeout distinctly when process hangs before DRIVER_READY',
      () async {
        final result = await _runProcessWithReadyWatchdog(
          Platform.resolvedExecutable,
          [watchdogProbeDill, '10000', '0'],
          startupTimeout: const Duration(milliseconds: 300),
          executionTimeout: const Duration(seconds: 5),
        );

        expect(result.timeoutKind, equals(_DriverTimeoutKind.startup));
        expect(result.exitCode, equals(-1));
      },
    );

    test(
      'reports execution timeout distinctly when process hangs after DRIVER_READY',
      () async {
        final result = await _runProcessWithReadyWatchdog(
          Platform.resolvedExecutable,
          [watchdogProbeDill, '0', '10000'],
          startupTimeout: const Duration(seconds: 15),
          executionTimeout: const Duration(milliseconds: 300),
        );

        expect(result.timeoutKind, equals(_DriverTimeoutKind.execution));
        expect(result.exitCode, equals(-1));
        expect(result.stdout, contains('DRIVER_READY'));
      },
    );
  });

  group('BlockingPseudoTerminal writer isolate lifecycle', () {
    test(
      'buffers pre-ready writes, skips empty writes, preserves UTF-8, and shuts down on writer failure',
      () async {
        final eventsPort = ReceivePort();
        addTearDown(eventsPort.close);

        final events = <String>[];
        final freed = Completer<void>();
        final sub = eventsPort.listen((msg) {
          final event = msg as String;
          events.add(event);
          if (event == 'free' && !freed.isCompleted) {
            freed.complete();
          }
        });
        addTearDown(sub.cancel);

        final stopFlag = calloc<Int32>();
        final pty = BlockingPseudoTerminal(
          _FakePtyCore(
            _FakeWorker(stopFlagAddress: stopFlag.address),
            _FakeWriter(eventsPort.sendPort, failAfterWrites: 2),
          ),
          false,
        )..init();
        final outDone = pty.out.drain<void>();
        addTearDown(() async {
          stopFlag.value = 1;
          await pty.exitCode.timeout(
            const Duration(seconds: 5),
            onTimeout: () => -1,
          );
          await outDone.timeout(const Duration(seconds: 5), onTimeout: () {});
          calloc.free(stopFlag);
        });

        pty
          ..write('')
          ..write('first-🚀')
          ..write('second-世界')
          ..write('third-dropped-after-fail');

        await freed.future.timeout(const Duration(seconds: 5));
        stopFlag.value = 1;
        await pty.exitCode.timeout(const Duration(seconds: 5));
        await outDone.timeout(const Duration(seconds: 5));

        expect(events, equals(['write:first-🚀', 'write:second-世界', 'free']));
      },
    );

    test(
      'immediate kill() before writer isolate is ready still frees writer and ignores later writes',
      () async {
        final eventsPort = ReceivePort();
        addTearDown(eventsPort.close);

        final events = <String>[];
        final freed = Completer<void>();
        final sub = eventsPort.listen((msg) {
          final event = msg as String;
          events.add(event);
          if (event == 'free' && !freed.isCompleted) {
            freed.complete();
          }
        });
        addTearDown(sub.cancel);

        final pty = BlockingPseudoTerminal(
          _FakePtyCore(const _FakeWorker(), _FakeWriter(eventsPort.sendPort)),
          false,
        )..init();

        pty
          ..write('dropped-before-kill')
          ..kill()
          ..write('dropped-after-kill');

        await freed.future.timeout(const Duration(seconds: 5));
        await pty.exitCode.timeout(const Duration(seconds: 5));

        expect(events, equals(['free']));
      },
    );

    test(
      'init() rejects re-entrant calls and ClosedPtyCoreWriter returns closed',
      () async {
        final eventsPort = ReceivePort();
        addTearDown(eventsPort.close);

        final freed = Completer<void>();
        final sub = eventsPort.listen((msg) {
          if (msg == 'free' && !freed.isCompleted) freed.complete();
        });
        addTearDown(sub.cancel);

        final pty = BlockingPseudoTerminal(
          _FakePtyCore(const _FakeWorker(), _FakeWriter(eventsPort.sendPort)),
          false,
        )..init();

        expect(pty.init, throwsStateError);
        pty.kill();
        await freed.future.timeout(const Duration(seconds: 5));
        await pty.exitCode.timeout(const Duration(seconds: 5));

        const closed = ClosedPtyCoreWriter();
        expect(closed.write(Uint8List(0)), equals(PtyWriteStatus.closed));
        closed.free();
      },
    );

    test(
      'Isolate.spawn failure closes ports and frees writer without unhandled zone errors',
      () async {
        final zoneErrors = <Object>[];
        final unsendablePort = ReceivePort();
        addTearDown(unsendablePort.close);
        final freed = Completer<void>();

        await runZonedGuarded(
          () async {
            final pty = BlockingPseudoTerminal(
              _FakePtyCore(
                const _FakeWorker(),
                _UnsendableWriter(unsendablePort, () {
                  if (!freed.isCompleted) freed.complete();
                }),
              ),
              false,
            )..init();

            await freed.future.timeout(const Duration(seconds: 5));
            await pty.exitCode.timeout(const Duration(seconds: 5));
            await pty.out.drain<void>().timeout(const Duration(seconds: 5));
            // Allow any pending microtasks/zone errors to surface.
            await Future<void>.delayed(Duration.zero);
          },
          (error, stack) {
            zoneErrors.add(error);
          },
        );

        expect(freed.isCompleted, isTrue);
        expect(zoneErrors, isEmpty);
      },
    );
  });
}
