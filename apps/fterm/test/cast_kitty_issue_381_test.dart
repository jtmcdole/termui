import 'dart:async';
import 'dart:convert';
import 'dart:io'
    show Directory, File, Platform, ProcessSignal, ZLibEncoder, pid;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/workspace/fterm_pane_controller.dart';
import 'package:fterm/src/workspace/local_host_driver_io.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';
import 'package:path/path.dart' as p;
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_server/termui_cast_server.dart';
import 'package:termui_caster_cli/termui_caster_cli.dart';
import 'package:termui_flutter/termui_flutter.dart';
import 'package:termui_pty/termui_pty.dart';

final class _FakeRoutedPtyBackend implements RoutedPtyBackend {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCode = Completer<int>();

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  void emitText(String text) {
    if (!_output.isClosed) {
      _output.add(Uint8List.fromList(utf8.encode(text)));
    }
  }

  @override
  void write(Uint8List bytes) {}

  @override
  void resize(int cols, int rows, {int pixelWidth = 0, int pixelHeight = 0}) {}

  @override
  void kill() {
    if (!_exitCode.isCompleted) _exitCode.complete(0);
  }

  @override
  Future<void> dispose() async {
    kill();
    if (!_output.isClosed) await _output.close();
  }
}

final class _FakePtySession implements PtySession {
  final StreamController<Uint8List> _output =
      StreamController<Uint8List>.broadcast();
  final Completer<int> _exitCode = Completer<int>();
  final List<String> writtenReplies = <String>[];

  void emitAnsi(String payload) {
    if (!_output.isClosed) {
      _output.add(Uint8List.fromList(utf8.encode(payload)));
    }
  }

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

final class _RemoteViewer {
  final WsClientTransport transport;
  final CastClientRepository repo;
  final RemoteTerminalPort port;
  final FtermPaneController pane;

  _RemoteViewer({
    required this.transport,
    required this.repo,
    required this.port,
    required this.pane,
  });

  Future<void> dispose() async {
    await pane.dispose();
    await port.dispose();
    await repo.dispose();
    await transport.close();
  }
}

final class _CastKittyRig {
  final SessionId sessionId;
  final _FakeRoutedPtyBackend backend = _FakeRoutedPtyBackend();
  late final PtyRouter router;
  late final PtyRouterSession routerSession;
  late final TerminalPort localPort;
  late final SessionRegistry registry;
  late final WsRelayHandler relayHandler;
  late final CasterService caster;
  late final WsClientTransport transport;
  late final CastClientRepository repo;
  RemoteTerminalPort? _remotePort;
  late final FtermPaneController localPane;
  FtermPaneController? _remotePane;
  final List<_RemoteViewer> _extraViewers = <_RemoteViewer>[];
  final List<String> casterLogs = [];

  RemoteTerminalPort get remotePort => _remotePort!;
  FtermPaneController get remotePane => _remotePane!;

  _CastKittyRig._({required this.sessionId});

