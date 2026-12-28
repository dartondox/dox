import 'dart:async';
import 'dart:collection';
import 'dart:convert' show LineSplitter;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/isolate/port_calls.dart';
import 'package:dox_core/isolate/stream_directory.dart';
import 'package:dox_core/middleware/priority_lane.dart' show takeSourceSlot;
import 'package:dox_core/middleware/same_request.dart';

/// One event of a [resumableStream]. Dox sets the id.
/// ```
/// ServerSentEvent('Hello');
/// ServerSentEvent(JSON.stringify(<String, int>{'left': 3}), event: 'progress');
/// ```
class ServerSentEvent {
  ServerSentEvent(this.data, {this.event}) {
    String? name = event;
    if (name != null && (name.contains('\n') || name.contains('\r'))) {
      throw ArgumentError.value(name, 'event', 'must be one line');
    }
  }

  /// the text of the event. It can have more than one line.
  final String data;

  /// The name of the event, for `addEventListener(name)` in the browser.
  /// Null is the default event, `message`.
  final String? event;

  Uint8List _encode(String id) {
    StringBuffer text = StringBuffer('id: $id\n');
    if (event != null) text.write('event: $event\n');
    // it splits at \r too: the client also ends a line there
    List<String> lines = const LineSplitter().convert(data);
    for (String line in lines) {
      text.write('data: $line\n');
    }
    // the splitter gives no line for an empty text, and drops a last \n
    if (lines.isEmpty || data.endsWith('\n') || data.endsWith('\r')) {
      text.write('data: \n');
    }
    text.write('\n');
    return DoxUtf8.encode('$text');
  }
}

