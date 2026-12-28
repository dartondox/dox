import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dox_cache/dox_cache.dart' show MemoryDriver;
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/response/resumable_stream.dart'
    show ResumableStreams;
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';
import '../utils/isolate_ports.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';
import 'resumable_stream_test.dart' show QuietHandler, Reader, until;

/// A source for each key. It works until [finish], an error, or the end of
/// its cancel.
class Source {
  Source(this.key) {
    starts.add(key);
    running++;
    most = math.max(most, running);
    events
      ..onCancel = _stopped
      ..add(ServerSentEvent('1'));
  }

  static final List<String> starts = <String>[];
  static final Map<String, Source> all = <String, Source>{};
  static int running = 0;
  static int most = 0;

  /// a cancel waits for it
  static Completer<void>? slowCancel;

  final String key;
  final StreamController<ServerSentEvent> events =
      StreamController<ServerSentEvent>();
  bool _ended = false;

  static Stream<ServerSentEvent> open(String key) =>
      (all[key] = Source(key)).events.stream;

  void _end() {
    if (_ended) return;
    _ended = true;
    running--;
  }

  Future<void> _stopped() async {
    if (!_ended) await slowCancel?.future;
    _end();
  }

  void finish() {
    _end();
    unawaited(events.close());
  }

  void fail() {
    _end();
    events.addError(StateError('model'));
  }
}

final CacheStore claims = CacheStore(MemoryDriver());

/// runs of the controller of `/merged/{key}`
int asked = 0;

/// the work of `/other/{key}`, which gives no stream
Completer<void> other = Completer<void>();

Future<DoxResponse> answer(DoxRequest req, String key) =>
    resumableStream(req, () => Source.open(key), key: key);

Future<DoxResponse> shortAnswer(DoxRequest req, String key) => resumableStream(
  req,
  () => Source.open(key),
  key: key,
  resumeWithin: const Duration(milliseconds: 400),
);

/// events of 10 ms: the isolate, the most sources that ran in it
int _here = 0;
int _mostHere = 0;

