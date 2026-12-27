import 'dart:typed_data';

import 'client.dart';

/// A base class for a client that wraps another client or that is a fake,
/// like `BaseClient` of `package:http`. A subclass has one method,
/// [sendRequest], and works where a [DoxHttpClient] is expected: `get`,
/// `post`, [send], [sendStreamed] and the others all go through it.
///
/// ```dart
/// class TokenClient extends DoxHttpBaseClient {
///   TokenClient(this.inner, this.token);
///
///   final DoxHttpClient inner;
///   final String token;
///
///   @override
///   Future<DoxHttpClientStreamedResponse> sendRequest(
///     DoxHttpBaseRequest request,
///   ) {
///     request.headers['authorization'] = 'Bearer $token';
///     return inner.sendRequest(request);
///   }
///
///   @override
///   void close() => inner.close();
/// }
/// ```
///
/// A request that [sendRequest] gives to a [DoxHttpClient] has the options
/// of the call: the timeout, the redirects and the `abort` future. An
/// option that the call does not give is that of the [DoxHttpClient].
/// So a call goes the same way as with no wrapper.
///
/// Change the request that you got and send it on, when you can. A new
/// request object that you make has the rules of `package:http`:
///
/// - A `POST` does not follow redirects.
/// - `followRedirects`, `maxRedirects` and `timeout` of the old request do
///   not say if somebody set them. A copy of them sets `maxRedirects` to 5
///   for a call that gave none. No request object follows a redirect when
///   the [DoxHttpClient] has `followRedirects: false`.
/// - Copy `timeout` and `abortTrigger` too. `abortTrigger` completes when
///   the call gets a timeout, so the inner client stops the new request.
///
/// A `timeout` that a call of `get`, `post`, [send] and the others gives is
/// for the whole call: all requests of the wrapper, and the whole answer.
/// With none, [timeout] of this class is the limit, but not for the time in
/// which a [DoxHttpClient] or a retry client works on the request of the
/// call: that one has its own timeout. The timeout of [sendStreamed] and of
/// a request object goes to [sendRequest] in the request, and the client
/// that sends it has to do it.
///
/// The hooks [DoxHttpClient.requestHeaders] and
/// [DoxHttpClient.requestListener] run when a [DoxHttpClient] sends a
/// request on the network, and not for this class.
abstract class DoxHttpBaseClient with DoxHttpMethods implements DoxHttpClient {
  /// Sends [request] and gives the answer when its head is there. Call
  /// `request.finalize()` to get the body, or give the request to another
  /// client.
  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(DoxHttpBaseRequest request);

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
    return runWhole(this, request, this.timeout);
  }

  @override
  Future<DoxHttpClientStreamedResponse> sendStreamed(
    String method,
    Uri url, {
    Map<String, String>? headers,
    Stream<List<int>>? body,
    int? contentLength,
    Duration? timeout,
    bool? followRedirects,
    int? maxRedirects,
    Future<void>? abort,
  }) {
    return sendRequest(
      sendStreamedCall(
        method,
        url,
        headers,
        body,
        contentLength,
        timeout,
        followRedirects,
        maxRedirects,
        abort,
      ),
    );
  }

  /// The timeout of `get`, `post`, [send] and the others when the call
  /// gives none: 30 seconds, like [DoxHttpClient]. `Duration.zero` is no
  /// timeout. It starts again when a [DoxHttpClient] that got the request of
  /// the call is done. Override it when your wrapper sends new requests and
  /// the inner client has a longer timeout.
  @override
  Duration get timeout => const Duration(seconds: 30);

  /// Only for code that reads it, like the next two. A wrapper can give
  /// those of its inner client.
  @override
  bool get followRedirects => true;

  @override
  int get maxRedirects => 5;

  @override
  bool get http2 => true;

  /// Does nothing. A wrapper closes its inner client here.
  @override
  void close() {}
}
