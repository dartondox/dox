part of 'client.dart';

/// A request that you make first and send later, like `BaseRequest` of
/// `package:http`. See [DoxHttpRequest], [DoxHttpStreamedRequest] and
/// [DoxHttpMultipartRequest].
///
/// A request can go out only once. After [send] (or [finalize]), you can
/// not change it.
abstract class DoxHttpBaseRequest {
  DoxHttpBaseRequest(String method, this.url, {this.abortTrigger})
    : method = _checkMethod(method),
      headers = LinkedHashMap<String, String>(
        equals: _sameName,
        hashCode: _nameHash,
      );

  /// The method, like `GET` or `POST`.
  final String method;

  /// The URL to send the request to.
  final Uri url;

  /// Stops the request when it completes, like `abortTrigger` of
  /// `AbortableRequest` of `package:http`. The client closes the connection
  /// of the request.
  ///
  /// Before the head of the answer, the request fails with
  /// [DoxHttpFailure.aborted]. When it is complete before the request goes
  /// out, nothing goes out. After the head, the body of the answer gets
  /// that failure as an error event and closes. After the end of the body
  /// it does nothing. It must not complete with an error.
  final Future<void>? abortTrigger;

  /// The headers of the request. The names have no case: `Content-Type`
  /// and `content-type` are the same header. The client sets
  /// `content-length` and `transfer-encoding` itself.
  final Map<String, String> headers;

  /// The length of the body in bytes, or null when it is not known. With
  /// null, the body goes out with `transfer-encoding: chunked`.
  int? get contentLength => _contentLength;
  int? _contentLength;
  set contentLength(int? value) {
    if (value != null && value < 0) {
      throw ArgumentError('Invalid content length $value.');
    }
    _checkFinalized();
    _contentLength = value;
  }

  /// If the client goes to the new address of a redirect. Like
  /// package:http on `dart:io`, only `GET` and `HEAD` follow redirects:
  /// other methods, and a request with a body, get the redirect answer.
  /// With [DoxHttpClient.followRedirects] false, no request object follows.
  bool get followRedirects => _followRedirects ?? true;
  bool? _followRedirects;
  set followRedirects(bool value) {
    _checkFinalized();
    _followRedirects = value;
  }

  /// The most redirects of this request. When you do not set it,
  /// [DoxHttpClient.maxRedirects] of the client counts.
  int get maxRedirects => _maxRedirects ?? 5;
  int? _maxRedirects;
  set maxRedirects(int value) {
    _checkFinalized();
    _maxRedirects = value;
  }

  /// False sends `connection: close`: the server closes the connection
  /// after the answer, and the client does not use it again.
  bool get persistentConnection => _persistentConnection;
  bool _persistentConnection = true;
  set persistentConnection(bool value) {
    _checkFinalized();
    _persistentConnection = value;
  }

  /// The timeout until the head of the answer is there, or null for the
  /// timeout of the client. `Duration.zero` is no timeout. See
  /// [DoxHttpClient.sendStreamed]. `package:http` has no such member.
  Duration? get timeout => _timeout;
  Duration? _timeout;
  set timeout(Duration? value) {
    _checkFinalized();
    _timeout = value;
  }

  /// Made by `send` or `sendStreamed` of a client that wraps another one
  /// (see `DoxHttpBaseClient`): the redirect rules are those of these
  /// methods, not those of a request object.
  bool _direct = false;

  /// The call gave a body, maybe an empty one.
  bool _hasBody = false;

  /// Not null for a request that `send` of such a client made: a
  /// [DoxHttpClient] sends it with its own `send`, so the timeout, the
  /// redirects and the sending again are those of a direct call. It
  /// completes [abortTrigger] when the call gets a timeout.
  Completer<void>? _stop;

  /// With [_stop]: [abortTrigger] also stops the request on the network,
  /// before its timeout. Not with a subclass of [DoxHttpClient]. See
  /// [targetRequest].
  bool _abortable = false;

  /// The names of the headers that are of a target, see [_TargetHeaders].
  Set<String>? _targetNames;

  /// The call that made this request, when it has a timer.
  _WholeCall? _call;

  /// True after [finalize] or [send].
  bool get finalized => _finalized;
  bool _finalized = false;

  /// Freezes the request and gives its body. [send] calls it: you do not
  /// need it yourself. It can be called once.
  Stream<List<int>> finalize() {
    if (_finalized) throw StateError("Can't finalize a finalized Request.");
    _finalized = true;
    return const Stream<List<int>>.empty();
  }

