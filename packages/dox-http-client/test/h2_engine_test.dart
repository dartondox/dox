import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '_frames.dart';
import 'edge_test.dart' show Peer, collect, failsWith, pattern, wait;
import 'tls_test.dart' show Authority, Cert;

// HTTP/2 with a server that writes the frames by hand.

/// The window of a stream: what the client takes before its reader does.
const int window = 256 * 1024;

const int cancelled = 8;
const int refused = 7;

/// What the client sent on a stream.
sealed class In {
  In(this.stream);
  final int stream;
}

class Head extends In {
  Head(super.stream, this.fields, this.end);
  final List<String> fields;
  final bool end;

  String get(String name) => fields
      .firstWhere(
        (String f) => f.startsWith('$name: '),
        orElse: () => '$name: ',
      )
      .substring(name.length + 2);
  String get path => get(':path');
}

class Data extends In {
  Data(super.stream, this.bytes, this.end);
  final Uint8List bytes;
  final bool end;
}

class Rst extends In {
  Rst(super.stream, this.code);
  final int code;
}

/// One whole request.
class Asked {
  Asked(this.head, this.body);
  final Head head;
  final Uint8List body;
  int get stream => head.stream;
}

/// The server side of one HTTP/2 connection.
class H2Peer {
  H2Peer(this.peer);

  final Peer peer;
  final BlockReader _reader = BlockReader();
  final StreamController<In> _in = StreamController<In>();
  late final StreamIterator<In> _frames = StreamIterator<In>(_in.stream);

  /// the room that the client gave for the answers
  int _room = 65535;
  int _startRoom = 65535;
  final Map<int, int> _rooms = <int, int>{};
  Completer<void> _more = Completer<void>();

  /// true: the client gets no room for its request bodies
  bool hold = false;

  /// true: the stream was stopped by the client
  final Map<int, int> resets = <int, int>{};

  /// body bytes of answers that went out
  int sent = 0;

  int get number => peer.number;

  void put(int type, int flags, int stream, [List<int> payload = none]) =>
      peer.socket.add(frame(type, flags, stream, payload));

  void _wake() {
    _more.complete();
    _more = Completer<void>();
  }

  /// Reads until the client is gone, or says GOAWAY.
  Future<void> read() async {
    try {
      await _read();
    } finally {
      _wake();
      await _in.close();
    }
  }

  Future<void> _read() async {
    if (await peer.take(24) == null) return;
    List<int> block = <int>[];
    int first = 0;
    while (true) {
      Uint8List? h = await peer.take(9);
      if (h == null) return;
      int type = h[3];
      int flags = h[4];
      int stream = read32(h, 5);
      int size = h[0] << 16 | h[1] << 8 | h[2];
      Uint8List? p = size == 0 ? Uint8List(0) : await peer.take(size);
      if (p == null) return;
      switch (type) {
        case 0:
          if (size > 0 && !hold) {
            // the room is free again at once
            put(8, 0, 0, be32(size));
            if (flags & 1 == 0) put(8, 0, stream, be32(size));
          }
          _in.add(Data(stream, p, flags & 1 != 0));
        case 1 || 9:
          if (type == 1) {
            block = <int>[];
            first = flags;
          }
          block.addAll(p);
          if (flags & 4 == 0) continue;
          _rooms.putIfAbsent(stream, () => _startRoom);
          _in.add(Head(stream, _reader.read(block), first & 1 != 0));
        case 3:
          resets[stream] = read32(p);
          _in.add(Rst(stream, read32(p)));
          _wake();
        case 4 when flags & 1 == 0:
          for (int i = 0; i < size; i += 6) {
            if (p[i + 1] == 4) _startRoom = read32(p, i + 2);
          }
          put(4, 1, 0);
        case 6 when flags & 1 == 0:
          put(6, 1, 0, p);
        case 7:
          return;
        case 8 when stream == 0:
          _room += read32(p);
          _wake();
        case 8:
          _rooms[stream] = (_rooms[stream] ?? _startRoom) + read32(p);
          _wake();
      }
    }
  }

  /// The next frame of the client that is for a test. Null: it is gone.
  Future<In?> next() async => await _frames.moveNext() ? _frames.current : null;

  Future<Head?> nextHead() async {
    while (true) {
      In? got = await next();
      if (got == null || got is Head) return got as Head?;
    }
  }

  /// Reads one whole request.
  Future<Asked?> request() async {
    Head? head = await nextHead();
    if (head == null) return null;
    BytesBuilder body = BytesBuilder();
    bool end = head.end;
    while (!end) {
      In? got = await next();
      if (got == null) return null;
      if (got is! Data || got.stream != head.stream) continue;
      body.add(got.bytes);
      end = got.end;
    }
    return Asked(head, body.takeBytes());
  }

  void head(
    int stream,
    int status, [
    List<String> fields = const <String>[],
    bool end = false,
  ]) {
    put(1, end ? 5 : 4, stream, block(<String>[':status: $status', ...fields]));
  }

  /// Bytes of an answer body, as far as the client gives room. False: the
  /// client stopped the stream, or it is gone.
  Future<bool> data(int stream, List<int> bytes, bool end) async {
    for (int at = 0; at < bytes.length;) {
      if (resets.containsKey(stream) || peer.ended.isCompleted) return false;
      int room = _rooms[stream] ?? _startRoom;
      if (_room < room) room = _room;
      if (room <= 0) {
        await _more.future;
        continue;
      }
      int n = bytes.length - at;
      if (n > 16384) n = 16384;
      if (n > room) n = room;
      put(
        0,
        end && at + n == bytes.length ? 1 : 0,
        stream,
        bytes.sublist(at, at + n),
      );
      at += n;
      _room -= n;
      _rooms[stream] = (_rooms[stream] ?? _startRoom) - n;
      sent += n;
    }
    return true;
  }

