import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

import '../utils/free_port.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/api_router.dart';
import 'requirements/handler.dart';

/// true when nothing listens on [port] any more
Future<bool> refused(int port) async {
  try {
    Socket s = await Socket.connect('127.0.0.1', port);
    s.destroy();
    return false;
  } on SocketException {
    return true;
  }
}

/// The server of this isolate only: no other isolate listens on the ports.
void main() {
  setUp(() {
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        responseHandler: ResponseHandler(),
        routers: <Router>[ApiRouter()],
      ),
    );
  });

  test('close after a second listen closes the ports of both', () async {
    List<int> ports = <int>[for (int i = 0; i < 4; i++) await freePort()];
    await Dox().server.listen(
      ports[0],
      address: '127.0.0.1',
      additionalPorts: <int>[ports[1]],
    );
    await Dox().server.listen(
      ports[2],
      address: '127.0.0.1',
      additionalPorts: <int>[ports[3]],
    );
    await Dox().server.close(force: true);
    for (int p in ports) {
      expect(await refused(p), isTrue, reason: 'port $p is still open');
    }
  });

  test('a bad gzip level throws before a port is open', () async {
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        compressLevel: 13,
        responseHandler: ResponseHandler(),
        routers: <Router>[ApiRouter()],
      ),
    );
    int port = await freePort();
    int extra = await freePort();
    await expectLater(
      Dox().server.listen(
        port,
        address: '127.0.0.1',
        additionalPorts: <int>[extra],
      ),
      throwsRangeError,
    );
    expect(await refused(port), isTrue);
    expect(await refused(extra), isTrue);
  });

  test('a bad tlsHandshakesPerTick throws before a port is open', () async {
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        tlsHandshakesPerTick: 0,
        serverBackend: ServerBackend.dart,
        responseHandler: ResponseHandler(),
        routers: <Router>[ApiRouter()],
      ),
    );
    // DOX_SERVER=native wins over the config, and native ignores it
    if (DoxServer.backendFor(Dox().config) != ServerBackend.dart) return;
    int port = await freePort();
    await expectLater(
      Dox().server.listen(port, address: '127.0.0.1'),
      throwsArgumentError,
    );
    expect(await refused(port), isTrue);
  });

  test('tlsHandshakesPerTick reaches the Dart server', () async {
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        tlsHandshakesPerTick: 3,
        serverBackend: ServerBackend.dart,
        responseHandler: ResponseHandler(),
        routers: <Router>[ApiRouter()],
      ),
    );
    await Dox().server.listen(await freePort(), address: '127.0.0.1');
    HttpServer server = Dox().server.httpServer;
    if (server is DoxHttpServer) expect(server.tlsHandshakesPerTick, 3);
    await Dox().server.close(force: true);
  });

  for (String how in <String>['close', 'shutdown']) {
    test(
      '$how stops the additional ports while the main port drains',
      () async {
        int port = await freePort();
        int extra = await freePort();
        await Dox().server.listen(
          port,
          address: '127.0.0.1',
          additionalPorts: <int>[extra],
        );
        expect(await refused(extra), isFalse);

        // a request that is not sent to its end keeps the main port busy
        Socket open = await Socket.connect('127.0.0.1', port);
        open.write('GET /api/ping HTTP/1.1\r\nHost: x\r\n');
        await open.flush();
        await Future<void>.delayed(const Duration(milliseconds: 100));

        Future<void> closing = how == 'close'
            ? Dox().server.close()
            : Dox().server.shutdown(const Duration(seconds: 10));
        bool stopped = false;
        for (int i = 0; i < 40 && !stopped; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          stopped = await refused(extra);
        }
        expect(
          stopped,
          isTrue,
          reason: 'the additional port still takes connections',
        );

        open.destroy();
        await closing.timeout(const Duration(seconds: 15));
        expect(await refused(port), isTrue);
      },
    );
  }
}
