@TestOn('linux || mac-os || windows')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:dox_annotation/server.dart';
import 'package:dox_http_server/dox_http_server.dart';
import 'package:http2/http2.dart' hide ServerSettings;
import 'package:test/test.dart';

/// settings like the ones Dox makes from `AppConfig`
ServerSettings settings({
  bool http2 = false,
  int maxConcurrentStreams = 100,
  int tlsHandshakesPerTick = 8,
}) => ServerSettings(
  maxBodySize: 1234,
  maxMultipartSize: 5678,
  bodyTimeout: const Duration(seconds: 7),
  idleTimeout: const Duration(seconds: 9),
  maxConnections: 42,
  compress: true,
  compressLevel: 3,
  maxConcurrentStreams: maxConcurrentStreams,
  tlsHandshakesPerTick: tlsHandshakesPerTick,
  fileThreads: 4,
  http2: http2,
);

/// true when nothing listens on [port]
Future<bool> refused(int port) async {
  try {
    Socket socket = await Socket.connect('127.0.0.1', port);
    socket.destroy();
    return false;
  } on SocketException {
    return true;
  }
}

/// a port that is free now
Future<int> freePort() async {
  while (true) {
    ServerSocket socket = await ServerSocket.bind('127.0.0.1', 0);
    int port = socket.port;
    await socket.close();
    // the OS can give one port two times
    if (_given.add(port)) return port;
  }
}

final Set<int> _given = <int>{};

