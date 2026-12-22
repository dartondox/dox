// needs libdox_tls of dox_io (tool/build_tls.sh, or tool/build_tls.ps1 on
// Windows, in packages/dox-io)
@TestOn('linux || mac-os || windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:http2/http2.dart';
import 'package:test/test.dart';

import 'shared_port_worker.dart';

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

/// The ClientHello record that a dart:io client sends (one record).
Future<Uint8List> clientHello() async {
  ServerSocket listener = await ServerSocket.bind(
    InternetAddress.loopbackIPv4,
    0,
  );
  Future<SecureSocket> client = SecureSocket.connect(
    '127.0.0.1',
    listener.port,
    onBadCertificate: (X509Certificate c) => true,
  );
  unawaited(client.then(_drop, onError: _ignore));
  Socket peer = await listener.first;
  BytesBuilder got = BytesBuilder();
  await for (Uint8List part in peer) {
    got.add(part);
    Uint8List b = got.toBytes();
    if (b.length >= 5 && b.length >= 5 + (b[3] << 8 | b[4])) break;
  }
  peer.destroy();
  await listener.close();
  Uint8List b = got.toBytes();
  return Uint8List.sublistView(b, 0, 5 + (b[3] << 8 | b[4]));
}

/// [hello] with an empty key_share list: the server must answer with a
/// HelloRetryRequest
Uint8List noKeyShares(Uint8List hello) {
  ByteData d = ByteData.sublistView(hello);
  int at = 5 + 4 + 2 + 32;
  at += 1 + hello[at]; // session id
  at += 2 + d.getUint16(at); // cipher suites
  at += 1 + hello[at]; // compression
  int extStart = at + 2;
  int extEnd = extStart + d.getUint16(at);
  for (int e = extStart; e < extEnd; e += 4 + d.getUint16(e + 2)) {
    if (d.getUint16(e) != 0x0033) continue;
    int old = d.getUint16(e + 2);
    int cut = old - 2;
    BytesBuilder out = BytesBuilder()
      ..add(Uint8List.sublistView(hello, 0, e + 2))
      ..add(<int>[0, 2, 0, 0])
      ..add(Uint8List.sublistView(hello, e + 4 + old));
    Uint8List b = out.toBytes();
    ByteData o = ByteData.sublistView(b);
    o.setUint16(3, o.getUint16(3) - cut); // record
    int body = (b[6] << 16 | b[7] << 8 | b[8]) - cut; // handshake
    b[6] = body >> 16;
    b[7] = body >> 8;
    b[8] = body;
    o.setUint16(at, o.getUint16(at) - cut); // extensions
    return b;
  }
  throw StateError('no key_share in the hello');
}

/// the random of a ServerHello that is a HelloRetryRequest (RFC 8446 4.1.3)
const List<int> _retryRandom = <int>[
  0xcf, 0x21, 0xad, 0x74, 0xe5, 0x9a, 0x61, 0x11, //
  0xbe, 0x1d, 0x8c, 0x02, 0x1e, 0x65, 0xb8, 0x91,
  0xc2, 0xa2, 0x11, 0x16, 0x7a, 0xbb, 0x8c, 0x5e,
  0x07, 0x9e, 0x09, 0xe2, 0xc8, 0xa8, 0x33, 0x9c,
];

/// true when [flight] starts with a HelloRetryRequest
bool isRetry(Uint8List flight) {
  if (flight.length < 43 || flight[5] != 2) return false;
  for (int i = 0; i < 32; i++) {
    if (flight[11 + i] != _retryRandom[i]) return false;
  }
  return true;
}

/// A raw TCP client: the bytes that came since the last [next].
class RawClient {
  RawClient(this.socket) {
    socket.listen(_onEvent);
  }

  final RawSocket socket;
  final BytesBuilder _got = BytesBuilder();
  Completer<Uint8List>? _wait;
  Timer? _settle;

  void _onEvent(RawSocketEvent e) {
    if (e == RawSocketEvent.read) {
      Uint8List? part = socket.read();
      if (part != null) _got.add(part);
      // the rest of a flight comes right after its first record
      if (_wait != null && _got.length > 0) {
        _settle ??= Timer(const Duration(milliseconds: 50), _give);
      }
    } else if (e == RawSocketEvent.readClosed) {
      _give();
    }
  }

  void _give() {
    _settle = null;
    Completer<Uint8List>? wait = _wait;
    if (wait == null) return;
    _wait = null;
    wait.complete(_got.takeBytes());
  }

  /// the next answer of the server
  Future<Uint8List> next() {
    Completer<Uint8List> wait = _wait = Completer<Uint8List>();
    if (_got.length > 0) {
      _settle ??= Timer(const Duration(milliseconds: 50), _give);
    }
    return wait.future;
  }
}

/// [n] raw clients on the server, accepted and idle
Future<List<RawClient>> rawClients(int n) async {
  List<RawClient> all = <RawClient>[
    for (int i = 0; i < n; i++)
      RawClient(await RawSocket.connect('127.0.0.1', server.port)),
  ];
  while (server.connectionsInfo().total < n) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return all;
}

/// writes [bytes] to every client in one synchronous loop (on loopback
/// they are all in the server's sockets before its next turn), then
/// waits for an answer on each
Future<List<Uint8List>> wave(List<RawClient> all, Uint8List bytes) {
  List<Future<Uint8List>> answers = <Future<Uint8List>>[
    for (RawClient c in all) c.next(),
  ];
  for (RawClient c in all) {
    expect(c.socket.write(bytes), bytes.length);
  }
  return Future.wait(answers).timeout(const Duration(seconds: 10));
}

Future<int> _status(HttpClient http) async {
  HttpClientResponse res = await (await http.getUrl(url())).close();
  await res.drain<void>();
  return res.statusCode;
}

Future<int> _statusOf(HttpClient http, Uri uri) async {
  HttpClientResponse res = await (await http.getUrl(uri)).close();
  await res.drain<void>();
  return res.statusCode;
}

void _drop(SecureSocket s) => s.destroy();

void _ignore(Object _) {}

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

  test('WebSocket over TLS: pipelined text and binary echo', () async {
    handler = (HttpRequest req) async {
      WebSocket ws = await DoxWebSocket.upgrade(req as DoxHttpRequest);
      ws.listen(ws.add);
    };
    WebSocket ws = await WebSocket.connect(
      'wss://127.0.0.1:${server.port}/ws',
      customClient: client(),
    );
    StreamIterator<dynamic> next = StreamIterator<dynamic>(ws);
    // all sent before one echo is read: many frames in one TLS read, the
    // handler answers inside that read
    List<Object> sent = <Object>[];
    for (int n = 0; n <= 3000; n += 97) {
      sent.add('t${'é✓x' * (n ~/ 3)}');
      sent.add(Uint8List.fromList(List<int>.generate(n, (int i) => i & 0xff)));
    }
    sent.forEach(ws.add);
    for (Object want in sent) {
      expect(await next.moveNext(), isTrue);
      expect(next.current, want);
    }
    await ws.close();
  });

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

  test(
    'detachSocket over TLS: plain bytes for the app, TLS on the wire',
    () async {
      handler = (HttpRequest req) async {
        Socket raw = await req.response.detachSocket(writeHeaders: false);
        raw.listen((Uint8List b) {
          raw.add(b);
          if (b.contains(46)) raw.close();
        });
      };
      SecureSocket s = await tlsSocket(<String>['http/1.1']);
      s.write('GET / HTTP/1.1\r\nHost: a\r\n\r\nhi.');
      String out = await s.cast<List<int>>().transform(latin1.decoder).join();
      expect(out, 'hi.');
      s.destroy();
    },
  );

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

  test('tlsHandshakesPerTick: a wave of handshakes waits its turn, all '
      'connect', () async {
    expect(() => server.tlsHandshakesPerTick = 0, throwsArgumentError);
    server.tlsHandshakesPerTick = 1;
    List<HttpClient> clients = <HttpClient>[];
    List<Future<int>> codes = <Future<int>>[];
    for (int i = 0; i < 20; i++) {
      HttpClient http = client();
      clients.add(http);
      codes.add(_status(http));
    }
    expect(await Future.wait(codes), List<int>.filled(20, 200));
    for (HttpClient http in clients) {
      http.close();
    }
  });

  test('tlsHandshakesPerTick: a wave of hellos is rationed, all get their '
      'flight in turn', () async {
    Uint8List hello = await clientHello();
    server.tlsHandshakesPerTick = 1;
    // one costly step a turn, the 9 others wait. A busy machine can spread
    // the wave over turns (fewer wait): then a new wave, at most 3
    late List<RawClient> all;
    late List<Uint8List> flights;
    int parked = 0;
    for (int i = 0; i < 3 && parked != 9; i++) {
      all = await rawClients(10);
      int before = server.parkedHandshakes;
      flights = await wave(all, hello);
      parked = server.parkedHandshakes - before;
      if (parked != 9) {
        for (RawClient c in all) {
          await c.socket.close();
        }
      }
    }
    expect(parked, 9);
    for (Uint8List f in flights) {
      expect(f.length, greaterThan(500)); // the certificate came
      expect(isRetry(f), isFalse);
    }
    // the next step of a usual TLS 1.3 handshake is cheap: never parked
    int before = server.parkedHandshakes;
    await wave(all, Uint8List.fromList(List<int>.filled(16, 0x17)));
    expect(server.parkedHandshakes - before, 0);
    for (RawClient c in all) {
      await c.socket.close();
    }
  });

  test('tlsHandshakesPerTick: after a HelloRetryRequest the second hello is '
      'rationed too', () async {
    Uint8List hello = noKeyShares(await clientHello());
    server.tlsHandshakesPerTick = 1;
    // 9 of 10 wait when a wave comes in one turn. A busy machine can
    // spread a wave over turns (fewer wait): then all again, at most 3
    int first = 0;
    int second = 0;
    for (int i = 0; i < 3 && (first != 9 || second != 9); i++) {
      List<RawClient> all = await rawClients(10);
      int before = server.parkedHandshakes;
      List<Uint8List> retries = await wave(all, hello);
      first = server.parkedHandshakes - before;
      for (Uint8List f in retries) {
        expect(isRetry(f), isTrue);
      }
      // the step after the retry signs: it waits its turn like a first one
      before = server.parkedHandshakes;
      await wave(all, Uint8List.fromList(List<int>.filled(16, 0x16)));
      second = server.parkedHandshakes - before;
      for (RawClient c in all) {
        await c.socket.close();
      }
    }
    expect(first, 9);
    expect(second, 9);
  });

  test('tlsHandshakesPerTick: ALPN h2 clients in a wave all connect', () async {
    server.tlsHandshakesPerTick = 1;
    Future<String> one(int i) async {
      SecureSocket s = await tlsSocket(<String>['h2']);
      ClientTransportConnection c = ClientTransportConnection.viaSocket(s);
      String got = utf8.decode(await h2Get(c, '/', body: utf8.encode('h$i')));
      await c.finish();
      return got;
    }

    List<String> all = await Future.wait(<Future<String>>[
      for (int i = 0; i < 20; i++) one(i),
    ]);
    expect(all, <String>[for (int i = 0; i < 20; i++) 'h$i']);
  });

  test('tlsHandshakesPerTick: parked handshakes whose client leaves close '
      'and free their maxConnections slot', () async {
    DoxHttpServer small = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      tls: options(1),
      maxConnections: 3,
    );
    small.tlsHandshakesPerTick = 1;
    small.listen(_echo);
    // real handshakes use the budget, so the half hellos of the clients
    // that leave wait in the queue
    for (int round = 0; round < 4; round++) {
      List<Future<void>> real = <Future<void>>[
        for (int i = 0; i < 3; i++)
          SecureSocket.connect(
            '127.0.0.1',
            small.port,
            onBadCertificate: (X509Certificate c) => true,
          ).then(_drop, onError: _ignore),
      ];
      List<Socket> gone = <Socket>[
        for (int i = 0; i < 3; i++)
          await Socket.connect('127.0.0.1', small.port),
      ];
      for (Socket s in gone) {
        s.add(<int>[0x16, 0x03, 0x01, 0x02, 0x00, 0x01]);
        s.destroy();
      }
      await Future.wait(real);
      while (small.connectionsInfo().total > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
    HttpClient http = client();
    List<Future<int>> codes = <Future<int>>[
      for (int i = 0; i < 3; i++)
        _statusOf(http, Uri.parse('https://127.0.0.1:${small.port}/')),
    ];
    expect(await Future.wait(codes), <int>[200, 200, 200]);
    http.close(force: true);
    await small.close(force: true);
  }, timeout: const Timeout(Duration(seconds: 20)));

  for (bool force in <bool>[false, true]) {
    test('tlsHandshakesPerTick: close (force: $force) with handshakes in '
        'the queue', () async {
      server.tlsHandshakesPerTick = 1;
      List<Future<void>> clients = <Future<void>>[
        for (int i = 0; i < 20; i++)
          tlsSocket(<String>['http/1.1']).then(_drop, onError: _ignore),
      ];
      // the first ClientHellos are in, most handshakes wait
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await server.close(force: force).timeout(const Duration(seconds: 5));
      await Future.wait(clients).timeout(const Duration(seconds: 5));
      expect(server.connectionsInfo().total, 0);
    });
  }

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

  test('check says which file is bad', () {
    Matcher says(String text) => throwsA(
      isA<TlsException>().having(
        (TlsException e) => '$e',
        'text',
        contains(text),
      ),
    );
    String bad = '${dir.path}/bad.pem';
    String cert = '${dir.path}/cert2.pem';
    String key = '${dir.path}/key2.pem';
    File(bad).writeAsStringSync('no PEM');
    void check(String cert, String key) =>
        DoxTlsOptions(certificatePath: cert, keyPath: key).check();
    check(cert, key);
    expect(() => check(bad, key), says('no PEM certificate in $bad'));
    expect(() => check(cert, bad), says('no PEM private key in $bad'));
    // a good certificate, and then one that is cut
    String good = File(cert).readAsStringSync();
    File(bad).writeAsStringSync('$good${good.substring(0, 200)}');
    expect(() => check(bad, key), says('a broken certificate in $bad'));
    expect(
      () => check('${dir.path}/cert1.pem', key),
      says('the key in $key does not fit'),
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

  test('requestedUri has the https scheme', () async {
    handler = (HttpRequest req) async {
      req.response.write('${req.requestedUri}');
      await req.response.close();
    };
    HttpClient http = client();
    HttpClientResponse res = await (await http.getUrl(url())).close();
    expect(await utf8.decodeStream(res), 'https://127.0.0.1:${server.port}/');
    http.close();
  });

  test('a handshake that stalls is cut at the idle timeout', () async {
    DoxHttpServer quick = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      tls: options(2),
      idleTimeout: const Duration(seconds: 1),
    );
    quick.listen((HttpRequest req) => req.response.close());
    for (List<int> start in <List<int>>[
      <int>[],
      // the head of a handshake record, the rest never comes
      <int>[0x16, 0x03, 0x01, 0x02, 0x00, 0x01],
    ]) {
      Socket s = await Socket.connect(InternetAddress.loopbackIPv4, quick.port);
      s.add(start);
      await s.drain<void>().timeout(const Duration(seconds: 5));
      s.destroy();
    }
    expect(quick.connectionsInfo().total, 0);
    await quick.close(force: true);
  });

  test('a handshake that drips one byte at a time is cut at the idle '
      'timeout from the accept', () async {
    DoxHttpServer quick = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      tls: options(2),
      idleTimeout: const Duration(seconds: 1),
    );
    addTearDown(() => quick.close(force: true));
    quick.listen((HttpRequest req) => req.response.close());
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, quick.port);
    unawaited(s.done.then<void>((Object? _) {}, onError: (Object _) {}));
    bool closed = false;
    s.listen(
      (Uint8List _) {},
      onError: (Object _) => closed = true,
      onDone: () => closed = true,
    );
    // a record of 16 KiB announced, then a byte each 0.3 s
    s.add(<int>[0x16, 0x03, 0x01, 0x40, 0x00]);
    Stopwatch t = Stopwatch()..start();
    while (!closed && t.elapsedMilliseconds < 6000) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      try {
        s.add(<int>[0x41]);
        await s.flush().timeout(const Duration(milliseconds: 500));
      } on Object {
        // closed
      }
    }
    expect(closed, isTrue);
    expect(t.elapsedMilliseconds, lessThan(3000));
    s.destroy();
  });

  test('garbage after the handshake drops that client only', () async {
    SecureSocket s = await tlsSocket(<String>['http/1.1']);
    // a TLS record of an unknown type under the encrypted layer is not
    // possible from SecureSocket: a raw socket sends a bad record instead
    s.destroy();
    Socket raw = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    raw.add(<int>[0x17, 0x03, 0x03, 0x00, 0x05, 1, 2, 3, 4, 5]);
    await raw.drain<void>().timeout(const Duration(seconds: 5));
    raw.destroy();
    HttpClient http = client();
    HttpClientResponse res = await (await http.getUrl(url())).close();
    expect(res.statusCode, 200);
    await res.drain<void>();
    http.close();
  });

  test('HTTPS on one port in two isolates', () async {
    int port = await freePort();
    List<Worker> workers = <Worker>[
      for (int i = 0; i < 2; i++)
        await Worker.start(
          port,
          't$i',
          cert: '${dir.path}/cert1.pem',
          key: '${dir.path}/key1.pem',
        ),
    ];
    HttpClient http = client();
    List<String> ids = <String>[];
    for (int i = 0; i < 16; i++) {
      HttpClientRequest req = await http.getUrl(
        Uri.parse('https://127.0.0.1:$port/'),
      );
      req.persistentConnection = false;
      HttpClientResponse res = await req.close();
      ids.add(await utf8.decodeStream(res));
    }
    http.close();
    expect(ids.toSet().difference(<String>{'t0', 't1'}), isEmpty);
    for (Worker w in workers) {
      await w.close();
    }
  });

  test(
    'Windows: HTTP and HTTPS servers do not share a port',
    () async {
      int port = await freePort();
      DoxHttpServer plain = await DoxHttpServer.bind(
        port,
        address: InternetAddress.loopbackIPv4,
      );
      await expectLater(
        DoxHttpServer.bind(
          port,
          address: InternetAddress.loopbackIPv4,
          tls: options(1),
        ),
        throwsA(isA<SocketException>()),
      );
      await plain.close(force: true);
    },
    skip: Platform.isWindows ? false : 'SO_REUSEPORT: each server has a socket',
  );
}
