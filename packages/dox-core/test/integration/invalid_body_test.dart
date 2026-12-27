import 'dart:convert';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

import '../dtos/json_values.dto.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/app.dart';

/// A reader of the input. Each one gives 400 for a body that is not valid.
final Map<String, Object? Function(DoxRequest)> _readers =
    <String, Object? Function(DoxRequest)>{
      'all': (DoxRequest req) => req.all(),
      'body': (DoxRequest req) => req.body,
      'input': (DoxRequest req) => req.input('a'),
      'input with a dot': (DoxRequest req) => req.input('a.b'),
      'only': (DoxRequest req) => req.only(<String>['a']),
      'except': (DoxRequest req) => req.except(<String>['a']),
      'has': (DoxRequest req) => req.has('a'),
      'exists': (DoxRequest req) => req.exists('a'),
      'missing': (DoxRequest req) => req.missing('a'),
      'filled': (DoxRequest req) => req.filled('a'),
      'boolean': (DoxRequest req) => req.boolean('a'),
      'integer': (DoxRequest req) => req.integer('a'),
      'add': (DoxRequest req) => req.add('b', 1),
      'merge': (DoxRequest req) => req.merge(<String, dynamic>{'b': 1}),
      'toJson': (DoxRequest req) => req.toJson(),
      'file': (DoxRequest req) => req.file('a'),
      'hasFile': (DoxRequest req) => req.hasFile('a'),
      'validate': (DoxRequest req) => req.validate<JsonValues>(),
      'requestBody.map': (DoxRequest req) => req.requestBody.map,
      'validateSchema': (DoxRequest req) =>
          req.validateSchema(v.object(<String, Schema<Object?>>{'a': v.any()})),
    };

/// Tells that it ran, and reads nothing.
class _Mark extends IDoxMiddleware {
  @override
  dynamic handle(IDoxRequest req) => req;
}

class _ReadsInput extends IDoxMiddleware {
  @override
  dynamic handle(IDoxRequest req) {
    (req as DoxRequest).input('a');
    return req;
  }
}

DoxResponse? _render(Object error, DoxRequest req) => response(
  'rendered ${req.all()} ${req.input('q')} ${req.has('a')} ${req.body}',
).statusCode(299);

class _FailsLater implements IDoxTerminableMiddleware {
  @override
  Future<void> terminate(DoxRequest req, DoxResponse res) async =>
      throw NotFoundHttpException();
}

/// what a read after the answer gave
final List<String> _later = <String>[];

class _ReadsLater implements IDoxTerminableMiddleware {
  @override
  Future<void> terminate(DoxRequest req, DoxResponse res) async {
    try {
      req.all();
      _later.add('none');
    } on BadRequestException catch (error) {
      _later.add('${error.message}');
      rethrow;
    }
  }
}

