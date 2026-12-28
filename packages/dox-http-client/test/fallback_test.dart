import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_client/dox_http_client.dart';
import 'package:dox_http_client/fallback.dart';
import 'package:dox_http_client/retry.dart';
import 'package:dox_http_client/testing.dart';
import 'package:http2/http2.dart';
import 'package:test/test.dart';

import '_openssl.dart';

/// A test server: it writes down what it got and answers with [status] and
/// its [name] after [delay].
class Provider {
  Provider(this.name);

  final String name;
  int status = 200;
  Duration delay = Duration.zero;

  /// `method path?query a=<x-a> key=<x-key> body` of each request.
  final List<String> got = <String>[];
  late final HttpServer _server;

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}/$name');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
    addTearDown(() => _server.close(force: true));
  }

  Future<void> _handle(HttpRequest req) async {
    String body = await utf8.decodeStream(req);
    HttpHeaders headers = req.headers;
    got.add(
      '${req.method} ${req.uri} a=${headers.value('x-a')} '
      'key=${headers.value('x-key')} $body',
    );
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    req.response.statusCode = status;
    if (status == 307) req.response.headers.set('location', '/moved');
    if (req.uri.path == '/moved') req.response.statusCode = 200;
    req.response.write(name);
    try {
      await req.response.close();
    } on Object {
      // the client closed the connection
    }
  }
}

/// A server that sends [_reply] to each request and then leaves the
/// connection open, or closes it with [_close].
class RawProvider {
  RawProvider(this._reply, {this._close = false});

  final String _reply;
  final bool _close;
  int requests = 0;

  /// Completes when the client closed a connection.
  final Completer<void> closed = Completer<void>();
  late final ServerSocket _server;

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_serve);
    addTearDown(_server.close);
  }

  void _serve(Socket socket) {
    addTearDown(socket.destroy);
    socket.done.ignore();
    void onData(Uint8List _) {
      requests++;
      socket.write(_reply);
      if (_close) socket.close().ignore();
    }

    void onDone() {
      if (!closed.isCompleted) closed.complete();
    }

    socket.listen(onData, onDone: onDone, onError: (Object _) => onDone());
  }
}

/// A client with its own `send`.
class KeyClient extends DoxHttpClient {
  @override
  Future<DoxHttpClientResponse> send(
    String method,
    Uri url, {
    Map<String, String>? headers,
    String? body,
    Uint8List? bodyBytes,
    Duration? timeout,
    bool? followRedirects,
    int? maxRedirects,
  }) {
    return super.send(
      method,
      url,
      headers: <String, String>{...?headers, 'x-key': 'mine'},
      body: body,
      bodyBytes: bodyBytes,
      timeout: timeout,
      followRedirects: followRedirects,
      maxRedirects: maxRedirects,
    );
  }
}

/// A wrapper that only sends the request on.
class PlainWrapper extends DoxHttpBaseClient {
  PlainWrapper(this.inner);

  final DoxHttpClient inner;

  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) {
    return inner.sendRequest(request);
  }
}

/// A wrapper that makes a new request, as the docs of [DoxHttpBaseClient]
/// say: it copies the timeout and the `abortTrigger`.
class CopyWrapper extends PlainWrapper {
  CopyWrapper(super.inner);

  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) {
    return inner.sendRequest(
      DoxHttpRequest(
        request.method,
        request.url,
        abortTrigger: request.abortTrigger,
      )..timeout = request.timeout,
    );
  }
}

const String silent = '';
const String openFailure =
    'HTTP/1.1 503 Busy\r\ncontent-length: 100\r\n\r\nhalf';
const String cutBody = 'HTTP/1.1 200 OK\r\ncontent-length: 100\r\n\r\nhalf';
const Duration soon = Duration(milliseconds: 100);
const Duration limit = Duration(seconds: 5);

Matcher failsWith(DoxHttpFailure failure) => throwsA(
  isA<DoxHttpClientException>().having(
    (DoxHttpClientException e) => e.failure,
    'failure',
    failure,
  ),
);

/// The URL of a port where nothing listens.
Future<Uri> deadBase() async {
  ServerSocket socket = await ServerSocket.bind(
    InternetAddress.loopbackIPv4,
    0,
  );
  int port = socket.port;
  await socket.close();
  return Uri.parse('http://127.0.0.1:$port');
}

