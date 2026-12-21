import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_core/utils/native_buffer.dart';

/// Text to UTF-8 bytes and back, with the same results and the same errors
/// as `utf8.encode` and `utf8.decode`. It reads and writes 8 bytes at a time
/// in a [NativeBuffer] that it uses again.
///
/// Do not use it for secrets (a password, a decrypted text): the text stays
/// in the buffer until another one goes over it.
final class DoxUtf8 {
  DoxUtf8._() {
    _use(_startSize);
  }

  static final DoxUtf8 _shared = DoxUtf8._();

  static const int _startSize = 8192;

  /// A bigger buffer is dropped after the call, so one large text does not
  /// hold its memory for the life of the isolate.
  static const int _keepSize = 1 << 20;

  /// the top bit of each byte: it is set in a byte that is not ASCII
  static const int _tops = 0x8080808080808080;

  late Uint8List _bytes;
  int _base = 0;

  void _use(int size) {
    NativeBuffer memory = NativeBuffer(size);
    _bytes = memory.bytes;
    _base = memory.address;
  }

  /// Makes room for [size] bytes. What is in the buffer is lost.
  @pragma('vm:prefer-inline')
  void _reserve(int size) {
    if (size > _bytes.length) _grow(size);
  }

  /// A buffer that is kept grows in steps of 2 times, so texts that get
  /// longer do not each make a new one.
  @pragma('vm:never-inline')
  void _grow(int size) {
    int next = _bytes.length;
    while (next < size && next < _keepSize) {
      next *= 2;
    }
    _use(next < size ? size : next);
  }

  @pragma('vm:prefer-inline')
  void _dropLarge() {
    if (_bytes.length > _keepSize) _use(_startSize);
  }

  @pragma('vm:prefer-inline')
  static int _get8(int a) => Pointer<Int64>.fromAddress(a).value;

  @pragma('vm:prefer-inline')
  static void _put8(int a, int v) => Pointer<Int64>.fromAddress(a).value = v;

  @pragma('vm:prefer-inline')
  static void _put4(int a, int v) => Pointer<Uint32>.fromAddress(a).value = v;

  @pragma('vm:prefer-inline')
  static void _put2(int a, int v) => Pointer<Uint16>.fromAddress(a).value = v;

  /// [text] as UTF-8 bytes. Half of a surrogate pair becomes U+FFFD.
  static Uint8List encode(String text) => _shared._encode(text);

  @pragma('vm:unsafe:no-bounds-checks')
  Uint8List _encode(String text) {
    int n = text.length;
    if (n < 8) {
      Uint8List out = Uint8List(n);
      for (int i = 0; i < n; i++) {
        int c = text.codeUnitAt(i);
        if (c > 0x7F) return _encodeRest(text, 0);
        out[i] = c;
      }
      return out;
    }
    _reserve(n + 8);
    int to = _base;
    int last = n - 8;
    for (int i = 0; i < last; i += 8) {
      int w = _word8(text, i);
      if (w < 0) return _encodeRest(text, i);
      _put8(to + i, w);
    }
    int w = _word8(text, last);
    if (w < 0) return _encodeRest(text, last);
    _put8(to + last, w);
    return _copy(n);
  }

  Uint8List _copy(int length) {
    Uint8List out = _bytes.sublist(0, length);
    _dropLarge();
    return out;
  }

