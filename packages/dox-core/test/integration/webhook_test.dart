import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show Digest, Hmac, sha256;
import 'package:dox_cache/dox_cache.dart' show MemoryDriver, NullDriver;
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';
import '../utils/test_app_key.dart';

/// the events that a controller got
List<WebhookEvent> got = <WebhookEvent>[];

Completer<void> gate = Completer<void>();
Object? Function() answer = _nothing;

Object? _nothing() => null;

Digest hmac(List<int> key, String text) =>
    Hmac(sha256, key).convert(utf8.encode(text));

/// the signature header of [body]
Map<String, String> signed(
  String body, {
  String secret = 'new-secret',
  Map<String, String> more = const <String, String>{},
}) => <String, String>{
  'Content-Type': 'application/json',
  'X-Signature': 'sha256=${hmac(utf8.encode(secret), body)}',
  ...more,
};

/// the claim time of `/claim`
const Duration claimTtl = Duration(milliseconds: 700);

/// longer than [claimTtl]
const Duration claimEnd = Duration(milliseconds: 900);

int _ids = 0;

/// a new event
String newBody([String more = '']) =>
    '{ "id": "evt_${_ids++}",  "price": 1.50, "more": "$more" }';

int now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

class Order {
  Order.fromJson(Map<String, dynamic> json) : price = json['price'] as double;

  final double price;
}

/// an own check: the token in the header is the length of the body
class LengthVerifier implements WebhookVerifier {
  const LengthVerifier();

  @override
  Future<bool> verify(DoxRequest req, Uint8List body) async =>
      Hash.equals(req.header('x-length') ?? '', '${body.length}');
}

class PaymentController {
  String handle(WebhookEvent event, String tenant) {
    got.add(event);
    return '$tenant ${event.read(Order.fromJson).price}';
  }
}

class QuietHandler extends ExceptionHandler {
  @override
  void report(Object error, StackTrace stackTrace) {}
}

HmacWebhookVerifier hmacVerifier() => HmacWebhookVerifier(
  header: 'X-Signature',
  // the empty one: an env key that is not set
  secrets: <String>['new-secret', 'old-secret', ''],
  prefix: 'sha256=',
);

String? idOf(WebhookEvent event) => event.json['id'] as String?;

class TestRouter extends Router {
  @override
  void register() {
    Object? handle(WebhookEvent event) {
      got.add(event);
      return answer();
    }

    Route.webhook('/hook', handle, verifier: hmacVerifier(), eventId: idOf);
    Route.webhook(
      '/header-id',
      handle,
      verifier: hmacVerifier(),
      eventIdHeader: 'X-Event-Id',
    );
    Route.webhook<PaymentController>(
      '/tenants/{tenant}',
      (PaymentController c) => c.handle,
      verifier: hmacVerifier(),
      eventId: idOf,
    );
    Route.webhook(
      '/small',
      handle,
      verifier: hmacVerifier(),
      eventId: idOf,
      maxBodySize: 100,
    );
    Route.webhook(
      '/time',
      handle,
      verifier: HmacWebhookVerifier(
        header: 'X-Signature',
        secrets: <String>['new-secret'],
        separator: ',',
        prefix: 'v1=',
        timestampPrefix: 't=',
      ),
      eventId: idOf,
    );
    Route.webhook(
      '/three-headers',
      handle,
      verifier: HmacWebhookVerifier(
        header: 'webhook-signature',
        secrets: <String>[
          base64.encode(<int>[1, 2, 255]),
        ],
        base64Secrets: true,
        encoding: SignatureEncoding.base64,
        separator: ' ',
        prefix: 'v1,',
        timestampHeader: 'webhook-timestamp',
        signedPrefix: '{webhook-id}.{timestamp}.',
      ),
      eventIdHeader: 'webhook-id',
    );
    Route.webhook(
      '/own',
      handle,
      verifier: const LengthVerifier(),
      eventIdHeader: 'X-Event-Id',
    );
    Route.webhook(
      '/slow',
      (WebhookEvent event) async {
        got.add(event);
        await gate.future;
      },
      verifier: hmacVerifier(),
      eventId: idOf,
    ).timeout(const Duration(milliseconds: 100));
    Route.webhook(
      '/claim',
      handle,
      verifier: hmacVerifier(),
      eventId: idOf,
      claimTtl: claimTtl,
    );
    Route.webhook(
      '/ttl',
      handle,
      verifier: hmacVerifier(),
      eventId: idOf,
      ttl: const Duration(milliseconds: 100),
    );
    // the CSRF check of the app still works on another route
    Route.post('/form', (DoxRequest req) => 'ok');
  }
}

