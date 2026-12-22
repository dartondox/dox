part of 'client.dart';

/// One call of `send` (and of `get`, `post` and the others) of a client
/// that wraps another one: it sends the request, reads the whole answer and
/// has the timeout.
///
/// - A timeout that the call gives is for all of the call. Nothing stops
///   its timer.
/// - The default timeout is for the time in which the wrapper itself works.
///   Its timer is off only while a [DoxHttpClient] or a retry client works
///   on the request of the call, because that one has its own timeout. Then
///   the timer starts again from the beginning.
class _WholeCall {
  _WholeCall(this._request, Duration byDefault)
    : _given = _request._timeout != null,
      _limit = _request._timeout ?? byDefault {
    _request._call = this;
  }

  final DoxHttpBaseRequest _request;

  /// The call gave the timeout.
  final bool _given;
  final Duration _limit;
  final Completer<DoxHttpClientResponse> _done =
      Completer<DoxHttpClientResponse>();
  Timer? _timer;
  StreamSubscription<Uint8List>? _sub;
  late final DoxHttpClientStreamedResponse _res;
  late final BytesBuilder _bytes;

  Future<DoxHttpClientResponse> run(DoxHttpClient client) {
    _startTimer();
    unawaited(_start(client));
    return _done.future;
  }

  void _startTimer() {
    if (_limit <= Duration.zero || _done.isCompleted) return;
    _timer = Timer(_limit, _onTimeout);
  }

  /// A client with its own timeout starts to work on the request.
  void pause() {
    if (!_given) _timer?.cancel();
  }

  /// That client is done.
  void resume() {
    if (!_given) _startTimer();
  }

  Future<void> _start(DoxHttpClient client) async {
    try {
      DoxHttpClientStreamedResponse res = await client.sendRequest(_request);
      if (_done.isCompleted) return _dropBody(res.body);
      _res = res;
      _bytes = res._newBuilder();
      _sub = res.body.listen(
        _bytes.add,
        onError: _fail,
        onDone: _onDone,
        cancelOnError: true,
      );
    } on Object catch (error, trace) {
      _fail(error, trace);
    }
  }

  void _onDone() {
    if (_done.isCompleted) return;
    _timer?.cancel();
    _done.complete(DoxHttpClientResponse._withHead(_res, _bytes.takeBytes()));
  }

  void _fail(Object error, StackTrace trace) {
    // an error after the timeout: nobody waits for it
    if (_done.isCompleted) return;
    _timer?.cancel();
    _done.completeError(error, trace);
  }

  void _onTimeout() {
    _fail(
      DoxHttpClientException(DoxHttpFailure.timeout, _request.url),
      StackTrace.current,
    );
    // Both close the connection: the first one after the head, the second
    // one also before it, for a new request with this `abortTrigger`. The
    // request of the call itself, sent with another client, ends at the
    // timeout of that send.
    _sub?.cancel().ignore();
    Completer<void>? stop = _request._stop;
    if (stop != null && !stop.isCompleted) stop.complete();
  }
}

/// Sends [request], made by [sendCall], with [client] and gives the whole
/// answer. [timeout] is for a call that gave none. Not exported.
Future<DoxHttpClientResponse> runWhole(
  DoxHttpClient client,
  DoxHttpBaseRequest request,
  Duration timeout,
) {
  return _WholeCall(request, timeout).run(client);
}

/// Sends [request] for one try of a retry client. A request of [sendCall]
/// has its timeout for this try. Not exported.
Future<DoxHttpClientStreamedResponse> runTry(
  DoxHttpClient client,
  DoxHttpBaseRequest request,
) async {
  if (request._stop == null) return client.sendRequest(request);
  DoxHttpClientResponse res = await runWhole(client, request, client.timeout);
  return DoxHttpClientStreamedResponse._withHead(
    res,
    Stream<Uint8List>.value(res.bodyBytes),
  );
}

/// The caller works on [request] now, with its own timeout, until
/// [endWork]. Not exported.
void startWork(DoxHttpBaseRequest request) => request._call?.pause();

/// See [startWork]. Not exported.
void endWork(DoxHttpBaseRequest request) => request._call?.resume();