class _Routes extends Router {
  @override
  void register() {
    for (MapEntry<String, Object? Function(DoxRequest)> reader
        in _readers.entries) {
      String path = reader.key.replaceAll(RegExp('[^a-zA-Z]'), '-');
      Route.post('/read/$path', (DoxRequest req) async {
        Object? value = reader.value(req);
        if (value is Future<Object?>) await value;
        return 'read';
      });
    }
    Route.post('/all', (DoxRequest req) => req.all());
    Route.get('/all', (DoxRequest req) => req.all());
    Route.post('/dto', (JsonValues dto) => 'dto');
    Route.post('/no-read', (DoxRequest req) => 'ok ${req.query['q']}');
    // each reader of one request gives the same error
    Route.post('/again', (DoxRequest req) {
      List<String> errors = <String>[];
      for (int i = 0; i < 2; i++) {
        for (Object? Function(DoxRequest) read
            in <Object? Function(DoxRequest)>[
              _readers['all']!, _readers['input']!, _readers['has']!, //
            ]) {
          try {
            read(req);
            errors.add('none');
          } on BadRequestException catch (error) {
            errors.add('${error.code} ${error.message}');
          }
        }
      }
      return <String, dynamic>{'errors': errors.toSet().toList()};
    });
    // the app handles the body itself
    Route.post('/raw', (DoxRequest req) {
      RequestBody body = req.requestBody;
      return <String, dynamic>{
        'kind': body.kind.name,
        'text': body.text,
        'parts': body.parts?.length,
        'query': req.query,
        'isJson': req.isJson(),
      };
    });
    Route.post('/replaced', (DoxRequest req) {
      req.body = <String, dynamic>{'a': 'mine'};
      return req.all();
    });
    Route.post('/first', <dynamic>[
      _ReadsInput(),
      (DoxRequest req) => 'handler',
    ]);
    Route.post(
      '/rendered',
      (DoxRequest req) => req.all(),
    ).renderErrorsWith(_render);
    Route.post('/rendered-first', <dynamic>[
      _ReadsInput(),
      (DoxRequest req) => 'handler',
    ]).renderErrorsWith(_render);
    Route.post(
      '/unauthorized',
      (DoxRequest req) => throw ForbiddenHttpException(),
    ).renderErrorsWith(_render);
    Route.post('/later', <dynamic>[
      _ReadsLater(),
      (DoxRequest req) => throw ForbiddenHttpException(),
    ]).renderErrorsWith(_render);
    // a job that fails, with an error that would be a 404 in an answer
    Route.post('/after-404', (DoxRequest req) {
      AfterResponse.run(() => throw NotFoundHttpException());
      return 'ok';
    });
    Route.post('/later-404', <dynamic>[
      _FailsLater(),
      (DoxRequest req) => 'ok',
    ]);
    Route.post('/after-dto', (DoxRequest req) {
      AfterResponse.run(() async {
        try {
          await req.validate<JsonValues>();
        } finally {
          _later.add('after');
        }
      });
      return 'ok';
    });
    Route.post('/after', (DoxRequest req) {
      AfterResponse.run(() async {
        try {
          req.all();
        } finally {
          _later.add('after');
        }
      });
      return 'ok';
    });
    Route.get('/page', <dynamic>[
      SessionMiddleware(),
      (DoxRequest req) => <String, dynamic>{
        'errors': req.session.errors,
        'q': req.session.old('q'),
        'a': req.session.old('a'),
      },
    ]);
    Route.post('/log', <dynamic>[
      LogMiddleware(),
      (DoxRequest req) => 'logged',
    ]);
    Route.post('/log-read', <dynamic>[
      LogMiddleware(),
      (DoxRequest req) => req.all(),
    ]);
    Route.post('/csrf', <dynamic>[
      SessionMiddleware(),
      CsrfMiddleware(),
      (DoxRequest req) => 'saved',
    ]);
    // a rule of the query fails, and the body is not valid too
    Route.post('/flash', <dynamic>[
      SessionMiddleware(),
      (DoxRequest req) =>
          throw ValidationException(message: <String, String>{'q': 'bad'}),
    ]);
  }
}

class _Errors extends ExceptionHandler {
  final List<Object> reported = <Object>[];

  @override
  void report(Object error, StackTrace stackTrace) => reported.add(error);
}

