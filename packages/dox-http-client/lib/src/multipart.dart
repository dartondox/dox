part of 'client.dart';

/// A `multipart/form-data` request, for forms with files, like
/// `MultipartRequest` of `package:http`. It sends the same bytes.
///
/// ```dart
/// DoxHttpMultipartRequest req = DoxHttpMultipartRequest('POST', url)
///   ..fields['title'] = 'Cat'
///   ..files.add(
///     DoxHttpMultipartFile.fromBytes('image', bytes, filename: 'cat.png'),
///   );
/// DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
///   await req.send(client: client),
/// );
/// ```
///
/// The fields go out first, then the files. The body goes out as a stream,
/// so a big file is never whole in memory.
class DoxHttpMultipartRequest extends DoxHttpBaseRequest {
  /// With no [boundary], the request makes a random one of 70 characters,
  /// like package:http. A [boundary] that you give must not be in the
  /// data, and can have at most 70 characters.
  DoxHttpMultipartRequest(
    super.method,
    super.url, {
    String? boundary,
    super.abortTrigger,
  }) : boundary = boundary ?? _randomBoundary();

  /// The boundary between the parts of the body.
  final String boundary;

  /// The text fields of the form.
  final Map<String, String> fields = <String, String>{};

  /// The files of the form.
  final List<DoxHttpMultipartFile> files = <DoxHttpMultipartFile>[];

  /// The length of the body in bytes. You can not set it.
  @override
  int get contentLength {
    // `--boundary\r\n` before each part, `\r\n` after it
    int around = boundary.length + 6;
    int length = 0;
    for (MapEntry<String, String> field in fields.entries) {
      length +=
          around +
          DoxUtf8.encode(_fieldHeader(field.key, field.value)).length +
          DoxUtf8.encode(field.value).length;
    }
    for (DoxHttpMultipartFile file in files) {
      length += around + DoxUtf8.encode(_fileHeader(file)).length + file.length;
    }
    // `--boundary--\r\n`
    return length + boundary.length + 6;
  }

  @override
  set contentLength(int? value) {
    throw UnsupportedError(
      'Cannot set the contentLength property of '
      'multipart requests.',
    );
  }

  /// Sets `content-type` with the [boundary] and gives the body.
  @override
  Stream<List<int>> finalize() {
    headers['content-type'] = 'multipart/form-data; boundary=$boundary';
    super.finalize();
    return _body();
  }

  Stream<List<int>> _body() async* {
    Uint8List separator = DoxUtf8.encode('--$boundary\r\n');
    for (MapEntry<String, String> field in fields.entries) {
      yield separator;
      yield DoxUtf8.encode(_fieldHeader(field.key, field.value));
      yield DoxUtf8.encode(field.value);
      yield _crlf;
    }
    for (DoxHttpMultipartFile file in files) {
      yield separator;
      yield DoxUtf8.encode(_fileHeader(file));
      yield* file.finalize();
      yield _crlf;
    }
    yield DoxUtf8.encode('--$boundary--\r\n');
  }

  static final Uint8List _crlf = Uint8List.fromList(<int>[13, 10]);
  static final RegExp _newline = RegExp(r'\r\n|\r|\n');
  // like package:http: an empty value counts as not ASCII
  static final RegExp _ascii = RegExp(r'^[\x00-\x7F]+$');
  static final Random _random = Random.secure();

  /// The characters of a boundary, like package:http.
  static const String _boundaryChars =
      '+_-.0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

  static String _randomBoundary() {
    const String prefix = 'dart-http-boundary-';
    StringBuffer out = StringBuffer(prefix);
    for (int i = prefix.length; i < 70; i++) {
      out.write(_boundaryChars[_random.nextInt(_boundaryChars.length)]);
    }
    return out.toString();
  }

  static String _fieldHeader(String name, String value) {
    String header = 'content-disposition: form-data; name="${_escape(name)}"';
    if (!_ascii.hasMatch(value)) {
      header =
          '$header\r\n'
          'content-type: text/plain; charset=utf-8\r\n'
          'content-transfer-encoding: binary';
    }
    return '$header\r\n\r\n';
  }

