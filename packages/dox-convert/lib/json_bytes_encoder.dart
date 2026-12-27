/// An object as the UTF-8 bytes of its JSON.
///
/// Only for the Dox packages: the API can change in each version.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_annotation/dox_annotation.dart';
import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_convert/native_buffer.dart';
import 'package:dox_convert/json_block_writer.dart';
import 'package:dox_convert/src/json_double.dart';
import 'package:dox_convert/src/json_shape.dart';
import 'package:dox_convert/src/native_text.dart';

/// The error for a value with so many lists, maps and objects in each other
/// that the stack has no room for them.
class JsonTooDeepError extends JsonUnsupportedObjectError {
  JsonTooDeepError(super.unsupportedObject, {super.cause});

  /// The error for [value] when the stack had no room, else null. An encoder
  /// puts the [error] of an object into one for each object around it.
  static JsonTooDeepError? of(Object? value, Error error) {
    Object? cause = error;
    while (cause is JsonUnsupportedObjectError) {
      value = cause.unsupportedObject;
      cause = cause.cause;
    }
    return cause is StackOverflowError
        ? JsonTooDeepError(value, cause: cause)
        : null;
  }

  @override
  String toString() =>
      'Converting object to JSON failed: it is nested too deep: '
      '${Error.safeToString(unsupportedObject)}';
}

/// Encodes a value to JSON as UTF-8 bytes, in one pass, into one buffer.
///
/// It gives the same bytes and the same errors as `JsonUtf8Encoder`. That
/// encoder writes each byte through a bounds check into small chunks, then
/// joins the chunks. This one makes room once per value, writes numbers
/// with no `String` in between, and copies the result one time. It writes
/// plain text 8 bytes at a time, and it keeps the bytes of the keys it
/// wrote, because an app writes the same few keys again and again.
///
/// One encoder keeps its buffer between calls, so use one per isolate.
class JsonBytesEncoder implements JsonBlockWriter {
  JsonBytesEncoder(
    this._toEncodable, {
    JsonObjectWriter? Function(Object)? writerOf,
    this._useWritable = true,
    // ignore: prefer_initializing_formals
  }) : _writerOf = writerOf {
    _use(_startSize);
  }

  /// called for a value that is not a JSON value. It gets one chance to
  /// return one.
  final dynamic Function(dynamic object) _toEncodable;

  /// gives the writer of an object that is not a JSON value and not a
  /// [JsonWritable], or null. Such an object does not go to
  /// [_toEncodable].
  final JsonObjectWriter? Function(Object object)? _writerOf;

  /// False: a [JsonWritable] goes to [_toEncodable] too, as in the SDK.
  final bool _useWritable;

  /// the first size of the buffer
  static const int _startSize = 4096;

  /// A bigger buffer than this is dropped after the call, so one large
  /// body does not hold its memory for the life of the isolate.
  static const int _keepSize = 1 << 20;

  static const int _quote = 0x22;
  static const int _backslash = 0x5C;
  static const int _comma = 0x2C;
  static const int _colon = 0x3A;
  static const int _minus = 0x2D;
  static const int _zero = 0x30;

  /// The constructor sets the buffer, see [_use]. It is not `late`: every
  /// write would then check that it is set.
  Uint8List _buffer = Uint8List(0);

  /// The same memory as [_buffer], to write 8 bytes in one step.
  ByteData _data = ByteData(0);

  /// The address of [_buffer]. Where the room is made before, a write to an
  /// address needs no bounds check.
  int _base = 0;

  /// the last position with the slack of a [JsonBlockWriter] after it
  int _last = 0;
  int _length = 0;

  /// Takes a new buffer of [size] bytes.
  void _use(int size) {
    NativeBuffer memory = NativeBuffer(size);
    _base = memory.address;
    _buffer = memory.bytes;
    _data = ByteData.sublistView(_buffer);
    _last = size - JsonBlockWriter.slack;
  }

  @pragma('vm:prefer-inline')
  static void _put8(int address, int bytes) {
    Pointer<Int64>.fromAddress(address).value = bytes;
  }

  @pragma('vm:prefer-inline')
  static void _put4(int address, int bytes) {
    Pointer<Uint32>.fromAddress(address).value = bytes;
  }

  @pragma('vm:prefer-inline')
  static void _put2(int address, int bytes) {
    Pointer<Uint16>.fromAddress(address).value = bytes;
  }

  @pragma('vm:prefer-inline')
  static int _get4(int address) => Pointer<Uint32>.fromAddress(address).value;

  /// The key cache has this many places. A key goes to the place of its
  /// hash code, so two keys with the same place take it from each other.
  /// With 1024 places that is rare for the keys of one app.
  static const int _cacheSize = 1024;

  /// the longest `"key":` the cache keeps, in bytes: 4 words of 8 bytes
  static const int _cacheBytes = 32;

  /// the longest key the cache keeps: [_cacheBytes] less 2 quotes and
  /// the colon
  static const int _cacheKeyLength = _cacheBytes - 3;

  /// the key that was last written at each place
  final List<String?> _cachedKeys = List<String?>.filled(_cacheSize, null);

  /// the bytes `"key":` of each cached key, as 4 words of 8 bytes
  final Int64List _cachedWords = Int64List(_cacheSize * 4);

  /// how many of those bytes are used
  final Uint8List _cachedLengths = Uint8List(_cacheSize);

  /// true while [convert] runs. A `toJson()` that encodes JSON itself
  /// must not write into the same buffer.
  bool _busy = false;

  /// the lists, maps and objects that are open now, to find a cycle
  List<Object?> _open = List<Object?>.filled(16, null);
  int _level = 0;

