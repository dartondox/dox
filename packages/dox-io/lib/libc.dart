/// The calls of the OS for sockets and files, through dart:ffi: Linux and
/// macOS (libc) and Windows (Winsock, Win32).
///
/// Only for the Dox packages: the API can change in each version. Import it
/// with a prefix.
///
/// Leaf calls (isLeaf: true) never block: the sockets are non-blocking and
/// epoll_wait gets a timeout of 0. They take Dart typed data
/// (`Uint8List.address`), so the kernel reads and writes Dart memory
/// during the one call, and no byte is copied to native memory. The calls
/// that wait are not leaf calls: the isolate that makes one lets the VM run
/// GC while it waits.
///
/// The numbers are the same on x86_64 and arm64 Linux (asm-generic), except
/// the layout of `struct epoll_event` (see [eventSize]). macOS and Windows
/// have their own numbers and structs: the finals below pick them. The
/// readiness API (epoll, kqueue or WSAPoll) is in `Poller`.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io' show OSError, Platform, SocketException;
import 'dart:typed_data';

import 'package:dox_io/open_fds.dart';

export 'package:dox_io/src/address.dart' show SocketAddress;

/// true on Windows (Winsock, WSAPoll, Win32 files)
///
/// [isWindows] and [isMac] come from `Platform`, and not from `Abi.current()`:
/// the AOT compiler knows the value of `Platform.isWindows` for the target,
/// so it removes the code of the other systems from the program. It does
/// not know the value of `Abi.current()`. Each isolate group loads its own
/// program data, so less code is less memory for each one.
final bool isWindows = Platform.isWindows;

/// true on macOS (BSD sockets and kqueue)
final bool isMac = Platform.isMacOS;

const int afInet = 2;
final int afInet6 = isWindows ? 23 : (isMac ? 30 : 10);
const int sockStream = 1;

/// socket type flags: Linux only (macOS sets them with fcntl, see
/// [nonBlocking])
final int sockNonBlock = isMac ? 0 : 0x800;
final int sockCloExec = isMac ? 0 : 0x80000;
final int solSocket = isMac || isWindows ? 0xffff : 1;
final int soReuseAddr = isMac || isWindows ? 4 : 2;
final int soReusePort = isMac ? 0x200 : 15;
const int ipprotoTcp = 6;
const int tcpNoDelay = 1;
final int soKeepAlive = isMac || isWindows ? 8 : 9;

/// the idle time in seconds before the first keep-alive probe
final int tcpKeepIdle = isMac
    ? 0x10
    : isWindows
    ? 3
    : 4;

/// the seconds between two probes
final int tcpKeepInterval = isMac
    ? 0x101
    : isWindows
    ? 17
    : 5;

/// the probes with no answer that close the socket
final int tcpKeepCount = isMac
    ? 0x102
    : isWindows
    ? 16
    : 6;
const int ipprotoIpv6 = 41;
final int ipv6V6Only = isMac || isWindows ? 27 : 26;

/// the readiness bits (epoll's numbers; the events of kqueue and WSAPoll
/// are turned into them)
const int epollIn = 0x001;
const int epollOut = 0x004;
const int epollErr = 0x008;
const int epollHup = 0x010;
const int epollRdHup = 0x2000;
const int epollOneShot = 1 << 30;
const int epollCtlAdd = 1;
const int epollCtlDel = 2;
const int epollCtlMod = 3;

const int eNoEnt = 2;
final int eIntr = isWindows ? 10004 : 4; // WSAEINTR
const int eNotDir = 20;
const int oRdOnly = 0;
final int oCloExec = isMac ? 0x1000000 : 0x80000;

/// `struct stat`: 144 bytes on x86_64 Linux, 128 on arm64 Linux, 144 on
/// macOS. Only the low 16 bits of the mode are read.
const int statSize = 144;
final int statModeAt = isMac ? 4 : (Abi.current() == Abi.linuxX64 ? 24 : 16);
final int statSizeAt = isMac ? 96 : 48;
final int statMtimeAt = isMac ? 48 : 88;
final int eAgain = isWindows ? 10035 : (isMac ? 35 : 11); // WSAEWOULDBLOCK
final int eMFile = isWindows ? 10024 : 24; // WSAEMFILE
const int eNFile = 23;

/// macOS has no MSG_NOSIGNAL: SO_NOSIGPIPE is set on each socket
final int msgNoSignal = isMac || isWindows ? 0 : 0x4000;
const int shutWr = 1;

/// `struct epoll_event` is packed on x86_64 (12 bytes, data at byte 4) and
/// naturally aligned elsewhere (16 bytes, data at byte 8). The fd is in
/// the low 32 bits of the data.
final bool _packed = Abi.current() == Abi.linuxX64;
final int eventSize = _packed ? 12 : 16;
final int eventDataAt = _packed ? 4 : 8;

/// true on Linux
bool get isLinux =>
    Platform.isLinux &&
    (Abi.current() == Abi.linuxX64 ||
        Abi.current() == Abi.linuxArm64 ||
        Abi.current() == Abi.linuxRiscv64);

/// true where a `Poller` runs: Linux (epoll), macOS (kqueue), Windows
/// (WSAPoll)
bool get isSupported => isLinux || isMac || isWindows;

/// The family of a sockaddr: macOS has a length byte first.
void setFamily(ByteData d, int family, int length) {
  if (isMac) {
    d.setUint8(0, length);
    d.setUint8(1, family);
  } else {
    d.setUint16(0, family, Endian.host);
  }
}

int familyOf(Uint8List sockaddr) =>
    isMac ? sockaddr[1] : sockaddr[0] | sockaddr[1] << 8;

/// Writes one event for [epollCtl] into [buf] (at least 16 bytes).
/// [use]: a number that comes back with the event.
void setEvent(Uint8List buf, int events, int fd, [int use = 0]) {
  ByteData d = ByteData.sublistView(buf);
  d.setUint32(0, events, Endian.host);
  d.setUint32(4, 0, Endian.host);
  d.setInt32(eventDataAt, fd, Endian.host);
  d.setUint32(eventDataAt + 4, use, Endian.host);
}

@Native<Int32 Function(Int32, Int32, Int32)>(symbol: 'socket', isLeaf: true)
external int _socket(int domain, int type, int protocol);

@Native<Int32 Function(Int32, Int32, Int32, Pointer<Uint8>, Uint32)>(
  symbol: 'setsockopt',
  isLeaf: true,
)
external int _setsockopt(
  int fd,
  int level,
  int name,
  Pointer<Uint8> value,
  int length,
);

@Native<Int32 Function(Int32, Pointer<Uint8>, Uint32)>(
  symbol: 'bind',
  isLeaf: true,
)
external int _bind(int fd, Pointer<Uint8> address, int length);

@Native<Int32 Function(Int32, Int32)>(symbol: 'listen', isLeaf: true)
external int _listen(int fd, int backlog);

@Native<Int32 Function(Int32, Pointer<Uint8>, Pointer<Uint32>)>(
  symbol: 'getsockname',
  isLeaf: true,
)
external int _getsockname(int fd, Pointer<Uint8> address, Pointer<Uint32> len);

@Native<Int32 Function(Int32, Int32, Int32, Pointer<Uint8>, Pointer<Uint32>)>(
  symbol: 'getsockopt',
  isLeaf: true,
)
external int _getsockopt(
  int fd,
  int level,
  int name,
  Pointer<Uint8> value,
  Pointer<Uint32> length,
);

@Native<Int32 Function(Int32, Pointer<Uint8>, Uint32)>(
  symbol: 'connect',
  isLeaf: true,
)
external int _connect(int fd, Pointer<Uint8> address, int length);

@Native<Int32 Function(Int32, Pointer<Uint8>, Pointer<Uint32>)>(
  symbol: 'getpeername',
  isLeaf: true,
)
external int _getpeername(int fd, Pointer<Uint8> address, Pointer<Uint32> len);

/// No leaf call: it can wait for another isolate, which may need a GC.
@Native<Int32 Function(Int32, Int32)>(symbol: 'flock')
external int flock(int fd, int operation);

@Native<Int32 Function(Int32, Pointer<Uint8>, Pointer<Uint32>, Int32)>(
  symbol: 'accept4',
  isLeaf: true,
)
external int _accept4(
  int fd,
  Pointer<Uint8> address,
  Pointer<Uint32> len,
  int flags,
);

