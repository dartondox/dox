import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

import '../utils/test_app_key.dart';

final Object zoneKey = Object();

/// what the wrapper saw for each request
List<String> seen = <String>[];

class TestRouter extends Router {
  @override
  void register() {
    Route.get('/sync/{id}', (DoxRequest req, String id) => 'sync $id');
    Route.get('/async', (DoxRequest req) async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return 'async ${Zone.current[zoneKey]}';
    });
    Route.get('/throws', (DoxRequest req) => throw StateError('boom'));
    Route.get('/throws-async', (DoxRequest req) async {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      throw StateError('boom');
    });
    Route.get('/missing', (DoxRequest req) => throw NotFoundHttpException());
    Route.get('/zone', (DoxRequest req) => '${Zone.current[zoneKey]}');
    Route.get('/not-json', (DoxRequest req) => <String, Object>{'a': Object()});
    Route.get('/not-json-async', (DoxRequest req) async {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      return <String, Object>{'a': Object()};
    });
  }
}

/// runs the request in a zone, then reads the final status and route
FutureOr<void> inZone(DoxRequest req, RequestHandling handle) {
  FutureOr<void> result = runZoned(
    () => handle(req),
    zoneValues: <Object, Object>{zoneKey: 'in-zone'},
  );
  if (result is Future<void>) {
    return result.then((void _) => _record(req, 'future'));
  }
  _record(req, 'sync');
  return null;
}

void _record(DoxRequest req, String kind) {
  seen.add('$kind ${req.route.path} ${req.httpRequest.response.statusCode}');
}

/// does nothing: the handling must stay sync for a sync route
FutureOr<void> passThrough(DoxRequest req, RequestHandling handle) {
  FutureOr<void> result = handle(req);
  seen.add('pass ${result is Future ? 'future' : 'sync'}');
  return result;
}

void main() {
  late DoxTestClient client;

  setUpAll(() async {
    client = await DoxTestClient.start(
      AppConfig(appKey: testAppKey, routers: <Router>[TestRouter()]),
    );
  });

  tearDownAll(() async {
    DoxRequest.around = null;
    await client.close();
  });

  setUp(seen.clear);
  tearDown(() => DoxRequest.around = null);

  test('unset: requests work as before', () async {
    expect((await client.get('/sync/1')).body, 'sync 1');
    expect((await client.get('/throws')).status, 500);
    expect(seen, isEmpty);
  });

  test('the wrapper sees the route pattern and the final status', () async {
    DoxRequest.around = inZone;
    expect((await client.get('/sync/7')).body, 'sync 7');
    expect((await client.get('/async')).body, 'async in-zone');
    expect((await client.get('/zone')).body, 'in-zone');
    expect((await client.get('/throws')).status, 500);
    expect((await client.get('/throws-async')).status, 500);
    expect((await client.get('/missing')).status, 404);
    expect(seen, <String>[
      'sync /sync/{id} 200',
      'future /async 200',
      'sync /zone 200',
      'sync /throws 500',
      'future /throws-async 500',
      'sync /missing 404',
    ]);
  });

  test('an error is reported in the zone of the wrapper', () async {
    List<Object?> zones = <Object?>[];
    void onError(Object error, StackTrace stack) =>
        zones.add(Zone.current[zoneKey]);
    ExceptionHandler.listen(onError);
    addTearDown(() => ExceptionHandler.removeListener(onError));
    DoxRequest.around = inZone;
    await client.get('/throws');
    await client.get('/throws-async');
    expect(zones, <Object?>['in-zone', 'in-zone']);
  });

  test('a pass-through wrapper keeps a sync request sync', () async {
    DoxRequest.around = passThrough;
    expect((await client.get('/sync/2')).body, 'sync 2');
    expect((await client.get('/async')).body, 'async null');
    expect(seen, <String>['pass sync', 'pass future']);
  });

  test('a wrapper that keeps and calls the one before it', () async {
    RequestAround first = inZone;
    DoxRequest.around = (DoxRequest req, RequestHandling handle) {
      seen.add('outer');
      return first(req, handle);
    };
    expect((await client.get('/zone')).body, 'in-zone');
    expect(seen, <String>['outer', 'sync /zone 200']);
    expect(HttpStatus.ok, 200);
  });

  test('an error while sending is answered inside the handling', () async {
    List<Object?> zones = <Object?>[];
    void onError(Object error, StackTrace stack) =>
        zones.add(Zone.current[zoneKey]);
    ExceptionHandler.listen(onError);
    addTearDown(() => ExceptionHandler.removeListener(onError));
    List<Object> thrown = <Object>[];
    DoxRequest.around = (DoxRequest req, RequestHandling handle) {
      try {
        return inZone(req, handle);
      } catch (error) {
        thrown.add(error);
        rethrow;
      }
    };
    expect((await client.get('/not-json')).status, 500);
    expect((await client.get('/not-json-async')).status, 500);
    expect(thrown, isEmpty);
    expect(seen, <String>['sync /not-json 500', 'future /not-json-async 500']);
    // reported once each, in the zone of the wrapper
    expect(zones, <Object?>['in-zone', 'in-zone']);
  });

  test('unset: an error while sending gives 500 as before', () async {
    expect((await client.get('/not-json')).status, 500);
  });

  test('a wrapper that fails gets the normal error answer', () async {
    List<Object> reported = <Object>[];
    void onError(Object error, StackTrace stack) => reported.add(error);
    ExceptionHandler.listen(onError);
    addTearDown(() => ExceptionHandler.removeListener(onError));
    // sync, before handle
    DoxRequest.around = (DoxRequest req, RequestHandling handle) =>
        throw StateError('sync');
    expect((await client.get('/sync/1')).status, 500);
    // async, before handle
    DoxRequest.around = (DoxRequest req, RequestHandling handle) async {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      throw StateError('async');
    };
    expect(
      (await client.get('/sync/1').timeout(const Duration(seconds: 5))).status,
      500,
    );
    // async, after handle answered: the answer stays, the error is told
    DoxRequest.around = (DoxRequest req, RequestHandling handle) async {
      await handle(req);
      throw StateError('after');
    };
    TestResponse res = await client.get('/sync/3');
    expect(res.status, 200);
    expect(res.body, 'sync 3');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(reported.map((Object e) => '$e'), <String>[
      'Bad state: sync',
      'Bad state: async',
      'Bad state: after',
    ]);
  });
}
