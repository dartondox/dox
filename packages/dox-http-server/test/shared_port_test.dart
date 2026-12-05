// One port, many isolates: SO_REUSEPORT on Linux and macOS, one shared
// listening socket on Windows (see SharedListener).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

import 'shared_port_worker.dart';

/// one request on a new connection: the body (the id of the server)
Future<String> get(
  int port, {
  int work = 0,
  bool close = true,
  String tag = '',
}) async {
  Socket s = await Socket.connect(InternetAddress.loopbackIPv4, port);
  s.write(
    'GET /?work=$work&n=$tag HTTP/1.1\r\nHost: x\r\n'
    'Connection: ${close ? 'close' : 'keep-alive'}\r\n\r\n',
  );
  StringBuffer out = StringBuffer();
  await s
      .cast<List<int>>()
      .transform(latin1.decoder)
      .forEach(out.write)
      .timeout(const Duration(seconds: 20));
  s.destroy();
  String text = out.toString();
  int head = text.indexOf('\r\n\r\n');
  if (head < 0) {
    throw StateError(
      'port $port, request $tag: no whole answer, got ${text.length} '
      'bytes: ${jsonEncode(text)}',
    );
  }
  return text.substring(head + 4);
}

/// [count] clients at once: the ids that answered. On a failure the
/// message lists what each of [workers] served.
Future<List<String>> burst(
  int port,
  int count,
  String name,
  List<Worker> workers,
) async {
  try {
    return await Future.wait(<Future<String>>[
      for (int i = 0; i < count; i++) get(port, work: 5, tag: '$name$i'),
    ]);
  } catch (e) {
    List<String> stats = <String>[for (Worker w in workers) await w.stats()];
    throw StateError('$e\nworkers:\n${stats.join('\n')}');
  }
}

/// BSD SO_REUSEPORT gives all clients of a port to one socket
final bool spreads = !Platform.isMacOS;

Future<void> spreadAndClose({required bool groups}) async {
  int port = await freePort();
  List<Worker> workers = <Worker>[];
  for (int i = 0; i < 3; i++) {
    workers.add(await Worker.start(port, 'w$i', groups: groups));
  }
  List<String> ids = await burst(port, 64, 'a', workers);
  expect(ids, hasLength(64));
  expect(ids.toSet().difference(<String>{'w0', 'w1', 'w2'}), isEmpty);
  if (spreads) expect(ids.toSet().length, greaterThan(1), reason: '$ids');

  // one closes, the others still serve
  await workers.removeAt(0).close();
  ids = await burst(port, 32, 'b', workers);
  expect(ids, hasLength(32));
  expect(ids, isNot(contains('w0')));

  // all close: the port is free again at once
  for (Worker w in workers) {
    await w.close();
  }
  DoxHttpServer again = await DoxHttpServer.bind(
    port,
    address: InternetAddress.loopbackIPv4,
  );
  again.listen(_answerMain);
  expect(await get(port), 'main');
  await again.close(force: true);
}

void _answerMain(HttpRequest req) {
  req.response.write('main');
  req.response.close();
}

void main() {
  test('one port in many isolates of one group', () async {
    await spreadAndClose(groups: false);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('one port in many isolate groups', () async {
    await spreadAndClose(groups: true);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a server closes, the one of another isolate keeps the port', () async {
    int port = await freePort();
    DoxHttpServer a = await DoxHttpServer.bind(
      port,
      address: InternetAddress.loopbackIPv4,
    );
    a.listen(_answerMain);
    Worker other = await Worker.start(port, 'w');
    await a.close(force: true);
    expect(await get(port), 'w');
    await other.close();
  });

  test('a port that another socket holds: a bind error each time', () async {
    ServerSocket taken = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    int port = taken.port;
    for (int i = 0; i < 2; i++) {
      await expectLater(
        DoxHttpServer.bind(port, address: InternetAddress.loopbackIPv4),
        throwsA(isA<SocketException>()),
      );
    }
    await taken.close();
    // the failed binds left nothing behind
    DoxHttpServer server = await DoxHttpServer.bind(
      port,
      address: InternetAddress.loopbackIPv4,
    );
    server.listen(_answerMain);
    expect(await get(port), 'main');
    await server.close(force: true);
  });

  // Linux hashes each client to one socket, also to a full one; macOS
  // gives all to one socket. Only the shared listener of Windows moves a
  // client to the isolate that has room.
  test(
    'maxConnections: a full isolate leaves new clients to another one',
    () async {
      int port = await freePort();
      Worker a = await Worker.start(port, 'a', maxConnections: 1);
      Worker b = await Worker.start(port, 'b', maxConnections: 1);
      Socket first = await Socket.connect(InternetAddress.loopbackIPv4, port);
      Socket second = await Socket.connect(InternetAddress.loopbackIPv4, port);
      String one = await _keepAlive(first);
      String two = await _keepAlive(second);
      expect(<String>{one, two}, <String>{'a', 'b'});
      // both full: a third client waits until one leaves
      Future<String> third = get(port);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      first.destroy();
      expect(await third, one);
      second.destroy();
      await a.close();
      await b.close();
    },
    skip: Platform.isWindows ? false : 'SO_REUSEPORT has no shared queue',
  );
}

/// one keep-alive request on [s]: the body. The connection stays open.
Future<String> _keepAlive(Socket s) async {
  Completer<String> done = Completer<String>();
  StringBuffer out = StringBuffer();
  s.listen((List<int> bytes) {
    out.write(latin1.decode(bytes));
    String text = out.toString();
    int head = text.indexOf('\r\n\r\n');
    if (head < 0 || done.isCompleted) return;
    RegExpMatch? length = RegExp(
      r'content-length: (\d+)',
      caseSensitive: false,
    ).firstMatch(text);
    if (length == null) return;
    int n = int.parse(length.group(1)!);
    if (text.length >= head + 4 + n) {
      done.complete(text.substring(head + 4, head + 4 + n));
    }
  });
  s.write('GET / HTTP/1.1\r\nHost: x\r\n\r\n');
  return done.future.timeout(const Duration(seconds: 20));
}
