import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/src/connection.dart';
import 'package:dox_http_server/src/exchange.dart';
import 'package:dox_http_server/src/headers.dart' show checkBytes;
import 'package:dox_http_server/src/response.dart';

/// The socket of a connection after [HttpResponse.detachSocket]: the
/// server parses no more HTTP on it, the app reads and writes raw bytes.
/// Bytes that came after the request head (and an unread request body)
/// are the first bytes of the stream. TLS stays on: the bytes are plain.
///
/// It lives on the server's poller. A graceful close of the server does
/// not wait for it; a force close drops it. No idle timeout: the app
/// owns it, like a dart:io socket.
class DoxDetachedSocket extends Stream<Uint8List> implements Socket {
  DoxDetachedSocket._(this._conn) {
    _in
      ..onListen = _resumed
      ..onResume = _resumed;
  }

  /// Takes the connection of [res]. With [writeHeaders] the status line
  /// and the headers go out first (no length and no `connection` header
  /// are added). Throws a [StateError] when the head already went out or
  /// the answer is closed, and an [UnsupportedError] on HTTP/2.
  static Future<Socket> detach(DoxHttpResponse res, bool writeHeaders) {
    if (res.headSent) throw StateError('Headers already sent');
    if (res.isClosed) throw StateError('Response is closed');
    Exchange exchange = res.request.connection;
    if (exchange is! Connection) {
      throw UnsupportedError('HTTP/2 has no socket to detach');
    }
    DoxDetachedSocket socket = DoxDetachedSocket._(exchange);
    res.upgraded();
    exchange.detach(res, socket, writeHeaders: writeHeaders);
    return Future<Socket>.value(socket);
  }

  final Connection _conn;

  final StreamController<Uint8List> _in = StreamController<Uint8List>();
  final Completer<void> _done = Completer<void>();
  bool _closed = false;

  /// bytes that came while the app did not listen or had paused: over
  /// 1 MiB the socket is not read, until the app listens or resumes
  int _held = 0;

  // ---- for the connection ----

  /// true while the connection must not read
  bool get holding => _held > 1024 * 1024;

  void _resumed() {
    _held = 0;
    _conn.readAgain();
  }

  /// Bytes b[at, end) from the client. Takes them all.
  int parse(Uint8List b, int at, int end) {
    if (_in.isClosed || at >= end) return end;
    if (!_in.hasListener || _in.isPaused) _held += end - at;
    // the read buffer is the server's: a copy
    _in.add(Uint8List.fromList(Uint8List.sublistView(b, at, end)));
    return end;
  }

  /// The client closed its sending side: the stream ends, writes still
  /// go out.
  void readEnded() {
    if (!_in.isClosed) unawaited(_in.close());
  }

  /// The connection is gone: the socket is closed.
  void gone() {
    readEnded();
    if (!_done.isCompleted) _done.complete();
  }

  // ---- Stream ----

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _in.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  // ---- IOSink ----

  @override
  Encoding encoding = utf8;

  @override
  void add(List<int> data) {
    if (_closed) throw StateError('StreamSink is closed');
    if (data.isEmpty) return;
    checkBytes(data);
    _conn.writeRaw(data is Uint8List ? data : Uint8List.fromList(data));
  }

  @override
  void write(Object? object) {
    String text = '$object';
    if (text.isNotEmpty) add(encoding.encode(text));
  }

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      write(objects.join(separator));

  @override
  void writeln([Object? object = '']) => write('$object\n');

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    if (!_done.isCompleted) _done.completeError(error, stackTrace);
    destroy();
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) {
    if (_closed) throw StateError('StreamSink is closed');
    Completer<void> finished = Completer<void>();
    late StreamSubscription<List<int>> sub;
    sub = stream.listen(
      (List<int> chunk) {
        if (_conn.destroyed) {
          unawaited(sub.cancel());
          if (!finished.isCompleted) finished.complete();
          return;
        }
        add(chunk);
        if (_conn.unsent > DoxHttpResponse.window) sub.pause(_conn.room());
      },
      onError: (Object e, StackTrace s) {
        unawaited(sub.cancel());
        if (!finished.isCompleted) finished.completeError(e, s);
      },
      onDone: () {
        if (!finished.isCompleted) finished.complete();
      },
      cancelOnError: true,
    );
    return finished.future;
  }

  /// completes when the bytes that wait are low again (or the socket is
  /// gone)
  @override
  Future<void> flush() => _conn.room();

  /// Sends what waits, then closes the connection.
  // ponytail: a full close after the send (the server's lingering close),
  // not a half close: bytes the client sends after it are dropped
  @override
  Future<void> close() {
    if (!_closed) {
      _closed = true;
      _conn.closeAfterSend();
    }
    return done;
  }

  @override
  Future<void> get done => _done.future;

  @override
  void destroy() {
    _closed = true;
    _conn.destroy();
  }

  // ---- Socket ----

  /// the address the server is bound to
  @override
  InternetAddress get address => _conn.server.address;

  @override
  int get port => _conn.localPort;

  @override
  InternetAddress get remoteAddress => _conn.remoteAddress;

  @override
  int get remotePort => _conn.remotePort;

  /// TCP_NODELAY is always on (the server sets it on accept); other
  /// options are not supported.
  @override
  bool setOption(SocketOption option, bool enabled) =>
      option == SocketOption.tcpNoDelay && enabled;

  @override
  Uint8List getRawOption(RawSocketOption option) =>
      throw UnsupportedError('dox_http_server has no raw socket options');

  @override
  void setRawOption(RawSocketOption option) =>
      throw UnsupportedError('dox_http_server has no raw socket options');
}
