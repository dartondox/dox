import 'dart:typed_data';

/// Results of the parsers of this file below 0, the negative error numbers
/// of the engine. 0: more bytes must come.
const int answerBad = -4;
const int answerTooBig = -5;

/// Most bytes of the status line and the headers of an answer.
const int maxHead = 64 * 1024;
const int _maxHeaders = 100;

/// Most bytes of a chunk size line, with its extensions.
const int _maxChunkLine = 1024;

/// More than any body.
const int noLimit = 1 << 62;

/// The byte classes: a header name, a header value, a digit.
const int _name = 1;
const int _value = 2;
const int _digit = 4;

final Uint8List _class = _classes();

Uint8List _classes() {
  Uint8List table = Uint8List(256);
  for (int i = 0x20; i < 256; i++) {
    if (i != 0x7f) table[i] = _value;
  }
  table[0x09] = _value;
  for (int i = 0x30; i <= 0x39; i++) {
    table[i] |= _digit;
  }
  const String names =
      "!#\$%&'*+-.^_`|~0123456789"
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  for (int c in names.codeUnits) {
    table[c] |= _name;
  }
  return table;
}

bool _space(int c) => c == 0x20 || c == 0x09;

/// The head of an answer. One object reads all heads of an engine: the
/// fields are those of the last one.
final class AnswerHead {
  int status = 0;

  /// The length of the body, or -1: it is [chunked], or it ends with the
  /// connection.
  int length = -1;
  bool chunked = false;

  /// The connection may be used again.
  bool keep = false;

  /// The coding of the body: 0 for none (or one that stays as it is),
  /// [gzip] or [brotli].
  int coding = 0;
  static const int gzip = 1;
  static const int brotli = 2;

  /// `:reason\n`, then `name:value\n` for each header with the name in lower
  /// case.
  Uint8List lines = Uint8List(0);

  late final Uint8List _out = Uint8List(maxHead + 2);

  // the facts about the body in the headers
  int _length = -1;
  bool _encoded = false;
  bool _close = false;
  int _codings = 0;

  /// Reads the head at the start of the [n] bytes of [b]: the place after
  /// it, 0 when it is not whole, [answerBad] or [answerTooBig]. Answers with
  /// a 1xx status come before the real one and are skipped. [headOnly]: the
  /// answer to HEAD. [max] is the biggest body.
  int parse(Uint8List b, int n, bool headOnly, int max) {
    // a head that is over the limit does not go on
    int end = n < maxHead ? n : maxHead;
    int partial = n > maxHead ? answerBad : 0;
    Uint8List out = _out;
    Uint8List kind = _class;
    int p = 0;
    while (true) {
      // an empty line before the status line is no error
      while (p < end && (b[p] == 0x0d || b[p] == 0x0a)) {
        if (b[p] == 0x0d) {
          if (p + 1 >= end) return partial;
          if (b[p + 1] != 0x0a) return answerBad;
          p++;
        }
        p++;
      }
      // HTTP/1.x 200
      if (end - p < 12) return _starts(b, p, end) ? partial : answerBad;
      if (!_starts(b, p, p + 12)) return answerBad;
      int code =
          b[p + 9] * 100 + b[p + 10] * 10 + b[p + 11] - 0x30 * (100 + 10 + 1);
      // 101: the client never asks for another protocol
      if (code < 100 || code == 101) return answerBad;
      status = code;
      keep = b[p + 7] == 0x31;
      p += 12;
      if (p >= end) return partial;

      // the reason, a line with no name
      int o = 0;
      int c = b[p++];
      if (c == 0x20) {
        out[o++] = 0x3a;
        bool text = true;
        while (true) {
          if (p >= end) return partial;
          c = b[p++];
          if (kind[c] & _value == 0) break;
          if (c >= 0x80) text = false;
          out[o++] = c;
        }
        // none, or one that is not ASCII: no line
        if (o == 1 || !text) {
          o = 0;
        } else {
          out[o++] = 0x0a;
        }
      }
      if (c == 0x0d) {
        if (p >= end) return partial;
        c = b[p++];
      }
      if (c != 0x0a) return answerBad;

      _length = -1;
      _encoded = false;
      _close = false;
      _codings = 0;
      chunked = false;
      coding = 0;
      int count = 0;
      while (true) {
        if (p >= end) return partial;
        c = b[p];
        if (c == 0x0d) {
          if (p + 1 >= end) return partial;
          if (b[p + 1] != 0x0a) return answerBad;
          p += 2;
          break;
        }
        if (c == 0x0a) {
          p++;
          break;
        }
        if (++count > _maxHeaders) return answerBad;
        int start = o;
        while (kind[c] & _name != 0) {
          if (c >= 0x41 && c <= 0x5a) c |= 0x20;
          out[o++] = c;
          if (++p >= end) return partial;
          c = b[p];
        }
        if (c != 0x3a || o == start) return answerBad;
        out[o++] = c;
        p++;
        // The value. It can go over more than one line (obs-fold): each line
        // break, with the spaces around it, becomes one space (RFC 9112,
        // 5.2).
        int value = o;
        bool folded = false;
        while (true) {
          while (p < end && _space(b[p])) {
            p++;
          }
          int part = o;
          if (folded && o > value) out[o++] = 0x20;
          int from = o;
          while (true) {
            if (p >= end) return partial;
            c = b[p++];
            if (kind[c] & _value == 0) break;
            out[o++] = c;
          }
          if (c == 0x0d) {
            if (p >= end) return partial;
            c = b[p++];
          }
          if (c != 0x0a) return answerBad;
          while (o > from && _space(out[o - 1])) {
            o--;
          }
          // an empty line of the value gives no space
          if (o == from) o = part;
          if (p >= end) return partial;
          if (!_space(b[p])) break;
          folded = true;
        }
        int error = _header(out, start, value, o, folded);
        if (error != 0) return error;
        out[o++] = 0x0a;
      }
      if (code < 200) continue;
      lines = out.sublist(0, o);
      return _body(headOnly, max) ?? p;
    }
  }

