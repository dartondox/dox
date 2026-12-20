import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import 'requirements/handler.dart';
import '../utils/test_app_key.dart';

final DoxHttpClient httpClient = DoxHttpClient();

AppConfig streamConfig = AppConfig(
  appKey: testAppKey,
  // the OS picks a free port, so test files can run in parallel
  serverPort: 0,
  totalIsolate: 1,
  responseHandler: ResponseHandler(),
  maxBodySize: 1024,
  maxMultipartSize: 3 * 1024 * 1024,
  trustedProxies: <String>['127.0.0.1', '::1'],
);

String get baseUrl => 'http://localhost:${Dox().server.httpServer.port}';
const String boundary = 'doxtestboundary';

/// a multipart body with one file field of [size] bytes
List<int> multipart(int size) {
  return <int>[
    ...utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="note"\r\n\r\n'
      'héllo\r\n'
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="file"; filename="a.bin"\r\n'
      'Content-Type: application/octet-stream\r\n\r\n',
    ),
    ...List<int>.filled(size, 65),
    ...utf8.encode('\r\n--$boundary--\r\n'),
  ];
}

/// send [body] with HttpClient. chunked=true sends no Content-Length,
/// so the server must count bytes while it reads.
Future<(int, String)> send(
  String path,
  List<int> body, {
  required String contentType,
  bool chunked = false,
}) async {
  HttpClient client = HttpClient();
  try {
    HttpClientRequest req = await client.postUrl(Uri.parse('$baseUrl$path'));
    req.headers.set(HttpHeaders.contentTypeHeader, contentType);
    if (chunked) {
      req.contentLength = -1;
      for (int i = 0; i < body.length; i += 64 * 1024) {
        req.add(body.sublist(i, (i + 64 * 1024).clamp(0, body.length)));
        await req.flush();
      }
    } else {
      req.contentLength = body.length;
      req.add(body);
    }
    HttpClientResponse res = await req.close();
    return (res.statusCode, await utf8.decodeStream(res));
  } finally {
    client.close(force: true);
  }
}

