import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' show Hmac, sha256;
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';

import '../utils/test_app_key.dart';

const String oldKey = 'old-key-old-key-old-key-old-key!';

/// what the error reports saw
List<String?> reportedIds = <String?>[];
List<Object> reportedErrors = <Object>[];

/// counts how many times it is encoded
class CountedModel {
  static int encoded = 0;

  Map<String, Object?> toJson() {
    encoded++;
    return <String, Object?>{'id': 1};
  }
}

/// only reads the content of the answer
class ContentReader implements IDoxNextMiddleware {
  static Object? last;

  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    DoxResponse res = await next();
    last = res.getContent();
    return res;
  }
}

class RecordingHandler extends ExceptionHandler {
  const RecordingHandler();

  @override
  void report(Object error, StackTrace stackTrace) {
    reportedIds.add(ExceptionHandler.requestId);
    reportedErrors.add(error);
  }
}

/// what the terminate steps saw
List<String> terminated = <String>[];

class Track implements IDoxMiddleware, IDoxTerminableMiddleware {
  @override
  dynamic handle(IDoxRequest req) {
    terminated.add('handle');
    return req;
  }

  @override
  void terminate(DoxRequest req, DoxResponse res) {
    terminated.add('terminate ${req.uri.path} ${res.status}');
  }
}

/// a terminate-only middleware, with no handle step
class OnlyEnd implements IDoxTerminableMiddleware {
  @override
  Future<void> terminate(DoxRequest req, DoxResponse res) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    terminated.add('only end');
  }
}

/// the first read of the ip, after the connection closed
class LateIp implements IDoxTerminableMiddleware {
  @override
  Future<void> terminate(DoxRequest req, DoxResponse res) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    terminated.add('ip ${req.ip()}');
  }
}

class Broken implements IDoxTerminableMiddleware {
  @override
  void terminate(DoxRequest req, DoxResponse res) {
    throw StateError('terminate broke');
  }
}

bool lateDone = false;

Map<String, dynamic>? logLine;

Map<String, dynamic> keepLine(Map<String, dynamic> line) => logLine = line;

class CoreRouter extends Router {
  @override
  void register() {
    // request id
    Route.get('/id', <dynamic>[
      const RequestId(),
      (DoxRequest req) => req.requestId,
    ]);
    Route.get('/id-strict', <dynamic>[
      const RequestId(trustClient: false),
      (DoxRequest req) => req.requestId,
    ]);
    Route.get('/id-error', <dynamic>[
      const RequestId(),
      (DoxRequest req) => throw StateError('boom'),
    ]);
    Route.get('/no-id', (DoxRequest req) => '${req.requestId}');
    Route.get('/id-log', <dynamic>[
      const RequestId(),
      LogMiddleware(enabled: true, filter: keepLine),
      (DoxRequest req) => 'logged',
    ]);

    // etag
    Route.get('/etag/text', <dynamic>[const ETag(), (DoxRequest req) => 'hi']);
    Route.get('/etag/bytes', <dynamic>[
      const ETag(),
      (DoxRequest req) => response().contentBytes(utf8.encode(_mixed)),
    ]);
    Route.get('/etag/mixed', <dynamic>[
      const ETag(),
      (DoxRequest req) => _mixed,
    ]);
    Route.get(
      '/bytes/plain',
      (DoxRequest req) => response().contentBytes(utf8.encode(_mixed)),
    );
    Route.get('/bytes/replaced', <dynamic>[
      _appendBang,
      (DoxRequest req) => response().contentBytes(utf8.encode(_mixed)),
    ]);
    Route.get('/etag/json', <dynamic>[
      const ETag(),
      (DoxRequest req) => <String, dynamic>{
        'a': 1,
        'b': <int>[1, 2],
      },
    ]);
    Route.get('/etag/read', <dynamic>[
      ContentReader(),
      const ETag(),
      (DoxRequest req) => CountedModel(),
    ]);
    Route.get('/etag/own', <dynamic>[
      const ETag(),
      (DoxRequest req) => response('x').header('ETag', '"mine"'),
    ]);
    Route.get('/etag/no-store', <dynamic>[
      const ETag(),
      (DoxRequest req) => response('x').header('Cache-Control', 'no-store'),
    ]);
    Route.get('/etag/created', <dynamic>[
      const ETag(),
      (DoxRequest req) => response('x').statusCode(201),
    ]);
    Route.get('/etag/stream', <dynamic>[
      const ETag(),
      (DoxRequest req) => Stream<List<int>>.value(<int>[104, 105]),
    ]);
    Route.post('/etag/post', <dynamic>[
      const ETag(),
      (DoxRequest req) => 'posted',
    ]);

    // signed urls
    Route.get('/signed/{id}', <dynamic>[
      const ValidateSignature(),
      (DoxRequest req) => 'ok ${req.param['id']}',
    ]).name('signed');
    Route.get('/signed-rel/{id}', <dynamic>[
      const ValidateSignature(absolute: false),
      (DoxRequest req) => 'ok ${req.param['id']}',
    ]).name('signed.rel');

    // timeout
    Route.get('/slow', (DoxRequest req) async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      lateDone = true;
      return 'late';
    }).timeout(const Duration(milliseconds: 50));
    Route.get('/slow-throw', <dynamic>[
      const RequestTimeout(Duration(milliseconds: 50)),
      (DoxRequest req) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        throw StateError('too late');
      },
    ]);
    Route.get(
      '/fast',
      (DoxRequest req) => 'fast',
    ).timeout(const Duration(seconds: 5));

    // terminate
    Route.get('/end', <dynamic>[Track(), (DoxRequest req) => 'ended']);
    Route.get('/end-only', <dynamic>[OnlyEnd(), (DoxRequest req) => 'only']);
    Route.get('/end-ip', <dynamic>[LateIp(), (DoxRequest req) => 'ip']);
    Route.get('/end-error', <dynamic>[
      Track(),
      (DoxRequest req) => throw NotFoundHttpException(),
    ]);
    Route.get('/end-broken', <dynamic>[
      Broken(),
      Track(),
      (DoxRequest req) => 'still ok',
    ]);
  }
}

