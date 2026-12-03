// A Dox app with one WebSocket echo route, for the Autobahn test suite in
// CI (see ci/autobahn.sh and the `autobahn` job of
// .github/workflows/test.yaml).
// Run: dart run tool/autobahn_server.dart <port>
import 'dart:io';

import 'package:dox_core/dox_core.dart';

class _EchoRouter extends Router {
  @override
  void register() {
    // a test client, not a browser: any origin
    Route.websocket('/', (WebSocket socket, DoxRequest req) {
      socket.listen(socket.add);
    }, allowedOrigins: <String>['*']);
  }
}

Future<void> main(List<String> args) async {
  Dox().initialize(
    AppConfig(
      appKey: 'autobahnautobahnautobahn12345678',
      serverPort: int.parse(args.first),
      routers: <Router>[_EchoRouter()],
    ),
  );
  await Dox().startServer();
  stdout.writeln('listening on ${args.first}');
}
