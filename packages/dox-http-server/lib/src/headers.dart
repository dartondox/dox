import 'dart:io';
import 'dart:typed_data';

/// A header value is ASCII text or tab, like dart:io. A line break in a
/// value would add a header.
String checkHeaderValue(String value) {
  for (int i = 0; i < value.length; i++) {
    int c = value.codeUnitAt(i);
    if ((c < 32 && c != 9) || c > 127) {
      throw FormatException('Invalid HTTP header field value', value, i);
    }
  }
  return value;
}

/// Throws when a value of [data] is not a byte (0 to 255), like dart:io.
void checkBytes(List<int> data) {
  if (data is Uint8List) return;
  for (int i = 0; i < data.length; i++) {
    int b = data[i];
    if (b < 0 || b > 255) {
      throw ArgumentError.value(b, 'data[$i]', 'must be a byte (0 to 255)');
    }
  }
}

/// 1 for a token byte (RFC 9110), 0 else: one lookup, no scan
final Uint8List tokenByte = _tokenTable();

Uint8List _tokenTable() {
  Uint8List t = Uint8List(256);
  for (int ch = 33; ch < 127; ch++) {
    t[ch] = 1;
  }
  for (int ch in '"(),/:;<=>?@[\\]{}'.codeUnits) {
    t[ch] = 0;
  }
  return t;
}

/// [HttpHeaders] of the epoll server. Names are lower case. Request
/// headers can not change. Response headers ignore a change after the
/// head went out ([sent]), like dox_http_native.
class DoxHttpHeaders implements HttpHeaders {
  /// Request headers: the head bytes and, per header line, 4 offsets into
  /// them (name start, name end, value start, value end). No string is
  /// made until a header is read.
  DoxHttpHeaders.raw(
    Uint8List head,
    Uint16List offsets,
    int count, {
    required bool http10,
    required bool persistent,
  }) : this.packed(
         _pack(head, offsets, count),
         head.length,
         count,
         http10: http10,
         persistent: persistent,
       );

  /// Request headers in one list: the head bytes in bytes[0, headLength),
  /// then the 4 offsets of each line as 16 bit numbers (little endian).
  /// One object for both.
  DoxHttpHeaders.packed(
    Uint8List bytes,
    int headLength,
    int count, {
    required bool http10,
    required bool persistent,
  }) : _mutable = false,
       _http10 = http10, // ignore: prefer_initializing_formals
       _head = bytes,
       _offsetsAt = headLength,
       _count = count,
       _persistent = persistent; // ignore: prefer_initializing_formals

  static Uint8List _pack(Uint8List head, Uint16List offsets, int count) {
    Uint8List bytes = Uint8List(head.length + count * 8)
      ..setRange(0, head.length, head);
    packOffsets(bytes, head.length, offsets, count * 4);
    return bytes;
  }

  /// For the parser: writes offsets[0, n) into bytes from [at], 2 bytes
  /// each, for [DoxHttpHeaders.packed].
  static void packOffsets(Uint8List bytes, int at, Uint16List offsets, int n) {
    for (int k = 0; k < n; k++) {
      int v = offsets[k];
      bytes[at++] = v & 0xff;
      bytes[at++] = v >> 8;
    }
  }

  /// Response headers: the map of [defaults], shared until one side
  /// changes. Then that side copies it first ([_own]).
  DoxHttpHeaders.response(DoxHttpHeaders defaults)
    : _mutable = true,
      _http10 = false,
      _shared = true,
      _type = defaults._type,
      _typeObject = defaults._typeObject,
      _m = defaults._share();

  /// An empty, mutable set (the server defaults).
  DoxHttpHeaders.empty()
    : _mutable = true,
      _http10 = false,
      _m = <String, List<String>>{};

  Map<String, List<String>>? _m;

  /// every header, name to values: for raw request headers made on the
  /// first read that needs all of them
  Map<String, List<String>> get _map => _m ??= _build();

  set _map(Map<String, List<String>> map) => _m = map;

  Uint8List? _head;

  /// where the offsets start in [_head]
  int _offsetsAt = 0;