Stream<ServerSentEvent> _ticks() async* {
  _here++;
  _mostHere = math.max(_mostHere, _here);
  try {
    for (int i = 1; i <= 30; i++) {
      yield ServerSentEvent('$i isolate=${Dox().isolateId} most=$_mostHere');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  } finally {
    _here--;
  }
}

/// a source with no end
Stream<ServerSentEvent> _endless() async* {
  for (int i = 1; ; i++) {
    yield ServerSentEvent('$i isolate=${Dox().isolateId}');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<DoxResponse> _held(DoxRequest req, String key) async =>
    (await resumableStream(
      req,
      _endless,
      key: key,
    )).header('X-Isolate', '${Dox().isolateId}');

Future<DoxResponse> _ticking(DoxRequest req, String key) async =>
    (await resumableStream(
      req,
      _ticks,
      key: key,
      resumeWithin: const Duration(seconds: 2),
    )).header('X-Isolate', '${Dox().isolateId}');

void main() {
  Future<Reader> get(
    String path, {
    String? after,
    int? wait,
    String method = 'GET',
    int? port,
    Map<String, String> headers = const <String, String>{},
  }) => Reader.open(
    path,
    after: after,
    method: method,
    port: port,
    headers: <String, String>{
      ...headers,
      if (wait != null) 'X-Max-Wait-Ms': '$wait',
    },
  );

  group('one isolate', () {
    setUpAll(() async {
      Route().setRoutes(<RouteData>[]);
      Route.get('/one/{key}', answer).lane(max: 1, resumable: true);
      Route.get('/short/{key}', shortAnswer).lane(max: 1, resumable: true);
      Route.get('/three/{key}', shortAnswer).lane(max: 3, resumable: true);
      Route.get('/plain/{key}', answer).lane(max: 1);
      Route.get(
        '/throws/{key}',
        (DoxRequest req, String key) =>
            resumableStream(req, () => throw StateError('no'), key: key),
      ).lane(name: 'throws', max: 1, resumable: true);
      Route.get(
        '/after-throw/{key}',
        answer,
      ).lane(name: 'throws', max: 1, resumable: true);
      Route.get(
        '/few/{key}',
        (DoxRequest req, String key) => resumableStream(
          req,
          () => Source.open(key),
          key: key,
          maxStreams: 1,
        ),
      ).lane(max: 2, resumable: true);
      Route.get(
        '/gpu/{key}',
        answer,
      ).lane(name: 'gpu', max: 1, resumable: true);
      Route.get('/other/{key}', (DoxRequest req, String key) async {
        await other.future;
        return key;
      }).lane(name: 'gpu', max: 1);
      Route.get('/merged/{key}', (DoxRequest req, String key) {
            asked++;
            return answer(req, key);
          })
          .singleFlight()
          .lane(max: 1, resumable: true)
          .timeout(const Duration(milliseconds: 600));
      Route.post('/claimed/{key}', answer)
          .idempotent(cacheStore: claims, claimTtl: const Duration(seconds: 1))
          .lane(max: 1, resumable: true)
          .timeout(const Duration(seconds: 5));
      await startHttpServer(
        AppConfig(
          appKey: testAppKey,
          serverPort: 0,
          totalIsolate: 1,
          exceptionHandler: QuietHandler(),
        ),
      );
    });

    tearDownAll(() => Dox().server.close());

    setUp(() {
      ResumableStreams.instance.open();
      QuietHandler.reported.clear();
      Source.starts.clear();
      Source.all.clear();
      Source.running = 0;
      Source.most = 0;
      asked = 0;
      Source.slowCancel = null;
      other = Completer<void>();
    });

    // it frees all slots, so no test leaves a full lane behind
    tearDown(() async {
      ResumableStreams.instance.close();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });

    test('clients that ask and leave: one source at a time', () async {
      for (int i = 0; i < 8; i++) {
        Reader r = await get('/one/k$i', wait: i == 0 ? null : 60);
        if (i == 0) {
          await r.count(1);
        } else {
          expect(r.status, 429);
          expect(r.response.headers.value('retry-after'), isNotNull);
        }
        await r.leave();
      }
      expect(Source.starts, <String>['k0']);
      // these have the time to wait: one after the other
      List<Future<Reader>> waiting = <Future<Reader>>[
        for (int i = 0; i < 5; i++) get('/one/w$i'),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(Source.starts, hasLength(1));
      for (int i = 0; i < 6; i++) {
        await until(() => Source.starts.length == i + 1);
        Source.all[Source.starts.last]!.finish();
      }
      for (Reader r in await Future.wait(waiting)) {
        await r.end;
        expect(r.numbers, <int>[1]);
      }
      expect(Source.most, 1);
    });

    test('a client that comes back and a second reader do not wait', () async {
      Reader a = await get('/one/a');
      await a.count(1);
      await a.leave();
      // somebody waits already
      Future<Reader> b = get('/one/b');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      Reader back = await get('/one/a', after: a.ids[0], wait: 0);
      Reader second = await get('/one/a', wait: 0);
      expect(<int>[back.status, second.status], <int>[200, 200]);
      Source.all['a']!.events.add(ServerSentEvent('2'));
      await back.count(1);
      await second.count(2);
      expect(back.numbers, <int>[2]);
      expect(second.numbers, <int>[1, 2]);
      // the readers leave: the slot stays with the source
      await back.leave();
      await second.leave();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(Source.starts, <String>['a']);
      Source.all['a']!.finish();
      expect((await b).status, 200);
      // the ended one can still be read, while `b` has the slot
      expect((await get('/one/a', wait: 0)).status, 200);
      expect(Source.starts, <String>['a', 'b']);
    });

    test('a Last-Event-ID of no stream: 410, no start, no slot', () async {
      for (String id in <String>['0123456789ab-3', 'bad']) {
        expect((await get('/one/x', after: id)).status, 410);
      }
      expect(Source.starts, isEmpty);
      Reader a = await get('/one/a', wait: 0);
      expect(a.status, 200);
      await a.count(1);
      // also with a full lane, and with the id of another stream
      for (String id in <String>['0123456789ab-3', a.ids[0]]) {
        expect((await get('/one/x', after: id, wait: 0)).status, 410);
      }
      expect((await get('/one/x', after: '', wait: 0)).status, 429);
      expect(Source.starts, <String>['a']);
    });

    test('a Last-Event-ID does not skip the lane of other work', () async {
      Reader a = await get('/gpu/a');
      await a.count(1);
      // one lane for the sources and for the requests of another route
      expect((await get('/other/b', wait: 0)).status, 429);
      expect((await get('/other/b', after: a.ids[0], wait: 0)).status, 429);
      Source.all['a']!.finish();
      await a.end;
      Future<Reader> work = get('/other/b', wait: 0);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((await get('/gpu/c', wait: 0)).status, 429);
      expect((await get('/gpu/a', wait: 0)).status, 200);
      other.complete();
      expect((await work).status, 200);
      expect((await get('/gpu/c', wait: 0)).status, 200);
    });

    test('two that wait for one stream: one start, both read', () async {
      Reader a = await get('/one/a');
      await a.count(1);
      List<Future<Reader>> same = <Future<Reader>>[
        for (int i = 0; i < 3; i++) get('/one/same'),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 100));
      Source.all['a']!.finish();
      // none waits for the end of the source
      for (Reader r in await Future.wait(same)) {
        await r.count(1);
      }
      expect(Source.starts, <String>['a', 'same']);
      expect((await get('/one/b', wait: 0)).status, 429);
      Source.all['same']!.finish();
      await until(() => Source.running == 0);
      expect((await get('/one/b', wait: 0)).status, 200);
    });

    test('an error frees the slot, also one before the stream', () async {
      Reader a = await get('/one/a');
      await a.count(1);
      Source.all['a']!.fail();
      await a.end;
      expect((await get('/one/b', wait: 0)).status, 200);
      for (int i = 0; i < 3; i++) {
        expect((await get('/throws/$i', wait: 0)).status, 500);
      }
      expect((await get('/after-throw/x', wait: 0)).status, 200);
    });

    test('too many streams: 503, and the slot is free', () async {
      Reader a = await get('/few/a');
      await a.count(1);
      for (int i = 0; i < 3; i++) {
        expect((await get('/few/b', wait: 0)).status, 503);
      }
    });

    test('nobody comes back: the slot is free when the cancel ends', () async {
      Source.slowCancel = Completer<void>();
      Reader a = await get('/short/a');
      await a.count(1);
      await a.leave();
      Future<Reader> b = get('/short/b');
      await until(() => ResumableStreams.instance.length == 0);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(Source.starts, <String>['a']);
      Source.slowCancel!.complete();
      expect((await b).status, 200);
      expect(Source.most, 1);
    });

    test('the stop of the server frees the slot, also of a source that '
        'does not stop', () async {
      Source.slowCancel = Completer<void>();
      Reader a = await get('/one/a');
      await a.count(1);
      ResumableStreams.instance.close();
      expect((await get('/one/b')).status, 503);
      ResumableStreams.instance.open();
      expect((await get('/one/b', wait: 0)).status, 200);
      Source.slowCancel!.complete();
    });

    test(
      'a client that leaves the queue starts nothing',
      skip: testServerName == '' || testServerName == 'dox'
          ? null
          : 'only dox_http_server sees a client that closes',
      () async {
        Reader a = await get('/one/a');
        await a.count(1);
        Socket gone = await Socket.connect(
          '127.0.0.1',
          Dox().server.httpServer.port,
        );
        gone.write('GET /one/gone HTTP/1.1\r\nHost: a\r\n\r\n');
        await gone.flush();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        gone.destroy();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        Source.all['a']!.finish();
        await a.end;
        expect((await get('/one/b', wait: 0)).status, 200);
        expect(Source.starts, <String>['a', 'b']);
      },
    );

    test('a lane without resumable: an error, and nothing starts', () async {
      expect((await get('/plain/a')).status, 500);
      expect('${QuietHandler.reported.single}', contains('resumable: true'));
      expect(Source.starts, isEmpty);
    });

    test('with SingleFlight and a timeout', () async {
      List<Reader> same = await Future.wait(<Future<Reader>>[
        for (int i = 0; i < 4; i++) get('/merged/a', wait: 0),
      ]);
      for (Reader r in same) {
        expect(r.status, 200);
        await r.count(1);
      }
      expect(Source.starts, <String>['a']);
      // each one has its own deadline, then the timeout comes first
      List<Reader> late = await Future.wait(<Future<Reader>>[
        get('/merged/b'),
        get('/merged/b', wait: 50),
      ]);
      expect(late.map((Reader r) => r.status), <int>[503, 429]);
      // none waits for the run of another one
      asked = 0;
      List<Future<Reader>> equal = <Future<Reader>>[
        for (int i = 0; i < 4; i++) get('/merged/d'),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(asked, 4);
      for (Reader r in await Future.wait(equal)) {
        expect(r.status, 503);
      }
      Source.all['a']!.finish();
      await same.first.end;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(Source.starts, <String>['a']);
      expect((await get('/merged/c', wait: 0)).status, 200);
    });

    test(
      'with Idempotent: a retry that took the key in the queue runs alone',
      () async {
        Future<Reader> post(String key) => get(
          '/claimed/$key',
          method: 'POST',
          headers: <String, String>{'Idempotency-Key': key},
        );
        Reader a = await post('a');
        await a.count(1);
        Future<Reader> b = post('b');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect((await post('b')).status, 409);
        // the claim of `b` ends, and a retry takes the key
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        Future<Reader> retry = post('b');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        Source.all['a']!.finish();
        expect((await b).status, 409);
        expect((await retry).status, 200);
        expect(Source.starts, <String>['a', 'b']);
      },
    );

    test('no slot is lost in a random mix', () async {
      math.Random random = math.Random(7);
      Map<int, int> statuses = <int, int>{};
      Future<void> client(int n) async {
        for (int i = 0; i < 12; i++) {
          String key = 'k${random.nextInt(25)}';
          Reader r = await get(
            '/three/$key',
            wait: random.nextInt(3) * 100,
            after: random.nextInt(6) == 0 ? '0123456789ab-1' : null,
          );
          statuses.update(r.status, (int v) => v + 1, ifAbsent: () => 1);
          if (r.status == 200) {
            await r.count(1);
            Source source = Source.all[key]!;
            switch (random.nextInt(4)) {
              case 0:
                source.finish();
              case 1:
                if (!source._ended) source.fail();
              case 2:
                await r.leave();
                Reader back = await get(
                  '/three/$key',
                  after: r.ids[0],
                  wait: 0,
                );
                expect(back.status, isNot(429));
                await back.leave();
            }
          }
          await r.leave();
        }
      }

      await Future.wait(<Future<void>>[for (int n = 0; n < 12; n++) client(n)]);
      expect(Source.most, 3);
      expect(statuses.keys, containsAll(<int>[200, 410, 429]));
      await until(() => ResumableStreams.instance.length == 0);
      expect(Source.running, 0);
      for (int i = 0; i < 3; i++) {
        expect((await get('/three/end$i', wait: 0)).status, 200);
      }
      expect((await get('/three/end3', wait: 0)).status, 429);
    });
  });

  test('more than one isolate', () async {
    Route().setRoutes(<RouteData>[]);
    Route.get('/ticks/{key}', _ticking).lane(max: 1, resumable: true);
    Route.get('/held/{key}', _held).lane(name: 'held', max: 1, resumable: true);
    // the value of the first start in this process stays, so set it again
    Dox().totalIsolate(3);
    IsolatePorts isolates = IsolatePorts();
    addTearDown(() async {
      DoxIsolate().killAll();
      ResumableStreams.instance.close();
      await Dox().server.close(force: true);
      Dox().totalIsolate(1);
      Route().setRoutes(<RouteData>[]);
    });
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 3,
        providers: <DoxProvider>[isolates.provider],
      ),
    );
    List<int> ports = await isolates.all(3);
    expect(ports.toSet(), hasLength(3));

    /// a request to one isolate. The host is a part of the stream key.
    Future<Reader> ask(int isolate, String path, {String? after, int? wait}) =>
        get(
          path,
          port: ports[isolate % 3],
          after: after,
          wait: wait,
          headers: <String, String>{'Host': 'lane.test'},
        );

    Future<void> client(int i) async {
      Reader r = await ask(i, '/ticks/$i');
      expect(r.status, 200);
      await r.count(3);
      await r.leave();
      // in each isolate, with full lanes and a queue: no wait
      List<Reader> back = await Future.wait(<Future<Reader>>[
        for (int n = 0; n < 6; n++)
          ask(n, '/ticks/$i', after: n < 3 ? r.ids[1] : null, wait: 0),
      ]);
      for (Reader b in back) {
        expect(b.status, 200);
        await b.end;
        expect(b.numbers.last, 30);
        expect(b.text, isNot(contains('most=2')));
      }
      expect(
        back.map((Reader b) => b.response.headers.value('x-isolate')).toSet(),
        hasLength(3),
      );
    }

    await Future.wait(<Future<void>>[for (int i = 0; i < 20; i++) client(i)]);
    // the same new stream from all isolates at the same time
    for (int i = 0; i < 5; i++) {
      List<Reader> same = await Future.wait(<Future<Reader>>[
        for (int n = 0; n < 12; n++) ask(n, '/ticks/same$i'),
      ]);
      Set<String> runs = <String>{};
      for (Reader r in same) {
        expect(r.status, 200);
        await r.end;
        runs.add(r.ids.first);
      }
      expect(runs, hasLength(1));
    }
    // all slots are free
    for (int n = 0; n < 3; n++) {
      expect((await ask(n, '/ticks/last$n', wait: 0)).status, 200);
    }

    // One new stream in two isolates: the request in the queue reads it at
    // its deadline, and gets no 429.
    Reader first = await ask(0, '/held/0');
    await first.count(1);
    Future<Reader> queued = ask(0, '/held/1', wait: 500);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    Reader second = await ask(1, '/held/1', wait: 0);
    await second.count(1);
    Reader late = await queued;
    expect(late.status, 200);
    await late.count(1);
    expect(late.ids.first, second.ids.first);

    // All lanes are full with sources that never end. A reader in another
    // isolate, with no deadline of its own, still does not wait.
    Reader third = await ask(2, '/held/2', wait: 0);
    await third.count(1);
    List<Reader> owners = <Reader>[first, second, third];
    for (int n = 0; n < 3; n++) {
      expect((await ask(n, '/held/new', wait: 0)).status, 429);
      for (int key = 0; key < 3; key++) {
        Stopwatch watch = Stopwatch()..start();
        Reader r = await ask(n, '/held/$key');
        Reader back = await ask(n, '/held/$key', after: owners[key].ids[0]);
        expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
        await r.count(1);
        await back.count(1);
        expect(r.ids.first, owners[key].ids.first);
        expect(back.numbers.first, 2);
        await r.leave();
        await back.leave();
      }
    }
  }, timeout: const Timeout(Duration(minutes: 1)));
}
