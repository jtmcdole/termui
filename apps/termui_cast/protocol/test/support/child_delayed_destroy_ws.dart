import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';

/// Socket wrapper delaying `destroy()` by 350ms to verify that
/// `wrapIoBinaryWebSocket` cancels Dart's 5-second WebSocket close timer.
final class _DelayedDestroySocket extends Stream<Uint8List> implements Socket {
  final Socket _inner;
  _DelayedDestroySocket(this._inner);

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _inner.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  void destroy() {
    Timer(const Duration(milliseconds: 350), _inner.destroy);
  }

  @override
  Encoding get encoding => _inner.encoding;
  @override
  set encoding(Encoding value) => _inner.encoding = value;
  @override
  void add(List<int> data) => _inner.add(data);
  @override
  void write(Object? object) => _inner.write(object);
  @override
  void writeln([Object? object = '']) => _inner.writeln(object);
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _inner.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _inner.addError(error, stackTrace);
  @override
  Future<Object?> addStream(Stream<List<int>> stream) =>
      _inner.addStream(stream);
  @override
  Future<Object?> flush() => _inner.flush();
  @override
  Future<Object?> close() => _inner.close();
  @override
  Future<Object?> get done => _inner.done;
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _inner.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _inner.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _inner.setRawOption(option);
  @override
  int get port => _inner.port;
  @override
  int get remotePort => _inner.remotePort;
  @override
  InternetAddress get address => _inner.address;
  @override
  InternetAddress get remoteAddress => _inner.remoteAddress;
}

/// Child-process fixture for `io_websocket_channel_test.dart`.
Future<void> main(List<String> args) async {
  final port = int.parse(args.single);
  final client = HttpClient();
  final req = await client.openUrl(
    'GET',
    Uri.parse('http://127.0.0.1:$port/ws'),
  );
  req.headers
    ..set(HttpHeaders.connectionHeader, 'Upgrade')
    ..set(HttpHeaders.upgradeHeader, 'websocket')
    ..set('Sec-WebSocket-Key', 'dGhlIHNhbXBsZSBub25jZQ==')
    ..set('Sec-WebSocket-Version', '13');
  final response = await req.close();
  final rawSocket = await response.detachSocket();
  client.close();

  final delayedSocket = _DelayedDestroySocket(rawSocket);
  final ws = WebSocket.fromUpgradedSocket(
    delayedSocket,
    serverSide: false,
    compression: CompressionOptions.compressionOff,
  );
  final (:channel, closeWithCode: _) = wrapIoBinaryWebSocket(
    ws,
    onCloseTimeout: delayedSocket.destroy,
  );
  final sub = channel.stream.listen((_) {}, onError: (Object _) {});
  stdout.writeln('CLOSING');
  unawaited(channel.sink.close());
  unawaited(sub.cancel());
}
