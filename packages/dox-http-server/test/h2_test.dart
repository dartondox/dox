import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:http2/http2.dart';
import 'package:test/test.dart';

late DoxHttpServer server;
late Future<void> Function(HttpRequest req) handler;

Future<void> _echo(HttpRequest req) async {
  BytesBuilder body = BytesBuilder();
  await for (List<int> part in req) {
    body.add(part);
  }
  req.response.headers.set('x-method', req.method);
  req.response.headers.set('x-host', req.headers.value('host') ?? '');
  req.response.add(body.takeBytes());
  await req.response.close();
}

class Answer {
  Answer(this.headers, this.body);
  final Map<String, String> headers;
  final Uint8List body;
  int get status => int.parse(headers[':status']!);
  String get text => utf8.decode(body);
}

Future<ClientTransportConnection> connect() async {
  Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
  return ClientTransportConnection.viaSocket(s);
}

Future<Answer> send(
  ClientTransportConnection c,
  String method,
  String path, {
  List<int>? body,
  Map<String, String> extra = const <String, String>{},
}) async {
  ClientTransportStream stream = c.makeRequest(<Header>[
    Header.ascii(':method', method),
    Header.ascii(':scheme', 'http'),
    Header.ascii(':path', path),
    Header.ascii(':authority', 'example.test'),
    for (MapEntry<String, String> e in extra.entries)
      Header.ascii(e.key, e.value),
  ], endStream: body == null);
  if (body != null) {
    // in parts, to cross frames and windows
    for (int at = 0; at < body.length; at += 50000) {
      int end = at + 50000 < body.length ? at + 50000 : body.length;
      stream.sendData(body.sublist(at, end), endStream: end == body.length);
    }
    if (body.isEmpty) stream.sendData(<int>[], endStream: true);
  }
  Map<String, String> headers = <String, String>{};
  BytesBuilder out = BytesBuilder();
  await for (StreamMessage m in stream.incomingMessages) {
    if (m is HeadersStreamMessage) {
      for (Header h in m.headers) {
        headers[ascii.decode(h.name)] = ascii.decode(h.value);
      }
    } else if (m is DataStreamMessage) {
      out.add(m.bytes);
    }
  }
  return Answer(headers, out.takeBytes());
}