  /// [value] as JSON bytes.
  ///
  /// Throws a `JsonUnsupportedObjectError` for a value that is not a JSON
  /// value, and a `JsonCyclicError` for a value that holds itself.
  Uint8List convert(Object? value) {
    if (_busy || _lent != null) return _fresh().convert(value);
    return Uint8List.fromList(_encode(value));
  }

  /// [value] as JSON bytes, with no copy: the result is a part of the
  /// buffer of this encoder. The buffer is then lent to the caller.
  ///
  /// While the buffer is lent, every other call of this encoder writes
  /// into a new buffer, so it can not change the lent bytes. Give the
  /// buffer back with [giveBack] when the bytes are copied. A buffer that
  /// is never given back only makes the next calls slower.
  Uint8List convertView(Object? value) {
    if (_busy || _lent != null) return _fresh().convert(value);
    Uint8List view = _encode(value);
    _lent = view;
    return view;
  }

  /// [value] as JSON text, with the errors of `JsonEncoder`.
  String convertText(Object? value) {
    if (_busy || _lent != null) return _fresh().convertText(value);
    _isText = true;
    try {
      _encode(value);
      return _text();
    } finally {
      _isText = false;
      _dropLarge();
      _log = 0;
      _logBits = 0;
      if (_logged.bytes.length > _keepSize) _logged = NativeBuffer(_startSize);
    }
  }

  /// true in [convertText]
  bool _isText = false;

  /// Only for [convertText]: text that is not plain ASCII goes here as UTF-16,
  /// with its escapes, and not into the buffer. So the result is made with no
  /// UTF-8 in between. Each entry has its place in the buffer and its count
  /// of units, 4 bytes each, and then the units.
  late NativeBuffer _logged = NativeBuffer(_startSize);

  /// the used bytes of [_logged]
  int _log = 0;

  /// all units of [_logged] in one number: under 0x100, the text is Latin-1
  int _logBits = 0;

  /// Makes room for [count] more bytes in [_logged].
  void _reserveLog(int count) {
    int size = _logged.bytes.length;
    if (_log + count <= size) return;
    while (size < _log + count) {
      size *= 2;
    }
    NativeBuffer old = _logged;
    _logged = NativeBuffer(size);
    _logged.bytes.setRange(0, _log, old.bytes);
  }

  /// Puts [text] from [i] on into [_logged].
  void _logText(String text, int i) {
    int count = text.length;
    while (i < count) {
      int end = NativeJson.isHere ? _copyPart(text, i) : count;
      // 6 units for a unit at most
      _reserveLog(8 + (end - i) * 12);
      int entry = _logged.address + _log;
      int result = NativeJson.isHere
          ? NativeJson.escapeUnits(_units.address, end - i, entry + 8)
          : _escapeUnits(text, i, entry + 8);
      int units = result & 0xFFFFFFFF;
      _put4(entry, _length);
      _put4(entry + 4, units);
      _logBits |= result >>> 32;
      _log += 8 + units * 2;
      i = end;
    }
  }

  /// `NativeJson.escapeUnits` for [text] from [i] on, with no library.
  int _escapeUnits(String text, int i, int to) {
    int count = text.length;
    int start = to;
    int bits = 0;
    for (; i < count; i++) {
      int char = text.codeUnitAt(i);
      bits |= char;
      if (char >= 0x20 && char != _quote && char != _backslash) {
        if (char & 0xF800 != 0xD800) {
          _put2(to, char);
          to += 2;
          continue;
        }
        int next = char < 0xDC00 && i + 1 < count ? text.codeUnitAt(i + 1) : 0;
        if (next & 0xFC00 == 0xDC00) {
          _put4(to, char | next << 16);
          to += 4;
          i++;
          continue;
        }
      }
      // the escape goes into the buffer and out of it again
      int at = _length;
      _writeEscaped(text, i, i + 1);
      for (int k = at; k < _length; k++, to += 2) {
        _put2(to, _buffer[k]);
      }
      _length = at;
    }
    return bits << 32 | (to - start) >> 1;
  }

  /// The text of the buffer, which is ASCII when [_logged] has entries, with
  /// the entries in their places.
  String _text() {
    if (_log == 0) {
      return DoxUtf8.decode(Uint8List.sublistView(_buffer, 0, _length));
    }
    // the copies below read and write whole words
    room(_length);
    int end = _log;
    int start = (end + 7) & ~7;
    _reserveLog(24 + (_length + end) * 2);
    int entry = _logged.address;
    int out = entry + start;
    end += entry;
    bool wide = _logBits > 0xFF;
    int to = out;
    int from = 0;
    while (entry < end) {
      int place = _get4(entry);
      int units = _get4(entry + 4);
      entry += 8;
      to = _putAscii(from, place, to, wide);
      from = place;
      if (!wide) {
        for (int i = 0; i < units; i += 4) {
          int w = Pointer<Int64>.fromAddress(entry + i * 2).value;
          w = (w | w >>> 8) & 0x0000FFFF0000FFFF;
          _put4(to + i, w | w >>> 16);
        }
        to += units;
      } else if (units < 64) {
        for (int i = 0; i < units * 2; i += 8) {
          _put8(to + i, Pointer<Int64>.fromAddress(entry + i).value);
        }
        to += units * 2;
      } else {
        int at = to - _logged.address;
        _logged.bytes.setRange(
          at,
          at + units * 2,
          _logged.bytes,
          entry - _logged.address,
        );
        to += units * 2;
      }
      entry += units * 2;
    }
    to = _putAscii(from, _length, to, wide);
    if (wide) {
      String? text = DoxUtf8.fromUnits(out, (to - out) >> 1);
      if (text != null) return text;
    }
    Uint8List bytes = Uint8List.sublistView(
      _logged.bytes,
      start,
      start + to - out,
    );
    return String.fromCharCodes(wide ? Uint16List.sublistView(bytes) : bytes);
  }

