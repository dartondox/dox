// The same request bytes to a dart:io HttpServer and to DoxHttpServer:
// what the handler sees and what the client gets must be the same. The
// differences that are on purpose are pinned at the end.
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

/// What a handler sees, as text, the same for both servers.
Future<String> look(HttpRequest r) async {
  List<int> body = <int>[];
  await for (List<int> part in r) {
    body.addAll(part);
  }
  List<String> names = <String>[];
  r.headers.forEach((String name, List<String> values) {
    if (name != 'content-length' && name != 'transfer-encoding') {
      names.add('$name=${values.join('|')}');
    }
  });
  names.sort();
  return <String>[
    r.method,
    '${r.uri}',
    'path=${r.uri.path} query=${r.uri.queryParametersAll}',
    'requested=${r.requestedUri}',
    'version=${r.protocolVersion}',
    'persistent=${r.persistentConnection}',
    'length=${r.contentLength}',
    'host=${r.headers.host} port=${r.headers.port}',
    'type=${r.headers.contentType?.mimeType} '
        'charset=${r.headers.contentType?.charset}',
    'chunked=${r.headers.chunkedTransferEncoding}',
    'cookies=${r.cookies.map((Cookie c) => '${c.name}=${c.value}').join(',')}',
    'remote=${r.connectionInfo?.remoteAddress.address}',
    'ims=${r.headers.ifModifiedSince}',
    'headers=${names.join(';')}',
    'body=${latin1.decode(body)}',
  ].join('\n');
}

class Pair {
  late HttpServer io;
  late DoxHttpServer dox;

  Future<void> start(Future<void> Function(HttpRequest r) handler) async {
    io = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    io.listen(handler);
    dox = await DoxHttpServer.bind(0, address: InternetAddress.loopbackIPv4);
    dox.listen(handler);
  }

  Future<void> stop() async {
    await io.close(force: true);
    await dox.close(force: true);
  }
}

/// Sends [request] (with `{port}` set) and reads until the server closes,
/// or 500 ms pass with no bytes (a keep-alive answer).
Future<String> raw(int port, String request) async {
  Socket s = await Socket.connect(InternetAddress.loopbackIPv4, port);
  s.add(latin1.encode(request.replaceAll('{port}', '$port')));
  List<int> out = <int>[];
  Completer<void> done = Completer<void>();
  Timer quiet = Timer(const Duration(seconds: 5), done.complete);
  s.listen(
    (List<int> data) {
      out.addAll(data);
      quiet.cancel();
      quiet = Timer(const Duration(milliseconds: 500), () {
        if (!done.isCompleted) done.complete();
      });
    },
    onError: (Object _) {},
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
  );
  await done.future;
  quiet.cancel();
  s.destroy();
  return latin1.decode(out);
}

/// The body of an answer (chunked or not), and its status.
(int, String) answer(String text) {
  int end = text.indexOf('\r\n\r\n');
  String head = text.substring(0, end).toLowerCase();
  String body = text.substring(end + 4);
  if (head.contains('transfer-encoding: chunked')) {
    StringBuffer b = StringBuffer();
    int at = 0;
    while (true) {
      int le = body.indexOf('\r\n', at);
      int size = int.parse(body.substring(at, le).split(';').first, radix: 16);
      if (size == 0) break;
      b.write(body.substring(le + 2, le + 2 + size));
      at = le + 2 + size + 2;
    }
    body = b.toString();
  }
  return (int.parse(text.substring(9, 12)), body);
}