void main() {
  const Map<String, String> json = <String, String>{
    'content-type': 'application/json',
  };
  const Map<String, String> form = <String, String>{
    'content-type': 'application/x-www-form-urlencoded',
  };
  const String badJson = 'The body is not valid JSON';
  const String badForm = 'The form body is not valid';
  List<(String, Map<String, String>, String)> bad =
      <(String, Map<String, String>, String)>[
        ('{"a":', json, badJson),
        ('{"a":1}x', json, badJson),
        ('  ', json, badJson),
        ('a=1&b=%ZZ', form, badForm),
        ('a=1&b=%', form, badForm),
        ('a=%ff', form, badForm),
        ('a=é', form, badForm),
        // a field with no name and a bad value
        ('a=1&=%zz', form, badForm),
        ('=%zz', form, badForm),
        ('a[b]=1&=%zz', form, badForm),
        ('\ufeff', json, badJson),
        ('${'[' * 600}${']' * 600}', json, 'The body is nested too deep'),
        // over 64 KB: it comes as a stream
        ('{"a":"${'x' * 70000}"', json, badJson),
        ('a=${'x' * 70000}&b=%ZZ', form, badForm),
      ];

  late DoxTestClient client;
  _Errors errors = _Errors();

  setUpAll(() async {
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        cache: config.cache,
        routers: <Router>[_Routes()],
        globalMiddleware: <dynamic>[_Mark()],
        dtos: const <DtoSchema<Object>>[$JsonValuesDto],
        exceptionHandler: errors,
        logger: const LoggerConfig(enabled: true),
      ),
    );
    client = DoxTestClient(
      Uri.parse('http://127.0.0.1:${Dox().server.httpServer.port}'),
    );
  });

  tearDownAll(() => client.close());

  void expectBad(TestResponse res, String message, String reason) {
    expect(res.status, 400, reason: reason);
    expect(jsonDecode(res.body), <String, dynamic>{
      'code': 'bad_request',
      'message': message,
    }, reason: reason);
  }

  group('a body that is not valid |', () {
    test('each reader gives 400', () async {
      for (String name in _readers.keys) {
        String path = '/read/${name.replaceAll(RegExp('[^a-zA-Z]'), '-')}';
        for (var (String body, Map<String, String> type, String message)
            in bad) {
          expectBad(
            await client.post(path, body: body, headers: type),
            message,
            '$name $body',
          );
        }
        (await client.post(
          path,
          body: '{"a":1}',
          headers: json,
        )).expectBody('read');
        (await client.post(
          path,
          body: 'a=1',
          headers: form,
        )).expectBody('read');
      }
      // the client sent it, so nothing is reported
      expect(errors.reported, isEmpty);
    });

    test('a DTO gives the same answer', () async {
      for (var (String body, Map<String, String> type, String message) in bad) {
        expectBad(
          await client.post('/dto', body: body, headers: type),
          message,
          body,
        );
      }
    });

    test('each reader of one request gives the same error', () async {
      for (var (String body, Map<String, String> type, String message) in bad) {
        TestResponse res = await client.post(
          '/again',
          body: body,
          headers: type,
        );
        expect(jsonDecode(res.body)['errors'], <String>['400 $message']);
      }
    });

    test('a route that does not read it answers', () async {
      for (var (String body, Map<String, String> type, _) in bad) {
        (await client.post(
          '/no-read?q=1',
          body: body,
          headers: type,
        )).expectStatus(200).expectBody('ok 1');
      }
    });

    test('raw access gives no error', () async {
      TestResponse res = await client.post(
        '/raw?q=1',
        body: '{"a":',
        headers: json,
      );
      expect(jsonDecode(res.body), <String, dynamic>{
        'kind': 'invalidJson',
        'text': null,
        'parts': null,
        'query': <String, dynamic>{'q': '1'},
        'isJson': true,
      });
      res = await client.post('/raw', body: 'a=1&b=%ZZ', headers: form);
      expect(jsonDecode(res.body), <String, dynamic>{
        'kind': 'urlEncoded',
        'text': 'a=1&b=%ZZ',
        'parts': null,
        'query': <String, dynamic>{},
        'isJson': false,
      });
      // too many levels: the kind is known, only the value is refused
      res = await client.post(
        '/raw',
        body: '${'[' * 600}${']' * 600}',
        headers: json,
      );
      expect(jsonDecode(res.body)['kind'], 'json');
    });

    test('the app can put its own map in place', () async {
      TestResponse res = await client.post(
        '/replaced',
        body: '{"a":',
        headers: json,
      );
      expect(jsonDecode(res.body), <String, dynamic>{'a': 'mine'});
    });
  });

  group('not a bad body |', () {
    test('an empty body gives an empty map', () async {
      for (Map<String, String> type in <Map<String, String>>[
        json,
        form,
        const <String, String>{},
      ]) {
        (await client.post(
          '/all?q=1',
          body: '',
          headers: type,
        )).expectStatus(200).expectBody('{"q":"1"}');
      }
      (await client.post('/all')).expectStatus(200).expectBody('{}');
      (await client.get('/all?q=1')).expectStatus(200).expectBody('{"q":"1"}');
    });

    test('JSON that is not an object, and other content types', () async {
      for (String body in <String>['[1]', '"text"', 'null', '1', '\ufeff[]']) {
        (await client.post(
          '/all',
          body: body,
          headers: json,
        )).expectStatus(200).expectBody('{}');
      }
      (await client.post(
        '/all',
        body: '{"a":',
        headers: const <String, String>{'content-type': 'text/plain'},
      )).expectStatus(200).expectBody('{}');
      // a field with no name is left out
      (await client.post(
        '/all',
        body: '=1&a=2',
        headers: form,
      )).expectStatus(200).expectBody('{"a":"2"}');
    });
  });

  group('middleware and errors |', () {
    test('a middleware that reads first', () async {
      for (var (String body, Map<String, String> type, String message) in bad) {
        expectBad(
          await client.post('/first', body: body, headers: type),
          message,
          body,
        );
      }
    });

    test('renderErrorsWith can read the input: the query only', () async {
      List<String> lines = <String>[];
      void listen(LogEvent event) => lines.add('${event.message}');
      Logger.listen(listen);
      try {
        for (String path in <String>[
          '/rendered', '/rendered-first', '/unauthorized', //
        ]) {
          for (var (String body, Map<String, String> type, _) in bad) {
            (await client.post(
              '$path?q=1',
              body: body,
              headers: type,
            )).expectStatus(299).expectBody('rendered {q: 1} 1 false {}');
          }
        }
        // a client can not fill the log
        expect(lines, isEmpty);
      } finally {
        Logger.removeListener(listen);
      }
      // a body that is right gives its values
      (await client.post(
        '/unauthorized?q=1',
        body: '{"a":2}',
        headers: json,
      )).expectBody('rendered {q: 1, a: 2} 1 true {a: 2}');
    });

    test('a read after the answer gives the error, with no report', () async {
      errors.reported.clear();
      _later.clear();
      (await client.post(
        '/later?q=1',
        body: 'a=%ZZ',
        headers: form,
      )).expectBody('rendered {q: 1} 1 false {}');
      (await client.post(
        '/after',
        body: 'a=%ZZ',
        headers: form,
      )).expectBody('ok');
      (await client.post(
        '/after-dto',
        body: 'a=%ZZ',
        headers: form,
      )).expectBody('ok');
      for (int i = 0; i < 100 && _later.length < 3; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(_later, <String>[badForm, 'after', 'after']);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(errors.reported, isEmpty);
    });

    test('another 4xx after the answer is a failed job: a report', () async {
      errors.reported.clear();
      for (String path in <String>['/after-404', '/later-404']) {
        (await client.post(
          path,
          body: 'a=%ZZ',
          headers: form,
        )).expectBody('ok');
      }
      for (int i = 0; i < 100 && errors.reported.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(errors.reported, <Matcher>[
        isA<NotFoundHttpException>(),
        isA<NotFoundHttpException>(),
      ]);
      errors.reported.clear();
    });

    test('LogMiddleware logs the query, and the route decides', () async {
      List<String> lines = <String>[];
      void listen(LogEvent event) =>
          lines.add('${event.message} ${event.data}');
      Logger.listen(listen);
      try {
        (await client.post(
          '/log?q=1',
          body: '{"a":',
          headers: json,
        )).expectStatus(200).expectBody('logged');
        expect(lines.single, startsWith('POST /log '));
        expect(lines.single, contains('q: 1'));
        expectBad(
          await client.post('/log-read', body: 'a=%ZZ', headers: form),
          badForm,
          'log-read',
        );
        expect(lines, hasLength(2));
      } finally {
        Logger.removeListener(listen);
      }
    });

    test('CsrfMiddleware: 400, not 419', () async {
      expectBad(
        await client.post('/csrf', body: '_token=%ZZ', headers: form),
        badForm,
        'csrf',
      );
      (await client.post(
        '/csrf',
        body: 'a=1',
        headers: form,
      )).expectStatus(419);
    });

    test('a validation error still goes back to the page', () async {
      DoxTestClient browser = client.withSession();
      TestResponse res = await browser.post(
        '/flash?q=1',
        body: 'a=%ZZ',
        headers: <String, String>{...form, 'accept': 'text/html'},
      );
      expect(res.status, isIn(<int>[302, 303]));
      expect(jsonDecode((await browser.get('/page')).body), <String, dynamic>{
        'errors': <String, dynamic>{'q': 'bad'},
        'q': '1',
        'a': null,
      });
    });
  });
}