/// Sends events to the client as server-sent events (`text/event-stream`).
/// A client that loses the connection comes back and continues after the last
/// event it got, with no gap and no event twice.
///
/// ```
/// Route.get('/answers/{id}', (DoxRequest req, String id) {
///   return resumableStream(
///     req,
///     key: 'answer:$id',
///     () => model.answer(id).map(ServerSentEvent.new),
///   );
/// });
/// ```
///
/// Each event has an id. A browser `EventSource` comes back by itself and
/// sends the last id in the `Last-Event-ID` header. Another client sends that
/// header itself, on a request to the same route.
///
/// [start] makes the events. It runs only when no stream with this [key] is
/// there. It goes on when the client leaves, so it must not use what ends with
/// the request, eg. an uploaded file.
///
/// [key] names the stream. Use one key for each answer or job, not one for a
/// whole chat: while the old stream is there, its key gives the old events. A
/// key belongs to one user, so another user with the same key gets a stream
/// of their own. Check in the controller that the user may start it.
///
/// What a request gets:
/// - no `Last-Event-ID`: all events from the first one, then the live ones.
///   Two tabs can read one stream. [start] runs if there is no stream.
/// - with `Last-Event-ID`: the events after it, then the live ones.
/// - the stream ended and the client has all of it: `204`. A browser then
///   does not come back again. After an error of [start]: `500`.
/// - the stream is gone, or the next event is not in the buffer: `410`.
///   [start] does not run, as the client would get the events twice. Start
///   again with a new [key]. With the old key, a request with no
///   `Last-Event-ID` gets `410` too while the stream is there and its first
///   events are not in the buffer.
/// - too many streams: `503`.
///
/// The user is the value of [user], or the id of `req.auth`. For a guest, the
/// `Authorization`, `Cookie` and `X-Api-Key` headers must be the same when the
/// client comes back. Set [user] when the app has its own login, or when the
/// cookies of a guest can change. Two users must never get the same text.
///
/// Limits:
/// - [maxBuffer]: the bytes of events that Dox keeps for a stream. The oldest
///   ones go first. Dox pauses [start] when half of it is not sent yet, eg.
///   because the client is away. "Sent" means that the server took the
///   events, not that the client got them. A stream that is smaller than
///   [maxBuffer] can always continue. In a larger one, a slow client that loses
///   its connection can miss events that are not in the buffer any more. It
///   then gets `410`, never a gap.
/// - [resumeWithin]: how long a client can be away. Then Dox cancels the
///   stream of [start]. An ended stream is kept as long.
/// - [maxStreams]: the streams that one isolate keeps. At the limit the oldest
///   ended one goes, but not while a client still reads it. When none can go,
///   a new one gets `503`.
///
/// To limit how many sources ([start]) run at the same time, eg. for a GPU, put
/// the route in a lane: `.lane(max: 4, resumable: true)`. A request that must
/// run [start] waits for its turn. The source has its place until it ends, Dox
/// cancels it, or the `maxRun` of the lane passes, also while the client is
/// away or the source is paused. So set a short [resumeWithin] there, and a
/// `maxRun` longer than the longest source plus [resumeWithin]. A request that reads a stream that is
/// there does not wait. In a lane without `resumable: true` this throws.
///
/// The events are in the memory of one isolate. All isolates of the server
/// find them, but not another server, and a restart loses them. With more
/// servers, send a client back to the same one.
Future<DoxResponse> resumableStream(
  DoxRequest req,
  Stream<ServerSentEvent> Function() start, {
  required String key,
  RequestUser? user,
  int maxBuffer = 1024 * 1024,
  Duration resumeWithin = const Duration(minutes: 5),
  int maxStreams = 1000,
}) async {
  if (key.isEmpty) throw ArgumentError.value(key, 'key', 'must not be empty');
  _checkPositive(maxBuffer, 'maxBuffer');
  _checkPositive(maxStreams, 'maxStreams');
  _checkPositive(resumeWithin.inMilliseconds, 'resumeWithin');
  PriorityLane? lane = RequestState.peek(req.httpRequest)?.lane;
  if (lane != null && !lane.resumable) {
    // the source would run on after the lane gave its slot away
    throw StateError(
      'Route ${req.route.method} ${req.route.path} gives a resumableStream in '
      'a PriorityLane. Set resumable: true on the lane, eg. '
      '.lane(max: ${lane.max}, resumable: true).',
    );
  }
  // a hash: it is a map key, and it holds the login of a guest
  String name = Hash.sha256(
    JSON.stringify(<String>[
      key,
      ...SameRequest.userParts(req, user: user, option: 'resumableStream'),
    ]),
  );
  DoxResponse res = DoxResponse(null)
      .contentType(ContentType('text', 'event-stream', charset: 'utf-8'))
      .header(HttpHeaders.cacheControlHeader, 'no-cache', replace: true)
      // nginx holds back a stream without it
      .header('X-Accel-Buffering', 'no');
  // a HEAD request on a GET route: it must not start the work
  if (req.method == 'HEAD') return res;

  String? lastId = req.httpHeaders['last-event-id']?.join(',');
  _Position? from;
  if (lastId != null && lastId.isNotEmpty) {
    from = _Position.parse(lastId);
    if (from == null) throw _gone();
  }
  ResumableStreams streams = ResumableStreams.instance;
  (SendPort?, _Page) found;
  try {
    found = await streams._open(
      name,
      from,
      (void Function() free) =>
          _Run(name, start, maxBuffer, resumeWithin, free),
      maxStreams,
      lane == null
          ? null
          : (Future<void> started) => takeSourceSlot(lane, req, started),
    );
  } on _NobodyWaits {
    return DoxResponse(null).statusCode(HttpStatus.serviceUnavailable);
  }
  _Page first = found.$2;
  if (first.bytes.isEmpty) {
    if (first.state == _State.ended) {
      return DoxResponse(null).statusCode(HttpStatus.noContent);
    }
    // the error is reported already
    if (first.state == _State.failed) {
      return DoxResponse(InternalErrorException());
    }
  }
  // each event goes out at once
  req.httpRequest.response.bufferOutput = false;
  // more than one read in [resumeWithin], so a stream with a client stays
  Duration wait = resumeWithin ~/ 3;
  if (wait > ResumableStreams.beat) wait = ResumableStreams.beat;
  return res.stream(streams._body(found.$1, name, first, wait));
}

void _checkPositive(int value, String name) {
  if (value < 1) throw ArgumentError.value(value, name, 'must be 1 or more');
}

HttpStatusException _gone() => HttpStatusException(
  HttpStatus.gone,
  message: 'The stream can not continue after this Last-Event-ID',
  errorCode: 'stream_gone',
);

/// Ends a connection before its stream is complete. The client sees a cut
/// answer, not a complete one. The cause is reported where it happened, so
/// this is not. Not exported.
class StreamCut implements Exception {
  const StreamCut();

  @override
  String toString() => 'The resumable stream was cut';
}

