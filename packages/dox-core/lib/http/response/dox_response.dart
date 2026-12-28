import 'dart:convert' show base64;
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_response_handler.dart';
import 'package:dox_core/http/request/trusted_proxy.dart';
import 'package:mime/mime.dart';

class DoxResponse {
  /// content can be anything
  /// String, int, Map, json serializable object, `Stream<List<int>>`
  dynamic _contentData;

  /// made on first use: most responses set no header, cookie or replace
  Map<String, dynamic>? _headerMap;

  /// names in [_headerMap] that replace a value already on the response
  Set<String>? _replaced;
  int? _statusCode;
  ContentType? _contentType;

  /// a UTF-8 text body that is already encoded, set by [contentBytes]
  Uint8List? _textBytes;

  /// the text of [_textBytes], made by the first [getContent]
  String? _decoded;

  /// cookies and their expire flag. the header is made in [process],
  /// when Dox knows if the request came over https.
  List<(DoxCookie, bool)>? _cookies;

  /// content can be anything
  /// String, int, Map, json serializable object, `Stream<List<int>>`, File
  DoxResponse(this._contentData) {
    if (_contentData is StreamFile) {
      _contentType = _contentData.contentType;
    }

    dynamic data = _contentData;
    if (data is DownloadableFile) {
      header(FILE_DOWNLOAD_HEADER, data.contentDisposition);
      _contentType = data.contentType;
      _contentData = StreamFile(
        data.contentType,
        data.stream,
        length: data.length,
      );
    }
  }

  /// Set response status code default 200
  /// ```
  /// res.statusCode(200);
  /// ```
  DoxResponse statusCode(int code) {
    _statusCode = code;
    return this;
  }

  /// The status set with [statusCode], or null (200).
  int? get status => _statusCode;

  /// The headers set with [header], by name.
  Map<String, dynamic> get headers => _headerMap ??= <String, dynamic>{};

  /// Set response status code default 200
  /// ```
  /// res.setContent({"foo": "bar"});
  /// ```
  DoxResponse content(dynamic content) {
    _contentData = content;
    _textBytes = null;
    _decoded = null;
    return this;
  }

  /// Set a text body that is already encoded as UTF-8. The bytes are
  /// sent as they are, with no second encode. Like a `String` body, it
  /// is sent as `text/html` with `CoreFlags.htmlStrings` when no content
  /// type is set. [getContent] gives the text, so a middleware that
  /// reads a `String` body works the same.
  /// ```
  /// res.contentBytes(utf8.encode('<p>Hello</p>'));
  /// ```
  DoxResponse contentBytes(Uint8List utf8Text) {
    _contentData = null;
    _textBytes = utf8Text;
    _decoded = null;
    return this;
  }

  /// Get original content data. For a body set with [contentBytes], the
  /// text of the bytes.
  /// ```
  /// res.getContent();
  /// ```
  /// Only read the value. To change the answer, set a new one with
  /// [content]. A change inside the value (eg. a new key in the map) is
  /// not sent when the body is encoded already: after `ETag`, and in a
  /// shared answer of `SingleFlight`, where other requests have the same
  /// value.
  dynamic getContent() {
    Uint8List? bytes = _textBytes;
    if (bytes == null) {
      dynamic content = _contentData;
      // the bytes stay: a read does not cost a second encode
      return content is JsonBytes ? content.value : content;
    }
    return _decoded ??= DoxUtf8.decode(bytes, allowMalformed: true);
  }

  /// The body as UTF-8 bytes: the bytes of [contentBytes], or a `String`
  /// body encoded. Null when the body is not text, eg. JSON or a file.
  /// ```
  /// res.getContentBytes();
  /// ```
  Uint8List? getContentBytes() {
    Uint8List? bytes = _textBytes;
    if (bytes != null) return bytes;
    dynamic content = _contentData;
    return content is String ? utf8Bytes(content) : null;
  }

