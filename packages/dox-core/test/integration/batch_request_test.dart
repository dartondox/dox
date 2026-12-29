import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart'
    show ControllerTypes;
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

import '../dtos/dtos.dart';
import '../dtos/nested.dto.dart';
import '../utils/free_port.dart';
import '../utils/isolate_ports.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';

/// the cities of each call of the controller
List<List<String>> calls = <List<String>>[];

/// how many requests came to a route
int arrived = 0;

/// the controller waits for it
Completer<void>? gate;

class Quiet extends ExceptionHandler {
  static final List<Object> reported = <Object>[];

  /// the report itself fails
  static bool broken = false;

  @override
  void report(Object error, StackTrace stackTrace) {
    if (broken) throw StateError('broken report');
    reported.add(error);
  }
}

class Arrive implements IDoxMiddleware {
  @override
  Object? handle(IDoxRequest req) {
    arrived++;
    return req;
  }
}

/// The city in upper case. In the list, `taken` is a 409 and `down` a 503
/// for its request. `conflict` throws a 409 and `boom` an error for the
/// batch, `crowd` only for a batch of more than one. `short` gives a list
/// with no answers.
Future<List<Object>> cities(List<Address> items) async {
  calls.add(<String>[for (Address item in items) item.city]);
  await gate?.future;
  bool has(String city) => items.any((Address item) => item.city == city);
  if (has('conflict')) throw HttpStatusException(409);
  if (has('boom') || (has('crowd') && items.length > 1)) {
    throw StateError('boom');
  }
  if (has('short')) return <Object>[];
  return <Object>[
    for (Address item in items)
      switch (item.city) {
        'taken' => HttpStatusException(409),
        'down' => HttpStatusException(503),
        _ => item.city.toUpperCase(),
      },
  ];
}

/// the tag of the zone that each call runs in
Future<List<String>> zoned(List<Address> items) async {
  await Future<void>.delayed(const Duration(milliseconds: 20));
  return <String>[for (Address _ in items) '${Zone.current[#tag]}'];
}

/// runs the rest of the route in a zone with the `X-Tag` of the request
class ZoneTag implements IDoxNextMiddleware {
  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) =>
      runZoned(next, zoneValues: <Object?, Object?>{#tag: req.header('x-tag')});
}

Future<void> nothing(List<Address> items) async {}

Future<Float32List> scores(List<Address> items) async =>
    Float32List(items.length);

Future<dynamic>? anything(List<Address> items) => null;

/// one response object for all the requests
Future<List<DoxResponse>> shared(List<Address> items) async {
  await gate?.future;
  return List<DoxResponse>.filled(items.length, DoxResponse('ok'));
}

/// like a middleware that catches the errors of its request in a zone
class GuardedZone implements IDoxNextMiddleware {
  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) {
    Completer<DoxResponse> done = Completer<DoxResponse>();
    runZonedGuarded(() async => done.complete(await next()), (_, _) {});
    return done.future;
  }
}

Future<List<String>> plain(List<Address> items) async => <String>[
  for (Address item in items) item.city.toUpperCase(),
];

String one(Address item) => item.city;

String withRequest(DoxRequest req, List<Address> items) => '';

class TestRouter extends Router {
  @override
  List<dynamic> get middleware => <dynamic>[Arrive()];