  /// Sends the request with [client] and gives the answer when its head is
  /// there. The body of the answer comes as a stream: read it with
  /// [DoxHttpClientResponse.fromStream], or listen to it.
  ///
  /// With no [client], the request makes a [DoxHttpClient] with no
  /// timeout for this request only. That client closes when the answer
  /// body ends or you cancel it, or when the request fails. So you must
  /// read the answer body or cancel it. For more than one request, give a
  /// [client]: it keeps its connections open for the next requests.
  ///
  /// The client hooks [DoxHttpClient.requestHeaders] and
  /// [DoxHttpClient.requestListener] get this request too.
  Future<DoxHttpClientStreamedResponse> send({DoxHttpClient? client}) async {
    if (client != null) return client.sendRequest(this);
    DoxHttpClient own = DoxHttpClient(timeout: Duration.zero);
    // the timeout of the call that made this request
    _stop?.future.then((_) => own.close()).ignore();
    try {
      DoxHttpClientStreamedResponse res = await _sendWith(own, oneOff: true);
      return DoxHttpClientStreamedResponse._withHead(
        res,
        _ClosingBody(res.body, own).stream,
      );
    } catch (_) {
      own.close();
      rethrow;
    }
  }

  /// Sends the request on the network with [client]. A [oneOff] client has
  /// no timeout, so the timer of the call must go on.
  Future<DoxHttpClientStreamedResponse> _sendWith(
    DoxHttpClient client, {
    bool oneOff = false,
  }) async {
    int? length = contentLength;
    Stream<List<int>> body = finalize();
    try {
      RequestAbort abort = RequestAbort(abortTrigger, url);
      if (abortTrigger != null) {
        // a trigger that is complete now: the request must not go out
        await null;
        abort.check();
      }
      // the native client sets these two itself
      Map<String, String> out = <String, String>{};
      for (MapEntry<String, String> header in headers.entries) {
        String name = header.key.toLowerCase();
        if (name == 'content-length' || name == 'transfer-encoding') continue;
        out[header.key] = header.value;
      }
      if (!persistentConnection) out['connection'] = 'close';
      Set<String>? names = _targetNames;
      if (names != null) out = _TargetHeaders(out, names);
      DoxHttpBaseRequest self = this;
      if (_stop != null && self is DoxHttpRequest) {
        DoxHttpClientResponse res;
        if (!oneOff) _call?.pause();
        try {
          Uint8List? bytes = _hasBody ? self.bodyBytes : null;
          // a subclass can have its own `send`, and that one must run
          res = _abortable && client.runtimeType == DoxHttpClient
              ? await client._sendWhole(
                  method,
                  url,
                  out,
                  null,
                  bytes,
                  _timeout,
                  _followRedirects,
                  _maxRedirects,
                  abortTrigger,
                )
              : await client.send(
                  method,
                  url,
                  headers: out,
                  bodyBytes: bytes,
                  timeout: _timeout,
                  followRedirects: _followRedirects,
                  maxRedirects: _maxRedirects,
                );
        } finally {
          if (!oneOff) _call?.resume();
        }
        return DoxHttpClientStreamedResponse._withHead(
          res,
          Stream<Uint8List>.value(res.bodyBytes),
        ).._request = this;
      }
      // No body: the client sends `content-length: 0` for POST, PUT and
      // PATCH. A body that has bytes when its length is 0 is a mistake of
      // the caller: fail like a body that is too long.
      // A `sendStreamed` call with a body keeps it, also an empty one: such
      // a call does not follow redirects.
      bool empty = length == 0 && !(_direct && _hasBody);
      if (empty) await abort.readBody(body, 0, _timeout ?? client.timeout);
      // dart:io follows redirects only for GET and HEAD. A client that must
      // not follow counts more than the request: a copy of a request has
      // `true` also when nobody set it.
      bool? follow = _followRedirects;
      if (!_direct) {
        follow =
            client.followRedirects &&
            followRedirects &&
            (method == 'GET' || method == 'HEAD');
      }
      DoxHttpClientStreamedResponse res = await client.sendStreamed(
        method,
        url,
        headers: out,
        body: empty ? null : body,
        contentLength: empty ? null : length,
        timeout: _timeout,
        followRedirects: follow,
        maxRedirects: _maxRedirects,
        abort: abortTrigger,
      );
      return res.._request = this;
    } on Object {
      _dropBody(body);
      rethrow;
    }
  }

