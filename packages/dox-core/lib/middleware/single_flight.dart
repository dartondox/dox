import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart'
    show isErrorAnswer, markErrorAnswer;
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/http/response/dox_response.dart' show loadResponse;
import 'package:dox_core/middleware/priority_lane.dart'
    show arriveAtLane, joinInLane, refuseMerged;
import 'package:dox_core/middleware/same_request.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/server/dox_server.dart';

/// Merges identical `GET` requests that arrive at the same time. The first
/// one runs the controller. The others wait, and get a copy of its answer.
/// So when a cache entry ends, 500 requests make one slow query, not 500.
///
/// ```
/// Route.get('/report', controller.index).singleFlight();
/// Route.get('/prices', <dynamic>[
///   SingleFlight(sameForEveryone: true),
///   controller.prices,
/// ]);
/// ```
///
/// It is not a cache: when the run ends nothing is kept, and the next
/// request runs the controller again. Each isolate merges its own
/// requests, so an app with 4 isolates can run the controller 4 times.
///
/// Requests are identical when they have the same method, path, query,
/// `Host`, `req.expectsJson()`, user and [headers]. The user is the value
/// of [user]. When it is not set, the id of `req.auth` and the
/// `Authorization`, `Cookie` and `X-Api-Key` headers must be the same: two
/// tokens of one user can have different abilities. A logged-in user with
/// no id is an error (`500`): set [user] then.
///
/// The answer must depend on nothing else. When the controller reads
/// another header, eg. `Accept-Language`, add it to [headers]. If the
/// answer names the header in `Vary`, it is only shared with requests that
/// have the same value there, but [headers] is better: then the requests
/// with the other value are merged too. Do not use it for an answer with
/// session data or a CSRF token: all guests with no cookie are the same
/// guest.
///
/// What a waiting request gets:
/// - the status, headers and body of the `DoxResponse`. Headers that the
///   controller sets on `httpRequest.response` are not copied.
///   `getContent()` gives all of them the same object, so a middleware or
///   a `responseHandler` must not change it: set a new value with
///   `content(...)`.
/// - the same error, when the controller throws or gives a 5xx. So a
///   backend that is down gets one call, not one for each request. The
///   error is reported one time.
///
/// A waiting request runs the controller itself when the answer can not be
/// shared: a stream, a file, a WebSocket, an answer that the controller
/// sends itself (`DoxRequest.takeOverResponse`), an answer that sets a
/// cookie, an answer with `Vary: *`, or a `206`, `304`, `412` or `416`
/// (they answer the headers of one client).
///
/// These requests never wait and are never waited for: another method than
/// `GET` and `HEAD`, a request with a body, and an Inertia request (its
/// `X-Inertia` headers select a part of the page).
///
/// It does nothing on a route with `.lane(resumable: true)`, also for a JSON
/// answer: there the stream merges the requests, by its key.
///
/// Put it last, just before the controller, like `Route.singleFlight`
/// does. Then auth and rate limits run for every request, and each one has
/// its own `RequestTimeout`. After a timeout of the first request, new
/// requests do not wait for its run any more.
class SingleFlight implements IDoxNextMiddleware {
  SingleFlight({
    this.sameForEveryone = false,
    this.user,
    this.headers = const <String>[],
    this.maxWaiting = 1000,
    this.maxWait = const Duration(seconds: 30),
  }) {
    if (sameForEveryone && user != null) {
      throw ArgumentError(
        'SingleFlight: set user or sameForEveryone, not the two',
      );
    }
    if (maxWaiting < 1) {
      throw ArgumentError.value(maxWaiting, 'maxWaiting', 'must be 1 or more');
    }
    if (maxWait.inMilliseconds < 1) {
      throw ArgumentError.value(maxWait, 'maxWait', 'must be 1 ms or more');
    }
  }

  /// true: the user is not compared, so all users share one run. Only for
  /// public data. If the answer has anything of one user in it (a name, a
  /// price for that user, data that needs a permission), other users and
  /// guests get to see it.
  final bool sameForEveryone;

  /// Tells who the user is. Default: the id and the login headers of
  /// `req.auth`. With it, the login headers of a user are not compared, so
  /// put the abilities of a token in the text when they change the answer.
  /// Set it when the app has its own login, or an auth class with no
  /// `id()`. Null means a guest, also when `req.auth` is set. Two users
  /// must never get the same text.
  ///
  /// Routes are sent to every isolate, so it must be a top-level or static
  /// function, or a function that captures nothing.
  final RequestUser? user;

  /// More request headers that must be the same, eg. `Accept-Language`.
  final List<String> headers;