  static String _fileHeader(DoxHttpMultipartFile file) {
    String header =
        'content-type: ${file.contentType}\r\n'
        'content-disposition: form-data; name="${_escape(file.field)}"';
    String? filename = file.filename;
    if (filename != null) header = '$header; filename="${_escape(filename)}"';
    return '$header\r\n\r\n';
  }

  /// Escapes a name like a browser does: a line break is `%0D%0A`, a `"`
  /// is `%22`.
  static String _escape(String value) {
    return value.replaceAll(_newline, '%0D%0A').replaceAll('"', '%22');
  }
}

/// A file of a [DoxHttpMultipartRequest], like `MultipartFile` of
/// `package:http`.
class DoxHttpMultipartFile {
  /// A file whose bytes come from [stream], which gives exactly [length]
  /// bytes. The stream is read once, when the request goes out. The
  /// default [contentType] is `application/octet-stream`.
  DoxHttpMultipartFile(
    this.field,
    Stream<List<int>> stream,
    this.length, {
    this.filename,
    String? contentType,
  }) : _stream = stream,
       contentType = contentType ?? 'application/octet-stream';

  /// A file with the bytes of [value].
  factory DoxHttpMultipartFile.fromBytes(
    String field,
    List<int> value, {
    String? filename,
    String? contentType,
  }) {
    return DoxHttpMultipartFile(
      field,
      Stream<List<int>>.value(value),
      value.length,
      filename: filename,
      contentType: contentType,
    );
  }

  /// A file with the text [value], in the `charset` of [contentType], or
  /// UTF-8 when it has none. The default [contentType] is `text/plain`.
  /// The content type always names its charset. A charset that Dart does
  /// not know throws a [FormatException].
  factory DoxHttpMultipartFile.fromString(
    String field,
    String value, {
    String? filename,
    String? contentType,
  }) {
    List<String> parts = <String>[];
    String? charset;
    int at = -1;
    for (String part in (contentType ?? 'text/plain').split(';')) {
      String trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      if (parts.isNotEmpty && trimmed.toLowerCase().startsWith('charset=')) {
        charset = trimmed.substring(8).trim().replaceAll('"', '');
        at = parts.length;
      }
      parts.add(trimmed);
    }
    Encoding encoding = utf8;
    if (charset != null) {
      Encoding? known = Encoding.getByName(charset);
      if (known == null) {
        throw FormatException('Unsupported encoding "$charset".');
      }
      encoding = known;
    }
    // the charset keeps its place, like MediaType.change of package:http
    if (at < 0) {
      parts.add('charset=${encoding.name}');
    } else {
      parts[at] = 'charset=${encoding.name}';
    }
    return DoxHttpMultipartFile.fromBytes(
      field,
      _encodeAs(encoding, value),
      filename: filename,
      contentType: parts.join('; '),
    );
  }

  /// A file from the file system at [filePath]. The default [filename] is
  /// the last part of [filePath]. The file is read when the request goes
  /// out.
  static Future<DoxHttpMultipartFile> fromPath(
    String field,
    String filePath, {
    String? filename,
    String? contentType,
  }) async {
    File file = File(filePath);
    int length = await file.length();
    List<String> segments = Uri.file(filePath).pathSegments;
    return DoxHttpMultipartFile(
      field,
      file.openRead(),
      length,
      filename: filename ?? (segments.isEmpty ? '' : segments.last),
      contentType: contentType,
    );
  }

  /// The name of the form field.
  final String field;

  /// The length of the file in bytes.
  final int length;

  /// The file name, or null.
  final String? filename;

  /// The content type, like `image/png`.
  final String contentType;

  final Stream<List<int>> _stream;

  /// True when the file was read.
  bool get isFinalized => _isFinalized;
  bool _isFinalized = false;

  /// Gives the bytes. [DoxHttpMultipartRequest] calls it: you do not need
  /// it yourself. It can be called once.
  Stream<List<int>> finalize() {
    if (_isFinalized) {
      throw StateError("Can't finalize a finalized MultipartFile.");
    }
    _isFinalized = true;
    return _stream;
  }
}
