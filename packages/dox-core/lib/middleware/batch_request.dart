import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart';
import 'package:dox_core/http/http_error_handler.dart' show renderError;
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/middleware/server_timing.dart'
    show serverTimingOn, timeHandler;
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:dox_validation/dox_validation.dart' as dv;

/// Runs the controller one time for many requests. Each client sends one
/// request with one `@Dto`. The controller gets a list of them, and gives a
/// list of answers: answer `i` goes to request `i`.
///
/// ```
/// Route.post('/embed', (EmbedController c) => c.embed).batch(max: 64);
///
/// Future<List<Vector>> embed(List<EmbedDto> items) async { ... }
/// ```
///
/// Use it on a hot route where one call for many items is cheaper than
/// many calls: a model on a GPU, a bulk insert, a bulk call to another
/// service. On a route with little traffic each batch has one request.
///
/// A batch starts at once. The requests that arrive while it runs are the
/// next batch, so there is no fixed wait. With [wait], a batch that is not
/// full waits that long for more requests when no batch runs.
///
/// The controller takes one `List` of a `@Dto` class, and `@Inject`
/// classes. It runs for many requests, so it can not take a `DoxRequest`
/// or a path param. What it needs of a request must be in the DTO.
///
/// What each request gets:
/// - its own checks before it waits: the middleware of the route and the
///   DTO validation. A bad request gets its `422` and is not in the list.
/// - its own answer. An answer that is an `Exception`, an `Error` or an
///   http exception is thrown for that request only, eg.
///   `HttpStatusException(409)`.
/// - the same error, when the controller throws or gives a list of another
///   length. The error is reported one time. See [retryOneByOne].
///
/// A request is not in a batch when its client left, or when its
/// `RequestTimeout` passed while it waited.
///
/// A call of the controller is for many requests, so it runs in the zone
/// of the first request of its batch. What a middleware keeps in the zone
/// (a transaction, a trace) is of that request only.
///
/// Each isolate has its own batches, and runs one batch of a route at a
/// time. Put it last, just before the controller, like `Route.batch` does.
class BatchRequest implements IDoxNextMiddleware {
  BatchRequest({
    this.max = 64,
    this.wait,
    this.maxWaiting = 1000,
    this.retryOneByOne = false,
    this.maxRun = const Duration(minutes: 5),
  }) {
    if (max < 1) throw ArgumentError.value(max, 'max', 'must be 1 or more');
    if (maxWaiting < max) {
      throw ArgumentError.value(maxWaiting, 'maxWaiting', 'must be >= max');
    }
    Duration? wait = this.wait;
    if (wait != null && wait.inMicroseconds < 1) {
      throw ArgumentError.value(wait, 'wait', 'must be more than zero');
    }
    if (maxRun.inMicroseconds < 1) {
      throw ArgumentError.value(maxRun, 'maxRun', 'must be more than zero');
    }
  }

  /// the most requests in one call of the controller
  final int max;

  /// How long a batch that is not full waits for more requests, when no
  /// batch runs. Null: no wait.
  final Duration? wait;

  /// How many requests can wait for a batch. Over it, a request gets `429`.
  final int maxWaiting;

  /// When the controller throws for a batch, run it again for each request
  /// alone. So one bad row does not fail the 63 others of a bulk insert.
  /// Only for a controller that did nothing when it throws, like an insert
  /// in a transaction: what a failed call did, a second call does again.
  /// A list of the wrong length is not a throw: the work is done, so
  /// nothing runs again.
  final bool retryOneByOne;

  /// How long one call of the controller can take. After it, the requests
  /// of the batch get `503` and the next batch starts, also when the call
  /// still runs. So one call that never ends does not block the route.
  final Duration maxRun;

