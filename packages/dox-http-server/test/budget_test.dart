// The shared byte budget (maxBufferedBytes) and the least send rate
// (minSendRate): many clients at once must not fill the memory, and a
// client that reads its answer a byte at a time must not hold it.
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:dox_http_server/src/budget.dart';
import 'package:test/test.dart';

/// Sends [data] on a raw socket, returns all it reads until the server
/// closes.
Future<String> raw(int port, List<int> data) async {
  Socket s = await Socket.connect(InternetAddress.loopbackIPv4, port);
  s.add(data);
  BytesBuilder out = BytesBuilder();
  Completer<void> done = Completer<void>();
  s.listen(
    out.add,
    onError: (Object _) {},
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
  );
  await done.future.timeout(const Duration(seconds: 5));
  s.destroy();
  return latin1.decode(out.takeBytes());
}

List<int> post(int size, {bool close = true}) => <int>[
  ...latin1.encode(
    'POST /x HTTP/1.1\r\nhost: a\r\ncontent-length: $size\r\n'
    '${close ? 'connection: close\r\n' : ''}\r\n',
  ),
  ...Uint8List(size),
];

List<int> get get =>
    latin1.encode('GET /x HTTP/1.1\r\nhost: a\r\nconnection: close\r\n\r\n');

/// A test that needs a client that does not read: on Windows a paused
/// socket still reads (into the Dart heap), so the server's socket never
/// gets full
final Object _noFullSocket = Platform.isWindows
    ? 'a paused socket still reads on Windows: the server socket never fills'
    : false;

