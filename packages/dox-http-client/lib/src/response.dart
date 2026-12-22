part of 'client.dart';

/// The status and the headers of an answer. The body is in the subclasses.
abstract class DoxHttpClientResponseHead {
  DoxHttpClientResponseHead._(this.url, this.statusCode, this._lines)
    : _built = null;

  /// The same answer, for another form of the body.
  DoxHttpClientResponseHead._withHead(DoxHttpClientResponseHead head)
    : url = head.url,
      statusCode = head.statusCode,
      _lines = head._lines,
      _built = head._built {
    _copyRequest(head);
  }

  /// An answer that the caller builds, see [DoxHttpClientResponse].
  DoxHttpClientResponseHead._build(
    Uri? url,
    this.statusCode,
    _Built built,
    this._request,
  ) : url = url ?? _request?.url ?? Uri(),
      _lines = _noLines,
      _built = built {
    if (statusCode < 100) {
      throw ArgumentError('Invalid status code $statusCode.');
    }
    int? length = built.contentLength;
    if (length != null && length < 0) {
      throw ArgumentError('Invalid content length $length.');
    }
  }

  /// The URL that gave this answer. After a redirect, it is not the URL
  /// of the request.
  final Uri url;

  final int statusCode;

  /// The header lines from Rust: `name:value\n`, names in lower case.
  final Uint8List _lines;

  /// The values of an answer that the caller built. Null for an answer of
  /// a server: that one reads them from [_lines].
  final _Built? _built;

  // What was sent, to make [request] only when somebody asks for it.
  Uri? _sentUrl;
  String? _sentMethod;
  Map<String, String>? _sentHeaders;
  Object? _sentBody;
  DoxHttpBaseRequest? _request;

  void _setSent(
    Uri url,
    String method,
    Map<String, String>? headers,
    Object? body,
  ) {
    _sentUrl = url;
    _sentMethod = method;
    _sentHeaders = headers;
    _sentBody = body;
  }

  /// Takes the request of [other], eg. of the answer before a redirect.
  void _copyRequest(DoxHttpClientResponseHead other) {
    _sentUrl = other._sentUrl;
    _sentMethod = other._sentMethod;
    _sentHeaders = other._sentHeaders;
    _sentBody = other._sentBody;
    _request = other._request;
  }

  /// The request of this answer. It can not go out again. After a
  /// redirect it is the first request, and [url] is the last address.
  ///
  /// For a request object it is that object. For `get`, `post`, `send` and
  /// the others, the client makes it when you first read it. It has no
  /// body when the body was a stream. Null for an answer that you built
  /// with no `request`.
  ///
  /// The client keeps your header map and your bytes, and makes no copy. If
  /// you change them after the call and before you first read this, the
  /// request has the changed values.
  DoxHttpBaseRequest? get request {
    String? method = _sentMethod;
    if (_request != null || method == null) return _request;
    Object? body = _sentBody;
    Map<String, String>? headers = _sentHeaders;
    DoxHttpBaseRequest made = identical(body, _streamed)
        ? (_BodyRequest(method, _sentUrl!, const Stream<List<int>>.empty())
            ..headers.addAll(headers ?? const <String, String>{}))
        : _wholeRequest(
            method,
            _sentUrl!,
            headers,
            body is String ? body : null,
            body is Uint8List ? body : null,
          );
    made.finalize();
    return _request = made;
  }

  /// The length of the body in bytes, or null when it is not known. For a
  /// streamed answer it is the `content-length` header: null for a body in
  /// chunks and for a body that the client decoded (gzip, brotli).
  int? get contentLength {
    _Built? built = _built;
    if (built != null) return built.contentLength;
    String? length = headers['content-length'];
    return length == null ? null : int.tryParse(length);
  }

