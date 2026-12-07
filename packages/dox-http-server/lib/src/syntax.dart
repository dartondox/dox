/// Byte rules of HTTP/1.1 and HTTP/2 messages (RFC 9110, RFC 9112), for
/// the parsers. Static methods on raw bytes: no strings, no allocation
/// (but [requestTarget] and [method], which make the strings a request
/// keeps).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/src/target.dart';

abstract final class HttpSyntax {
  // ---- the header fields a parser acts on, by [headerId] ----

  static const int otherHeader = 0;
  static const int contentLength = 1;
  static const int transferEncoding = 2;
  static const int expect = 3;
  static const int contentType = 4;
  static const int connection = 5;
  static const int host = 6;

  /// the id of the header name b[at, end), in any case: one of the
  /// constants above. The length picks the one name to compare.
  static int headerId(Uint8List b, int at, int end) {
    switch (end - at) {
      case 4:
        return bytesAre(b, at, end, 'host') ? host : otherHeader;
      case 14:
        return bytesAre(b, at, end, 'content-length')
            ? contentLength
            : otherHeader;
      case 17:
        return bytesAre(b, at, end, 'transfer-encoding')
            ? transferEncoding
            : otherHeader;
      case 6:
        return bytesAre(b, at, end, 'expect') ? expect : otherHeader;
      case 12:
        return bytesAre(b, at, end, 'content-type') ? contentType : otherHeader;
      case 10:
        return bytesAre(b, at, end, 'connection') ? connection : otherHeader;
    }
    return otherHeader;
  }

  // ---- 8 bytes per step (SWAR): a byte loop is ~8x slower ----

  static const int _ones = 0x0101010101010101;
  static const int _highs = 0x8080808080808080;

  /// the index of the first `\n` in b[at, end), or -1
  static int newline(Uint8List b, ByteData d, int at, int end) {
    int i = at;
    while (i + 8 <= end) {
      int x = d.getUint64(i, Endian.little) ^ 0x0a0a0a0a0a0a0a0a;
      if ((x - _ones) & ~x & _highs != 0) break;
      i += 8;
    }
    for (; i < end; i++) {
      if (b[i] == 10) return i;
    }
    return -1;
  }

  /// a field value b[at, end) has no control byte but tab (and no DEL)
  static bool cleanValue(Uint8List b, ByteData d, int at, int end) {
    int i = at;
    while (i + 8 <= end) {
      int x = d.getUint64(i, Endian.little);
      int del = x ^ 0x7f7f7f7f7f7f7f7f;
      // a byte < 0x20, or a 0x7f: the byte loop below decides (tab is fine)
      if (((x - 0x2020202020202020) & ~x | (del - _ones) & ~del) & _highs !=
          0) {
        break;
      }
      i += 8;
    }
    for (; i < end; i++) {
      if (!_valueByte(b[i])) return false;
    }
    return true;
  }

  static Uint8List? _lastBuf;
  static ByteData _lastData = ByteData(0);

  /// a ByteData of [b], kept for the next call (the read buffer mostly)
  static ByteData dataOf(Uint8List b) {
    if (identical(b, _lastBuf)) return _lastData;
    _lastBuf = b;
    return _lastData = ByteData.sublistView(b);
  }

  // ---- bytes ----

  /// 1 for a token byte (RFC 9110 5.6.2): one lookup, no scan per byte
  static final Uint8List _token = _tokenTable();

  static Uint8List _tokenTable() {
    Uint8List t = Uint8List(256);
    for (int ch = 33; ch < 127; ch++) {
      t[ch] = 1;
    }
    for (int ch in '"(),/:;<=>?@[\\]{}'.codeUnits) {
      t[ch] = 0;
    }
    return t;
  }

  @pragma('vm:prefer-inline')
  static bool isToken(int ch) => _token[ch & 0xff] == 1;

  /// a byte of a field value or a quoted string: no control byte but tab
  @pragma('vm:prefer-inline')
  static bool _valueByte(int ch) => (ch >= 32 || ch == 9) && ch != 127;

  /// the index of the first byte in b[at, end) that is not a space or tab
  @pragma('vm:prefer-inline')
  static int skipOws(Uint8List b, int at, int end) {
    while (at < end && (b[at] == 32 || b[at] == 9)) {
      at++;
    }
    return at;
  }

  /// [end] moved back over the spaces and tabs at the end of b[at, end)
  @pragma('vm:prefer-inline')
  static int trimOwsEnd(Uint8List b, int at, int end) {
    while (end > at && (b[end - 1] == 32 || b[end - 1] == 9)) {
      end--;
    }
    return end;
  }