@Native<IntPtr Function(Int32, Pointer<Uint8>, Size, Int32)>(
  symbol: 'recv',
  isLeaf: true,
)
external int _recv(int fd, Pointer<Uint8> buf, int length, int flags);

@Native<IntPtr Function(Int32, Pointer<Uint8>, Size, Int32)>(
  symbol: 'send',
  isLeaf: true,
)
external int _send(int fd, Pointer<Uint8> buf, int length, int flags);

@Native<IntPtr Function(Int32, Pointer<Uint8>, Size)>(
  symbol: 'write',
  isLeaf: true,
)
external int write(int fd, Pointer<Uint8> buf, int length);

@Native<IntPtr Function(Int32, Pointer<Uint8>, Size)>(
  symbol: 'read',
  isLeaf: true,
)
external int _readFd(int fd, Pointer<Uint8> buf, int length);

/// Linux and macOS: bytes read from a file into [buf] (0: the other end is
/// closed), or -1
int read(int fd, Uint8List buf) => _readFd(fd, buf.address, buf.length);

/// Linux and macOS: `*to = value` for [count] 1 (`wchar_t` has 4 bytes there).
///
/// `Isolate.kill` stops Dart code at the start of a function or in a loop, also
/// at the start of a plain store when the JIT did not optimize the code yet.
/// The start of this call has no such check. So nothing comes between a call of
/// the OS and a [keep] of its result in the next statement.
///
/// Never inlined: each copy would look up the symbol again.
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:never-inline')
@Native<Pointer<Int32> Function(Pointer<Int32>, Int32, Size)>(
  symbol: 'wmemset',
  isLeaf: true,
)
external Pointer<Int32> keep(Pointer<Int32> to, int value, int count);

@Native<Int32 Function(Int32, Int32, Int32, Pointer<Int32>)>(
  symbol: 'socketpair',
  isLeaf: true,
)
external int _socketPair(int family, int type, int protocol, Pointer<Int32> to);

/// Linux and macOS: puts two connected sockets in [ends], and then 1 in [made].
/// 0, or the error.
///
/// With no 1 in [made], do not use [ends]: a call that failed can leave two
/// numbers there that are files of others now (Linux writes them first).
///
/// Linux makes them non-blocking and close-on-exec in the same call. macOS has
/// no such call, only [nonBlocking] after it: a process that starts at that
/// moment keeps a copy of them.
int socketPair(Pointer<Int32> ends, Pointer<Int32> made) {
  int type = sockStream | sockNonBlock | sockCloExec;
  int error = 0;
  // the second call says the same error, see [callError]
  for (int i = 0; i < 2; i++) {
    if (_socketPair(afUnix, type, 0, ends) == 0) {
      keep(made, 1, 1);
      return 0;
    }
    error = callError();
  }
  return error;
}

/// SO_RCVTIMEO
final int _soMark = isMac ? 0x1006 : 20;

/// Linux and macOS: puts [mark] on the socket [fd], 0 for none, so that
/// [hasMark] knows it from another file that got its number. It is the timeout
/// of a read, which a non-blocking socket does not use.
void mark(int fd, int mark) => setsockopt(
  fd,
  solSocket,
  _soMark,
  Uint8List(16)..buffer.asInt64List()[0] = mark,
);

bool hasMark(int fd, int mark) {
  Uint8List value = Uint8List(16);
  return getOption(fd, solSocket, _soMark, value) == 0 &&
      value.buffer.asInt64List()[0] == mark;
}

/// A socket closes at once (no SO_LINGER is set), so a leaf call is fine.
@Native<Int32 Function(Int32)>(symbol: 'close', isLeaf: true)
external int _close(int fd);

@Native<Int32 Function(Int32, Int32)>(symbol: 'shutdown', isLeaf: true)
external int _shutdown(int fd, int how);

/// Opens a file. A leaf call: a disk call blocks the isolate
/// for its time (a page cache hit is a few microseconds). [path] ends
/// with a 0 byte.
@Native<Int32 Function(Pointer<Uint8>, Int32)>(symbol: 'open', isLeaf: true)
external int _open(Pointer<Uint8> path, int flags);

@Native<Int32 Function(Int32, Pointer<Uint8>)>(symbol: 'fstat', isLeaf: true)
external int _fstatPlain(int fd, Pointer<Uint8> stat);

@Native<Int32 Function(Pointer<Uint8>, Pointer<Uint8>)>(
  symbol: 'stat',
  isLeaf: true,
)
external int _statPlain(Pointer<Uint8> path, Pointer<Uint8> stat);

// macOS x64: `stat` and `fstat` are the old layout (32 bit inode); the
// layout of the offsets above is `$INODE64`. macOS arm64 has only that one.
// A symbol is looked up at its first call, so Linux never looks for these.
@Native<Int32 Function(Int32, Pointer<Uint8>)>(
  symbol: r'fstat$INODE64',
  isLeaf: true,
)
external int _fstat64(int fd, Pointer<Uint8> stat);

@Native<Int32 Function(Pointer<Uint8>, Pointer<Uint8>)>(
  symbol: r'stat$INODE64',
  isLeaf: true,
)
external int _stat64(Pointer<Uint8> path, Pointer<Uint8> stat);

final bool _macX64 = isMac && Abi.current() == Abi.macosX64;

/// fstat of [fd] into [_stat]
int _fstat(int fd) =>
    _macX64 ? _fstat64(fd, _stat.address) : _fstatPlain(fd, _stat.address);

/// stat of [name] (ends with a 0 byte) into [_stat]
int _statPath(Uint8List name) => _macX64
    ? _stat64(name.address, _stat.address)
    : _statPlain(name.address, _stat.address);

@Native<IntPtr Function(Int32, Pointer<Uint8>, Size, Int64)>(
  symbol: 'pread',
  isLeaf: true,
)
external int _pread(int fd, Pointer<Uint8> buf, int count, int offset);

@Native<IntPtr Function(Int32, Int32, Pointer<Int64>, Size)>(
  symbol: 'sendfile',
  isLeaf: true,
)
external int _sendfileLinux(int out, int file, Pointer<Int64> offset, int n);

/// macOS: sendfile(fd, s, offset, &len, hdtr, flags), len in and out
@Native<
  Int32 Function(Int32, Int32, Int64, Pointer<Int64>, Pointer<Void>, Int32)
>(symbol: 'sendfile', isLeaf: true)
external int _sendfileMac(
  int file,
  int out,
  int offset,
  Pointer<Int64> len,
  Pointer<Void> headers,
  int flags,
);

final Int64List _sent = Int64List(1);

/// Sends up to [count] file bytes from offset[0] to a socket in the kernel:
/// no byte comes to Dart. The bytes sent (0: end of file), or -1 and
/// [errno]. Moves offset[0] on.
int sendfile(int out, int file, Int64List offset, int count) {
  int sent = _sendfile(out, file, offset, count);
  if (sent < 0 && _odd()) {
    sent = _sendfile(out, file, offset, count);
    if (sent < 0) _odd(again: true);
  }
  return sent;
}

int _sendfile(int out, int file, Int64List offset, int count) {
  if (!isMac) return _sendfileLinux(out, file, offset.address, count);
  _sent[0] = count;
  int rc = _sendfileMac(file, out, offset[0], _sent.address, nullptr, 0);
  int sent = _sent[0];
  // a full socket (EAGAIN) may still have taken some bytes
  if (sent > 0) {
    offset[0] += sent;
    return sent;
  }
  return rc < 0 ? -1 : 0;
}

@Native<Int32 Function(Int32, Pointer<Uint8>, Pointer<Uint32>)>(
  symbol: 'accept',
  isLeaf: true,
)
external int _accept(int fd, Pointer<Uint8> address, Pointer<Uint32> len);

@Native<Int32 Function(Int32, Int32, VarArgs<(Int32,)>)>(
  symbol: 'fcntl',
  isLeaf: true,
)
external int fcntl(int fd, int cmd, int arg);

/// macOS: O_NONBLOCK and FD_CLOEXEC on [fd] (Linux sets them at creation)
void nonBlocking(int fd) {
  if (isWindows) {
    _wsNonBlocking(fd);
    return;
  }
  if (!isMac) return;
  fcntl(fd, 4, 0x4); // F_SETFL O_NONBLOCK
  fcntl(fd, 2, 1); // F_SETFD FD_CLOEXEC
}

final Uint8List _one = Uint8List(4)..[0] = 1;

