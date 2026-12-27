import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:test/test.dart';

import '../utils/test_app_key.dart';

class PingController {
  String index() => 'pong';
}

class _Router extends Router {
  @override
  void register() {
    Route.get('ping', (DoxRequest req) => 'pong');
    Route.get('pong', PingController().index);
    Route.websocket('ws', (WebSocket socket, DoxRequest req) {});
  }
}

class _Provider extends DoxProvider {
  static int failures = 0;

  @override
  void setup() {
    if (failures > 0) {
      failures--;
      throw StateError('not ready');
    }
  }
}

void main() {
  late Directory dir;
  late File file;
  late AppConfig config;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('dox_client');
    file = File('${dir.path}/api.dart');
    _Provider.failures = 0;
    config = AppConfig(
      appKey: testAppKey,
      routers: <Router>[_Router()],
      providers: <DoxProvider>[_Provider()],
    );
    Dox().doxProviders = <DoxProvider>[];
    Dox().initialize(config);
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  Future<String> write() async {
    await Dox().writeClient(ClientLanguage.dart, file.path);
    return file.readAsString();
  }

  test(
    'a provider that throws, then a retry: the client has the routes',
    () async {
      _Provider.failures = 1;
      await expectLater(write(), throwsStateError);
      expect(await write(), contains('getPing'));
    },
  );

  test('a WebSocket route is not in the client', () async {
    String code = await write();
    expect(code, contains('getPing'));
    expect(code, isNot(contains('getWs')));
  });

  test('after loadRoutes the client has the routes', () async {
    expect(await write(), contains('getPing'));
    Dox().loadRoutes();
    expect(await write(), contains('getPing'));
  });

  test('after a second initialize with the same config', () async {
    expect(await write(), contains('getPing'));
    Dox().initialize(config);
    expect(await write(), contains('getPing'));
    expect(RegExp('getPing').allMatches(await write()), hasLength(1));
  });

  test('the registry of the call is used when the app has none', () async {
    const OpenApiRegistry registry = OpenApiRegistry(
      operations: <OpenApiOperation>[
        OpenApiOperation(
          controller: 'PingController',
          method: 'index',
          summary: 'Ping it',
        ),
      ],
      routes: <OpenApiRouteBinding>[
        OpenApiRouteBinding('GET', 'pong', 'PingController.index'),
      ],
    );
    await Dox().writeClient(ClientLanguage.dart, file.path, registry: registry);
    expect(await file.readAsString(), contains('/// Ping it'));
    // the config of the app is the same, and the next call has no registry
    expect(Dox().config.openApi.registry.operations, isEmpty);
    expect(await write(), isNot(contains('/// Ping it')));
    // the same for the OpenAPI files
    List<File> files = await Dox().writeOpenApi(dir.path, registry: registry);
    expect(await files.first.readAsString(), contains('Ping it'));
  });
}
