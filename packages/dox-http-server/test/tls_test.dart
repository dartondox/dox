// needs libdox_tls (tool/build_tls.sh, tool/build_tls.ps1 on Windows)
@TestOn('linux || mac-os || windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:http2/http2.dart';
import 'package:test/test.dart';

late Directory dir;
late DoxHttpServer server;
late Future<void> Function(HttpRequest req) handler;

/// a self-signed certificate for localhost: `cert<n>.pem` and `key<n>.pem`
void makeCert(int n) {
  ProcessResult made = Process.runSync('openssl', <String>[
    'req',
    '-x509',
    '-newkey',
    'ec',
    '-pkeyopt',
    'ec_paramgen_curve:P-256',
    '-nodes',
    '-days',
    '1',
    '-subj',
    '/CN=dox test $n',
    '-addext',
    'subjectAltName=DNS:localhost,IP:127.0.0.1',
    '-keyout',
    '${dir.path}/key$n.pem',
    '-out',
    '${dir.path}/cert$n.pem',
  ]);
  if (made.exitCode != 0) throw StateError('openssl: ${made.stderr}');
}

DoxTlsOptions options(int n) => DoxTlsOptions(
  certificatePath: '${dir.path}/cert$n.pem',
  keyPath: '${dir.path}/key$n.pem',
);

Future<void> _echo(HttpRequest req) async {
  BytesBuilder body = BytesBuilder();
  await for (List<int> part in req) {
    body.add(part);
  }
  req.response.headers.set('x-v', req.protocolVersion);
  req.response.add(body.takeBytes());
  await req.response.close();
}

Uri url() => Uri.parse('https://127.0.0.1:${server.port}/');

HttpClient client() =>
    HttpClient()
      ..badCertificateCallback = (X509Certificate c, String h, int p) => true;

Future<SecureSocket> tlsSocket(List<String> alpn) => SecureSocket.connect(
  '127.0.0.1',
  server.port,
  supportedProtocols: alpn,
  onBadCertificate: (X509Certificate c) => true,
);

Future<Uint8List> h2Get(
  ClientTransportConnection c,
  String path, {
  List<int>? body,
}) async {
  ClientTransportStream s = c.makeRequest(<Header>[
    Header.ascii(':method', body == null ? 'GET' : 'POST'),
    Header.ascii(':scheme', 'https'),
    Header.ascii(':path', path),
    Header.ascii(':authority', 'localhost'),
  ], endStream: body == null);
  if (body != null) s.sendData(body, endStream: true);
  BytesBuilder out = BytesBuilder();
  await for (StreamMessage m in s.incomingMessages) {
    if (m is DataStreamMessage) out.add(m.bytes);
  }
  return out.takeBytes();
}

Uint8List pattern(int n) {
  Uint8List b = Uint8List(n);
  for (int i = 0; i < n; i++) {
    b[i] = i * 7;
  }
  return b;
}

void main() {
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('tls');
    makeCert(1);
    makeCert(2);
  });
  tearDownAll(() => dir.delete(recursive: true));

  setUp(() async {
    handler = _echo;
    server = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      tls: options(1),
    );
    server.http2 = true;
    server.listen((HttpRequest req) => handler(req));
  });
  tearDown(() => server.close(force: true));

  test('HTTPS over HTTP/1.1: keep-alive and a big body both ways', () async {
    HttpClient http = client();
    Uint8List big = pattern(3 * 1024 * 1024);
    for (int i = 0; i < 3; i++) {
      HttpClientRequest r = await http.postUrl(url());
      r.add(i == 1 ? big : utf8.encode('n$i'));
      HttpClientResponse res = await r.close();
      Uint8List got = Uint8List.fromList(
        (await res.toList()).expand((List<int> p) => p).toList(),
      );
      expect(res.statusCode, 200);
      expect(res.headers.value('x-v'), '1.1');
      expect(got, i == 1 ? big : utf8.encode('n$i'));
    }
    http.close();
  });

  test('ALPN h2: HTTP/2 over TLS, many streams and a big body', () async {
    SecureSocket s = await tlsSocket(<String>['h2', 'http/1.1']);
    expect(s.selectedProtocol, 'h2');
    ClientTransportConnection c = ClientTransportConnection.viaSocket(s);
    List<Uint8List> all = await Future.wait(<Future<Uint8List>>[
      for (int i = 0; i < 50; i++) h2Get(c, '/', body: utf8.encode('s$i')),
    ]);
    for (int i = 0; i < 50; i++) {
      expect(utf8.decode(all[i]), 's$i');
    }
    Uint8List big = pattern(2 * 1024 * 1024);
    expect(await h2Get(c, '/', body: big), big);
    await c.finish();
  });

  test('http2 off: ALPN gives only http/1.1', () async {
    server.http2 = false;
    SecureSocket s = await tlsSocket(<String>['h2', 'http/1.1']);
    expect(s.selectedProtocol, 'http/1.1');
    s.destroy();
  });

  test('a file over HTTPS, HTTP/1.1 and h2', () async {
    File f = File('${dir.path}/a.bin');
    Uint8List data = pattern(700000);
    await f.writeAsBytes(data);
    handler = (HttpRequest req) async {
      await (req.response as DoxHttpResponse).addOpened(
        DoxFile.open(<String>[f.path])!,
      );
    };
    HttpClient http = client();
    HttpClientResponse res = await (await http.getUrl(url())).close();
    expect(
      Uint8List.fromList(
        (await res.toList()).expand((List<int> p) => p).toList(),
      ),
      data,
    );
    http.close();
    SecureSocket s = await tlsSocket(<String>['h2']);
    ClientTransportConnection c = ClientTransportConnection.viaSocket(s);
    expect(await h2Get(c, '/'), data);
    await c.finish();
  });

  test('a client that is not TLS is dropped, the server goes on', () async {
    RawSocket plain = await RawSocket.connect('127.0.0.1', server.port);
    plain.write(utf8.encode('GET / HTTP/1.1\r\nHost: x\r\n\r\n'));
    // closed, or reset: the server read no request
    await plain
        .handleError((Object e) {})
        .firstWhere(
          (RawSocketEvent e) => e == RawSocketEvent.readClosed,
          orElse: () => RawSocketEvent.readClosed,
        )
        .timeout(const Duration(seconds: 5));
    await plain.close();
    HttpClient http = client();
    HttpClientResponse res = await (await http.getUrl(url())).close();
    expect(res.statusCode, 200);
    await res.drain<void>();
    http.close();
  });

  test('reloadCertificate: new connections get the new certificate', () async {
    Future<String> subject() async {
      SecureSocket s = await tlsSocket(<String>['http/1.1']);
      String name = s.peerCertificate!.subject;
      s.destroy();
      return name;
    }

    expect(await subject(), contains('dox test 1'));
    await File('${dir.path}/cert2.pem').copy('${dir.path}/cert1.pem');
    await File('${dir.path}/key2.pem').copy('${dir.path}/key1.pem');
    await server.reloadCertificate();
    expect(await subject(), contains('dox test 2'));
    // a bad file throws and keeps the certificate
    await File('${dir.path}/key1.pem').writeAsString('bad');
    await expectLater(server.reloadCertificate(), throwsA(isA<TlsException>()));
    expect(await subject(), contains('dox test 2'));
    makeCert(1);
  });

  test('a bad file throws at bind and opens no port', () async {
    expect(
      () => DoxHttpServer.bind(
        0,
        tls: DoxTlsOptions(
          certificatePath: '${dir.path}/none.pem',
          keyPath: '${dir.path}/key2.pem',
        ),
      ),
      throwsA(isA<TlsException>()),
    );
    expect(
      () => DoxHttpServer.bind(
        0,
        tls: DoxTlsOptions(
          certificatePath: '${dir.path}/cert2.pem',
          keyPath: '${dir.path}/key1.pem',
        ),
      ),
      throwsA(isA<TlsException>()),
    );
  });

  test('a TLS hello on a plain port: 400 at once, no wait', () async {
    DoxHttpServer plain = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
    );
    plain.listen((HttpRequest req) => req.response.close());
    await expectLater(
      SecureSocket.connect(
        '127.0.0.1',
        plain.port,
        onBadCertificate: (X509Certificate c) => true,
      ).timeout(const Duration(seconds: 3)),
      throwsA(isNot(isA<TimeoutException>())),
    );
    await plain.close(force: true);
  });
}
