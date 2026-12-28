import 'dart:io';
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_convert/json_reader.dart';
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/form_data_visitor.dart';
import 'package:dox_core/http/request/form_input.dart';
import 'package:dox_core/http/request/small_multipart.dart';
import 'package:dox_core/http/request/url_encoded.dart';
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/server/dox_server.dart';

/// What kind of body a request has.
enum BodyKind {
  /// no `Content-Type`
  none,

  /// JSON (`application/json` or any `+json` type)
  json,

  /// a `Content-Type` of JSON, but the bytes are not valid JSON
  invalidJson,

  /// `application/x-www-form-urlencoded`
  urlEncoded,

  /// `multipart/form-data`
  multipart,

  /// any other `Content-Type`
  other,
}

/// The errors of a body that an app can not use. A DTO and `req.body` give the
/// same ones. Not exported.
abstract final class BodyErrors {
  static const String json = 'The body is not valid JSON';
  static const String form = 'The form body is not valid';
  static const String tooDeep = 'The body is nested too deep';
}

/// The 400 for a read of a body that is not valid. An app catches it as a
/// [BadRequestException]. Not exported: Dox tells it from the other errors,
/// because the client made it, also in a read after the answer.
class BadBodyException extends BadRequestException {
  BadBodyException(String message) : super(message: message);
}

/// The body of a request, read once.
///
/// [map] and [json] throw a [BadRequestException] when the body is not valid
/// JSON, not a valid form, or JSON with too many levels. [kind], [text] and
/// [parts] never throw, so an app can answer such a body itself.
class RequestBody {
  RequestBody(
    Map<String, dynamic> map, {
    this._kind = BodyKind.none,
    this._json,
    this.text,
    this.parts,
    this._unselectedFiles,
  }) : _map = map,
       _error = _kind == BodyKind.invalidJson ? BodyErrors.json : null;

  /// A urlencoded body with a bad `%` code or a character that is not encoded.
  RequestBody._badForm(this.text, this._request)
    : _map = null,
      _kind = BodyKind.urlEncoded,
      _json = null,
      parts = null,
      _error = BodyErrors.form;

  /// An empty body. Its map is made on the first read of [map], so a
  /// request with no body (most GETs) makes no map. Each body has its own
  /// map, never a shared one, because apps write into it.
  RequestBody.empty()
    : _map = null,
      _kind = BodyKind.none,
      _json = null,
      text = null,
      parts = null;

  /// A JSON body that is not parsed yet. The first read of [kind], [json]
  /// or [map] parses it. A DTO that reads the bytes needs no map.
  RequestBody._unread(this._unread)
    : _map = null,
      _kind = BodyKind.json,
      _json = null,
      text = null,
      parts = null;

  _UnreadJson? _unread;

  void _parse() {
    _UnreadJson? unread = _unread;
    if (unread == null) return;
    _unread = null;
    try {
      var (Object? data, JsonFault? fault) = JsonReader.decodeBody(
        unread.bytes,
        maxDepth: Dox().config.maxJsonDepth,
      );
      _json = data;
      if (fault == JsonFault.tooDeep) {
        _error = BodyErrors.tooDeep;
        _request = unread.request;
      } else if (fault == JsonFault.notFinite) {
        // an app can use the body, but it can not send this number back
        RequestState.of(unread.request).hasInfinity = true;
      }
      if (data is Map<String, dynamic>) _map = data;
    } catch (err) {
      _kind = BodyKind.invalidJson;
      _error = BodyErrors.json;
      _request = unread.request;
    }
  }

  /// one of [BodyErrors], or null for a body that an app can use
  String? _error;

  /// the request of a body with an [_error]
  HttpRequest? _request;

  /// The request that gets its error answer now. While this runs, a body with
  /// an [_error] reads as empty, see [readBadBodyAsEmpty].
  static HttpRequest? _answered;

  bool get _readsAsEmpty =>
      _error != null && _request != null && identical(_request, _answered);

  /// [_parse], and the 400 of [_error]: the same one for each read.
  void _read() {
    _parse();
    if (_error case String error) {
      if (_readsAsEmpty) return;
      throw BadBodyException(error);
    }
  }

  Map<String, dynamic>? _map;

  /// The body as a map (`req.body`). A repeated form key keeps the last
  /// value. Bracket keys nest: `tags[]=a&tags[]=b` gives a list.
  /// A body that is not valid throws a [BadRequestException].
  Map<String, dynamic> get map {
    _read();
    // not kept: after the error answer, a read gives the error again
    if (_readsAsEmpty) return <String, dynamic>{};
    return _map ??= <String, dynamic>{};
  }

