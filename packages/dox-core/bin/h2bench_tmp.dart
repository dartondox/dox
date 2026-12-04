// TEMP bench server, delete after the h2c bench
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_native/dox_http_native.dart';
import 'package:dox_http_server/dox_http_server.dart';

final Uint8List _big = Uint8List(1024 * 1024);

Future<void> main(List<String> args) async {
  bool native = (Platform.environment['DOX_SERVER'] ?? 'dart') == 'native';
  bool tls = Platform.environment['TLS'] == '1';
  HttpServer server;
  if (native) {
    server = await NativeHttpServer.bind(8080, address: InternetAddress.anyIPv4, http2: true, streamBodies: true, tls: tls ? const TlsOptions(certificatePath: '/b/cert.pem', keyPath: '/b/key.pem') : null);
  } else {
    DartHttpServer s = await DartHttpServer.bind(8080, address: InternetAddress.anyIPv4, tls: tls ? const DartTlsOptions(certificatePath: '/b/cert.pem', keyPath: '/b/key.pem') : null);
    s.http2 = true;
    server = s;
  }
  print('listening ${native ? 'native' : 'dart'}');
  server.listen(_handle);
}

Future<void> _handle(HttpRequest req) async {
  if (req.method == 'POST') await req.drain<void>();
  if (req.uri.path == '/big') {
    req.response.headers.contentType = ContentType.binary;
    req.response.add(_big);
  } else if (req.uri.path == '/json') {
    req.response.headers.contentType = ContentType.json;
    req.response.write('{"message":"Hello, World!","items":[1,2,3,4,5]}');
  } else {
    req.response.headers.contentType = ContentType.text;
    req.response.write('Hello, World!');
  }
  await req.response.close();
}
