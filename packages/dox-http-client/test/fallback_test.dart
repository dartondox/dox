// a slow machine must not fail a test
@Timeout(Duration(minutes: 4))
library;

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

/// Counts the requests of a server. A test waits for them, and not for some
/// time in which a fast machine is ready and a slow one is not.
mixin Asked {
  int requests = 0;
  final Map<int, Completer<void>> _waiting = <int, Completer<void>>{};

  /// Completes when the server got [count] requests.
  Future<void> asked([int count = 1]) {
    if (requests >= count) return Future<void>.value();
    return (_waiting[count] ??= Completer<void>()).future;
  }

  void countRequest() => _waiting.remove(++requests)?.complete();
}

/// Writes down which target a client takes, and when. `build` runs at that
/// moment, so this does not depend on when a server gets the request.
class Picks {
  final Stopwatch _clock = Stopwatch()..start();
  final List<String> names = <String>[];
  final List<Duration> times = <Duration>[];

  Duration get now => _clock.elapsed;

  /// When the request of each pick went to the inner client. The fallback
  /// client started the clock of the target before that. See [Sends].
  final List<Duration> sent = <Duration>[];

  int count(String name) => names.where((String n) => n == name).length;

  /// A target at [base]. With [timeout], only its own requests have it.
  DoxHttpTarget target(String name, Uri base, {Duration? timeout}) {
    DoxHttpRequest build(DoxHttpRequest request) {
      names.add(name);
      times.add(now);
      if (timeout != null) request.timeout = timeout;
      return request;
    }

    return DoxHttpTarget(base, build: build);
  }
}

/// A test server: it writes down what it got and answers with [status] and
/// its [name], after [before].
class Provider with Asked {
  Provider(this.name);

  final String name;
  int status = 200;

  /// The server waits for this before it answers.
  Future<void> Function()? before;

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
    int answer = status;
    Future<void> Function()? wait = before;
    countRequest();
    if (wait != null) await wait();
    req.response.statusCode = answer;
    if (answer == 307) req.response.headers.set('location', '/moved');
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
class RawProvider with Asked {
  RawProvider(this._reply, {this._close = false});

  final String _reply;
  final bool _close;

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
      countRequest();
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

/// The inner client of a fallback client: it writes down the time of each
/// request.
class Sends extends PlainWrapper {
  Sends(this.picks) : super(DoxHttpClient());

  final Picks picks;

  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) {
    picks.sent.add(picks.now);
    return super.sendRequest(request);
  }

  @override
  void close() => inner.close();
}

const String silent = '';
const String openFailure =
    'HTTP/1.1 503 Busy\r\ncontent-length: 100\r\n\r\nhalf';
const String cutBody = 'HTTP/1.1 200 OK\r\ncontent-length: 100\r\n\r\nhalf';
const Duration soon = Duration(milliseconds: 100);

/// Only ends a test that waits for something that never comes.
const Duration limit = Duration(seconds: 20);

Matcher failsWith(DoxHttpFailure failure) => throwsA(
  isA<DoxHttpClientException>().having(
    (DoxHttpClientException e) => e.failure,
    'failure',
    failure,
  ),
);

/// Never completes.
Future<void> never() => Completer<void>().future;

/// The answer of [call], or null when it got a timeout.
Future<String?> bodyOrTimeout(Future<DoxHttpClientResponse> call) async {
  try {
    return (await call).body;
  } on DoxHttpClientException catch (error) {
    if (error.failure != DoxHttpFailure.timeout) rethrow;
    return null;
  }
}

/// Runs [scenario] until it says that its times were as planned. It gives
/// false when the machine paused at a moment that changes the right result.
Future<void> untilOnTime(Future<bool> Function() scenario) async {
  for (int i = 0; i < 40; i++) {
    if (await scenario()) return;
  }
  fail('the machine paused at a wrong moment in 40 tries');
}

/// Sends a call that ends after [timeout], to a fallback client whose first
/// target never answers. [picks] is of this client, with [Sends].
///
/// The timer of the call and that of the target have the same length and can
/// end in either order. The first target failed in both cases. When its own
/// timer is first, the second one gets the call too, and can answer just
/// before the call ends.
///
/// True when it is sure that the client counts one failure for the first
/// target and none for the second one. A target counts when it had at least
/// half of the time of the call. A pause of the machine can change that.
Future<bool> shortCall(
  DoxHttpClient client,
  Picks picks,
  Duration timeout,
) async {
  int pick = picks.times.length;
  int send = picks.sent.length;
  Duration start = picks.now;
  String? body = await bodyOrTimeout(
    client.get(Uri.parse('/chat'), timeout: timeout),
  );
  Duration end = picks.now;
  expect(body, anyOf(isNull, 'b'));
  // The call ends at [start] + [timeout] or later. So the first target had
  // half of the time when it started in the first half.
  if (picks.sent.length == send) return false;
  if (picks.sent[send] - start > timeout ~/ 2) return false;
  if (body != null || picks.times.length == pick + 1) return true;
  Duration second = picks.times[pick + 1];
  return end - second < second - picks.times[pick];
}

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

