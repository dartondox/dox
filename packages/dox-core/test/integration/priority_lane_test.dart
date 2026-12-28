import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dox_cache/dox_cache.dart' show MemoryDriver;
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/testing.dart';
import 'package:http2/http2.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';
import '../utils/free_port.dart';
import '../utils/isolate_ports.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';

/// the ids of the requests that started, in order
List<String> started = <String>[];

/// one gate for each request: the controller waits for it
Map<String, Completer<void>> gates = <String, Completer<void>>{};

int arrived = 0;
int running = 0;
int mostRunning = 0;

/// in memory: the default store keeps the keys on disk for the next run
final CacheStore claims = CacheStore(MemoryDriver());

Completer<void> gateOf(String id) => gates[id] ??= Completer<void>();

void open(String id) => gateOf(id).complete();

class QuietHandler extends ExceptionHandler {
  @override
  void report(Object error, StackTrace stackTrace) {}
}

class Arrive implements IDoxMiddleware {
  @override
  Object? handle(IDoxRequest req) {
    arrived++;
    return req;
  }
}

/// waits for the gate of the request
Future<Object?> work(DoxRequest req) async {
  String id = '${req.input('id')}';
  started.add(id);
  running++;
  mostRunning = math.max(mostRunning, running);
  try {
    await gateOf(id).future;
  } finally {
    running--;
  }
  if (req.input('fail') != null) throw StateError('broken');
  return id;
}

/// a stream that sends one part, then waits for the gate
Object streamed(DoxRequest req) {
  String id = '${req.input('id')}';
  started.add(id);
  return _parts(id);
}

Stream<List<int>> _parts(String id) async* {
  yield utf8.encode('first ');
  await gateOf(id).future;
  yield utf8.encode('last');
}

/// sends its answer itself, also after it returned
void takesOver(DoxRequest req) {
  req.takeOverResponse();
  String id = '${req.input('id')}';
  started.add(id);
  HttpResponse res = req.httpRequest.response;
  gateOf(id).future.then((_) {
    res.write(id);
    return res.close();
  });
}

/// holds the answer back until the gate `slow` opens
class SlowAfter implements IDoxNextMiddleware {
  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    DoxResponse res = await next();
    await gateOf('slow').future;
    return res;
  }
}

/// a short timeout, only for a request with the header `X-Short`
class ShortTimeout implements IDoxNextMiddleware {
  const ShortTimeout();

  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) =>
      req.header('x-short') == null
      ? next()
      : const RequestTimeout(Duration(milliseconds: 100)).handle(req, next);
}

/// between the single flight and the lane: waits for the gate `between`
class WaitBetween implements IDoxNextMiddleware {
  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    await gateOf('between').future;
    return next();
  }
}

class AnyVerifier implements WebhookVerifier {
  @override
  bool verify(DoxRequest req, List<int> body) => true;
}

int random(DoxRequest req) => req.input('id').hashCode % 3;

int level(DoxRequest req) {
  String text = req.header('x-level') ?? '0';
  if (text == 'bad') throw StateError('no level');
  return int.parse(text);
}

class TestRouter extends Router {
  @override
  List<dynamic> get middleware => <dynamic>[Arrive()];

