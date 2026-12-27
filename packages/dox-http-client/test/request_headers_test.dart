import 'dart:io';

import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late Uri base;
  List<String> got = <String>[];

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((HttpRequest req) async {
      got.add(
        '${req.uri.path} ${req.headers.value('x-a')} ${req.headers.value('x-added')}',
      );
      await req.response.close();
    });
    base = Uri.parse('http://127.0.0.1:${server.port}');
  });

  tearDownAll(() => server.close());

  setUp(got.clear);
  tearDown(() {
    DoxHttpClient.requestHeaders = null;
    DoxHttpClient.requestListener = null;
  });

  Map<String, String>? addOne(
    String method,
    Uri url,
    Map<String, String>? headers,
  ) {
    if (url.path == '/keep') return null;
    return <String, String>{...?headers, 'x-added': '$method ${url.path}'};
  }

  test('requestHeaders gives the headers that are sent', () async {
    DoxHttpClient.requestHeaders = addOne;
    List<String> told = <String>[];
    DoxHttpClient.requestListener =
        (
          String method,
          Uri url,
          Map<String, String> headers,
          DoxHttpClientResponseHead? res,
          Duration elapsed,
        ) {
          told.add('${url.path} ${headers['x-added']}');
        };
    DoxHttpClient client = DoxHttpClient();
    addTearDown(client.close);
    Map<String, String> mine = <String, String>{'x-a': 'a'};
    await client.get(base.resolve('/a'), headers: mine);
    await client.post(base.resolve('/b'));
    await client.get(base.resolve('/keep'), headers: mine);
    DoxHttpClientStreamedResponse streamed = await client.sendStreamed(
      'GET',
      base.resolve('/s'),
    );
    await streamed.body.drain<void>();
    expect(got, <String>[
      '/a a GET /a',
      '/b null POST /b',
      '/keep a null',
      '/s null GET /s',
    ]);
    expect(told, <String>[
      '/a GET /a',
      '/b POST /b',
      '/keep null',
      '/s GET /s',
    ]);
    expect(mine, <String, String>{'x-a': 'a'}, reason: 'the map of the caller');
  });

  test('a throwing requestHeaders sends the headers of the caller', () async {
    DoxHttpClient.requestHeaders = (String m, Uri u, Map<String, String>? h) =>
        throw StateError('hook');
    DoxHttpClient client = DoxHttpClient();
    addTearDown(client.close);
    DoxHttpClientResponse res = await client.get(
      base.resolve('/t'),
      headers: <String, String>{'x-a': 'a'},
    );
    expect(res.statusCode, 200);
    expect(got, <String>['/t a null']);
  });
}
