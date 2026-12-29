import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart';
import 'package:dox_core/http/http_error_handler.dart' show renderError;
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/server/dox_server.dart';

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
/// - its own answer. An answer that is an `Exception` or an `Error` is
///   thrown for that request only, eg. `HttpStatusException(409)`.
/// - the same error, when the controller throws or gives a list of another
///   length. The error is reported one time. See [retryOneByOne].
///
/// A request is not in a batch when its client left, or when its
/// `RequestTimeout` passed while it waited.
///
/// Each isolate has its own batches, and runs one batch of a route at a
/// time. Put it last, just before the controller, like `Route.batch` does.
class Batch implements IDoxNextMiddleware {
  Batch({
    this.max = 64,
    this.wait,
    this.maxWaiting = 1000,
    this.retryOneByOne = false,
  }) {
    if (max < 1) throw ArgumentError.value(max, 'max', 'must be 1 or more');
    if (maxWaiting < max) {
      throw ArgumentError.value(maxWaiting, 'maxWaiting', 'must be >= max');
    }
    Duration? wait = this.wait;
    if (wait != null && wait.inMicroseconds < 1) {
      throw ArgumentError.value(wait, 'wait', 'must be more than zero');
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
  final bool retryOneByOne;

  /// The queue of each route. Not a field: this object is sent to new
  /// isolates with its route, and a queue can not be sent.
  static final Expando<_Queue> _queues = Expando<_Queue>();

  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    ControllerPlan plan = req.route.handler!;
    Object item = await Dox().validator.validateDto(req, plan.batchDto!);
    _Queue queue = _queues[plan] ??= _Queue();
    if (queue.waiting.length >= maxWaiting) {
      throw HttpStatusException(
        HttpStatus.tooManyRequests,
        errorCode: 'batch_full',
        headers: <String, String>{HttpHeaders.retryAfterHeader: '1'},
      );
    }
    HttpRequest raw = req.httpRequest;
    _Waiting me = _Waiting(item, RequestState.of(raw));
    Future<void> left = DoxServer.adapter.clientLeft(raw);
    unawaited(left.then(me.leave, onError: me.leave));
    queue.waiting.add(me);
    _schedule(queue, plan);
    Object? answer = await me.answer.future;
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
        await _call(plan, _take(queue), report: true);
      }
    } finally {
      queue.running = false;
    }
  }

  /// The next batch of [queue]: at most [max] requests that still want an
  /// answer.
  List<_Waiting> _take(_Queue queue) {
    List<_Waiting> batch = <_Waiting>[];
    int taken = 0;
    while (taken < queue.waiting.length && batch.length < max) {
      _Waiting one = queue.waiting[taken++];
      if (one.left || one.state.timedOut) {
        one.answer.complete(const _Skipped());
      } else {
        batch.add(one);
      }
    }
    // ponytail: moves up to [maxWaiting] entries. A ListQueue if queues of
    // 100 000 are ever real.
    queue.waiting.removeRange(0, taken);
    return batch;
  }

  /// Run the controller for [batch], and give each request its answer.
  /// With [report] false, an error of the call is not reported again.
  /// True when the call failed.
  Future<bool> _call(
    ControllerPlan plan,
    List<_Waiting> batch, {
    required bool report,
  }) async {
    int count = batch.length;
    if (count == 0) return false;
    List<Object?> answers;
    try {
      Object? result = await plan.callBatch(<Object>[
        for (_Waiting one in batch) one.item,
      ]);
      if (result is! List<Object?> || result.length != count) {
        throw StateError(
          'A batch controller must give a List with one answer for each '
          'request ($count), in the same order.',
        );
      }
      answers = result;
    } catch (error, stackTrace) {
      if (retryOneByOne && count > 1) {
        // the same failure for each row would fill the log: report the
        // first row that fails
        for (_Waiting one in batch) {
          if (await _call(plan, <_Waiting>[one], report: report)) {
            report = false;
          }
        }
        return true;
      }
      for (int i = 0; i < count; i++) {
        if (i == 0 && report) {
          batch[i].answer.completeError(error, stackTrace);
        } else {
          batch[i].answer.complete(_SameError(error, stackTrace));
        }
      }
      return true;
    }
    for (int i = 0; i < count; i++) {
      Object? answer = answers[i];
      if (answer is Exception || answer is Error) {
        batch[i].answer.completeError(answer!, StackTrace.current);
      } else {
        batch[i].answer.complete(answer);
      }
    }
    return false;
  }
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
  _Waiting(this.item, this.state);

  final Object item;
  final RequestState state;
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

/// Stops the start when a [Batch] of [routes] can not work. Not exported.
void checkBatches(Iterable<RouteData> routes) {
  for (RouteData route in routes) {
    Object? items = route.controllers;
    if (items is! List<dynamic>) continue;
    List<Batch> found = items.whereType<Batch>().toList();
    if (found.isEmpty) continue;
    String where = 'Route ${route.method} ${route.path}';
    if (found.length > 1 ||
        items.length < 2 ||
        !identical(items[items.length - 2], found.first)) {
      throw StateError(
        '$where: Batch must be one time on the route, just before the '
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
  }
}
