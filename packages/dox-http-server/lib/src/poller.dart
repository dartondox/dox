import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_http_server/src/libc.dart' as c;
import 'package:ffi/ffi.dart';

/// The readiness API of the OS, level triggered: epoll on Linux, kqueue on
/// macOS. Interest and events are epoll bits ([c.epollIn], [c.epollOut]);
/// kqueue's filters are turned into them. All calls are leaf calls that
/// never block, except [waitBlocking] (for the waker isolate).
final class Poller {
  Poller() : fd = c.isMac ? _kqueue() : c.epollCreate1(c.sockCloExec) {
    if (fd < 0) {
      throw StateError('dox_http_server: no poller (errno ${c.errno()})');
    }
    if (c.isMac) c.nonBlocking(fd);
  }

  final int fd;

  /// most events one [waitNow] gives
  static const int max = 256;

  /// the events of the last [waitNow]
  final Uint8List _events = Uint8List(max * _kevSize);
  late final ByteData _ev = ByteData.sublistView(_events);
  final Uint8List _change = Uint8List(2 * _kevSize);
  late final ByteData _ch = ByteData.sublistView(_change);

  /// [file] wants [events] (0: none). [add] the first time.
  void set(int file, int events, {bool add = false}) {
    if (!c.isMac) {
      c.setEvent(_change, events, file);
      c.epollCtl(
        fd,
        add ? c.epollCtlAdd : c.epollCtlMod,
        file,
        _change.address,
      );
      return;
    }
    // both filters every time: a disabled filter stays added (no ENOENT)
    _kev(_ch, 0, file, _read, events & c.epollIn != 0 ? _on : _off);
    _kev(_ch, 1, file, _write, events & c.epollOut != 0 ? _on : _off);
    _kevent(fd, _change.address, 2, nullptr, 0, nullptr);
  }

  /// [file] is ready once, then it is off until [oneShot] again (the
  /// waker's arm). epoll needs an add the first time.
  void oneShot(int file, {bool add = false}) {
    if (!c.isMac) {
      c.setEvent(_change, c.epollIn | c.epollOneShot, file);
      c.epollCtl(
        fd,
        add ? c.epollCtlAdd : c.epollCtlMod,
        file,
        _change.address,
      );
      return;
    }
    _kev(_ch, 0, file, _read, _on | _evOneShot);
    _kevent(fd, _change.address, 1, nullptr, 0, nullptr);
  }

  /// The ready files, without waiting: the count. Read each with [fdAt]
  /// and [eventsAt].
  int waitNow() {
    if (!c.isMac) return c.epollWaitNow(fd, _events.address, max, 0);
    int n = _kevent(fd, nullptr, 0, _events.address, max, _zero.address);
    return n < 0 ? 0 : n;
  }

  int fdAt(int i) => c.isMac
      ? _ev.getUint64(i * _kevSize, Endian.host)
      : _ev.getInt32(i * c.eventSize + c.eventDataAt, Endian.host);

  int eventsAt(int i) {
    if (!c.isMac) return _ev.getUint32(i * c.eventSize, Endian.host);
    return _macEvents(_ev, i * _kevSize);
  }

  // ---- the waker's stop: an eventfd (Linux), a user event (macOS) ----

  /// Adds a stop event: [stop] makes [waitBlocking] report [stopId]. The
  /// eventfd to close later, or -1.
  int addStop() {
    if (!c.isMac) {
      int efd = c.eventfd(0, c.sockNonBlock | c.sockCloExec);
      c.setEvent(_change, c.epollIn, efd);
      c.epollCtl(fd, c.epollCtlAdd, efd, _change.address);
      _stopFd = efd;
      return efd;
    }
    _kev(_ch, 0, _userId, _user, _evAdd | _evClear);
    _kevent(fd, _change.address, 1, nullptr, 0, nullptr);
    return -1;
  }

  int _stopFd = -1;

  /// what [waitBlocking] gives for the stop event
  int get stopId => c.isMac ? _userId : _stopFd;

  void stop() {
    if (!c.isMac) {
      Uint8List one = Uint8List(8)..[0] = 1;
      c.write(_stopFd, one.address, 8);
      return;
    }
    _kev(_ch, 0, _userId, _user, 0, fflags: _noteTrigger);
    _kevent(fd, _change.address, 1, nullptr, 0, nullptr);
  }