/// wait until [done] is true, at most one second
Future<void> waitFor(bool Function() done) async {
  for (int i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// text with ASCII, 2, 3 and 4 byte characters, and HTML to escape
const String _mixed =
    '<p>Tom & "Ann" \u2014 caf\u00E9 \u65E5\u672C \u{1F600}</p>';

/// a middleware that reads the text of the answer and adds `!`
Future<DoxResponse> _appendBang(DoxRequest req, Next next) async {
  DoxResponse res = await next();
  return res.content('${res.getContent()}!');
}

void main() {
  late DoxTestClient client;

  setUpAll(() async {
    client = await DoxTestClient.start(
      AppConfig(
        appKey: testAppKey,
        previousKeys: <String>[oldKey],
        routers: <Router>[CoreRouter()],
        exceptionHandler: const RecordingHandler(),
        logger: const LoggerConfig(enabled: true),
      ),
    );
  });

  tearDownAll(() async {
    await client.close();
  });

  setUp(() {
    reportedIds.clear();
    reportedErrors.clear();
    terminated.clear();
  });

  group('RequestId', () {
    test('makes a new id', () async {
      TestResponse res = (await client.get('/id')).expectStatus(200);
      String id = res.header('x-request-id')!;
      expect(id, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(res.body, id);
    });

    test('keeps a safe id from the client', () async {
      (await client.get(
        '/id',
        headers: <String, String>{'X-Request-Id': 'abc-123.x_y'},
      )).expectHeader('x-request-id', 'abc-123.x_y').expectBody('abc-123.x_y');
    });

    test('makes a new id for an unsafe or long one', () async {
      for (String bad in <String>['a b', 'a"b', 'x' * 129]) {
        TestResponse res = await client.get(
          '/id',
          headers: <String, String>{'X-Request-Id': bad},
        );
        expect(res.header('x-request-id'), matches(RegExp(r'^[0-9a-f]{32}$')));
      }
    });

    test('trustClient: false always makes a new id', () async {
      TestResponse res = await client.get(
        '/id-strict',
        headers: <String, String>{'X-Request-Id': 'mine'},
      );
      expect(res.header('x-request-id'), isNot('mine'));
    });

    test('the error report has the id', () async {
      (await client.get(
        '/id-error',
        headers: <String, String>{'X-Request-Id': 'err-1'},
      )).expectStatus(500).expectHeader('x-request-id', 'err-1');
      expect(reportedIds, <String?>['err-1']);
      expect(ExceptionHandler.requestId, isNull);
    });

    test('the log line has the id', () async {
      await client.get(
        '/id-log',
        headers: <String, String>{'X-Request-Id': 'log-1'},
      );
      expect(logLine!['http']['request_id'], 'log-1');
    });

    test('a route without it has no id', () async {
      (await client.get('/no-id'))
          .expectBody('null')
          .expectHeader('x-request-id', isNull);
    });
  });

  group('ETag', () {
    test('a byte body gets the same tag as the same text', () async {
      TestResponse text = (await client.get('/etag/mixed')).expectBody(_mixed);
      TestResponse bytes = (await client.get('/etag/bytes')).expectBody(_mixed);
      expect(bytes.header('etag'), text.header('etag'));
      expect(bytes.header('content-type'), text.header('content-type'));
      (await client.get(
        '/etag/bytes',
        headers: <String, String>{'If-None-Match': text.header('etag')!},
      )).expectStatus(304).expectBody('');
    });

    test('ofUtf8 gives the tag of the decoded text, also for bad bytes', () {
      List<List<int>> cases = <List<int>>[
        <int>[],
        utf8.encode(_mixed),
        utf8.encode('a\u{1F600}b \u00FF \u0800 \uFFFF'),
        <int>[0xFF, 0x41, 0xC0, 0x80, 0xE0, 0x80],
        <int>[0xED, 0xA0, 0x80, 0xF4, 0x90, 0x80, 0x80, 0xF0, 0x9F],
        <int>[0xE2, 0x82, 0x41, 0xC3],
      ];
      for (List<int> bytes in cases) {
        expect(
          ETag.ofUtf8(bytes),
          ETag.of(utf8.decode(bytes, allowMalformed: true).codeUnits),
          reason: '$bytes',
        );
      }
    });

    test('a text answer gets a weak ETag, then 304', () async {
      TestResponse first = (await client.get('/etag/text')).expectBody('hi');
      String tag = first.header('etag')!;
      expect(tag, startsWith('W/"'));
      TestResponse second = await client.get(
        '/etag/text',
        headers: <String, String>{'If-None-Match': tag},
      );
      second.expectStatus(304).expectBody('').expectHeader('etag', tag);
    });

    test('JSON keeps its body and type, and matches a list', () async {
      TestResponse first = await client.get('/etag/json');
      first.expectStatus(200).expectJson(<String, dynamic>{
        'a': 1,
        'b': <int>[1, 2],
      });
      expect(first.header('content-type'), contains('application/json'));
      String tag = first.header('etag')!;
      String strong = tag.substring(2);
      (await client.get(
        '/etag/json',
        headers: <String, String>{'If-None-Match': '"other", $strong'},
      )).expectStatus(304);
      (await client.get(
        '/etag/json',
        headers: <String, String>{'If-None-Match': '"other"'},
      )).expectStatus(200);
      (await client.get(
        '/etag/json',
        headers: <String, String>{'If-None-Match': '*'},
      )).expectStatus(304);
    });

    test('a different body gets a different tag', () {
      expect(ETag.of('a'.codeUnits), isNot(ETag.of('b'.codeUnits)));
      expect(ETag.of('ab'.codeUnits), ETag.of('ab'.codeUnits));
    });

    test(
      'a middleware that reads the content costs no second encode',
      () async {
        CountedModel.encoded = 0;
        TestResponse res = await client.get('/etag/read');
        res.expectBody('{"id":1}');
        expect(res.header('etag'), ETag.of(res.bodyBytes));
        expect(ContentReader.last, isA<CountedModel>());
        expect(CountedModel.encoded, 1);
      },
    );

    test('does not touch own ETag, no-store, 201, streams, POST', () async {
      (await client.get('/etag/own')).expectHeader('etag', '"mine"');
      (await client.get('/etag/no-store')).expectHeader('etag', isNull);
      (await client.get('/etag/created'))
          .expectStatus(201)
          .expectHeader('etag', isNull);
      (await client.get('/etag/stream'))
          .expectBody('hi')
          .expectHeader('etag', isNull);
      (await client.post('/etag/post')).expectHeader('etag', isNull);
    });
  });

  group('signed urls', () {
    String base() => client.baseUri.toString();

    test('a signed url works', () async {
      String url = Route.signedUrl(
        'signed',
        params: <String, Object>{'id': 5},
        query: <String, Object>{'a': 'x y'},
        baseUrl: base(),
      );
      expect(url, startsWith('${base()}/signed/5?a=x+y&signature='));
      (await client.get(url)).expectStatus(200).expectBody('ok 5');
    });

    test('a changed url, no signature or a bad one gives 403', () async {
      String url = Route.signedUrl(
        'signed',
        params: <String, Object>{'id': 5},
        baseUrl: base(),
      );
      (await client.get(url.replaceFirst('/5?', '/6?'))).expectStatus(403);
      (await client.get('/signed/5')).expectStatus(403);
      (await client.get('/signed/5?signature=abc')).expectStatus(403);
      // an escape that is not UTF-8: 403, not 500
      (await client.get('/signed/5?signature=abc&a=%ff')).expectStatus(403);
      (await client.get('$url&extra=1')).expectStatus(403);
    });

    test('an expired url gives 403', () async {
      String good = Route.signedUrl(
        'signed',
        params: <String, Object>{'id': 1},
        expires: const Duration(minutes: 5),
        baseUrl: base(),
      );
      expect(good, contains('expires='));
      (await client.get(good)).expectStatus(200);
      String past = Route.signedUrl(
        'signed',
        params: <String, Object>{'id': 1},
        expires: const Duration(minutes: -1),
        baseUrl: base(),
      );
      (await client.get(past)).expectStatus(403);
    });

    test('another host gives 403 for an absolute url', () async {
      String url = Route.signedUrl(
        'signed',
        params: <String, Object>{'id': 5},
        baseUrl: 'https://example.com',
      );
      String path = url.substring('https://example.com'.length);
      (await client.get(path)).expectStatus(403);
    });

    test('a relative url', () async {
      String url = Route.signedUrl(
        'signed.rel',
        params: <String, Object>{'id': 7},
        absolute: false,
      );
      expect(url, startsWith('/signed-rel/7?signature='));
      (await client.get(url)).expectStatus(200).expectBody('ok 7');
    });

    test('a url signed with a previous key still works', () async {
      String path = '/signed-rel/9';
      String signature = Hmac(
        sha256,
        KeyDerivation.derive(oldKey, KeyDerivation.signedUrl),
      ).convert(path.codeUnits).toString();
      (await client.get('$path?signature=$signature')).expectStatus(200);
    });

    test('an absolute url needs a host', () {
      expect(
        () => Route.signedUrl('signed', params: <String, Object>{'id': 1}),
        throwsArgumentError,
      );
    });
  });

  group('timeout', () {
    test('a slow route gives 503, the late result is dropped', () async {
      lateDone = false;
      (await client.get('/slow'))
          .expectStatus(503)
          .expectJson(<String, dynamic>{
            'code': 'request_timeout',
            'message': 'The request took too long',
          });
      await waitFor(() => lateDone);
      expect(lateDone, isTrue);
      (await client.get('/fast')).expectStatus(200).expectBody('fast');
    });

    test('a late error does not crash the server', () async {
      (await client.get('/slow-throw')).expectStatus(503);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      (await client.get('/fast')).expectStatus(200);
    });
  });

  group('terminate', () {
    test('runs after the answer', () async {
      (await client.get('/end')).expectStatus(200).expectBody('ended');
      await waitFor(() => terminated.length == 2);
      expect(terminated, <String>['handle', 'terminate /end 200']);
    });

    test('a terminate-only middleware does not stop the route', () async {
      (await client.get('/end-only')).expectStatus(200).expectBody('only');
      await waitFor(() => terminated.isNotEmpty);
      expect(terminated, <String>['only end']);
    });

    test('has the ip of a client that is gone', () async {
      HttpClient http = HttpClient();
      HttpClientRequest req = await http.getUrl(
        client.baseUri.resolve('/end-ip'),
      );
      req.persistentConnection = false;
      await (await req.close()).drain<void>();
      http.close(force: true);
      await waitFor(() => terminated.isNotEmpty);
      expect(terminated.single, matches(r'^ip (127\.0\.0\.1|::1)$'));
    }, skip: skipOnDartIo('it forgets the address when the client is gone'));

    test('gets the error status', () async {
      (await client.get('/end-error')).expectStatus(404);
      await waitFor(() => terminated.length == 2);
      expect(terminated.last, 'terminate /end-error 404');
    });

    test('an error is reported and the next one still runs', () async {
      (await client.get('/end-broken'))
          .expectStatus(200)
          .expectBody('still ok');
      await waitFor(() => terminated.length == 2);
      expect(terminated.last, 'terminate /end-broken 200');
      expect(reportedErrors.single, isA<StateError>());
    });
  });

  group('contentBytes', () {
    test('the bytes go out with the type a String body gets', () async {
      TestResponse text = await client.get('/etag/mixed');
      TestResponse res = (await client.get('/bytes/plain')).expectStatus(200);
      res.expectBody(_mixed);
      expect(res.header('content-type'), text.header('content-type'));
      expect(res.header('content-length'), text.header('content-length'));
    });

    test('a middleware reads the text and can replace it', () async {
      (await client.get('/bytes/replaced')).expectBody('$_mixed!');
    });
  });
}
