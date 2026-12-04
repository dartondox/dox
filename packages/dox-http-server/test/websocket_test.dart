import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

late DartHttpServer server;
late Future<void> Function(DartRequest req) handler;

String get url => 'ws://127.0.0.1:${server.port}/ws';

/// echoes each message, with [maxMessageSize]
Future<void> Function(DartRequest) echo({int max = 16 * 1024 * 1024}) {
  return (DartRequest req) async {
    WebSocket ws = await DartWebSocket.upgrade(req, maxMessageSize: max);
    ws.listen(ws.add);
  };
}

void main() {
  setUp(() async {
    handler = echo();
    server = await DartHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
    );
    server.listen((HttpRequest req) => handler(req as DartRequest));
  });

  tearDown(() => server.close(force: true));

  test('echo text and binary, then a close code', () async {
    Completer<WebSocket> serverSide = Completer<WebSocket>();
    handler = (DartRequest req) async {
      WebSocket s = await DartWebSocket.upgrade(req);
      serverSide.complete(s);
      s.listen(s.add);
    };
    WebSocket ws = await WebSocket.connect(url);
    StreamController<dynamic> got = StreamController<dynamic>();
    // a listener that never pauses: the client then sees the close frame
    ws.listen(got.add, onDone: got.close);
    StreamIterator<dynamic> next = StreamIterator<dynamic>(got.stream);
    ws.add('hello');
    expect(await next.moveNext(), isTrue);
    expect(next.current, 'hello');
    ws.add(<int>[1, 2, 3]);
    expect(await next.moveNext(), isTrue);
    expect(next.current, <int>[1, 2, 3]);
    String big = 'x' * 200000;
    ws.add(big);
    expect(await next.moveNext(), isTrue);
    expect(next.current, big);
    await ws.close(4000, 'bye');
    WebSocket s = await serverSide.future;
    await s.done;
    expect(s.closeCode, 4000);
    expect(s.closeReason, 'bye');
  });

  test('the server closes: the client gets the code', () async {
    Completer<WebSocket> serverSide = Completer<WebSocket>();
    handler = (DartRequest req) async {
      serverSide.complete(await DartWebSocket.upgrade(req));
    };
    WebSocket ws = await WebSocket.connect(url);
    Future<void> clientDone = ws.drain<void>();
    WebSocket s = await serverSide.future;
    await s.close(4001, 'done');
    await clientDone;
    expect(ws.closeCode, 4001);
    expect(ws.closeReason, 'done');
    expect(s.readyState, WebSocket.closed);
  });

  test('a message over the limit closes with 1009', () async {
    handler = echo(max: 1000);
    WebSocket ws = await WebSocket.connect(url);
    ws.add('x' * 2000);
    await ws.drain<void>();
    expect(ws.closeCode, WebSocketStatus.messageTooBig);
  });

  test('an unmasked frame closes with 1002', () async {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.add(
      latin1.encode(
        'GET /ws HTTP/1.1\r\nhost: x\r\nupgrade: websocket\r\n'
        'connection: Upgrade\r\nsec-websocket-version: 13\r\n'
        'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
      ),
    );
    s.add(<int>[0x81, 0x02, 0x68, 0x69]); // "hi", not masked
    BytesBuilder out = BytesBuilder();
    await s
        .listen(out.add)
        .asFuture<void>()
        .timeout(const Duration(seconds: 5));
    s.destroy();
    Uint8List bytes = out.takeBytes();
    String text = latin1.decode(bytes);
    expect(text, startsWith('HTTP/1.1 101 Switching Protocols\r\n'));
    // the accept key of the RFC 6455 example
    expect(
      text,
      contains('sec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo='),
    );
    int body = text.indexOf('\r\n\r\n') + 4;
    // close frame: 0x88, length 2, code 1002
    expect(bytes.sublist(body), <int>[0x88, 0x02, 0x03, 0xea]);
  });

  test('frames split over reads, fragments and ping', () async {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.add(
      latin1.encode(
        'GET /ws HTTP/1.1\r\nhost: x\r\nupgrade: websocket\r\n'
        'connection: Upgrade\r\nsec-websocket-version: 13\r\n'
        'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
      ),
    );
    List<int> mask = <int>[1, 2, 3, 4];
    List<int> frame(int b0, List<int> data) => <int>[
      b0,
      0x80 | data.length,
      ...mask,
      for (int i = 0; i < data.length; i++) data[i] ^ mask[i & 3],
    ];
    List<int> all = <int>[
      ...frame(0x01, utf8.encode('hel')), // text, not fin
      ...frame(0x89, <int>[7]), // ping between fragments
      ...frame(0x80, utf8.encode('lo')), // continuation, fin
    ];
    for (int b in all) {
      s.add(<int>[b]);
      await s.flush();
    }
    // after the echo: a message that comes after a close is dropped
    await Future<void>.delayed(const Duration(milliseconds: 200));
    s.add(frame(0x88, <int>[0x03, 0xe8])); // close 1000
    BytesBuilder out = BytesBuilder();
    await s
        .listen(out.add)
        .asFuture<void>()
        .timeout(const Duration(seconds: 5));
    s.destroy();
    Uint8List bytes = out.takeBytes();
    String text = latin1.decode(bytes);
    int body = text.indexOf('\r\n\r\n') + 4;
    expect(bytes.sublist(body), <int>[
      0x8a, 0x01, 7, // pong
      0x81, 0x05, ...utf8.encode('hello'), // the echo
      0x88, 0x02, 0x03, 0xe8, // close 1000
    ]);
  });

  test('not an upgrade: 400', () async {
    handler = (DartRequest req) async {
      await expectLater(
        DartWebSocket.upgrade(req),
        throwsA(isA<WebSocketException>()),
      );
    };
    HttpClient client = HttpClient();
    HttpClientResponse res = await (await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.port}/ws'),
    )).close();
    expect(res.statusCode, 400);
    await res.drain<void>();
    client.close();
  });

  test('protocol: only one the client offered', () async {
    handler = (DartRequest req) async {
      WebSocket ws = await DartWebSocket.upgrade(req, protocol: 'chat');
      ws.listen(ws.add);
    };
    WebSocket ws = await WebSocket.connect(url, protocols: <String>['chat']);
    expect(ws.protocol, 'chat');
    await ws.close();
  });

  test('graceful server close sends 1001', () async {
    WebSocket ws = await WebSocket.connect(url);
    Future<void> clientDone = ws.drain<void>();
    await server.close();
    await clientDone;
    expect(ws.closeCode, WebSocketStatus.goingAway);
  });

  test('pingInterval drops a client that never answers', () async {
    Completer<WebSocket> serverSide = Completer<WebSocket>();
    handler = (DartRequest req) async {
      WebSocket ws = await DartWebSocket.upgrade(req);
      ws.pingInterval = const Duration(milliseconds: 100);
      serverSide.complete(ws);
    };
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.add(
      latin1.encode(
        'GET /ws HTTP/1.1\r\nhost: x\r\nupgrade: websocket\r\n'
        'connection: Upgrade\r\nsec-websocket-version: 13\r\n'
        'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
      ),
    );
    Future<void> read = s.drain<void>();
    WebSocket ws = await serverSide.future;
    await ws.done.timeout(const Duration(seconds: 5));
    expect(ws.closeCode, WebSocketStatus.goingAway);
    s.destroy();
    await read.catchError((Object _) {});
  });
}
