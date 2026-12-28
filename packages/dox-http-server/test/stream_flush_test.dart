// HEAD with a length and no body, and bufferOutput false, as relic and
// shelf use them.
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

  test('transfer-encoding chunked: a small body goes out chunked', () async {
    handler = (HttpRequest req) async {
      HttpResponse res = req.response;
      res.headers.chunkedTransferEncoding = false;
      res.headers.set(HttpHeaders.transferEncodingHeader, 'chunked');
      res.add(<int>[1, 2, 3, 4]);
      await res.close();
    };
    HttpClientResponse res = await (await client.getUrl(url('/'))).close();
    expect(res.headers.value(HttpHeaders.transferEncodingHeader), 'chunked');
    expect(res.contentLength, -1);
    expect(await res.expand((List<int> p) => p).toList(), <int>[1, 2, 3, 4]);
  });

  test('a small body with no ask for chunked keeps its length', () async {
    handler = (HttpRequest req) async {
      req.response.add(<int>[1, 2, 3, 4]);
      await req.response.close();
    };
    HttpClientResponse res = await (await client.getUrl(url('/'))).close();
    expect(res.contentLength, 4);
    await res.drain<void>();
  });

  test('connectionInfo is null once the connection is closed', () async {
    Completer<HttpRequest> got = Completer<HttpRequest>();
    handler = (HttpRequest req) async {
      expect(req.connectionInfo, isNotNull);
      req.response.persistentConnection = false;
      await req.response.close();
      got.complete(req);
    };
    HttpClientResponse res = await (await client.getUrl(url('/'))).close();
    await res.drain<void>();
    HttpRequest req = await got.future;
    for (int i = 0; i < 50 && req.connectionInfo != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(req.connectionInfo, isNull);
  });

  // Only Linux tells the server of a reset at once. HTTP/2 has no such
  // limit: see stream_client_left_test.dart of dox_core.
  String? skip = Platform.isLinux ? null : 'needs Linux';

  test(
    'the source fails after the client left: addStream has the '
    'error',
    skip: skip,
    () async {
      Completer<void> gate = Completer<void>();
      Stream<List<int>> source() async* {
        yield utf8.encode('first');
        await gate.future;
        throw StateError('source');
      }

      Completer<Object?> result = Completer<Object?>();
      handler = (HttpRequest req) async {
        HttpResponse res = req.response..bufferOutput = false;
        unawaited((res as DoxHttpResponse).gone.then((_) => gate.complete()));
        try {
          await res.addStream(source());
          result.complete();
        } catch (e) {
          result.complete(e);
        }
        await res.close();
      };
      await _getAndLeave(server.port);
      expect(
        await result.future.timeout(const Duration(seconds: 20)),
        isA<StateError>(),
      );
    },
  );

  test(
    'a cancel that fails after the client left gives its error',
    skip: skip,
    () async {
      Completer<Object?> result = Completer<Object?>();
      handler = (HttpRequest req) async {
        HttpResponse res = req.response..bufferOutput = false;
        StreamController<List<int>> source = StreamController<List<int>>(
          onCancel: () => throw StateError('cancel'),
        );
        source.add(utf8.encode('first'));
        try {
          await res.addStream(source.stream);
          result.complete();
        } catch (e) {
          result.complete(e);
        }
      };
      await _getAndLeave(server.port);
      expect(
        await result.future.timeout(const Duration(seconds: 20)),
        isA<StateError>(),
      );
    },
  );

  test(
    'a stream that starts after the client left is cancelled',
    skip: skip,
    () async {
      Completer<void> cancelled = Completer<void>();
      handler = (HttpRequest req) async {
        HttpResponse res = req.response..bufferOutput = false;
        res.write('first');
        await (res as DoxHttpResponse).gone;
        StreamController<List<int>> source = StreamController<List<int>>(
          onCancel: cancelled.complete,
        );
        await res.addStream(source.stream);
      };
      await _getAndLeave(server.port);
      await cancelled.future.timeout(const Duration(seconds: 20));
    },
  );
}

/// Gets the start of the answer, then resets the connection.
Future<void> _getAndLeave(int port) async {
  Socket socket = await Socket.connect('127.0.0.1', port);
  socket.setRawOption(
    RawSocketOption(
      1, // SOL_SOCKET
      13, // SO_LINGER
      Uint8List.view(Int32List.fromList(<int>[1, 0]).buffer),
    ),
  );
  Completer<void> got = Completer<void>();
  StringBuffer text = StringBuffer();
  socket.listen((Uint8List part) {
    text.write(latin1.decode(part));
    if ('$text'.contains('first') && !got.isCompleted) got.complete();
  }, onError: (Object _) {});
  socket.write('GET / HTTP/1.1\r\nHost: localhost\r\n\r\n');
  await got.future.timeout(const Duration(seconds: 20));
  socket.destroy();
}
