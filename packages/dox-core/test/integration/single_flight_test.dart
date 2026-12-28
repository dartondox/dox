import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/testing.dart';
import 'package:http2/http2.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';

/// how many times each controller ran
Map<String, int> runs = <String, int>{};

int ran(String name) => runs[name] = (runs[name] ?? 0) + 1;

/// how many requests came to the route
int arrived = 0;

Completer<void> gate = Completer<void>();
Completer<void> secondGate = Completer<void>();
int failWith = 0;

class QuietHandler extends ExceptionHandler {
  static final List<Object> reported = <Object>[];

  @override
  void report(Object error, StackTrace stackTrace) => reported.add(error);
}

class FakeAuth implements IAuth {
  FakeAuth(this._id);

  final String? _id;

  String? id() => _id;

  @override
  bool isLoggedIn() => true;
  @override
  T? user<T>() => null;
  @override
  Map<String, dynamic>? toJson() => null;
  @override
  Future<void> verifyToken(IDoxRequest req) async {}
}

/// counts the request, and logs in with the `X-Login` header
class Arrive implements IDoxMiddleware {
  @override
  Object? handle(IDoxRequest req) {
    arrived++;
    String? login = (req as DoxRequest).header('x-login');
    if (login == 'blocked') abort(401);
    if (login != null) req.auth = FakeAuth(login.isEmpty ? null : login);
    return req;
  }
}

/// changes the value of the answer
class Envelope implements IDoxNextMiddleware {
  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    DoxResponse res = await next();
    return res.content(<String, Object?>{
      ...res.getContent() as Map<String, Object?>,
      'more': true,
    });
  }
}

class Post {
  Map<String, Object?> toJson() {
    ran('toJson');
    return <String, Object?>{'id': 1};
  }
}

/// checks the type of the answer
class PostHandler extends ResponseHandlerInterface {
  const PostHandler();

  @override
  DoxResponse handle(DoxResponse res) {
    Object? content = res.getContent();
    if (content is! Post) return res;
    return res.content(<String, Object?>{'data': content});
  }
}

String? userOf(DoxRequest req) => req.header('x-user');

/// waits for the gate, then answers with the number of the run
Future<String> _slow(String name) async {
  int run = ran(name);
  await gate.future;
  return 'run $run';
}

Future<String> slow(DoxRequest req) => _slow('slow');

class TestRouter extends Router {
  @override
  List<dynamic> get middleware => <dynamic>[Arrive()];

