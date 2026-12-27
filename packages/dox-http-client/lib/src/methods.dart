part of 'client.dart';

/// `get`, `post` and the others, on top of [send]. [DoxHttpClient] and
/// `DoxHttpBaseClient` have them. Not exported.
mixin DoxHttpMethods {
  /// See [DoxHttpClient.send].
  Future<DoxHttpClientResponse> send(
    String method,
    Uri url, {
    Map<String, String>? headers,
    String? body,
    Uint8List? bodyBytes,
    Duration? timeout,
    bool? followRedirects,
    int? maxRedirects,
  });

  /// Sends a GET request.
  Future<DoxHttpClientResponse> get(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) {
    return send('GET', url, headers: headers, timeout: timeout);
  }

  /// Sends a HEAD request. The answer has no body.
  Future<DoxHttpClientResponse> head(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) {
    return send('HEAD', url, headers: headers, timeout: timeout);
  }

  /// Sends a POST request with [body] or [bodyBytes], not both.
  ///
  /// [body] is one of these, like in package:http:
  ///
  /// - A `String`. With [encoding], it is encoded with it, and a text or
  ///   XML `content-type` with no charset gets that charset. Else it goes
  ///   out as UTF-8, or as Latin-1 when the `content-type` header names
  ///   that charset. With no `content-type`, it is `text/plain`.
  /// - A `List<int>`: the bytes.
  /// - A `Map<String, String>`: form fields, encoded with [encoding] or
  ///   UTF-8. The `content-type` is `application/x-www-form-urlencoded`.
  ///   Another `content-type` in [headers] fails with a [StateError].
  ///
  /// The future fails with an [ArgumentError] for another [body].
  Future<DoxHttpClientResponse> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
    Uint8List? bodyBytes,
    Duration? timeout,
  }) {
    return sendWithBody(
      this,
      'POST',
      url,
      headers,
      body,
      encoding,
      bodyBytes,
      timeout,
    );
  }

  /// Sends a PUT request. The body is like that of [post].
  Future<DoxHttpClientResponse> put(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
    Uint8List? bodyBytes,
    Duration? timeout,
  }) {
    return sendWithBody(
      this,
      'PUT',
      url,
      headers,
      body,
      encoding,
      bodyBytes,
      timeout,
    );
  }

  /// Sends a PATCH request. The body is like that of [post].
  Future<DoxHttpClientResponse> patch(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
    Uint8List? bodyBytes,
    Duration? timeout,
  }) {
    return sendWithBody(
      this,
      'PATCH',
      url,
      headers,
      body,
      encoding,
      bodyBytes,
      timeout,
    );
  }

  /// Sends a DELETE request. The body is like that of [post].
  Future<DoxHttpClientResponse> delete(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
    Uint8List? bodyBytes,
    Duration? timeout,
  }) {
    return sendWithBody(
      this,
      'DELETE',
      url,
      headers,
      body,
      encoding,
      bodyBytes,
      timeout,
    );
  }

  /// Sends a GET request and gives the body of the answer as text.
  ///
  /// The future fails with a [DoxHttpStatusException] when the status is
  /// 400 or more.
  Future<String> read(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async {
    DoxHttpClientResponse res = await get(
      url,
      headers: headers,
      timeout: timeout,
    );
    _checkStatus(url, res);
    return res.body;
  }

  /// Like [read], with the body as bytes.
  Future<Uint8List> readBytes(
    Uri url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async {
    DoxHttpClientResponse res = await get(
      url,
      headers: headers,
      timeout: timeout,
    );
    _checkStatus(url, res);
    return res.bodyBytes;
  }

  static void _checkStatus(Uri url, DoxHttpClientResponse res) {
    if (res.statusCode < 400) return;
    throw DoxHttpStatusException(url, res.statusCode, res.reasonPhrase);
  }
}

/// Sends a request with a body of any type that [DoxHttpMethods.post]
/// takes. Not exported.
Future<DoxHttpClientResponse> sendWithBody(
  DoxHttpMethods client,
  String method,
  Uri url,
  Map<String, String>? headers,
  Object? body,
  Encoding? encoding,
  Uint8List? bodyBytes,
  Duration? timeout,
) {
  // the usual case goes straight to `send`
  if (encoding == null && body is String?) {
    return client.send(
      method,
      url,
      headers: headers,
      body: body,
      bodyBytes: bodyBytes,
      timeout: timeout,
    );
  }
  return _sendEncoded(
    client,
    method,
    url,
    headers,
    body,
    encoding,
    bodyBytes,
    timeout,
  );
}

Future<DoxHttpClientResponse> _sendEncoded(
  DoxHttpMethods client,
  String method,
  Uri url,
  Map<String, String>? headers,
  Object? body,
  Encoding? encoding,
  Uint8List? bodyBytes,
  Duration? timeout,
) async {
  if (body != null && bodyBytes != null) {
    throw ArgumentError('give body or bodyBytes, not both');
  }
  // the request object has the rules of package:http
  DoxHttpRequest request = DoxHttpRequest(method, url);
  if (headers != null) request.headers.addAll(headers);
  if (encoding != null) request.encoding = encoding;
  if (body is String) {
    request.body = body;
  } else if (body is Uint8List) {
    request.bodyBytes = body;
  } else if (body is List) {
    request.bodyBytes = body.cast<int>();
  } else if (body is Map) {
    request.bodyFields = body.cast<String, String>();
  } else if (body != null) {
    throw ArgumentError('Invalid request body "$body".');
  }
  return client.send(
    method,
    url,
    headers: request.headers,
    bodyBytes: body == null ? bodyBytes : request.bodyBytes,
    timeout: timeout,
  );
}
