/// HPACK (RFC 7541), the header compression of HTTP/2, for the Dox packages.
/// The API can change in each version.
///
/// [HpackDecoder] reads the header blocks of one connection and keeps the
/// dynamic table that the peer builds. [HpackEncoder] (fields as text) and
/// [HpackBytes] (fields as bytes) write headers with no state. [HpackTable]
/// is our side of the table that the peer keeps for our headers.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'src/huffman.dart';

/// A header block that cannot be decoded. The connection must close with
/// COMPRESSION_ERROR, because the dynamic table is now out of sync.
class HpackException implements Exception {
  final String message;

  HpackException(this.message);

  @override
  String toString() => 'HpackException: $message';
}

/// The decoded header list is over the limit given to [HpackDecoder.decode].
/// The block was decoded to its end, so the dynamic table is in sync and the
/// connection may go on. The caller may answer just this request (431).
class HpackTooLarge extends HpackException {
  HpackTooLarge() : super('header list too large');
}

/// Decoded fields of one header block. Names and values are stored back to back in [bytes]; field i is
/// bytes[offsets[4i], offsets[4i+1]) for the name and bytes[offsets[4i+2], offsets[4i+3]) for the value.
/// Reused between blocks: [clear] resets it, [bytes] and [offsets] grow when needed.
final class HpackFields {
  Uint8List bytes = Uint8List(4096);

  /// bytes used
  int length = 0;

  /// 4 per field (Uint16: the decoder never lets a block pass 65535 bytes)
  Uint16List offsets = Uint16List(4 * 128);

  /// fields
  int count = 0;

  void clear() {
    length = 0;
    count = 0;
  }

  /// Makes room for [n] bytes at the end of [bytes].
  void ensureBytes(int n) {
    if (n <= bytes.length) return;
    int size = bytes.length * 2;
    while (size < n) {
      size *= 2;
    }
    // all of it: a field in progress (its name) is past [length]
    bytes = Uint8List(size)..setRange(0, bytes.length, bytes);
  }

  void _addField(int nameEnd, int valueStart, int valueEnd, int nameStart) {
    int at = count * 4;
    if (at + 4 > offsets.length) {
      Uint16List next = Uint16List(offsets.length * 2);
      next.setRange(0, at, offsets);
      offsets = next;
    }
    offsets[at] = nameStart;
    offsets[at + 1] = nameEnd;
    offsets[at + 2] = valueStart;
    offsets[at + 3] = valueEnd;
    count++;
    length = valueEnd;
  }

  /// Name of field [i] as text (for tests and logs).
  String name(int i) => latin1.decode(
    Uint8List.sublistView(bytes, offsets[4 * i], offsets[4 * i + 1]),
  );

  /// Value of field [i] as text.
  String value(int i) => latin1.decode(
    Uint8List.sublistView(bytes, offsets[4 * i + 2], offsets[4 * i + 3]),
  );
}

/// Each field counts its name, its value and 32 bytes (RFC 7541 4.1). The same
/// count is used for SETTINGS_MAX_HEADER_LIST_SIZE.
const int _fieldOverhead = 32;

/// The static table (RFC 7541 Appendix A): names. Index 1 is the first entry.
const List<String> _staticNames = <String>[
  ':authority',
  ':method',
  ':method',
  ':path',
  ':path',
  ':scheme',
  ':scheme',
  ':status',
  ':status',
  ':status',
  ':status',
  ':status',
  ':status',
  ':status',
  'accept-charset',
  'accept-encoding',
  'accept-language',
  'accept-ranges',
  'accept',
  'access-control-allow-origin',
  'age',
  'allow',
  'authorization',
  'cache-control',
  'content-disposition',
  'content-encoding',
  'content-language',
  'content-length',
  'content-location',
  'content-range',
  'content-type',
  'cookie',
  'date',
  'etag',
  'expect',
  'expires',
  'from',
  'host',
  'if-match',
  'if-modified-since',
  'if-none-match',
  'if-range',
  'if-unmodified-since',
  'last-modified',
  'link',
  'location',
  'max-forwards',
  'proxy-authenticate',
  'proxy-authorization',
  'range',
  'referer',
  'refresh',
  'retry-after',
  'server',
  'set-cookie',
  'strict-transport-security',
  'transfer-encoding',
  'user-agent',
  'vary',
  'via',
  'www-authenticate',
];