void main() {
  const ServerAdapter adapter = DoxHttpServer.binder;

  test('bind gives the server the settings', () async {
    HttpServer server = await adapter.bind(
      0,
      '127.0.0.1',
      settings(http2: true, maxConcurrentStreams: 50, tlsHandshakesPerTick: 2),
    );
    addTearDown(() => server.close(force: true));
    expect(server, isA<DoxHttpServer>());
    DoxHttpServer dox = server as DoxHttpServer;
    expect(dox.maxBodySize, 1234);
    expect(dox.maxMultipartSize, 5678);
    expect(dox.maxConnections, 42);
    expect(dox.idleTimeout, const Duration(seconds: 9));
    expect(dox.autoCompress, isTrue);
    expect(dox.compressLevel, 3);
    expect(dox.http2, isTrue);
    expect(dox.maxConcurrentStreams, 50);
    expect(dox.tlsHandshakesPerTick, 2);
    expect(dox.defaultResponseHeaders.value('X-XSS-Protection'), '0');
    expect(adapter.isTls(dox), isFalse);
    expect(adapter.tlsFiles(dox), isNull);
  });

  test('a bad tlsHandshakesPerTick throws before a port is open', () async {
    int port = await freePort();
    await expectLater(
      adapter.bind(port, '127.0.0.1', settings(tlsHandshakesPerTick: 0)),
      throwsArgumentError,
    );
    expect(await refused(port), isTrue);
  });

  test('a bad maxConcurrentStreams with http2 throws before a port is '
      'open', () async {
    int port = await freePort();
    await expectLater(
      adapter.bind(
        port,
        '127.0.0.1',
        settings(http2: true, maxConcurrentStreams: 0),
      ),
      throwsArgumentError,
    );
    expect(await refused(port), isTrue);
  });

  test('readBody gives the held body, and null over the limit', () async {
    HttpServer server = await adapter.bind(0, '127.0.0.1', settings());
    addTearDown(() => server.close(force: true));
    List<Object?> seen = <Object?>[];
    server.listen((HttpRequest req) async {
      Uint8List? held = adapter.heldBody(req);
      seen
        ..add(held?.length)
        ..add(await adapter.readBody(req, 100))
        ..add(adapter.readBody(req, 2));
      adapter.end(req.response..write('ok'));
    });
    HttpClient client = HttpClient();
    addTearDown(() => client.close(force: true));
    HttpClientRequest req = await client.post('127.0.0.1', server.port, '/');
    req.add(<int>[1, 2, 3]);
    HttpClientResponse res = await req.close();
    expect(await res.transform(const SystemEncoding().decoder).join(), 'ok');
    expect(seen, <Object?>[
      3,
      <int>[1, 2, 3],
      null,
    ]);
  });

  test('the request paths: path, query, scheme, headers, owns', () async {
    HttpServer server = await adapter.bind(0, '127.0.0.1', settings());
    addTearDown(() => server.close(force: true));
    List<Object?> seen = <Object?>[];
    server.listen((HttpRequest req) {
      seen
        ..add(adapter.path(req))
        ..add(adapter.plainQuery(req))
        ..add(adapter.scheme(req))
        ..add(adapter.fixedHeaders(req.headers))
        ..add(adapter.owns(req.response))
        ..add(adapter.headSent(req.response))
        ..add(adapter.isWebSocketUpgrade(req));
      adapter.end(req.response..write('ok'));
    });
    HttpClient client = HttpClient();
    addTearDown(() => client.close(force: true));
    HttpClientResponse res = await (await client.get(
      '127.0.0.1',
      server.port,
      '/a/b?x=1',
    )).close();
    await res.drain<void>();
    expect(seen, <Object?>['/a/b', 'x=1', 'http', true, true, false, false]);
  });

  test('openFile sends a file with sendfile', () async {
    Directory dir = Directory.systemTemp.createTempSync('dox_adapter');
    addTearDown(() => dir.deleteSync(recursive: true));
    File file = File('${dir.path}/a.txt')..writeAsStringSync('hello file');
    HttpServer server = await adapter.bind(0, '127.0.0.1', settings());
    addTearDown(() => server.close(force: true));
    server.listen((HttpRequest req) async {
      ServerFile? opened = await adapter.openFile(req, <String>[
        file.path,
      ], dir.path);
      await opened!.send(req.response, 6, 4);
    });
    HttpClient client = HttpClient();
    addTearDown(() => client.close(force: true));
    HttpClientResponse res = await (await client.get(
      '127.0.0.1',
      server.port,
      '/',
    )).close();
    expect(await res.transform(const SystemEncoding().decoder).join(), 'file');
  });

  test('upgradeWebSocket echoes a message', () async {
    HttpServer server = await adapter.bind(0, '127.0.0.1', settings());
    addTearDown(() => server.close(force: true));
    server.listen((HttpRequest req) async {
      expect(adapter.isWebSocketUpgrade(req), isTrue);
      WebSocket ws = await adapter.upgradeWebSocket(req, null, 1024);
      await for (Object? message in ws) {
        ws.add(message);
      }
    });
    WebSocket ws = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    ws.add('hi');
    expect(await ws.first, 'hi');
    await ws.close();
  });

  test('grpcStream: a gRPC answer with its trailers over HTTP/2', () async {
    HttpServer server = await adapter.bind(
      0,
      '127.0.0.1',
      settings(http2: true),
    );
    addTearDown(() => server.close(force: true));
    List<Object?> seen = <Object?>[];
    server.listen((HttpRequest req) async {
      GrpcStream stream = adapter.grpcStream(req)!;
      seen
        ..add(stream.isHttp2)
        ..add(stream.requestHeaders.value('te'))
        ..add((await stream.body.expand((Uint8List b) => b).toList()).length);
      stream
        ..setTrailer('grpc-message', 'fine')
        ..start(200, gzip: true)
        ..add(<int>[0, 0, 0, 0, 1, 7])
        ..setOkTrailer()
        ..end();
    });
    Socket socket = await Socket.connect('127.0.0.1', server.port);
    ClientTransportConnection c = ClientTransportConnection.viaSocket(socket);
    addTearDown(c.terminate);
    ClientTransportStream call = c.makeRequest(<Header>[
      Header.ascii(':method', 'POST'),
      Header.ascii(':scheme', 'http'),
      Header.ascii(':path', '/a.B/C'),
      Header.ascii(':authority', 'x'),
      Header.ascii('content-type', 'application/grpc'),
      Header.ascii('te', 'trailers'),
    ]);
    call.sendData(<int>[0, 0, 0, 0, 0], endStream: true);
    List<Map<String, String>> heads = <Map<String, String>>[];
    List<int> data = <int>[];
    await for (StreamMessage m in call.incomingMessages) {
      if (m is HeadersStreamMessage) {
        heads.add(<String, String>{
          for (Header h in m.headers)
            String.fromCharCodes(h.name): String.fromCharCodes(h.value),
        });
      } else if (m is DataStreamMessage) {
        data.addAll(m.bytes);
      }
    }
    expect(seen, <Object?>[true, 'trailers', 5]);
    expect(heads.first[':status'], '200');
    expect(heads.first['content-type'], 'application/grpc');
    expect(heads.first['grpc-encoding'], 'gzip');
    expect(data, <int>[0, 0, 0, 0, 1, 7]);
    expect(heads.last['grpc-status'], '0');
    expect(heads.last['grpc-message'], 'fine');
  });

  /// a gRPC call on h2c with [headers] first, for the stream tests below
  Future<(HttpServer, ClientTransportConnection)> h2cServer(
    void Function(HttpRequest req) handler,
  ) async {
    HttpServer server = await adapter.bind(
      0,
      '127.0.0.1',
      settings(http2: true),
    );
    addTearDown(() => server.close(force: true));
    server.listen(handler);
    Socket socket = await Socket.connect('127.0.0.1', server.port);
    ClientTransportConnection c = ClientTransportConnection.viaSocket(socket);
    addTearDown(c.terminate);
    return (server, c);
  }

  List<Header> grpcHead() => <Header>[
    Header.ascii(':method', 'POST'),
    Header.ascii(':scheme', 'http'),
    Header.ascii(':path', '/a.B/C'),
    Header.ascii(':authority', 'x'),
    Header.ascii('content-type', 'application/grpc'),
    Header.ascii('te', 'trailers'),
  ];

  test('grpcStream: a body that is not whole yet streams', () async {
    List<Object?> seen = <Object?>[];
    (HttpServer, ClientTransportConnection) s = await h2cServer((
      HttpRequest req,
    ) async {
      GrpcStream stream = adapter.grpcStream(req)!;
      seen.add(stream.wholeBody);
      List<int> body = await stream.body.expand((Uint8List b) => b).toList();
      seen.add(body.length);
      stream
        ..start(200)
        ..setOkTrailer()
        ..end();
    });
    ClientTransportStream call = s.$2.makeRequest(grpcHead());
    // HEADERS and a first DATA with no END_STREAM, in one write
    call.sendData(<int>[0, 0, 0, 0, 4, 1, 2]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    call.sendData(<int>[3, 4], endStream: true);
    await call.incomingMessages.drain<void>();
    expect(seen, <Object?>[null, 9]);
  });

  test('grpcStream: HEADERS alone, the client waits for the head', () async {
    (HttpServer, ClientTransportConnection) s = await h2cServer((
      HttpRequest req,
    ) async {
      GrpcStream stream = adapter.grpcStream(req)!;
      stream.start(200);
      await stream.flush();
      List<int> body = await stream.body.expand((Uint8List b) => b).toList();
      stream
        ..add(body)
        ..setOkTrailer()
        ..end();
    });
    ClientTransportStream call = s.$2.makeRequest(grpcHead());
    List<int> data = <int>[];
    Map<String, String> last = <String, String>{};
    bool sent = false;
    await for (StreamMessage m in call.incomingMessages) {
      if (m is HeadersStreamMessage) {
        last = <String, String>{
          for (Header h in m.headers)
            String.fromCharCodes(h.name): String.fromCharCodes(h.value),
        };
        if (!sent) {
          sent = true;
          call.sendData(<int>[0, 0, 0, 0, 1, 9], endStream: true);
        }
      } else if (m is DataStreamMessage) {
        data.addAll(m.bytes);
      }
    }
    expect(data, <int>[0, 0, 0, 0, 1, 9]);
    expect(last['grpc-status'], '0');
  });

  test('grpcStream: a reset after the dispatch calls onGone once', () async {
    int gone = 0;
    (HttpServer, ClientTransportConnection) s = await h2cServer((
      HttpRequest req,
    ) {
      GrpcStream stream = adapter.grpcStream(req)!;
      stream.onGone(() => gone++);
    });
    ClientTransportStream call = s.$2.makeRequest(grpcHead());
    call.sendData(<int>[0, 0, 0, 0, 4, 1]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    call.terminate();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(gone, 1);
  });

  test('grpcStream on HTTP/1.1 is no HTTP/2, trailers are there', () async {
    HttpServer server = await adapter.bind(0, '127.0.0.1', settings());
    addTearDown(() => server.close(force: true));
    List<Object?> seen = <Object?>[];
    server.listen((HttpRequest req) {
      seen
        ..add(adapter.grpcStream(req)?.isHttp2)
        ..add(adapter.trailers(req.response) != null);
      adapter.grpcStream(req)!.reject(505, 'no h2');
    });
    HttpClient client = HttpClient();
    addTearDown(() => client.close(force: true));
    HttpClientResponse res = await (await client.get(
      '127.0.0.1',
      server.port,
      '/',
    )).close();
    expect(res.statusCode, 505);
    expect(await res.transform(const SystemEncoding().decoder).join(), 'no h2');
    expect(seen, <Object?>[false, true]);
  });

  test('clientLeft: a close, a half close, or the end of the answer', () async {
    HttpServer server = await adapter.bind(0, '127.0.0.1', settings());
    addTearDown(() => server.close(force: true));
    List<String> left = <String>[];
    Map<String, HttpRequest> open = <String, HttpRequest>{};
    server.listen((HttpRequest req) {
      open[req.uri.path] = req;
      adapter.clientLeft(req).then((_) => left.add(req.uri.path));
    });
    Future<Socket> call(String path) async {
      Socket socket = await Socket.connect('127.0.0.1', server.port);
      socket.write('GET $path HTTP/1.1\r\nHost: a\r\n\r\n');
      await socket.flush();
      while (!open.containsKey(path)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return socket;
    }

    Socket closed = await call('/closed');
    Socket half = await call('/half');
    Socket answered = await call('/answered');
    addTearDown(answered.destroy);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(left, isEmpty);
    closed.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(left, <String>['/closed']);
    // the answer still reaches a client that closed one side only
    Future<String> text = const SystemEncoding().decoder.bind(half).join();
    await half.close();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(left, <String>['/closed', '/half']);
    open['/half']!.response.write('late');
    await open['/half']!.response.close();
    expect(await text, endsWith('late'));
    await open['/answered']!.response.close();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(left, <String>['/closed', '/half', '/answered']);
    // asked after the client left
    await adapter
        .clientLeft(open['/half']!)
        .timeout(const Duration(seconds: 1));
  });

  test('the server names its adapter', () async {
    HttpServer server = await DoxHttpServer.bind(0, address: '127.0.0.1');
    addTearDown(() => server.close(force: true));
    expect((server as AdaptedServer).serverAdapter, same(DoxHttpServer.binder));
  });
}