/// A new connection, non-blocking: its fd, or -1 and [errno]. It is in
/// [OpenFds].
int accept(int fd, Uint8List address, Uint32List len) {
  if (isWindows) {
    // non-blocking like the listen socket it came from
    int room = len[0];
    int conn = _wsAccept(fd, address.address, len.address);
    if (conn == _invalidSocket && _wsLost()) {
      len[0] = room; // see [getsockopt]
      conn = _wsAccept(fd, address.address, len.address);
      if (conn == _invalidSocket && _wsLost()) _wsAsk(fd);
    }
    if (conn == _invalidSocket) return -1;
    OpenFds.add(conn);
    return conn;
  }
  Pointer<Int32> fresh = OpenFds.fresh;
  int flags = sockNonBlock | sockCloExec;
  for (int i = 0; ; i++) {
    int conn = isMac
        ? _accept(fd, address.address, len.address)
        : _accept4(fd, address.address, len.address, flags);
    keep(fresh, conn, 1);
    if (conn < 0) {
      if (_odd(again: i > 0, full: true)) continue;
      return conn;
    }
    OpenFds.add(conn);
    if (isMac) {
      nonBlocking(conn);
      _noSigPipe(conn);
    }
    return conn;
  }
}

@Native<Int32 Function(Int32)>(symbol: 'epoll_create1', isLeaf: true)
external int epollCreate1(int flags);

@Native<Int32 Function(Int32, Int32, Int32, Pointer<Uint8>)>(
  symbol: 'epoll_ctl',
  isLeaf: true,
)
external int epollCtl(int epfd, int op, int fd, Pointer<Uint8> event);

/// epoll_wait with a timeout of 0 only: it never blocks.
@Native<Int32 Function(Int32, Pointer<Uint8>, Int32, Int32)>(
  symbol: 'epoll_wait',
  isLeaf: true,
)
external int epollWaitNow(int epfd, Pointer<Uint8> events, int max, int ms);

/// The wait of the helper of a `Waker`. Not a leaf call: the VM runs GC
/// (and the other isolates) while it waits. [events] is native memory.
@Native<Int32 Function(Int32, Pointer<Uint8>, Int32, Int32)>(
  symbol: 'epoll_wait',
)
external int epollWaitBlocking(
  int epfd,
  Pointer<Uint8> events,
  int max,
  int ms,
);

@Native<Pointer<Int32> Function()>(symbol: '__errno_location', isLeaf: true)
external Pointer<Int32> _errnoLocation();

@Native<Pointer<Int32> Function()>(symbol: '__error', isLeaf: true)
external Pointer<Int32> _errorMac();

/// The error of the last call that failed, of those whose text here names
/// [errno]. That call read and checked it already (see [_odd], [_checked] and
/// [_wsLost]): VM code between a call and a later read can change the one of
/// the OS. For another call, see [callError].
int errno() {
  int saved = _saved;
  if (saved < 0) return isWindows ? _wsaGetLastError() : _errnoNow();
  _saved = -1;
  return saved;
}

/// the checked error of the last failed socket call, -1 for none
int _saved = -1;

/// not cached: errno is per thread, and an isolate may move to another one
int _errnoNow() => (isMac ? _errorMac() : _errnoLocation()).value;

/// Linux and macOS: a call that can say "not now" failed. True when the
/// error is another one: do the call again and ask with [again].
///
/// The VM does not keep errno: a symbol lookup or a safepoint between the
/// call and the read can change it. A socket that had only nothing to read
/// then looked broken (EAGAIN read as EINVAL). A second call gives the same
/// answer: "not now", or the socket is still broken.
///
/// [full]: no free file is an answer too. macOS drops the client that it can
/// not give, so a second accept would drop the next one.
bool _odd({bool again = false, bool full = false}) {
  int err = _errnoNow();
  if (!again && err != eAgain && err != eIntr) {
    if (!full || err != eMFile && err != eNFile) return true;
  }
  _saved = err;
  return false;
}

/// A call that never says "not now" failed, after [tries] others. False: do it
/// again, see [callError]. True: [errno] has the error.
bool _checked(int tries) {
  int err = callError();
  if (tries == 0) return false;
  _saved = err;
  return true;
}

/// WSAPOLLFD for [_wsAsk]
final Uint8List _probe = Uint8List(16);

/// Windows: the error of the socket call that failed last.
///
/// The thread's last error is not kept by the VM: VM code that runs
/// between the call and the read (a safepoint, a symbol lookup, a thread
/// local read: TlsGetValue sets the last error to 0) can change it. A
/// socket that had only nothing to read then looked broken
/// (WSAEWOULDBLOCK read as 0 or 127). So only a Winsock code (10000 to
/// 11999) is an answer, also a real WSAEMFILE. See [_wsLost].
///
/// The JIT compiles a function at its first call. So no function has its
/// first call between a failed socket call and this read, except in the
/// first failure of the process: [_wsLost] reads both codes.
int _wsError() {
  if (loseErrors > 0) {
    loseErrors--;
    return 0;
  }
  return _wsaGetLastError();
}

/// Only for the tests, on Windows: the next reads of the error of a failed
/// socket call give 0, as after VM code that changed it.
int loseErrors = 0;

/// Only for the tests, on Windows: how many times two codes in sequence were
/// lost, and the socket itself had to tell (see [probedError]).
int probes = 0;

/// Windows: a socket call failed. True when its error is lost (see
/// [_wsError]). False: [errno] has the error.
///
/// After the first true, do the call again: it gives the same answer with
/// its code, "not now" or the error of the socket. If it fails and this is
/// true again, call [_wsAsk].
bool _wsLost() {
  int err = _wsError();
  if (err < 10000 || err > 11999) return true;
  _saved = err;
  return false;
}

/// Windows: two calls on [fd] failed, and both codes are lost (see
/// [_wsLost]). The socket itself says if it is broken: keeps that answer
/// for [errno], see [probedError].
void _wsAsk(int fd) {
  probes++;
  ByteData p = ByteData.sublistView(_probe);
  p.setInt64(0, fd, Endian.host);
  p.setInt16(8, 0x100, Endian.host); // POLLRDNORM
  p.setInt16(10, 0, Endian.host);
  int n = wsaPoll(_probe.address, 1, 0);
  int revents = p.getInt16(10, Endian.host);
  // A peek, and its code. The byte goes nowhere: the poll is read. A lost
  // code gets a second peek, and is 0 when that one is lost too.
  int peeked = 0;
  int code = 0;
  for (int i = 0; i < 2; i++) {
    peeked = _wsRecv(fd, _probe.address, 1, 2);
    if (peeked >= 0) break;
    code = _wsError();
    if (code >= 10000 && code <= 11999) break;
    code = 0;
  }
  _saved = probedError(n, revents, peeked, code);
}

/// Windows: the error of a socket whose call failed two times with a lost
/// code. [n] and [revents] are of a WSAPoll for POLLRDNORM. [peeked] is the
/// answer of a peek (1, 0 for the end of the stream, or -1), and [code] the
/// error of a peek that failed (0: lost too).
///
/// POLLHUP alone is no error: WSAPoll also gives it for the normal end of
/// the other side, and this side can still write for a long time. The peek
/// tells the two apart. After a normal end it gives the bytes that are left
/// or the end of the stream. After a reset it fails with the code of the
/// reset.
///
/// | poll              | peek            | answer             |
/// |-------------------|-----------------|--------------------|
/// | failed, ERR, NVAL | any             | 10054              |
/// | other             | bytes or end    | wait               |
/// | other             | "not now"       | wait               |
/// | other             | 10058           | wait               |
/// | other             | another code    | that code          |
/// | HUP               | failed, no code | 10054              |
/// | no HUP            | failed, no code | wait               |
///
/// 10058 (WSAESHUTDOWN): this side shut down its read side, so the peek
/// knows nothing. The other side most often ended normally then.
///
/// The peek asks the read side only. A write that failed for a cause of the
/// write side alone (a write after the shutdown of the write side) gives
/// "wait" here. It needs two lost codes in sequence. The caller knows that it
/// shut down the write side: see `NativeSocket.sent`.
int probedError(int n, int revents, int peeked, int code) {
  // POLLERR, POLLNVAL
  if (n < 0 || revents & (0x1 | 0x4) != 0) return _reset;
  if (peeked >= 0 || code == _wouldBlock || code == wsaShutdown) return eAgain;
  if (code != 0) return code;
  // POLLHUP
  return revents & 0x2 != 0 ? _reset : eAgain;
}

/// WSAECONNRESET: the real code is lost
const int _reset = 10054;