/// The static table: values.
const List<String> _staticValues = <String>[
  '',
  'GET',
  'POST',
  '/',
  '/index.html',
  'http',
  'https',
  '200',
  '204',
  '206',
  '304',
  '400',
  '404',
  '500',
  '',
  'gzip, deflate',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
];

/// Name and value of each static entry back to back, and the name length.
final List<Uint8List> _staticData = _buildStaticData();
final Uint8List _staticNameLen = _buildStaticNameLen();

/// Static indexes (1 based) that have this name, for the encoder.
final Map<String, List<int>> _staticByName = _buildStaticByName();

List<Uint8List> _buildStaticData() {
  List<Uint8List> data = <Uint8List>[];
  for (int i = 0; i < _staticNames.length; i++) {
    data.add(
      Uint8List.fromList(latin1.encode(_staticNames[i] + _staticValues[i])),
    );
  }
  return data;
}

Uint8List _buildStaticNameLen() {
  Uint8List lens = Uint8List(_staticNames.length);
  for (int i = 0; i < lens.length; i++) {
    lens[i] = _staticNames[i].length;
  }
  return lens;
}

Map<String, List<int>> _buildStaticByName() {
  Map<String, List<int>> map = <String, List<int>>{};
  for (int i = 0; i < _staticNames.length; i++) {
    (map[_staticNames[i]] ??= <int>[]).add(i + 1);
  }
  return map;
}

/// The HPACK decoder of one connection.
class HpackDecoder {
  /// Our SETTINGS_HEADER_TABLE_SIZE. A size update may not go over it.
  final int _limit;

  /// The table size the peer set with a size update. Starts at the limit.
  int _max;

  /// Dynamic table as a ring: each entry is name and value back to back.
  /// Entries are at least 32 bytes in table size, so the ring never overflows.
  final List<Uint8List?> _entries;
  final Int32List _nameLens;
  int _head = 0;
  int _n = 0;
  int _size = 0;

  /// Changes when the dynamic table changes: the same block bytes decode
  /// to the same fields only while it stays the same.
  int generation = 0;

  // The block being read.
  Uint8List _block = Uint8List(0);
  int _pos = 0;
  int _end = 0;

  // Result of the last _lookup.
  Uint8List _eData = Uint8List(0);
  int _eNameLen = 0;

  /// The last short Huffman string: its encoded bytes, then its decoded
  /// bytes. A peer sends the same `:path` again and again, and never
  /// indexes it (nghttp2, gRPC), so the decode is skipped when the bytes
  /// repeat. One entry per connection, made on first use.
  /// ponytail: one entry; more when a peer mixes several such strings.
  Uint8List? _last;
  int _lastIn = -1;
  int _lastOut = 0;

  /// longest encoded string the entry keeps
  static const int _lastMax = 64;

  HpackDecoder({int maxTableSize = 4096})
    : _limit = maxTableSize,
      _max = maxTableSize,
      _entries = List<Uint8List?>.filled(
        maxTableSize ~/ _fieldOverhead + 1,
        null,
      ),
      _nameLens = Int32List(maxTableSize ~/ _fieldOverhead + 1);

