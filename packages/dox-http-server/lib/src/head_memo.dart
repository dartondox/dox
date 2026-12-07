/// The last HTTP/1.1 request head with no body, parsed and checked, for
/// the next head with the same bytes. Clients send the same head again and
/// again (the same GET on a keep-alive connection, a poll, a health check):
/// a match skips the parse and the checks.
///
/// A match needs every byte of the head, up to its empty line, so the
/// request is the same as the one parsed: no value of another request can
/// come through. The head bytes are shared, not copied: request headers
/// can not change (DoxHttpHeaders.packed).
library;

import 'dart:typed_data';

final class HeadMemo {
  /// heads past this are not remembered: a compare costs more than it saves
  static const int maxLength = 512;

  /// the head bytes in [0, length), then the header offsets
  /// (DoxHttpHeaders.packed)
  Uint8List? packed;
  ByteData _data = ByteData(0);
  int length = 0;
  int count = 0;
  String method = '';
  String target = '';
  int plain = 0;
  bool http10 = false;
  bool persistent = false;

  /// Keeps a parsed head with no body.
  void remember(
    Uint8List packed,
    int length,
    int count,
    String method,
    String target,
    int plain, {
    required bool http10,
    required bool persistent,
  }) {
    if (length > maxLength) return;
    this.packed = packed;
    _data = ByteData.sublistView(packed);
    this.length = length;
    this.count = count;
    this.method = method;
    this.target = target;
    this.plain = plain;
    this.http10 = http10;
    this.persistent = persistent;
  }

  /// true when b[at, at + length) is the remembered head (b holds [end])
  bool matches(Uint8List b, ByteData d, int at, int end) {
    Uint8List? head = packed;
    int n = length;
    if (head == null || end - at < n) return false;
    ByteData m = _data;
    int i = 0;
    // 8 bytes per step: a head is 40 to 300 bytes
    for (; i + 8 <= n; i += 8) {
      if (d.getUint64(at + i, Endian.little) != m.getUint64(i, Endian.little)) {
        return false;
      }
    }
    for (; i < n; i++) {
      if (b[at + i] != head[i]) return false;
    }
    return true;
  }
}
