import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/src/connection/connection.dart';
import 'package:dox_http_server/src/exchange.dart';
import 'package:dox_http_server/src/headers.dart' show checkBytes;
import 'package:dox_io/libc.dart' as c;
import 'package:dox_http_server/src/response.dart';

/// The socket of a connection after [HttpResponse.detachSocket]: the
/// server parses no more HTTP on it, the app reads and writes raw bytes.
/// Bytes that came after the request head (and an unread request body)
/// are the first bytes of the stream. TLS stays on: the bytes are plain.
///
/// It lives on the server's poller. A graceful close of the server does
/// not wait for it; a force close drops it. No idle timeout: the app
/// owns it, like a dart:io socket. After [close], a client that reads
/// nothing for the idle timeout is dropped. It still counts as an active
/// connection (`maxConnections`, `connectionsInfo`). Over 1 MiB that the
/// app did not take, the socket is not read.
class DoxDetachedSocket extends Stream<Uint8List> implements Socket {
  DoxDetachedSocket._(this._conn) {
    _in
      ..onListen = _resumed
      ..onResume = _resumed
      ..onCancel = _cancelled;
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

  /// sync: [_deliver] gives the parts only while the app takes them, so
  /// the controller never buffers and [_held] is exact
  final StreamController<Uint8List> _in = StreamController<Uint8List>(
    sync: true,
  );
  final Completer<void> _done = Completer<void>();
  bool _closed = false;

  /// parts the app did not take yet (it does not listen, or paused)
  final ListQueue<Uint8List> _inbox = ListQueue<Uint8List>();
  bool _delivering = false;

  /// the client closed its side: the stream ends after [_inbox]
  bool _ended = false;

  /// the app cancelled its subscription: input is dropped
  bool _dropping = false;

  /// bytes in [_inbox]: over 1 MiB the socket is not read, until the app
  /// takes them
  int _held = 0;

  /// true after [close] or [destroy]
  bool get isClosed => _closed;

  // ---- for the connection ----

  /// true while the connection must not read
  bool get holding => _held > 1024 * 1024;

  void _resumed() {
    if (_inbox.isNotEmpty || _ended) scheduleMicrotask(_deliver);
  }

  void _cancelled() {
    _dropping = true;
    _inbox.clear();
    _held = 0;
    _conn.readAgain();
  }

  /// Bytes b[at, end) from the client. Takes them all.
  int parse(Uint8List b, int at, int end) {
    if (_dropping || _ended || at >= end) return end;
    // the read buffer is the server's: a copy
    _inbox.add(Uint8List.fromList(Uint8List.sublistView(b, at, end)));
    _held += end - at;
    if (_inbox.length == 1) scheduleMicrotask(_deliver);
    return end;
  }

  /// Gives the parts that wait while the app takes them. A listener that
  /// pauses in its handler stops it at once (the controller is sync).
  void _deliver() {
    if (_delivering) return;
    _delivering = true;
    bool wasHolding = holding;
    while (_inbox.isNotEmpty &&
        _in.hasListener &&
        !_in.isPaused &&
        !_in.isClosed) {
      Uint8List part = _inbox.removeFirst();
      _held -= part.length;
      _in.add(part);
    }
    _delivering = false;
    if (_ended && _inbox.isEmpty && !_in.isClosed) unawaited(_in.close());
    if (wasHolding && !holding) _conn.readAgain();
  }

  /// The client closed its sending side: the stream ends once the app
  /// took the parts that wait, writes still go out.
  void readEnded() {
    if (_ended) return;
    _ended = true;
    scheduleMicrotask(_deliver);
  }

  /// The connection is gone: the socket is closed. The parts that wait
  /// still go to the app.
  void gone() {
    _closed = true;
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
          if (!finished.isCompleted) {
            finished.complete(DoxHttpResponse.cancelSource(sub));
          }
          return;
        }
        add(chunk);
        if (_conn.unsent > DoxHttpResponse.window) sub.pause(_conn.room());
      },
      onError: (Object e, StackTrace s) {
        DoxHttpResponse.cancelSource(sub).ignore();
        if (!finished.isCompleted) finished.completeError(e, s);
      },
      onDone: () {
        if (!finished.isCompleted) finished.complete();
      },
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

  /// the local address of the connection
  @override
  late final InternetAddress address = _localAddress();

  InternetAddress _localAddress() {
    Uint8List a = Uint8List(28);
    Uint32List len = Uint32List(1)..[0] = 28;
    if (c.getsockname(_conn.fd, a, len) < 0) return _conn.server.address;
    return InternetAddress.fromRawAddress(
      c.familyOf(a) == c.afInet ? a.sublist(4, 8) : a.sublist(8, 24),
    );
  }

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
