import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';
import '../utils/free_port.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/api_router.dart';
import 'requirements/handler.dart';

void main() {
  test('onServerStarted runs once, after the server listens', () async {
    int port = await freePort();
    List<Uri> seen = <Uri>[];
    bool logged = false;
    Logger.listen((LogEvent e) {
      if ('${e.message}'.startsWith('Server started at')) logged = true;
    });
    Dox().onServerStarted((Uri url) {
      // after the line, with the server up
      expect(logged, isTrue);
      seen.add(url);
    });
    Dox().onServerStarted((Uri url) => throw StateError('dropped'));
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        serverPort: port,
        totalIsolate: 2,
        responseHandler: ResponseHandler(),
        routers: <Router>[ApiRouter()],
      ),
    );
    await Dox().startServer(server: testServer);
    addTearDown(() async {
      DoxIsolate().killAll();
      await Dox().server.close();
    });
    expect(seen, hasLength(1));
    expect(seen.single.port, port);
    expect(seen.single.scheme, 'http');
    expect('${seen.single}', Dox.serverUrl(Dox().server.httpServer));
  });
}