  /// How many requests can wait for one run. Over it, a request runs the
  /// controller itself.
  final int maxWaiting;

  /// How long requests can wait for one run, from its start. The wait in a
  /// `Route.lane` before it does not count. After it, the waiting requests
  /// run the controller themselves, and a new request starts a new run. So
  /// one run that never ends does not block the route.
  final Duration maxWait;

  /// The runs that new requests can wait for. Not a field: this object is
  /// sent to new isolates with its route, and a run can not be sent.
  static final Expando<Map<String, _Run>> _runsOf =
      Expando<Map<String, _Run>>();

  Map<String, _Run> get _runs => _runsOf[this] ??= <String, _Run>{};

  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    HttpRequest raw = req.httpRequest;
    if ((req.method != 'GET' && req.method != 'HEAD') ||
        req.httpHeaders['x-inertia'] != null ||
        _hasBody(raw)) {
      return next();
    }
    PriorityLane? lane = req.route.laneOfMerge;
    // Its answer is a stream, which can not be shared. The stream itself
    // merges the requests, by its key.
    if ((lane ?? RequestState.peek(raw)?.lane)?.resumable ?? false) {
      return next();
    }
    // for each request: the first one must not share its 400
    if (lane != null) arriveAtLane(lane, req);
    String key = _key(req);
    _Run? run;
    Map<String, Object?>? answer;
    do {
      run = _runs[key];
      if (run == null || run.first.timedOut) {
        return _lead(req, next, key, lane);
      }
      if (run.waiting >= maxWaiting) return next();
      if (lane != null && !run.begun!.isCompleted) {
        joinInLane(lane, req, run.first);
      }
      run.waiting++;
      if (lane != null) await _untilStart(run, lane, req);
      answer = await run.answer.future;
      if (RequestState.peek(raw)?.timedOut ?? false) {
        // the client has its 503 already: do no work for nobody
        return DoxResponse(null).statusCode(HttpStatus.serviceUnavailable);
      }
      // A lane refused the first request, or a `BatchRequest` skipped it, so
      // nothing ran. One of those that wait is the new first one, and the
      // others wait for it. The deadline of each one counts from its own
      // arrival, so this ends. Not after [maxWait]: then the first request
      // can still be in a queue, and all of them run the controller.
    } while (answer == null && run.first.heldByLane && !run.expired);
    if (answer == null || !run.fits(req)) return next();
    DoxResponse copy = loadResponse(answer);
    if (run.failed) markErrorAnswer(copy);
    return copy;
  }

  /// Wait until [run] starts or ends. Throws the `429` of [lane] when the
  /// deadline of [req] passes before.
  static Future<void> _untilStart(
    _Run run,
    PriorityLane lane,
    DoxRequest req,
  ) async {
    try {
      await run.begun?.future.timeout(arriveAtLane(lane, req));
    } on TimeoutException {
      run.waiting--;
      throw refuseMerged(lane);
    }
  }

  /// Run the controller, and give its answer to the requests that wait.
  Future<DoxResponse> _lead(
    DoxRequest req,
    Next next,
    String key,
    PriorityLane? lane,
  ) async {
    RequestState state = RequestState.of(req.httpRequest);
    _Run run = _runs[key] = _Run(state);
    void end() {
      run.expired = true;
      _end(key, run, null);
    }

    // the wait in the lane does not count, and has its own limit
    Timer limit = Timer(lane == null ? maxWait : maxWait + lane.maxWait, end);
    if (lane != null) {
      run.begun = Completer<void>();
      void begin(bool waited) {
        run.begin();
        limit.cancel();
        limit = Timer(maxWait, end);
      }

      (state.onLaneStart ??= <FutureOr<void> Function(bool waited)>[]).add(
        begin,
      );
    }
    Map<String, Object?>? answer;
    try {
      DoxResponse res = await next();
      // no request waits: make no copy. A lane refused only this request:
      // the others can have more time.
      if (run.waiting > 0 && !run.answer.isCompleted && !state.heldByLane) {
        run.failed = isErrorAnswer(res);
        answer = _copy(req, res, run);
      }
      return res;
    } finally {
      limit.cancel();
      _end(key, run, answer);
    }
  }

  void _end(String key, _Run run, Map<String, Object?>? answer) {
    // after a timeout, a newer run can have the key
    if (identical(_runs[key], run)) _runs.remove(key);
    run.begin();
    if (!run.answer.isCompleted) run.answer.complete(answer);
  }

  /// [res] for the waiting requests, or null when they can not share it
  static Map<String, Object?>? _copy(
    DoxRequest req,
    DoxResponse res,
    _Run run,
  ) {
    Map<String, Object?>? answer;
    try {
      answer = SameRequest.copyAnswer(req, res, inMemory: true);
    } catch (_) {
      // eg. an answer that is not JSON: each request reports its own 500
      return null;
    }
    if (answer == null) return null;
    switch (answer['status']) {
      case HttpStatus.partialContent ||
          HttpStatus.notModified ||
          HttpStatus.preconditionFailed ||
          HttpStatus.requestedRangeNotSatisfiable:
        return null;
    }
    Set<String> vary = <String>{};
    for (MapEntry<String, Object?> header
        in (answer['headers'] as Map<String, Object?>).entries) {
      String name = header.key.toLowerCase();
      // Two guests with no cookie are the same guest here. With the cookie
      // of the other one (eg. a new cart) they would share it from then on.
      if (name == HttpHeaders.setCookieHeader) return null;
      if (name != HttpHeaders.varyHeader) continue;
      Object? value = header.value;
      vary.addAll(_names(value is List<String> ? value : <String>['$value']));
    }
    // A middleware or the controller can set it on the response itself.
    // `Origin` there is from the CORS headers, which each request has of
    // its own.
    vary.addAll(
      _names(
        req.httpRequest.response.headers[HttpHeaders.varyHeader] ??
            const <String>[],
      ).where((String name) => name != 'origin'),
    );
    if (vary.contains('*')) return null;
    for (String name in vary) {
      run.vary[name] = _Run.sent(req, name);
    }
    return answer;
  }

  /// the header names in the `Vary` [values], in lower case
  static Iterable<String> _names(List<String> values) => values
      .join(',')
      .split(',')
      .map((String name) => name.trim().toLowerCase())
      .where((String name) => name.isNotEmpty);

  String _key(DoxRequest req) {
    // JSON or a page: many controllers and the error pages read it
    StringBuffer key = StringBuffer(req.expectsJson() ? 'json ' : 'page ');
    for (String part in SameRequest.parts(
      req,
      user: user,
      headers: headers,
      option: 'singleFlight',
      everyone: sameForEveryone,
      compareLogin: true,
    )) {
      // the length first, so text can not move from one part to the next
      key
        ..write(part.length)
        ..write(':')
        ..write(part);
    }
    return key.toString();
  }

  static bool _hasBody(HttpRequest raw) {
    if (!SameRequest.mayHaveBody(raw)) return false;
    // an HTTP/2 request with no length: the server knows
    return DoxServer.adapter.heldBody(raw)?.isNotEmpty ?? true;
  }
}

