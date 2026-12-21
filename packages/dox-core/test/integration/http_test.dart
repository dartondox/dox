import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import 'requirements/config/app.dart';
import 'requirements/controllers/example.controller.dart';
import 'requirements/middleware/custom_middleware.dart';
import '../dtos/rules.dto.dart';

final DoxHttpClient httpClient = DoxHttpClient();

String get baseUrl => 'http://localhost:${Dox().server.httpServer.port}';

void main() {
  group('Http |', () {
    setUpAll(() async {
      await startHttpServer(config);
    });

    tearDownAll(() async {
      httpClient.close();
      await Dox().server.close();
    });

    test('ping -> pong', () async {
      DoxRequest middlewareFn(DoxRequest req) {
        return req;
      }

      String pong(DoxRequest req) {
        return 'pong';
      }

      Route.get('/ping', <dynamic>[middlewareFn, ClassBasedMiddleware(), pong]);

      Uri url = Uri.parse('$baseUrl/ping');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, 'pong');
    });

    test('ping -> pong', () async {
      DoxRequest middlewareFn(DoxRequest req) {
        return req;
      }

      String pong(DoxRequest req) {
        return 'pong';
      }

      Route.middleware(<dynamic>[middlewareFn, ClassBasedMiddleware()], () {
        Route.get('/middleware_route', pong);
      });

      Uri url = Uri.parse('$baseUrl/middleware_route');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, 'pong');
    });

    test(
      'a literal wins over a parameter; equivalent routes keep their order',
      () async {
        Route.get(
          '/users/{id}',
          (DoxRequest req) => 'id ${req.param['id']}',
        ).rememberPaths();
        expect(
          (await httpClient.get(Uri.parse('$baseUrl/users/new'))).body,
          'id new',
        );
        Route.get('/users/new', (DoxRequest req) => 'new user');
        Route.get('/order_plain', (DoxRequest req) => 'first');
        Route.get('/order_plain', (DoxRequest req) => 'second');

        DoxHttpClientResponse res = await httpClient.get(
          Uri.parse('$baseUrl/users/new'),
        );
        expect(res.body, 'new user');
        res = await httpClient.get(Uri.parse('$baseUrl/users/42'));
        expect(res.body, 'id 42');
        res = await httpClient.get(Uri.parse('$baseUrl/order_plain/'));
        expect(res.body, 'first');
      },
    );

    test('plain route after a param route of another path', () async {
      Route.get('/fast_a/{id}', (DoxRequest req) => 'a ${req.param['id']}');
      Route.get('/fast_b', (DoxRequest req) => 'b');
      Route.get('/{fast_any}/c', (DoxRequest req) => 'any');
      Route.get('/fast_a/c', (DoxRequest req) => 'literal');

      expect((await httpClient.get(Uri.parse('$baseUrl/fast_b'))).body, 'b');
      expect(
        (await httpClient.get(Uri.parse('$baseUrl/fast_a/5'))).body,
        'a 5',
      );

      expect(
        (await httpClient.get(Uri.parse('$baseUrl/fast_a/c'))).body,
        'literal',
      );

      /// a param in the first segment matches any first segment
      expect((await httpClient.get(Uri.parse('$baseUrl/zzz/c'))).body, 'any');
      expect(
        (await httpClient.get(Uri.parse('$baseUrl/fast_b/c'))).body,
        'any',
      );
    });

    test('async middleware, then sync controller', () async {
      Future<DoxRequest> slow(DoxRequest req) async {
        await Future<void>.delayed(Duration.zero);
        return req;
      }

      Route.get('/async_mw', <dynamic>[
        slow,
        ClassBasedMiddleware(),
        (DoxRequest req) => 'done',
      ]);

      DoxHttpClientResponse res = await httpClient.get(
        Uri.parse('$baseUrl/async_mw'),
      );
      expect(res.statusCode, 200);
      expect(res.body, 'done');
    });

    test('param route', () async {
      Route.get('/ping/{name}', (DoxRequest req, String name) {
        return 'pong $name';
      });

      Uri url = Uri.parse('$baseUrl/ping/dox');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, 'pong dox');
    });

    test('throw an error', () async {
      Route.get('/exception', (DoxRequest req, String name) {
        throw Exception('something wrong');
      });

      Uri url = Uri.parse('$baseUrl/exception');
      DoxHttpClientResponse response = await httpClient.get(url);

      expect(response.statusCode, 500);
      expect(jsonDecode(response.body), <String, dynamic>{
        'code': 'server_error',
        'message': 'Server Error',
      });
    });

    test('error text is sent only in development', () async {
      Route.get('/exception/dev', (DoxRequest req) {
        throw Exception('select * from secret');
      });
      Uri url = Uri.parse('$baseUrl/exception/dev');

      expect((await httpClient.get(url)).body, isNot(contains('secret')));

      Env().env['APP_ENV'] = 'development';
      try {
        DoxHttpClientResponse response = await httpClient.get(url);
        expect(response.statusCode, 500);
        expect(response.body, 'Exception: select * from secret');
      } finally {
        Env().env.remove('APP_ENV');
      }
    });

    test('route not found', () async {
      Uri url = Uri.parse('$baseUrl/non/exist/route');
      DoxHttpClientResponse response = await httpClient.get(url);
      expect(response.statusCode, 404);
      expect(jsonDecode(response.body), <String, dynamic>{
        'code': 'not_found',
        'message': 'GET /non/exist/route not found',
      });
      expect(response.headers['content-type'], contains('application/json'));
      // the app responseHandler runs for a 404 too
      expect(response.headers['x-error-handled'], 'yes');
    });

    test('OPTIONS route', () async {
      Uri url = Uri.parse('$baseUrl/non/exist/route');
      DoxHttpClientResponse response = await httpClient.send('OPTIONS', url);
      expect(response.statusCode, 204);
    });

    test('double param route', () async {
      Route.get('/ping/{name}/{type}', (
        DoxRequest req,
        String name,
        String type,
      ) {
        return 'pong $name $type';
      });

      Uri url = Uri.parse('$baseUrl/ping/dox/framework');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, 'pong dox framework');
    });

    test('json response', () async {
      Map<String, String> responseData = <String, String>{'ping': 'pong'};
      Route.get('/json', (DoxRequest req) {
        return responseData;
      });

      Uri url = Uri.parse('$baseUrl/json');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, jsonEncode(responseData));
      expect(res.headers['content-type']?.contains('application/json'), true);
    });

    test('http exception', () async {
      Route.get('/http_exception', ExampleController().httpException);

      Uri url = Uri.parse('$baseUrl/http_exception');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 422);
    });

    test('list', () async {
      List<String> responseData = <String>['1', '2', '4'];
      Route.get('/list', (DoxRequest req) {
        return responseData;
      });

      Uri url = Uri.parse('$baseUrl/list');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, jsonEncode(responseData));
    });

    test('cache response', () async {
      Route.get('/cache_response', (DoxRequest req) {
        return response('pong').cache(Duration(seconds: 10));
      });

      Uri url = Uri.parse('$baseUrl/cache_response');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, 'pong');
      expect(res.headers['cache-control'], 'max-age=10');
    });

    test('domain test', () async {
      Route.domain('localhost:${Dox().server.httpServer.port}', () {
        Route.get('/domain/test', (DoxRequest doxRequest) {
          return 'pong';
        });
      });

      Uri url = Uri.parse('$baseUrl/domain/test');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, 'pong');
    });

    test('domain route does not match a request with no Host', () async {
      Route.domain('admin.example.com', () {
        Route.get('/domain/admin', (DoxRequest req) => 'admin');
      });

      /// HTTP/1.0 allows a request with no Host header
      Socket socket = await Socket.connect(
        'localhost',
        Dox().server.httpServer.port,
      );
      socket.write('GET /domain/admin HTTP/1.0\r\n\r\n');
      String reply = await utf8.decoder.bind(socket).join();
      socket.destroy();
      expect(reply.split('\r\n').first, contains('404'));

      /// the Host may have a port
      DoxHttpClientResponse res = await httpClient.get(
        Uri.parse('$baseUrl/domain/admin'),
        headers: <String, String>{'host': 'admin.example.com:8080'},
      );
      expect(res.body, 'admin');
    });

    test('custom status', () async {
      Route.get('/custom_status', (DoxRequest req) {
        return response('pong').statusCode(207);
      });

      Uri url = Uri.parse('$baseUrl/custom_status');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 207);
      expect(res.body, 'pong');
    });

    test('custom header', () async {
      Route.get('/custom_header', (DoxRequest req) {
        return response('pong').header('x-key', 'ABCD');
      });

      Uri url = Uri.parse('$baseUrl/custom_header');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, 'pong');
      expect(res.headers['x-key'], 'ABCD');
    });

    test('content type', () async {
      Route.get('/content_type', (DoxRequest req) {
        return response('pong').contentType(ContentType.text);
      });

      Uri url = Uri.parse('$baseUrl/content_type');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, 'pong');
      expect(res.headers['content-type'], 'text/plain; charset=utf-8');
    });

    test('cookie response', () async {
      Route.get('/cookie_response', (DoxRequest req) {
        DoxCookie cookie = DoxCookie('x-key', 'ABCD');
        DoxCookie cookie2 = DoxCookie('x-key2', 'ABCD', encrypt: false);
        return response('pong').cookie(cookie).cookie(cookie2);
      });

      Uri url = Uri.parse('$baseUrl/cookie_response');
      DoxHttpClientResponse res = await httpClient.get(url);

      expect(res.statusCode, 200);
      expect(res.body, 'pong');
      RegExpMatch m = RegExp(
        r'^x-key=(.+); Max-Age=3600; HttpOnly, '
        r'x-key2=ABCD; Max-Age=3600; HttpOnly$',
      ).firstMatch(res.headers['set-cookie']!)!;
      expect(
        AESEncryptor.decode(
          m.group(1)!,
          config.appKey,
          associatedData: 'x-key',
          purpose: KeyDerivation.cookie,
        ),
        'ABCD',
      );
    });

    test('cors preflight without options route', () async {
      Route.enabledCors(() {
        Route.post('/cors_preflight', (DoxRequest req) => 'ok');
      });

      DoxHttpClientResponse res = await httpClient.send(
        'OPTIONS',
        Uri.parse('$baseUrl/cors_preflight'),
        headers: <String, String>{
          'origin': 'http://example.com',
          'access-control-request-method': 'POST',
        },
      );

      expect(res.statusCode, 204);
      expect(res.headers['access-control-allow-origin'], '*');
      expect(
        res.headers['access-control-allow-methods'],
        'GET,POST,DELETE,PUT,PATCH',
      );

      /// no route for the path, cors is disabled in config
      DoxHttpClientResponse res2 = await httpClient.send(
        'OPTIONS',
        Uri.parse('$baseUrl/no_such_route'),
      );
      expect(res2.statusCode, 204);
      expect(res2.headers['access-control-allow-origin'], null);
    });

    test('a DTO as a controller parameter', () async {
      Route.post('/dto_param', (CreateUser body) {
        return <String, dynamic>{'name': body.name, 'role': body.role.name};
      });

      Uri url = Uri.parse('$baseUrl/dto_param');
      DoxHttpClientResponse res = await httpClient.post(
        url,
        body: jsonEncode(<String, String>{
          'name': ' hello ',
          'email': 'a@dox.dev',
          'foo': 'bar',
        }),
        headers: <String, String>{'content-type': 'application/json'},
      );
      Map<String, dynamic> jsond = jsonDecode(res.body);
      expect(res.statusCode, 200);
      expect(jsond, <String, dynamic>{'name': 'hello', 'role': 'user'});
    });
  });
}