  void _checkFinalized() {
    if (_finalized) throw StateError("Can't modify a finalized Request.");
  }

  static String _checkMethod(String method) {
    if (!DoxHttpClient._token.hasMatch(method)) {
      throw ArgumentError.value(method, 'method', 'Not a valid method');
    }
    return method;
  }

  static bool _sameName(String a, String b) {
    return a.toLowerCase() == b.toLowerCase();
  }

  static int _nameHash(String name) => name.toLowerCase().hashCode;

  @override
  String toString() => '$method $url';
}

/// Cancels a request [body] that nobody reads, so a `close()` of its sink
/// completes.
void _dropBody(Stream<List<int>> body) {
  try {
    body.listen(null).cancel().ignore();
  } on Object {
    // it has a listener: that one ends it
  }
}

/// Watches the `abortTrigger` of a request while the client does something
/// that is not on the network. Not exported.
class RequestAbort {
  RequestAbort(Future<void>? trigger, this.url) {
    trigger?.then(_onAbort);
  }

  final Uri url;
  bool aborted = false;
  StreamIterator<List<int>>? _reading;
  Timer? _timer;
  bool _late = false;
  Completer<void>? _waiting;

  void _onAbort(void _) {
    aborted = true;
    _reading?.cancel().ignore();
    _timer?.cancel();
    _wake();
  }

  void _wake() {
    Completer<void>? waiting = _waiting;
    _waiting = null;
    waiting?.complete();
  }

  /// Throws [DoxHttpFailure.aborted] when the trigger is complete.
  void check() {
    if (aborted) throw DoxHttpClientException(DoxHttpFailure.aborted, url);
  }

  /// Reads a whole request [body]. It must have [length] bytes when that
  /// is not null. It fails when no part comes for [timeout], like an upload
  /// of [DoxHttpClient.sendStreamed]. `Duration.zero` is no timeout.
  Future<Uint8List> readBody(
    Stream<List<int>> body,
    int? length,
    Duration timeout,
  ) async {
    // a copy: the caller may use its buffer again
    BytesBuilder out = BytesBuilder();
    StreamIterator<List<int>> parts = StreamIterator<List<int>>(body);
    _reading = parts;
    _late = false;
    try {
      _limitRead(timeout);
      while (await parts.moveNext()) {
        _limitRead(timeout);
        out.add(parts.current);
        // now, not at the end: the sink may stay open
        if (length != null && out.length > length) break;
      }
    } finally {
      _timer?.cancel();
      _reading = null;
      parts.cancel().ignore();
    }
    check();
    if (_late) throw DoxHttpClientException(DoxHttpFailure.timeout, url);
    if (length != null && out.length != length) {
      throw DoxHttpClientException(DoxHttpFailure.badRequestBody, url);
    }
    return out.takeBytes();
  }

  void _limitRead(Duration timeout) {
    _timer?.cancel();
    if (timeout > Duration.zero) _timer = Timer(timeout, _onLate);
  }

  /// No part of the body came in the timeout. The cancel ends `moveNext`.
  void _onLate() {
    _late = true;
    _reading?.cancel().ignore();
  }

  /// Waits for [delay], or until the trigger completes: then it throws.
  Future<void> wait(Duration delay) async {
    check();
    Completer<void> waiting = _waiting = Completer<void>();
    _timer = Timer(delay, _wake);
    await waiting.future;
    check();
  }
}

/// The request of `send` of a client that wraps another one, and of
/// [DoxHttpClientResponseHead.request]. The body has the rules of
/// [DoxHttpClient.send].
DoxHttpRequest _wholeRequest(
  String method,
  Uri url,
  Map<String, String>? headers,
  String? body,
  Uint8List? bodyBytes, [
  Completer<void>? stop,
]) {
  if (body != null && bodyBytes != null) {
    throw ArgumentError('give body or bodyBytes, not both');
  }
  DoxHttpRequest request = DoxHttpRequest(
    method,
    url,
    abortTrigger: stop?.future,
  ).._stop = stop;
  if (headers != null) request.headers.addAll(headers);
  if (bodyBytes != null) request.bodyBytes = bodyBytes;
  if (body != null) {
    String? type = request.headers['content-type'];
    request.bodyBytes = _encodeText(body, type);
    if (type == null) {
      request.headers['content-type'] = 'text/plain; charset=utf-8';
    }
  }
  return request;
}

