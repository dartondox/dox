import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:dox_core/isolate/stream_directory.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';
import '../utils/free_port.dart';
import '../utils/test_app_key.dart';

/// 60 events in about 0.6 seconds: the isolate that makes them, the number
Stream<ServerSentEvent> _count() async* {
  for (int i = 1; i <= 60; i++) {
    yield ServerSentEvent('${Dox().isolateId}:$i');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<DoxResponse> _stream(DoxRequest req, String key) async {
  DoxResponse res = await resumableStream(
    req,
    _count,
    key: key,
    resumeWithin: const Duration(seconds: 2),
  );
  return res.header('X-Isolate', '${Dox().isolateId}');
}

/// the buffer holds about 10 events, so a client that is behind is cut
Future<DoxResponse> _small(DoxRequest req, String key) => resumableStream(
  req,
  _fast,
  key: key,
  maxBuffer: 1000,
  resumeWithin: const Duration(seconds: 2),
);

Stream<ServerSentEvent> _fast() async* {
  for (int i = 1; i <= 3000; i++) {
    yield ServerSentEvent('${Dox().isolateId}:$i');
    if (i % 10 == 0) await Future<void>.delayed(Duration.zero);
  }
}

String _die(DoxRequest req, String id) {
  if ('${Dox().isolateId}' != id) return 'no';
  Timer(
    const Duration(milliseconds: 50),
    () => Isolate.current.kill(priority: Isolate.immediate),
  );
  return 'yes';
}

/// what one connection got
class _Answer {
  int status = 0;

  /// the isolate that answered
  String isolate = '';
  List<String> ids = <String>[];

  /// `<isolate that made it>:<number>`
  List<String> data = <String>[];

  String get owner => data.first.split(':').first;
  List<int> get numbers => <int>[
    for (String d in data) int.parse(d.split(':').last),
  ];
}

late int _port;

/// Linux spreads new connections over the isolates (SO_REUSEPORT). macOS can
/// send them all to one.
final bool _spreads = Platform.isLinux;

/// one request on a new connection, so the kernel picks an isolate. It
/// leaves after [stopAt] events.
Future<_Answer> _get(String path, {String? after, int stopAt = 1000}) async {
  HttpClient client = HttpClient();
  HttpClientRequest req = await client.get('127.0.0.1', _port, path);
  if (after != null) req.headers.set('Last-Event-ID', after);
  HttpClientResponse res = await req.close();
  _Answer answer = _Answer()
    ..status = res.statusCode
    ..isolate = res.headers.value('x-isolate') ?? '';
  await for (String line
      in res.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.startsWith('id: ')) answer.ids.add(line.substring(4));
    if (line.startsWith('data: ')) answer.data.add(line.substring(6));
    if (line.isEmpty && answer.data.length >= stopAt) break;
  }
  client.close(force: true);
  return answer;
}

void main() {
  setUpAll(() async {
    _port = await freePort();
    Route().setRoutes(<RouteData>[]);
    Route.get('/stream/{key}', _stream);
    Route.get('/small/{key}', _small);
    Route.get('/die/{id}', _die);
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        serverPort: _port,
        host: '127.0.0.1',
        totalIsolate: 4,
      ),
    );
    await Dox().startServer(server: testServer);
  });

  tearDownAll(() async {
    DoxIsolate().killAll();
    await DoxServer().close(force: true);
  });

  test('a client that comes back to another isolate continues', () async {
    Set<bool> other = <bool>{};
    for (int i = 0; i < 30 && other.length < 2; i++) {
      _Answer first = await _get('/stream/back$i', stopAt: 5);
      // the client got only 3 of them
      _Answer back = await _get('/stream/back$i', after: first.ids[2]);
      expect(back.status, 200);
      expect(back.numbers, <int>[for (int n = 4; n <= 60; n++) n]);
      expect(back.data.every((String d) => d.startsWith(first.owner)), isTrue);
      other.add(back.isolate != first.owner);
      expect((await _get('/stream/back$i', after: back.ids.last)).status, 204);
    }
    if (_spreads) expect(other, <bool>{true, false});
  });

  test('many clients at the same time: one start over all isolates', () async {
    List<_Answer> all = await Future.wait(<Future<_Answer>>[
      for (int i = 0; i < 24; i++) _get('/stream/together'),
    ]);
    if (_spreads) {
      expect(all.map((_Answer a) => a.isolate).toSet().length, greaterThan(1));
    }
    for (_Answer a in all) {
      expect(a.data, all.first.data);
      expect(a.ids, all.first.ids);
      expect(a.ids, hasLength(60));
    }
  });

  test('clients that leave and are cut do not end an isolate', () async {
    List<Isolate> before = DoxIsolate().isolates.values.toList();
    Future<void> client(String path, int stopAt) async {
      String? last;
      for (int i = 0; i < 60; i++) {
        try {
          _Answer a = await _get(path, after: last, stopAt: stopAt);
          if (a.status == 410) last = null;
          if (a.ids.isNotEmpty) last = a.ids.last;
        } on HttpException {
          // cut: it was too far behind
          last = null;
        }
      }
    }

    await Future.wait(<Future<void>>[
      for (int i = 0; i < 10; i++) ...<Future<void>>[
        client('/small/$i', 7),
        client('/small/$i', 20),
      ],
    ]);
    // the streams that still wait end now
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(DoxIsolate().isolates.values.toList(), before);
  });

  test('an unknown stream is 410 in every isolate', () async {
    for (int i = 0; i < 12; i++) {
      _Answer a = await _get('/stream/none', after: '0123456789ab-3');
      expect(a.status, 410);
    }
  });

  test('the isolate of the stream ends: 410, and a new start works', () async {
    // a stream of an isolate that is not the main one
    _Answer first = _Answer();
    String path = '';
    for (int i = 0; i < 60; i++) {
      path = '/stream/dead$i';
      first = await _get(path, stopAt: 2);
      if (first.owner != '1') break;
    }
    if (first.owner == '1' && !_spreads) {
      return markTestSkipped('macOS gave all connections to one isolate');
    }
    expect(first.owner, isNot('1'));
    for (int i = 0; i < 200; i++) {
      HttpClient client = HttpClient();
      HttpClientResponse res = await (await client.get(
        '127.0.0.1',
        _port,
        '/die/${first.owner}',
      )).close();
      String text = await utf8.decodeStream(res);
      client.close(force: true);
      if (text == 'yes') break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect((await _get(path, after: first.ids[0])).status, 410);
    _Answer again = await _get(path);
    expect(again.ids, hasLength(60));
    expect(again.ids.first, isNot(first.ids.first));
  });

  test('nothing is left in the directory', () async {
    Stopwatch watch = Stopwatch()..start();
    while (StreamDirectory.instance.length > 0 &&
        watch.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(StreamDirectory.instance.length, 0);
  });
}