  @override
  void register() {
    Route.post('/cities', cities).batch(max: 4);
    Route.post('/retry', cities).batch(max: 4, retryOneByOne: true);
    Route.post(
      '/wait',
      cities,
    ).batch(max: 3, wait: const Duration(milliseconds: 400));
    Route.post('/small', cities).batch(max: 1, maxWaiting: 2);
    Route.post(
      '/timeout',
      cities,
    ).timeout(const Duration(milliseconds: 100)).batch(max: 4);
    Route.post(
      '/small-timeout',
      cities,
    ).timeout(const Duration(milliseconds: 100)).batch(max: 1, maxWaiting: 2);
    Route.post('/retry-timeout', cities)
        .timeout(const Duration(milliseconds: 150))
        .batch(max: 4, retryOneByOne: true);
    Route.post(
      '/too-long',
      cities,
    ).batch(max: 2, maxRun: const Duration(milliseconds: 100));
    Route.post('/zone', <dynamic>[ZoneTag(), zoned]).batch(max: 1);
    Route.post('/guarded', <dynamic>[GuardedZone(), cities]).batch(max: 4);
    Route.post('/shared', shared).batch(max: 4);
    Route.get(
      '/merged',
      cities,
    ).singleFlight(sameForEveryone: true).batch(max: 1);
    Route.post('/timed', <dynamic>[const ServerTiming(), plain]).batch();
    Route.get('/merged-wait', cities)
        .singleFlight(
          sameForEveryone: true,
          maxWait: const Duration(milliseconds: 200),
        )
        .batch(max: 1);
  }
}

