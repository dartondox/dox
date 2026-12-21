import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_http_server/src/libc.dart' as c;
import 'package:ffi/ffi.dart';

/// The readiness API of the OS, level triggered: epoll on Linux, kqueue on
/// macOS, WSAPoll on Windows. Interest and events are epoll bits ([c.epollIn], [c.epollOut]);
/// kqueue's filters are turned into them. All calls are leaf calls that
/// never block, except [waitBlocking] (for the waker isolate).
final class Poller {
  Poller()
    : fd = c.isWindows
          // the event that wakes the waker: every socket sets it
          ? c.createEvent(nullptr, 1, 0, nullptr)
          : (c.isMac ? _kqueue() : c.epollCreate1(c.sockCloExec)) {
    if (fd < 0) {
      throw StateError('dox_http_server: no poller (errno ${c.errno()})');
    }
    if (c.isMac) c.nonBlocking(fd);
  }

  /// the epoll or kqueue fd; on Windows the event object (a HANDLE) that
  /// any socket event sets
  final int fd;

  /// most events one [waitNow] gives
  static const int max = 256;

  /// the events of the last [waitNow]
  final Uint8List _events = Uint8List(max * _kevSize);
  late final ByteData _ev = ByteData.sublistView(_events);
  final Uint8List _change = Uint8List(2 * _kevSize);
  late final ByteData _ch = ByteData.sublistView(_change);

  /// [file] wants [events] (0: none). [add] the first time. Windows: with
  /// [select] off the socket's events do not set this poller's event (a
  /// shared listener sets its own).
  void set(int file, int events, {bool add = false, bool select = true}) {
    if (c.isWindows) return _winSet(file, events, select);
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
    if (c.isWindows) return _winWait();
    if (!c.isMac) return c.epollWaitNow(fd, _events.address, max, 0);
    int n = _kevent(fd, nullptr, 0, _events.address, max, _zero.address);
    return n < 0 ? 0 : n;
  }

  int fdAt(int i) => c.isWindows
      ? _readyFd[i]
      : c.isMac
      ? _ev.getUint64(i * _kevSize, Endian.host)
      : _ev.getInt32(i * c.eventSize + c.eventDataAt, Endian.host);

  int eventsAt(int i) {
    if (c.isWindows) return _readyEvents[i];
    if (!c.isMac) return _ev.getUint32(i * c.eventSize, Endian.host);
    return _macEvents(_ev, i * _kevSize);
  }

  // ---- the waker's stop: an eventfd (Linux), a user event (macOS) ----

