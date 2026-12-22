/// The readiness API of the OS: which sockets can read or write now.
///
/// Only for the Dox packages: the API can change in each version.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/open_fds.dart';

/// The readiness API of the OS, level triggered: epoll on Linux, kqueue on
/// macOS, WSAPoll on Windows. Interest and events are epoll bits
/// ([c.epollIn], [c.epollOut]); kqueue's filters are turned into them. All
/// calls are leaf calls that never block, except [waitBlocking] (for the
/// helper of a `Waker`).
///
/// A poller that nothing uses is closed, also when its isolate ends.
final class Poller implements Finalizable {
  /// A `SocketException` when the process has no file left.
  factory Poller() {
    if (c.isWindows) {
      // every socket sets it, for the helper
      return Poller._(c.createEvent(nullptr, 1, 0, nullptr));
    }
    int fd = _make(OpenFds.fresh);
    if (fd < 0) throw c.noFile('poller', -fd);
    Poller poller = Poller._(fd);
    c.closer.attach(poller, c.token(fd), detach: poller);
    return poller;
  }

  Poller._(this.fd) {
    if (c.isMac) c.nonBlocking(fd);
  }

  /// Linux and macOS, for the helper of a `Waker`, which closes it: the fd is
  /// also in [to], from its first moment on.
  factory Poller.keptIn(Pointer<Int32> to) {
    int fd = _make(to);
    return fd < 0 ? throw c.noFile('poller', -fd) : Poller._(fd);
  }

  /// The fd, or minus the error.
  static int _make(Pointer<Int32> to) {
    int fd = -1;
    // the second call says the same error, see [c.callError]
    for (int i = 0; fd < 0 && i < 2; i++) {
      if (c.isMac) {
        fd = _kqueue();
        c.keep(to, fd, 1);
      } else {
        int flags = c.sockCloExec;
        fd = c.epollCreate1(flags);
        c.keep(to, fd, 1);
      }
    }
    if (fd >= 0) return fd;
    int error = c.callError();
    return error > 0 ? -error : -1;
  }

  /// the epoll or kqueue fd; on Windows the event object (a HANDLE) that
  /// any socket event sets. The helper of the `Waker` closes the event.
  final int fd;

  /// most events one [waitNow] gives
  static const int max = 256;

  /// the events of the last [waitNow]
  final Uint8List _events = Uint8List(max * _kevSize);
  late final ByteData _ev = ByteData.sublistView(_events);
  final Uint8List _change = Uint8List(3 * _kevSize);
  late final ByteData _ch = ByteData.sublistView(_change);

  /// How many times each fd was added. The OS keeps the count with the fd and
  /// gives it back with each event: [fdAt] drops an event with an old one.
  ///
  /// The OS gives the number of a closed file to the next one. On Linux, epoll
  /// also goes on with a closed file while a process that just forked still has
  /// a copy of it. Its events must not go to the new file. This costs no call
  /// at the close; an EPOLL_CTL_DEL would be one more for each file.
  Uint32List _added = Uint32List(c.isWindows ? 0 : 256);

  void _countAdd(int file) {
    if (file >= _added.length) {
      _added = Uint32List(file * 2)..setAll(0, _added);
    }
    _added[file]++;
  }

  /// [file] wants [events] (0: none, but an error or a hang-up still comes on
  /// Linux and Windows, see [ignore]). [c.epollRdHup] with no [c.epollIn]: only
  /// the end of the stream, not the bytes (Windows gives it always). [add] the
  /// first time. Windows: with
  /// [select] off the socket does not set the event of this poller (a socket
  /// that several pollers share sets its own event).
  void set(int file, int events, {bool add = false, bool select = true}) {
    if (c.isWindows) return _winSet(file, events, select);
    if (add) _countAdd(file);
    int use = _added[file];
    if (!c.isMac) {
      c.setEvent(_change, events, file, use);
      c.epollCtl(
        fd,
        add ? c.epollCtlAdd : c.epollCtlMod,
        file,
        _change.address,
      );
      return;
    }
    // both filters every time: a disabled filter stays added (no ENOENT)
    _kev(_ch, 0, file, _read, events & c.epollIn != 0 ? _on : _off, use);
    _kev(_ch, 1, file, _write, events & c.epollOut != 0 ? _on : _off, use);
    int changes = 2;
    if (events & c.epollRdHup != 0) {
      // Only the end, for a file whose bytes nobody reads now. EV_CLEAR: one
      // event for the end, and one more when an error comes after it. With
      // [_read], a full Unix socket would be ready always: the kernel does not
      // take a NOTE_LOWAT that is higher than the buffer.
      int flags = (events & c.epollIn != 0 ? _off : _on) | _evClear;
      _kev(_ch, changes++, file, _except, flags, use);
      _ch.setUint32(2 * _kevSize + 12, _noteLowat | _noteOob, Endian.host);
      _ch.setInt64(2 * _kevSize + 16, 0x7fffffff, Endian.host);
    }
    _kevent(fd, _change.address, changes, nullptr, 0, nullptr);
  }