  /// The kind of the body. It never throws.
  BodyKind get kind {
    _parse();
    return _kind;
  }

  BodyKind _kind;

  /// The decoded JSON value, any type. A body that is not valid throws a
  /// [BadRequestException].
  Object? get json {
    _read();
    return _json;
  }

  Object? _json;

  /// The raw text of an urlencoded body.
  final String? text;

  /// The parts of a multipart body, in order, with repeated keys.
  final List<MapEntry<String, Object>>? parts;

  Set<MapEntry<String, Object>>? _unselectedFiles;

  /// True when [part], one of [parts], is a file input with no file: the
  /// client sent `filename=""`. Its value is a text, usually `''`, the same as
  /// for an empty text field, and this tells the two apart.
  ///
  /// Only the filename counts. A client that is not a browser form can send
  /// content with an empty filename: then this is true, and the value is that
  /// content as text.
  bool isUnselectedFile(MapEntry<String, Object> part) =>
      _unselectedFiles?.contains(part) ?? false;
}

/// The bytes of a JSON body that is not parsed yet.
class _UnreadJson {
  const _UnreadJson(this.request, this._bytes);

  final HttpRequest request;

  /// null when the server holds the body
  final Uint8List? _bytes;

  /// A body that the server holds is asked for again, not kept: a view on
  /// the read buffer of the server would keep that whole buffer alive.
  Uint8List get bytes => _bytes ?? DoxServer.adapter.heldBody(request)!;
}

/// The bytes of a JSON body that nothing has read yet, else null: a
/// middleware can change the map, so then a DTO reads the map.
/// Not exported.
Uint8List? unreadJson(RequestBody body) => body._unread?.bytes;

/// The map of [body], or null when it is an empty body that made no map
/// yet. Not exported.
Map<String, dynamic>? madeBodyMap(RequestBody body) {
  body._read();
  return body._map;
}

/// True for a [body] that is not valid: a read of its values throws. Not
/// exported.
bool isBadBody(RequestBody body) {
  body._parse();
  return body._error != null;
}

/// True when [body] is not valid, and reads as empty now. Not exported.
bool readsAsEmpty(RequestBody body) => body._readsAsEmpty;

/// Runs [answer], which makes the error answer of [request]. The code of the
/// app can read the input there, for example for an error page. A body that is
/// not valid then gives no values, and not one more error. Not exported.
T readBadBodyAsEmpty<T>(HttpRequest request, T Function() answer) {
  HttpRequest? before = RequestBody._answered;
  RequestBody._answered = request;
  try {
    return answer();
  } finally {
    RequestBody._answered = before;
  }
}

/// For tests only (not exported): false while an empty body has not made
/// its map yet.
bool debugBodyMapMade(RequestBody body) => body._map != null;

class HttpBody {
  /// header text => its parsed type. Most apps get a few types again and
  /// again, so each one is parsed once.
  static final Map<String, ContentType> _types = <String, ContentType>{};

  /// the most texts kept. When full, the map starts again.
  static const int _maxTypes = 64;

  /// The `Content-Type` of a request on the native server. A header text
  /// seen before gives the same parsed object (a [ContentType] can not
  /// change), so it is not parsed again. Other headers use their own
  /// `contentType`.
  static ContentType? contentTypeOf(HttpHeaders headers) {
    // request headers that can not change: the cache is safe
    if (!DoxServer.adapter.fixedHeaders(headers)) {
      return headers.contentType;
    }
    String? text = headers.value(HttpHeaders.contentTypeHeader);
    if (text == null) return null;
    ContentType? type = _types[text];
    if (type != null) return type;
    type = ContentType.parse(text);

    /// a multipart boundary is new on each request. Not worth keeping.
    if (!text.contains('boundary')) {
      if (_types.length >= _maxTypes) _types.clear();
      _types[text] = type;
    }
    return type;
  }

