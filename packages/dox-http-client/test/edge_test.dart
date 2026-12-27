import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

/// The edge cases, with servers that write their bytes to a plain socket.

const String hello =
    'HTTP/1.1 200 OK\r\nContent-Length: 5\r\nX-A: 1\r\n\r\n'
    'hello';

/// One connection of a [RawServer].
class Peer {
  Peer(this.socket, this.number) {
    socket.done.ignore();
    _sub = socket.listen(
      (Uint8List data) {
        _bytes.add(data);
        _wake();
      },
      onError: (Object _) => _end(),
      onDone: _end,
    );
  }

  final Socket socket;

  /// the first connection of the server is 0
  final int number;
  late final StreamSubscription<Uint8List> _sub;
  final BytesBuilder _bytes = BytesBuilder();
  Completer<void> _more = Completer<void>();

  /// the client closed the connection
  final Completer<void> ended = Completer<void>();

  void _wake() {
    _more.complete();
    _more = Completer<void>();
  }

  void _end() {
    if (!ended.isCompleted) ended.complete();
    _wake();
  }

  void pause() => _sub.pause();
  void resume() => _sub.resume();

  /// [count] bytes, or null when the client closed before.
  Future<Uint8List?> take(int count) async {
    while (_bytes.length < count) {
      if (ended.isCompleted) return null;
      await _more.future;
    }
    Uint8List all = _bytes.takeBytes();
    _bytes.add(Uint8List.sublistView(all, count));
    return Uint8List.sublistView(all, 0, count);
  }

  /// The head of the next request, or null when the client closed.
  Future<String?> head() async {
    while (true) {
      String text = latin1.decode(_bytes.toBytes());
      int end = text.indexOf('\r\n\r\n');
      if (end >= 0) {
        await take(end + 4);
        return text.substring(0, end + 4);
      }
      if (ended.isCompleted) return null;
      await _more.future;
    }
  }

  void write(String text) => socket.add(latin1.encode(text));

  /// Writes [text] and lets it go out alone.
  Future<void> part(String text) async {
    write(text);
    await wait(10);
  }
}

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

/// Gives each connection to a function.
class RawServer {
  RawServer(this._socket, Future<void> Function(Peer peer) serve) {
    _socket.listen((Socket socket) {
      Peer peer = Peer(socket, peers.length);
      peers.add(peer);
      serve(peer).ignore();
    });
  }

  static Future<RawServer> start(
    Future<void> Function(Peer peer) serve, {
    InternetAddress? on,
  }) async {
    RawServer server = RawServer(
      await ServerSocket.bind(on ?? InternetAddress.loopbackIPv4, 0),
      serve,
    );
    addTearDown(server.close);
    return server;
  }

  /// Answers each request with [answer].
  static Future<RawServer> always(String answer) {
    return start((Peer peer) async {
      while (await peer.head() != null) {
        peer.write(answer);
      }
    });
  }

  final ServerSocket _socket;
  final List<Peer> peers = <Peer>[];

  int get port => _socket.port;
  int get count => peers.length;
  Uri get url => Uri.parse('http://127.0.0.1:$port/');

  Future<void> close() async {
    await _socket.close();
    for (Peer peer in peers) {
      peer.socket.destroy();
    }
  }
}

Matcher failsWith(DoxHttpFailure failure) => throwsA(
  isA<DoxHttpClientException>().having(
    (DoxHttpClientException e) => e.failure,
    'failure',
    failure,
  ),
);

Uint8List pattern(int start, int length) {
  Uint8List bytes = Uint8List(length);
  for (int i = 0; i < length; i++) {
    bytes[i] = (start + i) % 251;
  }
  return bytes;
}

bool isPattern(Uint8List bytes) {
  for (int i = 0; i < bytes.length; i++) {
    if (bytes[i] != i % 251) return false;
  }
  return true;
}

Future<Uint8List> collect(Stream<List<int>> stream) async {
  BytesBuilder bytes = BytesBuilder(copy: false);
  await stream.forEach(bytes.add);
  return bytes.takeBytes();
}

