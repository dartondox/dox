import 'dart:convert';
import 'dart:typed_data';

/// Builds a multipart/form-data body like `package:http` did, for tests that
/// send uploads with `DoxHttpClient`: fields first, then files.
class MultipartForm {
  MultipartForm({this.boundary = 'dox-test-boundary-1234567890'});

  final String boundary;
  final List<List<Object>> _parts = <List<Object>>[];
  final List<List<Object>> _files = <List<Object>>[];

  /// A text field. A non-ASCII value gets `content-type: text/plain;
  /// charset=utf-8`.
  void addField(String name, String value) {
    _parts.add(<Object>[name, value]);
  }

  /// A file part. [filename] and [contentType] may be null: with no type it
  /// is `application/octet-stream`.
  void addFile(
    String name,
    List<int> bytes, {
    String? filename,
    String? contentType,
  }) {
    _files.add(<Object>[name, bytes, filename ?? '', contentType ?? '']);
  }

  /// The `content-type` header, with the boundary.
  Map<String, String> get headers => <String, String>{
    'content-type': 'multipart/form-data; boundary=$boundary',
  };

  Uint8List get bytes {
    BytesBuilder out = BytesBuilder();
    for (List<Object> field in _parts) {
      String name = field[0] as String;
      String value = field[1] as String;
      bool ascii = true;
      for (int c in value.codeUnits) {
        if (c > 127) ascii = false;
      }
      out.add(utf8.encode('--$boundary\r\n'));
      out.add(utf8.encode('content-disposition: form-data; name="$name"\r\n'));
      if (!ascii) {
        out.add(utf8.encode('content-type: text/plain; charset=utf-8\r\n'));
      }
      out.add(utf8.encode('\r\n$value\r\n'));
    }
    for (List<Object> file in _files) {
      String name = file[0] as String;
      String filename = file[2] as String;
      String type = file[3] as String;
      if (type.isEmpty) type = 'application/octet-stream';
      out.add(utf8.encode('--$boundary\r\n'));
      String disposition = 'content-disposition: form-data; name="$name"';
      if (filename.isNotEmpty) disposition += '; filename="$filename"';
      out.add(utf8.encode('$disposition\r\n'));
      out.add(utf8.encode('content-type: $type\r\n\r\n'));
      out.add(file[1] as List<int>);
      out.add(utf8.encode('\r\n'));
    }
    out.add(utf8.encode('--$boundary--\r\n'));
    return out.toBytes();
  }
}
