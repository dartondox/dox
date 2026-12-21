import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '../utils/free_port.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/api_router.dart';
import 'requirements/handler.dart';
import '../utils/backend.dart';

void main() {
  late int port;
  late int extra;

  setUpAll(() async {
    port = await freePort();
    extra = await freePort();
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        serverPort: port,
        additionalPorts: <int>[extra],
        totalIsolate: 2,
        responseHandler: ResponseHandler(),
        routers: <Router>[ApiRouter(), _IdRouter()],
      ),
    );
    await Dox().startServer(server: testServer);
  });

  tearDownAll(() async {
    DoxIsolate().killAll();
    await Dox().server.close();
  });

  test('every isolate serves the same routes on each port', () async {
    for (int p in <int>[port, extra]) {
      /// a new connection each time, so both isolates answer
      for (int i = 0; i < 20; i++) {
        DoxHttpClient fresh = DoxHttpClient();
        DoxHttpClientResponse res = await fresh.get(
          Uri.parse('http://localhost:$p/api/ping'),
        );
        fresh.close();
        expect(res.statusCode, 200, reason: 'port $p, request $i');
        expect(res.body, 'pong');
      }
    }
    Set<String> ids = <String>{};
    for (int i = 0; i < 40; i++) {
      DoxHttpClient fresh = DoxHttpClient();
      ids.add((await fresh.get(Uri.parse('http://localhost:$extra/id'))).body);
      fresh.close();
    }
    // Linux spreads new connections over the isolates (SO_REUSEPORT):
    // more than one id means the spawned isolate listens on it too. The
    // dart:io server shares one listener between the isolates: which one
    // accepts a connection is not sure, so it is not checked there.
    if (Platform.isLinux && !onDartIo) {
      expect(ids.length, greaterThan(1), reason: 'served by $ids');
    }
  });

  test(
    'a port that is in use stops the start with no half-open port',
    () async {
      ServerSocket taken = await ServerSocket.bind(InternetAddress.anyIPv6, 0);
      int free = await freePort();
      try {
        await expectLater(
          Dox().server.listen(
            free,
            additionalPorts: <int>[taken.port],
            server: testServer,
          ),
          throwsA(isA<Object>()),
        );

        /// the first port was closed again: it can be bound
        ServerSocket again = await ServerSocket.bind(
          InternetAddress.anyIPv6,
          free,
        );
        await again.close();
      } finally {
        await taken.close();
      }
    },
  );
}

class _IdRouter extends Router {
  @override
  void register() {
    Route.get('/id', (DoxRequest req) => '${Dox().isolateId}');
  }
}