  /// Decodes block[start, end) into [out] (appends; the caller clears).
  ///
  /// Throws [HpackException] on malformed input. Throws [HpackTooLarge] when
  /// the decoded list size (name + value + 32 per field) passes [maxListSize]:
  /// the block is still decoded to its end first, so the dynamic table stays
  /// in sync. Then [out] holds the fields that fit before the limit.
  /// Decoded bytes of one block never pass 65535 (the [HpackFields.offsets]
  /// are 16 bit), so a bigger [maxListSize] works as 65535.
  void decode(
    Uint8List block,
    int start,
    int end,
    HpackFields out, {
    int maxListSize = 65535,
  }) {
    _block = block;
    _pos = start;
    _end = end;
    int list = 0;
    bool fields = false;
    bool over = false;
    while (_pos < end) {
      int b = block[_pos];
      if (b & 0xe0 == 0x20) {
        // a dynamic table size update: only before the first field (RFC 7541 4.2)
        if (fields) throw HpackException('table size update after a field');
        int size = _readInt(5);
        if (size > _limit) {
          throw HpackException('table size update over the limit');
        }
        _max = size;
        generation++;
        _evict();
        continue;
      }
      fields = true;
      // Strings are written after the committed bytes. A field that is not
      // committed (list too large) leaves them there as scratch.
      int at = out.length;
      int nlen;
      int vlen;
      bool indexing = false;
      if (b & 0x80 != 0) {
        // an indexed field
        _lookup(_readInt(7));
        nlen = _eNameLen;
        vlen = _eData.length - nlen;
        // over the limit nothing is kept: no copy (a peer could repeat
        // a reference to a big entry many times)
        if (over) continue;
        out.ensureBytes(at + _eData.length);
        out.bytes.setRange(at, at + _eData.length, _eData);
      } else {
        // a literal: with incremental indexing (01), without indexing (0000) or never indexed (0001)
        indexing = b & 0x40 != 0;
        int index = _readInt(indexing ? 6 : 4);
        if (index == 0) {
          nlen = _readString(out, at);
        } else {
          _lookup(index);
          nlen = _eNameLen;
          out.ensureBytes(at + nlen);
          // over the limit the name is needed only for a new table entry
          if (!over || indexing) {
            out.bytes.setRange(at, at + nlen, _eData);
          }
        }
        vlen = _readString(out, at + nlen);
      }
      int size = nlen + vlen + _fieldOverhead;
      if (!over && list + size <= maxListSize && at + nlen + vlen <= 65535) {
        list += size;
        out._addField(at + nlen, at + nlen, at + nlen + vlen, at);
      } else {
        over = true;
      }
      if (indexing) {
        // copy first: adding the entry can evict the entry the name came from
        if (size <= _max) {
          _insert(out.bytes.sublist(at, at + nlen + vlen), nlen);
        } else {
          _clearTable();
        }
      }
    }
    if (over) throw HpackTooLarge();
  }

  void _insert(Uint8List entry, int nameLen) {
    generation++;
    _entries[_head] = entry;
    _nameLens[_head] = nameLen;
    _head = (_head + 1) % _entries.length;
    _n++;
    _size += entry.length + _fieldOverhead;
    _evict();
  }

  void _evict() {
    while (_size > _max && _n > 0) {
      int slot = (_head - _n + _entries.length) % _entries.length;
      _size -= _entries[slot]!.length + _fieldOverhead;
      _entries[slot] = null;
      _n--;
    }
  }

  void _clearTable() {
    generation++;
    for (int i = 0; i < _entries.length; i++) {
      _entries[i] = null;
    }
    _n = 0;
    _size = 0;
  }

  /// The entry at [index]: 1 to 61 is the static table, 62 and up the dynamic table, newest first.
  void _lookup(int index) {
    if (index == 0) throw HpackException('index 0');
    if (index <= 61) {
      _eData = _staticData[index - 1];
      _eNameLen = _staticNameLen[index - 1];
      return;
    }
    int i = index - 62;
    if (i >= _n) throw HpackException('index past the table');
    int slot = (_head - 1 - i + _entries.length) % _entries.length;
    _eData = _entries[slot]!;
    _eNameLen = _nameLens[slot];
  }

