import 'dart:async';
import 'dart:io';

import 'package:dox_cache/dox_cache.dart' show MemoryDriver;
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

import '../utils/test_app_key.dart';

/// how many times each controller ran
Map<String, int> runs = <String, int>{};

int ran(String name) => runs[name] = (runs[name] ?? 0) + 1;

Completer<void> gate = Completer<void>();
Completer<void> secondGate = Completer<void>();
int failWith = 0;

class FailingPut extends CacheStore {
  FailingPut(super.driver);

  @override
  Future<void> put(String key, Object? value, [Duration? ttl]) async {
    throw StateError('put failed');
  }
}

class QuietHandler extends ExceptionHandler {
  static final List<Object> reported = <Object>[];

  @override
  void report(Object error, StackTrace stackTrace) => reported.add(error);

  /// an own error answer, with no status: the state tells it is an error
  @override
  dynamic render(Object error, HttpRequest request) {
    if (error is FormatException) return <String, String>{'own': 'error'};
    return super.render(error, request);
  }
}

/// a login by the `X-Login` header: `User:5`, `User:` for a login with no
/// id, or `Guest:` for an auth that is not logged in
class FakeAuth implements IAuth {
  FakeAuth(this.model, this._id);

  final Object model;
  final String? _id;

  String? id() => _id;

  @override
  bool isLoggedIn() => model is! Guest;
  @override
  T? user<T>() => model as T;
  @override
  Map<String, dynamic>? toJson() => null;
  @override
  Future<void> verifyToken(IDoxRequest req) async {}
}

/// the own auth class of an app: it has no `id()`
class TokenAuth implements IAuth {
  @override
  bool isLoggedIn() => true;
  @override
  T? user<T>() => null;
  @override
  Map<String, dynamic>? toJson() => null;
  @override
  Future<void> verifyToken(IDoxRequest req) async {}
}

class TokenLogin implements IDoxMiddleware {
  @override
  Object? handle(IDoxRequest req) {
    if ((req as DoxRequest).header('x-token') == null) abort(401);
    return req..auth = TokenAuth();
  }
}

String? tokenOf(DoxRequest req) => req.header('x-token');

class Guest {}

class User {}

class Admin {}

class FakeLogin implements IDoxMiddleware {
  @override
  Object? handle(IDoxRequest req) {
    String? login = (req as DoxRequest).header('x-login');
    if (login == null) return req;
    List<String> parts = login.split(':');
    req.auth = FakeAuth(switch (parts[0]) {
      'Admin' => Admin(),
      'Guest' => Guest(),
      _ => User(),
    }, parts[1].isEmpty ? null : parts[1]);
    return req;
  }
}

String? userOf(DoxRequest req) => req.header('x-user');

class OrderController {
  String index(DoxRequest req) => 'run ${ran('index')}';
  String store(DoxRequest req) => 'run ${ran('store')}';
  String destroy(DoxRequest req) => 'run ${ran('destroy')}';
}

class CountingAuth implements IDoxMiddleware {
  @override
  Object? handle(IDoxRequest req) {
    ran('auth');
    if ((req as DoxRequest).header('x-blocked') != null) abort(401);
    return req;
  }
}

