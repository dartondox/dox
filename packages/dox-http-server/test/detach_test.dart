import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;
import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

late DoxHttpServer server;
late Future<void> Function(HttpRequest req) handler;

const Duration limit = Duration(seconds: 10);

/// one raw connection: sends [text], returns the socket and all it reads
Future<(Socket, Future<String>)> open(String text) async {
  Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
  s.write(text);
  Future<String> all = s.cast<List<int>>().transform(latin1.decoder).join();
  return (s, all);
}

const String head = 'GET /x HTTP/1.1\r\nHost: a\r\n\r\n';

void main() {
  setUp(() async {
    server = await DoxHttpServer.bind(0, address: InternetAddress.loopbackIPv4);
    server.listen((HttpRequest req) => handler(req), onError: (Object _) {});
  });

  tearDown(() => server.close(force: true));

  test('writeHeaders false: raw bytes both ways, from the bytes after '
      'the head', () async {
    handler = (HttpRequest req) async {
      Socket s = await req.response.detachSocket(writeHeaders: false);
      s.write('HTTP/1.1 200 OK\r\n\r\n');
      // echo until the client sends a dot
      s.listen((Uint8List bytes) {
        s.add(bytes);
        if (bytes.contains(46)) s.close();
      });
    };
    var (Socket c, Future<String> all) = await open('${head}abc');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    c.write('def.');
    String out = await all.timeout(limit);
    expect(out, 'HTTP/1.1 200 OK\r\n\r\nabcdef.');
    c.destroy();
  });

  test('writeHeaders true writes the head as set, no framing', () async {
    handler = (HttpRequest req) async {
      req.response
        ..statusCode = HttpStatus.switchingProtocols
        ..headers.set('upgrade', 'x-raw')
        ..headers.set('connection', 'Upgrade');
      Socket s = await req.response.detachSocket();
      s.write('hello');
      await s.close();
    };
    var (Socket c, Future<String> all) = await open(head);
    String out = await all.timeout(limit);
    expect(out, startsWith('HTTP/1.1 101 Switching Protocols\r\n'));
    expect(out.toLowerCase(), contains('upgrade: x-raw\r\n'));
    expect(out.toLowerCase(), contains('connection: upgrade\r\n'));
    expect(out.toLowerCase(), isNot(contains('content-length')));
    expect(out.toLowerCase(), isNot(contains('transfer-encoding')));
    expect(out, endsWith('\r\n\r\nhello'));
    c.destroy();
  });

  test('dart:io WebSocketTransformer.upgrade works on it', () async {
    handler = (HttpRequest req) async {
      WebSocket ws = await WebSocketTransformer.upgrade(req);
      ws.listen(ws.add);
    };
    WebSocket ws = await WebSocket.connect('ws://127.0.0.1:${server.port}/');
    StreamIterator<dynamic> next = StreamIterator<dynamic>(ws);
    ws.add('hello');
    expect(await next.moveNext().timeout(limit), isTrue);
    expect(next.current, 'hello');
    String big = 'y' * 300000;
    ws.add(big);
    expect(await next.moveNext().timeout(limit), isTrue);
    expect(next.current, big);
    await ws.close(4000, 'bye');
  });

  test('WebSocket.fromUpgradedSocket on a detached socket', () async {
    handler = (HttpRequest req) async {
      String key = req.headers.value('sec-websocket-key')!;
      Socket s = await req.response.detachSocket(writeHeaders: false);
      s.write(
        'HTTP/1.1 101 Switching Protocols\r\n'
        'Upgrade: websocket\r\nConnection: Upgrade\r\n'
        'Sec-WebSocket-Accept: ${_accept(key)}\r\n\r\n',
      );
      WebSocket ws = WebSocket.fromUpgradedSocket(s, serverSide: true);
      ws.listen(ws.add);
    };
    WebSocket ws = await WebSocket.connect('ws://127.0.0.1:${server.port}/');
    StreamIterator<dynamic> next = StreamIterator<dynamic>(ws);
    ws.add(<int>[1, 2, 3]);
    expect(await next.moveNext().timeout(limit), isTrue);
    expect(next.current, <int>[1, 2, 3]);
    await ws.close();
  });

  test('a 101 that is not detached goes out as 500', () async {
    handler = (HttpRequest req) async {
      req.response.statusCode = HttpStatus.switchingProtocols;
      await req.response.close();
    };
    var (Socket c, Future<String> all) = await open(
      'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
    );
    expect(await all.timeout(limit), startsWith('HTTP/1.1 500 '));
    c.destroy();
  });

  test('detach after the head went out: StateError', () async {
    Completer<Object> error = Completer<Object>();
    handler = (HttpRequest req) async {
      req.response.write('x');
      await req.response.flush();
      try {
        await req.response.detachSocket();
      } on Object catch (e) {
        error.complete(e);
      }
      await req.response.close();
    };
    var (Socket c, Future<String> all) = await open(
      'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
    );
    expect(await error.future.timeout(limit), isA<StateError>());
    await all.timeout(limit);
    c.destroy();
  });

  test(
    'the server destroys a detached socket: the client sees the end',
    () async {
      handler = (HttpRequest req) async {
        Socket s = await req.response.detachSocket(writeHeaders: false);
        s.destroy();
      };
      var (Socket c, Future<String> all) = await open(head);
      expect(await all.timeout(limit), '');
      c.destroy();
    },
  );

  test(
    'a half close of the client ends the stream; writes still go out',
    () async {
      handler = (HttpRequest req) async {
        Socket s = await req.response.detachSocket(writeHeaders: false);
        List<int> got = <int>[];
        await s.listen(got.addAll).asFuture<void>();
        s.add(got.reversed.toList());
        await s.close();
      };
      var (Socket c, Future<String> all) = await open('${head}abc');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await c.close();
      expect(await all.timeout(limit), 'cba');
      c.destroy();
    },
  );

  test('a graceful close does not wait for a detached socket; force '
      'drops it', () async {
    Completer<Socket> detached = Completer<Socket>();
    handler = (HttpRequest req) async {
      detached.complete(await req.response.detachSocket(writeHeaders: false));
    };
    var (Socket c, Future<String> all) = await open(head);
    Socket s = await detached.future.timeout(limit);
    await server.close().timeout(limit);
    // it still works after the close
    s.write('still');
    await s.flush();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await server.close(force: true);
    expect(await all.timeout(limit), 'still');
    await s.done.timeout(limit);
    c.destroy();
  });
}

/// the Sec-WebSocket-Accept of [key] (RFC 6455 4.2.2)
String _accept(String key) => base64.encode(
  sha1
      .convert(ascii.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
      .bytes,
);
