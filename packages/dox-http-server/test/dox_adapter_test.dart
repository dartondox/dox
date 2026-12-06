@TestOn('linux || mac-os || windows')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:dox_annotation/server.dart';
import 'package:dox_http_server/dox_http_server.dart';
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
  ServerSocket socket = await ServerSocket.bind('127.0.0.1', 0);
  int port = socket.port;
  await socket.close();
  return port;
}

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
}
