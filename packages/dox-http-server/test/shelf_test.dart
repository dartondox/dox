// shelf runs on DoxHttpServer through shelf_io.serveRequests.
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

Future<Response> _handler(Request r) async {
  if (r.method == 'POST') return Response.ok(await r.readAsString());
  if (r.url.path == 'stream') {
    return Response.ok(
      Stream<List<int>>.fromIterable(<List<int>>[
        utf8.encode('a'),
        utf8.encode('b'),
      ]),
    );
  }
  return Response.ok(
    '${r.method} ${r.url} ${r.headers['x-a']}',
    headers: <String, String>{'x-b': '1'},
  );
}

void main() {
  late DoxHttpServer server;
  late HttpClient client;
  late String base;

  setUp(() async {
    server = await DoxHttpServer.bind(0, address: '127.0.0.1');
    shelf_io.serveRequests(server, _handler);
    client = HttpClient();
    base = 'http://127.0.0.1:${server.port}';
  });

  tearDown(() async {
    client.close(force: true);
    await server.close(force: true);
  });

  test('request.hijack: shelf takes the raw socket', () async {
    await server.close(force: true);
    server = await DoxHttpServer.bind(0, address: '127.0.0.1');
    shelf_io.serveRequests(server, (Request r) {
      r.hijack((StreamChannel<List<int>> channel) {
        channel.sink.add(utf8.encode('HTTP/1.1 200 OK\r\n\r\nraw'));
        channel.sink.close();
      });
    });
    Socket s = await Socket.connect('127.0.0.1', server.port);
    s.write('GET / HTTP/1.1\r\nHost: a\r\n\r\n');
    String out = await s.cast<List<int>>().transform(latin1.decoder).join();
    expect(out, 'HTTP/1.1 200 OK\r\n\r\nraw');
    s.destroy();
  });

  test('content-length like dart:io: lists, add, bad values', () {
    DoxHttpHeaders h = DoxHttpHeaders.response(DoxHttpHeaders.empty());
    h.set('content-length', <String>['12']);
    expect(h.contentLength, 12);
    h.add('content-length', <String>[]);
    expect(h.contentLength, 12);
    h.add('content-length', <Object>['3', 4]);
    expect(h.contentLength, 4);
    h.set('content-length', <String>[]);
    expect(h.contentLength, -1);
    h.set('content-length', 7);
    for (Object bad in <Object>['+5', ' 5', '0x10', 'abc', '', -1]) {
      expect(() => h.set('content-length', bad), throwsA(isA<HttpException>()));
    }
    expect(
      () => h.set('content-length', <String?>['1', null]),
      throwsA(isA<HttpException>()),
    );
    expect(h.contentLength, 7);
  });

  test('a GET gets the url, headers and a fixed-length body', () async {
    HttpClientRequest q = await client.getUrl(Uri.parse('$base/hi?x=1'));
    q.headers.set('x-a', 'A');
    HttpClientResponse s = await q.close();
    expect(s.statusCode, 200);
    expect(s.headers.value('x-b'), '1');
    expect(s.contentLength, 12);
    expect(await utf8.decodeStream(s), 'GET hi?x=1 A');
  });

  test('a POST body reaches the handler', () async {
    HttpClientRequest q = await client.postUrl(Uri.parse('$base/p'));
    q.write('body!');
    HttpClientResponse s = await q.close();
    expect(await utf8.decodeStream(s), 'body!');
  });

  test('a streamed response arrives whole', () async {
    HttpClientResponse s = await (await client.getUrl(
      Uri.parse('$base/stream'),
    )).close();
    expect(await utf8.decodeStream(s), 'ab');
  });
}