void main() {
  setUp(() async {
    handler = _echo;
    server = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      maxBodySize: 4 * 1024 * 1024,
      idleTimeout: const Duration(seconds: 2),
      bodyTimeout: const Duration(seconds: 2),
    );
    server.http2 = true;
    server.listen((HttpRequest req) => handler(req));
  });

  tearDown(() async {
    await server.close(force: true);
    // every byte the budget counted is given back
    expect(server.buffered, 0, reason: 'bytes still counted');
    expect(server.answers, 0, reason: 'answer bytes still counted');
  });

  test('GET over h2c', () async {
    handler = (HttpRequest req) async {
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        '{"path":"${req.uri.path}","v":"${req.protocolVersion}"}',
      );
      await req.response.close();
    };
    ClientTransportConnection c = await connect();
    Answer a = await send(c, 'GET', '/x?a=1');
    expect(a.status, 200);
    expect(a.text, '{"path":"/x","v":"2.0"}');
    expect(a.headers['content-type'], startsWith('application/json'));
    expect(a.headers['content-length'], '${a.body.length}');
    expect(a.headers['date'], isNotNull);
    await c.finish();
  });

  test('answer headers through the table: right on each answer of one '
      'connection, also after the defaults change', () async {
    server.serverHeader = 'dox';
    handler = (HttpRequest req) async {
      String t = req.uri.queryParameters['t']!;
      req.response.headers.contentType = t == 'j'
          ? ContentType.json
          : ContentType.text;
      req.response.cookies.add(Cookie('sid', t));
      req.response.write(t);
      await req.response.close();
    };
    ClientTransportConnection c = await connect();
    for (int i = 0; i < 6; i++) {
      if (i == 3) server.defaultResponseHeaders.set('x-new', 'yes');
      String t = i.isEven ? 'j' : 'p';
      Answer a = await send(c, 'GET', '/?t=$t');
      expect(a.text, t);
      expect(
        a.headers['content-type'],
        t == 'j' ? startsWith('application/json') : startsWith('text/plain'),
      );
      expect(a.headers['server'], 'dox');
      expect(a.headers['set-cookie'], startsWith('sid=$t'));
      expect(a.headers['x-new'], i >= 3 ? 'yes' : isNull);
    }
    await c.finish();
  });

  test('many cookie fields reach the app as one, joined with "; "', () async {
    handler = (HttpRequest req) async {
      req.response.write(
        '${req.headers[HttpHeaders.cookieHeader]}|${req.cookies.length}',
      );
      await req.response.close();
    };
    ClientTransportConnection c = await connect();
    ClientTransportStream stream = c.makeRequest(<Header>[
      Header.ascii(':method', 'GET'),
      Header.ascii(':scheme', 'http'),
      Header.ascii(':path', '/'),
      Header.ascii(':authority', 'example.test'),
      Header.ascii('cookie', 'a=1'),
      Header.ascii('x-other', 'y'),
      Header.ascii('cookie', 'b=2'),
    ], endStream: true);
    BytesBuilder out = BytesBuilder();
    await for (StreamMessage m in stream.incomingMessages) {
      if (m is DataStreamMessage) out.add(m.bytes);
    }
    expect(utf8.decode(out.takeBytes()), '[a=1; b=2]|2');
    await c.finish();
  });

  test('a streamed body over maxBodySize gets 413 from the server, after '
      'the handler started', () async {
    handler = (HttpRequest req) async {
      try {
        await req.drain<void>();
      } on HttpException {
        // the body failed: the server answers 413
      }
      req.response.write('too late');
      await req.response.close();
    };
    ClientTransportConnection c = await connect();
    Answer a = await send(
      c,
      'POST',
      '/',
      // gRPC streams to the handler at once, and has no length
      body: Uint8List(4 * 1024 * 1024 + 1),
      extra: <String, String>{'content-type': 'application/grpc'},
    );
    expect(a.status, 413);
    expect(a.text, isNot('too late'));
    expect((await send(c, 'GET', '/next')).status, 200);
    await c.finish();
  });

  test('host from :authority, many streams at once', () async {
    ClientTransportConnection c = await connect();
    List<Answer> all = await Future.wait(<Future<Answer>>[
      for (int i = 0; i < 100; i++)
        send(c, 'POST', '/e', body: utf8.encode('n$i')),
    ]);
    for (int i = 0; i < 100; i++) {
      expect(all[i].text, 'n$i');
      expect(all[i].headers['x-host'], 'example.test');
      expect(all[i].headers['x-method'], 'POST');
    }
    await c.finish();
  });

  test('a big body both ways (flow control)', () async {
    Uint8List big = Uint8List(3 * 1024 * 1024);
    for (int i = 0; i < big.length; i++) {
      big[i] = i * 7;
    }
    ClientTransportConnection c = await connect();
    Answer a = await send(c, 'PUT', '/big', body: big);
    expect(a.status, 200);
    expect(a.body.length, big.length);
    expect(a.body, big);
    await c.finish();
  });

  test('write: ASCII and non-ASCII text', () async {
    handler = (HttpRequest req) async {
      req.response.headers.contentType = ContentType.text; // utf-8
      req.response.write('hi ');
      req.response.write('မင်္ဂလာပါ 😀');
      req.response.write(' end');
      await req.response.close();
    };
    ClientTransportConnection c = await connect();
    Answer a = await send(c, 'GET', '/');
    expect(a.text, 'hi မင်္ဂလာပါ 😀 end');
    await c.finish();
  });

  test(
    'a body buffer the handler reuses: each answer keeps its bytes',
    () async {
      // dox writes JSON into one buffer for all answers: the bytes that did
      // not go out at close must not change with the next answer
      Uint8List shared = Uint8List(200000);
      int n = 0;
      handler = (HttpRequest req) async {
        int mine = ++n;
        shared.fillRange(0, shared.length, mine);
        req.response.add(shared);
        Future<void> closed = req.response.close();
        shared.fillRange(0, shared.length, 0xff); // the next answer
        await closed;
      };
      ClientTransportConnection c = await connect();
      List<Answer> all = await Future.wait(<Future<Answer>>[
        for (int i = 0; i < 5; i++) send(c, 'GET', '/$i'),
      ]);
      Set<int> seen = <int>{};
      for (Answer a in all) {
        expect(a.body.length, shared.length);
        int first = a.body[0];
        expect(a.body.every((int b) => b == first), isTrue);
        expect(first, isNot(0xff));
        seen.add(first);
      }
      expect(seen.length, 5);
      await c.finish();
    },
  );

  test('a streamed answer', () async {
    handler = (HttpRequest req) async {
      for (int i = 0; i < 5; i++) {
        req.response.write('part$i,');
        await req.response.flush();
      }
      await req.response.close();
    };
    ClientTransportConnection c = await connect();
    Answer a = await send(c, 'GET', '/s');
    expect(a.text, 'part0,part1,part2,part3,part4,');
    await c.finish();
  });

  test('parts made in a row go out before the answer ends', () async {
    // each part is one microtask hop (a gRPC stream): they wait for the end
    // of the event loop turn, then go out with no other write to push them
    String want = <String>[for (int i = 0; i < 50; i++) 'p$i,'].join();
    Completer<void> seen = Completer<void>();
    handler = (HttpRequest req) async {
      for (int i = 0; i < 50; i++) {
        req.response.write('p$i,');
        await req.response.flush();
      }
      await seen.future;
      req.response.write('end');
      await req.response.close();
    };
    ClientTransportConnection c = await connect();
    ClientTransportStream stream = c.makeRequest(<Header>[
      Header.ascii(':method', 'GET'),
      Header.ascii(':scheme', 'http'),
      Header.ascii(':path', '/s'),
      Header.ascii(':authority', 'example.test'),
    ], endStream: true);
    StringBuffer got = StringBuffer();
    await for (StreamMessage m in stream.incomingMessages) {
      if (m is! DataStreamMessage) continue;
      got.write(ascii.decode(m.bytes));
      if (!seen.isCompleted && got.toString() == want) seen.complete();
    }
    expect(got.toString(), '${want}end');
    await c.finish();
  }, timeout: const Timeout(Duration(seconds: 5)));

  test('gzip over h2', () async {
    server.autoCompress = true;
    handler = (HttpRequest req) async {
      req.response.headers.contentType = ContentType.text;
      req.response.write('hello ' * 200);
      await req.response.close();
    };
    ClientTransportConnection c = await connect();
    Answer a = await send(
      c,
      'GET',
      '/',
      extra: <String, String>{'accept-encoding': 'gzip'},
    );
    expect(a.headers['content-encoding'], 'gzip');
    expect(utf8.decode(gzip.decode(a.body)), 'hello ' * 200);
    await c.finish();
  });

  test('a file over h2', () async {
    Directory dir = await Directory.systemTemp.createTemp('h2');
    File f = File('${dir.path}/a.bin');
    Uint8List data = Uint8List(200000);
    for (int i = 0; i < data.length; i++) {
      data[i] = i;
    }
    await f.writeAsBytes(data);
    handler = (HttpRequest req) async {
      DoxFile file = DoxFile.open(<String>[f.path])!;
      await (req.response as DoxHttpResponse).addOpened(file);
    };
    ClientTransportConnection c = await connect();
    Answer a = await send(c, 'GET', '/f');
    expect(a.body, data);
    await c.finish();
    await dir.delete(recursive: true);
  });

  test('HTTP/1.1 still works on an http2 port', () async {
    HttpClient client = HttpClient();
    HttpClientRequest r = await client.get('127.0.0.1', server.port, '/');
    HttpClientResponse res = await r.close();
    expect(res.statusCode, 200);
    await res.drain<void>();
    client.close();
  });

  test('a bad request is a stream error, the connection goes on', () async {
    ClientTransportConnection c = await connect();
    ClientTransportStream bad = c.makeRequest(<Header>[
      Header.ascii(':method', 'GET'),
      Header.ascii(':path', '/'),
      // no :scheme
    ], endStream: true);
    Object? error;
    try {
      await bad.incomingMessages.drain<void>();
    } on Object catch (e) {
      error = e;
    }
    expect(error, isNotNull);
    Answer a = await send(c, 'GET', '/ok');
    expect(a.status, 200);
    await c.finish();
  });

  test('trailers after the body, and with no body', () async {
    handler = (HttpRequest req) async {
      DoxHttpResponse res = req.response as DoxHttpResponse;
      res.trailers.set('grpc-status', '0');
      if (req.uri.path == '/body') res.add(utf8.encode('hi'));
      await res.close();
    };
    ClientTransportConnection c = await connect();
    for (String path in <String>['/body', '/empty']) {
      ClientTransportStream stream = c.makeRequest(<Header>[
        Header.ascii(':method', 'GET'),
        Header.ascii(':scheme', 'http'),
        Header.ascii(':path', path),
        Header.ascii(':authority', 'example.test'),
      ], endStream: true);
      List<StreamMessage> got = await stream.incomingMessages.toList();
      StreamMessage last = got.last;
      expect(last, isA<HeadersStreamMessage>());
      expect(last.endStream, isTrue);
      Header h = (last as HeadersStreamMessage).headers.single;
      expect(ascii.decode(h.name), 'grpc-status');
      expect(ascii.decode(h.value), '0');
      String body = utf8.decode(<int>[
        for (StreamMessage m in got)
          if (m is DataStreamMessage) ...m.bytes,
      ]);
      expect(body, path == '/body' ? 'hi' : '');
    }
    await c.finish();
  });

  test('pings between requests are fine (grpc-go BDP pings)', () async {
    ClientTransportConnection c = await connect();
    for (int i = 0; i < 300; i++) {
      await c.ping();
      expect((await send(c, 'GET', '/')).status, 200);
    }
    await c.finish();
  });

  test('a ping flood gets GOAWAY ENHANCE_YOUR_CALM', () async {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    BytesBuilder out = BytesBuilder()
      ..add(ascii.encode('PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'))
      ..add(<int>[0, 0, 0, 4, 0, 0, 0, 0, 0]); // empty SETTINGS
    for (int i = 0; i < 150; i++) {
      out.add(<int>[0, 0, 8, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, i]);
    }
    s.add(out.takeBytes());
    BytesBuilder got = BytesBuilder();
    await s.timeout(const Duration(seconds: 5)).forEach(got.add);
    Uint8List b = got.takeBytes();
    // walk the frames to the GOAWAY: its error code is at byte 13
    int at = 0;
    int? code;
    while (at + 9 <= b.length) {
      int len = b[at] << 16 | b[at + 1] << 8 | b[at + 2];
      if (b[at + 3] == 7) code = b[at + 16];
      at += 9 + len;
    }
    expect(code, 0xb);
    s.destroy();
  });
}
