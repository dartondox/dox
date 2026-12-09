import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/app.dart';

/// `AppConfig.maxFormFields`: a body of many very small fields.
void main() {
  const String boundary = 'XBOUNDARY';

  setUpAll(() async {
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        cache: config.cache,
        maxFormFields: 100,
      ),
    );
    Route.post('/form', (DoxRequest req) => 'fields ${req.body.length}');
  });

  tearDownAll(() async {
    await Dox().server.close();
  });

  /// Sends one request on a socket that asks to stay open. Gives the
  /// answer, and true when the server closed the connection after it.
  Future<(String, bool)> send(String type, String body) async {
    Socket socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      Dox().server.httpServer.port,
    );
    List<int> bytes = latin1.encode(body);
    socket.add(
      latin1.encode(
        'POST /form HTTP/1.1\r\nhost: x\r\ncontent-type: $type\r\n'
        'content-length: ${bytes.length}\r\n\r\n',
      ),
    );
    socket.add(bytes);
    await socket.flush();
    BytesBuilder answer = BytesBuilder();
    bool closed = true;
    await socket
        .listen(answer.add, onError: (Object _) {})
        .asFuture<void>()
        .timeout(
          const Duration(seconds: 1),
          onTimeout: () {
            closed = false;
          },
        );
    socket.destroy();
    return (latin1.decode(answer.takeBytes()), closed);
  }

  String fields(int n) =>
      List<String>.generate(n, (int i) => 'k$i=1').join('&');

  String parts(int n) {
    StringBuffer out = StringBuffer();
    for (int i = 0; i < n; i++) {
      out.write(
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="k$i"\r\n\r\nx\r\n',
      );
    }
    out.write('--$boundary--\r\n');
    return out.toString();
  }

  const String urlEncoded = 'application/x-www-form-urlencoded';
  const String multipart = 'multipart/form-data; boundary=$boundary';

  test('urlencoded: maxFormFields fields are read, the connection stays '
      'open', () async {
    (String, bool) r = await send(urlEncoded, fields(100));
    expect(r.$1, startsWith('HTTP/1.1 200'));
    expect(r.$1, endsWith('fields 100'));
    expect(r.$2, isFalse);
  });

  test('urlencoded: one field more gets 413 and the connection '
      'closes', () async {
    (String, bool) r = await send(urlEncoded, fields(101));
    expect(r.$1, startsWith('HTTP/1.1 413'));
    expect(r.$2, isTrue);
  });

  test('urlencoded: an empty field is no field', () async {
    (String, bool) r = await send(urlEncoded, '&&&${fields(100)}&&&');
    expect(r.$1, startsWith('HTTP/1.1 200'));
  });

  test('multipart: maxFormFields parts are read', () async {
    (String, bool) r = await send(multipart, parts(100));
    expect(r.$1, startsWith('HTTP/1.1 200'));
    expect(r.$1, endsWith('fields 100'));
  });

  test('multipart: one part more gets 413 and the connection '
      'closes', () async {
    (String, bool) r = await send(multipart, parts(101));
    expect(r.$1, startsWith('HTTP/1.1 413'));
    expect(r.$2, isTrue);
  });
}
