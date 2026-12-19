import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';

/// Makes a DTO from the bytes of a JSON body, with no `Map` in between.
/// dox_builder writes it for a `@Dto`. Do not call it in an app.
abstract interface class JsonObjectReader {
  /// Reads one object. [reader] is after its `{`. Gives null when a rule
  /// failed: the issue is in [state].
  Object? readObject(JsonBodyReader reader, DtoState state);
}

/// The keys of one DTO, as the bytes that are in a JSON body.
final class JsonKeys {
  JsonKeys(this.names)
    : _bytes = <Uint8List>[for (String name in names) _bytesOf(name)];

  /// the end of the object
  static const int end = -2;

  /// a key that is not in [names]
  static const int unknown = -1;

  final List<String> names;

  /// each name with the `"` after it. Empty for a name that is not plain
  /// ASCII: such a key is compared as text.
  final List<Uint8List> _bytes;

  static Uint8List _bytesOf(String name) {
    for (int i = 0; i < name.length; i++) {
      int c = name.codeUnitAt(i);
      if (c < 0x20 || c >= 0x80 || c == 0x22 || c == 0x5c) return Uint8List(0);
    }
    return Uint8List.fromList(utf8.encode('$name"'));
  }
}

/// Reads a JSON body for the code that dox_builder makes.
/// Do not use it in an app: use `JSON.parse()`.
///
/// It only takes a body that is fully right. For anything else (bad JSON,
/// a value of another type, a missing field) it throws, and Dox reads the
/// body again as a map. That path makes the error, so all error messages
/// come from one place. It never takes a body that `JSON.parse()` refuses.
final class JsonBodyReader {
  JsonBodyReader(this._b);

  final Uint8List _b;
  int _p = 0;
  int _depth = 0;

  /// A deeper body goes to the map path: this class calls itself for each
  /// level, and the stack has an end.
  static const int _maxDepth = 64;

  static final Converter<List<int>, Object?> _sdk = const Utf8Decoder().fuse(
    const JsonDecoder(),
  );

  /// `10^i`: each one is exact in a double
  static const List<double> _powers = <double>[
    1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, //
    1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15,
  ];

  /// true when the whole body is read and right. After that the rules of
  /// the DTO run, and an error is an error of the app.
  bool get isDone => _done;
  bool _done = false;

  /// Reads the body as the DTO of [dto].
  Object? read(JsonObjectReader dto, DtoState state) {
    if (!startObject()) giveUp();
    return dto.readObject(this, state);
  }

  /// This body needs the map path.
  Never giveUp() => throw const FormatException('not a plain DTO body');

  // ---------------------------------------------------------------------
  // Objects and lists
  // ---------------------------------------------------------------------

  /// Goes into an object. False for `null`.
  bool startObject() => _start(0x7b);

  /// Goes into a list. False for `null`.
  bool startList() => _start(0x5b);

  bool _start(int open) {
    int c = _next();
    if (c == open) {
      _p++;
      if (++_depth > _maxDepth) giveUp();
      return true;
    }
    if (c != 0x6e) giveUp();
    _literal();
    return false;
  }

  /// The index in [keys] of the first key, [JsonKeys.unknown] or
  /// [JsonKeys.end].
  int firstKey(JsonKeys keys) {
    if (_next() != 0x7d) return _key(keys, 0);
    _p++;
    return JsonKeys.end;
  }

  /// The key after [last], like [firstKey].
  int nextKey(JsonKeys keys, int last) {
    return _more(0x7d) ? _key(keys, last + 1) : JsonKeys.end;
  }

  /// The object of a DTO ends. After the last one, only white space is
  /// left in the body.
  void end() {
    if (--_depth > 0) return;
    for (int i = _p; i < _b.length; i++) {
      if (!_isSpace(_b[i])) giveUp();
    }
    _done = true;
  }

  /// Reads the object of a nested DTO, after [startObject].
  Object object(DtoSchema<Object> schema, DtoState state) {
    // a DTO of a package that an older dox_builder made can not do it
    if (schema is! JsonObjectReader) giveUp();
    return (schema as JsonObjectReader).readObject(this, state) ?? giveUp();
  }

  /// True when the list has a first item.
  bool firstItem() {
    if (_next() != 0x5d) return true;
    _p++;
    _depth--;
    return false;
  }

  /// True when the list has one more item.
  bool nextItem() {
    if (_more(0x5d)) return true;
    _depth--;
    return false;
  }

  /// The first key of a map with any keys, or null at its end.
  String? firstText() {
    if (_next() != 0x7d) return _textKey();
    _p++;
    _depth--;
    return null;
  }