  /// If the answer is a redirect that `dart:io` can follow, like in
  /// package:http: 301, 302, 303, 307 and 308 for `GET` and `HEAD`, only 303
  /// for `POST`, and none for other methods.
  bool get isRedirect {
    _Built? built = _built;
    if (built != null) return built.isRedirect;
    return switch (_sentMethod) {
      'GET' || 'HEAD' => DoxHttpClient._redirects.contains(statusCode),
      'POST' => statusCode == 303,
      _ => false,
    };
  }

  /// False when the server sent `connection: close`.
  bool get persistentConnection {
    _Built? built = _built;
    if (built != null) return built.persistentConnection;
    String? value = headers['connection'];
    if (value == null) return true;
    for (String part in value.split(',')) {
      if (part.trim().toLowerCase() == 'close') return false;
    }
    return true;
  }

  /// The headers with each value on its own, like `headersSplitValues` of
  /// package:http. Use it for `set-cookie`: a cookie can have a `,` in its
  /// `expires`, and that one does not split it.
  Map<String, List<String>> get headersSplitValues {
    Map<String, List<String>> split = <String, List<String>>{};
    for (MapEntry<String, String> header in headers.entries) {
      split[header.key] = header.value.split(
        header.key == 'set-cookie' ? _cookieComma : _comma,
      );
    }
    return split;
  }

  static final RegExp _comma = RegExp(r'[ \t]*,[ \t]*');

  /// A `,` before the `name=` of the next cookie.
  static final RegExp _cookieComma = RegExp(
    r"[ \t]*,[ \t]*(?=[!#$%&'*+\-.^_`|~0-9A-Za-z]+=)",
  );

  /// The headers. The names are in lower case. A header that comes more
  /// than once has its values joined with `, `.
  late final Map<String, String> headers = _parseHeaders();

  /// The reason phrase of the status line, like `OK` or `Not Found`. Null
  /// when the server sent none. An HTTP/2 answer has none.
  late final String? reasonPhrase = _reason();

  String? _reason() {
    _Built? built = _built;
    if (built != null) return built.reasonPhrase;
    // Rust gives it as a first line with no name: `:OK\n`
    if (_lines.isEmpty || _lines[0] != 0x3a) return null;
    int end = _lines.indexOf(0x0a);
    return latin1.decode(_lines.sublist(1, end < 0 ? _lines.length : end));
  }

  /// One header, or null. [name] may be in any case.
  String? header(String name) => headers[name.toLowerCase()];

  Map<String, String> _parseHeaders() {
    _Built? built = _built;
    if (built != null) return built.headers;
    Map<String, String> map = <String, String>{};
    for (String line in latin1.decode(_lines).split('\n')) {
      int colon = line.indexOf(':');
      if (colon <= 0) continue;
      String name = line.substring(0, colon);
      String value = line.substring(colon + 1).trim();
      String? old = map[name];
      map[name] = old == null ? value : '$old, $value';
    }
    return Map<String, String>.unmodifiable(map);
  }
}

final Uint8List _noLines = Uint8List(0);

/// The body of a request whose body was a stream, in
/// [DoxHttpClientResponseHead._sentBody].
const Object _streamed = Object();

/// The values of an answer that the caller built.
class _Built {
  _Built(
    Map<String, String> headers,
    this.reasonPhrase,
    this.contentLength,
    this.isRedirect,
    this.persistentConnection,
  ) : headers = _lowerCase(headers);

  final Map<String, String> headers;
  final String? reasonPhrase;
  final int? contentLength;
  final bool isRedirect;
  final bool persistentConnection;

  /// Names in lower case, like those of an answer of a server.
  static Map<String, String> _lowerCase(Map<String, String> headers) {
    Map<String, String> map = <String, String>{};
    for (MapEntry<String, String> header in headers.entries) {
      String name = header.key.toLowerCase();
      String? old = map[name];
      map[name] = old == null ? header.value : '$old, ${header.value}';
    }
    return Map<String, String>.unmodifiable(map);
  }
}

