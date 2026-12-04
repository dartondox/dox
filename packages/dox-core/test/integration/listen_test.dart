import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:test/test.dart';

import '../utils/free_port.dart';
import '../utils/backend.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';

void main() {
  setUpAll(() => Env().load());

  tearDown(() {
    Env().env.remove('APP_PORT');
    Env().env.remove('PORT');
    Env().env.remove('APP_HOST');
  });

  group('port |', () {
    test('APP_PORT, else PORT, else the default', () {
      expect(DoxServer.portFor(3000), 3000);
      Env().env['PORT'] = '8080';
      expect(DoxServer.portFor(3000), 8080);
      Env().env['APP_PORT'] = '4000';
      // the app reads APP_PORT into serverPort, so serverPort wins
      expect(DoxServer.portFor(4000), 4000);
    });

    test('a bad PORT keeps the default', () {
      Env().env['PORT'] = 'abc';
      expect(DoxServer.portFor(3000), 3000);
    });
  });

  group('host |', () {
    test('config, else APP_HOST, else all interfaces', () {
      expect(DoxServer.hostFor(null), isNull);
      Env().env['APP_HOST'] = '127.0.0.1';
      expect(DoxServer.hostFor(null), '127.0.0.1');
      expect(DoxServer.hostFor('0.0.0.0'), '0.0.0.0');
    });

    test('the start log shows the real host and port', () {
      expect(
        Dox.serverUrl(_FakeServer(InternetAddress.loopbackIPv4, 3000)),
        'http://127.0.0.1:3000',
      );
      expect(
        Dox.serverUrl(_FakeServer(InternetAddress.anyIPv6, 8080)),
        'http://[::]:8080',
      );
    });

    test('APP_HOST=127.0.0.1 listens on IPv4 loopback only', () async {
      Env().env['APP_HOST'] = '127.0.0.1';
      int port = await freePort();
      Env().env['PORT'] = '$port';
      Route.get('/listen', (DoxRequest req) => 'ok');
      AppConfig config = AppConfig(appKey: testAppKey, totalIsolate: 1);
      await startHttpServer(config);
      try {
        HttpServer server = Dox().server.httpServer;
        expect(server, isBackendServer(config));
        expect(server.port, port);
        expect(server.address, InternetAddress.loopbackIPv4);
        HttpClient client = HttpClient();
        HttpClientResponse res = await (await client.get(
          '127.0.0.1',
          port,
          '/listen',
        )).close();
        expect(res.statusCode, 200);
        await res.drain<void>();
        client.close();
        await expectLater(
          Socket.connect(InternetAddress.loopbackIPv6, port),
          throwsA(isA<SocketException>()),
        );
      } finally {
        await Dox().server.close();
      }
    });
  });
}

class _FakeServer implements HttpServer {
  _FakeServer(this.address, this.port);

  @override
  final InternetAddress address;

  @override
  final int port;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
