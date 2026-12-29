import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_io/dox_io.dart';
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/poller.dart';
import 'package:dox_io/src/raw_socket.dart' show NativeRawSocket;
import 'package:dox_io/src/socket_loop.dart';
import 'package:test/test.dart';

typedef Listener = ({int port, Stream<io.RawSocket> clients});

/// How a program gets its raw sockets, so that one test can run with the
/// sockets of `dart:io` and of `dox_io`.
class Kit {
  const Kit(this.name, this.bind, this.connect);

  final String name;
  final Future<Listener> Function() bind;
  final Future<io.RawSocket> Function(int port) connect;

  static const Kit dartIo = Kit('dart:io', _bindIo, _connectIo);
  static const Kit doxIo = Kit('dox_io', _bindDox, _connectDox);

  static Future<Listener> _bindIo() async {
    io.RawServerSocket server = await io.RawServerSocket.bind('127.0.0.1', 0);
    return (port: server.port, clients: server);
  }

  static Future<Listener> _bindDox() async {
    RawServerSocket server = await RawServerSocket.bind('127.0.0.1', 0);
    return (port: server.port, clients: server);
  }

  static Future<io.RawSocket> _connectIo(int port) =>
      io.RawSocket.connect('127.0.0.1', port);
  static Future<io.RawSocket> _connectDox(int port) =>
      RawSocket.connect('127.0.0.1', port);
}

/// Two connected raw sockets.
class RawPair {
  RawPair(this.client, this.server);

  final io.RawSocket client;
  final io.RawSocket server;

  static Future<RawPair> open(Kit kit) async {
    Listener listener = await kit.bind();
    Future<io.RawSocket> server = listener.clients.first;
    io.RawSocket client = await kit.connect(listener.port);
    return RawPair(client, await server);
  }
}

/// Writes down what a raw socket does.
class Log {
  Log(this.socket, {this.readBytes = 1 << 20, this.closeAtEnd = true}) {
    subscription = socket.listen(_event, onError: _error, onDone: _finish);
  }

  final io.RawSocket socket;
  final int readBytes;
  final bool closeAtEnd;
  late final StreamSubscription<io.RawSocketEvent> subscription;
  final List<String> lines = <String>[];
  final Completer<void> _done = Completer<void>();

  Future<void> get done => _done.future.timeout(const Duration(seconds: 10));

  void _event(io.RawSocketEvent event) {
    String line = '$event'.split('.').last;
    if (event == io.RawSocketEvent.read) {
      line += ' ${socket.read(readBytes)?.length}';
    }
    lines.add(line);
    if (event == io.RawSocketEvent.readClosed && closeAtEnd) {
      socket.shutdown(io.SocketDirection.send);
    }
  }

  void _error(Object error) => lines.add('error ${error.runtimeType}');

  void _finish() {
    lines.add('done');
    _done.complete();
  }
}

Future<List<int>> bytesOf(Stream<List<int>> stream) async => <int>[
  await for (List<int> part in stream) ...part,
];

/// Two connected sockets of `dox_io`.
Future<({Socket client, Socket server})> pair() async {
  ServerSocket listener = await ServerSocket.bind('127.0.0.1', 0);
  Future<Socket> server = listener.first;
  Socket client = await Socket.connect('127.0.0.1', listener.port);
  return (client: client, server: await server);
}

/// For [runProgram]: a process of its own, because the other suites of this one
/// open files too.
const String openFiles = '''
import 'package:dox_io/libc.dart' as c;
int openFiles() {
  int count = 0;
  for (int fd = 0; fd < 1024; fd++) {
    if (c.fcntl(fd, 1, 0) >= 0) count++; // F_GETFD
  }
  return count;
}
''';

/// Runs a program that imports `dox_io`. It must end by itself, in 25 seconds.
/// [files]: the most files that it can open. [kills]: it kills isolates, so it
/// runs again (at most 3 times) after [isVmCrash]. Such a test needs
/// [killLimit].
Future<io.ProcessResult> runProgram(
  String body, {
  int? files,
  String? preload,
  bool kills = false,
}) async {
  io.Directory dir = io.Directory('.dart_tool/dox_io_test')
    ..createSync(recursive: true);
  io.File file = io.File('${dir.path}/program_${body.hashCode}_${io.pid}.dart');
  file.writeAsStringSync("""
import 'dart:async';
import 'dart:isolate';
import 'package:dox_io/dox_io.dart';
$body
""");
  addTearDown(file.deleteSync);
  for (int run = 1; ; run++) {
    io.ProcessResult result = await _runFile(file.path, files, preload);
    if (!kills || run == 3 || !isVmCrash('${result.stderr}')) return result;
    print('run $run: the VM crashed, see isVmCrash\n${result.stderr}');
  }
}

/// The time limit of a test with `kills`: three runs of [runProgram].
const Timeout killLimit = Timeout(Duration(seconds: 90));

Future<io.ProcessResult> _runFile(
  String path,
  int? files,
  String? preload,
) async {
  String dart = io.Platform.resolvedExecutable;
  io.Process process = await io.Process.start(
    files == null ? dart : '/bin/sh',
    files == null
        ? <String>[path]
        : <String>['-c', 'ulimit -n $files; exec "\$0" "\$1"', dart, path],
    environment: <String, String>{'LD_PRELOAD': ?preload},
  );
  Future<String> out = process.stdout.transform(utf8.decoder).join();
  Future<String> errors = process.stderr.transform(utf8.decoder).join();
  bool late = false;
  Timer limit = Timer(const Duration(seconds: 25), () {
    late = true;
    process.kill(io.ProcessSignal.sigkill);
  });
  int code = await process.exitCode;
  limit.cancel();
  io.ProcessResult result = io.ProcessResult(
    process.pid,
    code,
    await out,
    await errors,
  );
  if (late) fail('no end in 25 s: ${result.stdout}${result.stderr}');
  return result;
}

/// True for a crash of the Dart VM (3.14, JIT) that has nothing to do with this
/// package. A kill can stop `List.add` or `Set.add` of the SDK between its two
/// steps, while the isolate attaches a finalizer. The end of that isolate then
/// reads an entry that is no finalizer.
///
/// The crash is in the code of the VM itself: the first frame of the dump. When
/// a finalizer of this package crashes, these functions are below its frame.
bool isVmCrash(String dump) {
  RegExpMatch? first = RegExp(
    r'^ +pc \S+ fp \S+ (.*)$',
    multiLine: true,
  ).firstMatch(dump);
  return first != null &&
      RegExp(
        r'^dart::(NativeFinalizer::RunCallback|'
        r'Isolate::RunAndCleanupFinalizersOnShutdown)\+',
      ).hasMatch(first[1]!);
}

/// Builds a library from C [code] for the `preload` of [runProgram]. Null when
/// there is no C compiler; the test is then skipped.
Future<String?> buildPreload(String code) async {
  io.Directory dir = io.Directory.systemTemp.createTempSync('dox_io_preload');
  addTearDown(() => dir.deleteSync(recursive: true));
  io.File('${dir.path}/code.c').writeAsStringSync(code);
  try {
    io.ProcessResult built = await io.Process.run('cc', <String>[
      '-shared',
      '-fPIC',
      '-o',
      '${dir.path}/code.so',
      '${dir.path}/code.c',
    ]);
    expect(built.exitCode, 0, reason: '${built.stderr}');
  } on io.ProcessException {
    markTestSkipped('no C compiler');
    return null;
  }
  return '${dir.path}/code.so';
}

/// [body] prints `ok`.
Future<void> expectOk(String body, {bool kills = false}) async {
  io.ProcessResult result = await runProgram(body, kills: kills);
  expect(result.stderr, '');
  expect(result.stdout, 'ok\n');
}

final class SocketsOnly extends IOOverrides {
  SocketsOnly(this.server, this.client);

  final io.ServerSocket server;
  final io.Socket client;

  @override
  Future<io.ServerSocket> serverSocketBind(
    dynamic address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) async => server;

  @override
  Future<io.Socket> socketConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) async => client;
}

