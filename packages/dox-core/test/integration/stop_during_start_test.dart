import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:test/test.dart';

/// writes one file in [log] for each `setup` and `shutdown`
class _SlowProvider extends DoxProvider {
  _SlowProvider(this.log, this.time);

  final String log;
  final Duration time;

  @override
  Future<void> setup() async {
    await Future<void>.delayed(time);
    // a `shutdown` before this one does not count
    File file = File('$log/shutdown-${Dox().isolateId}');
    if (file.existsSync()) file.deleteSync();
  }

  @override
  Future<void> shutdown() async {
    File('$log/shutdown-${Dox().isolateId}').createSync();
  }
}

class _StopRouter extends Router {
  @override
  void register() {
    Route.get('/crash', (DoxRequest req) {
      if (Dox().isolateId == 2) Isolate.current.kill();
      return '${Dox().isolateId}';
    });
    Route.get('/close', (DoxRequest req) {
      // the main isolate stays, so the test sees when isolate 2 answers
      if (Dox().isolateId == 2) unawaited(DoxServer().close());
      return '${Dox().isolateId}';
    });
  }
}

Future<bool> _isOpen(int port) async {
  try {
    (await Socket.connect('127.0.0.1', port)).destroy();
    return true;
  } on SocketException {
    return false;
  }
}

Future<String> _get(int port, String path) async {
  HttpClient client = HttpClient();
  try {
    HttpClientRequest request = await client.get('127.0.0.1', port, path);
    HttpClientResponse response = await request.close();
    return await response.transform(systemEncoding.decoder).join();
  } finally {
    client.close();
  }
}

void main() {
  late Directory log;
  late int port;

  setUp(() async {
    log = Directory.systemTemp.createTempSync('dox_stop_');
    ServerSocket free = await ServerSocket.bind('127.0.0.1', 0);
    port = free.port;
    await free.close();
  });

  tearDown(() async {
    await Dox().stop();
    log.deleteSync(recursive: true);
  });

  void app(Duration setup) {
    Dox().initialize(
      AppConfig(
        appKey: 'stop-in-start-test-key-32-chars0',
        serverPort: port,
        host: '127.0.0.1',
        totalIsolate: 2,
        routers: <Router>[_StopRouter()],
        providers: <DoxProvider>[_SlowProvider(log.path, setup)],
      ),
    );
  }

  test('a stop during setup() of a provider opens no port later', () async {
    app(const Duration(milliseconds: 400));
    Future<void> start = Dox().startServer();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await Dox().stop();
    expect(await _isOpen(port), isFalse);
    await start.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(await _isOpen(port), isFalse);
    // also a provider that was set up after the stop
    expect(File('${log.path}/shutdown-1').existsSync(), isTrue);
  });

  test('a stop right after startServer(), and then a new start', () async {
    app(const Duration(milliseconds: 100));
    Future<void> first = Dox().startServer();
    await Dox().stop();
    Future<void> second = Dox().startServer();
    await first.timeout(const Duration(seconds: 5));
    await second.timeout(const Duration(seconds: 5));
    expect(await _isOpen(port), isTrue);
    await Dox().stop();
    expect(await _isOpen(port), isFalse);
  });

  test('a stop during the bind closes the port, no error', () async {
    app(Duration.zero);
    Future<void> start = Dox().startServer(
      server: CustomServer((int port, Object? address) async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        return HttpServer.bind(address, port, shared: true);
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await Dox().stop();
    await start.timeout(const Duration(seconds: 5));
    expect(await _isOpen(port), isFalse);
  });

  Future<void> askIsolate2(String path) async {
    String id = '';
    for (int i = 0; i < 500 && id != '2'; i++) {
      id = await _get(port, path);
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(id, '2');
  }

  test('a restart of a dead isolate does not reach the next start', () async {
    app(Duration.zero);
    await Dox().startServer();
    int providers = Dox().doxProviders.length;
    await askIsolate2('/crash');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await Dox().stop();
    await Dox().startServer();
    expect(Dox().doxProviders, hasLength(providers));
    // the old restart waits 1 second
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await Dox().stop();
    expect(await _isOpen(port), isFalse);
  });

  test('an isolate that closed its server still runs shutdown()', () async {
    app(Duration.zero);
    await Dox().startServer();
    await askIsolate2('/close');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await Dox().stop();
    expect(File('${log.path}/shutdown-1').existsSync(), isTrue);
    expect(File('${log.path}/shutdown-2').existsSync(), isTrue);
  });
}
