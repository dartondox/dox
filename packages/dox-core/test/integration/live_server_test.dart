import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/live_hold.dart';
import 'package:dox_core/isolate/live_server.dart';
import 'package:test/test.dart';

/// how the next `main()` starts. The app reads it from a file, like code
/// that a hot reload changed.
late File _version;

/// the providers write one folder here for each `setup` and `shutdown`: two
/// isolates that add a line to one file at the same time can lose a line
late Directory _log;

late int _port;

/// a static that is made once, like most config
final int madeAt = DateTime.now().microsecondsSinceEpoch;

class LiveProvider extends DoxProvider {
  LiveProvider(this.log);

  final String log;

  void _write(String what) {
    Directory(log).createTempSync('$what-');
  }

  @override
  Future<void> setup() async => _write('setup');

  @override
  Future<void> shutdown() async => _write('shutdown');
}

class LiveRouter extends Router {
  LiveRouter(this.version);

  final String version;

  @override
  void register() {
    Route.get('/version', (DoxRequest req) => '$version $madeAt');
    Route.get('/slow', (DoxRequest req) async {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      return version;
    });
    Route.get('/events', (DoxRequest req) {
      req.httpRequest.response.bufferOutput = false;
      return Stream<List<int>>.periodic(
        const Duration(milliseconds: 100),
        (int i) => utf8.encode('data: $i\n\n'),
      );
    });
    Route.get('/headers', (DoxRequest req) {
      return '$version ${req.header('transfer-encoding')}';
    });
    Route.get('/body', (DoxRequest req) async {
      return '$version ${await utf8.decodeStream(req.httpRequest)}';
    });
    Route.post('/echo', (DoxRequest req) {
      return DoxResponse('$version ${req.input('text')} ${req.input('q')}')
          .statusCode(201)
          .header('x-in', '${req.header('x-in')}');
    });
    Route.websocket('ws', (WebSocket socket, DoxRequest req) {
      socket.listen(socket.add);
    });
    // no controller parameter has this type: the start fails
    if (version == 'broken') Route.get('/broken', (Stopwatch watch) => '');
  }
}

