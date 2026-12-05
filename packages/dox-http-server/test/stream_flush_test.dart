// HEAD with a length and no body, and bufferOutput false, as relic and
// shelf use them.
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

void main() {
  late DoxHttpServer server;
  late HttpClient client;
  late Future<void> Function(HttpRequest req) handler;

  setUp(() async {
    server = await DoxHttpServer.bind(0, address: '127.0.0.1');
    server.listen((HttpRequest req) => handler(req));
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await server.close(force: true);
  });

  Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  test(
    'a HEAD with a length and an empty stream keeps the connection',
    () async {
      handler = (HttpRequest req) async {
        HttpResponse res = req.response;
        if (req.method == 'HEAD') {
          res.contentLength = 5;
          await res.addStream(const Stream<List<int>>.empty());
          await res.flush();
        } else {
          res.write('hello');
        }
        await res.close();
      };
      HttpClientResponse head = await (await client.headUrl(url('/'))).close();
      expect(head.statusCode, 200);
      expect(head.contentLength, 5);
      await head.drain<void>();
      HttpClientResponse get = await (await client.getUrl(url('/'))).close();
      expect(await utf8.decodeStream(get), 'hello');
    },
  );

  test(
    'bufferOutput false sends each part before the next is written',
    () async {
      Completer<void> gotFirst = Completer<void>();
      handler = (HttpRequest req) async {
        HttpResponse res = req.response..bufferOutput = false;
        res.add(utf8.encode('a'));
        await gotFirst.future;
        res.add(utf8.encode('b'));
        await res.close();
      };
      HttpClientResponse res = await (await client.getUrl(url('/'))).close();
      StringBuffer body = StringBuffer();
      await for (List<int> part in res) {
        body.write(utf8.decode(part));
        if (!gotFirst.isCompleted) gotFirst.complete();
      }
      expect(body.toString(), 'ab');
    },
  );

  test('bufferOutput false with addStream sends each part', () async {
    Completer<void> gotFirst = Completer<void>();
    handler = (HttpRequest req) async {
      HttpResponse res = req.response..bufferOutput = false;
      Stream<List<int>> parts() async* {
        yield utf8.encode('a');
        await gotFirst.future;
        yield utf8.encode('b');
      }

      await res.addStream(parts());
      await res.close();
    };
    HttpClientResponse res = await (await client.getUrl(url('/'))).close();
    StringBuffer body = StringBuffer();
    await for (List<int> part in res) {
      body.write(utf8.decode(part));
      if (!gotFirst.isCompleted) gotFirst.complete();
    }
    expect(body.toString(), 'ab');
  });
}
