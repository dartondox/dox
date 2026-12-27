/// Closes the sockets of an isolate that died.
///
/// Only for the Dox packages: the API can change in each version.
library;

import 'dart:ffi';
import 'dart:io' show sleep;

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/waker.dart';
import 'package:ffi/ffi.dart';

/// The descriptors that this isolate has open, in native memory. The OS
/// does not close them when an isolate dies: a listening socket would then
/// get connections that no one serves. The helper of a `Waker`, which
/// outlives the isolate, closes them.
///
/// `socket`, `accept` and `openFile` add their descriptors (Windows: only
/// `accept`, add a socket that will listen yourself, before it does).
/// `Isolate.kill` stops the isolate also between two calls of code with no
/// `await`. A descriptor with a native finalizer (`nativeCloser`) must not be in
/// here: it would close two times.
///
/// One bit for each descriptor. Only the isolate itself writes it, and the
/// helper reads it only after that isolate ended, so there is no lock.
///
/// Linux and macOS: [fresh] has the descriptor that a call of the OS just made,
/// or that closes now, see `keep`. It can also be in the bits: it is one owner.
///
/// A socket that listens belongs to `nativeCloser`, see [hand].
abstract final class OpenFds {
  /// The address of the bits, their count in words of 64 bits, [fresh], the
  /// mark that the isolate ended, and the descriptor of [hand]. Not freed on
  /// Linux and macOS: a helper that stops can still look at it.
  static final Pointer<Int64> _head = _newHead();

  static Pointer<Int64> _newHead() {
    Pointer<Int64> head = calloc<Int64>(5);
    head[2] = head[4] = -1;
    // looked up now, and not between a call of the OS and its [keep]
    if (!c.isWindows) c.keep((head + 2).cast(), -1, 1);
    return head;
  }

  /// what [closeAll] needs
  static int get address => _head.address;

  /// Linux and macOS: not 0 after the native finalizers of the isolate ran
  static Pointer<Int64> endMark(int address) =>
      Pointer<Int64>.fromAddress(address) + 3;

  static final Pointer<Int32> _fresh = (_head + 2).cast();

  /// Linux and macOS: give the result of a call that makes a descriptor to it
  /// with `keep`, in the next statement. Then [add] it.
  static Pointer<Int32> get fresh {
    if (!_guarded) guard();
    return _fresh;
  }

  static bool _guarded = false;

  /// Linux and macOS: starts the helper when there is none. A
  /// `SocketException` when the process has no file left.
  static void guard() {
    if (_guarded) return;
    Waker.guard();
    _guarded = true;
  }

  /// The helper did not start.
  static void unguard() => _guarded = false;

  /// For the helper: true when it can stop, because nothing is open. The next
  /// descriptor starts another one.
  static bool leave() {
    for (int word = 0; word < _words; word++) {
      if (_bits[word] != 0) return false;
    }
    _guarded = false;
    return true;
  }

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

  static bool has(int fd) {
    int bit = fd >> _shift;
    int word = bit >> 6;
    return fd >= 0 && word < _words && _bits[word] & 1 << (bit & 63) != 0;
  }

  /// Call it before the close: after it, the OS can give [fd] to another
  /// isolate.
  static void remove(int fd) {
    if (fd < 0) return;
    int bit = fd >> _shift;
    int word = bit >> 6;
    if (word < _words) _bits[word] &= ~(1 << (bit & 63));
  }

  /// The socket [fd] goes from the table to `nativeCloser` or back. Attach or
  /// detach it next, and then call [handed].
  ///
  /// A kill can come before or after that step, and nothing in memory says
  /// which. So the socket has a mark in here. The helper looks for it after all
  /// native finalizers ran: when [fd] still has it, no finalizer closed it.
  /// Only for a socket that never listened: an accepted client gets the mark of
  /// its listener on Linux.
  static void hand(int fd) {
    if (!c.isWindows) {
      c.mark(fd, address);
      _head[4] = fd;
      if (_fresh.value == fd) _fresh.value = -1;
    }
    remove(fd);
  }

  static void handed(int fd) {
    if (c.isWindows) return;
    _head[4] = -1;
    c.mark(fd, 0);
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
    int fresh = (head + 2).cast<Int32>().value;
    int handed = head[4];
    if (handed == fresh) handed = -1;
    for (int word = 0; word < head[1]; word++) {
      int open = bits[word];
      for (int bit = 0; open != 0; bit++, open >>>= 1) {
        if (open & 1 == 0) continue;
        int fd = (word * 64 + bit) << _shift;
        if (fd == fresh) fresh = -1;
        if (fd == handed) handed = -1;
        c.closeSocket(fd);
      }
    }
    if (fresh >= 0) c.closeSocket(fresh);
    if (!c.isWindows && handed >= 0) {
      while (head[3] == 0) {
        sleep(const Duration(microseconds: 200));
      }
      if (c.hasMark(handed, address)) c.closeSocket(handed);
    }
    if (bits != nullptr) calloc.free(bits);
    if (c.isWindows) calloc.free(head);
  }
}