void main() {
  late Provider a;
  late Provider b;
  Uri chat = Uri.parse('/chat');

  // The first request of a process compiles the client, which can take longer
  // than the short timeouts here.
  setUpAll(() async {
    Provider warm = Provider('warm');
    await warm.start();
    DoxHttpClient client = DoxHttpClient();
    await client.get(warm.base);
    client.close();
  });

  setUp(() async {
    a = Provider('a');
    b = Provider('b');
    await a.start();
    await b.start();
  });

  DoxHttpFallbackClient clientOf(
    List<Uri> bases, {
    DoxHttpClient? inner,
    int maxFailures = 3,
    Duration coolDown = const Duration(seconds: 30),
    Duration? hedgeAfter,
  }) {
    DoxHttpFallbackClient client = DoxHttpFallbackClient(
      inner ?? DoxHttpClient(),
      <DoxHttpTarget>[for (Uri base in bases) DoxHttpTarget(base)],
      maxFailures: maxFailures,
      coolDown: coolDown,
      hedgeAfter: hedgeAfter,
    );
    addTearDown(client.close);
    return client;
  }

  group('fallback', () {
    test('a good first target gets the call alone', () async {
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base]);
      DoxHttpClientResponse res = await client.post(chat, body: 'hi');
      expect(res.body, 'a');
      expect(res.url, Uri.parse('${a.base}/chat'));
      expect(res.request!.url, res.url);
      expect(a.got, <String>['POST /a/chat a=null key=null hi']);
      expect(b.got, isEmpty);
    });

    for (int status in <int>[429, 500, 503]) {
      test('status $status goes to the next target', () async {
        a.status = status;
        DoxHttpClient client = clientOf(<Uri>[a.base, b.base]);
        expect((await client.post(chat, body: 'hi')).body, 'b');
        expect(a.got, hasLength(1));
        expect(b.got, <String>['POST /b/chat a=null key=null hi']);
      });
    }

    test('status 404 is an answer', () async {
      a.status = 404;
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base]);
      expect((await client.get(chat)).statusCode, 404);
      expect(b.got, isEmpty);
    });

    test('`when` says what a failure is', () async {
      a.status = 401;
      b.status = 500;
      DoxHttpClient client = DoxHttpFallbackClient(
        DoxHttpClient(),
        <DoxHttpTarget>[DoxHttpTarget(a.base), DoxHttpTarget(b.base)],
        when: (DoxHttpClientResponseHead res) => res.statusCode == 401,
      );
      addTearDown(client.close);
      expect((await client.get(chat)).statusCode, 500);
    });

    test('no connection', () async {
      DoxHttpClient client = clientOf(<Uri>[await deadBase(), b.base]);
      expect((await client.post(chat, body: 'hi')).body, 'b');
    });

    test('a host with no address', () async {
      DoxHttpClient client = clientOf(<Uri>[
        Uri.parse('http://none.test'),
        b.base,
      ], inner: DoxHttpClient(lookup: (String _) async => <InternetAddress>[]));
      expect((await client.get(chat)).body, 'b');
    });

    test('the timeout is for each target', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      b.delay = const Duration(milliseconds: 300);
      DoxHttpClient client = clientOf(<Uri>[slow.base, b.base]);
      DoxHttpClientResponse res = await client.post(
        chat,
        body: 'hi',
        timeout: const Duration(milliseconds: 500),
      );
      expect(res.body, 'b');
      await slow.closed.future.timeout(limit);
    });

    test('a connection that closes, and an answer that is not HTTP', () async {
      RawProvider closes = RawProvider(silent, close: true);
      RawProvider wrong = RawProvider('nonsense\r\n\r\n');
      await closes.start();
      await wrong.start();
      DoxHttpClient client = clientOf(<Uri>[closes.base, wrong.base, b.base]);
      expect((await client.post(chat, body: 'hi')).body, 'b');
      expect(<int>[closes.requests, wrong.requests], <int>[1, 1]);
    });

    test('a cut body: `get` goes on, a stream gives the error', () async {
      RawProvider cut = RawProvider(cutBody, close: true);
      await cut.start();
      DoxHttpClient client = clientOf(<Uri>[cut.base, b.base]);
      expect((await client.get(chat)).body, 'b');
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        chat,
      );
      expect(res.statusCode, 200);
      await expectLater(
        res.toBytes(),
        failsWith(DoxHttpFailure.connectionClosed),
      );
      expect(b.got, hasLength(1));
    });

    test('a streamed call goes on for the status', () async {
      a.status = 503;
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base]);
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'POST',
        chat,
        body: Stream<List<int>>.value(utf8.encode('streamed')),
      );
      expect(await res.bytesToString(), 'b');
      expect(a.got, <String>['POST /a/chat a=null key=null streamed']);
      expect(b.got, <String>['POST /b/chat a=null key=null streamed']);
    });

    test('all fail: the last answer, or an error with none', () async {
      a.status = 500;
      b.status = 503;
      Uri dead = await deadBase();
      DoxHttpClientResponse res = await clientOf(<Uri>[dead, a.base, b.base])
          .get(chat);
      expect((res.statusCode, res.body), (503, 'b'));
      // an answer says more than an error that came after it
      res = await clientOf(<Uri>[a.base, b.base, dead]).get(chat);
      expect((res.statusCode, res.body), (503, 'b'));
      await expectLater(
        clientOf(<Uri>[dead, dead]).get(chat),
        failsWith(DoxHttpFailure.connectionFailed),
      );
    });

    test('all fail: a streamed answer before a timeout', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      a.status = 503;
      DoxHttpClient client = clientOf(<Uri>[a.base, slow.base]);
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        chat,
        timeout: soon * 2,
      );
      expect(res.statusCode, 503);
      expect(await res.bytesToString(), 'a');
    });

    test('a failed streamed answer that nobody gets is closed', () async {
      RawProvider first = RawProvider(openFailure);
      RawProvider second = RawProvider(openFailure);
      await first.start();
      await second.start();
      DoxHttpClient client = clientOf(<Uri>[first.base, second.base, b.base]);
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        chat,
      );
      expect(await res.bytesToString(), 'b');
      await first.closed.future.timeout(limit);
      await second.closed.future.timeout(limit);
    });

    test('a redirect of a POST works as with a plain client', () async {
      a.status = 307;
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base]);
      DoxHttpClientResponse res = await client.post(chat, body: 'hi');
      expect((res.statusCode, res.url.path), (200, '/moved'));
      expect(a.got.last, 'POST /moved a=null key=null hi');
    });

    test('an abort ends the call', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      DoxHttpClient client = clientOf(<Uri>[slow.base, b.base]);
      await expectLater(
        client.sendStreamed(
          'GET',
          chat,
          abort: Future<void>.delayed(const Duration(milliseconds: 100)),
        ),
        failsWith(DoxHttpFailure.aborted),
      );
      await slow.closed.future.timeout(limit);
      expect(b.got, isEmpty);
    });

    test('an abort after the head ends the body', () async {
      RawProvider half = RawProvider(cutBody);
      await half.start();
      Completer<void> abort = Completer<void>();
      DoxHttpClient client = clientOf(<Uri>[half.base, b.base]);
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        chat,
        abort: abort.future,
      );
      abort.complete();
      await expectLater(res.toBytes(), failsWith(DoxHttpFailure.aborted));
      await half.closed.future.timeout(limit);
    });

    test('an abort after a kept failed answer ends its body', () async {
      RawProvider half = RawProvider(openFailure);
      await half.start();
      Completer<void> abort = Completer<void>();
      DoxHttpClient client = clientOf(<Uri>[half.base, await deadBase()]);
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        chat,
        abort: abort.future,
      );
      expect(res.statusCode, 503);
      abort.complete();
      await expectLater(
        res.toBytes().timeout(limit),
        failsWith(DoxHttpFailure.aborted),
      );
      await half.closed.future.timeout(limit);
    });

    test('an error in `when` closes the answer', () async {
      // a client that can not abort: only a cancel of the body closes it
      Completer<void> canceled = Completer<void>();
      StreamController<Uint8List> body = StreamController<Uint8List>(
        onCancel: canceled.complete,
      );
      Future<DoxHttpClientStreamedResponse> answer(
        DoxHttpBaseRequest request,
        Stream<List<int>> _,
      ) async {
        return DoxHttpClientStreamedResponse(body.stream, 200);
      }

      DoxHttpClient client = DoxHttpFallbackClient(
        DoxHttpMockClient.streaming(answer),
        <DoxHttpTarget>[DoxHttpTarget(a.base), DoxHttpTarget(b.base)],
        when: (DoxHttpClientResponseHead _) => throw StateError('when'),
      );
      await expectLater(client.sendStreamed('GET', chat), throwsStateError);
      await canceled.future.timeout(limit);
    });

    for (Duration? hedge in <Duration?>[null, soon]) {
      test('a failed open answer does not hold the only connection of the '
          'next target, hedge: $hedge', () async {
        ServerSocket server = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(server.close);
        server.listen((Socket socket) {
          addTearDown(socket.destroy);
          socket.done.ignore();
          Future<void> onData(Uint8List data) async {
            if (ascii.decode(data).startsWith('GET /b')) {
              socket.write('HTTP/1.1 200 OK\r\ncontent-length: 1\r\n\r\nb');
              return;
            }
            // with a hedge, the second request waits for the connection now
            if (hedge != null) await Future<void>.delayed(hedge * 3);
            socket.write(openFailure);
          }

          socket.listen(onData, onError: (Object _) {});
        });
        Uri base = Uri.parse('http://127.0.0.1:${server.port}');
        DoxHttpClient client = clientOf(
          <Uri>[base.resolve('/a'), base.resolve('/b')],
          inner: DoxHttpClient(maxConnectionsPerHost: 1),
          hedgeAfter: hedge,
        );
        DoxHttpClientStreamedResponse res = await client
            .sendStreamed('GET', chat)
            .timeout(limit);
        expect(await res.bytesToString(), 'b');
      });
    }

    test('close ends the call', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      DoxHttpClient client = clientOf(<Uri>[slow.base, b.base]);
      Future<void> check = expectLater(
        client.get(chat),
        failsWith(DoxHttpFailure.clientClosed),
      );
      await Future<void>.delayed(soon);
      client.close();
      await check;
      expect(b.got, isEmpty);
    });

    test('works on top of a retry client', () async {
      a.status = 503;
      DoxHttpClient client = clientOf(
        <Uri>[a.base, b.base],
        inner: DoxHttpRetryClient.withDelays(DoxHttpClient(), <Duration>[
          Duration.zero,
        ]),
      );
      expect((await client.get(chat)).body, 'b');
      expect(a.got, hasLength(2));
    });
  });

  test('the `send` of a subclass runs', () async {
    RawProvider slow = RawProvider(silent);
    await slow.start();
    DoxHttpClient client = clientOf(
      <Uri>[slow.base, b.base],
      inner: KeyClient(),
      hedgeAfter: soon,
    );
    expect((await client.post(chat, body: 'hi')).body, 'b');
    expect(b.got, <String>['POST /b/chat a=null key=mine hi']);
  });

  group('targets', () {
    test('each has its URL, headers and request', () async {
      a.status = 500;
      DoxHttpRequest forB(DoxHttpRequest request) {
        expect(request.headers['x-key'], 'B');
        return DoxHttpRequest('PUT', b.base.resolve('/other?v=2'))
          ..headers['x-a'] = 'new'
          ..body = '[${request.body}]';
      }

      DoxHttpRequest forA(DoxHttpRequest request) {
        return request..headers['x-a'] = 'changed';
      }

      DoxHttpClient client = DoxHttpFallbackClient(
        DoxHttpClient(),
        <DoxHttpTarget>[
          DoxHttpTarget(
            a.base.replace(query: 'v=1'),
            headers: <String, String>{'X-Key': 'A'},
            build: forA,
          ),
          DoxHttpTarget(
            b.base,
            headers: <String, String>{'X-Key': 'B'},
            build: forB,
          ),
        ],
      );
      addTearDown(client.close);
      DoxHttpClientResponse res = await client.post(
        Uri.parse('chat?x=1'),
        headers: <String, String>{'x-a': 'call', 'x-key': 'call'},
        body: 'hi',
      );
      expect(res.body, 'b');
      expect(a.got, <String>['POST /a/chat?v=1&x=1 a=changed key=A hi']);
      expect(b.got, <String>['PUT /other?v=2 a=new key=null [hi]']);
    });

    test('a new request of `build` keeps the timeout of the call', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      DoxHttpClient client = DoxHttpFallbackClient(
        DoxHttpClient(),
        <DoxHttpTarget>[
          DoxHttpTarget(
            slow.base,
            build: (DoxHttpRequest r) => DoxHttpRequest(r.method, r.url),
          ),
        ],
      );
      addTearDown(client.close);
      await expectLater(
        client.get(chat, timeout: soon).timeout(limit),
        failsWith(DoxHttpFailure.timeout),
      );
    });

    for (bool streamed in <bool>[false, true]) {
      test('its headers do not go to another server after a redirect, '
          'streamed: $streamed', () async {
        // to the same server first, then to another one
        List<String?> keys = <String?>[];
        HttpServer server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));
        server.listen((HttpRequest req) {
          keys.add(req.headers.value('x-key'));
          bool first = req.uri.path == '/chat';
          req.response
            ..statusCode = first ? 303 : 307
            ..headers.set('location', first ? '/two' : '${b.base}/end')
            ..close();
        });
        Map<String, String>? hook(
          String method,
          Uri url,
          Map<String, String>? headers,
        ) => <String, String>{...?headers};
        DoxHttpClient.requestHeaders = hook;
        addTearDown(() => DoxHttpClient.requestHeaders = null);
        DoxHttpClient client = DoxHttpFallbackClient(
          DoxHttpClient(),
          <DoxHttpTarget>[
            DoxHttpTarget(
              Uri.parse('http://127.0.0.1:${server.port}'),
              headers: <String, String>{'X-Key': 'secret'},
            ),
          ],
        );
        addTearDown(client.close);
        Map<String, String> headers = <String, String>{'x-a': 'call'};
        if (streamed) {
          DoxHttpClientStreamedResponse res = await client.sendStreamed(
            'GET',
            chat,
            headers: headers,
          );
          expect(await res.bytesToString(), 'b');
        } else {
          // the 303 makes it a GET: that is a new header map
          expect((await client.post(chat, headers: headers)).body, 'b');
        }
        expect(keys, <String>['secret', 'secret']);
        expect(b.got, <String>['GET /b/end a=call key=null ']);
      });
    }

    test('a change of the body bytes is not seen by the next one', () async {
      a.status = 500;
      DoxHttpClient client = DoxHttpFallbackClient(
        DoxHttpClient(),
        <DoxHttpTarget>[
          DoxHttpTarget(
            a.base,
            build: (DoxHttpRequest r) => r..bodyBytes[0] = 88,
          ),
          DoxHttpTarget(b.base),
        ],
      );
      addTearDown(client.close);
      await client.post(chat, body: 'hi');
      expect(a.got, <String>['POST /a/chat a=null key=null Xi']);
      expect(b.got, <String>['POST /b/chat a=null key=null hi']);
    });

    test('an error in `build` fails the call', () async {
      DoxHttpClient client = DoxHttpFallbackClient(
        DoxHttpClient(),
        <DoxHttpTarget>[
          DoxHttpTarget(
            a.base,
            build: (DoxHttpRequest _) => throw StateError('build'),
          ),
          DoxHttpTarget(b.base),
        ],
      );
      addTearDown(client.close);
      await expectLater(client.get(chat), throwsStateError);
      expect(b.got, isEmpty);
    });

    test('wrong arguments', () async {
      expect(() => DoxHttpTarget(Uri.parse('/v1')), throwsArgumentError);
      expect(() => clientOf(<Uri>[]), throwsArgumentError);
      expect(
        () => clientOf(<Uri>[a.base], maxFailures: 0),
        throwsArgumentError,
      );
      expect(
        () => clientOf(<Uri>[a.base], hedgeAfter: -soon),
        throwsArgumentError,
      );
      DoxHttpClient client = clientOf(<Uri>[a.base]);
      await expectLater(
        client.get(Uri.parse('http://other.test/chat')),
        throwsArgumentError,
      );
      expect(a.got, isEmpty);
    });
  });

  group('cool-down', () {
    const Duration coolDown = Duration(milliseconds: 400);

    test('skips a target that keeps failing, then tries it again', () async {
      a.status = 500;
      DoxHttpClient client = clientOf(
        <Uri>[a.base, b.base],
        maxFailures: 2,
        coolDown: coolDown,
      );
      for (int i = 0; i < 5; i++) {
        expect((await client.get(chat)).body, 'b');
      }
      expect(a.got, hasLength(2));

      // still down: one try, and the time starts again
      await Future<void>.delayed(coolDown);
      await client.get(chat);
      await client.get(chat);
      expect(a.got, hasLength(3));

      a.status = 200;
      await Future<void>.delayed(coolDown);
      expect((await client.get(chat)).body, 'a');
      expect((await client.get(chat)).body, 'a');

      // it counts from 0 again
      a.status = 500;
      await client.get(chat);
      a.status = 200;
      expect((await client.get(chat)).body, 'a');
    });

    test('one call at a time tries it again', () async {
      a.status = 500;
      DoxHttpClient client = clientOf(
        <Uri>[a.base, b.base],
        maxFailures: 1,
        coolDown: coolDown,
      );
      await client.get(chat);
      a
        ..status = 200
        ..delay = soon;
      await Future<void>.delayed(coolDown);
      List<DoxHttpClientResponse> all = await Future.wait(
        <Future<DoxHttpClientResponse>>[
          for (int i = 0; i < 4; i++) client.get(chat),
        ],
      );
      expect(
        <String>[for (DoxHttpClientResponse res in all) res.body]..sort(),
        <String>['a', 'b', 'b', 'b'],
      );
    });

    test('one call at a time tries it again in second place too', () async {
      Provider c = Provider('c');
      await c.start();
      a.status = 500;
      b.status = 500;
      DoxHttpClient client = clientOf(
        <Uri>[a.base, b.base, c.base],
        maxFailures: 1,
        coolDown: coolDown,
      );
      expect((await client.get(chat)).body, 'c');
      await Future<void>.delayed(coolDown);
      a.status = 200;
      expect((await client.get(chat)).body, 'a');

      // the time of b is over, and all calls are at a when it fails
      a
        ..status = 500
        ..delay = soon;
      b.delay = soon;
      b.got.clear();
      List<DoxHttpClientResponse> all = await Future.wait(
        <Future<DoxHttpClientResponse>>[
          for (int i = 0; i < 10; i++) client.get(chat),
        ],
      );
      for (DoxHttpClientResponse res in all) {
        expect(res.body, 'c');
      }
      expect(b.got, hasLength(1));
    });

    for (var (String name, DoxHttpClient Function(DoxHttpClient) wrap)
        in <(String, DoxHttpClient Function(DoxHttpClient))>[
          ('same request', PlainWrapper.new),
          ('new request', CopyWrapper.new),
          ('retry client', DoxHttpRetryClient.new),
        ]) {
      test('counts the timeout of a client around it: $name', () async {
        RawProvider slow = RawProvider(silent);
        await slow.start();
        DoxHttpClient inner = clientOf(<Uri>[
          slow.base,
          b.base,
        ], coolDown: coolDown);
        DoxHttpClient client = wrap(inner);
        for (int i = 0; i < 3; i++) {
          await expectLater(
            client.get(chat, timeout: soon * 3),
            failsWith(DoxHttpFailure.timeout),
          );
        }
        for (int i = 0; i < 3; i++) {
          expect((await client.get(chat, timeout: limit)).body, 'b');
        }
        expect(slow.requests, 3);

        // the look at the target fails: the time starts again
        await Future<void>.delayed(coolDown);
        await expectLater(
          client.get(chat, timeout: soon * 3),
          failsWith(DoxHttpFailure.timeout),
        );
        expect((await client.get(chat, timeout: limit)).body, 'b');
        expect(slow.requests, 4);
      });
    }

    test('a target with little time left does not count', () async {
      a
        ..status = 500
        ..delay = const Duration(milliseconds: 300);
      b.delay = const Duration(milliseconds: 300);
      DoxHttpClient inner = clientOf(<Uri>[a.base, b.base], maxFailures: 1);
      await expectLater(
        PlainWrapper(inner)
            .get(chat, timeout: const Duration(milliseconds: 400)),
        failsWith(DoxHttpFailure.timeout),
      );
      // only a is in its cool-down
      expect((await inner.get(chat)).body, 'b');
      expect(a.got, hasLength(1));
    });

    test('a target in it is the last resort', () async {
      a.status = 500;
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base], maxFailures: 1);
      expect((await client.get(chat)).body, 'b');
      a.status = 200;
      expect((await client.get(chat)).body, 'b');
      b.status = 503;
      expect((await client.get(chat)).body, 'a');
      // its good answer ended the cool-down
      expect((await client.get(chat)).body, 'a');
      expect(b.got, hasLength(3));
    });

    test('all in it: the newest good answer goes first', () async {
      RawProvider dead = RawProvider(silent);
      await dead.start();
      DoxHttpClient client = clientOf(<Uri>[
        dead.base,
        b.base,
      ], inner: DoxHttpClient(timeout: soon * 2));
      // the first one goes into its cool-down
      for (int i = 0; i < 3; i++) {
        expect((await client.get(chat)).body, 'b');
      }
      expect(dead.requests, 3);

      // the good one fails three times at the same moment
      b
        ..status = 503
        ..delay = soon;
      List<DoxHttpClientResponse> all = await Future.wait(
        <Future<DoxHttpClientResponse>>[
          for (int i = 0; i < 3; i++) client.get(chat),
        ],
      );
      for (DoxHttpClientResponse res in all) {
        expect((res.statusCode, res.body), (503, 'b'));
      }
      expect(dead.requests, 6);

      b
        ..status = 200
        ..delay = Duration.zero;
      for (int i = 0; i < 5; i++) {
        expect((await client.get(chat)).body, 'b');
      }
      expect(dead.requests, 6);
    });

    test('an aborted last resort does not end it', () async {
      a.status = 500;
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base], maxFailures: 2);
      await client.get(chat);
      await client.get(chat);
      a
        ..status = 200
        ..delay = const Duration(milliseconds: 400);
      b.status = 503;
      await expectLater(
        client.sendStreamed('GET', chat, abort: Future<void>.delayed(soon * 2)),
        failsWith(DoxHttpFailure.aborted),
      );
      expect(a.got, hasLength(3));
      b.status = 200;
      expect((await client.get(chat)).body, 'b');
      expect(a.got, hasLength(3));
    });

    test('an aborted try leaves the look to the next call', () async {
      a.status = 500;
      DoxHttpClient client = clientOf(
        <Uri>[a.base, b.base],
        maxFailures: 1,
        coolDown: coolDown,
      );
      await client.get(chat);
      await Future<void>.delayed(coolDown);
      a
        ..status = 200
        ..delay = const Duration(milliseconds: 200);
      await expectLater(
        client.sendStreamed('GET', chat, abort: Future<void>.delayed(soon)),
        failsWith(DoxHttpFailure.aborted),
      );
      expect((await client.get(chat)).body, 'a');
    });

    test('all in their cool-down: the call still goes out', () async {
      a.status = 500;
      b.status = 500;
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base], maxFailures: 1);
      await client.get(chat);
      b.status = 200;
      expect((await client.get(chat)).body, 'b');
      expect(a.got, hasLength(2));
    });
  });

  group('hedge', () {
    test('a fast first target gets the call alone', () async {
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base], hedgeAfter: soon);
      expect((await client.get(chat)).body, 'a');
      await Future<void>.delayed(soon * 2);
      expect(b.got, isEmpty);
    });

    test('takes the faster answer and closes the slower request', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      DoxHttpClient client = clientOf(<Uri>[
        slow.base,
        b.base,
      ], hedgeAfter: soon);
      expect((await client.post(chat, body: 'hi')).body, 'b');
      await slow.closed.future.timeout(limit);
    });

    test('the same for a streamed call', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      DoxHttpClient client = clientOf(<Uri>[
        slow.base,
        b.base,
      ], hedgeAfter: soon);
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'POST',
        chat,
        body: Stream<List<int>>.value(utf8.encode('hi')),
      );
      await slow.closed.future.timeout(limit);
      expect(await res.bytesToString(), 'b');
    });

    test('the first target can still win', () async {
      a.delay = const Duration(milliseconds: 300);
      RawProvider slow = RawProvider(silent);
      await slow.start();
      DoxHttpClient client = clientOf(
        <Uri>[a.base, slow.base],
        maxFailures: 1,
        hedgeAfter: soon,
      );
      expect((await client.get(chat)).body, 'a');
      await slow.closed.future.timeout(limit);
      // the second one had less time: that is no failure
      expect((await client.get(chat)).body, 'a');
      expect(slow.requests, 2);
    });

    test('a fast bad answer does not win', () async {
      a.delay = const Duration(milliseconds: 400);
      b.status = 500;
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base], hedgeAfter: soon);
      expect((await client.get(chat)).body, 'a');
      expect(b.got, hasLength(1));
    });

    test('at most two at a time, and a failed one is replaced', () async {
      RawProvider slow = RawProvider(silent);
      RawProvider slower = RawProvider(silent);
      await slow.start();
      await slower.start();
      DoxHttpClient two = clientOf(
        <Uri>[slow.base, slower.base, b.base],
        inner: DoxHttpClient(timeout: const Duration(milliseconds: 500)),
        hedgeAfter: soon,
      );
      Future<DoxHttpClientResponse> answer = two.get(chat);
      await Future<void>.delayed(soon * 3.5);
      expect(<int>[slow.requests, slower.requests], <int>[1, 1]);
      expect(b.got, isEmpty);
      expect((await answer).body, 'b');
    });

    test('goes on to a third one when the second one fails', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      a.status = 500;
      DoxHttpClient client = clientOf(<Uri>[
        slow.base,
        a.base,
        b.base,
      ], hedgeAfter: soon);
      expect((await client.get(chat).timeout(limit)).body, 'b');
      expect(<int>[slow.requests, a.got.length], <int>[1, 1]);
      await slow.closed.future.timeout(limit);
    });

    test('a target that never answers is skipped after a while', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      DoxHttpClient client = clientOf(
        <Uri>[slow.base, b.base],
        maxFailures: 2,
        hedgeAfter: soon,
      );
      for (int i = 0; i < 4; i++) {
        expect((await client.get(chat)).body, 'b');
      }
      expect(slow.requests, 2);
    });

    test('a target that lost gets the call when the other fails', () async {
      a.delay = const Duration(milliseconds: 300);
      DoxHttpClient client = clientOf(
        <Uri>[a.base, b.base],
        maxFailures: 2,
        hedgeAfter: soon,
      );
      expect((await client.get(chat)).body, 'b');
      expect((await client.get(chat)).body, 'b');
      // no hedge to a target in its cool-down
      b.delay = const Duration(milliseconds: 300);
      expect((await client.get(chat)).body, 'b');
      expect(a.got, hasLength(2));

      b
        ..delay = Duration.zero
        ..status = 429;
      expect((await client.get(chat)).body, 'a');
      expect(a.got, hasLength(3));
    });

    test('only one hedge at a time tries a target again', () async {
      const Duration coolDown = Duration(milliseconds: 300);
      Provider c = Provider('c');
      await c.start();
      a.status = 500;
      b.status = 500;
      DoxHttpClient client = clientOf(
        <Uri>[a.base, b.base, c.base],
        maxFailures: 1,
        coolDown: coolDown,
        hedgeAfter: soon,
      );
      expect((await client.get(chat)).body, 'c');
      await Future<void>.delayed(coolDown);
      a.status = 200;
      expect((await client.get(chat)).body, 'a');

      a.delay = const Duration(seconds: 1);
      b
        ..status = 200
        ..delay = soon
        ..got.clear();
      List<DoxHttpClientResponse> all = await Future.wait(
        <Future<DoxHttpClientResponse>>[client.get(chat), client.get(chat)],
      );
      expect(
        <String>[for (DoxHttpClientResponse res in all) res.body]..sort(),
        <String>['b', 'c'],
      );
      expect(b.got, hasLength(1));
    });

    test('all fail', () async {
      a
        ..status = 500
        ..delay = const Duration(milliseconds: 300);
      b.status = 503;
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base], hedgeAfter: soon);
      expect((await client.get(chat)).statusCode, 500);
    });

    test('drops a late answer of a client that can not abort', () async {
      bool canceled = false;
      Future<DoxHttpClientStreamedResponse> answer(
        DoxHttpBaseRequest request,
        Stream<List<int>> body,
      ) async {
        if (request.url.host == 'b.test') {
          return DoxHttpClientStreamedResponse(
            Stream<Uint8List>.value(utf8.encode('b')),
            200,
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
        StreamController<Uint8List> late = StreamController<Uint8List>(
          onCancel: () => canceled = true,
        );
        return DoxHttpClientStreamedResponse(late.stream, 200);
      }

      DoxHttpClient client = clientOf(
        <Uri>[Uri.parse('http://a.test'), Uri.parse('http://b.test')],
        inner: DoxHttpMockClient.streaming(answer),
        hedgeAfter: soon,
      );
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        chat,
      );
      expect(await res.bytesToString(), 'b');
      expect(canceled, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(canceled, isTrue);
    });

    test('the slower request of a host lookup never goes out', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      Completer<List<InternetAddress>> gate =
          Completer<List<InternetAddress>>();
      DoxHttpClient client = clientOf(
        <Uri>[slow.base.replace(host: 'slow.test'), b.base],
        inner: DoxHttpClient(lookup: (String _) => gate.future),
        hedgeAfter: soon,
      );
      expect((await client.get(chat)).body, 'b');
      gate.complete(<InternetAddress>[InternetAddress.loopbackIPv4]);
      await Future<void>.delayed(soon);
      expect(slow.requests, 0);
    });

    test('over HTTP/2 only the stream of the slower request ends', () async {
      needsOpenssl3();
      Directory dir = await Directory.systemTemp.createTemp('dox_fallback');
      addTearDown(() => dir.delete(recursive: true));
      ProcessResult made = await Process.run('openssl', <String>[
        'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', //
        '-keyout', '${dir.path}/key.pem', '-out', '${dir.path}/cert.pem',
        '-subj', '/CN=localhost', '-addext', 'subjectAltName=DNS:localhost',
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      SecurityContext context = SecurityContext()
        ..useCertificateChain('${dir.path}/cert.pem')
        ..usePrivateKey('${dir.path}/key.pem')
        ..setAlpnProtocols(<String>['h2'], true);
      SecureServerSocket server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      addTearDown(server.close);
      int connections = 0;
      Completer<int?> reset = Completer<int?>();
      void serve(ServerTransportStream stream) {
        stream.onTerminated = (int? code) {
          if (!reset.isCompleted) reset.complete(code);
        };
        void onMessage(StreamMessage message) {
          if (message is! HeadersStreamMessage) return;
          bool slow = message.headers.any(
            (Header h) => utf8.decode(h.value) == '/slow/chat',
          );
          if (slow) return;
          stream
            ..sendHeaders(<Header>[Header.ascii(':status', '200')])
            ..sendData(utf8.encode('fast'), endStream: true);
        }

        stream.incomingMessages.listen(onMessage, onError: (Object _) {});
      }

      server.listen((SecureSocket socket) {
        connections++;
        ServerTransportConnection.viaSocket(socket).incomingStreams
            .listen(serve, onError: (Object _) {});
      });
      Uri base = Uri.parse('https://localhost:${server.port}');
      DoxHttpClient client = clientOf(
        <Uri>[base.resolve('/slow'), base],
        inner: DoxHttpClient(
          trustedCertificates: await File('${dir.path}/cert.pem')
              .readAsString(),
        ),
        hedgeAfter: soon,
      );
      expect((await client.get(chat)).body, 'fast');
      // CANCEL of RFC 9113
      expect(await reset.future.timeout(limit), 8);
      expect((await client.get(chat)).body, 'fast');
      expect(connections, 1);
    });
  });
}
