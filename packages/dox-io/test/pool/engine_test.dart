import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_io/pool.dart';
import 'package:test/test.dart';

import 'fake_driver.dart';

/// Answers each line. `slow` takes 300 ms, `never` has no answer, `zero` gives
/// a line that nobody can read before its answer, `end` closes the connection.
final class LineServer {
  LineServer._(this._server) {
    _server.listen(_serve);
  }

  final ServerSocket _server;
  final List<String> lines = <String>[];
  int connections = 0;

  /// when the connections ended, since the start
  final List<int> ends = <int>[];
  final Stopwatch _time = Stopwatch()..start();

  int get open => connections - ends.length;

  int get port => _server.port;

  static Future<LineServer> start() async =>
      LineServer._(await ServerSocket.bind('127.0.0.1', 0));

  Future<void> _serve(Socket client) async {
    connections++;
    client.setOption(SocketOption.tcpNoDelay, true);
    client.done.ignore();
    // the first line in two parts
    client.write('0');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    client.write('\n');
    try {
      await for (String line
          in client
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        lines.add(line);
        if (line == 'never') continue;
        if (line == 'end') break;
        if (line == 'slow') {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        if (line == 'zero') client.write('\x00\n');
        client.write('$line\n');
      }
    } on SocketException {
      // the client left
    }
    ends.add(_time.elapsedMilliseconds);
    client.destroy();
  }

  Future<void> stop() => _server.close();
}

Matcher fails(String text) => throwsA(
  isA<FakeException>().having((FakeException e) => e.message, 'text', text),
);

Future<Object?> ask(Pool pool, String line, [int tx = 0]) {
  FakeRequest request = FakeRequest(PoolRequest.isQuery, line);
  engine.query(pool, request, const <Object?>[], tx);
  return request.done;
}

Future<int> begin(Pool pool) async {
  FakeRequest request = FakeRequest(PoolRequest.isBegin, 'BEGIN');
  engine.begin(pool, request);
  return await request.done as int;
}

Future<Object?> commit(Pool pool, int tx) {
  FakeRequest request = FakeRequest(PoolRequest.isCommit, 'COMMIT');
  engine.finish(pool, request, tx);
  return request.done;
}

/// `[handle, transaction, line, port]`: asks in another isolate.
Future<void> _ask(List<Object> args) async {
  Pool pool = engine.find(args[0] as int);
  Object? answer;
  try {
    answer = await ask(pool, args[2] as String, args[1] as int);
  } on FakeException catch (e) {
    answer = 'error: $e';
  }
  (args[3] as SendPort).send(answer);
  // it stays, with its connection
  RawReceivePort();
}

/// `[handle, port]`: has a transaction until it is killed.
Future<void> _busy(List<Object> args) async {
  await begin(engine.find(args[0] as int));
  (args[1] as SendPort).send(null);
  RawReceivePort();
}

Future<Object?> there(int handle, String line, [int tx = 0]) async {
  ReceivePort port = ReceivePort();
  Isolate child = await Isolate.spawn(_ask, <Object>[
    handle,
    tx,
    line,
    port.sendPort,
  ]);
  addTearDown(child.kill);
  return port.first.timeout(const Duration(seconds: 10));
}

void main() {
  late LineServer server;
  late int handle;
  late Pool pool;

  void open({
    int max = 1,
    int timeout = 5000000,
    int min = 0,
    int inactive = 0,
    int maxAge = 0,
    int jitter = 0,
  }) {
    handle = engine.open(
      FakeSettings(
        server.port,
        max: max,
        timeout: timeout,
        min: min,
        inactive: inactive,
        maxAge: maxAge,
        maxAgeJitter: jitter,
      ),
    );
    pool = engine.find(handle);
  }

  setUp(() async => server = await LineServer.start());
  tearDown(() async {
    engine.close(handle, pool);
    await server.stop();
  });

  test('requests share a connection, and get their answers in order', () async {
    open();
    List<Object?> all = await Future.wait(<Future<Object?>>[
      for (int i = 0; i < 20; i++) ask(pool, 'q$i'),
    ]);
    expect(all, <String>[for (int i = 0; i < 20; i++) 'q$i ${i + 1}']);
    expect(server.connections, 1);
  });

  test('a connection and its state move to another isolate and back', () async {
    open();
    expect(await ask(pool, 'a'), 'a 1');
    expect(await there(handle, 'b'), 'b 2');
    expect(await ask(pool, 'c'), 'c 3');
    expect(server.connections, 1);
  });

  test('a transaction works from another isolate', () async {
    open();
    int tx = await begin(pool);
    Future<Object?> outside = ask(pool, 'outside');
    expect(await there(handle, 'inside', tx), 'inside 2');
    expect(await commit(pool, tx), 'COMMIT 3');
    expect(await outside, 'outside 4');
    expect(await there(handle, 'late', tx), 'error: the transaction is closed');
    await expectLater(commit(pool, tx), fails('the transaction is closed'));
  });

  test('a value that can not be read fails its request only', () async {
    open();
    Future<Object?> bad = ask(pool, 'zero');
    Future<Object?> good = ask(pool, 'good');
    await expectLater(
      bad,
      throwsA(
        isA<FakeException>().having(
          (FakeException e) => e.message,
          'text',
          startsWith('fake: can not read the result:'),
        ),
      ),
    );
    expect(await good, 'good 2');
  });

  test('a request over its time, and the next one has a connection', () async {
    open(timeout: 400000);
    Stopwatch time = Stopwatch()..start();
    await expectLater(
      ask(pool, 'never'),
      fails('fake: timeout, no answer in 400 ms'),
    );
    expect(time.elapsedMilliseconds, inInclusiveRange(350, 1500));
    expect(await ask(pool, 'next'), 'next 1');
    expect(server.connections, 2);
  });

  test('a connection that ends fails what waits on it', () async {
    open();
    await expectLater(ask(pool, 'end'), fails('connection closed'));
    expect(await ask(pool, 'next'), 'next 1');
  });

  test('a cancel: in the queue, waiting on a connection, running', () async {
    open();
    FakeStop queued = FakeStop(pool, 'queued');
    engine.query(pool, queued, const <Object?>[], 0);
    queued.cancel();
    await expectLater(queued.done, fails('cancelled'));

    Future<Object?> slow = ask(pool, 'slow');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // alone: it waits for the end of the slow one
    FakeStop waiting = FakeStop(pool, 'waiting');
    engine.query(pool, waiting, const <Object?>[], 0);
    waiting.cancel();
    await expectLater(waiting.done, fails('cancelled'));
    expect(await slow, startsWith('slow'));

    FakeStop running = FakeStop(pool, 'slow');
    engine.query(pool, running, const <Object?>[], 0);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    FakeConnection conn = running.conn! as FakeConnection;
    running.cancel();
    await expectLater(running.done, fails('cancelled'));
    expect(conn.stops, greaterThan(1), reason: 'again while it runs');
    expect(server.lines, isNot(contains('waiting')));
    expect(await ask(pool, 'next'), startsWith('next'));
  });

  test('a cancelled request that waits asks for no slot any more', () async {
    open();
    ReceivePort port = ReceivePort();
    Isolate child = await Isolate.spawn(_busy, <Object>[handle, port.sendPort]);
    addTearDown(child.kill);
    await port.first;
    FakeStop waiting = FakeStop(pool, 'waiting');
    engine.query(pool, waiting, const <Object?>[], 0);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    int before = engine.sent;
    waiting.cancel();
    await expectLater(waiting.done, fails('cancelled'));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // It wants nothing, and then it is calm. In the other order the keeper
    // still gives it the next free slot, until a second calm.
    expect(engine.sent - before, 2);
  });

  test('one that can be cancelled can share its connection', () async {
    open();
    await ask(pool, 'first');
    FakeStop a = FakeStop(pool, 'slow', alone: false);
    FakeStop b = FakeStop(pool, 'b', alone: false);
    engine
      ..query(pool, a, const <Object?>[], 0)
      ..query(pool, b, const <Object?>[], 0);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // both are sent
    expect(server.lines, contains('slow'));
    expect(a.conn!.head, same(a));
    expect(a.next, same(b));
    expect(await a.done, 'slow 2');
    expect(await b.done, 'b 3');
  });

  test('no message to the keeper after the warm-up', () async {
    open();
    await ask(pool, 'warm');
    await ask(pool, 'up');
    int before = engine.sent;
    for (int i = 0; i < 200; i++) {
      await ask(pool, 'q');
    }
    expect(engine.sent, before);
  });

  test('free connections over the minimum close, the others stay', () async {
    open(max: 4, min: 2, inactive: 200000);
    await Future.wait(<Future<Object?>>[
      for (int i = 0; i < 4; i++) ask(pool, 'slow'),
    ]);
    expect(server.open, 4);
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    expect(server.open, 2);
    // it is one of those that stayed
    expect(await ask(pool, 'next'), 'next 2');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(server.open, 2);
    expect(server.connections, 4);
  });

  test('the minimum is for the connections of all isolates', () async {
    open(max: 2, min: 1, inactive: 300000);
    Future<Object?> here = ask(pool, 'slow');
    // it has its own connection, and lives on
    await there(handle, 'slow');
    await here;
    expect(server.connections, 2);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(server.open, 1);
    expect(await ask(pool, 'next'), 'next 2');
    expect(server.connections, 2);
  });

  test('connections that start together do not end together', () async {
    open(max: 4, maxAge: 300000, jitter: 1000000);
    int start = server._time.elapsedMilliseconds;
    await Future.wait(<Future<Object?>>[
      for (int i = 0; i < 4; i++) ask(pool, 'q'),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 1800));
    expect(server.connections, 4);
    expect(server.open, 0);
    expect(server.ends.first - start, greaterThanOrEqualTo(299));
    expect(server.ends.last - server.ends.first, greaterThan(20));

    FakeSettings settings = FakeSettings(1, maxAgeJitter: 7200000000);
    List<int> parts = <int>[for (int i = 0; i < 100; i++) settings.agePart()];
    expect(parts, everyElement(inInclusiveRange(0, 7199999999)));
    expect(parts.toSet().length, greaterThan(90));
    expect(FakeSettings(1).agePart(), 0);
  });

  test('a closed pool finishes its requests and refuses new ones', () async {
    open();
    Future<Object?> last = ask(pool, 'slow');
    engine.close(handle, pool);
    expect(await last, 'slow 1');
    await expectLater(ask(pool, 'late'), fails('the pool is closed'));
  });
}