  @override
  void register() {
    Route.get('/one', work).lane(max: 1, priority: level);
    Route.get('/three', work).lane(max: 3);
    Route.get(
      '/aging',
      work,
    ).lane(max: 1, priority: level, aging: const Duration(milliseconds: 200));
    Route.get('/default', work).lane(
      max: 1,
      defaultWait: const Duration(milliseconds: 100),
      maxWait: const Duration(milliseconds: 300),
    );
    Route.get('/small', work).lane(max: 1, maxWaiting: 2);
    Route.get('/shared-a', work).lane(name: 'gpu', max: 2);
    Route.get('/shared-b', work).lane(name: 'gpu', max: 2);
    Route.get(
      '/timeout',
      work,
    ).lane(max: 1).timeout(const Duration(milliseconds: 300));
    Route.get(
      '/stuck',
      work,
    ).lane(max: 1, maxRun: const Duration(milliseconds: 400));
    Route.get('/stream', streamed).lane(max: 1);
    Route.get('/merged', work).singleFlight().lane(max: 1);
    Route.get('/storm', (DoxRequest req) async {
      running++;
      mostRunning = math.max(mostRunning, running);
      int kind = int.parse('${req.input('id')}') % 5;
      try {
        await Future<void>.delayed(Duration(milliseconds: 1 + kind * 4));
      } finally {
        running--;
      }
      if (kind == 1) throw StateError('broken');
      if (kind == 2) abort(404);
      if (kind == 3) return Stream<List<int>>.value(<int>[65]);
      return 'ok';
    }).lane(max: 3, priority: random).timeout(const Duration(milliseconds: 60));
    Route.resource('/things', ThingController()).lane(max: 1);
    Route.get('/free', work);
    Route.get(
      '/merged-level',
      work,
    ).singleFlight().lane(name: 'merged-level', max: 1, priority: level);
    Route.get('/merged-between', <dynamic>[
      SingleFlight(),
      WaitBetween(),
      PriorityLane(name: 'merged-level', max: 1, priority: level),
      work,
    ]);
    Route.get('/merged-short', work)
        .singleFlight(maxWait: const Duration(milliseconds: 500))
        .lane(max: 2, maxWait: const Duration(seconds: 5));
    Route.get('/merged-hold', work).lane(name: 'merged-late', max: 1);
    Route.get('/merged-late', <dynamic>[
      SlowAfter(),
      const ShortTimeout(),
      work,
    ]).singleFlight().lane(name: 'merged-late', max: 1);
    Route.get('/takes-over', takesOver).lane(max: 1);
    Route.get(
      '/file',
      (DoxRequest req) =>
          StreamFile(ContentType.text, streamed(req) as Stream<List<int>>),
    ).lane(max: 1);
    Route.get('/retry', work).lane(max: 1);
    Route.get('/average', work).lane(max: 1);
    Route.get('/late-hold', work).lane(name: 'late', max: 1);
    Route.get('/late', <dynamic>[
      SlowAfter(),
      const RequestTimeout(Duration(milliseconds: 100)),
      work,
    ]).lane(name: 'late', max: 1);
    Route.get('/claimed', work)
        .idempotent(claimTtl: const Duration(seconds: 1), cacheStore: claims)
        .lane(max: 1);
    Route.webhook(
      '/hook',
      work,
      verifier: AnyVerifier(),
      eventIdHeader: 'X-Event',
      claimTtl: const Duration(seconds: 1),
      cacheStore: claims,
    ).lane(max: 1);
  }
}

class ThingController {
  Future<Object?> index(DoxRequest req) => work(req);
  Future<Object?> show(DoxRequest req, String id) => work(req);
}

/// the reason of a test where the server must see a closed HTTP/1.1
/// connection, else null
final String? skipNotSeen = testServerName == '' || testServerName == 'dox'
    ? null
    : 'only dox_http_server sees a client that closes';

