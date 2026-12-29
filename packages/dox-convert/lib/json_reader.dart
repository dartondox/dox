/// Reads JSON from UTF-8 bytes.
///
/// Only for the Dox packages: the API can change in each version.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_convert/native_buffer.dart';
import 'package:dox_convert/src/json_double.dart';
import 'package:dox_convert/src/json_shape.dart';
import 'package:dox_convert/src/native_text.dart';
import 'package:dox_convert/src/sdk_default.dart';

/// What is wrong with the value of a right JSON body.
enum JsonFault {
  /// more lists and objects in each other than the limit
  tooDeep,

  /// a number like `1e309`, which is `Infinity` in a double. JSON has no
  /// text for it, so an answer can not have it.
  notFinite,
}

/// The keys of one DTO, as the bytes that are in a JSON body.
final class JsonKeys {
  JsonKeys(this.names)
    : _bytes = <Uint8List>[for (String name in names) _bytesOf(name)],
      _next = Uint16List.fromList(<int>[
        for (int i = 0; i <= names.length; i++) i,
      ]);

  /// the end of the object
  static const int end = -2;

  /// a key that is not in [names]
  static const int unknown = -1;

  final List<String> names;

  /// The key that came after key i-1 in the last object, at place i. A client
  /// sends its keys in one order, so this is nearly always the next key.
  final Uint16List _next;

