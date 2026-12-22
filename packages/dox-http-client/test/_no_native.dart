import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_client/dox_http_client.dart';
import 'package:dox_http_client/src/native.dart';
import 'package:dox_io/tls.dart';

/// For native_test.dart, with no native libraries: plain
/// `http://` works, and the rest says what is missing.
Future<void> main() async {
  if (hasNative || Tls.hasLibrary) throw StateError('a library is there');
  HttpServer server = await HttpServer.bind('127.0.0.1', 0);
  server.listen((HttpRequest request) {
    String? asked = request.headers.value('accept-encoding');
    if (request.uri.path == '/gzip') {
      request.response.headers.set('content-encoding', 'gzip');
    }
    request.response
      ..write('asked for $asked')
      ..close();
  });
  Uri url = Uri.parse('http://127.0.0.1:${server.port}/');
  DoxHttpClient client = DoxHttpClient(trustedCertificates: 'any');
  String body = (await client.get(url)).body;
  if (body != 'asked for null') throw StateError(body);
  Uri coded = url.resolve('/gzip');
  body = (await client.get(
    coded,
    headers: <String, String>{'accept-encoding': 'gzip'},
  )).body;
  if (body != 'asked for gzip') throw StateError(body);

  await _unsupported('build_native', client.get(coded));
  await _unsupported('build_native', client.sendStreamed('GET', coded));
  Uri secure = Uri.parse('https://127.0.0.1:${server.port}/');
  await _unsupported('build_tls', client.get(secure));
  await _unsupported(
    'build_tls',
    client.sendStreamed(
      'POST',
      secure,
      body: Stream<List<int>>.value(Uint8List(1)),
    ),
  );
  client.close();
  await server.close();
  stdout.write('ok');
}

Future<void> _unsupported(String tool, Future<Object?> answer) async {
  try {
    await answer;
  } on UnsupportedError catch (error) {
    if ('$error'.contains(tool)) return;
  }
  throw StateError('no UnsupportedError');
}
