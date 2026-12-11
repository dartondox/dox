import 'dart:async';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

class HooksRouter extends Router {
  @override
  void register() {
    Route.get('boom', (DoxRequest req) => throw StateError('boom'));
    Route.get('missing', (DoxRequest req) => throw NotFoundHttpException());
  }
}

/// the zone value that the error listener reads
final Object zoneKey = Object();

Future<DoxResponse> tagZone(DoxRequest req, Next next) {
  return runZoned(next, zoneValues: <Object, Object>{zoneKey: 'req-1'});
}

void main() {
  late DoxTestClient client;
  List<String> errors = <String>[];

  void onError(Object error, StackTrace stack) {
    errors.add('$error ${Zone.current[zoneKey]}');
  }

  setUpAll(() async {
    client = await DoxTestClient.start(
      AppConfig(
        appKey: 'k' * 32,
        globalMiddleware: <dynamic>[tagZone],
        routers: <Router>[HooksRouter()],
      ),
    );
  });

  tearDownAll(() => client.close());

  test('ExceptionHandler.listen gets 5xx errors in the request zone', () async {
    ExceptionHandler.listen(onError);
    addTearDown(() => ExceptionHandler.removeListener(onError));
    (await client.get('/boom')).expectStatus(500);
    (await client.get('/missing')).expectStatus(404);
    expect(errors, <String>['Bad state: boom req-1']);
    expect(ExceptionHandler.removeListener(onError), isTrue);
    (await client.get('/boom')).expectStatus(500);
    expect(errors, hasLength(1));
  });

  test('a throwing error listener does not change the answer', () async {
    void bad(Object e, StackTrace s) => throw StateError('listener');
    ExceptionHandler.listen(bad);
    addTearDown(() => ExceptionHandler.removeListener(bad));
    (await client.get('/boom')).expectStatus(500);
  });

  test('Logger.listen gets lines also when the logger is off', () {
    List<LogEvent> events = <LogEvent>[];
    Logger.listen(events.add);
    addTearDown(() => Logger.removeListener(events.add));
    void bad(LogEvent e) => throw StateError('listener');
    Logger.listen(bad);
    addTearDown(() => Logger.removeListener(bad));
    Logger.log('WARN', 'hello', <String, int>{'a': 1}, 'billing');
    Logger.info('plain');
    expect(events, hasLength(2));
    expect(events.first.level, 'warn');
    expect(events.first.message, 'hello');
    expect(events.first.data, <String, int>{'a': 1});
    expect(events.first.tag, 'billing');
    expect(events.last.tag, 'app');
  });
}
