import 'dart:io';

import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late Uri base;
  List<String> seen = <String>[];

  void onRequest(
    String method,
    Uri url,
    Map<String, String> headers,
    DoxHttpClientResponseHead? res,
    Duration elapsed,
  ) {
    seen.add(
      '$method ${url.path} ${headers['x-a']} ${res?.statusCode} '
      '${res?.headers['x-b']}',
    );
  }

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((HttpRequest req) {
      req.response.statusCode = req.uri.path == '/missing' ? 404 : 200;
      req.response.headers.set('x-b', 'b');
      req.response.write('hi');
      req.response.close();
    });
    base = Uri.parse('http://127.0.0.1:${server.port}');
  });

  tearDownAll(() => server.close());

  setUp(seen.clear);
  tearDown(() => DoxHttpClient.requestListener = null);

  test('requestListener gets each request with its answer', () async {
    DoxHttpClient.requestListener = onRequest;
    DoxHttpClient client = DoxHttpClient();
    addTearDown(client.close);
    Map<String, String> a = <String, String>{'x-a': 'a'};
    expect((await client.get(base.resolve('/a'), headers: a)).statusCode, 200);
    expect((await client.post(base.resolve('/missing'))).statusCode, 404);
    DoxHttpClientStreamedResponse streamed = await client.sendStreamed(
      'GET',
      base.resolve('/s'),
      headers: a,
    );
    await streamed.body.drain<void>();
    expect(seen, <String>[
      'GET /a a 200 b',
      'POST /missing null 404 b',
      'GET /s a 200 b',
    ]);
  });

  test('a failed request gives a null answer', () async {
    DoxHttpClient.requestListener = onRequest;
    DoxHttpClient client = DoxHttpClient();
    addTearDown(client.close);
    ServerSocket closed = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    int port = closed.port;
    await closed.close();
    await expectLater(
      client.get(Uri.parse('http://127.0.0.1:$port/x')),
      throwsA(isA<DoxHttpClientException>()),
    );
    expect(seen, <String>['GET /x null null null']);
  });

  test('a throwing listener does not fail the request', () async {
    DoxHttpClient.requestListener = (
      String m,
      Uri u,
      Map<String, String> h,
      DoxHttpClientResponseHead? r,
      Duration d,
    ) => throw StateError('listener');
    DoxHttpClient client = DoxHttpClient();
    addTearDown(client.close);
    expect((await client.get(base.resolve('/a'))).statusCode, 200);
  });
}
