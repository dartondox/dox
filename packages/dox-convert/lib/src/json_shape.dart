import 'dart:ffi';
import 'dart:typed_data';

/// One key of a JSON object, after the keys before it. The keys of an object
/// are a chain of these: `{"id":1,"name":"x"}` is `id`, then `name`.
///
/// The objects of a list nearly always have the same keys in the same order.
/// So the reader and the encoder take the key that came last time ([next])
/// and only compare it.
final class JsonShape {
  JsonShape._(this.key, this._parent, this.count) {
    _setWords();
  }

  JsonShape._start() : key = '', _parent = null, count = 0;

  /// The encoder puts the `String` of the last map here: a map with the same
  /// one then needs no look at its characters.
  String key;

  final JsonShape? _parent;

  /// the count of keys up to this one
  final int count;

  /// the key that came after this one in the last object
  JsonShape? next;

  /// The first key of the last object that was the value of this key, or an
  /// item in its list.
  JsonShape? inner;

  Map<String, JsonShape>? _children;

  /// the next keys here that are not looked up
  int _skip = 0;

  /// The bytes `"key":`, 8 in each word, and how many there are. [size] is 0
  /// for a key that is not in the words: a long one, one with an escape, and
  /// one that is not ASCII.
  int word0 = 0;
  int word1 = 0;
  int word2 = 0;
  int word3 = 0;
  int size = 0;

  /// the bits of the last word that are used
  int _mask = 0;

  /// the longest key in the words: 32 bytes less 2 quotes and the colon
  static const int _wordsKey = 29;

  void _setWords() {
    int n = key.length;
    if (n > _wordsKey) return;
    Uint8List bytes = Uint8List(32);
    bytes[0] = 0x22;
    for (int i = 0; i < n; i++) {
      int c = key.codeUnitAt(i);
      if (c < 0x20 || c > 0x7e || c == 0x22 || c == 0x5c) return;
      bytes[i + 1] = c;
    }
    bytes[n + 1] = 0x22;
    bytes[n + 2] = 0x3a;
    size = n + 3;
    int rest = size & 7;
    _mask = rest == 0 ? -1 : (1 << (rest * 8)) - 1;
    ByteData words = ByteData.sublistView(bytes);
    word0 = words.getInt64(0, Endian.little);
    word1 = words.getInt64(8, Endian.little);
    word2 = words.getInt64(16, Endian.little);
    word3 = words.getInt64(24, Endian.little);
  }

  @pragma('vm:prefer-inline')
  static int _get8(int address) => Pointer<Int64>.fromAddress(address).value;

  /// The address after `"key":` when it is at [a], else 0. It reads 32 bytes
  /// at most.
  @pragma('vm:prefer-inline')
  int match(int a) {
    int n = size;
    int other = _get8(a) ^ word0;
    if (n <= 8) return n != 0 && other & _mask == 0 ? a + n : 0;
    if (other != 0) return 0;
    other = _get8(a + 8) ^ word1;
    if (n <= 16) return other & _mask == 0 ? a + n : 0;
    if (other != 0) return 0;
    other = _get8(a + 16) ^ word2;
    if (n <= 24) return other & _mask == 0 ? a + n : 0;
    if (other != 0) return 0;
    return (_get8(a + 24) ^ word3) & _mask == 0 ? a + n : 0;
  }

  bool _has(String key) {
    for (JsonShape? at = this; at != null && at.count > 0; at = at._parent) {
      if (at.key == key) return true;
    }
    return false;
  }

  List<String> _keys() {
    List<String> keys = List<String>.filled(count, '');
    for (JsonShape? at = this; at != null && at.count > 0; at = at._parent) {
      keys[at.count - 1] = at.key;
    }
    return keys;
  }

  /// A map with all keys and no values, from the second object on. A copy of
  /// a map costs less than to add [_copyFrom] keys or more one by one.
  Map<String, dynamic>? _empty;
  List<String>? _names;
  static const int _copyFrom = 3;

  /// The map with the keys up to this one, and the values in [values] from
  /// [from].
  Map<String, dynamic> toMap(List<Object?> values, int from) {
    List<String>? keys = _names;
    Map<String, dynamic> map;
    if (keys == null || count < _copyFrom) {
      keys = _names ??= _keys();
      map = <String, dynamic>{};
    } else {
      map = Map<String, dynamic>.of(
        _empty ??= <String, dynamic>{for (String key in keys) key: null},
      );
    }
    for (int i = 0; i < keys.length; i++) {
      map[keys[i]] = values[from + i];
    }
    return map;
  }
}

/// The shapes that the reader, or the encoder, knows.
///
/// They hold keys and no values. The keys can come from a client, so there
/// are limits: on all keys, and on the keys that can come after one key (a
/// map by ID has always other ones). An object over a limit uses no shape,
/// and the next [_skipped] keys at that place are not looked up.
/// After [_patience] times, all shapes are dropped: then the ones that the
/// app needs now get their place.
final class JsonShapes {
  JsonShape _root = JsonShape._start();

  /// the start of each object, and the owner of a value that is in none
  JsonShape get root => _root;

  /// The place in an object that uses no shape. Its count is 0.
  static final JsonShape off = JsonShape._start();

  static const int _most = 4096;
  static const int _mostNext = 256;
  static const int _skipped = 32;
  static const int _patience = 4000;

  /// an object with more keys is most likely not a row
  static const int _longest = 64;
  static const int _longestKey = 64;

  int _made = 0;
  int _refused = 0;

  /// The shape with [key] after [at]. Null when the object can not use one:
  /// it has the key already, or it is over a limit.
  JsonShape? after(JsonShape at, String key) {
    if (at._skip > 0) {
      at._skip--;
      return null;
    }
    if (identical(at, off)) return null;
    Map<String, JsonShape> children = at._children ??= <String, JsonShape>{};
    JsonShape? next = children[key];
    if (next == null) {
      if (at.count == _longest || key.length > _longestKey || at._has(key)) {
        return null;
      }
      if (_made == _most || children.length == _mostNext) {
        at._skip = _skipped;
        if (++_refused == _patience) {
          _root = JsonShape._start();
          _made = 0;
          _refused = 0;
        }
        return null;
      }
      _made++;
      next = children[key] = JsonShape._(key, at, at.count + 1);
    }
    at.next = next;
    return next;
  }
}