  /// No events at all of [file] any more, also no hang-up. The next [set]
  /// needs `add`.
  void ignore(int file) {
    if (c.isWindows) return remove(file);
    if (c.isMac) {
      set(file, 0);
      _kev(_ch, 0, file, _except, _evDelete);
      _kevent(fd, _change.address, 1, nullptr, 0, nullptr);
      return;
    }
    c.epollCtl(fd, c.epollCtlDel, file, _change.address);
  }

  /// [file] is ready once, then it is off until [oneShot] again (the
  /// arm of a `Waker`). epoll needs an add the first time.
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
    if (c.isWindows) return _winWait();
    if (!c.isMac) return c.epollWaitNow(fd, _events.address, max, 0);
    int n = _kevent(fd, nullptr, 0, _events.address, max, _zero.address);
    return n < 0 ? 0 : n;
  }

  /// The file of event [i], or -1 for an event of a file that was closed.
  int fdAt(int i) {
    if (c.isWindows) return _readyFd[i];
    int file;
    int use;
    if (c.isMac) {
      file = _ev.getUint64(i * _kevSize, Endian.host);
      use = _ev.getUint64(i * _kevSize + 24, Endian.host);
    } else {
      int at = i * c.eventSize + c.eventDataAt;
      file = _ev.getInt32(at, Endian.host);
      use = _ev.getUint32(at + 4, Endian.host);
    }
    return _added[file] == use ? file : -1;
  }

  int eventsAt(int i) {
    if (c.isWindows) return _readyEvents[i];
    if (!c.isMac) return _ev.getUint32(i * c.eventSize, Endian.host);
    return _macEvents(_ev, i * _kevSize);
  }

  /// most ids one [waitBlocking] gives
  static const int waitMax = 16;

  /// For the helper: waits up to [ms] on poller [fd]. Gives the count
  /// of what came (see [waitedId]), or -1 on an error. Not a leaf call: the
  /// VM runs on while it waits. [buf] is native memory of [bufSize] bytes.
  static int waitBlocking(int fd, Pointer<Uint8> buf, int ms) {
    if (!c.isMac) {
      return c.epollWaitBlocking(fd, buf, waitMax, ms);
    }
    // a timespec after the kevents
    Pointer<Int64> time = buf.cast<Int64>() + waitMax * _kevSize ~/ 8;
    time[0] = ms ~/ 1000;
    time[1] = ms % 1000 * 1000000;
    return _keventBlocking(fd, nullptr, 0, buf, waitMax, time.cast());
  }

  /// The file of event [i] of the last [waitBlocking] with [buf].
  static int waitedId(Pointer<Uint8> buf, int i) => c.isMac
      ? (buf + i * _kevSize).cast<Int64>().value
      : (buf + i * c.eventSize + c.eventDataAt).cast<Int32>().value;

  /// bytes for [waitBlocking]'s buf
  static const int bufSize = waitMax * _kevSize + 16;

  void close() {
    // Windows: the helper waits on the event and closes it
    if (c.isWindows) return;
    c.closer.detach(this);
    c.close(fd);
  }

  /// [file] closes. Windows drops it from the list; epoll and kqueue drop a
  /// closed file themselves (see [_added]).
  void remove(int file) {
    if (!c.isWindows) return;
    // its events of this turn are not for the next file with this number
    for (int i = 0; i < _readyCount; i++) {
      if (_readyFd[i] == file) _readyFd[i] = -1;
    }
    int? i = _slot.remove(file);
    if (i == null) return;
    int last = --_count;
    if (i == last) return;
    // the last entry moves into the hole
    _slot[_list.getInt64(last * 16, Endian.host)] = i;
    _fds.setRange(i * 16, i * 16 + 16, _fds, last * 16);
  }

  // ---- Windows: WSAPoll over a list, WSAEventSelect for the helper ----

  /// WSAPOLLFD {SOCKET fd 8; SHORT events 2; SHORT revents 2} (16 bytes
  /// with the padding)
  Uint8List _fds = Uint8List(c.isWindows ? 64 * 16 : 0);
  late ByteData _list = ByteData.sublistView(_fds);
  int _count = 0;
  final Map<int, int> _slot = <int, int>{};
  final Int64List _readyFd = Int64List(max);
  final Int32List _readyEvents = Int32List(max);
  int _readyCount = 0;

  static const int _pollRdNorm = 0x100;
  static const int _pollRdBand = 0x200;
  static const int _pollWrNorm = 0x10;
  static const int _pollErr = 0x1;
  static const int _pollHup = 0x2;
  static const int _pollNval = 0x4;

  void _winSet(int file, int events, bool select) {
    int? i = _slot[file];
    if (i == null) {
      if (_count * 16 == _fds.length) {
        _fds = Uint8List(_fds.length * 2)..setAll(0, _fds);
        _list = ByteData.sublistView(_fds);
      }
      i = _slot[file] = _count++;
      _list.setInt64(i * 16, file, Endian.host);
      // no events of the file that had this slot before
      _list.setInt32(i * 16 + 8, 0, Endian.host);
      // read, write, accept, connect and close set the event
      if (select) c.wsaEventSelect(file, fd, 1 | 2 | 8 | 16 | 32);
    }
    int want =
        (events & c.epollIn != 0 ? _pollRdNorm : 0) |
        (events & c.epollOut != 0 ? _pollWrNorm : 0);
    _list.setInt16(i * 16 + 8, want, Endian.host);
  }

  /// the slot (after slot 0) where the next scan of [_winWait] starts
  int _scanFrom = 0;

  int _winWait() => _readyCount = _winPoll();

  int _winPoll() {
    // before the poll: an event after it sets it again for the helper
    c.resetWinEvent(fd);
    if (_count == 0) return 0;
    int n = c.wsaPoll(_fds.address, _count, 0);
    if (n <= 0) return 0;
    // slot 0 (the first file set, eg. a socket that listens) every time,
    // then the others from where the last scan stopped. WSAPoll
    // keeps no order (epoll and kqueue put a reported socket at the back),
    // so a scan from slot 1 each time never got past [max] ready sockets.
    int got = _winTake(0, 0);
    int rest = _count - 1;
    if (rest <= 0) return got;
    int from = _scanFrom % rest;
    int k = 0;
    for (; k < rest && got < max; k++) {
      got = _winTake(1 + (from + k) % rest, got);
    }
    _scanFrom = (from + k) % rest;
    return got;
  }

  /// adds slot [i] to the ready list at [got] when it has events: the
  /// new count
  int _winTake(int i, int got) {
    int r = _list.getInt16(i * 16 + 10, Endian.host);
    if (r == 0) return got;
    int ev = 0;
    if (r & (_pollRdNorm | _pollRdBand) != 0) ev |= c.epollIn;
    if (r & _pollWrNorm != 0) ev |= c.epollOut;
    if (r & _pollHup != 0) ev |= c.epollHup;
    if (r & (_pollErr | _pollNval) != 0) ev |= c.epollErr;
    _readyFd[got] = _list.getInt64(i * 16, Endian.host);
    _readyEvents[got] = ev;
    return got + 1;
  }
}