  /// Copies the ASCII bytes of the buffer from [from] to [end] to the address
  /// [to], with 2 bytes for each when [wide]. Gives the address after them.
  @pragma('vm:prefer-inline')
  int _putAscii(int from, int end, int to, bool wide) {
    for (int i = from; i < end; i += 8, to += wide ? 16 : 8) {
      int w = Pointer<Int64>.fromAddress(_base + i).value;
      if (wide) {
        _put8(to, _spread(w & 0xFFFFFFFF));
        _put8(to + 8, _spread(w >>> 32));
      } else {
        _put8(to, w);
      }
    }
    // the last word can hold bytes from after [end]
    int more = -(end - from) & 7;
    return to - (wide ? more * 2 : more);
  }

  /// 4 bytes as 4 units
  @pragma('vm:prefer-inline')
  static int _spread(int w) {
    w = (w | w << 16) & 0x0000FFFF0000FFFF;
    return (w | w << 8) & 0x00FF00FF00FF00FF;
  }

  /// Gives back the buffer that [convertView] lent with [view]. Another
  /// list (eg. a copy) does nothing.
  void giveBack(List<int> view) {
    if (identical(view, _lent)) _lent = null;
  }

  /// the result of [convertView] that is lent now, or null
  Uint8List? _lent;

  /// true inside a call: a `toJson()` runs
  bool get isBusy => _busy;

  /// true while a result of [convertView] is lent
  bool get isLent => _lent != null;

  /// A new encoder with the same settings, for a call from inside a call.
  JsonBytesEncoder _fresh() {
    return JsonBytesEncoder(
      _toEncodable,
      writerOf: _writerOf,
      useWritable: _useWritable,
    );
  }

  /// Writes [value] into the buffer and gives the written part of it.
  Uint8List _encode(Object? value) {
    _busy = true;
    _length = 0;
    try {
      _writeObject(value);
      return Uint8List.sublistView(_buffer, 0, _length);
    } on Error catch (error) {
      // a count of the levels would cost time for each value
      JsonTooDeepError? deep = JsonTooDeepError.of(value, error);
      if (deep == null) rethrow;
      // the stack can end in the middle of a write
      _use(_startSize);
      _length = 0;
      throw deep;
    } finally {
      _busy = false;
      // an error left them open
      if (_level > 0) {
        _open.fillRange(0, _level, null);
        _level = 0;
      }
      if (!_isText) _dropLarge();
    }
  }

  /// A result that is a part of the large buffer keeps it until it is not used
  /// any more.
  void _dropLarge() {
    if (_buffer.length > _keepSize) _use(_startSize);
  }

  /// Makes room for [count] more bytes. It is called for each write, so
  /// the check is inlined and the rare growth is not.
  @pragma('vm:prefer-inline')
  void _reserve(int count) {
    if (_length + count > _buffer.length) _grow(_length + count);
  }

  @pragma('vm:never-inline')
  void _grow(int needed) {
    int size = _buffer.length * 2;
    while (size < needed) {
      size *= 2;
    }
    Uint8List old = _buffer;
    _use(size);
    _buffer.setRange(0, _length, old);
  }

  /// Opens [object], or throws when it is open already.
  void _enter(Object object) {
    List<Object?> open = _open;
    int level = _level;
    for (int i = 0; i < level; i++) {
      if (identical(object, open[i])) throw JsonCyclicError(object);
    }
    if (level == open.length) {
      open = _open = List<Object?>.filled(level * 2, null)
        ..setRange(0, level, open);
    }
    open[level] = object;
    _level = level + 1;
  }

  @pragma('vm:prefer-inline')
  void _leave() => _open[--_level] = null;

  void _writeObject(Object? object) => _write(object, _shapes.root);

  /// Writes any value. [owner] is the key of the map that it belongs to.
  @pragma('vm:prefer-inline')
  void _write(Object? object, JsonShape owner) {
    if (object is String) {
      int at = _length;
      room(at);
      _put8(_base + at, _quote);
      // putText() makes the room for the quote
      at = putText(at + 1, object);
      _put8(_base + at, _quote);
      _length = at + 1;
    } else if (object is int) {
      room(_length);
      _length = putInt(_length, object);
    } else if (!_writeJsonValue(object, owner)) {
      _writeCustom(object!);
    }
  }

  /// what was written before an error: the text for [convertText], as in the
  /// errors of `JsonEncoder`, and null for bytes, as in `JsonUtf8Encoder`
  String? get _partial => _isText ? _text() : null;

  /// Writes a value that is not a JSON value: it goes to [_toEncodable].
  void _writeCustom(Object object) {
    _enter(object);
    try {
      if (object is JsonWritable && _useWritable) {
        // the object writes its fields itself: no map is made
        object.writeJson(this);
      } else if (_writerOf?.call(object) case JsonObjectWriter writer) {
        writer.writeObject(object, this);
      } else {
        dynamic custom = _toEncodable(object);
        if (!_writeJsonValue(custom, _shapes.root)) {
          throw JsonUnsupportedObjectError(object, partialResult: _partial);
        }
      }
      _leave();
    } catch (error) {
      throw JsonUnsupportedObjectError(
        object,
        cause: error,
        partialResult: _partial,
      );
    }
  }

  @override
  void startObject() {
    _reserve(1);
    _buffer[_length++] = 0x7B;
  }

