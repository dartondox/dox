import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Int64Pointer, NativePort;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show max;

import 'package:dox_io/pool.dart';
import 'package:test/test.dart';

import 'fake_driver.dart';

/// Says the number of the connection. Then it answers each line. `slow` takes
/// 300 ms, `never` has no answer, `zero` gives a line that nobody can read before
/// its answer, `end` closes the connection, `parts N` gives N lines before its
/// answer. `stop cN` ends connection N, when it [canStop].
final class LineServer {
  LineServer._(this._server);

  final ServerSocket _server;
  final List<String> lines = <String>[];
  int connections = 0;
  final Map<String, Socket> _clients = <String, Socket>{};
  bool canStop = true;

  /// The stop works later, and its connection ends with no answer.
  bool stopsLate = false;

  /// The driver never ends a stop.
  bool hangs = false;

  /// A `never` works until its stop, and does not see the end of its client.
  bool isBusy = false;
  final Map<String, Completer<void>> _held = <String, Completer<void>>{};

  /// The connections with a request, and the most at one time.
  int _working = 0;
  int mostWorking = 0;

  /// It answers a stop without an end.
  bool floods = false;

  /// The connections with a stop, and the most at one time. [stopTime]: how long
  /// each takes.
  int stops = 0;
  int mostStops = 0;
  Duration stopTime = Duration.zero;

  /// when the connections ended, since the start
  final List<int> ends = <int>[];
  final Stopwatch _time = Stopwatch()..start();

  int get open => connections - ends.length;

  int get port => _server.port;

  static Future<LineServer> start({bool tls = false}) async {
    LineServer server = LineServer._(await ServerSocket.bind('127.0.0.1', 0));
    server._server.listen(tls ? server._secure : server._serve);
    return server;
  }

  static final SecurityContext _identity = SecurityContext()
    ..useCertificateChain('test/tls/server.pem')
    ..usePrivateKey('test/tls/server.key');

  Future<void> _secure(Socket client) async =>
      _serve(await SecureSocket.secureServer(client, _identity));

