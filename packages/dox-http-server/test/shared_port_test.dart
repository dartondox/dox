// One port, many isolates: SO_REUSEPORT on Linux, one shared listening
// socket on macOS (see dupListener) and Windows (see SharedListener).
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:dox_io/dox_io.dart' as dox show ServerSocket;
import 'package:dox_io/listener.dart' show dupListener;
import 'package:dox_io/libc.dart' as c;
import 'package:test/test.dart';

import 'shared_port_worker.dart';

/// a blocking socket, like one of other code in the process
@Native<Int32 Function(Int32, Int32, Int32)>(symbol: 'socket')
external int _blockingSocket(int domain, int type, int protocol);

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

Future<void> spreadAndClose({required bool groups}) async {
  int port = await freePort();
  List<Worker> workers = <Worker>[];
  for (int i = 0; i < 3; i++) {
    workers.add(await Worker.start(port, 'w$i', groups: groups));
  }
  List<String> ids = await burst(port, 64, 'a', workers);
  expect(ids, hasLength(64));
  expect(ids.toSet().difference(<String>{'w0', 'w1', 'w2'}), isEmpty);
  expect(ids.toSet().length, greaterThan(1), reason: '$ids');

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

/// An isolate dies with no close: its clients are closed, and every new
/// client gets an answer from another isolate.
Future<void> crashOne({required bool groups}) async {
  int port = await freePort();
  List<Worker> workers = <Worker>[
    for (int i = 0; i < 3; i++) await Worker.start(port, 'w$i', groups: groups),
  ];
  List<Socket> open = <Socket>[];
  List<String> ids = <String>[];
  List<Future<void>> gone = <Future<void>>[];
  for (int i = 0; i < 40; i++) {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, port);
    addTearDown(s.destroy);
    s.write('GET /?work=2 HTTP/1.1\r\nHost: x\r\n\r\n');
    Completer<String> id = Completer<String>();
    Completer<void> done = Completer<void>();
    void end([Object? _]) {
      if (!done.isCompleted) done.complete();
    }

    s.listen(
      (Uint8List b) {
        if (!id.isCompleted) id.complete(latin1.decode(b).split('\r\n').last);
      },
      onDone: end,
      onError: end,
    );
    open.add(s);
    ids.add(await id.future.timeout(const Duration(seconds: 20)));
    gone.add(done.future);
  }
  // one isolate can get all the clients: crash one that has some
  String dead = ids.first;
  Worker crashed = workers.firstWhere((Worker w) => w.id == dead);
  workers.remove(crashed);
  crashed.crash();
  await Future.wait(<Future<void>>[
    for (int i = 0; i < open.length; i++)
      if (ids[i] == dead) gone[i],
  ]).timeout(const Duration(seconds: 20));

  List<String> after = await burst(port, 64, 'c', workers);
  expect(after, hasLength(64));
  expect(after, isNot(contains(dead)));
  for (Worker w in workers) {
    await w.close();
  }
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

  test('an isolate that dies leaves no client behind', () async {
    await crashOne(groups: false);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('an isolate group that dies leaves no client behind', () async {
    await crashOne(groups: true);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('Linux: a client has TCP keep-alive', () async {
    DoxHttpServer server = await DoxHttpServer.bind(0);
    addTearDown(() => server.close(force: true));
    server.listen(_answerMain);
    Socket s = await Socket.connect('127.0.0.1', server.port);
    addTearDown(s.destroy);
    s.write('GET / HTTP/1.1\r\nHost: x\r\n\r\n');
    await s.first;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    String hex(int port) =>
        port.toRadixString(16).toUpperCase().padLeft(4, '0');
    // the server side of the connection: local port, client port, and the
    // timer (02: keep-alive)
    List<String> line =
        <String>[
              ...File('/proc/net/tcp6').readAsLinesSync(),
              ...File('/proc/net/tcp').readAsLinesSync(),
            ]
            .firstWhere((String l) {
              List<String> f = l.trim().split(RegExp(' +'));
              return f[1].endsWith(':${hex(server.port)}') &&
                  f[2].endsWith(':${hex(s.port)}');
            })
            .trim()
            .split(RegExp(' +'));
    expect(line[5], startsWith('02:'));
  }, testOn: 'linux');

  test('isolates that bind at the same time all get clients', () async {
    int port = await freePort();
    List<Worker> workers = await Future.wait(<Future<Worker>>[
      for (int i = 0; i < 4; i++) Worker.start(port, 'w$i', maxConnections: 1),
    ]);
    // one connection each: a server with a socket of its own would leave
    // its clients waiting on macOS
    List<Socket> open = <Socket>[
      for (int i = 0; i < 4; i++)
        await Socket.connect(InternetAddress.loopbackIPv4, port),
    ];
    Set<String> ids = (await Future.wait(open.map(_keepAlive))).toSet();
    expect(ids, hasLength(4));
    for (Socket s in open) {
      s.destroy();
    }
    for (Worker w in workers) {
      await w.close();
    }
  }, skip: Platform.isLinux ? 'SO_REUSEPORT has no shared queue' : false);

  // Linux: epoll goes on with a closed socket while a process that just forked
  // has a copy of it
  test('a reset of a closed client does not close the next one', () async {
    // The next connection must get the file number of the closed one. Other
    // test files run in this process and can take it: then try again.
    int tries = 0;
    while (!await _resetOfClosedClient()) {
      expect(++tries, lessThan(10), reason: 'the number was always taken');
    }
  }, testOn: 'linux');

  test('a plain shared socket does not take the clients of a server', () async {
    for (bool serverFirst in <bool>[true, false]) {
      int port = await freePort();
      Future<DoxHttpServer> bindServer() =>
          DoxHttpServer.bind(port, address: InternetAddress.loopbackIPv4);
      Future<dox.ServerSocket> bindPlain() => dox.ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        port,
        shared: true,
      );
      if (serverFirst) {
        DoxHttpServer server = await bindServer();
        await expectLater(bindPlain(), throwsA(isA<SocketException>()));
        await server.close(force: true);
      } else {
        dox.ServerSocket plain = await bindPlain();
        await expectLater(bindServer(), throwsA(isA<SocketException>()));
        await plain.close();
      }
    }
  });

  test('a blocking listener of other code is not shared', () async {
    int port = await freePort();
    Uint8List address = Uint8List(16);
    ByteData d = ByteData.sublistView(address);
    c.setFamily(d, c.afInet, 16);
    d.setUint16(2, port);
    address.setRange(4, 8, <int>[127, 0, 0, 1]);
    bool shares(int fd) {
      Uint8List one = Uint8List(4)..[0] = 1;
      expect(c.setsockopt(fd, c.solSocket, c.soReusePort, one), 0);
      expect(c.bind(fd, address, 16), 0);
      int copy = c.socket(c.afInet);
      // bound, but it does not listen yet
      expect(dupListener(address, copy, c.soReusePort), isFalse);
      expect(c.listen(fd, 16), 0);
      bool found = dupListener(address, copy, c.soReusePort);
      c.closeSocket(copy);
      c.closeSocket(fd);
      return found;
    }

    expect(shares(c.socket(c.afInet)), isTrue);
    // an accept on it would stop the isolate
    expect(shares(_blockingSocket(c.afInet, 1, 0)), isFalse);
  }, skip: Platform.isMacOS ? false : 'only macOS looks for a listener');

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

  // A process that just forked has a copy of the listening socket until its
  // exec. The copy here is the same, but it stays as long as the test needs.
  test('a closed port takes no clients, also with a copy left', () async {
    DoxHttpServer server = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
    );
    server.listen(_answerMain);
    Uint8List address = Uint8List(16);
    ByteData d = ByteData.sublistView(address);
    c.setFamily(d, c.afInet, 16);
    d.setUint16(2, server.port);
    address.setRange(4, 8, <int>[127, 0, 0, 1]);
    int copy = c.socket(c.afInet);
    addTearDown(() => c.closeSocket(copy));
    expect(dupListener(address, copy, c.soReusePort), isTrue);
    await server.close(force: true);
    await expectLater(
      Socket.connect(InternetAddress.loopbackIPv4, server.port),
      throwsA(isA<SocketException>()),
    );
  }, testOn: 'linux');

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

  // Linux hashes each client to one socket, also to a full one. Only a
  // shared listener (macOS, Windows) moves a client to the isolate that
  // has room.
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
    skip: Platform.isLinux ? 'SO_REUSEPORT has no shared queue' : false,
  );

  test(
    'maxConnections: a full isolate that is idle passes a new client on',
    () async {
      int port = await freePort();
      Worker a = await Worker.start(port, 'a', maxConnections: 1);
      Worker b = await Worker.start(port, 'b', maxConnections: 1);
      Socket first = await Socket.connect(InternetAddress.loopbackIPv4, port);
      String one = await _keepAlive(first);
      // all idle: the wake of the next client may go to the full one
      await Future<void>.delayed(const Duration(milliseconds: 500));
      for (int i = 0; i < 4; i++) {
        Socket next = await Socket.connect(InternetAddress.loopbackIPv4, port);
        expect(await _keepAlive(next), isNot(one));
        next.destroy();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      first.destroy();
      await a.close();
      await b.close();
    },
    skip: Platform.isLinux ? 'SO_REUSEPORT has no shared queue' : false,
  );

  test(
    'a graceful close drains while another server takes the clients',
    () async {
      int port = await freePort();
      DoxHttpServer a = await DoxHttpServer.bind(
        port,
        address: InternetAddress.loopbackIPv4,
      );
      a.listen(_answerBody);
      // only a takes clients now: this one sends half of its body
      Socket slow = await Socket.connect(InternetAddress.loopbackIPv4, port);
      Future<String> answer = slow
          .cast<List<int>>()
          .transform(latin1.decoder)
          .join()
          .timeout(const Duration(seconds: 20));
      slow.write(
        'POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 10\r\n\r\n12345',
      );
      await slow.flush();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      Worker b = await Worker.start(port, 'b');
      Stopwatch clock = Stopwatch()..start();
      Future<void> closed = a.close();
      // new clients go to b; on Windows a's waker may take their wakes
      for (int i = 0; i < 4; i++) {
        expect(await get(port), 'b');
      }
      slow.write('67890');
      await slow.flush();
      String text = await answer;
      expect(text, startsWith('HTTP/1.1 200'));
      expect(text, endsWith('main:10'));
      await closed.timeout(const Duration(seconds: 5));
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
      slow.destroy();
      await b.close();
    },
  );
}

Future<void> _answerBody(HttpRequest req) async {
  int n = 0;
  await for (List<int> part in req) {
    n += part.length;
  }
  req.response.write('main:$n');
  await req.response.close();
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

/// False when the second connection got another file number.
Future<bool> _resetOfClosedClient() async {
  DoxHttpServer server = await DoxHttpServer.bind(
    0,
    address: InternetAddress.loopbackIPv4,
    idleTimeout: const Duration(seconds: 1),
  );
  server.listen((HttpRequest req) {
    req.response.write('ok');
    req.response.close();
  });
  Future<(Socket, int)> open() async {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (int fd = 0; fd < 200; fd++) {
      Uint8List? peer = c.peerName(fd);
      // a Unix socket has a shorter name
      if (peer == null || peer.length < 16) continue;
      if (peer[2] << 8 | peer[3] == s.port) return (s, fd);
    }
    throw StateError('no server side');
  }

  // for the client side of the second connection
  int low = c.fcntl(0, 0, 0); // F_DUPFD
  var (Socket old, int fd) = await open();
  int copy = c.fcntl(fd, 0, 200);
  // the idle timeout closes it
  while (c.peerName(fd) != null) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  bool numberHeld = false;
  // no other free number below: each one gets a copy
  List<int> filled = <int>[];
  for (int n = c.fcntl(0, 0, 0); n >= 0; n = c.fcntl(0, 0, 0)) {
    if (n > fd) {
      c.close(n);
      break;
    }
    if (n != fd) filled.add(n);
    if (n == fd) numberHeld = true;
  }
  if (numberHeld) c.close(fd);
  c.close(low);
  var (Socket next, int nextFd) = await open();
  filled.forEach(c.close);
  if (nextFd != fd) {
    c.close(copy);
    old.destroy();
    next.destroy();
    await server.close(force: true);
    return false;
  }
  // SO_LINGER: the close sends a reset
  old.setRawOption(
    RawSocketOption(
      RawSocketOption.levelSocket,
      13,
      Uint8List.sublistView(Int32List.fromList(<int>[1, 0])),
    ),
  );
  old.destroy();
  await Future<void>.delayed(const Duration(milliseconds: 50));
  expect(await _keepAlive(next), 'ok');
  c.close(copy);
  next.destroy();
  await server.close(force: true);
  return true;
}