  /// A comma goes before each key but the first. The byte before the
  /// first key is the `{` of [startObject]: no value ends with that byte.
  @override
  void key(String key) {
    bool comma = _length > 0 && _buffer[_length - 1] != 0x7B;
    if (key.length <= _cacheKeyLength) {
      _writeCachedKey(key, key.hashCode & (_cacheSize - 1), comma);
      return;
    }
    _reserve(1);
    if (comma) _buffer[_length++] = _comma;
    _writeKey(key);
  }

  @override
  void endObject() {
    _reserve(1);
    _buffer[_length++] = 0x7D;
  }

  @override
  void string(String? value) {
    if (value == null) {
      _writeAscii('null');
    } else {
      _writeString(value);
    }
  }

  @override
  void integer(int? value) {
    if (value == null) {
      _writeAscii('null');
    } else {
      _writeInt(value);
    }
  }

  /// The same text as `toIso8601String()`, with no `String` in between:
  /// `2024-05-17T03:04:05.006Z`. The 3 digits of the microseconds are
  /// there only when they are not 0, and the `Z` only for a UTC time.
  @override
  void dateTime(DateTime? value) {
    if (value == null) {
      _writeAscii('null');
      return;
    }
    int year = value.year;
    if (year < 0 || year > 9999) {
      // a sign or 6 digits: rare, so the SDK makes the text
      _writeString(value.toIso8601String());
      return;
    }
    // the longest text: 2 quotes, 26 characters and the Z
    _reserve(29);
    Uint8List buffer = _buffer;
    int at = _length;
    buffer[at++] = _quote;
    buffer[at++] = _zero + year ~/ 1000;
    buffer[at++] = _zero + year ~/ 100 % 10;
    buffer[at++] = _zero + year ~/ 10 % 10;
    buffer[at++] = _zero + year % 10;
    buffer[at++] = _minus;
    int part = value.month;
    buffer[at++] = _zero + part ~/ 10;
    buffer[at++] = _zero + part % 10;
    buffer[at++] = _minus;
    part = value.day;
    buffer[at++] = _zero + part ~/ 10;
    buffer[at++] = _zero + part % 10;
    buffer[at++] = 0x54; // T
    part = value.hour;
    buffer[at++] = _zero + part ~/ 10;
    buffer[at++] = _zero + part % 10;
    buffer[at++] = _colon;
    part = value.minute;
    buffer[at++] = _zero + part ~/ 10;
    buffer[at++] = _zero + part % 10;
    buffer[at++] = _colon;
    part = value.second;
    buffer[at++] = _zero + part ~/ 10;
    buffer[at++] = _zero + part % 10;
    buffer[at++] = 0x2E; // .
    part = value.millisecond;
    buffer[at++] = _zero + part ~/ 100;
    buffer[at++] = _zero + part ~/ 10 % 10;
    buffer[at++] = _zero + part % 10;
    part = value.microsecond;
    if (part != 0) {
      buffer[at++] = _zero + part ~/ 100;
      buffer[at++] = _zero + part ~/ 10 % 10;
      buffer[at++] = _zero + part % 10;
    }
    if (value.isUtc) buffer[at++] = 0x5A; // Z
    buffer[at++] = _quote;
    _length = at;
  }

  @override
  void boolean(bool? value) {
    run(switch (value) {
      true => _true,
      false => _false,
      null => _null,
    });
  }

  static final JsonRun _true = JsonRun('true');
  static final JsonRun _false = JsonRun('false');
  static final JsonRun _null = JsonRun('null');

  @override
  void value(Object? value) => _writeObject(value);

  /// Writes whole words: the bytes after the run are written over by the
  /// next write.
  /// Most runs are a key with its comma: 1 or 2 words, with no loop.
  @pragma('vm:prefer-inline')
  // the room for every write below is made at the start of this method
  @pragma('vm:unsafe:no-bounds-checks')
  @override
  void run(JsonRun run) {
    Int64List words = run.words;
    int count = words.length;
    _reserve(count * 8);
    ByteData data = _data;
    int at = _length;
    data.setInt64(at, words[0], Endian.little);
    if (count > 1) {
      data.setInt64(at + 8, words[1], Endian.little);
      for (int i = 2; i < count; i++) {
        data.setInt64(at + i * 8, words[i], Endian.little);
      }
    }
    _length = at + run.length;
  }

  /// Writes one byte. The slack must have room for 8.
  @pragma('vm:prefer-inline')
  void _byte(int byte) => _put8(_base + _length++, byte);

  /// Writes a number, a `String`, a `bool`, `null`, a `List` or a `Map`.
  /// Returns false for any other value, and for a map with a key that is
  /// not a `String`.
  @pragma('vm:never-inline')
  bool _writeJsonValue(Object? object, JsonShape owner) {
    if (object is bool) {
      room(_length);
      _put8(_base + _length, object ? 0x65757274 : 0x65736c6166);
      _length += object ? 4 : 5;
      return true;
    }
    if (object == null) {
      room(_length);
      _put8(_base + _length, 0x6c6c756e);
      _length += 4;
      return true;
    }
    if (object is Map) {
      _enter(object);
      bool done = _writeMap(object, owner);
      _leave();
      return done;
    }
    if (object is List) {
      _enter(object);
      _writeList(object, owner);
      _leave();
      return true;
    }
    if (object is double) {
      if (!object.isFinite) return false;
      _writeDouble(object);
      return true;
    }
    if (object is String) {
      _writeString(object);
      return true;
    }
    if (object is int) {
      _writeInt(object);
      return true;
    }
    return false;
  }

  void _writeList(List<Object?> list, JsonShape owner) {
    room(_length);
    _byte(0x5B);
    int i = 0;
    // the length is read again each time: a `toJson()` can change the list
    for (; i < list.length; i++) {
      _write(list[i], owner);
      room(_length);
      _byte(_comma);
    }
    // the `]` goes over the last comma
    if (i > 0) _length--;
    _byte(0x5D);
  }