/// A request object for a call of [DoxHttpClient.send]. Not exported.
DoxHttpBaseRequest sendCall(
  String method,
  Uri url,
  Map<String, String>? headers,
  String? body,
  Uint8List? bodyBytes,
  Duration? timeout,
  bool? followRedirects,
  int? maxRedirects,
) {
  Completer<void> stop = Completer<void>();
  _callStops[stop.future] = true;
  return _wholeRequest(method, url, headers, body, bodyBytes, stop)
    .._direct = true
    .._timeout = timeout
    .._followRedirects = followRedirects
    .._maxRedirects = maxRedirects;
}

/// A request object for a call of [DoxHttpClient.sendStreamed]. Not
/// exported.
DoxHttpBaseRequest sendStreamedCall(
  String method,
  Uri url,
  Map<String, String>? headers,
  Stream<List<int>>? body,
  int? contentLength,
  Duration? timeout,
  bool? followRedirects,
  int? maxRedirects,
  Future<void>? abort,
) {
  DoxHttpBaseRequest request;
  if (body == null) {
    if (contentLength != null) {
      throw ArgumentError.value(contentLength, 'contentLength', 'needs a body');
    }
    request = DoxHttpRequest(method, url, abortTrigger: abort);
  } else {
    request = _BodyRequest(method, url, body, abortTrigger: abort)
      ..contentLength = contentLength;
  }
  if (headers != null) request.headers.addAll(headers);
  return request
    .._direct = true
    .._timeout = timeout
    .._followRedirects = followRedirects
    .._maxRedirects = maxRedirects;
}

/// A copy of [request] that can go out, with the whole body in [bytes].
/// Not exported.
DoxHttpRequest copyRequest(DoxHttpBaseRequest request, Uint8List bytes) {
  Future<void>? abort = request.abortTrigger;
  Completer<void>? stop;
  if (request._stop != null) {
    // each copy has its own timeout, and also stops with the first one
    Completer<void> own = stop = Completer<void>();
    _callStops[own.future] = true;
    abort?.then((_) {
      if (!own.isCompleted) own.complete();
    });
    abort = own.future;
  }
  return DoxHttpRequest(request.method, request.url, abortTrigger: abort)
    .._stop = stop
    .._abortable = request._abortable
    .._targetNames = request._targetNames
    ..headers.addAll(request.headers)
    ..bodyBytes = bytes
    .._persistentConnection = request._persistentConnection
    .._timeout = request._timeout
    .._followRedirects = request._followRedirects
    .._maxRedirects = request._maxRedirects
    .._direct = request._direct
    .._hasBody = request._hasBody;
}

/// The request of the call [request] for one target of a fallback client:
/// its [url], the headers of the call and then [headers], and the whole body
/// in [bytes]. [build] can change it or give another one. It stops when
/// [stop] completes. Not exported.
DoxHttpRequest targetRequest(
  DoxHttpBaseRequest request,
  Uri url,
  Map<String, String> headers,
  Uint8List bytes,
  DoxHttpRequest Function(DoxHttpRequest request)? build,
  Completer<void> stop,
) {
  DoxHttpRequest made = DoxHttpRequest(request.method, url)
    ..headers.addAll(request.headers)
    ..headers.addAll(headers)
    // `build` can change the bytes, and the next target needs them too
    .._bodyBytes = build == null ? bytes : Uint8List.fromList(bytes)
    .._hasBody = request._hasBody
    .._persistentConnection = request._persistentConnection
    .._timeout = request._timeout
    .._followRedirects = request._followRedirects
    .._maxRedirects = request._maxRedirects;
  if (build != null) made = build(made);
  // A new object of `build` has only what the caller set. The options of the
  // call and the way to stop it come from here.
  return DoxHttpRequest(made.method, made.url, abortTrigger: stop.future)
    ..headers.addAll(made.headers)
    .._bodyBytes = made._bodyBytes
    .._hasBody = made._hasBody
    .._persistentConnection =
        made._persistentConnection && request._persistentConnection
    .._timeout = made._timeout ?? request._timeout
    .._followRedirects = made._followRedirects ?? request._followRedirects
    .._maxRedirects = made._maxRedirects ?? request._maxRedirects
    .._direct = request._direct
    .._stop = request._stop == null ? null : stop
    .._abortable = true
    .._targetNames = headers.isEmpty
        ? null
        : <String>{for (String name in headers.keys) name.toLowerCase()};
}

/// If [request] is of `send`, `get`, `post` or the others: its answer is
/// whole. Not exported.
bool isWholeCall(DoxHttpBaseRequest request) => request._stop != null;

