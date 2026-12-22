import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_client/functions.dart' as fn;
import 'package:dox_http_client/dox_http_client.dart';
import 'package:dox_http_client/retry.dart';
import 'package:dox_http_client/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/retry.dart' as http_retry;
import 'package:http/testing.dart' as http_testing;
import 'package:test/test.dart';

/// A wrapper that adds a header and counts its requests.
class HeaderClient extends DoxHttpBaseClient {
  HeaderClient(this.inner);

  final DoxHttpClient inner;
  int count = 0;

  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) {
    count++;
    request.headers['x-a'] = 'wrapped';
    return inner.sendRequest(request);
  }

  @override
  void close() => inner.close();
}

/// A wrapper that sends each request with a client of its own.
class OneOffClient extends DoxHttpBaseClient {
  @override
  Duration get timeout => const Duration(milliseconds: 300);

  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) {
    return request.send();
  }
}

/// A wrapper that builds a new request, like the retry client of
/// package:http does.
class CopyClient extends DoxHttpBaseClient {
  CopyClient(this.inner, {this.timeout = const Duration(seconds: 30)});

  final DoxHttpClient inner;

  @override
  final Duration timeout;

  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) {
    DoxHttpStreamedRequest copy =
        DoxHttpStreamedRequest(
            request.method,
            request.url,
            abortTrigger: request.abortTrigger,
          )
          ..contentLength = request.contentLength
          ..followRedirects = request.followRedirects
          ..maxRedirects = request.maxRedirects
          ..persistentConnection = request.persistentConnection
          ..timeout = request.timeout
          ..headers.addAll(request.headers);
    request.finalize().listen(
      copy.sink.add,
      onError: copy.sink.addError,
      onDone: copy.sink.close,
      cancelOnError: true,
    );
    return inner.sendRequest(copy);
  }
}

/// Sends a new request when the first one gets a 401, and can hang after
/// the first answer.
class RefreshClient extends DoxHttpBaseClient {
  RefreshClient(
    this.inner, {
    this.timeout = const Duration(seconds: 30),
    this.hang = false,
  });

  final DoxHttpClient inner;
  final bool hang;

  @override
  final Duration timeout;

  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) async {
    DoxHttpClientStreamedResponse res = await inner.sendRequest(request);
    if (hang) await Completer<void>().future;
    if (res.statusCode != 401) return res;
    await res.body.drain<void>();
    DoxHttpRequest again = DoxHttpRequest(
      request.method,
      request.url,
      abortTrigger: request.abortTrigger,
    )..headers.addAll(request.headers);
    return inner.sendRequest(again);
  }
}

/// Forwards the request, with a short timeout of its own.
class ShortClient extends HeaderClient {
  ShortClient(super.inner);

  @override
  Duration get timeout => const Duration(milliseconds: 50);
}

/// Matches a failure of the client.
Matcher failsWith(DoxHttpFailure failure) {
  return throwsA(
    isA<DoxHttpClientException>().having(
      (DoxHttpClientException e) => e.failure,
      'failure',
      failure,
    ),
  );
}

/// A server that sees when the client closes a connection, also while an
/// answer is not at its end. `dart:io` does not see that. It answers
/// `answers` in sequence, then nothing.
class RawServer {
  RawServer(this._socket, this.answers) {
    _socket.listen(_onSocket);
  }

  static Future<RawServer> start(List<String> answers) async {
    return RawServer(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      answers,
    );
  }

  final ServerSocket _socket;
  final List<String> answers;
  int requests = 0;
  int open = 0;

  Uri get url => Uri.parse('http://127.0.0.1:${_socket.port}/');

  void _onSocket(Socket socket) {
    open++;
    socket.listen(
      (Uint8List _) {
        requests++;
        if (answers.isNotEmpty) socket.write(answers.removeAt(0));
      },
      onDone: () {
        open--;
        socket.destroy();
      },
      onError: (Object _) {},
    );
    socket.done.ignore();
  }

  Future<void> close() => _socket.close();

  /// Waits until [test] is true.
  Future<void> until(bool Function() test) async {
    for (int i = 0; i < 250; i++) {
      if (test()) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    fail('$requests requests, $open open connections');
  }
}

/// An answer whose body does not end.
String halfAnswer(int status) {
  return 'HTTP/1.1 $status X\r\ncontent-length: 100\r\n\r\nfirst';
}

void main() {
  late HttpServer server;
  late Uri base;
  late DoxHttpClient client;

  /// The requests that the server got, as `METHOD /path`.
  List<String> got = <String>[];

  /// `/flaky` answers 503 until it got this many requests more.
  int failures = 0;

  List<String> hooks = <String>[];

  Future<void> onRequest(HttpRequest req) async {
    got.add('${req.method} ${req.uri.path}');
    HttpResponse res = req.response;
    BytesBuilder body = BytesBuilder();
    try {
      await for (Uint8List part in req) {
        body.add(part);
      }
    } on HttpException {
      return;
    }
    switch (req.uri.path) {
      case '/redirect' || '/see-other':
        res.statusCode = req.uri.path == '/redirect' ? 302 : 303;
        res.headers.set('location', '/echo');
      case '/temporary':
        res.statusCode = 307;
        res.headers.set('location', '/echo');
      case '/hang':
        return;
      case '/stall':
        res.bufferOutput = false;
        res.write('first');
        await res.flush();
        return;
      case '/drop':
        Socket socket = await res.detachSocket(writeHeaders: false);
        socket.destroy();
        return;
      case '/missing':
        res.statusCode = 404;
        res.write('gone');
      case '/close':
        res.persistentConnection = false;
        res.write('bye');
      case '/cookies':
        res.headers
          ..add(
            'set-cookie',
            'a=1; expires=Wed, 21 Oct 2026 07:28:00 GMT; path=/',
          )
          ..add('set-cookie', 'b=2; HttpOnly')
          ..add('x-list', 'one, two')
          ..add('x-list', 'three');
        res.write('ok');
      case '/type':
        String? type = req.uri.queryParameters['type'];
        if (type == null) {
          res.headers.removeAll('content-type');
        } else {
          res.headers.set('content-type', type);
        }
        res.add(base64Url.decode(req.uri.queryParameters['body']!));
      case '/flaky' when failures > 0:
        failures--;
        res.statusCode = 503;
        res.headers.set('retry-after', '0');
      default:
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode(<String, Object?>{
            'method': req.method,
            'path': req.uri.path,
            'type': req.headers.value('content-type'),
            'length': req.headers.value('content-length'),
            'x-a': req.headers.value('x-a'),
            'body': base64.encode(body.takeBytes()),
          }),
        );
    }
    await res.close();
  }

