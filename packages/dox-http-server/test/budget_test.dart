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
        if (req.uri.path == '/big') {
          req.response.add(Uint8List(32 * 1024 * 1024));
          return req.response.close().catchError((Object _) {});
        }
        req.response.write('got $n');
        await req.response.close();
      });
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
        'requests with no body', () async {
      Socket slow = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      slow.add(
        latin1.encode(
          'GET /big HTTP/1.1\r\nhost: a\r\nconnection: close\r\n\r\n',
        ),
      );
      StreamSubscription<Uint8List> sub = slow.listen((_) {})..pause();
      // the answer waits in the server, past the budget
      for (int i = 0; i < 50 && !server.full; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(server.full, isTrue);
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
      await sub.cancel();
      slow.destroy();
      expect(await settled(server, 0), 0);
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
  });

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