void main() {
  late DoxTestClient client;

  setUpAll(
    () async => client = await DoxTestClient.start(
      AppConfig(
        appKey: testAppKey,
        routers: <Router>[TestRouter()],
        dtos: testDtos,
        exceptionHandler: Quiet(),
      ),
    ),
  );
  tearDownAll(() => client.close());
  setUp(() {
    calls.clear();
    Quiet.reported.clear();
    Quiet.broken = false;
    arrived = 0;
    gate = null;
  });
  tearDown(() {
    if (!(gate?.isCompleted ?? true)) gate!.complete();
  });

  Future<void> until(bool Function() done, String what) async {
    Stopwatch watch = Stopwatch()..start();
    while (!done()) {
      if (watch.elapsed > const Duration(seconds: 10)) fail('no $what');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  Map<String, Object?> body(String city) => <String, Object?>{
    'city': city,
    'post_code': '12345',
  };

  Future<TestResponse> send(String path, String city) =>
      client.post(path, body: body(city));

  /// Send [cities] and wait until all of them are in the queue.
  Future<List<Future<TestResponse>>> queue(
    String path,
    List<String> cities,
  ) async {
    int before = arrived;
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      for (String city in cities) send(path, city),
    ];
    await until(() => arrived == before + cities.length, 'requests');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return sent;
  }

  /// One request that keeps the controller busy, so the next ones wait.
  Future<Future<TestResponse>> hold(String path) async {
    gate = Completer<void>();
    Future<TestResponse> first = send(path, 'first');
    await until(() => calls.length == 1, 'first call');
    return first;
  }

  test('answer i goes to request i, in batches of max', () async {
    Future<TestResponse> first = await hold('/cities');
    List<String> names = <String>[for (int i = 0; i < 6; i++) 'c$i'];
    List<Future<TestResponse>> sent = await queue('/cities', names);
    gate!.complete();
    (await first).expectStatus(200).expectBody('FIRST');
    for (int i = 0; i < 6; i++) {
      (await sent[i]).expectStatus(200).expectBody('C$i');
    }
    expect(calls.map((List<String> call) => call.length), <int>[1, 4, 2]);
    expect(calls.skip(1).expand((List<String> call) => call).toSet(), <String>{
      ...names,
    });
  });

  test('a request alone runs at once', () async {
    (await send('/cities', 'yangon')).expectStatus(200).expectBody('YANGON');
    expect(calls, <List<String>>[
      <String>['yangon'],
    ]);
  });

  test('a bad request gets its 422 and is not in a batch', () async {
    Future<TestResponse> first = await hold('/cities');
    TestResponse bad = await client.post(
      '/cities',
      body: <String, Object?>{'city': 'bad', 'post_code': '1'},
    );
    bad.expectStatus(422);
    List<Future<TestResponse>> sent = await queue('/cities', <String>['good']);
    gate!.complete();
    (await sent.single).expectBody('GOOD');
    await first;
    expect(calls.expand((List<String> call) => call), isNot(contains('bad')));
  });

  test('an exception in the list is for its request only', () async {
    Future<TestResponse> first = await hold('/cities');
    List<Future<TestResponse>> sent = await queue('/cities', <String>[
      'a',
      'taken',
      'b',
    ]);
    gate!.complete();
    await first;
    expect(calls, hasLength(2));
    (await sent[0]).expectStatus(200).expectBody('A');
    (await sent[1]).expectStatus(409);
    (await sent[2]).expectStatus(200).expectBody('B');
    expect(Quiet.reported, isEmpty);
  });

  for (String bad in <String>['boom', 'short']) {
    test('$bad: all of the batch get the 500, reported one time', () async {
      Future<TestResponse> first = await hold('/cities');
      List<Future<TestResponse>> sent = await queue('/cities', <String>[
        'a',
        bad,
        'b',
      ]);
      gate!.complete();
      (await first).expectStatus(200);
      for (Future<TestResponse> res in sent) {
        (await res).expectStatus(500);
      }
      expect(calls, hasLength(2));
      expect(Quiet.reported, hasLength(1));
      // the next batch is not hurt
      (await send('/cities', 'next')).expectStatus(200).expectBody('NEXT');
    });
  }

  test('retryOneByOne: only the bad request fails', () async {
    Future<TestResponse> first = await hold('/retry');
    List<Future<TestResponse>> sent = await queue('/retry', <String>[
      'a',
      'boom',
      'b',
    ]);
    gate!.complete();
    await first;
    List<TestResponse> all = await Future.wait(sent);
    Map<String, int> status = <String, int>{
      for (int i = 0; i < 3; i++) <String>['a', 'boom', 'b'][i]: all[i].status,
    };
    expect(status, <String, int>{'a': 200, 'boom': 500, 'b': 200});
    // first, the batch of 3, then each one alone
    expect(calls.map((List<String> call) => call.length), <int>[1, 3, 1, 1, 1]);
    expect(Quiet.reported, hasLength(1));
  });

  test(
    'a 5xx http exception in the list is thrown, so it is reported',
    () async {
      (await send('/cities', 'down')).expectStatus(503);
      expect(Quiet.reported.single, isA<HttpStatusException>());
    },
  );

  test(
    'retryOneByOne: a list of the wrong length runs nothing again',
    () async {
      Future<TestResponse> first = await hold('/retry');
      List<Future<TestResponse>> sent = await queue('/retry', <String>[
        'a',
        'short',
        'b',
      ]);
      gate!.complete();
      await first;
      for (Future<TestResponse> res in sent) {
        (await res).expectStatus(500);
      }
      expect(calls.map((List<String> call) => call.length), <int>[1, 3]);
      expect(Quiet.reported, hasLength(1));
    },
  );

  test('retryOneByOne: a 4xx does not use up the report of a 500', () async {
    Future<TestResponse> first = await hold('/retry');
    List<Future<TestResponse>> sent = await queue('/retry', <String>[
      'conflict',
      'boom',
    ]);
    gate!.complete();
    await first;
    List<int> status = <int>[
      for (TestResponse r in await Future.wait(sent)) r.status,
    ];
    expect(status..sort(), <int>[409, 500]);
    expect(Quiet.reported.single, isA<StateError>());
  });

  test(
    'retryOneByOne: a batch error shows when each one works alone',
    () async {
      Future<TestResponse> first = await hold('/retry');
      List<Future<TestResponse>> sent = await queue('/retry', <String>[
        'crowd',
        'a',
      ]);
      gate!.complete();
      await first;
      for (Future<TestResponse> res in sent) {
        (await res).expectStatus(200);
      }
      expect(Quiet.reported, hasLength(1));
    },
  );

  test('retryOneByOne: no run for a request that timed out', () async {
    Completer<void> one = gate = Completer<void>();
    Future<TestResponse> first = send('/retry-timeout', 'first');
    await until(() => calls.length == 1, 'first call');
    List<Future<TestResponse>> sent = await queue('/retry-timeout', <String>[
      'boom',
      'late',
    ]);
    // the batch of the two waits here, until their timeout passed
    Completer<void> two = gate = Completer<void>();
    one.complete();
    await first;
    for (Future<TestResponse> res in sent) {
      (await res).expectStatus(503);
    }
    two.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(calls.map((List<String> call) => call.length), <int>[1, 2]);
  });

  test('a call longer than maxRun: 503, and the next batch runs', () async {
    gate = Completer<void>();
    TestResponse late = await send('/too-long', 'slow');
    late.expectStatus(503);
    expect(late.json['code'], 'batch_too_long');
    expect(Quiet.reported, hasLength(1));
    gate = null;
    (await send('/too-long', 'next')).expectStatus(200).expectBody('NEXT');
  });

  test('requests that timed out do not fill the queue', () async {
    Future<TestResponse> first = await hold('/small-timeout');
    List<Future<TestResponse>> sent = await queue('/small-timeout', <String>[
      'a',
      'b',
    ]);
    for (Future<TestResponse> res in <Future<TestResponse>>[first, ...sent]) {
      (await res).expectStatus(503);
    }
    // not the 429 of a full queue: it waits, and gets its own timeout
    (await send('/small-timeout', 'c')).expectStatus(503);
  });

  test('a batch runs in the zone of its own first request', () async {
    List<TestResponse> all = await Future.wait(<Future<TestResponse>>[
      for (int i = 0; i < 4; i++)
        client.post(
          '/zone',
          body: body('c$i'),
          headers: <String, String>{'x-tag': 'tag$i'},
        ),
    ]);
    expect(
      <String>[for (TestResponse res in all) res.body],
      <String>[for (int i = 0; i < 4; i++) 'tag$i'],
    );
  });

  test('retryOneByOne: a report that throws does not hold the batch', () async {
    Future<TestResponse> first = await hold('/retry');
    List<Future<TestResponse>> sent = await queue('/retry', <String>[
      'a',
      'boom',
      'b',
    ]);
    Quiet.broken = true;
    gate!.complete();
    await first;
    List<TestResponse> all = await Future.wait(sent)
        .timeout(const Duration(seconds: 5));
    expect(all.map((TestResponse res) => res.status), contains(500));
  });

  test('an error in a guarded zone of a middleware still answers', () async {
    Future<TestResponse> first = await hold('/guarded');
    List<Future<TestResponse>> sent = await queue('/guarded', <String>[
      'a',
      'boom',
    ]);
    gate!.complete();
    await first;
    for (Future<TestResponse> res in sent) {
      (await res.timeout(const Duration(seconds: 5))).expectStatus(500);
    }
  });

  test('one DoxResponse for two requests is an error', () async {
    (await send('/shared', 'alone')).expectStatus(200).expectBody('ok');
    gate = Completer<void>();
    Future<TestResponse> first = send('/shared', 'first');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    List<Future<TestResponse>> sent = await queue('/shared', <String>[
      'a',
      'b',
    ]);
    gate!.complete();
    (await first).expectStatus(200);
    for (Future<TestResponse> res in sent) {
      (await res).expectStatus(500);
    }
  });

  test('the result type check lets types pass that can be a list', () {
    expect(ControllerTypes.givesList(scores), isTrue);
    expect(ControllerTypes.givesList(anything), isTrue);
    expect(ControllerTypes.givesList(plain), isTrue);
    expect(ControllerTypes.givesList(nothing), isFalse);
    expect(ControllerTypes.givesList(one), isFalse);
  });

  test('wait: a batch that is not full waits for more requests', () async {
    Stopwatch watch = Stopwatch()..start();
    Future<TestResponse> a = send('/wait', 'a');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    Future<TestResponse> b = send('/wait', 'b');
    (await a).expectBody('A');
    (await b).expectBody('B');
    expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(390));
    expect(calls, hasLength(1));
    expect(calls.single.toSet(), <String>{'a', 'b'});
  });

  test('wait: a full batch starts at once', () async {
    Stopwatch watch = Stopwatch()..start();
    List<TestResponse> all = await Future.wait(<Future<TestResponse>>[
      for (String city in <String>['a', 'b', 'c']) send('/wait', city),
    ]);
    expect(watch.elapsedMilliseconds, lessThan(350));
    expect(all.map((TestResponse res) => res.status).toSet(), <int>{200});
    expect(calls, hasLength(1));
  });

  test('a full queue: 429 at once', () async {
    Future<TestResponse> first = await hold('/small');
    List<Future<TestResponse>> sent = await queue('/small', <String>['a', 'b']);
    TestResponse refused = await send('/small', 'c');
    refused.expectStatus(429);
    expect(refused.json['code'], 'batch_full');
    expect(refused.headers['retry-after'], '1');
    gate!.complete();
    (await first).expectStatus(200);
    for (Future<TestResponse> res in sent) {
      (await res).expectStatus(200);
    }
    expect(calls.expand((List<String> call) => call), isNot(contains('c')));
  });

  test('a request that timed out in the queue is not in a batch', () async {
    Future<TestResponse> first = await hold('/timeout');
    List<Future<TestResponse>> sent = await queue('/timeout', <String>['late']);
    (await first).expectStatus(503);
    (await sent.single).expectStatus(503);
    gate!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(calls, <List<String>>[
      <String>['first'],
    ]);
    // the queue is empty again
    gate = null;
    (await send('/timeout', 'next')).expectStatus(200).expectBody('NEXT');
  });

  test('a client that left is not in a batch', () async {
    Future<TestResponse> first = await hold('/cities');
    int before = arrived;
    Socket gone = await Socket.connect('127.0.0.1', client.baseUri.port);
    gone.listen((_) {}, onError: (_) {});
    String json = jsonEncode(body('gone'));
    gone.write(
      'POST /cities HTTP/1.1\r\nHost: ${client.baseUri.authority}\r\n'
      'Content-Type: application/json\r\nContent-Length: ${json.length}\r\n'
      '\r\n$json',
    );
    await gone.flush();
    await until(() => arrived > before, 'raw request');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    gone.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    List<Future<TestResponse>> sent = await queue('/cities', <String>['here']);
    gate!.complete();
    await first;
    (await sent.single).expectBody('HERE');
    expect(calls, <List<String>>[
      <String>['first'],
      <String>['here'],
    ]);
  });

  test(
    'singleFlight: a first request that left does not fail the others',
    () async {
      gate = Completer<void>();
      Future<TestResponse> first = client.get(
        '/merged?city=first&post_code=12345',
      );
      await until(() => calls.length == 1, 'first call');
      int before = arrived;
      Socket gone = await Socket.connect('127.0.0.1', client.baseUri.port);
      gone.listen((_) {}, onError: (_) {});
      gone.write(
        'GET /merged?city=same&post_code=12345 HTTP/1.1\r\n'
        'Host: ${client.baseUri.authority}\r\n\r\n',
      );
      await gone.flush();
      await until(() => arrived > before, 'raw request');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // the same request: it waits for the one on the raw socket
      Future<TestResponse> same = client.get(
        '/merged?city=same&post_code=12345',
      );
      await until(() => arrived > before + 1, 'same request');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      gone.destroy();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      gate!.complete();
      (await first).expectStatus(200).expectBody('FIRST');
      (await same).expectStatus(200).expectBody('SAME');
    },
  );

  test(
    'singleFlight: after maxWait all merged requests run, not one',
    () async {
      gate = Completer<void>();
      Future<TestResponse> first = client.get(
        '/merged-wait?city=first&post_code=12345',
      );
      await until(() => calls.length == 1, 'first call');
      int before = arrived;
      List<Future<TestResponse>> same = <Future<TestResponse>>[
        for (int i = 0; i < 3; i++)
          client.get('/merged-wait?city=same&post_code=12345'),
      ];
      await until(() => arrived == before + 3, 'same requests');
      // one maxWait, and not two: the first of them is still in the queue
      await Future<void>.delayed(const Duration(milliseconds: 300));
      gate!.complete();
      (await first).expectStatus(200);
      for (Future<TestResponse> res in same) {
        (await res).expectStatus(200).expectBody('SAME');
      }
      // each one ran the controller itself
      expect(
        calls.where((List<String> call) => call.single == 'same'),
        hasLength(3),
      );
    },
  );

  test('ServerTiming has the time of the handler', () async {
    TestResponse res = await send('/timed', 'a');
    res.expectStatus(200).expectBody('A');
    expect(res.headers['server-timing'], contains('handler;dur='));
  });

  test('refuses options that can not work', () {
    expect(() => BatchRequest(max: 0), throwsArgumentError);
    expect(() => BatchRequest(max: 8, maxWaiting: 4), throwsArgumentError);
    expect(() => BatchRequest(wait: Duration.zero), throwsArgumentError);
    expect(() => BatchRequest(maxRun: Duration.zero), throwsArgumentError);
  });

  group('own server', () {
    setUpAll(() => client.close());
    setUp(() => Route().setRoutes(<RouteData>[]));
    tearDown(() async {
      await Dox().server.close();
      Route().setRoutes(<RouteData>[]);
    });

    Future<void> start() => startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        dtos: testDtos,
      ),
    );

    Matcher stops(String text) => throwsA(
      isA<StateError>().having(
        (StateError e) => e.message,
        'message',
        contains(text),
      ),
    );

    test('the start fails for a controller with no list of a DTO', () async {
      Route.post('/one', one).batch();
      await expectLater(start(), stops('one List of a @Dto class'));
    });

    test('the start fails for a controller that gives no list', () async {
      Route.post('/void', nothing).batch();
      await expectLater(start(), stops('must give a List'));
    });

    test('the start fails for a controller that takes the request', () async {
      Route.post('/req', withRequest).batch();
      await expectLater(start(), stops('can not take a DoxRequest'));
    });

    test('the start fails when it is not just before the controller', () async {
      Route.post('/lane', plain).batch().lane(max: 2);
      await expectLater(start(), stops('Call .batch() last'));
    });

    test('the start fails for a list of a DTO with no batch', () async {
      Route.post('/list', plain);
      await expectLater(start(), stops('needs .batch() on the route'));
    });

    test('the route works in more than one isolate', () async {
      Route.post('/isolates', plain).batch(max: 8);
      Dox().totalIsolate(3);
      addTearDown(() => Dox().totalIsolate(1));
      IsolatePorts isolates = IsolatePorts();
      await startHttpServer(
        AppConfig(
          appKey: testAppKey,
          // not port 0: each isolate would get a port of its own
          serverPort: await freePort(),
          totalIsolate: 3,
          dtos: testDtos,
          providers: <DoxProvider>[isolates.provider],
        ),
      );
      await isolates.all(3);
      Uri url = Uri.parse(
        'http://127.0.0.1:${Dox().server.httpServer.port}/isolates',
      );
      Future<String> post(String city) async {
        HttpClient http = HttpClient();
        HttpClientRequest req = await http.postUrl(url);
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body(city)));
        HttpClientResponse res = await req.close();
        String text = await utf8.decoder.bind(res).join();
        http.close();
        return '${res.statusCode} $text';
      }

      List<String> all = await Future.wait(<Future<String>>[
        for (int i = 0; i < 40; i++) post('c$i'),
      ]);
      expect(all, <String>[for (int i = 0; i < 40; i++) '200 C$i']);
    });
  });
}