  /// The index of the key that most likely comes after [read]: 0 at the start
  /// of the object, else the index of the last key plus 1.
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int after(int read) => _next[read];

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
/// Do not use it in an app: use `JSON.parse()` of dox_core.
///
/// dox_core adds the part for a DTO in `JsonBodyReader`.
///
/// It only takes a body that is fully right. For anything else (bad JSON,
/// a value of another type, a missing field) it throws, and Dox reads the
/// body again as a map. That path makes the error, so all error messages
/// come from one place. It never takes a body that `JSON.parse()` refuses.
///
/// The body is copied into a [NativeBuffer], with zeros after it. No text,
/// number or key goes past a zero, so nothing here looks for the end.
base class JsonReader {
  /// A body with more than [maxDepth] levels is one that this class can not
  /// take. More than [fastDepth] has no effect.
  JsonReader(Uint8List body, {int maxDepth = fastDepth})
    : this._(body.length, _take(body.length), body, null, maxDepth);

  /// Reads JSON text. Each unit of [source] is one byte here, so all places
  /// are the same. A unit that is not ASCII is some byte over 0x7F: right in
  /// a string only, and then the string is a part of [source].
  JsonReader._text(String source)
    : this._(source.length, _take(source.length), null, source, fastDepth);

  JsonReader._(
    this._n,
    this._memory,
    Uint8List? body,
    String? source,
    int maxDepth,
  ) : _maxDepth = maxDepth < fastDepth ? maxDepth : fastDepth,
      _b = _memory.bytes,
      _base = _memory.address {
    if (body != null) {
      _b.setRange(0, _n, body);
    } else if (!DoxUtf8.narrowTo(source!, _base)) {
      _source = source;
    }
    for (int i = 0; i < _zeros; i += 8) {
      Pointer<Int64>.fromAddress(_base + _n + i).value = 0;
    }
  }

  /// the zeros after the body: the most that one step reads past a byte
  static const int _zeros = 32;

  /// A bigger buffer is dropped after the body, so one large body does not
  /// hold its memory for the life of the isolate.
  static const int _keepSize = 1 << 20;

  /// The buffer of the next body. A reader takes it away, so a body that a
  /// rule of the app reads in the middle of another one gets its own.
  static NativeBuffer? _spare;

  static NativeBuffer _take(int length) {
    // after the zeros, a text with escapes is written with none
    int size = length * 2 + _zeros + 40;
    NativeBuffer? spare = _spare;
    if (spare != null && spare.bytes.length >= size) {
      _spare = null;
      return spare;
    }
    return NativeBuffer(size < 8192 ? 8192 : size);
  }

  final NativeBuffer _memory;

  /// the text of [JsonReader._text] when it is not ASCII
  String? _source;

  /// the length of the body
  final int _n;

  /// the body, the zeros, and free space
  final Uint8List _b;

  /// the address of [_b]
  final int _base;
  int _p = 0;
  int _depth = 0;

  /// Null: this reader gives up at a number like `1e309`. Else true when there
  /// was one, and its value is `Infinity`, as in the SDK.
  bool? _hasInfinity;

  /// A deeper body goes to the map path: this class calls itself for each
  /// level, and the stack has an end.
  static const int fastDepth = 64;
  final int _maxDepth;

  static final Converter<List<int>, Object?> _sdk = const Utf8Decoder().fuse(
    const JsonDecoder(),
  );

  /// `10^i`: each one is exact in a double
  static const List<double> _powers = <double>[
    1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, //
    1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15,
    1e16, 1e17, 1e18,
  ];

  /// up to here, every int is exact in a double
  static const int _exact = 1 << 53;

  /// true when the whole body is read and right. After that the rules of
  /// the DTO run, and an error is an error of the app.
  bool get isDone => _done;
  bool _done = false;

  /// The biggest body that [decode] reads with this class. The reader copies
  /// a body into native memory of twice its size: a big body would make a big
  /// spike, so the SDK reads it.
  static const int decodeMax = 1 << 20;

  /// The biggest body that [decodeBody] reads with this class. A request has
  /// one body, and the code of a DTO reads it with this class at any size. In
  /// a test with 1.5 to 10 MB, this used less memory than the SDK, and half
  /// the time.
  static const int bodyMax = 1 << 24;

  /// The value of the JSON [body], with the results and the errors of the
  /// SDK: a `FormatException` for bad JSON and for bad UTF-8.
  static Object? decode(Uint8List body) {
    if (sdkDefault || body.length > decodeMax) return _sdk.convert(body);
    try {
      return parse(body);
    } on FormatException {
      // bad JSON, or a form that this reader leaves to the SDK
      return _sdk.convert(body);
    }
  }

  /// [body] as [decode] gives it, or a `FormatException` when this reader can
  /// not take it: then the decoder of the SDK reads it.
  static Object? parse(Uint8List body) => _parse(JsonReader(body));

  /// The JSON [body] of a request: the value of [decode], and what is wrong
  /// with it for an app. The value is null when the body has more than
  /// [maxDepth] levels.
  ///
  /// The code that uses the value calls itself for each level, and the stack
  /// has an end. [parse] counts the levels, so it reads a body up to
  /// [bodyMax]. A value that the SDK made needs a look at each item.
  static (Object?, JsonFault?) decodeBody(
    Uint8List body, {
    required int maxDepth,
  }) {
    if (!sdkDefault && body.length <= bodyMax) {
      bool bom =
          body.length > 2 &&
          body[0] == 0xef &&
          body[1] == 0xbb &&
          body[2] == 0xbf;
      try {
        Uint8List text = bom ? Uint8List.sublistView(body, 3) : body;
        JsonReader reader = JsonReader(text, maxDepth: maxDepth)
          .._hasInfinity = false;
        Object? value = _parse(reader);
        return (value, reader._hasInfinity! ? JsonFault.notFinite : null);
      } on FormatException {
        // bad JSON, or a form that this reader leaves to the SDK
      }
    }
    Object? value = _sdk.convert(body);
    JsonFault? fault = faultOf(value, maxDepth: maxDepth);
    return (fault == JsonFault.tooDeep ? null : value, fault);
  }

  /// What is wrong with [value], or null. It does not call itself, so it takes
  /// any depth.
  static JsonFault? faultOf(Object? value, {required int maxDepth}) {
    JsonFault? fault;
    List<Iterator<Object?>> open = <Iterator<Object?>>[
      <Object?>[value].iterator,
    ];
    while (open.isNotEmpty) {
      Iterator<Object?> items = open.last;
      if (!items.moveNext()) {
        open.removeLast();
        continue;
      }
      Object? item = items.current;
      if (item is double) {
        if (!item.isFinite) fault = JsonFault.notFinite;
      } else if (item is Map || item is List) {
        if (open.length > maxDepth) return JsonFault.tooDeep;
        open.add(
          item is Map ? item.values.iterator : (item as List<Object?>).iterator,
        );
      }
    }
    return fault;
  }

  /// [parse] for JSON text.
  static Object? parseText(String source) => _parse(JsonReader._text(source));

  static Object? _parse(JsonReader reader) {
    try {
      Object? result = reader.tree();
      for (int i = reader._p; i < reader._n; i++) {
        if (!_isSpace(reader._b[i])) reader.giveUp();
      }
      return result;
    } finally {
      reader.release();
    }
  }

  /// Keeps the buffer for the next body. Call it once, when nothing reads
  /// this body any more.
  void release() {
    if (_b.length <= _keepSize) _spare = _memory;
    if ((_units?.bytes.length ?? 0) > _keepSize) _units = null;
  }

  /// Any value, with maps and lists of its own.
  Object? tree() {
    Object? result = _treeAt(spaceAt(here), _shapes.root);
    here = to;
    return result;
  }

  /// the shapes of the objects in the bodies of this isolate
  static final JsonShapes _allShapes = JsonShapes();
  final JsonShapes _shapes = _allShapes;

  /// The value at [a]. [to] is after it. [owner] is the key that it belongs
  /// to.
  Object? _treeAt(int a, JsonShape owner) {
    int c = byteAt(a);
    if (c == 0x22) return textAt(a + 1);
    if (c == 0x7b || c == 0x5b) {
      if (++_depth > _maxDepth) giveUp();
      a = spaceAt(a + 1);
      Object result = c == 0x7b ? _mapAt(a, owner) : _listAt(a, owner);
      _depth--;
      return result;
    }
    // a letter
    if (c >= 0x41) return _wordAt(a);
    // Most numbers are 1 to 7 digits, and then a comma, a space or an end. They
    // have no branch for their length: the CPU can not guess it.
    int d = wordAt(a) ^ _zeros8;
    int stop = _notDigit(d);
    if (stop != 0) {
      int bits = stop.trailingZeroBitCount - 7;
      int c = ((d >>> bits) & 0xff) ^ 0x30;
      if ((c < 0x2d || c | 0x20 == 0x7d) &&
          bits != 0 &&
          (d & 0xff != 0 || bits == 8)) {
        to = a + (bits >> 3);
        return _digits(d, bits);
      }
    }
    return _otherNumberAt(a);
  }

  /// `true`, `false` or `null` at [a].
  @pragma('vm:prefer-inline')
  bool? _wordAt(int a) {
    int w = wordAt(a);
    int four = w & 0xFFFFFFFF;
    to = a + 4;
    if (four == 0x65757274) return true;
    if (four == 0x6c6c756e) return null;
    if (w & 0xFFFFFFFFFF != 0x65736c6166) giveUp();
    to = a + 5;
    return false;
  }

  /// The top bit of the first byte in [d] that is not a digit, where [d] is
  /// the text with each byte ^ 0x30. The bits above it can be wrong.
  @pragma('vm:prefer-inline')
  static int _notDigit(int d) => ((d + 0x7676767676767676) | d) & _tops;

  /// The number of the first [bits] / 8 digits of [d], from 1 to 8 digits.
  @pragma('vm:prefer-inline')
  static int _digits(int d, int bits) {
    // the digits go to the end of the word, after zeros
    d = d << (64 - bits);
    d = (d * 2561) >>> 8;
    d = ((d & 0x00FF00FF00FF00FF) * 6553601) >>> 16;
    return ((d & 0x0000FFFF0000FFFF) * 42949672960001) >>> 32;
  }

  static const int _zeros8 = 0x3030303030303030;

  /// [_powers] as plain numbers: no object for each one
  static final Float64List _powers8 = Float64List.fromList(_powers);

  /// The number of the digits of [value] and then the ones from [a] on. [to]
  /// is after them. It is right for 19 digits at most.
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int _moreDigits(int a, int value) {
    int d = wordAt(a) ^ _zeros8;
    int stop = _notDigit(d);
    while (stop == 0) {
      value = value * 100000000 + _digits(d, 64);
      a += 8;
      d = wordAt(a) ^ _zeros8;
      stop = _notDigit(d);
    }
    int bits = stop.trailingZeroBitCount - 7;
    if (bits != 0) {
      value = value * JsonDouble.tens[bits >> 3] + _digits(d, bits);
      a += bits >> 3;
    }
    to = a;
    return value;
  }

  /// The number at [start]. It takes the digits 8 at a time: the CPU can not
  /// know when a loop over single digits ends.
  @pragma('vm:never-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  num _otherNumberAt(int start) {
    int a = start;
    int minus = byteAt(a) == 0x2d ? 1 : 0;
    a += minus;
    int d = wordAt(a) ^ _zeros8;
    int stop = _notDigit(d);
    int value;
    int digits;
    if (stop != 0) {
      int bits = stop.trailingZeroBitCount - 7;
      if (bits == 0 || (d & 0xff == 0 && bits != 8)) giveUp();
      value = _digits(d, bits);
      digits = bits >> 3;
    } else {
      if (d & 0xff == 0) giveUp();
      value = _moreDigits(a + 8, _digits(d, 64));
      digits = to - a;
    }
    a += digits;
    int part = 0;
    int c = byteAt(a);
    if (c == 0x2e) {
      d = wordAt(++a) ^ _zeros8;
      stop = _notDigit(d);
      if (stop != 0) {
        int bits = stop.trailingZeroBitCount - 7;
        if (bits == 0) giveUp();
        part = bits >> 3;
        value = value * JsonDouble.tens[part] + _digits(d, bits);
      } else {
        value = _moreDigits(a + 8, value * 100000000 + _digits(d, 64));
        part = to - a;
      }
      a += part;
      digits += part;
      c = byteAt(a);
      // both are exact in a double, so the result is the nearest double
      if (c | 0x20 != 0x65 && digits <= 18 && value <= _exact) {
        double result = value / _powers8[part];
        to = a;
        return minus != 0 ? -result : result;
      }
    } else if (c | 0x20 != 0x65 &&
        !_isTooLong(digits, value) &&
        (minus == 0 || value != 0)) {
      to = a;
      return minus != 0 ? -value : value;
    }
    _p = a - _base;
    num other = _longNumber(
      start - _base,
      value,
      digits,
      part,
      power: c | 0x20 == 0x65,
    );
    to = here;
    return other;
  }

  /// The values of the maps that are not complete: the ones of an inner map
  /// come after the ones of the outer one.
  List<Object?> _stack = const <Object?>[];
  int _top = 0;

  @pragma('vm:prefer-inline')
  void _push(Object? value) {
    if (_top == _stack.length) _growStack();
    _stack[_top++] = value;
  }

  @pragma('vm:never-inline')
  void _growStack() {
    _stack = List<Object?>.filled(_top == 0 ? 32 : _top * 2, null)
      ..setRange(0, _top, _stack);
  }

  /// The list with its first item, or its `]`, at [a].
  List<dynamic> _listAt(int a, JsonShape owner) {
    if (byteAt(a) == 0x5d) {
      to = a + 1;
      return <dynamic>[];
    }
    List<dynamic> list = <dynamic>[];
    while (true) {
      list.add(_treeAt(a, owner));
      a = to;
      int c = byteAt(a);
      if (c != 0x2c) {
        a = spaceAt(a);
        c = byteAt(a);
        if (c == 0x5d) break;
        if (c != 0x2c) giveUp();
      }
      a = spaceAt(a + 1);
    }
    to = a + 1;
    return list;
  }

  /// The map with its first key, or its `}`, at [a].
  Map<String, dynamic> _mapAt(int a, JsonShape owner) {
    if (byteAt(a) == 0x7d) {
      to = a + 1;
      return <String, dynamic>{};
    }
    JsonShape shape = _shapes.root;
    int from = _top;
    JsonShape? guess = owner.inner;
    bool first = true;
    while (true) {
      int value = guess == null ? 0 : guess.match(a);
      JsonShape next;
      if (value != 0) {
        next = guess!;
        value = spaceAt(value);
      } else {
        String key = _keyAt(a);
        value = _colonAt(to);
        JsonShape? other = _shapes.after(shape, key);
        if (other == null) {
          // the shape has the keys before this one
          Map<String, dynamic> map = first
              ? <String, dynamic>{}
              : shape.toMap(_stack, from);
          _top = from;
          map[key] = _treeAt(value, _shapes.root);
          a = nextAt(to);
          if (a != 0) return _restAt(a, map);
          to = here;
          return map;
        }
        next = other;
        if (first) owner.inner = next;
      }
      first = false;
      shape = next;
      _push(_treeAt(value, shape));
      a = nextAt(to);
      if (a == 0) break;
      guess = shape.next;
    }
    to = here;
    Map<String, dynamic> map = shape.toMap(_stack, from);
    _top = from;
    return map;
  }

  /// The keys from [a] on go into [map] one by one.
  Map<String, dynamic> _restAt(int a, Map<String, dynamic> map) {
    while (a != 0) {
      String key = _keyAt(a);
      map[key] = _treeAt(_colonAt(to), _shapes.root);
      a = nextAt(to);
    }
    to = here;
    return map;
  }

  /// The key with its quote at [a].
  @pragma('vm:prefer-inline')
  String _keyAt(int a) {
    if (byteAt(a) != 0x22) giveUp();
    return textAt(a + 1);
  }

  /// The value after the colon that comes after [a].
  @pragma('vm:prefer-inline')
  int _colonAt(int a) {
    a = spaceAt(a);
    if (byteAt(a) != 0x3a) giveUp();
    return spaceAt(a + 1);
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
    for (int i = _p; i < _n; i++) {
      if (!_isSpace(_b[i])) giveUp();
    }
    _done = true;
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
    String text = textAt(here + 1);
    here = to;
    return text;
  }

  /// [string] for `@Dto(emptyStringsToNull: true)`: an empty text is null.
  /// With [trim], a blank one too.
  String? filled({bool trim = false}) {
    String? text = string();
    if (text == null || text.isEmpty) return null;
    return trim && text.trim().isEmpty ? null : text;
  }

  /// True when an int can not have [digits] digits that gave [value]. All
  /// numbers of 19 digits fit in 64 bits, so one that is too big for an int is
  /// negative here.
  @pragma('vm:prefer-inline')
  static bool _isTooLong(int digits, int value) =>
      digits > 18 && (digits > 19 || value < 0);

  /// A whole number of 19 digits at most, or null.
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
    if (digits == 0 || _isTooLong(digits, value)) giveUp();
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
    // 18 digits fit in an int. A whole number is that int. Else, when the
    // digits are at most 2^53 and the power of 10 is at most 10^18, both
    // are exact in a double, so the one division gives the nearest double
    if (!power && whole + part <= 18 && !(negative && value == 0)) {
      if (part == 0) return negative ? -value : value;
      if (value <= _exact) {
        double result = value / _powers[part];
        return negative ? -result : result;
      }
    }
    return _longNumber(start, value, whole + part, part, power: power);
  }

