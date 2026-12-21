import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:dox_core/server/adapter/io_server_adapter.dart';
import 'package:dox_core/server/adapter/native_server_adapter.dart';
import 'package:dox_core/server/adapter/server_adapter.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:dox_http_native/dox_http_native.dart';
import 'package:dox_http_server/dox_http_server.dart'
    show DoxHttpServer, DoxServerAdapter;
import 'package:test/test.dart';

import '../utils/backend.dart';
import 'https_test.dart' show makeCertificate, trusted;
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

/// a server that names its adapter, like a `DoxHttpServer`
class _Adapted implements HttpServer, AdaptedServer {
  @override
  ServerAdapter get serverAdapter => const _SettingsAdapter();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// the settings that [_SettingsAdapter] got, one per port
final List<ServerSettings> _settings = <ServerSettings>[];

/// a server package: it binds `dart:io` and keeps the settings it got
class _SettingsAdapter extends IoServerAdapter {
  const _SettingsAdapter();

  @override
  Future<HttpServer> bind(int port, Object? address, ServerSettings settings) {
    _settings.add(settings);
    return HttpServer.bind(address ?? InternetAddress.anyIPv4, port);
  }
}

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
      server: CustomServer(
        (int port, Object? address) => _record(port, address, tag),
      ),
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

  group('the adapter that serves |', () {
    Map<String, (ServerAdapter, Matcher, Matcher)> cases =
        <String, (ServerAdapter, Matcher, Matcher)>{
          'BuiltInServer.doxHttpServer': (
            BuiltInServer.doxHttpServer,
            isA<DoxHttpServer>(),
            isA<DoxServerAdapter>(),
          ),
          'BuiltInServer.nativeHttpServer': (
            BuiltInServer.nativeHttpServer,
            isA<NativeHttpServer>(),
            isA<NativeServerAdapter>(),
          ),
          'a CustomServer of NativeHttpServer.bind': (
            const CustomServer(_nativeBind),
            isA<NativeHttpServer>(),
            isA<NativeServerAdapter>(),
          ),
          'a CustomServer of dart:io': (
            dartIo,
            isNotNull,
            isA<IoServerAdapter>(),
          ),
          'the adapter of a package': (
            const _SettingsAdapter(),
            isNotNull,
            isA<_SettingsAdapter>(),
          ),
        };
    for (MapEntry<String, (ServerAdapter, Matcher, Matcher)> one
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

  group('the server of startServer() with no `server` |', () {
    Map<String, String> before = Env().env;
    tearDown(() => Env().env = before);

    Map<String, Matcher> cases = <String, Matcher>{
      '': isA<DoxHttpServer>(),
      'dox': isA<DoxHttpServer>(),
      ' Native ': isA<NativeHttpServer>(),
    };
    for (MapEntry<String, Matcher> one in cases.entries) {
      test('DOX_SERVER="${one.key}"', () async {
        Env().env = <String, String>{'DOX_SERVER': one.key};
        Dox().initialize(_config());
        HttpServer server = await Dox().server.listen(0, address: '127.0.0.1');
        expect(server, one.value);
        expect(await _ping(server.port), 'pong');
      });
    }

    test('a bad DOX_SERVER stops the start and names the values', () async {
      Env().env = <String, String>{'DOX_SERVER': 'nativ'};
      Dox().initialize(_config());
      await expectLater(
        Dox().startServer(),
        throwsA(
          isA<ArgumentError>().having(
            (ArgumentError e) => '$e',
            'text',
            allOf(contains('DOX_SERVER'), contains('must be dox or native')),
          ),
        ),
      );
    });

    test('a server in startServer(server:) wins over DOX_SERVER', () async {
      Env().env = <String, String>{'DOX_SERVER': 'native'};
      Dox().initialize(_config());
      HttpServer server = await Dox().server.listen(
        0,
        address: '127.0.0.1',
        server: BuiltInServer.doxHttpServer,
      );
      expect(server, isA<DoxHttpServer>());
    });
  });

  test('a CustomServer of a server that names its adapter gets that '
      'adapter', () {
    ServerAdapter custom = CustomServer(
      (int port, Object? address) async => _Adapted(),
    );
    expect(ServerAdapters.serving(custom, _Adapted()), isA<_SettingsAdapter>());
  });

  test('a CustomServer on a port that the dart:io server had gets no '
      'scheme from it', () async {
    // the built-in dart:io server opens port P and closes. Then a
    // CustomServer opens the same port P: its requests get no scheme
    // from the old entry of P.
    HttpServer io = await const IoServerAdapter().bind(
      0,
      '127.0.0.1',
      ServerAdapters.settings(_config(), false, null),
    );
    int port = io.port;
    await io.close(force: true);
    HttpServer plain = await bindDartIo(port, '127.0.0.1');
    addTearDown(() => plain.close(force: true));
    List<String?> got = <String?>[];
    plain.listen((HttpRequest req) {
      got
        ..add(const IoServerAdapter().scheme(req))
        ..add(dartIo.scheme(req));
      req.response.close();
    });
    HttpClient client = HttpClient();
    addTearDown(() => client.close(force: true));
    await (await (await client.get(
      '127.0.0.1',
      port,
      '/',
    )).close()).drain<void>();
    // the built-in one still knows P; the CustomServer does not read it
    expect(got, <String?>['http', null]);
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
      server: CustomServer(counting),
    );
    expect(opened, ports);
    for (int port in ports) {
      expect(await _ping(port), 'pong');
    }
  });

  test('the adapter of a package gets the settings of AppConfig, per '
      'port', () async {
    _settings.clear();
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        maxBodySize: 1234,
        maxMultipartSize: 5678,
        bodyTimeout: const Duration(seconds: 7),
        idleTimeout: const Duration(seconds: 9),
        maxConnections: 42,
        compress: true,
        compressLevel: 3,
        maxConcurrentStreams: 50,
        tlsHandshakesPerTick: 2,
        fileThreads: 5,
        responseHandler: ResponseHandler(),
        routers: <Router>[ApiRouter()],
      ),
    );
    int extra = await freePort();
    await Dox().server.listen(
      await freePort(),
      address: '127.0.0.1',
      ports: <PortConfig>[PortConfig(extra, http2: true)],
      server: const _SettingsAdapter(),
    );
    expect(_settings, hasLength(2));
    ServerSettings main = _settings[0];
    expect(main.maxBodySize, 1234);
    expect(main.maxMultipartSize, 5678);
    expect(main.bodyTimeout, const Duration(seconds: 7));
    expect(main.idleTimeout, const Duration(seconds: 9));
    expect(main.maxConnections, 42);
    expect(main.compress, isTrue);
    expect(main.compressLevel, 3);
    expect(main.maxConcurrentStreams, 50);
    expect(main.tlsHandshakesPerTick, 2);
    expect(main.fileThreads, 5);
    expect(main.http2, isFalse);
    expect(main.tls, isNull);
    expect(_settings[1].http2, isTrue);
  });