  /// set stream data to response
  /// ```
  /// res.stream(streamData);
  /// ```
  DoxResponse stream(Stream<List<int>> stream) {
    content(stream);
    return this;
  }

  /// set content type such as json, text, html
  /// ```
  /// res.statusCode(ContentType.json);
  /// ```
  DoxResponse contentType(ContentType contentType) {
    _contentType = contentType;
    return this;
  }

  /// set a header. It replaces the header with the same name, in any
  /// case (`cache-control` and `Cache-Control` are one header).
  /// ```
  /// res.header('Authorization', 'Bearer xxx');
  /// ```
  /// A value that is already on the response (for example one set by a
  /// middleware) stays, and this one is added as a second value.
  /// [replace] true removes that value first. When [replace] is null,
  /// `CoreFlags.replaceHeaders` decides, but `Vary` and `Set-Cookie` are
  /// lists, so the flag does not replace them (CORS adds `Vary: Origin`).
  DoxResponse header(String key, dynamic value, {bool? replace}) {
    Map<String, dynamic> map = headers;
    if (map.isNotEmpty) {
      String name = key.toLowerCase();
      map.removeWhere((String k, dynamic _) => k.toLowerCase() == name);
      _replaced?.removeWhere((String k) => k.toLowerCase() == name);
    }
    map[key] = value;
    if (replace ?? (Dox().flags.replaceHeaders && !_isList(key))) {
      (_replaced ??= <String>{}).add(key);
    }
    return this;
  }

  /// Set cookie
  /// ```
  /// var DoxCookie('key', 'value');
  /// res.cookie(cookie);
  /// ```
  DoxResponse cookie(DoxCookie cookie, {bool setExpire = false}) {
    (_cookies ??= <(DoxCookie, bool)>[]).add((cookie, setExpire));
    return this;
  }

  /// set cache
  /// ```
  /// res.cache(Duration(seconds: 10));
  /// ```
  DoxResponse cache(Duration duration) {
    return header(
      HttpHeaders.cacheControlHeader,
      'max-age=${duration.inSeconds}',
    );
  }

  /// Set list of headers by Map. A key in [values] replaces the header
  /// with the same name, in any case (`cache-control` and
  /// `Cache-Control` are one header). Other headers stay.
  /// ```
  /// res.withHeaders({'Authorization' : 'Bearer xxx'});
  /// ```
  DoxResponse withHeaders(Map<String, dynamic> values) {
    for (MapEntry<String, dynamic> entry in values.entries) {
      header(entry.key, entry.value);
    }
    return this;
  }

  /// This function is for internal use only
  dynamic process(HttpRequest request) {
    /// a WebSocket route behind a `next` middleware: the socket is open
    if (_contentData is WebSocket) return null;
    HttpHeaders headers = request.response.headers;
    Set<String>? replaced = _replaced;
    _headerMap?.forEach((String key, dynamic value) {
      /// Content-Type has one value. `add` would keep the default
      /// `text/plain` too, and the response fails with
      /// "More than one value for header content-type".
      if ((replaced?.contains(key) ?? false) ||
          (key.length == 12 &&
              key.toLowerCase() == HttpHeaders.contentTypeHeader)) {
        headers.set(key, value);
      } else {
        headers.add(key, value);
      }
    });
    if (_statusCode != null) {
      request.response.statusCode = _statusCode!;
    }
    dynamic content = _contentData;
    if (_contentType == null && content is File) {
      _contentType = ContentType.parse(
        lookupMimeType(content.path) ?? 'application/octet-stream',
      );
    }
    if (_contentType != null) {
      request.response.headers.contentType = _contentType;
    } else if ((content is String || _textBytes != null) &&
        !(_headerMap?.keys.any(_isContentType) ?? false)) {
      htmlForText(request.response);
    }
    List<(DoxCookie, bool)>? cookies = _cookies;
    if (cookies != null && cookies.isNotEmpty) {
      bool https =
          TrustedProxy.readClient(
            request,
            Dox().config.trustedProxies,
          ).scheme ==
          'https';
      for ((DoxCookie, bool) item in cookies) {
        DoxCookie cookie = item.$1;
        request.response.headers.add(
          HttpHeaders.setCookieHeader,
          item.$2 ? cookie.expire(https: https) : cookie.get(https: https),
        );
      }
    }
    Uint8List? textBytes = _textBytes;
    return responseDataHandler(
      textBytes == null ? _contentData : TextBytes(textBytes),
      request,
    );
  }
}

