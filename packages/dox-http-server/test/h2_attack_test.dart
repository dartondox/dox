// HTTP/2 limits and floods, with raw frames: what a hostile client can
// send, and what a careless one gets wrong.
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

late DoxHttpServer server;
late Future<void> Function(HttpRequest req) handler;

const int data = 0, headers = 1, priority = 2, rst = 3, settings = 4;
const int push = 5, ping = 6, goAway = 7, window = 8, continuation = 9;
const int window_ = window;
const int endStream = 1, endHeaders = 4;

const int protocolError = 1, flowControlError = 3, streamClosed = 5;
const int frameSizeError = 6, refusedStream = 7, compressionError = 9;
const int enhanceYourCalm = 0xb;

class Frame {
  Frame(this.type, this.flags, this.id, this.payload);
  final int type;
  final int flags;
  final int id;
  final Uint8List payload;

  /// the error code of a GOAWAY or RST_STREAM
  int get code {
    int at = type == goAway ? 4 : 0;
    return payload[at] << 24 |
        payload[at + 1] << 16 |
        payload[at + 2] << 8 |
        payload[at + 3];
  }

  @override
  String toString() => 'Frame($type, $flags, $id, ${payload.length})';
}

/// An HPACK integer with an [n] bit prefix and the [flags] above it.
List<int> hpackInt(int value, int n, int flags) {
  int most = (1 << n) - 1;
  if (value < most) return <int>[flags | value];
  List<int> out = <int>[flags | most];
  value -= most;
  while (value >= 128) {
    out.add(value % 128 + 128);
    value ~/= 128;
  }
  out.add(value);
  return out;
}

/// literal fields without indexing, no Huffman
List<int> hpack(List<(String, String)> fields) => <int>[
  for ((String, String) f in fields) ...<int>[
    0,
    ...hpackInt(f.$1.length, 7, 0),
    ...latin1.encode(f.$1),
    ...hpackInt(f.$2.length, 7, 0),
    ...latin1.encode(f.$2),
  ],
];

const List<(String, String)> getFields = <(String, String)>[
  (':method', 'GET'),
  (':scheme', 'http'),
  (':path', '/'),
  (':authority', 'a'),
];

List<int> frame(int type, int flags, int id, List<int> payload) => <int>[
  payload.length >> 16,
  (payload.length >> 8) & 0xff,
  payload.length & 0xff,
  type,
  flags,
  (id >> 24) & 0x7f,
  (id >> 16) & 0xff,
  (id >> 8) & 0xff,
  id & 0xff,
  ...payload,
];

final List<int> preface = <int>[
  ...ascii.encode('PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'),
  ...frame(settings, 0, 0, <int>[]),
];

/// A raw HTTP/2 client: it sends bytes and collects the frames it gets.
class Client {
  Client._(this._socket) {
    // a write after the server closed fails `done` (on Windows also with
    // WSAECONNABORTED): the frames read before count, not the write
    unawaited(_socket.done.then<void>((Object? _) {}, onError: (Object _) {}));
    _socket.listen(
      _onData,
      onError: (Object _) {},
      onDone: () {
        if (!_closed.isCompleted) _closed.complete();
        _wake();
      },
    );
  }

  static Future<Client> connect({bool sendPreface = true}) async {
    Client c = Client._(
      await Socket.connect(InternetAddress.loopbackIPv4, server.port),
    );
    if (sendPreface) c.send(preface);
    return c;
  }

  final Socket _socket;
  final BytesBuilder _in = BytesBuilder();
  final List<Frame> frames = <Frame>[];
  final Completer<void> _closed = Completer<void>();
  Completer<void>? _more;

  Future<void> get closed => _closed.future;

  void send(List<int> bytes) {
    try {
      _socket.add(bytes);
    } on Object catch (_) {
      // the server closed already
    }
  }

  void _onData(Uint8List bytes) {
    _in.add(bytes);
    Uint8List b = _in.takeBytes();
    int at = 0;
    while (b.length - at >= 9) {
      int len = b[at] << 16 | b[at + 1] << 8 | b[at + 2];
      if (b.length - at < 9 + len) break;
      frames.add(
        Frame(
          b[at + 3],
          b[at + 4],
          (b[at + 5] & 0x7f) << 24 |
              b[at + 6] << 16 |
              b[at + 7] << 8 |
              b[at + 8],
          Uint8List.fromList(b.sublist(at + 9, at + 9 + len)),
        ),
      );
      at += 9 + len;
    }
    _in.add(b.sublist(at));
    _wake();
  }

  void _wake() {
    Completer<void>? more = _more;
    _more = null;
    more?.complete();
  }

  /// waits for the first frame that [test] takes
  Future<Frame> next(bool Function(Frame f) test) async {
    DateTime end = DateTime.now().add(const Duration(seconds: 10));
    while (true) {
      for (Frame f in frames) {
        if (test(f)) return f;
      }
      if (_closed.isCompleted) throw StateError('closed, got $frames');
      if (DateTime.now().isAfter(end)) throw StateError('no frame in $frames');
      _more = Completer<void>();
      await _more!.future.timeout(
        const Duration(milliseconds: 200),
        onTimeout: () {},
      );
    }
  }

  Future<Frame> goAwayFrame() => next((Frame f) => f.type == goAway);

  Future<Frame> rstOf(int id) => next((Frame f) => f.type == rst && f.id == id);

  /// the :status of the answer on [id] (the encoder sends a static entry
  /// or a literal with the code)
  Future<String> statusOf(int id) async {
    Frame f = await next((Frame f) => f.type == headers && f.id == id);
    int b = f.payload[0];
    const Map<int, String> statics = <int, String>{
      0x88: '200',
      0x89: '204',
      0x8a: '206',
      0x8b: '304',
      0x8c: '400',
      0x8d: '404',
      0x8e: '500',
    };
    String? s = statics[b];
    if (s != null) return s;
    // a literal with the name index 8 (:status), value of 3 bytes
    return latin1.decode(f.payload.sublist(2, 5));
  }

