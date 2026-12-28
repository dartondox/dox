/// [DoxHttpFallbackClient]: a client that sends a call to another target
/// when the first one fails or is slow.
library;

import 'dart:async';
import 'dart:typed_data';

import 'dox_http_client.dart';
import 'src/client.dart'
    show
        RequestAbort,
        dropAnswer,
        endWork,
        isWholeCall,
        runTry,
        sendCall,
        startWork,
        stopsAtTimeout,
        targetRequest;

/// One place that can answer the calls of a [DoxHttpFallbackClient].
class DoxHttpTarget {
  /// [base] is an `http://` or `https://` URL. The path of a call goes after
  /// its path: `/chat?x=1` at `https://a.example.com/v1` is
  /// `https://a.example.com/v1/chat?x=1`. A query of [base] stays, in front
  /// of the query of the call.
  DoxHttpTarget(
    this.base, {
    this.headers = const <String, String>{},
    this.build,
  }) {
    if ((!base.isScheme('http') && !base.isScheme('https')) ||
        base.host.isEmpty) {
      throw ArgumentError.value(
        base,
        'base',
        'must be an http:// or https:// URL',
      );
    }
  }

  final Uri base;

  /// Headers for this target only, for example its API key. They replace
  /// headers of the call with the same name. After a redirect to a different
  /// server they do not go out, like `authorization`.
  final Map<String, String> headers;

  /// Makes the request for this target, when it needs another path or body.
  ///
  /// It gets the request that would go out: the URL of this target, all
  /// headers and the body. Change it and return it, or return a new
  /// [DoxHttpRequest]. A new one has only the headers and the body that you
  /// give it. The timeout and the redirects of the call stay when you do not
  /// set them. The `abortTrigger` of a new one is not used: the call has its
  /// own.
  ///
  /// Each target gets its own request, so a change is not seen by another
  /// target. An error in it fails the call.
  final DoxHttpRequest Function(DoxHttpRequest request)? build;

  Uri _urlOf(Uri call) {
    String path = base.path;
    if (call.path.isNotEmpty) {
      if (path.endsWith('/')) path = path.substring(0, path.length - 1);
      path = call.path.startsWith('/')
          ? '$path${call.path}'
          : '$path/${call.path}';
    }
    String query = <String>[
      if (base.query.isNotEmpty) base.query,
      if (call.query.isNotEmpty) call.query,
    ].join('&');
    return base.replace(path: path, query: query.isEmpty ? null : query);
  }
}