void main() {
  late DoxHttpClient client;

  setUp(() => client = DoxHttpClient(timeout: const Duration(seconds: 10)));
  tearDown(() => client.close());

  DoxHttpClient make({
    int maxConnectionsPerHost = 0,
    int maxResponseSize = 0,
    Duration idleTimeout = const Duration(seconds: 15),
    List<InternetAddress>? addresses,
  }) {
    DoxHttpClient made = DoxHttpClient(
      timeout: const Duration(seconds: 10),
      maxConnectionsPerHost: maxConnectionsPerHost,
      maxResponseSize: maxResponseSize,
      idleTimeout: idleTimeout,
      lookup: addresses == null ? null : (String _) async => addresses,
    );
    addTearDown(made.close);
    return made;
  }

  group('a kept connection', () {
    test('that the server closed is not used again', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        peer.write(hello);
        await peer.socket.flush();
        peer.socket.destroy();
      });
      expect((await client.get(server.url)).body, 'hello');
      await wait(50);
      // also a request that must not go out again
      expect((await client.post(server.url)).body, 'hello');
      expect(server.count, 2);
    });

    test('that closed while the isolate was busy is not used', () async {
      // the engine did not look at the socket before the next request
      ReceivePort port = ReceivePort();
      Isolate server = await Isolate.spawn(_closingServer, port.sendPort);
      addTearDown(server.kill);
      Uri url = Uri.parse('http://127.0.0.1:${await port.first}/');
      for (int i = 0; i < 3; i++) {
        expect((await client.post(url)).body, 'hello');
        sleep(const Duration(milliseconds: 100));
      }
    });

    test('that closes on the request sends a GET again, once', () async {
      // the first connection reads the second request and closes
      RawServer server = await RawServer.start((Peer peer) async {
        while (await peer.head() != null) {
          peer.write(hello);
          if (peer.number > 0) continue;
          await peer.head();
          return peer.socket.destroy();
        }
      });
      expect((await client.get(server.url)).statusCode, 200);
      expect((await client.get(server.url)).statusCode, 200);
      expect(server.count, 2);
    });

    test('that closes on the request does not send a POST again', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        peer.write(hello);
        await peer.head();
        peer.socket.destroy();
      });
      expect((await client.get(server.url)).statusCode, 200);
      await expectLater(
        client.post(server.url),
        failsWith(DoxHttpFailure.connectionClosed),
      );
      expect(server.count, 1);
      // nor an upload
      expect((await client.get(server.url)).statusCode, 200);
      await expectLater(
        client.sendStreamed(
          'PUT',
          server.url,
          body: Stream<List<int>>.value(<int>[1]),
          contentLength: 1,
        ),
        failsWith(DoxHttpFailure.connectionClosed),
      );
      expect(server.count, 2);
    });

    test('that closes after a part of an answer: not sent again', () async {
      for (String start in <String>[
        'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n',
        'HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\n',
        'HTTP/1.1 100 Continue\r\n\r\n',
        'H',
      ]) {
        RawServer server = await RawServer.start((Peer peer) async {
          await peer.head();
          peer.write(hello);
          await peer.head();
          await peer.part(start);
          peer.socket.destroy();
        });
        expect((await client.get(server.url)).statusCode, 200);
        await expectLater(
          client.get(server.url),
          failsWith(DoxHttpFailure.connectionClosed),
          reason: start,
        );
        expect(server.count, 1);
      }
    });

    test('with bytes nobody asked for is not used again', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        while (await peer.head() != null) {
          peer.write(hello);
          if (peer.number > 0) continue;
          await wait(10);
          peer.write('HTTP/1.1 500 Stray\r\nContent-Length: 5\r\n\r\nstray');
        }
      });
      expect((await client.get(server.url)).body, 'hello');
      await wait(60);
      expect((await client.get(server.url)).body, 'hello');
      expect(server.count, 2);
    });

    test('with bytes after its answer is not used again', () async {
      for (String answer in <String>[
        '${hello}HTTP/1.1 500 Stray\r\nContent-Length: 5\r\n\r\nstray',
        'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n'
            '5\r\nhello\r\n0\r\n\r\nX',
        // a length next to chunked is not to be trusted
        'HTTP/1.1 200 OK\r\nContent-Length: 3\r\n'
            'Transfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\n\r\n',
      ]) {
        RawServer server = await RawServer.always(answer);
        for (int i = 1; i <= 2; i++) {
          expect((await client.get(server.url)).body, 'hello');
          DoxHttpClientStreamedResponse res = await client.sendStreamed(
            'GET',
            server.url,
          );
          expect(utf8.decode(await collect(res.body)), 'hello');
          expect(server.count, i * 2, reason: answer);
        }
      }
    });
  });

  group('maxConnectionsPerHost', () {
    test('a request that waited still has its timeout', () async {
      RawServer server = await RawServer.start((Peer peer) async {});
      DoxHttpClient one = DoxHttpClient(maxConnectionsPerHost: 1);
      addTearDown(one.close);
      // the first request of a program can take longer than the timeout below
      await expectLater(
        one.get(server.url, timeout: const Duration(milliseconds: 50)),
        failsWith(DoxHttpFailure.timeout),
      );
      int before = server.count;
      Stopwatch watch = Stopwatch()..start();
      // the second one gets its connection when the first one is over
      await Future.wait(<Future<void>>[
        for (int ms in <int>[300, 900])
          expectLater(
            one
                .get(server.url, timeout: Duration(milliseconds: ms))
                .timeout(const Duration(seconds: 5)),
            failsWith(DoxHttpFailure.timeout),
          ),
      ]);
      expect(watch.elapsedMilliseconds, inInclusiveRange(890, 4000));
      expect(server.count, before + 2);
    });

    test('requests that time out together open no new one', () async {
      RawServer server = await RawServer.start((Peer peer) async {});
      DoxHttpClient one = make(maxConnectionsPerHost: 1);
      List<Future<void>> ends = <Future<void>>[
        for (int i = 0; i < 3; i++)
          expectLater(
            one.get(server.url, timeout: const Duration(milliseconds: 80)),
            failsWith(DoxHttpFailure.timeout),
          ),
      ];
      // the engine finds all of them late in one look
      sleep(const Duration(milliseconds: 200));
      await Future.wait(ends);
      await wait(30);
      expect(server.count, 1);
    });

    test('a request that waits can be aborted', () async {
      RawServer server = await RawServer.start((Peer peer) async {});
      DoxHttpClient one = make(maxConnectionsPerHost: 1);
      Completer<void> first = Completer<void>();
      Completer<void> second = Completer<void>();
      List<Future<void>> ends = <Future<void>>[
        for (Completer<void> abort in <Completer<void>>[first, second])
          expectLater(
            one.sendStreamed('GET', server.url, abort: abort.future),
            failsWith(DoxHttpFailure.aborted),
          ),
      ];
      await wait(50);
      second.complete();
      await wait(20);
      first.complete();
      await Future.wait(ends);
      await server.peers.single.ended.future;
      expect(server.count, 1);
    });

    test('a failed connection gives its place to the next request', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        if (peer.number.isOdd) peer.write(hello);
        await peer.socket.flush();
        peer.socket.destroy();
      });
      DoxHttpClient one = make(maxConnectionsPerHost: 1);
      List<Object> ends = await Future.wait(<Future<Object>>[
        for (int i = 0; i < 4; i++)
          one
              .get(server.url)
              .then<Object>(
                (DoxHttpClientResponse res) => res.body,
                onError: (Object error) =>
                    (error as DoxHttpClientException).failure,
              ),
      ]);
      expect(ends, <Object>[
        DoxHttpFailure.connectionClosed,
        'hello',
        DoxHttpFailure.connectionClosed,
        'hello',
      ]);
    });

    test('many requests wait, also for a port with no server', () async {
      RawServer server = await RawServer.always(hello);
      DoxHttpClient two = make(maxConnectionsPerHost: 2);
      List<DoxHttpClientResponse> all = await Future.wait(
        <Future<DoxHttpClientResponse>>[
          for (int i = 0; i < 1000; i++) two.get(server.url),
        ],
      );
      expect(all.every((DoxHttpClientResponse r) => r.body == 'hello'), isTrue);
      expect(server.count, 2);
      // not 2: Windows takes 2 s to refuse a connect
      DoxHttpClient many = make(maxConnectionsPerHost: 50);
      Uri dead = Uri.parse('http://127.0.0.1:${await _deadPort()}/');
      await Future.wait(<Future<void>>[
        for (int i = 0; i < 200; i++)
          expectLater(
            many.get(dead),
            failsWith(DoxHttpFailure.connectionFailed),
          ),
      ]);
    });
  });

  group('the answer', () {
    test('in parts keeps the connection', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        while (await peer.head() != null) {
          await peer.part('HTTP/1.1 100 Continue\r\n\r\nHTTP/1.');
          await peer.part('1 200 OK\r\nTransfer-Enc');
          await peer.part('oding: chunked\r\n\r\n3\r\nab');
          await peer.part('c\r\n');
          await peer.part('2\r\nde\r');
          await peer.part('\n0');
          await peer.part('\r\nTrailer: 1\r');
          await peer.part('\n\r\n');
        }
      });
      for (int i = 0; i < 2; i++) {
        expect((await client.get(server.url)).body, 'abcde');
        DoxHttpClientStreamedResponse res = await client.sendStreamed(
          'GET',
          server.url,
        );
        expect(res.header('transfer-encoding'), 'chunked');
        expect(utf8.decode(await collect(res.body)), 'abcde');
      }
      expect(server.count, 1);
    });

    test('byte by byte', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        while (await peer.head() != null) {
          for (int i = 0; i < hello.length; i++) {
            peer.write(hello[i]);
            await peer.socket.flush();
          }
        }
      });
      DoxHttpClientResponse res = await client.get(server.url);
      expect((res.body, res.header('x-a')), ('hello', '1'));
      await client.get(server.url);
      expect(server.count, 1);
    });

    test('ends with the connection', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        await peer.part('HTTP/1.1 200 OK\r\n\r\nto the ');
        peer.write('end');
        await peer.socket.close();
      });
      expect((await client.get(server.url)).body, 'to the end');
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        server.url,
      );
      expect(utf8.decode(await collect(res.body)), 'to the end');
      expect(server.count, 2);
    });

    test('that is cut, or is no HTTP, fails', () async {
      Map<String, DoxHttpFailure> cases = <String, DoxHttpFailure>{
        '': DoxHttpFailure.connectionClosed,
        'HTTP/1.1 20': DoxHttpFailure.connectionClosed,
        'HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nshort':
            DoxHttpFailure.connectionClosed,
        'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n':
            DoxHttpFailure.connectionClosed,
        'nonsense\r\n\r\n': DoxHttpFailure.badResponse,
        'HTTP/1.1 101 Switching Protocols\r\n\r\n': DoxHttpFailure.badResponse,
        'HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Length: 6\r\n\r\n'
                'hello!':
            DoxHttpFailure.badResponse,
        'HTTP/1.1 200 OK\r\nContent-Length : 5\r\n\r\nhello':
            DoxHttpFailure.badResponse,
        'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabcXX':
            DoxHttpFailure.badResponse,
        'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\nabc\r\n':
            DoxHttpFailure.badResponse,
        'HTTP/1.1 200 OK\r\n${'a: b\r\n' * 101}\r\n':
            DoxHttpFailure.badResponse,
        'HTTP/1.1 200 OK\r\na: ${'b' * 300000}': DoxHttpFailure.badResponse,
      };
      for (MapEntry<String, DoxHttpFailure> one in cases.entries) {
        RawServer server = await RawServer.start((Peer peer) async {
          await peer.head();
          peer.write(one.key);
          await peer.socket.close();
        });
        String reason = one.key.length > 200 ? 'long' : one.key;
        await expectLater(
          client.get(server.url),
          failsWith(one.value),
          reason: reason,
        );
        // the head comes first when it is good
        await expectLater(
          client
              .sendStreamed('GET', server.url)
              .then(
                (DoxHttpClientStreamedResponse res) => res.body.drain<void>(),
              ),
          failsWith(one.value),
          reason: reason,
        );
      }
    });

    test('to HEAD, and a 204, keep the connection', () async {
      RawServer server = await RawServer.always(
        'HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\n',
      );
      for (int i = 0; i < 2; i++) {
        DoxHttpClientResponse res = await client.head(server.url);
        expect((res.header('content-length'), res.body), ('5', ''));
        DoxHttpClientStreamedResponse part = await client.sendStreamed(
          'HEAD',
          server.url,
        );
        expect(await collect(part.body), isEmpty);
      }
      expect(server.count, 1);
      server = await RawServer.always(
        'HTTP/1.1 204 No Content\r\nTransfer-Encoding: chunked\r\n\r\n',
      );
      for (int i = 0; i < 2; i++) {
        expect((await client.get(server.url)).bodyBytes, isEmpty);
      }
      expect(server.count, 1);
    });

    test('over maxResponseSize stops the read early', () async {
      int written = 0;
      RawServer server = await RawServer.start((Peer peer) async {
        String head = (await peer.head())!;
        String framing = head.contains('/chunked')
            ? 'Transfer-Encoding: chunked\r\n'
            : head.contains('/length')
            ? 'Content-Length: ${64 << 20}\r\n'
            : '';
        peer.write('HTTP/1.1 200 OK\r\n$framing\r\n');
        written = 0;
        while (written < 64 << 20 && !peer.ended.isCompleted) {
          if (head.contains('/chunked')) peer.write('10000\r\n');
          peer.socket.add(Uint8List(65536));
          if (head.contains('/chunked')) peer.write('\r\n');
          await peer.socket.flush();
          written += 65536;
        }
      });
      DoxHttpClient small = make(maxResponseSize: 1 << 20);
      for (String kind in <String>['end', 'chunked', 'length']) {
        Uri url = server.url.resolve(kind);
        await expectLater(
          small.get(url),
          failsWith(DoxHttpFailure.responseTooBig),
        );
        await server.peers.last.ended.future;
        expect(written, lessThan(32 << 20), reason: kind);
        int got = 0;
        DoxHttpClientStreamedResponse res = await small.sendStreamed(
          'GET',
          url,
        );
        await expectLater(
          res.body.forEach((Uint8List part) => got += part.length),
          failsWith(DoxHttpFailure.responseTooBig),
        );
        expect(got, lessThanOrEqualTo(1 << 20));
      }
    });

    test('of 150 MB comes whole', () async {
      // over the first piece of memory for a body
      const int size = 150 << 20;
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        peer.write('HTTP/1.1 200 OK\r\nContent-Length: $size\r\n\r\n');
        for (int at = 0; at < size;) {
          int n = size - at < 251 << 10 ? size - at : 251 << 10;
          peer.socket.add(pattern(at, n));
          await peer.socket.flush();
          at += n;
        }
      });
      Uint8List body = (await client.get(server.url)).bodyBytes;
      expect(body.length, size);
      expect(isPattern(body), isTrue);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('of a chunked body of 5 MB comes whole', () async {
      const int size = 5 << 20;
      RawServer server = await RawServer.start((Peer peer) async {
        while (await peer.head() != null) {
          peer.write('HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n');
          int chunk = 1;
          for (int at = 0; at < size; chunk = chunk * 3 % 70001 + 1) {
            int n = size - at < chunk ? size - at : chunk;
            peer.write('${n.toRadixString(16)}\r\n');
            peer.socket.add(pattern(at, n));
            peer.write('\r\n');
            at += n;
          }
          peer.write('0\r\n\r\n');
        }
      });
      Uint8List body = (await client.get(server.url)).bodyBytes;
      expect((body.length, isPattern(body)), (size, true));
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        server.url,
      );
      body = await collect(res.body);
      expect((body.length, isPattern(body)), (size, true));
      expect(server.count, 1);
    });

    test('that says a huge length takes no huge memory', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        peer.write('HTTP/1.1 200 OK\r\nContent-Length: 4000000000\r\n\r\nx');
        await peer.socket.close();
      });
      int before = ProcessInfo.currentRss;
      await expectLater(
        client.get(server.url),
        failsWith(DoxHttpFailure.connectionClosed),
      );
      expect(ProcessInfo.currentRss - before, lessThan(500 << 20));
    });

    test('streamed, can be over 4 GiB', () async {
      const int length = 5000000000;
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        peer.write('HTTP/1.1 200 OK\r\nContent-Length: $length\r\n\r\n');
        peer.socket.add(Uint8List(1000));
      });
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        server.url,
      );
      expect(res.header('content-length'), '$length');
      int got = 0;
      await for (Uint8List part in res.body) {
        got += part.length;
        if (got == 1000) break;
      }
      // a whole one must fit in memory, and a limit is still a limit
      await expectLater(
        client.get(server.url),
        failsWith(DoxHttpFailure.responseTooBig),
      );
      res = await make(maxResponseSize: 500).sendStreamed('GET', server.url);
      await expectLater(
        res.body.drain<void>(),
        failsWith(DoxHttpFailure.responseTooBig),
      );
    });

    test('a paused listener leaves the socket alone', () async {
      const int size = 32 << 20;
      int written = 0;
      RawServer server = await RawServer.start((Peer peer) async {
        bool chunked = (await peer.head())!.contains('/chunked');
        peer.write(
          'HTTP/1.1 200 OK\r\n'
          '${chunked ? 'Transfer-Encoding: chunked\r\n' : ''}\r\n',
        );
        for (written = 0; written < size; written += 65536) {
          if (chunked) peer.write('10000\r\n');
          peer.socket.add(pattern(written, 65536));
          if (chunked) peer.write('\r\n');
          await peer.socket.flush();
        }
        if (chunked) peer.write('0\r\n\r\n');
        await peer.socket.close();
      });
      for (String kind in <String>['end', 'chunked']) {
        DoxHttpClientStreamedResponse res = await client.sendStreamed(
          'GET',
          server.url.resolve(kind),
        );
        BytesBuilder bytes = BytesBuilder(copy: false);
        Completer<void> done = Completer<void>();
        StreamSubscription<Uint8List> sub = res.body.listen(
          bytes.add,
          onDone: done.complete,
        );
        sub.pause();
        await wait(400);
        int before = written;
        expect(before, lessThan(size ~/ 2), reason: kind);
        await wait(150);
        expect(written, before);
        sub.resume();
        await done.future;
        Uint8List body = bytes.takeBytes();
        expect((body.length, isPattern(body)), (size, true));
      }
    });
  });

  group('before the whole request', () {
    test('an answer closes the connection', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        peer.pause();
        peer.write('HTTP/1.1 401 No\r\nContent-Length: 0\r\n\r\n');
      });
      DoxHttpClientResponse res = await client.post(
        server.url,
        bodyBytes: Uint8List(32 << 20),
      );
      expect(res.statusCode, 401);
      expect((await client.post(server.url)).statusCode, 401);
      expect(server.count, 2);
    });

    // On Linux, an answer that is in the socket when a write fails can still
    // be read. Other systems can drop it.
    test('an answer and a close is an answer', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        peer.write(
          'HTTP/1.1 413 Too Big\r\nContent-Length: 0\r\n'
          'Connection: close\r\n\r\n',
        );
        await peer.socket.flush();
        await peer.take(1 << 20);
        await wait(50);
        peer.socket.destroy();
      });
      DoxHttpClientResponse res = await client.post(
        server.url,
        bodyBytes: Uint8List(64 << 20),
      );
      expect(res.statusCode, 413);
    }, testOn: 'linux');
  });

  group('uploads', () {
    test('the timeout starts again with each part', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        if (await peer.take(40) != null) peer.write(hello);
      });
      Stream<List<int>> slow() async* {
        for (int i = 0; i < 4; i++) {
          await wait(200);
          yield pattern(0, 10);
        }
      }

      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'POST',
        server.url,
        body: slow(),
        contentLength: 40,
        timeout: const Duration(milliseconds: 500),
      );
      expect(utf8.decode(await collect(res.body)), 'hello');
      // an upload with no byte for the timeout fails
      StreamController<List<int>> stuck = StreamController<List<int>>();
      Stopwatch watch = Stopwatch()..start();
      await expectLater(
        client.sendStreamed(
          'POST',
          server.url,
          body: stuck.stream,
          contentLength: 40,
          timeout: const Duration(milliseconds: 200),
        ),
        failsWith(DoxHttpFailure.timeout),
      );
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(199));
      await stuck.close();
    });

    test('a source may use its buffer again', () async {
      const int count = 100;
      const int size = 20000;
      for (int? length in <int?>[count * size, null]) {
        Completer<Uint8List?> got = Completer<Uint8List?>();
        RawServer server = await RawServer.start((Peer peer) async {
          await peer.head();
          // the client can not send all at once
          peer.pause();
          await wait(200);
          peer.resume();
          int framing = length == null ? count * 8 + 5 : 0;
          got.complete(await peer.take(count * size + framing));
          peer.write(hello);
        });
        Uint8List buffer = Uint8List(size);
        StreamController<List<int>> source = StreamController<List<int>>(
          sync: true,
        );
        Future<DoxHttpClientStreamedResponse> answer = client.sendStreamed(
          'POST',
          server.url,
          body: source.stream,
          contentLength: length,
        );
        while (!source.hasListener) {
          await wait(1);
        }
        for (int i = 0; i < count; i++) {
          while (source.isPaused) {
            await wait(1);
          }
          buffer.fillRange(0, size, i);
          source.add(buffer);
        }
        await source.close();
        Uint8List body = (await got.future)!;
        for (int i = 0; i < count; i++) {
          int at = length == null ? i * (size + 8) : i * size;
          if (length == null) {
            expect(latin1.decode(body.sublist(at, at + 6)), '4e20\r\n');
            at += 6;
          }
          expect(
            body.sublist(at, at + size).every((int b) => b == i),
            isTrue,
            reason: 'part $i',
          );
        }
        await (await answer).body.drain<void>();
      }
    });

    test('a port with no server: the body is not read', () async {
      bool read = false;
      Stream<List<int>> body() async* {
        // a cancel of the body runs it up to here
        yield <int>[1];
        read = true;
      }

      await expectLater(
        client.sendStreamed(
          'POST',
          Uri.parse('http://127.0.0.1:${await _deadPort()}/'),
          body: body(),
          contentLength: 1,
        ),
        failsWith(DoxHttpFailure.connectionFailed),
      );
      expect(read, isFalse);
    });

    test('an abort closes the connection, late parts are dropped', () async {
      RawServer server = await RawServer.start((Peer peer) async {});
      StreamController<List<int>> source = StreamController<List<int>>();
      Completer<void> abort = Completer<void>();
      Future<void> end = expectLater(
        client.sendStreamed(
          'POST',
          server.url,
          body: source.stream,
          abort: abort.future,
        ),
        failsWith(DoxHttpFailure.aborted),
      );
      source.add(<int>[1, 2, 3]);
      await wait(50);
      abort.complete();
      await end;
      source.add(<int>[4]);
      await server.peers.single.ended.future;
      await source.close();
      expect(server.count, 1);
    });
  });

  group('addresses', () {
    test('an IPv6 address, two ports', () async {
      List<RawServer> servers;
      try {
        servers = <RawServer>[
          for (int i = 0; i < 2; i++)
            await RawServer.start((Peer peer) async {
              while (await peer.head() != null) {
                peer.write(hello);
              }
            }, on: InternetAddress.loopbackIPv6),
        ];
      } on SocketException {
        markTestSkipped('no IPv6 on this machine');
        return;
      }
      for (int i = 0; i < 6; i++) {
        Uri url = Uri.parse('http://[::1]:${servers[i % 2].port}/');
        expect((await client.get(url)).body, 'hello');
      }
      expect(servers.map((RawServer s) => s.count), <int>[1, 1]);
    });

    test('the first one that connects is the only one', () async {
      RawServer server = await RawServer.always(hello);
      DoxHttpClient mine = make(
        addresses: <InternetAddress>[
          InternetAddress.loopbackIPv4,
          InternetAddress.loopbackIPv4,
        ],
      );
      Uri url = Uri.parse('http://two.invalid:${server.port}/');
      expect((await mine.get(url)).body, 'hello');
      await wait(400);
      expect((await mine.get(url)).body, 'hello');
      expect(server.count, 1);
    });

    test('all of them refuse', () async {
      DoxHttpClient mine = make(
        addresses: <InternetAddress>[
          InternetAddress.loopbackIPv4,
          InternetAddress.loopbackIPv6,
          InternetAddress.loopbackIPv4,
        ],
      );
      Uri url = Uri.parse('http://dead.invalid:${await _deadPort()}/');
      for (int i = 0; i < 3; i++) {
        await expectLater(
          mine.get(url),
          failsWith(DoxHttpFailure.connectionFailed),
        );
      }
    });

    test('a connect that never ends has the timeout, and the abort', () async {
      // 192.0.2.0/24 has no route. Where it fails at once, that is the error.
      DoxHttpClient mine = make(
        addresses: <InternetAddress>[
          for (int i = 1; i < 5; i++) InternetAddress('192.0.2.$i'),
        ],
      );
      Uri url = Uri.parse('http://nowhere.invalid:9/');
      Stopwatch watch = Stopwatch()..start();
      await expectLater(
        mine.get(url, timeout: const Duration(milliseconds: 700)),
        throwsA(isA<DoxHttpClientException>()),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
      await expectLater(
        mine.sendStreamed('GET', url, abort: wait(400)),
        throwsA(isA<DoxHttpClientException>()),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });
  });

  group('code of the user in a listener', () {
    for (bool streamed in <bool>[false, true]) {
      String name = streamed ? 'a streamed' : 'a whole';
      test('close() in the middle of the end of $name answer', () async {
        RawServer server = await RawServer.start((Peer peer) async {
          while (await peer.head() != null) {
            await wait(50);
            peer.write(hello);
          }
        });
        DoxHttpClient one = DoxHttpClient(maxConnectionsPerHost: 1);
        addTearDown(one.close);
        Future<String> first = streamed
            ? one.sendStreamed('GET', server.url).then((
                DoxHttpClientStreamedResponse res,
              ) async {
                return latin1.decode(await collect(res.body));
              })
            : one.get(server.url).then((DoxHttpClientResponse res) => res.body);
        // it gets the connection when the first answer ends
        StreamController<List<int>> body = StreamController<List<int>>(
          onListen: one.close,
        );
        Future<void> second = expectLater(
          one.sendStreamed('POST', server.url, body: body.stream),
          failsWith(DoxHttpFailure.clientClosed),
        );
        expect(await first.timeout(const Duration(seconds: 5)), 'hello');
        await second;
      });
    }

    test('close() in the onCancel of a body that an abort stops', () async {
      RawServer server = await RawServer.start((Peer peer) async {});
      DoxHttpClient one = DoxHttpClient();
      addTearDown(one.close);
      StreamController<List<int>> body = StreamController<List<int>>(
        onCancel: one.close,
      );
      await expectLater(
        one.sendStreamed(
          'POST',
          server.url,
          body: body.stream,
          abort: wait(100),
        ),
        failsWith(DoxHttpFailure.aborted),
      );
      await wait(20);
    });

    test('close() in the onCancel of a body after the head came', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        peer.write('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhe');
      });
      DoxHttpClient one = DoxHttpClient();
      addTearDown(one.close);
      StreamController<List<int>> body = StreamController<List<int>>(
        onCancel: one.close,
      );
      DoxHttpClientStreamedResponse res = await one.sendStreamed(
        'POST',
        server.url,
        body: body.stream,
      );
      await expectLater(
        collect(res.body).timeout(const Duration(seconds: 5)),
        failsWith(DoxHttpFailure.clientClosed),
      );
    });

    test('a body whose onListen closes the client is canceled', () async {
      RawServer server = await RawServer.start((Peer peer) async {});
      DoxHttpClient one = DoxHttpClient();
      Completer<void> canceled = Completer<void>();
      StreamController<List<int>> body = StreamController<List<int>>(
        onListen: one.close,
        onCancel: canceled.complete,
      );
      await expectLater(
        one.sendStreamed('POST', server.url, body: body.stream),
        failsWith(DoxHttpFailure.clientClosed),
      );
      await canceled.future.timeout(const Duration(seconds: 5));
      expect(body.hasListener, isFalse);
    });

    test('can close the client', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        peer.write('HTTP/1.1 200 OK\r\nContent-Length: 9000000\r\n\r\n');
        peer.socket.add(Uint8List(9000000));
      });
      DoxHttpClient mine = make();
      List<DoxHttpClientStreamedResponse> all = await Future.wait(
        <Future<DoxHttpClientStreamedResponse>>[
          for (int i = 0; i < 4; i++) mine.sendStreamed('GET', server.url),
        ],
      );
      await Future.wait(<Future<void>>[
        for (DoxHttpClientStreamedResponse res in all)
          expectLater(
            res.body.forEach((Uint8List _) => mine.close()),
            failsWith(DoxHttpFailure.clientClosed),
          ),
      ]);
    });

    test('can send a request and cancel', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        while (true) {
          String? head = await peer.head();
          if (head == null) return;
          if (!head.contains('/big')) {
            peer.write(hello);
            continue;
          }
          peer.write('HTTP/1.1 200 OK\r\nContent-Length: 3000000\r\n\r\n');
          peer.socket.add(pattern(0, 3000000));
        }
      });
      await client.get(server.url);
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        server.url.resolve('/big'),
      );
      Completer<List<DoxHttpClientResponse>> others =
          Completer<List<DoxHttpClientResponse>>();
      late StreamSubscription<Uint8List> sub;
      sub = res.body.listen((Uint8List part) {
        if (others.isCompleted) return;
        others.complete(
          Future.wait(<Future<DoxHttpClientResponse>>[
            for (int i = 0; i < 5; i++) client.get(server.url),
          ]),
        );
        sub.cancel();
      });
      for (DoxHttpClientResponse one in await others.future) {
        expect(one.body, 'hello');
      }
      // the first connection closed, not one of the new ones
      await server.peers.first.ended.future;
      expect((await client.get(server.url)).body, 'hello');
      expect(server.count, 6);
    });
  });

  group('isolates', () {
    test('each has its own client', () async {
      RawServer server = await RawServer.always(hello);
      Uri url = server.url;
      List<int> done = await Future.wait(<Future<int>>[
        for (int i = 0; i < 4; i++) Isolate.run(() => _manyGets(url)),
      ]);
      expect(done, <int>[200, 200, 200, 200]);
    });

    test('one that is killed closes its connections', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        while (await peer.head() != null) {
          peer.write(hello);
        }
      });
      ReceivePort port = ReceivePort();
      Isolate isolate = await Isolate.spawn(_keepOpen, <Object>[
        server.url,
        port.sendPort,
      ]);
      await port.first;
      expect(server.count, 1);
      expect(server.peers.single.ended.isCompleted, isFalse);
      isolate.kill(priority: Isolate.immediate);
      await server.peers.single.ended.future.timeout(
        const Duration(seconds: 5),
      );
    });

    test('one that is killed while it connects leaves no connection', () async {
      ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(server.close);
      int count = 0;
      Set<Socket> open = <Socket>{};
      server.listen((Socket socket) {
        count++;
        open.add(socket);
        void end() {
          open.remove(socket);
          socket.destroy();
        }

        socket
          ..done.ignore()
          ..listen(null, onError: (Object _) => end(), onDone: end);
      });
      // not more: each connection uses a port, and the other tests need some
      for (int i = 0; i < 160; i++) {
        ReceivePort port = ReceivePort();
        Isolate isolate = await Isolate.spawn(_connects, <Object>[
          server.port,
          i.isEven,
          port.sendPort,
        ]);
        await port.first;
        await Future<void>.delayed(
          Duration(microseconds: 1000 + i * 7919 % 5000),
        );
        isolate.kill(priority: Isolate.immediate);
      }
      await wait(300);
      Stopwatch watch = Stopwatch()..start();
      while (open.isNotEmpty && watch.elapsedMilliseconds < 3000) {
        await wait(50);
      }
      expect(count, greaterThan(160));
      // A kill can still come between the call that makes a socket and the
      // finalizer: that is 1 of 100 kills. Without the fix it was 7.
      expect(open.length, lessThanOrEqualTo(6));
      for (Socket socket in open.toList()) {
        socket.destroy();
      }
    });

    test('a client that nobody uses closes its connections', () async {
      RawServer server = await RawServer.always(hello);
      ReceivePort port = ReceivePort();
      // idleTimeout zero: only the garbage collector closes it
      Isolate isolate = await Isolate.spawn(_dropClients, <Object>[
        server.url,
        port.sendPort,
      ]);
      await port.first;
      expect(server.count, 20);
      int open() =>
          server.peers.where((Peer peer) => !peer.ended.isCompleted).length;
      Stopwatch watch = Stopwatch()..start();
      while (open() > 2 && watch.elapsedMilliseconds < 8000) {
        await wait(20);
      }
      // the last ones can still be in a register or on the stack
      expect(open(), lessThanOrEqualTo(2));
      isolate.kill(priority: Isolate.immediate);
    });

    test('a client that is not closed does not keep the program', () async {
      RawServer server = await RawServer.always(hello);
      File script = File('${Directory.current.path}/test/_open_client.dart');
      ProcessResult result = await Process.run(
        Platform.resolvedExecutable,
        <String>['run', script.path, '${server.url}'],
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      int ended = DateTime.now().millisecondsSinceEpoch;
      int last = int.parse('${result.stdout}'.trim().split('\n').last);
      expect(ended - last, lessThan(2500));
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}

/// Answers one request on each connection and closes it.
Future<void> _closingServer(SendPort port) async {
  ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
  port.send(server.port);
  server.listen((Socket socket) async {
    if (await Peer(socket, 0).head() == null) return;
    socket.add(latin1.encode(hello));
    await socket.flush();
    socket.destroy();
  });
}

/// A port where nothing listens.
Future<int> _deadPort() async {
  ServerSocket socket = await ServerSocket.bind('127.0.0.1', 0);
  int port = socket.port;
  await socket.close();
  return port;
}

Future<int> _manyGets(Uri url) async {
  DoxHttpClient client = DoxHttpClient();
  int good = 0;
  for (int i = 0; i < 20; i++) {
    List<DoxHttpClientResponse> all = await Future.wait(
      <Future<DoxHttpClientResponse>>[
        for (int k = 0; k < 10; k++) client.get(url),
      ],
    );
    good += all.where((DoxHttpClientResponse r) => r.body == 'hello').length;
  }
  client.close();
  return good;
}

Future<void> _keepOpen(List<Object> args) async {
  DoxHttpClient client = DoxHttpClient(idleTimeout: Duration.zero);
  await client.get(args[0] as Uri);
  (args[1] as SendPort).send(true);
  await Future<void>.delayed(const Duration(minutes: 1));
  client.close();
}

Future<void> _dropClients(List<Object> args) async {
  for (int i = 0; i < 20; i++) {
    await DoxHttpClient(idleTimeout: Duration.zero).get(args[0] as Uri);
  }
  (args[1] as SendPort).send(true);
  List<Uint8List> garbage = <Uint8List>[];
  while (true) {
    garbage.add(Uint8List(1 << 20));
    if (garbage.length > 64) garbage.clear();
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

/// Opens connections all the time, one address or a race of two.
Future<void> _connects(List<Object> args) async {
  (args[2] as SendPort).send(null);
  await wait(0);
  while (true) {
    DoxHttpClient client = DoxHttpClient(
      lookup: (String host) async => <InternetAddress>[
        InternetAddress.loopbackIPv4,
        if (args[1] as bool) InternetAddress.loopbackIPv6,
      ],
    );
    for (int i = 0; i < 10; i++) {
      client.get(Uri.parse('http://a.test:${args[0]}/')).ignore();
    }
    await wait(1);
    client.close();
  }
}
