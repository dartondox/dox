import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/form_input.dart';
import 'package:dox_core/http/request/form_data_visitor.dart';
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

/// The body of a request, read once.
class RequestBody {
  RequestBody(
    Map<String, dynamic> map, {
    this.kind = BodyKind.none,
    this.json,
    this.text,
    this.parts,
  }) : _map = map;

  /// An empty body. Its map is made on the first read of [map], so a
  /// request with no body (most GETs) makes no map. Each body has its own
  /// map, never a shared one, because apps write into it.
  RequestBody.empty()
    : _map = null,
      kind = BodyKind.none,
      json = null,
      text = null,
      parts = null;

  Map<String, dynamic>? _map;

  /// The body as a map (`req.body`). A repeated form key keeps the last
  /// value. Bracket keys nest: `tags[]=a&tags[]=b` gives a list.
  Map<String, dynamic> get map => _map ??= <String, dynamic>{};

  final BodyKind kind;

  /// The decoded JSON value, any type (a DTO reads this).
  final Object? json;

  /// The raw text of an urlencoded body.
  final String? text;

  /// The parts of a multipart body, in order, with repeated keys.
  final List<MapEntry<String, Object>>? parts;
}

/// The map of [body], or null when it is an empty body that made no map
/// yet. Not exported.
Map<String, dynamic>? madeBodyMap(RequestBody body) => body._map;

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
      return _json(await readBytes(request, Dox().config.maxBodySize));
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
      );
    }

    return _urlEncoded(await readBytes(request, Dox().config.maxBodySize));
  }

  /// The body, when it can be made with no wait: a JSON or urlencoded body
  /// on the native server (it holds the whole body already, up to 1 MiB),
  /// or a body type that Dox does not read. null when it needs [read]
  /// (dart:io, a bigger body that streams, or multipart). Throws 413 like
  /// [read].
  static RequestBody? readNow(HttpRequest request, ContentType contentType) {
    bool json = HttpBody.isJson(contentType);
    bool urlEncoded = !json && HttpBody.isUrlEncoded(contentType);
    if (!json && !urlEncoded) {
      if (HttpBody.isFormData(contentType)) return null;
      return RequestBody(<String, dynamic>{}, kind: BodyKind.other);
    }
    Uint8List? bytes = _heldBody(request);
    if (bytes == null) return null;
    int max = Dox().config.maxBodySize;
    _checkContentLength(request, max);
    if (bytes.length > max) throw PayloadTooLargeException();
    return json ? _json(bytes) : _urlEncoded(bytes);
  }

  /// the whole body when the server holds it already (native, or the pure
  /// Dart server up to 64 KiB), else null: it streams
  static Uint8List? _heldBody(HttpRequest request) =>
      DoxServer.adapter.heldBody(request);

  static RequestBody _json(Uint8List bytes) {
    if (bytes.isEmpty) return RequestBody.empty();
    int depth = Dox().config.maxJsonDepth;
    // each level takes 2 bytes or more: a short body is never too deep
    if (bytes.length > 2 * depth && tooDeep(bytes, depth)) {
      return RequestBody(<String, dynamic>{}, kind: BodyKind.invalidJson);
    }
    try {
      Object? data = JSON.parse(bytes);
      return RequestBody(
        data is Map<String, dynamic> ? data : <String, dynamic>{},
        kind: BodyKind.json,
        json: data,
      );
    } catch (err) {
      return RequestBody(<String, dynamic>{}, kind: BodyKind.invalidJson);
    }
  }

  /// true when the arrays and objects of the JSON [bytes] nest deeper
  /// than [max]. One pass over the bytes, strings skipped.
  static bool tooDeep(Uint8List bytes, int max) {
    int depth = 0;
    int n = bytes.length;
    for (int i = 0; i < n; i++) {
      int c = bytes[i];
      if (c == 0x22) {
        // a string: up to its closing quote, an escape skips a byte
        for (i++; i < n; i++) {
          int s = bytes[i];
          if (s == 0x5c) {
            i++;
          } else if (s == 0x22) {
            break;
          }
        }
      } else if (c == 0x5b || c == 0x7b) {
        if (++depth > max) return true;
      } else if (c == 0x5d || c == 0x7d) {
        depth--;
      }
    }
    return false;
  }

  static RequestBody _urlEncoded(Uint8List bytes) {
    int max = Dox().config.maxFormFields;
    // fields are split by `&`: a short body can not have too many
    if (bytes.length > max) {
      // an empty field (`a=1&&b=2`) is dropped by the parser: no count
      int fields = 0;
      bool inField = false;
      for (int i = 0; i < bytes.length; i++) {
        if (bytes[i] == 0x26) {
          inField = false;
        } else if (!inField) {
          inField = true;
          if (++fields > max) throw PayloadTooLargeException();
        }
      }
    }
    String text = utf8.decode(bytes, allowMalformed: true);
    Map<String, dynamic> map = <String, dynamic>{};
    try {
      map = Uri.splitQueryString(text);
    } catch (err) {
      /// bad percent encoding: an empty body
    }
    map = const FormInput().nested(map, () => const FormInput().pairs(text));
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
      keep(request, chunk.length);
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  /// Dox keeps [n] more body bytes of [request] in memory: the server
  /// counts them in its memory budget. Throws 503 when the server holds
  /// all the bytes it may.
  static void keep(HttpRequest request, int n) {
    // a body the server holds whole counts there already
    if (_heldBody(request) != null) return;
    if (!DoxServer.adapter.keepBody(request, n)) {
      throw HttpStatusException(HttpStatus.serviceUnavailable);
    }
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