  /// The queue of each route. Not a field: this object is sent to new
  /// isolates with its route, and a queue can not be sent.
  static final Expando<_Queue> _queues = Expando<_Queue>();

  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    ControllerPlan plan = req.route.handler!;
    Object item = await Dox().validator.validateDto(req, plan.batchDto!);
    _Queue queue = _queues[plan] ??= _Queue();
    if (queue.waiting.length >= maxWaiting) {
      // those that left or timed out wait for nothing
      queue.waiting.removeWhere(_skip);
    }
    if (queue.waiting.length >= maxWaiting) {
      throw HttpStatusException(
        HttpStatus.tooManyRequests,
        errorCode: 'batch_full',
        headers: <String, String>{HttpHeaders.retryAfterHeader: '1'},
      );
    }
    HttpRequest raw = req.httpRequest;
    _Waiting me = _Waiting(item, raw, RequestState.of(raw));
    Future<void> left = DoxServer.adapter.clientLeft(raw);
    unawaited(left.then(me.leave, onError: me.leave));
    // Nothing ran yet: a `SingleFlight` before it must not give the answer
    // of a request that is skipped to the requests that wait for it.
    me.state.heldByLane = true;
    queue.waiting.add(me);
    _schedule(queue, plan);
    // for `ServerTiming`, the wait and the call are the time of the handler
    Object? answer = serverTimingOn()
        ? await timeHandler(() => me.answer.future)
        : await me.answer.future;
    if (answer is _Skipped) {
      // nobody reads it: the client left, or has its 503 already
      return DoxResponse(null).statusCode(HttpStatus.serviceUnavailable);
    }
    if (answer is _SameError) {
      // the first request of the batch reported it
      DoxResponse res = asResponse(
        renderError(raw, answer.error, answer.stackTrace, report: false),
      );
      markErrorAnswer(res);
      return res;
    }
    return asResponse(answer);
  }

  void _schedule(_Queue queue, ControllerPlan plan) {
    if (queue.running || queue.scheduled) return;
    Duration? wait = this.wait;
    if (wait == null || queue.waiting.length >= max) {
      // a microtask: the requests of one read of the sockets go together
      queue.scheduled = true;
      scheduleMicrotask(() => _run(queue, plan));
    } else {
      queue.timer ??= Timer(wait, () => _run(queue, plan));
    }
  }

  Future<void> _run(_Queue queue, ControllerPlan plan) async {
    queue.scheduled = false;
    queue.timer?.cancel();
    queue.timer = null;
    if (queue.running) return;
    queue.running = true;
    try {
      // What waits when a batch ends had its wait already: no timer again.
      while (queue.waiting.isNotEmpty) {
        List<_Waiting> batch = _take(queue);
        try {
          await _call(plan, batch, report: true);
        } catch (error, stackTrace) {
          // Should not occur. No request must wait for ever.
          for (_Waiting one in batch) {
            if (one.answer.isCompleted) continue;
            one.answer.complete(_SameError(error, stackTrace));
          }
        }
      }
    } finally {
      queue.running = false;
    }
  }

  /// True when [one] wants no answer any more: it gets none, and is not in
  /// a batch.
  static bool _skip(_Waiting one) {
    if (!one.left && !one.state.timedOut) return false;
    one.state.heldByLane = true;
    if (!one.answer.isCompleted) one.answer.complete(const _Skipped());
    return true;
  }

  /// The next batch of [queue]: at most [max] requests that still want an
  /// answer.
  List<_Waiting> _take(_Queue queue) {
    List<_Waiting> batch = <_Waiting>[];
    int taken = 0;
    while (taken < queue.waiting.length && batch.length < max) {
      _Waiting one = queue.waiting[taken++];
      if (_skip(one)) continue;
      one.state.heldByLane = false;
      batch.add(one);
    }
    // ponytail: moves up to [maxWaiting] entries. A ListQueue if queues of
    // 100 000 are ever real.
    queue.waiting.removeRange(0, taken);
    return batch;
  }

  /// Run the controller for [batch], and give each request its answer.
  /// [report] is true while no error of this batch was reported.
  /// Gives [report] for the calls after this one.
  Future<bool> _call(
    ControllerPlan plan,
    List<_Waiting> batch, {
    required bool report,
  }) async {
    int count = batch.length;
    if (count == 0) return report;
    Object? result;
    bool late = false;
    try {
      // In the zone of the first request, not of the request that started
      // the queue long ago: its transaction or trace is over.
      Completer<Object?> done = Completer<Object?>();
      Timer limit = Timer(maxRun, () {
        if (done.isCompleted) return;
        late = true;
        done.complete(null);
      });
      // Not Future.timeout: the future has the type of the controller. The
      // listener is made in the zone too: an error does not go from one
      // error zone (`runZonedGuarded` in a middleware) to another.
      batch.first.zone.run(() {
        unawaited(
          Future<Object?>.sync(
            () =>
                plan.callBatch(<Object>[for (_Waiting one in batch) one.item]),
          ).then(
            (Object? value) {
              if (!done.isCompleted) done.complete(value);
            },
            onError: (Object error, StackTrace stackTrace) {
              // after [maxRun] nobody waits for it
              if (!done.isCompleted) done.completeError(error, stackTrace);
            },
          ),
        );
      });
      try {
        result = await done.future;
      } finally {
        limit.cancel();
      }
    } catch (error, stackTrace) {
      if (!retryOneByOne || count == 1) {
        return _fail(batch, error, stackTrace, report);
      }
      if (report && _isReported(error)) {
        // also when each request works alone: a bulk call that always
        // fails must show
        try {
          // in the zone of a request of this batch, for its trace
          batch.first.zone.run(
            () => ExceptionHandler.reportVia(
              Dox().config.exceptionHandler,
              error,
              stackTrace,
              batch.first.raw,
            ),
          );
        } catch (handlerError, handlerStack) {
          Logger.danger(
            'ExceptionHandler failed: $handlerError\n$handlerStack',
            null,
            'error',
          );
        }
        report = false;
      }
      for (_Waiting one in batch) {
        // the last ones waited the longest
        if (_skip(one)) continue;
        report = await _call(plan, <_Waiting>[one], report: report);
      }
      return report;
    }
    if (late) {
      return _fail(
        batch,
        HttpStatusException(
          HttpStatus.serviceUnavailable,
          errorCode: 'batch_too_long',
        ),
        StackTrace.current,
        report,
      );
    }
    // Not in the try: the controller did its work, so a retry would do it
    // two times.
    List<Object?>? answers;
    try {
      if (result is List<Object?> && result.length == count) {
        answers = List<Object?>.of(result);
      }
    } catch (_) {
      // a lazy list that throws on a read
    }
    // A middleware changes the response of its request (a cookie, a 304):
    // with one object for two requests, a client gets what is for another.
    Set<DoxResponse> responses = Set<DoxResponse>.identity();
    bool shared =
        answers?.any(
          (Object? answer) => answer is DoxResponse && !responses.add(answer),
        ) ??
        false;
    if (answers == null || shared) {
      return _fail(
        batch,
        StateError(
          shared
              ? 'A batch controller gave the same DoxResponse for two '
                    'requests. Make a new one for each request.'
              : 'A batch controller must give a List with one answer for '
                    'each request ($count), in the same order.',
        ),
        StackTrace.current,
        report,
      );
    }
    for (int i = 0; i < count; i++) {
      Object? answer = answers[i];
      if (answer is Exception || answer is Error || answer is IHttpException) {
        batch[i].answer.completeError(answer!, StackTrace.current);
      } else {
        batch[i].answer.complete(answer);
      }
    }
    return report;
  }

  /// Give [error] to all of [batch]. The first request reports it, when
  /// [report] is true. Gives [report] for the calls after this one.
  static bool _fail(
    List<_Waiting> batch,
    Object error,
    StackTrace stackTrace,
    bool report,
  ) {
    for (int i = 0; i < batch.length; i++) {
      if (i == 0 && report) {
        batch[i].answer.completeError(error, stackTrace);
      } else {
        batch[i].answer.complete(_SameError(error, stackTrace));
      }
    }
    return report && !_isReported(error);
  }

  /// False for an error that Dox does not report: a 4xx is the fault of
  /// the client.
  static bool _isReported(Object error) =>
      error is! dv.ValidationException &&
      (error is! IHttpException || error.code >= 500);
}