/// Makes a stream. It calls `free` when its source does no more work.
typedef _Create = _Run Function(void Function() free);

/// Waits for a slot in the lane of the route, see [takeSourceSlot].
typedef _TakeSlot = Future<void Function()?> Function(Future<void> started);

/// The client left while its request waited in the lane.
class _NobodyWaits implements Exception {
  const _NobodyWaits();
}

/// The requests that wait in the lane to start the same stream.
class _Starters {
  final Completer<void> started = Completer<void>();
  int count = 0;
}

/// `<run>-<number>`: the id of an event. The run is another one each time a
/// stream starts, so an old id never fits a new stream with the same key.
class _Position {
  const _Position(this.run, this.number);

  static final RegExp _pattern = RegExp(r'^([0-9a-f]{12})-(\d{1,15})$');

  final String run;
  final int number;

  static _Position? parse(String id) {
    RegExpMatch? match = _pattern.firstMatch(id);
    if (match == null) return null;
    return _Position(match[1]!, int.parse(match[2]!));
  }
}

enum _State {
  /// more events can come
  running,

  /// nothing comes after this page
  ended,

  /// nothing comes after this page, because the source had an error
  failed,

  /// there is no such stream, or the next event is not in the buffer
  gone,
}

/// some events of a stream, one after the other
class _Page {
  _Page(this.state, this.next, this.bytes);

  /// a page from another isolate, made by [toList]
  factory _Page.of(List<Object?> m) => _Page(
    _State.values[m[0] as int],
    _Position(m[1] as String, m[2] as int),
    m[3] as Uint8List,
  );

  static final _Page none = _Page(
    _State.gone,
    const _Position('', 0),
    Uint8List(0),
  );

  final _State state;

  /// the last event in this page: the next read starts after it
  final _Position next;
  final Uint8List bytes;

  List<Object?> toList() => <Object?>[
    state.index,
    next.run,
    next.number,
    bytes,
  ];
}

/// The resumable streams of this isolate, and the way to those of the other
/// isolates (see [StreamDirectory]). Not exported.
class ResumableStreams {
  ResumableStreams._();

  /// one per isolate
  static final ResumableStreams instance = ResumableStreams._();

  /// A stream with no event for this time sends a comment. A proxy then
  /// keeps the connection, and the server sees a client that is gone.
  static const Duration beat = Duration(seconds: 15);

  static final Uint8List _comment = DoxUtf8.encode(':\n\n');

  /// the running ones in the order of their start, the ended ones in the
  /// order of their end
  final Map<String, _Run> _runs = <String, _Run>{};

  /// the starts that ask the directory now
  final Map<String, Future<SendPort?>> _starts = <String, Future<SendPort?>>{};

  /// the requests that wait in a lane, by the name of their stream
  final Map<String, _Starters> _inLane = <String, _Starters>{};

  /// reads from other isolates come in here
  ReceivePort? _server;

  /// longer than [beat]: a read waits that long for an event
  final PortCalls _reads = PortCalls(beat * 2);

  /// number of streams of this isolate, for tests
  int get length => _runs.length;

  /// true after [close]: no stream starts, and no port opens again. An open
  /// port keeps the process alive.
  bool _closed = false;

  /// The server starts, maybe again after a [close].
  void open() => _closed = false;

  /// Stop all streams of this isolate, eg. when the server stops.
  void close() {
    _closed = true;
    for (_Run run in _runs.values.toList()) {
      _drop(run);
      // a source that does not stop must not keep the lane, and its timer
      run._free();
    }
    _server?.close();
    _server = null;
    _reads.close();
  }

  /// Finds the stream [name], or starts it when there is no [from]. Gives
  /// its isolate (null: this one) and its first page. With [takeSlot], only
  /// a start waits in the lane.
  Future<(SendPort?, _Page)> _open(
    String name,
    _Position? from,
    _Create create,
    int maxStreams,
    _TakeSlot? takeSlot,
  ) async {
    // again when the stream went away between the find and the read
    for (int i = 0; i < 3 && !_closed; i++) {
      SendPort? owner;
      if (!_runs.containsKey(name)) {
        if (from != null) {
          owner = await _ask(name, null);
        } else if (takeSlot != null) {
          owner = await _startInLane(name, create, maxStreams, takeSlot);
        } else if (Dox().isolateCount == 1) {
          _start(() => create(_Run._nothing), maxStreams);
        } else {
          owner = await (_starts[name] ??= _claim(
            name,
            () => create(_Run._nothing),
            maxStreams,
          ));
        }
      }
      _Page page = await _read(owner, name, from, Duration.zero);
      if (page.state != _State.gone) return (owner, page);
      // there, but its first events are not: a second start is not possible
      if (from != null || page.next.run.isNotEmpty) throw _gone();
    }
    throw HttpStatusException(HttpStatus.serviceUnavailable);
  }