/// The `abortTrigger` futures that complete at the timeout of a call. The
/// future is marked and not the request: a wrapper can make a new request and
/// copy only its `abortTrigger`.
final Expando<bool> _callStops = Expando<bool>();

/// If an abort of [request] is the timeout of the call around it. Not
/// exported.
bool stopsAtTimeout(DoxHttpBaseRequest request) {
  Future<void>? trigger = request.abortTrigger;
  return trigger != null && _callStops[trigger] != null;
}

/// Cancels the body of an answer that nobody gets. This closes its
/// connection when the body is not at its end. Not exported.
void dropAnswer(DoxHttpClientStreamedResponse response) {
  _dropBody(response.body);
}

/// A request with a body stream of the caller.
class _BodyRequest extends DoxHttpBaseRequest {
  _BodyRequest(super.method, super.url, this._body, {super.abortTrigger}) {
    _hasBody = true;
  }

  final Stream<List<int>> _body;

  @override
  Stream<List<int>> finalize() {
    super.finalize();
    return _body;
  }
}

/// Passes on the answer body of [DoxHttpBaseRequest.send] with no client,
/// and closes the client of the request when the body ends or is canceled.
class _ClosingBody {
  _ClosingBody(this._source, this._client) {
    _out = StreamController<Uint8List>(
      sync: true,
      onListen: _onListen,
      onCancel: _onCancel,
    );
  }

  final Stream<Uint8List> _source;
  final DoxHttpClient _client;
  late final StreamController<Uint8List> _out;
  StreamSubscription<Uint8List>? _sub;

  Stream<Uint8List> get stream => _out.stream;

  void _onListen() {
    StreamSubscription<Uint8List> sub = _source.listen(
      _out.add,
      onError: _out.addError,
      onDone: _onDone,
    );
    _sub = sub;
    _out
      ..onPause = sub.pause
      ..onResume = sub.resume;
  }

  void _onDone() {
    _client.close();
    _out.close();
  }

  Future<void> _onCancel() async {
    StreamSubscription<Uint8List>? sub = _sub;
    _sub = null;
    try {
      await sub?.cancel();
    } finally {
      _client.close();
    }
  }
}

/// A request with a body that is whole in memory, like `Request` of
/// `package:http`.
///
/// ```dart
/// DoxHttpRequest req = DoxHttpRequest('POST', url)
///   ..headers['accept'] = 'application/json'
///   ..body = '{"name":"dox"}';
/// DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
///   await req.send(client: client),
/// );
/// ```
///
/// The text [body] uses [encoding]: the `charset` of the `content-type`
/// header, or UTF-8.
class DoxHttpRequest extends DoxHttpBaseRequest {
  DoxHttpRequest(super.method, super.url, {super.abortTrigger});

  /// The length of [bodyBytes]. You can not set it.
  @override
  int get contentLength => _bodyBytes.length;

  @override
  set contentLength(int? value) {
    throw UnsupportedError(
      'Cannot set the contentLength property of '
      'non-streaming Request objects.',
    );
  }

  /// The body as bytes.
  Uint8List get bodyBytes => _bodyBytes;
  Uint8List _bodyBytes = Uint8List(0);

  set bodyBytes(List<int> value) {
    _checkFinalized();
    _hasBody = true;
    _bodyBytes = value is Uint8List ? value : Uint8List.fromList(value);
  }

  /// The encoding of [body]: the `charset` of the `content-type` header,
  /// or [utf8] when there is none. Setting it changes a `charset` that the
  /// header has, and does not add one. A
  /// `charset` that Dart does not know throws a [FormatException].
  Encoding get encoding {
    String? charset = _charsetOf(headers['content-type']);
    if (charset == null) return _encoding;
    Encoding? known = Encoding.getByName(charset);
    if (known == null) {
      throw FormatException('Unsupported encoding "$charset".');
    }
    return known;
  }

  Encoding _encoding = utf8;
  set encoding(Encoding value) {
    _checkFinalized();
    _encoding = value;
    String? type = headers['content-type'];
    if (type == null || !_hasCharset(type)) return;
    headers['content-type'] = '${_withoutCharset(type)}; charset=${value.name}';
  }

