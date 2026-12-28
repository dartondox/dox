import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';
import '../utils/test_app_key.dart';

Future<int> _freePort() async {
  ServerSocket probe = await ServerSocket.bind('127.0.0.1', 0);
  int port = probe.port;
  await probe.close();
  return port;
}

AppConfig _config(int port, String folder, String store) => AppConfig(
  appKey: testAppKey,
  serverPort: port,
  host: '127.0.0.1',
  totalIsolate: 4,
  cache: CacheConfig(
    defaultStore: store,
    stores: <String, Map<String, dynamic>>{
      'memory': <String, dynamic>{'driver': 'memory'},
      'null': <String, dynamic>{'driver': 'null'},
      'file': <String, dynamic>{'driver': 'file', 'path': folder},
    },
  ),
);

/// one request on a new connection, so the kernel picks an isolate
Future<HttpClientResponse> _post(int port, String path, String key) async {
  HttpClient client = HttpClient();
  HttpClientRequest req = await client.post('127.0.0.1', port, path);
  req.headers.set('Idempotency-Key', key);
  HttpClientResponse res = await req.close();
  await res.drain<void>();
  client.close();
  return res;
}

void main() {
  late Directory folder;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('dox_idempotent');
    Route().setRoutes(<RouteData>[]);
  });

  tearDown(() async {
    DoxIsolate().killAll();
    await DoxServer().close(force: true);
    Route().setRoutes(<RouteData>[]);
    await folder.delete(recursive: true);
  });

  test('a file store: one run over all isolates', () async {
    int port = await _freePort();
    String log = '${folder.path}/runs';
    Dox().initialize(_config(port, folder.path, 'file'));
    Route.post('/pay', (DoxRequest req) async {
      // appended by the isolate that runs it
      File(req.input('log') as String)
          .writeAsStringSync('${Dox().isolateId}\n', mode: FileMode.append);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return <String, int>{'isolate': Dox().isolateId};
    }).idempotent();
    await Dox().startServer(server: testServer);
    expect(DoxIsolate().isolates.length, 3);
    String path = '/pay?log=${Uri.encodeQueryComponent(log)}';

    List<HttpClientResponse> together = await Future.wait(
      <Future<HttpClientResponse>>[
        for (int i = 0; i < 12; i++) _post(port, path, 'a'),
      ],
    );
    // a request that came late can get the stored answer already
    int fresh = 0;
    for (HttpClientResponse res in together) {
      expect(res.statusCode, anyOf(200, 409));
      bool replayed = res.headers.value('idempotent-replayed') != null;
      if (res.statusCode == 200 && !replayed) fresh++;
    }
    expect(fresh, 1);

    for (int i = 0; i < 12; i++) {
      HttpClientResponse res = await _post(port, path, 'a');
      expect(res.statusCode, 200);
      expect(res.headers.value('idempotent-replayed'), 'true');
    }
    expect(File(log).readAsLinesSync(), hasLength(1));
  });

  test('two Idempotent on one route stop the start', () async {
    Dox().initialize(_config(await _freePort(), folder.path, 'file'));
    Dox().totalIsolate(1);
    addTearDown(() => Dox().totalIsolate(4));
    Route.post('/twice', <dynamic>[
      Idempotent(),
      (DoxRequest req) => 'ok',
    ]).idempotent();
    await expectLater(
      Dox().startServer(server: testServer),
      throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          contains('Route POST /twice has Idempotent 2 times'),
        ),
      ),
    );
  });

  for (String store in <String>['memory', 'null']) {
    test('a $store store with 4 isolates stops the start', () async {
      Dox().initialize(_config(await _freePort(), folder.path, store));
      Route.post('/pay', (DoxRequest req) => 'ok').idempotent(
        // each store of its own config: `Dox().cache` is kept from before
        cacheStore: CacheManager(Dox().config.cache).store(store),
      );
      await expectLater(
        Dox().startServer(server: testServer),
        throwsA(
          isA<StateError>().having(
            (StateError e) => e.message,
            'message',
            allOf(contains('Route POST /pay'), contains('Redis')),
          ),
        ),
      );
    });
  }
}
