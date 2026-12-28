import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';

import '../../utils/test_app_key.dart';
import '../../utils/backend.dart';

/// a small app for the SIGTERM test. Args: port, isolates.
/// `/slow` prints `slow start` and answers after 700 ms. Prints `ready`
/// when it serves, `cleanup <isolate>` when a provider shutdown runs, and
/// `cleaned <isolate>` at its end. `/events/{key}` is a stream with no end, in a
/// lane: a source that never stops must not keep the process alive.
///
/// With a third arg `twice`: a line on stdin calls `Dox().stop()`, with no
/// `exit()`, and prints `stopped`. The first time the app starts again.
void main(List<String> args) async {
  Dox().initialize(
    AppConfig(
      appKey: testAppKey,
      serverPort: int.parse(args[0]),
      totalIsolate: int.parse(args[1]),
      shutdownTimeout: const Duration(seconds: 2),
      routers: <Router>[SlowRouter()],
      logger: const LoggerConfig(enabled: true),
      providers: <DoxProvider>[CleanupProvider()],
    ),
  );
  await Dox().startServer(server: testServer);
  stdout.writeln('ready');
  if (args.length < 3) return;
  StreamIterator<List<int>> lines = StreamIterator<List<int>>(stdin);
  await lines.moveNext();
  await Dox().stop();
  stdout.writeln('stopped');
  await Dox().startServer(server: testServer);
  stdout.writeln('ready');
  await lines.moveNext();
  await Dox().stop();
  stdout.writeln('stopped');
  await lines.cancel();
}

class SlowRouter extends Router {
  @override
  void register() {
    Route.get('/slow', slow);
    Route.get(
      '/events/{key}',
      (DoxRequest req, String key) async => (await resumableStream(
        req,
        events,
        key: key,
      )).header('X-Isolate', '${Dox().isolateId}'),
    ).lane(max: 100, resumable: true);
  }

  static Stream<ServerSentEvent> events() async* {
    yield ServerSentEvent('${Dox().isolateId}');
    await Completer<void>().future;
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
  Future<void> shutdown() async {
    stdout.writeln('cleanup ${Dox().isolateId}');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    stdout.writeln('cleaned ${Dox().isolateId}');
    Logger.info('bye ${Dox().isolateId}');
  }
}