  /// The body as text, in [encoding].
  ///
  /// With no `content-type` header, setting it sets `content-type` to
  /// `text/plain; charset=<encoding>`. A text or XML `content-type` with
  /// no `charset` gets the `charset` of [encoding].
  String get body => _decodeAs(encoding, _bodyBytes);
  set body(String value) {
    bodyBytes = _encodeAs(encoding, value);
    String? type = headers['content-type'];
    if (type == null) {
      headers['content-type'] = 'text/plain; charset=${encoding.name}';
    } else if (_needsCharset(type) && !_hasCharset(type)) {
      headers['content-type'] = '$type; charset=${encoding.name}';
    }
  }

  /// The body as form fields (`application/x-www-form-urlencoded`).
  ///
  /// Setting it sets `content-type` to `application/x-www-form-urlencoded`
  /// when there is none. Another `content-type` throws a [StateError], and
  /// so does reading the fields of a request with another `content-type`.
  Map<String, String> get bodyFields {
    String? type = headers['content-type'];
    if (type == null || _mimeOf(type) != _form) {
      throw StateError(
        'Cannot access the body fields of a Request without '
        'content-type "$_form".',
      );
    }
    return Uri.splitQueryString(body, encoding: encoding);
  }

  set bodyFields(Map<String, String> fields) {
    String? type = headers['content-type'];
    if (type == null) {
      headers['content-type'] = _form;
    } else if (_mimeOf(type) != _form) {
      throw StateError(
        'Cannot set the body fields of a Request with '
        'content-type "${_mimeOf(type)}".',
      );
    }
    List<String> pairs = <String>[];
    for (MapEntry<String, String> field in fields.entries) {
      pairs.add(
        '${Uri.encodeQueryComponent(field.key, encoding: encoding)}='
        '${Uri.encodeQueryComponent(field.value, encoding: encoding)}',
      );
    }
    body = pairs.join('&');
  }

  @override
  Stream<List<int>> finalize() {
    super.finalize();
    return Stream<List<int>>.value(_bodyBytes);
  }

  static const String _form = 'application/x-www-form-urlencoded';

  /// `type/subtype` of a `content-type` value, in lower case.
  static String _mimeOf(String type) {
    int semi = type.indexOf(';');
    return (semi < 0 ? type : type.substring(0, semi)).trim().toLowerCase();
  }

  static bool _hasCharset(String type) => _charsetOf(type) != null;

  /// The `charset` of a `content-type` value, or null.
  static String? _charsetOf(String? type) {
    if (type == null) return null;
    for (String param in type.split(';').skip(1)) {
      String trimmed = param.trim();
      if (trimmed.toLowerCase().startsWith('charset=')) {
        String value = trimmed.substring(8).trim();
        if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
          value = value.substring(1, value.length - 1);
        }
        return value;
      }
    }
    return null;
  }

  /// A `content-type` value with its `charset` taken out.
  static String _withoutCharset(String type) {
    List<String> kept = <String>[];
    for (String param in type.split(';')) {
      if (!param.trim().toLowerCase().startsWith('charset=')) {
        kept.add(param.trim());
      }
    }
    return kept.join('; ');
  }

  /// The types that get a charset, like package:http.
  static bool _needsCharset(String type) {
    String mime = _mimeOf(type);
    return mime.startsWith('text/') ||
        mime == 'application/xml' ||
        mime == 'application/xml-external-parsed-entity' ||
        mime == 'application/xml-dtd' ||
        mime.endsWith('+xml');
  }
}

/// A request whose body you write to [sink] while it goes out, like
/// `StreamedRequest` of `package:http`.
///
/// ```dart
/// DoxHttpStreamedRequest req = DoxHttpStreamedRequest('PUT', url)
///   ..contentLength = 5;
/// Future<DoxHttpClientStreamedResponse> answer = req.send(client: client);
/// req.sink.add(utf8.encode('hello'));
/// await req.sink.close();
/// DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
///   await answer,
/// );
/// ```
///
/// Set [contentLength] when you know it. With no [contentLength], the body
/// goes out with `transfer-encoding: chunked`. Close [sink] at the end of
/// the body.
// ponytail: an empty body with no contentLength still goes out chunked (a
// `0` chunk); set contentLength = 0 for no body.
class DoxHttpStreamedRequest extends DoxHttpBaseRequest {
  DoxHttpStreamedRequest(super.method, super.url, {super.abortTrigger})
    : _controller = StreamController<List<int>>(sync: true);

  final StreamController<List<int>> _controller;

  /// Write the body here, and close it at the end.
  StreamSink<List<int>> get sink => _controller.sink;

  @override
  Stream<List<int>> finalize() {
    super.finalize();
    return _controller.stream;
  }
}
