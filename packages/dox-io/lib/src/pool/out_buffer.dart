/// The bytes that go to the server.
library;

import 'dart:typed_data';

/// A buffer that grows, for the messages to the server.
base class OutBuffer {
  OutBuffer([int size = _size]) : out = Uint8List(size);

  /// `out[0..len]` has the bytes. Call [ensure] before a write to it.
  Uint8List out;
  late ByteData outData = ByteData.sublistView(out);
  int len = 0;

  static const int _size = 1 << 14;

  /// An empty buffer that is bigger than this is freed.
  static const int _big = 1 << 18;

  /// Empty again.
  void reset() {
    len = 0;
    if (out.length > _big) {
      out = Uint8List(_size);
      outData = ByteData.sublistView(out);
    }
  }

  /// Makes room for [extra] more bytes.
  void ensure(int extra) {
    int need = len + extra;
    if (need <= out.length) return;
    int size = out.length * 2;
    while (size < need) {
      size *= 2;
    }
    out = Uint8List(size)..setRange(0, len, out);
    outData = ByteData.sublistView(out);
  }

  void bytes(List<int> b) {
    ensure(b.length);
    out.setRange(len, len + b.length, b);
    len += b.length;
  }
}
