import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_core/utils/dox_utf8.dart';
import 'package:dox_core/utils/native_buffer.dart';

/// Reads an urlencoded body in one pass over its bytes, with the result of
/// `Uri.splitQueryString`.
///
/// It only takes a body that is fully right. For anything else (a bad `%`
/// code, a byte that is not ASCII, text that is not UTF-8) it gives null,
/// and `Uri.splitQueryString` reads the body.
abstract final class UrlEncoded {
  /// A bigger body goes to `Uri.splitQueryString`.
  static const int _maxSize = 1 << 20;

  static NativeBuffer _memory = NativeBuffer(8192);

  /// the value of each hex digit, and 0xFF for any other byte
  static final Uint8List _hex = _makeHex();

  static Uint8List _makeHex() {
    Uint8List table = Uint8List(256)..fillRange(0, 256, 0xFF);
    for (int i = 0; i < 16; i++) {
      String digit = i.toRadixString(16);
      table[digit.codeUnitAt(0)] = i;
      table[digit.toUpperCase().codeUnitAt(0)] = i;
    }
    return table;
  }

  /// The fields of [body], the last value of each key.
  @pragma('vm:unsafe:no-bounds-checks')
  static Map<String, dynamic>? parse(Uint8List body) {
    int n = body.length;
    if (n >= _maxSize) return null;
    if (_memory.bytes.length <= n) {
      int size = _memory.bytes.length;
      while (size <= n) {
        size *= 2;
      }
      _memory = NativeBuffer(size);
    }
    Uint8List bytes = _memory.bytes;
    bytes.setRange(0, n, body);
    // a last `&`, so the last field ends like the others
    bytes[n] = 0x26;
    int base = _memory.address;
    int end = base + n;
    Uint8List hex = _hex;
    Map<String, dynamic> map = <String, dynamic>{};
    // The text of a field is written over the bytes that are read already:
    // it is never longer than them.
    int from = base;
    int to = base;
    int all = 0;
    String? key;
    for (int p = base; p <= end; p++) {
      int c = Pointer<Uint8>.fromAddress(p).value;
      if (c > 0x3D) {
        if (c >= 0x80) return null;
      } else if (c == 0x25) {
        if (p + 2 >= end) return null;
        int high = hex[Pointer<Uint8>.fromAddress(p + 1).value];
        int low = hex[Pointer<Uint8>.fromAddress(p + 2).value];
        if ((high | low) > 15) return null;
        c = high << 4 | low;
        all |= c;
        p += 2;
      } else if (c == 0x2B) {
        c = 0x20;
      } else if (c == 0x3D && key == null) {
        // a field with no key is left out: the usual code does that
        if (p == from) return null;
        String? text = _text(bytes, from - base, to - base, all);
        if (text == null) return null;
        key = text;
        from = to = p + 1;
        all = 0;
        continue;
      } else if (c == 0x26) {
        if (key != null || to > from) {
          String? text = _text(bytes, from - base, to - base, all);
          if (text == null) return null;
          if (key == null) {
            map[text] = '';
          } else {
            map[key] = text;
          }
        }
        key = null;
        from = to = p + 1;
        all = 0;
        continue;
      }
      Pointer<Uint8>.fromAddress(to).value = c;
      to++;
    }
    return map;
  }

  /// [all]: the bits of the bytes that came from a `%` code
  static String? _text(Uint8List bytes, int from, int to, int all) {
    if (from == to) return '';
    if (all < 0x80) return String.fromCharCodes(bytes, from, to);
    try {
      return DoxUtf8.decode(Uint8List.sublistView(bytes, from, to));
    } on FormatException {
      return null;
    }
  }
}