/// The answer to a request of a [DoxHttpClient].
class DoxHttpClientResponse extends DoxHttpClientResponseHead {
  /// Builds an answer with a text body, eg. for a test, like `Response` of
  /// package:http. The text is encoded with the `charset` of the
  /// `content-type` in [headers], or as UTF-8.
  ///
  /// The names of [headers] become lower case, like those of a server.
  /// With no [url], the answer has the url of [request].
  DoxHttpClientResponse(
    String body,
    int statusCode, {
    DoxHttpBaseRequest? request,
    Uri? url,
    Map<String, String> headers = const <String, String>{},
    bool isRedirect = false,
    bool persistentConnection = true,
    String? reasonPhrase,
  }) : this._ofBytes(
         null,
         body,
         statusCode,
         request,
         url,
         _Built(headers, reasonPhrase, null, isRedirect, persistentConnection),
       );

  /// Builds an answer with a body of bytes, see [DoxHttpClientResponse.new].
  DoxHttpClientResponse.bytes(
    List<int> bodyBytes,
    int statusCode, {
    DoxHttpBaseRequest? request,
    Uri? url,
    Map<String, String> headers = const <String, String>{},
    bool isRedirect = false,
    bool persistentConnection = true,
    String? reasonPhrase,
  }) : this._ofBytes(
         bodyBytes,
         '',
         statusCode,
         request,
         url,
         _Built(headers, reasonPhrase, null, isRedirect, persistentConnection),
       );

  DoxHttpClientResponse._ofBytes(
    List<int>? bytes,
    String text,
    int statusCode,
    DoxHttpBaseRequest? request,
    Uri? url,
    _Built built,
  ) : bodyBytes = bytes == null
          ? _asBytes(
              _encodeAs(_encodingOf(built.headers['content-type']), text),
            )
          : _asBytes(bytes),
      super._build(url, statusCode, built, request);

  DoxHttpClientResponse._withHead(super.head, this.bodyBytes)
    : super._withHead();

  DoxHttpClientResponse._(
    super.url,
    super.statusCode,
    super.lines,
    this.bodyBytes,
  ) : super._();

  /// Reads the whole body of [response] and gives the answer with it, like
  /// `Response.fromStream` of `package:http`.
  static Future<DoxHttpClientResponse> fromStream(
    DoxHttpClientStreamedResponse response,
  ) async {
    return DoxHttpClientResponse._withHead(response, await response.toBytes());
  }

  /// The body as bytes.
  final Uint8List bodyBytes;

  /// The length of [bodyBytes].
  @override
  int get contentLength => bodyBytes.length;

  /// The body as text, with the `charset` of the `content-type`. With no
  /// charset, or one that Dart does not know, it is UTF-8. Bytes that are
  /// not correct UTF-8 become `\uFFFD`.
  late final String body = _decodeBody();

  String _decodeBody() {
    if (identical(_encodingOf(headers['content-type']), latin1)) {
      return latin1.decode(bodyBytes);
    }
    return DoxUtf8.decode(bodyBytes, allowMalformed: true);
  }

  /// The body as a JSON object.
  ///
  /// The future fails with a [FormatException] when the body is not
  /// correct UTF-8 or JSON, or is JSON but not an object (for example a
  /// list).
  // ponytail: decodes on this isolate; the Future leaves room to move big
  // bodies to another isolate later without an API change.
  Future<Map<String, dynamic>> json() async {
    Object? value = JsonReader.decode(bodyBytes);
    if (value is Map<String, dynamic>) return value;
    throw FormatException(
      'The body is not a JSON object: ${value.runtimeType}',
    );
  }

  /// The body as a [T], made by [fromJson] from the JSON object.
  ///
  /// ```dart
  /// UserInfo user = await res.jsonAs(UserInfo.fromJson);
  /// ```
  ///
  /// It fails like [json], and with each error that [fromJson] throws.
  Future<T> jsonAs<T>(T Function(Map<String, dynamic>) fromJson) async {
    return fromJson(await json());
  }
}