  /// the shapes of the maps that this isolate writes
  static final JsonShapes _allShapes = JsonShapes();
  final JsonShapes _shapes = _allShapes;

  /// The map that is written now: its keys up to the last one, the key that
  /// most likely comes next, and the key that the map belongs to.
  JsonShape _shape = JsonShapes.off;
  JsonShape? _guess;
  JsonShape _owner = JsonShapes.off;

  /// true after a key that is not a `String`
  bool _badKey = false;

  /// one closure for all maps
  late final void Function(Object? key, Object? value) _entry = _writeEntry;

  /// Returns false when a key is not a `String`.
  ///
  /// `forEach` is the fastest way through a map: it took 4.4 us where two
  /// iterators took 10.7 us (40 maps of 10 entries). It can not stop early,
  /// so after a bad key the other entries are skipped. The part of the
  /// map that is already in the buffer is then taken out again: the caller
  /// writes what `toEncodable` gives for the map in its place.
  bool _writeMap(Map<Object?, Object?> map, JsonShape owner) {
    int start = _length;
    int log = _log;
    room(start);
    _byte(0x7B);
    _shape = _shapes.root;
    _guess = owner.inner;
    _owner = owner;
    _badKey = false;
    if (_useWritable) {
      map.forEach(_entry);
    } else {
      _forEachStrict(map);
    }
    // the map that this one is in had no bad key: after one, it writes nothing
    bool bad = _badKey;
    _badKey = false;
    if (bad) {
      _length = start;
      _log = log;
      return false;
    }
    // each entry has a comma after it. The `}` goes over the last one.
    if (_length > start + 1) _length--;
    _byte(0x7D);
    return true;
  }

  /// The SDK looks at all keys before the first value. So when a value fails
  /// and a later key is bad, the bad key counts and not the value.
  void _forEachStrict(Map<Object?, Object?> map) {
    int level = _level;
    try {
      map.forEach(_entry);
    } catch (_) {
      if (map.keys.every(_isString)) rethrow;
      _open.fillRange(level, _level, null);
      _level = level;
      _badKey = true;
    }
  }

  static bool _isString(Object? key) => key is String;

  /// Writes `"key":value,`. The maps in [value] use the fields of the map
  /// too, so they are set again after it.
  void _writeEntry(Object? key, Object? value) {
    JsonShape? shape = _guess;
    if (shape == null || !identical(shape.key, key)) {
      if (_badKey) return;
      if (key is! String) {
        _badKey = true;
        // each entry after it then comes to the check above
        _guess = null;
        return;
      }
      shape = _otherKey(key);
    }
    int size = shape.size;
    if (size != 0) {
      room(_length);
      int to = _base + _length;
      _put8(to, shape.word0);
      if (size > 8) {
        _put8(to + 8, shape.word1);
        if (size > 16) {
          _put8(to + 16, shape.word2);
          _put8(to + 24, shape.word3);
        }
      }
      _length += size;
    } else {
      _writeKey(key as String);
    }
    _write(value, shape.count == 0 ? _shapes.root : shape);
    _shape = shape;
    _guess = shape.next;
    room(_length);
    _byte(_comma);
  }

  /// The shape with [key] after the last one, or [JsonShapes.off].
  @pragma('vm:never-inline')
  JsonShape _otherKey(String key) {
    // the same key in another `String`, for example from `jsonDecode`
    JsonShape? guess = _guess;
    if (guess != null && guess.key == key) {
      guess.key = key;
      return guess;
    }
    JsonShape at = _shape;
    JsonShape? next = _shapes.after(at, key);
    if (next == null) return JsonShapes.off;
    next.key = key;
    if (at.count == 0) _owner.inner = next;
    return next;
  }

  /// Writes a key that is in no shape, or not in its words.
  @pragma('vm:never-inline')
  void _writeKey(String key) {
    if (key.length <= _cacheKeyLength) {
      // a map has the hash code of its keys already, so this is a read
      _writeCachedKey(key, key.hashCode & (_cacheSize - 1), false);
      return;
    }
    _writeString(key);
    _reserve(1);
    _buffer[_length++] = _colon;
  }

  /// Writes `"key":` with the place [slot] of the key cache, after a comma
  /// when [comma] is true.
  ///
  /// An app writes the same few keys again and again (the fields of its
  /// rows and models). So when [key] is the key that was last written
  /// with this place, its bytes are in the cache, and they are written
  /// again 8 at a time with no look at the characters. This made a list
  /// of 40 rows 10% faster to encode.
  void _writeCachedKey(String key, int slot, bool comma) {
    // room for a comma and the 4 words of a cached key
    _reserve(1 + _cacheBytes);
    if (comma) _buffer[_length++] = _comma;
    String? cached = _cachedKeys[slot];
    int word = slot * 4;
    if (identical(cached, key) || (cached != null && cached == key)) {
      int count = _cachedLengths[slot];
      ByteData data = _data;
      int at = _length;
      // a whole word is written each time. The bytes after the key are
      // not part of the result: the next write goes over them.
      data.setUint64(at, _cachedWords[word], Endian.little);
      if (count > 8) {
        data.setUint64(at + 8, _cachedWords[word + 1], Endian.little);
        if (count > 16) {
          data.setUint64(at + 16, _cachedWords[word + 2], Endian.little);
          if (count > 24) {
            data.setUint64(at + 24, _cachedWords[word + 3], Endian.little);
          }
        }
      }
      _length = at + count;
      return;
    }
    int from = _length;
    _writeString(key);
    // room for the colon, and to read 4 whole words from the key start
    _reserve(1 + _cacheBytes);
    _buffer[_length++] = _colon;
    int count = _length - from;
    // 3 bytes more than the key has characters: 2 quotes and the colon.
    // So each character took 1 byte: plain ASCII with no escape.
    if (count <= _cacheBytes && count == key.length + 3) {
      ByteData data = _data;
      _cachedWords[word] = data.getUint64(from, Endian.little);
      _cachedWords[word + 1] = data.getUint64(from + 8, Endian.little);
      _cachedWords[word + 2] = data.getUint64(from + 16, Endian.little);
      _cachedWords[word + 3] = data.getUint64(from + 24, Endian.little);
      _cachedLengths[slot] = count;
      _cachedKeys[slot] = key;
    } else {
      _cachedKeys[slot] = null;
    }
  }

