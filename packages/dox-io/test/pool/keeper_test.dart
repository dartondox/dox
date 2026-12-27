import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/pool.dart';
import 'package:test/test.dart';

import 'fake_driver.dart';

/// Starts [main] of a small program in an isolate group of its own.
Future<Isolate> _spawnGroup(
  String main,
  Object? message,
) async => Isolate.spawnUri(
  Uri.dataFromString(
    "import '${Directory.current.uri.resolve('test/pool/fake_driver.dart')}';"
    'void main(List<String> a, Object? message) {'
    'List<Object> m = message as List<Object>; $main }',
    mimeType: 'application/dart',
  ),
  const <String>[],
  message,
  packageConfig: await Isolate.packageConfig,
);

void main() {
  const FakeDriver driver = FakeDriver();

  test('isolates of many groups that start at once find one keeper', () async {
    String name = 'DOX_IOTEST_RACE';
    ReceivePort answers = ReceivePort();
    List<Object> args = <Object>[answers.sendPort, name];
    await Future.wait(<Future<Isolate>>[
      for (int i = 0; i < 4; i++) Isolate.spawn(findKeeper, args),
      for (int i = 0; i < 4; i++) _spawnGroup('findKeeper(m);', args),
    ]);
    List<Object?> found = await answers
        .take(8)
        .toList()
        .timeout(const Duration(seconds: 30));
    expect(found.toSet(), hasLength(1));
    expect(KeeperPort.find(driver, name), found.first);
    // it lives on after the isolate that started it
    expect(KeeperPort.post(found.first! as int, 0), isTrue);
  });

  test('a dead keeper: the next one takes its place', () {
    String name = 'DOX_IOTEST_DEAD';
    RawReceivePort dead = RawReceivePort();
    int number = numberOf(dead.sendPort);
    dead.close();
    expect(KeeperPort.publish(name, 0, number), number);
    int found = KeeperPort.find(driver, name);
    expect(found, isNot(number));
    expect(KeeperPort.find(driver, name), found);
    // the first one stays
    expect(KeeperPort.publish(name, 0, 5), number);
  });

  test('a parked connection goes out again only while it is fine', () async {
    // this test is a link itself, and the server too
    ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
    StreamIterator<Socket> clients = StreamIterator<Socket>(server);
    ReceivePort port = ReceivePort();
    StreamIterator<Object?> answers = StreamIterator<Object?>(port);
    int keeper = KeeperPort.find(driver, 'DOX_IOTEST_PARK');
    int me = numberOf(port.sendPort);
    PoolSettings settings(int idle) => FakeSettings(server.port, idle: idle);
    Future<List<Object?>> next(int kind) async {
      while (await answers.moveNext().timeout(const Duration(seconds: 5))) {
        List<Object?> message = answers.current as List<Object?>;
        if (message[0] == kind) return message;
      }
      throw StateError('no message');
    }

    KeeperPort.post(keeper, <Object>[Say.hello, me, 5, port.sendPort]);
    SendPort to = (await next(Say.welcome))[1] as SendPort;
    to.send(<Object>[Say.ready, me]);
    to.send(<Object>[Say.open, me, 1, settings(0).key]);
    int pool = (await next(Say.pool))[2] as int;
    void want() => to.send(<Object>[Say.want, me, pool, 0, 1, false]);
    void give(Object? slot, [Uint8List? fresh]) => to.send(<Object?>[
      Say.give,
      me,
      slot,
      Timeline.now,
      false,
      <Object?>[1, 2, 3],
      fresh ?? Uint8List(8),
    ]);

    want();
    List<Object?> grant = await next(Say.grant);
    await clients.moveNext();
    Socket client = clients.current;
    int option(int level, int name) {
      Uint8List value = Uint8List(4);
      expect(c.getOption(grant[3]! as int, level, name, value), 0);
      return ByteData.sublistView(value).getInt32(0, Endian.host);
    }

    expect(option(c.solSocket, c.soKeepAlive), isNot(0));
    expect(option(c.ipprotoTcp, c.tcpKeepIdle), 60);
    expect(option(c.ipprotoTcp, c.tcpKeepInterval), 10);
    expect(option(c.ipprotoTcp, c.tcpKeepCount), 6);
    give(grant[2]);
    want();
    List<Object?> take = await next(Say.take);
    expect(take[2], isNot(grant[2]), reason: 'another slot');
    expect(take[3], grant[3], reason: 'the same socket');
    expect(take[9], <int>[1, 2, 3]);
    expect(take[11], 8, reason: 'the statements');
    // the old slot is no slot any more
    to.send(<Object?>[Say.lost, me, grant[2], false, false, false, false]);
    // bytes that came while it is parked: another one opens
    give(take[2]);
    client.add(<int>[1]);
    await client.flush();
    client.listen(null, onDone: client.destroy);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    want();
    grant = await next(Say.grant);
    await clients.moveNext();
    // it had to wait for the end of the other one, see [Say.full]
    to.send(<Object>[Say.calm, me, pool]);
    // the server closed it
    give(grant[2]);
    clients.current.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    want();
    grant = await next(Say.grant);
    await clients.moveNext();
    // The keeper can not keep these statements, and can not read these
    // settings. Both times it goes on, and the slot gets free.
    to.send(<Object>[Say.calm, me, pool]);
    give(grant[2], Uint8List(3));
    to.send(<Object>[Say.open, me, 9, 'no settings']);
    clients.current.listen(null, onDone: clients.current.destroy);
    want();
    await next(Say.grant);
    await clients.moveNext();
    to.send(<Object>[Say.close, me, 1]);
    await next(Say.shut);

    // the driver sets the options of the socket
    PoolSettings tuned = FakeSettings(server.port, keepAlive: 33);
    to.send(<Object>[Say.open, me, 3, tuned.key]);
    pool = (await next(Say.pool))[2] as int;
    want();
    grant = await next(Say.grant);
    await clients.moveNext();
    clients.current.listen(null, onDone: clients.current.destroy);
    expect(option(c.solSocket, c.soKeepAlive), isNot(0));
    expect(option(c.ipprotoTcp, c.tcpKeepIdle), 33);
    to.send(<Object>[Say.close, me, 3]);
    await next(Say.shut);

    // over its idle time: it closes with no message
    to.send(<Object>[Say.open, me, 2, settings(200000).key]);
    pool = (await next(Say.pool))[2] as int;
    want();
    grant = await next(Say.grant);
    await clients.moveNext();
    give(grant[2]);
    Stopwatch time = Stopwatch()..start();
    await clients.current.drain<void>().timeout(const Duration(seconds: 3));
    expect(time.elapsedMilliseconds, greaterThan(100));
    to.send(<Object>[Say.exit, me]);
    await answers.cancel();
    await clients.cancel();
  });

  test('an isolate that ends before it is ready leaves nothing', () async {
    int keeper = KeeperPort.find(driver, 'DOX_IOTEST_HELLO');
    ReceivePort port = ReceivePort();
    StreamIterator<Object?> answers = StreamIterator<Object?>(port);
    Future<Object?> hello(SendPort from) async {
      KeeperPort.post(keeper, <Object>[Say.hello, numberOf(from), 5, from]);
      await answers.moveNext().timeout(const Duration(seconds: 5));
      return (answers.current as List<Object?>).first;
    }

    RawReceivePort dead = RawReceivePort();
    KeeperPort.post(keeper, <Object>[
      Say.hello,
      numberOf(dead.sendPort),
      5,
      dead.sendPort,
    ]);
    expect(await hello(port.sendPort), Say.refused, reason: 'the same tag');
    dead.close();
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect(await hello(port.sendPort), Say.welcome);
    KeeperPort.post(keeper, <Object>[Say.exit, numberOf(port.sendPort)]);
    await answers.cancel();
  });

  test(
    'a connection that is lost in the middle: the driver stops it',
    () async {
      ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
      StreamIterator<Socket> clients = StreamIterator<Socket>(server);
      ReceivePort port = ReceivePort();
      StreamIterator<Object?> answers = StreamIterator<Object?>(port);
      ReceivePort stops = ReceivePort();
      int keeper = KeeperPort.find(driver, 'DOX_IOTEST_STOP');
      int me = numberOf(port.sendPort);
      Future<List<Object?>> next() async {
        await answers.moveNext().timeout(const Duration(seconds: 5));
        return answers.current as List<Object?>;
      }

      KeeperPort.post(keeper, <Object>[Say.hello, me, 5, port.sendPort]);
      SendPort to = (await next())[1] as SendPort;
      to.send(<Object>[Say.ready, me]);
      to.send(<Object>[Say.open, me, 1, FakeSettings(server.port).key]);
      int pool = (await next())[2] as int;
      to.send(<Object>[Say.want, me, pool, 0, 1, false]);
      List<Object?> grant = await next();
      expect(grant[0], Say.grant);
      await clients.moveNext();
      Uint8List key = utf8.encode('${numberOf(stops.sendPort)}');
      to.send(<Object>[Say.key, me, grant[2]!, key]);
      to.send(<Object>[Say.lost, me, grant[2]!, false, false, true, false]);
      // its place is not free: the server still has the connection
      to.send(<Object>[Say.want, me, pool, 0, 1, false]);
      expect((await next())[0], Say.full);
      expect(
        await stops.first.timeout(const Duration(seconds: 3)),
        '127.0.0.1',
      );
      clients.current.destroy();
      expect((await next())[0], Say.grant);

      // nobody listens there any more
      int gone = server.port;
      await clients.cancel();
      to.send(<Object>[Say.open, me, 2, FakeSettings(gone, max: 2).key]);
      pool = (await next())[2] as int;
      to.send(<Object>[Say.want, me, pool, 0, 1, false]);
      List<Object?> message = await next();
      if (message[0] == Say.grant) {
        to.send(<Object>[Say.redial, me, message[2]!, 'refused']);
        message = await next();
      }
      expect(message[0], Say.failed);
      expect(message[3], startsWith('connect: '));
      to.send(<Object>[Say.exit, me]);
      await answers.cancel();
    },
  );
}