void main() {
  late Directory tempDir;
  late File bigFile;

  group('Streaming |', () {
    setUpAll(() async {
      // A new folder per run: CI runs this file in two processes at once.
      tempDir = Directory.systemTemp.createTempSync('dox-range-');
      bigFile = File('${tempDir.path}/dox-range-test.txt')
        ..writeAsStringSync('0123456789abcdefghij');
      Route.post('/echo', (DoxRequest req) => req.all());
      Route.post('/upload', (DoxRequest req) async {
        RequestFile file = req.input('file');
        return <String, dynamic>{
          'note': req.input('note'),
          'length': file.length,
          'on_disk': file.file != null,
          'head_length': file.head.length,
          'head_ok': file.head.every((int b) => b == 65),
          'temp': file.file?.path,
          'temp_exists': file.file?.existsSync(),
          'stream_length': await file.stream().fold<int>(
            0,
            (int a, List<int> b) => a + b.length,
          ),
        };
      });
      Route.post('/store', (DoxRequest req) async {
        RequestFile file = req.input('file');
        String temp = file.file!.path;
        String saved = '/stream-test/upload.bin';
        await file.moveTo('${Directory.current.path}/storage$saved');
        return <String, dynamic>{
          'saved': saved,
          'temp_exists': File(temp).existsSync(),
          'bytes': (await file.bytes).length,
        };
      });
      Route.get('/stream', (DoxRequest req) {
        return Stream<List<int>>.fromIterable(<List<int>>[
          for (int i = 0; i < 100; i++) utf8.encode('$i,'),
        ]);
      });
      Route.get('/file', (DoxRequest req) => bigFile);
      Route.get(
        '/file-etag',
        (DoxRequest req) => DoxResponse(bigFile).header('ETag', '"v1"'),
      );
      Route.get('/ip', (DoxRequest req) {
        return <String, dynamic>{'ip': req.ip(), 'scheme': req.scheme()};
      });
      await startHttpServer(streamConfig);
    });

    tearDownAll(() async {
      httpClient.close();
      await Dox().server.close();
      Directory storage = Directory(
        '${Directory.current.path}/storage/stream-test',
      );
      if (storage.existsSync()) storage.deleteSync(recursive: true);
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('json under the limit is parsed', () async {
      (int, String) res = await send(
        '/echo',
        utf8.encode('{"a":1}'),
        contentType: 'application/json',
      );
      expect(res.$1, 200);
      expect(jsonDecode(res.$2), <String, dynamic>{'a': 1});
    });

    test('urlencoded body is parsed', () async {
      DoxHttpClientResponse res = await httpClient.post(
        Uri.parse('$baseUrl/echo'),
        headers: <String, String>{
          'content-type': 'application/x-www-form-urlencoded; charset=utf-8',
        },
        body: Uri(queryParameters: <String, String>{'name': 'dox', 'q': 'a b'})
            .query,
      );
      expect(jsonDecode(res.body), <String, dynamic>{
        'name': 'dox',
        'q': 'a b',
      });
    });

    test('413 by Content-Length', () async {
      (int, String) res = await send(
        '/echo',
        utf8.encode('{"a":"${'x' * 2000}"}'),
        contentType: 'application/json',
      );
      expect(res.$1, HttpStatus.requestEntityTooLarge);
    });

    test('413 while streaming (no Content-Length)', () async {
      (int, String) res = await send(
        '/echo',
        utf8.encode('{"a":"${'x' * 4000}"}'),
        contentType: 'application/json',
        chunked: true,
      );
      expect(res.$1, HttpStatus.requestEntityTooLarge);
    });

    test('413 for multipart over its own limit', () async {
      (int, String) res = await send(
        '/upload',
        multipart(4 * 1024 * 1024),
        contentType: 'multipart/form-data; boundary=$boundary',
      );
      expect(res.$1, HttpStatus.requestEntityTooLarge);
    });

    test('413 for streamed multipart over its limit', () async {
      (int, String) res = await send(
        '/upload',
        multipart(3 * 1024 * 1024 + 10),
        contentType: 'multipart/form-data; boundary=$boundary',
        chunked: true,
      );
      expect(res.$1, HttpStatus.requestEntityTooLarge);
    });

    test('small upload stays in memory', () async {
      (int, String) res = await send(
        '/upload',
        multipart(1000),
        contentType: 'multipart/form-data; boundary=$boundary',
      );
      Map<String, dynamic> data = jsonDecode(res.$2);
      expect(data['note'], 'héllo');
      expect(data['length'], 1000);
      expect(data['on_disk'], false);
      expect(data['stream_length'], 1000);
      // a file in memory gives all its bytes as head
      expect(data['head_length'], 1000);
      expect(data['head_ok'], true);
    });

    test('big upload goes to a temp file, deleted after response', () async {
      int size = 2 * 1024 * 1024;
      (int, String) res = await send(
        '/upload',
        multipart(size),
        contentType: 'multipart/form-data; boundary=$boundary',
        chunked: true,
      );
      expect(res.$1, 200);
      Map<String, dynamic> data = jsonDecode(res.$2);
      expect(data['length'], size);
      expect(data['on_disk'], true);
      expect(data['temp_exists'], true);
      expect(data['stream_length'], size);
      // a file on disk keeps its first 128 KB, for the JPEG image size
      expect(data['head_length'], 128 * 1024);
      expect(data['head_ok'], true);

      File temp = File(data['temp']);
      for (int i = 0; i < 50 && temp.existsSync(); i++) {
        await Future<void>.delayed(Duration(milliseconds: 10));
      }
      expect(temp.existsSync(), false);
    });

    test('moveTo() moves the temp file and bytes still work', () async {
      int size = 2 * 1024 * 1024;
      (int, String) res = await send(
        '/store',
        multipart(size),
        contentType: 'multipart/form-data; boundary=$boundary',
      );
      Map<String, dynamic> data = jsonDecode(res.$2);
      expect(data['temp_exists'], false);
      expect(data['bytes'], size);
      File saved = File('${Directory.current.path}/storage${data['saved']}');
      expect(saved.lengthSync(), size);
    });

    test('stream response is piped', () async {
      DoxHttpClientResponse res = await httpClient.get(
        Uri.parse('$baseUrl/stream'),
      );
      expect(res.statusCode, 200);
      expect(res.body.split(',').length, 101);
    });

    test('json response has Content-Length', () async {
      DoxHttpClientResponse res = await httpClient.post(
        Uri.parse('$baseUrl/echo'),
        headers: <String, String>{'content-type': 'application/json'},
        body: '{"a":"ü"}',
      );
      expect(res.headers['content-length'], '${res.bodyBytes.length}');
      expect(res.headers['content-type'], contains('application/json'));
    });

    test('file response with Content-Length, type and Range', () async {
      Uri url = Uri.parse('$baseUrl/file');
      DoxHttpClientResponse full = await httpClient.get(url);
      expect(full.statusCode, 200);
      expect(full.body, '0123456789abcdefghij');
      expect(full.headers['content-length'], '20');
      expect(full.headers['content-type'], startsWith('text/plain'));
      expect(full.headers['accept-ranges'], 'bytes');

      DoxHttpClientResponse part = await httpClient.get(
        url,
        headers: <String, String>{'range': 'bytes=2-5'},
      );
      expect(part.statusCode, 206);
      expect(part.body, '2345');
      expect(part.headers['content-range'], 'bytes 2-5/20');

      DoxHttpClientResponse tail = await httpClient.get(
        url,
        headers: <String, String>{'range': 'bytes=-3'},
      );
      expect(tail.body, 'hij');

      DoxHttpClientResponse open = await httpClient.get(
        url,
        headers: <String, String>{'range': 'bytes=18-'},
      );
      expect(open.body, 'ij');

      DoxHttpClientResponse bad = await httpClient.get(
        url,
        headers: <String, String>{'range': 'bytes=50-60'},
      );
      expect(bad.statusCode, 416);
      expect(bad.headers['content-range'], 'bytes */20');

      // numbers too big for an int: 416 for a start, whole file for a suffix
      String huge = '99999999999999999999';
      DoxHttpClientResponse bigStart = await httpClient.get(
        url,
        headers: <String, String>{'range': 'bytes=$huge-'},
      );
      expect(bigStart.statusCode, 416);
      DoxHttpClientResponse bigEnd = await httpClient.get(
        url,
        headers: <String, String>{'range': 'bytes=18-$huge'},
      );
      expect(bigEnd.body, 'ij');
      DoxHttpClientResponse bigTail = await httpClient.get(
        url,
        headers: <String, String>{'range': 'bytes=-$huge'},
      );
      expect(bigTail.body, '0123456789abcdefghij');
    });

    test('If-Range with a strong ETag keeps the Range', () async {
      Uri url = Uri.parse('$baseUrl/file-etag');
      DoxHttpClientResponse part = await httpClient.get(
        url,
        headers: <String, String>{'range': 'bytes=0-1', 'if-range': '"v1"'},
      );
      expect(part.statusCode, 206);
      expect(part.body, '01');
      for (String ifRange in <String>['"v2"', 'W/"v1"']) {
        DoxHttpClientResponse full = await httpClient.get(
          url,
          headers: <String, String>{'range': 'bytes=0-1', 'if-range': ifRange},
        );
        expect(full.statusCode, 200, reason: ifRange);
        expect(full.body, '0123456789abcdefghij', reason: ifRange);
      }
    });

    test('trusted proxy: X-Forwarded-For and X-Forwarded-Proto', () async {
      DoxHttpClientResponse res = await httpClient.get(
        Uri.parse('$baseUrl/ip'),
        headers: <String, String>{
          'x-forwarded-for': '6.6.6.6, 1.2.3.4',
          'x-forwarded-proto': 'https',
        },
      );
      expect(jsonDecode(res.body), <String, dynamic>{
        'ip': '1.2.3.4',
        'scheme': 'https',
      });

      DoxHttpClientResponse plain = await httpClient.get(
        Uri.parse('$baseUrl/ip'),
      );
      expect(jsonDecode(plain.body)['scheme'], 'http');
    });

    test('trusted proxy: X-Forwarded-For on two lines (HAProxy)', () async {
      // the client sent the first line, the proxy added the second
      Socket socket = await Socket.connect(
        'localhost',
        Dox().server.httpServer.port,
      );
      socket.write(
        'GET /ip HTTP/1.1\r\n'
        'Host: localhost\r\n'
        'X-Forwarded-For: 6.6.6.6\r\n'
        'X-Forwarded-For: 1.2.3.4\r\n'
        'Connection: close\r\n\r\n',
      );
      String raw = await utf8.decoder.bind(socket).join();
      socket.destroy();
      expect(raw, contains('"ip":"1.2.3.4"'));
    });
  });
}
