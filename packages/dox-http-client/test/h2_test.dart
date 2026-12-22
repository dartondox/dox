import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_http_client/src/h2/h2.dart';
import 'package:dox_io/hpack.dart';
import 'package:test/test.dart';

import '_frames.dart';

class Stream1 with H2Stream {}

/// Writes down what it hears.
class Log implements H2Listener {
  final List<String> events = <String>[];

  @override
  void onHead(H2Stream s, int status, Uint8List lines, int coding, int length) {
    String text = utf8
        .decode(lines, allowMalformed: true)
        .replaceAll('\n', '|');
    events.add('${s.id} head $status $text $coding $length');
  }

  @override
  void onData(
    H2Stream s,
    Uint8List b,
    int from,
    int to,
    bool last,
  ) => events.add(
    '${s.id} data ${utf8.decode(b.sublist(from, to), allowMalformed: true)}',
  );

  @override
  void onEnd(H2Stream s) => events.add('${s.id} end');

  @override
  void onReset(H2Stream s, {required bool bad, required bool unused}) =>
      events.add('${s.id} reset${bad ? ' bad' : ''}${unused ? ' unused' : ''}');

  @override
  void onWrote(H2Stream s, int total) => events.add('${s.id} wrote $total');
}

/// A connection with no socket.
class Conn {
  final Log log = Log();
  late final H2 h2 = H2(log);

  List<String> get events => log.events;

  /// Opens a stream: a GET, or a request with a body that comes later.
  Stream1 open({bool more = false, String head = 'GET / HTTP/1.1\r\n'}) {
    Stream1 s = Stream1();
    h2.open(s, utf8.encode('${head}host: a.test\r\n\r\n'), more: more);
    return s;
  }

  /// Gives it bytes. They must be used to the end.
  void take(List<List<int>> frames) {
    Uint8List b = join(frames);
    expect(h2.recv(b, b.length), b.length);
  }

  /// What it wants to send, as if the socket took it.
  Uint8List sent() {
    Uint8List out = h2.out.sublist(h2.outAt, h2.outEnd);
    h2.wrote(out.length);
    return out;
  }
}

Uint8List join(List<List<int>> parts) =>
    Uint8List.fromList(<int>[for (List<int> part in parts) ...part]);

/// The frames in [bytes], as [type, flags, stream, length].
List<List<int>> framesOf(Uint8List bytes) {
  List<List<int>> list = <List<int>>[];
  // the preface of the connection is not a frame
  int start = bytes.isNotEmpty && bytes[0] == 0x50 ? 24 : 0;
  for (int p = start; p < bytes.length;) {
    int n = bytes[p] << 16 | bytes[p + 1] << 8 | bytes[p + 2];
    list.add(<int>[bytes[p + 3], bytes[p + 4], read32(bytes, p + 5), n]);
    p += 9 + n;
  }
  return list;
}

Uint8List head(int stream, int flags, List<String> fields) =>
    frame(1, flags, stream, block(fields));