/// Windows, WSAESHUTDOWN: a call on a side that this side shut down
const int wsaShutdown = 10058;

/// WSAEWOULDBLOCK
const int _wouldBlock = 10035;

@Native<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Int32)>(symbol: 'setenv')
external int setenv(Pointer<Uint8> name, Pointer<Uint8> value, int overwrite);

@Native<Pointer<Uint8> Function(Pointer<Uint8>)>(symbol: 'getenv')
external Pointer<Uint8> getenv(Pointer<Uint8> name);

/// Windows: one word of memory that every isolate of the process that
/// asks with [name] shares, 0 at first; nullptr when it fails. A named
/// file mapping: Windows makes it once, also when two isolates ask at the
/// same time (the CRT has no setenv). Its handle stays open, so the name
/// lives until the process ends (one handle per name and isolate).
Pointer<IntPtr> sharedWord(String name) {
  Pointer<IntPtr>? known = _words[name];
  if (known != null) return known;
  ({Pointer<Int64> view, int handle})? shared = sharedMemory(name, 8);
  if (shared == null) return nullptr;
  return _words[name] = shared.view.cast();
}

final Map<String, Pointer<IntPtr>> _words = <String, Pointer<IntPtr>>{};

/// Windows: [bytes] of memory, 0 at first, that every isolate of the
/// process that asks with [name] shares; null when it fails. A view keeps
/// the memory, but only an open handle keeps the name: a mapping with no
/// open handle is not found by name (the next call makes a new one). Keep
/// the handle while others must find it, and give both to [unmap].
({Pointer<Int64> view, int handle})? sharedMemory(String name, int bytes) {
  Uint16List wide = _wide(name);
  // INVALID_HANDLE_VALUE: memory, no file; PAGE_READWRITE
  int h = _createFileMapping(-1, nullptr, 4, 0, bytes, wide.address);
  if (h == 0) return null;
  // FILE_MAP_WRITE
  Pointer<Int64> view = _mapView(h, 2, 0, 0, bytes).cast();
  if (view == nullptr) {
    _closeHandle(h);
    return null;
  }
  return (view: view, handle: h);
}

/// Windows: unmaps a view of [sharedMemory] and closes its handle
void unmap(Pointer<Int64> view, int handle) {
  _unmapView(view.cast());
  _closeHandle(handle);
}

Uint16List _wide(String name) =>
    Uint16List(name.length + 1)..setRange(0, name.length, name.codeUnits);

/// Windows: the named mutex [name] of the session, locked (one per call:
/// give it to [unlock]). Holds the thread: lock and unlock with no await
/// in between.
int lock(String name) {
  int h = _createMutex(nullptr, 0, _wide(name).address);
  if (h == 0) throw StateError('dox_io: no mutex $name');
  // not a leaf call: a leaf wait would hold up the GC of the isolate group
  // WAIT_OBJECT_0, or WAIT_ABANDONED (an isolate died holding it)
  int r = _waitForObject(h, 0xffffffff);
  if (r != 0 && r != 0x80) {
    _closeHandle(h);
    throw StateError('dox_io: mutex $name failed ($r)');
  }
  return h;
}

void unlock(int mutex) {
  _releaseMutex(mutex);
  _closeHandle(mutex);
}

/// Windows: a handle to the auto-reset event [name] of the session (made
/// on the first call), or 0
int namedEvent(String name) =>
    _createEventNamed(nullptr, 0, 0, _wide(name).address);

// ---- the socket calls, for each OS ----

/// Windows: WSAStartup and the warm-up of the error calls, once per
/// isolate. [socket] does it too. An isolate that uses a socket of another
/// one calls this: else its first WSAGetLastError reads 127 (the symbol
/// lookup) instead of WSAEWOULDBLOCK.
void startup() {
  if (isWindows) _wsStartup();
}

/// A new TCP socket, non-blocking: its fd (a SOCKET on Windows), or -1 and
/// [errno]. On Linux and macOS it is in [OpenFds].
int socket(int family) {
  if (isWindows) {
    _wsStartup();
    for (int i = 0; ; i++) {
      int fd = _wsSocket(family, sockStream, 0);
      if (fd == _invalidSocket) {
        if (_checked(i)) return -1;
        continue;
      }
      _wsNonBlocking(fd);
      return fd;
    }
  }
  Pointer<Int32> fresh = OpenFds.fresh;
  int type = sockStream | sockNonBlock | sockCloExec;
  for (int i = 0; ; i++) {
    int fd = _socket(family, type, 0);
    keep(fresh, fd, 1);
    if (fd < 0) {
      if (_checked(i)) return -1;
      continue;
    }
    OpenFds.add(fd);
    nonBlocking(fd);
    return fd;
  }
}

/// 0, or -1 and [errno]
int setsockopt(int fd, int level, int name, Uint8List value) {
  for (int i = 0; ; i++) {
    int rc = isWindows
        ? _wsSetsockopt(fd, level, name, value.address, value.length)
        : _setsockopt(fd, level, name, value.address, value.length);
    if (rc == 0 || _checked(i)) return rc;
  }
}

/// 0, or -1 and [errno]
int bind(int fd, Uint8List address, int length) {
  for (int i = 0; ; i++) {
    int rc = isWindows
        ? _wsBind(fd, address.address, length)
        : _bind(fd, address.address, length);
    if (rc == 0 || _checked(i)) return rc;
  }
}

/// 0, or -1 and [errno]
int listen(int fd, int backlog) {
  for (int i = 0; ; i++) {
    int rc = isWindows ? _wsListen(fd, backlog) : _listen(fd, backlog);
    if (rc == 0 || _checked(i)) return rc;
  }
}

/// 0, or -1 and [errno]
int getsockopt(int fd, int level, int name, Uint8List value, Uint32List len) {
  int room = len[0];
  for (int i = 0; ; i++) {
    // Windows can change it when the call fails. The second call then failed
    // with the error of a bad length.
    len[0] = room;
    int rc = isWindows
        ? _wsGetsockopt(fd, level, name, value.address, len.address)
        : _getsockopt(fd, level, name, value.address, len.address);
    if (rc == 0 || _checked(i)) return rc;
  }
}

/// 0, or -1 and [errno]
int getsockname(int fd, Uint8List address, Uint32List len) {
  int room = len[0];
  for (int i = 0; ; i++) {
    len[0] = room; // see [getsockopt]
    int rc = trySockname(fd, address, len);
    if (rc == 0 || _checked(i)) return rc;
  }
}

/// [getsockname] with one call and no [errno]: for a [fd] that most often is no
/// socket.
int trySockname(int fd, Uint8List address, Uint32List len) => isWindows
    ? _wsGetsockname(fd, address.address, len.address)
    : _getsockname(fd, address.address, len.address);

/// bytes read into buf[0, n) (0: end of stream), or -1 and [errno]
int recv(int fd, Uint8List buf, int n) {
  if (!isWindows) {
    int got = _recv(fd, buf.address, n, 0);
    if (got < 0 && _odd()) {
      got = _recv(fd, buf.address, n, 0);
      if (got < 0) _odd(again: true);
    }
    return got;
  }
  int got = _wsRecv(fd, buf.address, n, 0);
  if (got < 0 && _wsLost()) {
    got = _wsRecv(fd, buf.address, n, 0);
    if (got < 0 && _wsLost()) _wsAsk(fd);
  }
  return got;
}

/// [recv] into buf[at, at + n), with no view of [buf] for the call.
int recvAt(int fd, Uint8List buf, int at, int n) {
  RangeError.checkValidRange(at, at + n, buf.length);
  if (n == 0) return 0;
  if (!isWindows) {
    int got = _recv(fd, buf[at].address, n, 0);
    if (got < 0 && _odd()) {
      got = _recv(fd, buf[at].address, n, 0);
      if (got < 0) _odd(again: true);
    }
    return got;
  }
  int got = _wsRecv(fd, buf[at].address, n, 0);
  if (got < 0 && _wsLost()) {
    got = _wsRecv(fd, buf[at].address, n, 0);
    if (got < 0 && _wsLost()) _wsAsk(fd);
  }
  return got;
}

/// bytes of [data] sent, or -1 and [errno]
int send(int fd, Uint8List data) {
  if (!isWindows) {
    int sent = _send(fd, data.address, data.length, msgNoSignal);
    if (sent < 0 && _odd()) {
      sent = _send(fd, data.address, data.length, msgNoSignal);
      if (sent < 0) _odd(again: true);
    }
    return sent;
  }
  int sent = _wsSend(fd, data.address, data.length, 0);
  if (sent < 0 && _wsLost()) {
    sent = _wsSend(fd, data.address, data.length, 0);
    if (sent < 0 && _wsLost()) _wsAsk(fd);
  }
  return sent;
}