void main() {
  late DoxTestClient client;

  setUpAll(() async {
    // not DoxTestClient.start: that is always the default server
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        routers: <Router>[TestRouter()],
        exceptionHandler: QuietHandler(),
      ),
    );
    client = DoxTestClient(
      Uri.parse('http://127.0.0.1:${Dox().server.httpServer.port}'),
    );
  });

  tearDownAll(() => client.close());

  setUp(() {
    started = <String>[];
    gates = <String, Completer<void>>{};
    arrived = 0;
    running = 0;
    mostRunning = 0;
  });

  /// open all gates, so no test leaves a full lane behind
  tearDown(() async {
    for (Completer<void> gate in gates.values) {
      if (!gate.isCompleted) gate.complete();
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
  });

  Future<void> until(bool Function() done, String what) async {
    Stopwatch watch = Stopwatch()..start();
    while (!done()) {
      if (watch.elapsed > const Duration(seconds: 10)) fail('no $what');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  /// send one request, and wait until it is in the lane
  Future<Future<TestResponse>> send(
    String path, {
    int? level,
    int? wait,
    DoxTestClient? to,
  }) async {
    int before = arrived;
    Future<TestResponse> res = (to ?? client).get(
      path,
      headers: <String, String>{
        if (level != null) 'X-Level': '$level',
        if (wait != null) 'X-Max-Wait-Ms': '$wait',
      },
    );
    await until(() => arrived > before, 'request at $path');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return res;
  }

  Future<void> start(String id) =>
      until(() => started.contains(id), 'start of $id (started: $started)');

  /// a request on a raw socket, which a test can close
  Future<Socket> raw(String path) async {
    int before = arrived;
    Socket socket = await Socket.connect('127.0.0.1', client.baseUri.port);
    socket.listen((_) {}, onError: (_) {});
    // the same Host as the test client: SingleFlight compares it
    socket.write(
      'GET $path HTTP/1.1\r\nHost: ${client.baseUri.authority}\r\n\r\n',
    );
    await socket.flush();
    await until(() => arrived > before, 'raw request');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return socket;
  }

  test('at most max at the same time, and all get their answer', () async {
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      for (int i = 0; i < 12; i++) await send('/three?id=$i'),
    ];
    expect(started, <String>['0', '1', '2']);
    for (int i = 0; i < 12; i++) {
      await start('$i');
      open('$i');
    }
    List<TestResponse> all = await Future.wait(sent);
    for (int i = 0; i < 12; i++) {
      all[i].expectStatus(200).expectBody('$i');
    }
    expect(mostRunning, 3);
    // first come, first served
    expect(started, <String>[for (int i = 0; i < 12; i++) '$i']);
  });

  test('a higher priority goes first, then the one that came first', () async {
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      await send('/one?id=run'),
      await send('/one?id=low1'),
      await send('/one?id=low2', level: 0),
      await send('/one?id=high1', level: 5),
      await send('/one?id=mid', level: 2),
      await send('/one?id=high2', level: 5),
      await send('/one?id=below', level: -1),
      await send('/one?id=top', level: 9223372036854775807),
    ];
    List<String> order = <String>[
      ...<String>['run', 'top', 'high1', 'high2', 'mid', 'low1', 'low2'],
      'below',
    ];
    for (String id in order) {
      await start(id);
      open(id);
    }
    await Future.wait(sent);
    expect(started, order);
  });

  test('a low priority that waited long goes before a new high one', () async {
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      await send('/aging?id=run'),
      await send('/aging?id=low'),
      await send('/aging?id=high1', level: 1),
    ];
    // more than 1 priority x 200 ms
    await Future<void>.delayed(const Duration(milliseconds: 260));
    sent.add(await send('/aging?id=high2', level: 1));
    for (String id in <String>['run', 'high1', 'low', 'high2']) {
      await start(id);
      open(id);
    }
    await Future.wait(sent);
    expect(started, <String>['run', 'high1', 'low', 'high2']);
  });

  test('a deadline under the expected wait: 429 at once', () async {
    // one run of 400 ms tells how long a run takes. A lane of its own, so
    // the runs of other tests do not count.
    Future<TestResponse> first = await send('/things?id=a');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    open('a');
    await first;
    Future<TestResponse> b = await send('/things?id=b');
    Future<TestResponse> c = await send('/things?id=c', wait: 5000);
    Stopwatch watch = Stopwatch()..start();
    TestResponse no = await (await send('/things?id=d', wait: 300));
    expect(watch.elapsedMilliseconds, lessThan(250));
    no.expectStatus(429).expectHeader('retry-after', '1');
    expect(no.body, contains('lane_wait_too_long'));
    // about 800 ms are expected (two before the next one ends)
    Future<TestResponse> e = await send('/things?id=e', wait: 3000);
    for (String id in <String>['b', 'c', 'e']) {
      await start(id);
      open(id);
    }
    for (Future<TestResponse> res in <Future<TestResponse>>[b, c, e]) {
      (await res).expectStatus(200);
    }
    expect(started, <String>['a', 'b', 'c', 'e']);
  });

  test('all routes of a resource share the lane', () async {
    Future<TestResponse> a = await send('/things?id=a');
    Future<TestResponse> b = await send('/things/7?id=b');
    expect(started, <String>['a']);
    open('a');
    await start('b');
    open('b');
    (await a).expectStatus(200);
    (await b).expectStatus(200);
  });

  test('a deadline that passes in the queue: 429, and no run', () async {
    Future<TestResponse> a = await send('/default?id=a');
    Stopwatch watch = Stopwatch()..start();
    // the default of the route, then the cap of the route
    Future<TestResponse> b = await send('/default?id=b');
    Future<TestResponse> c = await send('/default?id=c', wait: 60000);
    (await b).expectStatus(429).expectHeader('retry-after', '1');
    expect(watch.elapsedMilliseconds, inInclusiveRange(95, 280));
    (await c).expectStatus(429);
    expect(watch.elapsedMilliseconds, inInclusiveRange(295, 1500));
    open('a');
    (await a).expectStatus(200);
    Future<TestResponse> d = await send('/default?id=d', wait: 0);
    await start('d');
    open('d');
    (await d).expectStatus(200);
    expect(started, <String>['a', 'd']);
  });

  test('0 means now or not at all, and a bad deadline is a 400', () async {
    Future<TestResponse> a = await send('/one?id=a', wait: 0);
    (await (await send('/one?id=b', wait: 0))).expectStatus(429);
    for (String bad in <String>['-1', '1.5', 'soon', '', '9' * 30]) {
      (await client.get(
        '/one?id=x',
        headers: <String, String>{'X-Max-Wait-Ms': bad},
      )).expectStatus(400);
    }
    open('a');
    (await a).expectStatus(200);
    expect(started, <String>['a']);
  });

  test('a full queue: 429 at once, also for a high priority', () async {
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      for (String id in <String>['a', 'b', 'c']) await send('/small?id=$id'),
    ];
    TestResponse no = await (await send('/small?id=d', level: 9));
    no.expectStatus(429);
    expect(int.parse(no.header('retry-after')!), greaterThanOrEqualTo(1));
    expect(no.body, contains('lane_full'));
    for (String id in <String>['a', 'b', 'c']) {
      await start(id);
      open(id);
    }
    for (Future<TestResponse> res in sent) {
      (await res).expectStatus(200);
    }
    expect(started, <String>['a', 'b', 'c']);
  });

  test(
    'a client that closes in the queue leaves it and never runs',
    skip: skipNotSeen,
    () async {
      Future<TestResponse> a = await send('/small?id=a');
      Socket gone = await raw('/small?id=gone');
      Future<TestResponse> c = await send('/small?id=c');
      (await (await send('/small?id=full'))).expectStatus(429);
      gone.destroy();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // its place in the queue is free
      Future<TestResponse> d = await send('/small?id=d');
      for (String id in <String>['a', 'c', 'd']) {
        await start(id);
        open(id);
      }
      for (Future<TestResponse> res in <Future<TestResponse>>[a, c, d]) {
        (await res).expectStatus(200);
      }
      expect(started, <String>['a', 'c', 'd']);
    },
  );

  test('a throw frees the slot, also in the priority function', () async {
    for (int i = 0; i < 3; i++) {
      Future<TestResponse> res = await send('/one?id=f$i&fail=1');
      await start('f$i');
      open('f$i');
      (await res).expectStatus(500);
      (await client.get(
        '/one?id=x',
        headers: <String, String>{'X-Level': 'bad'},
      )).expectStatus(500);
    }
    Future<TestResponse> next = await send('/one?id=n');
    await start('n');
    open('n');
    (await next).expectStatus(200);
  });

  test('a timeout: the slot is free when the controller ends', () async {
    Future<TestResponse> a = await send('/timeout?id=a');
    Future<TestResponse> b = await send('/timeout?id=b');
    (await a).expectStatus(503);
    // b had its timeout in the queue: it never runs
    (await b).expectStatus(503);
    // the work of a still runs, so max stays true
    Future<TestResponse> c = await send('/timeout?id=c');
    expect(started, <String>['a']);
    open('a');
    await start('c');
    open('c');
    (await c).expectStatus(200);
    expect(started, <String>['a', 'c']);
    expect(mostRunning, 1);
  });

  test('a run that never ends loses its slot after maxRun, once', () async {
    Future<TestResponse> a = await send('/stuck?id=a');
    Future<TestResponse> b = await send('/stuck?id=b');
    Future<TestResponse> c = await send('/stuck?id=c');
    await start('b');
    // the late end of a does not free the slot of b
    open('a');
    (await a).expectStatus(200);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(started, <String>['a', 'b']);
    open('b');
    await start('c');
    open('c');
    (await b).expectStatus(200);
    (await c).expectStatus(200);
  });

  test('a client that leaves during the run: the slot is free after', () async {
    Socket gone = await raw('/one?id=a');
    await start('a');
    gone.destroy();
    Future<TestResponse> b = await send('/one?id=b');
    expect(started, <String>['a']);
    open('a');
    await start('b');
    open('b');
    (await b).expectStatus(200);
  });

  test('a stream has its slot until it ends or its client leaves', () async {
    Future<TestResponse> a = await send('/stream?id=a');
    Future<TestResponse> b = await send('/stream?id=b');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(started, <String>['a']);
    open('a');
    (await a).expectBody('first last');
    await start('b');
    open('b');
    (await b).expectBody('first last');

    Socket gone = await raw('/stream?id=c');
    await start('c');
    gone.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    open('c');
    Future<TestResponse> d = await send('/stream?id=d');
    await start('d');
    open('d');
    (await d).expectBody('first last');
  });

  test('two routes with one name share the lane', () async {
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      await send('/shared-a?id=a'),
      await send('/shared-b?id=b'),
      await send('/shared-a?id=c'),
      await send('/shared-b?id=d'),
    ];
    expect(started, <String>['a', 'b']);
    for (String id in <String>['a', 'b', 'c', 'd']) {
      await start(id);
      open(id);
    }
    await Future.wait(sent);
    expect(started, <String>['a', 'b', 'c', 'd']);
    expect(mostRunning, 2);
  });

  test('a merged request does not get the 429 of another deadline', () async {
    Future<TestResponse> a = await send('/merged?id=a');
    Future<TestResponse> first = await send('/merged?id=b', wait: 150);
    Future<TestResponse> second = await send('/merged?id=b');
    (await first).expectStatus(429);
    open('a');
    await start('b');
    open('b');
    (await a).expectStatus(200);
    (await second).expectStatus(200).expectBody('b');
  });

  for (bool leaves in <bool>[false, true]) {
    test(
      'merged requests stay merged when the first one '
      '${leaves ? 'leaves' : 'gets a 429'} in the queue',
      skip: leaves ? skipNotSeen : null,
      () async {
        Future<TestResponse> a = await send('/merged?id=a');
        Socket? gone;
        Future<TestResponse>? first;
        if (leaves) {
          gone = await raw('/merged?id=b');
        } else {
          first = await send('/merged?id=b', wait: 300);
        }
        List<Future<TestResponse>> rest = <Future<TestResponse>>[
          for (int i = 0; i < 10; i++) await send('/merged?id=b'),
        ];
        gone?.destroy();
        if (first != null) (await first).expectStatus(429);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        open('a');
        await start('b');
        open('b');
        (await a).expectStatus(200);
        for (Future<TestResponse> res in rest) {
          (await res).expectStatus(200).expectBody('b');
        }
        expect(started, <String>['a', 'b']);
      },
    );
  }

  test('merged requests all end at their own deadline', () async {
    List<int> ends = <int>[];
    Future<void> timed(String id) async {
      Stopwatch watch = Stopwatch()..start();
      TestResponse res = await (await send('/merged?id=$id', wait: 500));
      ends.add(watch.elapsedMilliseconds);
      res.expectStatus(429);
      expect(int.parse(res.header('retry-after')!), greaterThan(0));
    }

    Future<TestResponse> a = await send('/merged?id=a');
    Future<TestResponse> patient = await send('/merged?id=b');
    // behind a first one that waits longer, then with a first one of them
    for (String id in <String>['b', 'c']) {
      ends.clear();
      await Future.wait(<Future<void>>[for (int i = 0; i < 6; i++) timed(id)]);
      expect(ends, hasLength(6));
      expect(ends, everyElement(inInclusiveRange(480, 900)));
    }
    open('a');
    await start('b');
    // the run started: a merged request with 0 gets its answer
    Future<TestResponse> now = await send('/merged?id=b', wait: 0);
    open('b');
    (await a).expectStatus(200);
    (await patient).expectBody('b');
    (await now).expectStatus(200).expectBody('b');
    expect(started, <String>['a', 'b']);
  });

  test('a merged request: 0 is a 429 at once, a bad deadline a 400', () async {
    Future<TestResponse> a = await send('/merged?id=a');
    Future<TestResponse> b = await send('/merged?id=b');
    Stopwatch watch = Stopwatch()..start();
    (await (await send('/merged?id=b', wait: 0))).expectStatus(429);
    (await client.get(
      '/merged?id=b',
      headers: <String, String>{'X-Max-Wait-Ms': 'x'},
    )).expectStatus(400);
    expect(watch.elapsedMilliseconds, lessThan(1000));
    open('a');
    open('b');
    (await a).expectStatus(200);
    (await b).expectStatus(200);
  });

  test('the wait in the lane does not end the merge', () async {
    List<Future<TestResponse>> hold = <Future<TestResponse>>[
      await send('/merged-short?id=a1'),
      await send('/merged-short?id=a2'),
    ];
    List<Future<TestResponse>> all = <Future<TestResponse>>[
      for (int i = 0; i < 10; i++) await send('/merged-short?id=b'),
    ];
    // longer than the 500 ms of the single flight
    await Future<void>.delayed(const Duration(milliseconds: 900));
    open('a1');
    open('a2');
    await start('b');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    open('b');
    await Future.wait(hold);
    for (Future<TestResponse> res in all) {
      (await res).expectStatus(200).expectBody('b');
    }
    expect(started, <String>['a1', 'a2', 'b']);
  });

  test('maxWait of the single flight still ends a merge that runs', () async {
    Future<TestResponse> first = await send('/merged-short?id=b');
    Future<TestResponse> second = await send('/merged-short?id=b');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(started, <String>['b']);
    // the first run does not end: the second request runs itself
    await until(() => started.length == 2, 'second run');
    open('b');
    (await first).expectStatus(200);
    (await second).expectStatus(200);
  });

  test(
    'a merged request that is the new first one keeps its arrival',
    () async {
      Future<TestResponse> a = await send('/merged?id=a');
      Stopwatch watch = Stopwatch()..start();
      Future<TestResponse> first = await send('/merged?id=b', wait: 200);
      Future<TestResponse> second = await send('/merged?id=b', wait: 400);
      (await first).expectStatus(429);
      (await second).expectStatus(429);
      expect(watch.elapsedMilliseconds, inInclusiveRange(380, 560));
      open('a');
      (await a).expectStatus(200);
    },
  );

  group('the priority of merged requests:', () {
    /// open the gates in [order], and expect that the runs start like that
    Future<void> runsIn(List<String> order) async {
      for (String id in order) {
        await start(id);
        expect(started.last, id);
        open(id);
      }
      expect(started, order);
    }

    test('a higher one moves the group forward', () async {
      List<Future<TestResponse>> sent = <Future<TestResponse>>[
        await send('/merged-level?id=a'),
        await send('/merged-level?id=low1'),
        await send('/merged-level?id=low2'),
        await send('/merged-level?id=paid', level: 1),
        await send('/merged-level?id=x'),
      ];
      Future<TestResponse> x = await send(
        '/merged-level?id=x',
        level: 1,
        wait: 1000,
      );
      open('a');
      // not before the paid one that came first
      await start('paid');
      open('paid');
      await start('x');
      open('x');
      // its deadline holds, with the low ones still in the queue
      (await x).expectStatus(200).expectBody('x');
      for (String id in <String>['low1', 'low2']) {
        await start(id);
        open(id);
      }
      for (Future<TestResponse> res in sent) {
        (await res).expectStatus(200);
      }
      expect(started, <String>['a', 'paid', 'x', 'low1', 'low2']);
    });

    test('a group does not pass an equal priority that came first', () async {
      List<Future<TestResponse>> sent = <Future<TestResponse>>[
        await send('/merged-level?id=a'),
        await send('/merged-level?id=x'),
        await send('/merged-level?id=paid', level: 1),
        // its own arrival counts, not the one of the first x
        await send('/merged-level?id=x', level: 1),
      ];
      await runsIn(<String>['a', 'paid', 'x']);
      for (Future<TestResponse> res in sent) {
        (await res).expectStatus(200);
      }
    });

    test('a lower or an equal one does not move it', () async {
      List<Future<TestResponse>> sent = <Future<TestResponse>>[
        await send('/merged-level?id=a'),
        await send('/merged-level?id=low'),
        await send('/merged-level?id=x', level: 5),
        await send('/merged-level?id=mid', level: 5),
        await send('/merged-level?id=x'),
        await send('/merged-level?id=x', level: 5),
        await send('/merged-level?id=low'),
      ];
      await runsIn(<String>['a', 'x', 'mid', 'low']);
      for (Future<TestResponse> res in sent) {
        (await res).expectStatus(200);
      }
    });

    test('one with no time does not move it', () async {
      List<Future<TestResponse>> sent = <Future<TestResponse>>[
        await send('/merged-level?id=a'),
        await send('/merged-level?id=low'),
        await send('/merged-level?id=x'),
      ];
      (await (await send(
        '/merged-level?id=x',
        level: 5,
        wait: 0,
      ))).expectStatus(429);
      await runsIn(<String>['a', 'low', 'x']);
      for (Future<TestResponse> res in sent) {
        (await res).expectStatus(200);
      }
    });

    test('it holds when the first one leaves the queue', () async {
      List<Future<TestResponse>> sent = <Future<TestResponse>>[
        await send('/merged-level?id=a'),
        await send('/merged-level?id=low'),
      ];
      Future<TestResponse> first = await send('/merged-level?id=x', wait: 200);
      sent.add(await send('/merged-level?id=x'));
      sent.add(await send('/merged-level?id=x', level: 1));
      (await first).expectStatus(429);
      await runsIn(<String>['a', 'x', 'low']);
      for (Future<TestResponse> res in sent) {
        (await res).expectStatus(200);
      }
    });

    test('it holds before the first one is in the lane', () async {
      List<Future<TestResponse>> sent = <Future<TestResponse>>[
        await send('/merged-level?id=a'),
        await send('/merged-level?id=low'),
        await send('/merged-between?id=x'),
        await send('/merged-between?id=x', level: 1),
      ];
      open('between');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await runsIn(<String>['a', 'x', 'low']);
      for (Future<TestResponse> res in sent) {
        (await res).expectStatus(200);
      }
    });
  });

  test('merged requests do not get the 503 of the first one', () async {
    Future<TestResponse> a = await send('/merged-hold?id=a');
    int before = arrived;
    Future<TestResponse> first = client.get(
      '/merged-late?id=b',
      headers: <String, String>{'X-Short': '1'},
    );
    await until(() => arrived > before, 'first');
    List<Future<TestResponse>> rest = <Future<TestResponse>>[
      for (int i = 0; i < 3; i++) await send('/merged-late?id=b'),
    ];
    // the first one has its timeout, but its 503 is not sent yet
    await Future<void>.delayed(const Duration(milliseconds: 200));
    open('a');
    await start('b');
    open('b');
    open('slow');
    (await a).expectStatus(200);
    (await first).expectStatus(503);
    for (Future<TestResponse> res in rest) {
      (await res).expectStatus(200).expectBody('b');
    }
    expect(started, <String>['a', 'b']);
  });

  test(
    'a handler that sends the answer itself has its slot until then',
    () async {
      Future<TestResponse> a = await send('/takes-over?id=a');
      Future<TestResponse> b = await send('/takes-over?id=b');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(started, <String>['a']);
      open('a');
      (await a).expectBody('a');
      await start('b');
      open('b');
      (await b).expectBody('b');
    },
  );

  test('a StreamFile has its slot until it ends', () async {
    Future<TestResponse> a = await send('/file?id=a');
    Future<TestResponse> b = await send('/file?id=b');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(started, <String>['a']);
    open('a');
    (await a).expectBody('first last');
    await start('b');
    open('b');
    (await b).expectBody('first last');
  });

  test('Retry-After is the expected wait', () async {
    Future<TestResponse> a = await send('/retry?id=a');
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    open('a');
    await a;
    Future<TestResponse> b = await send('/retry?id=b');
    Future<TestResponse> c = await send('/retry?id=c');
    // 2 runs of 1.2 s
    (await (await send(
      '/retry?id=d',
      wait: 100,
    ))).expectStatus(429).expectHeader('retry-after', '3');
    open('b');
    open('c');
    await Future.wait(<Future<TestResponse>>[b, c]);
  });

  test('one fast run does not make the expected wait short', () async {
    Future<TestResponse> a = await send('/average?id=a');
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    open('a');
    await a;
    open('b');
    await (await send('/average?id=b'));
    Future<TestResponse> c = await send('/average?id=c');
    // approximately 880 ms are expected
    Stopwatch watch = Stopwatch()..start();
    (await (await send('/average?id=d', wait: 700))).expectStatus(429);
    expect(watch.elapsedMilliseconds, lessThan(500));
    open('c');
    await c;
  });

  test('a timeout in the queue: no run, also when its 503 is late', () async {
    Future<TestResponse> a = await send('/late-hold?id=a');
    Future<TestResponse> b = await send('/late?id=b');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    open('a');
    (await a).expectStatus(200);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(started, <String>['a']);
    open('slow');
    (await b).expectStatus(503);
    Future<TestResponse> c = await send('/late-hold?id=c');
    await start('c');
    open('c');
    (await c).expectStatus(200);
  });

  for (String kind in <String>['idempotent', 'webhook']) {
    /// one request with the key [key]
    Future<Future<TestResponse>> claim(String id, String key) async {
      int before = arrived;
      Future<TestResponse> res = kind == 'webhook'
          ? client.post(
              '/hook?id=$id',
              headers: <String, String>{'X-Event': key},
            )
          : client.get(
              '/claimed?id=$id',
              headers: <String, String>{'Idempotency-Key': key},
            );
      await until(() => arrived > before, 'request $id');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return res;
    }

    test('$kind: the wait in the queue does not use up the claim', () async {
      Future<TestResponse> a = await claim('a', '$kind-1');
      Future<TestResponse> b = await claim('b', '$kind-2');
      // the claim of b ends in the queue
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      open('a');
      await start('b');
      (await (await claim('b', '$kind-2'))).expectStatus(409);
      open('b');
      (await a).expectStatus(200);
      (await b).expectStatus(200);
      (await (await claim('b', '$kind-2'))).expectStatus(200);
      expect(started, <String>['a', 'b']);
    });

    test('$kind: a claim that still lives starts again with the run', () async {
      Future<TestResponse> a = await claim('a', '$kind-3');
      Future<TestResponse> b = await claim('b', '$kind-4');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      open('a');
      await start('b');
      // more than 1 s after the arrival, less after the start
      await Future<void>.delayed(const Duration(milliseconds: 650));
      (await (await claim('b', '$kind-4'))).expectStatus(409);
      open('b');
      (await a).expectStatus(200);
      (await b).expectStatus(200);
      expect(started, <String>['a', 'b']);
    });

    test('$kind: a retry that took the key in the queue runs alone', () async {
      Future<TestResponse> a = await claim('a', '$kind-5');
      Future<TestResponse> b = await claim('b', '$kind-6');
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      Future<TestResponse> retry = await claim('b', '$kind-6');
      open('a');
      (await a).expectStatus(200);
      (await b).expectStatus(409);
      await start('b');
      open('b');
      (await retry).expectStatus(200);
      expect(started, <String>['a', 'b']);
    });
  }

  test('a route with no lane has no limit', () async {
    List<Future<TestResponse>> sent = <Future<TestResponse>>[
      for (int i = 0; i < 8; i++) await send('/free?id=$i', wait: 0),
    ];
    expect(started, hasLength(8));
    for (int i = 0; i < 8; i++) {
      open('$i');
    }
    for (Future<TestResponse> res in sent) {
      (await res).expectStatus(200);
    }
    RouteData free = Route().routes.firstWhere(
      (RouteData route) => route.path == '/free',
    );
    expect(free.usesNext, isFalse);
  });

  test('no slot is lost in a mix of errors, timeouts and clients that '
      'leave', () async {
    math.Random random = math.Random(7);
    Map<int, int> statuses = <int, int>{};
    Future<void> one(int id) async {
      await Future<void>.delayed(Duration(milliseconds: random.nextInt(300)));
      if (id % 4 == 0) {
        Socket socket = await Socket.connect('127.0.0.1', client.baseUri.port);
        socket.listen((_) {}, onError: (_) {});
        socket.write('GET /storm?id=$id HTTP/1.1\r\nHost: a\r\n\r\n');
        await socket.flush();
        await Future<void>.delayed(Duration(milliseconds: random.nextInt(30)));
        socket.destroy();
        return;
      }
      TestResponse res = await client.get(
        '/storm?id=$id',
        headers: <String, String>{
          if (id.isOdd) 'X-Max-Wait-Ms': '${random.nextInt(40)}',
        },
      );
      statuses[res.status] = (statuses[res.status] ?? 0) + 1;
    }

    await Future.wait(<Future<void>>[for (int i = 0; i < 600; i++) one(i)]);
    await until(() => running == 0, 'end of the storm');
    expect(mostRunning, 3);
    expect(statuses.keys, containsAll(<int>[200, 404, 429, 500, 503]));
    // all 3 slots are there: 3 requests that do not wait start together
    await Future<void>.delayed(const Duration(milliseconds: 100));
    mostRunning = 0;
    List<TestResponse> last = await Future.wait(<Future<TestResponse>>[
      for (int i = 0; i < 3; i++)
        client.get(
          '/storm?id=4',
          headers: <String, String>{'X-Max-Wait-Ms': '0'},
        ),
    ]);
    for (TestResponse res in last) {
      res.expectStatus(200);
    }
    expect(mostRunning, 3);
  });

  test('refuses options that can not work', () {
    expect(() => PriorityLane(max: 0), throwsArgumentError);
    expect(() => PriorityLane(max: 1, name: ''), throwsArgumentError);
    expect(() => PriorityLane(max: 1, maxWaiting: -1), throwsArgumentError);
    expect(
      () => PriorityLane(max: 1, maxWait: Duration.zero),
      throwsArgumentError,
    );
    expect(
      () => PriorityLane(max: 1, aging: Duration.zero),
      throwsArgumentError,
    );
    expect(
      () => PriorityLane(max: 1, maxRun: Duration.zero),
      throwsArgumentError,
    );
    expect(
      () => PriorityLane(max: 1, defaultWait: const Duration(minutes: 2)),
      throwsArgumentError,
    );
  });

  group('own server', () {
    setUpAll(() => client.close());
    setUp(() => Route().setRoutes(<RouteData>[]));
    tearDown(() async {
      DoxIsolate().killAll();
      await Dox().server.close();
      Route().setRoutes(<RouteData>[]);
    });

    Future<void> startApp() => startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        http2: !onDartIo,
      ),
    );

    Matcher failsWith(String text) => throwsA(
      isA<StateError>().having(
        (StateError e) => e.message,
        'message',
        contains(text),
      ),
    );

    test('the start fails for two lanes on one route', () async {
      Route.get('/twice', work).lane(max: 1).lane(name: 'b', max: 2);
      await expectLater(startApp(), failsWith('GET /twice has PriorityLane 2'));
    });

    test('the start fails for a RequestTimeout after the lane', () async {
      const RequestTimeout limit = RequestTimeout(Duration(seconds: 1));
      Route.get('/after', <dynamic>[PriorityLane(max: 1), limit, work]);
      await expectLater(
        startApp(),
        failsWith('GET /after has a RequestTimeout after'),
      );
      Route().setRoutes(<RouteData>[]);
      Route.get('/before', <dynamic>[limit, PriorityLane(max: 1), work]);
      Route.get('/method', work).lane(max: 1).timeout(limit.duration);
      await startApp();
    });

    test('the start fails for one name with two limits', () async {
      Route.get('/a', work).lane(name: 'gpu', max: 1);
      Route.get('/b', work).lane(name: 'gpu', max: 2);
      await expectLater(startApp(), failsWith('the lane "gpu"'));
    });

    test('the route works in more than one isolate', () async {
      Route.get(
        '/isolates',
        (DoxRequest req) => 'ok',
      ).lane(name: 'many', max: 1, priority: level);
      // the value of the first start in this process stays, so set it again
      Dox().totalIsolate(3);
      addTearDown(() => Dox().totalIsolate(1));
      IsolatePorts isolates = IsolatePorts();
      await startHttpServer(
        AppConfig(
          appKey: testAppKey,
          // not port 0: each isolate would get a port of its own
          serverPort: await freePort(),
          totalIsolate: 3,
          providers: <DoxProvider>[isolates.provider],
        ),
      );
      List<int> ports = await isolates.all(3);
      expect(ports, hasLength(3));
      expect(ports.toSet(), hasLength(1));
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
    });

    test(
      'HTTP/2: a stream reset in the queue leaves it',
      skip: skipOnDartIo('http2 is set on the server in the binder'),
      () async {
        Route.get('/h2', <dynamic>[Arrive(), work]).lane(max: 1);
        await startApp();
        Socket socket = await Socket.connect(
          '127.0.0.1',
          Dox().server.httpServer.port,
        );
        ClientTransportConnection c = ClientTransportConnection.viaSocket(
          socket,
        );
        Future<ClientTransportStream> call(String id) async {
          int before = arrived;
          ClientTransportStream s = c.makeRequest(<Header>[
            Header.ascii(':method', 'GET'),
            Header.ascii(':scheme', 'http'),
            Header.ascii(':path', '/h2?id=$id'),
            Header.ascii(':authority', 'localhost'),
          ], endStream: true);
          s.incomingMessages.listen((_) {}, onError: (_) {});
          await until(() => arrived > before, 'h2 request');
          return s;
        }

        await call('a');
        ClientTransportStream gone = await call('gone');
        await call('c');
        gone.terminate();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        open('a');
        await start('c');
        open('c');
        expect(started, <String>['a', 'c']);
        await c.terminate();
        socket.destroy();
      },
    );
  });
}
