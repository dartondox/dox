import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Reads the HTTP/1.1 answers a server sent on one connection and throws
/// when they are not valid: a bad status or header line, a body on HEAD,
/// 204 or 304, a body that does not match its length, bytes after
/// `connection: close`, a gzip body that does not unzip to `x-sum`.
class H1Wire {
  H1Wire(this.bytes);

  final Uint8List bytes;
  int _at = 0;

  /// the status codes in order (100 Continue included)
  final List<int> statuses = <int>[];

  /// true when a 101 answer switched the connection to WebSocket
  bool upgraded = false;

  void check() {
    while (_at < bytes.length) {
      int status = _answer();
      if (status == 101) {
        upgraded = true;
        return;
      }
    }
  }

  Never _bad(String why) => throw StateError('bad answer: $why');

  String _line() {
    int lf = bytes.indexOf(10, _at);
    if (lf < 0) _bad('a line with no end at $_at');
    if (lf == _at || bytes[lf - 1] != 13) _bad('a line not ended by CRLF');
    String line = latin1.decode(Uint8List.sublistView(bytes, _at, lf - 1));
    if (line.contains('\r')) _bad('a bare CR in ${jsonEncode(line)}');
    _at = lf + 1;
    return line;
  }

  int _answer() {
    String first = _line();
    RegExpMatch? m = RegExp(r'^HTTP/1\.1 (\d{3}) ([^\r\n]*)$')
        .firstMatch(first);
    if (m == null) _bad('status line ${jsonEncode(first)}');
    int status = int.parse(m.group(1)!);
    statuses.add(status);
    Map<String, List<String>> headers = <String, List<String>>{};
    while (true) {
      String line = _line();
      if (line.isEmpty) break;
      int colon = line.indexOf(':');
      if (colon <= 0) _bad('header line ${jsonEncode(line)}');
      String name = line.substring(0, colon);
      if (!RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$").hasMatch(name)) {
        _bad('header name ${jsonEncode(name)}');
      }
      (headers[name.toLowerCase()] ??= <String>[]).add(
        line.substring(colon + 1).trim(),
      );
    }
    if (status < 200) {
      if (headers.containsKey('content-length')) _bad('$status with a length');
      return status;
    }
    List<String>? lengths = headers['content-length'];
    String? te = headers['transfer-encoding']?.join(',');
    bool chunked = te != null && te.toLowerCase().contains('chunked');
    if (lengths != null && lengths.length > 1) _bad('two content-length');
    if (lengths != null && chunked) _bad('content-length and chunked');
    bool head = headers['x-method']?.first == 'HEAD';
    bool none = head || status == 204 || status == 304;
    if ((status == 204 || status == 304) && (chunked || lengths != null)) {
      if (status == 204 || chunked) _bad('$status with a body framing');
    }
    bool close =
        headers['connection']?.join(',').toLowerCase().contains('close') ??
        false;
    Uint8List body;
    if (none) {
      body = Uint8List(0);
    } else if (chunked) {
      body = _chunks();
    } else if (lengths != null) {
      int? n = int.tryParse(lengths.first);
      if (n == null || n < 0) _bad('content-length ${lengths.first}');
      if (_at + n > bytes.length) {
        _bad('body of $n bytes, ${bytes.length - _at} came');
      }
      body = Uint8List.sublistView(bytes, _at, _at + n);
      _at += n;
    } else {
      if (!close) _bad('no length, no chunked and no connection: close');
      body = Uint8List.sublistView(bytes, _at);
      _at = bytes.length;
    }
    String? sum = headers['x-sum']?.first;
    if (sum != null && !none) {
      List<int> plain = body;
      if (headers['content-encoding']?.first == 'gzip') {
        try {
          plain = gzip.decode(body);
        } on FormatException catch (e) {
          _bad('gzip body does not unzip: $e');
        }
      }
      if (_sum(plain) != sum) _bad('body does not match x-sum');
    }
    if (close && _at < bytes.length) {
      _bad('${bytes.length - _at} bytes after connection: close');
    }
    return status;
  }

  Uint8List _chunks() {
    BytesBuilder out = BytesBuilder(copy: false);
    while (true) {
      String size = _line();
      int? n = int.tryParse(size, radix: 16);
      if (n == null || n < 0) _bad('chunk size ${jsonEncode(size)}');
      if (n == 0) break;
      if (_at + n + 2 > bytes.length) _bad('chunk of $n bytes cut');
      out.add(Uint8List.sublistView(bytes, _at, _at + n));
      _at += n;
      if (bytes[_at] != 13 || bytes[_at + 1] != 10) _bad('no CRLF after chunk');
      _at += 2;
    }
    while (_line().isNotEmpty) {}
    return out.takeBytes();
  }

  static String _sum(List<int> bytes) {
    int sum = 0;
    for (int b in bytes) {
      sum = (sum * 31 + b) & 0xfffffff;
    }
    return '$sum';
  }

  /// [bytes] without what may change from run to run: `date` lines and
  /// `100 Continue` answers (sent only when the body was not there yet),
  /// and all after a 101 (WebSocket frames race the client's close)
  static String normal(Uint8List bytes) {
    String text = latin1.decode(bytes);
    int upgrade = text.indexOf('HTTP/1.1 101 ');
    if (upgrade >= 0) {
      int end = text.indexOf('\r\n\r\n', upgrade);
      text = text.substring(0, end < 0 ? text.length : end);
    }
    return text
        .replaceAll('HTTP/1.1 100 Continue\r\n\r\n', '')
        .replaceAll(RegExp(r'date: [^\r\n]*\r\n', caseSensitive: false), '');
  }
}
