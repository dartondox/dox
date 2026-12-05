import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_static_handler.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';
import '../utils/backend.dart';

/// keeps what the app reports
class RecordingHandler extends ExceptionHandler {
  const RecordingHandler();

  static final List<Object> seen = <Object>[];

  @override
  void report(Object error, StackTrace stackTrace) {
    seen.add(error);
  }
}

late String lockedPath;

// a controller that returns a file with no read permission
File lockedFile(DoxRequest req) => File(lockedPath);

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
    await File('${dir.path}/locked.js').writeAsString('locked plain');
    await File('${dir.path}/locked.js.br').writeAsString('NO');
    await File('${dir.path}/locked.js.gz').writeAsString(gz);
    await Process.run('chmod', <String>['000', '${dir.path}/locked.js.br']);
    await File('${dir.path}/empty.txt').writeAsString('');
    // more than the 256 bytes from which the server gzips a text body
    await File('${dir.path}/big.css').writeAsString('a{color:red}' * 100);
    await File('${dir.path}/packed.css').writeAsString('b{color:red}' * 100);
    await File('${dir.path}/packed.css.gz').writeAsString(gz);

    lockedPath = '${dir.path}/locked.js.br';
    Route.get('/locked-file', lockedFile);
    Route.staticFiles('packed', dir.path, precompressed: true);
    Route.staticFiles('plain', dir.path);
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        // gzip of the server: it must not touch a compressed file
        compress: true,
        exceptionHandler: const RecordingHandler(),
      ),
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

  test('a compressed file that can not be read is not used', () async {
    // `locked.js.br` has no read permission: the gzip file is next
    (HttpClientResponse, String) got = await get(
      '/packed/locked.js',
      accept: 'br, gzip',
    );
    expect(got.$1.statusCode, 200);
    expect(got.$2, gz);
    expect(got.$1.headers.value('content-encoding'), 'gzip');

    // no other coding: the file itself
    (HttpClientResponse, String) plainFile = await get(
      '/packed/locked.js',
      accept: 'br',
    );
    expect(plainFile.$1.statusCode, 200);
    expect(plainFile.$2, 'locked plain');
    expect(plainFile.$1.headers.value('content-encoding'), isNull);
  }, skip: Platform.isWindows ? 'chmod' : null);

  test('a controller file that can not be read: 500 and a report', () async {
    RecordingHandler.seen.clear();
    (HttpClientResponse, String) got = await get('/locked-file');
    expect(got.$1.statusCode, 500);
    expect(RecordingHandler.seen.single, isA<FileSystemException>());

    // a static file that can not be used is not an error of the app
    RecordingHandler.seen.clear();
    await get('/packed/locked.js', accept: 'br');
    expect(RecordingHandler.seen, isEmpty);
  }, skip: Platform.isWindows ? 'chmod' : null);

  test(
    'gzip of the server does not compress a compressed file',
    skip: skipOnDartIo('compress is a setting of the built-in servers'),
    () async {
      // the file has a `.gz`: its bytes go out as they are, one coding
      (HttpClientResponse, String) packed = await get(
        '/packed/packed.css',
        accept: 'gzip',
      );
      expect(packed.$2, gz);
      expect(packed.$1.headers['content-encoding'], <String>['gzip']);
      expect(packed.$1.headers['vary'], <String>['Accept-Encoding']);

      // no `.gz` file: the server gzips the text, as for a folder with no
      // `precompressed`
      for (String folder in <String>['packed', 'plain']) {
        HttpClientRequest req = await client.get(
          '127.0.0.1',
          port,
          '/$folder/big.css',
        );
        req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
        HttpClientResponse res = await req.close();
        List<int> body = await res.fold<List<int>>(
          <int>[],
          (List<int> all, List<int> part) => all..addAll(part),
        );
        expect(res.headers['content-encoding'], <String>[
          'gzip',
        ], reason: folder);
        expect(res.headers['vary'], <String>[
          'Accept-Encoding',
        ], reason: folder);
        expect(String.fromCharCodes(gzip.decode(body)), 'a{color:red}' * 100);
      }
    },
  );

  test('an empty file is sent with no body', () async {
    for (String folder in <String>['packed', 'plain']) {
      (HttpClientResponse, String) got = await get(
        '/$folder/empty.txt',
        accept: 'br, gzip',
      );
      expect(got.$1.statusCode, 200, reason: folder);
      expect(got.$1.headers.contentLength, 0, reason: folder);
      expect(got.$2, '', reason: folder);
    }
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
    expect(again.$1.headers.value('content-encoding'), isNull);
    expect(again.$1.headers.value('vary'), contains('Accept-Encoding'));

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
    expect(acceptedQuality('br;q=NaN', 'br'), 0);
    expect(acceptedQuality('br;q=Infinity', 'br'), 0);
    expect(acceptedQuality('br;q=1e3', 'br'), 0);
    expect(acceptedQuality('br;q=-1', 'br'), 0);
    expect(acceptedQuality('x-gzip', 'gzip'), 1);
    expect(acceptedQuality('X-GZIP;q=0.4', 'gzip'), 0.4);
  });
}
