import 'package:dox_core/dox_core.dart';

import 'backend.dart';

Future<void> startHttpServer(AppConfig config) async {
  Dox().initialize(config);
  await Dox().startServer(server: testServer);
}
