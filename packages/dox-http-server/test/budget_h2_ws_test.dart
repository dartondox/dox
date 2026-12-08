// maxBufferedBytes on HTTP/2 and WebSocket: bodies past the budget stop,
// the oldest body that still comes in makes room for a new one, and every
// byte counted is given back.
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

import 'h2_attack_test.dart' hide main;

/// [DoxHttpServer.buffered] once it is [want], else after 5 seconds
Future<int> settled(int want) async {
  for (int i = 0; i < 50 && server.buffered != want; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return server.buffered;
}

const List<(String, String)> postFields = <(String, String)>[
  (':method', 'POST'),
  (':scheme', 'http'),
  (':path', '/'),
  (':authority', 'a'),
];

void main() {
  setUp(() async {
    handler = (HttpRequest req) async {
      int n = 0;
      await for (List<int> part in req) {
        n += part.length;
      }
      req.response.write('got $n');
      await req.response.close();
    };
    server = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      maxBufferedBytes: 48 * 1024,
    );
    server.http2 = true;
    server.listen((HttpRequest req) => handler(req));
  });

  tearDown(() async {
    await server.close(force: true);
    expect(server.buffered, 0, reason: 'bytes still counted');
    expect(server.answers, 0, reason: 'answer bytes still counted');
  });

  /// [n] body bytes on stream [id] in frames of 16000, END_STREAM on the
  /// last when [end]
  List<int> body(int id, int n, {bool end = false}) => <int>[
    for (int at = 0; at < n; at += 16000)
      ...frame(
        data,
        end && at + 16000 >= n ? endStream : 0,
        id,
        Uint8List(n - at < 16000 ? n - at : 16000),
      ),
  ];

  group('HTTP/2', () {
    test('a body past the budget, with nothing to drop, is reset', () async {
      Client c = await Client.connect();
      c.get(1, fields: postFields, end: false);
      c.send(body(1, 60000));
      Frame r = await c.rstOf(1);
      expect(r.code, enhanceYourCalm);
      expect(await settled(0), 0);
      // the connection goes on: a stream with no body is served
      c.get(3);
      expect(await c.statusOf(3), '200');
      c.destroy();
    });

    test(
      'the oldest body that still comes in makes room for a new one',
      () async {
        Client c = await Client.connect();
        // stream 1 holds 32 KB and sends no more
        c.get(1, fields: postFields, end: false);
        c.send(body(1, 32000));
        for (int i = 0; i < 50 && server.buffered < 32000; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        // no byte for a second: stream 1 is stalled
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        // stream 3 takes the server past the budget: stream 1 goes
        c.get(3, fields: postFields, end: false);
        c.send(body(3, 32000, end: true));
        expect(await c.statusOf(1), '503');
        expect(await c.statusOf(3), '200');
        c.destroy();
        expect(await settled(0), 0);
      },
    );

    test('body bytes the handler took count no more', () async {
      Client c = await Client.connect();
      // a body that streams (too big to hold whole); 10 KB of it come
      c.get(
        1,
        fields: <(String, String)>[...postFields, ('content-length', '200000')],
        end: false,
      );
      c.send(body(1, 10000));
      // the handler takes them: none stay counted, though the window
      // waits for more
      expect(await settled(0), 0);
      c.destroy();
    });

    test('one new body can drop more than one stalled body', () async {
      Client c = await Client.connect();
      c.get(1, fields: postFields, end: false);
      c.send(body(1, 16000));
      c.get(3, fields: postFields, end: false);
      c.send(body(3, 16000));
      for (int i = 0; i < 50 && server.buffered < 32000; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      // 40 KB more: both old streams go
      c.get(5, fields: postFields, end: false);
      c.send(body(5, 40000, end: true));
      expect(await c.statusOf(1), '503');
      expect(await c.statusOf(3), '503');
      expect(await c.statusOf(5), '200');
      c.destroy();
      expect(await settled(0), 0);
    });

    test('an HTTP/1.1 body makes room by dropping an HTTP/2 one', () async {
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBufferedBytes: 128 * 1024,
      );
      server.http2 = true;
      server.listen((HttpRequest req) => handler(req));
      Client c = await Client.connect();
      c.get(1, fields: postFields, end: false);
      c.send(body(1, 40000));
      for (int i = 0; i < 50 && server.buffered < 40000; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      // no byte for a second: stream 1 is stalled
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder out = BytesBuilder();
      Completer<void> done = Completer<void>();
      s.listen(out.add, onError: (Object _) {}, onDone: done.complete);
      s.add(<int>[
        ...latin1.encode(
          'POST / HTTP/1.1\r\nhost: a\r\ncontent-length: 100000\r\n'
          'connection: close\r\n\r\n',
        ),
        ...Uint8List(100000),
      ]);
      await done.future.timeout(const Duration(seconds: 5));
      expect(latin1.decode(out.takeBytes()), endsWith('got 100000'));
      expect(await c.statusOf(1), '503');
      s.destroy();
      c.destroy();
      expect(await settled(0), 0);
    });

    test('a client that gives a tiny window now and then is stuck; a fast '
        'one whose window ran out is not', () async {
      handler = (HttpRequest req) async {
        await req.drain<void>();
        if (req.uri.path == '/big') req.response.add(Uint8List(1 << 20));
        await req.response.close();
      };
      const List<(String, String)> big = <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', '/big'),
        (':authority', 'a'),
      ];
      List<int> credit(int id, int n) => frame(window, 0, id, <int>[
        n >> 24,
        n >> 16 & 0xff,
        n >> 8 & 0xff,
        n & 0xff,
      ]);
      // the default window (64 KiB) goes out, then 100 bytes a second: the
      // rest of 1 MiB would take hours
      Client slow = await Client.connect();
      slow.get(1, fields: big);
      Timer drip = Timer.periodic(const Duration(seconds: 1), (Timer _) {
        slow.send(<int>[...credit(0, 100), ...credit(1, 100)]);
      });
      await Future<void>.delayed(const Duration(milliseconds: 6500));
      expect(server.stuckAnswers, greaterThan(0));
      expect(server.full, isTrue);
      // the stuck client gets no new stream with a body
      slow.get(3, fields: postFields, end: false);
      expect((await slow.rstOf(3)).code, refusedStream);
      // a client that reads, with its stream window used up a moment ago,
      // still gets a stream with no body
      Client fast = await Client.connect();
      fast.get(1, fields: big);
      await fast.next((Frame f) => f.type == data && f.id == 1);
      fast.get(3);
      expect(await fast.statusOf(3), '200');
      drip.cancel();
      slow.destroy();
      fast.destroy();
      expect(await settled(0), 0);
    });

    test('a client that gives no window and resets a stream now and then '
        'is stuck', () async {
      handler = (HttpRequest req) async {
        await req.drain<void>();
        if (req.uri.path == '/big') req.response.add(Uint8List(256 * 1024));
        await req.response.close();
      };
      const List<(String, String)> big = <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', '/big'),
        (':authority', 'a'),
      ];
      // the bytes of a reset stream go, but not to the client: they must
      // not look like DATA that it took
      Client c = await Client.connect();
      int id = 1;
      for (; id < 9; id += 2) {
        c.get(id, fields: big);
      }
      int oldest = 1;
      Timer churn = Timer.periodic(const Duration(seconds: 1), (Timer _) {
        c.send(frame(rst, 0, oldest, <int>[0, 0, 0, 8]));
        oldest += 2;
        c.get(id, fields: big);
        id += 2;
      });
      await Future<void>.delayed(const Duration(milliseconds: 6500));
      churn.cancel();
      expect(server.stuckAnswers, greaterThan(0));
      expect(server.full, isTrue);
      c.get(id, fields: postFields, end: false);
      expect((await c.rstOf(id)).code, refusedStream);
      c.destroy();
      expect(await settled(0), 0);
    });
  });

  group('WebSocket', () {
    /// a client frame: masked with a zero key, so the payload is as is
    List<int> wsFrame(int first, int n) => <int>[
      first,
      0x80 | 126,
      n >> 8,
      n & 0xff,
      0,
      0,
      0,
      0,
      ...Uint8List(n),
    ];

    test('a message in parts past the budget closes with 1013', () async {
      handler = (HttpRequest req) async {
        WebSocket ws = await DoxWebSocket.upgrade(req as DoxHttpRequest);
        ws.listen((_) {}, onError: (Object _) {});
      };
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder out = BytesBuilder();
      Completer<void> done = Completer<void>();
      s.listen(out.add, onError: (Object _) {}, onDone: done.complete);
      s.add(
        latin1.encode(
          'GET / HTTP/1.1\r\nhost: a\r\nupgrade: websocket\r\n'
          'connection: upgrade\r\nsec-websocket-version: 13\r\n'
          'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
        ),
      );
      // a text message in two parts of 30 KB, never ended
      s.add(<int>[...wsFrame(0x01, 30000), ...wsFrame(0x00, 30000)]);
      await done.future.timeout(const Duration(seconds: 5));
      Uint8List got = out.takeBytes();
      // the close frame: 0x88, then the code 1013 (0x03f5)
      int at = latin1.decode(got).indexOf('\x88');
      expect(at, greaterThan(0));
      expect(got[at + 2] << 8 | got[at + 3], 1013);
      s.destroy();
      expect(await settled(0), 0);
    });
  });
}
