import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:test/test.dart';

import '../utils/free_port.dart';
import '../utils/test_app_key.dart';
import 'https_test.dart' show makeCertificate, trustedFor;
import '../utils/backend.dart';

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
  String? problem = makeCertificate(made, 1) ?? makeCertificate(made, 2);

  tearDownAll(() => made.deleteSync(recursive: true));

  // a CI runner must not pass with the group skipped
  if (problem != null && Platform.environment['CI'] != null) {
    test('openssl makes the test certificate', () {
      fail('openssl can not make the test certificate: $problem');
    });
  }

  group(
    'AppConfig.ports',
    skip:
        skipOnDartIo('tls and http2 are set on the server in the binder') ??
        (problem == null
            ? null
            : 'openssl can not make the test certificate: $problem'),
    () {
      late int plain;
      late int secureH2;
      late int secureH1;
      late int plainH2;

      /// TLS with the files of [secureH2], but HTTP/1.1 only
      late int secureSame;
      late HttpClient client;
      TlsOptions tls = TlsOptions(
        certificatePath: '${made.path}/cert1.pem',
        keyPath: '${made.path}/key1.pem',
      );

      // the HTTP/1.1 TLS port has its own files (a copy of certificate 1)
      TlsOptions tlsB = TlsOptions(
        certificatePath: '${made.path}/certB.pem',
        keyPath: '${made.path}/keyB.pem',
      );

      setUpAll(() async {
        File('${made.path}/cert1.pem').copySync(tlsB.certificatePath);
        File('${made.path}/key1.pem').copySync(tlsB.keyPath);
        plain = await freePort();
        secureH2 = await freePort();
        secureH1 = await freePort();
        plainH2 = await freePort();
        secureSame = await freePort();
        Dox().initialize(
          AppConfig(
            appKey: testAppKey,
            serverPort: plain,
            totalIsolate: 2,
            routers: <Router>[PortsRouter()],
            trustedProxies: const <String>['127.0.0.1', '::1'],
            ports: <PortConfig>[
              PortConfig(secureH2, http2: true, tls: tls),
              PortConfig(secureH1, tls: tlsB),
              PortConfig(plainH2, http2: true),
              PortConfig(secureSame, tls: tls),
            ],
          ),
        );
        await Dox().startServer(server: testServer);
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
        String path, {
        String? forwardedProto,
      }) async {
        HttpClientRequest req = await client.getUrl(
          Uri.parse('$scheme://localhost:$port$path'),
        );
        if (forwardedProto != null) {
          req.headers.set('x-forwarded-proto', forwardedProto);
        }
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

      test('a trusted proxy: its word, else the scheme of the port', () async {
        // the client (127.0.0.1) is in trustedProxies
        expect(
          (await get('https', secureH1, '/isolate')).$1,
          endsWith(':https'),
        );
        expect(
          (await get('https', secureH1, '/isolate', forwardedProto: 'http')).$1,
          endsWith(':http'),
        );
        expect((await get('http', plain, '/isolate')).$1, endsWith(':http'));
        expect(
          (await get('http', plain, '/isolate', forwardedProto: 'https')).$1,
          endsWith(':https'),
        );
      });

      test(
        'reloadCertificate: each TLS port, a bad file changes none',
        () async {
          /// the name of the certificate that a new connection on [port] gets
          Future<String> nameOn(int port) async {
            SecureSocket socket = await SecureSocket.connect(
              'localhost',
              port,
              onBadCertificate: (X509Certificate c) => trustedFor(c, '', port),
            );
            String subject = socket.peerCertificate!.subject;
            socket.destroy();
            return subject;
          }

          // the main port is plain: it works, and nothing changed yet
          await Dox().server.reloadCertificate();
          expect(await nameOn(secureH2), contains('dox test 1'));

          // new files for the first TLS port, a bad file for the second
          File('${made.path}/cert2.pem').copySync(tls.certificatePath);
          File('${made.path}/key2.pem').copySync(tls.keyPath);
          File(tlsB.certificatePath).writeAsStringSync('junk');
          await expectLater(
            Dox().server.reloadCertificate(),
            throwsA(isA<TlsException>()),
          );
          expect(await nameOn(secureH2), contains('dox test 1'));
          expect(await nameOn(secureH1), contains('dox test 1'));

          // good files for the two: each port gets the new certificate
          File('${made.path}/cert2.pem').copySync(tlsB.certificatePath);
          File('${made.path}/key2.pem').copySync(tlsB.keyPath);
          await Dox().server.reloadCertificate();
          for (int i = 0; i < 10; i++) {
            // new connections: on Linux both isolates answer
            expect(await nameOn(secureH2), contains('dox test 2'));
            expect(await nameOn(secureH1), contains('dox test 2'));
            // same files as secureH2: one reload is for the two ports
            expect(await nameOn(secureSame), contains('dox test 2'));
          }
          // each port kept its own http2
          List<String> offer = <String>['h2', 'http/1.1'];
          expect(await alpn(secureH2, offer), 'h2');
          expect(await alpn(secureSame, offer), 'http/1.1');
        },
      );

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
              server: testServer,
            ),
            throwsArgumentError,
          );
        }
        await expectLater(
          Dox().server.listen(
            free,
            additionalPorts: <int>[other],
            ports: <PortConfig>[PortConfig(other, tls: tls)],
            server: testServer,
          ),
          throwsArgumentError,
        );

        // with `ports`, also a port that is two times in the other lists
        await expectLater(
          Dox().server.listen(
            free,
            additionalPorts: <int>[free],
            ports: <PortConfig>[PortConfig(other)],
            server: testServer,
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

  test('2 isolates, a port listed two times: one error, no isolate', () async {
    int port = await freePort();
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        serverPort: port,
        totalIsolate: 2,
        ports: <PortConfig>[PortConfig(port)],
      ),
    );
    await expectLater(
      Dox().startServer(server: testServer),
      throwsArgumentError,
    );
    expect(DoxIsolate().isolates, isEmpty);

    /// nothing was bound
    ServerSocket again = await ServerSocket.bind(InternetAddress.anyIPv6, port);
    await again.close();
  });

  test(
    'a bad certificate of a port stops the start',
    skip: skipOnDartIo('tls and http2 are set on the server in the binder'),
    () async {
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
      await expectLater(
        Dox().startServer(server: testServer),
        throwsA(isA<TlsException>()),
      );
    },
  );
}
