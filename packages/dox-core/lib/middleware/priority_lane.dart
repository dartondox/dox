import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/server/dox_server.dart';

/// Gives the priority of a request. A higher number goes first.
typedef RequestPriority = int Function(DoxRequest req);

/// Runs at most [max] requests at the same time. The others wait in a
/// queue. For slow, limited work, like a call to a model or a GPU.
///
/// ```
/// int plan(DoxRequest req) => req.header('X-Plan') == 'paid' ? 1 : 0;
///
/// Route.post('/ask', controller.ask).lane(max: 4, priority: plan);
/// ```
///
/// Routes with the same [name] share one lane, so one limit and one queue:
/// ```
/// Route.post('/ask', controller.ask).lane(name: 'gpu', max: 4);
/// Route.post('/draw', controller.draw).lane(name: 'gpu', max: 4);
/// ```
/// With no name, a lane belongs to its [PriorityLane] object: the routes of
/// a group with one object in its middleware share it.
///
/// The limit is for each isolate, because each one has its own queue. An
/// app with 4 isolates and `max: 2` runs up to 8 requests. For a limit of
/// the whole server, divide it by `AppConfig.totalIsolate`. The system
/// picks the isolate of a connection, so a request can wait in one isolate
/// while another one is free. When the order must be exact, use 1 isolate.
///
/// The deadline: a client can send [header], the longest time in ms that it
/// waits for its turn. `0` means: start now or not at all. The unit is in
/// the name, so nobody sends seconds. With no header it is [defaultWait],
/// and never more than [maxWait]. The answer is `429` with `Retry-After`,
/// and the controller does not run, when
/// - the expected wait is longer than the deadline. This `429` is sent at
///   once. The expected wait is the requests that go first, plus one, times
///   the average time of the recent runs, divided by [max]. Before the first
///   run ends there is no average, and the request just waits.
/// - the deadline passes in the queue.
/// - [maxWaiting] requests wait already.
///
/// The deadline is only for the wait. A request that started is not cut:
/// use `.timeout()` for that.
///
/// The order: a request with a higher [priority] goes first, then the one
/// that came first. A request gains 1 priority for each [aging] that it
/// waits, so a low priority does not wait for ever: priority 1 goes before
/// the requests of priority 0 that came less than [aging] before it.
///
/// A client that leaves while it waits is taken out of the queue. A client
/// that only closes its sending side counts as one that left (`503`).
///
/// The slot is free again when the controller ends, also with an error. For
/// a stream it is when the stream ends or the client leaves. After a
/// `.timeout()`, or when the client leaves during the run, the controller
/// still runs, so its slot is free when it ends. [maxRun] is the safety net
/// for a run that never ends.
///
/// Put it last, just before the controller, like `Route.lane` does. With
/// `.singleFlight()` or `.idempotent()`, call `.lane()` after it, so a
/// request that does not run the controller takes no slot. A
/// `RequestTimeout` must come before it, like `.timeout()` does: after the
/// lane it would give the slot back while the controller still runs.
class PriorityLane implements IDoxNextMiddleware {
  PriorityLane({
    required this.max,
    this.name,
    this.priority,
    this.defaultWait,
    this.maxWait = const Duration(minutes: 1),
    this.maxWaiting = 1000,
    this.aging = const Duration(seconds: 10),
    this.maxRun = const Duration(minutes: 5),
  }) {
    if (max < 1) throw ArgumentError.value(max, 'max', 'must be 1 or more');
    if (name?.isEmpty ?? false) {
      throw ArgumentError.value(name, 'name', 'must not be empty');
    }
    if (maxWaiting < 0) {
      throw ArgumentError.value(maxWaiting, 'maxWaiting', 'must be 0 or more');
    }
    for ((String, Duration) option in <(String, Duration)>[
      ('maxWait', maxWait),
      ('aging', aging),
      ('maxRun', maxRun),
    ]) {
      if (option.$2.inMilliseconds < 1) {
        throw ArgumentError.value(option.$2, option.$1, 'must be 1 ms or more');
      }
    }
    Duration? wait = defaultWait;
    if (wait != null && (wait.isNegative || wait > maxWait)) {
      throw ArgumentError.value(wait, 'defaultWait', 'must be 0 to maxWait');
    }
  }

  /// The request header with the deadline of the client, in ms.
  static const String header = 'X-Max-Wait-Ms';

  /// How many requests run at the same time, in each isolate.
  final int max;

  /// Routes with the same name share one lane. They need the same [max],
  /// [maxWaiting], [aging] and [maxRun].
  final String? name;

  /// The priority of a request, eg. from `req.auth`. Default: 0 for all.
  /// It runs for each request, also when nobody waits.
  ///
  /// Routes are sent to every isolate, so it must be a top-level or static
  /// function, or a function that captures nothing.
  final RequestPriority? priority;

