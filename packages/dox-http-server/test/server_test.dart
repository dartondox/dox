import 'dart:math';
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show AllocatorAlloc, Pointer, Uint8, Uint8Pointer;
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:dox_http_server/src/exchange.dart';
import 'package:ffi/ffi.dart' show malloc;
import 'package:test/test.dart';

late DoxHttpServer server;

/// A server with a bigger body limit: a body streams only over 1 MiB
/// (`bufferBody`), and the shared server allows 1 MiB.
Future<void> _bigLimit(int maxBodySize) async {
  await server.close(force: true);
  server = await DoxHttpServer.bind(
    0,
    address: InternetAddress.loopbackIPv4,
    maxBodySize: maxBodySize,
    idleTimeout: const Duration(seconds: 2),
    bodyTimeout: const Duration(seconds: 2),
  );
  server.listen((HttpRequest req) => handler(req));
}

/// the handler of the current test
late Future<void> Function(HttpRequest req) handler;

Future<void> _echo(HttpRequest req) async {
  BytesBuilder body = BytesBuilder();
  await for (List<int> part in req) {
    body.add(part);
  }
  req.response.headers.set('x-method', req.method);
  req.response.add(body.takeBytes());
  await req.response.close();
}

/// Sends [data] (String or bytes, maybe in [parts] with a pause) on a raw
/// socket and returns all it reads until the server closes.
Future<String> raw(Object data, {List<int>? split}) async {
  Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
  List<int> bytes = data is String ? latin1.encode(data) : data as List<int>;
  if (split == null) {
    s.add(bytes);
  } else {
    int at = 0;
    for (int cut in <int>[...split, bytes.length]) {
      s.add(bytes.sublist(at, cut));
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      at = cut;
    }
  }
  BytesBuilder out = BytesBuilder();
  await s.listen(out.add).asFuture<void>().timeout(const Duration(seconds: 10));
  s.destroy();
  return latin1.decode(out.takeBytes());
}

int count(String text, String part) => part.allMatches(text).length;

/// CPU ticks (utime + stime, 100 a second) of this process
int cpuTicks() {
  if (Platform.isMacOS) {
    // no /proc: ps gives the CPU time as [h:]m:ss.cc
    String t =
        (Process.runSync('ps', <String>['-o', 'time=', '-p', '$pid']).stdout
                as String)
            .trim();
    List<String> parts = t.split(':');
    double seconds = 0;
    for (String part in parts) {
      seconds = seconds * 60 + double.parse(part);
    }
    return (seconds * 100).round();
  }
  List<String> f = File('/proc/self/stat')
      .readAsStringSync()
      .split(') ')[1]
      .split(' ');
  return int.parse(f[11]) + int.parse(f[12]);
}