void main() {
  group('fits dart:io', () {
    test('our sockets are sockets of dart:io', () async {
      ({Socket client, Socket server}) p = await pair();
      expect(p.client, isA<io.Socket>());
      expect(p.server, isA<io.Socket>());
      io.RawSocket raw = (await RawPair.open(Kit.doxIo)).client;
      expect(raw, isA<RawSocket>());
      p.client.destroy();
      p.server.destroy();
      await raw.close();
    });

    test('HttpClient takes a connection factory with our sockets', () async {
      HttpServer server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((HttpRequest request) {
        request.response
          ..write('hello')
          ..close();
      });
      HttpClient client = HttpClient()
        ..connectionFactory = (Uri url, String? proxyHost, int? proxyPort) =>
            Socket.startConnect(url.host, url.port);
      HttpClientRequest request = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/'),
      );
      HttpClientResponse response = await request.close();
      expect(await utf8.decodeStream(response), 'hello');
      client.close();
      await server.close();
    });

    test('WebSocket.fromUpgradedSocket takes our socket', () async {
      ({Socket client, Socket server}) p = await pair();
      WebSocket client = WebSocket.fromUpgradedSocket(
        p.client,
        serverSide: false,
      );
      WebSocket server = WebSocket.fromUpgradedSocket(
        p.server,
        serverSide: true,
      );
      server.listen((dynamic text) => server.add('re: $text'));
      client.add('hi');
      expect(await client.first, 're: hi');
      await server.close();
    });

    test('an IOOverrides gives the sockets', () async {
      io.ServerSocket server = await io.ServerSocket.bind('127.0.0.1', 0);
      io.Socket other = await io.Socket.connect('127.0.0.1', server.port);
      await IOOverrides.runWithIOOverrides(() async {
        ServerSocket ours = await ServerSocket.bind('ignored', 1);
        expect(ours.port, server.port);
        Socket client = await Socket.connect('ignored', 1);
        expect(client.remotePort, server.port);
        client.write('through');
        await client.close();
        Socket accepted = await ours.first;
        expect(await utf8.decodeStream(accepted), 'through');
        accepted.destroy();
        client.destroy();
      }, SocketsOnly(server, other));
    });
  });

  group('the same events as dart:io |', () {
    /// The logs of both kits must be equal.
    void same(
      String name,
      Future<List<List<String>>> Function(Kit kit) run, {
      String? testOn,
    }) {
      test(name, () async {
        List<List<String>> expected = await run(Kit.dartIo);
        expect(await run(Kit.doxIo), expected);
      }, testOn: testOn);
    }

    same('close of one side', (Kit kit) async {
      RawPair p = await RawPair.open(kit);
      Log server = Log(p.server);
      Log client = Log(p.client);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      p.client.write(Uint8List(100));
      p.client.shutdown(io.SocketDirection.send);
      await Future.wait(<Future<void>>[server.done, client.done]);
      return <List<String>>[server.lines, client.lines];
    });

    same('a read event comes again until all is read', (Kit kit) async {
      RawPair p = await RawPair.open(kit);
      p.client.write(Uint8List(100));
      await p.client.close();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      Log server = Log(p.server, readBytes: 30);
      await server.done;
      // dart:io has no write event here on macOS, but on Linux it has one
      server.lines.remove('write');
      return <List<String>>[server.lines];
    });

    same('a paused subscription gets nothing', (Kit kit) async {
      RawPair p = await RawPair.open(kit);
      Log server = Log(p.server);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      server.subscription.pause();
      p.client.write(Uint8List(10));
      await p.client.close();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      server.lines.add('resume');
      server.subscription.resume();
      await server.done;
      return <List<String>>[server.lines];
    });

    same('writeEventsEnabled gives one event each time', (Kit kit) async {
      RawPair p = await RawPair.open(kit);
      Log client = Log(p.client);
      for (int i = 0; i < 3; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        client.lines.add('enabled ${p.client.writeEventsEnabled}');
        p.client.writeEventsEnabled = true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await p.client.close();
      await client.done;
      await p.server.close();
      return <List<String>>[client.lines];
    });

    same('a failed write, then a close', (Kit kit) async {
      RawPair p = await RawPair.open(kit);
      p.client.writeEventsEnabled = false;
      Log client = Log(p.client);
      p.client.shutdown(io.SocketDirection.send);
      // dart:io shuts down on another thread, and takes a write until then
      await p.server.firstWhere(
        (io.RawSocketEvent event) => event == io.RawSocketEvent.readClosed,
      );
      client.lines.add('wrote ${p.client.write(<int>[1])}');
      unawaited(p.client.close());
      await client.done;
      await p.server.close();
      return <List<String>>[client.lines];
    });

    // only ours: see above
    test('a write in the same turn as the shutdown fails', () async {
      RawPair p = await RawPair.open(Kit.doxIo);
      p.client.writeEventsEnabled = false;
      Log client = Log(p.client);
      p.client.shutdown(io.SocketDirection.send);
      client.lines.add('wrote ${p.client.write(<int>[1])}');
      unawaited(p.client.close());
      await client.done;
      await p.server.close();
      expect(client.lines.first, 'wrote 0');
      expect(client.lines, contains('error SocketException'));
    });

    // not on Windows: dart:io gives no event for this reset there
    same('a reset after the end of the read side', (Kit kit) async {
      RawPair p = await RawPair.open(kit);
      Log client = Log(p.client, closeAtEnd: false);
      p.server.shutdown(io.SocketDirection.send);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      _resetAtClose(p.server);
      await p.server.close();
      await client.done;
      return <List<String>>[client.lines];
    }, testOn: '!windows');

    // the order is not the same on each OS
    same('bytes that wait at the first listen', (Kit kit) async {
      List<List<String>> logs = <List<String>>[];
      for (bool wrote in <bool>[false, true]) {
        RawPair p = await RawPair.open(kit);
        if (wrote) p.server.write(Uint8List(5));
        p.client.write(Uint8List(10));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        Log server = Log(p.server);
        Log client = Log(p.client);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        logs.addAll(<List<String>>[
          server.lines.toList(),
          client.lines.toList(),
        ]);
        await p.server.close();
        await p.client.close();
      }
      return logs;
    });

    same('no write event after a shutdown of the write side', (Kit kit) async {
      RawPair p = await RawPair.open(kit);
      p.server.shutdown(io.SocketDirection.send);
      Log server = Log(p.server);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await p.server.close();
      await p.client.close();
      return <List<String>>[server.lines];
    });

    same('bytes after a shutdown of the read side', (Kit kit) async {
      RawPair p = await RawPair.open(kit);
      p.server.write(Uint8List(7));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      p.client.shutdown(io.SocketDirection.receive);
      p.server.shutdown(io.SocketDirection.receive);
      p.client.write(Uint8List(5));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      Log client = Log(p.client, closeAtEnd: false);
      Log server = Log(p.server, closeAtEnd: false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      List<List<String>> logs = <List<String>>[
        client.lines.toList(),
        server.lines.toList(),
      ];
      await p.server.close();
      await p.client.close();
      return logs;
      // macOS: a race with the reset of the kernel for the bytes
    }, testOn: 'linux');

    same('close while the other side sends', (Kit kit) async {
      RawPair p = await RawPair.open(kit);
      Log client = Log(p.client, closeAtEnd: false);
      p.server.write(Uint8List(10));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      p.client.shutdown(io.SocketDirection.both);
      await client.done;
      await p.server.close();
      return <List<String>>[client.lines];
    });
  });

  group('the same errors as dart:io |', () {
    Future<String> errorOf(Future<Object?> Function() run) async {
      try {
        await run();
      } on Object catch (error) {
        // the free port of a connect differs
        return '${error.runtimeType} $error'.replaceAll(RegExp(r'\d{4,}'), 'N');
      }
      return 'no error';
    }

    Future<void> same(
      Future<Object?> Function() dartIo,
      Future<Object?> Function() doxIo,
    ) async {
      String expected = await errorOf(dartIo);
      expect(expected, isNot('no error'));
      expect(await errorOf(doxIo), expected);
    }

    test('nothing listens', () async {
      io.ServerSocket server = await io.ServerSocket.bind('127.0.0.1', 0);
      int port = server.port;
      await server.close();
      await same(
        () => io.Socket.connect('127.0.0.1', port),
        () => Socket.connect('127.0.0.1', port),
      );
    });

    test('no connect to a dead port looks connected on its way', () async {
      // Windows takes 2 s to refuse, and getpeername gives an address before
      ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
      int port = server.port;
      await server.close();
      Uint8List raw = InternetAddress.loopbackIPv4.rawAddress;
      Poller poller = Poller();
      Set<int> open = <int>{};
      List<int> states = <int>[];
      for (int i = 0; i < 50; i++) {
        int fd = c.dialSocket(raw);
        if (c.isWindows) {
          poller.set(fd, c.epollIn | c.epollOut, add: true, use: 0);
        }
        if (!c.connect(fd, raw, port)) {
          states.add(-1);
          c.closeSocket(fd);
          continue;
        }
        if (!c.isWindows) {
          poller.set(fd, c.epollIn | c.epollOut, add: true, use: 0);
        }
        open.add(fd);
      }
      Stopwatch clock = Stopwatch()..start();
      while (open.isNotEmpty && clock.elapsed < const Duration(seconds: 20)) {
        int n = poller.waitNow();
        Map<int, int> events = <int, int>{
          for (int i = 0; i < n; i++) poller.fdAt(i): poller.eventsAt(i),
        };
        for (int fd in open.toList()) {
          int state = c.dialState(fd, events[fd] ?? 0);
          if (state == 0) continue;
          states.add(state);
          open.remove(fd);
          poller.remove(fd);
          c.closeSocket(fd);
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      poller.close();
      expect(states, List<int>.filled(50, -1));
    });

    test('the port is taken by a socket of the other kind', () async {
      io.ServerSocket theirs = await io.ServerSocket.bind('127.0.0.1', 0);
      ServerSocket ours = await ServerSocket.bind('127.0.0.1', 0);
      for (bool shared in <bool>[false, true]) {
        expect(
          await errorOf(
            () => ServerSocket.bind('127.0.0.1', theirs.port, shared: shared),
          ),
          contains('Failed to create server socket'),
        );
      }
      await theirs.close();
      await ours.close();
    });

    test('a cancelled connect, and one that takes too long', () async {
      Future<List<String>> run(
        Future<io.ConnectionTask<io.Socket>> Function(String, int) start,
        Future<io.Socket> Function(String, int, {Duration? timeout}) connect,
      ) async {
        List<String> errors = <String>[];
        void add(Object error) => errors.add('$error');
        io.ConnectionTask<io.Socket> task = await start('127.0.0.1', 9);
        Future<void> end = task.socket.then((_) {}, onError: add);
        task.cancel();
        await end;
        // an address of no machine
        await connect(
          '192.0.2.1',
          9,
          timeout: const Duration(milliseconds: 100),
        ).then((_) {}, onError: add);
        return errors;
      }

      List<String> expected = await run(
        io.Socket.startConnect,
        io.Socket.connect,
      );
      List<String> ours = await run(Socket.startConnect, Socket.connect);
      expect(ours.first, expected.first);
      if (!expected.last.contains('timed out')) {
        markTestSkipped('no route to 192.0.2.1: ${expected.last}');
        return;
      }
      expect(expected.last, contains('timed out, host: 192.0.2.1,'));
      expect(ours.last, expected.last);
    });

    test('the address is not of this machine', () async {
      await same(
        () => io.ServerSocket.bind('192.0.2.1', 0),
        () => ServerSocket.bind('192.0.2.1', 0),
      );
      await same(
        () => io.Socket.connect('127.0.0.1', 1, sourceAddress: '192.0.2.1'),
        () => Socket.connect('127.0.0.1', 1, sourceAddress: '192.0.2.1'),
      );
    });

    test('bad arguments', () async {
      await same(
        () => io.Socket.connect('127.0.0.1', 70000),
        () => Socket.connect('127.0.0.1', 70000),
      );
      await same(
        () => io.ServerSocket.bind('127.0.0.1', 0, backlog: -1),
        () => ServerSocket.bind('127.0.0.1', 0, backlog: -1),
      );
    });

    test('a path that is too long', () async {
      InternetAddress address = InternetAddress(
        '/tmp/${'a' * 200}',
        type: InternetAddressType.unix,
      );
      await same(
        () => io.Socket.connect(address, 0),
        () => Socket.connect(address, 0),
      );
    }, testOn: '!windows');

    test('the other side resets', () async {
      Future<String> run(Future<io.Socket> Function(int port) connect) async {
        io.ServerSocket server = await io.ServerSocket.bind('127.0.0.1', 0);
        Future<io.Socket> accepted = server.first;
        io.Socket client = await connect(server.port);
        io.Socket peer = await accepted;
        // a close with SO_LINGER 0 is a reset
        peer.setRawOption(
          io.RawSocketOption(
            io.RawSocketOption.levelSocket,
            io.Platform.isMacOS ? 0x80 : 13,
            Uint8List.sublistView(Int32List.fromList(<int>[1, 0])),
          ),
        );
        client.done.ignore();
        Future<String> error = errorOf(() => client.drain<void>());
        peer.destroy();
        return error;
      }

      String expected = await run(
        (int port) => io.Socket.connect('127.0.0.1', port),
      );
      expect(
        await run((int port) => Socket.connect('127.0.0.1', port)),
        expected,
      );
      expect(expected, contains('reset'));
    }, testOn: '!windows');
  });

  group('streams', () {
    test('10 MB both ways at once, with a slow reader', () async {
      ({Socket client, Socket server}) p = await pair();
      Uint8List data = Uint8List(10 << 20);
      for (int i = 0; i < data.length; i++) {
        data[i] = i * 7 + (i >> 9);
      }
      int slow = 0;
      Stream<List<int>> slowly(Stream<Uint8List> stream) =>
          stream.asyncMap((Uint8List part) async {
            if (slow++ < 20) {
              await Future<void>.delayed(const Duration(milliseconds: 2));
            }
            return part;
          });
      Future<List<int>> atServer = bytesOf(slowly(p.server));
      Future<List<int>> atClient = bytesOf(p.client);
      p.client.add(data);
      await p.server.addStream(
        Stream<List<int>>.fromIterable(<List<int>>[
          for (int i = 0; i < data.length; i += 1 << 16)
            Uint8List.sublistView(data, i, i + (1 << 16)),
        ]),
      );
      await Future.wait(<Future<void>>[p.client.close(), p.server.close()]);
      expect(await atServer, data);
      expect(await atClient, data);
    });

    // Windows does not keep the error of a failed call for the VM. A write
    // that only had to wait, with its error lost, looked like a reset when the
    // other side had ended its stream: WSAPoll gives a hang-up for that end.
    // [shutRead]: this side also shut down its read side, so a peek fails.
    for (bool shutRead in <bool>[false, true]) {
      String state = shutRead ? ' and our shutdown of the read side' : '';
      test(
        'a lost error after the end of the peer$state is no reset',
        () async {
          addTearDown(() => c.loseErrors = 0);
          RawPair p = await RawPair.open(Kit.doxIo);
          Log client = Log(p.client, closeAtEnd: false);
          if (shutRead) p.client.shutdown(io.SocketDirection.receive);
          p.server.shutdown(io.SocketDirection.send);
          Stopwatch clock = Stopwatch()..start();
          while (!client.lines.contains('readClosed')) {
            expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          // After our own shutdown, no event tells that the end of the peer
          // came. The test passes without it, but then it tests less.
          if (shutRead) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          // nobody reads: the buffers get full
          Uint8List part = Uint8List(1 << 16);
          int sent = 0;
          while (sent < 64 << 20) {
            int count = p.client.write(part);
            if (count == 0) break;
            sent += count;
          }
          expect(sent, lessThan(64 << 20));
          // one lost code: the second call has the error
          c.loseErrors = 1;
          for (int i = 0; c.loseErrors > 0 && i < 100; i++) {
            p.client.write(part);
          }
          expect(c.loseErrors, 0);
          // two lost codes of one write: the socket itself must tell
          int probes = c.probes;
          for (int i = 0; c.probes == probes && i < 100; i++) {
            c.loseErrors = 2;
            p.client.write(part);
          }
          c.loseErrors = 0;
          expect(c.probes, greaterThan(probes));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(client.lines, isNot(contains('error SocketException')));
          await p.client.close();
          await p.server.close();
        },
        testOn: 'windows',
      );
    }

    // With two lost codes, the poll and a peek (3 and 4: its code is lost too)
    // tell nothing about our write side. The OS can lose one more than [lost].
    for (int lost = 1; lost <= 4; lost++) {
      for (bool writeEvents in <bool>[false, true]) {
        test('$lost lost errors do not hide a write that failed, '
            'write events: $writeEvents', () async {
          addTearDown(() => c.loseErrors = 0);
          RawPair p = await RawPair.open(Kit.doxIo);
          p.client.writeEventsEnabled = writeEvents;
          Log client = Log(p.client);
          p.client.shutdown(io.SocketDirection.send);
          c.loseErrors = lost;
          expect(p.client.write(<int>[1]), 0);
          expect(c.loseErrors, 0);
          await client.done;
          await p.server.close();
          expect(client.lines, contains('error SocketException'));
        }, testOn: 'windows');
      }
    }

    test('two lost errors: the poll and a peek tell the state', () {
      const int error = 0x1;
      const int hangUp = 0x2;
      const int invalid = 0x4;
      const int readable = 0x100;
      const int wouldBlock = 10035;
      const int shutDown = 10058;
      const int reset = 10054;
      int ask(int n, int revents, int peeked, int code) =>
          c.probedError(n, revents, peeked, code);
      // the poll failed, or it shows an error: the peek does not count
      for (int peeked in <int>[1, 0, -1]) {
        for (int code in <int>[0, wouldBlock, shutDown, reset, 10057]) {
          expect(ask(-1, 0, peeked, code), reset);
          expect(ask(1, error, peeked, code), reset);
          expect(ask(1, invalid | hangUp, peeked, code), reset);
        }
      }
      for (int poll in <int>[0, hangUp, readable, hangUp | readable]) {
        // bytes, or the normal end of the other side: this side can write
        expect(ask(1, poll, 1, 0), c.eAgain);
        expect(ask(1, poll, 0, 0), c.eAgain);
        // nothing to read now
        expect(ask(1, poll, -1, wouldBlock), c.eAgain);
        // we shut down our read side: the peek knows nothing
        expect(ask(1, poll, -1, shutDown), c.eAgain);
        // the code of the peek is the error of the socket
        expect(ask(1, poll, -1, reset), reset);
        expect(ask(1, poll, -1, 10053), 10053);
        expect(ask(1, poll, -1, 10057), 10057);
      }
      // the code of the peek is lost too: only the hang-up is left
      expect(ask(1, hangUp, -1, 0), reset);
      expect(ask(1, hangUp | readable, -1, 0), reset);
      expect(ask(1, 0, -1, 0), c.eAgain);
      expect(ask(1, readable, -1, 0), c.eAgain);
    });

    test('a paused reader stops the writer', () async {
      ({Socket client, Socket server}) p = await pair();
      StreamSubscription<Uint8List> reader = p.server.listen(null)..pause();
      int sent = 0;
      Stream<List<int>> endless() async* {
        while (true) {
          sent += 1 << 16;
          yield Uint8List(1 << 16);
        }
      }

      unawaited(p.client.addStream(endless()).then((_) {}, onError: (_) {}));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      int before = sent;
      int turns = SocketLoop.current.turns;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(sent, before);
      expect(sent, lessThan(64 << 20));
      expect(SocketLoop.current.turns - turns, lessThan(5));
      reader.resume();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(sent, greaterThan(before));
      p.client.destroy();
      await reader.cancel();
      p.server.destroy();
    });

    test('a paused socket whose peer left does not spin', () async {
      for (bool reset in <bool>[false, true]) {
        ({Socket client, Socket server}) p = await pair();
        StreamSubscription<Uint8List> reader = p.server.listen(
          null,
          onError: (Object _) {},
        )..pause();
        p.server.done.ignore();
        p.client.add(Uint8List(100));
        await p.client.flush();
        if (reset) p.server.add(Uint8List(100));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        p.client.destroy();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        int turns = SocketLoop.current.turns;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(SocketLoop.current.turns - turns, lessThan(5), reason: '$reset');
        await reader.cancel();
        p.server.destroy();
      }
    });

    test('a paused or idle socket with a full buffer does not spin', () async {
      io.Directory dir = io.Directory.systemTemp.createTempSync('dox_io');
      addTearDown(() => dir.deleteSync(recursive: true));
      for (InternetAddress address in <InternetAddress>[
        InternetAddress.loopbackIPv4,
        InternetAddress('${dir.path}/s', type: InternetAddressType.unix),
      ]) {
        for (bool listens in <bool>[false, true]) {
          ServerSocket listener = await ServerSocket.bind(address, 0);
          Future<Socket> accepted = listener.first;
          Socket client = await Socket.connect(address, listener.port);
          Socket server = await accepted;
          int got = 0;
          void count(Uint8List data) => got += data.length;
          StreamSubscription<Uint8List>? reader;
          if (listens) reader = server.listen(count)..pause();
          client.add(Uint8List(8 << 20));
          await Future<void>.delayed(const Duration(milliseconds: 300));
          int turns = await _turnsIn(const Duration(milliseconds: 300));
          expect(turns, lessThan(5), reason: '$address $listens');
          reader?.resume();
          if (!listens) server.listen(count);
          await client.flush();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          expect(got, 8 << 20);
          expect(
            await _turnsIn(const Duration(milliseconds: 300)),
            lessThan(5),
          );
          client.destroy();
          server.destroy();
        }
      }
    });

    test('a raw writer gets the event for new room', () async {
      for (bool enabledFirst in <bool>[false, true]) {
        RawPair p = await RawPair.open(Kit.doxIo);
        Uint8List data = Uint8List(20 << 20);
        int sent = 0;
        int got = 0;
        Completer<void> all = Completer<void>();
        p.server.writeEventsEnabled = false;
        p.server.listen((io.RawSocketEvent event) {
          if (event != io.RawSocketEvent.read) return;
          got += p.server.read()?.length ?? 0;
          if (got == data.length) all.complete();
        });
        p.client.listen((io.RawSocketEvent event) {
          if (event != io.RawSocketEvent.write || sent == data.length) return;
          p.client.writeEventsEnabled = true;
          sent += p.client.write(data, sent);
        });
        // a write between the listen and its first event
        if (!enabledFirst) sent += p.client.write(data, sent);
        await all.future.timeout(const Duration(seconds: 20));
        expect(await _turnsIn(const Duration(milliseconds: 300)), lessThan(5));
        await p.client.close();
        await p.server.close();
      }
    });

    test('the event of a closed socket is not for the next one', () async {
      ServerSocket peers = await ServerSocket.bind('127.0.0.1', 0);
      StreamIterator<Socket> accepted = StreamIterator<Socket>(peers);
      Future<(NativeRawSocket, Socket)> open() async {
        RawSocket socket = await RawSocket.connect('127.0.0.1', peers.port);
        await accepted.moveNext();
        return (socket as NativeRawSocket, accepted.current);
      }

      late NativeRawSocket next;
      late Socket oldPeer, nextPeer;
      int copy = -1;
      bool sameFd = false;
      // the other suites of this process can take or free a number between
      // the two sockets: then again
      for (int i = 0; i < 20; i++) {
        NativeRawSocket old;
        (old, oldPeer) = await open();
        old.listen(null);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        int fd = old.native.fd;
        // what a process has that just forked: F_DUPFD
        copy = c.fcntl(fd, 0, 200);
        await old.close();
        (next, nextPeer) = await open();
        sameFd = next.native.fd == fd;
        if (sameFd) break;
        c.close(copy);
        oldPeer.destroy();
        nextPeer.destroy();
        await next.close();
      }
      expect(sameFd, isTrue);
      Log log = Log(next, closeAtEnd: false);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      oldPeer.destroy();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      nextPeer.add(Uint8List(1000));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(log.lines, <String>['write', 'read 1000']);
      c.close(copy);
      nextPeer.destroy();
      await next.close();
      await peers.close();
    }, testOn: '!windows');

    test('a socket from a handle', () async {
      io.Directory dir = io.Directory.systemTemp.createTempSync('dox_io');
      addTearDown(() => dir.deleteSync(recursive: true));
      InternetAddress path = InternetAddress(
        '${dir.path}/s',
        type: InternetAddressType.unix,
      );
      RawServerSocket listener = await RawServerSocket.bind(path, 0);
      Future<RawSocket> accepted = listener.first;
      RawSocket from = await RawSocket.connect(path, 0);
      RawSocket to = await accepted;
      RawPair p = await RawPair.open(Kit.doxIo);
      from.sendMessage(
        <SocketControlMessage>[
          SocketControlMessage.fromHandles(<ResourceHandle>[
            ResourceHandle.fromRawSocket(p.client),
          ]),
        ],
        <int>[1],
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      ResourceHandle handle = to
          .readMessage()!
          .controlMessages
          .single
          .extractHandles()
          .single;
      RawSocket received = handle.toRawSocket();
      expect(handle.toRawSocket, throwsStateError);
      expect(received.remotePort, p.server.port);
      expect(received.write(Uint8List(10)), 10);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(p.server.read(), hasLength(10));
      for (RawSocket socket in <RawSocket>[received, from, to]) {
        await socket.close();
      }
      await p.client.close();
      await p.server.close();
    }, testOn: '!windows');

    test('callbacks run in the zone of their caller', () async {
      ({Socket client, Socket server}) p = await pair();
      Completer<Object?> zone = Completer<Object?>();
      runZoned(
        () => p.server.listen((_) => zone.complete(Zone.current[#name])),
        zoneValues: <Object?, Object?>{#name: 'mine'},
      );
      p.client.write('x');
      expect(await zone.future, 'mine');
      p.client.destroy();
      p.server.destroy();
    });

    test('an error in a callback goes to its zone, the others go on', () async {
      ({Socket client, Socket server}) a = await pair();
      ({Socket client, Socket server}) b = await pair();
      Completer<Object> error = Completer<Object>();
      runZonedGuarded(
        () => a.server.listen((_) => throw StateError('mine')),
        (Object e, StackTrace _) => error.complete(e),
      );
      a.client.write('x');
      b.client.write('y');
      expect('${await error.future}', contains('mine'));
      expect(await b.server.first, <int>[121]);
      for (Socket socket in <Socket>[a.client, a.server, b.client, b.server]) {
        socket.destroy();
      }
    });
  });

  group('files', () {
    test('no fd is left', () async {
      await expectOk('''
$openFiles
Future<void> _echo(int port, int seed) async {
  Socket socket = await Socket.connect('localhost', port);
  List<int> data = List<int>.filled(1000, seed);
  socket.add(data);
  unawaited(socket.close());
  int got = 0;
  await for (List<int> part in socket) {
    got += part.length;
  }
  if (got != data.length) print('echo gave \$got');
}

Future<void> main() async {
  Future<void> round() async {
    ServerSocket server = await ServerSocket.bind('localhost', 0);
    server.listen(
      (Socket socket) => socket.addStream(socket).then((_) {
        return socket.close();
      }),
    );
    await Future.wait(<Future<void>>[
      for (int i = 0; i < 20; i++) _echo(server.port, i),
    ]);
    ConnectionTask<Socket> task = await Socket.startConnect('192.0.2.1', 9);
    task.socket.ignore();
    task.cancel();
    await server.close();
    await Socket.connect(
      '127.0.0.1',
      server.port,
    ).then((Socket socket) => socket.destroy(), onError: (Object _) {});
  }

  await round();
  await Future<void>.delayed(const Duration(milliseconds: 200));
  int before = openFiles();
  for (int i = 0; i < 5; i++) {
    await round();
  }
  await Future<void>.delayed(const Duration(milliseconds: 200));
  int left = openFiles() - before;
  print(left <= 1 ? 'ok' : '\$left more');
}
''');
    }, testOn: '!windows');

    test('refused TLS handshakes leave no fd', () async {
      await expectOk('''
$openFiles
Future<void> main() async {
  SecureServerSocket server = await SecureServerSocket.bind(
    '127.0.0.1',
    0,
    SecurityContext()
      ..useCertificateChain('test/tls/self.pem')
      ..usePrivateKey('test/tls/self.key'),
  );
  StreamSubscription<SecureSocket> clients = server.listen(
    (SecureSocket socket) => socket.destroy(),
    onError: (Object _) {},
  );
  int refused = 0;
  Future<void> round() async {
    try {
      await SecureSocket.connect(
        '127.0.0.1',
        server.port,
        context: SecurityContext(),
      );
    } on HandshakeException {
      refused++;
    }
  }

  await round();
  await Future<void>.delayed(const Duration(milliseconds: 200));
  int before = openFiles();
  for (int i = 0; i < 50; i++) {
    await round();
  }
  await Future<void>.delayed(const Duration(milliseconds: 200));
  int left = openFiles() - before;
  print(left <= 1 && refused == 51 ? 'ok' : '\$left more, \$refused refused');
  await clients.cancel();
}
''');
    }, testOn: '!windows');

    test(
      'an isolate that dies leaves no fd',
      () async {
        await expectOk('''
$openFiles
Future<void> main() async {
  int before = openFiles();
  for (int i = 0; i < 3; i++) {
    ReceivePort ready = ReceivePort();
    ReceivePort ended = ReceivePort();
    Isolate isolate = await Isolate.spawn(
      _holdSockets,
      ready.sendPort,
      onExit: ended.sendPort,
    );
    await ready.first;
    isolate.kill(priority: Isolate.immediate);
    await ended.first;
  }
  await Future<void>.delayed(const Duration(milliseconds: 500));
  int left = openFiles() - before;
  print(left <= 2 ? 'ok' : '\$left more');
}
Future<void> _holdSockets(SendPort ready) async {
  ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
  List<Socket> held = <Socket>[];
  server.listen(held.add);
  for (int i = 0; i < 10; i++) {
    held.add(await Socket.connect('127.0.0.1', server.port));
  }
  while (held.length < 20) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  ready.send(null);
}
''', kills: true);
      },
      testOn: '!windows',
      timeout: killLimit,
    );
  });

  group('libc: a socket with no class around it', () {
    Future<int> dial(io.InternetAddress address, int port) async {
      int fd = c.streamSocket(c.SocketAddress.familyOf(address));
      expect(fd, isNonNegative);
      addTearDown(() => c.closeSocket(fd));
      int error = c.connectTo(fd, c.SocketAddress.encode(address, port));
      expect(error, 0, reason: c.errorText(error));
      while (c.dialState(fd, c.isWindows ? c.epollOut : 0) == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      return fd;
    }

    /// sends and gets parts of a list through [address]
    Future<void> talk(io.InternetAddress address) async {
      ServerSocket server = await ServerSocket.bind(address, 0);
      addTearDown(server.close);
      server.listen((Socket client) => client.listen(client.add));
      int fd = await dial(address, server.port);
      Uint8List data = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6]);
      expect(c.sendPartAt(fd, data, 2, 3), 3);
      expect(c.sendPartAt(fd, data, 5, 1), 1);
      expect(c.sendPartAt(fd, data, 6, 0), 0);
      Uint8List buf = Uint8List(8);
      int got = 0;
      while (got < 4) {
        int n = c.recvAt(fd, buf, 1 + got, 4 - got);
        if (n > 0) got += n;
        if (n > 0) continue;
        expect(n, -1);
        expect(c.isWait(c.errno()), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(buf, <int>[0, 3, 4, 5, 6, 0, 0, 0]);
      for ((int, int) bad in <(int, int)>[(9, 0), (-1, 2), (7, 2), (3, -1)]) {
        expect(() => c.recvAt(fd, buf, bad.$1, bad.$2), throwsRangeError);
        expect(() => c.sendPartAt(fd, buf, bad.$1, bad.$2), throwsRangeError);
      }
    }

    test('IPv4', () => talk(io.InternetAddress.loopbackIPv4));

    test('IPv6', () => talk(io.InternetAddress.loopbackIPv6));

    test('a Unix socket', () {
      io.Directory dir = io.Directory.systemTemp.createTempSync('dox_io');
      addTearDown(() => dir.deleteSync(recursive: true));
      return talk(
        io.InternetAddress('${dir.path}/s', type: io.InternetAddressType.unix),
      );
    }, testOn: '!windows');

    test('a link-local address with its scope', () async {
      await talk(io.InternetAddress('fe80::1%lo0'));
    }, testOn: 'mac-os');

    test('the scope is in the bytes', () {
      String name = c.isMac ? 'lo0' : 'lo';
      Uint8List bytes = c.SocketAddress.encode(
        io.InternetAddress('fe80::1%$name'),
        5432,
      );
      int scope = ByteData.sublistView(bytes).getUint32(24, Endian.host);
      expect(scope, c.interfaceIndex(name));
      expect(scope, isPositive);
      expect(c.SocketAddress.portOf(bytes), 5432);
      expect(c.SocketAddress.decode(bytes).address, startsWith('fe80::1%'));
    }, testOn: '!windows');

    test('the error of a connect that fails at once', () {
      int fd = c.streamSocket(c.afUnix);
      addTearDown(() => c.closeSocket(fd));
      io.InternetAddress none = io.InternetAddress(
        '/no/such/socket',
        type: io.InternetAddressType.unix,
      );
      // ENOENT
      expect(c.connectTo(fd, c.SocketAddress.encode(none, 0)), 2);
      io.InternetAddress long = io.InternetAddress(
        '/${'x' * 200}',
        type: io.InternetAddressType.unix,
      );
      expect(() => c.SocketAddress.encode(long, 0), throwsA(isA<io.OSError>()));
    }, testOn: '!windows');

    test('a Unix socket whose server has a full queue', () async {
      io.Directory dir = io.Directory.systemTemp.createTempSync('dox_io');
      addTearDown(() => dir.deleteSync(recursive: true));
      io.InternetAddress address = io.InternetAddress(
        '${dir.path}/s',
        type: io.InternetAddressType.unix,
      );
      Uint8List name = c.SocketAddress.encode(address, 0);
      int open() {
        int fd = c.streamSocket(c.afUnix);
        addTearDown(() => c.closeSocket(fd));
        return fd;
      }

      // it never accepts
      int server = open();
      expect(c.bindTo(server, name), 0);
      expect(c.listenOn(server, 1), 0);
      int error = 0;
      for (int i = 0; i < 10 && error == 0; i++) {
        error = c.connectTo(open(), name);
      }
      // EAGAIN, and ECONNREFUSED on macOS
      expect(error, c.isMac ? 61 : 11);
      await expectLater(
        Socket.connect(address, 0).timeout(const Duration(seconds: 5)),
        throwsA(
          isA<io.SocketException>().having(
            (io.SocketException e) => e.osError?.errorCode,
            'the code',
            error,
          ),
        ),
      );
    }, testOn: '!windows');

    test('the error of an address that no connect can have', () {
      // Windows lets a connect to a broadcast address go on, and it fails
      // later. It refuses 0.0.0.0 with port 0 at once: WSAEADDRNOTAVAIL.
      io.InternetAddress address = c.isWindows
          ? io.InternetAddress.anyIPv4
          : io.InternetAddress('255.255.255.255');
      int port = c.isWindows ? 0 : 80;
      int fd = c.dialSocket(address.rawAddress);
      addTearDown(() => c.closeSocket(fd));
      int error = c.connectTo(fd, c.SocketAddress.encode(address, port));
      expect(error, c.isWindows ? 10049 : isNot(0));
      expect(c.errorText(error), isNotEmpty);
      // the short form says it too
      expect(c.connect(fd, address.rawAddress, port), isFalse);
    });
  });

  group('isolates', () {
    // `Isolate.immediate` also stops code between two lines with no await.
    // The kills come while the isolate makes its pipe, so these are programs:
    // see [runProgram] for the crash of the VM.
    test(
      'an isolate that is killed in its bind leaves no open port',
      () async {
        await expectOk('''
Future<void> bindAndClose((int, SendPort) start) async {
  start.\$2.send(null);
  while (true) {
    await (await ServerSocket.bind('127.0.0.1', start.\$1)).close();
  }
}
Future<void> main() async {
  Set<int> ports = <int>{};
  for (int i = 0; i < 100; i++) {
    ServerSocket free = await ServerSocket.bind('127.0.0.1', 0);
    int port = free.port;
    await free.close();
    ports.add(port);
    ReceivePort started = ReceivePort();
    ReceivePort ended = ReceivePort();
    Isolate isolate = await Isolate.spawn(bindAndClose, (
      port,
      started.sendPort,
    ), onExit: ended.sendPort);
    await started.first;
    // the kill comes 0 to 6 ms after the isolate starts
    Stopwatch wait = Stopwatch()..start();
    while (wait.elapsedMicroseconds < i * 60) {}
    isolate.kill(priority: Isolate.immediate);
    await ended.first;
  }
  await Future<void>.delayed(const Duration(milliseconds: 500));
  int open = 0;
  for (int port in ports) {
    try {
      (await Socket.connect('127.0.0.1', port)).destroy();
      open++;
    } on SocketException {
      // closed
    }
  }
  print(open == 0 ? 'ok' : '\$open ports are open');
}
''', kills: true);
      },
      testOn: '!windows',
      timeout: killLimit,
    );

    test(
      'a kill in a shared bind does not stop the next ones',
      () async {
        await expectOk('''
// The port is taken and not shared: the bind looks at each fd while it has the
// lock, and then fails.
Future<void> bindShared((int, SendPort) start) async {
  start.\$2.send(null);
  await ServerSocket.bind(
    '127.0.0.1',
    start.\$1,
    shared: true,
  ).then((ServerSocket _) {}, onError: (Object _) {});
}
Future<void> main() async {
  ServerSocket first = await ServerSocket.bind('127.0.0.1', 0);
  for (int i = 0; i < 60; i++) {
    ReceivePort started = ReceivePort();
    ReceivePort ended = ReceivePort();
    Isolate isolate = await Isolate.spawn(bindShared, (
      first.port,
      started.sendPort,
    ), onExit: ended.sendPort);
    await started.first;
    await Future<void>.delayed(Duration(milliseconds: i % 20));
    isolate.kill(priority: Isolate.immediate);
    await ended.first.timeout(const Duration(seconds: 10));
  }
  await first.close();
  print('ok');
}
''', kills: true);
      },
      testOn: '!windows',
      timeout: killLimit,
    );

    test('only a crash in the VM itself lets a program run again', () {
      String dump(List<String> frames) => <String>[
        '===== CRASH =====',
        'si_signo=Segmentation fault(11), si_code=SEGV_MAPERR(1), si_addr=0x7',
        'fp=ffff7047c720, sp=ffff7047c720, pc=aaaae4277138',
        for (String frame in frames)
          '  pc 0x0000aaaae4277138 fp 0x0000ffff7047c720 $frame',
        '-- End of DumpStackTrace',
      ].join('\n');
      const String callback = 'dart::NativeFinalizer::RunCallback+0x88';
      const String shutdown =
          'dart::Isolate::RunAndCleanupFinalizersOnShutdown+0x224';
      // the two forms of the bug
      expect(isVmCrash(dump(<String>[callback, shutdown])), isTrue);
      expect(isVmCrash(dump(<String>[shutdown])), isTrue);
      // a bad free in a finalizer
      const String free = '/lib/aarch64-linux-gnu/libc.so.6+0x9a0d4';
      expect(isVmCrash(dump(<String>[free, callback, shutdown])), isFalse);
      expect(isVmCrash(dump(<String>[free, shutdown])), isFalse);
      expect(isVmCrash(shutdown), isFalse);
      expect(isVmCrash(''), isFalse);
    });

    test(
      'isolates that are killed leave no file open',
      () async {
        io.ProcessResult result = await runProgram('''
import 'dart:io' as io;
import 'package:dox_io/poller.dart';
import 'package:dox_io/waker.dart';
$openFiles
void waker((SendPort, int) up) {
  up.\$1.send(0);
  Waker(Poller(), () {})..busy(true)..arm();
}
Future<void> client((SendPort, int) up) async {
  up.\$1.send(0);
  while (true) {
    try {
      await (await RawSocket.connect('127.0.0.1', up.\$2)).close();
    } on io.SocketException {
      // the peer closed it before macOS said that it is up
    }
  }
}
Future<void> server((SendPort, int) up) async {
  RawServerSocket server = await RawServerSocket.bind('127.0.0.1', 0);
  up.\$1.send(server.port);
  server.listen((RawSocket client) => client.close());
}
Future<void> binds((SendPort, int) up) async {
  up.\$1.send(0);
  while (true) {
    await (await RawServerSocket.bind('127.0.0.1', 0)).close();
  }
}
void main() async {
  io.ServerSocket peer = await io.ServerSocket.bind('127.0.0.1', 0);
  peer.listen((io.Socket socket) => socket.destroy());
  Future<void> kill(void Function((SendPort, int)) body, int micros) async {
    ReceivePort up = ReceivePort();
    ReceivePort end = ReceivePort();
    Isolate isolate = await Isolate.spawn(
      body,
      (up.sendPort, peer.port),
      onExit: end.sendPort,
    );
    int port = await up.first as int;
    Stopwatch time = Stopwatch()..start();
    while (time.elapsedMicroseconds < micros) {
      if (port == 0) continue;
      try {
        (await io.Socket.connect('127.0.0.1', port)).destroy();
      } on io.SocketException {
        break;
      }
    }
    isolate.kill(priority: Isolate.immediate);
    await end.first;
  }
  List<void Function((SendPort, int))> bodies =
      <void Function((SendPort, int))>[waker, client, server, binds];
  for (void Function((SendPort, int)) body in bodies) {
    await kill(body, 0);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    int before = openFiles();
    for (int i = 0; i < 100; i++) {
      await kill(body, i * (body == waker ? 25 : 50));
    }
    int left = 1;
    for (int i = 0; i < 50 && left > 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      left = openFiles() - before;
    }
    print(left);
  }
  io.exit(0);
}
''', kills: true);
        expect(result.stderr, '');
        expect(result.stdout, '0\n0\n0\n0\n');
      },
      testOn: '!windows',
      timeout: killLimit,
    );

    // Guards the step of a server socket from the table to its finalizer and
    // back: at each point of it, the socket closes, and closes only one time.
    test('a socket between two owners closes one time', () async {
      await expectOk('''
import 'dart:ffi';
import 'dart:io' as io;
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/open_fds.dart';
final class Owner implements Finalizable {}
Owner? owner;
void body((SendPort, int) to) {
  int fd = c.socket(c.afInet);
  OpenFds.hand(fd);
  if (to.\$2 > 0) {
    c.nativeCloser.attach(owner = Owner(), c.token(fd), detach: owner);
  }
  if (to.\$2 > 1) {
    c.nativeCloser.detach(owner!);
  }
  Isolate.exit(to.\$1, fd);
}
Future<void> main() async {
  for (int step = 0; step < 3; step++) {
    ReceivePort port = ReceivePort();
    ReceivePort end = ReceivePort();
    await Isolate.spawn(body, (port.sendPort, step), onExit: end.sendPort);
    int fd = await port.first as int;
    await end.first;
    if (step == 1) {
      // the finalizer closed it: another file gets the number and keeps it
      if (c.fcntl(0, 0, fd) != fd) print('open after the exit');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (c.fcntl(fd, 1, 0) < 0) print('closed two times');
      continue;
    }
    for (int i = 0; i < 100 && c.fcntl(fd, 1, 0) >= 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    if (c.fcntl(fd, 1, 0) >= 0) print('open after step \$step');
  }
  print('ok');
  io.exit(0);
}
''');
    }, testOn: '!windows');

    test('a helper that stops while a child process has its files', () async {
      await expectOk('''
import 'dart:io' as io;
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/open_fds.dart';
Set<int> open() => <int>{
  for (int fd = 0; fd < 256; fd++)
    if (c.fcntl(fd, 1, 0) >= 0) fd,
};
Future<void> main() async {
  Set<int> before = open();
  OpenFds.guard();
  await Future<void>.delayed(const Duration(milliseconds: 200));
  List<int> files = open().difference(before).toList();
  List<int> copies = <int>[for (int file in files) c.fcntl(file, 0, 0)];
  // it stops after 2 seconds with no work
  Set<int> left = files.toSet();
  for (int i = 0; i < 80 && left.isNotEmpty; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    left = open().difference(before)..removeAll(copies);
  }
  print(left.isEmpty && copies.length == 3 ? 'ok' : 'left \$left');
  io.exit(0);
}
''');
    }, testOn: '!windows');

    // Linux writes the two numbers before it makes the sockets, which can fail.
    // A library before libc does the same here.
    test('a socket pair that fails closes no file of others', () async {
      String? library = await buildPreload('''
#include <errno.h>
#include <unistd.h>
int socketpair(int family, int type, int protocol, int ends[2]) {
  ends[0] = dup(0);
  ends[1] = dup(0);
  close(ends[0]);
  close(ends[1]);
  errno = ENFILE;
  return -1;
}
''');
      if (library == null) return;
      io.ProcessResult result = await runProgram('''
import 'dart:io' as io;
import 'package:dox_io/open_fds.dart';
Future<void> main() async {
  int failed = 0;
  int closed = 0;
  for (int round = 0; round < 20; round++) {
    try {
      OpenFds.guard();
    } on io.SocketException {
      failed++;
    }
    // these get the two numbers
    List<io.RandomAccessFile> files = <io.RandomAccessFile>[
      for (int i = 0; i < 4; i++)
        io.File(io.Platform.resolvedExecutable).openSync(),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 20));
    for (io.RandomAccessFile file in files) {
      try {
        file.readByteSync();
        file.closeSync();
      } on io.FileSystemException {
        closed++;
      }
    }
  }
  print('failed \$failed, closed \$closed');
  io.exit(0);
}
''', preload: library);
      expect(result.stdout, 'failed 20, closed 0\n');
    }, testOn: 'linux');

    test(
      'a killed isolate whose files a child process has',
      () async {
        await expectOk('''
import 'dart:io' as io;
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/open_fds.dart';
Future<void> body(SendPort to) async {
  OpenFds.guard();
  await Future<void>.delayed(const Duration(milliseconds: 200));
  to.send(c.socket(c.afInet));
  // it stays
  await ReceivePort().first;
}
Set<int> open() => <int>{
  for (int fd = 0; fd < 256; fd++)
    if (c.fcntl(fd, 1, 0) >= 0) fd,
};
Future<void> main() async {
  ReceivePort port = ReceivePort();
  Set<int> before = open();
  Isolate isolate = await Isolate.spawn(body, port.sendPort);
  int fd = await port.first as int;
  // like a child: the end of the socket that stops the helper never comes
  List<int> files = open().difference(before).toList()..remove(fd);
  List<int> copies = <int>[for (int file in files) c.fcntl(file, 0, 0)];
  isolate.kill(priority: Isolate.immediate);
  Set<int> left = <int>{};
  for (int i = 0; i < 200; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    left = open().difference(before)..removeAll(copies);
    if (left.isEmpty) break;
  }
  print(left.isEmpty && copies.length >= 3 ? 'ok' : 'left \$left');
  io.exit(0);
}
''', kills: true);
      },
      testOn: '!windows',
      timeout: killLimit,
    );

    // A hosts file with two lines for `localhost` does this. When the isolate
    // was busy, the server got a second client that left at once.
    test(
      'an address that the lookup gives two times gets one connect',
      () async {
        String? library = await buildPreload('''
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <netdb.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
// each address two times, in the memory that freeaddrinfo expects
int getaddrinfo(const char *host, const char *service,
                const struct addrinfo *hints, struct addrinfo **list) {
  int (*next)(const char *, const char *, const struct addrinfo *,
              struct addrinfo **) = dlsym(RTLD_NEXT, "getaddrinfo");
  int result = next(host, service, hints, list);
  if (result != 0) return result;
  struct addrinfo *copy = calloc(1, sizeof(*copy) + (*list)->ai_addrlen);
  *copy = **list;
  copy->ai_canonname = NULL;
  copy->ai_addr = (struct sockaddr *)(copy + 1);
  memcpy(copy->ai_addr, (*list)->ai_addr, copy->ai_addrlen);
  (*list)->ai_next = copy;
  return 0;
}
int connect(int fd, const struct sockaddr *address, socklen_t size) {
  if (address->sa_family == AF_INET && write(1, "connect ", 8) < 0) abort();
  errno = ECONNREFUSED;
  return -1;
}
''');
        if (library == null) return;
        io.ProcessResult result = await runProgram('''
Future<void> main() async {
  List<InternetAddress> found = await InternetAddress.lookup(
    'localhost',
    type: InternetAddressType.IPv4,
  );
  print(found.length > 1);
  try {
    await Socket.connect('localhost', 9);
  } on SocketException {
    print('failed');
  }
}
''', preload: library);
        expect(result.stderr, '');
        // one connect: the package does each failed call two times
        expect(result.stdout, 'true\nconnect connect failed\n');
      },
      testOn: 'linux',
    );

    // The VM looks up a symbol at its first call, and that can change errno.
    // A library before libc does it here at each lookup.
    test(
      'the first error of a process is the right one',
      () async {
        String? library = await buildPreload('''
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stddef.h>
#include <sys/socket.h>
typedef void *(*Lookup)(void *, const char *);
void *dlsym(void *library, const char *name) {
  static Lookup next;
  static const char *const versions[] = {"GLIBC_2.34", "GLIBC_2.17",
                                         "GLIBC_2.2.5"};
  for (int i = 0; next == NULL && i < 3; i++) {
    next = (Lookup)dlvsym(RTLD_NEXT, "dlsym", versions[i]);
  }
  void *symbol = next(library, name);
  errno = EINVAL;
  return symbol;
}
static void *real(const char *name) {
  void *symbol = dlvsym(RTLD_NEXT, name, "GLIBC_2.17");
  return symbol != NULL ? symbol : dlvsym(RTLD_NEXT, name, "GLIBC_2.2.5");
}
// as Windows: a call that fails can change the length
int getsockopt(int fd, int level, int name, void *value, socklen_t *length) {
  if (*length == 0) {
    errno = EFAULT;
    return -1;
  }
  int (*next)(int, int, int, void *, socklen_t *) = real("getsockopt");
  int result = next(fd, level, name, value, length);
  if (result != 0) *length = 0;
  return result;
}
int getsockname(int fd, struct sockaddr *address, socklen_t *length) {
  if (*length == 0) {
    errno = EFAULT;
    return -1;
  }
  int (*next)(int, struct sockaddr *, socklen_t *) = real("getsockname");
  int result = next(fd, address, length);
  if (result != 0) *length = 0;
  return result;
}
// a system with no IPv6
int socket(int family, int type, int protocol) {
  if (family == AF_INET6) {
    errno = EAFNOSUPPORT;
    return -1;
  }
  int (*next)(int, int, int) = real("socket");
  return next(family, type, protocol);
}
''');
        if (library == null) return;
        // Each call is the first one of its process. 24 is EMFILE, 9 is EBADF, 97
        // is EAFNOSUPPORT. The first ones have no file left.
        const int full = 5;
        List<(String, int)> calls = <(String, int)>[
          ('thrown(Poller.new)', 24),
          ('c.socketPair(ints, ints + 2)', 24),
          ('of(c.socket(c.afInet))', 24),
          ('of(c.accept(server, address, size))', 24),
          ("c.openFile('/etc/hosts') == null ? c.openFileError : 0", 24),
          ('of(c.socket(c.afInet6))', 97),
          ("thrown(() => Socket.connect('::1', 9))", 97),
          ("thrown(() => ServerSocket.bind('::1', 0))", 97),
          ('c.bindTo(-1, address)', 9),
          ('c.listenOn(-1, 1)', 9),
          ('c.setOption(-1, 1, 1, value)', 9),
          ('c.getOption(-1, 1, 1, value)', 9),
          ('c.connectTo(-1, address)', 9),
          ('of(c.getsockname(-1, address, size))', 9),
          ('c.localName(-1) == null ? c.errno() : 0', 9),
          ('c.peerName(-1) == null ? c.errno() : 0', 9),
          ('of(c.pread(-1, value, 1, 0))', 9),
          ('of(c.accept(-1, address, size))', 9),
          ("c.openFile('/none') == null ? c.openFileError : -1", 0),
        ];
        for (int i = 0; i < calls.length; i++) {
          var (String call, int want) = calls[i];
          io.ProcessResult result = await runProgram(
            '''
import 'dart:ffi';
import 'dart:io' as io;
import 'dart:typed_data';
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/poller.dart';
import 'package:ffi/ffi.dart';
int of(int result) => result < 0 ? c.errno() : 0;
Future<int> thrown(Object? Function() open) async {
  try {
    await open();
    return 0;
  } on io.SocketException catch (error) {
    return error.osError!.errorCode;
  }
}
Future<void> main() async {
  Uint8List address = Uint8List(128)..[0] = 2;
  Uint8List value = Uint8List(4);
  Uint32List size = Uint32List(1)..[0] = 16;
  Pointer<Int32> ints = calloc<Int32>(3);
  int server = c.socket(c.afInet);
  c.bind(server, address, 16);
  c.listen(server, 5);
  c.getsockname(server, address, size);
  await io.Socket.connect('127.0.0.1', address[2] << 8 | address[3]);
  size[0] = 128;
  List<int> held = <int>[];
  if (${i < full}) {
    for (int fd; (fd = c.fcntl(0, 0, 0)) >= 0;) held.add(fd);
  }
  int error = await ($call);
  held.forEach(c.close);
  print(error);
  io.exit(0);
}
''',
            files: 200,
            preload: library,
          );
          expect('${result.stdout}${result.stderr}', '$want\n', reason: call);
        }
      },
      testOn: 'linux',
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('a failure that is a normal answer costs one call', () async {
      String? library = await buildPreload('''
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
static void say(const char *text) {
  if (write(1, text, 1) < 0) abort();
}
int open(const char *path, int flags, ...) {
  va_list list;
  va_start(list, flags);
  int mode = va_arg(list, int);
  va_end(list);
  if (strncmp(path, "/none", 5) == 0) say("o");
  int (*next)(const char *, int, ...) = dlsym(RTLD_NEXT, "open");
  return next(path, flags, mode);
}
int getsockname(int fd, struct sockaddr *address, socklen_t *size) {
  if (fd == 60000) say("n");
  int (*next)(int, struct sockaddr *, socklen_t *) =
      dlsym(RTLD_NEXT, "getsockname");
  return next(fd, address, size);
}
''');
      if (library == null) return;
      io.ProcessResult result = await runProgram('''
import 'dart:io' as io;
import 'dart:typed_data';
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/listener.dart';
void main() {
  for (int i = 0; i < 3; i++) {
    if (c.openFile('/none\$i') != null || c.openFileError != 0) print('bad');
    io.stdout.writeCharCode(32);
  }
  if (hasListener(Uint8List(16)..[0] = 2)) print('bad');
}
''', preload: library);
      expect(result.stderr, '');
      // only the first failed open of the isolate is checked with a second one
      List<int> letters = '${result.stdout}'.codeUnits.toList()..sort();
      expect(String.fromCharCodes(letters).trim(), 'noooo');
    }, testOn: 'linux');

    test('with no file left, the error says it and nothing leaks', () async {
      io.ProcessResult result = await runProgram('''
import 'dart:io' as io;
import 'package:dox_io/poller.dart';
import 'package:dox_io/waker.dart';
$openFiles
Future<void> main() async {
  await Future<void>.delayed(const Duration(milliseconds: 100));
  // for each count of free files: the pipe, then the pollers do not fit
  for (int free = 0; free < 4; free++) {
    List<int> held = <int>[];
    for (int fd; (fd = c.fcntl(0, 0, 0)) >= 0;) held.add(fd);
    for (int i = 0; i < free; i++) c.close(held.removeLast());
    int before = openFiles();
    for (Future<Object?> Function() open in <Future<Object?> Function()>[
      () async => Poller(),
      Waker.hold,
      () => RawServerSocket.bind('127.0.0.1', 0),
      () => RawSocket.connect('127.0.0.1', 9),
    ]) {
      if (free > 0 && open != Waker.hold) continue;
      try {
        await open().timeout(const Duration(seconds: 5));
        Waker.release();
        print('open');
      } on io.SocketException catch (error) {
        print(error.osError!.errorCode == c.eMFile);
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    print(openFiles() - before);
    held.forEach(c.close);
  }
  io.exit(0);
}
''', files: 200);
      expect(result.stderr, '');
      expect(
        result.stdout,
        // the pipe and the outer poller are 3 files
        '${'true\n' * 4}0\n${'true\n0\n' * 2}open\n3\n',
      );
    }, testOn: '!windows');

    test('with no file left, the accept waits and then goes on', () async {
      io.ProcessResult result = await runProgram('''
import 'dart:io' as io;
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/src/socket_loop.dart';
Future<void> main() async {
  ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
  int count = 0;
  StreamSubscription<Socket> clients = server.listen((Socket s) => count++);
  await Future<void>.delayed(const Duration(milliseconds: 100));
  clients.pause();
  for (int i = 0; i < 3; i++) {
    await io.Socket.connect('127.0.0.1', server.port);
  }
  List<int> held = <int>[];
  for (int fd; (fd = c.fcntl(0, 0, 0)) >= 0;) held.add(fd);
  clients.resume();
  int turns = SocketLoop.current.turns;
  await Future<void>.delayed(const Duration(seconds: 1));
  print('turns \${SocketLoop.current.turns - turns < 50} \$count');
  held.forEach(c.close);
  await Future<void>.delayed(const Duration(milliseconds: 500));
  // macOS drops the clients that it can not give
  await io.Socket.connect('127.0.0.1', server.port);
  await Future<void>.delayed(const Duration(milliseconds: 200));
  print('clients \${count == (io.Platform.isMacOS ? 1 : 4)}');
  io.exit(0);
}
''', files: 200);
      expect(result.stderr, '');
      expect(result.stdout, 'turns true 0\nclients true\n');
    }, testOn: '!windows');

    test('a shared port takes clients in each isolate', () async {
      ServerSocket first = await ServerSocket.bind(
        '127.0.0.1',
        0,
        shared: true,
      );
      ReceivePort names = ReceivePort();
      Stream<Object?> messages = names.asBroadcastStream();
      List<Isolate> isolates = <Isolate>[];
      for (int i = 0; i < 3; i++) {
        Future<Object?> ready = messages.first;
        isolates.add(
          await Isolate.spawn(_serveShared, (first.port, i, names.sendPort)),
        );
        await ready;
      }
      // the first server leaves: the others keep the port
      await first.close();
      Set<String> seen = <String>{};
      for (int i = 0; i < 300 && seen.length < 3; i++) {
        List<Socket> sockets = await Future.wait(<Future<Socket>>[
          for (int k = 0; k < 8; k++) Socket.connect('127.0.0.1', first.port),
        ]);
        for (Socket socket in sockets) {
          seen.add(await utf8.decodeStream(socket));
          socket.destroy();
        }
      }
      expect(seen, <String>{'0', '1', '2'});
      // one dies: the port goes on
      isolates.removeLast().kill(priority: Isolate.immediate);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      for (int i = 0; i < 30; i++) {
        Socket socket = await Socket.connect('127.0.0.1', first.port);
        expect(await utf8.decodeStream(socket), isIn(<String>['0', '1']));
        socket.destroy();
      }
      for (Isolate isolate in isolates) {
        isolate.kill(priority: Isolate.immediate);
      }
      names.close();
    });

    test('a program ends when its last socket is closed', () async {
      io.ProcessResult result = await runProgram('''
Future<void> main() async {
  ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
  Future<Socket> accepted = server.first;
  Socket client = await Socket.connect('127.0.0.1', server.port);
  Socket other = await accepted;
  client.destroy();
  other.destroy();
  print('end');
}
''');
      expect(result.stderr, '');
      expect(result.stdout, contains('end'));
      expect(result.exitCode, 0);
    });

    test('a program lives while a socket is open', () async {
      io.ProcessResult result = await runProgram('''
Future<void> main() async {
  ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
  server.listen((Socket socket) {
    print('client');
    socket.destroy();
    server.close();
  });
  Isolate.spawn(connectLater, server.port);
}
Future<void> connectLater(int port) async {
  await Future<void>.delayed(const Duration(milliseconds: 500));
  (await Socket.connect('127.0.0.1', port)).destroy();
}
''');
      expect(result.stderr, '');
      expect(result.stdout, contains('client'));
      expect(result.exitCode, 0);
    });
  });
}

/// The next close of [socket] sends a reset.
void _resetAtClose(io.RawSocket socket) => socket.setRawOption(
  io.RawSocketOption(
    io.RawSocketOption.levelSocket,
    io.Platform.isMacOS ? 0x80 : 13, // SO_LINGER
    Uint8List.sublistView(Int32List.fromList(<int>[1, 0])),
  ),
);

Future<int> _turnsIn(Duration time) async {
  int turns = SocketLoop.current.turns;
  await Future<void>.delayed(time);
  return SocketLoop.current.turns - turns;
}

Future<void> _serveShared((int, int, SendPort) args) async {
  ServerSocket server = await ServerSocket.bind(
    '127.0.0.1',
    args.$1,
    shared: true,
  );
  server.listen((Socket socket) {
    socket
      ..write('${args.$2}')
      ..close();
  });
  args.$3.send('ready');
}
