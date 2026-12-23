import 'dart:convert';

import 'package:dox_core/dox_core.dart';
import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '../dtos/json_values.dto.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/app.dart';

/// A JSON body that is right, but that the code of an app can not use.
void main() {
  DoxHttpClient client = DoxHttpClient();

  setUpAll(() async {
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        cache: config.cache,
        dtos: const <DtoSchema<Object>>[$JsonValuesDto],
      ),
    );
    Route.post('/echo', (DoxRequest req) => req.body);
    Route.post('/all', (DoxRequest req) => req.all());
    Route.post('/input', (DoxRequest req) => <Object?>[req.input('a')]);
    Route.post('/no-read', (DoxRequest req) => 'ok');
    Route.post('/dto', (JsonValues dto) => dto);
    Route.post('/average', (DoxRequest req) {
      req.all();
      return <String, dynamic>{'avg': 5 / 0};
    });
    Route.post('/integer', (DoxRequest req) => '${req.integer('a', 5)}');
    Route.post('/own', (DoxRequest req) {
      req.all();
      return <String, dynamic>{'a': double.nan};
    });
    Route.post('/built', (DoxRequest req) {
      Object? value = 1;
      for (int i = 0; i < 100000; i++) {
        value = <Object?>[value];
      }
      return <String, Object?>{'value': value};
    });
  });

  tearDownAll(() async {
    client.close();
    await Dox().server.close();
  });

  Future<(int, String)> post(String path, String body) async {
    DoxHttpClientResponse res = await client.post(
      Uri.parse('http://localhost:${Dox().server.httpServer.port}$path'),
      headers: <String, String>{'Content-Type': 'application/json'},
      body: body,
    );
    return (res.statusCode, res.body);
  }

  /// `{"key":[[...]]}` with [levels] levels, the object included
  String lists(String key, int levels) =>
      '{"$key":${'[' * (levels - 1)}${']' * (levels - 1)}}';

  /// `{"key":{"key":...{}}}` with [levels] levels
  String objects(String key, int levels) =>
      '${'{"$key":' * (levels - 1)}{}${'}' * (levels - 1)}';

  Matcher badRequest(String message) => isA<(int, String)>()
      .having(((int, String) r) => r.$1, 'status', 400)
      .having(((int, String) r) => r.$2, 'body', contains(message));

  Matcher tooDeep = badRequest('The body is nested too deep');
  Matcher tooLarge = badRequest('The body has a number that is too');

  group('a deep body |', () {
    for (int levels in <int>[513, 5000, 100000]) {
      test('$levels levels: 400 for a map body', () async {
        for (String path in <String>['/echo', '/all', '/input']) {
          expect(await post(path, lists('a', levels)), tooDeep, reason: path);
          expect(await post(path, objects('a', levels)), tooDeep, reason: path);
        }
      });

      test('$levels levels: 400 for a DTO', () async {
        // a list in the place of a text, a DTO in itself, and a free value
        expect(
          await post('/dto', lists('texts', levels)),
          tooDeep,
          reason: 'texts',
        );
        expect(
          await post('/dto', objects('inner', levels)),
          tooDeep,
          reason: 'inner',
        );
        expect(
          await post('/dto', lists('any', levels)),
          tooDeep,
          reason: 'any',
        );
        expect(
          await post('/dto', lists('unknown', levels)),
          tooDeep,
          reason: 'unknown',
        );
      });
    }

    test('64, 65 and 512 levels: the same answer as before', () async {
      for (int levels in <int>[64, 65, 512]) {
        for (String body in <String>[
          lists('a', levels),
          objects('a', levels),
        ]) {
          expect(await post('/echo', body), (200, body));
        }
        String any = lists('any', levels);
        (int, String) res = await post('/dto', any);
        expect(res.$1, 200);
        expect(res.$2, contains(any.substring(1, any.length - 1)));
        expect((await post('/dto', objects('inner', levels))).$1, 200);
        expect((await post('/dto', lists('texts', levels))).$1, 422);
      }
    });

    test('more than 1 MB: the same limit', () async {
      String pad = '"text":"${'x' * (1 << 20)}",';
      String large(String body) => '{$pad${body.substring(1)}';
      for (int levels in <int>[513, 100000]) {
        expect(await post('/echo', large(lists('a', levels))), tooDeep);
        expect(await post('/echo', large(objects('a', levels))), tooDeep);
        expect(await post('/dto', large(objects('inner', levels))), tooDeep);
        expect(await post('/dto', large(lists('texts', levels))), tooDeep);
      }
      expect((await post('/echo', large(lists('a', 512)))).$1, 200);
      expect((await post('/dto', large(objects('inner', 512)))).$1, 200);
      expect(await post('/echo', large('{"a":1e309}')), tooLarge);
    });

    test('a body with a BOM', () async {
      expect(await post('/echo', '\ufeff{"a":[1]}'), (200, '{"a":[1]}'));
      expect(await post('/echo', '\ufeff${lists('a', 512)}'), (
        200,
        lists('a', 512),
      ));
      expect(await post('/echo', '\ufeff${lists('a', 513)}'), tooDeep);
      expect(await post('/echo', '\ufeff{"a":1e309}'), tooLarge);
      // JSON can not have a second one
      expect(
        await post('/echo', '\ufeff\ufeff{"a":1}'),
        badRequest('The body is not valid JSON'),
      );
    });

    test('a route that does not read the body answers', () async {
      expect(await post('/no-read', lists('a', 5000)), (200, 'ok'));
    });
  });

  group('a number that no double holds |', () {
    test('400 when the answer has it', () async {
      for (String number in <String>['1e309', '-1e309', '9' * 310]) {
        expect(await post('/echo', '{"a":$number}'), tooLarge);
        expect(await post('/all', '{"a":[1,{"b":$number}]}'), tooLarge);
      }
    });

    test('the app can use the body', () async {
      expect(await post('/integer', '{"a":1e309}'), (200, '5'));
      expect(await post('/no-read', '{"a":1e309}'), (200, 'ok'));
    });

    test(
      'Infinity of the app and one in the body: 400 and a log line',
      () async {
        List<String> lines = <String>[];
        void listen(LogEvent event) =>
            lines.add('${event.level} ${event.message}');
        Logger.listen(listen);
        try {
          expect(await post('/average', '{"unused":1e309}'), tooLarge);
          expect(lines.single, startsWith('warn POST /average got 400: '));
          expect(lines.single, contains('an error in the app'));
          lines.clear();
          // a right body: the error of the app is reported
          expect((await post('/average', '{"unused":1}')).$1, 500);
          expect(lines.join(), isNot(contains('got 400')));
        } finally {
          Logger.removeListener(listen);
        }
      },
    );

    test('a bad number of the app is a 500', () async {
      expect((await post('/own', '{"a":1}')).$1, 500);
      expect((await post('/own', '{"a":1e309}')).$1, 500);
    });

    test('a DTO names the field, or gives 400 for a free value', () async {
      for (String key in <String>['decimal', 'number']) {
        (int, String) res = await post('/dto', '{"$key":1e309}');
        expect(res.$1, 422);
        expect(jsonDecode(res.$2), contains(key));
      }
      expect(await post('/dto', '{"any":1e309}'), tooLarge);
      expect(await post('/dto', '{"map":{"a":1e309}}'), tooLarge);
    });

    test('the largest double is right', () async {
      expect((await post('/echo', '{"a":1.7976931348623157e308}')).$1, 200);
      expect(await post('/echo', '{"a":1e-400}'), (200, '{"a":0.0}'));
    });
  });

  test('a value of the app that is too deep: 500, and the app goes '
      'on', () async {
    (int, String) res = await post('/built', '{}');
    expect(res.$1, 500);
    expect(await post('/echo', '{"a":1}'), (200, '{"a":1}'));
  });
}
