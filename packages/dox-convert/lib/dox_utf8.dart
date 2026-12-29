/// UTF-8 bytes to text and back.
///
/// Only for the Dox packages: the API can change in each version.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_convert/native_buffer.dart';
import 'package:dox_convert/src/native_text.dart';
import 'package:dox_convert/src/sdk_default.dart';

/// Text to UTF-8 bytes and back, with the same results and the same errors
/// as `utf8.encode` and `utf8.decode`. It reads and writes 8 bytes at a time
/// in a [NativeBuffer] that it uses again.
///
/// A text stays in the buffer until another one goes over it. That is no
/// more than what the server buffers do with a request body (a login form),
/// but do not use it for keys, hashes and decrypted text.
final class DoxUtf8 {
  DoxUtf8._() {
    _use(_startSize);
    _isLoaded = true;
  }

  static final DoxUtf8 _shared = DoxUtf8._();

  /// Opens the native library now, and not at the first text. A server calls
  /// it in each isolate before the first request. On macOS, the system
  /// checks a library file that it did not see before, which takes 50 to 350
  /// ms. `dart run` makes such a file for each start.
  static void load() {
    _shared;
    NativeJson.isHere;
  }

  /// True after [load], or the first text that uses the buffer. For tests.
  static bool get isLoaded => _isLoaded;
  static bool _isLoaded = false;

  static const int _startSize = 8192;

  /// A text that needs a bigger buffer goes to the SDK. Native memory is
  /// free only after a garbage collection, so big buffers would pile up.
  static const int _maxSize = 1 << 20;

  /// the top bit of each byte: it is set in a byte that is not ASCII
  static const int _tops = 0x8080808080808080;

  late Uint8List _bytes;
  int _base = 0;

  void _use(int size) {
    NativeBuffer memory = NativeBuffer(size);
    _bytes = memory.bytes;
    _base = memory.address;
  }

  /// Makes room for [size] bytes. What is in the buffer is lost when it
  /// grows. False when [size] is over [_maxSize].
  @pragma('vm:prefer-inline')
  bool _reserve(int size) => size <= _bytes.length || _grow(size);