/// [send], but on Windows with at most 64 KB of [data]. Windows takes all
/// bytes of a send while its buffer has any room, also 100 MB. Use this one
/// when the count of the bytes that went out must follow the peer, eg. for
/// the progress of an upload.
///
/// It is no way to find a peer that reads nothing: also then, the buffer has
/// room again after some seconds (most likely from the probes of the closed
/// window), and Windows takes one part more each time.
int sendPart(int fd, Uint8List data) => send(
  fd,
  isWindows && data.length > _partMax
      ? Uint8List.sublistView(data, 0, _partMax)
      : data,
);

const int _partMax = 64 * 1024;

/// [sendPart] of data[at, at + n), with no view of [data] for the call.
int sendPartAt(int fd, Uint8List data, int at, int n) {
  RangeError.checkValidRange(at, at + n, data.length);
  if (n == 0) return 0;
  if (!isWindows) {
    int sent = _send(fd, data[at].address, n, msgNoSignal);
    if (sent < 0 && _odd()) {
      sent = _send(fd, data[at].address, n, msgNoSignal);
      if (sent < 0) _odd(again: true);
    }
    return sent;
  }
  if (n > _partMax) n = _partMax;
  int sent = _wsSend(fd, data[at].address, n, 0);
  if (sent < 0 && _wsLost()) {
    sent = _wsSend(fd, data[at].address, n, 0);
    if (sent < 0 && _wsLost()) _wsAsk(fd);
  }
  return sent;
}

/// [send] of native memory
int sendNative(int fd, Pointer<Uint8> data, int n) {
  if (!isWindows) {
    int sent = _send(fd, data, n, msgNoSignal);
    if (sent < 0 && _odd()) {
      sent = _send(fd, data, n, msgNoSignal);
      if (sent < 0) _odd(again: true);
    }
    return sent;
  }
  int sent = _wsSend(fd, data, n, 0);
  if (sent < 0 && _wsLost()) {
    sent = _wsSend(fd, data, n, 0);
    if (sent < 0 && _wsLost()) _wsAsk(fd);
  }
  return sent;
}

@Native<Int32 Function(Int32, Int32)>(symbol: 'dup2', isLeaf: true)
external int _dup2(int fd, int onto);

/// Linux and macOS: [onto] is a second fd of the socket [fd] now. It is one
/// call, so there is no moment with a new fd that no one knows of.
bool duplicateOnto(int fd, int onto) {
  if (_dup2(fd, onto) < 0) return false;
  fcntl(onto, 2, 1); // F_SETFD FD_CLOEXEC
  return true;
}

/// Before the close of a socket that listens. A kill can stop the isolate in
/// the middle of the close, when no table and no finalizer has [fd] any more.
/// So [fd] is no socket after this call, but stderr: what a kill leaves open
/// takes no clients. Windows has no such call.
void stopListening(int fd) {
  if (!isWindows) duplicateOnto(2, fd);
}

/// closes a socket (closesocket on Windows)
int closeSocket(int fd) {
  if (!isWindows) return close(fd);
  OpenFds.remove(fd);
  return _wsClose(fd);
}

/// closes a file, a poller or an eventfd (CloseHandle on Windows). A
/// socket closes at once (no SO_LINGER is set), so a leaf call is fine.
int close(int fd) {
  if (isWindows) return _closeHandle(fd);
  if (!OpenFds.has(fd)) return _close(fd);
  // until it is closed, a kill finds it here
  Pointer<Int32> fresh = OpenFds.fresh;
  fresh.value = fd;
  OpenFds.remove(fd);
  int rc = _close(fd);
  keep(fresh, -1, 1);
  return rc;
}

/// Closes a socket or a poller when its owner is collected or the isolate ends.
const FdCloser closer = FdCloser._();

/// See [closer].
///
/// Linux and macOS: [OpenFds] has the fd from its first moment on, and is the
/// only one that closes it after the end of the isolate. Windows: a native
/// finalizer does it.
final class FdCloser {
  const FdCloser._();

  static final Finalizer<int> _lost = Finalizer<int>(closeSocket);

  void attach(Finalizable owner, Pointer<Void> token, {Object? detach}) {
    int fd = token.address;
    if (isWindows) {
      OpenFds.remove(fd);
      nativeCloser.attach(owner, token, detach: detach);
      return;
    }
    OpenFds.guard();
    OpenFds.add(fd);
    _lost.attach(owner, fd, detach: detach);
  }

  void detach(Object owner) =>
      isWindows ? nativeCloser.detach(owner) : _lost.detach(owner);
}

/// Closes a socket (Linux and macOS: also another fd) before the exit message
/// of the isolate: the port of a socket that listens is free then. The fd must
/// not be in [OpenFds]: it would close two times.
///
/// ponytail: the SDK keeps the entries of a finalizer in one `Set`. A kill in
/// the middle of an attach or a detach can break it, and then another socket of
/// this isolate that listens stays open until the process ends. Seen only in a
/// loop that does nothing else.
final NativeFinalizer nativeCloser = NativeFinalizer(
  isWindows
      ? Native.addressOf<NativeFinalizerFunction>(_wsCloseToken)
      : Native.addressOf<NativeFinalizerFunction>(_closeToken),
);

Pointer<Void> token(int fd) => Pointer<Void>.fromAddress(fd);

@Native<Void Function(Pointer<Void>)>(symbol: 'close')
external void _closeToken(Pointer<Void> fd);

@Native<Void Function(Pointer<Void>)>(symbol: 'closesocket')
external void _wsCloseToken(Pointer<Void> fd);

// ---- a socket that connects ----

final int _soError = isMac || isWindows ? 0x1007 : 4;

/// The errors of a connect that goes on: in progress, already, is connected.
final Set<int> _dialing = isWindows
    // also WSAEINVAL: an old answer for "already"
    ? <int>{10035, 10036, 10037, 10056, 10022}
    : isMac
    ? <int>{36, 37, 56, 35, 4}
    : <int>{115, 114, 106, 11, 4};

/// True for an [errno] that says "not now".
bool isWait(int error) => error == eAgain || error == eIntr;

/// A new non-blocking TCP socket for [connect], with no delay for small
/// writes: its fd, or -1. [raw] is the address: 4 or 16 bytes.
int dialSocket(Uint8List raw) {
  int fd = socket(raw.length == 16 ? afInet6 : afInet);
  if (fd < 0) return -1;
  if (isMac) _noSigPipe(fd);
  setsockopt(fd, ipprotoTcp, tcpNoDelay, _one);
  return fd;
}

/// macOS: no SIGPIPE on a send to a closed socket
void _noSigPipe(int fd) =>
    _setsockopt(fd, solSocket, 0x1022, _one.address, 4); // SO_NOSIGPIPE

/// Starts a connect to [raw] (the 4 or 16 bytes of an address) at [port].
/// False: it failed at once. [connectTo] says why.
bool connect(int fd, Uint8List raw, int port) {
  bool v6 = raw.length == 16;
  int size = v6 ? 28 : 16;
  Uint8List a = Uint8List(size)..setAll(v6 ? 8 : 4, raw);
  ByteData d = ByteData.sublistView(a);
  setFamily(d, v6 ? afInet6 : afInet, size);
  d.setUint16(2, port);
  return connectTo(fd, a) == 0;
}

final Uint8List _name = Uint8List(128);
final Uint32List _size = Uint32List(1);

/// How the connect of [fd] is going: 1 it is up, -1 it failed, 0 it goes on.
/// [events]: what the poller said of the socket (epoll bits), 0 for nothing.
int dialState(int fd, int events) {
  _size[0] = 4;
  int rc = isWindows
      ? _wsGetsockopt(fd, solSocket, _soError, _name.address, _size.address)
      : _getsockopt(fd, solSocket, _soError, _name.address, _size.address);
  if (rc != 0 || _name[0] | _name[1] | _name[2] | _name[3] != 0) return -1;
  if (isWindows) {
    // getpeername also gives an address while the connect goes on, so only
    // an event says that it is up. A connect that fails gives an error bit,
    // or on an old Windows no event at all.
    if (events & epollErr != 0) return -1;
    return events & (epollOut | epollHup) != 0 ? 1 : 0;
  }
  _size[0] = _name.length;
  if (_getpeername(fd, _name.address, _size.address) == 0) return 1;
  return events & (epollErr | epollHup) != 0 ? -1 : 0;
}