/// One run of the controller, and the requests that wait for it.
class _Run {
  _Run(this.first);

  /// the state of the request that runs the controller
  final RequestState first;

  /// null: the waiting requests run the controller themselves
  final Completer<Map<String, Object?>?> answer =
      Completer<Map<String, Object?>?>();

  /// Completes when the lane of the route starts the run, or when the run
  /// ends. Null for a route with no lane.
  Completer<void>? begun;

  void begin() {
    Completer<void>? wait = begun;
    if (wait != null && !wait.isCompleted) wait.complete();
  }

  int waiting = 0;

  /// the answer was made from an error
  bool failed = false;

  /// `maxWait` passed before the run ended
  bool expired = false;

  /// the headers that `Vary` of the answer names, with the values of the
  /// first request
  final Map<String, String> vary = <String, String>{};

  /// true when [req] has the same values for the headers in [vary]
  bool fits(DoxRequest req) {
    for (MapEntry<String, String> header in vary.entries) {
      if (sent(req, header.key) != header.value) return false;
    }
    return true;
  }

  static String sent(DoxRequest req, String name) =>
      (req.httpHeaders[name] ?? const <String>[]).join(',');
}

/// Stops the start when a [SingleFlight] of [routes] can not work: on a
/// route that is not a `GET`, or two times on one route. Not exported.
void checkSingleFlights(Iterable<RouteData> routes) {
  for (RouteData route in routes) {
    Object? items = route.controllers;
    if (items is! List<dynamic>) continue;
    int count = items.whereType<SingleFlight>().length;
    if (count == 0) continue;
    if (route.method != 'GET') {
      throw StateError(
        'Route ${route.method} ${route.path}: SingleFlight is for GET routes '
        'only. A ${route.method} request must run each time. Remove it from '
        'the route, or from its global, router or group middleware.',
      );
    }
    if (count > 1) {
      // the same object two times would wait for itself
      throw StateError(
        'Route ${route.method} ${route.path} has SingleFlight $count times. '
        'Keep one: remove it from the global, router or group middleware, '
        'or from the route.',
      );
    }
  }
}
