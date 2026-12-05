// Shared helpers for the tests ported from dart-lang/sdk tests/standalone/io.
// Every server binds to an ephemeral port and closes in a tearDown.
// The files of this folder are the dart:io port of dox_http_native (its
// test/dart_io), run against DoxHttpServer: the two servers pass the same
// checks. A skip names a difference from dart:io that both servers have.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

/// Binds a native server on [host] port 0, listens with [handler], and closes
/// it (force) when the test ends.
Future<DoxHttpServer> serve(
  void Function(HttpRequest request) handler, {
  String host = '127.0.0.1',
  Duration? idleTimeout,
  int? maxBodySize,
  bool autoCompress = false,
}) async {
  DoxHttpServer server = await DoxHttpServer.bind(
    0,
    address: host,
    idleTimeout: idleTimeout ?? const Duration(seconds: 30),
    maxBodySize: maxBodySize ?? (1 << 30),
  );
  server.autoCompress = autoCompress;
  addTearDown(() => server.close(force: true));
  server.listen(handler);
  return server;
}

/// A client that is closed (force) when the test ends.
HttpClient newClient() {
  HttpClient client = HttpClient();
  addTearDown(() => client.close(force: true));
  return client;
}

/// Sends [request] as latin1 on a raw socket. Returns everything that the
/// server sends until it closes the connection or [wait] passes. When all
/// that came is whole answers (see [wholeAnswers]), it waits only 200 ms
/// more for other bytes: a keep-alive connection does not close. When
/// [wait] passes first, the test fails (a hang must not pass a check),
/// unless [mayHang] (the test checks what came before a stop).
Future<String> raw(
  int port,
  Object request, {
  Duration wait = const Duration(seconds: 3),
  Iterable<Object>? chunks,
  bool mayHang = false,
}) async {
  Socket socket = await Socket.connect('127.0.0.1', port);
  StringBuffer out = StringBuffer();
  Completer<void> done = Completer<void>();
  bool sent = false;
  Timer? quiet;
  void check() {
    quiet?.cancel();
    if (sent && wholeAnswers(out.toString())) {
      quiet = Timer(const Duration(milliseconds: 200), () {
        if (!done.isCompleted) done.complete();
      });
    }
  }

  socket.listen(
    (List<int> data) {
      out.write(latin1.decode(data));
      check();
    },
    onError: (Object _) {},
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
  );
  void send(Object o) =>
      o is List<int> ? socket.add(o) : socket.add(latin1.encode(o as String));
  try {
    send(request);
    await socket.flush();
    if (chunks != null) {
      for (Object c in chunks) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        send(c);
        await socket.flush();
      }
    }
  } on SocketException {
    // the server closed already (for example a bad request)
  }
  sent = true;
  check();
  await done.future.timeout(
    wait,
    onTimeout: () {
      if (!mayHang) {
        socket.destroy();
        throw TimeoutException('no close and no whole answer: $out', wait);
      }
    },
  );
  quiet?.cancel();
  socket.destroy();
  return out.toString();
}

/// [text] is one or more whole HTTP/1.1 answers and nothing more: each
/// head is complete, and so is each body (by its Content-Length, or the
/// last chunk). An answer that ends only at the close, an informational
/// answer last (more must come), or an answer to HEAD (its length has no
/// body) is not whole: then [raw] waits as before.
bool wholeAnswers(String text) {
  int at = 0;
  if (text.isEmpty) return false;
  while (at < text.length) {
    int end = text.indexOf('\r\n\r\n', at);
    if (end < 0) return false;
    String head = text.substring(at, end);
    at = end + 4;
    int status = statusOf(head);
    head = head.toLowerCase();
    if (status == 0) return false;
    if (status < 200) {
      if (at == text.length) return false;
      continue;
    }
    if (status == 204 || status == 304) continue;
    if (head.contains('\r\ntransfer-encoding: chunked')) {
      // the last chunk: first, or after the CRLF of a chunk
      int last = text.startsWith('0\r\n\r\n', at)
          ? at - 2
          : text.indexOf('\r\n0\r\n\r\n', at);
      if (last < 0) return false;
      at = last + 7;
      continue;
    }
    RegExpMatch? m = RegExp(r'\r\ncontent-length: *(\d+)').firstMatch(head);
    if (m == null) return false;
    at += int.parse(m.group(1)!);
    if (at > text.length) return false;
  }
  return at == text.length;
}

/// The status code of the first response in [response], or 0 when empty.
int statusOf(String response) {
  RegExpMatch? m = RegExp(r'^HTTP/1\.[01] (\d{3})').firstMatch(response);
  return m == null ? 0 : int.parse(m.group(1)!);
}

/// Reads the whole response and returns it as a string.
Future<String> body(Stream<List<int>> s) => utf8.decodeStream(s);

/// A server for the tests that do `server.first`: binds, and gives the port
/// and the future of the first request.
Future<(int, Future<HttpRequest>)> serveFirst({
  String host = '127.0.0.1',
}) async {
  Completer<HttpRequest> first = Completer<HttpRequest>();
  DoxHttpServer server = await serve((HttpRequest r) {
    if (!first.isCompleted) first.complete(r);
  }, host: host);
  return (server.port, first.future);
}

/// A server that upgrades every request to a WebSocket (a request that is no
/// upgrade gets 400) and gives the socket to [onSocket].
Future<DoxHttpServer> serveWebSockets(
  void Function(WebSocket webSocket) onSocket, {
  String? protocol,
  int maxMessageSize = 16 * 1024 * 1024,
}) {
  return serve((HttpRequest request) async {
    if (!DoxWebSocket.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    onSocket(
      await DoxWebSocket.upgrade(
        request as DoxHttpRequest,
        protocol: protocol,
        maxMessageSize: maxMessageSize,
      ),
    );
  });
}

String wsUrl(DoxHttpServer server, [String path = '/']) =>
    'ws://127.0.0.1:${server.port}$path';