@Native<Int32 Function(IntPtr, Pointer<Uint8>, Int32)>(
  symbol: 'connect',
  isLeaf: true,
)
external int _wsConnect(int fd, Pointer<Uint8> address, int length);

@Native<Int32 Function(IntPtr, Int32, Int32, Pointer<Uint8>, Pointer<Uint32>)>(
  symbol: 'getsockopt',
  isLeaf: true,
)
external int _wsGetsockopt(
  int fd,
  int level,
  int name,
  Pointer<Uint8> value,
  Pointer<Uint32> length,
);

@Native<Int32 Function(IntPtr, Pointer<Uint8>, Pointer<Uint32>)>(
  symbol: 'getpeername',
  isLeaf: true,
)
external int _wsGetpeername(
  int fd,
  Pointer<Uint8> address,
  Pointer<Uint32> len,
);

/// stops the sending side of a socket
int shutdownWrite(int fd) =>
    isWindows ? _wsShutdown(fd, 1) : _shutdown(fd, shutWr);

/// [count] bytes of file [fd] from [offset] into buf: the count read (0:
/// end of file), or -1 and [errno]
int pread(int fd, Uint8List buf, int count, int offset) {
  if (!isWindows) {
    for (int i = 0; ; i++) {
      int got = _pread(fd, buf.address, count, offset);
      if (got >= 0 || _checked(i)) return got;
    }
  }
  // an OVERLAPPED gives the position of a synchronous read
  _overlapped.fillRange(0, _overlapped.length, 0);
  ByteData o = ByteData.sublistView(_overlapped);
  o.setUint32(16, offset & 0xffffffff, Endian.host);
  o.setUint32(20, offset >> 32, Endian.host);
  int ok = _readFile(
    fd,
    buf.address,
    count,
    _read.address,
    _overlapped.address,
  );
  if (ok != 0) return _read[0];
  int error = _getLastError();
  if (error == 38) return 0; // ERROR_HANDLE_EOF
  _saved = error;
  return -1;
}

final Uint8List _overlapped = Uint8List(32);
final Uint32List _read = Uint32List(1);

/// An open regular file: its fd (a HANDLE on Windows), size and change
/// time (ms since the epoch). null when [path] is not there or is no
/// regular file; an [OSError] code from [openFileError] else.
({int fd, int size, int ms})? openFile(String path) {
  openFileError = 0;
  if (isWindows) return _openWindows(path);
  // a copy, not a spread: a spread walks the bytes one by one
  Uint8List bytes = utf8.encode(path);
  Uint8List name = Uint8List(bytes.length + 1)..setAll(0, bytes);
  Pointer<Int32> fresh = OpenFds.fresh;
  int flags = oRdOnly | oCloExec;
  int fd = -1;
  int err = 0;
  bool missing = false;
  // Two calls, see [callError]. But a missing file is a normal answer: after the
  // first failed open of the isolate, it gets one.
  for (int i = 0; i < 2; i++) {
    fd = _open(name.address, flags);
    keep(fresh, fd, 1);
    if (fd >= 0) break;
    err = callError();
    missing = err == eNoEnt || err == eNotDir;
    if (missing && _openFailed) break;
  }
  if (fd < 0) {
    _openFailed = true;
    if (!missing) openFileError = err;
    return null;
  }
  OpenFds.add(fd);
  ByteData st = ByteData.sublistView(_stat);
  if (_fstat(fd) != 0 ||
      st.getUint32(statModeAt, Endian.host) & 0xf000 != 0x8000) {
    close(fd);
    return null;
  }
  int size = st.getInt64(statSizeAt, Endian.host);
  int ms =
      st.getInt64(statMtimeAt, Endian.host) * 1000 +
      st.getInt64(statMtimeAt + 8, Endian.host) ~/ 1000000;
  return (fd: fd, size: size, ms: ms);
}

/// What [statFile] gives: device, size, inode, and the change and modify
/// times in nanoseconds. Two of them that are equal are the same file version.
typedef FileVersion = ({int dev, int size, int ino, int mtime, int ctime});

/// The version of the regular file at [path], or null (not there, no
/// regular file, or Windows). A single `stat`: no open, no close.
FileVersion? statFile(String path) {
  if (isWindows) return null;
  Uint8List bytes = utf8.encode(path);
  Uint8List name = Uint8List(bytes.length + 1)..setAll(0, bytes);
  if (_statPath(name) != 0) return null;
  return _version();
}

/// The version of the open file [fd], or null (no regular file, or
/// Windows).
FileVersion? fstatFile(int fd) {
  if (isWindows) return null;
  if (_fstat(fd) != 0) return null;
  return _version();
}

FileVersion? _version() {
  ByteData st = ByteData.sublistView(_stat);
  if (st.getUint32(statModeAt, Endian.host) & 0xf000 != 0x8000) return null;
  // st_ino is at 8 on Linux (x64 and arm64) and on macOS; ctime follows
  // mtime (16 bytes later) on both
  return (
    // st_dev: 32 bit on macOS, 64 bit on Linux
    dev: isMac ? st.getInt32(0, Endian.host) : st.getInt64(0, Endian.host),
    size: st.getInt64(statSizeAt, Endian.host),
    ino: st.getInt64(8, Endian.host),
    mtime:
        st.getInt64(statMtimeAt, Endian.host) * 1000000000 +
        st.getInt64(statMtimeAt + 8, Endian.host),
    ctime:
        st.getInt64(statMtimeAt + 16, Endian.host) * 1000000000 +
        st.getInt64(statMtimeAt + 24, Endian.host),
  );
}

/// the error of the last [openFile] that failed for another reason than a
/// missing file (0: none)
int openFileError = 0;

/// an [openFile] of this isolate failed before
bool _openFailed = false;

final Uint8List _stat = Uint8List(statSize);

({int fd, int size, int ms})? _openWindows(String path) {
  Uint16List name = Uint16List(path.length + 1)
    ..setRange(0, path.length, path.codeUnits);
  _warmLastError();
  int h = _createFile(
    name.address,
    0x80000000, // GENERIC_READ
    7, // FILE_SHARE_READ | WRITE | DELETE
    nullptr,
    3, // OPEN_EXISTING
    // FILE_ATTRIBUTE_NORMAL, FILE_FLAG_BACKUP_SEMANTICS (a folder opens
    // too, and is then refused by its attributes below)
    0x02000080,
    0,
  );
  if (h == -1) {
    int err = _getLastError();
    // ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND, ERROR_INVALID_NAME
    if (err != 2 && err != 3 && err != 123) openFileError = err;
    return null;
  }
  // BY_HANDLE_FILE_INFORMATION: attributes 0, last write time 20, size
  // high 32, size low 36
  ByteData info = ByteData.sublistView(_info);
  if (_fileInfo(h, _info.address) == 0 ||
      info.getUint32(0, Endian.host) & 0x10 != 0) {
    _closeHandle(h);
    return null;
  }
  int size =
      info.getUint32(32, Endian.host) << 32 | info.getUint32(36, Endian.host);
  int ticks =
      info.getUint32(24, Endian.host) << 32 | info.getUint32(20, Endian.host);
  // FILETIME: 100 ns steps since 1601
  int ms = ticks ~/ 10000 - 11644473600000;
  return (fd: h, size: size, ms: ms);
}

final Uint8List _info = Uint8List(52);

// ---- the sockets of `dox_io.dart` ----

const int afUnix = 1;

/// SO_EXCLUSIVEADDRUSE (Windows)
const int soExclusiveAddrUse = -5;

/// A new non-blocking stream socket: its fd, or -1 and [errno]. macOS: it
/// gives no SIGPIPE.
int streamSocket(int family) {
  int fd = socket(family);
  if (fd >= 0 && isMac) _noSigPipe(fd);
  return fd;
}

/// The error of the OS for the call that just failed. Do a failed call two times
/// and call this after each of them, or use a call that names [errno]. The
/// first time, the VM looks up the symbols of the call and of this read, and
/// that can change the error. The second time it does not, and the call says
/// the same.
int callError() => isWindows ? _wsaGetLastError() : _errnoNow();