  /// An integer with an N-bit prefix (RFC 7541 5.1). The flag bits above the
  /// prefix are ignored. Over 2^32 - 1 is an error, so nothing wraps.
  int _readInt(int prefix) {
    int mask = (1 << prefix) - 1;
    if (_pos >= _end) throw HpackException('truncated integer');
    int value = _block[_pos++] & mask;
    if (value < mask) return value;
    int shift = 0;
    while (true) {
      if (_pos >= _end) throw HpackException('truncated integer');
      int b = _block[_pos++];
      value += (b & 0x7f) << shift;
      if (b & 0x80 == 0) break;
      shift += 7;
      // 5 bytes after the prefix hold 35 bits; more is never needed
      if (shift > 28) throw HpackException('integer overflow');
    }
    if (value > 0xffffffff) throw HpackException('integer overflow');
    return value;
  }

  /// A string literal (RFC 7541 5.2), written to out.bytes[at...]. Gives its length.
  int _readString(HpackFields out, int at) {
    if (_pos >= _end) throw HpackException('truncated string');
    bool huffman = _block[_pos] & 0x80 != 0;
    int len = _readInt(7);
    if (len > _end - _pos) throw HpackException('string past the end');
    int from = _pos;
    _pos += len;
    if (!huffman) {
      out.ensureBytes(at + len);
      out.bytes.setRange(at, at + len, _block, from);
      return len;
    }
    out.ensureBytes(at + len * 2);
    Uint8List dst = out.bytes;
    Uint8List? last = _last;
    if (last != null && len == _lastIn && _repeats(last, from, len)) {
      int n = _lastOut;
      dst.setRange(at, at + n, last, len);
      return n;
    }
    int n = huffmanDecode(_block, from, from + len, dst, at);
    if (n < 0) throw HpackException('bad Huffman string');
    if (len <= _lastMax) {
      // decoded text is at most 8/5 of the encoded bytes
      last ??= _last = Uint8List(_lastMax * 3);
      last.setRange(0, len, _block, from);
      last.setRange(len, len + n, dst, at);
      _lastIn = len;
      _lastOut = n;
    }
    return n;
  }

  /// true when _block[from, from + len) is the encoded string in [last]
  bool _repeats(Uint8List last, int from, int len) {
    Uint8List block = _block;
    for (int i = 0; i < len; i++) {
      if (block[from + i] != last[i]) return false;
    }
    return true;
  }
}

/// Fields with no state: the static table only, no Huffman. [HpackTable]
/// adds the dynamic table for the fields that answers repeat.
///
/// ponytail: no Huffman; add it when header bytes show up in a benchmark.
abstract final class HpackEncoder {
  /// most bytes [writeField] may write for this field
  static int fieldBound(String name, String value) {
    // index (2) + name length (6) + value length (6) + the text
    return 14 + name.length + value.length;
  }

  /// Writes one field (name is lower-case ASCII; value code units are 0-255) at out[at]; returns the new end.
  /// The caller made sure out has fieldBound bytes free.
  ///
  /// - name and value in the static table: indexed (1 byte)
  /// - only the name in it: literal without indexing, with the indexed name
  /// - else: literal without indexing, with a new name
  /// - a secret name (cookie ...): never indexed (RFC 7541 7.1.3)
  ///
  /// With [indexing], a literal asks the peer to keep the field in its
  /// dynamic table (not for a secret name).
  static int writeField(
    Uint8List out,
    int at,
    String name,
    String value, {
    bool indexing = false,
  }) {
    bool never = _secret(name);
    int nameIndex = 0;
    List<int>? same = _staticByName[name];
    if (same != null) {
      for (int i = 0; i < same.length; i++) {
        int index = same[i];
        if (!never && _staticValues[index - 1] == value) {
          return _writeInt(out, at, index, 7, 0x80);
        }
      }
      nameIndex = same[0];
    }
    if (indexing && !never) {
      at = _writeInt(out, at, nameIndex, 6, 0x40);
    } else {
      at = _writeInt(out, at, nameIndex, 4, never ? 0x10 : 0x00);
    }
    if (nameIndex == 0) {
      at = _writeString(out, at, name);
    }
    return _writeString(out, at, value);
  }

  /// true when name and value are one entry of the static table
  static bool inStatic(String name, String value) {
    List<int>? same = _staticByName[name];
    if (same == null) return false;
    for (int i = 0; i < same.length; i++) {
      if (_staticValues[same[i] - 1] == value) return true;
    }
    return false;
  }