void main() {
  Pair pair = Pair();
  setUp(
    () => pair.start((HttpRequest r) async {
      String seen = await look(r);
      r.response.write(
        seen.replaceAll(
          '${(r is DoxHttpRequest) ? pair.dox.port : pair.io.port}',
          '{port}',
        ),
      );
      await r.response.close();
    }),
  );
  tearDown(pair.stop);

  const String close = 'Connection: close\r\n';
  Map<String, String> same = <String, String>{
    'a plain GET': 'GET / HTTP/1.1\r\nHost: a\r\n$close\r\n',
    'a query, repeated keys, escapes':
        'GET /p%20q/r?a=1&a=2&b=%41+c HTTP/1.1\r\nHost: a\r\n$close\r\n',
    'a host with a port':
        'GET /x HTTP/1.1\r\nHost: example.test:8080\r\n$close\r\n',
    'an IPv6 host': 'GET /x HTTP/1.1\r\nHost: [::1]:9000\r\n$close\r\n',
    'an absolute target':
        'GET http://other.test:81/a?b HTTP/1.1\r\nHost: other.test:81\r\n$close\r\n',
    'a POST with a length':
        'POST /f HTTP/1.1\r\nHost: a\r\nContent-Length: 5\r\n'
        'Content-Type: text/plain; charset=latin1\r\n$close\r\nhello',
    'a chunked POST':
        'POST /f HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n'
        '$close\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n',
    'cookies': 'GET / HTTP/1.1\r\nHost: a\r\nCookie: a=1; b=two\r\n$close\r\n',
    'an unknown method': 'PURGE /c HTTP/1.1\r\nHost: a\r\n$close\r\n',
    'HTTP/1.0 keep-alive':
        'GET / HTTP/1.0\r\nHost: a\r\nConnection: keep-alive\r\n\r\n',
    'HTTP/1.0': 'GET / HTTP/1.0\r\n\r\n',
    'header names in any case, two lines of one name':
        'GET / HTTP/1.1\r\nHost: a\r\nX-One: 1\r\nx-one: 2\r\nX-TWO:  spaced  \r\n'
        '$close\r\n',
    'if-modified-since':
        'GET / HTTP/1.1\r\nHost: a\r\n'
        'If-Modified-Since: Sun, 06 Nov 1994 08:49:37 GMT\r\n$close\r\n',
    'a latin1 header value':
        'GET / HTTP/1.1\r\nHost: a\r\nX: caf\u00e9\r\n$close\r\n',
  };
  for (MapEntry<String, String> c in same.entries) {
    test('same for the handler and the client: ${c.key}', () async {
      String a = await raw(pair.io.port, c.value);
      String b = await raw(pair.dox.port, c.value);
      (int, String) ia = answer(a);
      (int, String) ib = answer(b);
      expect(ib.$1, ia.$1);
      expect(ib.$2, ia.$2);
    });
  }

  group('the client sees the same', () {
    Future<(String, String)> both(
      Future<void> Function(HttpResponse res) act,
      String request,
    ) async {
      await pair.stop();
      await pair.start((HttpRequest r) async {
        await r.drain<void>();
        await act(r.response);
      });
      return (
        await raw(pair.io.port, request),
        await raw(pair.dox.port, request),
      );
    }

    /// the lines of a head that are not the same on purpose (order, date,
    /// framing), lower case, sorted
    List<String> headOf(String text) {
      List<String> lines = text
          .substring(0, text.indexOf('\r\n\r\n'))
          .toLowerCase()
          .split('\r\n')
          .where(
            (String l) =>
                !l.startsWith('date:') &&
                !l.startsWith('content-length:') &&
                !l.startsWith('transfer-encoding:'),
          )
          .toList();
      return <String>[lines.first, ...lines.skip(1).toList()..sort()];
    }

    const String get = 'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n';

    test('status, reason, headers, cookies and body', () async {
      (String, String) got = await both((HttpResponse res) async {
        res.statusCode = 201;
        res.reasonPhrase = 'Made';
        res.headers.set('x-a', 'one');
        res.headers.add('x-b', 'two');
        res.headers.contentType = ContentType.json;
        res.cookies.add(
          Cookie('s', 'v')
            ..httpOnly = true
            ..path = '/',
        );
        res.write('{"ok":true}');
        await res.close();
      }, get);
      expect(headOf(got.$2), headOf(got.$1));
      expect(answer(got.$2), answer(got.$1));
    });

    test('a redirect', () async {
      (String, String) got = await both(
        (HttpResponse res) => res.redirect(Uri.parse('/next?a=1')),
        get,
      );
      expect(headOf(got.$2), headOf(got.$1));
    });

    test('204 and 304 have no body', () async {
      for (int code in <int>[204, 304]) {
        (String, String) got = await both((HttpResponse res) async {
          res.statusCode = code;
          await res.close();
        }, get);
        expect(got.$2.substring(0, 12), got.$1.substring(0, 12));
        expect(got.$2, endsWith('\r\n\r\n'));
        expect(got.$1, endsWith('\r\n\r\n'));
      }
    });

    test('HEAD gets the head only', () async {
      (String, String) got = await both((HttpResponse res) async {
        res.write('body');
        await res.close();
      }, 'HEAD / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n');
      expect(got.$1, endsWith('\r\n\r\n'));
      expect(got.$2, endsWith('\r\n\r\n'));
    });

    test('persistentConnection = false closes', () async {
      (String, String) got = await both((HttpResponse res) async {
        res.persistentConnection = false;
        res.write('x');
        await res.close();
      }, 'GET / HTTP/1.1\r\nHost: a\r\n\r\n');
      expect(got.$1.toLowerCase(), contains('connection: close'));
      expect(got.$2.toLowerCase(), contains('connection: close'));
    });

    test('a streamed answer with no length is chunked', () async {
      (String, String) got = await both((HttpResponse res) async {
        res.write('a');
        await res.flush();
        res.write('b');
        await res.close();
      }, get);
      expect(got.$1.toLowerCase(), contains('transfer-encoding: chunked'));
      expect(got.$2.toLowerCase(), contains('transfer-encoding: chunked'));
      expect(answer(got.$2), answer(got.$1));
    });
  });

  group('different on purpose (pinned)', () {
    Future<String> doxSees(String request) => raw(pair.dox.port, request);

    /// what dart:io does, shown when a test fails: it is no assertion, so
    /// an SDK change can not fail these tests
    Future<void> info(String request) async {
      printOnFailure('dart:io gives: ${await raw(pair.io.port, request)}');
    }

    test('a Connection value is not split on commas', () async {
      // dart:io splits the tokens of Connection (and Transfer-Encoding);
      // dox_http_server (like dox_http_native) keeps each line as it came:
      // the raw header bytes are not parsed into lists. Other headers are
      // kept whole by both.
      const String r =
          'GET / HTTP/1.1\r\nHost: a\r\nConnection: keep-alive, x-a\r\n'
          'Accept: a, b\r\n\r\n';
      await info(r);
      String dox = await doxSees(r);
      expect(dox, contains('connection=keep-alive, x-a'));
      expect(dox, contains('accept=a, b'));
    });

    test('a raw UTF-8 target gets 400', () async {
      // dart:io reads the bytes as latin1 and escapes them as UTF-8 again
      // (é becomes %C3%83%C2%A9). A target is ASCII (RFC 9112 3.2, RFC
      // 3986): dox_http_server refuses it, as the HttpArena compliance
      // suite (Http11Probe) asks
      const String r =
          'GET /\u00c3\u00a9 HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n';
      await info(r);
      expect(await raw(pair.dox.port, r), startsWith('HTTP/1.1 400'));
    });

    test('HTTP/1.1 with no Host gets 400', () async {
      // dart:io takes it; RFC 9112 3.2 asks for 400. HTTP/1.0 may leave
      // Host out (see the HTTP/1.0 case above)
      const String r = 'GET /x HTTP/1.1\r\nConnection: close\r\n\r\n';
      await info(r);
      expect(await raw(pair.dox.port, r), startsWith('HTTP/1.1 400'));
    });

    test('two values of a response header go out on one line', () async {
      // like dart:io (shelf tests this): set-cookie and noFolding names
      // keep a line each
      await pair.stop();
      await pair.start((HttpRequest r) async {
        r.response.headers.add('x-b', 'two');
        r.response.headers.add('x-b', 'three');
        r.response.headers.noFolding('x-c');
        r.response.headers.add('x-c', 'four');
        r.response.headers.add('x-c', 'five');
        r.response.headers.add('set-cookie', 'a=1');
        r.response.headers.add('set-cookie', 'b=2');
        await r.response.close();
      });
      const String r = 'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n';
      await info(r);
      String dox = await doxSees(r);
      expect(dox, contains('x-b: two, three\r\n'));
      expect(dox, contains('x-c: four\r\nx-c: five\r\n'));
      expect(dox, contains('set-cookie: a=1\r\nset-cookie: b=2\r\n'));
    });

    test('noFolding works on a default header too', () async {
      await pair.stop();
      await pair.start((HttpRequest r) async {
        r.response.headers.noFolding('x-d');
        await r.response.close();
      });
      pair.dox.defaultResponseHeaders
        ..add('x-d', 'a')
        ..add('x-d', 'b');
      const String r = 'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n';
      await info(r);
      expect(await doxSees(r), contains('x-d: a\r\nx-d: b\r\n'));
    });

    test('x-forwarded-proto and x-forwarded-host are not read', () async {
      // a client can set them; dart:io trusts them in requestedUri
      const String r =
          'GET /p HTTP/1.1\r\nHost: a\r\nX-Forwarded-Proto: https\r\n'
          'X-Forwarded-Host: evil.test\r\nConnection: close\r\n\r\n';
      await info(r);
      expect(await doxSees(r), contains('requested=http://a/p'));
    });

    test('an origin-form target is always a path', () async {
      // dart:io (Uri.parse) reads `//admin/secret` as the host admin and
      // the path /secret; RFC 9112 3.2.1: origin-form is a path, so a
      // route check on the path can not be passed by a second slash
      const String r =
          'GET //admin/secret HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n';
      await info(r);
      String dox = await doxSees(r);
      expect(dox, contains('path=//admin/secret '));
      expect(dox, contains('requested=http://a//admin/secret'));
    });

    test('HTTP/1.0 gets an HTTP/1.1 status line', () async {
      // RFC 9110 2.5: the highest version the server speaks; dart:io
      // echoes HTTP/1.0. One cached status line per code, no second set.
      const String r = 'GET / HTTP/1.0\r\n\r\n';
      await info(r);
      expect(await doxSees(r), startsWith('HTTP/1.1 200'));
    });

    test('bad requests get an answer (dart:io closes with none)', () async {
      const String r = 'GET / HTTP/1.1\r\nHost: a\r\nBad Header: x\r\n\r\n';
      await info(r);
      expect(await doxSees(r), startsWith('HTTP/1.1 400'));
    });

    test('obs-fold, TE with CL, two Hosts, a bad Host, an absolute target '
        'with another Host, CONNECT host:port: 400 (dart:io takes them)', () async {
      for (String r in <String>[
        'GET / HTTP/1.1\r\nHost: evil.test/admin?\r\nConnection: close\r\n\r\n',
        'GET / HTTP/1.1\r\nHost: x:99999\r\nConnection: close\r\n\r\n',
        'GET http://other/x HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
        'CONNECT a:443 HTTP/1.1\r\nHost: a:443\r\nConnection: close\r\n\r\n',
        'GET * HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
        'GET / HTTP/1.1\r\nHost: a\r\nX: a\r\n b\r\nConnection: close\r\n\r\n',
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 3\r\n'
            'Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n0\r\n\r\n',
        'GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\nConnection: close\r\n\r\n',
      ]) {
        await info(r);
        expect(await doxSees(r), startsWith('HTTP/1.1 400'), reason: r);
      }
    });
  });
}
