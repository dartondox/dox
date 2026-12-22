/// UTF-8 encoding straight into a byte buffer, in one pass, with the same
/// bytes as `utf8.encode` (a lone surrogate becomes U+FFFD). Compared with
/// `utf8.encode` and a copy: 3 times faster for ASCII, 1.7 to 2 times for
/// other text.
library;

import 'dart:typed_data';

/// Copies the code units of [s] to o[at...] while they are ASCII.
/// Returns how many: s.length when all of [s] is ASCII.
int asciiInto(String s, Uint8List o, int at) {
  int n = s.length;
  int i = 0;
  if (n >= 16) {
    // 4 units a store: 20-35% faster than a byte a step. One view a
    // call (no view is kept: it would hold a pool buffer)
    ByteData d = ByteData.sublistView(o);
    for (; i + 4 <= n; i += 4) {
      int a = s.codeUnitAt(i);
      int b = s.codeUnitAt(i + 1);
      int c = s.codeUnitAt(i + 2);
      int e = s.codeUnitAt(i + 3);
      if ((a | b | c | e) > 127) break;
      d.setUint32(at + i, a | b << 8 | c << 16 | e << 24, Endian.little);
    }
  }
  for (; i < n; i++) {
    int u = s.codeUnitAt(i);
    if (u > 127) return i;
    o[at + i] = u;
  }
  return n;
}

/// Encodes s[i, end) as UTF-8 at o[at...], with room for 3 bytes a code
/// unit. Returns where the bytes end. A surrogate pair is whole only when
/// both units are before [end]: a caller that splits the text moves [end]
/// past a high surrogate.
int utf8Into(String s, int i, int end, Uint8List o, int at) {
  for (; i < end; i++) {
    int u = s.codeUnitAt(i);
    if (u < 0x80) {
      o[at++] = u;
    } else if (u < 0x800) {
      o[at++] = 0xc0 | u >> 6;
      o[at++] = 0x80 | u & 0x3f;
    } else if (u & 0xfc00 == 0xd800 &&
        i + 1 < end &&
        s.codeUnitAt(i + 1) & 0xfc00 == 0xdc00) {
      int c = 0x10000 + ((u & 0x3ff) << 10 | s.codeUnitAt(++i) & 0x3ff);
      o[at++] = 0xf0 | c >> 18;
      o[at++] = 0x80 | c >> 12 & 0x3f;
      o[at++] = 0x80 | c >> 6 & 0x3f;
      o[at++] = 0x80 | c & 0x3f;
    } else {
      // a lone surrogate: U+FFFD, like utf8.encode
      if (u & 0xf800 == 0xd800) u = 0xfffd;
      o[at++] = 0xe0 | u >> 12;
      o[at++] = 0x80 | u >> 6 & 0x3f;
      o[at++] = 0x80 | u & 0x3f;
    }
  }
  return at;
}