  Future<void> _serve(Socket client) async {
    connections++;
    client.setOption(SocketOption.tcpNoDelay, true);
    client.done.ignore();
    // the first line in two parts
    client.write('c');
    String number = '$connections';
    _clients['c$number'] = client;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    client.write('$number\n');
    bool works = false;
    try {
      await for (String line
          in client
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        lines.add(line);
        if (!works && !line.startsWith('stop ')) {
          works = true;
          mostWorking = max(++_working, mostWorking);
        }
        if (line == 'never' && isBusy) {
          await (_held['c$number'] = Completer<void>()).future;
          break;
        }
        if (line == 'never') {
          // a server at work does not see the end of the client
          if (!canStop) await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }
        if (line == 'end') break;
        if (line == 'slow') {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        if (line == 'big') {
          // the end of the part and the start of the answer in one TLS record
          client.write('part ${'x' * 200000}\nthe ');
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        if (line == 'zero') client.write('\x00\n');
        if (line.startsWith('stop ')) {
          Socket target = _clients[line.split(' ')[1]]!;
          if (stopsLate) {
            Timer(const Duration(milliseconds: 400), target.destroy);
            break;
          }
          stops++;
          mostStops = max(stops, mostStops);
          await Future<void>.delayed(stopTime);
          _held.remove(line.split(' ')[1])?.complete();
          if (hangs) client.write('hang\n');
          try {
            // the flush to a client that left can have no end
            bool isThere = true;
            while (floods && isThere) {
              client.write('.' * 65536);
              await client.flush().timeout(
                const Duration(milliseconds: 300),
                onTimeout: () => isThere = false,
              );
              await Future<void>.delayed(const Duration(milliseconds: 1));
            }
            if (!isThere) break;
          } finally {
            stops--;
          }
          if (canStop && !isBusy) target.destroy();
          client.write(canStop ? 'yes\n' : 'no\n');
        }
        if (line.startsWith('parts ')) {
          int count = int.parse(line.substring(6));
          for (int i = 0; i < count; i++) {
            client.write('part $i${'.' * 1000}\n');
          }
          await client.flush();
        }
        client.write('$line\n');
      }
    } on SocketException {
      // the client left
    }
    if (works) _working--;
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

/// Asks in another isolate, and closes the pool there.
Future<Object?> Function() _closeThere(int handle) => () async {
  Pool pool = engine.find(handle);
  Object? answer = await ask(pool, 'there');
  engine.close(handle, pool);
  return answer;
};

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

/// `[handle, transaction, count, port]`: reads 3 of [count] parts, cancels, and
/// asks for one more in the same way until it is killed.
Future<void> _stream(List<Object> args) async {
  Pool pool = engine.find(args[0] as int);
  SendPort to = args[3] as SendPort;
  FakeStop stream = FakeStop(pool, 'parts ${args[2]}');
  engine.query(pool, stream, const <Object?>[], args[1] as int);
  while (stream.parts.length < 3) {
    int have = stream.parts.length;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (stream.parts.length > have) stream.more();
  }
  to.send(stream.parts.length);
  FakeConnection.stopWorked = false;
  stream.cancel();
  await stream.done.then(to.send, onError: (Object e) => to.send('$e'));
  FakeStop second = FakeStop(pool, 'parts 5');
  engine.query(pool, second, const <Object?>[], args[1] as int);
  while (second.parts.isEmpty) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  to.send('second');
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
    bool tls = false,
  }) {
    handle = engine.open(
      FakeSettings(
        server.port,
        host: tls ? 'localhost' : '127.0.0.1',
        usesTls: tls,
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

  Future<void> until(bool Function() isSo) async {
    for (int i = 0; i < 2000 && !isSo(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(isSo(), isTrue);
  }

  setUp(() async {
    FakeConnection.stopWorked = null;
    server = await LineServer.start();
  });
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

  test('a connection with TLS moves too, and goes on', () async {
    await server.stop();
    server = await LineServer.start(tls: true);
    open(tls: true);
    // more than one record
    String big = 'x' * 100000;
    expect(await ask(pool, big), '$big 1');
    expect(await there(handle, big), '$big 2');
    expect(await ask(pool, 'c'), 'c 3');
    expect(await there(handle, 'd'), 'd 4');
    expect(server.connections, 1);
    expect(server.ends, isEmpty);
  });

  test('the age of a connection counts from its start, not a move', () async {
    // long times: a busy machine is late with a timer, and with a new isolate
    open(maxAge: 3000000);
    int start = server._time.elapsedMilliseconds;
    expect(await ask(pool, 'a'), 'a 1');
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(await there(handle, 'b'), 'b 2');
    await until(() => server.ends.isNotEmpty);
    expect(server.connections, 1);
    // from the move it would be 4500
    expect(server.ends.single - start, inInclusiveRange(2900, 4400));
  });

  test('a request that can not be written fails alone, once', () async {
    open();
    // all of them wait for the login
    Future<Object?> first = ask(pool, 'first');
    Future<Object?> bad = ask(pool, 'bad');
    Future<Object?> last = ask(pool, 'last');
    await expectLater(bad, fails('bad'));
    expect(await first, 'first 1');
    expect(await last, 'last 2');
    // from the end of a turn, and it is the only one: others get the place
    FakeStop alone = FakeStop(pool, 'bad');
    engine.query(pool, alone, const <Object?>[], 0);
    await expectLater(alone.done, fails('bad'));
    expect(await there(handle, 'there'), 'there 3');
    // a begin: the connection is in no transaction
    FakeRequest begin = FakeRequest(PoolRequest.isBegin, 'bad');
    engine.begin(pool, begin);
    await expectLater(begin.done, fails('bad'));
    expect(await ask(pool, 'next'), 'next 4');
    expect(server.lines, <String>['first', 'last', 'there', 'next']);
    expect(server.connections, 1);
  });

  test(
    'a stop that fails ends the connection, and its place is free',
    () async {
      open();
      FakeConnection.badStop = 'no stop';
      addTearDown(() => FakeConnection.badStop = null);
      FakeStop running = FakeStop(pool, 'slow');
      engine.query(pool, running, const <Object?>[], 0);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      running.cancel();
      await expectLater(running.done, fails('cancelled'));
      expect(await ask(pool, 'next'), 'next 1');
      // the keeper can have one more, for its own stop
      expect(server.connections, inInclusiveRange(2, 3));
    },
  );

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
      // with no offset: the one of the exception is a place in the buffer
      fails('fake: can not read the result: FormatException: a zero'),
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

  test('the last free ones do not go to the keeper and back', () async {
    open(max: 2, min: 2, inactive: 200000);
    ReceivePort port = ReceivePort();
    Isolate child = await Isolate.spawn(_busy, <Object>[handle, port.sendPort]);
    await port.first;
    // No place is free for the second one, so this isolate wants each that gets
    // free, as long as it has more than one request on a connection.
    List<Future<Object?>> all = <Future<Object?>>[
      for (int i = 0; i < 5; i++) ask(pool, 'slow'),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 100));
    child.kill(priority: Isolate.immediate);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    int before = engine.sent;
    await Future.wait(all);
    expect(server.open, 2);
    expect(engine.sent - before, lessThan(30));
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

  for (bool tls in <bool>[false, true]) {
    test('a paused connection reads no more, TLS: $tls', () async {
      if (tls) {
        await server.stop();
        server = await LineServer.start(tls: true);
      }
      open(max: 2, tls: tls);
      // more than the buffers of the two sockets
      FakeStop stream = FakeStop(pool, 'parts 20000');
      engine.query(pool, stream, const <Object?>[], 0);
      await until(() => stream.parts.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(stream.parts, hasLength(1));
      // the others go on
      expect(await ask(pool, 'other'), startsWith('other'));
      for (int i = 2; i < 1000; i++) {
        stream.more();
        await until(() => stream.parts.length == i);
      }
      expect(stream.parts.last, startsWith('part 998.'));
      // a cancel reads the rest
      FakeConnection.stopWorked = false;
      stream.cancel();
      await expectLater(stream.done, fails('cancelled'));
      expect(stream.parts, hasLength(999));
    });
  }

  test('a paused connection that ends, and one over its time', () async {
    open(timeout: 400000);
    FakeStop stream = FakeStop(pool, 'parts 3');
    engine.query(pool, stream, const <Object?>[], 0);
    await until(() => stream.parts.isNotEmpty);
    server._clients['c1']!.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    for (int i = 2; i <= 3; i++) {
      stream.more();
      await until(() => stream.parts.length == i);
    }
    stream.more();
    // it was all there before the end
    expect(await stream.done, startsWith('parts 3'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    FakeStop late = FakeStop(pool, 'parts 3');
    engine.query(pool, late, const <Object?>[], 0);
    await expectLater(late.done, fails('fake: timeout, no answer in 400 ms'));
    expect(late.parts, hasLength(1));
  });

  test('streams in a transaction of another isolate, and its end', () async {
    open();
    int tx = await begin(pool);
    ReceivePort port = ReceivePort();
    StreamIterator<Object?> says = StreamIterator<Object?>(port);
    Isolate child = await Isolate.spawn(_stream, <Object>[
      handle,
      tx,
      5000,
      port.sendPort,
    ]);
    addTearDown(child.kill);
    for (Object expected in <Object>[3, 'cancelled', 'second']) {
      await says.moveNext().timeout(const Duration(seconds: 5));
      expect(says.current, expected);
    }
    Future<Object?> after = ask(pool, 'after', tx);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // It had one part, and nobody wants the others any more. But a stop could
    // end the transaction of this isolate.
    FakeConnection conn = pool.conns.single as FakeConnection;
    int stops = conn.stops;
    child.kill(priority: Isolate.immediate);
    expect(
      await after.timeout(const Duration(seconds: 5)),
      startsWith('after'),
    );
    expect(conn.stops, stops);
    expect(await commit(pool, tx), startsWith('COMMIT'));
    await says.cancel();
  });

  for (bool tls in <bool>[false, true]) {
    test('the keeper stops a query, TLS: $tls', () async {
      if (tls) {
        await server.stop();
        server = await LineServer.start(tls: true);
      }
      open(tls: tls);
      FakeStop never = FakeStop(pool, 'never', byKeeper: true);
      engine.query(pool, never, const <Object?>[], 0);
      await until(() => server.lines.contains('never'));
      never.cancel();
      await expectLater(never.done, fails('connection closed'));
      expect(server.lines, contains('stop c1 false'));
      expect(await ask(pool, 'next'), 'next 1');
    });
  }

  test('a stop that is not possible: the place is free at once', () async {
    server.canStop = false;
    open(timeout: 300000);
    FakeStop never = FakeStop(pool, 'never', byKeeper: true);
    engine.query(pool, never, const <Object?>[], 0);
    await until(() => server.lines.contains('never'));
    never.cancel();
    await until(() => FakeConnection.stopWorked != null);
    expect(FakeConnection.stopWorked, isFalse);
    int schema = pool.schema.value;
    await expectLater(never.done, fails('fake: timeout, no answer in 300 ms'));
    expect(await ask(pool, 'next'), 'next 1');
    // the first one is not: the server still works on it
    expect(server.open, 2);
    expect(server.lines, contains('stop c1 true'));
    // what ran there can have changed the schema later
    expect(pool.schema.value, isNot(schema));
  });

  test('a lost query changes the schema only when it can', () async {
    open(timeout: 200000);
    await ask(pool, 'here');
    int schema = pool.schema.value;
    await expectLater(
      ask(pool, 'slow'),
      fails('fake: timeout, no answer in 200 ms'),
    );
    await until(() => server.lines.contains('stop c1 true'));
    await until(() => server.open == 0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(pool.schema.value, schema);
  });

  test('a stop with no answer: a late one does not hit the next', () async {
    open();
    server.stopsLate = true;
    FakeStop first = FakeStop(pool, 'slow', byKeeper: true);
    engine.query(pool, first, const <Object?>[], 0);
    await until(() => server.lines.contains('slow'));
    first.cancel();
    await expectLater(first.done, throwsA(isA<FakeException>()));
    // the late stop comes while this one runs
    expect(await ask(pool, 'slow'), 'slow 1');
    expect(server.lines, contains('stop c1 false'));
  });

  test('a stop has a limit, also when the server sends and sends', () async {
    open(timeout: 600000);
    server.floods = true;
    FakeStop first = FakeStop(pool, 'slow', byKeeper: true);
    engine.query(pool, first, const <Object?>[], 0);
    await until(() => server.lines.contains('slow'));
    first.cancel();
    await until(() => server.stops == 1);
    // its answer comes in time, and then the connection waits for the stop
    await expectLater(first.done, fails('cancelled'));
    await until(() => server.stops == 0);
    server.floods = false;
    expect(await ask(pool, 'next'), 'next 1');
  });

  test('the keeper does only some stops at one time', () async {
    open(max: 12);
    server.stopTime = const Duration(milliseconds: 50);
    List<FakeStop> all = <FakeStop>[
      for (int i = 0; i < 12; i++) FakeStop(pool, 'never', byKeeper: true),
    ];
    for (FakeStop request in all) {
      engine.query(pool, request, const <Object?>[], 0);
    }
    await until(
      () => server.lines.where((String l) => l == 'never').length == 12,
    );
    for (FakeStop request in all) {
      request.cancel();
    }
    for (FakeStop request in all) {
      await expectLater(request.done, fails('connection closed'));
    }
    expect(server.mostStops, 4);
  });

  test('stops with no answer do not hold up another pool', () async {
    open(max: 4);
    server.stopTime = const Duration(seconds: 4);
    LineServer other = await LineServer.start();
    int otherHandle = engine.open(FakeSettings(other.port));
    Pool good = engine.find(otherHandle);
    List<FakeStop> all = <FakeStop>[
      for (int i = 0; i < 4; i++) FakeStop(pool, 'never', byKeeper: true),
    ];
    for (FakeStop request in all) {
      engine.query(pool, request, const <Object?>[], 0);
    }
    FakeStop one = FakeStop(good, 'never', byKeeper: true);
    engine.query(good, one, const <Object?>[], 0);
    await until(
      () => server.lines.length == 4 && other.lines.contains('never'),
    );
    for (FakeStop request in all) {
      request
        ..done.ignore()
        ..cancel();
    }
    await until(() => server.stops == 4);
    one.cancel();
    await expectLater(
      one.done.timeout(const Duration(seconds: 1)),
      fails('connection closed'),
    );
    engine.close(otherHandle, good);
    await other.stop();
  });

  test('many timeouts: a place is not free before its stop', () async {
    open(max: 24, timeout: 1500000);
    server
      ..isBusy = true
      ..stopTime = const Duration(milliseconds: 1100);
    await Future.wait(<Future<void>>[
      for (int i = 0; i < 24; i++)
        expectLater(ask(pool, 'never'), throwsA(isA<FakeException>())),
    ]);
    // more than 5 s
    while (server._held.isNotEmpty) {
      await Future.wait(<Future<void>>[
        for (int i = 0; i < 24; i++)
          ask(pool, 'slow').then((_) {}, onError: (_) {}),
      ]);
    }
    expect(server.mostWorking, 24);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('no turn for the stop of a query that ended', () async {
    open(max: 5);
    server.stopTime = const Duration(seconds: 3);
    List<FakeStop> all = <FakeStop>[
      for (int i = 0; i < 4; i++) FakeStop(pool, 'never', byKeeper: true),
    ];
    for (FakeStop request in all) {
      engine.query(pool, request, const <Object?>[], 0);
    }
    await until(() => server.lines.length == 4);
    FakeStop last = FakeStop(pool, 'slow', byKeeper: true);
    engine.query(pool, last, const <Object?>[], 0);
    for (FakeStop request in all) {
      request
        ..done.ignore()
        ..cancel();
    }
    await until(() => server.stops == 4 && server.lines.contains('slow'));
    last.cancel();
    await expectLater(last.done, fails('cancelled'));
    // its connection is free at once
    expect(
      await ask(pool, 'next').timeout(const Duration(seconds: 1)),
      'next 2',
    );
    await Future.wait(<Future<void>>[
      for (FakeStop request in all) request.done.then((_) {}, onError: (_) {}),
    ]);
    expect(
      server.lines.where((String line) => line.startsWith('stop ')),
      hasLength(4),
    );
  });

  test('a stop of a driver that never ends', () async {
    open(timeout: 600000);
    server
      ..hangs = true
      ..canStop = false;
    FakeStop first = FakeStop(pool, 'slow', byKeeper: true);
    engine.query(pool, first, const <Object?>[], 0);
    await until(() => server.lines.contains('slow'));
    first.cancel();
    await expectLater(first.done, fails('cancelled'));
    await ask(pool, 'x').then((_) {}, onError: (_) {});
    expect(await ask(pool, 'next'), startsWith('next'));
  });

  test(
    'a close waits for requests that a connection can still serve',
    () async {
      open();
      await ask(pool, 'here');
      Future<Object?> slow = ask(pool, 'slow');
      Future<Object?> committed = begin(pool)
          .then((int tx) => commit(pool, tx));
      FakeStop stream = FakeStop(pool, 'alone');
      engine
        ..query(pool, stream, const <Object?>[], 0)
        ..close(handle, pool);
      expect(await slow, 'slow 2');
      expect(await committed, 'COMMIT 4');
      expect(await stream.done, 'alone 5');
      await until(() => server.open == 0);
    },
  );

  test('only its owner can close a pool', () async {
    open();
    expect(await Isolate.run(_closeThere(handle)), 'there 1');
    expect(await ask(pool, 'here'), 'here 1');
  });

  test('a slot of a pool that is not here any more goes back', () async {
    const FakeDriver driver = FakeDriver('DOX_IOTEST_LOST');
    ReceivePort keeper = ReceivePort();
    KeeperPort.publish(
      KeeperPort.variableOf(driver),
      0,
      keeper.sendPort.nativePort,
    );
    Engine(driver).open(FakeSettings(server.port));
    open();
    Object? lost;
    await for (Object? message in keeper.timeout(const Duration(seconds: 5))) {
      if (message case [Say.hello, int _, int _, SendPort link]) {
        link
          ..send(<Object>[Say.welcome, keeper.sendPort])
          ..send(<Object>[Say.refused])
          ..send(<Object>[Say.grant, 1, 7, -1, '127.0.0.1', 0, 0]);
      } else if (message case [Say.lost, ...]) {
        lost = message.skip(2).toList();
        break;
      }
    }
    // see the pattern in the keeper
    expect(lost, <Object>[7, false, false, false, false]);
  });

  test('a cancel, and then the close of a pool with TLS', () async {
    await server.stop();
    server = await LineServer.start(tls: true);
    open(tls: true);
    FakeStop never = FakeStop(pool, 'never', byKeeper: true);
    engine.query(pool, never, const <Object?>[], 0);
    await until(() => server.lines.contains('never'));
    never.cancel();
    engine.close(handle, pool);
    await expectLater(never.done, fails('connection closed'));
    expect(server.lines, contains('stop c1 false'));
  });

  test('a listener that wants more at once', () async {
    open();
    FakeStop stream = FakeStop(pool, 'parts 5000', isEager: true);
    engine.query(pool, stream, const <Object?>[], 0);
    expect(await stream.done, 'parts 5000 1');
    expect(stream.parts, hasLength(5000));
  });

  test('an error after a pause fails the request, and nothing else', () async {
    await server.stop();
    server = await LineServer.start(tls: true);
    open(tls: true);
    addTearDown(() => FakeConnection.need = null);
    // as it should be: exactly to the end of the part, so the buffer is full
    FakeConnection.need = (int rest) => rest < 5 ? 5 : 200006;
    FakeStop stream = FakeStop(pool, 'big');
    engine.query(pool, stream, const <Object?>[], 0);
    await until(() => stream.parts.isNotEmpty);
    // the rest of the record needs no event of the socket
    FakeConnection.need = (int rest) => throw FakeException('bad need');
    stream.more();
    await expectLater(stream.done, fails('fake: bad need'));
    FakeConnection.need = null;
    expect(await ask(pool, 'next'), 'next 1');
  });

  test('a free connection says goodbye, in both isolates', () async {
    open(maxAge: 300000);
    await ask(pool, 'here');
    await until(() => server.lines.last == 'bye');
    await ask(pool, 'here');
    await there(handle, 'there');
    await until(() => server.lines.length == 5);
    expect(server.lines.last, 'bye');
  });

  test(
    'a close with all connections in transactions fails what waits',
    () async {
      open();
      int tx = await begin(pool);
      Future<Object?> waits = ask(pool, 'x');
      // before the keeper can say that it has no other connection
      engine.close(handle, pool);
      await expectLater(
        waits.timeout(const Duration(seconds: 2)),
        fails('the pool is closed'),
      );
      expect(await ask(pool, 'y', tx), 'y 2');
      await commit(pool, tx);
    },
  );

  test('a closed pool finishes its requests and refuses new ones', () async {
    open();
    Future<Object?> last = ask(pool, 'slow');
    engine.close(handle, pool);
    expect(await last, 'slow 1');
    await expectLater(ask(pool, 'late'), fails('the pool is closed'));
  });
}