  /// b[p, end), at most 12 bytes, is the start of `HTTP/1.1 200`.
  static bool _starts(Uint8List b, int p, int end) {
    for (int i = p; i < end; i++) {
      int want = _http.codeUnitAt(i - p);
      // a digit; the version is 0 or 1
      bool ok = want == 0x39
          ? _class[b[i]] & _digit != 0
          : b[i] == want || (i - p == 7 && b[i] == 0x30);
      if (!ok) return false;
    }
    return true;
  }

  static const String _http = 'HTTP/1.1 999';

  /// For HTTP/2, which has the headers in another form: call [begin], then
  /// [field] for each header line b[start, end) with the value at [value].
  /// Then [length] and [coding] are those of the answer. False: a bad length.
  void begin() {
    _length = length = -1;
    _codings = coding = 0;
  }

  bool field(Uint8List b, int start, int value, int end) {
    if (_header(b, start, value, end, false) != 0) return false;
    length = _length;
    // more than one coding (rare) stays as it is
    if (_codings > 1) coding = 0;
    return true;
  }

  /// Looks at the header out[start, end), whose value is at [value].
  int _header(Uint8List out, int start, int value, int end, bool folded) {
    // the few names that matter, by length first
    switch (value - start - 1) {
      case 14 when _is(out, start, 'content-length'):
        // a length must be on one line
        if (value == end || folded) return answerBad;
        int length = 0;
        bool big = false;
        for (int i = value; i < end; i++) {
          if (_class[out[i]] & _digit == 0) return answerBad;
          length = length * 10 + out[i] - 0x30;
          if (length > noLimit ~/ 16) big = true;
          if (big) length = 0;
        }
        if (big) return answerTooBig;
        if (_length >= 0 && _length != length) return answerBad;
        _length = length;
      case 17 when _is(out, start, 'transfer-encoding'):
        _encoded = true;
        // chunked must be the last coding
        int last = end;
        while (last > value && out[last - 1] != 0x2c) {
          last--;
        }
        chunked = _token(out, last, end, 'chunked');
      case 10 when _is(out, start, 'connection'):
        int from = value;
        bool alive = false;
        bool close = false;
        for (int i = value; i <= end; i++) {
          if (i < end && out[i] != 0x2c) continue;
          if (_token(out, from, i, 'close')) close = true;
          if (_token(out, from, i, 'keep-alive')) alive = true;
          from = i + 1;
        }
        // one `close` wins over each `keep-alive`
        if (close) {
          _close = true;
        } else if (alive) {
          keep = true;
        }
      case 16 when _is(out, start, 'content-encoding'):
        _codings++;
        if (_token(out, value, end, 'gzip') ||
            _token(out, value, end, 'x-gzip')) {
          coding = gzip;
        } else if (_token(out, value, end, 'br')) {
          coding = brotli;
        }
    }
    return 0;
  }

  /// Sets the fields about the body. An error, or null.
  int? _body(bool headOnly, int max) {
    if (_close) keep = false;
    length = _length;
    // more than one coding (rare) stays as it is
    if (_codings != 1) coding = 0;
    if (headOnly || status == 204 || status == 304) {
      length = 0;
      chunked = false;
      return null;
    }
    if (_encoded) {
      // a length next to an encoding is not to be trusted (RFC 9112 6.3):
      // the connection closes after this answer
      if (length >= 0 || !chunked) keep = false;
      length = -1;
      return null;
    }
    if (length < 0) {
      keep = false;
    } else if (length > max) {
      return answerTooBig;
    }
    return null;
  }

