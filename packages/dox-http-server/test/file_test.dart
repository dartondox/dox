import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

late DoxHttpServer server;
late Directory dir;
late File big;

Future<(int, Map<String, String>, Uint8List)> get(
  String path, {
  String method = 'GET',
}) async {
  HttpClient client = HttpClient();
  HttpClientRequest req = await client.openUrl(
    method,
    Uri.parse('http://127.0.0.1:${server.port}$path'),
  );
  HttpClientResponse res = await req.close();
  BytesBuilder body = BytesBuilder();
  await res.forEach(body.add);
  Map<String, String> h = <String, String>{};
  res.headers.forEach((String k, List<String> v) => h[k] = v.join(','));
  client.close();
  return (res.statusCode, h, body.takeBytes());
}

/// the memory cache of [DoxFile.openCached] is not on Windows: there the
/// file comes from the disk, with the same data
final bool _memory = !Platform.isWindows;

/// [f] has [text]: from memory where there is the cache, else from the disk
void _kept(DoxFile f, String text) {
  if (_memory) {
    expect(String.fromCharCodes(f.bytes!), text);
  } else {
    expect(f.bytes, isNull);
    expect(f.length, text.length);
  }
  f.close();
}

void main() {
  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('epoll_file');
    big = File('${dir.path}/big.bin')
      ..writeAsBytesSync(List<int>.generate(3 << 20, (int i) => i * 7 & 0xff));
    File('${dir.path}/a.txt').writeAsStringSync('plain');
    File('${dir.path}/a.txt.gz').writeAsStringSync('packed');
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  setUp(() async {
    server = await DoxHttpServer.bind(0, address: InternetAddress.loopbackIPv4);
    server.listen((HttpRequest r) async {
      DoxHttpRequest req = r as DoxHttpRequest;
      Uri u = req.uri;
      List<String> paths = <String>[
        '${dir.path}${u.path}',
        if (u.queryParameters['gz'] != null) '${dir.path}${u.path}.gz',
      ];
      DoxFile? file = u.queryParameters['mem'] != null
          ? DoxFile.openCached(paths)
          : DoxFile.open(paths);
      if (file == null) {
        req.response.statusCode = 404;
        await req.response.close();
        return;
      }
      int start = int.parse(u.queryParameters['start'] ?? '0');
      String? len = u.queryParameters['len'];
      try {
        await req.response.addOpened(
          file,
          start: start,
          length: len == null ? null : int.parse(len),
        );
      } on HttpException {
        // the client left
      }
    });
  });
  tearDown(() async {
    await server.close(force: true);
    // every byte the budget counted is given back
    expect(server.buffered, 0, reason: 'bytes still counted');
    expect(server.answers, 0, reason: 'answer bytes still counted');
  });

  test('a big file, whole and a range', () async {
    Uint8List want = big.readAsBytesSync();
    var (int status, Map<String, String> h, Uint8List body) = await get(
      '/big.bin',
    );
    expect(status, 200);
    expect(h['content-length'], '${want.length}');
    expect(body, want);
    (status, h, body) = await get('/big.bin?start=1000&len=70000');
    expect(body, want.sublist(1000, 71000));
  });

  test('HEAD sends the length, no body', () async {
    var (int status, Map<String, String> h, Uint8List body) = await get(
      '/a.txt',
      method: 'HEAD',
    );
    expect(status, 200);
    expect(h['content-length'], '5');
    expect(body, isEmpty);
  });

  test('missing file, folder, and the first other path that is there', () {
    expect(DoxFile.open(<String>['${dir.path}/none']), isNull);
    expect(DoxFile.open(<String>[dir.path]), isNull);
    expect(DoxFile.open(<String>['${dir.path}/a.txt/x']), isNull);
    DoxFile f = DoxFile.open(<String>[
      '${dir.path}/a.txt',
      '${dir.path}/a.txt.br',
      '${dir.path}/a.txt.gz',
    ])!;
    expect(f.path, '${dir.path}/a.txt.gz');
    expect(f.length, 6);
    expect(
      f.modified.difference(DateTime.now()).abs(),
      lessThan(const Duration(minutes: 5)),
    );
    f.close();
  });

  test('the path it found is kept; when it goes away it looks again', () {
    File('${dir.path}/c.txt').writeAsStringSync('plain');
    File gz = File('${dir.path}/c.txt.gz')..writeAsStringSync('packed');
    List<String> paths = <String>['${dir.path}/c.txt', '${dir.path}/c.txt.gz'];
    DoxFile f = DoxFile.open(paths)!;
    expect(f.path, gz.path);
    f.close();
    gz.deleteSync();
    f = DoxFile.open(paths)!;
    expect(f.path, '${dir.path}/c.txt');
    f.close();
    File('${dir.path}/c.txt').deleteSync();
    expect(DoxFile.open(paths), isNull);
  });

  test('openCached: a file that did not change comes from memory', () async {
    File small = File('${dir.path}/m.txt')..writeAsStringSync('one');
    File large = File('${dir.path}/m.bin')
      ..writeAsBytesSync(Uint8List(DoxFile.maxCached + 1));
    // a file that changed in the last 2 s is not kept
    DoxFile f = DoxFile.openCached(<String>[small.path])!;
    expect(f.bytes, isNull);
    f.close();
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    _kept(DoxFile.openCached(<String>[small.path])!, 'one');
    _kept(DoxFile.openCached(<String>[small.path])!, 'one');
    // a change is seen at once: it comes from the disk again
    small.writeAsStringSync('two!');
    f = DoxFile.openCached(<String>[small.path])!;
    expect(f.bytes, isNull);
    expect(f.length, 4);
    f.close();
    small.deleteSync();
    expect(DoxFile.openCached(<String>[small.path]), isNull);
    f = DoxFile.openCached(<String>[large.path])!;
    expect(f.bytes, isNull);
    f.close();
  });

  test(
    'a file in memory that changes: the next read gets the new data',
    () async {
      File f = File('${dir.path}/u.txt')..writeAsStringSync('one');
      await Future<void>.delayed(const Duration(milliseconds: 2100));
      // read twice: the second one comes from memory
      expect(String.fromCharCodes((await get('/u.txt?mem=1')).$3), 'one');
      _kept(DoxFile.openCached(<String>[f.path])!, 'one');
      expect(String.fromCharCodes((await get('/u.txt?mem=1')).$3), 'one');
      // same size, so only the change time tells
      f.writeAsStringSync('six');
      expect(String.fromCharCodes((await get('/u.txt?mem=1')).$3), 'six');
      // another size
      f.writeAsStringSync('seven');
      expect(String.fromCharCodes((await get('/u.txt?mem=1')).$3), 'seven');
      // after it settles it is kept again, with the new data
      await Future<void>.delayed(const Duration(milliseconds: 2100));
      expect(String.fromCharCodes((await get('/u.txt?mem=1')).$3), 'seven');
      _kept(DoxFile.openCached(<String>[f.path])!, 'seven');
      f.writeAsStringSync('eight');
      expect(String.fromCharCodes((await get('/u.txt?mem=1')).$3), 'eight');
    },
  );

  test('a .br from memory is not served once its main file is gone', () async {
    File main = File('${dir.path}/b.txt')..writeAsStringSync('plain');
    File('${dir.path}/b.txt.br').writeAsStringSync('packed');
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    List<String> paths = <String>[main.path, '${main.path}.br'];
    DoxFile.openCached(paths)!.close();
    _kept(DoxFile.openCached(paths)!, 'packed');
    main.deleteSync();
    // like before the caches: paths[0] must be there
    expect(DoxFile.openCached(paths), isNull);
    expect(DoxFile.open(paths), isNull);
  });

  test('a full cache makes room: new files are kept again', () async {
    // more than the 16 MB of the cache, in files of the largest size
    List<String> names = <String>[
      for (int i = 0; i < 140; i++) '${dir.path}/full$i.bin',
    ];
    for (String name in names) {
      File(name).writeAsBytesSync(Uint8List(DoxFile.maxCached)..[0] = 7);
    }
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    for (String name in names) {
      DoxFile.openCached(<String>[name])!.close();
    }
    // the last ones went in after the cache was full
    DoxFile last = DoxFile.openCached(<String>[names.last])!;
    expect(last.length, DoxFile.maxCached);
    if (_memory) expect(last.bytes![0], 7);
    if (!_memory) expect(last.bytes, isNull);
    last.close();
  });

  test('a file from memory gets gzip like a file from the disk', () async {
    server.autoCompress = true;
    String text = 'dox ' * 300;
    File('${dir.path}/z.txt').writeAsStringSync(text);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    DoxFile.openCached(<String>['${dir.path}/z.txt'])!.close();
    HttpClient client = HttpClient();
    HttpClientRequest req = await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.port}/z.txt?mem=1'),
    );
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
    HttpClientResponse res = await req.close();
    expect(res.headers.value(HttpHeaders.contentEncodingHeader), 'gzip');
    expect(res.contentLength, lessThan(text.length));
    expect(await res.transform(const SystemEncoding().decoder).join(), text);
    // 64 KB and more: no gzip, the same as a file from the disk
    String big = 'x' * (100 * 1024);
    File('${dir.path}/z2.txt').writeAsStringSync(big);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    DoxFile.openCached(<String>['${dir.path}/z2.txt'])!.close();
    req = await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.port}/z2.txt?mem=1'),
    );
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
    res = await req.close();
    expect(res.headers.value(HttpHeaders.contentEncodingHeader), isNull);
    expect(res.contentLength, big.length);
    expect(await res.transform(const SystemEncoding().decoder).join(), big);
    client.close();
  });

  test('a file from memory goes out whole, as a range, and on HEAD', () async {
    File('${dir.path}/k.txt').writeAsStringSync('0123456789');
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    // the first call keeps it, the next ones come from memory
    DoxFile.openCached(<String>['${dir.path}/k.txt'])!.close();
    _kept(DoxFile.openCached(<String>['${dir.path}/k.txt'])!, '0123456789');
    (int, Map<String, String>, Uint8List) r = await get('/k.txt?mem=1');
    expect(r.$1, 200);
    expect(r.$2['content-length'], '10');
    expect(String.fromCharCodes(r.$3), '0123456789');
    r = await get('/k.txt?mem=1&start=2&len=3');
    expect(String.fromCharCodes(r.$3), '234');
    r = await get('/k.txt?mem=1', method: 'HEAD');
    expect(r.$2['content-length'], '10');
    expect(r.$3, isEmpty);
  });

  test('a path with UTF-8 bytes of more than one byte', () {
    File('${dir.path}/café ü.txt').writeAsStringSync('utf8');
    DoxFile f = DoxFile.open(<String>['${dir.path}/café ü.txt'])!;
    expect(f.length, 4);
    f.close();
    expect(DoxFile.open(<String>['${dir.path}/cafe ü.txt']), isNull);
  });

  test('pipelined: file answers come in order on one connection', () async {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.add(
      'GET /a.txt HTTP/1.1\r\nhost: x\r\n\r\n'
              'GET /a.txt?gz=1 HTTP/1.1\r\nhost: x\r\n\r\n'
              'GET /a.txt HTTP/1.1\r\nhost: x\r\nconnection: close\r\n\r\n'
          .codeUnits,
    );
    BytesBuilder out = BytesBuilder();
    await s
        .listen(out.add)
        .asFuture<void>()
        .timeout(const Duration(seconds: 5));
    s.destroy();
    String text = String.fromCharCodes(out.takeBytes());
    expect(
      RegExp(r'\r\n\r\n(plain|packed)')
          .allMatches(text)
          .map((RegExpMatch m) => m[1]),
      <String>['plain', 'packed', 'plain'],
    );
  });

  test('a client that leaves in the middle', () async {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.add('GET /big.bin HTTP/1.1\r\nhost: x\r\n\r\n'.codeUnits);
    await s.first;
    s.destroy();
    // the server is fine afterwards
    var (int status, _, Uint8List body) = await get('/a.txt');
    expect(status, 200);
    expect(String.fromCharCodes(body), 'plain');
  });
}