  /// offset [k] of the raw lines
  int _offset(Uint8List b, int k) {
    int at = _offsetsAt + k * 2;
    return b[at] | b[at + 1] << 8;
  }

  int _count = 0;

  /// for raw request headers: the connection header said so, worked out
  /// by the parser
  bool? _persistent;

  Map<String, List<String>> _build() {
    Map<String, List<String>> map = <String, List<String>>{};
    for (int i = 0; i < _count; i++) {
      (map[_part(i, 0).toLowerCase()] ??= <String>[]).add(_part(i, 2));
    }
    return map;
  }

  /// the name (part 0) or value (part 2) of header line [i]
  String _part(int i, int part) {
    Uint8List b = _head!;
    return String.fromCharCodes(
      b,
      _offset(b, i * 4 + part),
      _offset(b, i * 4 + part + 1),
    );
  }

  /// true when the name of header line [i] is [name], in any case.
  /// Both sides fold here, so a lookup makes no lower case string.
  bool _nameIs(int i, String name) {
    Uint8List b = _head!;
    int at = _offset(b, i * 4);
    int n = _offset(b, i * 4 + 1) - at;
    if (n != name.length) return false;
    for (int k = 0; k < n; k++) {
      int ch = b[at + k];
      int want = name.codeUnitAt(k);
      if (ch == want) continue;
      if (ch >= 65 && ch <= 90) ch += 32;
      if (want >= 65 && want <= 90) want += 32;
      if (ch != want) return false;
    }
    return true;
  }

  /// still raw: no map was made yet
  bool get _raw => _m == null && _head != null;

  /// [_map] is also the map of another [DoxHttpHeaders]: copy before a change
  bool _shared = false;

  Map<String, List<String>> _share() {
    _shared = true;
    return _map;
  }

  /// A change comes: own [_map] first.
  void _own() {
    if (!_shared) return;
    _shared = false;
    _map = <String, List<String>>{
      for (MapEntry<String, List<String>> e in _map.entries)
        e.key: List<String>.of(e.value),
    };
  }

  /// For the server: adds `vary: Accept-Encoding`. While the lines are the
  /// shared ones, all answers share one map with the line added, so an
  /// answer copies nothing and its head still comes from the cache.
  void addVary() => _addLine(_varyLines, HttpHeaders.varyHeader, _varyValue);

  /// For the server: sets `content-encoding: gzip`, like [addVary].
  void setGzip() =>
      _addLine(_gzipLines, HttpHeaders.contentEncodingHeader, 'gzip');

  static const String _varyValue = 'Accept-Encoding';
  static final _SharedLines _varyLines = _SharedLines();
  static final _SharedLines _gzipLines = _SharedLines();

  void _addLine(_SharedLines cache, String name, String value) {
    if (!_shared || _locked()) {
      add(name, value);
      return;
    }
    Map<String, List<String>> from = _map;
    if (!identical(cache.from, from)) {
      cache.lines = <String, List<String>>{
        for (MapEntry<String, List<String>> e in from.entries)
          e.key: List<String>.of(e.value),
      };
      (cache.lines[name] ??= <String>[]).add(value);
      cache.from = from;
    }
    _map = cache.lines;
  }

  /// For the server: every header but content-type, name to values (do
  /// not change it).
  Map<String, List<String>> get lines => _map;

  /// For the server: the tokens of a `connection` [value] that go out. The
  /// server writes close and keep-alive itself. A framing header does not
  /// go out: a proxy that drops the headers a Connection line names would
  /// frame the answer again.
  static String connectionTokens(String value) => <String>[
    for (String token in value.split(','))
      if (!_framingName(token.trim().toLowerCase())) token.trim(),
  ].join(', ');

  static bool _framingName(String token) =>
      token.isEmpty ||
      token == 'close' ||
      token == 'keep-alive' ||
      token == 'content-length' ||
      token == 'transfer-encoding' ||
      token == 'upgrade';

  /// true while [lines] is the map of the server defaults
  bool get shared => _shared;

  /// The content-type of a response, kept out of [_map]: a handler sets it
  /// on most answers, and then the default map stays shared.
  String? _type;

  /// [_type] parsed, or the [ContentType] it was set from
  ContentType? _typeObject;