/// headers that hold a list, so the flag adds to them
bool _isList(String key) {
  String name = key.toLowerCase();
  return name == HttpHeaders.varyHeader || name == HttpHeaders.setCookieHeader;
}

bool _isContentType(String key) {
  return key.toLowerCase() == HttpHeaders.contentTypeHeader;
}

/// content can be anything
/// String, int, Map, json serializable object, `Stream<List<int>>`, File
DoxResponse response([dynamic content]) {
  return DoxResponse(content);
}

/// A redirect to [url]. 302 by default.
/// ```
/// return redirect('/login');
/// ```
DoxResponse redirect(String url, {int status = HttpStatus.found}) {
  return DoxResponse(null)
      .statusCode(status)
      .header(HttpHeaders.locationHeader, url);
}

/// A 302 redirect to the page the request came from (the `Referer`
/// header), or to [fallback] when there is none.
///
/// Only a referer on the same host is used. A referer of another site
/// goes to [fallback], so `back` can not send users to other sites
/// (open redirect).
/// ```
/// req.session.flash('message', 'Saved');
/// return back(req);
/// ```
DoxResponse back(DoxRequest req, {String fallback = '/'}) {
  return redirect(
    sameHostUrl(req.referer(), req.header(HttpHeaders.hostHeader)) ?? fallback,
  );
}

/// [url] when it points to the same host as the [host] header, else null.
///
/// - a path like `/form` is kept. `//evil.com` and `/\evil.com` are not
///   paths, browsers read them as other sites.
/// - an `http` or `https` url is kept when its host and port are the
///   same as [host].
/// - anything else (other sites, `javascript:`, bad urls) gives null.
String? sameHostUrl(String? url, String? host) {
  if (url == null) return null;
  String u = url.trim();
  if (u.isEmpty || u.contains('\\') || _hasControlChar(u)) return null;
  if (u.startsWith('/')) {
    return u.startsWith('//') ? null : u;
  }
  if (host == null || host.trim().isEmpty) return null;
  Uri? uri = Uri.tryParse(u);
  if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
    return null;
  }
  if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  Uri? hostUri = Uri.tryParse('${uri.scheme}://${host.trim()}');
  if (hostUri == null) return null;
  if (uri.host.toLowerCase() != hostUri.host.toLowerCase()) return null;
  if (uri.port != hostUri.port) return null;
  return u;
}

bool _hasControlChar(String s) {
  for (int c in s.codeUnits) {
    if (c < 0x20 || c == 0x7f) return true;
  }
  return false;
}

/// the bytes of a body set with `contentBytes`, null for any other body.
/// For internal use: `dox_core.dart` does not export it.
Uint8List? textBytesOf(DoxResponse res) => res._textBytes;

/// the bytes of a body that is already JSON, null for any other body. For
/// internal use, not exported.
List<int>? jsonBytesOf(DoxResponse res) {
  Object? content = res._contentData;
  return content is JsonBytes ? content.bytes : null;
}