  void onHook(
    String method,
    Uri url,
    Map<String, String> headers,
    DoxHttpClientResponseHead? res,
    Duration elapsed,
  ) {
    hooks.add('$method ${url.path} ${headers['x-hook']} ${res?.statusCode}');
  }

  Map<String, String>? addHook(
    String method,
    Uri url,
    Map<String, String>? headers,
  ) {
    return <String, String>{...?headers, 'x-hook': 'yes'};
  }

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(onRequest);
    base = Uri.parse('http://127.0.0.1:${server.port}');
    got.clear();
    hooks.clear();
    failures = 0;
    client = DoxHttpClient();
  });
  tearDown(() {
    client.close();
    server.close(force: true).ignore();
    DoxHttpClient.requestHeaders = null;
    DoxHttpClient.requestListener = null;
  });

  /// Waits until the server has at most [most] open connections.
  Future<void> connections(int most) async {
    for (int i = 0; i < 150; i++) {
      if (server.connectionsInfo().total <= most) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    fail('${server.connectionsInfo().total} connections are open');
  }

  Future<Map<String, dynamic>> echo(
    Future<DoxHttpClientStreamedResponse> answer,
  ) async {
    return (await DoxHttpClientResponse.fromStream(await answer)).json();
  }

  String text(Map<String, dynamic> answer) {
    return utf8.decode(base64.decode(answer['body'] as String));
  }

  group('DoxHttpMockClient', () {
    late DoxHttpRequest seen;

    Future<DoxHttpClientResponse> answer(DoxHttpRequest request) async {
      seen = request;
      return DoxHttpClientResponse(
        '{"id":1}',
        201,
        headers: <String, String>{'Content-Type': 'application/json'},
        reasonPhrase: 'Created',
      );
    }

    test('works for each method of a client', () async {
      DoxHttpClient fake = DoxHttpMockClient(answer);
      DoxHttpClientResponse res = await fake.post(
        Uri.parse('http://x.test/a'),
        body: 'hé',
      );
      expect(res.statusCode, 201);
      expect(res.reasonPhrase, 'Created');
      expect(res.headers['content-type'], 'application/json');
      expect(await res.json(), <String, dynamic>{'id': 1});
      expect(res.url, Uri.parse('http://x.test/a'));
      expect(res.request, same(seen));
      expect(seen.method, 'POST');
      expect(seen.body, 'hé');
      expect(seen.headers['content-type'], 'text/plain; charset=utf-8');

      Uri url = Uri.parse('http://x.test/b');
      await fake.get(url, timeout: const Duration(seconds: 3));
      expect(seen.method, 'GET');
      expect(seen.timeout, const Duration(seconds: 3));
      await fake.head(url);
      expect(seen.method, 'HEAD');
      await fake.put(url, body: <String, String>{'a': '1'});
      expect(seen.bodyFields, <String, String>{'a': '1'});
      await fake.patch(url, body: <int>[1, 2]);
      expect(seen.bodyBytes, <int>[1, 2]);
      await fake.delete(url);
      expect(seen.method, 'DELETE');
      await fake.send('OPTIONS', url, bodyBytes: Uint8List(3));
      expect(seen.method, 'OPTIONS');
      expect(seen.contentLength, 3);
      expect(await fake.read(url), '{"id":1}');
      expect((await fake.readBytes(url)).length, 8);
      DoxHttpClientStreamedResponse streamed = await fake.sendStreamed(
        'PUT',
        url,
        body: Stream<List<int>>.fromIterable(<List<int>>[
          <int>[1],
          <int>[2, 3],
        ]),
        contentLength: 3,
      );
      expect(await streamed.bytesToString(), '{"id":1}');
      expect(seen.bodyBytes, <int>[1, 2, 3]);
      expect(
        () => fake.sendStreamed('PUT', url, contentLength: 3),
        throwsArgumentError,
      );
      expect(
        fake.send('PUT', url, body: 'a', bodyBytes: Uint8List(1)),
        throwsArgumentError,
      );
    });

    test('works in request.send(client:)', () async {
      DoxHttpClient fake = DoxHttpMockClient(answer);
      DoxHttpMultipartRequest req = DoxHttpMultipartRequest(
        'POST',
        Uri.parse('http://x.test/form'),
      )..fields['a'] = 'b';
      DoxHttpClientStreamedResponse res = await req.send(client: fake);
      expect(res.statusCode, 201);
      expect(seen.headers['content-type'], startsWith('multipart/form-data'));
      expect(seen.body, contains('name="a"'));
      expect(got, isEmpty);
    });

    test('streaming, and no hook runs', () async {
      DoxHttpClient.requestListener = onHook;
      Future<DoxHttpClientStreamedResponse> stream(
        DoxHttpBaseRequest request,
        Stream<List<int>> body,
      ) async {
        // the bytes of the request, twice
        List<List<int>> parts = await body.toList();
        return DoxHttpClientStreamedResponse(
          Stream<List<int>>.fromIterable(<List<int>>[...parts, ...parts]),
          200,
        );
      }

      DoxHttpClient fake = DoxHttpMockClient.streaming(stream);
      DoxHttpClientResponse res = await fake.post(base, body: 'ab');
      expect(res.body, 'abab');
      expect(hooks, isEmpty);
    });
  });

  group('built answers', () {
    test('have the values of package:http', () {
      Map<String, String> headers = <String, String>{
        'content-type': 'text/plain; charset=iso-8859-1',
      };
      http.Response theirs = http.Response(
        'é',
        302,
        headers: headers,
        isRedirect: true,
        persistentConnection: false,
        reasonPhrase: 'Found',
      );
      DoxHttpClientResponse ours = DoxHttpClientResponse(
        'é',
        302,
        headers: headers,
        isRedirect: true,
        persistentConnection: false,
        reasonPhrase: 'Found',
      );
      expect(ours.bodyBytes, theirs.bodyBytes);
      expect(ours.body, theirs.body);
      expect(ours.contentLength, theirs.contentLength);
      expect(ours.isRedirect, theirs.isRedirect);
      expect(ours.persistentConnection, theirs.persistentConnection);
      expect(ours.reasonPhrase, theirs.reasonPhrase);
      expect(ours.request, isNull);
      expect(() => DoxHttpClientResponse('', 99), throwsArgumentError);
      expect(
        () => DoxHttpClientStreamedResponse(
          const Stream<List<int>>.empty(),
          200,
          contentLength: -1,
        ),
        throwsArgumentError,
      );
    });

    test('fromStream keeps all values', () async {
      DoxHttpRequest req = DoxHttpRequest('GET', base);
      DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
        DoxHttpClientStreamedResponse(
          Stream<List<int>>.value(<int>[104, 105]),
          200,
          contentLength: 2,
          request: req,
          headers: <String, String>{'X-A': 'a'},
          persistentConnection: false,
          reasonPhrase: 'Fine',
        ),
      );
      expect(res.body, 'hi');
      expect(res.request, same(req));
      expect(res.url, base);
      expect(res.header('X-a'), 'a');
      expect(res.persistentConnection, isFalse);
      expect(res.reasonPhrase, 'Fine');
      expect(DoxHttpClientResponse.bytes(<int>[1], 200).bodyBytes, <int>[1]);
    });
  });

  group('DoxHttpBaseClient', () {
    test('adds a header to each request, hooks run once', () async {
      DoxHttpClient.requestHeaders = addHook;
      DoxHttpClient.requestListener = onHook;
      HeaderClient wrapper = HeaderClient(client);
      Map<String, dynamic> a = await (await wrapper.post(
        base.resolve('/a'),
        body: 'x',
      )).json();
      expect(a['x-a'], 'wrapped');
      expect(a['length'], '1');
      expect(text(a), 'x');
      Map<String, dynamic> b = await echo(
        DoxHttpRequest('GET', base.resolve('/b')).send(client: wrapper),
      );
      expect(b['x-a'], 'wrapped');
      Map<String, dynamic> c = await echo(
        wrapper.sendStreamed(
          'PUT',
          base.resolve('/c'),
          body: Stream<List<int>>.value(<int>[104, 105]),
        ),
      );
      expect(c['x-a'], 'wrapped');
      expect(text(c), 'hi');
      await client.get(base.resolve('/d'));
      expect(wrapper.count, 3);
      expect(hooks, <String>[
        'POST /a yes 200',
        'GET /b yes 200',
        'PUT /c yes 200',
        'GET /d yes 200',
      ]);
    });

    test('a call has the redirects and options of the inner client', () async {
      HeaderClient wrapper = HeaderClient(client);
      // a direct POST follows; a request object does not
      for (DoxHttpClient one in <DoxHttpClient>[client, wrapper]) {
        DoxHttpClientResponse res = await one.post(
          base.resolve('/temporary'),
          body: 'again',
        );
        expect(res.statusCode, 200);
        expect(text(await res.json()), 'again');
        expect(res.request?.url.path, '/temporary');
        expect(res.url.path, '/echo');
        DoxHttpClientStreamedResponse streamed = await one.sendStreamed(
          'DELETE',
          base.resolve('/temporary'),
        );
        expect(streamed.statusCode, 200);
        await streamed.body.drain<void>();
        await expectLater(
          one.send('GET', base.resolve('/redirect'), maxRedirects: 0),
          failsWith(DoxHttpFailure.tooManyRedirects),
        );
      }
      DoxHttpClient stay = DoxHttpClient(followRedirects: false);
      addTearDown(stay.close);
      wrapper = HeaderClient(stay);
      expect((await wrapper.get(base.resolve('/redirect'))).statusCode, 302);
      DoxHttpClientStreamedResponse object = await DoxHttpRequest(
        'GET',
        base.resolve('/redirect'),
      ).send(client: wrapper);
      expect(object.statusCode, 302);
      await object.body.drain<void>();
    });

    test('the timeout of a call is for the whole answer', () async {
      HeaderClient wrapper = HeaderClient(client);
      Duration short = const Duration(milliseconds: 200);
      await expectLater(
        wrapper.get(base.resolve('/hang'), timeout: short),
        failsWith(DoxHttpFailure.timeout),
      );
      await expectLater(
        wrapper.get(base.resolve('/stall'), timeout: short),
        failsWith(DoxHttpFailure.timeout),
      );
      DoxHttpRequest req = DoxHttpRequest('GET', base.resolve('/hang'))
        ..timeout = short;
      await expectLater(
        req.send(client: client),
        failsWith(DoxHttpFailure.timeout),
      );
    });
  });

  group('the timeout with a wrapper that has no inner client', () {
    test('stops the one-off client', () async {
      ServerSocket raw = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(raw.close);
      Completer<void> closed = Completer<void>();
      raw.listen((Socket socket) {
        // never answers
        socket.listen(
          null,
          onDone: closed.complete,
          onError: (Object _) => closed.complete(),
          cancelOnError: true,
        );
      });
      await expectLater(
        OneOffClient()
            .get(Uri.parse('http://127.0.0.1:${raw.port}/'))
            .timeout(const Duration(seconds: 5)),
        throwsA(
          isA<DoxHttpClientException>().having(
            (DoxHttpClientException e) => e.failure,
            'failure',
            DoxHttpFailure.timeout,
          ),
        ),
      );
      await closed.future.timeout(const Duration(seconds: 5));
    });
  });

  group('the timeout with a wrapper that copies the request', () {
    const Duration short = Duration(milliseconds: 200);

    Future<RawServer> stalled(int count) async {
      RawServer raw = await RawServer.start(<String>[
        for (int i = 0; i < count; i++) halfAnswer(200),
      ]);
      addTearDown(raw.close);
      return raw;
    }

    test('is for the whole answer', () async {
      RawServer raw = await stalled(1);
      await expectLater(
        CopyClient(client)
            .get(raw.url, timeout: short)
            .timeout(const Duration(seconds: 5)),
        failsWith(DoxHttpFailure.timeout),
      );
      await raw.until(() => raw.open == 0);
    });

    test('is that of the wrapper when the call gives none', () async {
      RawServer raw = await stalled(1);
      await expectLater(
        CopyClient(
          client,
          timeout: short,
        ).get(raw.url).timeout(const Duration(seconds: 5)),
        failsWith(DoxHttpFailure.timeout),
      );
      await raw.until(() => raw.open == 0);
      expect(
        DoxHttpMockClient((DoxHttpRequest _) async => throw '').timeout,
        client.timeout,
      );
    });

    test('is for each try of a retry client', () async {
      RawServer raw = await stalled(2);
      DoxHttpClient retry = DoxHttpRetryClient(
        CopyClient(client, timeout: short),
        retries: 1,
        delay: (int count) => short,
        whenError: (Object error, StackTrace trace) => true,
      );
      // a default timeout of a wrapper around it does not stop the second
      // try, but a timeout of a call of that wrapper does
      List<(DoxHttpClient, Duration?, int)> cases =
          <(DoxHttpClient, Duration?, int)>[
            (retry, short, 2),
            (retry, null, 2),
            (HeaderClient(retry), null, 2),
            (ShortClient(retry), null, 2),
            (HeaderClient(retry), short, 1),
          ];
      for ((DoxHttpClient, Duration?, int) one in cases) {
        raw.answers
          ..clear()
          ..addAll(<String>[halfAnswer(200), halfAnswer(200)]);
        raw.requests = 0;
        await expectLater(
          one.$1
              .get(raw.url, timeout: one.$2)
              .timeout(const Duration(seconds: 5)),
          failsWith(DoxHttpFailure.timeout),
        );
        await Future<void>.delayed(short * 2);
        expect(raw.requests, one.$3);
        await raw.until(() => raw.open == 0);
      }
    });

    test('is for all requests of a wrapper', () async {
      const String denied = 'HTTP/1.1 401 X\r\ncontent-length: 0\r\n\r\n';
      // no timeout of its own, so only the call can stop a request
      DoxHttpClient open = DoxHttpClient(timeout: Duration.zero);
      addTearDown(open.close);
      for (Duration? explicit in <Duration?>[short, null]) {
        // null: the timeout of the wrapper
        for (String second in <String>['', halfAnswer(200)]) {
          for (bool retried in <bool>[false, true]) {
            RawServer raw = await RawServer.start(<String>[
              denied,
              second,
              denied,
              second,
            ]);
            addTearDown(raw.close);
            DoxHttpClient one = RefreshClient(open, timeout: short);
            if (retried) {
              one = DoxHttpRetryClient(
                one,
                retries: 1,
                delay: (int count) => Duration.zero,
                whenError: (Object error, StackTrace trace) => true,
              );
            }
            await expectLater(
              one
                  .get(raw.url, timeout: explicit)
                  .timeout(const Duration(seconds: 3)),
              failsWith(DoxHttpFailure.timeout),
              reason: '$explicit "$second" $retried',
            );
            expect(raw.requests, retried ? 4 : 2);
            await raw.until(() => raw.open == 0);
          }
        }
        await expectLater(
          RefreshClient(client, timeout: short, hang: true)
              .get(base.resolve('/a'), timeout: explicit)
              .timeout(const Duration(seconds: 3)),
          failsWith(DoxHttpFailure.timeout),
        );
      }
    });

    test('gives the connection back before the head', () async {
      DoxHttpClient one = DoxHttpClient(
        timeout: Duration.zero,
        maxConnectionsPerHost: 1,
      );
      addTearDown(one.close);
      RawServer raw = await RawServer.start(<String>['']);
      addTearDown(raw.close);
      await expectLater(
        CopyClient(one, timeout: short).get(raw.url),
        failsWith(DoxHttpFailure.timeout),
      );
      await raw.until(() => raw.open == 0);
      raw.answers.add('HTTP/1.1 200 X\r\ncontent-length: 2\r\n\r\nok');
      expect(
        (await one.get(raw.url, timeout: const Duration(seconds: 3))).body,
        'ok',
      );
    });

    test('does not send a request after it', () async {
      Completer<void> token = Completer<void>();
      DoxHttpClient late = DoxHttpMockClient.streaming((
        DoxHttpBaseRequest req,
        Stream<List<int>> body,
      ) async {
        await token.future;
        return DoxHttpRequest(
          req.method,
          req.url,
          abortTrigger: req.abortTrigger,
        ).send(client: client);
      });
      await expectLater(
        late.get(base, timeout: short),
        failsWith(DoxHttpFailure.timeout),
      );
      token.complete();
      await Future<void>.delayed(short);
      expect(got, isEmpty);
    });

    test('of an upload that stalls, in a retry client', () async {
      DoxHttpClient quick = DoxHttpClient(timeout: short);
      addTearDown(quick.close);
      StreamController<List<int>> body = StreamController<List<int>>();
      Future<void> check = expectLater(
        DoxHttpRetryClient(quick)
            .sendStreamed('PUT', base, body: body.stream)
            .timeout(const Duration(seconds: 3)),
        failsWith(DoxHttpFailure.timeout),
      );
      // each part starts it again
      for (int i = 0; i < 4; i++) {
        body.add(<int>[i]);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      await check;
      await body.close().timeout(const Duration(seconds: 2));
      DoxHttpStreamedRequest empty = DoxHttpStreamedRequest('PUT', base)
        ..contentLength = 0;
      await expectLater(
        empty.send(client: quick).timeout(const Duration(seconds: 3)),
        failsWith(DoxHttpFailure.timeout),
      );
      expect(got, isEmpty);
    });

    test('a late answer or error is dropped', () async {
      RawServer raw = await stalled(1);
      Completer<DoxHttpClientStreamedResponse> late =
          Completer<DoxHttpClientStreamedResponse>();
      DoxHttpClient fake = DoxHttpMockClient.streaming(
        (DoxHttpBaseRequest req, Stream<List<int>> body) => late.future,
      );
      await expectLater(
        fake.get(raw.url, timeout: short),
        failsWith(DoxHttpFailure.timeout),
      );
      late.complete(client.sendStreamed('GET', raw.url));
      await raw.until(() => raw.requests == 1);
      await raw.until(() => raw.open == 0);

      Completer<DoxHttpClientStreamedResponse> failed =
          Completer<DoxHttpClientStreamedResponse>();
      fake = DoxHttpMockClient.streaming(
        (DoxHttpBaseRequest req, Stream<List<int>> body) => failed.future,
      );
      await expectLater(
        fake.get(raw.url, timeout: short),
        failsWith(DoxHttpFailure.timeout),
      );
      failed.completeError(StateError('late'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    test('a request that is forwarded has that of the inner client', () async {
      DoxHttpClient slow = DoxHttpMockClient((DoxHttpRequest _) async {
        await Future<void>.delayed(short);
        return DoxHttpClientResponse('ok', 200);
      });
      // Duration.zero is no timeout
      expect((await slow.get(base, timeout: Duration.zero)).body, 'ok');
      RawServer raw = await RawServer.start(<String>[]);
      addTearDown(raw.close);
      await expectLater(
        ShortClient(client)
            .get(raw.url)
            .timeout(const Duration(milliseconds: 400)),
        throwsA(isA<TimeoutException>()),
      );
      client.close();
    });
  });

  test('a new request does not follow when the client must not', () async {
    DoxHttpClient stay = DoxHttpClient(followRedirects: false);
    addTearDown(stay.close);
    DoxHttpClient wrapper = CopyClient(stay);
    expect((await wrapper.get(base.resolve('/redirect'))).statusCode, 302);
    expect(
      (await stay.send(
        'GET',
        base.resolve('/redirect'),
        followRedirects: true,
      )).statusCode,
      200,
    );
  });

  test('a call with a body stream never follows', () async {
    Uri url = base.resolve('/temporary');
    List<DoxHttpClient> clients = <DoxHttpClient>[
      client,
      HeaderClient(client),
      DoxHttpRetryClient(client),
      HeaderClient(DoxHttpRetryClient(client)),
    ];
    for (DoxHttpClient one in clients) {
      for (int? length in <int?>[0, null]) {
        DoxHttpClientStreamedResponse res = await one.sendStreamed(
          'PUT',
          url,
          body: const Stream<List<int>>.empty(),
          contentLength: length,
        );
        expect(res.statusCode, 307, reason: '${one.runtimeType} $length');
        await res.body.drain<void>();
      }
      Map<String, dynamic> sent = await echo(
        one.sendStreamed(
          'DELETE',
          base,
          body: const Stream<List<int>>.empty(),
          contentLength: 0,
        ),
      );
      expect(sent['length'], '0', reason: '${one.runtimeType}');
    }
  });

  test('an empty body is the same through a wrapper', () async {
    for (String? body in <String?>[null, '']) {
      Map<String, dynamic> direct = await (await client.send(
        'DELETE',
        base,
        body: body,
      )).json();
      expect(direct['length'], body == null ? null : '0');
      DoxHttpRetryClient retry = DoxHttpRetryClient(client);
      for (DoxHttpClient one in <DoxHttpClient>[HeaderClient(client), retry]) {
        Map<String, dynamic> wrapped = await (await one.send(
          'DELETE',
          base,
          body: body,
        )).json();
        expect(wrapped['length'], direct['length']);
        expect(wrapped['type'], direct['type']);
      }
    }
  });

  group('abortTrigger', () {
    test('that is complete stops the request before it goes out', () async {
      List<DoxHttpBaseRequest> requests = <DoxHttpBaseRequest>[
        DoxHttpRequest('GET', base, abortTrigger: Future<void>.value()),
        DoxHttpStreamedRequest('PUT', base, abortTrigger: Future<void>.value()),
        DoxHttpMultipartRequest(
          'POST',
          base,
          abortTrigger: Future<void>.value(),
        ),
      ];
      for (DoxHttpBaseRequest req in requests) {
        await expectLater(
          req.send(client: client),
          failsWith(DoxHttpFailure.aborted),
        );
        if (req is DoxHttpStreamedRequest) {
          await req.sink.close().timeout(const Duration(seconds: 2));
        }
      }
      expect(got, isEmpty);
    });

    test('before the head', () async {
      RawServer raw = await RawServer.start(<String>[]);
      addTearDown(raw.close);
      Completer<void> abort = Completer<void>();
      Future<void> check = expectLater(
        DoxHttpRequest(
          'GET',
          raw.url,
          abortTrigger: abort.future,
        ).send(client: client),
        failsWith(DoxHttpFailure.aborted),
      );
      await raw.until(() => raw.requests == 1);
      expect(raw.open, 1);
      abort.complete();
      await check;
      await raw.until(() => raw.open == 0);
    });

    test('during the body', () async {
      RawServer raw = await RawServer.start(<String>[halfAnswer(200)]);
      addTearDown(raw.close);
      Completer<void> abort = Completer<void>();
      DoxHttpClientStreamedResponse res = await DoxHttpRequest(
        'GET',
        raw.url,
        abortTrigger: abort.future,
      ).send(client: client);
      StreamIterator<Uint8List> parts = StreamIterator<Uint8List>(res.body);
      expect(await parts.moveNext(), isTrue);
      expect(utf8.decode(parts.current), 'first');
      abort.complete();
      await expectLater(parts.moveNext(), failsWith(DoxHttpFailure.aborted));
      await raw.until(() => raw.open == 0);
    });

    test('while a body of length 0 stays open', () async {
      Completer<void> abort = Completer<void>();
      DoxHttpStreamedRequest req = DoxHttpStreamedRequest(
        'PUT',
        base,
        abortTrigger: abort.future,
      )..contentLength = 0;
      Future<void> check = expectLater(
        req.send(client: client),
        failsWith(DoxHttpFailure.aborted),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      abort.complete();
      await check;
      expect(got, isEmpty);
    });
  });

  group('functions.dart', () {
    test('sends one request and closes', () async {
      Uri url = base.resolve('/f');
      Map<String, String> headers = <String, String>{'x-a': 'a'};
      expect((await (await fn.get(url, headers: headers)).json())['x-a'], 'a');
      expect((await fn.head(url)).body, '');
      expect(text(await (await fn.post(url, body: 'p')).json()), 'p');
      expect(text(await (await fn.put(url, body: <int>[112])).json()), 'p');
      Map<String, dynamic> form = await (await fn.patch(
        url,
        body: <String, String>{'a': 'é'},
        encoding: latin1,
      )).json();
      expect(text(form), 'a=%E9');
      expect((await (await fn.delete(url)).json())['method'], 'DELETE');
      expect(await fn.read(url), contains('"GET"'));
      expect(await fn.readBytes(url), isNotEmpty);
      await expectLater(
        fn.read(base.resolve('/missing')),
        throwsA(isA<fn.DoxHttpStatusException>()),
      );
      await connections(0);
    });
  });

  group('body and encoding', () {
    /// Sends the same body with package:http and with dox. Gives what the
    /// server got.
    Future<List<Map<String, dynamic>>> both(
      Object? body, {
      Encoding? encoding,
      Map<String, String>? headers,
    }) async {
      Uri url = base.resolve('/same');
      http.Response theirs = await http.post(
        url,
        headers: headers,
        body: body,
        encoding: encoding,
      );
      DoxHttpClientResponse ours = await client.post(
        url,
        headers: headers,
        body: body,
        encoding: encoding,
      );
      return <Map<String, dynamic>>[
        jsonDecode(theirs.body) as Map<String, dynamic>,
        await ours.json(),
      ];
    }

    test('is the same as in package:http', () async {
      Map<String, String> latin = <String, String>{
        'Content-Type': 'text/plain; charset=iso-8859-1',
      };
      Map<String, String> html = <String, String>{'content-type': 'text/html'};
      List<List<Map<String, dynamic>>> pairs = <List<Map<String, dynamic>>>[
        await both('café'),
        await both('café', headers: latin),
        await both('café', encoding: latin1),
        await both('café', encoding: latin1, headers: html),
        await both(<int>[1, 2, 255]),
        await both(<dynamic>[1, 2]),
        await both(<String, String>{'a b': 'é&', 'c': ''}),
        await both(<String, String>{'a': 'é'}, encoding: latin1),
        await both(null),
      ];
      for (List<Map<String, dynamic>> pair in pairs) {
        expect(pair[1], pair[0]);
      }
    });

    test('encoding changes the content type like package:http', () async {
      Map<String, String> type(String value) {
        return <String, String>{'content-type': value};
      }

      Map<String, String> fields = <String, String>{'a': 'é'};
      List<List<Map<String, dynamic>>> pairs = <List<Map<String, dynamic>>>[
        await both('é', encoding: latin1, headers: type('application/json')),
        await both(<int>[1], encoding: latin1, headers: type('image/png')),
        await both(
          fields,
          encoding: latin1,
          headers: type('application/x-www-form-urlencoded'),
        ),
        await both(<int>[1], encoding: latin1, headers: type('text/plain')),
        await both(
          'é',
          encoding: latin1,
          headers: type('application/json; charset=utf-8'),
        ),
        await both(null, encoding: latin1, headers: type('text/plain')),
      ];
      for (List<Map<String, dynamic>> pair in pairs) {
        expect(pair[1], pair[0]);
      }
    });

    test('has the errors of package:http', () async {
      await expectLater(client.post(base, body: 5), throwsArgumentError);
      await expectLater(
        client.post(
          base,
          headers: <String, String>{'content-type': 'text/plain'},
          body: <String, String>{'a': 'b'},
        ),
        throwsStateError,
      );
      await expectLater(
        client.put(base, body: <int>[1], bodyBytes: Uint8List(1)),
        throwsArgumentError,
      );
    });

    test('a text call that worked before still works', () async {
      Map<String, dynamic> unknown = await (await client.post(
        base,
        headers: <String, String>{'content-type': 'text/plain; charset=nope'},
        body: 'é',
      )).json();
      expect(text(unknown), 'é');
      Map<String, dynamic> wide = await (await client.post(
        base,
        headers: <String, String>{'content-type': 'text/a; charset=latin1'},
        body: '☕',
      )).json();
      expect(text(wide), '☕');
      Map<String, dynamic> html = await (await client.post(
        base,
        headers: <String, String>{'content-type': 'text/html'},
        bodyBytes: utf8.encode('é'),
      )).json();
      expect(html['type'], 'text/html');
    });
  });

  test('read and readBytes throw for a status of 400 or more', () async {
    Uri url = base.resolve('/missing');
    expect(await client.read(base.resolve('/a')), contains('/a'));
    expect(await client.readBytes(base.resolve('/a')), isNotEmpty);
    await expectLater(client.readBytes(url), throwsA(isA<IOException>()));
    await expectLater(
      client.read(url),
      throwsA(
        isA<DoxHttpStatusException>()
            .having((DoxHttpStatusException e) => e.statusCode, 'status', 404)
            .having(
              (DoxHttpStatusException e) => '$e',
              'text',
              contains('Request to $url failed with status 404: Not Found.'),
            ),
      ),
    );
  });

  group('answer fields', () {
    test('are those of package:http', () async {
      http.Client theirs = http.Client();
      addTearDown(theirs.close);
      List<(String, String)> cases = <(String, String)>[
        ('GET', '/a'),
        ('HEAD', '/a'),
        ('GET', '/close'),
        ('GET', '/cookies'),
        ('GET', '/redirect'),
        ('POST', '/redirect'),
        ('POST', '/see-other'),
        ('PUT', '/see-other'),
      ];
      for ((String, String) one in cases) {
        Uri url = base.resolve(one.$2);
        http.Request a = http.Request(one.$1, url)..followRedirects = false;
        DoxHttpRequest b = DoxHttpRequest(one.$1, url)..followRedirects = false;
        http.StreamedResponse ref = await theirs.send(a);
        DoxHttpClientStreamedResponse res = await client.sendRequest(b);
        String reason = '$one';
        expect(res.request, same(b), reason: reason);
        expect(res.contentLength, ref.contentLength, reason: reason);
        expect(res.isRedirect, ref.isRedirect, reason: reason);
        expect(
          res.persistentConnection,
          ref.persistentConnection,
          reason: reason,
        );
        for (String name in <String>['set-cookie', 'x-list']) {
          expect(
            res.headersSplitValues[name],
            ref.headersSplitValues[name],
            reason: reason,
          );
        }
        http.Response refWhole = await http.Response.fromStream(ref);
        DoxHttpClientResponse whole = await DoxHttpClientResponse.fromStream(
          res,
        );
        expect(whole.contentLength, refWhole.contentLength, reason: reason);
        expect(whole.isRedirect, refWhole.isRedirect, reason: reason);
        expect(whole.request, same(b), reason: reason);
      }
    });

    test('set-cookie splits at each cookie only', () async {
      DoxHttpClientResponse res = await client.get(base.resolve('/cookies'));
      expect(res.headersSplitValues['set-cookie'], <String>[
        'a=1; expires=Wed, 21 Oct 2026 07:28:00 GMT; path=/',
        'b=2; HttpOnly',
      ]);
      expect(res.headersSplitValues['x-list'], <String>['one', 'two', 'three']);
    });

    test('request of a plain call', () async {
      DoxHttpClientResponse res = await client.post(
        base.resolve('/a'),
        headers: <String, String>{'X-A': 'a'},
        body: 'hé',
      );
      DoxHttpBaseRequest? req = res.request;
      expect(req, isA<DoxHttpRequest>());
      expect(res.request, same(req));
      expect(req!.method, 'POST');
      expect(req.url, base.resolve('/a'));
      expect(req.headers['x-a'], 'a');
      expect((req as DoxHttpRequest).body, 'hé');
      expect(req.finalized, isTrue);
      Map<String, String> latin = <String, String>{
        'content-type': 'text/plain; charset=iso-8859-1',
      };
      res = await client.post(base, headers: latin, body: 'é');
      DoxHttpRequest sent = res.request as DoxHttpRequest;
      expect(sent.bodyBytes, latin1.encode('é'));
      expect(sent.contentLength, 1);
      expect(sent.body, 'é');
      expect(sent.headers, latin);
      DoxHttpClientStreamedResponse streamed = await client.sendStreamed(
        'PUT',
        base,
        body: Stream<List<int>>.value(<int>[1]),
      );
      expect(streamed.request?.method, 'PUT');
      await streamed.body.drain<void>();
    });
  });

  group('charset of the answer', () {
    Future<DoxHttpClientResponse> typed(List<int> body, String? type) {
      return client.get(
        base.replace(
          path: '/type',
          queryParameters: <String, String>{
            'type': ?type,
            'body': base64Url.encode(body),
          },
        ),
      );
    }

    test('body uses it, and else UTF-8', () async {
      List<int> latin = latin1.encode('café');
      List<int> utf = utf8.encode('café');
      for (String type in <String>[
        'text/plain; charset=iso-8859-1',
        'text/plain; Charset="ISO-8859-1"; x=y',
      ]) {
        expect((await typed(latin, type)).body, 'café', reason: type);
      }
      for (String? type in <String?>[
        null,
        'text/plain',
        'text/plain; charset=nope',
        'text/plain; charset=',
        'text/plain; charset=us-ascii',
        'text/plain; charset=UTF-8',
      ]) {
        expect((await typed(utf, type)).body, 'café', reason: '$type');
      }
      expect((await typed(latin, 'text/plain')).body, 'caf\uFFFD');
    });

    test('toBytes, bytesToString and toStringStream', () async {
      Uri url = base.replace(
        path: '/type',
        queryParameters: <String, String>{
          'type': 'text/plain',
          'body': base64Url.encode(latin1.encode('é')),
        },
      );
      Future<DoxHttpClientStreamedResponse> get() {
        return client.sendStreamed('GET', url);
      }

      expect(await (await get()).toBytes(), <int>[0xe9]);
      expect(await (await get()).bytesToString(latin1), 'é');
      expect(await (await get()).toStringStream(latin1).join(), 'é');
      await expectLater((await get()).bytesToString(), throwsFormatException);
    });
  });

  group('DoxHttpRetryClient', () {
    Duration none(int retryCount) => Duration.zero;

    test('sends the whole body again on 503, hooks run per try', () async {
      DoxHttpClient.requestListener = onHook;
      failures = 2;
      List<String> retries = <String>[];
      DoxHttpClient retry = DoxHttpRetryClient(
        client,
        delay: none,
        onRetry:
            (
              DoxHttpBaseRequest req,
              DoxHttpClientStreamedResponse? res,
              int count,
            ) {
              retries.add('${req.method} ${res?.statusCode} $count');
            },
      );
      DoxHttpClientResponse res = await retry.post(
        base.resolve('/flaky'),
        body: 'whole',
      );
      expect(text(await res.json()), 'whole');
      expect(got, <String>['POST /flaky', 'POST /flaky', 'POST /flaky']);
      expect(hooks.length, 3);
      expect(retries, <String>['POST 503 0', 'POST 503 1']);

      failures = 1;
      DoxHttpStreamedRequest req = DoxHttpStreamedRequest(
        'PUT',
        base.resolve('/flaky'),
      );
      Future<DoxHttpClientStreamedResponse> answer = req.send(client: retry);
      req.sink.add(utf8.encode('in '));
      req.sink.add(utf8.encode('parts'));
      unawaited(req.sink.close());
      expect(text(await echo(answer)), 'in parts');

      failures = 1;
      DoxHttpMultipartRequest form = DoxHttpMultipartRequest(
        'POST',
        base.resolve('/flaky'),
      )..files.add(DoxHttpMultipartFile.fromString('f', 'data'));
      Map<String, dynamic> sent = await echo(form.send(client: retry));
      expect(text(sent), contains('data'));
      expect(sent['type'], form.headers['content-type']);
    });

    test('gives the last answer, like package:http', () async {
      Future<http.Response> theirs(http.Request request) async {
        got.add('http');
        return http.Response('no', 503);
      }

      http.Client ref = http_retry.RetryClient(
        http_testing.MockClient(theirs),
        retries: 2,
        delay: none,
      );
      expect((await ref.get(base)).statusCode, 503);
      int count = got.length;
      got.clear();
      failures = 100;
      DoxHttpClient retry = DoxHttpRetryClient(client, retries: 2, delay: none);
      expect((await retry.get(base.resolve('/flaky'))).statusCode, 503);
      expect(got.length, count);
      expect(
        () => DoxHttpRetryClient(client, retries: -1),
        throwsA(isA<RangeError>()),
      );
    });

    test('on an error only with whenError', () async {
      int asked = 0;
      Uri url = base.resolve('/drop');
      DoxHttpClient plain = DoxHttpRetryClient(client, delay: none);
      await expectLater(
        plain.post(url, body: 'x'),
        failsWith(DoxHttpFailure.connectionClosed),
      );
      expect(got.length, 1);
      DoxHttpClient retry = DoxHttpRetryClient.withDelays(
        client,
        <Duration>[Duration.zero, Duration.zero],
        whenError: (Object error, StackTrace trace) {
          asked++;
          return error is DoxHttpClientException;
        },
      );
      await expectLater(
        retry.post(url, body: 'x'),
        failsWith(DoxHttpFailure.connectionClosed),
      );
      expect(asked, 2);
      expect(got.length, 4);
    });

    test('retryDelay goes before delay', () async {
      failures = 1;
      DoxHttpClient retry = DoxHttpRetryClient(
        client,
        delay: (int count) => const Duration(minutes: 1),
        retryDelay: (DoxHttpClientStreamedResponse res, int count) {
          return Duration(seconds: int.parse(res.headers['retry-after']!));
        },
      );
      expect((await retry.get(base.resolve('/flaky'))).statusCode, 200);
    });

    test('leaves no connection open for the answers it drops', () async {
      RawServer raw = await RawServer.start(<String>[
        halfAnswer(503),
        halfAnswer(503),
        halfAnswer(200),
        halfAnswer(503),
      ]);
      addTearDown(raw.close);
      DoxHttpClient retry = DoxHttpRetryClient(client, delay: none);
      DoxHttpClientStreamedResponse res = await DoxHttpRequest(
        'GET',
        raw.url,
      ).send(client: retry);
      expect(res.statusCode, 200);
      expect(raw.requests, 3);
      // only the one of the answer that we have
      await raw.until(() => raw.open == 1);
      await res.body.listen(null).cancel();
      await raw.until(() => raw.open == 0);

      // also when `when` fails
      DoxHttpClient bad = DoxHttpRetryClient(
        client,
        when: (DoxHttpClientStreamedResponse res) => throw StateError('when'),
      );
      await expectLater(
        DoxHttpRequest('GET', raw.url).send(client: bad),
        throwsStateError,
      );
      expect(raw.requests, 4);
      await raw.until(() => raw.open == 0);
    });

    test('an abort stops the wait and the tries', () async {
      failures = 100;
      Completer<void> abort = Completer<void>();
      DoxHttpClient retry = DoxHttpRetryClient(
        client,
        delay: (int count) => const Duration(minutes: 1),
        whenError: (Object error, StackTrace trace) => true,
      );
      Stopwatch watch = Stopwatch()..start();
      Future<void> check = expectLater(
        DoxHttpRequest(
          'GET',
          base.resolve('/flaky'),
          abortTrigger: abort.future,
        ).send(client: retry),
        failsWith(DoxHttpFailure.aborted),
      );
      while (got.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      abort.complete();
      await check;
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(got.length, 1);

      // in flight, and with whenError that says yes
      got.clear();
      Completer<void> second = Completer<void>();
      check = expectLater(
        retry.sendStreamed('GET', base.resolve('/hang'), abort: second.future),
        failsWith(DoxHttpFailure.aborted),
      );
      while (got.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      second.complete();
      await check;
      expect(got.length, 1);

      // while the request body comes in
      Completer<void> third = Completer<void>();
      DoxHttpStreamedRequest open = DoxHttpStreamedRequest(
        'PUT',
        base,
        abortTrigger: third.future,
      );
      check = expectLater(
        open.send(client: retry),
        failsWith(DoxHttpFailure.aborted),
      );
      open.sink.add(<int>[1]);
      third.complete();
      await check;
      expect(got.length, 1);
    });

    test('keeps a body whose source uses its buffer again', () async {
      Stream<List<int>> body() async* {
        Uint8List buffer = Uint8List(2);
        for (int i = 0; i < 6; i += 2) {
          buffer[0] = 97 + i;
          buffer[1] = 98 + i;
          yield buffer;
        }
      }

      DoxHttpClient retry = DoxHttpRetryClient(client);
      Map<String, dynamic> sent = await echo(
        retry.sendStreamed('PUT', base, body: body()),
      );
      expect(text(sent), 'abcdef');
      DoxHttpClientStreamedResponse res = DoxHttpClientStreamedResponse(
        body(),
        200,
      );
      expect(utf8.decode(await res.toBytes()), 'abcdef');
    });

    test('a body with a wrong length fails', () async {
      DoxHttpClient retry = DoxHttpRetryClient(client);
      await expectLater(
        retry.sendStreamed(
          'PUT',
          base,
          body: Stream<List<int>>.value(<int>[1, 2]),
          contentLength: 3,
        ),
        failsWith(DoxHttpFailure.badRequestBody),
      );
      expect(got, isEmpty);
    });
  });
}
