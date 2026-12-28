import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/response/resumable_stream.dart'
    show ResumableStreams;
import 'package:dox_core/router/route_data.dart';
import 'package:test/test.dart';

import '../utils/backend.dart';
import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';

class QuietHandler extends ExceptionHandler {
  static final List<Object> reported = <Object>[];

  @override
  void report(Object error, StackTrace stackTrace) => reported.add(error);
}

/// the source of the next stream, and what happened to it
late StreamController<ServerSentEvent> source;
int starts = 0;

/// the sources of `/two/{key}`
Map<String, StreamController<ServerSentEvent>> sources =
    <String, StreamController<ServerSentEvent>>{};
bool cancelled = false;

/// the answer waits here after the controller made it
Completer<void> made = Completer<void>();
Completer<void> letGo = Completer<void>();

class Hold implements IDoxNextMiddleware {
  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    DoxResponse res = await next();
    made.complete();
    await letGo.future;
    return res;
  }
}

Stream<ServerSentEvent> open() {
  starts++;
  return source.stream;
}

void add(int from, int to, {int size = 0}) {
  for (int i = from; i <= to; i++) {
    source.add(ServerSentEvent('$i${'x' * size}'));
  }
}

/// one connection to a stream
class Reader {
  Reader(this._client, this.response) {
    _done = utf8.decoder
        .bind(response)
        .listen(
          _text.write,
          onError: (Object _) => cut = true,
          onDone: _ended.complete,
          cancelOnError: false,
        );
  }

  static Future<Reader> open(
    String path, {
    String? after,
    Map<String, String> headers = const <String, String>{},
    String method = 'GET',
    int? port,
  }) async {
    HttpClient client = HttpClient();
    HttpClientRequest req = await client.open(
      method,
      '127.0.0.1',
      port ?? Dox().server.httpServer.port,
      path,
    );
    headers.forEach(req.headers.set);
    if (after != null) req.headers.set('Last-Event-ID', after);
    return Reader(
      client,
      await req.close().timeout(const Duration(seconds: 10)),
    );
  }

  final HttpClient _client;
  final HttpClientResponse response;
  final StringBuffer _text = StringBuffer();
  final Completer<void> _ended = Completer<void>();
  late final StreamSubscription<String> _done;
  bool cut = false;

  int get status => response.statusCode;
  String get text => '$_text';

  /// the complete events, without the comments
  List<String> get _events => <String>[
    for (String e in text.split('\n\n').reversed.skip(1).toList().reversed)
      if (!e.startsWith(':')) e,
  ];

  List<String> get ids => <String>[
    for (String e in _events) e.split('\n').first.substring(4),
  ];

  List<int> get numbers => <int>[
    for (String e in _events)
      int.parse(RegExp(r'data: (\d+)').firstMatch(e)![1]!),
  ];

  Future<void> count(int n) => until(() => _events.length >= n);

  Future<void> get end => _ended.future.timeout(const Duration(seconds: 10));

  /// the connection is lost
  Future<void> leave() async {
    await _done.cancel();
    _client.close(force: true);
  }
}

