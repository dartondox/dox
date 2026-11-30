import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:test/test.dart';

import '../utils/free_port.dart';
import '../utils/test_app_key.dart';
import 'https_test.dart' show makeCertificate, trustedFor;

// top-level handlers: they go to the other isolate
String portInfo(DoxRequest req) {
  return '${req.scheme()} ${req.protocolVersion} ${req.fullUrl()}';
}

String portSession(DoxRequest req) {
  req.session.put('name', 'dox');
  return req.scheme();
}

String portIsolate(DoxRequest req) => '${Dox().isolateId}:${req.scheme()}';

class PortsRouter extends Router {
  @override
  void register() {
    Route.get('/info', portInfo);
    Route.get('/session', <dynamic>[const SessionMiddleware(), portSession]);
    Route.get('/isolate', portIsolate);
  }
}

/// `AppConfig.ports`: one app with a plain main port, a TLS port with
/// HTTP/2, a TLS port with HTTP/1.1 only and a plain port with h2c.
void main() {
  Directory made = Directory.systemTemp.createTempSync('dox_core_ports_certs_');
  String? problem = makeCertificate(made, 1);

  tearDownAll(() => made.deleteSync(recursive: true));

  // a CI runner must not pass with the group skipped
  if (problem != null && Platform.environment['CI'] != null) {
    test('openssl makes the test certificate', () {
      fail('openssl can not make the test certificate: $problem');
    });
  }

  group(
    'AppConfig.ports',
    skip: problem == null
        ? null
        : 'openssl can not make the test certificate: $problem',
    () {
      late int plain;
      late int secureH2;
      late int secureH1;
      late int plainH2;
      late HttpClient client;
      TlsOptions tls = TlsOptions(
        certificatePath: '${made.path}/cert1.pem',
        keyPath: '${made.path}/key1.pem',
      );

      setUpAll(() async {
        plain = await freePort();
        secureH2 = await freePort();
        secureH1 = await freePort();
        plainH2 = await freePort();
        Dox().initialize(
          AppConfig(
            appKey: testAppKey,
            serverPort: plain,
            totalIsolate: 2,
            routers: <Router>[PortsRouter()],
            ports: <PortConfig>[
              PortConfig(secureH2, http2: true, tls: tls),
              PortConfig(secureH1, tls: tls),
              PortConfig(plainH2, http2: true),
            ],
          ),
        );
        await Dox().startServer();
      });

      setUp(() {
        client = HttpClient()..badCertificateCallback = trustedFor;
      });

      tearDown(() => client.close(force: true));

      tearDownAll(() async {
        DoxIsolate().killAll();
        await Dox().server.close(force: true);
      });

      Future<(String, String?)> get(
        String scheme,
        int port,
        String path,
      ) async {
        HttpClientRequest req = await client.getUrl(
          Uri.parse('$scheme://localhost:$port$path'),
        );
        HttpClientResponse res = await req.close();
        String body = await utf8.decodeStream(res);
        return (body, res.headers.value('set-cookie'));
      }

      /// the protocol that the TLS handshake picks on [port]
      Future<String?> alpn(int port, List<String> offer) async {
        SecureSocket socket = await SecureSocket.connect(
          'localhost',
          port,
          onBadCertificate: (X509Certificate c) => trustedFor(c, '', port),
          supportedProtocols: offer,
        );
        String? picked = socket.selectedProtocol;
        socket.destroy();
        return picked;
      }

      test('the scheme is the one of the port', () async {
        expect((await get('http', plain, '/info')).$1, startsWith('http 1.1 '));
        expect(
          (await get('https', secureH2, '/info')).$1,
          'https 1.1 https://localhost:$secureH2/info',
        );
        expect(
          (await get('https', secureH1, '/info')).$1,
          'https 1.1 https://localhost:$secureH1/info',
        );
        expect(
          (await get('http', plainH2, '/info')).$1,
          'http 1.1 http://localhost:$plainH2/info',
        );
      });

      test('every isolate gives the scheme of the port', () async {
        Set<String> onPlain = <String>{};
        Set<String> onSecure = <String>{};
        for (int i = 0; i < 30; i++) {
          // a new connection each time, so both isolates answer
          client.close(force: true);
          client = HttpClient()..badCertificateCallback = trustedFor;
          onPlain.add((await get('http', plain, '/isolate')).$1);
          onSecure.add((await get('https', secureH2, '/isolate')).$1);
        }
        expect(onPlain.every((String s) => s.endsWith(':http')), true);
        expect(onSecure.every((String s) => s.endsWith(':https')), true);
        // Linux spreads new connections over the isolates (SO_REUSEPORT)
        if (Platform.isLinux) {
          expect(onSecure.length, greaterThan(1), reason: 'by $onSecure');
        }
      });

      test('the session cookie is Secure only on a TLS port', () async {
        String? onPlain = (await get('http', plain, '/session')).$2;
        expect(onPlain, contains('dox_session='));
        expect(onPlain, isNot(contains('Secure')));
        String? onSecure = (await get('https', secureH1, '/session')).$2;
        expect(onSecure, contains('; Secure'));
      });

      test('each TLS port has its own http2', () async {
        List<String> offer = <String>['h2', 'http/1.1'];
        expect(await alpn(secureH2, offer), 'h2');
        expect(await alpn(secureH1, offer), 'http/1.1');
      });

      test('a plain port is not TLS, a TLS port is not plain', () async {
        await expectLater(
          alpn(plain, <String>['http/1.1']),
          throwsA(isA<Object>()),
        );
        await expectLater(
          get('http', secureH1, '/info'),
          throwsA(isA<Object>()),
        );
      });

      test('h2c works on a plain port with http2 only', () async {
        // the HTTP/2 preface with prior knowledge: a server with http2
        // answers with a SETTINGS frame (type 4), else with HTTP/1.1 400
        Future<List<int>> preface(int port) async {
          Socket socket = await Socket.connect('localhost', port);
          socket.add(ascii.encode('PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'));
          socket.add(<int>[0, 0, 0, 4, 0, 0, 0, 0, 0]);
          await socket.flush();
          List<int> first = await socket.first.timeout(
            const Duration(seconds: 10),
          );
          socket.destroy();
          return first;
        }

        expect((await preface(plainH2))[3], 4);
        expect(ascii.decode(await preface(plain)), startsWith('HTTP/1.1 '));
      });

      test('reloadCertificate works with a plain main port', () async {
        await Dox().server.reloadCertificate();
        expect(await alpn(secureH1, <String>['http/1.1']), 'http/1.1');
      });

      test('a port that is listed two times stops the start', () async {
        int free = await freePort();
        int other = await freePort();
        for (List<int> ports in <List<int>>[
          <int>[free],
          <int>[other, other],
        ]) {
          await expectLater(
            Dox().server.listen(
              free,
              ports: <PortConfig>[for (int p in ports) PortConfig(p)],
            ),
            throwsArgumentError,
          );
        }
        await expectLater(
          Dox().server.listen(
            free,
            additionalPorts: <int>[other],
            ports: <PortConfig>[PortConfig(other, tls: tls)],
          ),
          throwsArgumentError,
        );

        /// nothing was bound
        ServerSocket again = await ServerSocket.bind(
          InternetAddress.anyIPv6,
          free,
        );
        await again.close();
      });
    },
  );

  test('a bad certificate of a port stops the start', () async {
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        ports: <PortConfig>[
          PortConfig(
            0,
            tls: TlsOptions(
              certificatePath: '${made.path}/none.pem',
              keyPath: '${made.path}/none.pem',
            ),
          ),
        ],
      ),
    );
    await expectLater(Dox().startServer(), throwsA(isA<TlsException>()));
  });
}