void main() {
  late DoxTestClient client;

  setUpAll(() async {
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        container: (IocContainer c) => c.singleton<PaymentController>(
          (IocContainer _) => PaymentController(),
        ),
        routers: <Router>[TestRouter()],
        exceptionHandler: QuietHandler(),
        // each of these reads or guards the body before the signature check
        globalMiddleware: <dynamic>[
          const MethodOverride(),
          (DoxRequest req) {
            if (req.isJson()) req.all();
            return req;
          },
          const SessionMiddleware(),
          const CsrfMiddleware(),
        ],
        cache: const CacheConfig(
          defaultStore: 'memory',
          stores: <String, Map<String, dynamic>>{
            'memory': <String, dynamic>{'driver': 'memory'},
          },
        ),
      ),
    );
    await Dox().startProviders();
    HttpServer server = await DoxServer().listen(
      0,
      address: InternetAddress.loopbackIPv4,
      server: testServer,
    );
    client = DoxTestClient(Uri.parse('http://127.0.0.1:${server.port}'));
  });

  tearDownAll(() async {
    await client.close();
    await DoxServer().close(force: true);
  });

  setUp(() {
    got.clear();
    gate = Completer<void>();
    answer = _nothing;
  });

  Future<TestResponse> post(
    String path,
    String body,
    Map<String, String> headers,
  ) => client.post(path, body: body, headers: headers);

  void refused(TestResponse res) {
    res.expectStatus(401);
    expect(jsonDecode(res.body), <String, String>{
      'code': 'webhook_signature_invalid',
      'message': 'Invalid signature',
    });
    expect(got, isEmpty);
  }

  test('a good signature: the controller gets the event', () async {
    String body = newBody('é');
    TestResponse res = await post('/hook', body, signed(body));
    res.expectStatus(200);
    expect(res.body, isEmpty);
    expect(utf8.decode(got.single.body), body);
    expect(got.single.id, jsonDecode(body)['id']);
    expect(got.single.read(Order.fromJson).price, 1.5);
    expect(got.single.headers.value('x-signature'), startsWith('sha256='));
  });

  test('a controller method, with a path param', () async {
    String body = newBody();
    TestResponse res = await post('/tenants/a', body, signed(body));
    res.expectStatus(200);
    expect(res.body, 'a 1.5');
    // the same id of another tenant is another event
    res = await post('/tenants/b', body, signed(body));
    expect(res.body, 'b 1.5');
    expect(got, hasLength(2));
  });

  test('a bad, missing or wrong signature is a 401', () async {
    String body = newBody();
    refused(await post('/hook', body, signed(body, secret: 'wrong')));
    for (String value in <String>['', 'sha256=', 'sha256=zz']) {
      refused(
        await post('/hook', body, <String, String>{'X-Signature': value}),
      );
    }
    refused(await post('/hook', body, <String, String>{}));
    // the signature with no prefix
    refused(
      await post('/hook', body, <String, String>{
        'X-Signature': '${hmac(utf8.encode('new-secret'), body)}',
      }),
    );
    // the empty secret of the list is no key
    refused(await post('/hook', body, signed(body, secret: '')));
  });

  test('a changed body is a 401', () async {
    String body = newBody();
    refused(await post('/hook', '$body ', signed(body)));
  });

  test('the second secret works too', () async {
    String body = newBody();
    (await post(
      '/hook',
      body,
      signed(body, secret: 'old-secret'),
    )).expectStatus(200);
    expect(got, hasLength(1));
  });

  test('a repeat gets a 200, and the controller runs one time', () async {
    answer = () => response('made').statusCode(201);
    String body = newBody();
    (await post('/hook', body, signed(body))).expectStatus(201);
    for (int i = 0; i < 3; i++) {
      TestResponse again = await post('/hook', body, signed(body));
      again.expectStatus(200);
      expect(again.body, isEmpty);
    }
    expect(got, hasLength(1));
  });

  test('a bad signature does not take the id', () async {
    String body = newBody();
    refused(await post('/hook', body, signed(body, secret: 'wrong')));
    (await post('/hook', body, signed(body))).expectStatus(200);
    expect(got, hasLength(1));
  });

  test('an error or an answer that is no 2xx: a retry runs again', () async {
    List<(Object? Function(), int)> failures = <(Object? Function(), int)>[
      (() => throw StateError('broken'), 500),
      (() => abort(422), 422),
      (() => response('later').statusCode(503), 503),
      (() => response('no').statusCode(404), 404),
      (() => const FormatException('returned'), 500),
    ];
    for (var (Object? Function() fail, int status) in failures) {
      got.clear();
      String body = newBody();
      answer = fail;
      (await post('/hook', body, signed(body))).expectStatus(status);
      answer = _nothing;
      (await post('/hook', body, signed(body))).expectStatus(200);
      expect(got, hasLength(2), reason: '$status');
      (await post('/hook', body, signed(body))).expectStatus(200);
      expect(got, hasLength(2), reason: '$status');
    }
  });

  test('an event that still runs is a 409, also after a timeout', () async {
    String body = newBody();
    (await post('/slow', body, signed(body))).expectStatus(503);
    (await post('/slow', body, signed(body))).expectStatus(409);
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    (await post('/slow', body, signed(body))).expectStatus(200);
    expect(got, hasLength(1));
  });

  /// wait until the controller started [runs] times
  Future<void> started(int runs) async {
    while (got.length < runs) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('a run that does not end holds the event for claimTtl', () async {
    String body = newBody();
    answer = () => gate.future;
    Future<TestResponse> first = post('/claim', body, signed(body));
    await started(1);
    answer = _nothing;
    (await post('/claim', body, signed(body))).expectStatus(409);
    await Future<void>.delayed(claimEnd);
    (await post('/claim', body, signed(body))).expectStatus(200);
    expect(got, hasLength(2));
    gate.complete();
    (await first).expectStatus(200);
  });

  test('an event that is done is dropped for ttl', () async {
    String body = newBody();
    // longer than claimTtl
    (await post('/claim', body, signed(body))).expectStatus(200);
    await Future<void>.delayed(claimEnd);
    (await post('/claim', body, signed(body))).expectStatus(200);
    expect(got, hasLength(1));

    // a short ttl ends, also with a longer claimTtl
    got.clear();
    (await post('/ttl', body, signed(body))).expectStatus(200);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    (await post('/ttl', body, signed(body))).expectStatus(200);
    expect(got, hasLength(2));
  });

  test('a slow run that fails does not free the claim of the next', () async {
    String body = newBody();
    answer = () async {
      await gate.future;
      throw StateError('late');
    };
    Future<TestResponse> first = post('/claim', body, signed(body));
    await started(1);
    await Future<void>.delayed(claimEnd);
    Completer<void> secondGate = Completer<void>();
    answer = () => secondGate.future;
    Future<TestResponse> second = post('/claim', body, signed(body));
    await started(2);
    gate.complete();
    (await first).expectStatus(500);
    answer = _nothing;
    (await post('/claim', body, signed(body))).expectStatus(409);
    expect(got, hasLength(2));
    secondGate.complete();
    (await second).expectStatus(200);
  });

  /// a POST with the header [twice] sent two times, each on its own line
  Future<int> postTwice(
    String path,
    String body,
    Map<String, String> headers,
    String twice,
  ) async {
    HttpClient http = HttpClient();
    HttpClientRequest req = await http.postUrl(client.baseUri.resolve(path));
    headers.forEach(req.headers.set);
    req.headers
      ..noFolding(twice)
      ..add(twice, headers[twice]!);
    req.write(body);
    HttpClientResponse res = await req.close();
    await res.drain<void>();
    http.close();
    return res.statusCode;
  }

  test('an id or a time that is sent two times is refused', () async {
    String body = newBody();
    Map<String, String> one = signed(
      body,
      more: <String, String>{'X-Event-Id': 'twice'},
    );
    expect(await postTwice('/header-id', body, one, 'X-Event-Id'), 400);

    int time = now();
    String good = base64.encode(
      hmac(<int>[1, 2, 255], 'twice.$time.$body').bytes,
    );
    Map<String, String> three = <String, String>{
      'webhook-id': 'twice',
      'webhook-timestamp': '$time',
      'webhook-signature': 'v1,$good',
    };
    for (String name in <String>['webhook-id', 'webhook-timestamp']) {
      expect(await postTwice('/three-headers', body, three, name), 401);
    }
    expect(got, isEmpty);
    (await post('/header-id', body, one)).expectStatus(200);
    (await post('/three-headers', body, three)).expectStatus(200);
  });

  test('the id from a header, and a missing id', () async {
    String body = newBody();
    Map<String, String> one = signed(
      body,
      more: <String, String>{'X-Event-Id': '1'},
    );
    (await post('/header-id', body, one)).expectStatus(200);
    (await post('/header-id', body, one)).expectStatus(200);
    expect(got.single.id, '1');
    TestResponse res = await post('/header-id', body, signed(body));
    res.expectStatus(400);
    expect(res.body, contains('webhook_id_missing'));
    for (String bad in <String>['{}', '[]', '{"id":', '']) {
      (await post('/hook', bad, signed(bad))).expectStatus(400);
    }
    expect(got, hasLength(1));
  });

  test('a signed time: old, new, changed and missing', () async {
    String body = newBody();
    Map<String, String> at(Object time, {Object? signedTime}) {
      Digest good = hmac(
        utf8.encode('new-secret'),
        '${signedTime ?? time}.$body',
      );
      return <String, String>{'X-Signature': 't=$time, v1=00,v1=$good'};
    }

    refused(await post('/time', body, at(now() - 301)));
    refused(await post('/time', body, at(now() + 310)));
    refused(await post('/time', body, at(now(), signedTime: now() - 400)));
    refused(await post('/time', body, at('soon')));
    refused(
      await post('/time', body, <String, String>{
        'X-Signature': 'v1=${hmac(utf8.encode('new-secret'), body)}',
      }),
    );
    (await post('/time', body, at(now() - 200))).expectStatus(200);
    expect(got, hasLength(1));
  });

  test('the id and the time in headers, base64 and more signatures', () async {
    String body = newBody();
    Map<String, String> headers(String id, {String? signedId}) {
      int time = now();
      String good = base64.encode(
        hmac(<int>[1, 2, 255], '${signedId ?? id}.$time.$body').bytes,
      );
      return <String, String>{
        'webhook-id': id,
        'webhook-timestamp': '$time',
        'webhook-signature': 'v1a,AAAA v1,AAAA v1,$good',
      };
    }

    refused(await post('/three-headers', body, headers('b', signedId: 'a')));
    refused(
      await post('/three-headers', body, headers('a')..remove('webhook-id')),
    );
    (await post('/three-headers', body, headers('a'))).expectStatus(200);
    (await post('/three-headers', body, headers('a'))).expectStatus(200);
    expect(got.single.id, 'a');
  });

  test('a body over the limit is a 413', () async {
    for (String type in <String>['application/json', 'text/plain']) {
      String body = newBody('x' * 100);
      (await post(
        '/small',
        body,
        signed(body, more: <String, String>{'Content-Type': type}),
      )).expectStatus(413);
      // over the default of 5 MB, and it does not come in one part
      body = newBody('x' * (5 * 1024 * 1024));
      (await post(
        '/hook',
        body,
        signed(body, more: <String, String>{'Content-Type': type}),
      )).expectStatus(413);
    }
    expect(got, isEmpty);
    String body = newBody();
    (await post('/small', body, signed(body))).expectStatus(200);
  });

  test('a big body of any type is checked as it came', () async {
    for (String type in <String>[
      'application/json',
      'text/plain',
      'application/x-www-form-urlencoded',
      'multipart/form-data; boundary=x',
    ]) {
      got.clear();
      // 2 MB: no server holds it, so it comes in parts
      String body = newBody('a' * (2 * 1024 * 1024));
      if (type.contains('form-url')) body = Uri.encodeQueryComponent(body);
      (await post(
        '/header-id',
        body,
        signed(
          body,
          more: <String, String>{'Content-Type': type, 'X-Event-Id': type},
        ),
      )).expectStatus(200);
      expect(utf8.decode(got.single.body) == body, isTrue, reason: type);
    }
  });

  test('an own verifier', () async {
    Map<String, String> headers(int length) => <String, String>{
      'X-Length': '$length',
      'X-Event-Id': 'own',
    };
    refused(await post('/own', 'abc', headers(4)));
    (await post('/own', 'abc', headers(3))).expectStatus(200);
    expect(got.single.body, 'abc'.codeUnits);
  });

  test('the CSRF check stays on the other routes', () async {
    (await post('/form', '{}', signed('{}'))).expectStatus(419);
  });

  group('the start |', () {
    late List<RouteData> before;

    setUp(() {
      before = Route().routes;
      Route().setRoutes(<RouteData>[]);
    });

    tearDown(() {
      DoxIsolate().killAll();
      Route().setRoutes(before);
      Dox().totalIsolate(1);
    });

    Route add({CacheStore? cacheStore, List<String>? secrets}) => Route.webhook(
      '/pay',
      (WebhookEvent event) => 'ok',
      verifier: HmacWebhookVerifier(
        header: 'X-Signature',
        secrets: secrets ?? <String>['a'],
      ),
      eventId: idOf,
      cacheStore: cacheStore,
    );

    Future<void> stops(String message) => expectLater(
      Dox().startServer(server: testServer),
      throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          allOf(contains('Route POST /pay'), contains(message)),
        ),
      ),
    );

    test('a memory store with 4 isolates', () async {
      Dox().totalIsolate(4);
      add(cacheStore: CacheStore(MemoryDriver()));
      await stops('4 isolates');
    });

    test('a store that keeps nothing', () async {
      add(cacheStore: CacheStore(NullDriver()));
      await stops('keeps nothing');
    });

    test('no secret', () async {
      add(secrets: <String>['']);
      await stops('no secret');
    });

    test('the signature check was taken out', () async {
      add().withoutMiddleware<IDoxNextMiddleware>();
      await stops('took out the signature check');
    });

    test('wrong options', () {
      void noId() => Route.webhook(
        '/pay',
        (WebhookEvent event) => 'ok',
        verifier: const LengthVerifier(),
      );
      void timeNotSigned() => HmacWebhookVerifier(
        header: 'a',
        secrets: <String>['a'],
        timestampHeader: 'b',
        signedPrefix: '{id}.',
      );
      expect(noId, throwsArgumentError);
      expect(timeNotSigned, throwsArgumentError);
    });
  });
}