/// A client that sends each call to the first of its targets, and to the
/// next one when that fails.
///
/// ```dart
/// DoxHttpClient client = DoxHttpFallbackClient(
///   DoxHttpClient(),
///   <DoxHttpTarget>[
///     DoxHttpTarget(
///       Uri.parse('https://a.example.com/v1'),
///       headers: <String, String>{'authorization': 'Bearer $keyA'},
///     ),
///     DoxHttpTarget(
///       Uri.parse('https://b.example.com'),
///       headers: <String, String>{'x-api-key': keyB},
///     ),
///   ],
/// );
/// DoxHttpClientResponse res = await client.post(
///   Uri.parse('/chat'),
///   body: '{"text":"hi"}',
/// );
/// print(res.url); // the target that answered
/// ```
///
/// The URL of a call has only a path and a query: the target gives the rest.
/// A call with a host fails with an [ArgumentError].
///
/// **Fallback.** A target fails when no answer comes (no connection, a
/// timeout, a broken answer) or when `when` says that the answer is a
/// failure. When all targets fail, the call gives the last answer that a
/// target sent, for example a 503. It fails with the last error only when no
/// target sent an answer. There is one exception: for [sendStreamed] and
/// [sendRequest], a failed answer is closed when the next target is on the
/// same server, because it can hold the only connection. An abort, a closed client and an [Error] end the
/// call: no other target gets it.
///
/// A target that failed can have done the work, for example when its answer
/// did not come in the timeout. So the work of one call can be done more than
/// once, also for a `POST`. Use this client only for calls where that is
/// safe.
///
/// **Cool-down.** A target that fails some times one after the other goes
/// behind the others for some time: a call goes to it only when all others
/// failed. When all targets are in it, the one with the newest good answer
/// is the first. After that time, one call tries the target in its normal place
/// again, and the other calls still go past it. A good answer brings it back
/// at once, a failure starts the time again. Each client object counts for
/// itself, so make one and keep it.
///
/// **Hedge.** Off by default. With `hedgeAfter`, a call that has no answer
/// after that time also goes to the next target, and the first good answer
/// counts. **This sends the request two times**: you can pay for both, and
/// both servers can do the work. At most two targets work on a call at the
/// same time. The client aborts the slower request and closes its connection
/// (or its HTTP/2 stream), but its server can go on with the work. When the
/// inner client is your own subclass of [DoxHttpClient], a slower `get`,
/// `post` or [send] is not stopped: its answer is dropped, and it can run
/// until its timeout. A hedge never goes to a target in its cool-down. To
/// hedge only some calls, make two of these clients with the same inner
/// client.
///
/// A target that lost to a later one counts one failure for the cool-down.
/// The client stops it before its timeout, so it can not know if the target
/// is slow or never answers. A target that is only slow stays in use: it
/// gets the call when the others fail.
///
/// **When a target has answered.** For `get`, `post`, [send] and the others,
/// it is when the whole answer is there. For [sendStreamed] and
/// [sendRequest], the status and the headers decide. When you have the body
/// stream, there is no switch to another target: a failure in the body is an
/// error event of the stream.
///
/// **Timeout.** The timeout of a call is for each target, not for all of them
/// together. The client reads the whole body of a request into memory before
/// it sends it.
class DoxHttpFallbackClient extends DoxHttpBaseClient {
  /// Sends the calls to [targets] with [_inner], in their order.
  ///
  /// - [when] says if an answer is a failure of the target. By default these
  ///   are the status 429 and each status of 500 or more. An error in it
  ///   fails the call.
  /// - After [maxFailures] failures one after the other, a target gets a
  ///   call only when all others failed, for [coolDown].
  /// - [hedgeAfter] turns the hedge on: **it sends a slow request two
  ///   times**, see [DoxHttpFallbackClient].
  DoxHttpFallbackClient(
    this._inner,
    List<DoxHttpTarget> targets, {
    this._when = _defaultWhen,
    int maxFailures = 3,
    Duration coolDown = const Duration(seconds: 30),
    this._hedgeAfter,
  }) : _maxFailures = RangeError.checkValueInInterval(
         maxFailures,
         1,
         0x7fffffff,
         'maxFailures',
       ),
       _coolDown = coolDown,
       _targets = <_TargetState>[
         for (DoxHttpTarget target in targets) _TargetState(target),
       ] {
    if (targets.isEmpty) {
      throw ArgumentError.value(targets, 'targets', 'must not be empty');
    }
    if (coolDown.isNegative) {
      throw ArgumentError.value(coolDown, 'coolDown');
    }
    if (_hedgeAfter?.isNegative ?? false) {
      throw ArgumentError.value(_hedgeAfter, 'hedgeAfter');
    }
  }

  final DoxHttpClient _inner;
  final List<_TargetState> _targets;
  final bool Function(DoxHttpClientResponseHead response) _when;
  final int _maxFailures;
  final Duration _coolDown;
  final Duration? _hedgeAfter;
  final Stopwatch _clock = Stopwatch()..start();

  /// The timeout is for each target, so there is none for all of them.
  @override
  Future<DoxHttpClientResponse> send(
    String method,
    Uri url, {
    Map<String, String>? headers,
    String? body,
    Uint8List? bodyBytes,
    Duration? timeout,
    bool? followRedirects,
    int? maxRedirects,
  }) async {
    DoxHttpBaseRequest request = sendCall(
      method,
      url,
      headers,
      body,
      bodyBytes,
      timeout,
      followRedirects,
      maxRedirects,
    );
    return DoxHttpClientResponse.fromStream(await sendRequest(request));
  }

  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) async {
    int? length = request.contentLength;
    Stream<List<int>> source = request.finalize();
    Uri url = request.url;
    if (url.hasScheme || url.hasAuthority) {
      // cancels the body, so a `close()` of its sink completes
      source.listen(null).cancel().ignore();
      // an API key must not go to a host that the call did not name
      throw ArgumentError.value(
        url,
        'url',
        'must have only a path and a query, the target gives the host',
      );
    }
    startWork(request);
    try {
      RequestAbort abort = RequestAbort(request.abortTrigger, url);
      Uint8List body = await abort.readBody(
        source,
        length,
        request.timeout ?? _inner.timeout,
      );
      return await _FallbackCall(this, request, body).run();
    } finally {
      endWork(request);
    }
  }

  static bool _defaultWhen(DoxHttpClientResponseHead response) {
    return response.statusCode == 429 || response.statusCode >= 500;
  }

  @override
  Duration get timeout => _inner.timeout;

  @override
  bool get followRedirects => _inner.followRedirects;

  @override
  int get maxRedirects => _inner.maxRedirects;

  @override
  bool get http2 => _inner.http2;

  /// Closes the inner client.
  @override
  void close() => _inner.close();
}

/// A target and how it did in the last calls.
class _TargetState {
  _TargetState(this.target);