  /// Writes [text], which has only ASCII characters and needs no escape.
  void _writeAscii(String text) {
    int count = text.length;
    _reserve(count);
    Uint8List buffer = _buffer;
    int at = _length;
    for (int i = 0; i < count; i++) {
      buffer[at++] = text.codeUnitAt(i);
    }
    _length = at;
  }

  /// Writes the digits of [value], with no `String` in between.
  void _writeInt(int value) {
    _reserve(20);
    _length = putInt(_length, value);
  }

  /// Most numbers are under 1000000: one or two reads of the tables, no loop
  /// and no branch on the count of digits.
  @override
  @pragma('vm:prefer-inline')
  // the two numbers under 1000 are places of the tables
  @pragma('vm:unsafe:no-bounds-checks')
  int putInt(int at, int value) {
    if (value < 0 || value >= 1000000) return _putLongInt(at, value);
    if (value >= 1000) {
      int high = value ~/ 1000;
      int digits = _short[high];
      _put4(_base + at, digits);
      at += digits >> 24;
      _put4(_base + at, _three[value - high * 1000]);
      return at + 3;
    }
    int digits = _short[value];
    _put4(_base + at, digits);
    return at + (digits >> 24);
  }

  @pragma('vm:never-inline')
  int _putLongInt(int at, int value) {
    _length = at;
    _writeLongInt(value);
    return _length;
  }

  /// The text of 0 to 999 as bytes, the first digit in the lowest byte.
  /// The top byte is the count of digits: it is written too, and the next
  /// write goes over it. In a field: a read of a static checks first that
  /// it is set.
  final Uint32List _short = _shortTable;

  /// like [_short], with zeros in front: always 3 digits
  final Uint32List _three = _threeTable;

  static final Uint32List _shortTable = _table(1);
  static final Uint32List _threeTable = _table(3);

  static Uint32List _table(int width) {
    Uint32List table = Uint32List(1000);
    for (int i = 0; i < 1000; i++) {
      String text = '$i'.padLeft(width, '0');
      int word = text.length << 24;
      for (int k = 0; k < text.length; k++) {
        word |= text.codeUnitAt(k) << (8 * k);
      }
      table[i] = word;
    }
    return table;
  }

  /// Writes a negative number, or one of 1000000 or more. It writes two
  /// digits in each step, from [_pairs].
  @pragma('vm:never-inline')
  // the room for every write below is made at the start of this method
  @pragma('vm:unsafe:no-bounds-checks')
  void _writeLongInt(int value) {
    if (value < 0) {
      // the lowest int has no positive twin
      if (value == -value) {
        _writeAscii(value.toString());
        return;
      }
      _reserve(20);
      _buffer[_length++] = _minus;
      value = -value;
    } else {
      _reserve(19);
    }
    Uint8List buffer = _buffer;
    if (value < 10) {
      buffer[_length++] = _zero + value;
      return;
    }
    int at = _length + _digits(value);
    _length = at;
    Uint8List pairs = _pairs;
    while (value >= 100) {
      int next = value ~/ 100;
      int pair = (value - next * 100) * 2;
      buffer[--at] = pairs[pair + 1];
      buffer[--at] = pairs[pair];
      value = next;
    }
    if (value >= 10) {
      buffer[--at] = pairs[value * 2 + 1];
      buffer[--at] = pairs[value * 2];
    } else {
      buffer[--at] = _zero + value;
    }
  }

  /// the count of digits of [value], which is 10 or more
  static int _digits(int value) {
    if (value < 100) return 2;
    if (value < 1000) return 3;
    if (value < 10000) return 4;
    if (value < 100000) return 5;
    if (value < 1000000) return 6;
    int digits = 7;
    for (int rest = value ~/ 10000000; rest > 0; rest ~/= 10) {
      digits++;
    }
    return digits;
  }

  /// Writes [value], which is finite, with the text of `value.toString()`.
  @pragma('vm:unsafe:no-bounds-checks')
  void _writeDouble(double value) {
    room(_length);
    int at = _length;
    double size = value.abs();
    if (size < 1e11) {
      // At most 4 decimals: whole numbers, prices, rates. `n / 10000` is the
      // double nearest to that decimal, because both are exact. With at most
      // 15 digits, no other decimal of this length gives the same double, so
      // it is the shortest text when its zeros are off.
      int n = (size * 1e4 + 0.5).toInt();
      if (n / 1e4 == size) {
        if (value.isNegative) _put8(_base + at++, _minus);
        int whole = n ~/ 10000;
        int part = n - whole * 10000;
        at = putInt(at, whole);
        int high = part ~/ 10;
        int last = part - high * 10;
        _put8(
          _base + at,
          0x2E | (_three[high] & 0xFFFFFF) << 8 | (_zero + last) << 32,
        );
        int decimals = last != 0
            ? 4
            : part % 100 != 0
            ? 3
            : part % 1000 != 0
            ? 2
            : 1;
        _length = at + 1 + decimals;
        return;
      }
    }
    // the SDK writes very small and very large numbers with an exponent
    int whole = size >= 1e-6 && size < 9007199254740992.0 ? size.toInt() : -1;
    int part = 0;
    int decimals = 1;
    if (whole != size && whole >= 0) {
      whole = JsonDouble.shortest(size);
      part = JsonDouble.part;
      decimals = JsonDouble.decimals;
    }
    if (whole < 0) {
      _writeAscii(value.toString());
      return;
    }
    if (value.isNegative) _put8(_base + at++, _minus);
    at = putInt(at, whole);
    _put8(_base + at++, 0x2E);
    int end = at + decimals;
    _length = end;
    Uint8List buffer = _buffer;
    Uint8List pairs = _pairs;
    while (end - at >= 2) {
      int next = part ~/ 100;
      int pair = (part - next * 100) * 2;
      buffer[--end] = pairs[pair + 1];
      buffer[--end] = pairs[pair];
      part = next;
    }
    if (end > at) buffer[at] = _zero + part;
  }

