import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_cache/dox_cache.dart' show MemoryDriver;
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/utils/log_buffer.dart';
import 'package:test/test.dart';

import '../utils/free_port.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';

class Cleanup extends DoxProvider {
  int calls = 0;

  @override
  void setup() {}

  @override
  void shutdown() => calls++;
}

/// a cache driver that counts close calls
class SpyCacheDriver extends MemoryDriver {
  int closed = 0;

  @override
  Future<void> close() async => closed++;
}

/// GET [path] and give the status and body, or the error
Future<Object> fetch(int port, String path) async {
  HttpClient client = HttpClient();
  try {
    HttpClientRequest req = await client.get('127.0.0.1', port, path);
    HttpClientResponse res = await req.close();
    return '${res.statusCode} ${await utf8.decodeStream(res)}';
  } catch (error) {
    return error;
  } finally {
    client.close(force: true);
  }
}

/// completes when a `/slow` request reaches the handler. With one isolate
/// the handler runs in the isolate of the test.
Completer<void> slowStarted = Completer<void>();

Future<String> slow(DoxRequest req) async {
  if (!slowStarted.isCompleted) slowStarted.complete();
  int ms = int.parse(req.input('ms') as String);
  await Future<void>.delayed(Duration(milliseconds: ms));
  return 'slow done';
}