  DoxHttpFallbackClient clientFor(
    List<DoxHttpTarget> targets, {
    DoxHttpClient? inner,
    int maxFailures = 3,
    Duration coolDown = const Duration(seconds: 30),
    Duration? hedgeAfter,
  }) {
    DoxHttpFallbackClient client = DoxHttpFallbackClient(
      inner ?? DoxHttpClient(),
      targets,
      maxFailures: maxFailures,
      coolDown: coolDown,
      hedgeAfter: hedgeAfter,
    );
    addTearDown(client.close);
    return client;
  }

  DoxHttpFallbackClient clientOf(
    List<Uri> bases, {
    DoxHttpClient? inner,
    int maxFailures = 3,
    Duration coolDown = const Duration(seconds: 30),
    Duration? hedgeAfter,
  }) {
    return clientFor(
      <DoxHttpTarget>[for (Uri base in bases) DoxHttpTarget(base)],
      inner: inner,
      maxFailures: maxFailures,
      coolDown: coolDown,
      hedgeAfter: hedgeAfter,
    );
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
      // The first target uses up all of it. When it was for the whole call,
      // the second one had no time.
      Future<bool> scenario() async {
        DoxHttpClient client = clientOf(<Uri>[slow.base, b.base]);
        String? body = await bodyOrTimeout(
          client.post(
            chat,
            body: 'hi',
            timeout: const Duration(milliseconds: 500),
          ),
        );
        // null: a pause used up the time of the second one too
        return body == 'b';
      }

      await untilOnTime(scenario);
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
      Picks picks = Picks();
      DoxHttpClient client = clientFor(<DoxHttpTarget>[
        picks.target('a', a.base),
        picks.target('slow', slow.base, timeout: soon),
      ]);
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        'GET',
        chat,
      );
      expect(res.statusCode, 503);
      expect(await res.bytesToString(), 'a');
      expect(picks.names, <String>['a', 'slow']);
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
        client.sendStreamed('GET', chat, abort: slow.asked()),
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
      await slow.asked();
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

    /// If the target [name] got more than [count] calls. Then a pause was so
    /// long that its cool-down was over again: checks that it was.
    bool triedAgain(Picks picks, String name, int count) {
      List<Duration> at = <Duration>[
        for (int i = 0; i < picks.names.length; i++)
          if (picks.names[i] == name) picks.times[i],
      ];
      for (int i = count; i < at.length; i++) {
        expect(at[i] - at[i - 1], greaterThanOrEqualTo(coolDown));
      }
      return at.length > count;
    }