  @override
  void register() {
    Route.get('/slow', slow).singleFlight();
    Route.get('/public', slow).singleFlight(sameForEveryone: true);
    Route.get('/user', slow).singleFlight(user: userOf);
    Route.get('/headers', <dynamic>[
      SingleFlight(headers: <String>['Accept-Language']),
      slow,
    ]);
    Route.get('/abilities', (DoxRequest req) async {
      ran('abilities');
      String? token = req.header('authorization');
      await gate.future;
      return token == 'full' ? 'secret' : 'limited';
    }).singleFlight();
    Route.get('/page', (DoxRequest req) async {
      ran('page');
      await gate.future;
      String? part = req.header('x-inertia-partial-data');
      if (req.header('x-inertia') != null) {
        return response(<String, Object?>{'part': part})
            .header('Vary', 'X-Inertia');
      }
      if (req.expectsJson()) return <String, String>{'is': 'json'};
      return response('<p>page</p>').header('Vary', 'X-Inertia');
    }).singleFlight();
    Route.get('/vary', (DoxRequest req) async {
      ran('vary');
      String text = 'for ${req.header('accept-language')}';
      await gate.future;
      return response(text)
          .header('Vary', <String>['X-Other, accept-language']);
    }).singleFlight();
    Route.get('/raw-vary', (DoxRequest req) async {
      ran('raw-vary');
      String text = 'for ${req.header('accept-language')}';
      await gate.future;
      req.httpRequest.response.headers.add('Vary', 'Accept-Language');
      return text;
    }).singleFlight();
    Route.get('/vary-all', (DoxRequest req) async {
      String text = await _slow('vary-all');
      return response(text).header('Vary', '*');
    }).singleFlight();
    Route.get('/etag', <dynamic>[
      const ETag(),
      (DoxRequest req) async {
        ran('etag');
        await gate.future;
        return <String, Object>{'n': 'é', 'price': 1.0};
      },
    ]).singleFlight();
    Route.get('/changed', <dynamic>[
      Envelope(),
      (DoxRequest req) async {
        ran('changed');
        await gate.future;
        return <String, Object>{'a': 1};
      },
    ]).singleFlight();
    Route.get('/post', (DoxRequest req) async {
      ran('post');
      await gate.future;
      return Post();
    }).singleFlight();
    Route.get('/status', (DoxRequest req) async {
      String text = await _slow('status');
      return response(text).statusCode(int.parse('${req.input('code')}'));
    }).singleFlight();
    Route.get('/newer', (DoxRequest req) async {
      int run = ran('newer');
      await (run == 1 ? gate : secondGate).future;
      return 'run $run';
    }).singleFlight().timeout(const Duration(seconds: 1));
    Route.get('/cap', slow).singleFlight(maxWaiting: 2);
    Route.get('/json', (DoxRequest req) async {
      int run = ran('json');
      await gate.future;
      return response(<String, Object?>{'run': run, 'price': 1.5, 'n': 'é'})
          .statusCode(203)
          .header('X-Report', 'a');
    }).singleFlight();
    Route.get('/cookie', (DoxRequest req) async {
      String text = await _slow('cookie');
      return response(text).cookie(DoxCookie('cart', text));
    }).singleFlight();
    Route.get('/not-modified', (DoxRequest req) async {
      await _slow('not-modified');
      return response().statusCode(304);
    }).singleFlight();
    Route.get('/stream', (DoxRequest req) async {
      String text = await _slow('stream');
      return Stream<List<int>>.value(text.codeUnits);
    }).singleFlight();
    Route.get('/fails', (DoxRequest req) async {
      int run = ran('fails');
      await gate.future;
      return switch (failWith) {
        0 => throw StateError('broken'),
        1 => response('down $run').statusCode(503),
        2 => abort(404, 'gone'),
        _ => response(<String, Object>{'bad': Object()}),
      };
    }).singleFlight();
    Route.get('/hangs', (DoxRequest req) async {
      int run = ran('hangs');
      if (run == 1) await gate.future;
      return 'run $run';
    }).singleFlight(maxWait: const Duration(milliseconds: 300));
    Route.get('/timeout', (DoxRequest req) async {
      int run = ran('timeout');
      if (run == 1) await gate.future;
      return 'run $run';
    }).singleFlight().timeout(const Duration(milliseconds: 300));
    Route.get('/all-timeout', slow)
        .singleFlight(maxWait: const Duration(milliseconds: 600))
        .timeout(const Duration(milliseconds: 200));
  }
}

bool anyMethod(HttpRequest req) => true;

