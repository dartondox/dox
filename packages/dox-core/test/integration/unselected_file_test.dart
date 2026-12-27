import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/app.dart';

/// https://github.com/dartondox/dox/issues/751
void main() {
  setUpAll(() async {
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        cache: config.cache,
      ),
    );
    Route.post('/unselected', (DoxRequest req) {
      return <String>[
        for (MapEntry<String, Object> part in req.requestBody.parts!)
          req.requestBody.isUnselectedFile(part)
              ? 'unselected "${part.value}"'
              : part.value is RequestFile
              ? 'file ${(part.value as RequestFile).length}'
              : 'text "${part.value}"',
      ];
    });
  });

  tearDownAll(() => Dox().server.close());

  Future<Object?> send(List<String> parts, {required bool chunked}) async {
    List<int> body = utf8.encode('${parts.join()}--B--\r\n');
    HttpClient client = HttpClient();
    try {
      HttpClientRequest req = await client.post(
        'localhost',
        Dox().server.httpServer.port,
        '/unselected',
      );
      req.headers.set('content-type', 'multipart/form-data; boundary=B');
      if (!chunked) req.contentLength = body.length;
      req.add(body);
      HttpClientResponse res = await req.close();
      String text = await utf8.decodeStream(res);
      expect(res.statusCode, 200, reason: text);
      return jsonDecode(text);
    } finally {
      client.close(force: true);
    }
  }

  String part(String params, [String value = '']) =>
      '--B\r\nContent-Disposition: form-data; name="file"$params\r\n\r\n'
      '$value\r\n';

  String text = part('');
  String unselected = part('; filename=""');
  String empty = part('; filename="a.bin"');

  for (bool chunked in <bool>[false, true]) {
    test('content with an empty filename, chunked $chunked', () async {
      expect(
        await send(<String>[
          part('; filename=""', 'hello'),
          part('', 'hello'),
        ], chunked: chunked),
        <String>['unselected "hello"', 'text "hello"'],
      );
    });
  }

  // 2 MB is more than a server holds: the usual reader streams it
  for (int size in <int>[5, 2 * 1024 * 1024]) {
    String file = part('; filename="b.bin"', 'x' * size);
    for (bool chunked in <bool>[false, true]) {
      test('$size bytes, chunked $chunked', () async {
        expect(
          await send(<String>[text, file, unselected, empty], chunked: chunked),
          <String>['text ""', 'file $size', 'unselected ""', 'file 0'],
        );
        expect(
          await send(<String>[unselected, file, text], chunked: chunked),
          <String>['unselected ""', 'file $size', 'text ""'],
        );
      });
    }
  }
}