  final DoxHttpTarget target;

  /// Failures since the last good answer.
  int failures = 0;

  /// The end of its cool-down, on the clock of the client.
  Duration skipUntil = Duration.zero;

  /// When its last good answer came, on the same clock. Zero: never.
  Duration lastGood = Duration.zero;
}

/// The request of a call for one target.
class _Try {
  _Try(this.state, this.place, this.probe, this.start, this.url, this.stop);

  final _TargetState state;

  /// Its place in the order in which the targets got the call.
  final int place;

  /// It is the one call that looks if the target works again.
  final bool probe;

  /// When it started, on the clock of the client.
  final Duration start;

  /// Where it goes, after `build`.
  final Uri url;

  /// Stops the request when it completes. The timeout of the request
  /// completes it too.
  final Completer<void> stop;

  void cancel() {
    if (!stop.isCompleted) stop.complete();
  }
}

/// One call of a [DoxHttpFallbackClient].
class _FallbackCall {
  _FallbackCall(this._client, this._request, this._body)
    : _left = _client._targets.toList();

  final DoxHttpFallbackClient _client;
  final DoxHttpBaseRequest _request;
  final Uint8List _body;

  /// The targets that did not get the call yet, in order.
  final List<_TargetState> _left;

  /// When the first target got the call, on the clock of the client.
  Duration _begin = Duration.zero;

  /// How many targets got the call.
  int _started = 0;

  /// The requests with no result yet: at most two.
  final Set<_Try> _open = <_Try>{};

  /// The one whose answer the caller got.
  _Try? _winner;

  /// The last answer that was a failure, and its request. The caller gets it
  /// when no target has a good one.
  // ponytail: a failed answer with a big stream body keeps its connection
  // open until the call ends. The client reads a small body ahead, so that
  // one frees its connection.
  DoxHttpClientStreamedResponse? _badAnswer;
  _Try? _badTry;

  /// Starts the hedge.
  Timer? _timer;
  final Completer<DoxHttpClientStreamedResponse> _done =
      Completer<DoxHttpClientStreamedResponse>();

  Future<DoxHttpClientStreamedResponse> run() {
    _request.abortTrigger?.then(_onAbort);
    _begin = _client._clock.elapsed;
    _startNext();
    return _done.future;
  }

  /// The first target in [_left] that is not in its cool-down, or null. It
  /// looks now and not at the start of the call: another call can have
  /// started a cool-down, or a try of the target, since then.
  _TargetState? _firstReady() {
    Duration now = _client._clock.elapsed;
    for (_TargetState state in _left) {
      if (state.skipUntil <= now) return state;
    }
    return null;
  }

  /// The target in [_left] with the newest good answer, or the first one.
  /// A target that is down for long must not go before one that failed only
  /// now: the call would wait for its timeout.
  _TargetState _lastResort() {
    _TargetState best = _left.first;
    for (_TargetState state in _left) {
      if (state.lastGood > best.lastGood) best = state;
    }
    return best;
  }

  /// The next target gets the call because no other one works on it. One in
  /// its cool-down is the last resort.
  void _startNext() {
    _TargetState? ready = _firstReady();
    _start(
      ready ?? _lastResort(),
      ready != null && ready.failures >= _client._maxFailures,
    );
  }

  /// The hedge time is over.
  void _hedge() {
    _TargetState? ready = _firstReady();
    if (ready != null) _start(ready, ready.failures >= _client._maxFailures);
  }

  void _start(_TargetState state, bool probe) {
    _timer?.cancel();
    _left.remove(state);
    Completer<void> stop = Completer<void>();
    DoxHttpRequest request;
    try {
      request = targetRequest(
        _request,
        state.target._urlOf(_request.url),
        state.target.headers,
        _body,
        state.target.build,
        stop,
      );
    } on Object catch (error, trace) {
      return _end(error, trace);
    }
    _Try attempt = _Try(
      state,
      _started++,
      probe,
      _client._clock.elapsed,
      request.url,
      stop,
    );
    if (_blocks(request.url)) _dropBadAnswer();
    // the calls that start while this one looks at the target skip it
    if (probe) state.skipUntil = _client._clock.elapsed + _client._coolDown;
    _open.add(attempt);
    unawaited(_send(attempt, request));
    _startTimer();
  }

  void _startTimer() {
    Duration? after = _client._hedgeAfter;
    if (after == null || _open.length != 1 || _left.isEmpty) return;
    _timer = Timer(after, _hedge);
  }

