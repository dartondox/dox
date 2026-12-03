import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../utils/test_app_key.dart';

/// A body over 64 KiB streams from the native server to the route: Dox
/// reads it after the route match, with the same limits.
void main() {
  for (bool groups in <bool>[false, true]) {
    group('isolateGroups $groups |', () {
      late String base;

      setUpAll(() async {
        Dox().initialize(
          AppConfig(
            appKey: testAppKey,
            serverPort: 0,
            totalIsolate: 1,
            maxBodySize: 1 << 20,
            maxMultipartSize: 4 << 20,
            flags: CoreFlags(isolateGroups: groups),
            responseHandler: _Handler(),
            exceptionHandler: const _Recording(),
          ),
        );
        Route.post(
          '/json',
          (DoxRequest req) => <String, dynamic>{
            'count': (req.input('items') as List<dynamic>).length,
          },
        );
        Route.post('/form', (DoxRequest req) async {
          RequestFile? file = req.file('photo');
          Uint8List bytes = await file!.bytes;
          return <String, dynamic>{
            'name': req.input('name'),
            'length': bytes.length,
            'sum': bytes.fold<int>(0, (int a, int b) => (a + b) & 0xffffff),
          };
        });
        await Dox().startServer();
        base = 'http://127.0.0.1:${Dox().server.httpServer.port}';
      });

      tearDownAll(() async {
        await Dox().server.close();
      });

      test('a JSON body over 64 KiB is read', () async {
        String body = jsonEncode(<String, dynamic>{
          'items': List<int>.filled(60000, 7),
        });
        expect(body.length, greaterThan(64 * 1024));
        http.Response res = await http.post(
          Uri.parse('$base/json'),
          headers: <String, String>{'content-type': 'application/json'},
          body: body,
        );
        expect(res.body, '{"count":60000}');
      });

      test('a multipart upload over 64 KiB is parsed', () async {
        List<int> data = List<int>.generate(300000, (int i) => (i * 7) & 0xff);
        http.MultipartRequest req =
            http.MultipartRequest('POST', Uri.parse('$base/form'))
              ..fields['name'] = 'doxie'
              ..files.add(
                http.MultipartFile.fromBytes('photo', data, filename: 'a.bin'),
              );
        http.Response res = await http.Response.fromStream(await req.send());
        Map<String, dynamic> got = jsonDecode(res.body) as Map<String, dynamic>;
        int sum = data.fold<int>(0, (int a, int b) => (a + b) & 0xffffff);
        expect(got, <String, dynamic>{
          'name': 'doxie',
          'length': data.length,
          'sum': sum,
        });
      });

      test('a big JSON body over the limit gets 413', () async {
        HttpClient client = HttpClient();
        HttpClientRequest req = await client.post(
          '127.0.0.1',
          Dox().server.httpServer.port,
          '/json',
        );
        req.headers.contentType = ContentType.json;
        req.contentLength = -1; // chunked: no early 413
        req.add(List<int>.filled(2 << 20, 0x20));
        HttpClientResponse res = await req.close();
        expect(res.statusCode, 413);
        await res.drain<void>();
        client.close(force: true);
        // Rust answered 413 itself: the cut body is no app error
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(_reported, isEmpty);
      });

      test('no route: 404 before a big upload is read', () async {
        http.Response res = await http.post(
          Uri.parse('$base/nowhere'),
          headers: <String, String>{
            'content-type': 'multipart/form-data; boundary=x',
          },
          body: List<int>.filled(3 << 20, 0x41),
        );
        expect(res.statusCode, 404);
      });
    });
  }
}

/// what the error reports saw
List<Object> _reported = <Object>[];

class _Recording extends ExceptionHandler {
  const _Recording();

  @override
  void report(Object error, StackTrace stackTrace) => _reported.add(error);
}

class _Handler extends ResponseHandlerInterface {
  @override
  DoxResponse handle(DoxResponse res) => res;
}
