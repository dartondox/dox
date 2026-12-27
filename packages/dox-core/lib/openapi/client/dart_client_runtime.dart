/// The part of the Dart client that is the same for every app.
const String dartClientRuntime = r'''
/// The server answered with an error status.
class ApiException implements Exception {
  ApiException(this.status, this.body);

  final int status;

  /// The JSON of the answer, or its text.
  final Object? body;

  /// The `message` of the answer, or an empty text.
  String get message {
    final Object? json = body;
    final Object? text = json is Map<String, dynamic> ? json['message'] : null;
    return text is String ? text : '';
  }

  @override
  String toString() {
    return 'ApiException($status): ${message.isEmpty ? body : message}';
  }
}

/// The server did not accept the input (422).
///
/// ```dart
/// try {
///   await api.users.store(user);
/// } on ApiValidationException catch (e) {
///   emailError = e.error('email');
/// }
/// ```
class ApiValidationException extends ApiException {
  ApiValidationException(Object? body, this.errors) : super(422, body);

  /// The messages of each field, by its key in the JSON.
  final Map<String, List<String>> errors;

  /// The first message of [field], or null when the field is fine.
  String? error(String field) {
    final List<String>? messages = errors[field];
    return messages == null || messages.isEmpty ? null : messages.first;
  }

  /// The errors in a 422 [body]: `{field: message}`, or
  /// `{message, errors: {field: [messages]}}`. Null for another error, like
  /// `{code, message}`.
  static Map<String, List<String>>? read(Object? body) {
    if (body is! Map<String, dynamic>) return null;
    final Object? code = body['code'];
    if (body.length == 2 &&
        body.containsKey('message') &&
        code is String &&
        RegExp(r'^[a-z_]+$').hasMatch(code)) {
      return null;
    }
    final Object? nested = body['errors'];
    final Map<String, dynamic> fields =
        nested is Map<String, dynamic> ? nested : body;
    return <String, List<String>>{
      for (final MapEntry<String, dynamic> field in fields.entries)
        field.key: <String>[
          if (field.value is List<dynamic>)
            for (final Object? text in field.value as List<dynamic>) '$text'
          else
            '${field.value}',
        ],
    };
  }
}

/// A file to upload.
class ApiFile {
  const ApiFile(this.filename, this.bytes, {this.contentType});

  final String filename;
  final List<int> bytes;

  /// Like `image/png`. The server guesses it when it is null.
  final String? contentType;
}

/// A new value for a field of a PATCH. No [ApiValue] keeps the old value,
/// and `ApiValue(null)` clears it.
class ApiValue<T> {
  const ApiValue(this.value);

  final T value;
}

/// Sends the requests.
class ApiBase {
  ApiBase(
    String baseUrl, {
    this.token,
    Map<String, String>? headers,
    http.Client? client,
  })  : baseUrl = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl,
        headers = headers ?? <String, String>{},
        _client = client ?? http.Client();

  final String baseUrl;

  /// The bearer token. Set it after a login. Set it to null to log out.
  String? token;

  /// Sent with every request, for example an API key.
  final Map<String, String> headers;
  final http.Client _client;

  /// Closes the connections.
  void close() {
    _client.close();
  }

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, Object?>? query,
    Object? body,
    Map<String, Object?>? form,
  }) async {
    final http.Response res = await _request(method, path, query, body, form);
    if (res.bodyBytes.isEmpty) return null;
    return _content(res);
  }

  /// The answer as text, as the server sent it: not decoded, and an empty
  /// body is an empty text.
  Future<String> _text(
    String method,
    String path, {
    Map<String, Object?>? query,
    Object? body,
    Map<String, Object?>? form,
  }) async {
    final http.Response res = await _request(method, path, query, body, form);
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  Future<Uint8List> _download(
    String method,
    String path, {
    Map<String, Object?>? query,
    Object? body,
    Map<String, Object?>? form,
  }) async {
    return (await _request(method, path, query, body, form)).bodyBytes;
  }

  Future<http.Response> _request(
    String method,
    String path,
    Map<String, Object?>? query,
    Object? body,
    Map<String, Object?>? form,
  ) async {
    final Uri uri = _uri(path, query);
    final http.BaseRequest request;
    if (form != null) {
      request = _form(http.MultipartRequest(method, uri), form);
    } else {
      final http.Request plain = http.Request(method, uri);
      if (body != null) {
        plain.headers['Content-Type'] = 'application/json';
        plain.bodyBytes = utf8.encode(jsonEncode(body));
      }
      request = plain;
    }
    request.headers['Accept'] = 'application/json';
    request.headers.addAll(headers);
    final String? bearer = token;
    if (bearer != null) request.headers['Authorization'] = 'Bearer $bearer';
    final http.Response res =
        await http.Response.fromStream(await _client.send(request));
    if (res.statusCode >= 200 && res.statusCode < 300) return res;
    final Object? error = _content(res);
    final Map<String, List<String>>? fields =
        res.statusCode == 422 ? ApiValidationException.read(error) : null;
    throw fields == null
        ? ApiException(res.statusCode, error)
        : ApiValidationException(error, fields);
  }

  Uri _uri(String path, Map<String, Object?>? query) {
    final Map<String, List<String>> values = <String, List<String>>{};
    for (final MapEntry<String, Object> pair in _pairs(query)) {
      (values[pair.key] ??= <String>[]).add('${pair.value}');
    }
    final Uri uri = Uri.parse('$baseUrl$path');
    return values.isEmpty ? uri : uri.replace(queryParameters: values);
  }

  http.MultipartRequest _form(
    http.MultipartRequest request,
    Map<String, Object?> form,
  ) {
    for (final MapEntry<String, Object> pair in _pairs(form)) {
      final Object part = pair.value;
      if (part is ApiFile) {
        final String? type = part.contentType;
        request.files.add(
          http.MultipartFile.fromBytes(
            pair.key,
            part.bytes,
            filename: part.filename,
            contentType: type == null ? null : http.MediaType.parse(type),
          ),
        );
      } else {
        // a part, not `fields`: a key can come many times
        request.files.add(http.MultipartFile.fromString(pair.key, '$part'));
      }
    }
    return request;
  }

  /// The values as `key` and value pairs. A nested value has bracket keys,
  /// which the server reads back: `address[city]`, `tags[]`,
  /// `items[0][name]`.
  static List<MapEntry<String, Object>> _pairs(Map<String, Object?>? values) {
    final List<MapEntry<String, Object>> out = <MapEntry<String, Object>>[];
    for (final MapEntry<String, Object?> item
        in (values ?? const <String, Object?>{}).entries) {
      _add(out, item.key, item.value);
    }
    return out;
  }

  static void _add(
    List<MapEntry<String, Object>> out,
    String key,
    Object? value,
  ) {
    if (value == null) {
      return;
    } else if (value is Map<String, Object?>) {
      for (final MapEntry<String, Object?> item in value.entries) {
        _add(out, '$key[${item.key}]', item.value);
      }
    } else if (value is List<Object?>) {
      for (int i = 0; i < value.length; i++) {
        final Object? item = value[i];
        final bool nested = item is Map<String, Object?> || item is List<Object?>;
        _add(out, nested ? '$key[$i]' : '$key[]', item);
      }
    } else {
      out.add(MapEntry<String, Object>(key, value));
    }
  }

  Object? _content(http.Response res) {
    final String text = utf8.decode(res.bodyBytes, allowMalformed: true);
    final String type = res.headers['content-type'] ?? '';
    if (!type.contains('json')) return text;
    try {
      return jsonDecode(text);
    } on FormatException {
      return text;
    }
  }

  static String _part(Object value) {
    final String text = '$value';
    // `..` and an empty text would call another route
    if (text.isEmpty || text == '.' || text == '..') {
      throw ArgumentError.value(text, 'value', 'Not a part of a path');
    }
    return Uri.encodeComponent(text);
  }
}
''';