  /// The buffer grows in steps of 2 times, so texts that get longer do not
  /// each make a new one.
  @pragma('vm:never-inline')
  bool _grow(int size) {
    if (size > _maxSize) return false;
    int next = _bytes.length;
    while (next < size) {
      next *= 2;
    }
    _use(next);
    return true;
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
  static Uint8List encode(String text) {
    if (sdkDefault) return utf8.encode(text);
    int n = text.length;
    if (n < 8) {
      Uint8List? out = _encodeShort(text, n);
      if (out != null) return out;
    }
    return _shared._encode(text);
  }

  /// [text] of [n] units, with no use of the buffer. Null when it is not
  /// ASCII.
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  static Uint8List? _encodeShort(String text, int n) {
    for (int i = 0; i < n; i++) {
      if (text.codeUnitAt(i) > 0x7F) return null;
    }
    Uint8List out = Uint8List(n);
    for (int i = 0; i < n; i++) {
      out[i] = text.codeUnitAt(i);
    }
    return out;
  }

  @pragma('vm:unsafe:no-bounds-checks')
  Uint8List _encode(String text) {
    int n = text.length;
    // a short ASCII text does not come here
    if (n < 8) return _encodeRest(text, 0);
    if (n >= _asciiVm) {
      Uint8List? out = _asciiByVm(text, n);
      if (out != null) return out;
    }
    if (!_reserve(n + 8)) return utf8.encode(text);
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

  Uint8List _copy(int length) => _bytes.sublist(0, length);

  /// From these lengths, the VM copies the text out of the Dart heap. Its
  /// calls cost more than the loops here for a shorter text.
  static const int _asciiVm = 512;
  static const int _utf16Vm = 256;

  /// [text], which is ASCII or nearly so, copied by the VM. Null for other
  /// text.
  @pragma('vm:never-inline')
  Uint8List? _asciiByVm(String text, int n) {
    _VmStrings? vm = _vm;
    if (vm == null || !_reserve(n)) return null;
    if (!_seemsAscii(text, n)) return null;
    if (!vm.isOneByte(text)) return null;
    if (_reserve(n * 2)) {
      // The VM reads the text for its length too, so do not ask before. The
      // text takes 2 bytes for each character at most. When all of it is
      // ASCII, the byte after it does not change: no UTF-8 has an 0xFF.
      _bytes[n] = 0xFF;
      vm.copyUtf8(text, _base, n * 2);
      return _copy(_bytes[n] == 0xFF ? n : vm.utf8Length(text));
    }
    if (vm.utf8Length(text) != n) return null;
    vm.copyUtf8(text, _base, n);
    return _copy(n);
  }

  /// The VM is slow with many accents. 16 places in the text show them, also
  /// after a plain start (the head of an HTML page).
  static bool _seemsAscii(String text, int n) {
    int step = (n - 8) ~/ 15;
    for (int i = 0; i <= 15; i++) {
      if (_word8(text, i * step) < 0) return false;
    }
    return true;
  }

  /// The functions of the native library, for long text that is not ASCII.
  /// Null when there is no library.
  TextCodec? _native = NativeText.codec;

  /// Another codec than the one of the library, for tests.
  static set native(TextCodec? codec) => _shared._native = codec;

  /// From this length, [_native] encodes a text that is not ASCII.
  static const int _nativeFrom = 64;

  /// [text] with [codec]. Null when it has half of a surrogate pair, or is
  /// too big for the buffer. [wide]: it has a unit over U+00FF.
  @pragma('vm:never-inline')
  Uint8List? _encodeNative(TextCodec codec, String text, int n, bool wide) {
    // the units after the room for the bytes: the vector code writes whole
    // blocks, so the two can not share it
    int gap = (n * 3 + 71) & ~7;
    if (!_reserve(gap + n * 2 + 8)) return null;
    int units = _base + gap;
    _VmStrings? vm = _vm;
    if (wide && n >= _utf16Vm && vm != null) {
      vm.copyUtf16(text, units, n);
    } else {
      copyUnits(text, 0, n, units);
    }
    int length = codec.utf16ToUtf8(units, n, _base);
    return length == 0 ? null : _copy(length);
  }

  /// Writes the UTF-16 units of [text] from [i] to [end] at the address [to].
  @pragma('vm:unsafe:no-bounds-checks')
  static void copyUnits(String text, int i, int end, int to) {
    for (; i + 4 <= end; i += 4, to += 8) {
      _put8(
        to,
        text.codeUnitAt(i) |
            text.codeUnitAt(i + 1) << 16 |
            text.codeUnitAt(i + 2) << 32 |
            text.codeUnitAt(i + 3) << 48,
      );
    }
    for (; i < end; i++, to += 2) {
      _put2(to, text.codeUnitAt(i));
    }
  }

  /// The text of [length] UTF-16 units at the address [units]. Null when the
  /// program can not do it.
  static String? fromUnits(int units, int length) =>
      _vm?.newString(units, length);

  /// Writes the bytes of [text] at the address [to] when it is ASCII, or
  /// gives false. It is for long text, and there must be room for 2 bytes for
  /// each character.
  static bool asciiTo(String text, int to) {
    _VmStrings? vm = _vm;
    int n = text.length;
    if (vm == null || n < _asciiVm || !_seemsAscii(text, n)) return false;
    if (!vm.isOneByte(text)) return false;
    Pointer<Uint8> last = Pointer<Uint8>.fromAddress(to + n);
    // no UTF-8 has an 0xFF: when it stays, the text took n bytes
    last.value = 0xFF;
    vm.copyUtf8(text, to, n * 2);
    return last.value == 0xFF;
  }

  /// Writes one byte for each unit of [text] at the address [to]: an ASCII
  /// character as it is, any other unit as a byte over 0x7F. True when all of
  /// it is ASCII. There must be room for 2 bytes for each unit, and one more.
  @pragma('vm:unsafe:no-bounds-checks')
  static bool narrowTo(String text, int to) {
    if (asciiTo(text, to)) return true;
    int n = text.length;
    int i = 0;
    for (; i + 8 <= n; i += 8) {
      int w = _word8(text, i);
      if (w < 0) break;
      _put8(to + i, w);
    }
    int all = 0;
    for (; i + 4 <= n; i += 4) {
      int w =
          text.codeUnitAt(i) |
          text.codeUnitAt(i + 1) << 16 |
          text.codeUnitAt(i + 2) << 32 |
          text.codeUnitAt(i + 3) << 48;
      int other = w & _notAscii;
      if (other != 0) {
        // the top bit of the low byte of each unit that is not ASCII
        w |= (((other >>> 1 & _half) + _half) >>> 8) & 0x0080008000800080;
        all = 1;
      }
      w &= 0x00FF00FF00FF00FF;
      w = (w | w >>> 8) & 0x0000FFFF0000FFFF;
      _put4(to + i, w | w >>> 16);
    }
    for (; i < n; i++) {
      int c = text.codeUnitAt(i);
      if (c > 0x7F) {
        c = 0x80;
        all = 1;
      }
      Pointer<Uint8>.fromAddress(to + i).value = c;
    }
    return all == 0;
  }

  /// all bits but the top one of each of 4 units
  static const int _half = 0x7FFF7FFF7FFF7FFF;

  /// The text of the [n] bytes at [p] with [codec]. It takes only the kinds
  /// of text that the vector code reads faster than the loops here: Latin-1,
  /// and text with runs of 2-byte or 3-byte characters. Null for all others,
  /// and for bad text.
  @pragma('vm:never-inline')
  String? _decodeNative(TextCodec codec, int p, int n, int narrow, int out) {
    int end = p + n;
    int at = p;
    while (at < end && _get8(at) & _tops == 0) {
      at += 8;
    }
    if (at >= end) return null;
    at += (_get8(at) & _tops).trailingZeroBitCount >> 3;
    if (at + 12 > end) return null;
    int w = _get8(at);
    if (w & 0xFE == 0xC2) {
      int length = codec.utf8ToLatin1(p, n, _base + narrow);
      if (length == 0) return null;
      return String.fromCharCodes(_bytes, narrow, narrow + length);
    }
    // 4 characters of 3 bytes (E0 to EF at 0, 3, 6 and 9), or of 2 bytes
    // (C0 to DF at 0, 2, 4 and 6)
    bool run =
        w & 0x00F00000F00000F0 == 0x00E00000E00000E0 &&
            _get8(at + 4) & 0xF00000000000 == 0xE00000000000 ||
        w & 0x00E000E000E000E0 == 0x00C000C000C000C0;
    _VmStrings? vm = _vm;
    if (vm == null || !run) return null;
    int length = codec.utf8ToUtf16(p, n, _base + out);
    return length == 0 ? null : vm.newString(_base + out, length);
  }

  /// [text], which has a unit over U+00FF, from its UTF-16. Null when the
  /// program can not do it, or when the text is too big for the buffer.
  @pragma('vm:never-inline')
  Uint8List? _encodeUtf16(String text, int n) {
    _VmStrings? vm = _vm;
    // The units go to the end of the buffer and the bytes to its start. A
    // unit makes 3 bytes at most, so a write never reaches a unit that is
    // not read: 3 * i <= n + 2 * i.
    if (vm == null || !_reserve(n * 3 + 32)) return null;
    int units = (_base + n + 23) & ~7;
    vm.copyUtf16(text, units, n);
    return _copy(_fromUtf16(units, units + n * 2, _base) - _base);
  }

  /// the top bits of 4 units: all 0 in ASCII
  static const int _notAscii = 0xFF80FF80FF80FF80 - (1 << 64);
  static const int _top5 = 0xF800F800F800F800 - (1 << 64);
  static const int _surrogate = 0xD800D800D800D800 - (1 << 64);
  static const int _carry = 0x7C007C007C007C00;
  static const int _lanes = 0x8000800080008000 - (1 << 64);

  /// Writes the units from [p] to [end] as UTF-8 at [q]. Gives the end.
  static int _fromUtf16(int p, int end, int q) {
    while (p + 8 <= end) {
      int w = _get8(p);
      if (w & _notAscii == 0) {
        w = (w | w >>> 8) & 0x0000FFFF0000FFFF;
        _put4(q, w | w >>> 16);
        p += 8;
        q += 4;
        continue;
      }
      // 4 units of 3 bytes each: U+0800 and up, and no surrogate
      int t = w & _top5;
      if (((t >>> 1) + _carry) & (((t ^ _surrogate) >>> 1) + _carry) & _lanes ==
          _lanes) {
        _put8(q, _three(w & 0xFFFF) | _three(w >>> 16 & 0xFFFF) << 24);
        _put8(q + 6, _three(w >>> 32 & 0xFFFF) | _three(w >>> 48) << 24);
        p += 8;
        q += 12;
        continue;
      }
      // one unit at a time, for the length of these 4
      int stop = p + 8;
      while (p < stop) {
        int c = Pointer<Uint16>.fromAddress(p).value;
        p += 2;
        if (c & 0xFC00 == 0xD800 && p < end) {
          int low = Pointer<Uint16>.fromAddress(p).value;
          if (low & 0xFC00 == 0xDC00) {
            p += 2;
            _put4(q, _four(c, low));
            q += 4;
            continue;
          }
        }
        q = _one(c, q);
      }
    }
    while (p < end) {
      int c = Pointer<Uint16>.fromAddress(p).value;
      p += 2;
      if (c & 0xFC00 == 0xD800 && p < end) {
        int low = Pointer<Uint16>.fromAddress(p).value;
        if (low & 0xFC00 == 0xDC00) {
          p += 2;
          _put4(q, _four(c, low));
          q += 4;
          continue;
        }
      }
      q = _one(c, q);
    }
    return q;
  }

  /// Writes [c], which is no half of a whole pair. Gives the end.
  @pragma('vm:prefer-inline')
  static int _one(int c, int q) {
    if (c < 0x80) {
      Pointer<Uint8>.fromAddress(q).value = c;
      return q + 1;
    }
    if (c < 0x800) {
      _put2(q, 0x80C0 | (c >> 6) | ((c & 0x3F) << 8));
      return q + 2;
    }
    _put4(q, _three(c & 0xF800 == 0xD800 ? 0xFFFD : c));
    return q + 3;
  }

  /// the 3 bytes of [c], the first one lowest
  @pragma('vm:prefer-inline')
  static int _three(int c) =>
      0x8080E0 | (c >>> 12) | ((c >>> 6 & 0x3F) << 8) | ((c & 0x3F) << 16);

  /// the 4 bytes of a surrogate pair
  @pragma('vm:prefer-inline')
  static int _four(int high, int low) {
    int r = 0x10000 + ((high & 0x3FF) << 10) + (low & 0x3FF);
    return 0x808080F0 |
        (r >> 18) |
        ((r >> 12 & 0x3F) << 8) |
        ((r >> 6 & 0x3F) << 16) |
        ((r & 0x3F) << 24);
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
    TextCodec? codec = _native;
    if (n >= (codec == null ? _utf16Vm : _nativeFrom)) {
      int at = i;
      while (text.codeUnitAt(at) < 0x80) {
        at++;
      }
      bool wide = text.codeUnitAt(at) > 0xFF;
      if (codec != null) {
        Uint8List? out = _encodeNative(codec, text, n, wide);
        if (out != null) return out;
        // it wrote over the start of the text
        i = 0;
      }
      if (wide && n >= _utf16Vm) {
        Uint8List? out = _encodeUtf16(text, n);
        if (out != null) return out;
      }
    }
    int need = i + (n - i) * 3 + 8;
    Uint8List old = _bytes;
    if (!_reserve(need)) return utf8.encode(text);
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
  static const int short = 32;

  /// From this size, text is tested for ASCII before it is copied.
  static const int _long = 256;

  /// Null when the program does not have the functions: then the SDK does
  /// the work that needs them.
  static _VmStrings? _vm = _VmStrings.find();

  /// For tests: runs [body] as in a program without the functions.
  static void debugWithoutVm(void Function() body) {
    _VmStrings? vm = _vm;
    _vm = null;
    try {
      body();
    } finally {
      _vm = vm;
    }
  }

  /// The text of the UTF-8 [codeUnits]. A BOM at the start is left out.
  /// Bad UTF-8 throws a `FormatException`, or gives U+FFFD with
  /// [allowMalformed].
  // Inlined, so a short text makes the same one call as `utf8.decode`.
  @pragma('vm:prefer-inline')
  static String decode(List<int> codeUnits, {bool allowMalformed = false}) {
    if (sdkDefault || codeUnits.length < short || codeUnits is! Uint8List) {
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
  bool _isAscii(Uint8List b) {
    int n = b.length;
    TextCodec? codec = _native;
    // the garbage collector waits for the call, so not for a very long text
    if (codec != null && n <= _maxSize) return codec.isAscii(b);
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
    if (!_reserve(size)) return _sdk(b, allowMalformed);
    _bytes.setRange(0, n, b);
    int base = _base;
    int end = base + n;
    _put8(end, 0);
    _put8(end + 8, 0);
    int p = base;
    int q = base + out;
    // one BOM at the start is not text
    if (_get8(p) & 0xFFFFFF == 0xBFBBEF) p += 3;
    TextCodec? codec = _native;
    if (codec != null && n >= _long) {
      String? text = _decodeNative(codec, p, end - p, narrow, out);
      if (text != null) return text;
    }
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
      return String.fromCharCodes(_bytes, narrow, o - base);
    }
    // a character over U+00FF, or a bad one: the string needs UTF-16
    _VmStrings? vm = _vm;
    if (vm == null) return _sdk(b, allowMalformed);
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
          return null;
        }
        _put2(q, 0xFFFD);
        q += 2;
        p += _badLength(w);
      } while (Pointer<Uint8>.fromAddress(p).value >= 0x80);
    }
    // the last word can hold zeros from after the input
    if (p > end) q -= (p - end) * 2;
    return vm.newString(base + out, (q - base - out) >> 1);
  }

  @pragma('vm:never-inline')
  static String _sdk(Uint8List b, bool allowMalformed) =>
      utf8.decode(b, allowMalformed: allowMalformed);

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

/// Functions of the VM that copy a string to native memory and back. They
/// are part of the public C API of Dart. The code of the SDK goes one unit
/// at a time, and `String.fromCharCodes` looks at each UTF-16 unit through
/// an interface call first, so it is 8 to 15 times slower.
final class _VmStrings {
  _VmStrings._(DynamicLibrary vm)
    : _properties = vm
          .lookupFunction<
            Handle Function(
              Handle,
              Pointer<IntPtr>,
              Pointer<IntPtr>,
              Pointer<Pointer<Void>>,
            ),
            Object? Function(
              String,
              Pointer<IntPtr>,
              Pointer<IntPtr>,
              Pointer<Pointer<Void>>,
            )
          >(_names[0]),
      _utf8Length = vm
          .lookupFunction<
            Handle Function(Handle, Pointer<IntPtr>),
            Object? Function(String, Pointer<IntPtr>)
          >(_names[1]),
      _copyUtf8 = vm
          .lookupFunction<
            Handle Function(Handle, Pointer<Uint8>, IntPtr),
            Object? Function(String, Pointer<Uint8>, int)
          >(_names[2]),
      _toUtf16 = vm
          .lookupFunction<
            Handle Function(Handle, Pointer<Uint16>, Pointer<IntPtr>),
            Object? Function(String, Pointer<Uint16>, Pointer<IntPtr>)
          >(_names[3]),
      _newString = vm
          .lookupFunction<
            Handle Function(Pointer<Uint16>, IntPtr),
            Object Function(Pointer<Uint16>, int)
          >(_names[4]);

  static const List<String> _names = <String>[
    'Dart_StringGetProperties',
    'Dart_StringUTF8Length',
    'Dart_CopyUTF8EncodingOfString',
    'Dart_StringToUTF16',
    'Dart_NewStringFromUTF16',
  ];

  static _VmStrings? find() {
    DynamicLibrary vm = DynamicLibrary.executable();
    return _names.every(vm.providesSymbol) ? _VmStrings._(vm) : null;
  }

  final Object? Function(
    String,
    Pointer<IntPtr>,
    Pointer<IntPtr>,
    Pointer<Pointer<Void>>,
  )
  _properties;
  final Object? Function(String, Pointer<IntPtr>) _utf8Length;
  final Object? Function(String, Pointer<Uint8>, int) _copyUtf8;
  final Object? Function(String, Pointer<Uint16>, Pointer<IntPtr>) _toUtf16;
  final Object Function(Pointer<Uint16>, int) _newString;

  /// 3 numbers that the functions write
  final NativeBuffer _out = NativeBuffer(24);
  late final Pointer<IntPtr> _first = Pointer<IntPtr>.fromAddress(_out.address);
  late final Pointer<IntPtr> _second = _first + 1;
  late final Pointer<Pointer<Void>> _third = (_first + 2).cast();

  /// true when all of [text] is at most U+00FF, so the VM holds it in bytes
  bool isOneByte(String text) {
    _properties(text, _first, _second, _third);
    return _first.value == 1;
  }

  int utf8Length(String text) {
    _utf8Length(text, _first);
    return _first.value;
  }

  void copyUtf8(String text, int to, int length) =>
      _copyUtf8(text, Pointer<Uint8>.fromAddress(to), length);

  void copyUtf16(String text, int to, int length) {
    _first.value = length;
    _toUtf16(text, Pointer<Uint16>.fromAddress(to), _first);
  }

  String newString(int units, int length) =>
      _newString(Pointer<Uint16>.fromAddress(units), length) as String;
}
