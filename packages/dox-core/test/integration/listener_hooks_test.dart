import 'dart:async';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

class HooksRouter extends Router {
  @override
  void register() {
    Route.get('boom', (DoxRequest req) => throw StateError('boom'));
    Route.get('missing', (DoxRequest req) => throw NotFoundHttpException());
    Route.get('later', later);
    Route.get('direct', direct);
    Route.get('const', (DoxRequest req) => throw const ConstError());
    Route.get('stray', stray);
    Route.get('stream', stream);
    Route.get('ends', <dynamic>[BadEnd(), (DoxRequest req) => 'ok']);
    Route.health(
      'health',
      checks: <String, HealthCheckFunction>{
        'db': () => throw StateError('db down'),
      },
    );
    Route.get(
      'bad-answer',
      (DoxRequest req) => throw StateError('first'),
    ).renderErrorsWith(badAnswer);
  }

  /// like a package that reports an error itself (eg. a GraphQL resolver)
  String direct(DoxRequest req) {
    Dox().config.exceptionHandler.reportFor(
      req.httpRequest,
      StateError('direct for'),
      StackTrace.current,
    );
    const ExceptionHandler().report(StateError('direct'), StackTrace.current);
    return 'ok';
  }

  String later(DoxRequest req) {
    AfterResponse.run(() => throw StateError('after'));
    return 'ok';
  }

  String stray(DoxRequest req) {
    // nobody awaits it: the server zone catches it
    Future<void>.delayed(Duration.zero, () => throw StateError('stray'));
    return 'ok';
  }

  DoxResponse stream(DoxRequest req) {
    return response().stream(
      Stream<List<int>>.error(StateError('stream'), StackTrace.current),
    );
  }
}

/// an error answer that can not be sent: a line break in a header
DoxResponse badAnswer(Object error, DoxRequest req) =>
    response('x').header('x-bad', 'a\r\nb');

class ConstError implements Exception {
  const ConstError();

  @override
  String toString() => 'ConstError';
}

/// a handler that sends the error away first, then calls super.report()
class AsyncHandler extends ExceptionHandler {
  const AsyncHandler();

  @override
  void report(Object error, StackTrace stackTrace) async {
    await Future<void>.delayed(Duration.zero);
    super.report(error, stackTrace);
  }
}

/// a handler that does not call super.report()
class SilentHandler extends ExceptionHandler {
  const SilentHandler();

  @override
  void report(Object error, StackTrace stackTrace) {}
}

class BadEnd implements IDoxTerminableMiddleware {
  @override
  void terminate(DoxRequest req, DoxResponse res) => throw StateError('end');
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

  test('the other reported errors reach the listeners too', () async {
    ExceptionHandler.listen(onError);
    addTearDown(() => ExceptionHandler.removeListener(onError));
    errors.clear();
    AfterResponse.enable();
    addTearDown(AfterResponse.disable);
    for (String path in <String>['/later', '/stray', '/ends']) {
      (await client.get(path)).expectStatus(200);
    }
    try {
      await client.get('/stream');
    } catch (_) {
      // the connection may close early
    }
    for (int i = 0; i < 50 && errors.length < 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    // the stray error, the terminate step and the stream end outside
    // the zone of the request; AfterResponse work runs in it
    expect(
      errors,
      unorderedEquals(<String>[
        'Bad state: after req-1',
        'Bad state: stray null',
        'Bad state: end null',
        'Bad state: stream null',
      ]),
    );
  });

  test(
    'report() and reportFor() of other code tell the listeners, once',
    () async {
      ExceptionHandler.listen(onError);
      addTearDown(() => ExceptionHandler.removeListener(onError));
      errors.clear();
      (await client.get('/direct')).expectStatus(200);
      (await client.get('/boom')).expectStatus(500);
      expect(errors, <String>[
        'Bad state: direct for req-1',
        'Bad state: direct req-1',
        'Bad state: boom req-1',
      ]);
    },
  );

  test('a failed health check and a failed error answer are told', () async {
    ExceptionHandler.listen(onError);
    addTearDown(() => ExceptionHandler.removeListener(onError));
    errors.clear();
    (await client.get('/health')).expectStatus(503);
    (await client.get('/bad-answer')).expectStatus(500);
    expect(errors, contains('Bad state: db down req-1'));
    expect(errors, contains('Bad state: first req-1'));
    // the error answer itself failed: that error is told too
    expect(
      errors,
      contains(startsWith('FormatException: Invalid HTTP header field')),
    );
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

  test(
    'an async report() that calls super after an await: told once',
    () async {
      ExceptionHandler.listen(onError);
      addTearDown(() => ExceptionHandler.removeListener(onError));
      errors.clear();
      ExceptionHandler.reportVia(
        const AsyncHandler(),
        StateError('later'),
        StackTrace.current,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(errors, <String>['Bad state: later null']);
    },
  );

  test('the same const error in two requests is told twice', () async {
    ExceptionHandler.listen(onError);
    addTearDown(() => ExceptionHandler.removeListener(onError));
    errors.clear();
    (await client.get('/const')).expectStatus(500);
    (await client.get('/const')).expectStatus(500);
    ExceptionHandler.notifyListeners('boom', StackTrace.current);
    ExceptionHandler.notifyListeners('boom', StackTrace.current);
    expect(errors, <String>[
      'ConstError req-1',
      'ConstError req-1',
      'boom null',
      'boom null',
    ]);
  });

  // last: it changes the config of the app
  test('an override of report() with no super is still told', () async {
    DoxTestClient silent = await DoxTestClient.start(
      AppConfig(
        appKey: 'k' * 32,
        globalMiddleware: <dynamic>[tagZone],
        routers: <Router>[HooksRouter()],
        exceptionHandler: const SilentHandler(),
      ),
    );
    addTearDown(silent.close);
    ExceptionHandler.listen(onError);
    addTearDown(() => ExceptionHandler.removeListener(onError));
    errors.clear();
    (await silent.get('/boom')).expectStatus(500);
    (await silent.get('/direct')).expectStatus(200);
    // a Dox report and the reportFor() of other code are told once each
    expect(errors, <String>[
      'Bad state: boom req-1',
      'Bad state: direct for req-1',
      // the route also calls the report() of a plain ExceptionHandler
      'Bad state: direct req-1',
    ]);
  });
}
