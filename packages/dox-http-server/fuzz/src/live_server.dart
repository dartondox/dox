import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:dox_http_server/src/connection/connection.dart' show Connection;

/// What the client does after it sent the input.
enum ClientEnd {
  /// shuts its write side: the answers still come, then the server closes
  halfClose,

  /// closes at once, maybe in the middle of a body
  reset,

  /// does nothing: the idle or body timeout of the server must close
  stay,
}

/// A [DoxHttpServer] on a loopback port of this process, with [App] as
/// the handler. The server runs in its own zone: an error of the server
/// itself (one that no code of the server caught, or one it gives to the
/// zone of `listen`) is a failure of the input. Without the zone such an
/// error stops the process.
class LiveServer {
  LiveServer([App? app]) : app = app ?? App();

  late DoxHttpServer server;

  /// the handler
  final App app;

  /// errors of the server since the last [check]
  final List<String> escaped = <String>[];

  /// a timeout of 1 s: an input in [ClientEnd.stay] waits for the sweep
  static const Duration timeout = Duration(seconds: 1);

  Future<void> start() {
    _catchRootErrors();
    Future<void>? started = runZonedGuarded<Future<void>>(_bind, _escape);
    return started!;
  }

  static ReceivePort? _rootErrors;

  /// The server's own ticks run in the root zone (the waker is a raw
  /// port), where no zone of the app can catch an error: in an app it
  /// stops the process. Here such an error goes to an error listener, the
  /// isolate goes on, and the input fails.
  void _catchRootErrors() {
    if (_rootErrors != null) return;
    ReceivePort port = _rootErrors = ReceivePort()..listen(_rootError);
    Isolate.current
      ..setErrorsFatal(false)
      ..addErrorListener(port.sendPort);
  }

  void _rootError(Object? message) {
    List<Object?> pair = message as List<Object?>;
    escaped.add(
      'uncaught error in the root zone (it stops the process of an app): '
      '${pair[0]}\n${pair[1]}',
    );
  }

  /// A new server, after a failure left the old one in a bad state.
  Future<void> restart() async {
    try {
      await server.close(force: true).timeout(const Duration(seconds: 2));
    } on Object {
      // the old server is broken: drop it
    }
    app.active = 0;
    escaped.clear();
    app.problems.clear();
    await start();
  }

