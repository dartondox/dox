import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_static_handler.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';

/// `Route.staticFiles(..., precompressed: true)`: `name.br` and `name.gz`
/// are sent when the client accepts the coding.
void main() {
  late Directory dir;
  late int port;
  late HttpClient client;

  // not real brotli or gzip: Dox sends the bytes of the file as they are
  const String plain = 'console.log("plain plain plain plain")';
  const String br = 'BR-BYTES';
  const String gz = 'GZIP-BYTES-1';

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('dox_static_packed_');
    await File('${dir.path}/app.js').writeAsString(plain);
    await File('${dir.path}/app.js.br').writeAsString(br);
    await File('${dir.path}/app.js.gz').writeAsString(gz);
    await File('${dir.path}/only-gz.css').writeAsString('a{color:red}');
    await File('${dir.path}/only-gz.css.gz').writeAsString(gz);
    await File('${dir.path}/alone.txt').writeAsString('alone');
    await Directory('${dir.path}/folder.js.br').create();
    await File('${dir.path}/folder.js').writeAsString('folder');

    Route.staticFiles('packed', dir.path, precompressed: true);
    Route.staticFiles('plain', dir.path);
    await startHttpServer(
      AppConfig(appKey: testAppKey, serverPort: 0, totalIsolate: 1),
    );
    port = Dox().server.httpServer.port;
    client = HttpClient()..autoUncompress = false;
  });

  tearDownAll(() async {
    client.close(force: true);
    await Dox().server.close(force: true);
    await dir.delete(recursive: true);
  });

  /// GET [path]. [accept] null sends no `Accept-Encoding`.
  Future<(HttpClientResponse, String)> get(
    String path, {
    String? accept,
    Map<String, String> headers = const <String, String>{},
  }) async {
    HttpClientRequest req = await client.get('127.0.0.1', port, path);
    req.headers.removeAll(HttpHeaders.acceptEncodingHeader);
    if (accept != null) {
      req.headers.set(HttpHeaders.acceptEncodingHeader, accept);
    }
    headers.forEach(req.headers.set);
    HttpClientResponse res = await req.close();
    String body = await systemEncoding.decodeStream(res);
    return (res, body);
  }

  test('brotli wins when the client accepts the two', () async {
    (HttpClientResponse, String) got = await get(
      '/packed/app.js',
      accept: 'br;q=1, gzip;q=0.8',
    );
    expect(got.$1.statusCode, 200);
    expect(got.$2, br);
    expect(got.$1.headers.value('content-encoding'), 'br');
    expect(got.$1.headers.value('vary'), contains('Accept-Encoding'));
    expect(got.$1.headers.contentLength, br.length);
    expect(got.$1.headers.contentType!.mimeType, contains('javascript'));
    expect(got.$1.headers.value('etag'), endsWith('-br"'));

    expect((await get('/packed/app.js', accept: 'gzip, br')).$2, br);
  });

  test('the q of the client picks the coding', () async {
    (HttpClientResponse, String) got = await get(
      '/packed/app.js',
      accept: 'gzip, br;q=0.5',
    );
    expect(got.$2, gz);
    expect(got.$1.headers.value('content-encoding'), 'gzip');
    expect(got.$1.headers.value('etag'), endsWith('-gzip"'));

    expect((await get('/packed/app.js', accept: 'gzip')).$2, gz);
    expect((await get('/packed/app.js', accept: 'br;q=0, gzip')).$2, gz);
    expect((await get('/packed/app.js', accept: '*')).$2, br);
  });

  test('a client that accepts none gets the file', () async {
    for (String? accept in <String?>[null, 'identity', 'br;q=0, gzip;q=0']) {
      (HttpClientResponse, String) got = await get(
        '/packed/app.js',
        accept: accept,
      );
      expect(got.$2, plain, reason: '$accept');
      expect(got.$1.headers.value('content-encoding'), isNull);
      // a cache must still know that the answer depends on the header
      expect(got.$1.headers.value('vary'), contains('Accept-Encoding'));
      expect(got.$1.headers.value('etag'), isNot(contains('-br')));
    }
  });

  test('only the coding that has a file is sent', () async {
    (HttpClientResponse, String) got = await get(
      '/packed/only-gz.css',
      accept: 'br, gzip',
    );
    expect(got.$2, gz);
    expect(got.$1.headers.value('content-encoding'), 'gzip');
    expect(got.$1.headers.contentType!.mimeType, 'text/css');

    expect((await get('/packed/only-gz.css', accept: 'br')).$2, 'a{color:red}');
    expect((await get('/packed/alone.txt', accept: 'br, gzip')).$2, 'alone');
    // `folder.js.br` is a folder, not a file
    expect((await get('/packed/folder.js', accept: 'br')).$2, 'folder');
  });

  test('304 and Range use the compressed file', () async {
    (HttpClientResponse, String) first = await get(
      '/packed/app.js',
      accept: 'br',
    );
    String etag = first.$1.headers.value('etag')!;
    (HttpClientResponse, String) again = await get(
      '/packed/app.js',
      accept: 'br',
      headers: <String, String>{'if-none-match': etag},
    );
    expect(again.$1.statusCode, 304);

    // the tag of the brotli file does not match the gzip file
    (HttpClientResponse, String) other = await get(
      '/packed/app.js',
      accept: 'gzip',
      headers: <String, String>{'if-none-match': etag},
    );
    expect(other.$1.statusCode, 200);
    expect(other.$2, gz);

    (HttpClientResponse, String) part = await get(
      '/packed/app.js',
      accept: 'br',
      headers: <String, String>{'range': 'bytes=3-7'},
    );
    expect(part.$1.statusCode, 206);
    expect(part.$2, br.substring(3, 8));
    expect(part.$1.headers.value('content-encoding'), 'br');
  });

  test('a folder without precompressed sends the file, as before', () async {
    (HttpClientResponse, String) got = await get(
      '/plain/app.js',
      accept: 'identity',
    );
    expect(got.$2, plain);
    expect(got.$1.headers.value('content-encoding'), isNull);
    expect(got.$1.headers.value('vary'), isNull);

    // the `.br` file is a file like any other
    expect((await get('/plain/app.js.br', accept: 'identity')).$2, br);
  });

  test('acceptedQuality reads Accept-Encoding', () {
    expect(acceptedQuality('gzip, br', 'br'), 1);
    expect(acceptedQuality('gzip;q=0.8, BR ; Q=0.3', 'br'), 0.3);
    expect(acceptedQuality('gzip', 'br'), 0);
    expect(acceptedQuality('*;q=0.2, gzip', 'br'), 0.2);
    expect(acceptedQuality('*;q=0.2, br;q=0', 'br'), 0);
    expect(acceptedQuality('br;q=oops', 'br'), 0);
    expect(acceptedQuality('', 'br'), 0);
    expect(acceptedQuality('brotli', 'br'), 0);
  });
}
