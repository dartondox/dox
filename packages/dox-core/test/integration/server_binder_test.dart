import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:dox_core/server/adapter/dox_server_adapter.dart';
import 'package:dox_core/server/adapter/io_server_adapter.dart';
import 'package:dox_core/server/adapter/native_server_adapter.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:dox_http_native/dox_http_native.dart';
import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';
import '../utils/free_port.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/api_router.dart';
import 'requirements/handler.dart';

/// the ports that the binder opened in this isolate
final List<int> _bound = <int>[];

Future<HttpServer> _record(int port, Object? address, String tag) {
  if (tag != 'sent') throw StateError('the closure lost its value');
  _bound.add(port);
  return bindDartIo(port, address);
}

/// every other isolate tells its ports and its adapter, once it serves
class _Reporter extends DoxProvider {
  @override
  void setup() {
    if (Dox().isolateId == 1) return;
    IsolateBus.instance.on('bound?').listen(_answer);
  }

  void _answer(Object? _) {
    if (DoxServer.adapter is! IoServerAdapter || _bound.length < 2) return;
    IsolateBus.instance.publish(
      'bound',
      '${Dox().isolateId}:${_bound.join(',')}',
    );
  }
}

AppConfig _config({
  int port = 0,
  List<int> additionalPorts = const <int>[],
  List<PortConfig> ports = const <PortConfig>[],
  int isolates = 1,
  TlsOptions? tls,
  bool http2 = false,
}) => AppConfig(
  appKey: testAppKey,
  serverPort: port,
  host: '127.0.0.1',
  additionalPorts: additionalPorts,
  ports: ports,
  totalIsolate: isolates,
  tls: tls,
  http2: http2,
  responseHandler: ResponseHandler(),
  routers: <Router>[ApiRouter()],
  providers: <DoxProvider>[_Reporter()],
);

Future<String> _ping(int port) async {
  HttpClient client = HttpClient();
  try {
    HttpClientRequest req = await client.get('127.0.0.1', port, '/api/ping');
    HttpClientResponse res = await req.close();
    return await res.transform(SystemEncoding().decoder).join();
  } finally {
    client.close(force: true);
  }
}

Future<HttpServer> _nativeBind(int port, Object? address) =>
    NativeHttpServer.bind(port, address: address);

Future<HttpServer> _doxBind(int port, Object? address) =>
    DoxHttpServer.bind(port, address: address);

