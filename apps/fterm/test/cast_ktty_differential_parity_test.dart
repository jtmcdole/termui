import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, ProcessSignal, ZLibEncoder;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/workspace/fterm_pane_controller.dart';
import 'package:fterm/src/workspace/local_host_driver_io.dart';
import 'package:path/path.dart' as p;
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
import 'package:termui_caster_cli/termui_caster_cli.dart';
import 'package:termui_flutter/termui_flutter.dart';
import 'package:termui_pty/termui_pty.dart';
import 'package:termui_shared_examples/ktty_probe/ktty_probe.dart';

final class _RecordingRoutedPtyBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCode = Completer<int>();
  final List<String> writtenReplies = <String>[];

  void emitAnsi(String payload) {
    if (!_output.isClosed) {
      _output.add(Uint8List.fromList(utf8.encode(payload)));
    }
  }

  String get joinedReplies => writtenReplies.join();

  void clearReplies() => writtenReplies.clear();

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void write(Uint8List bytes) {
    writtenReplies.add(utf8.decode(bytes, allowMalformed: true));
  }

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exitCode.isCompleted) _exitCode.complete(0);
  }

  @override
  Future<void> dispose() async {
    kill();
    if (!_output.isClosed) {
      await _output.close();
    }
  }
}

final class _RecordingPtySession implements PtySession {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCode = Completer<int>();
  final List<String> writtenReplies = <String>[];

  void emitAnsi(String payload) {
    if (!_output.isClosed) {
      _output.add(Uint8List.fromList(utf8.encode(payload)));
    }
  }

  String get joinedReplies => writtenReplies.join();

  void clearReplies() => writtenReplies.clear();

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void writeBytes(Uint8List data) {
    writtenReplies.add(utf8.decode(data, allowMalformed: true));
  }

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  bool kill([ProcessSignal signal = .sigterm]) {
    if (!_exitCode.isCompleted) _exitCode.complete(0);
    if (!_output.isClosed) unawaited(_output.close());
    return true;
  }
}

TerminalColorResolver _defaultColorResolver() => TerminalColorResolver(
  theme: tui.TerminalColorTheme.termuiDark,
  settings: const TerminalThemeSettings(),
);

final class _DualParityRig {
  final SessionId sessionId;
  final int cols;
  final int rows;

  final _RecordingRoutedPtyBackend localBackend = _RecordingRoutedPtyBackend();
  late final IoLocalHostDriver localDriver;
  late final LocalPaneHost localHost;
  late final FtermPaneController localPane;

  final _RecordingPtySession remotePty = _RecordingPtySession();
  late final SessionRegistry registry;
  late final WsRelayHandler relayHandler;
  late final CasterService caster;
  late final WsClientTransport transport;
  late final CastClientRepository repo;
  late final RemoteTerminalPort remotePort;
  late final FtermPaneController remotePane;

  TerminalPort get localPort => localHost.port;

  _DualParityRig._({
    required this.sessionId,
    required this.cols,
    required this.rows,
  });

  static Future<_DualParityRig> start({
    required String id,
    int cols = 80,
    int rows = 24,
    bool allowLocalKittyMedia = true,
    bool allowLocalKittyShm = true,
    bool allowLocalKittyFiles = true,
    List<String> extraCasterArgs = const [],
  }) async {
    final rig = _DualParityRig._(
      sessionId: SessionId(id),
      cols: cols,
      rows: rows,
    );

    // 1. Local host: IoLocalHostDriver (LocalShellConfig defaults) -> FtermPaneController.
    rig.localDriver = IoLocalHostDriver(
      backendFactory: ({
        required executable,
        required arguments,
        required initialCols,
        required initialRows,
        required pixelWidth,
        required pixelHeight,
        workingDirectory,
        environment,
      }) => rig.localBackend,
      isWindows: false,
    );
    rig.localHost = await rig.localDriver.openShell(
      LocalShellConfig(
        executable: '/bin/sh',
        initialCols: cols,
        initialRows: rows,
        allowLocalKittyMedia: allowLocalKittyMedia,
        allowLocalKittyShm: allowLocalKittyShm,
        allowLocalKittyFiles: allowLocalKittyFiles,
      ),
    );
    rig.localPane = FtermPaneController(
      paneId: 'local-$id',
      port: rig.localHost.port,
      localHost: rig.localHost,
      colorResolver: _defaultColorResolver(),
      resizeDebounce: Duration.zero,
    )..setFocused(true);

    // 2. Casted host: standalone CasterService (CasterConfig.fromArgs defaults)
    //    -> WsRelayHandler -> WsClientTransport -> CastClientRepository
    //    -> RemoteTerminalPort -> FtermPaneController.
    final casterConfig = CasterConfig.fromArgs([
      '--token=secret',
      '--session-id=$id',
      '--cols=$cols',
      '--rows=$rows',
      ...extraCasterArgs,
      '--',
      '/bin/sh',
    ]);
    if (casterConfig == null) {
      throw StateError('Failed to parse CasterConfig for $id');
    }

    rig.registry = SessionRegistry();
    rig.relayHandler = WsRelayHandler(
      registry: rig.registry,
      authenticator: TokenAuthenticator(
        casterToken: 'secret',
        clientToken: 'secret',
      ),
    );
    rig.caster = CasterService(
      config: casterConfig,
      pty: rig.remotePty,
      frameCoalesceInterval: const Duration(milliseconds: 5),
      channelOpener: () async {
        final pipe = StreamChannelController<Uint8List>();
        rig.relayHandler.attachCasterChannel(pipe.foreign);
        return pipe.local;
      },
    );
    await rig.caster.start();

    rig.transport = WsClientTransport(
      token: 'secret',
      channelFactory: () async {
        final pipe = StreamChannelController<Uint8List>();
        rig.relayHandler.attachClientChannel(pipe.foreign);
        return pipe.local;
      },
    );
    rig.repo = CastClientRepository(
      transport: rig.transport,
      enableReconnect: false,
    );
    await rig.repo.connect();
    rig.remotePort = rig.repo.openTerminalPort(
      rig.sessionId,
      initialCols: cols,
      initialRows: rows,
    );
    rig.remotePane = FtermPaneController(
      paneId: 'remote-$id',
      port: rig.remotePort,
      colorResolver: _defaultColorResolver(),
      remoteSessionId: rig.sessionId,
      resizeDebounce: Duration.zero,
    )..setFocused(true);

    return rig;
  }