  /// The next key of a map with any keys, or null at its end.
  String? nextText() {
    if (_more(0x7d)) return _textKey();
    _depth--;
    return null;
  }

  String _textKey() {
    String? key = string();
    if (key == null) giveUp();
    _need(0x3a);
    return key;
  }

  /// Most clients send the keys in the order of the DTO: [guess] is
  /// checked first.
  @pragma('vm:prefer-inline')
  int _key(JsonKeys keys, int guess) {
    _need(0x22);
    if (guess < keys._bytes.length && _isKey(keys._bytes[guess])) {
      _need(0x3a);
      return guess;
    }
    return _findKey(keys);
  }

  /// Moves past [key] when it is here.
  @pragma('vm:prefer-inline')
  bool _isKey(Uint8List key) {
    int n = key.length;
    int at = _p;
    if (n == 0 || at + n > _b.length) return false;
    for (int i = 0; i < n; i++) {
      if (_b[at + i] != key[i]) return false;
    }
    _p = at + n;
    return true;
  }

  int _findKey(JsonKeys keys) {
    int found = JsonKeys.unknown;
    int end = _plainEnd(_p);
    if (end < 0) {
      found = keys.names.indexOf(_slowText());
    } else {
      int n = end + 1 - _p;
      for (int i = 0; i < keys._bytes.length; i++) {
        if (keys._bytes[i].length == n && _isKey(keys._bytes[i])) {
          found = i;
          break;
        }
      }
      _p = end + 1;
    }
    _need(0x3a);
    return found;
  }

  // ---------------------------------------------------------------------
  // Values
  // ---------------------------------------------------------------------

  /// A text, or null.
  String? string() {
    if (_next() != 0x22) return _null();
    int start = ++_p;
    int end = _plainEnd(start);
    if (end < 0) return _slowText();
    _p = end + 1;
    return String.fromCharCodes(_b, start, end);
  }

  /// [string] for `@Dto(emptyStringsToNull: true)`: an empty text is null.
  /// With [trim], a blank one too.
  String? filled({bool trim = false}) {
    String? text = string();
    if (text == null || text.isEmpty) return null;
    return trim && text.trim().isEmpty ? null : text;
  }

  /// A whole number of 18 digits at most, or null.
  int? integer() {
    int c = _next();
    if (c == 0x6e) return _null();
    bool negative = c == 0x2d;
    if (negative) c = _b[++_p];
    int start = _p;
    int value = 0;
    while (c >= 0x30 && c <= 0x39) {
      value = value * 10 + c - 0x30;
      c = _b[++_p];
    }
    int digits = _p - start;
    if (digits == 0 || digits > 18) giveUp();
    if (digits > 1 && _b[start] == 0x30) giveUp();
    // `18.0` and `1e3` go to the map path
    if (c == 0x2e || c == 0x65 || c == 0x45) giveUp();
    return negative ? -value : value;
  }

  /// A number, or null. An `int` or a `double`, as `JSON.parse()` gives it.
  num? number() {
    int c = _next();
    if (c == 0x6e) return _null();
    int start = _p;
    bool negative = c == 0x2d;
    if (negative) c = _b[++_p];
    int from = _p;
    int value = 0;
    while (c >= 0x30 && c <= 0x39) {
      value = value * 10 + c - 0x30;
      c = _b[++_p];
    }
    int whole = _p - from;
    if (whole == 0 || (whole > 1 && _b[from] == 0x30)) giveUp();
    int part = 0;
    if (c == 0x2e) {
      c = _b[++_p];
      int dot = _p;
      while (c >= 0x30 && c <= 0x39) {
        value = value * 10 + c - 0x30;
        c = _b[++_p];
      }
      part = _p - dot;
      if (part == 0) giveUp();
    }
    bool power = c == 0x65 || c == 0x45;
    // up to 15 digits and the power of 10 are exact in a double, so the
    // one division gives the nearest double
    if (!power && whole + part <= 15 && !(negative && value == 0)) {
      if (part == 0) return negative ? -value : value;
      double result = value / _powers[part];
      return negative ? -result : result;
    }
    _p = start;
    _skipNumber();
    num result = _sdk.convert(Uint8List.sublistView(_b, start, _p)) as num;
    if (!result.isFinite) giveUp();
    return result;
  }

  /// `true`, `false` or null.
  bool? boolean() {
    int c = _next();
    if (c != 0x74 && c != 0x66 && c != 0x6e) giveUp();
    _literal();
    return c == 0x6e ? null : c == 0x74;
  }