  Future<void> _send(_Try attempt, DoxHttpRequest request) async {
    DoxHttpClientStreamedResponse res;
    try {
      res = await runTry(_client._inner, request);
    } on Object catch (error, trace) {
      // it was stopped: nobody waits for it
      if (!_open.contains(attempt)) return;
      if (!_isFailure(error)) return _end(error, trace);
      if (_goOn(attempt) || _giveBadAnswer()) return;
      return _done.completeError(error, trace);
    }
    // it was stopped, but its answer was on the way
    if (!_open.contains(attempt)) return dropAnswer(res);
    bool failed;
    try {
      failed = _client._when(res);
    } on Object catch (error, trace) {
      dropAnswer(res);
      return _end(error, trace);
    }
    if (!failed) return _win(attempt, res);
    _dropBadAnswer();
    _badAnswer = res;
    _badTry = attempt;
    for (_Try other in _open) {
      if (identical(other, attempt) || !_blocks(other.url)) continue;
      _dropBadAnswer();
      break;
    }
    if (!_goOn(attempt)) _giveBadAnswer();
  }

  /// All targets failed: the caller gets [_badAnswer]. False when there is
  /// none.
  bool _giveBadAnswer() {
    DoxHttpClientStreamedResponse? res = _badAnswer;
    if (res == null) return false;
    _winner = _badTry;
    _done.complete(res);
    return true;
  }

  /// If [_badAnswer] can hold a connection that a request to [url] waits for
  /// (`maxConnectionsPerHost`). A whole answer holds none.
  bool _blocks(Uri url) {
    Uri? bad = _badAnswer?.url;
    if (bad == null || isWholeCall(_request)) return false;
    return bad.isScheme(url.scheme) &&
        bad.host == url.host &&
        bad.port == url.port;
  }

  void _dropBadAnswer() {
    DoxHttpClientStreamedResponse? res = _badAnswer;
    _badAnswer = null;
    if (res != null) dropAnswer(res);
  }

  /// [attempt] failed. False when there is no other target to wait for.
  bool _goOn(_Try attempt) {
    _open.remove(attempt);
    _countFailure(attempt.state);
    if (_open.isNotEmpty) {
      _startTimer();
      return true;
    }
    if (_left.isEmpty) return false;
    _startNext();
    return true;
  }

  void _win(_Try attempt, DoxHttpClientStreamedResponse res) {
    _open.remove(attempt);
    attempt.state
      ..failures = 0
      ..skipUntil = Duration.zero
      ..lastGood = _client._clock.elapsed;
    for (_Try slow in _open.toList()) {
      if (slow.place > attempt.place) continue;
      // It had more time than the winner. It may never answer, and it gets
      // no timeout that says so: without this, each call waits for it.
      _open.remove(slow);
      _countFailure(slow.state);
      slow.cancel();
    }
    _stopAll();
    _winner = attempt;
    _done.complete(res);
  }

  /// Ends the call with an error that is not one of a target.
  void _end(Object error, StackTrace trace) {
    _stopAll();
    _done.completeError(error, trace);
  }

  /// Stops the open requests. That says nothing about their targets.
  void _stopAll() {
    _timer?.cancel();
    _dropBadAnswer();
    for (_Try attempt in _open) {
      // the next call looks at the target instead
      if (attempt.probe) attempt.state.skipUntil = Duration.zero;
      attempt.cancel();
    }
    _open.clear();
  }

  void _countFailure(_TargetState state) {
    if (++state.failures < _client._maxFailures) return;
    state.skipUntil = _client._clock.elapsed + _client._coolDown;
  }

  /// The caller aborted the call. After the head of the answer, this ends
  /// the body stream.
  void _onAbort(void _) {
    if (_done.isCompleted) {
      _winner?.cancel();
      return;
    }
    if (stopsAtTimeout(_request)) _countTimeout();
    _end(
      DoxHttpClientException(DoxHttpFailure.aborted, _request.url),
      StackTrace.current,
    );
  }

  /// A client around this one stopped the call at its own timeout, which can
  /// be before that of the target. The target that had the time failed: else
  /// each such call goes to a target that never answers. One that started in
  /// the second half of the call had too little time to say so.
  void _countTimeout() {
    if (_open.isEmpty) return;
    _Try oldest = _open.first;
    if (_client._clock.elapsed - oldest.start < oldest.start - _begin) return;
    _open.remove(oldest);
    _countFailure(oldest.state);
    oldest.cancel();
  }

  /// If [error] says that a target failed, and not the call.
  static bool _isFailure(Object error) {
    if (error is! DoxHttpClientException) return error is Exception;
    return switch (error.failure) {
      DoxHttpFailure.aborted ||
      DoxHttpFailure.clientClosed ||
      DoxHttpFailure.badRequestBody => false,
      _ => true,
    };
  }
}