// ---- kqueue (macOS) ----

/// `struct kevent` on 64-bit macOS: ident 8, filter 2, flags 2, fflags 4,
/// data 8, udata 8
const int _kevSize = 32;
const int _read = -1; // EVFILT_READ
const int _write = -2; // EVFILT_WRITE
const int _except = -15; // EVFILT_EXCEPT
const int _noteLowat = 1;
const int _noteOob = 2;
const int _evAdd = 0x1;
const int _evDelete = 0x2;
const int _evEnable = 0x4;
const int _evDisable = 0x8;
const int _evOneShot = 0x10;
const int _evClear = 0x20;
const int _evError = 0x4000;
const int _evEof = 0x8000;
const int _on = _evAdd | _evEnable;
const int _off = _evAdd | _evDisable;

/// a timeout of 0
final Uint8List _zero = Uint8List(16);

void _kev(ByteData d, int i, int ident, int filter, int flags, [int use = 0]) {
  int at = i * _kevSize;
  d.setUint64(at, ident, Endian.host);
  d.setInt16(at + 8, filter, Endian.host);
  d.setUint16(at + 10, flags, Endian.host);
  d.setUint32(at + 12, 0, Endian.host);
  d.setInt64(at + 16, 0, Endian.host);
  d.setUint64(at + 24, use, Endian.host);
}

int _macEvents(ByteData d, int at) {
  int filter = d.getInt16(at + 8, Endian.host);
  int flags = d.getUint16(at + 10, Endian.host);
  if (flags & _evError != 0) return c.epollErr;
  int eof = flags & _evEof != 0 ? c.epollHup : 0;
  // with no end, it is only a full buffer
  if (filter == _except) return eof == 0 ? 0 : eof | c.epollRdHup;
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
