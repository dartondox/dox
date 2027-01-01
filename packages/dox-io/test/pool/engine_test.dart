import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show AllocatorAlloc, Int64, Int64Pointer, NativePort;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/pool.dart';
import 'package:ffi/ffi.dart';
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

  /// The logins at work, and the most at one time. [loginTime]: how long each
  /// takes. [mutes]: so many of the next ones have no end, [refuses]: so many end
  /// the connection.
  int logins = 0;
  int mostLogins = 0;
  Duration loginTime = const Duration(milliseconds: 20);
  int mutes = 0;
  int refuses = 0;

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
    bool isMute = mutes > 0;
    bool isRefused = !isMute && refuses > 0;
    if (isMute) mutes--;
    if (isRefused) refuses--;
    mostLogins = max(++logins, mostLogins);
    await Future<void>.delayed(loginTime);
    if (!isMute) logins--;
    if (isRefused) {
      ends.add(_time.elapsedMilliseconds);
      return client.destroy();
    }
    if (!isMute) client.write('$number\n');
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
    if (isMute) logins--;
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

/// `[handle, port]`: uses the pool all the time until it is killed.
Future<void> _use(List<Object> args) async {
  Pool pool = engine.find(args[0] as int);
  await ask(pool, 'first');
  (args[1] as SendPort).send(null);
  while (true) {
    await ask(pool, 'more').then((_) {}, onError: (_) {});
  }
}

/// Opens a pool, uses it, and ends with no close.
Future<int> Function() _openThere(int port) => () async {
  int handle = engine.open(FakeSettings(port, max: 3));
  await ask(engine.find(handle), 'opener');
  return handle;
};

/// `[port of the server, port]`: opens a pool, and stays, idle, until a message.
Future<void> _openAndStay(List<Object> args) async {
  int handle = engine.open(FakeSettings(args[0] as int, max: 3));
  await ask(engine.find(handle), 'opener');
  RawReceivePort stop = RawReceivePort((_) => Isolate.exit());
  (args[1] as SendPort).send(<Object>[handle, stop.sendPort]);
}

/// `[port of the server, port]`: opens a pool, and works for 4 s until its end.
void _openAndSleep(List<Object> args) {
  int handle = engine.open(FakeSettings(args[0] as int, max: 3));
  (args[1] as SendPort).send(handle);
  sleep(const Duration(seconds: 4));
  Isolate.exit();
}

/// Opens a pool, and closes it while requests wait. The isolate ends at once.
Future<int> Function() _closeBusy(int port) => () async {
  int handle = engine.open(FakeSettings(port));
  Pool pool = engine.find(handle);
  await ask(pool, 'opener');
  for (int i = 0; i < 3; i++) {
    engine.query(pool, FakeStop(pool, 'slow'), const <Object?>[], 0);
  }
  engine.close(handle, pool);
  return handle;
};

/// `[handle, port]`: asks all the time. At a message it says its errors.
Future<void> _hammer(List<Object> args) async {
  Pool pool = engine.find(args[0] as int);
  bool isOn = true;
  RawReceivePort stop = RawReceivePort((_) => isOn = false);
  (args[1] as SendPort).send(stop.sendPort);
  List<String> errors = <String>[];
  int count = 0;
  while (isOn) {
    await Future.wait(<Future<void>>[
      for (int i = 0; i < 4; i++)
        ask(
          pool,
          'q',
        ).then((_) => count++, onError: (Object e) => errors.add('$e')),
    ]);
  }
  (args[1] as SendPort).send(<Object>[count, ...errors]);
  stop.close();
}