class TestRouter extends Router {
  @override
  void register() {
    Route.any(
      '/orders',
      (DoxRequest req) => response(
        <String, Object?>{'run': ran('orders'), 'price': 1.5, 'name': 'é'},
      ).statusCode(201).header('X-Order', 'a').cookie(DoxCookie('seen', 'yes')),
    ).idempotent();
    Route.post('/text', (DoxRequest req) => 'run ${ran('text')}').idempotent();
    Route.post('/empty', (DoxRequest req) {
      ran('empty');
      return response().statusCode(204);
    }).idempotent();
    Route.post(
      '/required',
      (DoxRequest req) => 'ok',
    ).idempotent(required: true);
    Route.post('/slow', (DoxRequest req) async {
      int run = ran('slow');
      await gate.future;
      return 'run $run';
    }).idempotent();
    Route.post('/claim', (DoxRequest req) async {
      int run = ran('claim');
      if (run == 1) await gate.future;
      return 'run $run';
    }).idempotent(claimTtl: const Duration(milliseconds: 100));
    Route.post(
      '/ttl',
      (DoxRequest req) => 'run ${ran('ttl')}',
    ).idempotent(ttl: const Duration(milliseconds: 100));
    Route.post('/fails', (DoxRequest req) {
      ran('fails');
      return switch (failWith) {
        0 => 'ok',
        1 => throw StateError('broken'),
        2 => throw const FormatException('own answer'),
        3 => response('down').statusCode(503),
        4 => response(<String, Object>{'bad': Object()}),
        5 => abort(422, 'not valid'),
        _ => response('declined').statusCode(402),
      };
    }).idempotent();
    Route.post('/stream', (DoxRequest req) {
      ran('stream');
      return Stream<List<int>>.value('chunk'.codeUnits);
    }).idempotent();
    Route.post('/own', (DoxRequest req) async {
      ran('own');
      req.takeOverResponse();
      req.httpRequest.response.write('own');
      await req.httpRequest.response.close();
    }).idempotent();
    Route.post('/raw', (DoxRequest req) async {
      ran('raw');
      req.httpRequest.response.write('raw');
      await req.httpRequest.response.close();
    }).idempotent();
    Route.post('/void', (DoxRequest req) async {
      ran('void');
      await gate.future;
    }).idempotent().timeout(const Duration(milliseconds: 100));
    Route.post('/login', <dynamic>[
      FakeLogin(),
      (DoxRequest req) => 'run ${ran('login')}',
    ]).idempotent();
    Route.post('/user', <dynamic>[
      FakeLogin(),
      (DoxRequest req) => 'run ${ran('user')}',
    ]).idempotent(user: userOf);
    Route.resource('/resource', OrderController()).idempotent();
    Route.post('/token', <dynamic>[
      TokenLogin(),
      (DoxRequest req) => 'run ${ran('token')}',
    ]).idempotent();
    Route.post('/token-user', <dynamic>[
      TokenLogin(),
      (DoxRequest req) => 'run ${ran('token-user')}',
    ]).idempotent(user: tokenOf);
    Route.post('/session', <dynamic>[
      SessionMiddleware(),
      FakeLogin(),
      (DoxRequest req) {
        int run = ran('session');
        req.session.put('run', run);
        return 'run $run';
      },
    ]).idempotent();
    Route.post('/late-fail', (DoxRequest req) async {
      int run = ran('late-fail');
      if (run == 1) {
        await gate.future;
        throw StateError('late');
      }
      await secondGate.future;
      return 'run $run';
    }).idempotent(claimTtl: const Duration(milliseconds: 700));
    Route.post('/list', <dynamic>[
      CountingAuth(),
      Idempotent(headers: <String>['X-Tenant']),
      (DoxRequest req) => 'run ${ran('list')}',
    ]);
    Route.post('/auth', <dynamic>[
      CountingAuth(),
      (DoxRequest req) => 'run ${ran('authed')}',
    ]).idempotent();
    Route.post('/parsed', <dynamic>[
      (DoxRequest req) {
        req.all();
        return req;
      },
      (DoxRequest req) => 'run ${ran('parsed')}',
    ]).idempotent();
    Route.post(
      '/put-fails',
      (DoxRequest req) => 'run ${ran('put-fails')}',
    ).idempotent(
      claimTtl: const Duration(milliseconds: 200),
      cacheStore: FailingPut(MemoryDriver()),
    );
    Route.post('/timeout', (DoxRequest req) async {
      int run = ran('timeout');
      await gate.future;
      return 'run $run';
    }).idempotent().timeout(const Duration(milliseconds: 100));
  }
}

