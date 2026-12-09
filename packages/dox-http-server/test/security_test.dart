// What can hurt a deployed app over HTTP/1.1: request smuggling shapes,
// header and response splitting, data of one request in another, clients
// that leave at each step, and file descriptor leaks.
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:dox_http_server/src/connection/connection.dart'
    show Connection, lingerSlots;
import 'package:test/test.dart';

/// true when asserts run (dart test runs with them)
final bool _asserts = _assertsOn();

bool _assertsOn() {
  bool on = false;
  assert(on = true);
  return on;
}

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
/// closes. A server that does not close within [wait] fails the test (a
/// hang must not pass a check that something is missing).
Future<String> raw(
  Object data, {
  Duration wait = const Duration(seconds: 5),
  List<List<int>>? parts,
}) async {
  Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
  if (parts == null) {
    s.add(data is String ? latin1.encode(data) : data as List<int>);
  }
  BytesBuilder out = BytesBuilder();
  Completer<void> done = Completer<void>();
  rawError = null;
  s.listen(
    out.add,
    onError: (Object e) {
      rawError = e;
    },
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
  );
  // parts: each in its own read on the server
  for (List<int> part in parts ?? const <List<int>>[]) {
    if (done.isCompleted) break;
    s.add(part);
    await s.flush();
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  await done.future.timeout(wait);
  s.destroy();
  return latin1.decode(out.takeBytes());
}

/// the socket error of the last [raw] (eg. a reset), for a failure message
Object? rawError;

String status(String answer) =>
    answer.length < 12 ? '' : answer.substring(9, 12);

/// open file descriptors of this process (a listing can fail while an fd
/// closes under it: try again)
int openFds() {
  for (int i = 0; ; i++) {
    try {
      return Directory('/dev/fd').listSync(followLinks: false).length;
    } on FileSystemException {
      if (i == 5) rethrow;
    }
  }
}

/// [openFds] once it is at most [limit], else after 5 seconds. The count
/// is of the whole process: other test files that run at the same time
/// (`-j`) open and close sockets too, so one count can be high for a
/// moment. A real leak stays high.
Future<int> settledFds(int limit) async {
  int n = openFds();
  for (int i = 0; i < 50 && n > limit; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    n = openFds();
  }
  return n;
}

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
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Content-Length: 3\r\nContent-Length: 4'
          '\r\n\r\nabcd',
      'a Content-Length list':
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Content-Length: 3, 3\r\n\r\nabc',
      'Content-Length +3':
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Content-Length: +3\r\n\r\nabc',
      'Content-Length -1':
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Content-Length: -1\r\n\r\n',
      'Content-Length 0x3':
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Content-Length: 0x3\r\n\r\nabc',
      'an empty Content-Length':
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Content-Length:\r\n\r\n',
      'a Content-Length of 20 digits':
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Content-Length: 99999999999999999999\r\n\r\n',
      'Transfer-Encoding and Content-Length':
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Transfer-Encoding: chunked\r\n'
          'Content-Length: 3\r\n\r\n0\r\n\r\n',
      'Content-Length and Transfer-Encoding':
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Content-Length: 3\r\n'
          'Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n',
      'two Transfer-Encoding lines':
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Transfer-Encoding: chunked\r\n'
          'Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n',
      'Transfer-Encoding in HTTP/1.0':
          'POST / HTTP/1.0\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n',
      'a space before the colon':
          'GET / HTTP/1.1\r\nHost: a\r\n${h}Foo : bar\r\n\r\n',
      'Transfer-Encoding with a space before the colon':
          'POST / HTTP/1.1\r\nHost: a\r\n${h}Transfer-Encoding : chunked\r\n'
          'Content-Length: 3\r\n\r\nabc',
      'a folded line (obs-fold)':
          'GET / HTTP/1.1\r\nHost: a\r\n${h}Foo: a\r\n b\r\n\r\n',
      'a folded first line': 'GET / HTTP/1.1\r\nHost: a\r\n Foo: a\r\n$h\r\n',
      'a lone CR in a value':
          'GET / HTTP/1.1\r\nHost: a\r\n${h}Foo: a\rb\r\n\r\n',
      'a lone CR as a line end': 'GET / HTTP/1.1\r$h\r\n',
      'NUL in a value':
          'GET / HTTP/1.1\r\nHost: a\r\n${h}Foo: a\u0000b\r\n\r\n',
      'DEL in a value':
          'GET / HTTP/1.1\r\nHost: a\r\n${h}Foo: a\u007fb\r\n\r\n',
      'an empty name': 'GET / HTTP/1.1\r\nHost: a\r\n$h: x\r\n\r\n',
      'a line with no colon': 'GET / HTTP/1.1\r\nHost: a\r\n${h}Foo\r\n\r\n',
      'two Host lines': 'GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n',
      'a control byte in the target':
          'GET /a\u0001b HTTP/1.1\r\nHost: a\r\n$h\r\n',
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

    test(
      'two same Content-Length lines: contentLength is the length',
      () async {
        int? length;
        handler = (HttpRequest req) async {
          length = req.contentLength;
          await req.drain<void>();
          await req.response.close();
        };
        String out = await raw(
          'POST / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n'
          'Content-Length: 4\r\nContent-Length: 4\r\n\r\nabcd',
        );
        expect(status(out), '200');
        expect(length, 4);
      },
    );

    // only `chunked` is read (RFC 9112 6.1): any other value is a 400, so
    // a proxy in front can not frame the body in another way
    for (String te in <String>[
      'gzip, chunked', // a coding the server does not decode
      'gzip', // chunked is not last: no length
      'chunked, gzip',
      'chunked, chunked',
      '', // empty value
      ', chunked', // an empty element, leading
      'chunked,', // trailing
      'chunked, , chunked',
    ]) {
      test('400: Transfer-Encoding "$te"', () async {
        String out = await raw(
          'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: $te\r\n\r\n'
          '0\r\n\r\n',
        );
        expect(status(out), '400', reason: out);
        expect(seen, 0);
      });
    }

    test('a Transfer-Encoding folded on a next line gets 400', () async {
      String out = await raw(
        'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding:\r\n chunked\r\n'
        '\r\n0\r\n\r\n',
      );
      expect(status(out), '400');
      expect(seen, 0);
    });

    test('a coding list with a Content-Length gets 400', () async {
      String out = await raw(
        'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked, chunked'
        '\r\nContent-Length: 5\r\n\r\n0\r\n\r\n',
      );
      expect(status(out), '400');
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

    test('no Host: 400 on HTTP/1.1 (RFC 9112 3.2), fine on HTTP/1.0', () async {
      handler = (HttpRequest req) async {
        req.response.write('${req.requestedUri}');
        await req.response.close();
      };
      expect(
        status(await raw('GET /p HTTP/1.1\r\nConnection: close\r\n\r\n')),
        '400',
      );
      expect(seen, 0);
      String out = await raw('GET /p HTTP/1.0\r\n\r\n');
      expect(status(out), '200');
      // the server address and port, like dart:io
      expect(out, endsWith('http://127.0.0.1:${server.port}/p'));
    });
  });

  group('compliance (Http11Probe, h2spec)', () {
    test('an HTTP/1.0 client gets no 100 Continue (RFC 9110 15.2)', () async {
      handler = (HttpRequest req) async {
        await req.drain<void>();
        req.response.write('ok');
        await req.response.close();
      };
      String out = await raw(
        'POST / HTTP/1.0\r\nHost: a\r\nExpect: 100-continue\r\n'
        'Content-Length: 2\r\n\r\nab',
      );
      expect(out, isNot(contains('100 Continue')));
      expect(status(out), '200');
      expect(out, endsWith('ok'));
    });

    test('a method longer than the head limit gets 400, not 431', () async {
      String out = await raw(
        '${'A' * (20 * 1024)} / HTTP/1.1\r\nHost: a\r\n\r\n',
      );
      expect(status(out), '400');
      expect(seen, 0);
    });

    test('a target longer than the head limit gets 414', () async {
      String out = await raw(
        'GET /${'a' * (20 * 1024)} HTTP/1.1\r\nHost: a\r\n\r\n',
      );
      expect(status(out), '414');
    });

    test('header fields past the head limit get 431', () async {
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nX-A: ${'a' * (20 * 1024)}\r\n\r\n',
      );
      expect(status(out), '431');
    });

    test('a broken HTTP/2 preface on an HTTP/2 port: closed, no HTTP/1.1 '
        'answer (RFC 9113 3.4)', () async {
      server.http2 = true;
      String out = await raw('INVALID CONNECTION PREFACE\r\n\r\n');
      expect(out, isEmpty);
      expect(seen, 0);
    });

    for (String line in <String>[
      'GARBAGE', // no space
      'PRI * HTTP/2.0\r\n\r\nXX', // the first line right, the rest not
    ]) {
      test('"$line" on an HTTP/2 port: closed, no answer', () async {
        server.http2 = true;
        String out = await raw('$line\r\n\r\n');
        expect(out, isEmpty);
        expect(seen, 0);
      });
    }

    test('a version with no target is a bad HTTP/1 request: 400 on an '
        'HTTP/2 port too', () async {
      server.http2 = true;
      expect(status(await raw('GET HTTP/1.1\r\nHost: a\r\n\r\n')), '400');
    });

    test('a preface that goes wrong inside its first line: closed on an '
        'HTTP/2 port, no 505', () async {
      server.http2 = true;
      expect(await raw('PRI * HTTP/2.0\n\r\nSM\r\n\r\n'), isEmpty);
    });

    // the method is checked before the size: the same answer in one
    // write and in parts
    for (bool split in <bool>[false, true]) {
      test('a bad method byte in a big head gets 400 '
          '(${split ? 'in parts' : 'one write'})', () async {
        Uint8List head = latin1.encode(
          'G\x01T /${'a' * (17 * 1024)} HTTP/1.1\r\nHost: a\r\n\r\n',
        );
        String out = await raw(
          head,
          parts: split
              ? <List<int>>[head.sublist(0, 2), head.sublist(2)]
              : null,
        );
        expect(status(out), '400');
        expect(seen, 0);
      });
    }

    test('a header on two lines: value() gives the first, no throw; '
        'gzip still works', () async {
      server.autoCompress = true;
      handler = (HttpRequest req) async {
        req.response.write(
          '${req.headers.value('x-a')}|${req.headers['x-a']}|${'z' * 400}',
        );
        await req.response.close();
      };
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nX-A: 1\r\nX-A: 2\r\n'
        'Accept-Encoding: gzip\r\nAccept-Encoding: br\r\n'
        'Connection: close\r\n\r\n',
      );
      expect(status(out), '200', reason: out);
      expect(out.toLowerCase(), contains('content-encoding: gzip'));
    });

    test('the same line on an HTTP/1.1 only port gets 400', () async {
      String out = await raw('INVALID CONNECTION PREFACE\r\n\r\n');
      expect(status(out), '400');
    });

    test('an HTTP/1.1 request line on an HTTP/2 port still works', () async {
      server.http2 = true;
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(status(out), '200');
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
          '3\r\nabc\r\n0\r\nX: a\n\r\nGET /evil HTTP/1.1\r\nHost: a\r\n\r\n',
      'a lone CR in a trailer': '3\r\nabc\r\n0\r\nX: a\rb\r\n\r\n',
      'a lone LF ends the last chunk': '3\r\nabc\r\n0\n\r\n',
      'a long extension, whole': '3;${'a' * 2000}\r\nabc\r\n0\r\n\r\n',
      'white space after the size, no extension': '3 \r\nabc\r\n0\r\n\r\n',
      'a trailer with no colon': '3\r\nabc\r\n0\r\nGARBAGE\r\n\r\n',
      'a folded trailer': '3\r\nabc\r\n0\r\nX: a\r\n y: b\r\n\r\n',
      'a trailer name that is no token': '3\r\nabc\r\n0\r\nX Y: b\r\n\r\n',
      // RFC 9112 7.1.1: `;` needs a name, a name is a token
      'a bare semicolon': '3;\r\nabc\r\n0\r\n\r\n',
      'an extension name that is no token': '3;a@b\r\nabc\r\n0\r\n\r\n',
      'a space inside an extension name': '3;a b\r\nabc\r\n0\r\n\r\n',
      'an empty extension value': '3;a=\r\nabc\r\n0\r\n\r\n',
      'a quoted value that does not end': '3;a="b\r\nabc\r\n0\r\n\r\n',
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

    test(
      'several extensions, quoted escapes and whitespace are fine',
      () async {
        String out = await raw(
          chunked('3 ; a = b ;c;d="e\\"f"\r\nabc\r\n2;x\r\nde\r\n0\r\n\r\n'),
        );
        expect(out, endsWith('POST / abcde'));
      },
    );

    test('a chunk size over maxBodySize gets 413 before its bytes', () async {
      String out = await raw(chunked('${(2 << 20).toRadixString(16)}\r\nab'));
      expect(status(out), '413', reason: out);
      expect(seen, 0);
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

  group('request targets and Host (no throw outside the handler)', () {
    // A target that Uri.parse can not read used to throw in the server
    // itself (an HttpException with the uri, made when the body failed or
    // the client left): the process stopped. Now such a target is a 400.
    for (String target in <String>[
      'http://[',
      'http://x:abc/',
      'http://x:99999999999999999999/',
      'http://[x]/',
    ]) {
      test(
        'POST $target, a body that the client leaves: the server lives',
        () async {
          Socket s = await Socket.connect(
            InternetAddress.loopbackIPv4,
            server.port,
          );
          s.write(
            'POST $target HTTP/1.1\r\nHost: x\r\nContent-Length: 100000\r\n'
            '\r\nabc',
          );
          await s.flush();
          await Future<void>.delayed(const Duration(milliseconds: 100));
          s.destroy();
          await Future<void>.delayed(const Duration(milliseconds: 100));
          String out = await raw(
            'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
          );
          expect(status(out), '200');
        },
      );
    }

    test('every target and Host the parser takes reads with no throw', () async {
      // seeded: the same cases each run
      Random random = Random(7);
      const List<String> starts = <String>[
        '/',
        '//',
        '/a/',
        'http://',
        'https://',
        'http://a',
        '*',
        '',
        'x:',
        'http://a:',
        '/?',
        '/#',
        '%',
        '[',
        'http://[::1]',
      ];
      const String bytes = '/[]:%?#@\\a1.*!\$&\'()+,;=~-_ 2Fzé';
      const List<String> hosts = <String>[
        'a',
        'a:80',
        'a:65535',
        'a:65536',
        '[::1]',
        '[::1]:9000',
        '::1',
        '[::1',
        'x:abc',
        'x:99999999999999999999',
        'evil.com/admin?',
        'x\\y',
        'a b',
        'a:',
        '1.2.3.4',
        'é',
        '[zz]',
        '-',
      ];
      handler = (HttpRequest req) async {
        String text;
        try {
          text =
              '${req.uri}|${req.uri.port}|${req.requestedUri}|'
              '${req.requestedUri.port}|${req.headers.host}|${req.headers.port}';
        } on Object catch (e) {
          text = 'THREW $e';
        }
        req.response.write(text);
        await req.response.close();
      };
      int ok = 0;
      for (int n = 0; n < 400; n++) {
        StringBuffer t = StringBuffer(starts[random.nextInt(starts.length)]);
        for (int k = random.nextInt(8); k > 0; k--) {
          t.write(bytes[random.nextInt(bytes.length)]);
        }
        String method = random.nextInt(6) == 0 ? 'OPTIONS' : 'GET';
        String host = hosts[random.nextInt(hosts.length)];
        String head = random.nextInt(8) == 0 ? '' : 'Host: $host\r\n';
        String out = await raw(
          '$method $t HTTP/1.1\r\n${head}Connection: close\r\n\r\n',
        );
        String why =
            'request: $method $t, ${head.isEmpty ? 'no Host' : 'Host: $host'}'
            '\nanswer: ${out.isEmpty ? '(no bytes)' : out}'
            '\nsocket error: $rawError';
        expect(status(out), anyOf('200', '400', '505'), reason: why);
        expect(out, isNot(contains('THREW')), reason: why);
        if (status(out) == '200') ok++;
      }
      // many are valid: the check is not a 400 for all. A target with é
      // and a request with no Host are 400s, so fewer pass than before
      expect(ok, greaterThan(20));
    });

    Map<String, String> badHost = <String, String>{
      'an IPv6 address with no brackets': '::1',
      'an open bracket': '[::1',
      'a port that is no number': 'x:abc',
      'a port of 20 digits': 'x:99999999999999999999',
      'a port over 65535': 'x:65536',
      'a path in the host': 'evil.com/admin?',
      'a backslash': 'x\\y',
      'a space': 'a b',
      'a host that is not ASCII': 'é',
      'bad IPv6': '[zz]',
    };
    for (MapEntry<String, String> c in badHost.entries) {
      test('Host 400: ${c.key}', () async {
        String out = await raw(
          'GET /p HTTP/1.1\r\nHost: ${c.value}\r\nConnection: close\r\n\r\n',
        );
        expect(status(out), '400', reason: out);
        expect(seen, 0);
      });
    }

    test('good Hosts: names, IPv4, IPv6, ports', () async {
      handler = (HttpRequest req) async {
        req.response.write('${req.requestedUri}');
        await req.response.close();
      };
      for (String host in <String>[
        'a',
        'a.b-c_d~e:8080',
        '1.2.3.4:65535',
        '[::1]',
        '[2001:db8::1]:9000',
        'a:',
      ]) {
        String out = await raw(
          'GET /p HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n',
        );
        expect(status(out), '200', reason: host);
        expect(out, endsWith('/p'), reason: host);
      }
    });

    test('an empty Host gets 400 (RFC 9112 3.2)', () async {
      String out = await raw(
        'GET /p HTTP/1.1\r\nHost: \r\nConnection: close\r\n\r\n',
      );
      expect(status(out), '400');
      expect(seen, 0);
    });

    test('requestedUri has the scheme of the connection, not of the '
        'target', () async {
      handler = (HttpRequest req) async {
        req.response.write('${req.requestedUri}');
        await req.response.close();
      };
      String out = await raw(
        'GET https://a/x HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(status(out), '200');
      expect(out, endsWith('\r\n\r\nhttp://a/x'));
    });

    test('an origin-form target is always a path (RFC 9112 3.2.1)', () async {
      handler = (HttpRequest req) async {
        req.response.write(
          '${req.uri.path}|${req.uri.host}|${req.requestedUri.host}|'
          '${req.requestedUri.path}',
        );
        await req.response.close();
      };
      for ((String, String) t in <(String, String)>[
        ('//admin/secret', '//admin/secret'),
        ('//stream', '//stream'),
        ('//[', '//%5B'),
      ]) {
        String out = await raw(
          'GET ${t.$1} HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
        );
        expect(status(out), '200', reason: t.$1);
        expect(out, endsWith('\r\n\r\n${t.$2}||a|${t.$2}'), reason: t.$1);
      }
      // Uri.parse reads `\` as `/`, so `/\admin` could be the host admin:
      // the target check refuses a `\`
      for (String t in <String>[r'/\admin/secret', r'/\admin/x?a=1']) {
        String out = await raw(
          'GET $t HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
        );
        expect(status(out), '400', reason: t);
      }
    });

    test('an absolute target needs the authority of Host', () async {
      handler = (HttpRequest req) async {
        req.response.write('${req.requestedUri}');
        await req.response.close();
      };
      String ok = await raw(
        'GET http://A:81/x HTTP/1.1\r\nHost: a:81\r\nConnection: close\r\n\r\n',
      );
      expect(status(ok), '200');
      expect(ok, endsWith('http://a:81/x'));
      for (String r in <String>[
        'GET http://other/x HTTP/1.1\r\nHost: a\r\n',
        'GET http://a:81/x HTTP/1.1\r\nHost: a\r\n',
        'GET ftp://a/x HTTP/1.1\r\nHost: a\r\n',
        'GET http://u@a/x HTTP/1.1\r\nHost: a\r\n',
      ]) {
        expect(status(await raw('${r}Connection: close\r\n\r\n')), '400');
      }
    });

    test('* only for OPTIONS, no CONNECT host:port', () async {
      String options = await raw(
        'OPTIONS * HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(status(options), '200');
      for (String r in <String>[
        'GET * HTTP/1.1\r\nHost: a\r\n',
        'CONNECT a:443 HTTP/1.1\r\nHost: a:443\r\n',
        'GET abc HTTP/1.1\r\nHost: a\r\n',
      ]) {
        expect(status(await raw('${r}Connection: close\r\n\r\n')), '400');
      }
    });
  });

  group('a bug while one connection is served stops only that one', () {
    test(
      'a throw in the serving closes that connection, the server goes on',
      () async {
        List<Object> errors = <Object>[];
        Completer<DoxHttpServer> bound = Completer<DoxHttpServer>();
        unawaited(
          runZonedGuarded(() async {
            DoxHttpServer own = await DoxHttpServer.bind(
              0,
              address: InternetAddress.loopbackIPv4,
            );
            own.listen((HttpRequest req) {
              req.response.write('ok');
              req.response.close();
            });
            bound.complete(own);
          }, (Object e, StackTrace _) => errors.add(e)),
        );
        DoxHttpServer own = await bound.future;
        addTearDown(() => own.close(force: true));
        Socket bad = await Socket.connect(
          InternetAddress.loopbackIPv4,
          own.port,
        );
        unawaited(bad.done.then<void>((Object? _) {}, onError: (Object _) {}));
        int badPort = bad.port;
        Connection.testHook = (Connection conn) {
          if (conn.remotePort == badPort) throw StateError('a bug');
        };
        addTearDown(() => Connection.testHook = null);
        bad.write('GET / HTTP/1.1\r\nHost: a\r\n\r\n');
        // closed at once (a reset is fine: the connection had a bug)
        await bad
            .drain<void>()
            .catchError((Object _) {})
            .timeout(const Duration(seconds: 5));
        bad.destroy();
        Socket good = await Socket.connect(
          InternetAddress.loopbackIPv4,
          own.port,
        );
        good.write('GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n');
        String out = latin1.decode(
          await good
              .fold<List<int>>(
                <int>[],
                (List<int> a, List<int> b) => a..addAll(b),
              )
              .timeout(const Duration(seconds: 5)),
        );
        good.destroy();
        expect(out, endsWith('ok'));
        expect(errors, isNotEmpty);
        expect(errors.first, isA<StateError>());
        for (int i = 0; i < 50 && own.connectionsInfo().total > 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(own.connectionsInfo().total, 0);
      },
      skip: _asserts ? false : 'the test hook runs in an assert',
    );
  });

  test(
    'a bug in serving with a zone of only zoneValues: the isolate lives',
    () async {
      // the error zone of such a zone is the root: the error goes to
      // stderr, not to an uncaught error that stops the isolate
      String out = await Isolate.run(_bugInValuesZone);
      expect(out, endsWith('ok'));
    },
    skip: _asserts ? false : 'the test hook runs in an assert',
  );

  group('WebSocket clients that do not read', () {
    test('a ping flood with no reads: pongs stop at 16 KiB unsent, no '
        'close', () async {
      Completer<WebSocket> opened = Completer<WebSocket>();
      handler = (HttpRequest req) async {
        WebSocket ws = await DoxWebSocket.upgrade(req as DoxHttpRequest);
        ws.listen((Object? _) {});
        opened.complete(ws);
      };
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      unawaited(s.done.then<void>((Object? _) {}, onError: (Object _) {}));
      int got = 0;
      StreamSubscription<Uint8List> sub = s.listen(
        (Uint8List b) => got += b.length,
        onError: (Object _) {},
      );
      s.write(
        'GET / HTTP/1.1\r\nHost: a\r\nUpgrade: websocket\r\n'
        'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
        'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
      );
      WebSocket ws = await opened.future.timeout(const Duration(seconds: 5));
      // stop reading: the pongs pile up in the socket, then in the server
      sub.pause();
      Uint8List ping = Uint8List(131)
        ..[0] = 0x89
        ..[1] = 0x80 | 125;
      BytesBuilder many = BytesBuilder();
      for (int i = 0; i < 8000; i++) {
        many.add(ping);
      }
      Uint8List chunk = many.takeBytes();
      bool closed = false;
      unawaited(ws.done.then((Object? _) => closed = true));
      // 84 MB of pings: past the 64 MiB backlog limit, if every ping got
      // a pong
      for (int i = 0; i < 80; i++) {
        s.add(chunk);
        await s.flush().timeout(const Duration(seconds: 10));
      }
      expect(closed, isFalse);
      got = 0;
      sub.resume();
      await Future<void>.delayed(const Duration(seconds: 1));
      // what the kernel buffers and 16 KiB in the server took, not 80 MB
      expect(got, lessThan(16 * 1024 * 1024));
      expect(closed, isFalse);
      s.destroy();
    });
  });

  group('bytes after a WebSocket upgrade', () {
    test('a request after the upgrade request is a frame, never run', () async {
      List<String> paths = <String>[];
      handler = (HttpRequest req) async {
        paths.add(req.uri.path);
        WebSocket ws = await DoxWebSocket.upgrade(req as DoxHttpRequest);
        ws.listen((Object? _) {}, onError: (Object _) {});
      };
      // one write: the upgrade request and a second request after it
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nUpgrade: websocket\r\n'
        'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
        'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n'
        'GET /second HTTP/1.1\r\nHost: x\r\n\r\n',
      );
      expect(out, startsWith('HTTP/1.1 101 '));
      expect(out.indexOf('HTTP/1.1', 1), -1, reason: out);
      expect(paths, <String>['/']);
    });

    test('a frame with a LF gets no HTTP answer', () async {
      handler = (HttpRequest req) async {
        WebSocket ws = await DoxWebSocket.upgrade(req as DoxHttpRequest);
        ws.listen((Object? _) {}, onError: (Object _) {});
      };
      String out = await raw(
        latin1.decode(<int>[
          ...latin1.encode(
            'GET / HTTP/1.1\r\nHost: a\r\nUpgrade: websocket\r\n'
            'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
            'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
          ),
          2,
          10,
          3,
          4,
        ]),
      );
      expect(out, startsWith('HTTP/1.1 101 '));
      expect(out.indexOf('HTTP/1.1', 1), -1, reason: out);
    });

    test('a Sec-WebSocket-Key that is not base64 of 16 bytes: 400', () async {
      List<Object> errors = <Object>[];
      handler = (HttpRequest req) async {
        try {
          await DoxWebSocket.upgrade(req as DoxHttpRequest);
        } on Object catch (e) {
          errors.add(e);
        }
      };
      for (String key in <String>[
        'zéGhlIHNhbXBsZSBub25jZQ==',
        'short',
        'dGhlIHNhbXBsZSBub25jZQ', // no padding
        'dGhlIHNhbXBsZSBub25jZQ==dGhl',
      ]) {
        String out = await raw(
          'GET / HTTP/1.1\r\nHost: a\r\nUpgrade: websocket\r\n'
          'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
          'Sec-WebSocket-Key: $key\r\n\r\n',
        );
        expect(status(out), '400', reason: key);
      }
      expect(errors, hasLength(4));
      expect(errors, everyElement(isA<WebSocketException>()));
    });
  });

  group('header getters with a header twice', () {
    test('date, ifModifiedSince, expires, contentType and '
        'chunkedTransferEncoding take the first, '
        'like dart:io', () async {
      handler = (HttpRequest req) async {
        HttpHeaders h = req.headers;
        req.response.write(
          '${h.date?.year} ${h.ifModifiedSince?.year} ${h.expires?.year} '
          '${h.contentType?.mimeType} ${h.chunkedTransferEncoding}',
        );
        await req.response.close();
      };
      const String d1 = 'Sun, 06 Nov 1994 08:49:37 GMT';
      const String d2 = 'Mon, 07 Nov 2005 08:49:37 GMT';
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n'
        'Date: $d1\r\nDate: $d2\r\n'
        'If-Modified-Since: $d1\r\nIf-Modified-Since: $d2\r\n'
        'Expires: $d1\r\nExpires: $d2\r\n'
        'Content-Type: text/plain\r\nContent-Type: text/html\r\n\r\n',
      );
      expect(status(out), '200');
      expect(out, endsWith('\r\n\r\n1994 1994 1994 text/plain false'));
    });
  });

  test('chunkedTransferEncoding with Transfer-Encoding twice: no throw', () {
    // the parser does not let two through; DoxHttpHeaders.raw may get them
    Uint8List head = latin1.encode(
      'transfer-encoding:gzip\ntransfer-encoding:chunked',
    );
    Uint16List offsets = Uint16List.fromList(<int>[
      0, 17, 18, 22, //
      23, 40, 41, 48,
    ]);
    DoxHttpHeaders h = DoxHttpHeaders.raw(
      head,
      offsets,
      2,
      http10: false,
      persistent: true,
    );
    expect(h.chunkedTransferEncoding, isFalse);
  });

  group('a backslash in the target', () {
    // Uri.parse reads `\` as `/`: `/\evil/x` would get the host evil
    test(r'/x?a\b: in the query it is escaped, no 400', () async {
      String out = await raw(
        'GET /x?a\\b HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(status(out), '200');
      expect(out, endsWith('GET /x?a%5Cb '));
    });

    for (String t in <String>[r'/\evil/x', r'/a\b', r'http://a/\evil']) {
      test('$t: 400', () async {
        String out = await raw(
          'GET $t HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
        );
        expect(status(out), '400');
        expect(seen, 0);
      });
    }
  });

  group('clients that do not read', () {
    test('pipelined requests with no reads: no more answers are made past '
        'the out cap', () async {
      int count = 0;
      handler = (HttpRequest req) async {
        count++;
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
      const int total = 40000;
      BytesBuilder all = BytesBuilder();
      for (int i = 0; i < total; i++) {
        all.add(latin1.encode('HEAD / HTTP/1.1\r\nHost: a\r\n\r\n'));
      }
      try {
        s.add(all.takeBytes());
        await s.flush().timeout(const Duration(seconds: 2));
      } on Object {
        // the server stopped reading
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      // each answer is over 200 bytes: past 1 MiB unsent (plus the socket
      // buffers) the server stops
      expect(count, lessThan(total ~/ 2));
      s.destroy();
    });

    test('an answer that makes no write progress is dropped at the idle '
        'timeout, though the client sends', () async {
      handler = (HttpRequest req) async {
        req.response.add(Uint8List(8 * 1024 * 1024));
        await req.response.close();
      };
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      unawaited(s.done.then<void>((Object? _) {}, onError: (Object _) {}));
      bool closed = false;
      StreamSubscription<Uint8List> sub = s.listen(
        (Uint8List _) {},
        onError: (Object _) => closed = true,
        onDone: () => closed = true,
      );
      sub.pause();
      s.add(latin1.encode('GET / HTTP/1.1\r\nHost: a\r\n\r\n'));
      Stopwatch t = Stopwatch()..start();
      // a byte of the next head each 0.3 s (reads used to count as
      // progress); the idle timeout is 2 s
      while (!closed && t.elapsedMilliseconds < 8000) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        try {
          s.add(<int>[0x47]);
          await s.flush().timeout(const Duration(milliseconds: 500));
        } on Object {
          // a flush after the server closed may not end
        }
        if (server.connectionsInfo().total == 0) closed = true;
      }
      expect(closed, isTrue);
      expect(t.elapsedMilliseconds, lessThan(5000));
      s.destroy();
    });
  });

  group('WebSocket messages the app does not take', () {
    test('a paused app stops the reads: the client is pushed back', () async {
      Completer<StreamSubscription<dynamic>> listening =
          Completer<StreamSubscription<dynamic>>();
      int got = 0;
      handler = (HttpRequest req) async {
        WebSocket ws = await DoxWebSocket.upgrade(
          req as DoxHttpRequest,
          maxMessageSize: 1024 * 1024,
        );
        StreamSubscription<dynamic> sub = ws.listen((Object? m) {
          got += (m as List<int>).length;
        });
        sub.pause();
        listening.complete(sub);
      };
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      unawaited(s.done.then<void>((Object? _) {}, onError: (Object _) {}));
      s.listen((Uint8List _) {}, onError: (Object _) {});
      s.write(
        'GET / HTTP/1.1\r\nHost: a\r\nUpgrade: websocket\r\n'
        'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
        'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
      );
      StreamSubscription<dynamic> app = await listening.future.timeout(
        const Duration(seconds: 5),
      );
      const int size = 64 * 1024;
      Uint8List frame = Uint8List(8 + size)
        ..[0] = 0x82
        ..[1] = 0x80 | 126
        ..[2] = size >> 8 & 0xff
        ..[3] = size & 0xff;
      // a 64 KiB length needs the 64-bit form: 127 and 8 bytes
      frame = Uint8List(14 + size)
        ..[0] = 0x82
        ..[1] = 0x80 | 127
        ..[7] = size >> 16 & 0xff
        ..[8] = size >> 8 & 0xff
        ..[9] = size & 0xff;
      int sent = 0;
      try {
        // up to 64 MiB: the server must push back long before
        for (int i = 0; i < 1024; i++) {
          s.add(frame);
          await s.flush().timeout(const Duration(seconds: 1));
          sent += size;
        }
      } on TimeoutException {
        // pushed back
      }
      expect(sent, lessThan(32 * 1024 * 1024));
      // the app takes messages again: reads go on
      app.resume();
      int before = got;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(got, greaterThan(before));
      s.destroy();
    });

    test('a listener that closes the socket while messages are given: no '
        'error', () async {
      Completer<void> gone = Completer<void>();
      handler = (HttpRequest req) async {
        // 64 KiB messages: the backlog limit is 1 MiB
        WebSocket ws = await DoxWebSocket.upgrade(
          req as DoxHttpRequest,
          maxMessageSize: 64 * 1024,
        );
        ws.listen((Object? _) {
          // over the backlog limit at once: the socket is dropped
          ws.add(Uint8List(2 * 1024 * 1024));
        });
        await ws.done;
        gone.complete();
      };
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      unawaited(s.done.then<void>((Object? _) {}, onError: (Object _) {}));
      s.listen((Uint8List _) {}, onError: (Object _) {});
      List<int> msg = <int>[0x82, 0x81, 1, 2, 3, 4, 9];
      s.add(<int>[
        ...latin1.encode(
          'GET / HTTP/1.1\r\nHost: a\r\nUpgrade: websocket\r\n'
          'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
          'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
        ),
        // three messages in one read: given in one turn
        ...msg, ...msg, ...msg,
      ]);
      await gone.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      s.destroy();
    });

    test(
      'a frame that stops half way is dropped at the idle timeout',
      () async {
        handler = (HttpRequest req) async {
          WebSocket ws = await DoxWebSocket.upgrade(req as DoxHttpRequest);
          ws.listen((Object? _) {}, onError: (Object _) {});
        };
        Socket s = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        unawaited(s.done.then<void>((Object? _) {}, onError: (Object _) {}));
        Completer<void> closed = Completer<void>();
        s.listen(
          (Uint8List _) {},
          onError: (Object _) {
            if (!closed.isCompleted) closed.complete();
          },
          onDone: () {
            if (!closed.isCompleted) closed.complete();
          },
        );
        s.add(<int>[
          ...latin1.encode(
            'GET / HTTP/1.1\r\nHost: a\r\nUpgrade: websocket\r\n'
            'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
            'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
          ),
          // the fuzz input: a masked frame of 8 bytes, 1 of them sent
          0x82, 0x88, 0x02, 0xea, 0x61, 0x7d, 0x64,
        ]);
        await closed.future.timeout(const Duration(seconds: 6));
        s.destroy();
      },
    );
  });

  group('app values that would change the framing', () {
    test('statusCode must be 100 to 999', () async {
      List<Object?> errors = <Object?>[];
      handler = (HttpRequest req) async {
        for (int code in <int>[99, -1, 1000]) {
          try {
            req.response.statusCode = code;
            errors.add(null);
          } on ArgumentError catch (e) {
            errors.add(e);
          }
        }
        req.response.statusCode = 299;
        await req.response.close();
      };
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(status(out), '299');
      expect(errors, everyElement(isA<ArgumentError>()));
    });

    test('a 1xx final answer has no body framing and closes', () async {
      handler = (HttpRequest req) async {
        req.response.statusCode = 123;
        await req.response.close();
      };
      String out = await raw('GET / HTTP/1.1\r\nHost: a\r\n\r\n');
      expect(status(out), '123');
      expect(out.toLowerCase(), isNot(contains('transfer-encoding')));
      expect(out.toLowerCase(), isNot(contains('content-length')));
      expect(out.toLowerCase(), contains('connection: close'));
    });

    test('Connection tokens that name framing headers are not sent', () async {
      handler = (HttpRequest req) async {
        req.response.headers.add(
          'connection',
          'content-length, Transfer-Encoding, upgrade, x-a',
        );
        req.response.write('ok');
        await req.response.close();
      };
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(status(out), '200');
      expect(out, contains('connection: x-a\r\n'));
      expect(out.toLowerCase(), isNot(contains('connection: content-length')));
      expect(out.toLowerCase(), isNot(contains('upgrade')));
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
      expect(status(out), '200');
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
          await req.response.close();
        }
      };
      String out = await raw(
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(error, isNotNull);
      expect(status(out), '200');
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
          // a cut from the loop above may fail late, after the probe
          Completer<void>? failed = bodyFailed;
          if (failed != null && !failed.isCompleted) failed.complete();
          return;
        }
        req.response.write('ok');
        await req.response.close().catchError((Object _) => req.response);
      };
      // a body over 1 MiB streams, so the handler runs before it ends
      await _bigLimit(4 << 20);
      // warm up: the pools and the first fds of the test runner
      await raw('GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n');
      int before = openFds();
      List<String> cuts = <String>[
        'G',
        'GET / HTTP/1.1\r\nHo',
        'GET / HTTP/1.1\r\nHost: a\r\n',
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 10\r\n\r\nabc',
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 2000000\r\n\r\n'
            '${'a' * 70000}',
        // under a quarter of a body over 64 KiB: it still waits for its list
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 500000\r\n\r\n'
            '${'a' * 10000}',
        'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nab',
        'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n'
            // over 1 MiB of it: the handler runs, then the client leaves
            '${(0x200000).toRadixString(16)}\r\n${'a' * 0x110000}',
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
      s.write(
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 2000000\r\n\r\nab',
      );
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
      expect(await settledFds(before + 2), lessThanOrEqualTo(before + 2));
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
      expect(await settledFds(before + 2), lessThanOrEqualTo(before + 2));
    }, skip: Platform.isWindows ? 'no /dev/fd on Windows' : false);
  });

  group('requestBodyBudget: whole bodies of all connections together', () {
    String post(String path, int length, {bool close = true}) =>
        'POST $path HTTP/1.1\r\nhost: x\r\ncontent-length: $length\r\n'
        '${close ? 'connection: close\r\n' : ''}\r\n';

    /// waits until the server holds [bytes]
    Future<void> held(int bytes) async {
      DateTime end = DateTime.now().add(const Duration(seconds: 5));
      while (server.bodiesHeld != bytes) {
        if (DateTime.now().isAfter(end)) {
          fail('the server holds ${server.bodiesHeld}, not $bytes');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('a body that passes the budget gets 503 and its connection '
        'closes; with a full budget the body is not read; a request with '
        'no body is served; then bodies are served again', () async {
      server.requestBodyBudget = 100 * 1024;
      // a client with 80 KiB of a 90 KiB body: the server holds 80 KiB
      Socket a = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder answerA = BytesBuilder();
      Completer<void> doneA = Completer<void>();
      a.listen(answerA.add, onDone: doneA.complete, onError: (Object _) {});
      a.add(latin1.encode(post('/a', 90 * 1024)));
      a.add(Uint8List(80 * 1024));
      await a.flush();
      await held(80 * 1024);
      // 50 KiB more passes 100 KiB: 503 in the middle of the body
      String b = await raw('${post('/b', 50 * 1024)}${'x' * (50 * 1024)}');
      expect(status(b), '503');
      expect(b, contains('connection: close'));
      await held(80 * 1024);
      // the budget is full: 503 at the head, no body byte is sent
      server.requestBodyBudget = 80 * 1024;
      String c = await raw(post('/c', 10, close: false));
      expect(status(c), '503');
      // a request with no body is served
      String g = await raw(
        'GET /g HTTP/1.1\r\nhost: x\r\nconnection: close\r\n\r\n',
      );
      expect(status(g), '200');
      expect(seen, 1);
      // the first client sends the rest: its answer comes, nothing is held
      server.requestBodyBudget = 100 * 1024;
      a.add(Uint8List(10 * 1024));
      await a.flush();
      await doneA.future.timeout(const Duration(seconds: 5));
      expect(status(latin1.decode(answerA.takeBytes())), '200');
      a.destroy();
      await held(0);
      String d = await raw('${post('/d', 1024)}${'x' * 1024}');
      expect(status(d), '200');
      await held(0);
    });

    test('a client that leaves in the middle of its body gives the bytes '
        'back; 0 stops the limit', () async {
      server.requestBodyBudget = 100 * 1024;
      Socket a = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      a.add(latin1.encode(post('/a', 90 * 1024)));
      a.add(Uint8List(80 * 1024));
      await a.flush();
      await held(80 * 1024);
      a.destroy();
      await held(0);
      server.requestBodyBudget = 0;
      String b = await raw('${post('/b', 200 * 1024)}${'x' * (200 * 1024)}');
      expect(status(b), '200');
      await held(0);
    });
  });

  group('minBodyRate: a body that comes too slowly', () {
    /// a server that wants 1000 body bytes a second after 1 s
    Future<void> rated() async {
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBodySize: 4 << 20,
        minBodyRate: 1000,
        minBodyRateGrace: const Duration(seconds: 1),
      );
      server.listen((HttpRequest req) => handler(req));
    }

    test('a trickle gets 408 although each byte resets bodyTimeout', () async {
      await rated();
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder got = BytesBuilder();
      Completer<void> answered = Completer<void>();
      s.listen(
        (List<int> b) {
          got.add(b);
          if (latin1.decode(got.toBytes()).contains('\r\n\r\n') &&
              !answered.isCompleted) {
            answered.complete();
          }
        },
        onError: (Object _) {},
        cancelOnError: true,
      );
      s.write('POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 100000\r\n\r\n');
      // a byte every 300 ms: far under 1000 a second. It stops at the
      // answer: a write after the close of the server can reset the
      // socket and lose the answer
      for (int i = 0; i < 30 && !answered.isCompleted; i++) {
        try {
          s.add(<int>[97]);
          await s.flush();
        } on Object {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      await answered.future.timeout(const Duration(seconds: 5));
      String out = latin1.decode(got.toBytes());
      s.destroy();
      expect(out, startsWith('HTTP/1.1 408 '));
      expect(seen, 0);
    });

    test('a header with no body at all gets 408 after the grace', () async {
      await rated();
      Stopwatch sw = Stopwatch()..start();
      String out = await raw(
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 500000\r\n\r\n',
      );
      expect(out, startsWith('HTTP/1.1 408 '));
      // under bodyTimeout (2 s in setUp is not used here: 120 s default)
      expect(sw.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('a body the handler pauses is not too slow', () async {
      // 1 MiB a second: the 4 s pause would fail the 3 MiB body if it
      // counted
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBodySize: 4 << 20,
        minBodyRate: 1 << 20,
        minBodyRateGrace: const Duration(seconds: 1),
      );
      server.listen((HttpRequest req) => handler(req));
      handler = (HttpRequest req) async {
        int n = 0;
        StreamSubscription<Uint8List> sub = req.listen((Uint8List b) {
          n += b.length;
        });
        // the handler takes nothing for 4 s: the server stops reading
        sub.pause();
        await Future<void>.delayed(const Duration(seconds: 4));
        sub.resume();
        await sub.asFuture<void>();
        req.response.write('$n');
        await req.response.close();
      };
      // over 1 MiB, so it streams and the handler sees it while it comes
      const int size = 3 << 20;
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      Future<List<int>> got = s.fold<List<int>>(
        <int>[],
        (List<int> x, List<int> y) => x..addAll(y),
      );
      s.write(
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: $size\r\n'
        'Connection: close\r\n\r\n',
      );
      s.add(Uint8List(size));
      await s.flush();
      String out = latin1.decode(
        await got.timeout(const Duration(seconds: 15)),
      );
      s.destroy();
      expect(out, startsWith('HTTP/1.1 200 '));
      expect(out, endsWith('$size'));
    });

    test('100-continue: the wait for the handler is not too slow', () async {
      await rated();
      handler = (HttpRequest req) async {
        // the handler checks something for 2.5 s before it reads
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        String body = latin1.decode(
          await req.fold<List<int>>(<int>[], (List<int> a, List<int> b) {
            return a..addAll(b);
          }),
        );
        req.response.write(body);
        await req.response.close();
      };
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      StringBuffer got = StringBuffer();
      Completer<void> cont = Completer<void>();
      Completer<void> done = Completer<void>();
      s.listen((List<int> b) {
        got.write(latin1.decode(b));
        if (!cont.isCompleted && got.toString().contains('100 Continue')) {
          cont.complete();
        }
      }, onDone: done.complete);
      s.write(
        'POST / HTTP/1.1\r\nHost: a\r\nExpect: 100-continue\r\n'
        'Content-Length: 3\r\nConnection: close\r\n\r\n',
      );
      await cont.future.timeout(const Duration(seconds: 5));
      s.write('abc');
      await done.future.timeout(const Duration(seconds: 5));
      s.destroy();
      expect(got.toString(), contains('HTTP/1.1 200 '));
      expect(got.toString(), endsWith('abc'));
    });

    test(
      'an answer that waits for the client does not make the body too '
      'slow',
      () async {
        // grace 2 s: the 3 s that the client does not read would pass it
        // if they counted
        await server.close(force: true);
        server = await DoxHttpServer.bind(
          0,
          address: InternetAddress.loopbackIPv4,
          maxBodySize: 4 << 20,
          minBodyRate: 1000,
          minBodyRateGrace: const Duration(seconds: 2),
        );
        server.listen((HttpRequest req) => handler(req));
        handler = (HttpRequest req) async {
          // 16 MiB out first: the client reads nothing for 3 s, so the
          // server stops reading
          req.response.add(Uint8List(16 << 20));
          // to the socket now; it waits for the client
          unawaited(req.response.flush());
          int n = 0;
          await for (Uint8List b in req) {
            n += b.length;
          }
          req.response.add(latin1.encode('[$n]'));
          await req.response.close();
        };
        Socket s = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        // over 1 MiB: it streams, so the handler runs before the body
        const int size = 2 << 20;
        s.write(
          'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: $size\r\n'
          'Connection: close\r\n\r\n',
        );
        await s.flush();
        await Future<void>.delayed(const Duration(seconds: 3));
        Future<List<int>> got = s.fold<List<int>>(
          <int>[],
          (List<int> x, List<int> y) => x..addAll(y),
        );
        // the answer drains; the body comes 1 s later (under the grace)
        await Future<void>.delayed(const Duration(seconds: 1));
        s.add(Uint8List(size));
        await s.flush();
        String out = latin1.decode(
          await got.timeout(const Duration(seconds: 10)),
        );
        s.destroy();
        expect(out, startsWith('HTTP/1.1 200 '));
        expect(out, contains('[$size]'));
        // Windows loopback takes the whole answer in its socket buffer: the
        // out buffer never fills, so the server reads and the wait counts
      },
      skip: Platform.isWindows
          ? 'no full out buffer on Windows loopback'
          : false,
    );

    test('0 turns the check off', () async {
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        bodyTimeout: const Duration(seconds: 30),
        minBodyRate: 0,
        minBodyRateGrace: Duration.zero,
      );
      server.listen((HttpRequest req) => handler(req));
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      Future<List<int>> got = s.fold<List<int>>(
        <int>[],
        (List<int> x, List<int> y) => x..addAll(y),
      );
      s.write(
        'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 3\r\n'
        'Connection: close\r\n\r\na',
      );
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      s.write('bc');
      await s.flush();
      String out = latin1.decode(await got.timeout(const Duration(seconds: 5)));
      s.destroy();
      expect(out, startsWith('HTTP/1.1 200 '));
    });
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

    test('a body a bit over the limit gets its 413, not a reset', () async {
      // the body limit here is 1 MiB: 3 MiB is past the old drop cap
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder got = BytesBuilder();
      Future<void> read = s
          .listen(got.add, onError: (Object _) {}, cancelOnError: true)
          .asFuture<void>();
      int size = 3 << 20;
      s.add(
        latin1.encode(
          'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: $size\r\n\r\n',
        ),
      );
      Uint8List part = Uint8List(64 * 1024);
      for (int i = 0; i < size ~/ part.length; i++) {
        s.add(part);
        await s.flush();
      }
      await read.timeout(const Duration(seconds: 5));
      s.destroy();
      expect(latin1.decode(got.takeBytes()), startsWith('HTTP/1.1 413 '));
    });

    test('one big chunk over the limit gets its 413, not a reset', () async {
      // dart:io HttpClient sends one add() as one chunk: the 413 comes at
      // its size line, and the 3 MiB after it (over the 1 MiB cap) are a
      // declared rest, so they are dropped, not cut
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder got = BytesBuilder();
      Future<void> read = s
          .listen(got.add, onError: (Object _) {}, cancelOnError: true)
          .asFuture<void>();
      int size = 3 << 20;
      s.add(
        latin1.encode(
          'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n'
          '${size.toRadixString(16)}\r\n',
        ),
      );
      Uint8List part = Uint8List(64 * 1024);
      for (int i = 0; i < size ~/ part.length; i++) {
        s.add(part);
        await s.flush();
      }
      s.add(latin1.encode('\r\n0\r\n\r\n'));
      await s.flush();
      await read.timeout(const Duration(seconds: 5));
      s.destroy();
      expect(latin1.decode(got.takeBytes()), startsWith('HTTP/1.1 413 '));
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

  group('lingering connections have a cap', () {
    // Each lingering connection keeps reading, so the kernel grows its
    // receive buffer. Past lingerSlots, a closing connection closes at
    // once, so many clients after an error answer can not fill the memory.
    test('past lingerSlots a closing connection closes at once', () async {
      int extra = 16;
      List<Socket> clients = <Socket>[];
      for (int i = 0; i < lingerSlots + extra; i++) {
        Socket s = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        s.listen((List<int> _) {}, onError: (Object _) {});
        clients.add(s);
      }
      // every client is accepted first, so a backlog can not look like a
      // close
      Stopwatch t = Stopwatch()..start();
      while (server.connectionsInfo().total < lingerSlots + extra &&
          t.elapsedMilliseconds < 3000) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      // all bad heads at once, so no linger ends (2 s) before the last
      // answer: each gets a 400, then the server lingers or closes
      List<int> bad = latin1.encode(
        'GET / HTTP/1.1\r\nHost: a\r\nBad Header: x\r\n\r\n',
      );
      for (Socket s in clients) {
        s.add(bad);
      }
      // a lingering connection stays in the server; a closed one leaves
      t.reset();
      while (server.connectionsInfo().total > lingerSlots &&
          t.elapsedMilliseconds < 1500) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(server.connectionsInfo().total, lingerSlots);
      expect(server.lingering, lingerSlots);
      for (Socket s in clients) {
        s.destroy();
      }
      // the client close ends each linger, and the count goes back to 0
      t.reset();
      while (server.lingering > 0 && t.elapsedMilliseconds < 5000) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(server.lingering, 0);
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
        // a body over 1 MiB streams, so the handler runs before it ends
        await _bigLimit(4 << 20);
        Socket s = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        Future<List<int>> got = s.fold<List<int>>(
          <int>[],
          (List<int> x, List<int> y) => x..addAll(y),
        );
        s.write(
          'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 2000000\r\n\r\n',
        );
        s.add(Uint8List(1000000));
        await s.flush();
        await started.future;
        Future<void> closed = server.close();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        s.add(Uint8List(1000000));
        await s.flush();
        String out = latin1.decode(
          await got.timeout(const Duration(seconds: 5)),
        );
        s.destroy();
        await closed.timeout(const Duration(seconds: 5));
        expect(out, endsWith('2000000'));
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

/// In a new isolate: a server that listens in a zone with only zoneValues,
/// a connection whose serving throws, then one good request.
Future<String> _bugInValuesZone() async {
  DoxHttpServer own = await DoxHttpServer.bind(
    0,
    address: InternetAddress.loopbackIPv4,
  );
  runZoned(() {
    own.listen((HttpRequest req) {
      req.response.write('ok');
      req.response.close();
    });
  }, zoneValues: <Object, Object>{#test: 1});
  Socket bad = await Socket.connect(InternetAddress.loopbackIPv4, own.port);
  unawaited(bad.done.then<void>((Object? _) {}, onError: (Object _) {}));
  int badPort = bad.port;
  Connection.testHook = (Connection conn) {
    if (conn.remotePort == badPort) throw StateError('a bug');
  };
  bad.write('GET / HTTP/1.1\r\nHost: a\r\n\r\n');
  await bad.drain<void>().catchError((Object _) {});
  bad.destroy();
  Connection.testHook = null;
  Socket good = await Socket.connect(InternetAddress.loopbackIPv4, own.port);
  good.write('GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n');
  List<int> got = await good.fold<List<int>>(
    <int>[],
    (List<int> a, List<int> b) => a..addAll(b),
  );
  good.destroy();
  await own.close(force: true);
  return latin1.decode(got);
}