void main() {
  late DoxTestClient client;

  AppConfig config() => AppConfig(
    appKey: testAppKey,
    routers: <Router>[TestRouter()],
    exceptionHandler: QuietHandler(),
    // a list: each answer has `Vary: Origin`
    cors: const CORSConfig(
      origin: <String>['https://a.example', 'https://b.example'],
    ),
  );

  setUpAll(() async => client = await DoxTestClient.start(config()));

  tearDownAll(() => client.close());

  setUp(() {
    runs.clear();
    arrived = 0;
    gate = Completer<void>();
    secondGate = Completer<void>();
    failWith = 0;
    QuietHandler.reported.clear();
  });

  /// wait until [count] requests are in the route
  Future<void> inFlight(int count) async {
    Stopwatch watch = Stopwatch()..start();
    while (arrived < count && watch.elapsed < const Duration(seconds: 20)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(arrived, count);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  /// Send one request for each item of [headers], open the gate when all
  /// are in the route, and give the answers.
  Future<List<TestResponse>> together(
    String path,
    List<Map<String, String>> headers,
  ) async {
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      for (Map<String, String> h in headers) client.get(path, headers: h),
    ];
    await inFlight(headers.length);
    gate.complete();
    return Future.wait(sent);
  }

  List<Map<String, String>> same(int count) =>
      List<Map<String, String>>.filled(count, const <String, String>{});

  test('requests at the same time run one time, with equal answers', () async {
    List<TestResponse> all = await together('/json', same(20));
    expect(runs['json'], 1);
    for (TestResponse res in all) {
      res
          .expectStatus(203)
          .expectHeader('x-report', 'a')
          .expectHeader('content-type', all.first.header('content-type'));
      expect(res.bodyBytes, all.first.bodyBytes);
    }
    // nothing is kept
    TestResponse later = await client.get('/json');
    expect(later.body, contains('"run":2'));
  });

  test('text answers', () async {
    List<TestResponse> all = await together('/slow', same(3));
    for (TestResponse res in all) {
      res
          .expectBody('run 1')
          .expectHeader('content-type', all.first.header('content-type'));
    }
    expect(runs['slow'], 1);
  });

  test('another path, query or method is another run', () async {
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      client.get('/slow?a=1'),
      client.get('/slow?a=1'),
      client.get('/slow?a=2'),
    ];
    HttpClient http = HttpClient();
    Future<HttpClientResponse> head = http
        .openUrl('HEAD', client.baseUri.resolve('/slow?a=1'))
        .then((HttpClientRequest req) => req.close());
    await inFlight(4);
    expect(runs['slow'], 3);
    gate.complete();
    List<TestResponse> all = await Future.wait(sent);
    expect(all[0].body, all[1].body);
    expect(all[2].body, isNot(all[0].body));
    expect((await head).statusCode, 200);
    http.close();
  });

  test('two users never share an answer', () async {
    List<TestResponse> all = await together('/slow', <Map<String, String>>[
      <String, String>{'X-Login': '1', 'Authorization': 'a'},
      // another token of the same user can have other abilities
      <String, String>{'X-Login': '1', 'Authorization': 'b'},
      <String, String>{'X-Login': '2'},
      <String, String>{},
      <String, String>{'Authorization': 'a'},
      <String, String>{'Cookie': 'a=1'},
      <String, String>{'X-Api-Key': 'a'},
      <String, String>{'Host': 'other.example'},
      <String, String>{'X-Login': '1', 'Authorization': 'a'},
    ]);
    expect(runs['slow'], 8);
    expect(all[0].body, all[8].body);
    expect(all.map((TestResponse r) => r.body).toSet(), hasLength(8));
  });

  test('two tokens of one user: never the answer of the other', () async {
    List<TestResponse> all = await together('/abilities', <Map<String, String>>[
      <String, String>{'X-Login': '1', 'Authorization': 'full'},
      <String, String>{'X-Login': '1', 'Authorization': 'limited'},
    ]);
    all[0].expectBody('secret');
    all[1].expectBody('limited');
  });

  test('a page load never gets the JSON of Inertia or of an API', () async {
    const Map<String, String> html = <String, String>{'Accept': 'text/html'};
    List<TestResponse> all = await together('/page', <Map<String, String>>[
      <String, String>{'X-Inertia': 'true', 'X-Inertia-Partial-Data': 'a'},
      <String, String>{'X-Inertia': 'true', 'X-Inertia-Partial-Data': 'b'},
      html,
      <String, String>{'Accept': 'application/json'},
      html,
    ]);
    all[0].expectBody('{"part":"a"}');
    all[1].expectBody('{"part":"b"}');
    all[2].expectBody('<p>page</p>');
    all[3].expectBody('{"is":"json"}');
    all[4].expectBody('<p>page</p>');
    expect(runs['page'], 4);
  });

  test('Vary: shared only when those headers are the same', () async {
    for (String name in <String>['vary', 'raw-vary']) {
      arrived = 0;
      gate = Completer<void>();
      List<TestResponse> all = await together('/$name', <Map<String, String>>[
        <String, String>{'Accept-Language': 'en'},
        <String, String>{'Accept-Language': 'th'},
        <String, String>{'Accept-Language': 'en'},
      ]);
      all[0].expectBody('for en');
      all[1].expectBody('for th');
      all[2].expectBody('for en');
      expect(runs[name], 2, reason: name);
    }
  });

  test('the Vary: Origin of CORS does not stop the merge', () async {
    List<TestResponse> all = await together('/slow', <Map<String, String>>[
      <String, String>{'Origin': 'https://a.example'},
      <String, String>{'Origin': 'https://b.example'},
    ]);
    expect(runs['slow'], 1);
    all[0]
        .expectHeader('vary', 'Origin')
        .expectHeader('access-control-allow-origin', 'https://a.example');
    all[1]
        .expectBody('run 1')
        .expectHeader('access-control-allow-origin', 'https://b.example');
  });

  test('a 206 or a 412 is not shared', () async {
    for (int code in <int>[206, 412]) {
      arrived = 0;
      runs.clear();
      gate = Completer<void>();
      for (TestResponse res in await together('/status?code=$code', same(3))) {
        res.expectStatus(code);
      }
      expect(runs['status'], 3);
    }
  });

  test('a model answer is encoded one time for all that wait', () async {
    for (TestResponse res in await together('/post', same(4))) {
      res.expectBody('{"id":1}');
    }
    expect(runs['post'], 1);
    // for the first request, and for the shared bytes
    expect(runs['toJson'], 2);
  });

  test('an old run does not remove a newer one', () async {
    (await client.get('/newer')).expectStatus(503);
    Future<TestResponse> second = client.get('/newer');
    await inFlight(2);
    // the first run ends now
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    Future<TestResponse> third = client.get('/newer');
    await inFlight(3);
    secondGate.complete();
    (await second).expectBody('run 2');
    (await third).expectBody('run 2');
    expect(runs['newer'], 2);
  });

  test('ETag and If-None-Match for a waiting request', () async {
    gate.complete();
    String tag = (await client.get('/etag')).header('etag')!;
    gate = Completer<void>();
    arrived = 0;
    runs.clear();
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      client.get('/etag'),
      client.get('/etag'),
      client.get('/etag', headers: <String, String>{'If-None-Match': tag}),
    ];
    await inFlight(3);
    gate.complete();
    List<TestResponse> all = await Future.wait(sent);
    all[0].expectStatus(200).expectHeader('etag', tag);
    all[1].expectStatus(200).expectHeader('etag', tag);
    expect(all[1].bodyBytes, all[0].bodyBytes);
    all[2].expectStatus(304).expectHeader('etag', tag).expectBody('');
    expect(runs['etag'], 1);
  });

  test('a middleware can change the value of a shared answer', () async {
    for (TestResponse res in await together('/changed', same(4))) {
      res.expectBody('{"a":1,"more":true}');
    }
    expect(runs['changed'], 1);
  });

  test('a login with no id is an error', () async {
    (await client.get(
      '/slow',
      headers: <String, String>{'X-Login': ''},
    )).expectStatus(500);
    expect(runs['slow'], isNull);
    expect('${QuietHandler.reported.single}', contains('.singleFlight()'));
  });

  test('sameForEveryone merges users, after auth', () async {
    List<TestResponse> all = await together('/public', <Map<String, String>>[
      <String, String>{'X-Login': '1'},
      <String, String>{'X-Login': '2', 'Authorization': 'b'},
      <String, String>{'Cookie': 'a=1'},
      <String, String>{'X-Login': 'blocked'},
    ]);
    expect(runs['slow'], 1);
    all[1].expectBody('run 1');
    all[2].expectBody('run 1');
    all[3].expectStatus(401);
  });

  test('user: and headers:', () async {
    await together('/user', <Map<String, String>>[
      <String, String>{'X-User': '1', 'Cookie': 'a=1'},
      <String, String>{'X-User': '1'},
      <String, String>{'X-User': '2'},
    ]);
    expect(runs['slow'], 2);
    arrived = 0;
    runs.clear();
    gate = Completer<void>();
    await together('/headers', <Map<String, String>>[
      <String, String>{'Accept-Language': 'en'},
      <String, String>{'Accept-Language': 'en'},
      <String, String>{'Accept-Language': 'th'},
    ]);
    expect(runs['slow'], 2);
  });

  test('an error or a 5xx goes to all, and is reported one time', () async {
    for ((int, int, int) c in <(int, int, int)>[
      (0, 500, 1),
      (1, 503, 0),
      (2, 404, 0),
    ]) {
      failWith = c.$1;
      runs.clear();
      arrived = 0;
      gate = Completer<void>();
      QuietHandler.reported.clear();
      List<TestResponse> all = await together('/fails', same(5));
      expect(runs['fails'], 1);
      expect(QuietHandler.reported, hasLength(c.$3));
      for (TestResponse res in all) {
        res
            .expectStatus(c.$2)
            .expectBody(all.first.body)
            .expectHeader('content-type', all.first.header('content-type'));
      }
    }
  });

  test('an answer that is not JSON is a 500 for each request', () async {
    failWith = 3;
    for (TestResponse res in await together('/fails', same(3))) {
      res.expectStatus(500);
    }
    expect(runs['fails'], 3);
  });

  test('an answer that can not be shared: each request runs', () async {
    for (String name in <String>[
      'stream',
      'cookie',
      'not-modified',
      'vary-all',
    ]) {
      arrived = 0;
      gate = Completer<void>();
      List<TestResponse> all = await together('/$name', same(3));
      expect(runs[name], 3, reason: name);
      if (name == 'not-modified') continue;
      expect(all.map((TestResponse r) => r.body).toSet(), hasLength(3));
    }
  });

  test('a request with a body is not merged', () async {
    Future<int> send() async {
      HttpClient http = HttpClient();
      HttpClientRequest req = await http.openUrl(
        'GET',
        client.baseUri.resolve('/slow'),
      );
      req.contentLength = 2;
      req.write('{}');
      HttpClientResponse res = await req.close();
      await res.drain<void>();
      http.close();
      return res.statusCode;
    }

    List<Future<int>> sent = <Future<int>>[send(), send()];
    await inFlight(2);
    expect(runs['slow'], 2);
    gate.complete();
    expect(await Future.wait(sent), <int>[200, 200]);
  });

  test('over maxWaiting a request runs itself', () async {
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      for (int i = 0; i < 5; i++) client.get('/cap'),
    ];
    await inFlight(5);
    // one run with two that wait, and two over the limit
    expect(runs['slow'], 3);
    gate.complete();
    await Future.wait(sent);
    expect(runs['slow'], 3);
  });

  test('after maxWait the waiting requests run themselves', () async {
    Future<TestResponse> first = client.get('/hangs');
    await inFlight(1);
    (await client.get('/hangs')).expectBody('run 2');
    // the first one still runs, and does not block a new request
    (await client.get('/hangs')).expectBody('run 3');
    gate.complete();
    (await first).expectBody('run 1');
  });

  test('after a timeout of the first request a new one runs', () async {
    (await client.get('/timeout')).expectStatus(503);
    (await client.get('/timeout')).expectStatus(200).expectBody('run 2');
  });

  test(
    'a waiting request has its own timeout, and does no work after',
    () async {
      Future<TestResponse> first = client.get('/all-timeout');
      await inFlight(1);
      Future<TestResponse> second = client.get('/all-timeout');
      (await first).expectStatus(503);
      (await second).expectStatus(503);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(runs['slow'], 1);
      gate.complete();
    },
  );

  test('refuses options that can not work', () {
    expect(() => SingleFlight(maxWaiting: 0), throwsArgumentError);
    expect(() => SingleFlight(maxWait: Duration.zero), throwsArgumentError);
    expect(
      () => SingleFlight(sameForEveryone: true, user: userOf),
      throwsArgumentError,
    );
  });

  group('own server', () {
    setUpAll(() => client.close());
    setUp(() => Route().setRoutes(<RouteData>[]));
    tearDown(() async {
      await Dox().server.close();
      Route().setRoutes(<RouteData>[]);
      Route().fallbacks.clear();
    });

    Future<void> start({int isolates = 1, ResponseHandlerInterface? handler}) =>
        startHttpServer(
          AppConfig(
            appKey: testAppKey,
            serverPort: 0,
            totalIsolate: isolates,
            responseHandler: handler,
            http2: !onDartIo,
          ),
        );

    test('the start fails for another method, or two on one route', () async {
      Route.post('/pay', slow).singleFlight();
      await expectLater(
        start(),
        throwsA(
          isA<StateError>().having(
            (StateError e) => e.message,
            'message',
            allOf(contains('POST /pay'), contains('GET routes only')),
          ),
        ),
      );
      Route().setRoutes(<RouteData>[]);
      Route.get('/twice', slow).singleFlight().singleFlight();
      await expectLater(
        start(),
        throwsA(
          isA<StateError>().having(
            (StateError e) => e.message,
            'message',
            contains('2 times'),
          ),
        ),
      );
    });

    test('a POST to a fallback always runs', () async {
      Route.fallback(<dynamic>[Arrive(), slow], when: anyMethod).singleFlight();
      await start();
      DoxTestClient own = DoxTestClient(
        Uri.parse('http://127.0.0.1:${Dox().server.httpServer.port}'),
      );
      List<Future<TestResponse>> sent = <Future<TestResponse>>[
        own.post('/x'),
        own.post('/x'),
      ];
      await inFlight(2);
      expect(runs['slow'], 2);
      gate.complete();
      await Future.wait(sent);
      await own.close();
    });

    test('a responseHandler sees the same type for each request', () async {
      Route.get('/post', <dynamic>[
        Arrive(),
        (DoxRequest req) async {
          ran('post');
          await gate.future;
          return Post();
        },
      ]).singleFlight();
      await start(handler: const PostHandler());
      DoxTestClient own = DoxTestClient(
        Uri.parse('http://127.0.0.1:${Dox().server.httpServer.port}'),
      );
      List<Future<TestResponse>> sent = <Future<TestResponse>>[
        for (int i = 0; i < 4; i++) own.get('/post'),
      ];
      await inFlight(4);
      gate.complete();
      for (TestResponse res in await Future.wait(sent)) {
        res.expectBody('{"data":{"id":1}}');
      }
      expect(runs['post'], 1);
      await own.close();
    });

    test('the route works in more than one isolate', () async {
      Route.get(
        '/isolates',
        (DoxRequest req) => 'ok',
      ).singleFlight(user: userOf);
      await start(isolates: 3);
      Uri url = Uri.parse(
        'http://127.0.0.1:${Dox().server.httpServer.port}/isolates',
      );
      Future<int> get() async {
        HttpClient http = HttpClient();
        HttpClientResponse res = await (await http.getUrl(url)).close();
        await res.drain<void>();
        http.close();
        return res.statusCode;
      }

      List<int> all = await Future.wait(<Future<int>>[
        for (int i = 0; i < 30; i++) get(),
      ]);
      expect(all.toSet(), <int>{200});
      DoxIsolate().killAll();
    });

    test(
      'HTTP/2 requests are merged',
      skip: skipOnDartIo('http2 is set on the server in the binder'),
      () async {
        Route.get('/h2', <dynamic>[Arrive(), slow]).singleFlight();
        await start();
        Socket socket = await Socket.connect(
          '127.0.0.1',
          Dox().server.httpServer.port,
        );
        ClientTransportConnection c = ClientTransportConnection.viaSocket(
          socket,
        );
        Future<String> get() async {
          ClientTransportStream s = c.makeRequest(<Header>[
            Header.ascii(':method', 'GET'),
            Header.ascii(':scheme', 'http'),
            Header.ascii(':path', '/h2'),
            Header.ascii(':authority', 'localhost'),
          ], endStream: true);
          List<int> body = <int>[];
          await for (StreamMessage m in s.incomingMessages) {
            if (m is DataStreamMessage) body.addAll(m.bytes);
          }
          return utf8.decode(body);
        }

        List<Future<String>> sent = <Future<String>>[get(), get(), get()];
        await inFlight(3);
        gate.complete();
        expect(await Future.wait(sent), <String>['run 1', 'run 1', 'run 1']);
        expect(runs['slow'], 1);
        await c.terminate();
        socket.destroy();
      },
    );
  });
}