  /// `:status` for [status]: an indexed static entry for 200, 204, 206, 304, 400, 404, 500, else literal.
  /// At most 5 bytes.
  static int writeStatus(Uint8List out, int at, int status) {
    int index = switch (status) {
      200 => 8,
      204 => 9,
      206 => 10,
      304 => 11,
      400 => 12,
      404 => 13,
      500 => 14,
      _ => 0,
    };
    if (index != 0) {
      out[at] = 0x80 | index;
      return at + 1;
    }
    // literal without indexing, name index 8 (:status), 3 digits
    out[at] = 0x08;
    out[at + 1] = 3;
    out[at + 2] = 0x30 + (status ~/ 100) % 10;
    out[at + 3] = 0x30 + (status ~/ 10) % 10;
    out[at + 4] = 0x30 + status % 10;
    return at + 5;
  }

  /// `content-length: [n]`: a literal without indexing, with the static
  /// name (28), and the digits written straight in. At most 23 bytes.
  static int writeLength(Uint8List out, int at, int n) {
    out[at] = 0x0f; // 4-bit prefix full: 15 + 13 = 28
    out[at + 1] = 13;
    int digits = 1;
    for (int v = n; v >= 10; v ~/= 10) {
      digits++;
    }
    out[at + 2] = digits;
    int end = at + 3 + digits;
    for (int i = end - 1; i >= at + 3; i--) {
      out[i] = 0x30 + n % 10;
      n ~/= 10;
    }
    return end;
  }

  /// A header that holds a secret: with a compression table, an attacker could guess it from the sizes (RFC 7541 7.1).
  static bool _secret(String name) {
    return name == 'set-cookie' ||
        name == 'cookie' ||
        name == 'authorization' ||
        name == 'proxy-authorization';
  }

  /// An integer with an N-bit prefix and the [flags] bits above it.
  static int _writeInt(
    Uint8List out,
    int at,
    int value,
    int prefix,
    int flags,
  ) {
    int mask = (1 << prefix) - 1;
    if (value < mask) {
      out[at++] = flags | value;
      return at;
    }
    out[at++] = flags | mask;
    value -= mask;
    while (value >= 0x80) {
      out[at++] = 0x80 | (value & 0x7f);
      value >>= 7;
    }
    out[at++] = value;
    return at;
  }

  /// A plain (not Huffman) string literal.
  static int _writeString(Uint8List out, int at, String s) {
    at = _writeInt(out, at, s.length, 7, 0);
    for (int i = 0; i < s.length; i++) {
      out[at++] = s.codeUnitAt(i);
    }
    return at;
  }
}

/// The first static index of each name, by the hash of the name.
final Map<int, int> _staticByHash = <int, int>{
  for (int i = _staticNames.length; i > 0; i--)
    _hash(_staticData[i - 1], 0, _staticNameLen[i - 1]): i,
};

int _hash(Uint8List b, int from, int to) {
  int hash = 0;
  for (int i = from; i < to; i++) {
    hash = (hash * 31 + b[i]) & 0x3fffffff;
  }
  return hash;
}

/// [HpackEncoder] for fields that are bytes already, with no `String` in
/// between. It does not look for a value in the static table.
abstract final class HpackBytes {
  /// Static indexes for the fields that each request has.
  static const int authority = 1;
  static const int method = 2;
  static const int path = 4;

  /// The static names of [HpackEncoder]'s secret fields.
  static final Set<int> _secret = <int>{
    for (int i = 1; i <= _staticNames.length; i++)
      if (HpackEncoder._secret(_staticNames[i - 1])) i,
  };

