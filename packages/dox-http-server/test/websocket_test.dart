import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

late DoxHttpServer server;
late Future<void> Function(DoxHttpRequest req) handler;

String get url => 'ws://127.0.0.1:${server.port}/ws';

/// echoes each message, with [maxMessageSize]
Future<void> Function(DoxHttpRequest) echo({int max = 16 * 1024 * 1024}) {
  return (DoxHttpRequest req) async {
    WebSocket ws = await DoxWebSocket.upgrade(req, maxMessageSize: max);
    ws.listen(ws.add);
  };
}

void main() {
  setUp(() async {
    handler = echo();
    server = await DoxHttpServer.bind(0, address: InternetAddress.loopbackIPv4);
    server.listen((HttpRequest req) => handler(req as DoxHttpRequest));
  });

  tearDown(() => server.close(force: true));

  test('echo text and binary, then a close code', () async {
    Completer<WebSocket> serverSide = Completer<WebSocket>();
    handler = (DoxHttpRequest req) async {
      WebSocket s = await DoxWebSocket.upgrade(req);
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
    handler = (DoxHttpRequest req) async {
      serverSide.complete(await DoxWebSocket.upgrade(req));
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

  test('requestBodyBudget: the parts of the messages of all sockets '
      'together; past it the socket closes with 1013', () async {
    // ws-fragment-bomb: parts with no end on many sockets. Each socket is
    // under maxMessageSize, but all together had no limit.
    server.requestBodyBudget = 250;
    Future<Socket> open() async {
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      s.add(
        latin1.encode(
          'GET /ws HTTP/1.1\r\nhost: x\r\nupgrade: websocket\r\n'
          'connection: Upgrade\r\nsec-websocket-version: 13\r\n'
          'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
        ),
      );
      return s;
    }

    List<int> mask = <int>[1, 2, 3, 4];
    List<int> frame(int b0, List<int> data) => <int>[
      b0,
      0x80 | data.length,
      ...mask,
      for (int i = 0; i < data.length; i++) data[i] ^ mask[i & 3],
    ];
    Future<void> held(int bytes) async {
      DateTime end = DateTime.now().add(const Duration(seconds: 5));
      while (server.bodiesHeld != bytes) {
        if (DateTime.now().isAfter(end)) {
          fail('the server holds ${server.bodiesHeld}, not $bytes');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    List<int> part = List<int>.filled(100, 0x41);
    // two parts of a message with no end: 200 bytes are kept
    Socket a = await open();
    a.listen((_) {}, onError: (Object _) {});
    a.add(frame(0x01, part));
    a.add(frame(0x00, part));
    await held(200);
    // a part on a second socket passes 250: 1013, and its bytes go
    Socket b = await open();
    b.add(frame(0x01, part));
    BytesBuilder out = BytesBuilder();
    await b
        .listen(out.add, onError: (Object _) {})
        .asFuture<void>()
        .timeout(const Duration(seconds: 5));
    b.destroy();
    Uint8List bytes = out.takeBytes();
    expect(bytes.sublist(bytes.length - 4), <int>[0x88, 0x02, 0x03, 0xf5]);
    await held(200);
    // a message in one frame is not kept: it is echoed
    WebSocket whole = await WebSocket.connect(url);
    whole.add('hi');
    expect(await whole.first, 'hi');
    // the end of the message: nothing is kept
    a.add(frame(0x80, part));
    await held(0);
    // a socket that leaves with parts gives the bytes back
    a.add(frame(0x02, part));
    await held(100);
    a.destroy();
    await held(0);
  });

  test('pings with no read: past 16 KiB unsent no new pong', () async {
    // a client that sends pings and reads no pongs (ws-pong-flood): the
    // server must not hold a pong for every ping
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.add(
      latin1.encode(
        'GET /ws HTTP/1.1\r\nhost: x\r\nupgrade: websocket\r\n'
        'connection: Upgrade\r\nsec-websocket-version: 13\r\n'
        'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
      ),
    );
    // 500,000 pings of 125 bytes: 63 MB of pongs, far more than the
    // kernel buffers take, and less than the 64 MiB message backlog limit
    int pings = 500000;
    List<int> one = <int>[
      0x89,
      0x80 | 125,
      0,
      0,
      0,
      0,
      ...List<int>.filled(125, 7),
    ];
    Uint8List batch = Uint8List(one.length * 1000);
    for (int i = 0; i < 1000; i++) {
      batch.setRange(i * one.length, (i + 1) * one.length, one);
    }
    // a 1008 for the backlog closes the socket with no close frame
    bool ended = false;
    StreamSubscription<Uint8List> sub = s.listen(
      (Uint8List _) {},
      onDone: () => ended = true,
      onError: (Object _) => ended = true,
    );
    sub.pause();
    for (int i = 0; i < pings ~/ 1000; i++) {
      s.add(batch);
      await s.flush();
    }
    // now read all: the pongs the server sent, and no 1008 close
    int got = 0;
    bool closed = false;
    Completer<void> idle = Completer<void>();
    Timer quiet = Timer(const Duration(seconds: 2), idle.complete);
    sub.onData((Uint8List b) {
      got += b.length;
      // the server sends only pongs (0x8a, payload of 7s): 0x88 is a close
      if (b.contains(0x88)) closed = true;
      quiet.cancel();
      quiet = Timer(const Duration(milliseconds: 500), () {
        if (!idle.isCompleted) idle.complete();
      });
    });
    sub.resume();
    await idle.future.timeout(const Duration(seconds: 20));
    bool endedBefore = ended;
    s.destroy();
    expect(got, lessThan(pings * 127 ~/ 2));
    expect(closed, isFalse, reason: 'no close frame');
    expect(endedBefore, isFalse, reason: 'no 1008 close');
  });

  test(
    'a ping behind a big unsent message still gets a pong at once',
    () async {
      // a busy client that reads slowly: its keepalive needs a pong, though
      // more than [pongCap] is unsent
      int big = 4 * 1024 * 1024;
      handler = (DoxHttpRequest req) async {
        WebSocket ws = await DoxWebSocket.upgrade(req);
        ws.add(Uint8List(big));
        ws.listen((Object? _) => ws.add(Uint8List(big)));
      };
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder got = BytesBuilder(copy: false);
      StreamSubscription<Uint8List> sub = s.listen(got.add);
      s.add(
        latin1.encode(
          'GET /ws HTTP/1.1\r\nhost: x\r\nupgrade: websocket\r\n'
          'connection: Upgrade\r\nsec-websocket-version: 13\r\n'
          'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
        ),
      );
      // the first message fills the kernel buffers, the rest waits unsent
      sub.pause();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // a ping, then "go": the app sends a second big message
      s.add(<int>[0x89, 0x80, 0, 0, 0, 0, 0x81, 0x82, 0, 0, 0, 0, 0x67, 0x6f]);
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      sub.resume();
      while (got.length < 2 * big) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      Uint8List all = got.takeBytes();
      s.destroy();
      // the messages are zeros: the first 0x8a is the pong, between them
      int pong = all.indexOf(0x8a);
      expect(pong, greaterThan(0));
      expect(pong, lessThan(big + 1024));
    },
  );

  test('not an upgrade: 400', () async {
    handler = (DoxHttpRequest req) async {
      await expectLater(
        DoxWebSocket.upgrade(req),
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
    handler = (DoxHttpRequest req) async {
      WebSocket ws = await DoxWebSocket.upgrade(req, protocol: 'chat');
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
    handler = (DoxHttpRequest req) async {
      WebSocket ws = await DoxWebSocket.upgrade(req);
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

  test('every payload length comes back the same (text and binary)', () async {
    WebSocket ws = await WebSocket.connect(url);
    StreamIterator<dynamic> next = StreamIterator<dynamic>(ws);
    // 0 to 300 bytes: the 8-byte unmask path at each alignment and tail
    for (int n = 0; n <= 300; n++) {
      String text = String.fromCharCodes(
        List<int>.generate(n, (int i) => 32 + (i * 7 + n) % 95),
      );
      ws.add(text);
      Uint8List bytes = Uint8List.fromList(
        List<int>.generate(n, (int i) => (i * 31 + n) & 0xff),
      );
      ws.add(bytes);
      expect(await next.moveNext(), isTrue);
      expect(next.current, text, reason: 'text of $n bytes');
      expect(await next.moveNext(), isTrue);
      expect(next.current, bytes, reason: 'binary of $n bytes');
    }
    ws.add('héllo ✓ 😀');
    expect(await next.moveNext(), isTrue);
    expect(next.current, 'héllo ✓ 😀');
    await ws.close();
  });

  test('text from the client: all UTF-8 widths, on both sides of 64 '
      'bytes', () async {
    WebSocket ws = await WebSocket.connect(url);
    StreamIterator<dynamic> next = StreamIterator<dynamic>(ws);
    for (String unit in <String>['é', '✓', '😀', 'abcdefg é✓😀']) {
      for (int bytes in <int>[40, 60, 63, 64, 65, 70, 300, 5000]) {
        // ASCII in front: each width starts at each place around 64
        for (int pad = 0; pad < 4; pad++) {
          int n = (bytes - pad) ~/ utf8.encode(unit).length;
          String text = 'x' * pad + unit * n;
          ws.add(text);
          expect(await next.moveNext(), isTrue);
          expect(next.current, text, reason: '$unit $bytes $pad');
        }
      }
    }
    await ws.close();
  });

  test('bad UTF-8 closes with 1007, short and long, whole and in '
      'fragments', () async {
    for (int n in <int>[10, 63, 64, 65, 120]) {
      for (bool whole in <bool>[true, false]) {
        Socket s = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        s.add(
          latin1.encode(
            'GET /ws HTTP/1.1\r\nhost: x\r\nupgrade: websocket\r\n'
            'connection: Upgrade\r\nsec-websocket-version: 13\r\n'
            'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
          ),
        );
        List<int> data = <int>[for (int i = 1; i < n; i++) 0x61, 0xff];
        // the mask is 0, so the bytes stay as they are
        List<int> head(int b0, int length) => <int>[
          b0, 0x80 | length, 0, 0, 0, 0, //
        ];
        s.add(
          whole
              ? <int>[...head(0x81, n), ...data]
              : <int>[
                  ...head(0x01, 5),
                  ...data.take(5),
                  ...head(0x80, n - 5),
                  ...data.skip(5),
                ],
        );
        BytesBuilder out = BytesBuilder();
        await s
            .listen(out.add)
            .asFuture<void>()
            .timeout(const Duration(seconds: 5));
        s.destroy();
        Uint8List bytes = out.takeBytes();
        int body = latin1.decode(bytes).indexOf('\r\n\r\n') + 4;
        // close frame, code 1007
        expect(bytes.sublist(body), <int>[
          0x88, 0x02, 0x03, 0xef, //
        ], reason: '$n $whole');
      }
    }
  });

  test('text from the server is the same bytes as utf8.encode', () async {
    List<String> texts = <String>[
      '',
      'a',
      'é',
      '✓',
      '😀',
      'abcdefghijklmnopqrstuvwxyz😀', // ASCII run of 4s, then an emoji
      'สวัสดี' * 21, // 126 chars, 378 bytes: a bigger head than its length
      'x' * 125,
      'x' * 124 + 'é', // 126 bytes: the head grows past the guess
      'é' * 32767 + 'x', // 65535 bytes
      'é' * 32768, // 65536 bytes: the 10-byte head
      'abc\ud800def', // a lone high surrogate
      'abc\udc00', // a lone low surrogate
      '\ud83d', // a high surrogate at the end
      'x' * 200000 + '✓',
      // 65536 units or more: encoded in parts of 16384 units
      'é' * 70000,
      'x' * 16383 + '😀' * 30000, // a pair on a part border
      '${'✓' * 16383}\ud800${'x' * 60000}', // a lone one on the border
      'x' * 100000 + '\ud83d',
      'é${'😀' * 40000}', // a pair split by the 16384-unit border
      'é${'x' * 16382}\ud800\ud800\udc00${'x' * 70000}', // lone, then a pair
    ];
    Completer<WebSocket> serverSide = Completer<WebSocket>();
    handler = (DoxHttpRequest req) async {
      serverSide.complete(await DoxWebSocket.upgrade(req));
    };
    // a raw client: it sees the bytes of each frame
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.add(
      latin1.encode(
        'GET /ws HTTP/1.1\r\nhost: x\r\nupgrade: websocket\r\n'
        'connection: Upgrade\r\nsec-websocket-version: 13\r\n'
        'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
      ),
    );
    BytesBuilder got = BytesBuilder();
    Future<void> read = s.listen(got.add).asFuture<void>();
    WebSocket ws = await serverSide.future;
    texts.forEach(ws.add);
    await ws.close();
    await read.timeout(const Duration(seconds: 10));
    s.destroy();
    Uint8List bytes = got.takeBytes();
    int at = latin1.decode(bytes).indexOf('\r\n\r\n') + 4;
    for (String text in texts) {
      List<int> want = utf8.encode(text);
      expect(bytes[at], 0x81, reason: 'text frame for ${text.length} chars');
      int len = bytes[at + 1];
      at += 2;
      if (len == 126) {
        len = bytes[at] << 8 | bytes[at + 1];
        at += 2;
      } else if (len == 127) {
        len = 0;
        for (int i = 0; i < 8; i++) {
          len = len << 8 | bytes[at + i];
        }
        at += 8;
      }
      expect(len, want.length, reason: 'length for ${text.length} chars');
      expect(
        bytes.sublist(at, at + len),
        want,
        reason: 'bytes for ${text.length} chars',
      );
      at += len;
    }
  });

  test('text over the backlog limit drops the client (1008)', () async {
    Completer<WebSocket> serverSide = Completer<WebSocket>();
    handler = (DoxHttpRequest req) async {
      serverSide.complete(
        await DoxWebSocket.upgrade(req, maxMessageSize: 1000),
      );
    };
    // a client that never reads
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.add(
      latin1.encode(
        'GET /ws HTTP/1.1\r\nhost: x\r\nupgrade: websocket\r\n'
        'connection: Upgrade\r\nsec-websocket-version: 13\r\n'
        'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
      ),
    );
    WebSocket ws = await serverSide.future;
    // 4 MiB of 3-byte chars in one turn: over 1 MiB unsent
    for (int i = 0; i < 64; i++) {
      ws.add('✓' * 21846);
    }
    await ws.done.timeout(const Duration(seconds: 10));
    expect(ws.closeCode, WebSocketStatus.policyViolation);
    s.destroy();
  });

  test('a binary message is not changed by the next reads', () async {
    Completer<List<Uint8List>> kept = Completer<List<Uint8List>>();
    handler = (DoxHttpRequest req) async {
      WebSocket s = await DoxWebSocket.upgrade(req);
      List<Uint8List> got = <Uint8List>[];
      s.listen((dynamic m) {
        got.add(m as Uint8List);
        if (got.length == 50) kept.complete(got);
      });
    };
    WebSocket ws = await WebSocket.connect(url);
    for (int i = 0; i < 50; i++) {
      ws.add(Uint8List(40)..fillRange(0, 40, i));
      if (i % 10 == 0) await Future<void>.delayed(Duration.zero);
    }
    List<Uint8List> got = await kept.future;
    for (int i = 0; i < 50; i++) {
      expect(got[i], everyElement(i), reason: 'message $i');
    }
    await ws.close();
  });

  test('pause keeps the order; done comes after the last message', () async {
    Completer<List<Object>> events = Completer<List<Object>>();
    handler = (DoxHttpRequest req) async {
      WebSocket s = await DoxWebSocket.upgrade(req);
      List<Object> got = <Object>[];
      late StreamSubscription<dynamic> sub;
      sub = s.listen((dynamic m) {
        got.add(m as Object);
        if (m == '2') {
          // a paused listener gets nothing until it resumes
          sub.pause(Future<void>.delayed(const Duration(milliseconds: 50)));
        }
      }, onDone: () => events.complete(got..add('done')));
    };
    WebSocket ws = await WebSocket.connect(url);
    for (int i = 0; i < 6; i++) {
      ws.add('$i');
    }
    await ws.close();
    expect(await events.future, <Object>['0', '1', '2', '3', '4', '5', 'done']);
  });

  test('a late listener gets the messages, then done', () async {
    Completer<WebSocket> serverSide = Completer<WebSocket>();
    handler = (DoxHttpRequest req) async {
      serverSide.complete(await DoxWebSocket.upgrade(req));
    };
    WebSocket ws = await WebSocket.connect(url);
    ws.add('a');
    ws.add('b');
    await ws.close();
    WebSocket s = await serverSide.future;
    await s.done;
    // listened after the socket closed
    expect(await s.toList(), <Object>['a', 'b']);
    expect(() => s.listen(null), throwsStateError);
  });

  test('asFuture completes when the client closes', () async {
    Completer<Future<int>> future = Completer<Future<int>>();
    handler = (DoxHttpRequest req) async {
      WebSocket s = await DoxWebSocket.upgrade(req);
      future.complete(s.listen(null).asFuture<int>(7));
    };
    WebSocket ws = await WebSocket.connect(url);
    ws.add('x');
    await ws.close();
    expect(await (await future.future), 7);
  });
}