  /// [contentType] is the `Content-Type` of [request] when the caller
  /// already read it. Else it is read here.
  static Future<RequestBody> read(
    HttpRequest request, [
    ContentType? contentType,
  ]) async {
    contentType ??= contentTypeOf(request.headers);
    if (contentType == null) return RequestBody.empty();

    RequestBody? now = readNow(request, contentType);
    if (now != null) return now;

    if (HttpBody.isJson(contentType)) {
      Uint8List bytes = await readBytes(request, Dox().config.maxBodySize);
      return _json(bytes, _UnreadJson(request, bytes));
    }

    if (HttpBody.isFormData(contentType)) {
      int max = Dox().config.maxMultipartSize;
      _checkContentLength(request, max);
      FormDataVisitor visitor = FormDataVisitor(
        request,
        limit(request, max),
        boundary: contentType.parameters['boundary'],
        memoryLimit: Dox().config.maxBodySize,
        maxParts: Dox().config.maxFormFields,
      );
      await visitor.process();
      return RequestBody(
        const FormInput().nested(visitor.inputs, () => visitor.parts),
        kind: BodyKind.multipart,
        parts: visitor.parts,
        unselectedFiles: visitor.unselectedFiles,
      );
    }

    return _urlEncoded(
      request,
      await readBytes(request, Dox().config.maxBodySize),
    );
  }

  /// [read] for a `Route.webhook`. The bytes stay in `RequestState.rawBody`,
  /// because the signature is made from them and a middleware can parse the
  /// body before the check. A multipart body is not parsed.
  static Future<RequestBody> readWebhook(
    HttpRequest request,
    ContentType contentType,
    int max,
  ) async {
    int most = Dox().config.maxBodySize;
    Uint8List bytes = await readBytes(request, max < most ? max : most);
    RequestState.of(request).rawBody = bytes;
    if (isJson(contentType)) return _json(bytes, _UnreadJson(request, bytes));
    if (isUrlEncoded(contentType)) return _urlEncoded(request, bytes);
    return RequestBody(<String, dynamic>{}, kind: BodyKind.other);
  }

  /// The body, when it can be made with no wait: a JSON or a form body
  /// on the native server (it holds the whole body already, up to 1 MiB),
  /// or a body type that Dox does not read. null when it needs [read]
  /// (dart:io, a bigger body that streams, or a multipart body of an
  /// unusual form). Throws 413 like [read].
  static RequestBody? readNow(HttpRequest request, ContentType contentType) {
    bool json = HttpBody.isJson(contentType);
    bool urlEncoded = !json && HttpBody.isUrlEncoded(contentType);
    if (!json && !urlEncoded) {
      if (HttpBody.isFormData(contentType)) {
        return _smallMultipart(request, contentType);
      }
      return RequestBody(<String, dynamic>{}, kind: BodyKind.other);
    }
    Uint8List? bytes = _heldBody(request);
    if (bytes == null) return null;
    int max = Dox().config.maxBodySize;
    _checkContentLength(request, max);
    if (bytes.length > max) throw PayloadTooLargeException();
    return json
        ? _json(bytes, _UnreadJson(request, null))
        : _urlEncoded(request, bytes);
  }

  /// A multipart body that the server holds already, or null when
  /// [FormDataVisitor] must read it.
  static RequestBody? _smallMultipart(
    HttpRequest request,
    ContentType contentType,
  ) {
    Uint8List? bytes = _heldBody(request);
    if (bytes == null) return null;
    int max = Dox().config.maxMultipartSize;
    _checkContentLength(request, max);
    if (bytes.length > max ||
        bytes.length > Dox().config.maxBodySize ||
        bytes.length > multipartMemoryLimit) {
      return null;
    }
    SmallMultipart? form = SmallMultipart.parse(
      bytes,
      contentType.parameters['boundary'],
      maxParts: Dox().config.maxFormFields,
    );
    if (form == null) return null;
    return RequestBody(
      const FormInput().nested(form.inputs, () => form.parts),
      kind: BodyKind.multipart,
      parts: form.parts,
      unselectedFiles: form.unselectedFiles,
    );
  }

  /// the whole body when the server holds it already (native, or the pure
  /// Dart server up to 64 KiB), else null: it streams
  static Uint8List? _heldBody(HttpRequest request) =>
      DoxServer.adapter.heldBody(request);

  static RequestBody _json(Uint8List bytes, _UnreadJson unread) {
    return bytes.isEmpty ? RequestBody.empty() : RequestBody._unread(unread);
  }

  /// [request] sent more form fields than `maxFormFields`: 413, and the
  /// connection closes after the answer. A client that sends such a body
  /// sends it again on a connection that stays open.
  static Never tooManyFields(HttpRequest request) {
    request.response.persistentConnection = false;
    throw PayloadTooLargeException();
  }