  /// Writes the name src[from, nameEnd), in lower case, and the value
  /// src[valueFrom, to) at out[at]: the new end. It takes at most 13 bytes
  /// more than the text.
  static int writeField(
    Uint8List out,
    int at,
    Uint8List src,
    int from,
    int nameEnd,
    int valueFrom,
    int to,
  ) {
    int index = _staticByHash[_hash(src, from, nameEnd)] ?? 0;
    if (index != 0) {
      Uint8List data = _staticData[index - 1];
      bool same = _staticNameLen[index - 1] == nameEnd - from;
      for (int i = from; same && i < nameEnd; i++) {
        same = data[i - from] == src[i];
      }
      if (!same) index = 0;
    }
    int flags = _secret.contains(index) ? 0x10 : 0;
    at = HpackEncoder._writeInt(out, at, index, 4, flags);
    if (index == 0) at = _writeString(out, at, src, from, nameEnd);
    return _writeString(out, at, src, valueFrom, to);
  }

  /// [writeField] for the static name [index].
  static int writeNamed(
    Uint8List out,
    int at,
    int index,
    Uint8List src,
    int from,
    int to,
  ) => _writeString(
    out,
    HpackEncoder._writeInt(out, at, index, 4, 0),
    src,
    from,
    to,
  );

  /// Writes the entry [index] of the static table, name and value.
  static int writeStatic(Uint8List out, int at, int index) {
    out[at] = 0x80 | index;
    return at + 1;
  }

  static int _writeString(
    Uint8List out,
    int at,
    Uint8List src,
    int from,
    int to,
  ) {
    int n = to - from;
    at = HpackEncoder._writeInt(out, at, n, 7, 0);
    out.setRange(at, at + n, src, from);
    return at + n;
  }
}

/// Our side of the dynamic table that the peer keeps for our headers
/// (one per connection). A field goes in on its first use, and after that
/// it is one byte. The caller gives only fields that most answers repeat.
///
/// No eviction: a field that does not fit goes as a literal. Thus the index
/// of an entry changes only by our own inserts.
/// ponytail: no eviction; evict the oldest when apps fill the table with
/// fields that do not repeat.
final class HpackTable {
  /// we use at most this much of the peer's table
  static const int maxSize = 4096;

  int _max = maxSize;
  int _size = 0;

  /// entries since the last clear
  int _n = 0;

  /// name, then value: the insert number of the entry (0 is the oldest)
  final Map<String, Map<String, int>> _entries = <String, Map<String, int>>{};

  /// a size update to send at the start of the next block
  bool _update = false;

  /// Changes on each insert and clear: the same fields encode to the same
  /// bytes only while it stays the same.
  int generation = 0;

  /// The SETTINGS_HEADER_TABLE_SIZE of the peer. A smaller size clears
  /// the table on both sides (RFC 7541 4.2).
  void setMax(int max) {
    if (max > maxSize) max = maxSize;
    if (max == _max) return;
    _max = max;
    _entries.clear();
    _size = 0;
    _n = 0;
    _update = true;
    generation++;
  }

  /// Writes the size update that a new peer size needs, at the start of a
  /// header block. Returns the new end (at most 6 bytes).
  int start(Uint8List out, int at) {
    if (!_update) return at;
    _update = false;
    // 0 first: the peer empties its table, as we did
    at = HpackEncoder._writeInt(out, at, 0, 5, 0x20);
    return HpackEncoder._writeInt(out, at, _max, 5, 0x20);
  }

  /// Writes one field: indexed when the peer has it, else a literal that
  /// it keeps when there is room. The caller made sure out has
  /// HpackEncoder.fieldBound bytes free.
  int writeField(Uint8List out, int at, String name, String value) {
    Map<String, int>? values = _entries[name];
    int? k = values?[value];
    if (k != null) {
      return HpackEncoder._writeInt(out, at, 62 + _n - 1 - k, 7, 0x80);
    }
    int size = name.length + value.length + _fieldOverhead;
    if (_size + size > _max ||
        HpackEncoder._secret(name) ||
        HpackEncoder.inStatic(name, value)) {
      return HpackEncoder.writeField(out, at, name, value);
    }
    _size += size;
    generation++;
    (values ?? (_entries[name] = <String, int>{}))[value] = _n++;
    return HpackEncoder.writeField(out, at, name, value, indexing: true);
  }
}