  /// For the waker isolate: waits up to 1 s on poller [fd] and writes the
  /// ids of what came (files, or the stop id) to [ids]: their count, or -1
  /// on an error. Not a leaf call: the VM runs on while it waits.
  /// [buf] is native memory of [bufSize] bytes, [ids] holds 2.
  static int waitBlocking(int fd, Pointer<Uint8> buf, Pointer<Int64> ids) {
    if (!c.isMac) {
      int n = c.epollWaitBlocking(fd, buf, 2, 1000);
      for (int i = 0; i < n; i++) {
        ids[i] = (buf + i * c.eventSize + c.eventDataAt).cast<Int32>().value;
      }
      return n;
    }
    Pointer<Int64> second = buf.cast<Int64>() + 8; // a timespec after 2 kevents
    second[0] = 1;
    second[1] = 0;
    int n = _keventBlocking(fd, nullptr, 0, buf, 2, second.cast());
    for (int i = 0; i < n; i++) {
      ids[i] = (buf + i * _kevSize).cast<Int64>().value;
    }
    return n;
  }

  /// bytes for [waitBlocking]'s buf
  static const int bufSize = 2 * _kevSize + 16;

  void close() => c.close(fd);
}

// ---- kqueue (macOS) ----

/// `struct kevent` on 64-bit macOS: ident 8, filter 2, flags 2, fflags 4,
/// data 8, udata 8
const int _kevSize = 32;
const int _read = -1; // EVFILT_READ
const int _write = -2; // EVFILT_WRITE
const int _user = -10; // EVFILT_USER
const int _evAdd = 0x1;
const int _evEnable = 0x4;
const int _evDisable = 0x8;
const int _evOneShot = 0x10;
const int _evClear = 0x20;
const int _evError = 0x4000;
const int _evEof = 0x8000;
const int _on = _evAdd | _evEnable;
const int _off = _evAdd | _evDisable;
const int _noteTrigger = 0x01000000;

/// the id of the stop event (no file has it)
const int _userId = 0x7fffffff;

/// a timeout of 0
final Uint8List _zero = Uint8List(16);

void _kev(
  ByteData d,
  int i,
  int ident,
  int filter,
  int flags, {
  int fflags = 0,
}) {
  int at = i * _kevSize;
  d.setUint64(at, ident, Endian.host);
  d.setInt16(at + 8, filter, Endian.host);
  d.setUint16(at + 10, flags, Endian.host);
  d.setUint32(at + 12, fflags, Endian.host);
  d.setInt64(at + 16, 0, Endian.host);
  d.setUint64(at + 24, 0, Endian.host);
}

int _macEvents(ByteData d, int at) {
  int filter = d.getInt16(at + 8, Endian.host);
  int flags = d.getUint16(at + 10, Endian.host);
  if (flags & _evError != 0) return c.epollErr;
  int eof = flags & _evEof != 0 ? c.epollHup : 0;
  return (filter == _write ? c.epollOut : c.epollIn) | eof;
}

@Native<Int32 Function()>(symbol: 'kqueue', isLeaf: true)
external int _kqueue();

@Native<
  Int32 Function(
    Int32,
    Pointer<Uint8>,
    Int32,
    Pointer<Uint8>,
    Int32,
    Pointer<Uint8>,
  )
>(symbol: 'kevent', isLeaf: true)
external int _kevent(
  int kq,
  Pointer<Uint8> changes,
  int nChanges,
  Pointer<Uint8> events,
  int nEvents,
  Pointer<Uint8> timeout,
);

@Native<
  Int32 Function(
    Int32,
    Pointer<Uint8>,
    Int32,
    Pointer<Uint8>,
    Int32,
    Pointer<Uint8>,
  )
>(symbol: 'kevent')
external int _keventBlocking(
  int kq,
  Pointer<Uint8> changes,
  int nChanges,
  Pointer<Uint8> events,
  int nEvents,
  Pointer<Uint8> timeout,
);

/// for [Poller.waitBlocking]'s callers
Pointer<Uint8> pollerBuffer() => calloc<Uint8>(Poller.bufSize);