/// `main()` of an app. [args]: the port, the version file, the log folder and
/// if each isolate runs `main()`.
Future<void> appMain(List<String> args) async {
  String version = File(args[1]).readAsStringSync();
  if (version == 'no server') return;
  if (version == 'hangs') await Future<void>.delayed(const Duration(days: 1));
  if (version == 'one, slow') {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  LiveServer.drainLimit = const Duration(seconds: 1);
  // like `dox serve`. Only with `groups`, all isolates run this function
  LiveHold.enabled = args[3] == 'groups';
  LiveHold.limit = Duration(seconds: version == 'one, short' ? 2 : 20);
  Dox().initialize(
    AppConfig(
      appKey: 'live-server-test-key-32-chars-00',
      serverPort: int.parse(args[0]),
      host: '127.0.0.1',
      totalIsolate: 2,
      flags: CoreFlags(isolateGroups: args[3] == 'groups'),
      routers: <Router>[LiveRouter(version)],
      providers: <DoxProvider>[LiveProvider(args[2])],
    ),
  );
  await Dox().startServer();
}

Future<String> _get(String path) async {
  HttpClient client = HttpClient();
  try {
    HttpClientRequest request = await client.get('127.0.0.1', _port, path);
    HttpClientResponse response = await request.close();
    return await response.transform(systemEncoding.decoder).join();
  } finally {
    client.close();
  }
}

/// the versions of 40 answers
Future<Set<String>> _versions() async {
  return <String>{
    for (int i = 0; i < 40; i++) (await _get('/version')).split(' ').first,
  };
}

int _count(String what) {
  return _log
      .listSync()
      .where((FileSystemEntity e) => e.path.contains('/$what-'))
      .length;
}

/// waits until [setups] isolates started: a run serves when its first
/// isolate does, the second one can come a bit later
Future<void> _started(int setups) async {
  for (int i = 0; i < 100 && _count('setup') < setups; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(_count('setup'), setups);
  // from setup() to a server that can stop
  await Future<void>.delayed(const Duration(milliseconds: 500));
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('dox_live_');
    _version = File('${dir.path}/version')..writeAsStringSync('one');
    _log = Directory('${dir.path}/log')..createSync();
    ServerSocket free = await ServerSocket.bind('127.0.0.1', 0);
    _port = free.port;
    await free.close();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  LiveServer server(String mode) {
    return LiveServer(appMain, <String>[
      '$_port',
      _version.path,
      _log.path,
      mode,
    ]);
  }

  for (String mode in <String>['one', 'groups']) {
    test('a new run takes over with new statics ($mode)', () async {
      LiveServer live = server(mode);
      addTearDown(live.stop);
      expect(await live.start(), isNull);
      await _started(2);
      expect(await _versions(), <String>{'one'});
      String madeBefore = (await _get('/version')).split(' ').last;

      // a request that is open when the new run takes over ends on the old
      Future<String> open = _get('/slow');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      _version.writeAsStringSync('two');
      expect(await live.start(), isNull);
      await live.stopOld();
      expect(await open, 'one');
      expect(await _versions(), <String>{'two'});
      expect((await _get('/version')).split(' ').last, isNot(madeBefore));

      // 2 isolates each: all of the first run shut down, once
      await _started(4);
      expect(_count('shutdown'), 2);

      await live.stop();
      expect(_count('shutdown'), 4);
      await expectLater(_get('/version'), throwsA(isA<SocketException>()));
    });
  }

  test('a run that does not start leaves the old one alone', () async {
    LiveServer live = server('one');
    addTearDown(live.stop);
    expect(await live.start(), isNull);

    _version.writeAsStringSync('broken');
    expect(await live.start(), contains('Stopwatch is not known'));
    expect(await _versions(), <String>{'one'});

    _version.writeAsStringSync('no server');
    expect(await live.start(), contains('the server did not start'));
    expect(await _versions(), <String>{'one'});

    // it starts for a long time: newer code replaces it
    _version.writeAsStringSync('hangs');
    Future<String?> hangs = live.start();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await _versions(), <String>{'one'});
    live.cancel();
    expect(await hangs, contains('newer code'));
    expect(await _versions(), <String>{'one'});

    _version.writeAsStringSync('two');
    expect(await live.start(), isNull);
    await live.stopOld();
    expect(await _versions(), <String>{'two'});
  });

  test('an open stream is cut, then the providers shut down', () async {
    LiveServer live = server('groups');
    addTearDown(live.stop);
    expect(await live.start(), isNull);
    await _started(2);
    Socket client = await Socket.connect('127.0.0.1', _port);
    Completer<void> first = Completer<void>();
    Completer<void> end = Completer<void>();
    client.listen(
      (List<int> bytes) {
        if (!utf8.decode(bytes).contains('data: ')) return;
        if (!first.isCompleted) first.complete();
      },
      onDone: end.complete,
      onError: (Object _) => end.complete(),
    );
    client.write('GET /events HTTP/1.1\r\nHost: x\r\n\r\n');
    await first.future;

    _version.writeAsStringSync('two');
    expect(await live.start(), isNull);
    await _started(4);
    Stopwatch watch = Stopwatch()..start();
    await live.stopOld();
    // `drainLimit` of appMain, and not the 8 seconds of the config
    expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
    expect(_count('shutdown'), 2);
    await end.future.timeout(const Duration(seconds: 1));
    client.destroy();
  });

  test('a request after hold() waits for the new code', () async {
    LiveServer live = server('groups');
    addTearDown(live.stop);
    expect(await live.start(), isNull);
    await _started(2);
    live.hold();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    int answered = 0;
    // more than one connection, so both isolates get some
    List<Future<String>> open = <Future<String>>[
      for (int i = 0; i < 20; i++)
        _get('/version').whenComplete(() => answered++),
    ];
    HttpClient client = HttpClient();
    addTearDown(client.close);
    HttpClientRequest post = await client.post('127.0.0.1', _port, '/echo?q=é');
    post.headers
      ..contentType = ContentType.json
      ..set('x-in', 'kept');
    post.write(jsonEncode(<String, Object?>{'text': 'x' * 100000}));
    Future<HttpClientResponse> posted = post.close();
    Future<String> headers = _get('/headers');
    // rare, but valid: a GET with a body, and no length
    HttpClientRequest get = await client.get('127.0.0.1', _port, '/body');
    get
      ..contentLength = -1
      ..write('text');
    Future<HttpClientResponse> got = get.close();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(answered, 0);

    _version.writeAsStringSync('two');
    expect(await live.start(), isNull);
    await live.stopOld();
    for (String answer in await Future.wait(open)) {
      expect(answer, startsWith('two '));
    }
    expect(await headers, 'two null');
    expect(await (await got).transform(utf8.decoder).join(), 'two text');
    HttpClientResponse answer = await posted;
    expect(answer.statusCode, 201);
    expect(answer.headers.value('x-in'), 'kept');
    expect(
      await answer.transform(utf8.decoder).join(),
      'two ${'x' * 100000} é',
    );
  });

  test('the old code answers after release(), or after the limit', () async {
    _version.writeAsStringSync('one, short');
    LiveServer live = server('groups');
    addTearDown(live.stop);
    expect(await live.start(), isNull);
    await _started(2);
    for (bool release in <bool>[true, false]) {
      live.hold();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      Stopwatch watch = Stopwatch()..start();
      bool answered = false;
      Future<String> open = _get('/version').whenComplete(() {
        answered = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(answered, isFalse);
      // a second save does not make the limit of this request longer
      if (!release) live.hold();
      if (release) live.release();
      expect(await open, startsWith('one, short '));
      // the limit is 2 seconds
      expect(
        watch.elapsedMilliseconds,
        release ? lessThan(1000) : greaterThan(1000),
      );
    }
  });

  test('cancel() also counts while a start waits for the old run', () async {
    LiveServer live = server('one');
    addTearDown(live.stop);
    expect(await live.start(), isNull);
    await _started(2);
    Future<String> open = _get('/slow');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _version.writeAsStringSync('two');
    expect(await live.start(), isNull);
    _version.writeAsStringSync('three');
    Future<String?> next = live.start();
    live.cancel();
    expect(await next, contains('newer code'));
    expect(await _versions(), <String>{'two'});
    expect(await open, 'one');
  });

  test('cancelNext() leaves the first start alone', () async {
    _version.writeAsStringSync('one, slow');
    LiveServer live = server('one');
    addTearDown(live.stop);
    Future<String?> first = live.startFirst();
    Future<String?> next = live.startNext();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    live.cancelNext();
    expect(await first, isNull);
    expect(await next, contains('newer code'));
    expect(await _versions(), <String>{'one,'});
    _version.writeAsStringSync('two');
    expect(await live.startNext(), isNull);
    await live.stopOld();
    expect(await _versions(), <String>{'two'});
  });

  test('a stop waits for the old run that still ends its requests', () async {
    LiveServer live = server('one');
    addTearDown(live.stop);
    expect(await live.start(), isNull);
    await _started(2);
    Future<String> open = _get('/slow');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _version.writeAsStringSync('two');
    expect(await live.start(), isNull);
    await _started(4);
    // `/slow` can be over by now: one more, on a connection of the old run
    unawaited(live.stopOld());
    await live.stop();
    expect(await open, 'one');
    expect(_count('shutdown'), 4);
  });

  test('a stop ends an app whose isolate is not there yet', () async {
    LiveServer live = server('one');
    expect(await live.start(), isNull);
    unawaited(live.start());
    // `start` is at its spawn now
    await Future<void>.value();
    await live.stop().timeout(const Duration(seconds: 10));
    await expectLater(_get('/version'), throwsA(anything));
  });

  for (String mode in <String>['one', 'groups']) {
    test('a stop at any moment of a start leaves no isolate ($mode)', () async {
      for (int ms = 0; ms < 80; ms += 2) {
        LiveServer live = server(mode);
        Future<String?> start = live.start();
        await Future<void>.delayed(Duration(milliseconds: ms));
        // like newer code that comes while this one still starts
        live.cancel();
        await start;
        await live.stop();
        // no port is open any more, and none opens later
        await expectLater(
          Socket.connect('127.0.0.1', _port),
          throwsA(isA<SocketException>()),
          reason: 'open after a stop at $ms ms',
        );
        // an isolate that is left needs some time until it serves
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await expectLater(
          _get('/version').timeout(const Duration(seconds: 2)),
          throwsA(isA<IOException>()),
          reason: 'stopped after $ms ms',
        );
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  test('drainTime is the shorter limit', () {
    Duration second = const Duration(seconds: 1);
    addTearDown(() => LiveServer.drainLimit = null);
    LiveServer.drainLimit = null;
    expect(LiveServer.drainTime(second * 8), second * 8);
    LiveServer.drainLimit = second * 3;
    expect(LiveServer.drainTime(second * 8), second * 3);
    expect(LiveServer.drainTime(second), second);
  });

  test('an open WebSocket gets a close when a new run takes over', () async {
    LiveServer live = server('one');
    addTearDown(live.stop);
    expect(await live.start(), isNull);
    WebSocket socket = await WebSocket.connect('ws://127.0.0.1:$_port/ws');
    Future<List<Object?>> events = socket.toList();

    _version.writeAsStringSync('two');
    expect(await live.start(), isNull);
    await live.stopOld();
    expect(await events.timeout(const Duration(seconds: 2)), isEmpty);
    expect(socket.closeCode, WebSocketStatus.goingAway);
  });
}
