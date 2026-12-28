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

  for (String end in <String>['fails', 'loses its client']) {
    test('addStream has the error when it $end and onCancel throws', () async {
      Completer<Object?> result = Completer<Object?>();
      handler = (HttpRequest req) async {
        Socket s = await req.response.detachSocket(writeHeaders: false);
        StreamController<List<int>> source = StreamController<List<int>>(
          onCancel: () => throw StateError('cancel'),
        );
        source.add(utf8.encode('first'));
        Timer? timer;
        if (end == 'fails') {
          source.addError(StateError('source'));
        } else {
          timer = Timer.periodic(
            const Duration(milliseconds: 10),
            (_) => source.add(Uint8List(1000)),
          );
        }
        try {
          await s.addStream(source.stream);
          result.complete();
        } catch (e) {
          result.complete(e);
        }
        timer?.cancel();
        s.destroy();
      };
      Socket c = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      c.listen((_) => c.destroy(), onError: (Object _) {});
      c.write(head);
      Object? error = await result.future.timeout(limit);
      expect('$error', 'Bad state: ${end == 'fails' ? 'source' : 'cancel'}');
      // an error that nobody handles comes later
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
  }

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

  test('a detach while a graceful close waits: the close completes', () async {
    Completer<void> started = Completer<void>();
    Completer<void> go = Completer<void>();
    Completer<Socket> detached = Completer<Socket>();
    handler = (HttpRequest req) async {
      started.complete();
      await go.future;
      detached.complete(await req.response.detachSocket(writeHeaders: false));
    };
    var (Socket c, Future<String> all) = await open(head);
    await started.future.timeout(limit);
    Future<void> closed = server.close();
    go.complete();
    await closed.timeout(limit);
    (await detached.future).destroy();
    await all.timeout(limit);
    c.destroy();
  });

  test('a half close before the detach: the answer still goes out', () async {
    handler = (HttpRequest req) async {
      // the EOF of the client comes before the detach
      await Future<void>.delayed(const Duration(milliseconds: 100));
      Socket s = await req.response.detachSocket(writeHeaders: false);
      s.write('late answer');
      await s.close();
    };
    Socket c = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    c.write(head);
    await c.flush();
    Future<String> all = c.cast<List<int>>().transform(latin1.decoder).join();
    await c.close();
    expect(await all.timeout(limit), 'late answer');
    c.destroy();
  });

  test(
    'a half close before the detach: bytes after the head still come',
    () async {
      Completer<String> got = Completer<String>();
      handler = (HttpRequest req) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        Socket s = await req.response.detachSocket(writeHeaders: false);
        got.complete(
          await s.cast<List<int>>().transform(latin1.decoder).join(),
        );
        s.destroy();
      };
      Socket c = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      c.write('${head}EXTRA');
      await c.flush();
      unawaited(c.drain<void>().catchError((Object _) {}));
      await c.close();
      expect(await got.future.timeout(limit), 'EXTRA');
      c.destroy();
    },
  );

  test(
    'a chunked body: the bytes the body did not take go to the socket',
    () async {
      // over 1 MiB (`bufferBody`): the body streams, the handler runs first
      const int size = 3 << 20;
      const String tail = '\r\n0\r\n\r\nEND';
      Completer<(int, String)> got = Completer<(int, String)>();
      handler = (HttpRequest req) async {
        int body = 0;
        req.listen((List<int> part) => body += part.length);
        Socket s = await req.response.detachSocket(writeHeaders: false);
        StringBuffer raw = StringBuffer();
        s.listen((Uint8List b) {
          raw.write(latin1.decode(b));
          if (raw.toString().endsWith('END')) {
            got.complete((body, raw.toString()));
            s.destroy();
          }
        });
      };
      var (Socket c, Future<String> all) = await open(
        'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n'
        '${size.toRadixString(16)}\r\n${'a' * size}$tail',
      );
      var (int body, String raw) = await got.future.timeout(limit);
      expect(raw, endsWith(tail));
      expect(body + raw.length, size + tail.length);
      await all.timeout(limit);
      c.destroy();
    },
  );

  test('backpressure: a slow reader holds at most a few MiB', () async {
    Completer<int> most = Completer<int>();
    handler = (HttpRequest req) async {
      Socket s = await req.response.detachSocket(writeHeaders: false);
      int seen = 0;
      // takes one part per 2 ms: the client must be slowed down
      await for (Uint8List b in s) {
        seen += b.length;
        await Future<void>.delayed(const Duration(milliseconds: 2));
        if (seen >= 8 << 20) break;
      }
      most.complete(seen);
      s.destroy();
    };
    Socket c = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    c.write(head);
    Uint8List block = Uint8List(64 * 1024);
    int sent = 0;
    unawaited(c.drain<void>().catchError((Object _) {}));
    Future<void> pump() async {
      try {
        while (!most.isCompleted) {
          c.add(block);
          sent += block.length;
          await c.flush();
        }
      } on Object {
        // the server dropped it at the end
      }
    }

    unawaited(pump());
    await most.future.timeout(const Duration(seconds: 60));
    // the kernel buffers hold a few MiB; with no backpressure the client
    // would be far ahead
    expect(sent, lessThan(24 << 20));
    c.destroy();
  });
}

/// the Sec-WebSocket-Accept of [key] (RFC 6455 4.2.2)
String _accept(String key) => base64.encode(
  sha1
      .convert(ascii.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
      .bytes,
);