  /// the two digits of 0 to 99: `00`, `01` ... `99`
  static final Uint8List _pairs = () {
    Uint8List pairs = Uint8List(200);
    for (int i = 0; i < 100; i++) {
      pairs[i * 2] = _zero + i ~/ 10;
      pairs[i * 2 + 1] = _zero + i % 10;
    }
    return pairs;
  }();

  /// Writes [text] in quotes.
  void _writeString(String text) {
    _reserve(1);
    _buffer[_length] = _quote;
    int at = putText(_length + 1, text);
    // putText() made the room for the quote
    _buffer[at] = _quote;
    _length = at + 1;
  }

  @override
  @pragma('vm:prefer-inline')
  int begin() {
    room(_length);
    return _length;
  }

  @override
  @pragma('vm:prefer-inline')
  void end(int at) => _length = at;

  @override
  @pragma('vm:prefer-inline')
  void room(int at) {
    if (at > _last) _growAt(at, 0);
  }

  /// Makes room for [count] bytes and the slack after [at].
  @pragma('vm:never-inline')
  void _growAt(int at, int count) {
    _length = at;
    _grow(at + count + JsonBlockWriter.slack);
  }

  @override
  @pragma('vm:prefer-inline')
  void word(int at, int bytes) => _put8(_base + at, bytes);

  /// Plain ASCII, the usual case, is written 8 characters at a time. There
  /// is no loop over the last characters, and none over a short text (a
  /// status, a tag): two reads overlap there.
  @override
  @pragma('vm:unsafe:no-bounds-checks')
  int putText(int at, String text) {
    int count = text.length;
    // the last word can go 8 bytes past the text: the slack has room
    if (at + count > _last) _growAt(at, count);
    int to = _base + at;
    if (count < 8) {
      int word = _shortWord(text, count);
      // the bytes with no character are tested as spaces
      if (word < 0 ||
          _needsEscape(word | (0x2020202020202020 << (count * 8)))) {
        return _putRest(at, text, 0);
      }
      _put8(to, word);
      return at + count;
    }
    if (count >= _longFrom && NativeJson.isHere) {
      if (at + count * 2 > _last) _growAt(at, count * 2);
      to = _base + at;
      if (DoxUtf8.asciiTo(text, to)) {
        int plain = NativeJson.plainBytes(to, count);
        return plain == count ? at + count : _putRest(at, text, plain);
      }
    }
    int last = count - 8;
    for (int i = 0; i < last; i += 8) {
      int word = _word8(text, i);
      if (word < 0) return _putRest(at, text, i);
      _put8(to + i, word);
    }
    // the characters before the last 8 are written, a few of them again
    int word = _word8(text, last);
    if (word < 0) return _putRest(at, text, last);
    _put8(to + last, word);
    return at + count;
  }

  /// The 8 characters of [text] from [i] as bytes, the first one in the
  /// lowest byte, or -1 when one is not ASCII or needs an escape.
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  static int _word8(String text, int i) {
    int c0 = text.codeUnitAt(i);
    int c1 = text.codeUnitAt(i + 1);
    int c2 = text.codeUnitAt(i + 2);
    int c3 = text.codeUnitAt(i + 3);
    int c4 = text.codeUnitAt(i + 4);
    int c5 = text.codeUnitAt(i + 5);
    int c6 = text.codeUnitAt(i + 6);
    int c7 = text.codeUnitAt(i + 7);
    if ((c0 | c1 | c2 | c3 | c4 | c5 | c6 | c7) > 0x7F) return -1;
    int word =
        c0 |
        (c1 << 8) |
        (c2 << 16) |
        (c3 << 24) |
        (c4 << 32) |
        (c5 << 40) |
        (c6 << 48) |
        (c7 << 56);
    return _needsEscape(word) ? -1 : word;
  }