  /// Start the stream [name] with a slot of the lane. The slot belongs to the
  /// source from then on. When the stream is there, or another request starts
  /// it, no slot is kept. Gives the owner, like [_claim].
  Future<SendPort?> _startInLane(
    String name,
    _Create create,
    int maxStreams,
    _TakeSlot takeSlot,
  ) async {
    SendPort? owner = await _ask(name, null);
    if (owner != null || _runs.containsKey(name)) return owner;
    _Starters starters = _inLane[name] ??= _Starters();
    starters.count++;
    void Function()? free;
    try {
      free = await takeSlot(starters.started.future);
    } on HttpStatusException {
      // The stream can be in another isolate by now. A browser never comes
      // back after a 429, so look again.
      owner = await _ask(name, null);
      if (owner != null || _runs.containsKey(name)) return owner;
      rethrow;
    } finally {
      starters.count--;
      if (starters.count == 0 && identical(_inLane[name], starters)) {
        _inLane.remove(name);
      }
    }
    if (free == null) {
      if (starters.started.isCompleted) return null;
      throw const _NobodyWaits();
    }
    bool used = false;
    _Run make() {
      used = true;
      return create(free!);
    }

    try {
      if (_runs.containsKey(name)) return null;
      if (Dox().isolateCount > 1) {
        return await (_starts[name] ??= _claim(name, make, maxStreams));
      }
      _start(make, maxStreams);
      return null;
    } finally {
      if (!used) free();
    }
  }

  /// [_ask] to be the owner, and start the stream when this isolate is it
  Future<SendPort?> _claim(
    String name,
    _Run Function() create,
    int maxStreams,
  ) async {
    try {
      ReceivePort server = _server ??= ReceivePort()..listen(_serve);
      SendPort? owner = await _ask(name, server.sendPort);
      if (owner == null) {
        try {
          _start(create, maxStreams);
        } catch (_) {
          StreamDirectory.instance.release(name, Dox().isolateId);
          rethrow;
        }
      }
      return owner;
    } finally {
      unawaited(_starts.remove(name));
    }
  }

  Future<SendPort?> _ask(String name, SendPort? own) async {
    if (Dox().isolateCount == 1) return null;
    StreamDirectory directory = StreamDirectory.instance;
    int id = Dox().isolateId;
    try {
      return await directory.claim(name, id, own);
    } catch (_) {
      // the main isolate is stopping, or too busy. It can still get the
      // claim later, so take it back.
      if (own != null) directory.release(name, id);
      throw HttpStatusException(HttpStatus.serviceUnavailable);
    }
  }

  void _start(_Run Function() create, int maxStreams) {
    // the stop came while this isolate asked for the owner
    if (_closed) throw HttpStatusException(HttpStatus.serviceUnavailable);
    if (_runs.length >= maxStreams) {
      _Run? ended = _runs.values.where((_Run run) => run._canGo).firstOrNull;
      if (ended == null) {
        throw HttpStatusException(
          HttpStatus.serviceUnavailable,
          message: 'Too many open streams',
          errorCode: 'too_many_streams',
        );
      }
      _drop(ended);
    }
    _Run run = create();
    _runs[run.name] = run;
    try {
      run._listen();
    } catch (_) {
      _runs.remove(run.name);
      run._free();
      rethrow;
    }
    _inLane.remove(run.name)?.started.complete();
  }

  /// [run] ended: it goes behind the ones that ended before it
  void _ended(_Run run) {
    if (!identical(_runs[run.name], run)) return;
    _runs.remove(run.name);
    _runs[run.name] = run;
  }

  void _drop(_Run run) {
    if (!identical(_runs[run.name], run)) return;
    _runs.remove(run.name);
    if (Dox().isolateCount > 1) {
      StreamDirectory.instance.release(run.name, Dox().isolateId);
    }
    run._stop();
  }