/// The answer to a request of [DoxHttpClient.sendStreamed]. The future of
/// the request completes with it when the head of the answer is there. The
/// body comes later, in [body].
class DoxHttpClientStreamedResponse extends DoxHttpClientResponseHead {
  /// Builds an answer whose body is [body], eg. for a test, like
  /// `StreamedResponse` of package:http. [body] must be a stream with one
  /// subscription. The names of [headers] become lower case. With no
  /// [url], the answer has the url of [request].
  DoxHttpClientStreamedResponse(
    Stream<List<int>> body,
    int statusCode, {
    int? contentLength,
    DoxHttpBaseRequest? request,
    Uri? url,
    Map<String, String> headers = const <String, String>{},
    bool isRedirect = false,
    bool persistentConnection = true,
    String? reasonPhrase,
  }) : body = body is Stream<Uint8List> ? body : body.map(_asBytes),
       super._build(
         url,
         statusCode,
         _Built(
           headers,
           reasonPhrase,
           contentLength,
           isRedirect,
           persistentConnection,
         ),
         request,
       );

  DoxHttpClientStreamedResponse._withHead(super.head, this.body)
    : super._withHead();

  DoxHttpClientStreamedResponse._(
    super.url,
    super.statusCode,
    super.lines,
    this.body,
  ) : super._();

  /// The body as it comes. A stream with one subscription.
  ///
  /// You must listen to it or cancel it. A body that nobody uses keeps its
  /// connection open. The client reads at most about 512 KiB ahead: when the
  /// listener pauses, the client stops to read the connection.
  ///
  /// A failure after the head (the connection closes, a chunk or the gzip
  /// data is not correct, the body is over `maxResponseSize`) is an error
  /// event with a [DoxHttpClientException]. Then the stream closes. When the
  /// subscription is canceled before the end, the client closes the
  /// connection.
  final Stream<Uint8List> body;

  /// For the parts of [body]. Those of a server are new lists. The stream
  /// of an answer that the caller built may use its buffer again.
  BytesBuilder _newBuilder() => BytesBuilder(copy: _built != null);

  /// Reads the whole [body] as bytes.
  Future<Uint8List> toBytes() async {
    BytesBuilder bytes = _newBuilder();
    await for (Uint8List part in body) {
      bytes.add(part);
    }
    return bytes.takeBytes();
  }

  /// Reads the whole [body] as text in [encoding]. Like package:http it
  /// does not look at the `content-type`, and bytes that are not correct
  /// fail with a [FormatException].
  Future<String> bytesToString([Encoding encoding = utf8]) async {
    if (!identical(encoding, utf8)) return encoding.decodeStream(body);
    return DoxUtf8.decode(await toBytes());
  }

  /// The [body] as text in [encoding], in parts.
  Stream<String> toStringStream([Encoding encoding = utf8]) {
    return encoding.decoder.bind(body);
  }
}

Uint8List _asBytes(List<int> bytes) {
  return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
}

/// The encoding that a `content-type` value names, or UTF-8.
Encoding _encodingOf(String? type) {
  if (type == null || !type.contains(';')) return utf8;
  return Encoding.getByName(DoxHttpRequest._charsetOf(type)) ?? utf8;
}

/// A text body as bytes. It is UTF-8, or Latin-1 when [type] names that
/// charset and has all characters of [text].
Uint8List _encodeText(String text, String? type) {
  if (identical(_encodingOf(type), latin1)) {
    try {
      return latin1.encode(text);
    } on ArgumentError {
      // released versions sent UTF-8 here, and did not fail
    }
  }
  return DoxUtf8.encode(text);
}

/// [text] in [encoding].
List<int> _encodeAs(Encoding encoding, String text) =>
    identical(encoding, utf8) ? DoxUtf8.encode(text) : encoding.encode(text);

/// The text of [bytes] in [encoding].
String _decodeAs(Encoding encoding, List<int> bytes) =>
    identical(encoding, utf8) ? DoxUtf8.decode(bytes) : encoding.decode(bytes);