  /// The deadline of a request with no [header]. Default: [maxWait].
  final Duration? defaultWait;

  /// The longest deadline. A longer one in [header] is cut to it.
  final Duration maxWait;

  /// How many requests can wait. One more gets `429` at once.
  final int maxWaiting;

  /// The wait that is worth 1 priority. A shorter time is more fair to a
  /// low priority, a longer time is better for a high one.
  final Duration aging;

  /// After this time a run no longer has its slot. The run is not cut, so
  /// more than [max] can then run. Set it longer than the slowest good run.
  final Duration maxRun;

  /// The lanes of this isolate. Not a field: this object is sent to new
  /// isolates with its route, and a request that waits can not be sent.
  static final Map<String, _Lane> _named = <String, _Lane>{};
  static final Expando<_Lane> _unnamed = Expando<_Lane>();

  _Lane get _lane {
    String? shared = name;
    if (shared == null) return _unnamed[this] ??= _Lane();
    return _named[shared] ??= _Lane();
  }

  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    // also when a slot is free: a mistake shows before the busy hour
    Duration wait = _deadline(req);
    int level = priority?.call(req) ?? 0;
    _Lane lane = _lane;
    bool waited = lane.running >= max || lane.waiting.isNotEmpty;
    if (!waited) {
      lane.running++;
    } else if (!await _turn(req, lane, wait, level)) {
      // the client left, or has its 503 of a `RequestTimeout`
      return DoxResponse(null).statusCode(HttpStatus.serviceUnavailable);
    }
    // no await between the slot and this line: the slot can not get lost
    _Run run = _Run(this, lane);
    bool streams = false;
    try {
      if (waited) await _afterWait(req);
      if (RequestState.peek(req.httpRequest)?.timedOut ?? false) {
        // the 503 is made, but a slow middleware did not send it yet
        return DoxResponse(null).statusCode(HttpStatus.serviceUnavailable);
      }
      DoxResponse res = await next();
      Object? content = res.getContent();
      if (content is Stream || content is StreamFile || req.responseTakenOver) {
        // the work goes on while the answer is sent
        Future<void> sent = req.httpRequest.response.done;
        streams = true;
        unawaited(sent.then(run.end, onError: run.end));
      }
      return res;
    } finally {
      if (!streams) run.end();
    }
  }

  /// eg. the claim of an `Idempotent` before the lane starts its time again
  static Future<void> _afterWait(DoxRequest req) async {
    List<Future<void> Function()>? steps = RequestState.peek(req.httpRequest)
        ?.afterWait;
    if (steps == null) return;
    for (Future<void> Function() step in steps) {
      await step();
    }
  }

  /// Wait for a slot. True: this request has one now. False: nobody waits
  /// for the answer any more. Throws the `429`.
  Future<bool> _turn(
    DoxRequest req,
    _Lane lane,
    Duration wait,
    int level,
  ) async {
    HttpRequest raw = req.httpRequest;
    // All requests gain priority at the same speed, so the order of two of
    // them never changes. One number says it: the time of arrival, earlier
    // for a higher priority. A double, so no priority is too large.
    int now = _Lane.clock.elapsedMicroseconds;
    double rank = now - level.toDouble() * aging.inMicroseconds;
    int place = lane.placeOf(rank);
    if (lane.waiting.length >= maxWaiting) {
      throw _refuse(raw, lane, lane.waiting.length, 'lane_full');
    }
    if (wait == Duration.zero || _expected(lane, place) > wait) {
      throw _refuse(raw, lane, place, 'lane_wait_too_long');
    }
    Future<void> left = DoxServer.adapter.clientLeft(raw);
    _Waiting me = _Waiting(lane, rank);
    // ponytail: a sorted list, so an insert moves up to [maxWaiting]
    // entries. Use a heap if queues of 100 000 are ever real.
    lane.waiting.insert(place, me);
    me.limit = Timer(wait, me.late);
    unawaited(left.then(me.leave, onError: me.leave));
    switch (await me.result.future) {
      case _Result.start:
        return true;
      case _Result.late:
        throw _refuse(raw, lane, lane.placeOf(rank), 'lane_wait_too_long');
      case _Result.left:
        RequestState.of(raw).refusedByLane = true;
        return false;
    }
  }

  /// the time until a request with [ahead] others before it can start
  Duration _expected(_Lane lane, int ahead) =>
      Duration(microseconds: (lane.runTime * (ahead + 1) / max).round());

  HttpStatusException _refuse(
    HttpRequest raw,
    _Lane lane,
    int ahead,
    String errorCode,
  ) {
    RequestState.of(raw).refusedByLane = true;
    // after maxWait, all that wait now have started or left
    int ms = math.min(
      _expected(lane, ahead).inMilliseconds,
      maxWait.inMilliseconds,
    );
    return HttpStatusException(
      HttpStatus.tooManyRequests,
      errorCode: errorCode,
      headers: <String, String>{
        HttpHeaders.retryAfterHeader: '${math.max(1, (ms / 1000).ceil())}',
      },
    );
  }

  static final RegExp _number = RegExp(r'^\d{1,15}$');

  Duration _deadline(DoxRequest req) {
    List<String>? sent = req.httpHeaders[header];
    if (sent == null) return defaultWait ?? maxWait;
    String text = sent.join(',').trim();
    if (!_number.hasMatch(text)) {
      throw BadRequestException(
        message: '$header must be a whole number of milliseconds',
      );
    }
    return Duration(
      milliseconds: math.min(int.parse(text), maxWait.inMilliseconds),
    );
  }
}

