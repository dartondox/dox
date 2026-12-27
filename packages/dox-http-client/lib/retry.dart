/// [DoxHttpRetryClient]: a client that sends a failed request again.
library;

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'dox_http_client.dart';
import 'src/client.dart'
    show RequestAbort, copyRequest, endWork, runTry, sendCall, startWork;

/// A client that sends a failed request again, like `RetryClient` of
/// `package:http`. By default it does this for an answer with status 503.
///
/// ```dart
/// DoxHttpClient client = DoxHttpRetryClient(DoxHttpClient());
/// ```
///
/// - It reads the whole body of a request into memory before it sends it.
/// - Each try is one request on the network: the hooks of [DoxHttpClient]
///   run for each of them, and the timeout is for one try. While it reads
///   the request body, the timeout is for the wait for each part.
/// - A client that wraps this one and gets a call with a `timeout` stops
///   all tries at that timeout.
/// - It cancels the body of an answer that it does not give to you, so no
///   connection stays open for it.
/// - It does not send an aborted request again. An abort also stops the
///   wait between two tries.
// ponytail: the first try waits for the whole request body too; send it
// while it comes in, and keep a copy, if big uploads need a retry.
class DoxHttpRetryClient extends DoxHttpBaseClient {
  /// Sends a request with [_inner] at most `retries + 1` times.
  ///
  /// - [when] says if an answer needs a new try. If it reads the body, it
  ///   must read all of it or cancel it. The body of an answer that you get
  ///   is then gone.
  /// - [whenError] says if an error needs a new try. By default none does.
  /// - [delay] is the time before a new try, which it gets as a number from
  ///   0. By default it is 500 ms, and 1.5 times more for each new try.
  /// - [retryDelay] can give the time for an answer, for example from its
  ///   `retry-after` header. With null, [delay] gives it. It is not called
  ///   after an error.
  /// - [onRetry] is called just before each new try. The answer is null
  ///   after an error.
  DoxHttpRetryClient(
    this._inner, {
    int retries = 3,
    this._when = _defaultWhen,
    this._whenError = _defaultWhenError,
    this._delay = _defaultDelay,
    this._retryDelay,
    this._onRetry,
  }) : _retries = RangeError.checkNotNegative(retries, 'retries');

  /// Like [DoxHttpRetryClient.new], with one new try for each of [delays].
  DoxHttpRetryClient.withDelays(
    DoxHttpClient inner,
    Iterable<Duration> delays, {
    FutureOr<bool> Function(DoxHttpClientStreamedResponse response) when =
        _defaultWhen,
    FutureOr<bool> Function(Object error, StackTrace trace) whenError =
        _defaultWhenError,
    Duration? Function(DoxHttpClientStreamedResponse response, int retryCount)?
    retryDelay,
    FutureOr<void> Function(
      DoxHttpBaseRequest request,
      DoxHttpClientStreamedResponse? response,
      int retryCount,
    )?
    onRetry,
  }) : this._ofList(
         inner,
         delays.toList(),
         when,
         whenError,
         retryDelay,
         onRetry,
       );

  DoxHttpRetryClient._ofList(
    DoxHttpClient inner,
    List<Duration> delays,
    FutureOr<bool> Function(DoxHttpClientStreamedResponse) when,
    FutureOr<bool> Function(Object, StackTrace) whenError,
    Duration? Function(DoxHttpClientStreamedResponse, int)? retryDelay,
    FutureOr<void> Function(
      DoxHttpBaseRequest,
      DoxHttpClientStreamedResponse?,
      int,
    )?
    onRetry,
  ) : this(
        inner,
        retries: delays.length,
        delay: delays.elementAt,
        when: when,
        whenError: whenError,
        retryDelay: retryDelay,
        onRetry: onRetry,
      );

  final DoxHttpClient _inner;
  final int _retries;
  final FutureOr<bool> Function(DoxHttpClientStreamedResponse) _when;
  final FutureOr<bool> Function(Object, StackTrace) _whenError;
  final Duration Function(int) _delay;
  final Duration? Function(DoxHttpClientStreamedResponse, int)? _retryDelay;
  final FutureOr<void> Function(
    DoxHttpBaseRequest,
    DoxHttpClientStreamedResponse?,
    int,
  )?
  _onRetry;

  /// The timeout is for each try, so there is none for all of them.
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
    Stream<List<int>> body = request.finalize();
    startWork(request);
    try {
      return await _sendTries(request, body, length);
    } finally {
      endWork(request);
    }
  }

  Future<DoxHttpClientStreamedResponse> _sendTries(
    DoxHttpBaseRequest request,
    Stream<List<int>> source,
    int? length,
  ) async {
    RequestAbort abort = RequestAbort(request.abortTrigger, request.url);
    Duration limit = request.timeout ?? _inner.timeout;
    Uint8List body = await abort.readBody(source, length, limit);
    for (int i = 0; ; i++) {
      DoxHttpClientStreamedResponse? res;
      try {
        abort.check();
        res = await runTry(_inner, copyRequest(request, body));
      } on Object catch (error, trace) {
        if (abort.aborted || _isAbort(error)) rethrow;
        if (i == _retries || !await _whenError(error, trace)) rethrow;
      }
      if (res != null) {
        if (i == _retries) return res;
        bool again;
        try {
          again = await _when(res);
        } on Object {
          _drop(res);
          rethrow;
        }
        if (!again) return res;
        _drop(res);
      }
      Duration? delay = res == null ? null : _retryDelay?.call(res, i);
      await abort.wait(delay ?? _delay(i));
      await _onRetry?.call(request, res, i);
    }
  }

  static bool _isAbort(Object error) {
    return error is DoxHttpClientException &&
        error.failure == DoxHttpFailure.aborted;
  }

  /// Cancels the body of an answer that nobody gets. This closes its
  /// connection when the body is not at its end.
  static void _drop(DoxHttpClientStreamedResponse res) {
    try {
      res.body.listen(null).cancel().ignore();
    } on StateError {
      // `when` listened to it
    }
  }

  static bool _defaultWhen(DoxHttpClientStreamedResponse response) {
    return response.statusCode == 503;
  }

  static bool _defaultWhenError(Object error, StackTrace trace) => false;

  static Duration _defaultDelay(int retryCount) {
    return const Duration(milliseconds: 500) * pow(1.5, retryCount);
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