  /// For the server: the content-type value of a response.
  String? get type => _type;

  static ContentType? _lastObject;
  static String _lastText = '';

  static String? _parsedText;
  static ContentType? _parsedObject;

  /// [type] parsed, kept for the last text: every answer that keeps the
  /// default type asks for it (the response encoding)
  static ContentType _parsed(String type) {
    if (identical(type, _lastText) && _lastObject != null) return _lastObject!;
    if (!identical(type, _parsedText)) {
      _parsedObject = ContentType.parse(type);
      _parsedText = type;
    }
    return _parsedObject!;
  }

  void _setType(String? text, ContentType? object) {
    if (_locked()) return;
    _type = text;
    _typeObject = object;
  }

  final bool _mutable;
  final bool _http10;
  int _contentLength = -1;
  bool _chunked = false;

  /// the head of the response went out: changes are ignored
  bool sent = false;

  bool _locked() {
    if (!_mutable) throw HttpException('HTTP headers are not mutable');
    return sent;
  }

  @override
  List<String>? operator [](String name) {
    name = name.toLowerCase();
    List<String>? values = _find(name);
    if (values == null || !_shared || !identical(values, _map[name])) {
      return values;
    }
    // the caller can change the list: not the one of the other answers
    _own();
    return _map[name];
  }

  /// The values of [name] (in lower case), to read only: the list can be
  /// the one of other answers.
  List<String>? _find(String name) {
    if (_raw) {
      List<String>? values;
      for (int i = 0; i < _count; i++) {
        if (_nameIs(i, name)) (values ??= <String>[]).add(_part(i, 2));
      }
      return values;
    }
    if (name == HttpHeaders.contentLengthHeader && _mutable) {
      return _contentLength < 0 ? null : <String>['$_contentLength'];
    }
    if (name == HttpHeaders.contentTypeHeader && _mutable) {
      String? type = _type;
      return type == null ? null : <String>[type];
    }
    return _map[name];
  }

  /// The first value of [name], or null. A header on two lines gives
  /// its first value: a throw there would let a client turn any read
  /// into a 500. All values: `this[name]`.
  @override
  String? value(String name) {
    if (_raw) {
      for (int i = 0; i < _count; i++) {
        if (_nameIs(i, name)) return _part(i, 2);
      }
      return null;
    }
    List<String>? values = _find(name.toLowerCase());
    return values == null || values.isEmpty ? null : values[0];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    name = checkName(name.toLowerCase());
    if (_special(name, value, true) || _locked()) return;
    List<String> values = _values(value);
    _own();
    (_map[name] ??= <String>[]).addAll(values);
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    name = checkName(name.toLowerCase());
    if (_special(name, value) || _locked()) return;
    List<String> values = _values(value);
    _own();
    _map[name] = values;
  }

  static List<String> _values(Object value) {
    if (value is Iterable<Object?>) {
      return <String>[for (Object? v in value) checkHeaderValue(_text(v))];
    }
    return <String>[checkHeaderValue(_text(value))];
  }

  /// a name must be a token, like dart:io
  static String checkName(String name) {
    if (name.isEmpty) {
      throw FormatException('Invalid HTTP header field name', name, 0);
    }
    for (int i = 0; i < name.length; i++) {
      int c = name.codeUnitAt(i);
      if (c > 255 || tokenByte[c] == 0) {
        throw FormatException('Invalid HTTP header field name', name, i);
      }
    }
    return name;
  }

  bool _special(String name, Object value, [bool add = false]) {
    if (name == HttpHeaders.contentTypeHeader && _mutable) {
      // one value, like dart:io: add replaces it too
      Object? last = value is Iterable<Object?> ? value.lastOrNull : value;
      _setType(last == null ? null : checkHeaderValue(_text(last)), null);
      return true;
    }
    if (name == HttpHeaders.transferEncodingHeader && _mutable) {
      // like dart:io: chunked turns chunkedTransferEncoding on; the line
      // itself is written by the server
      if (_text(value).toLowerCase().contains('chunked') && !_locked()) {
        _chunked = true;
      }
      return false;
    }
    if (name != HttpHeaders.contentLengthHeader) return false;
    if (!_locked()) {
      contentLength = _length(contentLength, value, add);
    }
    return true;
  }