  /// Any value, as `JSON.parse()` gives it.
  Object? value() {
    int c = _next();
    if (c == 0x22) return string();
    if (c == 0x74 || c == 0x66 || c == 0x6e) return boolean();
    if (c != 0x7b && c != 0x5b) return number();
    int start = _p;
    skip();
    return _sdk.convert(Uint8List.sublistView(_b, start, _p));
  }

  /// An object with any values, or null.
  Object? map() {
    int c = _next();
    if (c != 0x7b && c != 0x6e) giveUp();
    return value();
  }

  /// Moves past one value, and checks it.
  void skip() {
    switch (_next()) {
      case 0x22:
        _skipText();
      case 0x7b:
        startObject();
        if (_next() == 0x7d) {
          _p++;
        } else {
          do {
            _need(0x22, move: false);
            _skipText();
            _need(0x3a);
            skip();
          } while (_more(0x7d));
        }
        _depth--;
      case 0x5b:
        startList();
        for (bool more = firstItem(); more; more = nextItem()) {
          skip();
        }
      case 0x74 || 0x66 || 0x6e:
        _literal();
      default:
        _skipNumber();
    }
  }

  // ---------------------------------------------------------------------
  // Bytes. A body that ends too early gives a RangeError: it goes to the
  // map path like any other bad body.
  // ---------------------------------------------------------------------

  @pragma('vm:prefer-inline')
  static bool _isSpace(int c) {
    return c == 0x20 || c == 0x0a || c == 0x0d || c == 0x09;
  }

  /// The next byte that is not white space. It stays there.
  @pragma('vm:prefer-inline')
  int _next() {
    int c = _b[_p];
    while (c <= 0x20) {
      if (!_isSpace(c)) giveUp();
      c = _b[++_p];
    }
    return c;
  }

  @pragma('vm:prefer-inline')
  void _need(int c, {bool move = true}) {
    if (_next() != c) giveUp();
    if (move) _p++;
  }

  /// After a value: true for `,`, false for [end].
  @pragma('vm:prefer-inline')
  bool _more(int end) {
    int c = _next();
    _p++;
    if (c == 0x2c) return true;
    if (c != end) giveUp();
    return false;
  }

  /// The end of the text that starts at [at], or -1 when it has an escape
  /// or is not ASCII.
  @pragma('vm:prefer-inline')
  int _plainEnd(int at) {
    while (true) {
      int c = _b[at];
      if (c == 0x22) return at;
      if (c == 0x5c || c >= 0x80 || c < 0x20) return -1;
      at++;
    }
  }

  /// The text after the `"` before [_p], read by the decoder of the SDK.
  /// It checks the escapes and the UTF-8.
  @pragma('vm:never-inline')
  String _slowText() {
    int start = _p - 1;
    int at = _p;
    while (_b[at] != 0x22) {
      at += _b[at] == 0x5c ? 2 : 1;
    }
    _p = at + 1;
    return _sdk.convert(Uint8List.sublistView(_b, start, _p)) as String;
  }

  void _skipText() {
    int end = _plainEnd(++_p);
    if (end < 0) {
      _slowText();
    } else {
      _p = end + 1;
    }
  }

  Null _null() {
    if (_b[_p] != 0x6e) giveUp();
    _literal();
  }

  static final Uint8List _true = utf8.encode('true');
  static final Uint8List _false = utf8.encode('false');
  static final Uint8List _nothing = utf8.encode('null');

  /// Moves past `true`, `false` or `null`.
  void _literal() {
    int c = _b[_p];
    Uint8List text = c == 0x74
        ? _true
        : c == 0x66
        ? _false
        : _nothing;
    for (int i = 0; i < text.length; i++) {
      if (_b[_p + i] != text[i]) giveUp();
    }
    _p += text.length;
  }

  /// Moves past a number, and checks its form.
  void _skipNumber() {
    if (_b[_p] == 0x2d) _p++;
    if (_b[_p] == 0x30) {
      _p++;
    } else {
      _skipDigits();
    }
    if (_b[_p] == 0x2e) {
      _p++;
      _skipDigits();
    }
    if (_b[_p] == 0x65 || _b[_p] == 0x45) {
      _p++;
      if (_b[_p] == 0x2b || _b[_p] == 0x2d) _p++;
      _skipDigits();
    }
  }

  void _skipDigits() {
    int start = _p;
    while (_b[_p] >= 0x30 && _b[_p] <= 0x39) {
      _p++;
    }
    if (_p == start) giveUp();
  }
}