/// [res] as JSON values, for `Idempotent` and `SingleFlight`: status,
/// headers, cookies and body. Null for an answer that can not be kept: a
/// 5xx, an error, a stream, a file or a WebSocket. [defaultStatus] is the
/// status when [res] has none. With [inMemory] the result is no
/// JSON: the body stays as bytes, with the value it was made from, and a 5xx
/// and an error object are kept too.
/// For internal use, not exported.
Map<String, Object?>? saveResponse(
  DoxResponse res,
  HttpRequest request,
  int defaultStatus, {
  bool inMemory = false,
}) {
  int status = res._statusCode ?? defaultStatus;
  Object? content = res._contentData;
  bool isError =
      content is IHttpException || content is Exception || content is Error;
  if ((!inMemory && (isError || status >= HttpStatus.internalServerError)) ||
      content is Stream ||
      content is File ||
      content is StreamFile ||
      content is DownloadableFile ||
      content is WebSocket) {
    return null;
  }
  List<int>? body = res.getContentBytes();
  String kind = 'text';
  if (body == null && content is DateTime) {
    kind = 'date';
    body = utf8Bytes(content.toIso8601String());
  } else if (body == null && content != null && !isError) {
    kind = 'json';
    body = content is JsonBytes ? content.bytes : encodeJson(content);
  }

  Map<String, Object?> headers = <String, Object?>{
    for (MapEntry<String, dynamic> header in res.headers.entries)
      header.key: header.value is Iterable
          ? <String>[
              for (Object? value in header.value as Iterable<Object?>)
                _headerText(value),
            ]
          : _headerText(header.value),
  };
  List<(DoxCookie, bool)> cookies = res._cookies ?? const <(DoxCookie, bool)>[];
  if (cookies.isNotEmpty) {
    bool https =
        TrustedProxy.readClient(request, Dox().config.trustedProxies).scheme ==
        'https';
    String name = headers.keys.firstWhere(
      (String key) => key.toLowerCase() == HttpHeaders.setCookieHeader,
      orElse: () => HttpHeaders.setCookieHeader,
    );
    Object? own = headers[name];
    headers[name] = <String>[
      if (own is List<String>) ...own else if (own is String) own,
      for ((DoxCookie, bool) item in cookies)
        item.$2 ? item.$1.expire(https: https) : item.$1.get(https: https),
    ];
  }
  return <String, Object?>{
    'status': status,
    'type': res._contentType?.toString(),
    'headers': headers,
    'replaced': res._replaced?.toList(),
    'kind': kind,
    'body': body == null
        ? null
        : !inMemory
        ? base64.encode(body)
        : kind != 'json'
        ? body
        : content is JsonBytes
        ? content
        : JsonBytes(body, content),
    if (isError) 'error': content,
  };
}

/// The answer that [saveResponse] made [saved] from. For internal use, not
/// exported.
DoxResponse loadResponse(Map<String, dynamic> saved) {
  Object? body = saved['body'];
  DoxResponse res = DoxResponse(saved['error'])
      .statusCode(saved['status'] as int);
  if (body is JsonBytes) {
    // the same bytes for each copy, with no decode and no second encode
    res.content(body);
  } else if (body is List<int>) {
    if (saved['kind'] == 'date') {
      res.content(DateTime.parse(DoxUtf8.decode(body)));
    } else {
      res.contentBytes(body is Uint8List ? body : Uint8List.fromList(body));
    }
  } else if (body is String) {
    Uint8List bytes = base64.decode(body);
    switch (saved['kind']) {
      case 'json':
        // the value, not the bytes: other middleware and a custom response
        // handler can read it
        res.content(JSON.parse(DoxUtf8.decode(bytes)));
      case 'date':
        res.content(DateTime.parse(DoxUtf8.decode(bytes)));
      default:
        res.contentBytes(bytes);
    }
  }
  String? type = saved['type'] as String?;
  if (type != null) res.contentType(ContentType.parse(type));
  List<dynamic> replaced =
      saved['replaced'] as List<dynamic>? ?? const <dynamic>[];
  (saved['headers'] as Map<String, dynamic>).forEach((String key, dynamic v) {
    res.header(key, v, replace: replaced.contains(key));
  });
  return res;
}

/// a header value as the server writes it
String _headerText(Object? value) {
  return value is DateTime ? HttpDate.format(value) : '$value';
}
