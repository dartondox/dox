import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/utils/json.dart' show jsonBytesLent;
import 'package:http2/http2.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';
import '../utils/backend.dart';

/// Each request must see only its own bytes, and each response must carry
/// only its own body. The native server keeps the headers and the body of
/// a request as views into the batch it came in, and a JSON response is a
/// view into the encoder buffer. These tests send many different requests
/// at the same time, let the handlers wait so they finish out of order,
/// and check every answer against its own request.
/// See json_response_bytes_test.dart for the HTTP/1.1 response side.

/// Multiplies every request count and connection count. 1 for the normal
/// run; a big run: `CROSS_SCALE=50 dart test test/integration/cross_request_test.dart`
final int _scale = int.parse(Platform.environment['CROSS_SCALE'] ?? '1');

final Duration _wait = Duration(seconds: 60 * _scale);

final Timeout _timeout = Timeout(Duration(seconds: 90 * _scale));

/// a request body that is different for each [n], 20 bytes to some 30 kB
Map<String, dynamic> _payload(int n) {
  return <String, dynamic>{'n': n, 'text': 'r$n-' * ((n * 53) % 6000)};
}

/// what the server must answer for [n]: the body and the header it got
String _expected(int n) {
  return JSON.stringify(<String, dynamic>{
    'n': n,
    'text': _payload(n)['text'],
    'tag': 'tag-$n',
  });
}

/// The author's case: user code that starts async JSON work while Dox
/// writes the response. Its toJson() runs inside the lent window and
/// schedules a microtask, a Future and a Timer that each encode other
/// JSON later, while other requests are in flight.
class _AsyncInjector {
  _AsyncInjector(this.n);
  final int n;

  /// every JSON string the injected async work made, checked at the end
  static final List<(int, String)> made = <(int, String)>[];

  static void _encode(int n) {
    made.add((n, JSON.stringify(_payload(n + 1000000))));
  }

  Map<String, dynamic> toJson() {
    scheduleMicrotask(() => _encode(n));
    Future<void>(() => _encode(n));
    Timer(Duration(microseconds: n % 3), () => _encode(n));
    // a sync encode inside the window too
    _encode(n);
    return <String, dynamic>{
      'n': n,
      'text': _payload(n)['text'],
      'tag': 'tag-$n',
    };
  }
}

void _routes() {
  Route.post('/inject/{n}', (DoxRequest req) async {
    int n = int.parse('${req.param['n']}');
    // async work of the handler itself, between JSON encodes
    String first = JSON.stringify(_payload(n + 2000000));
    await Future<void>.delayed(Duration(milliseconds: n % 5));
    if (first != JSON.stringify(_payload(n + 2000000))) {
      throw StateError('encode changed after an await');
    }
    Map<String, dynamic> body = req.body;
    if (body['n'] != n) throw StateError('wrong body for $n');
    return _AsyncInjector(n);
  });
  // reads the body and a header only after a wait: other requests come in
  // and other batches are read in the meantime
  Route.post('/echo/{n}', (DoxRequest req) async {
    int n = int.parse('${req.param['n']}');
    await Future<void>.delayed(Duration(milliseconds: n % 7));
    Map<String, dynamic> body = req.body;
    return <String, dynamic>{
      'n': body['n'],
      'text': body['text'],
      'tag': req.header('x-tag'),
    };
  });
}

AppConfig _config({bool http2 = false, bool compress = false}) {
  return AppConfig(
    appKey: testAppKey,
    serverPort: 0,
    totalIsolate: 1,
    http2: http2,
    compress: compress,
  );
}

int get _port => Dox().server.httpServer.port;