void main() {
  setUp(() async {
    handler = _echo;
    server = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      maxBodySize: 1024 * 1024,
      idleTimeout: const Duration(seconds: 2),
      bodyTimeout: const Duration(seconds: 2),
    );
    server.listen((HttpRequest req) => handler(req));
  });

  tearDown(() => server.close(force: true));

  test('GET with HttpClient', () async {
    handler = (HttpRequest req) async {
      req.response.headers.set('x-path', req.uri.path);
      req.response.write('hi ${req.uri.queryParameters['a']}');
      await req.response.close();
    };
    HttpClient client = HttpClient();
    HttpClientRequest r = await client.get('127.0.0.1', server.port, '/x?a=1');
    HttpClientResponse res = await r.close();
    expect(res.statusCode, 200);
    expect(await utf8.decodeStream(res), 'hi 1');
    expect(res.headers.value('x-path'), '/x');
    expect(res.headers.value('date'), isNotNull);
    expect(res.headers.value('x-frame-options'), 'SAMEORIGIN');
    expect(res.headers.contentLength, 4);
    client.close();
  });

  group('a head the same as the last one (head memo)', () {
    Future<void> show(HttpRequest req) async {
      req.response.write(
        '[${req.method} ${req.uri} ${req.headers.host} '
        '${req.headers.value('x-a')} ${req.persistentConnection}]',
      );
      await req.response.close();
    }

    test('the same head again gets its own answer', () async {
      handler = show;
      String head = 'GET /m?a=1 HTTP/1.1\r\nHost: a\r\nX-A: 1\r\n\r\n';
      String out = await raw(
        '$head$head${head.replaceFirst('Host: a', 'Host: b')}'
        'GET /m?a=1 HTTP/1.1\r\nHost: a\r\nX-A: 1\r\nX-B: 2\r\n\r\n'
        '$head'
        'GET /m?a=1 HTTP/1.1\r\nHost: a\r\nX-A: 1\r\nConnection: close\r\n\r\n',
      );
      expect(count(out, '[GET /m?a=1 a 1 true]'), 4, reason: out);
      expect(count(out, '[GET /m?a=1 b 1 true]'), 1, reason: out);
      expect(count(out, '[GET /m?a=1 a 1 false]'), 1, reason: out);
    });

    test('a head with a body is not taken for the one before', () async {
      handler = _echo;
      String get = 'GET / HTTP/1.1\r\nHost: a\r\n\r\n';
      String out = await raw(
        '$get'
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 3\r\n\r\nabc'
        '$get'
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(count(out, 'HTTP/1.1 200'), 4, reason: out);
      expect(count(out, 'x-method: POST'), 1, reason: out);
      expect(out, contains('abc'));
    });

    test('a head cut in parts still matches', () async {
      handler = show;
      String head = 'GET /p HTTP/1.1\r\nHost: a\r\n\r\n';
      String out = await raw(
        '$head$head'
        'GET /p HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
        split: <int>[head.length + 5, head.length + 20],
      );
      expect(count(out, '[GET /p a null true]'), 2, reason: out);
    });
  });

  test('a head in split reads', () async {
    String out = await raw(
      'POST /a HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\n'
      'Connection: close\r\n\r\nhello',
      split: <int>[3, 10, 20, 40, 60, 70],
    );
    expect(out, startsWith('HTTP/1.1 200 OK'));
    expect(out, endsWith('hello'));
  });

  test('pipelined requests answer in order', () async {
    String out = await raw(
      'GET /1 HTTP/1.1\r\nHost: x\r\n\r\n'
      'POST /2 HTTP/1.1\r\nHost: x\r\nContent-Length: 3\r\n\r\ntwo'
      'GET /3 HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n',
    );
    expect(count(out, 'HTTP/1.1 200'), 3);
    expect(out.indexOf('x-method: GET'), lessThan(out.indexOf('two')));
    expect(out, contains('connection: close'));
  });

  test('pipelined requests with an async handler', () async {
    int n = 0;
    handler = (HttpRequest req) async {
      await Future<void>.delayed(Duration(milliseconds: 5 - n++ % 5));
      req.response.write(req.uri.path);
      await req.response.close();
    };
    StringBuffer sb = StringBuffer();
    for (int i = 0; i < 20; i++) {
      sb.write('GET /$i HTTP/1.1\r\nHost: x\r\n\r\n');
    }
    sb.write('GET /end HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n');
    String out = await raw(sb.toString());
    expect(count(out, 'HTTP/1.1 200'), 21);
    int last = -1;
    for (int i = 0; i < 20; i++) {
      int at = out.indexOf('\r\n\r\n/$i');
      expect(at, greaterThan(last));
      last = at;
    }
  });

  test('chunked request body', () async {
    String out = await raw(
      'POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n'
      'Connection: close\r\n\r\n'
      '5\r\nhello\r\n6;ext=1\r\n world\r\n0\r\nTrailer: x\r\n\r\n',
      split: <int>[80, 95, 100],
    );
    expect(out, startsWith('HTTP/1.1 200'));
    expect(out, endsWith('hello world'));
  });

  test('each usual status has its name in the status line', () async {
    int status = 0;
    handler = (HttpRequest req) async {
      req.response.statusCode = status;
      await req.response.close();
    };
    for ((int, String) one in <(int, String)>[
      (402, 'Payment Required'),
      (410, 'Gone'),
      (412, 'Precondition Failed'),
      (418, "I'm a teapot"),
      (451, 'Unavailable For Legal Reasons'),
      (504, 'Gateway Timeout'),
    ]) {
      status = one.$1;
      expect(
        await raw('GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n'),
        startsWith('HTTP/1.1 ${one.$1} ${one.$2}\r\n'),
      );
    }
  });

  test('bad requests', () async {
    expect(await raw('GARBAGE\r\n\r\n'), startsWith('HTTP/1.1 400'));
    expect(
      await raw('GET / HTTP/1.1\r\nHost: a\r\nBad Header: x\r\n\r\n'),
      startsWith('HTTP/1.1 400'),
    );
    expect(
      await raw(
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 3\r\n'
        'Transfer-Encoding: chunked\r\n\r\n',
      ),
      startsWith('HTTP/1.1 400'),
    );
    expect(
      await raw(
        'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: gzip, chunked\r\n\r\n',
      ),
      startsWith('HTTP/1.1 400'),
    );
    expect(
      await raw(
        'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n',
      ),
      startsWith('HTTP/1.1 400'),
    );
    expect(await raw('GET / HTTP/2.0\r\n\r\n'), startsWith('HTTP/1.1 505'));
  });

  test('limits: head size, header count, body size', () async {
    expect(
      await raw('GET / HTTP/1.1\r\nHost: a\r\nX: ${'a' * 20000}\r\n\r\n'),
      startsWith('HTTP/1.1 431'),
    );
    StringBuffer many = StringBuffer('GET / HTTP/1.1\r\nHost: a\r\n');
    for (int i = 0; i < 101; i++) {
      many.write('x$i: y\r\n');
    }
    many.write('\r\n');
    expect(await raw(many.toString()), startsWith('HTTP/1.1 431'));
    expect(
      await raw(
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 2000000\r\n\r\nabc',
      ),
      startsWith('HTTP/1.1 413'),
    );
  });

  test('chunked body over the limit fails the stream', () async {
    Object? error;
    handler = (HttpRequest req) async {
      try {
        await req.drain<void>();
      } catch (e) {
        error = e;
      }
      req.response.statusCode = 413;
      await req.response.close();
    };
    // streams over 1 MiB, fails over 2 MiB
    await _bigLimit(2 << 20);
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.write('POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n');
    Uint8List part = Uint8List(100000);
    Future<void> done = s.drain<void>();
    for (int i = 0; i < 30; i++) {
      s.write('${part.length.toRadixString(16)}\r\n');
      s.add(part);
      s.write('\r\n');
    }
    await done.timeout(const Duration(seconds: 5));
    s.destroy();
    expect(error, isA<HttpException>());
  });

  test('keep-alive: two requests on one connection', () async {
    HttpClient client = HttpClient();
    Set<int> ports = <int>{};
    handler = (HttpRequest req) async {
      ports.add(req.connectionInfo!.remotePort);
      req.response.write('ok');
      await req.response.close();
    };
    for (int i = 0; i < 3; i++) {
      HttpClientResponse res = await (await client.get(
        '127.0.0.1',
        server.port,
        '/',
      )).close();
      expect(await utf8.decodeStream(res), 'ok');
    }
    expect(ports.length, 1);
    client.close();
  });

  test('HTTP/1.0 closes unless keep-alive', () async {
    String out = await raw('GET / HTTP/1.0\r\n\r\n');
    expect(out, startsWith('HTTP/1.1 200'));
    expect(out, contains('connection: close'));
  });

  test('request headers: lookups on the raw head', () async {
    late HttpHeaders seen;
    late Map<String, List<String>> all;
    handler = (HttpRequest req) async {
      seen = req.headers;
      all = <String, List<String>>{};
      req.headers.forEach((String n, List<String> v) => all[n] = v);
      req.response.write(req.method);
      await req.response.close();
    };
    String out = await raw(
      'GET / HTTP/1.1\r\nHost: a.test:81\r\nX-Two: 1\r\n'
      'x-two: 2\r\nAccept:  text/html \r\nConnection: Close\r\n\r\n',
    );
    expect(out, startsWith('HTTP/1.1 200'));
    expect(out, endsWith('GET'));
    expect(seen.value('HOST'), 'a.test:81');
    expect(seen.host, 'a.test');
    expect(seen.port, 81);
    expect(seen.value('accept'), 'text/html');
    expect(seen['x-two'], <String>['1', '2']);
    // a header on two lines: the first value, no throw
    expect(seen.value('x-two'), seen['x-two']!.first);
    expect(seen.value('missing'), isNull);
    expect(seen.persistentConnection, isFalse);
    expect(all['x-two'], <String>['1', '2']);
    expect(all.keys, containsAll(<String>['host', 'accept', 'connection']));
  });

  test('streamed answer: chunked and with a length', () async {
    Uint8List big = Uint8List(3 * 1024 * 1024);
    for (int i = 0; i < big.length; i++) {
      big[i] = i % 251;
    }
    handler = (HttpRequest req) async {
      if (req.uri.path == '/len') req.response.contentLength = big.length;
      await req.response.addStream(
        Stream<List<int>>.fromIterable(<List<int>>[
          for (int i = 0; i < big.length; i += 100000)
            big.sublist(i, i + 100000 > big.length ? big.length : i + 100000),
        ]),
      );
      await req.response.close();
    };
    HttpClient client = HttpClient();
    for (String path in <String>['/chunked', '/len']) {
      HttpClientResponse res = await (await client.get(
        '127.0.0.1',
        server.port,
        path,
      )).close();
      BytesBuilder got = BytesBuilder();
      await res.forEach(got.add);
      expect(got.takeBytes(), big);
      expect(
        res.headers.chunkedTransferEncoding,
        path == '/chunked' ? isTrue : isFalse,
      );
    }
    client.close();
  });

  test('flush sends the head early', () async {
    Completer<void> go = Completer<void>();
    handler = (HttpRequest req) async {
      req.response.write('a');
      await req.response.flush();
      await go.future;
      req.response.write('b');
      await req.response.close();
    };
    HttpClient client = HttpClient();
    HttpClientResponse res = await (await client.get(
      '127.0.0.1',
      server.port,
      '/',
    )).close();
    expect(res.statusCode, 200);
    go.complete();
    expect(await utf8.decodeStream(res), 'ab');
    client.close();
  });

  test('chunks made in a row go out before the answer ends', () async {
    // each chunk is one microtask hop: they wait for the end of the event
    // loop turn, then go out with no other write to push them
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
    HttpClient client = HttpClient();
    HttpClientResponse res = await (await client.get(
      '127.0.0.1',
      server.port,
      '/',
    )).close();
    StringBuffer got = StringBuffer();
    await for (List<int> part in res) {
      got.write(ascii.decode(part));
      if (!seen.isCompleted && got.toString() == want) seen.complete();
    }
    expect(got.toString(), '${want}end');
    client.close();
  }, timeout: const Timeout(Duration(seconds: 5)));

  test('a big answer made in one turn goes out from 64 KiB on', () async {
    // parts in microtask hops only: past the threshold a send must run
    // before the turn ends, so the unsent bytes drop at some hop
    bool dropped = false;
    handler = (HttpRequest req) async {
      Exchange conn = (req as DoxHttpRequest).connection;
      Uint8List part = Uint8List(1024);
      int last = 0;
      for (int i = 0; i < 256; i++) {
        req.response.add(part);
        await req.response.flush();
        if (conn.unsent < last) dropped = true;
        last = conn.unsent;
      }
      await req.response.close();
    };
    HttpClient client = HttpClient();
    HttpClientResponse res = await (await client.get(
      '127.0.0.1',
      server.port,
      '/',
    )).close();
    int got = 0;
    await for (List<int> part in res) {
      got += part.length;
    }
    expect(got, 256 * 1024);
    expect(dropped, isTrue);
    client.close();
  }, timeout: const Timeout(Duration(seconds: 5)));

  test('flush with no body sends the head at once (SSE)', () async {
    Completer<void> go = Completer<void>();
    handler = (HttpRequest req) async {
      req.response.headers.contentType = ContentType('text', 'event-stream');
      await req.response.flush();
      await go.future;
      req.response.write('data: 1\n\n');
      await req.response.close();
    };
    HttpClient client = HttpClient();
    // the head comes before any body part is written
    HttpClientResponse res = await (await client.get(
      '127.0.0.1',
      server.port,
      '/',
    )).close().timeout(const Duration(seconds: 2));
    expect(res.headers.contentType?.mimeType, 'text/event-stream');
    go.complete();
    expect(await utf8.decodeStream(res), 'data: 1\n\n');
    client.close();
  }, timeout: const Timeout(Duration(seconds: 5)));

  test('an answer that starts before the body is read still gets the '
      'whole body', () async {
    // the answer goes out first (an echo, a progress stream): the server
    // must go on reading the body, then close
    await _bigLimit(4 << 20);
    handler = (HttpRequest req) async {
      req.response.write('start ');
      await req.response.flush();
      int n = 0;
      await for (Uint8List b in req) {
        n += b.length;
      }
      req.response.write('[$n]');
      await req.response.close();
    };
    const int size = 2 << 20;
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    Future<List<int>> got = s.fold<List<int>>(
      <int>[],
      (List<int> x, List<int> y) => x..addAll(y),
    );
    s.write('POST / HTTP/1.1\r\nHost: a\r\nContent-Length: $size\r\n\r\n');
    await s.flush();
    // the head is out before any body byte
    await Future<void>.delayed(const Duration(milliseconds: 200));
    s.add(Uint8List(size));
    await s.flush();
    String out = latin1.decode(await got.timeout(const Duration(seconds: 5)));
    s.destroy();
    expect(out, startsWith('HTTP/1.1 200 '));
    expect(out, contains('connection: close'));
    expect(out, contains('[$size]'));
  });

  test('a body up to 1 MiB comes whole, as one part of its size', () async {
    handler = (HttpRequest req) async {
      List<int> sizes = <int>[];
      await for (List<int> part in req) {
        sizes.add(part.length);
      }
      req.response.write('${(req as DoxHttpRequest).isStreamed} $sizes');
      await req.response.close();
    };
    HttpClient client = HttpClient();
    // 100 KB grows the first 64 KiB list once; 1000000 grows it 4 times
    for (int size in <int>[100000, 1000000]) {
      for (bool chunked in <bool>[false, true]) {
        HttpClientRequest r = await client.post('127.0.0.1', server.port, '/');
        if (chunked) {
          r.headers.chunkedTransferEncoding = true;
          for (int i = 0; i < size; i += 30000) {
            r.add(Uint8List(min(30000, size - i)));
          }
        } else {
          r.contentLength = size;
          r.add(Uint8List(size));
        }
        HttpClientResponse res = await r.close();
        expect(
          await utf8.decodeStream(res),
          'false [$size]',
          reason: 'size $size chunked $chunked',
        );
      }
    }
    client.close();
  });

  test('big request body streams to the handler', () async {
    int got = 0;
    handler = (HttpRequest req) async {
      expect((req as DoxHttpRequest).isStreamed, isTrue);
      await for (List<int> part in req) {
        got += part.length;
        await Future<void>.delayed(Duration.zero);
      }
      req.response.write('$got');
      await req.response.close();
    };
    await _bigLimit(4 << 20);
    HttpClient client = HttpClient();
    HttpClientRequest r = await client.post('127.0.0.1', server.port, '/');
    r.contentLength = 2000000;
    r.add(Uint8List(2000000));
    HttpClientResponse res = await r.close();
    expect(await utf8.decodeStream(res), '2000000');
    client.close();
  });

  test('async handler answers after an await', () async {
    handler = (HttpRequest req) async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      req.response.write('late');
      await req.response.close();
    };
    Stopwatch sw = Stopwatch()..start();
    String out = await raw(
      'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
    );
    expect(out, endsWith('late'));
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });

  test('HEAD, 204 and 100-continue', () async {
    handler = (HttpRequest req) async {
      if (req.uri.path == '/204') req.response.statusCode = 204;
      if (req.method == 'POST') {
        int n = 0;
        await for (List<int> p in req) {
          n += p.length;
        }
        req.response.write('got $n');
      } else if (req.uri.path != '/204') {
        req.response.write('body');
      }
      await req.response.close();
    };
    String head = await raw(
      'HEAD / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
    );
    expect(head, contains('content-length: 4'));
    expect(head, endsWith('\r\n\r\n'));
    String no = await raw(
      'GET /204 HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
    );
    expect(no, startsWith('HTTP/1.1 204'));
    expect(no, isNot(contains('content-length')));

    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    StringBuffer sb = StringBuffer();
    Completer<void> cont = Completer<void>();
    Future<void> done = s.listen((List<int> b) {
      sb.write(latin1.decode(b));
      if (sb.toString().contains('100 Continue') && !cont.isCompleted) {
        cont.complete();
      }
    }).asFuture<void>();
    s.write(
      'POST / HTTP/1.1\r\nHost: a\r\nExpect: 100-continue\r\nContent-Length: 3\r\n'
      'Connection: close\r\n\r\n',
    );
    await cont.future.timeout(const Duration(seconds: 5));
    s.write('abc');
    await done.timeout(const Duration(seconds: 5));
    expect(sb.toString(), endsWith('got 3'));
  });

  test('gzip: every level gives the body back', () {
    Uint8List body = Uint8List.fromList(
      List<int>.generate(100000, (int i) => 'abcdefgh'.codeUnitAt(i % 7)),
    );
    for (int level = 1; level <= 12; level++) {
      Uint8List zipped = Uint8List.fromList(Gzip.compress(body, level));
      expect(gzip.decode(zipped), body, reason: '${Gzip.library} $level');
      expect(zipped.length, lessThan(body.length ~/ 10));
    }
    // the buffer is reused: a small body after a big one
    expect(gzip.decode(Gzip.compress(Uint8List(5), 1)), Uint8List(5));
  });

  test('a gzip with no memory for its buffer leaves the old buffer', () {
    Uint8List small = Uint8List(1000)..fillRange(0, 1000, 65);
    Gzip.compress(small, 1);
    // a length that malloc refuses. Nothing reads the bytes.
    Pointer<Uint8> one = malloc<Uint8>(16);
    expect(
      () => Gzip.compress(one.asTypedList(1 << 50), 1),
      throwsArgumentError,
    );
    malloc.free(one);
    // these take the memory of the old buffer when it is free
    const int size = 64 * 1024;
    List<Pointer<Uint8>> others = <Pointer<Uint8>>[
      for (int i = 0; i < 64; i++) malloc<Uint8>(size),
    ];
    for (Pointer<Uint8> p in others) {
      p.asTypedList(size).fillRange(0, size, 0xab);
    }
    expect(gzip.decode(Gzip.compress(small, 1)), small);
    for (Pointer<Uint8> p in others) {
      expect(p.asTypedList(size).every((int b) => b == 0xab), isTrue);
      malloc.free(p);
    }
  }, skip: Gzip.library == 'dart:io' ? 'no native gzip' : false);

  test('autoCompress gzips a text body', () async {
    server.autoCompress = true;
    handler = (HttpRequest req) async {
      req.response.write('x' * 5000);
      await req.response.close();
    };
    HttpClient client = HttpClient();
    HttpClientResponse res = await (await client.get(
      '127.0.0.1',
      server.port,
      '/',
    )).close();
    expect(res.headers.value('content-encoding'), 'gzip');
    expect(await utf8.decodeStream(res), 'x' * 5000);
    client.close();
  });

  // the answers share one map of header lines with the vary line
  test(
    'autoCompress: vary and the headers of one answer stay its own',
    () async {
      server.autoCompress = true;
      handler = (HttpRequest req) async {
        HttpHeaders headers = req.response.headers;
        headers.contentType = ContentType.json;
        switch (req.uri.path) {
          case '/own':
            headers.set('x-own', 'yes');
          case '/vary':
            headers.add('vary', 'Origin');
          case '/star':
            headers.set('vary', '*');
        }
        req.response.write('x' * 5000);
        await req.response.close();
      };
      HttpClient client = HttpClient()..autoUncompress = false;
      Future<HttpHeaders> get(String path, {bool gzip = true}) async {
        HttpClientRequest req = await client.get(
          '127.0.0.1',
          server.port,
          path,
        );
        req.headers.set('accept-encoding', gzip ? 'gzip' : 'identity');
        HttpClientResponse res = await req.close();
        await res.drain<void>();
        return res.headers;
      }

      // two rounds: the second one has the shared maps already
      for (int round = 0; round < 2; round++) {
        for (bool zip in <bool>[true, false, true]) {
          HttpHeaders plain = await get('/', gzip: zip);
          expect(plain['vary'], <String>['Accept-Encoding']);
          expect(plain['content-encoding'], zip ? <String>['gzip'] : isNull);
          expect(plain['x-own'], isNull);
          expect(plain['date'], hasLength(1));

          HttpHeaders own = await get('/own', gzip: zip);
          expect(own['x-own'], <String>['yes']);
          expect(own['vary'], <String>['Accept-Encoding']);
          expect(own['content-encoding'], zip ? <String>['gzip'] : isNull);

          HttpHeaders vary = await get('/vary', gzip: zip);
          expect(vary['vary']!.join(', '), 'Origin, Accept-Encoding');
          expect((await get('/star', gzip: zip))['vary'], <String>['*']);
        }
      }
      // a change of the defaults is seen by the next answer
      server.defaultResponseHeaders.set('x-new', '1');
      addTearDown(() => server.defaultResponseHeaders.removeAll('x-new'));
      HttpHeaders changed = await get('/');
      expect(changed['x-new'], <String>['1']);
      expect(changed['vary'], <String>['Accept-Encoding']);
      expect(changed['content-encoding'], <String>['gzip']);
      client.close();
    },
  );

  test(
    'autoCompress: a list of one answer is not the list of others',
    () async {
      server.autoCompress = true;
      server.defaultResponseHeaders.set('x-def', 'a');
      addTearDown(() => server.defaultResponseHeaders.removeAll('x-def'));
      handler = (HttpRequest req) async {
        HttpHeaders headers = req.response.headers;
        headers.contentType = ContentType.json;
        if (req.uri.path == '/before') headers['x-def']!.add('mine');
        req.response.write('x' * 5000);
        await req.response.close();
        if (req.uri.path == '/after') {
          headers['vary']!.add('LEAK');
          headers.forEach((String name, List<String> values) {
            if (name == 'x-def') values.add('LEAK');
          });
        }
      };
      HttpClient client = HttpClient()..autoUncompress = false;
      Future<HttpHeaders> get(String path, bool gzip) async {
        HttpClientRequest req = await client.get(
          '127.0.0.1',
          server.port,
          path,
        );
        req.headers.set('accept-encoding', gzip ? 'gzip' : 'identity');
        HttpClientResponse res = await req.close();
        await res.drain<void>();
        return res.headers;
      }

      for (bool zip in <bool>[true, false]) {
        expect((await get('/before', zip))['x-def']!.join(', '), 'a, mine');
        await get('/after', zip);
        for (bool next in <bool>[false, true, false, true]) {
          HttpHeaders headers = await get('/', next);
          expect(headers['vary'], <String>['Accept-Encoding']);
          expect(headers['x-def'], <String>['a']);
        }
      }
      client.close();
    },
  );

  test('a default connection header goes out, and close one time', () async {
    server.defaultResponseHeaders.set('connection', 'X-Hop, close');
    addTearDown(() => server.defaultResponseHeaders.removeAll('connection'));
    handler = (HttpRequest req) async {
      req.response.headers.contentType = ContentType.json;
      req.response.write('x' * 5000);
      await req.response.close();
    };
    for (bool compress in <bool>[false, true]) {
      server.autoCompress = compress;
      HttpClient client = HttpClient();
      HttpClientRequest req = await client.get('127.0.0.1', server.port, '/');
      HttpClientResponse res = await req.close();
      await res.drain<void>();
      // the server closes, and writes the line for it
      expect(res.headers['connection'], <String>['X-Hop', 'close']);
      client.close();
    }
  });

  test('headers change in forEach, and value() reads a default', () async {
    server.defaultResponseHeaders.set('x-def', 'a');
    addTearDown(() => server.defaultResponseHeaders.removeAll('x-def'));
    handler = (HttpRequest req) async {
      HttpHeaders headers = req.response.headers;
      String? before = headers.value('X-Def');
      headers.forEach((String name, List<String> values) {
        if (name == 'x-def') headers.removeAll(name);
        headers.set('x-seen', '$before');
      });
      await req.response.close();
    };
    HttpClient client = HttpClient();
    for (int i = 0; i < 2; i++) {
      HttpClientRequest req = await client.get('127.0.0.1', server.port, '/');
      HttpClientResponse res = await req.close();
      await res.drain<void>();
      expect(res.headers['x-def'], isNull);
      expect(res.headers['x-seen'], <String>['a']);
    }
    client.close();
  });

  test('a detached socket sends the default connection as it is set', () async {
    server.defaultResponseHeaders
      ..set('connection', 'X-Hop, close')
      ..set('x-def', 'a');
    addTearDown(
      () => server.defaultResponseHeaders
        ..removeAll('connection')
        ..removeAll('x-def'),
    );
    handler = (HttpRequest req) async {
      if (req.uri.path == '/read') req.response.headers['x-def'];
      Socket socket = await req.response.detachSocket();
      await socket.close();
    };
    for (String path in <String>['/', '/read']) {
      Socket socket = await Socket.connect('127.0.0.1', server.port);
      socket.write('GET $path HTTP/1.1\r\nhost: a\r\n\r\n');
      String head = await utf8.decoder.bind(socket).join();
      expect(head.toLowerCase(), contains('connection: x-hop, close\r\n'));
      socket.destroy();
    }
  });

  // the gzip runs on a helper isolate: the answers still come in order
  test('autoCompress: pipelined gzip answers keep their order', () async {
    server.autoCompress = true;
    handler = (HttpRequest req) async {
      req.response.write(req.uri.path * 400);
      await req.response.close();
    };
    Socket socket = await Socket.connect('127.0.0.1', server.port);
    StringBuffer sb = StringBuffer();
    for (int i = 0; i < 10; i++) {
      sb.write('GET /$i HTTP/1.1\r\nHost: x\r\nAccept-Encoding: gzip\r\n');
      sb.write(i == 9 ? 'Connection: close\r\n\r\n' : '\r\n');
    }
    socket.add(utf8.encode(sb.toString()));
    BytesBuilder all = BytesBuilder();
    await socket.forEach(all.add);
    socket.destroy();
    Uint8List out = all.takeBytes();
    int at = 0;
    for (int i = 0; i < 10; i++) {
      int headEnd = _indexOf(out, const <int>[13, 10, 13, 10], at) + 4;
      String head = latin1.decode(out.sublist(at, headEnd)).toLowerCase();
      expect(head, contains('content-encoding: gzip'));
      int length = int.parse(
        RegExp(r'content-length: (\d+)').firstMatch(head)!.group(1)!,
      );
      List<int> body = gzip.decode(out.sublist(headEnd, headEnd + length));
      expect(utf8.decode(body), '/$i' * 400);
      at = headEnd + length;
    }
    expect(at, out.length);
  });

  test('cookies, status and errors after close', () async {
    Object? error;
    handler = (HttpRequest req) async {
      expect(req.cookies.single.name, 'a');
      req.response.statusCode = 201;
      req.response.cookies.add(Cookie('s', 'v'));
      await req.response.close();
      try {
        req.response.write('more');
      } catch (e) {
        error = e;
      }
    };
    String out = await raw(
      'GET / HTTP/1.1\r\nHost: a\r\nCookie: a=1\r\nConnection: close\r\n\r\n',
    );
    expect(out, startsWith('HTTP/1.1 201 Created'));
    expect(out, contains('set-cookie: s=v'));
    expect(error, isA<StateError>());
  });

  test('idle: no CPU while waiting, wakes on a request', () async {
    // an idle keep-alive connection is open too
    Socket idle = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    int before = cpuTicks();
    await Future<void>.delayed(const Duration(seconds: 2));
    int used = cpuTicks() - before;
    // 100 ticks a second: a busy poll would use about 200
    expect(used, lessThan(10), reason: 'CPU ticks in 2 s idle: $used');
    Stopwatch sw = Stopwatch()..start();
    String out = await raw(
      'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
    );
    expect(out, startsWith('HTTP/1.1 200'));
    expect(sw.elapsedMilliseconds, lessThan(200));
    idle.destroy();
  }, skip: Platform.isWindows ? 'no CPU time API on Windows' : false);

  test('two servers in one isolate share the waker', () async {
    handler = (HttpRequest req) async {
      req.response.write('one');
      await req.response.close();
    };
    // added while the waker of the first server already runs
    DoxHttpServer second = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
    );
    second.listen((HttpRequest req) {
      req.response.write('two');
      req.response.close();
    });
    HttpClient client = HttpClient();
    Future<String> get(int port) async {
      // idle first, so only the waker can start the tick
      await Future<void>.delayed(const Duration(milliseconds: 300));
      HttpClientRequest r = await client.get('127.0.0.1', port, '/');
      HttpClientResponse res = await r.close().timeout(
        const Duration(seconds: 3),
      );
      return utf8.decodeStream(res);
    }

    expect(await get(server.port), 'one');
    expect(await get(second.port), 'two');
    await second.close(force: true);
    expect(await get(server.port), 'one');
    client.close(force: true);
  });

  test('idle timeout closes a quiet connection', () async {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    Stopwatch sw = Stopwatch()..start();
    await s.drain<void>().timeout(const Duration(seconds: 6));
    expect(sw.elapsedMilliseconds, greaterThan(1500));
    s.destroy();
  });

  test('a slow head (slowloris) is cut', () async {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    Future<void> done = s.drain<void>();
    Timer t = Timer.periodic(const Duration(milliseconds: 300), (_) {
      s.write('X-A: b\r\n');
    });
    s.write('GET / HTTP/1.1\r\nHost: a\r\n');
    await done.timeout(const Duration(seconds: 6));
    t.cancel();
    s.destroy();
  });

  test('body timeout gets 408', () async {
    String out = await raw(
      'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 10\r\n\r\nabc',
    );
    expect(out, startsWith('HTTP/1.1 408'));
  });

  test('graceful close waits for the open answer', () async {
    Completer<void> started = Completer<void>();
    handler = (HttpRequest req) async {
      started.complete();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      req.response.write('done');
      await req.response.close();
    };
    Future<String> out = raw('GET / HTTP/1.1\r\nHost: a\r\n\r\n');
    await started.future;
    await server.close();
    expect(await out, endsWith('done'));
    await expectLater(
      Socket.connect(InternetAddress.loopbackIPv4, server.port),
      throwsA(isA<SocketException>()),
    );
  });

  test('graceful close answers clients that wait for an accept', () async {
    handler = (HttpRequest req) async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      req.response.write('done ${req.uri.path}');
      await req.response.close();
    };
    // Blocking sockets: the server gets no turn between these and close()
    List<RawSynchronousSocket> clients = <RawSynchronousSocket>[
      for (int i = 0; i < 20; i++)
        RawSynchronousSocket.connectSync(
          InternetAddress.loopbackIPv4,
          server.port,
        )..writeFromSync(latin1.encode('GET /$i HTTP/1.1\r\nHost: a\r\n\r\n')),
    ];
    await server.close();
    for (int i = 0; i < clients.length; i++) {
      String out = latin1.decode(clients[i].readSync(4096)!);
      expect(out, endsWith('done /$i'));
      clients[i].closeSync();
    }
  });

  test('the last accept of a graceful close has a time limit', () async {
    // 100 clients of 10 ms each: more work than the last accept may do. No
    // timer runs before it ends, so a forced close could not come through.
    int handled = 0;
    handler = (HttpRequest req) async {
      handled++;
      Stopwatch busy = Stopwatch()..start();
      while (busy.elapsedMilliseconds < 10) {}
      await req.response.close();
    };
    List<RawSynchronousSocket> clients = <RawSynchronousSocket>[
      for (int i = 0; i < 100; i++)
        RawSynchronousSocket.connectSync(
          InternetAddress.loopbackIPv4,
          server.port,
        )..writeFromSync(latin1.encode('GET / HTTP/1.1\r\nHost: a\r\n\r\n')),
    ];
    Future<void> closed = server.close();
    await Future<void>.delayed(const Duration(milliseconds: 1));
    expect(handled, inInclusiveRange(1, 50));
    await server.close(force: true);
    await closed.timeout(const Duration(seconds: 1));
    for (RawSynchronousSocket client in clients) {
      client.closeSync();
    }
  });

  test('a WebSocket upgrade during a graceful close gets 1001', () async {
    Completer<void> started = Completer<void>();
    handler = (HttpRequest req) async {
      started.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      (await DoxWebSocket.upgrade(req as DoxHttpRequest)).listen((_) {});
    };
    Future<WebSocket> connecting = WebSocket.connect(
      'ws://127.0.0.1:${server.port}/',
    );
    await started.future;
    Future<void> closed = server.close();
    WebSocket client = await connecting;
    await client.drain<void>().timeout(const Duration(seconds: 2));
    expect(client.closeCode, WebSocketStatus.goingAway);
    await closed.timeout(const Duration(seconds: 2));
  });

  test('graceful close answers a client that sends a bit later', () async {
    handler = (HttpRequest req) async {
      req.response.write('done');
      await req.response.close();
    };
    Socket client = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    Future<List<List<int>>> out = client.toList();
    Future<void> closed = server.close();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    client.write('GET / HTTP/1.1\r\nHost: a\r\n\r\n');
    String text = latin1.decode(
      (await out).expand((List<int> p) => p).toList(),
    );
    expect(text, contains('connection: close'));
    expect(text, endsWith('done'));
    client.destroy();
    await closed.timeout(const Duration(seconds: 1));
  });

  test('graceful close does not wait for a client that sent nothing', () async {
    RawSynchronousSocket silent = RawSynchronousSocket.connectSync(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    Stopwatch watch = Stopwatch()..start();
    await server.close();
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 500)));
    expect(silent.readSync(10) ?? <int>[], isEmpty);
    silent.closeSync();
  });

  test('force close ends open answers', () async {
    Completer<void> started = Completer<void>();
    late HttpResponse res;
    handler = (HttpRequest req) async {
      res = req.response;
      started.complete();
    };
    Future<String> out = raw('GET / HTTP/1.1\r\nHost: a\r\n\r\n');
    await started.future;
    await server.close(force: true);
    expect(await out, '');
    await res.done.timeout(const Duration(seconds: 1));
  });

  test('many connections at once', () async {
    handler = (HttpRequest req) async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      req.response.write(req.uri.path);
      await req.response.close();
    };
    // macOS caps the listen queue at 128 (kern.ipc.somaxconn) and resets
    // the rest on loopback
    int n = Platform.isMacOS ? 100 : 300;
    List<Future<String>> all = <Future<String>>[
      for (int i = 0; i < n; i++)
        raw('GET /$i HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n'),
    ];
    List<String> out = await Future.wait(all);
    for (int i = 0; i < n; i++) {
      expect(out[i], endsWith('/$i'));
    }
  });

  test('pipelined clients that are always ready are served in turn: none '
      'starves', () async {
    handler = (HttpRequest req) {
      req.response.write('x');
      return req.response.close();
    };
    // 320 connections with 16 requests each: more ready sockets than one
    // poll gives (256), and more requests than one tick serves (256, so
    // about 16 connections). Before, the poller order decided who got a
    // turn: with 320 ready the batches started at the same few places,
    // and the least served connection had 16 answers (median 5248). On
    // Windows the slots past 256 never came at all. 640 sockets: under
    // the usual limit of 1024 files.
    const int n = 320;
    List<PipelinedClient> all = <PipelinedClient>[
      for (int i = 0; i < n; i++)
        PipelinedClient(
          await RawSocket.connect(InternetAddress.loopbackIPv4, server.port),
        ),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    List<int> got = <int>[for (PipelinedClient c in all) c.stop()];
    got.sort();
    int median = got[n ~/ 2];
    // fair turns: the least served one is near the others, whatever the
    // speed of the machine
    expect(median, greaterThan(0));
    expect(
      got.first * 4,
      greaterThanOrEqualTo(median),
      reason: 'least served ${got.first}, median $median',
    );
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('maxConnections holds new clients back', () async {
    await server.close(force: true);
    server = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      maxConnections: 1,
    );
    server.listen((HttpRequest req) => handler(req));
    Socket first = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    Future<String> second = raw(
      'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(server.connectionsInfo().total, 1);
    first.destroy();
    expect(await second, startsWith('HTTP/1.1 200'));
  });
}

int _indexOf(Uint8List b, List<int> what, int from) {
  for (int i = from; i + what.length <= b.length; i++) {
    int k = 0;
    while (k < what.length && b[i + k] == what[k]) {
      k++;
    }
    if (k == what.length) return i;
  }
  return -1;
}

/// A client that keeps 16 GET requests in flight on one connection: the
/// next 16 go out when the answers of the last 16 came.
class PipelinedClient {
  PipelinedClient(this.socket) {
    socket.listen(_onEvent);
    _send();
  }

  final RawSocket socket;
  static final Uint8List _batch = Uint8List.fromList(
    List<String>.filled(
      16,
      'GET /p HTTP/1.1\r\nhost: x\r\n\r\n',
    ).join().codeUnits,
  );

  /// answers that came
  int answers = 0;
  int _wait = 0;
  String _carry = '';
  bool _stopped = false;

  void _send() {
    _wait = 16;
    socket.write(_batch);
  }

  void _onEvent(RawSocketEvent e) {
    if (e != RawSocketEvent.read) return;
    Uint8List? part = socket.read();
    if (part == null) return;
    String text = _carry + latin1.decode(part);
    int found = 'HTTP/1.1 '.allMatches(text).length;
    _carry = text.length > 8 ? text.substring(text.length - 8) : text;
    answers += found;
    _wait -= found;
    if (_wait <= 0 && !_stopped) _send();
  }

  /// stops sending, closes, and gives the answers that came
  int stop() {
    _stopped = true;
    socket.close();
    return answers;
  }
}