  /// content-length as dart:io takes it: digits only. With a list the last
  /// value wins; set of an empty list clears it, add of one keeps it.
  static int _length(int old, Object value, bool add) {
    if (value is! Iterable<Object?>) return _digits(value);
    int n = add ? old : -1;
    for (Object? v in value) {
      n = _digits(v);
    }
    return n;
  }

  static int _digits(Object? v) {
    if (v is int && v >= 0) return v;
    if (v is String && v.isNotEmpty) {
      bool ok = true;
      for (int i = 0; i < v.length && ok; i++) {
        int c = v.codeUnitAt(i);
        ok = c >= 48 && c <= 57;
      }
      if (ok) return int.parse(v);
    }
    throw HttpException('Content-Length must contain only digits: $v');
  }

  static String _text(Object? value) =>
      value is DateTime ? HttpDate.format(value) : '$value';

  @override
  void remove(String name, Object value) {
    name = name.toLowerCase();
    if (name == HttpHeaders.contentLengthHeader) {
      contentLength = -1;
      return;
    }
    if (name == HttpHeaders.contentTypeHeader && _mutable) {
      _setType(null, null);
      return;
    }
    if (_locked()) return;
    if (_map[name] == null) return;
    _own();
    List<String> values = _map[name]!;
    values.remove(_text(value));
    if (values.isEmpty) _map.remove(name);
  }

  @override
  void removeAll(String name) {
    name = name.toLowerCase();
    if (name == HttpHeaders.contentLengthHeader) {
      contentLength = -1;
      return;
    }
    if (name == HttpHeaders.contentTypeHeader && _mutable) {
      _setType(null, null);
      return;
    }
    if (_locked() || !_map.containsKey(name)) return;
    _own();
    _map.remove(name);
  }

  /// For the server: the lines and type of [source] from now on, shared
  /// until one side changes (like [DoxHttpHeaders.response]). No
  /// content-length.
  void shareFrom(DoxHttpHeaders source) {
    if (_locked()) return;
    _shared = true;
    _m = source._share();
    _type = source._type;
    _typeObject = source._typeObject;
    _contentLength = -1;
    _chunked = false;
  }

  @override
  void clear() {
    if (_locked()) return;
    _shared = false;
    _map = <String, List<String>>{};
    _type = null;
    _typeObject = null;
    _contentLength = -1;
    _chunked = false;
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    // [action] can change the lists, see operator []
    _own();
    // and it can add and remove headers: not while the map is read
    for (MapEntry<String, List<String>> e in _map.entries.toList()) {
      action(e.key, e.value);
    }
    String? type = _type;
    if (type != null) action(HttpHeaders.contentTypeHeader, <String>[type]);
    if (_mutable && _contentLength >= 0) {
      action(HttpHeaders.contentLengthHeader, <String>['$_contentLength']);
    }
  }

  @override
  void noFolding(String name) {
    (_noFold ??= <String>{}).add(checkName(name.toLowerCase()));
    // own lines: the shared head of the defaults folds all names
    if (_mutable) _own();
  }

  Set<String>? _noFold;

  /// true when the values of [name] go out on one line, joined with ", ",
  /// like dart:io: all names but set-cookie and those given to [noFolding]
  bool folds(String name) =>
      name != 'set-cookie' && !(_noFold?.contains(name) ?? false);

  @override
  int get contentLength {
    if (_mutable) return _contentLength;
    // the parser lets two content-length lines in only when they are the
    // same, so the first is the length
    String? v = value(HttpHeaders.contentLengthHeader);
    return v == null ? -1 : int.tryParse(v) ?? -1;
  }

  @override
  set contentLength(int length) {
    if (_locked()) return;
    _contentLength = length;
  }

  @override
  ContentType? get contentType {
    if (_mutable) {
      String? type = _type;
      if (type == null) return null;
      return _typeObject ??= _parsed(type);
    }
    String? v = value(HttpHeaders.contentTypeHeader);
    return v == null ? null : ContentType.parse(v);
  }