  static Future<_CastKittyRig> start({
    required String id,
    int cols = 60,
    int rows = 20,
    bool connectRemote = true,
  }) async {
    final rig = _CastKittyRig._(sessionId: SessionId(id));
    rig.router = PtyRouter();
    rig.routerSession = rig.router.createSession(
      id: id,
      backend: rig.backend,
      initialCols: cols,
      initialRows: rows,
    );
    rig.localPort = rig.routerSession.openPort(
      initialCols: cols,
      initialRows: rows,
    );
    rig.registry = SessionRegistry();
    rig.relayHandler = WsRelayHandler(
      registry: rig.registry,
      authenticator: TokenAuthenticator(
        casterToken: 'secret',
        clientToken: 'secret',
      ),
    );
    rig.caster = CasterService.fromRouterSession(
      config: CasterConfig(
        token: 'secret',
        sessionId: rig.sessionId,
        title: 'local-zsh',
        initialCols: cols,
        initialRows: rows,
        command: const ['zsh'],
      ),
      session: rig.routerSession,
      frameCoalesceInterval: const Duration(milliseconds: 5),
      onLog: rig.casterLogs.add,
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

    final resolver = TerminalColorResolver(
      theme: tui.TerminalColorTheme.termuiDark,
      settings: const TerminalThemeSettings(),
    );
    rig.localPane = FtermPaneController(
      paneId: 'local-$id',
      port: rig.localPort,
      colorResolver: resolver,
    )..setFocused(true);

    if (connectRemote) {
      await rig.connectRemote(cols: cols, rows: rows, resolver: resolver);
    }
    return rig;
  }

  Future<void> connectRemote({
    int cols = 60,
    int rows = 20,
    TerminalColorResolver? resolver,
  }) async {
    await repo.connect();
    final port = repo.openTerminalPort(
      sessionId,
      initialCols: cols,
      initialRows: rows,
    );
    _remotePort = port;
    _remotePane = FtermPaneController(
      paneId: 'remote-${sessionId.value}',
      port: port,
      colorResolver:
          resolver ??
          TerminalColorResolver(
            theme: tui.TerminalColorTheme.termuiDark,
            settings: const TerminalThemeSettings(),
          ),
      remoteSessionRef: (
        connectionId: migratedDefaultRelayConnectionId,
        sessionId: sessionId,
      ),
      resizeDebounce: Duration.zero,
    )..setFocused(true);
  }

  Future<_RemoteViewer> connectAdditionalRemote({
    required String paneId,
    int cols = 60,
    int rows = 20,
  }) async {
    final extraTransport = WsClientTransport(
      token: 'secret',
      channelFactory: () async {
        final pipe = StreamChannelController<Uint8List>();
        relayHandler.attachClientChannel(pipe.foreign);
        return pipe.local;
      },
    );
    final extraRepo = CastClientRepository(
      transport: extraTransport,
      enableReconnect: false,
    );
    await extraRepo.connect();
    final extraPort = extraRepo.openTerminalPort(
      sessionId,
      initialCols: cols,
      initialRows: rows,
    );
    final extraPane = FtermPaneController(
      paneId: paneId,
      port: extraPort,
      colorResolver: TerminalColorResolver(
        theme: tui.TerminalColorTheme.termuiDark,
        settings: const TerminalThemeSettings(),
      ),
      remoteSessionRef: (
        connectionId: migratedDefaultRelayConnectionId,
        sessionId: sessionId,
      ),
      resizeDebounce: Duration.zero,
    )..setFocused(true);
    final viewer = _RemoteViewer(
      transport: extraTransport,
      repo: extraRepo,
      port: extraPort,
      pane: extraPane,
    );
    _extraViewers.add(viewer);
    return viewer;
  }

  Future<void> dispose() async {
    for (final viewer in _extraViewers) {
      await viewer.dispose();
    }
    _extraViewers.clear();
    await _remotePane?.dispose();
    await _remotePort?.dispose();
    await localPane.dispose();
    await repo.dispose();
    await transport.close();
    await caster.stop(killPty: true);
    await registry.close();
    await localPort.dispose();
    await router.dispose();
  }
}

Future<T> _runRealAsync<T>(WidgetTester tester, Future<T> Function() fn) async {
  late T result;
  await tester.runAsync(() async {
    result = await Zone.root.run(fn);
  });
  return result;
}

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

String _buildSolidRgbZlibIcat({
  required int pixelWidth,
  required int pixelHeight,
  required int r,
  required int g,
  required int b,
  required int gridCols,
  required int gridRows,
  int? imageId,
}) {
  final rgb = Uint8List(pixelWidth * pixelHeight * 3);
  for (var i = 0; i < rgb.length; i += 3) {
    rgb[i] = r;
    rgb[i + 1] = g;
    rgb[i + 2] = b;
  }
  final compressed = ZLibEncoder(level: 1).convert(rgb);
  final idParam = imageId == null ? '' : 'i=$imageId,';
  return _encodeKittyChunkedTransmit(
    headerParams:
        '${idParam}a=T,f=24,o=z,s=$pixelWidth,v=$pixelHeight,c=$gridCols,r=$gridRows,q=2',
    payloadBytes: compressed,
  );
}

String _buildNoisyRgbZlibIcat({
  required int pixelWidth,
  required int pixelHeight,
  required int gridCols,
  required int gridRows,
}) {
  final rgb = _generateNoisyBytes(pixelWidth * pixelHeight * 3, stride: 3);
  final compressed = ZLibEncoder(level: 1).convert(rgb);
  return _encodeKittyChunkedTransmit(
    headerParams:
        'a=T,f=24,o=z,s=$pixelWidth,v=$pixelHeight,c=$gridCols,r=$gridRows,q=2',
    payloadBytes: compressed,
  );
}

Uint8List _generateNoisyBytes(int length, {required int stride}) {
  final bytes = Uint8List(length);
  var state = 0x9E3779B9;
  for (var i = 0; i < length; i++) {
    if (stride == 4 && (i & 3) == 3) {
      bytes[i] = 255;
      continue;
    }
    state = (state * 1664525 + 1013904223) & 0xFFFFFFFF;
    bytes[i] = (state >> 16) & 0xFF;
  }
  return bytes;
}

Future<Uint8List> _createNoisyPng(int width, int height) async {
  final rgba = _generateNoisyBytes(width * height * 4, stride: 4);
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  final img = await completer.future;
  try {
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    return bd!.buffer.asUint8List();
  } finally {
    img.dispose();
  }
}

const int _kttyVisualAnimatedImageId = 0x004B05;

Uint8List _buildSolidRgbaBytes({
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

Uint8List _buildSplitRgbaBytes({
  required int width,
  required int height,
  required (int r, int g, int b) firstHalf,
  required (int r, int g, int b) secondHalf,
  required bool horizontalSplit,
}) {
  final rgba = Uint8List(width * height * 4);
  final midX = width ~/ 2;
  final midY = height ~/ 2;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final useSecond = horizontalSplit ? y >= midY : x >= midX;
      final (r, g, b) = useSecond ? secondHalf : firstHalf;
      final idx = (y * width + x) * 4;
      rgba[idx] = r;
      rgba[idx + 1] = g;
      rgba[idx + 2] = b;
      rgba[idx + 3] = 255;
    }
  }
  return rgba;
}

String _buildKttyProbeAnimatedTileCommands({
  required int imageId,
  required int frameGapMs,
  required (int r, int g, int b) frame1Rgb,
  required (int r, int g, int b) frame2Rgb,
  int pixelWidth = 144,
  int pixelHeight = 96,
  int gridCols = 12,
  int gridRows = 4,
}) {
  final frame1Zlib = ZLibEncoder(level: 1).convert(
    _buildSolidRgbaBytes(
      width: pixelWidth,
      height: pixelHeight,
      r: frame1Rgb.$1,
      g: frame1Rgb.$2,
      b: frame1Rgb.$3,
    ),
  );
  final frame2Zlib = ZLibEncoder(level: 1).convert(
    _buildSolidRgbaBytes(
      width: pixelWidth,
      height: pixelHeight,
      r: frame2Rgb.$1,
      g: frame2Rgb.$2,
      b: frame2Rgb.$3,
    ),
  );
  final sb = StringBuffer()
    ..write(
      _encodeKittyChunkedTransmit(
        headerParams:
            'a=T,i=$imageId,f=32,o=z,s=$pixelWidth,v=$pixelHeight,'
            'c=$gridCols,r=$gridRows,q=2',
        payloadBytes: frame1Zlib,
      ),
    )
    ..write(
      _encodeKittyChunkedTransmit(
        headerParams:
            'a=f,i=$imageId,s=$pixelWidth,v=$pixelHeight,'
            'f=32,o=z,z=$frameGapMs,q=2',
        payloadBytes: frame2Zlib,
      ),
    )
    ..write('\x1b_Ga=a,i=$imageId,r=1,z=$frameGapMs,s=3,v=1,q=2\x1b\\');
  return '$sb';
}

Future<void> _mountRemoteSurface(
  WidgetTester tester,
  _CastKittyRig rig,
  GlyphAtlasController atlas,
) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: 600,
        height: 400,
        child: TerminalSurface(
          atlasController: atlas,
          bufferProvider: rig.remotePane.readDisplayBuffer,
          bufferListenable: rig.remotePane.bufferListenable,
          cursorPositionProvider: rig.remotePane.readCursorPosition,
        ),
      ),
    ),
  );
  await _pumpAndWaitAsync(tester, cycles: 8);
}