/// The error for a [what] of this package that the OS did not make.
SocketException noFile(String what, int error) => SocketException(
  error == eMFile || error == eNFile
      ? 'dox_io: no $what, too many open files'
      : 'dox_io: no $what',
  osError: OSError(errorText(error), error),
);

/// Binds [fd] to [sockaddr]: 0, or the error.
int bindTo(int fd, Uint8List sockaddr) =>
    bind(fd, sockaddr, sockaddr.length) == 0 ? 0 : errno();

/// Starts to listen: 0, or the error.
int listenOn(int fd, int backlog) => listen(fd, backlog) == 0 ? 0 : errno();

/// Starts a connect to [sockaddr], see [SocketAddress.encode]: 0 when it is up
/// or goes on, or the error. [dialState] says how it goes on. The OS decides
/// which errors come at once: Windows gives most of them later.
int connectTo(int fd, Uint8List sockaddr) {
  // VM code between the call and the read can change the error. A second
  // call says the same.
  if (isWindows) {
    // Only a Winsock code is an answer. With none after some calls, the
    // connect goes on: [dialState] finds one that failed.
    for (int i = 0; i < 4; i++) {
      if (_wsConnect(fd, sockaddr.address, sockaddr.length) == 0) return 0;
      int error = _wsaGetLastError();
      if (_dialing.contains(error)) return 0;
      if (error >= 10000 && error <= 11999) return error;
    }
    return 0;
  }
  // Linux: a Unix socket whose server has a full queue. No connect goes on.
  bool full = isLinux && familyOf(sockaddr) == afUnix;
  int error = 0;
  for (int i = 0; i < 2; i++) {
    if (_connect(fd, sockaddr.address, sockaddr.length) == 0) return 0;
    error = _errnoNow();
    if (_dialing.contains(error) && !(full && error == eAgain)) return 0;
  }
  return error;
}

/// SO_ERROR of [fd], 0 for none. The read clears it.
int socketError(int fd) {
  _size[0] = 4;
  if (getsockopt(fd, solSocket, _soError, _name, _size) != 0) return 0;
  return ByteData.sublistView(_name).getInt32(0, Endian.host);
}

/// Sets a socket option: 0, or the error.
int setOption(int fd, int level, int name, Uint8List value) =>
    setsockopt(fd, level, name, value) == 0 ? 0 : errno();

/// Reads a socket option into [value]: 0, or the error.
int getOption(int fd, int level, int name, Uint8List value) {
  _size[0] = value.length;
  return getsockopt(fd, level, name, value, _size) == 0 ? 0 : errno();
}

/// The address of our side of [fd] as a sockaddr, or null and [errno].
Uint8List? localName(int fd) {
  _size[0] = _name.length;
  if (getsockname(fd, _name, _size) != 0) return null;
  return Uint8List.sublistView(_name, 0, _size[0]).sublist(0);
}

/// The address of the other side of [fd] as a sockaddr, or null and [errno].
Uint8List? peerName(int fd) {
  for (int i = 0; ; i++) {
    _size[0] = _name.length;
    int rc = isWindows
        ? _wsGetpeername(fd, _name.address, _size.address)
        : _getpeername(fd, _name.address, _size.address);
    if (rc == 0) return Uint8List.sublistView(_name, 0, _size[0]).sublist(0);
    if (_checked(i)) return null;
  }
}

/// FIONREAD: the bytes that [fd] has to read now
int available(int fd) {
  if (isWindows) {
    return _ioctlsocket(fd, 0x4004667f, _size.address) == 0 ? _size[0] : 0;
  }
  int request = isMac ? 0x4004667f : 0x541b;
  return _ioctl(fd, request, _size.address) == 0 ? _size[0] : 0;
}

/// Looks for one byte and leaves it in the socket: 1, 0 (end of stream), or
/// -1 and [errno].
int peek(int fd) {
  if (isWindows) {
    int got = _wsRecv(fd, _name.address, 1, 2);
    if (got < 0 && _wsLost()) {
      got = _wsRecv(fd, _name.address, 1, 2);
      if (got < 0 && _wsLost()) _wsAsk(fd);
    }
    return got;
  }
  int got = _recv(fd, _name.address, 1, 2);
  if (got < 0 && _odd()) {
    got = _recv(fd, _name.address, 1, 2);
    if (got < 0) _odd(again: true);
  }
  return got;
}

/// Stops a side of a socket: 0 receive, 1 send.
void shutdown(int fd, int how) {
  if (isWindows) {
    _wsShutdown(fd, how);
  } else {
    _shutdown(fd, how);
  }
}

/// Linux and macOS: `sendmsg` with the `struct msghdr` at [message]: the bytes
/// sent, or -1 and [errno].
int sendMessage(int fd, Pointer<Uint8> message) {
  int sent = _sendmsg(fd, message, msgNoSignal);
  if (sent < 0 && _odd()) {
    sent = _sendmsg(fd, message, msgNoSignal);
    if (sent < 0) _odd(again: true);
  }
  return sent;
}

/// Linux and macOS: `recvmsg` into the `struct msghdr` at [message]: the bytes
/// read, or -1 and [errno]. The files that come are closed on exec (macOS: the
/// caller does it).
int receiveMessage(int fd, Pointer<Uint8> message) {
  int flags = isMac ? 0 : 0x40000000; // MSG_CMSG_CLOEXEC
  int got = _recvmsg(fd, message, flags);
  if (got < 0 && _odd()) {
    got = _recvmsg(fd, message, flags);
    if (got < 0) _odd(again: true);
  }
  return got;
}

/// macOS: closes [fd] on exec
void closeOnExec(int fd) => fcntl(fd, 2, 1); // F_SETFD FD_CLOEXEC

@Native<Int32 Function(Pointer<Uint8>)>(symbol: 'unlink', isLeaf: true)
external int _unlink(Pointer<Uint8> path);

/// Linux and macOS: deletes the file at [path].
void unlink(String path) {
  Uint8List bytes = utf8.encode(path);
  Uint8List name = Uint8List(bytes.length + 1)..setAll(0, bytes);
  _unlink(name.address);
}

/// The number of the network interface [name], 0 when there is none. Windows
/// takes only a number.
int interfaceIndex(String name) {
  int? number = int.tryParse(name);
  if (number != null || isWindows) return number ?? 0;
  Uint8List bytes = utf8.encode(name);
  return _ifNameToIndex(
    (Uint8List(bytes.length + 1)..setAll(0, bytes)).address,
  );
}

/// The text of the OS for [error].
String errorText(int error) {
  if (isWindows) {
    Uint16List text = Uint16List(512);
    // FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS
    int n = _formatMessage(
      0x1200,
      nullptr,
      error,
      0x400,
      text.address,
      text.length,
      nullptr,
    );
    if (n == 0) return 'OS Error $error';
    String message = String.fromCharCodes(text, 0, n).trimRight();
    return message.endsWith('.')
        ? message.substring(0, message.length - 1)
        : message;
  }
  Pointer<Uint8> text = _strerror(error);
  int n = 0;
  while (text[n] != 0) {
    n++;
  }
  return utf8.decode(text.asTypedList(n), allowMalformed: true);
}

@Native<Int32 Function(Int32, UnsignedLong, VarArgs<(Pointer<Uint32>,)>)>(
  symbol: 'ioctl',
  isLeaf: true,
)
external int _ioctl(int fd, int request, Pointer<Uint32> value);

@Native<IntPtr Function(Int32, Pointer<Uint8>, Int32)>(
  symbol: 'sendmsg',
  isLeaf: true,
)
external int _sendmsg(int fd, Pointer<Uint8> message, int flags);

@Native<IntPtr Function(Int32, Pointer<Uint8>, Int32)>(
  symbol: 'recvmsg',
  isLeaf: true,
)
external int _recvmsg(int fd, Pointer<Uint8> message, int flags);

@Native<Uint32 Function(Pointer<Uint8>)>(symbol: 'if_nametoindex', isLeaf: true)
external int _ifNameToIndex(Pointer<Uint8> name);

@Native<Pointer<Uint8> Function(Int32)>(symbol: 'strerror')
external Pointer<Uint8> _strerror(int error);

@Native<
  Uint32 Function(
    Uint32,
    Pointer<Void>,
    Uint32,
    Uint32,
    Pointer<Uint16>,
    Uint32,
    Pointer<Void>,
  )
>(symbol: 'FormatMessageW', isLeaf: true)
external int _formatMessage(
  int flags,
  Pointer<Void> source,
  int code,
  int language,
  Pointer<Uint16> text,
  int size,
  Pointer<Void> arguments,
);