Future<void> until(bool Function() test) async {
  Stopwatch watch = Stopwatch()..start();
  while (!test()) {
    if (watch.elapsed > const Duration(seconds: 10)) fail('too late');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

List<int> range(int from, int to) => <int>[for (int i = from; i <= to; i++) i];

void main() {
  setUpAll(() async {
    Route().setRoutes(<RouteData>[]);
    Route.get(
      '/stream',
      (DoxRequest req) => resumableStream(req, open, key: 'a'),
    );
    Route.get(
      '/user',
      (DoxRequest req) => resumableStream(
        req,
        open,
        key: 'a',
        user: (DoxRequest req) => req.header('x-user'),
      ),
    );
    Route.get(
      '/small',
      (DoxRequest req) => resumableStream(req, open, key: 'a', maxBuffer: 4000),
    );
    Route.get(
      '/short',
      (DoxRequest req) => resumableStream(
        req,
        open,
        key: 'a',
        resumeWithin: const Duration(milliseconds: 600),
      ),
    );
    Route.get(
      '/few/{key}',
      (DoxRequest req, String key) =>
          resumableStream(req, open, key: key, maxStreams: 1),
    );
    Route.get(
      '/two/{key}',
      (DoxRequest req, String key) => resumableStream(
        req,
        () => sources[key]!.stream,
        key: key,
        maxStreams: 2,
        maxBuffer: 256 * 1024 * 1024,
      ),
    );
    Route.get('/held', <dynamic>[
      Hold(),
      (DoxRequest req) => resumableStream(
        req,
        () => sources['held']!.stream,
        key: 'held',
        maxStreams: 1,
      ),
    ]);
    Route.get(
      '/throws',
      (DoxRequest req) =>
          resumableStream(req, () => throw StateError('no'), key: 'a'),
    );
    Route.get(
      '/plain',
      (DoxRequest req) => response(
        source.stream.map((ServerSentEvent e) => utf8.encode(e.data)),
      ),
    );
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        exceptionHandler: QuietHandler(),
      ),
    );
  });

  tearDownAll(() => Dox().server.close());

  setUp(() {
    ResumableStreams.instance
      ..close()
      ..open();
    QuietHandler.reported.clear();
    starts = 0;
    cancelled = false;
    source = StreamController<ServerSentEvent>(
      onCancel: () => cancelled = true,
    );
  });

  test('a full stream: each event comes at once, then the end', () async {
    Reader r = await Reader.open('/stream');
    expect(r.status, 200);
    expect(r.response.headers.contentType?.mimeType, 'text/event-stream');
    expect(r.response.headers.value('cache-control'), 'no-cache');
    source.add(ServerSentEvent('1'));
    await r.count(1);
    source.add(ServerSentEvent('2\nb\r\nc\n', event: 'token'));
    await r.count(2);
    unawaited(source.close());
    await r.end;
    expect(r.cut, isFalse);
    String id = r.ids.first.split('-').first;
    expect(
      r.text.replaceAll(':\n\n', ''),
      'id: $id-1\ndata: 1\n\n'
      'id: $id-2\nevent: token\ndata: 2\ndata: b\ndata: c\ndata: \n\n',
    );
    // a browser comes back after each end: 204 tells it to stop
    Reader back = await Reader.open('/stream', after: r.ids.last);
    expect(back.status, 204);
    expect(starts, 1);
  });

  test('an event name can not add lines', () {
    expect(() => ServerSentEvent('a', event: 'b\nid: 1'), throwsArgumentError);
  });

  test('a lost connection: the source goes on, no gap, no repeat', () async {
    Reader r = await Reader.open('/stream');
    add(1, 5);
    await r.count(5);
    await r.leave();
    add(6, 10);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(cancelled, isFalse);
    // the client got only 3 of them
    Reader back = await Reader.open('/stream', after: r.ids[2]);
    await back.count(7);
    add(11, 12);
    unawaited(source.close());
    await back.end;
    expect(back.numbers, range(4, 12));
    expect(starts, 1);
  });

  test('back while the first connection is still open', () async {
    Reader r = await Reader.open('/stream');
    add(1, 3);
    await r.count(3);
    Reader back = await Reader.open('/stream', after: r.ids[0]);
    add(4, 5);
    unawaited(source.close());
    await Future.wait(<Future<void>>[r.end, back.end]);
    expect(r.numbers, range(1, 5));
    expect(back.numbers, range(2, 5));
  });

  test('back after the end: the rest, and a new reader gets all', () async {
    Reader r = await Reader.open('/stream');
    add(1, 2);
    await r.count(2);
    await r.leave();
    add(3, 6);
    unawaited(source.close());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    Reader back = await Reader.open('/stream', after: r.ids[1]);
    await back.end;
    expect(back.numbers, range(3, 6));
    Reader fresh = await Reader.open('/stream');
    await fresh.end;
    expect(fresh.numbers, range(1, 6));
    expect(starts, 1);
  });

  test('two clients at the same time read one stream', () async {
    List<Reader> all = await Future.wait(<Future<Reader>>[
      Reader.open('/stream'),
      Reader.open('/stream'),
    ]);
    add(1, 50);
    unawaited(source.close());
    for (Reader r in all) {
      await r.end;
      expect(r.numbers, range(1, 50));
    }
    expect(starts, 1);
  });

  test('another user gets nothing of the stream', () async {
    Map<String, String> ann = <String, String>{'x-user': 'ann'};
    Map<String, String> bob = <String, String>{'x-user': 'bob'};
    Reader r = await Reader.open('/user', headers: ann);
    add(1, 3);
    await r.count(3);
    Reader other = await Reader.open('/user', headers: bob, after: r.ids[0]);
    await other.end;
    expect(other.status, 410);
    expect(other.text, isNot(contains('data:')));
    // the same key gives another user another stream
    source = StreamController<ServerSentEvent>();
    Reader own = await Reader.open('/user', headers: bob);
    add(7, 7);
    await own.count(1);
    expect(own.numbers, <int>[7]);
    expect(starts, 2);
    expect(r.numbers, range(1, 3));
  });

  test('a guest is known by the login headers', () async {
    Reader r = await Reader.open(
      '/stream',
      headers: <String, String>{'authorization': 'Bearer a'},
    );
    add(1, 1);
    await r.count(1);
    Reader other = await Reader.open(
      '/stream',
      headers: <String, String>{'authorization': 'Bearer b'},
      after: r.ids[0],
    );
    expect(other.status, 410);
  });

  test('an unknown stream or a bad id: 410, and nothing starts', () async {
    for (String id in <String>['0123456789ab-3', 'abc', '-1', 'x' * 500]) {
      expect((await Reader.open('/stream', after: id)).status, 410);
    }
    expect(starts, 0);
    Reader r = await Reader.open('/stream');
    add(1, 1);
    await r.count(1);
    String run = r.ids[0].split('-').first;
    for (String id in <String>['$run-9', '0123456789ab-1']) {
      expect((await Reader.open('/stream', after: id)).status, 410);
    }
  });

  test('the buffer keeps the newest events: an old id gives 410', () async {
    Reader r = await Reader.open('/small');
    for (int i = 1; i <= 40; i++) {
      add(i, i, size: 200);
      await r.count(i);
    }
    expect(r.numbers, range(1, 40));
    expect((await Reader.open('/small', after: r.ids[0])).status, 410);
    // all events are not there any more
    expect((await Reader.open('/small')).status, 410);
    Reader back = await Reader.open('/small', after: r.ids[34]);
    await back.count(5);
    expect(back.numbers, range(36, 40));
  });

  test('a full buffer pauses the source until the client is back', () async {
    int made = 0;
    Stream<ServerSentEvent> make() async* {
      while (made < 100) {
        yield ServerSentEvent('${++made}${'x' * 200}');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    Reader r = await Reader.open('/small');
    unawaited(source.addStream(make()).then((_) => source.close()));
    await r.count(10);
    await r.leave();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    int paused = made;
    expect(paused, lessThan(40));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(made, paused);
    Reader back = await Reader.open('/small', after: r.ids.last);
    await back.end;
    expect(back.numbers, range(r.numbers.last + 1, 100));
  });

  test('a big fast stream arrives complete', () async {
    Reader r = await Reader.open('/stream');
    add(1, 3000, size: 1000);
    unawaited(source.close());
    await r.end;
    expect(r.numbers, range(1, 3000));
  });

  test('nobody comes back: the source stops and nothing is left', () async {
    Reader r = await Reader.open('/short');
    add(1, 1);
    await r.count(1);
    // longer than the limit: a client that stays keeps the stream
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    expect(cancelled, isFalse);
    await r.leave();
    add(2, 2);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(cancelled, isFalse);
    await until(() => cancelled);
    expect(ResumableStreams.instance.length, 0);
    expect((await Reader.open('/short', after: r.ids[0])).status, 410);
  });

  test('an ended stream goes away too', () async {
    Reader r = await Reader.open('/short');
    add(1, 1);
    unawaited(source.close());
    await r.end;
    expect(ResumableStreams.instance.length, 1);
    await until(() => ResumableStreams.instance.length == 0);
  });

  test('too many streams: 503, but an ended one makes room', () async {
    Reader r = await Reader.open('/few/a');
    expect((await Reader.open('/few/b')).status, 503);
    expect(starts, 1);
    unawaited(source.close());
    await r.end;
    source = StreamController<ServerSentEvent>();
    expect((await Reader.open('/few/b')).status, 200);
    expect(ResumableStreams.instance.length, 1);
  });

  test('at maxStreams the stream that ended first goes first', () async {
    for (String key in <String>['long', 'short', 'new']) {
      sources[key] = StreamController<ServerSentEvent>();
    }
    Reader long = await Reader.open('/two/long');
    sources['long']!.add(ServerSentEvent('1'));
    await long.count(1);
    Reader short = await Reader.open('/two/short');
    sources['short']!.add(ServerSentEvent('1'));
    unawaited(sources['short']!.close());
    await short.end;
    // `long` ends while its client is away
    await long.leave();
    sources['long']!.add(ServerSentEvent('2'));
    unawaited(sources['long']!.close());
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await Reader.open('/two/new')).status, 200);
    Reader back = await Reader.open('/two/long', after: long.ids[0]);
    await back.end;
    expect(back.numbers, <int>[2]);
    expect((await Reader.open('/two/short', after: short.ids[0])).status, 410);
  });

  test('at maxStreams a client that still reads the end is not cut', () async {
    for (String key in <String>['big', 'done', 'new']) {
      sources[key] = StreamController<ServerSentEvent>();
    }
    HttpClient client = HttpClient();
    addTearDown(() => client.close(force: true));
    HttpClientRequest req = await client.get(
      '127.0.0.1',
      Dox().server.httpServer.port,
      '/two/big',
    );
    // 80 MB: the sockets can hold about 20 MB. It is less than half of the
    // buffer, so the source ends while the client has only a part.
    const int size = 100000;
    String data = 'x' * size;
    for (int i = 0; i < 800; i++) {
      sources['big']!.add(ServerSentEvent(data));
    }
    Future<void> sourceEnded = sources['big']!.close();
    int got = 0;
    bool cut = false;
    Completer<void> ended = Completer<void>();
    StreamSubscription<List<int>> reading = (await req.close()).listen(
      (List<int> part) => got += part.length,
      onError: (Object _) => cut = true,
      onDone: ended.complete,
    );
    await until(() => got > 0);
    reading.pause();
    await sourceEnded.timeout(const Duration(seconds: 10));
    Reader done = await Reader.open('/two/done');
    unawaited(sources['done']!.close());
    await done.end;
    expect((await Reader.open('/two/new')).status, 200);
    expect(got, lessThan(400 * size));
    reading.resume();
    await ended.future.timeout(const Duration(seconds: 20));
    expect(cut, isFalse);
    expect(got, greaterThan(800 * size));
  });

  test('at maxStreams an answer that did not start yet is not cut', () async {
    made = Completer<void>();
    letGo = Completer<void>();
    sources['held'] = StreamController<ServerSentEvent>();
    Future<Reader> opening = Reader.open('/held');
    // more than one page, and it ends before the body starts
    await made.future.timeout(const Duration(seconds: 10));
    for (int i = 1; i <= 200; i++) {
      sources['held']!.add(ServerSentEvent('$i${'x' * 1000}'));
    }
    await sources['held']!.close();
    expect((await Reader.open('/few/other')).status, 503);
    letGo.complete();
    Reader r = await opening;
    await r.end;
    expect(r.numbers, range(1, 200));
  });

  test('an error of the source: one report, the client is cut', () async {
    Reader r = await Reader.open('/stream');
    add(1, 2);
    await r.count(2);
    source.addError(StateError('model'));
    await r.end;
    if (!onDartIo) expect(r.cut, isTrue);
    expect(QuietHandler.reported, hasLength(1));
    Reader back = await Reader.open('/stream', after: r.ids[0]);
    await back.end;
    expect(back.numbers, <int>[2]);
    expect((await Reader.open('/stream', after: r.ids[1])).status, 500);
    expect(QuietHandler.reported, hasLength(1));
  });

  test('an error before the stream is a normal error answer', () async {
    expect((await Reader.open('/throws')).status, 500);
    expect(QuietHandler.reported, hasLength(1));
    expect(ResumableStreams.instance.length, 0);
  });

  test('HEAD starts nothing', () async {
    Reader r = await Reader.open('/stream', method: 'HEAD');
    expect(r.status, 200);
    expect(starts, 0);
  });

  test('a normal stream still stops when the client leaves', () async {
    // Dox sends a normal stream in parts of 64 KB
    Future<Reader> opening = Reader.open('/plain');
    add(1, 1, size: 100000);
    Reader r = await opening;
    expect(r.status, 200);
    await r.leave();
    // dart:io sees it only at a write
    await until(() {
      if (!cancelled) add(2, 2, size: 1000);
      return cancelled;
    });
  });
}
