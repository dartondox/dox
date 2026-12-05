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
      DoxFile? file = DoxFile.open(paths);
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
  tearDown(() => server.close(force: true));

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