    test('skips a target that keeps failing, then tries it again', () async {
      a.status = 500;
      Picks picks = Picks();
      DoxHttpClient client = clientFor(
        <DoxHttpTarget>[picks.target('a', a.base), DoxHttpTarget(b.base)],
        maxFailures: 2,
        coolDown: coolDown,
      );
      // two failures, then one try after each cool-down
      while (picks.times.length < 4) {
        expect((await client.get(chat)).body, 'b');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      List<Duration> at = picks.times;
      expect(at[2] - at[1], greaterThanOrEqualTo(coolDown));
      expect(at[3] - at[2], greaterThanOrEqualTo(coolDown));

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
      Future<bool> scenario() async {
        a
          ..status = 500
          ..before = null;
        Picks picks = Picks();
        DoxHttpClient client = clientFor(
          <DoxHttpTarget>[picks.target('a', a.base), DoxHttpTarget(b.base)],
          maxFailures: 1,
          coolDown: coolDown,
        );
        await client.get(chat);
        // it answers when the other calls are at b
        int others = b.requests + 3;
        int again = a.requests + 2;
        a
          ..status = 200
          ..before = () =>
              Future.any(<Future<void>>[b.asked(others), a.asked(again)]);
        await Future<void>.delayed(coolDown);
        List<DoxHttpClientResponse> all = await Future.wait(
          <Future<DoxHttpClientResponse>>[
            for (int i = 0; i < 4; i++) client.get(chat),
          ],
        );
        if (triedAgain(picks, 'a', 2)) return false;
        expect(
          <String>[for (DoxHttpClientResponse res in all) res.body]..sort(),
          <String>['a', 'b', 'b', 'b'],
        );
        return true;
      }

      await untilOnTime(scenario);
    });

    test('one call at a time tries it again in second place too', () async {
      Provider c = Provider('c');
      await c.start();
      Future<bool> scenario() async {
        a
          ..status = 500
          ..before = null;
        b
          ..status = 500
          ..before = null;
        Picks picks = Picks();
        DoxHttpClient client = clientFor(
          <DoxHttpTarget>[
            DoxHttpTarget(a.base),
            picks.target('b', b.base),
            DoxHttpTarget(c.base),
          ],
          maxFailures: 1,
          coolDown: coolDown,
        );
        expect((await client.get(chat)).body, 'c');
        await Future<void>.delayed(coolDown);
        a.status = 200;
        expect((await client.get(chat)).body, 'a');

        // The time of b is over, and all calls are at a when it fails. The
        // one that tries b waits there until the others are at c.
        int atA = a.requests + 10;
        int atC = c.requests + 9;
        int again = b.requests + 2;
        a
          ..status = 500
          ..before = () => a.asked(atA);
        b.before = () =>
            Future.any(<Future<void>>[c.asked(atC), b.asked(again)]);
        List<DoxHttpClientResponse> all = await Future.wait(
          <Future<DoxHttpClientResponse>>[
            for (int i = 0; i < 10; i++) client.get(chat),
          ],
        );
        for (DoxHttpClientResponse res in all) {
          expect(res.body, 'c');
        }
        return !triedAgain(picks, 'b', 2);
      }

      await untilOnTime(scenario);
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
        Future<bool> scenario() async {
          Picks picks = Picks();
          DoxHttpClient client = wrap(
            clientFor(<DoxHttpTarget>[
              picks.target('slow', slow.base),
              picks.target('b', b.base),
            ], inner: Sends(picks)),
          );
          for (int i = 0; i < 3; i++) {
            if (!await shortCall(client, picks, soon)) return false;
          }
          expect(picks.count('slow'), 3);
          for (int i = 0; i < 3; i++) {
            expect((await client.get(chat, timeout: limit)).body, 'b');
          }
          expect(picks.count('slow'), 3);
          return true;
        }

        await untilOnTime(scenario);
      });

      test('a timeout of a client around it starts the time again: '
          '$name', () async {
        RawProvider slow = RawProvider(silent);
        await slow.start();
        Future<bool> scenario() async {
          Picks picks = Picks();
          DoxHttpClient client = wrap(
            clientFor(
              <DoxHttpTarget>[
                picks.target('slow', slow.base),
                picks.target('b', b.base),
              ],
              inner: Sends(picks),
              maxFailures: 2,
              coolDown: coolDown,
            ),
          );
          for (int i = 0; i < 2; i++) {
            if (!await shortCall(client, picks, soon)) return false;
          }
          await Future<void>.delayed(coolDown);
          // this one looks at the target
          if (!await shortCall(client, picks, soon)) return false;
          expect(picks.count('slow'), 3);
          await bodyOrTimeout(
            client.get(chat, timeout: const Duration(seconds: 5)),
          );
          return !triedAgain(picks, 'slow', 3);
        }

        await untilOnTime(scenario);
      });
    }