Future<void> _pumpAndWaitAsync(WidgetTester tester, {int cycles = 12}) async {
  for (var i = 0; i < cycles; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _waitUntilCondition(
  WidgetTester tester,
  bool Function() predicate,
) async {
  for (var i = 0; i < 120 && !predicate(); i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump(const Duration(milliseconds: 20));
  }
}

bool _hasAllKittyImagesRegistered(tui.Buffer buf, int minCells) {
  final cells = _collectKittyCells(buf);
  if (cells.length < minCells) return false;
  for (final cell in cells) {
    if (buf.lookupKittyImage(cell.cellX, cell.cellY, cell.imageId) == null) {
      return false;
    }
  }
  return true;
}

Future<int> _countMatchingPixels(
  WidgetTester tester, {
  required int r,
  required int g,
  required int b,
  Finder? surfaceFinder,
}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.descendant(
      of: surfaceFinder ?? find.byType(TerminalSurface),
      matching: find.byType(RepaintBoundary),
    ),
  );
  if (boundary.debugNeedsPaint) {
    await tester.pump();
  }
  late Uint8List rgba;
  await tester.runAsync(() async {
    final img = await boundary.toImage(pixelRatio: 1.0);
    try {
      final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      rgba = bd!.buffer.asUint8List();
    } finally {
      img.dispose();
    }
  });
  var matches = 0;
  for (var i = 0; i < rgba.length; i += 4) {
    final dr = (rgba[i] - r).abs();
    final dg = (rgba[i + 1] - g).abs();
    final db = (rgba[i + 2] - b).abs();
    if (dr <= 15 && dg <= 15 && db <= 15 && rgba[i + 3] > 200) {
      matches++;
    }
  }
  return matches;
}

List<({int cellX, int cellY, int imageId})> _collectKittyCells(tui.Buffer buf) {
  final cells = <({int cellX, int cellY, int imageId})>[];
  for (var y = 0; y < buf.height; y++) {
    for (var x = 0; x < buf.width; x++) {
      final mods = buf.getModifiers(x, y);
      if (!tui.Modifier.has(mods, tui.Modifier.kittyPlaceholder)) continue;
      final ch = buf.getCharacter(x, y);
      final id = tui.extractKittyCellImageId(ch, buf.getForeground(x, y));
      cells.add((cellX: x, cellY: y, imageId: id));
    }
  }
  return cells;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    tui.FocusManager.instance.setPrimaryFocus(null);
  });

  group('Issue #381 Kitty images over fterm cast', () {
    testWidgets(
      'casts two 1200x900 f=24 o=z kitten icat images instead of rendering blank placeholder rows',
      (tester) async {
        final rig = await _runRealAsync(
          tester,
          () => _CastKittyRig.start(id: 'repro-1200x900'),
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
        await _mountRemoteSurface(tester, rig, atlas);

        // 1. Send 1200x900 f=24,o=z (~9 KB compressed -> 4.32 MB inflated RGBA) with i=77.
        await _runRealAsync(tester, () async {
          rig.backend.emitText(
            _buildSolidRgbZlibIcat(
              pixelWidth: 1200,
              pixelHeight: 900,
              r: 20,
              g: 220,
              b: 40,
              gridCols: 12,
              gridRows: 5,
              imageId: 77,
            ),
          );
        });
        await _waitUntilCondition(
          tester,
          () => _hasAllKittyImagesRegistered(rig.remotePane.displayBuffer, 60),
        );
        await _pumpAndWaitAsync(tester, cycles: 2);

        // Local pane displays the image cleanly.
        final localCells1 = _collectKittyCells(rig.localPane.displayBuffer);
        expect(localCells1, hasLength(60));
        expect(
          rig.localPane.displayBuffer.lookupKittyImage(
            localCells1.first.cellX,
            localCells1.first.cellY,
            localCells1.first.imageId,
          ),
          isNotNull,
        );

        // Remote pane received the 60 U+10EEEE cells and must also display green pixels.
        final remoteCells1 = _collectKittyCells(rig.remotePane.displayBuffer);
        expect(remoteCells1, hasLength(60));
        expect(
          rig.remotePane.displayBuffer.lookupKittyImage(
            remoteCells1.first.cellX,
            remoteCells1.first.cellY,
            remoteCells1.first.imageId,
          ),
          isNotNull,
          reason: 'Remote image missing (${rig.casterLogs})',
        );
        expect(
          await _countMatchingPixels(tester, r: 20, g: 220, b: 40),
          greaterThan(50),
        );

        // 2. Send a second 1200x900 image; remote must render it rather than adding more blank lines.
        await _runRealAsync(tester, () async {
          rig.backend.emitText(
            '\r\n${_buildSolidRgbZlibIcat(pixelWidth: 1200, pixelHeight: 900, r: 30, g: 80, b: 240, gridCols: 12, gridRows: 5)}',
          );
        });
        await _waitUntilCondition(
          tester,
          () => _hasAllKittyImagesRegistered(rig.remotePane.displayBuffer, 120),
        );
        await _pumpAndWaitAsync(tester, cycles: 2);

        final remoteCells2 = _collectKittyCells(rig.remotePane.displayBuffer);
        expect(remoteCells2, hasLength(120));
        expect(
          rig.remotePane.displayBuffer.lookupKittyImage(
            remoteCells2.last.cellX,
            remoteCells2.last.cellY,
            remoteCells2.last.imageId,
          ),
          isNotNull,
        );
        expect(
          await _countMatchingPixels(tester, r: 30, g: 80, b: 240),
          greaterThan(50),
        );

        // 3. ABA delete + re-upload of >4 MiB i=77 (same dims, version=0) in one coalesce window
        // must replace the remote green image with yellow rather than silently keeping stale pixels.
        await _runRealAsync(tester, () async {
          rig.backend.emitText(
            '\x1b_Ga=d,d=I,i=77,q=2\x1b\\'
            '\r\n${_buildSolidRgbZlibIcat(pixelWidth: 1200, pixelHeight: 900, r: 240, g: 220, b: 20, gridCols: 12, gridRows: 5, imageId: 77)}',
          );
        });
        await _waitUntilCondition(tester, () {
          final img = rig.remotePane.displayBuffer.lookupKittyImage(0, 0, 77);
          return img != null &&
              img.rgbaPixels.isNotEmpty &&
              img.rgbaPixels[0] == 240 &&
              _hasAllKittyImagesRegistered(rig.remotePane.displayBuffer, 120);
        });
        await _pumpAndWaitAsync(tester, cycles: 2);
        expect(
          await _countMatchingPixels(tester, r: 240, g: 220, b: 20),
          greaterThan(50),
        );
      },
    );

    testWidgets(
      'casts high-entropy 1600x1200 f=24 o=z image (>4 MiB even when compressed) within 4.19 MP limit',
      (tester) async {
        final rig = await _runRealAsync(
          tester,
          () => _CastKittyRig.start(id: 'repro-1600x1200-noisy'),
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
        await _mountRemoteSurface(tester, rig, atlas);

        await _runRealAsync(tester, () async {
          rig.backend.emitText(
            _buildNoisyRgbZlibIcat(
              pixelWidth: 1600,
              pixelHeight: 1200,
              gridCols: 10,
              gridRows: 4,
            ),
          );
        });
        await _waitUntilCondition(
          tester,
          () => _hasAllKittyImagesRegistered(rig.remotePane.displayBuffer, 40),
        );
        await _pumpAndWaitAsync(tester, cycles: 2);

        final localCells = _collectKittyCells(rig.localPane.displayBuffer);
        expect(localCells, hasLength(40));
        expect(
          rig.localPane.displayBuffer.lookupKittyImage(
            localCells.first.cellX,
            localCells.first.cellY,
            localCells.first.imageId,
          ),
          isNotNull,
        );

        final remoteCells = _collectKittyCells(rig.remotePane.displayBuffer);
        expect(remoteCells, hasLength(40));
        expect(
          rig.remotePane.displayBuffer.lookupKittyImage(
            remoteCells.first.cellX,
            remoteCells.first.cellY,
            remoteCells.first.imageId,
          ),
          isNotNull,
          reason: 'Remote noisy 1600x1200 image missing (${rig.casterLogs})',
        );
      },
    );

    testWidgets(
      'casts >4 MiB f=100 PNG image within 4.19 MP limit instead of leaving blank placeholder cells',
      (tester) async {
        final rig = await _runRealAsync(
          tester,
          () => _CastKittyRig.start(id: 'repro-large-png'),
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
        await _mountRemoteSurface(tester, rig, atlas);

        late Uint8List pngBytes;
        await tester.runAsync(() async {
          pngBytes = await _createNoisyPng(1500, 1000);
        });
        expect(pngBytes.length, greaterThan(BufferFrameCodec.maxFrameBytes));

        await _runRealAsync(tester, () async {
          rig.backend.emitText(
            _encodeKittyChunkedTransmit(
              headerParams: 'a=T,f=100,s=1500,v=1000,c=8,r=4,q=2',
              payloadBytes: pngBytes,
            ),
          );
        });
        await _waitUntilCondition(
          tester,
          () => _hasAllKittyImagesRegistered(rig.remotePane.displayBuffer, 32),
        );
        await _pumpAndWaitAsync(tester, cycles: 2);

        final localCells = _collectKittyCells(rig.localPane.displayBuffer);
        expect(localCells, hasLength(32));
        expect(
          rig.localPane.displayBuffer.lookupKittyImage(
            localCells.first.cellX,
            localCells.first.cellY,
            localCells.first.imageId,
          ),
          isNotNull,
        );

        final remoteCells = _collectKittyCells(rig.remotePane.displayBuffer);
        expect(remoteCells, hasLength(32));
        expect(
          rig.remotePane.displayBuffer.lookupKittyImage(
            remoteCells.first.cellX,
            remoteCells.first.cellY,
            remoteCells.first.imageId,
          ),
          isNotNull,
          reason: 'Remote >4 MiB PNG missing (${rig.casterLogs})',
        );
      },
    );

    testWidgets(
      'late-joining remote tab receives pre-existing 1200x900 Kitty image via keyframe + KittyImageChunkFrames and renders green pixels on TerminalSurface',
      (tester) async {
        final rig = await _runRealAsync(
          tester,
          () => _CastKittyRig.start(
            id: 'repro-late-1200x900',
            connectRemote: false,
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

        // Emit 1200x900 image locally BEFORE any remote viewer connects.
        await _runRealAsync(tester, () async {
          rig.backend.emitText(
            _buildSolidRgbZlibIcat(
              pixelWidth: 1200,
              pixelHeight: 900,
              r: 20,
              g: 220,
              b: 40,
              gridCols: 12,
              gridRows: 5,
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 40));
          await rig.connectRemote();
        });
        await _mountRemoteSurface(tester, rig, atlas);
        await _waitUntilCondition(
          tester,
          () => _hasAllKittyImagesRegistered(rig.remotePane.displayBuffer, 60),
        );
        await _pumpAndWaitAsync(tester, cycles: 2);

        final remoteCells = _collectKittyCells(rig.remotePane.displayBuffer);
        expect(remoteCells, hasLength(60));
        expect(
          rig.remotePane.displayBuffer.lookupKittyImage(
            remoteCells.first.cellX,
            remoteCells.first.cellY,
            remoteCells.first.imageId,
          ),
          isNotNull,
        );
        expect(
          await _countMatchingPixels(tester, r: 20, g: 220, b: 40),
          greaterThan(50),
        );
      },
    );

    test('IoLocalHostDriver.logShareDiagnostic logs caster skips/errors to stderr outside FLUTTER_TEST', () {
      final logged = StringBuffer();
      IoLocalHostDriver.logShareDiagnostic(
        'Skipping Kitty image id=1 (99 wire bytes)',
        environment: const {},
        sink: logged,
      );
      IoLocalHostDriver.logShareDiagnostic(
        'Server error (internal): boom',
        environment: const {},
        sink: logged,
      );
      IoLocalHostDriver.logShareDiagnostic(
        'Outbound frame queue overflow (64 frames, 1024 bytes)',
        environment: const {},
        sink: logged,
      );
      IoLocalHostDriver.logShareDiagnostic(
        'File upload error: bad sha256',
        environment: const {},
        sink: logged,
      );
      IoLocalHostDriver.logShareDiagnostic(
        'Aborted stalled file upload after idle timeout',
        environment: const {},
        sink: logged,
      );
      IoLocalHostDriver.logShareDiagnostic(
        'Registered session "s" on ws://127.0.0.1',
        environment: const {},
        sink: logged,
      );
      IoLocalHostDriver.logShareDiagnostic(
        'Skipping Kitty image id=2 (suppressed in test)',
        environment: const {'FLUTTER_TEST': 'true'},
        sink: logged,
      );
      expect('$logged', contains('[fterm cast] Skipping Kitty image id=1'));
      expect('$logged', contains('[fterm cast] Server error (internal): boom'));
      expect('$logged', contains('[fterm cast] Outbound frame queue overflow'));
      expect('$logged', contains('[fterm cast] File upload error: bad sha256'));
      expect('$logged', contains('[fterm cast] Aborted stalled file upload'));
      expect('$logged', isNot(contains('Registered session')));
      expect('$logged', isNot(contains('suppressed in test')));
    });
  });

  group('Cast Kitty v10 parity (animations, placements, and local media)', () {
    testWidgets(
      'ktty_probe 2-frame animated tile activates TerminalSurface timer, transitions pixels, survives viewer resize, and hydrates a late-joining second pane without disrupting the first',
      (tester) async {
        final rig = await _runRealAsync(
          tester,
          () => _CastKittyRig.start(id: 'kitty-anim-e2e'),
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

        final surfaceKey1 = GlobalKey<TerminalSurfaceState>();
        final surfaceKey2 = GlobalKey<TerminalSurfaceState>();
        FtermPaneController? secondPane;

        Widget buildSurfaces() => Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: [
              SizedBox(
                width: 400,
                height: 300,
                child: TerminalSurface(
                  key: surfaceKey1,
                  atlasController: atlas,
                  bufferProvider: rig.remotePane.readDisplayBuffer,
                  bufferListenable: rig.remotePane.bufferListenable,
                  cursorPositionProvider: rig.remotePane.readCursorPosition,
                ),
              ),
              if (secondPane != null)
                SizedBox(
                  width: 400,
                  height: 300,
                  child: TerminalSurface(
                    key: surfaceKey2,
                    atlasController: atlas,
                    bufferProvider: secondPane.readDisplayBuffer,
                    bufferListenable: secondPane.bufferListenable,
                    cursorPositionProvider: secondPane.readCursorPosition,
                  ),
                ),
            ],
          ),
        );

        await tester.pumpWidget(buildSurfaces());
        await _pumpAndWaitAsync(tester, cycles: 6);

        // 1. Upload ktty_probe 2-frame animated tile (green -> magenta, 200ms gap).
        const frame1Rgb = (20, 220, 40);
        const frame2Rgb = (230, 30, 180);
        await _runRealAsync(tester, () async {
          rig.backend.emitText(
            _buildKttyProbeAnimatedTileCommands(
              imageId: _kttyVisualAnimatedImageId,
              frameGapMs: 200,
              frame1Rgb: frame1Rgb,
              frame2Rgb: frame2Rgb,
            ),
          );
        });

        tui.KittyImageRegistry reg1() =>
            rig.remotePane.displayBuffer.lookupKittyRegistry(0, 0);

        await _waitUntilCondition(tester, () {
          final anim = reg1().lookupAnimation(_kttyVisualAnimatedImageId);
          return anim != null &&
              anim.frames.length == 2 &&
              anim.playback == tui.KittyAnimationPlayback.running &&
              _hasAllKittyImagesRegistered(rig.remotePane.displayBuffer, 48);
        });
        await _pumpAndWaitAsync(tester, cycles: 2);

        expect(
          surfaceKey1.currentState!.debugIsKittyAnimationTimerActive,
          isTrue,
          reason: 'Remote TerminalSurface animation timer must activate',
        );

        // Verify visible frame-1 -> frame-2 (or frame-2 -> frame-1) pixel transition on timer advance.
        final initialGreen = await _countMatchingPixels(
          tester,
          r: frame1Rgb.$1,
          g: frame1Rgb.$2,
          b: frame1Rgb.$3,
          surfaceFinder: find.byKey(surfaceKey1),
        );
        final initialMagenta = await _countMatchingPixels(
          tester,
          r: frame2Rgb.$1,
          g: frame2Rgb.$2,
          b: frame2Rgb.$3,
          surfaceFinder: find.byKey(surfaceKey1),
        );
        final startedOnFrame1 = initialGreen > 50;
        expect(
          startedOnFrame1 || initialMagenta > 50,
          isTrue,
          reason:
              'Expected animated tile to render frame 1 or frame 2 pixels (green=$initialGreen, magenta=$initialMagenta)',
        );

        final targetRgb = startedOnFrame1 ? frame2Rgb : frame1Rgb;
        var transitionedPixels = 0;
        for (var step = 0; step < 25; step++) {
          await tester.pump(const Duration(milliseconds: 20));
          transitionedPixels = await _countMatchingPixels(
            tester,
            r: targetRgb.$1,
            g: targetRgb.$2,
            b: targetRgb.$3,
            surfaceFinder: find.byKey(surfaceKey1),
          );
          if (transitionedPixels > 50) break;
        }
        expect(
          transitionedPixels,
          greaterThan(50),
          reason: 'Expected rendered pixels to visibly transition to the alternate animation frame on timer advance',
        );

        // 2. Survive a viewer resize snapshot (shrink below localPort's 60x20
        //    so PtyRouterSession actually resizes to 52x18).
        await _runRealAsync(tester, () async {
          rig.remotePane.updateViewportSize(52, 18, 8.0, 16.0);
        });
        await _waitUntilCondition(tester, () {
          final buf = rig.remotePane.displayBuffer;
          final anim = buf
              .lookupKittyRegistry(0, 0)
              .lookupAnimation(_kttyVisualAnimatedImageId);
          return buf.width == 52 &&
              buf.height == 18 &&
              anim != null &&
              anim.frames.length == 2 &&
              anim.playback == tui.KittyAnimationPlayback.running;
        });
        await _pumpAndWaitAsync(tester, cycles: 2);
        expect(rig.remotePane.displayBuffer.width, equals(52));
        expect(rig.remotePane.displayBuffer.height, equals(18));

        expect(
          surfaceKey1.currentState!.debugIsKittyAnimationTimerActive,
          isTrue,
          reason: 'Animation timer must stay active after viewer resize',
        );
        final postResizeGreen = await _countMatchingPixels(
          tester,
          r: frame1Rgb.$1,
          g: frame1Rgb.$2,
          b: frame1Rgb.$3,
          surfaceFinder: find.byKey(surfaceKey1),
        );
        final postResizeMagenta = await _countMatchingPixels(
          tester,
          r: frame2Rgb.$1,
          g: frame2Rgb.$2,
          b: frame2Rgb.$3,
          surfaceFinder: find.byKey(surfaceKey1),
        );
        expect(
          postResizeGreen > 50 || postResizeMagenta > 50,
          isTrue,
          reason: 'Animated tile must still render after viewer resize',
        );

        // 3. Hydrate a late-joining second remote pane without disrupting the first.
        final anim1BeforeJoin = reg1().lookupAnimation(
          _kttyVisualAnimatedImageId,
        )!;
        for (var i = 0; i < 30 && anim1BeforeJoin.completedLoops < 1; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        final loopsBeforeJoin = anim1BeforeJoin.completedLoops;
        expect(loopsBeforeJoin, greaterThanOrEqualTo(1));

        final viewer2 = await _runRealAsync(
          tester,
          () => rig.connectAdditionalRemote(
            paneId: 'remote-late-joiner',
            cols: 52,
            rows: 18,
          ),
        );
        secondPane = viewer2.pane;
        await tester.pumpWidget(buildSurfaces());

        await _waitUntilCondition(tester, () {
          final anim2 = viewer2.pane.displayBuffer
              .lookupKittyRegistry(0, 0)
              .lookupAnimation(_kttyVisualAnimatedImageId);
          return anim2 != null &&
              anim2.frames.length == 2 &&
              anim2.playback == tui.KittyAnimationPlayback.running &&
              _hasAllKittyImagesRegistered(viewer2.pane.displayBuffer, 48);
        });
        await _pumpAndWaitAsync(tester, cycles: 2);

        // Viewer 1 stays active and undisrupted (same animation instance and loop progress).
        final anim1AfterJoin = reg1().lookupAnimation(
          _kttyVisualAnimatedImageId,
        );
        expect(anim1AfterJoin, isNotNull);
        expect(identical(anim1AfterJoin, anim1BeforeJoin), isTrue);
        expect(anim1AfterJoin!.frames, hasLength(2));
        expect(
          anim1AfterJoin.playback,
          equals(tui.KittyAnimationPlayback.running),
        );
        expect(
          anim1AfterJoin.completedLoops,
          greaterThanOrEqualTo(loopsBeforeJoin),
        );
        expect(
          surfaceKey1.currentState!.debugIsKittyAnimationTimerActive,
          isTrue,
        );

        // Viewer 2 hydrated with active timer and renders animated pixels.
        expect(
          surfaceKey2.currentState!.debugIsKittyAnimationTimerActive,
          isTrue,
          reason: 'Late-joining second remote surface must activate timer',
        );
        final v2Green = await _countMatchingPixels(
          tester,
          r: frame1Rgb.$1,
          g: frame1Rgb.$2,
          b: frame1Rgb.$3,
          surfaceFinder: find.byKey(surfaceKey2),
        );
        final v2Magenta = await _countMatchingPixels(
          tester,
          r: frame2Rgb.$1,
          g: frame2Rgb.$2,
          b: frame2Rgb.$3,
          surfaceFinder: find.byKey(surfaceKey2),
        );
        expect(
          v2Green > 50 || v2Magenta > 50,
          isTrue,
          reason:
              'Late-joining second remote surface must render animated tile (green=$v2Green, magenta=$v2Magenta)',
        );
      },
    );

    testWidgets(
      'cropped, z-indexed, and relative KittyPlacements sync and render on both primary screen and alt-screen in a remote casted pane',
      (tester) async {
        final rig = await _runRealAsync(
          tester,
          () => _CastKittyRig.start(id: 'kitty-placements-e2e'),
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
        await _mountRemoteSurface(tester, rig, atlas);

        // Primary-screen images:
        // i=101: 16x16 left half red (230,30,30), right half blue (30,90,230).
        // i=102: 8x8 solid green (20,220,40).
        final primaryParentZlib = ZLibEncoder(level: 1).convert(
          _buildSplitRgbaBytes(
            width: 16,
            height: 16,
            firstHalf: (230, 30, 30),
            secondHalf: (30, 90, 230),
            horizontalSplit: false,
          ),
        );
        final primaryChildZlib = ZLibEncoder(level: 1).convert(
          _buildSolidRgbaBytes(width: 8, height: 8, r: 20, g: 220, b: 40),
        );

        await _runRealAsync(tester, () async {
          rig.backend.emitText(
            '\x1b[1;1H'
            '${_encodeKittyChunkedTransmit(headerParams: 'a=t,i=101,f=32,o=z,s=16,v=16,q=2', payloadBytes: primaryParentZlib)}'
            '${_encodeKittyChunkedTransmit(headerParams: 'a=t,i=102,f=32,o=z,s=8,v=8,q=2', payloadBytes: primaryChildZlib)}'
            '\x1b_Ga=p,i=101,p=1,x=8,y=0,w=8,h=16,c=6,r=3,z=-1,C=1,q=2\x1b\\'
            '\x1b_Ga=p,i=102,p=2,P=101,Q=1,H=8,V=1,c=4,r=2,z=2,C=1,q=2\x1b\\',
          );
        });

        tui.KittyImageRegistry remoteRegistry() =>
            rig.remotePane.displayBuffer.lookupKittyRegistry(0, 0);

        await _waitUntilCondition(tester, () {
          final reg = remoteRegistry();
          return reg.lookupImage(101) != null &&
              reg.lookupImage(102) != null &&
              reg.lookupPlacement(101, 1) != null &&
              reg.lookupPlacement(102, 2) != null;
        });
        await _pumpAndWaitAsync(tester, cycles: 2);

        final regPrimary = remoteRegistry();
        expect(regPrimary.activeAltScreen, isFalse);

        final p1 = regPrimary.lookupPlacement(101, 1)!;
        expect(p1.isAltScreen, isFalse);
        expect(p1.srcX, equals(8));
        expect(p1.srcY, equals(0));
        expect(p1.srcWidth, equals(8));
        expect(p1.srcHeight, equals(16));
        expect(p1.zIndex, equals(-1));

        final p2 = regPrimary.lookupPlacement(102, 2)!;
        expect(p2.isAltScreen, isFalse);
        expect(p2.parentImageId, equals(101));
        expect(p2.parentPlacementId, equals(1));
        expect(p2.relCols, equals(8));
        expect(p2.relRows, equals(1));
        expect(p2.zIndex, equals(2));

        // Cropped blue right half renders; uncropped red left half does not.
        expect(
          await _countMatchingPixels(tester, r: 30, g: 90, b: 230),
          greaterThan(50),
        );
        expect(
          await _countMatchingPixels(tester, r: 230, g: 30, b: 30),
          equals(0),
        );
        // Relative green child placement renders.
        expect(
          await _countMatchingPixels(tester, r: 20, g: 220, b: 40),
          greaterThan(50),
        );

        // Switch to alt-screen and place cropped + z-indexed + relative placements there.
        // i=103: 16x16 top half yellow (240,220,20), bottom half cyan (20,210,230).
        // i=104: 8x8 solid orange (240,130,20).
        final altParentZlib = ZLibEncoder(level: 1).convert(
          _buildSplitRgbaBytes(
            width: 16,
            height: 16,
            firstHalf: (240, 220, 20),
            secondHalf: (20, 210, 230),
            horizontalSplit: true,
          ),
        );
        final altChildZlib = ZLibEncoder(level: 1).convert(
          _buildSolidRgbaBytes(width: 8, height: 8, r: 240, g: 130, b: 20),
        );

        await _runRealAsync(tester, () async {
          rig.backend.emitText(
            '\x1b[?1049h\x1b[1;1H'
            '${_encodeKittyChunkedTransmit(headerParams: 'a=t,i=103,f=32,o=z,s=16,v=16,q=2', payloadBytes: altParentZlib)}'
            '${_encodeKittyChunkedTransmit(headerParams: 'a=t,i=104,f=32,o=z,s=8,v=8,q=2', payloadBytes: altChildZlib)}'
            '\x1b_Ga=p,i=103,p=10,x=0,y=8,w=16,h=8,c=6,r=3,z=-1,C=1,q=2\x1b\\'
            '\x1b_Ga=p,i=104,p=11,P=103,Q=10,H=7,V=1,c=4,r=2,z=3,C=1,q=2\x1b\\',
          );
        });

        await _waitUntilCondition(tester, () {
          final reg = remoteRegistry();
          return reg.activeAltScreen &&
              reg.lookupImage(103) != null &&
              reg.lookupImage(104) != null &&
              reg.lookupPlacement(103, 10) != null &&
              reg.lookupPlacement(104, 11) != null;
        });
        await _pumpAndWaitAsync(tester, cycles: 2);

        final regAlt = remoteRegistry();
        expect(regAlt.activeAltScreen, isTrue);

        final p10 = regAlt.lookupPlacement(103, 10)!;
        expect(p10.isAltScreen, isTrue);
        expect(p10.srcX, equals(0));
        expect(p10.srcY, equals(8));
        expect(p10.srcWidth, equals(16));
        expect(p10.srcHeight, equals(8));
        expect(p10.zIndex, equals(-1));

        final p11 = regAlt.lookupPlacement(104, 11)!;
        expect(p11.isAltScreen, isTrue);
        expect(p11.parentImageId, equals(103));
        expect(p11.parentPlacementId, equals(10));
        expect(p11.relCols, equals(7));
        expect(p11.relRows, equals(1));
        expect(p11.zIndex, equals(3));

        // Alt-screen cropped cyan and relative orange render; yellow crop and primary placements do not.
        expect(
          await _countMatchingPixels(tester, r: 20, g: 210, b: 230),
          greaterThan(50),
        );
        expect(
          await _countMatchingPixels(tester, r: 240, g: 220, b: 20),
          equals(0),
        );
        expect(
          await _countMatchingPixels(tester, r: 240, g: 130, b: 20),
          greaterThan(50),
        );
        expect(
          await _countMatchingPixels(tester, r: 30, g: 90, b: 230),
          equals(0),
        );
        expect(
          await _countMatchingPixels(tester, r: 20, g: 220, b: 40),
          equals(0),
        );

        // Return to primary screen: primary placements return and alt-screen placements hide.
        await _runRealAsync(tester, () async {
          rig.backend.emitText('\x1b[?1049l');
        });
        await _waitUntilCondition(
          tester,
          () => !remoteRegistry().activeAltScreen,
        );
        await _pumpAndWaitAsync(tester, cycles: 2);

        expect(
          await _countMatchingPixels(tester, r: 30, g: 90, b: 230),
          greaterThan(50),
        );
        expect(
          await _countMatchingPixels(tester, r: 20, g: 220, b: 40),
          greaterThan(50),
        );
        expect(
          await _countMatchingPixels(tester, r: 20, g: 210, b: 230),
          equals(0),
        );
      },
    );

    test('standalone CasterService defaults answer t=t, t=s, and t=f a=q probes with OK while --no-kitty-file rejects t=f', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'fterm_caster_kitty_probe_',
      );
      final rgba = Uint8List.fromList(const [10, 20, 30, 255]);
      final tempProbeFile = File(
        p.join(
          Directory.systemTemp.path,
          'tty-graphics-protocol-caster-e2e-$pid.rgba',
        ),
      )..writeAsBytesSync(rgba);
      final regularProbeFile = File(
        p.join(tempDir.path, 'caster-regular-probe.rgba'),
      )..writeAsBytesSync(rgba);
      final hasLinuxShm =
          Platform.isLinux && Directory('/dev/shm').existsSync();
      final shmName = '/termui-cast-e2e-probe-$pid';
      final shmProbeFile = hasLinuxShm
          ? (File('/dev/shm/termui-cast-e2e-probe-$pid')
              ..writeAsBytesSync(rgba))
          : null;
      addTearDown(() {
        if (tempProbeFile.existsSync()) tempProbeFile.deleteSync();
        if (shmProbeFile != null && shmProbeFile.existsSync()) {
          shmProbeFile.deleteSync();
        }
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final tmpB64 = base64Encode(utf8.encode(tempProbeFile.path));
      final fileB64 = base64Encode(utf8.encode(regularProbeFile.path));
      final shmB64 = base64Encode(utf8.encode(shmName));

      Future<String> runProbes({
        required List<String> args,
        required String probeSequence,
        required String waitForSubstring,
      }) async {
        final config = CasterConfig.fromArgs(args)!;
        final registry = SessionRegistry();
        final relay = WsRelayHandler(
          registry: registry,
          authenticator: TokenAuthenticator(
            casterToken: 'secret',
            clientToken: 'secret',
          ),
        );
        final pty = _FakePtySession();
        final caster = CasterService(
          config: config,
          pty: pty,
          frameCoalesceInterval: const Duration(milliseconds: 5),
          channelOpener: () async {
            final pipe = StreamChannelController<Uint8List>();
            relay.attachCasterChannel(pipe.foreign);
            return pipe.local;
          },
        );
        try {
          await caster.start();
          pty.emitAnsi(probeSequence);
          for (
            var i = 0;
            i < 50 && !pty.writtenReplies.join().contains(waitForSubstring);
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          return pty.writtenReplies.join();
        } finally {
          await caster.stop(killPty: true);
          await registry.close();
        }
      }

      // 1. Default CasterConfig enables t=t, t=s, and t=f.
      final defaultConfig = CasterConfig.fromArgs(const [
        '--token=secret',
        '--session-id=probe-default',
        '--',
        '/bin/sh',
      ]);
      expect(defaultConfig, isNotNull);
      expect(defaultConfig!.allowLocalKittyMedia, isTrue);
      expect(defaultConfig.allowLocalKittyShm, isTrue);
      expect(defaultConfig.allowLocalKittyFiles, isTrue);

      final defaultProbeSeq = StringBuffer()
        ..write('\x1b_Ga=q,f=32,s=1,v=1,i=501,t=t;$tmpB64\x1b\\')
        ..write('\x1b_Ga=q,f=32,s=1,v=1,i=502,t=f;$fileB64\x1b\\');
      if (hasLinuxShm) {
        defaultProbeSeq.write('\x1b_Ga=q,f=32,s=1,v=1,i=503,t=s;$shmB64\x1b\\');
      }

      final defaultReplies = await runProbes(
        args: const [
          '--token=secret',
          '--session-id=probe-default',
          '--',
          '/bin/sh',
        ],
        probeSequence: '$defaultProbeSeq',
        waitForSubstring: hasLinuxShm ? 'i=503;' : 'i=502;',
      );
      expect(defaultReplies, contains('\x1b_Gi=501;OK\x1b\\'));
      expect(defaultReplies, contains('\x1b_Gi=502;OK\x1b\\'));
      if (hasLinuxShm) {
        expect(defaultReplies, contains('\x1b_Gi=503;OK\x1b\\'));
      }

      // 2. --no-kitty-file rejects t=f with EINVAL:unsupported transmission medium.
      final noFileConfig = CasterConfig.fromArgs(const [
        '--token=secret',
        '--session-id=probe-no-file',
        '--no-kitty-file',
        '--',
        '/bin/sh',
      ]);
      expect(noFileConfig, isNotNull);
      expect(noFileConfig!.allowLocalKittyMedia, isTrue);
      expect(noFileConfig.allowLocalKittyShm, isTrue);
      expect(noFileConfig.allowLocalKittyFiles, isFalse);

      final noFileReplies = await runProbes(
        args: const [
          '--token=secret',
          '--session-id=probe-no-file',
          '--no-kitty-file',
          '--',
          '/bin/sh',
        ],
        probeSequence: '\x1b_Ga=q,f=32,s=1,v=1,i=601,t=f;$fileB64\x1b\\',
        waitForSubstring: 'i=601;',
      );
      expect(
        noFileReplies,
        equals('\x1b_Gi=601;EINVAL:unsupported transmission medium\x1b\\'),
      );
    });
  });
}