int _keys = 0;
Map<String, String> newKey([
  Map<String, String> more = const <String, String>{},
]) => <String, String>{'Idempotency-Key': 'key-${_keys++}', ...more};

void main() {
  late DoxTestClient client;

  setUpAll(() async {
    client = await DoxTestClient.start(
      AppConfig(
        appKey: testAppKey,
        routers: <Router>[TestRouter()],
        exceptionHandler: QuietHandler(),
        cache: const CacheConfig(
          defaultStore: 'memory',
          stores: <String, Map<String, dynamic>>{
            'memory': <String, dynamic>{'driver': 'memory'},
          },
        ),
      ),
    );
  });

  tearDownAll(() => client.close());

  setUp(() {
    runs.clear();
    gate = Completer<void>();
    secondGate = Completer<void>();
    failWith = 0;
    QuietHandler.reported.clear();
  });

  test('1. no key: the controller runs each time', () async {
    await client.post('/orders');
    TestResponse res = await client.post('/orders');
    res.expectStatus(201).expectHeader('idempotent-replayed', isNull);
    expect(runs['orders'], 2);
  });

  test('1. required: no key is a 400', () async {
    TestResponse res = await client.post('/required');
    res.expectStatus(400);
    expect(res.body, contains('idempotency_key_missing'));
    (await client.post('/required', headers: newKey())).expectStatus(200);
  });

  test('2 and 3. a retry gets the stored status, headers and body', () async {
    Map<String, String> key = newKey();
    TestResponse first = await client.post(
      '/orders',
      headers: key,
      body: <String, int>{'id': 1},
    );
    TestResponse again = await client.post(
      '/orders',
      headers: key,
      body: <String, int>{'id': 1},
    );
    first.expectStatus(201).expectHeader('idempotent-replayed', isNull);
    again
        .expectStatus(201)
        .expectHeader('idempotent-replayed', 'true')
        .expectHeader('x-order', 'a')
        .expectHeader('content-type', first.header('content-type'));
    expect(again.bodyBytes, first.bodyBytes);
    // encrypted again for each answer, so the texts are not the same
    for (TestResponse res in <TestResponse>[first, again]) {
      expect(DoxCookie.decrypt('seen', res.cookies['seen']!), 'yes');
    }
    expect(runs['orders'], 1);
  });

  test('3. text and empty answers', () async {
    for (String path in <String>['/text', '/empty']) {
      Map<String, String> key = newKey();
      TestResponse first = await client.post(path, headers: key);
      TestResponse again = await client.post(path, headers: key);
      again.expectHeader('idempotent-replayed', 'true');
      again.expectHeader('content-type', first.header('content-type'));
      expect(again.status, first.status);
      expect(again.bodyBytes, first.bodyBytes);
    }
    expect(runs, <String, int>{'text': 1, 'empty': 1});
  });

  test('3. after the ttl the controller runs again', () async {
    Map<String, String> key = newKey();
    await client.post('/ttl', headers: key);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    (await client.post('/ttl', headers: key)).expectBody('run 2');
  });

  test('3. all routes of a resource', () async {
    Map<String, String> key = newKey();
    await client.post('/resource', headers: key);
    (await client.post('/resource', headers: key)).expectBody('run 1');
    key = newKey();
    await client.delete('/resource/1', headers: key);
    (await client.delete('/resource/1', headers: key)).expectBody('run 1');
    expect(runs, <String, int>{'store': 1, 'destroy': 1});
  });

  test('4. two requests at the same time: one runs, one gets 409', () async {
    Map<String, String> key = newKey();
    List<Future<TestResponse>> both = <Future<TestResponse>>[
      client.post('/slow', headers: key),
      client.post('/slow', headers: key),
    ];
    TestResponse refused = await Future.any(both);
    refused.expectStatus(409);
    expect(refused.body, contains('idempotency_key_in_use'));
    gate.complete();
    List<int> codes = <int>[
      for (TestResponse r in await Future.wait(both)) r.status,
    ];
    expect(codes..sort(), <int>[200, 409]);
    expect(runs['slow'], 1);
    (await client.post('/slow', headers: key)).expectBody('run 1');
  });

  test('3. the client leaves while the controller runs, and retries', () async {
    Map<String, String> key = newKey();
    HttpClient http = HttpClient();
    HttpClientRequest req = await http.postUrl(client.baseUri.resolve('/slow'));
    req.headers.set('Idempotency-Key', key.values.single);
    // no body, like the retry
    req.contentLength = 0;
    Future<void> gone = expectLater(req.close(), throwsA(isA<Exception>()));
    while (runs['slow'] == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    http.close(force: true);
    await gone;
    // the server sees the closed connection first
    await Future<void>.delayed(const Duration(milliseconds: 100));
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    (await client.post('/slow', headers: key))
        .expectStatus(200)
        .expectBody('run 1')
        .expectHeader('idempotent-replayed', 'true');
    expect(runs['slow'], 1);
  });

  test('4. a claim ends on its own', () async {
    Map<String, String> key = newKey();
    Future<TestResponse> first = client.post('/claim', headers: key);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    (await client.post('/claim', headers: key)).expectBody('run 2');
    gate.complete();
    (await first).expectBody('run 1');
  });

  test('5. another request with the same key is a 422', () async {
    Map<String, String> key = newKey(<String, String>{
      'Authorization': 'Bearer a',
      'Cookie': 'user=a',
    });
    Map<String, int> body = <String, int>{'id': 1};
    await client.post('/orders?a=1', headers: key, body: body);
    Map<String, String> without(String name) =>
        Map<String, String>.of(key)..remove(name);
    List<TestResponse> others = <TestResponse>[
      await client.put('/orders?a=1', headers: key, body: body),
      await client.post('/orders?a=2', headers: key, body: body),
      await client.post('/text?a=1', headers: key, body: body),
      await client.post(
        '/orders?a=1',
        headers: key,
        body: <String, int>{'id': 2},
      ),
      await client.post('/orders?a=1', headers: key),
      await client.post(
        '/orders?a=1',
        headers: <String, String>{...key, 'Authorization': 'Bearer b'},
        body: body,
      ),
      await client.post(
        '/orders?a=1',
        headers: without('Authorization'),
        body: body,
      ),
      await client.post(
        '/orders?a=1',
        headers: <String, String>{...key, 'Cookie': 'user=b'},
        body: body,
      ),
      await client.post(
        '/orders?a=1',
        headers: <String, String>{...key, 'X-Api-Key': 'b'},
        body: body,
      ),
    ];
    for (TestResponse res in others) {
      res.expectStatus(422);
      expect(res.body, contains('idempotency_key_reused'));
      expect(res.header('x-order'), isNull);
    }
    expect(runs, <String, int>{'orders': 1});
  });

  Future<TestResponse> sendAs(
    String path,
    Map<String, String> key,
    Map<String, String> headers,
  ) => client.post(path, headers: <String, String>{...key, ...headers});

  test('5. a user can retry with a new token and cookie', () async {
    for ((String, String, String) c in <(String, String, String)>[
      ('login', 'X-Login', 'User:5'),
      ('user', 'X-User', '5'),
    ]) {
      Map<String, String> key = newKey(<String, String>{c.$2: c.$3});
      String path = '/${c.$1}';
      await sendAs(path, key, <String, String>{
        'Authorization': 'Bearer old',
        'Cookie': 's=old',
        'X-Api-Key': 'old',
      });
      (await sendAs(path, key, <String, String>{
        'Authorization': 'Bearer new',
        'Cookie': 's=new',
      })).expectStatus(200).expectBody('run 1');
      expect(runs[c.$1], 1);
    }
  });

  test('5. two users with one key: never the answer of the other', () async {
    for ((String, String, List<String>) c in <(String, String, List<String>)>[
      // another id, another guard with the same id, and guests
      ('login', 'X-Login', <String>['User:6', 'Admin:5', 'Guest:', '']),
      ('user', 'X-User', <String>['6', '']),
    ]) {
      Map<String, String> key = newKey(<String, String>{'Cookie': 's=1'});
      String first = c.$1 == 'login' ? 'User:5' : '5';
      await sendAs('/${c.$1}', key, <String, String>{c.$2: first});
      for (String other in c.$3) {
        TestResponse res = await sendAs(
          '/${c.$1}',
          key,
          other.isEmpty ? <String, String>{} : <String, String>{c.$2: other},
        );
        res.expectStatus(422).expectBody(isNot(contains('run')));
      }
      expect(runs[c.$1], 1);
    }
  });

  test('5. user: wins over req.auth, and null is a guest', () async {
    Map<String, String> key = newKey(<String, String>{'X-Login': 'User:5'});
    await sendAs('/user', key, <String, String>{'Cookie': 's=1'});
    (await sendAs('/user', key, <String, String>{
      'Cookie': 's=2',
    })).expectStatus(422);
    (await sendAs('/user', key, <String, String>{
      'Cookie': 's=1',
    })).expectBody('run 1');
  });

  test('5. a guest compares the headers', () async {
    for (String? login in <String?>[null, 'Guest:']) {
      runs.clear();
      Map<String, String> key = newKey(<String, String>{'X-Login': ?login});
      await sendAs('/login', key, <String, String>{'Cookie': 's=1'});
      (await sendAs('/login', key, <String, String>{
        'Cookie': 's=1',
      })).expectBody('run 1');
      for (String name in <String>['Cookie', 'Authorization', 'X-Api-Key']) {
        (await sendAs('/login', key, <String, String>{
          'Cookie': 's=1',
          name: 'other',
        })).expectStatus(422);
      }
      expect(runs['login'], 1);
    }
  });

  test('5. a login with no id is an error, never a guest', () async {
    for ((String, String, String) c in <(String, String, String)>[
      ('/token', 'X-Token', 'alice'),
      ('/login', 'X-Login', 'User:'),
    ]) {
      QuietHandler.reported.clear();
      Map<String, String> key = newKey();
      (await sendAs(c.$1, key, <String, String>{c.$2: c.$3})).expectStatus(500);
      expect(
        QuietHandler.reported.single,
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          allOf(contains('Route POST ${c.$1}'), contains('Set user:')),
        ),
      );
      String cacheKey = 'idempotency:${Hash.sha256(key.values.first)}';
      expect(await Dox().cache.store().has(cacheKey), isFalse);
    }
    expect(runs, isEmpty);
    // with no key there is nothing to compare
    (await client.post(
      '/token',
      headers: <String, String>{'X-Token': 'alice'},
    )).expectBody('run 1');
  });

  test('5. user: for an auth class with no id()', () async {
    Map<String, String> key = newKey();
    Map<String, String> alice = <String, String>{'X-Token': 'alice'};
    await sendAs('/token-user', key, alice);
    (await sendAs('/token-user', key, alice)).expectBody('run 1');
    (await sendAs('/token-user', key, <String, String>{
      'X-Token': 'bob',
    })).expectStatus(422).expectBody(isNot(contains('run')));
    expect(runs['token-user'], 1);
  });

  test('5. a session cookie that the first answer changed', () async {
    DoxTestClient browser = client.withSession();
    await browser.post('/session', headers: newKey());
    Map<String, String> key = newKey(<String, String>{'X-Login': 'User:5'});
    String before = '${browser.cookies}';
    await browser.post('/session', headers: key);
    expect('${browser.cookies}', isNot(before));
    (await browser.post(
      '/session',
      headers: key,
    )).expectBody('run 2').expectHeader('idempotent-replayed', 'true');
  });

  test('5. a header of the app counts too', () async {
    Map<String, String> key = newKey(<String, String>{'X-Tenant': 'a'});
    await client.post('/list', headers: key);
    (await client.post('/list', headers: key)).expectBody('run 1');
    (await client.post(
      '/list',
      headers: <String, String>{...key, 'X-Tenant': 'b'},
    )).expectStatus(422);
  });

  test('5. another request while the first still runs is a 422', () async {
    Map<String, String> key = newKey();
    Future<TestResponse> first = client.post('/slow', headers: key);
    while (runs['slow'] == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    (await client.post('/slow?a=1', headers: key)).expectStatus(422);
    gate.complete();
    (await first).expectStatus(200);
  });

  test('5. the store has no auth value and no raw key', () async {
    Map<String, String> key = <String, String>{
      'Idempotency-Key': 'raw-key',
      'Authorization': 'Bearer secret',
    };
    await client.post('/text', headers: key);
    CacheStore store = Dox().cache.store();
    String cacheKey = 'idempotency:${Hash.sha256('raw-key')}';
    String? saved = await store.getRaw(cacheKey);
    expect(saved, isNotNull);
    expect(saved, isNot(contains('secret')));
    expect(await store.has('idempotency:raw-key'), isFalse);
  });

  String form(String boundary, String file) =>
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="f"; filename="a.txt"\r\n'
      'Content-Type: text/plain\r\n\r\n'
      '$file\r\n--$boundary--\r\n';

  test('5. a multipart retry can have a new boundary', () async {
    Map<String, String> key = newKey();
    Future<TestResponse> send(String boundary, String file) => client.post(
      '/text',
      headers: <String, String>{
        ...key,
        'Content-Type': 'multipart/form-data; boundary=$boundary',
      },
      body: form(boundary, file),
    );
    // over 1 MB, so the file is on disk
    String big = 'x' * (2 * 1024 * 1024);
    (await send('one', big)).expectBody('run 1');
    (await send('two', big)).expectBody('run 1');
    (await send('two', '${big}y')).expectStatus(422);
  });

  test('5. form bodies, and JSON that a middleware read before', () async {
    Map<String, String> key = newKey(<String, String>{
      'Content-Type': 'application/x-www-form-urlencoded',
    });
    await client.post('/text', headers: key, body: 'a=1');
    (await client.post('/text', headers: key, body: 'a=1')).expectBody('run 1');
    (await client.post('/text', headers: key, body: 'a=2')).expectStatus(422);

    // small (held by the server) and big (not held)
    for (String pad in <String>['', 'x' * 2000000]) {
      runs.clear();
      Map<String, String> key = newKey();
      Map<String, Object> body = <String, Object>{'id': 1, 'pad': pad};
      await client.post('/parsed', headers: key, body: body);
      TestResponse again = await client.post(
        '/parsed',
        headers: key,
        body: body,
      );
      again.expectBody('run 1');
      (await client.post(
        '/parsed',
        headers: key,
        body: <String, Object>{'id': 2, 'pad': pad},
      )).expectStatus(422);
    }
  });

  test('5. a body that can not be compared is a 415', () async {
    Map<String, String> key = newKey(<String, String>{
      'Content-Type': 'application/octet-stream',
    });
    (await client.post(
      '/text',
      headers: key,
      body: 'x' * 2000000,
    )).expectStatus(415);
    expect(runs, isEmpty);
  });

  test('6. a late error does not free the claim of a second run', () async {
    Map<String, String> key = newKey();
    Future<TestResponse> first = client.post('/late-fail', headers: key);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    Future<TestResponse> second = client.post('/late-fail', headers: key);
    while (runs['late-fail'] != 2) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    gate.complete();
    (await first).expectStatus(500);
    (await client.post('/late-fail', headers: key)).expectStatus(409);
    secondGate.complete();
    (await second).expectBody('run 2');
    expect(runs['late-fail'], 2);
  });

  test('6. an error or a 5xx frees the key', () async {
    for ((int, int) c in <(int, int)>[
      (1, 500),
      (2, 200),
      (3, 503),
      (4, 500),
      (5, 422),
    ]) {
      runs.clear();
      Map<String, String> key = newKey();
      failWith = c.$1;
      (await client.post('/fails', headers: key)).expectStatus(c.$2);
      failWith = 0;
      TestResponse again = await client.post('/fails', headers: key);
      again.expectBody('ok').expectHeader('idempotent-replayed', isNull);
      expect(runs['fails'], 2, reason: 'case ${c.$1}');
    }
  });

  test('6. a 4xx that the controller returns is stored', () async {
    Map<String, String> key = newKey();
    failWith = 9;
    await client.post('/fails', headers: key);
    (await client.post(
      '/fails',
      headers: key,
    )).expectStatus(402).expectHeader('idempotent-replayed', 'true');
    expect(runs['fails'], 1);
  });

  test('7. a stream or an own answer is sent, and not stored', () async {
    for ((String, String) c in <(String, String)>[
      ('stream', 'chunk'),
      ('own', 'own'),
      ('raw', 'raw'),
    ]) {
      Map<String, String> key = newKey();
      for (int i = 0; i < 2; i++) {
        (await client.post(
          '/${c.$1}',
          headers: key,
        )).expectBody(c.$2).expectHeader('idempotent-replayed', isNull);
      }
      expect(runs[c.$1], 2);
    }
  });

  test('8. an empty or a too long key is a 400', () async {
    for (String bad in <String>['', 'k' * 256]) {
      TestResponse res = await client.post(
        '/text',
        headers: <String, String>{'Idempotency-Key': bad},
      );
      res.expectStatus(400);
    }
    expect(runs, isEmpty);
    (await client.post(
      '/text',
      headers: <String, String>{'Idempotency-Key': 'k' * 255},
    )).expectStatus(200);
  });

  test('8. a key that is sent twice is a 400', () async {
    HttpClient http = HttpClient();
    HttpClientRequest req = await http.postUrl(client.baseUri.resolve('/text'));
    req.headers
      ..noFolding('Idempotency-Key')
      ..add('Idempotency-Key', 'one')
      ..add('Idempotency-Key', 'two');
    HttpClientResponse res = await req.close();
    await res.drain<void>();
    http.close();
    expect(res.statusCode, 400);
    expect(runs, isEmpty);
  });

  test('the middleware of the route runs for a retry too', () async {
    Map<String, String> key = newKey();
    // its error answer is not stored
    (await client.post(
      '/auth',
      headers: <String, String>{...key, 'x-blocked': '1'},
    )).expectStatus(401);
    await client.post('/auth', headers: key);
    (await client.post('/auth', headers: key)).expectBody('run 1');
    expect(runs['auth'], 3);
  });

  test('a timeout does not free the key while the controller runs', () async {
    for ((String, String) c in <(String, String)>[
      ('timeout', 'run 1'),
      ('void', ''),
    ]) {
      gate = Completer<void>();
      Map<String, String> key = newKey();
      (await client.post('/${c.$1}', headers: key)).expectStatus(503);
      (await client.post('/${c.$1}', headers: key)).expectStatus(409);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      (await client.post(
        '/${c.$1}',
        headers: key,
      )).expectStatus(200).expectBody(c.$2);
      expect(runs[c.$1], 1);
    }
  });

  test(
    'an answer that fails to store is sent, and does not run twice',
    () async {
      Map<String, String> key = newKey();
      (await client.post('/put-fails', headers: key)).expectBody('run 1');
      expect(QuietHandler.reported.single, isA<StateError>());
      // after the claim: still taken
      await Future<void>.delayed(const Duration(milliseconds: 400));
      (await client.post('/put-fails', headers: key)).expectStatus(409);
    },
  );
}
