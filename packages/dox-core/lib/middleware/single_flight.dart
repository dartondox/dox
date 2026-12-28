import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart'
    show isErrorAnswer, markErrorAnswer;
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/http/response/dox_response.dart' show loadResponse;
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
/// `Host`, user and [headers]. The user is the value of [user], or the id
/// of `req.auth`. For a guest, the `Authorization`, `Cookie` and
/// `X-Api-Key` headers must be the same. A logged-in user with no id is an
/// error (`500`): set [user] then.
///
/// The answer must depend on nothing else. When the controller reads
/// another header, eg. `Accept` or `Accept-Language`, add it to [headers].
/// Do not use it for an answer with session data or a CSRF token: one user
/// can have two sessions, and all guests with no cookie are the same guest.
///
/// What a waiting request gets:
/// - the status, headers and body of the `DoxResponse`. Headers that the
///   controller sets on `httpRequest.response` are not copied.
/// - the same error, when the controller throws or gives a 5xx. So a
///   backend that is down gets one call, not one for each request. The
///   error is reported one time.
///
/// A waiting request runs the controller itself when the answer can not be
/// shared: a stream, a file, a WebSocket, an answer that the controller
/// sends itself (`DoxRequest.takeOverResponse`), an answer that sets a
/// cookie, or a `206`, `304`, `412` or `416` (they answer the headers of
/// one client).
///
/// These requests never wait and are never waited for: another method than
/// `GET` and `HEAD`, and a request with a body.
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

  /// Tells who the user is. Default: the id of `req.auth`. Set it when the
  /// app has its own login, or an auth class with no `id()`. Null means a
  /// guest, also when `req.auth` is set. Two users must never get the same
  /// text.
  ///
  /// Routes are sent to every isolate, so it must be a top-level or static
  /// function, or a function that captures nothing.
  final RequestUser? user;

  /// More request headers that must be the same, eg. `Accept-Language`.
  final List<String> headers;

  /// How many requests can wait for one run. Over it, a request runs the
  /// controller itself.
  final int maxWaiting;

  /// How long requests can wait for one run, from its start. After it, the
  /// waiting requests run the controller themselves, and a new request
  /// starts a new run. So one run that never ends does not block the route.
  final Duration maxWait;

  /// The runs that new requests can wait for. Not a field: this object is
  /// sent to new isolates with its route, and a run can not be sent.
  static final Expando<Map<String, _Run>> _runsOf =
      Expando<Map<String, _Run>>();

  Map<String, _Run> get _runs => _runsOf[this] ??= <String, _Run>{};

  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    HttpRequest raw = req.httpRequest;
    if ((req.method != 'GET' && req.method != 'HEAD') || _hasBody(raw)) {
      return next();
    }
    String key = _key(req);
    _Run? run = _runs[key];
    if (run == null || run.first.timedOut) return _lead(req, next, key);
    if (run.waiting >= maxWaiting) return next();
    run.waiting++;
    Map<String, Object?>? answer = await run.answer.future;
    if (answer != null) {
      DoxResponse copy = loadResponse(answer);
      if (run.failed) markErrorAnswer(copy);
      return copy;
    }
    if (RequestState.peek(raw)?.timedOut ?? false) {
      // the client has its 503 already: do no work for nobody
      return DoxResponse(null).statusCode(HttpStatus.serviceUnavailable);
    }
    return next();
  }

  /// Run the controller, and give its answer to the requests that wait.
  Future<DoxResponse> _lead(DoxRequest req, Next next, String key) async {
    _Run run = _runs[key] = _Run(RequestState.of(req.httpRequest));
    Timer limit = Timer(maxWait, () => _end(key, run, null));
    Map<String, Object?>? answer;
    try {
      DoxResponse res = await next();
      // no request waits: make no copy
      if (run.waiting > 0 && !run.answer.isCompleted) {
        run.failed = isErrorAnswer(res);
        answer = _copy(req, res);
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
    if (!run.answer.isCompleted) run.answer.complete(answer);
  }

  /// [res] for the waiting requests, or null when they can not share it
  static Map<String, Object?>? _copy(DoxRequest req, DoxResponse res) {
    Map<String, Object?>? answer;
    try {
      answer = SameRequest.copyAnswer(req, res, errors: true);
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
    // Two guests with no cookie are the same guest here. With the cookie of
    // the other one (eg. a new cart) they would share it from then on.
    for (String name in (answer['headers'] as Map<String, Object?>).keys) {
      if (name.toLowerCase() == HttpHeaders.setCookieHeader) return null;
    }
    return answer;
  }

  String _key(DoxRequest req) {
    StringBuffer key = StringBuffer();
    for (String part in SameRequest.parts(
      req,
      user: user,
      headers: headers,
      option: 'singleFlight',
      everyone: sameForEveryone,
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

  int waiting = 0;

  /// the answer was made from an error
  bool failed = false;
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