  /// true when the urlencoded [bytes] hold more than [max] fields. A field
  /// is the text between two `&`. An empty one (`a=1&&b=2`) is no field.
  static bool _moreFieldsThan(Uint8List bytes, int max) {
    // fields are split by `&`: a short body can not have too many
    if (bytes.length <= max) return false;
    int fields = 0;
    bool inField = false;
    for (int i = 0; i < bytes.length; i++) {
      if (bytes[i] == 0x26) {
        inField = false;
      } else if (!inField) {
        inField = true;
        if (++fields > max) return true;
      }
    }
    return false;
  }

  static RequestBody _urlEncoded(HttpRequest request, Uint8List bytes) {
    if (_moreFieldsThan(bytes, Dox().config.maxFormFields)) {
      tooManyFields(request);
    }
    String text = DoxUtf8.decode(bytes, allowMalformed: true);
    Map<String, dynamic>? map = UrlEncoded.parse(bytes);
    try {
      if (map == null) {
        map = Uri.splitQueryString(text);
        // it leaves out a field with no name, and does not look at its value
        if (text.startsWith('=') || text.contains('&=')) {
          const FormInput().pairs(text);
        }
      }
      map = const FormInput().nested(map, () => const FormInput().pairs(text));
    } on ValidationException {
      rethrow;
    } catch (_) {
      // it is a 400 only when the app reads it
      return RequestBody._badForm(text, request);
    }
    return RequestBody(map, kind: BodyKind.urlEncoded, text: text);
  }

  /// read the whole body, but stop with 413 once it passes [max] bytes.
  static Future<Uint8List> readBytes(HttpRequest request, int max) async {
    _checkContentLength(request, max);

    /// the server holds the whole body already, or reads a big one in one
    /// buffer outside the Dart heap: no stream needed.
    Future<Uint8List>? whole = DoxServer.adapter.readBody(request, max);
    if (whole != null) return whole;
    BytesBuilder builder = BytesBuilder(copy: false);
    await for (List<int> chunk in limit(request, max)) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  /// pass the body through, but throw 413 once it passes [max] bytes.
  /// this catches clients that lie about or skip Content-Length.
  ///
  /// A body that stops part way (the client went away, or the native
  /// server already answered 413 or 408 for it) is a 400: the client's
  /// fault, so it is not reported as an app error.
  static Stream<List<int>> limit(Stream<List<int>> body, int max) async* {
    int total = 0;
    try {
      await for (List<int> chunk in body) {
        total += chunk.length;
        if (total > max) throw PayloadTooLargeException();
        yield chunk;
      }
    } on HttpException {
      throw BadRequestException(message: 'The request body did not come whole');
    }
  }

  /// cheap early check: refuse before reading a single byte.
  static void _checkContentLength(HttpRequest request, int max) {
    if (request.contentLength > max) throw PayloadTooLargeException();
  }

  /// http request data is form data
  static bool isFormData(ContentType? contentType) {
    return contentType != null && _kindOf(contentType) == _formData;
  }

  /// http request data is json
  static bool isJson(ContentType? contentType) {
    return contentType != null && _kindOf(contentType) == _jsonKind;
  }

  /// http request data is application/x-www-form-urlencoded
  static bool isUrlEncoded(ContentType? contentType) {
    return contentType != null && _kindOf(contentType) == _urlEncodedKind;
  }

  static const int _other = 0;
  static const int _jsonKind = 1;
  static const int _urlEncodedKind = 2;
  static const int _formData = 3;

  /// the last type seen and its kind. [contentTypeOf] gives the same
  /// object for the same header text, so most requests hit this and
  /// make no lower case strings.
  static ContentType? _lastType;
  static int _lastKind = _other;

  static int _kindOf(ContentType type) {
    if (identical(type, _lastType)) return _lastKind;
    int kind = _has(type, 'json')
        ? _jsonKind
        : type.primaryType.toLowerCase() == 'application' &&
              type.subType.toLowerCase() == 'x-www-form-urlencoded'
        ? _urlEncodedKind
        : _has(type, 'form-data')
        ? _formData
        : _other;
    _lastType = type;
    _lastKind = kind;
    return kind;
  }

  /// [part] (no `/` in it) is in the mime type of [type], in any case.
  /// The two halves, not `mimeType`: that getter makes a new string on
  /// each call.
  static bool _has(ContentType type, String part) {
    return type.primaryType.toLowerCase().contains(part) ||
        type.subType.toLowerCase().contains(part);
  }
}