  /// -1 when one of the 8 units is not ASCII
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
    return c0 |
        (c1 << 8) |
        (c2 << 16) |
        (c3 << 24) |
        (c4 << 32) |
        (c5 << 40) |
        (c6 << 48) |
        (c7 << 56);
  }

  /// The [i] units before are ASCII, and in the buffer already.
  @pragma('vm:never-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  Uint8List _encodeRest(String text, int i) {
    int n = text.length;
    int need = i + (n - i) * 3 + 8;
    Uint8List old = _bytes;
    _reserve(need);
    if (!identical(old, _bytes)) _bytes.setRange(0, i, old);
    int at = _base + i;
    bool ascii = false;
    while (i < n) {
      if (ascii && i + 8 <= n) {
        int w = _word8(text, i);
        if (w >= 0) {
          _put8(at, w);
          at += 8;
          i += 8;
          continue;
        }
      }
      int stop = i + 8 < n ? i + 8 : n;
      int c = 0;
      while (i < stop) {
        c = text.codeUnitAt(i++);
        if (c < 0x80) {
          Pointer<Uint8>.fromAddress(at).value = c;
          at++;
        } else if (c < 0x800) {
          _put2(at, 0x80C0 | (c >> 6) | ((c & 0x3F) << 8));
          at += 2;
        } else {
          if ((c & 0xF800) == 0xD800) {
            int next = c < 0xDC00 && i < n ? text.codeUnitAt(i) : 0;
            if ((next & 0xFC00) == 0xDC00) {
              i++;
              int r = 0x10000 + ((c & 0x3FF) << 10) + (next & 0x3FF);
              _put4(
                at,
                0x808080F0 |
                    (r >> 18) |
                    ((r >> 12 & 0x3F) << 8) |
                    ((r >> 6 & 0x3F) << 16) |
                    ((r & 0x3F) << 24),
              );
              at += 4;
              continue;
            }
            c = 0xFFFD;
          }
          _put4(
            at,
            0x8080E0 | (c >> 12) | ((c >> 6 & 0x3F) << 8) | ((c & 0x3F) << 16),
          );
          at += 3;
        }
      }
      ascii = c < 0x80;
    }
    return _copy(at - _base);
  }

  /// Text under this size goes to the SDK with no look at it: the call into
  /// the VM that makes the string costs more than all of the decoding.
  static const int _short = 32;

  /// From this size, text is tested for ASCII before it is copied.
  static const int _long = 256;

  /// The function of the VM that makes a string from UTF-16. It is part of
  /// the public C API of Dart. `String.fromCharCodes` looks at each unit
  /// through an interface call first, and is 8 to 15 times slower. Null when
  /// the program does not have it: such text then goes to the SDK.
  static final Object Function(Pointer<Uint16>, int)? _newString = _lookup();

  static Object Function(Pointer<Uint16>, int)? _lookup() {
    DynamicLibrary vm = DynamicLibrary.executable();
    if (!vm.providesSymbol('Dart_NewStringFromUTF16')) return null;
    return vm.lookupFunction<
      Handle Function(Pointer<Uint16>, IntPtr),
      Object Function(Pointer<Uint16>, int)
    >('Dart_NewStringFromUTF16');
  }

  /// The text of the UTF-8 [codeUnits]. A BOM at the start is left out.
  /// Bad UTF-8 throws a `FormatException`, or gives U+FFFD with
  /// [allowMalformed].
  // Inlined, so a short text makes the same one call as `utf8.decode`.
  @pragma('vm:prefer-inline')
  static String decode(List<int> codeUnits, {bool allowMalformed = false}) {
    if (codeUnits.length < _short || codeUnits is! Uint8List) {
      return utf8.decode(codeUnits, allowMalformed: allowMalformed);
    }
    // null: bad text. The SDK makes the error, from the bad character on.
    return _shared._decode(codeUnits, allowMalformed) ??
        utf8.decoder.convert(codeUnits, _shared._badAt);
  }

  /// the place of the bad character, when [_decode] gives null
  int _badAt = 0;

  @pragma('vm:never-inline')
  String? _decode(Uint8List b, bool allowMalformed) {
    if (b.length >= _long && _isAscii(b)) return String.fromCharCodes(b);
    return _decodeRest(b, allowMalformed);
  }

  /// [b] has 8 bytes or more.
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  static bool _isAscii(Uint8List b) {
    int n = b.length;
    ByteData d = ByteData.sublistView(b);
    int i = 0;
    for (; i + 32 <= n; i += 32) {
      int all =
          d.getInt64(i, Endian.little) |
          d.getInt64(i + 8, Endian.little) |
          d.getInt64(i + 16, Endian.little) |
          d.getInt64(i + 24, Endian.little);
      if (all & _tops != 0) return false;
    }
    for (; i + 8 <= n; i += 8) {
      if (d.getInt64(i, Endian.little) & _tops != 0) return false;
    }
    return d.getInt64(n - 8, Endian.little) & _tops == 0;
  }

  /// 4 ASCII bytes as 4 UTF-16 units
  @pragma('vm:prefer-inline')
  static int _wide(int x) {
    x = (x | (x << 16)) & 0x0000FFFF0000FFFF;
    return (x | (x << 8)) & 0x00FF00FF00FF00FF;
  }

  @pragma('vm:prefer-inline')
  String? _decodeRest(Uint8List b, bool allowMalformed) {
    int n = b.length;
    // the input with zeros after it, the Latin-1 text, then the units
    int narrow = (n + 23) & ~7;
    int out = narrow * 2;
    int size = out + n * 2 + 32;
    _reserve(size);
    _bytes.setRange(0, n, b);
    int base = _base;
    int end = base + n;
    _put8(end, 0);
    _put8(end + 8, 0);
    int p = base;
    int q = base + out;
    // one BOM at the start is not text
    if (_get8(p) & 0xFFFFFF == 0xBFBBEF) p += 3;
    // Latin-1 first: its string needs no UTF-16
    int start = base + narrow;
    int o = start;
    while (p < end) {
      int w = _get8(p);
      _put8(o, w);
      int high = w & _tops;
      if (high == 0) {
        p += 8;
        o += 8;
        continue;
      }
      int k = high.trailingZeroBitCount >> 3;
      p += k;
      o += k;
      w = _get8(p);
      if (w & 0xC0FE != 0x80C2) break;
      Pointer<Uint8>.fromAddress(o).value = (w & 3) << 6 | (w >> 8 & 0x3F);
      o++;
      p += 2;
    }
    if (p >= end) {
      o -= p - end;
      String text = String.fromCharCodes(_bytes, narrow, o - base);
      _dropLarge();
      return text;
    }
    // a character over U+00FF, or a bad one: the string needs UTF-16
    Object Function(Pointer<Uint16>, int)? newString = _newString;
    if (newString == null) {
      _dropLarge();
      return utf8.decode(b, allowMalformed: allowMalformed);
    }
    // widen what is done, and go on
    for (int a = start; a < o; a += 8) {
      int w = _get8(a);
      _put8(q + (a - start) * 2, _wide(w & 0xFFFFFFFF));
      _put8(q + (a - start) * 2 + 8, _wide(w >>> 32));
    }
    q += (o - start) * 2;
    while (p < end) {
      int w = _get8(p);
      int high = w & _tops;
      _put8(q, _wide(w & 0xFFFFFFFF));
      _put8(q + 8, _wide(w >>> 32));
      if (high == 0) {
        p += 8;
        q += 16;
        continue;
      }
      int k = high.trailingZeroBitCount >> 3;
      p += k;
      q += k * 2;
      do {
        w = _get8(p);
        if (w & 0xC0C0F0 == 0x8080E0) {
          int c = (w & 0xF) << 12 | (w >> 2 & 0xFC0) | (w >> 16 & 0x3F);
          if (c >= 0x800 && c & 0xF800 != 0xD800) {
            _put2(q, c);
            q += 2;
            p += 3;
            continue;
          }
        } else if (w & 0xC0E0 == 0x80C0) {
          int c = (w & 0x1F) << 6 | (w >> 8 & 0x3F);
          if (c >= 0x80) {
            _put2(q, c);
            q += 2;
            p += 2;
            continue;
          }
        } else if (w & 0xC0C0C0F8 == 0x808080F0) {
          int c =
              (w & 7) << 18 |
              (w >> 8 & 0x3F) << 12 |
              (w >> 16 & 0x3F) << 6 |
              (w >> 24 & 0x3F);
          if (c >= 0x10000 && c <= 0x10FFFF) {
            _put4(q, 0xDC00D800 | (c - 0x10000) >> 10 | (c & 0x3FF) << 16);
            q += 4;
            p += 4;
            continue;
          }
        }
        if (!allowMalformed) {
          _badAt = p - base;
          _dropLarge();
          return null;
        }
        _put2(q, 0xFFFD);
        q += 2;
        p += _badLength(w);
      } while (Pointer<Uint8>.fromAddress(p).value >= 0x80);
    }
    // the last word can hold zeros from after the input
    if (p > end) q -= (p - end) * 2;
    Pointer<Uint16> units = Pointer<Uint16>.fromAddress(base + out);
    String text = newString(units, (q - base - out) >> 1) as String;
    _dropLarge();
    return text;
  }

  /// The bytes that one U+FFFD stands for: the start of a character that
  /// could be right, or 1.
  static int _badLength(int w) {
    int a = w & 0xFF;
    int b = w >> 8 & 0xFF;
    if (a < 0xE0 || a > 0xF4 || b & 0xC0 != 0x80) return 1;
    if (a == 0xE0 && b < 0xA0) return 1;
    if (a == 0xED && b >= 0xA0) return 1;
    if (a == 0xF0 && b < 0x90) return 1;
    if (a == 0xF4 && b >= 0x90) return 1;
    if (a < 0xF0) return 2;
    return w >> 16 & 0xC0 == 0x80 ? 3 : 2;
  }
}
