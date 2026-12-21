import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '../utils/test_app_key.dart';
import '../utils/backend.dart';

late DoxHttpClient httpClient;

/// A body over 1 MiB streams from the native server to the route: Dox
/// reads it after the route match, with the same limits.
void main() {
  for (bool groups in <bool>[false, true]) {
    group('isolateGroups $groups |', () {
      late String base;

      setUpAll(() async {
        httpClient = DoxHttpClient();
        Dox().initialize(
          AppConfig(
            appKey: testAppKey,
            serverPort: 0,
            totalIsolate: 1,
            maxBodySize: 4 << 20,
            maxMultipartSize: 8 << 20,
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
        await Dox().startServer(server: testServer);
        base = 'http://127.0.0.1:${Dox().server.httpServer.port}';
      });

      tearDownAll(() async {
        httpClient.close();
        await Dox().server.close();
      });

      test('a JSON body over 1 MiB is read', () async {
        String body = jsonEncode(<String, dynamic>{
          'items': List<int>.filled(600000, 7),
        });
        expect(body.length, greaterThan(1 << 20));
        DoxHttpClientResponse res = await httpClient.post(
          Uri.parse('$base/json'),
          headers: <String, String>{'content-type': 'application/json'},
          body: body,
        );
        expect(res.body, '{"count":600000}');
      });

      test('a chunked JSON body over 1 MiB is read', () async {
        HttpClient client = HttpClient();
        HttpClientRequest req = await client.post(
          '127.0.0.1',
          Dox().server.httpServer.port,
          '/json',
        );
        req.headers.contentType = ContentType.json;
        req.contentLength = -1; // chunked: no length, read in parts
        String body = jsonEncode(<String, dynamic>{
          'items': List<int>.filled(700000, 3),
        });
        req.write(body);
        HttpClientResponse res = await req.close();
        expect(await utf8.decoder.bind(res).join(), '{"count":700000}');
        client.close(force: true);
      });

      test('a multipart upload over 1 MiB is parsed', () async {
        List<int> data = List<int>.generate(1500000, (int i) => (i * 7) & 0xff);
        DoxHttpMultipartRequest req = DoxHttpMultipartRequest(
          'POST',
          Uri.parse('$base/form'),
        );
        req.fields['name'] = 'doxie';
        req.files.add(
          DoxHttpMultipartFile.fromBytes('photo', data, filename: 'a.bin'),
        );
        DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
          await req.send(),
        );
        Map<String, dynamic> got = jsonDecode(res.body) as Map<String, dynamic>;
        int sum = data.fold<int>(0, (int a, int b) => (a + b) & 0xffffff);
        expect(got, <String, dynamic>{
          'name': 'doxie',
          'length': data.length,
          'sum': sum,
        });
      });

      test(
        'a big JSON body over the limit gets 413',
        skip: skipOnDartIo(
          'it closes a connection with unread body bytes, so the client gets a reset, not the 413 (no lingering close)',
        ),
        () async {
          HttpClient client = HttpClient();
          HttpClientRequest req = await client.post(
            '127.0.0.1',
            Dox().server.httpServer.port,
            '/json',
          );
          req.headers.contentType = ContentType.json;
          req.contentLength = -1; // chunked: no early 413
          req.add(List<int>.filled(5 << 20, 0x20));
          HttpClientResponse res = await req.close();
          expect(res.statusCode, 413);
          await res.drain<void>();
          client.close(force: true);
          // Rust answered 413 itself: the cut body is no app error
          await Future<void>.delayed(const Duration(milliseconds: 200));
          expect(_reported, isEmpty);
        },
      );

      test('no route: 404 before a big upload is read', () async {
        DoxHttpClientResponse res = await httpClient.post(
          Uri.parse('$base/nowhere'),
          headers: <String, String>{
            'content-type': 'multipart/form-data; boundary=x',
          },
          bodyBytes: Uint8List(6 << 20)..fillRange(0, 6 << 20, 0x41),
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