/// [count] POST requests in one write on one HTTP/1.1 connection, so they
/// arrive in few batches. Gives the bodies of the answers, in order.
Future<List<String>> _pipelined(int from, int count) async {
  StringBuffer out = StringBuffer();
  for (int n = from; n < from + count; n++) {
    List<int> body = utf8.encode(JSON.stringify(_payload(n)));
    out
      ..write('POST /echo/$n HTTP/1.1\r\n')
      ..write('host: localhost\r\n')
      ..write('content-type: application/json\r\n')
      ..write('x-tag: tag-$n\r\n')
      ..write('content-length: ${body.length}\r\n\r\n')
      ..write(utf8.decode(body));
  }
  Socket socket = await Socket.connect('127.0.0.1', _port);
  try {
    // read while the requests go out: the server answers before it has
    // read them all, and a client that only writes would block both sides
    Future<List<String>> answers = _readAnswers(socket, count);
    socket.add(utf8.encode(out.toString()));
    return await answers.timeout(_wait);
  } finally {
    socket.destroy();
  }
}

/// reads [count] answers with a content-length from [socket]
Future<List<String>> _readAnswers(Socket socket, int count) async {
  List<int> data = <int>[];
  List<String> bodies = <String>[];
  int at = 0;
  await for (List<int> part in socket) {
    data.addAll(part);
    while (true) {
      int end = _find(data, at, const <int>[13, 10, 13, 10]);
      if (end < 0) break;
      String head = latin1.decode(data.sublist(at, end));
      int length = int.parse(
        RegExp(
          r'content-length: *(\d+)',
          caseSensitive: false,
        ).firstMatch(head)!.group(1)!,
      );
      int bodyAt = end + 4;
      if (data.length < bodyAt + length) break;
      expect(head, startsWith('HTTP/1.1 200'));
      bodies.add(utf8.decode(data.sublist(bodyAt, bodyAt + length)));
      at = bodyAt + length;
    }
    if (at > 0) {
      data = data.sublist(at);
      at = 0;
    }
    if (bodies.length == count) break;
  }
  return bodies;
}

int _find(List<int> data, int from, List<int> pattern) {
  for (int i = from; i <= data.length - pattern.length; i++) {
    int j = 0;
    while (j < pattern.length && data[i + j] == pattern[j]) {
      j++;
    }
    if (j == pattern.length) return i;
  }
  return -1;
}

/// one POST as an HTTP/2 stream on [c]. Gives the status and the body.
Future<(int, String)> _h2Post(
  ClientTransportConnection c,
  int n, [
  String route = 'echo',
]) async {
  List<int> body = utf8.encode(JSON.stringify(_payload(n)));
  ClientTransportStream s = c.makeRequest(<Header>[
    Header.ascii(':method', 'POST'),
    Header.ascii(':scheme', 'http'),
    Header.ascii(':path', '/$route/$n'),
    Header.ascii(':authority', 'localhost'),
    Header.ascii('content-type', 'application/json'),
    Header.ascii('x-tag', 'tag-$n'),
    Header.ascii('accept-encoding', 'gzip'),
    Header.ascii('content-length', '${body.length}'),
  ]);
  s.sendData(body, endStream: true);
  int status = 0;
  bool zipped = false;
  List<int> got = <int>[];
  await for (StreamMessage m in s.incomingMessages) {
    if (m is HeadersStreamMessage) {
      for (Header h in m.headers) {
        String name = ascii.decode(h.name);
        if (name == ':status') status = int.parse(ascii.decode(h.value));
        if (name == 'content-encoding') {
          zipped = ascii.decode(h.value) == 'gzip';
        }
      }
    } else if (m is DataStreamMessage) {
      got.addAll(m.bytes);
    }
  }
  return (status, utf8.decode(zipped ? gzip.decode(got) : got));
}