  /// The [count] (0 to 7) characters of [text] as bytes, the first one in
  /// the lowest byte, or -1 when one is not ASCII. The reads overlap: a
  /// character that is read two times gives the same bits.
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  static int _shortWord(String text, int count) {
    if (count >= 4) {
      int from = count - 4;
      int a0 = text.codeUnitAt(0);
      int a1 = text.codeUnitAt(1);
      int a2 = text.codeUnitAt(2);
      int a3 = text.codeUnitAt(3);
      int b0 = text.codeUnitAt(from);
      int b1 = text.codeUnitAt(from + 1);
      int b2 = text.codeUnitAt(from + 2);
      int b3 = text.codeUnitAt(from + 3);
      if ((a0 | a1 | a2 | a3 | b0 | b1 | b2 | b3) > 0x7F) return -1;
      return a0 |
          (a1 << 8) |
          (a2 << 16) |
          (a3 << 24) |
          ((b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)) << (from * 8));
    }
    if (count == 0) return 0;
    // 1 to 3 characters: the first, the middle and the last
    int middle = count >> 1;
    int a = text.codeUnitAt(0);
    int b = text.codeUnitAt(middle);
    int c = text.codeUnitAt(count - 1);
    if ((a | b | c) > 0x7F) return -1;
    return a | (b << (middle * 8)) | (c << ((count - 1) * 8));
  }

  /// True when one of the 8 bytes of [word] is a control character, a
  /// quote or a backslash. Each byte must be under 0x80.
  ///
  /// A byte under 0x20 gets its top bit set by the first term. A quote or
  /// a backslash is zero after the xor, and zero minus 1 has the top bit
  /// set.
  @pragma('vm:prefer-inline')
  static bool _needsEscape(int word) {
    int special =
        (word - 0x2020202020202020) |
        ((word ^ 0x2222222222222222) - 0x0101010101010101) |
        ((word ^ 0x5C5C5C5C5C5C5C5C) - 0x0101010101010101);
    return (special & 0x8080808080808080) != 0;
  }

  /// From this length, ASCII text is copied by the VM.
  static const int _longFrom = 512;

  /// From this length, text with other characters goes to the native library.
  static const int _nativeFrom = 8;

  /// The UTF-16 units of a part of a text, for the native library.
  static final NativeBuffer _units = NativeBuffer(_part * 2);
  static const int _part = 2048;

  /// Copies the next units of [text] from [i] on into [_units]. Gives the
  /// place after them: it is never between the two halves of a pair.
  int _copyPart(String text, int i) {
    int end = i + _part;
    if (end >= text.length) {
      end = text.length;
    } else if (text.codeUnitAt(end - 1) & 0xFC00 == 0xD800) {
      end--;
    }
    DoxUtf8.copyUnits(text, i, end, _units.address);
    return end;
  }

  /// [_writeEscaped] from [start] to the end, with the native library.
  void _writeNative(String text, int start) {
    int count = text.length;
    while (start < count) {
      int end = _copyPart(text, start);
      int length = end - start;
      _reserve(length * 6);
      _length += NativeJson.escape(_units.address, length, _base + _length);
      start = end;
    }
  }

  /// Goes on with [text] from character [i], which is not plain. The [i]
  /// characters before it are in the buffer already, from [at].
  @pragma('vm:never-inline')
  int _putRest(int at, String text, int i) {
    // a writer can put a key that is not ASCII into the buffer ([run]), and
    // [_text] needs a buffer of ASCII
    if (_isText && !_useWritable && _writerOf == null) {
      _length = at + i;
      _logText(text, i);
    } else if (text.length - i >= _nativeFrom && NativeJson.isHere) {
      _length = at + i;
      _writeNative(text, i);
    } else {
      _length = at + i;
      _writeEscaped(text, i, text.length);
    }
    room(_length);
    return _length;
  }

  /// Writes [text] from [start] to [count]: it has a character to escape or
  /// one that is not ASCII. One UTF-16 unit takes 6 bytes at most.
  void _writeEscaped(String text, int start, int count) {
    _reserve((count - start) * 6);
    Uint8List buffer = _buffer;
    int at = _length;
    for (int i = start; i < count; i++) {
      int char = text.codeUnitAt(i);
      if (char < 0x20) {
        buffer[at++] = _backslash;
        switch (char) {
          case 0x08:
            buffer[at++] = 0x62;
          case 0x09:
            buffer[at++] = 0x74;
          case 0x0A:
            buffer[at++] = 0x6E;
          case 0x0C:
            buffer[at++] = 0x66;
          case 0x0D:
            buffer[at++] = 0x72;
          default:
            buffer[at++] = 0x75;
            buffer[at++] = _zero;
            buffer[at++] = _zero;
            buffer[at++] = _hexDigit(char >> 4);
            buffer[at++] = _hexDigit(char & 0xF);
        }
      } else if (char == _quote || char == _backslash) {
        buffer[at++] = _backslash;
        buffer[at++] = char;
      } else if (char <= 0x7F) {
        buffer[at++] = char;
      } else if (char <= 0x7FF) {
        buffer[at++] = 0xC0 | (char >> 6);
        buffer[at++] = 0x80 | (char & 0x3F);
      } else if ((char & 0xF800) != 0xD800) {
        buffer[at++] = 0xE0 | (char >> 12);
        buffer[at++] = 0x80 | ((char >> 6) & 0x3F);
        buffer[at++] = 0x80 | (char & 0x3F);
      } else {
        int next = char < 0xDC00 && i + 1 < count ? text.codeUnitAt(i + 1) : 0;
        if ((next & 0xFC00) == 0xDC00) {
          // a surrogate pair: one character of 4 bytes
          int rune = 0x10000 + ((char & 0x3FF) << 10) + (next & 0x3FF);
          buffer[at++] = 0xF0 | (rune >> 18);
          buffer[at++] = 0x80 | ((rune >> 12) & 0x3F);
          buffer[at++] = 0x80 | ((rune >> 6) & 0x3F);
          buffer[at++] = 0x80 | (rune & 0x3F);
          i++;
        } else {
          // half of a pair has no UTF-8 form: write it as `\udXXX`
          buffer[at++] = _backslash;
          buffer[at++] = 0x75;
          buffer[at++] = 0x64;
          buffer[at++] = _hexDigit((char >> 8) & 0xF);
          buffer[at++] = _hexDigit((char >> 4) & 0xF);
          buffer[at++] = _hexDigit(char & 0xF);
        }
      }
    }
    _length = at;
  }

  static int _hexDigit(int value) => value < 10 ? 48 + value : 87 + value;
}
