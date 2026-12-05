// What can hurt a deployed app over HTTP/1.1: request smuggling shapes,
// header and response splitting, data of one request in another, clients
// that leave at each step, and file descriptor leaks.
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

late DoxHttpServer server;

/// the handler of the current test
late Future<void> Function(HttpRequest req) handler;

/// requests the handler saw
int seen = 0;

Future<void> _echo(HttpRequest req) async {
  seen++;
  BytesBuilder body = BytesBuilder();
  await for (List<int> part in req) {
    body.add(part);
  }
  req.response.write('${req.method} ${req.uri} ');
  req.response.add(body.takeBytes());
  await req.response.close();
}

/// Sends [data] on a raw socket, returns all it reads until the server
/// closes (or [wait] passes).
Future<String> raw(
  Object data, {
  Duration wait = const Duration(seconds: 5),
}) async {
  Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
  s.add(data is String ? latin1.encode(data) : data as List<int>);
  BytesBuilder out = BytesBuilder();
  Completer<void> done = Completer<void>();
  s.listen(
    out.add,
    onError: (Object _) {},
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
  );
  await done.future.timeout(wait, onTimeout: () {});
  s.destroy();
  return latin1.decode(out.takeBytes());
}

String status(String answer) =>
    answer.length < 12 ? '' : answer.substring(9, 12);

/// open file descriptors of this process
int openFds() => Directory('/dev/fd').listSync().length;

