import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/http_request_body.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../utils/test_app_key.dart';
import '../utils/backend.dart';

/// maxFormFields and maxJsonDepth: a small body of many fields, or of deep
/// nesting, costs far more to read than its size says.
void main() {
  group('HttpBody.tooDeep', () {
    Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

    test('counts arrays and objects', () {
      expect(HttpBody.tooDeep(bytes('[[[1]]]'), 3), isFalse);
      expect(HttpBody.tooDeep(bytes('[[[[1]]]]'), 3), isTrue);
      expect(HttpBody.tooDeep(bytes('{"a":{"b":[1]}}'), 3), isFalse);
      expect(HttpBody.tooDeep(bytes('[1],[2],[3],[4]'), 1), isFalse);
    });

    test('skips brackets in strings, escapes too', () {
      expect(HttpBody.tooDeep(bytes('["[[[[[["]'), 1), isFalse);
      expect(HttpBody.tooDeep(bytes(r'["\"[[[[", 1]'), 1), isFalse);
      expect(HttpBody.tooDeep(bytes(r'["\\", [[1]]]'), 2), isTrue);
    });
  });

  for (bool groups in <bool>[false, true]) {
    group('isolateGroups $groups |', () {
      late String base;

      setUpAll(() async {
        Dox().initialize(
          AppConfig(
            appKey: testAppKey,
            serverPort: 0,
            totalIsolate: 1,
            maxFormFields: 10,
            maxJsonDepth: 600,
            flags: CoreFlags(isolateGroups: groups),
            responseHandler: _Handler(),
          ),
        );
        Route.post(
          '/count',
          (DoxRequest req) => <String, dynamic>{'fields': req.body.length},
        );
        await Dox().startServer(server: testServer);
        base = 'http://127.0.0.1:${Dox().server.httpServer.port}';
      });

      tearDownAll(() async {
        await Dox().server.close();
      });

      Future<http.Response> post(String type, Object body) => http.post(
        Uri.parse('$base/count'),
        headers: <String, String>{'content-type': type},
        body: body,
      );

      String form(int n) =>
          <String>[for (int i = 0; i < n; i++) 'f$i=1'].join('&');

      test('a urlencoded body of maxFormFields fields is read', () async {
        // long values: the body is longer than the field limit
        String body = '${form(9)}&big=${'x' * 100}';
        http.Response res = await post(
          'application/x-www-form-urlencoded',
          body,
        );
        expect(res.body, '{"fields":10}');
      });

      test('empty fields do not count', () async {
        http.Response res = await post(
          'application/x-www-form-urlencoded',
          '${form(10)}${'&' * 50}',
        );
        expect(res.body, '{"fields":10}');
      });

      test('a urlencoded body of more fields gets 413', () async {
        http.Response res = await post(
          'application/x-www-form-urlencoded',
          form(11),
        );
        expect(res.statusCode, 413);
      });

      String multipart(int n) => <String>[
        for (int i = 0; i < n; i++)
          '--b\r\ncontent-disposition: form-data; name="f$i"\r\n\r\n1\r\n',
        '--b--\r\n',
      ].join();

      test('a multipart body of maxFormFields parts is read', () async {
        http.Response res = await post(
          'multipart/form-data; boundary=b',
          multipart(10),
        );
        expect(res.body, '{"fields":10}');
      });

      test('a multipart body of more parts gets 413', () async {
        http.Response res = await post(
          'multipart/form-data; boundary=b',
          multipart(11),
        );
        expect(res.statusCode, 413);
      });

      String nested(int depth) =>
          '{"a":${'[' * (depth - 1)}1${']' * (depth - 1)}}';

      test('JSON as deep as maxJsonDepth is read', () async {
        http.Response res = await post('application/json', nested(600));
        expect(res.body, '{"fields":1}');
      });

      test('deeper JSON reads as invalid: an empty body', () async {
        http.Response res = await post('application/json', nested(601));
        expect(res.body, '{"fields":0}');
      });
    });
  }
}

class _Handler extends ResponseHandlerInterface {
  @override
  DoxResponse handle(DoxResponse res) => res;
}