  /// what the client gets: [page], then all that comes after it
  Stream<List<int>> _body(
    SendPort? owner,
    String name,
    _Page page,
    Duration wait,
  ) async* {
    String run = page.next.run;
    _tell(owner, name, run, 1);
    try {
      while (page.state == _State.running) {
        yield page.bytes.isEmpty ? _comment : page.bytes;
        // Only here the server took the page. A client that left stops at the
        // `yield`, so what it did not get counts as not sent.
        page = await _read(owner, name, page.next, wait);
      }
    } finally {
      _tell(owner, name, run, -1);
    }
    // the last page is here, so the stream itself can go
    if (page.bytes.isNotEmpty) yield page.bytes;
    if (page.state != _State.ended) {
      // Not a `throw`: the client can be gone since the last `yield`, and
      // then nobody gets the error. This stops with no error then.
      yield* Stream<List<int>>.error(const StreamCut());
    }
  }

  /// One reader more ([change] 1) or less (-1) for the run [run] of [name],
  /// in this isolate or in [owner].
  void _tell(SendPort? owner, String name, String run, int change) {
    if (owner == null) {
      _runs[name]?._count(run, change);
    } else if (!_closed) {
      // no answer: that isolate ended, and the stream with it
      _reads.send(owner, <Object?>[name, run, change]).ignore();
    }
  }

  /// The events after [after], from this isolate or from [owner]. When there
  /// are none, it waits for one, up to [wait].
  Future<_Page> _read(
    SendPort? owner,
    String name,
    _Position? after,
    Duration wait,
  ) async {
    if (owner == null) {
      return await _runs[name]?._read(after, wait) ?? _Page.none;
    }
    if (_closed) return _Page.none;
    try {
      Object? page = await _reads.send(owner, <Object?>[
        name,
        after?.run,
        after?.number,
        wait.inMicroseconds,
      ]);
      return _Page.of(page as List<Object?>);
    } catch (_) {
      // that isolate ended, and the stream with it
      return _Page.none;
    }
  }

  void _serve(dynamic message) => PortCalls.answer(message, _answer);

  Future<Object?> _answer(List<Object?> m) async {
    String? run = m[1] as String?;
    if (m.length == 3) {
      _tell(null, m[0] as String, run!, m[2] as int);
      return null;
    }
    _Page page = await _read(
      null,
      m[0] as String,
      run == null ? null : _Position(run, m[2] as int),
      Duration(microseconds: m[3] as int),
    );
    return page.toList();
  }
}

/// One stream that runs or ended, with its last events. The readers take
/// pages from it, so a slow one costs no memory.
class _Run {
  _Run(this.name, this._source, this._maxBuffer, this._keep, this._free);

  final String name;
  final Stream<ServerSentEvent> Function() _source;
  final int _maxBuffer;
  final Duration _keep;

  /// Gives the slot of the lane back. More than one call is fine.
  final void Function() _free;

  /// most bytes of one page
  static const int _pageSize = 64 * 1024;

  /// about what an event costs in memory next to its bytes
  static const int _overhead = 64;

  static final Stopwatch _clock = Stopwatch()..start();

  final String _id = CacheLock.randomOwner().substring(0, 12);
  final ListQueue<Uint8List> _events = ListQueue<Uint8List>();

  /// the number of the newest event, 0 before the first
  int _last = 0;

  /// the newest event that a client took
  int _sent = 0;

  /// bytes in [_events], and those of the events after [_sent]
  int _bytes = 0;
  int _unsent = 0;

  _State _state = _State.running;
  StreamSubscription<ServerSentEvent>? _subscription;
  void Function() _cancel = _nothing;
  Completer<void>? _news;
  Timer? _timer;

  /// clients that read now
  int _readers = 0;

  /// When a client got a first page and has to come back for the next one.
  /// It is not in [_readers] until its answer starts.
  Duration? _opened;

  /// false when a client would lose the rest of the stream
  bool get _canGo {
    Duration? opened = _opened;
    return _state != _State.running &&
        _readers == 0 &&
        (opened == null ||
            _clock.elapsed - opened > const Duration(seconds: 5));
  }

  void _count(String run, int change) {
    if (run != _id) return;
    _readers += change;
    if (change > 0) _opened = null;
  }

