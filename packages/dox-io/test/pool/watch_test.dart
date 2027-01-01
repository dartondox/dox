import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_io/pool.dart';
import 'package:test/test.dart';

import 'fake_driver.dart';

/// What came to a port, in its order.
final class Inbox {
  Inbox() {
    _port.listen(_add);
    addTearDown(_port.close);
  }

  final ReceivePort _port = ReceivePort();
  final List<Object?> got = <Object?>[];

  void _add(Object? message) => got.add(message);

  SendPort get to => _port.sendPort;
}

Future<void> until(bool Function() isSo) async {
  Stopwatch time = Stopwatch()..start();
  while (!isSo() && time.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(isSo(), isTrue);
}

/// Enough for a few messages between isolates.
Future<void> settle() =>
    Future<void>.delayed(const Duration(milliseconds: 150));

void main() {
  /// what the watch posts: its starts and its stops
  late Inbox life;
  late String key;

  setUp(() {
    life = Inbox();
    key = 'watch ${numberOf(life.to)}';
  });

  FakeListener open([String? other]) {
    FakeListener listener = FakeListener();
    engine.openWatch(other ?? key, listener);
    addTearDown(listener.close);
    return listener;
  }

  /// Another isolate with the watch of [which], a key or a handle.
  Future<(Isolate, Inbox)> child(
    Object which, {
    bool group = false,
    String? line,
  }) async {
    Inbox inbox = Inbox();
    List<Object> args = <Object>[which, inbox.to, ?line];
    Isolate isolate = group
        ? await spawnGroup('watchThere(m);', args)
        : await Isolate.spawn(watchThere, args);
    addTearDown(() => isolate.kill(priority: Isolate.immediate));
    return (isolate, inbox);
  }

  test('one watch for all opens of a key, until the last close', () async {
    FakeListener a = open();
    FakeListener b = open();
    FakeListener other = open('other ${numberOf(life.to)}');
    var (Isolate _, Inbox c) = await child(key, line: 'say hello');
    await until(() => c.got.isNotEmpty && b.got.isNotEmpty);
    expect(c.got, <String>['hello']);
    expect(a.got, <String>['hello']);
    expect(b.got, <String>['hello']);
    expect(other.got, isEmpty);
    expect(life.got, <String>['start', 'start']);
    other.close();
    a
      ..close()
      ..close();
    expect(a.isOpen, isFalse);
    b.say('say more');
    await until(() => c.got.length == 2);
    expect(a.got, hasLength(1));
    b.close();
    await settle();
    expect(life.got, <String>['start', 'start', 'stop'], reason: 'the other');
  });

  test('a close of the last open ends it for those that joined', () async {
    FakeListener own = FakeListener();
    int handle = engine.openWatch(key, own);
    var (Isolate _, Inbox joined) = await child(handle, line: 'say hi');
    await until(() => joined.got.isNotEmpty);
    own.close();
    await until(() => joined.got.length == 2);
    expect(joined.got, <String>['hi', 'ended: null']);
    await until(() => life.got.length == 2);
    expect(life.got, <String>['start', 'stop']);
    expect(own.got, <String>['hi']);
    // it is not there any more
    FakeListener late = FakeListener();
    engine.joinWatch(handle, late);
    await until(() => late.got.isNotEmpty);
    expect(late.got, <String>['ended: null']);
    expect(late.isOpen, isFalse);
  });

  test('a close of one that joined is only for itself', () async {
    FakeListener own = FakeListener();
    addTearDown(own.close);
    int handle = engine.openWatch(key, own);
    FakeListener joined = FakeListener();
    engine.joinWatch(handle, joined);
    joined.close();
    own.say('say on');
    await until(() => own.got.isNotEmpty);
    expect(joined.got, isEmpty);
  });

  for (bool group in <bool>[false, true]) {
    test('a kill of the isolate that opened it, own group: $group', () async {
      var (Isolate opener, Inbox first) = await child(
        key,
        group: group,
        line: 'say first',
      );
      await until(() => first.got.isNotEmpty);
      // the same key has the same handle
      FakeListener mine = FakeListener();
      int handle = engine.openWatch(key, mine);
      var (Isolate user, Inbox joined) = await child(handle, group: !group);
      await until(() => joined.got.isNotEmpty && mine.got.isNotEmpty);
      expect(joined.got, <String>['first'], reason: 'the last value');
      opener.kill(priority: Isolate.immediate);
      await settle();
      // the open of the dead one counts for those that are left
      mine
        ..say('say alive')
        ..close();
      await until(() => joined.got.length == 2);
      await settle();
      expect(joined.got, <String>['first', 'alive']);
      expect(life.got, <String>['start']);
      user.kill(priority: Isolate.immediate);
      await until(() => life.got.length == 2);
      expect(life.got, <String>['start', 'stop']);
    });
  }

  test('a start that publishes, and the next one', () async {
    String key = 'first ${numberOf(life.to)}';
    FakeListener a = open(key);
    await until(() => a.got.isNotEmpty);
    FakeListener b = open(key);
    await until(() => b.got.isNotEmpty);
    expect(a.got, <String>['first']);
    expect(b.got, <String>['first']);
    a.close();
    b.close();
    await until(() => life.got.length == 2);
    // the same key again is a new watch, with no old value
    FakeListener c = open(key);
    await until(() => c.got.isNotEmpty);
    expect(life.got, <String>['start', 'stop', 'start']);
  });

  for (String line in <String>['throw', 'later']) {
    test('an error ends only its watch: $line', () async {
      LineSource source = await LineSource.start();
      FakeListener other = open('other ${numberOf(life.to)}');
      FakeListener a = open('throws ${numberOf(life.to)}');
      var (Isolate _, Inbox b) = await child('throws ${numberOf(life.to)}');
      a.say('connect ${FakeSettings(source.port).key}');
      await until(() => a.got.contains('connected') && b.got.isNotEmpty);
      a.say(line);
      await until(() => a.got.last.startsWith('ended'));
      await until(() => b.got.last == a.got.last);
      expect(a.got.last, 'ended: thrown${line == 'later' ? ' later' : ''}');
      // its stop runs, and an error there hurts nobody
      await until(() => life.got.contains('stop') && source.left == 1);
      // the isolate can open it again
      FakeListener again = open('throws ${numberOf(life.to)}')..say('say new');
      other.say('say other');
      await until(() => again.got.isNotEmpty && other.got.isNotEmpty);
      expect(again.got, <String>['new']);
      // and the keeper still serves pools
      int handle = engine.open(FakeSettings(source.port));
      Pool pool = engine.find(handle);
      FakeRequest request = FakeRequest(PoolRequest.isQuery, 'q');
      engine.query(pool, request, const <Object?>[], 0);
      expect(await request.done, startsWith('q'));
      engine.close(handle, pool);
    });
  }

  test('a driver that can not make the watch', () async {
    FakeListener a = open('bad');
    await until(() => a.got.isNotEmpty);
    expect(a.got, <String>['ended: no watch']);
    expect(a.isOpen, isFalse);
    a.say('nothing');
  });

  for (bool tls in <bool>[false, true]) {
    test('a watch with a socket, TLS: $tls', () async {
      LineSource source = await LineSource.start(tls: tls);
      String settings = FakeSettings(
        source.port,
        host: tls ? 'localhost' : '127.0.0.1',
        usesTls: tls,
      ).key;
      var (Isolate opener, Inbox _) = await child(
        key,
        line: 'connect $settings',
      );
      FakeListener a = open();
      await until(() => a.got.contains('server: hello'));
      a.say('send ping');
      await until(() => a.got.contains('server: ping'));
      // the keeper waits, and the isolate that opened it is gone
      opener.kill(priority: Isolate.immediate);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      source.say('news');
      await until(() => a.got.contains('server: news'));
      source.say('bad');
      await until(() => a.got.last == 'ended: bad line');
      await until(() => source.left == 1);
    });
  }

  test('the errors of a connect', () async {
    LineSource plain = await LineSource.start();
    LineSource silent = await LineSource.start(answers: false);
    LineSource self = await LineSource.start(tls: true, certificate: 'self');
    FakeListener a = open();
    Future<String> attempt(FakeSettings settings) async {
      int before = a.got.length;
      a.say('try ${settings.key}');
      await until(() => a.got.length > before);
      return a.got.last;
    }

    ServerSocket closed = await ServerSocket.bind('127.0.0.1', 0);
    int port = closed.port;
    await closed.close();
    expect(await attempt(FakeSettings(port)), startsWith('connect: '));
    FakeSettings tls(int port) =>
        FakeSettings(port, host: 'localhost', usesTls: true);
    expect(await attempt(tls(plain.port)), startsWith('TLS: '));
    // no trust in this one
    expect(await attempt(tls(self.port)), startsWith('TLS: '));
    // it never answers the handshake
    expect(await attempt(tls(silent.port)), 'TLS: connection timed out');
    await until(() => silent.left == 1);
    expect(a.isOpen, isTrue);
  });

  test('a watch that ends during its connect leaves no socket', () async {
    LineSource silent = await LineSource.start(answers: false);
    FakeListener a = open();
    a.say(
      'try ${FakeSettings(silent.port, host: 'localhost', usesTls: true).key}',
    );
    await until(() => silent.count == 1);
    a.close();
    await until(() => silent.left == 1);
  });

  test('the process ends while a watch has a socket', () async {
    Stopwatch time = Stopwatch();
    Process process = await Process.start(Platform.resolvedExecutable, <String>[
      // no `run`: that builds the library again, under the other tests
      'test/pool/watch_app.dart',
    ]);
    addTearDown(process.kill);
    process.stderr.drain<void>().ignore();
    await for (String line
        in process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (line.endsWith('ok')) time.start();
    }
    expect(await process.exitCode, 0);
    expect(time.isRunning, isTrue);
    expect(time.elapsed, lessThan(const Duration(seconds: 3)));
  }, timeout: const Timeout(Duration(minutes: 2)));
}

/// Says `hello`, and then the same lines as its clients. With no [answers] it
/// only reads.
final class LineSource {
  LineSource._(this._server, this._answers);

  final ServerSocket _server;
  final bool _answers;
  final List<Socket> _clients = <Socket>[];
  int count = 0;
  int left = 0;

  int get port => _server.port;

  static Future<LineSource> start({
    bool tls = false,
    bool answers = true,
    String certificate = 'server',
  }) async {
    LineSource source = LineSource._(
      await ServerSocket.bind('127.0.0.1', 0),
      answers,
    );
    SecurityContext identity = SecurityContext()
      ..useCertificateChain('test/tls/$certificate.pem')
      ..usePrivateKey('test/tls/$certificate.key');
    source._server.listen((Socket client) async {
      try {
        await source._serve(
          tls ? await SecureSocket.secureServer(client, identity) : client,
        );
      } on IOException {
        // the client left
      }
    });
    addTearDown(source._server.close);
    return source;
  }

  void say(String line) {
    for (Socket client in _clients) {
      client.write('$line\n');
    }
  }

  Future<void> _serve(Socket client) async {
    count++;
    client.done.ignore();
    _clients.add(client);
    if (_answers) client.write('hello\n');
    try {
      await for (List<int> bytes in client) {
        if (_answers) client.add(bytes);
      }
    } finally {
      left++;
      _clients.remove(client);
      client.destroy();
    }
  }
}
