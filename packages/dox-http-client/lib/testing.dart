/// [DoxHttpMockClient]: a client for tests that sends nothing.
library;

import 'dart:typed_data';

import 'dox_http_client.dart';

/// Gives the answer to a request of a [DoxHttpMockClient].
typedef DoxHttpMockHandler = Future<DoxHttpClientResponse> Function(
  DoxHttpRequest request,
);

/// Gives the answer to a request of a [DoxHttpMockClient.streaming]. The
/// body of the request is [body].
typedef DoxHttpMockStreamHandler =
    Future<DoxHttpClientStreamedResponse> Function(
      DoxHttpBaseRequest request,
      Stream<List<int>> body,
    );

/// A client for tests, like `MockClient` of `package:http`. A function
/// gives the answers, and nothing goes to the network.
///
/// ```dart
/// Future<DoxHttpClientResponse> answer(DoxHttpRequest request) async {
///   return DoxHttpClientResponse('{"id":1}', 200);
/// }
///
/// DoxHttpClient client = DoxHttpMockClient(answer);
/// ```
///
/// `get`, `post`, `send` and the others have their timeout: 30 seconds when
/// the call gives none. It does not look at `abortTrigger` and
/// `followRedirects` of a request: the function can. The hooks of [DoxHttpClient] do not run. An
/// answer with no `request` or `url` gets those of the request.
class DoxHttpMockClient extends DoxHttpBaseClient {
  /// The function gets each request with its whole body.
  DoxHttpMockClient(DoxHttpMockHandler handler)
    : _whole = handler,
      _streaming = null;

  /// The function gets the body of each request as a stream, and gives the
  /// body of the answer as a stream.
  DoxHttpMockClient.streaming(DoxHttpMockStreamHandler handler)
    : _whole = null,
      _streaming = handler;

  final DoxHttpMockHandler? _whole;
  final DoxHttpMockStreamHandler? _streaming;

  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) async {
    Stream<List<int>> body = request.finalize();
    DoxHttpMockStreamHandler? streaming = _streaming;
    if (streaming != null) {
      DoxHttpClientStreamedResponse res = await streaming(request, body);
      return _answer(res, res.body, request);
    }
    BytesBuilder bytes = BytesBuilder();
    await for (List<int> part in body) {
      bytes.add(part);
    }
    DoxHttpRequest whole =
        DoxHttpRequest(
            request.method,
            request.url,
            abortTrigger: request.abortTrigger,
          )
          ..persistentConnection = request.persistentConnection
          ..followRedirects = request.followRedirects
          ..maxRedirects = request.maxRedirects
          ..timeout = request.timeout
          ..headers.addAll(request.headers)
          ..bodyBytes = bytes.takeBytes()
          ..finalize();
    DoxHttpClientResponse res = await _whole!(whole);
    return _answer(res, Stream<Uint8List>.value(res.bodyBytes), whole);
  }

  static DoxHttpClientStreamedResponse _answer(
    DoxHttpClientResponseHead res,
    Stream<Uint8List> body,
    DoxHttpBaseRequest request,
  ) {
    return DoxHttpClientStreamedResponse(
      body,
      res.statusCode,
      contentLength: res.contentLength,
      request: res.request ?? request,
      url: res.url.hasScheme ? res.url : request.url,
      headers: res.headers,
      isRedirect: res.isRedirect,
      persistentConnection: res.persistentConnection,
      reasonPhrase: res.reasonPhrase,
    );
  }
}