/// the answer of a request that was not in a batch
class _Skipped {
  const _Skipped();
}

/// the error of a batch, for the requests that do not report it
class _SameError {
  const _SameError(this.error, this.stackTrace);

  final Object error;
  final StackTrace stackTrace;
}

/// one request that waits for its batch
class _Waiting {
  _Waiting(this.item, this.raw, this.state);

  final Object item;
  final HttpRequest raw;
  final RequestState state;

  /// the zone of the request
  final Zone zone = Zone.current;
  final Completer<Object?> answer = Completer<Object?>();

  /// the client closed the connection, or the answer is out
  bool left = false;

  void leave([Object? _, Object? _]) => left = true;
}

/// the requests of one route that wait, in one isolate
class _Queue {
  final List<_Waiting> waiting = <_Waiting>[];
  bool running = false;
  bool scheduled = false;
  Timer? timer;
}

/// Stops the start when a [BatchRequest] of [routes] can not work. Not exported.
void checkBatches(Iterable<RouteData> routes) {
  for (RouteData route in routes) {
    Object? items = route.controllers;
    if (items is! List<dynamic>) continue;
    List<BatchRequest> found = items.whereType<BatchRequest>().toList();
    if (found.isEmpty) continue;
    String where = 'Route ${route.method} ${route.path}';
    if (found.length > 1 ||
        items.length < 2 ||
        !identical(items[items.length - 2], found.first)) {
      throw StateError(
        '$where: BatchRequest must be one time on the route, just before the '
        'controller. Call .batch() last, after .idempotent() and .lane().',
      );
    }
    ControllerPlan? plan = route.handler;
    bool onlyList =
        plan != null &&
        plan.binders.isEmpty &&
        plan.args.every(
          (ControllerArg arg) =>
              arg.kind == ArgKind.batch || arg.kind == ArgKind.inject,
        );
    if (plan?.batchDto == null || !onlyList) {
      throw StateError(
        '$where: a batch controller takes one List of a @Dto class, like '
        '(List<EmbedDto> items), and @Inject classes. It runs for many '
        'requests, so it can not take a DoxRequest or a path param.',
      );
    }
    if (!ControllerTypes.givesList(plan.fn)) {
      throw StateError(
        '$where: a batch controller must give a List with one answer for '
        'each request, like Future<List<Vector>>. For no answer, give a '
        'list of null.',
      );
    }
  }
}