void main() {
  group('stop |', () {
    late int port;
    late Cleanup cleanup;

    setUp(() async {
      cleanup = Cleanup();
      slowStarted = Completer<void>();
      Route.get('/slow', slow);
      await startHttpServer(
        AppConfig(
          appKey: testAppKey,
          // the OS picks a free port, so test files can run in parallel
          serverPort: 0,
          totalIsolate: 1,
          providers: <DoxProvider>[cleanup],
          shutdownTimeout: const Duration(seconds: 2),
        ),
      );
      port = Dox().server.httpServer.port;
    });

    test('open requests finish, new ones are refused', () async {
      Future<Object> open = fetch(port, '/slow?ms=500');
      // stop only when the request is in the handler. A fixed delay is
      // too short on a busy CI machine.
      await slowStarted.future.timeout(const Duration(seconds: 10));
      Future<void> stopped = Dox().stop();
      // a new request is refused once the server stops listening
      Object refused = await fetch(port, '/slow?ms=0');
      for (int i = 0; i < 100 && refused is! SocketException; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        refused = await fetch(port, '/slow?ms=0');
      }
      expect(refused, isA<SocketException>());
      expect(await open, '200 slow done');
      await stopped;
      expect(cleanup.calls, 1);
    });

    // closing the database on stop is tested in dartondox/dox-orm
    test('stop closes the cache', () async {
      SpyCacheDriver spy = SpyCacheDriver();
      Dox().cache.addStore('spy', spy);
      await Dox().stop();
      expect(spy.closed, 1);
    });

    test('stop writes the waiting log lines', () async {
      List<String> written = <String>[];
      LogBuffer.writer = written.add;
      addTearDown(() => LogBuffer.writer = stdout.write);
      LogBuffer.write('waiting line');
      expect(written, isEmpty);
      await Dox().stop();
      expect(written.join(), contains('waiting line'));
    });

    test('a request longer than shutdownTimeout is cut', () async {
      Future<Object> open = fetch(port, '/slow?ms=5000');
      await slowStarted.future.timeout(const Duration(seconds: 10));
      Stopwatch clock = Stopwatch()..start();
      await Dox().stop();
      expect(clock.elapsed, lessThan(const Duration(seconds: 4)));
      expect(await open, isNot('200 slow done'));
      expect(cleanup.calls, 1);
    });
  });

  group('SIGTERM |', () {
    test('3 isolates finish open requests, then exit 0', () async {
      // a free port, known before the start: 3 isolates share it
      int port = await freePort();
      Process app = await Process.start(Platform.resolvedExecutable, <String>[
        'run',
        'test/integration/requirements/shutdown_app.dart',
        '$port',
        '3',
      ]);
      StringBuffer out = StringBuffer();
      Completer<void> ready = Completer<void>();
      // all 6 requests are in a handler (the app prints `slow start`)
      Completer<void> started = Completer<void>();
      app.stdout.transform(utf8.decoder).listen((String text) {
        out.write(text);
        if (out.toString().contains('ready') && !ready.isCompleted) {
          ready.complete();
        }
        if ('slow start'.allMatches(out.toString()).length >= 6 &&
            !started.isCompleted) {
          started.complete();
        }
      });
      app.stderr.transform(utf8.decoder).listen(out.write);
      try {
        await ready.future.timeout(const Duration(seconds: 60));
        List<Future<Object>> open = <Future<Object>>[
          for (int i = 0; i < 6; i++) fetch(port, '/slow'),
        ];
        // SIGTERM only when every request is in a handler. A fixed delay
        // is too short on a busy CI machine.
        await started.future.timeout(const Duration(seconds: 30));
        app.kill(); // SIGTERM
        for (Object result in await Future.wait(open)) {
          expect(result, '200 slow done');
        }
        int code = await app.exitCode.timeout(const Duration(seconds: 15));
        expect(code, 0, reason: '$out');
        // the provider shutdown ran in every isolate
        for (int id = 1; id <= 3; id++) {
          expect(out.toString(), contains('cleanup $id'));
        }
        // the buffered logger lines reach stdout before the exit
        expect(out.toString(), contains('stopping, open requests can finish'));
        expect(out.toString(), contains('"message":"bye 1"'));
      } finally {
        app.kill(ProcessSignal.sigkill);
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('open resumable streams: exit 0, and shutdown() ends', () async {
      int port = await freePort();
      Process app = await Process.start(Platform.resolvedExecutable, <String>[
        'run',
        'test/integration/requirements/shutdown_app.dart',
        '$port',
        '3',
      ]);
      StringBuffer out = StringBuffer();
      Completer<void> ready = Completer<void>();
      app.stdout.transform(utf8.decoder).listen((String text) {
        out.write(text);
        if ('$out'.contains('ready') && !ready.isCompleted) ready.complete();
      });
      app.stderr.transform(utf8.decoder).listen(out.write);
      HttpClient client = HttpClient();
      try {
        await ready.future.timeout(const Duration(seconds: 60));
        List<Future<void>> open = <Future<void>>[];
        for (int i = 0; i < 6; i++) {
          HttpClientRequest req = await client.get(
            '127.0.0.1',
            port,
            '/events/$i',
          );
          open.add((await req.close()).drain<void>().catchError((Object _) {}));
        }
        app.kill(); // SIGTERM
        int code = await app.exitCode.timeout(const Duration(seconds: 15));
        expect(code, 0, reason: '$out');
        for (int id = 1; id <= 3; id++) {
          expect('$out', contains('cleaned $id'));
        }
        expect('$out', isNot(contains('Unhandled')));
        await Future.wait(open).timeout(const Duration(seconds: 10));
      } finally {
        client.close(force: true);
        app.kill(ProcessSignal.sigkill);
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('stop() with streams of other isolates: the process ends by itself, '
        'and a second start works', () async {
      int port = await freePort();
      Process app = await Process.start(Platform.resolvedExecutable, <String>[
        'run',
        'test/integration/requirements/shutdown_app.dart',
        '$port',
        '4',
        'twice',
      ]);
      StringBuffer out = StringBuffer();
      app.stdout.transform(utf8.decoder).listen(out.write);
      app.stderr.transform(utf8.decoder).listen(out.write);
      Future<void> printed(String word, int times) async {
        Stopwatch watch = Stopwatch()..start();
        while (word.allMatches('$out').length < times) {
          if (watch.elapsed > const Duration(seconds: 60)) fail('$out');
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }

      HttpClient client = HttpClient();
      try {
        for (int round = 1; round <= 2; round++) {
          await printed('ready', round);
          // Many streams, each with 3 clients on new connections. So the main
          // isolate reads streams of other ones, and at the stop some of
          // these reads still wait (macOS can send all clients to one
          // isolate). The other isolates can start later than the main one.
          await Future<void>.delayed(const Duration(seconds: 1));
          bool remote = false;
          for (int i = 0; i < 90; i++) {
            HttpClientResponse res = await (await client.get(
              '127.0.0.1',
              port,
              '/events/${i ~/ 3}',
            )).close();
            expect(res.statusCode, 200);
            Completer<String> first = Completer<String>();
            res.transform(utf8.decoder).listen((String text) {
              Match? data = RegExp(r'data: (\d+)').firstMatch(text);
              if (data != null && !first.isCompleted) first.complete(data[1]);
            }, onError: (Object _) {});
            String owner = await first.future.timeout(
              const Duration(seconds: 10),
            );
            if (owner != '1' && res.headers.value('x-isolate') == '1') {
              remote = true;
            }
          }
          if (Platform.isLinux) expect(remote, isTrue);
          app.stdin.writeln('stop');
          await printed('stopped', round);
        }
        int code = await app.exitCode.timeout(const Duration(seconds: 10));
        expect(code, 0, reason: '$out');
        expect('$out', isNot(contains('Unhandled')));
      } finally {
        client.close(force: true);
        app.kill(ProcessSignal.sigkill);
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
