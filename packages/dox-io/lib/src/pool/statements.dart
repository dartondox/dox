/// The prepared statements of a connection that moves between isolates.
///
/// They stay in one block of native memory, so a move costs the same for one
/// statement and for 500. The keeper owns the block, like the socket: it adds
/// what a link prepared, and frees it. Only the link that has the connection
/// uses it in between.
///
/// A record has 7 numbers of 64 bits: its size, the key, the last use (-1: the
/// server does not have it any more), and the lengths of the SQL, `binary`
/// (-1: null), the name and the head (what the driver keeps of the result
/// columns). Then these bytes. The size is a multiple of 8.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

const int _head = 7 * 8;

/// The block of the keeper.
final class StatementLog {
  Pointer<Uint8> _memory = nullptr;
  int _room = 0;
  int _length = 0;

  /// for the [MovedStatements] of the next link
  int get address => _memory.address;
  int get length => _length;

  /// Adds the [records] of [MovedStatements.record]. No link uses the block now.
  void add(Uint8List records) {
    if (records.isEmpty) return;
    if (records.length % 8 != 0) throw ArgumentError.value(records.length);
    if (_length + records.length > _room) {
      // first the place of those that are gone
      _compact();
      _grow(_length + records.length);
    }
    _memory.asTypedList(_room).setAll(_length, records);
    _length += records.length;
  }

  void _grow(int need) {
    if (need <= _room) return;
    int room = need > 2 * _room ? need : 2 * _room;
    Pointer<Uint8> memory = malloc<Uint8>(room);
    if (_length > 0) {
      memory.asTypedList(room).setAll(0, _memory.asTypedList(_length));
    }
    malloc.free(_memory);
    _memory = memory;
    _room = room;
  }

  void _compact() {
    if (_length == 0) return;
    Uint8List bytes = _memory.asTypedList(_length);
    Int64List words = _memory.cast<Int64>().asTypedList(_length >> 3);
    int to = 0;
    for (int at = 0; at < _length;) {
      int size = words[at >> 3];
      if (size < _head || at + size > _length) throw StateError('bad record');
      if (words[(at >> 3) + 2] >= 0) {
        if (to < at) bytes.setRange(to, to + size, bytes, at);
        to += size;
      }
      at += size;
    }
    _length = to;
  }

  void free() {
    malloc.free(_memory);
    _memory = nullptr;
    _room = _length = 0;
  }
}

/// The block as the link sees it that has the connection now. A statement is
/// named by its place.
final class MovedStatements {
  MovedStatements(int address, int length)
    : _bytes = Pointer<Uint8>.fromAddress(address).asTypedList(length),
      _words = Pointer<Int64>.fromAddress(address).asTypedList(length >> 3);

  final Uint8List _bytes;
  final Int64List _words;

  /// The place of [key], or -1.
  // ponytail: looks at each record, and only for a statement that this link did
  // not use yet. There are few more than 512.
  int find(int key) {
    for (int at = 0; at < _bytes.length; at = next(at)) {
      if (_words[(at >> 3) + 1] == key && isLive(at)) return at;
    }
    return -1;
  }

  int next(int at) => at + _words[at >> 3];
  int get end => _bytes.length;

  int key(int at) => _words[(at >> 3) + 1];
  int used(int at) => _words[(at >> 3) + 2];
  bool isLive(int at) => used(at) >= 0;
  void use(int at, int used) => _words[(at >> 3) + 2] = used;

  /// The server does not have it any more.
  void remove(int at) => use(at, -1);

  bool isFor(int at, Uint8List sql, Uint8List? binary) {
    int size = _words[(at >> 3) + 3];
    int flags = _words[(at >> 3) + 4];
    if (size != sql.length || flags != (binary?.length ?? -1)) return false;
    int from = at + _head;
    for (int i = 0; i < size; i++) {
      if (_bytes[from + i] != sql[i]) return false;
    }
    from += size;
    for (int i = 0; i < flags; i++) {
      if (_bytes[from + i] != binary![i]) return false;
    }
    return true;
  }

  // Copies: the block is of others after the next move.

  Uint8List name(int at) {
    int from = _nameAt(at);
    return _bytes.sublist(from, from + _words[(at >> 3) + 5]);
  }

  Uint8List head(int at) {
    int from = _nameAt(at) + _words[(at >> 3) + 5];
    return _bytes.sublist(from, from + _words[(at >> 3) + 6]);
  }

  int _nameAt(int at) {
    int flags = _words[(at >> 3) + 4];
    return at + _head + _words[(at >> 3) + 3] + (flags < 0 ? 0 : flags);
  }

  /// For [StatementLog.add].
  static Uint8List record(
    int key,
    int used,
    Uint8List sql,
    Uint8List? binary,
    Uint8List name,
    Uint8List head,
  ) {
    int size = _head + sql.length + name.length + head.length;
    size = (size + (binary?.length ?? 0) + 7) & ~7;
    Uint8List out = Uint8List(size);
    Int64List.sublistView(out, 0, _head)
      ..[0] = size
      ..[1] = key
      ..[2] = used
      ..[3] = sql.length
      ..[4] = binary?.length ?? -1
      ..[5] = name.length
      ..[6] = head.length;
    int at = _head;
    for (Uint8List? part in <Uint8List?>[sql, binary, name, head]) {
      if (part == null) continue;
      out.setAll(at, part);
      at += part.length;
    }
    return out;
  }
}