  Future<void> answer(
    int stream,
    int status, [
    List<int> body = none,
    List<String> fields = const <String>[],
  ]) async {
    head(stream, status, fields, body.isEmpty);
    if (body.isNotEmpty) await data(stream, body, true);
  }

  void goaway(int last) => put(7, 0, 0, <int>[...be32(last), ...be32(0)]);

  void reset(int stream, int code) => put(3, 0, stream, be32(code));

  Future<void> idle() async {
    while (await next() != null) {}
  }
}

/// An HTTP/2 server for `localhost`. `serve` gets each connection.
class H2Server {
  H2Server(this._socket);

  static late Cert cert;

  static Future<H2Server> start(
    Future<void> Function(H2Peer peer) serve, {
    Map<int, int> first = const <int, int>{},
  }) async {
    SecurityContext context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(cert.pem))
      ..usePrivateKeyBytes(utf8.encode(cert.key))
      ..setAlpnProtocols(<String>['h2'], true);
    H2Server server = H2Server(
      await SecureServerSocket.bind('127.0.0.1', 0, context),
    );
    server._socket.listen(
      (SecureSocket socket) {
        H2Peer peer = H2Peer(Peer(socket, server.peers.length));
        server.peers.add(peer);
        peer.peer.socket.add(settings(first));
        peer.read().ignore();
        serve(peer).ignore();
      },
      onError: (Object _) {},
      cancelOnError: false,
    );
    addTearDown(server.close);
    return server;
  }

  final SecureServerSocket _socket;
  final List<H2Peer> peers = <H2Peer>[];

  int get count => peers.length;
  Uri url([String path = '/']) =>
      Uri.parse('https://localhost:${_socket.port}$path');

  Future<void> close() async {
    await _socket.close();
    for (H2Peer peer in peers) {
      peer.peer.socket.destroy();
    }
  }
}

/// Answers each request with its method, its path and the length of its body.
Future<void> echo(H2Peer peer) async {
  while (true) {
    Asked? asked = await peer.request();
    if (asked == null) return;
    String text =
        '${asked.head.get(':method')} ${asked.head.path} ${asked.body.length}';
    await peer.answer(asked.stream, 200, text.codeUnits);
  }
}