  /// b[at, end) is [lower], in any case
  static bool bytesAre(Uint8List b, int at, int end, String lower) {
    if (end - at != lower.length) return false;
    for (int k = 0; k < lower.length; k++) {
      int ch = b[at + k];
      if (ch >= 65 && ch <= 90) ch += 32;
      if (ch != lower.codeUnitAt(k)) return false;
    }
    return true;
  }

  /// b[at, end) is [text], case sensitive
  static bool bytesExact(Uint8List b, int at, int end, String text) {
    if (end - at != text.length) return false;
    for (int k = 0; k < text.length; k++) {
      if (b[at + k] != text.codeUnitAt(k)) return false;
    }
    return true;
  }

  /// b[at, end) holds [lower], in any case
  static bool hasBytes(Uint8List b, int at, int end, String lower) {
    for (int i = at; i + lower.length <= end; i++) {
      if (bytesAre(b, i, i + lower.length, lower)) return true;
    }
    return false;
  }

  /// a content length: digits only
  static int? digitsOf(Uint8List b, int at, int end) {
    if (end <= at || end - at > 15) return null;
    int n = 0;
    for (int i = at; i < end; i++) {
      int d = b[i] - 48;
      if (d < 0 || d > 9) return null;
      n = n * 10 + d;
    }
    return n;
  }

  // ---- HTTP/1.1 ----

  /// The status for a head that is past the head limit, from its first
  /// [limit] bytes b[at, at + limit): 400 when the request line has no
  /// space (no method), 414 when the line does not end (the target is
  /// too long), else 431 (the header fields are too big).
  static int oversizedStatus(Uint8List b, int at, int limit) {
    int end = at + limit;
    for (int i = at; i < end; i++) {
      if (b[i] == 10) break;
      if (b[i] == 32) {
        for (int j = i + 1; j < end; j++) {
          if (b[j] == 10) return HttpStatus.requestHeaderFieldsTooLarge;
        }
        return HttpStatus.requestUriTooLong;
      }
    }
    return HttpStatus.badRequest;
  }

  /// b[at, end) is a well-formed `HTTP/d.d` (RFC 9112 2.3)
  static bool isVersion(Uint8List b, int at, int end) =>
      end - at == 8 &&
      bytesExact(b, at, at + 5, 'HTTP/') &&
      _isDigit(b[at + 5]) &&
      b[at + 6] == 46 &&
      _isDigit(b[at + 7]);

  @pragma('vm:prefer-inline')
  static bool _isDigit(int ch) => ch >= 48 && ch <= 57;

  /// a trailer line b[at, end): `token ":" value`, the value with no
  /// control byte (RFC 9112 7.1.2: field syntax; no fold)
  static bool trailerLine(Uint8List b, int at, int end) {
    int colon = at;
    while (colon < end && b[colon] != 58) {
      if (!isToken(b[colon])) return false;
      colon++;
    }
    return colon > at &&
        colon < end &&
        cleanValue(b, dataOf(b), colon + 1, end);
  }

  /// Chunk extensions b[at, end), from the first `;` (RFC 9112 7.1.1):
  /// `;` name, or `;` name `=` token or quoted string, again and again,
  /// with optional whitespace around. A bare `;` or a byte that is no
  /// token is false: a proxy may read the size line in another way.
  static bool chunkExtOk(Uint8List b, int at, int end) {
    int i = at;
    while (i < end) {
      if (b[i] != 59) return false; // ;
      i = skipOws(b, i + 1, end);
      int name = i;
      while (i < end && isToken(b[i])) {
        i++;
      }
      if (i == name) return false;
      i = skipOws(b, i, end);
      if (i == end || b[i] != 61) continue; // no `=`: the next `;`
      i = skipOws(b, i + 1, end);
      i = i < end && b[i] == 34 ? _quotedEnd(b, i, end) : _tokenEnd(b, i, end);
      if (i < 0) return false;
      i = skipOws(b, i, end);
    }
    return true;
  }

  /// the index after the token at b[at], or -1 for an empty one
  static int _tokenEnd(Uint8List b, int at, int end) {
    int i = at;
    while (i < end && isToken(b[i])) {
      i++;
    }
    return i == at ? -1 : i;
  }

  /// the index after the quoted string that starts at b[at] (a `"`), or
  /// -1: not closed, or a control byte. `\` escapes one byte.
  static int _quotedEnd(Uint8List b, int at, int end) {
    for (int i = at + 1; i < end; i++) {
      int ch = b[i];
      if (ch == 34) return i + 1;
      if (ch == 92 && ++i == end) return -1;
      if (!_valueByte(b[i])) return -1;
    }
    return -1;
  }