    test('a target with little time left does not count', () async {
      RawProvider silentB = RawProvider(silent);
      await silentB.start();
      a
        ..status = 500
        ..before = () =>
            Future<void>.delayed(const Duration(milliseconds: 300));
      Future<bool> scenario() async {
        Picks picks = Picks();
        DoxHttpClient inner = clientFor(<DoxHttpTarget>[
          picks.target('a', a.base),
          picks.target('b', silentB.base),
        ], maxFailures: 1);
        await expectLater(
          PlainWrapper(inner)
              .get(chat, timeout: const Duration(milliseconds: 400)),
          failsWith(DoxHttpFailure.timeout),
        );
        // b must have less than half of the time
        Duration end = picks.now;
        List<Duration> at = picks.times;
        if (at.length < 2 || end - at[1] >= at[1] - at[0]) return false;
        // only a is in its cool-down, so b is the first one now
        await bodyOrTimeout(inner.get(chat, timeout: soon));
        if (at.length < 3) return false;
        expect(picks.names[2], 'b');
        return true;
      }

      await untilOnTime(scenario);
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
      Picks picks = Picks();
      DoxHttpClient client = clientFor(<DoxHttpTarget>[
        picks.target('dead', dead.base, timeout: soon),
        DoxHttpTarget(b.base),
      ]);
      // the first one goes into its cool-down
      for (int i = 0; i < 3; i++) {
        expect((await client.get(chat)).body, 'b');
      }
      expect(picks.names, hasLength(3));

      // the good one fails three times at the same moment
      int all3 = b.requests + 3;
      b
        ..status = 503
        ..before = () => b.asked(all3);
      List<DoxHttpClientResponse> all = await Future.wait(
        <Future<DoxHttpClientResponse>>[
          for (int i = 0; i < 3; i++) client.get(chat),
        ],
      );
      for (DoxHttpClientResponse res in all) {
        expect((res.statusCode, res.body), (503, 'b'));
      }
      expect(picks.names, hasLength(6));

      b
        ..status = 200
        ..before = null;
      for (int i = 0; i < 5; i++) {
        expect((await client.get(chat)).body, 'b');
      }
      expect(picks.names, hasLength(6));
    });

    test('an aborted last resort does not end it', () async {
      a.status = 500;
      DoxHttpClient client = clientOf(<Uri>[a.base, b.base], maxFailures: 2);
      await client.get(chat);
      await client.get(chat);
      a
        ..status = 200
        ..before = never;
      b.status = 503;
      await expectLater(
        client.sendStreamed('GET', chat, abort: a.asked(3)),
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
        ..before = never;
      await expectLater(
        client.sendStreamed('GET', chat, abort: a.asked(2)),
        failsWith(DoxHttpFailure.aborted),
      );
      a.before = null;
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
      Future<bool> scenario() async {
        Picks picks = Picks();
        DoxHttpClient client = clientFor(<DoxHttpTarget>[
          picks.target('a', a.base),
          picks.target('b', b.base),
        ], hedgeAfter: soon);
        Duration start = picks.now;
        expect((await client.get(chat)).body, 'a');
        // it was not fast: a hedge is right
        if (picks.now - start >= soon) return false;
        await Future<void>.delayed(soon * 2);
        expect(picks.names, <String>['a']);
        return true;
      }

      await untilOnTime(scenario);
    });

    test('a timeout of a client around it counts for the oldest one', () async {
      const Duration timeout = Duration(milliseconds: 400);
      RawProvider slow = RawProvider(silent);
      RawProvider second = RawProvider(silent);
      await slow.start();
      await second.start();
      Future<bool> scenario() async {
        Picks picks = Picks();
        // The hedge starts in the second half of the call. So only the first
        // target counts, in each order of the two timers. With a hedge in the
        // first half:
        // - The timer of the call is first: only the first target counts.
        // - The timer of the first target is first: that one counts, and the
        //   hedge is the oldest one when the call ends. It had half of the
        //   time, so it counts too.
        DoxHttpClient inner = clientFor(
          <DoxHttpTarget>[
            picks.target('slow', slow.base),
            picks.target('b', second.base),
          ],
          inner: Sends(picks),
          maxFailures: 1,
          hedgeAfter: const Duration(milliseconds: 250),
        );
        bool onTime = await shortCall(PlainWrapper(inner), picks, timeout);
        if (!onTime || picks.names.length < 2) return false;
        expect(picks.names, <String>['slow', 'b']);
        // slow is in its cool-down and b is not
        await bodyOrTimeout(inner.get(chat, timeout: soon));
        if (picks.names.length < 3) return false;
        expect(picks.names[2], 'b');
        return true;
      }

      await untilOnTime(scenario);
    });

    test('takes the faster answer and closes the slower request', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      DoxHttpClient client = clientOf(<Uri>[
        slow.base,
        b.base,
      ], hedgeAfter: soon);
      b.before = slow.asked;
      expect((await client.post(chat, body: 'hi')).body, 'b');
      await slow.closed.future.timeout(limit);
    });

