import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

import '../utils/test_app_key.dart';

int runs = 0;

class OpenVerifier implements WebhookVerifier {
  const OpenVerifier();

  @override
  bool verify(DoxRequest req, Uint8List body) => true;
}

class TestRouter extends Router {
  @override
  void register() {
    Route.webhook(
      '/hook',
      (WebhookEvent event) {
        runs++;
      },
      verifier: const OpenVerifier(),
      eventIdHeader: 'X-Event-Id',
    );
  }
}

void main() {
  test('AppConfig.maxBodySize under the limit of the route wins', () async {
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        maxBodySize: 1000,
        routers: <Router>[TestRouter()],
        cache: const CacheConfig(
          defaultStore: 'memory',
          stores: <String, Map<String, dynamic>>{
            'memory': <String, dynamic>{'driver': 'memory'},
          },
        ),
      ),
    );
    await Dox().startProviders();
    // dart:io has no limit of its own. The other servers stop such a body
    // before Dox gets it.
    HttpServer server = await DoxServer().listen(
      0,
      address: InternetAddress.loopbackIPv4,
      server: BuiltInServer.ioHttpServer,
    );
    DoxTestClient client = DoxTestClient(
      Uri.parse('http://127.0.0.1:${server.port}'),
    );
    addTearDown(client.close);

    // Dox reads JSON before the middleware, and text in the webhook check
    for (String type in <String>['application/json', 'text/plain']) {
      for (var (int length, int status) in <(int, int)>[
        (1000, 200),
        (1001, 413),
      ]) {
        runs = 0;
        TestResponse res = await client.post(
          '/hook',
          body: '"${'x' * (length - 2)}"',
          headers: <String, String>{
            'Content-Type': type,
            'X-Event-Id': '$type $length',
          },
        );
        res.expectStatus(status);
        expect(runs, status == 200 ? 1 : 0);
      }
    }
  });
}
