// A plain server with the dart:io HttpServer API.
//
//   dart run example/main.dart
//   curl http://127.0.0.1:3000/
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';

Future<void> main() async {
  DoxHttpServer server = await DoxHttpServer.bind(3000);
  // HTTP/2 is off by default. With it on, the server also accepts h2c
  // (prior knowledge), and ALPN h2 with TLS.
  server.http2 = true;
  print('Listening on http://127.0.0.1:${server.port}');

  await for (HttpRequest request in server) {
    await handle(request);
  }
}

Future<void> handle(HttpRequest request) async {
  HttpResponse response = request.response;
  if (request.uri.path == '/json') {
    response.headers.contentType = ContentType.json;
    response.write('{"message":"Hello"}');
  } else {
    response.write('Hello from dox_http_server');
  }
  await response.close();
}