    test('the same for a streamed call', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      b.before = slow.asked;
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
      RawProvider slow = RawProvider(silent);
      await slow.start();
      // it answers when the hedge is at the second one
      a.before = () => slow.asked(a.requests);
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
      // a answers when the client has the answer of b
      Completer<void> gotB = Completer<void>();
      bool isBad(DoxHttpClientResponseHead response) {
        if (response.statusCode == 200) return false;
        gotB.complete();
        return true;
      }

      a.before = () => gotB.future;
      b.status = 500;
      DoxHttpClient client = DoxHttpFallbackClient(
        DoxHttpClient(),
        <DoxHttpTarget>[DoxHttpTarget(a.base), DoxHttpTarget(b.base)],
        when: isBad,
        hedgeAfter: soon,
      );
      addTearDown(client.close);
      expect((await client.get(chat)).body, 'a');
      expect(b.got, hasLength(1));
    });

    test('at most two at a time, and a failed one is replaced', () async {
      const Duration timeout = Duration(milliseconds: 500);
      RawProvider slow = RawProvider(silent);
      RawProvider slower = RawProvider(silent);
      await slow.start();
      await slower.start();
      Picks picks = Picks();
      DoxHttpClient client = clientFor(<DoxHttpTarget>[
        picks.target('slow', slow.base, timeout: timeout),
        picks.target('slower', slower.base, timeout: timeout),
        picks.target('b', b.base),
      ], hedgeAfter: soon);
      expect((await client.get(chat)).body, 'b');
      expect(picks.names, <String>['slow', 'slower', 'b']);
      // the third one had to wait until the first one failed
      expect(picks.times[2] - picks.times[0], greaterThanOrEqualTo(timeout));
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
      await slow.closed.future.timeout(limit);
      expect(<int>[slow.requests, a.got.length], <int>[1, 1]);
    });

    test('a target that never answers is skipped after a while', () async {
      RawProvider slow = RawProvider(silent);
      await slow.start();
      Picks picks = Picks();
      DoxHttpClient client = clientFor(
        <DoxHttpTarget>[picks.target('slow', slow.base), DoxHttpTarget(b.base)],
        maxFailures: 2,
        hedgeAfter: soon,
      );
      for (int i = 0; i < 4; i++) {
        expect((await client.get(chat)).body, 'b');
      }
      expect(picks.names, hasLength(2));
    });

    test('a target that lost gets the call when the other fails', () async {
      a.before = never;
      Picks picks = Picks();
      DoxHttpClient client = clientFor(
        <DoxHttpTarget>[picks.target('a', a.base), DoxHttpTarget(b.base)],
        maxFailures: 2,
        hedgeAfter: soon,
      );
      expect((await client.get(chat)).body, 'b');
      expect((await client.get(chat)).body, 'b');
      // no hedge to a target in its cool-down
      b.before = () => Future<void>.delayed(soon * 3);
      expect((await client.get(chat)).body, 'b');
      expect(picks.names, hasLength(2));

      a.before = null;
      b
        ..before = null
        ..status = 429;
      expect((await client.get(chat)).body, 'a');
      expect(picks.names, hasLength(3));
    });

    test('only one hedge at a time tries a target again', () async {
      const Duration coolDown = Duration(milliseconds: 400);
      Provider c = Provider('c');
      await c.start();
      Future<bool> scenario() async {
        a
          ..status = 500
          ..before = null;
        b
          ..status = 500
          ..before = null;
        Picks picks = Picks();
        DoxHttpClient client = clientFor(
          <DoxHttpTarget>[
            DoxHttpTarget(a.base),
            picks.target('b', b.base),
            DoxHttpTarget(c.base),
          ],
          maxFailures: 1,
          coolDown: coolDown,
          hedgeAfter: soon,
        );
        expect((await client.get(chat)).body, 'c');
        a.status = 200;
        await Future<void>.delayed(coolDown);
        String body = (await client.get(chat)).body;
        // a was slow and a hedge went to b: its time starts again
        if (body != 'a' || picks.times.length > 1) return false;

        // b waits until the other hedge is at c
        int atC = c.requests + 1;
        int again = b.requests + 2;
        a.before = never;
        b
          ..status = 200
          ..before = () =>
              Future.any(<Future<void>>[c.asked(atC), b.asked(again)]);
        List<DoxHttpClientResponse> all = await Future.wait(
          <Future<DoxHttpClientResponse>>[client.get(chat), client.get(chat)],
        );
        if (picks.times.length > 2) {
          // a pause was so long that the cool-down was over again
          expect(
            picks.times[2] - picks.times[1],
            greaterThanOrEqualTo(coolDown),
          );
          return false;
        }
        expect(
          <String>[for (DoxHttpClientResponse res in all) res.body]..sort(),
          <String>['b', 'c'],
        );
        return true;
      }

      await untilOnTime(scenario);
    });

    test('all fail', () async {
      // a answers when the client has the answer of b
      Completer<void> gotB = Completer<void>();
      bool isBad(DoxHttpClientResponseHead response) {
        if (response.statusCode == 503) gotB.complete();
        return true;
      }

      a
        ..status = 500
        ..before = () => gotB.future;
      b.status = 503;
      DoxHttpClient client = DoxHttpFallbackClient(
        DoxHttpClient(),
        <DoxHttpTarget>[DoxHttpTarget(a.base), DoxHttpTarget(b.base)],
        when: isBad,
        hedgeAfter: soon,
      );
      addTearDown(client.close);
      expect((await client.get(chat)).statusCode, 500);
    });

    test('drops a late answer of a client that can not abort', () async {
      Completer<void> gate = Completer<void>();
      Completer<void> canceled = Completer<void>();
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
        await gate.future;
        StreamController<Uint8List> late = StreamController<Uint8List>(
          onCancel: canceled.complete,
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
      expect(canceled.isCompleted, isFalse);
      gate.complete();
      await canceled.future.timeout(limit);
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
      Completer<void> slowCame = Completer<void>();
      void serve(ServerTransportStream stream) {
        Future<void> onMessage(StreamMessage message) async {
          if (message is! HeadersStreamMessage) return;
          String path = utf8.decode(
            message.headers
                .firstWhere((Header h) => utf8.decode(h.name) == ':path')
                .value,
          );
          if (path == '/slow/chat') {
            stream.onTerminated = (int? code) {
              if (!reset.isCompleted) reset.complete(code);
            };
            if (!slowCame.isCompleted) slowCame.complete();
            return;
          }
          // the hedge wins when the slower request is at the server
          if (path == '/chat') await slowCame.future;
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
      DoxHttpClient inner = DoxHttpClient(
        trustedCertificates: await File('${dir.path}/cert.pem').readAsString(),
      );
      DoxHttpClient client = clientOf(
        <Uri>[base.resolve('/slow'), base],
        inner: inner,
        hedgeAfter: soon,
      );
      // now there is a connection, and both requests can share it
      expect((await inner.get(base)).body, 'fast');
      expect((await client.get(chat)).body, 'fast');
      // CANCEL of RFC 9113
      expect(await reset.future.timeout(limit), 8);
      expect((await client.get(chat)).body, 'fast');
      expect(connections, 1);
    });
  });
}