  /// [number] for the forms that one division can not make. [_p] is after
  /// the digits, and [value] is right for 19 [digits] at most.
  @pragma('vm:never-inline')
  num _longNumber(
    int start,
    int value,
    int digits,
    int part, {
    required bool power,
  }) {
    int exponent = 0;
    if (power) {
      int sign = _b[++_p];
      if (sign == 0x2b || sign == 0x2d) _p++;
      int from = _p;
      int c = _b[_p];
      while (c >= 0x30 && c <= 0x39) {
        // a longer one is out of the table
        if (exponent < 1000) exponent = exponent * 10 + c - 0x30;
        c = _b[++_p];
      }
      if (_p == from) giveUp();
      if (sign == 0x2d) exponent = -exponent;
    }
    exponent -= part;
    // an ID of 19 digits. One that is too big is a double: the SDK makes it
    if (!power && part == 0 && !_isTooLong(digits, value) && value != 0) {
      return _b[start] == 0x2d ? -value : value;
    }
    // a fraction or a power is a double, as in the SDK decoder; a long
    // whole number can be an int or a double, so the SDK reads it
    bool isDouble = power || part > 0;
    if (isDouble && digits <= 19 && value != 0 && JsonDouble.takes(exponent)) {
      bool negative = _b[start] == 0x2d;
      if (value > 0 && value <= _exact && exponent >= -18 && exponent <= 18) {
        // both are exact in a double, so the result is the nearest double
        double result = exponent < 0
            ? value / _powers8[-exponent]
            : value * _powers8[exponent];
        return negative ? -result : result;
      }
      double? exact = JsonDouble.of(value, exponent, negative: negative);
      if (exact != null) return exact;
    }
    num result = isDouble
        ? double.parse(String.fromCharCodes(_b, start, _p))
        : _sdk.convert(Uint8List.sublistView(_b, start, _p)) as num;
    if (!result.isFinite) {
      if (_hasInfinity == null) giveUp();
      _hasInfinity = true;
    }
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
    return tree();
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
  // Bytes. A body that ends too early ends with a 0, which is right in no
  // place: it goes to the map path like any other bad body.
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
      if (at >= _n) giveUp();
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

  // ---------------------------------------------------------------------
  // The fast part. The code of a DTO keeps its place in the body in a local
  // variable, as an address, and checks a key with its quotes and its colon
  // as numbers of 8 bytes. It calls the methods above for any value that is
  // not in the usual form.
  // ---------------------------------------------------------------------

  /// The address of the next byte.
  @pragma('vm:prefer-inline')
  int get here => _base + _p;

  @pragma('vm:prefer-inline')
  set here(int address) => _p = address - _base;

  /// The address after the last value of [integerAt], [textAt] or [textsAt].
  /// It is 0 when the value has another form.
  int to = 0;

  @pragma('vm:prefer-inline')
  int byteAt(int a) => Pointer<Uint8>.fromAddress(a).value;

  /// The 8 bytes at [a], the first one lowest.
  @pragma('vm:prefer-inline')
  int wordAt(int a) => Pointer<Int64>.fromAddress(a).value;

  /// The first place from [a] that is not white space.
  @pragma('vm:prefer-inline')
  int spaceAt(int a) {
    if (byteAt(a) > 0x20) return a;
    if (byteAt(a) == 0x20 && byteAt(a + 1) > 0x20) return a + 1;
    return _spacesAt(a);
  }

  /// A line break and its indent: the spaces 8 at a time.
  @pragma('vm:never-inline')
  int _spacesAt(int a) {
    while (true) {
      int c = byteAt(a);
      if (!_isSpace(c)) return a;
      if (c != 0x20) a++;
      int other = wordAt(a) ^ 0x2020202020202020;
      a += other == 0 ? 8 : other.trailingZeroBitCount >> 3;
    }
  }

  /// Goes into the object with its first key at [a].
  @pragma('vm:prefer-inline')
  void enter(int a) {
    here = a;
    if (++_depth > _maxDepth) giveUp();
  }

  /// The address of the first key of the object that starts before [a], or 0
  /// when it has none. [here] is then after its `}`.
  int firstAt(int a) {
    a = spaceAt(a);
    if (byteAt(a) != 0x7d) return a;
    here = a + 1;
    return 0;
  }

  /// The address of the key after the value that ends at [a], like
  /// [firstAt].
  @pragma('vm:prefer-inline')
  int nextAt(int a) {
    if (byteAt(a) != 0x2c) {
      a = spaceAt(a);
      if (byteAt(a) == 0x7d) {
        here = a + 1;
        return 0;
      }
      if (byteAt(a) != 0x2c) giveUp();
    }
    return spaceAt(a + 1);
  }

  /// Reads the key at [a], which is not the one that [JsonKeys.after] gives
  /// for [read], and keeps it for the next object. Gives its index or
  /// [JsonKeys.unknown]. [here] is then at its value.
  @pragma('vm:never-inline')
  int otherKey(JsonKeys keys, int read, int a) {
    here = a;
    _need(0x22);
    int found = _findKey(keys);
    if (found >= 0) keys._next[read] = found;
    return found;
  }

  /// The whole number at [a], of 19 digits at most. [to] is 0 for any other
  /// value.
  @pragma('vm:prefer-inline')
  int integerAt(int a) {
    int c = byteAt(a);
    bool negative = c == 0x2d;
    if (negative) c = byteAt(++a);
    int start = a;
    int value = 0;
    while (c >= 0x30 && c <= 0x39) {
      value = value * 10 + c - 0x30;
      c = byteAt(++a);
    }
    int digits = a - start;
    if (digits == 0 ||
        (digits > 1 && (_isTooLong(digits, value) || byteAt(start) == 0x30))) {
      a = 0;
    }
    to = a;
    return negative ? -value : value;
  }

  static const int _tops = 0x8080808080808080;

  /// The top bit of the first byte in [w] that does not just go on with the
  /// text: a quote, a backslash, a control character or a byte that is not
  /// ASCII. The bits above it can be wrong.
  @pragma('vm:prefer-inline')
  static int _special(int w) {
    return (w |
            (w - 0x2020202020202020) |
            ((w ^ 0x2222222222222222) - 0x0101010101010101) |
            ((w ^ 0x5C5C5C5C5C5C5C5C) - 0x0101010101010101)) &
        _tops;
  }

  /// The text with its first character at [a], after the quote.
  ///
  /// A text of 1 to 7 bytes (a status, a tag) comes again and again: its
  /// `String` is kept, and no new one is made.
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  String textAt(int a) {
    int w = wordAt(a);
    int s = _special(w);
    if (s == 0) return _longAt(a, a + 8);
    int bits = s.trailingZeroBitCount - 7;
    if ((w >>> bits) & 0xff != 0x22) return _otherAt(a);
    int end = a + (bits >> 3);
    to = end + 1;
    // the bytes of the text only: no byte of it is 0
    w &= (1 << bits) - 1;
    // the top 10 bits: a place in the tables
    int slot = (w * 0x9E3779B97F4A7C15) >>> 54;
    if (_words[slot] == w) return _texts[slot];
    return _keepText(slot, w, a, end);
  }

  final Int64List _words = _allWords;
  final List<String> _texts = _allTexts;

  /// the bytes of the kept texts, and the texts
  static final Int64List _allWords = Int64List(1024);
  static final List<String> _allTexts = List<String>.filled(1024, '');

  @pragma('vm:never-inline')
  String _keepText(int slot, int w, int a, int end) {
    String text = String.fromCharCodes(_b, a - _base, end - _base);
    _words[slot] = w;
    return _texts[slot] = text;
  }

  /// [textAt] when the bytes before [from] are plain.
  @pragma('vm:prefer-inline')
  String _longAt(int a, int from) {
    while (true) {
      int s = _special(wordAt(from));
      if (s != 0) {
        from += s.trailingZeroBitCount >> 3;
        break;
      }
      from += 8;
    }
    if (byteAt(from) != 0x22) return _otherAt(a);
    to = from + 1;
    return String.fromCharCodes(_b, a - _base, from - _base);
  }

  /// [textAt] for a text with an escape or a byte that is not ASCII.
  @pragma('vm:never-inline')
  String _otherAt(int a) {
    _p = a - _base;
    String text = _otherText(_p);
    to = here;
    return text;
  }

  /// The first quote, backslash or control character from [p]. It passes a
  /// byte that is not ASCII: no byte changes the result of the next one here.
  int _stop(int p) {
    while (true) {
      int w = wordAt(_base + p);
      int x = w & ~_tops;
      int s =
          ~(((x | _tops) - 0x2020202020202020) &
              (((x ^ 0x2222222222222222) | _tops) - 0x0101010101010101) &
              (((x ^ 0x5C5C5C5C5C5C5C5C) | _tops) - 0x0101010101010101)) &
          ~w &
          _tops;
      if (s != 0) return p + (s.trailingZeroBitCount >> 3);
      p += 8;
    }
  }

  /// Room for the UTF-16 of one text. It is free again when the `String` is
  /// made, so all readers use one.
  static NativeBuffer? _units;

  /// The address of room for [count] units.
  static int _unitsFor(int count) {
    NativeBuffer? units = _units;
    if (units == null || units.bytes.length < count * 2) {
      units = _units = NativeBuffer(count < 2048 ? 4096 : count * 2);
    }
    return units.address;
  }

  /// [_otherText] with the native library. Null when it can not take it.
  String? _nativeText(int p) {
    if (!NativeJson.isHere) return null;
    int units = _unitsFor(_n);
    int result = NativeJson.unescape(_base + p, _n - p, units);
    if (result == 0) return null;
    int length = result & 0x7FFFFFFF;
    String? text = result & 0x80000000 != 0
        ? String.fromCharCodes(_units!.bytes, 0, length)
        : DoxUtf8.fromUnits(units, length);
    if (text != null) _p = p + (result >>> 32);
    return text;
  }

  /// [_otherText] for a reader of a [source] text.
  String _sourceText(String source, int p) {
    int end = _stopNative(p);
    if (_b[end] == 0x22) {
      _p = end + 1;
      return source.substring(p, end);
    }
    int units = _unitsFor(_n);
    int to = units;
    int from = p;
    while (true) {
      DoxUtf8.copyUnits(source, from, end, to);
      to += (end - from) * 2;
      int c = _b[end];
      if (c == 0x22) break;
      if (c != 0x5c) giveUp();
      from = end + 2;
      int unit = switch (_b[end + 1]) {
        int c && (0x22 || 0x5c || 0x2f) => c,
        0x62 => 0x08,
        0x66 => 0x0c,
        0x6e => 0x0a,
        0x72 => 0x0d,
        0x74 => 0x09,
        0x75 => _hex4(from),
        _ => giveUp(),
      };
      if (_b[end + 1] == 0x75) from += 4;
      Pointer<Uint16>.fromAddress(to).value = unit;
      to += 2;
      end = _stopNative(from);
    }
    _p = end + 1;
    return DoxUtf8.fromUnits(units, (to - units) >> 1) ??
        String.fromCharCodes(
          Pointer<Uint16>.fromAddress(units).asTypedList((to - units) >> 1),
        );
  }

  /// [_stop] with the native library, when it is there
  @pragma('vm:prefer-inline')
  int _stopNative(int p) => NativeJson.isHere
      ? p + NativeJson.plainBytes(_base + p, _n - p)
      : _stop(p);

  String _otherText(int p) {
    if (_source case String source) return _sourceText(source, p);
    if (_nativeText(p) case String text) return text;
    int end = _stop(p);
    // the decoder of the SDK takes a BOM at the start away: not in a text
    if (_b[p] == 0xef) return _slowText();
    if (_b[end] == 0x22) {
      _p = end + 1;
      return DoxUtf8.decode(Uint8List.sublistView(_b, p, end));
    }
    // the text with no escapes is never longer: it goes after the body
    int start = _n + _zeros;
    int o = start;
    int from = p;
    while (true) {
      for (int i = from; i < end; i += 8) {
        Pointer<Int64>.fromAddress(_base + o + i - from).value = wordAt(
          _base + i,
        );
      }
      o += end - from;
      if (_b[end] == 0x22) break;
      if (_b[end] != 0x5c) giveUp();
      int c = _b[end + 1];
      from = end + 2;
      switch (c) {
        case 0x22 || 0x5c || 0x2f:
          _b[o++] = c;
        case 0x62:
          _b[o++] = 0x08;
        case 0x66:
          _b[o++] = 0x0c;
        case 0x6e:
          _b[o++] = 0x0a;
        case 0x72:
          _b[o++] = 0x0d;
        case 0x74:
          _b[o++] = 0x09;
        case 0x75:
          int u = _hex4(from);
          from += 4;
          if (u < 0x80) {
            _b[o++] = u;
          } else if (u < 0x800) {
            _b[o++] = 0xc0 | (u >> 6);
            _b[o++] = 0x80 | (u & 0x3f);
          } else if ((u >= 0xd800 && u < 0xe000) || u == 0xfeff) {
            // half of a pair, or a BOM: the SDK knows the rules
            return _slowText();
          } else {
            _b[o++] = 0xe0 | (u >> 12);
            _b[o++] = 0x80 | ((u >> 6) & 0x3f);
            _b[o++] = 0x80 | (u & 0x3f);
          }
        default:
          giveUp();
      }
      end = _stop(from);
    }
    _p = end + 1;
    int all = 0;
    for (int i = start; i < o; i++) {
      all |= _b[i];
    }
    return all < 0x80
        ? String.fromCharCodes(_b, start, o)
        : DoxUtf8.decode(Uint8List.sublistView(_b, start, o));
  }

  int _hex4(int p) {
    int value = 0;
    for (int i = p; i < p + 4; i++) {
      int c = _b[i];
      int digit = c - 0x30;
      if (digit < 0 || digit > 9) {
        digit = (c | 0x20) - 0x57;
        if (digit < 10 || digit > 15) giveUp();
      }
      value = value << 4 | digit;
    }
    return value;
  }

  /// The list of texts with its `[` at [a]. [to] is 0 when it is not a list
  /// or when an item is null, empty or not a text.
  List<String> textsAt(int a) {
    // most lists are short: a new list has no room, and grows item by item
    List<String> list = <String>['', '', '', ''];
    int count = 0;
    bool more = byteAt(a) == 0x5b;
    if (!more) {
      to = 0;
      return list;
    }
    a = spaceAt(a + 1);
    if (byteAt(a) != 0x5d) {
      while (more) {
        if (byteAt(a) != 0x22 || byteAt(a + 1) == 0x22) {
          to = 0;
          return list;
        }
        String text = textAt(a + 1);
        if (count < 4) {
          list[count] = text;
        } else {
          list.add(text);
        }
        count++;
        a = spaceAt(to);
        more = byteAt(a) == 0x2c;
        if (more) a = spaceAt(a + 1);
      }
      if (byteAt(a) != 0x5d) giveUp();
    }
    if (count < 4) list.length = count;
    to = a + 1;
    return list;
  }
}
