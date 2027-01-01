import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_io/open_fds.dart';
import 'package:dox_io/poller.dart';
import 'package:dox_io/waker.dart';
import 'package:dox_io/libc.dart' as c;
import 'package:test/test.dart';

final Uint8List _loopback = Uint8List.fromList(<int>[127, 0, 0, 1]);

/// Windows: only an event says that a connect is up.
int _eventsOf(Poller poller, int fd) {
  if (!c.isWindows) return 0;
  int n = poller.waitNow();
  for (int i = 0; i < n; i++) {
    if (poller.fdAt(i) == fd) return poller.eventsAt(i);
  }
  return 0;
}

/// A connection that is up, on our side.
Future<int> _dial(Poller poller, int port) async {
  int fd = c.dialSocket(_loopback);
  if (fd < 0) throw StateError('no socket');
  poller.set(fd, c.epollIn | c.epollOut, add: true, use: 0);
  // no expect: an isolate of a test calls this too
  if (!c.connect(fd, _loopback, port)) throw StateError('no connection');
  for (int i = 0; c.dialState(fd, _eventsOf(poller, fd)) != 1; i++) {
    if (i == 500) throw StateError('no connection');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  poller.set(fd, c.epollIn, use: 0);
  return fd;
}

void main() {
  late ServerSocket peer;
  late StreamIterator<Socket> peers;
  setUp(() async {
    peer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    peers = StreamIterator<Socket>(peer);
  });
  tearDown(() => peer.close());

  Future<Socket> next() async {
    expect(await peers.moveNext(), isTrue);
    return peers.current;
  }

  test('one long connection: bytes both ways, one wake for each arm', () async {
    Poller poller = Poller();
    StreamController<void> wakes = StreamController<void>();
    int woken = 0;
    Waker waker = Waker(poller, () {
      woken++;
      wakes.add(null);
    })..busy(true);
    StreamIterator<void> wake = StreamIterator<void>(wakes.stream);
    int fd = await _dial(poller, peer.port);
    Socket socket = await next();
    StreamIterator<Uint8List> got = StreamIterator<Uint8List>(socket);
    Uint8List buf = Uint8List(64);
    for (int round = 0; round < 50; round++) {
      while (poller.waitNow() > 0) {} // nothing old
      waker.arm();
      expect(c.send(fd, Uint8List.fromList(<int>[round])), 1);
      expect(await got.moveNext(), isTrue);
      expect(got.current, <int>[round]);
      socket.add(<int>[round, 7]);
      do {
        await wake.moveNext();
        if (poller.waitNow() == 0) waker.arm();
      } while (poller.waitNow() == 0);
      expect(poller.fdAt(0), fd);
      expect(poller.eventsAt(0) & c.epollIn, isNot(0));
      expect(c.recv(fd, buf, buf.length), 2);
      expect(buf[0], round);
    }
    // off until the next arm: no message for each event
    int before = woken;
    socket.add(<int>[1]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    socket.add(<int>[2]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(woken - before, lessThanOrEqualTo(1));
    c.closeSocket(fd);
    waker.stop();
    poller.close();
    socket.destroy();
  });

  test('bytes that came before their interest wake the isolate', () async {
    Poller poller = Poller();
    Completer<void> woken = Completer<void>();
    Waker waker = Waker(poller, () {
      if (!woken.isCompleted) woken.complete();
    })..busy(true);
    int fd = await _dial(poller, peer.port);
    Socket socket = await next();
    // as in a connect: the server can say something before we look for it
    poller.set(fd, c.epollOut, use: 0);
    socket.add(<int>[1]);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(poller.waitNow(), 1);
    expect(poller.eventsAt(0) & c.epollIn, 0);
    poller.set(fd, c.epollIn, use: 0);
    waker.arm();
    await woken.future.timeout(const Duration(seconds: 3));
    expect(poller.waitNow(), 1);
    expect(poller.eventsAt(0) & c.epollIn, isNot(0));
    c.closeSocket(fd);
    waker.stop();
    poller.close();
    socket.destroy();
  });

  test('a connect that fails', () async {
    int port = peer.port;
    await peer.close();
    Poller poller = Poller();
    int fd = c.dialSocket(_loopback);
    poller.set(fd, c.epollIn | c.epollOut, add: true, use: 0);
    bool goesOn = c.connect(fd, _loopback, port);
    int state = 0;
    // Windows tries for approximately 2 seconds
    for (int i = 0; goesOn && state == 0 && i < 1000; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      if (poller.waitNow() > 0) {
        state = c.dialState(fd, poller.eventsAt(0));
      }
    }
    expect(goesOn ? state : -1, -1);
    c.closeSocket(fd);
    poller.close();
  });

  test('an ignored socket gives no event, also no hang-up', () async {
    Poller poller = Poller();
    int fd = await _dial(poller, peer.port);
    Socket socket = await next();
    while (poller.waitNow() > 0) {}
    poller.ignore(fd);
    socket.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(poller.waitNow(), 0);
    poller.set(fd, c.epollIn, add: true, use: 0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(poller.waitNow(), 1);
    c.closeSocket(fd);
    poller.close();
  });

  // The poller has no table by file number: the owner of a file keeps the use.
  test(
    'an event has the use of its file, a closed file has its old one',
    () async {
      Poller poller = Poller();
      int first = poller.newUse();
      int second = poller.newUse();
      expect(second, isNot(first));
      int fd = -1;
      int copy = -1;
      Socket? oldPeer;
      // the other suites of this process can take or free a number between the
      // two sockets: then again
      for (int i = 0; i < 20; i++) {
        int old = c.dialSocket(_loopback);
        poller.set(old, c.epollIn, add: true, use: first);
        expect(c.connect(old, _loopback, peer.port), isTrue);
        oldPeer = await next();
        // what a process has that just forked: F_DUPFD
        copy = c.fcntl(old, 0, 200);
        c.closeSocket(old);
        fd = c.dialSocket(_loopback);
        if (fd == old) break;
        c.closeSocket(fd);
        c.close(copy);
        oldPeer.destroy();
        fd = -1;
      }
      expect(fd, isNot(-1));
      poller.set(fd, c.epollIn, add: true, use: second);
      expect(c.connect(fd, _loopback, peer.port), isTrue);
      Socket nextPeer = await next();
      Set<int> usesNow() => <int>{
        for (int i = 0, n = poller.waitNow(); i < n; i++)
          if (poller.fdAt(i) == fd) poller.useAt(i),
      };
      // bytes for the closed file: Linux still tells of it, with its use
      oldPeer!.add(<int>[1]);
      await oldPeer.flush();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(usesNow(), Platform.isLinux ? <int>{first} : isEmpty);
      nextPeer.add(<int>[2]);
      await nextPeer.flush();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        usesNow(),
        Platform.isLinux ? <int>{first, second} : <int>{second},
      );
      // a change of the events keeps the use
      poller.set(fd, c.epollIn | c.epollOut, use: second);
      expect(usesNow(), contains(second));
      c.close(copy);
      c.closeSocket(fd);
      oldPeer.destroy();
      nextPeer.destroy();
      poller.close();
    },
    testOn: '!windows',
  );

  test('due: a near time, then an earlier one', () async {
    Poller poller = Poller();
    Completer<int> came = Completer<int>();
    Stopwatch clock = Stopwatch()..start();
    Waker waker = Waker(
      poller,
      () {},
      onDue: () {
        if (!came.isCompleted) came.complete(clock.elapsedMilliseconds);
      },
    )..busy(true);
    await waker.ready;
    waker
      ..due(Timeline.now + 60000000)
      ..due(Timeline.now + 300000);
    int ms = await came.future.timeout(const Duration(seconds: 5));
    expect(ms, inInclusiveRange(250, 2000));
    waker.stop();
    poller.close();
  });

  test('due: the same time again comes again', () async {
    Poller poller = Poller();
    StreamController<void> dues = StreamController<void>();
    Waker waker = Waker(poller, () {}, onDue: () => dues.add(null))..busy(true);
    await waker.ready;
    StreamIterator<void> due = StreamIterator<void>(dues.stream);
    int at = Timeline.now + 100000;
    for (int i = 0; i < 3; i++) {
      waker.due(at);
      await due.moveNext().timeout(const Duration(seconds: 5));
    }
    // and the next time is not lost
    waker.due(Timeline.now + 100000);
    await due.moveNext().timeout(const Duration(seconds: 5));
    waker.stop();
    poller.close();
    await due.cancel();
  });

  test('two wakers of one isolate wake alone', () async {
    List<Poller> pollers = <Poller>[Poller(), Poller()];
    List<int> woken = <int>[0, 0];
    List<Waker> wakers = <Waker>[
      for (int i = 0; i < 2; i++) Waker(pollers[i], () => woken[i]++),
    ];
    List<int> fds = <int>[];
    List<Socket> sockets = <Socket>[];
    for (int i = 0; i < 2; i++) {
      fds.add(await _dial(pollers[i], peer.port));
      sockets.add(await next());
    }
    for (int turn = 0; turn < 4; turn++) {
      int i = turn % 2;
      for (int k = 0; k < 2; k++) {
        c.recv(fds[k], Uint8List(16), 16);
        pollers[k].waitNow();
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      woken.fillRange(0, 2, 0);
      wakers[0].arm();
      wakers[1].arm();
      sockets[i].add(<int>[1]);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(woken[i], greaterThan(0), reason: 'turn $turn');
      expect(woken[1 - i], 0, reason: 'turn $turn');
    }
    // one stops, the other goes on
    wakers[0].stop();
    pollers[0].close();
    c.recv(fds[1], Uint8List(16), 16);
    woken[1] = 0;
    wakers[1].arm();
    sockets[1].add(<int>[1]);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(woken[1], greaterThan(0));
    wakers[1].stop();
    pollers[1].close();
    fds.forEach(c.closeSocket);
    for (Socket socket in sockets) {
      socket.destroy();
    }
  });

  test('a dead isolate: its sockets close', () async {
    ReceivePort up = ReceivePort();
    Isolate isolate = await Isolate.spawn(_holdSocket, <Object>[
      up.sendPort,
      peer.port,
    ]);
    Socket socket = await next();
    await up.first;
    Future<void> closed = socket.drain<void>().catchError((Object _) {});
    isolate.kill(priority: Isolate.immediate);
    await closed.timeout(const Duration(seconds: 5));
    socket.destroy();
  });

  test('a waker that is not busy lets its isolate end', () async {
    for (bool stop in <bool>[true, false]) {
      ReceivePort end = ReceivePort();
      await Isolate.spawn(_shortLife, stop, onExit: end.sendPort);
      await end.first.timeout(const Duration(seconds: 5));
    }
  });

  test('a new waker right after the last one stopped', () async {
    for (int i = 0; i < 20; i++) {
      Poller poller = Poller();
      Completer<void> woke = Completer<void>();
      Waker waker = Waker(poller, () {
        if (!woke.isCompleted) woke.complete();
      })..busy(true);
      int fd = await _dial(poller, peer.port);
      Socket socket = await next();
      poller.waitNow();
      waker.arm();
      socket.add(<int>[1]);
      await woke.future.timeout(const Duration(seconds: 5));
      c.closeSocket(fd);
      waker.stop();
      poller.close();
      socket.destroy();
    }
    // longer than the helper stays without a waker
    await Future<void>.delayed(const Duration(seconds: 4));
    Poller poller = Poller();
    Completer<void> due = Completer<void>();
    Waker waker = Waker(poller, () {}, onDue: due.complete)
      ..busy(true)
      ..due(Timeline.now + 1000);
    await due.future.timeout(const Duration(seconds: 5));
    waker.stop();
    poller.close();
  });
}

Future<void> _holdSocket(List<Object> args) async {
  Poller poller = Poller();
  Waker waker = Waker(poller, () {})..busy(true);
  int fd = await _dial(poller, args[1] as int);
  OpenFds.add(fd);
  waker.arm();
  await waker.ready;
  // the helper runs also on Linux and macOS
  await Waker.hold();
  (args[0] as SendPort).send(null);
}

void _shortLife(bool stop) {
  Poller poller = Poller();
  Waker waker = Waker(poller, () {})..arm();
  if (stop) {
    waker.stop();
    poller.close();
  }
}