  @override
  set contentType(ContentType? type) {
    if (type == null) {
      removeAll(HttpHeaders.contentTypeHeader);
    } else if (!_mutable) {
      _locked();
    } else {
      // most answers set one of a few shared objects: format it once
      if (!identical(type, _lastObject)) {
        _lastText = checkHeaderValue(type.toString());
        _lastObject = type;
      }
      _setType(_lastText, type);
    }
  }

  @override
  bool get chunkedTransferEncoding {
    if (_mutable) return _chunked;
    return value(HttpHeaders.transferEncodingHeader)
            ?.toLowerCase()
            .contains('chunked') ==
        true;
  }

  @override
  set chunkedTransferEncoding(bool chunked) {
    if (!_mutable || _locked()) return;
    _chunked = chunked;
  }

  @override
  bool get persistentConnection {
    bool? parsed = _persistent;
    if (parsed != null) return parsed;
    String? c = _map[HttpHeaders.connectionHeader]?.join(',').toLowerCase();
    if (c == null) return !_http10;
    if (c.contains('close')) return false;
    return !_http10 || c.contains('keep-alive');
  }

  @override
  set persistentConnection(bool keep) {
    if (keep) {
      removeAll(HttpHeaders.connectionHeader);
    } else {
      set(HttpHeaders.connectionHeader, 'close');
    }
  }

  DateTime? _date(String name) {
    String? v = value(name);
    if (v == null) return null;
    try {
      return HttpDate.parse(v);
    } on Exception {
      return null;
    }
  }

  void _setDate(String name, DateTime? date) {
    if (date == null) {
      removeAll(name);
    } else {
      set(name, HttpDate.format(date.toUtc()));
    }
  }

  @override
  DateTime? get date => _date(HttpHeaders.dateHeader);

  @override
  set date(DateTime? date) => _setDate(HttpHeaders.dateHeader, date);

  @override
  DateTime? get expires => _date(HttpHeaders.expiresHeader);

  @override
  set expires(DateTime? expires) =>
      _setDate(HttpHeaders.expiresHeader, expires);

  @override
  DateTime? get ifModifiedSince => _date(HttpHeaders.ifModifiedSinceHeader);

  @override
  set ifModifiedSince(DateTime? date) =>
      _setDate(HttpHeaders.ifModifiedSinceHeader, date);

  @override
  String? get host {
    String? v = value(HttpHeaders.hostHeader);
    if (v == null) return null;
    // like dart:io: an IPv6 host keeps its brackets
    int colon = v.lastIndexOf(':');
    if (colon < 0 || v.startsWith('[') && v.endsWith(']')) return v;
    return colon > 0 ? v.substring(0, colon) : null;
  }

  @override
  set host(String? host) {
    if (host == null) {
      removeAll(HttpHeaders.hostHeader);
    } else {
      int? p = value(HttpHeaders.hostHeader) == null ? null : port;
      set(HttpHeaders.hostHeader, _hostValue(host, p));
    }
  }

  /// The port of the host header, 80 when it has none (like dart:io).
  @override
  int? get port {
    String? v = value(HttpHeaders.hostHeader);
    if (v == null) return null;
    int colon = v.lastIndexOf(':');
    if (colon < 0 || v.startsWith('[') && v.endsWith(']')) {
      return HttpClient.defaultHttpPort;
    }
    if (colon + 1 == v.length) return HttpClient.defaultHttpPort;
    return int.tryParse(v.substring(colon + 1));
  }

  @override
  set port(int? port) {
    String? h = host;
    if (h != null) set(HttpHeaders.hostHeader, _hostValue(h, port));
  }

  /// the default port is left out, like dart:io
  static String _hostValue(String host, int? port) =>
      port == null || port == HttpClient.defaultHttpPort ? host : '$host:$port';

  @override
  String toString() {
    StringBuffer sb = StringBuffer();
    forEach((String name, List<String> values) {
      for (String v in values) {
        sb.write('$name: $v\n');
      }
    });
    return sb.toString();
  }
}

/// A shared map of header lines, and the shared map it was made from. A
/// shared map never changes (a change copies it first), so the same
/// [from] always gives the same [lines].
class _SharedLines {
  Map<String, List<String>>? from;
  Map<String, List<String>> lines = const <String, List<String>>{};
}