void main() {
  late Directory dir;
  late String trust;

  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('dox_h2_test');
    Authority authority = Authority(dir.path.replaceAll(r'\', '/'));
    Cert root = authority.authority();
    trust = root.pem;
    H2Server.cert = authority.leaf(root, 'DNS:localhost');
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  DoxHttpClient make({
    int maxConnectionsPerHost = 0,
    int maxResponseSize = 0,
    Duration idleTimeout = const Duration(seconds: 15),
  }) {
    DoxHttpClient client = DoxHttpClient(
      trustedCertificates: trust,
      timeout: const Duration(seconds: 10),
      idleTimeout: idleTimeout,
      maxConnectionsPerHost: maxConnectionsPerHost,
      maxResponseSize: maxResponseSize,
      lookup: (String host) async => <InternetAddress>[
        InternetAddress.loopbackIPv4,
      ],
    );
    addTearDown(client.close);
    return client;
  }

  Future<String> text(Future<DoxHttpClientResponse> answer) async =>
      (await answer).body;

  test('requests share one connection', () async {
    List<Head> seen = <Head>[];
    H2Server server = await H2Server.start((H2Peer peer) async {
      while (true) {
        Asked? asked = await peer.request();
        if (asked == null) return;
        seen.add(asked.head);
        await peer.answer(
          asked.stream,
          200,
          asked.head.path.codeUnits,
          <String>['x-a: 1', 'content-type: text/plain'],
        );
      }
    });
    DoxHttpClient client = make();
    for (int i = 1; i <= 3; i++) {
      DoxHttpClientResponse res = await client.get(
        server.url('/p$i?q=1'),
        headers: <String, String>{'X-Name': 'Dox', 'Connection': 'close'},
      );
      expect(res.statusCode, 200);
      expect(res.body, '/p$i?q=1');
      expect(res.headers['x-a'], '1');
      expect(res.headers['content-type'], 'text/plain');
    }
    expect(server.count, 1);
    // the pseudo fields first, no `host` and no `connection`
    expect(
      seen.first.fields
          .map((String f) => f.substring(0, f.indexOf(':', 1)))
          .take(4),
      <String>[':method', ':scheme', ':authority', ':path'],
    );
    expect(seen.first.get(':authority'), 'localhost:${server.url().port}');
    expect(seen.first.get(':scheme'), 'https');
    expect(seen.first.get('x-name'), 'Dox');
    expect(
      seen.first.fields.where(
        (String f) => f.startsWith('host') || f.startsWith('connection'),
      ),
      isEmpty,
    );
  });

  test('20 requests are open, and the last one is answered first', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      await peer.answer((await peer.request())!.stream, 200, 'first'.codeUnits);
      List<Head> open = <Head>[];
      while (open.length < 20) {
        open.add((await peer.nextHead())!);
      }
      for (Head head in open.reversed) {
        await peer.answer(head.stream, 200, head.path.codeUnits);
      }
      await peer.idle();
    });
    DoxHttpClient client = make();
    await client.get(server.url());
    List<int> order = <int>[];
    await Future.wait(<Future<void>>[
      for (int i = 0; i < 20; i++)
        text(client.get(server.url('/n$i'))).then((String body) {
          expect(body, '/n$i');
          order.add(i);
        }),
    ]);
    expect(order.first, 19);
    expect(server.count, 1);
  });

  test('requests at the start do not open many connections', () async {
    H2Server server = await H2Server.start(echo);
    DoxHttpClient client = make();
    List<String> all = await Future.wait(<Future<String>>[
      for (int i = 0; i < 50; i++) text(client.get(server.url('/$i'))),
    ]);
    expect(all, <String>[for (int i = 0; i < 50; i++) 'GET /$i 0']);
    expect(server.count, 1);
  });

  test('2000 requests that wait for one connection', () async {
    H2Server server = await H2Server.start(echo);
    DoxHttpClient client = make(maxConnectionsPerHost: 1);
    List<DoxHttpClientResponse> all = await Future.wait(
      <Future<DoxHttpClientResponse>>[
        for (int i = 0; i < 2000; i++) client.get(server.url('/$i')),
      ],
    );
    for (int i = 0; i < 2000; i++) {
      expect(all[i].body, 'GET /$i 0');
    }
    expect(server.count, 1);
  });

  test('big bodies go through the windows', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      while (true) {
        Asked? asked = await peer.request();
        if (asked == null) return;
        await peer.answer(asked.stream, 200, <int>[
          ...asked.body,
          ...pattern(0, 300000),
        ]);
      }
    });
    DoxHttpClient client = make();
    Uint8List body = pattern(5, 200000);
    for (int i = 0; i < 2; i++) {
      DoxHttpClientResponse res = await client.send(
        'POST',
        server.url(),
        bodyBytes: body,
      );
      expect(res.bodyBytes.sublist(0, 200000), body);
      expect(res.bodyBytes.sublist(200000), pattern(0, 300000));
    }
    expect(server.count, 1);
  });

  test('coded bodies and the body limit', () async {
    List<int> plain = utf8.encode('zip ' * 5000);
    H2Server server = await H2Server.start((H2Peer peer) async {
      List<String> coded = <String>['content-encoding: gzip', 'x-a: 1'];
      while (true) {
        Asked? asked = await peer.request();
        if (asked == null) return;
        int s = asked.stream;
        switch (asked.head.path) {
          // a body for HEAD is not correct: the client drops it
          case '/head':
            await peer.answer(s, 200, 'not for HEAD'.codeUnits, coded);
          case '/bad':
            await peer.answer(s, 200, 'this is not gzip'.codeUnits, coded);
          case '/moved':
            await peer.answer(s, 302, 'moved'.codeUnits, coded);
          case '/plain':
            await peer.answer(s, 200, plain);
          case _:
            await peer.answer(s, 200, gzip.encode(plain), coded);
        }
      }
    });
    DoxHttpClient client = make(maxResponseSize: 20000);
    DoxHttpClientResponse res = await client.get(server.url());
    expect(res.bodyBytes, plain);
    expect(res.headers.keys, isNot(contains('content-encoding')));
    res = await client.send('HEAD', server.url('/head'));
    expect(res.bodyBytes, isEmpty);
    expect(res.headers['content-encoding'], 'gzip');
    await expectLater(
      client.get(server.url('/bad')),
      failsWith(DoxHttpFailure.badResponse),
    );
    res = await client.send(
      'GET',
      server.url('/moved'),
      followRedirects: false,
    );
    expect(res.statusCode, 302);
    expect(res.body, 'moved');
    expect(server.count, 1);

    // the limit is for the decoded bytes, and for the bytes as they come
    DoxHttpClient small = make(maxResponseSize: 19999);
    for (String path in <String>['/', '/plain']) {
      await expectLater(
        small.get(server.url(path)),
        failsWith(DoxHttpFailure.responseTooBig),
      );
      DoxHttpClientStreamedResponse part = await small.sendStreamed(
        'GET',
        server.url(path),
      );
      await expectLater(
        collect(part.body),
        failsWith(DoxHttpFailure.responseTooBig),
      );
    }
    expect((await small.send('HEAD', server.url('/head'))).statusCode, 200);
    expect(server.count, 2);
  });

  test('a paused reader stops the server, not the other requests', () async {
    const int size = 4 << 20;
    H2Server server = await H2Server.start((H2Peer peer) async {
      while (true) {
        Head? head = await peer.nextHead();
        if (head == null) return;
        if (head.path == '/small') {
          await peer.answer(head.stream, 200, 'small'.codeUnits);
          continue;
        }
        peer.head(head.stream, 200);
        peer.data(head.stream, pattern(0, size), true).ignore();
      }
    });
    DoxHttpClient client = make();
    // more of them than the first window of a connection has room for
    List<DoxHttpClientStreamedResponse> slow = <DoxHttpClientStreamedResponse>[
      for (int i = 0; i < 5; i++)
        await client.sendStreamed('GET', server.url()),
    ];
    await wait(300);
    H2Peer peer = server.peers.single;
    expect(peer.sent, inInclusiveRange(5 * window, 10 * window));
    int before = peer.sent;
    expect(await text(client.get(server.url('/small'))), 'small');
    await wait(100);
    expect(peer.sent, before + 5);
    for (DoxHttpClientStreamedResponse res in slow) {
      expect(await collect(res.body), pattern(0, size));
    }
    expect(server.count, 1);
  });

  test('a streamed gzip answer is decoded in parts', () async {
    int seed = 7;
    Uint8List plain = Uint8List(2 << 20);
    for (int i = 0; i < plain.length; i++) {
      seed = (seed * 1103515245 + 12345) & 0xffffffff;
      plain[i] = 0x61 + (seed >> 16) % 16;
    }
    List<int> packed = gzip.encode(plain);
    H2Server server = await H2Server.start((H2Peer peer) async {
      while (true) {
        Asked? asked = await peer.request();
        if (asked == null) return;
        await peer.answer(asked.stream, 200, packed, <String>[
          'content-encoding: gzip',
        ]);
      }
    });
    DoxHttpClient client = make();
    DoxHttpClientStreamedResponse res = await client.sendStreamed(
      'GET',
      server.url(),
    );
    await wait(300);
    // a reader that waits: the client holds not much more than the window
    expect(server.peers.single.sent, lessThanOrEqualTo(2 * window));
    expect(packed.length, greaterThan(3 * window));
    expect(await collect(res.body), plain);
    expect(server.count, 1);
  });

  test('an upload is byte-exact', () async {
    const int size = 3 << 20;
    Uint8List all = pattern(0, size);
    List<Asked> seen = <Asked>[];
    int most = 0;
    H2Server server = await H2Server.start((H2Peer peer) async {
      // the uploads share a connection: their frames are mixed
      Map<int, Head> heads = <int, Head>{};
      Map<int, BytesBuilder> bodies = <int, BytesBuilder>{};
      while (true) {
        In? got = await peer.next();
        if (got is Head) {
          heads[got.stream] = got;
          bodies[got.stream] = BytesBuilder();
          if (bodies.length > most) most = bodies.length;
        } else if (got is Data) {
          bodies[got.stream]!.add(got.bytes);
          if (!got.end) continue;
          Uint8List body = bodies.remove(got.stream)!.takeBytes();
          seen.add(Asked(heads[got.stream]!, body));
          await peer.answer(got.stream, 200, 'ok'.codeUnits);
        } else if (got == null) {
          return;
        }
      }
    });
    DoxHttpClient client = make();
    Stream<List<int>> parts() async* {
      for (int at = 0; at < size; at += 70001) {
        yield all.sublist(at, at + 70001 > size ? size : at + 70001);
      }
    }

    await Future.wait(<Future<void>>[
      for (int? length in <int?>[null, size, null])
        client
            .sendStreamed(
              'PUT',
              server.url(),
              body: parts(),
              contentLength: length,
            )
            .then((DoxHttpClientStreamedResponse res) async {
              expect(utf8.decode(await collect(res.body)), 'ok');
            }),
    ]);
    expect(seen, hasLength(3));
    expect(most, 3);
    for (Asked asked in seen) {
      expect(asked.body, all);
      // no HTTP/1.1 framing in HTTP/2
      expect(asked.head.get('transfer-encoding'), '');
    }
  });

  test('an upload stops when the server gives no room', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      peer.hold = true;
      await peer.idle();
    });
    DoxHttpClient client = make();
    int given = 0;
    Stream<List<int>> parts() async* {
      while (true) {
        given += 50000;
        yield Uint8List(50000);
      }
    }

    Future<DoxHttpClientStreamedResponse> answer = client.sendStreamed(
      'PUT',
      server.url(),
      body: parts(),
      timeout: const Duration(milliseconds: 500),
    );
    await expectLater(answer, failsWith(DoxHttpFailure.timeout));
    expect(given, lessThan(2 << 20));
    await wait(50);
    expect(server.peers.single.resets.values, <int>[cancelled]);
  });

  test('an early answer stops the upload and keeps the connection', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      peer.hold = true;
      while (true) {
        Head? head = await peer.nextHead();
        if (head == null) return;
        await peer.answer(head.stream, head.end ? 200 : 413, 'no'.codeUnits);
      }
    });
    DoxHttpClient client = make();
    bool stopped = false;
    Stream<List<int>> parts() async* {
      try {
        while (true) {
          yield Uint8List(10000);
        }
      } finally {
        stopped = true;
      }
    }

    DoxHttpClientStreamedResponse res = await client.sendStreamed(
      'PUT',
      server.url(),
      body: parts(),
    );
    expect(res.statusCode, 413);
    expect(utf8.decode(await collect(res.body)), 'no');
    expect((await client.get(server.url())).statusCode, 200);
    expect(stopped, isTrue);
    expect(server.count, 1);
    expect(server.peers.single.resets.values, <int>[cancelled]);
  });

  test('a timeout, a cancel and an abort stop one stream only', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      while (true) {
        Head? head = await peer.nextHead();
        if (head == null) return;
        switch (head.path) {
          case '/never':
            break;
          case '/half':
            peer.head(head.stream, 200);
            await peer.data(head.stream, 'half'.codeUnits, false);
          case _:
            await peer.answer(head.stream, 200, 'fast'.codeUnits);
        }
      }
    });
    DoxHttpClient client = make();
    await client.get(server.url());
    Future<DoxHttpClientResponse> never = client.get(
      server.url('/never'),
      timeout: const Duration(milliseconds: 150),
    );
    Future<DoxHttpClientResponse> fast = client.get(server.url());
    await expectLater(never, failsWith(DoxHttpFailure.timeout));
    expect(await text(fast), 'fast');
    DoxHttpClientStreamedResponse half = await client.sendStreamed(
      'GET',
      server.url('/half'),
    );
    await for (Uint8List part in half.body) {
      expect(utf8.decode(part), 'half');
      break;
    }
    Completer<void> abort = Completer<void>();
    Future<DoxHttpClientStreamedResponse> late = client.sendStreamed(
      'GET',
      server.url('/never'),
      abort: abort.future,
    );
    late.ignore();
    await wait(30);
    abort.complete();
    await expectLater(late, failsWith(DoxHttpFailure.aborted));
    expect(await text(client.get(server.url())), 'fast');
    expect(server.count, 1);
    expect(server.peers.single.resets, <int, int>{
      3: cancelled,
      7: cancelled,
      9: cancelled,
    });
  });

  test('requests that the server did not work on go out again', () async {
    bool first = true;
    H2Server server = await H2Server.start((H2Peer peer) async {
      if (peer.number == 0) {
        // GOAWAY: no work was done on a stream
        await peer.next();
        peer.goaway(0);
        return peer.idle();
      }
      while (true) {
        Head? head = await peer.nextHead();
        if (head == null) return;
        if (head.path == '/refused' && first) {
          first = false;
          peer.reset(head.stream, refused);
        } else if (head.path == '/broken') {
          peer.reset(head.stream, 2);
        } else {
          await peer.answer(head.stream, 200, head.path.codeUnits);
        }
      }
    });
    DoxHttpClient client = make();
    expect(await text(client.post(server.url('/a'))), '/a');
    expect(server.count, 2);
    expect(await text(client.post(server.url('/refused'))), '/refused');
    await expectLater(
      client.get(server.url('/broken')),
      failsWith(DoxHttpFailure.connectionClosed),
    );
    expect(server.count, 2);
  });

  test('a request goes out again one time only', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      await peer.next();
      peer.goaway(0);
      await peer.idle();
    });
    await expectLater(
      make().post(server.url()),
      failsWith(DoxHttpFailure.connectionClosed),
    );
    expect(server.count, 2);
  });

  test('GOAWAY lets the open requests end', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      if (peer.number > 0) return echo(peer);
      Head one = (await peer.nextHead())!;
      peer.goaway(one.stream);
      peer.head(one.stream, 200);
      await wait(150);
      await peer.data(one.stream, 'old'.codeUnits, true);
      await peer.idle();
    });
    DoxHttpClient client = make(maxConnectionsPerHost: 1);
    Future<String> old = text(client.get(server.url()));
    await wait(100);
    // it does not wait for the old connection
    expect(await text(client.get(server.url('/new'))), 'GET /new 0');
    expect(await old, 'old');
    expect(server.count, 2);
  });

  for (bool closes in <bool>[true, false]) {
    test('a connection that ${closes ? 'closes' : 'has an error'} fails its '
        'requests', () async {
      H2Server server = await H2Server.start((H2Peer peer) async {
        await peer.answer((await peer.request())!.stream, 200, 'a'.codeUnits);
        int one = (await peer.request())!.stream;
        int two = (await peer.request())!.stream;
        // one whole answer, then the end, in one write
        List<int> last = <int>[
          ...frame(1, 5, one, block(<String>[':status: 204'])),
          // a PUSH_PROMISE is an error
          if (closes)
            ...frame(1, 4, two, block(<String>[':status: 200']))
          else
            ...frame(5, 4, two, be32(2)),
        ];
        peer.peer.socket.add(last);
        await peer.peer.socket.flush();
        if (closes) return peer.peer.socket.destroy();
        await peer.idle();
      });
      DoxHttpClient client = make();
      await client.get(server.url());
      Future<DoxHttpClientResponse> one = client.post(server.url());
      Future<DoxHttpClientResponse> two = client.post(server.url());
      two.ignore();
      expect((await one).statusCode, 204);
      await expectLater(
        two,
        failsWith(
          closes ? DoxHttpFailure.connectionClosed : DoxHttpFailure.badResponse,
        ),
      );
      expect(server.count, 1);
    });
  }

  test('the stream limit of the server makes requests wait', () async {
    int most = 0;
    H2Server server = await H2Server.start(
      (H2Peer peer) async {
        int open = 0;
        while (true) {
          Head? head = await peer.nextHead();
          if (head == null) return;
          if (++open > most) most = open;
          Future<void> later() async {
            await wait(20);
            open--;
            await peer.answer(head.stream, 200, head.path.codeUnits);
          }

          later().ignore();
        }
      },
      // SETTINGS_MAX_CONCURRENT_STREAMS
      first: <int, int>{3: 1},
    );
    DoxHttpClient client = make(maxConnectionsPerHost: 1);
    await client.get(server.url());
    List<String> order = <String>[];
    await Future.wait(<Future<void>>[
      for (int i = 0; i < 4; i++)
        text(client.get(server.url('/$i'))).then(order.add),
    ]);
    expect(order, <String>['/0', '/1', '/2', '/3']);
    expect(most, 1);
    expect(server.count, 1);
    // with no limit of connections, more connections take them
    client = make();
    await client.get(server.url());
    await Future.wait(<Future<void>>[
      for (int i = 0; i < 3; i++) client.get(server.url('/$i')),
    ]);
    expect(server.count, greaterThan(2));
  });

  test('requests over a limit that the client did not know yet', () async {
    // "1 stream at a time" comes with the first answer
    H2Server server = await H2Server.start((H2Peer peer) async {
      int heads = 0;
      int busy = 0;
      while (true) {
        Head? head = await peer.nextHead();
        if (head == null) return;
        heads++;
        if (heads > 4) {
          await peer.answer(head.stream, 200, 'ok'.codeUnits);
        } else if (busy > 0) {
          peer.reset(head.stream, refused);
        } else {
          busy = head.stream;
        }
        if (heads == 4) {
          peer.peer.socket.add(settings(<int, int>{3: 1}));
          await peer.answer(busy, 200, 'ok'.codeUnits);
        }
      }
    });
    DoxHttpClient client = make(maxConnectionsPerHost: 1);
    List<String> all = await Future.wait(<Future<String>>[
      for (int i = 0; i < 4; i++) text(client.post(server.url())),
    ]);
    expect(all, everyElement('ok'));
    expect(server.count, 1);
  });

  test('a server with no HTTP/2 gets HTTP/1.1', () async {
    int connections = 0;
    SecurityContext context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(H2Server.cert.pem))
      ..usePrivateKeyBytes(utf8.encode(H2Server.cert.key));
    SecureServerSocket socket = await SecureServerSocket.bind(
      '127.0.0.1',
      0,
      context,
    );
    addTearDown(socket.close);
    socket.listen((SecureSocket s) async {
      Peer peer = Peer(s, connections++);
      while (await peer.head() != null) {
        peer.write('HTTP/1.1 200 OK\r\ncontent-length: 5\r\n\r\nhello');
      }
    });
    DoxHttpClient client = make();
    Uri url = Uri.parse('https://localhost:${socket.port}/');
    for (int i = 0; i < 3; i++) {
      expect(await text(client.get(url)), 'hello');
    }
    expect(connections, 1);
    List<String> all = await Future.wait(<Future<String>>[
      for (int i = 0; i < 10; i++) text(client.get(url)),
    ]);
    expect(all, everyElement('hello'));
  });

  test('the idle timeout is from the end of the last request', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      while (true) {
        Head? head = await peer.nextHead();
        if (head == null) return;
        await wait(head.path == '/slow' ? 500 : 0);
        await peer.answer(head.stream, 200, 'ok'.codeUnits);
      }
    });
    DoxHttpClient client = make(idleTimeout: const Duration(milliseconds: 300));
    await client.get(server.url());
    expect(await text(client.get(server.url('/slow'))), 'ok');
    await client.get(server.url());
    expect(server.count, 1);
    H2Peer peer = server.peers.single;
    expect(peer.peer.ended.isCompleted, isFalse);
    await peer.peer.ended.future.timeout(const Duration(seconds: 5));
    await client.get(server.url());
    expect(server.count, 2);
  });

  test('an idle connection is read before the next request', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      if (peer.number > 0) return echo(peer);
      int stream = (await peer.request())!.stream;
      await peer.answer(stream, 200, 'first'.codeUnits);
      await wait(50);
      peer.goaway(stream);
      await peer.idle();
    });
    DoxHttpClient client = make();
    await client.get(server.url());
    // the GOAWAY is on its way, or here
    await wait(48);
    sleep(const Duration(milliseconds: 5));
    expect(await text(client.post(server.url('/x'))), 'POST /x 0');
    await wait(100);
    expect(await text(client.post(server.url('/y'))), 'POST /y 0');
    expect(server.count, 2);
  });

  test('a streamed bad body of a redirect ends at once', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      while (true) {
        Head? head = await peer.nextHead();
        if (head == null) return;
        if (head.path != '/') {
          await peer.answer(head.stream, 200, 'ok'.codeUnits);
          continue;
        }
        peer.head(head.stream, 302, <String>[
          'location: /x',
          'content-encoding: gzip',
        ]);
        // no end of the stream
        await peer.data(head.stream, 'this is not gzip'.codeUnits, false);
      }
    });
    DoxHttpClient client = make();
    DoxHttpClientStreamedResponse res = await client.sendStreamed(
      'GET',
      server.url(),
      followRedirects: false,
    );
    expect(res.statusCode, 302);
    expect(await collect(res.body), isEmpty);
    res = await client.sendStreamed('GET', server.url());
    expect(utf8.decode(await collect(res.body)), 'ok');
    expect(server.count, 1);
  });

  test('a whole coded answer stays when the connection closes', () async {
    Uint8List plain = Uint8List(2 << 20);
    for (int i = 0; i < plain.length; i++) {
      plain[i] = 0x61 + i % 7;
    }
    List<int> packed = gzip.encode(plain);
    H2Server server = await H2Server.start((H2Peer peer) async {
      if (peer.number > 0) return echo(peer);
      int stream = (await peer.request())!.stream;
      await peer.answer(stream, 200, packed, <String>[
        'content-encoding: gzip',
      ]);
      peer.goaway(stream);
      await peer.peer.socket.flush();
      await peer.peer.socket.close();
    });
    DoxHttpClient client = make(maxConnectionsPerHost: 1);
    DoxHttpClientStreamedResponse res = await client.sendStreamed(
      'GET',
      server.url(),
    );
    await wait(100);
    // a new request does not wait for it, also with a limit of 1 connection
    expect(await text(client.get(server.url('/x'))), 'GET /x 0');
    expect(server.count, 2);
    expect(await collect(res.body), plain);
  });

  test('a connection that went dead gets no new request', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      if (peer.number > 0) return echo(peer);
      int stream = (await peer.request())!.stream;
      await peer.answer(stream, 200, 'first'.codeUnits);
      // reads nothing and sends nothing from now on
      peer.peer.pause();
    });
    DoxHttpClient client = make();
    await client.get(server.url());
    await expectLater(
      client.post(server.url(), timeout: const Duration(milliseconds: 150)),
      failsWith(DoxHttpFailure.timeout),
    );
    expect(await text(client.post(server.url('/x'))), 'POST /x 0');
    expect(server.count, 2);
  });

  test('close ends the open requests', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      while (true) {
        Head? head = await peer.nextHead();
        if (head == null) return;
        if (head.path == '/half') {
          peer.head(head.stream, 200);
          await peer.data(head.stream, 'half'.codeUnits, false);
        }
      }
    });
    DoxHttpClient client = make();
    DoxHttpClientStreamedResponse half = await client.sendStreamed(
      'GET',
      server.url('/half'),
    );
    Future<void> body = expectLater(
      collect(half.body),
      failsWith(DoxHttpFailure.clientClosed),
    );
    List<Future<void>> never = <Future<void>>[
      for (int i = 0; i < 3; i++)
        expectLater(
          client.get(server.url('/never')),
          failsWith(DoxHttpFailure.clientClosed),
        ),
    ];
    await wait(50);
    client.close();
    await Future.wait(<Future<void>>[body, ...never]);
    await server.peers.single.peer.ended.future.timeout(
      const Duration(seconds: 5),
    );
  });

  test('a call of the user can close the client while it reads', () async {
    H2Server server = await H2Server.start((H2Peer peer) async {
      await peer.answer((await peer.request())!.stream, 200, 'a'.codeUnits);
      List<int> open = <int>[
        for (int i = 0; i < 3; i++) (await peer.request())!.stream,
      ];
      peer.peer.socket.add(<int>[
        for (int stream in open) ...<int>[
          ...frame(1, 4, stream, block(<String>[':status: 200'])),
          ...frame(0, 0, stream, 'part'.codeUnits),
        ],
      ]);
      await peer.idle();
    });
    DoxHttpClient client = make();
    await client.get(server.url());
    List<Object> failures = <Object>[];
    int ends = 0;
    Completer<void> done = Completer<void>();
    for (int i = 0; i < 3; i++) {
      client
          .sendStreamed('GET', server.url())
          .then(
            (DoxHttpClientStreamedResponse res) {
              res.body.listen(
                (Uint8List _) => client.close(),
                onError: failures.add,
                onDone: () {
                  if (++ends == 3) done.complete();
                },
              );
            },
            onError: (Object e) {
              failures.add(e);
              if (++ends == 3) done.complete();
            },
          )
          .ignore();
    }
    await done.future.timeout(const Duration(seconds: 5));
    expect(failures, isNotEmpty);
    for (Object e in failures) {
      expect(
        (e as DoxHttpClientException).failure,
        DoxHttpFailure.clientClosed,
      );
    }
  });

  group('a cancel after the server sent the whole answer', () {
    Map<String, Future<void> Function(Stream<Uint8List>)> stops =
        <String, Future<void> Function(Stream<Uint8List>)>{
          'first': (Stream<Uint8List> body) async => body.first,
          'break': (Stream<Uint8List> body) async {
            await for (Uint8List _ in body) {
              break;
            }
          },
          'throw': (Stream<Uint8List> body) async {
            try {
              await for (Uint8List _ in body) {
                throw const FormatException();
              }
            } on FormatException {
              // the listener is gone
            }
          },
        };
    for (MapEntry<String, Future<void> Function(Stream<Uint8List>)> stop
        in stops.entries) {
      test('leaves the other requests alone: ${stop.key}', () async {
        Completer<void> go = Completer<void>();
        H2Server server = await H2Server.start((H2Peer peer) async {
          // the first request of a connection is the one that opened it
          int first = (await peer.nextHead())!.stream;
          peer.head(first, 200);
          List<int> others = <int>[
            for (int i = 0; i < 4; i++) (await peer.nextHead())!.stream,
          ];
          await go.future;
          // one read of the client has both parts
          peer.peer.socket.add(<int>[
            ...frame(0, 0, first, 'one'.codeUnits),
            ...frame(0, 1, first, 'two'.codeUnits),
          ]);
          await wait(100);
          for (int stream in others) {
            await peer.answer(stream, 200, 'ok'.codeUnits);
          }
          await peer.idle();
        });
        DoxHttpClient client = make();
        DoxHttpClientStreamedResponse res = await client.sendStreamed(
          'GET',
          server.url(),
        );
        List<Future<String>> others = <Future<String>>[
          for (int i = 0; i < 4; i++) text(client.get(server.url())),
        ];
        Future<void> stopped = stop.value(res.body);
        go.complete();
        await stopped;
        expect(
          await Future.wait(others).timeout(const Duration(seconds: 5)),
          List<String>.filled(4, 'ok'),
        );
        expect(server.count, 1);
      });
    }
  });

  group('slow handshakes', () {
    /// A server that waits before each handshake: `delay` gives the time in
    /// milliseconds for the number of the connection, null is for ever.
    Future<(Uri, List<Socket>, Set<int>)> start(
      int? Function(int number) delay, {
      Map<int, int> first = const <int, int>{},
      Future<void> Function(H2Peer peer)? serve,
    }) async {
      SecurityContext context = SecurityContext()
        ..useCertificateChainBytes(utf8.encode(H2Server.cert.pem))
        ..usePrivateKeyBytes(utf8.encode(H2Server.cert.key))
        ..setAlpnProtocols(<String>['h2'], true);
      ServerSocket server = await ServerSocket.bind(
        '127.0.0.1',
        0,
        backlog: 500,
      );
      List<Socket> all = <Socket>[];
      Set<int> open = <int>{};
      server.listen((Socket socket) async {
        int me = all.length;
        all.add(socket);
        open.add(me);
        socket.done.ignore();
        int? ms = delay(me);
        if (ms == null) return;
        await wait(ms);
        try {
          SecureSocket tls = await SecureSocket.secureServer(socket, context);
          H2Peer peer = H2Peer(Peer(tls, me));
          tls.add(settings(first));
          serve?.call(peer).ignore();
          if (serve == null) echo(peer).ignore();
          await peer.read();
        } on Object {
          // the client closed it
        }
        open.remove(me);
      });
      addTearDown(() async {
        await server.close();
        for (Socket socket in all) {
          socket.destroy();
        }
      });
      return (Uri.parse('https://localhost:${server.port}/'), all, open);
    }

    test('one HTTP/2 connection takes the requests of the others', () async {
      var (Uri url, List<Socket> all, Set<int> open) = await start(
        (int number) => 700,
      );
      DoxHttpClient client = make();
      List<String> got = await Future.wait(<Future<String>>[
        for (int i = 0; i < 40; i++) text(client.get(url)),
        // an upload that did not start goes too
        client
            .sendStreamed(
              'POST',
              url,
              body: Stream<List<int>>.fromIterable(<List<int>>[
                <int>[1, 2, 3],
              ]),
            )
            .then((DoxHttpClientStreamedResponse res) => res.bytesToString()),
      ]).timeout(const Duration(seconds: 8));
      expect(got, <String>[...List<String>.filled(40, 'GET / 0'), 'POST / 3']);
      // they did open a connection each
      expect(all.length, 41);
      await wait(1000);
      expect(open.length, 1);
      // and it is the one that the next request uses
      expect(await text(client.get(url)), 'GET / 0');
      expect(all.length, 41);
    });

    test('a request on a stuck handshake goes to the good one', () async {
      var (Uri url, List<Socket> all, _) = await start(
        (int number) => number == 0 ? null : 0,
      );
      DoxHttpClient client = make();
      expect(
        await Future.wait(<Future<String>>[
          for (int i = 0; i < 2; i++) text(client.get(url)),
        ]).timeout(const Duration(seconds: 5)),
        <String>['GET / 0', 'GET / 0'],
      );
      expect(all.length, 2);
    });

    test('old stuck handshakes do not hold a new request', () async {
      const int streams = 100; // what one connection takes before its SETTINGS
      Completer<void> go = Completer<void>();
      var (Uri url, List<Socket> all, _) = await start(
        // the first one breaks, the second one is good, and the next two hang
        (int number) => switch (number) {
          1 => 700,
          > streams + 2 => 0,
          _ => null,
        },
        serve: (H2Peer peer) async {
          while (true) {
            Asked? asked = await peer.request();
            if (asked == null) return;
            if (asked.head.path == '/long') {
              go.future
                  .then((_) => peer.answer(asked.stream, 200, 'ok'.codeUnits))
                  .ignore();
            } else {
              await peer.answer(asked.stream, 200, 'ok'.codeUnits);
            }
          }
        },
        first: <int, int>{3: streams},
      );
      DoxHttpClient client = make();
      Future<void> first = expectLater(
        client.get(url),
        failsWith(DoxHttpFailure.connectionClosed),
      );
      List<Future<String>> long = <Future<String>>[
        for (int i = 0; i < streams + 2; i++)
          text(client.get(url.replace(path: '/long'))),
      ];
      while (all.isEmpty) {
        await wait(5);
      }
      all.first.destroy();
      await first;
      await wait(1200);
      expect(all.length, streams + 3);
      // the second connection is full
      expect(
        await text(client.get(url).timeout(const Duration(seconds: 3))),
        'ok',
      );
      go.complete();
      for (Future<String> one in long.take(streams)) {
        expect(await one, 'ok');
      }
      for (Future<String> one in long.skip(streams)) {
        one.ignore();
      }
    });
  });

  // The general rule: whatever happens to a connection, each request on it
  // ends with an answer or an error within its timeout.
  test('each request ends, whatever happens to its connection', () async {
    const int seeds = 12;
    const int requests = 60;
    const Duration limit = Duration(milliseconds: 1500);
    for (int seed = 0; seed < seeds; seed++) {
      Random random = Random(seed);
      H2Server server = await H2Server.start((H2Peer peer) async {
        Future<void> serve(int stream) async {
          await wait(random.nextInt(30));
          int what = random.nextInt(40);
          if (what == 0) return peer.peer.socket.destroy();
          if (what == 1) return peer.goaway(max(0, stream - 2));
          if (what == 2) return; // no answer at all
          if (what < 6) return peer.reset(stream, random.nextInt(9));
          peer.head(stream, 200);
          if (what == 6) return; // no end
          if (what == 7) return peer.reset(stream, cancelled);
          // the end comes in the same write as the part before it
          peer.peer.socket.add(<int>[
            ...frame(0, 0, stream, 'one'.codeUnits),
            if (what > 10) ...frame(0, 1, stream, 'two'.codeUnits),
          ]);
          if (what <= 10) {
            await wait(random.nextInt(20));
            peer.put(0, 1, stream, 'two'.codeUnits);
          }
        }

        while (true) {
          Head? head = await peer.nextHead();
          if (head == null) return;
          serve(head.stream).ignore();
        }
      });
      DoxHttpClient client = DoxHttpClient(
        trustedCertificates: trust,
        timeout: limit,
        maxConnectionsPerHost: 1 + random.nextInt(2),
        lookup: (String host) async => <InternetAddress>[
          InternetAddress.loopbackIPv4,
        ],
      );
      addTearDown(client.close);

      Future<void> one(int mode) async {
        if (mode < 3) {
          await client.get(server.url());
          return;
        }
        if (mode == 3) {
          await client.post(server.url(), body: 'x' * random.nextInt(40000));
          return;
        }
        DoxHttpClientStreamedResponse res = await client.sendStreamed(
          mode == 4 ? 'POST' : 'GET',
          server.url(),
          body: mode == 4
              ? Stream<List<int>>.periodic(
                  const Duration(milliseconds: 3),
                  (int i) => List<int>.filled(500, i),
                ).take(5)
              : null,
        );
        switch (mode) {
          case 5:
            // The timeout is for the head: a body has none.
            await res.body.first.timeout(limit);
          case 6:
            StreamSubscription<Uint8List> sub = res.body.listen(
              null,
              onError: (Object _) {},
            )..pause();
            await wait(random.nextInt(30));
            await sub.cancel();
          case _:
            await res.body.drain<void>().timeout(limit);
        }
      }

      List<Future<void>> all = <Future<void>>[];
      for (int i = 0; i < requests; i++) {
        int mode = random.nextInt(8);
        all.add(
          one(mode)
              .then(
                (_) {},
                onError: (Object e) {
                  if (e is! DoxHttpClientException &&
                      e is! TimeoutException &&
                      e is! StateError) {
                    fail('seed $seed, request $i: $e');
                  }
                },
              )
              .timeout(
                limit * 3,
                onTimeout: () => fail('seed $seed: request $i ($mode) hangs'),
              ),
        );
        if (random.nextInt(4) == 0) await wait(random.nextInt(15));
      }
      await Future.wait(all);
      client.close();
      await server.close();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