  static bool _is(Uint8List b, int at, String name) {
    for (int i = 0; i < name.length; i++) {
      if (b[at + i] != name.codeUnitAt(i)) return false;
    }
    return true;
  }

  /// b[from, to) is [word] (in lower case) in any case, with spaces around.
  static bool _token(Uint8List b, int from, int to, String word) {
    while (from < to && _space(b[from])) {
      from++;
    }
    while (to > from && _space(b[to - 1])) {
      to--;
    }
    if (to - from != word.length) return false;
    for (int i = 0; i < word.length; i++) {
      int c = b[from + i];
      if (c >= 0x41 && c <= 0x5a) c |= 0x20;
      if (c != word.codeUnitAt(i)) return false;
    }
    return true;
  }
}

/// The header [lines] of an [AnswerHead] without `content-encoding` and
/// `content-length`: they are not true for a decoded body.
Uint8List decodedLines(Uint8List lines) {
  Uint8List out = Uint8List(lines.length);
  int o = 0;
  for (int start = 0; start < lines.length;) {
    int end = lines.indexOf(0x0a, start) + 1;
    if (end == 0) end = lines.length;
    if (!_named(lines, start, end, 'content-encoding:') &&
        !_named(lines, start, end, 'content-length:')) {
      out.setRange(o, o + end - start, lines, start);
      o += end - start;
    }
    start = end;
  }
  return Uint8List.sublistView(out, 0, o);
}

bool _named(Uint8List b, int start, int end, String name) =>
    end - start >= name.length && AnswerHead._is(b, start, name);

/// Reads a chunked body in steps, as the bytes come.
final class ChunkReader {
  static const int _size = 0;
  static const int _data = 1;
  static const int _dataEnd = 2;
  static const int _trailer = 3;

  int _state = _size;

  /// bytes of the chunk that did not come yet
  int _left = 0;

  /// After [step]: the end of the data, and of the bytes that were read.
  int end = 0;
  int read = 0;

  void reset() => _state = _size;

  /// Reads on in b[p, n). The data of the chunks moves together to
  /// b[p, [end]). 1: the body is whole. 0: more bytes must come, and b[[read],
  /// n) must be in front of them. Below 0: an error. More than [max] bytes of
  /// data in this step is [answerTooBig].
  int step(Uint8List b, int p, int n, int max) {
    int start = p;
    end = p;
    while (true) {
      read = p;
      switch (_state) {
        case _size:
          int line = _line(b, p, n, _maxChunkLine);
          if (line <= 0) return line;
          int size = _hex(b, p, line - 2);
          if (size < 0) return size;
          if (size > max - (end - start)) return answerTooBig;
          p = line;
          _left = size;
          _state = size == 0 ? _trailer : _data;
        case _data:
          int take = _left < n - p ? _left : n - p;
          b.setRange(end, end + take, b, p);
          end += take;
          p += take;
          _left -= take;
          if (_left > 0) {
            read = p;
            return 0;
          }
          _state = _dataEnd;
        case _dataEnd:
          if (n - p < 2) return 0;
          if (b[p] != 0x0d || b[p + 1] != 0x0a) return answerBad;
          p += 2;
          _state = _size;
        case _:
          int line = _line(b, p, n, maxHead);
          if (line <= 0) return line;
          bool empty = line - p == 2;
          p = line;
          if (empty) {
            read = p;
            return 1;
          }
      }
    }
  }

  /// The place after the line at [p] of at most [max] bytes, or 0 when it is
  /// not whole. A line that does not end in CR LF, or has another control
  /// byte than a tab, is bad: a proxy that reads a lone LF or CR as a line
  /// end would see another end of the body.
  static int _line(Uint8List b, int p, int n, int max) {
    int i = p;
    while (i < n && _class[b[i]] & _value != 0) {
      i++;
    }
    if (i - p > max) return answerBad;
    if (i == n || (b[i] == 0x0d && i + 1 == n)) return 0;
    if (b[i] != 0x0d || b[i + 1] != 0x0a) return answerBad;
    return i + 2;
  }

  /// The size in the chunk size line b[p, end), without the extensions.
  static int _hex(Uint8List b, int p, int end) {
    int to = p;
    while (to < end && b[to] != 0x3b) {
      to++;
    }
    while (p < to && _space(b[p])) {
      p++;
    }
    while (to > p && _space(b[to - 1])) {
      to--;
    }
    if (to == p || to - p > 16) return answerBad;
    int size = 0;
    bool big = false;
    for (; p < to; p++) {
      int c = b[p];
      int digit = c <= 0x39 ? c - 0x30 : (c | 0x20) - 0x57;
      if (digit < 0 || digit > 15 || (c > 0x39 && digit < 10)) return answerBad;
      if (size > noLimit >> 4) big = true;
      size = big ? 0 : size << 4 | digit;
    }
    return big ? answerTooBig : size;
  }
}
