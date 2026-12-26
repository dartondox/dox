// A TLS connection that moves between isolates: `Tls.lend` and `Tls.borrow`.
// It needs libdox_tls (tool/build_tls.sh, tool/build_tls.ps1 on Windows).
@TestOn('linux || mac-os || windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_io/dox_io.dart' show SecureServerSocket, SecurityContext;
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/tls.dart';
import 'package:test/test.dart';

import 'tls/borrower.dart';

const Duration limit = Duration(seconds: 20);

Uint8List file(String name) => io.File('test/tls/$name').readAsBytesSync();

/// A server that sends back what it gets: its port.
Future<int> startEcho() async {
  SecureServerSocket server = await SecureServerSocket.bind(
    '127.0.0.1',
    0,
    SecurityContext()
      ..useCertificateChain('test/tls/server.pem')
      ..usePrivateKey('test/tls/server.key'),
  );
  server.listen((io.SecureSocket client) {
    client.listen(
      client.add,
      onError: (Object _) => client.destroy(),
      onDone: client.destroy,
    );
    // a killed client leaves an error
    client.done.ignore();
  }, onError: (Object _) {});
  addTearDown(server.close);
  return server.port;
}

/// The same with OpenSSL, for TLS 1.2: it turns each line around.
Future<int> startOpenssl(String version) async {
  io.ServerSocket free = await io.ServerSocket.bind('127.0.0.1', 0);
  int port = free.port;
  await free.close();
  io.Process process = await io.Process.start('openssl', <String>[
    ...<String>['s_server', '-accept', '127.0.0.1:$port', version, '-rev'],
    ...<String>['-cert', 'test/tls/server.pem', '-key', 'test/tls/server.key'],
    ...<String>['-cert_chain', 'test/tls/server.pem'],
  ]);
  addTearDown(process.kill);
  Completer<void> ready = Completer<void>();
  process.stdout.listen((List<int> data) {
    if (utf8.decode(data, allowMalformed: true).contains('ACCEPT') &&
        !ready.isCompleted) {
      ready.complete();
    }
  });
  unawaited(process.stderr.drain<void>());
  await ready.future.timeout(limit);
  return port;
}

/// The owner of one connection: the socket and the [Tls].
class Owner {
  Owner(this.fd, this.tls);

  final int fd;
  final Tls tls;

  static TlsContext trusting() => TlsContext()..trust(file('ca.pem'));

  static Future<Owner> dial(int port, [TlsContext? context]) async {
    io.InternetAddress address = io.InternetAddress.loopbackIPv4;
    int fd = c.streamSocket(c.SocketAddress.familyOf(address));
    int error = c.connectTo(fd, c.SocketAddress.encode(address, port));
    expect(error, 0, reason: c.errorText(error));
    while (c.dialState(fd, c.isWindows ? c.epollOut : 0) == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    return Owner(
      fd,
      Tls.client(context ?? trusting(), ascii.encode('localhost')),
    );
  }

  void close() {
    tls.close();
    c.closeSocket(fd);
  }

  Task task(
    SendPort reply, {
    bool shake = false,
    int rounds = 4,
    int size = 1000,
    bool reversed = false,
    bool stay = false,
  }) => (
    reply: reply,
    ticket: tls.lend(),
    fd: fd,
    shake: shake,
    rounds: rounds,
    size: size,
    reversed: reversed,
    stay: stay,
  );

  /// Lends it to a new isolate, and waits for its end.
  Future<void> move({
    bool group = false,
    bool shake = false,
    int size = 1000,
    bool reversed = false,
  }) async {
    ReceivePort reply = ReceivePort();
    ReceivePort ended = ReceivePort();
    Task t = task(reply.sendPort, shake: shake, size: size, reversed: reversed);
    await start(t, ended.sendPort, group: group);
    expect(await reply.first.timeout(limit), 'ok');
    await ended.first.timeout(limit);
  }

  static Future<Isolate> start(Task t, SendPort ended, {bool group = false}) =>
      group
      ? Isolate.spawnUri(
          Uri.file(io.File('test/tls/borrower.dart').absolute.path),
          <String>[],
          <Object>[
            ...<Object>[t.reply, t.ticket, t.fd, t.shake, t.rounds],
            ...<Object>[t.size, t.reversed, t.stay],
          ],
          onExit: ended,
        )
      : Isolate.spawn(Line.run, t, onExit: ended);
}

/// The client is of [lend], and all is in memory: a server and the records.
class Memory {
  Memory({TlsContext? context, bool sessions = false}) {
    client = Tls.client(
      context ?? Owner.trusting(),
      ascii.encode('localhost'),
      sessions: sessions,
    );
    server = Tls.server(
      TlsContext()
        ..useChain(file('server.pem'))
        ..useKey(file('server.key')),
    );
    addTearDown(client.close);
    addTearDown(server.close);
  }

  late final Tls client;
  late final Tls server;

  static final Uint8List none = Uint8List(0);

  static Uint8List take() {
    Uint8List out = Uint8List.fromList(Tls.outBytes);
    Tls.outClear();
    return out;
  }

  /// the handshake of [client], and the sessions of the server
  void shake(Tls client) {
    expect(client.handshake(none, 0, 0), Tls.wait);
    Uint8List records = take();
    expect(server.handshake(records, 0, records.length), Tls.wait);
    records = take();
    expect(client.handshake(records, 0, records.length), 1);
    records = take();
    expect(server.handshake(records, 0, records.length), 1);
    expect(server.write(Uint8List(1)), isTrue);
    records = take();
    expect(client.read(records, 0, records.length, Uint8List(9)), 1);
  }

  Uint8List say(Uint8List data) {
    expect(server.write(data), isTrue);
    return take();
  }
}

/// Reads at most [size] bytes: the data, and how many bytes of the records it
/// took.
Future<(Uint8List, int, bool)> readElsewhere(
  int ticket,
  Uint8List records,
  int size,
) => Isolate.run(() {
  Tls tls = Tls.borrow(ticket);
  Uint8List data = Uint8List(size);
  int n = tls.read(records, 0, records.length, data);
  int used = Tls.used;
  bool idle = tls.idle;
  tls.close();
  return (Uint8List.sublistView(data, 0, max(0, n)), used, idle);
});

void main() {
  for (bool group in <bool>[false, true]) {
    String where = group ? 'of other groups' : 'of this group';
    test('isolates $where, small and large data', () async {
      Owner owner = await Owner.dial(await startEcho());
      await owner.move(group: group, shake: true);
      for (int size in <int>[1, 16384, 16385, 300000, 1]) {
        await owner.move(group: group, size: size);
      }
      // and back in the isolate of the owner
      Tls own = Tls.borrow(owner.tls.lend());
      await Line(own, owner.fd).echo(5000, reversed: false);
      expect(own.idle, isTrue);
      own.close();
      owner.close();
    });
  }

  for (String version in <String>['-tls1_2', '-tls1_3']) {
    test('$version: the owner does the handshake', () async {
      Owner owner = await Owner.dial(await startOpenssl(version));
      Tls own = Tls.borrow(owner.tls.lend());
      await Line(own, owner.fd).shake();
      expect(own.protocolVersion, version == '-tls1_2' ? 0x0303 : 0x0304);
      own.close();
      for (bool group in <bool>[false, true, false]) {
        await owner.move(group: group, size: 9000, reversed: true);
      }
      owner.close();
    }, testOn: '!windows');
  }

  test('the owner frees it, and the borrower goes on', () async {
    Owner owner = await Owner.dial(await startEcho());
    Tls own = Tls.borrow(owner.tls.lend());
    await Line(own, owner.fd).shake();
    owner.tls
      ..close()
      ..close();
    expect(owner.tls.lend, throwsStateError);
    await Line(own, owner.fd).echo(50000, reversed: false);
    own
      ..close()
      ..close();
    expect(() => own.idle, throwsStateError);
    c.closeSocket(owner.fd);
  });

  test('the context of the owner is closed first', () async {
    TlsContext context = Owner.trusting();
    Owner owner = await Owner.dial(await startEcho(), context);
    context.close();
    await owner.move(shake: true);
    await owner.move(group: true);
    owner.close();
  });

  test('the owner ends, and the borrower goes on', () async {
    // The socket is of this isolate: those of an isolate close at its end.
    Owner socket = await Owner.dial(await startEcho());
    ReceivePort tickets = ReceivePort();
    ReceivePort ended = ReceivePort();
    Isolate isolate = await Isolate.spawn(
      _own,
      tickets.sendPort,
      onExit: ended.sendPort,
    );
    (int, int) sent = await tickets.first.timeout(limit) as (int, int);
    Tls own = Tls.borrow(sent.$1);
    isolate.kill(priority: Isolate.immediate);
    await ended.first.timeout(limit);
    // its finalizers can come after the message
    await Future<void>.delayed(const Duration(milliseconds: 100));
    Line line = Line(own, socket.fd);
    await line.shake();
    await line.echo(50000, reversed: false);
    own.close();
    expect(() => Tls.borrow(sent.$2), throwsA(isA<io.TlsException>()));
    socket.close();
  });

  test('a ticket is good for one time', () {
    Memory m = Memory();
    for (int bad in <int>[0, -1, 1, 1 << 62]) {
      expect(() => Tls.borrow(bad), throwsA(isA<io.TlsException>()));
    }
    int old = m.client.lend();
    int ticket = m.client.lend();
    expect(() => Tls.borrow(old), throwsA(isA<io.TlsException>()));
    Tls first = Tls.borrow(ticket);
    expect(() => Tls.borrow(ticket), throwsA(isA<io.TlsException>()));
    // many tickets at once, used in another order
    first.close();
    List<Tls> owners = <Tls>[
      for (int i = 0; i < 20; i++)
        Tls.client(Owner.trusting(), utf8.encode('a')),
    ];
    List<int> tickets = <int>[for (Tls tls in owners) tls.lend()];
    owners.first.close();
    expect(() => Tls.borrow(tickets.first), throwsA(isA<io.TlsException>()));
    for (int i in List<int>.generate(19, (int i) => i + 1)..shuffle()) {
      Tls.borrow(tickets[i]).close();
      owners[i].close();
    }
  });

  test('a lent connection can only close, a borrowed one can not lend', () {
    Memory m = Memory();
    Tls own = Tls.borrow(m.client.lend());
    expect(() => m.client.write(Uint8List(1)), throwsStateError);
    expect(() => m.client.idle, throwsStateError);
    expect(own.lend, throwsStateError);
    expect(own.idle, isFalse);
    m.shake(own);
    expect(own.idle, isTrue);
    own.close();
  });

  test('records that no one sent', () {
    Memory m = Memory();
    m.shake(m.client);
    expect(m.client.write(Uint8List(10)), isTrue);
    expect(m.client.idle, isFalse);
    expect(m.client.lend, throwsStateError);
    // the connection is as before
    Uint8List records = Memory.take();
    expect(m.server.read(records, 0, records.length, Uint8List(20)), 10);
    expect(m.client.idle, isTrue);
    m.client.lend();
  });

  test('a move in the middle of a large read', () async {
    Memory m = Memory();
    m.shake(m.client);
    Uint8List data = Uint8List.fromList(
      List<int>.generate(200000, (int i) => i * 7 % 251),
    );
    Uint8List records = m.say(data);
    BytesBuilder got = BytesBuilder();
    int at = 0;
    // each isolate takes other parts of the records, also with a cut in a
    // record, and leaves data in the connection
    for (int i = 0; got.length < data.length; i++) {
      int end = min(records.length, at + 1 + i * 7919 % 40000);
      int size = 1 + i * 6101 % 30000;
      (Uint8List, int, bool) part = await readElsewhere(
        m.client.lend(),
        Uint8List.sublistView(records, at, end),
        size,
      );
      got.add(part.$1);
      at += part.$2;
      expect(part.$3, got.length == data.length && at == records.length);
    }
    expect(got.takeBytes(), data);
    expect(at, records.length);
  });

  test('idle after the end and after an error', () {
    Memory m = Memory();
    expect(m.client.idle, isFalse);
    m.shake(m.client);
    m.server.shutdown();
    Uint8List records = Memory.take();
    expect(m.client.read(records, 0, records.length, Uint8List(9)), Tls.closed);
    expect(m.client.idle, isFalse);

    Memory bad = Memory();
    bad.shake(bad.client);
    records = bad.say(Uint8List(9));
    records[records.length - 1] ^= 1;
    expect(
      bad.client.read(records, 0, records.length, Uint8List(9)),
      Tls.failed,
    );
    expect(bad.client.idle, isFalse);
  });

  test('a lent connection gives its context no session', () {
    TlsContext context = Owner.trusting();
    Memory m = Memory(context: context, sessions: true);
    Tls own = Tls.borrow(m.client.lend());
    m.shake(own);
    own.close();
    Memory next = Memory(context: context, sessions: true);
    next.shake(next.client);
    expect(next.client.resumed, isFalse);
  });

  test('a borrower that is killed while it is idle', () async {
    Owner owner = await Owner.dial(await startEcho());
    bool shake = true;
    for (bool group in <bool>[false, true, false]) {
      ReceivePort reply = ReceivePort();
      ReceivePort ended = ReceivePort();
      Task task = owner.task(
        reply.sendPort,
        shake: shake,
        size: 40000,
        stay: true,
      );
      Isolate isolate = await Owner.start(task, ended.sendPort, group: group);
      expect(await reply.first.timeout(limit), 'ok');
      isolate.kill(priority: Isolate.immediate);
      await ended.first.timeout(limit);
      shake = false;
      await owner.move();
    }
    owner.close();
  });

  test('borrowers that are killed at any moment', () async {
    int port = await startEcho();
    TlsContext context = Owner.trusting();
    Random random = Random();
    List<Object?> wrong = <Object?>[];
    // reads and writes on what a killed isolate left: any result, no crash
    void use(Owner owner) {
      Tls tls = Tls.borrow(owner.tls.lend())
        ..write(Uint8List(20000))
        ..read(Uint8List(100), 0, 100, Uint8List(1000));
      Tls.outClear();
      expect(tls.idle, isFalse);
      tls.close();
    }

    Future<void> round(int i, {bool group = false}) async {
      Owner owner = await Owner.dial(port, context);
      // only an error gives an answer
      ReceivePort reply = ReceivePort()..listen(wrong.add);
      ReceivePort ended = ReceivePort();
      Task task = owner.task(
        reply.sendPort,
        shake: true,
        rounds: 1 << 40,
        size: i % 3 == 0 ? 200000 : 2000,
      );
      Isolate isolate = await Owner.start(task, ended.sendPort, group: group);
      await Future<void>.delayed(
        Duration(microseconds: random.nextInt(group ? 400000 : 12000)),
      );
      // the owner can also be the first
      bool early = i % 4 == 1;
      if (early) owner.tls.close();
      isolate.kill(priority: Isolate.immediate);
      await ended.first.timeout(limit);
      if (!early) use(owner);
      owner.close();
      reply.close();
    }

    for (int i = 0; i < 190; i++) {
      await round(i);
    }
    for (int i = 0; i < 10; i++) {
      await round(i, group: true);
    }
    expect(wrong, isEmpty);
    // the server and the context are as before
    Owner last = await Owner.dial(port, context);
    await last.move(shake: true, size: 100000);
    last.close();
  }, timeout: const Timeout(Duration(minutes: 3)));
}

/// a [Tls] that no one uses is freed, and its ticket has no use then
final List<Tls> _owned = <Tls>[];

Future<void> _own(SendPort tickets) async {
  TlsContext context = Owner.trusting();
  for (int i = 0; i < 2; i++) {
    _owned.add(Tls.client(context, ascii.encode('localhost')));
  }
  tickets.send((_owned[0].lend(), _owned[1].lend()));
  // an open port keeps the isolate alive
  await ReceivePort().first;
}
