import 'dart:io';

import 'package:dox_core/dox_core.dart';

import '../../utils/test_app_key.dart';
import '../../utils/backend.dart';

/// a small app for the SIGTERM test. Args: port, isolates.
/// `/slow` prints `slow start` and answers after 700 ms. Prints `ready`
/// when it serves and `cleanup <isolate>` when a provider shutdown runs.
void main(List<String> args) async {
  Dox().initialize(
    AppConfig(
      appKey: testAppKey,
      serverPort: int.parse(args[0]),
      totalIsolate: int.parse(args[1]),
      routers: <Router>[SlowRouter()],
      logger: const LoggerConfig(enabled: true),
      providers: <DoxProvider>[CleanupProvider()],
    ),
  );
  await Dox().startServer(server: testServer);
  stdout.writeln('ready');
}

class SlowRouter extends Router {
  @override
  void register() {
    Route.get('/slow', slow);
  }

  static Future<String> slow(DoxRequest req) async {
    stdout.writeln('slow start');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    return 'slow done';
  }
}

class CleanupProvider extends DoxProvider {
  @override
  void setup() {}

  @override
  void shutdown() {
    stdout.writeln('cleanup ${Dox().isolateId}');
    Logger.info('bye ${Dox().isolateId}');
  }
}
