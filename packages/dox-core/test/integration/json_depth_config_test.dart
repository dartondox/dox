import 'dart:convert';

import 'package:dox_core/dox_core.dart';
import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '../dtos/json_values.dto.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/app.dart';

/// `AppConfig.maxJsonDepth` below and above the levels of the fast reader.
void main() {
  DoxHttpClient client = DoxHttpClient();

  tearDownAll(client.close);

  Future<int> post(String path, String key, int levels) async {
    DoxHttpClientResponse res = await client.post(
      Uri.parse('http://localhost:${Dox().server.httpServer.port}$path'),
      headers: <String, String>{'Content-Type': 'application/json'},
      body: '{"$key":${'[' * (levels - 1)}${']' * (levels - 1)}}',
    );
    return res.statusCode;
  }

  for (int most in <int>[3, 64, 100]) {
    test('maxJsonDepth: $most', () async {
      await startHttpServer(
        AppConfig(
          appKey: testAppKey,
          serverPort: 0,
          totalIsolate: 1,
          cache: config.cache,
          dtos: const <DtoSchema<Object>>[$JsonValuesDto],
          maxJsonDepth: most,
        ),
      );
      try {
        Route.post('/echo', (DoxRequest req) => req.body);
        Route.post('/dto', (JsonValues dto) => 'ok');
        expect(await post('/echo', 'a', most), 200);
        expect(await post('/echo', 'a', most + 1), 400);
        // a free value, and a key that the DTO does not have
        for (String key in <String>['any', 'other']) {
          expect(await post('/dto', key, most), 200, reason: key);
          expect(await post('/dto', key, most + 1), 400, reason: key);
        }
      } finally {
        await Dox().server.close();
      }
    });
  }

  for (int most in <int>[0, -1]) {
    test('maxJsonDepth: $most stops the start', () async {
      Dox().initialize(
        AppConfig(
          appKey: testAppKey,
          serverPort: 0,
          totalIsolate: 1,
          cache: config.cache,
          dtos: const <DtoSchema<Object>>[$JsonValuesDto],
          maxJsonDepth: most,
        ),
      );
      await expectLater(
        Dox().startServer(),
        throwsA(
          isA<ArgumentError>().having(
            (ArgumentError e) => e.name,
            'name',
            'maxJsonDepth',
          ),
        ),
      );
    });
  }

  test('a very high maxJsonDepth: the body is never lost', () async {
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        cache: config.cache,
        dtos: const <DtoSchema<Object>>[$JsonValuesDto],
        maxJsonDepth: 1 << 40,
      ),
    );
    try {
      Route.post(
        '/keys',
        (DoxRequest req) => '${req.requestBody.kind.name} ${req.body.length}',
      );
      DoxHttpClientResponse res = await client.post(
        Uri.parse('http://localhost:${Dox().server.httpServer.port}/keys'),
        headers: <String, String>{'Content-Type': 'application/json'},
        body: '{"a":${'[' * 100000}${']' * 100000}}',
      );
      expect((res.statusCode, res.body), (200, 'json 1'));
    } finally {
      await Dox().server.close();
    }
  });

  test('CoreFlags.sdkJsonEncoder: the same answers', () async {
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        cache: config.cache,
        dtos: const <DtoSchema<Object>>[$JsonValuesDto],
        flags: const CoreFlags(sdkJsonEncoder: true),
      ),
    );
    try {
      Route.post('/echo', (DoxRequest req) => req.body);
      expect(await post('/echo', 'a', 512), 200);
      expect(await post('/echo', 'a', 513), 400);
      DoxHttpClientResponse res = await client.post(
        Uri.parse('http://localhost:${Dox().server.httpServer.port}/echo'),
        headers: <String, String>{'Content-Type': 'application/json'},
        body: '{"a":1e309}',
      );
      expect(res.statusCode, 400);
      expect(res.body, contains('too large'));
      Object? deep = JSON.parse('[' * 100000 + ']' * 100000);
      Matcher tooDeep = throwsA(
        isA<JsonUnsupportedObjectError>().having(
          (JsonUnsupportedObjectError e) => '$e',
          'text',
          contains('nested too deep'),
        ),
      );
      expect(() => JSON.stringify(deep), tooDeep);
      expect(() => JSON.bytes(deep), tooDeep);
    } finally {
      await Dox().server.close();
      Dox().initialize(config);
    }
  });

  test('JSON.parse() has no limit', () {
    expect(JSON.parse('[' * 5000 + ']' * 5000), isA<List<dynamic>>());
  });
}
