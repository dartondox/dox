import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:test/test.dart';

import '../utils/test_app_key.dart';

class _Router extends Router {
  @override
  void register() {
    Route.get('ping', (DoxRequest req) => 'pong');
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
}