/// `[handle, port]`: has a free connection, and then says each answer to a line
/// that comes.
Future<void> _answer(List<Object> args) async {
  Pool pool = engine.find(args[0] as int);
  SendPort to = args[1] as SendPort;
  await ask(pool, 'there');
  ReceivePort lines = ReceivePort();
  to.send(lines.sendPort);
  await for (Object? line in lines) {
    to.send(await ask(pool, line! as String));
  }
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

void _destroy(Socket socket) => socket.destroy();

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
    int maxConnecting = 0,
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
        maxConnecting: maxConnecting,
      ),
    );
    pool = engine.find(handle);
  }

  Future<void> until(bool Function() isSo, [int looks = 2000]) async {
    for (int i = 0; i < looks && !isSo(); i++) {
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

  /// Starts [body] with the handle and a port, and waits for its message.
  Future<void> other(void Function(List<Object>) body) async {
    ReceivePort port = ReceivePort();
    Isolate child = await Isolate.spawn(body, <Object>[handle, port.sendPort]);
    addTearDown(child.kill);
    await port.first.timeout(const Duration(seconds: 5));
  }

  /// Requests that need a connection each.
  List<Future<Object?>> askAlone(int count) => <Future<Object?>>[
    for (int i = 0; i < count; i++)
      () {
        FakeStop request = FakeStop(pool, 'alone$i');
        engine.query(pool, request, const <Object?>[], 0);
        return request.done;
      }(),
  ];

  test('a close waits also when another isolate gets the turns', () async {
    open();
    await other(_use);
    Future<Object?> slow = ask(pool, 'slow');
    List<Future<Object?>> all = askAlone(4);
    await until(() => server.lines.contains('slow'));
    engine.close(handle, pool);
    expect(await slow, startsWith('slow'));
    for (int i = 0; i < 4; i++) {
      expect(await all[i], startsWith('alone$i'));
    }
    await until(() => server.open == 0);
  });

  test('a close waits also when the connection breaks', () async {
    open(max: 2);
    await other(_busy);
    Future<Object?> broken = ask(pool, 'slow');
    await until(() => server.lines.contains('slow'));
    List<Future<Object?>> all = askAlone(3);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    engine.close(handle, pool);
    server._clients['c2']!.destroy();
    await expectLater(broken, throwsA(isA<FakeException>()));
    for (int i = 0; i < 3; i++) {
      expect(await all[i], startsWith('alone$i'));
    }
  });

  test('a close with no free connection in other isolates fails', () async {
    open(max: 2);
    await other(_busy);
    int tx = await begin(pool);
    Future<Object?> waits = ask(pool, 'x');
    // before the keeper can say that it has no other one
    engine.close(handle, pool);
    await expectLater(
      waits.timeout(const Duration(seconds: 2)),
      fails('the pool is closed'),
    );
    await commit(pool, tx);
  });

  test('a close with no connection here fails what waits', () async {
    open();
    await ask(pool, 'here');
    await other(_busy);
    Future<Object?> waits = ask(pool, 'x');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    engine.close(handle, pool);
    await expectLater(
      waits.timeout(const Duration(seconds: 2)),
      fails('the pool is closed'),
    );
  });

  test('the pool of a dead isolate works until somebody closes it', () async {
    // for the end of the test only
    open();
    int left = await Isolate.run(_openThere(server.port));
    expect(await ask(engine.find(left), 'here'), startsWith('here'));
    // this isolate stays, with a connection
    expect(await there(left, 'user'), startsWith('user'));
    expect(server.open, greaterThan(0));
    expect(await Isolate.run(_closeThere(left)), startsWith('there'));
    await until(() => server.open == 0);
    await expectLater(
      ask(engine.find(left), 'late'),
      fails('the pool is closed'),
    );
  });

  test('a close right after the end of the opener, with no use', () async {
    open();
    for (int i = 0; i < 20; i++) {
      int left = await Isolate.run(_openThere(server.port));
      engine.close(left, engine.find(left));
      await expectLater(
        ask(engine.find(left), 'late'),
        fails('the pool is closed'),
      );
    }
  });

  test('an open with no close stays when another open is closed', () async {
    open();
    int left = await Isolate.run(_openThere(server.port));
    int own = engine.open(FakeSettings(server.port, max: 3));
    Pool same = engine.find(own);
    expect(await ask(same, 'own'), startsWith('own'));
    engine.close(own, same);
    expect(await there(left, 'user'), startsWith('user'));
    engine.close(left, engine.find(left));
    await until(() => server.open == 0);
  });

  test('an error of the driver after a stop ends the connection', () async {
    open();
    FakeConnection.breaks = true;
    addTearDown(() => FakeConnection.breaks = FakeConnection.isBroken = false);
    FakeStop never = FakeStop(pool, 'never');
    engine.query(pool, never, const <Object?>[], 0);
    await until(() => server.lines.contains('never'));
    never.cancel();
    await expectLater(never.done, fails('cancelled'));
    FakeConnection.breaks = FakeConnection.isBroken = false;
    expect(await ask(pool, 'next'), 'next 1');
  });

  /// This test is a link itself, with [count] connections of one pool. The last
  /// one has a socket too.
  Future<(SendPort, int, int, List<int>, int, StreamIterator<List<Object?>>)>
  link(String name, int count, {int? max, int maxConnecting = 0}) async {
    ReceivePort port = ReceivePort();
    int me = port.sendPort.nativePort;
    StreamIterator<List<Object?>> answers = StreamIterator<List<Object?>>(
      port.cast<List<Object?>>(),
    );
    Future<List<Object?>> next() async {
      await answers.moveNext().timeout(const Duration(seconds: 5));
      return answers.current;
    }

    int keeper = KeeperPort.find(const FakeDriver(), name);
    KeeperPort.post(keeper, <Object>[Say.hello, me, 5, port.sendPort]);
    SendPort to = (await next())[1]! as SendPort;
    to
      ..send(<Object>[Say.ready, me])
      ..send(<Object>[
        Say.open,
        me,
        1,
        FakeSettings(
          server.port,
          max: max ?? count,
          timeout: 14000000,
          maxConnecting: maxConnecting,
        ).key,
      ]);
    int id = (await next())[2]! as int;
    to.send(<Object>[Say.want, me, id, 0, count, false]);
    List<int> slots = <int>[];
    int fd = -1;
    while (slots.length < count) {
      List<Object?> message = await next();
      if (message[0] != Say.grant) continue;
      slots.add(message[2]! as int);
      fd = message[3]! as int;
    }
    for (int i = 0; i < count; i++) {
      to.send(<Object>[Say.key, me, slots[i], utf8.encode('c${i + 1}')]);
    }
    await until(() => server.connections == count);
    addTearDown(() {
      to.send(<Object>[Say.exit, me]);
      port.close();
    });
    return (to, me, id, slots, fd, answers);
  }

  test('the same stop two times takes no place for ever', () async {
    open();
    var (
      SendPort to,
      int me,
      int _,
      List<int> slots,
      int _,
      StreamIterator<List<Object?>> answers,
    ) = await link(
      'DOX_IOTEST_TWICE',
      5,
    );
    server
      ..canStop = false
      ..stopTime = const Duration(milliseconds: 200);
    for (int slot in <int>[...slots, slots.last]) {
      to.send(<Object>[Say.stop, me, slot]);
    }
    Set<int> stopped = <int>{};
    while (stopped.length < 5) {
      await answers.moveNext().timeout(const Duration(seconds: 3));
      if (answers.current[0] == Say.stopped) {
        stopped.add(answers.current[1]! as int);
      }
    }
    expect(stopped, slots.toSet());
  });

  /// A connection that ended, but the server still works for it. Its stops say
  /// only `maybe`. [stopOthers] sends four more stops, `count` is how many it had
  /// itself, and `isFree`: another connection got its place.
  Future<(void Function(), int Function(), bool Function())> lose(
    String name,
  ) async {
    var (
      SendPort to,
      int me,
      int id,
      List<int> slots,
      int fd,
      StreamIterator<List<Object?>> answers,
    ) = await link(
      name,
      5,
    );
    server
      ..isBusy = true
      ..canStop = false
      ..stopTime = const Duration(seconds: 1);
    // the server works for the last one, and does not see its end
    Uint8List never = utf8.encode('never\n');
    expect(c.sendPartAt(fd, never, 0, never.length), never.length);
    await until(() => server._held.isNotEmpty);
    String free = server._held.containsKey('c1') ? 'c2' : 'c1';
    for (int slot in slots.take(4)) {
      to.send(<Object>[Say.key, me, slot, utf8.encode(free)]);
    }
    ReceivePort stops = ReceivePort();
    int count = 0;
    stops.listen((_) => count++);
    addTearDown(stops.close);
    void stopOthers() {
      for (int slot in slots.take(4)) {
        to.send(<Object>[Say.stop, me, slot]);
      }
    }

    stopOthers();
    await until(() => server.stops == 4);
    int last = slots.last;
    Uint8List key = utf8.encode('${stops.sendPort.nativePort}');
    to
      ..send(<Object>[Say.key, me, last, key])
      ..send(<Object>[Say.lost, me, last, false, false, true, false])
      ..send(<Object>[Say.want, me, id, 4, 1, true]);
    bool isFree = false;
    Future<void> granted() async {
      while (await answers.moveNext()) {
        if (answers.current[0] == Say.grant) isFree = true;
      }
    }

    granted().ignore();
    return (stopOthers, () => count, () => isFree);
  }

  test('each stop of an ended connection gets its time', () async {
    open();
    var (
      void Function() stopOthers,
      int Function() count,
      bool Function() isFree,
    ) = await lose(
      'DOX_IOTEST_TURNS',
    );
    // the first stop waits for its turn, and the second one behind these
    await Future<void>.delayed(const Duration(milliseconds: 100));
    server.stopTime = const Duration(milliseconds: 6500);
    stopOthers();
    await until(() => count() == 1);
    Stopwatch time = Stopwatch()..start();
    while (count() == 1) {
      expect(isFree(), isFalse, reason: 'the second one waits');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(time.elapsedMilliseconds, greaterThan(5500));
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(isFree(), isFalse, reason: 'the server still has it');
    server._clients.values.forEach(_destroy);
    await until(isFree);
  });

  test('an ended connection has its place for 20 s at the most', () async {
    open();
    var (
      void Function() stopOthers,
      int Function() count,
      bool Function() isFree,
    ) = await lose(
      'DOX_IOTEST_LIMIT',
    );
    Stopwatch time = Stopwatch()..start();
    server.stopTime = const Duration(seconds: 2);
    // it gets a turn each 2 s
    while (!isFree() && time.elapsed < const Duration(seconds: 25)) {
      stopOthers();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    expect(count(), greaterThan(4));
    expect(time.elapsed, lessThan(const Duration(seconds: 22)));
    server._clients.values.forEach(_destroy);
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('a close that waits comes also when its isolate ends', () async {
    open(max: 2);
    int left = await Isolate.run(_closeBusy(server.port));
    await until(() => server.open == 0);
    await expectLater(
      ask(engine.find(left), 'late'),
      fails('the pool is closed'),
    );
  });

  for (var (String what, String name, bool lives, bool isLate)
      in <(String, String, bool, bool)>[
        ('before the keeper hears of its end', 'DOX_IOTEST_HELD', false, false),
        ('when only its port is there', 'DOX_IOTEST_ENDED', false, true),
        ('when it lives', 'DOX_IOTEST_LIVES', true, false),
      ]) {
    test('a close in another isolate than the opener $what', () async {
      open();
      // the port of the opener stays open
      var (
        SendPort to,
        int opener,
        int id,
        List<int> _,
        int _,
        StreamIterator<List<Object?>> _,
      ) = await link(
        name,
        1,
      );
      ReceivePort port = ReceivePort();
      int me = port.sendPort.nativePort;
      List<List<Object?>> got = <List<Object?>>[];
      port.cast<List<Object?>>().listen(got.add);
      addTearDown(() {
        to.send(<Object>[Say.exit, me]);
        port.close();
      });
      List<Object> end = <Object>[Say.exit, opener];
      List<Object> join = <Object>[Say.join, me, 1];
      if (isLate) to.send(end);
      to
        ..send(<Object>[Say.hello, me, 6, port.sendPort])
        ..send(<Object>[Say.ready, me])
        ..send(<Object>[Say.close, me, 1])
        // it must not hear that the pool is there, and later that it is not
        ..send(join);
      if (!isLate) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(got.map((List<Object?> message) => message[0]), <int>[
          Say.welcome,
        ]);
        if (lives) to.send(<Object>[Say.here, opener]);
        to.send(end);
      }
      await until(() => got.length > 1);
      expect(
        got[1].take(3),
        lives ? <Object>[Say.pool, 1, id] : <Object>[Say.gone, 1],
      );
    });
  }

  test('a pool of a busy opener is there after a close in this one', () async {
    open();
    ReceivePort port = ReceivePort();
    await Isolate.spawn(_openAndSleep, <Object>[server.port, port.sendPort]);
    int left = await port.first as int;
    engine.close(left, engine.find(left));
    expect(await ask(engine.find(left), 'here'), startsWith('here'));
    // it ends with no answer, and then the close comes
    await until(() => server.open == 0, 5000);
    await expectLater(
      ask(engine.find(left), 'late'),
      fails('the pool is closed'),
    );
  });

  test('a pool of an idle opener stays after a close in this one', () async {
    open();
    ReceivePort port = ReceivePort();
    ReceivePort ended = ReceivePort();
    Isolate child = await Isolate.spawn(_openAndStay, <Object>[
      server.port,
      port.sendPort,
    ]);
    addTearDown(child.kill);
    child.addOnExitListener(ended.sendPort);
    List<Object> said = await port.first as List<Object>;
    int left = said[0] as int;
    SendPort stop = said[1] as SendPort;
    engine.close(left, engine.find(left));
    Stopwatch time = Stopwatch()..start();
    expect(await ask(engine.find(left), 'here'), startsWith('here'));
    // the opener answered: the request did not wait for the limit of a join
    expect(time.elapsed, lessThan(const Duration(milliseconds: 500)));
    stop.send(null);
    await ended.first;
    // the keeper hears of the end too
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await there(left, 'late'), startsWith('late'));
    // the owner ended, so this close works
    engine.close(left, engine.find(left));
  });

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

  test(
    'the error of a lost connection fails no request in the queue',
    () async {
      const FakeDriver driver = FakeDriver('DOX_IOTEST_FAILED');
      ReceivePort keeper = ReceivePort();
      KeeperPort.publish(
        KeeperPort.variableOf(driver),
        0,
        keeper.sendPort.nativePort,
      );
      Engine engine = Engine(driver);
      Pool pool = engine.find(engine.open(FakeSettings(server.port)));
      open();
      FakeRequest request = FakeRequest(PoolRequest.isQuery, 'x')
        ..counter = engine;
      engine.query(pool, request, const <Object?>[], 0);
      SendPort? link;
      await for (Object? message in keeper.timeout(
        const Duration(seconds: 5),
      )) {
        if (message case [Say.hello, int _, int _, SendPort port]) {
          link = port..send(<Object>[Say.welcome, keeper.sendPort]);
        } else if (message case [Say.open, int _, int handle, String key]) {
          int schema = calloc<Int64>().address;
          link!.send(<Object>[Say.pool, handle, 1, key, schema]);
        } else if (message case [Say.want, ...]) {
          link!
            // the link has no such slot any more
            ..send(<Object>[Say.failed, 1, 9, 'of another one'])
            ..send(<Object>[Say.failed, 1, 0, 'its own']);
          break;
        }
      }
      await expectLater(request.done, fails('its own'));
    },
  );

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

  // ---- a clear ----

  FakeStop alone(String line) {
    FakeStop request = FakeStop(pool, line);
    engine.query(pool, request, const <Object?>[], 0);
    return request;
  }

  test('a clear closes the parked connections', () async {
    // free for this long: they go to the keeper, and stay there
    open(max: 2, min: 2, inactive: 100000);
    FakeStop first = alone('slow');
    await Future.wait(<Future<Object?>>[first.done, alone('slow').done]);
    int old = first.conn!.generation;
    await until(() => pool.conns.isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.open, 2);
    expect(pool.clear(old), isTrue);
    await until(() => server.open == 0);
    FakeStop next = alone('next');
    expect(await next.done, 'next 1');
    expect(next.conn!.generation, greaterThan(old));
  });

  test('a clear: free, busy and in a transaction, in two isolates', () async {
    open(max: 4);
    ReceivePort port = ReceivePort();
    StreamIterator<Object?> says = StreamIterator<Object?>(port);
    Isolate child = await Isolate.spawn(_answer, <Object>[
      handle,
      port.sendPort,
    ]);
    addTearDown(child.kill);
    await says.moveNext();
    SendPort to = says.current! as SendPort;
    // a free one of this isolate too
    FakeStop busy = alone('slow');
    FakeStop free = alone('free');
    expect(await free.done, 'free 1');
    PoolConnection one = free.conn!;
    int tx = await begin(pool);
    FakeStop other = alone('other');
    await other.done;
    expect(server.open, 4);
    expect(pool.clear(one.generation), isTrue);
    expect(one.isStale, isTrue);
    // the free ones of both isolates
    await until(() => server.open == 2);
    // not on the one that is busy
    expect(await ask(pool, 'next'), 'next 1');
    expect(await ask(pool, 'inside', tx), startsWith('inside'));
    to.send('again');
    await says.moveNext();
    // maybe on the one of `next`, which is free
    expect(says.current, startsWith('again'));
    expect(await busy.done, 'slow 1');
    expect(await commit(pool, tx), startsWith('COMMIT'));
    expect(busy.conn!.isStale, isTrue);
    await until(() => pool.conns.every((PoolConnection c) => !c.isStale));
    await until(() => server.open == server.connections - 4);
    expect(server.connections, inInclusiveRange(5, 6));
    int left = server.open;
    // the error of an old one comes late
    expect(pool.clear(one.generation), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.open, left);
    await says.cancel();
  });

  test('a clear during the login: the requests get a new one', () async {
    server.loginTime = const Duration(milliseconds: 200);
    open();
    List<Future<Object?>> all = <Future<Object?>>[
      for (int i = 0; i < 3; i++) ask(pool, 'q$i'),
    ];
    FakeStop cancelled = FakeStop(pool, 'cancelled', alone: false);
    engine.query(pool, cancelled, const <Object?>[], 0);
    await until(() => server.logins == 1);
    PoolConnection old = pool.conns.single;
    expect(pool.clear(old.generation), isTrue);
    cancelled.cancel();
    await expectLater(cancelled.done, fails('cancelled'));
    expect(await Future.wait(all), <String>['q0 1', 'q1 2', 'q2 3']);
    expect(server.connections, 2);
    expect(old.state, PoolConnection.closed);
  });

  test('a clear during the login for a transaction', () async {
    server.loginTime = const Duration(milliseconds: 200);
    open();
    Future<int> begun = begin(pool);
    Future<Object?> waits = ask(pool, 'waits');
    await until(() => server.logins == 1);
    expect(pool.clear(pool.conns.single.generation), isTrue);
    int tx = await begun;
    expect(await ask(pool, 'inside', tx), 'inside 2');
    await commit(pool, tx);
    expect(await waits, 'waits 4');
    expect(server.connections, 2);
  });

  test('a clear does not take the end of a transaction away', () async {
    FakeConnection.checksStale = false;
    addTearDown(() => FakeConnection.checksStale = true);
    open();
    int tx = await begin(pool);
    FakeStop slow = FakeStop(pool, 'slow');
    engine.query(pool, slow, const <Object?>[], tx);
    await until(() => server.lines.contains('slow'));
    // these wait for the end of the slow one
    Future<Object?> inside = ask(pool, 'inside', tx);
    Future<Object?> committed = commit(pool, tx);
    Future<Object?> outside = ask(pool, 'outside');
    expect(pool.clear(slow.conn!.generation), isTrue);
    expect(await slow.done, 'slow 2');
    expect(await inside, 'inside 3');
    expect(await committed, 'COMMIT 4');
    expect(await outside, 'outside 1');
    expect(server.connections, 2);
  });

  test('a clear while a slot is on the way, and with a queue', () async {
    open(max: 2);
    FakeStop slow = alone('slow');
    await until(() => server.lines.contains('slow'));
    FakeStop second = alone('second');
    // the keeper has the message that wants a slot
    await Future<void>.value();
    List<Future<Object?>> queued = askAlone(3);
    expect(pool.clear(slow.conn!.generation), isTrue);
    expect(await second.done, 'second 1');
    expect(second.conn!.isStale, isFalse);
    await Future.wait(queued);
    expect(await slow.done, 'slow 1');
  });

  test('an old clear of another isolate does nothing', () async {
    open();
    var (
      SendPort to,
      int me,
      int id,
      List<int> _,
      int _,
      StreamIterator<List<Object?>> answers,
    ) = await link(
      'DOX_IOTEST_CLEAR',
      1,
    );
    to
      ..send(<Object>[Say.clear, me, id, 0])
      ..send(<Object>[Say.clear, me, id, 0])
      ..send(<Object>[Say.find, me, 77]);
    List<Object?> got = <Object?>[];
    while (got.isEmpty || got.last != Say.left) {
      await answers.moveNext().timeout(const Duration(seconds: 3));
      got.add(answers.current[0]);
    }
    expect(got.where((Object? kind) => kind == Say.cleared), hasLength(1));
  });

  test(
    'a broken connection clears the pool before its requests fail',
    () async {
      FakeConnection.isCluster = true;
      addTearDown(() => FakeConnection.isCluster = false);
      open(max: 3);
      List<FakeStop> busy = <FakeStop>[alone('slow'), alone('slow')];
      await until(() => server.lines.length == 2);
      FakeStop bad = alone('end');
      // No place is free. These must not go to an old connection.
      List<Future<Object?>> queued = askAlone(3);
      await expectLater(bad.done, fails('connection closed'));
      for (Future<Object?> one in queued) {
        expect(await one, startsWith('alone'));
      }
      for (FakeStop one in busy) {
        expect(await one.done, 'slow 1');
        expect(one.conn!.isStale, isTrue);
      }
      // the login fails: its request gets the error, and does not try for ever
      await until(() => server.open == pool.conns.length);
      pool.clear(pool.conns.first.generation);
      server.refuses = 1;
      await expectLater(ask(pool, 'x'), fails('connection closed'));
      expect(await ask(pool, 'y'), 'y 1');
    },
  );

  test('a watch clears a pool, under the work of three isolates', () async {
    open(max: 4);
    ReceivePort port = ReceivePort();
    List<SendPort> stops = <SendPort>[];
    List<List<Object?>> results = <List<Object?>>[];
    port.listen((Object? message) {
      if (message is SendPort) stops.add(message);
      // and not the strings of the watch
      if (message is List<Object?>) results.add(message);
    });
    addTearDown(port.close);
    for (int i = 0; i < 3; i++) {
      Isolate child = await Isolate.spawn(_hammer, <Object>[
        handle,
        port.sendPort,
      ]);
      addTearDown(child.kill);
    }
    await until(() => stops.length == 3);
    FakeListener watch = FakeListener();
    engine.openWatch('clears ${port.sendPort.nativePort}', watch);
    addTearDown(watch.close);
    String settings = pool.settings!.key;
    for (int i = 1; i <= 15; i++) {
      watch.say('clear $settings');
      await until(() => watch.got.length == i);
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    expect(watch.got, everyElement('cleared true'));
    for (SendPort stop in stops) {
      stop.send(null);
    }
    await until(() => results.length == 3);
    for (List<Object?> result in results) {
      expect(result, hasLength(1), reason: 'the errors');
      expect(result[0], greaterThan(0));
    }
    expect(server.connections, greaterThan(15));
    // no such pool
    watch.say('clear ${FakeSettings(1).key}');
    await until(() => watch.got.last == 'cleared false');
  });

  // ---- the limit of the connects ----

  test('only some connections are on the way at one time', () async {
    server.loginTime = const Duration(milliseconds: 50);
    open(max: 10, maxConnecting: 2);
    List<Future<Object?>> all = <Future<Object?>>[
      for (int i = 0; i < 6; i++) alone('slow').done,
      for (int i = 0; i < 4; i++) there(handle, 'slow'),
    ];
    for (Object? answer in await Future.wait(all)) {
      expect(answer, startsWith('slow'));
    }
    expect(server.mostLogins, 2);
    expect(server.connections, greaterThan(4));
  });

  test('a connect that fails gives its place to the next one', () async {
    open(max: 8, maxConnecting: 1);
    server.refuses = 3;
    List<Object?> all = await Future.wait(<Future<Object?>>[
      for (int i = 0; i < 6; i++)
        alone('x').done.then((_) => 'good', onError: (Object e) => '$e'),
    ]).timeout(const Duration(seconds: 3));
    expect(all.where((Object? s) => s == 'connection closed'), hasLength(3));
    expect(all.where((Object? s) => s == 'good'), hasLength(3));
    expect(server.mostLogins, 1);

    // nobody listens there
    ServerSocket gone = await ServerSocket.bind('127.0.0.1', 0);
    FakeSettings settings = FakeSettings(
      gone.port,
      max: 4,
      maxConnecting: 1,
      timeout: 20000000,
    );
    await gone.close();
    int other = engine.open(settings);
    Pool bad = engine.find(other);
    await Future.wait(<Future<void>>[
      for (int i = 0; i < 4; i++)
        expectLater(
          ask(bad, 'x'),
          // and not the timeout of the request
          throwsA(
            isA<FakeException>().having(
              (FakeException e) => e.message,
              'text',
              startsWith('connect: '),
            ),
          ),
        ),
      // one after the other, and Windows tries each for approximately 2 s
    ]).timeout(Duration(seconds: c.isWindows ? 15 : 3));
    engine.close(other, bad);
  });

  test('an isolate that is killed in its login gives the place back', () async {
    open(max: 4, maxConnecting: 1);
    server.mutes = 1;
    ReceivePort port = ReceivePort();
    Isolate child = await Isolate.spawn(_busy, <Object>[handle, port.sendPort]);
    await until(() => server.logins == 1);
    Future<Object?> waits = ask(pool, 'x');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.connections, 1);
    child.kill(priority: Isolate.immediate);
    expect(await waits.timeout(const Duration(seconds: 2)), 'x 1');
    port.close();
  });

  test('a connect with no end gives its place back after its time', () async {
    open(max: 4, maxConnecting: 1, timeout: 30000000);
    server.mutes = 1;
    Stopwatch time = Stopwatch()..start();
    FakeStop first = alone('first');
    await until(() => server.logins == 1);
    FakeStop second = alone('second');
    // at the same time: a link that is too busy to say anything
    await server.stop();
    LineServer quiet = server = await LineServer.start();
    var (
      SendPort to,
      int me,
      int id,
      List<int> _,
      int _,
      StreamIterator<List<Object?>> answers,
    ) = await link(
      'DOX_IOTEST_BUSY',
      1,
      max: 2,
      maxConnecting: 1,
    );
    to.send(<Object>[Say.want, me, id, 1, 1, false]);
    Future<Duration> granted() async {
      while (await answers.moveNext()) {
        if (answers.current[0] == Say.grant) return time.elapsed;
      }
      throw StateError('no message');
    }

    Future<Duration> next = granted();
    await expectLater(first.done, fails('connect: connection timed out'));
    expect(time.elapsed.inMilliseconds, inInclusiveRange(14900, 17000));
    // [server] does not listen any more, and the connect came to its end
    await expectLater(second.done, throwsA(isA<FakeException>()));
    expect((await next).inMilliseconds, inInclusiveRange(19900, 22000));
    expect(quiet.connections, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 1)));
}