void main() {
  setUp(() async {
    seen = 0;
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

  group('request smuggling shapes get 400 and run nothing', () {
    const String h = 'Host: a\r\nConnection: close\r\n';
    Map<String, String> bad = <String, String>{
      'two Content-Length values':
          'POST / HTTP/1.1\r\n${h}Content-Length: 3\r\nContent-Length: 4'
          '\r\n\r\nabcd',
      'a Content-Length list':
          'POST / HTTP/1.1\r\n${h}Content-Length: 3, 3\r\n\r\nabc',
      'Content-Length +3':
          'POST / HTTP/1.1\r\n${h}Content-Length: +3\r\n\r\nabc',
      'Content-Length -1': 'POST / HTTP/1.1\r\n${h}Content-Length: -1\r\n\r\n',
      'Content-Length 0x3':
          'POST / HTTP/1.1\r\n${h}Content-Length: 0x3\r\n\r\nabc',
      'an empty Content-Length':
          'POST / HTTP/1.1\r\n${h}Content-Length:\r\n\r\n',
      'a Content-Length of 20 digits':
          'POST / HTTP/1.1\r\n${h}Content-Length: 99999999999999999999\r\n\r\n',
      'Transfer-Encoding and Content-Length':
          'POST / HTTP/1.1\r\n${h}Transfer-Encoding: chunked\r\n'
          'Content-Length: 3\r\n\r\n0\r\n\r\n',
      'Content-Length and Transfer-Encoding':
          'POST / HTTP/1.1\r\n${h}Content-Length: 3\r\n'
          'Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n',
      'two Transfer-Encoding lines':
          'POST / HTTP/1.1\r\n${h}Transfer-Encoding: chunked\r\n'
          'Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n',
      'Transfer-Encoding in HTTP/1.0':
          'POST / HTTP/1.0\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n',
      'a space before the colon': 'GET / HTTP/1.1\r\n${h}Foo : bar\r\n\r\n',
      'Transfer-Encoding with a space before the colon':
          'POST / HTTP/1.1\r\n${h}Transfer-Encoding : chunked\r\n'
          'Content-Length: 3\r\n\r\nabc',
      'a folded line (obs-fold)': 'GET / HTTP/1.1\r\n${h}Foo: a\r\n b\r\n\r\n',
      'a folded first line': 'GET / HTTP/1.1\r\n Foo: a\r\n$h\r\n',
      'a lone CR in a value': 'GET / HTTP/1.1\r\n${h}Foo: a\rb\r\n\r\n',
      'a lone CR as a line end': 'GET / HTTP/1.1\r$h\r\n',
      'NUL in a value': 'GET / HTTP/1.1\r\n${h}Foo: a\u0000b\r\n\r\n',
      'DEL in a value': 'GET / HTTP/1.1\r\n${h}Foo: a\u007fb\r\n\r\n',
      'an empty name': 'GET / HTTP/1.1\r\n$h: x\r\n\r\n',
      'a line with no colon': 'GET / HTTP/1.1\r\n${h}Foo\r\n\r\n',
      'two Host lines': 'GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n',
      'a control byte in the target': 'GET /a\u0001b HTTP/1.1\r\n$h\r\n',
      'HTTP/0.9': 'GET /\r\n\r\n',
    };
    for (MapEntry<String, String> c in bad.entries) {
      test(c.key, () async {
        String out = await raw(c.value);
        expect(status(out), '400', reason: out);
        expect(out, contains('connection: close'));
        expect(seen, 0);
      });
    }

    test('an unknown transfer coding gets 501', () async {
      for (String te in <String>['gzip', 'gzip, chunked', 'chunked, chunked']) {
        String out = await raw(
          'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: $te\r\n\r\n'
          '0\r\n\r\n',
        );
        expect(status(out), '501', reason: te);
      }
      expect(seen, 0);
    });

    test('HTTP/1.2 and HTTP/2.0 request lines get 505', () async {
      for (String v in <String>['HTTP/1.2', 'HTTP/2.0']) {
        expect(status(await raw('GET / $v\r\nHost: a\r\n\r\n')), '505');
      }
    });

    test('a request after a refused one is never run', () async {
      String out = await raw(
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 3\r\n'
        'Content-Length: 30\r\n\r\nGET /admin HTTP/1.1\r\nHost: a\r\n\r\n',
      );
      expect(status(out), '400');
      expect(count(out, 'HTTP/1.1'), 1);
      expect(seen, 0);
    });

    test(
      'a request inside a Content-Length body is body, not a request',
      () async {
        String inner = 'GET /admin HTTP/1.1\r\nHost: a\r\n\r\n';
        String out = await raw(
          'POST /form HTTP/1.1\r\nHost: a\r\nContent-Length: ${inner.length}'
          '\r\n\r\n${inner}GET /next HTTP/1.1\r\nHost: a\r\n'
          'Connection: close\r\n\r\n',
        );
        expect(out, contains('POST /form GET /admin'));
        expect(out, contains('GET /next '));
        expect(count(out, 'HTTP/1.1 200'), 2);
        expect(seen, 2);
      },
    );
  });

  group('lenient where RFC 9112 allows it', () {
    test('bare LF line ends in the head (like dart:io and native)', () async {
      String out = await raw(
        'GET /lf HTTP/1.1\nHost: a\nConnection: close\n\n',
      );
      expect(status(out), '200');
    });

    test('empty lines before a request line are skipped', () async {
      String out = await raw(
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 1\r\n\r\nx\r\n\r\n'
        'GET /next HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(count(out, 'HTTP/1.1 200'), 2, reason: out);
      expect(out, contains('GET /next '));
    });

    test('two equal Content-Length lines are one length', () async {
      String out = await raw(
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 3\r\n'
        'Content-Length: 3\r\nConnection: close\r\n\r\nabc',
      );
      expect(out, endsWith('POST / abc'));
    });

    test('no Host on HTTP/1.1 (like dart:io and native)', () async {
      handler = (HttpRequest req) async {
        req.response.write('${req.requestedUri}');
        await req.response.close();
      };
      String out = await raw('GET /p HTTP/1.1\r\nConnection: close\r\n\r\n');
      // the server address and port, like dart:io
      expect(out, endsWith('http://127.0.0.1:${server.port}/p'));
    });
  });

  group('chunked bodies', () {
    String chunked(String body) =>
        'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n'
        'Connection: close\r\n\r\n$body';

    Map<String, String> bad = <String, String>{
      'a space inside the size': '3 3\r\nabc\r\n0\r\n\r\n',
      'a space before the size': ' 3\r\nabc\r\n0\r\n\r\n',
      'an empty size line': '\r\nabc\r\n0\r\n\r\n',
      'only an extension': ';x\r\nabc\r\n0\r\n\r\n',
      '0x before the size': '0x3\r\nabc\r\n0\r\n\r\n',
      'a minus size': '-3\r\nabc\r\n0\r\n\r\n',
      'a size that overflows': '${'f' * 20}\r\nabc\r\n0\r\n\r\n',
      'a lone LF ends the size line': '3\nabc\r\n0\r\n\r\n',
      'a lone LF in an extension': '3;a\nb\r\nabc\r\n0\r\n\r\n',
      'a lone CR in an extension': '3;a\rb\r\nabc\r\n0\r\n\r\n',
      'NUL in an extension': '3;a\u0000\r\nabc\r\n0\r\n\r\n',
      'DEL in an extension': '3;a\u007f\r\nabc\r\n0\r\n\r\n',
      'a lone LF after the data': '3\r\nabc\n0\r\n\r\n',
      'more data than the size': '3\r\nabcX\r\n0\r\n\r\n',
      'a lone LF ends a trailer':
          '3\r\nabc\r\n0\r\nX: a\n\r\nGET /evil HTTP/1.1\r\n\r\n',
      'a lone CR in a trailer': '3\r\nabc\r\n0\r\nX: a\rb\r\n\r\n',
      'a lone LF ends the last chunk': '3\r\nabc\r\n0\n\r\n',
      'a long extension, whole': '3;${'a' * 2000}\r\nabc\r\n0\r\n\r\n',
    };
    for (MapEntry<String, String> c in bad.entries) {
      test('400: ${c.key}', () async {
        String out = await raw(chunked(c.value));
        expect(status(out), '400', reason: out);
        expect(seen, 0);
        expect(out, isNot(contains('/evil')));
      });
    }

    test('extensions, whitespace before them, and trailers are fine', () async {
      String out = await raw(
        chunked('3;a=b\r\nabc\r\n2 ;x="y"\t\r\nde\r\n0\r\nX-T: 1\r\n\r\n'),
      );
      expect(out, endsWith('POST / abcde'));
    });

    test('trailers over the head limit get 431', () async {
      StringBuffer t = StringBuffer();
      for (int i = 0; i < 300; i++) {
        t.write('x-trailer-$i: ${'v' * 60}\r\n');
      }
      String out = await raw(chunked('3\r\nabc\r\n0\r\n$t\r\n'));
      expect(
        status(out),
        '431',
        reason: out.length > 80 ? out.substring(0, 80) : out,
      );
      expect(seen, 0);
    });

    test('a chunked body sent one byte at a time', () async {
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      Future<List<int>> all = s.fold<List<int>>(
        <int>[],
        (List<int> a, List<int> b) => a..addAll(b),
      );
      for (int byte in latin1.encode(
        chunked('3;e=1\r\nabc\r\n2\r\nde\r\n0\r\nT: 1\r\n\r\n'),
      )) {
        s.add(<int>[byte]);
        await s.flush();
      }
      String out = latin1.decode(
        await all.timeout(const Duration(seconds: 10)),
      );
      s.destroy();
      expect(out, endsWith('POST / abcde'));
    });
  });

  group('response splitting', () {
    Future<Object?> errorOf(void Function(HttpResponse res) act) async {
      Completer<Object?> got = Completer<Object?>();
      handler = (HttpRequest req) async {
        try {
          act(req.response);
          got.complete(null);
        } on Object catch (e) {
          got.complete(e);
        }
        try {
          await req.response.close();
        } on Object catch (_) {
          req.response.cookies.clear();
          await req.response.close();
        }
      };
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(out.toLowerCase(), isNot(contains('\r\ninjected')));
      return got.future;
    }

    test('a line break in a header value throws', () async {
      expect(
        await errorOf(
          (HttpResponse r) => r.headers.set('x', 'a\r\nInjected: 1'),
        ),
        isA<FormatException>(),
      );
      expect(
        await errorOf(
          (HttpResponse r) =>
              r.headers.add('x', <String>['ok', 'a\nInjected: 1']),
        ),
        isA<FormatException>(),
      );
      expect(
        await errorOf(
          (HttpResponse r) => r.headers.contentType = ContentType.parse(
            'text/plain\r\nInjected: 1',
          ),
        ),
        isNotNull,
      );
    });

    test('a bad header name throws', () async {
      for (String name in <String>['a b', 'a:b', 'a\r\nInjected', '']) {
        expect(
          await errorOf((HttpResponse r) => r.headers.set(name, 'v')),
          isA<FormatException>(),
          reason: name,
        );
      }
    });

    test('a value that is not ASCII throws, it is not cut to 8 bits', () async {
      // U+010A would go out as 0x0A (a line feed) if it were cut
      expect(
        await errorOf((HttpResponse r) => r.headers.set('x', 'aĊInjected: 1')),
        isA<FormatException>(),
      );
    });

    test('a line break in the reason phrase throws', () async {
      expect(
        await errorOf((HttpResponse r) => r.reasonPhrase = 'OK\r\nInjected: 1'),
        isA<FormatException>(),
      );
    });

    test('a line break in a cookie is refused at close', () async {
      Object? error;
      handler = (HttpRequest req) async {
        req.response.cookies.add(Cookie('a', 'b')..domain = 'x\r\nInjected: 1');
        try {
          await req.response.close();
        } on Object catch (e) {
          error = e;
          req.response.cookies.clear();
        }
      };
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
        wait: const Duration(seconds: 3),
      );
      expect(error, isNotNull);
      expect(out.toLowerCase(), isNot(contains('\r\ninjected')));
    });

    test('a redirect to a URI with a line break is escaped', () async {
      handler = (HttpRequest req) =>
          req.response.redirect(Uri(path: '/a\r\nInjected: 1'));
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(status(out), '302');
      expect(out, contains('location: /a%0D%0AInjected:%201\r\n'));
    });

    test('serverHeader and defaultResponseHeaders check their values', () {
      expect(
        () => server.serverHeader = 'x\r\nInjected: 1',
        throwsFormatException,
      );
      expect(
        () => server.defaultResponseHeaders.set('x', 'a\r\nInjected: 1'),
        throwsFormatException,
      );
    });
  });

  group('one request, one connection: nothing crosses', () {
    test('pipelined bodies of many sizes each reach their own handler', () async {
      handler = (HttpRequest req) async {
        BytesBuilder body = BytesBuilder();
        await for (List<int> part in req) {
          body.add(part);
        }
        // the answers come back out of order in time, in order on the wire
        await Future<void>.delayed(
          Duration(milliseconds: int.parse(req.uri.path.substring(1)) % 7),
        );
        req.response.headers.set('x-id', req.headers.value('x-id')!);
        req.response.add(body.takeBytes());
        await req.response.close();
      };
      BytesBuilder all = BytesBuilder();
      List<String> bodies = <String>[];
      for (int i = 0; i < 40; i++) {
        String body = '$i:${'abcdefgh'[i % 8] * (i * i * 50)}';
        bodies.add(body);
        all.add(
          latin1.encode(
            i.isEven
                ? 'POST /$i HTTP/1.1\r\nHost: a\r\nX-Id: $i\r\n'
                      'Content-Length: ${body.length}\r\n\r\n$body'
                : 'POST /$i HTTP/1.1\r\nHost: a\r\nX-Id: $i\r\n'
                      'Transfer-Encoding: chunked\r\n\r\n'
                      '${body.length.toRadixString(16)}\r\n$body\r\n0\r\n\r\n',
          ),
        );
      }
      all.add(
        latin1.encode(
          'GET /99 HTTP/1.1\r\nHost: a\r\nX-Id: end\r\nConnection: close\r\n\r\n',
        ),
      );
      String out = await raw(
        all.takeBytes(),
        wait: const Duration(seconds: 20),
      );
      int at = 0;
      for (int i = 0; i < 40; i++) {
        int id = out.indexOf('x-id: $i\r\n', at);
        expect(id, greaterThan(at - 1), reason: 'answer $i');
        int bodyAt = out.indexOf('\r\n\r\n', id) + 4;
        expect(out.substring(bodyAt, bodyAt + bodies[i].length), bodies[i]);
        at = bodyAt + bodies[i].length;
      }
    });

    test('headers read after an await keep their values while the next '
        'requests come', () async {
      handler = (HttpRequest req) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        req.response.write(
          '${req.headers.value('x-v')}|${req.uri.query}|${req.cookies.single.value};',
        );
        await req.response.close();
      };
      StringBuffer all = StringBuffer();
      for (int i = 0; i < 20; i++) {
        all.write(
          'GET /?q=$i HTTP/1.1\r\nHost: a\r\nX-V: v$i\r\nCookie: c=k$i\r\n'
          '${i == 19 ? 'Connection: close\r\n' : ''}\r\n',
        );
      }
      String out = await raw(all.toString(), wait: const Duration(seconds: 10));
      for (int i = 0; i < 20; i++) {
        expect(out, contains('v$i|q=$i|k$i;'));
      }
    });

    test('a late answer for a client that left never goes to the next '
        'client (the fd number is used again)', () async {
      Completer<HttpResponse> first = Completer<HttpResponse>();
      handler = (HttpRequest req) async {
        if (req.uri.path == '/first') {
          first.complete(req.response);
          return;
        }
        req.response.write('second');
        await req.response.close();
      };
      Socket a = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      a.write('GET /first HTTP/1.1\r\nHost: a\r\n\r\n');
      HttpResponse late = await first.future;
      a.destroy();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      Socket b = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      Future<List<int>> got = b.fold<List<int>>(
        <int>[],
        (List<int> x, List<int> y) => x..addAll(y),
      );
      late.write('LEAKED');
      await late.close().catchError((Object _) => late);
      b.write('GET /second HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n');
      String out = latin1.decode(await got.timeout(const Duration(seconds: 5)));
      b.destroy();
      expect(out, endsWith('second'));
      expect(out, isNot(contains('LEAKED')));
    });
  });

  group('clients that leave', () {
    test('at every step: the server goes on, the handler gets an error '
        'or its done, no fd leaks', () async {
      Completer<void>? bodyFailed;
      handler = (HttpRequest req) async {
        seen++;
        if (req.uri.path == '/slow') {
          // the client leaves while the answer streams
          req.response.headers.contentType = ContentType.binary;
          Uint8List part = Uint8List(64 * 1024);
          try {
            for (int i = 0; i < 400; i++) {
              req.response.add(part);
              await req.response.flush();
            }
          } on Object catch (_) {
            // the client is gone
          }
          await req.response.close().catchError((Object _) => req.response);
          return;
        }
        try {
          await req.drain<void>();
        } on HttpException {
          bodyFailed?.complete();
          return;
        }
        req.response.write('ok');
        await req.response.close().catchError((Object _) => req.response);
      };
      // warm up: the pools and the first fds of the test runner
      await raw('GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n');
      int before = openFds();
      List<String> cuts = <String>[
        'G',
        'GET / HTTP/1.1\r\nHo',
        'GET / HTTP/1.1\r\nHost: a\r\n',
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 10\r\n\r\nabc',
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 100000\r\n\r\n'
            '${'a' * 70000}',
        'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nab',
        'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n'
            '${(70000).toRadixString(16)}\r\n${'a' * 70000}\r\n',
        'GET / HTTP/1.1\r\nHost: a\r\n\r\n',
        'GET /slow HTTP/1.1\r\nHost: a\r\n\r\n',
      ];
      for (int round = 0; round < 20; round++) {
        for (String cut in cuts) {
          Socket s = await Socket.connect(
            InternetAddress.loopbackIPv4,
            server.port,
          );
          s.write(cut);
          await s.flush();
          if (cut.contains('/slow')) {
            // read the head, then leave mid-answer
            await s.first;
          }
          if (round.isEven) {
            s.destroy();
          } else {
            // a half close: the client says it sends nothing more
            await s.close();
            s.destroy();
          }
        }
      }
      bodyFailed = Completer<void>();
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      s.write('POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 100000\r\n\r\nab');
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      s.destroy();
      await bodyFailed.future.timeout(const Duration(seconds: 5));
      // the server still answers, and closed every socket
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(out, endsWith('ok'));
      for (int i = 0; i < 50 && server.connectionsInfo().total > 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(server.connectionsInfo().total, 0);
      expect(openFds(), lessThanOrEqualTo(before + 2));
    }, skip: Platform.isWindows ? 'no /dev/fd on Windows' : false);

    test('a handler that never answers: the connection is freed once the '
        'client leaves', () async {
      handler = (HttpRequest req) async {};
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      s.write('GET / HTTP/1.1\r\nHost: a\r\n\r\n');
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(server.connectionsInfo().total, 1);
      await s.close();
      s.destroy();
      // the idle timeout (2 s) of a half-closed client
      for (int i = 0; i < 60 && server.connectionsInfo().total > 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(server.connectionsInfo().total, 0);
    });

    test('a handler that throws: the server goes on', () async {
      List<Object> errors = <Object>[];
      Completer<DoxHttpServer> bound = Completer<DoxHttpServer>();
      // the error goes to the zone of listen, like dart:io
      unawaited(
        runZonedGuarded(() async {
          DoxHttpServer own = await DoxHttpServer.bind(
            0,
            address: InternetAddress.loopbackIPv4,
          );
          own.listen((HttpRequest req) {
            if (req.uri.path == '/throw') throw StateError('boom');
            req.response.write('ok');
            req.response.close();
          });
          bound.complete(own);
        }, (Object e, StackTrace _) => errors.add(e)),
      );
      DoxHttpServer own = await bound.future;
      addTearDown(() => own.close(force: true));
      Socket s = await Socket.connect(InternetAddress.loopbackIPv4, own.port);
      s.write('GET /throw HTTP/1.1\r\nHost: a\r\n\r\n');
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      s.destroy();
      Socket t = await Socket.connect(InternetAddress.loopbackIPv4, own.port);
      t.write('GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n');
      String out = latin1.decode(
        await t
            .fold<List<int>>(
              <int>[],
              (List<int> a, List<int> b) => a..addAll(b),
            )
            .timeout(const Duration(seconds: 5)),
      );
      t.destroy();
      expect(out, endsWith('ok'));
      expect(errors.single, isA<StateError>());
    });

    test('HTTP/2 and WebSocket clients that leave: no fd leaks', () async {
      server.http2 = true;
      handler = (HttpRequest req) async {
        if (DoxWebSocket.isUpgradeRequest(req)) {
          WebSocket ws = await DoxWebSocket.upgrade(req as DoxHttpRequest);
          ws.listen(ws.add);
          return;
        }
        await req.drain<void>();
        req.response.write('ok');
        await req.response.close();
      };
      await raw('GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n');
      int before = openFds();
      List<int> h2 = <int>[
        ...ascii.encode('PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'),
        0, 0, 0, 4, 0, 0, 0, 0, 0, // SETTINGS
        // HEADERS of a POST with no END_STREAM: the body never comes
        0, 0, 16, 1, 4, 0, 0, 0, 1,
        0x83, 0x86, 0x84, 0x41, 0x01, 0x61, // POST, http, /, :authority a
        0x40, 0x01, 0x78, 0x01, 0x79, // x: y
        0x40, 0x01, 0x7a, 0x01, 0x77, // z: w
      ];
      String upgrade =
          'GET / HTTP/1.1\r\nHost: a\r\nUpgrade: websocket\r\n'
          'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
          'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n';
      for (int round = 0; round < 50; round++) {
        Socket a = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        a.add(round.isEven ? h2 : h2.sublist(0, 30));
        await a.flush();
        Socket b = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        b.write(upgrade);
        await b.flush();
        if (round.isOdd) await b.first;
        a.destroy();
        b.destroy();
      }
      for (int i = 0; i < 50 && server.connectionsInfo().total > 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(server.connectionsInfo().total, 0);
      expect(openFds(), lessThanOrEqualTo(before + 2));
    }, skip: Platform.isWindows ? 'no /dev/fd on Windows' : false);
  });

  group('an error answer reaches a client that keeps sending', () {
    // The server shuts down its sending side, then reads and drops what
    // the client still sends (up to 2 s, and 1 MiB or the body limit, whichever is more) before it closes. A
    // close with unread bytes would send a reset, and the client (Windows
    // at once) could lose the answer it did not read yet.
    test('400 for a bad head', () async {
      String out = await keepSending(
        'GET / HTTP/1.1\r\nHost: a\r\nBad Header: x\r\n\r\n',
      );
      expect(out, startsWith('HTTP/1.1 400 Bad Request\r\n'));
      expect(out, endsWith('\r\n\r\n'));
      expect(out, contains('connection: close'));
    });

    test('413 for a body over the limit', () async {
      String out = await keepSending(
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 50000000\r\n\r\n',
      );
      expect(out, startsWith('HTTP/1.1 413 '));
      expect(out, endsWith('\r\n\r\n'));
    });

    test('an early answer with a body, before the body is read', () async {
      handler = (HttpRequest req) async {
        req.response.statusCode = 400;
        req.response.write('rejected');
        await req.response.close();
      };
      String out = await keepSending(
        'POST / HTTP/1.1\r\nHost: a\r\nExpect: 100-continue\r\n'
        'Content-Length: 900000\r\n\r\n',
      );
      expect(out, contains('HTTP/1.1 400 Bad Request\r\n'));
      expect(out, contains('connection: close'));
      expect(out, endsWith('\r\n\r\nrejected'));
    });

    test('a client that sends past the cap is cut before the time', () async {
      // the body limit here is 1 MiB: a fast client must be cut (a write
      // error) well before the 2 s of the lingering close
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      s.listen((List<int> _) {}, onError: (Object _) {});
      bool cut = false;
      Future<void> done = s.done.then<void>(
        (Object? _) {},
        onError: (Object _) {
          cut = true;
        },
      );
      Stopwatch t = Stopwatch()..start();
      Uint8List part = Uint8List(64 * 1024);
      s.add(
        latin1.encode(
          'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 50000000\r\n\r\n',
        ),
      );
      while (!cut && t.elapsedMilliseconds < 5000) {
        s.add(part);
        Future<void> sent = s.flush().then<void>(
          (Object? _) {},
          onError: (Object _) {
            cut = true;
          },
        );
        await Future.any(<Future<void>>[sent, done]);
      }
      int ms = t.elapsedMilliseconds;
      s.destroy();
      expect(cut, isTrue);
      expect(ms, lessThan(1500));
    });
  });

  group('shutdown with work in flight', () {
    test(
      'close() lets a streaming upload finish, then the port is free',
      () async {
        Completer<void> started = Completer<void>();
        handler = (HttpRequest req) async {
          started.complete();
          int n = 0;
          await for (List<int> part in req) {
            n += part.length;
          }
          req.response.write('$n');
          await req.response.close();
        };
        Socket s = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        Future<List<int>> got = s.fold<List<int>>(
          <int>[],
          (List<int> x, List<int> y) => x..addAll(y),
        );
        s.write('POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 200000\r\n\r\n');
        s.add(Uint8List(100000));
        await s.flush();
        await started.future;
        Future<void> closed = server.close();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        s.add(Uint8List(100000));
        await s.flush();
        String out = latin1.decode(
          await got.timeout(const Duration(seconds: 5)),
        );
        s.destroy();
        await closed.timeout(const Duration(seconds: 5));
        expect(out, endsWith('200000'));
        expect(out, contains('connection: close'));
        ServerSocket again = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        await again.close();
      },
    );

    test('close() closes idle keep-alive connections at once', () async {
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      Future<void> done = s.drain<void>();
      s.write('GET / HTTP/1.1\r\nHost: a\r\n\r\n');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await server.close().timeout(const Duration(seconds: 2));
      await done.timeout(const Duration(seconds: 2));
      s.destroy();
    });
  });
}

int count(String text, String part) => part.allMatches(text).length;

/// Sends [head], then keeps sending 16 KiB parts (768 KiB in all, under
/// the 1 MiB the server drops) while it reads. Returns all it read when
/// the server closed. A write error (the server closed; on Windows
/// WSAECONNABORTED or WSAECONNRESET) only stops the sending.
Future<String> keepSending(String head) async {
  Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
  BytesBuilder got = BytesBuilder();
  Completer<void> closed = Completer<void>();
  s.listen(
    got.add,
    onError: (Object _) {
      if (!closed.isCompleted) closed.complete();
    },
    onDone: () {
      if (!closed.isCompleted) closed.complete();
    },
  );
  unawaited(s.done.then<void>((Object? _) {}, onError: (Object _) {}));
  Uint8List part = Uint8List(16 * 1024);
  try {
    s.add(latin1.encode(head));
    for (int i = 0; i < 48 && !closed.isCompleted; i++) {
      s.add(part);
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  } on SocketException {
    // the server closed its side: read what came
  }
  await closed.future.timeout(const Duration(seconds: 10));
  s.destroy();
  return latin1.decode(got.takeBytes());
}