/// The slots and the queue of one lane, in one isolate.
class _Lane {
  static final Stopwatch clock = Stopwatch()..start();

  int running = 0;

  /// the requests that wait, the next one first
  final List<_Waiting> waiting = <_Waiting>[];

  /// the average time of the recent runs in microseconds, 0 before the
  /// first one ended
  double runTime = 0;

  /// Where a request with [rank] goes: after all with the same rank.
  int placeOf(double rank) {
    int low = 0;
    int high = waiting.length;
    while (low < high) {
      int middle = (low + high) >> 1;
      if (waiting[middle].rank <= rank) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  /// A run ended: its slot goes to the next request.
  void free(int max) {
    running--;
    while (running < max && waiting.isNotEmpty) {
      running++;
      waiting.first.finish(_Result.start);
    }
  }
}

enum _Result { start, late, left }

/// One request in the queue. It leaves the queue one time.
class _Waiting {
  _Waiting(this.lane, this.rank);

  final _Lane lane;
  final double rank;
  final Completer<_Result> result = Completer<_Result>();
  Timer? limit;

  void late() => finish(_Result.late);

  void leave([Object? _]) => finish(_Result.left);

  void finish(_Result how) {
    if (result.isCompleted) return;
    limit?.cancel();
    lane.waiting.remove(this);
    result.complete(how);
  }
}

/// One run of the controller. It gives its slot back one time.
class _Run {
  _Run(this.options, this.lane) {
    _limit = Timer(options.maxRun, end);
  }

  final PriorityLane options;
  final _Lane lane;
  final int _start = _Lane.clock.elapsedMicroseconds;
  late final Timer _limit;
  bool _ended = false;

  void end([Object? _]) {
    if (_ended) return;
    _ended = true;
    _limit.cancel();
    int time = _Lane.clock.elapsedMicroseconds - _start;
    // each new run counts for 1/8, so it follows a change in some runs and
    // one slow run does not close the queue
    lane.runTime = lane.runTime == 0
        ? time.toDouble()
        : lane.runTime + (time - lane.runTime) / 8;
    lane.free(options.max);
  }
}

/// Stops the start when a [PriorityLane] of [routes] can not work: two on
/// one route, a [RequestTimeout] after it, or one name with different
/// limits. Not exported.
void checkLanes(Iterable<RouteData> routes) {
  Map<String, PriorityLane> named = <String, PriorityLane>{};
  for (RouteData route in routes) {
    Object? items = route.controllers;
    if (items is! List<dynamic>) continue;
    List<PriorityLane> found = items.whereType<PriorityLane>().toList();
    if (found.length > 1) {
      // a request that has one slot and waits for the next one can block
      // the lane for ever
      throw StateError(
        'Route ${route.method} ${route.path} has PriorityLane '
        '${found.length} times. Keep one: remove it from the global, router '
        'or group middleware, or from the route.',
      );
    }
    for (PriorityLane lane in found) {
      if (items.skip(items.indexOf(lane)).any(_isTimeout)) {
        // its 503 would free the slot while the controller still runs
        throw StateError(
          'Route ${route.method} ${route.path} has a RequestTimeout after '
          'its PriorityLane, so more than max requests could run. Put the '
          'RequestTimeout before the lane, eg. with Route.timeout().',
        );
      }
      String? name = lane.name;
      if (name == null) continue;
      PriorityLane first = named[name] ??= lane;
      if (first.max == lane.max &&
          first.maxWaiting == lane.maxWaiting &&
          first.aging == lane.aging &&
          first.maxRun == lane.maxRun) {
        continue;
      }
      throw StateError(
        'Route ${route.method} ${route.path}: the lane "$name" has other '
        'limits on another route. Give all its routes the same max, '
        'maxWaiting, aging and maxRun, or use another name.',
      );
    }
  }
}

bool _isTimeout(dynamic item) => item is RequestTimeout;