  /// when a client last asked, or when the source ended
  Duration _seen = _clock.elapsed;

  /// the number of the oldest event in the buffer
  int get _first => _last - _events.length + 1;

  /// Here the zone is the one of the request. [_cancel] runs in it too, else
  /// an error of the source goes to nobody.
  void _listen() {
    _cancel = Zone.current.bindCallback(_cancelSource);
    _subscription = _source().listen(
      _add,
      onError: _fail,
      onDone: () => _end(_State.ended),
      cancelOnError: true,
    );
    _timer = Timer(_keep, _checkAge);
  }

  void _add(ServerSentEvent event) {
    Uint8List bytes = event._encode('$_id-${_last + 1}');
    _last++;
    _events.add(bytes);
    _bytes += bytes.length + _overhead;
    _unsent += bytes.length + _overhead;
    // an event that no client took yet stays
    while (_bytes > _maxBuffer && _first <= _sent) {
      _bytes -= _events.removeFirst().length + _overhead;
    }
    _pauseOrGo();
    _wake();
  }

  /// Half of the buffer is for events that were sent: the client can lose
  /// those with its connection.
  void _pauseOrGo() {
    StreamSubscription<ServerSentEvent>? events = _subscription;
    if (events == null) return;
    bool full = _unsent * 2 >= _maxBuffer;
    if (full && !events.isPaused) {
      events.pause();
    } else if (!full && events.isPaused) {
      events.resume();
    }
  }

  void _fail(Object error, StackTrace stackTrace) {
    ExceptionHandler.reportVia(
      Dox().config.exceptionHandler,
      error,
      stackTrace,
    );
    _end(_State.failed);
  }

  void _end(_State state) {
    _state = state;
    _subscription = null;
    _free();
    _seen = _clock.elapsed;
    ResumableStreams.instance._ended(this);
    _wake();
  }

  void _wake() {
    _news?.complete();
    _news = null;
  }

  void _checkAge() {
    Duration left = _keep - (_clock.elapsed - _seen);
    if (left <= Duration.zero) {
      ResumableStreams.instance._drop(this);
    } else {
      _timer = Timer(left, _checkAge);
    }
  }

  /// the end of this stream in every way: nobody can find it any more
  void _stop() {
    _timer?.cancel();
    _state = _State.gone;
    _cancel();
    _events.clear();
    _wake();
  }

  Future<void> _cancelSource() async {
    StreamSubscription<ServerSentEvent>? events = _subscription;
    _subscription = null;
    try {
      await events?.cancel();
    } catch (error, stackTrace) {
      ExceptionHandler.reportVia(
        Dox().config.exceptionHandler,
        error,
        stackTrace,
      );
    } finally {
      // here, not in [_stop]: the source can work until its cancel ends
      _free();
    }
  }

  Future<_Page> _read(_Position? after, Duration wait) async {
    _seen = _clock.elapsed;
    int number = after?.number ?? 0;
    if ((after != null && after.run != _id) || number > _last) return _missing;
    if (number < _first - 1) return _missing;
    _markSent(number);
    if (number == _last && _state == _State.running && wait > Duration.zero) {
      Completer<void> news = _news ??= Completer<void>();
      await news.future.timeout(wait, onTimeout: _nothing);
      // another client can be faster, and the buffer moves on
      if (number < _first - 1) return _missing;
    }
    if (_state == _State.gone) return _missing;

    BytesBuilder bytes = BytesBuilder(copy: false);
    int next = number;
    while (next < _last && bytes.length < _pageSize) {
      bytes.add(_events.elementAt(next + 1 - _first));
      next++;
    }
    _State state = next < _last ? _State.running : _state;
    if (wait == Duration.zero && state == _State.running) {
      _opened = _clock.elapsed;
    }
    return _Page(state, _Position(_id, next), bytes.takeBytes());
  }

  /// this stream is there, but not the events after that id
  _Page get _missing => _Page(_State.gone, _Position(_id, _last), Uint8List(0));

  /// a client took all events up to [number]
  void _markSent(int number) {
    if (number <= _sent) return;
    for (int i = _sent + 1; i <= number; i++) {
      _unsent -= _events.elementAt(i - _first).length + _overhead;
    }
    _sent = number;
    _pauseOrGo();
  }

  static void _nothing() {}
}