  void emitBoth(String ansi) {
    localBackend.emitAnsi(ansi);
    remotePty.emitAnsi(ansi);
  }

  Future<void> dispose() async {
    await remotePane.dispose();
    await remotePort.dispose();
    await repo.dispose();
    await transport.close();
    await caster.stop(killPty: true);
    await registry.close();
    await localPane.dispose();
    await localDriver.dispose();
  }
}

Future<T> _runRealAsync<T>(WidgetTester tester, Future<T> Function() fn) async {
  late T result;
  await tester.runAsync(() async {
    result = await Zone.root.run(fn);
  });
  return result;
}

Future<void> _waitUntilCondition(
  WidgetTester tester,
  bool Function() predicate, {
  int maxIterations = 160,
}) async {
  for (var i = 0; i < maxIterations && !predicate(); i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _waitUntilAsync(
  bool Function() predicate, {
  int maxIterations = 120,
}) async {
  for (var i = 0; i < maxIterations && !predicate(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<void> _mountDualSurfaces(
  WidgetTester tester, {
  required _DualParityRig rig,
  required GlyphAtlasController atlas,
  required GlobalKey<TerminalSurfaceState> localSurfaceKey,
  required GlobalKey<TerminalSurfaceState> remoteSurfaceKey,
}) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: 1200,
        height: 400,
        child: Row(
          children: [
            Expanded(
              child: TerminalSurface(
                key: localSurfaceKey,
                atlasController: atlas,
                bufferProvider: rig.localPane.readDisplayBuffer,
                bufferListenable: rig.localPane.bufferListenable,
                cursorPositionProvider: rig.localPane.readCursorPosition,
              ),
            ),
            Expanded(
              child: TerminalSurface(
                key: remoteSurfaceKey,
                atlasController: atlas,
                bufferProvider: rig.remotePane.readDisplayBuffer,
                bufferListenable: rig.remotePane.bufferListenable,
                cursorPositionProvider: rig.remotePane.readCursorPosition,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await _waitUntilCondition(
    tester,
    () =>
        rig.caster.subscriberCount == 1 &&
        rig.remotePane.readDisplayBuffer().width == rig.cols &&
        rig.remotePane.readDisplayBuffer().height == rig.rows,
  );
}

bool _hasDa1Reply(String replies) => _da1ReplyRegex.hasMatch(replies);

final RegExp _da1ReplyRegex = RegExp(r'\x1b\[\?[\d;]*c');

String _encodeKittyChunkedTransmit({
  required String headerParams,
  required List<int> payloadBytes,
}) {
  final encoded = base64Encode(payloadBytes);
  if (encoded.length <= 4096) {
    return '\x1b_G$headerParams;$encoded\x1b\\';
  }
  final out = StringBuffer();
  for (var offset = 0; offset < encoded.length; offset += 4096) {
    final end = (offset + 4096).clamp(0, encoded.length);
    final more = end < encoded.length ? 1 : 0;
    final chunk = encoded.substring(offset, end);
    if (offset == 0) {
      out.write('\x1b_G$headerParams,m=$more;$chunk\x1b\\');
    } else {
      out.write('\x1b_Gm=$more;$chunk\x1b\\');
    }
  }
  return '$out';
}

Uint8List _buildSolidRgba({
  required int width,
  required int height,
  required int r,
  required int g,
  required int b,
}) {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = r;
    rgba[i + 1] = g;
    rgba[i + 2] = b;
    rgba[i + 3] = 255;
  }
  return rgba;
}

Uint8List _buildSolidRgb24({
  required int width,
  required int height,
  required int r,
  required int g,
  required int b,
}) {
  final rgb = Uint8List(width * height * 3);
  for (var i = 0; i < rgb.length; i += 3) {
    rgb[i] = r;
    rgb[i + 1] = g;
    rgb[i + 2] = b;
  }
  return rgb;
}

void _expectImageDataEqual(
  tui.KittyImageData local,
  tui.KittyImageData remote, {
  required String label,
}) {
  expect(remote.pixelWidth, equals(local.pixelWidth), reason: '$label width');
  expect(
    remote.pixelHeight,
    equals(local.pixelHeight),
    reason: '$label height',
  );
  expect(remote.gridCols, equals(local.gridCols), reason: '$label gridCols');
  expect(remote.gridRows, equals(local.gridRows), reason: '$label gridRows');
  // Wire v10 casts RGB24 (f=24) images as RGBA32 (f=32) for backwards
  // compatibility with older viewers.
  final expectedRemoteFormat = local.format == tui.KittyImageData.formatRgb24
      ? tui.KittyImageData.formatRgba32
      : local.format;
  expect(remote.format, equals(expectedRemoteFormat), reason: '$label format');
  expect(remote.version, equals(local.version), reason: '$label version');
  if (local.format == tui.KittyImageData.formatRgb24) {
    expect(
      remote.rgbaPixels,
      equals(local.toRgba32Bytes()),
      reason: '$label rgbaPixels (RGB24 expanded to RGBA32 over wire v10)',
    );
  } else {
    expect(
      remote.rgbaPixels,
      equals(local.rgbaPixels),
      reason: '$label rgbaPixels',
    );
  }
}

void _expectAnimationStateEqual(
  int imageId,
  tui.KittyAnimationState? local,
  tui.KittyAnimationState? remote,
) {
  if (local == null) {
    expect(remote, isNull, reason: 'unexpected animation for image $imageId');
    return;
  }
  expect(remote, isNotNull, reason: 'missing animation for image $imageId');
  final r = remote!;
  expect(
    r.frames.length,
    equals(local.frames.length),
    reason: 'animation $imageId frame count',
  );
  expect(
    r.playback,
    equals(local.playback),
    reason: 'animation $imageId playback',
  );
  expect(
    r.loopCount,
    equals(local.loopCount),
    reason: 'animation $imageId loopCount',
  );
  for (var i = 0; i < local.frames.length; i++) {
    final lf = local.frames[i];
    final rf = r.frames[i];
    expect(
      rf.frameNumber,
      equals(lf.frameNumber),
      reason: 'animation $imageId frame[$i] frameNumber',
    );
    expect(
      rf.gapMs,
      equals(lf.gapMs),
      reason: 'animation $imageId frame[$i] gapMs',
    );
    _expectImageDataEqual(
      lf.imageData,
      rf.imageData,
      label: 'animation $imageId frame[$i]',
    );
  }
}

void _expectBufferCellsEqual(tui.Buffer localBuffer, tui.Buffer remoteBuffer) {
  expect(remoteBuffer.width, equals(localBuffer.width), reason: 'buffer width');
  expect(
    remoteBuffer.height,
    equals(localBuffer.height),
    reason: 'buffer height',
  );
  for (var y = 0; y < localBuffer.height; y++) {
    for (var x = 0; x < localBuffer.width; x++) {
      expect(
        remoteBuffer.getCharacter(x, y),
        equals(localBuffer.getCharacter(x, y)),
        reason: 'cell ($x,$y) char mismatch',
      );
      expect(
        remoteBuffer.getForeground(x, y),
        equals(localBuffer.getForeground(x, y)),
        reason: 'cell ($x,$y) fg mismatch',
      );
      expect(
        remoteBuffer.getBackground(x, y),
        equals(localBuffer.getBackground(x, y)),
        reason: 'cell ($x,$y) bg mismatch',
      );
      expect(
        remoteBuffer.getModifiers(x, y),
        equals(localBuffer.getModifiers(x, y)),
        reason: 'cell ($x,$y) modifiers mismatch',
      );
      expect(
        remoteBuffer.getUnderlineColor(x, y),
        equals(localBuffer.getUnderlineColor(x, y)),
        reason: 'cell ($x,$y) underlineColor mismatch',
      );
      expect(
        remoteBuffer.getUri(x, y),
        equals(localBuffer.getUri(x, y)),
        reason: 'cell ($x,$y) uri mismatch',
      );
    }
  }
}

void _expectSyncedModesEqual(
  TerminalPortModes localModes,
  TerminalPortModes remoteModes,
) {
  expect(
    remoteModes.mouseTracking,
    equals(localModes.mouseTracking),
    reason: 'modes.mouseTracking',
  );
  expect(
    remoteModes.sgrMouse,
    equals(localModes.sgrMouse),
    reason: 'modes.sgrMouse',
  );
  expect(
    remoteModes.sgrPixelsMouse,
    equals(localModes.sgrPixelsMouse),
    reason: 'modes.sgrPixelsMouse',
  );
  expect(
    remoteModes.bracketedPaste,
    equals(localModes.bracketedPaste),
    reason: 'modes.bracketedPaste',
  );
  expect(
    remoteModes.altScreen,
    equals(localModes.altScreen),
    reason: 'modes.altScreen',
  );
  expect(
    remoteModes.appCursorKeys,
    equals(localModes.appCursorKeys),
    reason: 'modes.appCursorKeys',
  );
  expect(
    remoteModes.alternateScroll,
    equals(localModes.alternateScroll),
    reason: 'modes.alternateScroll',
  );
  expect(
    remoteModes.focusReporting,
    equals(localModes.focusReporting),
    reason: 'modes.focusReporting',
  );
  expect(
    remoteModes.kittyKeyboardFlags,
    equals(localModes.kittyKeyboardFlags),
    reason: 'modes.kittyKeyboardFlags',
  );
}

/// Exhaustive structural fingerprint comparing local and remote terminal state.
///
/// Intentionally local-only / explicitly tracked unwired allowlist:
///   - `KittyImageRegistry.viewportScrollOffset` (pane-local scrollback offset)
///   - `KittyAnimationState.lastStepMs`, `completedLoops`, `currentFrameIndex`
///     (wall-clock playback phase while mounted and ticking)
///   - `Buffer.getTextSizing` (`OSC 66` not yet serialized over `termui_cast`)
///   - `TerminalPortModes.mouseCursorShape` (`OSC 22` not yet serialized over `termui_cast`)
void expectTerminalParity({
  required tui.Buffer localBuffer,
  required tui.Buffer remoteBuffer,
  required tui.KittyImageRegistry localRegistry,
  required tui.KittyImageRegistry remoteRegistry,
  required TerminalPortModes localModes,
  required TerminalPortModes remoteModes,
}) {
  _expectBufferCellsEqual(localBuffer, remoteBuffer);

  expect(
    remoteRegistry.activeAltScreen,
    equals(localRegistry.activeAltScreen),
    reason: 'KittyImageRegistry.activeAltScreen',
  );

  final localIds = {...localRegistry.registeredImageIds};
  final remoteIds = {...remoteRegistry.registeredImageIds};
  expect(remoteIds, equals(localIds), reason: 'registeredImageIds');

  for (final id in localIds) {
    final localImg = localRegistry.lookupImage(id)!;
    final remoteImg = remoteRegistry.lookupImage(id);
    expect(remoteImg, isNotNull, reason: 'missing image $id on remote');
    _expectImageDataEqual(localImg, remoteImg!, label: 'image $id');
    _expectAnimationStateEqual(
      id,
      localRegistry.lookupAnimation(id),
      remoteRegistry.lookupAnimation(id),
    );
  }

  expect(
    {...remoteRegistry.allPlacements},
    equals({...localRegistry.allPlacements}),
    reason: 'KittyImageRegistry.allPlacements (all 19 fields via ==)',
  );

  _expectSyncedModesEqual(localModes, remoteModes);
}

String _buildPrimaryParityCorpus() {
  final sb = StringBuffer()
    // Enable synced terminal modes on primary screen.
    ..write('\x1b[?1000h\x1b[?1006h\x1b[?1016h\x1b[?2004h\x1b[?1h\x1b[?1004h')
    ..write('\x1b[>5u')
    // 24-bit RGB SGR (38;2 / 48;2 / 58;2) + text attributes + OSC 8 hyperlink.
    ..write('\x1b[1;1H')
    ..write(
      '\x1b[1;3;4:3;38;2;240;180;60;48;2;20;35;55;58;2;90;220;180mRGB-Styled\x1b[0m ',
    )
    ..write(
      '\x1b[9;38;2;200;110;250m\x1b]8;;https://example.com/primary\x1b\\PrimaryLink\x1b]8;;\x1b\\\x1b[0m',
    );

  // 1. 24-bit RGB Kitty image (f=24, i=201) + direct placement.
  final rgb24Zlib = ZLibEncoder(level: 1)
      .convert(_buildSolidRgb24(width: 8, height: 8, r: 220, g: 70, b: 90));
  sb
    ..write('\x1b[3;1H')
    ..write(
      _encodeKittyChunkedTransmit(
        headerParams: 'a=T,i=201,p=1,f=24,o=z,s=8,v=8,c=3,r=2,C=1,q=2',
        payloadBytes: rgb24Zlib,
      ),
    );

  // 2. 32-bit MSB ID RGBA32 visual tile (kttyVisual32BitImageId) + PNG tile (kttyVisualPngImageId).
  sb
    ..write(
      buildMsb32BitVisualTile(cols: 4, rows: 2).toApcSequence(compress: true),
    )
    ..write(buildPngVisualTile(cols: 4, rows: 2).toApcSequence());

  // 3. Shorthand U+10EEEE virtual placement tile + explicit placeholder cells.
  final shorthandTile = buildShorthandVisualTile(cols: 4, rows: 2);
  sb
    ..write(shorthandTile.toApcSequence(compress: true))
    ..write(buildShorthandPlacementApcCommands(cols: 4, rows: 2))
    ..write('\x1b[6;1H')
    ..write('\x1b[38;2;0;75;4m\u{10EEEE}\u{0305}\u{0305}\u{10EEEE}\x1b[0m');

  // 4. ktty_probe 2-frame animated tile + a=c composition + a=a playback.
  final animFrames = buildAnimatedVisualTileFrames(cols: 4, rows: 2);
  sb
    ..write(animFrames[0].toApcSequence(compress: true))
    ..write(buildAnimatedTileApcCommands(animFrames[1], frameGapMs: 80))
    ..write('\x1b_Ga=c,i=$kttyVisualAnimatedImageId,r=1,c=2,w=4,h=4,q=2\x1b\\')
    ..write(
      '\x1b_Ga=a,i=$kttyVisualAnimatedImageId,r=1,z=80,s=3,v=1,q=2\x1b\\',
    );

  // 5. Direct cropped + z-indexed parent + relative child placements on primary screen.
  final parentZlib = ZLibEncoder(level: 1)
      .convert(_buildSolidRgba(width: 16, height: 16, r: 40, g: 160, b: 230));
  final childZlib = ZLibEncoder(level: 1)
      .convert(_buildSolidRgba(width: 8, height: 8, r: 50, g: 220, b: 110));
  sb
    ..write('\x1b[9;5H')
    ..write(
      _encodeKittyChunkedTransmit(
        headerParams: 'a=t,i=301,f=32,o=z,s=16,v=16,q=2',
        payloadBytes: parentZlib,
      ),
    )
    ..write(
      _encodeKittyChunkedTransmit(
        headerParams: 'a=t,i=302,f=32,o=z,s=8,v=8,q=2',
        payloadBytes: childZlib,
      ),
    )
    ..write(
      '\x1b_Ga=p,i=301,p=10,x=4,y=2,w=8,h=12,X=2,Y=3,c=4,r=2,z=-1,C=1,q=2\x1b\\',
    )
    ..write(
      '\x1b_Ga=p,i=302,p=11,P=301,Q=10,H=5,V=1,c=3,r=2,z=2,C=1,q=2\x1b\\',
    );

  return '$sb';
}

String _buildAltScreenParityCorpus() {
  final altParentZlib = ZLibEncoder(level: 1)
      .convert(_buildSolidRgba(width: 16, height: 16, r: 230, g: 200, b: 40));
  final altChildZlib = ZLibEncoder(level: 1)
      .convert(_buildSolidRgba(width: 8, height: 8, r: 240, g: 110, b: 30));

  return '\x1b[?1049h\x1b[1;1H'
      '\x1b[1;38;2;120;240;210;48;2;15;25;40mAltScreen\x1b[0m '
      '\x1b]8;;https://example.com/alt\x1b\\AltLink\x1b]8;;\x1b\\'
      '\x1b[4;3H'
      '${_encodeKittyChunkedTransmit(headerParams: 'a=t,i=303,f=32,o=z,s=16,v=16,q=2', payloadBytes: altParentZlib)}'
      '${_encodeKittyChunkedTransmit(headerParams: 'a=t,i=304,f=32,o=z,s=8,v=8,q=2', payloadBytes: altChildZlib)}'
      '\x1b_Ga=p,i=303,p=20,x=0,y=8,w=16,h=8,X=1,Y=2,c=5,r=2,z=-2,C=1,q=2\x1b\\'
      '\x1b_Ga=p,i=304,p=21,P=303,Q=20,H=6,V=1,c=3,r=2,z=3,C=1,q=2\x1b\\';
}

void main() {
  group('Differential local-vs-casted ktty_probe and fingerprint parity', () {
    testWidgets(
      'Test 1: full ktty_probe capability reply parity across local and casted hosts',
      (tester) async {
        final rig = await _runRealAsync(
          tester,
          () => _DualParityRig.start(id: 'ktty-diff-probe', cols: 80, rows: 24),
        );
        final atlas = GlyphAtlasController(
          fontSize: 14.0,
          fontFamily: 'Roboto Mono',
        );
        await tester.runAsync(atlas.ensureInitialized);

        final mediaSession = createLocalMediaProbeSession();
        final regularDir = Directory.systemTemp.createTempSync(
          'fterm_ktty_diff_tf_',
        );
        final regularFile = File(p.join(regularDir.path, 'probe_regular.rgba'))
          ..writeAsBytesSync(
            _buildSolidRgba(width: 2, height: 2, r: 40, g: 210, b: 255),
          );

        void onLocalAudio(TerminalAudioEvent event) {
          if (event case TerminalWaveformQueryAudioEvent(:final requestId)) {
            final reply = AudioApcHandler.encodeWaveformReply(
              requestId,
              Float32List(256),
            );
            rig.localPort.sendInput(Uint8List.fromList(utf8.encode(reply)));
          }
        }

        void onRemoteAudio(TerminalAudioEvent event) {
          if (event case TerminalWaveformQueryAudioEvent(:final requestId)) {
            rig.remotePort.sendWaveformReply(requestId, Float32List(256));
          }
        }

        addTearDown(() async {
          rig.localPort.removeAudioListener(onLocalAudio);
          rig.remotePort.removeAudioListener(onRemoteAudio);
          await _runRealAsync(tester, rig.dispose);
          atlas.dispose();
          mediaSession.dispose();
          if (regularDir.existsSync()) {
            regularDir.deleteSync(recursive: true);
          }
        });

        final localSurfaceKey = GlobalKey<TerminalSurfaceState>();
        final remoteSurfaceKey = GlobalKey<TerminalSurfaceState>();
        await _mountDualSurfaces(
          tester,
          rig: rig,
          atlas: atlas,
          localSurfaceKey: localSurfaceKey,
          remoteSurfaceKey: remoteSurfaceKey,
        );

        // Wire matching waveform responders on both local and remote ports.
        rig.localPort.addAudioListener(onLocalAudio);
        rig.remotePort.addAudioListener(onRemoteAudio);

        final probeOptions = KttyProbeOptions(
          tempProbeFilePath: mediaSession.tempFilePath,
          shmProbeName: mediaSession.shmObjectName,
          fileProbeFilePath: regularFile.path,
        );
        final probeSequence = KttyProbeReport.buildWireProbeSequence(
          options: probeOptions,
        );

        await _runRealAsync(tester, () async {
          rig.emitBoth(probeSequence);
        });

        await _waitUntilCondition(
          tester,
          () =>
              _hasDa1Reply(rig.localBackend.joinedReplies) &&
              rig.localBackend.joinedReplies.contains('a=waver') &&
              _hasDa1Reply(rig.remotePty.joinedReplies) &&
              rig.remotePty.joinedReplies.contains('a=waver'),
        );

        final localReport = KttyProbeReport()
          ..resetForNewProbe(options: probeOptions);
        final remoteReport = KttyProbeReport()
          ..resetForNewProbe(options: probeOptions);
        KttyReplyInterceptor(localReport)
            .processChunk(utf8.encode(rig.localBackend.joinedReplies));
        KttyReplyInterceptor(remoteReport)
            .processChunk(utf8.encode(rig.remotePty.joinedReplies));

        expect(localReport.isComplete, isTrue, reason: 'local DA1 missing');
        expect(remoteReport.isComplete, isTrue, reason: 'remote DA1 missing');

        // Confirm non-destructive a=q probes did not unlink fixtures.
        expect(mediaSession.tempFileStillExists, isTrue);
        if (mediaSession.shmObjectName != null) {
          expect(mediaSession.shmStillExists, isTrue);
        }
        expect(regularFile.existsSync(), isTrue);

        // Zero regressions against local baseline.
        final diff = remoteReport.diffAgainstBaseline(localReport.toJsonMap());
        expect(
          diff.hasRegressions,
          isFalse,
          reason: diff.formatPlainSummary(ansiColor: false),
        );
        expect(diff.added, isEmpty);
        expect(diff.removed, isEmpty);

        // Non-vacuous check: every core capability must pass on both hosts.
        expect(
          localReport.coreUnsupportedCount,
          equals(0),
          reason: 'local core unsupported probes',
        );
        expect(
          remoteReport.coreUnsupportedCount,
          equals(0),
          reason: 'remote core unsupported probes',
        );
        expect(
          remoteReport.coreSupportedCount,
          equals(localReport.coreSupportedCount),
        );

        // Identical status for every core capability check.
        for (final localEntry in localReport.entries) {
          if (localEntry.tier != .core) continue;
          final remoteEntry = remoteReport[localEntry.id];
          expect(
            remoteEntry?.status,
            equals(localEntry.status),
            reason:
                'core probe ${localEntry.id}: local=${localEntry.status} '
                '(${localEntry.detail}) vs remote=${remoteEntry?.status} '
                '(${remoteEntry?.detail})',
          );
        }

        // Identical status for [OPT] t=t, t=s, t=f, and termui_audio_apc.
        const parityOptionals = <String>[
          'apc_temp_file',
          'apc_shm',
          'apc_file_medium',
          'termui_audio_apc',
        ];
        for (final id in parityOptionals) {
          expect(
            remoteReport[id]?.status,
            equals(localReport[id]?.status),
            reason:
                'optional probe $id: local=${localReport[id]?.status} vs '
                'remote=${remoteReport[id]?.status}',
          );
        }
        if (mediaSession.tempFilePath != null) {
          expect(
            remoteReport['apc_temp_file']?.status,
            equals(KttyCapabilityStatus.supported),
          );
        }
        if (mediaSession.shmObjectName != null) {
          expect(
            remoteReport['apc_shm']?.status,
            equals(KttyCapabilityStatus.supported),
          );
        }
        expect(
          remoteReport['apc_file_medium']?.status,
          equals(KttyCapabilityStatus.supported),
        );
        expect(
          remoteReport['termui_audio_apc']?.status,
          equals(KttyCapabilityStatus.supported),
        );

        // Explicitly verify 'termui_shader_apc' without short-circuiting:
        // local headless pane advertises defaultDisabledShaderCapabilities
        // (backend=disabled, xform=1 -> supported) and remote caster
        // advertises AuthoritativeTerminal.castShaderCapabilities (supported).
        final localShader = localReport['termui_shader_apc']?.status;
        final remoteShader = remoteReport['termui_shader_apc']?.status;
        expect(localShader, equals(KttyCapabilityStatus.supported));
        expect(remoteShader, equals(KttyCapabilityStatus.supported));
      },
    );

    testWidgets(
      'Test 2: exhaustive Buffer + KittyImageRegistry + TerminalPortModes fingerprint parity on primary and alt-screen',
      (tester) async {
        final rig = await _runRealAsync(
          tester,
          () => _DualParityRig.start(
            id: 'ktty-diff-fingerprint',
            cols: 60,
            rows: 20,
          ),
        );
        final atlas = GlyphAtlasController(
          fontSize: 14.0,
          fontFamily: 'Roboto Mono',
        );
        await tester.runAsync(atlas.ensureInitialized);
        addTearDown(() async {
          atlas.dispose();
          await _runRealAsync(tester, rig.dispose);
        });

        final localSurfaceKey = GlobalKey<TerminalSurfaceState>();
        final remoteSurfaceKey = GlobalKey<TerminalSurfaceState>();
        await _mountDualSurfaces(
          tester,
          rig: rig,
          atlas: atlas,
          localSurfaceKey: localSurfaceKey,
          remoteSurfaceKey: remoteSurfaceKey,
        );

        // Phase 1: Primary screen visual corpus.
        final primaryCorpus = _buildPrimaryParityCorpus();
        await _runRealAsync(tester, () async {
          rig.emitBoth(primaryCorpus);
        });

        tui.KittyImageRegistry localReg() =>
            rig.localPane.readDisplayBuffer().lookupKittyRegistry(0, 0);
        tui.KittyImageRegistry remoteReg() =>
            rig.remotePane.readDisplayBuffer().lookupKittyRegistry(0, 0);

        await _waitUntilCondition(tester, () {
          final lReg = localReg();
          final rReg = remoteReg();
          final lAnim = lReg.lookupAnimation(kttyVisualAnimatedImageId);
          final rAnim = rReg.lookupAnimation(kttyVisualAnimatedImageId);
          return lReg.lookupPlacement(302, 11) != null &&
              rReg.lookupPlacement(302, 11) != null &&
              lAnim != null &&
              rAnim != null &&
              lAnim.frames.length == 2 &&
              rAnim.frames.length == 2 &&
              rAnim.playback == tui.KittyAnimationPlayback.running &&
              rReg.registeredImageIds.length ==
                  lReg.registeredImageIds.length &&
              rig.remotePort.modes.kittyKeyboardFlags == 5;
        });
        await tester.pump(const Duration(milliseconds: 20));

        final primaryLocalBuf = rig.localPane.readDisplayBuffer();
        expect(primaryLocalBuf.hasUris, isTrue);
        expect(primaryLocalBuf.hasUnderlineColors, isTrue);
        expect(
          {...localReg().registeredImageIds},
          containsAll(<int>[
            201,
            kttyVisual32BitImageId,
            kttyVisualPngImageId,
            kttyVisualShorthandImageId,
            kttyVisualAnimatedImageId,
            301,
            302,
          ]),
        );

        expectTerminalParity(
          localBuffer: primaryLocalBuf,
          remoteBuffer: rig.remotePane.readDisplayBuffer(),
          localRegistry: localReg(),
          remoteRegistry: remoteReg(),
          localModes: rig.localPort.modes,
          remoteModes: rig.remotePort.modes,
        );
        expect(
          localSurfaceKey.currentState!.debugIsKittyAnimationTimerActive,
          isTrue,
          reason: 'local surface animation timer should be active',
        );
        expect(
          remoteSurfaceKey.currentState!.debugIsKittyAnimationTimerActive,
          equals(
            localSurfaceKey.currentState!.debugIsKittyAnimationTimerActive,
          ),
          reason: 'remote surface animation timer should match local',
        );

        // Phase 2: Alt-screen visual corpus with cropped + z-indexed + relative placements.
        final altCorpus = _buildAltScreenParityCorpus();
        await _runRealAsync(tester, () async {
          rig.emitBoth(altCorpus);
        });

        await _waitUntilCondition(tester, () {
          final lReg = localReg();
          final rReg = remoteReg();
          return lReg.activeAltScreen &&
              rReg.activeAltScreen &&
              lReg.lookupPlacement(304, 21) != null &&
              rReg.lookupPlacement(304, 21) != null &&
              rig.remotePort.modes.altScreen;
        });
        await tester.pump(const Duration(milliseconds: 20));

        final altLocalBuf = rig.localPane.readDisplayBuffer();
        expect(altLocalBuf.hasUris, isTrue);
        expect({
          ...localReg().registeredImageIds,
        }, containsAll(<int>[303, 304]));

        expectTerminalParity(
          localBuffer: altLocalBuf,
          remoteBuffer: rig.remotePane.readDisplayBuffer(),
          localRegistry: localReg(),
          remoteRegistry: remoteReg(),
          localModes: rig.localPort.modes,
          remoteModes: rig.remotePort.modes,
        );

        // Phase 3: Return to primary screen and re-verify parity.
        await _runRealAsync(tester, () async {
          rig.emitBoth('\x1b[?1049l');
        });
        await _waitUntilCondition(
          tester,
          () =>
              !localReg().activeAltScreen &&
              !remoteReg().activeAltScreen &&
              !rig.remotePort.modes.altScreen,
        );
        await tester.pump(const Duration(milliseconds: 20));

        expectTerminalParity(
          localBuffer: rig.localPane.readDisplayBuffer(),
          remoteBuffer: rig.remotePane.readDisplayBuffer(),
          localRegistry: localReg(),
          remoteRegistry: remoteReg(),
          localModes: rig.localPort.modes,
          remoteModes: rig.remotePort.modes,
        );
        expect(
          remoteSurfaceKey.currentState!.debugIsKittyAnimationTimerActive,
          equals(
            localSurfaceKey.currentState!.debugIsKittyAnimationTimerActive,
          ),
        );
      },
    );

    test('Test 3: local media opt-out policy parity across LocalShellConfig and CasterConfig CLI flags', () async {
      final mediaSession = createLocalMediaProbeSession();
      final regularDir = Directory.systemTemp.createTempSync(
        'fterm_ktty_optout_tf_',
      );
      final regularFile = File(p.join(regularDir.path, 'optout_regular.rgba'))
        ..writeAsBytesSync(
          _buildSolidRgba(width: 2, height: 2, r: 10, g: 20, b: 30),
        );
      addTearDown(() {
        mediaSession.dispose();
        if (regularDir.existsSync()) {
          regularDir.deleteSync(recursive: true);
        }
      });

      final tempB64 = base64Encode(
        utf8.encode(
          mediaSession.tempFilePath ?? '/tmp/tty-graphics-protocol-none.rgba',
        ),
      );
      final shmB64 = base64Encode(
        utf8.encode(
          mediaSession.shmObjectName ?? '/tty-graphics-protocol-optout-shm',
        ),
      );
      final fileB64 = base64Encode(utf8.encode(regularFile.path));

      const cases =
          <
            ({
              String name,
              bool allowTemp,
              bool allowShm,
              bool allowFile,
              List<String> casterFlags,
              String medium,
              int imageId,
            })
          >[
            (
              name: 'disable-temp-file',
              allowTemp: false,
              allowShm: true,
              allowFile: true,
              casterFlags: ['--no-kitty-temp-file'],
              medium: 't',
              imageId: 701,
            ),
            (
              name: 'disable-shm',
              allowTemp: true,
              allowShm: false,
              allowFile: true,
              casterFlags: ['--no-kitty-shm'],
              medium: 's',
              imageId: 702,
            ),
            (
              name: 'disable-file',
              allowTemp: true,
              allowShm: true,
              allowFile: false,
              casterFlags: ['--no-kitty-file'],
              medium: 'f',
              imageId: 703,
            ),
          ];

      for (final testCase in cases) {
        final rig = await _DualParityRig.start(
          id: 'optout-${testCase.name}',
          cols: 40,
          rows: 10,
          allowLocalKittyMedia: testCase.allowTemp,
          allowLocalKittyShm: testCase.allowShm,
          allowLocalKittyFiles: testCase.allowFile,
          extraCasterArgs: testCase.casterFlags,
        );
        try {
          final payloadB64 = switch (testCase.medium) {
            't' => tempB64,
            's' => shmB64,
            _ => fileB64,
          };
          final query =
              '\x1b_Ga=q,f=32,s=2,v=2,i=${testCase.imageId},t=${testCase.medium};$payloadB64\x1b\\';
          rig.emitBoth(query);

          final expectedReply =
              '\x1b_Gi=${testCase.imageId};EINVAL:unsupported transmission medium\x1b\\';
          await _waitUntilAsync(
            () =>
                rig.localBackend.joinedReplies.contains(expectedReply) &&
                rig.remotePty.joinedReplies.contains(expectedReply),
          );
          expect(
            rig.localBackend.joinedReplies,
            equals(expectedReply),
            reason: '${testCase.name}: local reply mismatch',
          );
          expect(
            rig.remotePty.joinedReplies,
            equals(expectedReply),
            reason: '${testCase.name}: remote reply mismatch',
          );
        } finally {
          await rig.dispose();
        }
      }

      // Combined opt-out of all three media at once.
      final allDisabledRig = await _DualParityRig.start(
        id: 'optout-all-media',
        cols: 40,
        rows: 10,
        allowLocalKittyMedia: false,
        allowLocalKittyShm: false,
        allowLocalKittyFiles: false,
        extraCasterArgs: const [
          '--no-kitty-temp-file',
          '--no-kitty-shm',
          '--no-kitty-file',
        ],
      );
      try {
        final allQuery =
            '\x1b_Ga=q,f=32,s=2,v=2,i=711,t=t;$tempB64\x1b\\'
            '\x1b_Ga=q,f=32,s=2,v=2,i=712,t=s;$shmB64\x1b\\'
            '\x1b_Ga=q,f=32,s=2,v=2,i=713,t=f;$fileB64\x1b\\';
        allDisabledRig.emitBoth(allQuery);

        const expectedAll =
            '\x1b_Gi=711;EINVAL:unsupported transmission medium\x1b\\'
            '\x1b_Gi=712;EINVAL:unsupported transmission medium\x1b\\'
            '\x1b_Gi=713;EINVAL:unsupported transmission medium\x1b\\';
        await _waitUntilAsync(
          () =>
              allDisabledRig.localBackend.joinedReplies == expectedAll &&
              allDisabledRig.remotePty.joinedReplies == expectedAll,
        );
        expect(allDisabledRig.localBackend.joinedReplies, equals(expectedAll));
        expect(allDisabledRig.remotePty.joinedReplies, equals(expectedAll));
      } finally {
        await allDisabledRig.dispose();
      }
    });
  });
}