/// [count] requests at the same time over [connections] h2c connections
Future<void> _h2cRound(
  int connections,
  int count, [
  String route = 'echo',
]) async {
  List<Socket> sockets = <Socket>[];
  List<ClientTransportConnection> clients = <ClientTransportConnection>[];
  for (int i = 0; i < connections; i++) {
    Socket socket = await Socket.connect('127.0.0.1', _port);
    sockets.add(socket);
    clients.add(ClientTransportConnection.viaSocket(socket));
  }
  try {
    List<(int, String)> got = await Future.wait(<Future<(int, String)>>[
      for (int n = 0; n < count; n++)
        _h2Post(clients[n % connections], n, route),
    ]).timeout(_wait);
    for (int n = 0; n < count; n++) {
      expect(got[n].$1, 200, reason: 'request $n');
      expect(got[n].$2, _expected(n), reason: 'request $n');
    }
  } finally {
    for (ClientTransportConnection c in clients) {
      await c.terminate();
    }
    for (Socket s in sockets) {
      s.destroy();
    }
  }
}

/// [count] requests at the same time, each on its own HTTP/1.1
/// connection, with gzip asked for (HttpClient takes it apart)
Future<void> _parallelRound(int count, [String route = 'echo']) async {
  HttpClient client = HttpClient()
    // macOS caps the listen queue at 128 (kern.ipc.somaxconn): more
    // connects at once get a reset. More requests go over keep-alive.
    ..maxConnectionsPerHost = min(64 * _scale, 100);
  try {
    List<String> got = await Future.wait(<Future<String>>[
      for (int n = 0; n < count; n++) _post(client, n, route),
    ]).timeout(_wait);
    for (int n = 0; n < count; n++) {
      expect(got[n], _expected(n), reason: 'request $n');
    }
  } finally {
    client.close(force: true);
  }
}

Future<String> _post(HttpClient client, int n, [String route = 'echo']) async {
  HttpClientRequest req = await client.post('127.0.0.1', _port, '/$route/$n');
  req.headers
    ..contentType = ContentType.json
    ..set('x-tag', 'tag-$n');
  req.add(utf8.encode(JSON.stringify(_payload(n))));
  HttpClientResponse res = await req.close();
  expect(res.statusCode, 200, reason: 'request $n');
  return utf8.decodeStream(res);
}

void main() {
  setUp(_routes);
  tearDown(() async {
    await Dox().server.close();
  });

  test('HTTP/1.1: pipelined requests, 200 per connection', () async {
    await startHttpServer(_config());
    int connections = 10 * _scale;
    List<List<String>> got = await Future.wait(<Future<List<String>>>[
      for (int c = 0; c < connections; c++) _pipelined(c * 200, 200),
    ]);
    for (int c = 0; c < connections; c++) {
      for (int i = 0; i < 200; i++) {
        int n = c * 200 + i;
        expect(got[c][i], _expected(n), reason: 'request $n');
      }
    }
  }, timeout: _timeout);

  test('HTTP/1.1: parallel requests with gzip', () async {
    await startHttpServer(_config(compress: true));
    await _parallelRound(1000 * _scale);
  }, timeout: _timeout);

  test(
    'h2c: many streams over many connections',
    skip: skipOnDartIo('tls and http2 are set on the server in the binder'),
    () async {
      await startHttpServer(_config(http2: true));
      await _h2cRound(8 * _scale, 2000 * _scale);
    },
    timeout: _timeout,
  );

  test(
    'h2c: many streams with gzip',
    skip: skipOnDartIo('tls and http2 are set on the server in the binder'),
    () async {
      await startHttpServer(_config(http2: true, compress: true));
      await _h2cRound(4 * _scale, 1000 * _scale);
    },
    timeout: _timeout,
  );

  test(
    'async code injected while the response is written',
    skip: skipOnDartIo('tls and http2 are set on the server in the binder'),
    () async {
      await startHttpServer(_config(http2: true));
      _AsyncInjector.made.clear();
      await _parallelRound(500 * _scale, 'inject');
      await _h2cRound(4 * _scale, 1000 * _scale, 'inject');
      // let the last Timers run
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(_AsyncInjector.made, hasLength(4 * 1500 * _scale));
      for ((int, String) m in _AsyncInjector.made) {
        expect(m.$2, JSON.stringify(_payload(m.$1 + 1000000)));
      }
      expect(jsonBytesLent, isFalse);
    },
    timeout: _timeout,
  );
}