void main() {
  test('an answer in any split', () {
    Uint8List fields = block(<String>[':status: 200', 'x-a: 1', 'x-b:  two ']);
    Uint8List bytes = join(<List<int>>[
      settings(),
      // 100 Continue, a head in 2 frames, a padded DATA, trailers
      head(1, 4, <String>[':status: 100']),
      frame(1, 0, 1, fields.sublist(0, 3)),
      frame(9, 4, 1, fields.sublist(3)),
      frame(0, 8, 1, <int>[3, ...'hello---'.codeUnits]),
      frame(0x55, 0, 1, 'a frame type nobody knows'.codeUnits),
      frame(0, 0, 1, ' world'.codeUnits),
      head(1, 5, <String>['x-trailer: t']),
    ]);
    const List<String> want = <String>[
      '1 head 200 x-a:1|x-b:two| 0 -1',
      '1 data hello',
      '1 data  world',
      '1 end',
    ];
    Conn whole = Conn();
    expect(whole.open().id, 1);
    expect(
      latin1.decode(whole.sent()),
      startsWith('PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'),
    );
    whole.take(<List<int>>[bytes]);
    expect(whole.events, want);
    expect(whole.h2.streams, isEmpty);

    Conn parts = Conn()..open();
    List<int> held = <int>[];
    for (int byte in bytes) {
      held.add(byte);
      int used = parts.h2.recv(Uint8List.fromList(held), held.length);
      held.removeRange(0, used);
    }
    expect(held, isEmpty);
    expect(parts.events, want);
  });

  test('the fields of a request', () {
    Conn conn = Conn();
    conn.sent();
    Uint8List request = utf8.encode(
      'PUT /a?b=1 HTTP/1.1\r\ncookie: c\r\nconnection: close\r\nx-name:  Döx \r\n'
      'te: trailers\r\nkeep-alive: 1\r\nproxy-connection: a\r\nupgrade: b\r\n'
      'host: a.test:8443\r\naccept: */*\r\ntransfer-encoding: chunked\r\nx-e: \r\n'
      '\r\nbody',
    );
    int length = conn.h2.open(Stream1(), request);
    expect(utf8.decode(request.sublist(length)), 'body');
    conn.h2.flush();
    Uint8List out = conn.sent();
    List<List<int>> frames = framesOf(out);
    expect(frames, <List<int>>[
      <int>[1, 4, 1, frames[0][3]],
      <int>[0, 1, 1, 4],
    ]);
    Uint8List fields = out.sublist(9, 9 + frames[0][3]);
    expect(BlockReader().read(fields), <String>[
      ':method: PUT',
      ':scheme: https',
      ':authority: a.test:8443',
      ':path: /a?b=1',
      'cookie: c',
      'x-name: Döx',
      'accept: */*',
      'x-e: ',
    ]);
    // a secret has the mark "never in a table"
    expect(fields, containsAllInOrder(<int>[0x1f, 32 - 15, 1, 0x63]));
  });

  test('a big request head goes out in more frames', () {
    Conn conn = Conn();
    conn.sent();
    String big = 'v' * 40000;
    conn.h2.open(
      Stream1(),
      utf8.encode('GET / HTTP/1.1\r\nhost: a\r\nx-big: $big\r\n\r\n'),
    );
    Uint8List out = conn.sent();
    List<List<int>> frames = framesOf(out);
    expect(
      <List<int>>[for (List<int> f in frames) f.sublist(0, 3)],
      <List<int>>[
        <int>[1, 1, 1],
        <int>[9, 0, 1],
        <int>[9, 4, 1],
      ],
    );
    List<int> fields = <int>[
      ...out.sublist(9, 9 + 16384),
      ...out.sublist(18 + 16384, 18 + 2 * 16384),
      ...out.sublist(27 + 2 * 16384),
    ];
    expect(BlockReader().read(fields).last, 'x-big: $big');
  });

  test('the request body waits for the windows', () {
    Conn conn = Conn();
    Stream1 s = conn.open(more: true);
    conn.h2.send(s, Uint8List(100000), true);
    // the window of a connection and of a stream starts at 65535
    expect(conn.events.last, '1 wrote 65535');
    // room for the stream only: the connection has none
    conn.take(<List<int>>[settings(), frame(8, 0, 1, be32(50000))]);
    expect(conn.events.last, '1 wrote 65535');
    conn.take(<List<int>>[frame(8, 0, 0, be32(20000))]);
    expect(conn.events.last, '1 wrote 85535');
    conn.take(<List<int>>[frame(8, 0, 0, be32(1000000))]);
    expect(conn.events.last, '1 wrote 100000');
    List<List<int>> frames = framesOf(conn.sent());
    // the last DATA frame has END_STREAM
    expect(frames.where((List<int> f) => f[0] == 0).last[1], 1);
    expect(
      frames
          .where((List<int> f) => f[0] == 0)
          .fold<int>(0, (int sum, List<int> f) => sum + f[3]),
      100000,
    );
  });

  test('a window can go below zero', () {
    Conn conn = Conn();
    Stream1 s = conn.open(more: true);
    conn.h2.send(s, Uint8List(100000), true);
    conn.take(<List<int>>[
      settings(<int, int>{4: 1000}),
      frame(8, 0, 0, be32(1000000)),
      // 65535 are out, and the window is 1000: this is not enough
      frame(8, 0, 1, be32(64535)),
    ]);
    expect(conn.events.last, '1 wrote 65535');
    conn.take(<List<int>>[frame(8, 0, 1, be32(7))]);
    expect(conn.events.last, '1 wrote 65542');
  });

  test('a lot of request body stops at the limit, and streams take turns', () {
    Conn conn = Conn();
    conn.take(<List<int>>[
      settings(<int, int>{4: 0x7fffffff}),
      frame(8, 0, 0, be32(0x70000000)),
    ]);
    Stream1 one = conn.open(more: true);
    Stream1 two = conn.open(more: true);
    conn.h2.send(one, Uint8List(2 << 20), false);
    expect(conn.h2.waiting, lessThan(300 * 1024));
    conn.h2.send(two, Uint8List(100000), false);
    List<int> order = <int>[];
    int total = 0;
    while (conn.h2.waiting > 0) {
      for (List<int> f in framesOf(conn.sent())) {
        if (f[0] != 0) continue;
        total += f[3];
        order.add(f[2]);
      }
      conn.h2.flush();
      expect(conn.h2.waiting, lessThan(300 * 1024));
    }
    expect(total, (2 << 20) + 100000);
    // the second one does not wait for the end of the first one
    expect(order.lastIndexOf(3), lessThan(order.length ~/ 2));
  });

  test('the caller can change the bytes after a send', () {
    Conn conn = Conn();
    Stream1 s = conn.open(more: true);
    conn.sent();
    Uint8List bytes = Uint8List(70000)..fillRange(0, 70000, 7);
    conn.h2.send(s, bytes, false);
    bytes.fillRange(0, 70000, 9);
    conn.h2.send(s, bytes, true);
    conn.take(<List<int>>[
      settings(<int, int>{4: 1000000}),
      frame(8, 0, 0, be32(1000000)),
    ]);
    Uint8List out = conn.sent();
    List<int> got = <int>[];
    int p = 0;
    for (List<int> f in framesOf(out)) {
      if (f[0] == 0) got.addAll(out.sublist(p + 9, p + 9 + f[3]));
      p += 9 + f[3];
    }
    expect(got.length, 140000);
    expect(got.sublist(0, 70000).toSet(), <int>{7});
    expect(got.sublist(70000).toSet(), <int>{9});
  });

  test('stream errors keep the connection', () {
    Conn conn = Conn();
    List<List<int>> frames = <List<int>>[settings()];
    List<String> want = <String>[];
    void bad(List<List<int>> Function(int stream) of) {
      int id = conn.open().id;
      frames.addAll(of(id));
      want.add('$id reset bad');
    }

    List<List<int>> Function(int) fields(List<String> list) =>
        (int id) => <List<int>>[head(id, 5, list)];

    // DATA before the head
    bad(
      (int id) => <List<int>>[
        frame(0, 0, id, <int>[1]),
      ],
    );
    bad(fields(<String>[':status: 200', 'X-A: 1']));
    bad(fields(<String>[':status: 200', 'x a: 1']));
    bad(fields(<String>[':status: 200', 'x-a: 1\n2']));
    bad(fields(<String>[':status: 200', 'x-a: 1\u0000']));
    // the pseudo fields: only one `:status`, and first
    bad(fields(<String>['x-a: 1']));
    bad(fields(<String>['x-a: 1', ':status: 200']));
    bad(fields(<String>[':status: 200', ':status: 200']));
    bad(fields(<String>[':status: 200', ':path: /']));
    bad(fields(<String>[':status: 20']));
    bad(fields(<String>[':status: 2x0']));
    bad(fields(<String>[':status: 099']));
    bad(fields(<String>[':status: 101']));
    // an end with no real head
    bad(fields(<String>[':status: 103']));
    // headers of an HTTP/1.1 connection
    bad(fields(<String>[':status: 200', 'connection: close']));
    bad(fields(<String>[':status: 200', 'transfer-encoding: chunked']));
    // bad lengths
    bad(fields(<String>[':status: 200', 'content-length: 1x']));
    bad(
      fields(<String>[
        ':status: 200',
        'content-length: 0',
        'content-length: 1',
      ]),
    );
    // a head with too many bytes
    bad(
      (int id) => <List<int>>[
        frame(1, 1, id, block(<String>[':status: 200'])),
        for (int i = 0; i < 5; i++)
          frame(9, i == 4 ? 4 : 0, id, block(<String>['x-a: ${'v' * 15000}'])),
      ],
    );
    expect(conn.h2.streams, hasLength(want.length));
    conn.take(frames);
    expect(conn.events, want);
    expect(conn.h2.streams, isEmpty);
    expect(conn.h2.hasRoom, isTrue);
    // frames for the streams that are gone are fine
    conn.take(<List<int>>[
      frame(0, 1, 7, <int>[1]),
      frame(3, 0, 1, be32(8)),
      frame(8, 0, 1, be32(8)),
      head(3, 5, <String>[':status: 200']),
    ]);
    expect(conn.events, want);
  });

  test('a body must have its length', () {
    Conn conn = Conn();
    void answer(
      String length,
      List<int> bodies,
      String want, {
      bool trailers = false,
    }) {
      Stream1 s = conn.open();
      conn.events.clear();
      conn.take(<List<int>>[
        settings(),
        head(s.id, bodies.isEmpty ? 5 : 4, <String>[
          ':status: 200',
          'content-length: $length',
        ]),
        for (int i = 0; i < bodies.length; i++)
          frame(
            0,
            i == bodies.length - 1 && !trailers ? 1 : 0,
            s.id,
            Uint8List(bodies[i]),
          ),
        if (trailers) head(s.id, 5, <String>['x-a: 1']),
      ]);
      expect(conn.events.last, '${s.id} $want', reason: '$length $bodies');
    }

    answer('5', <int>[2, 3], 'end');
    answer('5', <int>[2, 3], 'end', trailers: true);
    answer('0', <int>[], 'end');
    answer('5', <int>[], 'reset bad');
    answer('5', <int>[4], 'reset bad');
    answer('5', <int>[4], 'reset bad', trailers: true);
    answer('5', <int>[3, 3, 1], 'reset bad');
    // an answer to HEAD, and a 304, have the length of another answer
    for (bool bodiless in <bool>[true, false]) {
      Stream1 s = Stream1();
      conn.h2.open(
        s,
        utf8.encode('HEAD / HTTP/1.1\r\nhost: a\r\n\r\n'),
        bodiless: bodiless,
      );
      conn.take(<List<int>>[
        head(s.id, 5, <String>[
          ':status: ${bodiless ? 200 : 304}',
          'content-length: 5',
        ]),
      ]);
      expect(conn.events.last, '${s.id} end');
    }
  });

  test('more DATA than the window of a stream', () {
    Conn conn = Conn()..open();
    conn.take(<List<int>>[
      settings(),
      head(1, 4, <String>[':status: 200']),
      for (int i = 0; i < h2Window ~/ 16384 + 1; i++)
        frame(0, 0, 1, Uint8List(16384)),
    ]);
    expect(conn.events.last, '1 reset bad');
    expect(conn.h2.hasRoom, isTrue);
  });

  test('connection errors', () {
    List<int> ok = block(<String>[':status: 200']);
    Map<String, List<List<int>>> bad = <String, List<List<int>>>{
      'no SETTINGS first': <List<int>>[frame(6, 0, 0, Uint8List(8))],
      'PUSH_PROMISE': <List<int>>[settings(), frame(5, 4, 1, be32(2))],
      'a frame over 16384 bytes': <List<int>>[
        settings(),
        <int>[0, 0x40, 1, 0, 0, 0, 0, 0, 1],
      ],
      'not HPACK': <List<int>>[
        settings(),
        frame(1, 4, 1, List<int>.filled(6, 0xff)),
      ],
      'a frame in a header block': <List<int>>[
        settings(),
        frame(1, 0, 1, ok),
        frame(6, 0, 0, Uint8List(8)),
      ],
      'CONTINUATION of another stream': <List<int>>[
        settings(),
        frame(1, 0, 1, ok),
        frame(9, 4, 3),
      ],
      'CONTINUATION with no HEADERS': <List<int>>[settings(), frame(9, 4, 1)],
      'a stream that was never open': <List<int>>[
        settings(),
        frame(0, 0, 99, <int>[1]),
      ],
      'a stream of the server': <List<int>>[settings(), frame(1, 4, 2, ok)],
      'a window over 2^31 - 1': <List<int>>[
        settings(),
        frame(8, 0, 0, be32(0x7fffffff)),
      ],
      'a window of 0 more': <List<int>>[settings(), frame(8, 0, 0, be32(0))],
      'SETTINGS with a window over 2^31 - 1': <List<int>>[
        settings(<int, int>{4: 0x80000000}),
      ],
      'SETTINGS with a small frame size': <List<int>>[
        settings(<int, int>{5: 1000}),
      ],
      'SETTINGS with a bad size': <List<int>>[
        frame(4, 0, 0, <int>[1]),
      ],
      'padding longer than the frame': <List<int>>[
        settings(),
        frame(0, 8, 1, <int>[9, 1, 2]),
      ],
      'PING with a bad size': <List<int>>[
        settings(),
        frame(6, 0, 0, <int>[1]),
      ],
      'a small GOAWAY': <List<int>>[
        settings(),
        frame(7, 0, 0, <int>[1]),
      ],
      'DATA with no stream': <List<int>>[
        settings(),
        frame(0, 0, 0, <int>[1]),
      ],
    };
    for (MapEntry<String, List<List<int>>> one in bad.entries) {
      Conn conn = Conn()..open();
      conn.sent();
      Uint8List b = join(one.value);
      expect(conn.h2.recv(b, b.length), lessThan(0), reason: one.key);
      // GOAWAY is the last frame
      expect(framesOf(conn.sent()).last[0], 7, reason: one.key);
      expect(conn.h2.hasRoom, isFalse);
      expect(conn.h2.recv(b, 0), lessThan(0));
    }
  });

  test('PING, SETTINGS and GOAWAY', () {
    Conn conn = Conn();
    for (int i = 0; i < 3; i++) {
      conn.open();
    }
    conn.sent();
    conn.take(<List<int>>[
      settings(),
      frame(6, 0, 0, '12345678'.codeUnits),
      frame(6, 1, 0, 'abcdefgh'.codeUnits),
      // SETTINGS_MAX_CONCURRENT_STREAMS
      settings(<int, int>{3: 3}),
    ]);
    expect(
      conn.sent(),
      join(<List<int>>[
        frame(4, 1, 0),
        frame(6, 1, 0, '12345678'.codeUnits),
        frame(4, 1, 0),
      ]),
    );
    expect(conn.h2.hasRoom, isFalse);
    // the server worked on stream 1 only
    conn.take(<List<int>>[
      frame(7, 0, 0, <int>[...be32(1), ...be32(0)]),
    ]);
    expect(conn.h2.goaway, isTrue);
    expect(conn.events, <String>['5 reset unused', '3 reset unused']);
    expect(conn.h2.streams.keys, <int>[1]);
    // and it refuses one
    conn.take(<List<int>>[frame(3, 0, 1, be32(7))]);
    expect(conn.events.last, '1 reset unused');
  });

  test('a server with a smaller header table hears it in the next block', () {
    /// the first byte of the header block that the next request sends
    int first(Conn conn) {
      conn.sent();
      conn.open();
      Uint8List out = conn.sent();
      expect(framesOf(out).single[0], 1);
      return out[9];
    }

    // RFC 7541, 4.2: a dynamic table size update of 0, only one time
    const int update = 0x20;
    const int get = 0x82;
    for (List<int> sizes in <List<int>>[
      <int>[0],
      <int>[256],
      <int>[4095],
      // smaller and back before the next request
      <int>[100, 4096],
    ]) {
      Conn conn = Conn()..open();
      conn.take(<List<int>>[
        for (int size in sizes) settings(<int, int>{1: size}),
      ]);
      expect(first(conn), update, reason: '$sizes');
      expect(first(conn), get, reason: '$sizes');
      conn.take(<List<int>>[
        settings(<int, int>{1: 0}),
      ]);
      expect(first(conn), get, reason: 'its table is empty already');
    }
    for (int size in <int>[4096, 65536]) {
      Conn conn = Conn()..open();
      conn.take(<List<int>>[
        settings(<int, int>{1: size}),
      ]);
      expect(first(conn), get, reason: '$size');
    }
  });

  test('before the SETTINGS there are not too many streams', () {
    Conn conn = Conn();
    int n = 0;
    while (conn.h2.hasRoom) {
      conn.open();
      n++;
    }
    expect(n, 100);
    conn.take(<List<int>>[settings()]);
    expect(conn.h2.hasRoom, isTrue);
  });

  test('release gives the server room', () {
    Conn conn = Conn();
    Stream1 s = conn.open();
    conn.take(<List<int>>[
      settings(),
      head(1, 4, <String>[':status: 200']),
    ]);
    conn.sent();
    // small parts: no frame for each one
    conn.h2.release(s, 1000);
    expect(conn.h2.waiting, 0);
    conn.h2.release(s, h2Window ~/ 2);
    expect(conn.sent(), frame(8, 0, 1, be32(h2Window ~/ 2 + 1000)));
    // an answer before the end of the request: RST_STREAM
    s = conn.open(more: true);
    conn.sent();
    conn.take(<List<int>>[
      head(3, 5, <String>[':status: 413']),
    ]);
    expect(conn.sent(), frame(3, 0, 3, be32(h2Cancel)));
    expect(conn.events.last, '3 end');
  });

  test('the connection gets its room back also with a slow stream', () {
    Conn conn = Conn();
    int room = 16 << 20;
    for (int i = 0; i < 200; i++) {
      Stream1 s = conn.open();
      conn.take(<List<int>>[
        settings(),
        head(s.id, 4, <String>[':status: 200']),
        // a full window that nobody reads
        for (int j = 0; j < h2Window ~/ 16384; j++)
          frame(0, 0, s.id, Uint8List(16384)),
      ]);
      room -= h2Window;
      Uint8List out = conn.sent();
      for (int p = 0; p < out.length;) {
        int n = out[p] << 16 | out[p + 1] << 8 | out[p + 2];
        if (out[p + 3] == 8 && read32(out, p + 5) == 0) {
          room += read32(out, p + 9);
        }
        p += 9 + n;
      }
      expect(room, greaterThan(0));
    }
    expect(conn.events.where((String e) => e.contains('reset')), isEmpty);
  });

  test('answers to the server have a limit only while they wait', () {
    Uint8List ping = frame(6, 0, 0, Uint8List(8));
    // a long upload: `out` is never empty, but the socket takes the bytes
    Conn conn = Conn();
    conn.take(<List<int>>[settings()]);
    conn.h2.send(conn.open(more: true), Uint8List(30000), false);
    for (int i = 0; i < 400000; i++) {
      if (conn.h2.recv(ping, ping.length) != ping.length) fail('$i');
      conn.h2.wrote(conn.h2.waiting - 1);
    }
    // a server that sends PING and reads nothing
    conn = Conn();
    conn.take(<List<int>>[settings()]);
    int pings = 0;
    while (conn.h2.recv(ping, ping.length) >= 0) {
      pings++;
    }
    expect(pings, inInclusiveRange(100000, 300000));
    expect(conn.h2.waiting, lessThan(5 << 20));
  });

  test('floods of empty frames end', () {
    int until(Conn conn, Uint8List bytes) {
      for (int i = 0; i < 5000; i++) {
        if (conn.h2.recv(bytes, bytes.length) < 0) return i;
      }
      return -1;
    }

    Conn conn = Conn()..open();
    conn.take(<List<int>>[
      settings(),
      head(1, 4, <String>[':status: 200']),
    ]);
    expect(until(conn, frame(0, 0, 1)), 1000);
    conn = Conn()..open();
    conn.take(<List<int>>[settings(), frame(1, 0, 1)]);
    expect(until(conn, frame(9, 0, 1)), 1000);
    // with bytes in them, a block has a limit too
    conn = Conn()..open();
    conn.take(<List<int>>[settings(), frame(1, 0, 1)]);
    expect(until(conn, frame(9, 0, 1, Uint8List(16384))), 8);
  });

  test('a header bomb gives one failed request', () {
    // an entry of 4000 bytes in the table, then 5000 times its index
    Conn conn = Conn()
      ..open()
      ..open();
    Uint8List entry = block(<String>['x-a: ${'v' * 3900}']);
    // with indexing
    entry[0] = 0x40;
    conn.take(<List<int>>[
      settings(),
      frame(1, 5, 1, <int>[
        0x88,
        ...entry,
        ...List<int>.filled(5000, 0x80 | 62),
      ]),
      // the table is still right
      frame(1, 5, 3, <int>[0x88, 0x80 | 62]),
    ]);
    expect(conn.events.first, '1 reset bad');
    expect(conn.events[1], startsWith('3 head 200 x-a:vvv'));
    expect(conn.events[2], '3 end');
  });

  test('changed bytes never throw', () {
    Uint8List good = join(<List<int>>[
      settings(<int, int>{3: 9, 4: 70000}),
      head(1, 4, <String>[':status: 200', 'content-length: 6', 'x-a: 1']),
      frame(0, 8, 1, <int>[2, ...'abc--'.codeUnits]),
      frame(8, 0, 0, be32(1000)),
      frame(1, 0, 3, <int>[0x88, 0x40, 1, 0x61, 0x82, 0xff, 0xff]),
      frame(9, 4, 3, <int>[0x3f, 0xe1, 0x1f, 0xbe]),
      frame(0, 1, 1, 'def'.codeUnits),
      frame(3, 0, 5, be32(7)),
      frame(6, 0, 0, Uint8List(8)),
      frame(7, 0, 0, <int>[...be32(5), ...be32(0)]),
    ]);
    Random random = Random(20261222);
    for (int round = 0; round < 50000; round++) {
      Uint8List bytes = Uint8List.fromList(good);
      for (int i = random.nextInt(4); i >= 0; i--) {
        bytes[random.nextInt(bytes.length)] = random.nextInt(256);
      }
      Conn conn = Conn()
        ..open()
        ..open(more: true)
        ..open();
      int split = random.nextInt(bytes.length);
      try {
        int used = conn.h2.recv(bytes, split);
        if (used < 0) continue;
        conn.h2.recv(bytes.sublist(used), bytes.length - used);
      } catch (e, trace) {
        fail('round $round: $e\n$trace\n$bytes');
      }
    }
  });

  test('with no stream numbers left it takes no request', () {
    Conn conn = Conn();
    conn.take(<List<int>>[settings()]);
    conn.h2.skipToLastStream();
    expect(conn.h2.hasRoom, isTrue);
    conn.open();
    expect(conn.h2.hasRoom, isFalse);
    expect(conn.h2.goaway, isTrue);
  });

  group('HPACK', () {
    List<int> hex(String text) => <int>[
      for (int i = 0; i < text.length; i += 2)
        int.parse(text.substring(i, i + 2), radix: 16),
    ];

    test('the examples of RFC 7541, C.6', () {
      BlockReader reader = BlockReader();
      const String date = 'date: Mon, 21 Oct 2013 20:13:21 GMT';
      const String location = 'location: https://www.example.com';
      expect(
        reader.read(
          hex(
            '488264025885aec3771a4b6196d07abe941054d444a8200595040b8166e082a6'
            '2d1bff6e919d29ad171863c78f0b97c8e9ae82ae43d3',
          ),
        ),
        <String>[':status: 302', 'cache-control: private', date, location],
      );
      expect(reader.read(hex('4883640effc1c0bf')), <String>[
        ':status: 307',
        'cache-control: private',
        date,
        location,
      ]);
    });

    test('bad blocks', () {
      for (String bad in <String>[
        '80', // index 0
        'be', // past the table
        '3fe21f', // a table size over 4096
        '8820', // a table size after a field
        '40', // cut
        '0005616263', // a cut string
        'ffffffffffff', // a big number
        '0081ff00', // bad Huffman padding
      ]) {
        expect(
          () => BlockReader().read(hex(bad)),
          throwsA(isA<HpackException>()),
          reason: bad,
        );
      }
    });
  });
}