// ---- Winsock (ws2_32) and Win32 (kernel32) ----

/// INVALID_SOCKET as a Dart int
const int _invalidSocket = -1;

bool _wsStarted = false;

void _wsStartup() {
  if (_wsStarted) return;
  _wsStarted = true;
  Uint8List data = Uint8List(512); // WSADATA
  _wsaStartup(0x0202, data.address);
  _warmLastError();
}

/// The VM looks up a native symbol of an `@Native` call when the code that
/// calls it first runs: once per compiled copy of the call, so again in
/// code that the JIT optimizes or inlines later. A lookup can set the last
/// error (127, ERROR_PROC_NOT_FOUND). Between a recv that failed with
/// WSAEWOULDBLOCK and the read of its error, a new copy of the error call
/// read 127, and a socket that had nothing to read looked broken. So
/// the two error calls are function pointers, looked up here once per
/// isolate (before any call whose error they read): a call through them
/// never looks anything up.
void _warmLastError() {
  if (_warm) return;
  _warm = true;
  _getLastError();
  _wsaGetLastError();
}

final int Function() _getLastError = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<Uint32 Function(), int Function()>(
      'GetLastError',
      isLeaf: true,
    );

final int Function() _wsaGetLastError = DynamicLibrary.open('ws2_32.dll')
    .lookupFunction<Int32 Function(), int Function()>(
      'WSAGetLastError',
      isLeaf: true,
    );

bool _warm = false;

void _wsNonBlocking(int fd) {
  Uint32List on = Uint32List(1)..[0] = 1;
  _ioctlsocket(fd, 0x8004667e, on.address); // FIONBIO
}

@Native<Int32 Function(Uint16, Pointer<Uint8>)>(
  symbol: 'WSAStartup',
  isLeaf: true,
)
external int _wsaStartup(int version, Pointer<Uint8> data);

@Native<IntPtr Function(Int32, Int32, Int32)>(symbol: 'socket', isLeaf: true)
external int _wsSocket(int family, int type, int protocol);

@Native<Int32 Function(IntPtr, Int32, Pointer<Uint32>)>(
  symbol: 'ioctlsocket',
  isLeaf: true,
)
external int _ioctlsocket(int fd, int cmd, Pointer<Uint32> arg);

@Native<Int32 Function(IntPtr, Int32, Int32, Pointer<Uint8>, Int32)>(
  symbol: 'setsockopt',
  isLeaf: true,
)
external int _wsSetsockopt(
  int fd,
  int level,
  int name,
  Pointer<Uint8> value,
  int length,
);

@Native<Int32 Function(IntPtr, Pointer<Uint8>, Int32)>(
  symbol: 'bind',
  isLeaf: true,
)
external int _wsBind(int fd, Pointer<Uint8> address, int length);

@Native<Int32 Function(IntPtr, Int32)>(symbol: 'listen', isLeaf: true)
external int _wsListen(int fd, int backlog);

@Native<Int32 Function(IntPtr, Pointer<Uint8>, Pointer<Uint32>)>(
  symbol: 'getsockname',
  isLeaf: true,
)
external int _wsGetsockname(
  int fd,
  Pointer<Uint8> address,
  Pointer<Uint32> len,
);

@Native<IntPtr Function(IntPtr, Pointer<Uint8>, Pointer<Uint32>)>(
  symbol: 'accept',
  isLeaf: true,
)
external int _wsAccept(int fd, Pointer<Uint8> address, Pointer<Uint32> len);

@Native<Int32 Function(IntPtr, Pointer<Uint8>, Int32, Int32)>(
  symbol: 'recv',
  isLeaf: true,
)
external int _wsRecv(int fd, Pointer<Uint8> buf, int length, int flags);

@Native<Int32 Function(IntPtr, Pointer<Uint8>, Int32, Int32)>(
  symbol: 'send',
  isLeaf: true,
)
external int _wsSend(int fd, Pointer<Uint8> buf, int length, int flags);

@Native<Int32 Function(IntPtr)>(symbol: 'closesocket', isLeaf: true)
external int _wsClose(int fd);

@Native<Int32 Function(IntPtr, Int32)>(symbol: 'shutdown', isLeaf: true)
external int _wsShutdown(int fd, int how);

/// WSAPoll with a timeout of 0 only: it never blocks
@Native<Int32 Function(Pointer<Uint8>, Uint32, Int32)>(
  symbol: 'WSAPoll',
  isLeaf: true,
)
external int wsaPoll(Pointer<Uint8> fds, int n, int ms);

@Native<Int32 Function(IntPtr, IntPtr, Int32)>(
  symbol: 'WSAEventSelect',
  isLeaf: true,
)
external int wsaEventSelect(int fd, int event, int mask);

@Native<IntPtr Function(Pointer<Void>, Int32, Int32, Pointer<Void>)>(
  symbol: 'CreateEventW',
  isLeaf: true,
)
external int createEvent(
  Pointer<Void> attributes,
  int manualReset,
  int initialState,
  Pointer<Void> name,
);

@Native<Int32 Function(IntPtr)>(symbol: 'SetEvent', isLeaf: true)
external int setWinEvent(int event);

@Native<Int32 Function(IntPtr)>(symbol: 'ResetEvent', isLeaf: true)
external int resetWinEvent(int event);

/// The wait of the helper of a `Waker` on Windows. Not a leaf call.
@Native<Uint32 Function(Uint32, Pointer<IntPtr>, Int32, Uint32)>(
  symbol: 'WaitForMultipleObjects',
)
external int waitForObjects(int n, Pointer<IntPtr> handles, int all, int ms);

@Native<IntPtr Function(Pointer<Void>, Int32, Int32, Pointer<Uint16>)>(
  symbol: 'CreateEventW',
  isLeaf: true,
)
external int _createEventNamed(
  Pointer<Void> attributes,
  int manualReset,
  int initialState,
  Pointer<Uint16> name,
);

@Native<IntPtr Function(Pointer<Void>, Int32, Pointer<Uint16>)>(
  symbol: 'CreateMutexW',
  isLeaf: true,
)
external int _createMutex(
  Pointer<Void> attributes,
  int owner,
  Pointer<Uint16> name,
);

@Native<Uint32 Function(IntPtr, Uint32)>(symbol: 'WaitForSingleObject')
external int _waitForObject(int handle, int ms);

@Native<Int32 Function(IntPtr)>(symbol: 'ReleaseMutex', isLeaf: true)
external int _releaseMutex(int mutex);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'UnmapViewOfFile', isLeaf: true)
external int _unmapView(Pointer<Void> view);

@Native<Int32 Function(IntPtr)>(symbol: 'CloseHandle', isLeaf: true)
external int _closeHandle(int handle);

@Native<
  IntPtr Function(
    Pointer<Uint16>,
    Uint32,
    Uint32,
    Pointer<Void>,
    Uint32,
    Uint32,
    IntPtr,
  )
>(symbol: 'CreateFileW', isLeaf: true)
external int _createFile(
  Pointer<Uint16> name,
  int access,
  int share,
  Pointer<Void> security,
  int disposition,
  int flags,
  int template,
);

@Native<
  IntPtr Function(
    IntPtr,
    Pointer<Void>,
    Uint32,
    Uint32,
    Uint32,
    Pointer<Uint16>,
  )
>(symbol: 'CreateFileMappingW', isLeaf: true)
external int _createFileMapping(
  int file,
  Pointer<Void> security,
  int protect,
  int sizeHigh,
  int sizeLow,
  Pointer<Uint16> name,
);

@Native<Pointer<Void> Function(IntPtr, Uint32, Uint32, Uint32, Size)>(
  symbol: 'MapViewOfFile',
  isLeaf: true,
)
external Pointer<Void> _mapView(
  int mapping,
  int access,
  int offsetHigh,
  int offsetLow,
  int size,
);

@Native<Int32 Function(IntPtr, Pointer<Uint8>)>(
  symbol: 'GetFileInformationByHandle',
  isLeaf: true,
)
external int _fileInfo(int handle, Pointer<Uint8> info);

@Native<
  Int32 Function(
    IntPtr,
    Pointer<Uint8>,
    Uint32,
    Pointer<Uint32>,
    Pointer<Uint8>,
  )
>(symbol: 'ReadFile', isLeaf: true)
external int _readFile(
  int handle,
  Pointer<Uint8> buf,
  int count,
  Pointer<Uint32> read,
  Pointer<Uint8> overlapped,
);