  group('tls and http2 with a CustomServer |', () {
    TlsOptions tls = const TlsOptions(
      certificatePath: 'cert.pem',
      keyPath: 'key.pem',
    );

    test('AppConfig.tls stops the start', () async {
      Dox().initialize(_config(tls: tls));
      await expectLater(
        Dox().startServer(server: dartIo),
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
          Dox().server.listen(port, address: '127.0.0.1', server: dartIo),
          throwsArgumentError,
        );
      }
      // nothing was opened
      await expectLater(
        Socket.connect('127.0.0.1', port),
        throwsA(isA<SocketException>()),
      );
    });

    test('the adapters of the servers take them', () {
      AppConfig config = _config(tls: tls, http2: true);
      DoxServer.checkBinder(null, config);
      DoxServer.checkBinder(BuiltInServer.doxHttpServer, config);
      DoxServer.checkBinder(BuiltInServer.nativeHttpServer, config);
      DoxServer.checkBinder(const _SettingsAdapter(), config);
      expect(() => DoxServer.checkBinder(dartIo, config), throwsArgumentError);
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
        server: CustomServer(gzip),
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

  group('BuiltInServer.ioHttpServer |', () {
    test('it opens a dart:io server with the settings it has', () async {
      Dox().initialize(
        AppConfig(
          appKey: testAppKey,
          compress: true,
          idleTimeout: const Duration(seconds: 9),
          responseHandler: ResponseHandler(),
          routers: <Router>[ApiRouter()],
        ),
      );
      HttpServer server = await Dox().server.listen(
        0,
        address: '127.0.0.1',
        server: BuiltInServer.ioHttpServer,
      );
      expect(server, isNot(isA<NativeHttpServer>()));
      expect(DoxServer.adapter, isA<IoServerAdapter>());
      expect(server.autoCompress, isTrue);
      expect(server.idleTimeout, const Duration(seconds: 9));
      expect(server.defaultResponseHeaders.value('X-XSS-Protection'), '0');
      expect(DoxServer.isTls(server), isFalse);
      expect(await _ping(server.port), 'pong');
    });

    test('http2 stops the start, before a port is open', () async {
      int port = await freePort();
      Dox().initialize(_config(port: port, http2: true));
      await expectLater(
        Dox().startServer(server: BuiltInServer.ioHttpServer),
        throwsA(
          isA<ArgumentError>().having(
            (ArgumentError e) => e.message,
            'message',
            contains('has no HTTP/2'),
          ),
        ),
      );
      await expectLater(
        Socket.connect('127.0.0.1', port),
        throwsA(isA<SocketException>()),
      );
    });

    group('tls |', () {
      late Directory dir;
      String? noCert;

      setUpAll(() {
        dir = Directory.systemTemp.createTempSync('dox_io_tls');
        noCert = makeCertificate(dir, 1);
      });

      tearDownAll(() => dir.deleteSync(recursive: true));

      test('it serves HTTPS with the files of AppConfig.tls', () async {
        if (noCert != null) markTestSkipped('openssl: $noCert');
        if (noCert != null) return;
        Dox().initialize(
          _config(
            tls: TlsOptions(
              certificatePath: '${dir.path}/cert1.pem',
              keyPath: '${dir.path}/key1.pem',
            ),
          ),
        );
        HttpServer server = await Dox().server.listen(
          0,
          address: '127.0.0.1',
          server: BuiltInServer.ioHttpServer,
        );
        expect(DoxServer.isTls(server), isTrue);
        HttpClient client = HttpClient()
          ..badCertificateCallback = (X509Certificate cert, String h, int p) =>
              trusted(cert);
        addTearDown(() => client.close(force: true));
        HttpClientResponse res = await (await client.getUrl(
          Uri.parse('https://127.0.0.1:${server.port}/api/ping'),
        )).close();
        expect(await res.transform(SystemEncoding().decoder).join(), 'pong');
        await expectLater(
          Dox().server.reloadCertificate(),
          throwsUnsupportedError,
        );
      });

      test('each port gives its own scheme', () async {
        if (noCert != null) markTestSkipped('openssl: $noCert');
        if (noCert != null) return;
        const IoServerAdapter io = IoServerAdapter();
        ServerSettings plain = ServerAdapters.settings(_config(), false, null);
        ServerSettings secure = ServerAdapters.settings(
          _config(),
          false,
          TlsOptions(
            certificatePath: '${dir.path}/cert1.pem',
            keyPath: '${dir.path}/key1.pem',
          ),
        );
        List<HttpServer> servers = <HttpServer>[
          await io.bind(0, '127.0.0.1', plain),
          await io.bind(0, '127.0.0.1', secure),
        ];
        for (HttpServer server in servers) {
          addTearDown(() => server.close(force: true));
          server.listen((HttpRequest req) {
            req.response
              ..write(io.scheme(req))
              ..close();
          });
        }
        HttpClient client = HttpClient()
          ..badCertificateCallback = (X509Certificate cert, String h, int p) =>
              trusted(cert);
        addTearDown(() => client.close(force: true));
        List<String> got = <String>[];
        for ((String, HttpServer) one in <(String, HttpServer)>[
          ('http', servers[0]),
          ('https', servers[1]),
        ]) {
          HttpClientResponse res = await (await client.getUrl(
            Uri.parse('${one.$1}://127.0.0.1:${one.$2.port}/'),
          )).close();
          got.add(await res.transform(SystemEncoding().decoder).join());
        }
        expect(got, <String>['http', 'https']);
      });

      test('a bad certificate file stops the start', () async {
        Dox().initialize(
          _config(
            tls: TlsOptions(
              certificatePath: '${dir.path}/missing.pem',
              keyPath: '${dir.path}/missing.pem',
            ),
          ),
        );
        await expectLater(
          DoxServer().checkCertificate(server: BuiltInServer.ioHttpServer),
          throwsA(anyOf(isA<TlsException>(), isA<FileSystemException>())),
        );
      });
    });
  });
}
