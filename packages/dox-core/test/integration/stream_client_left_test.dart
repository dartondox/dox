// The client leaves in the middle of a stream, and the source fails after it.
// An error that nobody handles fails the test (in an app it ends the isolate).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/response/resumable_stream.dart'
    show ResumableStreams;
import 'package:dox_core/router/route_data.dart';
import 'package:http2/http2.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';

class QuietHandler extends ExceptionHandler {
  static final List<Object> reported = <Object>[];

  @override
  void report(Object error, StackTrace stackTrace) => reported.add(error);
}

/// `shutdown` takes time, like the close of a database pool
class SlowShutdown extends DoxProvider {
  bool done = false;

  @override
  void setup() {}

  @override
  Future<void> shutdown() async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    done = true;
  }
}

/// the source waits here, then it fails
Completer<void> gate = Completer<void>();

Stream<ServerSentEvent> events() async* {
  yield ServerSentEvent('first');
  await gate.future;
  throw StateError('source');
}

Stream<List<int>> bytes() async* {
  // over 64 KB, so Dox sends it at once
  yield Uint8List(100000);
  await gate.future;
  throw StateError('source');
}

/// Closes [socket] with a reset, like a client that crashed.
void reset(Socket socket) {
  if (Platform.isWindows) return socket.destroy();
  bool mac = Platform.isMacOS;
  socket.setRawOption(
    RawSocketOption(
      mac ? 0xffff : 1, // SOL_SOCKET
      mac ? 0x80 : 13, // SO_LINGER
      Uint8List.view(Int32List.fromList(<int>[1, 0]).buffer),
    ),
  );
  socket.destroy();
}

int get port => Dox().server.httpServer.port;

/// gets the start of the answer of [path], then resets the connection
Future<void> leaveHttp1(String path) async {
  Socket socket = await Socket.connect('127.0.0.1', port);
  Completer<void> got = Completer<void>();
  StringBuffer text = StringBuffer();
  socket.listen((Uint8List part) {
    text.write(latin1.decode(part));
    String all = '$text';
    int head = all.indexOf('\r\n\r\n');
    if (head > 0 && all.length > head + 10 && !got.isCompleted) got.complete();
  }, onError: (Object _) {});
  socket.write('GET $path HTTP/1.1\r\nHost: localhost\r\n\r\n');
  await got.future.timeout(const Duration(seconds: 10));
  reset(socket);
}

Future<void> leaveHttp2(String path) async {
  Socket socket = await Socket.connect('127.0.0.1', port);
  ClientTransportConnection c = ClientTransportConnection.viaSocket(socket);
  ClientTransportStream s = c.makeRequest(<Header>[
    Header.ascii(':method', 'GET'),
    Header.ascii(':scheme', 'http'),
    Header.ascii(':path', path),
    Header.ascii(':authority', 'localhost'),
  ], endStream: true);
  await s.incomingMessages
      .firstWhere((StreamMessage m) => m is DataStreamMessage)
      .timeout(const Duration(seconds: 10));
  s.terminate(); // RST_STREAM: the connection stays
  await Future<void>.delayed(const Duration(milliseconds: 100));
  await c.terminate();
  socket.destroy();
}

Future<int> status(String path) async {
  HttpClient client = HttpClient();
  HttpClientResponse res = await (await client.get(
    '127.0.0.1',
    port,
    path,
  )).close().timeout(const Duration(seconds: 10));
  client.close(force: true);
  return res.statusCode;
}

void main() {
  late SlowShutdown provider;

  setUp(() async {
    gate = Completer<void>();
    QuietHandler.reported.clear();
    provider = SlowShutdown();
    Route().setRoutes(<RouteData>[]);
    Route.get(
      '/events',
      (DoxRequest req) => resumableStream(req, events, key: 'a'),
    );
    Route.get('/plain', (DoxRequest req) => response(bytes()));
    Route.get('/ok', (DoxRequest req) => 'ok');
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        http2: !onDartIo,
        exceptionHandler: QuietHandler(),
        providers: <DoxProvider>[provider],
        shutdownTimeout: const Duration(milliseconds: 500),
      ),
    );
  });

  tearDown(() async {
    if (!provider.done) await Dox().stop();
  });

  for (String path in <String>['/events', '/plain']) {
    for (String protocol in <String>['HTTP/1.1', 'HTTP/2']) {
      test(
        '$path over $protocol: the source fails after the client left',
        skip: protocol == 'HTTP/2'
            ? skipOnDartIo('http2 is set on the server in the binder')
            : null,
        () async {
          await (protocol == 'HTTP/2' ? leaveHttp2(path) : leaveHttp1(path));
          await Future<void>.delayed(const Duration(milliseconds: 300));
          gate.complete();
          await Future<void>.delayed(const Duration(milliseconds: 300));
          expect(await status('/ok'), 200);
          expect(QuietHandler.reported, hasLength(1));
          expect('${QuietHandler.reported.first}', 'Bad state: source');
        },
      );
    }
  }

  test('stop() with an open stream runs shutdown() to its end', () async {
    HttpClient client = HttpClient();
    HttpClientResponse res = await (await client.get(
      '127.0.0.1',
      port,
      '/events',
    )).close();
    Future<void> body = res.drain<void>().catchError((Object _) {});
    await Dox().stop().timeout(const Duration(seconds: 10));
    expect(provider.done, isTrue);
    expect(ResumableStreams.instance.length, 0);
    await body.timeout(const Duration(seconds: 10));
    client.close(force: true);
    // the source ends later
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
}