  // ---- request line and target ----

  static const List<String> _methods = <String>[
    'GET',
    'POST',
    'PUT',
    'DELETE',
    'HEAD',
    'PATCH',
    'OPTIONS',
  ];

  /// the method: the same string for a common one (methods are case
  /// sensitive, so no folding)
  static String method(Uint8List b, int at, int end) {
    for (String m in _methods) {
      if (bytesExact(b, at, end, m)) return m;
    }
    return String.fromCharCodes(b, at, end);
  }

  /// the target as text: controls, spaces and non-ASCII bytes are an
  /// error (null). A target is ASCII (RFC 9112 3.2, RFC 3986 2.1): a
  /// client sends other bytes %-escaped, as browsers do
  static String? requestTarget(Uint8List b, int at, int end) {
    for (int i = at; i < end; i++) {
      int ch = b[i];
      if (ch <= 32 || ch >= 127) return null;
    }
    return String.fromCharCodes(b, at, end);
  }

  /// 1 for a byte of a host name (RFC 3986 unreserved): letters, digits,
  /// `-._~`
  static final Uint8List _hostByte = _hostTable();

  static Uint8List _hostTable() {
    Uint8List t = Uint8List(256);
    for (int ch in '-._~'.codeUnits) {
      t[ch] = 1;
    }
    for (int ch = 0x30; ch <= 0x39; ch++) {
      t[ch] = 1;
    }
    for (int ch = 0x41; ch <= 0x5a; ch++) {
      t[ch] = 1;
      t[ch + 32] = 1;
    }
    return t;
  }

  /// b[at, end) is `host[:port]`: a name of [_hostByte]s or an IPv6
  /// address in brackets, and a port of at most 5 digits up to 65535 (or
  /// none after the colon). Anything else would leak into requestedUri
  /// (`evil.com/admin?`) or make it throw (`[::1`, `x:abc`).
  static bool hostOk(Uint8List b, int at, int end) {
    if (end <= at) return false;
    int i = at;
    if (b[at] == 0x5b) {
      int close = at + 1;
      while (close < end && b[close] != 0x5d) {
        close++;
      }
      if (close == end) return false;
      try {
        Uri.parseIPv6Address(String.fromCharCodes(b, at + 1, close));
      } on FormatException {
        return false;
      }
      i = close + 1;
    } else {
      while (i < end && b[i] != 0x3a) {
        if (_hostByte[b[i]] == 0) return false;
        i++;
      }
      if (i == at) return false;
    }
    if (i == end) return true;
    if (b[i] != 0x3a || end - i > 6) return false;
    int port = 0;
    for (int k = i + 1; k < end; k++) {
      int d = b[k] - 48;
      if (d < 0 || d > 9) return false;
      port = port * 10 + d;
    }
    return port <= 65535;
  }

  /// A target that is not a plain path: true when `DoxHttpRequest.uri`
  /// and `DoxHttpRequest.requestedUri` read it with no throw. `*` only
  /// for OPTIONS; an absolute form (http or https) only with the same
  /// authority as the host b[hostAt, hostEnd) (when there is one, RFC
  /// 9112 3.2.2: else the app and requestedUri see two hosts); no other
  /// form (the server is no proxy: no CONNECT).
  static bool targetOk(
    String method,
    String target,
    Uint8List b,
    int hostAt,
    int hostEnd,
  ) {
    if (target == '*') return method == 'OPTIONS';
    // Uri.parse reads `\` before the query as `/`: `/\evil/x` would get
    // the host evil (in the query it is escaped: no harm)
    int q = target.indexOf('?');
    int bs = target.indexOf('\\');
    if (bs >= 0 && (q < 0 || bs < q)) return false;
    try {
      Uri uri = targetUri(target);
      if (target.codeUnitAt(0) == 0x2f) {
        // requestedUri puts a checked host before it
        Uri.parse('http://a$target').port;
        uri.port;
        return true;
      }
      if (uri.scheme != 'http' && uri.scheme != 'https') return false;
      if (uri.host.isEmpty || uri.port > 65535 || uri.userInfo.isNotEmpty) {
        return false;
      }
      if (hostAt < 0) return true;
      Uri? host = Uri.tryParse(
        '${uri.scheme}://${String.fromCharCodes(b, hostAt, hostEnd)}',
      );
      return host != null && host.host == uri.host && host.port == uri.port;
    } on Object {
      return false;
    }
  }
}