  void get(
    int id, {
    List<(String, String)> fields = getFields,
    bool end = true,
  }) {
    send(frame(headers, endHeaders | (end ? endStream : 0), id, hpack(fields)));
  }

  void destroy() => _socket.destroy();
}

void main() {
  setUp(() async {
    handler = (HttpRequest req) async {
      await req.drain<void>();
      req.response.write('ok');
      await req.response.close();
    };
    server = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      maxBodySize: 64 * 1024,
      idleTimeout: const Duration(seconds: 2),
      bodyTimeout: const Duration(seconds: 2),
    );
    server.http2 = true;
    server.listen((HttpRequest req) => handler(req));
  });

  tearDown(() => server.close(force: true));

  group('connection errors get GOAWAY', () {
    Future<void> expectGoAway(List<int> bytes, int code) async {
      Client c = await Client.connect();
      c.send(bytes);
      Frame g = await c.goAwayFrame();
      expect(g.code, code, reason: '${c.frames}');
      await c.closed.timeout(const Duration(seconds: 5));
      c.destroy();
    }

    test('a client that keeps sending still gets the whole GOAWAY', () async {
      // the server shuts down its sending side and drops what still comes
      // (up to 2 s and 1 MiB): a close with unread bytes would send a reset
      // that can throw away the GOAWAY the client did not read yet
      Client c = await Client.connect();
      c.send(<int>[
        ...frame(headers, endStream, 1, hpack(getFields)),
        ...frame(ping, 0, 0, Uint8List(8)),
      ]);
      List<int> more = <int>[
        for (int i = 0; i < 950; i++) ...frame(ping, 0, 0, Uint8List(8)),
      ];
      for (int i = 0; i < 48 && !c._closed.isCompleted; i++) {
        c.send(more);
        try {
          await c._socket.flush();
        } on SocketException {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect((await c.goAwayFrame()).code, protocolError);
      await c.closed.timeout(const Duration(seconds: 10));
      c.destroy();
    });

    test('the first frame is not SETTINGS', () async {
      Client c = await Client.connect(sendPreface: false);
      c.send(<int>[
        ...ascii.encode('PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'),
        ...frame(ping, 0, 0, Uint8List(8)),
      ]);
      expect((await c.goAwayFrame()).code, protocolError);
      c.destroy();
    });

    test(
      'a frame over the max frame size',
      () => expectGoAway(
        frame(data, 0, 1, Uint8List(16 * 1024 + 1)),
        frameSizeError,
      ),
    );

    test(
      'a stream id that is even',
      () => expectGoAway(
        frame(headers, endHeaders | endStream, 2, hpack(getFields)),
        protocolError,
      ),
    );

    test('a stream id lower than one used before', () async {
      Client c = await Client.connect();
      c.get(5);
      expect(await c.statusOf(5), '200');
      c.get(3);
      expect((await c.goAwayFrame()).code, streamClosed);
      c.destroy();
    });

    test(
      'PUSH_PROMISE from a client',
      () => expectGoAway(
        frame(push, endHeaders, 1, <int>[0, 0, 0, 2, ...hpack(getFields)]),
        protocolError,
      ),
    );

    test(
      'a bad HPACK index',
      () => expectGoAway(
        frame(headers, endHeaders | endStream, 1, <int>[0x80 | 70]),
        compressionError,
      ),
    );

    test(
      'a table size update over our SETTINGS',
      () => expectGoAway(
        frame(headers, endHeaders | endStream, 1, <int>[
          ...hpackInt(100000, 5, 0x20),
          ...hpack(getFields),
        ]),
        compressionError,
      ),
    );

    test(
      'a connection window over 2^31-1',
      () => expectGoAway(<int>[
        ...frame(window, 0, 0, <int>[0x7f, 0xff, 0xff, 0xff]),
        ...frame(window, 0, 0, <int>[0x7f, 0xff, 0xff, 0xff]),
      ], flowControlError),
    );

    test(
      'a WINDOW_UPDATE of 0 on the connection',
      () => expectGoAway(frame(window, 0, 0, <int>[0, 0, 0, 0]), protocolError),
    );

    test(
      'a frame between HEADERS and its CONTINUATION',
      () => expectGoAway(<int>[
        ...frame(headers, endStream, 1, hpack(getFields)),
        ...frame(ping, 0, 0, Uint8List(8)),
      ], protocolError),
    );

    test(
      'DATA on a stream that was never opened',
      () => expectGoAway(frame(data, endStream, 7, <int>[1]), protocolError),
    );
  });

  group('floods get GOAWAY ENHANCE_YOUR_CALM', () {
    test('SETTINGS flood', () async {
      Client c = await Client.connect();
      c.send(<int>[
        for (int i = 0; i < 150; i++) ...frame(settings, 0, 0, <int>[]),
      ]);
      expect((await c.goAwayFrame()).code, enhanceYourCalm);
      c.destroy();
    });

    test('frames that carry no work (unknown types, empty DATA)', () async {
      Client c = await Client.connect();
      c.send(<int>[
        for (int i = 0; i < 150; i++) ...frame(0x20, 0, 0, <int>[]),
      ]);
      expect((await c.goAwayFrame()).code, enhanceYourCalm);
      c.destroy();
      Client d = await Client.connect();
      d.get(1, end: false);
      d.send(<int>[
        for (int i = 0; i < 150; i++) ...frame(data, 0, 1, <int>[]),
      ]);
      expect((await d.goAwayFrame()).code, enhanceYourCalm);
      d.destroy();
    });

    test('CONTINUATION flood: a header block over 64 KiB', () async {
      Client c = await Client.connect();
      c.send(frame(headers, endStream, 1, hpack(getFields)));
      List<int> part = hpack(<(String, String)>[('x', 'v' * 100)]);
      c.send(<int>[
        for (int i = 0; i < 1000; i++) ...frame(continuation, 0, 1, part),
      ]);
      expect((await c.goAwayFrame()).code, enhanceYourCalm);
      c.destroy();
    });

    test('CONTINUATION flood: empty CONTINUATIONs', () async {
      Client c = await Client.connect();
      c.send(frame(headers, endStream, 1, hpack(getFields)));
      c.send(<int>[
        for (int i = 0; i < 200; i++) ...frame(continuation, 0, 1, <int>[]),
      ]);
      expect((await c.goAwayFrame()).code, enhanceYourCalm);
      c.destroy();
    });

    test('rapid reset (CVE-2023-44487)', () async {
      handler = (HttpRequest req) => Completer<void>().future;
      Client c = await Client.connect();
      List<int> burst = <int>[];
      for (int i = 0; i < 3000; i++) {
        int id = 1 + 2 * i;
        burst
          ..addAll(frame(headers, endHeaders | endStream, id, hpack(getFields)))
          ..addAll(frame(rst, 0, id, <int>[0, 0, 0, 8]));
      }
      c.send(burst);
      // like dox_http_native: first a drain (GOAWAY NO_ERROR). The flood
      // reset every stream, so the connection then closes (or the rest
      // of the flood gets ENHANCE_YOUR_CALM)
      expect((await c.goAwayFrame()).code, 0);
      await c.closed.timeout(const Duration(seconds: 5));
      c.destroy();
    });

    test('a reset flood drains first: an open stream still gets its '
        'answer', () async {
      Completer<void> slow = Completer<void>();
      // every handler waits: the reset streams were open, like a real
      // flood on a route that does work
      handler = (HttpRequest req) async {
        await slow.future;
        await req.response.close();
      };
      Client c = await Client.connect();
      c.send(
        frame(
          headers,
          endHeaders | endStream,
          1,
          hpack(<(String, String)>[
            (':method', 'GET'),
            (':scheme', 'http'),
            (':path', '/slow'),
          ]),
        ),
      );
      List<int> burst = <int>[];
      for (int i = 1; i <= 1100; i++) {
        int id = 1 + 2 * i;
        burst
          ..addAll(frame(headers, endHeaders | endStream, id, hpack(getFields)))
          ..addAll(frame(rst, 0, id, <int>[0, 0, 0, 8]));
      }
      c.send(burst);
      expect((await c.goAwayFrame()).code, 0);
      slow.complete();
      expect(await c.statusOf(1), '200');
      expect(
        c.frames.where((Frame f) => f.type == goAway && f.code != 0),
        isEmpty,
      );
      c.destroy();
    });

    test('a POST that crossed the drain GOAWAY is dropped, the connection '
        'goes on', () async {
      Completer<void> slow = Completer<void>();
      handler = (HttpRequest req) async {
        await slow.future;
        await req.drain<void>();
        await req.response.close();
      };
      Client c = await Client.connect();
      c.send(
        frame(
          headers,
          endHeaders | endStream,
          1,
          hpack(<(String, String)>[
            (':method', 'GET'),
            (':scheme', 'http'),
            (':path', '/slow'),
          ]),
        ),
      );
      List<int> burst = <int>[];
      int id = 3;
      for (int i = 0; i < 1100; i++, id += 2) {
        burst
          ..addAll(frame(headers, endHeaders | endStream, id, hpack(getFields)))
          ..addAll(frame(rst, 0, id, <int>[0, 0, 0, 8]));
      }
      c.send(burst);
      expect((await c.goAwayFrame()).code, 0);
      // another user's POST, sent before it saw the GOAWAY
      c.send(<int>[
        ...frame(
          headers,
          endHeaders,
          id,
          hpack(<(String, String)>[
            (':method', 'POST'),
            (':scheme', 'http'),
            (':path', '/'),
          ]),
        ),
        ...frame(data, 0, id, Uint8List(100)),
        ...frame(data, endStream, id, Uint8List(100)),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      slow.complete();
      expect(await c.statusOf(1), '200');
      expect(
        c.frames.where((Frame f) => f.type == goAway && f.code != 0),
        isEmpty,
      );
      c.destroy();
    });

    test(
      'many resets of one closed stream do not cut the connection',
      () async {
        Client c = await Client.connect();
        c.get(1);
        expect(await c.statusOf(1), '200');
        c.send(<int>[
          for (int i = 0; i < 1500; i++) ...frame(rst, 0, 1, <int>[0, 0, 0, 8]),
        ]);
        c.get(3);
        expect(await c.statusOf(3), '200');
        expect(c.frames.where((Frame f) => f.type == goAway), isEmpty);
        c.destroy();
      },
    );

    test('made-you-reset: malformed requests the server resets', () async {
      Client c = await Client.connect();
      List<int> burst = <int>[];
      for (int i = 0; i < 3000; i++) {
        burst.addAll(
          frame(
            headers,
            endHeaders | endStream,
            1 + 2 * i,
            hpack(<(String, String)>[...getFields, ('X-Upper', '1')]),
          ),
        );
      }
      c.send(burst);
      // the drain: no stream is open, so the connection closes after it
      expect((await c.goAwayFrame()).code, 0);
      await c.closed.timeout(const Duration(seconds: 5));
      c.destroy();
    });
  });

  group('stream errors: the connection goes on', () {
    Map<String, List<(String, String)>> bad = <String, List<(String, String)>>{
      'no :scheme': <(String, String)>[(':method', 'GET'), (':path', '/')],
      'an upper case name': <(String, String)>[...getFields, ('X-Up', '1')],
      'a connection header': <(String, String)>[
        ...getFields,
        ('connection', 'close'),
      ],
      'te other than trailers': <(String, String)>[
        ...getFields,
        ('te', 'gzip'),
      ],
      'transfer-encoding': <(String, String)>[
        ...getFields,
        ('transfer-encoding', 'chunked'),
      ],
      'a line break in a value': <(String, String)>[
        ...getFields,
        ('x', 'a\r\nb'),
      ],
      'NUL in a value': <(String, String)>[...getFields, ('x', 'a\u0000b')],
      'a space at the start of a value': <(String, String)>[
        ...getFields,
        ('x', ' a'),
      ],
      'a line break in :authority': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', '/'),
        (':authority', 'a\r\nx: y'),
      ],
      'a space in :method': <(String, String)>[
        (':method', 'GET /x'),
        (':scheme', 'http'),
        (':path', '/'),
      ],
      'a :path that is not origin form': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', 'admin'),
      ],
      'a :path of * for GET': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', '*'),
      ],
      'an absolute :path': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', 'http://a/b'),
      ],
      'a space in :path': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', '/a b'),
      ],
      'a pseudo field after a field': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        ('x', '1'),
        (':path', '/'),
      ],
      'two host fields': <(String, String)>[
        ...getFields,
        ('host', 'a'),
        ('host', 'a'),
      ],
      'a host field that is not :authority': <(String, String)>[
        ...getFields,
        ('host', 'evil.test'),
      ],
      'an empty field name': <(String, String)>[...getFields, ('', 'x')],
      'a :scheme that is not http or https': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'ftp'),
        (':path', '/'),
      ],
      'an :authority with a path': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', '/'),
        (':authority', 'evil.test/admin?'),
      ],
      'an :authority with a bad port': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', '/'),
        (':authority', 'a:99999999999999999999'),
      ],
      'an IPv6 :authority with no brackets': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', '/'),
        (':authority', '::1'),
      ],
      'a backslash in :path (Uri reads it as /)': <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', '/\\evil/x'),
      ],
      'a content-length, but the request ends': <(String, String)>[
        ...getFields,
        ('content-length', '5'),
      ],
    };
    for (MapEntry<String, List<(String, String)>> c in bad.entries) {
      test(c.key, () async {
        int seen = 0;
        handler = (HttpRequest req) async {
          seen++;
          req.response.write('ok');
          await req.response.close();
        };
        Client client = await Client.connect();
        client.get(1, fields: c.value);
        expect((await client.rstOf(1)).code, protocolError);
        client.get(3);
        expect(await client.statusOf(3), '200');
        expect(seen, 1);
        client.destroy();
      });
    }

    test(':path //[ then a client reset: the server lives (it used to throw '
        'outside the handler)', () async {
      handler = (HttpRequest req) => Completer<void>().future;
      Client c = await Client.connect();
      c.get(
        1,
        fields: <(String, String)>[
          (':method', 'GET'),
          (':scheme', 'http'),
          (':path', '//['),
        ],
      );
      c.send(frame(rst, 0, 1, <int>[0, 0, 0, 8]));
      handler = (HttpRequest req) async {
        req.response.write('ok');
        await req.response.close();
      };
      c.get(3);
      expect(await c.statusOf(3), '200');
      c.destroy();
    });

    test('every :path and :authority the parser takes reads with no throw', () async {
      Random random = Random(11);
      const List<String> starts = <String>['/', '//', '/a/', '*', '/?', '['];
      const String chars = '/[]:%?#@\\a1.*!\$&\'()+,;=~-_2Fz';
      const List<String> hosts = <String>[
        'a',
        'a:80',
        '[::1]:9000',
        '::1',
        '[::1',
        'x:abc',
        'a:65536',
        'é',
      ];
      handler = (HttpRequest req) async {
        try {
          '${req.uri}${req.uri.port}${req.requestedUri}${req.requestedUri.port}';
          req.response.statusCode = 200;
        } on Object {
          req.response.statusCode = 500;
        }
        await req.response.close();
      };
      Client c = await Client.connect();
      int ok = 0;
      for (int n = 0; n < 300; n++) {
        StringBuffer t = StringBuffer(starts[random.nextInt(starts.length)]);
        for (int k = random.nextInt(8); k > 0; k--) {
          t.write(chars[random.nextInt(chars.length)]);
        }
        int id = 1 + 2 * n;
        c.get(
          id,
          fields: <(String, String)>[
            (':method', random.nextInt(5) == 0 ? 'OPTIONS' : 'GET'),
            (':scheme', 'http'),
            (':path', '$t'),
            (':authority', hosts[random.nextInt(hosts.length)]),
          ],
        );
        Frame f = await c.next(
          (Frame f) => f.id == id && (f.type == headers || f.type == rst),
        );
        if (f.type == rst) {
          expect(f.code, protocolError);
        } else {
          expect(await c.statusOf(id), '200', reason: '$t');
          ok++;
        }
      }
      expect(ok, greaterThan(30));
      c.destroy();
    });

    test('OPTIONS * is fine', () async {
      String? path;
      handler = (HttpRequest req) async {
        path = req.uri.toString();
        await req.response.close();
      };
      Client c = await Client.connect();
      c.get(
        1,
        fields: <(String, String)>[
          (':method', 'OPTIONS'),
          (':scheme', 'http'),
          (':path', '*'),
        ],
      );
      expect(await c.statusOf(1), '200');
      expect(path, '*');
      c.destroy();
    });

    test('a header list over 16 KiB gets 431', () async {
      Client c = await Client.connect();
      c.send(
        frame(
          headers,
          endStream,
          1,
          hpack(<(String, String)>[...getFields, ('x-a', 'v' * 10000)]),
        ),
      );
      c.send(
        frame(
          continuation,
          endHeaders,
          1,
          hpack(<(String, String)>[('x-b', 'v' * 10000)]),
        ),
      );
      expect(await c.statusOf(1), '431');
      c.get(3);
      expect(await c.statusOf(3), '200');
      c.destroy();
    });

    test('more streams than maxConcurrentStreams get REFUSED_STREAM', () async {
      server.maxConcurrentStreams = 2;
      Completer<void> go = Completer<void>();
      handler = (HttpRequest req) async {
        await go.future;
        req.response.write('ok');
        await req.response.close();
      };
      Client c = await Client.connect();
      // the server's SETTINGS come first, then the client may open streams
      await c.next((Frame f) => f.type == settings);
      c.get(1);
      c.get(3);
      c.get(5);
      expect((await c.rstOf(5)).code, refusedStream);
      go.complete();
      expect(await c.statusOf(1), '200');
      expect(await c.statusOf(3), '200');
      c.destroy();
    });

    test('DATA over the stream window gets FLOW_CONTROL_ERROR', () async {
      // a body limit over the window, so the window is hit first
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBodySize: 8 * 1024 * 1024,
      );
      server.http2 = true;
      server.listen((HttpRequest req) => handler(req));
      handler = (HttpRequest req) => Completer<void>().future;
      Client c = await Client.connect();
      c.send(
        frame(
          headers,
          endHeaders,
          1,
          hpack(<(String, String)>[
            ...getFields.sublist(1),
            (':method', 'POST'),
            ('content-type', 'application/grpc'),
          ]),
        ),
      );
      // 1 MiB is the stream window; nobody reads the body
      Uint8List part = Uint8List(16 * 1024);
      c.send(<int>[for (int i = 0; i < 66; i++) ...frame(data, 0, 1, part)]);
      expect((await c.rstOf(1)).code, flowControlError);
      c.destroy();
    });

    test('bodies nobody reads: memory per connection stays bounded, the '
        'biggest holders are reset', () async {
      // 40 streams x 1 MiB (each under its stream window) would be 40 MiB
      // in memory. Like dox_http_native: the connection window comes back
      // at once (other streams go on), and the DATA that would pass 16 MiB
      // of unread bodies resets the streams that hold the most.
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBodySize: 8 * 1024 * 1024,
      );
      server.http2 = true;
      server.listen((HttpRequest req) => handler(req));
      handler = (HttpRequest req) => Completer<void>().future;
      Client c = await Client.connect();
      await c.next((Frame f) => f.type == settings && f.flags == 0);
      const int streams = 40;
      for (int i = 0; i < streams; i++) {
        c.send(
          frame(
            headers,
            endHeaders,
            1 + 2 * i,
            hpack(<(String, String)>[
              (':method', 'POST'),
              (':scheme', 'http'),
              (':path', '/'),
              ('content-type', 'application/grpc'),
            ]),
          ),
        );
      }
      int window() {
        int w = 65535;
        for (Frame f in c.frames) {
          if (f.type == window_ && f.id == 0) {
            w +=
                (f.payload[0] & 0x7f) << 24 |
                f.payload[1] << 16 |
                f.payload[2] << 8 |
                f.payload[3];
          }
        }
        return w;
      }

      Uint8List part = Uint8List(16 * 1024);
      List<int> sent = List<int>.filled(streams, 0);
      int total = 0;
      int idle = 0;
      while (idle < 10) {
        bool moved = false;
        for (int i = 0; i < streams; i++) {
          if (sent[i] + part.length > 1024 * 1024) continue;
          if (total + part.length > window()) break;
          c.send(frame(data, 0, 1 + 2 * i, part));
          sent[i] += part.length;
          total += part.length;
          moved = true;
        }
        if (moved) {
          idle = 0;
          await c._socket.flush();
        } else {
          idle++;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      expect(c.frames.where((Frame f) => f.type == goAway), isEmpty);
      // the window came back: the client sent all of it
      expect(total, streams * 1024 * 1024);
      Set<int> reset = <int>{
        for (Frame f in c.frames)
          if (f.type == rst && f.code == enhanceYourCalm) f.id,
      };
      // at most 16 MiB stay unread: 24 of the 1 MiB streams or more go
      expect(reset.length, greaterThanOrEqualTo(streams - 16));
      expect(reset.length, lessThan(streams));
      c.destroy();
    });

    test('padding comes back to the stream window at once', () async {
      handler = (HttpRequest req) => Completer<void>().future;
      Client c = await Client.connect();
      c.send(
        frame(
          headers,
          endHeaders,
          1,
          hpack(<(String, String)>[
            (':method', 'POST'),
            (':scheme', 'http'),
            (':path', '/'),
          ]),
        ),
      );
      // PADDED: 1 length byte, 3 data bytes, 200 bytes of padding
      c.send(
        frame(data, 0x8, 1, <int>[200, 1, 2, 3, ...List<int>.filled(200, 0)]),
      );
      Frame f = await c
          .next((Frame f) => f.type == window_ && f.id == 1)
          .timeout(const Duration(seconds: 5));
      int inc =
          (f.payload[0] & 0x7f) << 24 |
          f.payload[1] << 16 |
          f.payload[2] << 8 |
          f.payload[3];
      expect(inc, 201);
      c.destroy();
    });

    test('a client that does not read gets no more answers made: the out '
        'buffer stays bounded', () async {
      int seen = 0;
      handler = (HttpRequest req) async {
        seen++;
        req.response.headers.set('x-pad', 'p' * 200);
        await req.response.close();
      };
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      unawaited(s.done.then<void>((Object? _) {}, onError: (Object _) {}));
      StreamSubscription<Uint8List> sub = s.listen(
        (Uint8List _) {},
        onError: (Object _) {},
      );
      sub.pause();
      s.add(preface);
      const int total = 40000;
      BytesBuilder all = BytesBuilder();
      for (int i = 0; i < total; i++) {
        all.add(
          frame(
            headers,
            endHeaders | endStream,
            1 + 2 * i,
            hpack(<(String, String)>[
              (':method', 'HEAD'),
              (':scheme', 'http'),
              (':path', '/'),
            ]),
          ),
        );
      }
      try {
        s.add(all.takeBytes());
        await s.flush().timeout(const Duration(seconds: 2));
      } on Object {
        // the server stopped reading: the client's writes wait
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      // each answer is over 200 bytes: past 1 MiB unsent (plus the socket
      // buffers) the server stops
      expect(seen, lessThan(total ~/ 2));
      s.destroy();
    });

    for ((String, List<int>) c in <(String, List<int>)>[
      (
        'a SETTINGS that never ends',
        <int>[
          ...ascii.encode('PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'),
          ...<int>[0, 0x40, 0, settings, 0, 0, 0, 0, 0],
        ],
      ),
      (
        'a frame that never ends',
        <int>[...preface, 0, 0x40, 0, data, 0, 0, 0, 0, 1],
      ),
    ]) {
      test('${c.$1}, one byte at a time: closed at the idle timeout', () async {
        Socket s = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        unawaited(s.done.then<void>((Object? _) {}, onError: (Object _) {}));
        bool closed = false;
        s.listen(
          (Uint8List _) {},
          onError: (Object _) => closed = true,
          onDone: () => closed = true,
        );
        s.add(c.$2);
        Stopwatch t = Stopwatch()..start();
        // a byte each 0.5 s; the idle timeout is 2 s
        while (!closed && t.elapsedMilliseconds < 8000) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          try {
            s.add(<int>[0]);
            await s.flush();
          } on Object {
            closed = true;
          }
        }
        expect(closed, isTrue);
        expect(t.elapsedMilliseconds, lessThan(5000));
        s.destroy();
      });
    }

    test('a body over maxBodySize gets 413, other streams go on', () async {
      Client c = await Client.connect();
      c.send(
        frame(
          headers,
          endHeaders,
          1,
          hpack(<(String, String)>[
            (':method', 'POST'),
            (':scheme', 'http'),
            (':path', '/'),
            ('content-length', '100000'),
          ]),
        ),
      );
      expect(await c.statusOf(1), '413');
      c.get(3);
      expect(await c.statusOf(3), '200');
      c.destroy();
    });

    test('a body that stalls gets 408 on its stream', () async {
      Client c = await Client.connect();
      c.send(
        frame(
          headers,
          endHeaders,
          1,
          hpack(<(String, String)>[
            (':method', 'POST'),
            (':scheme', 'http'),
            (':path', '/'),
          ]),
        ),
      );
      c.send(frame(data, 0, 1, <int>[1, 2, 3]));
      // the small body is read before the handler runs: the server
      // answers 408 itself, then ends the stream (RST NO_ERROR)
      Frame f = await c.next(
        (Frame f) => f.id == 1 && (f.type == headers || f.type == rst),
      );
      expect(f.type, headers);
      expect(await c.statusOf(1), '408');
      expect((await c.rstOf(1)).code, 0);
      c.destroy();
    });

    test('minBodyRate: a trickle gets 408, a gRPC stream does not', () async {
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        minBodyRate: 1000,
        minBodyRateGrace: const Duration(seconds: 1),
      );
      server.http2 = true;
      server.listen((HttpRequest req) => handler(req));
      handler = (HttpRequest req) => Completer<void>().future;
      Client c = await Client.connect();
      for (int id in <int>[1, 3]) {
        c.send(
          frame(
            headers,
            endHeaders,
            id,
            hpack(<(String, String)>[
              (':method', 'POST'),
              (':scheme', 'http'),
              (':path', '/'),
              if (id == 3) ('content-type', 'application/grpc'),
            ]),
          ),
        );
      }
      // a byte every 300 ms on both: far under 1000 a second; each byte
      // keeps bodyTimeout away
      for (int i = 0; i < 10; i++) {
        c.send(frame(data, 0, 1, <int>[1]));
        c.send(frame(data, 0, 3, <int>[1]));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      expect(await c.statusOf(1), '408');
      expect(c.frames.where((Frame f) => f.id == 3 && f.type != data), isEmpty);
      c.destroy();
    });

    test('an answer the client gives no window is reset, then the '
        'connection closes', () async {
      Client c = await Client.connect();
      // SETTINGS_INITIAL_WINDOW_SIZE 0, and never a WINDOW_UPDATE
      c.send(frame(settings, 0, 0, <int>[0, 4, 0, 0, 0, 0]));
      c.get(1);
      // the stall time is the idle timeout (2 s here)
      expect((await c.rstOf(1).timeout(const Duration(seconds: 8))).code, 8);
      await c.closed.timeout(const Duration(seconds: 8));
      c.destroy();
    });

    group('answers that wait for clients: http2AnswerBudget '
        '(CVE-2019-9517)', () {
      const int mib = 1 << 20;
      // SETTINGS_INITIAL_WINDOW_SIZE 0, and never a WINDOW_UPDATE
      List<int> noWindow = frame(settings, 0, 0, <int>[0, 4, 0, 0, 0, 0]);
      List<int> give(int id, int n) => frame(window_, 0, id, <int>[
        n >> 24,
        n >> 16 & 255,
        n >> 8 & 255,
        n & 255,
      ]);
      List<(String, String)> path(String p) => <(String, String)>[
        (':method', 'GET'),
        (':scheme', 'http'),
        (':path', p),
        (':authority', 'a'),
      ];

      /// waits until the server holds [bytes] or more
      Future<void> held(int bytes) async {
        DateTime end = DateTime.now().add(const Duration(seconds: 5));
        while (server.h2Held.bytes < bytes) {
          if (DateTime.now().isAfter(end)) {
            fail('the server holds ${server.h2Held.bytes}, not $bytes');
          }
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      Future<void> heldNothing() async {
        DateTime end = DateTime.now().add(const Duration(seconds: 5));
        while (server.h2Held.bytes != 0 && DateTime.now().isBefore(end)) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(server.h2Held.bytes, 0);
      }

      setUp(() {
        handler = (HttpRequest req) async {
          String p = req.uri.path;
          req.response.add(
            p.startsWith('/mib/')
                ? Uint8List(int.parse(p.substring(5)) * mib)
                : <int>[1, 2, 3],
          );
          await req.response.close();
        };
      });

      test('past the budget the answers that wait the longest with no '
          'progress are reset; a download that moves is not, and a window '
          'of one byte is no progress', () async {
        server.http2AnswerBudget = 8 * mib;
        // a client that reads its 4 MiB answer part by part
        Client slow = await Client.connect();
        slow.get(1, fields: path('/mib/4'));
        await held(3 * mib);

        /// the slow client takes 16 KiB more: its answer moved
        Future<void> slowMoves() async {
          int got = slow.frames.where((Frame f) => f.type == data).length;
          slow.send(give(0, 16384));
          slow.send(give(1, 16384));
          await slow.next(
            (Frame f) =>
                slow.frames.where((Frame f) => f.type == data).length > got,
          );
        }

        // the attacker: no window, 1 MiB answers
        Client c = await Client.connect();
        c.send(noWindow);
        for (int id = 1; id <= 5; id += 2) {
          c.get(id, fields: path('/mib/1'));
        }
        await held(7 * mib);
        await slowMoves();
        // one more passes 8 MiB, so the server sheds to 6 MiB: the three
        // answers that wait the longest, not the download
        c.get(7, fields: path('/mib/1'));
        // well before the 2 s stall reset (CANCEL)
        for (int id in <int>[1, 3, 5]) {
          Frame f = await c.rstOf(id).timeout(const Duration(seconds: 1));
          expect(f.code, enhanceYourCalm);
        }
        expect(server.h2Held.bytes, lessThanOrEqualTo(6 * mib));
        // a window of one byte is no progress: stream 7 keeps its place
        c.send(give(0, 1));
        c.send(give(7, 1));
        await c.next((Frame f) => f.type == data && f.id == 7);
        c.get(9, fields: path('/mib/1'));
        c.get(11, fields: path('/mib/1'));
        await held(7 * mib);
        await slowMoves();
        c.get(13, fields: path('/mib/1'));
        for (int id in <int>[7, 9, 11]) {
          Frame f = await c.rstOf(id).timeout(const Duration(seconds: 1));
          expect(f.code, enhanceYourCalm);
        }
        expect(slow.frames.any((Frame f) => f.type == rst), isFalse);
        expect(c.frames.where((Frame f) => f.type == rst).length, 6);
        // the connection of the attacker lives: a stream with a window
        // gets its answer
        c.get(15);
        c.send(give(15, 100));
        c.send(give(0, 100));
        await c.next((Frame f) => f.type == data && f.id == 15);
        // and the slow client gets its whole answer
        slow.send(give(0, 8 * mib));
        slow.send(give(1, 8 * mib));
        await slow.next(
          (Frame f) => f.type == data && f.flags & endStream != 0,
        );
        int bytes = 0;
        for (Frame f in slow.frames) {
          if (f.type == data) bytes += f.payload.length;
        }
        expect(bytes, 4 * mib);
        c.destroy();
        slow.destroy();
        await heldNothing();
      });

      test('an answer in a pool buffer counts the buffer, not only its '
          'bytes', () async {
        server.http2AnswerBudget = 0;
        Client c = await Client.connect();
        c.send(noWindow);
        // 1 MiB and 1 byte waits in a 2 MiB buffer
        handler = (HttpRequest req) async {
          req.response.add(Uint8List(mib + 1));
          await req.response.close();
        };
        c.get(1);
        await held(2 * mib);
        c.destroy();
        await heldNothing();
      });

      test('small answers count too: each stream that waits costs '
          '2 KiB', () async {
        server.http2AnswerBudget = 64 * 1024;
        Client c = await Client.connect();
        c.send(noWindow);
        for (int i = 0; i < 100; i++) {
          c.get(1 + 2 * i);
        }
        Frame f = await c.rstOf(1).timeout(const Duration(seconds: 1));
        expect(f.code, enhanceYourCalm);
        // a stream with a window still gets its answer
        c.get(201);
        c.send(give(201, 100));
        c.send(give(0, 100));
        await c.next((Frame f) => f.type == data && f.id == 201);
        expect(server.h2Held.bytes, lessThanOrEqualTo(64 * 1024));
        expect(server.h2Held.bytes, greaterThan(0));
        c.destroy();
        await heldNothing();
      });

      test('one answer bigger than the budget goes out when no other '
          'answer waits', () async {
        server.http2AnswerBudget = mib;
        Client c = await Client.connect();
        c.get(1, fields: path('/mib/4'));
        await held(3 * mib);
        c.send(give(0, 8 * mib));
        c.send(give(1, 8 * mib));
        await c.next((Frame f) => f.type == data && f.flags & endStream != 0);
        expect(c.frames.any((Frame f) => f.type == rst), isFalse);
        c.destroy();
        await heldNothing();
      });

      test('0 stops the limit', () async {
        server.http2AnswerBudget = 0;
        Client c = await Client.connect();
        c.send(noWindow);
        for (int id = 1; id <= 5; id += 2) {
          c.get(id, fields: path('/mib/1'));
        }
        await held(3 * mib);
        expect(c.frames.any((Frame f) => f.type == rst), isFalse);
        c.destroy();
        await heldNothing();
      });
    });

    test(
      'PRIORITY frames are ignored, a self dependency is a stream error',
      () async {
        Client c = await Client.connect();
        c.send(frame(priority, 0, 3, <int>[0, 0, 0, 1, 16]));
        c.get(5);
        expect(await c.statusOf(5), '200');
        c.send(frame(priority, 0, 7, <int>[0, 0, 0, 7, 16]));
        expect((await c.rstOf(7)).code, protocolError);
        c.get(9);
        expect(await c.statusOf(9), '200');
        c.destroy();
      },
    );
  });

  group('idle and shutdown', () {
    test(
      'an idle connection gets GOAWAY and closes after idleTimeout',
      () async {
        Client c = await Client.connect();
        c.get(1);
        expect(await c.statusOf(1), '200');
        await c.closed.timeout(const Duration(seconds: 8));
        expect(c.frames.any((Frame f) => f.type == goAway), isTrue);
        c.destroy();
      },
    );

    test('a client GOAWAY: open streams still get their answers', () async {
      Completer<void> go = Completer<void>();
      handler = (HttpRequest req) async {
        await go.future;
        req.response.write('ok');
        await req.response.close();
      };
      Client c = await Client.connect();
      c.get(1);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      c.send(frame(goAway, 0, 0, <int>[0, 0, 0, 1, 0, 0, 0, 0]));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      go.complete();
      expect(await c.statusOf(1), '200');
      await c.closed.timeout(const Duration(seconds: 5));
      c.destroy();
    });

    test('a graceful server close: GOAWAY, open streams finish', () async {
      Completer<void> go = Completer<void>();
      handler = (HttpRequest req) async {
        await go.future;
        req.response.write('ok');
        await req.response.close();
      };
      Client c = await Client.connect();
      c.get(1);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      Future<void> closing = server.close();
      Frame g = await c.goAwayFrame();
      expect(g.code, 0);
      go.complete();
      expect(await c.statusOf(1), '200');
      await closing.timeout(const Duration(seconds: 5));
      c.destroy();
    });
  });

  group('a block the same as the last one (request memo)', () {
    /// a literal field with incremental indexing: a new table entry
    List<int> indexed(String name, String value) => <int>[
      0x40,
      ...hpackInt(name.length, 7, 0),
      ...latin1.encode(name),
      ...hpackInt(value.length, 7, 0),
      ...latin1.encode(value),
    ];

    test('the same bytes after a table change give the new fields', () async {
      List<String> seen = <String>[];
      handler = (HttpRequest req) async {
        seen.add('${req.uri} ${req.headers.value('x-v')}');
        await req.response.close();
      };
      Client c = await Client.connect();
      List<int> get = hpack(getFields);
      // 0xbe: the newest table entry
      List<int> newest = <int>[...get, 0xbe];
      c.send(
        frame(headers, endHeaders | endStream, 1, <int>[
          ...get,
          ...indexed('x-v', 'one'),
        ]),
      );
      expect(await c.statusOf(1), '200');
      c.send(frame(headers, endHeaders | endStream, 3, newest));
      expect(await c.statusOf(3), '200');
      c.send(frame(headers, endHeaders | endStream, 5, newest));
      expect(await c.statusOf(5), '200');
      c.send(
        frame(headers, endHeaders | endStream, 7, <int>[
          ...get,
          ...indexed('x-v', 'two'),
        ]),
      );
      expect(await c.statusOf(7), '200');
      c.send(frame(headers, endHeaders | endStream, 9, newest));
      expect(await c.statusOf(9), '200');
      expect(seen, <String>['/ one', '/ one', '/ one', '/ two', '/ two']);
      c.destroy();
    });

    test(
      'the same block again gives the same request, another one its own',
      () async {
        List<String> seen = <String>[];
        handler = (HttpRequest req) async {
          seen.add('${req.method} ${req.uri} ${req.headers.value('x-a')}');
          await req.response.close();
        };
        Client c = await Client.connect();
        List<(String, String)> a = <(String, String)>[
          (':method', 'GET'),
          (':scheme', 'http'),
          (':path', '/a?x=1'),
          (':authority', 'h'),
          ('x-a', '1'),
        ];
        List<(String, String)> b = <(String, String)>[
          ...a.take(2),
          (':path', '/a?x=2'),
          ...a.skip(3),
        ];
        c.get(1, fields: a);
        expect(await c.statusOf(1), '200');
        c.get(3, fields: a);
        expect(await c.statusOf(3), '200');
        c.get(5, fields: b);
        expect(await c.statusOf(5), '200');
        c.get(7, fields: a);
        expect(await c.statusOf(7), '200');
        expect(seen, <String>[
          'GET /a?x=1 1',
          'GET /a?x=1 1',
          'GET /a?x=2 1',
          'GET /a?x=1 1',
        ]);
        c.destroy();
      },
    );

    test('a bad block again is reset again', () async {
      Client c = await Client.connect();
      List<(String, String)> bad = <(String, String)>[
        ...getFields,
        ('X-Up', '1'),
      ];
      c.get(1, fields: bad);
      expect((await c.rstOf(1)).code, protocolError);
      c.get(3, fields: bad);
      expect((await c.rstOf(3)).code, protocolError);
      c.get(5);
      expect(await c.statusOf(5), '200');
      c.destroy();
    });

    test(
      'a content-length and the end of the stream, again: reset again',
      () async {
        Client c = await Client.connect();
        List<(String, String)> post = <(String, String)>[
          (':method', 'POST'),
          (':scheme', 'http'),
          (':path', '/'),
          ('content-length', '3'),
        ];
        // with a body first: the block is remembered
        c.get(1, fields: post, end: false);
        c.send(frame(data, endStream, 1, <int>[1, 2, 3]));
        expect(await c.statusOf(1), '200');
        c.get(3, fields: post);
        expect((await c.rstOf(3)).code, protocolError);
        c.destroy();
      },
    );

    test('trailers with the bytes of the last request are trailers', () async {
      Client c = await Client.connect();
      List<(String, String)> post = <(String, String)>[
        (':method', 'POST'),
        (':scheme', 'http'),
        (':path', '/'),
      ];
      c.get(1, fields: post);
      expect(await c.statusOf(1), '200');
      // the same block on an open stream: trailers with pseudo fields
      c.get(3, fields: post, end: false);
      c.get(3, fields: post);
      expect((await c.rstOf(3)).code, protocolError);
      c.destroy();
    });
  });

  group('our HPACK table for answers', () {
    Future<Uint8List> headBlock(Client c, int id) async =>
        (await c.next((Frame f) => f.type == headers && f.id == id)).payload;

    /// SETTINGS_HEADER_TABLE_SIZE
    List<int> tableSize(int n) => frame(settings, 0, 0, <int>[
      0,
      1,
      n >> 24,
      (n >> 16) & 0xff,
      (n >> 8) & 0xff,
      n & 0xff,
    ]);

    test('a new client size mid-connection: the next block starts with '
        'size updates, also an answer with no handler', () async {
      Client c = await Client.connect();
      c.get(1);
      expect((await headBlock(c, 1))[0], 0x88);
      c.send(tableSize(0));
      c.get(3);
      // update to 0, then to 0, then :status 200
      expect((await headBlock(c, 3)).sublist(0, 3), <int>[0x20, 0x20, 0x88]);
      c.get(5);
      expect((await headBlock(c, 5))[0], 0x88);
      c.send(tableSize(100));
      c.send(
        frame(
          headers,
          endStream,
          7,
          hpack(<(String, String)>[...getFields, ('x-a', 'v' * 10000)]),
        ),
      );
      c.send(
        frame(
          continuation,
          endHeaders,
          7,
          hpack(<(String, String)>[('x-b', 'v' * 10000)]),
        ),
      );
      // 431 from _answerNow: update to 0, then 100 (31 + 69), then :status
      expect((await headBlock(c, 7)).sublist(0, 4), <int>[
        0x20,
        0x3f,
        0x45,
        0x08,
      ]);
      c.destroy();
    });
  });
}
