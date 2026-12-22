/// Closes the sockets of an isolate that died.
///
/// Only for the Dox packages: the API can change in each version.
library;

import 'dart:ffi';

import 'package:dox_io/libc.dart' as c;
import 'package:ffi/ffi.dart';

/// The descriptors that this isolate has open, in native memory. The OS
/// does not close them when an isolate dies: a listening socket would then
/// get connections that no one serves. The helper of a `Waker`, which
/// outlives the isolate, closes them.
///
/// `accept` and `openFile` add their descriptors. Add a socket that will listen
/// yourself, before it does: `Isolate.kill` stops the isolate also between two
/// calls of code with no `await`. A socket with a finalizer (`closer`) must not be in here: it
/// would close two times.
///
/// One bit for each descriptor. Only the isolate itself writes it, and the
/// helper reads it only after that isolate ended, so there is no lock.
abstract final class OpenFds {
  /// the address of the bits, and their count in words of 64 bits
  static final Pointer<Int64> _head = calloc<Int64>(2);

  /// what [closeAll] needs
  static int get address => _head.address;

  static Pointer<Int64> _bits = nullptr;
  static int _words = 0;

  // a SOCKET of Windows is a multiple of 4
  static final int _shift = c.isWindows ? 2 : 0;

  static void add(int fd) {
    int bit = fd >> _shift;
    int word = bit >> 6;
    if (word >= _words) _grow(word);
    _bits[word] |= 1 << (bit & 63);
  }

  /// Call it before the close: after it, the OS can give [fd] to another
  /// isolate.
  static void remove(int fd) {
    if (fd < 0) return;
    int bit = fd >> _shift;
    int word = bit >> 6;
    if (word < _words) _bits[word] &= ~(1 << (bit & 63));
  }

  static void _grow(int word) {
    int words = _words == 0 ? 16 : _words;
    while (words <= word) {
      words *= 2;
    }
    Pointer<Int64> bits = calloc<Int64>(words);
    for (int i = 0; i < _words; i++) {
      bits[i] = _bits[i];
    }
    // the new bits first: the isolate can die between two of these lines
    Pointer<Int64> old = _bits;
    _head[0] = bits.address;
    _head[1] = words;
    _bits = bits;
    _words = words;
    if (old != nullptr) calloc.free(old);
  }

  /// For the helper of an isolate that ended: closes all that is open in
  /// the table at [address], and frees the table.
  static void closeAll(int address) {
    Pointer<Int64> head = Pointer<Int64>.fromAddress(address);
    Pointer<Int64> bits = Pointer<Int64>.fromAddress(head[0]);
    for (int word = 0; word < head[1]; word++) {
      int open = bits[word];
      for (int bit = 0; open != 0; bit++, open >>>= 1) {
        if (open & 1 != 0) c.closeSocket((word * 64 + bit) << _shift);
      }
    }
    if (bits != nullptr) calloc.free(bits);
    calloc.free(head);
  }
}