void main() {
  tearDown(() async {
    await Dox().server.close(force: true);
  });

  test('the binder runs in every isolate (Isolate.spawn), for every '
      'port', () async {
    int port = await freePort();
    int extra = await freePort();
    Dox().initialize(
      _config(port: port, additionalPorts: <int>[extra], isolates: 3),
    );
    // a closure: it is sent to each isolate with its value
    String tag = 'sent';
    await Dox().startServer(
      server: (int port, Object? address) => _record(port, address, tag),
    );
    addTearDown(DoxIsolate().killAll);
    expect(_bound, <int>[port, extra]);
    expect(DoxServer.adapter, isA<IoServerAdapter>());

    Set<String> answers = <String>{};
    StreamSubscription<Object?> sub = IsolateBus.instance
        .on('bound')
        .listen((Object? m) => answers.add('$m'));
    for (int i = 0; i < 100 && answers.length < 2; i++) {
      IsolateBus.instance.publish('bound?', 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await sub.cancel();
    expect(answers, <String>{'2:$port,$extra', '3:$port,$extra'});
    expect(await _ping(port), 'pong');
    expect(await _ping(extra), 'pong');
  });

  group('the adapter comes from the type of the server |', () {
    Map<String, (ServerBinder, Matcher, Matcher)> cases =
        <String, (ServerBinder, Matcher, Matcher)>{
          'BuiltInServer.nativeHttpServer': (
            BuiltInServer.nativeHttpServer,
            isA<NativeHttpServer>(),
            isA<NativeServerAdapter>(),
          ),
          'BuiltInServer.doxHttpServer': (
            BuiltInServer.doxHttpServer,
            isA<DoxHttpServer>(),
            isA<DoxServerAdapter>(),
          ),
          'NativeHttpServer.bind': (
            _nativeBind,
            isA<NativeHttpServer>(),
            isA<NativeServerAdapter>(),
          ),
          'DoxHttpServer.bind': (
            _doxBind,
            isA<DoxHttpServer>(),
            isA<DoxServerAdapter>(),
          ),
          'dart:io': (bindDartIo, isNotNull, isA<IoServerAdapter>()),
        };
    for (MapEntry<String, (ServerBinder, Matcher, Matcher)> one
        in cases.entries) {
      test(one.key, () async {
        Dox().initialize(_config());
        HttpServer server = await Dox().server.listen(
          0,
          address: '127.0.0.1',
          server: one.value.$1,
        );
        expect(server, one.value.$2);
        expect(DoxServer.adapter, one.value.$3);
        expect(await _ping(server.port), 'pong');
      });
    }
  });

  test('the binder opens the main port, additionalPorts and ports', () async {
    Dox().initialize(_config());
    List<int> ports = <int>[for (int i = 0; i < 3; i++) await freePort()];
    List<int> opened = <int>[];
    Future<HttpServer> counting(int port, Object? address) {
      opened.add(port);
      return bindDartIo(port, address);
    }

    await Dox().server.listen(
      ports[0],
      address: '127.0.0.1',
      additionalPorts: <int>[ports[1]],
      ports: <PortConfig>[PortConfig(ports[2])],
      server: counting,
    );
    expect(opened, ports);
    for (int port in ports) {
      expect(await _ping(port), 'pong');
    }
  });

  group('tls and http2 with a binder of the app |', () {
    TlsOptions tls = const TlsOptions(
      certificatePath: 'cert.pem',
      keyPath: 'key.pem',
    );

    test('AppConfig.tls stops the start', () async {
      Dox().initialize(_config(tls: tls));
      await expectLater(
        Dox().startServer(server: bindDartIo),
        throwsA(
          isA<ArgumentError>().having(
            (ArgumentError e) => e.message,
            'message',
            contains('set TLS on the server in the binder'),
          ),
        ),
      );
    });

    test('the http2 or tls of a port stops the listen', () async {
      int port = await freePort();
      for (PortConfig extra in <PortConfig>[
        PortConfig(await freePort(), http2: true),
        PortConfig(await freePort(), tls: tls),
      ]) {
        Dox().initialize(_config(ports: <PortConfig>[extra]));
        await expectLater(
          Dox().server.listen(port, address: '127.0.0.1', server: bindDartIo),
          throwsArgumentError,
        );
      }
      // nothing was opened
      await expectLater(
        Socket.connect('127.0.0.1', port),
        throwsA(isA<SocketException>()),
      );
    });

    test('the built-in servers take them', () {
      AppConfig config = _config(tls: tls, http2: true);
      DoxServer.checkBinder(null, config);
      DoxServer.checkBinder(BuiltInServer.nativeHttpServer, config);
      DoxServer.checkBinder(BuiltInServer.doxHttpServer, config);
      expect(
        () => DoxServer.checkBinder(bindDartIo, config),
        throwsArgumentError,
      );
    });
  });

  group('IoServerAdapter on a dart:io server |', () {
    const IoServerAdapter io = IoServerAdapter();

    test('headSent and answerStarted tell when the head is out', () async {
      HttpServer server = await HttpServer.bind('127.0.0.1', 0);
      List<bool> seen = <bool>[];
      server.listen((HttpRequest req) async {
        HttpResponse res = req.response;
        seen
          ..add(io.headSent(res))
          ..add(io.answerStarted(res));
        res.write('x');
        await res.flush();
        seen
          ..add(io.headSent(res))
          ..add(io.answerStarted(res));
        await res.close();
      });
      HttpClient client = HttpClient();
      HttpClientResponse res = await (await client.get(
        '127.0.0.1',
        server.port,
        '/',
      )).close();
      await res.drain<void>();
      client.close(force: true);
      await server.close(force: true);
      expect(seen, <bool>[false, false, true, true]);
    });

    test('a graceful stop closes a WebSocket with 1001', () async {
      HttpServer server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((HttpRequest req) => io.upgradeWebSocket(req, null, 0));
      WebSocket ws = await WebSocket.connect('ws://127.0.0.1:${server.port}');
      Future<void> done = ws.drain<void>();
      await io.closeGracefully(server).timeout(const Duration(seconds: 5));
      await done;
      expect(ws.closeCode, WebSocketStatus.goingAway);
    });

    test('a binder with autoCompress gets gzip: no content length', () async {
      Dox().initialize(_config());
      Future<HttpServer> gzip(int port, Object? address) async =>
          (await HttpServer.bind(address, port))..autoCompress = true;
      HttpServer server = await Dox().server.listen(
        await freePort(),
        address: '127.0.0.1',
        server: gzip,
      );
      HttpClient client = HttpClient();
      HttpClientResponse res = await (await client.get(
        '127.0.0.1',
        server.port,
        '/api/ping',
      )).close();
      await res.drain<void>();
      client.close(force: true);
      expect(res.headers.value('content-encoding'), 'gzip');
    });
  });
}