  Future<void> _bind() async {
    server = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      // over 64 KiB (bufferBody) a body streams to the handler
      maxBodySize: 1024 * 1024,
      bodyTimeout: timeout,
      idleTimeout: timeout,
    );
    server.http2 = true;
    server.autoCompress = true;
    server.listen(app.handle);
  }

  void _escape(Object error, StackTrace stackTrace) {
    escaped.add('server error: ${error.runtimeType}: $error\n$stackTrace');
  }

  /// Sends [parts] on a new connection, one write each, then ends like
  /// [end]. Returns all bytes the server sent. Ends when the server closed
  /// the connection and every handler is done.
  Future<Uint8List> send(List<Uint8List> parts, ClientEnd end) async {
    Socket socket = await connect();
    Reader reader = Reader(socket);
    try {
      for (int i = 0; i < parts.length; i++) {
        socket.add(parts[i]);
        await socket.flush();
        // a turn of the event loop: the server reads the parts apart
        if (i < parts.length - 1) await Future<void>.delayed(Duration.zero);
      }
    } on SocketException {
      // the server closed first: allowed
    }
    await _end(socket, reader, end);
    await settle();
    return reader.bytes.takeBytes();
  }

  /// Like [send] for HTTP/2: the server closes an HTTP/2 connection at
  /// the client's half close, so the client first waits (at most 50 ms)
  /// for the handlers.
  Future<Uint8List> sendAndWait(List<Uint8List> parts, ClientEnd end) async {
    Socket socket = await connect();
    Reader reader = Reader(socket);
    try {
      for (int i = 0; i < parts.length; i++) {
        socket.add(parts[i]);
        await socket.flush();
        if (i < parts.length - 1) await Future<void>.delayed(Duration.zero);
      }
    } on SocketException {
      // the server closed first: allowed
    }
    if (end == ClientEnd.halfClose) {
      for (int i = 0; i < 50 && app.active > 0 && !reader.closed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await _end(socket, reader, end);
    await settle();
    return reader.bytes.takeBytes();
  }

  /// A client socket that resets at close (SO_LINGER 0): thousands of
  /// connections a second leave no TIME_WAIT ports behind, which ran the
  /// ports out on macOS. When they still run out, it waits and tries again.
  Future<Socket> connect() async {
    for (int i = 0; ; i++) {
      try {
        Socket socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        socket.setRawOption(
          RawSocketOption(
            RawSocketOption.levelSocket,
            Platform.isMacOS ? 0x80 : 13,
            Uint8List(8)..[0] = 1,
          ),
        );
        return socket;
      } on SocketException {
        if (i == 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }

  Future<void> _end(Socket socket, Reader reader, ClientEnd end) async {
    switch (end) {
      case ClientEnd.halfClose:
        try {
          await socket.close();
        } on SocketException {
          // the server closed first: allowed
        }
        await _closed(reader);
      case ClientEnd.reset:
        socket.destroy();
      case ClientEnd.stay:
        await _closed(reader);
    }
    socket.destroy();
  }

  /// Waits until the server closed the connection of [reader], or failed.
  Future<void> _closed(Reader reader) async {
    while (!reader.closed && escaped.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  /// Waits until the server holds no connection and no handler runs.
  /// Throws at once when the server failed: it may never get there.
  Future<void> settle() async {
    while (server.connectionsInfo().total > 0 || app.active > 0) {
      if (escaped.isNotEmpty) check();
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  /// Throws the first error of the server or of the requests since the
  /// last call.
  void check() {
    List<String> all = <String>[...escaped, ...app.problems];
    escaped.clear();
    app.problems.clear();
    if (all.isNotEmpty) throw StateError(all.first);
  }
}

/// Reads all bytes of a client socket.
class Reader {
  Reader(Socket socket) {
    socket.listen(bytes.add, onError: _error, onDone: _done);
    unawaited(socket.done.then<void>(_ignore, onError: _ignoreError));
  }

  final BytesBuilder bytes = BytesBuilder(copy: false);
  final Completer<void> done = Completer<void>();
  bool closed = false;

  void _error(Object error) => _done();

  void _done() {
    closed = true;
    if (!done.isCompleted) done.complete();
  }

  static void _ignore(Object? _) {}

  static void _ignoreError(Object error) {}
}

/// The handler: it reads all that an app reads, then answers. A read that
/// throws, or two reads that do not agree, is a problem of the server.
class App {
  App({this.maxMessageSize = 4096});

  /// the WebSocket message limit
  final int maxMessageSize;

  /// handlers that run now
  int active = 0;

  /// problems since the last [LiveServer.check]
  final List<String> problems = <String>[];

  /// the largest unsent backlog seen on a WebSocket connection
  int maxWsBacklog = 0;

  /// the WebSocket connection of the current input, if any
  Connection? wsConn;

  Future<void> handle(HttpRequest req) async {
    active++;
    try {
      await _serve(req as DoxHttpRequest);
    } on HttpException {
      // the client left or sent a bad body: allowed
      await _close(req);
    } on Object catch (e, s) {
      problems.add('handler: ${e.runtimeType}: $e\n$s');
      await _close(req);
    } finally {
      active--;
    }
  }

  /// ends the answer after an error, like the error handler of an app
  static Future<void> _close(HttpRequest req) async {
    try {
      await req.response.close();
    } on Object {
      // closed already, or the connection is gone
    }
  }

  void _problem(String what, Object e, StackTrace s) {
    problems.add('$what threw ${e.runtimeType}: $e\n$s');
  }

  /// what an app reads of a request
  void _read(DoxHttpRequest req) {
    Uri? uri;
    try {
      uri = req.uri;
    } on Object catch (e, s) {
      _problem('req.uri', e, s);
    }
    try {
      req.path;
      req.plainQuery();
    } on Object catch (e, s) {
      _problem('req.path', e, s);
    }
    String? host;
    int? port;
    try {
      host = req.headers.host;
      port = req.headers.port;
    } on Object catch (e, s) {
      _problem('headers.host', e, s);
    }
    try {
      Uri requested = req.requestedUri;
      String target = uri?.toString() ?? '';
      // origin form: the host header may not change the path or query.
      // Not for `//x`: Uri.parse reads x as a host there, like dart:io
      // (see findings).
      if (uri != null && target.startsWith('/') && !target.startsWith('//')) {
        if (requested.path != uri.path || requested.query != uri.query) {
          problems.add(
            'requestedUri $requested has another path or query than '
            'req.uri $uri (host header ${req.headers.value('host')})',
          );
        }
        if (host != null &&
            (requested.host != _bare(host).toLowerCase() ||
                requested.port != port)) {
          problems.add(
            'requestedUri $requested does not match headers.host $host '
            'and headers.port $port',
          );
        }
      }
    } on Object catch (e, s) {
      _problem('req.requestedUri', e, s);
    }
    try {
      req.headers.forEach(_header);
      req.headers.toString();
      req.headers.date;
      req.headers.ifModifiedSince;
      req.headers.chunkedTransferEncoding;
    } on Object catch (e, s) {
      _problem('headers', e, s);
    }
    try {
      req.headers.contentType;
    } on HttpException catch (e, s) {
      // dart:io too throws this for a bad value, not for two values
      if (!e.message.startsWith('Failed to parse')) {
        _problem('headers.contentType', e, s);
      }
    } on Object catch (e, s) {
      _problem('headers.contentType', e, s);
    }
    try {
      req.cookies;
      req.contentLength;
      req.persistentConnection;
      req.method;
      req.protocolVersion;
      req.connectionInfo?.remotePort;
    } on Object catch (e, s) {
      _problem('request fields', e, s);
    }
  }

  static String _bare(String host) => host.startsWith('[') && host.endsWith(']')
      ? host.substring(1, host.length - 1)
      : host;

  void _header(String name, List<String> values) {
    if (name.isEmpty) problems.add('a header with an empty name');
    for (String v in values) {
      if (v.contains('\r') || v.contains('\n')) {
        problems.add('header $name has a line break: ${jsonEncode(v)}');
      }
    }
  }

  Future<void> _serve(DoxHttpRequest req) async {
    _read(req);
    if (DoxWebSocket.isUpgradeRequest(req)) return _webSocket(req);
    int length = 0;
    int sum = 0;
    await for (List<int> part in req) {
      length += part.length;
      for (int b in part) {
        sum = (sum * 31 + b) & 0xfffffff;
      }
    }
    HttpResponse res = req.response;
    String path = req.path;
    if (path.contains('/s204')) {
      res.statusCode = 204;
    } else if (path.contains('/s304')) {
      res.statusCode = 304;
    }
    if (path.contains('/close')) res.persistentConnection = false;
    String line = 'ok ${req.method} $path $length $sum\n';
    String body = path.contains('/big') ? line * 64 : line;
    res.headers.set('x-method', req.method);
    res.headers.set('x-sum', _sum(utf8.encode(body)));
    if (path.contains('/stream')) {
      res.headers.set('x-stream', '1');
      int half = body.length ~/ 2;
      res.write(body.substring(0, half));
      await res.flush();
      res.write(body.substring(half));
    } else {
      res.write(body);
    }
    await res.close();
  }

  static String _sum(List<int> bytes) {
    int sum = 0;
    for (int b in bytes) {
      sum = (sum * 31 + b) & 0xfffffff;
    }
    return '$sum';
  }

  /// echoes each message; keeps the largest backlog seen
  Future<void> _webSocket(DoxHttpRequest req) async {
    Connection conn = req.connection as Connection;
    wsConn = conn;
    WebSocket socket = await DoxWebSocket.upgrade(
      req,
      maxMessageSize: maxMessageSize,
    );
    // a WebSocket has no idle timeout: the ping closes it when the client
    // stays and sends nothing ([ClientEnd.stay])
    socket.pingInterval = LiveServer.timeout;
    await for (Object? message in socket) {
      if (conn.unsent > maxWsBacklog) maxWsBacklog = conn.unsent;
      if (message is String || message is List<int>) socket.add(message);
    }
    if (conn.unsent > maxWsBacklog) maxWsBacklog = conn.unsent;
  }
}
