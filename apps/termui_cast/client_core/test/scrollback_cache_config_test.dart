import 'dart:async';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:clock/clock.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:termui/termui.dart';
import 'package:termui_cast_client_core/src/session_slot.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:test/test.dart';

EncodedScrollbackRow _row(String text) {
  final chars = text.split('');
  return EncodedScrollbackRow(
    isWrapped: false,
    characters: chars,
    attributes: Uint32List(chars.length * 3),
  );
}

void main() {
  const sessionId = SessionId('sess-client-sb');

  group('ScrollbackPageCache dynamic maxCachedRows', () {
    test(
      'retains >2048 rows when configured higher and evicts live on shrink',
      () {
        final cache = ScrollbackPageCache(maxCachedRows: 4096)
          ..updateWindow(
            const ScrollbackWindow(
              clearSeq: 0,
              oldestLine: 0,
              totalLines: 5000,
            ),
          );
        check(cache.maxCachedRows).equals(4096);

        // Ingest 24 pages (3072 rows > old 2048 cap, < 4096).
        for (var page = 0; page < 24; page++) {
          final start = page * 128;
          cache.ingestChunk(
            ScrollbackChunkFrame(
              sessionId: sessionId,
              requestId: 100 + page,
              clearSeq: 0,
              startLine: start,
              rows: [for (var i = 0; i < 128; i++) _row('R${start + i}')],
            ),
          );
        }
        check(cache.rowAt(0)).isNotNull();
        check(cache.rowAt(3071)).isNotNull();

        // Touch the 4 newest pages (20..23) so page 0 is evicted as oldest LRU when shrinking to 512 rows (4 pages).
        for (var page = 20; page < 24; page++) {
          check(cache.rowAt(page * 128)).isNotNull();
        }

        // Shrink live to 512 rows -> oldest LRU pages evicted immediately.
        cache.setMaxCachedRows(512);
        check(cache.maxCachedRows).equals(512);
        check(cache.rowAt(0)).isNull;
        check(cache.rowAt(128)).isNull;
        check(cache.rowAt(3071)).isNotNull();
      },
    );

    test(
      'preserves recently touched LRU page on shrink and handles 0 / clamped bounds',
      () {
        final cache = ScrollbackPageCache(maxCachedRows: 200000)
          ..updateWindow(
            const ScrollbackWindow(
              clearSeq: 0,
              oldestLine: 0,
              totalLines: 1024,
            ),
          );
        check(
          cache.maxCachedRows,
        ).equals(BufferFrameCodec.maxScrollbackLinesLimit);

        for (var page = 0; page < 8; page++) {
          final start = page * 128;
          cache.ingestChunk(
            ScrollbackChunkFrame(
              sessionId: sessionId,
              requestId: 200 + page,
              clearSeq: 0,
              startLine: start,
              rows: [for (var i = 0; i < 128; i++) _row('L${start + i}')],
            ),
          );
        }
        // Touch page 0 so it becomes MRU; shrinking to 256 keeps pages 7 & 0, evicts page 1..6.
        check(cache.rowAt(0)).isNotNull();
        cache.setMaxCachedRows(256);
        check(cache.rowAt(0)).isNotNull();
        check(cache.rowAt(128)).isNull;
        check(cache.rowAt(7 * 128)).isNotNull();

        // Plan a request first to confirm setMaxCachedRows(0) clears in-flight state.
        check(
          cache.planRequests(
            sessionId: sessionId,
            startLine: 256,
            endLine: 300,
          ),
        ).length.equals(1);
        check(cache.hasInFlight).isTrue;

        // Negative clamps to 0: evicts everything, clears in-flight, ignores future rows, and stops planning requests.
        cache.setMaxCachedRows(-50);
        check(cache.maxCachedRows).equals(0);
        check(cache.hasInFlight).isFalse;
        check(cache.rowAt(0)).isNull;
        check(cache.rowAt(7 * 128)).isNull;
        check(
          cache.planRequests(sessionId: sessionId, startLine: 0, endLine: 128),
        ).isEmpty;
        check(
          cache.ingestChunk(
            ScrollbackChunkFrame(
              sessionId: sessionId,
              requestId: 999,
              clearSeq: 0,
              startLine: 0,
              rows: [_row('dropped')],
            ),
          ),
        ).isFalse;
        check(cache.rowAt(0)).isNull;
      },
    );

    test(
      'supports small non-zero maxCachedRows (50) without whole-page eviction thrash',
      () {
        final cache = ScrollbackPageCache(maxCachedRows: 50)
          ..updateWindow(
            const ScrollbackWindow(clearSeq: 0, oldestLine: 0, totalLines: 200),
          );

        // Planning [0, 60) caps to tail [10, 60) (50 rows).
        final reqs = cache.planRequests(
          sessionId: sessionId,
          startLine: 0,
          endLine: 60,
        );
        check(reqs).length.equals(1);
        check(reqs.single.startLine).equals(10);
        check(reqs.single.count).equals(50);

        // Even if a wider 60-row chunk [0, 60) arrives, single-page trim retains rows 10..59.
        check(
          cache.ingestChunk(
            ScrollbackChunkFrame(
              sessionId: sessionId,
              requestId: reqs.single.requestId,
              clearSeq: 0,
              startLine: 0,
              rows: [for (var i = 0; i < 60; i++) _row('S$i')],
            ),
          ),
        ).isTrue;
        check(cache.rowAt(9)).isNull;
        check(cache.rowAt(10)).isNotNull();
        check(cache.rowAt(59)).isNotNull();

        // Subsequent plan for [0, 60) sees [10, 60) covered -> zero requests (no refetch loop).
        check(
          cache.planRequests(sessionId: sessionId, startLine: 0, endLine: 60),
        ).isEmpty;
      },
    );

    test(
      'SessionSlot skips lookahead when maxCachedRows (128) cannot hold visible pages plus lookahead',
      () async {
        final sentRequests = <RequestScrollbackFrame>[];
        final slot = SessionSlot(
          id: sessionId,
          clock: clock,
          requestTimeout: ScrollbackPageCache.requestTimeout,
          maxScrollbackCachedRows: 128,
          onVisualChange: () {},
          onClearSelection: () {},
          onRequestKeyframe: () {},
          onRequestScrollback: sentRequests.add,
        );
        addTearDown(slot.dispose);

        await slot.machine.handle(.subscribe);
        final snapshot = BufferSnapshot.fromBuffer(
          sessionId: sessionId,
          seq: 1,
          buffer: Buffer.blank(80, 24),
          cursor: CursorState.origin,
          modes: TerminalModes.defaults,
          scrollback: const ScrollbackWindow(
            clearSeq: 0,
            oldestLine: 0,
            totalLines: 300,
          ),
        );
        await slot.machine.handle(.snapshot, snapshot);
        sentRequests.clear();
        slot.scrollbackCache.clearInFlight();

        // Viewport [250, 274) spans pages 1 & 2; with maxCachedRows=128 lookahead must not evict visible rows.
        slot.prefetchScrollbackForRange(250, 274);
        check(sentRequests).length.equals(1);
        check(sentRequests.single.startLine).equals(250);
        check(sentRequests.single.count).equals(24);

        final req = sentRequests.removeLast();
        slot.ingestScrollbackChunk(
          ScrollbackChunkFrame(
            sessionId: sessionId,
            requestId: req.requestId,
            clearSeq: 0,
            startLine: 250,
            rows: [for (var i = 250; i < 274; i++) _row('V$i')],
          ),
        );

        // Visible rows stay cached and follow-up prefetch emits zero extra requests.
        check(slot.scrollbackCache.rowAt(250)).isNotNull();
        check(slot.scrollbackCache.rowAt(273)).isNotNull();
        slot.prefetchScrollbackForRange(250, 274);
        check(sentRequests).isEmpty;
      },
    );
  });

  group('CastClientRepository scrollback cache & auth-gated spawn override', () {
    test(
      'setMaxScrollbackCachedRows updates existing and future SessionSlots and trims decoded port cache',
      () async {
        final ch = StreamChannelController<Uint8List>();
        final transport = WsClientTransport(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
          channelFactory: () async => ch.local,
        );
        final repo = CastClientRepository(
          transport: transport,
          enableReconnect: false,
          maxScrollbackCachedRows: 5000,
        );
        addTearDown(repo.dispose);

        check(repo.maxScrollbackCachedRows).equals(5000);
        final port1 = repo.openTerminalPort(sessionId);
        addTearDown(port1.dispose);
        check(port1.scrollbackCache.maxCachedRows).equals(5000);

        port1.scrollbackCache
          ..updateWindow(
            const ScrollbackWindow(clearSeq: 0, oldestLine: 0, totalLines: 256),
          )
          ..ingestChunk(
            ScrollbackChunkFrame(
              sessionId: sessionId,
              requestId: 1,
              clearSeq: 0,
              startLine: 0,
              rows: [for (var i = 0; i < 128; i++) _row('row-$i')],
            ),
          );
        final initialSlice = port1.readScrollbackSlice(0, 4);
        check(initialSlice.every((line) => line != null)).isTrue;

        repo.setMaxScrollbackCachedRows(12000);
        check(repo.maxScrollbackCachedRows).equals(12000);
        check(port1.scrollbackCache.maxCachedRows).equals(12000);

        final port2 = repo.openTerminalPort(const SessionId('sess-2'));
        addTearDown(port2.dispose);
        check(port2.scrollbackCache.maxCachedRows).equals(12000);

        // Shrinking to 0 immediately clears both page cache and decoded slice cache.
        repo.setMaxScrollbackCachedRows(0);
        check(port1.scrollbackCache.maxCachedRows).equals(0);
        check(port2.scrollbackCache.maxCachedRows).equals(0);
        final clearedSlice = port1.readScrollbackSlice(0, 4);
        check(clearedSlice.every((line) => line == null)).isTrue;
      },
    );

    test(
      'RemoteTerminalPort.readScrollbackSlice does not serve stale decoded rows after oldestLine advances',
      () async {
        final ch = StreamChannelController<Uint8List>();
        final transport = WsClientTransport(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
          channelFactory: () async => ch.local,
        );
        final repo = CastClientRepository(
          transport: transport,
          enableReconnect: false,
          maxScrollbackCachedRows: 5000,
        );
        addTearDown(repo.dispose);

        final port = repo.openTerminalPort(sessionId);
        addTearDown(port.dispose);

        port.scrollbackCache
          ..updateWindow(
            const ScrollbackWindow(clearSeq: 0, oldestLine: 0, totalLines: 128),
          )
          ..ingestChunk(
            ScrollbackChunkFrame(
              sessionId: sessionId,
              requestId: 1,
              clearSeq: 0,
              startLine: 0,
              rows: [for (var i = 0; i < 128; i++) _row('line-$i')],
            ),
          );

        // Populate _decodedScrollbackCache with lines 0..9 and 50..53.
        check(
          port.readScrollbackSlice(0, 10).every((line) => line != null),
        ).isTrue;
        check(
          port.readScrollbackSlice(50, 4).every((line) => line != null),
        ).isTrue;

        // Live shrink advances oldestLine to 50 without bumping clearSeq.
        check(
          port.scrollbackCache.updateWindow(
            const ScrollbackWindow(
              clearSeq: 0,
              oldestLine: 50,
              totalLines: 128,
            ),
          ),
        ).isFalse;

        // Evicted lines 0..9 must return null, while surviving lines 50..53 remain readable.
        check(
          port.readScrollbackSlice(0, 10).every((line) => line == null),
        ).isTrue;
        check(
          port.readScrollbackSlice(50, 4).every((line) => line != null),
        ).isTrue;
      },
    );

    test(
      'requestSpawnSession attaches maxScrollbackLines only on wss:// with relay allowScrollbackOverride',
      () async {
        Future<SpawnSessionFrame> runSpawnCheck({
          required String url,
          required String token,
          required bool relayAllowOverride,
          required int requestedScrollback,
        }) async {
          final ch = StreamChannelController<Uint8List>();
          final sent = <CastMessage>[];
          ch.foreign.stream.listen((raw) {
            final msg = BufferFrameCodec.decode(raw);
            sent.add(msg);
            if (msg is AuthFrame) {
              ch.foreign.sink.add(
                BufferFrameCodec.encode(
                  AuthAcceptedFrame(
                    role: .client,
                    shaderFrames: true,
                    allowScrollbackOverride: relayAllowOverride,
                  ),
                ),
              );
              ch.foreign.sink.add(
                BufferFrameCodec.encode(
                  const SessionDirectoryFrame(
                    sessions: [
                      SessionSummary(
                        id: sessionId,
                        title: 'zsh',
                        cols: 80,
                        rows: 24,
                        allowSpawn: true,
                      ),
                    ],
                  ),
                ),
              );
            }
          });
          final transport = WsClientTransport(
            serverUri: Uri.parse(url),
            token: token,
            channelFactory: () async => ch.local,
          );
          final repo = CastClientRepository(
            transport: transport,
            enableReconnect: false,
          );
          addTearDown(repo.dispose);

          await repo.connect();
          await pumpEventQueue();

          final ok = repo.requestSpawnSession(
            sessionId,
            maxScrollbackLines: requestedScrollback,
          );
          check(ok).isTrue;
          await pumpEventQueue();
          return sent.whereType<SpawnSessionFrame>().single;
        }

        // wss:// + authenticated + relay allowed -> sends override.
        final allowed = await runSpawnCheck(
          url: 'wss://relay.example/v1/client',
          token: 'secret',
          relayAllowOverride: true,
          requestedScrollback: 25000,
        );
        check(allowed.maxScrollbackLines).equals(25000);

        // ws:// (no TLS) even if relay lied -> client refuses to send override.
        final noTls = await runSpawnCheck(
          url: 'ws://127.0.0.1:8420/v1/client',
          token: 'secret',
          relayAllowOverride: true,
          requestedScrollback: 25000,
        );
        check(noTls.maxScrollbackLines).isNull;

        // wss:// but relay denied (e.g. unauthenticated) -> client omits override.
        final noAuth = await runSpawnCheck(
          url: 'wss://relay.example/v1/client',
          token: '',
          relayAllowOverride: false,
          requestedScrollback: 25000,
        );
        check(noAuth.maxScrollbackLines).isNull;

        // wss:// + allowed clamps values beyond protocol bounds (0..100000).
        final clampedHigh = await runSpawnCheck(
          url: 'wss://relay.example/v1/client',
          token: 'secret',
          relayAllowOverride: true,
          requestedScrollback: 500000,
        );
        check(
          clampedHigh.maxScrollbackLines,
        ).equals(BufferFrameCodec.maxScrollbackLinesLimit);

        final clampedLow = await runSpawnCheck(
          url: 'wss://relay.example/v1/client',
          token: 'secret',
          relayAllowOverride: true,
          requestedScrollback: -10,
        );
        check(clampedLow.maxScrollbackLines).equals(0);
      },
    );

    test(
      'canOverrideRemoteSpawnScrollback tracks auth/TLS state and resets on disconnect or fatal auth error',
      () async {
        final ch = StreamChannelController<Uint8List>();
        final transport = WsClientTransport(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
          channelFactory: () async => ch.local,
        );
        final repo = CastClientRepository(
          transport: transport,
          enableReconnect: false,
        );
        addTearDown(repo.dispose);

        check(repo.canOverrideRemoteSpawnScrollback).isFalse;
        await repo.connect();
        ch.foreign.sink.add(
          BufferFrameCodec.encode(
            const AuthAcceptedFrame(
              role: .client,
              shaderFrames: true,
              allowScrollbackOverride: true,
            ),
          ),
        );
        await pumpEventQueue();
        check(repo.canOverrideRemoteSpawnScrollback).isTrue;

        // Fatal auth error clears capability immediately.
        ch.foreign.sink.add(
          BufferFrameCodec.encode(
            const ErrorFrame(code: 'auth_failed', message: 'revoked'),
          ),
        );
        await pumpEventQueue();
        check(repo.canOverrideRemoteSpawnScrollback).isFalse;

        // Re-grant then close transport -> disconnect resets capability.
        ch.foreign.sink.add(
          BufferFrameCodec.encode(
            const AuthAcceptedFrame(
              role: .client,
              allowScrollbackOverride: true,
            ),
          ),
        );
        await pumpEventQueue();
        check(repo.canOverrideRemoteSpawnScrollback).isTrue;

        await ch.foreign.sink.close();
        await pumpEventQueue();
        check(repo.canOverrideRemoteSpawnScrollback).isFalse;
      },
    );

    test(
      'canOverrideRemoteSpawnScrollback returns false immediately after repo.dispose()',
      () async {
        final ch = StreamChannelController<Uint8List>();
        final transport = WsClientTransport(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
          channelFactory: () async => ch.local,
        );
        final repo = CastClientRepository(
          transport: transport,
          enableReconnect: false,
        );
        await repo.connect();
        ch.foreign.sink.add(
          BufferFrameCodec.encode(
            const AuthAcceptedFrame(
              role: .client,
              allowScrollbackOverride: true,
            ),
          ),
        );
        await pumpEventQueue();
        check(repo.canOverrideRemoteSpawnScrollback).isTrue;

        await repo.dispose();
        check(repo.canOverrideRemoteSpawnScrollback).isFalse;
      },
    );

    test(
      'partial-page LRU eviction keeps newly fetched upward-scroll rows at maxCachedRows 50 and across page boundary at 128',
      () {
        // Case 1: maxCachedRows = 50, bottom 50 rows (78..127) cached, then scroll up to 54..77.
        final small = ScrollbackPageCache(maxCachedRows: 50);
        small.updateWindow(
          const ScrollbackWindow(clearSeq: 0, oldestLine: 0, totalLines: 128),
        );
        small.ingestChunk(
          ScrollbackChunkFrame(
            sessionId: sessionId,
            requestId: 1,
            clearSeq: 0,
            startLine: 78,
            rows: [for (var i = 78; i < 128; i++) _row('L$i')],
          ),
        );
        small.ingestChunk(
          ScrollbackChunkFrame(
            sessionId: sessionId,
            requestId: 2,
            clearSeq: 0,
            startLine: 54,
            rows: [for (var i = 54; i < 78; i++) _row('L$i')],
          ),
        );
        // Newly fetched rows 54..77 must remain cached (no refetch loop).
        for (var i = 54; i < 78; i++) {
          check(small.rowAt(i)).isNotNull;
        }
        check(
          small.planRequests(sessionId: sessionId, startLine: 54, endLine: 78),
        ).isEmpty;

        // Case 2: maxCachedRows = 128, viewport [110, 134) spanning page 0 and page 1.
        final boundary = ScrollbackPageCache(maxCachedRows: 128);
        boundary.updateWindow(
          const ScrollbackWindow(clearSeq: 0, oldestLine: 0, totalLines: 256),
        );
        boundary.ingestChunk(
          ScrollbackChunkFrame(
            sessionId: sessionId,
            requestId: 1,
            clearSeq: 0,
            startLine: 128,
            rows: [for (var i = 128; i < 256; i++) _row('B$i')],
          ),
        );
        // Read 128..133 so they become most-recently-used in page 1, then fetch 110..127 into page 0.
        for (var i = 128; i < 134; i++) {
          check(boundary.rowAt(i)).isNotNull;
        }
        boundary.ingestChunk(
          ScrollbackChunkFrame(
            sessionId: sessionId,
            requestId: 2,
            clearSeq: 0,
            startLine: 110,
            rows: [for (var i = 110; i < 128; i++) _row('B$i')],
          ),
        );
        for (var i = 110; i < 134; i++) {
          check(boundary.rowAt(i)).isNotNull;
        }
        check(
          boundary.planRequests(
            sessionId: sessionId,
            startLine: 110,
            endLine: 134,
          ),
        ).isEmpty;
      },
    );

    test(
      'RemoteTerminalPort invalidates decoded scrollback cache on caster restart at clearSeq 0 and oldestLine 0',
      () async {
        final ch = StreamChannelController<Uint8List>();
        final transport = WsClientTransport(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
          channelFactory: () async => ch.local,
        );
        final repo = CastClientRepository(
          transport: transport,
          enableReconnect: false,
          maxScrollbackCachedRows: 5000,
        );
        addTearDown(repo.dispose);

        final port = repo.openTerminalPort(sessionId);
        addTearDown(port.dispose);

        port.scrollbackCache
          ..updateWindow(
            const ScrollbackWindow(clearSeq: 0, oldestLine: 0, totalLines: 10),
          )
          ..ingestChunk(
            ScrollbackChunkFrame(
              sessionId: sessionId,
              requestId: 1,
              clearSeq: 0,
              startLine: 0,
              rows: [for (var i = 0; i < 10; i++) _row('old-$i')],
            ),
          );
        final before = port.readScrollbackSlice(0, 1);
        check(before.single?.characters.join().trim()).equals('old-0');

        // Caster restarts with same clearSeq=0, oldestLine=0, and grows to totalLines=20.
        port.scrollbackCache
          ..reset()
          ..updateWindow(
            const ScrollbackWindow(clearSeq: 0, oldestLine: 0, totalLines: 20),
          )
          ..ingestChunk(
            ScrollbackChunkFrame(
              sessionId: sessionId,
              requestId: 2,
              clearSeq: 0,
              startLine: 0,
              rows: [for (var i = 0; i < 20; i++) _row('new-$i')],
            ),
          );

        final after = port.readScrollbackSlice(0, 1);
        check(after.single?.characters.join().trim()).equals('new-0');
      },
    );

    test(
      'RemoteTerminalPort decoded cache hits promote ScrollbackPageCache LRU across page boundaries under small caps',
      () async {
        final ch = StreamChannelController<Uint8List>();
        final transport = WsClientTransport(
          serverUri: Uri.parse('wss://relay.example/v1/client'),
          token: 'secret',
          channelFactory: () async => ch.local,
        );
        final repo = CastClientRepository(
          transport: transport,
          enableReconnect: false,
          maxScrollbackCachedRows: 128,
        );
        addTearDown(repo.dispose);

        final port = repo.openTerminalPort(sessionId);
        addTearDown(port.dispose);

        port.scrollbackCache
          ..updateWindow(
            const ScrollbackWindow(clearSeq: 0, oldestLine: 0, totalLines: 256),
          )
          ..ingestChunk(
            ScrollbackChunkFrame(
              sessionId: sessionId,
              requestId: 1,
              clearSeq: 0,
              startLine: 128,
              rows: [for (var i = 128; i < 256; i++) _row('R$i')],
            ),
          );

        // First read populates _decodedScrollbackCache for 128..133.
        check(
          port.readScrollbackSlice(128, 6).every((line) => line != null),
        ).isTrue;
        // Read off-screen rows 200..255 so 128..133 fall behind in ScrollbackPageCache.
        for (var i = 200; i < 256; i++) {
          check(port.scrollbackCache.rowAt(i)).isNotNull;
        }
        // Second read of 128..133 hits _decodedScrollbackCache and MUST promote 128..133 in ScrollbackPageCache.
        check(
          port.readScrollbackSlice(128, 6).every((line) => line != null),
        ).isTrue;

        // Ingesting 110..127 into page 0 evicts 18 rows from page 1; 128..133 must survive!
        port.scrollbackCache.ingestChunk(
          ScrollbackChunkFrame(
            sessionId: sessionId,
            requestId: 2,
            clearSeq: 0,
            startLine: 110,
            rows: [for (var i = 110; i < 128; i++) _row('R$i')],
          ),
        );
        for (var i = 128; i < 134; i++) {
          check(port.scrollbackCache.rowAt(i)).isNotNull;
        }
        check(
          port.scrollbackCache.planRequests(
            sessionId: sessionId,
            startLine: 110,
            endLine: 134,
          ),
        ).isEmpty;
      },
    );

    test(
      'SessionSlot.setMaxScrollbackCachedRows triggers visual change, 0->N prefetch, and N->0 retry timer cancellation',
      () async {
        var visualChanges = 0;
        final requests = <RequestScrollbackFrame>[];
        final slot = SessionSlot(
          id: sessionId,
          clock: clock,
          requestTimeout: ScrollbackPageCache.requestTimeout,
          maxScrollbackCachedRows: 0,
          onVisualChange: () => visualChanges++,
          onClearSelection: () {},
          onRequestKeyframe: () {},
          onRequestScrollback: requests.add,
        );
        addTearDown(slot.dispose);

        await slot.machine.handle(.subscribe);
        final snapshot = BufferSnapshot.fromBuffer(
          sessionId: sessionId,
          seq: 1,
          buffer: Buffer.blank(10, 4),
          cursor: CursorState.origin,
          modes: TerminalModes.defaults,
          scrollback: const ScrollbackWindow(
            clearSeq: 0,
            oldestLine: 0,
            totalLines: 100,
          ),
        );
        await slot.machine.handle(.snapshot, snapshot);
        slot.scrollOffsetLines = 20;
        visualChanges = 0;
        requests.clear();
        final fullSyncBefore = slot.fullSyncRevision;

        // 0 -> 256: marks full sync, dispatches prefetch, notifies visual change.
        slot.setMaxScrollbackCachedRows(256);
        check(slot.fullSyncRevision).isGreaterThan(fullSyncBefore);
        check(visualChanges).equals(1);
        check(requests).isNotEmpty;
        check(slot.scrollbackCache.hasInFlight).isTrue;

        // 256 -> 0: clears in-flight requests, cancels retry timer, marks full sync, notifies visual change.
        visualChanges = 0;
        final fullSyncBeforeZero = slot.fullSyncRevision;
        slot.setMaxScrollbackCachedRows(0);
        check(slot.fullSyncRevision).isGreaterThan(fullSyncBeforeZero);
        check(visualChanges).equals(1);
        check(slot.scrollbackCache.hasInFlight).isFalse;
      },
    );
  });
}