/// [DoxHttpServer.buffered] once it is [want], else after 5 seconds
Future<int> settled(DoxHttpServer server, int want) async {
  for (int i = 0; i < 50 && server.buffered != want; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return server.buffered;
}

void main() {
  group('MemoryBudget', () {
    test('the cgroup limit, else the total memory', () {
      String meminfo = 'MemTotal:        8388608 kB\nMemFree: 1 kB\n';
      expect(
        MemoryBudget.memoryLimit(cgroup2: '4294967296\n', meminfo: meminfo),
        4294967296,
      );
      // no limit: v2 says max, v1 a huge number
      expect(
        MemoryBudget.memoryLimit(cgroup2: 'max\n', meminfo: meminfo),
        8589934592,
      );
      expect(
        MemoryBudget.memoryLimit(
          cgroup1: '9223372036854771712\n',
          meminfo: meminfo,
        ),
        8589934592,
      );
      expect(MemoryBudget.memoryLimit(), isNull);
    });

    test('the CPUs of the affinity', () {
      expect(MemoryBudget.cpusAllowed('Name: x\nCpus_allowed_list:\t0-1\n'), 2);
      expect(MemoryBudget.cpusAllowed('Cpus_allowed_list:\t0-3,8\n'), 5);
      expect(MemoryBudget.cpusAllowed('Name: x\n'), isNull);
      expect(MemoryBudget.perServer, greaterThanOrEqualTo(16 * 1024 * 1024));
      // fewer isolates: a larger share each
      expect(
        MemoryBudget.share(1),
        greaterThanOrEqualTo(MemoryBudget.share(64)),
      );
      expect(MemoryBudget.share(64), greaterThanOrEqualTo(16 * 1024 * 1024));
    });

    test('the default always holds 2 bodies of maxBodySize', () async {
      // larger than any share, so the floor wins
      const int big = 1 << 40;
      const int mib = 1024 * 1024;
      // 1 GiB, 8 isolates: a share of 16 MiB
      expect(MemoryBudget.floor(16 * mib, 10 * mib, 1024 * mib, 8), 20 * mib);
      expect(MemoryBudget.floor(16 * mib, 1 * mib, 1024 * mib, 8), 16 * mib);
      // never more than half the memory for all isolates together
      expect(MemoryBudget.floor(16 * mib, 100 * mib, 1024 * mib, 8), 64 * mib);
      // unknown memory: no cap
      expect(MemoryBudget.floor(16 * mib, big, 0, 8), 2 * big);
      expect(MemoryBudget.forBody(64, 1), MemoryBudget.share(64));
      DoxHttpServer s = await DoxHttpServer.bind(0, maxBodySize: big);
      expect(s.maxBufferedBytes, MemoryBudget.forBody(null, big));
      expect(s.maxBufferedBytes, greaterThanOrEqualTo(MemoryBudget.perServer));
      await s.close();
    });

    test('the cgroup of the process and those above it', () {
      expect(
        MemoryBudget.cgroupDirs('0::/system.slice/a.service\n', 'memory.max'),
        <String>[
          '/sys/fs/cgroup/system.slice/a.service/memory.max',
          '/sys/fs/cgroup/system.slice/memory.max',
          '/sys/fs/cgroup/memory.max',
        ],
      );
      expect(MemoryBudget.cgroupDirs('0::/\n', 'memory.max'), <String>[
        '/sys/fs/cgroup/memory.max',
      ]);
      expect(MemoryBudget.cgroupDirs(null, 'memory.max'), <String>[
        '/sys/fs/cgroup/memory.max',
      ]);
      expect(
        MemoryBudget.cgroupDirs(
          '5:cpu,cpuacct:/docker/x\n4:memory:/docker/x\n',
          'memory.limit_in_bytes',
          controller: 'memory',
        ),
        <String>[
          '/sys/fs/cgroup/memory/docker/x/memory.limit_in_bytes',
          '/sys/fs/cgroup/memory/docker/memory.limit_in_bytes',
          '/sys/fs/cgroup/memory/memory.limit_in_bytes',
        ],
      );
    });

    test('the CPUs of a quota', () {
      expect(MemoryBudget.cpuQuota('200000 100000\n'), 2);
      expect(MemoryBudget.cpuQuota('150000 100000'), 2);
      expect(MemoryBudget.cpuQuota('max 100000\n'), isNull);
      expect(MemoryBudget.cpuQuota('-1 100000'), isNull);
      expect(MemoryBudget.cpuQuota(null), isNull);
    });
  });

  group('maxBufferedBytes', () {
    late DoxHttpServer server;

    /// answers of the handler wait for this, when set
    Completer<void>? hold;

    setUp(() async {
      hold = null;
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBufferedBytes: 256 * 1024,
      );
      server.listen((HttpRequest req) async {
        int n = 0;
        await for (List<int> part in req) {
          n += part.length;
        }
        if (req.method == 'POST') await hold?.future;
        if (req.uri.path == '/ws') {
          WebSocket ws = await DoxWebSocket.upgrade(req as DoxHttpRequest);
          // two big messages in one tick: the second comes before the
          // flush of the first
          ws.add(Uint8List(20 * 1024));
          ws.add(Uint8List(20 * 1024));
          return;
        }
        if (req.uri.path == '/big') {
          req.response.add(Uint8List(32 * 1024 * 1024));
          return req.response.close().catchError((Object _) {});
        }
        req.response.write('got $n');
        await req.response.close();
      });
    });

    /// a client that asks for a big answer and reads none of it: the
    /// answer is far past the budget. Destroy the result to let it go.
    Future<Socket> askBigAndRead0() async {
      Socket slow = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      slow.add(latin1.encode('GET /big HTTP/1.1\r\nhost: a\r\n\r\n'));
      slow.listen((_) {}, onError: (Object _) {}).pause();
      for (int i = 0; i < 50 && server.answers <= 256 * 1024; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(server.answers, greaterThan(256 * 1024));
      return slow;
    }

    /// the server dropped the stuck client: it is stuck after
    /// Connection.stuckMs, and a full server drops it at that sweep
    Future<void> stuckDropped() async {
      for (int i = 0; i < 200 && server.answers > 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(server.answers, 0, reason: 'the stuck client still holds');
      expect(server.full, isFalse);
    }

    test('answers that fill the budget do not stop a body that started, '
        'nor a client that reads', () async {
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder out = BytesBuilder();
      Completer<void> done = Completer<void>();
      s.listen(out.add, onDone: done.complete);
      List<int> body = post(200 * 1024);
      s.add(body.sublist(0, 100 * 1024));
      await s.flush();
      Socket slow = await askBigAndRead0();
      s.add(body.sublist(100 * 1024));
      await done.future.timeout(const Duration(seconds: 5));
      expect(latin1.decode(out.takeBytes()), endsWith('got ${200 * 1024}'));
      // the client that reads nothing is dropped when it is stuck
      await stuckDropped();
      // a WebSocket that reads gets two big messages sent in one tick
      WebSocket ws = await WebSocket.connect(
        'ws://127.0.0.1:${server.port}/ws',
      );
      List<Object?> got = await ws
          .take(2)
          .toList()
          .timeout(const Duration(seconds: 5));
      expect(got.length, 2);
      await ws.close();
      slow.destroy();
      expect(await settled(server, 0), 0);
    }, skip: _noFullSocket);

    test('many clients that sent one byte do not fill the budget', () async {
      List<Socket> idle = <Socket>[
        for (int i = 0; i < 200; i++)
          await Socket.connect(InternetAddress.loopbackIPv4, server.port)
            ..add(<int>[0x47]),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(server.full, isFalse);
      expect(await raw(server.port, post(1000)), endsWith('got 1000'));
      for (Socket s in idle) {
        s.destroy();
      }
    });

    test('stalled: no byte for a second, or slow while the server reads', () {
      server.now = 100000;
      // a byte half a second ago, read for under a second: moves
      expect(server.bodyStalled(99500, 500, 0), isFalse);
      // no byte for 2 s
      expect(server.bodyStalled(98000, 500, 0), isTrue);
      // 5 s of reading, 100 bytes: far under 4 x 240 a second
      expect(server.bodyStalled(99900, 5000, 100), isTrue);
      expect(server.bodyStalled(99900, 5000, 10000), isFalse);
    });

    test('a body the handler pauses counts, and is not dropped', () async {
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBufferedBytes: 1536 * 1024,
      );
      Completer<void> resume = Completer<void>();
      server.listen((HttpRequest req) async {
        int n = 0;
        late StreamSubscription<Uint8List> sub;
        Completer<void> end = Completer<void>();
        sub = req.listen(
          (Uint8List part) {
            n += part.length;
            if (!resume.isCompleted && !sub.isPaused) {
              sub.pause();
              unawaited(resume.future.then((_) => sub.resume()));
            }
          },
          onDone: end.complete,
          onError: (Object e) => end.complete(),
        );
        await end.future;
        req.response.write('got $n');
        await req.response.close();
      });
      // a 4 MiB upload whose handler stops taking: the server reads up to
      // the window of the request, and those bytes count
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder out = BytesBuilder();
      Completer<void> done = Completer<void>();
      s.listen(out.add, onError: (Object _) {}, onDone: done.complete);
      List<int> big = post(4 * 1024 * 1024);
      s.add(big.sublist(0, big.length - 2 * 1024 * 1024));
      for (int i = 0; i < 50 && server.buffered < 1024 * 1024; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(server.buffered, greaterThanOrEqualTo(1024 * 1024));
      // no byte for over a second, but the server does not read: it is
      // not stalled, so a new body that does not fit gets 503
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(
        await raw(server.port, post(600 * 1024)),
        startsWith('HTTP/1.1 503'),
      );
      resume.complete();
      s.add(big.sublist(big.length - 2 * 1024 * 1024));
      await done.future.timeout(const Duration(seconds: 10));
      expect(
        latin1.decode(out.takeBytes()),
        endsWith('got ${4 * 1024 * 1024}'),
      );
      s.destroy();
      expect(await settled(server, 0), 0);
    });

    test('a chunked body that turns to a stream still counts while the '
        'handler does not listen', () async {
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBufferedBytes: 4 * 1024 * 1024,
      );
      Completer<void> listen = Completer<void>();
      server.listen((HttpRequest req) async {
        await listen.future;
        int n = 0;
        await for (List<int> part in req) {
          n += part.length;
        }
        req.response.write('got $n');
        await req.response.close();
      });
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder out = BytesBuilder();
      Completer<void> done = Completer<void>();
      s.listen(out.add, onError: (Object _) {}, onDone: done.complete);
      s.add(
        latin1.encode(
          'POST /x HTTP/1.1\r\nhost: a\r\ntransfer-encoding: chunked\r\n'
          'connection: close\r\n\r\n',
        ),
      );
      // 1 MiB and a bit: past the size held whole
      const int chunk = 64 * 1024;
      for (int i = 0; i < 17; i++) {
        s.add(<int>[
          ...latin1.encode('10000\r\n'),
          ...Uint8List(chunk),
          13,
          10,
        ]);
      }
      await s.flush();
      for (int i = 0; i < 50 && server.buffered < 1024 * 1024; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(server.buffered, greaterThanOrEqualTo(1024 * 1024));
      listen.complete();
      s.add(latin1.encode('0\r\n\r\n'));
      await done.future.timeout(const Duration(seconds: 5));
      expect(latin1.decode(out.takeBytes()), endsWith('got ${17 * chunk}'));
      s.destroy();
      expect(await settled(server, 0), 0);
    });

    test('a body bigger than the whole budget gets 503', () async {
      String answer = await raw(server.port, post(1024 * 1024));
      expect(answer, startsWith('HTTP/1.1 503'));
      expect(await settled(server, 0), 0);
    });

    test('a body list made whole counts whole, and the body goes on', () async {
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBufferedBytes: 2 * 1024 * 1024,
      );
      server.listen((HttpRequest req) async {
        await req.drain<void>();
        req.response.write('ok');
        await req.response.close();
      });
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder out = BytesBuilder();
      Completer<void> done = Completer<void>();
      s.listen(out.add, onError: (Object _) {}, onDone: done.complete);
      // a quarter of a 1 MiB body: the server makes the 1 MiB list
      List<int> body = post(1024 * 1024);
      s.add(body.sublist(0, 300 * 1024));
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(server.buffered, greaterThanOrEqualTo(1024 * 1024));
      // counted whole already: the rest takes no more, the body ends
      s.add(body.sublist(300 * 1024));
      await done.future.timeout(const Duration(seconds: 5));
      expect(latin1.decode(out.takeBytes()), endsWith('ok'));
      s.destroy();
      expect(await settled(server, 0), 0);
    });

    test('the servers of one isolate share one count', () async {
      DoxHttpServer other = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBufferedBytes: 256 * 1024,
      );
      other.listen((HttpRequest req) async {
        await req.drain<void>();
        req.response.write('got');
        await req.response.close();
      });
      hold = Completer<void>();
      Future<String> first = raw(server.port, post(200 * 1024));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(other.buffered, server.buffered);
      // the body of the first server fills the budget of the other
      expect(
        await raw(other.port, post(100 * 1024)),
        startsWith('HTTP/1.1 503'),
      );
      hold!.complete();
      await first;
      await other.close(force: true);
    });

    tearDown(() async {
      await server.close(force: true);
      // every byte the budget counted is given back
      expect(server.buffered, 0, reason: 'bytes still counted');
      expect(server.answers, 0, reason: 'answer bytes still counted');
    });

    test('a streamed upload far past the budget is read whole', () async {
      // 16 times the budget: the handler takes the parts as they come, so
      // the server holds almost none of them
      int peak = 0;
      Timer watch = Timer.periodic(
        const Duration(milliseconds: 5),
        (Timer _) => peak = server.buffered > peak ? server.buffered : peak,
      );
      String answer = await raw(server.port, post(4 * 1024 * 1024));
      watch.cancel();
      expect(answer, endsWith('got ${4 * 1024 * 1024}'));
      expect(peak, lessThan(256 * 1024));
    });

    test('one big answer to a client that does not read does not stop '
        'requests with no body, and the stuck client goes', () async {
      Socket slow = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      slow.add(
        latin1.encode(
          'GET /big HTTP/1.1\r\nhost: a\r\nconnection: close\r\n\r\n',
        ),
      );
      StreamSubscription<Uint8List> sub = slow.listen(
        (_) {},
        onError: (Object _) {},
      )..pause();
      // the answer waits in the server, past the budget
      for (int i = 0; i < 50 && server.answers <= 256 * 1024; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(server.answers, greaterThan(256 * 1024));
      // a head that comes in two parts, as a browser may send it
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder out = BytesBuilder();
      Completer<void> done = Completer<void>();
      s.listen(out.add, onDone: done.complete);
      s.add(latin1.encode('GET /x HTTP/1.1\r\nhost: a\r\n'));
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      s.add(latin1.encode('connection: close\r\n\r\n'));
      await done.future.timeout(const Duration(seconds: 5));
      expect(latin1.decode(out.takeBytes()), startsWith('HTTP/1.1 200'));
      s.destroy();
      await stuckDropped();
      await sub.cancel();
      slow.destroy();
      expect(await settled(server, 0), 0);
    }, skip: _noFullSocket);

    test('a big answer to a client that reads does not stop a body', () async {
      // a client that reads all the time, at about 3 MB a second: the 32 MiB
      // answer is far past the budget for about 10 seconds
      Socket reader = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      reader.add(
        latin1.encode(
          'GET /big HTTP/1.1\r\nhost: a\r\nconnection: close\r\n\r\n',
        ),
      );
      int got = 0;
      late StreamSubscription<Uint8List> sub;
      sub = reader.listen((Uint8List part) {
        got += part.length;
        // about 3 MB a second
        sub.pause(
          Future<void>.delayed(Duration(microseconds: part.length ~/ 3)),
        );
      }, onError: (Object _) {});
      // past Connection.stuckMs: a stuck client would count by now
      await Future<void>.delayed(const Duration(milliseconds: 6200));
      printOnFailure(
        'got $got, answers ${server.answers} stuck ${server.stuckAnswers} buffered ${server.buffered}',
      );
      expect(server.answers, greaterThan(256 * 1024));
      expect(server.stuckAnswers, 0);
      expect(server.full, isFalse);
      expect(await raw(server.port, post(100 * 1024)), endsWith('got 102400'));
      await sub.cancel();
      reader.destroy();
      expect(await settled(server, 0), 0);
    }, skip: _noFullSocket);

    test('a full server drops the oldest body that still comes in for a '
        'new one', () async {
      // a quarter of a 200 KiB body: the server holds the whole list now,
      // and the client sends no more
      Socket old = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder oldOut = BytesBuilder();
      Completer<void> oldDone = Completer<void>();
      old.listen(oldOut.add, onError: (Object _) {}, onDone: oldDone.complete);
      List<int> body = post(200 * 1024);
      int head = body.length - 200 * 1024;
      old.add(body.sublist(0, head + 200 * 1024 ~/ 4));
      for (int i = 0; i < 50 && server.buffered < 200 * 1024; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      // while the old body still moves, a new one that does not fit gets
      // 503: the old one gets to finish
      expect(
        await raw(server.port, post(100 * 1024)),
        startsWith('HTTP/1.1 503'),
      );
      // no byte for a second: it is stalled
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      // a new body takes the server past the budget: the old one goes,
      // this one is served
      expect(await raw(server.port, post(100 * 1024)), endsWith('got 102400'));
      await oldDone.future.timeout(const Duration(seconds: 5));
      expect(latin1.decode(oldOut.takeBytes()), startsWith('HTTP/1.1 503'));
      old.destroy();
      expect(await settled(server, 0), 0);
    });

    test(
      'a full server drops an old body the app keeps as it streams',
      () async {
        await server.close(force: true);
        server = await DoxHttpServer.bind(
          0,
          address: InternetAddress.loopbackIPv4,
          maxBufferedBytes: 256 * 1024,
        );
        // like dox_core: a body that streams is read whole into memory
        server.listen((HttpRequest req) async {
          DoxHttpRequest r = req as DoxHttpRequest;
          int n = 0;
          try {
            await for (List<int> part in req) {
              r.connection.keepBody(part.length);
              n += part.length;
            }
          } on Object catch (_) {
            return; // dropped: the server answers
          }
          req.response.write('got $n');
          await req.response.close();
        });
        // an old upload of 2 MiB streams, sends 200 KiB, then waits
        Socket old = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        BytesBuilder oldOut = BytesBuilder();
        Completer<void> oldDone = Completer<void>();
        old.listen(
          oldOut.add,
          onError: (Object _) {},
          onDone: oldDone.complete,
        );
        List<int> big = post(2 * 1024 * 1024);
        old.add(big.sublist(0, big.length - 2 * 1024 * 1024 + 200 * 1024));
        for (int i = 0; i < 50 && server.buffered < 200 * 1024; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        // no byte for a second: the old body is stalled
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        // a new body of 100 KiB takes the server past the budget: the old
        // one goes, the new one is served
        expect(
          await raw(server.port, post(100 * 1024)),
          endsWith('got 102400'),
        );
        await oldDone.future.timeout(const Duration(seconds: 5));
        expect(latin1.decode(oldOut.takeBytes()), startsWith('HTTP/1.1 503'));
        old.destroy();
        expect(await settled(server, 0), 0);
      },
    );

    test('minSendRate 0 still finds a stuck client', () async {
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBufferedBytes: 256 * 1024,
        minSendRate: 0,
      );
      server.listen((HttpRequest req) async {
        await req.drain<void>();
        req.response.add(Uint8List(32 * 1024 * 1024));
        await req.response.close().catchError((Object _) {});
      });
      Socket slow = await askBigAndRead0();
      await stuckDropped();
      slow.destroy();
    }, skip: _noFullSocket);

    test('nobody is dropped when that would not make room', () async {
      // two bodies that still come in, each counted whole (120 KiB)
      List<int> body = post(120 * 1024);
      int head = body.length - 120 * 1024;
      List<Socket> olds = <Socket>[];
      List<BytesBuilder> outs = <BytesBuilder>[];
      List<Future<void>> dones = <Future<void>>[];
      for (int i = 0; i < 2; i++) {
        Socket old = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
        BytesBuilder out = BytesBuilder();
        Completer<void> done = Completer<void>();
        old.listen(out.add, onError: (Object _) {}, onDone: done.complete);
        old.add(body.sublist(0, head + 30 * 1024));
        await old.flush();
        olds.add(old);
        outs.add(out);
        dones.add(done.future);
      }
      for (int i = 0; i < 50 && server.buffered < 240 * 1024; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      // a new body takes the server past the budget, and the old ones
      // still move: dropping one is not allowed, the new one gets 503
      expect(
        await raw(server.port, post(30 * 1024)),
        startsWith('HTTP/1.1 503'),
      );
      // the old bodies were not dropped: they end and are served
      for (int i = 0; i < 2; i++) {
        olds[i].add(body.sublist(head + 30 * 1024));
        await dones[i].timeout(const Duration(seconds: 5));
        expect(latin1.decode(outs[i].takeBytes()), endsWith('got 122880'));
        olds[i].destroy();
      }
      expect(await settled(server, 0), 0);
    }, skip: _noFullSocket);

    test('body bytes the app keeps count, past the budget: 503', () async {
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBufferedBytes: 256 * 1024,
      );
      // like dox_core: a body that streams is read whole into memory
      server.listen((HttpRequest req) async {
        DoxHttpRequest r = req as DoxHttpRequest;
        bool room = true;
        await for (List<int> part in req) {
          room = room && r.connection.keepBody(part.length);
        }
        req.response.statusCode = room ? 200 : 503;
        await req.response.close();
      });
      String answer = await raw(server.port, post(2 * 1024 * 1024));
      expect(answer, startsWith('HTTP/1.1 503'));
      expect(await settled(server, 0), 0);
      // a body that fits is kept
      expect(await raw(server.port, post(2000)), startsWith('HTTP/1.1 200'));
    });

    test('a WebSocket upgrade does not keep its body counted', () async {
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      BytesBuilder out = BytesBuilder();
      s.listen(out.add, onError: (Object _) {});
      s.add(<int>[
        ...latin1.encode(
          'GET /ws HTTP/1.1\r\nhost: a\r\nupgrade: websocket\r\n'
          'connection: upgrade\r\nsec-websocket-version: 13\r\n'
          'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n'
          'content-length: 1000\r\n\r\n',
        ),
        ...Uint8List(1000),
      ]);
      for (int i = 0; i < 50 && out.length < 40 * 1024; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(latin1.decode(out.toBytes().sublist(0, 12)), 'HTTP/1.1 101');
      // the socket lives on, the body bytes are gone
      expect(await settled(server, 0), 0);
      s.destroy();
    });

    test('a detached socket does not keep the body counted', () async {
      await server.close(force: true);
      server = await DoxHttpServer.bind(
        0,
        address: InternetAddress.loopbackIPv4,
        maxBufferedBytes: 256 * 1024,
      );
      Completer<Socket> detached = Completer<Socket>();
      server.listen((HttpRequest req) async {
        await req.drain<void>();
        detached.complete(await req.response.detachSocket(writeHeaders: false));
      });
      Socket s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      s.add(post(100 * 1024, close: false));
      Socket raw = await detached.future;
      // the socket lives on, the body bytes are gone
      expect(await settled(server, 0), 0);
      raw.destroy();
      s.destroy();
    });

    test('a body past the budget gets 503, a GET is still served', () async {
      hold = Completer<void>();
      // one request holds 200 KiB of body while its handler waits
      Future<String> first = raw(server.port, post(200 * 1024));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(server.buffered, greaterThanOrEqualTo(200 * 1024));
      // the next body takes the server past the budget
      String second = await raw(server.port, post(100 * 1024));
      expect(second, startsWith('HTTP/1.1 503'));
      // a request with no body needs no budget
      String plain = await raw(server.port, get);
      expect(plain, startsWith('HTTP/1.1 200'));
      expect(plain, endsWith('got 0'));
      hold!.complete();
      expect(await first, endsWith('got ${200 * 1024}'));
      // all the bytes are given back
      expect(await settled(server, 0), 0);
      // and bodies are taken again
      expect(await raw(server.port, post(100 * 1024)), endsWith('got 102400'));
    });

    test('no bytes stay counted after many requests', () async {
      List<Future<String>> all = <Future<String>>[
        for (int i = 0; i < 20; i++) raw(server.port, post(i * 1000)),
        for (int i = 0; i < 20; i++) raw(server.port, get),
      ];
      for (String answer in await Future.wait(all)) {
        expect(answer, startsWith('HTTP/1.1 200'));
      }
      // keep-alive requests that pipeline, then a close
      List<int> piped = <int>[
        for (int i = 0; i < 10; i++) ...post(5000, close: false),
        ...get,
      ];
      expect(await raw(server.port, piped), endsWith('got 0'));
      expect(await settled(server, 0), 0);
    });
  });

  test('a client that reads slower than minSendRate is dropped', () async {
    DoxHttpServer server = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      minSendRate: 1024 * 1024,
      minBodyRateGrace: const Duration(seconds: 1),
    );
    Uint8List big = Uint8List(32 * 1024 * 1024);
    server.listen((HttpRequest req) async {
      req.response.add(big);
      await req.response.close().catchError((Object _) {});
    });
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    Stopwatch clock = Stopwatch()..start();
    s.add(get);
    // read nothing: pause at once, then wait for the close
    Completer<void> closed = Completer<void>();
    int got = 0;
    StreamSubscription<Uint8List> sub = s.listen(
      (Uint8List data) => got += data.length,
      onError: (Object _) {
        if (!closed.isCompleted) closed.complete();
      },
      onDone: () {
        if (!closed.isCompleted) closed.complete();
      },
    );
    sub.pause();
    // the idle timeout (30 s) is far away: only the rate check can close
    await Future<void>.delayed(const Duration(seconds: 5));
    sub.resume();
    await closed.future.timeout(const Duration(seconds: 10));
    expect(clock.elapsed, lessThan(const Duration(seconds: 15)));
    // dropped: the answer did not come whole
    expect(got, lessThan(big.length));
    s.destroy();
    expect(await settled(server, 0), 0);
    await server.close(force: true);
  }, skip: _noFullSocket);

  test('a slow answer long ago does not count against a later one', () async {
    DoxHttpServer server = await DoxHttpServer.bind(
      0,
      address: InternetAddress.loopbackIPv4,
      minSendRate: 8 * 1024 * 1024,
      minBodyRateGrace: const Duration(seconds: 2),
    );
    const int size = 16 * 1024 * 1024;
    Uint8List big = Uint8List(size);
    server.listen((HttpRequest req) async {
      req.response.add(req.uri.path == '/big' ? big : <int>[1]);
      await req.response.close().catchError((Object _) {});
    });
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    int got = 0;
    bool closed = false;
    StreamSubscription<Uint8List> sub = s.listen(
      (Uint8List data) => got += data.length,
      onError: (Object _) => closed = true,
      onDone: () => closed = true,
    );
    Future<void> gotAtLeast(int n) async {
      for (int i = 0; i < 200 && got < n && !closed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }

    List<int> ask(String path) =>
        latin1.encode('GET $path HTTP/1.1\r\nhost: a\r\n\r\n');
    // answer 1 waits on the client over a sweep, then drains
    sub.pause();
    s.add(ask('/big'));
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    sub.resume();
    await gotAtLeast(size);
    // a long time of small answers that never wait
    for (int i = 0; i < 5; i++) {
      s.add(ask('/small'));
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    int before = got;
    // answer 2 waits over a sweep again, a short time: no drop
    sub.pause();
    s.add(ask('/big'));
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    sub.resume();
    await gotAtLeast(before + size);
    expect(closed, isFalse);
    expect(got, greaterThanOrEqualTo(before + size));
    s.destroy();
    await server.close(force: true);
  });
}