  /// Adds a stop event: [stop] makes [waitBlocking] report [stopId]. The
  /// eventfd to close later, or -1.
  int addStop() {
    if (!c.isMac) {
      int efd = c.eventfd(0, c.sockNonBlock | c.sockCloExec);
      if (efd < 0) {
        throw StateError('dox_http_server: no eventfd (errno ${c.errno()})');
      }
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

  /// most ids one [waitBlocking] gives (the servers of an isolate, and the
  /// stop)
  static const int waitMax = 16;

  /// For the waker isolate: waits up to 1 s on poller [fd]. Gives the count
  /// of what came (see [waitedId]), or -1 on an error. Not a leaf call: the
  /// VM runs on while it waits. [buf] is native memory of [bufSize] bytes.
  /// With [now] it does not wait.
  static int waitBlocking(int fd, Pointer<Uint8> buf, {bool now = false}) {
    if (!c.isMac) {
      return c.epollWaitBlocking(fd, buf, waitMax, now ? 0 : 1000);
    }
    // a timespec after the kevents
    Pointer<Int64> second = buf.cast<Int64>() + waitMax * _kevSize ~/ 8;
    second[0] = now ? 0 : 1;
    second[1] = 0;
    return _keventBlocking(fd, nullptr, 0, buf, waitMax, second.cast());
  }

  /// The id (a file, or the stop id) of event [i] of the last
  /// [waitBlocking] with [buf].
  static int waitedId(Pointer<Uint8> buf, int i) => c.isMac
      ? (buf + i * _kevSize).cast<Int64>().value
      : (buf + i * c.eventSize + c.eventDataAt).cast<Int32>().value;

  /// bytes for [waitBlocking]'s buf
  static const int bufSize = waitMax * _kevSize + 16;

  void close() {
    if (c.isWindows) {
      // the waker isolate waits on the event: it closes it (see Waker)
      if (_fds != nullptr) calloc.free(_fds);
      _fds = nullptr;
      return;
    }
    c.close(fd);
  }

  /// For the server: [file] is closed (Windows drops it from the poll
  /// list; epoll and kqueue drop a closed fd themselves).
  void remove(int file) {
    if (!c.isWindows) return;
    int? i = _slot.remove(file);
    if (i == null) return;
    int last = --_count;
    if (i != last) {
      // the last entry moves into the hole
      int moved = (_fds + last * 16).cast<IntPtr>().value;
      for (int k = 0; k < 16; k++) {
        _fds[i * 16 + k] = _fds[last * 16 + k];
      }
      _slot[moved] = i;
    }
  }

  // ---- Windows: WSAPoll over a list, WSAEventSelect for the waker ----

  /// WSAPOLLFD {SOCKET fd 8; SHORT events 2; SHORT revents 2} (16 bytes
  /// with the padding), native memory
  Pointer<Uint8> _fds = nullptr;
  int _cap = 0;
  int _count = 0;
  final Map<int, int> _slot = <int, int>{};
  final Int64List _readyFd = Int64List(max);
  final Int32List _readyEvents = Int32List(max);

  static const int _pollRdNorm = 0x100;
  static const int _pollRdBand = 0x200;
  static const int _pollWrNorm = 0x10;
  static const int _pollErr = 0x1;
  static const int _pollHup = 0x2;
  static const int _pollNval = 0x4;

  void _winSet(int file, int events, bool select) {
    int? i = _slot[file];
    if (i == null) {
      if (_count == _cap) {
        int cap = _cap == 0 ? 64 : _cap * 2;
        Pointer<Uint8> grown = calloc<Uint8>(cap * 16);
        for (int k = 0; k < _count * 16; k++) {
          grown[k] = _fds[k];
        }
        if (_fds != nullptr) calloc.free(_fds);
        _fds = grown;
        _cap = cap;
      }
      i = _slot[file] = _count++;
      (_fds + i * 16).cast<IntPtr>().value = file;
      // any read, write, accept or close sets the event of the waker
      if (select) c.wsaEventSelect(file, fd, 1 | 2 | 8 | 32);
    }
    int want =
        (events & c.epollIn != 0 ? _pollRdNorm : 0) |
        (events & c.epollOut != 0 ? _pollWrNorm : 0);
    (_fds + i * 16 + 8).cast<Int16>().value = want;
  }

  /// the slot (after slot 0) where the next scan of [_winWait] starts
  int _scanFrom = 0;

  int _winWait() {
    // before the poll: an event after it sets it again for the waker
    c.resetWinEvent(fd);
    if (_count == 0) return 0;
    int n = c.wsaPoll(_fds, _count, 0);
    if (n <= 0) return 0;
    // slot 0 (the first file set: the listener of the server) every
    // time, then the others from where the last scan stopped. WSAPoll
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
    int r = (_fds + i * 16 + 10).cast<Int16>().value;
    if (r == 0) return got;
    int ev = 0;
    if (r & (_pollRdNorm | _pollRdBand) != 0) ev |= c.epollIn;
    if (r & _pollWrNorm != 0) ev |= c.epollOut;
    if (r & _pollHup != 0) ev |= c.epollHup;
    if (r & (_pollErr | _pollNval) != 0) ev |= c.epollErr;
    _readyFd[got] = (_fds + i * 16).cast<IntPtr>().value;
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
